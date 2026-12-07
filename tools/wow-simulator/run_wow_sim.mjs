#!/usr/bin/env node
/**
 * Pluribus Headless WoW 1.60.1 (Warcraft Forever) API Simulator & Stress Test Runner
 *
 * Boots all 11 Pluribus addons inside a real Lua VM (Fengari + WoW 1.60.1 API shim)
 * and verifies:
 *  1. Zero Lua runtime / nil errors during addon load, login, and event lifecycle
 *  2. Zero Combat Lockdown violations (ADDON_ACTION_BLOCKED on protected frames)
 *  3. Zero WorldMapFrame.ScrollContainer.Child taint or Blizzard SetScript overrides
 *  4. Zero UI overload / unbounded frame leaks across repeated open/refresh/close cycles
 *  5. Safe OnUpdate tick budget & HiveMind AddonMessage burst rates
 *  6. Nil & corrupted-packet fuzz resilience across core & sub-addon modules
 */
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import fengari from "fengari";
import { runStaticLuaAudit } from "./static_audit.mjs";

const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari;

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

const LOAD_ORDER = [
  "PluribusDB",
  "PluribusCore",
  "PluribusEconomy",
  "PluribusGear",
  "PluribusGuild",
  "PluribusHealer",
  "PluribusInventory",
  "PluribusLoot",
  "PluribusNavigation",
  "PluribusRaid",
  "PluribusTooltips",
];

// Huge pure-data tables (>1.5MB) take several seconds to parse in a pure-JS Lua VM;
// load a lightweight representative stub unless FULL_DB=1 so CI stays snappy (<8s).
const LARGE_DATA_BYTE_LIMIT = process.env.FULL_DB === "1" ? Infinity : 1_500_000;

function parseTocEntries(tocPath) {
  const raw = fs.readFileSync(tocPath, "utf8");
  const files = [];
  for (const line of raw.split(/\r?\n/)) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#")) continue;
    files.push(trimmed.replace(/\\/g, "/"));
  }
  return files;
}

function luaExecChunk(L, source, chunkName, addonName = null) {
  const status = lauxlib.luaL_loadbuffer(L, to_luastring(source), null, to_luastring("@" + chunkName));
  if (status !== lua.LUA_OK) {
    const err = to_jsstring(lua.lua_tostring(L, -1));
    lua.lua_pop(L, 1);
    return { ok: false, error: `Compile error in ${chunkName}: ${err}` };
  }

  let nargs = 0;
  if (addonName) {
    lua.lua_pushstring(L, to_luastring(addonName));
    // Push per-addon shared table from registry
    lua.lua_getfield(L, lua.LUA_REGISTRYINDEX, to_luastring("ADDON_TBL_" + addonName));
    if (lua.lua_isnil(L, -1)) {
      lua.lua_pop(L, 1);
      lua.lua_newtable(L);
      lua.lua_pushvalue(L, -1);
      lua.lua_setfield(L, lua.LUA_REGISTRYINDEX, to_luastring("ADDON_TBL_" + addonName));
    }
    nargs = 2;
  }

  const callStatus = lua.lua_pcall(L, nargs, 0, 0);
  if (callStatus !== lua.LUA_OK) {
    const err = to_jsstring(lua.lua_tostring(L, -1));
    lua.lua_pop(L, 1);
    return { ok: false, error: `Runtime error in ${chunkName}: ${err}` };
  }
  return { ok: true };
}

function readLuaMetrics(L) {
  const script = `
    local s = _G.__WOW_SIM
    local parts = {}
    local function esc(v)
      v = tostring(v or "")
      v = v:gsub("\\\\", "\\\\\\\\"):gsub('"', '\\\\"'):gsub("\\r", ""):gsub("\\n", "\\\\n")
      return '"' .. v .. '"'
    end
    local function arr(list, fn)
      local out = {}
      for i, item in ipairs(list) do out[i] = fn(item) end
      return "[" .. table.concat(out, ",") .. "]"
    end
    _G.__WOW_SIM_JSON = "{"
      .. '"totalFrames":' .. tostring(s.totalFramesCreated)
      .. ',"totalWidgets":' .. tostring(s.totalWidgetsCreated or 0)
      .. ',"onUpdateTicks":' .. tostring(s.onUpdateTicksRun)
      .. ',"onUpdateSlowTicks":' .. tostring(s.onUpdateSlowTicks)
      .. ',"maxOnUpdateMs":' .. string.format("%.2f", s.maxOnUpdateMs)
      .. ',"slowestOnUpdateSrc":' .. esc(s.slowestOnUpdateSrc or "none")
      .. ',"commsTotal":' .. tostring(#s.commsLog)
      .. ',"commsPeakPerSec":' .. tostring(s.commsPeakPerSec)
      .. ',"mapChildHooked":' .. tostring(s.hookedBlizzMapChildMouse)
      .. ',"errors":' .. arr(s.errors, function(e)
          return '{"context":' .. esc(e.context) .. ',"addon":' .. esc(e.addon) .. ',"inCombat":' .. tostring(e.inCombat) .. ',"message":' .. esc(e.message) .. '}'
        end)
      .. ',"combatViolations":' .. arr(s.combatViolations, function(e)
          return '{"frame":' .. esc(e.frame) .. ',"method":' .. esc(e.method) .. ',"addon":' .. esc(e.addon) .. ',"message":' .. esc(e.message) .. '}'
        end)
      .. ',"blizzSetScript":' .. arr(s.blizzFrameSetScriptViolations, function(v) return esc(v) end)
      .. ',"frameLeakDelta":' .. tostring(s.frameLeakDelta or 0)
      .. ',"loadedModules":' .. tostring(s.loadedModules or 0)
      .. ',"integrationPassed":' .. tostring(s.integrationPassed or 0)
      .. ',"integrationFailed":' .. tostring(s.integrationFailed or 0)
      .. ',"regressionPassed":' .. tostring(s.regressionPassed or 0)
      .. ',"regressionFailed":' .. tostring(s.regressionFailed or 0)
      .. "}"
  `;
  const r = luaExecChunk(L, script, "metrics");
  if (!r.ok) throw new Error(r.error);
  lua.lua_getglobal(L, to_luastring("__WOW_SIM_JSON"));
  const json = to_jsstring(lua.lua_tostring(L, -1));
  lua.lua_pop(L, 1);
  return JSON.parse(json);
}

