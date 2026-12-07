import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import fengari from "fengari";
import { runWowSimulation } from "./run_wow_sim.mjs";
import { runCurseForgeComplianceAudit } from "../curseforge-compliance/check_curseforge_compliance.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, "../..");
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari;

function runInWowEnv(luaCode) {
  const L = lauxlib.luaL_newstate();
  lualib.luaL_openlibs(L);
  const envSrc = fs.readFileSync(path.join(REPO_ROOT, "tools/wow-simulator/wow_env.lua"), "utf8");
  assert.equal(lauxlib.luaL_loadbuffer(L, to_luastring(envSrc), null, to_luastring("@wow_env.lua")), lua.LUA_OK);
  assert.equal(lua.lua_pcall(L, 0, 0, 0), lua.LUA_OK);

  const st = lauxlib.luaL_loadbuffer(L, to_luastring(luaCode), null, to_luastring("@test_case.lua"));
  assert.equal(st, lua.LUA_OK);
  const callSt = lua.lua_pcall(L, 0, 0, 0);
  if (callSt !== lua.LUA_OK) {
    const err = to_jsstring(lua.lua_tostring(L, -1));
    lua.lua_pop(L, 1);
    return { ok: false, error: err };
  }
  lua.lua_getglobal(L, to_luastring("__TEST_OUT"));
  const out = lua.lua_isnil(L, -1) ? null : to_jsstring(lua.lua_tostring(L, -1));
  lua.lua_pop(L, 1);
  return { ok: true, out };
}

test("WoW simulator catches Combat Lockdown ADDON_ACTION_BLOCKED on SecureActionButtonTemplate", () => {
  const res = runInWowEnv(`
    local SIM = _G.__WOW_SIM
    local btn = CreateFrame("Button", "TestSecureHealBtn", UIParent, "SecureActionButtonTemplate")
    SIM:SetCombat(true)
    local ok, err = pcall(function() btn:SetAttribute("spell", "Flash of Light") end)
    local ok2, err2 = pcall(function() btn:Show() end)
    __TEST_OUT = tostring(ok) .. "|" .. tostring(ok2) .. "|" .. tostring(#SIM.combatViolations)
  `);
  assert.equal(res.ok, true);
  assert.equal(res.out, "false|false|2");
});

test("WoW simulator catches forbidden WorldMapFrame.ScrollContainer.Child mouse hooks", () => {
  const res = runInWowEnv(`
    local SIM = _G.__WOW_SIM
    WorldMapFrame.ScrollContainer.Child:HookScript("OnMouseDown", function() end)
    __TEST_OUT = tostring(SIM.hookedBlizzMapChildMouse) .. "|" .. tostring(#SIM.errors)
  `);
  assert.equal(res.ok, true);
  assert.equal(res.out, "true|1");
});

test("Full Pluribus Suite passes WoW 1.60.1 API Simulator, Combat Lockdown & Nil-Fuzz test", () => {
  const res = runWowSimulation(REPO_ROOT, { quiet: true });
  assert.equal(res.ok, true, `WoW simulator failures:\n${res.failures.join("\n")}`);
  assert.equal(res.metrics.loadedModules, 14);
  assert.equal(res.metrics.combatViolations.length, 0);
  assert.equal(res.metrics.errors.length, 0);
  assert.equal(res.metrics.mapChildHooked, false);
});

test("Full Pluribus Suite passes CurseForge Policy & Moderation Compliance Audit", () => {
  const res = runCurseForgeComplianceAudit(REPO_ROOT, { quiet: true });
  assert.equal(res.ok, true, `CurseForge compliance failures:\n${res.errors.join("\n")}`);
  assert.equal(res.errors.length, 0);
});

test("CurseForge Compliance Audit detects third-party branding, missing license, binaries & duplicate Project IDs", () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "cf-audit-"));
  try {
    // Minimal broken fixture: missing LICENSE, Auctionator in TOC Notes, .exe in addon, duplicate IDs
    fs.mkdirSync(path.join(tmp, "PluribusCore/Core"), { recursive: true });
    fs.writeFileSync(path.join(tmp, "PluribusCore/Core/Constants.lua"), 'PLURIBUS_SUITE_VERSION = "2.2.0"\n');
    fs.writeFileSync(
      path.join(tmp, "PluribusCore/PluribusCore.toc"),
      [
        "## Interface: 16001",
        "## Title: Pluribus Core",
        "## Notes: Auctionator-style module",
        "## Author: Test",
        "## Version: 2.2.0",
        "## X-License: GPLv3",
        "## X-Category: Utility",
        "Core\\Constants.lua",
      ].join("\n")
    );
    fs.writeFileSync(path.join(tmp, "PluribusCore/bad.exe"), "MZ");
    fs.writeFileSync(
      path.join(tmp, "curseforge-projects.json"),
      JSON.stringify({ PluribusCore: "12345", PluribusDB: "12345" })
    );

    const res = runCurseForgeComplianceAudit(tmp, { quiet: true });
    assert.equal(res.ok, false);
    const joined = res.errors.join("\n");
    assert.match(joined, /\[LICENSE\]/);
    assert.match(joined, /\[BRANDING\]/);
    assert.match(joined, /\[PACKAGING\].*bad\.exe/);
    assert.match(joined, /\[ROUTING\].*Duplicate CurseForge Project ID 12345/);
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});

function runWithAddonFiles(addonFiles, luaCode) {
  const L = lauxlib.luaL_newstate();
  lualib.luaL_openlibs(L);
  const envSrc = fs.readFileSync(path.join(REPO_ROOT, "tools/wow-simulator/wow_env.lua"), "utf8");
  assert.equal(lauxlib.luaL_loadbuffer(L, to_luastring(envSrc), null, to_luastring("@wow_env.lua")), lua.LUA_OK);
  assert.equal(lua.lua_pcall(L, 0, 0, 0), lua.LUA_OK);

  for (const relPath of addonFiles) {
    const src = fs.readFileSync(path.join(REPO_ROOT, relPath), "utf8");
    assert.equal(lauxlib.luaL_loadbuffer(L, to_luastring(src), null, to_luastring("@" + relPath)), lua.LUA_OK);
    assert.equal(lua.lua_pcall(L, 0, 0, 0), lua.LUA_OK);
  }

  assert.equal(lauxlib.luaL_loadbuffer(L, to_luastring(luaCode), null, to_luastring("@regression_case.lua")), lua.LUA_OK);
  const callSt = lua.lua_pcall(L, 0, 0, 0);
  if (callSt !== lua.LUA_OK) {
    const err = to_jsstring(lua.lua_tostring(L, -1));
    lua.lua_pop(L, 1);
    return { ok: false, error: err };
  }
  lua.lua_getglobal(L, to_luastring("__TEST_OUT"));
  const out = lua.lua_isnil(L, -1) ? null : to_jsstring(lua.lua_tostring(L, -1));
  lua.lua_pop(L, 1);
  return { ok: true, out };
}

test("Issue #3: WoW simulator catches forbidden SetRaidTarget and in-combat CheckInteractDistance even inside pcall", () => {
  const res = runInWowEnv(`
    local SIM = _G.__WOW_SIM
    pcall(SetRaidTarget, "target", 8)
    SIM:SetCombat(true)
    pcall(CheckInteractDistance, "raid1", 4)
    SIM:SetCombat(false)
    local oocOk = CheckInteractDistance("raid1", 4)
    __TEST_OUT = tostring(#SIM.combatViolations) .. "|" .. tostring(SIM.combatViolations[1].method) .. "|" .. tostring(SIM.combatViolations[2].method) .. "|" .. tostring(oocOk)
  `);
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "2|SetRaidTarget|CheckInteractDistance|true");
});

