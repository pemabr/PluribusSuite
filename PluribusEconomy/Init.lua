-- PluribusEconomy Module Bootstrap
-- Independent WoW AddOn for Professions, Recipe Catalog, AH Pricing, Pluribus Market & Guild Treasury

local ADDON_NAME = "PluribusEconomy"
local initialized = false

local function InitModule()
	if initialized then return end
	if not (_G.PluribusCore and _G.PluribusCore.initialized) then return end
	initialized = true

	if _G.PluribusHiveProfessions and _G.PluribusHiveProfessions.Initialize then
		pcall(function() _G.PluribusHiveProfessions:Initialize() end)
	end
	if _G.PluribusHiveAuction and _G.PluribusHiveAuction.Initialize then
		pcall(function() _G.PluribusHiveAuction:Initialize() end)
	end
	if _G.PluribusMarket and _G.PluribusMarket.Initialize then
		pcall(function() _G.PluribusMarket:Initialize() end)
	end
	if _G.PluribusHiveTax then
		_G.PluribusTreasury = _G.PluribusHiveTax
		if _G.PluribusHiveTax.Initialize then
			pcall(function() _G.PluribusHiveTax:Initialize() end)
		end
	end

	_G.PluribusCore:RegisterAddon(ADDON_NAME, {
		version = _G.PLURIBUS_SUITE_VERSION or "2.2.0",
		author = "Pluribus",
		category = "Economy",
		description = "Guild Professions & To-Do list (/todo), AH pricing & Pluribus Market, Guild Treasury & Tax (/tax, /finanzamt)",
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
