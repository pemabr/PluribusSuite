-- PluribusCore Main Frame — Unified Guild Command Hub
-- Clean, uncluttered, graphical 5-page architecture (zero settings clutter, standalone HUDs on Minimap):
--   1. Guild Hub   (Übersicht, Roster & GRM, Gilden-Post, CLM & DKP)
--   2. Professions (Gilden-Rezepte, Ungelernte, Gewinne, To-Do & Einkauf, Überschüsse)
--   3. Economy     (AH Markt & DB, Gilden-Marktplatz, Gildensteuer, Finanzamt)
--   4. Nav & Guides(Kompass & Wegpunkte, 1-60 WoW-Pro Guides & DataDump)
--   5. Raid & Heal (Live Raid Cooldowns, HealBot & Decursive)

PluribusMainFrame = {
	currentTab = "Guild Hub",
	hubSubTab = "overview",       -- overview | roster | mail | clm | votes
	rosterFilter = "ALL",         -- ALL | ONLINE | ALTS | CURRENT | OUTDATED | NONE
	rosterSearchQuery = "",
	rosterSelectedGrm = nil,
	profSubTab = "crafters",      -- crafters | unlearned | profit | wishlist | surplus
	mailSubTab = "inbox",         -- inbox | sent
	taxSubTab  = "ledger",        -- ledger | history | cashflow
	navSubTab  = "compass",       -- compass | guides
	toolsSubTab = "market",       -- market | exchange | tax | cashflow
	raidHealSubTab = "cooldowns", -- cooldowns | healbot
	healSubTab = "clickcast",     -- clickcast | decursive | groups | layout
	bagChar = nil,
	bagFilter = "ALL",
	ahSearchQuery = "",
	ahSortMode = "recent",        -- recent | price | name
}
_G.PluribusMainFrame = PluribusMainFrame

local function L(key, ...)
	if _G.PluribusL and _G.PluribusL.Get then
		return _G.PluribusL:Get(key, ...)
	end
	return key
end

local MAIN_PAGES = {
	{ key = "Guild Hub",    short = "1: Gilde",       lKey = "TAB_GUILD_HUB",   icon = "Interface\\Icons\\Spell_Nature_AstralRecalGroup", title = "Gilde & Post",        tooltip = "Online-Gilde, Roster & GRM, Gilden-Post, CLM/DKP, Smart LFG & SOS" },
	{ key = "Professions",  short = "2: Berufe",      lKey = "TAB_PROFESSIONS", icon = "Interface\\Icons\\Trade_BlackSmithing",           title = "Berufe & Einkauf",    tooltip = "Gilden-Rezepte, Handwerks-Gewinne, Einkaufsliste & Überschüsse", requiredAddons = { "PluribusEconomy" } },
	{ key = "Economy",      short = "3: Wirtschaft",  lKey = "TAB_MARKET",      icon = "Interface\\Icons\\INV_Misc_Coin_02",              title = "Wirtschaft & Steuer", tooltip = "Auktionshaus-Preise, Gilden-Marktplatz, Gildensteuer & Finanzamt", requiredAddons = { "PluribusEconomy" } },
	{ key = "Nav & Guides", short = "4: Guides",      lKey = "TAB_NAV",         icon = "Interface\\Icons\\INV_Misc_Map_01",               title = "Navi & Guides",       tooltip = "NavMesh-Pathfinder, Karten-Pins & 1-60 WoW-Pro Leveling-Guides", requiredAddons = { "PluribusNavigation", "PluribusDB" } },
	{ key = "Raid & Heal",  short = "5: Raid & Heal", lKey = "TAB_HEALBOT",     icon = "Interface\\Icons\\Spell_Holy_FlashHeal",          title = "Raid & HealBot",      tooltip = "Live Raid-Cooldowns, Ready-Check, HealBot & Decursive", requiredAddons = { "PluribusRaid", "PluribusHealer" } },
}
local SIDE_TABS = MAIN_PAGES

local function GetPageIndexByKey(key)
	for i, pg in ipairs(MAIN_PAGES) do
		if pg.key == key then return i end
	end
	return 1
end

-- Direct launcher mapping for integrated PluribusCore modules & PluribusDB
local ADDON_LAUNCHERS = {
	PluribusCore      = function() PluribusMainFrame:OpenToTab("Guild Hub") end,
	HiveNavigation    = function() PluribusMainFrame.navSubTab = "compass" PluribusMainFrame:OpenToTab("Nav & Guides") end,
	HiveGearJudge     = function()
		if _G.PluribusGearAdvisor and _G.PluribusGearAdvisor.OpenCharacterPanel then
			_G.PluribusGearAdvisor:OpenCharacterPanel()
		end
	end,
	HiveInventory     = function()
		if _G.PluribusHiveInventory and _G.PluribusHiveInventory.ToggleBagToolsDrawer then
			_G.PluribusHiveInventory:ToggleBagToolsDrawer()
		end
	end,
	HiveHealBot       = function() PluribusMainFrame:OpenToTab("HealBot") end,
	HiveDBM           = function() if _G.PluribusHiveDBM and _G.PluribusHiveDBM.Toggle then _G.PluribusHiveDBM:Toggle() end end,
	HiveRaidCommand   = function() if _G.PluribusRaidCommand and _G.PluribusRaidCommand.Toggle then _G.PluribusRaidCommand:Toggle() end end,
	HiveCombatMeter   = function() if _G.PluribusCombatMeter and _G.PluribusCombatMeter.Toggle then _G.PluribusCombatMeter:Toggle() end end,
	OfficerDashboard  = function() if _G.PluribusOfficerDashboard and _G.PluribusOfficerDashboard.Toggle then _G.PluribusOfficerDashboard:Toggle() end end,
	HiveGRM           = function() if _G.PluribusHiveGRM and _G.PluribusHiveGRM.Toggle then _G.PluribusHiveGRM:Toggle() end end,
	HiveAtlasLoot     = function() if _G.PluribusHiveAtlasLoot and _G.PluribusHiveAtlasLoot.Toggle then _G.PluribusHiveAtlasLoot:Toggle() end end,
	HiveRestocker     = function() if _G.PluribusHiveRestocker and _G.PluribusHiveRestocker.Toggle then _G.PluribusHiveRestocker:Toggle("restocker") end end,
	HiveForever       = function() if _G.PluribusHiveForever and _G.PluribusHiveForever.Toggle then _G.PluribusHiveForever:Toggle() end end,
	HiveCodex         = function() if _G.PluribusCodex and _G.PluribusCodex.Toggle then _G.PluribusCodex:Toggle() end end,
	HiveMarket        = function() PluribusMainFrame:OpenToTab("Market & Tools") end,
	PluribusDB        = function() if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then _G.PluribusSettingsPanel:Open("Modules & Data") end end,
}

function PluribusMainFrame:LaunchAddon(addonName)
	local fn = ADDON_LAUNCHERS[addonName]
	if fn then
		local ok = pcall(fn)
		if ok then return true end
	end
	if _G.PluribusCommandRegistry and _G.PluribusCommandRegistry.ExecuteCommand then
		local short = addonName:gsub("^Pluribus", ""):lower()
		pcall(function() _G.PluribusCommandRegistry:ExecuteCommand(short, "") end)
	end
	return false
end

