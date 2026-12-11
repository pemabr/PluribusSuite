#!/usr/bin/env node
/**
 * Pluribus Zero-AI Static Bug, Compatibility & Performance Analyzer
 *
 * Deterministically detects recurring Lua 5.1, Warcraft Forever 1.60.1 (Interface 16001),
 * combat-lockdown, UI taint, and performance regressions learned across Issues #1-#71
 * with ZERO LLM API calls.
 *
 * Used by:
 *  - `tools/wow-simulator/run_wow_sim.mjs` (integrated CI quality gate)
 *  - `scripts/gemini-agent/continuous-audit.mjs` (static-first zero-AI pass before Gemini)
 *  - `scripts/gemini-agent/verify-issue-resolution.mjs` (deterministic fix verification)
 *  - `tools/wow-simulator/test_coverage_analyzer.mjs` (test & static rule coverage checks)
 */
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import {
  ADDON_DIRS,
  isAllowedEditPath,
  stripLuaCommentsAndStrings,
  validateLuaSource,
} from "../../scripts/gemini-agent/lua-validator.mjs";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

const PURE_DATA_EXEMPT = new Set([
  "PluribusNavigation/Data/ExtractedNavMesh.lua",
  "PluribusLoot/Modules/HiveAtlasLootData.lua",
  "PluribusNavigation/Modules/HiveForeverData.lua",
  "PluribusRaid/Modules/HiveDBMData.lua",
  "PluribusCore/Data/WowheadCache.lua",
]);

