#!/usr/bin/env node
/**
 * Automated CI / WoW Simulator / CurseForge Compliance Failure Reporter
 *
 * - On test failure on `main` (or manual dispatch):
 *     1. Parses failing logs to detect affected Pluribus* addon labels & root-cause excerpts.
 *     2. Deduplicates against existing open `source:ci-failure` issues (updates existing issue
 *        instead of creating spam duplicates).
 *     3. Labels the issue with `type:bug`, `priority:critical`, `status:triaged`,
 *        `source:ci-failure`, and detected `addon:*` labels for maintainer investigation.
 * - On green CI pass on `main` (`--pass`):
 *     Automatically closes any open `source:ci-failure` issues once tests are green again.
 */
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { createGitHubClient } from "./github-api.mjs";
import { ADDON_DIRS } from "./lua-validator.mjs";
import {
  analyzeFindingTestCoverage,
  formatTestCoverageGapMarkdown,
} from "../../tools/wow-simulator/test_coverage_analyzer.mjs";

const __filename = fileURLToPath(import.meta.url);
const REPO_ROOT = path.resolve(path.dirname(__filename), "../..");
export const CI_ISSUE_MARKER = "<!-- pluribus-ci-failure -->";

export function detectAffectedAddonsFromLogs(logText) {
  const found = [];
  const text = String(logText || "");
  for (const addon of ADDON_DIRS) {
    if (new RegExp(`\\b${addon}\\b`, "i").test(text)) {
      found.push(addon);
    }
  }
  return found;
}

export function detectAffectedFilesFromLogs(logText) {
  const files = new Set();
  const re = /\b(Pluribus[A-Za-z0-9_]+\/[A-Za-z0-9_./-]+\.lua)\b/g;
  let m;
  while ((m = re.exec(String(logText || ""))) !== null) {
    files.add(m[1]);
  }
  return [...files];
}

export function buildFailureIssuePayload({
  failedChecks = [],
  logExcerpts = {},
  sha = "",
  refName = "main",
  workflowName = "CI Quality Gate",
  runUrl = "",
  repoRoot = REPO_ROOT,
} = {}) {
  const checksLabel = failedChecks.join(", ") || "Automated Tests";
  const combinedLogs = Object.values(logExcerpts).join("\n");
  const affectedAddons = detectAffectedAddonsFromLogs(combinedLogs);
  const affectedFiles = detectAffectedFilesFromLogs(combinedLogs);

  const shortSha = sha ? sha.slice(0, 7) : "unknown";
  const title = `[CI Failure] ${checksLabel} failed on ${refName} (${shortSha})`;

  const sections = [
    CI_ISSUE_MARKER,
    `Automated verification failed in **${workflowName}** on branch \`${refName}\` (commit \`${shortSha}\`).`,
    runUrl ? `- **Workflow Run:** ${runUrl}` : null,
    `- **Failed Check(s):** ${failedChecks.map((c) => `\`${c}\``).join(", ")}`,
    affectedAddons.length ? `- **Detected Addon(s):** ${affectedAddons.map((a) => `\`${a}\``).join(", ")}` : null,
    affectedFiles.length ? `- **Detected File(s):** ${affectedFiles.slice(0, 5).map((f) => `\`${f}\``).join(", ")}` : null,
    "",
    "### Failure Output",
  ].filter((line) => line !== null);

  for (const [name, content] of Object.entries(logExcerpts)) {
    const trimmed = String(content || "").trim().slice(-3200);
    if (!trimmed) continue;
    sections.push(`#### ${name}`, "```text", trimmed, "```", "");
  }

  let coverageAnalysis = null;
  if (affectedFiles.length > 0) {
    try {
      coverageAnalysis = analyzeFindingTestCoverage(
        {
          file: affectedFiles[0],
          type: "bug",
          title,
          description: combinedLogs.slice(0, 1200),
          evidence: combinedLogs.slice(0, 800),
        },
        { repoRoot }
      );
      sections.push(formatTestCoverageGapMarkdown(coverageAnalysis), "");
    } catch {
      // Non-fatal
    }
  }

  sections.push(
    "### Expected Resolution",
    "Fix the failing WoW 1.60.1 simulator error, CurseForge compliance violation, or unit test failure so `npm run test:curseforge`, `npm run test:wow`, and `npm test` all pass cleanly. Once passing on `main`, CurseForge deployment will resume automatically and this issue will close."
  );

  const labels = [
    "type:bug",
    "priority:critical",
    "complexity:3",
    "status:triaged",
    "source:ci-failure",
    ...affectedAddons.map((a) => `addon:${a}`),
  ];

  return { title, body: sections.join("\n"), labels, affectedAddons, affectedFiles, coverageAnalysis };
}

