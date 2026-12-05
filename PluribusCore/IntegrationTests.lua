-- Integration Test Suite - Verify all modules load and function

local MODULE_NAME = "IntegrationTests"
local PluribusCore = PluribusCore or {}

PluribusCore.IntegrationTests = {
    test_results = {},
    test_count = 0,
    pass_count = 0,
    fail_count = 0
}

local Tests = PluribusCore.IntegrationTests

function Tests:RegisterTest(name, test_func)
    self.test_results[name] = {
        status = "pending",
        message = "",
        duration = 0
    }
    self.test_count = self.test_count + 1
end

function Tests:RunTest(name, test_func)
    local start_time = GetTime()
    
    local success, result = pcall(test_func)
    local duration = GetTime() - start_time
    
    if success then
        self.test_results[name] = {
            status = "pass",
            message = result or "OK",
            duration = duration
        }
        self.pass_count = self.pass_count + 1
        return true
    else
        self.test_results[name] = {
            status = "fail",
            message = result or "Unknown error",
            duration = duration
        }
        self.fail_count = self.fail_count + 1
        return false
    end
end

function Tests:TestAddonLoads(addon_name)
    return Tests:RunTest("addon_load_" .. addon_name, function()
        if _G[addon_name] then
            return "Addon loaded"
        end
        error("Addon not loaded: " .. addon_name)
    end)
end

function Tests:TestModuleLoads(addon_name, module_name)
    return Tests:RunTest("module_load_" .. addon_name .. "_" .. module_name, function()
        local addon = _G[addon_name]
        if not addon then
            error("Addon not found: " .. addon_name)
        end
        
        if addon[module_name] then
            return "Module loaded"
        end
        error("Module not found: " .. module_name)
    end)
end

function Tests:TestEventSystem()
    return Tests:RunTest("event_system_initialization", function()
        if not PluribusCore.Events then
            error("Event system not initialized")
        end
        
        if not PluribusCore.Events.Register or not PluribusCore.Events.Fire then
            error("Event system missing methods")
        end
        
        return "Event system operational"
    end)
end

function Tests:TestDatabaseSystem()
    return Tests:RunTest("database_system_initialization", function()
        if not PluribusCore.db then
            error("Database not initialized")
        end
        
        return "Database operational"
    end)
end

function Tests:TestSlashCommands()
    return Tests:RunTest("slash_command_registration", function()
        if not PluribusCore.SlashCommand then
            error("Slash command system not found")
        end
        
        if not PluribusCore.SlashCommand.Register then
            error("Slash command Register method missing")
        end
        
        return "Slash command system operational"
    end)
end

function Tests:TestDKPSystem()
    return Tests:RunTest("dkp_system_core", function()
        local dash = _G.PluribusOfficerDashboard
        if not dash or not dash.dkpEngine then
            error("OfficerDashboard DKP engine not loaded")
        end
        return "Built-in DKP/EPGP system operational"
    end)
end

function Tests:TestLootSystem()
    return Tests:RunTest("loot_system_core", function()
        if not _G.PluribusHiveAtlasLoot or not _G.PluribusGearAdvisor then
            error("Loot Vault / GearAdvisor Loot Tracker not loaded")
        end
        return "Loot systems operational"
    end)
end

function Tests:TestHealerSystem()
    return Tests:RunTest("healer_tracking_system", function()
        if not _G.PluribusHealDecursive then
            error("PluribusHealDecursive not loaded")
        end
        return "HealBot & Decursive system operational"
    end)
end

function Tests:TestOfficerDashboard()
    return Tests:RunTest("officer_dashboard_module", function()
        if not _G.PluribusOfficerDashboard then
            error("Officer dashboard not loaded")
        end
        if not _G.PluribusOfficerDashboard.Show or not _G.PluribusOfficerDashboard.SwitchTab then
            error("Officer dashboard missing methods")
        end
        return "Officer dashboard operational"
    end)
end

function Tests:TestNavigationSystem()
    return Tests:RunTest("navigation_pathfinder_module", function()
        if not _G.PluribusNavigationUI or not _G.PluribusHivePathfinder or not _G.PluribusHiveTerrainMesh then
            error("Navigation / Pathfinder / TerrainMesh not loaded")
        end
        return "Navigation & Pathfinder operational"
    end)
end

function Tests:TestCombatMeter()
    return Tests:RunTest("combat_meter_module", function()
        if not _G.PluribusCombatMeter then
            error("Combat Meter not loaded")
        end
        return "Combat Meter operational"
    end)
end

function Tests:TestRaidAndBossMods()
    return Tests:RunTest("raid_dbm_module", function()
        if not _G.PluribusHiveDBM or not _G.PluribusRaidCommand then
            error("HiveDBM / RaidCommand not loaded")
        end
        return "Boss Mods & Raid Command operational"
    end)
end

function Tests:TestSuiteValidator()
    return Tests:RunTest("suite_validator_module", function()
        if not PluribusCore.SuiteValidator then
            error("Suite Validator not loaded")
        end
        if not PluribusCore.SuiteValidator.RunAllTests then
            error("Suite Validator missing RunAllTests method")
        end
        return "Suite Validator operational"
    end)
end

function Tests:RunAllIntegrationTests()
    print("|cff00ccffRunning Unified PluribusCore Integration Test Suite...|r")
    print(string.rep("=", 60))
    
    self.test_count = 0
    self.pass_count = 0
    self.fail_count = 0
    self.test_results = {}
    
    self:TestAddonLoads("PluribusCore")
    self:TestAddonLoads("PluribusHive")
    self:TestDKPSystem()
    self:TestLootSystem()
    self:TestHealerSystem()
    self:TestOfficerDashboard()
    self:TestNavigationSystem()
    self:TestCombatMeter()
    self:TestRaidAndBossMods()
    self:TestSuiteValidator()
    
    -- Print results
    print("")
    for test_name, result in pairs(self.test_results) do
        local status_color = result.status == "pass" and "|cff00ff00[OK]|r" or "|cffff0000[X]|r"
        local duration_str = string.format("%.3fs", result.duration)
        
        print(string.format(
            "%s %-40s [%s]",
            status_color,
            test_name,
            duration_str
        ))
        
        if result.status == "fail" then
            print(string.format("  Error: %s", result.message))
        end
    end
    
    print("")
    print(string.rep("=", 60))
    print(string.format(
        "|cff00ff00%d passed|r, |cffff0000%d failed|r out of %d tests",
        self.pass_count,
        self.fail_count,
        self.test_count
    ))
    
    if self.fail_count == 0 then
        print("|cff00ff00[OK] All integration tests passed!|r")
        return true
    else
        print("|cffff0000[X] Some tests failed. Check above for details.|r")
        return false
    end
end

-- Register command
if PluribusCore.SlashCommand then
    PluribusCore.SlashCommand:Register("integrationtest", function(args)
        Tests:RunAllIntegrationTests()
    end, "Run integration tests")
end

return PluribusCore.IntegrationTests
