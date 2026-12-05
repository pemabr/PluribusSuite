-- PluribusTooltips Module Bootstrap
-- Independent WoW AddOn for GameTooltip / TooltipDataProcessor enrichment & idTip

local ADDON_NAME = "PluribusTooltips"
local initialized = false

local function InitModule()
	if initialized then return end
	if not (_G.PluribusCore and _G.PluribusCore.initialized) then return end
	initialized = true

	if _G.PluribusHiveTooltips then
		_G.PluribusEntityTips = _G.PluribusHiveTooltips
		if _G.PluribusHiveTooltips.Initialize then
			pcall(function() _G.PluribusHiveTooltips:Initialize() end)
		end
	end

	_G.PluribusCore:RegisterAddon(ADDON_NAME, {
		version = _G.PLURIBUS_SUITE_VERSION or "2.2.0",
		author = "Pluribus",
		category = "Tooltips",
		description = "Entity Tips (/idtip), Quest-NPC learner, AH/Alt-Bag/GearAdvisor/AtlasLoot tooltip enrichment",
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
