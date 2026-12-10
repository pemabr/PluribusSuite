import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

import {
  DEFAULT_MODEL_CATALOG,
  createEmptyBudgetState,
  normalizeBudgetState,
  getPacificDayKey,
  getHoursUntilPacificMidnight,
  getRemainingBudget,
  canSpend,
  recordUsage,
  recordRateLimit,
  shouldRunEndOfDaySweep,
  formatBudgetMarkdown,
} from "./budget.mjs";
import { selectModelRoute, THINKING_LEVELS } from "./router.mjs";
import {
  isAllowedEditPath,
  validateLuaSource,
  validateAllAddonTocs,
} from "./lua-validator.mjs";
import {
  getMaxOutputTokensForTask,
  isTransientUnavailableError,
  parseModelJson,
} from "./gemini-client.mjs";
import {
  bumpSemver,
  compareSemver,
  computeNextVersion,
  chooseBumpTypeFromLabels,
  chooseReleaseChannel,
  detectChannelFromTag,
  bumpAllAddonVersions,
} from "./version.mjs";
import {
  extractExplicitIssueNumbers,
  detectResolutionIntent,
  selectCandidateIssues,
  decideIssueActions,
  evaluateDeterministicResolution,
  formatResolutionMarker,
  isRecentlyClosed,
  parseGitLogRecords,
} from "./verify-issue-resolution.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, "../..");

test("Pacific Time midnight rollover archives history, resets daily counters, and keeps free-tier-only state", () => {
  const day1 = new Date("2026-12-02T20:00:00Z"); // 12:00 PST on Dec 2
  const day2 = new Date("2026-12-03T09:00:00Z"); // 01:00 PST on Dec 3

  assert.equal(getPacificDayKey(day1), "2026-12-02");
  assert.equal(getPacificDayKey(day2), "2026-12-03");
  assert.ok(getHoursUntilPacificMidnight(day1) > 11 && getHoursUntilPacificMidnight(day1) < 13);

  const st = createEmptyBudgetState(day1, DEFAULT_MODEL_CATALOG);
  assert.equal("paidModels" in st, false);
  recordUsage(st, "gemini-4-hydrogen", { promptTokenCount: 5000, candidatesTokenCount: 1500, totalTokenCount: 6500 }, day1);
  st.auditRunsToday = 2;

  const rolled = normalizeBudgetState(st, day2, DEFAULT_MODEL_CATALOG);
  assert.equal(rolled.pacificDay, "2026-12-03");
  assert.equal(rolled.models["gemini-4-hydrogen"].requestsToday, 0);
  assert.equal(rolled.models["gemini-4-hydrogen"].totalTokensToday, 0);
  assert.equal(rolled.auditRunsToday, 0);
  assert.equal(rolled.history.length, 1);
  assert.equal(rolled.history[0].auditRuns, 2);
  assert.equal("paidModels" in rolled, false);
});

test("Budget tracker accounts exact tokens, minute cooldowns, and daily exhaustion calibration", () => {
  const now = new Date("2026-12-02T18:00:00Z");
  const st = createEmptyBudgetState(now, DEFAULT_MODEL_CATALOG);

  recordUsage(st, "gemini-3.1-flash-lite", { promptTokenCount: 3000, candidatesTokenCount: 800, totalTokenCount: 3800 }, now);
  const rem = getRemainingBudget(st, "gemini-3.1-flash-lite", now);
  assert.equal(rem.rpdUsed, 1);
  assert.equal(rem.rpdRemaining, DEFAULT_MODEL_CATALOG["gemini-3.1-flash-lite"].rpd - 1);
  assert.equal(rem.tpdUsed, 3800);
  assert.equal(canSpend(st, "gemini-3.1-flash-lite", 4000, now).ok, true);

  // Minute burst 429 puts model on short cooldown without exhausting day
  const rlMin = recordRateLimit(st, "gemini-3.1-flash-lite", "429 RESOURCE_EXHAUSTED requests per minute", 45, now);
  assert.equal(rlMin.kind, "minute_cooldown");
  assert.equal(canSpend(st, "gemini-3.1-flash-lite", 4000, now).reason, "cooldown");

  // Daily 429 calibrates observedDailyCap and marks dailyExhausted
  recordUsage(st, "gemini-4-hydrogen", { totalTokenCount: 10000 }, now);
  const rlDay = recordRateLimit(st, "gemini-4-hydrogen", "Quota exceeded for metric GenerateRequestsPerDay", null, now);
  assert.equal(rlDay.kind, "daily_exhausted");
  assert.equal(getRemainingBudget(st, "gemini-4-hydrogen", now).dailyExhausted, true);
  assert.equal(st.models["gemini-4-hydrogen"].observedDailyCap, 1);

  const md = formatBudgetMarkdown(st, now);
  assert.match(md, /Gemini Free-Tier Budget Status/);
  assert.match(md, /gemini-3\.1-flash-lite/);
  assert.match(md, /Daily Limit Reached/);
  assert.doesNotMatch(md, /Paid Escalation/);
});

test("End-of-day sweep triggers only near Pacific midnight with ample remaining quota", () => {
  const midday = new Date("2026-12-02T20:00:00Z"); // 12:00 PST (12h left)
  const lateNight = new Date("2026-12-03T06:00:00Z"); // 22:00 PST (2h left)
  const stMid = createEmptyBudgetState(midday, DEFAULT_MODEL_CATALOG);
  const stLate = createEmptyBudgetState(lateNight, DEFAULT_MODEL_CATALOG);

  assert.equal(shouldRunEndOfDaySweep(stMid, midday).run, false);
  assert.equal(shouldRunEndOfDaySweep(stLate, lateNight).run, true);
});

test("Router assigns triage/changelog to Flash-Lite, routes continuous_audit cleanly, and cascades on exhaustion", () => {
  const now = new Date("2026-12-02T20:00:00Z");
  const st = createEmptyBudgetState(now, DEFAULT_MODEL_CATALOG);

  const triageRoute = selectModelRoute(st, { task: "triage", now });
  assert.equal(triageRoute[0].model, "gemini-3.1-flash-lite");
  assert.equal(triageRoute[0].thinkingLevel, THINKING_LEVELS.LOW);

  const auditPlentiful = selectModelRoute(st, { task: "continuous_audit", now });
  assert.equal(auditPlentiful[0].model, "gemini-4-hydrogen");
  assert.equal(auditPlentiful[0].thinkingLevel, THINKING_LEVELS.MEDIUM);

  st.models["gemini-4-hydrogen"].requestsToday = 200; // 20% left (<35%)
  const auditScarce = selectModelRoute(st, { task: "continuous_audit", now });
  assert.equal(auditScarce[0].model, "gemini-3.1-flash-lite");
  assert.equal(auditScarce[0].thinkingLevel, THINKING_LEVELS.HIGH);

  st.models["gemini-4-hydrogen"].dailyExhausted = true;
  const fallbackRoute = selectModelRoute(st, { task: "changelog", now });
  assert.equal(fallbackRoute.length, 1);
  assert.equal(fallbackRoute[0].model, "gemini-3.1-flash-lite");
});

test("Scope guard protects PluribusDB/, ExtractedNavMesh.lua, workflows, scripts, and secrets", () => {
  assert.equal(isAllowedEditPath("PluribusCore/Init.lua"), true);
  assert.equal(isAllowedEditPath("PluribusNavigation/Modules/HiveNavigation.lua"), true);
  assert.equal(isAllowedEditPath("tools/build_navmesh.py"), true);

  assert.equal(isAllowedEditPath("PluribusDB/Init.lua"), false);
  assert.equal(isAllowedEditPath("PluribusDB/Data/NavMesh.lua"), false);
  assert.equal(isAllowedEditPath("PluribusDB/Data/Items.lua"), false);
  assert.equal(isAllowedEditPath("PluribusNavigation/Data/ExtractedNavMesh.lua"), false);
  assert.equal(isAllowedEditPath(".github/workflows/ci-quality-gate.yml"), false);
  assert.equal(isAllowedEditPath("scripts/gemini-agent/triage.mjs"), false);
  assert.equal(isAllowedEditPath("PluribusCore/../../.env"), false);
});

test("Lua 5.1 validator catches syntax bugs and validates Constants.lua, HiveComms.lua & all 11 TOCs", () => {
  assert.equal(validateLuaSource("local function foo(a)\n  if a then return a + 1 end\nend\n", "ok.lua").ok, true);
  assert.equal(validateLuaSource("local function broken(\n  return 1\nend\n", "bad.lua").ok, false);
  assert.equal(validateLuaSource("local x = 10 // 3\n", "lua53.lua").ok, false);

  const constSrc = fs.readFileSync(path.join(REPO_ROOT, "PluribusCore/Core/Constants.lua"), "utf8");
  const commsSrc = fs.readFileSync(path.join(REPO_ROOT, "PluribusCore/Hive/HiveComms.lua"), "utf8");
  assert.equal(validateLuaSource(constSrc, "PluribusCore/Core/Constants.lua").ok, true);
  assert.equal(validateLuaSource(commsSrc, "PluribusCore/Hive/HiveComms.lua").ok, true);
  assert.match(constSrc, /PLURIBUS_RELEASE_CHANNEL/);
  assert.match(constSrc, /PLURIBUS_IS_RELEASE/);
  assert.match(commsSrc, /function PluribusHive:IsReleaseBuild\(\)/);
  assert.match(commsSrc, /function PluribusHive:GetBroadcastVersion\(\)/);

  const tocRes = validateAllAddonTocs(REPO_ROOT);
  assert.equal(tocRes.ok, true, `TOC errors: ${tocRes.errors.join("; ")}`);
});

test("Smart SemVer progression is strictly monotonic across alpha, beta, minor upgrades, and stable release", () => {
  assert.equal(chooseBumpTypeFromLabels([{ name: "type:bug" }]), "patch");
  assert.equal(chooseBumpTypeFromLabels([{ name: "type:enhancement" }]), "minor");
  assert.equal(chooseBumpTypeFromLabels([{ name: "type:bug" }], { breakingChange: true }), "major");
  assert.equal(bumpSemver("2.2.0", "patch"), "2.2.1");
  assert.equal(bumpSemver("2.2.0", "minor"), "2.3.0");

  const s1 = computeNextVersion("2.2.0", { bumpType: "patch", channel: "alpha" });
  assert.equal(s1, "2.2.1-alpha.1");
  const s2 = computeNextVersion(s1, { bumpType: "patch", channel: "alpha" });
  assert.equal(s2, "2.2.1-alpha.2");
  const s3 = computeNextVersion(s2, { bumpType: "minor", channel: "alpha" });
  assert.equal(s3, "2.3.0-alpha.1");
  const s4 = computeNextVersion(s3, { bumpType: "patch", channel: "beta" });
  assert.equal(s4, "2.3.0-beta.1");
  const s5 = computeNextVersion(s4, { bumpType: "patch", channel: "beta" });
  assert.equal(s5, "2.3.0-beta.2");
  const s6 = computeNextVersion(s5, { bumpType: "patch", channel: "release" });
  assert.equal(s6, "2.3.0");
  const sBetaToAlpha = computeNextVersion("2.3.0-beta.2", { bumpType: "patch", channel: "alpha" });
  assert.equal(sBetaToAlpha, "2.3.1-alpha.1");

  const chain = ["2.2.0", s1, s2, s3, s4, s5, s6, sBetaToAlpha];
  for (let i = 1; i < chain.length; i++) {
    assert.equal(compareSemver(chain[i], chain[i - 1]), 1, `Expected ${chain[i]} > ${chain[i - 1]}`);
  }

  assert.equal(detectChannelFromTag("v2.3.0-alpha.1"), "alpha");
  assert.equal(detectChannelFromTag("v2.3.0-beta.2"), "beta");
  assert.equal(detectChannelFromTag("v2.3.0"), "release");
});

