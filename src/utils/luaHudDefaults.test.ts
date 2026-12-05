import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import {
  canvasPctToWowPoint,
  overlapsCenterSafeZone,
  reanchorWowPosition,
  WOW_ANCHOR_POINTS,
  wowPointToCanvasPct,
} from './hudCoordinates.ts';
import {
  applyLuaHudDefaults,
  HUD_LUA_BINDINGS,
  readAllLuaHudDefaults,
  validateHudUpdatesPayload,
} from './luaHudDefaults.ts';

const WORKSPACE_ROOT = process.cwd();

test('reads live HUD defaults from real Pluribus Lua addon files', () => {
  const widgets = readAllLuaHudDefaults(WORKSPACE_ROOT);
  assert.equal(widgets.length, HUD_LUA_BINDINGS.length);

  const healbot = widgets.find((w) => w.id === 'healbot');
  assert.ok(healbot, 'HealBot widget must be registered');
  assert.equal(healbot.filePath, 'PluribusHealer/Modules/HiveHealBot.lua');
  assert.equal(healbot.anchor, 'BOTTOMLEFT');
  assert.equal(healbot.x, 24);
  assert.equal(healbot.y, 210);
  assert.equal(
    overlapsCenterSafeZone(healbot.anchor, healbot.x, healbot.y, healbot.width, healbot.height),
    false,
    'HealBot default startup position must stay clear of the center character safe zone'
  );

  // Verify center (0, 0) IS flagged as overlapping the center safe zone
  assert.equal(overlapsCenterSafeZone('CENTER', 0, 0, 240, 112), true);
  assert.equal(overlapsCenterSafeZone('CENTER', 0, -140, 240, 112), true);
  // Ensure every single binding parses directly from its actual Lua source (not null)
  for (const binding of HUD_LUA_BINDINGS) {
    const luaSrc = fs.readFileSync(path.join(WORKSPACE_ROOT, binding.filePath), 'utf8');
    const parsed = binding.readFromLua(luaSrc);
    assert.ok(parsed, `Binding "${binding.id}" failed to parse from ${binding.filePath}`);
  }
});

test('coordinate conversion round-trips across all 9 WoW anchor points', () => {
  for (const anchor of WOW_ANCHOR_POINTS) {
    const sample = { x: anchor.includes('RIGHT') ? -60 : 60, y: anchor.includes('TOP') ? -80 : 80 };
    if (anchor === 'CENTER') {
      sample.x = -120;
      sample.y = 95;
    }
    const { pctX, pctY } = wowPointToCanvasPct(anchor, sample.x, sample.y, 220, 90);
    const back = canvasPctToWowPoint(pctX, pctY, anchor, 220, 90);
    assert.ok(Math.abs(back.x - sample.x) <= 2, `anchor ${anchor} x mismatch: ${back.x} vs ${sample.x}`);
    assert.ok(Math.abs(back.y - sample.y) <= 2, `anchor ${anchor} y mismatch: ${back.y} vs ${sample.y}`);
  }
});

test('reanchorWowPosition keeps visual center position consistent when switching anchor', () => {
  const before = wowPointToCanvasPct('BOTTOMLEFT', 24, 210, 240, 112);
  const reanchored = reanchorWowPosition('BOTTOMLEFT', 24, 210, 'LEFT', 240, 112);
  const after = wowPointToCanvasPct(reanchored.anchor, reanchored.x, reanchored.y, 240, 112);
  assert.ok(Math.abs(before.pctX - after.pctX) < 0.3);
  assert.ok(Math.abs(before.pctY - after.pctY) < 0.3);
});