function PluribusMainFrame:Create()
	if _G.PluribusMainWindow then
		return _G.PluribusMainWindow
	end

	local UI = _G.PluribusUIFramework
	local mainFrame = UI:CreateFrame("PluribusMainWindow", UIParent, 780, 552, "Pluribus Suite", "Guild Hub")
	mainFrame:SetPoint("CENTER")

	if mainFrame.closeBtn then
		mainFrame.closeBtn:SetScript("OnClick", function()
			mainFrame:Hide()
			if _G.PluribusMessaging then
				pcall(function() _G.PluribusMessaging:Publish("PLURIBUS_WINDOW_HIDDEN", "MainWindow") end)
			end
		end)
	end

	-- Clean Header Controls (Zero Overlap: Title/Sub left | HealthBadge + ErrorLog + CheatSheet '?' + Settings + Close right)
	if mainFrame.header and mainFrame.closeBtn then
		local settingsBtn = UI:CreateButton(mainFrame.header, "Settings", 64, 22, function()
			if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then
				_G.PluribusSettingsPanel:Open()
			end
		end)
		settingsBtn:SetPoint("RIGHT", mainFrame.headerRightAnchor or mainFrame.closeBtn, "LEFT", -4, 0)
		mainFrame.settingsBtn = settingsBtn

		local cheatBtn = UI:CreateButton(mainFrame.header, "?", 24, 22, function()
			if UI and UI.ToggleCheatSheet then
				UI:ToggleCheatSheet()
			end
		end)
		cheatBtn:SetPoint("RIGHT", settingsBtn, "LEFT", -4, 0)
		cheatBtn:HookScript("OnEnter", function(selfB)
			if GameTooltip then
				GameTooltip:SetOwner(selfB, "ANCHOR_BOTTOM")
				GameTooltip:SetText("|cff38bdf8Shortcuts & Befehle Cheat Sheet|r")
				GameTooltip:AddLine("Zeigt alle Befehle, Hotkeys & Minimap-Buttons auf einen Blick.", 0.80, 0.86, 0.94, true)
				GameTooltip:Show()
			end
		end)
		cheatBtn:HookScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		mainFrame.cheatSheetBtn = cheatBtn

		local errBtn = UI:CreateButton(mainFrame.header, "Logs (0)", 72, 22, function()
			if _G.PluribusErrorLogger and _G.PluribusErrorLogger.Toggle then
				_G.PluribusErrorLogger:Toggle()
			end
		end)
		errBtn:SetPoint("RIGHT", cheatBtn, "LEFT", -4, 0)
		mainFrame.errorLogBtn = errBtn

		local function RefreshErrBadge()
			local cnt = (_G.PluribusErrorLogger and _G.PluribusErrorLogger.GetCount) and _G.PluribusErrorLogger:GetCount() or 0
			if cnt > 0 then
				errBtn:SetText(string.format("|cfff87171Err (%d)|r", cnt))
			else
				errBtn:SetText("|cff94a3b8Logs (0)|r")
			end
		end
		RefreshErrBadge()
		if _G.PluribusErrorLogger and _G.PluribusErrorLogger.OnChanged then
			_G.PluribusErrorLogger:OnChanged(RefreshErrBadge)
		end

		if _G.PluribusHiveUI and _G.PluribusHiveUI.CreateHealthBadge then
			local badge = _G.PluribusHiveUI:CreateHealthBadge(mainFrame.header, function()
				if _G.PluribusMainWindow and _G.PluribusMainWindow:IsVisible() then
					PluribusMainFrame:ShowTab(_G.PluribusMainWindow, PluribusMainFrame.currentTab or "Guild Hub")
				end
			end)
			if badge then
				badge:SetPoint("RIGHT", errBtn, "LEFT", -6, 0)
				mainFrame.healthBadge = badge
			end
		end
	end

	-- Clean Pagination Bar (Replaces cluttered multi-window launcher & side tabs)
	local pageBar = CreateFrame("Frame", nil, mainFrame, BackdropTemplateMixin and "BackdropTemplate" or nil)
	pageBar:SetHeight(28)
	pageBar:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 14, -44)
	pageBar:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", -14, -44)
	UI:ApplyBackdrop(pageBar, 0.08, 0.11, 0.17, 0.96, 0.20, 0.27, 0.38, 0.88)
	mainFrame.pageBar = pageBar
	mainFrame.launchBar = pageBar

	local prevPageBtn = UI:CreateButton(pageBar, "<", 24, 22, function()
		local cur = GetPageIndexByKey(PluribusMainFrame.currentTab)
		local prev = cur > 1 and (cur - 1) or #MAIN_PAGES
		PluribusMainFrame:ShowTab(mainFrame, MAIN_PAGES[prev].key)
	end)
	prevPageBtn:SetPoint("LEFT", pageBar, "LEFT", 6, 0)

	local nextPageBtn = UI:CreateButton(pageBar, ">", 24, 22, function()
		local cur = GetPageIndexByKey(PluribusMainFrame.currentTab)
		local nxt = cur < #MAIN_PAGES and (cur + 1) or 1
		PluribusMainFrame:ShowTab(mainFrame, MAIN_PAGES[nxt].key)
	end)
	nextPageBtn:SetPoint("RIGHT", pageBar, "RIGHT", -6, 0)

	local pageCounter = UI:CreateLabel(pageBar, "1/5", 0.66, 0.76, 0.88, "GameFontHighlightSmall")
	pageCounter:SetPoint("RIGHT", nextPageBtn, "LEFT", -6, 0)
	mainFrame.pageCounter = pageCounter

	mainFrame.pageBtns = {}
	mainFrame.sideTabs = {}
	local prevBtn = prevPageBtn
	for idx, def in ipairs(MAIN_PAGES) do
		local pb = UI:CreateButton(pageBar, def.short, 116, 22, function()
			PluribusMainFrame:ShowTab(mainFrame, def.key)
		end)
		pb:SetPoint("LEFT", prevBtn, "RIGHT", 6, 0)
		pb._baseShort = def.short
		pb:HookScript("OnEnter", function(selfB)
			if GameTooltip then
				GameTooltip:SetOwner(selfB, "ANCHOR_BOTTOM")
				GameTooltip:SetText(string.format("|cff38bdf8Seite %d/%d:|r |cffffffff%s|r", idx, #MAIN_PAGES, def.title))
				if def.tooltip then GameTooltip:AddLine(def.tooltip, 0.80, 0.86, 0.94, true) end
				GameTooltip:Show()
			end
		end)
		pb:HookScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		if def.requiredAddons and UI.ApplyModuleAvailabilityToButton then
			UI:ApplyModuleAvailabilityToButton(pb, def.requiredAddons, def.title, { allowClick = true, tooltipAnchor = "ANCHOR_BOTTOM" })
		end
		-- Lightweight SetBadge compatibility for RefreshSideBadges
		function pb:SetBadge(count)
			local n = tonumber(count) or 0
			if n > 0 then
				self:SetText(string.format("%s |cfffbbf24(%d)|r", self._baseShort, n))
			else
				self:SetText(self._baseShort)
			end
		end
		mainFrame.pageBtns[def.key] = pb
		mainFrame.sideTabs[def.key] = pb
		prevBtn = pb
	end

	local contentFrame = CreateFrame("Frame", nil, mainFrame, BackdropTemplateMixin and "BackdropTemplate" or nil)
	contentFrame:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 14, -76)
	contentFrame:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", -14, 14)
	UI:ApplyBackdrop(contentFrame, 0.07, 0.09, 0.14, 0.96, 0.22, 0.28, 0.38, 0.85)
	mainFrame.contentFrame = contentFrame
	self.frame = mainFrame
	if UI.MakeResizable then
		UI:MakeResizable(mainFrame, {
			key = "main",
			minW = 740,
			minH = 480,
			maxW = 1220,
			maxH = 840,
			onResize = function(_, _, isFinal)
				if isFinal and mainFrame:IsVisible() and PluribusMainFrame.currentTab then
					PluribusMainFrame:ShowTab(mainFrame, PluribusMainFrame.currentTab)
				end
			end,
		})
	end

	local cachePending = false
	local marketMetaPending = false
	mainFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
	mainFrame:SetScript("OnEvent", function(selfF, ev, arg1)
		if ev == "GET_ITEM_INFO_RECEIVED" and selfF:IsVisible() then
			local t = PluribusMainFrame.currentTab
			-- Fast surgical path for AH Market & P2P DB: patch ONLY visible rows in-place,
			-- NEVER tear down the tab or steal search input focus!
			if t == "Economy" and PluribusMainFrame.toolsSubTab == "market" then
				local itemID = tonumber(arg1)
				if not marketMetaPending and PluribusMainFrame:HasPendingMarketItem(itemID) then
					marketMetaPending = true
					if C_Timer and C_Timer.After then
						C_Timer.After(0.20, function()
							marketMetaPending = false
							if selfF:IsVisible() and PluribusMainFrame.currentTab == "Economy" and PluribusMainFrame.toolsSubTab == "market" then
								PluribusMainFrame:RefreshVisibleMarketRows()
							end
						end)
					else
						marketMetaPending = false
						PluribusMainFrame:RefreshVisibleMarketRows()
					end
				end
				return
			end
			if not cachePending and (t == "Bags & Bank" or t == "Professions" or t == "GearAdvisor") then
				cachePending = true
				if C_Timer and C_Timer.After then
					C_Timer.After(0.3, function()
						cachePending = false
						if selfF:IsVisible() then
							PluribusMainFrame:ShowTab(selfF, PluribusMainFrame.currentTab)
						end
					end)
				else
					cachePending = false
				end
			end
		end
	end)

	-- Guard against ever opening to a blank content pane
	mainFrame:HookScript("OnShow", function(selfF)
		if not selfF._plbHasRendered then
			PluribusMainFrame:ShowTab(selfF, PluribusMainFrame.currentTab or "Guild Hub")
		end
	end)
	mainFrame:HookScript("OnHide", function()
		if _G.PluribusHiveAuction and _G.PluribusHiveAuction.CancelMarketQuery then
			_G.PluribusHiveAuction:CancelMarketQuery("mainFrame")
		end
	end)

	if _G.PluribusMessaging and _G.PluribusMessaging.Subscribe then
		_G.PluribusMessaging:Subscribe("PLURIBUS_LOCALE_CHANGED", function()
			if _G.PluribusMainWindow and _G.PluribusMainWindow:IsVisible() then
				PluribusMainFrame:ShowTab(_G.PluribusMainWindow, PluribusMainFrame.currentTab or "Guild Hub")
			end
		end)
		local rosterRefreshPending = false
		_G.PluribusMessaging:Subscribe("HIVE_ROSTER_UPDATED", function()
			if _G.PluribusMainWindow and _G.PluribusMainWindow:IsVisible()
				and PluribusMainFrame.currentTab == "Guild Hub"
				and not rosterRefreshPending then
				rosterRefreshPending = true
				local doRefresh = function()
					rosterRefreshPending = false
					if not (_G.PluribusMainWindow and _G.PluribusMainWindow:IsVisible() and PluribusMainFrame.currentTab == "Guild Hub") then
						return
					end
					if PluribusMainFrame.hubSubTab == "roster" and PluribusMainFrame._refreshRosterList then
						pcall(PluribusMainFrame._refreshRosterList)
					elseif PluribusMainFrame.hubSubTab ~= "roster" then
						PluribusMainFrame:ShowTab(_G.PluribusMainWindow, "Guild Hub")
					end
				end
				if C_Timer and C_Timer.After then
					C_Timer.After(0.4, doRefresh)
				else
					doRefresh()
				end
			end
		end)
	end

	self:ShowTab(mainFrame, self.currentTab or "Guild Hub")
	return mainFrame
end

-- Map legacy tab names gracefully so existing slash commands & external links never break
local TAB_ALIASES = {
	["Hive Live"]           = "Guild Hub",
	["Guild Mail"]          = "Guild Hub",
	["Gear Judge"]          = "GearAdvisor",
	["To-Do"]               = "Professions",
	["Shopping"]            = "Professions",
	["Navigation"]          = "Nav & Guides",
	["Guides"]              = "Nav & Guides",
	["Compute"]             = "Nav & Guides",
	["Guild Tax"]           = "Economy",
	["Market & Tools"]      = "Economy",
	["Market & DB"]         = "Economy",
	["Cooldowns"]           = "Raid & Heal",
	["HealBot"]             = "Raid & Heal",
	["Healer"]              = "Raid & Heal",
	["Decursive"]           = "Raid & Heal",
	["HealBot & Decursive"] = "Raid & Heal",
}

local function RenderDisabledAddonNotice(parent, addonName, featureLabel)
	local UI = _G.PluribusUIFramework
	local holder = parent or UIParent
	local state = (UI and UI.GetAddonAvailability) and UI:GetAddonAvailability(addonName) or "disabled"
	local titleLine, subLine
	if state == "missing" then
		titleLine = "|cfff87171" .. tostring(featureLabel) .. " ist nicht installiert|r"
		subLine = "Installiere das AddOn |cff38bdf8" .. tostring(addonName) .. "|r (über CurseForge / Pluribus Suite) und aktiviere es im WoW-AddOn-Menü."
	else
		titleLine = "|cfffbbf24" .. tostring(featureLabel) .. " ist deaktiviert|r"
		subLine = "Aktiviere das AddOn |cff38bdf8" .. tostring(addonName) .. "|r in der WoW-AddOn-Liste (ESC -> AddOns) und führe /reload aus."
	end
	if UI and UI.CreateLabel then
		local t = UI:CreateLabel(holder, titleLine, 0.96, 0.78, 0.25)
		t:SetPoint("CENTER", holder, "CENTER", 0, 14)
		local s = UI:CreateLabel(holder, subLine, 0.75, 0.80, 0.88)
		s:SetPoint("TOP", t, "BOTTOM", 0, -8)
	elseif holder and holder.CreateFontString then
		local fs = holder:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		fs:SetPoint("CENTER", holder, "CENTER", 0, 0)
		fs:SetText(titleLine .. " " .. subLine)
	end
end

function PluribusMainFrame:OpenToTab(tabName)
	local function notifyDisabled(addonName)
		if _G.PluribusCore and _G.PluribusCore.NotifyModuleDisabled then
			_G.PluribusCore:NotifyModuleDisabled(addonName)
		end
	end
	if tabName == "AtlasLoot" then
		if _G.PluribusHiveAtlasLoot and _G.PluribusHiveAtlasLoot.Open then
			_G.PluribusHiveAtlasLoot:Open()
		else
			notifyDisabled("PluribusLoot")
		end
		return
	end
	if tabName == "Restocker" or tabName == "Connoisseur" then
		if _G.PluribusHiveRestocker and _G.PluribusHiveRestocker.Open then
			_G.PluribusHiveRestocker:Open(tabName == "Connoisseur" and "connoisseur" or "restocker")
		else
			notifyDisabled("PluribusInventory")
		end
		return
	end
	if tabName == "DBM" or tabName == "BossMods" then
		if _G.PluribusHiveDBM and _G.PluribusHiveDBM.Open then
			_G.PluribusHiveDBM:Open()
		else
			notifyDisabled("PluribusRaid")
		end
		return
	end
	if tabName == "GRM" or tabName == "GuildRosterManager" then
		if _G.PluribusHiveGRM and _G.PluribusHiveGRM.Open then
			_G.PluribusHiveGRM:Open()
		else
			notifyDisabled("PluribusGuild")
		end
		return
	end
	if tabName == "Bags & Bank" or tabName == "Bags" or tabName == "Taschen" then
		if _G.PluribusHiveInventory and _G.PluribusHiveInventory.OpenBagToolsDrawer then
			_G.PluribusHiveInventory:OpenBagToolsDrawer(self.bagChar)
		elseif _G.PluribusHiveUI and _G.PluribusHiveUI.ToggleInventoryViewer then
			_G.PluribusHiveUI:ToggleInventoryViewer(self.bagChar)
		else
			notifyDisabled("PluribusInventory")
		end
		return
	end
	if tabName == "GearAdvisor" or tabName == "Gear Judge" or tabName == "GearJudge" then
		if _G.PluribusGearAdvisor and _G.PluribusGearAdvisor.OpenCharacterPanel then
			_G.PluribusGearAdvisor:OpenCharacterPanel()
		else
			notifyDisabled("PluribusGear")
		end
		return
	end
	if tabName == "Privacy" or tabName == "Settings" then
		if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then
			_G.PluribusSettingsPanel:Open(tabName == "Privacy" and "HiveMind Sharing" or nil)
		end
		return
	end
	if tabName == "CooldownConfig" then
		if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then
			_G.PluribusSettingsPanel:Open("Raid, DBM & Cooldowns")
		end
		return
	end
	if tabName == "Modules" then
		if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then
			_G.PluribusSettingsPanel:Open("Modules & Data")
		end
		return
	end
	if tabName == "Cooldowns" then
		self.raidHealSubTab = "cooldowns"
	elseif tabName == "HealBot" or tabName == "Healer" or tabName == "Decursive" or tabName == "HealBot & Decursive" then
		self.raidHealSubTab = "healbot"
	elseif tabName == "Market & DB" or tabName == "Market & Tools" then
		self.toolsSubTab = "market"
	elseif tabName == "Guild Tax" or tabName == "Finanzamt" then
		self.toolsSubTab = "tax"
	elseif tabName == "Guild Mail" then
		self.hubSubTab = "mail"
	elseif tabName == "Guides" or tabName == "Compute" then
		self.navSubTab = "guides"
	elseif tabName == "Navigation" then
		self.navSubTab = "compass"
	elseif tabName == "Roster" then
		self.hubSubTab = "roster"
	elseif tabName == "To-Do" or tabName == "Shopping" then
		self.profSubTab = "wishlist"
	end

	if tabName == "Roster" then tabName = "Guild Hub" end

	local resolved = TAB_ALIASES[tabName] or tabName or "Guild Hub"
	local f = self:Create()
	f:Show()
	self:ShowTab(f, resolved)
end

function PluribusMainFrame:HasPendingMarketItem(itemID)
	local mp = self.frame and self.frame._plbMarketPanel
	if not mp or not mp._pendingVisibleItemIDs then return false end
	if itemID == nil then
		return next(mp._pendingVisibleItemIDs) ~= nil
	end
	return mp._pendingVisibleItemIDs[itemID] == true
end

function PluribusMainFrame:RefreshVisibleMarketRows()
	local mp = self.frame and self.frame._plbMarketPanel
	if mp and mp:IsVisible() and mp._RefreshVisibleRowsMetadata then
		mp:_RefreshVisibleRowsMetadata()
	end
end

function PluribusMainFrame:RefreshMarketPanelIfVisible()
	if not self.frame or not self.frame:IsVisible() then return end
	if self.currentTab ~= "Economy" or self.toolsSubTab ~= "market" then return end
	local mp = self.frame._plbMarketPanel
	if mp and mp:IsVisible() and mp._RequestData then
		if mp._UpdateBanner then mp:_UpdateBanner() end
		mp:_RequestData(true)
	end
end

function PluribusMainFrame:RefreshSideBadges(frame, forceSurplus)
	if not frame or not frame.sideTabs then return end
	if frame.sideTabs["Guild Hub"] and _G.PluribusHiveMail then
		local unread = _G.PluribusHiveMail:GetUnreadCount()
		frame.sideTabs["Guild Hub"]:SetBadge(unread, 0.85, 0.62, 0.14)
	end
	if frame.sideTabs["Professions"] and _G.PluribusHiveProfessions then
		local now = GetTime and GetTime() or 0
		local needFresh = forceSurplus or self.currentTab == "Professions" or self.currentTab == "Bags & Bank"
			or (self._surplusBadgeAt == nil) or ((now - self._surplusBadgeAt) >= 10)
		if needFresh then
			self._surplusBadgeCount = #(_G.PluribusHiveProfessions:GetMySurplusMatches() or {})
			self._surplusBadgeAt = now
		end
		frame.sideTabs["Professions"]:SetBadge(self._surplusBadgeCount or 0, 0.12, 0.62, 0.36)
	end
	if frame.sideTabs["Economy"] and _G.PluribusHiveTax then
		local due = _G.PluribusHiveTax:GetBalanceDue()
		local goldDue = math.floor(due / 10000)
		frame.sideTabs["Economy"]:SetBadge(goldDue > 0 and goldDue or 0, 0.82, 0.32, 0.24)
	end
end

function PluribusMainFrame:ShowTab(frame, tabName)
	if not frame or not frame.contentFrame then return end
	if tabName == "Privacy" or tabName == "Settings" then
		if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then
			_G.PluribusSettingsPanel:Open(tabName == "Privacy" and "HiveMind Sharing" or nil)
		end
		return
	end
	tabName = TAB_ALIASES[tabName] or tabName or "Guild Hub"
	-- Bags & GearAdvisor live in their native Bag UI / CharacterFrame — redirect cleanly!
	if tabName == "Bags & Bank" then
		if _G.PluribusHiveInventory and _G.PluribusHiveInventory.OpenBagToolsDrawer then
			_G.PluribusHiveInventory:OpenBagToolsDrawer(self.bagChar)
		end
		return
	end
	if tabName == "GearAdvisor" then
		if _G.PluribusGearAdvisor and _G.PluribusGearAdvisor.OpenCharacterPanel then
			_G.PluribusGearAdvisor:OpenCharacterPanel()
		end
		return
	end
	local UI = _G.PluribusUIFramework
	self.currentTab = tabName
	frame.contentFrame:SetScript("OnUpdate", nil)
	if frame._plbMarketPanel then
		frame._plbMarketPanel:Hide()
	end
	if tabName ~= "Economy" and _G.PluribusHiveAuction and _G.PluribusHiveAuction.CancelMarketQuery then
		_G.PluribusHiveAuction:CancelMarketQuery("mainFrame")
	end
	UI:ClearContainer(frame.contentFrame)
	frame._plbHasRendered = true

	local pgIdx = GetPageIndexByKey(tabName)
	local pgDef = MAIN_PAGES[pgIdx]
	if frame.pageCounter then
		frame.pageCounter:SetText(string.format("%d/%d", pgIdx, #MAIN_PAGES))
	end
	if frame.subtitle and pgDef then
		frame.subtitle:SetText(string.format("Seite %d/%d — %s", pgIdx, #MAIN_PAGES, pgDef.title))
	end
	for _, def in ipairs(MAIN_PAGES) do
		local tab = frame.sideTabs and frame.sideTabs[def.key]
		if tab then
			if tab.SetActiveState then tab:SetActiveState(def.key == tabName) end
			if def.requiredAddons and UI.ApplyModuleAvailabilityToButton then
				UI:ApplyModuleAvailabilityToButton(tab, def.requiredAddons, def.title, { allowClick = true, tooltipAnchor = "ANCHOR_BOTTOM" })
			end
		end
	end
	if frame.healthBadge and frame.healthBadge.Refresh then
		frame.healthBadge:Refresh()
	end
	self:RefreshSideBadges(frame)

	local ok, err = pcall(function()
		if tabName == "Guild Hub" then
			self:ShowGuildHubTab(frame)
		elseif tabName == "Professions" then
			self:ShowProfessionsTab(frame)
		elseif tabName == "Economy" then
			self:ShowMarketToolsTab(frame)
		elseif tabName == "Nav & Guides" then
			self:ShowNavigationTab(frame)
		elseif tabName == "Raid & Heal" then
			self:ShowRaidHealTab(frame)
		else
			self:ShowGuildHubTab(frame)
		end
	end)

	if not ok then
		if _G.PluribusErrorLogger and _G.PluribusErrorLogger.Record then
			_G.PluribusErrorLogger:Record("TAB_RENDER_ERROR", tostring(tabName) .. ": " .. tostring(err), "", true)
		end
		local errCard = UI:CreateBannerCard(frame.contentFrame, 720, 66, "Interface\\Icons\\INV_Misc_QuestionMark",
			"|cfff87171Tab Render Recovery (" .. tostring(tabName) .. ")|r",
			tostring(err or "Unknown error"):sub(1, 95), 0.88, 0.26, 0.28, 198)
		errCard:SetPoint("TOPLEFT", frame.contentFrame, "TOPLEFT", 14, -14)
		local retryBtn = UI:CreateButton(errCard, "Reload Tab", 88, 24, function()
			PluribusMainFrame:ShowTab(frame, tabName)
		end, true)
		retryBtn:SetPoint("RIGHT", errCard, "RIGHT", -10, 0)
		local logBtn = UI:CreateButton(errCard, "Error Log", 82, 24, function()
			if _G.PluribusErrorLogger and _G.PluribusErrorLogger.Open then
				_G.PluribusErrorLogger:Open()
			end
		end)
		logBtn:SetPoint("RIGHT", retryBtn, "LEFT", -6, 0)
	end

	-- Re-apply subtree frame levels so newly built cards/scrollframes ALWAYS render cleanly above contentFrame!
	UI:BringToFront(frame)
end

-- ============================================================================
-- TAB 1: GUILD HUB (Overview: LFG & Feed | Member Roster & Addon Version Check)
-- ============================================================================
function PluribusMainFrame:ShowGuildHubTab(frame)
	local UI = _G.PluribusUIFramework
	local p = frame.contentFrame
	self._refreshRosterList = nil

	local roster, rStats = {}, { total = 0, online = 0, withAddon = 0, withAddonOnline = 0, current = 0, outdated = 0, none = 0, latestVersion = "2.2.0", isSelfOutdated = false }
	if _G.PluribusHive and _G.PluribusHive.GetGuildMemberRoster then
		roster, rStats = _G.PluribusHive:GetGuildMemberRoster()
	end

	local function SwitchHub(sub)
		PluribusMainFrame.hubSubTab = sub
		PluribusMainFrame:ShowTab(frame, "Guild Hub")
	end

	-- Clean top subtab bar: Übersicht | Roster & GRM | Gilden-Post | CLM & DKP | Votes + Officer Console + SOS
	local bOverview = UI:CreateButton(p, L("HUB_SUB_OVERVIEW"), 86, 24, function() SwitchHub("overview") end)
	bOverview:SetPoint("TOPLEFT", p, "TOPLEFT", 12, -10)
	bOverview:SetActiveState(self.hubSubTab ~= "roster" and self.hubSubTab ~= "mail" and self.hubSubTab ~= "clm" and self.hubSubTab ~= "votes")

	local rosterBtnLabel = string.format("Roster (%d/%d)", rStats.withAddon or 0, rStats.total or 0)
	local bRoster = UI:CreateButton(p, rosterBtnLabel, 118, 24, function()
		if _G.PluribusHive and _G.PluribusHive.RequestVersionCheck then
			_G.PluribusHive:RequestVersionCheck()
		end
		SwitchHub("roster")
	end)
	bRoster:SetPoint("LEFT", bOverview, "RIGHT", 5, 0)
	bRoster:SetActiveState(self.hubSubTab == "roster")

	local unreadMail = (_G.PluribusHiveMail and _G.PluribusHiveMail.GetUnreadCount) and _G.PluribusHiveMail:GetUnreadCount() or 0
	local mailLbl = unreadMail > 0 and string.format("Post |cfffbbf24(%d)|r", unreadMail) or "Gilden-Post"
	local bMail = UI:CreateButton(p, mailLbl, 90, 24, function() SwitchHub("mail") end)
	bMail:SetPoint("LEFT", bRoster, "RIGHT", 5, 0)
	bMail:SetActiveState(self.hubSubTab == "mail")
	if UI.ApplyModuleAvailabilityToButton then
		UI:ApplyModuleAvailabilityToButton(bMail, "PluribusGuild", "Gilden-Post", { allowClick = true })
	end

	local bClm = UI:CreateButton(p, "CLM & DKP", 82, 24, function() SwitchHub("clm") end)
	bClm:SetPoint("LEFT", bMail, "RIGHT", 5, 0)
	bClm:SetActiveState(self.hubSubTab == "clm")
	if UI.ApplyModuleAvailabilityToButton then
		UI:ApplyModuleAvailabilityToButton(bClm, "PluribusGuild", "CLM & DKP", { allowClick = true })
	end

	local pendingVotes = (_G.PluribusHiveVotes and _G.PluribusHiveVotes.GetPendingVoteCount) and _G.PluribusHiveVotes:GetPendingVoteCount() or 0
	local votesLbl = pendingVotes > 0 and string.format("Votes |cfffbbf24(%d)|r", pendingVotes) or "Votes"
	local bVotes = UI:CreateButton(p, votesLbl, 92, 24, function() SwitchHub("votes") end)
	bVotes:SetPoint("LEFT", bClm, "RIGHT", 5, 0)
	bVotes:SetActiveState(self.hubSubTab == "votes")
	if UI.ApplyModuleAvailabilityToButton then
		UI:ApplyModuleAvailabilityToButton(bVotes, "PluribusGuild", "Swarm Votes", { allowClick = true })
	end

	local sosBtn = UI:CreateButton(p, "SOS", 52, 24, function()
		if _G.PluribusHiveDistress then
			local sent = _G.PluribusHiveDistress:BroadcastSOS(true)
			if not sent and _G.PluribusUtils then
				_G.PluribusUtils:Warning(L("SOS_OPEN_WORLD_ONLY"), "Hive")
			end
			PluribusMainFrame:ShowTab(frame, "Guild Hub")
		end
	end)
	sosBtn:SetPoint("TOPRIGHT", p, "TOPRIGHT", -12, -10)

	local officerBtn = UI:CreateButton(p, "Officer Console", 104, 24, function()
		if _G.PluribusOfficerDashboard and _G.PluribusOfficerDashboard.Show then
			_G.PluribusOfficerDashboard:Show()
		end
	end)
	officerBtn:SetPoint("RIGHT", sosBtn, "LEFT", -5, 0)
	if UI.ApplyModuleAvailabilityToButton then
		UI:ApplyModuleAvailabilityToButton(officerBtn, "PluribusGuild", "Officer Console")
	end

	if self.hubSubTab == "mail" then
		local mailHost = CreateFrame("Frame", nil, p)
		mailHost:SetPoint("TOPLEFT", p, "TOPLEFT", 0, -34)
		mailHost:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", 0, 0)
		self:ShowGuildMailTab(frame, mailHost)
		return
	end

	-- ========================================================================
	-- SUBTAB D: SWARM DECISIONS (WEIGHTED GUILD VOTING BY RANK)
	-- ========================================================================
	if self.hubSubTab == "votes" then
		if _G.PluribusHiveVotes and _G.PluribusHiveVotes.RenderInto then
			local voteHost = CreateFrame("Frame", nil, p)
			voteHost:SetPoint("TOPLEFT", p, "TOPLEFT", 12, -40)
			voteHost:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -12, 8)
			_G.PluribusHiveVotes:RenderInto(voteHost, 728, 412, function()
				PluribusMainFrame:ShowTab(frame, "Guild Hub")
			end)
		else
			RenderDisabledAddonNotice(p, "PluribusGuild", "Swarm Votes")
		end
		return
	end

	-- ========================================================================
	-- SUBTAB C: INTEGRATED CORELOOTMANAGER (CLM) COCKPIT
	-- ========================================================================
	if self.hubSubTab == "clm" then
		if _G.PluribusRaidCommand and _G.PluribusRaidCommand.RenderCLMInto then
			local clmHost = CreateFrame("Frame", nil, p)
			clmHost:SetPoint("TOPLEFT", p, "TOPLEFT", 12, -40)
			clmHost:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -12, 8)
			_G.PluribusRaidCommand:RenderCLMInto(clmHost, 728, 412, function()
				PluribusMainFrame:ShowTab(frame, "Guild Hub")
			end)
		else
			RenderDisabledAddonNotice(p, "PluribusRaid", "CoreLootManager (CLM)")
		end
		return
	end

	-- ========================================================================
	-- SUBTAB B: UNIFIED GUILD ROSTER + INTEGRATED GRM (MAIN/TWINKS/SAFE/NOTES)
	-- ========================================================================
	if self.hubSubTab == "roster" then
		local grm = _G.PluribusHiveGRM
		local sumCard = UI:CreateCard(p, 728, 38)
		sumCard:SetPoint("TOPLEFT", p, "TOPLEFT", 12, -42)

		local sumText = UI:CreateLabel(sumCard, L("ROSTER_SUMMARY",
			rStats.online or 0, rStats.total or 0,
			rStats.current or 0, rStats.outdated or 0, rStats.none or 0,
			tostring(rStats.latestVersion or "2.2.0")), 0.90, 0.94, 0.98, "GameFontHighlightSmall")
		sumText:SetPoint("LEFT", sumCard, "LEFT", 10, 0)

		local checkBtn = UI:CreateButton(sumCard, "Versionen", 76, 22, function()
			if _G.PluribusHive and _G.PluribusHive.RequestVersionCheck then
				_G.PluribusHive:RequestVersionCheck()
			end
			if PluribusMainFrame._refreshRosterList then
				PluribusMainFrame._refreshRosterList()
			end
		end, true)
		checkBtn:SetPoint("RIGHT", sumCard, "RIGHT", -8, 0)

		local grmInactBtn = UI:CreateButton(sumCard, "Inaktiv/Ban", 78, 22, function()
			if grm and grm.Open then grm:Open("inactive") end
		end)
		grmInactBtn:SetPoint("RIGHT", checkBtn, "LEFT", -4, 0)

		local grmLogBtn = UI:CreateButton(sumCard, "Verlauf", 58, 22, function()
			if grm and grm.Open then grm:Open("log") end
		end)
		grmLogBtn:SetPoint("RIGHT", grmInactBtn, "LEFT", -4, 0)

		local grmAltsBtn = UI:CreateButton(sumCard, "Twinks", 56, 22, function()
			if grm and grm.Open then grm:Open("alts") end
		end)
		grmAltsBtn:SetPoint("RIGHT", grmLogBtn, "LEFT", -4, 0)

		-- Search & Filter bar (OUTSIDE scroll content so typing never loses focus!)
		local toolCard = UI:CreateCard(p, 728, 36)
		toolCard:SetPoint("TOPLEFT", sumCard, "BOTTOMLEFT", 0, -6)

		local sLbl = UI:CreateLabel(toolCard, L("SEARCH"), 0.78, 0.85, 0.94, "GameFontHighlightSmall")
		sLbl:SetPoint("LEFT", toolCard, "LEFT", 10, 0)

		local searchBox = UI:CreateInputBox(toolCard, 152, 22)
		searchBox:SetPoint("LEFT", sLbl, "RIGHT", 6, 0)
		searchBox:SetText(self.rosterSearchQuery or "")

		local filterDefs = {
			{ key = "ALL",      label = L("ROSTER_FILTER_ALL"),      w = 48 },
			{ key = "ONLINE",   label = L("ROSTER_FILTER_ONLINE"),   w = 68 },
			{ key = "ALTS",     label = "Twinks",                    w = 56 },
			{ key = "CURRENT",  label = L("ROSTER_FILTER_CURRENT"),  w = 66 },
			{ key = "OUTDATED", label = L("ROSTER_FILTER_OUTDATED"), w = 68 },
			{ key = "NONE",     label = L("ROSTER_FILTER_NONE"),     w = 74 },
		}
		local filterBtns = {}
		local prevBtn = searchBox

		local scroll = UI:CreateScrollFrame(p, "PluribusHubRosterScroll", 728, 322)
		scroll:SetPoint("TOPLEFT", toolCard, "BOTTOMLEFT", 0, -6)

		local function RenderRosterRows()
			local curRoster, curStats = {}, rStats
			if _G.PluribusHive and _G.PluribusHive.GetGuildMemberRoster then
				curRoster, curStats = _G.PluribusHive:GetGuildMemberRoster()
			end
			sumText:SetText(L("ROSTER_SUMMARY",
				curStats.online or 0, curStats.total or 0,
				curStats.current or 0, curStats.outdated or 0, curStats.none or 0,
				tostring(curStats.latestVersion or "2.2.0")))

			for k, fb in pairs(filterBtns) do
				fb:SetActiveState((PluribusMainFrame.rosterFilter or "ALL") == k)
			end

			UI:ClearContainer(scroll.content)
			local q = (PluribusMainFrame.rosterSearchQuery or ""):lower():match("^%s*(.-)%s*$")
			local mode = PluribusMainFrame.rosterFilter or "ALL"
			local y = -2
			local shown = 0

			-- Inline GRM Quick Editor right inside Pluribus Roster when a member is selected!
			if PluribusMainFrame.rosterSelectedGrm and grm and grm.RenderInlineQuickEditor then
				local edCard = grm:RenderInlineQuickEditor(scroll.content, 698, PluribusMainFrame.rosterSelectedGrm, function()
					RenderRosterRows()
				end, function()
					PluribusMainFrame.rosterSelectedGrm = nil
					RenderRosterRows()
				end)
				if edCard then
					edCard:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 2, y)
					y = y - 98
				end
			end

			if curStats.isSelfOutdated then
				local warn = UI:CreateBannerCard(scroll.content, 698, 42, "Interface\\Icons\\INV_Misc_Bell_01",
					"|cfffbbf24" .. L("HIVE_OUTDATED_SELF", tostring(_G.PluribusHive.version or "2.2.0"), tostring(curStats.latestVersion or "2.2.0")) .. "|r",
					"Bitte aktualisiere dein Pluribus Addon-Paket.", 0.96, 0.72, 0.14)
				warn:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 2, y)
				y = y - 48
			end

			for _, m in ipairs(curRoster) do
				local gSum = (grm and grm.GetMemberSummary) and grm:GetMemberSummary(m.name) or nil
				local passFilter = (mode == "ALL")
					or (mode == "ONLINE" and m.online)
					or (mode == "ALTS" and gSum and gSum.mainName ~= nil)
					or (mode == "CURRENT" and m.addonStatus == "CURRENT")
					or (mode == "OUTDATED" and m.addonStatus == "OUTDATED")
					or (mode == "NONE" and m.addonStatus == "NONE")

				if passFilter and q ~= "" then
					local hay = (tostring(m.name or "") .. " " .. tostring(m.rank or "") .. " " .. tostring(m.zone or "") .. " " .. tostring(m.addonVersion or "") .. " " .. tostring(gSum and gSum.mainName or "") .. " " .. tostring(gSum and gSum.customNote or "")):lower()
					if not hay:find(q, 1, true) then
						passFilter = false
					end
				end

				if passFilter then
					shown = shown + 1
					local row = UI:CreateListRow(scroll.content, 698, 30, shown, function()
						if PluribusMainFrame.rosterSelectedGrm == m.name then
							PluribusMainFrame.rosterSelectedGrm = nil
						else
							PluribusMainFrame.rosterSelectedGrm = m.name
						end
						RenderRosterRows()
					end)
					row:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 2, y)

					-- Online/Offline indicator dot
					local dot = row:CreateTexture(nil, "OVERLAY")
					dot:SetSize(7, 7)
					dot:SetPoint("LEFT", row, "LEFT", 6, 0)
					if dot.SetColorTexture then
						if m.online then dot:SetColorTexture(0.29, 0.87, 0.50, 1)
						else dot:SetColorTexture(0.45, 0.50, 0.58, 0.7) end
					else
						dot:SetTexture("Interface\\Buttons\\WHITE8X8")
						if m.online then dot:SetVertexColor(0.29, 0.87, 0.50, 1)
						else dot:SetVertexColor(0.45, 0.50, 0.58, 0.7) end
					end

					local cIcon = UI:CreateClassIcon(row, m.class, 20)
					cIcon:SetPoint("LEFT", dot, "RIGHT", 5, 0)

					local _, _, _, hex = UI:GetClassColor(m.class)
					local grmBadge = ""
					if gSum then
						if gSum.mainName then
							grmBadge = " |cff38bdf8[" .. gSum.mainName .. "]|r"
						elseif (gSum.altsCount or 0) > 0 then
							grmBadge = " |cff4ade80(+" .. gSum.altsCount .. ")|r"
						end
						if gSum.safe then grmBadge = grmBadge .. " |cff4ade80[S]|r" end
						if gSum.isBanned then grmBadge = grmBadge .. " |cfff87171[BAN]|r" end
					end
					local nameStr = string.format("%s%s|r |cff94a3b8Lv%d|r%s", hex, m.name, m.level or 0, grmBadge)
					local lName = UI:CreateLabel(row, nameStr)
					lName:SetPoint("LEFT", cIcon, "RIGHT", 6, 0)
					lName:SetWidth(206)
					if lName.SetWordWrap then lName:SetWordWrap(false) end

					-- Rank + Zone / GRM Note preview
					local locText = m.online
						and ((m.zone and m.zone ~= "") and m.zone or L("ROSTER_ONLINE"))
						or ("|cff64748b" .. L("ROSTER_OFFLINE") .. "|r")
					local noteHint = (gSum and gSum.customNote and gSum.customNote ~= "") and (" |cff94a3b8* " .. gSum.customNote:sub(1, 14) .. "|r") or ""
					local metaStr = (m.rank and m.rank ~= "")
						and string.format("|cff94a3b8%s|r · %s%s", m.rank:sub(1, 12), locText, noteHint)
						or (locText .. noteHint)
					local lMeta = UI:CreateLabel(row, metaStr, 0.72, 0.80, 0.90, "GameFontHighlightSmall")
					lMeta:SetPoint("LEFT", lName, "RIGHT", 4, 0)
					lMeta:SetWidth(164)
					if lMeta.SetWordWrap then lMeta:SetWordWrap(false) end

					-- Color-coded Addon Status Badge
					local statusText
					if m.addonStatus == "CURRENT" then
						statusText = string.format("|cff4ade80v%s|r", tostring(m.addonVersion))
					elseif m.addonStatus == "OUTDATED" then
						statusText = string.format("|cfffbbf24v%s!|r", tostring(m.addonVersion))
					else
						statusText = "|cfff87171-|r"
					end
					local lStatus = UI:CreateLabel(row, statusText, 1, 1, 1, "GameFontHighlightSmall")
					lStatus:SetPoint("LEFT", lMeta, "RIGHT", 4, 0)
					lStatus:SetWidth(58)
					if lStatus.SetWordWrap then lStatus:SetWordWrap(false) end

					-- Right quick actions: GRM | Bags | Mail | Invite
					local grmBtn = UI:CreateButton(row, "GRM", 40, 20, function()
						PluribusMainFrame.rosterSelectedGrm = (PluribusMainFrame.rosterSelectedGrm == m.name) and nil or m.name
						RenderRosterRows()
					end, PluribusMainFrame.rosterSelectedGrm == m.name)
					grmBtn:SetPoint("RIGHT", row, "RIGHT", -5, 0)

					local rightAnchor = grmBtn
					if not m.isSelf then
						local mailBtn = UI:CreateButton(row, "Mail", 38, 20, function()
							if _G.PluribusHiveMail then _G.PluribusHiveMail:OpenComposer(m.name, "Hallo " .. m.name, "") end
						end)
						mailBtn:SetPoint("RIGHT", rightAnchor, "LEFT", -3, 0)
						rightAnchor = mailBtn

						if m.online then
							local invBtn = UI:CreateButton(row, "Inv", 34, 20, function()
								if C_PartyInfo and C_PartyInfo.InviteUnit then
									pcall(C_PartyInfo.InviteUnit, m.rawName or m.name)
								elseif InviteUnit then
									pcall(InviteUnit, m.rawName or m.name)
								end
							end, m.addonStatus ~= "NONE")
							invBtn:SetPoint("RIGHT", rightAnchor, "LEFT", -3, 0)
							rightAnchor = invBtn
						end
					end

					if m.addonStatus ~= "NONE" then
						local bagBtn = UI:CreateButton(row, "Bags", 40, 20, function()
							PluribusMainFrame.bagChar = m.name
							PluribusMainFrame:ShowTab(frame, "Bags & Bank")
						end)
						bagBtn:SetPoint("RIGHT", rightAnchor, "LEFT", -3, 0)
					end

					y = y - 32
				end
			end

			if shown == 0 then
				local em = UI:CreateLabel(scroll.content, L("ROSTER_EMPTY"), 0.68, 0.78, 0.88)
				em:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 10, -14)
			end
			scroll.content:SetHeight(math.max(304, math.abs(y) + 12))
		end

		for _, fd in ipairs(filterDefs) do
			local btn = UI:CreateButton(toolCard, fd.label, fd.w, 22, function()
				PluribusMainFrame.rosterFilter = fd.key
				RenderRosterRows()
			end)
			btn:SetPoint("LEFT", prevBtn, "RIGHT", prevBtn == searchBox and 8 or 3, 0)
			filterBtns[fd.key] = btn
			prevBtn = btn
		end

		searchBox:SetScript("OnTextChanged", function(selfBox)
			PluribusMainFrame.rosterSearchQuery = selfBox:GetText() or ""
			RenderRosterRows()
		end)

		self._refreshRosterList = RenderRosterRows
		RenderRosterRows()
		return
	end

	-- ========================================================================
	-- SUBTAB A: GUILD HUB OVERVIEW (Online Peers w/ Version Badge + LFG & Feed)
	-- ========================================================================
	local members = (_G.PluribusHive and _G.PluribusHive:GetOnlineMembers()) or {}
	local lfgPosts = (_G.PluribusHiveLFG and _G.PluribusHiveLFG:GetActivePosts()) or {}
	local latestVer = rStats.latestVersion or (_G.PluribusHive and _G.PluribusHive.version) or "2.2.0"

	local postCard = UI:CreateCard(p, 728, 40)
	postCard:SetPoint("TOPLEFT", p, "TOPLEFT", 12, -42)

	local lfgLbl = UI:CreateLabel(postCard, "|cff38bdf8LFG Activity:|r", 1, 1, 1)
	lfgLbl:SetPoint("LEFT", postCard, "LEFT", 10, 0)

	local actBox = UI:CreateInputBox(postCard, 212, 22)
	actBox:SetPoint("LEFT", lfgLbl, "RIGHT", 8, 0)
	actBox:SetText("Strat UD / BRD / Raid")

	local roleBox = UI:CreateInputBox(postCard, 72, 22)
	roleBox:SetPoint("LEFT", actBox, "RIGHT", 6, 0)
	roleBox:SetText("ANY")

	local postLfgBtn = UI:CreateButton(postCard, "Post Smart LFG", 118, 22, function()
		if _G.PluribusHiveLFG then
			_G.PluribusHiveLFG:PostLFG(actBox:GetText(), roleBox:GetText())
			PluribusMainFrame:ShowTab(frame, "Guild Hub")
		end
	end, true)
	postLfgBtn:SetPoint("LEFT", roleBox, "RIGHT", 6, 0)

	local hasOwnLfg = _G.PluribusHiveLFG and _G.PluribusHiveLFG.HasOwnPost and _G.PluribusHiveLFG:HasOwnPost()
	local delLfgBtn = UI:CreateButton(postCard, "LFG entfernen", 104, 22, function()
		if _G.PluribusHiveLFG and _G.PluribusHiveLFG.RemovePost then
			local removed = _G.PluribusHiveLFG:RemovePost(nil, true)
			if not removed then
				UI:ShowNotification("|cfffbbf24Kein eigener aktiver Smart-LFG-Eintrag vorhanden.|r", 2.4)
			end
			PluribusMainFrame:ShowTab(frame, "Guild Hub")
		end
	end)
	delLfgBtn:SetPoint("LEFT", postLfgBtn, "RIGHT", 6, 0)
	if not hasOwnLfg then delLfgBtn:SetAlpha(0.50) end

	-- Left Column: Online Hive Peers with Class Crests, Version Badge + Instant Sync / Letter / GPS Actions
	local leftCard = UI:CreateCard(p, 360, 356, string.format("Online Peers (%d) · Gilde: %d/%d", #members, rStats.withAddon or 0, rStats.total or 0))
	leftCard:SetPoint("TOPLEFT", postCard, "BOTTOMLEFT", 0, -8)

	local syncPeersBtn = UI:CreateButton(leftCard, "Gilde Sync", 74, 20, function()
		if _G.PluribusHive and _G.PluribusHive.ForcePeerDiscovery then
			local res = _G.PluribusHive:ForcePeerDiscovery()
			if not res.inGuild then
				UI:ShowNotification("|cfffbbf24Du bist aktuell in keiner Gilde — Sync nur für Gruppe/Raid gesendet.|r", 3.2)
			elseif (res.failed or 0) > 0 and res.lastError then
				UI:ShowNotification(string.format("|cfffbbf24Gilden-Sync gesendet (%d Peers) · Hinweis: Fehlercode %s|r", res.peersOnline or 0, tostring(res.lastError)), 3.5)
			else
				UI:ShowNotification(string.format("|cff4ade80Gilden-Sync gesendet · %d andere Pluribus-Spieler online.|r", res.peersOnline or 0), 3.0)
			end
			if C_Timer and C_Timer.After then
				C_Timer.After(1.6, function()
					if _G.PluribusMainWindow and _G.PluribusMainWindow:IsVisible() and PluribusMainFrame.currentTab == "Guild Hub" then
						PluribusMainFrame:ShowTab(_G.PluribusMainWindow, "Guild Hub")
					end
				end)
			end
		end
	end, true)
	syncPeersBtn:SetPoint("TOPRIGHT", leftCard, "TOPRIGHT", -6, -4)

	local leftScroll = UI:CreateScrollFrame(leftCard, "PluribusHubMembersScroll", 344, 320)
	leftScroll:SetPoint("TOPLEFT", leftCard, "TOPLEFT", 8, -28)
	local ly = -2

	for idx, m in ipairs(members) do
		local row = UI:CreateListRow(leftScroll.content, 318, 30, idx, function()
			PluribusMainFrame.bagChar = m.name
			PluribusMainFrame:ShowTab(frame, "Bags & Bank")
		end)
		row:SetPoint("TOPLEFT", leftScroll.content, "TOPLEFT", 0, ly)

		local cIcon = UI:CreateClassIcon(row, m.class, 22)
		cIcon:SetPoint("LEFT", row, "LEFT", 5, 0)

		local _, _, _, hex = UI:GetClassColor(m.class)
		local ver = m.version or (_G.PluribusHive and _G.PluribusHive.version) or "2.2.0"
		local isOutdated = _G.PluribusHive and _G.PluribusHive.CompareVersions and _G.PluribusHive:CompareVersions(ver, latestVer) < 0
		local verTag = isOutdated and (" |cfffbbf24v" .. ver .. "!|r") or (" |cff4ade80v" .. ver .. "|r")
		local rightPad = m.isSelf and -8 or -92
		local l1 = UI:CreateLabel(row, string.format("%s%s|r |cff94a3b8Lv%d|r%s", hex, m.name, m.level or 60, verTag))
		l1:SetPoint("TOPLEFT", cIcon, "TOPRIGHT", 6, -1)
		l1:SetPoint("RIGHT", row, "RIGHT", rightPad, 0)
		if l1.SetWordWrap then l1:SetWordWrap(false) end

		local l2 = UI:CreateLabel(row, tostring(m.zone or "Azeroth"), 0.68, 0.78, 0.88, "GameFontHighlightSmall")
		l2:SetPoint("BOTTOMLEFT", cIcon, "BOTTOMRIGHT", 6, 1)
		l2:SetPoint("RIGHT", row, "RIGHT", rightPad, 0)
		if l2.SetWordWrap then l2:SetWordWrap(false) end

		if not m.isSelf then
			local mailBtn = UI:CreateButton(row, "Mail", 42, 20, function()
				if _G.PluribusHiveMail then _G.PluribusHiveMail:OpenComposer(m.name, "Hello " .. m.name, "") end
			end)
			mailBtn:SetPoint("RIGHT", row, "RIGHT", -4, 0)

			local gpsBtn = UI:CreateButton(row, "GPS", 38, 20, function()
				if _G.PluribusNavigationUI then
					_G.PluribusNavigationUI:SetWaypoint(m.name, m.zone or "Azeroth", (m.x or 0.5) * 100, (m.y or 0.5) * 100, m.mapID)
				end
			end, true)
			gpsBtn:SetPoint("RIGHT", mailBtn, "LEFT", -3, 0)
		end
		ly = ly - 32
	end

	local overlaps = (_G.PluribusHiveDistress and _G.PluribusHiveDistress:GetGuildmatesOnSameQuest()) or {}
	if #overlaps > 0 then
		ly = ly - 6
		local oHdr = UI:CreateLabel(leftScroll.content, "|cff4ade80Same-Quest Guildmates:|r")
		oHdr:SetPoint("TOPLEFT", leftScroll.content, "TOPLEFT", 4, ly)
		ly = ly - 18
		for _, o in ipairs(overlaps) do
			local oLbl = UI:CreateLabel(leftScroll.content, string.format("• %s — %s", o.member, o.questTitle:sub(1, 28)), 0.80, 0.96, 0.84)
			oLbl:SetPoint("TOPLEFT", leftScroll.content, "TOPLEFT", 6, ly)
			ly = ly - 16
		end
	end
	leftScroll.content:SetHeight(math.max(304, math.abs(ly) + 12))

	-- Right Column: Active Guild LFG & Live Activity Feed
	local rightCard = UI:CreateCard(p, 360, 356, "Live Guild Feed (LFG · Rares · Mail · Tax · SOS)")
	rightCard:SetPoint("TOPLEFT", leftCard, "TOPRIGHT", 8, 0)
	local rightScroll = UI:CreateScrollFrame(rightCard, "PluribusHubFeedScroll", 344, 320)
	rightScroll:SetPoint("TOPLEFT", rightCard, "TOPLEFT", 8, -28)
	local ry = -2

	local selfShortName = PluribusHive and PluribusHive.GetPlayerShortName and PluribusHive:GetPlayerShortName() or ""
	for idx, post in ipairs(lfgPosts) do
		local isOwn = (post.sender == selfShortName)
		local row = UI:CreateListRow(rightScroll.content, 318, 32, idx, function()
			if not isOwn and SendChatMessage then
				pcall(SendChatMessage, "Hey! Invite for " .. post.activity .. "?", "WHISPER", nil, post.sender)
			end
		end)
		row:SetPoint("TOPLEFT", rightScroll.content, "TOPLEFT", 0, ry)
		local l1 = UI:CreateLabel(row, "|cff38bdf8[LFG]|r " .. post.sender .. ": " .. tostring(post.activity):sub(1, 22))
		l1:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -3)
		l1:SetPoint("RIGHT", row, "RIGHT", isOwn and -38 or -6, 0)
		if l1.SetWordWrap then l1:SetWordWrap(false) end
		local subTxt = isOwn
			and ("Lv " .. (post.minLevel or 1) .. "-" .. (post.maxLevel or 60) .. " · Eigener Post")
			or ("Lv " .. (post.minLevel or 1) .. "-" .. (post.maxLevel or 60) .. " · Klick zum Flüstern")
		local l2 = UI:CreateLabel(row, subTxt, 0.58, 0.72, 0.86, "GameFontHighlightSmall")
		l2:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 6, 2)
		if isOwn then
			local rmBtn = UI:CreateButton(row, "X", 26, 20, function()
				if _G.PluribusHiveLFG and _G.PluribusHiveLFG.RemovePost then
					_G.PluribusHiveLFG:RemovePost(post.sender, true)
					PluribusMainFrame:ShowTab(frame, "Guild Hub")
				end
			end)
			rmBtn:SetPoint("RIGHT", row, "RIGHT", -5, 0)
		end
		ry = ry - 34
	end

	local feed = (_G.PluribusHive and _G.PluribusHive.recentEvents) or {}
	for i, ev in ipairs(feed) do
		if i > 20 then break end
		local col = (ev.category == "SOS" and "|cfff87171")
			or (ev.category == "RARE" and "|cfffbbf24")
			or (ev.category == "TAX" and "|cff4ade80")
			or (ev.category == "MAIL" and "|cfffbbf24")
			or (ev.category == "VOTE" and "|cffa78bfa")
			or "|cff38bdf8"
		local lbl = UI:CreateLabel(rightScroll.content, col .. "[" .. ev.category .. "]|r " .. tostring(ev.text):sub(1, 48))
		lbl:SetPoint("TOPLEFT", rightScroll.content, "TOPLEFT", 4, ry)
		ry = ry - 18
	end
	if #lfgPosts == 0 and #feed == 0 then
		local empty = UI:CreateLabel(rightScroll.content, "HiveMind ist online und bereit.\nGilden-LFG, Rares, SOS, Post & Steuern erscheinen hier live.", 0.65, 0.72, 0.82)
		empty:SetPoint("TOPLEFT", rightScroll.content, "TOPLEFT", 6, -8)
		empty:SetWidth(310)
	end
	rightScroll.content:SetHeight(math.max(304, math.abs(ry) + 12))