export const STATIC_AUDIT_RULES = Object.freeze([
  {
    id: "lua51_syntax_error",
    type: "bug",
    priority: "critical",
    historicalIssues: ["#1", "#8"],
    title: "Lua 5.1 syntax or delimiter balance error",
    description: "Lua 5.1 syntax errors prevent the file from loading in Warcraft Forever 1.60.1.",
    suggestedFix: "Fix the syntax, delimiter balance, or Lua 5.2+ operator.",
  },
  {
    id: "lua51_frontier_pattern",
    type: "compat",
    priority: "high",
    historicalIssues: ["#32", "#46"],
    title: "Lua 5.2+ frontier pattern '%f[...]' is invalid in WoW Lua 5.1",
    description:
      "WoW 1.60.1 uses strict Lua 5.1 where '%f[...]' frontier patterns raise a runtime pattern error (unlike Lua 5.2+/5.3).",
    suggestedFix:
      "Replace '%f[...]' with space-padded plain substring lookups or standard Lua 5.1 character-class patterns.",
  },
  {
    id: "lua51_goto_syntax",
    type: "compat",
    priority: "critical",
    historicalIssues: ["#1"],
    title: "Lua 5.2+ 'goto' / '::label::' syntax is invalid in Lua 5.1",
    description: "Lua 5.1 does not support goto statements or ::label:: markers.",
    suggestedFix: "Replace goto/labels with standard structured if/while/repeat control flow.",
  },
  {
    id: "worldmap_scrollchild_hook",
    type: "bug",
    priority: "critical",
    historicalIssues: ["#2"],
    title: "Forbidden OnMouseDown/OnMouseUp hook on WorldMapFrame.ScrollContainer.Child",
    description:
      "Hooking mouse events on WorldMapFrame.ScrollContainer.Child taints Blizzard's map canvas and breaks zone clicking.",
    suggestedFix: "Attach overlay elements without hooking OnMouseDown/OnMouseUp on ScrollContainer.Child.",
  },
  {
    id: "forbidden_set_raid_target",
    type: "bug",
    priority: "critical",
    historicalIssues: ["#3"],
    title: "Direct SetRaidTarget() call triggers ADDON_ACTION_FORBIDDEN in 1.60.1",
    description: "Calling SetRaidTarget directly from insecure addon code is blocked/forbidden in Warcraft Forever 1.60.1.",
    suggestedFix: "Use SecureActionButtonTemplate with type='macro' and macrotext='/tm N'.",
  },
  {
    id: "backdrop_on_secure_button",
    type: "bug",
    priority: "critical",
    historicalIssues: ["#3", "#25"],
    title: "BackdropTemplate combined with Secure* template causes taint",
    description:
      "Applying BackdropTemplate directly onto SecureActionButtonTemplate/SecureUnitButtonTemplate frames can taint secure execution paths.",
    suggestedFix: "Render visual backdrop on a non-secure child/outer container frame instead of the secure button.",
  },
  {
    id: "full_gc_pause",
    type: "performance",
    priority: "high",
    historicalIssues: ["#16"],
    title: "Full collectgarbage('collect') call causes in-game frame stutters",
    description: "Explicit full garbage collection pauses the WoW client main thread and causes noticeable FPS hitches.",
    suggestedFix: "Remove explicit collectgarbage('collect') calls and reuse/pool tables instead.",
  },
  {
    id: "unguarded_wipe",
    type: "compat",
    priority: "medium",
    historicalIssues: ["#50"],
    title: "Unguarded wipe() call breaks in minimal Lua 5.1 environments",
    description: "wipe() is a WoW global and may be nil in standalone Lua 5.1 test environments or early load phases.",
    suggestedFix: "Guard with `if wipe then wipe(tbl) else ... end` or clear keys with a Lua loop / table reassignment.",
  },
  {
    id: "pcall_time_date_parse",
    type: "performance",
    priority: "medium",
    historicalIssues: ["#33", "#47"],
    title: "pcall(time, {...}) in date parsing creates per-call table & pcall overhead",
    description: "Allocating date tables and invoking pcall(time, {...}) repeatedly adds GC pressure and OS locale variance.",
    suggestedFix: "Use deterministic pure-Lua Gregorian civil-date-to-Unix-epoch arithmetic.",
  },
  {
    id: "pcall_safe_getter_overhead",
    type: "performance",
    priority: "medium",
    historicalIssues: ["#33", "#65"],
    title: "Unnecessary pcall() wrapper around safe WoW getter API",
    description:
      "Wrapping safe getters like GetGuildRosterLastOnline or C_Map.GetBestMapForUnit/GetPlayerMapPosition in pcall allocates closures/frames on hot paths.",
    suggestedFix: "Guard the API existence directly (`if C_Map and C_Map.GetBestMapForUnit then ...`) instead of calling pcall.",
  },
  {
    id: "pcall_aura_scan_overhead",
    type: "performance",
    priority: "high",
    historicalIssues: ["#143"],
    title: "Expensive pcall() wrapper around aura scanning API (C_UnitAuras / UnitBuff / UnitDebuff / UnitAura)",
    description:
      "Wrapping C_UnitAuras.Get*DataByIndex or UnitBuff/UnitDebuff/UnitAura inside pcall in aura scan loops creates unnecessary per-iteration CPU and GC overhead.",
    suggestedFix:
      "Resolve `local getAura = C_UnitAuras and C_UnitAuras.GetBuffDataByIndex` (or UnitBuff/UnitDebuff) once outside the loop and invoke it directly without pcall.",
  },
  {
    id: "bogus_cleu_spellid_fallback",
    type: "bug",
    priority: "high",
    historicalIssues: ["#69"],
    title: "Bogus 'or tonumber(a1)' fallback treats CLEU spellId as damage/healing",
    description:
      "In SPELL_DAMAGE/SPELL_HEAL combat log events, a1 is spellId; falling back to tonumber(a1) inflates DPS/HPS with spell IDs.",
    suggestedFix: "Parse the exact damage/heal amount field for both 11-prefix and legacy 8-prefix CLEU tuples without falling back to a1.",
  },
  {
    id: "clear_container_in_refresh",
    type: "performance",
    priority: "high",
    historicalIssues: ["#39"],
    title: "UI:ClearContainer() inside high-frequency Refresh() causes frame churn",
    description: "Destroying and recreating UI widgets on every combat meter refresh leaks frames and spikes GC.",
    suggestedFix: "Reuse pooled bar/row frames and hide unused entries instead of calling UI:ClearContainer().",
  },
  {
    id: "nonexistent_mail_api",
    type: "bug",
    priority: "high",
    historicalIssues: ["#34"],
    title: "Call to nonexistent GetInboxMessages() method on HiveMail",
    description: "PluribusHiveMail exposes GetInbox(), not GetInboxMessages(); calling GetInboxMessages raises a nil call error.",
    suggestedFix: "Call PluribusHiveMail:GetInbox() and read msg.from or msg.sender.",
  },
  {
    id: "unguarded_c_timer",
    type: "compat",
    priority: "high",
    historicalIssues: ["#29", "#42", "#43", "#49", "#54", "#57"],
    title: "Unguarded C_Timer call without Classic 1.60.1 fallback",
    description: "C_Timer may be unavailable in strict Classic 1.60.1 contexts; calling C_Timer.After/NewTicker directly can throw a nil index error.",
    suggestedFix: "Guard with `if C_Timer and C_Timer.After then` or use `PluribusCore:After(delay, fn)` with an OnUpdate fallback.",
  },
  {
    id: "unguarded_c_chatinfo",
    type: "compat",
    priority: "high",
    historicalIssues: ["#67"],
    title: "Unguarded C_ChatInfo call without RegisterAddonMessagePrefix fallback",
    description: "C_ChatInfo may be nil on legacy Classic clients where global RegisterAddonMessagePrefix/SendAddonMessage is used.",
    suggestedFix: "Guard `if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then ... elseif RegisterAddonMessagePrefix then ... end`.",
  },
  {
    id: "unguarded_c_spell",
    type: "compat",
    priority: "high",
    historicalIssues: ["#66"],
    title: "Unguarded C_Spell call without Classic GetSpellInfo() fallback",
    description: "C_Spell.GetSpellName / C_Spell.GetSpellInfo may be nil in Classic 1.60.1; GetSpellInfo must be supported as fallback.",
    suggestedFix: "Check `if C_Spell and C_Spell.GetSpellName then ... elseif GetSpellInfo then ... end`.",
  },
  {
    id: "unguarded_c_container",
    type: "compat",
    priority: "high",
    historicalIssues: ["#30"],
    title: "Unguarded C_Container call without Classic bag API fallback",
    description: "C_Container may be nil in Classic 1.60.1; bag scans must fall back to GetContainerNumSlots / GetContainerItemInfo.",
    suggestedFix: "Guard `if C_Container and C_Container.GetContainerNumSlots then` with Classic GetContainer* fallback.",
  },
  {
    id: "unguarded_combatlog_globals",
    type: "compat",
    priority: "high",
    historicalIssues: ["#52", "#68"],
    title: "Unguarded COMBATLOG_OBJECT_* global in bit.band()",
    description: "COMBATLOG_OBJECT_AFFILIATION_* / REACTION_* globals can be nil on Classic clients, causing bit.band to fail.",
    suggestedFix: "Define local numeric bitmask fallbacks (e.g. COMBATLOG_OBJECT_AFFILIATION_MINE or 0x00000001).",
  },
  {
    id: "unscoped_common_temp_global",
    type: "bug",
    priority: "high",
    historicalIssues: ["#8", "#26"],
    title: "Accidental global assignment of common UI temp variable (sBox / cb)",
    description: "Assigning temporary UI widget variables like sBox or cb without `local` pollutes _G and causes cross-module taint/collisions.",
    suggestedFix: "Declare the variable with `local` before assignment.",
  },
  {
    id: "healbot_raw_incombat_check",
    type: "bug",
    priority: "high",
    historicalIssues: ["#48"],
    title: "Raw InCombatLockdown() in HiveHealBot misses UnitAffectingCombat transition",
    description: "During combat entry transitions UnitAffectingCombat('player') can be true before InCombatLockdown() flips.",
    suggestedFix: "Use the shared IsInCombat() helper that checks both InCombatLockdown() and UnitAffectingCombat('player').",
  },
]);

