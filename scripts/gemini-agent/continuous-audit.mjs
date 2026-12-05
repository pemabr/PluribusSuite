#!/usr/bin/env node
/**
 * Autonomous Periodic Bug & Optimization Discovery Scanner ("Continuous Development")
 *
 * Runs on a schedule (every 6 hours) and systematically rotates across all non-DB Pluribus*
 * Lua modules and Python generator scripts in `tools/`, using ONLY the free-tier Gemini quota:
 *  1. Checks open issue queue backpressure (skips if enough open audit/ready issues already exist).
 *  2. Selects the next batch of codebase files via a persistent rotating cursor (stored in budget.json)
 *     so every addon & module gets audited continuously over time.
 *  3. Runs static WoW 1.60.1 simulator performance telemetry (slow OnUpdate / frame deltas) +
 *     Gemini code analysis to discover concrete bugs, combat-lockdown hazards, nil-safety flaws,
 *     CPU/memory optimizations, and high-value QoL/UX improvements.
 *  4. Filters out low-confidence noise and deduplicates against existing open issues via fingerprints.
 *  5. Creates cleanly labeled `source:auto-audit` + `status:triaged` GitHub issues for maintainer review.
 */
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { getModelCatalog, loadBudgetState, saveBudgetState, formatBudgetMarkdown } from "./budget.mjs";
import { createGitHubClient } from "./github-api.mjs";
import { ADDON_DIRS, isAllowedEditPath } from "./lua-validator.mjs";
import { isTransientUnavailableError } from "./gemini-client.mjs";
import {
  buildOrUpdateCodeIndex,
  filterUnauditedOrChangedFiles,
  formatMemoryIndexMarkdown,
  loadCodeIndex,
  loadMemoryState,
  markFilesAudited,
  recordMemorySavings,
  retrieveRelevantMemory,
  saveCodeIndex,
  saveMemoryState,
} from "./memory-index.mjs";
import { runWowSimulation } from "../../tools/wow-simulator/run_wow_sim.mjs";

const __filename = fileURLToPath(import.meta.url);
const REPO_ROOT = path.resolve(process.env.REPO_ROOT || process.cwd());

export const AUTO_AUDIT_MARKER = "<!-- pluribus-auto-audit -->";
export const DEFAULT_MAX_OPEN_AUDIT_ISSUES = 4;
export const DEFAULT_MAX_OPEN_READY_QUEUE = 8;
export const DEFAULT_MAX_NEW_ISSUES_PER_RUN = 2;
export const DEFAULT_MIN_CONFIDENCE = 75;
export const DEFAULT_FILES_PER_BATCH = 3;

const VALID_TYPES = new Set(["bug", "performance", "enhancement", "compat"]);
const VALID_PRIORITIES = new Set(["critical", "high", "medium", "low"]);

export function computeFindingFingerprint({ addon = "", file = "", type = "bug", title = "" } = {}) {
  const norm = (s) =>
    String(s || "")
      .toLowerCase()
      .replace(/[^a-z0-9/_-]+/g, " ")
      .trim()
      .replace(/\s+/g, "-")
      .slice(0, 64);
  return `${norm(addon)}:${norm(file)}:${norm(type)}:${norm(title)}`;
}

export function extractExistingAuditFingerprints(openIssues = []) {
  const fps = new Set();
  const normalizedTitles = new Set();
  for (const iss of openIssues || []) {
    if (!iss || iss.pull_request) continue;
    const titleNorm = String(iss.title || "")
      .toLowerCase()
      .replace(/^\[auto-audit\]\s*/i, "")
      .replace(/[^a-z0-9]+/g, " ")
      .trim();
    if (titleNorm) normalizedTitles.add(titleNorm);

    const body = String(iss.body || "");
    const m = body.match(/<!--\s*pluribus-auto-audit:fp=([^\s>]+)\s*-->/);
    if (m && m[1]) fps.add(m[1].toLowerCase());
  }
  return { fingerprints: fps, normalizedTitles };
}