test("Release channel classifier picks alpha/beta/release safely and supports overrides", () => {
  assert.equal(chooseReleaseChannel({ isProactiveAudit: true, complexity: 1, changedFiles: ["PluribusCore/Init.lua"] }), "alpha");
  assert.equal(chooseReleaseChannel({ labels: ["type:enhancement"], complexity: 2, changedFiles: ["PluribusGear/Init.lua"] }), "alpha");
  assert.equal(chooseReleaseChannel({ labels: ["type:bug"], complexity: 4, changedFiles: ["PluribusRaid/Init.lua"] }), "alpha");
  assert.equal(
    chooseReleaseChannel({ labels: ["type:bug"], complexity: 3, changedFiles: ["PluribusGear/Init.lua"], currentVersion: "2.2.0" }),
    "beta"
  );
  assert.equal(
    chooseReleaseChannel({
      labels: ["type:bug", "priority:critical"],
      complexity: 1,
      changedFiles: ["PluribusCore/Init.lua"],
      recommendedChannel: "release",
      currentVersion: "2.2.0",
    }),
    "release"
  );
  assert.equal(chooseReleaseChannel({ labels: ["release:stable", "type:enhancement"], complexity: 5 }), "release");
  assert.equal(chooseReleaseChannel({ promoteChannel: "beta", isProactiveAudit: true }), "beta");
});

test("bumpAllAddonVersions updates TOCs and Constants.lua release channel in sync", () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "pluribus-ver-"));
  fs.mkdirSync(path.join(tmp, "PluribusCore", "Core"), { recursive: true });
  fs.mkdirSync(path.join(tmp, "PluribusDB"), { recursive: true });
  fs.writeFileSync(
    path.join(tmp, "PluribusCore", "PluribusCore.toc"),
    "## Interface: 16001\n## Version: 2.2.0\nCore/Constants.lua\n",
    "utf8"
  );
  fs.writeFileSync(
    path.join(tmp, "PluribusDB", "PluribusDB.toc"),
    "## Interface: 16001\n## Version: 2.2.0\n",
    "utf8"
  );
  fs.writeFileSync(
    path.join(tmp, "PluribusCore", "Core", "Constants.lua"),
    'PLURIBUS_SUITE_VERSION = "2.2.0"\nPLURIBUS_RELEASE_CHANNEL = "release" -- "alpha" | "beta" | "release"\nPLURIBUS_IS_RELEASE = (PLURIBUS_RELEASE_CHANNEL == "release")\n',
    "utf8"
  );

  const alphaRes = bumpAllAddonVersions(tmp, { bumpType: "minor", channel: "alpha" });
  assert.equal(alphaRes.next, "2.3.0-alpha.1");
  assert.equal(alphaRes.channel, "alpha");
  assert.equal(alphaRes.isRelease, false);
  const constAlpha = fs.readFileSync(path.join(tmp, "PluribusCore", "Core", "Constants.lua"), "utf8");
  assert.match(constAlpha, /PLURIBUS_SUITE_VERSION = "2\.3\.0-alpha\.1"/);
  assert.match(constAlpha, /PLURIBUS_RELEASE_CHANNEL = "alpha"/);

  const relRes = bumpAllAddonVersions(tmp, { bumpType: "patch", channel: "release", existingTags: [] });
  assert.equal(relRes.next, "2.3.0");
  assert.equal(relRes.channel, "release");
  assert.equal(relRes.isRelease, true);
  const constRel = fs.readFileSync(path.join(tmp, "PluribusCore", "Core", "Constants.lua"), "utf8");
  assert.match(constRel, /PLURIBUS_SUITE_VERSION = "2\.3\.0"/);
  assert.match(constRel, /PLURIBUS_RELEASE_CHANNEL = "release"/);

  // Tag-aware bump never collides with existing remote tags even if TOC lags behind
  fs.writeFileSync(
    path.join(tmp, "PluribusCore", "PluribusCore.toc"),
    "## Interface: 16001\n## Version: 2.2.1-beta.3\nCore/Constants.lua\n",
    "utf8"
  );
  const tagSafeRes = bumpAllAddonVersions(tmp, {
    bumpType: "patch",
    channel: "beta",
    existingTags: ["v2.2.1-beta.3", "v2.2.1-beta.4"],
  });
  assert.equal(tagSafeRes.next, "2.2.1-beta.5");
  assert.equal(tagSafeRes.tag, "v2.2.1-beta.5");

  // Both release-bumping workflows share the same concurrency lock and check for existing tags
  const ciWf = fs.readFileSync(path.join(REPO_ROOT, ".github/workflows/ci-quality-gate.yml"), "utf8");
  const dbWf = fs.readFileSync(path.join(REPO_ROOT, ".github/workflows/db-update-release.yml"), "utf8");
  assert.match(ciWf, /group:\s*pluribus-main-release-bump/);
  assert.match(dbWf, /group:\s*pluribus-main-release-bump/);
  assert.match(ciWf, /git tag --contains/);
  assert.match(dbWf, /git tag --contains/);
  assert.doesNotMatch(ciWf, /git tag -fa/);
  assert.doesNotMatch(dbWf, /git tag -fa/);

  fs.rmSync(tmp, { recursive: true, force: true });
});

test("Multi-project CurseForge routing resolves TOC, curseforge-projects.json, and env overrides per addon", async () => {
  const { resolveCurseForgeProjectMap, buildCurseForgeUploadPlan } = await import("./curseforge-upload.mjs");
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "pluribus-cf-"));
  fs.mkdirSync(path.join(tmp, "PluribusCore"), { recursive: true });
  fs.mkdirSync(path.join(tmp, "PluribusNavigation"), { recursive: true });
  fs.mkdirSync(path.join(tmp, "PluribusDB"), { recursive: true });

  fs.writeFileSync(
    path.join(tmp, "PluribusCore", "PluribusCore.toc"),
    "## Interface: 16001\n## Version: 2.3.0-beta.1\n## X-Curse-Project-ID: 100001\n",
    "utf8"
  );
  fs.writeFileSync(
    path.join(tmp, "PluribusNavigation", "PluribusNavigation.toc"),
    "## Interface: 16001\n## Version: 2.3.0-beta.1\n",
    "utf8"
  );
  fs.writeFileSync(
    path.join(tmp, "PluribusDB", "PluribusDB.toc"),
    "## Interface: 16001\n## Version: 2.3.0-beta.1\n",
    "utf8"
  );
  fs.writeFileSync(
    path.join(tmp, "curseforge-projects.json"),
    JSON.stringify({ PluribusNavigation: "200002", PluribusDB: "300003" }),
    "utf8"
  );

  const map = resolveCurseForgeProjectMap(tmp, {
    CURSEFORGE_PROJECTS_JSON: JSON.stringify({ PluribusNavigation: 999999 }),
  });
  assert.equal(map.PluribusCore, "100001");
  assert.equal(map.PluribusNavigation, "999999");
  assert.equal(map.PluribusDB, "300003");

  const { plan } = buildCurseForgeUploadPlan({
    meta: {
      tag: "v2.3.0-beta.1",
      channel: "beta",
      targetAddons: ["PluribusNavigation", "PluribusDB"],
      addonZips: {
        PluribusCore: "PluribusCore-v2.3.0-beta.1.zip",
        PluribusNavigation: "PluribusNavigation-v2.3.0-beta.1.zip",
        PluribusDB: "PluribusDB-v2.3.0-beta.1.zip",
      },
    },
    projectMap: map,
  });

  assert.equal(plan.length, 2);
  assert.deepEqual(
    plan.map((p) => [p.addon, p.projectId, p.zipName, p.releaseType]),
    [
      ["PluribusNavigation", "999999", "PluribusNavigation-v2.3.0-beta.1.zip", "beta"],
      ["PluribusDB", "300003", "PluribusDB-v2.3.0-beta.1.zip", "beta"],
    ]
  );

  fs.rmSync(tmp, { recursive: true, force: true });
});

test("CI failure reporter detects affected addons and builds triaged issue payloads without solver dispatch", async () => {
  const {
    CI_ISSUE_MARKER,
    detectAffectedAddonsFromLogs,
    buildFailureIssuePayload,
  } = await import("./report-ci-failure.mjs");

  const sampleLog = [
    "[FAIL] PluribusNavigation/Modules/HiveNavigation.lua:142: ADDON_ACTION_BLOCKED during combat lockdown",
    "[FAIL] PluribusEconomy/Modules/HiveMarket.lua:88: attempt to index field 'price' (a nil value)",
  ].join("\n");

  const detected = detectAffectedAddonsFromLogs(sampleLog);
  assert.deepEqual(detected, ["PluribusEconomy", "PluribusNavigation"]);

  const payload = buildFailureIssuePayload({
    failedChecks: ["WoW 1.60.1 API Simulator"],
    logExcerpts: { "WoW 1.60.1 API Simulator": sampleLog },
    sha: "abcdef1234567890",
    refName: "main",
    workflowName: "WoW API Simulator, Compliance Gate & Auto-Deploy",
    runUrl: "https://github.com/org/repo/actions/runs/42",
  });
  assert.match(payload.title, /\[CI Failure\] WoW 1\.60\.1 API Simulator failed on main \(abcdef1\)/);
  assert.ok(payload.body.includes(CI_ISSUE_MARKER));
  assert.ok(payload.body.includes("ADDON_ACTION_BLOCKED"));
  assert.ok(payload.labels.includes("type:bug"));
  assert.ok(payload.labels.includes("priority:critical"));
  assert.ok(payload.labels.includes("status:triaged"));
  assert.ok(!payload.labels.includes("status:ready-for-ai"));
  assert.ok(payload.labels.includes("source:ci-failure"));
  assert.ok(payload.labels.includes("addon:PluribusNavigation"));
  assert.ok(payload.labels.includes("addon:PluribusEconomy"));
});

