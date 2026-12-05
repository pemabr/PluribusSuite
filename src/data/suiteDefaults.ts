import {
  AddonModule,
  AuraTrigger,
  ClientFlavorTarget,
  CompatShim,
  HudFrameLayout,
  SuiteProfile,
  SuiteState,
} from '../types/suite';

export const HUD_BACKDROP_SRC = '/src/assets/images/hud_raid_backdrop_1796467203286.jpg';
export const SUITE_BANNER_SRC = '/src/assets/images/suite_emblem_banner_1796467201676.jpg';

export const WOW_CLASS_COLORS: Record<string, string> = {
  'All Classes': '#D9A441',
  Warrior: '#C69B6D',
  Paladin: '#F48CBA',
  Hunter: '#AAD372',
  Rogue: '#FFF468',
  Priest: '#E2E8F0',
  'Death Knight': '#C41E3A',
  Shaman: '#0070DD',
  Mage: '#3FC7EB',
  Warlock: '#8788EE',
  Druid: '#FF7C0A',
  Evoker: '#33937F',
};

export const INITIAL_MODULES: AddonModule[] = [
  {
    id: 'unitFrames',
    name: 'Unit Frames',
    category: 'Interface',
    summary: 'Class-colored Player, Target, Focus, and Party/Raid frames with smooth health prediction and castbars.',
    fileName: 'Modules/UnitFrames.lua',
    memoryKb: 148,
    cpuMs: 0.14,
    enabled: true,
    clients: ['retail', 'classic_era', 'classic_prog'],
    hudFrameId: 'player',
    settingsSchema: [
      { key: 'classColors', label: 'Class-Colored Health Bars', description: 'Tint health fills using native RAID_CLASS_COLORS.', type: 'boolean' },
      { key: 'showAbsorbs', label: 'Incoming Heals & Absorbs', description: 'Render shield overlay and predicted heal bars.', type: 'boolean' },
      { key: 'barTexture', label: 'Status Bar Texture', description: 'SharedMedia texture applied to unit bars.', type: 'select', options: ['Pluribus Flat', 'Smooth Obsidian', 'Armory Gradient'] },
      { key: 'fontSize', label: 'Unit Font Size', description: 'Base label size for health and name text.', type: 'number', min: 10, max: 18, step: 1, unit: 'px' },
    ],
    settings: {
      classColors: true,
      showAbsorbs: true,
      barTexture: 'Pluribus Flat',
      fontSize: 12,
    },
  },
  {
    id: 'actionBars',
    name: 'Action Bars & Keybinds',
    category: 'Interface',
    summary: 'Clean 1–6 bar grid with hover fading, out-of-range red tinting, cooldown text, and quick hover keybinding.',
    fileName: 'Modules/ActionBars.lua',
    memoryKb: 96,
    cpuMs: 0.09,
    enabled: true,
    clients: ['retail', 'classic_era', 'classic_prog'],
    hudFrameId: 'actionBars',
    settingsSchema: [
      { key: 'buttonSize', label: 'Button Size', description: 'Pixel size of each action slot.', type: 'number', min: 28, max: 48, step: 2, unit: 'px' },
      { key: 'showKeybinds', label: 'Show Keybind Labels', description: 'Display shortened bind keys (S-1, M4, Q) in corner.', type: 'boolean' },
      { key: 'fadeOutOfCombat', label: 'Fade Out of Combat', description: 'Lower bar opacity to 40% while resting or flying.', type: 'boolean' },
      { key: 'rangeIndicator', label: 'Out-of-Range Tint', description: 'Desaturate and tint icon red when target is out of range.', type: 'boolean' },
    ],
    settings: {
      buttonSize: 36,
      showKeybinds: true,
      fadeOutOfCombat: false,
      rangeIndicator: true,
    },
  },
  {
    id: 'nameplates',
    name: 'Smart Nameplates',
    category: 'Combat',
    summary: 'Threat-reactive enemy health plates with interruptible cast highlight, quest icons, and aura timers.',
    fileName: 'Modules/Nameplates.lua',
    memoryKb: 112,
    cpuMs: 0.19,
    enabled: true,
    clients: ['retail', 'classic_era', 'classic_prog'],
    settingsSchema: [
      { key: 'threatColors', label: 'Role-Aware Threat Coloring', description: 'Automatically shift bar color on aggro transition.', type: 'boolean' },
      { key: 'interruptHighlight', label: 'Highlight Interruptible Casts', description: 'Accent gold castbar border when spell is kickable.', type: 'boolean' },
      { key: 'plateWidth', label: 'Plate Width', description: 'Horizontal width of enemy nameplates.', type: 'number', min: 100, max: 180, step: 4, unit: 'px' },
    ],
    settings: {
      threatColors: true,
      interruptHighlight: true,
      plateWidth: 136,
    },
  },
  {
    id: 'auras',
    name: 'Aura & Cooldown Engine',
    category: 'Combat',
    summary: 'Zero-bloat native Lua tracker for buffs, target debuffs, spell cooldowns, and execute alerts.',
    fileName: 'Modules/Auras.lua',
    memoryKb: 84,
    cpuMs: 0.11,
    enabled: true,
    clients: ['retail', 'classic_era', 'classic_prog'],
    hudFrameId: 'auras',
    settingsSchema: [
      { key: 'iconSize', label: 'Tracker Icon Size', description: 'Base size for icon-style aura rules.', type: 'number', min: 28, max: 56, step: 2, unit: 'px' },
      { key: 'decimalUnderFive', label: 'Sub-5s Decimals', description: 'Show tenth-of-a-second countdown below 5 seconds.', type: 'boolean' },
      { key: 'soundEnabled', label: 'Enable Audio Cues', description: 'Play alert channels even when ambient music is muted.', type: 'boolean' },
    ],
    settings: {
      iconSize: 40,
      decimalUnderFive: true,
      soundEnabled: true,
    },
  },
  {
    id: 'bossTimers',
    name: 'Encounter Timers',
    category: 'Raid & Dungeon',
    summary: 'Boss mechanic countdown bars, pull timer sync, phase alerts, and Mythic+ affix tracking.',
    fileName: 'Modules/BossTimers.lua',
    memoryKb: 134,
    cpuMs: 0.12,
    enabled: true,
    clients: ['retail', 'classic_era', 'classic_prog'],
    hudFrameId: 'bossTimers',
    settingsSchema: [
      { key: 'emphasizeSeconds', label: 'Emphasize Threshold', description: 'Highlight bars approaching zero within N seconds.', type: 'number', min: 3, max: 10, step: 1, unit: 's' },
      { key: 'autoPullSync', label: 'Sync /pull Timers', description: 'Listen to Blizzard & DBM/BigWigs addon prefix channels.', type: 'boolean' },
      { key: 'growUpward', label: 'Grow Bars Upward', description: 'Stack upcoming abilities upward from anchor.', type: 'boolean' },
    ],
    settings: {
      emphasizeSeconds: 5,
      autoPullSync: true,
      growUpward: false,
    },
  },
  {
    id: 'combatMeter',
    name: 'Combat Meter',
    category: 'Raid & Dungeon',
    summary: 'Lightweight DPS, HPS, Interrupts, and Deaths analyzer with combat segment history.',
    fileName: 'Modules/CombatMeter.lua',
    memoryKb: 120,
    cpuMs: 0.16,
    enabled: true,
    clients: ['retail', 'classic_era', 'classic_prog'],
    hudFrameId: 'combatMeter',
    settingsSchema: [
      { key: 'defaultMode', label: 'Primary Metric', description: 'Default display table on login.', type: 'select', options: ['Damage Done (DPS)', 'Healing Done (HPS)', 'Interrupts', 'Damage Taken'] },
      { key: 'maxRows', label: 'Visible Rows', description: 'Number of players listed before scrolling.', type: 'number', min: 4, max: 12, step: 1, unit: 'rows' },
      { key: 'hideSolo', label: 'Hide When Solo', description: 'Auto-collapse frame outside party or raid groups.', type: 'boolean' },
    ],
    settings: {
      defaultMode: 'Damage Done (DPS)',
      maxRows: 6,
      hideSolo: false,
    },
  },
  {
    id: 'minimap',
    name: 'Minimap & Coordinates',
    category: 'Interface',
    summary: 'Square borderless minimap with live zone coordinates, calendar click, and addon button drawer.',
    fileName: 'Modules/Minimap.lua',
    memoryKb: 52,
    cpuMs: 0.04,
    enabled: true,
    clients: ['retail', 'classic_era', 'classic_prog'],
    hudFrameId: 'minimap',
    settingsSchema: [
      { key: 'showCoords', label: 'Show X/Y Coordinates', description: 'Display player map coordinates beneath minimap.', type: 'boolean' },
      { key: 'collectButtons', label: 'Consolidate Addon Icons', description: 'Gather third-party minimap pins into hover tray.', type: 'boolean' },
      { key: 'mapSize', label: 'Minimap Size', description: 'Square frame dimension in pixels.', type: 'number', min: 140, max: 240, step: 10, unit: 'px' },
    ],
    settings: {
      showCoords: true,
      collectButtons: true,
      mapSize: 180,
    },
  },
  {
    id: 'chat',
    name: 'Chat & Log Cleaner',
    category: 'Utility',
    summary: 'Minimalist chat window with class-colored player names, clickable URL copy, and trade spam filter.',
    fileName: 'Modules/Chat.lua',
    memoryKb: 44,
    cpuMs: 0.03,
    enabled: true,
    clients: ['retail', 'classic_era', 'classic_prog'],
    hudFrameId: 'chat',
    settingsSchema: [
      { key: 'timestamps', label: '24h Timestamps', description: 'Prefix each message with [HH:MM] in muted gray.', type: 'boolean' },
      { key: 'urlCopy', label: 'Clickable Links', description: 'Click any URL in chat to open copy box.', type: 'boolean' },
      { key: 'filterBoostSpam', label: 'Filter Boost Advertisements', description: 'Suppress repetitive WTS carry spam in Trade chat.', type: 'boolean' },
    ],
    settings: {
      timestamps: true,
      urlCopy: true,
      filterBoostSpam: true,
    },
  },
  {
    id: 'bags',
    name: 'Bags & Inventory',
    category: 'Utility',
    summary: 'Unified all-in-one bag grid with item-level overlays, equipment set markers, auto-sell gray junk, and auto-repair.',
    fileName: 'Modules/Bags.lua',
    memoryKb: 78,
    cpuMs: 0.05,
    enabled: true,
    clients: ['retail', 'classic_era', 'classic_prog'],
    settingsSchema: [
      { key: 'autoSellJunk', label: 'Auto-Sell Gray Items', description: 'Automatically sell poor-quality loot at merchants.', type: 'boolean' },
      { key: 'autoRepair', label: 'Auto-Repair Gear', description: 'Repair equipped armor using guild bank first, then personal gold.', type: 'boolean' },
      { key: 'showItemLevel', label: 'Item Level Overlay', description: 'Stamp numeric item level onto equippable gear slots.', type: 'boolean' },
      { key: 'columns', label: 'Bag Grid Columns', description: 'Slots per row in unified container window.', type: 'number', min: 8, max: 16, step: 1, unit: 'cols' },
    ],
    settings: {
      autoSellJunk: true,
      autoRepair: true,
      showItemLevel: true,
      columns: 12,
    },
  },
  {
    id: 'tooltips',
    name: 'Enhanced Tooltips',
    category: 'Utility',
    summary: 'Clean bordered tooltips anchored to cursor or corner with target-of-target, guild rank, and Spell/Item IDs.',
    fileName: 'Modules/Tooltips.lua',
    memoryKb: 38,
    cpuMs: 0.03,
    enabled: true,
    clients: ['retail', 'classic_era', 'classic_prog'],
    settingsSchema: [
      { key: 'anchorMode', label: 'Tooltip Anchor', description: 'Where the game tooltip attaches.', type: 'select', options: ['Bottom-Right Corner', 'Follow Cursor', 'Above Minimap'] },
      { key: 'showIds', label: 'Display Spell & Item IDs', description: 'Append numeric IDs for macro and aura authoring.', type: 'boolean' },
      { key: 'hideInCombat', label: 'Hide Unit Tooltips in Combat', description: 'Prevent mouseover frames obstructing raid mechanics.', type: 'boolean' },
    ],
    settings: {
      anchorMode: 'Bottom-Right Corner',
      showIds: true,
      hideInCombat: false,
    },
  },
];

