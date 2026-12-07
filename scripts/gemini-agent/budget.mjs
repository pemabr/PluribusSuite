import fs from "node:fs";
import path from "node:path";

/**
 * Default free-tier model catalog and conservative daily/minute quotas.
 * Daily quotas on Google AI Studio reset at 00:00 Pacific Time (America/Los_Angeles).
 * Users can override quotas or model IDs via GEMINI_MODEL_TIERS_JSON repo variable.
 */
export const DEFAULT_MODEL_CATALOG = {
  "gemini-3.1-flash-lite": {
    tier: 1,
    label: "Flash-Lite (High Quota / Triage & Simple Tasks)",
    rpd: 1000,
    rpm: 15,
    tpm: 250000,
    tpd: 1500000,
    supportsMinimalThinking: true,
    supportsXHighThinking: false,
    isGemini4: false,
  },
  "gemini-4-hydrogen": {
    tier: 2,
    label: "Gemini 4 Hydrogen (Coding, Debugging & Deep Reasoning)",
    rpd: 250,
    rpm: 10,
    tpm: 250000,
    tpd: 1000000,
    supportsMinimalThinking: false,
    supportsXHighThinking: true,
    isGemini4: true,
  },
};

const PACIFIC_TZ = "America/Los_Angeles";

/**
 * Resolve model catalog, merging optional JSON overrides from env.
 */
export function getModelCatalog(env = process.env) {
  const catalog = structuredClone(DEFAULT_MODEL_CATALOG);

  if (env.GEMINI_LITE_MODEL && env.GEMINI_LITE_MODEL !== "gemini-3.1-flash-lite") {
    catalog[env.GEMINI_LITE_MODEL] = {
      ...catalog["gemini-3.1-flash-lite"],
      label: `Custom Lite (${env.GEMINI_LITE_MODEL})`,
    };
  }
  if (env.GEMINI_STD_MODEL && env.GEMINI_STD_MODEL !== "gemini-4-hydrogen") {
    catalog[env.GEMINI_STD_MODEL] = {
      ...catalog["gemini-4-hydrogen"],
      label: `Custom Standard (${env.GEMINI_STD_MODEL})`,
    };
  }
  if (env.GEMINI_DEEP_MODEL && !catalog[env.GEMINI_DEEP_MODEL]) {
    catalog[env.GEMINI_DEEP_MODEL] = {
      tier: 3,
      label: `Custom Deep (${env.GEMINI_DEEP_MODEL})`,
      rpd: 100,
      rpm: 5,
      tpm: 250000,
      tpd: 500000,
      supportsMinimalThinking: false,
      supportsXHighThinking: env.GEMINI_DEEP_MODEL.startsWith("gemini-4-hydrogen"),
      isGemini4: env.GEMINI_DEEP_MODEL.startsWith("gemini-4-"),
    };
  }

  if (env.GEMINI_MODEL_TIERS_JSON) {
    try {
      const custom = JSON.parse(env.GEMINI_MODEL_TIERS_JSON);
      if (custom && typeof custom === "object") {
        for (const [modelId, cfg] of Object.entries(custom)) {
          if (!cfg || typeof cfg !== "object") continue;
          catalog[modelId] = {
            tier: Number(cfg.tier) || 2,
            label: String(cfg.label || modelId),
            rpd: Math.max(1, Number(cfg.rpd) || 250),
            rpm: Math.max(1, Number(cfg.rpm) || 10),
            tpm: Math.max(1000, Number(cfg.tpm) || 250000),
            tpd: Math.max(10000, Number(cfg.tpd) || 1000000),
            supportsMinimalThinking: Boolean(cfg.supportsMinimalThinking),
            supportsXHighThinking: Boolean(cfg.supportsXHighThinking),
            isGemini4:
              cfg.isGemini4 !== undefined
                ? Boolean(cfg.isGemini4)
                : modelId.startsWith("gemini-4-"),
          };
        }
      }
    } catch {
      // Ignore malformed env JSON and stay on safe defaults
    }
  }

  const localBaseUrl = String(env.LOCAL_AI_BASE_URL || "").trim();
  const provider = String(env.AI_PROVIDER || "").trim().toLowerCase();
  if (
    provider !== "gemini" &&
    provider !== "cloud" &&
    localBaseUrl &&
    !/^(false|none|off|disabled)$/i.test(localBaseUrl)
  ) {
    const localModelId = String(env.LOCAL_AI_MODEL || "qwen3.5").trim() || "qwen3.5";
    catalog[localModelId] = {
      tier: 0,
      label: `Local AI (${localModelId} @ ${localBaseUrl})`,
      rpd: 100000,
      rpm: 1000,
      tpm: 10000000,
      tpd: 100000000,
      supportsMinimalThinking: false,
      supportsXHighThinking: false,
      isGemini4: false,
      isLocal: true,
    };
  }

  return catalog;
}