end

-- ============================================================================
-- TAB 2: BAGS & BANK (Visual Icon Grid + Class Crests + Cross-Guild Search)
-- ============================================================================
function PluribusMainFrame:ShowBagsTab(frame)
	local UI = _G.PluribusUIFramework
	local p = frame.contentFrame
	if not _G.PluribusHiveInventory then
		RenderDisabledAddonNotice(p, "PluribusInventory", "Bags & Bank Viewer")
		return
	end

	local chars = _G.PluribusHiveInventory:GetInspectableCharacters()
	if not self.bagChar and #chars > 0 then self.bagChar = chars[1].name end

	local searchLbl = UI:CreateLabel(p, "Search:", 0.75, 0.82, 0.90)
	searchLbl:SetPoint("TOPLEFT", p, "TOPLEFT", 14, -18)
	local searchBox = UI:CreateInputBox(p, 196, 24)
	searchBox:SetPoint("LEFT", searchLbl, "RIGHT", 6, 0)

	local fAll, fBags, fBank, itemScroll, summaryLbl

	-- Helper: Sell all Poor (gray) junk items via unified HiveInventory handler (auto-runs at vendors too!)
	local function SellGrayJunk()
		if _G.PluribusHiveInventory and _G.PluribusHiveInventory.SellGrayTrash then
			_G.PluribusHiveInventory:SellGrayTrash(false)
		end
	end

	local function ComputeItemsValueCopper(items)
		local total = 0
		for _, it in ipairs(items or {}) do
			local ah = _G.PluribusHiveAuction and _G.PluribusHiveAuction:GetPrice(it.itemID)
			local vendorUnit = tonumber((select(11, PluribusUtils:GetItemInfo(it.itemID)))) or 0
			local unit = (ah and ah.copper and ah.copper > 0) and ah.copper or vendorUnit
			total = total + unit * (tonumber(it.count) or 1)
		end
		return total
	end

	local function BuildEntries(tbl, ownerName, isBank, query)
		local out = {}
		for id, cnt in pairs(tbl or {}) do
			if cnt and cnt > 0 then
				local name, link, quality, _, _, _, _, _, _, icon = PluribusUtils:GetItemInfo(id)
				icon = icon or PluribusUtils:GetItemIcon(id)
				local dName = name or ("Item #" .. tostring(id))
				if query == "" or dName:lower():find(query, 1, true) or tostring(id) == query then
					table.insert(out, {
						itemID = id, name = dName, link = link, quality = quality or 1, icon = icon,
						count = cnt, isBank = isBank, owner = ownerName,
					})
				end
			end
		end
		table.sort(out, function(a, b)
			if (a.quality or 1) ~= (b.quality or 1) then return (a.quality or 1) > (b.quality or 1) end
			return a.name < b.name
		end)
		return out
	end

	local function RenderBagGrid()
		if not itemScroll then return end
		UI:ClearContainer(itemScroll.content)
		local query = (searchBox:GetText() or ""):lower():match("^%s*(.-)%s*$")
		local endY = -4

		if query ~= "" then
			local matches = _G.PluribusHiveInventory:SearchAll(query)
			local list = {}
			for _, m in ipairs(matches) do
				local cnt = (PluribusMainFrame.bagFilter == "BAGS" and m.bags) or (PluribusMainFrame.bagFilter == "BANK" and m.bank) or m.total
				if cnt > 0 then
					table.insert(list, {
						itemID = m.itemID, name = m.name, link = m.link, quality = m.quality,
						icon = m.icon or PluribusUtils:GetItemIcon(m.itemID), count = cnt,
						isBank = (m.bags == 0 and m.bank > 0), owner = m.owner,
					})
				end
			end
			summaryLbl:SetText(string.format("|cff38bdf8Search across All Alts & Guild:|r %d matches", #list))
			endY = _G.PluribusHiveUI:RenderItemGrid(itemScroll.content, list, {
				cols = 11, slotSize = 38, gap = 5, startY = -4, showOwnerInTooltip = true,
				emptyText = "No items match your search across alts or guildmates.",
			})
		else
			local selected = nil
			for _, ch in ipairs(chars) do
				if ch.name == PluribusMainFrame.bagChar then selected = ch break end
			end
			if not selected and chars[1] then
				selected = chars[1]
				PluribusMainFrame.bagChar = selected.name
			end
			if selected then
				local bagItems = (PluribusMainFrame.bagFilter ~= "BANK") and BuildEntries(selected.bags, selected.name, false, "") or {}
				local bankItems = (PluribusMainFrame.bagFilter ~= "BAGS") and BuildEntries(selected.bank, selected.name, true, "") or {}
				local bagVal = ComputeItemsValueCopper(bagItems) + ComputeItemsValueCopper(bankItems)
				local _, _, _, hex = UI:GetClassColor(selected.class)
				summaryLbl:SetText(string.format("%s%s|r Lv%d · |cfffbbf24%s|r · Est. Value: |cff4ade80%s|r",
					hex, selected.name, selected.level or 60, PluribusUtils:FormatGold(selected.gold or 0), PluribusUtils:FormatGold(bagVal)))
				local curY = -4
				if PluribusMainFrame.bagFilter ~= "BANK" then
					curY = _G.PluribusHiveUI:RenderItemGrid(itemScroll.content, bagItems, {
						cols = 11, slotSize = 38, gap = 5, startY = curY,
						headerText = string.format("|cff38bdf8Bags|r (%d stacks)", #bagItems),
					})
				end
				if PluribusMainFrame.bagFilter ~= "BAGS" then
					curY = _G.PluribusHiveUI:RenderItemGrid(itemScroll.content, bankItems, {
						cols = 11, slotSize = 38, gap = 5, startY = curY,
						headerText = string.format("|cff60a5faBank|r (%d stacks)", #bankItems),
						emptyText = "No bank items cached yet. Open Bank once on this character to sync!",
					})
				end
				endY = curY
			end
		end
		itemScroll.content:SetHeight(math.max(350, math.abs(endY) + 12))
	end

	local function SetFilter(mode)
		PluribusMainFrame.bagFilter = mode
		fAll:SetActiveState(mode == "ALL")
		fBags:SetActiveState(mode == "BAGS")
		fBank:SetActiveState(mode == "BANK")
		RenderBagGrid()
	end

	-- Row 1 (y=-12): Search + All / Bags / Bank filters (zero overlap)
	fAll = UI:CreateButton(p, "Alle", 46, 24, function() SetFilter("ALL") end)
	fAll:SetPoint("LEFT", searchBox, "RIGHT", 8, 0)
	fAll:SetActiveState(self.bagFilter == "ALL")

	fBags = UI:CreateButton(p, "Taschen", 64, 24, function() SetFilter("BAGS") end)
	fBags:SetPoint("LEFT", fAll, "RIGHT", 5, 0)
	fBags:SetActiveState(self.bagFilter == "BAGS")

	fBank = UI:CreateButton(p, "Bank", 54, 24, function() SetFilter("BANK") end)
	fBank:SetPoint("LEFT", fBags, "RIGHT", 5, 0)
	fBank:SetActiveState(self.bagFilter == "BANK")

	-- Row 2 (y=-42): Bag action toolbar cleanly spaced left-to-right (zero overlap at any width)
	local syncBagBtn = UI:CreateButton(p, L("SCAN_BAGS"), 78, 24, function()
		if _G.PluribusHiveInventory then
			_G.PluribusHiveInventory:ScanBags()
			_G.PluribusHiveInventory:BroadcastBags()
		end
		PluribusMainFrame:ShowTab(frame, "Bags & Bank")
	end, true)
	syncBagBtn:SetPoint("TOPLEFT", p, "TOPLEFT", 14, -42)

	local replaceOn = _G.PluribusHive and _G.PluribusHive:GetConfig().replaceNativeBags == true
	local bagUiBtn = UI:CreateButton(p, L("UNIFIED_BAG_MODE") .. (replaceOn and ": AN" or ""), 128, 24, function()
		if _G.PluribusHive then
			local nextVal = not (_G.PluribusHive:GetConfig().replaceNativeBags == true)
			_G.PluribusHive:SetConfig("replaceNativeBags", nextVal)
			if _G.PluribusHiveInventory then
				if _G.PluribusHiveInventory.SyncNativeBagHooks then
					_G.PluribusHiveInventory:SyncNativeBagHooks()
				elseif _G.PluribusHiveInventory.SyncNativeBagSuppression then
					_G.PluribusHiveInventory:SyncNativeBagSuppression()
				end
				if nextVal and _G.PluribusHiveInventory.ToggleUnifiedBagWindow then
					_G.PluribusHiveInventory:ToggleUnifiedBagWindow(true)
				elseif not nextVal and _G.PluribusHiveInventory.unifiedBagFrame and _G.PluribusHiveInventory.unifiedBagFrame:IsShown() then
					_G.PluribusHiveInventory.unifiedBagFrame:Hide()
				end
			end
			PluribusMainFrame:ShowTab(frame, "Bags & Bank")
		end
	end, replaceOn)
	bagUiBtn:SetPoint("LEFT", syncBagBtn, "RIGHT", 6, 0)

	local trashCount = (_G.PluribusHiveInventory and _G.PluribusHiveInventory.GetCustomTrashCount and _G.PluribusHiveInventory:GetCustomTrashCount()) or 0
	local trashBtn = UI:CreateButton(p, string.format("Trash (%d)", trashCount), 82, 24, function()
		if _G.PluribusHiveInventory then
			if GetCursorInfo then
				local kind, itemID = GetCursorInfo()
				if kind == "item" and itemID then
					_G.PluribusHiveInventory:ToggleCustomTrash(itemID)
					if ClearCursor then pcall(ClearCursor) end
					PluribusMainFrame:ShowTab(frame, "Bags & Bank")
					return
				end
			end
			_G.PluribusHiveInventory:ToggleTrashManagerWindow()
		end
	end)
	trashBtn:SetPoint("LEFT", bagUiBtn, "RIGHT", 6, 0)
	trashBtn:SetScript("OnReceiveDrag", function()
		if _G.PluribusHiveInventory and GetCursorInfo then
			local kind, itemID = GetCursorInfo()
			if kind == "item" and itemID then
				_G.PluribusHiveInventory:ToggleCustomTrash(itemID)
				if ClearCursor then pcall(ClearCursor) end
				PluribusMainFrame:ShowTab(frame, "Bags & Bank")
			end
		end
	end)

	local sortBagsBtn = UI:CreateButton(p, "Sortieren", 84, 24, function()
		if _G.PluribusHiveInventory and _G.PluribusHiveInventory.SortPhysicalBags then
			_G.PluribusHiveInventory:SortPhysicalBags()
		end
	end, true)
	sortBagsBtn:SetPoint("LEFT", trashBtn, "RIGHT", 6, 0)

	local junkBtn = UI:CreateButton(p, L("SELL_GRAY_JUNK"), 118, 24, SellGrayJunk)
	junkBtn:SetPoint("LEFT", sortBagsBtn, "RIGHT", 6, 0)

	local charCard = UI:CreateCard(p, 198, 376, "Charaktere (" .. #chars .. ")")
	charCard:SetPoint("TOPLEFT", p, "TOPLEFT", 14, -74)
	local charScroll = UI:CreateScrollFrame(charCard, "PluribusHubBagCharScroll", 184, 340)
	charScroll:SetPoint("TOPLEFT", charCard, "TOPLEFT", 6, -28)

	local cy = -2
	for idx, ch in ipairs(chars) do
		local row = UI:CreateListRow(charScroll.content, 162, 34, idx, function()
			PluribusMainFrame.bagChar = ch.name
			searchBox:SetText("")
			PluribusMainFrame:ShowTab(frame, "Bags & Bank")
		end)
		row:SetPoint("TOPLEFT", charScroll.content, "TOPLEFT", 0, cy)

		local cIcon = UI:CreateClassIcon(row, ch.class, 22)
		cIcon:SetPoint("LEFT", row, "LEFT", 5, 0)

		local _, _, _, hex = UI:GetClassColor(ch.class)
		local tag = (ch.group == "YOU" and "|cff38bdf8[You]|r ") or (ch.group == "ALT" and "|cff4ade80[Alt]|r ") or "|cfffbbf24[Guild]|r "
		local l1 = UI:CreateLabel(row, tag .. hex .. ch.name .. "|r")
		l1:SetPoint("TOPLEFT", cIcon, "TOPRIGHT", 6, -1)
		l1:SetPoint("RIGHT", row, "RIGHT", -4, 0)
		if l1.SetWordWrap then l1:SetWordWrap(false) end

		local l2 = UI:CreateLabel(row, PluribusUtils:FormatGold(ch.gold or 0), 0.72, 0.80, 0.88, "GameFontHighlightSmall")
		l2:SetPoint("BOTTOMLEFT", cIcon, "BOTTOMRIGHT", 6, 1)
		l2:SetPoint("RIGHT", row, "RIGHT", -4, 0)
		if l2.SetWordWrap then l2:SetWordWrap(false) end

		if ch.name == self.bagChar then
			UI:ApplyBackdrop(row, 0.14, 0.34, 0.62, 0.95, 0.22, 0.74, 0.97, 1)
		end
		cy = cy - 36
	end
	charScroll.content:SetHeight(math.max(336, math.abs(cy) + 10))

	local gridCard = UI:CreateCard(p, 518, 376)
	gridCard:SetPoint("TOPLEFT", charCard, "TOPRIGHT", 8, 0)
	summaryLbl = UI:CreateLabel(gridCard, "", 0.86, 0.92, 0.98, "GameFontNormal")
	summaryLbl:SetPoint("TOPLEFT", gridCard, "TOPLEFT", 10, -9)
	summaryLbl:SetPoint("RIGHT", gridCard, "RIGHT", -10, 0)
	if summaryLbl.SetWordWrap then summaryLbl:SetWordWrap(false) end
	itemScroll = UI:CreateScrollFrame(gridCard, "PluribusHubBagsScroll", 498, 338)
	itemScroll:SetPoint("TOPLEFT", gridCard, "TOPLEFT", 10, -30)

	searchBox:SetScript("OnTextChanged", RenderBagGrid)
	RenderBagGrid()
end

-- ============================================================================
-- TAB 3: PROFESSIONS (Guild Recipes by Prof | Craft Profits | Shopping List | Surplus Mats)
-- ============================================================================
function PluribusMainFrame:ShowProfessionsTab(frame)
	local UI = _G.PluribusUIFramework
	local p = frame.contentFrame
	local profs = _G.PluribusHiveProfessions
	if not profs then
		RenderDisabledAddonNotice(p, "PluribusEconomy", "Professions & To-Do Planner")
		return
	end

	local function SwitchSub(mode)
		PluribusMainFrame.profSubTab = mode
		PluribusMainFrame:ShowTab(frame, "Professions")
	end

	local subCrafters = UI:CreateButton(p, L("PROF_GUILD_RECIPES"), 116, 26, function() SwitchSub("crafters") end)
	subCrafters:SetPoint("TOPLEFT", p, "TOPLEFT", 14, -12)
	subCrafters:SetActiveState(self.profSubTab == "crafters")

	local subUnlearned = UI:CreateButton(p, L("PROF_UNLEARNED"), 126, 26, function() SwitchSub("unlearned") end)
	subUnlearned:SetPoint("LEFT", subCrafters, "RIGHT", 5, 0)
	subUnlearned:SetActiveState(self.profSubTab == "unlearned")

	local subProfit = UI:CreateButton(p, L("PROF_CRAFT_PROFITS"), 102, 26, function() SwitchSub("profit") end)
	subProfit:SetPoint("LEFT", subUnlearned, "RIGHT", 5, 0)
	subProfit:SetActiveState(self.profSubTab == "profit")

	local subShop = UI:CreateButton(p, L("PROF_TODO_LIST"), 144, 26, function() SwitchSub("wishlist") end)
	subShop:SetPoint("LEFT", subProfit, "RIGHT", 5, 0)
	subShop:SetActiveState(self.profSubTab == "wishlist")

	local subSurplus = UI:CreateButton(p, L("PROF_SURPLUS"), 104, 26, function() SwitchSub("surplus") end)
	subSurplus:SetPoint("LEFT", subShop, "RIGHT", 5, 0)
	subSurplus:SetActiveState(self.profSubTab == "surplus")

	local popoutBtn = UI:CreateButton(p, "Popout", 76, 26, function()
		if _G.PluribusHiveProfessions and _G.PluribusHiveProfessions.ToggleTodoPopout then
			_G.PluribusHiveProfessions:ToggleTodoPopout()
			PluribusMainFrame:ShowTab(frame, "Professions")
		end
	end, true)
	popoutBtn:SetPoint("TOPRIGHT", p, "TOPRIGHT", -14, -12)

	local scroll = UI:CreateScrollFrame(p, "PluribusHubProfScroll", 724, 404)
	scroll:SetPoint("TOPLEFT", p, "TOPLEFT", 14, -46)
	local y = -4

	if self.profSubTab == "crafters" then
		y = profs:RenderGuildRecipesDirectory(scroll.content, 698, y, function()
			PluribusMainFrame:ShowTab(frame, "Professions")
		end)
	elseif self.profSubTab == "unlearned" then
		y = profs:RenderUnlearnedRecipes(scroll.content, 698, y, function()
			PluribusMainFrame:ShowTab(frame, "Professions")
		end)
	elseif self.profSubTab == "profit" then
		y = profs:RenderCraftProfits(scroll.content, 698, y)
	elseif self.profSubTab == "wishlist" then
		y = profs:RenderWishlistPicker(scroll.content, 698, y, function()
			PluribusMainFrame:ShowTab(frame, "Professions")
		end)
	else
		local matches = profs:GetMySurplusMatches() or {}
		for idx, m in ipairs(matches) do
			local row = UI:CreateListRow(scroll.content, 694, 40, idx)
			row:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 2, y)

			local slot = UI:CreateItemSlot(row, 32, {
				itemID = m.itemID, name = m.name, link = m.link, quality = m.quality, count = m.myCount, isSurplus = true,
			})
			slot:SetPoint("LEFT", row, "LEFT", 6, 0)

			local qCol = PluribusUtils:GetQualityColor(m.quality)
			local who = {}
			for _, nd in ipairs(m.neededBy) do
				table.insert(who, string.format("%s (%s %d)", nd.name, nd.prof, nd.level or 0))
			end
			local l1 = UI:CreateLabel(row, string.format("%s%s|r  |cff4ade80(You have x%d spare)|r", qCol, m.name, m.myCount))
			l1:SetPoint("TOPLEFT", slot, "TOPRIGHT", 8, -1)
			l1:SetPoint("RIGHT", row, "RIGHT", -174, 0)
			if l1.SetWordWrap then l1:SetWordWrap(false) end
			local l2 = UI:CreateLabel(row, "Needed by: " .. table.concat(who, ", "), 0.72, 0.84, 0.94)
			l2:SetPoint("BOTTOMLEFT", slot, "BOTTOMRIGHT", 8, 1)
			l2:SetPoint("RIGHT", row, "RIGHT", -174, 0)
			if l2.SetWordWrap then l2:SetWordWrap(false) end

			local firstTarget = m.neededBy[1] and m.neededBy[1].name
			if firstTarget then
				local mailBtn = UI:CreateButton(row, "Write Letter", 86, 22, function()
					if _G.PluribusHiveMail then
						_G.PluribusHiveMail:OpenComposer(firstTarget, "Spare " .. m.name, "Hey! I have x" .. m.myCount .. " " .. m.name .. " spare for your " .. (m.neededBy[1].prof or "profession") .. ".", { itemID = m.itemID })
					end
				end)
				mailBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)

				local offerBtn = UI:CreateButton(row, "Whisper", 68, 22, function()
					if SendChatMessage then
						pcall(SendChatMessage, string.format("Hey! I have x%d %s spare for your %s — want them?", m.myCount, m.link or m.name, m.neededBy[1].prof or "profession"), "WHISPER", nil, firstTarget)
					end
				end, true)
				offerBtn:SetPoint("RIGHT", mailBtn, "LEFT", -6, 0)
			end
			y = y - 42
		end
		if #matches == 0 then
			local empty = UI:CreateBannerCard(scroll.content, 694, 54, "Interface\\Icons\\INV_Misc_Bag_10_Green",
				"|cff4ade80No Surplus Matches Right Now|r",
				"As guildmates sync professions & shopping lists, any spare materials in your bags/bank appear here.",
				0.29, 0.87, 0.50)
			empty:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 2, y)
			y = y - 62
		end
	end

	scroll.content:SetHeight(math.max(380, math.abs(y) + 14))
end

-- ============================================================================
-- TAB 4: PLURIBUS GEARADVISOR (Cap Guardian, Stat Laboratory, Roadmap, Talents, XP Bar)
-- ============================================================================
function PluribusMainFrame:ShowGearJudgeTab(frame)
	local p = frame.contentFrame
	if _G.PluribusHiveGearJudge and _G.PluribusHiveGearJudge.RenderPanel then
		_G.PluribusHiveGearJudge:RenderPanel(p, 728, 444, function()
			PluribusMainFrame:ShowTab(frame, "GearAdvisor")
		end)
	else
		RenderDisabledAddonNotice(p, "PluribusGear", "GearAdvisor & Stat Lab")
	end
end

-- ============================================================================
-- TAB 5: GUILD MAIL (In-Addon Inbox / Sent + Write Letter & Addon Message Composer)
-- ============================================================================
function PluribusMainFrame:ShowGuildMailTab(frame, host)
	local UI = _G.PluribusUIFramework
	local p = host or frame.contentFrame
	local mail = _G.PluribusHiveMail
	if not mail then
		RenderDisabledAddonNotice(p, "PluribusInventory", "Guild Mail & Craft Orders")
		return
	end

	local panelW = math.max(540, math.floor((p:GetWidth() or 752) - 24))
	local unread = mail:GetUnreadCount()
	local banner = UI:CreateBannerCard(p, panelW, 50, "Interface\\Icons\\INV_Letter_15",
		"|cfffbbf24Guild Mail & Craft Orders|r",
		string.format("%d ungelesene Nachrichten · Offline-Nachrichten werden automatisch zugestellt.", unread),
		0.92, 0.72, 0.22, 168)
	banner:SetPoint("TOPLEFT", p, "TOPLEFT", 12, -8)

	local composeBtn = UI:CreateButton(banner, "+ Neue Nachricht", 136, 24, function()
		mail:OpenComposer("", "", "")
	end, true)
	composeBtn:SetPoint("RIGHT", banner, "RIGHT", -10, 0)

	local inboxBtn = UI:CreateButton(p, "Posteingang (" .. #mail:GetInbox() .. ")", 128, 22, function()
		PluribusMainFrame.mailSubTab = "inbox"
		PluribusMainFrame:ShowTab(frame, "Guild Hub")
	end)
	inboxBtn:SetPoint("TOPLEFT", banner, "BOTTOMLEFT", 0, -6)
	inboxBtn:SetActiveState(self.mailSubTab == "inbox")

	local sentBtn = UI:CreateButton(p, "Gesendet (" .. #mail:GetSent() .. ")", 118, 22, function()
		PluribusMainFrame.mailSubTab = "sent"
		PluribusMainFrame:ShowTab(frame, "Guild Hub")
	end)
	sentBtn:SetPoint("LEFT", inboxBtn, "RIGHT", 6, 0)
	sentBtn:SetActiveState(self.mailSubTab == "sent")

	local scrollH = math.max(220, math.floor((p:GetHeight() or (host and 420 or 458)) - 100))
	local scroll = UI:CreateScrollFrame(p, "PluribusHubMailScroll", panelW, scrollH)
	scroll:SetPoint("TOPLEFT", inboxBtn, "BOTTOMLEFT", 0, -6)

	local rowW = math.max(480, panelW - 28)
	local list = self.mailSubTab == "sent" and mail:GetSent() or mail:GetInbox()
	local y = -2
	for idx, msg in ipairs(list) do
		local row = UI:CreateListRow(scroll.content, rowW, 54, idx, function()
			if PluribusMainFrame.mailSubTab == "inbox" and not msg.read then
				mail:MarkRead(msg.id)
				PluribusMainFrame:ShowTab(frame, "Guild Hub")
			end
		end)
		row:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)

		local iconPath = (msg.itemID and msg.itemID > 0 and PluribusUtils:GetItemIcon(msg.itemID))
			or (msg.read and "Interface\\Icons\\INV_Letter_15" or "Interface\\Icons\\INV_Letter_18")
		local badge = UI:CreateIconBadge(row, iconPath, 34, msg.read and 0.36 or 0.96, msg.read and 0.44 or 0.78, msg.read and 0.56 or 0.22)
		badge:SetPoint("LEFT", row, "LEFT", 6, 0)

		local peerTag = self.mailSubTab == "sent"
			and ("An: |cff38bdf8" .. tostring(msg.to) .. "|r  " .. (msg.delivered and "|cff4ade80[Zugestellt]|r" or "|cfffbbf24[Warteschlange]|r"))
			or ((not msg.read and "|cfffbbf24[NEU]|r " or "") .. "Von: |cff38bdf8" .. tostring(msg.from) .. "|r")
		local btnReserve = (self.mailSubTab == "inbox") and 98 or 42
		local textW = math.max(180, rowW - 48 - btnReserve)

		local l1 = UI:CreateLabel(row, peerTag .. "  —  |cffffffff" .. tostring(msg.subject or "(Kein Betreff)") .. "|r")
		l1:SetPoint("TOPLEFT", row, "TOPLEFT", 48, -8)
		l1:SetWidth(textW)
		if l1.SetHeight then l1:SetHeight(16) end
		if l1.SetWordWrap then l1:SetWordWrap(false) end
		if l1.SetMaxLines then l1:SetMaxLines(1) end

		local l2 = UI:CreateLabel(row, tostring(msg.body or ""), 0.74, 0.82, 0.90, "GameFontHighlightSmall")
		l2:SetPoint("TOPLEFT", row, "TOPLEFT", 48, -28)
		l2:SetWidth(textW)
		if l2.SetHeight then l2:SetHeight(16) end
		if l2.SetWordWrap then l2:SetWordWrap(false) end
		if l2.SetMaxLines then l2:SetMaxLines(1) end

		local delBtn = UI:CreateButton(row, "X", 24, 20, function()
			mail:DeleteMessage(msg.id, PluribusMainFrame.mailSubTab == "sent")
			PluribusMainFrame:ShowTab(frame, "Guild Hub")
		end)
		delBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)

		if self.mailSubTab == "inbox" then
			local replyBtn = UI:CreateButton(row, "Antw.", 54, 20, function()
				mail:MarkRead(msg.id)
				mail:OpenComposer(msg.from, "Re: " .. tostring(msg.subject), "")
			end, true)
			replyBtn:SetPoint("RIGHT", delBtn, "LEFT", -6, 0)
		end

		y = y - 58
	end

	if #list == 0 then
		local em = UI:CreateLabel(scroll.content, self.mailSubTab == "sent" and "Noch keine gesendeten Gilden-Nachrichten." or "Dein Posteingang ist leer. Klicke oben auf '+ Neue Nachricht' oder schreibe direkt einen Handwerker an.", 0.68, 0.78, 0.88)
		em:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 6, -8)
		em:SetWidth(math.max(240, rowW - 12))
	end
	scroll.content:SetHeight(math.max(290, math.abs(y) + 12))
