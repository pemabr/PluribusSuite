#!/usr/bin/env node
/**
 * Deterministic Test & Simulator Coverage Gap Analyzer (Zero AI)
 *
 * Inspects the repository's automated verification scripts:
 *  - tools/wow-simulator/sim_and_compliance.test.mjs
 *  - tools/wow-simulator/run_wow_sim.mjs
 *  - tools/wow-simulator/static_audit.mjs
 *  - tools/curseforge-compliance/check_curseforge_compliance.mjs
 *  - scripts/gemini-agent/agent.test.mjs
 *
 * For any newly discovered bug or performance finding, determines whether the affected file,
 * symbols, and bug/perf pattern are already covered by tests/simulator/static rules, and
 * generates a structured "Test & Simulator Coverage Gap" section for GitHub issues.
 */
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { STATIC_AUDIT_RULES, collectRuntimeLuaFiles } from "./static_audit.mjs";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

function readFileSafe(absPath) {
  try {
    return fs.existsSync(absPath) ? fs.readFileSync(absPath, "utf8") : "";
  } catch {
    return "";
  }
}

function escapeRegex(s) {
  return String(s || "").replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

function extractModuleGlobals(src) {
  const globals = new Set();
  const rx = /^(?:_G\.)?(Pluribus[A-Za-z0-9_]+)\s*=/gm;
  let m;
  while ((m = rx.exec(src)) !== null) {
    globals.add(m[1]);
  }
  return [...globals];
}

function extractDistinctiveSymbolsFromFinding(finding = {}) {
  const syms = new Set();
  for (const s of finding.symbols || []) {
    const clean = String(s || "").trim();
    if (clean.length >= 4) syms.add(clean);
  }
  const combined = `${finding.title || ""}\n${finding.description || ""}\n${finding.evidence || ""}`;
  const rx = /\b([A-Za-z_][A-Za-z0-9_]*(?:[:.][A-Za-z_][A-Za-z0-9_]+)+|[A-Z][a-z]+[A-Z][A-Za-z0-9_]{3,})\b/g;
  let m;
  while ((m = rx.exec(combined)) !== null) {
    const tok = m[1];
    if (/\.(lua|py|mjs|toc)$/i.test(tok)) continue;
    syms.add(tok);
    const leaf = tok.split(/[:.]/).pop();
    if (leaf && leaf.length >= 5) syms.add(leaf);
  }
  return [...syms].slice(0, 12);
}

const STATIC_RULE_KEYWORD_MAP = [
  { ruleId: "lua51_frontier_pattern", rx: /%f\[|frontier\s+pattern/i },
  { ruleId: "lua51_goto_syntax", rx: /\bgoto\b|::[a-z_]+::/i },
  { ruleId: "worldmap_scrollchild_hook", rx: /ScrollContainer\.Child|OnMouse(?:Down|Up)/i },
  { ruleId: "forbidden_set_raid_target", rx: /\bSetRaidTarget\b/i },
  { ruleId: "backdrop_on_secure_button", rx: /BackdropTemplate.*Secure|Secure.*BackdropTemplate/i },
  { ruleId: "full_gc_pause", rx: /collectgarbage\s*\(\s*["']collect/i },
  { ruleId: "unguarded_wipe", rx: /\bwipe\s*\(/i },
  { ruleId: "pcall_time_date_parse", rx: /pcall\s*\(\s*time|ParseDateToTime/i },
  { ruleId: "pcall_safe_getter_overhead", rx: /pcall\s*\(\s*(?:GetGuildRosterLastOnline|C_Map\.)/i },
  { ruleId: "bogus_cleu_spellid_fallback", rx: /tonumber\s*\(\s*a1\s*\)|spellId.*damage/i },
  { ruleId: "clear_container_in_refresh", rx: /ClearContainer/i },
  { ruleId: "nonexistent_mail_api", rx: /GetInboxMessages/i },
  { ruleId: "unguarded_c_timer", rx: /\bC_Timer\b/i },
  { ruleId: "unguarded_c_chatinfo", rx: /\bC_ChatInfo\b/i },
  { ruleId: "unguarded_c_spell", rx: /\bC_Spell\b/i },
  { ruleId: "unguarded_c_container", rx: /\bC_Container\b/i },
  { ruleId: "unguarded_combatlog_globals", rx: /COMBATLOG_OBJECT_/i },
  { ruleId: "unscoped_common_temp_global", rx: /\b(?:sBox|cb)\b.*global|global\s+leak/i },
  { ruleId: "healbot_raw_incombat_check", rx: /UnitAffectingCombat|InCombatLockdown.*HealBot/i },
];

/**
 * Loads the current test/simulator scripts once so multiple findings can be analyzed in O(1) I/O.
 */
export function loadTestCorpus(repoRoot = path.resolve(__dirname, "../..")) {
  return {
    repoRoot,
    unitTests: readFileSafe(path.join(repoRoot, "tools/wow-simulator/sim_and_compliance.test.mjs")),
    wowSim: readFileSafe(path.join(repoRoot, "tools/wow-simulator/run_wow_sim.mjs")),
    wowEnv: readFileSafe(path.join(repoRoot, "tools/wow-simulator/wow_env.lua")),
    staticAudit: readFileSafe(path.join(repoRoot, "tools/wow-simulator/static_audit.mjs")),
    cfAudit: readFileSafe(path.join(repoRoot, "tools/curseforge-compliance/check_curseforge_compliance.mjs")),
    agentTests: readFileSafe(path.join(repoRoot, "scripts/gemini-agent/agent.test.mjs")),
  };
}

/**
 * Analyzes whether a specific bug or performance finding is already covered by existing
 * simulator/unit/static test scripts, and explains why the test scripts did not catch it yet.
 */
export function analyzeFindingTestCoverage(finding = {}, repoRootOrCorpus = path.resolve(__dirname, "../..")) {
  let corpus;
  if (typeof repoRootOrCorpus === "string") {
    corpus = loadTestCorpus(repoRootOrCorpus);
  } else if (repoRootOrCorpus && typeof repoRootOrCorpus === "object") {
    if (typeof repoRootOrCorpus.unitTests === "string") {
      corpus = repoRootOrCorpus;
    } else if (repoRootOrCorpus.corpus && typeof repoRootOrCorpus.corpus.unitTests === "string") {
      corpus = repoRootOrCorpus.corpus;
    } else {
      corpus = loadTestCorpus(repoRootOrCorpus.repoRoot || path.resolve(__dirname, "../.."));
    }
  } else {
    corpus = loadTestCorpus();
  }

  const relFile = String(finding.file || "").replace(/\\/g, "/").replace(/^\/+/, "");
  const baseName = path.basename(relFile);
  const stem = baseName.replace(/\.(lua|py|mjs)$/i, "");
  const findingType = String(finding.type || "bug").toLowerCase();
  const isFromStaticOrSim =
    finding.source === "deterministic-static" ||
    finding.source === "wow-simulator" ||
    Boolean(finding.ruleId);

  const absTarget = relFile ? path.join(corpus.repoRoot, relFile) : "";
  const targetSrc = absTarget ? readFileSafe(absTarget) : "";
  const moduleGlobals = extractModuleGlobals(targetSrc);
  const symbols = extractDistinctiveSymbolsFromFinding(finding);

  const fileInUnitTests = Boolean(
    relFile &&
      (corpus.unitTests.includes(relFile) ||
        corpus.agentTests.includes(relFile) ||
        (baseName && corpus.unitTests.includes(baseName)))
  );

  const fileInWowSim = Boolean(
    (relFile && corpus.wowSim.includes(relFile)) ||
      (stem.length >= 5 && new RegExp(`\\b${escapeRegex(stem)}\\b`).test(corpus.wowSim)) ||
      moduleGlobals.some((g) => new RegExp(`\\b${escapeRegex(g)}\\b`).test(corpus.wowSim))
  );

  const testedSymbols = [];
  const untestedSymbols = [];
  for (const sym of symbols) {
    const rx = new RegExp(`\\b${escapeRegex(sym)}\\b`);
    if (rx.test(corpus.unitTests) || rx.test(corpus.wowSim) || rx.test(corpus.agentTests)) {
      testedSymbols.push(sym);
    } else {
      untestedSymbols.push(sym);
    }
  }

  const combinedText = `${finding.title || ""}\n${finding.description || ""}\n${finding.evidence || ""}`;
  const matchingStaticRules = [];
  if (finding.ruleId && STATIC_AUDIT_RULES.some((r) => r.id === finding.ruleId)) {
    matchingStaticRules.push(finding.ruleId);
  }
  for (const m of STATIC_RULE_KEYWORD_MAP) {
    if (m.rx.test(combinedText) && !matchingStaticRules.includes(m.ruleId)) {
      matchingStaticRules.push(m.ruleId);
    }
  }

  const gapReasons = [];
  const recommendedTests = [];

  if (!isFromStaticOrSim) {
    if (!fileInUnitTests) {
      gapReasons.push(`\`${relFile || "target file"}\` has no dedicated regression test in \`tools/wow-simulator/sim_and_compliance.test.mjs\`.`);
      recommendedTests.push(`Add a targeted regression test in \`tools/wow-simulator/sim_and_compliance.test.mjs\` loading \`${relFile}\`.`);
    }
    if (!fileInWowSim && relFile.endsWith(".lua")) {
      gapReasons.push(`\`${relFile}\` is not directly exercised by a feature/performance scenario in \`tools/wow-simulator/run_wow_sim.mjs\`.`);
      recommendedTests.push(`Exercise \`${moduleGlobals[0] || stem}\` inside \`tools/wow-simulator/run_wow_sim.mjs\` (including combat/classic fallback checks).`);
    }
    if (untestedSymbols.length > 0) {
      gapReasons.push(
        `Affected symbol(s) not directly asserted by current test scripts: ${untestedSymbols.slice(0, 4).map((s) => `\`${s}\``).join(", ")}.`
      );
      recommendedTests.push(
        `Assert exact behavior & edge cases for ${untestedSymbols.slice(0, 3).map((s) => `\`${s}\``).join(", ")} in unit tests.`
      );
    }
    if ((findingType === "bug" || findingType === "performance" || findingType === "compat") && matchingStaticRules.length === 0) {
      gapReasons.push(
        `No zero-AI static rule in \`tools/wow-simulator/static_audit.mjs\` currently flags this ${findingType} pattern automatically.`
      );
      recommendedTests.push(
        `If this is a repeatable ${findingType} anti-pattern, add a zero-AI rule to \`tools/wow-simulator/static_audit.mjs\` so future occurrences are caught without AI tokens.`
      );
    }
    if (gapReasons.length === 0) {
      gapReasons.push(
        `The file/module is loaded by existing tests, but this specific ${findingType} edge case was not yet asserted by \`sim_and_compliance.test.mjs\` or \`run_wow_sim.mjs\`.`
      );
      recommendedTests.push(
        `Extend the existing test for \`${baseName}\` to reproduce and fail on this exact ${findingType} condition before applying the fix.`
      );
    }
  }

  const isCoveredByTests = isFromStaticOrSim || (fileInUnitTests && fileInWowSim && untestedSymbols.length === 0 && matchingStaticRules.length > 0);
  const coverageStatus = isFromStaticOrSim
    ? "caught_deterministically"
    : !fileInUnitTests && !fileInWowSim
    ? "uncovered"
    : "partial";

  return {
    file: relFile,
    findingType,
    isCoveredByTests,
    coverageStatus,
    fileInUnitTests,
    fileInWowSim,
    testedSymbols,
    untestedSymbols,
    matchingStaticRules,
    gapReasons,
    recommendedTests,
    gaps: gapReasons,
    recommendations: recommendedTests,
  };
}

/**
 * Formats the coverage gap analysis as a concise Markdown section for GitHub issues.
 */
export function formatTestCoverageGapMarkdown(analysis) {
  if (!analysis) return "";

  if (analysis.coverageStatus === "caught_deterministically") {
    const rulesNote = analysis.matchingStaticRules.length
      ? ` (rule: ${analysis.matchingStaticRules.map((r) => `\`${r}\``).join(", ")})`
      : "";
    return [
      "### Test & Simulator Coverage",
      `- **Detection Source:** Zero-AI deterministic checker${rulesNote} — already caught automatically without AI tokens.`,
      `- **Unit Test Coverage (\`sim_and_compliance.test.mjs\`):** ${analysis.fileInUnitTests ? "File referenced" : "Not yet covered — add a dedicated regression test"}`,
      `- **WoW Simulator Coverage (\`run_wow_sim.mjs\`):** ${analysis.fileInWowSim ? "Exercised" : "Not yet exercised directly"}`,
    ].join("\n");
  }

  const badge =
    analysis.coverageStatus === "uncovered"
      ? "**NOT YET COVERED** by unit tests, simulator feature scenarios, or static rules"
      : "**PARTIALLY COVERED** — this specific bug/performance edge case is **not yet caught** by the test scripts";

  const lines = [
    "### Test & Simulator Coverage Gap",
    `- **Status:** ${badge}`,
    `- **Checked Suites:** \`tools/wow-simulator/sim_and_compliance.test.mjs\` (${analysis.fileInUnitTests ? "file present" : "missing"}), \`tools/wow-simulator/run_wow_sim.mjs\` (${analysis.fileInWowSim ? "module exercised" : "missing"}), \`tools/wow-simulator/static_audit.mjs\` (${analysis.matchingStaticRules.length ? `related rule: ${analysis.matchingStaticRules.join(", ")}` : "no matching rule yet"})`,
    ...analysis.gapReasons.map((r) => `- **Why tests missed it:** ${r}`),
    ...analysis.recommendedTests.slice(0, 3).map((r) => `- **Close gap:** ${r}`),
  ];

  return lines.join("\n");
}

/**
 * Audits test & simulator coverage across EVERY runtime Lua file in the Pluribus Suite.
 */
export function analyzeSuiteTestCoverage(repoRoot = path.resolve(__dirname, "../..")) {
  const corpus = loadTestCorpus(repoRoot);
  const files = collectRuntimeLuaFiles(repoRoot);
  const rows = [];

  for (const rel of files) {
    const src = readFileSafe(path.join(repoRoot, rel));
    const globals = extractModuleGlobals(src);
    const baseName = path.basename(rel);
    const stem = baseName.replace(/\.lua$/i, "");

    const inUnitTests = corpus.unitTests.includes(rel) || corpus.unitTests.includes(baseName);
    const inWowSim =
      corpus.wowSim.includes(rel) ||
      (stem.length >= 5 && new RegExp(`\\b${escapeRegex(stem)}\\b`).test(corpus.wowSim)) ||
      globals.some((g) => new RegExp(`\\b${escapeRegex(g)}\\b`).test(corpus.wowSim));
    const inStaticAudit = true; // static_audit.mjs scans every collected runtime Lua file

    rows.push({
      file: rel,
      globals,
      inUnitTests,
      inWowSim,
      inStaticAudit,
      fullyCovered: inUnitTests || inWowSim,
    });
  }

  const coveredCount = rows.filter((r) => r.fullyCovered).length;
  const bothCount = rows.filter((r) => r.inUnitTests && r.inWowSim).length;
  const uncoveredFiles = rows.filter((r) => !r.fullyCovered).map((r) => r.file);

  return {
    totalFiles: files.length,
    coveredCount,
    bothCount,
    uncoveredFiles,
    coveragePct: files.length > 0 ? Math.round((coveredCount / files.length) * 100) : 100,
    rows,
  };
}

if (process.argv[1] && path.resolve(process.argv[1]) === __filename) {
  const report = analyzeSuiteTestCoverage();
  console.log(`Runtime Lua files: ${report.totalFiles}`);
  console.log(`Covered by simulator or unit tests: ${report.coveredCount}/${report.totalFiles} (${report.coveragePct}%)`);
  console.log(`Covered by BOTH simulator & unit tests: ${report.bothCount}/${report.totalFiles}`);
  if (report.uncoveredFiles.length > 0) {
    console.log("Not directly exercised yet:");
    for (const f of report.uncoveredFiles) console.log(`  - ${f}`);
  }
}
