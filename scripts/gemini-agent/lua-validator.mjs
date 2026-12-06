import fs from "node:fs";
import path from "node:path";

export const ADDON_DIRS = [
  "PluribusCore",
  "PluribusDB",
  "PluribusEconomy",
  "PluribusGear",
  "PluribusGuild",
  "PluribusHealer",
  "PluribusInventory",
  "PluribusLoot",
  "PluribusNavigation",
  "PluribusRaid",
  "PluribusTooltips",
];

const EDITABLE_ADDON_DIRS = ADDON_DIRS.filter((d) => d !== "PluribusDB");
const ALLOWED_ROOT_PREFIXES = [...EDITABLE_ADDON_DIRS.map((d) => `${d}/`), "tools/"];

// Generated data files built locally from WoW game files on the maintainer's PC
const PROTECTED_GENERATED_PATHS = new Set([
  "PluribusNavigation/Data/ExtractedNavMesh.lua",
]);

/**
 * Scope filter: ONLY allow auditing/indexing inside non-DB Pluribus* addon directories or tools/.
 * Strictly protects PluribusDB/ (generated locally on PC), ExtractedNavMesh.lua, path traversal, workflows, agent scripts, and secrets.
 */
export function isAllowedEditPath(relPath) {
  if (!relPath || typeof relPath !== "string") return false;
  const normalized = relPath.replace(/\\/g, "/").replace(/^\/+/, "");
  if (normalized.includes("..") || normalized.includes("\0")) return false;
  if (normalized.startsWith(".github/") || normalized.startsWith("scripts/")) return false;
  if (normalized.startsWith("PluribusDB/") || normalized === "PluribusDB") return false;
  if (PROTECTED_GENERATED_PATHS.has(normalized)) return false;
  if (normalized.endsWith(".env") || normalized.includes("/.env")) return false;
  return ALLOWED_ROOT_PREFIXES.some((prefix) => normalized.startsWith(prefix));
}

/**
 * Strip Lua comments and string literals (including long brackets [=[ ... ]=])
 * while preserving line count and reporting unclosed strings/comments.
 */
export function stripLuaCommentsAndStrings(src) {
  let i = 0;
  const n = src.length;
  let out = "";
  let line = 1;

  function matchLongBracket(idx) {
    if (src[idx] !== "[") return -1;
    let j = idx + 1;
    while (j < n && src[j] === "=") j++;
    if (j < n && src[j] === "[") return j - idx - 1; // equals count
    return -1;
  }

  while (i < n) {
    const ch = src[i];

    // Comments: -- or --[=[ ... ]=]
    if (ch === "-" && i + 1 < n && src[i + 1] === "-") {
      const eq = matchLongBracket(i + 2);
      if (eq >= 0) {
        const closeSeq = "]" + "=".repeat(eq) + "]";
        const startLine = line;
        i += 2 + eq + 2;
        const closeIdx = src.indexOf(closeSeq, i);
        if (closeIdx === -1) {
          return { code: out, error: `Unclosed long comment starting on line ${startLine}` };
        }
        const chunk = src.slice(i, closeIdx + closeSeq.length);
        line += (chunk.match(/\n/g) || []).length;
        out += chunk.replace(/[^\n]/g, " ");
        i = closeIdx + closeSeq.length;
      } else {
        const nl = src.indexOf("\n", i);
        if (nl === -1) {
          out += " ";
          i = n;
        } else {
          out += " \n";
          line += 1;
          i = nl + 1;
        }
      }
      continue;
    }

    // Quoted strings: "..." or '...'
    if (ch === '"' || ch === "'") {
      const q = ch;
      const startLine = line;
      i += 1;
      let closed = false;
      while (i < n) {
        if (src[i] === "\\") {
          if (src[i + 1] === "\n") line += 1;
          i += 2;
          continue;
        }
        if (src[i] === "\n") {
          return { code: out, error: `Unclosed string literal on line ${startLine}` };
        }
        if (src[i] === q) {
          i += 1;
          closed = true;
          break;
        }
        i += 1;
      }
      if (!closed) {
        return { code: out, error: `Unclosed string literal starting on line ${startLine}` };
      }
      out += '""';
      continue;
    }

    // Long string literal: [=[ ... ]=]
    if (ch === "[") {
      const eq = matchLongBracket(i);
      if (eq >= 0) {
        const closeSeq = "]" + "=".repeat(eq) + "]";
        const startLine = line;
        i += eq + 2;
        const closeIdx = src.indexOf(closeSeq, i);
        if (closeIdx === -1) {
          return { code: out, error: `Unclosed long string starting on line ${startLine}` };
        }
        const chunk = src.slice(i, closeIdx + closeSeq.length);
        const newlines = (chunk.match(/\n/g) || []).length;
        line += newlines;
        out += '""' + "\n".repeat(newlines);
        i = closeIdx + closeSeq.length;
        continue;
      }
    }

    if (ch === "\n") line += 1;
    out += ch;
    i += 1;
  }

  return { code: out, error: null };
}

