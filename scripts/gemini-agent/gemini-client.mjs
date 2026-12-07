import { GoogleGenAI, ThinkingLevel } from "@google/genai";
import {
  canSpend,
  recordUsage,
  recordRateLimit,
  getModelCatalog,
} from "./budget.mjs";
import { selectModelRoute } from "./router.mjs";

export const DEFAULT_LOCAL_AI_BASE_URL = "http://localhost:1235/v1";
export const DEFAULT_LOCAL_AI_MODEL = "qwen3.5";

const THINKING_ENUM_MAP = {
  MINIMAL: ThinkingLevel.MINIMAL,
  LOW: ThinkingLevel.LOW,
  MEDIUM: ThinkingLevel.MEDIUM,
  HIGH: ThinkingLevel.HIGH,
  XHIGH: ThinkingLevel.XHIGH ?? "XHIGH",
};

const cachedDiscoveredModels = new Map();

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function withCallTimeout(promise, timeoutMs, label = "AI API call") {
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

export function normalizeLocalBaseUrl(rawUrl) {
  const trimmed = String(rawUrl || "").trim().replace(/\/+$/, "");
  if (!trimmed || /^(false|none|off|disabled)$/i.test(trimmed)) return "";
  return trimmed;
}

/**
 * Returns true when the local OpenAI-compatible AI endpoint (e.g. Qwen 3.5 at
 * http://localhost:1235/v1) is enabled for this run.
 */
export function isLocalAiConfigured(env = process.env) {
  const provider = String(env.AI_PROVIDER || "").trim().toLowerCase();
  if (provider === "gemini" || provider === "cloud") return false;
  const baseUrl = normalizeLocalBaseUrl(env.LOCAL_AI_BASE_URL);
  if (provider === "local" || provider === "openai" || provider === "qwen") {
    return Boolean(baseUrl || DEFAULT_LOCAL_AI_BASE_URL);
  }
  return Boolean(baseUrl);
}

/**
 * Returns true if either a local AI endpoint or GEMINI_API_KEY is configured.
 */
export function hasConfiguredAiProvider(env = process.env) {
  return isLocalAiConfigured(env) || Boolean(String(env.GEMINI_API_KEY || "").trim());
}

/**
 * Classifies transient AI availability / high-demand / local-server-offline errors
 * so workflows can defer cleanly without failing with a hard red error.
 */
export function isTransientUnavailableError(err) {
  if (!err) return false;
  if (err.code === "TRANSIENT_API_UNAVAILABLE" || err.code === "LOCAL_AI_UNREACHABLE") return true;
  const status = Number(err.status || err.code || 0);
  if (status === 503 || status === 502 || status === 504 || status === 500) return true;
  const msg = String(err.message || err || "").toLowerCase();
  const causeCode = String(err.cause?.code || "").toUpperCase();
  if (
    causeCode === "ECONNREFUSED" ||
    causeCode === "ECONNRESET" ||
    causeCode === "EHOSTUNREACH" ||
    causeCode === "ETIMEDOUT"
  ) {
    return true;
  }
  return (
    msg.includes("503") ||
    msg.includes("unavailable") ||
    msg.includes("high demand") ||
    msg.includes("overloaded") ||
    msg.includes("service temporarily") ||
    msg.includes("econnrefused") ||
    msg.includes("econnreset") ||
    msg.includes("fetch failed")
  );
}

/**
 * Returns conservative output token caps per task so structured responses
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
 * Strips `<think>...</think>` chain-of-thought blocks emitted by Qwen 3 / Qwen 3.5 models.
 */
export function stripThinkingTags(rawText) {
  let text = String(rawText ?? "");
  text = text.replace(/<think>[\s\S]*?<\/think>/gi, "");
  // If a reasoning block ended with </think> without an opening tag, keep content after it
  if (/<\/think>/i.test(text)) {
    text = text.slice(text.toLowerCase().lastIndexOf("</think>") + "</think>".length);
  }
  return text.trim();
}

function extractOutermostJsonSlice(text) {
  const startObj = text.indexOf("{");
  const startArr = text.indexOf("[");
  let start = -1;
  let openChar = "";
  let closeChar = "";
  if (startObj !== -1 && (startArr === -1 || startObj < startArr)) {
    start = startObj;
    openChar = "{";
    closeChar = "}";
  } else if (startArr !== -1) {
    start = startArr;
    openChar = "[";
    closeChar = "]";
  }
  if (start === -1) return null;

  let depth = 0;
  let inString = false;
  let escape = false;
  for (let i = start; i < text.length; i++) {
    const ch = text[i];
    if (escape) {
      escape = false;
      continue;
    }
    if (ch === "\\" && inString) {
      escape = true;
      continue;
    }
    if (ch === '"') {
      inString = !inString;
      continue;
    }
    if (inString) continue;
    if (ch === openChar) depth++;
    else if (ch === closeChar) {
      depth--;
      if (depth === 0) {
        return text.slice(start, i + 1);
      }
    }
  }
  return null;
}

/**
 * Parses structured JSON returned by Gemini or local Qwen 3.5 (handling `<think>` tags,
 * optional Markdown code fences, and surrounding prose) and tags malformed or
 * MAX_TOKENS-truncated JSON with `INVALID_MODEL_JSON`.
 */
export function parseModelJson(rawText, { finishReason = "" } = {}) {
  let cleaned = stripThinkingTags(rawText);
  const fenceMatch = cleaned.match(/```(?:json)?\s*\n?([\s\S]*?)\n?```/i);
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
    const extracted = extractOutermostJsonSlice(cleaned);
    if (extracted && extracted !== cleaned) {
      try {
        return JSON.parse(extracted);
      } catch {
        // Fall through to structured SyntaxError below
      }
    }
    const suffix = finishReason ? ` (finishReason=${finishReason})` : "";
    const err = new SyntaxError(`${parseErr.message}${suffix}`);
    err.code = "INVALID_MODEL_JSON";
    throw err;
  }
}

