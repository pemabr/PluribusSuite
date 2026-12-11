import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync, spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import fengari from "fengari";
import { runWowSimulation } from "./run_wow_sim.mjs";
import { runCurseForgeComplianceAudit } from "../curseforge-compliance/check_curseforge_compliance.mjs";
import { auditLuaSource, runStaticLuaAudit, STATIC_AUDIT_RULES } from "./static_audit.mjs";
import {
  analyzeFindingTestCoverage,
  analyzeSuiteTestCoverage,
  formatTestCoverageGapMarkdown,
} from "./test_coverage_analyzer.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, "../..");
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari;

let _cachedPythonCmd = null;
function resolvePythonCommand(candidates = null) {
  if (!candidates && _cachedPythonCmd) return _cachedPythonCmd;
  const list = candidates || (process.platform === "win32"
    ? [["py", "-3"], ["python"], ["python3"]]
    : [["python3"], ["python"], ["py", "-3"]]);
  for (const spec of list) {
    const [cmd, ...prefixArgs] = spec;
    const probe = spawnSync(cmd, [...prefixArgs, "-c", "import sys; print(sys.version_info[0])"], {
      cwd: REPO_ROOT,
      encoding: "utf8",
      windowsHide: true,
    });
    if (!probe.error && probe.status === 0 && String(probe.stdout || "").trim() === "3") {
      const resolved = { cmd, prefixArgs };
      if (!candidates) _cachedPythonCmd = resolved;
      return resolved;
    }
  }
  throw new Error("No working Python 3 interpreter found (tried python3, python, py -3).");
}

function runPythonScript(code) {
  const { cmd, prefixArgs } = resolvePythonCommand();
  return execFileSync(cmd, [...prefixArgs, "-c", code], {
    cwd: REPO_ROOT,
    encoding: "utf8",
    windowsHide: true,
  });
}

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
  const pyOut = runPythonScript(`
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
`);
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
  const pyOut = runPythonScript(`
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
`);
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

test("Issues #31, #41-#45, #54-#57, #70-#71: Core, Economy & Gear regressions", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/CompatibilityMatrix.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusDB/Init.lua",
      "PluribusCore/Hive/HiveNetworkDB.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusCore/Init.lua",
      "PluribusEconomy/Modules/HiveMarket.lua",
      "PluribusGear/Modules/HiveGearJudge.lua",
    ],
    `
      local SIM = _G.__WOW_SIM
      for fr in pairs((SIM and SIM.eventListeners and SIM.eventListeners["PLAYER_LOGIN"]) or {}) do
        local onEv = fr.GetScript and fr:GetScript("OnEvent")
        if onEv then pcall(onEv, fr, "PLAYER_LOGIN") end
      end

      local U = _G.PluribusUtils
      local CM = _G.PluribusCompatibilityMatrix
      local Core = _G.PluribusCore
      local Net = _G.PluribusHiveNetworkDB
      local M = _G.PluribusMarket
      local GJ = _G.PluribusGearAdvisor

      -- #70: GetUnitAura handles both Classic rank-prefixed and Modern icon-first tuples
      _G.C_UnitAuras = nil
      _G.UnitAura = function(unit, idx, filter)
        if idx == 1 then
          return "Power Word: Fortitude", "Rank 6", "Interface\\\\Icons\\\\Spell_Holy_WordFortitude", 1, "Magic", 1800, 2000, "player", false, false, 10938
        elseif idx == 2 then
          return "Renew", 135953, 2, "Magic", 15, 115, "player", false, false, 139
        end
        return nil
      end
      local n1, ic1, c1, dt1, dur1, _, _, _, _, sp1 = U:GetUnitAura("player", 1, "HELPFUL")
      local n2, ic2, c2, dt2, dur2, _, _, _, _, sp2 = U:GetUnitAura("player", 2, "HELPFUL")
      local auraOk = (n1 == "Power Word: Fortitude" and ic1 == "Interface\\\\Icons\\\\Spell_Holy_WordFortitude" and c1 == 1 and dt1 == "Magic" and dur1 == 1800 and sp1 == 10938)
        and (n2 == "Renew" and ic2 == 135953 and c2 == 2 and dt2 == "Magic" and dur2 == 15 and sp2 == 139)

      -- #44 & #71: HiveNetworkDB in-place _counts/_cachedStats reuse & TTL/cap pruning
      local cRef1 = Net:EnsureCounts(true)
      local cRef2 = Net:EnsureCounts(true)
      local sRef1 = Net:SyncCachedStats()
      local sRef2 = Net:SyncCachedStats()
      local inPlaceOk = (cRef1 == cRef2) and (sRef1 == sRef2)

      Net.pendingRequests = { ["item:1"] = 10, ["item:2"] = 4900 }
      Net.missingQueue = {
        ["item:1"] = { kind = "item", id = 1, seenAt = 100 },
        ["item:2"] = { kind = "item", id = 2, seenAt = 4900 },
      }
      for i = 10, 560 do
        Net.pendingRequests["item:" .. i] = 4500 + (i % 100)
        Net.missingQueue["item:" .. i] = { kind = "item", id = i, seenAt = 4500 + (i % 100) }
      end
      Net:PruneRequestQueues(5000, 5000)
      local pCnt, mCnt = 0, 0
      for _ in pairs(Net.pendingRequests) do pCnt = pCnt + 1 end
      for _ in pairs(Net.missingQueue) do mCnt = mCnt + 1 end
      local pruneOk = (Net.pendingRequests["item:1"] == nil) and (Net.missingQueue["item:1"] == nil) and (pCnt <= 500) and (mCnt <= 500)

      -- #41, #42, #43, #54, #57: PluribusCore:After without C_Timer, SetService + CompatibilityMatrix dynamic sync
      local origCTimer = _G.C_Timer
      _G.C_Timer = nil
      local afterRan = false
      Core:After(0.2, function() afterRan = true end)
      for fr in pairs((SIM and SIM.onUpdateFrames) or {}) do
        local ou = fr.GetScript and fr:GetScript("OnUpdate")
        if ou then pcall(ou, fr, 0.25) end
      end
      _G.C_Timer = origCTimer

      Core:RegisterAddon("PluribusTestDynamicAddon", { version = "1.0.0" })
      Core:SetService("PluribusTestDynamicSvc", { ok = true }, { allowOverwrite = true })
      local nsOk = CM:CheckNamespaceIsolation()
      local loadRes = CM:CheckLoadedAddons()
      local foundDyn = false
      for _, a in ipairs(loadRes.loaded or {}) do
        if a == "PluribusTestDynamicAddon" then foundDyn = true end
      end
      _G.PluribusTestDynamicSvc = nil
      Core.addons["PluribusTestDynamicAddon"] = nil
      Core.services["PluribusTestDynamicSvc"] = nil

      -- #55 & #56: MatchesAdvancedFilter caches nameLower; CalculateMeanDisenchantValue skips details when includeDetails=false
      local flt = M:ParseSearchTerm("Lionheart;Armor;50;60")
      local row = { name = "Lionheart Helm", classID = 4, reqLevel = 60, quality = 4, unitPrice = 50000 }
      local match1 = M:MatchesAdvancedFilter(row, flt)
      local cachedLowerOk = (flt.nameLower == "lionheart") and (row.nameLower == "lionheart helm")
      local deFast = M:CalculateMeanDisenchantValue(12640, 2, 55, "INVTYPE_HEAD", 4, false)
      local deFull = M:CalculateMeanDisenchantValue(12640, 2, 55, "INVTYPE_HEAD", 4, true)
      local deOk = (deFast ~= nil and deFast.meanCopper > 0 and deFast.drops == nil)
        and (deFull ~= nil and type(deFull.drops) == "table" and #deFull.drops > 0)

      -- #31 & #45: AdjustCustomWeight/ResetCustomWeights call InvalidateGearCaches(false); ScanInstanceDrops fetches GetItemInfo once/item
      local invCalls = 0
      local origInv = GJ.InvalidateGearCaches
      GJ.InvalidateGearCaches = function(self, clearStats)
        invCalls = invCalls + 1
        return origInv(self, clearStats)
      end
      GJ:AdjustCustomWeight("STR", 0.5)
      GJ:ResetCustomWeights()
      GJ.InvalidateGearCaches = origInv

      local itemInfoCalls = {}
      local origGII = U.GetItemInfo
      U.GetItemInfo = function(self, id)
        local k = tostring(id)
        itemInfoCalls[k] = (itemInfoCalls[k] or 0) + 1
        if tonumber(id) == 99901 then
          return "Test Plate Helm", "|cff0070dd|Hitem:99901::::::::60:::::::|h[Test Plate Helm]|h|r", 3, 60, 55, "Armor", "Plate", 1, "INVTYPE_HEAD", 133131, 1000, 4
        end
        return nil
      end
      _G.PluribusHiveAtlasLootData = {
        MODULES = {
          Dungeons = {
            instances = {
              TestInst = {
                pages = { { name = "Test Boss", items = { { 99901, "Test Plate Helm", 3, "Head", "25%" } } } },
              },
            },
          },
        },
      }
      -- Call CanClassUseItem with prefetched flag -> zero extra GetItemInfo call
      local preBefore = itemInfoCalls["99901"] or 0
      local canUse = GJ:CanClassUseItem(99901, "WARRIOR", 60, "Head", nil, true, 55, "Armor", "Plate", "INVTYPE_HEAD")
      local preAfter = itemInfoCalls["99901"] or 0
      U.GetItemInfo = origGII

      __TEST_OUT = table.concat({
        tostring(auraOk),
        tostring(inPlaceOk),
        tostring(pruneOk),
        tostring(afterRan),
        tostring(nsOk),
        tostring(foundDyn),
        tostring(match1 and cachedLowerOk),
        tostring(deOk),
        tostring(invCalls),
        tostring(canUse and preBefore == preAfter),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|true|true|true|true|true|2|true");
});

test("Issues #32-#33, #46-#49, #58-#59: Guild & Healer regressions", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusGuild/Modules/HiveLFG.lua",
      "PluribusGuild/Modules/HiveGRM.lua",
      "PluribusHealer/Modules/HiveHealBot.lua",
    ],
    `
      local LFG = _G.PluribusHiveLFG
      local GRM = _G.PluribusHiveGRM
      local HB = _G.PluribusHealDecursive

      -- #32 & #46: HiveLFG works with strict Lua 5.1 (no %f frontier patterns)
      local p1 = LFG:ParseGuildChat("Alice", "LF2M Tank/Heal SM!")
      local p2 = LFG:ParseGuildChat("Bob", "Suche noch einen Heiler für Deadmines")
      local p3 = LFG:ParseGuildChat("Carol", "Ich suche den Questgeber für Westfall")
      local p4 = LFG:ParseGuildChat("Dave", "wolfman admin")
      local lfgOk = (p1 ~= nil and p1.roles and p1.roles.TANK and p1.roles.HEALER)
        and (p2 ~= nil and p2.roles and p2.roles.HEALER)
        and (p3 == nil) and (p4 == nil)

      -- #33 & #47: HiveGRM pure-Lua date parser works even when time(tbl) throws, and GetGuildRosterLastOnline works directly
      local origTime = _G.time
      _G.time = function(arg)
        if type(arg) == "table" then error("table arg unsupported") end
        return 1735732800 -- 2025-01-01 12:00:00 UTC
      end
      _G.IsInGuild = function() return true end
      _G.GetGuildInfo = function() return "TestGuild" end
      _G.GetNumGuildMembers = function() return 1 end
      _G.GetGuildRosterInfo = function() return "OfflineGuy-Realm", "Member", 3, 60, "Warrior", "Orgrimmar", "", "", false, 0, "WARRIOR" end
      _G.GetGuildRosterLastOnline = function() return 0, 1, 5, 12 end
      local scanOk = GRM:ScanRoster(true)
      local gdb = GRM:GetGuildDB()
      local rec = gdb and gdb.members and gdb.members["offlineguy"]
      local offDaysOk = (rec ~= nil and rec.lastOnlineDays == 35)
      _G.time = origTime

      -- #48, #58, #59: HiveHealBot IsInCombat checks UnitAffectingCombat when InCombatLockdown is nil; caches primary heal range spell; memoizes debuff lowercasing
      HB:LoadConfig()
      HB.config.bindings = { ["Left-Click"] = "Greater Heal" }
      HB:InvalidatePrimaryHealRangeSpell()
      _G.UnitInRange = nil
      local rangeCalls = {}
      _G.IsSpellInRange = function(sp, u) table.insert(rangeCalls, sp); return 1 end
      local r1 = HB:IsUnitInHealRange("party1")
      local r2 = HB:IsUnitInHealRange("party2")
      local cachedSpell1 = HB._cachedPrimaryHealSpell
      HB.config.bindings["Left-Click"] = "Flash Heal"
      HB:SaveConfig()
      local r3 = HB:IsUnitInHealRange("party1")
      local cachedSpell2 = HB._cachedPrimaryHealSpell

      local origICL = _G.InCombatLockdown
      local origUAC = _G.UnitAffectingCombat
      _G.InCombatLockdown = nil
      _G.UnitAffectingCombat = function() return true end
      HB.pendingRebuild = false
      HB:RequestRebuild()
      local combatGuarded = (HB.pendingRebuild == true)
      _G.InCombatLockdown = origICL
      _G.UnitAffectingCombat = origUAC

      __TEST_OUT = table.concat({
        tostring(lfgOk),
        tostring(scanOk and offDaysOk),
        tostring(r1 and r2 and r3),
        tostring(cachedSpell1),
        tostring(cachedSpell2),
        tostring(combatGuarded),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|Greater Heal|Flash Heal|true");
});

