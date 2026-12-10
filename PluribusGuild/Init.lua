-- PluribusGuild Module Bootstrap
-- Independent WoW AddOn for Guild Roster Manager (GRM) & Smart Guild LFG

local ADDON_NAME = "PluribusGuild"
local initialized = false

local function InitModule()
	if initialized then return end
	if not (_G.PluribusCore and _G.PluribusCore.initialized) then return end
	initialized = true

	if _G.PluribusHiveGRM then
		_G.PluribusRosterChronicle = _G.PluribusHiveGRM
		if _G.PluribusHiveGRM.Initialize then
			pcall(function() _G.PluribusHiveGRM:Initialize() end)
		end
	end
	if _G.PluribusHiveLFG and _G.PluribusHiveLFG.Initialize then
		pcall(function() _G.PluribusHiveLFG:Initialize() end)
	end
	if _G.PluribusHiveVotes and _G.PluribusHiveVotes.Initialize then
		pcall(function() _G.PluribusHiveVotes:Initialize() end)
	end

	_G.PluribusCore:RegisterAddon(ADDON_NAME, {
		version = _G.PLURIBUS_SUITE_VERSION or "2.2.0",
		author = "Pluribus",
		category = "Guild",
		description = "Guild Roster Manager (/grm), Swarm Votes (/vote), alt linking, chronicle, inactivity tracker, calendar & Smart Guild LFG",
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