export const INITIAL_HUD_FRAMES: HudFrameLayout[] = [
  { id: 'player', label: 'Player Frame', moduleId: 'unitFrames', x: 35, y: 69, scale: 1.0, opacity: 1.0, anchor: 'CENTER', visible: true },
  { id: 'target', label: 'Target Frame', moduleId: 'unitFrames', x: 65, y: 69, scale: 1.0, opacity: 1.0, anchor: 'CENTER', visible: true },
  { id: 'party', label: 'Party / Raid Grid', moduleId: 'unitFrames', x: 13, y: 42, scale: 0.95, opacity: 0.95, anchor: 'TOPLEFT', visible: true },
  { id: 'actionBars', label: 'Action Bars', moduleId: 'actionBars', x: 50, y: 89, scale: 1.0, opacity: 1.0, anchor: 'BOTTOM', visible: true },
  { id: 'auras', label: 'Aura Tracker', moduleId: 'auras', x: 50, y: 57, scale: 1.0, opacity: 1.0, anchor: 'CENTER', visible: true },
  { id: 'bossTimers', label: 'Boss Timers', moduleId: 'bossTimers', x: 84, y: 42, scale: 0.95, opacity: 0.95, anchor: 'TOPRIGHT', visible: true },
  { id: 'combatMeter', label: 'Combat Meter', moduleId: 'combatMeter', x: 86, y: 83, scale: 0.95, opacity: 0.92, anchor: 'BOTTOMRIGHT', visible: true },
  { id: 'minimap', label: 'Minimap', moduleId: 'minimap', x: 89, y: 16, scale: 1.0, opacity: 1.0, anchor: 'TOPRIGHT', visible: true },
  { id: 'chat', label: 'Chat Window', moduleId: 'chat', x: 14, y: 85, scale: 0.92, opacity: 0.9, anchor: 'BOTTOMLEFT', visible: true },
];

