import test from 'node:test';
import assert from 'node:assert/strict';
import path from 'node:path';
import { resolveConfinedPath } from './workspacePathGuard';

test('resolveConfinedPath allows valid nested addon and workflow paths inside baseDir', () => {
  const base = '/tmp/pluribus-import';
  assert.equal(
    resolveConfinedPath(base, '.github/workflows/issue-triage.yml'),
    path.resolve(base, '.github/workflows/issue-triage.yml')
  );
  assert.equal(
    resolveConfinedPath(base, '.pkgmeta'),
    path.resolve(base, '.pkgmeta')
  );
  assert.equal(
    resolveConfinedPath(base, 'NavMesh/azeroth.nav'),
    path.resolve(base, 'NavMesh/azeroth.nav')
  );
});

test('resolveConfinedPath blocks path traversal, absolute paths, drive letters, and null bytes', () => {
  const base = '/tmp/pluribus-import';
  assert.equal(resolveConfinedPath(base, '../package.json'), null);
  assert.equal(resolveConfinedPath(base, 'Core/../../etc/passwd'), null);
  assert.equal(resolveConfinedPath(base, '/etc/passwd'), null);
  assert.equal(resolveConfinedPath(base, 'C:\\Windows\\System32\\cmd.exe'), null);
  assert.equal(resolveConfinedPath(base, 'Core/Init.lua\0.txt'), null);
  assert.equal(resolveConfinedPath(base, ''), null);
});
