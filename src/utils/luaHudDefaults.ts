import fs from 'node:fs';
import {
  clampWowCoord,
  isValidWowAnchor,
  LiveHudWidgetId,
  LiveHudWidgetState,
  LiveHudWidgetUpdate,
  WowAnchorPoint,
  WowHudPosition,
} from './hudCoordinates.ts';
import { resolveConfinedPath } from './workspacePathGuard.ts';

interface LuaHudBinding {
  id: LiveHudWidgetId;
  label: string;
  addon: string;
  filePath: string;
  category: LiveHudWidgetState['category'];
  description: string;
  width: number;
  height: number;
  accentHex: string;
  recommended: WowHudPosition;
  readFromLua: (luaSource: string) => WowHudPosition | null;
  patchLua: (luaSource: string, nextPos: WowHudPosition) => string;
}

const ANCHOR_RE = '(TOPLEFT|TOPRIGHT|BOTTOMLEFT|BOTTOMRIGHT|TOP|BOTTOM|LEFT|RIGHT|CENTER)';
const NUM_RE = '(-?\\d+(?:\\.\\d+)?)';

function parseMatchPos(match: RegExpMatchArray | null): WowHudPosition | null {
  if (!match) return null;
  const anchor = match[1];
  const x = Number(match[2]);
  const y = Number(match[3]);
  if (!isValidWowAnchor(anchor) || !Number.isFinite(x) || !Number.isFinite(y)) {
    return null;
  }
  return {
    anchor,
    x: clampWowCoord(x),
    y: clampWowCoord(y),
  };
}

function makeDraggableAnchorBinding(
  id: LiveHudWidgetId,
  label: string,
  description: string,
  posKey: string,
  width: number,
  height: number,
  accentHex: string,
  recommended: WowHudPosition
): LuaHudBinding {
  const escapedKey = posKey.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const readRegex = new RegExp(
    `MakeDraggableAnchor\\(\\s*\\w+\\s*,\\s*"${escapedKey}"\\s*,\\s*"${ANCHOR_RE}"\\s*,\\s*${NUM_RE}\\s*,\\s*${NUM_RE}\\s*\\)`
  );
  const patchRegex = new RegExp(
    `(MakeDraggableAnchor\\(\\s*\\w+\\s*,\\s*"${escapedKey}"\\s*,\\s*")${ANCHOR_RE}("\\s*,\\s*)${NUM_RE}(\\s*,\\s*)${NUM_RE}(\\s*\\))`
  );

  return {
    id,
    label,
    addon: 'PluribusRaid',
    filePath: 'PluribusRaid/Modules/HiveDBM.lua',
    category: 'Raid & Boss',
    description,
    width,
    height,
    accentHex,
    recommended,
    readFromLua: (src) => parseMatchPos(src.match(readRegex)),
    patchLua: (src, pos) => {
      if (!patchRegex.test(src)) {
        throw new Error(`Could not locate DBM anchor "${posKey}" in HiveDBM.lua`);
      }
      return src.replace(patchRegex, `$1${pos.anchor}$3${pos.x}$5${pos.y}$7`);
    },
  };
}