export const INITIAL_AURAS: AuraTrigger[] = [
  {
    id: 'aura-lust',
    name: 'Bloodlust / Heroism',
    triggerType: 'Buff Active',
    spellOrThreshold: '2825',
    visualStyle: 'Icon + Timer',
    sound: 'Air Horn',
    wowClass: 'All Classes',
    enabled: true,
    accentHex: '#E05D44',
  },
  {
    id: 'aura-kick',
    name: 'Interrupt Ready',
    triggerType: 'Spell Cooldown',
    spellOrThreshold: '6552',
    visualStyle: 'Icon + Timer',
    sound: 'None',
    wowClass: 'All Classes',
    enabled: true,
    accentHex: '#D9A441',
  },
  {
    id: 'aura-execute',
    name: 'Execute Phase',
    triggerType: 'Target Health %',
    spellOrThreshold: '< 20%',
    visualStyle: 'Edge Alert',
    sound: 'Bell',
    wowClass: 'Warrior',
    enabled: true,
    accentHex: '#C69B6D',
  },
  {
    id: 'aura-defensive',
    name: 'Major Defensive Active',
    triggerType: 'Buff Active',
    spellOrThreshold: '871',
    visualStyle: 'Progress Bar',
    sound: 'Pulse',
    wowClass: 'All Classes',
    enabled: true,
    accentHex: '#3FC7EB',
  },
  {
    id: 'aura-flask',
    name: 'Raid Consumable Check',
    triggerType: 'Buff Active',
    spellOrThreshold: '432021',
    visualStyle: 'Icon + Timer',
    sound: 'None',
    wowClass: 'All Classes',
    enabled: false,
    accentHex: '#AAD372',
  },
];

