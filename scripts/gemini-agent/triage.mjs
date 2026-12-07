import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import {
  getModelCatalog,
  loadBudgetState,
  saveBudgetState,
  formatBudgetMarkdown,
} from "./budget.mjs";
import { isTransientUnavailableError } from "./gemini-client.mjs";
import { createGitHubClient } from "./github-api.mjs";
import { ADDON_DIRS } from "./lua-validator.mjs";
import {
  buildOrUpdateCodeIndex,
  formatMemoryIndexMarkdown,
  loadCodeIndex,
  loadMemoryState,
  queryCodeIndex,
  retrieveRelevantMemory,
  saveCodeIndex,
  saveMemoryState,
} from "./memory-index.mjs";

const __filename = fileURLToPath(import.meta.url);
const AGENT_MARKER = "<!-- pluribus-gemini-agent -->";
const REPO_ROOT = path.resolve(process.env.REPO_ROOT || process.cwd());

const LABEL_STYLES = {
  "priority:critical": { color: "b60205", desc: "Crash, game-breaking bug, or severe taint/lockdown issue" },
  "priority:high": { color: "d93f0b", desc: "Major broken feature or high-impact Lua error" },
  "priority:medium": { color: "fbca04", desc: "Standard bug or useful improvement" },
  "priority:low": { color: "0e8a16", desc: "Minor polish, typo, or nice-to-have feature" },
  "type:bug": { color: "d73a4a", desc: "Something isn't working or throws Lua errors" },
  "type:enhancement": { color: "a2eeef", desc: "New feature or gameplay improvement" },
  "type:performance": { color: "5319e7", desc: "Memory, FPS, or sync optimization" },
  "type:compat": { color: "006b75", desc: "Warcraft Forever 1.60.1 (Interface 16001) API compatibility" },
  "type:question": { color: "d876e3", desc: "Usage question or clarification" },
  "type:docs": { color: "0075ca", desc: "Documentation or localization update" },
  "status:needs-info": { color: "f9d0c4", desc: "Waiting for error logs or reproduction steps from reporter" },
  "status:triaged": { color: "1d76db", desc: "Triaged with labels and ready for maintainer review" },
};

/**
 * Zero-AI deterministic issue triage classifier.
 * Classifies clear bug/performance/compat/enhancement/docs/needs-info reports in DE or EN
 * without spending any Gemini tokens, falling back to AI only for questions or ambiguous text.
 */
