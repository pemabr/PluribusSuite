import fs from "node:fs";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { auditLuaSource } from "../../tools/wow-simulator/static_audit.mjs";

export const AGENT_MARKER = "<!-- pluribus-gemini-agent -->";
export const RESOLUTION_CHECK_MARKER_PREFIX = "pluribus-resolution-check:sha=";

const SKIP_COMMIT_RE =
  /\[skip release\]|\[skip db-release\]|\[skip ci\]|\[ci skip\]|^chore\(release\):|^chore\(db\):|^chore\(ai-state\):/i;

const NEGATED_RESOLUTION_RE =
  /\b(?:does\s+not|doesn't|did\s+not|didn't|not\s+yet|won't|will\s+not|doesn’t|didn’t|won’t)\s+(?:fix|fixed|resolve|resolved|solve|solved|close|closed)\b/i;

const RESOLUTION_VERB_RE =
  /\b(fix|fixed|fixes|fixing|bugfix|hotfix|resolve|resolved|resolves|resolving|solve|solved|solves|solving|close|closed|closes|closing|repair|repaired|repairs|patch|patched|patches|address|addressed|addresses|behebt|behoben|beheben|gefixt|fixt|löst|gelöst|lösen|schließt|geschlossen|repariert)\b/i;

const BROAD_ISSUE_SCOPE_RE =
  /\b(auto[\s-]?audit|autoaudit|all\s+open\s+issues|remaining\s+issues|audit\s+findings|audit\s+issues)\b/i;

const GENERATED_DIFF_EXCLUDES = [
  "PluribusDB/",
  "PluribusNavigation/Data/ExtractedNavMesh.lua",
  "package-lock.json",
];

const STOPWORDS = new Set([
  "the",
  "and",
  "for",
  "with",
  "from",
  "that",
  "this",
  "when",
  "into",
  "have",
  "has",
  "are",
  "was",
  "were",
  "not",
  "but",
  "fix",
  "fixed",
  "fixes",
  "resolve",
  "resolved",
  "resolves",
  "close",
  "closed",
  "closes",
  "issue",
  "issues",
  "bug",
  "bugs",
  "error",
  "errors",
  "file",
  "files",
  "lua",
  "update",
  "add",
  "remove",
  "check",
  "only",
  "also",
  "more",
  "after",
  "before",
]);

export function formatResolutionMarker(commitSha) {
  const shortSha = String(commitSha || "unknown").trim().slice(0, 7) || "unknown";
  return `<!-- ${RESOLUTION_CHECK_MARKER_PREFIX}${shortSha} -->`;
}

export function isBotOrSkipCommitMessage(message) {
  const trimmed = String(message || "").trim();
  if (!trimmed) return true;
  return SKIP_COMMIT_RE.test(trimmed);
}

/**
 * Extracts explicit GitHub issue numbers from commit messages:
 * - Single references: `#12`, `issue #4`, `issue 9`
 * - Lists: `#1, #2, #3`
 * - Ranges: `#1-#4`, `#1–#4`, `#1..#4`, `#1 to #4` (capped at span <= 25)
 */
export function extractExplicitIssueNumbers(text) {
  const src = String(text || "");
  if (!src) return [];

  const nums = new Set();

  // Ranges like #1-#4, #1 - #4, #1..#4, #1 to #4
  const rangeRe = /#(\d{1,6})\s*(?:-|–|—|\.\.|to)\s*#?(\d{1,6})\b/gi;
  let m;
  while ((m = rangeRe.exec(src)) !== null) {
    const start = Number(m[1]);
    const end = Number(m[2]);
    if (start > 0 && end >= start && end - start <= 25) {
      for (let n = start; n <= end; n++) nums.add(n);
    }
  }

  // Standard `#N` references (not preceded by a hex/word character like `abc#12` or CSS `#123456`)
  const hashRe = /(?:^|[\s([,:;/])#(\d{1,5})\b/g;
  while ((m = hashRe.exec(src)) !== null) {
    const n = Number(m[1]);
    if (n > 0) nums.add(n);
  }

  // Keyword-prefixed numbers without `#`, e.g. `issue 4`, `issues 1, 2`
  const kwRe = /\b(?:issue|issues)\s+#?(\d{1,5})\b/gi;
  while ((m = kwRe.exec(src)) !== null) {
    const n = Number(m[1]);
    if (n > 0) nums.add(n);
  }

  return Array.from(nums).sort((a, b) => a - b);
}

/**
 * Determines whether the pushed commit message(s) genuinely describe resolving
 * one or more issues (explicit `#N` + resolution phrasing, or resolution phrasing in prose).
 * Bot/release commits and commits without resolution intent return `hasIntent: false`.
 */
export function detectResolutionIntent(commitMessages) {
  const list = Array.isArray(commitMessages) ? commitMessages : [commitMessages];
  const filteredMessages = list
    .map((m) => String(m || "").trim())
    .filter((m) => m && !isBotOrSkipCommitMessage(m));

  if (filteredMessages.length === 0) {
    return {
      hasIntent: false,
      explicitIssueNumbers: [],
      hasBroadScope: false,
      matchedSignals: [],
      filteredMessages: [],
    };
  }

  const matchedSignals = new Set();
  const explicitSet = new Set();
  let hasBroadScope = false;

  for (const msg of filteredMessages) {
    // Strip any negated resolution clauses before testing for resolution verbs
    const sanitized = msg.replace(NEGATED_RESOLUTION_RE, " ");
    const verbMatch = sanitized.match(RESOLUTION_VERB_RE);
    if (verbMatch) {
      matchedSignals.add(verbMatch[1].toLowerCase());
      for (const n of extractExplicitIssueNumbers(sanitized)) {
        explicitSet.add(n);
      }
      if (BROAD_ISSUE_SCOPE_RE.test(sanitized)) {
        hasBroadScope = true;
      }
    }
  }

  return {
    hasIntent: matchedSignals.size > 0,
    explicitIssueNumbers: Array.from(explicitSet).sort((a, b) => a - b),
    hasBroadScope,
    matchedSignals: Array.from(matchedSignals),
    filteredMessages,
  };
}

function tokenize(text) {
  return String(text || "")
    .toLowerCase()
    .replace(/[^a-z0-9_]+/g, " ")
    .split(/\s+/)
    .filter((t) => t.length >= 3 && !STOPWORDS.has(t));
}

export function isRecentlyClosed(issue, nowMs = Date.now(), windowMinutes = 15) {
  if (!issue || issue.state !== "closed" || !issue.closed_at) return false;
  const closedMs = Date.parse(issue.closed_at);
  if (Number.isNaN(closedMs)) return false;
  const ageMs = nowMs - closedMs;
  return ageMs >= -60_000 && ageMs <= windowMinutes * 60_000;
}

/**
 * Selects candidate GitHub issues relevant to the push so we never send irrelevant
 * issues to Gemini or waste free-tier tokens.
 */
export function selectCandidateIssues(
  issues,
  { commitMessages = [], changedFiles = [], explicitIssueNumbers = [], hasBroadScope = false, maxCandidates = 15 } = {}
) {
  const validIssues = (Array.isArray(issues) ? issues : []).filter((i) => i && !i.pull_request);
  const explicitSet = new Set((explicitIssueNumbers || []).map((n) => Number(n)));

  const commitText = (Array.isArray(commitMessages) ? commitMessages : [commitMessages]).join("\n");
  const commitTokens = new Set(tokenize(commitText));
  const changedAddons = new Set();
  const changedFileStems = new Set();

  for (const f of changedFiles || []) {
    const norm = String(f || "").replace(/\\/g, "/");
    const parts = norm.split("/");
    if (parts[0] && /^Pluribus[A-Z]/.test(parts[0])) {
      changedAddons.add(parts[0].toLowerCase());
    }
    const base = path.posix.basename(norm, path.posix.extname(norm)).toLowerCase();
    if (base.length >= 3) changedFileStems.add(base);
  }

  const scored = [];
  for (const issue of validIssues) {
    const num = Number(issue.number);
    const isExplicit = explicitSet.has(num);

    // Closed issues are ONLY eligible if explicitly referenced in the commit message
    if (issue.state !== "open" && !isExplicit) continue;

    // If the commit explicitly named `#N` and does NOT have broad multi-issue scope,
    // strictly stick to the explicitly referenced issues unless the commit message itself
    // strongly names another open issue's module/title tokens.
    let score = 0;
    if (isExplicit) {
      score += 1000;
    } else {
      const titleLower = String(issue.title || "").toLowerCase();
      const bodyLower = String(issue.body || "").slice(0, 3000).toLowerCase();
      const labelsLower = (issue.labels || []).map((l) => String(l?.name || l || "").toLowerCase());
      const combined = `${titleLower}\n${bodyLower}\n${labelsLower.join(" ")}`;

      let commitOverlap = 0;
      for (const tok of commitTokens) {
        if (titleLower.includes(tok)) {
          commitOverlap += 3;
        } else if (combined.includes(tok)) {
          commitOverlap += 1;
        }
      }

      let fileOverlap = 0;
      for (const stem of changedFileStems) {
        if (titleLower.includes(stem) || bodyLower.includes(stem)) {
          fileOverlap += 4;
        }
      }
      for (const addon of changedAddons) {
        if (combined.includes(addon)) {
          fileOverlap += 2;
        }
      }

      if (hasBroadScope && labelsLower.includes("source:auto-audit")) {
        score += 10;
      }

      if (explicitSet.size > 0 && !hasBroadScope) {
        // Strict mode when explicit #N numbers were given: require strong commit-text overlap
        if (commitOverlap < 6) continue;
      } else {
        if (commitOverlap === 0 && fileOverlap === 0 && score === 0) continue;
      }

      score += commitOverlap + fileOverlap;
    }

    scored.push({ issue, score });
  }

  scored.sort((a, b) => b.score - a.score || a.issue.number - b.issue.number);
  return scored.slice(0, maxCandidates).map((x) => x.issue);
}

/**
 * Deterministic decision engine that converts Gemini's structured verdicts into concrete
 * GitHub actions (`close` or `comment_unresolved`), enforcing:
 * - Only act on issues where `claimedByCommit === true`
 * - Close ONLY when `resolved === true`, `confidence >= minConfidence`, and `ciPassed === true`
 * - Comment explaining why NOT closed whenever `claimedByCommit === true` and not fully verified
 * - Deduplicate comments per commit SHA using HTML marker
 */
export function decideIssueActions(
  verdicts,
  { issuesByNumber, ciPassed, commitSha, existingCommentsByIssue = {}, model = "", minConfidence = 70 } = {}
) {
  const actions = [];
  const shortSha = String(commitSha || "unknown").trim().slice(0, 7) || "unknown";
  const marker = formatResolutionMarker(shortSha);
  const seenIssues = new Set();

  for (const raw of Array.isArray(verdicts) ? verdicts : []) {
    const issueNumber = Number(raw?.issueNumber);
    if (!issueNumber || seenIssues.has(issueNumber)) continue;
    seenIssues.add(issueNumber);

    const issue =
      issuesByNumber instanceof Map ? issuesByNumber.get(issueNumber) : issuesByNumber?.[issueNumber];
    if (!issue || issue.pull_request) continue;

    // Strict rule: ONLY act if the commit message actually describes resolving THIS issue
    if (raw.claimedByCommit !== true) continue;

    // Deduplicate against prior runs for the same commit SHA
    const priorComments = existingCommentsByIssue[issueNumber] || [];
    if (priorComments.some((c) => String(c?.body || c || "").includes(marker))) {
      continue;
    }

    const confidence = Math.max(0, Math.min(100, Math.round(Number(raw.confidence) || 0)));
    const resolvedByCode = raw.resolved === true;
    const summary = String(raw.summary || "").trim();
    const missingReason = String(raw.missingReason || "").trim();
    const isFullySolved = resolvedByCode && confidence >= minConfidence && ciPassed === true;
    const modelNote = model ? ` · verified via \`${model}\`` : "";

    if (isFullySolved) {
      // If GitHub already auto-closed this issue on push, do not post redundant noise
      if (issue.state === "closed") continue;

      const reasonLine = summary || "The pushed changes address the issue and all CI checks passed.";
      const commentBody = [
        AGENT_MARKER,
        marker,
        `### Verified Resolved by \`${shortSha}\``,
        "",
        reasonLine,
        "",
        `<sub>All CI quality gate checks passed on \`${shortSha}\`${modelNote}. Marking this issue as completed.</sub>`,
      ].join("\n");

      actions.push({
        action: "close",
        issueNumber,
        confidence,
        commentBody,
      });
      continue;
    }

    // Not resolved (or CI failed / low confidence) -> leave open & comment clearly why not
    const reasons = [];
    if (!ciPassed) {
      reasons.push(
        `CI quality gate checks **failed** on commit \`${shortSha}\`, so this issue cannot be marked resolved yet.`
      );
    }
    if (!resolvedByCode) {
      reasons.push(
        missingReason ||
          summary ||
          "The pushed diff does not appear to fully satisfy the issue requirements."
      );
    } else if (confidence < minConfidence) {
      reasons.push(
        missingReason ||
          summary ||
          `Verification confidence was too low (${confidence}% < ${minConfidence}%) to confirm the issue is fully solved.`
      );
    } else if (!ciPassed && summary) {
      reasons.push(`Code assessment: ${summary}`);
    }

    const closedNote =
      issue.state === "closed"
        ? "\n\n> **Note:** GitHub auto-closed this issue from the commit keyword, but automated push verification did not confirm full resolution."
        : "";

    const commentBody = [
      AGENT_MARKER,
      marker,
      `### Issue Not Confirmed Resolved by \`${shortSha}\``,
      "",
      `Commit \`${shortSha}\` described resolving this issue, but it was **not** marked resolved for the following reason(s):`,
      "",
      ...reasons.map((r) => `- ${r}`),
      closedNote,
      "",
      `<sub>CI Status: ${ciPassed ? "Passed" : "Failed"} · Confidence: ${confidence}%${modelNote}</sub>`,
    ]
      .filter((line, idx, arr) => !(line === "" && arr[idx - 1] === ""))
      .join("\n");

    actions.push({
      action: "comment_unresolved",
      issueNumber,
      confidence,
      commentBody,
    });
  }

  return actions;
}

function extractFileDiffSection(diffText, targetFile) {
  const norm = String(targetFile || "").replace(/\\/g, "/");
  if (!norm || !diffText) return "";
  const escaped = norm.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const re = new RegExp(`diff --git a/${escaped} b/${escaped}[\\s\\S]*?(?=\\ndiff --git |$)`);
  const m = String(diffText).match(re);
  return m ? m[0] : "";
}

function extractCodeEvidenceLines(issueBody) {
  const m = String(issueBody || "").match(/###\s*Code Evidence[\s\S]*?```[a-zA-Z0-9_-]*\n([\s\S]*?)```/i);
  if (!m) return [];
  return m[1]
    .split(/\r?\n/)
    .map((l) => l.replace(/^\s*\d+\s*[:|]\s*/, "").trim())
    .filter((l) => l.length >= 12 && !l.startsWith("--"));
}

/**
 * Zero-AI deterministic resolution evaluator.
 * Resolves explicit `#N` candidates with 0 Gemini tokens when:
 *  1. CI failed -> deterministically posts unresolved comment (never closes without passing CI), OR
 *  2. CI passed AND issue is an auto-audit / static-rule issue whose target file was changed in diff,
 *     its buggy code evidence was removed/modified in the diff, and any referenced static rule now passes.
 * Remaining ambiguous candidates are returned for Gemini Flash-Lite fallback.
 */
export function evaluateDeterministicResolution(
  candidates,
  {
    changedFiles = [],
    diffText = "",
    ciPassed = true,
    explicitIssueNumbers = [],
    commitSha = "",
    existingCommentsByIssue = {},
    repoRoot = "",
  } = {}
) {
  const explicitSet = new Set((explicitIssueNumbers || []).map(Number));
  const changedSet = new Set((changedFiles || []).map((f) => String(f).replace(/\\/g, "/")));
  const issuesByNumber = new Map((candidates || []).map((i) => [Number(i.number), i]));
  const deterministicVerdicts = [];
  const remainingCandidates = [];

  for (const issue of candidates || []) {
    const num = Number(issue.number);
    const isExplicit = explicitSet.has(num);

    // Case 1 (0 AI): CI failed on an explicitly referenced issue -> never close, comment immediately
    if (!ciPassed && isExplicit) {
      deterministicVerdicts.push({
        issueNumber: num,
        claimedByCommit: true,
        resolved: false,
        confidence: 100,
        summary: "CI quality gate failed on this push.",
        missingReason: "",
      });
      continue;
    }

    // Case 2 (0 AI): CI passed on an explicit auto-audit or static-rule issue with verifiable diff evidence
    if (ciPassed && isExplicit) {
      const body = String(issue.body || "");
      const targetMatch = body.match(/Target File:\**\s*`([^`]+)`/i);
      const targetFile = targetMatch ? targetMatch[1].replace(/\\/g, "/") : "";
      const staticRuleMatch = body.match(/<!--\s*pluribus-static-rule:([a-z0-9_]+)\s*-->/i);
      const staticRuleId = staticRuleMatch ? staticRuleMatch[1] : "";

      if (targetFile && changedSet.has(targetFile)) {
        // If tied to a deterministic static rule, re-run that exact rule on the updated file
        let staticRuleCleared = false;
        if (staticRuleId && repoRoot) {
          const absTarget = path.join(repoRoot, targetFile);
          if (fs.existsSync(absTarget)) {
            const updatedAudit = auditLuaSource(fs.readFileSync(absTarget, "utf8"), targetFile);
            staticRuleCleared = !(updatedAudit.findings || []).some((f) => f.ruleId === staticRuleId);
          }
        }

        const fileDiff = extractFileDiffSection(diffText, targetFile);
        const removedDiffLines = fileDiff
          .split(/\r?\n/)
          .filter((l) => l.startsWith("-") && !l.startsWith("---"))
          .map((l) => l.slice(1).trim())
          .filter(Boolean);
        const evidenceLines = extractCodeEvidenceLines(body);
        const evidenceRemoved =
          evidenceLines.length > 0 &&
          evidenceLines.some((ev) => removedDiffLines.some((rm) => rm.includes(ev) || ev.includes(rm)));

        if (staticRuleCleared || evidenceRemoved) {
          const detail = staticRuleCleared
            ? `Static rule \`${staticRuleId}\` now passes with 0 violations on \`${targetFile}\` and all CI checks passed.`
            : `Updated \`${targetFile}\` replaces the reported code evidence in the unified diff and all CI checks passed.`;
          deterministicVerdicts.push({
            issueNumber: num,
            claimedByCommit: true,
            resolved: true,
            confidence: 95,
            summary: detail,
            missingReason: "",
          });
          continue;
        }
      }
    }

    remainingCandidates.push(issue);
  }

  const deterministicActions =
    deterministicVerdicts.length > 0
      ? decideIssueActions(deterministicVerdicts, {
          issuesByNumber,
          ciPassed,
          commitSha,
          existingCommentsByIssue,
          model: ciPassed ? "deterministic-diff-verifier" : "deterministic-ci-gate",
        })
      : [];

  return {
    deterministicActions,
    remainingCandidates,
    deterministicVerdicts,
  };
}

export function buildResolutionVerificationPrompt({
  commitMessages,
  changedFiles,
  diffText,
  ciPassed,
  explicitIssueNumbers = [],
  candidateIssues = [],
  commentsByIssue = {},
}) {
  const commitsBlock = (commitMessages || [])
    .map((m, i) => `Commit ${i + 1}:\n${String(m || "").slice(0, 1500)}`)
    .join("\n\n---\n\n");

  const issuesBlock = candidateIssues
    .map((issue) => {
      const labels = (issue.labels || []).map((l) => l?.name || l).filter(Boolean).join(", ");
      const recentComments = (commentsByIssue[issue.number] || [])
        .filter((c) => !String(c?.body || "").includes(AGENT_MARKER))
        .slice(-3)
        .map((c) => `  - [${c.user?.login || "user"}]: ${String(c.body || "").slice(0, 400)}`)
        .join("\n");

      return [
        `### Issue #${issue.number} [${issue.state}] — ${issue.title}`,
        labels ? `Labels: ${labels}` : "",
        `Body:\n${String(issue.body || "(empty)").slice(0, 2200)}`,
        recentComments ? `Recent human comments:\n${recentComments}` : "",
      ]
        .filter(Boolean)
        .join("\n");
    })
    .join("\n\n===\n\n");

  return [
    `CI Verification Result for this push: ${ciPassed ? "PASSED (all CurseForge, WoW 1.60.1 simulator, and unit tests succeeded)" : "FAILED (one or more CI checks failed)"}`,
    explicitIssueNumbers.length > 0
      ? `Explicit issue numbers referenced in commit message(s): ${explicitIssueNumbers.map((n) => `#${n}`).join(", ")}`
      : "Explicit issue numbers referenced in commit message(s): (none — match only if the commit message prose specifically describes resolving the issue)",
    "",
    "## Pushed Commit Message(s)",
    commitsBlock || "(none)",
    "",
    `## Changed Files (${(changedFiles || []).length})`,
    (changedFiles || []).slice(0, 80).join("\n") || "(none)",
    "",
    "## Unified Git Diff (truncated to fit budget)",
    String(diffText || "(empty diff)").slice(0, 32_000),
    "",
    `## Candidate Issues (${candidateIssues.length})`,
    issuesBlock,
  ].join("\n");
}

export function parseGitLogRecords(rawOutput) {
  return String(rawOutput || "")
    .split("\x1e")
    .map((rec) => rec.trim())
    .filter(Boolean)
    .map((rec) => {
      const sepIdx = rec.indexOf("\x1f");
      if (sepIdx === -1) return { sha: "", message: rec.trim() };
      return {
        sha: rec.slice(0, sepIdx).trim(),
        message: rec.slice(sepIdx + 1).trim(),
      };
    })
    .filter((r) => r.message);
}

function runGit(args, cwd) {
  try {
    return execFileSync("git", args, {
      cwd,
      encoding: "utf8",
      maxBuffer: 20 * 1024 * 1024,
      stdio: ["ignore", "pipe", "pipe"],
    });
  } catch {
    return "";
  }
}

function isValidCommitRef(ref, cwd) {
  const clean = String(ref || "").trim();
  if (!clean || /^0+$/.test(clean)) return false;
  try {
    execFileSync("git", ["cat-file", "-e", `${clean}^{commit}`], {
      cwd,
      stdio: "ignore",
    });
    return true;
  } catch {
    return false;
  }
}

export function collectPushContext({
  repoRoot = process.cwd(),
  beforeSha = process.env.PUSH_BEFORE || "",
  afterSha = process.env.PUSH_AFTER || process.env.GITHUB_SHA || "HEAD",
  commitMessageOverride = process.env.COMMIT_MESSAGE || "",
} = {}) {
  const after = String(afterSha || "HEAD").trim() || "HEAD";
  const hasRange = isValidCommitRef(beforeSha, repoRoot) && isValidCommitRef(after, repoRoot);

  let commits = [];
  if (hasRange) {
    const raw = runGit(["log", "--format=%H%x1f%B%x1e", `${beforeSha}..${after}`], repoRoot);
    commits = parseGitLogRecords(raw);
  }
  if (commits.length === 0) {
    const raw = runGit(["log", "-1", "--format=%H%x1f%B%x1e", after], repoRoot);
    commits = parseGitLogRecords(raw);
  }
  if (commits.length === 0 && commitMessageOverride) {
    commits = [{ sha: after, message: commitMessageOverride }];
  }

  const headSha = commits[0]?.sha || after;

  let changedFilesRaw = "";
  let diffText = "";
  const pathspecExcludes = GENERATED_DIFF_EXCLUDES.map((p) => `:(exclude)${p}`);

  if (hasRange) {
    changedFilesRaw = runGit(["diff", "--name-only", `${beforeSha}..${after}`], repoRoot);
    diffText = runGit(["diff", "--unified=3", `${beforeSha}..${after}`, "--", ".", ...pathspecExcludes], repoRoot);
  } else {
    changedFilesRaw = runGit(["diff-tree", "--no-commit-id", "--name-only", "-r", after], repoRoot);
    diffText = runGit(["show", "--format=", "--unified=3", after, "--", ".", ...pathspecExcludes], repoRoot);
  }

  const changedFiles = changedFilesRaw
    .split(/\r?\n/)
    .map((s) => s.trim())
    .filter(Boolean);

  return {
    headSha,
    commits,
    commitMessages: commits.map((c) => c.message),
    changedFiles,
    diffText,
  };
}

function writeGitHubOutput(pairs) {
  const outPath = process.env.GITHUB_OUTPUT;
  if (!outPath) return;
  const lines = Object.entries(pairs).map(([k, v]) => `${k}=${v}`);
  fs.appendFileSync(outPath, lines.join("\n") + "\n", "utf8");
}

function appendSummary(md) {
  if (process.env.GITHUB_STEP_SUMMARY) {
    fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY, md + "\n\n", "utf8");
  }
}