/**
 * Returns YYYY-MM-DD in America/Los_Angeles (Google AI Studio daily quota reset timezone).
 */
export function getPacificDayKey(now = new Date()) {
  const parts = new Intl.DateTimeFormat("en-CA", {
    timeZone: PACIFIC_TZ,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).formatToParts(now);
  const map = Object.fromEntries(parts.map((p) => [p.type, p.value]));
  return `${map.year}-${map.month}-${map.day}`;
}

/**
 * Returns approximate hours remaining until 00:00 Pacific Time.
 */
export function getHoursUntilPacificMidnight(now = new Date()) {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: PACIFIC_TZ,
    hour12: false,
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
  }).formatToParts(now);
  const map = Object.fromEntries(parts.map((p) => [p.type, Number(p.value)]));
  const hour = map.hour === 24 ? 0 : map.hour;
  const elapsedHours = hour + map.minute / 60 + map.second / 3600;
  return Math.max(0, 24 - elapsedHours);
}

function emptyModelBucket() {
  return {
    requestsToday: 0,
    promptTokensToday: 0,
    outputTokensToday: 0,
    thoughtTokensToday: 0,
    totalTokensToday: 0,
    recentCalls: [], // Array<{ ts: number, tokens: number }> within last 60s
    cooldownUntil: 0,
    dailyExhausted: false,
    observedDailyCap: null,
    lastError: null,
  };
}

export function createEmptyBudgetState(now = new Date(), catalog = DEFAULT_MODEL_CATALOG) {
  const models = {};
  for (const modelId of Object.keys(catalog)) {
    models[modelId] = emptyModelBucket();
  }
  return {
    version: 1,
    pacificDay: getPacificDayKey(now),
    updatedAt: now.toISOString(),
    models,
    history: [], // Rolling summary of last 14 PT days
    runsToday: 0,
    auditRunsToday: 0,
    auditCursor: 0,
    auditSlotCursor: 0,
    auditFileCursors: {},
    lastAuditRunAt: null,
  };
}

/**
 * Ensure state is rolled over if Pacific Time crossed midnight and all catalog models exist.
 */