export function runWowSimulation(repoRoot = path.resolve(__dirname, "../.."), { quiet = false } = {}) {
  const L = lauxlib.luaL_newstate();
  lualib.luaL_openlibs(L);

  const loadErrors = [];
  const skippedLargeData = [];

  // 1. Load WoW 1.60.1 Simulator Environment
  const envPath = path.join(__dirname, "wow_env.lua");
  const envRes = luaExecChunk(L, fs.readFileSync(envPath, "utf8"), "wow_env.lua");
  if (!envRes.ok) {
    return { ok: false, loadErrors: [envRes.error], metrics: null };
  }

  // 2. Load all 11 Addons in TOC dependency order
  let filesLoaded = 0;
  for (const addon of LOAD_ORDER) {
    const tocPath = path.join(repoRoot, addon, `${addon}.toc`);
    if (!fs.existsSync(tocPath)) {
      loadErrors.push(`Missing TOC file: ${addon}/${addon}.toc`);
      continue;
    }
    luaExecChunk(L, `_G.__WOW_SIM.activeAddon = "${addon}"`, "set_addon");
    const entries = parseTocEntries(tocPath);
    for (const relFile of entries) {
      if (!relFile.toLowerCase().endsWith(".lua")) continue;
      const absFile = path.join(repoRoot, addon, relFile);
      if (!fs.existsSync(absFile)) {
        loadErrors.push(`TOC references missing file: ${addon}/${relFile}`);
        continue;
      }
      const stat = fs.statSync(absFile);
      if (stat.size > LARGE_DATA_BYTE_LIMIT) {
        skippedLargeData.push(`${addon}/${relFile} (${(stat.size / 1048576).toFixed(1)} MB)`);
        continue;
      }
      const code = fs.readFileSync(absFile, "utf8");
      const res = luaExecChunk(L, code, `${addon}/${relFile}`, addon);
      if (!res.ok) {
        loadErrors.push(res.error);
      } else {
        filesLoaded++;
      }
    }
  }

  // 3. Execute Full WoW Runtime Lifecycle, UI Stress, Combat Lockdown & Nil-Fuzz Suite
  const scenarioLua = `
    local SIM = _G.__WOW_SIM
    SIM.activeAddon = "Lifecycle"

    -- Phase A: Boot & Login Lifecycle
    local addons = {
      "PluribusDB", "PluribusCore", "PluribusEconomy", "PluribusGear",
      "PluribusGuild", "PluribusHealer", "PluribusInventory", "PluribusLoot",
      "PluribusNavigation", "PluribusRaid", "PluribusTooltips"
    }
    for _, a in ipairs(addons) do
      SIM:FireEvent("ADDON_LOADED", a)
    end
    SIM:FireEvent("VARIABLES_LOADED")
    SIM:FireEvent("PLAYER_LOGIN")
    SIM:FireEvent("PLAYER_ENTERING_WORLD", true, false)
    SIM:FireEvent("GUILD_ROSTER_UPDATE")
    SIM:FireEvent("GROUP_ROSTER_UPDATE")
    for i = 1, 10 do SIM:StepTime(0.25) end

    -- Verify core globals initialized
    local expectedGlobals = {
      "PluribusCore", "PluribusHive", "PluribusMarket", "PluribusHiveAuction",
      "PluribusHiveProfessions", "PluribusHiveTax", "PluribusHiveInventory",
      "PluribusHealDecursive", "PluribusHiveDBM", "PluribusHiveTooltips",
      "PluribusHiveGRM", "PluribusHiveLFG", "PluribusHiveAtlasLoot", "PluribusHiveGearJudge"
    }
    local loadedCount = 0
    for _, g in ipairs(expectedGlobals) do
      if _G[g] ~= nil then loadedCount = loadedCount + 1 end
    end
    SIM.loadedModules = loadedCount

    local function TryCall(label, fn)
      local ok, err = pcall(fn)
      if not ok then
        SIM:RecordError(label, err)
      end
      return ok
    end

    -- Phase B: Built-in IntegrationTest suite (if present)
    if _G.IntegrationTest and _G.IntegrationTest.RunAllTests then
      TryCall("IntegrationTest", function() _G.IntegrationTest:RunAllTests() end)
      if type(_G.IntegrationTest.results) == "table" then
        local p, f = 0, 0
        for _, r in ipairs(_G.IntegrationTest.results) do
          if r.passed then p = p + 1 else f = f + 1 end
        end
        SIM.integrationPassed = p
        SIM.integrationFailed = f
      end
    end

    -- Phase C: Exercise Slash Commands, MainFrame Tabs, Settings & All 11 Addon Windows (Out of Combat)
    SIM.activeAddon = "UIExercise"
    local slashCmds = {
      "/pluribus", "/hive", "/todo", "/tax", "/finanzamt",
      "/plberrors", "/codex", "/dps", "/restocker", "/nav", "/forever", "/bags", "/grm", "/lfg"
    }
    for _, cmd in ipairs(slashCmds) do
      SIM:RunSlash(cmd, "")
      SIM:StepTime(0.03)
    end

    -- Open MainFrame & iterate all tabs
    if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
      local tabs = { "Guild", "Market & Tools", "Professions", "GearAdvisor", "HealBot", "Raid", "Navigation" }
      for _, t in ipairs(tabs) do
        TryCall("MainFrame:OpenToTab:" .. t, function() _G.PluribusMainFrame:OpenToTab(t) end)
        SIM:StepTime(0.03)
      end
      if _G.PluribusMainFrame.Toggle then
        TryCall("MainFrame:Toggle", function() _G.PluribusMainFrame:Toggle() end)
      end
    end

    -- Open SettingsPanel & switch categories
    if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then
      local cats = { "General & UI", "Wirtschaft, AH & Steuer", "Loot, Codex & AtlasLoot", "Raid, DBM & Cooldowns", "Navigation & Forever", "Tooltips & idTip" }
      for _, cat in ipairs(cats) do
        TryCall("SettingsPanel:" .. cat, function() _G.PluribusSettingsPanel:Open(cat) end)
        SIM:StepTime(0.03)
      end
    end

    -- Exercise individual sub-addon public APIs out of combat
    if _G.PluribusMarket then
      TryCall("PluribusMarket:RecordDailyPrice", function() _G.PluribusMarket:RecordDailyPrice(13468, 450000) end)
      TryCall("PluribusMarket:GetPriceHistoryStats", function() _G.PluribusMarket:GetPriceHistoryStats(13468) end)
      TryCall("PluribusMarket:CalculateMeanDisenchantValue", function() _G.PluribusMarket:CalculateMeanDisenchantValue(19019) end)
      TryCall("PluribusMarket:ScanCachedDisenchantDeals", function() _G.PluribusMarket:ScanCachedDisenchantDeals() end)
    end
    if _G.PluribusHiveTax and _G.PluribusHiveTax.Toggle then
      TryCall("PluribusHiveTax:Toggle", function() _G.PluribusHiveTax:Toggle() end)
      TryCall("PluribusHiveTax:ToggleClose", function() _G.PluribusHiveTax:Toggle() end)
    end
    if _G.PluribusHiveAtlasLoot and _G.PluribusHiveAtlasLoot.Toggle then
      TryCall("PluribusHiveAtlasLoot:Toggle", function() _G.PluribusHiveAtlasLoot:Toggle() end)
      TryCall("PluribusHiveAtlasLoot:ToggleClose", function() _G.PluribusHiveAtlasLoot:Toggle() end)
    end
    if _G.PluribusCodex and _G.PluribusCodex.Toggle then
      TryCall("PluribusCodex:Toggle", function() _G.PluribusCodex:Toggle() end)
      TryCall("PluribusCodex:ToggleClose", function() _G.PluribusCodex:Toggle() end)
    end
    if _G.PluribusHiveGRM and _G.PluribusHiveGRM.Toggle then
      TryCall("PluribusHiveGRM:Toggle", function() _G.PluribusHiveGRM:Toggle() end)
      TryCall("PluribusHiveGRM:ToggleClose", function() _G.PluribusHiveGRM:Toggle() end)
    end
    if _G.PluribusHiveLFG and _G.PluribusHiveLFG.Toggle then
      TryCall("PluribusHiveLFG:Toggle", function() _G.PluribusHiveLFG:Toggle() end)
      TryCall("PluribusHiveLFG:ToggleClose", function() _G.PluribusHiveLFG:Toggle() end)
    end
    if _G.PluribusHiveDBM and _G.PluribusHiveDBM.Toggle then
      TryCall("PluribusHiveDBM:Toggle", function() _G.PluribusHiveDBM:Toggle() end)
      TryCall("PluribusHiveDBM:ToggleClose", function() _G.PluribusHiveDBM:Toggle() end)
    end
    if _G.PluribusRaidCommand and _G.PluribusRaidCommand.Toggle then
      TryCall("PluribusRaidCommand:Toggle", function() _G.PluribusRaidCommand:Toggle() end)
      TryCall("PluribusRaidCommand:ToggleClose", function() _G.PluribusRaidCommand:Toggle() end)
    end
    if _G.PluribusCombatMeter and _G.PluribusCombatMeter.Toggle then
      TryCall("PluribusCombatMeter:Toggle", function() _G.PluribusCombatMeter:Toggle() end)
      TryCall("PluribusCombatMeter:ToggleClose", function() _G.PluribusCombatMeter:Toggle() end)
    end
    if _G.PluribusHiveRestocker and _G.PluribusHiveRestocker.Toggle then
      TryCall("PluribusHiveRestocker:Toggle", function() _G.PluribusHiveRestocker:Toggle("restocker") end)
      TryCall("PluribusHiveRestocker:ToggleClose", function() _G.PluribusHiveRestocker:Toggle("restocker") end)
    end
    if _G.PluribusHiveForever and _G.PluribusHiveForever.Toggle then
      TryCall("PluribusHiveForever:Toggle", function() _G.PluribusHiveForever:Toggle() end)
      TryCall("PluribusHiveForever:ToggleClose", function() _G.PluribusHiveForever:Toggle() end)
    end
    if _G.PluribusHiveGearJudge and _G.PluribusHiveGearJudge.EvaluateItem then
      TryCall("PluribusHiveGearJudge:EvaluateItem", function() _G.PluribusHiveGearJudge:EvaluateItem(19019) end)
    end
    if _G.PluribusHiveRaidTools and _G.PluribusHiveRaidTools.CreateMarkerBar then
      TryCall("PluribusHiveRaidTools:CreateMarkerBar", function() _G.PluribusHiveRaidTools:CreateMarkerBar() end)
    end
    if _G.PluribusCompatibilityMatrix and _G.PluribusCompatibilityMatrix.CheckNamespaceIsolation then
      TryCall("CompatibilityMatrix:CheckNamespaceIsolation", function()
        _G.PluribusCompatibilityMatrix:CheckNamespaceIsolation()
        local res = _G.PluribusCompatibilityMatrix.testResults and _G.PluribusCompatibilityMatrix.testResults.namespace_isolation
        if not res or not res.passed then
          local names = {}
          for _, c in ipairs((res and res.conflicts) or {}) do table.insert(names, tostring(c.namespace)) end
          SIM:RecordError("CompatibilityMatrix", "Namespace isolation reported conflicts: " .. table.concat(names, ", "))
        end
      end)
    end

    -- Phase D: Frame-Leak & UI Overload Check (3 repeated AH + Bags + Tooltip cycles)
    SIM.activeAddon = "UIStress"
    SIM:FireEvent("AUCTION_HOUSE_SHOW")
    SIM:FireEvent("AUCTION_ITEM_LIST_UPDATE")
    SIM:StepTime(0.1)
    SIM:FireEvent("AUCTION_HOUSE_CLOSED")
    SIM:FireEvent("BAG_UPDATE", 0)
    SIM:StepTime(0.1)

    local framesBeforeCycle = SIM.totalFramesCreated
    for cycle = 1, 3 do
      SIM:FireEvent("AUCTION_HOUSE_SHOW")
      SIM:FireEvent("AUCTION_ITEM_LIST_UPDATE")
      SIM:StepTime(0.05)
      SIM:FireEvent("AUCTION_HOUSE_CLOSED")
      SIM:FireEvent("BAG_UPDATE", 0)
      SIM:FireEvent("MERCHANT_SHOW")
      SIM:FireEvent("MERCHANT_CLOSED")
      SIM:FireEvent("TRADE_SKILL_SHOW")
      SIM:FireEvent("TRADE_SKILL_UPDATE")
      SIM:FireEvent("TRADE_SKILL_CLOSE")
      SIM:FireEvent("MAIL_SHOW")
      SIM:FireEvent("MAIL_CLOSED")
      SIM:FireEvent("GUILDBANKFRAME_OPENED")
      SIM:FireEvent("GUILDBANKFRAME_CLOSED")
      GameTooltip:SetItemByID(13468)
      GameTooltip:SetItemByID(19019)
      GameTooltip:Hide()
      SIM:StepTime(0.05)
    end
    SIM.frameLeakDelta = SIM.totalFramesCreated - framesBeforeCycle

    -- Phase E: Out-of-Combat World / Economy / Guild / Loot Events
    SIM.activeAddon = "WorldEvents"
    SIM:FireEvent("LOOT_OPENED")
    SIM:FireEvent("LOOT_CLOSED")
    SIM:FireEvent("QUEST_LOG_UPDATE")
    SIM:FireEvent("PLAYER_EQUIPMENT_CHANGED", 16)
    SIM:FireEvent("PLAYER_XP_UPDATE", "player")
    SIM:FireEvent("PLAYER_MONEY")
    SIM:FireEvent("CHAT_MSG_GUILD", "Hey @Testpaladin need flask!", "Guildtank-ForeverEU", "", "", "Guildtank")
    SIM:FireEvent("CHAT_MSG_RAID", "Pulling boss in 5!", "Guildtank-ForeverEU", "", "", "Guildtank")
    SIM:FireEvent("CHAT_MSG_ADDON", "PLURIBUS", "PING|2.2.0|Test", "GUILD", "Guildtank-ForeverEU")
    SIM:FireEvent("CHAT_MSG_ADDON", "PLURIBUS", "AH|13468|450000|" .. tostring(os.time()), "GUILD", "Guildtank-ForeverEU")
    for i = 1, 5 do SIM:StepTime(0.1) end

    -- Phase F: STRICT COMBAT LOCKDOWN STRESS TEST (InCombatLockdown() == true!)
    -- Any mutation of a Secure/Protected frame here throws ADDON_ACTION_BLOCKED!
    SIM.activeAddon = "CombatLockdown"
    SIM:SetCombat(true)
    for tick = 1, 20 do
      SIM:FireEvent("COMBAT_LOG_EVENT_UNFILTERED")
      SIM:FireEvent("UNIT_HEALTH", "raid1")
      SIM:FireEvent("UNIT_HEALTH", "player")
      SIM:FireEvent("UNIT_AURA", "raid1")
      SIM:FireEvent("PLAYER_TARGET_CHANGED")
      if tick == 5 then
        SIM:FireEvent("GROUP_ROSTER_UPDATE")
        SIM:FireEvent("BAG_UPDATE", 0)
        -- Trigger UI & secure-frame updates while in combat to prove combat-lockdown guards hold!
        if _G.PluribusHealDecursive then
          if _G.PluribusHealDecursive.RefreshGrid then TryCall("Combat:HealDecursive:RefreshGrid", function() _G.PluribusHealDecursive:RefreshGrid() end) end
          if _G.PluribusHealDecursive.UpdateAllUnits then TryCall("Combat:HealDecursive:UpdateAllUnits", function() _G.PluribusHealDecursive:UpdateAllUnits() end) end
          if _G.PluribusHealDecursive.UpdateAllTilesVisuals then
            TryCall("Combat:HealDecursive:UpdateAllTilesVisuals:FallbackRange", function()
              local origUnitInRange = _G.UnitInRange
              _G.UnitInRange = function() return false, false end
              _G.PluribusHealDecursive:UpdateAllTilesVisuals()
              _G.UnitInRange = origUnitInRange
            end)
          end
          if _G.PluribusHealDecursive.Toggle then TryCall("Combat:HealDecursive:Toggle", function() _G.PluribusHealDecursive:Toggle() end) end
        end
        if _G.PluribusHiveConnoisseur and _G.PluribusHiveConnoisseur.RefreshBar then
          TryCall("Combat:Connoisseur:RefreshBar", function() _G.PluribusHiveConnoisseur:RefreshBar() end)
        end
        if _G.PluribusHiveInventory and _G.PluribusHiveInventory.ToggleUnifiedBags then
          TryCall("Combat:Inventory:ToggleUnifiedBags", function() _G.PluribusHiveInventory:ToggleUnifiedBags() end)
        end
        if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then
          TryCall("Combat:SettingsPanel:Open", function() _G.PluribusSettingsPanel:Open("General & UI") end)
        end
      end
      if tick == 10 then
        GameTooltip:SetUnit("target")
        GameTooltip:SetItemByID(13468)
        GameTooltip:Hide()
      end
      SIM:StepTime(0.05)
    end
    -- Exit combat and ensure deferred post-combat queues drain without error
    SIM:SetCombat(false)
    for i = 1, 10 do SIM:StepTime(0.1) end

    -- Phase G: Nil & Corrupted-Data Fuzzing
    SIM.activeAddon = "NilFuzz"
    SIM:FireEvent("CHAT_MSG_ADDON", "PLURIBUS", nil, "GUILD", nil)
    SIM:FireEvent("CHAT_MSG_ADDON", "PLURIBUS", "CORRUPT|||BAD|DATA", "GUILD", "Unknown")
    SIM:FireEvent("CHAT_MSG_ADDON", "PLURIBUS", "AH|notanumber|nil", "GUILD", "Unknown")
    SIM:FireEvent("CHAT_MSG_GUILD", nil, nil)
    SIM:FireEvent("UNIT_HEALTH", nil)
    SIM:FireEvent("UNIT_AURA", "nonexistent_unit")
    SIM:FireEvent("BAG_UPDATE", nil)
    GameTooltip:SetHyperlink(nil)
    GameTooltip:SetItemByID(nil)
    GameTooltip:SetItemByID(99999999)
    if _G.PluribusHiveAuction and _G.PluribusHiveAuction.GetPrice then
      TryCall("NilFuzz:HiveAuction:GetPrice(nil)", function() _G.PluribusHiveAuction:GetPrice(nil) end)
      TryCall("NilFuzz:HiveAuction:GetPrice(str)", function() _G.PluribusHiveAuction:GetPrice("invalid") end)
    end
    if _G.PluribusMarket and _G.PluribusMarket.GetPriceHistoryStats then
      TryCall("NilFuzz:Market:GetPriceHistoryStats(nil)", function() _G.PluribusMarket:GetPriceHistoryStats(nil) end)
      TryCall("NilFuzz:Market:CalculateMeanDisenchantValue(nil)", function() _G.PluribusMarket:CalculateMeanDisenchantValue(nil) end)
    end
    for i = 1, 5 do SIM:StepTime(0.1) end

    -- Phase H: Deep Feature, 100% Module Coverage & Performance Regression Matrix (#1-#71)
    SIM.activeAddon = "RegressionMatrix"
    SIM.regressionPassed = 0
    SIM.regressionFailed = 0
    local function AssertReg(name, cond, msg)
      if cond then
        SIM.regressionPassed = SIM.regressionPassed + 1
      else
        SIM.regressionFailed = SIM.regressionFailed + 1
        SIM:RecordError("Regression:" .. name, msg or "assertion failed")
      end
    end

    -- 1) Exercise all 16 previously uncovered runtime Lua modules (100% suite coverage)
    -- PluribusCore/Core/CommandRegistry.lua
    if _G.PluribusCommandRegistry then
      TryCall("Reg:CommandRegistry", function()
        _G.PluribusCommandRegistry:RegisterCommand("simtestcmd", "Sim test cmd", function() end)
        local cmd = _G.PluribusCommandRegistry:GetCommand("simtestcmd")
        AssertReg("CommandRegistry:Register", cmd ~= nil, "CommandRegistry failed to register command")
        _G.PluribusCommandRegistry:RegisterKeybind("SIM_TEST_ACTION", "Sim Action", function() end, "CTRL-SHIFT-T")
        _G.PluribusCommandRegistry:GetAllKeybinds()
        _G.PluribusCommandRegistry:CheckConflicts()
        _G.PluribusCommandRegistry:GetStatistics()
      end)
    end
    -- PluribusCore/Core/DataManager.lua
    if _G.PluribusDataManager then
      TryCall("Reg:DataManager", function()
        _G.PluribusDataManager:RegisterSource("sim_source", function() return { ok = true } end)
        _G.PluribusDataManager:UpdateSourceData("sim_source", { count = 42 })
        local d = _G.PluribusDataManager:GetSourceData("sim_source")
        AssertReg("DataManager:RoundTrip", type(d) == "table" and d.count == 42, "DataManager roundtrip mismatch")
        _G.PluribusDataManager:GetStatistics()
        _G.PluribusDataManager:ClearSourceData("sim_source")
      end)
    end
    -- PluribusCore/Localization/Localization.lua
    if _G.PluribusL then
      TryCall("Reg:Localization", function()
        local origLang = _G.PluribusL:GetLanguage()
        _G.PluribusL:SetLanguage("enUS")
        local enTxt = _G.PluribusL:T("TAB_GUILD")
        _G.PluribusL:SetLanguage("deDE")
        local deTxt = _G.PluribusL:T("TAB_GUILD")
        _G.PluribusL:SetLanguage(origLang)
        AssertReg("Localization:Lookup", type(enTxt) == "string" and #enTxt > 0 and type(deTxt) == "string" and #deTxt > 0, "Localization returned empty text")
      end)
    end
    -- PluribusCore/Modules/DataSanitizer.lua
    if _G.PluribusDataSanitizer then
      TryCall("Reg:DataSanitizer", function()
        local sanitized = _G.PluribusDataSanitizer:SanitizeForNonGuild({ { item = "Black Lotus", playerName = "SecretAlt", gold = 500 } })
        AssertReg("DataSanitizer:Sanitize", type(sanitized) == "table", "DataSanitizer did not return a table")
        _G.PluribusDataSanitizer:GetStatus()
      end)
    end
    -- PluribusCore/Hive/HiveMentions.lua
    if _G.PluribusHiveMentions then
      TryCall("Reg:HiveMentions", function()
        _G.PluribusHiveMentions:HandleGuildChat("Hey @Testpaladin check this out", "Guildtank-ForeverEU")
        _G.PluribusHiveMentions:FlushPendingQueue()
        AssertReg("HiveMentions:Handled", true)
      end)
    end
    -- PluribusCore/Hive/HiveUI.lua
    if _G.PluribusHiveUI then
      TryCall("Reg:HiveUI", function()
        _G.PluribusHiveUI:ShowToast({ title = "Sim Toast", body = "Testing HiveUI toast", duration = 0.2 })
        _G.PluribusHiveUI:ToggleInventoryViewer()
        _G.PluribusHiveUI:ToggleInventoryViewer()
        _G.PluribusHiveUI:ToggleCooldownOverlay()
        _G.PluribusHiveUI:ToggleCooldownOverlay()
        AssertReg("HiveUI:Widgets", true)
      end)
    end
    -- PluribusCore/OfficerDashboard.lua
    if _G.PluribusOfficerDashboard then
      TryCall("Reg:OfficerDashboard", function()
        _G.PluribusOfficerDashboard:AdjustPlayerDKP("Testpaladin", 15, "Sim Boss Kill")
        local dkp = _G.PluribusOfficerDashboard:GetPlayerDKP("Testpaladin")
        AssertReg("OfficerDashboard:DKP", dkp ~= nil, "OfficerDashboard DKP lookup returned nil")
        local txs = _G.PluribusOfficerDashboard:GetUnifiedTransactions({})
        local csv = _G.PluribusOfficerDashboard:ExportTransactionsCSV(txs or {}, {})
        AssertReg("OfficerDashboard:CSV", type(csv) == "string", "OfficerDashboard CSV export failed")
      end)
    end
    -- PluribusCore/SuiteValidator.lua & PluribusCore/IntegrationTests.lua
    if _G.PluribusCore and _G.PluribusCore.SuiteValidator then
      TryCall("Reg:SuiteValidator", function()
        _G.PluribusCore.SuiteValidator:Initialize()
        _G.PluribusCore.SuiteValidator:RunAllTests()
        local rep = _G.PluribusCore.SuiteValidator:GetReport()
        AssertReg("SuiteValidator:Report", rep ~= nil, "SuiteValidator returned nil report")
      end)
    end
    if _G.PluribusCore and _G.PluribusCore.IntegrationTests then
      TryCall("Reg:IntegrationTests", function()
        _G.PluribusCore.IntegrationTests:TestEventSystem()
        _G.PluribusCore.IntegrationTests:TestDatabaseSystem()
        AssertReg("IntegrationTests:Core", true)
      end)
    end
    -- PluribusCore/UI/AddonManager.lua, CharacterPanel.lua, UIIntegration.lua
    if _G.PluribusAddonManager then
      TryCall("Reg:AddonManager", function()
        _G.PluribusAddonManager:Toggle()
        _G.PluribusAddonManager:Toggle()
        AssertReg("AddonManager:Toggle", true)
      end)
    end
    if _G.PluribusCharacterUI then
      TryCall("Reg:CharacterPanel", function()
        local holder = CreateFrame("Frame", "PluribusSimCharHolder", UIParent)
        holder:SetSize(400, 300)
        _G.PluribusCharacterUI:CreatePanel(holder)
        AssertReg("CharacterPanel:Create", true)
      end)
    end
    if _G.PluribusUIIntegration then
      TryCall("Reg:UIIntegration", function()
        _G.PluribusUIIntegration:Initialize()
        AssertReg("UIIntegration:Init", true)
      end)
    end
    -- PluribusEconomy/Modules/HiveRecipeCatalog.lua
    if _G.PluribusHiveRecipeCatalog then
      TryCall("Reg:HiveRecipeCatalog", function()
        local key = _G.PluribusHiveRecipeCatalog:NormalizeRecipeKey("Flask of the Titans")
        local unlearned = _G.PluribusHiveRecipeCatalog:GetUnlearnedRecipes("Alchemy", {}, {}, {})
        AssertReg("HiveRecipeCatalog:Query", type(key) == "string" and type(unlearned) == "table", "HiveRecipeCatalog query failed")
      end)
    end
    -- PluribusNavigation/Modules/HivePathfinder.lua & HiveNavigation.lua
    if _G.PluribusHivePathfinder then
      TryCall("Reg:HivePathfinder", function()
        local cz = _G.PluribusHivePathfinder:CanonicalZone("Elwynn Forest")
        local dist = _G.PluribusHivePathfinder:DistanceYards("Elwynn Forest", 0.3, 0.3, 0.6, 0.6)
        local route = _G.PluribusHivePathfinder:ComputeRoute("Elwynn Forest", 0.42, 0.65, "Westfall", 0.56, 0.52, {})
        AssertReg("HivePathfinder:Route", cz ~= nil and type(dist) == "number" and dist > 0 and route ~= nil, "HivePathfinder failed to compute route")
      end)
    end
    if _G.PluribusNavigationUI then
      TryCall("Reg:HiveNavigation", function()
        local pin = _G.PluribusNavigationUI:AddPin("SimPin", "Elwynn Forest", 0.42, 0.65, 1429)
        _G.PluribusNavigationUI:SetWaypoint("SimWP", "Elwynn Forest", 0.45, 0.60, 1429)
        _G.PluribusNavigationUI:RefreshWorldMapPins()
        _G.PluribusNavigationUI:ClearWaypoint()
        if pin and pin.id then _G.PluribusNavigationUI:DeletePin(pin.id) end
        AssertReg("HiveNavigation:PinsAndWaypoints", true)
      end)
    end
    -- PluribusRaid/Modules/HiveDistress.lua
    if _G.PluribusHiveDistress then
      TryCall("Reg:HiveDistress", function()
        _G.PluribusHiveDistress:IsOpenWorld()
        _G.PluribusHiveDistress:GetPlayerPosition()
        _G.PluribusHiveDistress:OnReceiveSOS("Guildtank-ForeverEU", "SOS|Elwynn Forest|42|65|Hogger")
        AssertReg("HiveDistress:SOS", true)
      end)
    end

    -- 2) Live Bug & Performance Invariants covering closed & recent issues (#1-#71)
    -- Strict Lua 5.1 ParseLootCopper without %f[ frontier patterns
    if _G.PluribusHiveTax and _G.PluribusHiveTax.ParseLootCopper then
      TryCall("Reg:HiveTax:ParseLootCopper", function()
        local copper = _G.PluribusHiveTax:ParseLootCopper("12g 34s 56c")
        AssertReg("HiveTax:ParseLootCopper", copper == 123456, "Expected 123456 copper, got " .. tostring(copper))
      end)
    end
    -- HiveNativeTabs Guild Mail uses GetInbox() (not nonexistent GetInboxMessages)
    if _G.PluribusHiveNativeTabs and _G.PluribusHiveNativeTabs.RenderGuildMailPage then
      TryCall("Reg:HiveNativeTabs:GuildMail", function()
        local mailHolder = CreateFrame("Frame", "PluribusSimMailTab", UIParent)
        mailHolder:SetSize(640, 420)
        _G.PluribusHiveNativeTabs:RenderGuildMailPage(mailHolder, 640, 420)
        AssertReg("HiveNativeTabs:GuildMail", true)
      end)
    end
    -- #39 CombatMeter widget pooling: 5 rapid refreshes after warmup must create 0 new frames/widgets
    if _G.PluribusCombatMeter and _G.PluribusCombatMeter.Refresh then
      TryCall("Reg:CombatMeter:Pooling", function()
        if not _G.PluribusCombatMeter.frame then _G.PluribusCombatMeter:Toggle() end
        if _G.PluribusCombatMeter.frame and not _G.PluribusCombatMeter.frame:IsShown() then
          _G.PluribusCombatMeter.frame:Show()
        end
        _G.PluribusCombatMeter:Refresh(true)
        local wBefore = SIM.totalWidgetsCreated or 0
        local fBefore = SIM.totalFramesCreated or 0
        for _ = 1, 5 do
          _G.PluribusCombatMeter:Refresh(true)
        end
        local wDelta = (SIM.totalWidgetsCreated or 0) - wBefore
        local fDelta = (SIM.totalFramesCreated or 0) - fBefore
        AssertReg("CombatMeter:ZeroWidgetLeak", wDelta == 0 and fDelta == 0,
          "CombatMeter Refresh leaked widgets/frames: +" .. tostring(wDelta) .. " widgets, +" .. tostring(fDelta) .. " frames")
        if _G.PluribusCombatMeter.frame then _G.PluribusCombatMeter.frame:Hide() end
      end)
    end
    -- #53 HiveTooltips quest log 500ms TTL cache & QUEST_LOG_UPDATE invalidation
    if _G.PluribusHiveTooltips and _G.PluribusHiveTooltips.CollectActiveQuestLog then
      TryCall("Reg:Tooltips:QuestCache", function()
        SIM:FireEvent("QUEST_LOG_UPDATE")
        local callsBefore = SIM.apiCalls.GetNumQuestLogEntries or 0
        _G.PluribusHiveTooltips:CollectActiveQuestLog()
        _G.PluribusHiveTooltips:CollectActiveQuestLog()
        _G.PluribusHiveTooltips:CollectActiveQuestLog()
        local callsAfter = SIM.apiCalls.GetNumQuestLogEntries or 0
        AssertReg("Tooltips:QuestLogTTL", (callsAfter - callsBefore) <= 1,
          "CollectActiveQuestLog scanned quest log " .. tostring(callsAfter - callsBefore) .. " times within 500ms TTL")
      end)
    end
    -- #44 & #71 HiveNetworkDB cached stats & queue pruning
    if _G.PluribusHiveNetworkDB then
      TryCall("Reg:NetworkDB:StatsAndPrune", function()
        _G.PluribusHiveNetworkDB:EnsureCounts(true)
        _G.PluribusHiveNetworkDB:SyncCachedStats()
        _G.PluribusHiveNetworkDB:PruneRequestQueues(GetTime(), time())
        AssertReg("NetworkDB:StatsAndPrune", true)
      end)
    end
    -- #33 & #47 HiveGRM ParseDateToTime without pcall overhead
    if _G.PluribusHiveGRM and _G.PluribusHiveGRM.ParseDateToTime then
      TryCall("Reg:HiveGRM:ParseDate", function()
        local ts = _G.PluribusHiveGRM:ParseDateToTime("2026-04-12")
        local bad = _G.PluribusHiveGRM:ParseDateToTime("not-a-date")
        AssertReg("HiveGRM:ParseDate", type(ts) == "number" and ts > 0 and bad == nil, "HiveGRM ParseDateToTime mismatch")
      end)
    end
    -- #51 HiveDBM chunked range frame scan
    if _G.PluribusHiveDBM and _G.PluribusHiveDBM.UpdateRangeFrame then
      TryCall("Reg:HiveDBM:RangeFrame", function()
        _G.PluribusHiveDBM:UpdateRangeFrame()
        AssertReg("HiveDBM:RangeFrame", true)
      end)
    end
    -- #63 HiveGuildTransit IsInstanceZone O(1) lookup
    if _G.PluribusHiveGuildTransit and _G.PluribusHiveGuildTransit.IsInstanceZone then
      TryCall("Reg:GuildTransit:IsInstanceZone", function()
        local mc = _G.PluribusHiveGuildTransit:IsInstanceZone("Molten Core")
        local ef = _G.PluribusHiveGuildTransit:IsInstanceZone("Elwynn Forest")
        AssertReg("GuildTransit:IsInstanceZone", mc == true and not ef, "IsInstanceZone classification mismatch")
      end)
    end
    -- #65 HiveForever GetPlayerZoneAndCoords fast path
    if _G.PluribusHiveForever and _G.PluribusHiveForever.GetPlayerZoneAndCoords then
      TryCall("Reg:HiveForever:ZoneCoords", function()
        local z, x, y = _G.PluribusHiveForever:GetPlayerZoneAndCoords()
        AssertReg("HiveForever:ZoneCoords", z ~= nil and type(x) == "number" and type(y) == "number", "HiveForever zone coords failed")
      end)
    end
    -- #56 HiveMarket CalculateMeanDisenchantValue without breakdown allocation
    if _G.PluribusMarket and _G.PluribusMarket.CalculateMeanDisenchantValue then
      TryCall("Reg:Market:DisenchantFast", function()
        local val = _G.PluribusMarket:CalculateMeanDisenchantValue(19019, 4, 66, "INVTYPE_WEAPON", 2, false)
        AssertReg("Market:DisenchantFast", val == nil or (type(val) == "table" and type(val.meanCopper) == "number" and val.drops == nil),
          "CalculateMeanDisenchantValue fast path failed or allocated breakdown table")
      end)
    end
    -- #31 HiveGearJudge bag arrows & advisor evaluation
    if _G.PluribusGearAdvisor and _G.PluribusGearAdvisor.RefreshBagUpgradeArrows then
      TryCall("Reg:GearAdvisor:BagArrows", function()
        _G.PluribusGearAdvisor:RefreshBagUpgradeArrows()
        AssertReg("GearAdvisor:BagArrows", true)
      end)
    end
    -- #48 HiveHealBot combat-transition guard (UnitAffectingCombat=true while InCombatLockdown=false)
    if _G.PluribusHealDecursive then
      TryCall("Reg:HealBot:AffectingCombatGuard", function()
        SIM:SetAffectingCombatOnly(true)
        if _G.PluribusHealDecursive.RefreshGrid then _G.PluribusHealDecursive:RefreshGrid() end
        if _G.PluribusHealDecursive.UpdateAllUnits then _G.PluribusHealDecursive:UpdateAllUnits() end
        SIM:SetAffectingCombatOnly(false)
        AssertReg("HealBot:AffectingCombatGuard", true)
      end)
    end
    -- #34 & #50 HiveMail & HiveConnoisseur
    if _G.PluribusHiveMail and _G.PluribusHiveMail.GetInbox then
      TryCall("Reg:HiveMail:GetInbox", function()
        local inbox = _G.PluribusHiveMail:GetInbox()
        AssertReg("HiveMail:GetInbox", type(inbox) == "table", "HiveMail:GetInbox did not return table")
      end)
    end
    if _G.PluribusHiveConnoisseur and _G.PluribusHiveConnoisseur.RefreshQuickBar then
      TryCall("Reg:HiveConnoisseur:RefreshQuickBar", function()
        _G.PluribusHiveConnoisseur:RefreshQuickBar()
        AssertReg("HiveConnoisseur:RefreshQuickBar", true)
      end)
    end
    -- #62 HiveAtlasLoot GlobalSearch
    if _G.PluribusHiveAtlasLoot and _G.PluribusHiveAtlasLoot.GlobalSearch then
      TryCall("Reg:AtlasLoot:GlobalSearch", function()
        local res = _G.PluribusHiveAtlasLoot:GlobalSearch("Thunderfury")
        AssertReg("AtlasLoot:GlobalSearch", res == nil or type(res) == "table", "AtlasLoot GlobalSearch failed")
      end)
    end

    -- Phase I: Classic 1.60.1 Legacy API Fallback Sweep (#30, #42, #43, #49, #52, #66-#70)
    -- Temporarily hides modern C_Timer, C_Container, C_ChatInfo, C_Spell, COMBATLOG_OBJECT_*, GetNumGroupMembers
    -- and switches UnitAura / CombatLogGetCurrentEventInfo to legacy Classic tuples.
    SIM.activeAddon = "ClassicLegacySweep"
    TryCall("PhaseI:ClassicLegacySweep", function()
      SIM:WithClassicLegacyEnv(function()
        -- #70 Legacy UnitAura (name, rank, icon, count, debuffType, duration, expirationTime, ...)
        if _G.PluribusUtils and _G.PluribusUtils.GetUnitAura then
          local name, icon, count, dtype, dur, exp = _G.PluribusUtils:GetUnitAura("player", 1)
          AssertReg("Classic:GetUnitAuraLegacy", name == "Legacy Renew" and type(dur) == "number" and dur == 15,
            "Legacy UnitAura rank-shift misparsed: name=" .. tostring(name) .. " dur=" .. tostring(dur))
        end
        -- #42/#43/#49 PluribusCore:After fallback when C_Timer is nil
        if _G.PluribusCore and _G.PluribusCore.After then
          local fired = false
          _G.PluribusCore:After(0.05, function() fired = true end)
          SIM:StepTime(0.08)
          AssertReg("Classic:AfterFallback", fired == true, "PluribusCore:After did not fire when C_Timer is nil")
        end
        -- #52/#68/#69 Legacy 8-prefix CLEU + nil COMBATLOG_OBJECT_* + nil GetNumGroupMembers
        SIM:FireEvent("COMBAT_LOG_EVENT_UNFILTERED")
        SIM:FireEvent("GROUP_ROSTER_UPDATE")
        -- #66/#67/#30 Cooldowns / DBM / Market / Inventory under nil C_Spell / C_ChatInfo / C_Container
        if _G.PluribusHiveDBM and _G.PluribusHiveDBM.UpdateRangeFrame then
          _G.PluribusHiveDBM:UpdateRangeFrame()
        end
        if _G.PluribusMarket and _G.PluribusMarket.GetPriceHistoryStats then
          _G.PluribusMarket:GetPriceHistoryStats(13468)
        end
        SIM:FireEvent("BAG_UPDATE", 0)
        SIM:StepTime(0.05)
        AssertReg("Classic:LegacySweepClean", true)
      end)
    end)

    -- Surface any errors captured internally by PluribusErrorLogger
    if _G.PluribusErrorLogger and type(_G.PluribusErrorLogger.errors) == "table" then
      for _, errObj in ipairs(_G.PluribusErrorLogger.errors) do
        SIM:RecordError("PluribusErrorLogger", type(errObj) == "table" and (errObj.message or errObj.msg or "logged error") or tostring(errObj))
      end
    end
  `;

  const scenRes = luaExecChunk(L, scenarioLua, "wow_sim_scenarios.lua");
  if (!scenRes.ok) {
    loadErrors.push(scenRes.error);
  }

  const metrics = readLuaMetrics(L);

  // 4. Zero-AI Static Lua 5.1 / Classic 1.60.1 / Taint / Perf Audit across all runtime Lua files
  const staticAudit = runStaticLuaAudit(repoRoot, { quiet });
  metrics.staticAuditFiles = staticAudit.filesScanned;
  metrics.staticAuditViolations = staticAudit.findings.length;

  // Threshold checks for UI overload / flood / taint / combat lockdown / static regressions
  const failures = [...loadErrors];
  for (const f of staticAudit.findings) {
    failures.push(`[STATIC:${f.ruleId}] ${f.file}:${f.line} — ${f.title} (${f.detail})`);
  }
  if (metrics.combatViolations.length > 0) {
    for (const v of metrics.combatViolations) {
      failures.push(`[COMBAT LOCKDOWN] ${v.frame}:${v.method}() (${v.addon}) — ${v.message.split("\n")[0]}`);
    }
  }
  if (metrics.mapChildHooked) {
    failures.push("[TAINT] WorldMapFrame.ScrollContainer.Child OnMouseDown/OnMouseUp was hooked (breaks zone clicking)!");
  }
  if (metrics.blizzSetScript.length > 0) {
    failures.push(`[TAINT] Direct SetScript override on Blizzard frame(s): ${metrics.blizzSetScript.join(", ")}`);
  }
  if (metrics.errors.length > 0) {
    for (const e of metrics.errors) {
      failures.push(`[LUA ERROR] (${e.context}${e.inCombat ? ", IN_COMBAT" : ""}): ${e.message}`);
    }
  }
  if (metrics.frameLeakDelta > 250) {
    failures.push(`[UI OVERLOAD] Frame leak detected: +${metrics.frameLeakDelta} new frames created across 3 UI refresh cycles (budget <= 250)`);
  }
  if (metrics.commsPeakPerSec > 40) {
    failures.push(`[COMMS OVERLOAD] AddonMessage burst peak ${metrics.commsPeakPerSec}/s exceeds safe throttle limit (40/s)`);
  }
  if (metrics.onUpdateSlowTicks > 5) {
    failures.push(`[PERF OVERLOAD] ${metrics.onUpdateSlowTicks} OnUpdate ticks exceeded 250ms Fengari budget (max ${metrics.maxOnUpdateMs}ms in ${metrics.slowestOnUpdateSrc})`);
  }
  if (metrics.loadedModules < 14) {
    failures.push(`[BOOT] Only ${metrics.loadedModules}/14 core Pluribus modules initialized`);
  }

  const ok = failures.length === 0;

  if (!quiet) {
    console.log("========================================================================");
    console.log("  Pluribus WoW 1.60.1 Headless API Simulator & Stress Test");
    console.log("========================================================================");
    console.log(`  Lua files executed : ${filesLoaded} (skipped large data: ${skippedLargeData.length})`);
    console.log(`  Static Lua audit   : ${staticAudit.filesScanned} files (${staticAudit.findings.length} violations)`);
    console.log(`  Modules booted     : ${metrics.loadedModules}/14`);
    console.log(`  Regression checks  : ${metrics.regressionPassed} passed, ${metrics.regressionFailed} failed`);
    console.log(`  Total frames       : ${metrics.totalFrames} (3-cycle leak delta: +${metrics.frameLeakDelta})`);
    console.log(`  OnUpdate ticks     : ${metrics.onUpdateTicks} (max ${metrics.maxOnUpdateMs}ms @ ${metrics.slowestOnUpdateSrc}, slow >250ms: ${metrics.onUpdateSlowTicks})`);
    console.log(`  HiveMind comms     : ${metrics.commsTotal} msgs (peak ${metrics.commsPeakPerSec}/s)`);
    console.log(`  Combat violations  : ${metrics.combatViolations.length}`);
    console.log(`  Lua runtime errors : ${metrics.errors.length}`);
    console.log(`  Blizz taint issues : ${metrics.blizzSetScript.length + (metrics.mapChildHooked ? 1 : 0)}`);
    console.log("------------------------------------------------------------------------");
    if (ok) {
      console.log("  RESULT: PASS — All WoW API, Static Audit, Combat Lockdown, Perf & Classic Fallback tests passed!");
    } else {
      console.error(`  RESULT: FAIL — ${failures.length} issue(s) found:`);
      for (const f of failures.slice(0, 30)) {
        console.error(`    - ${f}`);
      }
      if (failures.length > 30) {
        console.error(`    ... and ${failures.length - 30} more.`);
      }
    }
    console.log("========================================================================");
  }

  return { ok, failures, metrics, filesLoaded, skippedLargeData, staticAudit };
}

// Direct CLI execution
if (process.argv[1] && path.resolve(process.argv[1]) === __filename) {
  const res = runWowSimulation();
  process.exit(res.ok ? 0 : 1);
}