export const INITIAL_CLIENTS: ClientFlavorTarget[] = [
  {
    id: 'retail',
    name: 'World of Warcraft Retail',
    expansionLabel: 'The War Within 11.1.5 & Midnight 12.0',
    tocInterfaces: ['110105', '120000'],
    enabled: true,
  },
  {
    id: 'classic_era',
    name: 'Classic Era & Anniversary',
    expansionLabel: 'Vanilla 1.15.7',
    tocInterfaces: ['11507'],
    enabled: true,
  },
  {
    id: 'classic_prog',
    name: 'Classic Progression',
    expansionLabel: 'Cataclysm 4.4.2 & Mists 5.5.0',
    tocInterfaces: ['40402', '50500'],
    enabled: true,
  },
];

export const INITIAL_SHIMS: CompatShim[] = [
  {
    id: 'shim-spell',
    legacyApi: 'GetSpellInfo(spellID)',
    modernApi: 'C_Spell.GetSpellInfo(spellID)',
    shimCall: 'Pluribus.Compat.GetSpellInfo(spellID)',
    category: 'Spells',
    notes: 'Maps Retail 11.x table return into Classic-compatible multi-return tuple (name, rank, icon, castTime).',
    enabled: true,
  },
  {
    id: 'shim-cd',
    legacyApi: 'GetSpellCooldown(spellID)',
    modernApi: 'C_Spell.GetSpellCooldown(spellID)',
    shimCall: 'Pluribus.Compat.GetSpellCooldown(spellID)',
    category: 'Spells',
    notes: 'Normalizes startTime, duration, and isEnabled across Retail C_Spell and Classic globals.',
    enabled: true,
  },
  {
    id: 'shim-container',
    legacyApi: 'GetContainerNumSlots(bag)',
    modernApi: 'C_Container.GetContainerNumSlots(bag)',
    shimCall: 'Pluribus.Compat.GetBagSlots(bag)',
    category: 'Inventory',
    notes: 'Bridges legacy global bag API with modern C_Container namespace introduced in Dragonflight.',
    enabled: true,
  },
  {
    id: 'shim-aura',
    legacyApi: 'UnitBuff(unit, index)',
    modernApi: 'C_UnitAuras.GetBuffDataByIndex(unit, index)',
    shimCall: 'Pluribus.Compat.GetUnitBuff(unit, index)',
    category: 'Auras',
    notes: 'Unifies AuraData struct access with Classic positional tuple returns without taint.',
    enabled: true,
  },
  {
    id: 'shim-addon',
    legacyApi: 'GetAddOnMetadata(addon, field)',
    modernApi: 'C_AddOns.GetAddOnMetadata(addon, field)',
    shimCall: 'Pluribus.Compat.GetMeta(addon, field)',
    category: 'AddOns',
    notes: 'Resolves TOC metadata safely across all client flavors without deprecated global warnings.',
    enabled: true,
  },
  {
    id: 'shim-backdrop',
    legacyApi: 'CreateFrame("Frame", name, parent)',
    modernApi: 'CreateFrame("Frame", name, parent, "BackdropTemplate")',
    shimCall: 'Pluribus.Compat.CreateBackdropFrame(name, parent)',
    category: 'Frames',
    notes: 'Applies BackdropTemplateMixin automatically when BackdropTemplate is required on Retail & WotLK+.',
    enabled: true,
  },
];

