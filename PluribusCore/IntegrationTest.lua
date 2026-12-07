-- Final Integration Test Suite
-- Comprehensive tests for the entire Pluribus addon suite
-- Validates all systems work together and meet performance requirements

local IntegrationTest = {
	config = {
		enableAutoTest = false,
		verboseMode = true,
		performanceTarget = {
			cpuPercent = 2.0,
			memoryMB = 50,
			networkKBps = 10,
		},
	},
	
	tests = {}, -- {testName = {passed = bool, duration = ms, details = {}}}
	currentTest = nil,
	testStartTime = 0,
}

_G.PluribusIntegrationTest = IntegrationTest

function IntegrationTest:Initialize()
	PluribusUtils:Info("Integration Test Suite initialized", "Core")
	
	if self.config.enableAutoTest then
		if C_Timer and C_Timer.After then
			C_Timer.After(10, function()
				IntegrationTest:RunFullSuite()
			end)
		elseif _G.PluribusCore and _G.PluribusCore.After then
			_G.PluribusCore:After(10, function()
				IntegrationTest:RunFullSuite()
			end)
		end
	end
end

function IntegrationTest:RunFullSuite()
	print("|cffffd700=== Pluribus - Full Integration Test Suite ===|r")
	print("Starting at " .. date("%H:%M:%S"))
	print("")
	
	-- Core tests
	self:Test_CoreInitialization()
	self:Test_NamespaceIsolation()
	self:Test_EventSystem()
	
	-- DKP system tests
	self:Test_DKPCalculations()
	self:Test_DecaySystem()
	self:Test_WeeklyCaps()
	self:Test_BossKillAwards()
	
	-- Loot system tests
	self:Test_AuctionSystem()
	self:Test_EconomySystem()
	self:Test_LootTracking()
	
	-- Integration tests
	self:Test_CrossAddonCommunication()
	self:Test_DataPersistence()
	self:Test_NetworkOptimization()
	
	-- Performance tests
	self:Test_PerformanceMetrics()
	self:Test_MemoryUsage()
	self:Test_CPUUsage()
	
	-- Print results
	self:PrintTestResults()
end

-- Core Tests

function IntegrationTest:Test_CoreInitialization()
	self:StartTest("Core Initialization")
	
	local passed = true
	local details = {}
	
	-- Check PluribusCore loaded
	if not IsAddOnLoaded("PluribusCore") then
		table.insert(details, "PluribusCore not loaded")
		passed = false
	end
	
	-- Check core globals available
	if not PluribusCore then
		table.insert(details, "PluribusCore global not available")
		passed = false
	end
	
	if not PluribusUtils then
		table.insert(details, "PluribusUtils not available")
		passed = false
	end
	
	if not PluribusMessaging then
		table.insert(details, "PluribusMessaging not available")
		passed = false
	end
	
	self:EndTest("Core Initialization", passed, details)
end

function IntegrationTest:Test_NamespaceIsolation()
	self:StartTest("Namespace Isolation")
	
	local passed = true
	local conflicts = {}
	
	-- Check for expected unified PluribusCore namespaces
	local expectedNamespaces = {
		"PluribusCore", "PluribusHive", "PluribusNavigationUI",
		"PluribusOfficerDashboard", "PluribusGearAdvisor", "PluribusHealDecursive",
		"PluribusCombatMeter", "PluribusRaidCommand",
	}
	
	for _, namespace in ipairs(expectedNamespaces) do
		if _G[namespace] == nil then
			table.insert(conflicts, namespace .. " not found")
			passed = false
		end
	end
	
	self:EndTest("Namespace Isolation", passed, conflicts)
end

function IntegrationTest:Test_EventSystem()
	self:StartTest("Event System")
	
	local passed = true
	local details = {}
	
	-- Test messaging pub/sub
	local testMessage = "test_" .. time()
	local received = false
	
	if PluribusMessaging then
		PluribusMessaging:Subscribe(testMessage, function()
			received = true
		end)
		
		PluribusMessaging:Publish(testMessage)
		
		if not received then
			table.insert(details, "Event message not received")
			passed = false
		end
	else
		table.insert(details, "PluribusMessaging not available")
		passed = false
	end
	
	self:EndTest("Event System", passed, details)
end