end

-- ============================================================================
-- EMBEDDED FINANZAMT — STEUERBESCHEID, GILDEN-KASSE, BILANZ & BUCHUNGSJOURNAL
-- (All Finanzamt policy settings live exclusively in SettingsPanel -> Wirtschaft, AH & Steuer)
-- ============================================================================
function PluribusMainFrame:ShowGuildTaxTab(frame, host, modeOverride)
	local UI = _G.PluribusUIFramework
	local p = host or frame.contentFrame
	local tax = _G.PluribusHiveTax
	if not tax then
		RenderDisabledAddonNotice(p, "PluribusEconomy", "Finanzamt & Gildensteuer")
		return
	end

	local pol = tax:GetPolicy()
	local b = tax.GetSteuerbescheid and tax:GetSteuerbescheid() or nil
	local myRec = tax:GetMyRecord()
	local myDue = b and b.balanceDue or tax:GetBalanceDue(myRec)
	local myAccrued = b and b.taxAccrued or math.floor(myRec.taxAccrued or 0)
	local myPaid = b and b.taxPaid or math.floor(myRec.taxPaid or 0)
	local status = (b and b.status) or (tax.GetMemberTaxStatus and tax:GetMemberTaxStatus(myRec, true)) or { code = "QUITT", label = "Quitt", color = "|cff4ade80" }
	local ledger, totals = tax:GetGuildLedger()

	local activeMode = modeOverride or self.taxSubTab or "bescheid"
	if activeMode == "policy" then activeMode = "bescheid"; self.taxSubTab = "bescheid" end
	if activeMode ~= "bescheid" and activeMode ~= "ledger" and activeMode ~= "cashflow" and activeMode ~= "history" then
		activeMode = "bescheid"
	end

	-- 1. Official Finanzamt Header Banner (Steuernummer, Status-Stempel, active tariff summary + 1-Click Payment)
	local tariffTxt = (pol.tariffMode == "flat")
		and string.format("Pauschal %d%%", math.floor(pol.ratePct or 0))
		or string.format("Progressiv (%d%% aktiv)", math.floor((b and b.effectiveRatePct) or pol.ratePct or 0))
	local extras = {}
	if (pol.freibetragCopper or 0) > 0 then
		table.insert(extras, "Freibetrag " .. PluribusUtils:FormatGold(pol.freibetragCopper))
	end
	if (pol.soliPct or 0) > 0 then
		table.insert(extras, string.format("Soli %.1f%%", tonumber(pol.soliPct) or 0))
	end
	if pol.petTaxEnabled and (pol.petTaxWeeklyCopper or 0) > 0 then
		table.insert(extras, "Haustier " .. PluribusUtils:FormatGold(pol.petTaxWeeklyCopper) .. "/W")
	end
	local extraStr = (#extras > 0) and ("  ·  " .. table.concat(extras, " · ")) or ""

	local bannerTitle = string.format("|cfffbbf24Finanzamt Azeroth|r  %s[%s]|r  |cff94a3b8St.-Nr. %s|r",
		status.color or "|cff4ade80",
		status.code or "QUITT",
		tostring((b and b.steuernummer) or "FA-AZ-00000")
	)
	local bannerSub = pol.enabled
		and string.format("Tarif: |cfffbbf24%s|r%s  ·  Gildenkasse: |cff4ade80%s|r / Offen: |cfff87171%s|r",
			tariffTxt, extraStr, PluribusUtils:FormatGold(totals.totalPaid), PluribusUtils:FormatGold(totals.totalDue))
		or "|cff94a3b8Steuererhebung pausiert — Tarif, Freibeträge & Haustiersteuer unter Einstellungen → Wirtschaft, AH & Steuer.|r"

	local bannerR, bannerG, bannerB = 0.92, 0.72, 0.22
	if status.code == "FAHNDUNG" or status.code == "ÜBERFÄLLIG" then
		bannerR, bannerG, bannerB = 0.92, 0.30, 0.30
	elseif status.code == "QUITT" or status.code == "BEFREIT" then
		bannerR, bannerG, bannerB = 0.22, 0.78, 0.44
	end

	local banner = UI:CreateBannerCard(p, 724, 52, "Interface\\Icons\\INV_Misc_Coin_02",
		bannerTitle, bannerSub, bannerR, bannerG, bannerB, 198)
	banner:SetPoint("TOPLEFT", p, "TOPLEFT", 14, -4)

	local payBtnLabel = myDue > 0
		and ("Steuern zahlen (" .. PluribusUtils:FormatGold(myDue) .. ")")
		or (myAccrued > 0 and "Quitt (0c offen)" or "0c offen")
	local payBtn = UI:CreateButton(banner, payBtnLabel, 178, 24, function()
		tax:DepositTaxToGuildBank()
	end, myDue > 0)
	payBtn:SetPoint("RIGHT", banner, "RIGHT", -10, 0)

	-- 2. Personal Tax Status Bar + Gilde Sync
	local myPct = myAccrued > 0 and math.min(100, math.floor((myPaid / myAccrued) * 100 + 0.5)) or 0
	local barR, barG, barB = 0.28, 0.36, 0.48
	if status.code == "ÜBERFÄLLIG" or status.code == "FAHNDUNG" then
		barR, barG, barB = 0.88, 0.28, 0.28
	elseif myDue > 0 then
		barR, barG, barB = 0.92, 0.64, 0.16
	elseif myAccrued > 0 then
		barR, barG, barB = 0.22, 0.78, 0.44
	end
	local myBar = UI:CreateStatusBar(p, 610, 22, barR, barG, barB)
	myBar:SetPoint("TOPLEFT", banner, "BOTTOMLEFT", 0, -6)
	local barRightTxt = myDue > 0
		and string.format("Restschuld: %s (%d%% getilgt)", PluribusUtils:FormatGold(myDue), myPct)
		or (myAccrued > 0 and "Quitt (100% beglichen)" or (b and b.isLevelExempt and ("Befreit (Lvl <= " .. tostring(b.minTaxLevel) .. ")") or "Noch kein Steuerfall (0c)"))
	myBar:SetBarData(myPct,
		string.format("Steuerkonto (%s): Gezahlt %s / Festgesetzt %s", tostring((b and b.steuerklasse) or "Kl. I"), PluribusUtils:FormatGold(myPaid), PluribusUtils:FormatGold(myAccrued)),
		barRightTxt)

	local syncBtn = UI:CreateButton(p, "Gilde Sync", 106, 22, function()
		tax:BroadcastMyLedger()
		tax:BroadcastPolicy()
		UI:ShowNotification("|cff38bdf8Finanzamt-Akten & Steuerordnung mit der Gilde synchronisiert.|r", 2.4)
		PluribusMainFrame:ShowTab(frame, "Economy")
	end)
	syncBtn:SetPoint("LEFT", myBar, "RIGHT", 8, 0)

	-- 3. Finanzamt Sub-Tabs (Steuerbescheid | Gilden-Kasse | Einnahmen & Bilanz | Buchungsjournal) + Settings Link
	local function SwitchSub(m)
		PluribusMainFrame.taxSubTab = m
		PluribusMainFrame.toolsSubTab = "tax"
		PluribusMainFrame:ShowTab(frame, "Economy")
	end

	local subBescheid = UI:CreateButton(p, "Steuerbescheid", 118, 22, function() SwitchSub("bescheid") end)
	subBescheid:SetPoint("TOPLEFT", myBar, "BOTTOMLEFT", 0, -6)
	subBescheid:SetActiveState(activeMode == "bescheid")

	local subLedger = UI:CreateButton(p, "Gilden-Kasse (" .. #ledger .. ")", 136, 22, function() SwitchSub("ledger") end)
	subLedger:SetPoint("LEFT", subBescheid, "RIGHT", 5, 0)
	subLedger:SetActiveState(activeMode == "ledger")

	local subBilanz = UI:CreateButton(p, "Einnahmen & Bilanz", 136, 22, function() SwitchSub("cashflow") end)
	subBilanz:SetPoint("LEFT", subLedger, "RIGHT", 5, 0)
	subBilanz:SetActiveState(activeMode == "cashflow")

	local subHist = UI:CreateButton(p, "Buchungsjournal", 122, 22, function() SwitchSub("history") end)
	subHist:SetPoint("LEFT", subBilanz, "RIGHT", 5, 0)
	subHist:SetActiveState(activeMode == "history")

	local cfgLinkBtn = UI:CreateButton(p, "Steuer-Einstellungen", 136, 22, function()
		if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then
			_G.PluribusSettingsPanel:Open("Wirtschaft, AH & Steuer")
		end
	end)
	cfgLinkBtn:SetPoint("TOPRIGHT", syncBtn, "BOTTOMRIGHT", 0, -6)

	local scroll = UI:CreateScrollFrame(p, "PluribusHubTaxScroll", 724, host and 286 or 314)
	scroll:SetPoint("TOPLEFT", subBescheid, "BOTTOMLEFT", 0, -6)
	local y = -2

	-- ------------------------------------------------------------------------
	-- SUB-TAB 1: STEUERBESCHEID (Official German Tax Assessment)
	-- ------------------------------------------------------------------------
	if activeMode == "bescheid" and b then
		-- Steuerfahndung Alert Strip (if offline gold jump was detected)
		if b.evasionFlag then
			local warnCard = UI:CreateBannerCard(scroll.content, 696, 44, "Interface\\Icons\\Ability_Spy",
				"|cfff87171Steuerfahndung: Ungeklärter Vermögenszuwachs erkannt!|r",
				string.format("Während das Addon inaktiv war, stieg dein Bargeld um |cfffbbf24+%s|r. Bitte prüfen oder als geklärt markieren.", PluribusUtils:FormatGold(b.evasionDelta or 0)),
				0.92, 0.28, 0.28, 130)
			warnCard:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)
			local clrBtn = UI:CreateButton(warnCard, "Prüfung klären", 114, 22, function()
				tax:ClearEvasionFlag()
				PluribusMainFrame:ShowTab(frame, "Economy")
			end)
			clrBtn:SetPoint("RIGHT", warnCard, "RIGHT", -8, 0)
			y = y - 50
		end

		-- Grundfreibetrag & Stufen-Freibetrag Card
		local fbCard = UI:CreateSection(scroll.content, "Freibeträge & Steuerklasse (" .. tostring(b.steuerklasse) .. ")", 696, 72)
		fbCard:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)
		if b.isLevelExempt then
			local exLbl = UI:CreateLabel(fbCard, string.format(
				"|cff38bdf8Twink-/Stufen-Freibetrag aktiv:|r Dein Charakter (Stufe %d) liegt bis Stufe %d unter der Steuerpflicht — Einkommensteuer ist ausgesetzt.",
				tonumber(b.playerLevel) or 1, tonumber(b.minTaxLevel) or 0
			), 0.90, 0.95, 1.0, "GameFontHighlightSmall")
			exLbl:SetPoint("TOPLEFT", fbCard, "TOPLEFT", 12, -30)
		elseif (b.freibetrag or 0) > 0 then
			local fbPct = math.min(100, math.floor(((b.freibetragUsed or 0) / math.max(1, b.freibetrag)) * 100 + 0.5))
			local fbBar = UI:CreateStatusBar(fbCard, 672, 20, fbPct >= 100 and 0.92 or 0.22, fbPct >= 100 and 0.62 or 0.74, fbPct >= 100 and 0.18 or 0.52)
			fbBar:SetPoint("TOPLEFT", fbCard, "TOPLEFT", 12, -26)
			fbBar:SetBarData(fbPct,
				string.format("Grundfreibetrag: %s von %s ausgeschöpft", PluribusUtils:FormatGold(b.freibetragUsed or 0), PluribusUtils:FormatGold(b.freibetrag or 0)),
				(b.freibetragRem or 0) > 0 and ("Noch frei: " .. PluribusUtils:FormatGold(b.freibetragRem)) or "Voll ausgeschöpft")
			local fbSub = UI:CreateLabel(fbCard,
				string.format("Aktuelle Progressionsstufe: |cfffbbf24%s|r  ·  Werbungskosten-Abzug: |cff4ade80%d%%|r  ·  Stufen-Freibetrag: |cff94a3b8%s|r",
					tostring(b.bracketLabel or ""),
					pol.deductExpenses and (b.deductPct or 100) or 0,
					(b.minTaxLevel or 0) > 0 and ("bis Lvl " .. tostring(b.minTaxLevel)) or "Aus"),
				0.74, 0.82, 0.90, "GameFontHighlightSmall")
			fbSub:SetPoint("TOPLEFT", fbBar, "BOTTOMLEFT", 0, -5)
		else
			local fbOff = UI:CreateLabel(fbCard, string.format(
				"Grundfreibetrag: |cff94a3b80g (jedes Einkommen steuerpflichtig)|r  ·  Tarifstufe: |cfffbbf24%s|r  ·  Werbungskosten: |cff4ade80%s|r",
				tostring(b.bracketLabel or ""),
				pol.deductExpenses and (tostring(b.deductPct or 100) .. "% absetzbar") or "Aus"),
				0.82, 0.88, 0.95, "GameFontHighlightSmall")
			fbOff:SetPoint("TOPLEFT", fbCard, "TOPLEFT", 12, -32)
		end
		y = y - 78

		-- Helper to draw formal Bescheid line items
		local rowIdx = 0
		local function AddBescheidRow(leftTxt, subTxt, rightTxt, accentCol)
			rowIdx = rowIdx + 1
			local row = UI:CreateListRow(scroll.content, 696, subTxt and 32 or 24, rowIdx)
			row:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)
			local l1 = UI:CreateLabel(row, leftTxt, 0.94, 0.96, 1.0, subTxt and "GameFontNormalSmall" or "GameFontHighlightSmall")
			l1:SetPoint("TOPLEFT", row, "TOPLEFT", 10, subTxt and -3 or -5)
			if subTxt then
				local lSub = UI:CreateLabel(row, subTxt, 0.62, 0.72, 0.84, "GameFontHighlightSmall")
				lSub:SetPoint("TOPLEFT", l1, "BOTTOMLEFT", 0, -1)
			end
			local rLbl = UI:CreateLabel(row, (accentCol or "|cffffffff") .. rightTxt .. "|r", 1, 1, 1, "GameFontNormalSmall")
			rLbl:SetPoint("RIGHT", row, "RIGHT", -10, 0)
			y = y - (subTxt and 34 or 26)
		end

		local sec1 = UI:CreateLabel(scroll.content, "|cfffbbf24I. Bemessungsgrundlage (Einkünfte & Abzüge)|r", 1, 1, 1, "GameFontNormalSmall")
		sec1:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 4, y)
		y = y - 18

		local incS = b.incomeBySource or {}
		local expS = b.expenseByType or {}
		AddBescheidRow(
			"+ Brutto-Einnahmen (Gesamt)",
			string.format("Loot: %s  ·  Quests: %s  ·  AH: %s  ·  Händler: %s",
				PluribusUtils:FormatGold(incS.loot or 0),
				PluribusUtils:FormatGold(incS.quest or 0),
				PluribusUtils:FormatGold(incS.ah or 0),
				PluribusUtils:FormatGold(incS.vendor or 0)),
			PluribusUtils:FormatGold(b.grossEarned or 0),
			"|cff4ade80"
		)
		AddBescheidRow(
			string.format("./. Absetzbare Werbungskosten (%d%% anerkannt)", pol.deductExpenses and (b.deductPct or 100) or 0),
			string.format("Reparaturen: %s  ·  Flugrouten: %s  ·  Reagenzien/Bedarf: %s",
				PluribusUtils:FormatGold(expS.repair or 0),
				PluribusUtils:FormatGold(expS.flight or 0),
				PluribusUtils:FormatGold(expS.consumable or 0)),
			"-" .. PluribusUtils:FormatGold(b.deductibleEff or 0),
			"|cff38bdf8"
		)
		AddBescheidRow(
			"./. Grundfreibetrag (steuerfreies Existenzminimum)",
			nil,
			"-" .. PluribusUtils:FormatGold(b.freibetragUsed or 0),
			"|cff38bdf8"
		)
		AddBescheidRow(
			"= Zu versteuerndes Einkommen (zvE)",
			nil,
			PluribusUtils:FormatGold(b.netTaxable or 0),
			"|cfffbbf24"
		)

		y = y - 6
		local sec2 = UI:CreateLabel(scroll.content, "|cfffbbf24II. Steuerfestsetzung & Sonderabgaben|r", 1, 1, 1, "GameFontNormalSmall")
		sec2:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 4, y)
		y = y - 18

		local tb = b.taxBreakdown or {}
		AddBescheidRow(
			"Einkommensteuer (ESt)",
			tostring(b.bracketLabel or ""),
			PluribusUtils:FormatGold(tb.income or 0),
			"|cfffbbf24"
		)
		AddBescheidRow(
			string.format("Gewerbe- / Umsatzsteuer Auktionshaus (%d%%)", math.floor(b.ahRatePct or 0)),
			pol.taxAuctionSales and "Aktiv auf AH-Verkaufserlöse (Posteingang)" or "Derzeit deaktiviert",
			PluribusUtils:FormatGold(tb.ah or 0),
			"|cfffbbf24"
		)
		AddBescheidRow(
			string.format("Solidaritätszuschlag (Soli %.1f%%)", tonumber(b.soliPct) or 0),
			(b.soliPct or 0) > 0 and "Zuschlag auf festgesetzte Einkommen- & Gewerbesteuer" or "Ausgesetzt (0%)",
			PluribusUtils:FormatGold(tb.soli or 0),
			"|cfffbbf24"
		)
		local petSub = b.petTaxEnabled
			and (b.hasPet and ("Begleiter erfasst: " .. tostring(b.petLabel or "Begleiter") .. " (" .. PluribusUtils:FormatGold(b.petTaxWeeklyCopper or 0) .. "/Woche)") or ("Aktiv (" .. PluribusUtils:FormatGold(b.petTaxWeeklyCopper or 0) .. "/Woche) — kein Haustier erkannt"))
			or "Haustiersteuer deaktiviert"
		AddBescheidRow("Haustiersteuer (Jäger-/Hexer-Begleiter & Minipets)", petSub, PluribusUtils:FormatGold(tb.pet or 0), (tb.pet or 0) > 0 and "|cfffbbf24" or "|cff94a3b8")

		if (b.luxuryTaxWeeklyCopper or 0) > 0 or (tb.luxury or 0) > 0 then
			local luxSub = b.hasMount
				and ("Reittier erfasst (" .. PluribusUtils:FormatGold(b.luxuryTaxWeeklyCopper or 0) .. "/Woche)")
				or ("Aktiv (" .. PluribusUtils:FormatGold(b.luxuryTaxWeeklyCopper or 0) .. "/Woche) — noch kein Reittier")
			AddBescheidRow("Reittier- & Luxussteuer", luxSub, PluribusUtils:FormatGold(tb.luxury or 0), (tb.luxury or 0) > 0 and "|cfffbbf24" or "|cff94a3b8")
		end
		if (pol.lateFeePct or 0) > 0 or (tb.lateFee or 0) > 0 then
			AddBescheidRow(
				string.format("Säumniszuschlag (%d%% ab 7 Tagen Verzug)", math.floor(pol.lateFeePct or 0)),
				nil,
				PluribusUtils:FormatGold(tb.lateFee or 0),
				(tb.lateFee or 0) > 0 and "|cfff87171" or "|cff94a3b8"
			)
		end

		y = y - 6
		local sec3 = UI:CreateLabel(scroll.content, "|cfffbbf24III. Abrechnung & Zahlungsstatus|r", 1, 1, 1, "GameFontNormalSmall")
		sec3:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 4, y)
		y = y - 18

		AddBescheidRow("= Festgesetzte Gesamtsteuer", nil, PluribusUtils:FormatGold(b.taxAccrued or 0), "|cfffbbf24")
		AddBescheidRow("./. Bereits an Gildenbank abgeführt", nil, "-" .. PluribusUtils:FormatGold(b.taxPaid or 0), "|cff4ade80")
		AddBescheidRow(
			"= Offene Restschuld (" .. tostring(status.label or "Quitt") .. ")",
			myDue > 0 and "Zahlbar mit 1 Klick über die Finanzamt-Leiste an der Gildenbank." or "Keine offene Forderung — vielen Dank für deine Steuerehrlichkeit!",
			PluribusUtils:FormatGold(myDue),
			myDue > 0 and "|cfff87171" or "|cff4ade80"
		)

	-- ------------------------------------------------------------------------
	-- SUB-TAB 2: GILDEN-KASSE (Officer & Guild Compliance Overview)
	-- ------------------------------------------------------------------------
	elseif activeMode == "ledger" then
		local sumCard = UI:CreateSection(scroll.content, "Gildenkassen-Übersicht (Steuermoral & offene Forderungen)", 696, 54)
		sumCard:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)
		local sumLbl = UI:CreateLabel(sumCard, string.format(
			"Mitglieder: |cffffffff%d|r   ·   Eingezahlt: |cff4ade80%s|r   ·   Offen: |cfff87171%s|r   ·   Überfällig: |cfff87171%d|r   ·   Fahndung: |cfff87171%d|r",
			totals.memberCount or #ledger,
			PluribusUtils:FormatGold(totals.totalPaid or 0),
			PluribusUtils:FormatGold(totals.totalDue or 0),
			totals.overdueCount or 0,
			totals.evasionCount or 0
		), 0.92, 0.96, 1.0, "GameFontHighlightSmall")
		sumLbl:SetPoint("TOPLEFT", sumCard, "TOPLEFT", 12, -28)
		y = y - 60

		for idx, r in ipairs(ledger) do
			local row = UI:CreateListRow(scroll.content, 696, 36, idx)
			row:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)

			local cIcon = UI:CreateClassIcon(row, r.class, 24)
			cIcon:SetPoint("LEFT", row, "LEFT", 6, 0)

			local _, _, _, hex = UI:GetClassColor(r.class)
			local st = r.status or { code = "QUITT", color = "|cff4ade80" }
			local petTag = r.hasPet and " |cff94a3b8[Haustier]|r" or ""
			local l1 = UI:CreateLabel(row, string.format("%s%s|r  %s[%s]|r%s",
				hex, r.name, st.color or "|cff94a3b8", st.code or "QUITT", petTag), 1, 1, 1, "GameFontNormalSmall")
			l1:SetPoint("TOPLEFT", cIcon, "TOPRIGHT", 8, 1)

			local l2 = UI:CreateLabel(row, string.format("Gezahlt: |cff4ade80%s|r  /  Festgesetzt: |cfffbbf24%s|r  ·  Umsatz: %s",
				PluribusUtils:FormatGold(r.taxPaid), PluribusUtils:FormatGold(r.taxAccrued), PluribusUtils:FormatGold(r.grossEarned or 0)),
				0.68, 0.78, 0.88, "GameFontHighlightSmall")
			l2:SetPoint("TOPLEFT", l1, "BOTTOMLEFT", 0, -1)

			local dueTxt
			if r.balanceDue > 0 then
				dueTxt = "|cfff87171Offen: " .. PluribusUtils:FormatGold(r.balanceDue) .. "|r"
			elseif (r.taxAccrued or 0) > 0 then
				dueTxt = "|cff4ade80Quitt (100%)|r"
			else
				dueTxt = "|cff94a3b80c offen|r"
			end
			local dueLbl = UI:CreateLabel(row, dueTxt, 1, 1, 1, "GameFontNormalSmall")
			dueLbl:SetPoint("RIGHT", row, "RIGHT", (not r.isSelf and r.balanceDue > 0) and -88 or -10, 0)

			if not r.isSelf and r.balanceDue > 0 then
				local remBtn = UI:CreateButton(row, "Mahnung", 74, 20, function()
					if _G.PluribusHiveMail then
						_G.PluribusHiveMail:OpenComposer(r.name, "Finanzamt: Zahlungserinnerung",
							string.format("Sehr geehrte(r) %s,\n\ngemäß aktuellem Steuerbescheid besteht eine offene Gildensteuer-Forderung in Höhe von %s.\nBitte begleichen Sie den Betrag zeitnah über die Finanzamt-Leiste direkt an der Gildenbank.\n\nMit freundlichen Grüßen\nIhr Gilden-Finanzamt", r.name, PluribusUtils:FormatGold(r.balanceDue)))
					end
				end)
				remBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)
			end
			y = y - 38
		end

	-- ------------------------------------------------------------------------
	-- SUB-TAB 3: EINNAHMEN & BILANZ (Session & Lifetime Cashflow + Werbungskosten)
	-- ------------------------------------------------------------------------
	elseif activeMode == "cashflow" then
		local sum = (tax.GetFinancialSummary and tax:GetFinancialSummary()) or {
			sessionIncome = 0, sessionExpense = 0, sessionNet = 0, goldPerHour = 0,
			totalIncome = 0, totalExpense = 0, totalNet = 0, byCategory = {},
		}
		local sInc = tonumber(sum.sessionIncome) or 0
		local sExp = tonumber(sum.sessionExpense) or 0
		local sNet = tonumber(sum.sessionNet) or (sInc - sExp)
		local tInc = tonumber(sum.totalIncome) or 0
		local tExp = tonumber(sum.totalExpense) or 0
		local tNet = tonumber(sum.totalNet) or (tInc - tExp)
		local netCol = sNet >= 0 and "|cff4ade80" or "|cfff87171"

		local card = UI:CreateSection(scroll.content, "Einnahmen-Überschuss-Rechnung (EÜR — Session & Gesamt)", 696, 118)
		card:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)

		local headline = UI:CreateLabel(card, string.format(
			"Session-Netto: %s%s%s|r   ·   Rate: |cfffbbf24%s/Std.|r   ·   Gesamt-Netto: |cff38bdf8%s%s|r",
			netCol, sNet >= 0 and "+" or "-", PluribusUtils:FormatGold(math.abs(sNet)),
			PluribusUtils:FormatGold(math.max(0, tonumber(sum.goldPerHour) or 0)),
			tNet >= 0 and "+" or "-", PluribusUtils:FormatGold(math.abs(tNet))
		), 0.94, 0.96, 1.0, "GameFontNormal")
		headline:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -28)

		local splitTipLines = {
			string.format("Session Einnahmen: |cff4ade80+%s|r", PluribusUtils:FormatGold(sInc)),
			string.format("Session Ausgaben: |cfff87171-%s|r", PluribusUtils:FormatGold(sExp)),
			string.format("Session Netto: %s%s%s|r", netCol, sNet >= 0 and "+" or "-", PluribusUtils:FormatGold(math.abs(sNet))),
			string.format("Gold pro Stunde: |cfffbbf24%s/Std.|r", PluribusUtils:FormatGold(math.max(0, tonumber(sum.goldPerHour) or 0))),
			" ",
			string.format("Gesamt Einnahmen: |cff4ade80+%s|r", PluribusUtils:FormatGold(tInc)),
			string.format("Gesamt Ausgaben: |cfff87171-%s|r", PluribusUtils:FormatGold(tExp)),
		}
		if UI.CreateSplitBar then
			local barInc = (sInc + sExp > 0) and sInc or math.max(1, tInc)
			local barExp = (sInc + sExp > 0) and sExp or tExp
			local splitBar = UI:CreateSplitBar(card, 510, 20, {
				{ label = "Einnahmen", value = barInc, color = { 0.16, 0.72, 0.42 } },
				{ label = "Ausgaben",  value = barExp, color = { 0.88, 0.30, 0.30 } },
			}, "Finanzamt Bilanz (Session & Gesamt)", splitTipLines)
			splitBar:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -56)
		end

		local legend = UI:CreateLabel(card, "|cff4ade80Grün = Einnahmen|r   ·   |cfff87171Rot = Ausgaben|r   ·   Reparatur & Bedarf automatisch als Werbungskosten erfasst", 0.68, 0.78, 0.88, "GameFontHighlightSmall")
		legend:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -84)

		local rstBtn = UI:CreateButton(card, "Session zurücksetzen", 150, 22, function()
			if tax.ResetCashflowSession then tax:ResetCashflowSession() end
			PluribusMainFrame:ShowTab(frame, "Economy")
		end)
		rstBtn:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -10, 10)
		y = y - 126

		local cats = {
			{ key = "loot",   label = "Loot & Münzen" },
			{ key = "quest",  label = "Quest-Belohnungen" },
			{ key = "vendor", label = "Händler (An-/Verkauf)" },
			{ key = "ah",     label = "Auktionshaus (GewSt)" },
			{ key = "repair", label = "Reparatur (Absetzbar)" },
			{ key = "mail",   label = "Post & Handel" },
			{ key = "other",  label = "Flug & Sonstiges" },
		}
		local maxCatVol = 1
		local parsedCats = {}
		for _, cd in ipairs(cats) do
			local raw = sum.byCategory and sum.byCategory[cd.key]
			local inc = (type(raw) == "table" and tonumber(raw.inc)) or (type(raw) == "number" and raw) or 0
			local exp = (type(raw) == "table" and tonumber(raw.exp)) or 0
			local vol = math.max(inc, exp)
			if vol > maxCatVol then maxCatVol = vol end
			table.insert(parsedCats, { key = cd.key, label = cd.label, inc = inc, exp = exp, net = inc - exp, vol = vol })
		end

		for idx, cd in ipairs(parsedCats) do
			local row = UI:CreateListRow(scroll.content, 696, 28, idx)
			row:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)
			local l1 = UI:CreateLabel(row, cd.label, 0.92, 0.95, 0.99, "GameFontHighlightSmall")
			l1:SetPoint("LEFT", row, "LEFT", 10, 0)
			l1:SetWidth(164)

			if UI.CreateVisualGauge then
				local isPos = cd.net >= 0
				local col = (cd.vol == 0) and { 0.30, 0.36, 0.46 } or (isPos and { 0.16, 0.72, 0.42 } or { 0.88, 0.32, 0.32 })
				local rightTxt = (cd.vol == 0) and "|cff64748b—|r" or ((isPos and "|cff4ade80+" or "|cfff87171-") .. PluribusUtils:FormatGold(math.abs(cd.net)) .. "|r")
				local g = UI:CreateVisualGauge(row, 496, 18, {
					value = cd.vol,
					max = maxCatVol,
					color = col,
					rightText = rightTxt,
					tooltipTitle = cd.label,
					tooltipLines = {
						string.format("Einnahmen: |cff4ade80+%s|r", PluribusUtils:FormatGold(cd.inc)),
						string.format("Ausgaben: |cfff87171-%s|r", PluribusUtils:FormatGold(cd.exp)),
						string.format("Netto-Bilanz: %s%s%s|r", isPos and "|cff4ade80" or "|cfff87171", isPos and "+" or "-", PluribusUtils:FormatGold(math.abs(cd.net))),
					},
				})
				g:SetPoint("LEFT", l1, "RIGHT", 10, 0)
			else
				local txt = string.format("Einnahmen: |cff4ade80+%s|r   ·   Ausgaben: |cfff87171-%s|r",
					PluribusUtils:FormatGold(cd.inc), PluribusUtils:FormatGold(cd.exp))
				local l2 = UI:CreateLabel(row, txt, 1, 1, 1, "GameFontHighlightSmall")
				l2:SetPoint("LEFT", l1, "RIGHT", 10, 0)
			end
			y = y - 30
		end

	-- ------------------------------------------------------------------------
	-- SUB-TAB 4: BUCHUNGSJOURNAL (Chronological Tax & Deduction Ledger)
	-- ------------------------------------------------------------------------
	else
		local db = PluribusHive:GetDB()
		local hist = (db.tax and db.tax.history) or {}
		local TAG_MAP = {
			PAID     = "|cff4ade80[BEZAHLT]|r ",
			ACCRUED  = "|cfffbbf24[STEUER]|r ",
			DEDUCT   = "|cff38bdf8[WERBUNG]|r ",
			PET      = "|cffa78bfa[HAUSTIER]|r ",
			LUXURY   = "|cfff472b6[LUXUS]|r ",
			LATEFEE  = "|cfff87171[SÄUMNIS]|r ",
			EVASION  = "|cfff87171[FAHNDUNG]|r ",
		}
		for idx, h in ipairs(hist) do
			local row = UI:CreateListRow(scroll.content, 696, 26, idx)
			row:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)
			local tag = TAG_MAP[h.kind] or "|cfffbbf24[BUCHUNG]|r "
			local tsStr = (h.ts and h.ts > 0 and date) and date("%d.%m. %H:%M", h.ts) or ""
			local l1 = UI:CreateLabel(row, tag .. PluribusUtils:FormatGold(h.copper or 0) .. "  —  " .. tostring(h.note or ""), 0.94, 0.96, 1.0, "GameFontHighlightSmall")
			l1:SetPoint("LEFT", row, "LEFT", 8, 0)
			if tsStr ~= "" then
				local lTs = UI:CreateLabel(row, tsStr, 0.56, 0.66, 0.78, "GameFontHighlightSmall")
				lTs:SetPoint("RIGHT", row, "RIGHT", -8, 0)
			end
			y = y - 28
		end
		if #hist == 0 then
			local em = UI:CreateLabel(scroll.content, "Noch keine Buchungen im Finanzamt-Journal vorhanden.", 0.68, 0.78, 0.88)
			em:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 6, -8)
		end
	end

	scroll.content:SetHeight(math.max(260, math.abs(y) + 12))