export const HUD_LUA_BINDINGS: readonly LuaHudBinding[] = [
  {
    id: 'healbot',
    label: 'HealBot + Decursive',
    addon: 'PluribusHealer',
    filePath: 'PluribusHealer/Modules/HiveHealBot.lua',
    category: 'Healer',
    description: 'Click-cast healer raid/party grid and 1-click Decursive frame.',
    width: 240,
    height: 112,
    accentHex: '#38BDF8',
    recommended: { anchor: 'BOTTOMLEFT', x: 24, y: 210 },
    readFromLua: (src) => {
      const m = src.match(
        new RegExp(`point\\s*=\\s*\\{\\s*"${ANCHOR_RE}"\\s*,\\s*${NUM_RE}\\s*,\\s*${NUM_RE}\\s*\\}`)
      );
      return parseMatchPos(m);
    },
    patchLua: (src, pos) => {
      const configRe = new RegExp(
        `(point\\s*=\\s*\\{\\s*")${ANCHOR_RE}("\\s*,\\s*)${NUM_RE}(\\s*,\\s*)${NUM_RE}(\\s*\\})`
      );
      const fallbackTableRe = new RegExp(
        `(local\\s+pt\\s*=\\s*self\\.config\\.point\\s+or\\s+\\{\\s*")${ANCHOR_RE}("\\s*,\\s*)${NUM_RE}(\\s*,\\s*)${NUM_RE}(\\s*\\})`
      );
      const setPointRe = new RegExp(
        `(f:SetPoint\\(pt\\[1\\]\\s+or\\s+")${ANCHOR_RE}(",\\s*UIParent,\\s*pt\\[1\\]\\s+or\\s+")${ANCHOR_RE}(",\\s*pt\\[2\\]\\s+or\\s+)${NUM_RE}(,\\s*pt\\[3\\]\\s+or\\s+)${NUM_RE}(\\))`
      );
      if (!configRe.test(src)) {
        throw new Error('Could not locate HealBot default point in HiveHealBot.lua');
      }
      let next = src.replace(configRe, `$1${pos.anchor}$3${pos.x}$5${pos.y}$7`);
      if (fallbackTableRe.test(next)) {
        next = next.replace(fallbackTableRe, `$1${pos.anchor}$3${pos.x}$5${pos.y}$7`);
      }
      if (setPointRe.test(next)) {
        next = next.replace(
          setPointRe,
          `$1${pos.anchor}$3${pos.anchor}$5${pos.x}$7${pos.y}$9`
        );
      }
      return next;
    },
  },
  makeDraggableAnchorBinding(
    'dbm_timers',
    'DBM Boss Timers',
    'Standard raid encounter ability countdown bars.',
    'normalTimers',
    230,
    96,
    '#38BDF8',
    { anchor: 'RIGHT', x: -220, y: 120 }
  ),
  makeDraggableAnchorBinding(
    'dbm_huge',
    'DBM Huge Timers (≤5s)',
    'Emphasized urgent boss ability countdown bars.',
    'hugeTimers',
    260,
    72,
    '#F59E0B',
    { anchor: 'CENTER', x: 0, y: -90 }
  ),
  makeDraggableAnchorBinding(
    'dbm_warn',
    'DBM Special Warnings',
    'High-priority boss alert banner for interrupts and wipes.',
    'specialWarn',
    360,
    42,
    '#F97316',
    { anchor: 'CENTER', x: 0, y: 160 }
  ),
  makeDraggableAnchorBinding(
    'dbm_range',
    'DBM Range Radar',
    'Proximity check radar for spread mechanics.',
    'rangeFrame',
    168,
    112,
    '#22C55E',
    { anchor: 'RIGHT', x: -24, y: -40 }
  ),
  makeDraggableAnchorBinding(
    'dbm_info',
    'DBM Info Frame',
    'Boss encounter stacks, debuffs, and live status box.',
    'infoFrame',
    204,
    92,
    '#60A5FA',
    { anchor: 'RIGHT', x: -24, y: 90 }
  ),
  {
    id: 'combat_meter',
    label: 'Combat Meter',
    addon: 'PluribusRaid',
    filePath: 'PluribusRaid/Modules/HiveCombatMeter.lua',
    category: 'Raid & Boss',
    description: 'Live DPS, HPS, and Deaths breakdown window.',
    width: 224,
    height: 142,
    accentHex: '#F43F5E',
    recommended: { anchor: 'BOTTOMRIGHT', x: -316, y: 24 },
    readFromLua: (src) => {
      const m = src.match(
        new RegExp(
          `PluribusCombatMeterFrame"[\\s\\S]{0,220}?f:SetPoint\\(\\s*"${ANCHOR_RE}"\\s*,\\s*UIParent\\s*,\\s*"${ANCHOR_RE}"\\s*,\\s*${NUM_RE}\\s*,\\s*${NUM_RE}\\s*\\)`
        )
      );
      if (!m) return null;
      return parseMatchPos([m[0], m[1], m[3], m[4]] as unknown as RegExpMatchArray);
    },
    patchLua: (src, pos) => {
      const re = new RegExp(
        `(PluribusCombatMeterFrame"[\\s\\S]{0,220}?f:SetPoint\\(\\s*")${ANCHOR_RE}("\\s*,\\s*UIParent\\s*,\\s*")${ANCHOR_RE}("\\s*,\\s*)${NUM_RE}(\\s*,\\s*)${NUM_RE}(\\s*\\))`
      );
      if (!re.test(src)) {
        throw new Error('Could not locate PluribusCombatMeterFrame SetPoint in HiveCombatMeter.lua');
      }
      return src.replace(re, `$1${pos.anchor}$3${pos.anchor}$5${pos.x}$7${pos.y}$9`);
    },
  },
  {
    id: 'raid_markers',
    label: 'Raid Marker Bar',
    addon: 'PluribusRaid',
    filePath: 'PluribusRaid/Modules/HiveRaidTools.lua',
    category: 'Raid & Boss',
    description: 'Target skull/cross marker strip, pull timer, and ready check.',
    width: 276,
    height: 36,
    accentHex: '#EAB308',
    recommended: { anchor: 'TOP', x: 0, y: -56 },
    readFromLua: (src) => {
      const m = src.match(
        new RegExp(
          `PluribusRaidMarkerBar"[\\s\\S]{0,160}?bar:SetPoint\\(\\s*"${ANCHOR_RE}"\\s*,\\s*UIParent\\s*,\\s*"${ANCHOR_RE}"\\s*,\\s*${NUM_RE}\\s*,\\s*${NUM_RE}\\s*\\)`
        )
      );
      if (!m) return null;
      return parseMatchPos([m[0], m[1], m[3], m[4]] as unknown as RegExpMatchArray);
    },
    patchLua: (src, pos) => {
      const primaryRe = new RegExp(
        `(PluribusRaidMarkerBar"[\\s\\S]{0,160}?bar:SetPoint\\(\\s*")${ANCHOR_RE}("\\s*,\\s*UIParent\\s*,\\s*")${ANCHOR_RE}("\\s*,\\s*)${NUM_RE}(\\s*,\\s*)${NUM_RE}(\\s*\\))`
      );
      if (!primaryRe.test(src)) {
        throw new Error('Could not locate PluribusRaidMarkerBar SetPoint in HiveRaidTools.lua');
      }
      let next = src.replace(primaryRe, `$1${pos.anchor}$3${pos.anchor}$5${pos.x}$7${pos.y}$9`);
      const fallbackRe = new RegExp(
        `(bar:SetPoint\\(savedPos\\.p1,\\s*UIParent,\\s*savedPos\\.p2\\s+or\\s+savedPos\\.p1,\\s*savedPos\\.x\\s+or\\s+)${NUM_RE}(,\\s*savedPos\\.y\\s+or\\s+)${NUM_RE}(\\))`
      );
      if (fallbackRe.test(next)) {
        next = next.replace(fallbackRe, `$1${pos.x}$3${pos.y}$5`);
      }
      return next;
    },
  },
  {
    id: 'raid_note',
    label: 'Raid Note Overlay',
    addon: 'PluribusRaid',
    filePath: 'PluribusRaid/Modules/HiveRaidCommand.lua',
    category: 'Raid & Boss',
    description: 'On-screen boss assignments and raid leader tactics note.',
    width: 210,
    height: 92,
    accentHex: '#A78BFA',
    recommended: { anchor: 'TOPLEFT', x: 24, y: -220 },
    readFromLua: (src) => {
      const m = src.match(
        new RegExp(
          `PluribusRaidNoteOverlay"[\\s\\S]{0,220}?f:SetPoint\\(pt\\[1\\]\\s+or\\s+"${ANCHOR_RE}",\\s*UIParent,\\s*pt\\[1\\]\\s+or\\s+"${ANCHOR_RE}",\\s*pt\\[2\\]\\s+or\\s+${NUM_RE},\\s*pt\\[3\\]\\s+or\\s+${NUM_RE}\\)`
        )
      );
      if (!m) return null;
      return parseMatchPos([m[0], m[1], m[3], m[4]] as unknown as RegExpMatchArray);
    },
    patchLua: (src, pos) => {
      const re = new RegExp(
        `(PluribusRaidNoteOverlay"[\\s\\S]{0,220}?f:SetPoint\\(pt\\[1\\]\\s+or\\s+")${ANCHOR_RE}(",\\s*UIParent,\\s*pt\\[1\\]\\s+or\\s+")${ANCHOR_RE}(",\\s*pt\\[2\\]\\s+or\\s+)${NUM_RE}(,\\s*pt\\[3\\]\\s+or\\s+)${NUM_RE}(\\))`
      );
      if (!re.test(src)) {
        throw new Error('Could not locate PluribusRaidNoteOverlay SetPoint in HiveRaidCommand.lua');
      }
      return src.replace(re, `$1${pos.anchor}$3${pos.anchor}$5${pos.x}$7${pos.y}$9`);
    },
  },
  {
    id: 'cooldown_strip',
    label: 'Hive Cooldowns Strip',
    addon: 'PluribusCore',
    filePath: 'PluribusCore/Hive/HiveUI.lua',
    category: 'Raid & Boss',
    description: 'Compact draggable raid/guild major cooldown tracker bars.',
    width: 224,
    height: 88,
    accentHex: '#2DD4BF',
    recommended: { anchor: 'LEFT', x: 18, y: 90 },
    readFromLua: (src) => {
      const m = src.match(
        new RegExp(
          `PluribusHiveCooldownStrip"[\\s\\S]{0,180}?f:SetPoint\\(\\s*"${ANCHOR_RE}"\\s*,\\s*UIParent\\s*,\\s*"${ANCHOR_RE}"\\s*,\\s*${NUM_RE}\\s*,\\s*${NUM_RE}\\s*\\)`
        )
      );
      if (!m) return null;
      return parseMatchPos([m[0], m[1], m[3], m[4]] as unknown as RegExpMatchArray);
    },
    patchLua: (src, pos) => {
      const re = new RegExp(
        `(PluribusHiveCooldownStrip"[\\s\\S]{0,180}?f:SetPoint\\(\\s*")${ANCHOR_RE}("\\s*,\\s*UIParent\\s*,\\s*")${ANCHOR_RE}("\\s*,\\s*)${NUM_RE}(\\s*,\\s*)${NUM_RE}(\\s*\\))`
      );
      if (!re.test(src)) {
        throw new Error('Could not locate PluribusHiveCooldownStrip SetPoint in HiveUI.lua');
      }
      return src.replace(re, `$1${pos.anchor}$3${pos.anchor}$5${pos.x}$7${pos.y}$9`);
    },
  },
  {
    id: 'compass_hud',
    label: 'Navigation Compass Arrow',
    addon: 'PluribusNavigation',
    filePath: 'PluribusNavigation/Modules/HiveNavigation.lua',
    category: 'Navigation',
    description: 'Waypoint arrow and live distance/ETA guidance HUD.',
    width: 212,
    height: 86,
    accentHex: '#38BDF8',
    recommended: { anchor: 'TOP', x: 0, y: -110 },
    readFromLua: (src) => {
      const m = src.match(
        new RegExp(
          `PluribusCompassHUD"[\\s\\S]{0,700}?else\\s*\\n\\s*hud:SetPoint\\(\\s*"${ANCHOR_RE}"\\s*,\\s*UIParent\\s*,\\s*"${ANCHOR_RE}"\\s*,\\s*${NUM_RE}\\s*,\\s*${NUM_RE}\\s*\\)`
        )
      );
      if (!m) return null;
      return parseMatchPos([m[0], m[1], m[3], m[4]] as unknown as RegExpMatchArray);
    },
    patchLua: (src, pos) => {
      const hudDefaultRe = new RegExp(
        `(PluribusCompassHUD"[\\s\\S]{0,700}?else\\s*\\n\\s*hud:SetPoint\\(\\s*")${ANCHOR_RE}("\\s*,\\s*UIParent\\s*,\\s*")${ANCHOR_RE}("\\s*,\\s*)${NUM_RE}(\\s*,\\s*)${NUM_RE}(\\s*\\))`
      );
      if (!hudDefaultRe.test(src)) {
        throw new Error('Could not locate PluribusCompassHUD default SetPoint in HiveNavigation.lua');
      }
      let next = src.replace(hudDefaultRe, `$1${pos.anchor}$3${pos.anchor}$5${pos.x}$7${pos.y}$9`);
      const resetRe = new RegExp(
        `(PluribusNavigationUI\\.hudFrame:SetPoint\\(\\s*")${ANCHOR_RE}("\\s*,\\s*UIParent\\s*,\\s*")${ANCHOR_RE}("\\s*,\\s*)${NUM_RE}(\\s*,\\s*)${NUM_RE}(\\s*\\))`
      );
      if (resetRe.test(next)) {
        next = next.replace(resetRe, `$1${pos.anchor}$3${pos.anchor}$5${pos.x}$7${pos.y}$9`);
      }
      const savedFallbackRe = new RegExp(
        `(tonumber\\(cfg\\.navArrowPos\\.x\\)\\s+or\\s+)${NUM_RE}(,\\s*tonumber\\(cfg\\.navArrowPos\\.y\\)\\s+or\\s+)${NUM_RE}(\\))`
      );
      if (savedFallbackRe.test(next)) {
        next = next.replace(savedFallbackRe, `$1${pos.x}$3${pos.y}$5`);
      }
      return next;
    },
  },
  {
    id: 'connoisseur_bar',
    label: 'Connoisseur Quick Bar',
    addon: 'PluribusInventory',
    filePath: 'PluribusInventory/Modules/HiveConnoisseur.lua',
    category: 'Utility',
    description: '1-click Food, Water, Buff Food, Potions, and Bandage bar.',
    width: 272,
    height: 46,
    accentHex: '#FB923C',
    recommended: { anchor: 'BOTTOM', x: 0, y: 168 },
    readFromLua: (src) => {
      const m = src.match(
        new RegExp(
          `PluribusConnoisseurBar"[\\s\\S]{0,160}?bar:SetPoint\\(\\s*"${ANCHOR_RE}"\\s*,\\s*UIParent\\s*,\\s*"${ANCHOR_RE}"\\s*,\\s*${NUM_RE}\\s*,\\s*${NUM_RE}\\s*\\)`
        )
      );
      if (!m) return null;
      return parseMatchPos([m[0], m[1], m[3], m[4]] as unknown as RegExpMatchArray);
    },
    patchLua: (src, pos) => {
      const primaryRe = new RegExp(
        `(PluribusConnoisseurBar"[\\s\\S]{0,160}?bar:SetPoint\\(\\s*")${ANCHOR_RE}("\\s*,\\s*UIParent\\s*,\\s*")${ANCHOR_RE}("\\s*,\\s*)${NUM_RE}(\\s*,\\s*)${NUM_RE}(\\s*\\))`
      );
      if (!primaryRe.test(src)) {
        throw new Error('Could not locate PluribusConnoisseurBar SetPoint in HiveConnoisseur.lua');
      }
      let next = src.replace(primaryRe, `$1${pos.anchor}$3${pos.anchor}$5${pos.x}$7${pos.y}$9`);
      const dragStopRe = new RegExp(
        `(db\\.quickBarPos\\s*=\\s*\\{\\s*pt\\s+or\\s+")${ANCHOR_RE}(",\\s*relPt\\s+or\\s+")${ANCHOR_RE}(",\\s*math\\.floor\\(x\\s+or\\s+)${NUM_RE}(\\),\\s*math\\.floor\\(y\\s+or\\s+)${NUM_RE}(\\)\\s*\\})`
      );
      if (dragStopRe.test(next)) {
        next = next.replace(dragStopRe, `$1${pos.anchor}$3${pos.anchor}$5${pos.x}$7${pos.y}$9`);
      }
      const restoreRe = new RegExp(
        `(bar:SetPoint\\(db\\.quickBarPos\\[1\\],\\s*UIParent,\\s*db\\.quickBarPos\\[2\\]\\s+or\\s+")${ANCHOR_RE}(",\\s*db\\.quickBarPos\\[3\\]\\s+or\\s+)${NUM_RE}(,\\s*db\\.quickBarPos\\[4\\]\\s+or\\s+)${NUM_RE}(\\))`
      );
      if (restoreRe.test(next)) {
        next = next.replace(restoreRe, `$1${pos.anchor}$3${pos.x}$5${pos.y}$7`);
      }
      return next;
    },
  },
  {
    id: 'xp_bar',
    label: 'XP & Gold/hr Bar',
    addon: 'PluribusGear',
    filePath: 'PluribusGear/Modules/HiveGearJudge.lua',
    category: 'Utility',
    description: 'Compact leveling XP progress, XP/hour, and gold/hour bar.',
    width: 340,
    height: 36,
    accentHex: '#8B5CF6',
    recommended: { anchor: 'BOTTOM', x: 0, y: 118 },
    readFromLua: (src) => {
      const m = src.match(
        new RegExp(
          `PluribusGearXPBar"[\\s\\S]{0,160}?f:SetPoint\\(\\s*"${ANCHOR_RE}"\\s*,\\s*UIParent\\s*,\\s*"${ANCHOR_RE}"\\s*,\\s*${NUM_RE}\\s*,\\s*${NUM_RE}\\s*\\)`
        )
      );
      if (!m) return null;
      return parseMatchPos([m[0], m[1], m[3], m[4]] as unknown as RegExpMatchArray);
    },
    patchLua: (src, pos) => {
      const re = new RegExp(
        `(PluribusGearXPBar"[\\s\\S]{0,160}?f:SetPoint\\(\\s*")${ANCHOR_RE}("\\s*,\\s*UIParent\\s*,\\s*")${ANCHOR_RE}("\\s*,\\s*)${NUM_RE}(\\s*,\\s*)${NUM_RE}(\\s*\\))`
      );
      if (!re.test(src)) {
        throw new Error('Could not locate PluribusGearXPBar SetPoint in HiveGearJudge.lua');
      }
      return src.replace(re, `$1${pos.anchor}$3${pos.anchor}$5${pos.x}$7${pos.y}$9`);
    },
  },
  {
    id: 'loot_tracker',
    label: 'Loot Tracker',
    addon: 'PluribusGear',
    filePath: 'PluribusGear/Modules/HiveGearJudge.lua',
    category: 'Utility',
    description: 'Session loot value, AH estimate, and gold tracking feed.',
    width: 248,
    height: 152,
    accentHex: '#4ADE80',
    recommended: { anchor: 'BOTTOMRIGHT', x: -24, y: 140 },
    readFromLua: (src) => {
      const m = src.match(
        new RegExp(
          `PluribusLootTrackerWindow"[\\s\\S]{0,160}?f:SetPoint\\(\\s*"${ANCHOR_RE}"\\s*,\\s*UIParent\\s*,\\s*"${ANCHOR_RE}"\\s*,\\s*${NUM_RE}\\s*,\\s*${NUM_RE}\\s*\\)`
        )
      );
      if (!m) return null;
      return parseMatchPos([m[0], m[1], m[3], m[4]] as unknown as RegExpMatchArray);
    },
    patchLua: (src, pos) => {
      const re = new RegExp(
        `(PluribusLootTrackerWindow"[\\s\\S]{0,160}?f:SetPoint\\(\\s*")${ANCHOR_RE}("\\s*,\\s*UIParent\\s*,\\s*")${ANCHOR_RE}("\\s*,\\s*)${NUM_RE}(\\s*,\\s*)${NUM_RE}(\\s*\\))`
      );
      if (!re.test(src)) {
        throw new Error('Could not locate PluribusLootTrackerWindow SetPoint in HiveGearJudge.lua');
      }
      return src.replace(re, `$1${pos.anchor}$3${pos.anchor}$5${pos.x}$7${pos.y}$9`);
    },
  },
];

