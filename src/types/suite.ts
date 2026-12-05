export type NavSection = 'modules' | 'hud' | 'auras' | 'compat' | 'import' | 'export';

export type ModuleCategory = 'Interface' | 'Combat' | 'Raid & Dungeon' | 'Utility';

export type SettingType = 'boolean' | 'number' | 'select';

export interface ModuleSettingDef {
  key: string;
  label: string;
  description: string;
  type: SettingType;
  options?: string[];
  min?: number;
  max?: number;
  step?: number;
  unit?: string;
}

export interface AddonModule {
  id: string;
  name: string;
  category: ModuleCategory;
  summary: string;
  fileName: string;
  memoryKb: number;
  cpuMs: number;
  enabled: boolean;
  clients: ('retail' | 'classic_era' | 'classic_prog')[];
  hudFrameId?: HudFrameId;
  settingsSchema: ModuleSettingDef[];
  settings: Record<string, boolean | number | string>;
}

export type HudFrameId =
  | 'player'
  | 'target'
  | 'party'
  | 'actionBars'
  | 'auras'
  | 'bossTimers'
  | 'combatMeter'
  | 'minimap'
  | 'chat';

export type AnchorPoint =
  | 'CENTER'
  | 'TOP'
  | 'BOTTOM'
  | 'TOPLEFT'
  | 'TOPRIGHT'
  | 'BOTTOMLEFT'
  | 'BOTTOMRIGHT';

export interface HudFrameLayout {
  id: HudFrameId;
  label: string;
  moduleId: string;
  x: number; // Percentage 0..100 of canvas width (frame center X)
  y: number; // Percentage 0..100 of canvas height (frame center Y)
  scale: number; // 0.6..1.5
  opacity: number; // 0.3..1.0
  anchor: AnchorPoint;
  visible: boolean;
}

export type AuraTriggerType =
  | 'Buff Active'
  | 'Debuff on Target'
  | 'Spell Cooldown'
  | 'Target Health %'
  | 'Resource Threshold';

export type AuraVisualStyle = 'Icon + Timer' | 'Progress Bar' | 'Edge Alert';

export type AuraSoundAlert = 'None' | 'Bell' | 'Air Horn' | 'Pulse';

export type WowClassFilter =
  | 'All Classes'
  | 'Warrior'
  | 'Paladin'
  | 'Hunter'
  | 'Rogue'
  | 'Priest'
  | 'Death Knight'
  | 'Shaman'
  | 'Mage'
  | 'Warlock'
  | 'Druid'
  | 'Evoker';

export interface AuraTrigger {
  id: string;
  name: string;
  triggerType: AuraTriggerType;
  spellOrThreshold: string;
  visualStyle: AuraVisualStyle;
  sound: AuraSoundAlert;
  wowClass: WowClassFilter;
  enabled: boolean;
  accentHex: string;
}

export type ClientFlavorId = 'retail' | 'classic_era' | 'classic_prog';

export interface ClientFlavorTarget {
  id: ClientFlavorId;
  name: string;
  expansionLabel: string;
  tocInterfaces: string[];
  enabled: boolean;
}

export interface CompatShim {
  id: string;
  legacyApi: string;
  modernApi: string;
  shimCall: string;
  category: 'Spells' | 'Inventory' | 'Auras' | 'Frames' | 'AddOns';
  notes: string;
  enabled: boolean;
}

export interface SuiteProfile {
  id: string;
  name: string;
  role: string;
  updatedAt: string;
  enabledModules: Record<string, boolean>;
  moduleSettings: Record<string, Record<string, boolean | number | string>>;
  hudFrames: HudFrameLayout[];
  auras: AuraTrigger[];
  clients: Record<ClientFlavorId, boolean>;
  shims: Record<string, boolean>;
}

import type { ImportedProjectFile } from '../utils/zipReader';

export interface SuiteState {
  suiteName: string;
  author: string;
  version: string;
  activeProfileId: string;
  profiles: SuiteProfile[];
  modules: AddonModule[];
  hudFrames: HudFrameLayout[];
  auras: AuraTrigger[];
  clients: ClientFlavorTarget[];
  shims: CompatShim[];
  importedProjectName: string | null;
  importedFiles: ImportedProjectFile[];
  preserveRepoStructure: boolean;
}

export interface GeneratedFile {
  path: string;
  language: 'toc' | 'lua' | 'xml' | 'workflow' | 'script' | 'config' | 'binary' | 'text';
  content: string;
  binaryData?: Uint8Array;
  bytes: number;
  source?: 'suite' | 'imported';
}
