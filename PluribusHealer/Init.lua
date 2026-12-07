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
local retryScheduled = false
local retryElapsed = 0
local function ScheduleFallbackRetries(frame)
	if initialized or retryScheduled then return end
	retryScheduled = true
	if _G.PluribusCore and _G.PluribusCore.After then
		_G.PluribusCore:After(0.5, InitModule)
		_G.PluribusCore:After(2.0, InitModule)
	elseif C_Timer and C_Timer.After then
		C_Timer.After(0.5, InitModule)
		C_Timer.After(2.0, InitModule)
	elseif frame and frame.SetScript then
		retryElapsed = 0
		frame:SetScript("OnUpdate", function(selfFrame, elapsed)
			retryElapsed = retryElapsed + (elapsed or 0)
			if initialized or retryElapsed >= 2.5 then
				InitModule()
				selfFrame:SetScript("OnUpdate", nil)
				if initialized then selfFrame:UnregisterAllEvents() end
			elseif retryElapsed >= 0.5 then
				InitModule()
				if initialized then
					selfFrame:SetScript("OnUpdate", nil)
					selfFrame:UnregisterAllEvents()
				end
			end
		end)
	end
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
			ScheduleFallbackRetries(self)
		else
			self:SetScript("OnUpdate", nil)
			self:UnregisterAllEvents()
		end
	end
end)