const BINDING_BY_ID = new Map<LiveHudWidgetId, LuaHudBinding>(
  HUD_LUA_BINDINGS.map((b) => [b.id, b])
);

export function readAllLuaHudDefaults(workspaceRoot: string): LiveHudWidgetState[] {
  const fileCache = new Map<string, string>();
  const results: LiveHudWidgetState[] = [];

  for (const binding of HUD_LUA_BINDINGS) {
    let luaSource = fileCache.get(binding.filePath);
    if (luaSource === undefined) {
      const absPath = resolveConfinedPath(workspaceRoot, binding.filePath);
      if (absPath && fs.existsSync(absPath)) {
        luaSource = fs.readFileSync(absPath, 'utf8');
        fileCache.set(binding.filePath, luaSource);
      } else {
        luaSource = '';
        fileCache.set(binding.filePath, '');
      }
    }

    const parsed = luaSource ? binding.readFromLua(luaSource) : null;
    const active = parsed ?? binding.recommended;

    results.push({
      id: binding.id,
      label: binding.label,
      addon: binding.addon,
      filePath: binding.filePath,
      category: binding.category,
      description: binding.description,
      width: binding.width,
      height: binding.height,
      accentHex: binding.accentHex,
      anchor: active.anchor,
      x: active.x,
      y: active.y,
      recommended: { ...binding.recommended },
    });
  }

  return results;
}