/**
 * Converts a `@google/genai` uppercase `Type.*` response schema into a standard
 * OpenAI-compatible JSON Schema object for `response_format: { type: "json_schema" }`.
 */
export function convertGeminiSchemaToJsonSchema(schema) {
  if (!schema || typeof schema !== "object") return schema;
  const out = {};
  if (schema.type) {
    out.type = String(schema.type).toLowerCase();
  }
  if (schema.description) out.description = schema.description;
  if (Array.isArray(schema.enum)) out.enum = [...schema.enum];
  if (schema.properties && typeof schema.properties === "object") {
    out.properties = {};
    for (const [key, val] of Object.entries(schema.properties)) {
      out.properties[key] = convertGeminiSchemaToJsonSchema(val);
    }
  }
  if (Array.isArray(schema.required)) {
    out.required = [...schema.required];
  }
  if (schema.items) {
    out.items = convertGeminiSchemaToJsonSchema(schema.items);
  }
  if (out.type === "object" && out.additionalProperties === undefined) {
    out.additionalProperties = false;
  }
  return out;
}

/**
 * Auto-discovers the loaded model ID from `GET ${baseUrl}/models` on the local
 * OpenAI-compatible server (e.g. LM Studio, llama.cpp, vLLM, Ollama) when
 * `LOCAL_AI_MODEL` is not explicitly pinned.
 */
export async function resolveLocalModelId({
  baseUrl = DEFAULT_LOCAL_AI_BASE_URL,
  apiKey = "local-ai",
  preferredModel = "",
  fetchFn = fetch,
  timeoutMs = 15_000,
  skipCache = false,
} = {}) {
  const explicit = String(preferredModel || "").trim();
  if (explicit) return explicit;

  const cleanBase = normalizeLocalBaseUrl(baseUrl) || DEFAULT_LOCAL_AI_BASE_URL;
  if (!skipCache && cachedDiscoveredModels.has(cleanBase)) {
    return cachedDiscoveredModels.get(cleanBase);
  }

  try {
    const headers = { Accept: "application/json" };
    if (apiKey) headers.Authorization = `Bearer ${apiKey}`;
    const res = await withCallTimeout(
      fetchFn(`${cleanBase}/models`, { method: "GET", headers }),
      timeoutMs,
      `GET ${cleanBase}/models`
    );
    if (res.ok) {
      const data = await res.json();
      const models = Array.isArray(data?.data) ? data.data : [];
      const ids = models.map((m) => String(m?.id || "").trim()).filter(Boolean);
      const qwenMatch = ids.find((id) => /qwen/i.test(id));
      const picked = qwenMatch || ids[0];
      if (picked) {
        if (!skipCache) cachedDiscoveredModels.set(cleanBase, picked);
        return picked;
      }
    }
  } catch {
    // Fall back to default model identifier if /models is disabled or slow
  }

  return DEFAULT_LOCAL_AI_MODEL;
}

export function createLocalOpenAIClient({
  baseUrl = process.env.LOCAL_AI_BASE_URL || DEFAULT_LOCAL_AI_BASE_URL,
  model = process.env.LOCAL_AI_MODEL || "",
  apiKey = process.env.LOCAL_AI_API_KEY || "local-ai",
  fetchFn = fetch,
} = {}) {
  const cleanBase = normalizeLocalBaseUrl(baseUrl) || DEFAULT_LOCAL_AI_BASE_URL;
  return {
    __isLocalOpenAI: true,
    baseUrl: cleanBase,
    model: String(model || "").trim(),
    apiKey: String(apiKey || "local-ai"),
    fetchFn,
  };
}

