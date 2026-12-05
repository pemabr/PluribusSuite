import { GoogleGenAI, ThinkingLevel } from "@google/genai";
import {
  canSpend,
  recordUsage,
  recordRateLimit,
  getModelCatalog,
} from "./budget.mjs";
import { selectModelRoute } from "./router.mjs";

const THINKING_ENUM_MAP = {
  MINIMAL: ThinkingLevel.MINIMAL,
  LOW: ThinkingLevel.LOW,
  MEDIUM: ThinkingLevel.MEDIUM,
  HIGH: ThinkingLevel.HIGH,
  XHIGH: ThinkingLevel.XHIGH ?? "XHIGH",
};

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function withCallTimeout(promise, timeoutMs, label = "Gemini API call") {
  if (!timeoutMs || timeoutMs <= 0) return promise;
  let timer = null;
  const timeoutPromise = new Promise((_, reject) => {
    timer = setTimeout(() => {
      const err = new Error(`${label} timed out after ${Math.round(timeoutMs / 1000)}s`);
      err.code = "CALL_TIMEOUT";
      reject(err);
    }, timeoutMs);
  });
  return Promise.race([promise, timeoutPromise]).finally(() => {
    if (timer) clearTimeout(timer);
  });
}

function parseRetryAfterSec(err) {
  const msg = String(err?.message || err || "");
  const m = msg.match(/retry(?:\s+in|\s+after)?\s*[:=]?\s*(\d+(?:\.\d+)?)\s*s/i);
  if (m) return Math.ceil(Number(m[1]));
  const hdr = err?.response?.headers?.get?.("retry-after");
  if (hdr && !Number.isNaN(Number(hdr))) return Math.ceil(Number(hdr));
  return null;
}

/**
 * Classifies transient Gemini API availability / high-demand errors (503/500/502/504)
 * so workflows can defer cleanly without failing with a red error.
 */
export function isTransientUnavailableError(err) {
  if (!err) return false;
  if (err.code === "TRANSIENT_API_UNAVAILABLE") return true;
  const status = Number(err.status || err.code || 0);
  if (status === 503 || status === 502 || status === 504 || status === 500) return true;
  const msg = String(err.message || err || "").toLowerCase();
  return (
    msg.includes("503") ||
    msg.includes("unavailable") ||
    msg.includes("high demand") ||
    msg.includes("overloaded") ||
    msg.includes("service temporarily")
  );
}

/**
 * Returns conservative output token caps per free-tier task so structured responses
 * never trigger runaway generation loops.
 */
export function getMaxOutputTokensForTask(task = "triage") {
  switch (String(task || "").toLowerCase()) {
    case "triage":
    case "classify":
    case "info_check":
    case "changelog":
    case "verify_resolution":
      return 4096;
    case "file_locate":
    case "proactive_scan":
    case "continuous_audit":
      return 8192;
    default:
      return 8192;
  }
}

/**
 * Parses structured JSON returned by Gemini (handling optional Markdown code fences)
 * and tags malformed or MAX_TOKENS-truncated JSON with `INVALID_MODEL_JSON`.
 */
export function parseModelJson(rawText, { finishReason = "" } = {}) {
  let cleaned = String(rawText ?? "").trim();
  const fenceMatch = cleaned.match(/^```(?:json)?\s*\n?([\s\S]*?)\n?```$/i);
  if (fenceMatch) {
    cleaned = fenceMatch[1].trim();
  }
  if (!cleaned) {
    const err = new SyntaxError(
      `Empty JSON response from model${finishReason ? ` (finishReason=${finishReason})` : ""}`
    );
    err.code = "INVALID_MODEL_JSON";
    throw err;
  }
  try {
    return JSON.parse(cleaned);
  } catch (parseErr) {
    const suffix = finishReason ? ` (finishReason=${finishReason})` : "";
    const err = new SyntaxError(`${parseErr.message}${suffix}`);
    err.code = "INVALID_MODEL_JSON";
    throw err;
  }
}

export function createGeminiClient(apiKey = process.env.GEMINI_API_KEY) {
  if (!apiKey) {
    throw new Error("GEMINI_API_KEY is not set in environment.");
  }
  return new GoogleGenAI({
    apiKey,
    httpOptions: {
      headers: {
        "User-Agent": "aistudio-build",
      },
    },
  });
}