export function validateHudUpdatesPayload(raw: unknown): {
  valid: boolean;
  error?: string;
  updates: LiveHudWidgetUpdate[];
} {
  if (!Array.isArray(raw) || raw.length === 0) {
    return { valid: false, error: 'Expected a non-empty updates array.', updates: [] };
  }
  if (raw.length > HUD_LUA_BINDINGS.length) {
    return { valid: false, error: 'Too many widget updates provided.', updates: [] };
  }

  const seen = new Set<string>();
  const updates: LiveHudWidgetUpdate[] = [];

  for (const item of raw) {
    if (!item || typeof item !== 'object') {
      return { valid: false, error: 'Invalid widget update object.', updates: [] };
    }
    const candidate = item as Record<string, unknown>;
    const id = candidate.id;
    if (typeof id !== 'string' || !BINDING_BY_ID.has(id as LiveHudWidgetId)) {
      return { valid: false, error: `Unknown HUD widget id: ${String(id)}`, updates: [] };
    }
    if (seen.has(id)) {
      return { valid: false, error: `Duplicate HUD widget id: ${id}`, updates: [] };
    }
    seen.add(id);

    if (!isValidWowAnchor(candidate.anchor)) {
      return {
        valid: false,
        error: `Invalid WoW anchor "${String(candidate.anchor)}" for widget "${id}".`,
        updates: [],
      };
    }

    const x = Number(candidate.x);
    const y = Number(candidate.y);
    if (!Number.isFinite(x) || !Number.isFinite(y) || Math.abs(x) > 1400 || Math.abs(y) > 1400) {
      return {
        valid: false,
        error: `Coordinates out of range (-1400..1400) for widget "${id}".`,
        updates: [],
      };
    }

    updates.push({
      id: id as LiveHudWidgetId,
      anchor: candidate.anchor,
      x: clampWowCoord(x),
      y: clampWowCoord(y),
    });
  }

  return { valid: true, updates };
}

