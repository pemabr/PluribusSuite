-- PluribusLoot Module Bootstrap
-- Independent WoW AddOn for AtlasLoot Vault, Wishlists & Codex (Attunement, Dungeon Journal, Instance Atlas)

local ADDON_NAME = "PluribusLoot"
local initialized = false

local function InitModule()
	if initialized then return end
	if not (_G.PluribusCore and _G.PluribusCore.initialized) then return end
	initialized = true

	if _G.PluribusHiveAtlasLoot then
		_G.PluribusLootVault = _G.PluribusHiveAtlasLoot
		if _G.PluribusHiveAtlasLoot.Initialize then
			pcall(function() _G.PluribusHiveAtlasLoot:Initialize() end)
		end
	end
	if _G.PluribusCodex and _G.PluribusCodex.Initialize then
		pcall(function() _G.PluribusCodex:Initialize() end)
	end

	_G.PluribusCore:RegisterAddon(ADDON_NAME, {
		version = _G.PLURIBUS_SUITE_VERSION or "2.2.0",
		author = "Pluribus",
		category = "Loot",
		description = "AtlasLoot Forever vault & wishlists (/atlasloot) plus Codex Attunement, Journal & Atlas (/codex)",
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
