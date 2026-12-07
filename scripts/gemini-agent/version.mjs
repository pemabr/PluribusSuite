import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { ADDON_DIRS } from "./lua-validator.mjs";

export const VALID_CHANNELS = ["alpha", "beta", "release"];

const CHANNEL_RANK = {
  alpha: 1,
  beta: 2,
  release: 3,
};

export function normalizeChannel(ch, fallback = "beta") {
  const s = String(ch || "").trim().toLowerCase();
  if (VALID_CHANNELS.includes(s)) return s;
  return fallback;
}

export function parseSemver(verStr) {
  const m = String(verStr || "")
    .trim()
    .match(/^v?(\d+)\.(\d+)\.(\d+)(?:-(alpha|beta)\.(\d+))?$/i);
  if (!m) {
    return { major: 2, minor: 2, patch: 0, channel: "release", prerelease: 0 };
  }
  const channel = m[4] ? m[4].toLowerCase() : "release";
  const prerelease = m[5] ? Number(m[5]) : 0;
  return {
    major: Number(m[1]),
    minor: Number(m[2]),
    patch: Number(m[3]),
    channel,
    prerelease,
  };
}

export function formatSemver({ major, minor, patch, channel = "release", prerelease = 1 }) {
  const ch = normalizeChannel(channel, "release");
  if (ch === "release") return `${major}.${minor}.${patch}`;
  return `${major}.${minor}.${patch}-${ch}.${Math.max(1, Number(prerelease) || 1)}`;
}

/**
 * Standard SemVer comparison: returns 1 if a > b, -1 if a < b, 0 if equal.
 * Ordering: 2.3.0-alpha.1 < 2.3.0-alpha.2 < 2.3.0-beta.1 < 2.3.0-beta.2 < 2.3.0
 */
export function compareSemver(a, b) {
  const pa = typeof a === "string" ? parseSemver(a) : a;
  const pb = typeof b === "string" ? parseSemver(b) : b;
  if (pa.major !== pb.major) return pa.major > pb.major ? 1 : -1;
  if (pa.minor !== pb.minor) return pa.minor > pb.minor ? 1 : -1;
  if (pa.patch !== pb.patch) return pa.patch > pb.patch ? 1 : -1;
  const ra = CHANNEL_RANK[pa.channel] || 3;
  const rb = CHANNEL_RANK[pb.channel] || 3;
  if (ra !== rb) return ra > rb ? 1 : -1;
  if (pa.prerelease !== pb.prerelease) return pa.prerelease > pb.prerelease ? 1 : -1;
  return 0;
}

export function detectChannelFromTag(tagOrVer) {
  const s = String(tagOrVer || "").trim().toLowerCase();
  if (s.includes("-alpha")) return "alpha";
  if (s.includes("-beta")) return "beta";
  return "release";
}

function bumpBase(v, bumpType = "patch") {
  if (bumpType === "major") return { major: v.major + 1, minor: 0, patch: 0 };
  if (bumpType === "minor") return { major: v.major, minor: v.minor + 1, patch: 0 };
  return { major: v.major, minor: v.minor, patch: v.patch + 1 };
}

/**
 * Simple base SemVer bump (kept for backward compatibility & direct stable bumps).
 */
export function bumpSemver(verStr, bumpType = "patch") {
  const b = bumpBase(parseSemver(verStr), bumpType);
  return `${b.major}.${b.minor}.${b.patch}`;
}

/**
 * Smart monotonic SemVer numbering across release channels (alpha -> beta -> release).
 *
 * Examples:
 * - 2.2.0 + (patch, alpha)   -> 2.2.1-alpha.1
 * - 2.2.1-alpha.1 + (patch, alpha) -> 2.2.1-alpha.2
 * - 2.2.1-alpha.2 + (minor, alpha) -> 2.3.0-alpha.1 (upgrades target cycle!)
 * - 2.3.0-alpha.1 + (patch, beta)  -> 2.3.0-beta.1  (promotes same target to beta!)
 * - 2.3.0-beta.1 + (patch, beta)   -> 2.3.0-beta.2
 * - 2.3.0-beta.2 + (patch, release)-> 2.3.0         (graduates same target to stable!)
 * - 2.3.0-beta.2 + (patch, alpha)  -> 2.3.1-alpha.1 (starts next alpha monotonically!)
 */
