-- PluribusCore Unified Settings Menu
-- Houses ALL suite, UI, HiveMind sharing/privacy, alerts, tooltips, market, and module settings
-- Registers natively inside WoW's Settings Menu tree (ESC -> Options -> AddOns -> Pluribus Suite + native subcategories!)
-- AND shows live Online/Offline status for all optional database addons (QuestieDB, WoWHeadDB, GatherMate2, GathererDB, etc.)

PluribusSettingsPanel = {
	categoryOrder = {
		"General & UI",
		"Navigation & Forever",
		"Wirtschaft, AH & Steuer",
		"HealBot & Decursive",
		"Raid, DBM & Cooldowns",
		"Loot, Codex & AtlasLoot",
		"Connoisseur & Restocker",
		"Guild Roster Manager (GRM)",
		"HiveMind Sharing",
		"Alerts, SOS & LFG",
		"Tooltips & idTip",
		"Modules & Data",
	},
	currentCategory = "General & UI",
	blizzardCategory = nil,
	blizzardCanvas = nil,
	blizzardSubCategories = {},
	blizzardSubCanvases = {},
	standaloneFrame = nil,
}
_G.PluribusSettingsPanel = PluribusSettingsPanel

-- Optional external database & companion addons supported by Pluribus
PluribusSettingsPanel.OPTIONAL_DATABASE_ADDONS = {
	{
		key = "PluribusDB",
		name = "PluribusDB (Suite DB)",
		desc = "Eigene Warcraft-Forever-Datenbank (Items, Quests, NPCs, Knoten, Zauber, GearSim, Guides & DBM)",
		addonNames = { "PluribusDB" },
		globals = { "PluribusDB" },
	},
	{
		key = "QuestieDB",
		name = "Questie / QuestieDB",
		desc = "Quest-, NPC-, Ziel- & Mob-Tooltip-Datenbank",
		addonNames = { "Questie", "QuestieDB" },
		globals = { "QuestieDB", "Questie" },
	},
	{
		key = "WoWHeadDB",
		name = "WoWHeadDB",
		desc = "Item-Quellen, Drop-Tabellen, Quests & NPCs",
		addonNames = { "WoWHeadDB", "WowHeadDB" },
		globals = { "WoWHeadDB", "WowHeadDB" },
	},
	{
		key = "GatherMate2",
		name = "GatherMate2",
		desc = "Kräuter-, Erz-, Schatz- & Angel-Knotenpunkte",
		addonNames = { "GatherMate2", "GatherMate2_Data" },
		globals = { "GatherMate2", "GatherMate2HerbDB", "GatherMate2MineDB" },
	},
	{
		key = "GathererDB",
		name = "GathererDB / Gatherer",
		desc = "Klassische Sammel-Knotendatenbank",
		addonNames = { "GathererDB", "GathererDB_Wowhead", "Gatherer" },
		globals = { "GathererDB", "Gatherer" },
	},
	{
		key = "Auctionator",
		name = "Auctionator",
		desc = "Optionaler sekundärer AH-Preis-Feed",
		addonNames = { "Auctionator" },
		globals = { "Auctionator" },
	},
	{
		key = "TradeSkillMaster",
		name = "TradeSkillMaster (TSM)",
		desc = "Optionale Marktpreis-Bewertung",
		addonNames = { "TradeSkillMaster" },
		globals = { "TSM_API", "TradeSkillMaster" },
	},
	{
		key = "ShortestPathForever",
		name = "ShortestPathForever / TomTom",
		desc = "Optionale Wegpunkt- & Pfad-Integration",
		addonNames = { "ShortestPathForever", "TomTom" },
		globals = { "ShortestPathForever", "TomTom" },
	},
}

local function CheckAddOnLoadedSafe(addonName)
	if C_AddOns and C_AddOns.IsAddOnLoaded then
		local ok, loaded = pcall(C_AddOns.IsAddOnLoaded, addonName)
		if ok and loaded then return true end
	end
	if IsAddOnLoaded then
		local ok, loaded = pcall(IsAddOnLoaded, addonName)
		if ok and loaded then return true end
	end
	return false
end

local function CheckAddOnInstalledSafe(addonName)
	if C_AddOns and C_AddOns.GetAddOnInfo then
		local ok, name = pcall(C_AddOns.GetAddOnInfo, addonName)
		if ok and name then return true end
	end
	if GetAddOnInfo then
		local ok, name = pcall(GetAddOnInfo, addonName)
		if ok and name then return true end
	end
	return false
end

function PluribusSettingsPanel:GetOptionalDatabaseStatus()
	local results = {}
	local onlineCount = 0

	for _, entry in ipairs(self.OPTIONAL_DATABASE_ADDONS) do
		local isOnline = false
		local isInstalled = false
		local matchedName = nil

		for _, gName in ipairs(entry.globals or {}) do
			if _G[gName] ~= nil then
				isOnline = true
				isInstalled = true
				matchedName = gName
				break
			end
		end

		for _, aName in ipairs(entry.addonNames or {}) do
			if CheckAddOnLoadedSafe(aName) then
				isOnline = true
				isInstalled = true
				matchedName = matchedName or aName
			elseif CheckAddOnInstalledSafe(aName) then
				isInstalled = true
				matchedName = matchedName or aName
			end
		end

		if isOnline then
			onlineCount = onlineCount + 1
		end

		results[#results + 1] = {
			key = entry.key,
			name = entry.name,
			desc = entry.desc,
			online = isOnline,
			installed = isInstalled,
			matchedName = matchedName,
			statusText = isOnline and "Online" or (isInstalled and "Offline (Deaktiviert)" or "Offline"),
		}
	end

	return results, onlineCount, #results
end

local function GetCfg()
	if _G.PluribusHive and _G.PluribusHive.GetConfig then
		return _G.PluribusHive:GetConfig()
	end
	return {}
end

local function SetCfg(key, val)
	if _G.PluribusHive and _G.PluribusHive.SetConfig then
		_G.PluribusHive:SetConfig(key, val)
	end
	if key == "showMinimapOrb" and _G.PluribusMinimapButton then
		_G.PluribusMinimapButton:SetShown(val == true)
	elseif (key == "showMinimapLootTracker" or key == "showMinimapCombatMeter" or key == "showMinimapRaidTools" or key == "showMinimapWayfinder")
		and _G.PluribusUIFramework and _G.PluribusUIFramework.RefreshMinimapQuickButtons then
		_G.PluribusUIFramework:RefreshMinimapQuickButtons()
	elseif key == "uiScale" and _G.PluribusUIFramework and _G.PluribusUIFramework.SetUIScale then
		_G.PluribusUIFramework:SetUIScale(val)
	elseif key == "showCooldownOverlay" and _G.PluribusHiveUI and _G.PluribusHiveUI.RefreshCooldownOverlay then
		_G.PluribusHiveUI:RefreshCooldownOverlay()
	elseif key == "showRaidMarkerBar" and _G.PluribusHiveRaidTools and _G.PluribusHiveRaidTools.UpdateMarkerBarVisibility then
		_G.PluribusHiveRaidTools:UpdateMarkerBarVisibility()
	elseif key == "replaceNativeBags" and _G.PluribusHiveInventory and _G.PluribusHiveInventory.SyncNativeBagHooks then
		_G.PluribusHiveInventory:SyncNativeBagHooks()
	elseif key == "language" and _G.PluribusL and _G.PluribusL.SetLanguage then
		_G.PluribusL:SetLanguage(val)
	end
	if _G.PluribusMessaging and _G.PluribusMessaging.Publish then
		pcall(function() _G.PluribusMessaging:Publish("PLURIBUS_SETTING_CHANGED", "Pluribus", key, val) end)
	end
end

function PluribusSettingsPanel:GetSetting(_, key)
	return GetCfg()[key]
end

function PluribusSettingsPanel:SetSetting(_, key, value)
	SetCfg(key, value)
	return true
end

function PluribusSettingsPanel:ResetToDefaults()
	if _G.PluribusHive and _G.PluribusHive.DEFAULT_CONFIG then
		for k, v in pairs(_G.PluribusHive.DEFAULT_CONFIG) do
			if type(v) == "table" then
				local copy = {}
				for tk, tv in pairs(v) do copy[tk] = tv end
				SetCfg(k, copy)
			else
				SetCfg(k, v)
			end
		end
	end
	if _G.PluribusUIFramework then
		_G.PluribusUIFramework:LoadTheme("obsidian")
		_G.PluribusUIFramework:SetUIScale(1.0)
		_G.PluribusUIFramework:ShowNotification("|cff4ade80Pluribus settings reset to defaults.|r", 2.5)
	end
end

-- Full-width single-category shell for Blizzard's native Settings category tree (NO redundant nested sidebar!)
function PluribusSettingsPanel:BuildNativeCategoryShell(parent, categoryName, width, height)
	local UI = _G.PluribusUIFramework
	local w = math.max(560, math.floor(width or 620))
	local h = math.max(440, math.floor(height or 500))

	local hdr = UI:CreateLabel(parent, "|cff38bdf8Pluribus Suite — " .. tostring(categoryName) .. "|r", 1, 1, 1, "GameFontNormalLarge")
	hdr:SetPoint("TOPLEFT", parent, "TOPLEFT", 14, -12)

	local subText = (categoryName == "General & UI")
		and "Haupt-Einstellungen · Weitere Bereiche direkt links im nativen AddOns-Baum unter Pluribus Suite."
		or "Einstellungen für " .. tostring(categoryName) .. " (Teil von Pluribus Suite)."
	local sub = UI:CreateLabel(parent, subText, 0.68, 0.78, 0.88, "GameFontHighlightSmall")
	sub:SetPoint("TOPLEFT", hdr, "BOTTOMLEFT", 0, -2)

	local resetBtn = UI:CreateButton(parent, "Reset Defaults", 112, 22, function()
		PluribusSettingsPanel:ResetToDefaults()
		PluribusSettingsPanel:ShowCategory(parent, categoryName)
	end)
	resetBtn:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -14, -12)

	local feedbackBtn = UI:CreateButton(parent, "Bug / Idee", 82, 22, function()
		if UI and UI.OpenIssueReporter then
			UI:OpenIssueReporter("Settings: " .. tostring(categoryName), "issues")
		end
	end)
	feedbackBtn:SetPoint("RIGHT", resetBtn, "LEFT", -6, 0)
	parent.feedbackBtn = feedbackBtn

	local bodyW = w - 28
	local bodyH = h - 58
	local contentCard = UI:CreateCard(parent, bodyW, bodyH)
	contentCard:SetPoint("TOPLEFT", parent, "TOPLEFT", 14, -46)

	local safeKey = tostring(categoryName):gsub("[^%w]", "")
	local scroll = UI:CreateScrollFrame(contentCard, "PluribusNativeSettingsScroll_" .. safeKey, bodyW - 16, bodyH - 16)
	scroll:SetPoint("TOPLEFT", contentCard, "TOPLEFT", 8, -8)

	parent.contentFrame = scroll.content
	parent.contentWidth = bodyW - 44
	parent.categoryButtons = nil
	parent._isNativeCategory = true
	parent._fixedCategory = categoryName

	self:ShowCategory(parent, categoryName)
end

-- Standalone fallback window shell (used only when opened out-of-tree, e.g. in combat via /pluribus settings)
function PluribusSettingsPanel:BuildSettingsShell(parent, width, height, isEmbedded)
	local UI = _G.PluribusUIFramework
	local w = width or 820
	local h = height or 560
	local topOff = isEmbedded and -42 or -48
	local bodyH = h - (isEmbedded and 54 or 64)

	if isEmbedded then
		local hdr = UI:CreateLabel(parent, "|cff38bdf8Pluribus Suite — Settings|r", 1, 1, 1, "GameFontNormalLarge")
		hdr:SetPoint("TOPLEFT", parent, "TOPLEFT", 12, -12)
		local sub = UI:CreateLabel(parent, "All Pluribus HiveMind, UI, Tooltip, Alert & Module preferences in one place.", 0.68, 0.78, 0.88, "GameFontHighlightSmall")
		sub:SetPoint("TOPLEFT", hdr, "BOTTOMLEFT", 0, -2)
	end

	-- 15 categories * 27px pitch = 405px inside 496px bodyH -> 50px clear margin above Reset Defaults!
	local catW = 186
	local catCard = UI:CreateCard(parent, catW, bodyH)
	catCard:SetPoint("TOPLEFT", parent, "TOPLEFT", 12, topOff)
	parent.categoryButtons = {}

	for idx, catName in ipairs(self.categoryOrder) do
		local btn = UI:CreateButton(catCard, catName, catW - 14, 24, function()
			PluribusSettingsPanel:ShowCategory(parent, catName)
		end)
		btn:SetPoint("TOPLEFT", catCard, "TOPLEFT", 7, -8 - (idx - 1) * 27)
		parent.categoryButtons[catName] = btn
	end

	local resetBtn = UI:CreateButton(catCard, "Reset Defaults", catW - 14, 24, function()
		PluribusSettingsPanel:ResetToDefaults()
		PluribusSettingsPanel:ShowCategory(parent, PluribusSettingsPanel.currentCategory or "General & UI")
	end)
	resetBtn:SetPoint("BOTTOMLEFT", catCard, "BOTTOMLEFT", 7, 10)

	local feedbackSideBtn = UI:CreateButton(catCard, "Bug / Feature (GitHub)", catW - 14, 24, function()
		if UI and UI.OpenIssueReporter then
			UI:OpenIssueReporter("Settings: " .. tostring(PluribusSettingsPanel.currentCategory or "General & UI"), "issues")
		end
	end)
	feedbackSideBtn:SetPoint("BOTTOMLEFT", resetBtn, "TOPLEFT", 0, 6)
	parent.feedbackBtn = feedbackSideBtn

	local contentW = w - catW - 34
	local contentCard = UI:CreateCard(parent, contentW, bodyH)
	contentCard:SetPoint("TOPLEFT", catCard, "TOPRIGHT", 10, 0)

	local scrollName = isEmbedded and "PluribusBlizzSettingsScroll" or "PluribusStandaloneSettingsScroll"
	local scroll = UI:CreateScrollFrame(contentCard, scrollName, contentW - 16, bodyH - 16)
	scroll:SetPoint("TOPLEFT", contentCard, "TOPLEFT", 8, -8)
	parent.contentFrame = scroll.content
	parent.contentWidth = contentW - 42

	self:ShowCategory(parent, self.currentCategory or "General & UI")
