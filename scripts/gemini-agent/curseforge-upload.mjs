import fs from "node:fs";
import path from "node:path";
import { execFileSync } from "node:child_process";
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

/**
 * Determine which Pluribus* addons actually changed since the previous git tag
 * so alpha/beta releases ONLY upload the modified addon(s) to their respective CurseForge projects
 * instead of spamming unchanged projects.
 *
 * On stable `release` builds (or when `uploadAll` is true, or no prior tag exists), returns ALL present addons.
 */
export function detectChangedAddonsSincePreviousTag(repoRoot, { channel = "beta", uploadAll = false, extraChangedFiles = [] } = {}) {
  const presentAddons = ADDON_DIRS.filter((d) => fs.existsSync(path.join(repoRoot, d)));
  if (uploadAll || channel === "release") {
    return { targetAddons: presentAddons, reason: channel === "release" ? "stable_release_all" : "forced_all" };
  }

  let changedFiles = [...extraChangedFiles];
  try {
    const tags = execFileSync("git", ["tag", "--sort=-v:refname"], { cwd: repoRoot, encoding: "utf8" })
      .split(/\r?\n/)
      .filter(Boolean);
    if (tags.length >= 2) {
      const diffOut = execFileSync("git", ["diff", "--name-only", `${tags[1]}..${tags[0]}`], {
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
        const tags = execFileSync("git", ["tag", "--sort=-v:refname"], { cwd: repoRoot, encoding: "utf8" })
          .split(/\r?\n/)
          .filter(Boolean);
        if (tags.length >= 2) {
          const patch = execFileSync("git", ["diff", "-U0", `${tags[1]}..${tags[0]}`, "--", f], {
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

function getRecentGitLog() {
  try {
    const tags = execFileSync("git", ["tag", "--sort=-v:refname"], { cwd: REPO_ROOT, encoding: "utf8" })
      .split(/\r?\n/)
      .filter(Boolean);
    const range = tags.length >= 2 ? `${tags[1]}..${tags[0]}` : "-n 12";
    const args =
      tags.length >= 2
        ? ["log", range, "--pretty=format:- %s (%h)"]
        : ["log", "-n", "12", "--pretty=format:- %s (%h)"];
    return execFileSync("git", args, { cwd: REPO_ROOT, encoding: "utf8" }).trim();
  } catch {
    return "- Automated Pluribus Suite maintenance release.";
  }
}

async function buildChangelog(versionTag, channel, rawLog) {
  const budgetFile = process.env.BUDGET_STATE_FILE || path.resolve(".ai-state/budget.json");
  const channelBadge =
    channel === "release"
      ? "Stable Release"
      : `${channel.toUpperCase()} Pre-Release *(in-game version broadcasting disabled)*`;

  if (!process.env.GEMINI_API_KEY) {
    return `## Pluribus Suite ${versionTag} — ${channelBadge}\n\n${rawLog}`;
  }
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
    console.warn(`[Changelog] AI summary skipped (${err.message}); using git log fallback.`);
  }
  return `## Pluribus Suite ${versionTag} — ${channelBadge}\n\n${rawLog}`;
}

function createZipArchive(cwd, outZipPath, folders) {
  try {
    execFileSync("zip", ["-rq", outZipPath, ...folders, "-x", "*.DS_Store", "*__pycache__*"], {
      cwd,
      stdio: "inherit",
    });
  } catch (err) {
    if (err.code !== "ENOENT") throw err;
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
      "                zf.write(full, os.path.relpath(full, '.'))",
    ].join("\n");
    execFileSync("python3", ["-c", pyScript, outZipPath, ...folders], { cwd, stdio: "inherit" });
  }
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

/**
 * Resolve CurseForge WoW gameVersion IDs dynamically if not explicitly provided.
 */
async function resolveCurseForgeGameVersions(apiToken) {
  const explicit = (process.env.CURSEFORGE_GAME_VERSION_IDS || "").trim();
  if (explicit) {
    return explicit
      .split(",")
      .map((v) => Number(v.trim()))
      .filter((n) => Number.isFinite(n) && n > 0);
  }

  const res = await fetch(`${CF_API_BASE}/api/game/versions`, {
    headers: { "X-Api-Token": apiToken },
  });
  if (!res.ok) {
    throw new Error(`CurseForge /api/game/versions lookup failed (${res.status})`);
  }
  const versions = await res.json();
  const targetName = (process.env.CURSEFORGE_GAME_VERSION_NAME || "").trim();
  if (targetName) {
    const exact = versions.find((v) => v.name === targetName);
    if (exact) return [exact.id];
  }

  const classicMatches = versions
    .filter((v) => /^1\.(15|14|60)\./.test(String(v.name || "")))
    .sort((a, b) => Number(b.id) - Number(a.id));
  if (classicMatches.length > 0) return [classicMatches[0].id];

  const sorted = [...versions].sort((a, b) => Number(b.id) - Number(a.id));
  if (!sorted.length) throw new Error("No CurseForge WoW game versions returned.");
  return [sorted[0].id];
}

async function uploadZipToCurseForge({
  apiToken,
  projectId,
  zipPath,
  displayName,
  changelog,
  gameVersions,
  releaseType = "beta",
}) {
  const metadata = {
    changelog,
    changelogType: "markdown",
    displayName,
    gameVersions,
    releaseType: normalizeChannel(releaseType, "beta"),
  };

  const form = new FormData();
  form.append("metadata", JSON.stringify(metadata));
  const bytes = fs.readFileSync(zipPath);
  form.append("file", new Blob([bytes], { type: "application/zip" }), path.basename(zipPath));

  const url = `${CF_API_BASE}/api/projects/${projectId}/upload-file`;
  const res = await fetch(url, {
    method: "POST",
    headers: { "X-Api-Token": apiToken },
    body: form,
  });

  const text = await res.text();
  if (!res.ok) {
    throw new Error(`CurseForge upload to project ${projectId} failed (${res.status}): ${text.slice(0, 400)}`);
  }
  return text ? JSON.parse(text) : { ok: true };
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
  });

  const rawLog = getRecentGitLog();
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
    console.log("[Release] CURSEFORGE_API_TOKEN not configured — skipping CurseForge upload.");
    return;
  }

  if (plan.length === 0) {
    console.log(
      "[Release] No CurseForge project IDs configured for target addons (" +
        (meta.targetAddons || []).join(", ") +
        "). Configure curseforge-projects.json, CURSEFORGE_PROJECTS_JSON, or ## X-Curse-Project-ID in each .toc."
    );
    return;
  }

  const gameVersions = await resolveCurseForgeGameVersions(apiToken);
  console.log(
    `[Release] Uploading ${plan.length} addon package(s) for ${meta.tag} [channel=${meta.channel}, reason=${meta.targetReason}]`
  );

  const summaryRows = [
    `### CurseForge Multi-Project Upload (\`${meta.tag}\` · \`${meta.channel}\`)`,
    "| Addon | CurseForge Project ID | ZIP Artifact | Status |",
    "| :--- | :---: | :--- | :--- |",
  ];

  for (const item of plan) {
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
  }

  for (const s of skipped) {
    console.warn(`[CurseForge] Skipped ${s.addon}: ${s.reason}`);
    summaryRows.push(`| \`${s.addon}\` | *(not set)* | — | Skipped (${s.reason}) |`);
  }

  appendSummary(summaryRows.join("\n"));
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

if (import.meta.url === `file://${process.argv[1]}`) {
  main().catch((err) => {
    console.error("[Release Fatal]", err);
    process.exit(1);
  });
}
