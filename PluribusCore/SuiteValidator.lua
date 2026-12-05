-- Comprehensive Testing & Validation System
-- Validates entire Pluribus suite functionality

local MODULE_NAME = "SuiteValidator"
local PluribusCore = PluribusCore or {}

PluribusCore.SuiteValidator = {
    enabled = false,
    results = {},
    test_count = 0,
    pass_count = 0,
    fail_count = 0,
    
    tests = {}
}

local Validator = PluribusCore.SuiteValidator

function Validator:Initialize()
    self:RegisterTests()
end

function Validator:RegisterTests()
    -- Core addon & infrastructure tests
    self:RegisterTest("core_load", "PluribusCore loads", function()
        return _G.PluribusCore ~= nil
    end)

    self:RegisterTest("ui_framework", "UIFramework active", function()
        return _G.PluribusUIFramework ~= nil
    end)

    self:RegisterTest("error_logger", "ErrorLogger active", function()
        return _G.PluribusErrorLogger ~= nil
    end)

    self:RegisterTest("messaging", "Event messaging system active", function()
        return _G.PluribusMessaging ~= nil
    end)

    self:RegisterTest("saved_vars", "SavedVariables persistence active", function()
        return _G.PluribusCoreDB ~= nil
    end)

    -- Hive-Mind & integrated module tests
    self:RegisterTest("hive_comms", "HiveComms guild mesh active", function()
        return _G.PluribusHive ~= nil
    end)

    self:RegisterTest("hive_network_db", "HiveNetworkDB active", function()
        return _G.PluribusHiveNetworkDB ~= nil
    end)

    self:RegisterTest("hive_navigation", "HiveNavigation compass & map pins active", function()
        return _G.PluribusNavigationUI ~= nil and _G.PluribusHivePathfinder ~= nil and _G.PluribusHiveTerrainMesh ~= nil
    end)

    self:RegisterTest("hive_gear_judge", "GearAdvisor & LootTracker active", function()
        return _G.PluribusGearAdvisor ~= nil
    end)

    self:RegisterTest("hive_healbot", "HealBot & Decursive active", function()
        return _G.PluribusHealDecursive ~= nil
    end)

    self:RegisterTest("hive_dbm", "Boss Mods (HiveDBM) active", function()
        return _G.PluribusHiveDBM ~= nil
    end)

    self:RegisterTest("hive_grm", "Guild Roster Manager (HiveGRM) active", function()
        return _G.PluribusHiveGRM ~= nil
    end)

    self:RegisterTest("hive_raid_cmd", "Raid Command & CLM active", function()
        return _G.PluribusRaidCommand ~= nil
    end)

    self:RegisterTest("hive_combat_meter", "Combat Meter (DPS/HPS) active", function()
        return _G.PluribusCombatMeter ~= nil
    end)

    self:RegisterTest("hive_forever", "Wayfinder & Guides (HiveForever) active", function()
        return _G.PluribusHiveForever ~= nil
    end)

    self:RegisterTest("hive_codex", "Codex (Attune/Journal/Atlas) active", function()
        return _G.PluribusCodex ~= nil
    end)

    self:RegisterTest("officer_dashboard", "Officer Dashboard & built-in DKP/EPGP engine active", function()
        return _G.PluribusOfficerDashboard ~= nil and _G.PluribusOfficerDashboard.dkpEngine ~= nil
    end)

    self:RegisterTest("performance_monitor", "Performance monitoring active", function()
        return _G.PluribusPerformanceOptimizer ~= nil
    end)

    self:RegisterTest("compat_matrix", "Compatibility matrix active", function()
        return _G.PluribusCompatibilityMatrix ~= nil
    end)
end

function Validator:RegisterTest(test_id, test_name, test_func)
    table.insert(self.tests, {
        id = test_id,
        name = test_name,
        func = test_func
    })
end

function Validator:RunAllTests()
    self.results = {}
    self.test_count = 0
    self.pass_count = 0
    self.fail_count = 0
    
    print("|cff00ccffPluribus Suite Validation|r")
    print(string.rep("-", 60))
    
    for _, test in ipairs(self.tests) do
        self.test_count = self.test_count + 1
        
        local success, result = pcall(test.func)
        
        if success and result ~= false then
            self.pass_count = self.pass_count + 1
            print("|cff00ff00[OK]|r " .. test.name)
        else
            self.fail_count = self.fail_count + 1
            print("|cffff0000[X]|r " .. test.name)
            if error_msg then
                print("  Error: " .. tostring(error_msg))
            end
        end
        
        table.insert(self.results, {
            test = test.name,
            passed = success,
            error = error_msg
        })
    end
    
    print(string.rep("-", 60))
    print(string.format("Results: |cff00ff00%d passed|r, |cffff0000%d failed|r / %d total",
        self.pass_count, self.fail_count, self.test_count))
    
    if self.fail_count == 0 then
        print("|cff00ff00[OK] All systems operational!|r")
    else
        print("|cffff0000[X] Some systems have issues|r")
    end
    
    return self.fail_count == 0
end

function Validator:GetReport()
    return {
        total = self.test_count,
        passed = self.pass_count,
        failed = self.fail_count,
        results = self.results
    }
end

function Validator:ExportReport(format)
    format = format or "text"
    
    if format == "text" then
        local report = "PLURIBUS SUITE VALIDATION REPORT\n"
        report = report .. string.rep("=", 60) .. "\n"
        report = report .. string.format("Total Tests: %d\n", self.test_count)
        report = report .. string.format("Passed: %d\n", self.pass_count)
        report = report .. string.format("Failed: %d\n", self.fail_count)
        report = report .. string.rep("=", 60) .. "\n\n"
        
        for _, result in ipairs(self.results) do
            local status = result.passed and "PASS" or "FAIL"
            report = report .. string.format("[%s] %s\n", status, result.test)
            if result.error then
                report = report .. string.format("      Error: %s\n", result.error)
            end
        end
        
        return report
    elseif format == "json" then
        local json = {
            timestamp = date("%Y-%m-%d %H:%M:%S"),
            total = self.test_count,
            passed = self.pass_count,
            failed = self.fail_count,
            results = self.results
        }
        return json
    end
    
    return nil
end

-- Register slash command
if PluribusCore.SlashCommand then
    PluribusCore.SlashCommand:Register("validate", function(args)
        if args == "suite" or args == "all" then
            Validator:RunAllTests()
        elseif args == "report" then
            local report = Validator:ExportReport("text")
            print(report)
        else
            print("|cffff9900Usage:|r /validate suite|all - Run all tests")
            print("|cffff9900Usage:|r /validate report - Show detailed report")
        end
    end, "Run suite validation tests")
end

return PluribusCore.SuiteValidator
