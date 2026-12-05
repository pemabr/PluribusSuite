const GITHUB_API = "https://api.github.com";

export function createGitHubClient({
  token = process.env.GITHUB_TOKEN,
  repository = process.env.GITHUB_REPOSITORY,
} = {}) {
  if (!token) throw new Error("GITHUB_TOKEN is required.");
  if (!repository || !repository.includes("/")) {
    throw new Error("GITHUB_REPOSITORY (owner/repo) is required.");
  }
  const [owner, repo] = repository.split("/");

  async function request(method, endpoint, body = null) {
    const url = `${GITHUB_API}${endpoint}`;
    const res = await fetch(url, {
      method,
      headers: {
        Authorization: `Bearer ${token}`,
        Accept: "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
        ...(body ? { "Content-Type": "application/json" } : {}),
      },
      body: body ? JSON.stringify(body) : undefined,
    });
    if (res.status === 204) return null;
    const text = await res.text();
    const data = text ? JSON.parse(text) : null;
    if (!res.ok) {
      throw new Error(`GitHub API ${method} ${endpoint} failed (${res.status}): ${text.slice(0, 300)}`);
    }
    return data;
  }

  return {
    owner,
    repo,
    getIssue(issueNumber) {
      return request("GET", `/repos/${owner}/${repo}/issues/${issueNumber}`);
    },
    listOpenIssues() {
      return request("GET", `/repos/${owner}/${repo}/issues?state=open&per_page=100`);
    },
    listIssueComments(issueNumber) {
      return request("GET", `/repos/${owner}/${repo}/issues/${issueNumber}/comments?per_page=100`);
    },
    createIssue(title, body, labels = []) {
      return request("POST", `/repos/${owner}/${repo}/issues`, { title, body, labels });
    },
    addComment(issueNumber, body) {
      return request("POST", `/repos/${owner}/${repo}/issues/${issueNumber}/comments`, { body });
    },
    async ensureLabel(name, color, description = "") {
      try {
        await request("GET", `/repos/${owner}/${repo}/labels/${encodeURIComponent(name)}`);
      } catch {
        try {
          await request("POST", `/repos/${owner}/${repo}/labels`, { name, color, description });
        } catch {
          // Ignore race condition if label was created simultaneously
        }
      }
    },
    addLabels(issueNumber, labels) {
      if (!labels.length) return null;
      return request("POST", `/repos/${owner}/${repo}/issues/${issueNumber}/labels`, { labels });
    },
    async removeLabel(issueNumber, label) {
      try {
        await request("DELETE", `/repos/${owner}/${repo}/issues/${issueNumber}/labels/${encodeURIComponent(label)}`);
      } catch {
        // Ignore if label was not present
      }
    },
    closeIssue(issueNumber, stateReason = "completed") {
      return request("PATCH", `/repos/${owner}/${repo}/issues/${issueNumber}`, {
        state: "closed",
        state_reason: stateReason,
      });
    },
    dispatchWorkflow(workflowFile, ref = "main", inputs = {}) {
      return request("POST", `/repos/${owner}/${repo}/actions/workflows/${workflowFile}/dispatches`, {
        ref,
        inputs,
      });
    },
  };
}