test("Continuous bug & optimization scanner runs 12x3 (36/day) rotation, uncapped reporting, and multi-layer deduplication", async () => {
  const {
    AUTO_AUDIT_MARKER,
    AUDIT_TARGETS,
    AUDIT_FOCUS_MODES,
    TOTAL_DAILY_SLOTS,
    WHOLE_SUITE_TARGET,
    buildDailyAuditMatrix,
    buildAuditRunPlan,
    selectNextAuditSlot,
    computeDueAuditSlots,
    evaluateQueueBackpressure,
    selectRotatingAuditBatch,
    getFilesForAuditTarget,
    selectTargetAuditBatch,
    filterAndRankAuditFindings,
    buildExistingIssuesPromptContext,
    buildAuditIssuePayload,
    computeFindingFingerprint,
    listAuditableFiles,
  } = await import("./continuous-audit.mjs");
  const {
    createEmptyMemoryState,
    markFilesAudited,
    filterUnauditedOrChangedFiles,
    recordReportedAuditFinding,
  } = await import("./memory-index.mjs");

  // 1. Deterministic 12 x 3 = 36 daily slot matrix: 11 plugins + WholeSuite x 3 focuses
  assert.equal(AUDIT_TARGETS.length, 12);
  assert.equal(AUDIT_FOCUS_MODES.length, 3);
  assert.equal(TOTAL_DAILY_SLOTS, 36);
  const matrix = buildDailyAuditMatrix();
  assert.equal(matrix.length, 36);
  const uniqueKeys = new Set(matrix.map((m) => m.key));
  assert.equal(uniqueKeys.size, 36, "Every (target, focus) pair must appear exactly once in 36 slots");
  for (let i = 0; i < matrix.length; i++) {
    const cur = matrix[i];
    const next = matrix[(i + 1) % matrix.length];
    assert.notEqual(cur.target, next.target, `Consecutive slots ${i} and ${i + 1} must change target`);
    assert.notEqual(cur.focus, next.focus, `Consecutive slots ${i} and ${i + 1} must change focus`);
  }

  // Slot cursor advances automatically, but manual override preserves cursor
  const s0 = selectNextAuditSlot(0);
  assert.equal(s0.slotNumber, 1);
  assert.equal(s0.nextSlotCursor, 1);
  assert.equal(s0.isManualOverride, false);
  const sManual = selectNextAuditSlot(5, { focusAddon: "WholeSuite", focusMode: "performance" });
  assert.equal(sManual.target, WHOLE_SUITE_TARGET);
  assert.equal(sManual.focus, "performance");
  assert.equal(sManual.isManualOverride, true);
  assert.equal(sManual.nextSlotCursor, 5);

  // 2. Default backpressure is unlimited (issue cap removed), while explicit positive caps still work
  const manyAuditIssues = Array.from({ length: 12 }, (_, idx) => ({
    number: idx + 1,
    labels: [{ name: "source:auto-audit" }, { name: "status:triaged" }],
    body: AUTO_AUDIT_MARKER,
  }));
  const defaultBp = evaluateQueueBackpressure(manyAuditIssues);
  assert.equal(defaultBp.shouldScan, true);
  assert.equal(defaultBp.remainingAuditSlots, Infinity);
  assert.equal(evaluateQueueBackpressure(manyAuditIssues.slice(0, 4), { maxOpenAuditIssues: 4 }).shouldScan, false);
  assert.equal(
    evaluateQueueBackpressure(manyAuditIssues.slice(0, 2), { maxOpenAuditIssues: 4 }).remainingAuditSlots,
    2
  );

  // 3. Every one of the 12 targets in the live repo resolves to editable files (including PluribusGear >120KB & PluribusDB -> tools/*.py)
  const repoAuditable = listAuditableFiles(REPO_ROOT);
  for (const target of AUDIT_TARGETS) {
    const targetFiles = getFilesForAuditTarget(repoAuditable, target);
    assert.ok(targetFiles.length > 0, `Target ${target} must have at least 1 auditable editable file`);
    for (const f of targetFiles) {
      assert.ok(!f.path.startsWith("PluribusDB/"), `Target ${target} must never propose editing PluribusDB/: ${f.path}`);
    }
  }
  assert.ok(
    repoAuditable.some((f) => f.path === "PluribusGear/Modules/HiveGearJudge.lua"),
    "Large files (>120KB) like HiveGearJudge.lua must be auditable"
  );

  // WholeSuite selects across multiple distinct addons
  const wholePick = selectTargetAuditBatch(repoAuditable, {
    target: WHOLE_SUITE_TARGET,
    focus: "bugs",
    fileCursor: 0,
    batchSize: 4,
  });
  const wholeBuckets = new Set(wholePick.selected.map((f) => f.path.split("/")[0]));
  assert.ok(wholeBuckets.size >= 3, "WholeSuite batch should span multiple distinct addons");

  // Per-focus freshness: auditing under `bugs` does NOT skip `performance` or `enhancements`
  const mem = createEmptyMemoryState(new Date("2026-12-06T12:00:00Z"));
  const testFile = [{ path: "PluribusCore/A.lua", bytes: 5000, hash: "hash-v1" }];
  markFilesAudited(mem, [{ path: "PluribusCore/A.lua", hash: "hash-v1", status: "clean" }], new Date("2026-12-06T12:00:00Z"), {
    focusKey: "PluribusCore:bugs",
  });
  assert.equal(
    filterUnauditedOrChangedFiles(testFile, { memory: mem, now: new Date("2026-12-06T13:00:00Z"), focusKey: "PluribusCore:bugs" }).due.length,
    0
  );
  assert.equal(
    filterUnauditedOrChangedFiles(testFile, { memory: mem, now: new Date("2026-12-06T13:00:00Z"), focusKey: "PluribusCore:performance" }).due.length,
    1
  );
  assert.equal(
    filterUnauditedOrChangedFiles(testFile, { memory: mem, now: new Date("2026-12-06T13:00:00Z"), focusKey: "PluribusCore:enhancements" }).due.length,
    1
  );

  // Rotating cursor batch selection still wraps cleanly
  const fakeFiles = [
    { path: "PluribusCore/A.lua", bytes: 5000 },
    { path: "PluribusEconomy/B.lua", bytes: 5000 },
    { path: "PluribusNavigation/C.lua", bytes: 5000 },
    { path: "PluribusRaid/D.lua", bytes: 5000 },
  ];
  const r1 = selectRotatingAuditBatch(fakeFiles, { cursor: 0, batchSize: 2 });
  assert.deepEqual(r1.selected.map((f) => f.path), ["PluribusCore/A.lua", "PluribusEconomy/B.lua"]);
  assert.equal(r1.nextCursor, 2);
  const r2 = selectRotatingAuditBatch(fakeFiles, { cursor: r1.nextCursor, batchSize: 2 });
  assert.deepEqual(r2.selected.map((f) => f.path), ["PluribusNavigation/C.lua", "PluribusRaid/D.lua"]);
  assert.equal(r2.nextCursor, 0);

  // 4. Multi-layer duplicate prevention + uncapped finding creation
  const existingFp = computeFindingFingerprint({
    addon: "PluribusCore",
    file: "PluribusCore/A.lua",
    type: "bug",
    title: "Fix nil crash in A.lua",
  });
  const openIssues = [
    {
      number: 99,
      title: "[Auto-Audit] Fix nil crash in A.lua",
      body: `${AUTO_AUDIT_MARKER}\n<!-- pluribus-auto-audit:fp=${existingFp} -->\n- **Target File:** \`PluribusCore/A.lua\`\n\n### Problem / Optimization Opportunity\nNil dereference in ComputeAuraStackCount when unit aura expires mid-scan.\n\n### Code Evidence\n\`\`\`lua\nlocal count = auraInfo.applications + 1\nlocal total = count * auraInfo.duration\n\`\`\``,
      labels: [{ name: "source:auto-audit" }, { name: "addon:PluribusCore" }],
    },
  ];
  const closedIssues = [
    {
      number: 88,
      title: "[Auto-Audit] Cache tooltip font string lookups in HiveTooltipHook",
      closed_at: "2026-12-05T12:00:00Z",
      body: `${AUTO_AUDIT_MARKER}\n<!-- pluribus-auto-audit:hash=tooltiphash-v1 -->\n- **Target File:** \`PluribusTooltips/Modules/HiveTooltips.lua\`\n\n### Problem / Optimization Opportunity\nRepeated global font string lookup in HiveTooltipHook slows down hover updates.`,
      labels: [{ name: "source:auto-audit" }, { name: "addon:PluribusTooltips" }],
    },
  ];
  recordReportedAuditFinding(
    mem,
    {
      fp: "pluribusraid:pluribusraid/modules/hiveraid.lua:bug:stale-roster-index",
      file: "PluribusRaid/Modules/HiveRaid.lua",
      hash: "raidhash-v1",
      title: "Stale raid roster index lookup after subgroup swap",
      addon: "PluribusRaid",
      type: "bug",
      symbols: ["refreshraidrostergrid"],
      issueNumber: 77,
    },
    new Date("2026-12-05T12:00:00Z")
  );

  const currentFileHashes = {
    "PluribusCore/A.lua": "corehash-v1",
    "PluribusTooltips/Modules/HiveTooltips.lua": "tooltiphash-v1", // unchanged since issue #88 closed
    "PluribusRaid/Modules/HiveRaid.lua": "raidhash-v2", // CHANGED after issue #77 -> regression allowed!
    "PluribusNavigation/Modules/HivePathfinder.lua": "navhash-v1",
    "PluribusEconomy/Modules/HiveMarket.lua": "econhash-v1",
    "PluribusHealer/Modules/HiveHealBot.lua": "healhash-v1",
    "PluribusLoot/Modules/HiveLoot.lua": "loothash-v1",
  };

  const curated = filterAndRankAuditFindings(
    [
      // Exact fingerprint dupe -> drop
      {
        title: "Fix nil crash in A.lua",
        file: "PluribusCore/A.lua",
        type: "bug",
        priority: "high",
        complexity: 2,
        confidence: 95,
        description: "Duplicate finding that should be filtered out completely.",
        suggestedFix: "Add nil guard.",
      },
      // Reworded + different category on same file sharing symbol & evidence -> drop!
      {
        title: "Guard ComputeAuraStackCount against missing auraInfo",
        file: "PluribusCore/A.lua",
        type: "compat",
        priority: "high",
        complexity: 2,
        confidence: 92,
        description: "ComputeAuraStackCount crashes when unit aura expires mid-scan and auraInfo is nil.",
        evidence: "local count = auraInfo.applications + 1\nlocal total = count * auraInfo.duration",
        suggestedFix: "Check auraInfo before arithmetic.",
      },
      // Matches closed issue #88 on UNCHANGED file hash -> drop!
      {
        title: "Avoid repeated font string global lookups in HiveTooltipHook",
        file: "PluribusTooltips/Modules/HiveTooltips.lua",
        type: "performance",
        priority: "medium",
        complexity: 2,
        confidence: 90,
        description: "HiveTooltipHook performs repeated global font string lookups on every tooltip hover.",
        suggestedFix: "Cache font strings locally.",
      },
      // Matches ledger issue #77, BUT HiveRaid.lua hash changed (raidhash-v1 -> raidhash-v2) -> ALLOW regression!
      {
        title: "Stale raid roster index lookup after subgroup swap",
        file: "PluribusRaid/Modules/HiveRaid.lua",
        type: "bug",
        priority: "high",
        complexity: 3,
        confidence: 89,
        description: "RefreshRaidRosterGrid still indexes stale subgroup offsets after roster swaps.",
        suggestedFix: "Rebuild roster map before indexing.",
      },
      // Blocked path -> drop
      {
        title: "Touch generated DB file",
        file: "PluribusDB/Data/Items.lua",
        type: "bug",
        priority: "critical",
        complexity: 1,
        confidence: 99,
        description: "Blocked path inside PluribusDB should never become an issue.",
        suggestedFix: "None",
      },
      // Low confidence -> drop
      {
        title: "Speculative micro-nit",
        file: "PluribusNavigation/C.lua",
        type: "enhancement",
        priority: "low",
        complexity: 1,
        confidence: 50,
        description: "Low confidence nit below threshold should be dropped.",
        suggestedFix: "None",
      },
      // Distinct finding #2
      {
        title: "Throttle OnUpdate table allocation in HivePathfinder",
        file: "PluribusNavigation/Modules/HivePathfinder.lua",
        type: "performance",
        priority: "high",
        complexity: 3,
        confidence: 88,
        description: "Per-frame table allocation inside OnUpdate causes GC spikes during travel.",
        suggestedFix: "Reuse module-level scratch table across frames.",
      },
      // Within-batch semantic duplicate of HivePathfinder finding (lower confidence) -> drop!
      {
        title: "Eliminate per-frame OnUpdate table allocation in HivePathfinder",
        file: "PluribusNavigation/Modules/HivePathfinder.lua",
        type: "performance",
        priority: "medium",
        complexity: 3,
        confidence: 80,
        description: "OnUpdate creates a fresh table every frame during travel causing GC spikes.",
        suggestedFix: "Reuse a scratch table.",
      },
      // Distinct finding #3
      {
        title: "Prevent auction scan queue overflow when switching AH tabs",
        file: "PluribusEconomy/Modules/HiveMarket.lua",
        type: "bug",
        priority: "medium",
        complexity: 2,
        confidence: 86,
        description: "Switching auction tabs mid-scan leaves stale callbacks queued in HiveMarket.",
        suggestedFix: "Clear pending scan queue on AH tab switch.",
      },
      // Distinct finding #4 (proving >3 findings are returned with default maxResults = 0!)
      {
        title: "Guard unit range check when party member is in another instance",
        file: "PluribusHealer/Modules/HiveHealBot.lua",
        type: "bug",
        priority: "medium",
        complexity: 2,
        confidence: 84,
        description: "Range alpha calculation assumes UnitPosition returns non-nil across instances.",
        suggestedFix: "Fallback cleanly when UnitPosition returns nil.",
      },
    ],
    {
      openIssues,
      closedIssues,
      reportedFindings: mem.reportedFindings,
      currentFileHashes,
      minConfidence: 75,
      nowMs: Date.parse("2026-12-06T12:00:00Z"),
    }
  );

  // All 4 genuinely distinct findings survive (no cap of 2 or 3!) and all dupes are blocked
  assert.equal(curated.length, 4);
  assert.deepEqual(
    curated.map((c) => c.addon),
    ["PluribusRaid", "PluribusNavigation", "PluribusEconomy", "PluribusHealer"]
  );

  const payload = buildAuditIssuePayload(curated[1], s0);
  assert.ok(payload.labels.includes("source:auto-audit"));
  assert.ok(payload.labels.includes("status:triaged"));
  assert.ok(!payload.labels.includes("status:ready-for-ai"));
  assert.ok(payload.labels.includes("addon:PluribusNavigation"));
  assert.ok(payload.body.includes(AUTO_AUDIT_MARKER));
  assert.ok(payload.body.includes("<!-- pluribus-auto-audit:hash=navhash-v1 -->"));
  assert.ok(payload.body.includes("Scan Slot:"));

  const promptDupCtx = buildExistingIssuesPromptContext({
    openIssues,
    closedIssues,
    reportedFindings: mem.reportedFindings,
    target: "PluribusCore",
    files: [{ path: "PluribusCore/A.lua" }],
  });
  assert.match(promptDupCtx, /#99/);
  assert.match(promptDupCtx, /DO NOT DUPLICATE/);

  // 5. Midnight rollover preserves auditCursor, auditSlotCursor, auditFileCursors, and lastAuditRunAt
  const now = new Date("2026-12-03T18:00:00Z");
  const st = createEmptyBudgetState(now, DEFAULT_MODEL_CATALOG);
  st.auditCursor = 17;
  st.auditSlotCursor = 23;
  st.auditFileCursors = { "PluribusCore:bugs": 4, "WholeSuite:performance": 2 };
  st.lastAuditRunAt = "2026-12-03T17:32:00.000Z";
  const rolled = normalizeBudgetState(st, new Date("2026-12-04T10:00:00Z"), DEFAULT_MODEL_CATALOG);
  assert.equal(rolled.auditCursor, 17);
  assert.equal(rolled.auditSlotCursor, 23);
  assert.deepEqual(rolled.auditFileCursors, { "PluribusCore:bugs": 4, "WholeSuite:performance": 2 });
  assert.equal(rolled.lastAuditRunAt, "2026-12-03T17:32:00.000Z");

  // 6. Post-push sequential 36-check run plan + changed-file prioritization
  const fullPlan = buildAuditRunPlan({ slotCursor: 10 });
  assert.equal(fullPlan.length, 36);
  assert.equal(fullPlan[0].slot, 10);
  assert.equal(new Set(fullPlan.map((p) => p.key)).size, 36, "Full run plan must cover all 36 unique (target, focus) slots");
  for (let i = 0; i < fullPlan.length; i++) {
    const cur = fullPlan[i];
    const next = fullPlan[(i + 1) % fullPlan.length];
    assert.notEqual(cur.target, next.target);
    assert.notEqual(cur.focus, next.focus);
  }
  const addonOnlyPlan = buildAuditRunPlan({ slotCursor: 4, focusAddon: "PluribusHealer", focusMode: "auto" });
  assert.equal(addonOnlyPlan.length, 3);
  assert.deepEqual(addonOnlyPlan.map((p) => p.focus), ["bugs", "performance", "enhancements"]);
  assert.ok(addonOnlyPlan.every((p) => p.target === "PluribusHealer" && p.isManualOverride));

  const modeOnlyPlan = buildAuditRunPlan({ slotCursor: 4, focusAddon: "", focusMode: "performance" });
  assert.equal(modeOnlyPlan.length, 12);
  assert.ok(modeOnlyPlan.every((p) => p.focus === "performance" && p.isManualOverride));

  const singleOverridePlan = buildAuditRunPlan({ slotCursor: 4, focusAddon: "PluribusCore", focusMode: "bugs" });
  assert.equal(singleOverridePlan.length, 1);
  assert.equal(singleOverridePlan[0].key, "PluribusCore:bugs");
  assert.equal(singleOverridePlan[0].isManualOverride, true);

  // Changed files since last audit are prioritized first in selectTargetAuditBatch
  const prioMem = createEmptyMemoryState(new Date("2026-12-06T12:00:00Z"));
  markFilesAudited(
    prioMem,
    [{ path: "PluribusCore/Z_Changed.lua", hash: "old-hash", status: "clean" }],
    new Date("2026-12-06T11:00:00Z"),
    { focusKey: "PluribusCore:bugs" }
  );
  const prioBatch = selectTargetAuditBatch(
    [
      { path: "PluribusCore/A_Untouched.lua", bytes: 4000, hash: "h1" },
      { path: "PluribusCore/B_Untouched.lua", bytes: 4000, hash: "h2" },
      { path: "PluribusCore/Z_Changed.lua", bytes: 4000, hash: "new-hash" },
    ],
    {
      target: "PluribusCore",
      focus: "bugs",
      fileCursor: 0,
      batchSize: 2,
      memory: prioMem,
      now: new Date("2026-12-06T12:00:00Z"),
    }
  );
  assert.equal(prioBatch.selected[0].path, "PluribusCore/Z_Changed.lua");

  assert.equal(computeDueAuditSlots({ triggerEvent: "push" }), 36);
  assert.equal(computeDueAuditSlots({ triggerEvent: "workflow_dispatch" }), 36);
  assert.equal(computeDueAuditSlots({ triggerEvent: "workflow_dispatch", isManualOverride: true }), 1);

  // 7. Workflow YAML triggers on push to main (not cron schedule), skips bot bump commits, runs sequentially with 60m timeout & unlimited issues
  const auditWf = fs.readFileSync(path.join(REPO_ROOT, ".github", "workflows", "gemini-continuous-audit.yml"), "utf8");
  assert.doesNotMatch(auditWf, /^\s*schedule:/m, "Audit workflow should trigger on push instead of cron schedule");
  assert.doesNotMatch(auditWf, /^\s*-\s*cron:/m, "Audit workflow must not contain cron entries");
  assert.match(auditWf, /push:\s*\n\s*branches:\s*\n\s*-\s*main/);
  assert.match(auditWf, /workflow_dispatch:/);
  assert.match(auditWf, /cancel-in-progress:\s*true/);
  assert.match(auditWf, /timeout-minutes:\s*(?:60|120|180|240)/);
  assert.match(auditWf, /\[skip release\]/);
  assert.match(auditWf, /\[skip db-release\]/);
  assert.match(auditWf, /\[skip audit\]/);
  assert.match(auditWf, /github\.actor != 'github-actions\[bot\]'/);
  assert.match(auditWf, /AUDIT_TRIGGER_EVENT:/);
  assert.match(auditWf, /AUDIT_COMMIT_SHA:/);
  assert.match(auditWf, /AUDIT_FORCE_RESCAN:/);
  assert.match(auditWf, /AUDIT_MAX_NEW_PER_RUN:.*'0'/);
  assert.match(auditWf, /AUDIT_MAX_OPEN_ISSUES:.*'0'/);
  assert.match(auditWf, /AUDIT_MAX_OPEN_READY:.*'0'/);
});

test("Model JSON parser, output token caps, and transient 503 classifier work cleanly", () => {
  assert.equal(getMaxOutputTokensForTask("triage"), 4096);
  assert.equal(getMaxOutputTokensForTask("continuous_audit"), 8192);

  assert.deepEqual(parseModelJson('{"findings":[]}'), { findings: [] });
  assert.deepEqual(parseModelJson("```json\n{\"summary\":\"ok\",\"findings\":[]}\n```"), {
    summary: "ok",
    findings: [],
  });
  assert.throws(
    () => parseModelJson('{"summary":"runaway"', { finishReason: "MAX_TOKENS" }),
    (err) => err instanceof SyntaxError && err.code === "INVALID_MODEL_JSON" && /MAX_TOKENS/.test(err.message)
  );
  assert.throws(
    () => parseModelJson("   "),
    (err) => err instanceof SyntaxError && err.code === "INVALID_MODEL_JSON"
  );

  const exactLogErr = new Error('{"error":{"code":503,"message":"high demand","status":"UNAVAILABLE"}}');
  exactLogErr.status = 503;
  assert.equal(isTransientUnavailableError(exactLogErr), true);
  assert.equal(isTransientUnavailableError({ code: "TRANSIENT_API_UNAVAILABLE" }), true);
  assert.equal(isTransientUnavailableError({ status: 400, message: "INVALID_ARGUMENT" }), false);
});

test("Zero-token SHA-256 code index & persistent memory index files and skip unchanged audited files", async () => {
  const {
    buildOrUpdateCodeIndex,
    createEmptyMemoryState,
    filterUnauditedOrChangedFiles,
    formatMemoryIndexMarkdown,
    loadCodeIndex,
    loadMemoryState,
    markFilesAudited,
    queryCodeIndex,
    recordMemorySavings,
    recordSolvedIssueMemory,
    retrieveRelevantMemory,
    saveCodeIndex,
    saveMemoryState,
  } = await import("./memory-index.mjs");

  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "pluribus-mem-idx-"));
  fs.mkdirSync(path.join(tmp, "PluribusCore"), { recursive: true });
  fs.mkdirSync(path.join(tmp, "PluribusHealer", "Modules"), { recursive: true });

  fs.writeFileSync(
    path.join(tmp, "PluribusCore", "CompatibilityMatrix.lua"),
    "-- CompatibilityMatrix\nPluribusCompat = PluribusCompat or {}\nfunction PluribusCompat:CheckNamespaceIsolation()\n\treturn {}\nend\n",
    "utf8"
  );
  fs.writeFileSync(
    path.join(tmp, "PluribusHealer", "Modules", "HiveHealBot.lua"),
    "-- HiveHealBot\nfunction HiveHealBot:IsUnitInHealRange(unit)\n\treturn true\nend\n",
    "utf8"
  );

  const b1 = buildOrUpdateCodeIndex(tmp);
  assert.equal(b1.stats.totalFiles, 2);
  assert.equal(b1.stats.reindexed, 2);
  const b2 = buildOrUpdateCodeIndex(tmp, b1.index);
  assert.equal(b2.stats.reused, 2);

  const idxPath = path.join(tmp, ".ai-state", "code-index.json");
  saveCodeIndex(idxPath, b2.index);
  const reloadedIdx = loadCodeIndex(idxPath);
  const q = queryCodeIndex(reloadedIdx, {
    title: "CompatibilityMatrix CheckNamespaceIsolation false positives",
    body: "CheckNamespaceIsolation in PluribusCore/CompatibilityMatrix.lua",
    addons: ["PluribusCore"],
  });
  assert.equal(q.topFiles[0].path, "PluribusCore/CompatibilityMatrix.lua");

  const now = new Date("2026-12-04T12:00:00Z");
  const mem = createEmptyMemoryState(now);
  recordSolvedIssueMemory(
    mem,
    {
      issueNumber: 5,
      title: "CompatibilityMatrix namespace isolation",
      summary: "Whitelist all 11 Pluribus suite globals.",
      changedFiles: ["PluribusCore/CompatibilityMatrix.lua"],
      addons: ["PluribusCore"],
      symbols: ["CheckNamespaceIsolation"],
    },
    now
  );
  recordMemorySavings(mem, { skippedFileLocate: true, tokensSaved: 2500 });

  const memPath = path.join(tmp, ".ai-state", "memory.json");
  saveMemoryState(memPath, mem, now);
  const reloadedMem = loadMemoryState(memPath, now);
  const retrieved = retrieveRelevantMemory(reloadedMem, {
    addons: ["PluribusCore"],
    files: ["PluribusCore/CompatibilityMatrix.lua"],
    queryText: "CheckNamespaceIsolation",
  });
  assert.ok(retrieved.lessons.some((l) => l.issueNumber === 5));

  const fileList = Object.entries(reloadedIdx.files).map(([p, meta]) => ({ path: p, bytes: meta.bytes, hash: meta.hash }));
  markFilesAudited(
    reloadedMem,
    [{ path: "PluribusCore/CompatibilityMatrix.lua", hash: reloadedIdx.files["PluribusCore/CompatibilityMatrix.lua"].hash }],
    now
  );
  const filt = filterUnauditedOrChangedFiles(fileList, { index: reloadedIdx, memory: reloadedMem, now });
  assert.equal(filt.skipped.length, 1);
  assert.equal(filt.due.length, 1);
  assert.match(formatMemoryIndexMarkdown(reloadedIdx, reloadedMem, { tokensSaved: 2500 }), /Zero-Token Optimization/);

  fs.rmSync(tmp, { recursive: true, force: true });
});

