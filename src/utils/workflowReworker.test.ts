import test from 'node:test';
import assert from 'node:assert/strict';
import {
  assessWorkflowOrScript,
  isCurseForgeConfigPath,
  isNavMeshPath,
  STANDARD_PLURIBUS_WORKFLOWS,
} from './workflowReworker';

test('assessWorkflowOrScript marks auto-fix workflows and scripts for deletion', () => {
  const wf = assessWorkflowOrScript(
    '.github/workflows/auto-fix-bugs.yml',
    'name: Auto Fix Bugs\non: [issues]\njobs:\n  fix:\n    steps:\n      - uses: peter-evans/create-pull-request@v6\n'
  );
  assert.equal(wf.action, 'delete');
  assert.equal(wf.category, 'auto-fix');

  const script = assessWorkflowOrScript(
    'scripts/ai-fix-issues.py',
    '# automatically applies patch and runs gh pr create'
  );
  assert.equal(script.action, 'delete');
  assert.equal(script.category, 'auto-fix');
});

test('assessWorkflowOrScript preserves nav mesh tooling untouched', () => {
  const meshScript = assessWorkflowOrScript(
    'scripts/build_navmesh.py',
    '# builds recast/detour navmesh tiles locally'
  );
  assert.equal(meshScript.action, 'keep');
  assert.equal(meshScript.category, 'navmesh-script');
  assert.equal(isNavMeshPath('NavMesh/azeroth.nav'), true);
  assert.equal(isNavMeshPath('data/mmaps/0001.mmtile'), true);
});

test('assessWorkflowOrScript reworks triage, scheduled audit, and CurseForge test+deploy workflows', () => {
  const triage = assessWorkflowOrScript(
    '.github/workflows/issue-triage.yml',
    'on:\n  issues:\n    types: [opened]\njobs:\n  label:\n    steps: []\n'
  );
  assert.equal(triage.action, 'rework');
  assert.equal(triage.category, 'issue-triage');
  assert.ok(triage.reworkedContent?.includes('addLabels'));
  assert.ok(triage.reworkedContent?.includes('needs-info'));

  const audit = assessWorkflowOrScript(
    '.github/workflows/weekly-scan.yml',
    'on:\n  schedule:\n    - cron: "0 0 * * 1"\n'
  );
  assert.equal(audit.action, 'rework');
  assert.equal(audit.category, 'scheduled-audit');
  assert.ok(audit.reworkedContent?.includes('no auto-fix'));

  const deploy = assessWorkflowOrScript(
    '.github/workflows/release-curseforge.yml',
    'name: Release\njobs:\n  deploy:\n    steps:\n      - uses: BigWigsMods/packager@v2\n      - run: gh pr create --title auto-fix\n'
  );
  assert.equal(deploy.action, 'rework');
  assert.equal(deploy.category, 'test-deploy');
  assert.ok(deploy.reworkedContent?.includes('BigWigsMods/packager@v2'));
  assert.ok(deploy.reworkedContent?.includes('Open GitHub issue if tests fail'));
  assert.equal(deploy.reworkedContent?.includes('gh pr create'), false);
});

test('STANDARD_PLURIBUS_WORKFLOWS provides all three required non-autofix workflows with zero paid tokens and recognizes .pkgmeta', () => {
  assert.equal(STANDARD_PLURIBUS_WORKFLOWS.length, 3);
  for (const wf of STANDARD_PLURIBUS_WORKFLOWS) {
    assert.equal(/OPENAI_API_KEY|ANTHROPIC_API_KEY|PAID_TOKEN|CLAUDE_API_KEY/i.test(wf.content), false);
  }
  assert.equal(isCurseForgeConfigPath('.pkgmeta'), true);
  assert.equal(isCurseForgeConfigPath('sub/.luacheckrc'), true);
  assert.equal(isCurseForgeConfigPath('Core/Init.lua'), false);
});

test('assessWorkflowOrScript flags paid-token scripts for deletion and strips paid tokens from triage workflows', () => {
  const paidScript = assessWorkflowOrScript(
    'scripts/check_paid_token.py',
    'import os\ntoken = os.environ["PAID_TOKEN"]\n'
  );
  assert.equal(paidScript.action, 'delete');

  const paidTriage = assessWorkflowOrScript(
    '.github/workflows/issue-triage.yml',
    'on:\n  issues:\n    types: [opened]\nenv:\n  OPENAI_API_KEY: ${{ secrets.OPENAI_API_KEY }}\n'
  );
  assert.equal(paidTriage.action, 'rework');
  assert.equal(paidTriage.reworkedContent?.includes('OPENAI_API_KEY'), false);
});
