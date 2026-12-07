#!/usr/bin/env node
/**
 * Autonomous Post-Push Bug & Optimization Discovery Scanner
 *
 * Runs all 36 checks sequentially after every push to `main` across a deterministic 12 × 3 matrix:
 *   - 12 targets: all 11 individual Pluribus* plugins + 1 whole-picture `WholeSuite` scan
 *   -  3 focus modes: `bugs`, `performance`, `enhancements`
 *   - Every consecutive check switches BOTH plugin target and focus mode; all 36 unique
 *     `(target, focus)` pairs execute one after another per push.
 *
 * Using ONLY the free-tier Gemini quota:
 *  1. Builds the ordered 36-slot sweep starting from the persistent `auditSlotCursor` (`budget.json`),
 *     with per-slot file cursors and per-focus SHA-256 freshness (`memory.json`) so unchanged files
 *     spend 0 API tokens while modified files are prioritized first.
 *  2. Loads ALL open GitHub issues (paginated), recent closed issues, and the persistent
 *     `reportedFindings` ledger, passing a compact anti-duplicate digest into Gemini AND
 *     enforcing multi-signal structural + semantic deduplication across all 36 sequential checks.
 *  3. Runs static WoW 1.60.1 simulator performance telemetry + Gemini code analysis.
 *  4. Creates cleanly labeled `source:auto-audit` + `status:triaged` GitHub issues for
 *     every verified non-duplicate finding (no artificial issue cap by default).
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
  formatCompactIndexSummary,
  formatMemoryIndexMarkdown,
  formatNumberedLines,
  loadCodeIndex,
  loadMemoryState,
  markFilesAudited,
  recordMemorySavings,
  recordReportedAuditFinding,
  retrieveRelevantMemory,
  saveCodeIndex,
  saveMemoryState,
} from "./memory-index.mjs";
import { runWowSimulation } from "../../tools/wow-simulator/run_wow_sim.mjs";
import { runStaticLuaAudit, STATIC_AUDIT_RULES } from "../../tools/wow-simulator/static_audit.mjs";
import {
  analyzeFindingTestCoverage,
  formatTestCoverageGapMarkdown,
  loadTestCorpus,
} from "../../tools/wow-simulator/test_coverage_analyzer.mjs";

const __filename = fileURLToPath(import.meta.url);
const REPO_ROOT = path.resolve(process.env.REPO_ROOT || process.cwd());

export const AUTO_AUDIT_MARKER = "<!-- pluribus-auto-audit -->";
export const WHOLE_SUITE_TARGET = "WholeSuite";
export const AUDIT_TARGETS = Object.freeze([...ADDON_DIRS, WHOLE_SUITE_TARGET]);
export const AUDIT_FOCUS_MODES = Object.freeze(["bugs", "performance", "enhancements"]);
export const TOTAL_DAILY_SLOTS = AUDIT_TARGETS.length * AUDIT_FOCUS_MODES.length; // 12 * 3 = 36

// 0 means unlimited (no artificial cap); explicit positive limits are still honored if provided.
export const DEFAULT_MAX_OPEN_AUDIT_ISSUES = 0;
export const DEFAULT_MAX_OPEN_READY_QUEUE = 0;
export const DEFAULT_MAX_NEW_ISSUES_PER_RUN = 0;
export const DEFAULT_MIN_CONFIDENCE = 75;
export const DEFAULT_FILES_PER_BATCH = 4;

const MIN_AUDITABLE_BYTES = 500;
const MAX_AUDITABLE_BYTES = 350_000;
const VALID_TYPES = new Set(["bug", "performance", "enhancement", "compat"]);
const VALID_PRIORITIES = new Set(["critical", "high", "medium", "low"]);

const DEDUP_STOPWORDS = new Set([
  "the", "and", "for", "with", "from", "that", "this", "into", "when", "during",
  "issue", "auto", "audit", "fix", "add", "use", "using", "avoid", "prevent",
  "ensure", "handle", "missing", "potential", "possible", "could", "should",
  "would", "does", "not", "without", "instead", "before", "after", "inside",
  "causes", "cause", "calling", "calls", "call", "function", "local", "return",
  "lua", "file", "line", "lines", "code", "pluribus", "addon", "module", "check",
  "value", "error", "errors", "table", "frame", "data", "state", "update", "make",
  "also", "only", "still", "when", "where", "which", "while", "each", "every",
  "more", "most", "some", "such", "than", "then", "them", "they", "their", "there",
  "been", "being", "have", "has", "had", "will", "can", "may", "might", "must",
  "needs", "need", "improve", "improvement", "optimize", "optimization",
]);

const GENERIC_CODE_SYMBOLS = new Set([
  "incombatlockdown",
  "createframe",
  "getglobal",
  "table.insert",
  "table.remove",
  "table.sort",
  "table.concat",
  "string.format",
  "string.match",
  "string.gmatch",
  "string.gsub",
  "string.find",
  "string.lower",
  "string.upper",
  "math.floor",
  "math.ceil",
  "math.max",
  "math.min",
  "math.abs",
  "tonumber",
  "tostring",
  "ipairs",
  "unpack",
  "select",
  "xpcall",
  "setmetatable",
  "getmetatable",
  "addon_action_blocked",
  "player_regen_enabled",
  "player_regen_disabled",
  "variables_loaded",
  "addon_loaded",
]);

function parseOptionalLimit(raw, fallback = 0) {
  if (raw === undefined || raw === null || String(raw).trim() === "") return fallback;
  const n = Number(raw);
  if (!Number.isFinite(n) || n <= 0) return 0;
  return Math.floor(n);
}

function normalizeRelPath(p) {
  return String(p || "").trim().replace(/\\/g, "/").replace(/^\/+/, "");
}

/**
 * Builds the deterministic 36-slot (12 targets × 3 focus modes) daily rotation matrix.
 * Bijection over Z_12 × Z_3:
 *  - Every `(target, focus)` pair occurs exactly once per 36-run cycle.
 *  - Every consecutive slot (including wraparound 35 -> 0) changes BOTH target and focus.
 */
export function buildDailyAuditMatrix() {
  const targetCount = AUDIT_TARGETS.length;
  const focusCount = AUDIT_FOCUS_MODES.length;
  const total = targetCount * focusCount;
  const matrix = [];

  for (let slot = 0; slot < total; slot++) {
    const target = AUDIT_TARGETS[slot % targetCount];
    const focus = AUDIT_FOCUS_MODES[(slot + Math.floor(slot / targetCount)) % focusCount];
    matrix.push({
      slot,
      slotNumber: slot + 1,
      totalSlots: total,
      target,
      focus,
      key: `${target}:${focus}`,
    });
  }
  return matrix;
}

/**
 * Resolves the next `(target, focus)` audit slot from the persistent cursor,
 * while supporting optional manual `workflow_dispatch` overrides without breaking rotation.
 */
export function selectNextAuditSlot(slotCursor = 0, { focusAddon = "", focusMode = "" } = {}) {
  const matrix = buildDailyAuditMatrix();
  const total = matrix.length;
  const normalizedCursor = ((Math.floor(Number(slotCursor) || 0) % total) + total) % total;
  const base = matrix[normalizedCursor];

  const rawTarget = String(focusAddon || "").trim();
  const rawMode = String(focusMode || "").trim().toLowerCase();

  let target = base.target;
  let hasManualTarget = false;
  if (rawTarget && rawTarget.toLowerCase() !== "auto") {
    const canonical = AUDIT_TARGETS.find((t) => t.toLowerCase() === rawTarget.toLowerCase());
    target = canonical || rawTarget;
    hasManualTarget = true;
  }

  let focus = base.focus;
  let hasManualFocus = false;
  if (rawMode && rawMode !== "auto") {
    if (AUDIT_FOCUS_MODES.includes(rawMode) || rawMode === "all") {
      focus = rawMode;
      hasManualFocus = true;
    }
  }

  const isManualOverride = hasManualTarget || hasManualFocus;
  return {
    slot: base.slot,
    slotNumber: base.slotNumber,
    totalSlots: total,
    target,
    focus,
    key: `${target}:${focus}`,
    nextSlotCursor: isManualOverride ? normalizedCursor : (normalizedCursor + 1) % total,
    isManualOverride,
  };
}

/**
 * Builds the ordered list of `(target, focus)` checks to run sequentially in one sweep.
 * - Default (push or manual dispatch with no overrides): runs ALL 36 unique (12 targets × 3 focus modes)
 *   checks one after another, starting from `slotCursor` so any previously paused sweep resumes cleanly.
 * - Manual `focusAddon` only: runs all 3 focus modes sequentially for that plugin.
 * - Manual `focusMode` only: runs all 12 targets sequentially with that focus mode.
 * - Both `focusAddon` and `focusMode`: runs that single targeted check.
 */