end

-- ============================================================================
-- TAB 7: NAV & GUIDES (Compass Arrow HUD + Distributed Hive Compute Guides)
-- ============================================================================
function PluribusMainFrame:ShowNavigationTab(frame)
	local UI = _G.PluribusUIFramework
	local p = frame.contentFrame

	local function SwitchNav(mode)
		PluribusMainFrame.navSubTab = mode
		PluribusMainFrame:ShowTab(frame, "Nav & Guides")
	end

	local bCompass = UI:CreateButton(p, "Compass & Waypoints", 164, 26, function() SwitchNav("compass") end)
	bCompass:SetPoint("TOPLEFT", p, "TOPLEFT", 14, -10)
	bCompass:SetActiveState(self.navSubTab ~= "guides" and self.navSubTab ~= "wayfinder")

	local bGuides = UI:CreateButton(p, "1-60 Leveling Guides", 174, 26, function() SwitchNav("guides") end)
	bGuides:SetPoint("LEFT", bCompass, "RIGHT", 6, 0)
	bGuides:SetActiveState(self.navSubTab == "guides")

	local bWayfinder = UI:CreateButton(p, "Wayfinder (Skill/Zonen/Gear)", 202, 26, function() SwitchNav("wayfinder") end)
	bWayfinder:SetPoint("LEFT", bGuides, "RIGHT", 6, 0)
	bWayfinder:SetActiveState(self.navSubTab == "wayfinder")

	local holder = CreateFrame("Frame", nil, p)
	holder:SetPoint("TOPLEFT", p, "TOPLEFT", 0, -40)
	holder:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", 0, 0)

	local availW = math.max(580, math.floor((p:GetWidth() or 752) - 24))
	local availH = math.max(340, math.floor((p:GetHeight() or 462) - 46))

	if self.navSubTab == "guides" then
		if _G.PluribusHiveCompute and _G.PluribusHiveCompute.RenderPanel then
			_G.PluribusHiveCompute:RenderPanel(holder, availW, availH, function()
				PluribusMainFrame:ShowTab(frame, "Nav & Guides")
			end)
		else
			local lbl = UI:CreateLabel(holder, "Hive Compute Engine is loading...", 0.85, 0.72, 0.35)
			lbl:SetPoint("CENTER")
		end
	elseif self.navSubTab == "wayfinder" then
		if _G.PluribusHiveForever and _G.PluribusHiveForever.RenderEmbedded then
			_G.PluribusHiveForever:RenderEmbedded(holder, availW, availH, function()
				PluribusMainFrame:ShowTab(frame, "Nav & Guides")
			end)
		else
			RenderDisabledAddonNotice(holder, "PluribusNavigation", "Wayfinder Guides")
		end
	else
		if _G.PluribusNavigationUI and _G.PluribusNavigationUI.RenderEmbedded then
			_G.PluribusNavigationUI:RenderEmbedded(holder, availW, availH, function()
				PluribusMainFrame:ShowTab(frame, "Nav & Guides")
			end)
		else
			RenderDisabledAddonNotice(holder, "PluribusNavigation", "Navigation, Pathfinder & Wayfinder")
		end
	end
