/**
 * Zero-Token Incremental Code Indexer & Persistent Engineering Memory
 *
 * Cuts Gemini API token usage dramatically across autonomous workflows without spending
 * a single API token on indexing or embeddings:
 *
 * 1. Incremental SHA-256 Code Index (`code-index.json` on `pluribus-ai-state`):
 *    - Tracks every editable Lua/Python file across Pluribus* addons & tools/.
 *    - Only re-parses files whose SHA-256 content hash changed since the last run.
 *    - Extracts function/method line ranges, global namespaces, WoW events, slash commands,
 *      and top header summaries deterministically.
 *
 * 2. Zero-Token Symbol & Stack-Trace Search (`queryCodeIndex`):
 *    - Matches stack traces (`File.lua:412`), function names, globals, events, and addon labels
 *      directly against the index.
 *    - Lets triage and continuous-audit scripts locate exact symbols without extra LLM calls.
 *
 * 3. Targeted Context Slicing (`buildTargetedFilesContext`):
 *    - Includes small files in full, while slicing large (>14 KB) files into:
 *      file header + compact symbol table of contents + full verbatim windows around matched
 *      functions/lines (preserving verbatim search/replace fidelity while saving 50-85% tokens).
 *
 * 4. Persistent Cross-Run Memory (`memory.json` on `pluribus-ai-state`):
 *    - Remembers hard-won Warcraft Forever 1.60.1 / Lua 5.1 / CurseForge lessons from solved
 *      issues so future runs avoid repeating the same mistakes.
 *    - Tracks SHA-256 hashes of cleanly audited files so `continuous-audit.mjs` skips unchanged
 *      files instead of paying tokens to re-read identical code over and over.
 */
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { ADDON_DIRS, isAllowedEditPath } from "./lua-validator.mjs";

export const CODE_INDEX_VERSION = 1;
export const MEMORY_STATE_VERSION = 1;
export const MAX_MEMORY_LESSONS = 120;
export const DEFAULT_AUDIT_FRESHNESS_DAYS = 14;

const SEED_INVARIANTS = [
  {
    id: "inv-lua51",
    kind: "invariant",
    addons: ["PluribusCore"],
    files: [],
    symbols: ["Lua51", "math.floor"],
    summary: "Warcraft Forever 1.60.1 runs strict Lua 5.1 (no '//' integer division, no 'goto', no bitwise operators).",
    rootCause: "Lua 5.2+ syntax causes immediate load errors in WoW 1.60.1.",
    solutionPattern: "Use math.floor(a / b), standard Lua 5.1 loops/guards, and bit/bit32 guards where applicable.",
    issueNumber: 0,
    updatedAt: "2026-01-01T00:00:00.000Z",
  },
  {
    id: "inv-combat-lockdown",
    kind: "invariant",
    addons: ["PluribusCore", "PluribusHealer", "PluribusRaid"],
    files: [],
    symbols: ["InCombatLockdown", "SecureActionButtonTemplate", "SetRaidTarget", "CheckInteractDistance"],
    summary: "Never mutate protected/secure frames or call CheckInteractDistance/SetRaidTarget unsafely in combat.",
    rootCause: "Triggers ADDON_ACTION_BLOCKED or ADDON_ACTION_FORBIDDEN taint errors during raid/combat encounters.",
    solutionPattern:
      "Guard frame mutations with `not (InCombatLockdown and InCombatLockdown())`, use SecureActionButtonTemplate `/tm` macros for raid markers, and use spell-range APIs in combat.",
    issueNumber: 0,
    updatedAt: "2026-01-01T00:00:00.000Z",
  },
  {
    id: "inv-worldmap-child",
    kind: "invariant",
    addons: ["PluribusNavigation"],
    files: ["PluribusNavigation/Modules/HiveNavigation.lua"],
    symbols: ["WorldMapFrame", "ScrollContainer", "OnMouseDown", "OnMouseUp"],
    summary: "NEVER hook OnMouseDown or OnMouseUp on WorldMapFrame.ScrollContainer.Child.",
    rootCause: "Intercepting mouse events on Blizzard's ScrollContainer.Child breaks native WorldMap zone clicking.",
    solutionPattern: "Attach map overlays/tooltips without hooking OnMouseDown/OnMouseUp on ScrollContainer.Child.",
    issueNumber: 0,
    updatedAt: "2026-01-01T00:00:00.000Z",
  },
  {
    id: "inv-sandbox-db",
    kind: "invariant",
    addons: ["PluribusDB", "PluribusNavigation"],
    files: ["PluribusNavigation/Data/ExtractedNavMesh.lua"],
    symbols: ["PluribusDB", "ExtractedNavMesh"],
    summary: "Never edit files inside PluribusDB/ or PluribusNavigation/Data/ExtractedNavMesh.lua directly.",
    rootCause: "Generated locally on maintainer's PC from game files; direct edits are blocked by patcher sandbox.",
    solutionPattern: "Fix DB/NavMesh generation bugs in tools/*.py or handle compatibility in the runtime consumer addon.",
    issueNumber: 0,
    updatedAt: "2026-01-01T00:00:00.000Z",
  },
];

const STOP_WORDS = new Set([
  "the", "and", "for", "with", "that", "this", "from", "when", "into", "your", "have", "does",
  "should", "would", "could", "there", "their", "about", "after", "before", "while", "where",
  "issue", "error", "failed", "failing", "check", "tests", "test", "main", "addon", "pluribus",
  "lua", "file", "files", "line", "lines", "code", "fix", "bug", "update", "using", "only",
  "return", "local", "function", "true", "false", "nil", "self", "then", "else", "end",
]);

export function sha256Hex(content) {
  return crypto.createHash("sha256").update(String(content ?? ""), "utf8").digest("hex");
}

function normalizeRelPath(p) {
  return String(p || "").replace(/\\/g, "/").replace(/^\/+/, "");
}

function inferAddonFromPath(relPath) {
  const norm = normalizeRelPath(relPath);
  const top = norm.split("/")[0];
  return ADDON_DIRS.includes(top) ? top : "";
}

/**
 * Extracts deterministic structural metadata (functions + line ranges, globals, WoW events,
 * slash commands, risk flags, and top comment summary) from a Lua 5.1 source file.
 */