test("Policy guard: workflows and scripts contain zero automated solver or paid-token code", () => {
  const wfDir = path.join(REPO_ROOT, ".github", "workflows");
  const agentDir = path.join(REPO_ROOT, "scripts", "gemini-agent");

  // Removed solver & paid-escalation files must stay absent
  assert.equal(fs.existsSync(path.join(wfDir, "gemini-autonomous-solver.yml")), false);
  for (const removed of ["solve.mjs", "patcher.mjs", "wip-branch.mjs", "checkpoint.mjs", "decisions.mjs"]) {
    assert.equal(fs.existsSync(path.join(agentDir, removed)), false, `${removed} must remain deleted`);
  }

  const forbidden = [
    "GEMINI_PAID_API_KEY",
    "createPaidGeminiClient",
    "generateWithPaidModel",
    "gemini-decision-1",
    "gemini-autonomous-solver.yml",
  ];

  const filesToScan = [
    ...fs.readdirSync(wfDir).filter((f) => f.endsWith(".yml")).map((f) => path.join(wfDir, f)),
    ...fs.readdirSync(agentDir).filter((f) => f.endsWith(".mjs") && f !== "agent.test.mjs").map((f) => path.join(agentDir, f)),
  ];

  for (const filePath of filesToScan) {
    const content = fs.readFileSync(filePath, "utf8");
    for (const token of forbidden) {
      assert.equal(
        content.includes(token),
        false,
        `Forbidden paid/solver token '${token}' found in ${path.relative(REPO_ROOT, filePath)}`
      );
    }
  }
});