/**
 * Execute a free-tier structured JSON or text generation call with:
 * - Pre-flight `ai.models.countTokens` estimation
 * - Automatic task-based model selection (`router.mjs`)
 * - Exact token accounting (`budget.mjs`)
 * - Graceful 429 cooldown wait or automatic cascade to next free-tier model
 * - Optional per-call timeout guard so a stalled request never burns the whole runner clock
 */
export async function generateWithBudget({
  ai,
  budgetState,
  task,
  priority = "medium",
  complexity = 2,
  attempt = 1,
  systemInstruction,
  contents,
  responseSchema = null,
  timeoutMs = 12 * 60_000,
  env = process.env,
}) {
  const catalog = getModelCatalog(env);
  const roughChars =
    (typeof contents === "string" ? contents.length : JSON.stringify(contents).length) +
    (systemInstruction ? systemInstruction.length : 0);
  let estimatedTokens = Math.max(500, Math.ceil(roughChars / 3.5) + 1500);

  const route = selectModelRoute(
    budgetState,
    { task, priority, complexity, attempt, estimatedTokens },
    catalog,
    env
  );

  if (!route.length) {
    const err = new Error("ALL_FREE_TIER_MODELS_EXHAUSTED_FOR_TODAY");
    err.code = "BUDGET_EXHAUSTED";
    throw err;
  }

  let lastError = null;
  const skippedBudgetReasons = [];
  let hadRateLimitError = false;

  for (let routeIdx = 0; routeIdx < route.length; routeIdx++) {
    const choice = route[routeIdx];
    const hasNextChoice = routeIdx < route.length - 1;
    const modelId = choice.model;

    // Pre-flight exact token count (free endpoint on Gemini API)
    try {
      const countRes = await withCallTimeout(
        ai.models.countTokens({
          model: modelId,
          contents,
        }),
        30_000,
        `countTokens(${modelId})`
      );
      if (countRes && typeof countRes.totalTokens === "number") {
        estimatedTokens = countRes.totalTokens + 2000;
      }
    } catch {
      // Fall back to rough estimate if countTokens is unavailable
    }

    // Check per-minute window & daily budget before firing
    let check = canSpend(budgetState, modelId, estimatedTokens, new Date(), catalog);
    if (!check.ok && (check.reason === "rpm_window" || check.reason === "tpm_window" || check.reason === "cooldown")) {
      if (check.waitSec > 0 && check.waitSec <= 65) {
        console.log(`[Budget] Waiting ${check.waitSec}s for ${modelId} (${check.reason})...`);
        await sleep(check.waitSec * 1000);
        check = canSpend(budgetState, modelId, estimatedTokens, new Date(), catalog);
      }
    }
    if (!check.ok) {
      console.log(`[Router] Skipping ${modelId}: ${check.reason}`);
      skippedBudgetReasons.push(`${modelId}:${check.reason}`);
      continue;
    }

    const requestConfig = {
      systemInstruction,
      maxOutputTokens: getMaxOutputTokensForTask(task),
    };

    const thinkingEnum = THINKING_ENUM_MAP[choice.thinkingLevel];
    if (thinkingEnum) {
      requestConfig.thinkingConfig = { thinkingLevel: thinkingEnum };
    }

    if (responseSchema) {
      requestConfig.responseMimeType = "application/json";
      requestConfig.responseSchema = responseSchema;
    }

    // Never pass deprecated sampling params (temperature/topP/topK/candidateCount) or thinkingBudget to Gemini 4!
    console.log(
      `[Router] Calling ${modelId} (T${choice.tier}, thinking=${choice.thinkingLevel}, est=${estimatedTokens} tok) — ${choice.reason}`
    );

    let jsonRetries = 0;
    let transientRetries = 0;
    let rateLimitRetries = 0;
    let activeContents = contents;

    while (true) {
      try {
        const response = await withCallTimeout(
          ai.models.generateContent({
            model: modelId,
            contents: activeContents,
            config: requestConfig,
          }),
          timeoutMs,
          `generateContent(${modelId})`
        );

        const text = (response.text ?? "").trim();
        const finishReason = String(response?.candidates?.[0]?.finishReason || "");
        const usage = response.usageMetadata || {
          promptTokenCount: estimatedTokens,
          candidatesTokenCount: Math.ceil(text.length / 4),
          totalTokenCount: estimatedTokens + Math.ceil(text.length / 4),
        };
        recordUsage(budgetState, modelId, usage, new Date(), catalog);

        let parsed = null;
        if (responseSchema) {
          parsed = parseModelJson(text, { finishReason });
        }

        return {
          model: modelId,
          tier: choice.tier,
          thinkingLevel: choice.thinkingLevel,
          text,
          parsed,
          usage,
        };
      } catch (err) {
        lastError = err;
        const msg = String(err?.message || err || "");
        const status = Number(err?.status || err?.code || 0);

        if (err?.code === "CALL_TIMEOUT") {
          console.warn(`[Router] ${msg}; cascading/stopping current attempt.`);
          break;
        }

        if (status === 429 || msg.includes("429") || msg.includes("RESOURCE_EXHAUSTED")) {
          hadRateLimitError = true;
          const retrySec = parseRetryAfterSec(err);
          const rl = recordRateLimit(budgetState, modelId, msg, retrySec, new Date());
          console.warn(`[Budget] 429 on ${modelId} (${rl.kind}, wait=${rl.cooldownSec}s): ${msg.slice(0, 160)}`);
          if (rl.kind === "minute_cooldown" && rateLimitRetries === 0 && rl.cooldownSec <= 65) {
            rateLimitRetries++;
            await sleep(rl.cooldownSec * 1000);
            continue;
          }
          break; // Cascade to next model in fallback chain
        }

        if (
          status === 503 ||
          status === 500 ||
          status === 502 ||
          status === 504 ||
          msg.includes("503") ||
          msg.includes("UNAVAILABLE") ||
          msg.toLowerCase().includes("high demand")
        ) {
          err.code = "TRANSIENT_API_UNAVAILABLE";
          if (transientRetries < 2) {
            const waitSec = transientRetries === 0 ? 5 : 12;
            transientRetries++;
            console.warn(
              `[Router] Transient ${status || "503"} UNAVAILABLE on ${modelId} (high demand); retrying in ${waitSec}s (${transientRetries}/2)...`
            );
            await sleep(waitSec * 1000);
            continue;
          }
          console.warn(`[Router] Persistent ${status || "503"} UNAVAILABLE on ${modelId}; cascading to next model in route.`);
          break;
        }

        if (status === 404 || msg.includes("NOT_FOUND")) {
          console.warn(`[Router] Model ${modelId} returned 404 NOT_FOUND; cascading to fallback.`);
          recordRateLimit(budgetState, modelId, "daily 404 model unavailable", 0, new Date());
          break;
        }

        if (err instanceof SyntaxError || err?.code === "INVALID_MODEL_JSON") {
          err.code = "INVALID_MODEL_JSON";
          const hitMaxTokens = /MAX_TOKENS/i.test(msg);
          if (hitMaxTokens && hasNextChoice) {
            console.warn(
              `[Router] Truncated MAX_TOKENS JSON from ${modelId} (${msg.slice(0, 140)}); cascading directly to next model in route.`
            );
            break;
          }
          if (jsonRetries === 0) {
            jsonRetries++;
            if (requestConfig.thinkingConfig?.thinkingLevel === THINKING_ENUM_MAP.MINIMAL) {
              requestConfig.thinkingConfig = { thinkingLevel: THINKING_ENUM_MAP.LOW };
            }
            if (typeof activeContents === "string") {
              activeContents =
                activeContents +
                "\n\nCRITICAL FORMAT REMINDER: Your previous JSON response was malformed/truncated. Return concise valid JSON matching the schema.";
            }
            console.warn(`[Router] Malformed/truncated JSON from ${modelId} (${msg.slice(0, 160)}), retrying once with stricter reminder...`);
            continue;
          }
          console.warn(`[Router] Repeated malformed/truncated JSON from ${modelId}; cascading to next model in route.`);
          break;
        }

        throw err;
      }
    }
  }

  if (!lastError) {
    const err = new Error(
      skippedBudgetReasons.length > 0
        ? `ALL_FREE_TIER_MODELS_BUDGET_SKIPPED (${skippedBudgetReasons.join(", ")})`
        : "No available Gemini free-tier model succeeded."
    );
    if (skippedBudgetReasons.length > 0) {
      err.code = "BUDGET_EXHAUSTED";
    }
    throw err;
  }

  const lastMsg = String(lastError?.message || "");
  if (
    hadRateLimitError &&
    (Number(lastError?.status || lastError?.code || 0) === 429 ||
      lastMsg.includes("429") ||
      lastMsg.includes("RESOURCE_EXHAUSTED"))
  ) {
    lastError.code = "BUDGET_EXHAUSTED";
  }

  throw lastError;
}
