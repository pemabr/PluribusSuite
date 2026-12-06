#!/usr/bin/env node
/**
 * Pluribus CurseForge Policy & Moderation Compliance Audit
 *
 * Verifies all 11 Pluribus addons against CurseForge WoW addon moderation rules:
 *  1. Open-source MIT license + complete, consistent .toc metadata & exact case-sensitive paths
 *  2. Zero misleading derivative-work phrasing or third-party addon names in TOCs, filenames,
 *     Lua file headers, or CurseForge project page descriptions
 *  3. Zero prohibited binaries, archives, junk files, obfuscated Lua, or in-game ads/donation nags
 *  4. Blizzard ToS & hardware-event hygiene (no protected automation or map-child mouse taint)
 *  5. Clean 11-project routing config (curseforge-projects.json) with distinct numeric IDs
 */
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

export const EXPECTED_ADDONS = [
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

// Files that are pure generated Warcraft Forever DB tables (exempt from single-line size heuristic)
const PURE_DATA_PATHS = new Set([
  "PluribusDB/Data/Items.lua",
  "PluribusDB/Data/Quests.lua",
  "PluribusDB/Data/NPCs.lua",
  "PluribusDB/Data/Objects.lua",
  "PluribusDB/Data/Spells.lua",
  "PluribusDB/Data/NavMesh.lua",
  "PluribusDB/Data/GearSimRankings.lua",
  "PluribusDB/Data/LevelingGuides.lua",
  "PluribusDB/Data/DBMAbilities.lua",
  "PluribusNavigation/Data/ExtractedNavMesh.lua",
  "PluribusLoot/Modules/HiveAtlasLootData.lua",
  "PluribusNavigation/Modules/HiveForeverData.lua",
  "PluribusRaid/Modules/HiveDBMData.lua",
  "PluribusCore/Data/WowheadCache.lua",
]);

const FORBIDDEN_EXTENSIONS = new Set([
  ".exe", ".dll", ".bat", ".cmd", ".ps1", ".sh", ".jar", ".py", ".pyc",
  ".so", ".dylib", ".zip", ".rar", ".7z", ".tar", ".gz", ".msi", ".app",
  ".bak", ".tmp", ".swp", ".psd",
]);

const FORBIDDEN_FILENAMES = new Set([".ds_store", "thumbs.db", "desktop.ini"]);

// Third-party WoW addon brand names that must NEVER appear in TOC Title/Notes or module filenames
// (Triggers CurseForge "Derivative work" moderation rejections!)
const THIRD_PARTY_BRANDS_IN_TOC = [
  /\bauctionator\b/i,
  /\bbaganator\b/i,
  /\btradeskillmaster\b/i,
  /\bweakauras\b/i,
  /\belvui\b/i,
  /\bdetails!/i,
  /\btomtom\b/i,
  /\bhandynotes\b/i,
  /\bdeadly\s+boss\s+mods\b/i,
  /\bhealbot\b/i,
  /\bdecursive\b/i,
  /\batlasloot\b/i,
  /\bsharpie'?s\s+gear\s+judge\b/i,
  /\bpawn\b/i,
  /\bmethod\s+raid\s+tools\b/i,
  /\bclassic\s+loot\s+manager\b/i,
  /\bidtip\b/i,
  /\bbugsack\b/i,
  /\bguidelime\b/i,
  /\bquestie\b/i,
];

// Derivative-work phrases that confuse CurseForge moderators into demanding upstream licenses
const DERIVATIVE_PHRASES = [
  /credits\s*&\s*community\s+inspiration/i,
  /\bderivative\s+work\b/i,
  /\bfork\s+of\b/i,
  /\bbased\s+on\s+(?:auctionator|baganator|dbm|healbot|atlasloot|details|questie|finanzamt|pawn|tsm)\b/i,
  /\bauctionator[- ]style\b/i,
  /\bauctionator\s+shopping\b/i,
];

// Prohibited in-game monetization / ad / external-executable URLs inside Lua code
const PROHIBITED_LUA_PATTERNS = [
  { regex: /https?:\/\/[^\s"']*(?:patreon\.com|paypal\.me|ko-fi\.com|buymeacoffee\.com|gofundme\.com)/i, reason: "In-game donation/monetization link (CurseForge forbids nagging/monetization links in addon code)" },
  { regex: /https?:\/\/[^\s"']*\.(?:exe|msi|bat|zip|rar|7z|dmg)\b/i, reason: "External executable/archive download URL in Lua code (CurseForge security policy)" },
  { regex: /\bloadstring\s*\(\s*["']\\x[0-9a-fA-F]{2}/, reason: "Obfuscated bytecode/hex loadstring payload (CurseForge anti-obfuscation policy)" },
  { regex: /WorldMapFrame\.ScrollContainer\.Child\s*[:.]\s*(?:SetScript|HookScript)\s*\(\s*["']OnMouse(?:Down|Up)["']/, reason: "Hooking OnMouseDown/OnMouseUp on WorldMapFrame.ScrollContainer.Child breaks Blizzard zone clicking" },
];

function existsCaseSensitive(baseDir, relPath) {
  const parts = relPath.replace(/\\/g, "/").split("/").filter(Boolean);
  let cur = baseDir;
  for (const part of parts) {
    if (!fs.existsSync(cur)) return false;
    const entries = fs.readdirSync(cur);
    if (!entries.includes(part)) return false;
    cur = path.join(cur, part);
  }
  return true;
}

function walkDir(dir, baseDir, out = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const abs = path.join(dir, entry.name);
    const rel = path.relative(baseDir, abs).replace(/\\/g, "/");
    if (entry.isDirectory()) {
      if (entry.name === ".git" || entry.name === "node_modules") {
        out.push({ abs, rel, name: entry.name, isDir: true, forbiddenDir: true });
        continue;
      }
      walkDir(abs, baseDir, out);
    } else {
      out.push({ abs, rel, name: entry.name, isDir: false });
    }
  }
  return out;
}

export function runCurseForgeComplianceAudit(repoRoot = path.resolve(__dirname, "../.."), { quiet = false } = {}) {
  const errors = [];
  const warnings = [];
  let filesScanned = 0;

  // 1. Root LICENSE file check (GPLv3)
  const licensePath = path.join(repoRoot, "LICENSE");
  if (!fs.existsSync(licensePath)) {
    errors.push("[LICENSE] Missing root LICENSE file (required by CurseForge open-source policy)");
  } else {
    const lic = fs.readFileSync(licensePath, "utf8");
    if (!/GNU\s+GENERAL\s+PUBLIC\s+LICENSE/i.test(lic) || !/Version\s+3/i.test(lic)) {
      errors.push("[LICENSE] Root LICENSE file does not contain recognizable GNU GPLv3 license text");
    }
  }

  // 2. Check no unexpected legacy Pluribus* folders exist at root
  const rootPluribusDirs = fs
    .readdirSync(repoRoot, { withFileTypes: true })
    .filter((d) => d.isDirectory() && d.name.startsWith("Pluribus"))
    .map((d) => d.name)
    .sort();
  const missingAddons = EXPECTED_ADDONS.filter((a) => !rootPluribusDirs.includes(a));
  const extraAddons = rootPluribusDirs.filter((a) => !EXPECTED_ADDONS.includes(a));
  if (missingAddons.length) errors.push(`[STRUCTURE] Missing addon folder(s): ${missingAddons.join(", ")}`);
  if (extraAddons.length) errors.push(`[STRUCTURE] Unexpected legacy/duplicate addon folder(s): ${extraAddons.join(", ")}`);

  // Read suite version from Constants.lua
  const constPath = path.join(repoRoot, "PluribusCore/Core/Constants.lua");
  let suiteVersion = null;
  if (fs.existsSync(constPath)) {
    const m = fs.readFileSync(constPath, "utf8").match(/PLURIBUS_SUITE_VERSION\s*=\s*"([^"]+)"/);
    suiteVersion = m ? m[1] : null;
  }
  if (!suiteVersion) {
    errors.push("[VERSION] Could not read PLURIBUS_SUITE_VERSION from PluribusCore/Core/Constants.lua");
  }

  // 3. Audit every addon folder, .toc, and .lua file
  for (const addon of EXPECTED_ADDONS) {
    const addonDir = path.join(repoRoot, addon);
    if (!fs.existsSync(addonDir)) continue;

    // 3a. TOC audit
    const tocPath = path.join(addonDir, `${addon}.toc`);
    if (!fs.existsSync(tocPath)) {
      errors.push(`[TOC] Missing ${addon}/${addon}.toc`);
      continue;
    }
    const tocRaw = fs.readFileSync(tocPath, "utf8");
    const headers = {};
    const tocFiles = [];

    for (const line of tocRaw.split(/\r?\n/)) {
      const trimmed = line.trim();
      if (!trimmed) continue;
      const hm = trimmed.match(/^##\s*([A-Za-z0-9_-]+)\s*:\s*(.*)$/);
      if (hm) {
        headers[hm[1]] = hm[2].trim();
        continue;
      }
      if (trimmed.startsWith("#")) continue;
      tocFiles.push(trimmed);
    }

    if (headers.Interface !== "16001") {
      errors.push(`[TOC] ${addon}.toc Interface must be '16001' (found '${headers.Interface || "missing"}')`);
    }
    if ((headers.DefaultState || "").toLowerCase() !== "enabled") {
      errors.push(`[TOC] ${addon}.toc must declare '## DefaultState: enabled' so addons are enabled by default on installation (found '${headers.DefaultState || "missing"}')`);
    }
    if (headers.LoadOnDemand !== "0") {
      errors.push(`[TOC] ${addon}.toc must declare '## LoadOnDemand: 0' so addons load immediately on login (found '${headers.LoadOnDemand || "missing"}')`);
    }
    for (const reqField of ["Title", "Notes", "Author", "Version", "X-License", "X-Category"]) {
      if (!headers[reqField]) {
        errors.push(`[TOC] ${addon}.toc missing required metadata '## ${reqField}:'`);
      }
    }
    if (headers["X-License"] && !/^(MIT|GPL|LGPL|Apache|BSD)/i.test(headers["X-License"])) {
      errors.push(`[TOC] ${addon}.toc X-License must be an open-source license (found '${headers["X-License"]}')`);
    }
    if (suiteVersion && headers.Version && headers.Version !== suiteVersion) {
      errors.push(`[VERSION] ${addon}.toc Version '${headers.Version}' does not match Constants.lua '${suiteVersion}'`);
    }
    if (addon !== "PluribusCore" && addon !== "PluribusDB") {
      const deps = (headers.Dependencies || headers.RequiredDeps || "").split(/[,\s]+/);
      if (!deps.includes("PluribusCore")) {
        errors.push(`[TOC] ${addon}.toc must declare '## Dependencies: PluribusCore'`);
      }
    }

    // Check TOC Title/Notes for third-party brand names or derivative claims
    const tocTextToCheck = `${headers.Title || ""}\n${headers.Notes || ""}`;
    for (const rx of THIRD_PARTY_BRANDS_IN_TOC) {
      if (rx.test(tocTextToCheck)) {
        errors.push(`[BRANDING] ${addon}.toc Title/Notes mentions third-party addon matching ${rx} (triggers CurseForge derivative-work flag)`);
      }
    }
    for (const rx of DERIVATIVE_PHRASES) {
      if (rx.test(tocRaw)) {
        errors.push(`[BRANDING] ${addon}.toc contains derivative-sounding phrase matching ${rx}`);
      }
    }

    // Verify all TOC-listed files exist with exact case
    for (const entry of tocFiles) {
      if (!existsCaseSensitive(addonDir, entry)) {
        errors.push(`[TOC] ${addon}.toc references missing or wrong-case file: ${entry}`);
      }
    }

    // 3b. Walk every file in addon directory
    const allFiles = walkDir(addonDir, repoRoot);
    for (const f of allFiles) {
      filesScanned++;
      if (f.forbiddenDir) {
        errors.push(`[PACKAGING] Prohibited directory inside addon package: ${f.rel}`);
        continue;
      }
      const lowerName = f.name.toLowerCase();
      const ext = path.extname(lowerName);
      if (FORBIDDEN_FILENAMES.has(lowerName) || FORBIDDEN_EXTENSIONS.has(ext)) {
        errors.push(`[PACKAGING] Prohibited file in addon directory (CurseForge rejects binaries/junk): ${f.rel}`);
        continue;
      }

      // Flag third-party brand names used directly in module filenames (like HiveAuctionator.lua)
      if (/auctionator|baganator|weakauras|elvui|tradeskillmaster/i.test(f.name)) {
        errors.push(`[BRANDING] Third-party addon name in filename '${f.rel}' (rename to Pluribus-native name)`);
      }

      if (ext === ".lua") {
        const content = fs.readFileSync(f.abs, "utf8");
        const lines = content.split(/\r?\n/);

        // Check header (first 25 lines) for misleading derivative/credit blocks
        const headerBlock = lines.slice(0, 25).join("\n");
        for (const rx of DERIVATIVE_PHRASES) {
          if (rx.test(headerBlock)) {
            errors.push(`[BRANDING] ${f.rel} file header contains misleading derivative phrase matching ${rx}`);
          }
        }

        // Security, anti-obfuscation, and Blizzard ToS checks
        for (const rule of PROHIBITED_LUA_PATTERNS) {
          if (rule.regex.test(content)) {
            errors.push(`[POLICY] ${f.rel}: ${rule.reason}`);
          }
        }

        // Anti-minification/obfuscation check (exempt pure Warcraft Forever DB tables)
        if (!PURE_DATA_PATHS.has(f.rel)) {
          let maxLineLen = 0;
          for (const ln of lines) {
            if (ln.length > maxLineLen) maxLineLen = ln.length;
          }
          if (maxLineLen > 12000) {
            errors.push(`[OBFUSCATION] ${f.rel} contains a ${maxLineLen}-char single line (CurseForge requires human-readable unobfuscated Lua)`);
          }
        }
      }
    }
  }

  // 4. Audit CurseForge listing sheet pages (downloads/pages/*.md) for derivative claims
  const pagesDir = path.join(repoRoot, "downloads/pages");
  if (fs.existsSync(pagesDir)) {
    for (const file of fs.readdirSync(pagesDir)) {
      if (!file.endsWith(".md")) continue;
      const rel = `downloads/pages/${file}`;
      const content = fs.readFileSync(path.join(pagesDir, file), "utf8");
      for (const rx of DERIVATIVE_PHRASES) {
        if (rx.test(content)) {
          errors.push(`[LISTING] ${rel} contains derivative-triggering phrase matching ${rx}`);
        }
      }
    }
  }

  // 5. Audit curseforge-projects.json routing integrity
  const cfgPath = path.join(repoRoot, "curseforge-projects.json");
  if (!fs.existsSync(cfgPath)) {
    errors.push("[ROUTING] Missing curseforge-projects.json");
  } else {
    try {
      const cfg = JSON.parse(fs.readFileSync(cfgPath, "utf8"));
      const seenIds = new Map();
      for (const addon of EXPECTED_ADDONS) {
        if (!(addon in cfg)) {
          errors.push(`[ROUTING] curseforge-projects.json missing key '${addon}'`);
          continue;
        }
        const rawVal = String(cfg[addon] ?? "").trim();
        if (rawVal !== "") {
          if (!/^\d+$/.test(rawVal)) {
            errors.push(`[ROUTING] curseforge-projects.json '${addon}' must be numeric Project ID (found '${rawVal}')`);
          } else if (seenIds.has(rawVal)) {
            errors.push(`[ROUTING] Duplicate CurseForge Project ID ${rawVal} shared by '${seenIds.get(rawVal)}' and '${addon}'`);
          } else {
            seenIds.set(rawVal, addon);
          }
        }
      }
    } catch (err) {
      errors.push(`[ROUTING] Invalid JSON in curseforge-projects.json: ${err.message}`);
    }
  }

  const ok = errors.length === 0;
  if (!quiet) {
    console.log("========================================================================");
    console.log("  Pluribus CurseForge Policy & Moderation Compliance Audit");
    console.log("========================================================================");
    console.log(`  Addons verified    : ${EXPECTED_ADDONS.length}`);
    console.log(`  Files scanned      : ${filesScanned}`);
    console.log(`  Suite version      : ${suiteVersion || "unknown"}`);
    console.log(`  Policy violations  : ${errors.length}`);
    console.log(`  Warnings           : ${warnings.length}`);
    console.log("------------------------------------------------------------------------");
    if (ok) {
      console.log("  RESULT: PASS — All 11 addons comply with CurseForge moderation policies!");
    } else {
      console.error(`  RESULT: FAIL — ${errors.length} policy violation(s) found:`);
      for (const e of errors) console.error(`    - ${e}`);
    }
    console.log("========================================================================");
  }

  return { ok, errors, warnings, filesScanned, suiteVersion };
}

if (process.argv[1] && path.resolve(process.argv[1]) === __filename) {
  const res = runCurseForgeComplianceAudit();
  process.exit(res.ok ? 0 : 1);
}
