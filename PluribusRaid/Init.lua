-- PluribusRaid Module Bootstrap
-- Independent WoW AddOn for DBM Boss Mods, Raid Cooldowns, Raid Tools, MRT/CLM, Combat Meter & SOS

local ADDON_NAME = "PluribusRaid"
local initialized = false

local function InitModule()
	if initialized then return end
	if not (_G.PluribusCore and _G.PluribusCore.initialized) then return end
	initialized = true

	if _G.PluribusHiveDBM then
		_G.PluribusBossAlerts = _G.PluribusHiveDBM
		if _G.PluribusHiveDBM.Initialize then
			pcall(function() _G.PluribusHiveDBM:Initialize() end)
		end
	end
	if _G.PluribusHiveCooldowns and _G.PluribusHiveCooldowns.Initialize then
		pcall(function() _G.PluribusHiveCooldowns:Initialize() end)
	end
	if _G.PluribusHiveRaidTools and _G.PluribusHiveRaidTools.Initialize then
		pcall(function() _G.PluribusHiveRaidTools:Initialize() end)
	end
	if _G.PluribusRaidCommand and _G.PluribusRaidCommand.Initialize then
		pcall(function() _G.PluribusRaidCommand:Initialize() end)
	end
	if _G.PluribusCombatMeter and _G.PluribusCombatMeter.Initialize then
		pcall(function() _G.PluribusCombatMeter:Initialize() end)
	end
	if _G.PluribusHiveDistress and _G.PluribusHiveDistress.Initialize then
		pcall(function() _G.PluribusHiveDistress:Initialize() end)
	end

	_G.PluribusCore:RegisterAddon(ADDON_NAME, {
		version = _G.PLURIBUS_SUITE_VERSION or "2.2.0",
		author = "Pluribus",
		category = "Raid",
		description = "Boss Mods (/dbm), Raid Cooldowns, Ready Check & Markers, MRT/CLM (/raidcmd), Combat Meter (/dps) & SOS",
		enabled = true,
	})
end

local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:SetScript("OnEvent", function(self, event, name)
	if (event == "ADDON_LOADED" and (name == ADDON_NAME or name == "PluribusCore"))
		or event == "PLAYER_LOGIN"
		or event == "PLAYER_ENTERING_WORLD" then
		InitModule()
		if not initialized and C_Timer and C_Timer.After then
			C_Timer.After(0.5, InitModule)
			C_Timer.After(2.0, InitModule)
		end
		if initialized then
			self:UnregisterAllEvents()
		end
	end
end)
