-- Cross-Addon Compatibility Matrix
-- Tests that all addons work together without conflicts
-- Validates namespace isolation and event handling

local CompatibilityMatrix = {
	config = {
		enableCompatibilityChecks = true,
		reportOnStartup = true,
		preventIncompatibleLoads = false, -- Don't prevent loading, just warn
	},
	
	addons = {
		"PluribusCore",
		"PluribusDB",
		"PluribusEconomy",
		"PluribusGear",
		"PluribusGuild",
		"PluribusHealer",
		"PluribusInventory",
		"PluribusLoot",
		"PluribusNavigation",
		"PluribusRaid",
		"PluribusTooltips",
	},

	-- Known legitimate Pluribus suite globals (addons, core services, Hive modules, DBs, SavedVariables)
	allowedGlobals = {
		-- Addon root tables
		PluribusCore = true,
		PluribusDB = true,
		PluribusEconomy = true,
		PluribusGear = true,
		PluribusGuild = true,
		PluribusHealer = true,
		PluribusInventory = true,
		PluribusLoot = true,
		PluribusNavigation = true,
		PluribusRaid = true,
		PluribusTooltips = true,
		-- SavedVariables & data tables
		PluribusCoreDB = true,
		PluribusSavedData = true,
		PluribusDBMAbilitiesDB = true,
		PluribusGearSimDB = true,
		PluribusLevelingGuidesDB = true,
		PluribusExtractedNavMesh = true,
		PluribusWowheadCache = true,
		PluribusAtlasLootFallbackDB = true,
		PluribusConnoisseurFallbackDB = true,
		PluribusDBMFallbackDB = true,
		PluribusGRMFallbackDB = true,
		PluribusRestockerFallbackDB = true,
		PluribusHiveAtlasLootData = true,
		PluribusHiveDBMData = true,
		PluribusHiveForeverData = true,
		-- Core services, localization & diagnostics
		PluribusL = true,
		PluribusUtils = true,
		PluribusErrorLogger = true,
		PluribusDataManager = true,
		PluribusStorageManager = true,
		PluribusMessaging = true,
		PluribusEventRouter = true,
		PluribusCommandRegistry = true,
		PluribusCharacterManager = true,
		PluribusDataCollector = true,
		PluribusDataSanitizer = true,
		PluribusQuestieDBIntegration = true,
		PluribusPerformanceProfiler = true,
		PluribusPerformanceOptimizer = true,
		PluribusCompatibilityMatrix = true,
		PluribusIntegrationTest = true,
		PluribusOfficerDashboard = true,
		-- Core UI & Hive infrastructure
		PluribusUIFramework = true,
		PluribusUIIntegration = true,
		PluribusMainFrame = true,
		PluribusSettingsPanel = true,
		PluribusOnboardingWizard = true,
		PluribusOnboardingWizardFrame = true,
		PluribusAddonManager = true,
		PluribusAddonManagerWindow = true,
		PluribusCharacterUI = true,
		PluribusHive = true,
		PluribusHiveNetworkDB = true,
		PluribusHiveDataDump = true,
		PluribusHiveCompute = true,
		PluribusGuideTrackerHUD = true,
		PluribusHiveMentions = true,
		PluribusHiveUI = true,
		PluribusHiveNativeTabs = true,
		-- Economy, Gear, Guild, Healer, Inventory, Loot, Navigation, Raid & Tooltip modules
		PluribusMarket = true,
		PluribusHiveAuction = true,
		PluribusHiveProfessions = true,
		PluribusHiveRecipeCatalog = true,
		PluribusHiveTax = true,
		PluribusTreasury = true,
		PluribusGearAdvisor = true,
		PluribusHiveGearJudge = true,
		PluribusLootTracker = true,
		PluribusHiveGRM = true,
		PluribusHiveGuildTransit = true,
		PluribusHiveLFG = true,
		PluribusHiveVotes = true,
		PluribusHiveDistress = true,
		PluribusRosterChronicle = true,
		PluribusHealDecursive = true,
		PluribusVitalGrid = true,
		PluribusHiveInventory = true,
		PluribusHiveMail = true,
		PluribusHiveRestocker = true,
		PluribusHiveConnoisseur = true,
		PluribusProvisions = true,
		PluribusQuartermaster = true,
		PluribusHiveAtlasLoot = true,
		PluribusCodex = true,
		PluribusLootVault = true,
		PluribusNavigationUI = true,
		PluribusHiveNavigation = true,
		PluribusHivePathfinder = true,
		PluribusHiveTerrainMesh = true,
		PluribusHiveDynamicRoute = true,
		PluribusHiveForever = true,
		PluribusWayfinder = true,
		PluribusHiveDBM = true,
		PluribusBossAlerts = true,
		PluribusHiveRaidTools = true,
		PluribusRaidCommand = true,
		PluribusCombatMeter = true,
		PluribusHiveCombatMeter = true,
		PluribusHiveCooldowns = true,
		PluribusHiveTooltips = true,
		PluribusEntityTips = true,
	},
	
	namespaceMap = {}, -- {addonName = {symbols = {name = "usage_count"}}}
	eventMap = {}, -- {addonName = {events = {name = "listener_count"}}}
	incompatibilities = {}, -- {addonName = {incompatibleWith = "reason"}}
	testResults = {}, -- {testName = {passed = bool, details = ""}}
}