/**
 * Validate Lua 5.1 syntax balance and Warcraft Forever 1.60.1 safety rules.
 */
export function validateLuaSource(src, relPath = "unknown.lua") {
  const errors = [];
  if (typeof src !== "string" || src.trim().length === 0) {
    return { ok: false, errors: [`${relPath}: file is empty`] };
  }

  const stripped = stripLuaCommentsAndStrings(src);
  if (stripped.error) {
    return { ok: false, errors: [`${relPath}: ${stripped.error}`] };
  }

  const code = stripped.code;

  // 1. Delimiter balance: (), {}, []
  const pairs = [
    ["(", ")"],
    ["{", "}"],
    ["[", "]"],
  ];
  for (const [op, cl] of pairs) {
    let depth = 0;
    let line = 1;
    for (let i = 0; i < code.length; i++) {
      if (code[i] === "\n") line += 1;
      if (code[i] === op) depth += 1;
      else if (code[i] === cl) {
        depth -= 1;
        if (depth < 0) {
          errors.push(`${relPath}:${line}: unexpected closing '${cl}'`);
          break;
        }
      }
    }
    if (depth > 0) {
      errors.push(`${relPath}: ${depth} unclosed '${op}'`);
    }
  }

  // 2. Lua block keyword balance (ignoring table fields like foo.end or foo:function)
  const kwRegex = /(?<![.:A-Za-z0-9_])\b(function|if|elseif|for|while|do|repeat|until|end)\b/g;
  const stack = [];
  let pendingLoopDo = 0;
  let match;
  while ((match = kwRegex.exec(code)) !== null) {
    const kw = match[1];
    // Skip table key definitions like `end = 1` or `function = 1`
    const after = code.slice(match.index + kw.length, match.index + kw.length + 12);
    if (/^\s*=(?!=)/.test(after)) continue;

    if (kw === "for" || kw === "while") {
      stack.push(kw);
      pendingLoopDo += 1;
    } else if (kw === "do") {
      if (pendingLoopDo > 0) {
        pendingLoopDo -= 1;
      } else {
        stack.push("do");
      }
    } else if (kw === "function" || kw === "if" || kw === "repeat") {
      stack.push(kw);
    } else if (kw === "elseif") {
      if (!stack.length || stack[stack.length - 1] !== "if") {
        errors.push(`${relPath}: unexpected 'elseif' outside 'if' block`);
      }
    } else if (kw === "until") {
      if (!stack.length || stack[stack.length - 1] !== "repeat") {
        errors.push(`${relPath}: unexpected 'until' without matching 'repeat'`);
      } else {
        stack.pop();
      }
    } else if (kw === "end") {
      if (!stack.length || stack[stack.length - 1] === "repeat") {
        errors.push(`${relPath}: unexpected 'end' without matching block opener`);
      } else {
        stack.pop();
      }
    }
  }
  if (stack.length > 0) {
    errors.push(`${relPath}: unclosed Lua block(s): ${stack.join(", ")}`);
  }

  // 3. Warcraft Forever 1.60.1 / Lua 5.1 regression guards
  if (relPath.endsWith("HiveNavigation.lua")) {
    if (/ScrollContainer\.Child.*HookScript|HookScript.*ScrollContainer\.Child/.test(code)) {
      errors.push(`${relPath}: forbidden HookScript on ScrollContainer.Child (breaks WorldMap zone clicking)`);
    }
  }

  // Lua 5.1 does not support Lua 5.2+ goto labels or // integer division
  if (/(^|[^:])\/\/[^=]/.test(code)) {
    errors.push(`${relPath}: '//' operator is invalid in Lua 5.1 (use math.floor(a / b) or '--' for comments)`);
  }

  return { ok: errors.length === 0, errors };
}

