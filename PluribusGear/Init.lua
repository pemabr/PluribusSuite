-- PluribusGear Module Bootstrap
-- Independent WoW AddOn for Sharpie's GearAdvisor, Bag Upgrade Arrows, XP Bar & Floating Loot Tracker

local ADDON_NAME = "PluribusGear"
local initialized = false

local function InitModule()
	if initialized then return end
	if not (_G.PluribusCore and _G.PluribusCore.initialized) then return end
	initialized = true

	local gj = _G.PluribusHiveGearJudge or _G.PluribusGearAdvisor
	if gj then
		_G.PluribusLootTracker = gj
		if gj.Initialize then
			pcall(function() gj:Initialize() end)
		end
	end

	_G.PluribusCore:RegisterAddon(ADDON_NAME, {
		version = _G.PLURIBUS_SUITE_VERSION or "2.2.0",
		author = "Pluribus",
		category = "Gear",
		description = "Sharpie GearAdvisor, stat weights, bag upgrade arrows, XP bar (/xpbar) & floating loot tracker (/loottracker)",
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
