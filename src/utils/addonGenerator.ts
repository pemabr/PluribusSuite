import { GeneratedFile, SuiteState } from '../types/suite';

export interface SuiteMetrics {
  enabledCount: number;
  totalCount: number;
  memoryKb: number;
  cpuMs: number;
  activeAuras: number;
  activeShims: number;
  importedIncludedCount: number;
  tocInterfaces: string[];
}

export function escapeLuaString(input: string): string {
  return input
    .replace(/\\/g, '\\\\')
    .replace(/"/g, '\\"')
    .replace(/\r?\n/g, '\\n');
}

export function luaValue(val: boolean | number | string): string {
  if (typeof val === 'boolean') return val ? 'true' : 'false';
  if (typeof val === 'number') return Number.isFinite(val) ? String(val) : '0';
  return `"${escapeLuaString(val)}"`;
}

export function computeSuiteMetrics(state: SuiteState): SuiteMetrics {
  const enabledModules = state.modules.filter((m) => m.enabled);
  const includedImported = (state.importedFiles || []).filter(
    (f) => f.includeInBuild
  );
  const coreMemoryKb = 64;
  const coreCpuMs = 0.04;
  const importedMemKb = includedImported
    .filter((f) => f.kind === 'lua')
    .reduce(
      (acc, f) => acc + Math.max(4, Math.round(f.content.length / 256)),
      0
    );
  const memoryKb =
    enabledModules.reduce((acc, m) => acc + m.memoryKb, coreMemoryKb) +
    importedMemKb;
  const cpuMs = Number(
    (
      enabledModules.reduce((acc, m) => acc + m.cpuMs, coreCpuMs) +
      includedImported.filter((f) => f.kind === 'lua').length * 0.02
    ).toFixed(2)
  );
  const tocInterfaces = state.clients
    .filter((c) => c.enabled)
    .flatMap((c) => c.tocInterfaces);

  return {
    enabledCount: enabledModules.length,
    totalCount: state.modules.length,
    memoryKb,
    cpuMs,
    activeAuras: state.auras.filter((a) => a.enabled).length,
    activeShims: state.shims.filter((s) => s.enabled).length,
    importedIncludedCount: includedImported.length,
    tocInterfaces: tocInterfaces.length > 0 ? tocInterfaces : ['110105'],
  };
}

function generateToc(state: SuiteState, metrics: SuiteMetrics): string {
  const safeName = state.suiteName.replace(/[^A-Za-z0-9_-]/g, '') || 'Pluribus';
  const enabledFiles = state.modules.filter((m) => m.enabled).map((m) => m.fileName);
  const importedLoadFiles = (state.importedFiles || [])
    .filter((f) => f.includeInBuild && (f.kind === 'lua' || f.kind === 'xml'))
    .map((f) => `Custom/${f.path.replace(/^\/+/, '')}`);

  const lines = [
    `## Interface: ${metrics.tocInterfaces.join(', ')}`,
    `## Title: ${state.suiteName} Forever Suite`,
    `## Notes: Evergreen modular UI, Aura Engine, and cross-expansion compatibility layer.`,
    `## Author: ${state.author}`,
    `## Version: ${state.version}`,
    `## SavedVariables: ${safeName}DB`,
    `## SavedVariablesPerCharacter: ${safeName}CharDB`,
    `## X-Category: Interface Enhancements`,
    '',
    'Core/Compat.lua',
    'Core/Config.lua',
    'Core/Init.lua',
    ...enabledFiles,
    ...(importedLoadFiles.length > 0
      ? ['', '# Imported Project Files', ...importedLoadFiles]
      : []),
    '',
  ];
  return lines.join('\n');
}

function generateCompatLua(state: SuiteState): string {
  const safeName = state.suiteName.replace(/[^A-Za-z0-9_-]/g, '') || 'Pluribus';
  const enabledShimIds = new Set(state.shims.filter((s) => s.enabled).map((s) => s.id));

  const sections: string[] = [
    `-- ${state.suiteName} Cross-Expansion Compatibility Shield`,
    `-- Targets Retail (11.x / 12.x), Classic Era (1.15.x), and Classic Progression.`,
    `local addonName, ns = ...`,
    `ns.Compat = ns.Compat or {}`,
    `local Compat = ns.Compat`,
    '',
    `Compat.IS_RETAIL = (WOW_PROJECT_ID == WOW_PROJECT_MAINLINE)`,
    `Compat.IS_CLASSIC_ERA = (WOW_PROJECT_ID == WOW_PROJECT_CLASSIC)`,
    `Compat.IS_CLASSIC_PROG = (not Compat.IS_RETAIL and not Compat.IS_CLASSIC_ERA)`,
    '',
  ];

  if (enabledShimIds.has('shim-spell')) {
    sections.push(
      `function Compat.GetSpellInfo(spellID)`,
      `  if C_Spell and C_Spell.GetSpellInfo then`,
      `    local info = C_Spell.GetSpellInfo(spellID)`,
      `    if not info then return nil end`,
      `    return info.name, nil, info.iconID, info.castTime, info.minRange, info.maxRange, info.spellID`,
      `  end`,
      `  return GetSpellInfo(spellID)`,
      `end`,
      ''
    );
  }

  if (enabledShimIds.has('shim-cd')) {
    sections.push(
      `function Compat.GetSpellCooldown(spellID)`,
      `  if C_Spell and C_Spell.GetSpellCooldown then`,
      `    local info = C_Spell.GetSpellCooldown(spellID)`,
      `    if not info then return 0, 0, true end`,
      `    return info.startTime, info.duration, info.isEnabled`,
      `  end`,
      `  return GetSpellCooldown(spellID)`,
      `end`,
      ''
    );
  }

  if (enabledShimIds.has('shim-container')) {
    sections.push(
      `function Compat.GetBagSlots(bagID)`,
      `  if C_Container and C_Container.GetContainerNumSlots then`,
      `    return C_Container.GetContainerNumSlots(bagID)`,
      `  end`,
      `  return GetContainerNumSlots(bagID)`,
      `end`,
      '',
      `function Compat.GetBagItemLink(bagID, slot)`,
      `  if C_Container and C_Container.GetContainerItemLink then`,
      `    return C_Container.GetContainerItemLink(bagID, slot)`,
      `  end`,
      `  return GetContainerItemLink(bagID, slot)`,
      `end`,
      '',
      `function Compat.UseBagItem(bagID, slot)`,
      `  if C_Container and C_Container.UseContainerItem then`,
      `    return C_Container.UseContainerItem(bagID, slot)`,
      `  end`,
      `  return UseContainerItem(bagID, slot)`,
      `end`,
      ''
    );
  }

  if (enabledShimIds.has('shim-aura')) {
    sections.push(
      `function Compat.GetUnitBuff(unit, index)`,
      `  if C_UnitAuras and C_UnitAuras.GetBuffDataByIndex then`,
      `    local aura = C_UnitAuras.GetBuffDataByIndex(unit, index)`,
      `    if not aura then return nil end`,
      `    return aura.name, aura.icon, aura.applications, aura.dispelName, aura.duration, aura.expirationTime, aura.sourceUnit, aura.spellId`,
      `  end`,
      `  return UnitBuff(unit, index)`,
      `end`,
      ''
    );
  }

  if (enabledShimIds.has('shim-addon')) {
    sections.push(
      `function Compat.GetMeta(addon, field)`,
      `  if C_AddOns and C_AddOns.GetAddOnMetadata then`,
      `    return C_AddOns.GetAddOnMetadata(addon, field)`,
      `  end`,
      `  return GetAddOnMetadata(addon, field)`,
      `end`,
      ''
    );
  }

  if (enabledShimIds.has('shim-backdrop')) {
    sections.push(
      `function Compat.CreateBackdropFrame(name, parent)`,
      `  local template = BackdropTemplateMixin and "BackdropTemplate" or nil`,
      `  return CreateFrame("Frame", name, parent or UIParent, template)`,
      `end`,
      ''
    );
  }

  sections.push(
    `_G["${safeName}"] = _G["${safeName}"] or ns`,
    `_G["${safeName}"].Compat = Compat`,
    ''
  );
  return sections.join('\n');
}

function generateConfigLua(state: SuiteState): string {
  const safeName = state.suiteName.replace(/[^A-Za-z0-9_-]/g, '') || 'Pluribus';
  const lines: string[] = [
    `-- ${state.suiteName} SavedVariables Defaults`,
    `local _, ns = ...`,
    '',
    `ns.Defaults = {`,
    `  version = "${escapeLuaString(state.version)}",`,
    `  modules = {`,
  ];

  for (const mod of state.modules) {
    lines.push(`    ["${escapeLuaString(mod.id)}"] = {`);
    lines.push(`      enabled = ${mod.enabled ? 'true' : 'false'},`);
    for (const [k, v] of Object.entries(mod.settings)) {
      lines.push(`      ${k} = ${luaValue(v)},`);
    }
    lines.push(`    },`);
  }

  lines.push(`  },`);
  lines.push(`  layout = {`);

  for (const frame of state.hudFrames) {
    const xPx = Math.round((frame.x - 50) * 19.2);
    const yPx = Math.round((50 - frame.y) * 10.8);
    lines.push(
      `    ["${frame.id}"] = { anchor = "${frame.anchor}", x = ${xPx}, y = ${yPx}, scale = ${frame.scale.toFixed(2)}, opacity = ${frame.opacity.toFixed(2)} },`
    );
  }

  lines.push(`  },`);
  lines.push(`}`);
  lines.push('');
  lines.push(`function ns:InitDB()`);
  lines.push(`  if not _G["${safeName}DB"] then`);
  lines.push(`    _G["${safeName}DB"] = CopyTable(ns.Defaults)`);
  lines.push(`  end`);
  lines.push(`  ns.db = _G["${safeName}DB"]`);
  lines.push(`end`);
  lines.push('');

  return lines.join('\n');
}

function generateInitLua(state: SuiteState): string {
  const safeName = state.suiteName.replace(/[^A-Za-z0-9_-]/g, '') || 'Pluribus';
  const slash = `/${safeName.toLowerCase().slice(0, 4)}`;
  return [
    `-- ${state.suiteName} Core Bootstrap`,
    `local addonName, ns = ...`,
    `ns.Modules = ns.Modules or {}`,
    '',
    `local loader = CreateFrame("Frame")`,
    `loader:RegisterEvent("ADDON_LOADED")`,
    `loader:RegisterEvent("PLAYER_LOGIN")`,
    '',
    `loader:SetScript("OnEvent", function(_, event, arg1)`,
    `  if event == "ADDON_LOADED" and arg1 == addonName then`,
    `    ns:InitDB()`,
    `  elseif event == "PLAYER_LOGIN" then`,
    `    for id, mod in pairs(ns.Modules) do`,
    `      local cfg = ns.db.modules[id]`,
    `      if cfg and cfg.enabled and mod.OnEnable then`,
    `        mod:OnEnable(cfg, ns.db.layout)`,
    `      end`,
    `    end`,
    `    print("|cffD9A441${escapeLuaString(state.suiteName)}|r v${escapeLuaString(state.version)} loaded. Type ${slash} for options.")`,
    `  end`,
    `end)`,
    '',
    `SLASH_${safeName.toUpperCase()}1 = "${slash}"`,
    `SlashCmdList["${safeName.toUpperCase()}"] = function(msg)`,
    `  if msg == "reset" then`,
    `    _G["${safeName}DB"] = CopyTable(ns.Defaults)`,
    `    ReloadUI()`,
    `  else`,
    `    print("|cffD9A441${escapeLuaString(state.suiteName)}|r: Use '${slash} reset' to restore default layout.")`,
    `  end`,
    `end`,
    '',
  ].join('\n');
}

function generateAurasModuleLua(state: SuiteState): string {
  const safeName = state.suiteName.replace(/[^A-Za-z0-9_-]/g, '') || 'Pluribus';
  const activeAuras = state.auras.filter((a) => a.enabled);
  const lines: string[] = [
    `-- ${state.suiteName} Native Aura & Cooldown Engine`,
    `local _, ns = ...`,
    `local Compat = ns.Compat`,
    `local Mod = {}`,
    `ns.Modules["auras"] = Mod`,
    '',
    `Mod.Rules = {`,
  ];

  for (const aura of activeAuras) {
    lines.push(
      `  { id = "${escapeLuaString(aura.id)}", name = "${escapeLuaString(aura.name)}", trigger = "${escapeLuaString(aura.triggerType)}", value = "${escapeLuaString(aura.spellOrThreshold)}", style = "${escapeLuaString(aura.visualStyle)}", sound = "${escapeLuaString(aura.sound)}", class = "${escapeLuaString(aura.wowClass)}" },`
    );
  }

  lines.push(
    `}`,
    '',
    `function Mod:OnEnable(cfg, layout)`,
    `  local anchor = layout["auras"] or { anchor = "CENTER", x = 0, y = -108, scale = 1.0 }`,
    `  local holder = Compat.CreateBackdropFrame and Compat.CreateBackdropFrame("${safeName}AuraHolder", UIParent) or CreateFrame("Frame", "${safeName}AuraHolder", UIParent)`,
    `  holder:SetSize(260, cfg.iconSize or 40)`,
    `  holder:SetPoint(anchor.anchor, UIParent, anchor.anchor, anchor.x, anchor.y)`,
    `  holder:SetScale(anchor.scale or 1.0)`,
    `  holder:RegisterEvent("UNIT_AURA")`,
    `  holder:RegisterEvent("SPELL_UPDATE_COOLDOWN")`,
    `  holder:RegisterEvent("UNIT_HEALTH")`,
    `  holder:SetScript("OnEvent", function()`,
    `    Mod:EvaluateRules(cfg)`,
    `  end)`,
    `  self.holder = holder`,
    `end`,
    '',
    `function Mod:EvaluateRules(cfg)`,
    `  for _, rule in ipairs(self.Rules) do`,
    `    if rule.trigger == "Buff Active" and Compat.GetUnitBuff then`,
    `      local spellId = tonumber(rule.value)`,
    `      if spellId then`,
    `        local spellName = Compat.GetSpellInfo and Compat.GetSpellInfo(spellId) or rule.name`,
    `        self.lastChecked = spellName`,
    `      end`,
    `    end`,
    `  end`,
    `end`,
    ''
  );
  return lines.join('\n');
}

function generateGenericModuleLua(state: SuiteState, moduleId: string): string {
  const safeName = state.suiteName.replace(/[^A-Za-z0-9_-]/g, '') || 'Pluribus';
  const mod = state.modules.find((m) => m.id === moduleId);
  if (!mod) return '';
  if (moduleId === 'auras') return generateAurasModuleLua(state);

  const lines: string[] = [
    `-- ${state.suiteName} Module: ${mod.name}`,
    `-- ${mod.summary}`,
    `local _, ns = ...`,
    `local Compat = ns.Compat`,
    `local Mod = {}`,
    `ns.Modules["${escapeLuaString(mod.id)}"] = Mod`,
    '',
    `function Mod:OnEnable(cfg, layout)`,
  ];

  if (mod.id === 'bags') {
    lines.push(
      `  local merchantFrame = CreateFrame("Frame")`,
      `  merchantFrame:RegisterEvent("MERCHANT_SHOW")`,
      `  merchantFrame:SetScript("OnEvent", function()`,
      `    if cfg.autoRepair and CanMerchantRepair and CanMerchantRepair() then`,
      `      local cost, canRepair = GetRepairAllCost()`,
      `      if canRepair and cost > 0 then RepairAllItems(IsInGuild()) end`,
      `    end`,
      `    if cfg.autoSellJunk and Compat.GetBagSlots then`,
      `      for bag = 0, 4 do`,
      `        for slot = 1, Compat.GetBagSlots(bag) do`,
      `          local link = Compat.GetBagItemLink(bag, slot)`,
      `          if link and select(3, GetItemInfo(link)) == 0 then`,
      `            Compat.UseBagItem(bag, slot)`,
      `          end`,
      `        end`,
      `      end`,
      `    end`,
      `  end)`
    );
  } else if (mod.hudFrameId) {
    lines.push(
      `  local pos = layout["${mod.hudFrameId}"] or { anchor = "CENTER", x = 0, y = 0, scale = 1.0, opacity = 1.0 }`,
      `  local frame = Compat.CreateBackdropFrame and Compat.CreateBackdropFrame("${safeName}_${mod.id}", UIParent) or CreateFrame("Frame", "${safeName}_${mod.id}", UIParent)`,
      `  frame:SetPoint(pos.anchor, UIParent, pos.anchor, pos.x, pos.y)`,
      `  frame:SetScale(pos.scale or 1.0)`,
      `  frame:SetAlpha(pos.opacity or 1.0)`,
      `  self.frame = frame`
    );
  } else {
    lines.push(
      `  self.config = cfg`,
      `  -- Registers ${mod.name} hooks via ${safeName}.Compat`
    );
  }

  lines.push(`end`, '');
  return lines.join('\n');
}

export function generateAddonBundle(
  state: SuiteState,
  binaryBlobs: Record<string, Uint8Array> = {}
): GeneratedFile[] {
  const metrics = computeSuiteMetrics(state);
  const safeName = state.suiteName.replace(/[^A-Za-z0-9_-]/g, '') || 'Pluribus';

  const makeTextFile = (
    path: string,
    language: GeneratedFile['language'],
    content: string,
    source: 'suite' | 'imported'
  ): GeneratedFile => ({
    path,
    language,
    content,
    bytes: new TextEncoder().encode(content).length,
    source,
  });

  const importedIncluded = (state.importedFiles || []).filter(
    (f) => f.includeInBuild
  );

  // CurseForge-Safe Repository Preservation Mode:
  // Preserves the exact original directory hierarchy, .pkgmeta, nav mesh binaries, and reworked .github/workflows!
  if (state.preserveRepoStructure && importedIncluded.length > 0) {
    const out: GeneratedFile[] = [];
    const seenPaths = new Set<string>();

    for (const imp of importedIncluded) {
      const cleanPath = imp.path.replace(/^\/+/, '');
      seenPaths.add(cleanPath.toLowerCase());
      if (imp.isBinary) {
        const blob = binaryBlobs[imp.path];
        out.push({
          path: cleanPath,
          language: 'binary',
          content: `[Binary asset preserved untouched — ${imp.byteSize} bytes]`,
          binaryData: blob,
          bytes: blob ? blob.length : imp.byteSize,
          source: 'imported',
        });
      } else {
        out.push(makeTextFile(cleanPath, imp.kind, imp.content, 'imported'));
      }
    }

    // Add Pluribus cross-expansion compatibility shim alongside without clobbering existing files
    const compatPath = seenPaths.has('core/compat.lua')
      ? 'Pluribus_Compat.lua'
      : 'Core/Compat.lua';
    if (!seenPaths.has(compatPath.toLowerCase())) {
      out.push(makeTextFile(compatPath, 'lua', generateCompatLua(state), 'suite'));
    }

    return out;
  }

  // Standalone Pluribus Suite Build
  const files: GeneratedFile[] = [
    makeTextFile(`${safeName}.toc`, 'toc', generateToc(state, metrics), 'suite'),
    makeTextFile('Core/Compat.lua', 'lua', generateCompatLua(state), 'suite'),
    makeTextFile('Core/Config.lua', 'lua', generateConfigLua(state), 'suite'),
    makeTextFile('Core/Init.lua', 'lua', generateInitLua(state), 'suite'),
  ];

  for (const mod of state.modules) {
    if (!mod.enabled) continue;
    files.push(
      makeTextFile(mod.fileName, 'lua', generateGenericModuleLua(state, mod.id), 'suite')
    );
  }

  for (const imp of importedIncluded) {
    const cleanRel = imp.path.replace(/^\/+/, '');
    if (imp.isBinary) {
      const blob = binaryBlobs[imp.path];
      files.push({
        path: `Custom/${cleanRel}`,
        language: 'binary',
        content: `[Binary asset — ${imp.byteSize} bytes]`,
        binaryData: blob,
        bytes: blob ? blob.length : imp.byteSize,
        source: 'imported',
      });
    } else {
      files.push(makeTextFile(`Custom/${cleanRel}`, imp.kind, imp.content, 'imported'));
    }
  }

  return files;
}
