import test from 'node:test';
import assert from 'node:assert/strict';
import { createInitialState } from '../data/suiteDefaults';
import { computeSuiteMetrics, escapeLuaString, generateAddonBundle } from './addonGenerator';

test('escapeLuaString escapes quotes, backslashes, and newlines', () => {
  assert.equal(escapeLuaString('Frost "Nova"\\nLine'), 'Frost \\"Nova\\"\\\\nLine');
  assert.equal(escapeLuaString('A\nB'), 'A\\nB');
});

test('computeSuiteMetrics reflects toggled modules and client TOC versions', () => {
  const state = createInitialState();
  const baseMetrics = computeSuiteMetrics(state);
  assert.equal(baseMetrics.enabledCount, 10);
  assert.ok(baseMetrics.tocInterfaces.includes('110105'));
  assert.ok(baseMetrics.tocInterfaces.includes('11507'));

  state.modules = state.modules.map((m) =>
    m.id === 'combatMeter' ? { ...m, enabled: false } : m
  );
  state.clients = state.clients.map((c) =>
    c.id === 'classic_era' ? { ...c, enabled: false } : c
  );

  const nextMetrics = computeSuiteMetrics(state);
  assert.equal(nextMetrics.enabledCount, 9);
  assert.equal(nextMetrics.memoryKb, baseMetrics.memoryKb - 120);
  assert.equal(nextMetrics.tocInterfaces.includes('11507'), false);
});

test('generateAddonBundle in standalone mode builds Pluribus.toc and merges imported Lua under Custom/', () => {
  const state = createInitialState();
  state.preserveRepoStructure = false;
  state.modules = state.modules.map((m) =>
    m.id === 'bossTimers' ? { ...m, enabled: false } : m
  );
  state.auras.push({
    id: 'aura-solar',
    name: 'Solar Beam Ready',
    triggerType: 'Spell Cooldown',
    spellOrThreshold: '78675',
    visualStyle: 'Icon + Timer',
    sound: 'Bell',
    wowClass: 'Druid',
    enabled: true,
    accentHex: '#FF7C0A',
  });
  state.importedFiles.push({
    id: 'imp-1',
    path: 'GuildBank.lua',
    originalContent: 'print("Pluribus custom")',
    content: 'print("Pluribus custom")',
    kind: 'lua',
    isBinary: false,
    byteSize: 24,
    includeInBuild: true,
    modernized: false,
    issueCount: 0,
    protectedAsset: false,
  });

  const files = generateAddonBundle(state);
  const paths = files.map((f) => f.path);
  assert.ok(paths.includes('Pluribus.toc'));
  assert.ok(paths.includes('Core/Compat.lua'));
  assert.ok(paths.includes('Custom/GuildBank.lua'));
  assert.equal(paths.includes('Modules/BossTimers.lua'), false);

  const toc = files.find((f) => f.path === 'Pluribus.toc')!;
  assert.ok(toc.content.includes('## Title: Pluribus Forever Suite'));
  assert.ok(toc.content.includes('Custom/GuildBank.lua'));
  assert.equal(toc.content.includes('Modules/BossTimers.lua'), false);

  const aurasFile = files.find((f) => f.path === 'Modules/Auras.lua')!;
  assert.ok(aurasFile.content.includes('Solar Beam Ready'));
  assert.ok(aurasFile.content.includes('78675'));
});

test('generateAddonBundle in CurseForge preservation mode keeps exact repo paths, .pkgmeta, and binary nav meshes intact', () => {
  const state = createInitialState();
  state.preserveRepoStructure = true;
  const meshBlob = new Uint8Array([1, 2, 3, 4, 255]);

  state.importedFiles = [
    {
      id: 'pkg-1',
      path: '.pkgmeta',
      originalContent: 'package-as: Pluribus\n',
      content: 'package-as: Pluribus\n',
      kind: 'config',
      isBinary: false,
      byteSize: 21,
      includeInBuild: true,
      modernized: false,
      issueCount: 0,
      protectedAsset: true,
    },
    {
      id: 'nav-1',
      path: 'NavMesh/zone.nav',
      originalContent: '',
      content: '',
      kind: 'binary',
      isBinary: true,
      byteSize: meshBlob.length,
      includeInBuild: true,
      modernized: false,
      issueCount: 0,
      protectedAsset: true,
    },
    {
      id: 'wf-del',
      path: '.github/workflows/auto-fix.yml',
      originalContent: 'auto-fix',
      content: 'auto-fix',
      kind: 'workflow',
      isBinary: false,
      byteSize: 8,
      includeInBuild: false,
      modernized: false,
      issueCount: 0,
      protectedAsset: false,
      workflowAction: 'delete',
    },
  ];

  const files = generateAddonBundle(state, { 'NavMesh/zone.nav': meshBlob });
  const paths = files.map((f) => f.path);

  assert.ok(paths.includes('.pkgmeta'));
  assert.ok(paths.includes('NavMesh/zone.nav'));
  assert.ok(paths.includes('Core/Compat.lua'));
  assert.equal(paths.includes('.github/workflows/auto-fix.yml'), false);
  assert.equal(paths.some((p) => p.startsWith('Custom/')), false);

  const navOut = files.find((f) => f.path === 'NavMesh/zone.nav')!;
  assert.equal(navOut.language, 'binary');
  assert.deepEqual(Array.from(navOut.binaryData!), [1, 2, 3, 4, 255]);
});