export function normalizeBudgetState(rawState, now = new Date(), catalog = DEFAULT_MODEL_CATALOG) {
  const currentDay = getPacificDayKey(now);
  let state = rawState && typeof rawState === "object" ? structuredClone(rawState) : createEmptyBudgetState(now, catalog);

  if (state.pacificDay !== currentDay) {
    // Archive previous day's totals before resetting
    const prevTotals = {};
    for (const [mId, bucket] of Object.entries(state.models || {})) {
      prevTotals[mId] = {
        requests: bucket.requestsToday || 0,
        tokens: bucket.totalTokensToday || 0,
        observedDailyCap: bucket.observedDailyCap || null,
      };
    }
    const history = Array.isArray(state.history) ? state.history.slice(-13) : [];
    if (state.pacificDay) {
      history.push({
        pacificDay: state.pacificDay,
        auditRuns: state.auditRunsToday || 0,
        models: prevTotals,
      });
    }
    const fresh = createEmptyBudgetState(now, catalog);
    fresh.history = history;
    fresh.auditCursor = Number(state.auditCursor) || 0;
    fresh.auditSlotCursor = Number(state.auditSlotCursor) || 0;
    fresh.auditFileCursors =
      state.auditFileCursors && typeof state.auditFileCursors === "object" && !Array.isArray(state.auditFileCursors)
        ? { ...state.auditFileCursors }
        : {};
    fresh.lastAuditRunAt = typeof state.lastAuditRunAt === "string" ? state.lastAuditRunAt : null;
    // Preserve learned observedDailyCap from previous days if tighter than default
    for (const [mId, prevBucket] of Object.entries(state.models || {})) {
      if (fresh.models[mId] && prevBucket.observedDailyCap) {
        fresh.models[mId].observedDailyCap = prevBucket.observedDailyCap;
      }
    }
    state = fresh;
  }

  state.auditCursor = Number(state.auditCursor) || 0;
  state.auditSlotCursor = Number(state.auditSlotCursor) || 0;
  state.auditFileCursors =
    state.auditFileCursors && typeof state.auditFileCursors === "object" && !Array.isArray(state.auditFileCursors)
      ? state.auditFileCursors
      : {};
  state.lastAuditRunAt = typeof state.lastAuditRunAt === "string" ? state.lastAuditRunAt : null;
  state.models = state.models || {};
  delete state.paidModels;
  const cutoffMs = now.getTime() - 60_000;
  for (const modelId of Object.keys(catalog)) {
    if (!state.models[modelId]) {
      state.models[modelId] = emptyModelBucket();
    }
    const b = state.models[modelId];
    b.recentCalls = Array.isArray(b.recentCalls)
      ? b.recentCalls.filter((c) => c && Number(c.ts) >= cutoffMs)
      : [];
    if (b.cooldownUntil && Number(b.cooldownUntil) <= now.getTime()) {
      b.cooldownUntil = 0;
    }
  }
  state.updatedAt = now.toISOString();
  return state;
}

export function loadBudgetState(filePath, now = new Date(), catalog = DEFAULT_MODEL_CATALOG) {
  try {
    if (filePath && fs.existsSync(filePath)) {
      const raw = JSON.parse(fs.readFileSync(filePath, "utf8"));
      return normalizeBudgetState(raw, now, catalog);
    }
  } catch {
    // Fall back to fresh ledger if corrupted
  }
  return createEmptyBudgetState(now, catalog);
}

export function saveBudgetState(filePath, state, now = new Date()) {
  if (!filePath) return;
  state.updatedAt = now.toISOString();
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  fs.writeFileSync(filePath, JSON.stringify(state, null, 2) + "\n", "utf8");
}

/**
 * Computes exact remaining requests & tokens for a model right now.
 */
export function getRemainingBudget(state, modelId, now = new Date(), catalog = DEFAULT_MODEL_CATALOG) {
  const cfg = catalog[modelId];
  if (!cfg) {
    return {
      modelId,
      known: false,
      availableNow: false,
      rpdLimit: 0,
      rpdRemaining: 0,
      rpdPct: 0,
      tpdLimit: 0,
      tpdRemaining: 0,
      tpdPct: 0,
      rpmRemaining: 0,
      tpmRemaining: 0,
      cooldownSec: 0,
      dailyExhausted: true,
    };
  }

  const bucket = (state.models && state.models[modelId]) || emptyModelBucket();
  const cutoffMs = now.getTime() - 60_000;
  const recent = (bucket.recentCalls || []).filter((c) => Number(c.ts) >= cutoffMs);
  const rpmUsed = recent.length;
  const tpmUsed = recent.reduce((acc, c) => acc + (Number(c.tokens) || 0), 0);

  const effectiveRpd = bucket.observedDailyCap
    ? Math.min(cfg.rpd, bucket.observedDailyCap)
    : cfg.rpd;

  const rpdRemaining = bucket.dailyExhausted
    ? 0
    : Math.max(0, effectiveRpd - (bucket.requestsToday || 0));
  const tpdRemaining = bucket.dailyExhausted
    ? 0
    : Math.max(0, cfg.tpd - (bucket.totalTokensToday || 0));
  const rpmRemaining = Math.max(0, cfg.rpm - rpmUsed);
  const tpmRemaining = Math.max(0, cfg.tpm - tpmUsed);
  const cooldownMs = Math.max(0, (bucket.cooldownUntil || 0) - now.getTime());

  const rpdPct = effectiveRpd > 0 ? Math.round((rpdRemaining / effectiveRpd) * 1000) / 10 : 0;
  const tpdPct = cfg.tpd > 0 ? Math.round((tpdRemaining / cfg.tpd) * 1000) / 10 : 0;

  return {
    modelId,
    known: true,
    tier: cfg.tier,
    label: cfg.label,
    rpdLimit: effectiveRpd,
    rpdUsed: bucket.requestsToday || 0,
    rpdRemaining,
    rpdPct,
    tpdLimit: cfg.tpd,
    tpdUsed: bucket.totalTokensToday || 0,
    tpdRemaining,
    tpdPct,
    rpmLimit: cfg.rpm,
    rpmRemaining,
    tpmLimit: cfg.tpm,
    tpmRemaining,
    cooldownSec: Math.ceil(cooldownMs / 1000),
    dailyExhausted: Boolean(bucket.dailyExhausted) || rpdRemaining <= 0 || tpdRemaining <= 0,
    availableNow:
      !bucket.dailyExhausted &&
      rpdRemaining > 0 &&
      tpdRemaining > 0 &&
      cooldownMs === 0 &&
      rpmRemaining > 0,
  };
}