function readLogIfExists(filePath) {
  if (!filePath || !fs.existsSync(filePath)) return "";
  return fs.readFileSync(filePath, "utf8");
}

async function ensureCiLabels(gh, labels) {
  const palette = {
    "type:bug": ["d73a4a", "Bug or runtime error"],
    "priority:critical": ["b60205", "Critical crash, taint, or CI blocker"],
    "complexity:3": ["fbca04", "Standard complexity"],
    "status:triaged": ["1d76db", "Triaged with labels and ready for maintainer review"],
    "source:ci-failure": ["e99695", "Auto-created from failed CI / WoW simulator check"],
  };
  for (const lbl of labels) {
    const [color, desc] = palette[lbl] || ["1d76db", `Pluribus addon label ${lbl}`];
    await gh.ensureLabel(lbl, color, desc);
  }
}

async function main() {
  const args = process.argv.slice(2);
  const isPass = args.includes("--pass");
  const sha = process.env.GITHUB_SHA || "";
  const refName = process.env.GITHUB_REF_NAME || "main";
  const workflowName = process.env.GITHUB_WORKFLOW || "CI Quality Gate";
  const serverUrl = process.env.GITHUB_SERVER_URL || "https://github.com";
  const repo = process.env.GITHUB_REPOSITORY || "";
  const runId = process.env.GITHUB_RUN_ID || "";
  const runUrl = repo && runId ? `${serverUrl}/${repo}/actions/runs/${runId}` : "";

  const gh = createGitHubClient();
  const openIssues = await gh.listOpenIssues();
  const existingCiIssues = (openIssues || []).filter((iss) => {
    if (!iss || iss.pull_request) return false;
    const hasLabel = (iss.labels || []).some((l) => (typeof l === "string" ? l : l.name) === "source:ci-failure");
    const hasMarker = String(iss.body || "").includes(CI_ISSUE_MARKER);
    return hasLabel || hasMarker;
  });

  if (isPass) {
    for (const iss of existingCiIssues) {
      await gh.addComment(
        iss.number,
        `${CI_ISSUE_MARKER}\nAll checks (**CurseForge Compliance**, **WoW 1.60.1 API Simulator**, and **Unit Tests**) are now passing on \`${refName}\` (\`${sha.slice(0, 7)}\`). Closing automatically.${runUrl ? `\n\nRun: ${runUrl}` : ""}`
      );
      await gh.removeLabel(iss.number, "status:ready-for-ai");
      await gh.removeLabel(iss.number, "status:ai-in-progress");
      await gh.closeIssue(iss.number, "completed");
      console.log(`[CI-Report] Closed resolved CI failure issue #${iss.number}`);
    }
    return;
  }

  const failedChecks = [];
  const logExcerpts = {};
  const checkSpecs = [
    ["CurseForge Compliance Audit", process.env.CF_OUTCOME, process.env.CF_LOG_FILE],
    ["WoW 1.60.1 API Simulator", process.env.WOW_OUTCOME, process.env.WOW_LOG_FILE],
    ["Unit & Integration Tests", process.env.UNIT_OUTCOME, process.env.UNIT_LOG_FILE],
  ];

  for (const [label, outcome, logFile] of checkSpecs) {
    if (outcome && outcome !== "success" && outcome !== "skipped") {
      failedChecks.push(label);
      const txt = readLogIfExists(logFile);
      if (txt) logExcerpts[label] = txt;
    }
  }

  if (failedChecks.length === 0) {
    console.log("[CI-Report] No failed checks detected; nothing to report.");
    return;
  }

  const payload = buildFailureIssuePayload({
    failedChecks,
    logExcerpts,
    sha,
    refName,
    workflowName,
    runUrl,
  });

  await ensureCiLabels(gh, payload.labels);

  const existing = existingCiIssues[0] || null;
  if (existing) {
    const shortSha = sha ? sha.slice(0, 7) : "";
    if (shortSha && String(existing.body || "").includes(shortSha)) {
      console.log(`[CI-Report] CI failure issue #${existing.number} already tracks commit ${shortSha}; skipping duplicate comment.`);
      return;
    }
    await gh.addComment(existing.number, `### Updated Failure on \`${shortSha || "unknown"}\`\n\n${payload.body}`);
    await gh.addLabels(existing.number, payload.labels);
    console.log(`[CI-Report] Updated existing CI failure issue #${existing.number}`);
  } else {
    const created = await gh.createIssue(payload.title, payload.body, payload.labels);
    console.log(`[CI-Report] Created CI failure issue #${created.number}: ${payload.title}`);
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === __filename) {
  main().catch((err) => {
    console.error(`[CI-Report] Error: ${err.message}`);
    process.exit(1);
  });
}
