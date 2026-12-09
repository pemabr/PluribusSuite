-- PluribusHealer Module Bootstrap
-- Independent WoW AddOn wrapper for HealBot click-casting & Decursive cleanse engine

local ADDON_NAME = "PluribusHealer"
local initialized = false

local function InitModule()
	if initialized then return end
	if not (_G.PluribusCore and _G.PluribusCore.initialized) then return end
	initialized = true

	if _G.PluribusHealDecursive then
		if _G.PluribusCore and _G.PluribusCore.SetService then
			_G.PluribusCore:SetService("PluribusVitalGrid", _G.PluribusHealDecursive, { allowOverwrite = true })
		else
			_G.PluribusVitalGrid = _G.PluribusHealDecursive
		end
		if _G.PluribusHealDecursive.Initialize then
			pcall(function() _G.PluribusHealDecursive:Initialize() end)
		end
	end

	_G.PluribusCore:RegisterAddon(ADDON_NAME, {
		version = _G.PLURIBUS_SUITE_VERSION or "2.2.0",
		author = "Pluribus",
		category = "Healing",
		description = "HealBot click-casting raid frames, Decursive 1-click cleanse & LoS indicator (/healbot, /decursive)",
		enabled = true,
	})
end

local f = CreateFrame("Frame")
local function IsInitialized()
	return initialized
end

f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:SetScript("OnEvent", function(self, event, name)
	if (event == "ADDON_LOADED" and (name == ADDON_NAME or name == "PluribusCore"))
		or event == "PLAYER_LOGIN"
		or event == "PLAYER_ENTERING_WORLD" then
		InitModule()
		if not initialized then
			if _G.PluribusUtils and _G.PluribusUtils.ScheduleFallbackRetries then
				_G.PluribusUtils:ScheduleFallbackRetries(self, InitModule, IsInitialized)
			end
		else
			self:SetScript("OnUpdate", nil)
			self:UnregisterAllEvents()
		end
	end
end)