export function buildAuditRunPlan({
  slotCursor = 0,
  focusAddon = "",
  focusMode = "auto",
} = {}) {
  const matrix = buildDailyAuditMatrix();
  const total = matrix.length;
  const normalizedCursor = ((Math.floor(Number(slotCursor) || 0) % total) + total) % total;

  const rawTarget = String(focusAddon || "").trim();
  const rawMode = String(focusMode || "").trim().toLowerCase();

  const hasManualTarget = Boolean(rawTarget && rawTarget.toLowerCase() !== "auto");
  const hasManualFocus = Boolean(rawMode && rawMode !== "auto" && (AUDIT_FOCUS_MODES.includes(rawMode) || rawMode === "all"));

  if (!hasManualTarget && !hasManualFocus) {
    const plan = [];
    for (let i = 0; i < total; i++) {
      const idx = (normalizedCursor + i) % total;
      const base = matrix[idx];
      plan.push({
        ...base,
        nextSlotCursor: (idx + 1) % total,
        isManualOverride: false,
      });
    }
    return plan;
  }

  if (hasManualTarget && hasManualFocus) {
    const single = selectNextAuditSlot(normalizedCursor, { focusAddon: rawTarget, focusMode: rawMode });
    return [{ ...single, slotNumber: 1, totalSlots: 1 }];
  }

  if (hasManualTarget) {
    const canonical = AUDIT_TARGETS.find((t) => t.toLowerCase() === rawTarget.toLowerCase()) || rawTarget;
    return AUDIT_FOCUS_MODES.map((focus, idx) => ({
      slot: idx,
      slotNumber: idx + 1,
      totalSlots: AUDIT_FOCUS_MODES.length,
      target: canonical,
      focus,
      key: `${canonical}:${focus}`,
      nextSlotCursor: normalizedCursor,
      isManualOverride: true,
    }));
  }

  // hasManualFocus only
  return AUDIT_TARGETS.map((target, idx) => ({
    slot: idx,
    slotNumber: idx + 1,
    totalSlots: AUDIT_TARGETS.length,
    target,
    focus: rawMode,
    key: `${target}:${rawMode}`,
    nextSlotCursor: normalizedCursor,
    isManualOverride: true,
  }));
}

/**
 * Computes how many audit slots are due on this run.
 * - On `push` (or `release` / default full-sweep manual dispatch without overrides), runs all 36 (12 × 3) slots sequentially.
 * - On explicit manual overrides, returns 1.
 * - Legacy `schedule` triggers still support 40-min missed-tick catch-up if invoked directly.
 */
export function computeDueAuditSlots({
  lastAuditRunAt = null,
  now = new Date(),
  triggerEvent = "push",
  isManualOverride = false,
  slotIntervalMinutes = 40,
  maxCatchupSlots = 3,
} = {}) {
  if (isManualOverride) {
    return 1;
  }
  const ev = String(triggerEvent || "push").toLowerCase();
  if (ev === "push" || ev === "release" || ev === "workflow_dispatch") {
    return TOTAL_DAILY_SLOTS;
  }
  if (ev !== "schedule") {
    return TOTAL_DAILY_SLOTS;
  }
  const prevMs = lastAuditRunAt ? Date.parse(lastAuditRunAt) : NaN;
  if (!Number.isFinite(prevMs)) return 1;
  const elapsedMinutes = (now.getTime() - prevMs) / 60_000;
  if (elapsedMinutes < slotIntervalMinutes * 1.75) return 1;
  return Math.min(Math.max(1, maxCatchupSlots), Math.max(1, Math.floor(elapsedMinutes / slotIntervalMinutes)));
}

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

export function normalizeAuditTitle(title = "") {
  return String(title || "")
    .toLowerCase()
    .replace(/^(\[[^\]]+\]\s*)+/g, "")
    .replace(/[^a-z0-9]+/g, " ")
    .trim();
}

export function tokenizeForDedup(text = "") {
  const words = String(text || "")
    .replace(/([a-z])([A-Z])/g, "$1 $2")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, " ")
    .trim()
    .split(/\s+/);
  const tokens = new Set();
  for (const w of words) {
    if (w.length < 3 || /^\d+$/.test(w) || DEDUP_STOPWORDS.has(w)) continue;
    tokens.add(w);
  }
  return tokens;
}

export function extractCodeSymbols(text = "") {
  const raw = String(text || "");
  const matches = raw.match(/\b[A-Za-z_][A-Za-z0-9_.:]{5,64}\b/g) || [];
  const syms = new Set();
  for (const m of matches) {
    const hasCodeShape =
      m.includes("_") ||
      m.includes(":") ||
      m.includes(".") ||
      /[a-z][A-Z]/.test(m) ||
      /^[A-Z0-9_]{6,}$/.test(m);
    if (!hasCodeShape) continue;
    const clean = m.replace(/^\.+|\.+$/g, "").toLowerCase();
    if (clean.length < 6 || GENERIC_CODE_SYMBOLS.has(clean)) continue;
    // Skip file paths like PluribusCore/A.lua or foo.lua
    if (/\.(lua|py|mjs|toc|json|md)$/.test(clean)) continue;
    syms.add(clean);
    // Also index leaf method name after ':' or '.' if distinctive
    const leaf = clean.split(/[:.]/).pop();
    if (leaf && leaf.length >= 6 && !GENERIC_CODE_SYMBOLS.has(leaf)) {
      syms.add(leaf);
    }
  }
  return syms;
}