export function deterministicTriageIssue({ title = "", body = "", threadText = "", indexQuery = null } = {}) {
  const fullText = `${title}\n${body}\n${threadText}`.trim();
  const titleBody = `${title}\n${body}`.trim();
  const lower = fullText.toLowerCase();
  const isGerman = /\b(fehler|absturz|funktioniert nicht|bitte|hilfe|wie kann|warum|ruckelt|leistung|vorschlag|wunsch|frage|beim|mit dem)\b/i.test(titleBody);

  // Detect affected addons from explicit mentions + zero-token code index matches
  const addonSet = new Set();
  for (const addon of ADDON_DIRS) {
    if (new RegExp(`\\b${addon}\\b`, "i").test(fullText)) {
      addonSet.add(addon);
    }
  }
  const keywordAddons = [
    [/\b(healbot|decursive|healer|dispel)\b/i, "PluribusHealer"],
    [/\b(auction|market|finanzamt|tax|steuern|craft|profession|recipe)\b/i, "PluribusEconomy"],
    [/\b(gearjudge|gearadvisor|bis|upgrade arrow|stat weight)\b/i, "PluribusGear"],
    [/\b(grm|lfg|guild roster|guild bank|gilde)\b/i, "PluribusGuild"],
    [/\b(bags?|bank|mail|restocker|connoisseur|inventory|tasche)\b/i, "PluribusInventory"],
    [/\b(atlasloot|codex|loot table|drop rate)\b/i, "PluribusLoot"],
    [/\b(navmesh|pathfinder|waypoint|compass|route|transit|forever|worldmap)\b/i, "PluribusNavigation"],
    [/\b(dbm|combatmeter|dps|raid|cooldown|distress|boss mod|cleu)\b/i, "PluribusRaid"],
    [/\b(tooltip|idtip|quest tooltip)\b/i, "PluribusTooltips"],
  ];
  for (const [re, addon] of keywordAddons) {
    if (re.test(fullText)) addonSet.add(addon);
  }
  for (const f of indexQuery?.topFiles || []) {
    if (f.addon && ADDON_DIRS.includes(f.addon) && (f.score || 0) >= 6) {
      addonSet.add(f.addon);
    }
  }
  const addons = [...addonSet].slice(0, 3);

  // Pure questions should be answered by Gemini so users get a helpful custom answer
  const looksLikeQuestion =
    /^\s*(how|why|can i|is there|where|does|what|wie|warum|kann ich|wo|gibt es)\b/i.test(title.trim()) &&
    /\?/.test(title) &&
    !/\b(error|bug|crash|nil|taint|broken|fehler|absturz|stack|traceback|attempt to)\b/i.test(lower);
  if (looksLikeQuestion) {
    return { confident: false, reason: "question_needs_ai_answer" };
  }

  // Classify type deterministically
  let type = null;
  const hasStackOrCode =
    /(\.lua:\d+|attempt to |stack traceback|ADDON_ACTION_(BLOCKED|FORBIDDEN)|Message:\s|Locals:|```|pluribus[a-z]+\/)/i.test(
      fullText
    );
  const hasCompatSignal =
    /\b(1\.60\.1|16001|lua\s*5\.1|warcraft forever|c_timer|c_container|c_chatinfo|c_spell|unitaura|frontier pattern|%f\[|combatloggetcurrenteventinfo|legacy api)\b/i.test(
      lower
    );
  const hasPerfSignal =
    /\b(fps|lag|stutter|freeze|ruckel|slow|cpu|memory|ram|garbage|collectgarbage|leak|onupdate|throttle|o\(n\^2\)|allocation|frame rate|performance|perf|leistung)\b/i.test(
      lower
    );
  const hasBugSignal =
    hasStackOrCode ||
    /\b(bug|error|crash|nil|taint|lockdown|broken|fails?|failing|exception|doesn'?t work|not working|fehler|absturz|kaputt|funktioniert nicht)\b/i.test(
      lower
    );
  const hasDocsSignal =
    /\b(readme|documentation|docs|typo|translation|localization|übersetzung|anleitung)\b/i.test(lower) && !hasBugSignal;
  const hasEnhancementSignal =
    /\b(feature|enhancement|suggestion|request|add support|add option|would be nice|improve|improvement|vorschlag|wunsch|verbesserung)\b/i.test(
      lower
    ) && !hasBugSignal;

  if (hasCompatSignal && (hasBugSignal || hasStackOrCode)) {
    type = "compat";
  } else if (hasPerfSignal && !hasStackOrCode) {
    type = "performance";
  } else if (hasBugSignal) {
    type = "bug";
  } else if (hasDocsSignal) {
    type = "docs";
  } else if (hasEnhancementSignal) {
    type = "enhancement";
  } else if (hasCompatSignal) {
    type = "compat";
  }

  if (!type) {
    return { confident: false, reason: "ambiguous_type" };
  }

  // Determine priority
  let priority = "medium";
  if (
    /\b(crash|freeze|taint|addon_action_blocked|addon_action_forbidden|combat lockdown|in combat|data loss|corrupt|unusable|absturz)\b/i.test(
      lower
    )
  ) {
    priority = "critical";
  } else if (
    hasStackOrCode ||
    type === "compat" ||
    /\b(broken|fails? to load|cannot open|does not load|high cpu|memory leak|frame leak)\b/i.test(lower)
  ) {
    priority = "high";
  } else if (type === "docs" || /\b(typo|minor|cosmetic|polish|nice to have)\b/i.test(lower)) {
    priority = "low";
  }

  // Estimate complexity (1-5)
  let complexity = 2;
  if (type === "docs") complexity = 1;
  else if (addons.length >= 2 || /\b(navmesh|pathfinder|architecture|sync protocol|refactor)\b/i.test(lower)) complexity = 4;
  else if (type === "performance" || /\b(combat lockdown|secure|taint)\b/i.test(lower)) complexity = 3;

  // Check if a bug report is genuinely missing error logs / repro details
  const cleanBodyLen = String(body || "").replace(/<!--[\s\S]*?-->/g, "").trim().length;
  const vagueBug =
    (type === "bug" || type === "compat") &&
    !hasStackOrCode &&
    cleanBodyLen < 65 &&
    !/\b(steps|repro|when i|click|open|zone|command|\/[a-z]+)\b/i.test(titleBody) &&
    !threadText.trim();

  if (vagueBug) {
    return {
      confident: true,
      type,
      priority: priority === "critical" ? "high" : "medium",
      complexity,
      addons,
      needsMoreInfo: true,
      missingItems: isGerman
        ? ["Lua-Fehlermeldung über `/plberrors` im Spiel", "Kurze Schritte zum Reproduzieren (Fenster, Zone oder Befehl)"]
        : ["Lua error log via `/plberrors` in-game", "Short reproduction steps (affected window, zone, or slash command)"],
      responseMessage: isGerman
        ? "Danke für die Meldung! Damit wir das Problem gezielt beheben können, poste bitte die genaue Lua-Fehlermeldung (im Spiel `/plberrors` eingeben) und kurz, wobei der Fehler auftritt."
        : "Thanks for reporting this! To help us diagnose and fix it quickly, please run `/plberrors` in-game and paste the Lua error log along with short reproduction steps.",
      rationale: "Deterministic triage: vague bug report lacks stack trace and reproduction steps.",
      model: "deterministic-triage",
    };
  }

  return {
    confident: true,
    type,
    priority,
    complexity,
    addons,
    needsMoreInfo: false,
    missingItems: [],
    responseMessage: "",
    rationale: `Deterministic zero-AI triage classified as type:${type}, priority:${priority}.`,
    model: "deterministic-triage",
  };
}

function appendSummary(md) {
  if (process.env.GITHUB_STEP_SUMMARY) {
    fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY, md + "\n\n", "utf8");
  }
}

async function main() {
  const issueNumber = Number(process.env.ISSUE_NUMBER);
  const budgetFile = process.env.BUDGET_STATE_FILE || path.resolve(".ai-state/budget.json");
  const codeIndexFile = process.env.CODE_INDEX_FILE || path.resolve(".ai-state/code-index.json");
  const memoryStateFile = process.env.MEMORY_STATE_FILE || path.resolve(".ai-state/memory.json");
  const commentAuthorType = process.env.COMMENT_AUTHOR_TYPE || "";
  const commentBody = process.env.COMMENT_BODY || "";

  if (!issueNumber) {
    console.log("No ISSUE_NUMBER provided; skipping triage.");
    return;
  }

  // Prevent self-trigger loops on bot comments
  if (commentAuthorType === "Bot" || commentBody.includes(AGENT_MARKER)) {
    console.log("Ignoring bot comment to prevent feedback loop.");
    return;
  }

  const catalog = getModelCatalog(process.env);
  const budgetState = loadBudgetState(budgetFile, new Date(), catalog);
  let codeIndex = loadCodeIndex(codeIndexFile);
  const memoryState = loadMemoryState(memoryStateFile, new Date());
  const gh = createGitHubClient();

  try {
    const issue = await gh.getIssue(issueNumber);
    if (!issue || issue.state !== "open" || issue.pull_request) {
      console.log(`Issue #${issueNumber} is closed or a PR; skipping.`);
      return;
    }

    const existingLabels = new Set((issue.labels || []).map((l) => l.name.toLowerCase()));

    const comments = await gh.listIssueComments(issueNumber);
    const threadText = comments
      .slice(-10)
      .map((c) => {
        const who = c.body?.includes(AGENT_MARKER) ? "AI-Agent" : c.user?.login || "User";
        return `[${who} @ ${c.created_at}]:\n${(c.body || "").slice(0, 2000)}`;
      })
      .join("\n\n---\n\n");

    // Refresh zero-token SHA-256 code index & extract deterministic file/addon hints
    const indexUpdate = buildOrUpdateCodeIndex(REPO_ROOT, codeIndex, new Date());
    codeIndex = indexUpdate.index;
    const indexQuery = queryCodeIndex(codeIndex, {
      title: issue.title,
      body: issue.body,
      threadText,
      maxFiles: 5,
    });

    const alreadyAskedInfo = comments.some(
      (c) => c.body?.includes(AGENT_MARKER) && c.body?.includes("<!-- needs-info -->")
    );
    const userRepliedAfterLastAsk = (() => {
      let lastAskIdx = -1;
      comments.forEach((c, idx) => {
        if (c.body?.includes(AGENT_MARKER) && c.body?.includes("<!-- needs-info -->")) lastAskIdx = idx;
      });
      if (lastAskIdx === -1) return false;
      return comments.slice(lastAskIdx + 1).some((c) => !c.body?.includes(AGENT_MARKER));
    })();

    // Zero-AI deterministic triage first (only falls back to Gemini for questions or ambiguous issues)
    const det = deterministicTriageIssue({
      title: issue.title,
      body: issue.body,
      threadText,
      indexQuery,
    });

    let data = null;
    let usedModel = "deterministic-triage";

    if (det.confident) {
      data = det;
      console.log(`[Triage] Issue #${issueNumber} classified deterministically (0 AI tokens): type=${det.type}, priority=${det.priority}.`);
    } else {
      const { Type } = await import("@google/genai");
      const { createGeminiClient, generateWithBudget } = await import("./gemini-client.mjs");

      const TRIAGE_SCHEMA = {
        type: Type.OBJECT,
        properties: {
          type: { type: Type.STRING, description: "One of: bug, enhancement, performance, compat, question, docs" },
          priority: { type: Type.STRING, description: "One of: critical, high, medium, low" },
          complexity: { type: Type.INTEGER, description: "Estimated engineering complexity from 1 to 5" },
          addons: { type: Type.ARRAY, items: { type: Type.STRING }, description: "Affected Pluribus addon names" },
          needsMoreInfo: { type: Type.BOOLEAN, description: "True ONLY if missing critical info to diagnose or implement." },
          missingItems: { type: Type.ARRAY, items: { type: Type.STRING }, description: "List of missing details if needsMoreInfo is true" },
          responseMessage: { type: Type.STRING, description: "Concise reply in reporter's language (DE/EN) if needsMoreInfo or question." },
          rationale: { type: Type.STRING, description: "1-sentence internal triage rationale." },
        },
        required: ["type", "priority", "complexity", "addons", "needsMoreInfo", "missingItems", "responseMessage", "rationale"],
      };

      const matchedHintLines = indexQuery.topFiles.map(
        (f) =>
          `- ${f.path} (addon=${f.addon || "tools"}, score=${f.score}${
            f.matchedSymbols?.length ? `, symbols=${f.matchedSymbols.slice(0, 4).map((s) => s.name).join(",")}` : ""
          })`
      );
      const memoryCtx = retrieveRelevantMemory(memoryState, {
        addons: indexQuery.topFiles.map((f) => f.addon).filter(Boolean),
        files: indexQuery.topFiles.map((f) => f.path),
        queryText: `${issue.title}\n${(issue.body || "").slice(0, 1500)}`,
        maxLessons: 3,
        maxChars: 900,
      });

      const prompt = [
        `Issue #${issue.number}: ${issue.title}`,
        "",
        "Issue Body:",
        (issue.body || "(empty)").slice(0, 6000),
        "",
        threadText ? `Comment Thread:\n${threadText}` : "Comment Thread: (none)",
        "",
        matchedHintLines.length > 0 ? `Zero-Token Code Index Matches:\n${matchedHintLines.join("\n")}` : "",
        memoryCtx.markdown || "",
        `Valid Pluribus Addon Directories: ${ADDON_DIRS.join(", ")}`,
      ]
        .filter(Boolean)
        .join("\n");

      const systemInstruction = [
        "You are the triage assistant for the Pluribus WoW Addon Suite (Warcraft Forever 1.60.1, Interface 16001, Lua 5.1).",
        "Classify the GitHub issue accurately by type, importance/priority, complexity (1-5), and affected Pluribus* addon folder(s).",
        "Only set needsMoreInfo=true if a bug report lacks error logs/stack trace or reproduction steps needed for maintainers to diagnose what broke, OR a feature request is genuinely unclear.",
        "If the reporter reported a Lua error without pasting the stack trace, ask them to run `/plberrors` in-game and paste the error log.",
        "Do NOT claim that an automated bot will write code or push a fix; maintainers review and fix triaged issues.",
        "Always write responseMessage in the same language the reporter used (German or English).",
      ].join(" ");

      const ai = createGeminiClient();
      const res = await generateWithBudget({
        ai,
        budgetState,
        task: "triage",
        priority: "medium",
        complexity: 1,
        systemInstruction,
        contents: prompt,
        responseSchema: TRIAGE_SCHEMA,
      });
      data = res.parsed || {};
      usedModel = res.model;
    }

    const validTypes = new Set(["bug", "enhancement", "performance", "compat", "question", "docs"]);
    const validPriorities = new Set(["critical", "high", "medium", "low"]);
    const typeVal = validTypes.has(String(data.type).toLowerCase()) ? String(data.type).toLowerCase() : "bug";
    const prioVal = validPriorities.has(String(data.priority).toLowerCase()) ? String(data.priority).toLowerCase() : "medium";
    const complexityVal = Math.max(1, Math.min(5, Math.round(Number(data.complexity) || 2)));
    const addons = (Array.isArray(data.addons) ? data.addons : []).filter((a) => ADDON_DIRS.includes(a));

    const labelsToAdd = [
      `type:${typeVal}`,
      `priority:${prioVal}`,
      `complexity:${complexityVal}`,
      ...addons.map((a) => `addon:${a}`),
    ];

    for (const lbl of labelsToAdd) {
      const style = LABEL_STYLES[lbl] || { color: "0e8a16", desc: "Pluribus automation label" };
      if (lbl.startsWith("addon:")) {
        await gh.ensureLabel(lbl, "1f6feb", `Affects ${lbl.slice(6)}`);
      } else if (lbl.startsWith("complexity:")) {
        await gh.ensureLabel(lbl, "bfd4f2", `Estimated complexity ${lbl.slice(11)}/5`);
      } else {
        await gh.ensureLabel(lbl, style.color, style.desc);
      }
    }

    for (const existing of existingLabels) {
      if (
        (existing.startsWith("priority:") && existing !== `priority:${prioVal}`) ||
        (existing.startsWith("type:") && existing !== `type:${typeVal}`) ||
        (existing.startsWith("complexity:") && existing !== `complexity:${complexityVal}`)
      ) {
        await gh.removeLabel(issueNumber, existing);
      }
    }

    if (typeVal === "question" && data.responseMessage) {
      await gh.addLabels(issueNumber, labelsToAdd);
      await gh.removeLabel(issueNumber, "status:needs-info");
      await gh.addComment(
        issueNumber,
        `${AGENT_MARKER}\n${data.responseMessage}\n\n<sub>Triaged via \`${usedModel}\` · ${labelsToAdd.map((l) => `\`${l}\``).join(" ")}</sub>`
      );
      appendSummary(
        `### Triage #${issueNumber}: Answered Question\n${formatBudgetMarkdown(budgetState, new Date(), catalog)}\n\n${formatMemoryIndexMarkdown(codeIndex, memoryState)}`
      );
      return;
    }

    if (data.needsMoreInfo && (!alreadyAskedInfo || userRepliedAfterLastAsk)) {
      await gh.ensureLabel("status:needs-info", LABEL_STYLES["status:needs-info"].color, LABEL_STYLES["status:needs-info"].desc);
      labelsToAdd.push("status:needs-info");
      await gh.addLabels(issueNumber, labelsToAdd);
      await gh.removeLabel(issueNumber, "status:triaged");

      const askBody =
        data.responseMessage && data.responseMessage.trim()
          ? data.responseMessage.trim()
          : `Could you please share the Lua error log (run \`/plberrors\` in-game) and short reproduction steps so we can investigate this?`;
      const checklist =
        Array.isArray(data.missingItems) && data.missingItems.length > 0
          ? `\n\n**Needed details:**\n${data.missingItems.map((m) => `- ${m}`).join("\n")}`
          : "";

      await gh.addComment(
        issueNumber,
        `${AGENT_MARKER}\n<!-- needs-info -->\n${askBody}${checklist}\n\n<sub>Once you reply with these details, this issue will be re-triaged automatically for maintainer review. (\`${usedModel}\`)</sub>`
      );
      appendSummary(
        `### Triage #${issueNumber}: Requested More Info (${usedModel})\n${formatBudgetMarkdown(budgetState, new Date(), catalog)}\n\n${formatMemoryIndexMarkdown(codeIndex, memoryState)}`
      );
      return;
    }

    await gh.ensureLabel("status:triaged", LABEL_STYLES["status:triaged"].color, LABEL_STYLES["status:triaged"].desc);
    labelsToAdd.push("status:triaged");
    await gh.addLabels(issueNumber, labelsToAdd);
    await gh.removeLabel(issueNumber, "status:needs-info");

    console.log(`Issue #${issueNumber} triaged (${labelsToAdd.join(", ")}) via ${usedModel}.`);

    appendSummary(
      `### Triage #${issueNumber}: Labeled & Triaged (\`${usedModel}\`)\nLabels: ${labelsToAdd.map((l) => `\`${l}\``).join(", ")}\n\n${formatBudgetMarkdown(budgetState, new Date(), catalog)}\n\n${formatMemoryIndexMarkdown(codeIndex, memoryState)}`
    );
  } catch (err) {
    if (err?.code === "BUDGET_EXHAUSTED") {
      console.log("[Triage] Daily free-tier quota exhausted; triage will resume after quota reset.");
      appendSummary(`### Triage #${issueNumber}: Deferred (Daily Free Quota Exhausted)\n${formatBudgetMarkdown(budgetState, new Date(), catalog)}`);
      return;
    }
    if (isTransientUnavailableError(err)) {
      console.warn(`[Triage] Gemini API temporarily unavailable (503/high demand): ${err.message}; exiting cleanly.`);
      appendSummary(`### Triage #${issueNumber}: Deferred (Gemini API Temporarily Unavailable / 503)\n- Will retry cleanly on the next issue update or comment.\n\n${formatBudgetMarkdown(budgetState, new Date(), catalog)}`);
      return;
    }
    throw err;
  } finally {
    budgetState.runsToday = (budgetState.runsToday || 0) + 1;
    saveBudgetState(budgetFile, budgetState, new Date());
    saveCodeIndex(codeIndexFile, codeIndex, new Date());
    saveMemoryState(memoryStateFile, memoryState, new Date());
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === __filename) {
  main().catch((err) => {
    console.error("[Triage Fatal]", err);
    process.exit(1);
  });
}