end

-- ============================================================================
-- TAB 3: ECONOMY (AH Markt & DB | Gilden-Marktplatz | Finanzamt)
-- ============================================================================
function PluribusMainFrame:ShowMarketToolsTab(frame)
	local UI = _G.PluribusUIFramework
	local p = frame.contentFrame

	if self.toolsSubTab == "cooldowns" or self.toolsSubTab == "modules" then
		self.toolsSubTab = "market"
	elseif self.toolsSubTab == "cashflow" then
		self.toolsSubTab = "tax"
		self.taxSubTab = "cashflow"
	end

	local function SwitchTool(mode)
		PluribusMainFrame.toolsSubTab = mode
		PluribusMainFrame:ShowTab(frame, "Economy")
	end

	local bMarket = UI:CreateButton(p, "AH Markt & DB", 142, 26, function() SwitchTool("market") end)
	bMarket:SetPoint("TOPLEFT", p, "TOPLEFT", 14, -12)
	bMarket:SetActiveState(self.toolsSubTab == "market")

	local bExch = UI:CreateButton(p, "Gilden-Marktplatz", 150, 26, function()
		if _G.PluribusRaidCommand and _G.PluribusRaidCommand.RequestExchangeSync then
			local now = time and time() or 0
			if not _G.PluribusRaidCommand._lastExchSyncReq or (now - _G.PluribusRaidCommand._lastExchSyncReq) > 30 then
				_G.PluribusRaidCommand._lastExchSyncReq = now
				_G.PluribusRaidCommand:RequestExchangeSync()
			end
		end
		SwitchTool("exchange")
	end)
	bExch:SetPoint("LEFT", bMarket, "RIGHT", 6, 0)
	bExch:SetActiveState(self.toolsSubTab == "exchange")

	local bTax = UI:CreateButton(p, "Finanzamt", 136, 26, function() SwitchTool("tax") end)
	bTax:SetPoint("LEFT", bExch, "RIGHT", 6, 0)
	bTax:SetActiveState(self.toolsSubTab == "tax")

	if self.toolsSubTab ~= "market" then
		if frame._plbMarketPanel then frame._plbMarketPanel:Hide() end
		if _G.PluribusHiveAuction and _G.PluribusHiveAuction.CancelMarketQuery then
			_G.PluribusHiveAuction:CancelMarketQuery("mainFrame")
		end
	end

	if self.toolsSubTab == "exchange" then
		if _G.PluribusRaidCommand and _G.PluribusRaidCommand.RenderExchangeInto then
			local exHost = CreateFrame("Frame", nil, p)
			exHost:SetPoint("TOPLEFT", p, "TOPLEFT", 14, -44)
			exHost:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -14, 8)
			_G.PluribusRaidCommand:RenderExchangeInto(exHost, 724, 412, function()
				PluribusMainFrame:ShowTab(frame, "Economy")
			end)
		else
			RenderDisabledAddonNotice(p, "PluribusRaid", "Gilden-Marktplatz")
		end
		return
	end

	if self.toolsSubTab == "tax" then
		local taxHost = CreateFrame("Frame", nil, p)
		taxHost:SetPoint("TOPLEFT", p, "TOPLEFT", 0, -40)
		taxHost:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", 0, 0)
		self:ShowGuildTaxTab(frame, taxHost)
		return
	end

	do
		-- Persistent, preserved Market & P2P DB panel with TRUE Windowed Virtual Scrolling:
		-- Lazily instantiates ONLY the <=8 rows visible in the viewport (even across 15,000+ AH items),
		-- defers live GetItemInfo hydration during rapid scrollbar drags, and skips redundant row updates.
		local JUMP_STEP = 25
		local mp = frame._plbMarketPanel
		if not mp then
			mp = CreateFrame("Frame", nil, p)
			mp:SetPoint("TOPLEFT", p, "TOPLEFT", 0, -40)
			mp:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", 0, 0)
			mp._plbPreserve = true
			frame._plbMarketPanel = mp

			local banner = UI:CreateBannerCard(mp, 724, 52, "Interface\\Icons\\INV_Misc_Coin_02",
				"|cfffbbf24" .. L("MARKET_AH_TITLE") .. "|r",
				"",
				0.92, 0.72, 0.22)
			banner:SetPoint("TOPLEFT", mp, "TOPLEFT", 14, -4)
			mp._banner = banner

			local sLbl = UI:CreateLabel(mp, "|cfffbbf24" .. L("SEARCH") .. "|r", 1, 1, 1)
			sLbl:SetPoint("TOPLEFT", banner, "BOTTOMLEFT", 2, -11)
			mp._searchLbl = sLbl

			local searchBox = UI:CreateInputBox(mp, 224, 24)
			searchBox:SetPoint("LEFT", sLbl, "RIGHT", 6, 0)
			mp._searchBox = searchBox

			mp._currentResults = {}
			mp._totalCached = 0
			mp._isIndexing = false
			mp._scannedCount = 0
			mp._visibleRecords = {}
			mp._pendingVisibleItemIDs = {}

			local topBtn, prevJumpBtn, nextJumpBtn, bottomBtn, rangeInfoLbl

			local function ApplyRowItemMetadata(row, pr, isFastScroll)
				local liveName, liveLink, liveQuality, liveIcon = nil, nil, nil, nil
				if not isFastScroll then
					liveName, liveLink, liveQuality, _, _, _, _, _, _, liveIcon = PluribusUtils:GetItemInfo(pr.itemID)
					if not liveName then
						mp._pendingVisibleItemIDs[pr.itemID] = true
					else
						mp._pendingVisibleItemIDs[pr.itemID] = nil
					end
				end

				local displayName = liveName or pr.name or (pr.info and pr.info.name) or ("Item #" .. tostring(pr.itemID))
				local quality = liveQuality or pr.quality or (pr.info and pr.info.quality) or 1
				if pr.info then
					if liveName and liveName ~= "" and not pr.info.name then pr.info.name = liveName end
					if liveQuality ~= nil and pr.info.quality == nil then pr.info.quality = liveQuality end
				end

				local iconTex = liveIcon
					or (not isFastScroll and PluribusUtils and PluribusUtils:GetItemIcon(pr.itemID))
					or (pr.info and pr.info._cachedIcon)
					or "Interface\\Icons\\INV_Misc_QuestionMark"
				if liveIcon and pr.info then
					pr.info._cachedIcon = liveIcon
				end

				row._slot.icon:SetTexture(iconTex)
				local qr, qg, qb = 0.30, 0.38, 0.50
				if (quality >= 2 or quality == 0) and PluribusUtils and PluribusUtils.GetQualityRGB then
					qr, qg, qb = PluribusUtils:GetQualityRGB(quality)
				end
				if row._slot.SetBackdropBorderColor then
					row._slot:SetBackdropBorderColor(qr, qg, qb, quality >= 2 and 0.95 or 0.72)
				end
				row._slot._itemData = { itemID = pr.itemID, name = displayName, link = liveLink, quality = quality }
				row._itemID = pr.itemID
				row._itemName = displayName
				row._boundResolved = (liveName ~= nil)

				local qCol = PluribusUtils:GetQualityColor(quality)
				row._nameLbl:SetText(qCol .. displayName:sub(1, 34) .. "|r")
			end

			local function CreateMarketVirtualRow(viewport, slotIdx, rowW, rowH)
				local row = UI:CreateListRow(viewport, rowW, rowH, slotIdx)

				local slot = CreateFrame("Button", nil, row, BackdropTemplateMixin and "BackdropTemplate" or nil)
				slot:SetSize(26, 26)
				slot:SetPoint("LEFT", row, "LEFT", 6, 0)
				UI:ApplyBackdrop(slot, 0.05, 0.07, 0.11, 0.96, 0.30, 0.38, 0.50, 0.75)

				local icon = slot:CreateTexture(nil, "ARTWORK")
				icon:SetPoint("TOPLEFT", slot, "TOPLEFT", 2, -2)
				icon:SetPoint("BOTTOMRIGHT", slot, "BOTTOMRIGHT", -2, 2)
				icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
				slot.icon = icon

				local hl = slot:CreateTexture(nil, "HIGHLIGHT")
				hl:SetAllPoints(icon)
				hl:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
				hl:SetBlendMode("ADD")
				hl:SetAlpha(0.45)

				slot:SetScript("OnEnter", function(selfSlot)
					if not GameTooltip then return end
					local d = selfSlot._itemData
					if not d then return end
					GameTooltip:SetOwner(selfSlot, "ANCHOR_RIGHT")
					local ok = _G.PluribusUtils and _G.PluribusUtils:SetTooltipItem(GameTooltip, d.itemID, d.link)
					if not ok then
						GameTooltip:AddLine(d.name or ("Item #" .. tostring(d.itemID or "?")), 1, 1, 1)
					end
					GameTooltip:Show()
				end)
				slot:SetScript("OnLeave", function()
					if GameTooltip then GameTooltip:Hide() end
				end)

				local nameLbl = UI:CreateLabel(row, "")
				nameLbl:SetPoint("LEFT", slot, "RIGHT", 8, 0)

				local todoBtn = UI:CreateButton(row, L("PROF_ADD_TODO"), 56, 20, function()
					if row._itemID and _G.PluribusHiveProfessions then
						_G.PluribusHiveProfessions:AddNeededMaterial(row._itemID, 10)
					end
				end)
				todoBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)

				local ahBtn = UI:CreateButton(row, L("MARKET_SEARCH_IN_AH"), 84, 20, function()
					if row._itemName and _G.PluribusHiveAuction and _G.PluribusHiveAuction.SearchNativeAH then
						_G.PluribusHiveAuction:SearchNativeAH(row._itemName)
					end
				end, true)
				ahBtn:SetPoint("RIGHT", todoBtn, "LEFT", -4, 0)

				local priceLbl = UI:CreateLabel(row, "")
				priceLbl:SetPoint("RIGHT", ahBtn, "LEFT", -10, 0)

				row._slot = slot
				row._nameLbl = nameLbl
				row._priceLbl = priceLbl
				row:Hide()
				return row
			end

			local emptyLbl
			local vlist

			local function UpdateFooterControls(offset, firstIdx, lastIdx, totalMatches)
				PluribusMainFrame.ahScrollOffset = offset or 0
				local maxOffset = math.max(0, (totalMatches or 0) - (vlist and vlist:GetVisibleCount() or 8))

				if (totalMatches or 0) == 0 then
					mp._pendingVisibleItemIDs = {}
					mp._visibleRecords = {}
					if mp._isIndexing then
						emptyLbl:SetText("|cff38bdf8Indexiere AH-Datenbank...|r")
					else
						emptyLbl:SetText((mp._totalCached or 0) > 0 and L("MARKET_NO_MATCHES") or L("MARKET_EMPTY"))
					end
					emptyLbl:Show()
				else
					emptyLbl:Hide()
				end

				if mp._isIndexing then
					rangeInfoLbl:SetText(string.format("|cff38bdf8Indexiere... (%d gescannt)|r", mp._scannedCount or 0))
				elseif (totalMatches or 0) > 0 then
					rangeInfoLbl:SetText(string.format("Zeige %d–%d  |cff94a3b8von %d %s (Mausrad / Balken)|r",
						firstIdx or 1, lastIdx or 1, totalMatches, totalMatches == 1 and "Item" or "Items"))
				else
					rangeInfoLbl:SetText("|cff94a3b80 Items|r")
				end

				local canUp = (not mp._isIndexing) and (offset or 0) > 0
				local canDown = (not mp._isIndexing) and (offset or 0) < maxOffset
				for _, b in ipairs({ topBtn, prevJumpBtn }) do
					if b then
						if b.SetEnabled then b:SetEnabled(canUp) end
						b:SetAlpha(canUp and 1 or 0.42)
					end
				end
				for _, b in ipairs({ nextJumpBtn, bottomBtn }) do
					if b then
						if b.SetEnabled then b:SetEnabled(canDown) end
						b:SetAlpha(canDown and 1 or 0.42)
					end
				end
			end

			vlist = UI:CreateVirtualScrollList(mp, {
				width = 724,
				height = 290,
				rowHeight = 34,
				rowGap = 2,
				wheelStep = 3,
				shiftWheelStep = 12,
				createRow = CreateMarketVirtualRow,
				bindRow = function(row, pr, dataIdx, slotIdx, isFastScroll)
					if slotIdx == 1 then
						mp._pendingVisibleItemIDs = {}
						mp._visibleRecords = {}
					end
					mp._visibleRecords[slotIdx] = pr

					local copperVal = pr.copper or 0
					local repStr = tostring(pr.reporter or "?")
					local sameItem = (row._boundItemID == pr.itemID and row._boundCopper == copperVal and row._boundReporter == repStr)
					if sameItem and (isFastScroll or row._boundResolved) then
						return
					end

					ApplyRowItemMetadata(row, pr, isFastScroll)
					if not sameItem then
						row._priceLbl:SetText("|cfffbbf24" .. PluribusUtils:FormatGold(copperVal) .. "|r  |cff94a3b8(" .. repStr .. ")|r")
						row._boundItemID = pr.itemID
						row._boundCopper = copperVal
						row._boundReporter = repStr
					end
				end,
				onScrollChanged = function(offset, firstIdx, lastIdx, totalMatches)
					UpdateFooterControls(offset, firstIdx, lastIdx, totalMatches)
				end,
			})
			vlist:SetPoint("TOPLEFT", banner, "BOTTOMLEFT", 0, -36)
			mp._vlist = vlist
			mp._rowPool = vlist:GetRowPool()

			emptyLbl = UI:CreateLabel(vlist, "", 0.68, 0.78, 0.88)
			emptyLbl:SetPoint("TOPLEFT", vlist, "TOPLEFT", 8, -10)
			emptyLbl:Hide()
			mp._emptyLbl = emptyLbl

			-- Compact virtual-scroll footer with live range indicator & quick jump buttons
			local footerBar = CreateFrame("Frame", nil, mp)
			footerBar:SetSize(724, 24)
			footerBar:SetPoint("TOPLEFT", vlist, "BOTTOMLEFT", 0, -4)

			topBtn = UI:CreateButton(footerBar, "<<", 32, 22, function()
				if not mp._isIndexing then vlist:ScrollToTop() end
			end)
			topBtn:SetPoint("LEFT", footerBar, "LEFT", 0, 0)

			prevJumpBtn = UI:CreateButton(footerBar, "-" .. JUMP_STEP, 44, 22, function()
				if not mp._isIndexing then vlist:ScrollBy(-JUMP_STEP, false) end
			end)
			prevJumpBtn:SetPoint("LEFT", topBtn, "RIGHT", 4, 0)

			bottomBtn = UI:CreateButton(footerBar, ">>", 32, 22, function()
				if not mp._isIndexing then vlist:ScrollToBottom() end
			end)
			bottomBtn:SetPoint("RIGHT", footerBar, "RIGHT", 0, 0)

			nextJumpBtn = UI:CreateButton(footerBar, "+" .. JUMP_STEP, 44, 22, function()
				if not mp._isIndexing then vlist:ScrollBy(JUMP_STEP, false) end
			end)
			nextJumpBtn:SetPoint("RIGHT", bottomBtn, "LEFT", -4, 0)

			rangeInfoLbl = UI:CreateLabel(footerBar, "", 0.72, 0.82, 0.94)
			rangeInfoLbl:SetPoint("CENTER", footerBar, "CENTER", 0, 0)

			function mp:_UpdateBanner()
				local stats = (_G.PluribusHiveNetworkDB and _G.PluribusHiveNetworkDB:GetStats()) or { revision = 1, items = 0, quests = 0, npcs = 0, missing = 0 }
				if self._banner and self._banner.titleLabel then
					self._banner.titleLabel:SetText("|cfffbbf24" .. L("MARKET_AH_TITLE") .. " (Rev v" .. tostring(stats.revision or 1) .. ")|r")
				end
				if self._banner and self._banner.subLabel then
					self._banner.subLabel:SetText(string.format("Cached: %d items, %d quests, %d NPCs · Virtual scroll + frame-budgeted AH scan.", stats.items or 0, stats.quests or 0, stats.npcs or 0))
				end
			end

			function mp:_RefreshVisibleRowsMetadata()
				local pool = vlist:GetRowPool()
				local shown = vlist:GetShownCount()
				for i = 1, shown do
					local row = pool[i]
					local pr = self._visibleRecords[i]
					if row and pr and row:IsShown() and self._pendingVisibleItemIDs[pr.itemID] then
						ApplyRowItemMetadata(row, pr, false)
					end
				end
			end

			function mp:_RequestData(preserveOffset)
				if not _G.PluribusHiveAuction or not _G.PluribusHiveAuction.QueryMarketPricesAsync then
					self._currentResults = {}
					self._totalCached = 0
					self._isIndexing = false
					vlist:SetData({}, false)
					return
				end
				_G.PluribusHiveAuction:QueryMarketPricesAsync({
					owner = "mainFrame",
					query = PluribusMainFrame.ahSearchQuery or "",
					sortMode = PluribusMainFrame.ahSortMode or "recent",
					budgetMs = 2.5,
					previewSize = vlist:GetVisibleCount(),
					onProgress = function(previewItems, scannedCount)
						if not mp:IsVisible() then return end
						mp._isIndexing = true
						mp._scannedCount = scannedCount or 0
						mp._totalCached = scannedCount or 0
						vlist:SetData(previewItems or {}, false)
					end,
					onComplete = function(sortedItems, totalCached)
						if not mp:IsVisible() then return end
						mp._currentResults = sortedItems or {}
						mp._totalCached = totalCached or 0
						mp._isIndexing = false
						vlist:SetData(mp._currentResults, preserveOffset == true)
						if preserveOffset and (PluribusMainFrame.ahScrollOffset or 0) > 0 then
							vlist:SetOffset(PluribusMainFrame.ahScrollOffset, false)
						end
					end,
				})
			end

			local sortRecentBtn, sortPriceBtn, sortNameBtn
			local function SyncSortButtons()
				local m = PluribusMainFrame.ahSortMode or "recent"
				sortRecentBtn:SetActiveState(m == "recent")
				sortPriceBtn:SetActiveState(m == "price")
				sortNameBtn:SetActiveState(m == "name")
			end
			mp._SyncSortButtons = SyncSortButtons

			local function SetSort(m)
				if PluribusMainFrame.ahSortMode == m and not mp._isIndexing then return end
				PluribusMainFrame.ahSortMode = m
				PluribusMainFrame.ahScrollOffset = 0
				SyncSortButtons()
				mp:_RequestData(false)
			end

			sortRecentBtn = UI:CreateButton(mp, L("MARKET_SORT_RECENT"), 68, 24, function() SetSort("recent") end)
			sortRecentBtn:SetPoint("LEFT", searchBox, "RIGHT", 10, 0)

			sortPriceBtn = UI:CreateButton(mp, L("MARKET_SORT_PRICE"), 62, 24, function() SetSort("price") end)
			sortPriceBtn:SetPoint("LEFT", sortRecentBtn, "RIGHT", 4, 0)

			sortNameBtn = UI:CreateButton(mp, L("MARKET_SORT_NAME"), 62, 24, function() SetSort("name") end)
			sortNameBtn:SetPoint("LEFT", sortPriceBtn, "RIGHT", 4, 0)

			-- 0.20s search debounce so rapid typing never re-scans DB on every keystroke
			local searchDebounce = CreateFrame("Frame", nil, mp)
			searchDebounce:Hide()
			local debounceRem = 0
			searchDebounce:SetScript("OnUpdate", function(sf, elapsed)
				debounceRem = debounceRem - (elapsed or 0)
				if debounceRem <= 0 then
					sf:Hide()
					if mp:IsVisible() then
						mp:_RequestData(false)
					end
				end
			end)

			searchBox:SetScript("OnTextChanged", function(selfBox, isUserInput)
				if isUserInput == false then return end
				PluribusMainFrame.ahSearchQuery = selfBox:GetText() or ""
				PluribusMainFrame.ahScrollOffset = 0
				debounceRem = 0.20
				searchDebounce:Show()
			end)
		end

		if mp._searchBox and mp._searchBox:GetText() ~= (self.ahSearchQuery or "") then
			mp._searchBox:SetText(self.ahSearchQuery or "")
		end
		if mp._SyncSortButtons then mp._SyncSortButtons() end
		if mp._UpdateBanner then mp:_UpdateBanner() end
		mp:Show()
		mp:_RequestData(true)
	end