export function indexLuaSource(src, relPath = "") {
  const lines = String(src || "").split(/\r?\n/);
  const totalLines = lines.length;

  // Extract concise summary from top header comments (first 15 lines)
  const headerComments = [];
  for (let i = 0; i < Math.min(15, totalLines); i++) {
    const trimmed = lines[i].trim();
    if (trimmed.startsWith("--") && !trimmed.startsWith("--[[") && !/^--[\s=-]+$/.test(trimmed)) {
      const clean = trimmed.replace(/^--+\s*/, "").trim();
      if (clean.length >= 6) headerComments.push(clean);
      if (headerComments.length >= 2) break;
    } else if (trimmed.length > 0 && !trimmed.startsWith("--")) {
      break;
    }
  }

  /** @type {Array<{ name: string, startLine: number, endLine: number, isLocal: boolean }>} */
  const rawFuncs = [];
  const globalsSet = new Set();
  const eventsSet = new Set();
  const slashSet = new Set();

  const fnDeclRx = /^\s*(local\s+)?function\s+([A-Za-z_][A-Za-z0-9_.:]*)\s*\(/;
  const fnAssignRx = /^\s*(local\s+)?([A-Za-z_][A-Za-z0-9_.]*)\s*=\s*function\s*\(/;
  const globalAssignRx = /^(?:_G\.)?(Pluribus[A-Za-z0-9_]+)\s*=/;
  const eventRx = /RegisterEvent\s*\(\s*["']([A-Z0-9_]+)["']\s*\)/g;
  const slashRx = /SLASH_[A-Z0-9_]+\s*=\s*["'](\/[A-Za-z0-9_-]+)["']/g;

  for (let i = 0; i < totalLines; i++) {
    const line = lines[i];
    const lineNo = i + 1;

    const fm = line.match(fnDeclRx);
    if (fm) {
      rawFuncs.push({
        name: fm[2],
        startLine: lineNo,
        endLine: lineNo,
        isLocal: Boolean(fm[1]),
      });
    } else {
      const am = line.match(fnAssignRx);
      if (am && !line.trim().startsWith("--")) {
        rawFuncs.push({
          name: am[2],
          startLine: lineNo,
          endLine: lineNo,
          isLocal: Boolean(am[1]),
        });
      }
    }

    const gm = line.match(globalAssignRx);
    if (gm) globalsSet.add(gm[1]);

    let em;
    while ((em = eventRx.exec(line)) !== null) {
      eventsSet.add(em[1]);
    }
    let sm;
    while ((sm = slashRx.exec(line)) !== null) {
      slashSet.add(sm[1]);
    }
  }

  // Compute approximate endLine for each function (capped at next top-level function start - 1)
  for (let i = 0; i < rawFuncs.length; i++) {
    const cur = rawFuncs[i];
    const nextStart = i + 1 < rawFuncs.length ? rawFuncs[i + 1].startLine - 1 : totalLines;
    cur.endLine = Math.max(cur.startLine, nextStart);
  }

  const tags = [];
  if (/OnUpdate/.test(src)) tags.push("OnUpdate");
  if (/SecureActionButtonTemplate|SetAttribute/.test(src)) tags.push("SecureFrame");
  if (/InCombatLockdown/.test(src)) tags.push("CombatGuard");
  if (/SendAddonMessage|HiveComms/.test(src)) tags.push("Comms");
  if (/WorldMapFrame/.test(src)) tags.push("WorldMap");

  return {
    addon: inferAddonFromPath(relPath),
    lang: "lua",
    bytes: Buffer.byteLength(src, "utf8"),
    lines: totalLines,
    summary: headerComments.join(" — ").slice(0, 180),
    globals: [...globalsSet].slice(0, 20),
    events: [...eventsSet].slice(0, 24),
    slashCommands: [...slashSet].slice(0, 12),
    tags,
    symbols: rawFuncs.slice(0, 180).map((f) => ({
      name: f.name,
      startLine: f.startLine,
      endLine: f.endLine,
      local: f.isLocal ? 1 : 0,
    })),
  };
}

/**
 * Extracts deterministic structural metadata from a Python script in tools/.
 */
export function indexPythonSource(src, relPath = "") {
  const lines = String(src || "").split(/\r?\n/);
  const totalLines = lines.length;
  const rawFuncs = [];
  let summary = "";

  const docMatch = String(src || "").match(/^\s*(?:#![^\n]*\n)?\s*(?:"""([\s\S]{5,240}?)"""|'''([\s\S]{5,240}?)''')/);
  if (docMatch) {
    summary = (docMatch[1] || docMatch[2] || "").replace(/\s+/g, " ").trim().slice(0, 180);
  }

  const pyRx = /^\s*(def|class)\s+([A-Za-z_][A-Za-z0-9_]*)\s*[(:]/;
  for (let i = 0; i < totalLines; i++) {
    const m = lines[i].match(pyRx);
    if (m) {
      rawFuncs.push({
        name: m[2],
        startLine: i + 1,
        endLine: i + 1,
        local: m[1] === "def" && m[2].startsWith("_") ? 1 : 0,
      });
    }
  }
  for (let i = 0; i < rawFuncs.length; i++) {
    const nextStart = i + 1 < rawFuncs.length ? rawFuncs[i + 1].startLine - 1 : totalLines;
    rawFuncs[i].endLine = Math.max(rawFuncs[i].startLine, nextStart);
  }

  return {
    addon: inferAddonFromPath(relPath),
    lang: "python",
    bytes: Buffer.byteLength(src, "utf8"),
    lines: totalLines,
    summary,
    globals: [],
    events: [],
    slashCommands: [],
    tags: ["PythonTool"],
    symbols: rawFuncs.slice(0, 120),
  };
}

export function createEmptyCodeIndex(now = new Date()) {
  return {
    version: CODE_INDEX_VERSION,
    updatedAt: now.toISOString(),
    files: {},
  };
}

export function loadCodeIndex(filePath) {
  try {
    if (filePath && fs.existsSync(filePath)) {
      const parsed = JSON.parse(fs.readFileSync(filePath, "utf8"));
      if (parsed && typeof parsed === "object" && parsed.version === CODE_INDEX_VERSION && parsed.files) {
        return parsed;
      }
    }
  } catch {
    // Rebuild cleanly if corrupt
  }
  return createEmptyCodeIndex();
}

export function saveCodeIndex(filePath, index, now = new Date()) {
  if (!filePath || !index) return;
  index.updatedAt = now.toISOString();
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  fs.writeFileSync(filePath, JSON.stringify(index, null, 2) + "\n", "utf8");
}

function collectIndexableFiles(repoRoot) {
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
        if (sz <= 450_000) {
          results.push(rel);
        }
      }
    }
  };
  for (const addon of ADDON_DIRS) {
    if (addon === "PluribusDB") continue;
    walk(addon);
  }
  if (fs.existsSync(path.join(repoRoot, "tools"))) walk("tools");
  return results.sort();
}

/**
 * Incrementally updates the code index against the current workspace.
 * Unchanged files (identical SHA-256 hash) are reused instantly without re-parsing!
 */
export function buildOrUpdateCodeIndex(repoRoot, existingIndex = null, now = new Date()) {
  const prevFiles = (existingIndex && existingIndex.version === CODE_INDEX_VERSION && existingIndex.files) || {};
  const nextFiles = {};
  const relPaths = collectIndexableFiles(repoRoot);

  let reused = 0;
  let reindexed = 0;

  for (const rel of relPaths) {
    const abs = path.join(repoRoot, rel);
    const content = fs.readFileSync(abs, "utf8");
    const hash = sha256Hex(content);
    const prev = prevFiles[rel];

    if (prev && prev.hash === hash) {
      nextFiles[rel] = prev;
      reused++;
      continue;
    }

    const meta = rel.endsWith(".py") ? indexPythonSource(content, rel) : indexLuaSource(content, rel);
    nextFiles[rel] = {
      hash,
      ...meta,
    };
    reindexed++;
  }

  const removed = Object.keys(prevFiles).filter((k) => !nextFiles[k]).length;

  return {
    index: {
      version: CODE_INDEX_VERSION,
      updatedAt: now.toISOString(),
      files: nextFiles,
    },
    stats: {
      totalFiles: relPaths.length,
      reused,
      reindexed,
      removed,
    },
  };
}

/**
 * Extracts file paths, stack-trace line hints, identifiers, slash commands, and keywords from issue text.
 */
function extractQuerySignals(text) {
  const raw = String(text || "");
  const exactPaths = new Set();
  const baseFileNames = new Map(); // lowercase basename -> Set<lineNumber>
  const slashCommands = new Set();
  const identifiers = new Set();
  const keywords = new Set();

  // Match paths & optional `:line` (e.g. PluribusHealer/Modules/HiveHealBot.lua:412 or HiveHealBot.lua:412)
  const pathRx = /([A-Za-z0-9_./\\-]+\.(?:lua|py|toc))(?::(\d+))?/gi;
  let m;
  while ((m = pathRx.exec(raw)) !== null) {
    const p = normalizeRelPath(m[1]);
    const lineNo = m[2] ? Number(m[2]) : 0;
    exactPaths.add(p.toLowerCase());
    const base = path.basename(p).toLowerCase();
    if (!baseFileNames.has(base)) baseFileNames.set(base, new Set());
    if (lineNo > 0) baseFileNames.get(base).add(lineNo);
  }

  // Match slash commands like /plb, /plberrors
  const slashRx = /(?:^|[\s`("'])(\/[a-zA-Z][a-zA-Z0-9_-]{1,24})\b/g;
  while ((m = slashRx.exec(raw)) !== null) {
    slashCommands.add(m[1].toLowerCase());
  }

  // Match CamelCase / snake_case / UPPER_CASE / method names (`Foo:Bar`, `IsUnitInHealRange`, `PLAYER_REGEN_DISABLED`)
  const identRx = /\b([A-Za-z_][A-Za-z0-9_]*(?:[:.][A-Za-z_][A-Za-z0-9_]*)?)\b/g;
  while ((m = identRx.exec(raw)) !== null) {
    const tok = m[1];
    if (tok.length < 4) continue;
    const lower = tok.toLowerCase();
    if (STOP_WORDS.has(lower)) continue;
    const isCodeLike =
      tok.includes(":") ||
      tok.includes(".") ||
      tok.includes("_") ||
      /[a-z][A-Z]/.test(tok) ||
      /^[A-Z][A-Z0-9_]{4,}$/.test(tok);
    if (isCodeLike) {
      identifiers.add(lower);
      // Also store leaf method name for Foo:Bar
      const parts = lower.split(/[:.]/);
      for (const part of parts) {
        if (part.length >= 4 && !STOP_WORDS.has(part)) identifiers.add(part);
      }
    } else if (tok.length >= 5) {
      keywords.add(lower);
    }
  }

  return { exactPaths, baseFileNames, slashCommands, identifiers, keywords };
}

/**
 * Deterministic zero-token search over the code index to locate exact candidate files,
 * matched functions, and line ranges for an issue.
 */
export function queryCodeIndex(
  index,
  {
    title = "",
    body = "",
    threadText = "",
    addons = [],
    maxFiles = 6,
  } = {}
) {
  const filesMap = index?.files || {};
  const combinedText = `${title}\n${body}\n${threadText}`;
  const signals = extractQuerySignals(combinedText);
  const addonFilter = new Set((addons || []).map((a) => String(a || "").trim()));

  const scored = [];
  let hasExplicitFileHit = false;
  let hasStrongSymbolHit = false;

  for (const [relPath, entry] of Object.entries(filesMap)) {
    const relLower = relPath.toLowerCase();
    const baseLower = path.basename(relPath).toLowerCase();
    const stemLower = baseLower.replace(/\.(lua|py)$/i, "");
    let score = 0;
    const matchedSymbols = [];
    const matchedLines = new Set();

    // 1. Exact path or filename hit (highest signal!)
    if (signals.exactPaths.has(relLower)) {
      score += 120;
      hasExplicitFileHit = true;
    } else if (signals.baseFileNames.has(baseLower)) {
      score += 95;
      hasExplicitFileHit = true;
    }
    if (signals.baseFileNames.has(baseLower)) {
      for (const ln of signals.baseFileNames.get(baseLower)) matchedLines.add(ln);
    }

    // 2. Module stem mentioned (e.g. "HiveHealBot" or "CharacterManager")
    if (stemLower.length >= 5 && (signals.identifiers.has(stemLower) || signals.keywords.has(stemLower))) {
      score += 45;
    }

    // 3. Addon label alignment
    if (addonFilter.size > 0 && entry.addon && addonFilter.has(entry.addon)) {
      score += 14;
    }

    // 4. Slash command match
    for (const sc of entry.slashCommands || []) {
      if (signals.slashCommands.has(sc.toLowerCase())) {
        score += 65;
        hasStrongSymbolHit = true;
      }
    }

    // 5. Global namespace match
    for (const g of entry.globals || []) {
      if (signals.identifiers.has(g.toLowerCase())) {
        score += 40;
        hasStrongSymbolHit = true;
      }
    }

    // 6. WoW event match
    for (const ev of entry.events || []) {
      if (signals.identifiers.has(ev.toLowerCase())) {
        score += 24;
      }
    }

    // 7. Function / method symbol match
    for (const sym of entry.symbols || []) {
      const symLower = sym.name.toLowerCase();
      const leaf = symLower.split(/[:.]/).pop();
      let symScore = 0;

      if (signals.identifiers.has(symLower)) {
        symScore += 55;
      } else if (leaf && leaf.length >= 6 && signals.identifiers.has(leaf)) {
        symScore += 38;
      } else if (leaf && leaf.length >= 7 && signals.keywords.has(leaf)) {
        symScore += 18;
      }

      // Line hit from stack trace falls inside this symbol's range
      for (const ln of matchedLines) {
        if (ln >= sym.startLine && ln <= sym.endLine) {
          symScore += 60;
        }
      }

      if (symScore > 0) {
        score += Math.min(80, symScore);
        if (symScore >= 38) hasStrongSymbolHit = true;
        matchedSymbols.push({ ...sym, score: symScore });
      }
    }

    // 8. Keyword hits in header summary
    const summaryLower = String(entry.summary || "").toLowerCase();
    if (summaryLower) {
      let kwHits = 0;
      for (const kw of signals.keywords) {
        if (summaryLower.includes(kw)) kwHits++;
      }
      score += Math.min(18, kwHits * 6);
    }

    if (score > 0) {
      matchedSymbols.sort((a, b) => b.score - a.score);
      scored.push({
        path: relPath,
        addon: entry.addon,
        score,
        bytes: entry.bytes,
        lines: entry.lines,
        matchedSymbols: matchedSymbols.slice(0, 8),
        matchedLines: [...matchedLines].sort((a, b) => a - b),
      });
    }
  }

  scored.sort((a, b) => b.score - a.score || a.path.localeCompare(b.path));
  const topFiles = scored.slice(0, maxFiles);
  const topScore = topFiles[0]?.score || 0;

  let confidence = "low";
  if ((hasExplicitFileHit && topScore >= 90) || (hasStrongSymbolHit && topScore >= 75)) {
    confidence = "high";
  } else if (topScore >= 35) {
    confidence = "medium";
  }

  return {
    topFiles,
    confidence,
    canSkipFileLocate: confidence === "high" && topFiles.length > 0,
    compactIndexSummary: formatCompactIndexSummary(index, {
      addons: addonFilter.size > 0 ? [...addonFilter] : topFiles.map((f) => f.addon).filter(Boolean),
    }),
  };
}

/**
 * Formats a compact (~1.5-3 KB) symbol directory of relevant addons so `triage.mjs` or
 * fallback `file_locate` can locate files with minimal tokens.
 */
export function formatCompactIndexSummary(index, { addons = [], maxChars = 4200 } = {}) {
  const filesMap = index?.files || {};
  const filterSet = new Set((addons || []).filter(Boolean));
  const entries = Object.entries(filesMap)
    .filter(([, meta]) => filterSet.size === 0 || filterSet.has(meta.addon) || meta.addon === "PluribusCore")
    .sort(([a], [b]) => a.localeCompare(b));

  const lines = [];
  let used = 0;
  for (const [rel, meta] of entries) {
    const syms = (meta.symbols || [])
      .filter((s) => !s.local)
      .slice(0, 6)
      .map((s) => s.name)
      .join(", ");
    const tagPart = meta.tags?.length ? ` [${meta.tags.join(",")}]` : "";
    const line = `${rel} (${Math.ceil((meta.bytes || 0) / 1024)}KB, ${meta.lines || 0}L)${tagPart}${syms ? ` :: ${syms}` : ""}`;
    if (used + line.length + 1 > maxChars) break;
    lines.push(line);
    used += line.length + 1;
  }
  return lines.join("\n");
}

function mergeLineRanges(ranges, totalLines) {
  if (!ranges.length) return [];
  const clamped = ranges
    .map(([s, e]) => [Math.max(1, s), Math.min(totalLines, e)])
    .filter(([s, e]) => s <= e)
    .sort((a, b) => a[0] - b[0]);

  const merged = [clamped[0]];
  for (let i = 1; i < clamped.length; i++) {
    const [s, e] = clamped[i];
    const last = merged[merged.length - 1];
    if (s <= last[1] + 8) {
      last[1] = Math.max(last[1], e);
    } else {
      merged.push([s, e]);
    }
  }
  return merged;
}

const BODY_SCAN_STOPWORDS = new Set([
  "function",
  "return",
  "elseif",
  "local",
  "string",
  "number",
  "table",
  "boolean",
  "createframe",
  "uiparent",
  "pluribus",
  "pluribuscore",
  "pluribusdb",
  "pluribusraid",
  "pluribushealer",
  "pluribusnavigation",
  "pluribuseconomy",
  "pluribusgear",
  "pluribusguild",
  "pluribusinventory",
  "pluribusloot",
  "pluribustooltips",
  "failed",
  "failure",
  "error",
  "errors",
  "issue",
  "module",
  "modules",
  "button",
  "frame",
  "frames",
  "update",
  "default",
  "config",
  "values",
  "status",
  "should",
  "without",
  "because",
  "inside",
  "combat",
]);

function extractExplicitLineRangesForFile(queryText, rel, baseLower, totalLines) {
  const ranges = [];
  const text = String(queryText || "");
  if (!text) return ranges;

  // 1. Direct `path:start-end` or `File.lua:start-end`
  const escapedBase = baseLower.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const fileLineRe = new RegExp(`${escapedBase}[^\\n]{0,60}?(?:lines?\\s*|L|:)(\\d{1,5})(?:\\s*[-–to]+\\s*L?(\\d{1,5}))?`, "gi");
  let m;
  while ((m = fileLineRe.exec(text)) !== null) {
    const start = Number(m[1]);
    const end = m[2] ? Number(m[2]) : start;
    if (start >= 1 && start <= totalLines) {
      ranges.push([Math.max(1, Math.min(start, end)), Math.min(totalLines, Math.max(start, end))]);
    }
  }

  // 2. General `lines 591-1135` / `line 697-698` / `L574-L704` mentions when query references this file
  const mentionsFile =
    text.toLowerCase().includes(baseLower) ||
    text.toLowerCase().includes(rel.toLowerCase());
  if (mentionsFile) {
    const genericRe = /\b(?:lines?\s*|L)(\d{2,5})\s*[-–]\s*L?(\d{2,5})\b/gi;
    while ((m = genericRe.exec(text)) !== null) {
      const start = Number(m[1]);
      const end = Number(m[2]);
      if (start >= 1 && end >= start && end <= totalLines && end - start <= 700) {
        ranges.push([start, end]);
      }
    }
  }

  return ranges;
}

function mergePrioritizedRanges(items, totalLines) {
  if (!items.length) return [];
  const clamped = items
    .map((it) => ({
      start: Math.max(1, it.start),
      end: Math.min(totalLines, it.end),
      priority: it.priority || 1,
    }))
    .filter((it) => it.start <= it.end)
    .sort((a, b) => a.start - b.start);

  const merged = [clamped[0]];
  for (let i = 1; i < clamped.length; i++) {
    const cur = clamped[i];
    const last = merged[merged.length - 1];
    if (cur.start <= last.end + 8) {
      last.end = Math.max(last.end, cur.end);
      last.priority = Math.max(last.priority, cur.priority);
    } else {
      merged.push(cur);
    }
  }
  return merged;
}

export function formatNumberedLines(text, startLine = 1) {
  const lines = String(text ?? "").replace(/\r\n/g, "\n").split("\n");
  return lines.map((line, idx) => `${startLine + idx}| ${line}`).join("\n");
}

/**
 * Builds a token-optimized source context for the target files:
 * - Small/normal files (<= `fullFileThreshold` chars) or `forceFullFiles` are included verbatim in full
 *   with 1-based line numbers (`129| ...`) so `mode: "replace_lines"` edits apply with near-100% reliability.
 * - Truly massive files (> `fullFileThreshold` chars) are sliced cleanly using zero-token symbol + body-identifier
 *   + line-range scanning, prioritizing matched sections BEFORE header/fallback sections.
 */
export function buildTargetedFilesContext(
  repoRoot,
  filePaths = [],
  {
    index = null,
    queryText = "",
    maxTotalChars = 125_000,
    fullFileThreshold = 45_000,
    paddingLines = 22,
    forceFullFiles = [],
    requestedSymbols = [],
    includeLineNumbers = true,
  } = {}
) {
  const combinedQuery =
    Array.isArray(requestedSymbols) && requestedSymbols.length > 0
      ? `${queryText}\n${requestedSymbols.join(" ")}`
      : queryText;
  const signals = extractQuerySignals(combinedQuery);
  const requestedSymSet = new Set(
    (requestedSymbols || [])
      .map((s) => String(s || "").trim().toLowerCase())
      .filter(Boolean)
  );
  const forceFullSet = new Set(
    (Array.isArray(forceFullFiles) ? forceFullFiles : [...(forceFullFiles || [])])
      .map((p) => normalizeRelPath(p))
      .filter(Boolean)
  );

  // Pin forceFullFiles (e.g. files whose previous edit failed) to the front so they are NEVER starved
  const orderedPaths = [];
  const seenPaths = new Set();
  for (const rawRel of [...filePaths]) {
    const rel = normalizeRelPath(rawRel);
    if (!rel || seenPaths.has(rel)) continue;
    if (forceFullSet.has(rel)) {
      orderedPaths.push(rel);
      seenPaths.add(rel);
    }
  }
  for (const rawRel of filePaths) {
    const rel = normalizeRelPath(rawRel);
    if (!rel || seenPaths.has(rel)) continue;
    orderedPaths.push(rel);
    seenPaths.add(rel);
  }

  // Filter to existing allowed files up front so we can divide remaining budget fairly across remaining files
  const validFiles = orderedPaths.filter((rel) => isAllowedEditPath(rel) && fs.existsSync(path.join(repoRoot, rel)));

  const blocks = [];
  let usedChars = 0;
  let fullBytesTotal = 0;
  let slicedFilesCount = 0;
  const lineNumNote = includeLineNumbers
    ? "; line numbers 'N| ' are reference-only for mode='replace_lines' (startLine/endLine) — NEVER include 'N| ' in replace/search"
    : "";

  for (let fileIdx = 0; fileIdx < validFiles.length; fileIdx++) {
    const rel = validFiles[fileIdx];
    const abs = path.join(repoRoot, rel);
    const content = fs.readFileSync(abs, "utf8");
    fullBytesTotal += content.length;

    const remainingBudget = maxTotalChars - usedChars;
    if (remainingBudget < 2500) break;

    const remainingFiles = validFiles.length - fileIdx;
    const isForcedFull = forceFullSet.has(rel);
    const entry = index?.files?.[rel] || null;
    const shouldSlice =
      !isForcedFull &&
      content.length > fullFileThreshold &&
      entry &&
      Array.isArray(entry.symbols) &&
      entry.symbols.length >= 2;

    if (!shouldSlice) {
      // Reserve headroom for subsequent files unless this file is explicitly pinned or small
      const fairShare =
        isForcedFull || remainingFiles === 1
          ? remainingBudget
          : Math.max(12_000, Math.floor(remainingBudget / remainingFiles));
      const targetRenderedChars = Math.min(remainingBudget, Math.max(fairShare, Math.min(content.length, fullFileThreshold)));
      const rawBudgetChars = includeLineNumbers
        ? Math.max(1500, Math.floor((targetRenderedChars - 300) * 0.84))
        : Math.max(1500, targetRenderedChars - 300);
      let chunk = content;
      let isTruncated = false;
      if (chunk.length > rawBudgetChars) {
        // Prefer cutting on a newline boundary so line numbers and code stay clean
        const cut = chunk.lastIndexOf("\n", rawBudgetChars);
        chunk = chunk.slice(0, cut > rawBudgetChars * 0.6 ? cut : rawBudgetChars);
        isTruncated = true;
      }
      const renderedBody = includeLineNumbers ? formatNumberedLines(chunk, 1) : chunk;
      const bodyWithNote = isTruncated
        ? renderedBody + "\n-- [TRUNCATED FOR TOKEN BUDGET — remaining lines exist intact on disk] --"
        : renderedBody;
      const totalLines = content.split(/\r?\n/).length;
      const label = isTruncated
        ? `PARTIAL — truncated at ${chunk.length}/${content.length} chars for token budget; rest of file exists intact on disk${lineNumNote}`
        : `FULL — ${totalLines} lines${lineNumNote}`;
      const fullBlock = `=== FILE: ${rel} (${label}) ===\n${bodyWithNote}\n=== END FILE: ${rel} ===`;
      blocks.push(fullBlock);
      usedChars += fullBlock.length;
      continue;
    }

    // Smart zero-token symbol + body-identifier + line-range slicing for truly huge files!
    const lines = content.split(/\r?\n/);
    const totalLines = lines.length;
    const baseLower = path.basename(rel).toLowerCase();
    const explicitLines = signals.baseFileNames.get(baseLower) || new Set();
    const explicitRanges = extractExplicitLineRangesForFile(combinedQuery, rel, baseLower, totalLines);

    // High-signal identifiers to scan for inside function bodies (catches SetRaidTarget, CheckInteractDistance, worldPinButtons, etc.)
    const bodyScanTokens = [...signals.identifiers]
      .filter((tok) => tok.length >= 6 && !BODY_SCAN_STOPWORDS.has(tok) && !/^\d+$/.test(tok))
      .slice(0, 40);

    const bodyHitLines = [];
    const symbolBodyHits = new Map();
    if (bodyScanTokens.length > 0) {
      for (let i = 0; i < totalLines; i++) {
        const lowerLine = lines[i].toLowerCase();
        for (const tok of bodyScanTokens) {
          if (lowerLine.includes(tok)) {
            const lineNum = i + 1;
            bodyHitLines.push(lineNum);
            for (const sym of entry.symbols) {
              if (lineNum >= sym.startLine && lineNum <= sym.endLine) {
                symbolBodyHits.set(sym.name, (symbolBodyHits.get(sym.name) || 0) + 1);
                break;
              }
            }
            break;
          }
        }
        if (bodyHitLines.length >= 24) break;
      }
    }

    const scoredSyms = entry.symbols.map((sym) => {
      const symLower = sym.name.toLowerCase();
      const leaf = symLower.split(/[:.]/).pop();
      let score = 0;
      if (requestedSymSet.has(symLower) || (leaf && requestedSymSet.has(leaf))) score += 120;
      if (signals.identifiers.has(symLower)) score += 60;
      else if (leaf && leaf.length >= 5 && signals.identifiers.has(leaf)) score += 45;
      else if (leaf && leaf.length >= 6 && signals.keywords.has(leaf)) score += 18;
      for (const ln of explicitLines) {
        if (ln >= sym.startLine && ln <= sym.endLine) score += 80;
      }
      for (const [rs, re] of explicitRanges) {
        if (sym.endLine >= rs && sym.startLine <= re) score += 85;
      }
      const bHits = symbolBodyHits.get(sym.name) || 0;
      if (bHits > 0) score += Math.min(70, 28 + bHits * 12);
      return { ...sym, score };
    });

    const hitSyms = scoredSyms.filter((s) => s.score > 0).sort((a, b) => b.score - a.score);
    const prioritizedRanges = [
      { start: 1, end: Math.min(55, totalLines), priority: 1 },
    ];

    for (const ln of explicitLines) {
      prioritizedRanges.push({ start: ln - paddingLines, end: ln + paddingLines, priority: 3 });
    }
    for (const [rs, re] of explicitRanges) {
      prioritizedRanges.push({ start: rs - 10, end: Math.min(re + 10, rs + 220), priority: 3 });
    }
    for (const ln of bodyHitLines.slice(0, 12)) {
      prioritizedRanges.push({ start: ln - paddingLines, end: ln + paddingLines, priority: 2.5 });
    }

    const pickedSyms = hitSyms.length > 0 ? hitSyms.slice(0, 6) : entry.symbols.slice(0, 5);
    for (const sym of pickedSyms) {
      const cappedEnd = Math.min(sym.endLine, sym.startLine + 180);
      prioritizedRanges.push({
        start: sym.startLine - Math.min(10, paddingLines),
        end: cappedEnd + Math.min(10, paddingLines),
        priority: sym.score >= 80 ? 3 : sym.score > 0 ? 2 : 1,
      });
    }

    const merged = mergePrioritizedRanges(prioritizedRanges, totalLines);
    const tocLines = entry.symbols
      .slice(0, 45)
      .map((s) => `  L${s.startLine}-L${s.endLine}: ${s.name}`)
      .join("\n");

    const headerChunk = [
      `=== FILE: ${rel} (INDEXED SLICE — ${totalLines} lines total; omitted lines exist intact on disk${lineNumNote}) ===`,
      `-- Symbol Index (${entry.symbols.length} symbols):\n${tocLines}`,
    ];

    const perFileBudget = Math.min(
      remainingBudget,
      Math.max(14_000, Math.floor(remainingBudget / Math.max(1, remainingFiles)))
    );
    let fileChars = headerChunk.join("\n").length;

    const candidatesByPriority = [...merged].sort((a, b) => b.priority - a.priority || a.start - b.start);
    const chosenBlocks = [];
    for (const rng of candidatesByPriority) {
      const sliceRaw = lines.slice(rng.start - 1, rng.end).join("\n");
      const sliceText = includeLineNumbers ? formatNumberedLines(sliceRaw, rng.start) : sliceRaw;
      const block = `-- [VERBATIM LINES ${rng.start}-${rng.end} of ${totalLines}] --\n${sliceText}`;
      if (fileChars + block.length > perFileBudget && chosenBlocks.length > 0) {
        continue;
      }
      chosenBlocks.push({ start: rng.start, block });
      fileChars += block.length;
    }
    chosenBlocks.sort((a, b) => a.start - b.start);

    const sectionChunks = [...headerChunk, ...chosenBlocks.map((b) => b.block), `=== END FILE: ${rel} ===`];
    const rendered = sectionChunks.join("\n\n");
    blocks.push(rendered);
    usedChars += rendered.length;
    slicedFilesCount++;
  }

  const savedChars = Math.max(0, fullBytesTotal - usedChars);
  return {
    text: blocks.join("\n\n"),
    usedChars,
    fullChars: fullBytesTotal,
    savedChars,
    estimatedTokensSaved: Math.round(savedChars / 3.8),
    slicedFilesCount,
  };
}

// ============================================================================
// Persistent Engineering Memory (`memory.json` on `pluribus-ai-state`)
// ============================================================================

export function createEmptyMemoryState(now = new Date()) {
  return {
    version: MEMORY_STATE_VERSION,
    updatedAt: now.toISOString(),
    lessons: structuredClone(SEED_INVARIANTS),
    auditedFiles: {},
    reportedFindings: [],
    stats: {
      totalTokensSavedEstimate: 0,
      fileLocateCallsSkipped: 0,
      unchangedFilesSkipped: 0,
      lessonsRecorded: 0,
    },
  };
}

export function loadMemoryState(filePath, now = new Date()) {
  try {
    if (filePath && fs.existsSync(filePath)) {
      const parsed = JSON.parse(fs.readFileSync(filePath, "utf8"));
      if (parsed && typeof parsed === "object" && parsed.version === MEMORY_STATE_VERSION) {
        const state = {
          version: MEMORY_STATE_VERSION,
          updatedAt: parsed.updatedAt || now.toISOString(),
          lessons: Array.isArray(parsed.lessons) ? parsed.lessons : [],
          auditedFiles: parsed.auditedFiles && typeof parsed.auditedFiles === "object" ? parsed.auditedFiles : {},
          reportedFindings: Array.isArray(parsed.reportedFindings) ? parsed.reportedFindings.slice(-400) : [],
          stats: {
            totalTokensSavedEstimate: Number(parsed.stats?.totalTokensSavedEstimate) || 0,
            fileLocateCallsSkipped: Number(parsed.stats?.fileLocateCallsSkipped) || 0,
            unchangedFilesSkipped: Number(parsed.stats?.unchangedFilesSkipped) || 0,
            lessonsRecorded: Number(parsed.stats?.lessonsRecorded) || 0,
          },
        };
        // Ensure core invariants are always present
        const existingIds = new Set(state.lessons.map((l) => l.id));
        for (const seed of SEED_INVARIANTS) {
          if (!existingIds.has(seed.id)) {
            state.lessons.unshift(structuredClone(seed));
          }
        }
        return state;
      }
    }
  } catch {
    // Fall back to fresh memory state
  }
  return createEmptyMemoryState(now);
}

export function saveMemoryState(filePath, memory, now = new Date()) {
  if (!filePath || !memory) return;
  memory.updatedAt = now.toISOString();
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  fs.writeFileSync(filePath, JSON.stringify(memory, null, 2) + "\n", "utf8");
}

/**
 * Records a concise engineering lesson from a solved issue or validation fix so future
 * autonomous runs inherit the knowledge instead of rediscovering it from scratch.
 */
export function recordSolvedIssueMemory(
  memory,
  {
    issueNumber = 0,
    title = "",
    summary = "",
    rootCause = "",
    changedFiles = [],
    addons = [],
    symbols = [],
    kind = "solved_fix",
  } = {},
  now = new Date()
) {
  if (!memory) return null;
  memory.lessons = Array.isArray(memory.lessons) ? memory.lessons : [];
  memory.stats = memory.stats || {
    totalTokensSavedEstimate: 0,
    fileLocateCallsSkipped: 0,
    unchangedFilesSkipped: 0,
    lessonsRecorded: 0,
  };

  const cleanFiles = [...new Set((changedFiles || []).map(normalizeRelPath))]
    .filter((f) => f && !f.endsWith(".toc") && !f.endsWith("Constants.lua"))
    .slice(0, 6);
  const derivedAddons = [
    ...new Set([
      ...(addons || []),
      ...cleanFiles.map(inferAddonFromPath).filter(Boolean),
    ]),
  ];

  const id = issueNumber ? `issue-${issueNumber}` : `lesson-${sha256Hex(`${title}:${cleanFiles.join(",")}`).slice(0, 10)}`;
  const entry = {
    id,
    kind,
    addons: derivedAddons,
    files: cleanFiles,
    symbols: [...new Set((symbols || []).map(String))].slice(0, 10),
    summary: String(summary || title || "").trim().slice(0, 220),
    rootCause: String(rootCause || "").trim().slice(0, 220),
    solutionPattern: String(summary || "").trim().slice(0, 220),
    issueNumber: Number(issueNumber) || 0,
    updatedAt: now.toISOString(),
  };

  if (!entry.summary) return null;

  const idx = memory.lessons.findIndex((l) => l.id === id);
  if (idx >= 0) {
    memory.lessons[idx] = entry;
  } else {
    memory.lessons.push(entry);
    memory.stats.lessonsRecorded = (memory.stats.lessonsRecorded || 0) + 1;
  }

  // Keep all invariants + most recent dynamic lessons bounded to MAX_MEMORY_LESSONS
  if (memory.lessons.length > MAX_MEMORY_LESSONS) {
    const invariants = memory.lessons.filter((l) => l.kind === "invariant");
    const dynamic = memory.lessons
      .filter((l) => l.kind !== "invariant")
      .slice(-(MAX_MEMORY_LESSONS - invariants.length));
    memory.lessons = [...invariants, ...dynamic];
  }

  memory.updatedAt = now.toISOString();
  return entry;
}

/**
 * Retrieves ONLY the top relevant past lessons/invariants for the current issue so
 * prompt overhead stays tiny (~1-2 KB) while preventing repeated mistakes.
 */
export function retrieveRelevantMemory(
  memory,
  { addons = [], files = [], queryText = "", maxLessons = 6, maxChars = 2200 } = {}
) {
  const lessons = Array.isArray(memory?.lessons) ? memory.lessons : [];
  if (!lessons.length) return { lessons: [], markdown: "" };

  const addonSet = new Set((addons || []).filter(Boolean));
  const fileSet = new Set((files || []).map(normalizeRelPath));
  const signals = extractQuerySignals(queryText);

  const scored = [];
  for (const lesson of lessons) {
    let score = lesson.kind === "invariant" ? 5 : 1;

    for (const f of lesson.files || []) {
      if (fileSet.has(normalizeRelPath(f))) score += 50;
    }
    for (const a of lesson.addons || []) {
      if (addonSet.has(a)) score += 20;
    }
    for (const s of lesson.symbols || []) {
      if (signals.identifiers.has(String(s).toLowerCase()) || signals.keywords.has(String(s).toLowerCase())) {
        score += 25;
      }
    }
    const textLower = `${lesson.summary || ""} ${lesson.rootCause || ""}`.toLowerCase();
    for (const kw of signals.keywords) {
      if (textLower.includes(kw)) score += 4;
    }

    if (score >= 10) {
      scored.push({ lesson, score });
    }
  }

  scored.sort((a, b) => b.score - a.score || String(b.lesson.updatedAt || "").localeCompare(String(a.lesson.updatedAt || "")));
  const picked = scored.slice(0, maxLessons).map((s) => s.lesson);
  if (!picked.length) return { lessons: [], markdown: "" };

  const lines = ["PERSISTENT REPOSITORY MEMORY (relevant past fixes & invariants — avoid repeating past mistakes):"];
  let used = lines[0].length;
  for (const l of picked) {
    const tag = l.kind === "invariant" ? "[INVARIANT]" : l.issueNumber ? `[Issue #${l.issueNumber}]` : "[MEMORY]";
    const filesNote = l.files?.length ? ` (${l.files.slice(0, 2).join(", ")})` : "";
    const line = `- ${tag}${filesNote}: ${l.summary}${l.solutionPattern && l.solutionPattern !== l.summary ? ` -> ${l.solutionPattern}` : ""}`;
    if (used + line.length + 1 > maxChars) break;
    lines.push(line);
    used += line.length + 1;
  }

  return {
    lessons: picked,
    markdown: lines.join("\n"),
  };
}

const MAX_REPORTED_FINDINGS = 400;

/**
 * Records a reported auto-audit finding (with target file SHA-256 hash & key symbols)
 * in `memory.reportedFindings` so future scans never re-file duplicate issues across
 * focus categories or after an issue is closed on unchanged code.
 */
export function recordReportedAuditFinding(
  memory,
  {
    fp = "",
    file = "",
    hash = "",
    title = "",
    addon = "",
    type = "bug",
    symbols = [],
    evidenceLines = [],
    issueNumber = 0,
  } = {},
  now = new Date()
) {
  if (!memory || !file || !title) return null;
  memory.reportedFindings = Array.isArray(memory.reportedFindings) ? memory.reportedFindings : [];
  const normFile = normalizeRelPath(file);
  const ts = now.toISOString();
  const entry = {
    fp: String(fp || "").toLowerCase(),
    file: normFile,
    hash: String(hash || ""),
    title: String(title || "").trim().slice(0, 160),
    addon: String(addon || ""),
    type: String(type || "bug"),
    symbols: [...new Set((symbols || []).map((s) => String(s || "").toLowerCase()).filter(Boolean))].slice(0, 16),
    evidenceLines: [...new Set((evidenceLines || []).map((l) => String(l || "").trim()).filter(Boolean))].slice(0, 8),
    issueNumber: Number(issueNumber) || 0,
    createdAt: ts,
  };

  const existingIdx = memory.reportedFindings.findIndex(
    (r) =>
      (entry.fp && r.fp === entry.fp) ||
      (entry.issueNumber > 0 && r.issueNumber === entry.issueNumber)
  );
  if (existingIdx >= 0) {
    memory.reportedFindings[existingIdx] = entry;
  } else {
    memory.reportedFindings.push(entry);
  }
  if (memory.reportedFindings.length > MAX_REPORTED_FINDINGS) {
    memory.reportedFindings = memory.reportedFindings.slice(-MAX_REPORTED_FINDINGS);
  }
  memory.updatedAt = ts;
  return entry;
}

/**
 * Records SHA-256 hashes of audited files so `continuous-audit.mjs` skips unchanged files
 * for `freshnessDays` instead of re-spending free tokens auditing identical code.
 * When `focusKey` is supplied (e.g. "PluribusRaid:bugs"), freshness is tracked per focus
 * so a `bugs` pass does not suppress `performance` or `enhancements` passes on the same file.
 */
export function markFilesAudited(memory, auditedEntries = [], now = new Date(), { focusKey = "" } = {}) {
  if (!memory) return;
  memory.auditedFiles = memory.auditedFiles || {};
  const ts = now.toISOString();
  const suffix = focusKey ? `::${String(focusKey).trim().toLowerCase()}` : "";
  for (const item of auditedEntries) {
    if (!item || !item.path || !item.hash) continue;
    const key = `${normalizeRelPath(item.path)}${suffix}`;
    memory.auditedFiles[key] = {
      hash: item.hash,
      lastAuditedAt: ts,
      status: item.status || "clean",
    };
  }
  memory.updatedAt = ts;
}

/**
 * Filters a candidate list of files for `continuous-audit.mjs`, skipping files whose current
 * SHA-256 hash matches a recent clean audit in `memory.auditedFiles` (scoped by `focusKey` if given).
 */
export function filterUnauditedOrChangedFiles(
  files = [],
  { index = null, memory = null, now = new Date(), freshnessDays = DEFAULT_AUDIT_FRESHNESS_DAYS, focusKey = "" } = {}
) {
  const auditedMap = memory?.auditedFiles || {};
  const indexFiles = index?.files || {};
  const freshnessMs = Math.max(1, freshnessDays) * 24 * 60 * 60 * 1000;
  const nowMs = now.getTime();
  const suffix = focusKey ? `::${String(focusKey).trim().toLowerCase()}` : "";

  const due = [];
  const skipped = [];

  for (const f of files) {
    const rel = normalizeRelPath(f.path);
    const currentHash = f.hash || indexFiles[rel]?.hash || "";
    const prev = auditedMap[`${rel}${suffix}`];
    if (prev && currentHash && prev.hash === currentHash) {
      const prevMs = Date.parse(prev.lastAuditedAt || "");
      if (Number.isFinite(prevMs) && nowMs - prevMs < freshnessMs) {
        skipped.push(f);
        continue;
      }
    }
    const changed = Boolean(prev && prev.hash && currentHash && prev.hash !== currentHash);
    due.push({ ...f, hash: currentHash, changed });
  }

  return { due, skipped };
}

export function recordMemorySavings(memory, { tokensSaved = 0, skippedFileLocate = false, unchangedFilesSkipped = 0 } = {}) {
  if (!memory) return;
  memory.stats = memory.stats || {
    totalTokensSavedEstimate: 0,
    fileLocateCallsSkipped: 0,
    unchangedFilesSkipped: 0,
    lessonsRecorded: 0,
  };
  if (tokensSaved > 0) memory.stats.totalTokensSavedEstimate += Math.round(tokensSaved);
  if (skippedFileLocate) memory.stats.fileLocateCallsSkipped += 1;
  if (unchangedFilesSkipped > 0) memory.stats.unchangedFilesSkipped += unchangedFilesSkipped;
}

export function formatMemoryIndexMarkdown(index, memory, runSavings = {}) {
  const totalIndexed = Object.keys(index?.files || {}).length;
  const totalSymbols = Object.values(index?.files || {}).reduce((acc, f) => acc + (f.symbols?.length || 0), 0);
  const lessonsCount = memory?.lessons?.length || 0;
  const stats = memory?.stats || {};
  const lines = [
    "#### Code Index & Persistent Memory (Zero-Token Optimization)",
    `- **Indexed codebase:** ${totalIndexed} files · ${totalSymbols} symbols · ${lessonsCount} remembered lessons/invariants`,
    `- **Cumulative savings:** ~${(stats.totalTokensSavedEstimate || 0).toLocaleString("en-US")} est. input tokens saved · ${stats.fileLocateCallsSkipped || 0} \`file_locate\` call(s) skipped · ${stats.unchangedFilesSkipped || 0} unchanged audit file(s) skipped`,
  ];
  if (runSavings.tokensSaved || runSavings.skippedFileLocate || runSavings.unchangedFilesSkipped) {
    lines.push(
      `- **This run:** ~${(runSavings.tokensSaved || 0).toLocaleString("en-US")} est. tokens saved${runSavings.skippedFileLocate ? " · skipped `file_locate` via symbol index" : ""}${runSavings.unchangedFilesSkipped ? ` · skipped ${runSavings.unchangedFilesSkipped} unchanged file(s)` : ""}`
    );
  }
  return lines.join("\n");
}
