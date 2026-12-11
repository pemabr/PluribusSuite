-- PluribusHive Native Window Side Tabs (Authentic WoW UI Bookmark Pagination)
-- Attaches classic WoW SpellBook-style right-edge side tabs to Guild / Social, Quest Log,
-- Dungeon Finder, Character, TradeSkill, and WorldMap windows. Clicking any side tab switches
-- pages INSIDE the currently open menu window instead of popping open new windows!

PluribusHiveNativeTabs = {
	initialized = false,
}
_G.PluribusHiveNativeTabs = PluribusHiveNativeTabs

local hostState = setmetatable({}, { __mode = "k" })
local function GetHostState(host)
	local st = hostState[host]
	if not st then
		st = {}
		hostState[host] = st
	end
	return st
end

-- ============================================================================
-- INLINE PAGE RENDERERS (Rendered directly inside the currently open WoW menu)
-- ============================================================================
local function RenderGuildLivePage(c, w, _, onRefresh)
	local UI = _G.PluribusUIFramework
	if not UI or not c then return end
	local y = -4
	local rw = math.max(220, (w or 304) - 6)

	if _G.PluribusHiveUI and _G.PluribusHiveUI.CreateHealthBanner then
		local banner = _G.PluribusHiveUI:CreateHealthBanner(c, rw, onRefresh)
		if banner then
			banner:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
			y = y - 82
		end
	end

	local lfgLbl = UI:CreateLabel(c, "|cffffd100Smart Guild LFG posten:|r", 1, 1, 1)
	lfgLbl:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
	y = y - 18

	local actW = math.max(100, rw - 134)
	local actBox = UI:CreateInputBox(c, actW, 22)
	actBox:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
	actBox:SetText("Dungeon / Gruppe")

	local roleBox = UI:CreateInputBox(c, 54, 22)
	roleBox:SetPoint("LEFT", actBox, "RIGHT", 4, 0)
	roleBox:SetText("ANY")

	local postBtn = UI:CreateButton(c, "Post", 64, 22, function()
		if _G.PluribusHiveLFG then
			_G.PluribusHiveLFG:PostLFG(actBox:GetText(), roleBox:GetText())
			if onRefresh then onRefresh() end
		end
	end, true)
	postBtn:SetPoint("LEFT", roleBox, "RIGHT", 4, 0)
	y = y - 30

	local posts = (_G.PluribusHiveLFG and _G.PluribusHiveLFG:GetActivePosts()) or {}
	if #posts > 0 then
		local pHdr = UI:CreateLabel(c, "|cfffbbf24Aktive Gilden-LFGs (" .. #posts .. "):|r")
		pHdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
		y = y - 18
		for idx, post in ipairs(posts) do
			local row = UI:CreateListRow(c, rw, 30, idx, function()
				if SendChatMessage and post.sender ~= PluribusHive:GetPlayerShortName() then
					pcall(SendChatMessage, "Hey! Invite für " .. tostring(post.activity) .. "?", "WHISPER", nil, post.sender)
				end
			end)
			row:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
			local l1 = UI:CreateLabel(row, "|cff38bdf8" .. tostring(post.sender) .. ":|r " .. tostring(post.activity):sub(1, 24))
			l1:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -3)
			local l2 = UI:CreateLabel(row, "Lv " .. (post.minLevel or 1) .. "-" .. (post.maxLevel or 60) .. " · Klick zum Anflüstern", 0.65, 0.78, 0.90, "GameFontHighlightSmall")
			l2:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 6, 2)
			y = y - 32
		end
		y = y - 6
	end

	local members = (_G.PluribusHive and _G.PluribusHive:GetOnlineMembers()) or {}
	local mHdr = UI:CreateLabel(c, "|cff4ade80Online Hive-Mitglieder (" .. #members .. "):|r")
	mHdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
	y = y - 18
	for idx, m in ipairs(members) do
		local row = UI:CreateListRow(c, rw, 24, idx, function()
			if InviteUnit and not m.isSelf then pcall(InviteUnit, m.name) end
		end)
		row:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
		local _, _, _, hex = UI:GetClassColor(m.class)
		local lbl = UI:CreateLabel(row, string.format("%s%s|r |cff94a3b8Lv%d %s|r", hex, m.name, m.level or 60, m.role or ""))
		lbl:SetPoint("LEFT", row, "LEFT", 6, 0)
		local zLbl = UI:CreateLabel(row, tostring(m.zone or ""):sub(1, 16), 0.72, 0.80, 0.90, "GameFontHighlightSmall")
		zLbl:SetPoint("RIGHT", row, "RIGHT", -6, 0)
		y = y - 26
	end

	c:SetHeight(math.max(260, math.abs(y) + 12))
end

local function RenderGuildBagsPage(c, w, _, onRefresh, overlay)
	local UI = _G.PluribusUIFramework
	local inv = _G.PluribusHiveInventory
	local rw = math.max(220, (w or 304) - 6)
	local y = -4
	local q = (overlay and overlay._bagSearch) or ""

	local sBox = UI:CreateInputBox(c, rw - 72, 22)
	sBox:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
	sBox:SetText(q)
	local sBtn = UI:CreateButton(c, "Suchen", 62, 22, function()
		if overlay then overlay._bagSearch = sBox:GetText() or "" end
		if onRefresh then onRefresh() end
	end, true)
	sBtn:SetPoint("LEFT", sBox, "RIGHT", 4, 0)
	y = y - 30

	local results = (inv and inv.SearchAllInventories) and inv:SearchAllInventories(q) or {}
	local hdr = UI:CreateLabel(c, string.format("|cffffd100Gilden- & Twink-Inventar (%d Treffer):|r", #results))
	hdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
	y = y - 18

	local shown = 0
	for idx, r in ipairs(results) do
		if shown >= 40 then break end
		shown = shown + 1
		local row = UI:CreateListRow(c, rw, 28, idx)
		row:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
		local slot = UI:CreateItemSlot(row, 22, { itemID = r.itemID, name = r.name, link = r.link, quality = r.quality, count = r.count })
		slot:SetPoint("LEFT", row, "LEFT", 4, 0)
		local qCol = _G.PluribusUtils and _G.PluribusUtils:GetQualityColor(r.quality or 1) or "|cffffffff"
		local l1 = UI:CreateLabel(row, qCol .. tostring(r.name or ("Item #" .. tostring(r.itemID))):sub(1, 22) .. "|r")
		l1:SetPoint("TOPLEFT", slot, "TOPRIGHT", 6, -1)
		local who = tostring(r.owner or "Du") .. (r.isBank and " (Bank)" or " (Tasche)")
		local l2 = UI:CreateLabel(row, who .. " · x" .. tostring(r.count or 1), 0.72, 0.82, 0.92, "GameFontHighlightSmall")
		l2:SetPoint("BOTTOMLEFT", slot, "BOTTOMRIGHT", 6, 1)
		y = y - 30
	end
	if shown == 0 then
		local empty = UI:CreateLabel(c, "Keine passenden Items gefunden. Öffne Taschen/Bank deiner Charaktere zum automatischen Indexieren.", 0.72, 0.78, 0.86)
		empty:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
		empty:SetWidth(rw - 10)
		y = y - 34
	end
	c:SetHeight(math.max(260, math.abs(y) + 12))
end

local function RenderGuildMailPage(c, w, _, onRefresh)
	local UI = _G.PluribusUIFramework
	local mail = _G.PluribusHiveMail
	local rw = math.max(220, (w or 304) - 6)
	local y = -4

	local msgs = (mail and mail.GetInbox) and mail:GetInbox() or {}
	local unread = (mail and mail.GetUnreadCount) and mail:GetUnreadCount() or 0
	local hdr = UI:CreateLabel(c, string.format("|cffffd100Gilden-Postfach (%d Nachrichten · %d ungelesen):|r", #msgs, unread))
	hdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
	hdr:SetWidth(rw - 8)
	if hdr.SetWordWrap then hdr:SetWordWrap(false) end
	y = y - 22

	local toW = math.max(84, math.floor((rw - 12) * 0.42))
	local subjW = math.max(88, (rw - 12) - toW - 4)
	local toBox = UI:CreateInputBox(c, toW, 22, "Empfänger")
	toBox:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
	local subjBox = UI:CreateInputBox(c, subjW, 22, "Betreff")
	subjBox:SetPoint("LEFT", toBox, "RIGHT", 4, 0)
	y = y - 28

	local bodyBox = UI:CreateInputBox(c, math.max(110, rw - 76), 22, "Nachricht...")
	bodyBox:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
	local sendBtn = UI:CreateButton(c, "Senden", 64, 22, function()
		if mail and mail.SendAddonMessage then
			mail:SendAddonMessage(toBox:GetText(), subjBox:GetText(), bodyBox:GetText())
			if onRefresh then onRefresh() end
		end
	end, true)
	sendBtn:SetPoint("LEFT", bodyBox, "RIGHT", 4, 0)
	y = y - 32

	for idx, m in ipairs(msgs) do
		if idx > 30 then break end
		local row = UI:CreateListRow(c, rw, 44, idx, function()
			if mail and mail.MarkRead then mail:MarkRead(m.id) end
			if onRefresh then onRefresh() end
		end)
		row:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
		local tag = m.read and "|cff94a3b8" or "|cff4ade80[NEU] |cffffffff"
		local l1 = UI:CreateLabel(row, tag .. tostring(m.from or m.sender or "?") .. ": " .. tostring(m.subject or "(Kein Betreff)") .. "|r")
		l1:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -5)
		l1:SetWidth(math.max(120, rw - 12))
		if l1.SetHeight then l1:SetHeight(16) end
		if l1.SetWordWrap then l1:SetWordWrap(false) end
		if l1.SetMaxLines then l1:SetMaxLines(1) end
		local l2 = UI:CreateLabel(row, tostring(m.body or ""), 0.72, 0.80, 0.90, "GameFontHighlightSmall")
		l2:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -24)
		l2:SetWidth(math.max(120, rw - 12))
		if l2.SetHeight then l2:SetHeight(14) end
		if l2.SetWordWrap then l2:SetWordWrap(false) end
		if l2.SetMaxLines then l2:SetMaxLines(1) end
		y = y - 46
	end
	if #msgs == 0 then
		local empty = UI:CreateLabel(c, "Keine Gilden-Nachrichten im Postfach. Sende oben direkt eine Hive-Nachricht!", 0.70, 0.78, 0.86)
		empty:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
		empty:SetWidth(rw - 12)
		y = y - 34
	end
	c:SetHeight(math.max(260, math.abs(y) + 12))
end

local function RenderGuildTaxPage(c, w)
	local UI = _G.PluribusUIFramework
	local tax = _G.PluribusHiveTax
	local rw = math.max(220, (w or 304) - 6)
	local y = -4

	local status = (tax and tax.GetMyTaxStatus) and tax:GetMyTaxStatus() or nil
	local hdr = UI:CreateLabel(c, "|cffffd100Gildenkasse & Steuer-Übersicht:|r")
	hdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
	y = y - 20

	if status then
		local fmt = _G.PluribusUtils and _G.PluribusUtils.FormatMoney or function(v) return tostring(v or 0) .. "c" end
		local summary = UI:CreateLabel(c, string.format("Steuersatz: |cff4ade80%d%%|r · Offen: %s · Bezahlt: %s",
			tonumber(status.ratePct) or 0, fmt(status.owedCopper or 0), fmt(status.paidCopper or 0)), 0.88, 0.92, 0.96)
		summary:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
		summary:SetWidth(rw - 10)
		y = y - 24
	end

	local ledger = (tax and tax.GetLedger) and tax:GetLedger() or {}
	for idx, entry in ipairs(ledger) do
		if idx > 30 then break end
		local row = UI:CreateListRow(c, rw, 26, idx)
		row:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
		local fmt = _G.PluribusUtils and _G.PluribusUtils.FormatMoney or function(v) return tostring(v or 0) .. "c" end
		local l1 = UI:CreateLabel(row, "|cffffffff" .. tostring(entry.member or entry.name or "?") .. "|r")
		l1:SetPoint("LEFT", row, "LEFT", 6, 0)
		local l2 = UI:CreateLabel(row, fmt(entry.owedCopper or entry.amount or 0), 0.98, 0.84, 0.28, "GameFontHighlightSmall")
		l2:SetPoint("RIGHT", row, "RIGHT", -6, 0)
		y = y - 28
	end
	if #ledger == 0 then
		local empty = UI:CreateLabel(c, "Noch keine Gildensteuer-Einträge vorhanden.", 0.70, 0.78, 0.86)
		empty:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
		y = y - 26
	end
	c:SetHeight(math.max(260, math.abs(y) + 12))
end

local function RenderGuildGRMPage(c, w)
	local UI = _G.PluribusUIFramework
	local grm = _G.PluribusHiveGRM
	local rw = math.max(220, (w or 304) - 6)
	local y = -4

	local db = (grm and grm.GetGuildDB and grm:GetGuildDB()) or (grm and grm.GetDB and grm:GetDB()) or {}
	local events = db.events or db.log or {}
	local bans = db.bans or db.banList or {}
	local hdr = UI:CreateLabel(c, string.format("|cffffd100Guild Roster Manager (Events: %d · Bans: %d):|r", #events, #bans))
	hdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
	y = y - 20

	local shown = 0
	for i = #events, math.max(1, #events - 29), -1 do
		local ev = events[i]
		if ev then
			shown = shown + 1
			local row = UI:CreateListRow(c, rw, 26, shown)
			row:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
			local txt = string.format("|cff38bdf8%s|r · %s", tostring(ev.kind or ev.type or "Event"), tostring(ev.text or ev.member or ""))
			local l1 = UI:CreateLabel(row, txt:sub(1, 52), 0.90, 0.92, 0.96, "GameFontHighlightSmall")
			l1:SetPoint("LEFT", row, "LEFT", 6, 0)
			y = y - 28
		end
	end
	if shown == 0 then
		local empty = UI:CreateLabel(c, "Keine GRM-Verlaufseinträge erfasst. Beitritte, Beförderungen & Notizen werden automatisch protokolliert.", 0.70, 0.78, 0.86)
		empty:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
		empty:SetWidth(rw - 12)
		y = y - 34
	end
	c:SetHeight(math.max(260, math.abs(y) + 12))
end

function PluribusHiveNativeTabs:AttachToGuildWindow(host, key)
	if not host or not _G.PluribusUIFramework then return end
	if InCombatLockdown and InCombatLockdown() then return end
	local st = GetHostState(host)
	if st.guildTabsAttached then return end
	if _G.PluribusHive and _G.PluribusHive:GetConfig().attachSideTabs == false then return end
	st.guildTabsAttached = true

	local UI = _G.PluribusUIFramework
	local pager = UI:GetOrCreateHostPager(host, "guild_" .. tostring(key or "guild"), {
		preferredY = -278,
		minYOffset = -278,
		spacing = 46,
		insetLeft = 10,
		insetRight = 10,
		insetTop = 64,
		insetBottom = 28,
	})
	if not pager then return end

	st.guildTabs = {}
	st.guildTabs.live = pager:AddPage({
		id = "live",
		icon = "Interface\\Icons\\Spell_Nature_AstralRecalGroup",
		title = "Pluribus Hive Live & LFG",
		tooltip = "Live HiveMind Status, Online-Mitglieder & Smart Guild LFG direkt im Gildenfenster.",
		render = RenderGuildLivePage,
	})
	st.guildTabs.bags = pager:AddPage({
		id = "bags",
		icon = "Interface\\Icons\\INV_Misc_Bag_08",
		title = "Gilden- & Twink-Inventar",
		tooltip = "Durchsucht Taschen & Bank von dir, Twinks und Gildenmitgliedern direkt auf dieser Seite.",
		render = RenderGuildBagsPage,
	})
	st.guildTabs.mail = pager:AddPage({
		id = "mail",
		icon = "Interface\\Icons\\INV_Letter_15",
		title = "Gildenpost & Entwürfe",
		tooltip = "Gilden-Postfach & Offline-Nachrichten direkt im geöffneten Menü.",
		render = RenderGuildMailPage,
	})
	st.guildTabs.tax = pager:AddPage({
		id = "tax",
		icon = "Interface\\Icons\\INV_Misc_Coin_02",
		title = "Gildenkasse & Steuern",
		tooltip = "Gildensteuer-Übersicht & offene Beiträge direkt im geöffneten Menü.",
		render = RenderGuildTaxPage,
	})
	st.guildTabs.grm = pager:AddPage({
		id = "grm",
		icon = "Interface\\Icons\\INV_Misc_Book_09",
		title = "Guild Roster Manager (GRM)",
		tooltip = "Verlauf, Beförderungen, Twinks & Bans direkt auf einer Seite im Gildenfenster.",
		render = RenderGuildGRMPage,
	})
end

-- ============================================================================
-- QUEST LOG WINDOW PAGINATION (Same-Quest Guildmates & Rares)
-- ============================================================================
local function RenderQuestPage(c, w)
	local UI = _G.PluribusUIFramework
	if not UI or not c then return end
	local y = -4
	local rw = math.max(220, (w or 294) - 6)

	local overlaps = (_G.PluribusHiveDistress and _G.PluribusHiveDistress:GetGuildmatesOnSameQuest()) or {}
	local qHdr = UI:CreateLabel(c, "|cff4ade80Gildenmitglieder auf deinen Quests (" .. #overlaps .. "):|r")
	qHdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
	y = y - 20

	for idx, o in ipairs(overlaps) do
		local row = UI:CreateListRow(c, rw, 34, idx, function()
			if SendChatMessage then
				pcall(SendChatMessage, "Hey! Wollen wir '" .. tostring(o.questTitle) .. "' zusammen machen?", "WHISPER", nil, o.member)
			end
		end)
		row:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
		local l1 = UI:CreateLabel(row, "|cffffffff" .. tostring(o.member) .. "|r  |cff94a3b8(" .. tostring(o.zone) .. ")|r")
		l1:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -3)
		local l2 = UI:CreateLabel(row, tostring(o.questTitle):sub(1, 34) .. " · Klick zum Anflüstern", 0.66, 0.90, 0.74, "GameFontHighlightSmall")
		l2:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 6, 3)
		y = y - 36
	end
	if #overlaps == 0 then
		local empty = UI:CreateLabel(c, "Aktuell teilt kein Online-Gildenmitglied deine aktiven Quests.\nTipp: Rechtsklick auf eine Quest im Questlog navigiert direkt dorthin!", 0.68, 0.76, 0.86)
		empty:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
		empty:SetWidth(rw - 12)
		y = y - 38
	end

	y = y - 8
	local db = PluribusHive:GetDB()
	local rares = {}
	local now = time()
	for _, r in pairs(db.rares or {}) do
		if (now - (r.seenAt or 0)) <= 3600 then
			table.insert(rares, r)
		end
	end
	table.sort(rares, function(a, b) return (a.seenAt or 0) > (b.seenAt or 0) end)

	local rHdr = UI:CreateLabel(c, "|cfffbbf24Kürzlich gesichtete Gilden-Rares (" .. #rares .. "):|r")
	rHdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
	y = y - 20

	for idx, r in ipairs(rares) do
		local row = UI:CreateListRow(c, rw, 34, idx, function()
			if _G.PluribusHiveDistress then
				_G.PluribusHiveDistress:SetRescueWaypoint(r.mapID, r.x, r.y, r.name)
			end
		end)
		row:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
		local l1 = UI:CreateLabel(row, "|cfffbbf24" .. tostring(r.name) .. "|r  |cff94a3b8(" .. tostring(r.zone) .. ")|r")
		l1:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -3)
		local l2 = UI:CreateLabel(row, string.format("Von %s (%.1f, %.1f) · Klick: Navigieren", r.spottedBy or "?", (r.x or 0) * 100, (r.y or 0) * 100), 0.74, 0.82, 0.90, "GameFontHighlightSmall")
		l2:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 6, 3)
		y = y - 36
	end
	if #rares == 0 then
		local empty = UI:CreateLabel(c, "Nimm einen Rare-Mob oder Weltboss ins Ziel, um ihn automatisch mit der Gilde zu teilen.", 0.65, 0.72, 0.82)
		empty:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
		empty:SetWidth(rw - 12)
		y = y - 30
	end

	c:SetHeight(math.max(280, math.abs(y) + 12))
end

function PluribusHiveNativeTabs:AttachToQuestWindow(host, key)
	if not host or not _G.PluribusUIFramework then return end
	if InCombatLockdown and InCombatLockdown() then return end
	local st = GetHostState(host)
	if st.questTabAttached then return end
	if _G.PluribusHive and _G.PluribusHive:GetConfig().attachSideTabs == false then return end
	st.questTabAttached = true

	local UI = _G.PluribusUIFramework
	local pager = UI:GetOrCreateHostPager(host, "quest_" .. tostring(key or "quest"), {
		preferredY = -56,
		minYOffset = -56,
		insetLeft = 14,
		insetRight = 32,
		insetTop = 64,
		insetBottom = 46,
	})
	if not pager then return end

	st.questSideTab = pager:AddPage({
		id = "guild_quests",
		icon = "Interface\\Icons\\INV_Misc_Map_01",
		title = "Gilden-Quests & Rares",
		tooltip = "Gildenmitglieder auf deinen Quests & gesichtete Rares direkt als Seite im Questlog.",
		render = RenderQuestPage,
	})
end

-- ============================================================================
-- DUNGEON FINDER PAGINATION (Smart Guild LFG + AtlasLoot Inline Page)
-- ============================================================================
local DUNGEON_PRESETS = {
	{ key = "Deadmines / WC",      label = "Deadmines / WC (18-24)" },
	{ key = "Scarlet Monastery",   label = "Scarlet Monastery (30-42)" },
	{ key = "Zul'Farrak",          label = "Zul'Farrak (42-48)" },
	{ key = "Maraudon / ST",       label = "Maraudon / Sunken Temple (46-54)" },
	{ key = "Blackrock Depths",    label = "Blackrock Depths (52-60)" },
	{ key = "LBRS / UBRS",         label = "LBRS / UBRS (56-60)" },
	{ key = "Stratholme",          label = "Stratholme Live / UD (58-60)" },
	{ key = "Scholomance",         label = "Scholomance (58-60)" },
	{ key = "Dire Maul",           label = "Dire Maul E / W / N (56-60)" },
	{ key = "ZG / AQ20",           label = "Zul'Gurub / AQ20 (60 Raid)" },
	{ key = "MC / Onyxia / BWL",   label = "MC / Onyxia / BWL (60 Raid)" },
}

local ROLE_PRESETS = {
	{ key = "ANY",    label = "Alle Rollen" },
	{ key = "TANK",   label = "Suche Tank" },
	{ key = "HEALER", label = "Suche Heiler" },
	{ key = "DPS",    label = "Suche DPS" },
}

local function RenderDungeonFinderPage(c, w, _, onRefresh, overlay)
	local UI = _G.PluribusUIFramework
	if not UI or not c then return end
	local rw = math.max(240, (w or 312) - 6)
	local y = -4

	local chosenDungeon = (overlay and overlay.selectedDungeon) or "Stratholme"
	local chosenRole = (overlay and overlay.selectedRole) or "ANY"

	local hdr = UI:CreateLabel(c, "|cffffd100Smart Guild LFG (Auto-Match für Rollen & Level):|r", 1, 1, 1, "GameFontHighlightSmall")
	hdr:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
	y = y - 18

	local dDrop = UI:CreateFlatDropdown(c, math.max(130, rw - 114), 24, DUNGEON_PRESETS, chosenDungeon, function(val)
		if overlay then overlay.selectedDungeon = val end
	end)
	dDrop:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)

	local rDrop = UI:CreateFlatDropdown(c, 106, 24, ROLE_PRESETS, chosenRole, function(val)
		if overlay then overlay.selectedRole = val end
	end)
	rDrop:SetPoint("LEFT", dDrop, "RIGHT", 6, 0)
	y = y - 30

	local noteBox = UI:CreateInputBox(c, math.max(120, rw - 92), 22)
	noteBox:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
	noteBox:SetText((overlay and overlay.customNote) or "")

	local postBtn = UI:CreateButton(c, "Post LFG", 84, 22, function()
		local note = (noteBox:GetText() or ""):match("^%s*(.-)%s*$")
		if overlay then overlay.customNote = note end
		local act = (overlay and overlay.selectedDungeon) or chosenDungeon
		if note ~= "" then act = act .. " (" .. note .. ")" end
		if _G.PluribusHiveLFG and _G.PluribusHiveLFG.PostLFG then
			_G.PluribusHiveLFG:PostLFG(act, (overlay and overlay.selectedRole) or chosenRole)
		end
		if onRefresh then onRefresh() end
	end, true)
	postBtn:SetPoint("LEFT", noteBox, "RIGHT", 6, 0)
	y = y - 32

	local posts = (_G.PluribusHiveLFG and _G.PluribusHiveLFG:GetActivePosts()) or {}
	local pHdr = UI:CreateLabel(c, "|cfffbbf24Aktive Gildengruppen (" .. #posts .. "):|r")
	pHdr:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
	y = y - 18

	local me = _G.PluribusHive and _G.PluribusHive:GetPlayerShortName() or ""
	for idx, post in ipairs(posts) do
		local row = UI:CreateListRow(c, rw, 36, idx)
		row:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
		local cIcon = UI:CreateClassIcon(row, post.class or "WARRIOR", 22)
		cIcon:SetPoint("LEFT", row, "LEFT", 5, 0)
		local l1 = UI:CreateLabel(row, "|cff38bdf8" .. tostring(post.sender) .. "|r: " .. tostring(post.activity):sub(1, 22))
		l1:SetPoint("TOPLEFT", cIcon, "TOPRIGHT", 6, -1)
		local l2 = UI:CreateLabel(row, string.format("Lv %d-%d · Rolle: %s", post.minLevel or 1, post.maxLevel or 60, tostring(post.neededRole or "ANY")), 0.65, 0.78, 0.90, "GameFontHighlightSmall")
		l2:SetPoint("BOTTOMLEFT", cIcon, "BOTTOMRIGHT", 6, 1)
		if post.sender ~= me then
			local invBtn = UI:CreateButton(row, "Inv", 36, 20, function()
				if InviteUnit then pcall(InviteUnit, post.sender)
				elseif C_PartyInfo and C_PartyInfo.InviteUnit then pcall(C_PartyInfo.InviteUnit, post.sender) end
			end)
			invBtn:SetPoint("RIGHT", row, "RIGHT", -4, 0)
		end
		y = y - 38
	end
	if #posts == 0 then
		local empty = UI:CreateLabel(c, "Noch keine aktiven Gilden-LFGs. Wähle oben einen Dungeon und klicke 'Post LFG'.", 0.65, 0.74, 0.84)
		empty:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
		empty:SetWidth(rw - 8)
		y = y - 34
	end
	c:SetHeight(math.max(280, math.abs(y) + 12))
end

local function RenderAtlasLootInlinePage(c, w, _, onRefresh, overlay)
	local UI = _G.PluribusUIFramework
	local al = _G.PluribusHiveAtlasLoot
	local rw = math.max(240, (w or 312) - 6)
	local y = -4
	local q = (overlay and overlay._alQuery) or ""

	local sBox = UI:CreateInputBox(c, rw - 72, 22)
	sBox:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
	sBox:SetText(q)
	local sBtn = UI:CreateButton(c, "Suchen", 62, 22, function()
		if overlay then overlay._alQuery = sBox:GetText() or "" end
		if onRefresh then onRefresh() end
	end, true)
	sBtn:SetPoint("LEFT", sBox, "RIGHT", 4, 0)
	y = y - 28

	local hits = {}
	if al and al.SearchLoot then
		local ok, res = pcall(al.SearchLoot, al, q)
		if ok and type(res) == "table" then hits = res end
	end
	local hdr = UI:CreateLabel(c, string.format("|cffffd100AtlasLoot Dungeon- & Raid-Beute (%d):|r", #hits))
	hdr:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
	y = y - 18

	for idx, it in ipairs(hits) do
		if idx > 35 then break end
		local row = UI:CreateListRow(c, rw, 28, idx)
		row:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
		local slot = UI:CreateItemSlot(row, 22, { itemID = it.itemID or it.id, name = it.name, quality = it.quality or 3 })
		slot:SetPoint("LEFT", row, "LEFT", 4, 0)
		local qCol = _G.PluribusUtils and _G.PluribusUtils:GetQualityColor(it.quality or 3) or "|cff0070dd"
		local l1 = UI:CreateLabel(row, qCol .. tostring(it.name or ("Item #" .. tostring(it.itemID or it.id))):sub(1, 24) .. "|r")
		l1:SetPoint("TOPLEFT", slot, "TOPRIGHT", 6, -1)
		local src = tostring(it.boss or it.instance or it.source or "Loot")
		local l2 = UI:CreateLabel(row, src:sub(1, 34), 0.72, 0.82, 0.92, "GameFontHighlightSmall")
		l2:SetPoint("BOTTOMLEFT", slot, "BOTTOMRIGHT", 6, 1)
		y = y - 30
	end
	if #hits == 0 then
		local empty = UI:CreateLabel(c, "Gib oben einen Boss, Dungeon oder Gegenstand ein (z.B. 'Stratholme', 'T2', 'Schwert').", 0.70, 0.78, 0.86)
		empty:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
		empty:SetWidth(rw - 8)
		y = y - 34
	end
	c:SetHeight(math.max(280, math.abs(y) + 12))
end

function PluribusHiveNativeTabs:AttachToDungeonFinder(host, key)
	if not host or not _G.PluribusUIFramework then return end
	if InCombatLockdown and InCombatLockdown() then return end
	local st = GetHostState(host)
	if st.lfgTabAttached then return end
	if _G.PluribusHive and _G.PluribusHive:GetConfig().attachSideTabs == false then return end
	st.lfgTabAttached = true

	local UI = _G.PluribusUIFramework
	local pager = UI:GetOrCreateHostPager(host, "lfg_" .. tostring(key or "pve"), {
		preferredY = -56,
		minYOffset = -56,
		insetLeft = 10,
		insetRight = 10,
		insetTop = 62,
		insetBottom = 28,
	})
	if not pager then return end

	st.lfgSideTab = pager:AddPage({
		id = "lfg",
		icon = "Interface\\Icons\\INV_Misc_GroupLooking",
		title = "Smart Guild LFG",
		tooltip = "Gilden-Dungeon/Raid-Gruppen direkt als Seite im Dungeonbrowser.",
		render = RenderDungeonFinderPage,
	})
	st.atlasLootSideTab = pager:AddPage({
		id = "atlasloot",
		icon = "Interface\\Icons\\INV_Box_01",
		title = "Pluribus AtlasLoot",
		tooltip = "Dungeon-, Raid-, Set- & Wunschlisten-Loot direkt als Seite im Dungeonbrowser.",
		render = RenderAtlasLootInlinePage,
	})

	if host.HookScript then
		pcall(host.HookScript, host, "OnShow", function()
			local posts = (_G.PluribusHiveLFG and _G.PluribusHiveLFG:GetActivePosts()) or {}
			if st.lfgSideTab then st.lfgSideTab:SetBadge(#posts, 0.12, 0.62, 0.36) end
		end)
	end
end

-- ============================================================================
-- FOREVER INLINE PAGES (Character -> GearQuest, TradeSkill -> SkillUp, WorldMap -> ShortestPath)
-- ============================================================================
local function RenderForeverInlinePage(foreverTabKey)
	return function(c, w, h, onRefresh)
		local UI = _G.PluribusUIFramework
		local fv = _G.PluribusHiveForever
		local rw = math.max(240, (w or 320) - 6)
		local y = -4

		if foreverTabKey == "shortestpath" and _G.PluribusNavigationUI and _G.PluribusNavigationUI.RenderEmbedded then
			_G.PluribusNavigationUI:RenderEmbedded(c, rw, math.max(320, (h or 420) - 8), onRefresh)
			c:SetHeight(math.max(440, (h or 420)))
			return
		end

		if fv and fv.RenderTabInto then
			local ok = pcall(fv.RenderTabInto, fv, foreverTabKey, c, rw, h, onRefresh)
			if ok then return end
		end

		if foreverTabKey == "gearquest" then
			local hdr = UI:CreateLabel(c, "|cffffd100GearQuest Forever — Slot-Upgrades:|r")
			hdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
			y = y - 20
			local upgrades = (fv and fv.ComputeUpgrades and select(2, pcall(fv.ComputeUpgrades, fv))) or {}
			if type(upgrades) == "table" and #upgrades > 0 then
				for idx, u in ipairs(upgrades) do
					if idx > 24 then break end
					local row = UI:CreateListRow(c, rw, 34, idx, function()
						if u.zone and u.x and u.y and _G.PluribusNavigationUI then
							_G.PluribusNavigationUI:SetWaypoint(u.name or "Upgrade", u.zone, u.x, u.y)
						end
					end)
					row:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)
					local l1 = UI:CreateLabel(row, string.format("|cff4ade80%s|r · %s", tostring(u.slot or "Slot"), tostring(u.name or "Item"):sub(1, 24)))
					l1:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -3)
					local l2 = UI:CreateLabel(row, tostring(u.source or u.zone or "Upgrade"), 0.72, 0.82, 0.92, "GameFontHighlightSmall")
					l2:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 6, 3)
					l2:SetWidth(math.max(60, rw - 12))
					y = y - 36
				end
			else
				local info = UI:CreateLabel(c, "Deine Ausrüstung wird live analysiert. Klicke auf Items mit Quest-/Dungeon-Quelle, um direkt dorthin zu navigieren.", 0.74, 0.82, 0.90)
				info:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
				info:SetWidth(rw - 12)
				y = y - 40
			end
		elseif foreverTabKey == "skillup" then
			local profs = _G.PluribusHiveProfessions
			local openProf = (profs and profs.GetOpenProfessionName and profs:GetOpenProfessionName()) or "Beruf"
			local hdr = UI:CreateLabel(c, "|cffffd100SkillUp Forever (1-300) · " .. tostring(openProf) .. ":|r")
			hdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
			y = y - 22
			if profs and profs.RenderUnlearnedRecipes then
				y = profs:RenderUnlearnedRecipes(c, rw, y, onRefresh, openProf)
			else
				local info = UI:CreateLabel(c, "Öffne ein Berufsfenster, um optimale 1-300 Rezepte und Skill-Up-Chancen direkt hier anzuzeigen.", 0.74, 0.82, 0.90)
				info:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
				info:SetWidth(rw - 12)
				y = y - 34
			end
		else
			local info = UI:CreateLabel(c, "|cffffd100" .. tostring(foreverTabKey) .. "|r — Direktansicht im Menü.", 0.84, 0.88, 0.94)
			info:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
			y = y - 28
		end

		c:SetHeight(math.max(280, math.abs(y) + 12))
	end
end

function PluribusHiveNativeTabs:AttachForeverQuickTab(host, key, tabDef)
	if not host or not _G.PluribusUIFramework then return end
	if InCombatLockdown and InCombatLockdown() then return end
	local st = GetHostState(host)
	st.foreverTabs = st.foreverTabs or {}
	if st.foreverTabs[key] then return end
	if _G.PluribusHive and _G.PluribusHive:GetConfig().attachSideTabs == false then return end

	local UI = _G.PluribusUIFramework
	local isWorldMap = (host == _G.WorldMapFrame)
	local isCharacter = (host == _G.CharacterFrame)
	local isClassicProf = (host == _G.TradeSkillFrame or host == _G.CraftFrame)
	local insetL = isWorldMap and 14 or (isCharacter or isClassicProf) and 14 or 12
	local insetR = isWorldMap and 14 or (isCharacter or isClassicProf) and 32 or 12
	local insetT = isWorldMap and 42 or 64
	local insetB = isWorldMap and 18 or (isCharacter and 74 or (isClassicProf and 38 or 28))
	local pager = UI:GetOrCreateHostPager(host, isWorldMap and "worldmap" or (isCharacter and "character" or (isClassicProf and "prof_tradeskill" or key)), {
		preferredY = tabDef.yOffset or -66,
		minYOffset = isWorldMap and -64 or -56,
		insetLeft = insetL,
		insetRight = insetR,
		insetTop = insetT,
		insetBottom = insetB,
	})
	if not pager then return end

	local tab = pager:AddPage({
		id = "forever_" .. tostring(key),
		icon = tabDef.icon,
		title = tabDef.title,
		tooltip = tabDef.tooltip,
		render = RenderForeverInlinePage(tabDef.foreverTab),
	})
	st.foreverTabs[key] = tab
end

function PluribusHiveNativeTabs:TryAttachAll()
	if _G.GuildFrame then self:AttachToGuildWindow(_G.GuildFrame, "guild") end
	if _G.CommunitiesFrame then self:AttachToGuildWindow(_G.CommunitiesFrame, "communities") end
	if _G.FriendsFrame then self:AttachToGuildWindow(_G.FriendsFrame, "friends") end
	if _G.QuestLogFrame then self:AttachToQuestWindow(_G.QuestLogFrame, "questlog") end
	if _G.PVEFrame then self:AttachToDungeonFinder(_G.PVEFrame, "pve") end
	if _G.LFGParentFrame then self:AttachToDungeonFinder(_G.LFGParentFrame, "lfgparent") end
	if _G.GroupFinderFrame then self:AttachToDungeonFinder(_G.GroupFinderFrame, "groupfinder") end
	if _G.CharacterFrame then
		self:AttachForeverQuickTab(_G.CharacterFrame, "gearquest", {
			icon = "Interface\\Icons\\INV_Helmet_25",
			title = "GearQuest Forever",
			tooltip = "Slot-für-Slot Upgrades (1-60) direkt als Seite im Charakterfenster.",
			foreverTab = "gearquest",
			yOffset = -66,
		})
	end
	if _G.TradeSkillFrame then
		self:AttachForeverQuickTab(_G.TradeSkillFrame, "skillup", {
			icon = "Interface\\Icons\\Trade_Alchemy",
			title = "SkillUp Forever (1-300)",
			tooltip = "Optimale 1-300 Berufs-Routen & Skill-Up-Chancen direkt im Berufsfenster.",
			foreverTab = "skillup",
			yOffset = -66,
		})
	end
	if _G.CraftFrame then
		self:AttachForeverQuickTab(_G.CraftFrame, "skillup", {
			icon = "Interface\\Icons\\Trade_Engraving",
			title = "SkillUp Forever (1-300)",
			tooltip = "Optimale 1-300 Berufs-Routen & Skill-Up-Chancen direkt im Berufsfenster.",
			foreverTab = "skillup",
			yOffset = -66,
		})
	end
	if _G.WorldMapFrame then
		self:AttachForeverQuickTab(_G.WorldMapFrame, "shortestpath", {
			icon = "Interface\\Icons\\INV_Misc_Map_01",
			title = "Smart Pathfinder & Routen",
			tooltip = "Alt+Klick auf die Karte navigiert! Klicke diesen Tab für Routen, Pins & Einstellungen direkt im Kartenfenster.",
			foreverTab = "shortestpath",
			yOffset = -66,
		})
	end
end

function PluribusHiveNativeTabs:Initialize()
	if self.initialized then return end
	self.initialized = true

	local f = CreateFrame("Frame")
	for _, ev in ipairs({ "PLAYER_ENTERING_WORLD", "ADDON_LOADED" }) do
		pcall(f.RegisterEvent, f, ev)
	end
	f:SetScript("OnEvent", function(_, event, arg1)
		if event == "PLAYER_ENTERING_WORLD" then
			PluribusHiveNativeTabs:TryAttachAll()
		elseif event == "ADDON_LOADED" and (
			arg1 == "Blizzard_GuildUI"
			or arg1 == "Blizzard_Communities"
			or arg1 == "Blizzard_PVEUI"
			or arg1 == "Blizzard_LookingForGroupUI"
			or arg1 == "Blizzard_GroupFinder_VanillaStyle"
			or arg1 == "Blizzard_TradeSkillUI"
		) then
			PluribusHiveNativeTabs:TryAttachAll()
		end
	end)

	if hooksecurefunc then
		if _G.PVEFrame_ShowFrame then
			pcall(hooksecurefunc, "PVEFrame_ShowFrame", function()
				PluribusHiveNativeTabs:TryAttachAll()
			end)
		end
		if _G.ToggleLFGParentFrame then
			pcall(hooksecurefunc, "ToggleLFGParentFrame", function()
				PluribusHiveNativeTabs:TryAttachAll()
			end)
		end
	end
end

return PluribusHiveNativeTabs