/**
 * Validate all 11 Pluribus* addon TOC manifests (Interface 16001, all referenced files exist).
 */
export function validateAllAddonTocs(repoRoot) {
  const errors = [];
  for (const addon of ADDON_DIRS) {
    const addonDir = path.join(repoRoot, addon);
    const tocPath = path.join(addonDir, `${addon}.toc`);
    if (!fs.existsSync(tocPath)) {
      errors.push(`Missing TOC file: ${addon}/${addon}.toc`);
      continue;
    }
    const lines = fs.readFileSync(tocPath, "utf8").split(/\r?\n/);
    let hasInterface = false;
    let hasVersion = false;
    let hasDefaultEnabled = false;
    let hasLoadOnDemandZero = false;

    for (const rawLine of lines) {
      const line = rawLine.trim();
      if (!line) continue;
      if (line.startsWith("##")) {
        if (/^##\s*Interface:\s*16001\b/.test(line)) hasInterface = true;
        if (/^##\s*Version:\s*\d+\.\d+\.\d+(?:-(?:alpha|beta)\.\d+)?\s*$/.test(line)) hasVersion = true;
        if (/^##\s*DefaultState:\s*enabled\s*$/i.test(line)) hasDefaultEnabled = true;
        if (/^##\s*LoadOnDemand:\s*0\s*$/.test(line)) hasLoadOnDemandZero = true;
        continue;
      }
      if (line.startsWith("#")) continue;
      const fileRel = line.replace(/\\/g, "/");
      const full = path.join(addonDir, fileRel);
      if (!fs.existsSync(full)) {
        errors.push(`${addon}/${addon}.toc references missing file: ${fileRel}`);
      }
    }
    if (!hasInterface) {
      errors.push(`${addon}/${addon}.toc missing '## Interface: 16001'`);
    }
    if (!hasVersion) {
      errors.push(`${addon}/${addon}.toc missing SemVer '## Version: X.Y.Z[-alpha.N|-beta.N]'`);
    }
    if (!hasDefaultEnabled) {
      errors.push(`${addon}/${addon}.toc missing '## DefaultState: enabled'`);
    }
    if (!hasLoadOnDemandZero) {
      errors.push(`${addon}/${addon}.toc missing '## LoadOnDemand: 0'`);
    }
  }
  return { ok: errors.length === 0, errors };
}

/**
 * Validate a list of modified relative file paths plus all addon TOC files.
 */
export function validateWorkspaceFiles(repoRoot, relPaths = []) {
  const errors = [];
  for (const rel of relPaths) {
    const full = path.join(repoRoot, rel);
    if (!fs.existsSync(full)) continue;
    if (rel.endsWith(".lua")) {
      const src = fs.readFileSync(full, "utf8");
      const res = validateLuaSource(src, rel);
      if (!res.ok) errors.push(...res.errors);
    }
  }
  const tocRes = validateAllAddonTocs(repoRoot);
  if (!tocRes.ok) errors.push(...tocRes.errors);
  return { ok: errors.length === 0, errors };
}
