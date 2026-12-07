#!/usr/bin/env node
/**
 * Atomic branch + release tag pusher with retries, GitHub Git Data API fallback,
 * and clear diagnostics for Tag Protection / Rulesets / Immutable Releases.
 *
 * Guarantees `origin/main` is never left ahead of a rejected release tag when
 * pushing a new version-bump commit.
 */
import { execFileSync } from "node:child_process";
import path from "node:path";
import { pathToFileURL } from "node:url";

const NON_RETRYABLE_PATTERNS = [
  /GH006/i,
  /GH013/i,
  /repository rule violation/i,
  /rule violations? found/i,
  /protected (branch|tag)/i,
  /cannot create tag/i,
  /immutable release/i,
  /permission to .+ denied/i,
  /requested URL returned error: 403/i,
  /non-fast-forward/i,
  /fetch first/i,
  /already exists/i,
];

export function isNonRetryableGitPushError(stderr = "") {
  const text = String(stderr || "");
  return NON_RETRYABLE_PATTERNS.some((re) => re.test(text));
}

export function parseLsRemoteTagOutput(stdout = "", tag = "") {
  const ref = `refs/tags/${tag}`;
  const peeledRef = `${ref}^{}`;
  let refSha = null;
  let peeledSha = null;
  for (const rawLine of String(stdout || "").split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line) continue;
    const [sha, name] = line.split(/\s+/);
    if (!sha || !name) continue;
    if (name === ref) refSha = sha;
    if (name === peeledRef) peeledSha = sha;
  }
  return {
    exists: Boolean(refSha || peeledSha),
    refSha,
    peeledSha,
  };
}

export function buildFailureDiagnostic({
  tag,
  branch = "main",
  gitError = "",
  apiError = "",
  branchDryRunOk = null,
  repo = "",
} = {}) {
  const lines = [
    `Failed to push release tag '${tag}' (branch '${branch}' was kept clean if atomic push failed).`,
  ];
  if (gitError) lines.push(`Git error: ${gitError.trim()}`);
  if (apiError) lines.push(`GitHub API error: ${apiError.trim()}`);
  if (branchDryRunOk === true) {
    lines.push(
      `Diagnostic: Pushing '${branch}' itself is allowed, so GitHub specifically rejected tag '${tag}'.`
    );
  }
  const combined = `${gitError}\n${apiError}`;
  if (/immutable/i.test(combined)) {
    lines.push(
      `Cause: Tag '${tag}' is locked by GitHub Immutable Releases. Publish a higher version (e.g. bump patch/minor).`
    );
  } else if (
    /rule violation|protected|cannot create tag|403|GH013|GH006|remote rejected.+\(failed\)/i.test(
      combined
    )
  ) {
    const settingsHint = repo
      ? `https://github.com/${repo}/settings/rules`
      : "Repository Settings -> Rules -> Rulesets / Tag protection";
    lines.push(
      `Likely cause: A GitHub Tag Protection rule / Ruleset on 'v*' (or Signed Tags / Immutable Releases) rejected GITHUB_TOKEN. Check ${settingsHint} to allow GitHub Actions to create 'v*' tags, or configure a repository secret named 'RELEASE_TOKEN' (fine-grained PAT with Contents: Read and write + Workflows: Read and write).`
    );
  } else if (/non-fast-forward|fetch first/i.test(combined)) {
    lines.push(
      `Cause: New commits were pushed to '${branch}' while this workflow ran. Re-run the workflow to sync and retry.`
    );
  }
  return lines.join("\n");
}

function defaultExecGit(args, repoRoot) {
  try {
    const stdout = execFileSync("git", args, {
      cwd: repoRoot,
      encoding: "utf8",
      stdio: ["ignore", "pipe", "pipe"],
    });
    return { ok: true, stdout: stdout || "", stderr: "" };
  } catch (err) {
    return {
      ok: false,
      stdout: err?.stdout ? String(err.stdout) : "",
      stderr: err?.stderr ? String(err.stderr) : err?.message || String(err),
      status: err?.status ?? 1,
    };
  }
}

function defaultSleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

async function githubApiRequest({ repo, token, method, endpoint, body, fetchFn = fetch }) {
  const url = `https://api.github.com/repos/${repo}${endpoint}`;
  const res = await fetchFn(url, {
    method,
    headers: {
      Accept: "application/vnd.github+json",
      Authorization: `Bearer ${token}`,
      "X-GitHub-Api-Version": "2022-11-28",
      "Content-Type": "application/json",
      "User-Agent": "PluribusSuite-Release-Bot",
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  let json = null;
  try {
    json = text ? JSON.parse(text) : null;
  } catch {
    json = null;
  }
  return { ok: res.ok, status: res.status, json, text };
}

function formatApiError(res) {
  if (!res) return "Unknown API failure";
  const detail = res.json?.message || res.text || "No response body";
  const subErrors = Array.isArray(res.json?.errors)
    ? ` (${res.json.errors.map((e) => e.message || JSON.stringify(e)).join("; ")})`
    : "";
  return `HTTP ${res.status}: ${detail}${subErrors}`;
}

export async function createTagViaGitHubApi({
  repo,
  token,
  tag,
  sha,
  message = "",
  taggerName = "pluribus-release-bot[bot]",
  taggerEmail = "41898282+github-actions[bot]@users.noreply.github.com",
  fetchFn = fetch,
} = {}) {
  if (!repo || !token) {
    return { ok: false, error: "Missing GITHUB_REPOSITORY or GH_TOKEN for GitHub API fallback." };
  }

  let refTargetSha = sha;
  let tagKind = "lightweight";

  // Try creating an annotated tag object first when a message is provided
  if (message) {
    const tagObjRes = await githubApiRequest({
      repo,
      token,
      method: "POST",
      endpoint: "/git/tags",
      body: {
        tag,
        message,
        object: sha,
        type: "commit",
        tagger: {
          name: taggerName,
          email: taggerEmail,
          date: new Date().toISOString(),
        },
      },
      fetchFn,
    });
    if (tagObjRes.ok && tagObjRes.json?.sha) {
      refTargetSha = tagObjRes.json.sha;
      tagKind = "annotated";
    }
  }

  let refRes = await githubApiRequest({
    repo,
    token,
    method: "POST",
    endpoint: "/git/refs",
    body: {
      ref: `refs/tags/${tag}`,
      sha: refTargetSha,
    },
    fetchFn,
  });

  // If annotated tag ref failed but target was a tag object, retry once with direct lightweight commit ref
  if (!refRes.ok && refTargetSha !== sha && !/already exists/i.test(formatApiError(refRes))) {
    const lwRes = await githubApiRequest({
      repo,
      token,
      method: "POST",
      endpoint: "/git/refs",
      body: {
        ref: `refs/tags/${tag}`,
        sha,
      },
      fetchFn,
    });
    if (lwRes.ok) {
      refRes = lwRes;
      tagKind = "lightweight";
    }
  }

  if (refRes.ok) {
    return { ok: true, tagKind, sha: refTargetSha };
  }

  // If a prior transport attempt actually succeeded on GitHub, verify whether the tag already targets `sha`
  if (refRes.status === 422 && /already exists/i.test(formatApiError(refRes))) {
    const existing = await githubApiRequest({
      repo,
      token,
      method: "GET",
      endpoint: `/git/ref/tags/${encodeURIComponent(tag)}`,
      fetchFn,
    });
    const obj = existing.ok ? existing.json?.object : null;
    if (obj?.sha === sha || obj?.sha === refTargetSha) {
      return { ok: true, tagKind: "existing", sha: obj.sha };
    }
  }

  return { ok: false, error: formatApiError(refRes), status: refRes.status };
}

export async function pushBranchAndTag({
  repoRoot = process.cwd(),
  branch = "main",
  tag,
  message = "",
  repo = process.env.GITHUB_REPOSITORY || "",
  token = process.env.GH_TOKEN || process.env.GITHUB_TOKEN || "",
  taggerName = "pluribus-release-bot[bot]",
  taggerEmail = "41898282+github-actions[bot]@users.noreply.github.com",
  maxAttempts = 3,
  retryDelayMs = 2500,
  failIfTagExists = false,
  execGit = defaultExecGit,
  fetchFn = fetch,
  sleepFn = defaultSleep,
  log = (msg) => console.log(msg),
} = {}) {
  if (!tag || !/^v?[0-9]+\.[0-9]+\.[0-9]+(?:-(?:alpha|beta)\.[0-9]+)?$/i.test(tag)) {
    throw new Error(`Invalid release tag '${tag}'`);
  }

  const headRes = execGit(["rev-parse", "HEAD"], repoRoot);
  if (!headRes.ok || !headRes.stdout.trim()) {
    throw new Error(`Failed to resolve HEAD commit: ${headRes.stderr}`);
  }
  const headSha = headRes.stdout.trim();

  const originBranchRes = execGit(["rev-parse", `origin/${branch}`], repoRoot);
  const originBranchSha = originBranchRes.ok ? originBranchRes.stdout.trim() : "";
  const hasBranchCommits = originBranchSha !== headSha;

  // Authoritative remote tag check before creating or pushing anything
  const lsRemote = execGit(
    ["ls-remote", "--tags", "origin", `refs/tags/${tag}`, `refs/tags/${tag}^{}`],
    repoRoot
  );
  if (lsRemote.ok) {
    const remoteTag = parseLsRemoteTagOutput(lsRemote.stdout, tag);
    if (remoteTag.exists) {
      const targetSha = remoteTag.peeledSha || remoteTag.refSha;
      if (targetSha === headSha && !failIfTagExists) {
        log(`Tag ${tag} already exists on origin at HEAD (${headSha.slice(0, 7)}); continuing.`);
        return { status: "already_exists_same_commit", tag, sha: headSha };
      }
      throw new Error(
        `Tag ${tag} already exists on origin (points to ${(targetSha || "unknown").slice(0, 7)}, HEAD is ${headSha.slice(0, 7)})! Choose a higher bump_type or explicit_version.`
      );
    }
  }

  // Clean up any stale local-only tag with the same name so annotated tag creation succeeds cleanly
  const localTagCheck = execGit(["rev-parse", "-q", "--verify", `refs/tags/${tag}`], repoRoot);
  if (localTagCheck.ok) {
    execGit(["tag", "-d", tag], repoRoot);
  }

  const tagMsg = message || `Release ${tag}`;
  const createAnnotated = execGit(["tag", "-a", tag, "-m", tagMsg, "HEAD"], repoRoot);
  if (!createAnnotated.ok) {
    throw new Error(`Failed to create local annotated tag ${tag}: ${createAnnotated.stderr}`);
  }

  const pushArgs = hasBranchCommits
    ? ["push", "--atomic", "origin", branch, `refs/tags/${tag}`]
    : ["push", "origin", `refs/tags/${tag}`];

  let lastGitError = "";
  for (let attempt = 1; attempt <= maxAttempts; attempt++) {
    // On final retry, if annotated tag object push failed with opaque rejection, try a lightweight tag atomically
    if (attempt === maxAttempts && attempt > 1 && lastGitError && !isNonRetryableGitPushError(lastGitError)) {
      log(`Retry ${attempt}/${maxAttempts}: retrying with lightweight tag '${tag}'...`);
      execGit(["tag", "-d", tag], repoRoot);
      execGit(["tag", tag, "HEAD"], repoRoot);
    }

    const pushRes = execGit(pushArgs, repoRoot);
    if (pushRes.ok) {
      log(
        hasBranchCommits
          ? `Atomically pushed '${branch}' and tag '${tag}' (${headSha.slice(0, 7)}) on attempt ${attempt}.`
          : `Pushed tag '${tag}' (${headSha.slice(0, 7)}) on attempt ${attempt}.`
      );
      return {
        status: hasBranchCommits ? "pushed_git_atomic" : "pushed_git_tag",
        tag,
        sha: headSha,
        attempts: attempt,
      };
    }

    lastGitError = `${pushRes.stderr || ""} ${pushRes.stdout || ""}`.trim();
    log(`Git push attempt ${attempt}/${maxAttempts} failed: ${lastGitError}`);

    if (isNonRetryableGitPushError(lastGitError)) {
      break;
    }
    if (attempt < maxAttempts && retryDelayMs > 0) {
      await sleepFn(retryDelayMs * attempt);
    }
  }

  // Fallback to GitHub Git Data API when HEAD is already on origin/main (never mutates main on failure!)
  let apiError = "";
  if (!hasBranchCommits && repo && token) {
    log(`Falling back to GitHub REST API to create tag '${tag}' on ${headSha.slice(0, 7)}...`);
    const apiRes = await createTagViaGitHubApi({
      repo,
      token,
      tag,
      sha: headSha,
      message: tagMsg,
      taggerName,
      taggerEmail,
      fetchFn,
    });
    if (apiRes.ok) {
      execGit(["fetch", "origin", "--tags", "--force"], repoRoot);
      log(`Created ${apiRes.tagKind} tag '${tag}' via GitHub REST API.`);
      return { status: "pushed_api", tag, sha: headSha, tagKind: apiRes.tagKind };
    }
    apiError = apiRes.error || "Unknown GitHub API error";
    log(`GitHub REST API tag creation failed: ${apiError}`);
  }

  // Run dry-run on branch push to tell the user clearly whether the branch or the tag was blocked
  let branchDryRunOk = null;
  if (hasBranchCommits) {
    const dryRun = execGit(["push", "--dry-run", "origin", branch], repoRoot);
    branchDryRunOk = dryRun.ok;
  } else {
    branchDryRunOk = true;
  }

  // Clean up unpushed local tag so workspace stays tidy
  execGit(["tag", "-d", tag], repoRoot);

  throw new Error(
    buildFailureDiagnostic({
      tag,
      branch,
      gitError: lastGitError,
      apiError,
      branchDryRunOk,
      repo,
    })
  );
}

function parseCliArgs(argv) {
  const opts = {};
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === "--tag") opts.tag = argv[++i];
    else if (a === "--message") opts.message = argv[++i];
    else if (a === "--branch") opts.branch = argv[++i];
    else if (a === "--repo") opts.repo = argv[++i];
    else if (a === "--fail-if-exists") opts.failIfTagExists = true;
    else if (a === "--max-attempts") opts.maxAttempts = Number(argv[++i]) || 3;
  }
  return opts;
}

const isDirectRun =
  Boolean(process.argv[1]) &&
  pathToFileURL(path.resolve(process.argv[1])).href.toLowerCase() === import.meta.url.toLowerCase();

if (isDirectRun) {
  const cli = parseCliArgs(process.argv.slice(2));
  pushBranchAndTag({
    repoRoot: process.cwd(),
    branch: cli.branch || process.env.RELEASE_BRANCH || "main",
    tag: cli.tag || process.env.TAG,
    message: cli.message || process.env.TAG_MESSAGE || "",
    repo: cli.repo || process.env.GITHUB_REPOSITORY || "",
    token: process.env.GH_TOKEN || process.env.GITHUB_TOKEN || "",
    failIfTagExists: Boolean(cli.failIfTagExists),
    maxAttempts: cli.maxAttempts || 3,
  }).catch((err) => {
    const msg = err?.message || String(err);
    for (const line of msg.split(/\r?\n/)) {
      if (line.trim()) console.error(`::error::${line}`);
    }
    process.exit(1);
  });
}
