import { getRemainingBudget, DEFAULT_MODEL_CATALOG } from "./budget.mjs";

/**
 * Valid uppercase ThinkingLevel strings matching `@google/genai` ThinkingLevel enum.
 * Note: Gemini 4 models do NOT support MINIMAL; only gemini-3.1-flash-lite supports MINIMAL.
 */
export const THINKING_LEVELS = {
  MINIMAL: "MINIMAL",
  LOW: "LOW",
  MEDIUM: "MEDIUM",
  HIGH: "HIGH",
  XHIGH: "XHIGH",
};

/**
 * Task-aware Free-Tier Model Router for Triage, Changelog, and Continuous Bug/Optimization Audits.
 *
 * Strategy:
 * 1. Route high-frequency tasks (issue triage, labeling, info checks, changelogs) to high-quota
 *    Tier 1 (`gemini-3.1-flash-lite`) first, falling back to Tier 2 (`gemini-4-hydrogen` LOW) if exhausted.
 * 2. Route periodic codebase audits (`continuous_audit`) to Tier 2 (`gemini-4-hydrogen` MEDIUM)
 *    when >= 35% daily free quota remains, otherwise preserve quota by using Flash-Lite HIGH.
 */
export function selectModelRoute(
  state,
  {
    task = "triage",
    estimatedTokens = 4000,
    now = new Date(),
  } = {},
  catalog = DEFAULT_MODEL_CATALOG,
  env = process.env
) {
  const liteModel = env.GEMINI_LITE_MODEL || "gemini-3.1-flash-lite";
  const stdModel = env.GEMINI_STD_MODEL || "gemini-4-hydrogen";

  const stdBudget = getRemainingBudget(state, stdModel, now, catalog);
  const stdPct = Math.min(stdBudget.rpdPct, stdBudget.tpdPct);

  /** @type {Array<{ tier: number, model: string, thinkingLevel: string, reason: string }>} */
  let candidates = [];

  if (task === "continuous_audit") {
    if (stdPct >= 35) {
      candidates = [
        {
          tier: 2,
          model: stdModel,
          thinkingLevel: THINKING_LEVELS.MEDIUM,
          reason: `Continuous audit routed to ${stdModel} MEDIUM (${stdPct}% free quota available)`,
        },
        {
          tier: 1,
          model: liteModel,
          thinkingLevel: THINKING_LEVELS.HIGH,
          reason: "Continuous audit fallback to high-quota Flash-Lite",
        },
      ];
    } else {
      candidates = [
        {
          tier: 1,
          model: liteModel,
          thinkingLevel: THINKING_LEVELS.HIGH,
          reason: `Preserving Hydrogen quota (${stdPct}% left) — continuous audit routed to Flash-Lite HIGH`,
        },
      ];
    }
  } else if (task === "verify_resolution") {
    candidates = [
      {
        tier: 1,
        model: liteModel,
        thinkingLevel: THINKING_LEVELS.MEDIUM,
        reason: "Push issue-resolution check routed to high-quota Flash-Lite MEDIUM",
      },
      {
        tier: 2,
        model: stdModel,
        thinkingLevel: THINKING_LEVELS.LOW,
        reason: "Push issue-resolution fallback to Hydrogen LOW",
      },
    ];
  } else if (task === "proactive_scan") {
    candidates = [
      {
        tier: 1,
        model: liteModel,
        thinkingLevel: THINKING_LEVELS.MEDIUM,
        reason: "Proactive scan uses high-quota Flash-Lite first",
      },
      {
        tier: 2,
        model: stdModel,
        thinkingLevel: THINKING_LEVELS.LOW,
        reason: "Proactive scan fallback to Hydrogen LOW",
      },
    ];
  } else {
    // Triage, classification, missing-info gathering, file locate, and changelog summarization
    candidates = [
      {
        tier: 1,
        model: liteModel,
        thinkingLevel: THINKING_LEVELS.LOW,
        reason: `Free-tier task (${task}) routed to high-quota Flash-Lite`,
      },
      {
        tier: 2,
        model: stdModel,
        thinkingLevel: THINKING_LEVELS.LOW,
        reason: `Fallback from exhausted ${liteModel} to ${stdModel} (LOW thinking)`,
      },
    ];
  }

  // Deduplicate identical (model, thinkingLevel) pairs while keeping order
  const deduped = [];
  const seen = new Set();
  for (const c of candidates) {
    const cfg = catalog[c.model];
    if (!cfg) continue;
    let level = c.thinkingLevel;
    // Enforce Gemini API constraints: Gemini 4 does NOT support MINIMAL; only Flash-Lite does.
    if (cfg.isGemini4 && level === THINKING_LEVELS.MINIMAL) level = THINKING_LEVELS.LOW;
    if (!cfg.supportsXHighThinking && level === THINKING_LEVELS.XHIGH) level = THINKING_LEVELS.HIGH;

    const key = `${c.model}:${level}`;
    if (seen.has(key)) continue;
    seen.add(key);

    const rem = getRemainingBudget(state, c.model, now, catalog);
    deduped.push({
      ...c,
      thinkingLevel: level,
      remaining: rem,
      fitsTokenBudget: !rem.dailyExhausted && rem.tpdRemaining >= estimatedTokens,
    });
  }

  return deduped.filter((c) => c.fitsTokenBudget);
}