export function evaluateQueueBackpressure(
  openIssues = [],
  {
    maxOpenAuditIssues = DEFAULT_MAX_OPEN_AUDIT_ISSUES,
    maxOpenReadyQueue = DEFAULT_MAX_OPEN_READY_QUEUE,
  } = {}
) {
  let openAuditCount = 0;
  let openReadyCount = 0;

  for (const iss of openIssues || []) {
    if (!iss || iss.pull_request) continue;
    const labels = new Set((iss.labels || []).map((l) => (typeof l === "string" ? l : l.name).toLowerCase()));
    if (labels.has("source:auto-audit") || String(iss.body || "").includes(AUTO_AUDIT_MARKER)) {
      openAuditCount++;
    }
    if (labels.has("status:triaged") || labels.has("status:ready-for-ai")) {
      openReadyCount++;
    }
  }

  if (openAuditCount >= maxOpenAuditIssues) {
    return {
      shouldScan: false,
      openAuditCount,
      openReadyCount,
      reason: `Queue backpressure: ${openAuditCount}/${maxOpenAuditIssues} open auto-audit issues already awaiting review`,
    };
  }
  if (openReadyCount >= maxOpenReadyQueue) {
    return {
      shouldScan: false,
      openAuditCount,
      openReadyCount,
      reason: `Queue backpressure: ${openReadyCount}/${maxOpenReadyQueue} total triaged issues already open`,
    };
  }
  return {
    shouldScan: true,
    openAuditCount,
    openReadyCount,
    remainingAuditSlots: Math.max(0, maxOpenAuditIssues - openAuditCount),
    reason: `Queue has capacity (${openAuditCount}/${maxOpenAuditIssues} auto-audit, ${openReadyCount}/${maxOpenReadyQueue} total triaged)`,
  };
}

/**
 * Selects the next rotating batch of auditable files so every module in the suite
 * is scanned systematically without repeating the same files every run.
 */
export function selectRotatingAuditBatch(
  files = [],
  {
    cursor = 0,
    batchSize = DEFAULT_FILES_PER_BATCH,
    maxBatchChars = 85_000,
    focusAddon = "",
  } = {}
) {
  const filtered = files
    .filter((f) => {
      if (!f || !f.path) return false;
      if (focusAddon && !f.path.startsWith(`${focusAddon}/`)) return false;
      return true;
    })
    .sort((a, b) => a.path.localeCompare(b.path));

  if (filtered.length === 0) {
    return { selected: [], nextCursor: 0 };
  }

  const start = ((Number(cursor) || 0) % filtered.length + filtered.length) % filtered.length;
  const selected = [];
  let chars = 0;
  let steps = 0;

  while (steps < filtered.length && selected.length < batchSize) {
    const item = filtered[(start + steps) % filtered.length];
    steps++;
    const estSize = Number(item.bytes) || 0;
    if (selected.length > 0 && chars + estSize > maxBatchChars) {
      continue;
    }
    selected.push(item);
    chars += estSize;
  }

  const nextCursor = (start + Math.max(1, steps)) % filtered.length;
  return { selected, nextCursor };
}

/**
 * Filters raw Gemini audit findings for high confidence, valid editable paths,
 * and deduplication against existing open GitHub issues.
 */