end

-- ============================================================================
-- TAB 5: RAID & HEAL (Live Raid Cooldowns | HealBot & Decursive)
-- ============================================================================
function PluribusMainFrame:ShowRaidHealTab(frame)
	local UI = _G.PluribusUIFramework
	local p = frame.contentFrame

	local function SwitchRH(mode)
		PluribusMainFrame.raidHealSubTab = mode
		PluribusMainFrame:ShowTab(frame, "Raid & Heal")
	end

	local bCd = UI:CreateButton(p, "Raid Cooldowns", 136, 26, function() SwitchRH("cooldowns") end)
	bCd:SetPoint("TOPLEFT", p, "TOPLEFT", 14, -12)
	bCd:SetActiveState(self.raidHealSubTab ~= "healbot")

	local bHb = UI:CreateButton(p, "HealBot & Decursive", 162, 26, function() SwitchRH("healbot") end)
	bHb:SetPoint("LEFT", bCd, "RIGHT", 6, 0)
	bHb:SetActiveState(self.raidHealSubTab == "healbot")

	local bCodex = UI:CreateButton(p, "Codex & Attune", 122, 26, function()
		if _G.PluribusCodex and _G.PluribusCodex.Open then _G.PluribusCodex:Open("attune") end
	end)
	bCodex:SetPoint("LEFT", bHb, "RIGHT", 12, 0)

	if self.raidHealSubTab == "healbot" then
		local hbHost = CreateFrame("Frame", nil, p)
		hbHost:SetPoint("TOPLEFT", p, "TOPLEFT", 0, -40)
		hbHost:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", 0, 0)
		self:ShowHealBotTab(frame, hbHost)
		return
	end

	local cdMod = _G.PluribusHiveCooldowns
	local rtMod = _G.PluribusHiveRaidTools

	local stripBtn = UI:CreateButton(p, "Overlay An/Aus", 112, 26, function()
		if _G.PluribusHiveUI then _G.PluribusHiveUI:ToggleCooldownOverlay() end
	end, true)
	stripBtn:SetPoint("TOPRIGHT", p, "TOPRIGHT", -14, -12)

	local curScope = (cdMod and cdMod.GetScope and cdMod:GetScope()) or "ALL"
	local scGroup = UI:CreateButton(p, "Gruppe", 68, 22, function()
		if cdMod then cdMod:SetScope("GROUP") end
		PluribusMainFrame:ShowTab(frame, "Raid & Heal")
	end)
	scGroup:SetPoint("TOPLEFT", p, "TOPLEFT", 14, -44)
	scGroup:SetActiveState(curScope == "GROUP")

	local scGuild = UI:CreateButton(p, "Gilde", 60, 22, function()
		if cdMod then cdMod:SetScope("GUILD") end
		PluribusMainFrame:ShowTab(frame, "Raid & Heal")
	end)
	scGuild:SetPoint("LEFT", scGroup, "RIGHT", 4, 0)
	scGuild:SetActiveState(curScope == "GUILD")

	local scAll = UI:CreateButton(p, "Alle", 52, 22, function()
		if cdMod then cdMod:SetScope("ALL") end
		PluribusMainFrame:ShowTab(frame, "Raid & Heal")
	end)
	scAll:SetPoint("LEFT", scGuild, "RIGHT", 4, 0)
	scAll:SetActiveState(curScope == "ALL")

	local cfgBtn = UI:CreateButton(p, "Auswahl (Optionen)", 128, 22, function()
		if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then
			_G.PluribusSettingsPanel:Open("Raid, DBM & Cooldowns")
		end
	end)
	cfgBtn:SetPoint("TOPRIGHT", p, "TOPRIGHT", -14, -44)

	local rcBtn = UI:CreateButton(p, L("RAID_READY_BTN"), 94, 22, function()
		if rtMod and rtMod.OpenReadyCheckWindow then rtMod:OpenReadyCheckWindow(true) end
	end)
	rcBtn:SetPoint("RIGHT", cfgBtn, "LEFT", -6, 0)

	local barBtn = UI:CreateButton(p, L("RAID_MARKER_BAR"), 90, 22, function()
		if rtMod and rtMod.ToggleMarkerBar then rtMod:ToggleMarkerBar() end
	end)
	barBtn:SetPoint("RIGHT", rcBtn, "LEFT", -6, 0)

	local scroll = UI:CreateScrollFrame(p, "PluribusHubCDScroll", 724, 372)
	scroll:SetPoint("TOPLEFT", p, "TOPLEFT", 14, -74)
	local active = (cdMod and cdMod:GetActiveCooldowns()) or {}
	local y = -4
	for _, cd in ipairs(active) do
		local r, g, b = UI:GetClassColor(cd.class)
		local bar = UI:CreateStatusBar(scroll.content, 696, 24, r, g, b)
		bar:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)
		local pct = math.max(0, math.min(100, (cd.remaining / math.max(1, cd.duration)) * 100))
		local est = cd.estimated and " |cff94a3b8[Est]|r" or " |cff4ade80[Exact]|r"
		bar:SetBarData(pct, string.format("[%s] %s — %s%s", cd.category, cd.player, cd.name, est), PluribusUtils:FormatTime(cd.remaining), r, g, b)
		y = y - 28
	end
	if #active == 0 then
		local em = UI:CreateBannerCard(scroll.content, 694, 58, "Interface\\Icons\\Spell_Holy_BorrowedTime",
			"|cff4ade80Alle ausgewählten Gilden- & Raid-Cooldowns sind bereit|r",
			"Welche Cooldowns angezeigt werden, lässt sich unter Einstellungen → Raid, DBM & Cooldowns festlegen.",
			0.29, 0.87, 0.50)
		em:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)
	end
	scroll.content:SetHeight(math.max(350, math.abs(y) + 12))
end