test('applyLuaHudDefaults patches all 14 real Pluribus widgets cleanly in isolated copy', () => {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'pluribus-hud-test-'));
  try {
    const uniqueFiles = Array.from(new Set(HUD_LUA_BINDINGS.map((b) => b.filePath)));
    for (const rel of uniqueFiles) {
      const src = path.join(WORKSPACE_ROOT, rel);
      const dst = path.join(tmpDir, rel);
      fs.mkdirSync(path.dirname(dst), { recursive: true });
      fs.copyFileSync(src, dst);
    }

    const res = applyLuaHudDefaults(tmpDir, [
      { id: 'healbot', anchor: 'LEFT', x: 32, y: -85 },
      { id: 'dbm_timers', anchor: 'TOPRIGHT', x: -44, y: -160 },
      { id: 'dbm_huge', anchor: 'CENTER', x: 0, y: -135 },
      { id: 'dbm_warn', anchor: 'TOP', x: 0, y: -190 },
      { id: 'dbm_range', anchor: 'RIGHT', x: -30, y: -70 },
      { id: 'dbm_info', anchor: 'RIGHT', x: -30, y: 110 },
      { id: 'combat_meter', anchor: 'BOTTOMRIGHT', x: -30, y: 40 },
      { id: 'connoisseur_bar', anchor: 'BOTTOM', x: -12, y: 190 },
      { id: 'compass_hud', anchor: 'TOP', x: 10, y: -88 },
      { id: 'raid_markers', anchor: 'TOP', x: -16, y: -42 },
      { id: 'raid_note', anchor: 'TOPLEFT', x: 36, y: -150 },
      { id: 'cooldown_strip', anchor: 'LEFT', x: 22, y: 120 },
      { id: 'xp_bar', anchor: 'BOTTOM', x: 0, y: 96 },
      { id: 'loot_tracker', anchor: 'BOTTOMRIGHT', x: -18, y: 184 },
    ]);

    assert.ok(res.updatedFiles.includes('PluribusHealer/Modules/HiveHealBot.lua'));
    assert.ok(res.updatedFiles.includes('PluribusRaid/Modules/HiveDBM.lua'));
    assert.ok(res.updatedFiles.includes('PluribusRaid/Modules/HiveCombatMeter.lua'));
    assert.ok(res.updatedFiles.includes('PluribusInventory/Modules/HiveConnoisseur.lua'));

    const reloaded = readAllLuaHudDefaults(tmpDir);
    const hb = reloaded.find((w) => w.id === 'healbot')!;
    assert.deepEqual({ anchor: hb.anchor, x: hb.x, y: hb.y }, { anchor: 'LEFT', x: 32, y: -85 });

    const healLua = fs.readFileSync(path.join(tmpDir, 'PluribusHealer/Modules/HiveHealBot.lua'), 'utf8');
    assert.match(healLua, /point = \{ "LEFT", 32, -85 \}/);
    assert.match(healLua, /self\.config\.point or \{ "LEFT", 32, -85 \}/);

    const dbm = reloaded.find((w) => w.id === 'dbm_timers')!;
    assert.deepEqual({ anchor: dbm.anchor, x: dbm.x, y: dbm.y }, { anchor: 'TOPRIGHT', x: -44, y: -160 });

    const cm = reloaded.find((w) => w.id === 'combat_meter')!;
    assert.deepEqual({ anchor: cm.anchor, x: cm.x, y: cm.y }, { anchor: 'BOTTOMRIGHT', x: -30, y: 40 });
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

test('validateHudUpdatesPayload rejects unknown IDs, invalid anchors, and out-of-range coordinates', () => {
  assert.equal(validateHudUpdatesPayload([]).valid, false);
  assert.equal(
    validateHudUpdatesPayload([{ id: 'evil_widget', anchor: 'CENTER', x: 0, y: 0 }]).valid,
    false
  );
  assert.equal(
    validateHudUpdatesPayload([{ id: 'healbot', anchor: 'NOWHERE', x: 0, y: 0 }]).valid,
    false
  );
  assert.equal(
    validateHudUpdatesPayload([{ id: 'healbot', anchor: 'CENTER', x: 99999, y: 0 }]).valid,
    false
  );
  assert.equal(
    validateHudUpdatesPayload([{ id: 'healbot', anchor: 'BOTTOMLEFT', x: 24, y: 210 }]).valid,
    true
  );
});