end

local function AddCheckboxRow(container, rowW, y, label, desc, checked, onChange)
	local UI = _G.PluribusUIFramework
	local row = UI:CreateCard(container, rowW, 48)
	row:SetPoint("TOPLEFT", container, "TOPLEFT", 2, y)

	local cb = UI:CreateCheckbox(row, label, checked, onChange)
	cb:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -4)
	if cb.label then
		cb.label:SetFontObject("GameFontNormal")
	end

	if desc then
		local dLbl = UI:CreateLabel(row, "|cff94a3b8" .. desc .. "|r", nil, nil, nil, "GameFontHighlightSmall")
		dLbl:SetPoint("TOPLEFT", row, "TOPLEFT", 36, -27)
		dLbl:SetWidth(rowW - 48)
	end
	return y - 54
end

local function AddChoiceRow(container, rowW, y, label, desc, options, activeVal, onSelect)
	local UI = _G.PluribusUIFramework
	local row = UI:CreateCard(container, rowW, 56)
	row:SetPoint("TOPLEFT", container, "TOPLEFT", 2, y)

	-- Pre-calculate option button footprint so label never overlaps buttons
	local btnWidths = {}
	local totalBtnsW = 10
	for i = 1, #options do
		local opt = options[i]
		local optLabel = type(opt) == "table" and opt.label or tostring(opt)
		local bw = math.max(46, math.min(84, (#optLabel * 6) + 16))
		btnWidths[i] = bw
		totalBtnsW = totalBtnsW + bw + (i > 1 and 5 or 0)
	end

	local lbl = UI:CreateLabel(row, label, 0.94, 0.96, 1.0, "GameFontNormal")
	lbl:SetPoint("TOPLEFT", row, "TOPLEFT", 10, -8)
	lbl:SetWidth(math.max(120, rowW - totalBtnsW - 22))
	lbl:SetJustifyH("LEFT")
	if lbl.SetWordWrap then lbl:SetWordWrap(false) end

	if desc then
		local dLbl = UI:CreateLabel(row, "|cff94a3b8" .. desc .. "|r", nil, nil, nil, "GameFontHighlightSmall")
		dLbl:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 10, 7)
		dLbl:SetWidth(rowW - 20)
		dLbl:SetJustifyH("LEFT")
		if dLbl.SetWordWrap then dLbl:SetWordWrap(false) end
	end

	local xOff = -10
	for i = #options, 1, -1 do
		local opt = options[i]
		local optLabel = type(opt) == "table" and opt.label or tostring(opt)
		local optVal = type(opt) == "table" and opt.value or opt
		local btnW = btnWidths[i]
		local btn = UI:CreateButton(row, optLabel, btnW, 22, function()
			onSelect(optVal)
		end, activeVal == optVal)
		btn:SetPoint("TOPRIGHT", row, "TOPRIGHT", xOff, -6)
		xOff = xOff - (btnW + 5)
	end
	return y - 62
end

local function AddMentionAliasesCard(container, rowW, y, shell, category)
	local UI = _G.PluribusUIFramework
	local M = _G.PluribusHiveMentions
	local aliases = (M and M.GetAliases) and M:GetAliases() or {}

	-- Compute wrapping tag layout height so saved aliases never clip or overflow
	local tagGapX, tagGapY, tagH = 6, 6, 22
	local maxLineW = math.max(200, rowW - 24)
	local tagRows = 1
	local curX = 0
	local tagWidths = {}
	for i = 1, #aliases do
		local label = "@" .. tostring(aliases[i]) .. "  x"
		local tw = math.max(58, math.min(maxLineW, (#label * 6.5) + 18))
		tagWidths[i] = tw
		if curX > 0 and (curX + tw) > maxLineW then
			tagRows = tagRows + 1
			curX = tw + tagGapX
		else
			curX = curX + tw + tagGapX
		end
	end

	local tagsAreaH = (#aliases == 0) and 22 or (tagRows * (tagH + tagGapY))
	local cardH = 86 + tagsAreaH + 10
	local card = UI:CreateCard(container, rowW, cardH)
	card:SetPoint("TOPLEFT", container, "TOPLEFT", 2, y)

	local title = UI:CreateLabel(card, "Custom @Mention Aliases (Discord, Nicknames, Alts)", 0.94, 0.96, 1.0, "GameFontNormal")
	title:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -8)

	local desc = UI:CreateLabel(
		card,
		"|cff94a3b8Ping & highlight you in /g for @alias · Account-wide (/pluribus alias add <name>).|r",
		nil, nil, nil, "GameFontHighlightSmall"
	)
	desc:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -25)
	desc:SetWidth(rowW - 20)
	if desc.SetJustifyH then desc:SetJustifyH("LEFT") end

	local btnW = 72
	local inputW = math.max(160, rowW - btnW - 28)
	local input = UI:CreateInputBox(card, inputW, 24, "e.g. DiscordName, Nickname")
	input:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -48)

	local function SubmitAliases()
		if not (M and M.AddAliasesFromText) then return end
		local txt = input.GetText and input:GetText() or ""
		local added = M:AddAliasesFromText(txt)
		if #added > 0 then
			input:SetText("")
			if UI.ShowNotification then
				UI:ShowNotification("|cff4ade80Added @mention alias:|r @" .. table.concat(added, ", @"), 2.5)
			end
			PluribusSettingsPanel:ShowCategory(shell, category)
		elseif txt:match("%S") and UI.ShowNotification then
			UI:ShowNotification("|cfffbbf24Enter a valid new alias (min 2 letters/numbers).|r", 2.5)
		end
	end

	input:SetScript("OnEnterPressed", function(selfBox)
		SubmitAliases()
		selfBox:ClearFocus()
	end)

	local addBtn = UI:CreateButton(card, "Add", btnW, 24, SubmitAliases, true)
	addBtn:SetPoint("LEFT", input, "RIGHT", 6, 0)

	local tagTopY = -80
	if #aliases == 0 then
		local emptyLbl = UI:CreateLabel(
			card,
			"|cff64748bNo custom aliases saved yet — add your Discord username or nickname above.|r",
			nil, nil, nil, "GameFontHighlightSmall"
		)
		emptyLbl:SetPoint("TOPLEFT", card, "TOPLEFT", 10, tagTopY)
	else
		local xPos, yPos = 10, tagTopY
		for i = 1, #aliases do
			local aliasVal = aliases[i]
			local tw = tagWidths[i]
			if xPos > 10 and (xPos - 10 + tw) > maxLineW then
				xPos = 10
				yPos = yPos - (tagH + tagGapY)
			end
			local chip = UI:CreateButton(card, "@" .. tostring(aliasVal) .. "  |cfff87171x|r", tw, tagH, function()
				if M and M.RemoveAlias then
					M:RemoveAlias(aliasVal)
					PluribusSettingsPanel:ShowCategory(shell, category)
				end
			end)
			chip:SetPoint("TOPLEFT", card, "TOPLEFT", xPos, yPos)
			xPos = xPos + tw + tagGapX
		end
	end

	return y - (cardH + 6)
end

-- Renders the Optional Database Addons Online/Offline status panel
local function AddOptionalDatabasesCard(container, rowW, y, shell, category)
	local UI = _G.PluribusUIFramework
	local statuses, onlineCount, totalCount = PluribusSettingsPanel:GetOptionalDatabaseStatus()
	local netStats = (_G.PluribusHiveNetworkDB and _G.PluribusHiveNetworkDB.GetStats)
		and _G.PluribusHiveNetworkDB:GetStats() or { items = 0, quests = 0, npcs = 0 }

	local rowH = 26
	local cardH = 56 + (#statuses * rowH) + 28
	local card = UI:CreateCard(container, rowW, cardH)
	card:SetPoint("TOPLEFT", container, "TOPLEFT", 2, y)

	local title = UI:CreateLabel(
		card,
		string.format("|cff38bdf8Optionale Datenbank-Addons|r  |cff94a3b8(%d/%d online)|r", onlineCount, totalCount),
		1, 1, 1, "GameFontNormal"
	)
	title:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -8)

	local sub = UI:CreateLabel(
		card,
		string.format("|cff94a3b8Pluribus P2P-Cache aktiv (%d Items, %d Quests, %d NPCs) · Externe DB-Addons werden automatisch eingebunden.|r",
			netStats.items or 0, netStats.quests or 0, netStats.npcs or 0),
		nil, nil, nil, "GameFontHighlightSmall"
	)
	sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -2)
	sub:SetWidth(rowW - 110)

	local refreshBtn = UI:CreateButton(card, "Aktualisieren", 92, 20, function()
		PluribusSettingsPanel:ShowCategory(shell, category)
	end)
	refreshBtn:SetPoint("TOPRIGHT", card, "TOPRIGHT", -8, -8)

	local iy = -46
	for _, st in ipairs(statuses) do
		local line = CreateFrame("Frame", nil, card)
		line:SetSize(rowW - 16, rowH - 2)
		line:SetPoint("TOPLEFT", card, "TOPLEFT", 8, iy)

		local dot = line:CreateTexture(nil, "ARTWORK")
		dot:SetSize(8, 8)
		dot:SetPoint("LEFT", line, "LEFT", 4, 0)
		if st.online then
			dot:SetColorTexture(0.29, 0.87, 0.50, 1)
		elseif st.installed then
			dot:SetColorTexture(0.98, 0.75, 0.15, 1)
		else
			dot:SetColorTexture(0.45, 0.52, 0.62, 0.85)
		end

		local nameL = UI:CreateLabel(line, st.name, 0.94, 0.96, 1.0, "GameFontHighlightSmall")
		nameL:SetPoint("LEFT", dot, "RIGHT", 8, 0)
		nameL:SetWidth(164)
		nameL:SetJustifyH("LEFT")
		if nameL.SetWordWrap then nameL:SetWordWrap(false) end

		local statusCol = st.online and "|cff4ade80" or (st.installed and "|cfffbbf24" or "|cff94a3b8")
		local statusL = UI:CreateLabel(line, statusCol .. st.statusText .. "|r", nil, nil, nil, "GameFontHighlightSmall")
		statusL:SetPoint("RIGHT", line, "RIGHT", -4, 0)
		statusL:SetJustifyH("RIGHT")

		local descL = UI:CreateLabel(line, "|cff94a3b8— " .. st.desc .. "|r", nil, nil, nil, "GameFontHighlightSmall")
		descL:SetPoint("LEFT", nameL, "RIGHT", 6, 0)
		descL:SetPoint("RIGHT", statusL, "LEFT", -8, 0)
		descL:SetJustifyH("LEFT")
		if descL.SetWordWrap then descL:SetWordWrap(false) end

		iy = iy - rowH
	end

	return y - (cardH + 8)
end

function PluribusSettingsPanel:ShowCategory(shell, category)
	if not shell or not shell.contentFrame then return end
	local UI = _G.PluribusUIFramework
	self.currentCategory = category

	for name, btn in pairs(shell.categoryButtons or {}) do
		btn:SetActiveState(name == category)
	end

	local c = shell.contentFrame
	local rowW = shell.contentWidth or 420
	UI:ClearContainer(c)
	local cfg = GetCfg()

	local y = -6
	if not shell._isNativeCategory then
		local heading = UI:CreateLabel(c, "|cff38bdf8" .. category .. "|r", nil, nil, nil, "GameFontNormalLarge")
		heading:SetPoint("TOPLEFT", c, "TOPLEFT", 4, -4)
		y = -34
	end

	if category == "General & UI" then
		-- Show optional database addons online/offline status right on the main Settings page too
		y = AddOptionalDatabasesCard(c, rowW, y, shell, category)

		y = AddChoiceRow(c, rowW, y, "Language / Sprache", "Switch interface language (Auto detects WoW client locale)", {
			{ label = "Auto", value = "auto" },
			{ label = "Deutsch", value = "de" },
			{ label = "English", value = "en" },
		}, cfg.language or "auto", function(val)
			SetCfg("language", val)
			PluribusSettingsPanel:ShowCategory(shell, category)
		end)

		y = AddChoiceRow(c, rowW, y, "Suite Theme", "Switch color palette across Pluribus windows", {
			{ label = "Obsidian", value = "obsidian" },
			{ label = "Light Slate", value = "light" },
		}, UI.theme == "light" and "light" or "obsidian", function(val)
			UI:LoadTheme(val)
			PluribusSettingsPanel:ShowCategory(shell, category)
		end)

		-- UI Scale stepper row
		local scaleRow = UI:CreateCard(c, rowW, 54)
		scaleRow:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
		local sLbl = UI:CreateLabel(scaleRow, "UI Scale", 0.94, 0.96, 1.0, "GameFontNormal")
		sLbl:SetPoint("TOPLEFT", scaleRow, "TOPLEFT", 10, -7)
		local sDesc = UI:CreateLabel(scaleRow, "|cff94a3b8Applies immediately to all Pluribus suite windows|r", nil, nil, nil, "GameFontHighlightSmall")
		sDesc:SetPoint("TOPLEFT", sLbl, "BOTTOMLEFT", 0, -4)
		local curScale = tonumber(cfg.uiScale) or 1.0
		local valText = UI:CreateLabel(scaleRow, "|cfffbbf24" .. string.format("%.2fx", curScale) .. "|r")
		valText:SetPoint("RIGHT", scaleRow, "RIGHT", -76, 0)
		local minusBtn = UI:CreateButton(scaleRow, "-", 24, 22, function()
			local nv = math.max(0.70, math.floor(((tonumber(GetCfg().uiScale) or 1.0) - 0.05) * 100 + 0.5) / 100)
			SetCfg("uiScale", nv)
			valText:SetText("|cfffbbf24" .. string.format("%.2fx", nv) .. "|r")
		end)
		minusBtn:SetPoint("RIGHT", scaleRow, "RIGHT", -40, 0)
		local plusBtn = UI:CreateButton(scaleRow, "+", 24, 22, function()
			local nv = math.min(1.40, math.floor(((tonumber(GetCfg().uiScale) or 1.0) + 0.05) * 100 + 0.5) / 100)
			SetCfg("uiScale", nv)
			valText:SetText("|cfffbbf24" .. string.format("%.2fx", nv) .. "|r")
		end)
		plusBtn:SetPoint("RIGHT", scaleRow, "RIGHT", -10, 0)
		y = y - 60

		y = AddChoiceRow(c, rowW, y, "Default Bag Viewer Mode", "Show Alt & Guild bags as visual icon grids or a compact list", {
			{ label = "Icon Grid", value = "grid" },
			{ label = "List View", value = "list" },
		}, cfg.bagViewerMode or "grid", function(val)
			SetCfg("bagViewerMode", val)
			if _G.PluribusHiveUI then
				_G.PluribusHiveUI.invViewMode = val
				_G.PluribusHiveUI:RefreshInventoryViewer()
			end
			PluribusSettingsPanel:ShowCategory(shell, category)
		end)

		local csBtn = UI:CreateButton(c, "Shortcuts & Befehle Cheat Sheet öffnen", 248, 24, function()
			if UI and UI.OpenCheatSheet then UI:OpenCheatSheet() end
		end, true)
		csBtn:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)

		local wizBtn = UI:CreateButton(c, "Setup-Assistent & Tutorial", 184, 24, function()
			if _G.PluribusOnboardingWizard and _G.PluribusOnboardingWizard.Open then
				_G.PluribusOnboardingWizard:Open(1)
			end
		end)
		wizBtn:SetPoint("LEFT", csBtn, "RIGHT", 8, 0)
		y = y - 32

		y = AddCheckboxRow(c, rowW, y, "Attach Side Tabs to Game Windows", "Adventure-Guide-style side tabs on Professions, Bags, Bank, Guild, AH & Quests", cfg.attachSideTabs ~= false, function(v)
			SetCfg("attachSideTabs", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "Minimap Orb: Pluribus Hauptmenü (PLB)", "Haupt-Orb an der Minimap inkl. HiveMind-Statuspunkt", cfg.showMinimapOrb ~= false, function(v)
			SetCfg("showMinimapOrb", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "Minimap Button: Loot-Tracker & AtlasLoot", "Schnellzugriff auf den schwebenden Loot-Tracker (Links) und AtlasLoot (Rechts)", cfg.showMinimapLootTracker ~= false, function(v)
			SetCfg("showMinimapLootTracker", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "Minimap Button: Combat Meter (DPS/HPS)", "Schnellzugriff auf das DPS/HPS Meter (Links) und Reset (Rechts)", cfg.showMinimapCombatMeter ~= false, function(v)
			SetCfg("showMinimapCombatMeter", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "Minimap Button: Raid, DBM & Marker-Leiste", "Schnellzugriff auf DBM (Links), MRT Raid-Notiz (Rechts) und Marker-Leiste (Shift+Links)", cfg.showMinimapRaidTools ~= false, function(v)
			SetCfg("showMinimapRaidTools", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "Minimap Button: Kompass & Wayfinder", "Schnellzugriff auf Kompass-HUD (Links) und Forever Wayfinder (Rechts)", cfg.showMinimapWayfinder ~= false, function(v)
			SetCfg("showMinimapWayfinder", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "Class Colored Names", "Color guild and alt character names by WoW class", cfg.classColoredNames ~= false, function(v)
			SetCfg("classColoredNames", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "Unified Pluribus UI (Taschen, Bank & Gildenbank)", "Verwendet die einheitliche Pluribus-UI für Taschen, Bank und Gildenbank (jederzeit via 'Std' umschaltbar)", cfg.replaceNativeBags == true, function(v)
			SetCfg("replaceNativeBags", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "Auto-Sell Gray Trash at Vendors", "Automatically sell Poor (gray) junk items when opening any merchant (hold Shift to skip)", cfg.autoSellJunk ~= false, function(v)
			SetCfg("autoSellJunk", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "Auto-Repair Gear at Vendors", "Automatically repair damaged gear when talking to a repair merchant (hold Shift to skip)", cfg.autoRepair ~= false, function(v)
			SetCfg("autoRepair", v)
		end)

		-- 4-mode Auto-Repair Payment Source selector
		local repRow = UI:CreateCard(c, rowW, 70)
		repRow:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
		local repLbl = UI:CreateLabel(repRow, "Auto-Reparatur: Zahlungsquelle", 0.94, 0.96, 1.0, "GameFontNormal")
		repLbl:SetPoint("TOPLEFT", repRow, "TOPLEFT", 10, -7)
		local repDesc = UI:CreateLabel(repRow, "|cff94a3b8Standard: nur eigenes Gold. Optional mit Gildenbank-Priorität oder nur Gildenbank.|r", nil, nil, nil, "GameFontHighlightSmall")
		repDesc:SetPoint("TOPLEFT", repLbl, "BOTTOMLEFT", 0, -2)
		repDesc:SetWidth(rowW - 20)
		local activeRepMode = cfg.autoRepairMode or "PERSONAL_ONLY"
		local repModes = {
			{ label = "Nur Eigenes", value = "PERSONAL_ONLY", w = 88 },
			{ label = "Eigenes > Gilde", value = "PERSONAL_FIRST", w = 104 },
			{ label = "Gilde > Eigenes", value = "GUILD_FIRST", w = 104 },
			{ label = "Nur Gilde", value = "GUILD_ONLY", w = 78 },
		}
		local prevRepBtn = nil
		for _, rm in ipairs(repModes) do
			local b = UI:CreateButton(repRow, rm.label, rm.w, 22, function()
				SetCfg("autoRepairMode", rm.value)
				PluribusSettingsPanel:ShowCategory(shell, category)
			end, activeRepMode == rm.value)
			if prevRepBtn then
				b:SetPoint("LEFT", prevRepBtn, "RIGHT", 6, 0)
			else
				b:SetPoint("BOTTOMLEFT", repRow, "BOTTOMLEFT", 10, 8)
			end
			prevRepBtn = b
		end
		y = y - 76

		y = AddCheckboxRow(c, rowW, y, "Fast Auto-Loot", "Instantly loot all items when opening corpses/chests with auto-loot enabled", cfg.fastAutoLoot ~= false, function(v)
			SetCfg("fastAutoLoot", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "Compact Mode", "Use denser row spacing in raid tables and lists", cfg.compactMode == true, function(v)
			SetCfg("compactMode", v)
		end)

	elseif category == "HealBot & Decursive" then
		local hd = _G.PluribusHealDecursive
		if hd and not hd.initialized and hd.Initialize then
			pcall(hd.Initialize, hd)
		end
		if not hd or not hd.config then
			local st = (UI and UI.GetAddonAvailability) and UI:GetAddonAvailability("PluribusHealer") or "disabled"
			local msg = (st == "missing")
				and "|cfff87171HealBot-Engine nicht installiert. Installiere PluribusHealer (über CurseForge / Pluribus Suite) und aktiviere es im AddOn-Menü.|r"
				or "|cfffbbf24HealBot-Engine nicht aktiv. Bitte PluribusHealer im WoW-AddOn-Menü (ESC -> AddOns) aktivieren und /reload ausführen.|r"
			local errL = UI:CreateLabel(c, msg, 1, 1, 1, "GameFontNormal")
			errL:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
			errL:SetWidth(rowW - 12)
			y = y - 36
		else
			local hcfg = hd.config
			-- Quick action buttons bar (total width: 224 + 6 + 124 + 6 + 118 = 478px)
			local openFullBtn = UI:CreateButton(c, "20 Klick-Zauber & Tanks (/healbot)", 224, 24, function()
				if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
					_G.PluribusMainFrame:OpenToTab("HealBot")
				end
			end, true)
			openFullBtn:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)

			local testBtn = UI:CreateButton(c, (hd.testBarCount and hd.testBarCount > 0) and "Test AUS" or "Test-Balken (20)", 124, 24, function()
				hd:SetTestBars((hd.testBarCount and hd.testBarCount > 0) and 0 or 20)
				PluribusSettingsPanel:ShowCategory(shell, category)
			end, (hd.testBarCount and hd.testBarCount > 0))
			testBtn:SetPoint("LEFT", openFullBtn, "RIGHT", 6, 0)

			local resetClsBtn = UI:CreateButton(c, "Klassen-Standard", 118, 24, function()
				hd:ResetClassDefaults()
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)
			resetClsBtn:SetPoint("LEFT", testBtn, "RIGHT", 6, 0)
			y = y - 34

			local curDispMode = (hd.GetDisplayMode and hd:GetDisplayMode()) or (hcfg.enabled == false and "off" or (hcfg.showSolo and "always" or "group"))
			y = AddChoiceRow(c, rowW, y, "HealBot Sichtbarkeit", "Wähle, ob HealBot immer sichtbar ist, nur in Gruppe/Raid erscheint oder komplett aus bleibt", {
				{ label = "Immer an",        value = "always" },
				{ label = "Nur Gruppe/Raid", value = "group" },
				{ label = "Immer aus",       value = "off" },
			}, curDispMode, function(val)
				hd:SetDisplayMode(val)
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			y = AddCheckboxRow(c, rowW, y, "SmartCast Auto-Wiederbelebung (außerhalb des Kampfes)", "Linksklick auf tote Verbündete wirkt automatisch deinen Klassen-Wiederbelebungszauber", hcfg.smartCastRes ~= false, function(v)
				hcfg.smartCastRes = v; hd:SaveConfig(); hd:RequestRebuild()
			end)

			y = AddChoiceRow(c, rowW, y, "HealBot Skin / Layout-Preset", "Wechselt sofort Kachelgröße, Spalten, Mana-Leiste & Farbmodus", {
				{ label = "Standard", value = "Standard" },
				{ label = "Raid40",   value = "Raid40" },
				{ label = "Party",    value = "Party" },
				{ label = "Square",   value = "Square" },
				{ label = "MUF",      value = "MUF" },
			}, hcfg.activeSkin or "Standard", function(val)
				hd:ApplySkin(val)
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			y = AddChoiceRow(c, rowW, y, "Balken-Farbmodus", "Wähle Klassenfarben, dynamischen HP-Verlauf (Grün->Rot) oder Obsidian-Dunkel", {
				{ label = "Klasse",     value = "class" },
				{ label = "HP-Verlauf", value = "health" },
				{ label = "Obsidian",   value = "dark" },
			}, hcfg.barColorMode or "class", function(val)
				hcfg.barColorMode = val; hd:SaveConfig(); hd:UpdateAllTilesVisuals()
			end)

			y = AddCheckboxRow(c, rowW, y, "Mana-/Ressourcen-Balken & Raid-/Rollen-Symbole", "Zeigt Mana/Wut/Energie, Raid-Marker, [T]/[H] Rollen & Bereitschafts-Check Symbole", hcfg.showPowerBar ~= false, function(v)
				hcfg.showPowerBar = v; hcfg.showRaidIcons = v; hcfg.showRoleIcons = v; hcfg.showReadyCheck = v
				hd:SaveConfig(); hd:RequestRebuild()
			end)

			y = AddCheckboxRow(c, rowW, y, "Main Tanks oben pinnen & Begleiter (Pets) anzeigen", "Fixiert Main/Private Tanks am Anfang des Grids und zeigt Pets an", hcfg.showPets == true, function(v)
				hcfg.showMainTanks = true; hcfg.showPets = v; hd:SaveConfig(); hd:RequestRebuild()
			end)

			y = AddCheckboxRow(c, rowW, y, "Aktuelles Ziel (Target) als eigene Kachel anzeigen", "Erlaubt 1-Klick-Heilung auf befreundete NPCs/Eskorten außerhalb deiner Gruppe", hcfg.showTarget == true, function(v)
				hcfg.showTarget = v; hd:SaveConfig(); hd:RequestRebuild()
			end)

			y = AddCheckboxRow(c, rowW, y, "Eingehende Heilungen, HoT-Timer & fehlende Raid-Buffs [B]", "Zeigt Incoming Heals, aktive HoTs/Schilde & fehlende Klassen-Buffs", hcfg.showIncomingHeals ~= false, function(v)
				hcfg.showIncomingHeals = v; hcfg.showHoTTimers = v; hcfg.showMissingBuffs = v
				hd:SaveConfig()
			end)

			y = AddCheckboxRow(c, rowW, y, "Nur selbst bannbare Debuffs + Boss-Prioritäts-Debuffs", "Filtert irrelevante Debuffs heraus, behält aber kritische Boss-Mechaniken & Warnton aktiv", hcfg.onlyDispellable ~= false, function(v)
				hcfg.onlyDispellable = v; hcfg.alertSound = true; hd:SaveConfig()
			end)

			y = AddCheckboxRow(c, rowW, y, "Außer Reichweite ausblenden & Aggro-Rahmen", "Dimmt Einheiten über 40m und markiert Bedrohung mit rotem Rahmen", hcfg.fadeOutOfRange ~= false, function(v)
				hcfg.fadeOutOfRange = v; hcfg.showAggro = v; hd:SaveConfig()
			end)

			y = AddCheckboxRow(c, rowW, y, "Healer LoS Helper: Sichtlinien-Warnung (Orange LoS!)", "Hebt Kacheln 3,5s lang orange hervor, wenn ein Heilzauber an der Sichtlinie scheitert", hcfg.showLoSAlerts ~= false, function(v)
				hcfg.showLoSAlerts = v; hd:SaveConfig()
			end)

			y = AddCheckboxRow(c, rowW, y, "Healer LoS Helper: Auto-Flüstern an Ziel (8s Cooldown)", "Flüstert dem Spieler automatisch einen kurzen Hinweis, wenn er außer Sichtlinie steht", hcfg.whisperOnLoS == true, function(v)
				hcfg.whisperOnLoS = v; hd:SaveConfig()
			end)

			y = AddCheckboxRow(c, rowW, y, "Grid-Position sperren", "Verhindert versehentliches Verschieben mit der Maus", hcfg.locked == true, function(v)
				hcfg.locked = v; hd:SaveConfig()
			end)
		end

	elseif category == "Wirtschaft, AH & Steuer" then
		local tax = _G.PluribusHiveTax
		if tax and not tax.initialized and tax.Initialize then
			pcall(tax.Initialize, tax)
		end
		local pol = tax and tax.GetPolicy and tax:GetPolicy() or nil

		local taxHdr = UI:CreateLabel(c, "|cfffbbf24Finanzamt & Gildensteuer-Ordnung (Zahlung direkt an der Gildenbank)|r", 1, 1, 1, "GameFontNormal")
		taxHdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
		y = y - 22

		if not tax or not pol then
			local errL = UI:CreateLabel(c, "|cfff87171Finanzamt-Modul nicht geladen. Bitte PluribusEconomy aktivieren.|r")
			errL:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
			y = y - 28
		else
			local openTaxBtn = UI:CreateButton(c, "Finanzamt öffnen", 156, 24, function()
				if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
					_G.PluribusMainFrame.taxSubTab = "bescheid"
					_G.PluribusMainFrame:OpenToTab("Guild Tax")
				end
			end, true)
			openTaxBtn:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)

			local syncPolBtn = UI:CreateButton(c, "Steuerordnung an Gilde syncen", 204, 24, function()
				tax:BroadcastPolicy()
				UI:ShowNotification("|cff4ade80Finanzamt-Steuerordnung an die Gilde synchronisiert!|r", 2.8)
			end)
			syncPolBtn:SetPoint("LEFT", openTaxBtn, "RIGHT", 6, 0)
			y = y - 32

			local function AddTaxSubHdr(title)
				y = y - 4
				local h = UI:CreateLabel(c, "|cff38bdf8" .. title .. "|r", 1, 1, 1, "GameFontNormalSmall")
				h:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
				y = y - 18
			end

			-- 1. Steuertarif & Steuersätze
			AddTaxSubHdr("1. Steuertarif & Steuersätze")
			y = AddCheckboxRow(c, rowW, y, "Finanzamt & Steuererhebung aktivieren", "Berechnet fällige Steuern — Begleichung erfolgt per 1-Klick an der Gildenbank", pol.enabled ~= false, function(v)
				tax:UpdatePolicy({ enabled = v }, true)
			end)

			y = AddChoiceRow(c, rowW, y, "Steuertarif-Modus", "Progressiv (4 Einkommensstufen) oder einheitliche Pauschale", {
				{ label = "Progressiv", value = "progressive" },
				{ label = "Pauschal", value = "flat" },
			}, pol.tariffMode == "flat" and "flat" or "progressive", function(val)
				tax:UpdatePolicy({ tariffMode = val }, true)
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			y = AddChoiceRow(c, rowW, y, "Basis-Einkommensteuer (ESt)", "Grundsatz (bei Progressiv: +0% / +5% / +10% / +15% je Stufe)", {
				{ label = "0%", value = 0 },
				{ label = "5%", value = 5 },
				{ label = "10%", value = 10 },
				{ label = "15%", value = 15 },
				{ label = "20%", value = 20 },
			}, tonumber(pol.ratePct) or 10, function(val)
				tax:UpdatePolicy({ enabled = val > 0 or pol.enabled, ratePct = val }, true)
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			y = AddChoiceRow(c, rowW, y, "Gewerbe- / Umsatzsteuer (AH)", "Separater Steuersatz auf Auktionshaus-Verkaufserlöse", {
				{ label = "0%", value = 0 },
				{ label = "5%", value = 5 },
				{ label = "10%", value = 10 },
				{ label = "15%", value = 15 },
				{ label = "19%", value = 19 },
			}, tonumber(pol.ahRatePct) or 10, function(val)
				tax:UpdatePolicy({ ahRatePct = val }, true)
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			y = AddChoiceRow(c, rowW, y, "Solidaritätszuschlag (Soli)", "Zusatzabgabe auf festgesetzte Einkommen- & Gewerbesteuer", {
				{ label = "Aus", value = 0 },
				{ label = "2.5%", value = 2.5 },
				{ label = "5.5%", value = 5.5 },
				{ label = "10%", value = 10 },
			}, tonumber(pol.soliPct) or 5.5, function(val)
				tax:UpdatePolicy({ soliPct = val }, true)
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			-- 2. Freibeträge & Werbungskosten
			AddTaxSubHdr("2. Steuerfreibeträge & Werbungskosten")
			y = AddChoiceRow(c, rowW, y, "Grundfreibetrag (steuerfrei)", "Einkommen bis zu diesem Betrag bleibt komplett steuerfrei", {
				{ label = "0g", value = 0 },
				{ label = "10g", value = 100000 },
				{ label = "25g", value = 250000 },
				{ label = "50g", value = 500000 },
				{ label = "100g", value = 1000000 },
			}, tonumber(pol.freibetragCopper) or 250000, function(val)
				tax:UpdatePolicy({ freibetragCopper = val }, true)
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			y = AddChoiceRow(c, rowW, y, "Stufen-Freibetrag (Twink-Schutz)", "Charaktere bis einschließlich dieser Stufe sind einkommensteuerfrei", {
				{ label = "Aus", value = 0 },
				{ label = "Lvl 10", value = 10 },
				{ label = "Lvl 20", value = 20 },
				{ label = "Lvl 40", value = 40 },
			}, tonumber(pol.minTaxLevel) or 20, function(val)
				tax:UpdatePolicy({ minTaxLevel = val }, true)
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			y = AddChoiceRow(c, rowW, y, "Kleinbetragsgrenze (Bagatelle)", "Offene Beträge darunter gelten nicht als überfällig", {
				{ label = "0g", value = 0 },
				{ label = "50s", value = 5000 },
				{ label = "1g", value = 10000 },
				{ label = "5g", value = 50000 },
			}, tonumber(pol.kleinbetragCopper) or 10000, function(val)
				tax:UpdatePolicy({ kleinbetragCopper = val }, true)
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			y = AddCheckboxRow(c, rowW, y, "Werbungskosten automatisch absetzen", "Setzt Reparaturen, Flugrouten & Händlerbedarf steuermindernd ab", pol.deductExpenses ~= false, function(v)
				tax:UpdatePolicy({ deductExpenses = v }, true)
			end)

			y = AddChoiceRow(c, rowW, y, "Werbungskosten-Abzugsquote", "Anteil der absetzbaren Betriebsausgaben am steuerpflichtigen Einkommen", {
				{ label = "50%", value = 50 },
				{ label = "75%", value = 75 },
				{ label = "100%", value = 100 },
			}, tonumber(pol.deductExpensePct) or 100, function(val)
				tax:UpdatePolicy({ deductExpensePct = val }, true)
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			-- 3. Sondersteuern (Haustiersteuer, Luxussteuer, Säumniszuschlag)
			AddTaxSubHdr("3. Sondersteuern (Haustiersteuer, Luxus & Säumnis)")
			y = AddCheckboxRow(c, rowW, y, "Haustiersteuer aktivieren", "Wöchentliche Abgabe für Jäger-/Hexer-Begleiter & Haustiere im Inventar", pol.petTaxEnabled == true, function(v)
				tax:UpdatePolicy({ petTaxEnabled = v }, true)
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			y = AddChoiceRow(c, rowW, y, "Haustiersteuer (pro Woche)", "Wöchentliche Pauschale bei erkanntem Begleiter / Haustier", {
				{ label = "50s", value = 5000 },
				{ label = "1g", value = 10000 },
				{ label = "2g", value = 20000 },
				{ label = "5g", value = 50000 },
			}, tonumber(pol.petTaxWeeklyCopper) or 10000, function(val)
				tax:UpdatePolicy({ petTaxWeeklyCopper = val }, true)
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			y = AddChoiceRow(c, rowW, y, "Reittier- & Luxussteuer (pro Woche)", "Optionale wöchentliche Luxusabgabe ab erlerntem Reiten (Lvl 40+)", {
				{ label = "Aus", value = 0 },
				{ label = "1g", value = 10000 },
				{ label = "2g", value = 20000 },
				{ label = "5g", value = 50000 },
			}, tonumber(pol.luxuryTaxWeeklyCopper) or 0, function(val)
				tax:UpdatePolicy({ luxuryTaxWeeklyCopper = val }, true)
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			y = AddChoiceRow(c, rowW, y, "Säumniszuschlag (Verzug > 7 Tage)", "Wöchentlicher Aufschlag auf unbezahlte Restschulden über der Schwelle", {
				{ label = "Aus", value = 0 },
				{ label = "5%", value = 5 },
				{ label = "10%", value = 10 },
			}, tonumber(pol.lateFeePct) or 5, function(val)
				tax:UpdatePolicy({ lateFeePct = val }, true)
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			y = AddChoiceRow(c, rowW, y, "Überfällig-Schwelle", "Ab dieser offenen Schuld wechselt der Stempel auf ÜBERFÄLLIG", {
				{ label = "5g", value = 50000 },
				{ label = "10g", value = 100000 },
				{ label = "25g", value = 250000 },
				{ label = "50g", value = 500000 },
			}, tonumber(pol.overdueThresholdCopper) or 100000, function(val)
				tax:UpdatePolicy({ overdueThresholdCopper = val }, true)
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			-- 4. Steuerquellen, Steuerfahndung & Bank-Leiste
			AddTaxSubHdr("4. Steuerquellen, Steuerfahndung & Gildenbank-Leiste")
			y = AddCheckboxRow(c, rowW, y, "Loot-Gold besteuern", "Erfasst gelootete Münzen automatisch für den Steuerbescheid", pol.taxLootGold ~= false, function(v)
				tax:UpdatePolicy({ taxLootGold = v }, true)
			end)

			y = AddCheckboxRow(c, rowW, y, "Quest-Belohnungen besteuern", "Erfasst Quest-Goldbelohnungen automatisch", pol.taxQuestGold ~= false, function(v)
				tax:UpdatePolicy({ taxQuestGold = v }, true)
			end)

			y = AddCheckboxRow(c, rowW, y, "Auktionshaus-Verkäufe besteuern (GewSt)", "Erfasst Gold-Einnahmen aus AH-Verkaufspost zum AH-Steuersatz", pol.taxAuctionSales ~= false, function(v)
				tax:UpdatePolicy({ taxAuctionSales = v }, true)
			end)

			y = AddCheckboxRow(c, rowW, y, "Händler-Verkäufe besteuern", "Erfasst Verkäufe an NPC-Händler", pol.taxVendorSales == true, function(v)
				tax:UpdatePolicy({ taxVendorSales = v }, true)
			end)

			y = AddCheckboxRow(c, rowW, y, "Steuerfahndung (Offline-Goldprüfung)", "Markiert unerklärte Goldsprünge (>= 5g) zwischen Logout & Login", pol.evasionCheck ~= false, function(v)
				tax:UpdatePolicy({ evasionCheck = v }, true)
			end)

			y = AddCheckboxRow(c, rowW, y, "Gildenbank-Steuerleiste anzeigen", "Zeigt den 1-Klick 'Steuern zahlen'-Balken direkt an der Gildenbank", pol.showGuildBankBar ~= false, function(v)
				tax:UpdatePolicy({ showGuildBankBar = v }, false)
			end)
		end

		y = y - 8
		local ahHdr = UI:CreateLabel(c, "|cff38bdf8Pluribus Market & Auktionshaus|r", 1, 1, 1, "GameFontNormal")
		ahHdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
		y = y - 22

		local auc = _G.PluribusMarket
		local adb = auc and auc.GetDB and auc:GetDB() or nil
		if not adb then
			local errL = UI:CreateLabel(c, "|cfff87171Pluribus Market-Modul ist noch nicht initialisiert.|r")
			errL:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
			y = y - 28
		else
			y = AddChoiceRow(c, rowW, y, "Standard-Auktionsdauer", "Voreingestellte Laufzeit beim Erstellen neuer Auktionen", {
				{ label = "12h", value = 1 },
				{ label = "24h", value = 2 },
				{ label = "48h", value = 3 },
			}, adb.sellPrefs.duration or 2, function(v)
				adb.sellPrefs.duration = v
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			y = AddChoiceRow(c, rowW, y, "Undercut-Modus", "Wie stark dein Verkaufspreis die günstigste Konkurrenz unterbietet", {
				{ label = "Smart", value = "smart" },
				{ label = "-1k", value = "1c" },
				{ label = "-1s", value = "1s" },
				{ label = "-1%", value = "1pct" },
				{ label = "Gleich", value = "match" },
			}, adb.sellPrefs.undercutMode or "smart", function(v)
				adb.sellPrefs.undercutMode = v
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			y = AddChoiceRow(c, rowW, y, "Startgebot-Verhältnis", "Startgebot als Prozentsatz des Sofortkaufpreises", {
				{ label = "90%", value = 0.90 },
				{ label = "95%", value = 0.95 },
				{ label = "100%", value = 1.00 },
			}, tonumber(adb.sellPrefs.bidRatio) or 0.95, function(v)
				adb.sellPrefs.bidRatio = v
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			y = AddChoiceRow(c, rowW, y, "Aufschlag ohne Konkurrenz", "Multiplikator auf den Händlerpreis, falls keine AH-Daten existieren", {
				{ label = "125%", value = 125 },
				{ label = "150%", value = 150 },
				{ label = "200%", value = 200 },
			}, tonumber(adb.sellPrefs.defaultMarkupPct) or 150, function(v)
				adb.sellPrefs.defaultMarkupPct = v
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			y = AddCheckboxRow(c, rowW, y, "Gebots-Schutz beim Abbrechen", "Verhindert das Abbrechen eigener Auktionen, auf die bereits geboten wurde", adb.sellPrefs.protectBids ~= false, function(v)
				adb.sellPrefs.protectBids = v
			end)

			y = AddChoiceRow(c, rowW, y, "Sofortkauf-Sicherheitsabfrage", "Erfordert einen Bestätigungsklick ab diesem Kaufpreis", {
				{ label = "Aus", value = 0 },
				{ label = "25g", value = 25 },
				{ label = "50g", value = 50 },
				{ label = "100g", value = 100 },
			}, tonumber(adb.shopPrefs.confirmBuyoutGold) or 50, function(v)
				adb.shopPrefs.confirmBuyoutGold = v
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			y = AddChoiceRow(c, rowW, y, "Preishistorie-Zeitraum", "Speicherdauer der täglichen Tiefstpreise für Verlauf & Trend %", {
				{ label = "7 Tage", value = 7 },
				{ label = "14 Tage", value = 14 },
				{ label = "21 Tage", value = 21 },
				{ label = "30 Tage", value = 30 },
			}, tonumber(adb.historyDays) or 21, function(v)
				adb.historyDays = v
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			y = AddCheckboxRow(c, rowW, y, "Entzaubern: -5% AH-Gebühr einrechnen", "Zieht die 5% Auktionshaus-Gebühr vom erwarteten Entzauber-Gewinn ab", adb.dePrefs.includeAhCut ~= false, function(v)
				adb.dePrefs.includeAhCut = v
			end)

			y = AddCheckboxRow(c, rowW, y, "Auto-Full-Scan beim Öffnen des AH (20m CD)", "Aktualisiert Marktpreise & Preishistorie automatisch beim AH-Besuch", cfg.autoScanAH ~= false, function(v)
				SetCfg("autoScanAH", v)
			end)

			y = AddCheckboxRow(c, rowW, y, "Tooltip: Preishistorie & Trend % anzeigen", "Zeigt den mehrtägigen Ø-Preis und die prozentuale Preisentwicklung", cfg.showTooltipPriceHistory ~= false, function(v)
				SetCfg("showTooltipPriceHistory", v)
			end)

			y = AddCheckboxRow(c, rowW, y, "Tooltip: Händler-Verkaufspreis (Stück & Stapel)", "Zeigt den Händlerwert direkt unter dem AH-Marktpreis", cfg.showTooltipVendor ~= false, function(v)
				SetCfg("showTooltipVendor", v)
			end)

			y = AddCheckboxRow(c, rowW, y, "Tooltip: Mittleren Entzauberungswert anzeigen", "Berechnet den erwarteten Forever-Entzauberungswert aus Staub, Essenz & Splitter", cfg.showTooltipDisenchant ~= false, function(v)
				SetCfg("showTooltipDisenchant", v)
			end)

			local clearHistBtn = UI:CreateButton(c, "Gespeicherte Preishistorie zurücksetzen", 250, 24, function()
				auc:ClearPriceHistory()
				UI:ShowNotification("|cff4ade80Pluribus Market-Preishistorie wurde geleert.|r", 2.5)
			end)
			clearHistBtn:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y - 4)
			y = y - 36
		end

	elseif category == "Loot, Codex & AtlasLoot" then
		local al = _G.PluribusHiveAtlasLoot
		local adb = al and al.GetDB and al:GetDB() or nil
		if not adb then
			local errL = UI:CreateLabel(c, "|cfff87171AtlasLoot-Modul ist noch nicht initialisiert.|r")
			errL:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
			y = y - 28
		else
			local openAlBtn = UI:CreateButton(c, "AtlasLoot öffnen", 142, 24, function()
				al:Open()
			end, true)
			openAlBtn:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)

			local openWlBtn = UI:CreateButton(c, "Wunschlisten", 116, 24, function()
				al:Open("wishlist")
			end)
			openWlBtn:SetPoint("LEFT", openAlBtn, "RIGHT", 6, 0)
			y = y - 32

			y = AddCheckboxRow(c, rowW, y, "Aktuelle Instanz automatisch auswählen", "Springt beim Öffnen in einem Dungeon/Raid direkt zur passenden Loottabelle", adb.prefs.autoSelectInstance ~= false, function(v)
				adb.prefs.autoSelectInstance = v
			end)

			y = AddChoiceRow(c, rowW, y, "Standard-Klassenfilter beim Öffnen", "Filtert Klassensets & Klassen-Quests direkt beim Start", {
				{ label = "Alle Klassen", value = "ALL" },
				{ label = "Meine Klasse", value = "PLAYER" },
			}, adb.prefs.defaultClassFilter or "ALL", function(v)
				adb.prefs.defaultClassFilter = v
				al.classFilter = v
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			y = AddCheckboxRow(c, rowW, y, "Drop-Raten (%) in Loottabellen anzeigen", "Zeigt prozentuale Drop-Chancen und Ruf-/Rang-Anforderungen pro Item", adb.prefs.showDropRates ~= false, function(v)
				adb.prefs.showDropRates = v
				al:RefreshUI()
			end)

			y = AddCheckboxRow(c, rowW, y, "GearAdvisor Upgrade-% direkt im AtlasLoot anzeigen", "Blendet live den prozentualen Upgrade-/Downgrade-Wert neben jedem Drop ein", adb.prefs.showGearUpgrade ~= false, function(v)
				adb.prefs.showGearUpgrade = v
				al:RefreshUI()
			end)

			y = AddCheckboxRow(c, rowW, y, "AH-Marktpreis direkt im AtlasLoot anzeigen", "Zeigt den Gilden-AH-Preis für handelbare BoEs, Rezepte & Crafts an", adb.prefs.showAhPrice ~= false, function(v)
				adb.prefs.showAhPrice = v
				al:RefreshUI()
			end)

			y = AddCheckboxRow(c, rowW, y, "Wunschlisten Drop- & Würfel-Alarm", "Benachrichtigt dich mit Ton & Toast, sobald ein Item deiner Wunschliste droppt", adb.prefs.wishlistLootAlert ~= false, function(v)
				adb.prefs.wishlistLootAlert = v
			end)

			y = AddCheckboxRow(c, rowW, y, "Tooltip: AtlasLoot Drop-Quelle anzeigen", "Zeigt Boss, Instanz & Drop-Rate direkt im Item-Tooltip", cfg.showTooltipAtlasLoot ~= false, function(v)
				SetCfg("showTooltipAtlasLoot", v)
			end)

			y = AddCheckboxRow(c, rowW, y, "Tooltip: Wunschlisten-Markierung anzeigen", "Zeigt an, auf welcher deiner AtlasLoot-Wunschlisten das Item steht", cfg.showTooltipWishlist ~= false, function(v)
				SetCfg("showTooltipWishlist", v)
			end)
		end

		local cx = _G.PluribusCodex
		if cx and not cx.initialized and cx.Initialize then
			pcall(cx.Initialize, cx)
		end
		if cx and cx.config then
			y = y - 8
			local cxHdr = UI:CreateLabel(c, "|cff38bdf8Codex, Attunements & Dungeon Journal|r", 1, 1, 1, "GameFontNormal")
			cxHdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
			y = y - 22

			local ccfg = cx.config
			y = AddCheckboxRow(c, rowW, y, "Einstimmungs-Fortschritt mit Gilde synchronisieren", "Teilt MC, BWL, Onyxia, Naxxramas & Schlüssel-Status live über das Hive-Netzwerk", ccfg.autoSyncGuild ~= false, function(v)
				ccfg.autoSyncGuild = v; cx:SaveConfig()
				if v then cx:BroadcastMyAttunements() end
			end)

			y = AddCheckboxRow(c, rowW, y, "Abschluss-Benachrichtigungen für Einstimmungen", "Meldet abgeschlossene Attunement-Schritte im Chat/Toast", ccfg.announceComplete ~= false, function(v)
				ccfg.announceComplete = v; cx:SaveConfig()
			end)

			y = AddChoiceRow(c, rowW, y, "Dungeon Journal Rollen-Filter", "Standard-Taktikfilter für Bosse (Tank / Heiler / DPS)", {
				{ label = "Alle", value = "ALL" },
				{ label = "Tank", value = "TANK" },
				{ label = "Heiler", value = "HEALER" },
				{ label = "DPS", value = "DPS" },
			}, ccfg.showRoleTips or "ALL", function(val)
				ccfg.showRoleTips = val; cx:SaveConfig()
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)
		end

	elseif category == "Connoisseur & Restocker" then
		local rs = _G.PluribusHiveRestocker
		local con = _G.PluribusHiveConnoisseur
		local rdb = rs and rs.GetDB and rs:GetDB() or nil
		local cdb = con and con.GetDB and con:GetDB() or nil
		if not rdb or not cdb then
			local errL = UI:CreateLabel(c, "|cfff87171Connoisseur/Restocker-Module sind noch nicht initialisiert.|r")
			errL:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
			y = y - 28
		else
			local openRsBtn = UI:CreateButton(c, "Restocker öffnen (/restocker)", 216, 26, function()
				rs:Open("restocker")
			end, true)
			openRsBtn:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)

			local openConBtn = UI:CreateButton(c, "Connoisseur & Makros (/connoisseur)", 236, 26, function()
				rs:Open("connoisseur")
			end)
			openConBtn:SetPoint("LEFT", openRsBtn, "RIGHT", 8, 0)
			y = y - 34

			y = AddCheckboxRow(c, rowW, y, "Restocker: Automatisch beim Händler nachkaufen", "Kauft fehlende Items deines aktiven Profils automatisch (Shift beim Öffnen = Pause)", rdb.prefs.autoBuyVendor ~= false, function(v)
				rdb.prefs.autoBuyVendor = v
			end)

			y = AddCheckboxRow(c, rowW, y, "Restocker: Automatisch aus der Bank auffüllen", "Zieht fehlende Vorräte exakt (inkl. Stapel-Teilung) aus deiner Bank", rdb.prefs.autoRestockBank ~= false, function(v)
				rdb.prefs.autoRestockBank = v
			end)

			y = AddCheckboxRow(c, rowW, y, "Restocker: Überbestand automatisch in die Bank einlagern", "Legt überschüssige Vorräte oberhalb der Zielmenge automatisch in die Bank", rdb.prefs.autoDepositOverstock == true, function(v)
				rdb.prefs.autoDepositOverstock = v
			end)

			y = AddCheckboxRow(c, rowW, y, "Händler-Kauf überspringen, wenn Item in der Bank liegt", "Nutzt den Pluribus Bank-Cache, um Doppelkäufe zu vermeiden", rdb.prefs.skipVendorIfInBank == true, function(v)
				rdb.prefs.skipVendorIfInBank = v
			end)

			y = AddChoiceRow(c, rowW, y, "Gold-Reserve beim Auto-Kauf", "Restocker lässt mindestens diesen Betrag unangetastet in deinen Taschen", {
				{ label = "0g", value = 0 },
				{ label = "5g", value = 5 },
				{ label = "20g", value = 20 },
				{ label = "50g", value = 50 },
			}, tonumber(rdb.prefs.minGoldReserve) or 0, function(v)
				rdb.prefs.minGoldReserve = v
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			y = AddCheckboxRow(c, rowW, y, "Connoisseur: Herbeigezaubertes zuerst verbrauchen", "Bevorzugt Magier-Wasser/Essen & Gesundheitssteine vor gekauften Vorräten", cdb.preferConjured ~= false, function(v)
				cdb.preferConjured = v
				con:RefreshAll()
			end)

			y = AddCheckboxRow(c, rowW, y, "Connoisseur: Buff-Food beim normalen Essen schützen", "Verhindert versehentliches Essen von teurem Raid-Buff-Food über PlbFood", cdb.avoidBuffFood ~= false, function(v)
				cdb.avoidBuffFood = v
				con:RefreshAll()
			end)

			y = AddCheckboxRow(c, rowW, y, "Connoisseur: Kleinste Stapel zuerst aufbrauchen", "Räumt angebrochene Stapel zuerst leer, um Taschenplätze freizumachen", cdb.preferSmallestStack == true, function(v)
				cdb.preferSmallestStack = v
				con:RefreshAll()
			end)

			y = AddCheckboxRow(c, rowW, y, "Connoisseur: Makros automatisch aktuell halten", "Aktualisiert PlbFood, PlbWater, PlbEatDrink, PlbHealth, PlbMana & PlbBandage automatisch", cdb.autoUpdateMacros ~= false, function(v)
				cdb.autoUpdateMacros = v
				con:RefreshAll()
			end)

			y = AddCheckboxRow(c, rowW, y, "Connoisseur: Schwebende Quick-Leiste anzeigen", "Taint-freie Schnellleiste für Essen, Trinken, Buff-Food, Heil-/Manatrank & Verband", cdb.showQuickBar == true, function(v)
				cdb.showQuickBar = v
				con:RefreshQuickBar()
			end)
		end

	elseif category == "Raid, DBM & Cooldowns" then
		local dbm = _G.PluribusHiveDBM
		local ddb = dbm and dbm.GetDB and dbm:GetDB() or nil
		local dbmHdr = UI:CreateLabel(c, "|cfffbbf24Deadly Boss Mods (DBM) & Mob-Warnungen|r", 1, 1, 1, "GameFontNormal")
		dbmHdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
		y = y - 22

		if not ddb then
			local errL = UI:CreateLabel(c, "|cfff87171DBM-Modul ist noch nicht initialisiert. Bitte PluribusRaid aktivieren.|r")
			errL:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
			y = y - 28
		else
			local sUrgBtn = UI:CreateButton(c, "Ton testen: DRINGEND", 150, 24, function()
				dbm:PlayAlertSound("urgent", 3, true)
				dbm:ShowSpecialWarning("TEST-ALARM: DRINGENDE FÄHIGKEIT!", "special", false, 3, "urgent")
			end, true)
			sUrgBtn:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)

			local sImpBtn = UI:CreateButton(c, "Ton testen: WICHTIG", 142, 24, function()
				dbm:PlayAlertSound("interrupt", 2, true)
				dbm:ShowSpecialWarning("TEST-WARNUNG: WICHTIGE FÄHIGKEIT!", "interrupt", false, 2, "interrupt")
			end)
			sImpBtn:SetPoint("LEFT", sUrgBtn, "RIGHT", 6, 0)

			local moveBtn = UI:CreateButton(c, dbm.anchorsUnlocked and "Anker sperren" or "Anker bewegen", 118, 24, function()
				dbm:SetAnchorsUnlocked(not dbm.anchorsUnlocked)
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)
			moveBtn:SetPoint("LEFT", sImpBtn, "RIGHT", 6, 0)
			y = y - 32

			y = AddCheckboxRow(c, rowW, y, "Pluribus DBM aktivieren", "Aktiviert alle Python-generierten Forever Raid-, Dungeon-, Mob- & PvP-Timer", ddb.prefs.enabled ~= false, function(v)
				ddb.prefs.enabled = v
			end)
			y = AddCheckboxRow(c, rowW, y, "Alle Mobs mit Fähigkeiten warnen", "Zeigt Unterbrechen-, AoE-, Flucht- & Wutanfall-Warnungen für Open-World-Mobs, Elites & Dungeon-Trash", ddb.prefs.trackNormalEnemies ~= false, function(v)
				ddb.prefs.trackNormalEnemies = v
			end)
			y = AddCheckboxRow(c, rowW, y, "Alle Zauber von Ziel/Fokus als Timer-Balken", "Zeigt Cast-Timer auch ohne Ton-Spam bei Info-Zaubern", ddb.prefs.trackAllEnemyCasts ~= false, function(v)
				ddb.prefs.trackAllEnemyCasts = v
			end)
			y = AddCheckboxRow(c, rowW, y, "Gegner-Buffs warnen (Wutanfall, Raserei, Reflexion)", "Meldet gefährliche Gegner-Buffs direkt beim Auftreten", ddb.prefs.trackEnemyBuffs ~= false, function(v)
				ddb.prefs.trackEnemyBuffs = v
			end)
			y = AddCheckboxRow(c, rowW, y, "Spezialwarnungen & Bildschirmrand-Blitz", "Zentrierte Warnungen für Unterbrechen, Ausweichen, Bomben & Phasenwechsel", ddb.prefs.specialWarnings ~= false, function(v)
				ddb.prefs.specialWarnings = v; ddb.prefs.screenFlash = v
			end)
			y = AddCheckboxRow(c, rowW, y, "Warntöne bei wichtigen & dringenden Fähigkeiten", "Spielt akustische Warnungen ab (ohne Spam bei normalen Zaubern)", ddb.prefs.soundAlerts ~= false, function(v)
				ddb.prefs.soundAlerts = v
			end)
			y = AddCheckboxRow(c, rowW, y, "Ton nur bei WICHTIGEN & DRINGENDEN Fähigkeiten", "Verhindert Ton-Spam bei gewöhnlichen Standard-Zaubern", ddb.prefs.soundOnlyImportant ~= false, function(v)
				ddb.prefs.soundOnlyImportant = v
			end)
			y = AddChoiceRow(c, rowW, y, "DBM Audio-Kanal", "Audio-Kanal für dringende Warntöne", {
				{ label = "Master", value = "Master" },
				{ label = "SFX",    value = "SFX" },
				{ label = "Dialog", value = "Dialog" },
			}, ddb.prefs.soundChannel or "Master", function(val)
				ddb.prefs.soundChannel = val
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)
			y = AddCheckboxRow(c, rowW, y, "HUGE Timer-Hervorhebung (<= 5s) & Countdown", "Vergrößert ablaufende Timer automatisch mit 5-4-3-2-1 Countdown-Tönen", ddb.prefs.emphasizeHuge ~= false, function(v)
				ddb.prefs.emphasizeHuge = v; ddb.prefs.audioCountdown = v
			end)
			y = AddCheckboxRow(c, rowW, y, "Automatisches Abstands-Radar", "Öffnet das Range-Radar automatisch bei Spread-Begegnungen", ddb.prefs.autoRangeCheck ~= false, function(v)
				ddb.prefs.autoRangeCheck = v
			end)
			y = AddCheckboxRow(c, rowW, y, "Boss-Lebensbalken & InfoFrame anzeigen", "Zeigt Boss-HP%, Kampfzeit, Überlebende & Heiler-Mana im Kampf", ddb.prefs.showBossHP ~= false, function(v)
				ddb.prefs.showBossHP = v; ddb.prefs.showInfoFrame = v
			end)
			y = AddCheckboxRow(c, rowW, y, "Automatische Flüster-Antwort im Bosskampf", "Antwortet automatisch mit Boss-Name & aktuellem HP-Stand bei Whispers im Kampf", ddb.prefs.autoWhisperReply ~= false, function(v)
				ddb.prefs.autoWhisperReply = v
			end)
			y = AddCheckboxRow(c, rowW, y, "Bomben-Callout (/say) & Totenkopf-Markierung", "Meldet Lebende Bombe, Brennendes Adrenalin & Injektion automatisch im /say", ddb.prefs.sayOnBomb ~= false, function(v)
				ddb.prefs.sayOnBomb = v; ddb.prefs.autoMarkBomb = v
			end)
			y = AddCheckboxRow(c, rowW, y, "DBM-PvP Schlachtfeld-Timer & Cinematics überspringen", "Schlachtfeld-Timer (AB/AV/WSG) aktivieren", ddb.prefs.pvpTimers ~= false, function(v)
				ddb.prefs.pvpTimers = v
			end)
			y = AddCheckboxRow(c, rowW, y, "Neue Mob-Fähigkeiten für DataDump mitschneiden", "Speichert unbekannte Mob-Zauber automatisch für das Python-Skript", ddb.prefs.recordToDataDump ~= false, function(v)
				ddb.prefs.recordToDataDump = v
			end)
			y = AddCheckboxRow(c, rowW, y, "Zwischensequenzen in Raids automatisch überspringen", "Überspringt bekannte Raid-Cinematics automatisch", ddb.prefs.skipRaidCinematics == true, function(v)
				ddb.prefs.skipRaidCinematics = v
			end)
		end

		-- Raid Tools, MRT Note & CLM (merged from sparse Raid Command & CLM category + Alerts)
		y = y - 8
		local rcHdr = UI:CreateLabel(c, "|cff38bdf8Raid-Notiz (MRT), Marker-Leiste & CLM / DKP|r", 1, 1, 1, "GameFontNormal")
		rcHdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
		y = y - 22

		y = AddCheckboxRow(c, rowW, y, "Schwebende Raid-Cooldown-Leiste anzeigen", "Kompaktes On-Screen Overlay für ausgewählte Raid- & Gilden-Cooldowns", cfg.showCooldownOverlay ~= false, function(v)
			SetCfg("showCooldownOverlay", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "Gruppen- & Raid-Marker-Leiste automatisch anzeigen", "Zeigt Zielsymbole, Welt-Pins, Pull-Timer & Ready-Check in Gruppe/Raid", cfg.showRaidMarkerBar ~= false, function(v)
			SetCfg("showRaidMarkerBar", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "Ready-Check Buff- & Haltbarkeits-Inspektor automatisch öffnen", "Zeigt aktive/fehlende Buffs, Fläschchen & Haltbarkeit bei Bereitschaftscheck", cfg.autoShowReadyCheck ~= false, function(v)
			SetCfg("autoShowReadyCheck", v)
		end)

		local rc = _G.PluribusRaidCommand
		if rc and not rc.initialized and rc.Initialize then
			pcall(rc.Initialize, rc)
		end
		if rc and rc.config then
			local rcfg = rc.config
			y = AddCheckboxRow(c, rowW, y, "Schwebende Raid-Notiz (MRT Overlay) anzeigen", "Zeigt die synchronisierte Raid-Notiz mit {skull}/{cross}-Symbolen auf dem Bildschirm", rcfg.showNoteOverlay == true, function(v)
				rcfg.showNoteOverlay = v; rc:SaveConfig(); rc:RefreshNoteOverlay()
			end)
			y = AddCheckboxRow(c, rowW, y, "Raid-Notiz Position sperren", "Verhindert versehentliches Verschieben der MRT Raid-Notiz im Kampf", rcfg.noteLocked == true, function(v)
				rcfg.noteLocked = v; rc:SaveConfig()
			end)
			y = AddChoiceRow(c, rowW, y, "CLM Standard Boss-Kill DKP Bonus", "Punkte bei 1-Klick Boss-Kill-Vergabe (inkl. Standby-Bank)", {
				{ label = "10 DKP", value = 10 },
				{ label = "15 DKP", value = 15 },
				{ label = "25 DKP", value = 25 },
				{ label = "50 DKP", value = 50 },
			}, tonumber(rcfg.clmBossBonus) or 15, function(val)
				rcfg.clmBossBonus = val; rc:SaveConfig()
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)
			y = AddChoiceRow(c, rowW, y, "CLM Pünktlichkeits-Bonus (On-Time)", "Punkte für rechtzeitige Raid-Anwesenheit", {
				{ label = "5 DKP", value = 5 },
				{ label = "10 DKP", value = 10 },
				{ label = "20 DKP", value = 20 },
			}, tonumber(rcfg.clmOnTimeBonus) or 10, function(val)
				rcfg.clmOnTimeBonus = val; rc:SaveConfig()
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)
		end

		-- Moved On-Screen Raid Cooldowns Selection Menu (removed from MainFrame!)
		local cdMod = _G.PluribusHiveCooldowns
		if cdMod and cdMod.CATALOG then
			y = y - 8
			local cdHdr = UI:CreateLabel(c, "|cff4ade80Raid-Cooldowns On-Screen Auswahl-Menü|r", 1, 1, 1, "GameFontNormal")
			cdHdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
			y = y - 24

			local curScope = (cdMod.GetScope and cdMod:GetScope()) or "ALL"
			y = AddChoiceRow(c, rowW, y, "Cooldown-Filter (Scope)", "Zeige Cooldowns nur aus deiner Gruppe, der Gilde oder alle", {
				{ label = "Gruppe", value = "GROUP" },
				{ label = "Gilde",  value = "GUILD" },
				{ label = "Alle",   value = "ALL" },
			}, curScope, function(val)
				cdMod:SetScope(val)
				PluribusSettingsPanel:ShowCategory(shell, category)
			end)

			local pCard = UI:CreateCard(c, rowW, 38)
			pCard:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
			local px = 8
			for _, pr in ipairs({
				{ id = "RAID",      label = "Raid-Standard", w = 102 },
				{ id = "TANK_HEAL", label = "Tank & Heiler", w = 100 },
				{ id = "ALL",       label = "Alle an",       w = 66 },
				{ id = "NONE",      label = "Alle aus",      w = 68 },
			}) do
				local pb = UI:CreateButton(pCard, pr.label, pr.w, 22, function()
					cdMod:ApplyPreset(pr.id)
					PluribusSettingsPanel:ShowCategory(shell, category)
				end)
				pb:SetPoint("LEFT", pCard, "LEFT", px, 0)
				px = px + pr.w + 6
			end
			local prevBtn = UI:CreateButton(pCard, "Vorschau", 72, 22, function()
				if cdMod.TriggerPreviewCooldowns then cdMod:TriggerPreviewCooldowns() end
			end, true)
			prevBtn:SetPoint("RIGHT", pCard, "RIGHT", -8, 0)
			y = y - 46

			local catOrder = {
				{ id = "BREZ",      title = "Battle Rez & Raid-Rettung" },
				{ id = "DEFENSIVE", title = "Tank & Defensive Cooldowns" },
				{ id = "UTILITY",   title = "Heiler & Raid-Utility" },
				{ id = "OFFENSIVE", title = "Offensive Raid-Cooldowns" },
				{ id = "INTERRUPT", title = "Unterbrechungen & CC" },
			}
			local halfColW = math.floor(rowW / 2)
			for _, cat in ipairs(catOrder) do
				local catItems = {}
				for _, item in ipairs(cdMod.CATALOG) do
					if item.category == cat.id then table.insert(catItems, item) end
				end
				if #catItems > 0 then
					local sh = UI:CreateLabel(c, "|cfffbbf24" .. cat.title .. "|r", nil, nil, nil, "GameFontHighlightSmall")
					sh:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
					y = y - 18

					local rows = math.ceil(#catItems / 2)
					for idx, item in ipairs(catItems) do
						local col = (idx - 1) % 2
						local rowIdx = math.floor((idx - 1) / 2)
						local _, _, _, hex = UI:GetClassColor(item.class)
						local disp = cdMod:GetDisplayName(item)
						local cdText = PluribusUtils:FormatTime(item.cd)
						local lblText = string.format("%s%s|r |cff94a3b8(%s)|r", hex, disp, cdText)
						local cb = UI:CreateCheckbox(c, lblText, cdMod:IsSpellSelected(item.key), function(checked)
							cdMod:SetSpellSelected(item.key, checked)
						end)
						cb:SetPoint("TOPLEFT", c, "TOPLEFT", col * halfColW + 4, y - rowIdx * 24)
					end
					y = y - rows * 24 - 8
				end
			end
		end

	elseif category == "Guild Roster Manager (GRM)" then
		local grm = _G.PluribusHiveGRM
		local rootGrm = grm and grm.GetRootDB and grm:GetRootDB() or nil
		if not rootGrm then
			local errL = UI:CreateLabel(c, "|cfff87171Guild Roster Manager (GRM) ist noch nicht initialisiert.|r")
			errL:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
			y = y - 28
		else
			local gp = rootGrm.prefs
			local openGrmBtn = UI:CreateButton(c, "GRM öffnen (/grm)", 152, 26, function()
				grm:Open("members")
			end, true)
			openGrmBtn:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)

			local altsBtn = UI:CreateButton(c, "Main & Twinks", 118, 26, function()
				grm:Open("alts")
			end)
			altsBtn:SetPoint("LEFT", openGrmBtn, "RIGHT", 6, 0)

			local logBtn = UI:CreateButton(c, "Verlauf (Log)", 108, 26, function()
				grm:Open("log")
			end)
			logBtn:SetPoint("LEFT", altsBtn, "RIGHT", 6, 0)

			local syncBtn = UI:CreateButton(c, "Gilden-Sync", 104, 26, function()
				local n = grm:SyncFullGuildData()
				UI:ShowNotification("|cff38bdf8GRM Sync gesendet (" .. n .. " Datensätze).|r", 2.2)
			end)
			syncBtn:SetPoint("LEFT", logBtn, "RIGHT", 6, 0)
			y = y - 34

			y = AddCheckboxRow(c, rowW, y, "Guild Roster Manager (GRM) aktivieren", "Protokolliert Beitritte, Wiederbeitritte, Austritte, Beförderungen, Notizen & Leveländerungen", gp.enabled ~= false, function(v)
				gp.enabled = v
			end)

			y = AddCheckboxRow(c, rowW, y, "[MainName] im Gilden- & Offizierschat anzeigen", "Zeigt bei Nachrichten von Twinks automatisch den verknüpften Main in Klassenfarbe an", gp.showMainInChat ~= false, function(v)
				gp.showMainInChat = v
			end)

			y = AddCheckboxRow(c, rowW, y, "GRM-Infos in Spieler-Tooltips anzeigen", "Zeigt Main/Twinks, Beitrittsdatum, GRM-Notiz & Ban-Listen-Warnungen im Tooltip", gp.showInTooltips ~= false, function(v)
				gp.showInTooltips = v
			end)

			y = AddCheckboxRow(c, rowW, y, "Änderungen & Ban-Warnungen im Chat melden", "Meldet neue Mitglieder, Wiederbeitritte, Ränge, Austritte & Ban-Treffer direkt im Chat", gp.announceChanges ~= false, function(v)
				gp.announceChanges = v
			end)

			y = AddCheckboxRow(c, rowW, y, "Geburtstage & Gilden-Jubiläen beim Login melden", "Erinnert dich automatisch an heutige Geburtstage und Mitgliedschafts-Jubiläen", gp.announceBirthdays ~= false, function(v)
				gp.announceBirthdays = v
			end)

			y = AddCheckboxRow(c, rowW, y, "Twinks automatisch aus Gildennotizen erkennen", "Erkennt Muster wie 'Alt of X', 'Twink von X', 'Main: X' oder '[X]' ohne manuelle Links zu überschreiben", gp.autoDetectAltsFromNotes ~= false, function(v)
				gp.autoDetectAltsFromNotes = v
			end)

			y = AddCheckboxRow(c, rowW, y, "Automatischer Offiziers-Sync über HiveMind", "Synchronisiert Main/Twink-Links, GRM-Notizen, Geburtstage, Safe-Zone & Ban-Liste in der Gilde", gp.autoSyncGuild ~= false, function(v)
				gp.autoSyncGuild = v
			end)

			y = AddCheckboxRow(c, rowW, y, "Inaktivitäts-Prüfer berücksichtigt Main-Aktivität", "Twinks werden nicht als inaktiv markiert, solange ihr verknüpfter Main aktiv war", gp.inactivityCountMain ~= false, function(v)
				gp.inactivityCountMain = v
			end)

			y = AddChoiceRow(c, rowW, y, "Standard-Inaktivitätsgrenze (Tage)", "Ab dieser Offline-Dauer erscheinen ungeschützte Mitglieder im Inaktivitäts-Prüfer", {
				{ label = "14 Tage",  value = 14 },
				{ label = "30 Tage",  value = 30 },
				{ label = "60 Tage",  value = 60 },
				{ label = "90 Tage",  value = 90 },
				{ label = "180 Tage", value = 180 },
			}, gp.inactivityDays or 30, function(val)
				gp.inactivityDays = val
			end)
		end

	elseif category == "Navigation & Forever" then
		y = AddCheckboxRow(c, rowW, y, "Pathfinder: High-Level Zonen & Mobs meiden", "Bevorzugt sichere Straßen, Pässe, Flugpunkte & Boote statt gefährlicher Abkürzungen", cfg.navAvoidHighLevel ~= false, function(v)
			SetCfg("navAvoidHighLevel", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "Pathfinder: Gilden-Magier Portale & Hexer-Summons", "Berücksichtigt Online-Magier & Hexer der Gilde außerhalb von Instanzen", cfg.navUseGuildTransit ~= false, function(v)
			SetCfg("navUseGuildTransit", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "Blizzard nativen Gruppen-Kartenpin überschreiben (Standard: AUS)", "Nur aktivieren, falls der Pathfinder zusätzlich deinen gruppen-sichtbaren Blizzard-Kartenpin verschieben soll", cfg.syncNativeBlizzardWaypoint == true, function(v)
			SetCfg("syncNativeBlizzardWaypoint", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "ShortestPathForever-Bridge aktivieren (falls installiert)", "Nutzt ShortestPathForever automatisch als hochauflösendes Terrain-Backend neben dem Pluribus NavMesh", cfg.navUseSPFBridge ~= false, function(v)
			SetCfg("navUseSPFBridge", v)
			PluribusSettingsPanel:ShowCategory(shell, category)
		end)
		y = AddCheckboxRow(c, rowW, y, "Gilden-NavMesh: 0,8% Raster inkl. Innenraum-/Höhlentrennung", "Lernt begehbare Bergpfade, Türen & Höhleneingänge getrennt (Innen/Außen) und teilt sie per HiveMind", cfg.navLearnMesh ~= false, function(v)
			SetCfg("navLearnMesh", v)
		end)

		local fe = _G.PluribusHiveForever
		if fe and not fe.initialized and fe.Initialize then
			pcall(fe.Initialize, fe)
		end
		if fe and fe.config then
			local fcfg = fe.config
			y = AddCheckboxRow(c, rowW, y, "ForeverCore Unified Tracker anzeigen", "Zeigt aktive Shortest-Path-Schritte, Schiffs-Countdown, GearQuest-Jagden & Kapitel", fcfg.showTracker ~= false, function(v)
				fcfg.showTracker = v; fe:SaveConfig(); fe:UpdateTracker()
			end)
			y = AddCheckboxRow(c, rowW, y, "Tracker-Position sperren", "Verhindert versehentliches Verschieben des ForeverCore Trackers", fcfg.trackerLocked == true, function(v)
				fcfg.trackerLocked = v; fe:SaveConfig()
			end)
			y = AddCheckboxRow(c, rowW, y, "Weltkarte Alt+Klick Routenplaner (Shortest Path)", "Alt+Klick navigiert per Pluribus Pathfinder, Alt+Shift+Klick speichert privaten Pin", fcfg.worldMapShiftClick ~= false, function(v)
				fcfg.worldMapShiftClick = v; fe:SaveConfig()
			end)
			y = AddCheckboxRow(c, rowW, y, "Schiff- & Zeppelin-Abfahrtsalarm (12s)", "Warnt mit Sound & Benachrichtigung kurz bevor ein synchronisiertes Boot/Zeppelin ablegt", fcfg.dockArrivalAlert ~= false, function(v)
				fcfg.dockArrivalAlert = v; fe:SaveConfig()
			end)
			y = AddCheckboxRow(c, rowW, y, "GearQuest Drop-Toast Benachrichtigungen", "Zeigt ein goldenes Jubel-Banner mit Sound sobald ein gejagtes Upgrade droppt", fcfg.gearQuestToasts ~= false, function(v)
				fcfg.gearQuestToasts = v; fe:SaveConfig()
			end)
			y = AddCheckboxRow(c, rowW, y, "GearQuest Jagd- & Quellen-Infos im Tooltip", "Markiert verfolgte Jagd-Items und BiS/Pre-BiS Drop-Quellen direkt im Item-Tooltip", fcfg.gearQuestTooltips ~= false, function(v)
				fcfg.gearQuestTooltips = v; fe:SaveConfig()
			end)
			y = AddCheckboxRow(c, rowW, y, "Gathering Guide: Ruhiger Kartenmodus (Calm Map)", "Blendet irrelevante Niedrig-Skill-Knoten aus, damit deine Farm-Karte übersichtlich bleibt", fcfg.calmMapMode == true, function(v)
				fe:ToggleCalmMapMode(v)
			end)
		end

		if _G.PluribusHiveTerrainMesh and _G.PluribusHiveTerrainMesh.GetBackendStatus then
			local st = _G.PluribusHiveTerrainMesh:GetBackendStatus()
			local spfTxt = st.spfLoaded
				and ("|cff4ade80Online (" .. tostring(st.spfMode) .. ")|r")
				or (st.spfInstalled and "|cfffbbf24Installiert (Deaktiviert)|r" or "|cff94a3b8Nicht installiert (Built-in aktiv)|r")
			local navTxt = (st.extractedNavZones and st.extractedNavZones > 0)
				and string.format("|cff4ade80Aktiv (%d Zonen, %d Polygone, %d Portale, %s)|r", st.extractedNavZones, st.extractedNavPolys or st.extractedNavNodes or 0, st.extractedNavPortals or 0, tostring(st.extractedNavSource or "map"))
				or "|cff94a3b8Nicht extrahiert (python tools/fetch_wowhead_db.py --wow-dir <Pfad>)|r"
			local infoCard = UI:CreateCard(c, rowW, 76)
			infoCard:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
			local l1 = UI:CreateLabel(infoCard, string.format("|cff38bdf8Pathfinder-Status:|r %d feste Knoten | %d Barrieren | Gilden-Mesh: %d Zellen (%d Innen, %d Kanten)",
				st.totalStaticNodes or 0, st.staticBarriers or 0, st.learnedCells or 0, st.indoorCells or 0, st.learnedEdges or 0),
				0.94, 0.96, 1.0, "GameFontHighlightSmall")
			l1:SetPoint("TOPLEFT", infoCard, "TOPLEFT", 10, -8)
			l1:SetWidth(rowW - 20)
			if l1.SetWordWrap then l1:SetWordWrap(false) end
			local l2 = UI:CreateLabel(infoCard, "WoW-Map-NavMesh: " .. navTxt,
				0.85, 0.90, 0.96, "GameFontHighlightSmall")
			l2:SetPoint("TOPLEFT", infoCard, "TOPLEFT", 10, -28)
			l2:SetWidth(rowW - 20)
			if l2.SetWordWrap then l2:SetWordWrap(false) end
			local l3 = UI:CreateLabel(infoCard, "ShortestPathForever-Bridge: " .. spfTxt .. "  |cff94a3b8(Raster: " .. tostring(st.cellSizePct or 0.8) .. "%)|r",
				0.85, 0.90, 0.96, "GameFontHighlightSmall")
			l3:SetPoint("TOPLEFT", infoCard, "TOPLEFT", 10, -48)
			l3:SetWidth(rowW - 20)
			if l3.SetWordWrap then l3:SetWordWrap(false) end
			y = y - 82
		end

	elseif category == "HiveMind Sharing" then
		local allOnBtn = UI:CreateButton(c, "Share All (Hive Default)", 160, 24, function()
			for _, k in ipairs({ "shareBags", "shareBank", "shareProfessions", "shareCooldowns", "shareDistress", "shareLFG", "shareAuctionPrices", "shareWorldEvents", "shareGameDB" }) do
				SetCfg(k, true)
			end
			PluribusSettingsPanel:ShowCategory(shell, category)
		end, true)
		allOnBtn:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)

		local allOffBtn = UI:CreateButton(c, "Pause All Sharing", 136, 24, function()
			for _, k in ipairs({ "shareBags", "shareBank", "shareProfessions", "shareCooldowns", "shareDistress", "shareLFG", "shareAuctionPrices", "shareWorldEvents", "shareGameDB" }) do
				SetCfg(k, false)
			end
			PluribusSettingsPanel:ShowCategory(shell, category)
		end)
		allOffBtn:SetPoint("LEFT", allOnBtn, "RIGHT", 8, 0)
		y = y - 34

		local shareOpts = {
			{ key = "shareBags", label = "Share My Bags", desc = "Allow guildmates to browse your bags with icons & tooltips" },
			{ key = "shareBank", label = "Share My Bank", desc = "Allow guildmates to inspect your cached bank contents" },
			{ key = "shareProfessions", label = "Share Professions & Needed Materials", desc = "Highlight your needed leveling mats on guildmates' tooltips" },
			{ key = "shareCooldowns", label = "Share Major Cooldowns", desc = "Broadcast Rebirth, Shield Wall, Innervate, Lust & major utility casts" },
			{ key = "shareDistress", label = "Send Open-World Danger / SOS Pings", desc = "Alert nearby guildmates in open world only (never in raids/instances)" },
			{ key = "shareLFG", label = "Share & Sync Smart Guild LFG Posts", desc = "Match guild group requests to players of the right class, role & level" },
			{ key = "shareAuctionPrices", label = "Share Scanned Auction House Prices", desc = "Keep guild item tooltips updated with recent AH buyout values" },
			{ key = "shareWorldEvents", label = "Share Rares, Gather Nodes & Same-Quests", desc = "Broadcast spotted rares, herb/ore nodes, and active quest overlap" },
			{ key = "shareGameDB", label = "Participate in P2P Wowhead DB Sync", desc = "Automatically share cached item/quest/NPC data across guild peers" },
		}
		for _, opt in ipairs(shareOpts) do
			y = AddCheckboxRow(c, rowW, y, opt.label, opt.desc, cfg[opt.key] ~= false, function(v)
				SetCfg(opt.key, v)
			end)
		end

	elseif category == "Alerts, SOS & LFG" then
		y = AddCheckboxRow(c, rowW, y, "Nearby Open-World Rescue Alerts", "Show non-intrusive toast only when a guildmate in danger is close enough to save", cfg.showDistressAlerts ~= false, function(v)
			SetCfg("showDistressAlerts", v)
		end)

		y = AddChoiceRow(c, rowW, y, "SOS Auto-Alert HP Threshold", "Automatically send an open-world SOS if your HP drops below:", {
			{ label = "25%", value = 25 },
			{ label = "35%", value = 35 },
			{ label = "50%", value = 50 },
		}, cfg.distressHpThreshold or 35, function(v)
			SetCfg("distressHpThreshold", v)
			PluribusSettingsPanel:ShowCategory(shell, category)
		end)

		y = AddChoiceRow(c, rowW, y, "Rescue Alert Max Distance", "Only alert you if the guildmate in trouble is within reach", {
			{ label = "Close", value = 0.12 },
			{ label = "Medium", value = 0.18 },
			{ label = "Wide", value = 0.30 },
		}, cfg.distressMaxDistance or 0.18, function(v)
			SetCfg("distressMaxDistance", v)
			PluribusSettingsPanel:ShowCategory(shell, category)
		end)

		y = AddCheckboxRow(c, rowW, y, "Smart Guild LFG Match Toasts", "Notify you only when a guild LFG matches your class, role & level", cfg.showLFGMatches ~= false, function(v)
			SetCfg("showLFGMatches", v)
		end)

		y = AddChoiceRow(c, rowW, y, "Preferred LFG Role", "Used when matching guild group requests to your character", {
			{ label = "AUTO", value = "AUTO" },
			{ label = "TANK", value = "TANK" },
			{ label = "HEALER", value = "HEALER" },
			{ label = "DPS", value = "DPS" },
		}, cfg.myRole or "AUTO", function(v)
			SetCfg("myRole", v)
			PluribusSettingsPanel:ShowCategory(shell, category)
		end)

		y = AddCheckboxRow(c, rowW, y, "Enable Guild Chat @Mention Pings", "Highlight & chime when someone @mentions you, your aliases, class, race, or profession in /g", cfg.mentionsEnabled ~= false, function(v)
			SetCfg("mentionsEnabled", v)
		end)

		y = AddCheckboxRow(c, rowW, y, "Play Smart @Mention Notification Sound", "Mutes during combat/dungeons/raids & replays after only if you haven't chatted in /g", cfg.mentionSoundEnabled ~= false, function(v)
			SetCfg("mentionSoundEnabled", v)
		end)

		y = AddMentionAliasesCard(c, rowW, y, shell, category)

		y = AddCheckboxRow(c, rowW, y, "Enable Guild Swarm Vote Alerts", "Notify when a guildmate launches a new Swarm Vote (/vote · configure rank weights in Guild Hub → Votes)", cfg.voteAlertsEnabled ~= false, function(v)
			SetCfg("voteAlertsEnabled", v)
		end)

		y = AddCheckboxRow(c, rowW, y, "Enable Suite Toast Notifications", "Show clean auto-fading notices for auctions, syncs, and reminders", cfg.enableNotifications ~= false, function(v)
			SetCfg("enableNotifications", v)
		end)

	elseif category == "Tooltips & idTip" then
		y = AddCheckboxRow(c, rowW, y, "Enable Enhanced Item Tooltips", "Master switch for all Pluribus tooltip information", cfg.showTooltips ~= false, function(v)
			SetCfg("showTooltips", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "Show Pluribus GearAdvisor & Cap Guardian", "Display real stat-parsed % Upgrade/Downgrade, Hit/Defense cap warnings, and Alt BoE upgrades", cfg.showGearJudgeTooltips ~= false, function(v)
			SetCfg("showGearJudgeTooltips", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "Show You / Alt / Guild Bag Counts", "Display how many of an item you, your alts, and guildmates hold", cfg.showTooltipCounts ~= false, function(v)
			SetCfg("showTooltipCounts", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "Show Guild Profession Needs (Surplus)", "Highlight in emerald green when YOU don't need an item a guildmate needs", cfg.showTooltipProfNeeds ~= false, function(v)
			SetCfg("showTooltipProfNeeds", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "Show Guild AH Market Prices, Vendor & Mean DE Value", "Display guild-synced AH buyout prices, vendor sell price & expected Disenchant value", cfg.showTooltipPrices ~= false, function(v)
			SetCfg("showTooltipPrices", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "Show Hive / Wowhead Game DB Source", "Display cached drop/craft source and trigger silent P2P lookup on miss", cfg.showTooltipGameDB ~= false, function(v)
			SetCfg("showTooltipGameDB", v)
		end)

		-- idTip Entity Inspector granular toggles
		y = AddCheckboxRow(c, rowW, y, "idTip: IDs in Tooltips anzeigen (Master-Schalter)", "Zeigt ItemID, SpellID, NPC-ID, Verzauberungs-ID & IconID in allen Tooltips", cfg.showIdTip ~= false, function(v)
			SetCfg("showIdTip", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "idTip: Item-ID, ItemLevel, Stapel & Icon-ID", "Blendet technische Item-Metadaten direkt unten im Item-Tooltip ein", cfg.showIdTipItem ~= false, function(v)
			SetCfg("showIdTipItem", v); SetCfg("showIdTipIcon", v); SetCfg("showIdTipEnchant", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "idTip: Zauber- & Aura-IDs (Buffs / Debuffs / Spells)", "Zeigt SpellID + PluribusDB-Hinweis bei Zaubern und Auren", cfg.showIdTipSpell ~= false, function(v)
			SetCfg("showIdTipSpell", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "idTip: NPC- & Kreaturen-IDs im Einheiten-Tooltip", "Zeigt die exakte NPC-ID aus der GUID für Quests, Bosse & Wowhead-Abfragen", cfg.showIdTipNpc ~= false, function(v)
			SetCfg("showIdTipNpc", v)
		end)

	elseif category == "Modules & Data" then
		y = AddOptionalDatabasesCard(c, rowW, y, shell, category)

		local dd = _G.PluribusHiveDataDump and _G.PluribusHiveDataDump.GetDumpDB and _G.PluribusHiveDataDump:GetDumpDB() or nil
		if dd then
			y = AddCheckboxRow(c, rowW, y, "DataDump: Welt-Daten automatisch mitschreiben", "Erfasst Items, NPCs, Quests, Drops, Rezepte & Mob-Fähigkeiten passiv für SavedVariables", dd.autoCollect ~= false, function(v)
				dd.autoCollect = v
			end)
			y = AddCheckboxRow(c, rowW, y, "DataDump: Automatischer P2P-Client-Sync (Gilde/Gruppe)", "Synchronisiert gesammelte Welt-Daten automatisch mit anderen Pluribus-Clients", dd.autoSync ~= false, function(v)
				dd.autoSync = v
			end)
		end

		y = AddCheckboxRow(c, rowW, y, "Enable Combat Analytics", "Track real-time DPS/HPS/encounter segments (taint-safe, zero CLEU)", cfg.enableAnalytics ~= false, function(v)
			SetCfg("enableAnalytics", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "Enable Passive Data Collector", "Record quest, drop, and gather node sightings for your guild", cfg.enableDataCollector ~= false, function(v)
			SetCfg("enableDataCollector", v)
		end)
		y = AddCheckboxRow(c, rowW, y, "Error Logger: Auch Fehler externer Addons erfassen", "Standardmäßig protokolliert der Error-Logger nur Pluribus-Fehler; optional auch fremde Lua-Fehler", (_G.PluribusErrorLogger and _G.PluribusErrorLogger.captureAllAddons == true), function(v)
			if _G.PluribusErrorLogger then _G.PluribusErrorLogger.captureAllAddons = v end
		end)

		local openErrBtn = UI:CreateButton(c, "Error Log öffnen", 156, 24, function()
			if _G.PluribusErrorLogger and _G.PluribusErrorLogger.Open then
				_G.PluribusErrorLogger:Open()
			end
		end)
		openErrBtn:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y - 2)
		y = y - 34

		-- Suite AddOn Status & Enable/Disable Manager (shows all 11 Suite modules, greyed-out if missing/disabled!)
		local SUITE_ADDON_CATALOG = {
			{ name = "PluribusCore",       label = "Core Hub & HiveMind" },
			{ name = "PluribusDB",         label = "1-60 Guides & DB" },
			{ name = "PluribusEconomy",    label = "Markt, Berufe & Steuer" },
			{ name = "PluribusGear",       label = "GearAdvisor & Loot-Tracker" },
			{ name = "PluribusGuild",      label = "Officer, GRM, Post & CLM" },
			{ name = "PluribusHealer",     label = "HealBot & Decursive" },
			{ name = "PluribusInventory",  label = "Taschen, Bank & Restocker" },
			{ name = "PluribusLoot",       label = "AtlasLoot & Codex" },
			{ name = "PluribusNavigation", label = "Wayfinder & NavMesh" },
			{ name = "PluribusRaid",       label = "DBM, CombatMeter & RaidTools" },
			{ name = "PluribusTooltips",   label = "Tooltips & idTip" },
		}
		local addons = (_G.PluribusAddonManager and _G.PluribusAddonManager.GetAllAddons) and _G.PluribusAddonManager:GetAllAddons() or {}
		local regByName = {}
		for _, a in ipairs(addons) do
			if a and a.name then regByName[a.name] = a end
		end
		local mHdr = UI:CreateLabel(c, "|cff38bdf8Suite-Module (Status, Aktivierung & Installation)|r", 1, 1, 1, "GameFontNormal")
		mHdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
		y = y - 22

		for idx, item in ipairs(SUITE_ADDON_CATALOG) do
			local reg = regByName[item.name]
			local avail = (UI and UI.GetAddonAvailability) and UI:GetAddonAvailability(item.name) or (reg and "loaded" or "missing")
			local isLoaded = (avail == "loaded")
			local isEnabled = reg and (reg.enabled == true) or isLoaded
			local row = UI:CreateListRow(c, rowW, 26, idx)
			row:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
			local badge = isLoaded and "|cff4ade80AKTIV|r " or (avail == "disabled" and "|cfffbbf24AUS|r   " or "|cfff87171FEHLT|r ")
			local nameCol = isLoaded and "|cffffffff" or "|cff94a3b8"
			local lbl = UI:CreateLabel(row, badge .. " " .. nameCol .. item.name .. "|r  |cff64748b— " .. item.label .. "|r", 1, 1, 1, "GameFontHighlightSmall")
			lbl:SetPoint("LEFT", row, "LEFT", 8, 0)
			local btnLabel = isLoaded and (isEnabled and "Deaktivieren" or "Aktivieren") or (avail == "disabled" and "Aktivieren" or "Installieren")
			local toggleBtn = UI:CreateButton(row, btnLabel, 96, 20, function()
				if isLoaded and _G.PluribusAddonManager and reg then
					_G.PluribusAddonManager:SetAddonEnabled(item.name, not isEnabled)
					PluribusSettingsPanel:ShowCategory(shell, category)
				end
			end)
			toggleBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)
			if not isLoaded and UI.ApplyModuleAvailabilityToButton then
				UI:ApplyModuleAvailabilityToButton(toggleBtn, item.name, item.label)
			end
			y = y - 28
		end
	end

	c:SetHeight(math.max(360, math.abs(y) + 14))
end

local function CreateBlizzardCategoryCanvas(canvasName, displayName, categoryKey, parentName)
	local canvas = CreateFrame("Frame", canvasName, UIParent)
	canvas.name = displayName
	if parentName then
		canvas.parent = parentName
	end
	canvas:SetSize(640, 520)
	canvas:Hide()

	local built = false
	canvas:SetScript("OnShow", function(selfCanvas)
		if not built and _G.PluribusUIFramework then
			built = true
			local w = math.max(580, math.floor(selfCanvas:GetWidth() or 640))
			local h = math.max(460, math.floor(selfCanvas:GetHeight() or 520))
			PluribusSettingsPanel:BuildNativeCategoryShell(selfCanvas, categoryKey, w, h)
		elseif built then
			PluribusSettingsPanel:ShowCategory(selfCanvas, categoryKey)
		end
	end)
	return canvas
end

-- Register Pluribus Suite AND all its subcategories directly into WoW's native Settings / Interface Options tree!
function PluribusSettingsPanel:RegisterBlizzardSettings()
	if self.blizzardCanvas then return end

	local rootCanvas = CreateBlizzardCategoryCanvas("PluribusBlizzardSettingsCanvas", "Pluribus Suite", "General & UI", nil)
	self.blizzardCanvas = rootCanvas
	self.blizzardSubCanvases = { ["General & UI"] = rootCanvas }
	self.blizzardSubCategories = {}

	if _G.Settings and _G.Settings.RegisterCanvasLayoutCategory and _G.Settings.RegisterAddOnCategory then
		local ok, rootCat = pcall(_G.Settings.RegisterCanvasLayoutCategory, rootCanvas, "Pluribus Suite")
		if ok and rootCat then
			pcall(_G.Settings.RegisterAddOnCategory, rootCat)
			self.blizzardCategory = rootCat
			self.blizzardSubCategories["General & UI"] = rootCat

			if _G.Settings.RegisterCanvasLayoutSubcategory then
				for _, catName in ipairs(self.categoryOrder) do
					if catName ~= "General & UI" then
						local safe = catName:gsub("[^%w]", "")
						local subCanvas = CreateBlizzardCategoryCanvas("PluribusBlizzSubCanvas_" .. safe, catName, catName, "Pluribus Suite")
						self.blizzardSubCanvases[catName] = subCanvas
						local okSub, subCat = pcall(_G.Settings.RegisterCanvasLayoutSubcategory, rootCat, subCanvas, catName)
						if okSub and subCat then
							self.blizzardSubCategories[catName] = subCat
						end
					end
				end
			end
		end
	elseif _G.InterfaceOptions_AddCategory then
		pcall(_G.InterfaceOptions_AddCategory, rootCanvas)
		for _, catName in ipairs(self.categoryOrder) do
			if catName ~= "General & UI" then
				local safe = catName:gsub("[^%w]", "")
				local subCanvas = CreateBlizzardCategoryCanvas("PluribusBlizzSubCanvas_" .. safe, catName, catName, "Pluribus Suite")
				self.blizzardSubCanvases[catName] = subCanvas
				pcall(_G.InterfaceOptions_AddCategory, subCanvas)
			end
		end
	end
end

function PluribusSettingsPanel:CreateSettingsFrame(parent)
	if self.standaloneFrame then return self.standaloneFrame end
	local frame = PluribusUIFramework:CreateFrame(
		"PluribusSettingsFrame",
		parent or UIParent,
		820,
		560,
		"Pluribus Suite — Settings",
		"All Preferences (Also in ESC > Options > AddOns)"
	)
	frame:SetPoint("CENTER")
	self:BuildSettingsShell(frame, 820, 560, false)
	if PluribusUIFramework and PluribusUIFramework.MakeResizable then
		PluribusUIFramework:MakeResizable(frame, {
			key = "settings",
			minW = 720,
			minH = 460,
			maxW = 1140,
			maxH = 820,
		})
	end
	frame:Hide()
	self.standaloneFrame = frame
	return frame
end

local CATEGORY_ALIASES = {
	["Pluribus Market & AH"]  = "Wirtschaft, AH & Steuer",
	["Guild Tax & Finanzamt"] = "Wirtschaft, AH & Steuer",
	["AtlasLoot & Drops"]     = "Loot, Codex & AtlasLoot",
	["Codex & Attunements"]   = "Loot, Codex & AtlasLoot",
	["Deadly Boss Mods (DBM)"] = "Raid, DBM & Cooldowns",
	["Raid Command & CLM"]    = "Raid, DBM & Cooldowns",
	["Cooldowns"]             = "Raid, DBM & Cooldowns",
	["Forever Suite"]         = "Navigation & Forever",
	["Tooltips & Market"]     = "Tooltips & idTip",
}

-- Open Settings directly to the requested native subcategory (or standalone frame during combat)
function PluribusSettingsPanel:Open(categoryName)
	if categoryName == "Shortcuts & Guide" then
		if _G.PluribusUIFramework and _G.PluribusUIFramework.OpenCheatSheet then
			_G.PluribusUIFramework:OpenCheatSheet()
			return
		end
	end
	local targetCat = CATEGORY_ALIASES[categoryName] or categoryName or "General & UI"
	self.currentCategory = targetCat

	if not (InCombatLockdown and InCombatLockdown()) then
		if _G.Settings and _G.Settings.OpenToCategory then
			local catObj = (self.blizzardSubCategories and self.blizzardSubCategories[targetCat]) or self.blizzardCategory
			if catObj then
				local id = catObj.GetID and catObj:GetID() or catObj.ID
				if id then
					local ok = pcall(_G.Settings.OpenToCategory, id)
					if ok then return end
				end
			end
		elseif _G.InterfaceOptionsFrame_OpenToCategory then
			local targetCanvas = (self.blizzardSubCanvases and self.blizzardSubCanvases[targetCat]) or self.blizzardCanvas
			if targetCanvas then
				pcall(_G.InterfaceOptionsFrame_OpenToCategory, targetCanvas)
				pcall(_G.InterfaceOptionsFrame_OpenToCategory, targetCanvas)
				return
			end
		end
	end

	local f = self:CreateSettingsFrame(UIParent)
	f:Show()
	self:ShowCategory(f, targetCat)
end

function PluribusSettingsPanel:Toggle()
	local f = self:CreateSettingsFrame(UIParent)
	if f:IsVisible() then
		f:Hide()
	else
		f:Show()
		self:ShowCategory(f, self.currentCategory or "General & UI")
	end
end

function PluribusSettingsPanel:Initialize()
	self:RegisterBlizzardSettings()
	if PluribusUtils and PluribusUtils.Info then
		PluribusUtils:Info("Unified Settings Panel registered in Options > AddOns > Pluribus Suite (with native subcategories)", "SettingsPanel")
	end
end

return PluribusSettingsPanel