export function computeNextVersion(currentVerStr, { bumpType = "patch", channel = "beta" } = {}) {
  const cur = parseSemver(currentVerStr);
  const targetChannel = normalizeChannel(channel, "beta");

  // Case 1: Currently on a stable release (X.Y.Z) -> always start a new target version
  if (cur.channel === "release") {
    const base = bumpBase(cur, bumpType);
    return formatSemver({ ...base, channel: targetChannel, prerelease: 1 });
  }

  // Case 2: Currently on a pre-release (X.Y.Z-alpha.N or X.Y.Z-beta.N)
  // Check if the incoming bumpType demands upgrading the target version itself
  const needsMajorUpgrade = bumpType === "major" && (cur.minor > 0 || cur.patch > 0);
  const needsMinorUpgrade = bumpType === "minor" && cur.patch > 0;
  if (needsMajorUpgrade || needsMinorUpgrade) {
    const base = bumpBase(cur, bumpType);
    return formatSemver({ ...base, channel: targetChannel, prerelease: 1 });
  }

  // Same target X.Y.Z cycle:
  if (targetChannel === "release") {
    // Graduate X.Y.Z-alpha.N or X.Y.Z-beta.N directly to X.Y.Z
    return formatSemver({ major: cur.major, minor: cur.minor, patch: cur.patch, channel: "release" });
  }

  if (cur.channel === targetChannel) {
    // Increment pre-release counter: alpha.1 -> alpha.2 or beta.1 -> beta.2
    return formatSemver({
      major: cur.major,
      minor: cur.minor,
      patch: cur.patch,
      channel: targetChannel,
      prerelease: cur.prerelease + 1,
    });
  }

  if (cur.channel === "alpha" && targetChannel === "beta") {
    // Promote X.Y.Z-alpha.N -> X.Y.Z-beta.1
    return formatSemver({
      major: cur.major,
      minor: cur.minor,
      patch: cur.patch,
      channel: "beta",
      prerelease: 1,
    });
  }

  // Downgrade from beta -> alpha: preserve strict SemVer monotonicity by starting the next version's alpha
  const nextBase = bumpBase(cur, bumpType);
  return formatSemver({ ...nextBase, channel: "alpha", prerelease: 1 });
}

export function readExistingReleaseTags(repoRoot) {
  try {
    const out = execFileSync("git", ["tag", "-l", "v*"], {
      cwd: repoRoot,
      encoding: "utf8",
      stdio: ["ignore", "pipe", "ignore"],
    });
    return out
      .split(/\r?\n/)
      .map((s) => s.trim())
      .filter(Boolean);
  } catch {
    return [];
  }
}

/**
 * Compute the next strictly monotonic version that does not collide with any existing git tag.
 * When `recoverUntaggedRelease` is true and `currentVerStr` is already a stable `release`
 * version that has no matching tag yet (e.g. a previous stable release pushed `main`
 * successfully but its tag push failed), reuses `currentVerStr` instead of skipping a version.
 */
export function computeNextUnusedVersion(
  currentVerStr,
  { bumpType = "patch", channel = "beta", existingTags = [], recoverUntaggedRelease = false } = {}
) {
  const taken = new Set(
    (existingTags || [])
      .map((t) => String(t || "").trim().replace(/^v/i, ""))
      .filter(Boolean)
  );
  let highestTag = null;
  let base = currentVerStr;
  for (const tagVer of taken) {
    if (/^\d+\.\d+\.\d+(?:-(?:alpha|beta)\.\d+)?$/i.test(tagVer)) {
      if (!highestTag || compareSemver(tagVer, highestTag) > 0) {
        highestTag = tagVer;
      }
      if (compareSemver(tagVer, base) > 0) {
        base = tagVer;
      }
    }
  }

  const targetChannel = normalizeChannel(channel, "beta");
  const curParsed = parseSemver(currentVerStr);
  if (
    recoverUntaggedRelease &&
    bumpType === "patch" &&
    targetChannel === "release" &&
    curParsed.channel === "release" &&
    highestTag !== null &&
    !taken.has(currentVerStr) &&
    compareSemver(currentVerStr, highestTag) > 0
  ) {
    return currentVerStr;
  }

  let candidate = computeNextVersion(base, { bumpType, channel: targetChannel });
  for (let i = 0; i < 500 && taken.has(candidate); i++) {
    candidate = computeNextVersion(candidate, { bumpType: "patch", channel: targetChannel });
  }
  return candidate;
}