export function applyLuaHudDefaults(
  workspaceRoot: string,
  updates: LiveHudWidgetUpdate[]
): { updatedFiles: string[]; widgets: LiveHudWidgetState[] } {
  const byFile = new Map<string, { binding: LuaHudBinding; pos: WowHudPosition }[]>();

  for (const upd of updates) {
    const binding = BINDING_BY_ID.get(upd.id);
    if (!binding) {
      throw new Error(`Unknown HUD widget id: ${upd.id}`);
    }
    const list = byFile.get(binding.filePath) ?? [];
    list.push({
      binding,
      pos: { anchor: upd.anchor, x: clampWowCoord(upd.x), y: clampWowCoord(upd.y) },
    });
    byFile.set(binding.filePath, list);
  }

  const updatedFiles: string[] = [];

  for (const [relPath, entries] of byFile.entries()) {
    const absPath = resolveConfinedPath(workspaceRoot, relPath);
    if (!absPath || !fs.existsSync(absPath)) {
      throw new Error(`Target Lua file not found: ${relPath}`);
    }

    const original: string = fs.readFileSync(absPath, 'utf8');
    let patched: string = original;

    for (const { binding, pos } of entries) {
      patched = binding.patchLua(patched, pos);
    }

    if (patched !== original) {
      fs.writeFileSync(absPath, patched, 'utf8');
      updatedFiles.push(relPath);
    }
  }

  return {
    updatedFiles,
    widgets: readAllLuaHudDefaults(workspaceRoot),
  };
}
