export type WorkflowAction = 'keep' | 'rework' | 'delete';

export type WorkflowCategory =
  | 'auto-fix'
  | 'issue-triage'
  | 'scheduled-audit'
  | 'test-deploy'
  | 'navmesh-script'
  | 'general-script';

export interface WorkflowAuditAssessment {
  action: WorkflowAction;
  category: WorkflowCategory;
  reason: string;
  reworkedContent?: string;
}

const AUTO_FIX_NAME_RE =
  /(auto[-_ ]?fix|bug[-_ ]?fix|self[-_ ]?heal|auto[-_ ]?patch|auto[-_ ]?pr|patch[-_ ]?bot|fix[-_ ]?issues|claude[-_ ]?fix|copilot[-_ ]?fix|ai[-_ ]?fix|paid[-_ ]?token)/i;

const AUTO_FIX_CONTENT_RE =
  /(git\s+commit.*fix|create-pull-request|peter-evans\/create-pull-request|auto[- ]?fix|apply[- ]?patch|fix[- ]?bug|gh\s+pr\s+create)/i;

const PAID_TOKEN_RE =
  /(PAID_TOKEN|PAID_API_TOKEN|GEMINI_PAID_API_KEY|OPENAI_API_KEY|ANTHROPIC_API_KEY|CLAUDE_API_KEY|LLM_API_KEY|AI_API_KEY|api\.openai\.com|api\.anthropic\.com|paid[-_ ]?token|validatePaidToken|checkPaidToken|verifyPaidToken|createPaidGeminiClient|generateWithPaidModel|gemini-decision-1)/i;

const TRIAGE_RE =
  /(issues:\s*\n\s*types:|addLabels|issue[-_ ]?triage|labeler|needs-info|gather.*info|triage)/i;

const SCHEDULE_AUDIT_RE =
  /(schedule:\s*\n\s*-\s*cron:|cron:|optimization|audit|luacheck|static[-_ ]?analysis|bug[-_ ]?hunt)/i;

const TEST_DEPLOY_RE =
  /(curseforge|bigwigsmods\/packager|cf_api_key|release|deploy|packager|pytest|busted|luacheck|npm\s+test)/i;

const NAVMESH_RE = /(nav[-_ ]?mesh|recast|detour|mmap|mmaps|pathfind|waypoint)/i;

export function isWorkflowOrScriptPath(path: string): boolean {
  const norm = path.replace(/\\/g, '/').toLowerCase();
  return (
    norm.startsWith('.github/workflows/') ||
    norm.startsWith('scripts/') ||
    norm.startsWith('tools/') ||
    norm.endsWith('.sh') ||
    norm.endsWith('.ps1') ||
    norm.endsWith('.py')
  );
}

export function isNavMeshPath(path: string): boolean {
  const norm = path.replace(/\\/g, '/').toLowerCase();
  return (
    NAVMESH_RE.test(norm) ||
    norm.endsWith('.nav') ||
    norm.endsWith('.mmap') ||
    norm.endsWith('.mmtile') ||
    norm.endsWith('.mesh')
  );
}

export function isCurseForgeConfigPath(path: string): boolean {
  const norm = path.replace(/\\/g, '/').toLowerCase();
  const base = norm.split('/').pop() || '';
  return (
    base === '.pkgmeta' ||
    base === '.luacheckrc' ||
    base === '.release' ||
    base === 'curseforge-projects.json'
  );
}