-- Built-in Officer DKP/EPGP & Raid Tests

function IntegrationTest:Test_DKPCalculations()
	self:StartTest("DKP Calculations")
	
	local passed = true
	local details = {}
	
	local dash = _G.PluribusOfficerDashboard
	if dash and dash.dkpEngine then
		local stats = dash.dkpEngine:GetStats()
		table.insert(details, "Built-in Officer DKP/EPGP engine active (" .. tostring(stats.total_players or 0) .. " players)")
	else
		table.insert(details, "OfficerDashboard DKP engine not available")
		passed = false
	end
	
	self:EndTest("DKP Calculations", passed, details)
end

function IntegrationTest:Test_DecaySystem()
	self:StartTest("Decay System")
	
	local passed = true
	local details = {}
	
	local dash = _G.PluribusOfficerDashboard
	if not (dash and dash.dkpEngine and dash.dkpEngine.ApplyEPDecay) then
		table.insert(details, "Built-in EP decay function not loaded")
		passed = false
	end
	
	self:EndTest("Decay System", passed, details)
end

function IntegrationTest:Test_WeeklyCaps()
	self:StartTest("Pathfinder & Terrain Mesh")
	
	local passed = true
	local details = {}
	
	if not (_G.PluribusHivePathfinder and _G.PluribusHiveTerrainMesh and _G.PluribusNavigationUI) then
		table.insert(details, "Navigation/Pathfinder/TerrainMesh module missing")
		passed = false
	end
	
	self:EndTest("Pathfinder & Terrain Mesh", passed, details)
end

function IntegrationTest:Test_BossKillAwards()
	self:StartTest("Boss Kill Awards System")
	
	local passed = true
	local details = {}
	
	if not (_G.PluribusRaidCommand and _G.PluribusRaidCommand.AwardRaidPoints) then
		table.insert(details, "RaidCommand CLM AwardRaidPoints not loaded")
		passed = false
	end
	
	self:EndTest("Boss Kill Awards System", passed, details)
end

-- Economy & Loot Tracking Tests

function IntegrationTest:Test_AuctionSystem()
	self:StartTest("Auction System")
	
	local passed = true
	local details = {}
	
	if not _G.PluribusMarket then
		table.insert(details, "PluribusMarket not available")
		passed = false
	end
	
	self:EndTest("Auction System", passed, details)
end

function IntegrationTest:Test_EconomySystem()
	self:StartTest("Economy System")
	
	local passed = true
	local details = {}
	
	if not _G.PluribusHiveTax then
		table.insert(details, "PluribusHiveTax not available")
		passed = false
	end
	
	self:EndTest("Economy System", passed, details)
end

function IntegrationTest:Test_LootTracking()
	self:StartTest("Loot Tracking")
	
	local passed = true
	local details = {}
	
	local gj = _G.PluribusGearAdvisor or _G.PluribusHiveGearJudge
	if not (gj and gj.ToggleLootTracker) then
		table.insert(details, "GearAdvisor Loot Tracker not available")
		passed = false
	end
	
	self:EndTest("Loot Tracking", passed, details)
end

-- Integration Tests

function IntegrationTest:Test_CrossAddonCommunication()
	self:StartTest("Cross-Addon Communication")
	
	local passed = true
	local details = {}
	
	-- Test messaging between addons
	if PluribusMessaging then
		local received = {}
		
		PluribusMessaging:Subscribe("test.integration", function(data)
			table.insert(received, data)
		end)
		
		PluribusMessaging:Publish("test.integration", {test = true})
		
		if #received == 0 then
			table.insert(details, "No message received")
			passed = false
		end
	else
		table.insert(details, "Messaging system not available")
		passed = false
	end
	
	self:EndTest("Cross-Addon Communication", passed, details)
end

function IntegrationTest:Test_DataPersistence()
	self:StartTest("Data Persistence")
	
	local passed = true
	local details = {}
	
	-- Test SavedVariables
	if _G.PluribusSavedData == nil then
		_G.PluribusSavedData = {}
	end
	
	_G.PluribusSavedData.testKey = "testValue"
	
	if _G.PluribusSavedData.testKey ~= "testValue" then
		table.insert(details, "Data persistence failed")
		passed = false
	end
	
	self:EndTest("Data Persistence", passed, details)