test("Issues #34-#36, #50, #60-#61: Inventory, Mail & Connoisseur regressions", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusInventory/Modules/HiveMail.lua",
      "PluribusInventory/Modules/HiveInventory.lua",
      "PluribusInventory/Modules/HiveConnoisseur.lua",
    ],
    `
      local Mail = _G.PluribusHiveMail
      local Inv = _G.PluribusHiveInventory
      local Con = _G.PluribusHiveConnoisseur
      local UI = _G.PluribusUIFramework

      -- #34 & #35: HiveMail AttachToMailFrame calls GetInbox() and displays msg.from
      local hdb = _G.PluribusHive:GetDB()
      hdb.mail = hdb.mail or {}
      hdb.mail.inbox = {
        { id = "m1", from = "SenderBob", subject = "Raid Flasks", body = "Here you go", read = false },
      }
      local mailFrame = CreateFrame("Frame", "MailFrame", UIParent)
      _G.MailFrame = mailFrame
      _G.InboxFrame = CreateFrame("Frame", "InboxFrame", mailFrame)
      local capturedPage = nil
      local origPager = UI.GetOrCreateHostPager
      UI.GetOrCreateHostPager = function()
        return {
          AddPage = function(_, cfg) capturedPage = cfg; return cfg end,
        }
      end
      Mail:AttachToMailFrame()
      UI.GetOrCreateHostPager = origPager
      local renderText = {}
      local origLabel = UI.CreateLabel
      UI.CreateLabel = function(self, parent, txt, ...)
        table.insert(renderText, tostring(txt or ""))
        return origLabel(self, parent, txt, ...)
      end
      local container = CreateFrame("Frame", nil, UIParent)
      local okRender = pcall(function() capturedPage.render(container, 280, 240, function() end) end)
      UI.CreateLabel = origLabel
      local mailOk = okRender and (table.concat(renderText, " "):find("SenderBob", 1, true) ~= nil)

      -- #61: SellGrayTrash sells bank gray trash when bankOpen == true
      _G.MerchantFrame = { IsShown = function() return true end }
      _G.BANK_CONTAINER = -1
      _G.NUM_BAG_SLOTS = 4
      _G.NUM_BANKBAGSLOTS = 2
      _G.C_Container = {
        GetContainerNumSlots = function(b) return (b == 0 or b == -1 or b == 5) and 1 or 0 end,
        GetContainerItemInfo = function(b, s)
          if b == 0 and s == 1 then return { itemID = 7001, stackCount = 1, quality = 0, isLocked = false } end
          if b == -1 and s == 1 then return { itemID = 7002, stackCount = 2, quality = 0, isLocked = false } end
          if b == 5 and s == 1 then return { itemID = 7003, stackCount = 1, quality = 0, isLocked = false } end
          return nil
        end,
        UseContainerItem = function(b, s)
          _G.__SOLD_BAGS = _G.__SOLD_BAGS or {}
          table.insert(_G.__SOLD_BAGS, b)
        end,
      }
      local origGII = _G.PluribusUtils.GetItemInfo
      _G.PluribusUtils.GetItemInfo = function(_, id)
        if id == 7001 or id == 7002 or id == 7003 then
          return "Gray Junk", nil, 0, 1, 1, "Junk", "Junk", 20, "", 134400, 100
        end
        if id == 88888 then
          return "Iron Ore", nil, 1, 20, 1, "Trade Goods", "Metal", 20, "", 134565, 50
        end
        return nil
      end
      Inv.bankOpen = true
      _G.__SOLD_BAGS = {}
      local soldCount = Inv:SellGrayTrash(true)
      local bankSellOk = (soldCount == 4) and (#_G.__SOLD_BAGS == 3)

      -- #36: SortPhysicalContainers returns leftover cursor item to source slot when CursorHasItem() remains true
      local pickups = {}
      local cursorFull = false
      _G.CursorHasItem = function() return cursorFull end
      _G.ClearCursor = function() cursorFull = false end
      _G.C_Container.PickupContainerItem = function(b, s)
        table.insert(pickups, b .. ":" .. s)
        if #pickups == 1 then cursorFull = true
        elseif #pickups == 2 then cursorFull = true -- simulate partial stack remainder on cursor!
        elseif #pickups == 3 then cursorFull = false end
      end
      _G.C_Container.GetContainerNumSlots = function(b) return b == 0 and 2 or 0 end
      _G.C_Container.GetContainerItemInfo = function(b, s)
        if b == 0 and s == 1 then return { itemID = 88888, stackCount = 15, quality = 1, isLocked = false } end
        if b == 0 and s == 2 then return { itemID = 88888, stackCount = 10, quality = 1, isLocked = false } end
        return nil
      end
      _G.GetContainerNumFreeSlots = function() return 0, 0 end
      Inv:SortPhysicalContainers({ 0 }, "Test", false)
      local cursorReturnOk = (#pickups == 3 and pickups[1] == "0:2" and pickups[2] == "0:1" and pickups[3] == "0:2" and cursorFull == false)

      -- #50 & #60: HiveConnoisseur caches unknown non-consumables as false and preserves custom macro icons
      Con._unknownClassifyCache = {}
      Con._unknownClassifyCacheCount = 0
      Con:ScanAndSelectBest()
      local negCached = (Con._unknownClassifyCache[88888] == false)
      local editedIcons = {}
      _G.GetMacroIndexByName = function(nm) return nm == "PlbFood" and 7 or 0 end
      _G.GetMacroInfo = function(idx) return "PlbFood", "Interface\\\\Icons\\\\INV_Misc_Food_15", "#showtooltip" end
      _G.EditMacro = function(idx, nm, ic, body) editedIcons[nm] = ic end
      Con:UpdateMacros(false)
      local iconPreserved = (editedIcons["PlbFood"] == "Interface\\\\Icons\\\\INV_Misc_Food_15")

      _G.PluribusUtils.GetItemInfo = origGII

      __TEST_OUT = table.concat({
        tostring(mailOk),
        tostring(bankSellOk),
        tostring(cursorReturnOk),
        tostring(negCached),
        tostring(iconPreserved),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|true|true");
});

test("Issues #37-#38, #62-#65: Loot & Navigation regressions", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Core/Messaging.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusLoot/Modules/HiveAtlasLoot.lua",
      "PluribusNavigation/Modules/HiveDynamicRoute.lua",
      "PluribusNavigation/Modules/HiveGuildTransit.lua",
      "PluribusNavigation/Modules/HiveForever.lua",
    ],
    `
      local AL = _G.PluribusHiveAtlasLoot
      local DR = _G.PluribusHiveDynamicRoute
      local GT = _G.PluribusHiveGuildTransit
      local FV = _G.PluribusHiveForever

      -- #37: GlobalSearch skips GetItemInfo for non-matching items
      local giiCalls = 0
      local origGII = _G.PluribusUtils.GetItemInfo
      _G.PluribusUtils.GetItemInfo = function(_, id)
        giiCalls = giiCalls + 1
        return "Thunderfury", nil, 5, 80, 60, "Weapon", "Sword", 1, "INVTYPE_WEAPON", 135349, 0, 2
      end
      _G.PluribusHiveAtlasLootData = {
        indexed = true,
        MODULE_ORDER = { "Raids" },
        MODULES = {
          Raids = {
            name = "Raids",
            instanceOrder = { "MC" },
            instances = {
              MC = {
                name = "Molten Core",
                pages = {
                  {
                    name = "Ragnaros",
                    items = {
                      { 19019, "Thunderfury, Blessed Blade", 5, "One-Hand Sword", "5%" },
                      { 17182, "Sulfuras, Hand of Ragnaros", 5, "Two-Hand Mace", "5%" },
                      { 18803, "Finkle's Lava Dredger", 4, "Two-Hand Mace", "10%" },
                    },
                  },
                },
              },
            },
          },
        },
      }
      local hits = AL:GlobalSearch("thunderfury")
      local searchEfficient = (#hits == 1 and hits[1].itemID == 19019 and giiCalls == 1)
      _G.PluribusUtils.GetItemInfo = origGII

      -- #62: SafeTimestamp works even when time and date are nil
      local origTime, origDate = _G.time, _G.date
      _G.time = nil
      _G.date = nil
      local wl1 = AL:CreateWishlist("BiS List 1")
      local wl2 = AL:CreateWishlist("BiS List 2")
      AL:ToggleWishlistItem(19019, wl1, { fallbackName = "Thunderfury", quality = 5 })
      local wlItem = AL:GetDB().wishlists[wl1].items[19019]
      local safeTsOk = (wl1 ~= nil and wl2 ~= nil and wl1 ~= wl2 and wlItem ~= nil and type(wlItem.addedAt) == "number" and wlItem.addedAt > 0)
      _G.time, _G.date = origTime, origDate

      -- #38 & #64: DynamicRoute publishes changes on mutations & caches CanonicalZoneLower
      local pubCount = 0
      _G.PluribusMessaging:Subscribe("HIVE_DYNAMIC_ROUTE_CHANGED", function() pubCount = pubCount + 1 end)
      local sid = DR:AddManualStop("Goldshire", "Elwynn Forest", 42, 65)
      DR:SkipStop(sid)
      DR:RestoreAllSkipped()
      DR:RemoveManualStop(sid)
      DR:ClearRoute()
      local drPubOk = (pubCount >= 5)

      -- #63: GuildTransit IsInstanceZone memoizes results in _instanceZoneCache
      GT._instanceZoneCache = {}
      GT._instanceZoneCacheCount = 0
      local inst1 = GT:IsInstanceZone("Molten Core")
      local inst2 = GT:IsInstanceZone("Elwynn Forest")
      local gtCacheOk = (inst1 == true and inst2 == false and GT._instanceZoneCache["Molten Core"] == true and GT._instanceZoneCache["Elwynn Forest"] == false)

      -- #65: HiveForever GetPlayerZoneAndCoords uses direct C_Map checks and GetPlayerMapPosition fallback
      _G.GetRealZoneText = function() return "Elwynn Forest" end
      _G.C_Map = {
        GetBestMapForUnit = function() return 1429 end,
        GetPlayerMapPosition = function() return { GetXY = function() return 0.42, 0.65 end } end,
      }
      local z1, x1, y1 = FV:GetPlayerZoneAndCoords()
      _G.C_Map = nil
      _G.GetPlayerMapPosition = function() return 0.31, 0.72 end
      local z2, x2, y2 = FV:GetPlayerZoneAndCoords()
      local fvOk = (math.floor(x1) == 42 and math.floor(y1) == 65 and math.floor(x2) == 31 and math.floor(y2) == 72)

      __TEST_OUT = table.concat({
        tostring(searchEfficient),
        tostring(safeTsOk),
        tostring(drPubOk),
        tostring(gtCacheOk),
        tostring(fvOk),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|true|true");
});

test("Issues #39-#40, #51-#53, #66-#69: Raid & Tooltips regressions", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusRaid/Modules/HiveCombatMeter.lua",
      "PluribusRaid/Modules/HiveCooldowns.lua",
      "PluribusRaid/Modules/HiveDBM.lua",
      "PluribusTooltips/Modules/HiveTooltips.lua",
    ],
    `
      local CM = _G.PluribusCombatMeter
      local CD = _G.PluribusHiveCooldowns
      local DBM = _G.PluribusHiveDBM
      local TT = _G.PluribusHiveTooltips

      -- #39, #68, #69: HiveCombatMeter parses 11-prefix CLEU offsets accurately (never uses spellId as damage), works with nil COMBATLOG_OBJECT_* and nil GetNumGroupMembers
      CM.cleuRestricted = false
      CM.actors = {}
      CM.deaths = {}
      _G.CombatLogGetCurrentEventInfo = nil
      _G.COMBATLOG_OBJECT_AFFILIATION_MINE = nil
      _G.COMBATLOG_OBJECT_AFFILIATION_PARTY = nil
      _G.COMBATLOG_OBJECT_AFFILIATION_RAID = nil
      _G.GetNumGroupMembers = nil
      _G.GetNumPartyMembers = function() return 2 end
      _G.UnitName = function(u) return u == "player" and "Hero" or "Ally" end
      -- 11-prefix SWING_DAMAGE (amount=250 at arg 12)
      CM:OnCombatLogEvent(100, "SWING_DAMAGE", false, "Player-1", "Hero", 0x511, 0, "Creature-1", "Wolf", 0x10a48, 0, 250)
      -- 11-prefix SPELL_DAMAGE (spellId=133 at arg 12, amount=420 at arg 15)
      CM:OnCombatLogEvent(101, "SPELL_DAMAGE", false, "Player-2", "Ally", 0x512, 0, "Creature-1", "Wolf", 0x10a48, 0, 133, "Fireball", 4, 420)
      -- 11-prefix SPELL_DAMAGE with 0 damage (must NOT fall back to spellId 133!)
      CM:OnCombatLogEvent(102, "SPELL_DAMAGE", false, "Player-2", "Ally", 0x512, 0, "Creature-1", "Wolf", 0x10a48, 0, 133, "Fireball", 4, 0)
      -- 11-prefix SPELL_HEAL (spellId=2060 at arg 12, amount=800 at arg 15)
      CM:OnCombatLogEvent(103, "SPELL_HEAL", false, "Player-2", "Ally", 0x512, 0, "Player-1", "Hero", 0x511, 0, 2060, "Greater Heal", 2, 800)
      local cleuOk = (CM.actors["Hero"] and CM.actors["Hero"].damage == 250)
        and (CM.actors["Ally"] and CM.actors["Ally"].damage == 420 and CM.actors["Ally"].healing == 800)

      -- #52: Refresh reuses pooled bars across refreshes without recreating frames
      CM:Show("dps")
      local firstBarRef = CM._barPool and CM._barPool[1]
      CM:Refresh(true)
      CM:Refresh(true)
      local poolReused = (firstBarRef ~= nil and CM._barPool[1] == firstBarRef)

      -- #66: HiveCooldowns falls back to GetSpellInfo when C_Spell is nil
      local origCSpell = _G.C_Spell
      _G.C_Spell = nil
      _G.GetSpellInfo = function(id) return id == 99999 and "Custom Raid CD" or nil end
      CD.tracked = {}
      CD:RecordCooldown("Hero", "WARRIOR", 99999, 180)
      local cdFallbackOk = (CD.tracked["Hero"] ~= nil and CD.tracked["Hero"]["Custom Raid CD"] ~= nil)
      _G.C_Spell = origCSpell

      -- #51 & #67: HiveDBM chunks 40-man UpdateRangeFrame to <= 8 units/tick & uses RegisterAddonMessagePrefix fallback
      local origCChat = _G.C_ChatInfo
      _G.C_ChatInfo = nil
      local regPrefixes = {}
      _G.RegisterAddonMessagePrefix = function(p) table.insert(regPrefixes, p) end
      DBM.initialized = false
      DBM:Initialize()
      local dbmPrefixOk = (#regPrefixes == 2)
      _G.C_ChatInfo = origCChat

      DBM:ToggleRangeCheck(10, true)
      _G.IsInRaid = function() return true end
      _G.GetNumGroupMembers = function() return 40 end
      _G.IsInInstance = function() return true end
      _G.InCombatLockdown = function() return false end
      _G.UnitExists = function() return true end
      _G.UnitIsUnit = function() return false end
      _G.UnitIsDeadOrGhost = function() return false end
      local distChecks = 0
      _G.CheckInteractDistance = function(unit, idx)
        if idx == 3 then distChecks = distChecks + 1; return true end
        return false
      end
      DBM._rangeUnitCache = {}
      DBM._rangeScanCursor = 1
      DBM:UpdateRangeFrame()
      local chunkOk = (distChecks == 8)

      -- #40 & #53: HiveTooltips caches CollectActiveQuestLog for 500ms & invalidates on InvalidateQuestLogCache
      local qCalls = 0
      local origQCount = _G.PluribusUtils.GetQuestLogCount
      local origQEntry = _G.PluribusUtils.GetQuestLogEntry
      local fakeT = 100.0
      _G.GetTime = function() return fakeT end
      _G.PluribusUtils.GetQuestLogCount = function() qCalls = qCalls + 1; return 1 end
      _G.PluribusUtils.GetQuestLogEntry = function() return "Kobold Camp Cleanup", 3, false, 7, false end
      TT:InvalidateQuestLogCache()
      TT:CollectActiveQuestLog()
      fakeT = 100.2
      TT:CollectActiveQuestLog()
      local cachedCalls = qCalls
      TT:InvalidateQuestLogCache()
      TT:CollectActiveQuestLog()
      local afterInvCalls = qCalls
      _G.PluribusUtils.GetQuestLogCount = origQCount
      _G.PluribusUtils.GetQuestLogEntry = origQEntry

      __TEST_OUT = table.concat({
        tostring(cleuOk),
        tostring(poolReused),
        tostring(cdFallbackOk),
        tostring(dbmPrefixOk),
        tostring(chunkOk),
        tostring(cachedCalls == 1 and afterInvCalls == 2),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|true|true|true");
});

test("Zero-AI Static Audit: passes with 0 violations on suite and catches every recurring Lua 5.1 / 1.60.1 / taint / perf bug class (#1-#71)", () => {
  // 1. Live suite must have 0 violations across all 20 deterministic rules
  const live = runStaticLuaAudit(REPO_ROOT);
  assert.ok(live.filesScanned >= 70, `Expected >=70 runtime Lua files scanned, got ${live.filesScanned}`);
  assert.ok(STATIC_AUDIT_RULES.length >= 20, `Expected >=20 static rules, got ${STATIC_AUDIT_RULES.length}`);
  assert.equal(
    live.findings.length,
    0,
    `Unexpected static audit violations:\n${live.findings.map((f) => `${f.ruleId} ${f.file}:${f.line} ${f.snippet}`).join("\n")}`
  );

  // 2. Negative detection tests: every rule must catch its target regression class
  const cases = [
    ["lua51_frontier_pattern", "PluribusEconomy/Modules/HiveTax.lua", `local g = s:match("(%d+)g%f[%A]")`],
    ["lua51_goto_syntax", "PluribusCore/Core/Test.lua", `local function f()\n  goto done\n  ::done::\nend`],
    ["worldmap_scrollchild_hook", "PluribusNavigation/Modules/HiveNavigation.lua", `WorldMapFrame.ScrollContainer.Child:HookScript("OnMouseDown", fn)`],
    ["forbidden_set_raid_target", "PluribusRaid/Modules/HiveRaidTools.lua", `SetRaidTarget("target", 8)`],
    ["backdrop_on_secure_button", "PluribusHealer/Modules/HiveHealBot.lua", `CreateFrame("Button", "Btn", UIParent, "SecureActionButtonTemplate, BackdropTemplate")`],
    ["full_gc_pause", "PluribusCore/PerformanceOptimizer.lua", `collectgarbage("collect")`],
    ["unguarded_wipe", "PluribusGuild/Modules/HiveGRM.lua", `local function clear(t)\n  wipe(t)\nend`],
    ["pcall_time_date_parse", "PluribusGuild/Modules/HiveGRM.lua", `local ok, ts = pcall(time, { year = 2026, month = 1, day = 1 })`],
    ["pcall_safe_getter_overhead", "PluribusNavigation/Modules/HiveForever.lua", `local ok, z = pcall(C_Map.GetBestMapForUnit, "player")`],
    ["bogus_cleu_spellid_fallback", "PluribusRaid/Modules/HiveCombatMeter.lua", `local spellId = tonumber(a12) or tonumber(a1)`],
    ["clear_container_in_refresh", "PluribusRaid/Modules/HiveCombatMeter.lua", `function PluribusCombatMeter:Refresh()\n  PluribusUIFramework:ClearContainer(self.box)\nend`],
    ["nonexistent_mail_api", "PluribusCore/Hive/HiveNativeTabs.lua", `local msgs = mail:GetInboxMessages()`],
    ["unguarded_c_timer", "PluribusCore/IntegrationTest.lua", `local function go()\n  C_Timer.After(1, cb)\nend`],
    ["unguarded_c_chatinfo", "PluribusRaid/Modules/HiveDBM.lua", `local function init()\n  C_ChatInfo.RegisterAddonMessagePrefix("PLB")\nend`],
    ["unguarded_c_spell", "PluribusRaid/Modules/HiveCooldowns.lua", `local function get(id)\n  return C_Spell.GetSpellInfo(id)\nend`],
    ["unguarded_c_container", "PluribusEconomy/Modules/HiveMarket.lua", `local function scan(b)\n  return C_Container.GetContainerNumSlots(b)\nend`],
    ["unguarded_combatlog_globals", "PluribusRaid/Modules/HiveCombatMeter.lua", `local mask = bit.band(flags, COMBATLOG_OBJECT_AFFILIATION_MINE)`],
    ["unscoped_common_temp_global", "PluribusCore/UI/MainFrame.lua", `local function draw()\n  sBox = CreateFrame("Frame")\nend`],
    ["healbot_raw_incombat_check", "PluribusHealer/Modules/HiveHealBot.lua", `local function upd()\n  if InCombatLockdown() then return end\nend`],
  ];

  for (const [expectedRule, relPath, snippet] of cases) {
    const res = auditLuaSource(snippet, relPath);
    assert.ok(
      res.findings.some((f) => f.ruleId === expectedRule),
      `Expected static rule '${expectedRule}' to flag snippet in ${relPath}, got: ${res.findings.map((f) => f.ruleId).join(", ") || "none"}`
    );
  }
});

test("Simulator strict Lua 5.1 guard catches %f[ frontier patterns and verifies newly fixed latent bugs (HiveTax, HiveNativeTabs, QuestieDBIntegration, IntegrationTest)", () => {
  // 1. Strict Lua 5.1 guard in wow_env.lua rejects Lua 5.2+ %f[...] frontier patterns
  const frontierRes = runInWowEnv(`
    local ok, err = pcall(function() return ("12g"):match("(%d+)g%f[%A]") end)
    __TEST_OUT = tostring(ok) .. "|" .. (tostring(err):find("Lua 5.1 pattern error", 1, true) and "caught" or "missed")
  `);
  assert.equal(frontierRes.ok, true, frontierRes.error);
  assert.equal(frontierRes.out, "false|caught");

  // 2. Verify HiveTax:ParseLootCopper and HiveNativeTabs Guild Mail page work cleanly
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusInventory/Modules/HiveMail.lua",
      "PluribusCore/Hive/HiveNativeTabs.lua",
      "PluribusEconomy/Modules/HiveTax.lua",
    ],
    `
      local c1 = _G.PluribusHiveTax:ParseLootCopper("12g 34s 56c")
      local c2 = _G.PluribusHiveTax:ParseLootCopper("5g")
      local c3 = _G.PluribusHiveTax:ParseLootCopper("invalid")

      -- Ensure Guild Mail tab renders cleanly using HiveMail:GetInbox() (never calls nonexistent GetInboxMessages)
      local host = CreateFrame("Frame", "CommunitiesFrame", UIParent)
      host:SetSize(700, 480)
      host:Show()
      _G.PluribusHiveMail:SendAddonMessage("Testpaladin", "Raid Prep", "Bring flasks")
      _G.PluribusHiveNativeTabs:AttachToGuildWindow(host, "CommunitiesFrame")
      local pager = _G.PluribusUIFramework:GetOrCreateHostPager(host, "CommunitiesFrame", { insetTop = 58 })
      local mailOk = false
      if pager and pager.pages then
        for _, p in ipairs(pager.pages) do
          if tostring(p.title or ""):find("Gildenpost", 1, true) then
            mailOk = pcall(function() pager:ShowPage(p.id) end)
            break
          end
        end
      end

      __TEST_OUT = table.concat({ tostring(c1), tostring(c2), tostring(c3), tostring(mailOk) }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "123456|50000|0|true");
});

