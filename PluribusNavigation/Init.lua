-- PluribusNavigation Module Bootstrap
-- Independent WoW AddOn for Pathfinder, Terrain Mesh, Transit, Dynamic Routes, Compass HUD & Forever Guides

local ADDON_NAME = "PluribusNavigation"
local initialized = false

local function InitModule()
	if initialized then return end
	if not (_G.PluribusCore and _G.PluribusCore.initialized) then return end
	initialized = true

	if _G.PluribusHiveGuildTransit and _G.PluribusHiveGuildTransit.Initialize then
		pcall(function() _G.PluribusHiveGuildTransit:Initialize() end)
	end
	if _G.PluribusHiveTerrainMesh and _G.PluribusHiveTerrainMesh.Initialize then
		pcall(function() _G.PluribusHiveTerrainMesh:Initialize() end)
	end
	if _G.PluribusHivePathfinder and _G.PluribusHivePathfinder.Initialize then
		pcall(function() _G.PluribusHivePathfinder:Initialize() end)
	end
	if _G.PluribusHiveDynamicRoute and _G.PluribusHiveDynamicRoute.Initialize then
		pcall(function() _G.PluribusHiveDynamicRoute:Initialize() end)
	end
	if _G.PluribusNavigationUI and _G.PluribusNavigationUI.Initialize then
		pcall(function() _G.PluribusNavigationUI:Initialize() end)
	end
	if _G.PluribusHiveForever then
		_G.PluribusWayfinder = _G.PluribusHiveForever
		if _G.PluribusHiveForever.Initialize then
			pcall(function() _G.PluribusHiveForever:Initialize() end)
		end
	end

	_G.PluribusCore:RegisterAddon(ADDON_NAME, {
		version = _G.PLURIBUS_SUITE_VERSION or "2.2.0",
		author = "Pluribus",
		category = "Navigation",
		description = "Multi-modal Pathfinder, 3D terrain mesh, live ships/zeppelins, Compass HUD (/nav, /way) & Forever Guides (/forever)",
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
