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
		if _G.PluribusCore and _G.PluribusCore.SetService then
			_G.PluribusCore:SetService("PluribusLootTracker", gj, { allowOverwrite = true })
		else
			_G.PluribusLootTracker = gj
		end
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

local function IsInitialized()
	return initialized
end

local f = CreateFrame("Frame")
local retryScheduled = false
local retryElapsed = 0
local function ScheduleFallbackRetries(frame)
	if initialized or retryScheduled then return end
	if _G.PluribusUtils and _G.PluribusUtils.ScheduleFallbackRetries then
		retryScheduled = true
		_G.PluribusUtils:ScheduleFallbackRetries(frame, InitModule, IsInitialized)
		return
	end
	if _G.PluribusCore and _G.PluribusCore.After then
		retryScheduled = true
		_G.PluribusCore:After(0.5, InitModule)
		_G.PluribusCore:After(2.0, InitModule)
	elseif frame and frame.SetScript and not (InCombatLockdown and InCombatLockdown()) then
		retryScheduled = true
		retryElapsed = 0
		frame:SetScript("OnUpdate", function(selfFrame, elapsed)
			retryElapsed = retryElapsed + (elapsed or 0)
			if initialized or retryElapsed >= 2.5 then
				InitModule()
				if not (InCombatLockdown and InCombatLockdown()) then
					selfFrame:SetScript("OnUpdate", nil)
				end
				if initialized then selfFrame:UnregisterAllEvents() end
			elseif retryElapsed >= 0.5 then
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
			if not (InCombatLockdown and InCombatLockdown()) then
				self:SetScript("OnUpdate", nil)
			end
			self:UnregisterAllEvents()
		end
	end
end)