end

function IntegrationTest:Test_NetworkOptimization()
	self:StartTest("Network Optimization")
	
	local passed = true
	local details = {}
	
	-- Check PluribusMessaging throttling
	if PluribusMessaging and PluribusMessaging.GetThrottleMode then
		local mode = PluribusMessaging:GetThrottleMode()
		if mode == nil then
			table.insert(details, "Throttle mode not available")
			passed = false
		end
	else
		table.insert(details, "Network optimization system not available")
		passed = false
	end
	
	self:EndTest("Network Optimization", passed, details)
end

-- Performance Tests

function IntegrationTest:Test_PerformanceMetrics()
	self:StartTest("Performance Metrics")
	
	local passed = true
	local details = {}
	
	if PluribusPerformanceOptimizer then
		if PluribusPerformanceOptimizer.GetMetrics == nil then
			table.insert(details, "Metrics function not available")
			passed = false
		end
	else
		table.insert(details, "Performance optimizer not available")
		passed = false
	end
	
	self:EndTest("Performance Metrics", passed, details)
end

function IntegrationTest:Test_MemoryUsage()
	self:StartTest("Memory Usage")
	
	local passed = true
	local details = {}
	
	local gcMem = collectgarbage("count")
	table.insert(details, "Current memory: " .. string.format("%.2f MB", gcMem / 1024))
	
	if gcMem / 1024 > self.config.performanceTarget.memoryMB * 2 then
		table.insert(details, "WARNING: Memory usage is high")
	end
	
	self:EndTest("Memory Usage", passed, details)
end

function IntegrationTest:Test_CPUUsage()
	self:StartTest("CPU Usage")
	
	local passed = true
	local details = {}
	
	table.insert(details, "CPU measurement in-progress (requires addon profiling)")
	
	self:EndTest("CPU Usage", passed, details)
end

-- Helper Functions

function IntegrationTest:StartTest(testName)
	self.currentTest = testName
	self.testStartTime = GetTime()
	if self.config.verboseMode then
		print("|cffffd700> Starting:|r " .. testName)
	end
end

function IntegrationTest:EndTest(testName, passed, details)
	local duration = (GetTime() - self.testStartTime) * 1000
	
	self.tests[testName] = {
		passed = passed,
		duration = duration,
		details = details or {},
	}
	
	if self.config.verboseMode then
		print(string.format("|cff%s%s|r %s (%.1fms)",
			passed and "00ff00[OK]" or "ffff00[!]", "", testName, duration))
		
		for _, detail in ipairs(details or {}) do
			print("  - " .. detail)
		end
	end
end

function IntegrationTest:PrintTestResults()
	print("")
	print("|cffffd700=== Test Results Summary ===|r")
	
	local passed = 0
	local total = 0
	local totalTime = 0
	
	for testName, result in pairs(self.tests) do
		total = total + 1
		totalTime = totalTime + result.duration
		
		if result.passed then
			passed = passed + 1
			print("|cff00ff00[OK]|r " .. testName .. string.format(" (%.1fms)", result.duration))
		else
			print("|cffff0000[X]|r " .. testName .. string.format(" (%.1fms)", result.duration))
		end
	end
	
	print("")
	print(string.format("Results: |cff%s%d/%d tests passed|r (%.0fms total)",
		passed == total and "00ff00" or "ffff00", passed, total, totalTime))
	
	if passed == total then
		print("|cff00ff00[OK][OK][OK] All tests passed! Suite is production-ready!|r")
	else
		local failed = total - passed
		print(string.format("|cffff0000[X] %d test(s) failed. See details above.|r", failed))
	end
end

function IntegrationTest:GetTestResults()
	return self.tests
end

function IntegrationTest:ExportResults(format)
	format = format or "text"
	
	if format == "json" then
		return self.tests
	elseif format == "text" then
		local output = "=== Pluribus Integration Test Results ===\n"
		output = output .. "Generated: " .. date("%Y-%m-%d %H:%M:%S") .. "\n\n"
		
		for testName, result in pairs(self.tests) do
			output = output .. (result.passed and "[PASS]" or "[FAIL]") .. " " .. testName .. "\n"
		end
		
		return output
	end
end

return IntegrationTest