export function createGeminiClient(apiKey = process.env.GEMINI_API_KEY, env = process.env) {
  if (isLocalAiConfigured(env)) {
    return createLocalOpenAIClient({
      baseUrl: env.LOCAL_AI_BASE_URL || DEFAULT_LOCAL_AI_BASE_URL,
      model: env.LOCAL_AI_MODEL || "",
      apiKey: env.LOCAL_AI_API_KEY || "local-ai",
    });
  }
  if (!apiKey) {
    throw new Error("Neither LOCAL_AI_BASE_URL nor GEMINI_API_KEY is configured in environment.");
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

function buildLocalMessages({ systemInstruction, contents, jsonSchemaText = "" }) {
  const messages = [];
  const sysParts = [];
  if (systemInstruction) sysParts.push(String(systemInstruction));
  if (jsonSchemaText) {
    sysParts.push(
      `OUTPUT FORMAT: Return ONLY valid JSON (no markdown fences, no commentary outside JSON) conforming strictly to this JSON Schema:\n${jsonSchemaText}`
    );
  }
  if (sysParts.length > 0) {
    messages.push({ role: "system", content: sysParts.join("\n\n") });
  }
  const userText = typeof contents === "string" ? contents : JSON.stringify(contents);
  messages.push({ role: "user", content: userText });
  return messages;
}

async function callLocalOpenAIChat({
  ai,
  budgetState,
  catalog,
  task,
  systemInstruction,
  contents,
  responseSchema,
  timeoutMs,
  env,
}) {
  const fetchFn = ai.fetchFn || fetch;
  const baseUrl = normalizeLocalBaseUrl(ai.baseUrl || env.LOCAL_AI_BASE_URL) || DEFAULT_LOCAL_AI_BASE_URL;
  const apiKey = ai.apiKey || env.LOCAL_AI_API_KEY || "local-ai";
  let modelId = await resolveLocalModelId({
    baseUrl,
    apiKey,
    preferredModel: ai.model || env.LOCAL_AI_MODEL || "",
    fetchFn,
    skipCache: Boolean(ai.fetchFn && ai.fetchFn !== fetch),
  });
  let triedModelAutodiscovery = !String(ai.model || env.LOCAL_AI_MODEL || "").trim();

  const localTimeoutMs = Math.max(
    30_000,
    Number(env.LOCAL_AI_TIMEOUT_MS || 0) || Math.max(timeoutMs || 0, 8 * 60_000)
  );
  const maxTokens = getMaxOutputTokensForTask(task);
  const jsonSchema = responseSchema ? convertGeminiSchemaToJsonSchema(responseSchema) : null;
  const jsonSchemaText = jsonSchema ? JSON.stringify(jsonSchema) : "";

  console.log(
    `[Local AI] Calling ${modelId} at ${baseUrl} (task=${task}, max_tokens=${maxTokens}${jsonSchema ? ", structured=json_schema" : ""})`
  );

  let formatMode = jsonSchema ? "json_schema" : "none";
  let jsonRetries = 0;
  let transientRetries = 0;
  let activeContents = contents;

  while (true) {
    const body = {
      model: modelId,
      messages: buildLocalMessages({
        systemInstruction,
        contents: activeContents,
        jsonSchemaText: jsonSchema ? jsonSchemaText : "",
      }),
      max_tokens: maxTokens,
      temperature: 0.2,
      stream: false,
    };

    if (formatMode === "json_schema" && jsonSchema) {
      body.response_format = {
        type: "json_schema",
        json_schema: {
          name: `${String(task || "response").replace(/[^a-z0-9_-]/gi, "_")}_schema`,
          strict: true,
          schema: jsonSchema,
        },
      };
    } else if (formatMode === "json_object") {
      body.response_format = { type: "json_object" };
    }

    try {
      const res = await withCallTimeout(
        fetchFn(`${baseUrl}/chat/completions`, {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            Accept: "application/json",
            Authorization: `Bearer ${apiKey}`,
          },
          body: JSON.stringify(body),
        }),
        localTimeoutMs,
        `localChat(${modelId})`
      );

      if (!res.ok) {
        const errBody = await res.text().catch(() => "");
        const err = new Error(`Local AI HTTP ${res.status} from ${baseUrl}: ${errBody.slice(0, 400)}`);
        err.status = res.status;

        // If a pinned alias (e.g. "qwen3.5") isn't matched verbatim, auto-discover the loaded ID from /models
        if (
          !triedModelAutodiscovery &&
          (res.status === 404 || (res.status === 400 && /model.*not found|invalid model|unknown model/i.test(errBody)))
        ) {
          triedModelAutodiscovery = true;
          const discovered = await resolveLocalModelId({
            baseUrl,
            apiKey,
            preferredModel: "",
            fetchFn,
            skipCache: true,
          });
          if (discovered && discovered !== modelId) {
            console.warn(
              `[Local AI] Model '${modelId}' not found on ${baseUrl}; retrying with discovered model '${discovered}'.`
            );
            modelId = discovered;
            continue;
          }
        }

        // Graceful downgrade if the local server doesn't support `response_format: json_schema` or `json_object`
        if (
          (res.status === 400 || res.status === 422) &&
          formatMode !== "none" &&
          /response_format|json_schema|json_object|unsupported|grammar/i.test(errBody)
        ) {
          const nextMode = formatMode === "json_schema" ? "json_object" : "none";
          console.warn(
            `[Local AI] Server rejected response_format=${formatMode}; retrying with formatMode=${nextMode}.`
          );
          formatMode = nextMode;
          continue;
        }
        throw err;
      }

      const data = await res.json();
      const choice = data?.choices?.[0];
      const rawContent = choice?.message?.content ?? choice?.text ?? "";
      const finishReason = String(choice?.finish_reason || "");
      const text = stripThinkingTags(rawContent);

      const promptTokens = Number(data?.usage?.prompt_tokens || 0);
      const completionTokens = Number(data?.usage?.completion_tokens || Math.ceil(String(rawContent).length / 4));
      const totalTokens = Number(data?.usage?.total_tokens || promptTokens + completionTokens);
      const usage = {
        promptTokenCount: promptTokens,
        candidatesTokenCount: completionTokens,
        totalTokenCount: totalTokens,
      };
      if (budgetState) {
        recordUsage(budgetState, modelId, usage, new Date(), catalog);
      }

      let parsed = null;
      if (responseSchema) {
        parsed = parseModelJson(rawContent, { finishReason });
      }

      return {
        model: modelId,
        provider: "local",
        tier: 0,
        thinkingLevel: "LOCAL",
        text,
        parsed,
        usage,
      };
    } catch (err) {
      const msg = String(err?.message || err || "");
      const status = Number(err?.status || 0);

      if (err?.code === "CALL_TIMEOUT") {
        throw err;
      }

      if (err instanceof SyntaxError || err?.code === "INVALID_MODEL_JSON") {
        err.code = "INVALID_MODEL_JSON";
        if (jsonRetries === 0) {
          jsonRetries++;
          if (typeof activeContents === "string") {
            activeContents =
              activeContents +
              "\n\nCRITICAL FORMAT REMINDER: Return ONLY a single valid JSON object matching the requested schema. Do not include commentary or markdown outside JSON.";
          }
          console.warn(`[Local AI] Malformed JSON from ${modelId} (${msg.slice(0, 160)}), retrying once...`);
          continue;
        }
        throw err;
      }

      if (isTransientUnavailableError(err) || status === 429) {
        if (transientRetries < 2) {
          const waitSec = transientRetries === 0 ? 3 : 8;
          transientRetries++;
          console.warn(
            `[Local AI] Transient error talking to ${baseUrl} (${msg.slice(0, 160)}); retrying in ${waitSec}s (${transientRetries}/2)...`
          );
          await sleep(waitSec * 1000);
          continue;
        }
        const unreachable = new Error(
          `Local AI server at ${baseUrl} is unreachable or overloaded (${msg.slice(0, 200)}). Ensure Qwen 3.5 is running on ${baseUrl}.`
        );
        unreachable.code = "LOCAL_AI_UNREACHABLE";
        unreachable.cause = err;
        throw unreachable;
      }

      throw err;
    }
  }
}

/**
 * Execute a structured JSON or text generation call with:
 * - Local OpenAI-compatible Qwen 3.5 support (`http://localhost:1235/v1`) when configured
 * - Automatic task-based Gemini free-tier routing (`router.mjs`) when using cloud Gemini
 * - Exact token accounting (`budget.mjs`)
 * - Graceful retries & optional per-call timeout guard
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

  if (ai?.__isLocalOpenAI) {
    return callLocalOpenAIChat({
      ai,
      budgetState,
      catalog,
      task,
      systemInstruction,
      contents,
      responseSchema,
      timeoutMs,
      env,
    });
  }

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
          provider: "gemini",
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