function PluribusMainFrame:ShowHealBotTab(frame, host)
	local UI = _G.PluribusUIFramework
	local content = host or frame.contentFrame
	local hd = _G.PluribusHealDecursive
	if hd and not hd.initialized and hd.Initialize then
		pcall(hd.Initialize, hd)
	end
	if not hd then
		RenderDisabledAddonNotice(content, "PluribusHealer", "HealBot & Decursive")
		return
	end
	if not UI then return end

	hd.config = type(hd.config) == "table" and hd.config or {}
	local cfg = hd.config
	if type(cfg.bindings) ~= "table" then cfg.bindings = {} end
	if type(cfg.customDebuffs) ~= "table" then cfg.customDebuffs = {} end
	if type(cfg.ignoredDebuffs) ~= "table" then cfg.ignoredDebuffs = {} end
	local activeSub = self.healSubTab or "clickcast"
	if activeSub == "preview" then
		activeSub = "clickcast"
		self.healSubTab = "clickcast"
	end
	local activeMod = self.healModTab or "none" -- none | shift | ctrl | alt
	local cls = (hd.GetPlayerClass and select(2, pcall(hd.GetPlayerClass, hd))) or "PRIEST"
	local gridVisible = (hd.gridFrame and hd.gridFrame:IsShown()) or false
	local panelW = math.max(700, math.floor((content:GetWidth() or 752) - 28))
	local bodyH = math.max(260, math.floor((content:GetHeight() or (host and 424 or 464)) - 114))

	-- Clean Header Status & Quick-Launch Banner (zero inline shortcut clutter)
	local banner = UI:CreateCard(content, panelW, 56)
	banner:SetPoint("TOPLEFT", 14, -6)

	local title = banner:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 14, -8)
	title:SetText("|cff38bdf8Pluribus HealBot + Decursive|r")

	local dispMode = (hd.GetDisplayMode and select(2, pcall(hd.GetDisplayMode, hd))) or (cfg.enabled == false and "off" or (cfg.showSolo and "always" or "group"))
	local stateStr = (hd.testBarCount and hd.testBarCount > 0)
		and ("|cfffbbf24Test-Balken (" .. hd.testBarCount .. ")|r")
		or (dispMode == "always" and "|cff4ade80Immer an|r"
			or (dispMode == "group" and (gridVisible and "|cff4ade80Nur Gruppe/Raid (aktiv)|r" or "|cfffbbf24Nur Gruppe/Raid (Solo aus)|r")
			or "|cfff87171Immer aus|r"))
	local modeStr = cfg.compactMUF and "Kompakt-MUF" or ("Skin: " .. tostring(cfg.activeSkin or "Standard"))
	local sub = banner:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	sub:SetPoint("TOPLEFT", 14, -30)
	sub:SetWidth(math.max(220, panelW - 306))
	if sub.SetJustifyH then sub:SetJustifyH("LEFT") end
	if sub.SetWordWrap then sub:SetWordWrap(false) end
	sub:SetText(string.format("Status: %s  ·  %s  ·  Klasse: |cfffbbf24%s|r  ·  Heilungen: |cff4ade80%d|r  ·  Cleanse: |cff38bdf8%d|r",
		stateStr, modeStr, tostring(cls), (hd.sessionStats and hd.sessionStats.casts) or 0, (hd.sessionStats and hd.sessionStats.cleanses) or 0))

	local function RefreshHealTab()
		PluribusMainFrame.raidHealSubTab = "healbot"
		PluribusMainFrame:ShowTab(frame, "Raid & Heal")
	end

	local offBtn = UI:CreateButton(banner, "Aus", 48, 24, function()
		if hd.testBarCount and hd.testBarCount > 0 then hd:SetTestBars(0) end
		hd:SetDisplayMode("off")
		RefreshHealTab()
	end, dispMode == "off")
	offBtn:SetPoint("RIGHT", -10, 0)

	local grpBtn = UI:CreateButton(banner, "Gruppe/Raid", 94, 24, function()
		if hd.testBarCount and hd.testBarCount > 0 then hd:SetTestBars(0) end
		hd:SetDisplayMode("group")
		RefreshHealTab()
	end, dispMode == "group")
	grpBtn:SetPoint("RIGHT", offBtn, "LEFT", -4, 0)

	local alwaysBtn = UI:CreateButton(banner, "Immer an", 74, 24, function()
		if hd.testBarCount and hd.testBarCount > 0 then hd:SetTestBars(0) end
		hd:SetDisplayMode("always")
		RefreshHealTab()
	end, dispMode == "always")
	alwaysBtn:SetPoint("RIGHT", grpBtn, "LEFT", -4, 0)

	local mufBtn = UI:CreateButton(banner, cfg.compactMUF and "MUF" or "Grid", 52, 24, function()
		hd:ToggleCompactMUF()
		RefreshHealTab()
	end)
	mufBtn:SetPoint("RIGHT", alwaysBtn, "LEFT", -6, 0)

	-- 4 Core Sub-tabs (Test-Balken, Reset & Stats via /hb test, /hb reset, /hb stats)
	local subTabs = {
		{ key = "clickcast", label = "Klick-Zauber (20)", w = 148 },
		{ key = "decursive", label = "Decursive & Debuffs", w = 160 },
		{ key = "groups",    label = "Gruppen & Tanks",   w = 148 },
		{ key = "layout",    label = "Skins & Layout",    w = 140 },
	}
	local sx = 14
	for _, st in ipairs(subTabs) do
		local b = UI:CreateButton(content, st.label, st.w, 24, function()
			PluribusMainFrame.healSubTab = st.key
			PluribusMainFrame:ShowTab(frame, "Raid & Heal")
		end, activeSub == st.key)
		b:SetPoint("TOPLEFT", sx, -70)
		sx = sx + st.w + 6
	end

	local bodyCard = UI:CreateCard(content, panelW, bodyH)
	bodyCard:SetPoint("TOPLEFT", 14, -100)
	local scroll = UI:CreateScrollFrame(bodyCard, "PluribusHealBotBodyScroll", panelW - 14, bodyH - 14)
	scroll:SetPoint("TOPLEFT", bodyCard, "TOPLEFT", 7, -7)
	local body = scroll.content
	local endY = -360

	if activeSub == "clickcast" then
		local hdr = UI:CreateLabel(body, "|cff38bdf8HealBot 20-Slot Klick-Zauber-Matrix (Alle 5 Maustasten × 4 Modifikatoren)|r", 1, 1, 1, "GameFontNormal")
		hdr:SetPoint("TOPLEFT", 8, -6)

		local desc = UI:CreateLabel(body, "Unterstützt Zauber (auch mit Rang), 'Target', 'Menu', 'Focus', 'Assist', 'Item:<Name>' und 'Macro:<Name>'.", 0.68, 0.76, 0.86, "GameFontHighlightSmall")
		desc:SetPoint("TOPLEFT", 8, -24)

		-- Modifier selector pills
		local modDefs = {
			{ key = "none",  prefix = "",       label = "Ohne Modifikator" },
			{ key = "shift", prefix = "shift-", label = "Shift + Klick" },
			{ key = "ctrl",  prefix = "ctrl-",  label = "Strg + Klick" },
			{ key = "alt",   prefix = "alt-",   label = "Alt + Klick" },
		}
		local mx = 8
		local activePrefix = ""
		for _, md in ipairs(modDefs) do
			if md.key == activeMod then activePrefix = md.prefix end
			local mb = UI:CreateButton(body, md.label, 146, 24, function()
				PluribusMainFrame.healModTab = md.key
				PluribusMainFrame:ShowTab(frame, "HealBot")
			end, activeMod == md.key)
			mb:SetPoint("TOPLEFT", mx, -46)
			mx = mx + 152
		end

		local boxes = {}
		local y = -82
		for _, slot in ipairs(hd.CLICK_SLOTS or {}) do
			if slot.prefix == activePrefix then
				local lbl = UI:CreateLabel(body, slot.label .. ":", 0.90, 0.94, 0.98, "GameFontHighlight")
				lbl:SetPoint("TOPLEFT", 10, y - 5)
				lbl:SetWidth(138)
				if lbl.SetJustifyH then lbl:SetJustifyH("LEFT") end

				local eb = UI:CreateEditBox(body, 260, 24, "Zauber, Target, Menu, Item:..., Macro:...")
				eb:SetPoint("TOPLEFT", 154, y)
				eb:SetText((cfg.bindings and cfg.bindings[slot.key]) or "")
				boxes[slot.key] = eb

				local tBtn = UI:CreateButton(body, "Target", 56, 22, function() eb:SetText("Target") end)
				tBtn:SetPoint("LEFT", eb, "RIGHT", 6, 0)
				local mBtn = UI:CreateButton(body, "Menu", 52, 22, function() eb:SetText("Menu") end)
				mBtn:SetPoint("LEFT", tBtn, "RIGHT", 4, 0)
				local fBtn = UI:CreateButton(body, "Focus", 52, 22, function() eb:SetText("Focus") end)
				fBtn:SetPoint("LEFT", mBtn, "RIGHT", 4, 0)
				local clrB = UI:CreateButton(body, "X", 24, 22, function() eb:SetText("") end)
				clrB:SetPoint("LEFT", fBtn, "RIGHT", 4, 0)

				y = y - 36
			end
		end

		local rezCB = UI:CreateCheckbox(body, "SmartCast Auto-Wiederbelebung (Linksklick auf tote Verbündete außerhalb des Kampfes belebt wieder)", cfg.smartCastRes ~= false, function(checked)
			cfg.smartCastRes = checked
			hd:SaveConfig()
			hd:RequestRebuild()
		end)
		rezCB:SetPoint("TOPLEFT", 10, y - 8)
		y = y - 42

		local saveBtn = UI:CreateButton(body, "Klick-Zauber speichern & anwenden", 244, 28, function()
			cfg.bindings = cfg.bindings or {}
			for key, eb in pairs(boxes) do
				local txt = (eb:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
				cfg.bindings[key] = txt
			end
			hd:SaveConfig()
			hd:RequestRebuild()
			UI:ShowNotification("HealBot Klick-Zauber gespeichert & angewendet!", 2.0)
		end, true)
		saveBtn:SetPoint("TOPLEFT", 10, y)
		endY = y - 40

	elseif activeSub == "decursive" then
		local hdr = UI:CreateLabel(body, "|cff38bdf8Decursive Entzaubern, Raid-Auren & Benutzerdefinierte Debuffs|r", 1, 1, 1, "GameFontNormal")
		hdr:SetPoint("TOPLEFT", 8, -6)

		local lbl1 = UI:CreateLabel(body, "Primärer Cleanse (Ecke Linksklick):", 0.90, 0.94, 0.98)
		lbl1:SetPoint("TOPLEFT", 10, -36)
		local eb1 = UI:CreateEditBox(body, 250, 24, "z.B. Magiebannung / Fluch aufheben")
		eb1:SetPoint("TOPLEFT", 256, -32)
		eb1:SetText(cfg.cleansePrimary or "")

		local lbl2 = UI:CreateLabel(body, "Sekundärer Cleanse (Ecke Rechtsklick):", 0.90, 0.94, 0.98)
		lbl2:SetPoint("TOPLEFT", 10, -68)
		local eb2 = UI:CreateEditBox(body, 250, 24, "z.B. Krankheit / Vergiftung aufheben")
		eb2:SetPoint("TOPLEFT", 256, -64)
		eb2:SetText(cfg.cleanseSecondary or "")

		local saveCleanse = UI:CreateButton(body, "Speichern", 100, 24, function()
			cfg.cleansePrimary = (eb1:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
			cfg.cleanseSecondary = (eb2:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
			hd:SaveConfig()
			hd:RequestRebuild()
			UI:ShowNotification("Decursive Cleanse-Zauber gespeichert!", 2.0)
		end, true)
		saveCleanse:SetPoint("LEFT", eb1, "RIGHT", 8, 0)

		local y = -102
		local toggles = {
			{ key = "highlightDebuffs",  label = "Debuffs farbig hervorheben (Magie / Fluch / Gift / Krankheit + Boss-Prioritäts-Debuffs)" },
			{ key = "onlyDispellable",   label = "Nur selbst bannbare Debuffs & kritische Boss-Debuffs anzeigen" },
			{ key = "alertSound",        label = "Decursive-Warnton bei neuem bannbarem/kritischem Debuff abspielen" },
			{ key = "showIncomingHeals", label = "Eingehende Heilungen (Incoming Heal Prediction) als grünen Balken anzeigen" },
			{ key = "showHoTTimers",     label = "Erweiterte HoT- & Schild-Timer (Erneuerung, Schild, Verjüngung, BoP, Furchtschutz, Anregen...)" },
			{ key = "showMissingBuffs",  label = "Fehlenden Klassen-Raidbuff mit goldenem [B]-Hinweis markieren" },
			{ key = "showAggro",         label = "Roter Aggro-/Bedrohungs-Rahmen bei angegriffenen Verbündeten" },
			{ key = "fadeOutOfRange",    label = "Verbündete außerhalb der Heilreichweite (40m) ausblassen" },
		}
		for _, t in ipairs(toggles) do
			local cb = UI:CreateCheckbox(body, t.label, cfg[t.key] == true, function(checked)
				cfg[t.key] = checked
				hd:SaveConfig()
				hd:RequestRebuild()
			end)
			cb:SetPoint("TOPLEFT", 10, y)
			y = y - 28
		end

		y = y - 6
		local cdLbl = UI:CreateLabel(body, "|cfffbbf24Eigener Prioritäts-Debuff hinzufügen (immer rot hervorheben):|r", 1, 1, 1, "GameFontHighlightSmall")
		cdLbl:SetPoint("TOPLEFT", 10, y)
		y = y - 22
		local cdBox = UI:CreateEditBox(body, 240, 22, "Debuff-Name (EN oder DE)")
		cdBox:SetPoint("TOPLEFT", 10, y)
		local cdAdd = UI:CreateButton(body, "+ Priorität", 90, 22, function()
			local n = (cdBox:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", ""):lower()
			if n ~= "" then
				cfg.customDebuffs = cfg.customDebuffs or {}
				cfg.customDebuffs[n] = true
				hd:SaveConfig()
				PluribusMainFrame:ShowTab(frame, "HealBot")
			end
		end, true)
		cdAdd:SetPoint("LEFT", cdBox, "RIGHT", 6, 0)
		local igAdd = UI:CreateButton(body, "+ Ignorieren", 96, 22, function()
			local n = (cdBox:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", ""):lower()
			if n ~= "" then
				cfg.ignoredDebuffs = cfg.ignoredDebuffs or {}
				cfg.ignoredDebuffs[n] = true
				hd:SaveConfig()
				PluribusMainFrame:ShowTab(frame, "HealBot")
			end
		end)
		igAdd:SetPoint("LEFT", cdAdd, "RIGHT", 6, 0)
		y = y - 30
		local curCustom = {}
		for k in pairs(cfg.customDebuffs or {}) do table.insert(curCustom, k) end
		if #curCustom > 0 then
			local cl = UI:CreateLabel(body, "|cfff87171Priorität:|r " .. table.concat(curCustom, ", "), 0.85, 0.90, 0.96, "GameFontHighlightSmall")
			cl:SetPoint("TOPLEFT", 10, y)
			y = y - 20
		end
		endY = y - 16

	elseif activeSub == "groups" then
		local hdr = UI:CreateLabel(body, "|cff38bdf8HealBot Balken-Gruppen, Sortierung, Raid-Gruppen 1-8 & Private Tanks|r", 1, 1, 1, "GameFontNormal")
		hdr:SetPoint("TOPLEFT", 8, -6)

		local y = -32
		local visLbl = UI:CreateLabel(body, "|cff38bdf8Sichtbarkeit des HealBot-Grids:|r", 1, 1, 1, "GameFontHighlightSmall")
		visLbl:SetPoint("TOPLEFT", 10, y)
		y = y - 22
		local visModes = {
			{ k = "always", l = "Immer an (auch Solo)" },
			{ k = "group",  l = "Nur in Gruppe / Raid" },
			{ k = "off",    l = "Immer aus" },
		}
		local vx = 10
		local curVis = (hd.GetDisplayMode and hd:GetDisplayMode()) or "group"
		for _, vm in ipairs(visModes) do
			local vb = UI:CreateButton(body, vm.l, 168, 22, function()
				hd:SetDisplayMode(vm.k)
				PluribusMainFrame:ShowTab(frame, "HealBot")
			end, curVis == vm.k)
			vb:SetPoint("TOPLEFT", vx, y)
			vx = vx + 174
		end
		y = y - 32

		local grpToggles = {
			{ key = "showMainTanks", label = "Main Tanks & Private Tanks immer ganz oben anpinnen" },
			{ key = "showPets",      label = "Begleiter (Pets) von Gruppe/Raid im Grid anzeigen" },
			{ key = "showTarget",    label = "Aktuelles Ziel (Target) als eigene HealBot-Kachel anzeigen (für NPCs/Eskorten)" },
			{ key = "showFocus",     label = "Fokus-Ziel (Focus) als eigene HealBot-Kachel anzeigen" },
		}
		for _, t in ipairs(grpToggles) do
			local cb = UI:CreateCheckbox(body, t.label, cfg[t.key] == true, function(checked)
				cfg[t.key] = checked
				hd:SaveConfig()
				hd:RequestRebuild()
			end)
			cb:SetPoint("TOPLEFT", 10, y)
			y = y - 28
		end

		y = y - 6
		local sLbl = UI:CreateLabel(body, "|cff38bdf8Sortierung der Balken:|r", 1, 1, 1, "GameFontHighlightSmall")
		sLbl:SetPoint("TOPLEFT", 10, y)
		y = y - 22
		local sortOpts = {
			{ k = "group",      l = "Raid-Gruppe" },
			{ k = "role",       l = "Rolle (Tank/Heal)" },
			{ k = "class",      l = "Klasse" },
			{ k = "name",       l = "Name (A-Z)" },
			{ k = "self_first", l = "Ich zuerst" },
		}
		local sx2 = 10
		for _, so in ipairs(sortOpts) do
			local sb = UI:CreateButton(body, so.l, 118, 22, function()
				cfg.sortBy = so.k
				hd:SaveConfig()
				hd:RequestRebuild()
				PluribusMainFrame:ShowTab(frame, "HealBot")
			end, (cfg.sortBy or "group") == so.k)
			sb:SetPoint("TOPLEFT", sx2, y)
			sx2 = sx2 + 124
		end
		y = y - 34

		local gfLbl = UI:CreateLabel(body, "|cff38bdf8Sichtbare Raid-Gruppen (1 - 8):|r", 1, 1, 1, "GameFontHighlightSmall")
		gfLbl:SetPoint("TOPLEFT", 10, y)
		y = y - 22
		cfg.groupFilter = cfg.groupFilter or { true, true, true, true, true, true, true, true }
		for g = 1, 8 do
			local on = cfg.groupFilter[g] ~= false
			local gb = UI:CreateButton(body, "Gr. " .. g, 72, 22, function()
				cfg.groupFilter[g] = not on
				hd:SaveConfig()
				hd:RequestRebuild()
				PluribusMainFrame:ShowTab(frame, "HealBot")
			end, on)
			gb:SetPoint("TOPLEFT", 10 + (g - 1) * 78, y)
		end
		y = y - 36

		-- Private Tanks Manager
		local ptLbl = UI:CreateLabel(body, "|cfffbbf24Private Tanks (immer oben fixiert — oder per /hb tank):|r", 1, 1, 1, "GameFontHighlightSmall")
		ptLbl:SetPoint("TOPLEFT", 10, y)
		y = y - 24
		local ptBox = UI:CreateEditBox(body, 180, 22, "Spielername (leer = Ziel)")
		ptBox:SetPoint("TOPLEFT", 10, y)
		local ptAdd = UI:CreateButton(body, "Tank pinnen / lösen", 136, 22, function()
			local n, added = hd:TogglePrivateTank(ptBox:GetText())
			if n then
				UI:ShowNotification(added and ("|cff4ade80Private Tank hinzugefügt: " .. n .. "|r") or ("|cff94a3b8Private Tank entfernt: " .. n .. "|r"), 2.0)
				PluribusMainFrame:ShowTab(frame, "HealBot")
			else
				UI:ShowNotification("|cfff87171Spielername eingeben oder Spieler anvisieren.|r", 2.0)
			end
		end, true)
		ptAdd:SetPoint("LEFT", ptBox, "RIGHT", 8, 0)
		y = y - 30
		local ptNames = {}
		for _, nm in pairs(cfg.privateTanks or {}) do table.insert(ptNames, nm) end
		table.sort(ptNames)
		local ptListLbl = UI:CreateLabel(body, #ptNames > 0 and ("|cff4ade80Gepinnte Tanks:|r " .. table.concat(ptNames, ", ")) or "|cff94a3b8Noch keine Private Tanks gepinnt.|r", 0.85, 0.90, 0.96, "GameFontHighlightSmall")
		ptListLbl:SetPoint("TOPLEFT", 10, y)
		endY = y - 30

	elseif activeSub == "layout" then
		local hdr = UI:CreateLabel(body, "|cff38bdf8HealBot Skins, Balkenfarben, Symbole & Grid-Geometrie|r", 1, 1, 1, "GameFontNormal")
		hdr:SetPoint("TOPLEFT", 8, -6)

		-- Skins Presets
		local skLbl = UI:CreateLabel(body, "1-Klick Skins / Presets:", 0.86, 0.92, 0.98, "GameFontHighlightSmall")
		skLbl:SetPoint("TOPLEFT", 10, -32)
		local skList = { "Standard", "Raid40", "Party", "Square", "MUF" }
		for idx, skName in ipairs(skList) do
			local sb = UI:CreateButton(body, skName, 112, 24, function()
				hd:ApplySkin(skName)
				UI:ShowNotification("|cff38bdf8HealBot Skin angewendet: " .. skName .. "|r", 2.0)
				PluribusMainFrame:ShowTab(frame, "HealBot")
			end, cfg.activeSkin == skName)
			sb:SetPoint("TOPLEFT", 10 + (idx - 1) * 118, -52)
		end

		-- Color Mode & HP Text Format
		local colLbl = UI:CreateLabel(body, "Balken-Farbmodus:", 0.86, 0.92, 0.98, "GameFontHighlightSmall")
		colLbl:SetPoint("TOPLEFT", 10, -88)
		local colOpts = { { k = "class", l = "Klassenfarbe" }, { k = "health", l = "HP-Verlauf (Grün->Rot)" }, { k = "dark", l = "Obsidian Dunkel" } }
		for idx, co in ipairs(colOpts) do
			local cb = UI:CreateButton(body, co.l, 152, 22, function()
				cfg.barColorMode = co.k; hd:SaveConfig(); hd:UpdateAllTilesVisuals()
				PluribusMainFrame:ShowTab(frame, "HealBot")
			end, (cfg.barColorMode or "class") == co.k)
			cb:SetPoint("TOPLEFT", 140 + (idx - 1) * 158, -84)
		end

		local hpLbl = UI:CreateLabel(body, "HP-Textformat:", 0.86, 0.92, 0.98, "GameFontHighlightSmall")
		hpLbl:SetPoint("TOPLEFT", 10, -118)
		local hpOpts = { { k = "deficit", l = "Defizit (-1.4k)" }, { k = "percent", l = "Prozent (68%)" }, { k = "current", l = "Aktuell/Max" }, { k = "none", l = "Aus" } }
		for idx, ho in ipairs(hpOpts) do
			local hb = UI:CreateButton(body, ho.l, 114, 22, function()
				cfg.hpTextFormat = ho.k; hd:SaveConfig(); hd:UpdateAllTilesVisuals()
				PluribusMainFrame:ShowTab(frame, "HealBot")
			end, (cfg.hpTextFormat or "deficit") == ho.k)
			hb:SetPoint("TOPLEFT", 140 + (idx - 1) * 120, -114)
		end

		-- Visual Icon & PowerBar Toggles
		local y = -148
		local visToggles = {
			{ key = "showPowerBar",   label = "Mana-/Wut-/Energie-Leiste (4px) am unteren Rand jeder Kachel anzeigen" },
			{ key = "showRaidIcons",  label = "Schlachtzugssymbole (Totenkopf, Kreuz, Stern...) auf Kacheln anzeigen" },
			{ key = "showRoleIcons",  label = "Rollen-Markierungen ([T] Tank / [H] Heiler) anzeigen" },
			{ key = "showReadyCheck", label = "Bereitschafts-Check Symbole ([OK] / [X] / ?) direkt auf dem Grid anzeigen" },
			{ key = "locked",         label = "Grid-Position sperren (verhindert versehentliches Verschieben)" },
		}
		for _, vt in ipairs(visToggles) do
			local cb = UI:CreateCheckbox(body, vt.label, cfg[vt.key] == true, function(checked)
				cfg[vt.key] = checked; hd:SaveConfig(); hd:RequestRebuild()
			end)
			cb:SetPoint("TOPLEFT", 10, y)
			y = y - 26
		end

		-- Geometry Steppers
		y = y - 6
		local controls = {
			{ key = "columns",     label = "Spalten pro Zeile",  step = 1,    min = 1,  max = 10, fmt = "%d" },
			{ key = "frameWidth",  label = "Kachel-Breite (px)", step = 8,    min = 64, max = 180, fmt = "%d px" },
			{ key = "frameHeight", label = "Kachel-Höhe (px)",   step = 4,    min = 28, max = 72, fmt = "%d px" },
			{ key = "scale",       label = "Skalierung",         step = 0.05, min = 0.7,max = 1.5, fmt = "%.2fx" },
		}
		for _, cDef in ipairs(controls) do
			local lbl = UI:CreateLabel(body, cDef.label .. ":", 0.90, 0.94, 0.98)
			lbl:SetPoint("TOPLEFT", 10, y - 4)
			local valFS = UI:CreateLabel(body, string.format(cDef.fmt, cfg[cDef.key] or cDef.min), 1, 0.85, 0.40, "GameFontNormal")
			valFS:SetPoint("TOPLEFT", 190, y - 4)

			local minusBtn = UI:CreateButton(body, "-", 28, 22, function()
				local nv = math.max(cDef.min, (cfg[cDef.key] or cDef.min) - cDef.step)
				cfg[cDef.key] = math.floor(nv * 100 + 0.5) / 100
				hd:SaveConfig(); hd:RequestRebuild(); PluribusMainFrame:ShowTab(frame, "HealBot")
			end)
			minusBtn:SetPoint("TOPLEFT", 268, y)
			local plusBtn = UI:CreateButton(body, "+", 28, 22, function()
				local nv = math.min(cDef.max, (cfg[cDef.key] or cDef.min) + cDef.step)
				cfg[cDef.key] = math.floor(nv * 100 + 0.5) / 100
				hd:SaveConfig(); hd:RequestRebuild(); PluribusMainFrame:ShowTab(frame, "HealBot")
			end)
			plusBtn:SetPoint("LEFT", minusBtn, "RIGHT", 6, 0)
			y = y - 30
		end

		local centerBtn = UI:CreateButton(body, "Standard-Position (Unten links)", 224, 26, function()
			cfg.point = { "BOTTOMLEFT", 24, 210 }
			if hd.gridFrame then
				hd.gridFrame:ClearAllPoints()
				hd.gridFrame:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 24, 210)
			end
			hd:SaveConfig(); hd:RequestRebuild()
			UI:ShowNotification("HealBot-Grid auf Standardposition (Unten links) zurückgesetzt.", 2.0)
			PluribusMainFrame:ShowTab(frame, "HealBot")
		end)
		centerBtn:SetPoint("TOPLEFT", 10, y - 6)
		endY = y - 44
	end

	body:SetHeight(math.max(390, math.abs(endY) + 16))
end

function PluribusMainFrame:Toggle()
	if _G.PluribusMainWindow then
		if _G.PluribusMainWindow:IsVisible() then
			_G.PluribusMainWindow:Hide()
		else
			_G.PluribusMainWindow:Show()
			self:ShowTab(_G.PluribusMainWindow, self.currentTab or "Guild Hub")
		end
	else
		self:Create():Show()
	end
end

return PluribusMainFrame