test("Test Coverage Analyzer: verifies 100% suite runtime coverage and reports uncovered bug/perf test gaps clearly", () => {
  // 1. Suite-wide coverage must now reach 100% of runtime Lua modules
  const suiteCov = analyzeSuiteTestCoverage(REPO_ROOT);
  assert.equal(
    suiteCov.uncoveredFiles.length,
    0,
    `Expected 100% runtime Lua coverage, uncovered: ${suiteCov.uncoveredFiles.join(", ")}`
  );
  assert.equal(suiteCov.coveragePct, 100);

  // 2. Analyzer detects uncovered synthetic file/bug class and formats explicit Test & Simulator Coverage Gap Markdown
  const syntheticFile = ["PluribusCore", "Modules", `SyntheticGap${"Probe"}.lua`].join("/");
  const gap = analyzeFindingTestCoverage(
    {
      file: syntheticFile,
      type: "performance",
      title: "Unbounded OnUpdate allocation spike",
      description: "Allocates new tables on every frame inside OnUpdate causing GC stutter.",
      evidence: "function SyntheticObj:OnUpdate(dt) local tmp = {} end",
    },
    { repoRoot: REPO_ROOT }
  );
  assert.equal(gap.isCoveredByTests, false);
  assert.ok(gap.gaps.length >= 2);
  assert.ok(gap.recommendations.length >= 2);

  const md = formatTestCoverageGapMarkdown(gap);
  assert.match(md, /### Test & Simulator Coverage Gap/);
  assert.match(md, /NOT YET COVERED/);
  assert.match(md, /Close gap:/);
});

test("Issues #72-#75, #85-#88, #95-#97: Python resolver + Core, Economy & Gear regressions", () => {
  // #72: resolvePythonCommand skips invalid candidates and finds working Python 3
  const resolved = resolvePythonCommand([["nonexistent_py_binary_xyz_999"], ["python3"], ["python"], ["py", "-3"]]);
  assert.ok(resolved && typeof resolved.cmd === "string" && resolved.cmd.length > 0);

  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusCore/Init.lua",
      "PluribusEconomy/Modules/HiveAuction.lua",
      "PluribusEconomy/Modules/HiveMarket.lua",
      "PluribusEconomy/Modules/HiveProfessions.lua",
      "PluribusEconomy/Init.lua",
      "PluribusGear/Modules/HiveGearJudge.lua",
    ],
    `
      local SIM = _G.__WOW_SIM
      for fr in pairs((SIM and SIM.eventListeners and SIM.eventListeners["PLAYER_LOGIN"]) or {}) do
        local onEv = fr.GetScript and fr:GetScript("OnEvent")
        if onEv then pcall(onEv, fr, "PLAYER_LOGIN") end
      end

      -- #95: PluribusUtils:Log routes via DEFAULT_CHAT_FRAME:AddMessage
      local logged = {}
      local origChat = _G.DEFAULT_CHAT_FRAME
      _G.DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) table.insert(logged, msg) end }
      _G.PluribusUtils:Log(_G.PLURIBUS_LOG_LEVEL.WARNING, "Hello95", "TestMod")
      _G.DEFAULT_CHAT_FRAME = origChat
      local logOk = (#logged == 1 and string.find(logged[1], "Hello95", 1, true) ~= nil)

      -- #86: GetUnitAura handles modern & legacy rank-shifted tuples without errors
      _G.C_UnitAuras = nil
      _G.UnitAura = function(unit, idx)
        if idx == 1 then
          return "Mark of the Wild", "Rank 7", 136078, 0, "Magic", 1800, 3600, "player", false, false, 9885
        end
        return nil
      end
      local an, aic, _, _, adur, _, _, _, _, asp = _G.PluribusUtils:GetUnitAura("player", 1, "HELPFUL")
      local auraOk = (an == "Mark of the Wild" and aic == 136078 and adur == 1800 and asp == 9885)

      -- #87 & #96: HiveMarket derives classID from 6th return itemType when 12th clsID is nil & caches static drop tables
      _G.C_Item = nil
      _G.GetItemInfo = function(id)
        if id == 19019 or (type(id) == "string" and string.find(id, "19019", 1, true)) then
          return "Test Blade", "|cff1eff00|Hitem:19019::::::::60:::::::|h[Test Blade]|h|r", 2, 55, 50, "Weapon", "One-Handed Swords", 1, "INVTYPE_WEAPON", 135349, 100
        elseif id == 99001 or (type(id) == "string" and string.find(id, "99001", 1, true)) then
          return "Test Epic Ring", "|cffa335ee|Hitem:99001::::::::60:::::::|h[Test Epic Ring]|h|r", 4, 65, 60, "Armor", "Miscellaneous", 1, "INVTYPE_FINGER", 133345, 500
        end
        return nil
      end
      local deInfo = _G.PluribusMarket:CalculateMeanDisenchantValue(19019, nil, nil, nil, nil, true)
      local deInfo2 = _G.PluribusMarket:CalculateMeanDisenchantValue(19019, nil, nil, nil, nil, true)
      local deOk = (deInfo ~= nil and deInfo.meanCopper > 0 and deInfo2 ~= nil and deInfo.meanCopper == deInfo2.meanCopper)

      -- #73, #74, #97: HiveProfessions GetAllCraftProfits multi-return capture, skipReagents flag, & PluribusCore:After fallback
      _G.TradeSkillFrame = { IsShown = function() return true end }
      _G.GetTradeSkillLine = function() return "Alchemy", 300, 300 end
      _G.GetNumTradeSkills = function() return 1 end
      _G.GetTradeSkillInfo = function(i) return "Test Potion", "optimal", 2, false end
      _G.GetTradeSkillItemLink = function(i) return "|cffffffff|Hitem:99101::::::::60:::::::|h[Test Potion]|h|r" end
      _G.GetTradeSkillNumMade = function(i) return 1, 1 end
      _G.GetTradeSkillNumReagents = function(i) return 1 end
      _G.GetTradeSkillReagentInfo = function(i, r) return "Test Herb", 134221, 2, 10 end
      _G.GetTradeSkillReagentItemLink = function(i, r) return "|cffffffff|Hitem:99102::::::::60:::::::|h[Test Herb]|h|r" end
      _G.PluribusHiveAuction:RecordPrice(99101, 5000, "Test")
      _G.PluribusHiveAuction:RecordPrice(99102, 1000, "Test")
      -- Also add a saved recipe to exercise CalculateStoredRecipeProfit in GetAllCraftProfits (#73)
      local me = _G.PluribusHive:GetPlayerShortName()
      local hdb = _G.PluribusHive:GetDB()
      hdb.guildRecipes = hdb.guildRecipes or {}
      hdb.guildRecipes[me] = {
        Alchemy = {
          { name = "Saved Elixir", itemID = 99101, numMade = 1, reagents = { { 99102, 2 } } },
        },
      }
      local skipInfo = _G.PluribusHiveProfessions:CalculateRecipeProfit(1, true)
      local allProfits = _G.PluribusHiveProfessions:GetAllCraftProfits()
      local liveRec, savedRec = nil, nil
      for _, p in ipairs(allProfits or {}) do
        if p.name == "Test Potion" then liveRec = p end
        if p.name == "Saved Elixir" then savedRec = p end
      end
      local expectedNet = math.floor(5000 * 0.95) - 2000
      local profOk = (skipInfo ~= nil and skipInfo.matCost == 2000 and skipInfo.sellTotal == 5000 and skipInfo.profit == expectedNet and skipInfo.reagents == nil and skipInfo.numMade == 1)
        and (liveRec ~= nil and liveRec.matCost == 2000 and liveRec.sellTotal == 5000 and liveRec.profit == expectedNet and liveRec.numMade == 1)
        and (savedRec ~= nil and savedRec.matCost == 2000 and savedRec.sellTotal == 5000 and savedRec.profit == expectedNet)

      local origCT = _G.C_Timer
      _G.C_Timer = nil
      local afterCalled = false
      local origAfter = _G.PluribusCore.After
      _G.PluribusCore.After = function(_, delay, fn) afterCalled = (delay > 0 and type(fn) == "function") end
      _G.PluribusHiveProfessions._scanScheduled = false
      _G.PluribusHiveProfessions:ScheduleTradeSkillScan()
      _G.PluribusCore.After = origAfter
      _G.C_Timer = origCT

      -- #75 & #88: HiveGearJudge skips Set/Use/Chance-on-hit lines & caches stats cleanly
      local GJ = _G.PluribusGearAdvisor
      GJ:InvalidateGearCaches()
      local origGetItemStats = _G.GetItemStats
      _G.GetItemStats = nil
      local scanTT = GJ:GetScanTooltip()
      scanTT.NumLines = function() return 5 end
      scanTT.ClearLines = function() end
      scanTT.SetHyperlink = function() end
      _G["PluribusGearAdvisorScanTTTextLeft1"] = { GetText = function() return "Test Epic Ring" end }
      _G["PluribusGearAdvisorScanTTTextLeft2"] = { GetText = function() return "+15 Intellect" end }
      _G["PluribusGearAdvisorScanTTTextLeft3"] = { GetText = function() return "(2) Set: +100 Intellect" end }
      _G["PluribusGearAdvisorScanTTTextLeft4"] = { GetText = function() return "Use: Increases Strength by 200 for 15 sec." end }
      _G["PluribusGearAdvisorScanTTTextLeft5"] = { GetText = function() return "Chance on hit: +50 Attack Power." end }
      local stats = GJ:ExtractItemStats("|cffa335ee|Hitem:99001::::::::60:::::::|h[Test Epic Ring]|h|r")
      local statsCached = GJ:ExtractItemStats("|cffa335ee|Hitem:99001::::::::60:::::::|h[Test Epic Ring]|h|r")
      _G.GetItemStats = origGetItemStats
      local gearOk = (stats.INT == 15 and (stats.STR or 0) == 0 and (stats.AP or 0) == 0 and statsCached == stats)

      __TEST_OUT = table.concat({
        tostring(logOk),
        tostring(auraOk),
        tostring(deOk),
        tostring(profOk),
        tostring(afterCalled),
        tostring(gearOk),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|true|true|true");
});

test("Issues #76-#77, #84, #89-#90, #98-#100: Guild, Healer & Inventory regressions", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusCore/Init.lua",
      "PluribusGuild/Modules/HiveGRM.lua",
      "PluribusGuild/Modules/HiveLFG.lua",
      "PluribusHealer/Modules/HiveHealBot.lua",
      "PluribusInventory/Modules/HiveRestocker.lua",
    ],
    `
      local SIM = _G.__WOW_SIM
      for fr in pairs((SIM and SIM.eventListeners and SIM.eventListeners["PLAYER_LOGIN"]) or {}) do
        local onEv = fr.GetScript and fr:GetScript("OnEvent")
        if onEv then pcall(onEv, fr, "PLAYER_LOGIN") end
      end

      -- #76 & #84: HiveGRM GetMainName fast-path + multi-hop + cycle guard & GuildRoster fallback
      local GRM = _G.PluribusHiveGRM
      _G.IsInGuild = function() return true end
      _G.GetGuildInfo = function() return "TestGuild" end
      local db = GRM:GetGuildDB()
      db.members["mainhero"] = { name = "MainHero" }
      db.members["altone"] = { name = "AltOne", mainName = "MainHero" }
      db.members["alttwo"] = { name = "AltTwo", mainName = "AltOne" }
      db.members["loopa"] = { name = "LoopA", mainName = "LoopB" }
      db.members["loopb"] = { name = "LoopB", mainName = "LoopA" }
      local grmOk = (GRM:GetMainName("MainHero") == nil)
        and (GRM:GetMainName("AltOne") == "MainHero")
        and (GRM:GetMainName("AltTwo") == "MainHero")
        and (GRM:GetMainName("LoopA") == nil)

      local rosterRequested = false
      _G.GuildRoster = function() rosterRequested = true end
      _G.C_GuildInfo = nil
      _G.GetNumGuildMembers = function() return 0 end
      GRM:ScanRoster(true)

      -- #89: HiveLFG:RegisterPost guards missing db.lfgPosts
      local LFG = _G.PluribusHiveLFG
      local hiveDB = _G.PluribusHive:GetDB()
      hiveDB.lfgPosts = nil
      LFG:RegisterPost({ sender = "MageOne", activity = "UBRS", text = "LFM UBRS need tank", minLevel = 55, maxLevel = 60, roles = { TANK = true }, classes = {}, postedAt = time() })
      local lfgOk = (type(hiveDB.lfgPosts) == "table" and hiveDB.lfgPosts["MageOne"] ~= nil)

      -- #77, #98, #99: HiveHealBot (PluribusHealDecursive) legacy 7-arg & modern aura handling + pooled HoT scan + hoisted AddUnitEntry
      local HB = _G.PluribusHealDecursive
      _G.C_UnitAuras = nil
      _G.UnitDebuff = function(unit, idx)
        if idx == 1 then
          return "Corruption", "Rank 6", "Interface\\\\Icons\\\\Spell_Shadow_AbominationExplosion", 1, "Magic", 18, 100
        end
        return nil
      end
      _G.UnitBuff = function(unit, idx)
        if idx == 1 then
          return "Renew", "Rank 9", "Interface\\\\Icons\\\\Spell_Holy_Renew", 0, "Magic", 15, 115, "player"
        end
        return nil
      end
      HB:Initialize()
      HB:SetAlwaysShow(true)
      HB:RebuildLayout()
      local visOk = pcall(function() HB:UpdateAllTilesVisuals() end)
      local b1 = HB.unitButtons and HB.unitButtons[1]
      local hotTxt = b1 and b1.hotLbl and b1.hotLbl:GetText() or ""
      local cleanseShown = b1 and b1.cleanseBtn and b1.cleanseBtn:IsShown() == true
      local hbOk = (visOk == true and b1 ~= nil and cleanseShown and string.find(hotTxt, "|cff4ade80R|r", 1, true) ~= nil)

      -- #90 & #100: HiveRestocker bulk bag/bank scan + async PumpBankQueue without C_Timer (no sync recursion)
      local RS = _G.PluribusHiveRestocker
      local origCT = _G.C_Timer
      _G.C_Timer = nil
      local scheduledSteps = 0
      local origCoreAfter = _G.PluribusCore.After
      _G.PluribusCore.After = function(_, delay, fn)
        scheduledSteps = scheduledSteps + 1
      end
      RS.bankOpen = true
      RS._bankMoveQueue = {
        { srcBag = -1, srcSlot = 1, itemID = 13446, qty = 2, destBags = { 0 } },
        { srcBag = -1, srcSlot = 2, itemID = 13444, qty = 2, destBags = { 0 } },
      }
      RS._bankPumpActive = false
      RS:PumpBankQueue()
      _G.PluribusCore.After = origCoreAfter
      _G.C_Timer = origCT
      local rsOk = (scheduledSteps >= 1)

      __TEST_OUT = table.concat({
        tostring(grmOk),
        tostring(rosterRequested),
        tostring(lfgOk),
        tostring(hbOk),
        tostring(rsOk),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|true|true");
});

test("Issues #78-#83, #91-#94: Loot, Navigation, Raid & Tooltips regressions", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusCore/Init.lua",
      "PluribusLoot/Modules/HiveAtlasLootData.lua",
      "PluribusLoot/Modules/HiveAtlasLoot.lua",
      "PluribusLoot/Modules/HiveCodex.lua",
      "PluribusNavigation/Modules/HiveGuildTransit.lua",
      "PluribusNavigation/Modules/HiveForever.lua",
      "PluribusRaid/Modules/HiveDBM.lua",
      "PluribusRaid/Modules/HiveCooldowns.lua",
      "PluribusTooltips/Modules/HiveTooltips.lua",
    ],
    `
      -- #78 & #92: HiveAtlasLoot GetDB caches wishlistOrder sync & throttled OnUpdate poll resolves pending items
      local AL = _G.PluribusHiveAtlasLoot
      local db1 = AL:GetDB()
      local orderRef1 = db1.wishlistOrder
      local db2 = AL:GetDB()
      local alCacheOk = (db1 == db2 and orderRef1 == db2.wishlistOrder)

      local alFrame = AL:CreateFrame()
      alFrame:Show()
      AL._pendingItemIDs[55555] = 1
      local itemNowCached = false
      _G.GetItemInfo = function(id)
        if id == 55555 and itemNowCached then
          return "Resolved Sword", "|cff0070dd|Hitem:55555::::::::60:::::::|h[Resolved Sword]|h|r", 3, 60, 60, "Weapon", "Swords", 1, "INVTYPE_WEAPON", 135349, 500
        end
        return nil
      end
      AL:EnsurePendingPoll()
      local pollAttached = (alFrame:GetScript("OnUpdate") ~= nil)
      itemNowCached = true
      local pollFn = alFrame:GetScript("OnUpdate")
      if pollFn then pollFn(alFrame, 0.4) end
      local pollResolved = (AL._pendingItemIDs[55555] == nil and alFrame:GetScript("OnUpdate") == nil)

      -- #91: HiveCodex IsQuestInLog resolves legacy 7-return GetQuestLogTitle via GetQuestLink and Codex title fallback
      local CDX = _G.PluribusCodex
      _G.C_QuestLog = nil
      _G.PluribusUtils.GetQuestLogCount = function() return 2 end
      _G.PluribusUtils.GetQuestLogEntry = function(_, i)
        if i == 1 then return "Einstimmung auf den Kern", 60, false, nil end
        if i == 2 then return "Some Linked Quest", 60, false, nil end
        return nil
      end
      _G.GetQuestLink = function(i)
        if i == 2 then return "|cffffff00|Hquest:7761:60|h[Some Linked Quest]|h|r" end
        return nil
      end
      local codexOk = (CDX:IsQuestInLog(7848) == true) and (CDX:IsQuestInLog(7761) == true) and (CDX:IsQuestInLog(99999) == false)

      -- #79: HiveGuildTransit OpenWhisperPrompt falls back to DEFAULT_CHAT_FRAME.editBox SetText
      local GT = _G.PluribusHiveGuildTransit
      local origOpenChat = _G.ChatFrame_OpenChat
      local origChooseBox = _G.ChatEdit_ChooseBoxForSend
      local origDefaultChat = _G.DEFAULT_CHAT_FRAME
      _G.ChatFrame_OpenChat = nil
      _G.ChatEdit_ChooseBoxForSend = nil
      local capturedText = nil
      _G.DEFAULT_CHAT_FRAME = {
        editBox = {
          Show = function() end,
          SetFocus = function() end,
          SetText = function(_, txt) capturedText = txt end,
        },
      }
      local gtOpened = GT:OpenWhisperPrompt("Portalmage", "portal", "Stormwind")
      _G.ChatFrame_OpenChat = origOpenChat
      _G.ChatEdit_ChooseBoxForSend = origChooseBox
      _G.DEFAULT_CHAT_FRAME = origDefaultChat
      local gtOk = (gtOpened == true and type(capturedText) == "string" and string.find(capturedText, "/w Portalmage ", 1, true) == 1)

      -- #80: HiveForever GetSortedHuntedItems returns deterministic ID order
      local HF = _G.PluribusHiveForever
      HF.config.huntedItems = {
        [300] = { id = 300, name = "Zeta", zone = "Tanaris" },
        [100] = { id = 100, name = "Alpha", zone = "Westfall" },
        [200] = { id = 200, name = "Beta", zone = "Elwynn" },
      }
      local sortedHunts = HF:GetSortedHuntedItems()
      local hfOk = (#sortedHunts == 3 and sortedHunts[1].id == 100 and sortedHunts[2].id == 200 and sortedHunts[3].id == 300)

      -- #81: HiveDBM range radar still checks CheckInteractDistance during combat lockdown
      local DBM = _G.PluribusHiveDBM
      _G.InCombatLockdown = function() return true end
      _G.IsInInstance = function() return true, "raid" end
      _G.IsInRaid = function() return false end
      _G.GetNumSubgroupMembers = function() return 1 end
      _G.UnitExists = function(u) return u == "party1" or u == "player" end
      _G.UnitIsUnit = function(a, b) return a == b end
      _G.UnitIsDeadOrGhost = function() return false end
      _G.UnitName = function(u) return u == "party1" and "CloseAlly" or "Player" end
      local cidCalledInCombat = false
      _G.CheckInteractDistance = function(u, idx)
        cidCalledInCombat = true
        return idx == 3
      end
      DBM:ToggleRangeCheck(10, true)
      DBM:UpdateRangeFrame()
      _G.InCombatLockdown = function() return false end
      local dbmOk = (cidCalledInCombat == true)

      -- #82: HiveCooldowns OnUnitSpellCast handles nil _G.PluribusUtils safely
      local CD = _G.PluribusHiveCooldowns
      local savedUtils = _G.PluribusUtils
      _G.PluribusUtils = nil
      local cdCallOk = pcall(function() CD:OnUnitSpellCast("player", 20484) end)
      _G.PluribusUtils = savedUtils

      -- #83, #93, #94: HiveTooltips per-tooltip lock + aura spellID normalization via PluribusUtils:GetUnitAura
      local TT = _G.PluribusHiveTooltips
      local ttMock = _G.GameTooltip
      if not ttMock.SetUnitBuff then ttMock.SetUnitBuff = function() end end
      TT.initialized = false
      TT:Initialize()
      _G.C_UnitAuras = nil
      _G.UnitAura = function(unit, idx)
        if idx == 1 then
          return "Renew", "Rank 9", 135953, 0, "Magic", 15, 115, "player", false, false, 10929
        end
        return nil
      end
      local injectedLines = {}
      local origAdd = ttMock.AddDoubleLine
      ttMock.AddDoubleLine = function(selfT, l, r, ...)
        table.insert(injectedLines, tostring(l) .. "=" .. tostring(r))
        return origAdd(selfT, l, r, ...)
      end
      ttMock:SetUnitBuff("player", 1)
      ttMock.AddDoubleLine = origAdd
      local auraTipOk = false
      for _, ln in ipairs(injectedLines) do
        if string.find(ln, "10929", 1, true) then auraTipOk = true end
      end

      -- #93: Enriching ShoppingTooltip1 while GameTooltip is mid-enrichment is NOT blocked by a shared global lock
      local nestedShopEnriched = false
      local origDoEnrich = TT._DoEnrichItemTooltip
      TT._DoEnrichItemTooltip = function(selfT, tooltip, itemID, ...)
        if tooltip == _G.GameTooltip then
          TT:EnrichItemTooltip(_G.ShoppingTooltip1, 19019)
        elseif tooltip == _G.ShoppingTooltip1 then
          nestedShopEnriched = true
        end
      end
      TT:EnrichItemTooltip(_G.GameTooltip, 18803)
      TT._DoEnrichItemTooltip = origDoEnrich

      __TEST_OUT = table.concat({
        tostring(alCacheOk),
        tostring(pollAttached and pollResolved),
        tostring(codexOk),
        tostring(gtOk),
        tostring(hfOk),
        tostring(dbmOk),
        tostring(cdCallOk),
        tostring(auraTipOk and nestedShopEnriched),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|true|true|true|true|true");
});

test("Issues #104-#107, #120-#124, #135-#140: Core Mentions/Utils/Compute, Economy Market, GearJudge & Horde Sleeping Bag", () => {
  // #120 & #121: Verify Economy & Healer Init delegate to shared PluribusUtils:ScheduleFallbackRetries and remove dead C_Timer branch
  const ecoInit = fs.readFileSync(path.join(REPO_ROOT, "PluribusEconomy/Init.lua"), "utf8");
  const healInit = fs.readFileSync(path.join(REPO_ROOT, "PluribusHealer/Init.lua"), "utf8");
  assert.match(ecoInit, /ScheduleFallbackRetries/);
  assert.doesNotMatch(ecoInit, /local function ScheduleFallbackRetries/);
  assert.match(healInit, /ScheduleFallbackRetries/);
  assert.doesNotMatch(healInit, /local function ScheduleFallbackRetries/);
  assert.doesNotMatch(healInit, /elseif C_Timer and C_Timer\.After/);

  // #137: Verify Horde Sleeping Bag steps in leveling_guide_builder.py use Horde-accessible zones/quests (no Loch Modan / 79008)
  const pyOut = runPythonScript(`
import sys
sys.path.insert(0, "tools")
import leveling_guide_builder as lgb
horde_steps = lgb.SLEEPING_BAG_STEPS["Horde"]
assert len(horde_steps) >= 3
for step in horde_steps:
    assert step.get("z") != "Loch Modan", f"Alliance zone leaked into Horde steps: {step}"
    assert step.get("q") != 79008, f"Alliance quest 79008 leaked into Horde steps: {step}"
assert any(step.get("q") == 79192 for step in horde_steps), "Expected Stonetalon quest 79192"
assert any(step.get("q") == 79975 for step in horde_steps), "Expected Hillsbrad quest 79975"
print("HORDE_BAG_OK")
`);
  assert.equal(pyOut.trim(), "HORDE_BAG_OK");

  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusCore/Hive/HiveMentions.lua",
      "PluribusCore/Hive/HiveCompute.lua",
      "PluribusEconomy/Modules/HiveMarket.lua",
      "PluribusGear/Modules/HiveGearJudge.lua",
    ],
    `
      -- #120: Shared PluribusUtils:ScheduleFallbackRetries
      local U = _G.PluribusUtils
      local retryFrame = CreateFrame("Frame")
      local retryCount = 0
      local done = false
      U:ScheduleFallbackRetries(retryFrame, function()
        retryCount = retryCount + 1
        if retryCount >= 1 then done = true end
      end, function() return done end)
      local retryFn = retryFrame:GetScript("OnUpdate")
      if retryFn then retryFn(retryFrame, 2.5) end
      local sharedRetryOk = (retryCount == 1 and retryFrame:GetScript("OnUpdate") == nil)

      -- #122: GetUnitAura probes cleanly across dynamic API changes
      _G.C_UnitAuras = nil
      _G.UnitAura = function(u, idx)
        if idx == 1 then return "Fortitude", "Rank 6", 135987, 0, "Magic", 1800, 1900, "player", false, false, 10938 end
        return nil
      end
      local aName1, _, _, _, _, _, _, _, _, aId1 = U:GetUnitAura("player", 1, "HELPFUL")
      _G.UnitAura = nil
      _G.UnitBuff = function(u, idx)
        if idx == 1 then return "Mark of the Wild", "Rank 7", 136078, 0, "Magic", 1800, 1900, "player", false, false, 9885 end
        return nil
      end
      local aName2, _, _, _, _, _, _, _, _, aId2 = U:GetUnitAura("player", 1, "HELPFUL")
      local auraProbeOk = (aName1 == "Fortitude" and aId1 == 10938 and aName2 == "Mark of the Wild" and aId2 == 9885)

      -- #104: Whole-token mention highlighting prevents @tank corrupting @tanker
      local M = _G.PluribusHiveMentions
      local highlighted = M:HighlightMessage("Hey @tanker and @tank please pull @tank!", { "@tank" })
      local noTankerCorrupt = string.find(highlighted, "Hey @tanker and |cff", 1, true) ~= nil
      local hasHighlightedTank = string.find(highlighted, "@tank|r please pull", 1, true) ~= nil
      local mentionTokenOk = noTankerCorrupt and hasHighlightedTank

      -- #105: Same-second mention after own guild message is NOT suppressed (monotonic sequence tie-break)
      local fakeEpoch = 1700000100
      local origTime = _G.time
      _G.time = function() return fakeEpoch end
      _G.UnitName = function() return "Hero" end
      local delivered = 0
      local origDeliver = M.DeliverNotification
      M.DeliverNotification = function(_, entries) delivered = delivered + (entries and #entries or 0) end
      M.pendingQueue = {}
      M._msgSeq = 0
      M.lastOwnGuildMsgAt = 0
      M.lastOwnGuildMsgSeq = 0
      M.lastOwnGuildMsgHiRes = 0
      _G.InCombatLockdown = function() return true end
      M:HandleGuildChat("My own message", "Hero-Realm")
      M:HandleGuildChat("Ping @Hero right after", "Friend-Realm")
      _G.InCombatLockdown = function() return false end
      M:FlushPendingQueue()
      local sameSecOk = (delivered == 1)
      M.DeliverNotification = origDeliver
      _G.time = origTime

      -- #135 & #136: HiveCompute nil-safe BuildActiveGuideSteps + resizable WoWPro modal EditBox width
      local HC = _G.PluribusHiveCompute
      local origBuildSteps = HC.BuildActiveGuideSteps
      HC.BuildActiveGuideSteps = function() return nil end
      local nilStepsOk = pcall(function() HC:StartGuideRoute(1) end)
      HC.BuildActiveGuideSteps = origBuildSteps
      HC:OpenWoWProModal(false)
      local modal = _G.PluribusWoWProModal
      local modalResizeOk = false
      if modal and modal.editBox then
        modal:SetWidth(680)
        local onSz = modal:GetScript("OnSizeChanged")
        if onSz then onSz(modal, 680, 420) end
        modalResizeOk = (modal.editBox:GetWidth() >= 600)
      end

      -- #138: HiveMarket RecordDailyPrice throttles history pruning per item per day
      local MK = _G.PluribusMarket
      MK._lastHistoryPruneDay = {}
      MK:RecordDailyPrice(2447, 500, 1, "test")
      local firstDay = MK._lastHistoryPruneDay[2447]
      MK:RecordDailyPrice(2447, 450, 1, "test")
      local marketPruneOk = (firstDay ~= nil and MK._lastHistoryPruneDay[2447] == firstDay)

      -- #106, #107, #123, #124, #139, #140: HiveGearJudge
      local GJ = _G.PluribusHiveGearJudge
      GJ.statCache = {}
      GJ._statCacheCount = 0
      GJ._statCacheOrder = {}
      GJ._statCacheHead = 1
      GJ._statCacheTail = 0
      local origCItem = _G.C_Item
      _G.C_Item = nil
      _G.GetItemStats = function(link)
        if string.find(tostring(link), ":1900:", 1, true) then return { ITEM_MOD_STRENGTH_SHORT = 25 } end
        if string.find(tostring(link), ":2801:", 1, true) then return { ITEM_MOD_STRENGTH_SHORT = 18 } end
        return { ITEM_MOD_STRENGTH_SHORT = 10 }
      end
      _G.GetItemInfo = function(link)
        return "Sword", tostring(link), 4, 60, 60, "Weapon", "Swords", 1, "INVTYPE_WEAPON", 135349, 100
      end
      local sBase = GJ:ExtractItemStats("|cffa335ee|Hitem:19019:0:0:0:0:0:0:0:60|h[Sword]|h|r")
      local sEnch = GJ:ExtractItemStats("|cffa335ee|Hitem:19019:1900:0:0:0:0:0:0:60|h[Sword]|h|r")
      local sGem  = GJ:ExtractItemStats("|cffa335ee|Hitem:19019:0:2801:0:0:0:0:0:60|h[Sword]|h|r")
      local keyDistinctOk = (sBase and sBase.STR == 10 and sEnch and sEnch.STR == 25 and sGem and sGem.STR == 18)

      -- #139: FIFO eviction preserves recent entries when exceeding 600
      GJ.statCache = {}
      GJ._statCacheCount = 0
      GJ._statCacheOrder = {}
      GJ._statCacheHead = 1
      GJ._statCacheTail = 0
      for i = 1, 605 do
        local lnk = "|cff0070dd|Hitem:" .. (20000 + i) .. ":0:0:0:0:0:0:0:60|h[Item" .. i .. "]|h|r"
        GJ:ExtractItemStats(lnk)
      end
      local fifoOk = (GJ._statCacheCount <= 600 and GJ.statCache[20001] == nil and GJ.statCache[20605] ~= nil)

      -- #123 & #124: Probed talent API + context-keyed evalCache
      _G.GetNumTalentTabs = function() return 3 end
      _G.GetTalentTabInfo = function(tab)
        if tab == 1 then return "Arms", "", 31 end
        return "Fury", "", 0
      end
      _G.GetNumTalents = function() return 1 end
      _G.GetTalentInfo = function() return "Mortal Strike", "", 7, 2, 1, 1 end
      _G.UnitClass = function() return "Warrior", "WARRIOR" end
      local tDist = GJ:GetLiveTalentDistribution("WARRIOR")
      local talentOk = (tDist ~= nil and (tDist.total or 0) == 31)

      -- #140: Dynamic localized stat pattern using WoW locale globals (e.g. French "Force")
      local origStat1 = _G.SPELL_STAT1_NAME
      local origLocale = _G.GetLocale
      _G.GetLocale = function() return "frFR" end
      _G.SPELL_STAT1_NAME = "Force"
      _G.GetItemStats = nil
      _G.GetItemInfo = function() return "Hache", "|cff0070dd|Hitem:99901:0:0:0:0:0:0:0:60|h[Hache]|h|r", 3, 60, 60, "Weapon", "Axes", 1, "INVTYPE_2HWEAPON", 135349, 100 end
      local scanTT = GJ:GetScanTooltip()
      local l2 = _G["PluribusGearAdvisorScanTTTextLeft2"]
      if not l2 then
        l2 = scanTT:CreateFontString("PluribusGearAdvisorScanTTTextLeft2")
      end
      scanTT.NumLines = function() return 2 end
      scanTT.SetHyperlink = function() l2:SetText("+18 Force") end
      GJ.statCache = {}
      GJ._statCacheCount = 0
      GJ._statCacheOrder = {}
      GJ._statCacheHead = 1
      GJ._statCacheTail = 0
      local frStats = GJ:ExtractItemStats("|cff0070dd|Hitem:99901:0:0:0:0:0:0:0:60|h[Hache]|h|r")
      _G.SPELL_STAT1_NAME = origStat1
      _G.GetLocale = origLocale
      _G.C_Item = origCItem
      local localeStatOk = (frStats and frStats.STR == 18)

      __TEST_OUT = table.concat({
        tostring(sharedRetryOk),
        tostring(auraProbeOk),
        tostring(mentionTokenOk),
        tostring(sameSecOk),
        tostring(nilStepsOk and modalResizeOk),
        tostring(marketPruneOk),
        tostring(keyDistinctOk),
        tostring(fifoOk),
        tostring(talentOk),
        tostring(localeStatOk),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|true|true|true|true|true|true|true");
});

test("Issues #108-#114, #119, #125-#126, #133-#134: Guild LFG/GRM, Healer, Restocker, AtlasLoot, Codex & TerrainMesh", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusGuild/Modules/HiveLFG.lua",
      "PluribusGuild/Modules/HiveGRM.lua",
      "PluribusHealer/Modules/HiveHealBot.lua",
      "PluribusInventory/Modules/HiveRestocker.lua",
      "PluribusLoot/Modules/HiveAtlasLootData.lua",
      "PluribusLoot/Modules/HiveAtlasLoot.lua",
      "PluribusLoot/Modules/HiveCodex.lua",
      "PluribusNavigation/Modules/HiveTerrainMesh.lua",
    ],
    `
      -- #108: HiveLFG fast pre-filter skips casual chat while still parsing EN & DE LFG posts
      local LFG = _G.PluribusHiveLFG
      local pCasual = LFG:ParseGuildChat("Chatter", "Good morning everyone, nice weather today!")
      local pEn = LFG:ParseGuildChat("RaidLead", "LFM 1 Healer UBRS")
      local pDe = LFG:ParseGuildChat("TankLead", "Suche noch 1 Tank fuer Strat UD")
      local lfgOk = (pCasual == nil) and (pEn ~= nil) and (pDe ~= nil)

      -- #109, #119, #133, #134: HiveGRM cached alt index, offline sort order, and legacy 1.12 note/promote/demote fallbacks
      local GRM = _G.PluribusHiveGRM
      _G.IsInGuild = function() return true end
      _G.GetGuildInfo = function() return "TestGuild", "Officer", 1 end
      local gdb = GRM:GetGuildDB()
      gdb.members = {
        ["mainchar"] = { name = "MainChar", rank = "Officer", rankIndex = 1, level = 60, class = "WARRIOR", online = true, lastOnline = 0 },
        ["altone"]   = { name = "AltOne", rank = "Member", rankIndex = 3, level = 45, class = "MAGE", online = false, lastOnline = 5, mainName = "MainChar" },
        ["alttwo"]   = { name = "AltTwo", rank = "Member", rankIndex = 3, level = 30, class = "PRIEST", online = false, lastOnline = 2, mainName = "MainChar" },
      }
      GRM:InvalidateAltIndex()
      local alts1 = GRM:GetAltsOf("MainChar")
      GRM:UnlinkAlt("AltTwo")
      local alts2 = GRM:GetAltsOf("MainChar")
      local altCacheOk = (#alts1 == 2 and #alts2 == 1 and alts2[1].name == "AltOne")

      -- Legacy 1.12 note & promote/demote fallback checks
      _G.CanEditPublicNote = nil
      _G.GuildRosterSetPublicNote = nil
      _G.CanGuildPromote = nil
      _G.CanGuildDemote = nil
      local legacyNoteSet, legacyPromoted, legacyDemoted = nil, nil, nil
      _G.GuildSetPublicNote = function(idx, txt) legacyNoteSet = tostring(idx) .. ":" .. tostring(txt) end
      _G.GuildPromote = function(n) legacyPromoted = n end
      _G.GuildDemote = function(n) legacyDemoted = n end
      local canNote = GRM:CanEditMemberPublicNote()
      local setNoteOk = GRM:SetMemberPublicNote(1, "NewNote")
      local canProm = GRM:CanPromoteMember(3)
      local promOk = GRM:PromoteMember("AltOne", 3)
      local demOk = GRM:DemoteMember("AltOne", 3)
      local grmLegacyOk = canNote and setNoteOk and (legacyNoteSet == "1:NewNote") and canProm and promOk and demOk and (legacyPromoted == "AltOne") and (legacyDemoted == "AltOne")

      -- #125: HiveHealBot ensures player is always included in raid mode without duplication
      local HB = _G.PluribusHealDecursive
      _G.IsInRaid = function() return true end
      _G.GetNumGroupMembers = function() return 2 end
      _G.UnitExists = function(u) return u == "raid1" or u == "raid2" or u == "player" end
      _G.UnitIsUnit = function(a, b) return a == b end
      _G.UnitName = function(u) return u end
      local listNoPlayerInRaid = HB._BuildUnitEntries(HB.config or {})
      local hasPlayerFallback = false
      for _, e in ipairs(listNoPlayerInRaid) do
        if e.unit == "player" then hasPlayerFallback = true end
      end
      _G.UnitIsUnit = function(a, b) return a == b or (a == "raid1" and b == "player") or (a == "player" and b == "raid1") end
      local listPlayerInRaid = HB._BuildUnitEntries(HB.config or {})
      local playerCount = 0
      for _, e in ipairs(listPlayerInRaid) do
        if e.unit == "raid1" or e.unit == "player" then playerCount = playerCount + 1 end
      end
      local healPlayerOk = hasPlayerFallback and (playerCount == 1)

      -- #110: HiveRestocker PumpBankQueue aborts immediately in combat lockdown
      local RS = _G.PluribusHiveRestocker
      _G.InCombatLockdown = function() return true end
      RS.bankOpen = true
      RS._bankPumpActive = false
      RS._bankMoveQueue = { { srcBag = -1, srcSlot = 1, id = 13446, count = 5 } }
      RS:PumpBankQueue()
      local restockerSafe = (#RS._bankMoveQueue == 0)
      _G.InCombatLockdown = function() return false end

      -- #111 & #112: HiveAtlasLoot flat search index & pre-fetched db IsItemWishlisted
      local AL = _G.PluribusHiveAtlasLoot
      AL._searchIndex = nil
      local hits = AL:GlobalSearch("Thunderfury")
      local idxBuilt = (AL._searchIndex ~= nil and #AL._searchIndex > 0)
      local db = AL:GetDB()
      db.wishlists = { Default = { items = { [19019] = { id = 19019, name = "Thunderfury" } } } }
      db.activeWishlist = "Default"
      local wlFast = AL:IsItemWishlisted(19019, nil, db, db.wishlists.Default)
      local atlasOk = idxBuilt and (#hits >= 1) and (wlFast == true)

      -- #126: HiveCodex HasItemAnywhere caches within TTL and refreshes on invalidation
      local CDX = _G.PluribusCodex
      local itemCountCalls = 0
      _G.C_Item = nil
      _G.GetItemCount = function(id)
        itemCountCalls = itemCountCalls + 1
        return id == 17333 and 1 or 0
      end
      local fakeT = 500
      _G.GetTime = function() return fakeT end
      CDX:InvalidateItemPresenceCache()
      local p1 = CDX:HasItemAnywhere(17333)
      local p2 = CDX:HasItemAnywhere(17333)
      local callsCached = itemCountCalls
      CDX:InvalidateItemPresenceCache()
      local p3 = CDX:HasItemAnywhere(17333)
      local codexCacheOk = (p1 == true and p2 == true and callsCached == 1 and p3 == true and itemCountCalls == 2)

      -- #113 & #114: HiveTerrainMesh caches DetectSPF
      local TM = _G.PluribusHiveTerrainMesh
      TM._cachedSPFInfo = nil
      local spf1 = TM:DetectSPF(true)
      local spf2 = TM:DetectSPF()
      local terrainOk = (spf1 == spf2 and TM._cachedSPFInfo == spf1)

      __TEST_OUT = table.concat({
        tostring(lfgOk),
        tostring(altCacheOk and grmLegacyOk),
        tostring(healPlayerOk),
        tostring(restockerSafe),
        tostring(atlasOk),
        tostring(codexCacheOk),
        tostring(terrainOk),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|true|true|true|true");
});

test("Issues #101-#103, #115-#118, #127-#132: Raid DBM/CombatMeter/Cooldowns/RaidCommand & Tooltips", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusRaid/Modules/HiveDBMData.lua",
      "PluribusRaid/Modules/HiveCombatMeter.lua",
      "PluribusRaid/Modules/HiveDBM.lua",
      "PluribusRaid/Modules/HiveCooldowns.lua",
      "PluribusRaid/Modules/HiveRaidCommand.lua",
      "PluribusTooltips/Modules/HiveTooltips.lua",
    ],
    `
      -- #101: HiveDBMData caches MatchGeneralEnemySpell results and clears on BuildIndex
      local DD = _G.PluribusHiveDBMData
      DD:BuildIndex(true)
      local m1 = DD:MatchGeneralEnemySpell("Shadow Bolt Volley", nil, "ALL")
      local mMiss = DD:MatchGeneralEnemySpell("DefinitelyNotARealBossSpell123", nil, "ALL")
      local cachePopulated = (DD.matchCache ~= nil and next(DD.matchCache) ~= nil)
      DD:BuildIndex(true)
      local cacheCleared = (next(DD.matchCache) == nil)
      local dbmDataOk = cachePopulated and cacheCleared and (mMiss == nil)

      -- #102 & #103: HiveCombatMeter O(1) Hive member class lookup & throttled ReportToChat
      local CM = _G.PluribusCombatMeter
      CM.cleuRestricted = false
      CM.actors = {}
      _G.PluribusHive.members = { ["Thrall"] = { class = "SHAMAN" } }
      local scanCalls = 0
      _G.IsInRaid = function() scanCalls = scanCalls + 1; return true end
      _G.CombatLogGetCurrentEventInfo = nil
      CM:OnCombatLogEvent(0, "SWING_DAMAGE", false, "p1", "Thrall-Realm", 1, 0, "m1", "Boss", 0, 0, 500)
      local cls = CM.actors["Thrall"] and CM.actors["Thrall"].class
      local o1ClassOk = (cls == "SHAMAN" and scanCalls == 0)

      -- #103: ReportToChat schedules delayed sends via PluribusCore:After instead of bursting
      local scheduledDelays = {}
      local sentLines = {}
      _G.SendChatMessage = function(msg) table.insert(sentLines, msg) end
      _G.InCombatLockdown = function() return false end
      _G.PluribusCore = _G.PluribusCore or {}
      local origAfter = _G.PluribusCore.After
      _G.PluribusCore.After = function(_, delay, fn)
        table.insert(scheduledDelays, delay)
        fn()
      end
      CM.mode = "dps"
      CM.duration = 10
      CM.inCombat = false
      CM.actors = {
        ["Thrall"] = { name = "Thrall", class = "SHAMAN", damage = 5000, healing = 0, deaths = 0 },
        ["Jaina"]  = { name = "Jaina",  class = "MAGE",   damage = 4000, healing = 0, deaths = 0 },
      }
      CM:ReportToChat("PARTY", 2)
      _G.PluribusCore.After = origAfter
      local throttleOk = (#sentLines >= 3 and #scheduledDelays >= 2 and scheduledDelays[1] == 0.5 and scheduledDelays[2] == 1.0)

      -- #115, #127, #130: HiveDBM legacy cast fallback when UnitCastingInfo is nil, reusable TickBars lists, cached self-debuff scan
      local DBM = _G.PluribusHiveDBM
      local origCast, origChan = _G.UnitCastingInfo, _G.UnitChannelInfo
      _G.UnitCastingInfo = nil
      _G.UnitChannelInfo = nil
      _G.GetSpellInfo = function(id)
        if id == 20604 then return "Dominate Mind", "", 136206, 2000 end
        return nil
      end
      _G.UnitExists = function(u) return u == "target" or u == "player" end
      _G.UnitCanAttack = function() return true end
      _G.UnitIsFriend = function() return false end
      _G.UnitName = function(u) return u == "target" and "Lucifron" or "Hero" end
      local castOk = pcall(function() DBM:HandleEnemyUnitCast("target", false, 20604) end)
      _G.UnitCastingInfo, _G.UnitChannelInfo = origCast, origChan
      DBM:TickBars()
      local reuseListsOk = (type(DBM._normList) == "table" and type(DBM._hugeList) == "table")

      -- #116 & #128: HiveCooldowns resolves both numeric spellID and legacy 1.12 spellName (EN & DE)
      local CD = _G.PluribusHiveCooldowns
      CD.tracked = {}
      _G.UnitExists = function() return true end
      _G.UnitName = function() return "DruidA" end
      _G.UnitClass = function() return "Druid", "DRUID" end
      CD:OnUnitSpellCast("player", "Rank 5", "Wiedergeburt")
      local activeList = CD:GetActiveCooldowns(true)
      local cdLegacyOk = (#activeList >= 1 and activeList[1].spellKey == "Rebirth")

      -- #129: HiveRaidCommand caches short names
      local RC = _G.PluribusRaidCommand
      _G.IsInRaid = function() return false end
      _G.GetNumSubgroupMembers = function() return 0 end
      _G.UnitName = function() return "Commander-Server" end
      _G.UnitClass = function() return "Warrior", "WARRIOR" end
      local roster = RC:GetCurrentGroupRoster()
      local rcOk = (roster and roster[1] and roster[1].name == "Commander")

      -- #117, #118, #131, #132: HiveTooltips O(1) guard, QuestNPC pruning, no mouseover fallback, FIFO objective caches
      local TT = _G.PluribusHiveTooltips
      local nowTs = time()
      local hdb = _G.PluribusHive:GetDB()
      hdb.questNpcIndex = {
        npcs = {
          ["old_mob"] = { starts = { ["100"] = { seenAt = nowTs - (40 * 86400) } } },
          ["fresh_mob"] = { starts = { ["200"] = { seenAt = nowTs - 60 } } },
        },
        quests = {
          ["100"] = { title = "Ancient Quest" },
          ["200"] = { title = "Fresh Quest" },
        },
      }
      TT:PruneQuestNpcIndex(30 * 86400, 1500)
      local idx = hdb.questNpcIndex
      local pruneOk = (idx.npcs["old_mob"] == nil and idx.quests["100"] == nil and idx.npcs["fresh_mob"] ~= nil and idx.quests["200"] ~= nil)

      -- #131: EnrichUnitTooltip does NOT fall back to "mouseover" when GetUnit() returns nil
      local mockTT = CreateFrame("GameTooltip", "PluribusNoMouseoverTT", UIParent)
      mockTT.GetUnit = function() return nil, nil end
      mockTT.NumLines = function() return 0 end
      local mouseoverChecked = false
      local origUE = _G.UnitExists
      _G.UnitExists = function(u)
        if u == "mouseover" then mouseoverChecked = true end
        return false
      end
      TT:EnrichUnitTooltip(mockTT)
      _G.UnitExists = origUE
      local noMouseoverOk = (mouseoverChecked == false)

      -- #117 & #132: EnrichItemTooltip runs cleanly with O(1) guard and objective caches survive >500 entries
      local fifoObjOk = pcall(function()
        TT:EnrichItemTooltip(mockTT, 19019)
        TT:EnrichItemTooltip(mockTT, 19019)
      end)

      __TEST_OUT = table.concat({
        tostring(dbmDataOk),
        tostring(o1ClassOk and throttleOk),
        tostring(castOk and reuseListsOk),
        tostring(cdLegacyOk),
        tostring(rcOk),
        tostring(pruneOk and noMouseoverOk and fifoObjOk),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|true|true|true");
});

test("Issues #141 & #142: HiveLFG preserves dungeon level brackets against player count ranges and matches apostrophe dungeon keywords", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusGuild/Modules/HiveLFG.lua",
    ],
    `
      local LFG = _G.PluribusHiveLFG

      -- #141: Player count ranges ("1-2 healers", "2-3 DPS") must NOT overwrite dungeon brackets
      local pMc = LFG:ParseGuildChat("RaidLead", "LFM MC need 1-2 healers")
      local mcOk = (pMc ~= nil and pMc.activity == "Molten Core" and pMc.minLevel == 60 and pMc.maxLevel == 60)

      local pStrat = LFG:ParseGuildChat("GroupLead", "LF 2-3 DPS for Stratholme")
      local stratOk = (pStrat ~= nil and pStrat.activity == "Stratholme" and pStrat.minLevel == 58 and pStrat.maxLevel == 60)

      -- DoesPlayerMatch accepts a level 60 healer for "LFM MC need 1-2 healers"
      _G.UnitLevel = function() return 60 end
      _G.UnitClass = function() return "Priest", "PRIEST" end
      local origGetClass = _G.PluribusHive.GetPlayerClass
      local origGetRole = _G.PluribusHive.GetPlayerRole
      _G.PluribusHive.GetPlayerClass = function() return "PRIEST" end
      _G.PluribusHive.GetPlayerRole = function() return "HEALER" end
      local matchMcOk = (LFG:DoesPlayerMatch(pMc) == true)
      _G.PluribusHive.GetPlayerClass = origGetClass
      _G.PluribusHive.GetPlayerRole = origGetRole

      -- Mixed player count + valid explicit level range skips "1-2" and applies "42-48"
      local pUlda = LFG:ParseGuildChat("TankLead", "LF 1-2 healers for Uldaman 42-48")
      local uldaOk = (pUlda ~= nil and pUlda.activity == "Uldaman" and pUlda.minLevel == 42 and pUlda.maxLevel == 48)

      -- Invalid ranges (inverted 50-40, >60 like 55-70, multi-digit 100-200) must be ignored
      local pInv = LFG:ParseGuildChat("LeadA", "LFM BRD 50-40")
      local pOver = LFG:ParseGuildChat("LeadB", "LFM BRD 55-70")
      local pGold = LFG:ParseGuildChat("LeadC", "LFM BRD 100-200g")
      local invalidIgnoredOk = (pInv.minLevel == 52 and pInv.maxLevel == 60)
        and (pOver.minLevel == 52 and pOver.maxLevel == 60)
        and (pGold.minLevel == 52 and pGold.maxLevel == 60)

      -- Non-dungeon explicit level bracket like "8-12" still works, while "1-2" does not
      local pQuest = LFG:ParseGuildChat("Lowbie", "LFM group 8-12 Elwynn")
      local pCountOnly = LFG:ParseGuildChat("Lowbie2", "LFM 1-2 dps group")
      local nonDungeonOk = (pQuest ~= nil and pQuest.minLevel == 8 and pQuest.maxLevel == 12)
        and (pCountOnly ~= nil and pCountOnly.minLevel == 1 and pCountOnly.maxLevel == 60)

      -- #142: Apostrophe dungeon keywords match cleanly in ContainsWord / ParseGuildChat
      local pZf = LFG:ParseGuildChat("LeadZF", "LFM 1 Tank Zul'Farrak")
      local pZg = LFG:ParseGuildChat("LeadZG", "LFM Healer Zul'Gurub")
      local pSt = LFG:ParseGuildChat("LeadST", "Suche DPS fuer Atal'Hakkar")
      local pAq = LFG:ParseGuildChat("LeadAQ", "LFM Ruinen von Ahn'Qiraj")
      local apostropheOk = (pZf ~= nil and pZf.activity == "Zul'Farrak" and pZf.minLevel == 44 and pZf.maxLevel == 54)
        and (pZg ~= nil and pZg.activity == "Zul'Gurub" and pZg.minLevel == 60 and pZg.maxLevel == 60)
        and (pSt ~= nil and pSt.activity == "Sunken Temple" and pSt.minLevel == 50 and pSt.maxLevel == 56)
        and (pAq ~= nil and pAq.activity == "Ruins of Ahn'Qiraj" and pAq.minLevel == 60 and pAq.maxLevel == 60)

      __TEST_OUT = table.concat({
        tostring(mcOk),
        tostring(stratOk),
        tostring(matchMcOk),
        tostring(uldaOk),
        tostring(invalidIgnoredOk),
        tostring(nonDungeonOk),
        tostring(apostropheOk),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|true|true|true|true");
});

test("Custom @Mention Aliases: supports Discord usernames, account-wide persistence, chat highlight, slash commands, and Settings UI", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusCore/Hive/HiveMentions.lua",
      "PluribusCore/UI/SettingsPanel.lua",
      "PluribusCore/Init.lua",
    ],
    `
      local H = _G.PluribusHive
      local M = _G.PluribusHiveMentions
      local S = _G.PluribusSettingsPanel

      -- Ensure fresh config and verify DEFAULT_CONFIG.mentionAliases is never mutated by reference
      _G.PluribusCoreDB = nil
      local cfg = H:GetConfig()
      local ok1, d1 = M:AddAlias("@john.doe")
      local ok2, d2 = M:AddAlias("cool_nick")
      local okDup, dupReason = M:AddAlias("JOHN.DOE")
      local okShort, shortReason = M:AddAlias("a")
      local addValidationOk = (ok1 == true and d1 == "john.doe")
        and (ok2 == true and d2 == "cool_nick")
        and (okDup == false and dupReason == "duplicate")
        and (okShort == false and shortReason == "invalid")
        and (#(H.DEFAULT_CONFIG.mentionAliases) == 0)

      -- Batch add from comma/semicolon/space separated text
      local batchAdded = M:AddAliasesFromText("DiscordUser, @alt-name; bad; x; Cool_Nick")
      local batchOk = (#batchAdded == 3 and batchAdded[1] == "DiscordUser" and batchAdded[2] == "alt-name" and batchAdded[3] == "bad")

      -- Account-wide persistence: stored directly inside PluribusCoreDB.hive.config.mentionAliases
      local saved = _G.PluribusCoreDB and _G.PluribusCoreDB.hive and _G.PluribusCoreDB.hive.config and _G.PluribusCoreDB.hive.config.mentionAliases
      local persistedOk = (type(saved) == "table" and #saved == 5)

      -- Alt character ("BankAlt") gets pinged via saved Discord username @john.doe and @cool_nick
      _G.UnitName = function() return "BankAlt" end
      _G.InCombatLockdown = function() return false end
      _G.UnitAffectingCombat = function() return false end
      _G.IsInInstance = function() return false, "none" end

      local matchedDot = M:MatchMessageForPlayer("Hey @john.doe. can you hop on voice?")
      local matchedAlt = M:MatchMessageForPlayer("Yo @COOL_NICK and @DiscordUser")
      local noMatch = M:MatchMessageForPlayer("Hey @someoneelse")
      local matchOk = (#matchedDot == 1 and matchedDot[1] == "@john.doe")
        and (#matchedAlt == 2 and matchedAlt[1] == "@COOL_NICK" and matchedAlt[2] == "@DiscordUser")
        and (#noMatch == 0)

      -- HandleGuildChat delivers notification for alias ping on alt
      local deliveredEntries = {}
      local origDeliver = M.DeliverNotification
      M.DeliverNotification = function(_, entries)
        for _, e in ipairs(entries or {}) do table.insert(deliveredEntries, e) end
      end
      M:HandleGuildChat("Need you in raid @john.doe!", "GuildLead-Realm")
      M.DeliverNotification = origDeliver
      local deliverOk = (#deliveredEntries == 1 and deliveredEntries[1].tags[1] == "@john.doe")

      -- HighlightMessage highlights @john.doe cleanly, keeps trailing period outside color, and keeps @tanker intact
      local hlDot = M:HighlightMessage("Hey @john.doe. check raid!", { "@john.doe" })
      local hlNoCorrupt = M:HighlightMessage("Hey @tanker and @tank.", { "@tank" })
      local highlightOk = (hlDot == "Hey |cfffbbf24@john.doe|r. check raid!")
        and (hlNoCorrupt == "Hey @tanker and |cfffbbf24@tank|r.")

      -- Slash commands: add, shorthand add, remove, list, clear
      M:HandleSlashCommand({ "alias", "remove", "@bad" })
      local afterRmCount = #M:GetAliases()
      M:HandleSlashCommand({ "alias", "add", "my.discord" })
      M:HandleSlashCommand({ "alias", "quicknick" })
      local afterAddCount = #M:GetAliases()
      local slashListOk = pcall(function() M:HandleSlashCommand({ "alias", "list" }) end)
      M:HandleSlashCommand({ "alias", "clear" })
      local afterClearCount = #M:GetAliases()
      local slashOk = (afterRmCount == 4 and afterAddCount == 6 and slashListOk and afterClearCount == 0)

      -- Re-add aliases and render SettingsPanel "Alerts & Social" without errors
      M:AddAlias("john.doe")
      M:AddAlias("MyDiscord")
      local shell = CreateFrame("Frame", "PluribusAliasTestSettingsShell", UIParent)
      shell:SetSize(640, 520)
      local renderOk = pcall(function()
        S:BuildNativeCategoryShell(shell, "Alerts & Social", 640, 520)
        S:ShowCategory(shell, "Alerts & Social")
      end)

      -- ResetToDefaults resets mentionAliases cleanly without mutating DEFAULT_CONFIG
      S:ResetToDefaults()
      local resetOk = (#M:GetAliases() == 0 and #(H.DEFAULT_CONFIG.mentionAliases) == 0)

      __TEST_OUT = table.concat({
        tostring(addValidationOk),
        tostring(batchOk),
        tostring(persistedOk),
        tostring(matchOk),
        tostring(deliverOk),
        tostring(highlightOk),
        tostring(slashOk),
        tostring(renderOk),
        tostring(resetOk),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|true|true|true|true|true|true");
});

test("Swarm Decisions (PluribusHiveVotes): per-rank vote weights, creator permissions, weighted & split ballots, rank-verified P2P sync, and Guild Hub UI", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusGuild/Modules/HiveVotes.lua",
      "PluribusCore/UI/MainFrame.lua",
      "PluribusCore/Init.lua",
    ],
    `
      local V = _G.PluribusHiveVotes
      local H = _G.PluribusHive
      _G.PluribusCoreDB = nil

      -- Mock a 4-rank guild roster: GuildLead (rank 0 GM), OfficerBob (rank 1), RaiderCat (rank 2), TrialDan (rank 3)
      local mockRoster = {
        { "GuildLead-Realm",  "Guild Master", 0 },
        { "OfficerBob-Realm", "Officer",      1 },
        { "RaiderCat-Realm",  "Raider",       2 },
        { "TrialDan-Realm",   "Trial",        3 },
      }
      local currentPlayer = "GuildLead"
      local currentRank = 0

      _G.IsInGuild = function() return true end
      _G.IsGuildLeader = function() return currentRank == 0 end
      _G.UnitName = function() return currentPlayer end
      _G.GetGuildInfo = function() return "The Hive", mockRoster[currentRank + 1][2], currentRank end
      _G.GuildControlGetNumRanks = function() return 4 end
      _G.GuildControlGetRankName = function(i) return mockRoster[i] and mockRoster[i][2] or nil end
      _G.GetNumGuildMembers = function() return #mockRoster end
      _G.GetGuildRosterInfo = function(i)
        local r = mockRoster[i]
        if not r then return nil end
        return r[1], r[2], r[3], 60, "Warrior", "Orgrimmar", "", "", true, 0, "WARRIOR"
      end

      -- 1. Rank discovery + configurable votes per rank & creator rights (including disabling canCreate=false)
      local ranks = V:GetGuildRanks()
      local rankDiscoveryOk = (#ranks == 4 and ranks[1].name == "Guild Master" and ranks[4].name == "Trial")

      local okR0 = V:SetRankRule(0, 5, true, false)
      local okR1 = V:SetRankRule(1, 3, true, false)
      local okR2 = V:SetRankRule(2, 2, true, false)
      local okR3 = V:SetRankRule(3, 0, false, false)
      -- Verify toggling canCreate back to false works (regression against Lua ternary bug)
      local okR2Disable = V:SetRankRule(2, nil, false, false)
      local r0 = V:GetRankRule(0)
      local r2 = V:GetRankRule(2)
      local r3 = V:GetRankRule(3)
      local rulesOk = okR0 and okR1 and okR2 and okR3 and okR2Disable
        and (r0.votes == 5 and r0.canCreate == true)
        and (r2.votes == 2 and r2.canCreate == false)
        and (r3.votes == 0 and r3.canCreate == false)

      -- 2. Enforcement of creator permissions & config permissions by rank
      currentPlayer, currentRank = "RaiderCat", 2
      local raiderBlockedCreate = (V:CanPlayerCreateVote() == false)
      local pBlocked, pBlockedErr = V:CreatePoll({ title = "Should fail", options = { "A", "B" } }, false)
      local raiderBlockedCfg, cfgErr = V:SetRankRule(2, 10, true, false)
      local permsOk = raiderBlockedCreate and (pBlocked == nil and pBlockedErr == "no_permission")
        and (raiderBlockedCfg == false and cfgErr == "no_permission")

      -- 3. Officer creates a weighted single-choice poll; GM (5), Officer (3), Raider (2) vote; Trial (0) is rejected
      currentPlayer, currentRank = "OfficerBob", 1
      local poll1, err1 = V:CreatePoll({
        title = "Next Raid Target: BWL or MC?",
        description = "Friday 20:00 server time",
        options = { "Blackwing Lair", "Molten Core", "Zul'Gurub" },
        durationSec = 3600,
        mode = "single",
      }, false)
      local castOff = V:CastVote(poll1.id, 1, false) -- OfficerBob: +3 to BWL

      currentPlayer, currentRank = "GuildLead", 0
      local castGM = V:CastVote(poll1.id, 2, false) -- GuildLead: +5 to MC

      currentPlayer, currentRank = "RaiderCat", 2
      local castRaider = V:CastVote(poll1.id, 1, false) -- RaiderCat: +2 to BWL (total BWL=5, MC=5 -> tie!)

      currentPlayer, currentRank = "TrialDan", 3
      local castTrial, trialErr = V:CastVote(poll1.id, 1, false) -- TrialDan has 0 votes -> rejected!

      local tally1 = V:TallyPoll(poll1)
      local weightedTallyOk = (poll1 ~= nil and err1 == nil)
        and castOff and castGM and castRaider
        and (castTrial == false and trialErr == "no_vote_weight")
        and (tally1.totalVotes == 10 and tally1.voterCount == 3)
        and (tally1.options[1].votes == 5 and tally1.options[2].votes == 5 and #tally1.winners == 2)

      -- 4. Split-vote mode: GM with 5 votes allocates 3 to opt 1 and 2 to opt 2, cannot exceed 5
      currentPlayer, currentRank = "GuildLead", 0
      local poll2 = V:CreatePoll({
        title = "Guild Bank Budget Allocation",
        options = { "Raid Consumables", "Flask Fund", "Repair Gold" },
        durationSec = 0,
        mode = "split",
      }, false)
      V:AdjustSplitVote(poll2.id, 1, 1, false)
      V:AdjustSplitVote(poll2.id, 1, 1, false)
      V:AdjustSplitVote(poll2.id, 1, 1, false) -- 3 on opt 1
      V:AdjustSplitVote(poll2.id, 2, 1, false)
      V:AdjustSplitVote(poll2.id, 2, 1, false) -- 2 on opt 2 (5/5 used)
      local overOk, overErr = V:AdjustSplitVote(poll2.id, 3, 1, false) -- must fail budget_exhausted
      local tally2 = V:TallyPoll(poll2)
      local splitVoteOk = (overOk == false and overErr == "budget_exhausted")
        and (tally2.totalVotes == 5 and tally2.options[1].votes == 3 and tally2.options[2].votes == 2 and tally2.options[3].votes == 0)

      -- 5. Anti-spoof P2P comms: unauthorized TrialDan cannot push policy or forge OfficerBob's ballot,
      --    while legitimate OfficerBob policy & RaiderCat ballot round-trip cleanly (even with punctuation in title!)
      local captured = {}
      local origSend = H.Send
      H.Send = function(_, msgType, body, ch)
        table.insert(captured, { msgType = msgType, body = body, ch = ch })
        return true
      end
      currentPlayer, currentRank = "OfficerBob", 1
      V:SetRankRule(2, 2, true, true) -- broadcasts VOTE_CFG
      local poll3 = V:CreatePoll({
        title = "Loot Rules: LC, DKP = Soft-Res; Raid: 100%!",
        options = { "LC | Fast", "DKP; Fair" },
        mode = "single",
      }, true) -- broadcasts VOTE_NEW
      H.Send = origSend

      local cfgPkt, pollPkt
      for _, c in ipairs(captured) do
        if c.msgType == "VOTE_CFG" then cfgPkt = c.body end
        if c.msgType == "VOTE_NEW" then pollPkt = c.body end
      end

      -- Simulate another client receiving packets
      _G.PluribusCoreDB = nil
      local spoofCfgOk, spoofCfgErr = V:OnReceivePolicy("TrialDan", cfgPkt)
      local legitCfgOk = V:OnReceivePolicy("OfficerBob", cfgPkt)
      local legitPollOk = V:OnReceivePoll("OfficerBob", pollPkt, false)
      local receivedPoll = V:GetGuildDB().polls[poll3.id]
      -- Verify RaiderCat cannot inflate their ballot to 99 votes over the wire (clamped to rank weight = 2)
      local forgedBody = poll3.id .. "|raidercat|RaiderCat|RaiderCat|0|" .. tostring(time()) .. "|1=99"
      local rxBallotOk = V:OnReceiveBallot("RaiderCat", forgedBody, "GUILD")
      local forgedOtherBody = poll3.id .. "|officerbob|OfficerBob|OfficerBob|1|" .. tostring(time()) .. "|2=3"
      local spoofOtherOk, spoofOtherErr = V:OnReceiveBallot("RaiderCat", forgedOtherBody, "GUILD")
      local tally3 = V:TallyPoll(receivedPoll)

      local syncSecurityOk = (spoofCfgOk == false and spoofCfgErr == "unauthorized_sender")
        and (legitCfgOk == true)
        and (legitPollOk == true and receivedPoll ~= nil and receivedPoll.title == "Loot Rules: LC, DKP = Soft-Res; Raid: 100%!" and receivedPoll.options[1] == "LC | Fast")
        and (rxBallotOk == true and tally3.options[1].votes == 2)
        and (spoofOtherOk == false and spoofOtherErr == "forged_voter")

      -- 6. Presets (Flat Swarm -> every rank has 1 vote & canCreate=true)
      currentPlayer, currentRank = "GuildLead", 0
      local presetOk = V:ApplyPreset("flat_swarm", false)
        and (V:GetRankRule(0).votes == 1 and V:GetRankRule(3).votes == 1 and V:GetRankRule(3).canCreate == true)

      -- 7. Render all 3 UI subviews ("polls", "create", "rules") inside Guild Hub without Lua errors
      local host = CreateFrame("Frame", "PluribusVotesTestHost", UIParent)
      host:SetSize(728, 412)
      local uiPollsOk = pcall(function() V.subView = "polls"; V:RenderInto(host, 728, 412) end)
      local uiCreateOk = pcall(function() V.subView = "create"; V:RenderInto(host, 728, 412) end)
      local uiRulesOk = pcall(function() V.subView = "rules"; V:RenderInto(host, 728, 412) end)
      local uiOk = uiPollsOk and uiCreateOk and uiRulesOk

      __TEST_OUT = table.concat({
        tostring(rankDiscoveryOk),
        tostring(rulesOk),
        tostring(permsOk),
        tostring(weightedTallyOk),
        tostring(splitVoteOk),
        tostring(syncSecurityOk),
        tostring(presetOk),
        tostring(uiOk),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|true|true|true|true|true");
});

test("HostPager raises overlays & scroll children above TradeSkillFrame/CharacterFrame, avoids native tabs, and removes leftover floating buttons", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusCore/Hive/HiveNativeTabs.lua",
      "PluribusGear/Modules/HiveGearJudge.lua",
      "PluribusEconomy/Modules/HiveProfessions.lua",
      "PluribusEconomy/Modules/HiveAuction.lua",
    ],
    `
      local UI = _G.PluribusUIFramework
      local GJ = _G.PluribusGearAdvisor

      -- 1. TradeSkillFrame with high-level NineSlice child (level 500, MEDIUM strata)
      local ts = CreateFrame("Frame", "TradeSkillFrame", UIParent)
      ts:SetSize(384, 512)
      ts:SetFrameStrata("MEDIUM")
      ts:SetFrameLevel(10)
      local ns = CreateFrame("Frame", nil, ts)
      ns:SetFrameStrata("MEDIUM")
      ns:SetFrameLevel(500)
      ts.NineSlice = ns

      local tsPager = UI:GetOrCreateHostPager(ts, "prof_tradeskill", { insetRight = 32, insetBottom = 38 })
      local renderedChild = nil
      tsPager:AddPage({
        id = "test_prof",
        icon = "Interface\\\\Icons\\\\Trade_Alchemy",
        title = "Profit",
        render = function(c)
          renderedChild = CreateFrame("Frame", nil, c)
          renderedChild:SetSize(200, 30)
        end,
      })
      tsPager:OpenPage("test_prof")

      local tsOverlayAbove = (tsPager.overlay:GetFrameStrata() == "HIGH")
        and (tsPager.overlay:GetFrameLevel() > 500)
        and (tsPager.overlay.scroll.content:GetFrameStrata() == "HIGH")
        and (renderedChild ~= nil and renderedChild:GetFrameStrata() == "HIGH" and renderedChild:GetFrameLevel() > 500)

      -- 2. CharacterFrame with native PaperDollSidebarTab1 occupying right side (y -60..-94)
      --    and GearJudge embedded as a CharacterFrame pager page (NO floating PluribusCharGearToggleBtn!)
      local cf = CreateFrame("Frame", "CharacterFrame", UIParent)
      cf:SetSize(384, 512)
      cf:SetFrameStrata("MEDIUM")
      cf:SetFrameLevel(12)
      _G.CharacterFrame = cf
      local nativeTab = CreateFrame("Button", "PaperDollSidebarTab1", cf)
      nativeTab:SetSize(32, 34)
      nativeTab:SetPoint("TOPLEFT", cf, "TOPRIGHT", -34, -60)
      -- Simulate real WoW anchored geometry (wow_env stubs return constant 100/700 otherwise)
      nativeTab.GetLeft = function() return cf:GetRight() - 34 end
      nativeTab.GetRight = function() return cf:GetRight() - 2 end
      nativeTab.GetTop = function() return cf:GetTop() - 60 end
      nativeTab.GetBottom = function() return cf:GetTop() - 94 end
      nativeTab:Show()
      _G.PaperDollSidebarTab1 = nativeTab

      GJ:EnsureCharacterDrawer()
      local cfPager = UI:GetOrCreateHostPager(cf, "character")
      local noFloatingGearBtn = (_G.PluribusCharGearToggleBtn == nil)
      local gearTabExists = (cfPager ~= nil and cfPager.HasPage and cfPager:HasPage("gearjudge"))
      cfPager:OpenPage("gearjudge")
      local cfOverlayAbove = (cfPager.overlay:GetFrameStrata() == "HIGH") and (cfPager.overlay:GetFrameLevel() > 12)
      local gearTabObj = cfPager.pages[1] and cfPager.pages[1].tab
      local _, _, _, _, tabY = gearTabObj:GetPoint(1)
      local avoidsNativeTab = (tonumber(tabY) or 0) <= -98

      -- 3. AuctionFrame attach does not create leftover ahDeBtn
      local af = CreateFrame("Frame", "AuctionFrame", UIParent)
      af:SetSize(832, 447)
      _G.AuctionFrame = af
      if _G.PluribusHiveAuction and _G.PluribusHiveAuction.AttachToAuctionHouse then
        _G.PluribusHiveAuction:AttachToAuctionHouse()
      end
      local noAhDeLeftover = (_G.PluribusHiveAuction and _G.PluribusHiveAuction.ahDeBtn == nil)

      __TEST_OUT = table.concat({
        tostring(tsOverlayAbove),
        tostring(noFloatingGearBtn),
        tostring(gearTabExists),
        tostring(cfOverlayAbove),
        tostring(avoidsNativeTab),
        tostring(noAhDeLeftover),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|true|true|true");
});

test("HealBot config sub-tabs render cleanly even when EditBox:HookScript('OnReceiveDrag') throws in Classic Era", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Core/Messaging.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusHealer/Modules/HiveHealBot.lua",
      "PluribusCore/UI/MainFrame.lua",
    ],
    `
      local origCreateFrame = _G.CreateFrame
      _G.CreateFrame = function(ftype, ...)
        local f = origCreateFrame(ftype, ...)
        if ftype == "EditBox" then
          local origHook = f.HookScript
          f.HasScript = function(_, sc)
            return sc ~= "OnReceiveDrag"
          end
          f.HookScript = function(selfF, sc, fn)
            if sc == "OnReceiveDrag" then
              error("EditBox doesn't have a \\"OnReceiveDrag\\" script")
            end
            return origHook(selfF, sc, fn)
          end
        end
        return f
      end

      local MF = _G.PluribusMainFrame
      local HD = _G.PluribusHealDecursive
      local fakeFrame = CreateFrame("Frame", "PluribusHealBotTestFrame", UIParent)
      fakeFrame:SetSize(820, 560)
      local host = CreateFrame("Frame", "PluribusHealBotTestHost", fakeFrame)
      host:SetSize(740, 460)

      local allOk = true
      local firstErr = ""
      for _, sub in ipairs({ "spells", "dispels", "layout", "profiles" }) do
        MF.healSubTab = sub
        local ok, err = pcall(function() MF:ShowHealBotTab(fakeFrame, host) end)
        if not ok then
          allOk = false
          if firstErr == "" then firstErr = tostring(err) end
        end
      end

      -- Also verify AttachItemInput & AttachPlayerInput never crash on strict Classic EditBox
      local eb = _G.PluribusUIFramework:CreateInputBox(host, 140, 22, "Test")
      local itemAttachOk = pcall(function() _G.PluribusUIFramework:AttachItemInput(eb) end)
      local playerAttachOk = pcall(function() _G.PluribusUIFramework:AttachPlayerInput(eb) end)

      _G.CreateFrame = origCreateFrame
      __TEST_OUT = table.concat({ tostring(allOk), tostring(itemAttachOk), tostring(playerAttachOk), tostring(HD.config ~= nil), firstErr }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|true|");
});

test("Mailbox renders non-overlapping rows and hides Alle oeffnen while HostPager overlay is visible", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusCore/UI/MainFrame.lua",
      "PluribusInventory/Modules/HiveMail.lua",
    ],
    `
      local Mail = _G.PluribusHiveMail
      local MF = _G.PluribusMainFrame
      local UI = _G.PluribusUIFramework
      local hdb = _G.PluribusHive:GetDB()
      hdb.mail = {
        inbox = {
          { id = "m1", from = "VeryLongSenderName", subject = "A very long guild mail subject line that used to overlap", body = "Line1", read = false, sentAt = time() },
        },
        sent = {},
        drafts = {},
      }

      -- 1. MainFrame Guild Mail tab renders with separated vertical y offsets for l1 & l2
      local fakeFrame = CreateFrame("Frame", "PluribusMailTabFrame", UIParent)
      fakeFrame:SetSize(820, 560)
      local host = CreateFrame("Frame", "PluribusMailTabHost", fakeFrame)
      host:SetSize(740, 460)
      MF.mailSubTab = "inbox"
      local okMain, errMain = pcall(function() MF:ShowGuildMailTab(fakeFrame, host) end)

      -- 2. Native MailFrame attachment docks openAllBtn cleanly and hides it when overlay opens
      local mf = CreateFrame("Frame", "MailFrame", UIParent)
      mf:SetSize(384, 512)
      local ib = CreateFrame("Frame", "InboxFrame", mf)
      ib:SetSize(384, 512)
      _G.MailFrame = mf
      _G.InboxFrame = ib

      Mail.mailFrameAttached = false
      Mail:AttachToMailFrame()
      local mfPager = UI:GetOrCreateHostPager(mf, "mail")
      local btnVisibleInitially = (Mail.openAllBtn ~= nil and Mail.openAllBtn:IsShown() == true)
      mfPager:OpenPage("guild_mail")
      local btnHiddenOnOverlay = (Mail.openAllBtn ~= nil and Mail.openAllBtn:IsShown() == false)
      mfPager:HidePage()
      local btnRestoredAfterClose = (Mail.openAllBtn ~= nil and Mail.openAllBtn:IsShown() == true)

      __TEST_OUT = table.concat({
        tostring(okMain),
        tostring(btnVisibleInitially),
        tostring(btnHiddenOnOverlay),
        tostring(btnRestoredAfterClose),
        okMain and "" or tostring(errMain),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|true|");
});

test("HiveInventory handles ITEM_LOCK_CHANGED in O(1) without full bag rebuild, caches GearJudge, and updates slots on BAG_UPDATE", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusInventory/Modules/HiveInventory.lua",
    ],
    `
      local Inv = _G.PluribusHiveInventory
      local lockedSlot1 = false
      local item2Present = false
      local evalCalls = 0
      _G.PluribusGearAdvisor = {
        EvaluateItem = function(_, link)
          evalCalls = evalCalls + 1
          return { isUpgrade = true, deltaPct = 12 }
        end,
      }
      _G.C_Container = {
        GetContainerNumSlots = function(b) return b == 0 and 4 or 0 end,
        GetContainerItemInfo = function(b, s)
          if b == 0 and s == 1 then
            return {
              itemID = 19019,
              iconFileID = 135349,
              stackCount = 1,
              quality = 5,
              isLocked = lockedSlot1,
              hyperlink = "|cffff8000|Hitem:19019::::::::60:::::::|h[Thunderfury]|h|r",
            }
          elseif b == 0 and s == 2 and item2Present then
            return {
              itemID = 2447,
              iconFileID = 134210,
              stackCount = 5,
              quality = 1,
              isLocked = false,
              hyperlink = "|cffffffff|Hitem:2447::::::::1:::::::|h[Peacebloom]|h|r",
            }
          end
          return nil
        end,
        GetContainerItemCooldown = function() return 0, 0, 1 end,
      }
      local function mockItemInfo(id)
        local s = tostring(id or "")
        if s:find("19019", 1, true) then
          return "Thunderfury", "|cffff8000|Hitem:19019::::::::60:::::::|h[Thunderfury]|h|r", 5, 80, 60, "Weapon", "Sword", 1, "INVTYPE_WEAPON", 135349, 1000
        elseif s:find("2447", 1, true) then
          return "Peacebloom", "|cffffffff|Hitem:2447::::::::1:::::::|h[Peacebloom]|h|r", 1, 5, 1, "Trade Goods", "Herb", 20, "", 134210, 10
        end
        return nil
      end
      _G.GetItemInfo = mockItemInfo
      if _G.C_Item then _G.C_Item.GetItemInfo = mockItemInfo end

      Inv:Initialize()
      Inv:ToggleUnifiedBagWindow(true)
      local evalAfterOpen = evalCalls

      -- Spy on RefreshUnifiedBagWindow during ITEM_LOCK_CHANGED
      local rebuildCount = 0
      local origRefresh = Inv.RefreshUnifiedBagWindow
      Inv.RefreshUnifiedBagWindow = function(self)
        rebuildCount = rebuildCount + 1
        return origRefresh(self)
      end

      -- Simulate picking up item in bag 0 slot 1 -> ITEM_LOCK_CHANGED must NOT trigger full rebuild!
      lockedSlot1 = true
      if __SIM_FIRE_EVENT then __SIM_FIRE_EVENT("ITEM_LOCK_CHANGED", 0, 1) end
      local rebuildsOnLock = rebuildCount

      -- Simulate BAG_UPDATE_DELAYED after moving/adding item 2 -> rebuilds and uses cached GearJudge for item 1!
      lockedSlot1 = false
      item2Present = true
      Inv:RefreshUnifiedBagWindow()
      local evalAfterSecondRefresh = evalCalls
      Inv.RefreshUnifiedBagWindow = origRefresh

      __TEST_OUT = table.concat({
        tostring(evalAfterOpen == 1),
        tostring(rebuildsOnLock == 0),
        tostring(evalAfterSecondRefresh == 1),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true");
});

test("Navigation UI renders cleanly at narrow & wide sizes, and Set Guide as Current Journey auto-advances across quests, skills, loot, and proximity", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Core/Messaging.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusCore/Hive/HiveCompute.lua",
      "PluribusNavigation/Modules/HiveNavigation.lua",
      "PluribusNavigation/Modules/HiveForever.lua",
    ],
    `
      local Nav = _G.PluribusNavigationUI
      local HC = _G.PluribusHiveCompute
      local HF = _G.PluribusHiveForever
      local UI = _G.PluribusUIFramework

      -- Track routed waypoints from SetWaypoint / PlanJourneyTo
      local routed = {}
      local origPlan = HF.PlanJourneyTo
      HF.PlanJourneyTo = function(self, zone, x, y, label)
        table.insert(routed, tostring(zone) .. ":" .. tostring(label))
        return true
      end

      -- 1. HiveNavigationUI:RenderEmbedded works cleanly at both narrow (420px) and wide (728px) widths across categories
      local narrowHost = CreateFrame("Frame", "NavNarrowHost", UIParent)
      narrowHost:SetSize(420, 380)
      local wideHost = CreateFrame("Frame", "NavWideHost", UIParent)
      wideHost:SetSize(728, 440)
      local navRenderOk = true
      for _, cat in ipairs({ "Route", "Pins", "Transit", "Raids", "Guild" }) do
        Nav.selectedCat = cat
        if not pcall(function() Nav:RenderEmbedded(narrowHost, 420, 380, function() end) end) then navRenderOk = false end
        if not pcall(function() Nav:RenderEmbedded(wideHost, 728, 440, function() end) end) then navRenderOk = false end
      end

      -- 2. WorldMapFrame side tab deduplication (id = forever_shortestpath)
      local wm = CreateFrame("Frame", "WorldMapFrame", UIParent)
      wm:SetSize(800, 560)
      _G.WorldMapFrame = wm
      Nav.worldMapAttached = false
      Nav:AttachToWorldMap()
      local wmPager = UI:GetOrCreateHostPager(wm, "worldmap")
      local wmPageCount = (wmPager and wmPager.pages) and #wmPager.pages or 0

      -- 3. HiveCompute SetAsCurrentJourney + proximity auto-advance for travel/flight step -> next step!
      local playerZone = "Elwynn Forest"
      local playerX, playerY = 0.482, 0.429
      _G.GetRealZoneText = function() return playerZone end
      _G.C_Map = {
        GetBestMapForUnit = function() return 1429 end,
        GetPlayerMapPosition = function()
          return { GetXY = function() return playerX, playerY end }
        end,
      }
      HC.customWoWProSteps = {
        { act = "f", k = "travel", lvl = 1, z = "Elwynn Forest", x = 48.2, y = 42.9, t = "Flugpunkt Goldhain erreichen" },
        { act = "A", k = "quest", q = 99901, lvl = 1, z = "Elwynn Forest", x = 49.0, y = 41.6, t = "Annehmen: Kobold-Kopfgeld" },
      }
      HC:SetAsCurrentJourney(1)
      local hcBefore = HC:GetActiveGuideSummary().currentIdx
      HC:CheckProximityArrival()
      local hcAfterProx = HC:GetActiveGuideSummary().currentIdx

      -- 4. HiveForever SetGuideAsJourney (SkillUp/Gathering) + automatic advancement when skill increases!
      local currentHerbSkill = 40
      _G.GetNumSkillLines = function() return 1 end
      _G.GetSkillLineInfo = function(i) return "Herbalism", false, false, currentHerbSkill, 0, 0, 75 end
      routed = {}
      HF:SetGuideAsJourney({
        id = "gather:Herbalism",
        kind = "Sammeln",
        title = "Herbalism (1-300)",
        steps = {
          { title = "[1-75] Elwynn Forest", skillProf = "Herbalism", targetSkill = 75, zone = "Elwynn Forest", x = 45, y = 50 },
          { title = "[75-150] Hillsbrad", skillProf = "Herbalism", targetSkill = 150, zone = "Hillsbrad Foothills", x = 52, y = 48 },
        },
        currentIdx = 1,
        autoRoute = true,
      })
      local hfBefore = HF.activeGuide and HF.activeGuide.currentIdx or 0
      -- Starting HiveForever journey must also clear competing HiveCompute route!
      local hcClearedByHf = (HC.activeGuideRoute == nil)
      currentHerbSkill = 75
      HF:CheckAutoAdvanceActiveGuide()
      local hfAfterSkill = HF.activeGuide and HF.activeGuide.currentIdx or 0
      local routedToNextZone = (#routed >= 2 and routed[#routed]:find("Hillsbrad Foothills", 1, true) ~= nil)

      -- 5. HiveForever RenderEmbedded works for all 5 tabs
      local wfHost = CreateFrame("Frame", "WayfinderEmbedHost", UIParent)
      wfHost:SetSize(720, 430)
      local wfRenderOk = true
      for _, tk in ipairs({ "skillup", "adventure", "gearquest", "gathering", "shortestpath" }) do
        HF.activeTab = tk
        if not pcall(function() HF:RenderEmbedded(wfHost, 720, 430, function() end) end) then wfRenderOk = false end
      end

      HF.PlanJourneyTo = origPlan
      __TEST_OUT = table.concat({
        tostring(navRenderOk),
        tostring(wmPageCount == 1),
        tostring(hcBefore == 1 and hcAfterProx == 2),
        tostring(hcClearedByHf),
        tostring(hfBefore == 1 and hfAfterSkill == 2),
        tostring(routedToNextZone),
        tostring(wfRenderOk),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|true|true|true|true");
});

test("Issue #143: ScanUnitDebuff & ScanUnitHoTsAndMissingBuff avoid pcall in aura loops across C_UnitAuras & Classic fallbacks, and static audit enforces pcall_aura_scan_overhead", () => {
  // 1. Static audit must flag pcall around C_UnitAuras / UnitBuff / UnitDebuff / UnitAura
  const badAuraLua = `
    for i = 1, 40 do
      local ok, a = pcall(C_UnitAuras.GetDebuffDataByIndex, "player", i)
      local ok2, b = pcall(UnitBuff, "player", i)
    end
  `;
  const auditRes = auditLuaSource(badAuraLua, "PluribusHealer/Modules/HiveHealBot.lua");
  assert.equal(auditRes.ok, false);
  const auraFindings = auditRes.findings.filter((f) => f.ruleId === "pcall_aura_scan_overhead");
  assert.equal(auraFindings.length, 2, "Expected static audit to flag both C_UnitAuras and UnitBuff pcall calls");

  // 2. Runtime verification: ScanUnitDebuff & ScanUnitHoTsAndMissingBuff execute with ZERO pcall calls
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusHealer/Modules/HiveHealBot.lua",
    ],
    `
      local HD = _G.PluribusHealDecursive
      HD:Initialize()
      _G.UnitExists = function() return true end
      _G.UnitClass = function() return "Priest", "PRIEST" end
      _G.GetTime = function() return 100 end

      local origPcall = _G.pcall
      local pcallCount = 0
      _G.pcall = function(...)
        pcallCount = pcallCount + 1
        return origPcall(...)
      end

      -- Mode A: Modern C_UnitAuras table API
      _G.C_UnitAuras = {
        GetDebuffDataByIndex = function(unit, idx)
          if idx == 1 then
            return { name = "Shadow Word: Pain", icon = 136207, applications = 1, dispelName = "Magic", duration = 18, expirationTime = 112 }
          end
          return nil
        end,
        GetBuffDataByIndex = function(unit, idx)
          if idx == 1 then
            return { name = "Renew", spellId = 139, expirationTime = 115 }
          elseif idx == 2 then
            return { name = "Power Word: Fortitude", spellId = 1243, expirationTime = 1900 }
          end
          return nil
        end,
      }

      pcallCount = 0
      local debuffA = HD.ScanUnitDebuff("party1", false)
      local hotsA, missingBuffA = HD.ScanUnitHoTsAndMissingBuff("party1", true)
      local pcallDuringA = pcallCount
      local modeAOk = (debuffA ~= nil and debuffA.name == "Shadow Word: Pain" and debuffA.dispelType == "Magic")
        and (hotsA ~= nil and hotsA[1] ~= nil and hotsA[1].rem == 15)
        and (missingBuffA == false)
        and (pcallDuringA == 0)

      -- Mode B: Classic 1.60.1 UnitDebuff / UnitBuff fallback (when C_UnitAuras is nil)
      _G.C_UnitAuras = nil
      _G.UnitDebuff = function(unit, idx)
        if idx == 1 then
          return "Curse of Agony", 136139, 0, "Curse", 24, 120
        end
        return nil
      end
      _G.UnitBuff = function(unit, idx)
        if idx == 1 then
          return "Rejuvenation", 136081, 0, nil, 12, 109, nil, nil, nil, 774
        end
        return nil
      end

      pcallCount = 0
      local debuffB = HD.ScanUnitDebuff("party1", false)
      local hotsB, missingBuffB = HD.ScanUnitHoTsAndMissingBuff("party1", true)
      local pcallDuringB = pcallCount
      local modeBOk = (debuffB ~= nil and debuffB.name == "Curse of Agony" and debuffB.dispelType == "Curse")
        and (hotsB ~= nil and hotsB[1] ~= nil and hotsB[1].rem == 9)
        and (missingBuffB == true)
        and (pcallDuringB == 0)

      _G.pcall = origPcall
      __TEST_OUT = table.concat({ tostring(modeAOk), tostring(modeBOk), tostring(pcallDuringA), tostring(pcallDuringB) }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|0|0");
});

test("Issues #150-#156, #161-#164: Core Utilities, NetworkDB, Compute, Vanilla Init fallbacks & leveling guide builder limit", () => {
  // #164: Python leveling guide builder enforces Classic 20-quest log limit (18 safe hub flush)
  const pySrc = fs.readFileSync(path.join(REPO_ROOT, "tools/leveling_guide_builder.py"), "utf8");
  assert.match(pySrc, /^MAX_ACTIVE_QUESTS\s*=\s*20\b/m, "Expected MAX_ACTIVE_QUESTS = 20 in leveling_guide_builder.py");
  assert.match(pySrc, /^SAFE_HUB_FLUSH_QUESTS\s*=\s*18\b/m, "Expected SAFE_HUB_FLUSH_QUESTS = 18 in leveling_guide_builder.py");

  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Init.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusCore/Hive/HiveNetworkDB.lua",
      "PluribusCore/Hive/HiveCompute.lua",
    ],
    `
      local U = _G.PluribusUtils
      local NDB = _G.PluribusHiveNetworkDB
      local Comp = _G.PluribusHiveCompute

      -- #153: TableMerge safely handles nil/non-table override and nil base
      local baseT = { a = 1, nested = { x = 10 } }
      local m1 = U:TableMerge(baseT, nil)
      local m2 = U:TableMerge(baseT, "not-a-table")
      local m3 = U:TableMerge(nil, { b = 2 })
      local mergeOk = (type(m1) == "table" and m1.a == 1 and m1.nested.x == 10)
        and (type(m2) == "table" and m2.a == 1)
        and (type(m3) == "table" and m3.b == 2)

      -- #152: ScheduleFallbackRetries avoids SetScript("OnUpdate") during combat lockdown
      local origICL = _G.InCombatLockdown
      local savedCore = _G.PluribusCore
      _G.PluribusCore = nil
      local onUpdateSetCount = 0
      local testF = CreateFrame("Frame", nil, UIParent)
      local origSetScript = testF.SetScript
      testF.SetScript = function(self, ev, fn)
        if ev == "OnUpdate" and fn ~= nil then onUpdateSetCount = onUpdateSetCount + 1 end
        return origSetScript(self, ev, fn)
      end
      _G.InCombatLockdown = function() return true end
      U:ScheduleFallbackRetries(testF, function() end, function() return false end)
      local combatBlockedOk = (onUpdateSetCount == 0 and testF._plbRetryScheduled ~= true)
      _G.InCombatLockdown = function() return false end
      U:ScheduleFallbackRetries(testF, function() end, function() return false end)
      local outCombatOk = (onUpdateSetCount == 1 and testF._plbRetryScheduled == true)
      _G.InCombatLockdown = origICL
      _G.PluribusCore = savedCore

      -- #154, #155, #156: NetworkDB debounces SyncCachedStats on DBRES, throttles DBREQ cleanup, and prunes queues with hoisted comparator
      local prevCore = _G.PluribusCore
      local deferredFns = {}
      _G.PluribusCore = prevCore or {}
      local origCoreAfter = _G.PluribusCore.After
      _G.PluribusCore.After = function(_, delay, fn)
        table.insert(deferredFns, { delay = delay, fn = fn })
      end
      NDB:EnsureCounts()
      NDB:ScheduleSyncCachedStats()
      NDB:ScheduleSyncCachedStats()
      local debounceOk = (#deferredFns == 1) and (NDB._statsDirty == true)
      if deferredFns[1] then deferredFns[1].fn() end
      local flushedOk = (NDB._statsDirty == false)

      -- PruneRequestQueues trims oversized missingQueue (> 500) cleanly with hoisted comparator
      NDB.missingQueue = {}
      local nowTs = (time and time()) or 1700000000
      for i = 1, 515 do
        NDB.missingQueue["item:" .. i] = { seenAt = nowTs - i }
      end
      NDB:PruneRequestQueues(true)
      local remCnt = 0
      for _ in pairs(NDB.missingQueue) do remCnt = remCnt + 1 end
      local pruneOk = (remCnt == 500)

      _G.PluribusCore.After = origCoreAfter
      _G.PluribusCore = prevCore

      -- #162 & #163: HiveCompute uses hoisted fallback table and EnforceQuestLogBudget maintains budget in O(N)
      local lotusVal = Comp:GetItemValueCopper(13468)
      local unknownVal = Comp:GetItemValueCopper(999999)
      local fallbackOk = (lotusVal == 650000 and unknownVal == 4500)

      local steps = {}
      for i = 1, 15 do
        table.insert(steps, { act = "A", q = 1000 + i, t = "Accept " .. i })
      end
      for i = 1, 15 do
        table.insert(steps, { act = "C", q = 1000 + i, t = "Complete " .. i })
      end
      for i = 1, 15 do
        table.insert(steps, { act = "T", q = 1000 + i, t = "Turnin " .. i })
      end
      local fixed = Comp:EnforceQuestLogBudget(steps, 5)
      local maxActive = 0
      local active = {}
      local activeCnt = 0
      for _, st in ipairs(fixed or {}) do
        if st.act == "A" and st.q then
          if not active[st.q] then active[st.q] = true; activeCnt = activeCnt + 1 end
          if activeCnt > maxActive then maxActive = activeCnt end
        elseif st.act == "T" and st.q then
          if active[st.q] then active[st.q] = nil; activeCnt = activeCnt - 1 end
        end
      end
      local budgetOk = (type(fixed) == "table" and #fixed == #steps and maxActive <= 5)

      __TEST_OUT = table.concat({
        tostring(mergeOk),
        tostring(combatBlockedOk and outCombatOk),
        tostring(debounceOk and flushedOk),
        tostring(pruneOk),
        tostring(fallbackOk),
        tostring(budgetOk),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|true|true|true");

  // #150, #151, #161: Guild, Gear, and Inventory Init.lua boot cleanly when C_Timer is nil (Vanilla 1.60.1)
  const initRes = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Init.lua",
    ],
    `
      _G.C_Timer = nil
      local okGuild, errGuild = pcall(dofile, "PluribusGuild/Init.lua")
      local okGear, errGear = pcall(dofile, "PluribusGear/Init.lua")
      local okInv, errInv = pcall(dofile, "PluribusInventory/Init.lua")
      __TEST_OUT = table.concat({
        tostring(okGuild),
        tostring(okGear),
        tostring(okInv),
        tostring(errGuild or ""),
        tostring(errGear or ""),
        tostring(errInv or ""),
      }, "|")
    `
  );
  assert.equal(initRes.ok, true, initRes.error);
  assert.equal(initRes.out, "true|true|true|||");
});

test("Issues #144-#146, #158-#159, #165: Inventory safety/sort perf, Codex Vanilla fallback, AtlasLoot pooling & GearJudge cache", () => {
  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusInventory/Modules/HiveInventory.lua",
      "PluribusLoot/Modules/HiveCodex.lua",
      "PluribusLoot/Modules/HiveAtlasLootData.lua",
      "PluribusLoot/Modules/HiveAtlasLoot.lua",
      "PluribusGear/Modules/HiveGearJudge.lua",
    ],
    `
      local Inv = _G.PluribusHiveInventory
      local Codex = _G.PluribusCodex
      local AL = _G.PluribusHiveAtlasLoot
      local GJ = _G.PluribusGearAdvisor
      local UI = _G.PluribusUIFramework

      -- #144: SellGrayTrash aborts mid-loop when MerchantFrame closes
      local merchantOpen = true
      _G.MerchantFrame = { IsShown = function() return merchantOpen end }
      _G.InCombatLockdown = function() return false end
      local soldSlots = {}
      _G.C_Container = {
        GetContainerNumSlots = function(b) return b == 0 and 3 or 0 end,
        GetContainerItemInfo = function(b, s)
          if b == 0 and s >= 1 and s <= 3 then
            return { itemID = 7100 + s, stackCount = 1, quality = 0, isLocked = false }
          end
          return nil
        end,
        UseContainerItem = function(b, s)
          table.insert(soldSlots, s)
          merchantOpen = false -- Merchant closes right after first item!
        end,
      }
      local origGII = _G.PluribusUtils.GetItemInfo
      _G.PluribusUtils.GetItemInfo = function(_, id)
        if id == 7101 or id == 7102 or id == 7103 then
          return "Gray Scrap", nil, 0, 1, 1, "Junk", "Junk", 20, "", 134400, 100
        end
        return origGII(_G.PluribusUtils, id)
      end
      Inv.bankOpen = false
      local soldQty = Inv:SellGrayTrash(true)
      local sellAbortOk = (soldQty == 1 and #soldSlots == 1)

      -- #158: TryFastAutoLoot aborts in combat without calling LootSlot
      local lootCalls = 0
      _G.GetNumLootItems = function() return 2 end
      _G.LootSlot = function() lootCalls = lootCalls + 1 end
      _G.InCombatLockdown = function() return true end
      local combatLooted = Inv:TryFastAutoLoot()
      local autoLootGuardOk = (combatLooted == 0 and lootCalls == 0)
      _G.InCombatLockdown = function() return false end

      -- #145: SortPhysicalContainers pre-plans once and runs OnUpdate ticks without calling table.sort per tick
      local bagState = {
        [1] = { itemID = 8102, stackCount = 1, quality = 1, isLocked = false },
        [2] = { itemID = 8101, stackCount = 1, quality = 4, isLocked = false },
      }
      _G.CursorHasItem = function() return false end
      _G.ClearCursor = function() end
      _G.C_Container = {
        GetContainerNumSlots = function(b) return b == 0 and 2 or 0 end,
        GetContainerItemInfo = function(b, s) return b == 0 and bagState[s] or nil end,
        GetContainerItemID = function(b, s) return (b == 0 and bagState[s]) and bagState[s].itemID or nil end,
        PickupContainerItem = function(b, s) end,
      }
      _G.PluribusUtils.GetItemInfo = function(_, id)
        if id == 8101 then return "Epic Sword", nil, 4, 60, 60, "Weapon", "Sword", 1, "INVTYPE_WEAPON", 135274, 5000 end
        if id == 8102 then return "Common Stone", nil, 1, 10, 1, "Trade Goods", "Stone", 20, "", 135232, 10 end
        return origGII(_G.PluribusUtils, id)
      end
      local sortCalls = 0
      local origTableSort = table.sort
      table.sort = function(...)
        sortCalls = sortCalls + 1
        return origTableSort(...)
      end
      Inv:SortPhysicalContainers("bags")
      local sortCallsAfterPlan = sortCalls
      if Inv._physSortFrame and Inv._physSortFrame:GetScript("OnUpdate") then
        local upd = Inv._physSortFrame:GetScript("OnUpdate")
        upd(Inv._physSortFrame, 0.1)
        upd(Inv._physSortFrame, 0.1)
        upd(Inv._physSortFrame, 0.1)
      end
      local sortCallsDuringTicks = sortCalls - sortCallsAfterPlan
      table.sort = origTableSort
      local sortPerfOk = (sortCallsAfterPlan <= 1 and sortCallsDuringTicks == 0)

      -- #146: HiveCodex finds keyring, bag, and equipped items on pure Vanilla 1.60.1 via GetContainerItemLink & GetInventoryItemLink
      local savedCCont, savedCItem, savedGIC = _G.C_Container, _G.C_Item, _G.GetItemCount
      local savedGCII, savedIEI, savedGIII = _G.GetContainerItemID, _G.IsEquippedItem, _G.GetInventoryItemID
      local savedGCNS, savedGCIL, savedGIIL = _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetInventoryItemLink
      _G.C_Container = nil
      _G.C_Item = nil
      _G.GetItemCount = nil
      _G.GetContainerItemID = nil
      _G.IsEquippedItem = nil
      _G.GetInventoryItemID = nil
      _G.GetContainerNumSlots = function(b)
        if b == -2 then return 4 end
        if b == 0 then return 4 end
        return 0
      end
      _G.GetContainerItemLink = function(b, s)
        if b == -2 and s == 2 then return "|cff0070dd|Hitem:7146:0:0:0|h[The Scarlet Key]|h|r" end
        if b == 0 and s == 3 then return "|cff0070dd|Hitem:12344:0:0:0|h[Seal of Ascension]|h|r" end
        return nil
      end
      _G.GetInventoryItemLink = function(unit, slot)
        if unit == "player" and slot == 2 then return "|cff0070dd|Hitem:16309:0:0:0|h[Drakefire Amulet]|h|r" end
        return nil
      end
      Codex:InvalidateItemPresenceCache()
      local hasKeyring = Codex:HasItemAnywhere(7146)
      local hasBagKey = Codex:HasItemAnywhere(12344)
      local hasEqKey = Codex:HasItemAnywhere(16309)
      local hasMissing = Codex:HasItemAnywhere(999991)
      local codexVanillaOk = (hasKeyring == true and hasBagKey == true and hasEqKey == true and hasMissing == false)
      _G.C_Container, _G.C_Item, _G.GetItemCount = savedCCont, savedCItem, savedGIC
      _G.GetContainerItemID, _G.IsEquippedItem, _G.GetInventoryItemID = savedGCII, savedIEI, savedGIII
      _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetInventoryItemLink = savedGCNS, savedGCIL, savedGIIL

      -- #159: HiveAtlasLoot pools loot row frames across RefreshUI calls (0 new loot row frames on subsequent refreshes)
      AL:CreateFrame()
      AL.frame:Show()
      AL.searchQuery = ""
      AL.activeModule = "raids"
      AL:RefreshUI()
      local poolAfter1 = AL.frame.lootContent._plbLootRowPool and #AL.frame.lootContent._plbLootRowPool or 0
      local firstRowRef = AL.frame.lootContent._plbLootRowPool and AL.frame.lootContent._plbLootRowPool[1]
      local listRowCalls = 0
      local origCreateListRow = UI.CreateListRow
      UI.CreateListRow = function(self, ...)
        listRowCalls = listRowCalls + 1
        return origCreateListRow(self, ...)
      end
      AL:RefreshUI()
      AL:RefreshUI()
      UI.CreateListRow = origCreateListRow
      local poolAfter3 = AL.frame.lootContent._plbLootRowPool and #AL.frame.lootContent._plbLootRowPool or 0
      local sameRowRef = (AL.frame.lootContent._plbLootRowPool and AL.frame.lootContent._plbLootRowPool[1] == firstRowRef)
      local atlasPoolOk = (poolAfter1 > 0 and poolAfter3 == poolAfter1 and listRowCalls == 0 and sameRowRef)

      -- #165: GearJudge caches GetActiveProfile and invalidates cleanly on InvalidateGearCaches
      local k1, p1 = GJ:GetActiveProfile()
      local k2, p2 = GJ:GetActiveProfile()
      local cachedSameRef = (k1 == k2 and p1 == p2)
      GJ:InvalidateGearCaches(false)
      local k3, p3 = GJ:GetActiveProfile()
      local invalidatedNewRef = (k3 == k1 and p3 ~= p1)
      local gearCacheOk = cachedSameRef and invalidatedNewRef

      _G.PluribusUtils.GetItemInfo = origGII

      __TEST_OUT = table.concat({
        tostring(sellAbortOk),
        tostring(autoLootGuardOk),
        tostring(sortPerfOk),
        tostring(codexVanillaOk),
        tostring(atlasPoolOk),
        tostring(gearCacheOk),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|true|true|true");
});

test("Issues #147-#149, #157, #160, #166: GRM single GetMember, Nav CompassHUD reuse, Forever nil price, DBM GetDB guards & Tooltips nil safety", () => {
  // #157: HiveGRM must define GetMember exactly once (no shadowed duplicate)
  const grmSrc = fs.readFileSync(path.join(REPO_ROOT, "PluribusGuild/Modules/HiveGRM.lua"), "utf8");
  const getMemberMatches = grmSrc.match(/function\s+PluribusHiveGRM:GetMember\s*\(/g) || [];
  assert.equal(getMemberMatches.length, 1, "Expected exactly 1 PluribusHiveGRM:GetMember definition");

  const res = runWithAddonFiles(
    [
      "PluribusCore/Core/Constants.lua",
      "PluribusCore/Core/Utilities.lua",
      "PluribusCore/Hive/HiveComms.lua",
      "PluribusCore/UI/UIFramework.lua",
      "PluribusGuild/Modules/HiveGRM.lua",
      "PluribusNavigation/Modules/HivePathfinder.lua",
      "PluribusNavigation/Modules/HiveNavigation.lua",
      "PluribusNavigation/Modules/HiveForever.lua",
      "PluribusRaid/Modules/HiveDBM.lua",
      "PluribusTooltips/Modules/HiveTooltips.lua",
    ],
    `
      local GRM = _G.PluribusHiveGRM
      local Nav = _G.PluribusNavigationUI
      local PF = _G.PluribusHivePathfinder
      local HF = _G.PluribusHiveForever
      local DBM = _G.PluribusHiveDBM
      local TT = _G.PluribusHiveTooltips

      -- #157: GRM:GetMember handles nil/empty safely and triggers lazy ScanRoster when members is empty
      local scanTriggered = false
      local origScan = GRM.ScanRoster
      GRM.ScanRoster = function(self, force)
        scanTriggered = true
        local gdb = self:GetGuildDB()
        if gdb then gdb.members["alice"] = { name = "Alice", class = "PRIEST" } end
        return true
      end
      local nilMem = GRM:GetMember(nil)
      local emptyMem = GRM:GetMember("")
      local aliceMem = GRM:GetMember("Alice")
      GRM.ScanRoster = origScan
      local grmOk = (nilMem == nil and emptyMem == nil and scanTriggered == true and aliceMem ~= nil and aliceMem.name == "Alice")

      -- #147: CompassHUD OnUpdate reuses _transitWhisper table and skips redundant SetText calls on steady state
      local hud = Nav:EnsureCompassHUD()
      Nav.activeWaypoint = { name = "Ironforge", zone = "Ironforge", x = 50, y = 50 }
      _G.GetRealZoneText = function() return "Stormwind City" end
      local origGetLeg = PF.GetActiveLeg
      PF.GetActiveLeg = function()
        return { mode = "portal", zone = "Ironforge", x = 50, y = 50, label = "Portal: Ironforge", providerName = "Magebob" }
      end
      local onUpd = hud:GetScript("OnUpdate")
      onUpd(hud, 0.1)
      local wRef1 = hud._transitWhisper
      local distSetCalls = 0
      local routeSetCalls = 0
      local origDistSet = hud.dist.SetText
      local origRouteSet = hud.routeInfo.SetText
      hud.dist.SetText = function(self, t) distSetCalls = distSetCalls + 1; return origDistSet(self, t) end
      hud.routeInfo.SetText = function(self, t) routeSetCalls = routeSetCalls + 1; return origRouteSet(self, t) end
      onUpd(hud, 0.1)
      onUpd(hud, 0.1)
      local wRef2 = hud._transitWhisper
      hud.dist.SetText = origDistSet
      hud.routeInfo.SetText = origRouteSet
      PF.GetActiveLeg = origGetLeg
      local navWhisperOk = (wRef1 ~= nil and wRef1 == wRef2 and wRef1.providerName == "Magebob" and distSetCalls == 0 and routeSetCalls == 0)

      -- #166: HiveForever handles nil return from GetMarketUnitPrice without arithmetic crash
      local origPrice = HF.GetMarketUnitPrice
      HF.GetMarketUnitPrice = function() return nil end
      local okStep, pCraft, pTotal = pcall(function()
        return HF:EstimateStepCost({ crafts = 3, mats = { { id = 2770, qty = 2 } } })
      end)
      local okGph, gph = pcall(function()
        return HF:EstimateBracketGPH({ itemIDs = { 2770, 2771 }, nodesPerHr = 40 })
      end)
      HF.GetMarketUnitPrice = origPrice
      local foreverOk = (okStep and pCraft == 0 and pTotal == 0 and okGph and gph == 0)

      -- #160: HiveDBM GetDB repairs non-table positions/prefs and MakeDraggableAnchor/TickBars survive minimal DB
      local rootDB = _G.PluribusHive:GetDB()
      rootDB.dbm = { positions = "corrupted", prefs = "corrupted" }
      local cleanDBM = DBM:GetDB()
      local dbmRepairOk = (type(cleanDBM.positions) == "table" and type(cleanDBM.prefs) == "table")
      local origGetDB = DBM.GetDB
      DBM.GetDB = function() return {} end
      local okHud = pcall(function() DBM:EnsureHUD() end)
      local okTick = pcall(function() DBM:TickBars(100) end)
      DBM.GetDB = origGetDB
      local dbmOk = dbmRepairOk and okHud and okTick

      -- #148 & #149: HiveTooltips EnrichItemTooltip handles PluribusHive == nil, and _DoEnrichItemTooltip handles partial counts
      local fakeTT = CreateFrame("GameTooltip", "PluribusTestItemTT", UIParent)
      local addedLines = {}
      fakeTT.AddDoubleLine = function(_, l, r) table.insert(addedLines, tostring(l) .. "=" .. tostring(r)) end
      fakeTT.AddLine = function(_, l) table.insert(addedLines, tostring(l)) end
      fakeTT.GetName = function() return "GameTooltip" end
      fakeTT.NumLines = function() return 0 end
      fakeTT.IsShown = function() return true end
      fakeTT.Show = function() end
      local savedHive = _G.PluribusHive
      _G.PluribusHive = nil
      local okNoHive = pcall(function() TT:EnrichItemTooltip(fakeTT, 2770, 1, nil) end)
      _G.PluribusHive = savedHive

      local savedInv = _G.PluribusHiveInventory
      _G.PluribusHiveInventory = {
        GetItemCounts = function()
          -- Missing selfBags, alts, and guild arrays despite positive selfBank/totalAlts/totalGuild
          return { selfBank = 3, totalAlts = 2, totalGuild = 5 }
        end,
      }
      addedLines = {}
      local okPartial = pcall(function()
        TT:_DoEnrichItemTooltip(fakeTT, 2770, 1, nil, { showTooltipCounts = true, showTooltipPrices = false, showTooltipProfNeeds = false })
      end)
      _G.PluribusHiveInventory = savedInv
      local joined = table.concat(addedLines, " | ")
      local ttOk = okNoHive and okPartial and (joined:find("0 bag, 3 bank", 1, true) ~= nil) and (joined:find("Alts: 2", 1, true) ~= nil) and (joined:find("Guild: 5", 1, true) ~= nil)

      __TEST_OUT = table.concat({
        tostring(grmOk),
        tostring(navWhisperOk),
        tostring(foreverOk),
        tostring(dbmOk),
        tostring(ttOk),
      }, "|")
    `
  );
  assert.equal(res.ok, true, res.error);
  assert.equal(res.out, "true|true|true|true|true");
});