export const STANDARD_PLURIBUS_WORKFLOWS: {
  path: string;
  label: string;
  description: string;
  content: string;
}[] = [
  {
    path: '.github/workflows/issue-triage.yml',
    label: 'Issue Triage & Info Gathering',
    description:
      'Labels incoming issues and prompts reporters for client version, Lua stack trace, and repro steps. Never writes code fixes.',
    content: `name: Pluribus Issue Triage

on:
  issues:
    types: [opened, edited]

permissions:
  issues: write

jobs:
  triage:
    runs-on: ubuntu-latest
    steps:
      - name: Tag issue and request missing diagnostics
        uses: actions/github-script@v7
        with:
          script: |
            const issue = context.payload.issue;
            const body = (issue.body || '').toLowerCase();
            const title = (issue.title || '').toLowerCase();
            const combined = title + ' ' + body;
            const labels = [];

            if (combined.includes('lua') || combined.includes('error') || combined.includes('taint') || combined.includes('bug')) {
              labels.push('bug');
            }
            if (combined.includes('nav') || combined.includes('mesh') || combined.includes('path')) {
              labels.push('navmesh');
            }
            if (combined.includes('classic') || combined.includes('retail') || combined.includes('toc')) {
              labels.push('compatibility');
            }
            if (combined.includes('perf') || combined.includes('fps') || combined.includes('memory') || combined.includes('optimiz')) {
              labels.push('optimization');
            }
            if (labels.length === 0) {
              labels.push('triage');
            }

            await github.rest.issues.addLabels({
              owner: context.repo.owner,
              repo: context.repo.repo,
              issue_number: issue.number,
              labels,
            });

            const missing = [];
            if (!/(retail|classic|11\.|12\.|1\.15|4\.4|5\.5)/.test(combined)) {
              missing.push('- WoW client flavor & patch number (Retail, Classic Era, or Classic Progression)');
            }
            if (labels.includes('bug') && !/(stack|lua|line|message|repro|steps)/.test(combined)) {
              missing.push('- Full Lua error / BugSack trace and steps to reproduce');
            }

            if (missing.length > 0 && context.payload.action === 'opened') {
              await github.rest.issues.addLabels({
                owner: context.repo.owner,
                repo: context.repo.repo,
                issue_number: issue.number,
                labels: ['needs-info'],
              });
              await github.rest.issues.createComment({
                owner: context.repo.owner,
                repo: context.repo.repo,
                issue_number: issue.number,
                body: 'Thanks for reporting this issue for **Pluribus**. To help us investigate, please reply with:\\n' + missing.join('\\n'),
              });
            }
`,
  },
  {
    path: '.github/workflows/scheduled-audit.yml',
    label: 'Periodic Bug & Optimization Scan',
    description:
      'Runs weekly static analysis for deprecated WoW APIs, Lua globals, and optimization opportunities, opening a tracking issue without auto-fixing.',
    content: `name: Pluribus Periodic Bug & Optimization Audit

on:
  schedule:
    - cron: '0 6 * * 1'
  workflow_dispatch:

permissions:
  contents: read
  issues: write

jobs:
  audit:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4

      - name: Scan Lua files for deprecated APIs, safety risks, and optimization chances
        id: scan
        run: |
          python3 - <<'PY'
          import os, re, pathlib
          patterns = [
              ('Deprecated API', r'\\b(GetSpellInfo|GetSpellCooldown|GetContainerNumSlots|UnitBuff|GetAddOnMetadata)\\s*\\('),
              ('Safety / Global Leak', r'\\bgetglobal\\s*\\('),
              ('Optimization', r'SetScript\\s*\\(\\s*["\\']OnUpdate["\\']'),
          ]
          findings = []
          for p in pathlib.Path('.').rglob('*.lua'):
              if '.git' in p.parts:
                  continue
              text = p.read_text(errors='ignore')
              for idx, line in enumerate(text.splitlines(), 1):
                  if line.lstrip().startswith('--'):
                      continue
                  for cat, pat in patterns:
                      if re.search(pat, line):
                          findings.append(f"- **{cat}** \`{p}:{idx}\`: \`{line.strip()[:120]}\`")
          out = pathlib.Path('audit-report.md')
          out.write_text('\\n'.join(findings[:60]) if findings else '')
          print(f"FINDING_COUNT={len(findings)}")
          PY
          echo "has_findings=$(test -s audit-report.md && echo true || echo false)" >> "$GITHUB_OUTPUT"

      - name: Open tracking issue if findings exist (report only — no auto-fix)
        if: steps.scan.outputs.has_findings == 'true'
        uses: actions/github-script@v7
        with:
          script: |
            const fs = require('fs');
            const report = fs.readFileSync('audit-report.md', 'utf8');
            await github.rest.issues.create({
              owner: context.repo.owner,
              repo: context.repo.repo,
              title: '[Audit] Periodic bug & optimization opportunities (' + new Date().toISOString().slice(0, 10) + ')',
              labels: ['audit', 'optimization'],
              body: 'Automated read-only scan found items for manual review (auto-fix is disabled):\\n\\n' + report,
            });
`,
  },
  {
    path: '.github/workflows/test-and-deploy.yml',
    label: 'Test, Report Failure & CurseForge Deploy',
    description:
      'Runs Lua syntax & test suite, creates a GitHub issue on test failure, and deploys unchanged repo structure to CurseForge via BigWigsMods/packager only when tests pass.',
    content: `name: Pluribus Test & CurseForge Deploy

on:
  push:
    branches: [main]
    tags: ['v*']
  pull_request:
    branches: [main]

permissions:
  contents: write
  issues: write

jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4

      - name: Install Lua & Luacheck
        run: sudo apt-get update && sudo apt-get install -y lua5.1 luacheck

      - name: Validate Lua syntax and TOC integrity
        run: |
          set -e
          find . -name '*.lua' -not -path './.git/*' -print0 | xargs -0 -n1 luac5.1 -p
          luacheck . --no-unused-args --no-max-line-length --codes || true
          if [ -d tests ] && ls tests/*.lua >/dev/null 2>&1; then
            for t in tests/*.lua; do lua5.1 "$t"; done
          fi

      - name: Open GitHub issue if tests fail
        if: failure() && github.event_name == 'push'
        uses: actions/github-script@v7
        with:
          script: |
            await github.rest.issues.create({
              owner: context.repo.owner,
              repo: context.repo.repo,
              title: '[CI Failure] Pluribus tests failed on ' + context.sha.slice(0, 7),
              labels: ['bug', 'ci-failure'],
              body: 'Tests failed on commit \`' + context.sha + '\`.\\n\\nRun logs: ' + context.serverUrl + '/' + context.repo.owner + '/' + context.repo.repo + '/actions/runs/' + context.runId + '\\n\\nDeployment to CurseForge was halted.',
            });

  deploy_curseforge:
    needs: test
    if: success() && (startsWith(github.ref, 'refs/tags/v') || github.ref == 'refs/heads/main')
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0

      - name: Package & Deploy to CurseForge (preserves .pkgmeta & nav mesh structure)
        uses: BigWigsMods/packager@v2
        env:
          CF_API_KEY: \${{ secrets.CF_API_KEY }}
          GITHUB_OAUTH: \${{ secrets.GITHUB_TOKEN }}
`,
  },
];