export function filterAndRankAuditFindings(
  rawFindings = [],
  {
    openIssues = [],
    minConfidence = DEFAULT_MIN_CONFIDENCE,
    maxResults = DEFAULT_MAX_NEW_ISSUES_PER_RUN,
  } = {}
) {
  const { fingerprints, normalizedTitles } = extractExistingAuditFingerprints(openIssues);
  const seenBatchFps = new Set();

  const priorityRank = { critical: 4, high: 3, medium: 2, low: 1 };
  const valid = [];

  for (const item of rawFindings || []) {
    if (!item || typeof item !== "object") continue;
    const confidence = Number(item.confidence) || 0;
    if (confidence < minConfidence) continue;

    const file = String(item.file || "").trim().replace(/^\/+/, "");
    if (!file || !isAllowedEditPath(file)) continue;

    const title = String(item.title || "").trim();
    const description = String(item.description || "").trim();
    if (title.length < 10 || description.length < 25) continue;

    const typeRaw = String(item.type || "bug").toLowerCase();
    const type = VALID_TYPES.has(typeRaw) ? typeRaw : "bug";
    const prioRaw = String(item.priority || "medium").toLowerCase();
    const priority = VALID_PRIORITIES.has(prioRaw) ? prioRaw : "medium";
    const complexity = Math.min(5, Math.max(1, Math.round(Number(item.complexity) || 3)));

    const inferredAddon =
      ADDON_DIRS.find((a) => file.startsWith(`${a}/`)) ||
      (ADDON_DIRS.includes(item.addon) ? item.addon : "");

    const fp = computeFindingFingerprint({ addon: inferredAddon, file, type, title });
    const titleNorm = title.toLowerCase().replace(/[^a-z0-9]+/g, " ").trim();

    if (fingerprints.has(fp) || seenBatchFps.has(fp) || normalizedTitles.has(titleNorm)) {
      continue;
    }
    seenBatchFps.add(fp);

    valid.push({
      title,
      file,
      addon: inferredAddon,
      type,
      priority,
      complexity,
      confidence,
      description,
      suggestedFix: String(item.suggestedFix || "").trim(),
      evidence: String(item.evidence || "").trim(),
      fingerprint: fp,
    });
  }

  valid.sort((a, b) => {
    const pDiff = (priorityRank[b.priority] || 0) - (priorityRank[a.priority] || 0);
    if (pDiff !== 0) return pDiff;
    return b.confidence - a.confidence;
  });

  return valid.slice(0, Math.max(0, maxResults));
}

export function buildAuditIssuePayload(finding) {
  const title = `[Auto-Audit] ${finding.title}`;
  const labels = [
    "source:auto-audit",
    "status:triaged",
    `type:${finding.type}`,
    `priority:${finding.priority}`,
    `complexity:${finding.complexity}`,
  ];
  if (finding.addon) labels.push(`addon:${finding.addon}`);

  const body = [
    AUTO_AUDIT_MARKER,
    `<!-- pluribus-auto-audit:fp=${finding.fingerprint} -->`,
    `Automatically discovered during periodic codebase health & optimization scanning (confidence: **${finding.confidence}%**).`,
    "",
    `- **Target File:** \`${finding.file}\``,
    finding.addon ? `- **Addon:** \`${finding.addon}\`` : null,
    `- **Category:** \`type:${finding.type}\` · **Priority:** \`priority:${finding.priority}\` · **Complexity:** \`${finding.complexity}/5\``,
    "",
    "### Problem / Optimization Opportunity",
    finding.description,
    "",
    finding.evidence ? `### Code Evidence\n\`\`\`lua\n${finding.evidence.slice(0, 1200)}\n\`\`\`\n` : null,
    finding.suggestedFix ? `### Suggested Fix\n${finding.suggestedFix}\n` : null,
    "### Acceptance Criteria",
    "- Apply a minimal, clean Lua 5.1 / Warcraft Forever 1.60.1 (Interface 16001) fix.",
    "- Ensure `npm run test:curseforge`, `npm run test:wow`, and `npm test` all pass with zero combat-lockdown violations, nil errors, or UI taint.",
  ]
    .filter((line) => line !== null)
    .join("\n");

  return { title, body, labels };
}

