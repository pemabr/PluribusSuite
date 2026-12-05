import fs from "node:fs";
import path from "node:path";
import { Type } from "@google/genai";
import {
  getModelCatalog,
  loadBudgetState,
  saveBudgetState,
  formatBudgetMarkdown,
} from "./budget.mjs";
import { createGeminiClient, generateWithBudget, isTransientUnavailableError } from "./gemini-client.mjs";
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

const TRIAGE_SCHEMA = {
  type: Type.OBJECT,
  properties: {
    type: {
      type: Type.STRING,
      description: "One of: bug, enhancement, performance, compat, question, docs",
    },
    priority: {
      type: Type.STRING,
      description: "One of: critical, high, medium, low",
    },
    complexity: {
      type: Type.INTEGER,
      description: "Estimated engineering complexity from 1 (trivial single-line) to 5 (complex multi-file/navmesh/architecture)",
    },
    addons: {
      type: Type.ARRAY,
      items: { type: Type.STRING },
      description: "Affected Pluribus addon names from the 11 suite folders (e.g. PluribusNavigation, PluribusCore)",
    },
    needsMoreInfo: {
      type: Type.BOOLEAN,
      description: "True ONLY if the issue genuinely cannot be diagnosed or implemented without missing info (e.g. missing Lua stack trace/error log for a vague crash report, or totally unclear feature request). Do NOT ask for info if the problem or requested feature is already actionable!",
    },
    missingItems: {
      type: Type.ARRAY,
      items: { type: Type.STRING },
      description: "List of missing details if needsMoreInfo is true (e.g., '/plberrors Lua stack trace', 'Affected zone/window')",
    },
    responseMessage: {
      type: Type.STRING,
      description: "If needsMoreInfo is true or type is question: a concise, friendly reply in the SAME language as the user (German or English) asking for the exact missing info (mentioning /plberrors for Lua errors) or answering the question. Empty string otherwise.",
    },
    rationale: {
      type: Type.STRING,
      description: "1-sentence internal triage rationale.",
    },
  },
  required: ["type", "priority", "complexity", "addons", "needsMoreInfo", "missingItems", "responseMessage", "rationale"],
};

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
  const ai = createGeminiClient();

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

    const data = res.parsed || {};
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

    // Ensure labels exist with proper colors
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

    // Remove outdated priority/type/complexity labels if re-triaging
    for (const existing of existingLabels) {
      if (
        (existing.startsWith("priority:") && existing !== `priority:${prioVal}`) ||
        (existing.startsWith("type:") && existing !== `type:${typeVal}`) ||
        (existing.startsWith("complexity:") && existing !== `complexity:${complexityVal}`)
      ) {
        await gh.removeLabel(issueNumber, existing);
      }
    }

    // Pure Q&A question: answer immediately without triggering code changes
    if (typeVal === "question" && data.responseMessage) {
      await gh.addLabels(issueNumber, labelsToAdd);
      await gh.removeLabel(issueNumber, "status:needs-info");
      await gh.addComment(
        issueNumber,
        `${AGENT_MARKER}\n${data.responseMessage}\n\n<sub>Triaged via \`${res.model}\` · ${labelsToAdd.map((l) => `\`${l}\``).join(" ")}</sub>`
      );
      appendSummary(
        `### Triage #${issueNumber}: Answered Question\n${formatBudgetMarkdown(budgetState, new Date(), catalog)}\n\n${formatMemoryIndexMarkdown(codeIndex, memoryState)}`
      );
      return;
    }

    // Missing critical info (e.g., error log / stack trace) -> ask reporter once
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
        `${AGENT_MARKER}\n<!-- needs-info -->\n${askBody}${checklist}\n\n<sub>Once you reply with these details, this issue will be re-triaged automatically for maintainer review. (\`${res.model}\`)</sub>`
      );
      appendSummary(
        `### Triage #${issueNumber}: Requested More Info\n${formatBudgetMarkdown(budgetState, new Date(), catalog)}\n\n${formatMemoryIndexMarkdown(codeIndex, memoryState)}`
      );
      return;
    }

    // Actionable -> mark triaged for maintainer review (no automated code patching)
    await gh.ensureLabel("status:triaged", LABEL_STYLES["status:triaged"].color, LABEL_STYLES["status:triaged"].desc);
    labelsToAdd.push("status:triaged");
    await gh.addLabels(issueNumber, labelsToAdd);
    await gh.removeLabel(issueNumber, "status:needs-info");

    console.log(`Issue #${issueNumber} triaged (${labelsToAdd.join(", ")}).`);

    appendSummary(
      `### Triage #${issueNumber}: Labeled & Triaged\nLabels: ${labelsToAdd.map((l) => `\`${l}\``).join(", ")}\n\n${formatBudgetMarkdown(budgetState, new Date(), catalog)}\n\n${formatMemoryIndexMarkdown(codeIndex, memoryState)}`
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

main().catch((err) => {
  console.error("[Triage Fatal]", err);
  process.exit(1);
});
