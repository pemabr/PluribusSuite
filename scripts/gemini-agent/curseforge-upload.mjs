import fs from "node:fs";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { pathToFileURL } from "node:url";
import { ADDON_DIRS, validateAllAddonTocs } from "./lua-validator.mjs";
import {
  detectChannelFromTag,
  normalizeChannel,
  readCurrentReleaseChannel,
  readCurrentSuiteVersion,
} from "./version.mjs";
import { getModelCatalog, loadBudgetState, saveBudgetState } from "./budget.mjs";

const REPO_ROOT = path.resolve(process.env.REPO_ROOT || process.cwd());
const DIST_DIR = path.join(REPO_ROOT, "dist-release");
const CF_API_BASE = "https://wow.curseforge.com";

function parseProjectId(val) {
  const s = String(val ?? "").trim();
  return /^\d+$/.test(s) ? s : "";
}

/**
 * Resolve CurseForge Project IDs for each of the 11 Pluribus addons (plus optional PluribusSuite bundle).
 * Priority (highest wins):
 *   1. Env `CURSEFORGE_PROJECTS_JSON` (or legacy `CURSEFORGE_SUBADDON_IDS_JSON` + `CURSEFORGE_PROJECT_ID`)
 *   2. Repo root `curseforge-projects.json`
 *   3. `## X-Curse-Project-ID: <id>` inside each addon's .toc manifest
 */