test("Push issue-resolution check: extracts explicit issue numbers and detects resolution intent strictly", () => {
  assert.deepEqual(extractExplicitIssueNumbers("Fix #1, #2, #3, #4"), [1, 2, 3, 4]);
  assert.deepEqual(extractExplicitIssueNumbers("Resolve auto-audit issues #1-#4"), [1, 2, 3, 4]);
  assert.deepEqual(extractExplicitIssueNumbers("Closes issue 7 and #12 (WoW 1.60.1 / 16001)"), [7, 12]);
  assert.deepEqual(extractExplicitIssueNumbers("Update CSS color #112233 and version 2.2.1"), []);

  // Positive resolution intents
  const explicitIntent = detectResolutionIntent(["Fix #1-#4 auto-audit issues in PluribusCore"]);
  assert.equal(explicitIntent.hasIntent, true);
  assert.deepEqual(explicitIntent.explicitIssueNumbers, [1, 2, 3, 4]);
  assert.equal(explicitIntent.hasBroadScope, true);

  const proseIntent = detectResolutionIntent(["Fix CharacterManager nil guard on cold start"]);
  assert.equal(proseIntent.hasIntent, true);
  assert.deepEqual(proseIntent.explicitIssueNumbers, []);

  const germanIntent = detectResolutionIntent(["Behebt Problem #9 im EventRouter"]);
  assert.equal(germanIntent.hasIntent, true);
  assert.deepEqual(germanIntent.explicitIssueNumbers, [9]);

  // Negative cases: commit does NOT describe resolving an issue
  assert.equal(detectResolutionIntent(["Update README.md"]).hasIntent, false);
  assert.equal(detectResolutionIntent(["Refactor tooltip helper"]).hasIntent, false);
  assert.equal(detectResolutionIntent(["See #5 for context"]).hasIntent, false);
  assert.equal(detectResolutionIntent(["Related to #5, WIP"]).hasIntent, false);
  assert.equal(detectResolutionIntent(["WIP: does not fix #5 yet"]).hasIntent, false);
  assert.equal(
    detectResolutionIntent(["chore(release): bump to v2.2.1-beta.5 after passing CI gate [skip release] [skip db-release]"]).hasIntent,
    false
  );

  // Multi-commit git log parser
  const parsedLog = parseGitLogRecords("aaa1111\x1fFix #2\x1ebbb2222\x1fUpdate docs\x1e");
  assert.equal(parsedLog.length, 2);
  assert.equal(parsedLog[0].sha, "aaa1111");
  assert.equal(parsedLog[0].message, "Fix #2");
});

test("Push issue-resolution check: candidate selection, verdict decisions, dedup, and workflow wiring", () => {
  const issues = [
    { number: 1, state: "open", title: "CharacterManager nil error", body: "PluribusCore/CharacterManager.lua", labels: [{ name: "source:auto-audit" }] },
    { number: 2, state: "open", title: "Storage debounce timer leak", body: "PluribusCore/Storage.lua", labels: [{ name: "source:auto-audit" }] },
    { number: 3, state: "open", title: "Unrelated tooltip color tweak", body: "PluribusTooltips/Core.lua", labels: [] },
    { number: 4, state: "open", title: "Pull request masquerading as issue", body: "", pull_request: { url: "https://example.test" } },
    { number: 5, state: "closed", closed_at: "2026-12-05T12:00:00Z", title: "Recently auto-closed issue", body: "PluribusCore/EventRouter.lua", labels: [] },
  ];

  // Explicit #1 without broad scope sticks strictly to #1
  const explicitCands = selectCandidateIssues(issues, {
    commitMessages: ["Fix #1"],
    changedFiles: ["PluribusCore/CharacterManager.lua", "PluribusCore/Storage.lua"],
    explicitIssueNumbers: [1],
    hasBroadScope: false,
  });
  assert.deepEqual(explicitCands.map((i) => i.number), [1]);

  // Prose resolution without explicit #N matches relevant open issues and ignores PRs & closed issues
  const proseCands = selectCandidateIssues(issues, {
    commitMessages: ["Fix CharacterManager nil error"],
    changedFiles: ["PluribusCore/CharacterManager.lua"],
    explicitIssueNumbers: [],
    hasBroadScope: false,
  });
  assert.equal(proseCands[0].number, 1);
  assert.equal(proseCands.some((i) => i.number === 4 || i.number === 5), false);

  assert.equal(isRecentlyClosed(issues[4], Date.parse("2026-12-05T12:05:00Z"), 15), true);
  assert.equal(isRecentlyClosed(issues[4], Date.parse("2026-12-05T13:00:00Z"), 15), false);

  const byNum = new Map(issues.map((i) => [i.number, i]));
  const sha = "abcdef1234567890";
  const marker = formatResolutionMarker(sha);

  // Case A: CI passed -> close #1 (claimed+resolved), comment #2 (claimed+not resolved), ignore #3 (not claimed)
  const actionsPass = decideIssueActions(
    [
      { issueNumber: 1, claimedByCommit: true, resolved: true, confidence: 92, summary: "Added nil guard in CharacterManager.", missingReason: "" },
      { issueNumber: 2, claimedByCommit: true, resolved: false, confidence: 85, summary: "Timer still leaks on logout.", missingReason: "PLAYER_LOGOUT handler does not cancel pending timer." },
      { issueNumber: 3, claimedByCommit: false, resolved: false, confidence: 95, summary: "Not mentioned.", missingReason: "Untouched." },
      { issueNumber: 5, claimedByCommit: true, resolved: true, confidence: 90, summary: "Already auto-closed and verified.", missingReason: "" },
    ],
    { issuesByNumber: byNum, ciPassed: true, commitSha: sha, model: "gemini-3.1-flash-lite" }
  );
  assert.equal(actionsPass.length, 2);
  assert.equal(actionsPass[0].action, "close");
  assert.equal(actionsPass[0].issueNumber, 1);
  assert.match(actionsPass[0].commentBody, new RegExp(marker));
  assert.equal(actionsPass[1].action, "comment_unresolved");
  assert.equal(actionsPass[1].issueNumber, 2);
  assert.match(actionsPass[1].commentBody, /PLAYER_LOGOUT/);

  // Case B: CI failed -> even high-confidence resolved #1 must NOT be closed; comment explains CI failure
  const actionsCiFail = decideIssueActions(
    [
      { issueNumber: 1, claimedByCommit: true, resolved: true, confidence: 95, summary: "Nil guard added.", missingReason: "" },
    ],
    { issuesByNumber: byNum, ciPassed: false, commitSha: sha, model: "gemini-3.1-flash-lite" }
  );
  assert.equal(actionsCiFail.length, 1);
  assert.equal(actionsCiFail[0].action, "comment_unresolved");
  assert.match(actionsCiFail[0].commentBody, /CI quality gate checks \*\*failed\*\*/);

  // Case C: Dedup marker skips duplicate comments on workflow reruns
  const actionsDedup = decideIssueActions(
    [
      { issueNumber: 2, claimedByCommit: true, resolved: false, confidence: 80, summary: "Incomplete.", missingReason: "Missing guard." },
    ],
    {
      issuesByNumber: byNum,
      ciPassed: true,
      commitSha: sha,
      existingCommentsByIssue: { 2: [{ body: `Previous check\n${marker}` }] },
    }
  );
  assert.equal(actionsDedup.length, 0);

  // Router & token cap integration
  const st = createEmptyBudgetState(new Date("2026-12-05T12:00:00Z"), DEFAULT_MODEL_CATALOG);
  const route = selectModelRoute(st, { task: "verify_resolution" }, DEFAULT_MODEL_CATALOG);
  assert.equal(route[0].model, "gemini-3.1-flash-lite");
  assert.equal(route[0].thinkingLevel, THINKING_LEVELS.MEDIUM);
  assert.equal(getMaxOutputTokensForTask("verify_resolution"), 4096);

  // Workflow wiring check in ci-quality-gate.yml
  const ciWf = fs.readFileSync(path.join(REPO_ROOT, ".github", "workflows", "ci-quality-gate.yml"), "utf8");
  assert.match(ciWf, /verify-issue-resolution:/);
  assert.match(ciWf, /verify-issue-resolution\.mjs --check-intent/);
  assert.match(ciWf, /CI_PASSED:\s*\$\{\{\s*needs\.verify\.result == 'success'\s*\}\}/);
});

test("Stable release publisher: graduates beta to release, enables PLURIBUS_IS_RELEASE, and wires workflow cleanly", () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "pluribus-stable-rel-"));
  fs.mkdirSync(path.join(tmp, "PluribusCore", "Core"), { recursive: true });
  fs.writeFileSync(
    path.join(tmp, "PluribusCore", "PluribusCore.toc"),
    "## Interface: 16001\n## Title: PluribusCore\n## Version: 2.2.1-beta.4\nCore/Constants.lua\n",
    "utf8"
  );
  fs.writeFileSync(
    path.join(tmp, "PluribusCore", "Core", "Constants.lua"),
    'PLURIBUS_SUITE_VERSION = "2.2.1-beta.4"\nPLURIBUS_RELEASE_CHANNEL = "beta" -- "alpha" | "beta" | "release"\nPLURIBUS_IS_RELEASE = (PLURIBUS_RELEASE_CHANNEL == "release")\n',
    "utf8"
  );

  const info = bumpAllAddonVersions(tmp, {
    bumpType: "patch",
    channel: "release",
    existingTags: ["v2.2.1-beta.1", "v2.2.1-beta.4"],
  });
  assert.equal(info.next, "2.2.1");
  assert.equal(info.tag, "v2.2.1");
  assert.equal(info.channel, "release");
  assert.equal(info.isRelease, true);

  const updatedToc = fs.readFileSync(path.join(tmp, "PluribusCore", "PluribusCore.toc"), "utf8");
  const updatedConst = fs.readFileSync(path.join(tmp, "PluribusCore", "Core", "Constants.lua"), "utf8");
  assert.match(updatedToc, /^## Version: 2\.2\.1$/m);
  assert.match(updatedConst, /^PLURIBUS_SUITE_VERSION = "2\.2\.1"$/m);
  assert.match(updatedConst, /^PLURIBUS_RELEASE_CHANNEL = "release"/m);
  assert.match(updatedConst, /PLURIBUS_IS_RELEASE = \(PLURIBUS_RELEASE_CHANNEL == "release"\)/);
  fs.rmSync(tmp, { recursive: true, force: true });

  const stableWfPath = path.join(REPO_ROOT, ".github", "workflows", "publish-stable-release.yml");
  assert.equal(fs.existsSync(stableWfPath), true);
  const stableWf = fs.readFileSync(stableWfPath, "utf8");
  assert.match(stableWf, /group:\s*pluribus-main-release-bump/);
  assert.match(stableWf, /channel:\s*"release"/);
  assert.match(stableWf, /npm run test:curseforge/);
  assert.match(stableWf, /npm run test:wow/);
  assert.match(stableWf, /npm test/);
  assert.match(stableWf, /gh workflow run release-curseforge\.yml --ref "\$TAG" -f tag="\$TAG" -f upload_all=true/);
});