export function extractEvidenceLines(text = "") {
  const raw = String(text || "");
  const lines = new Set();
  for (const rawLine of raw.split(/\r?\n/)) {
    const cleaned = rawLine
      .replace(/^\s*\d+\|\s*/, "")
      .replace(/--.*$/, "")
      .replace(/#.*$/, "")
      .replace(/\s+/g, " ")
      .trim()
      .toLowerCase();
    if (cleaned.length < 16) continue;
    if (/^(end|else|elseif|then|return|local|function|if|for|while|do|\{|\}|\(|\))$/.test(cleaned)) continue;
    lines.add(cleaned);
  }
  return lines;
}

function extractIssueTargetFile(issue = {}) {
  const body = String(issue.body || "");
  const explicit = body.match(/-\s*\*\*Target File:\*\*\s*`([^`]+)`/i);
  if (explicit && explicit[1]) return normalizeRelPath(explicit[1]);

  const combined = `${issue.title || ""}\n${body}`;
  const pathMatch = combined.match(/\b((?:Pluribus[A-Za-z]+|tools)\/[A-Za-z0-9_./-]+\.(?:lua|py|mjs|toc))\b/);
  return pathMatch && pathMatch[1] ? normalizeRelPath(pathMatch[1]) : "";
}

function extractIssueProblemText(issue = {}) {
  const body = String(issue.body || "");
  const m = body.match(/###\s*Problem[^\n]*\n([\s\S]*?)(?:\n###\s|$)/i);
  if (m && m[1]) return m[1].trim().slice(0, 600);
  return body
    .replace(/<!--[\s\S]*?-->/g, " ")
    .replace(/```[\s\S]*?```/g, " ")
    .slice(0, 500);
}

function extractIssueEvidenceText(issue = {}) {
  const body = String(issue.body || "");
  const m = body.match(/###\s*Code Evidence\s*\n```[^\n]*\n([\s\S]*?)```/i);
  return m && m[1] ? m[1] : "";
}

function buildSignatureFromIssue(issue, state = "open") {
  const body = String(issue.body || "");
  const fpMatch = body.match(/<!--\s*pluribus-auto-audit:fp=([^\s>]+)\s*-->/i);
  const hashMatch = body.match(/<!--\s*pluribus-auto-audit:hash=([a-f0-9]{8,64})\s*-->/i);
  const file = extractIssueTargetFile(issue);
  const labels = (issue.labels || []).map((l) => (typeof l === "string" ? l : l.name).toLowerCase());
  const addonLbl = labels.find((l) => l.startsWith("addon:"));
  const addon = addonLbl ? addonLbl.slice("addon:".length) : ADDON_DIRS.find((a) => file.startsWith(`${a}/`)) || "";
  const title = String(issue.title || "");
  const normTitle = normalizeAuditTitle(title);
  const problemText = extractIssueProblemText(issue);
  const evidenceText = extractIssueEvidenceText(issue);
  const isAutoAudit = labels.includes("source:auto-audit") || body.includes(AUTO_AUDIT_MARKER);

  return {
    state,
    issueNumber: Number(issue.number) || 0,
    isAutoAudit,
    closedAtMs: issue.closed_at ? Date.parse(issue.closed_at) : 0,
    fp: fpMatch && fpMatch[1] ? fpMatch[1].toLowerCase() : "",
    file,
    fileLower: file.toLowerCase(),
    fileHash: hashMatch && hashMatch[1] ? hashMatch[1].toLowerCase() : "",
    addon: addon.toLowerCase(),
    title,
    normTitle,
    tokens: tokenizeForDedup(`${normTitle} ${problemText}`),
    titleTokens: tokenizeForDedup(normTitle),
    symbols: extractCodeSymbols(`${title}\n${problemText}\n${evidenceText}`),
    evidenceLines: extractEvidenceLines(evidenceText),
  };
}

function buildSignatureFromLedgerEntry(entry = {}) {
  const file = normalizeRelPath(entry.file || "");
  const title = String(entry.title || "");
  const normTitle = normalizeAuditTitle(title);
  const symbols = new Set(
    (entry.symbols || []).map((s) => String(s || "").toLowerCase()).filter((s) => s.length >= 6 && !GENERIC_CODE_SYMBOLS.has(s))
  );
  for (const s of extractCodeSymbols(title)) symbols.add(s);

  return {
    state: "ledger",
    issueNumber: Number(entry.issueNumber) || 0,
    isAutoAudit: true,
    closedAtMs: entry.createdAt ? Date.parse(entry.createdAt) : 0,
    fp: String(entry.fp || "").toLowerCase(),
    file,
    fileLower: file.toLowerCase(),
    fileHash: String(entry.hash || "").toLowerCase(),
    addon: String(entry.addon || "").toLowerCase(),
    title,
    normTitle,
    tokens: tokenizeForDedup(normTitle),
    titleTokens: tokenizeForDedup(normTitle),
    symbols,
    evidenceLines: new Set((entry.evidenceLines || []).map((l) => String(l || "").toLowerCase()).filter(Boolean)),
  };
}

function buildSignatureFromFinding(finding) {
  const normTitle = normalizeAuditTitle(finding.title);
  return {
    state: "candidate",
    issueNumber: 0,
    isAutoAudit: true,
    closedAtMs: 0,
    fp: String(finding.fingerprint || "").toLowerCase(),
    file: normalizeRelPath(finding.file || ""),
    fileLower: normalizeRelPath(finding.file || "").toLowerCase(),
    fileHash: String(finding.fileHash || "").toLowerCase(),
    addon: String(finding.addon || "").toLowerCase(),
    title: finding.title,
    normTitle,
    tokens: tokenizeForDedup(`${normTitle} ${finding.description || ""}`),
    titleTokens: tokenizeForDedup(normTitle),
    symbols: extractCodeSymbols(`${finding.title}\n${finding.description || ""}\n${finding.evidence || ""}`),
    evidenceLines: extractEvidenceLines(finding.evidence || ""),
  };
}

function computeSetOverlap(setA, setB) {
  if (!setA || !setB || setA.size === 0 || setB.size === 0) {
    return { shared: 0, jaccard: 0, overlapCoeff: 0 };
  }
  let shared = 0;
  for (const item of setA) {
    if (setB.has(item)) shared++;
  }
  const union = setA.size + setB.size - shared;
  const minSize = Math.min(setA.size, setB.size);
  return {
    shared,
    jaccard: union > 0 ? shared / union : 0,
    overlapCoeff: minSize > 0 ? shared / minSize : 0,
  };
}

/**
 * Extracts structured deduplication signatures from open issues (and optionally
 * recent closed issues + persistent reportedFindings ledger).
 */
export function extractExistingAuditFingerprints(
  openIssues = [],
  { closedIssues = [], reportedFindings = [] } = {}
) {
  const fps = new Set();
  const normalizedTitles = new Set();
  const signatures = [];
  const openIssueNumbers = new Set();

  for (const iss of openIssues || []) {
    if (!iss || iss.pull_request) continue;
    if (iss.number) openIssueNumbers.add(Number(iss.number));
    const sig = buildSignatureFromIssue(iss, "open");
    if (sig.fp) fps.add(sig.fp);
    if (sig.normTitle) normalizedTitles.add(sig.normTitle);
    signatures.push(sig);
  }

  for (const iss of closedIssues || []) {
    if (!iss || iss.pull_request) continue;
    if (iss.number && openIssueNumbers.has(Number(iss.number))) continue;
    const sig = buildSignatureFromIssue(iss, "closed");
    signatures.push(sig);
  }

  for (const entry of reportedFindings || []) {
    if (!entry || !entry.file) continue;
    if (entry.issueNumber && openIssueNumbers.has(Number(entry.issueNumber))) continue;
    signatures.push(buildSignatureFromLedgerEntry(entry));
  }

  return { fingerprints: fps, normalizedTitles, signatures };
}

/**
 * Multi-signal structural & semantic duplicate detector.
 * Returns `{ duplicate: true, reason, matchedIssueNumber }` when `candidateSig` duplicates
 * an existing open issue, an earlier finding in the same batch, or a closed/ledger finding
 * whose target file has not changed since it was filed.
 */
export function findDuplicateMatch(
  candidateSig,
  existingSignatures = [],
  { currentFileHashes = {}, nowMs = Date.now() } = {}
) {
  const currentHash = String(
    currentFileHashes[candidateSig.file] ||
      currentFileHashes[candidateSig.fileLower] ||
      candidateSig.fileHash ||
      ""
  ).toLowerCase();

  for (const ex of existingSignatures || []) {
    // For closed issues or ledger entries, allow re-reporting if the target file actually changed
    // after the issue was recorded (i.e. a real regression), unless closed < 12h ago with exact fp.
    if (ex.state === "closed" || ex.state === "ledger") {
      if (ex.state === "closed" && !ex.isAutoAudit) {
        // Don't block on unrelated manually closed issues unless exact title+file matches recently
        const recentlyClosed = ex.closedAtMs > 0 && nowMs - ex.closedAtMs < 7 * 24 * 60 * 60 * 1000;
        if (!recentlyClosed) continue;
      }
      if (ex.fileHash && currentHash && ex.fileHash !== currentHash) {
        const veryRecent = ex.closedAtMs > 0 && nowMs - ex.closedAtMs < 12 * 60 * 60 * 1000;
        if (!(veryRecent && candidateSig.fp && ex.fp && candidateSig.fp === ex.fp)) {
          continue;
        }
      }
    }

    // 1. Exact fingerprint match
    if (candidateSig.fp && ex.fp && candidateSig.fp === ex.fp) {
      return { duplicate: true, reason: "exact_fingerprint", matchedIssueNumber: ex.issueNumber };
    }

    // 2. Exact normalized title match
    if (candidateSig.normTitle && ex.normTitle && candidateSig.normTitle === ex.normTitle) {
      return { duplicate: true, reason: "exact_title", matchedIssueNumber: ex.issueNumber };
    }

    const sameFile = Boolean(candidateSig.fileLower && ex.fileLower && candidateSig.fileLower === ex.fileLower);
    const tokStats = computeSetOverlap(candidateSig.tokens, ex.tokens);
    const titleTokStats = computeSetOverlap(candidateSig.titleTokens, ex.titleTokens);
    const symStats = computeSetOverlap(candidateSig.symbols, ex.symbols);
    const evStats = computeSetOverlap(candidateSig.evidenceLines, ex.evidenceLines);

    if (sameFile) {
      // 3. Same file + strong code evidence overlap (>= 2 identical non-trivial lines)
      if (evStats.shared >= 2) {
        return { duplicate: true, reason: "same_file_evidence_lines", matchedIssueNumber: ex.issueNumber };
      }

      // 4. Same file + strong title/problem token similarity (catches reworded titles & cross-category dupes)
      if (
        (tokStats.shared >= 2 && (tokStats.jaccard >= 0.40 || tokStats.overlapCoeff >= 0.55)) ||
        (titleTokStats.shared >= 2 && (titleTokStats.jaccard >= 0.45 || titleTokStats.overlapCoeff >= 0.60))
      ) {
        return { duplicate: true, reason: "same_file_semantic_tokens", matchedIssueNumber: ex.issueNumber };
      }

      // 5. Same file + shared distinctive code symbol + supporting token overlap
      if (
        symStats.shared >= 1 &&
        (tokStats.shared >= 2 || tokStats.overlapCoeff >= 0.25 || titleTokStats.shared >= 1)
      ) {
        return { duplicate: true, reason: "same_file_shared_symbol", matchedIssueNumber: ex.issueNumber };
      }
    } else {
      // 6. Cross-file / WholeSuite very high semantic similarity
      if (
        (tokStats.shared >= 3 && (tokStats.jaccard >= 0.62 || tokStats.overlapCoeff >= 0.72)) ||
        (titleTokStats.shared >= 3 && titleTokStats.overlapCoeff >= 0.75)
      ) {
        return { duplicate: true, reason: "cross_file_semantic_overlap", matchedIssueNumber: ex.issueNumber };
      }
    }
  }

  return { duplicate: false, reason: null, matchedIssueNumber: 0 };
}

/**
 * Evaluates optional queue backpressure.
 * By default (`maxOpenAuditIssues = 0`, `maxOpenReadyQueue = 0`), there is NO issue cap
 * (`shouldScan: true`, `remainingAuditSlots: Infinity`). Explicit positive caps are still respected.
 */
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

  if (maxOpenAuditIssues > 0 && openAuditCount >= maxOpenAuditIssues) {
    return {
      shouldScan: false,
      openAuditCount,
      openReadyCount,
      remainingAuditSlots: 0,
      reason: `Queue backpressure: ${openAuditCount}/${maxOpenAuditIssues} open auto-audit issues already awaiting review`,
    };
  }
  if (maxOpenReadyQueue > 0 && openReadyCount >= maxOpenReadyQueue) {
    return {
      shouldScan: false,
      openAuditCount,
      openReadyCount,
      remainingAuditSlots: 0,
      reason: `Queue backpressure: ${openReadyCount}/${maxOpenReadyQueue} total triaged issues already open`,
    };
  }

  const remainingAuditSlots =
    maxOpenAuditIssues > 0 ? Math.max(0, maxOpenAuditIssues - openAuditCount) : Infinity;

  return {
    shouldScan: true,
    openAuditCount,
    openReadyCount,
    remainingAuditSlots,
    reason:
      maxOpenAuditIssues > 0 || maxOpenReadyQueue > 0
        ? `Queue has capacity (${openAuditCount}/${maxOpenAuditIssues || "∞"} auto-audit, ${openReadyCount}/${maxOpenReadyQueue || "∞"} total triaged)`
        : `Unlimited issue creation active (${openAuditCount} open auto-audit, ${openReadyCount} total triaged)`,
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
    maxBatchChars = 110_000,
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
    const estSize = Math.min(Number(item.bytes) || 0, 45_000);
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
 * Maps any of the 12 audit targets (11 individual plugins + WholeSuite) to its editable auditable files.
 * - `PluribusDB` maps to its editable generators (`tools/*.py`) + runtime consumer (`PluribusCore/Hive/HiveNetworkDB.lua`),
 *   keeping `PluribusDB/` itself protected from edits.
 * - `WholeSuite` spans all auditable files across the entire suite.
 */
export function getFilesForAuditTarget(allFiles = [], target = "") {
  const list = (allFiles || []).filter((f) => f && f.path && isAllowedEditPath(f.path));
  if (!target || target === WHOLE_SUITE_TARGET) {
    return [...list].sort((a, b) => a.path.localeCompare(b.path));
  }
  if (target === "PluribusDB") {
    return list
      .filter(
        (f) =>
          (f.path.startsWith("tools/") && /\.py$/i.test(f.path)) ||
          f.path === "PluribusCore/Hive/HiveNetworkDB.lua"
      )
      .sort((a, b) => a.path.localeCompare(b.path));
  }
  return list
    .filter((f) => f.path.startsWith(`${target}/`))
    .sort((a, b) => a.path.localeCompare(b.path));
}

/**
 * Selects the file batch for a specific `(target, focus)` slot, honoring per-focus SHA-256 freshness.
 * For `WholeSuite`, deliberately spreads picks across distinct addons (PluribusCore + multiple sub-addons)
 * so cross-addon interactions are inspected together.
 */
export function selectTargetAuditBatch(
  allFiles = [],
  {
    target = WHOLE_SUITE_TARGET,
    focus = "bugs",
    fileCursor = 0,
    batchSize = DEFAULT_FILES_PER_BATCH,
    maxBatchChars = 110_000,
    index = null,
    memory = null,
    now = new Date(),
    skipFreshness = false,
  } = {}
) {
  const targetFiles = getFilesForAuditTarget(allFiles, target);
  if (targetFiles.length === 0) {
    return { selected: [], nextCursor: 0, skipped: [], totalTargetFiles: 0 };
  }

  const focusKey = `${target}:${focus}`;
  let due = targetFiles;
  let skipped = [];

  if (!skipFreshness && memory) {
    const res = filterUnauditedOrChangedFiles(targetFiles, {
      index,
      memory,
      now,
      focusKey,
    });
    due = res.due;
    skipped = res.skipped;
  }

  if (due.length === 0) {
    return { selected: [], nextCursor: fileCursor, skipped, totalTargetFiles: targetFiles.length };
  }

  // Prioritize files whose SHA-256 hash changed since their last audit so push edits are scanned immediately
  const changedDue = due.filter((f) => f.changed).sort((a, b) => a.path.localeCompare(b.path));
  const unchangedDue = due.filter((f) => !f.changed);

  if (target === WHOLE_SUITE_TARGET) {
    // Group due files by top-level bucket (addon name or "tools")
    const buckets = new Map();
    for (const f of due) {
      const bucket = f.path.split("/")[0] || "other";
      if (!buckets.has(bucket)) buckets.set(bucket, []);
      buckets.get(bucket).push(f);
    }
    const bucketNames = [...buckets.keys()].sort((a, b) => a.localeCompare(b));
    const selected = [];
    const pickedPaths = new Set();
    let chars = 0;

    // Seed with up to 2 changed files from distinct buckets first
    const seenChangedBuckets = new Set();
    for (const cf of changedDue) {
      if (selected.length >= Math.min(2, batchSize)) break;
      const b = cf.path.split("/")[0] || "other";
      if (seenChangedBuckets.has(b)) continue;
      const est = Math.min(Number(cf.bytes) || 0, 40_000);
      if (selected.length > 0 && chars + est > maxBatchChars) continue;
      selected.push(cf);
      pickedPaths.add(cf.path);
      seenChangedBuckets.add(b);
      chars += est;
    }

    // Anchor with 1 PluribusCore shared hub file when available
    if (selected.length < batchSize && buckets.has("PluribusCore") && !seenChangedBuckets.has("PluribusCore")) {
      const coreList = buckets.get("PluribusCore");
      const corePick = coreList[((Number(fileCursor) || 0) % coreList.length + coreList.length) % coreList.length];
      if (corePick && !pickedPaths.has(corePick.path)) {
        selected.push(corePick);
        pickedPaths.add(corePick.path);
        chars += Math.min(Number(corePick.bytes) || 0, 40_000);
      }
    }

    const otherBuckets = bucketNames.filter((b) => b !== "PluribusCore");
    const startBucket =
      otherBuckets.length > 0
        ? (((Number(fileCursor) || 0) % otherBuckets.length) + otherBuckets.length) % otherBuckets.length
        : 0;

    for (let i = 0; i < otherBuckets.length && selected.length < batchSize; i++) {
      const bName = otherBuckets[(startBucket + i) % otherBuckets.length];
      const list = buckets.get(bName);
      const item = list[Math.floor((Number(fileCursor) || 0) / Math.max(1, otherBuckets.length)) % list.length];
      if (!item || pickedPaths.has(item.path)) continue;
      const est = Math.min(Number(item.bytes) || 0, 40_000);
      if (selected.length > 0 && chars + est > maxBatchChars) continue;
      selected.push(item);
      pickedPaths.add(item.path);
      chars += est;
    }

    // Backfill if fewer than batchSize buckets were due
    if (selected.length < batchSize) {
      for (const f of [...changedDue, ...unchangedDue]) {
        if (selected.length >= batchSize) break;
        if (pickedPaths.has(f.path)) continue;
        const est = Math.min(Number(f.bytes) || 0, 40_000);
        if (selected.length > 0 && chars + est > maxBatchChars) continue;
        selected.push(f);
        pickedPaths.add(f.path);
        chars += est;
      }
    }

    return {
      selected,
      nextCursor: (Number(fileCursor) || 0) + 1,
      skipped,
      totalTargetFiles: targetFiles.length,
    };
  }

  if (changedDue.length > 0) {
    const selected = [];
    let chars = 0;
    for (const cf of changedDue) {
      if (selected.length >= batchSize) break;
      const est = Math.min(Number(cf.bytes) || 0, 45_000);
      if (selected.length > 0 && chars + est > maxBatchChars) continue;
      selected.push(cf);
      chars += est;
    }
    let nextCursor = fileCursor;
    if (selected.length < batchSize && unchangedDue.length > 0) {
      const rem = selectRotatingAuditBatch(unchangedDue, {
        cursor: fileCursor,
        batchSize: batchSize - selected.length,
        maxBatchChars: Math.max(24_000, maxBatchChars - chars),
        focusAddon: "",
      });
      selected.push(...rem.selected);
      nextCursor = rem.nextCursor;
    }
    return { selected, nextCursor, skipped, totalTargetFiles: targetFiles.length };
  }

  const { selected, nextCursor } = selectRotatingAuditBatch(due, {
    cursor: fileCursor,
    batchSize,
    maxBatchChars,
    focusAddon: "",
  });

  return { selected, nextCursor, skipped, totalTargetFiles: targetFiles.length };
}

/**
 * Filters raw Gemini audit findings for high confidence, valid editable paths,
 * and multi-layer deduplication against open issues, recent closed issues,
 * persistent reportedFindings ledger, AND earlier findings in the same scan batch.
 *
 * When `maxResults <= 0` or `!Number.isFinite(maxResults)`, NO cap is applied.
 */
export function filterAndRankAuditFindings(
  rawFindings = [],
  {
    openIssues = [],
    closedIssues = [],
    reportedFindings = [],
    currentFileHashes = {},
    minConfidence = DEFAULT_MIN_CONFIDENCE,
    maxResults = DEFAULT_MAX_NEW_ISSUES_PER_RUN,
    nowMs = Date.now(),
  } = {}
) {
  const { signatures: existingSignatures } = extractExistingAuditFingerprints(openIssues, {
    closedIssues,
    reportedFindings,
  });

  const priorityRank = { critical: 4, high: 3, medium: 2, low: 1 };
  const candidates = [];

  for (const item of rawFindings || []) {
    if (!item || typeof item !== "object") continue;
    const confidence = Number(item.confidence) || 0;
    if (confidence < minConfidence) continue;

    const file = normalizeRelPath(item.file || "");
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
    const fileHash = String(currentFileHashes[file] || currentFileHashes[file.toLowerCase()] || "");

    candidates.push({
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
      fileHash,
    });
  }

  // Rank highest priority & confidence first so within-batch dedup keeps the strongest finding
  candidates.sort((a, b) => {
    const pDiff = (priorityRank[b.priority] || 0) - (priorityRank[a.priority] || 0);
    if (pDiff !== 0) return pDiff;
    return b.confidence - a.confidence;
  });

  const accepted = [];
  const activeSignatures = [...existingSignatures];

  for (const cand of candidates) {
    const sig = buildSignatureFromFinding(cand);
    const dup = findDuplicateMatch(sig, activeSignatures, { currentFileHashes, nowMs });
    if (dup.duplicate) continue;

    // Register accepted finding immediately so later batch items cannot duplicate it
    activeSignatures.push({ ...sig, state: "open" });
    accepted.push({
      ...cand,
      symbols: [...sig.symbols],
      evidenceLines: [...sig.evidenceLines],
    });
  }

  if (Number.isFinite(maxResults) && maxResults > 0) {
    return accepted.slice(0, maxResults);
  }
  return accepted;
}

/**
 * Builds a compact anti-duplicate summary of relevant existing issues to inject directly
 * into the Gemini prompt so the model avoids re-discovering or rephrasing known issues.
 */
export function buildExistingIssuesPromptContext({
  openIssues = [],
  closedIssues = [],
  reportedFindings = [],
  target = "",
  files = [],
  maxChars = 3600,
} = {}) {
  const fileSet = new Set((files || []).map((f) => normalizeRelPath(typeof f === "string" ? f : f.path).toLowerCase()));
  const targetLower = String(target || "").toLowerCase();
  const entries = [];
  const seenKeys = new Set();

  const scoreAndCollect = (sig, prefix) => {
    const dedupKey = `${sig.issueNumber || 0}:${sig.normTitle}`;
    if (!sig.normTitle || seenKeys.has(dedupKey)) return;
    seenKeys.add(dedupKey);

    let score = sig.state === "open" ? 10 : 3;
    if (sig.fileLower && fileSet.has(sig.fileLower)) score += 50;
    if (targetLower && targetLower !== WHOLE_SUITE_TARGET.toLowerCase() && sig.addon === targetLower) score += 25;
    if (targetLower === WHOLE_SUITE_TARGET.toLowerCase() && sig.state === "open") score += 15;
    if (sig.isAutoAudit) score += 5;

    const ref = sig.issueNumber ? `#${sig.issueNumber}` : "ledger";
    const fileTag = sig.file ? ` [${sig.file}]` : sig.addon ? ` [${sig.addon}]` : "";
    entries.push({
      score,
      line: `- ${prefix} ${ref}${fileTag}: ${sig.title}`,
    });
  };

  for (const iss of openIssues || []) {
    if (!iss || iss.pull_request) continue;
    scoreAndCollect(buildSignatureFromIssue(iss, "open"), "[OPEN]");
  }
  for (const iss of closedIssues || []) {
    if (!iss || iss.pull_request) continue;
    const sig = buildSignatureFromIssue(iss, "closed");
    if (sig.isAutoAudit) scoreAndCollect(sig, "[RECENTLY CLOSED]");
  }
  for (const r of reportedFindings || []) {
    if (!r || !r.title) continue;
    scoreAndCollect(buildSignatureFromLedgerEntry(r), "[PREVIOUSLY FILED]");
  }

  if (entries.length === 0) return "";
  entries.sort((a, b) => b.score - a.score);

  const lines = [
    "EXISTING / RECENTLY REPORTED ISSUES (DO NOT DUPLICATE OR REPHRASE ANY OF THESE, EVEN UNDER A DIFFERENT CATEGORY):",
  ];
  let used = lines[0].length;
  for (const e of entries) {
    if (used + e.line.length + 1 > maxChars) break;
    lines.push(e.line);
    used += e.line.length + 1;
  }
  return lines.length > 1 ? lines.join("\n") : "";
}

export function buildAuditIssuePayload(finding, slotInfo = null, { coverageAnalysis = null, repoRoot = REPO_ROOT, corpus = null } = {}) {
  const isStatic = finding.source === "deterministic-static" || Boolean(finding.ruleId);
  const title = `[Auto-Audit] ${finding.title}`;
  const labels = [
    "source:auto-audit",
    ...(isStatic ? ["source:static-audit"] : []),
    "status:triaged",
    `type:${finding.type}`,
    `priority:${finding.priority}`,
    `complexity:${finding.complexity}`,
  ];
  if (finding.addon) labels.push(`addon:${finding.addon}`);

  let coverage = coverageAnalysis;
  if (!coverage) {
    try {
      coverage = analyzeFindingTestCoverage(finding, { repoRoot, corpus });
    } catch {
      coverage = null;
    }
  }
  if (coverage && !coverage.isCoveredByTests && (finding.type === "bug" || finding.type === "performance" || finding.type === "compat")) {
    labels.push("test-gap");
  }

  const codeLang = finding.file.endsWith(".py") ? "python" : "lua";
  const slotLine = slotInfo
    ? `- **Scan Slot:** \`${slotInfo.slotNumber}/${slotInfo.totalSlots}\` · **Target:** \`${slotInfo.target}\` · **Focus:** \`${slotInfo.focus}\``
    : null;
  const discoveryLine = isStatic
    ? `Automatically discovered by the **Zero-AI deterministic checker** (\`static_audit.mjs\`, rule \`${finding.ruleId || "static"}\`, confidence: **${finding.confidence}%**, 0 AI tokens spent).`
    : `Automatically discovered during periodic codebase health & optimization scanning (confidence: **${finding.confidence}%**).`;

  const body = [
    AUTO_AUDIT_MARKER,
    `<!-- pluribus-auto-audit:fp=${finding.fingerprint} -->`,
    finding.fileHash ? `<!-- pluribus-auto-audit:hash=${finding.fileHash} -->` : null,
    finding.ruleId ? `<!-- pluribus-static-rule:${finding.ruleId} -->` : null,
    slotInfo ? `<!-- pluribus-auto-audit:slot=${slotInfo.slotNumber}/${slotInfo.totalSlots}:${slotInfo.target}:${slotInfo.focus} -->` : null,
    discoveryLine,
    "",
    `- **Target File:** \`${finding.file}\``,
    finding.addon ? `- **Addon:** \`${finding.addon}\`` : null,
    slotLine,
    `- **Category:** \`type:${finding.type}\` · **Priority:** \`priority:${finding.priority}\` · **Complexity:** \`${finding.complexity}/5\``,
    "",
    "### Problem / Optimization Opportunity",
    finding.description,
    "",
    finding.evidence ? `### Code Evidence\n\`\`\`${codeLang}\n${finding.evidence.slice(0, 1200)}\n\`\`\`\n` : null,
    finding.suggestedFix ? `### Suggested Fix\n${finding.suggestedFix}\n` : null,
    coverage ? `${formatTestCoverageGapMarkdown(coverage)}\n` : null,
    "### Acceptance Criteria",
    "- Apply a minimal, clean Lua 5.1 / Warcraft Forever 1.60.1 (Interface 16001) fix.",
    "- Add or extend a deterministic regression check in `tools/wow-simulator/` (`run_wow_sim.mjs`, `sim_and_compliance.test.mjs`, or `static_audit.mjs`) so this bug/performance class cannot slip through tests again.",
    "- Ensure `npm run test:curseforge`, `npm run test:wow`, and `npm test` all pass with zero combat-lockdown violations, nil errors, or UI taint.",
  ]
    .filter((line) => line !== null)
    .join("\n");

  return { title, body, labels, coverageAnalysis: coverage };
}

export function listAuditableFiles(repoRoot) {
  const results = [];
  const walk = (dirRel) => {
    const abs = path.join(repoRoot, dirRel);
    if (!fs.existsSync(abs)) return;
    for (const entry of fs.readdirSync(abs, { withFileTypes: true })) {
      if (entry.name.startsWith(".") || entry.name === "__pycache__" || entry.name === "node_modules") continue;
      const rel = `${dirRel}/${entry.name}`;
      if (entry.isDirectory()) {
        if (rel === "tools/wow-simulator") continue;
        walk(rel);
      } else if (/\.(lua|py)$/i.test(entry.name) && isAllowedEditPath(rel)) {
        const sz = fs.statSync(path.join(repoRoot, rel)).size;
        if (sz >= MIN_AUDITABLE_BYTES && sz <= MAX_AUDITABLE_BYTES) {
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

function buildAuditFileSnippet(repoRoot, relPath, { index = null, fileCursor = 0, maxChars = 42_000 } = {}) {
  const abs = path.join(repoRoot, relPath);
  const content = fs.readFileSync(abs, "utf8");
  if (content.length <= maxChars) {
    const totalLines = content.split(/\r?\n/).length;
    return `=== FILE: ${relPath} (FULL — ${totalLines} lines) ===\n${formatNumberedLines(content, 1)}\n=== END FILE: ${relPath} ===`;
  }

  // For large files (e.g. 120-250 KB), include symbol index + top header + rotating verbatim line window
  const lines = content.split(/\r?\n/);
  const totalLines = lines.length;
  const entry = index?.files?.[normalizeRelPath(relPath)];
  const tocLines = (entry?.symbols || [])
    .slice(0, 60)
    .map((s) => `  L${s.startLine}-L${s.endLine}: ${s.name}`)
    .join("\n");

  const headerEnd = Math.min(50, totalLines);
  const headerBlock = formatNumberedLines(lines.slice(0, headerEnd).join("\n"), 1);

  const avgLineLen = Math.max(25, Math.ceil(content.length / Math.max(1, totalLines)));
  const windowBudgetChars = Math.max(16_000, maxChars - headerBlock.length - tocLines.length - 600);
  const windowLineCount = Math.max(120, Math.floor((windowBudgetChars * 0.85) / avgLineLen));
  const remainingLines = Math.max(1, totalLines - headerEnd);
  const windowCount = Math.max(1, Math.ceil(remainingLines / windowLineCount));
  const windowIdx = ((Math.floor(Number(fileCursor) || 0) % windowCount) + windowCount) % windowCount;
  const winStart = headerEnd + windowIdx * windowLineCount + 1;
  const winEnd = Math.min(totalLines, winStart + windowLineCount - 1);
  const winBlock = formatNumberedLines(lines.slice(winStart - 1, winEnd).join("\n"), winStart);

  return [
    `=== FILE: ${relPath} (WINDOW ${windowIdx + 1}/${windowCount} — lines ${winStart}-${winEnd} of ${totalLines}) ===`,
    tocLines ? `-- Symbol Index (${entry.symbols.length} symbols):\n${tocLines}` : "",
    `-- [HEADER LINES 1-${headerEnd}] --\n${headerBlock}`,
    `-- [VERBATIM LINES ${winStart}-${winEnd} of ${totalLines}] --\n${winBlock}`,
    `=== END FILE: ${relPath} ===`,
  ]
    .filter(Boolean)
    .join("\n\n");
}

function buildTocOverview(repoRoot) {
  const rows = [];
  for (const addon of ADDON_DIRS) {
    const tocPath = path.join(repoRoot, addon, `${addon}.toc`);
    if (!fs.existsSync(tocPath)) continue;
    const raw = fs.readFileSync(tocPath, "utf8");
    const deps = (raw.match(/^##\s*(?:RequiredDeps|Dependencies):\s*(.+)$/im) || [])[1] || "none";
    const optDeps = (raw.match(/^##\s*OptionalDeps:\s*(.+)$/im) || [])[1] || "none";
    const sv = (raw.match(/^##\s*SavedVariables:\s*(.+)$/im) || [])[1] || "none";
    const svpc = (raw.match(/^##\s*SavedVariablesPerCharacter:\s*(.+)$/im) || [])[1] || "none";
    const loadOnDemand = (raw.match(/^##\s*LoadOnDemand:\s*(.+)$/im) || [])[1] || "0";
    rows.push(`- ${addon}: Deps=[${deps.trim()}] OptDeps=[${optDeps.trim()}] SV=[${sv.trim()}] SVPC=[${svpc.trim()}] LoD=${loadOnDemand.trim()}`);
  }
  return rows.length ? `SUITE TOC MANIFEST & DEPENDENCY OVERVIEW (all ${rows.length} plugins):\n${rows.join("\n")}` : "";
}

function buildDbReadOnlyReference(repoRoot) {
  const initPath = path.join(repoRoot, "PluribusDB", "Init.lua");
  if (!fs.existsSync(initPath)) return "";
  const lines = fs.readFileSync(initPath, "utf8").split(/\r?\n/).slice(0, 140);
  return [
    "READ-ONLY REFERENCE — PluribusDB/Init.lua (NEVER propose editing PluribusDB/* directly; report fixes in tools/*.py or PluribusCore/Hive/HiveNetworkDB.lua):",
    formatNumberedLines(lines.join("\n"), 1),
  ].join("\n");
}

function buildFocusInstruction(target, focus) {
  const focusText =
    focus === "bugs"
      ? "Focus strictly on concrete bugs, nil dereferences, combat lockdown violations, tainted frames, edge-case crashes, data corruption, and Lua 5.1 hazards."
      : focus === "performance"
      ? "Focus strictly on OnUpdate CPU hotspots, per-frame table/closure allocations, frame/timer/event leaks, redundant O(n^2) scans, memory bloat, and comms throttling optimizations."
      : focus === "enhancements"
      ? "Focus on high-value in-game usability, reliability, error recovery, accessibility, and UX improvements that require zero breaking changes."
      : "Find the highest-impact concrete bugs, combat-lockdown hazards, nil-safety flaws, CPU/memory/frame-leak optimizations, or meaningful UX improvements.";

  if (target === WHOLE_SUITE_TARGET) {
    return [
      `TARGET SCOPE: WHOLE-SUITE ARCHITECTURE ("WholeSuite") — look at the big picture across all 11 Pluribus* plugins and tools/.`,
      focusText,
      "Prioritize cross-addon integration contracts: shared globals, HiveMind comms protocols, SavedVariables schema consistency, TOC load-order/dependency assumptions, shared UIFramework/frame interactions, and cross-module regressions.",
    ].join("\n");
  }
  if (target === "PluribusDB") {
    return [
      `TARGET SCOPE: PluribusDB Pipeline (Python generators in tools/*.py + runtime loader PluribusCore/Hive/HiveNetworkDB.lua).`,
      focusText,
      "Remember: NEVER propose direct edits to PluribusDB/* generated files — target the generator scripts in tools/*.py or runtime loader/consumer code instead.",
    ].join("\n");
  }
  return [`TARGET SCOPE: Plugin \`${target}\`.`, focusText].join("\n");
}

function appendSummary(md) {
  if (process.env.GITHUB_STEP_SUMMARY) {
    fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY, md + "\n\n", "utf8");
  }
}

async function ensureAuditLabels(gh, labels) {
  const palette = {
    "source:auto-audit": ["006b75", "Automatically discovered by periodic bug & optimization scanner"],
    "source:static-audit": ["0e8a16", "Automatically discovered with 0 AI tokens by static_audit.mjs"],
    "test-gap": ["e99695", "Bug or performance issue not yet covered by simulator/unit tests"],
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
  const budgetFile = process.env.BUDGET_STATE_FILE || path.resolve(".ai-state/budget.json");
  const codeIndexFile = process.env.CODE_INDEX_FILE || path.resolve(".ai-state/code-index.json");
  const memoryStateFile = process.env.MEMORY_STATE_FILE || path.resolve(".ai-state/memory.json");
  const triggerEvent = String(process.env.AUDIT_TRIGGER_EVENT || "push").trim().toLowerCase();
  const commitSha = String(process.env.AUDIT_COMMIT_SHA || "").trim().slice(0, 12);
  const focusAddon = String(process.env.AUDIT_FOCUS_ADDON || "").trim();
  const focusMode = String(process.env.AUDIT_FOCUS_MODE || "auto").trim().toLowerCase();
  const forceRescan = String(process.env.AUDIT_FORCE_RESCAN || "false").trim().toLowerCase() === "true";
  const staticOnly = String(process.env.AUDIT_STATIC_ONLY || "false").trim().toLowerCase() === "true";
  const maxOpenAudit = parseOptionalLimit(process.env.AUDIT_MAX_OPEN_ISSUES, DEFAULT_MAX_OPEN_AUDIT_ISSUES);
  const maxOpenReady = parseOptionalLimit(process.env.AUDIT_MAX_OPEN_READY, DEFAULT_MAX_OPEN_READY_QUEUE);
  const maxNewPerRun = parseOptionalLimit(process.env.AUDIT_MAX_NEW_PER_RUN, DEFAULT_MAX_NEW_ISSUES_PER_RUN);
  const minConfidence = Math.max(50, Number(process.env.AUDIT_MIN_CONFIDENCE || DEFAULT_MIN_CONFIDENCE));

  const catalog = getModelCatalog(process.env);
  const now = new Date();
  const runStartMs = Date.now();
  const { isLocalAiConfigured } = await import("./gemini-client.mjs");
  const usingLocalAi = isLocalAiConfigured(process.env);
  const maxRunMinutes = Math.max(
    10,
    Number(process.env.AUDIT_MAX_RUN_MINUTES || (usingLocalAi ? 45 : 52))
  );
  const MAX_RUN_MS = maxRunMinutes * 60_000;
  const maxBatchChars = Math.max(
    8_000,
    Number(process.env.AUDIT_MAX_BATCH_CHARS || (usingLocalAi ? 20_000 : 110_000))
  );
  const filesPerBatch = Math.max(
    1,
    Math.min(8, Number(process.env.AUDIT_FILES_PER_BATCH || (usingLocalAi ? 2 : DEFAULT_FILES_PER_BATCH)))
  );
  const maxApiCallsPerRun = parseOptionalLimit(
    process.env.AUDIT_MAX_CHECKS_PER_RUN,
    usingLocalAi && triggerEvent === "push" ? 6 : 0
  );
  const callTimeoutMs = usingLocalAi
    ? Math.max(60_000, Number(process.env.LOCAL_AI_TIMEOUT_MS || 5 * 60_000))
    : 4 * 60_000;
  const budgetState = loadBudgetState(budgetFile, now, catalog);
  let codeIndex = loadCodeIndex(codeIndexFile);
  const memoryState = loadMemoryState(memoryStateFile, now);
  const runSavings = { tokensSaved: 0, unchangedFilesSkipped: 0 };

  let cancelled = false;
  const onSignal = (sig) => {
    console.warn(`[Push Audit] Received ${sig}; finishing current step and persisting state...`);
    cancelled = true;
  };
  process.on("SIGTERM", onSignal);
  process.on("SIGINT", onSignal);

  const sweepStats = {
    planned: 0,
    executedApi: 0,
    skippedUnchanged: 0,
    deferredOrErrored: 0,
    issuesCreated: 0,
    pausedReason: "",
  };
  const findingDetails = [];
  const compactSlotRows = [];

  try {
    const indexUpdate = buildOrUpdateCodeIndex(REPO_ROOT, codeIndex, now);
    codeIndex = indexUpdate.index;
    console.log(
      `[Index] ${indexUpdate.stats.totalFiles} files indexed (${indexUpdate.stats.reused} reused via SHA-256, ${indexUpdate.stats.reindexed} updated).`
    );

    const runPlan = buildAuditRunPlan({
      slotCursor: budgetState.auditSlotCursor || 0,
      focusAddon,
      focusMode,
    });
    sweepStats.planned = runPlan.length;
    console.log(
      `[Push Audit] Trigger=${triggerEvent}${commitSha ? ` (${commitSha})` : ""} · Executing ${runPlan.length} check(s) sequentially${forceRescan ? " (force_rescan=true)" : ""}.`
    );

    const gh = createGitHubClient();
    const openIssues = await gh.listAllOpenIssues();
    let closedIssues = [];
    try {
      closedIssues = await gh.listRecentClosedIssues({ days: 14 });
    } catch {
      // Non-fatal fallback: open issues + persistent memory ledger still guard duplicates
    }

    const allFiles = listAuditableFiles(REPO_ROOT);
    const currentFileHashes = {};
    for (const [rel, meta] of Object.entries(codeIndex.files || {})) {
      if (meta?.hash) currentFileHashes[rel] = meta.hash;
    }

    // Gather live WoW 1.60.1 simulator performance telemetry & Zero-AI static audit once before any AI call
    const testCorpus = loadTestCorpus(REPO_ROOT);
    let simTelemetry = "";
    let staticAuditResult = null;
    try {
      staticAuditResult = runStaticLuaAudit(REPO_ROOT);
      console.log(
        `[Zero-AI Static Audit] Scanned ${staticAuditResult.filesScanned} Lua files across ${staticAuditResult.rulesCount} rules -> ${staticAuditResult.findings.length} violation(s).`
      );
      if (staticAuditResult.findings.length > 0) {
        const rawStaticFindings = staticAuditResult.findings.map((f) => ({
          title: `${f.title} in ${path.basename(f.file)}`,
          file: f.file,
          addon: f.addon,
          type: f.type,
          priority: f.priority,
          complexity: 2,
          confidence: 100,
          description: f.detail,
          evidence: f.evidence || `L${f.line}: ${f.snippet || ""}`,
          suggestedFix: f.suggestedFix,
          ruleId: f.ruleId,
          source: "deterministic-static",
        }));
        const curatedStatic = filterAndRankAuditFindings(rawStaticFindings, {
          openIssues,
          closedIssues,
          reportedFindings: memoryState.reportedFindings || [],
          currentFileHashes,
          minConfidence: 90,
          maxResults: maxNewPerRun > 0 ? maxNewPerRun : 0,
          nowMs: now.getTime(),
        });
        for (const sf of curatedStatic) {
          const payload = buildAuditIssuePayload(sf, null, { repoRoot: REPO_ROOT, corpus: testCorpus });
          await ensureAuditLabels(gh, payload.labels);
          const created = await gh.createIssue(payload.title, payload.body, payload.labels);
          sweepStats.issuesCreated++;
          openIssues.push({
            number: created.number,
            title: payload.title,
            body: payload.body,
            labels: payload.labels.map((name) => ({ name })),
          });
          recordReportedAuditFinding(
            memoryState,
            {
              fp: sf.fingerprint,
              file: sf.file,
              hash: sf.fileHash || currentFileHashes[sf.file] || "",
              title: sf.title,
              addon: sf.addon,
              type: sf.type,
              symbols: sf.symbols || [],
              evidenceLines: sf.evidenceLines || [],
              issueNumber: created.number,
            },
            now
          );
          console.log(`[Zero-AI Static Audit] Created issue #${created.number} (0 AI tokens): ${payload.title}`);
        }
      }
    } catch (err) {
      console.warn(`[Zero-AI Static Audit] Warning: ${err.message}`);
    }

    if (staticOnly) {
      console.log("[Push Audit] AUDIT_STATIC_ONLY=true — completed zero-AI static audit pass without Gemini calls.");
      return;
    }

    try {
      const sim = runWowSimulation(REPO_ROOT, { quiet: true });
      const m = sim.metrics || {};
      simTelemetry = [
        `WoW 1.60.1 Simulator Telemetry:`,
        `- Modules booted: ${m.loadedModules || 0}/14`,
        `- Regression checks: ${m.regressionPassed || 0} passed, ${m.regressionFailed || 0} failed`,
        `- Static audit: ${m.staticAuditFiles || 0} files (${m.staticAuditViolations || 0} violations)`,
        `- Frame count: ${m.totalFrames || 0} (3-cycle leak delta: +${m.frameLeakDelta || 0})`,
        `- Max OnUpdate tick: ${Number(m.maxOnUpdateMs || 0).toFixed(2)}ms @ ${m.slowestOnUpdateSrc || "n/a"}`,
        `- HiveMind comms peak: ${m.commsPeakPerSec || 0}/s`,
        sim.failures?.length ? `- Active simulator failures: ${sim.failures.slice(0, 5).join("; ")}` : "- Active simulator failures: 0",
      ].join("\n");
    } catch {
      // Non-fatal
    }

    const staticRuleIdsDigest = STATIC_AUDIT_RULES.map((r) => r.id).join(", ");
    let aiClient = null;
    let generateWithBudgetFn = null;
    let AUDIT_SCHEMA = null;
    let madeApiCallPreviously = false;
    let consecutiveTransientErrors = 0;

    for (let passIdx = 0; passIdx < runPlan.length; passIdx++) {
      const slotInfo = runPlan[passIdx];

      if (cancelled) {
        sweepStats.pausedReason = `Cancelled cleanly after ${passIdx}/${runPlan.length} checks`;
        break;
      }
      if (Date.now() - runStartMs >= MAX_RUN_MS) {
        sweepStats.pausedReason = `Reached ${maxRunMinutes}-min run budget after ${passIdx}/${runPlan.length} checks; remaining checks resume next push`;
        console.log(`[Push Audit] ${sweepStats.pausedReason}`);
        break;
      }

      console.log(
        `[Push Audit] Check ${passIdx + 1}/${runPlan.length} · Slot ${slotInfo.slotNumber}/${slotInfo.totalSlots} -> target=${slotInfo.target}, focus=${slotInfo.focus}${slotInfo.isManualOverride ? " (manual override)" : ""}`
      );

      const bp = evaluateQueueBackpressure(openIssues, {
        maxOpenAuditIssues: maxOpenAudit,
        maxOpenReadyQueue: maxOpenReady,
      });
      if (!bp.shouldScan) {
        console.log(`[Push Audit] Skipping remaining checks: ${bp.reason}`);
        sweepStats.pausedReason = bp.reason;
        break;
      }

      budgetState.auditFileCursors = budgetState.auditFileCursors || {};
      const currentFileCursor = Number(budgetState.auditFileCursors[slotInfo.key]) || 0;

      const { selected, nextCursor, skipped, totalTargetFiles } = selectTargetAuditBatch(allFiles, {
        target: slotInfo.target,
        focus: slotInfo.focus,
        fileCursor: currentFileCursor,
        batchSize: filesPerBatch,
        maxBatchChars,
        index: codeIndex,
        memory: memoryState,
        now,
        skipFreshness: slotInfo.isManualOverride || forceRescan,
      });

      if (skipped.length > 0) {
        const estSaved = skipped.reduce((acc, f) => acc + Math.round((f.bytes || 4000) / 3.8), 0);
        runSavings.unchangedFilesSkipped += skipped.length;
        runSavings.tokensSaved += estSaved;
        recordMemorySavings(memoryState, {
          unchangedFilesSkipped: skipped.length,
          tokensSaved: estSaved,
        });
      }

      if (selected.length === 0) {
        if (!slotInfo.isManualOverride) {
          budgetState.auditSlotCursor = slotInfo.nextSlotCursor;
        }
        sweepStats.skippedUnchanged++;
        compactSlotRows.push(
          `| ${passIdx + 1}/${runPlan.length} | \`${slotInfo.target}\` | \`${slotInfo.focus}\` | Unchanged (${skipped.length}/${totalTargetFiles} skipped, 0 tokens) | 0 |`
        );
        continue;
      }

      if (maxApiCallsPerRun > 0 && sweepStats.executedApi >= maxApiCallsPerRun) {
        sweepStats.pausedReason = `Completed ${sweepStats.executedApi} local AI check(s) this push (${sweepStats.skippedUnchanged} unchanged skipped); remaining checks resume automatically from slot ${slotInfo.slotNumber}/${slotInfo.totalSlots} on next push`;
        console.log(`[Push Audit] ${sweepStats.pausedReason}`);
        break;
      }

      if (madeApiCallPreviously) {
        await new Promise((resolve) => setTimeout(resolve, usingLocalAi ? 250 : 2500));
        if (cancelled) {
          sweepStats.pausedReason = `Cancelled cleanly after ${passIdx}/${runPlan.length} checks`;
          break;
        }
      }

      const perFileMaxChars = Math.max(
        usingLocalAi ? 6_000 : 12_000,
        Math.floor(maxBatchChars / Math.max(1, selected.length))
      );
      const filesContent = selected
        .map((f) =>
          buildAuditFileSnippet(REPO_ROOT, f.path, {
            index: codeIndex,
            fileCursor: currentFileCursor,
            maxChars: perFileMaxChars,
          })
        )
        .join("\n\n");

      const extraScopeContext = [];
      if (slotInfo.target === WHOLE_SUITE_TARGET) {
        const tocOverview = buildTocOverview(REPO_ROOT);
        if (tocOverview) extraScopeContext.push(tocOverview);
        const suiteMap = formatCompactIndexSummary(codeIndex, { maxChars: usingLocalAi ? 3000 : 6500 });
        if (suiteMap) extraScopeContext.push(`SUITE-WIDE SYMBOL DIRECTORY:\n${suiteMap}`);
      } else if (slotInfo.target === "PluribusDB") {
        const dbRef = buildDbReadOnlyReference(REPO_ROOT);
        if (dbRef) extraScopeContext.push(dbRef);
      }

      const memoryCtx = retrieveRelevantMemory(memoryState, {
        addons: selected.map((f) => codeIndex.files[f.path]?.addon).filter(Boolean),
        files: selected.map((f) => f.path),
        maxLessons: usingLocalAi ? 3 : 5,
        maxChars: usingLocalAi ? 800 : 1400,
      });

      const existingIssuesCtx = buildExistingIssuesPromptContext({
        openIssues,
        closedIssues,
        reportedFindings: memoryState.reportedFindings || [],
        target: slotInfo.target,
        files: selected,
        maxChars: usingLocalAi ? 1800 : 3600,
      });

      if (!aiClient) {
        const { Type } = await import("@google/genai");
        const geminiMod = await import("./gemini-client.mjs");
        aiClient = geminiMod.createGeminiClient();
        generateWithBudgetFn = geminiMod.generateWithBudget;
        AUDIT_SCHEMA = {
          type: Type.OBJECT,
          properties: {
            findings: {
              type: Type.ARRAY,
              items: {
                type: Type.OBJECT,
                properties: {
                  title: { type: Type.STRING, description: "Concise, specific issue title (10-80 chars)." },
                  file: { type: Type.STRING, description: "Exact repository-relative editable file path from the provided batch." },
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
            summary: { type: Type.STRING, description: "1-2 sentence audit summary of the scanned target and focus." },
          },
          required: ["findings", "summary"],
        };
      }
      let res;
      try {
        madeApiCallPreviously = true;
        res = await generateWithBudgetFn({
          ai: aiClient,
          budgetState,
          task: "continuous_audit",
          priority: "low",
          complexity: slotInfo.target === WHOLE_SUITE_TARGET ? 4 : 3,
          systemInstruction: [
            "You are an autonomous principal engineer auditing the Pluribus WoW Addon Suite (Warcraft Forever 1.60.1, Interface 16001, Lua 5.1).",
            buildFocusInstruction(slotInfo.target, slotInfo.focus),
            `NOTE: Deterministic zero-AI rules already passed across the codebase (${staticRuleIdsDigest}). Do not waste output repeating clean checks for those patterns; focus on deeper logic, semantic, state-machine, or architectural bugs/bottlenecks.`,
            "STRICT QUALITY & ANTI-DUPLICATE BAR:",
            "1. Only emit findings with confidence >= 75 that represent genuine, verifiable bugs or meaningful optimizations/improvements.",
            "2. NEVER emit cosmetic style nits, variable renames, comment-only changes, or speculative rewrites.",
            "3. NEVER suggest editing PluribusDB/ or PluribusNavigation/Data/ExtractedNavMesh.lua (generated locally).",
            "4. NEVER suggest hooking OnMouseDown/OnMouseUp on WorldMapFrame.ScrollContainer.Child.",
            "5. If the scanned files are clean and have no meaningful new issues, return findings: [].",
            "6. Report EVERY genuinely distinct, verifiable finding you discover (no artificial count cap), but NEVER duplicate or rephrase any issue listed in EXISTING / RECENTLY REPORTED ISSUES, and NEVER emit two findings for the same root cause.",
          ].join("\n"),
          contents: [
            `Audit Check: ${passIdx + 1}/${runPlan.length} (Slot ${slotInfo.slotNumber}/${slotInfo.totalSlots}) · Target: ${slotInfo.target} · Focus: ${slotInfo.focus}`,
            simTelemetry,
            memoryCtx.markdown || "",
            existingIssuesCtx,
            ...extraScopeContext,
            `Scanned Batch (${selected.map((f) => f.path).join(", ")}):`,
            filesContent,
          ]
            .filter(Boolean)
            .join("\n\n"),
          responseSchema: AUDIT_SCHEMA,
          timeoutMs: callTimeoutMs,
        });
        consecutiveTransientErrors = 0;
      } catch (slotErr) {
        if (slotErr?.code === "BUDGET_EXHAUSTED") {
          sweepStats.pausedReason = `Daily free-tier quota exhausted at check ${passIdx + 1}/${runPlan.length} (${slotInfo.key}); resumes automatically on next push after PT midnight`;
          console.log(`[Push Audit] ${sweepStats.pausedReason}`);
          break;
        }
        if (isTransientUnavailableError(slotErr)) {
          consecutiveTransientErrors++;
          sweepStats.deferredOrErrored++;
          const label = usingLocalAi ? "Local AI unavailable" : "API 503";
          console.warn(
            `[Push Audit] ${label} on ${slotInfo.key} (${consecutiveTransientErrors}/3): ${slotErr.message}`
          );
          compactSlotRows.push(
            `| ${passIdx + 1}/${runPlan.length} | \`${slotInfo.target}\` | \`${slotInfo.focus}\` | Deferred (${label}) | 0 |`
          );
          if (consecutiveTransientErrors >= 3) {
            sweepStats.pausedReason = usingLocalAi
              ? `Local AI server unreachable (3 consecutive failures at check ${passIdx + 1}/${runPlan.length})`
              : `Gemini API temporarily unavailable (3 consecutive 503s at check ${passIdx + 1}/${runPlan.length})`;
            break;
          }
          continue;
        }
        if (slotErr?.code === "INVALID_MODEL_JSON" || slotErr?.code === "CALL_TIMEOUT") {
          sweepStats.deferredOrErrored++;
          console.warn(`[Push Audit] Non-fatal slot error on ${slotInfo.key} (${slotErr.code}): ${slotErr.message}`);
          compactSlotRows.push(
            `| ${passIdx + 1}/${runPlan.length} | \`${slotInfo.target}\` | \`${slotInfo.focus}\` | Skipped (${slotErr.code}) | 0 |`
          );
          continue;
        }
        throw slotErr;
      }

      sweepStats.executedApi++;
      if (!slotInfo.isManualOverride) {
        budgetState.auditSlotCursor = slotInfo.nextSlotCursor;
      }
      budgetState.auditFileCursors[slotInfo.key] = nextCursor;

      const rawFindings = res.parsed?.findings || [];
      const effectiveMaxResults =
        maxNewPerRun > 0 && Number.isFinite(bp.remainingAuditSlots)
          ? Math.min(maxNewPerRun, bp.remainingAuditSlots)
          : maxNewPerRun > 0
          ? maxNewPerRun
          : Number.isFinite(bp.remainingAuditSlots)
          ? bp.remainingAuditSlots
          : 0;

      const curated = filterAndRankAuditFindings(rawFindings, {
        openIssues,
        closedIssues,
        reportedFindings: memoryState.reportedFindings || [],
        currentFileHashes,
        minConfidence,
        maxResults: effectiveMaxResults,
        nowMs: now.getTime(),
      });

      const createdIssues = [];
      for (const finding of curated) {
        const payload = buildAuditIssuePayload(finding, slotInfo, { repoRoot: REPO_ROOT, corpus: testCorpus });
        await ensureAuditLabels(gh, payload.labels);
        const created = await gh.createIssue(payload.title, payload.body, payload.labels);
        createdIssues.push({ number: created.number, title: payload.title, priority: finding.priority });
        sweepStats.issuesCreated++;
        openIssues.push({
          number: created.number,
          title: payload.title,
          body: payload.body,
          labels: payload.labels.map((name) => ({ name })),
        });
        recordReportedAuditFinding(
          memoryState,
          {
            fp: finding.fingerprint,
            file: finding.file,
            hash: finding.fileHash || currentFileHashes[finding.file] || "",
            title: finding.title,
            addon: finding.addon,
            type: finding.type,
            symbols: finding.symbols || [],
            evidenceLines: finding.evidenceLines || [],
            issueNumber: created.number,
          },
          now
        );
        console.log(`[Push Audit] Created issue #${created.number}: ${payload.title}`);
      }

      const findingFileSet = new Set(curated.map((c) => c.file));
      markFilesAudited(
        memoryState,
        selected.map((f) => ({
          path: f.path,
          hash: codeIndex.files[f.path]?.hash || f.hash || "",
          status: findingFileSet.has(f.path) ? "findings_opened" : "clean",
        })),
        now,
        { focusKey: slotInfo.key }
      );
      budgetState.auditRunsToday = (budgetState.auditRunsToday || 0) + 1;
      budgetState.runsToday = (budgetState.runsToday || 0) + 1;

      // Checkpoint progress after each completed slot so mid-run cancellation never loses work
      saveBudgetState(budgetFile, budgetState, new Date());
      saveMemoryState(memoryStateFile, memoryState, new Date());

      const dedupFilteredCount = Math.max(0, rawFindings.length - curated.length);
      compactSlotRows.push(
        `| ${passIdx + 1}/${runPlan.length} | \`${slotInfo.target}\` | \`${slotInfo.focus}\` | Scanned ${selected.length} file(s) via \`${res.model}\` (${dedupFilteredCount} filtered) | ${createdIssues.length} |`
      );
      if (createdIssues.length > 0) {
        findingDetails.push(
          [
            `#### [${slotInfo.slotNumber}/${slotInfo.totalSlots} · ${slotInfo.target} · ${slotInfo.focus}] (${createdIssues.length} new issue${createdIssues.length === 1 ? "" : "s"})`,
            ...createdIssues.map((i) => `- #${i.number}: ${i.title} (\`${i.priority}\`)`),
            res.parsed?.summary ? `> ${res.parsed.summary}` : "",
          ]
            .filter(Boolean)
            .join("\n")
        );
      }
    }

    budgetState.lastAuditRunAt = new Date().toISOString();
    const summaryLines = [
      `### Post-Push Bug & Optimization Sweep${commitSha ? ` (\`${commitSha}\`)` : ""}`,
      `- **Checks planned:** ${sweepStats.planned} · **Scanned via Gemini:** ${sweepStats.executedApi} · **Skipped (unchanged, 0 tokens):** ${sweepStats.skippedUnchanged} · **Deferred/Error:** ${sweepStats.deferredOrErrored}`,
      `- **New issues created:** **${sweepStats.issuesCreated}**`,
      sweepStats.pausedReason ? `- **Status:** Paused — ${sweepStats.pausedReason}` : "- **Status:** Complete (all planned checks finished)",
      "",
      ...(findingDetails.length > 0 ? ["### New Findings Opened", ...findingDetails, ""] : []),
      "<details><summary>Per-Check Breakdown (" + compactSlotRows.length + " checks)</summary>",
      "",
      "| Check | Target | Focus | Result | New Issues |",
      "| :---: | :--- | :--- | :--- | :---: |",
      ...compactSlotRows,
      "",
      "</details>",
      "",
      formatBudgetMarkdown(budgetState, new Date(), catalog),
      "",
      formatMemoryIndexMarkdown(codeIndex, memoryState, runSavings),
    ];
    appendSummary(summaryLines.join("\n"));
  } catch (err) {
    if (err?.code === "BUDGET_EXHAUSTED") {
      console.log("[Push Audit] Free-tier daily quota exhausted; will resume automatically after PT midnight.");
      appendSummary(`### Post-Push Audit: Paused (Daily Free Quota Exhausted)\n${formatBudgetMarkdown(budgetState, new Date(), catalog)}`);
      return;
    }
    if (isTransientUnavailableError(err)) {
      console.warn(`[Push Audit] Gemini API temporarily unavailable (503/high demand): ${err.message}; exiting cleanly.`);
      appendSummary(
        `### Post-Push Audit: Deferred (Gemini API Temporarily Unavailable / 503)\n- Will resume cleanly on the next push.\n\n${formatBudgetMarkdown(budgetState, new Date(), catalog)}`
      );
      return;
    }
    throw err;
  } finally {
    process.off("SIGTERM", onSignal);
    process.off("SIGINT", onSignal);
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