export interface RolePreset {
  id: string;
  label: string;
  description: string;
  enabledModules: Record<string, boolean>;
  frameOverrides: Partial<Record<HudFrameLayout['id'], { x: number; y: number; scale: number }>>;
}

export const ROLE_PRESETS: RolePreset[] = [
  {
    id: 'raid-dps',
    label: 'Raid DPS',
    description: 'Centered unit frames, prominent aura row, boss timers & combat meter.',
    enabledModules: {
      unitFrames: true,
      actionBars: true,
      nameplates: true,
      auras: true,
      bossTimers: true,
      combatMeter: true,
      minimap: true,
      chat: true,
      bags: true,
      tooltips: true,
    },
    frameOverrides: {
      player: { x: 34, y: 71, scale: 1.0 },
      target: { x: 66, y: 71, scale: 1.0 },
      party: { x: 13, y: 44, scale: 0.9 },
      auras: { x: 50, y: 60, scale: 1.05 },
      bossTimers: { x: 84, y: 42, scale: 0.95 },
    },
  },
  {
    id: 'mplus-tank',
    label: 'Mythic+ Tank',
    description: 'High-visibility nameplates, centered boss timers, compact party grid.',
    enabledModules: {
      unitFrames: true,
      actionBars: true,
      nameplates: true,
      auras: true,
      bossTimers: true,
      combatMeter: true,
      minimap: true,
      chat: true,
      bags: true,
      tooltips: true,
    },
    frameOverrides: {
      player: { x: 32, y: 68, scale: 1.05 },
      target: { x: 68, y: 68, scale: 1.05 },
      party: { x: 14, y: 52, scale: 1.0 },
      auras: { x: 50, y: 56, scale: 1.1 },
      bossTimers: { x: 82, y: 46, scale: 1.05 },
    },
  },
  {
    id: 'arena-healer',
    label: 'Arena Healer',
    description: 'Center-bottom party grid for rapid mouseover healing; combat meter disabled.',
    enabledModules: {
      unitFrames: true,
      actionBars: true,
      nameplates: true,
      auras: true,
      bossTimers: false,
      combatMeter: false,
      minimap: true,
      chat: true,
      bags: true,
      tooltips: true,
    },
    frameOverrides: {
      player: { x: 26, y: 68, scale: 0.95 },
      target: { x: 74, y: 68, scale: 0.95 },
      party: { x: 50, y: 69, scale: 1.1 },
      auras: { x: 50, y: 51, scale: 1.0 },
    },
  },
  {
    id: 'classic-leveling',
    label: 'Classic Leveling',
    description: 'Minimalist open viewport with bags, tooltips, and action bars; zero raid clutter.',
    enabledModules: {
      unitFrames: true,
      actionBars: true,
      nameplates: true,
      auras: false,
      bossTimers: false,
      combatMeter: false,
      minimap: true,
      chat: true,
      bags: true,
      tooltips: true,
    },
    frameOverrides: {
      player: { x: 35, y: 76, scale: 0.95 },
      target: { x: 65, y: 76, scale: 0.95 },
      party: { x: 12, y: 38, scale: 0.9 },
    },
  },
];