async function runCheckIntentMode(repoRoot) {
  const ctx = collectPushContext({ repoRoot });
  const intent = detectResolutionIntent(ctx.commitMessages);
  console.log(
    `[IssueResolution] Pre-check: hasIntent=${intent.hasIntent}, signals=[${intent.matchedSignals.join(", ")}], explicit=[${intent.explicitIssueNumbers.map((n) => `#${n}`).join(", ")}]`
  );
  writeGitHubOutput({
    has_intent: intent.hasIntent ? "true" : "false",
    explicit_issues: intent.explicitIssueNumbers.join(","),
  });
}

async function runVerification(repoRoot) {
  const ctx = collectPushContext({ repoRoot });
  const intent = detectResolutionIntent(ctx.commitMessages);

  if (!intent.hasIntent) {
    console.log("[IssueResolution] Commit message(s) do not describe resolving any issue; skipping (0 API calls).");
    return;
  }

  const ciPassed = String(process.env.CI_PASSED || "true").toLowerCase() === "true";
  const budgetFile = process.env.BUDGET_STATE_FILE || path.resolve(".ai-state/budget.json");

  const { getModelCatalog, loadBudgetState, saveBudgetState, formatBudgetMarkdown } = await import("./budget.mjs");
  const { hasConfiguredAiProvider, isTransientUnavailableError } = await import("./gemini-client.mjs");
  const { createGitHubClient } = await import("./github-api.mjs");

  const catalog = getModelCatalog(process.env);
  const budgetState = loadBudgetState(budgetFile, new Date(), catalog);
  const gh = createGitHubClient();

  try {
    const openIssues = (await gh.listOpenIssues()).filter((i) => !i.pull_request);
    const allIssues = [...openIssues];
    const openNums = new Set(openIssues.map((i) => i.number));

    // Also inspect explicitly referenced `#N` issues in case GitHub just auto-closed them on push
    const nowMs = Date.now();
    for (const num of intent.explicitIssueNumbers) {
      if (openNums.has(num)) continue;
      try {
        const fetched = await gh.getIssue(num);
        if (fetched && !fetched.pull_request && isRecentlyClosed(fetched, nowMs, 15)) {
          allIssues.push(fetched);
        }
      } catch {
        // Ignore nonexistent or inaccessible issue numbers
      }
    }

    const candidates = selectCandidateIssues(allIssues, {
      commitMessages: intent.filteredMessages,
      changedFiles: ctx.changedFiles,
      explicitIssueNumbers: intent.explicitIssueNumbers,
      hasBroadScope: intent.hasBroadScope,
    });

    if (candidates.length === 0) {
      console.log("[IssueResolution] No matching open issues found for this push; skipping Gemini call.");
      return;
    }

    const commentsByIssue = {};
    for (const issue of candidates) {
      try {
        commentsByIssue[issue.number] = await gh.listIssueComments(issue.number);
      } catch {
        commentsByIssue[issue.number] = [];
      }
    }

    // Step 1: Zero-AI deterministic resolution check before touching Gemini
    const det = evaluateDeterministicResolution(candidates, {
      changedFiles: ctx.changedFiles,
      diffText: ctx.diffText,
      ciPassed,
      explicitIssueNumbers: intent.explicitIssueNumbers,
      commitSha: ctx.headSha,
      existingCommentsByIssue: commentsByIssue,
      repoRoot,
    });

    let actions = [...det.deterministicActions];
    let usedAiModel = "none (0 AI tokens)";

    // Step 2: Only invoke AI (local Qwen 3.5 or Gemini) for ambiguous candidates not deterministically decided
    if (det.remainingCandidates.length > 0 && !hasConfiguredAiProvider(process.env)) {
      console.log("[IssueResolution] No AI provider configured (neither LOCAL_AI_BASE_URL nor GEMINI_API_KEY); skipping ambiguous candidates.");
    } else if (det.remainingCandidates.length > 0) {
      const { Type } = await import("@google/genai");
      const { createGeminiClient, generateWithBudget } = await import("./gemini-client.mjs");

      const VERDICT_SCHEMA = {
        type: Type.OBJECT,
        properties: {
          verdicts: {
            type: Type.ARRAY,
            items: {
              type: Type.OBJECT,
              properties: {
                issueNumber: { type: Type.INTEGER, description: "Exact GitHub issue number from the Candidate Issues list." },
                claimedByCommit: {
                  type: Type.BOOLEAN,
                  description: "True ONLY if the pushed commit message(s) explicitly or clearly describe resolving THIS specific issue.",
                },
                resolved: {
                  type: Type.BOOLEAN,
                  description: "True ONLY if the git diff genuinely and completely fixes the root cause / satisfies the issue requirements.",
                },
                confidence: { type: Type.INTEGER, description: "Confidence from 0 to 100 in the resolved verdict." },
                summary: { type: Type.STRING, description: "1-2 concise sentences explaining what the diff did relative to this issue." },
                missingReason: {
                  type: Type.STRING,
                  description: "Specific explanation of WHY the issue is not solved yet when claimedByCommit=true and resolved=false.",
                },
              },
              required: ["issueNumber", "claimedByCommit", "resolved", "confidence", "summary", "missingReason"],
            },
          },
        },
        required: ["verdicts"],
      };

      const prompt = buildResolutionVerificationPrompt({
        commitMessages: intent.filteredMessages,
        changedFiles: ctx.changedFiles,
        diffText: ctx.diffText,
        ciPassed,
        explicitIssueNumbers: intent.explicitIssueNumbers,
        candidateIssues: det.remainingCandidates,
        commentsByIssue,
      });

      const systemInstruction = [
        "You are the strict push-verification reviewer for the Pluribus WoW Addon Suite (Warcraft Forever 1.60.1, Interface 16001, Lua 5.1).",
        "Your job is ONLY to evaluate whether pushed commits actually resolved open GitHub issues — NEVER propose automated patching bots.",
        "CRITICAL RULE 1: Set `claimedByCommit: true` ONLY for issues that the commit message(s) actually describe resolving (by explicit `#number`, by naming the auto-audit finding/batch, or by specifically describing the exact bug/feature fixed). If the commit message does NOT describe resolving a candidate issue, you MUST set `claimedByCommit: false`.",
        "CRITICAL RULE 2: Set `resolved: true` ONLY when the unified git diff concretely and completely resolves the issue's root cause and acceptance criteria. If a fix is incomplete, misses an edge case, only partially addresses a multi-part issue, or touches unrelated code, set `resolved: false` and explain specifically WHY in `missingReason`.",
        "Be concise, factual, and cite exact filenames/functions from the diff.",
      ].join(" ");

      const ai = createGeminiClient();
      const res = await generateWithBudget({
        ai,
        budgetState,
        task: "verify_resolution",
        priority: "medium",
        complexity: 2,
        systemInstruction,
        contents: prompt,
        responseSchema: VERDICT_SCHEMA,
      });
      usedAiModel = res.model;

      const issuesByNumber = new Map(det.remainingCandidates.map((i) => [Number(i.number), i]));
      const aiActions = decideIssueActions(res.parsed?.verdicts || [], {
        issuesByNumber,
        ciPassed,
        commitSha: ctx.headSha,
        existingCommentsByIssue: commentsByIssue,
        model: res.model,
      });
      actions = [...actions, ...aiActions];
    } else {
      console.log(
        `[IssueResolution] All ${candidates.length} candidate(s) resolved deterministically (0 AI tokens); skipping Gemini call.`
      );
    }

    const closedList = [];
    const commentedList = [];

    for (const act of actions) {
      await gh.addComment(act.issueNumber, act.commentBody);
      if (act.action === "close") {
        await gh.closeIssue(act.issueNumber, "completed");
        await gh.removeLabel(act.issueNumber, "status:needs-info");
        await gh.removeLabel(act.issueNumber, "status:triaged");
        closedList.push(`#${act.issueNumber}`);
        console.log(`[IssueResolution] Closed #${act.issueNumber} as completed.`);
      } else {
        commentedList.push(`#${act.issueNumber}`);
        console.log(`[IssueResolution] Left #${act.issueNumber} open and posted explanation comment.`);
      }
    }

    if (actions.length === 0) {
      console.log("[IssueResolution] No issues matched commit resolution claims or already verified for this commit.");
    }

    appendSummary(
      [
        `### Push Issue Resolution Check (\`${String(ctx.headSha).slice(0, 7)}\`)`,
        `- **CI Status**: ${ciPassed ? "Passed" : "Failed"}`,
        `- **Candidates Checked**: ${candidates.map((c) => `#${c.number}`).join(", ")} (Deterministic: ${det.deterministicVerdicts.length}, AI fallback: ${det.remainingCandidates.length} via \`${usedAiModel}\`)`,
        `- **Closed as Resolved**: ${closedList.length ? closedList.join(", ") : "None"}`,
        `- **Commented (Not Solved)**: ${commentedList.length ? commentedList.join(", ") : "None"}`,
        "",
        formatBudgetMarkdown(budgetState, new Date(), catalog),
      ].join("\n")
    );
  } catch (err) {
    if (err?.code === "BUDGET_EXHAUSTED") {
      console.log("[IssueResolution] Daily free-tier quota exhausted; skipping issue resolution check cleanly.");
      appendSummary(
        `### Push Issue Resolution Check: Deferred (Daily Free Quota Exhausted)\n${formatBudgetMarkdown(budgetState, new Date(), catalog)}`
      );
      return;
    }
    if (isTransientUnavailableError(err)) {
      console.warn(`[IssueResolution] Gemini API temporarily unavailable (503/high demand): ${err.message}; exiting cleanly.`);
      appendSummary(
        `### Push Issue Resolution Check: Deferred (Gemini API Temporarily Unavailable / 503)\n${formatBudgetMarkdown(budgetState, new Date(), catalog)}`
      );
      return;
    }
    throw err;
  } finally {
    budgetState.runsToday = (budgetState.runsToday || 0) + 1;
    saveBudgetState(budgetFile, budgetState, new Date());
  }
}

async function main() {
  const repoRoot = path.resolve(process.env.REPO_ROOT || process.cwd());
  if (process.argv.includes("--check-intent")) {
    await runCheckIntentMode(repoRoot);
    return;
  }
  await runVerification(repoRoot);
}

const isMainModule =
  process.argv[1] && path.resolve(process.argv[1]) === path.resolve(fileURLToPath(import.meta.url));

if (isMainModule) {
  main().catch((err) => {
    console.error("[IssueResolution Fatal]", err);
    process.exit(1);
  });
}