export function chooseBumpTypeFromLabels(labels = [], { recommendedBump = "", breakingChange = false } = {}) {
  const names = new Set(labels.map((l) => (typeof l === "string" ? l : l.name).toLowerCase()));
  if (breakingChange || names.has("breaking") || names.has("bump:major") || recommendedBump === "major") {
    return "major";
  }
  if (names.has("type:enhancement") || names.has("bump:minor") || recommendedBump === "minor") {
    return "minor";
  }
  return "patch";
}

/**
 * Decide whether a new build should be tagged as `alpha`, `beta`, or `release`.
 * Combines explicit overrides, deterministic blast-radius safety rules, and Gemini's recommendation.
 */
export function chooseReleaseChannel({
  labels = [],
  complexity = 3,
  changedFiles = [],
  isProactiveAudit = false,
  recommendedChannel = "",
  breakingChange = false,
  currentVersion = "2.2.0",
  promoteChannel = "",
} = {}) {
  // 1. Explicit manual promotion (e.g. workflow_dispatch promote_channel=release)
  if (promoteChannel && VALID_CHANNELS.includes(promoteChannel.toLowerCase())) {
    return promoteChannel.toLowerCase();
  }

  const names = new Set(labels.map((l) => (typeof l === "string" ? l : l.name).toLowerCase()));

  // 2. Explicit GitHub issue label override
  if (names.has("release:stable") || names.has("channel:release")) return "release";
  if (names.has("release:beta") || names.has("channel:beta")) return "beta";
  if (names.has("release:alpha") || names.has("channel:alpha")) return "alpha";

  // 3. Unsolicited end-of-day AI code audits are ALWAYS alpha so they never disturb stable users
  if (isProactiveAudit) return "alpha";

  const codeFiles = changedFiles.filter(
    (f) => !f.endsWith(".toc") && !f.endsWith("Constants.lua")
  );
  const aiRec = String(recommendedChannel || "").trim().toLowerCase();
  const cur = parseSemver(currentVersion);

  // 4. High-risk changes, breaking changes, large multi-file edits, or new features -> alpha
  if (
    breakingChange ||
    complexity >= 4 ||
    codeFiles.length >= 4 ||
    names.has("type:enhancement") ||
    aiRec === "alpha"
  ) {
    return "alpha";
  }

  // 5. Medium-risk fixes, multi-file fixes, or changes while still on an alpha cycle -> beta
  const isCriticalHotfix = names.has("priority:critical") && complexity <= 2 && codeFiles.length <= 1;
  if (
    aiRec === "beta" ||
    complexity === 3 ||
    codeFiles.length >= 2 ||
    (cur.channel === "alpha" && !isCriticalHotfix)
  ) {
    return "beta";
  }

  // 6. Small, low-risk surgical bugfix/docs/critical hotfix -> release (will await human confirmation!)
  if (
    isCriticalHotfix ||
    names.has("type:docs") ||
    (complexity <= 2 && codeFiles.length <= 1 && (aiRec === "release" || cur.channel !== "alpha"))
  ) {
    return "release";
  }

  return "beta";
}