export function resolveCurseForgeProjectMap(repoRoot, env = process.env) {
  const map = {};

  // Layer 1: Read standard `## X-Curse-Project-ID:` from each addon's .toc
  for (const addon of ADDON_DIRS) {
    const tocPath = path.join(repoRoot, addon, `${addon}.toc`);
    if (!fs.existsSync(tocPath)) continue;
    const raw = fs.readFileSync(tocPath, "utf8");
    const m = raw.match(/^##\s*X-Curse-Project-ID:\s*(\d+)/im);
    if (m) map[addon] = m[1];
  }

  // Layer 2: Repo root curseforge-projects.json
  let uploadStandaloneVariants = String(env.CURSEFORGE_UPLOAD_STANDALONE_FILES || "").toLowerCase() === "true";
  const configPath = path.join(repoRoot, "curseforge-projects.json");
  if (fs.existsSync(configPath)) {
    try {
      const parsed = JSON.parse(fs.readFileSync(configPath, "utf8"));
      if (parsed.uploadStandaloneVariants === true) {
        uploadStandaloneVariants = true;
      }
      for (const [key, val] of Object.entries(parsed)) {
        if (key.startsWith("_") || key === "uploadStandaloneVariants") continue;
        const pid = parseProjectId(val);
        if (pid) map[key] = pid;
      }
    } catch (err) {
      console.warn(`[CurseForge] Failed to parse curseforge-projects.json: ${err.message}`);
    }
  }

  // Layer 3: GitHub Variables / Env overrides
  const legacySuiteId = parseProjectId(env.CURSEFORGE_PROJECT_ID);
  if (legacySuiteId) map.PluribusSuite = legacySuiteId;

  for (const envKey of ["CURSEFORGE_SUBADDON_IDS_JSON", "CURSEFORGE_PROJECTS_JSON"]) {
    const rawJson = String(env[envKey] || "").trim();
    if (!rawJson) continue;
    try {
      const parsed = JSON.parse(rawJson);
      if (parsed.uploadStandaloneVariants === true) {
        uploadStandaloneVariants = true;
      }
      for (const [key, val] of Object.entries(parsed)) {
        if (key.startsWith("_") || key === "uploadStandaloneVariants") continue;
        const pid = parseProjectId(val);
        if (pid) map[key] = pid;
      }
    } catch (err) {
      console.warn(`[CurseForge] Failed to parse ${envKey}: ${err.message}`);
    }
  }

  if (uploadStandaloneVariants) {
    map._uploadStandaloneVariants = true;
  }

  return map;
}

function listSortedReleaseTags(repoRoot) {
  return execFileSync("git", ["-c", "versionsort.suffix=-", "tag", "--list", "v*", "--sort=-v:refname"], {
    cwd: repoRoot,
    encoding: "utf8",
  })
    .split(/\r?\n/)
    .map((s) => s.trim())
    .filter(Boolean);
}

function resolveDiffTagPair(repoRoot, releaseTag = "") {
  const tags = listSortedReleaseTags(repoRoot);
  if (tags.length < 2) {
    return { currentTag: releaseTag || tags[0] || "", previousTag: "", tags };
  }
  if (releaseTag) {
    const idx = tags.indexOf(releaseTag);
    if (idx >= 0 && idx + 1 < tags.length) {
      return { currentTag: tags[idx], previousTag: tags[idx + 1], tags };
    }
    if (idx === -1) {
      return { currentTag: "HEAD", previousTag: tags[0], tags };
    }
  }
  return { currentTag: tags[0], previousTag: tags[1], tags };
}

/**
 * Determine which Pluribus* addons actually changed since the previous git tag
 * so alpha/beta releases ONLY upload the modified addon(s) to their respective CurseForge projects
 * instead of spamming unchanged projects.
 *
 * On stable `release` builds (or when `uploadAll` is true, or no prior tag exists), returns ALL present addons.
 */
export function detectChangedAddonsSincePreviousTag(
  repoRoot,
  { channel = "beta", uploadAll = false, extraChangedFiles = [], releaseTag = "" } = {}
) {
  const presentAddons = ADDON_DIRS.filter((d) => fs.existsSync(path.join(repoRoot, d)));
  if (uploadAll || channel === "release") {
    return { targetAddons: presentAddons, reason: channel === "release" ? "stable_release_all" : "forced_all" };
  }

  let changedFiles = [...extraChangedFiles];
  let diffRange = "";
  try {
    const { currentTag, previousTag, tags } = resolveDiffTagPair(repoRoot, releaseTag);
    if (previousTag && currentTag) {
      diffRange = `${previousTag}..${currentTag}`;
      const diffOut = execFileSync("git", ["diff", "--name-only", diffRange], {
        cwd: repoRoot,
        encoding: "utf8",
      });
      changedFiles.push(...diffOut.split(/\r?\n/).filter(Boolean));
    } else if (tags.length === 1) {
      const diffOut = execFileSync("git", ["diff-tree", "--no-commit-id", "--name-only", "-r", "HEAD"], {
        cwd: repoRoot,
        encoding: "utf8",
      });
      changedFiles.push(...diffOut.split(/\r?\n/).filter(Boolean));
    } else {
      return { targetAddons: presentAddons, reason: "no_tags_upload_all" };
    }
  } catch {
    return { targetAddons: presentAddons, reason: "git_diff_unavailable_upload_all" };
  }

  const substantiveAddons = new Set();
  for (const rawFile of changedFiles) {
    const f = rawFile.replace(/\\/g, "/");
    const top = f.split("/")[0];
    if (!presentAddons.includes(top)) continue;
    // Ignore pure TOC version-bump noise when computing which addons actually changed
    if (f === `${top}/${top}.toc`) continue;
    // Ignore Constants.lua if only the version/channel bump touched it; include if non-version lines changed
    if (f === "PluribusCore/Core/Constants.lua") {
      try {
        if (diffRange) {
          const patch = execFileSync("git", ["diff", "-U0", diffRange, "--", f], {
            cwd: repoRoot,
            encoding: "utf8",
          });
          const realChanges = patch
            .split(/\r?\n/)
            .filter((l) => (l.startsWith("+") || l.startsWith("-")) && !l.startsWith("+++") && !l.startsWith("---"))
            .filter((l) => !/^[+-]\s*PLURIBUS_(SUITE_VERSION|RELEASE_CHANNEL|IS_RELEASE)\s*=/.test(l));
          if (realChanges.length === 0) continue;
        }
      } catch {
        // Fall through and include PluribusCore conservatively
      }
    }
    substantiveAddons.add(top);
  }

  if (substantiveAddons.size === 0) {
    // Pure promotion commit (e.g. alpha -> beta) -> ship all addons so every project gets the promoted channel!
    return { targetAddons: presentAddons, reason: "channel_promotion_all" };
  }

  return {
    targetAddons: presentAddons.filter((a) => substantiveAddons.has(a)),
    reason: "changed_addons_only",
  };
}

/**
 * Build the exact CurseForge upload plan.
 *
 * Primary (CurseForge Merge-Projects compliant) mode:
 *   When `projectMap.PluribusSuite` is configured (and no separate per-addon project IDs exist),
 *   uploads the complete multi-folder `PluribusSuite-vX.Y.Z.zip` to the single CurseForge project,
 *   plus optional standalone per-module variant ZIPs under that SAME project if
 *   `uploadStandaloneVariants` is enabled.
 *
 * Legacy multi-project mode:
 *   If separate per-addon project IDs are explicitly configured, routes each target addon ZIP
 *   to its matching CurseForge Project ID.
 */
export function buildCurseForgeUploadPlan({ meta, projectMap }) {
  const plan = [];
  const skipped = [];
  const targetAddons = meta.targetAddons || meta.presentAddons || [];
  const channelSuffix = meta.channel === "release" ? "" : ` [${meta.channel.toUpperCase()}]`;
  const hasPerAddonProjects = ADDON_DIRS.some((a) => Boolean(projectMap[a]));
  const uploadStandaloneToSuite = Boolean(projectMap._uploadStandaloneVariants && projectMap.PluribusSuite);

  // 1. Primary merged CurseForge project: complete 11-addon multi-folder suite ZIP
  if (projectMap.PluribusSuite && meta.suiteZip) {
    plan.push({
      addon: "PluribusSuite",
      projectId: projectMap.PluribusSuite,
      zipName: meta.suiteZip,
      displayName: `Pluribus Suite ${meta.tag}${channelSuffix} (Warcraft Forever 1.60.1)`,
      releaseType: meta.channel,
    });
  }

  // 2. Optional standalone variations on the SAME merged project OR legacy separate projects
  if (hasPerAddonProjects || uploadStandaloneToSuite) {
    for (const addon of targetAddons) {
      const zipName = meta.addonZips?.[addon];
      const projectId = projectMap[addon] || (uploadStandaloneToSuite ? projectMap.PluribusSuite : "");
      if (!zipName) continue;
      if (!projectId) {
        skipped.push({ addon, reason: "no_project_id_configured" });
        continue;
      }
      const isDedicatedProject = Boolean(projectMap[addon]);
      plan.push({
        addon,
        projectId,
        zipName,
        displayName: isDedicatedProject
          ? `${addon} ${meta.tag}${channelSuffix} (Warcraft Forever 1.60.1)`
          : `${addon} Standalone ${meta.tag}${channelSuffix} (Warcraft Forever 1.60.1)`,
        releaseType: meta.channel,
      });
    }
  }

  return { plan, skipped };
}

function getRecentGitLog(releaseTag = "") {
  try {
    const { currentTag, previousTag } = resolveDiffTagPair(REPO_ROOT, releaseTag);
    const args =
      previousTag && currentTag
        ? ["log", `${previousTag}..${currentTag}`, "--pretty=format:- %s (%h)"]
        : ["log", "-n", "12", "--pretty=format:- %s (%h)"];
    const out = execFileSync("git", args, { cwd: REPO_ROOT, encoding: "utf8" }).trim();
    return out || "- Automated Pluribus Suite maintenance release.";
  } catch {
    return "- Automated Pluribus Suite maintenance release.";
  }
}

export function buildDeterministicChangelog(versionTag, channel, rawLog) {
  const channelBadge =
    channel === "release"
      ? "Stable Release"
      : `${String(channel || "beta").toUpperCase()} Pre-Release *(in-game version broadcasting disabled)*`;

  const lines = String(rawLog || "")
    .split(/\r?\n/)
    .map((l) => l.replace(/^\s*[-*]\s*/, "").trim())
    .filter(Boolean)
    .filter((l) => !/^chore\(release\):|^merge (pull request|branch)|^bump version/i.test(l));

  const fixes = [];
  const perfAndCompat = [];
  const improvements = [];

  for (const line of lines) {
    if (fixes.length + perfAndCompat.length + improvements.length >= 12) break;
    const cleaned = line.replace(/^[a-z]+(?:\([^)]+\))?:\s*/i, "").trim();
    const bullet = `- ${cleaned.charAt(0).toUpperCase()}${cleaned.slice(1)}`;
    if (/^(fix|bugfix)(\(|:)/i.test(line) || /\b(fix(ed|es)?|crash|nil|taint|lockdown)\b/i.test(line)) {
      fixes.push(bullet);
    } else if (/^(perf|compat)(\(|:)/i.test(line) || /\b(perf|optimiz|fps|memory|1\.60\.1|lua 5\.1|classic|cache|pool)\b/i.test(line)) {
      perfAndCompat.push(bullet);
    } else {
      improvements.push(bullet);
    }
  }

  const sections = [`## Pluribus Suite ${versionTag} — ${channelBadge}`];
  if (fixes.length) sections.push("", "### Fixes", ...fixes);
  if (perfAndCompat.length) sections.push("", "### Performance & Classic 1.60.1 Compatibility", ...perfAndCompat);
  if (improvements.length) sections.push("", "### Improvements", ...improvements);
  if (fixes.length === 0 && perfAndCompat.length === 0 && improvements.length === 0) {
    sections.push("", "- Automated Pluribus Suite maintenance release.");
  }
  return sections.join("\n");
}

async function buildChangelog(versionTag, channel, rawLog) {
  const deterministic = buildDeterministicChangelog(versionTag, channel, rawLog);
  // Zero-AI by default: structured Conventional Commit grouping needs no LLM tokens.
  const { hasConfiguredAiProvider } = await import("./gemini-client.mjs");
  if (String(process.env.USE_AI_CHANGELOG || "false").toLowerCase() !== "true" || !hasConfiguredAiProvider(process.env)) {
    return deterministic;
  }

  const budgetFile = process.env.BUDGET_STATE_FILE || path.resolve(".ai-state/budget.json");
  const channelBadge =
    channel === "release"
      ? "Stable Release"
      : `${channel.toUpperCase()} Pre-Release *(in-game version broadcasting disabled)*`;
  const catalog = getModelCatalog(process.env);
  const budgetState = loadBudgetState(budgetFile, new Date(), catalog);
  try {
    const { createGeminiClient, generateWithBudget } = await import("./gemini-client.mjs");
    const ai = createGeminiClient();
    const res = await generateWithBudget({
      ai,
      budgetState,
      task: "changelog",
      priority: "low",
      complexity: 1,
      systemInstruction:
        "Write crisp, player-friendly Markdown release notes for a WoW Warcraft Forever 1.60.1 addon suite based on git commits. Keep it under 12 bullet points, grouped by Fixes and Improvements. No preamble.",
      contents: `Release version: ${versionTag} (channel: ${channel})\n\nCommits:\n${rawLog}`,
    });
    saveBudgetState(budgetFile, budgetState, new Date());
    if (res.text) return `## Pluribus Suite ${versionTag} — ${channelBadge}\n\n${res.text}`;
  } catch (err) {
    console.warn(`[Changelog] AI summary skipped (${err.message}); using deterministic changelog.`);
  }
  return deterministic;
}

function createZipArchive(cwd, outZipPath, folders) {
  try {
    execFileSync("zip", ["-rq", outZipPath, ...folders, "-x", "*.DS_Store", "*__pycache__*"], {
      cwd,
      stdio: "inherit",
    });
    return;
  } catch (err) {
    if (err.code !== "ENOENT") throw err;
  }

  const pyScript = [
    "import os, sys, zipfile",
    "out_zip = sys.argv[1]",
    "roots = sys.argv[2:]",
    "with zipfile.ZipFile(out_zip, 'w', zipfile.ZIP_DEFLATED) as zf:",
    "    for root in roots:",
    "        for dirpath, dirnames, filenames in os.walk(root):",
    "            dirnames[:] = [d for d in dirnames if d != '__pycache__' and not d.startswith('.')]",
    "            for fn in filenames:",
    "                if fn == '.DS_Store' or fn.endswith('.pyc'): continue",
    "                full = os.path.join(dirpath, fn)",
    "                zf.write(full, os.path.relpath(full, '.').replace(os.sep, '/'))",
  ].join("\n");

  for (const pyBin of ["python3", "python"]) {
    try {
      execFileSync(pyBin, ["-c", pyScript, outZipPath, ...folders], { cwd, stdio: "inherit" });
      return;
    } catch (err) {
      if (err.code !== "ENOENT") throw err;
    }
  }

  // Final fallback for Windows self-hosted runners without zip or python
  const psCmd = `Compress-Archive -Path ${folders.map((f) => `'${f.replace(/'/g, "''")}'`).join(",")} -DestinationPath '${outZipPath.replace(/'/g, "''")}' -Force`;
  execFileSync("powershell", ["-NoProfile", "-Command", psCmd], { cwd, stdio: "inherit" });
}

/**
 * Package clean ZIPs containing ONLY the Pluribus* WoW addon directories (no server, workflows, or tools).
 */
export function packageAddonZips(repoRoot, versionTag, outDir = DIST_DIR) {
  const tocCheck = validateAllAddonTocs(repoRoot);
  if (!tocCheck.ok) {
    throw new Error(`Refusing to package invalid addons:\n- ${tocCheck.errors.join("\n- ")}`);
  }

  fs.rmSync(outDir, { recursive: true, force: true });
  fs.mkdirSync(outDir, { recursive: true });

  const presentAddons = ADDON_DIRS.filter((d) => fs.existsSync(path.join(repoRoot, d)));
  const suiteZip = path.join(outDir, `PluribusSuite-${versionTag}.zip`);

  // Zip all 11 Pluribus* folders cleanly at root for WoW/Interface/AddOns/
  createZipArchive(repoRoot, suiteZip, presentAddons);

  const addonZips = {};
  for (const addon of presentAddons) {
    const zPath = path.join(outDir, `${addon}-${versionTag}.zip`);
    createZipArchive(repoRoot, zPath, [addon]);
    addonZips[addon] = zPath;
  }

  return { suiteZip, addonZips, presentAddons };
}

function parseGameVersionTuple(name) {
  const m = String(name || "").trim().match(/^(\d+)\.(\d+)\.(\d+)/);
  if (!m) return [0, 0, 0];
  return [Number(m[1]), Number(m[2]), Number(m[3])];
}

function compareGameVersionsDesc(a, b) {
  const ta = parseGameVersionTuple(a?.name);
  const tb = parseGameVersionTuple(b?.name);
  for (let i = 0; i < 3; i++) {
    if (ta[i] !== tb[i]) return tb[i] - ta[i];
  }
  return Number(b?.id || 0) - Number(a?.id || 0);
}

function compareClassicGameVersionsDesc(a, b) {
  const ta = parseGameVersionTuple(a?.name);
  const tb = parseGameVersionTuple(b?.name);
  for (let i = 0; i < 3; i++) {
    if (ta[i] !== tb[i]) return tb[i] - ta[i];
  }
  // Prefer official WoW Classic Era (gameVersionTypeID === 67408) on equal semver tuple
  const aEra = Number(a?.gameVersionTypeID) === 67408 ? 1 : 0;
  const bEra = Number(b?.gameVersionTypeID) === 67408 ? 1 : 0;
  if (aEra !== bEra) return bEra - aEra;
  return Number(b?.id || 0) - Number(a?.id || 0);
}

/**
 * Pure selector for CurseForge WoW Classic Era / Warcraft Forever gameVersion IDs.
 * Excludes PTR/XPTR/Beta/Alpha/Test builds and picks the newest live 1.x.y Classic build
 * (e.g. 1.16.1 over 1.15.9, or 1.60.1 if listed), preferring Classic Era (67408) on ties.
 */
export function selectCurseForgeGameVersions(versions = [], env = process.env) {
  const explicit = (env.CURSEFORGE_GAME_VERSION_IDS || "").trim();
  if (explicit) {
    const ids = explicit
      .split(",")
      .map((v) => Number(v.trim()))
      .filter((n) => Number.isFinite(n) && n > 0);
    if (ids.length > 0) return ids;
  }

  const list = Array.isArray(versions) ? versions : [];
  const targetName = (env.CURSEFORGE_GAME_VERSION_NAME || "").trim();
  if (targetName) {
    const exact = list.find((v) => String(v?.name || "").trim() === targetName);
    if (exact && Number.isFinite(Number(exact.id))) return [Number(exact.id)];
  }

  const isLiveBuild = (v) => {
    const label = `${v?.name || ""} ${v?.slug || ""}`;
    return !/\b(ptr|xptr|beta|alpha|test)\b/i.test(label);
  };

  const isClassicMajor = (v) => /^1\.\d+\.\d+/.test(String(v?.name || "").trim());

  // Prefer the newest live 1.x.y WoW Classic build (1.16.1, 1.15.9, 1.60.1, etc.)
  const classicLive = list
    .filter((v) => isLiveBuild(v) && isClassicMajor(v) && Number.isFinite(Number(v?.id)))
    .sort(compareClassicGameVersionsDesc);
  if (classicLive.length > 0) return [Number(classicLive[0].id)];

  // Fallback: any 1.x.y version if only PTR/beta entries exist
  const classicAny = list
    .filter((v) => isClassicMajor(v) && Number.isFinite(Number(v?.id)))
    .sort(compareClassicGameVersionsDesc);
  if (classicAny.length > 0) return [Number(classicAny[0].id)];

  const sorted = [...list].filter((v) => Number.isFinite(Number(v?.id))).sort(compareGameVersionsDesc);
  if (!sorted.length) throw new Error("No CurseForge WoW game versions returned.");
  return [Number(sorted[0].id)];
}

/**
 * Resolve CurseForge WoW gameVersion IDs dynamically if not explicitly provided.
 */
async function resolveCurseForgeGameVersions(apiToken) {
  const explicit = (process.env.CURSEFORGE_GAME_VERSION_IDS || "").trim();
  if (explicit) {
    const ids = selectCurseForgeGameVersions([], process.env);
    if (ids.length > 0) return ids;
  }

  const res = await fetch(`${CF_API_BASE}/api/game/versions`, {
    headers: { "X-Api-Token": apiToken },
  });
  if (!res.ok) {
    throw new Error(`CurseForge /api/game/versions lookup failed (${res.status})`);
  }
  const versions = await res.json();
  const selectedIds = selectCurseForgeGameVersions(versions, process.env);
  const byId = new Map((Array.isArray(versions) ? versions : []).map((v) => [Number(v?.id), v]));
  const labels = selectedIds.map((id) => {
    const v = byId.get(id);
    return v ? `${v.name} (id=${id}, type=${v.gameVersionTypeID})` : `id=${id}`;
  });
  console.log(`[CurseForge] Resolved gameVersions: ${labels.join(", ")}`);
  return selectedIds;
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

async function uploadZipToCurseForge({
  apiToken,
  projectId,
  zipPath,
  displayName,
  changelog,
  gameVersions,
  releaseType = "beta",
  maxAttempts = 3,
}) {
  const metadata = {
    changelog,
    changelogType: "markdown",
    displayName,
    gameVersions,
    releaseType: normalizeChannel(releaseType, "beta"),
  };
  const bytes = fs.readFileSync(zipPath);
  const url = `${CF_API_BASE}/api/projects/${projectId}/upload-file`;

  let lastErr = null;
  for (let attempt = 1; attempt <= maxAttempts; attempt++) {
    try {
      const form = new FormData();
      form.append("metadata", JSON.stringify(metadata));
      form.append("file", new Blob([bytes], { type: "application/zip" }), path.basename(zipPath));

      const res = await fetch(url, {
        method: "POST",
        headers: { "X-Api-Token": apiToken },
        body: form,
      });

      const text = await res.text();
      if (res.ok) {
        return text ? JSON.parse(text) : { ok: true };
      }

      const retryable = res.status === 429 || res.status >= 500;
      lastErr = new Error(
        `CurseForge upload to project ${projectId} failed (HTTP ${res.status}): ${text.slice(0, 400)}`
      );
      if (!retryable || attempt >= maxAttempts) {
        throw lastErr;
      }
      const delayMs = attempt * 2000;
      console.warn(
        `[CurseForge] Transient HTTP ${res.status} for project ${projectId} (attempt ${attempt}/${maxAttempts}), retrying in ${delayMs}ms...`
      );
      await sleep(delayMs);
    } catch (err) {
      lastErr = err;
      const isNetworkErr = !String(err?.message || "").includes("HTTP 4");
      if (!isNetworkErr || attempt >= maxAttempts) {
        throw lastErr;
      }
      const delayMs = attempt * 2000;
      console.warn(
        `[CurseForge] Network error for project ${projectId} (attempt ${attempt}/${maxAttempts}): ${err.message}; retrying in ${delayMs}ms...`
      );
      await sleep(delayMs);
    }
  }
  throw lastErr;
}

function setOutput(key, value) {
  if (process.env.GITHUB_OUTPUT) {
    fs.appendFileSync(process.env.GITHUB_OUTPUT, `${key}=${String(value).replace(/\r?\n/g, " ")}\n`, "utf8");
  }
}

function appendSummary(md) {
  if (process.env.GITHUB_STEP_SUMMARY) {
    fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY, md + "\n\n", "utf8");
  }
}

async function runPackageStep() {
  const version = readCurrentSuiteVersion(REPO_ROOT);
  const versionTag = (process.env.RELEASE_TAG || "").trim() || `v${version}`;
  const detectedChannel = detectChannelFromTag(versionTag);
  const releaseType = process.env.CURSEFORGE_RELEASE_TYPE
    ? normalizeChannel(process.env.CURSEFORGE_RELEASE_TYPE, detectedChannel)
    : detectedChannel;
  const uploadAll = String(process.env.UPLOAD_ALL_ADDONS || "").toLowerCase() === "true";
  const newDbOverlayFiles = String(process.env.NEW_DB_CHANGED_FILES || "")
    .split(/\r?\n/)
    .map((s) => s.trim())
    .filter(Boolean);

  // Safety check: confirm Constants.lua channel matches tag channel so alpha/beta NEVER broadcasts version!
  const constantsChannel = readCurrentReleaseChannel(REPO_ROOT);
  if (constantsChannel !== releaseType) {
    console.warn(
      `[Release] Notice: Constants.lua channel (${constantsChannel}) differs from tag channel (${releaseType}).`
    );
  }

  console.log(`[Release] Packaging Pluribus Suite ${versionTag} [channel=${releaseType}]...`);
  const { suiteZip, addonZips, presentAddons } = packageAddonZips(REPO_ROOT, versionTag, DIST_DIR);
  const { targetAddons, reason: targetReason } = detectChangedAddonsSincePreviousTag(REPO_ROOT, {
    channel: releaseType,
    uploadAll,
    extraChangedFiles: newDbOverlayFiles,
    releaseTag: versionTag,
  });

  const rawLog = getRecentGitLog(versionTag);
  const changelog = await buildChangelog(versionTag, releaseType, rawLog);
  const changelogPath = path.join(DIST_DIR, "CHANGELOG.md");
  fs.writeFileSync(changelogPath, changelog + "\n", "utf8");

  const meta = {
    version,
    tag: versionTag,
    channel: releaseType,
    isRelease: releaseType === "release",
    suiteZip: path.basename(suiteZip),
    addonZips: Object.fromEntries(Object.entries(addonZips).map(([k, v]) => [k, path.basename(v)])),
    presentAddons,
    targetAddons,
    targetReason,
  };
  fs.writeFileSync(path.join(DIST_DIR, "release-meta.json"), JSON.stringify(meta, null, 2) + "\n", "utf8");

  setOutput("tag", versionTag);
  setOutput("version", version);
  setOutput("channel", releaseType);
  setOutput("is_release", meta.isRelease ? "true" : "false");
  setOutput("target_addons", targetAddons.join(","));

  return { meta, changelog };
}

async function runUploadStep() {
  const metaPath = path.join(DIST_DIR, "release-meta.json");
  if (!fs.existsSync(metaPath)) {
    throw new Error(`Missing ${metaPath}. Run --package-only first.`);
  }
  const meta = JSON.parse(fs.readFileSync(metaPath, "utf8"));
  const changelog = fs.readFileSync(path.join(DIST_DIR, "CHANGELOG.md"), "utf8");

  const apiToken = (process.env.CURSEFORGE_API_TOKEN || "").trim();
  const projectMap = resolveCurseForgeProjectMap(REPO_ROOT, process.env);
  const { plan, skipped } = buildCurseForgeUploadPlan({ meta, projectMap });

  if (!apiToken) {
    const msg = "[Release] CURSEFORGE_API_TOKEN not configured — skipping CurseForge upload (GitHub Release still publishes).";
    console.warn(msg);
    appendSummary(`### CurseForge Upload Skipped (\`${meta.tag}\`)\n- ${msg}`);
    return;
  }

  if (plan.length === 0) {
    const msg =
      "[Release] No CurseForge project IDs configured for target addons (" +
      (meta.targetAddons || []).join(", ") +
      "). Configure curseforge-projects.json, CURSEFORGE_PROJECTS_JSON, or ## X-Curse-Project-ID in each .toc.";
    console.warn(msg);
    appendSummary(`### CurseForge Upload Skipped (\`${meta.tag}\`)\n- ${msg}`);
    return;
  }

  const gameVersions = await resolveCurseForgeGameVersions(apiToken);
  console.log(
    `[Release] Uploading ${plan.length} addon package(s) for ${meta.tag} [channel=${meta.channel}, reason=${meta.targetReason}, gameVersions=${gameVersions.join(",")}]`
  );

  const summaryRows = [
    `### CurseForge Multi-Project Upload (\`${meta.tag}\` · \`${meta.channel}\` · gameVersions \`${gameVersions.join(",")}\`)`,
    "| Addon | CurseForge Project ID | ZIP Artifact | Status |",
    "| :--- | :---: | :--- | :--- |",
  ];

  const failures = [];
  for (const item of plan) {
    try {
      const out = await uploadZipToCurseForge({
        apiToken,
        projectId: item.projectId,
        zipPath: path.join(DIST_DIR, item.zipName),
        displayName: item.displayName,
        changelog,
        gameVersions,
        releaseType: item.releaseType,
      });
      console.log(`[CurseForge] Uploaded ${item.addon} -> project ${item.projectId}:`, JSON.stringify(out));
      summaryRows.push(`| \`${item.addon}\` | \`${item.projectId}\` | \`${item.zipName}\` | Uploaded (${item.releaseType}) |`);
    } catch (err) {
      const reason = String(err?.message || err).replace(/\r?\n/g, " ").slice(0, 220);
      console.error(`[CurseForge] FAILED ${item.addon} -> project ${item.projectId}: ${reason}`);
      summaryRows.push(`| \`${item.addon}\` | \`${item.projectId}\` | \`${item.zipName}\` | Failed: ${reason} |`);
      failures.push({ addon: item.addon, projectId: item.projectId, message: reason });
    }
  }

  for (const s of skipped) {
    console.warn(`[CurseForge] Skipped ${s.addon}: ${s.reason}`);
    summaryRows.push(`| \`${s.addon}\` | *(not set)* | — | Skipped (${s.reason}) |`);
  }

  appendSummary(summaryRows.join("\n"));

  if (failures.length > 0) {
    const detail = failures.map((f) => `${f.addon} (${f.projectId}): ${f.message}`).join("; ");
    throw new Error(`CurseForge upload failed for ${failures.length}/${plan.length} package(s): ${detail}`);
  }
}

async function main() {
  const args = new Set(process.argv.slice(2));
  const packageOnly = args.has("--package-only");
  const uploadOnly = args.has("--upload-only");

  if (uploadOnly) {
    await runUploadStep();
    return;
  }
  await runPackageStep();
  if (!packageOnly) {
    await runUploadStep();
  }
}

const isDirectRun =
  Boolean(process.argv[1]) &&
  pathToFileURL(path.resolve(process.argv[1])).href.toLowerCase() === import.meta.url.toLowerCase();

if (isDirectRun) {
  main().catch((err) => {
    console.error("[Release Fatal]", err);
    process.exit(1);
  });
}