const RULE_BY_ID = new Map(STATIC_AUDIT_RULES.map((r) => [r.id, r]));

function makeFinding(ruleId, relPath, lineNo, evidenceLine, customDesc = null) {
  const rule = RULE_BY_ID.get(ruleId);
  const addon = ADDON_DIRS.find((a) => relPath.startsWith(`${a}/`)) || "";
  return {
    ruleId,
    source: "deterministic-static",
    title: rule.title,
    file: relPath,
    addon,
    type: rule.type,
    priority: rule.priority,
    complexity: 2,
    confidence: 96,
    line: lineNo,
    description: customDesc || rule.description,
    evidence: lineNo > 0 ? `${lineNo}| ${String(evidenceLine || "").trim()}` : String(evidenceLine || "").trim(),
    suggestedFix: rule.suggestedFix,
    historicalIssues: rule.historicalIssues,
  };
}

/**
 * Checks whether an enclosing line or nearby preceding lines (up to `lookback` lines,
 * stopping at a top-level function boundary when `stopAtTopFunc` is true) contain a guard.
 */
function hasNearbyGuard(codeLines, idx, guardRe, lookback = 12, { stopAtTopFunc = false } = {}) {
  const start = Math.max(0, idx - lookback);
  for (let i = idx; i >= start; i--) {
    if (guardRe.test(codeLines[i])) return true;
    if (stopAtTopFunc && i < idx && /^function\s+/.test(codeLines[i])) break;
  }
  return false;
}