function listAuditableFiles(repoRoot) {
  const results = [];
  const walk = (dirRel) => {
    const abs = path.join(repoRoot, dirRel);
    if (!fs.existsSync(abs)) return;
    for (const entry of fs.readdirSync(abs, { withFileTypes: true })) {
      if (entry.name.startsWith(".") || entry.name === "__pycache__" || entry.name === "node_modules") continue;
      const rel = `${dirRel}/${entry.name}`;
      if (entry.isDirectory()) {
        walk(rel);
      } else if (/\.(lua|py)$/i.test(entry.name) && isAllowedEditPath(rel)) {
        const sz = fs.statSync(path.join(repoRoot, rel)).size;
        // Skip tiny stubs (< 1.5KB) and massive data tables (> 120KB)
        if (sz >= 1_500 && sz <= 120_000) {
          results.push({ path: rel, bytes: sz });
        }
      }
    }
  };
  for (const addon of ADDON_DIRS) {
    if (addon === "PluribusDB") continue;
    walk(addon);
  }
  if (fs.existsSync(path.join(repoRoot, "tools"))) walk("tools");
  return results;
}

function appendSummary(md) {
  if (process.env.GITHUB_STEP_SUMMARY) {
    fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY, md + "\n\n", "utf8");
  }
}

async function ensureAuditLabels(gh, labels) {
  const palette = {
    "source:auto-audit": ["006b75", "Automatically discovered by periodic bug & optimization scanner"],
    "status:triaged": ["1d76db", "Triaged with labels and ready for maintainer review"],
    "type:bug": ["d73a4a", "Bug or runtime error"],
    "type:performance": ["d93f0b", "CPU, memory, or frame-rate optimization"],
    "type:enhancement": ["a2eeef", "Feature or UX improvement"],
    "type:compat": ["fbca04", "Warcraft Forever 1.60.1 API / Lua 5.1 compatibility"],
    "priority:critical": ["b60205", "Critical crash, taint, or combat lockdown hazard"],
    "priority:high": ["d93f0b", "High-impact bug or performance issue"],
    "priority:medium": ["fbca04", "Moderate bug or optimization"],
    "priority:low": ["c2e0c6", "Low-priority polish or minor optimization"],
  };
  for (const lbl of labels) {
    const [color, desc] = palette[lbl] || ["1d76db", `Pluribus label ${lbl}`];
    await gh.ensureLabel(lbl, color, desc);
  }
}