export const LEGACY_LUA_SAMPLES: { id: string; label: string; code: string }[] = [
  {
    id: 'bag-scanner',
    label: 'Legacy Junk Seller (Classic)',
    code: `local function SellGrayItems()
  for bag = 0, 4 do
    local slots = GetContainerNumSlots(bag)
    for slot = 1, slots do
      local link = GetContainerItemLink(bag, slot)
      if link then
        local _, _, quality = GetItemInfo(link)
        if quality == 0 then
          UseContainerItem(bag, slot)
        end
      end
    end
  end
end`,
  },
  {
    id: 'spell-checker',
    label: 'Old Cooldown & Buff Tracker',
    code: `local function CheckHeroism(unit)
  local name, _, icon = GetSpellInfo(2825)
  local start, duration = GetSpellCooldown(2825)
  for i = 1, 40 do
    local buffName = UnitBuff(unit, i)
    if buffName == name then
      print("Active:", buffName, icon, start, duration)
    end
  end
end`,
  },
  {
    id: 'frame-backdrop',
    label: 'Legacy Bordered Panel',
    code: `local version = GetAddOnMetadata("MyOldAddon", "Version")
local panel = CreateFrame("Frame", "MyOldPanel", UIParent)
panel:SetSize(240, 120)
panel:SetPoint("CENTER")
panel:SetBackdrop({
  bgFile = "Interface\\\\Buttons\\\\WHITE8x8",
  edgeFile = "Interface\\\\Buttons\\\\WHITE8x8",
  edgeSize = 1,
})`,
  },
];

export function createInitialProfile(): SuiteProfile {
  const enabledModules: Record<string, boolean> = {};
  const moduleSettings: Record<string, Record<string, boolean | number | string>> = {};
  for (const mod of INITIAL_MODULES) {
    enabledModules[mod.id] = mod.enabled;
    moduleSettings[mod.id] = { ...mod.settings };
  }
  const clients = { retail: true, classic_era: true, classic_prog: true };
  const shims: Record<string, boolean> = {};
  for (const s of INITIAL_SHIMS) {
    shims[s.id] = s.enabled;
  }
  return {
    id: 'profile-main',
    name: 'Main — Raid DPS',
    role: 'Raid DPS',
    updatedAt: '2026-12-05',
    enabledModules,
    moduleSettings,
    hudFrames: INITIAL_HUD_FRAMES.map((f) => ({ ...f })),
    auras: INITIAL_AURAS.map((a) => ({ ...a })),
    clients,
    shims,
  };
}

export function createInitialState(): SuiteState {
  const defaultProfile = createInitialProfile();
  return {
    suiteName: 'Pluribus',
    author: 'Azerothian Engineer',
    version: '1.0.0',
    activeProfileId: defaultProfile.id,
    profiles: [defaultProfile],
    modules: INITIAL_MODULES.map((m) => ({ ...m, settings: { ...m.settings } })),
    hudFrames: INITIAL_HUD_FRAMES.map((f) => ({ ...f })),
    auras: INITIAL_AURAS.map((a) => ({ ...a })),
    clients: INITIAL_CLIENTS.map((c) => ({ ...c })),
    shims: INITIAL_SHIMS.map((s) => ({ ...s })),
    importedProjectName: null,
    importedFiles: [],
    preserveRepoStructure: true,
  };
}
