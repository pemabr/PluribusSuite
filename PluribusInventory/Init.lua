-- PluribusInventory Module Bootstrap
-- Independent WoW AddOn for Bags & Bank Viewer, Guild Mail, Connoisseur & Auto Restocker

local ADDON_NAME = "PluribusInventory"
local initialized = false

local function InitModule()
	if initialized then return end
	if not (_G.PluribusCore and _G.PluribusCore.initialized) then return end
	initialized = true

	if _G.PluribusHiveInventory and _G.PluribusHiveInventory.Initialize then
		pcall(function() _G.PluribusHiveInventory:Initialize() end)
	end
	if _G.PluribusHiveMail and _G.PluribusHiveMail.Initialize then
		pcall(function() _G.PluribusHiveMail:Initialize() end)
	end
	if _G.PluribusHiveConnoisseur then
		_G.PluribusProvisions = _G.PluribusHiveConnoisseur
		if _G.PluribusHiveConnoisseur.Initialize then
			pcall(function() _G.PluribusHiveConnoisseur:Initialize() end)
		end
	end
	if _G.PluribusHiveRestocker then
		_G.PluribusQuartermaster = _G.PluribusHiveRestocker
		if _G.PluribusHiveRestocker.Initialize then
			pcall(function() _G.PluribusHiveRestocker:Initialize() end)
		end
	end

	_G.PluribusCore:RegisterAddon(ADDON_NAME, {
		version = _G.PLURIBUS_SUITE_VERSION or "2.2.0",
		author = "Pluribus",
		category = "Inventory",
		description = "Unified Bags & Bank viewer (/bags), Guild Mail (/mail), Connoisseur food/drink & Auto Restocker (/restocker)",
		enabled = true,
	})
end

local function IsInitialized()
	return initialized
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
		if not initialized then
			if _G.PluribusUtils and _G.PluribusUtils.ScheduleFallbackRetries then
				_G.PluribusUtils:ScheduleFallbackRetries(self, InitModule, IsInitialized)
			elseif _G.PluribusCore and _G.PluribusCore.After then
				_G.PluribusCore:After(0.5, InitModule)
				_G.PluribusCore:After(2.0, InitModule)
			elseif not self._plbRetryScheduled and not (InCombatLockdown and InCombatLockdown()) then
				self._plbRetryScheduled = true
				local elapsedTotal = 0
				self:SetScript("OnUpdate", function(selfFrame, elapsed)
					elapsedTotal = elapsedTotal + (elapsed or 0)
					if initialized or elapsedTotal >= 2.5 then
						if not initialized then InitModule() end
						if not (InCombatLockdown and InCombatLockdown()) then
							selfFrame:SetScript("OnUpdate", nil)
						end
						if initialized then selfFrame:UnregisterAllEvents() end
					elseif elapsedTotal >= 0.5 then
						InitModule()
						if initialized then
							if not (InCombatLockdown and InCombatLockdown()) then
								selfFrame:SetScript("OnUpdate", nil)
							end
							selfFrame:UnregisterAllEvents()
						end
					end
				end)
			end
		else
			self:UnregisterAllEvents()
		end
	end
end)