/**
 * Runs all deterministic Lua 5.1, WoW 1.60.1 compatibility, taint, and performance rules
 * on a single Lua source string.
 */
export function auditLuaSource(src, relPath = "unknown.lua") {
  const normPath = String(relPath || "unknown.lua").replace(/\\/g, "/").replace(/^\/+/, "");
  const findings = [];

  // 1. Structural Lua 5.1 syntax validation
  const syntaxRes = validateLuaSource(src, normPath);
  if (!syntaxRes.ok) {
    for (const err of syntaxRes.errors) {
      const ruleId = /ScrollContainer\.Child/i.test(err) ? "worldmap_scrollchild_hook" : "lua51_syntax_error";
      findings.push(makeFinding(ruleId, normPath, 0, err, err));
    }
    return { ok: false, findings };
  }

  if (PURE_DATA_EXEMPT.has(normPath)) {
    return { ok: true, findings: [] };
  }

  const stripped = stripLuaCommentsAndStrings(src);
  const rawLines = String(src || "").split(/\r?\n/);
  const codeLines = String(stripped.code || "").split(/\r?\n/);

  // Track whether file defines a local wrapper/fallback for certain globals
  const fullCode = stripped.code || "";
  const isHealBot = normPath.endsWith("HiveHealBot.lua");
  const isCombatMeter = normPath.endsWith("HiveCombatMeter.lua");
  const isUtilityShim =
    normPath.endsWith("Core/Utilities.lua") ||
    normPath.endsWith("PluribusCore/Init.lua") ||
    normPath.endsWith("IntegrationTest.lua") ||
    normPath.endsWith("IntegrationTests.lua") ||
    normPath.endsWith("SuiteValidator.lua") ||
    normPath.endsWith("PerformanceProfiler.lua");

  let currentFnName = "";
  let inHighFreqRefresh = false;

  for (let i = 0; i < rawLines.length; i++) {
    const lineNo = i + 1;
    const raw = rawLines[i];
    const code = codeLines[i] || "";
    const trimmedRaw = raw.trim();
    const trimmedCode = code.trim();

    if (!trimmedRaw || trimmedRaw.startsWith("--")) continue;

    // Track current function context
    const fnMatch = code.match(/\bfunction\s+([A-Za-z0-9_.:]+)\s*\(/);
    if (fnMatch) {
      currentFnName = fnMatch[1];
      inHighFreqRefresh =
        isCombatMeter && /:Refresh\b|:Update\b/.test(currentFnName);
    }

    // Rule: %f[...] frontier pattern in non-comment portion of raw line
    const rawNoLineComment = raw.replace(/--.*$/, "");
    if (/%f\[/.test(rawNoLineComment)) {
      findings.push(makeFinding("lua51_frontier_pattern", normPath, lineNo, raw));
    }

    // Rule: Lua 5.2+ goto / ::label::
    if (/::[A-Za-z_][A-Za-z0-9_]*::/.test(code) || /\bgoto\s+[A-Za-z_][A-Za-z0-9_]*\b/.test(code)) {
      findings.push(makeFinding("lua51_goto_syntax", normPath, lineNo, raw));
    }

    // Rule: WorldMapFrame.ScrollContainer.Child OnMouseDown/OnMouseUp hook
    if (/WorldMapFrame\.ScrollContainer\.Child\s*[:.]\s*(?:SetScript|HookScript)\s*\(\s*["']OnMouse(?:Down|Up)["']/.test(rawNoLineComment)) {
      findings.push(makeFinding("worldmap_scrollchild_hook", normPath, lineNo, raw));
    }

    // Rule: Direct SetRaidTarget(...) call (forbidden in 1.60.1)
    if (/(?<![A-Za-z0-9_.:])SetRaidTarget\s*\(/.test(code)) {
      findings.push(makeFinding("forbidden_set_raid_target", normPath, lineNo, raw));
    }

    // Rule: BackdropTemplate combined with Secure*ButtonTemplate on same CreateFrame
    if (/CreateFrame\s*\(/.test(code) && /Secure(?:Action|Unit|Handler)[A-Za-z]*Template/.test(rawNoLineComment) && /BackdropTemplate/.test(rawNoLineComment)) {
      findings.push(makeFinding("backdrop_on_secure_button", normPath, lineNo, raw));
    }

    // Rule: Full collectgarbage("collect") in runtime code (exempt explicit dev profiler tools)
    if (!isUtilityShim && /collectgarbage\s*\(\s*["']collect["']\s*\)/.test(rawNoLineComment)) {
      findings.push(makeFinding("full_gc_pause", normPath, lineNo, raw));
    }

    // Rule: Unguarded wipe(...)
    if (/(?<![A-Za-z0-9_.:])wipe\s*\(/.test(code)) {
      const guarded = hasNearbyGuard(codeLines, i, /\b(?:if|and)\s+wipe\b|\bwipe\s+and\b|\btype\s*\(\s*wipe\s*\)/, 4);
      if (!guarded) {
        findings.push(makeFinding("unguarded_wipe", normPath, lineNo, raw));
      }
    }

    // Rule: pcall(time, { ... }) date parsing overhead
    if (/\bpcall\s*\(\s*time\s*,\s*\{/.test(code)) {
      findings.push(makeFinding("pcall_time_date_parse", normPath, lineNo, raw));
    }

    // Rule: Unnecessary pcall around safe WoW getters in hot-path modules
    if (
      /\bpcall\s*\(\s*GetGuildRosterLastOnline\b/.test(code) ||
      (normPath.endsWith("HiveForever.lua") && /\bpcall\s*\(\s*(?:C_Map\.GetBestMapForUnit|C_Map\.GetPlayerMapPosition)\b/.test(code))
    ) {
      findings.push(makeFinding("pcall_safe_getter_overhead", normPath, lineNo, raw));
    }

    // Rule: Expensive pcall around aura scanning APIs (Issue #143)
    if (
      /\bpcall\s*\(\s*(?:C_UnitAuras\.(?:GetBuffDataByIndex|GetDebuffDataByIndex|GetAuraDataByIndex)|UnitBuff|UnitDebuff|UnitAura)\b/.test(
        code
      )
    ) {
      findings.push(makeFinding("pcall_aura_scan_overhead", normPath, lineNo, raw));
    }

    // Rule: Bogus CLEU spellId-as-amount fallback (`or tonumber(a1)`)
    if (/\bor\s+tonumber\s*\(\s*a1\s*\)/.test(code)) {
      findings.push(makeFinding("bogus_cleu_spellid_fallback", normPath, lineNo, raw));
    }

    // Rule: UI:ClearContainer inside CombatMeter Refresh()
    if (inHighFreqRefresh && /ClearContainer\s*\(/.test(code)) {
      findings.push(makeFinding("clear_container_in_refresh", normPath, lineNo, raw));
    }

    // Rule: Nonexistent GetInboxMessages()
    if (/:GetInboxMessages\s*\(/.test(code)) {
      findings.push(makeFinding("nonexistent_mail_api", normPath, lineNo, raw));
    }

    // Rule: Unguarded C_Timer.After / NewTicker / NewTimer
    if (/\bC_Timer\s*\.\s*(?:After|NewTicker|NewTimer)\s*\(/.test(code)) {
      const guarded =
        hasNearbyGuard(codeLines, i, /\bC_Timer\s+and\s+C_Timer\./, 45, { stopAtTopFunc: true }) ||
        hasNearbyGuard(codeLines, i, /\bif\s+(?:not\s+\(?)?C_Timer\b/, 45, { stopAtTopFunc: true });
      if (!guarded) {
        findings.push(makeFinding("unguarded_c_timer", normPath, lineNo, raw));
      }
    }

    // Rule: Unguarded C_ChatInfo.RegisterAddonMessagePrefix / SendAddonMessage
    if (/\bC_ChatInfo\s*\.\s*(?:RegisterAddonMessagePrefix|SendAddonMessage)\s*\(/.test(code)) {
      const guarded = hasNearbyGuard(codeLines, i, /\bC_ChatInfo\b.*(?:and|then)/, 12, { stopAtTopFunc: true });
      if (!guarded) {
        findings.push(makeFinding("unguarded_c_chatinfo", normPath, lineNo, raw));
      }
    }

    // Rule: Unguarded C_Spell.GetSpellName / GetSpellInfo
    if (/\bC_Spell\s*\.\s*(?:GetSpellName|GetSpellInfo)\s*\(/.test(code)) {
      const guarded = hasNearbyGuard(codeLines, i, /\bC_Spell\b.*(?:and|then)/, 12, { stopAtTopFunc: true });
      if (!guarded) {
        findings.push(makeFinding("unguarded_c_spell", normPath, lineNo, raw));
      }
    }

    // Rule: Unguarded C_Container.*
    if (/\bC_Container\s*\.\s*[A-Za-z0-9_]+\s*\(/.test(code)) {
      const guarded = hasNearbyGuard(codeLines, i, /\bC_Container\b.*(?:and|then)/, 20, { stopAtTopFunc: true });
      if (!guarded) {
        findings.push(makeFinding("unguarded_c_container", normPath, lineNo, raw));
      }
    }

    // Rule: Unguarded COMBATLOG_OBJECT_* directly inside bit.band(...)
    if (/\bbit\.band\s*\([^)]*COMBATLOG_OBJECT_(?:AFFILIATION|REACTION)_[A-Z_]+/.test(code)) {
      findings.push(makeFinding("unguarded_combatlog_globals", normPath, lineNo, raw));
    }

    // Rule: Accidental global assignment of common UI temp variables (`sBox = ...` or `cb = ...`)
    if (/^\s*(?:sBox|cb)\s*=(?!=)/.test(trimmedCode) && !/\blocal\s+(?:sBox|cb)\b/.test(fullCode)) {
      findings.push(makeFinding("unscoped_common_temp_global", normPath, lineNo, raw));
    }

    // Rule: Raw InCombatLockdown() inside HiveHealBot outside its IsInCombat() helper
    if (isHealBot && /\bInCombatLockdown\s*\(/.test(code) && !/function\s+IsInCombat/.test(currentFnName)) {
      const isHelperLine = /\bUnitAffectingCombat\b/.test(code) || hasNearbyGuard(codeLines, i, /\bfunction\s+IsInCombat\b/, 4);
      if (!isHelperLine) {
        findings.push(makeFinding("healbot_raw_incombat_check", normPath, lineNo, raw));
      }
    }
  }

  // Deduplicate identical (ruleId, line) findings
  const deduped = [];
  const seen = new Set();
  for (const f of findings) {
    const key = `${f.ruleId}:${f.file}:${f.line}`;
    if (seen.has(key)) continue;
    seen.add(key);
    deduped.push(f);
  }

  return { ok: deduped.length === 0, findings: deduped };
}

/**
 * Collects all editable runtime Lua files across the Pluribus Suite.
 */
export function collectRuntimeLuaFiles(repoRoot) {
  const results = [];
  const walk = (dirRel) => {
    const abs = path.join(repoRoot, dirRel);
    if (!fs.existsSync(abs)) return;
    for (const entry of fs.readdirSync(abs, { withFileTypes: true })) {
      if (entry.name.startsWith(".") || entry.name === "node_modules") continue;
      const rel = `${dirRel}/${entry.name}`;
      if (entry.isDirectory()) {
        walk(rel);
      } else if (entry.name.endsWith(".lua") && isAllowedEditPath(rel) && !PURE_DATA_EXEMPT.has(rel)) {
        results.push(rel);
      }
    }
  };
  for (const addon of ADDON_DIRS) {
    if (addon === "PluribusDB") continue;
    walk(addon);
  }
  return results.sort();
}

/**
 * Runs the zero-AI static bug, compatibility & performance audit across all or selected Lua files.
 */
export function runStaticLuaAudit(
  repoRoot = path.resolve(__dirname, "../.."),
  { targetFiles = null, quiet = false } = {}
) {
  const files = Array.isArray(targetFiles) && targetFiles.length > 0
    ? targetFiles
        .map((f) => String(typeof f === "string" ? f : f.path).replace(/\\/g, "/").replace(/^\/+/, ""))
        .filter((f) => f.endsWith(".lua") && isAllowedEditPath(f) && fs.existsSync(path.join(repoRoot, f)))
    : collectRuntimeLuaFiles(repoRoot);

  const findings = [];
  for (const rel of files) {
    const src = fs.readFileSync(path.join(repoRoot, rel), "utf8");
    const res = auditLuaSource(src, rel);
    if (res.findings.length > 0) {
      findings.push(...res.findings);
    }
  }

  const ok = findings.length === 0;
  if (!quiet) {
    console.log("========================================================================");
    console.log("  Pluribus Zero-AI Static Bug, Compat & Performance Audit");
    console.log("========================================================================");
    console.log(`  Lua files scanned  : ${files.length}`);
    console.log(`  Rules enforced     : ${STATIC_AUDIT_RULES.length}`);
    console.log(`  Findings           : ${findings.length}`);
    if (!ok) {
      for (const f of findings.slice(0, 30)) {
        console.error(`    - [${f.ruleId}] ${f.file}:${f.line} — ${f.title}`);
      }
    } else {
      console.log("  RESULT: PASS — Zero static Lua 5.1 / 1.60.1 / taint / perf violations!");
    }
    console.log("========================================================================");
  }

  return {
    ok,
    filesScanned: files.length,
    rulesCount: STATIC_AUDIT_RULES.length,
    findings,
    ruleIds: STATIC_AUDIT_RULES.map((r) => r.id),
  };
}

if (process.argv[1] && path.resolve(process.argv[1]) === __filename) {
  const res = runStaticLuaAudit();
  process.exit(res.ok ? 0 : 1);
}