function CompatibilityMatrix:RegisterNamespace(name)
	if type(name) == "string" and name ~= "" then
		self.allowedGlobals[name] = true
		return true
	end
	return false
end

local function IsWoWUIObject(val)
	if type(val) ~= "table" then
		return false
	end
	if type(val.GetObjectType) == "function" then
		return true
	end
	if type(val.IsObjectType) == "function" then
		return true
	end
	return false
end

function CompatibilityMatrix:CheckNamespaceIsolation()
	local conflicts = {}
	local checked = 0

	local dynamicAllowed = {}
	if _G.PluribusCore then
		if _G.PluribusCore.GetRegisteredAddons then
			local reg = _G.PluribusCore:GetRegisteredAddons()
			if type(reg) == "table" then
				for addonName in pairs(reg) do
					dynamicAllowed[addonName] = true
				end
			end
		end
		if _G.PluribusCore.GetServices then
			local svcs = _G.PluribusCore:GetServices()
			if type(svcs) == "table" then
				for svcName in pairs(svcs) do
					dynamicAllowed[svcName] = true
				end
			end
		end
	end

	for k, v in pairs(_G) do
		if type(k) == "string" and k:sub(1, 8) == "Pluribus" then
			checked = checked + 1
			if not self.allowedGlobals[k] and not dynamicAllowed[k] and not IsWoWUIObject(v) then
				-- Also allow standard SlashCmdList/SLASH_ aliases and SavedVariables ending in DB if registered
				table.insert(conflicts, {
					namespace = k,
					valueType = type(v),
					reason = "Unregistered Pluribus* global symbol",
				})
			end
		end
	end

	table.sort(conflicts, function(a, b)
		return tostring(a.namespace) < tostring(b.namespace)
	end)

	local passed = (#conflicts == 0)
	self.testResults.namespace_isolation = {
		passed = passed,
		conflicts = conflicts,
		checked = checked,
		details = passed and ("All " .. tostring(checked) .. " Pluribus* globals verified")
			or (tostring(#conflicts) .. " unregistered Pluribus* global(s) detected"),
	}
	return passed, conflicts
end

function CompatibilityMatrix:CheckLoadedAddons()
	local loaded = {}
	local missing = {}
	local seen = {}
	local allAddons = {}

	for _, addonName in ipairs(self.addons) do
		if not seen[addonName] then
			seen[addonName] = true
			table.insert(allAddons, addonName)
		end
	end
	if _G.PluribusCore and _G.PluribusCore.GetRegisteredAddons then
		local reg = _G.PluribusCore:GetRegisteredAddons()
		if type(reg) == "table" then
			for addonName in pairs(reg) do
				if type(addonName) == "string" and addonName ~= "" and not seen[addonName] then
					seen[addonName] = true
					table.insert(allAddons, addonName)
				end
			end
		end
	end

	for _, addonName in ipairs(allAddons) do
		local isLoaded = false
		if type(IsAddOnLoaded) == "function" then
			local ok, res = pcall(IsAddOnLoaded, addonName)
			if ok and res then
				isLoaded = true
			end
		end
		if not isLoaded and _G[addonName] ~= nil then
			isLoaded = true
		end
		if not isLoaded and _G.PluribusCore and _G.PluribusCore.addons and _G.PluribusCore.addons[addonName] ~= nil then
			isLoaded = true
		end
		if isLoaded then
			table.insert(loaded, addonName)
		else
			table.insert(missing, addonName)
		end
	end
	self.testResults.addon_loads = {
		passed = (#loaded > 0),
		loaded = loaded,
		missing = missing,
		details = string.format("%d/%d suite addons loaded", #loaded, #allAddons),
	}
	return self.testResults.addon_loads
end

function CompatibilityMatrix:RunAllChecks()
	local nsOk = self:CheckNamespaceIsolation()
	local loadRes = self:CheckLoadedAddons()
	return nsOk and loadRes.passed, self.testResults
end

_G.PluribusCompatibilityMatrix = CompatibilityMatrix
return CompatibilityMatrix