/**
 * Pre-flight check before sending a request of `estimatedTokens` to `modelId`.
 */
export function canSpend(state, modelId, estimatedTokens = 2000, now = new Date(), catalog = DEFAULT_MODEL_CATALOG) {
  const rem = getRemainingBudget(state, modelId, now, catalog);
  if (!rem.known) return { ok: false, reason: "unknown_model", waitSec: 0, remaining: rem };
  if (rem.dailyExhausted) return { ok: false, reason: "daily_exhausted", waitSec: 0, remaining: rem };
  if (rem.tpdRemaining < estimatedTokens) return { ok: false, reason: "tpd_insufficient", waitSec: 0, remaining: rem };
  if (rem.cooldownSec > 0) return { ok: false, reason: "cooldown", waitSec: rem.cooldownSec, remaining: rem };
  if (rem.rpmRemaining <= 0) return { ok: false, reason: "rpm_window", waitSec: 12, remaining: rem };
  if (rem.tpmRemaining < estimatedTokens) return { ok: false, reason: "tpm_window", waitSec: 15, remaining: rem };
  return { ok: true, reason: "ok", waitSec: 0, remaining: rem };
}

/**
 * Record exact token usage from `response.usageMetadata` after an API call.
 */
export function recordUsage(state, modelId, usageMetadata = {}, now = new Date(), catalog = DEFAULT_MODEL_CATALOG) {
  state.models = state.models || {};
  if (!state.models[modelId]) state.models[modelId] = emptyModelBucket();
  const b = state.models[modelId];

  const prompt = Math.max(0, Number(usageMetadata.promptTokenCount) || 0);
  const output = Math.max(0, Number(usageMetadata.candidatesTokenCount) || 0);
  const thoughts = Math.max(0, Number(usageMetadata.thoughtsTokenCount) || 0);
  const total = Math.max(prompt + output + thoughts, Number(usageMetadata.totalTokenCount) || 0);

  b.requestsToday += 1;
  b.promptTokensToday += prompt;
  b.outputTokensToday += output;
  b.thoughtTokensToday += thoughts;
  b.totalTokensToday += total;
  b.recentCalls.push({ ts: now.getTime(), tokens: total });

  const cutoffMs = now.getTime() - 60_000;
  b.recentCalls = b.recentCalls.filter((c) => Number(c.ts) >= cutoffMs);

  const cfg = catalog[modelId];
  if (cfg && (b.requestsToday >= (b.observedDailyCap || cfg.rpd) || b.totalTokensToday >= cfg.tpd)) {
    b.dailyExhausted = true;
  }
  state.updatedAt = now.toISOString();
  return b;
}

/**
 * Record HTTP 429 / RESOURCE_EXHAUSTED error, distinguishing per-minute bursts from daily caps.
 */