test("Issue #3: HiveRaidTools target marker and clear buttons use untainted SecureActionButtonTemplate /tm macros", () => {
  const res = runWithAddonFiles(
    ["PluribusCore/UI/UIFramework.lua", "PluribusRaid/Modules/HiveRaidTools.lua"],
    `
      local SIM = _G.__WOW_SIM
      local bar = _G.PluribusHiveRaidTools:CreateMarkerBar()
      assert(bar ~= nil, "marker bar should be created")
      local b8 = _G.PluribusTargetMarkerBtn8
      local b1 = _G.PluribusTargetMarkerBtn1
      local clr = _G.PluribusTargetMarkerClearBtn
      assert(b8 ~= nil and b1 ~= nil and clr ~= nil, "target marker buttons should exist")
      assert(b8:IsProtected() == true and clr:IsProtected() == true, "buttons must use SecureActionButtonTemplate")
      assert(b8:GetScript("OnClick") == nil and clr:GetScript("OnClick") == nil, "no unsecure OnClick handler allowed")
      __TEST_OUT = table.concat({
        tostring(b8:GetAttribute("type1")),
        tostring(b8:GetAttribute("macrotext1")),
        tostring(b8:GetAttribute("shift-type1")),
        tostring(b8:GetAttribute("shift-macrotext1")),
        tostring(b1:GetAttribute("macrotext1")),
        tostring(clr:GetAttribute("type1")),
        tostring(clr:GetAttribute("macrotext1")),
        tostring(clr:GetAttribute("shift-macrotext1")),
        tostring(#SIM.combatViolations),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(
    res.out,
    "macro|/tm 8|macro|/tm [@mouseover,exists] 8|/tm 1|macro|/tm 0|/tm [@mouseover,exists] 0|0"
  );
});

test("Issue #3: HiveHealBot IsUnitInHealRange uses primary heal spell fallback in combat and skips CheckInteractDistance", () => {
  const res = runWithAddonFiles(
    ["PluribusHealer/Modules/HiveHealBot.lua"],
    `
      local SIM = _G.__WOW_SIM
      local H = _G.PluribusHealDecursive
      H.config.bindings = { ["Left-Click"] = "Flash of Light" }

      -- Force UnitInRange to return unchecked so fallback paths are exercised
      _G.UnitInRange = function() return false, false end

      local spellCheckResult = false
      local lastCheckedSpell = nil
      _G.C_Spell.IsSpellInRange = function(spell, unit)
        lastCheckedSpell = spell
        return spellCheckResult
      end

      SIM:SetCombat(true)
      local rOut = H:IsUnitInHealRange("raid1")
      spellCheckResult = true
      local rIn = H:IsUnitInHealRange("raid1")
      -- When spell range returns nil in combat, must assume in-range without calling CheckInteractDistance
      spellCheckResult = nil
      local rNilInCombat = H:IsUnitInHealRange("raid1")

      -- Out of combat, CheckInteractDistance fallback is still allowed
      SIM:SetCombat(false)
      local oocChecked = false
      local origInteract = _G.CheckInteractDistance
      _G.CheckInteractDistance = function(u, d)
        oocChecked = true
        return false
      end
      local rOoc = H:IsUnitInHealRange("raid1")
      _G.CheckInteractDistance = origInteract

      __TEST_OUT = table.concat({
        tostring(lastCheckedSpell),
        tostring(rOut),
        tostring(rIn),
        tostring(rNilInCombat),
        tostring(oocChecked),
        tostring(rOoc),
        tostring(#SIM.combatViolations),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "Flash of Light|false|true|true|true|false|0");
});

test("Issue #4: CharacterManager fallback account tags stay unique even with nil math.randomseed and same-second launches", () => {
  const res = runWithAddonFiles(
    ["PluribusCore/Core/CharacterManager.lua"],
    `
      _G.BNGetInfo = nil
      _G.PluribusCoreDB = {}
      local origSeed = math.randomseed
      local origRand = math.random
      local origTime = _G.time
      local origGUID = _G.UnitGUID
      local origName = _G.UnitName

      -- Simulate WoW sandbox (no math.randomseed), constant RNG, and simultaneous same-second login
      math.randomseed = nil
      math.random = function() return 424242 end
      _G.fastrandom = nil
      _G.time = function() return 1770000000 end

      _G.UnitGUID = function() return "Player-1234-00000001" end
      _G.UnitName = function() return "Alpha" end
      _G.PluribusCharacterManager.accountTag = nil
      _G.PluribusCoreDB.blizzardAccountTag = nil
      local tagA = _G.PluribusCharacterManager:GetBlizzardAccountTag()
      local persistedA = _G.PluribusCoreDB.blizzardAccountTag

      -- Second multibox account launching in the exact same second with different character
      _G.UnitGUID = function() return "Player-1234-00000002" end
      _G.UnitName = function() return "Beta" end
      _G.PluribusCharacterManager.accountTag = nil
      _G.PluribusCoreDB.blizzardAccountTag = nil
      local tagB = _G.PluribusCharacterManager:GetBlizzardAccountTag()

      -- Third generation even with identical character info still differs via sequence/clock entropy
      _G.PluribusCharacterManager.accountTag = nil
      _G.PluribusCoreDB.blizzardAccountTag = nil
      local tagC = _G.PluribusCharacterManager:GetBlizzardAccountTag()

      math.randomseed = origSeed
      math.random = origRand
      _G.time = origTime
      _G.UnitGUID = origGUID
      _G.UnitName = origName

      local validPrefix = (tagA:match("^ACCT_") ~= nil) and (tagB:match("^ACCT_") ~= nil) and (tagC:match("^ACCT_") ~= nil)
      __TEST_OUT = table.concat({
        tostring(validPrefix),
        tostring(tagA == persistedA),
        tostring(tagA ~= tagB),
        tostring(tagB ~= tagC),
        tostring(tagA ~= tagC),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|true|true");
});

test("Issue #5: CompatibilityMatrix tracks all 11 addons, avoids false positives on suite globals/frames, and catches rogue globals", () => {
  const res = runWithAddonFiles(
    ["PluribusCore/CompatibilityMatrix.lua"],
    `
      local CM = _G.PluribusCompatibilityMatrix
      -- Simulate representative loaded suite globals + a named WoW UI frame
      _G.PluribusCore = {}
      _G.PluribusNavigationUI = {}
      _G.PluribusHiveRaidTools = {}
      _G.PluribusCoreDB = {}
      CreateFrame("Frame", "PluribusNamedTestFrame", UIParent)

      CM:CheckNamespaceIsolation()
      local cleanPassed = CM.testResults.namespace_isolation.passed
      local cleanConflicts = #CM.testResults.namespace_isolation.conflicts

      -- Register custom extension namespace dynamically
      _G.PluribusCustomExt = {}
      CM:RegisterNamespace("PluribusCustomExt")
      CM:CheckNamespaceIsolation()
      local extPassed = CM.testResults.namespace_isolation.passed

      -- Inject genuinely unknown rogue Pluribus* global table
      _G.PluribusRogueLeak = { bad = true }
      CM:CheckNamespaceIsolation()
      local roguePassed = CM.testResults.namespace_isolation.passed
      local rogueCount = #CM.testResults.namespace_isolation.conflicts
      local rogueName = rogueCount > 0 and CM.testResults.namespace_isolation.conflicts[1].namespace or ""
      _G.PluribusRogueLeak = nil

      __TEST_OUT = table.concat({
        tostring(#CM.addons),
        tostring(cleanPassed),
        tostring(cleanConflicts),
        tostring(extPassed),
        tostring(roguePassed),
        tostring(rogueCount),
        tostring(rogueName),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "11|true|0|true|false|1|PluribusRogueLeak");
});

test("Auto-Audit #1: CharacterManager safely handles nil globals, nil class, and nil realm/name keys", () => {
  const res = runWithAddonFiles(
    ["PluribusCore/Core/CharacterManager.lua"],
    `
      local CM = _G.PluribusCharacterManager
      _G.PluribusStorageManager = nil
      _G.PluribusDataManager = nil
      _G.PluribusMessaging = nil
      local origRealm = _G.GetRealmName
      _G.GetRealmName = function() return nil end

      local fallbackKey = CM:GetCharacterKey(nil, nil)
      CM.characters = {
        ["TestChar-Forever"] = { name = "TestChar", realm = "Forever", level = 60, class = nil, isMain = false },
        ["AltChar-Forever"] = { name = "AltChar", realm = "Forever", level = 20, class = "MAGE", isMain = true },
      }
      CM:SaveCharacters()
      local marked = CM:MarkAsMain("TestChar")
      local linked = CM:LinkCharacterToMain("AltChar", "TestChar")
      local stats = CM:GetCharacterStats()
      _G.GetRealmName = origRealm

      __TEST_OUT = table.concat({
        fallbackKey,
        tostring(marked ~= nil and marked.isMain),
        tostring(linked ~= nil and linked.linkedTo == "TestChar"),
        tostring(stats.totalCharacters),
        tostring(stats.classesCounted.UNKNOWN),
        tostring(stats.classesCounted.MAGE),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "-Forever|true|true|2|1|1");
});

test("Auto-Audit #2 & #3: Storage guards pre-Initialize calls and ResetAll mutates SavedVariables table in-place", () => {
  const res = runWithAddonFiles(
    ["PluribusCore/Core/Constants.lua", "PluribusCore/Core/Utilities.lua", "PluribusCore/Core/Storage.lua"],
    `
      local SM = _G.PluribusStorageManager
      -- Issue #3: Pre-Initialize getters/setters must never throw on nil self.db
      SM.db = nil
      local preGlobal = SM:GetGlobal("missing", "fallback")
      local preFeat = SM:GetFeatureSetting("Nav", "scale", 1.5)
      local preEnabled = SM:IsFeatureEnabled("Nav")
      local preProfile = SM:GetProfile("theme", "fallback")
      local preStats = SM:GetStatistics()
      SM:SetKeybind("OPEN_MENU", "F9")
      local preBind = SM:GetKeybind("OPEN_MENU")

      -- Issue #2: ResetAll must preserve the original SavedVariables table reference
      local savedVarsRef = {}
      SM:Initialize(savedVarsRef)
      SM:SetGlobal("customFlag", true)
      SM:SetFeatureSetting("Nav", "scale", 2.0)
      SM:SetCharacter("notes", "hello")
      local beforeResetStats = SM:GetStatistics()

      SM:ResetAll()
      local sameTableRef = (SM:GetDB() == savedVarsRef)
      local wipedCustom = (savedVarsRef.global.customFlag == nil)
      SM:SetGlobal("afterReset", "persisted")
      local persistsInSavedVars = (savedVarsRef.global.afterReset == "persisted")

      __TEST_OUT = table.concat({
        tostring(preGlobal),
        tostring(preFeat),
        tostring(preEnabled),
        tostring(preProfile),
        tostring(preStats.featureCount),
        tostring(preBind),
        tostring(beforeResetStats.featureCount),
        tostring(beforeResetStats.characterCount),
        tostring(sameTableRef),
        tostring(wipedCustom),
        tostring(persistsInSavedVars),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "fallback|1.5|false|default|0|F9|1|1|true|true|true");
});

test("Auto-Audit #4: EventRouter snapshots listeners during HandleEvent so re-entrant RegisterEvent never skips or duplicates", () => {
  const res = runWithAddonFiles(
    ["PluribusCore/Core/Constants.lua", "PluribusCore/Core/Utilities.lua", "PluribusCore/Core/EventRouter.lua"],
    `
      local ER = _G.PluribusEventRouter
      local order = {}

      -- High-priority listener registers an even higher-priority listener mid-dispatch
      ER:RegisterEvent("TEST_REENTRANT_EVT", function()
        table.insert(order, "A")
        ER:RegisterEvent("TEST_REENTRANT_EVT", function()
          table.insert(order, "NEW_HIGH")
        end, 100)
      end, 50)

      ER:RegisterEvent("TEST_REENTRANT_EVT", function()
        table.insert(order, "B")
      end, 10)

      ER:HandleEvent("TEST_REENTRANT_EVT")
      local firstPass = table.concat(order, ",")

      -- Second dispatch should now include NEW_HIGH first in priority order
      order = {}
      ER:HandleEvent("TEST_REENTRANT_EVT")
      local secondPass = table.concat(order, ",")

      __TEST_OUT = firstPass .. "|" .. secondPass
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "A,B|NEW_HIGH,A,B");
});

test("GitHub Bug/Feature button: UIFramework attaches header feedbackBtn and OpenIssueReporter builds valid copyable URLs", () => {
  const res = runWithAddonFiles(
    ["PluribusCore/Core/Constants.lua", "PluribusCore/Core/Utilities.lua", "PluribusCore/UI/UIFramework.lua"],
    `
      local UI = _G.PluribusUIFramework
      local win = UI:CreateFrame("PluribusTestFeedbackWin", UIParent, 700, 480, "Pluribus Test Module", "Subtitle")
      assert(win.feedbackBtn ~= nil, "Expected automatic header feedbackBtn on standard Pluribus window")
      assert(win.headerRightAnchor == win.feedbackBtn, "Expected headerRightAnchor to point to feedbackBtn")

      local urlIssues = UI:BuildGitHubIssueURL("Pluribus Navigation", "issues")
      local urlBug = UI:BuildGitHubIssueURL("|cff00ccffPluribus Raid|r", "bug")
      local urlFeat = UI:BuildGitHubIssueURL("Pluribus Economy", "feature")

      -- Clicking feedbackBtn opens dialog cleanly without errors
      local clickFn = win.feedbackBtn:GetScript("OnClick")
      assert(type(clickFn) == "function", "feedbackBtn must have OnClick script")
      clickFn(win.feedbackBtn)

      local dlg = _G.PluribusGitHubIssueDialog
      assert(dlg ~= nil and dlg:IsShown(), "PluribusGitHubIssueDialog should be shown")
      assert(dlg.feedbackBtn == nil, "Issue dialog itself should not recursively add a feedbackBtn")
      local initialBoxUrl = dlg.urlBox:GetText()

      dlg.ApplyMode("bug")
      local bugBoxUrl = dlg.urlBox:GetText()

      dlg.ApplyMode("feature")
      local featBoxUrl = dlg.urlBox:GetText()

      __TEST_OUT = table.concat({
        urlIssues,
        tostring(urlBug:find("labels=type%%3Abug", 1, false) ~= nil),
        tostring(urlBug:find("%%5BBug%%5D%%20Pluribus%%20Raid", 1, false) ~= nil),
        tostring(urlFeat:find("labels=type%%3Aenhancement", 1, false) ~= nil),
        tostring(initialBoxUrl == "https://github.com/pemabr/PluribusSuite/issues"),
        tostring(bugBoxUrl:find("labels=type%%3Abug", 1, false) ~= nil),
        tostring(featBoxUrl:find("labels=type%%3Aenhancement", 1, false) ~= nil),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(
    res.out,
    "https://github.com/pemabr/PluribusSuite/issues|true|true|true|true|true|true"
  );
});

test("HealBot defaults off-center (BOTTOMLEFT) and enforces always / group / off visibility modes", () => {
  const res = runWithAddonFiles(
    ["PluribusCore/UI/UIFramework.lua", "PluribusHealer/Modules/HiveHealBot.lua"],
    `
      local H = _G.PluribusHealDecursive
      local pt = H.config.point
      assert(pt[1] == "BOTTOMLEFT" and pt[2] == 24 and pt[3] == 210, "HealBot default must be BOTTOMLEFT (24, 210)")

      -- Simulate Solo state
      _G.IsInGroup = function() return false end
      _G.IsInRaid = function() return false end
      _G.GetNumGroupMembers = function() return 0 end
      _G.GetNumPartyMembers = function() return 0 end
      _G.GetNumRaidMembers = function() return 0 end

      -- Default mode "group": hidden when solo
      H:SetDisplayMode("group")
      H:RebuildLayout()
      local soloGroupShown = H.gridFrame:IsShown()

      -- Mode "always": shown when solo
      H:SetDisplayMode("always")
      H:RebuildLayout()
      local soloAlwaysShown = H.gridFrame:IsShown()

      -- Mode "off": hidden even in party
      _G.IsInGroup = function() return true end
      _G.GetNumGroupMembers = function() return 2 end
      _G.GetNumPartyMembers = function() return 1 end
      _G.UnitExists = function(u) return u == "player" or u == "party1" end
      H:SetDisplayMode("off")
      H:RebuildLayout()
      local partyOffShown = H.gridFrame:IsShown()

      -- Mode "group" in party: shown!
      H:SetDisplayMode("group")
      H:RebuildLayout()
      local partyGroupShown = H.gridFrame:IsShown()

      __TEST_OUT = table.concat({
        tostring(pt[1]),
        tostring(soloGroupShown),
        tostring(soloAlwaysShown),
        tostring(partyOffShown),
        tostring(partyGroupShown),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "BOTTOMLEFT|false|true|false|true");
});

test("First-startup Config Walkthrough & Tutorial wizard auto-opens once, walks all 5 steps, configures HealBot, and persists completion", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/UI/UIFramework.lua",
      "PluribusHealer/Modules/HiveHealBot.lua",
      "PluribusCore/UI/OnboardingWizard.lua",
    ],
    `
      local SIM = _G.__WOW_SIM
      _G.PluribusCoreDB = {}
      local W = _G.PluribusOnboardingWizard
      local H = _G.PluribusHealDecursive

      local freshAuto = W:ShouldAutoOpen()
      SIM:SetCombat(true)
      local combatAuto = W:ShouldAutoOpen()
      SIM:SetCombat(false)

      local opened = W:Open(1)
      assert(opened == true and W.frame:IsShown(), "Wizard should open cleanly out of combat")

      -- Apply Healer preset -> sets HealBot to always
      W:ApplyRolePreset("healer")
      local healerMode = H:GetDisplayMode()

      -- Walk through all 5 steps without errors
      for s = 1, 5 do
        W:GoToStep(s)
      end
      local finalStep = W.step

      -- Apply Solo preset -> sets HealBot to group
      W:ApplyRolePreset("solo")
      local soloMode = H:GetDisplayMode()

      -- Finish marks completed and prevents future auto-open
      W:Finish(false)
      local afterShown = W.frame:IsShown()
      local afterAuto = W:ShouldAutoOpen()
      local completedFlag = _G.PluribusCoreDB.onboardingCompleted == true

      __TEST_OUT = table.concat({
        tostring(freshAuto),
        tostring(combatAuto),
        tostring(healerMode),
        tostring(finalStep),
        tostring(soloMode),
        tostring(afterShown),
        tostring(afterAuto),
        tostring(completedFlag),
        tostring(#SIM.combatViolations),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|false|always|5|group|false|false|true|0");
});

test("Issue #8: CreateEditBox placeholder string, secret UnitHealth in HiveTerrainMesh, and HiveInventory sBox scoping all succeed cleanly", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusNavigation/Modules/HiveTerrainMesh.lua",
    ],
    `
      local UI = _G.PluribusUIFramework
      local parent = CreateFrame("Frame", nil, UIParent)

      -- 1. CreateEditBox with placeholder string (formerly crashed SetScript with bad argument #3)
      local eb = UI:CreateEditBox(parent, 240, 24, "Zauber, Target, Menu...")
      assert(eb ~= nil, "EditBox should be created")
      assert(eb.placeholder ~= nil, "Placeholder FontString should exist")
      local phBefore = eb.placeholder:IsShown()
      eb:SetText("Flash Heal")
      local fnChanged = eb:GetScript("OnTextChanged")
      if fnChanged then fnChanged(eb, true) end
      local phAfter = eb.placeholder:IsShown()

      -- 2. Secret number value in UnitHealth (formerly crashed HiveTerrainMesh:1713)
      local secretSentinel = setmetatable({}, {
        __div = function() error("attempt to perform arithmetic on local 'hp' (a secret number value)") end,
      })
      _G.issecretvalue = function(v) return v == secretSentinel end
      _G.UnitHealth = function() return secretSentinel end
      _G.UnitHealthMax = function() return 1000 end
      _G.UnitHealthPercent = nil
      local stateSecret = _G.PluribusHiveTerrainMesh:GetPlayerFallSurvivalState()

      -- Clean up secret mock
      _G.issecretvalue = nil
      _G.UnitHealth = function() return 750 end
      local stateNormal = _G.PluribusHiveTerrainMesh:GetPlayerFallSurvivalState()

      __TEST_OUT = table.concat({
        tostring(phBefore),
        tostring(phAfter),
        tostring(stateSecret.hpPct),
        tostring(math.floor(stateNormal.hpPct)),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|false|100|75");
});

test("Issues #6 & #7: Starting a Guide as a Route drives navigation, opens On-Screen Guide Tracker HUD, and auto-advances to next steps", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusCore/Hive/HiveCompute.lua",
    ],
    `
      local HC = _G.PluribusHiveCompute
      _G.PluribusCoreDB = {}
      HC:Initialize()

      local routed = {}
      _G.PluribusHiveForever = {
        PlanJourneyTo = function(_, zone, x, y, label)
          table.insert(routed, tostring(zone) .. ":" .. tostring(label))
        end,
        ClearJourney = function() end,
        UpdateTracker = function() end,
      }

      -- Load a 3-step WoW-Pro guide (use unaccepted QID 784 since wow_env pre-populates 783 in mock Quest Log)
      HC.customWoWProSteps = HC:ParseWoWProGuide(table.concat({
        "A Eine Bedrohung im Westen |QID|784| |M|48.9,41.6| |Z|Elwynn Forest| |LVL|1| |N|Bei Marschall McBride|",
        "C Koboldlager säubern |QID|7| |M|50.2,35.4| |Z|Elwynn Forest| |LVL|2| |N|10 Koboldungeziefer|",
        "T Bericht an Goldhain |QID|54| |M|42.1,65.9| |Z|Elwynn Forest| |LVL|4| |N|Bei Marschall Dughan|",
      }, "\\n"))

      local started = HC:StartGuideRoute()
      local sum1 = HC:GetActiveGuideSummary()
      local hudShown = (HC.guideTrackerFrame ~= nil) and HC.guideTrackerFrame:IsShown()
      local upcoming1 = sum1 and #sum1.upcomingSteps or 0

      -- Complete step 1 -> automatically advances and routes to step 2!
      HC:CompleteCurrentGuideStep()
      local sum2 = HC:GetActiveGuideSummary()

      -- Simulate WoW quest turn-in for step 2 (QID 7) -> auto-advances to step 3!
      _G.C_QuestLog.IsQuestFlaggedCompleted = function(qid) return qid == 7 end
      HC:CheckAutoAdvance()
      local sum3 = HC:GetActiveGuideSummary()

      __TEST_OUT = table.concat({
        tostring(started),
        tostring(hudShown),
        tostring(sum1.currentIdx),
        tostring(upcoming1),
        tostring(sum2.currentIdx),
        tostring(sum3.currentIdx),
        tostring(#routed),
        tostring(routed[1]),
        tostring(routed[3]),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(
    res.out,
    "true|true|1|2|2|3|3|Elwynn Forest:Eine Bedrohung im Westen|Elwynn Forest:Bericht an Goldhain"
  );
});

test("Issues #5 & #7: PluribusCodex fixes attunement keyring/equipped/chain detection and renders real WoW dungeon map tiles", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusLoot/Modules/HiveCodex.lua",
    ],
    `
      local C = _G.PluribusCodex

      -- 1. Keyring detection (Scarlet Key 7146 in bag -2) + Equipped Drakefire Amulet (16309)
      _G.GetItemCount = function() return 0 end
      _G.C_Item = { GetItemCount = function() return 0 end }
      _G.GetContainerNumSlots = function(bag) return bag == -2 and 4 or 0 end
      _G.GetContainerItemID = function(bag, slot) return (bag == -2 and slot == 2) and 7146 or nil end
      _G.GetInventoryItemID = function(unit, slot) return (slot == 2) and 16309 or nil end

      local hasScarletKey = C:HasItemAnywhere(7146)
      local hasDrakefire = C:HasItemAnywhere(16309)

      -- Onyxia Alliance should be 100% because Drakefire Amulet (16309) is equipped!
      local onyA = nil
      for _, ch in ipairs(C.ATTUNEMENTS) do
        if ch.id == "onyxia_a" then onyA = ch end
      end
      local onyDone, onyTot, onyPct = C:GetChainProgress(onyA)

      -- 2. Real Blizzard C_Map dungeon map tile resolution & rendering
      _G.C_Map = {
        GetMapArtLayers = function(mapID)
          if mapID == 291 then
            return { { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256 } }
          end
          return nil
        end,
        GetMapArtLayerTextures = function(mapID, layerIdx)
          if mapID == 291 then
            local t = {}
            for i = 1, 12 do t[i] = 100000 + i end
            return t
          end
          return nil
        end,
      }
      local dmInst = C:GetInstanceById("dm")
      local canvas = CreateFrame("Frame", nil, UIParent)
      canvas:SetSize(480, 268)
      C:RenderAtlasMapInto(canvas, dmInst, 480, 268)
      local srcCMap = canvas.renderedMapSource
      local tilesCMap = canvas.renderedTileCount

      -- 3. Classic WorldMap 4x3 tile fallback when C_Map art layers return nil
      local stratInst = C:GetInstanceById("strat")
      C:RenderAtlasMapInto(canvas, stratInst, 480, 268)
      local srcClassic = canvas.renderedMapSource
      local tilesClassic = canvas.renderedTileCount

      __TEST_OUT = table.concat({
        tostring(hasScarletKey),
        tostring(hasDrakefire),
        tostring(onyDone == onyTot),
        tostring(onyPct),
        tostring(srcCMap),
        tostring(tilesCMap),
        tostring(srcClassic),
        tostring(tilesClassic),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|100|C_Map|12|WorldMapTiles|12");
});

test("Issue #12: HiveMarket Classic AH PostSelectedAuction uses Classic PostAuction/StartAuction even if C_AuctionHouse global exists", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusEconomy/Modules/HiveMarket.lua",
    ],
    `
      local M = _G.PluribusMarket
      _G.C_AuctionHouse = {
        PostItem = function() error("Should NOT call retail C_AuctionHouse.PostItem when Classic AuctionFrame is active!") end,
      }
      local classicFrame = CreateFrame("Frame", "AuctionFrame", UIParent)
      classicFrame:Show()
      _G.AuctionHouseFrame = nil

      local tabSelected = nil
      _G.AuctionFrameTab_OnClick = function(tab) tabSelected = tab end
      _G.AuctionFrameTab3 = { _id = 3 }
      _G.PanelTemplates_GetSelectedTab = function() return 1 end
      local sellSlotOccupied = false
      _G.GetAuctionSellItemInfo = function()
        if sellSlotOccupied then return "Friedenblume", 134210, 5 end
        return nil
      end
      _G.ClickAuctionSellItemButton = function() sellSlotOccupied = not sellSlotOccupied end
      _G.ClearCursor = function() end
      _G.PickupContainerItem = function() end
      _G.GetContainerNumSlots = function(b) return b == 0 and 16 or 0 end
      _G.GetContainerItemID = function(b, s) return (b == 0 and s == 1) and 2447 or nil end
      _G.C_Container = {
        PickupContainerItem = function() end,
        GetContainerNumSlots = _G.GetContainerNumSlots,
        GetContainerItemID = _G.GetContainerItemID,
      }

      local posted = {}
      _G.StartAuction = function(minBid, buyout, duration, stackSize, numStacks)
        posted.minBid = minBid
        posted.buyout = buyout
        posted.duration = duration
        posted.stackSize = stackSize
        posted.numStacks = numStacks
      end

      M.selectedBagItem = { bag = 0, slot = 1, itemID = 2447, name = "Friedenblume", count = 5, maxStack = 20 }
      local ok = M:PostSelectedAuction(1200, 5, 1, 2)

      __TEST_OUT = table.concat({
        tostring(ok),
        tostring(tabSelected == _G.AuctionFrameTab3),
        tostring(posted.buyout),
        tostring(posted.stackSize),
        tostring(posted.numStacks),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|6000|5|1");
});

test("Issue #13: HostPager elevates overlay above deep CommunitiesFrame children and hides on native SetDisplayMode", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusCore/Hive/HiveNativeTabs.lua",
    ],
    `
      local UI = _G.PluribusUIFramework
      local host = CreateFrame("Frame", "CommunitiesFrame", UIParent)
      host:SetFrameLevel(10)
      host.SetDisplayMode = function() end
      local splitPane = CreateFrame("Frame", nil, host)
      splitPane:SetFrameLevel(45)
      local deepChild = CreateFrame("Frame", nil, splitPane)
      deepChild:SetFrameLevel(72)
      host.GetChildren = function() return splitPane end
      splitPane.GetChildren = function() return deepChild end

      local pager = UI:GetOrCreateHostPager(host, "Guild", { insetTop = 58 })
      local pDef = { id = "test", title = "Test Page", icon = "Interface\\\\Icons\\\\INV_Misc_Book_09", onRender = function() end }
      table.insert(pager.pages, pDef)
      pager.pageById["test"] = pDef
      pager:ShowPage("test")

      local overlayLevel = pager.overlay:GetFrameLevel()
      local shownBefore = pager.overlay:IsShown()

      -- Switching native CommunitiesFrame tab automatically closes the Pluribus overlay
      host:SetDisplayMode(1)
      local shownAfter = pager.overlay:IsShown()

      -- Verify HiveNativeTabs attaches cleanly with PluribusHiveGRM:GetGuildDB
      _G.PluribusHiveGRM = {
        GetGuildDB = function()
          return {
            members = { ["Thrall"] = { name = "Thrall", class = "SHAMAN", level = 60, note = "" } },
            events = { { time = 1000, type = "JOIN", msg = "Thrall joined" } },
            bans = {},
          }
        end,
      }
      local NT = _G.PluribusHiveNativeTabs
      local okAttach = true
      if NT and NT.AttachGuildTabs then
        okAttach = pcall(function() NT:AttachGuildTabs() end)
      end

      __TEST_OUT = table.concat({
        tostring(overlayLevel > 72),
        tostring(shownBefore),
        tostring(shownAfter),
        tostring(okAttach),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|false|true");
});

test("Issues #14 & #16: O(1) HiveDataDump bucket cache, O(1) HiveInventory item index, and zero full GC pauses", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/PerformanceOptimizer.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusCore/Hive/HiveNetworkDB.lua",
      "PluribusCore/Hive/HiveDataDump.lua",
      "PluribusInventory/Modules/HiveInventory.lua",
    ],
    `
      -- 1. HiveDataDump O(1) count cache + nil safety (Issue #8 + #16)
      local DD = _G.PluribusHiveDataDump
      _G.PluribusCoreDB = { hiveDataDump = { items = { [101] = {}, [102] = {} }, units = {}, quests = {}, trainers = {}, objects = {} } }
      local c1 = DD:GetBucketCount("items", _G.PluribusCoreDB.hiveDataDump.items)
      DD:BumpBucketCount("items", 1)
      local c2 = DD:GetBucketCount("items", _G.PluribusCoreDB.hiveDataDump.items)
      local nilSafe = pcall(function() DD:RecordItem(nil) end)

      -- 2. HiveInventory O(1) inverted item index + invalidation
      local Inv = _G.PluribusHiveInventory
      local hiveDB = PluribusHive:GetDB()
      local realm = PluribusHive:GetRealmKey()
      local me = PluribusHive:GetPlayerShortName()
      hiveDB.alts[realm] = {
        [me] = { bags = { [2447] = 12 }, bank = { [2447] = 8 } },
        ["BankAlt"] = { bags = { [2447] = 5 }, bank = {} },
      }
      Inv:InvalidateItemCountsIndex()
      local res1 = Inv:GetItemCounts(2447)
      local indexBuilt = Inv._itemCountsIndex ~= nil and Inv._itemCountsDirty == false
      Inv:InvalidateItemCountsIndex()
      local indexDirty = Inv._itemCountsDirty == true
      local res2 = Inv:GetItemCounts(2447)

      -- 3. PerformanceOptimizer uses incremental step instead of full collectgarbage("collect")
      local fullGcCalled = false
      local origCG = _G.collectgarbage
      _G.collectgarbage = function(opt, arg)
        if opt == "collect" then fullGcCalled = true end
        return 1024
      end
      if _G.PluribusPerformanceOptimizer and _G.PluribusPerformanceOptimizer.OptimizeAddon then
        _G.PluribusPerformanceOptimizer:OptimizeAddon("PluribusCore")
      end
      _G.collectgarbage = origCG

      __TEST_OUT = table.concat({
        tostring(c1),
        tostring(c2),
        tostring(nilSafe),
        tostring(res1 and res1.selfBags or 0),
        tostring(res1 and res1.selfBank or 0),
        tostring(res1 and res1.totalAlts or 0),
        tostring(indexBuilt),
        tostring(indexDirty),
        tostring(res2 and res2.totalAlts or 0),
        tostring(fullGcCalled),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "2|3|true|12|8|5|true|true|5|false");
});

test("Issue #15: BuildBatchedQuestRoute enforces accept->objective->turnin precedence, hub batching, and drop-rate XP/h prioritization", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusNavigation/Modules/HiveDynamicRoute.lua",
    ],
    `
      local DR = _G.PluribusHiveDynamicRoute
      local route = DR:BuildBatchedQuestRoute({
        {
          questID = 10, title = "Fast Kill Quest", level = 8,
          accept = { zone = "Elwynn Forest", x = 42, y = 65 },
          objective = { zone = "Elwynn Forest", x = 46, y = 60 },
          turnin = { zone = "Elwynn Forest", x = 42, y = 65 },
          estXP = 900, dropRate = 1.0, remainingCount = 6,
        },
        {
          questID = 11, title = "Hub Companion Quest", level = 8,
          accept = { zone = "Elwynn Forest", x = 42.2, y = 65.1 },
          objective = { zone = "Elwynn Forest", x = 46.5, y = 60.2 },
          turnin = { zone = "Elwynn Forest", x = 42.2, y = 65.1 },
          estXP = 850, dropRate = 0.85, remainingCount = 4,
        },
        {
          questID = 12, title = "Low Drop Outlier", level = 8,
          accept = { zone = "Elwynn Forest", x = 42.1, y = 65.2 },
          objective = { zone = "Elwynn Forest", x = 75, y = 80 },
          turnin = { zone = "Elwynn Forest", x = 42.1, y = 65.2 },
          estXP = 450, dropRate = 0.12, isDropObjective = true, remainingCount = 12,
        },
      }, "Elwynn Forest", 42, 65)

      local pos = {}
      for i, s in ipairs(route) do pos[s.id] = i end

      -- All 3 hub accepts batched first (positions 1..3)
      local acceptsBatched = (pos["q:10:accept"] <= 3) and (pos["q:11:accept"] <= 3) and (pos["q:12:accept"] <= 3)
      -- Precedence respected for every quest: accept < objective < turnin
      local prec10 = pos["q:10:accept"] < pos["q:10:obj"] and pos["q:10:obj"] < pos["q:10:turnin"]
      local prec11 = pos["q:11:accept"] < pos["q:11:obj"] and pos["q:11:obj"] < pos["q:11:turnin"]
      local prec12 = pos["q:12:accept"] < pos["q:12:obj"] and pos["q:12:obj"] < pos["q:12:turnin"]
      -- High XP/h nearby cluster done before distant 12%-drop outlier
      local fastBeforeOutlier = pos["q:10:obj"] < pos["q:12:obj"] and pos["q:11:obj"] < pos["q:12:obj"]

      __TEST_OUT = table.concat({
        tostring(#route),
        tostring(acceptsBatched),
        tostring(prec10),
        tostring(prec11),
        tostring(prec12),
        tostring(fastBeforeOutlier),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "9|true|true|true|true|true");
});

test("Issues #6 & #7: HiveForever SetActiveGuide and PluribusCodex StartAttunementGuide show live steps in Tracker", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusNavigation/Modules/HiveForeverData.lua",
      "PluribusNavigation/Modules/HiveForever.lua",
      "PluribusLoot/Modules/HiveCodex.lua",
    ],
    `
      local HF = _G.PluribusHiveForever
      local Codex = _G.PluribusCodex

      local okGuide = HF:SetActiveGuide({
        id = "test_skill_guide",
        title = "Kraeuterkunde 1-75",
        steps = {
          { title = "Schritt 1: Elwynn", zone = "Elwynn Forest", x = 45, y = 60 },
          { title = "Schritt 2: Westfall", zone = "Westfall", x = 50, y = 40 },
        },
      })
      local active1 = HF.activeGuide and HF.activeGuide.currentIdx or 0
      local trackerShown = HF.trackerFrame ~= nil and HF.trackerFrame:IsShown()
      HF:AdvanceActiveGuide()
      local active2 = HF.activeGuide and HF.activeGuide.currentIdx or 0

      local okAttune = Codex:StartAttunementGuide("mc")
      local prepMode = Codex.prepState and Codex.prepState.mode or "none"
      local prepShown = (Codex.prepFrame ~= nil and Codex.prepFrame:IsShown()) or (Codex.prepTracker ~= nil and Codex.prepTracker:IsShown())

      __TEST_OUT = table.concat({
        tostring(okGuide),
        tostring(active1),
        tostring(trackerShown),
        tostring(active2),
        tostring(okAttune),
        tostring(prepMode),
        tostring(prepShown),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|1|true|2|true|attune|true");
});

test("Unavailable addon buttons are greyed out with install/activate tooltips (missing vs disabled vs loaded)", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/UI/UIFramework.lua",
    ],
    `
      local UI = _G.PluribusUIFramework
      _G.IsAddOnLoaded = function(name) return name == "PluribusCore" end
      _G.GetAddOnInfo = function(name)
        if name == "PluribusCore" then return name, name, "", true, nil end
        if name == "PluribusHealer" then return name, name, "", false, "DISABLED" end
        return nil
      end
      _G.GetAddOnEnableState = function(_, name)
        if name == "PluribusCore" then return 2 end
        if name == "PluribusHealer" then return 0 end
        return 0
      end
      _G.C_AddOns = {
        IsAddOnLoaded = _G.IsAddOnLoaded,
        GetAddOnInfo = _G.GetAddOnInfo,
        GetAddOnEnableState = function(name) return _G.GetAddOnEnableState(nil, name) end,
      }

      local stCore, missCore = UI:GetAddonAvailability("PluribusCore")
      local stHeal, missHeal = UI:GetAddonAvailability("PluribusHealer")
      local stMiss, missEco = UI:GetAddonAvailability("PluribusEconomy")

      local btn = UI:CreateButton(UIParent, 100, 22, "Economy")
      local btnState = UI:ApplyModuleAvailabilityToButton(btn, "PluribusEconomy", "Economy & AH")
      local dimmed = (btn:GetAlpha() <= 0.50)
      local hdr, l1, l2 = UI:GetModuleUnavailableTooltip(btn._plbMissingAddon, btn._plbFeatureLabel, btn._plbUnavailableState)
      local hasInstallTip = (l2 ~= nil) and string.find(l2, "Installiere", 1, true) ~= nil and string.find(l2, "PluribusEconomy", 1, true) ~= nil
      local _, _, l2Dis = UI:GetModuleUnavailableTooltip("PluribusHealer", "Healer", "disabled")
      local hasActivateTip = (l2Dis ~= nil) and string.find(l2Dis, "Aktiviere", 1, true) ~= nil

      __TEST_OUT = table.concat({
        tostring(stCore), tostring(missCore),
        tostring(stHeal), tostring(missHeal),
        tostring(stMiss), tostring(missEco),
        tostring(btnState), tostring(btn._plbUnavailable), tostring(dimmed),
        tostring(hasInstallTip), tostring(hasActivateTip),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "loaded|nil|disabled|PluribusHealer|missing|PluribusEconomy|missing|true|true|true|true");
});

test("PluribusDB compact-v2 decodes strings & rich tables losslessly with zero-alloc GetName, bounded cache & lazy bigram search", () => {
  const res = runWithAddonFiles(
    ["PluribusDB/Init.lua"],
    `
      local DB = _G.PluribusDB
      assert(DB.format == "compact-v2", "expected compact-v2 format")

      DB.Items = {
        [25] = "1|2|Worn Shortsword",
        [99] = "4|65|Thunderfury|Blessed Blade",
        [100] = "2||NoIlvlItem",
        [101] = { name = "Rich Relic", q = 4, ilvl = 70, src = "Molten Core" },
      }
      DB.Spells = {
        [10] = "Blizzard",
        [17] = "Power Word: Shield",
        [42] = { name = "Fireball", school = "Fire", desc = "Hurls a fiery ball." },
      }
      DB.Objects = {
        [80] = "Old Coast Road",
        [1731] = { name = "Copper Vein", prof = "Mining", skill = 1, zones = { "Elwynn Forest" } },
      }
      DB.NPCs = {
        [1] = "Town Crier",
        [11502] = { name = "Ragnaros", boss = true, lvl = 63, zone = "Molten Core" },
      }

      -- Search index must be strictly lazy (not built before first FindByName)
      local preIdx = DB:IsSearchIndexed("item")

      -- Zero-alloc GetName
      local n25 = DB:GetName("item", 25)
      local n99 = DB:GetName("item", 99)
      local n101 = DB:GetName("item", 101)
      local sp10 = DB:GetName("spell", 10)
      local obj80 = DB:GetName("object", 80)

      -- Lookup decoding & caching
      local i25a = DB:Lookup("item", 25)
      local i25b = DB:Lookup("item", 25)
      local sameRef = (i25a == i25b)
      local i99 = DB:Lookup("item", 99)
      local i100 = DB:Lookup("item", 100)
      local i101 = DB:Lookup("item", 101)
      local s10 = DB:Lookup("spell", 10)
      local npc1 = DB:Lookup("npc", 1)

      -- Auto-invalidate decode cache if underlying compact string changes
      DB.Items[25] = "2|5|Upgraded Shortsword"
      local i25Updated = DB:Lookup("item", 25)
      DB.Items[25] = "1|2|Worn Shortsword"
      DB:InvalidateCaches()

      -- Cached GetCounts
      local c1 = DB:GetCounts()
      local c2 = DB:GetCounts()
      local countsMatch = (c1.items == 4 and c1.spells == 3 and c1.objects == 2 and c1.npcs == 2 and c2.items == 4)

      -- Lazy bigram search: mid-word substring ("sword" -> "Worn Shortsword"), O(1) miss, limit, and 1-char fallback
      local hitsMid = DB:FindByName("item", "sword")
      local postIdx = DB:IsSearchIndexed("item")
      local hitsMiss = DB:FindByName("item", "zzzznotfound")
      local hitsLimit = DB:FindByName("item", "e", 1)
      local hitsSpell = DB:FindByName("spell", "word: sh")

      DB:InvalidateCaches()
      local clearedIdx = DB:IsSearchIndexed("item")

      __TEST_OUT = table.concat({
        tostring(preIdx),
        tostring(n25),
        tostring(n99),
        tostring(n101),
        tostring(sp10),
        tostring(obj80),
        tostring(sameRef),
        tostring(i25a.q) .. "/" .. tostring(i25a.ilvl),
        tostring(i99.q) .. "/" .. tostring(i99.ilvl) .. "/" .. tostring(i99.name),
        tostring(i100.q) .. "/" .. tostring(i100.ilvl),
        tostring(i101.src),
        tostring(s10.name),
        tostring(npc1.name),
        tostring(i25Updated.name) .. "/" .. tostring(i25Updated.q),
        tostring(countsMatch),
        tostring(#hitsMid) .. ":" .. tostring(hitsMid[1] and hitsMid[1].id),
        tostring(postIdx),
        tostring(#hitsMiss),
        tostring(#hitsLimit),
        tostring(#hitsSpell) .. ":" .. tostring(hitsSpell[1] and hitsSpell[1].id),
        tostring(clearedIdx),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(
    res.out,
    "false|Worn Shortsword|Thunderfury|Blessed Blade|Rich Relic|Blizzard|Old Coast Road|true|1/2|4/65/Thunderfury|Blessed Blade|2/nil|Molten Core|Blizzard|Town Crier|Upgraded Shortsword/2|true|1:25|true|0|1|1:17|false"
  );
});

test("Compacted real PluribusDB files integrate cleanly with HiveNetworkDB:LookupOptionalExternal & FindByName", () => {
  const res = runWithAddonFiles(
    [
      "PluribusDB/Init.lua",
      "PluribusDB/Data/Items.lua",
      "PluribusDB/Data/Spells.lua",
      "PluribusDB/Data/Objects.lua",
      "PluribusDB/Data/NPCs.lua",
      "PluribusCore/Hive/HiveNetworkDB.lua",
    ],
    `
      local DB = _G.PluribusDB
      local Net = _G.PluribusHiveNetworkDB

      -- Verify compact storage on disk (plain strings, not tables, for standard entries)
      local rawItemType = type(DB.Items[25])
      local rawSpellType = type(DB.Spells[10])
      local rawObjType = type(DB.Objects[80])

      -- Verify HiveNetworkDB decodes compact entries identically to legacy format
      local item = Net:LookupOptionalExternal("item", 25)
      local spell = Net:LookupOptionalExternal("spell", 10)
      local obj = Net:LookupOptionalExternal("object", 80)

      -- Verify lazy bigram search on real 18,293-item dataset finds "Worn Shortsword"
      local preSearch = DB:IsSearchIndexed("item")
      local hits = DB:FindByName("item", "worn shortsword", 10)
      local found25 = false
      for _, h in ipairs(hits) do
        if h.id == 25 and h.data and h.data.name == "Worn Shortsword" and h.data.q == 1 and h.data.ilvl == 2 then
          found25 = true
        end
      end

      local counts = DB:GetCounts()
      __TEST_OUT = table.concat({
        rawItemType, rawSpellType, rawObjType,
        tostring(item and item.name), tostring(item and item.quality), tostring(item and item.ilvl),
        tostring(spell and spell.name),
        tostring(obj and obj.name),
        tostring(preSearch),
        tostring(found25),
        tostring((counts.items or 0) >= 18000),
        tostring((counts.spells or 0) >= 30000),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(
    res.out,
    "string|string|string|Worn Shortsword|1|2|Blizzard|Old Coast Road|false|true|true|true"
  );
});

test("Python generator encode_compact_db_entry compacts standard entries and preserves rich tables & DefaultState: enabled", () => {
  const pyOut = execFileSync(
    "python3",
    [
      "-c",
      `
import sys
sys.path.insert(0, "tools")
import fetch_wowhead_db as fdb

assert fdb.encode_compact_db_entry("Items", {"name": "Worn Shortsword", "q": 1, "ilvl": 2}) == "1|2|Worn Shortsword"
assert fdb.encode_compact_db_entry("Items", {"name": "Pipe|Item", "q": 4, "ilvl": 65}) == "4|65|Pipe|Item"
assert fdb.encode_compact_db_entry("Items", {"name": "NoIlvl", "q": 2}) == "2||NoIlvl"
rich_item = {"name": "Thunderfury", "q": 5, "ilvl": 80, "src": "Molten Core"}
assert fdb.encode_compact_db_entry("Items", rich_item) == rich_item
assert fdb.encode_compact_db_entry("Spells", {"name": "Blizzard"}) == "Blizzard"
rich_spell = {"name": "Fireball", "school": "Fire"}
assert fdb.encode_compact_db_entry("Spells", rich_spell) == rich_spell
assert fdb.encode_compact_db_entry("Objects", {"name": "Old Coast Road"}) == "Old Coast Road"
assert fdb.encode_compact_db_entry("NPCs", {"name": "Town Crier"}) == "Town Crier"
print("PY_COMPACT_OK")
`,
    ],
    { cwd: REPO_ROOT, encoding: "utf8" }
  );
  assert.equal(pyOut.trim(), "PY_COMPACT_OK");
  const pySrc = fs.readFileSync(path.join(REPO_ROOT, "tools/fetch_wowhead_db.py"), "utf8");
  assert.match(pySrc, /"## DefaultState: enabled"/);
});

test("LevelingGuides.lua ships fuller A/C/T/h/f instructions, preserves A->C->T order in HiveCompute, and enforces 40-quest active cap", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusDB/Init.lua",
      "PluribusDB/Data/LevelingGuides.lua",
      "PluribusCore/Hive/HiveCompute.lua",
    ],
    `
      local DB = _G.PluribusDB
      local HC = _G.PluribusHiveCompute
      local L = DB:GetLevelingGuides()
      assert(L and L._meta and L._meta.maxActiveQuests == 40, "expected maxActiveQuests == 40")

      local starts = { "elwynn", "dun_morogh", "teldrassil", "durotar", "mulgore", "tirisfal" }
      local allWithin40 = true
      local allOrderValid = true
      local sawAccept, sawComplete, sawTurnin, sawHearth, sawFlight, sawNpc = false, false, false, false, false, false

      for _, stKey in ipairs(starts) do
        HC.customWoWProSteps = nil
        HC.selectedStart = stKey
        HC.selectedClass = "WARRIOR"
        local steps = HC:BuildActiveGuideSteps()
        local active = {}
        local activeCount = 0
        local peak = 0
        local firstAct = {}
        for idx, s in ipairs(steps) do
          local act = tostring(s.act or "")
          if act == "A" then sawAccept = true
          elseif act == "C" then sawComplete = true
          elseif act == "T" then sawTurnin = true
          elseif act == "h" then sawHearth = true
          elseif act == "f" then sawFlight = true end
          if s.npc and s.npc ~= "" then sawNpc = true end

          local qid = tonumber(s.q)
          if qid then
            firstAct[qid] = firstAct[qid] or {}
            if not firstAct[qid][act] then firstAct[qid][act] = idx end
            if act == "A" and not active[qid] then
              active[qid] = true
              activeCount = activeCount + 1
              if activeCount > peak then peak = activeCount end
            elseif act == "T" and active[qid] then
              active[qid] = nil
              activeCount = activeCount - 1
            end
          end
        end
        if peak > 40 then allWithin40 = false end
        for _, pos in pairs(firstAct) do
          if pos.A and pos.T and pos.A > pos.T then allOrderValid = false end
          if pos.A and pos.C and pos.A > pos.C then allOrderValid = false end
          if pos.C and pos.T and pos.C > pos.T then allOrderValid = false end
        end
      end

      -- Stress-test Lua EnforceQuestLogBudget with 50 simultaneous accepts + completes + turnins
      local stress = {}
      for i = 1, 50 do
        table.insert(stress, { act = "A", k = "quest", q = 80000 + i, lvl = 20, t = "Annehmen: Q" .. i })
      end
      for i = 1, 50 do
        table.insert(stress, { act = "C", k = "quest", q = 80000 + i, lvl = 20, t = "Erledigen: Q" .. i })
      end
      for i = 1, 50 do
        table.insert(stress, { act = "T", k = "quest", q = 80000 + i, lvl = 20, t = "Abgeben: Q" .. i })
      end
      local fixed = HC:EnforceQuestLogBudget(stress, 40)
      local sActive, sCount, sPeak = {}, 0, 0
      local sOrderOk = true
      local sPos = {}
      for idx, s in ipairs(fixed) do
        local qid = tonumber(s.q)
        local act = tostring(s.act or "")
        sPos[qid] = sPos[qid] or {}
        sPos[qid][act] = idx
        if act == "A" and not sActive[qid] then
          sActive[qid] = true; sCount = sCount + 1
          if sCount > sPeak then sPeak = sCount end
        elseif act == "T" and sActive[qid] then
          sActive[qid] = nil; sCount = sCount - 1
        end
      end
      for _, p in pairs(sPos) do
        if not (p.A < p.C and p.C < p.T) then sOrderOk = false end
      end

      -- Stress-test imported guide with 50 A-only steps (no T steps) -> injects flush step & never exceeds 40
      local aOnly = {}
      for i = 1, 50 do
        table.insert(aOnly, { act = "A", k = "quest", q = 90000 + i, lvl = 30, t = "Annehmen: ImportQ" .. i })
      end
      local fixedImport = HC:EnforceQuestLogBudget(aOnly, 40)
      local hasFlush = false
      for _, s in ipairs(fixedImport) do
        if s.act == "T" and string.find(tostring(s.t or ""), "Questlog-Flush", 1, true) then
          hasFlush = true
        end
      end

      __TEST_OUT = table.concat({
        tostring(L._meta.maxActiveQuests),
        tostring(allWithin40),
        tostring(allOrderValid),
        tostring(sawAccept and sawComplete and sawTurnin and sawHearth and sawFlight and sawNpc),
        tostring(sPeak <= 40 and sPeak == 40),
        tostring(sOrderOk),
        tostring(#fixed == 150),
        tostring(hasFlush),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "40|true|true|true|true|true|true|true");
});

test("HiveCompute action-aware auto-advance (A->inLog, C->complete, T->turned-in) and live 40/40 Quest Log warning", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusCore/Hive/HiveCompute.lua",
    ],
    `
      local HC = _G.PluribusHiveCompute
      local mockLog = {}
      local mockCompleted = {}

      _G.C_QuestLog = {
        GetNumQuestLogEntries = function() return #mockLog, #mockLog end,
        GetInfo = function(i) return mockLog[i] end,
        IsComplete = function(qid)
          for _, e in ipairs(mockLog) do
            if e.questID == qid then return e.isComplete == true end
          end
          return false
        end,
        IsQuestFlaggedCompleted = function(qid) return mockCompleted[qid] == true end,
      }

      HC.customWoWProSteps = {
        { act = "A", k = "quest", q = 783, lvl = 1, z = "Elwynn Forest", x = 48.2, y = 42.9, npc = "Deputy Willem", t = "Annehmen: Eine Bedrohung im Innern", note = "Direkt vor der Abtei" },
        { act = "C", k = "quest", q = 783, lvl = 1, z = "Elwynn Forest", x = 49.0, y = 41.6, t = "Erledigen: Eine Bedrohung im Innern", note = "Mit Marshall McBride sprechen" },
        { act = "T", k = "quest", q = 783, lvl = 1, z = "Elwynn Forest", x = 48.9, y = 41.6, npc = "Marshal McBride", t = "Abgeben: Eine Bedrohung im Innern", note = "In der Abtei" },
        { act = "A", k = "quest", q = 7, lvl = 1, z = "Elwynn Forest", x = 48.9, y = 41.6, npc = "Marshal McBride", t = "Annehmen: Säuberung des Koboldlagers", note = "Nordhain" },
      }

      -- 1. Start route with empty log -> stays on step 1 (A 783)
      HC:StartGuideRoute(1)
      local s1 = HC:GetActiveGuideSummary()
      local idx1 = s1.currentIdx

      -- 2. Accept quest 783 (inLog, not complete) -> CheckAutoAdvance moves from A(1) to C(2)
      table.insert(mockLog, { questID = 783, isHeader = false, isComplete = false })
      HC:CheckAutoAdvance()
      local s2 = HC:GetActiveGuideSummary()
      local idx2 = s2.currentIdx

      -- 3. Complete quest 783 (isComplete = true) -> CheckAutoAdvance moves from C(2) to T(3)
      mockLog[1].isComplete = true
      HC:CheckAutoAdvance()
      local s3 = HC:GetActiveGuideSummary()
      local idx3 = s3.currentIdx

      -- 4. Turn in quest 783 (flagged completed) & fill Quest Log to 40 active quests -> moves to A(4) AND sets questLogFull = true
      mockCompleted[783] = true
      mockLog = {}
      for i = 1, 40 do
        table.insert(mockLog, { questID = 50000 + i, isHeader = false, isComplete = false })
      end
      HC:CheckAutoAdvance()
      local s4 = HC:GetActiveGuideSummary()

      __TEST_OUT = table.concat({
        tostring(idx1),
        tostring(idx2),
        tostring(idx3),
        tostring(s4.currentIdx),
        tostring(s4.liveQuestCount),
        tostring(s4.maxActiveQuests),
        tostring(s4.questLogFull),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "1|2|3|4|40|40|true");
});

test("Issues #19 & #20: HiveNativeTabs GearQuest sublabel stays inside row and HiveNetworkDB isolates non-item kinds from store.items", () => {
  const nativeSrc = fs.readFileSync(
    path.join(REPO_ROOT, "PluribusCore/Hive/HiveNativeTabs.lua"),
    "utf8"
  );
  assert.doesNotMatch(nativeSrc, /l2:SetPoint\("BOTTOMLEFT",\s*row,\s*"BOTTOMRIGHT"/);
  assert.match(nativeSrc, /l2:SetPoint\("BOTTOMLEFT",\s*row,\s*"BOTTOMLEFT",\s*6,\s*3\)/);

  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusDB/Init.lua",
      "PluribusCore/Hive/HiveNetworkDB.lua",
    ],
    `
      local DB = _G.PluribusDB
      local Net = _G.PluribusHiveNetworkDB
      DB.Items = { [10] = "2|15|Real Item 10" }
      DB.Spells = { [10] = "Blizzard" }
      DB.Objects = { [80] = "Copper Vein" }

      local store = Net:GetStore()
      store.items = {}
      store.quests = {}
      store.npcs = {}
      Net:EnsureCounts(true)

      -- Querying spell/object must return external entry WITHOUT writing into store.items or colliding with item #10
      local sp = Net:GetEntry("spell", 10)
      local obj = Net:GetEntry("object", 80)
      local bogus = Net:GetEntry("bogus", 10)
      local itemAfterNonItems = store.items[10]
      local statsBeforeItem = Net:GetStats()
      local itemsCountBefore = statsBeforeItem.items

      -- Querying real item #10 must still fetch Real Item 10 (not Blizzard!)
      local realItem = Net:GetEntry("item", 10)
      local statsAfterItem = Net:GetStats()

      -- RequestEntry rejects unsupported kinds
      local reqSpell = Net:RequestEntry("spell", 10)
      local reqBogus = Net:RequestEntry("bogus", 10)

      -- DBREQ handler ignores non-(item|quest|npc) kinds without touching store.items
      local sentPayloads = {}
      local origSend = PluribusHive.Send
      PluribusHive.Send = function(_, cmd, payload)
        table.insert(sentPayloads, tostring(cmd) .. ":" .. tostring(payload))
      end
      Net:Initialize()
      local dbreqHandlers = PluribusHive.handlers and PluribusHive.handlers["DBREQ"]
      for _, fn in ipairs(type(dbreqHandlers) == "table" and dbreqHandlers or { dbreqHandlers }) do
        if type(fn) == "function" then
          fn("Guildie", "spell|10")
          fn("Guildie", "object|80")
          fn("Guildie", "bogus|10")
          fn("Guildie", "item|10")
        end
      end
      PluribusHive.Send = origSend

      __TEST_OUT = table.concat({
        tostring(sp and sp.name),
        tostring(obj and obj.name),
        tostring(bogus),
        tostring(itemAfterNonItems),
        tostring(itemsCountBefore),
        tostring(realItem and realItem.name),
        tostring(statsAfterItem.items),
        tostring(reqSpell),
        tostring(reqBogus),
        tostring(#sentPayloads),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "Blizzard|Copper Vein|nil|nil|0|Real Item 10|1|false|false|1");
});

test("Issues #21 & #22: DataCollector PLAYER_TARGET_CHANGED queues mobs respecting collectMobData and CheckQueueSize respects combat/throttle with trimming", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Modules/DataCollector.lua",
    ],
    `
      local DC = _G.PluribusDataCollector
      local published = 0
      _G.PluribusMessaging = {
        Publish = function() published = published + 1 end,
      }
      _G.UnitExists = function(u) return u == "target" end
      _G.UnitIsPlayer = function() return false end
      _G.UnitGUID = function() return "Creature-0-1-0-0-448-0000001" end
      _G.UnitName = function(u) return u == "target" and "Hogger" or "Hero" end
      _G.UnitLevel = function() return 11 end
      _G.GetZoneText = function() return "Elwynn Forest" end
      local inCombat = false
      local fakeTime = 100
      _G.UnitAffectingCombat = function() return inCombat end
      _G.GetTime = function() return fakeTime end

      DC:Initialize()
      local onEvent = DC._eventFrame and DC._eventFrame:GetScript("OnEvent")
      assert(onEvent ~= nil, "expected DataCollector event frame")

      -- 1. With collectMobData = false, PLAYER_TARGET_CHANGED must NOT record or queue
      DC.config.collectMobData = false
      onEvent(DC._eventFrame, "PLAYER_TARGET_CHANGED")
      local seenWhenDisabled = DC.database.seenMobs[448] ~= nil
      local queuedWhenDisabled = #DC.queues.mobData

      -- 2. With collectMobData = true, PLAYER_TARGET_CHANGED records AND queues mob with zone
      DC.config.collectMobData = true
      onEvent(DC._eventFrame, "PLAYER_TARGET_CHANGED")
      local seenWhenEnabled = DC.database.seenMobs[448] ~= nil
      local queuedWhenEnabled = #DC.queues.mobData
      local queuedZone = DC.queues.mobData[1] and DC.queues.mobData[1].zone or ""

      -- 3. Issue #22: In combat (shareDuringCombat = false), overflow must NOT publish; must trim oldest entries to maxQueueSize
      DC.maxQueueSize = 5
      DC.config.shareDuringCombat = false
      DC.queues.mobData = {}
      inCombat = true
      for i = 1, 8 do
        table.insert(DC.queues.mobData, { id = i, name = "Mob" .. i })
      end
      DC:CheckQueueSize()
      local pubInCombat = published
      local lenInCombat = #DC.queues.mobData
      local oldestKeptCombat = DC.queues.mobData[1] and DC.queues.mobData[1].id or 0

      -- 4. Out of combat but within minShareInterval -> must NOT publish; must still trim oldest
      inCombat = false
      DC.config.lastShareTime = 98 -- only 2s ago (< 5s minShareInterval)
      table.insert(DC.queues.mobData, { id = 9, name = "Mob9" })
      table.insert(DC.queues.mobData, { id = 10, name = "Mob10" })
      DC:CheckQueueSize()
      local pubThrottled = published
      local lenThrottled = #DC.queues.mobData
      local oldestKeptThrottled = DC.queues.mobData[1] and DC.queues.mobData[1].id or 0

      -- 5. Out of combat AND interval elapsed -> CheckQueueSize calls ShareBatch and publishes!
      fakeTime = 120
      table.insert(DC.queues.mobData, { id = 11, name = "Mob11" })
      DC:CheckQueueSize()
      local pubAllowed = published

      __TEST_OUT = table.concat({
        tostring(seenWhenDisabled),
        tostring(queuedWhenDisabled),
        tostring(seenWhenEnabled),
        tostring(queuedWhenEnabled),
        tostring(queuedZone),
        tostring(pubInCombat),
        tostring(lenInCombat),
        tostring(oldestKeptCombat),
        tostring(pubThrottled),
        tostring(lenThrottled),
        tostring(oldestKeptThrottled),
        tostring(pubAllowed),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "false|0|true|1|Elwynn Forest|0|5|4|0|5|6|1");
});

test("Issues #23 & #24: PerformanceProfiler RecordMemoryUsage initializes functionCalls and QuestieDBIntegration guards missing sub-tables", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Modules/PerformanceProfiler.lua",
      "PluribusCore/Modules/QuestieDBIntegration.lua",
    ],
    `
      -- Issue #23: RecordMemoryUsage before TrackFunctionCall / GetFunctionStats
      local PP = _G.PluribusPerformanceProfiler
      PP.metrics = {}
      PP.history = {}
      PP:RecordMemoryUsage("TestMod", 2048)
      local preStats = PP:GetFunctionStats("TestMod", "Tick")
      PP:TrackFunctionCall("TestMod", "Tick", 10, 12)
      local postStats = PP:GetFunctionStats("TestMod", "Tick")

      -- Also verify nil-safety if an external caller stripped functionCalls
      PP.metrics["LegacyMod"] = { name = "LegacyMod", memory = 512 }
      local legacyZero = PP:GetFunctionStats("LegacyMod", "Update")
      PP:TrackFunctionCall("LegacyMod", "Update", 5, 6)
      local legacyOne = PP:GetFunctionStats("LegacyMod", "Update")

      -- Issue #24: QuestieDBIntegration guards nil / partial _G.QuestieDB tables
      local QI = _G.PluribusQuestieDBIntegration
      QI:ClearCache()
      QI.questieAvailable = true
      _G.QuestieDB = {} -- missing .NPC, .Item, .Quest
      local nilNpc = QI:GetNPCData(100)
      local fallbackItem = QI:GetItemData(100)
      local emptyQuests = QI:GetQuestStartsInZone(12)
      local emptyNpcs = QI:GetNPCsInZone(12)

      _G.QuestieDB = nil
      local nilNpc2 = QI:GetNPCData(101)
      local emptyQuests2 = QI:GetQuestStartsInZone(12)

      -- Valid sub-tables with a malformed non-table entry still return matching IDs cleanly
      _G.QuestieDB = {
        Quest = { [783] = { [1] = "Threat Within", [10] = 12 }, [999] = "bad_entry" },
        NPC = { [823] = { [1] = "Deputy Willem", [4] = { zone = 12, x = 48, y = 42 } }, [998] = "bad_npc" },
      }
      local foundQuests = QI:GetQuestStartsInZone(12)
      local foundNpcs = QI:GetNPCsInZone(12)

      __TEST_OUT = table.concat({
        tostring(preStats and preStats.calls),
        tostring(postStats and postStats.calls),
        tostring(legacyZero and legacyZero.calls),
        tostring(legacyOne and legacyOne.calls),
        tostring(nilNpc),
        tostring(fallbackItem == nil or fallbackItem.type == "unknown"),
        tostring(#emptyQuests),
        tostring(#emptyNpcs),
        tostring(nilNpc2),
        tostring(#emptyQuests2),
        tostring(#foundQuests .. ":" .. tostring(foundQuests[1])),
        tostring(#foundNpcs .. ":" .. tostring(foundNpcs[1])),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "0|1|0|1|nil|true|0|0|nil|0|1:783|1:823");
});

test("Issues #25 & #26: OnboardingWizard blocks HealBot mutations in combat, defers Finish test-bar clear, and scopes Step 3 cb locally", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusCore/UI/OnboardingWizard.lua",
    ],
    `
      local W = _G.PluribusOnboardingWizard
      local UI = _G.PluribusUIFramework
      local inCombat = true
      _G.InCombatLockdown = function() return inCombat end

      local modeCalls = 0
      local testBarCalls = {}
      _G.PluribusHealDecursive = {
        initialized = true,
        testBarCount = 5,
        GetDisplayMode = function() return "group" end,
        SetDisplayMode = function(self, m) modeCalls = modeCalls + 1; self._mode = m end,
        SetTestBars = function(self, n) table.insert(testBarCalls, n); self.testBarCount = n end,
      }

      -- Issue #25a: ApplyRolePreset blocked in combat
      local presetRes = W:ApplyRolePreset("healer")

      -- Issue #25b: Finish(false) in combat defers SetTestBars(0) to PLAYER_REGEN_ENABLED
      W:Finish(false)
      local clearedInCombat = #testBarCalls
      local hasDeferredFrame = W._deferredTestBarClear ~= nil
      inCombat = false
      if W._deferredTestBarClear then
        local onEv = W._deferredTestBarClear:GetScript("OnEvent")
        if onEv then onEv(W._deferredTestBarClear, "PLAYER_REGEN_ENABLED") end
      end
      local clearedAfterCombat = #testBarCalls
      local lastTestBarArg = testBarCalls[1]

      -- Issue #26: Step 3 AddToggleCard local cb scoping when addon is unavailable
      _G.IsAddOnLoaded = function(name) return name == "PluribusCore" end
      _G.GetAddOnInfo = function(name)
        if name == "PluribusCore" then return name, name, "", true, nil end
        return nil
      end
      _G.GetAddOnEnableState = function(_, name) return name == "PluribusCore" and 2 or 0 end
      _G.C_AddOns = {
        IsAddOnLoaded = _G.IsAddOnLoaded,
        GetAddOnInfo = _G.GetAddOnInfo,
        GetAddOnEnableState = function(name) return _G.GetAddOnEnableState(nil, name) end,
      }

      -- Intercept CreateCheckbox to capture the callback and checkbox for the unavailable PluribusTooltips card
      local capturedCb, capturedOnClick
      local origCreateCb = UI.CreateCheckbox
      UI.CreateCheckbox = function(self, parent, label, checked, onClick)
        local cb = origCreateCb(self, parent, label, checked, onClick)
        if not capturedCb and type(label) == "string" and string.find(label, "idTip", 1, true) then
          capturedCb = cb
          capturedOnClick = onClick
        end
        return cb
      end

      W:Open(3)
      UI.CreateCheckbox = origCreateCb

      local clickOk, clickErr = pcall(function()
        if capturedCb then capturedCb:SetChecked(true) end
        if capturedOnClick then capturedOnClick(true) end
      end)
      local stayedUnchecked = capturedCb ~= nil and (capturedCb:GetChecked() == false)

      __TEST_OUT = table.concat({
        tostring(presetRes),
        tostring(modeCalls),
        tostring(clearedInCombat),
        tostring(hasDeferredFrame),
        tostring(clearedAfterCombat),
        tostring(lastTestBarArg),
        tostring(clickOk),
        tostring(stayedUnchecked),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "false|0|0|true|1|0|true|true");
});

test("Issues #27 & #29: HiveNetworkDB throttles DBREQ/DBVER with jitter and uses C_Timer.NewTicker instead of permanent OnUpdate", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusDB/Init.lua",
      "PluribusCore/Hive/HiveNetworkDB.lua",
    ],
    `
      local Net = _G.PluribusHiveNetworkDB
      local fakeNow = 100
      _G.GetTime = function() return fakeNow end

      local afterQueue = {}
      local tickerIntervals = {}
      _G.C_Timer = {
        After = function(delay, fn)
          table.insert(afterQueue, { delay = delay, fn = fn })
        end,
        NewTicker = function(interval, fn)
          table.insert(tickerIntervals, interval)
          return { interval = interval, fn = fn, Cancel = function() end }
        end,
      }

      local sent = {}
      local origSend = PluribusHive.Send
      PluribusHive.Send = function(_, cmd, payload, dist, target)
        table.insert(sent, { cmd = cmd, payload = payload, dist = dist, target = target })
      end

      local store = Net:GetStore()
      store.revision = 5
      store.items = {
        [10] = { id = 10, name = "Peacebloom", quality = 1, ilvl = 5, source = "Herb", rev = 5 },
      }
      Net.initialized = false
      Net.recentReqResponses = {}
      Net._recentReqCount = 0
      Net._pendingDeltaBroadcast = false
      Net.lastPeerBroadcast = 0
      Net:Initialize()

      -- Issue #29: uses C_Timer.NewTicker(900, ...)
      local tickerCount = #tickerIntervals
      local tickerInt = tickerIntervals[1] or 0

      -- Issue #27a: DBREQ cooldown suppresses duplicate responses within 12s
      local dbreq = PluribusHive.handlers["DBREQ"]
      local dbreqFn = type(dbreq) == "table" and dbreq[#dbreq] or dbreq
      dbreqFn("GuildieA", "item|10")
      dbreqFn("GuildieB", "item|10")
      local sentAfterDupReq = #sent

      -- After 15s cooldown, another DBREQ is answered
      fakeNow = 115
      dbreqFn("GuildieC", "item|10")
      local sentAfterCooldown = #sent

      -- Receiving a peer DBRES updates cooldown so immediate DBREQ is suppressed
      local dbres = PluribusHive.handlers["DBRES"]
      local dbresFn = type(dbres) == "table" and dbres[#dbres] or dbres
      fakeNow = 200
      dbresFn("GuildieD", "item|20|Silverleaf|1|5|Herb|5")
      dbreqFn("GuildieE", "item|20")
      local sentAfterPeerDbres = #sent

      -- Issue #27b: DBVER uses randomized C_Timer.After jitter and deduplicates overlapping beacons
      local dbver = PluribusHive.handlers["DBVER"]
      local dbverFn = type(dbver) == "table" and dbver[#dbver] or dbver
      afterQueue = {}
      fakeNow = 300
      dbverFn("Peer1", "1|0")
      dbverFn("Peer2", "1|0")
      local queuedAfterTwoBeacons = #afterQueue
      local jitterValid = afterQueue[1] and afterQueue[1].delay >= 0.5 and afterQueue[1].delay <= 3.5
      local sentBeforeTimer = #sent
      afterQueue[1].fn()
      local sentAfterTimer = #sent

      -- Another DBVER within 30s cooldown does NOT schedule another delta
      fakeNow = 310
      dbverFn("Peer3", "1|0")
      local queuedWithinCooldown = #afterQueue

      PluribusHive.Send = origSend

      __TEST_OUT = table.concat({
        tostring(tickerCount),
        tostring(tickerInt),
        tostring(sentAfterDupReq),
        tostring(sentAfterCooldown),
        tostring(sentAfterPeerDbres),
        tostring(queuedAfterTwoBeacons),
        tostring(jitterValid),
        tostring(sentAfterTimer > sentBeforeTimer),
        tostring(queuedWithinCooldown),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "1|900|1|2|2|1|true|true|1");
});

test("Issues #28 & #30: datadump_importer deduplicates spawns in O(1) with 250 cap and HiveMarket scans bags when C_Container is nil", () => {
  const pyOut = execFileSync(
    "python3",
    [
      "-c",
      `
import sys, tempfile
from pathlib import Path
sys.path.insert(0, "tools")
import datadump_importer as ddi

# Self-test must pass cleanly (returns empty list of failures)
assert ddi.run_datadump_self_test() == []

# Issue #28: O(1) spawn deduplication + hard 250-spawn cap
spawn_entries = []
for i in range(450):
    x = round((i % 300) * 0.3, 1)
    y = round((i // 10) * 0.5, 1)
    spawn_entries.append(f'{{ ["z"] = "Elwynn Forest", ["x"] = {x}, ["y"] = {y} }}')
# Add explicit duplicates at the front
spawn_entries = [spawn_entries[0], spawn_entries[0], spawn_entries[1], spawn_entries[1]] + spawn_entries
lua_sv = (
    'PluribusCoreDB = { ["DataDump"] = { ["objects"] = { '
    '["Copper Vein"] = { ["name"] = "Copper Vein", ["kind"] = "ore", ["spawns"] = { '
    + ", ".join(spawn_entries)
    + ' } } } } }'
)
with tempfile.TemporaryDirectory() as td:
    tmp = Path(td) / "PluribusCore.lua"
    tmp.write_text(lua_sv, encoding="utf-8")
    it, qu, np, ob, sp = {}, {}, {}, {}, {}
    ddi.merge_dumps_into_db([tmp], it, qu, np, ob, sp)
    assert len(ob) == 1
    obj_spawns = next(iter(ob.values()))["spawns"]
    assert len(obj_spawns) == 250, f"expected 250 cap, got {len(obj_spawns)}"
    uniq = {(s["z"], s["x"], s["y"]) for s in obj_spawns}
    assert len(uniq) == 250, "duplicates leaked into spawns"
print("PY_IMPORTER_OK")
`,
    ],
    { cwd: REPO_ROOT, encoding: "utf8" }
  );
  assert.equal(pyOut.trim(), "PY_IMPORTER_OK");

  // Issue #30: HiveMarket ScanSellableBagItems works with _G.C_Container == nil (legacy Classic API)
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusEconomy/Modules/HiveMarket.lua",
    ],
    `
      local M = _G.PluribusMarket
      _G.C_Container = nil
      _G.GetContainerNumSlots = function(bag) return bag == 0 and 4 or 0 end
      _G.GetContainerItemInfo = function(bag, slot)
        if bag == 0 and slot == 2 then
          return 134210, 7, false, 1, false, false, "|cffffffff|Hitem:2447::::::::1:::::::|h[Peacebloom]|h|r", false, false, 2447
        end
        return nil
      end
      _G.GetContainerItemID = function(bag, slot)
        return (bag == 0 and slot == 2) and 2447 or nil
      end
      _G.GetItemInfo = function(id)
        if id == 2447 or (type(id) == "string" and string.find(id, "2447", 1, true)) then
          return "Peacebloom", "|cffffffff|Hitem:2447::::::::1:::::::|h[Peacebloom]|h|r", 1, 5, 1, "Trade Goods", "Herb", 20, "", 134210, 10
        end
        return nil
      end

      local items = M:ScanSellableBagItems()
      local first = items and items[1]

      -- Also verify partial/empty C_Container table falls back to legacy globals cleanly
      _G.C_Container = {}
      local items2 = M:ScanSellableBagItems()
      local second = items2 and items2[1]

      __TEST_OUT = table.concat({
        tostring(#items),
        tostring(first and first.itemID),
        tostring(first and first.totalCount),
        tostring(first and first.slotCount),
        tostring(#items2),
        tostring(second and second.itemID),
        tostring(second and second.totalCount),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "1|2447|7|7|1|2447|7");
});