export function assessWorkflowOrScript(
  path: string,
  content: string
): WorkflowAuditAssessment {
  const norm = path.replace(/\\/g, '/');
  const fileName = norm.split('/').pop() || norm;

  // Preserve local nav mesh helper scripts untouched
  if (isNavMeshPath(norm) || NAVMESH_RE.test(content)) {
    return {
      action: 'keep',
      category: 'navmesh-script',
      reason:
        'Nav mesh tooling detected — preserved untouched for your local machine workflow.',
    };
  }

  // Flag bug-fixing / auto-PR / paid-token workflows & scripts for deletion
  if (
    AUTO_FIX_NAME_RE.test(fileName) ||
    AUTO_FIX_CONTENT_RE.test(content) ||
    PAID_TOKEN_RE.test(content)
  ) {
    // If it's a core triage, scheduled audit, or CurseForge test/deploy workflow that used a paid token, rework it to zero-paid-token standard!
    if (norm.startsWith('.github/workflows/')) {
      if (TEST_DEPLOY_RE.test(content) || /test|ci|deploy|release|curse/i.test(fileName)) {
        return {
          action: 'rework',
          category: 'test-deploy',
          reason:
            'Contains CurseForge deploy/tests mixed with auto-fix or paid-token logic. Reworked to run tests, open an issue on failure, and deploy with zero paid tokens.',
          reworkedContent: STANDARD_PLURIBUS_WORKFLOWS[2].content,
        };
      }
      if (TRIAGE_RE.test(content) || /triage|label|issue/i.test(fileName)) {
        return {
          action: 'rework',
          category: 'issue-triage',
          reason:
            'Issue triage workflow referenced auto-fix or a paid API token. Reworked to pure GitHub Script tagging & info gathering with zero paid tokens.',
          reworkedContent: STANDARD_PLURIBUS_WORKFLOWS[0].content,
        };
      }
      if (SCHEDULE_AUDIT_RE.test(content) || /audit|scan|cron|optim/i.test(fileName)) {
        return {
          action: 'rework',
          category: 'scheduled-audit',
          reason:
            'Scheduled audit workflow referenced auto-fix or a paid API token. Reworked to local read-only bug & optimization scan with zero paid tokens.',
          reworkedContent: STANDARD_PLURIBUS_WORKFLOWS[1].content,
        };
      }
    }
    return {
      action: 'delete',
      category: 'auto-fix',
      reason:
        'Automated bug-fixing or paid-token workflow/script — scheduled for deletion (bug fixes stay manual and paid token functions are removed).',
    };
  }

  if (norm.startsWith('.github/workflows/')) {
    // Already-reworked Pluribus free-tier workflows (verified free of auto-fix/paid tokens above)
    if (
      /scripts\/gemini-agent\/(triage|continuous-audit|report-ci-failure|verify-issue-resolution|curseforge-upload|version)\.mjs/i.test(
        content
      ) ||
      /Gemini Issue Triage & Info Gathering|Pluribus CI Quality Gate|Pluribus DB Update|Pluribus Continuous Bug|Pluribus Release & CurseForge|Publish Stable Release/i.test(
        content
      )
    ) {
      return {
        action: 'keep',
        category: /triage/i.test(fileName)
          ? 'issue-triage'
          : /audit/i.test(fileName)
          ? 'scheduled-audit'
          : 'test-deploy',
        reason:
          'Verified Pluribus free-tier workflow — no auto-fix solver or paid-token code present.',
      };
    }

    if (TRIAGE_RE.test(content) || /triage|label|issue/i.test(fileName)) {
      return {
        action: 'rework',
        category: 'issue-triage',
        reason:
          'Issue triage workflow — reworked to tag issues and request missing diagnostics without auto-fixing.',
        reworkedContent: STANDARD_PLURIBUS_WORKFLOWS[0].content,
      };
    }

    if (SCHEDULE_AUDIT_RE.test(content) || /audit|scan|cron|optim/i.test(fileName)) {
      return {
        action: 'rework',
        category: 'scheduled-audit',
        reason:
          'Scheduled bug/optimization scan — reworked to report opportunities as issues only (read-only).',
        reworkedContent: STANDARD_PLURIBUS_WORKFLOWS[1].content,
      };
    }

    if (TEST_DEPLOY_RE.test(content) || /test|ci|deploy|release|curse/i.test(fileName)) {
      return {
        action: 'rework',
        category: 'test-deploy',
        reason:
          'Test & CurseForge deploy workflow — reworked to open an issue on test failure and gate CurseForge deployment on passing tests.',
        reworkedContent: STANDARD_PLURIBUS_WORKFLOWS[2].content,
      };
    }
  }

  return {
    action: 'keep',
    category: 'general-script',
    reason: 'Non-autofix repository script — kept intact.',
  };
}