export function recordRateLimit(state, modelId, errorMessage = "", retryAfterSec = null, now = new Date()) {
  state.models = state.models || {};
  if (!state.models[modelId]) state.models[modelId] = emptyModelBucket();
  const b = state.models[modelId];
  const msg = String(errorMessage || "").toLowerCase();
  b.lastError = String(errorMessage || "429 RESOURCE_EXHAUSTED").slice(0, 240);

  const isDailyLimit =
    msg.includes("perday") ||
    msg.includes("per_day") ||
    msg.includes("daily") ||
    msg.includes("generaterequestsperday") ||
    msg.includes("quota exceeded for metric") && msg.includes("day");

  if (isDailyLimit) {
    b.dailyExhausted = true;
    if (b.requestsToday > 0) {
      b.observedDailyCap = b.observedDailyCap
        ? Math.min(b.observedDailyCap, b.requestsToday)
        : b.requestsToday;
    }
    return { kind: "daily_exhausted", cooldownSec: 0 };
  }

  const waitSec = Math.max(15, Math.min(180, Number(retryAfterSec) || 60));
  b.cooldownUntil = now.getTime() + waitSec * 1000;
  return { kind: "minute_cooldown", cooldownSec: waitSec };
}

/**
 * Decides if we are near Pacific Time midnight with abundant leftover free tokens,
 * enabling proactive code-quality / nil-safety sweeps so free daily quota isn't wasted.
 */
export function shouldRunEndOfDaySweep(state, now = new Date(), catalog = DEFAULT_MODEL_CATALOG) {
  const hoursLeft = getHoursUntilPacificMidnight(now);
  const budgets = Object.keys(catalog).map((id) => getRemainingBudget(state, id, now, catalog));
  const usable = budgets.filter((b) => !b.dailyExhausted && b.rpdRemaining >= 5);
  const avgPctRemaining =
    budgets.length > 0
      ? budgets.reduce((s, b) => s + Math.min(b.rpdPct, b.tpdPct), 0) / budgets.length
      : 0;

  if (hoursLeft <= 4 && avgPctRemaining >= 30 && usable.length > 0 && (state.auditRunsToday || 0) < 3) {
    return {
      run: true,
      hoursUntilReset: Math.round(hoursLeft * 10) / 10,
      avgPctRemaining: Math.round(avgPctRemaining * 10) / 10,
      reason: `Only ${hoursLeft.toFixed(1)}h until PT quota reset with ${avgPctRemaining.toFixed(0)}% free budget unused.`,
    };
  }
  return {
    run: false,
    hoursUntilReset: Math.round(hoursLeft * 10) / 10,
    avgPctRemaining: Math.round(avgPctRemaining * 10) / 10,
    reason: "Preserving daily budget for incoming issues.",
  };
}

/**
 * Formats a human-readable Markdown summary for GitHub Actions Job Summary ($GITHUB_STEP_SUMMARY).
 */
export function formatBudgetMarkdown(state, now = new Date(), catalog = DEFAULT_MODEL_CATALOG) {
  const hoursLeft = getHoursUntilPacificMidnight(now);
  const lines = [
    `### Gemini Free-Tier Budget Status (PT Day: \`${state.pacificDay}\` · Reset in ~${hoursLeft.toFixed(1)}h)`,
    "",
    "| Tier | Model | Requests Left (RPD) | Tokens Used / Limit (TPD) | Remaining % | Status |",
    "| :---: | :--- | :---: | :---: | :---: | :--- |",
  ];

  const sortedIds = Object.keys(catalog).sort((a, b) => (catalog[a].tier || 9) - (catalog[b].tier || 9));
  for (const mId of sortedIds) {
    const r = getRemainingBudget(state, mId, now, catalog);
    const pct = Math.min(r.rpdPct, r.tpdPct).toFixed(1);
    const status = r.dailyExhausted
      ? "Daily Limit Reached"
      : r.cooldownSec > 0
      ? `Cooldown (${r.cooldownSec}s)`
      : "Available";
    lines.push(
      `| T${r.tier} | \`${mId}\` | ${r.rpdRemaining} / ${r.rpdLimit} | ${r.tpdUsed.toLocaleString("en-US")} / ${r.tpdLimit.toLocaleString("en-US")} | **${pct}%** | ${status} |`
    );
  }
  lines.push("");
  lines.push(
    `Automation runs today: **${state.runsToday || 0}** · Audit scans today: **${state.auditRunsToday || 0}**`
  );
  return lines.join("\n");
}