test("Suite Release workflow & TOCs: all 11 addons default-enabled, Classic Era gameVersion selection, and tag checkout ref", async () => {
  const { ADDON_DIRS, validateAllAddonTocs } = await import("./lua-validator.mjs");
  const { selectCurseForgeGameVersions } = await import("./curseforge-upload.mjs");

  // 1. All 11 TOCs must explicitly enable on install & load immediately
  const tocCheck = validateAllAddonTocs(REPO_ROOT);
  assert.equal(tocCheck.ok, true, tocCheck.errors.join("; "));
  for (const addon of ADDON_DIRS) {
    const raw = fs.readFileSync(path.join(REPO_ROOT, addon, `${addon}.toc`), "utf8");
    assert.match(raw, /^##\s*DefaultState:\s*enabled\s*$/im, `${addon}.toc missing DefaultState: enabled`);
    assert.match(raw, /^##\s*LoadOnDemand:\s*0\s*$/im, `${addon}.toc missing LoadOnDemand: 0`);
  }

  // 2. CurseForge gameVersion selector prefers newest live Classic 1.x.y (e.g. 1.16.1 over 1.15.9) over PTR/beta or Retail
  const mockVersions = [
    { id: 12000, gameVersionTypeID: 67408, name: "1.15.7", slug: "1-15-7" },
    { id: 12005, gameVersionTypeID: 67408, name: "1.15.8 PTR", slug: "1-15-8-ptr" },
    { id: 12009, gameVersionTypeID: 77522, name: "1.15.8 Beta", slug: "1-15-8-beta" },
    { id: 11990, gameVersionTypeID: 67408, name: "1.15.6", slug: "1-15-6" },
    { id: 13000, gameVersionTypeID: 517, name: "11.1.0", slug: "11-1-0" },
  ];
  assert.deepEqual(selectCurseForgeGameVersions(mockVersions, {}), [12000]);
  assert.deepEqual(selectCurseForgeGameVersions(mockVersions, { CURSEFORGE_GAME_VERSION_IDS: "9999, 10000" }), [9999, 10000]);
  assert.deepEqual(selectCurseForgeGameVersions(mockVersions, { CURSEFORGE_GAME_VERSION_NAME: "1.15.6" }), [11990]);

  // Regression: 1.16.1 must be chosen over 1.15.9 (both under 67408 and under a new Classic type ID), while ignoring 1.16.2 PTR/Beta
  const mock116Versions = [
    { id: 12100, gameVersionTypeID: 67408, name: "1.15.9", slug: "1-15-9" },
    { id: 12150, gameVersionTypeID: 67408, name: "1.16.1", slug: "1-16-1" },
    { id: 12155, gameVersionTypeID: 67408, name: "1.16.2 PTR", slug: "1-16-2-ptr" },
    { id: 12160, gameVersionTypeID: 77522, name: "1.16.2 Beta", slug: "1-16-2-beta" },
    { id: 13200, gameVersionTypeID: 517, name: "11.2.0", slug: "11-2-0" },
  ];
  assert.deepEqual(selectCurseForgeGameVersions(mock116Versions, {}), [12150]);
  // Even if CurseForge lists 1.16.1 under a distinct non-67408 live Classic type ID while 1.15.9 is 67408, 1.16.1 still wins
  const mock116NewType = [
    { id: 12100, gameVersionTypeID: 67408, name: "1.15.9", slug: "1-15-9" },
    { id: 12200, gameVersionTypeID: 81000, name: "1.16.1", slug: "1-16-1" },
    { id: 12210, gameVersionTypeID: 81000, name: "1.16.1 XPTR", slug: "1-16-1-xptr" },
  ];
  assert.deepEqual(selectCurseForgeGameVersions(mock116NewType, {}), [12200]);
  // On exact version tie, official Classic Era (67408) wins over other type IDs
  const mock116Tie = [
    { id: 12299, gameVersionTypeID: 81000, name: "1.16.1", slug: "1-16-1-alt" },
    { id: 12150, gameVersionTypeID: 67408, name: "1.16.1", slug: "1-16-1" },
  ];
  assert.deepEqual(selectCurseForgeGameVersions(mock116Tie, {}), [12150]);

  // 3. Workflow fixes: checkout requested tag ref, non-blocking CF upload before GH release, versionsort.suffix=-
  const relWf = fs.readFileSync(path.join(REPO_ROOT, ".github", "workflows", "release-curseforge.yml"), "utf8");
  const refMatches = relWf.match(/ref:\s*\$\{\{\s*github\.event\.inputs\.tag \|\| github\.ref\s*\}\}/g) || [];
  assert.equal(refMatches.length, 3, "Expected all 3 release-curseforge.yml jobs to checkout inputs.tag || github.ref");
  assert.match(relWf, /id:\s*cf_upload/);
  assert.match(relWf, /Verify CurseForge upload succeeded/);

  const cfUploadSrc = fs.readFileSync(path.join(REPO_ROOT, "scripts", "gemini-agent", "curseforge-upload.mjs"), "utf8");
  assert.match(cfUploadSrc, /versionsort\.suffix=-/);

  const ciWf = fs.readFileSync(path.join(REPO_ROOT, ".github", "workflows", "ci-quality-gate.yml"), "utf8");
  const dbWf = fs.readFileSync(path.join(REPO_ROOT, ".github", "workflows", "db-update-release.yml"), "utf8");
  assert.match(ciWf, /git config versionsort\.suffix -/);
  assert.match(dbWf, /git config versionsort\.suffix -/);
});

test("Zero-AI optimizations: deterministic changelog, deterministic triage, deterministic resolution verifier, and test-gap issue payloads", async () => {
  const { buildDeterministicChangelog } = await import("./curseforge-upload.mjs");
  const { deterministicTriageIssue } = await import("./triage.mjs");
  const { buildAuditIssuePayload } = await import("./continuous-audit.mjs");
  const { buildFailureIssuePayload } = await import("./report-ci-failure.mjs");

  // 1. Deterministic CurseForge changelog groups fixes, perf/compat, and improvements & filters release-bump noise
  const log = [
    "- chore(release): bump to v2.2.5-beta.1 [skip release] (aaa1111)",
    "- fix(economy): remove Lua 5.2 frontier pattern in HiveTax (bbb2222)",
    "- perf(tooltips): cache active quest log for 500ms (ccc3333)",
    "- feat(nav): add waypoint export button (ddd4444)",
  ].join("\n");
  const changelog = buildDeterministicChangelog("v2.2.5", "release", log);
  assert.match(changelog, /### Fixes/);
  assert.match(changelog, /### Performance & Classic 1\.60\.1 Compatibility/);
  assert.match(changelog, /### Improvements/);
  assert.equal(changelog.includes("chore(release)"), false);

  // 2. Deterministic issue triage classifies clear bug/perf/compat/needs-info (DE & EN) with 0 AI calls, defers questions
  const compatTriage = deterministicTriageIssue({
    title: "Lua error in HiveTax on 1.60.1",
    body: "PluribusEconomy/Modules/HiveTax.lua:1106: invalid pattern capture %f[%A] attempt to call nil",
  });
  assert.equal(compatTriage.confident, true);
  assert.equal(compatTriage.type, "compat");
  assert.equal(compatTriage.needsMoreInfo, false);
  assert.ok(compatTriage.addons.includes("PluribusEconomy"));

  const perfTriage = deterministicTriageIssue({
    title: "FPS drops in 40-man raid OnUpdate",
    body: "PluribusRaid CombatMeter causes severe FPS lag and memory allocation stutter during boss fights.",
  });
  assert.equal(perfTriage.confident, true);
  assert.equal(perfTriage.type, "performance");
  assert.ok(perfTriage.addons.includes("PluribusRaid"));

  const vagueDeBug = deterministicTriageIssue({
    title: "Fehler im Addon",
    body: "Funktioniert nicht.",
  });
  assert.equal(vagueDeBug.confident, true);
  assert.equal(vagueDeBug.needsMoreInfo, true);
  assert.match(vagueDeBug.responseMessage, /\/plberrors/);

  const pureQuestion = deterministicTriageIssue({
    title: "How do I configure custom raid cooldown groups?",
    body: "I want to group my healers separately.",
  });
  assert.equal(pureQuestion.confident, false);

  // 3. Deterministic push issue-resolution verifier handles failed CI and verified auto-audit fixes with 0 AI tokens
  const staticIssue = {
    number: 88,
    state: "open",
    title: "[Auto-Audit] Lua 5.2+ frontier pattern in HiveTax.lua",
    body: [
      "<!-- pluribus-auto-audit -->",
      "<!-- pluribus-static-rule:lua51_frontier_pattern -->",
      "- **Target File:** `PluribusEconomy/Modules/HiveTax.lua`",
      "### Code Evidence",
      "```lua",
      `local g = s:match("(%d+)g%f[%A]")`,
      "```",
    ].join("\n"),
  };
  const ambiguousIssue = {
    number: 89,
    state: "open",
    title: "Improve guild calendar UX",
    body: "Would be nice to sort events differently.",
  };

  const ciFailEval = evaluateDeterministicResolution([staticIssue], {
    changedFiles: ["PluribusEconomy/Modules/HiveTax.lua"],
    diffText: "",
    ciPassed: false,
    explicitIssueNumbers: [88],
    commitSha: "deadbeef1234",
    repoRoot: REPO_ROOT,
  });
  assert.equal(ciFailEval.remainingCandidates.length, 0);
  assert.equal(ciFailEval.deterministicActions.length, 1);
  assert.equal(ciFailEval.deterministicActions[0].action, "comment_unresolved");

  const passEval = evaluateDeterministicResolution([staticIssue, ambiguousIssue], {
    changedFiles: ["PluribusEconomy/Modules/HiveTax.lua"],
    diffText: [
      "diff --git a/PluribusEconomy/Modules/HiveTax.lua b/PluribusEconomy/Modules/HiveTax.lua",
      "--- a/PluribusEconomy/Modules/HiveTax.lua",
      "+++ b/PluribusEconomy/Modules/HiveTax.lua",
      '- local g = s:match("(%d+)g%f[%A]")',
      '+ local g = padded:match("(%d+)%s*[gG][^%a]")',
    ].join("\n"),
    ciPassed: true,
    explicitIssueNumbers: [88, 89],
    commitSha: "cafebabe5678",
    repoRoot: REPO_ROOT,
  });
  assert.equal(passEval.deterministicActions.length, 1);
  assert.equal(passEval.deterministicActions[0].action, "close");
  assert.equal(passEval.deterministicActions[0].issueNumber, 88);
  assert.deepEqual(passEval.remainingCandidates.map((c) => c.number), [89]);

  // 4. Auto-audit issue payload explicitly highlights uncovered test gaps and zero-AI static discoveries
  const syntheticModFile = ["PluribusCore", "Modules", `Uncovered${"Synthetic"}.lua`].join("/");
  const gapPayload = buildAuditIssuePayload(
    {
      title: "Per-frame table allocation in synthetic module",
      file: syntheticModFile,
      addon: "PluribusCore",
      type: "performance",
      priority: "high",
      complexity: 2,
      confidence: 95,
      fingerprint: "fp1234567890",
      description: "Allocates tables every OnUpdate frame.",
      evidence: "function SynthMod:OnUpdate() local t = {} end",
      suggestedFix: "Reuse module-level table.",
    },
    null,
    { repoRoot: REPO_ROOT }
  );
  assert.match(gapPayload.body, /### Test & Simulator Coverage Gap/);
  assert.match(gapPayload.body, /NOT YET COVERED/);
  assert.ok(gapPayload.labels.includes("test-gap"));

  const staticPayload = buildAuditIssuePayload(
    {
      title: "Lua 5.2+ frontier pattern in HiveTax.lua",
      file: "PluribusEconomy/Modules/HiveTax.lua",
      addon: "PluribusEconomy",
      type: "compat",
      priority: "high",
      complexity: 2,
      confidence: 100,
      fingerprint: "fp9999999999",
      ruleId: "lua51_frontier_pattern",
      source: "deterministic-static",
      description: "Uses Lua 5.2+ %f[] frontier pattern.",
      evidence: 's:match("(%d+)g%f[%A]")',
      suggestedFix: "Use Lua 5.1-compatible pattern.",
    },
    null,
    { repoRoot: REPO_ROOT }
  );
  assert.match(staticPayload.body, /Zero-AI deterministic checker/);
  assert.match(staticPayload.body, /<!-- pluribus-static-rule:lua51_frontier_pattern -->/);
  assert.ok(staticPayload.labels.includes("source:static-audit"));

  // 5. CI failure payload includes detected Lua files and coverage analysis
  const ciPayload = buildFailureIssuePayload({
    failedChecks: ["WoW 1.60.1 API Simulator"],
    logExcerpts: {
      "WoW 1.60.1 API Simulator": "[LUA ERROR] PluribusEconomy/Modules/HiveTax.lua:1106: malformed pattern",
    },
    sha: "1234567890abcdef",
    repoRoot: REPO_ROOT,
  });
  assert.deepEqual(ciPayload.affectedFiles, ["PluribusEconomy/Modules/HiveTax.lua"]);
  assert.match(ciPayload.body, /### Test & Simulator Coverage/);
});

test("Release recovery & atomic tag pusher: recovers untagged stable version, retries atomic pushes, and falls back to GitHub API", async () => {
  const { computeNextUnusedVersion } = await import("./version.mjs");
  const {
    parseLsRemoteTagOutput,
    isNonRetryableGitPushError,
    pushBranchAndTag,
  } = await import("./push-release-tag.mjs");

  // 1. Untagged stable release recovery: main already at 2.3.2 without v2.3.2 tag -> reuses 2.3.2
  assert.equal(
    computeNextUnusedVersion("2.3.2", {
      bumpType: "patch",
      channel: "release",
      existingTags: ["v2.3.1", "v2.3.2-beta.2"],
      recoverUntaggedRelease: true,
    }),
    "2.3.2"
  );
  // Once v2.3.2 exists as a tag, next patch release advances normally to 2.3.3
  assert.equal(
    computeNextUnusedVersion("2.3.2", {
      bumpType: "patch",
      channel: "release",
      existingTags: ["v2.3.1", "v2.3.2"],
      recoverUntaggedRelease: true,
    }),
    "2.3.3"
  );
  // Explicit minor bump still advances to 2.4.0
  assert.equal(
    computeNextUnusedVersion("2.3.2", {
      bumpType: "minor",
      channel: "release",
      existingTags: ["v2.3.1"],
      recoverUntaggedRelease: true,
    }),
    "2.4.0"
  );

  // 2. ls-remote parser handles annotated & peeled SHAs
  const parsed = parseLsRemoteTagOutput(
    "aaaa1111\trefs/tags/v2.3.2\nbbbb2222\trefs/tags/v2.3.2^{}\n",
    "v2.3.2"
  );
  assert.equal(parsed.exists, true);
  assert.equal(parsed.refSha, "aaaa1111");
  assert.equal(parsed.peeledSha, "bbbb2222");
  assert.equal(isNonRetryableGitPushError("! [remote rejected] v2.3.2 -> v2.3.2 (failed)"), false);
  assert.equal(isNonRetryableGitPushError("remote: error: GH013: Repository rule violations found"), true);

  // 3. Atomic push retries transient remote rejection without mutating main separately
  const gitCalls = [];
  let pushAttempts = 0;
  const atomicRes = await pushBranchAndTag({
    repoRoot: REPO_ROOT,
    branch: "main",
    tag: "v2.3.3",
    message: "Stable v2.3.3",
    maxAttempts: 3,
    retryDelayMs: 0,
    log: () => {},
    execGit: (args) => {
      gitCalls.push(args.join(" "));
      if (args[0] === "rev-parse" && args[1] === "HEAD") return { ok: true, stdout: "head1111\n", stderr: "" };
      if (args[0] === "rev-parse" && args[1] === "origin/main") return { ok: true, stdout: "base0000\n", stderr: "" };
      if (args[0] === "ls-remote") return { ok: true, stdout: "", stderr: "" };
      if (args[0] === "rev-parse" && args[1] === "-q") return { ok: false, stdout: "", stderr: "" };
      if (args[0] === "tag") return { ok: true, stdout: "", stderr: "" };
      if (args[0] === "push") {
        pushAttempts++;
        if (pushAttempts === 1) {
          return { ok: false, stdout: "", stderr: "! [remote rejected] v2.3.3 -> v2.3.3 (failed)" };
        }
        return { ok: true, stdout: "", stderr: "" };
      }
      return { ok: true, stdout: "", stderr: "" };
    },
  });
  assert.equal(atomicRes.status, "pushed_git_atomic");
  assert.equal(atomicRes.attempts, 2);
  assert.ok(gitCalls.includes("push --atomic origin main refs/tags/v2.3.3"));

  // 4. Recovery mode (HEAD already on origin/main) falls back to GitHub REST API when git push fails
  const apiUrls = [];
  const apiRes = await pushBranchAndTag({
    repoRoot: REPO_ROOT,
    branch: "main",
    tag: "v2.3.2",
    message: "Official stable release v2.3.2",
    repo: "pemabr/PluribusSuite",
    token: "test-token",
    maxAttempts: 2,
    retryDelayMs: 0,
    log: () => {},
    execGit: (args) => {
      if (args[0] === "rev-parse" && args[1] === "HEAD") return { ok: true, stdout: "e72a73f0\n", stderr: "" };
      if (args[0] === "rev-parse" && args[1] === "origin/main") return { ok: true, stdout: "e72a73f0\n", stderr: "" };
      if (args[0] === "ls-remote") return { ok: true, stdout: "", stderr: "" };
      if (args[0] === "rev-parse" && args[1] === "-q") return { ok: false, stdout: "", stderr: "" };
      if (args[0] === "tag" || args[0] === "fetch") return { ok: true, stdout: "", stderr: "" };
      if (args[0] === "push") {
        return { ok: false, stdout: "", stderr: "! [remote rejected] v2.3.2 -> v2.3.2 (failed)" };
      }
      return { ok: true, stdout: "", stderr: "" };
    },
    fetchFn: async (url) => {
      apiUrls.push(url);
      if (url.endsWith("/git/tags")) {
        return { ok: true, status: 201, text: async () => JSON.stringify({ sha: "tagobj999" }) };
      }
      if (url.endsWith("/git/refs")) {
        return { ok: true, status: 201, text: async () => JSON.stringify({ ref: "refs/tags/v2.3.2" }) };
      }
      return { ok: false, status: 500, text: async () => "unexpected" };
    },
  });
  assert.equal(apiRes.status, "pushed_api");
  assert.equal(apiRes.tagKind, "annotated");
  assert.equal(apiUrls.length, 2);

  // 5. Ruleset rejection surfaces clear actionable diagnostic and cleans local tag
  const deletedTags = [];
  await assert.rejects(
    () =>
      pushBranchAndTag({
        repoRoot: REPO_ROOT,
        branch: "main",
        tag: "v2.3.2",
        repo: "pemabr/PluribusSuite",
        token: "test-token",
        maxAttempts: 1,
        retryDelayMs: 0,
        log: () => {},
        execGit: (args) => {
          if (args[0] === "rev-parse" && args[1] === "HEAD") return { ok: true, stdout: "e72a73f0\n", stderr: "" };
          if (args[0] === "rev-parse" && args[1] === "origin/main") return { ok: true, stdout: "e72a73f0\n", stderr: "" };
          if (args[0] === "ls-remote") return { ok: true, stdout: "", stderr: "" };
          if (args[0] === "rev-parse" && args[1] === "-q") return { ok: false, stdout: "", stderr: "" };
          if (args[0] === "tag" && args[1] === "-d") {
            deletedTags.push(args[2]);
            return { ok: true, stdout: "", stderr: "" };
          }
          if (args[0] === "tag") return { ok: true, stdout: "", stderr: "" };
          if (args[0] === "push") {
            return { ok: false, stdout: "", stderr: "! [remote rejected] v2.3.2 -> v2.3.2 (failed)" };
          }
          return { ok: true, stdout: "", stderr: "" };
        },
        fetchFn: async () => ({
          ok: false,
          status: 422,
          text: async () => JSON.stringify({ message: "Repository rule violations found: Cannot create tag" }),
        }),
      }),
    /RELEASE_TOKEN|Repository rule violations/
  );
  assert.deepEqual(deletedTags, ["v2.3.2"]);

  // 6. All three release workflows delegate tag pushing to push-release-tag.mjs and support RELEASE_TOKEN
  for (const wfName of ["publish-stable-release.yml", "ci-quality-gate.yml", "db-update-release.yml"]) {
    const src = fs.readFileSync(path.join(REPO_ROOT, ".github", "workflows", wfName), "utf8");
    assert.match(src, /scripts\/gemini-agent\/push-release-tag\.mjs/, `${wfName} should use push-release-tag.mjs`);
    assert.match(src, /secrets\.RELEASE_TOKEN \|\| secrets\.GITHUB_TOKEN/, `${wfName} should support RELEASE_TOKEN`);
  }
});

test("Local Qwen 3.5 AI client & self-hosted runner workflows: schema conversion, <think> stripping, /models discovery, and workflow wiring", async () => {
  const {
    DEFAULT_LOCAL_AI_BASE_URL,
    isLocalAiConfigured,
    hasConfiguredAiProvider,
    stripThinkingTags,
    convertGeminiSchemaToJsonSchema,
    resolveLocalModelId,
    createLocalOpenAIClient,
    createGeminiClient,
    generateWithBudget,
  } = await import("./gemini-client.mjs");
  const { getModelCatalog } = await import("./budget.mjs");

  // 1. Provider detection works without GEMINI_API_KEY when local endpoint is configured
  assert.equal(DEFAULT_LOCAL_AI_BASE_URL, "http://localhost:1235/v1");
  assert.equal(isLocalAiConfigured({ LOCAL_AI_BASE_URL: "http://localhost:1235/v1" }), true);
  assert.equal(isLocalAiConfigured({ AI_PROVIDER: "local" }), true);
  assert.equal(isLocalAiConfigured({ AI_PROVIDER: "gemini", LOCAL_AI_BASE_URL: "http://localhost:1235/v1" }), false);
  assert.equal(hasConfiguredAiProvider({ LOCAL_AI_BASE_URL: "http://localhost:1235/v1" }), true);
  assert.equal(hasConfiguredAiProvider({}), false);

  const autoClient = createGeminiClient(undefined, {
    AI_PROVIDER: "local",
    LOCAL_AI_BASE_URL: "http://localhost:1235/v1",
  });
  assert.equal(autoClient.__isLocalOpenAI, true);
  assert.equal(autoClient.baseUrl, "http://localhost:1235/v1");

  const localCatalog = getModelCatalog({
    AI_PROVIDER: "local",
    LOCAL_AI_BASE_URL: "http://localhost:1235/v1",
    LOCAL_AI_MODEL: "qwen3.5",
  });
  assert.equal(localCatalog["qwen3.5"]?.isLocal, true);
  assert.equal(localCatalog["qwen3.5"]?.tier, 0);

  // 2. Qwen 3.5 <think> tag stripping & JSON extraction
  const qwenRaw = `<think>\nChecking Lua 5.1 frontier pattern in HiveTax.lua...\n</think>\n\`\`\`json\n{"findings":[{"title":"Bug"}],"summary":"Found 1 bug"}\n\`\`\``;
  assert.equal(stripThinkingTags(qwenRaw).startsWith("```json"), true);
  assert.deepEqual(parseModelJson(qwenRaw), {
    findings: [{ title: "Bug" }],
    summary: "Found 1 bug",
  });

  // 3. Gemini Type.* schema converts to strict OpenAI JSON Schema
  const converted = convertGeminiSchemaToJsonSchema({
    type: "OBJECT",
    properties: {
      findings: {
        type: "ARRAY",
        items: {
          type: "OBJECT",
          properties: {
            title: { type: "STRING", description: "Issue title" },
            confidence: { type: "INTEGER" },
          },
          required: ["title", "confidence"],
        },
      },
    },
    required: ["findings"],
  });
  assert.equal(converted.type, "object");
  assert.equal(converted.additionalProperties, false);
  assert.equal(converted.properties.findings.type, "array");
  assert.equal(converted.properties.findings.items.type, "object");
  assert.equal(converted.properties.findings.items.additionalProperties, false);
  assert.equal(converted.properties.findings.items.properties.confidence.type, "integer");

  // 4. Auto-discovers loaded Qwen 3.5 model from /models and gracefully downgrades response_format
  const seenRequests = [];
  let chatCalls = 0;
  const mockFetch = async (url, init = {}) => {
    seenRequests.push({ url, method: init.method, body: init.body ? JSON.parse(init.body) : null });
    if (url.endsWith("/models")) {
      return {
        ok: true,
        status: 200,
        json: async () => ({ data: [{ id: "llama-3.2" }, { id: "qwen/qwen3.5-35b-a3b" }] }),
      };
    }
    chatCalls++;
    if (chatCalls === 1) {
      return {
        ok: false,
        status: 400,
        text: async () => '{"error":"response_format json_schema is unsupported"}',
      };
    }
    return {
      ok: true,
      status: 200,
      json: async () => ({
        choices: [
          {
            finish_reason: "stop",
            message: {
              content: '<think>verifying issue</think>{"verdicts":[{"issueNumber":12,"resolved":true}]}',
            },
          },
        ],
        usage: { prompt_tokens: 420, completion_tokens: 80, total_tokens: 500 },
      }),
    };
  };

  const discovered = await resolveLocalModelId({
    baseUrl: "http://localhost:1235/v1",
    fetchFn: mockFetch,
    skipCache: true,
  });
  assert.equal(discovered, "qwen/qwen3.5-35b-a3b");

  const localAi = createLocalOpenAIClient({
    baseUrl: "http://localhost:1235/v1",
    fetchFn: mockFetch,
  });
  const budgetState = createEmptyBudgetState(new Date("2026-12-07T12:00:00Z"), DEFAULT_MODEL_CATALOG);
  const res = await generateWithBudget({
    ai: localAi,
    budgetState,
    task: "verify_resolution",
    systemInstruction: "Verify fix.",
    contents: "Diff contents",
    responseSchema: {
      type: "OBJECT",
      properties: { verdicts: { type: "ARRAY", items: { type: "OBJECT", properties: {} } } },
      required: ["verdicts"],
    },
    env: { AI_PROVIDER: "local", LOCAL_AI_BASE_URL: "http://localhost:1235/v1" },
  });
  assert.equal(res.provider, "local");
  assert.equal(res.model, "qwen/qwen3.5-35b-a3b");
  assert.deepEqual(res.parsed, { verdicts: [{ issueNumber: 12, resolved: true }] });
  assert.equal(res.usage.totalTokenCount, 500);
  assert.equal(budgetState.models["qwen/qwen3.5-35b-a3b"].requestsToday, 1);

  const chatReqs = seenRequests.filter((r) => r.url.endsWith("/chat/completions"));
  assert.equal(chatReqs.length, 2);
  assert.equal(chatReqs[0].body.response_format.type, "json_schema");
  assert.equal(chatReqs[1].body.response_format.type, "json_object");

  // 5. All 6 cloud workflows target GitHub-hosted ubuntu-latest (zero local AI/self-hosted),
  //    while local-db-sync.yml runs ONLY the lightweight Python WoW DB/NavMesh extractor on self-hosted.
  const wfDir = path.join(REPO_ROOT, ".github", "workflows");
  const allWorkflows = fs.readdirSync(wfDir).filter((f) => f.endsWith(".yml")).sort();
  assert.equal(allWorkflows.length, 7);

  const cloudWorkflows = allWorkflows.filter((f) => f !== "local-db-sync.yml");
  assert.equal(cloudWorkflows.length, 6);
  for (const wfName of cloudWorkflows) {
    const src = fs.readFileSync(path.join(wfDir, wfName), "utf8");
    assert.match(src, /runs-on:\s*ubuntu-latest/, `${wfName} must run on GitHub-hosted ubuntu-latest`);
    assert.doesNotMatch(src, /runs-on:\s*self-hosted/, `${wfName} must not target self-hosted runner`);
    assert.doesNotMatch(src, /LOCAL_AI_BASE_URL/, `${wfName} must not default to local AI endpoint`);
    assert.doesNotMatch(src, /AI_PROVIDER:\s*.*'local'/, `${wfName} must not default AI_PROVIDER to local`);
  }

  const localDbWf = fs.readFileSync(path.join(wfDir, "local-db-sync.yml"), "utf8");
  assert.match(localDbWf, /check-runner:/, "local-db-sync.yml must probe whether the self-hosted runner is online first");
  assert.match(localDbWf, /\/actions\/runners/, "local-db-sync.yml must query GitHub runners API before dispatching self-hosted job");
  assert.match(localDbWf, /needs:\s*check-runner/, "update-local-db must wait for check-runner online verdict");
  assert.match(localDbWf, /runs-on:\s*self-hosted/, "local-db-sync.yml must run on self-hosted runner to read local WoW files");
  assert.match(localDbWf, /tools\/update_pluribus\.py/, "local-db-sync.yml must invoke tools/update_pluribus.py");
  assert.match(localDbWf, /PluribusDB\/PluribusDB\.toc/, "local-db-sync.yml must exclude PluribusDB.toc from staging");
  assert.match(localDbWf, /shell:\s*powershell/, "local-db-sync.yml must use native PowerShell on Windows (no WSL dependency)");
  assert.doesNotMatch(localDbWf, /LOCAL_AI_BASE_URL|GEMINI_API_KEY/, "local-db-sync.yml must not run any AI/LLM workloads");

  // 6. Native Node HTTP SSE streaming (no undici 300s headersTimeout), local token caps, and chat_template_kwargs downgrade
  const {
    getLocalMaxOutputTokensForTask,
    parseOpenAIChatPayload,
    isTransientUnavailableError: isTransientLocal,
  } = await import("./gemini-client.mjs");
  assert.equal(getLocalMaxOutputTokensForTask("continuous_audit", {}), 2048);
  assert.equal(getLocalMaxOutputTokensForTask("triage", {}), 1024);
  assert.equal(getLocalMaxOutputTokensForTask("continuous_audit", { LOCAL_AI_MAX_TOKENS: "3072" }), 3072);

  const undiciTimeoutErr = new TypeError("fetch failed");
  undiciTimeoutErr.cause = { code: "UND_ERR_HEADERS_TIMEOUT" };
  assert.equal(isTransientLocal(undiciTimeoutErr), false);

  const sseParsed = parseOpenAIChatPayload(
    [
      'data: {"choices":[{"delta":{"reasoning_content":"checking..."}}]}',
      'data: {"choices":[{"delta":{"content":"{\\"findings\\":[],"}}]}',
      'data: {"choices":[{"delta":{"content":"\\"summary\\":\\"clean\\"}" },"finish_reason":"stop"}],"usage":{"prompt_tokens":120,"completion_tokens":15,"total_tokens":135}}',
      "data: [DONE]",
    ].join("\n\n"),
    "text/event-stream"
  );
  assert.equal(sseParsed.rawContent, '{"findings":[],"summary":"clean"}');
  assert.equal(sseParsed.reasoningContent, "checking...");
  assert.equal(sseParsed.finishReason, "stop");
  assert.equal(sseParsed.usage.total_tokens, 135);

  const httpMod = await import("node:http");
  const serverReqs = [];
  const server = httpMod.createServer((req, res) => {
    let raw = "";
    req.on("data", (c) => (raw += c));
    req.on("end", () => {
      const parsedBody = raw ? JSON.parse(raw) : null;
      serverReqs.push({ url: req.url, body: parsedBody });
      if (parsedBody?.chat_template_kwargs) {
        res.writeHead(400, { "Content-Type": "application/json" });
        res.end(JSON.stringify({ error: "Unknown field chat_template_kwargs" }));
        return;
      }
      res.writeHead(200, { "Content-Type": "text/event-stream" });
      res.write('data: {"choices":[{"delta":{"content":"{\\"findings\\":[],"}}]}\n\n');
      res.write('data: {"choices":[{"delta":{"content":"\\"summary\\":\\"ok\\"}" },"finish_reason":"stop"}],"usage":{"prompt_tokens":200,"completion_tokens":20,"total_tokens":220}}\n\n');
      res.write("data: [DONE]\n\n");
      res.end();
    });
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  try {
    const port = server.address().port;
    const nativeClient = createLocalOpenAIClient({
      baseUrl: `http://127.0.0.1:${port}/v1`,
      model: "qwen3.5",
    });
    const streamRes = await generateWithBudget({
      ai: nativeClient,
      budgetState: createEmptyBudgetState(new Date("2026-12-07T12:00:00Z"), DEFAULT_MODEL_CATALOG),
      task: "continuous_audit",
      systemInstruction: "Audit Lua.",
      contents: "local x = 1",
      responseSchema: {
        type: "OBJECT",
        properties: {
          findings: { type: "ARRAY", items: { type: "OBJECT", properties: {} } },
          summary: { type: "STRING" },
        },
        required: ["findings", "summary"],
      },
      env: { AI_PROVIDER: "local", LOCAL_AI_BASE_URL: `http://127.0.0.1:${port}/v1`, LOCAL_AI_MODEL: "qwen3.5" },
    });
    assert.deepEqual(streamRes.parsed, { findings: [], summary: "ok" });
    assert.equal(streamRes.usage.totalTokenCount, 220);
    assert.equal(serverReqs.length, 2);
    assert.equal(serverReqs[0].body.stream, true);
    assert.equal(serverReqs[0].body.max_tokens, 2048);
    assert.deepEqual(serverReqs[0].body.chat_template_kwargs, { enable_thinking: false });
    assert.equal(serverReqs[1].body.chat_template_kwargs, undefined);
  } finally {
    await new Promise((resolve) => server.close(resolve));
  }
});

test("Ollama-to-LM Studio sync script links GGUF models & projectors with hardlinks, skips non-GGUF, and is idempotent", async () => {
  const {
    detectLmStudioModelsDir,
    discoverOllamaModels,
    syncOllamaToLmStudio,
  } = await import("../../tools/sync_ollama_to_lmstudio.mjs");

  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "pluribus-ollama-lms-"));
  const fakeHome = path.join(tmp, "home");
  const ollamaDir = path.join(fakeHome, ".ollama", "models");
  const blobsDir = path.join(ollamaDir, "blobs");
  const manifestsDir = path.join(ollamaDir, "manifests", "registry.ollama.ai", "library");
  const customLmsDir = path.join(tmp, "custom-lms-models");

  fs.mkdirSync(blobsDir, { recursive: true });
  fs.mkdirSync(path.join(manifestsDir, "qwen3.5"), { recursive: true });
  fs.mkdirSync(path.join(manifestsDir, "non-gguf-model"), { recursive: true });
  fs.mkdirSync(path.join(fakeHome, ".lmstudio"), { recursive: true });
  fs.writeFileSync(
    path.join(fakeHome, ".lmstudio", "settings.json"),
    JSON.stringify({ downloadsFolder: customLmsDir }),
    "utf8"
  );

  // Valid GGUF model blob + valid GGUF vision projector blob + invalid non-GGUF blob
  const ggufModelBlob = path.join(blobsDir, "sha256-aaaa1111");
  const ggufProjBlob = path.join(blobsDir, "sha256-bbbb2222");
  const badBlob = path.join(blobsDir, "sha256-cccc3333");
  fs.writeFileSync(ggufModelBlob, Buffer.concat([Buffer.from("GGUF"), Buffer.from([3, 0, 0, 0, 42])]));
  fs.writeFileSync(ggufProjBlob, Buffer.concat([Buffer.from("GGUF"), Buffer.from([3, 0, 0, 0, 99])]));
  fs.writeFileSync(badBlob, Buffer.from("NOT_A_GGUF_PAYLOAD"));

  fs.writeFileSync(
    path.join(manifestsDir, "qwen3.5", "latest"),
    JSON.stringify({
      layers: [
        { mediaType: "application/vnd.ollama.image.model", digest: "sha256:aaaa1111", size: 9 },
        { mediaType: "application/vnd.ollama.image.projector", digest: "sha256:bbbb2222", size: 9 },
      ],
    }),
    "utf8"
  );
  fs.writeFileSync(
    path.join(manifestsDir, "non-gguf-model", "latest"),
    JSON.stringify({
      layers: [{ mediaType: "application/vnd.ollama.image.model", digest: "sha256:cccc3333", size: 18 }],
    }),
    "utf8"
  );

  assert.equal(detectLmStudioModelsDir({}, fakeHome), customLmsDir);
  assert.equal(discoverOllamaModels(ollamaDir).length, 2);

  // First sync: hardlinks qwen3.5 + mmproj, skips non-gguf
  const first = syncOllamaToLmStudio({ ollamaDir, lmStudioDir: customLmsDir, log: () => {} });
  assert.equal(first.discovered, 2);
  assert.equal(first.linked, 1);
  assert.equal(first.projectorsLinked, 1);
  assert.equal(first.skippedNonGguf, 1);

  const expectedModel = path.join(customLmsDir, "Ollama", "qwen3.5", "qwen3.5-latest.gguf");
  const expectedProj = path.join(customLmsDir, "Ollama", "qwen3.5", "mmproj-qwen3.5-latest.gguf");
  assert.equal(fs.existsSync(expectedModel), true);
  assert.equal(fs.existsSync(expectedProj), true);
  assert.equal(fs.statSync(expectedModel).ino, fs.statSync(ggufModelBlob).ino);

  // Second sync: idempotent (unchanged)
  const second = syncOllamaToLmStudio({ ollamaDir, lmStudioDir: customLmsDir, log: () => {} });
  assert.equal(second.linked, 0);
  assert.equal(second.unchanged, 1);
  assert.equal(second.projectorsLinked, 0);

  fs.rmSync(tmp, { recursive: true, force: true });
});