export function readCurrentSuiteVersion(repoRoot) {
  const coreToc = path.join(repoRoot, "PluribusCore", "PluribusCore.toc");
  if (!fs.existsSync(coreToc)) return "2.2.0";
  const txt = fs.readFileSync(coreToc, "utf8");
  const m = txt.match(/^##\s*Version:\s*([0-9]+\.[0-9]+\.[0-9]+(?:-(?:alpha|beta)\.[0-9]+)?)/m);
  return m ? m[1] : "2.2.0";
}

export function readCurrentReleaseChannel(repoRoot) {
  const constantsPath = path.join(repoRoot, "PluribusCore", "Core", "Constants.lua");
  if (fs.existsSync(constantsPath)) {
    const txt = fs.readFileSync(constantsPath, "utf8");
    const m = txt.match(/^PLURIBUS_RELEASE_CHANNEL\s*=\s*"(alpha|beta|release)"/m);
    if (m) return m[1];
  }
  return detectChannelFromTag(readCurrentSuiteVersion(repoRoot));
}

/**
 * Synchronously update `## Version:` across all 11 Pluribus* TOC manifests AND
 * update `PLURIBUS_SUITE_VERSION` + `PLURIBUS_RELEASE_CHANNEL` in `PluribusCore/Core/Constants.lua`
 * so non-release builds automatically disable in-game version broadcasting.
 */
export function bumpAllAddonVersions(repoRoot, options = "patch") {
  const opts = typeof options === "string" ? { bumpType: options, channel: "release" } : options || {};
  const current = readCurrentSuiteVersion(repoRoot);
  const targetChannel = normalizeChannel(opts.channel || detectChannelFromTag(opts.explicitVersion || ""), "beta");
  const existingTags = Array.isArray(opts.existingTags)
    ? opts.existingTags
    : readExistingReleaseTags(repoRoot);
  const next = opts.explicitVersion
    ? String(opts.explicitVersion).replace(/^v/i, "")
    : computeNextUnusedVersion(current, {
        bumpType: opts.bumpType || "patch",
        channel: targetChannel,
        existingTags,
        recoverUntaggedRelease: Boolean(opts.recoverUntaggedRelease),
      });
  const recoveredUntaggedRelease = Boolean(
    opts.recoverUntaggedRelease && !opts.explicitVersion && next === current
  );
  const finalChannel = detectChannelFromTag(next);
  const updatedFiles = [];

  for (const addon of ADDON_DIRS) {
    const tocPath = path.join(repoRoot, addon, `${addon}.toc`);
    if (!fs.existsSync(tocPath)) continue;
    const raw = fs.readFileSync(tocPath, "utf8");
    const nextRaw = /^##\s*Version:/m.test(raw)
      ? raw.replace(/^##\s*Version:.*$/m, `## Version: ${next}`)
      : raw.replace(/^##\s*Interface:.*$/m, (line) => `${line}\n## Version: ${next}`);
    if (nextRaw !== raw) {
      fs.writeFileSync(tocPath, nextRaw, "utf8");
      updatedFiles.push(`${addon}/${addon}.toc`);
    }
  }

  // Keep PluribusCore/Core/Constants.lua in sync so in-game version broadcasting is
  // automatically disabled on alpha/beta builds and enabled on official release builds!
  const constantsPath = path.join(repoRoot, "PluribusCore", "Core", "Constants.lua");
  if (fs.existsSync(constantsPath)) {
    const raw = fs.readFileSync(constantsPath, "utf8");
    let nextRaw = raw;
    if (/^PLURIBUS_SUITE_VERSION\s*=.*$/m.test(nextRaw)) {
      nextRaw = nextRaw.replace(/^PLURIBUS_SUITE_VERSION\s*=.*$/m, `PLURIBUS_SUITE_VERSION = "${next}"`);
    }
    if (/^PLURIBUS_RELEASE_CHANNEL\s*=.*$/m.test(nextRaw)) {
      nextRaw = nextRaw.replace(
        /^PLURIBUS_RELEASE_CHANNEL\s*=.*$/m,
        `PLURIBUS_RELEASE_CHANNEL = "${finalChannel}" -- "alpha" | "beta" | "release"`
      );
    } else if (/^PLURIBUS_SUITE_VERSION\s*=.*$/m.test(nextRaw)) {
      nextRaw = nextRaw.replace(
        /^PLURIBUS_SUITE_VERSION\s*=.*$/m,
        (line) =>
          `${line}\nPLURIBUS_RELEASE_CHANNEL = "${finalChannel}" -- "alpha" | "beta" | "release"\nPLURIBUS_IS_RELEASE = (PLURIBUS_RELEASE_CHANNEL == "release")`
      );
    }
    if (nextRaw !== raw) {
      fs.writeFileSync(constantsPath, nextRaw, "utf8");
      updatedFiles.push("PluribusCore/Core/Constants.lua");
    }
  }

  return {
    previous: current,
    next,
    channel: finalChannel,
    isRelease: finalChannel === "release",
    recoveredUntaggedRelease,
    tag: `v${next}`,
    updatedFiles,
  };
}