async function main() {
  const { Type } = await import("@google/genai");
  const { createGeminiClient, generateWithBudget } = await import("./gemini-client.mjs");

  const AUDIT_SCHEMA = {
    type: Type.OBJECT,
    properties: {
      findings: {
        type: Type.ARRAY,
        items: {
          type: Type.OBJECT,
          properties: {
            title: { type: Type.STRING, description: "Concise, specific issue title (10-80 chars)." },
            file: { type: Type.STRING, description: "Exact repository-relative file path from the provided batch." },
            addon: { type: Type.STRING, description: "Owning Pluribus* addon folder name (or empty for tools/)." },
            type: { type: Type.STRING, description: "One of: bug, performance, enhancement, compat" },
            priority: { type: Type.STRING, description: "One of: critical, high, medium, low" },
            complexity: { type: Type.INTEGER, description: "Estimated complexity 1 (trivial) to 5 (complex)" },
            confidence: { type: Type.INTEGER, description: "Confidence 0-100 that this is a real, high-value fix." },
            description: { type: Type.STRING, description: "Clear explanation of the bug or optimization and its in-game impact." },
            evidence: { type: Type.STRING, description: "Short exact code snippet (3-12 lines) demonstrating the issue." },
            suggestedFix: { type: Type.STRING, description: "Concrete, Lua 5.1 & WoW 1.60.1 safe fix strategy." },
          },
          required: ["title", "file", "type", "priority", "complexity", "confidence", "description", "suggestedFix"],
        },
      },
      summary: { type: Type.STRING, description: "1-2 sentence audit summary of the scanned files." },
    },
    required: ["findings", "summary"],
  };

  const budgetFile = process.env.BUDGET_STATE_FILE || path.resolve(".ai-state/budget.json");
  const codeIndexFile = process.env.CODE_INDEX_FILE || path.resolve(".ai-state/code-index.json");
  const memoryStateFile = process.env.MEMORY_STATE_FILE || path.resolve(".ai-state/memory.json");
  const focusAddon = String(process.env.AUDIT_FOCUS_ADDON || "").trim();
  const focusMode = String(process.env.AUDIT_FOCUS_MODE || "all").trim().toLowerCase();
  const maxOpenAudit = Math.max(1, Number(process.env.AUDIT_MAX_OPEN_ISSUES || DEFAULT_MAX_OPEN_AUDIT_ISSUES));
  const maxOpenReady = Math.max(2, Number(process.env.AUDIT_MAX_OPEN_READY || DEFAULT_MAX_OPEN_READY_QUEUE));
  const maxNewPerRun = Math.max(1, Number(process.env.AUDIT_MAX_NEW_PER_RUN || DEFAULT_MAX_NEW_ISSUES_PER_RUN));
  const minConfidence = Math.max(50, Number(process.env.AUDIT_MIN_CONFIDENCE || DEFAULT_MIN_CONFIDENCE));

  const catalog = getModelCatalog(process.env);
  const budgetState = loadBudgetState(budgetFile, new Date(), catalog);
  let codeIndex = loadCodeIndex(codeIndexFile);
  const memoryState = loadMemoryState(memoryStateFile, new Date());
  const runSavings = { tokensSaved: 0, unchangedFilesSkipped: 0 };

  try {
    const indexUpdate = buildOrUpdateCodeIndex(REPO_ROOT, codeIndex, new Date());
    codeIndex = indexUpdate.index;
    console.log(
      `[Index] ${indexUpdate.stats.totalFiles} files indexed (${indexUpdate.stats.reused} reused via SHA-256, ${indexUpdate.stats.reindexed} updated).`
    );

    const gh = createGitHubClient();
    const openIssues = await gh.listOpenIssues();

    const bp = evaluateQueueBackpressure(openIssues, {
      maxOpenAuditIssues: maxOpenAudit,
      maxOpenReadyQueue: maxOpenReady,
    });
    if (!bp.shouldScan) {
      console.log(`[Continuous Audit] Skipping scan: ${bp.reason}`);
      appendSummary(
        `### Continuous Bug & Optimization Audit: Skipped (Backpressure)\n- ${bp.reason}\n\n${formatBudgetMarkdown(budgetState, new Date(), catalog)}\n\n${formatMemoryIndexMarkdown(codeIndex, memoryState, runSavings)}`
      );
      return;
    }

    const allFiles = listAuditableFiles(REPO_ROOT);
    let candidateFiles = allFiles;
    if (!focusAddon) {
      const { due, skipped } = filterUnauditedOrChangedFiles(allFiles, {
        index: codeIndex,
        memory: memoryState,
        now: new Date(),
      });
      if (skipped.length > 0) {
        const estSaved = skipped.reduce((acc, f) => acc + Math.round((f.bytes || 4000) / 3.8), 0);
        runSavings.unchangedFilesSkipped = skipped.length;
        runSavings.tokensSaved += estSaved;
        recordMemorySavings(memoryState, {
          unchangedFilesSkipped: skipped.length,
          tokensSaved: estSaved,
        });
        console.log(
          `[Memory] Skipping ${skipped.length} unchanged, recently audited file(s) (~${estSaved} est. tokens saved).`
        );
      }
      if (due.length === 0) {
        console.log("[Continuous Audit] All auditable files are unchanged since their last clean audit — 0 API tokens spent.");
        appendSummary(
          `### Continuous Bug & Optimization Audit: All Files Fresh & Unchanged (0 Tokens Spent)\n- Skipped ${skipped.length} unchanged file(s) using SHA-256 audit memory.\n\n${formatBudgetMarkdown(budgetState, new Date(), catalog)}\n\n${formatMemoryIndexMarkdown(codeIndex, memoryState, runSavings)}`
        );
        return;
      }
      candidateFiles = due;
    }

    const currentCursor = Number(budgetState.auditCursor) || 0;
    const { selected, nextCursor } = selectRotatingAuditBatch(candidateFiles, {
      cursor: currentCursor,
      batchSize: DEFAULT_FILES_PER_BATCH,
      maxBatchChars: 85_000,
      focusAddon,
    });

    if (selected.length === 0) {
      console.log("[Continuous Audit] No matching files found to audit.");
      return;
    }

    // Gather live WoW 1.60.1 simulator performance telemetry as grounding context!
    let simTelemetry = "";
    try {
      const sim = runWowSimulation(REPO_ROOT, { quiet: true });
      const m = sim.metrics || {};
      simTelemetry = [
        `WoW 1.60.1 Simulator Telemetry:`,
        `- Modules booted: ${m.loadedModules || 0}/14`,
        `- Frame count: ${m.totalFrames || 0} (3-cycle leak delta: +${m.frameLeakDelta || 0})`,
        `- Max OnUpdate tick: ${Number(m.maxOnUpdateMs || 0).toFixed(2)}ms @ ${m.slowestOnUpdateSrc || "n/a"}`,
        `- HiveMind comms peak: ${m.commsPeakPerSec || 0}/s`,
        sim.failures?.length ? `- Active simulator failures: ${sim.failures.slice(0, 5).join("; ")}` : "- Active simulator failures: 0",
      ].join("\n");
    } catch {
      // Non-fatal
    }

    const filesContent = selected
      .map((f) => {
        const content = fs.readFileSync(path.join(REPO_ROOT, f.path), "utf8").slice(0, 32_000);
        return `=== FILE: ${f.path} ===\n${content}\n=== END FILE: ${f.path} ===`;
      })
      .join("\n\n");

    const memoryCtx = retrieveRelevantMemory(memoryState, {
      addons: selected.map((f) => codeIndex.files[f.path]?.addon).filter(Boolean),
      files: selected.map((f) => f.path),
      maxLessons: 5,
      maxChars: 1400,
    });

    const focusHint =
      focusMode === "bugs"
        ? "Focus strictly on concrete bugs, nil dereferences, combat lockdown violations, and Lua 5.1 hazards."
        : focusMode === "performance"
        ? "Focus strictly on OnUpdate CPU hotspots, per-frame table/closure allocations, frame leaks, and comms throttling optimizations."
        : focusMode === "enhancements"
        ? "Focus on high-value in-game usability, reliability, and UX improvements that require zero breaking changes."
        : "Find the highest-impact concrete bugs, combat-lockdown hazards, nil-safety flaws, CPU/memory/frame-leak optimizations, or meaningful UX improvements.";

    const ai = createGeminiClient();
    const res = await generateWithBudget({
      ai,
      budgetState,
      task: "continuous_audit",
      priority: "low",
      complexity: 3,
      systemInstruction: [
        "You are an autonomous principal engineer continuously auditing the Pluribus WoW Addon Suite (Warcraft Forever 1.60.1, Interface 16001, Lua 5.1).",
        focusHint,
        "STRICT QUALITY BAR:",
        "1. Only emit findings with confidence >= 75 that represent genuine, verifiable bugs or meaningful optimizations/improvements.",
        "2. NEVER emit cosmetic style nits, variable renames, comment-only changes, or speculative rewrites.",
        "3. NEVER suggest editing PluribusDB/ or PluribusNavigation/Data/ExtractedNavMesh.lua (generated locally).",
        "4. NEVER suggest hooking OnMouseDown/OnMouseUp on WorldMapFrame.ScrollContainer.Child.",
        "5. If the scanned files are clean and have no meaningful issues, return findings: [].",
        "6. Return at most 3 highest-impact findings across the scanned batch.",
      ].join("\n"),
      contents: [
        simTelemetry,
        memoryCtx.markdown || "",
        `Scanned Batch (${selected.map((f) => f.path).join(", ")}):`,
        filesContent,
      ]
        .filter(Boolean)
        .join("\n\n"),
      responseSchema: AUDIT_SCHEMA,
      timeoutMs: 6 * 60_000,
    });

    budgetState.auditCursor = focusAddon ? currentCursor : nextCursor;
    const rawFindings = res.parsed?.findings || [];
    const allowedSlots = Math.min(maxNewPerRun, bp.remainingAuditSlots || maxNewPerRun);
    const curated = filterAndRankAuditFindings(rawFindings, {
      openIssues,
      minConfidence,
      maxResults: allowedSlots,
    });

    const createdIssues = [];
    for (const finding of curated) {
      const payload = buildAuditIssuePayload(finding);
      await ensureAuditLabels(gh, payload.labels);
      const created = await gh.createIssue(payload.title, payload.body, payload.labels);
      createdIssues.push({ number: created.number, title: payload.title, priority: finding.priority });
      console.log(`[Continuous Audit] Created issue #${created.number}: ${payload.title}`);
    }

    // Record SHA-256 hashes of audited files so future runs skip them until their content actually changes!
    const findingFileSet = new Set(curated.map((c) => c.file));
    markFilesAudited(
      memoryState,
      selected.map((f) => ({
        path: f.path,
        hash: codeIndex.files[f.path]?.hash || f.hash || "",
        status: findingFileSet.has(f.path) ? "findings_opened" : "clean",
      })),
      new Date()
    );
    budgetState.auditRunsToday = (budgetState.auditRunsToday || 0) + 1;
    budgetState.runsToday = (budgetState.runsToday || 0) + 1;

    appendSummary(
      [
        `### Continuous Bug & Optimization Audit Complete`,
        `- **Scanned files:** ${selected.map((f) => `\`${f.path}\``).join(", ")}`,
        `- **Model used:** \`${res.model} (${res.thinkingLevel})\` (free tier)`,
        `- **Findings created:** ${createdIssues.length} (from ${rawFindings.length} raw candidate(s))`,
        ...createdIssues.map((i) => `  - #${i.number}: ${i.title} (\`${i.priority}\`)`),
        res.parsed?.summary ? `- **Audit summary:** ${res.parsed.summary}` : "",
        "",
        formatBudgetMarkdown(budgetState, new Date(), catalog),
        "",
        formatMemoryIndexMarkdown(codeIndex, memoryState, runSavings),
      ]
        .filter(Boolean)
        .join("\n")
    );
  } catch (err) {
    if (err?.code === "BUDGET_EXHAUSTED") {
      console.log("[Continuous Audit] Free-tier daily quota exhausted; will resume automatically after PT midnight.");
      appendSummary(`### Continuous Audit: Paused (Daily Free Quota Exhausted)\n${formatBudgetMarkdown(budgetState, new Date(), catalog)}`);
      return;
    }
    if (isTransientUnavailableError(err)) {
      console.warn(`[Continuous Audit] Gemini API temporarily unavailable (503/high demand): ${err.message}; exiting cleanly.`);
      appendSummary(
        `### Continuous Audit: Deferred (Gemini API Temporarily Unavailable / 503)\n- Will resume cleanly on the next scheduled audit sweep.\n\n${formatBudgetMarkdown(budgetState, new Date(), catalog)}`
      );
      return;
    }
    throw err;
  } finally {
    saveBudgetState(budgetFile, budgetState, new Date());
    saveCodeIndex(codeIndexFile, codeIndex, new Date());
    saveMemoryState(memoryStateFile, memoryState, new Date());
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === __filename) {
  main().catch((err) => {
    console.error("[Continuous Audit Fatal]", err);
    process.exit(1);
  });
}
