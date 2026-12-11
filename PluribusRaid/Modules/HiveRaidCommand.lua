-- Pluribus Raid Command, Guild Exchange & Loot Council Suite
-- Original clean-room Pluribus Suite implementation (GPLv3 License) for WoW Classic 1.12–1.15 & Warcraft Forever 1.60.1.
-- Features Shared On-Screen Raid Notes, Buff/Consumable/WorldBuff Inspector, Guild Trade/Work-Order Board,
-- and DKP/EPGP/Loot Council Raid Roster & Bidding Ledger.
-- Strict Lua 5.1, zero CLEU, 100% Blizzard-taint-free.

PluribusRaidCommand = {
	initialized = false,
	window = nil,
	noteOverlay = nil,
	activeTab = "note",        -- note | consumables | inspect | exchange | clm
	exchangeFilter = "ALL",    -- ALL | WTS | WTB | CRAFT | FREE
	exchangeCategory = "ALL",  -- ALL | MATS | CONSUMABLES | GEAR | RECIPES | SERVICE | MINE
	exchangeSearch = "",
	exchangeSort = "recent",   -- recent | price | name
	exchangeShowForm = false,
	exchangeDraft = {
		kind = "WTS",
		category = "MATS",
		itemID = nil,
		itemLink = nil,
		itemText = "",
		qty = "1",
		priceText = "VB",
		note = "",
	},
	clmSubTab = "roster",      -- roster | auction | standby
	clmCustomAwardPts = "15",
	clmCustomAwardReason = "Boss Kill",
	clmAuctionDraft = {
		itemID = nil,
		itemLink = nil,
		itemText = "",
		minBid = "10",
		duration = 45,
		directTarget = "",
		directCost = "20",
	},
	activeAuction = nil,       -- { id, host, itemID, itemLink, itemText, minBid, endsAt, bids = { [player] = { player, amount, dkp, class, ts } } }
	bidPopup = nil,
	pickerFrame = nil,
	_activeItemInput = nil,
	config = {
		showNoteOverlay = false,
		noteLocked = false,
		noteAlpha = 0.88,
		notePoint = { "TOPLEFT", 24, -220 },
		raidNoteText = "{skull} MT: MainTank\n{cross} OT: OffTank\nHeiler: Grp 1-2 Priester · Grp 3-4 Paladin/Schamane\nHinweis: Weltbuffs & Fläschchen vor Pull prüfen!",
		exchangePosts = {}, -- { id, author, authorClass, kind, category, itemID, itemLink, itemText, qty, priceText, priceCopper, note, ts }
		clmStandby = {},    -- [playerName] = addedTs
		clmBossBonus = 15,
		clmOnTimeBonus = 10,
	},
}
_G.PluribusRaidCommand = PluribusRaidCommand

local RAID_ICON_TAGS = {
	["{star}"]     = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:12:12|t",
	["{circle}"]   = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_2:12:12|t",
	["{diamond}"]  = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_3:12:12|t",
	["{triangle}"] = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_4:12:12|t",
	["{moon}"]     = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_5:12:12|t",
	["{square}"]   = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_6:12:12|t",
	["{cross}"]    = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_7:12:12|t",
	["{skull}"]    = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_8:12:12|t",
}

local function FormatRaidNoteMarkup(raw)
	local s = tostring(raw or "")
	for tag, tex in pairs(RAID_ICON_TAGS) do
		s = s:gsub(tag, tex)
	end
	return s
end

function PluribusRaidCommand:SaveConfig()
	if PluribusStorageManager and PluribusStorageManager.SetAddonSetting then
		PluribusStorageManager:SetAddonSetting("PluribusRaidCommand", "config", self.config)
	end
end

function PluribusRaidCommand:LoadConfig()
	if PluribusStorageManager and PluribusStorageManager.GetAddonSetting then
		local saved = PluribusStorageManager:GetAddonSetting("PluribusRaidCommand", "config")
		if type(saved) == "table" then
			for k, v in pairs(saved) do self.config[k] = v end
		end
	end
	if type(self.config.exchangePosts) ~= "table" then self.config.exchangePosts = {} end
	if type(self.config.clmStandby) ~= "table" then self.config.clmStandby = {} end
	if type(self.config.notePoint) ~= "table" then self.config.notePoint = { "TOPLEFT", 24, -220 } end
end

-- ============================================================================
-- 1. MRT-INSPIRED FLOATING RAID NOTE OVERLAY & SYNC
-- ============================================================================
function PluribusRaidCommand:CreateNoteOverlay()
	if self.noteOverlay then return self.noteOverlay end
	local UI = _G.PluribusUIFramework
	if not UI then return nil end

	local f = CreateFrame("Frame", "PluribusRaidNoteOverlay", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	f:SetSize(276, 154)
	local pt = self.config.notePoint or { "TOPLEFT", 24, -220 }
	f:SetPoint(pt[1] or "TOPLEFT", UIParent, pt[1] or "TOPLEFT", pt[2] or 24, pt[3] or -220)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:SetClampedToScreen(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(selfF)
		if InCombatLockdown and InCombatLockdown() then return end
		if not PluribusRaidCommand.config.noteLocked then selfF:StartMoving() end
	end)
	f:SetScript("OnDragStop", function(selfF)
		if InCombatLockdown and InCombatLockdown() then return end
		selfF:StopMovingOrSizing()
		local p, _, _, x, y = selfF:GetPoint()
		PluribusRaidCommand.config.notePoint = { p or "TOPLEFT", math.floor(x or 24), math.floor(y or -220) }
		PluribusRaidCommand:SaveConfig()
	end)
	UI:ApplyBackdrop(f, 0.04, 0.06, 0.10, self.config.noteAlpha or 0.88, 0.22, 0.58, 0.88, 0.85)

	local hdr = UI:CreateLabel(f, "|cff38bdf8Raid-Notiz|r", 1, 1, 1, "GameFontHighlightSmall")
	hdr:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -6)

	local closeBtn = UI:CreateButton(f, "x", 16, 15, function()
		PluribusRaidCommand.config.showNoteOverlay = false
		PluribusRaidCommand:SaveConfig()
		f:Hide()
	end)
	closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -4)

	local editBtn = UI:CreateButton(f, "Edit", 30, 15, function()
		PluribusRaidCommand:Open("note")
	end)
	editBtn:SetPoint("RIGHT", closeBtn, "LEFT", -3, 0)

	local body = UI:CreateLabel(f, "", 0.92, 0.95, 1.0, "GameFontHighlightSmall")
	body:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -24)
	body:SetWidth(260)
	body:SetJustifyH("LEFT")
	f.body = body

	if UI.MakeResizable then
		UI:MakeResizable(f, {
			storageKey = "PluribusRaidNoteOverlay",
			minWidth = 200,
			minHeight = 80,
			maxWidth = 780,
			maxHeight = 680,
			defaultWidth = 276,
			defaultHeight = 154,
			onResize = function(nw, nh, isFinal)
				if f.body then f.body:SetWidth(math.max(170, nw - 18)) end
				if isFinal then f._userResized = true end
			end,
		})
	end

	f:Hide()
	self.noteOverlay = f
	return f
end

function PluribusRaidCommand:RefreshNoteOverlay()
	local f = self:CreateNoteOverlay()
	if not f then return end
	if not self.config.showNoteOverlay then f:Hide(); return end
	local formatted = FormatRaidNoteMarkup(self.config.raidNoteText or "")
	if f.body then
		f.body:SetWidth(math.max(170, math.floor((f:GetWidth() or 276) - 18)))
		f.body:SetText(formatted)
	end
	if not f._userResized then
		local _, lines = formatted:gsub("\n", "")
		f:SetHeight(math.max(80, math.min(300, 44 + (lines + 1) * 15)))
	end
	f:Show()
end

function PluribusRaidCommand:BroadcastRaidNote(text)
	self.config.raidNoteText = tostring(text or "")
	self.config.showNoteOverlay = true
	self:SaveConfig()
	self:RefreshNoteOverlay()
	if _G.PluribusHive and _G.PluribusHive.Send then
		local encoded = self.config.raidNoteText:gsub("|", " "):gsub("\r", ""):gsub("\n", "\\n"):sub(1, 210)
		local ch = (IsInRaid and IsInRaid()) and "RAID" or "GUILD"
		pcall(_G.PluribusHive.Send, _G.PluribusHive, "RNOTE", encoded, ch)
	end
	if _G.PluribusUIFramework then
		_G.PluribusUIFramework:ShowNotification("Raid-Notiz an Gruppe/Gilde gesendet!", 2.2)
	end
end

function PluribusRaidCommand:HandleIncomingNote(sender, payload)
	if not payload or payload == "" then return end
	self.config.raidNoteText = tostring(payload):gsub("\\n", "\n")
	self.config.showNoteOverlay = true
	self:SaveConfig()
	self:RefreshNoteOverlay()
	if _G.PluribusUIFramework then
		_G.PluribusUIFramework:ShowNotification("Neue Raid-Notiz von " .. tostring(sender or "Raidleiter") .. " empfangen!", 2.5)
	end
end

-- ============================================================================
-- 2. MRT-INSPIRED RAID BUFF / FLASK / WORLD BUFF INSPECTOR
-- ============================================================================
local WORLD_BUFF_KEYS = { "rallying cry", "schlachtruf", "spirit of zandalar", "geist von zandalar", "songflower", "liedblume", "fengus", "slip'kik", "mol'dar", "warchief", "kriegshäuptling" }
local FLASK_KEYS      = { "flask", "fläschchen", "titan", "supreme power", "oberste macht", "distilled wisdom", "destillierte weisheit" }
local FOOD_KEYS       = { "well fed", "satt" }

function PluribusRaidCommand:ScanRaidBuffs()
	local units = {}
	if IsInRaid and IsInRaid() then
		local n = (GetNumGroupMembers and GetNumGroupMembers()) or (GetNumRaidMembers and GetNumRaidMembers()) or 0
		for i = 1, math.min(40, n) do table.insert(units, "raid" .. i) end
	elseif IsInGroup and IsInGroup() then
		table.insert(units, "player")
		for i = 1, 4 do if UnitExists and UnitExists("party" .. i) then table.insert(units, "party" .. i) end end
	else
		table.insert(units, "player")
	end

	local getBuffData = C_UnitAuras and C_UnitAuras.GetBuffDataByIndex
	local unitBuffFn = (not getBuffData) and UnitBuff or nil
	local rows = {}
	for _, u in ipairs(units) do
		if UnitExists and UnitExists(u) then
			local name = (UnitName and UnitName(u)) or u
			local cls = "WARRIOR"
			if UnitClass then local _, c = UnitClass(u); if c then cls = c end end
			local hasFort, hasMotw, hasInt, hasFlask, hasFood, wbCount = false, false, false, false, false, 0

			if getBuffData or unitBuffFn then
				for i = 1, 40 do
					local bName
					if getBuffData then
						local a = getBuffData(u, i)
						if not a then break end
						bName = a.name
					else
						bName = unitBuffFn(u, i)
						if not bName then break end
					end
					if _G.PluribusUtils and _G.PluribusUtils.IsSecret and _G.PluribusUtils:IsSecret(bName) then
						bName = nil
					end
					if bName then
						local low = bName:lower()
						if low:find("fortitude", 1, true) or low:find("seelenstärke", 1, true) then hasFort = true end
						if low:find("wild", 1, true) or low:find("wildnis", 1, true) then hasMotw = true end
						if low:find("intellect", 1, true) or low:find("brilliance", 1, true) or low:find("intelligenz", 1, true) or low:find("brillanz", 1, true) then hasInt = true end
						for _, k in ipairs(FLASK_KEYS) do if low:find(k, 1, true) then hasFlask = true; break end end
						for _, k in ipairs(FOOD_KEYS) do if low:find(k, 1, true) then hasFood = true; break end end
						for _, k in ipairs(WORLD_BUFF_KEYS) do if low:find(k, 1, true) then wbCount = wbCount + 1; break end end
					end
				end
			end

			table.insert(rows, {
				name = tostring(name):gsub("%-.+$", ""),
				class = cls,
				hasFort = hasFort,
				hasMotw = hasMotw,
				hasInt = hasInt,
				hasFlask = hasFlask,
				hasFood = hasFood,
				wbCount = wbCount,
			})
		end
	end
	return rows
end

-- ============================================================================
-- 3. GUILD EXCHANGE (Guild Trade Center Style: Categories, Bag Picker, P2P Sync)
-- ============================================================================
local GEX_CATEGORIES = {
	{ key = "ALL",         label = "Alle Kategorien" },
	{ key = "MATS",        label = "Handwerk & Mats" },
	{ key = "CONSUMABLES", label = "Verbrauchsgüter" },
	{ key = "GEAR",        label = "Ausrüstung" },
	{ key = "RECIPES",     label = "Rezepte & Pläne" },
	{ key = "SERVICE",     label = "Dienste & Craft" },
	{ key = "MINE",        label = "Meine Angebote" },
}

local function GetShortPlayerName()
	if _G.PluribusHive and _G.PluribusHive.GetPlayerShortName then
		local n = _G.PluribusHive:GetPlayerShortName()
		if n and n ~= "" then return n end
	end
	local u = UnitName and UnitName("player") or "Player"
	return tostring(u):gsub("%-.+$", "")
end

local function GetMyClassFile()
	if UnitClass then
		local _, c = UnitClass("player")
		if c then return c end
	end
	return "WARRIOR"
end

local function LookupMemberClass(name)
	local clean = tostring(name or ""):gsub("%-.+$", "")
	if clean == "" then return "WARRIOR" end
	if _G.PluribusHiveGRM and _G.PluribusHiveGRM.GetMember then
		local m = _G.PluribusHiveGRM:GetMember(clean)
		if m and m.class then return m.class end
	end
	if _G.PluribusHive and _G.PluribusHive.members and _G.PluribusHive.members[clean] and _G.PluribusHive.members[clean].class then
		return _G.PluribusHive.members[clean].class
	end
	if _G.PluribusOfficerDashboard and _G.PluribusOfficerDashboard.dkpEngine then
		local p = _G.PluribusOfficerDashboard.dkpEngine:GetPlayer(clean)
		if p and p.class and p.class ~= "UNKNOWN" then return p.class end
	end
	return "WARRIOR"
end

local function FormatRelativeAge(ts)
	ts = tonumber(ts) or 0
	if ts <= 0 then return "" end
	local diff = math.max(0, time() - ts)
	if diff < 60 then return "gerade"
	elseif diff < 3600 then return string.format("vor %dm", math.floor(diff / 60))
	elseif diff < 86400 then return string.format("vor %dh", math.floor(diff / 3600))
	else return string.format("vor %dT", math.floor(diff / 86400)) end
end

local function ParsePriceToCopper(txt)
	local s = tostring(txt or ""):lower():gsub("%s+", "")
	if s == "" or s == "gratis" or s == "free" or s == "0" then return 0 end
	local g = tonumber(s:match("(%d+)g")) or 0
	local si = tonumber(s:match("(%d+)s")) or 0
	local c = tonumber(s:match("(%d+)c")) or tonumber(s:match("(%d+)k")) or 0
	if g == 0 and si == 0 and c == 0 then
		local plain = tonumber(s:match("^(%d+)$"))
		if plain then g = plain end
	end
	return g * 10000 + si * 100 + c
end

local function ExtractItemIDFromText(txt)
	if not txt then return nil end
	local s = tostring(txt)
	local id = tonumber(s:match("item:(%d+)"))
	if id and id > 0 then return id end
	return nil
end

local function StripLinkToName(txt)
	local s = tostring(txt or "")
	local bracket = s:match("|h%[(.-)%]|h")
	if bracket and bracket ~= "" then return bracket end
	s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h", ""):gsub("|h", "")
	return s:match("^%s*(.-)%s*$") or ""
end

local function DetectItemCategory(itemID, kind)
	if kind == "CRAFT" then return "SERVICE" end
	if itemID and _G.PluribusUtils and _G.PluribusUtils.GetItemInfo then
		local _, _, _, _, _, iType, iSub, _, equipLoc = _G.PluribusUtils:GetItemInfo(itemID)
		local t = tostring(iType or ""):lower()
		local st = tostring(iSub or ""):lower()
		if equipLoc and equipLoc ~= "" and equipLoc ~= "INVTYPE_BAG" then return "GEAR" end
		if t:find("armor", 1, true) or t:find("weapon", 1, true) or t:find("rüstung", 1, true) or t:find("waffe", 1, true) then
			return "GEAR"
		elseif t:find("recipe", 1, true) or t:find("rezept", 1, true) or st:find("pattern", 1, true) or st:find("muster", 1, true) or st:find("plan", 1, true) then
			return "RECIPES"
		elseif t:find("consum", 1, true) or t:find("verbrauch", 1, true) or st:find("potion", 1, true) or st:find("trank", 1, true) or st:find("elix", 1, true) or st:find("flask", 1, true) or st:find("food", 1, true) then
			return "CONSUMABLES"
		elseif t:find("trade", 1, true) or t:find("handwerk", 1, true) or t:find("reagent", 1, true) then
			return "MATS"
		end
	end
	return "MATS"
end

local function GetCategoryLabel(catKey)
	for _, c in ipairs(GEX_CATEGORIES) do
		if c.key == catKey then return c.label end
	end
	return "Handwerk & Mats"
end

-- Scan player's bags (and optionally active Boss Loot window!) for 1-click visual item picker
function PluribusRaidCommand:ScanPickableItems(includeLootWindow)
	local items = {}
	local seen = {}

	if includeLootWindow and GetNumLootItems then
		local nLoot = GetNumLootItems() or 0
		for slot = 1, nLoot do
			local link = GetLootSlotLink and GetLootSlotLink(slot)
			local icon, name, qty, _, quality = nil, nil, 1, nil, 1
			if GetLootSlotInfo then
				icon, name, qty, _, quality = GetLootSlotInfo(slot)
			end
			local id = ExtractItemIDFromText(link)
			if id and name then
				table.insert(items, {
					itemID = id,
					itemLink = link,
					name = name,
					quality = quality or 1,
					icon = icon,
					count = math.max(1, tonumber(qty) or 1),
					fromLoot = true,
				})
				seen["L_" .. tostring(id) .. "_" .. slot] = true
			end
		end
	end

	local getNumSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
	local getInfo = C_Container and C_Container.GetContainerItemInfo
	local getLink = (C_Container and C_Container.GetContainerItemLink) or GetContainerItemLink
	if getNumSlots then
		for bag = 0, 4 do
			local slots = getNumSlots(bag) or 0
			for slot = 1, slots do
				local id, link, count, quality, icon
				if getInfo then
					local ci = getInfo(bag, slot)
					if ci then
						id = ci.itemID
						link = ci.hyperlink
						count = ci.stackCount or 1
						quality = ci.quality
						icon = ci.iconFileID
					end
				elseif GetContainerItemInfo then
					local tex, cnt, _, qual, _, _, itemLink, _, _, itemID = GetContainerItemInfo(bag, slot)
					icon = tex
					count = cnt or 1
					quality = qual
					link = itemLink or (getLink and getLink(bag, slot))
					id = itemID or ExtractItemIDFromText(link)
				end
				if id and id > 0 then
					local key = "B_" .. tostring(id)
					if seen[key] then
						seen[key].count = (seen[key].count or 1) + (count or 1)
					else
						local iName, iLink, iQual, _, _, _, _, _, _, iTex = _G.PluribusUtils and _G.PluribusUtils:GetItemInfo(id)
						local entry = {
							itemID = id,
							itemLink = link or iLink,
							name = iName or StripLinkToName(link) or ("Item #" .. tostring(id)),
							quality = quality or iQual or 1,
							icon = icon or iTex or (_G.PluribusUtils and _G.PluribusUtils:GetItemIcon(id)),
							count = math.max(1, tonumber(count) or 1),
							fromLoot = false,
						}
						seen[key] = entry
						table.insert(items, entry)
					end
				end
			end
		end
	end

	table.sort(items, function(a, b)
		if a.fromLoot ~= b.fromLoot then return a.fromLoot end
		if (a.quality or 1) ~= (b.quality or 1) then return (a.quality or 1) > (b.quality or 1) end
		return tostring(a.name or "") < tostring(b.name or "")
	end)
	return items
end

function PluribusRaidCommand:OpenBagItemPicker(anchor, includeLootWindow, onPick)
	local UI = _G.PluribusUIFramework
	if not UI then return end
	if self.pickerFrame then
		self.pickerFrame:Hide()
	end
	local pf = self.pickerFrame
	if not pf then
		pf = UI:CreateFrame("PluribusRCItemPicker", UIParent, 420, 340, "Item aus Tasche / Loot wählen")
		pf:SetFrameStrata("DIALOG")
		self.pickerFrame = pf
	end
	pf:ClearAllPoints()
	if anchor then
		pf:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -4)
	else
		pf:SetPoint("CENTER")
	end

	local items = self:ScanPickableItems(includeLootWindow)

	local function RenderPickerContents()
		local c = pf.content
		UI:ClearContainer(c)
		local pw = math.max(280, math.floor((pf:GetWidth() or 420) + 0.5))
		local rowW = math.max(230, pw - 48)
		local nameChars = math.max(18, math.floor((rowW - 140) / 6))

		local hint = UI:CreateLabel(c, string.format("|cff94a3b8%d Items gefunden — 1 Klick übernimmt Item, Icon, Kategorie & Marktpreis:|r", #items), 1, 1, 1, "GameFontHighlightSmall")
		hint:SetPoint("TOPLEFT", c, "TOPLEFT", 10, -8)
		hint:SetWidth(pw - 24)
		if hint.SetWordWrap then hint:SetWordWrap(false) end

		local scroll = UI:CreateScrollFrame(c, "PluribusRCItemPickerScroll", pw - 24, math.max(120, (pf:GetHeight() or 340) - 74))
		scroll:SetPoint("TOPLEFT", c, "TOPLEFT", 10, -28)
		scroll:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", -24, 14)
		local sc = scroll.content
		sc:SetWidth(rowW + 4)
		local y = -2
		for idx, it in ipairs(items) do
			local row = UI:CreateListRow(sc, rowW, 30, idx, function()
				pf:Hide()
				if onPick then onPick(it) end
			end)
			row:SetPoint("TOPLEFT", sc, "TOPLEFT", 0, y)

			local slot = UI:CreateItemSlot(row, 24, { itemID = it.itemID, link = it.itemLink, quality = it.quality or 1, count = it.count })
			slot:SetPoint("LEFT", row, "LEFT", 5, 0)

			local qCol = (_G.PluribusUtils and _G.PluribusUtils.GetQualityColor) and _G.PluribusUtils:GetQualityColor(it.quality or 1) or "|cffffffff"
			local tag = it.fromLoot and "|cfffbbf24[LOOT]|r " or ""
			local lbl = UI:CreateLabel(row, string.format("%s%s%s|r |cff94a3b8x%d|r", tag, qCol, tostring(it.name or "?"):sub(1, nameChars), it.count or 1), 1, 1, 1, "GameFontHighlightSmall")
			lbl:SetPoint("LEFT", slot, "RIGHT", 8, 0)

			local ahPrice = _G.PluribusHiveAuction and _G.PluribusHiveAuction.GetPrice and _G.PluribusHiveAuction:GetPrice(it.itemID)
			if ahPrice and ahPrice.copper and ahPrice.copper > 0 and _G.PluribusUtils and _G.PluribusUtils.FormatGold then
				local pLbl = UI:CreateLabel(row, "|cfffbbf24AH: " .. _G.PluribusUtils:FormatGold(ahPrice.copper) .. "|r", 1, 1, 1, "GameFontHighlightSmall")
				pLbl:SetPoint("RIGHT", row, "RIGHT", -8, 0)
			end
			y = y - 32
		end
		if #items == 0 then
			local em = UI:CreateLabel(sc, "Keine Items in deinen Taschen gefunden.", 0.72, 0.80, 0.90)
			em:SetPoint("TOPLEFT", sc, "TOPLEFT", 8, -10)
		end
		sc:SetHeight(math.max(180, math.abs(y) + 12))
	end

	if UI.MakeResizable then
		UI:MakeResizable(pf, {
			storageKey = "PluribusRCItemPicker",
			minWidth = 300,
			minHeight = 200,
			maxWidth = 860,
			maxHeight = 760,
			defaultWidth = 420,
			defaultHeight = 340,
			onResize = function(_, _, isFinal)
				if isFinal and pf:IsShown() then
					RenderPickerContents()
				end
			end,
		})
	end

	RenderPickerContents()
	pf:Show()
	if UI.BringToFront then UI:BringToFront(pf) end
end

function PluribusRaidCommand:PostExchangeOrder(kind, itemText, qty, priceText, note, category, itemID, itemLink)
	local rawText = tostring(itemText or "")
	local resolvedID = tonumber(itemID) or ExtractItemIDFromText(itemLink) or ExtractItemIDFromText(rawText)
	local cleanName = StripLinkToName(rawText)
	if cleanName == "" and resolvedID and _G.PluribusUtils then
		cleanName = (_G.PluribusUtils:GetItemInfo(resolvedID)) or ("Item #" .. tostring(resolvedID))
	end
	if cleanName == "" then return false end

	if resolvedID and not itemLink and _G.PluribusUtils then
		local _, lk = _G.PluribusUtils:GetItemInfo(resolvedID)
		itemLink = lk
	end

	local me = GetShortPlayerName()
	local myClass = GetMyClassFile()
	local k = tostring(kind or "WTS"):upper()
	local cat = (category and category ~= "" and category ~= "ALL" and category ~= "MINE") and category or DetectItemCategory(resolvedID, k)
	local pTxt = tostring(priceText or ""):match("^%s*(.-)%s*$")
	if k == "FREE" then
		pTxt = "Gratis"
	elseif pTxt == "" then
		pTxt = "VB"
	end

	local post = {
		id = string.format("%s_%d_%d", me:sub(1, 8), time(), math.random(100, 999)),
		author = me,
		authorClass = myClass,
		kind = k,
		category = cat,
		itemID = resolvedID or 0,
		itemLink = itemLink,
		itemText = cleanName:sub(1, 52),
		qty = math.max(1, math.floor(tonumber(qty) or 1)),
		priceText = pTxt:sub(1, 20),
		priceCopper = ParsePriceToCopper(pTxt),
		note = tostring(note or ""):sub(1, 56),
		ts = time(),
	}
	table.insert(self.config.exchangePosts, 1, post)
	while #self.config.exchangePosts > 80 do table.remove(self.config.exchangePosts) end
	self:SaveConfig()
	self:BroadcastExchangePost(post)
	return true
end

function PluribusRaidCommand:BroadcastExchangePost(post)
	if not post or not (_G.PluribusHive and _G.PluribusHive.Send) then return end
	local function Clean(s) return tostring(s or ""):gsub("|", "/"):gsub("[\r\n]+", " ") end
	local wire = table.concat({
		Clean(post.id),
		Clean(post.kind),
		Clean(post.category or "MATS"),
		tostring(tonumber(post.itemID) or 0),
		Clean(post.itemText),
		tostring(post.qty or 1),
		Clean(post.priceText or "VB"),
		Clean(post.note or ""),
		tostring(post.ts or time()),
		Clean(post.authorClass or "WARRIOR"),
	}, "|")
	pcall(_G.PluribusHive.Send, _G.PluribusHive, "GEX", wire, "GUILD")
end

function PluribusRaidCommand:RemoveExchangePost(postId, broadcast)
	if not postId then return false end
	local removed = false
	for i = #(self.config.exchangePosts or {}), 1, -1 do
		if self.config.exchangePosts[i].id == postId then
			table.remove(self.config.exchangePosts, i)
			removed = true
			break
		end
	end
	if removed then
		self:SaveConfig()
		if broadcast and _G.PluribusHive and _G.PluribusHive.Send then
			pcall(_G.PluribusHive.Send, _G.PluribusHive, "GEX_DEL", tostring(postId), "GUILD")
		end
	end
	return removed
end

function PluribusRaidCommand:RequestExchangeSync()
	if _G.PluribusHive and _G.PluribusHive.Send then
		pcall(_G.PluribusHive.Send, _G.PluribusHive, "GEX_REQ", GetShortPlayerName(), "GUILD")
	end
end

function PluribusRaidCommand:HandleIncomingExchange(sender, payload)
	if not sender or not payload then return end
	local short = tostring(sender):gsub("%-.+$", "")
	if short == GetShortPlayerName() then return end

	local parts = {}
	local startIdx = 1
	local body = tostring(payload)
	while true do
		local sep = body:find("|", startIdx, true)
		if sep then
			table.insert(parts, body:sub(startIdx, sep - 1))
			startIdx = sep + 1
		else
			table.insert(parts, body:sub(startIdx))
			break
		end
	end

	local post
	if #parts >= 8 then
		-- v2 enriched GTC packet
		local itemID = tonumber(parts[4]) or 0
		local _, iLink = itemID > 0 and _G.PluribusUtils and _G.PluribusUtils:GetItemInfo(itemID) or nil, nil
		post = {
			id = parts[1],
			author = short,
			authorClass = (parts[10] and parts[10] ~= "") and parts[10] or LookupMemberClass(short),
			kind = parts[2] or "WTS",
			category = (parts[3] and parts[3] ~= "") and parts[3] or DetectItemCategory(itemID, parts[2]),
			itemID = itemID,
			itemLink = iLink,
			itemText = parts[5] or "",
			qty = math.max(1, tonumber(parts[6]) or 1),
			priceText = (parts[7] and parts[7] ~= "") and parts[7] or "VB",
			priceCopper = ParsePriceToCopper(parts[7]),
			note = parts[8] or "",
			ts = tonumber(parts[9]) or time(),
		}
	elseif #parts >= 5 then
		-- Legacy 5-field compatibility
		post = {
			id = tostring(time()) .. "_" .. short .. "_" .. tostring(parts[2]):sub(1, 8),
			author = short,
			authorClass = LookupMemberClass(short),
			kind = parts[1] or "WTS",
			category = DetectItemCategory(nil, parts[1]),
			itemID = 0,
			itemText = parts[2] or "",
			qty = math.max(1, tonumber(parts[3]) or 1),
			priceText = (parts[4] and parts[4] ~= "") and parts[4] or "VB",
			priceCopper = ParsePriceToCopper(parts[4]),
			note = parts[5] or "",
			ts = time(),
		}
	else
		return
	end
	if not post.itemText or post.itemText == "" then return end

	-- Deduplicate by id
	for i, existing in ipairs(self.config.exchangePosts or {}) do
		if existing.id == post.id then
			self.config.exchangePosts[i] = post
			self:SaveConfig()
			self:NotifyExchangeRefresh()
			return
		end
	end
	table.insert(self.config.exchangePosts, 1, post)
	while #self.config.exchangePosts > 80 do table.remove(self.config.exchangePosts) end
	self:SaveConfig()
	self:NotifyExchangeRefresh()
end

function PluribusRaidCommand:HandleIncomingExchangeDelete(sender, postId)
	if not postId or postId == "" then return end
	if self:RemoveExchangePost(tostring(postId), false) then
		self:NotifyExchangeRefresh()
	end
end

function PluribusRaidCommand:HandleIncomingExchangeSyncRequest(sender)
	local short = tostring(sender or ""):gsub("%-.+$", "")
	local me = GetShortPlayerName()
	if short == "" or short == me then return end
	-- Share up to 6 of our own recent active listings so the requester gets a fresh marketplace
	local sent = 0
	for _, post in ipairs(self.config.exchangePosts or {}) do
		if post.author == me and sent < 6 then
			self:BroadcastExchangePost(post)
			sent = sent + 1
		end
	end
end

function PluribusRaidCommand:NotifyExchangeRefresh()
	if self.window and self.window:IsVisible() and self.activeTab == "exchange" then
		self:RefreshWindow()
	end
	if _G.PluribusMainWindow and _G.PluribusMainWindow:IsVisible()
		and _G.PluribusMainFrame and _G.PluribusMainFrame.currentTab == "Market & Tools"
		and _G.PluribusMainFrame.toolsSubTab == "exchange" then
		_G.PluribusMainFrame:ShowTab(_G.PluribusMainWindow, "Market & Tools")
	end
end

-- ============================================================================
-- 4. CORELOOTMANAGER (CLM) ENGINE: ROSTER, BOSS AWARDS, STANDBY & LIVE AUCTION
-- ============================================================================
local _rosterShortNameCache = {}
local _rosterShortNameCount = 0

local function CachedShortName(nm)
	local s = (type(nm) == "string") and nm or tostring(nm or "")
	local cached = _rosterShortNameCache[s]
	if cached ~= nil then return cached end
	if _rosterShortNameCount >= 512 then
		local oldK = next(_rosterShortNameCache)
		if oldK ~= nil then
			_rosterShortNameCache[oldK] = nil
			_rosterShortNameCount = _rosterShortNameCount - 1
		end
	end
	local short = s:gsub("%-.+$", "")
	_rosterShortNameCache[s] = short
	_rosterShortNameCount = _rosterShortNameCount + 1
	return short
end

local function AddRosterUnit(list, inGroupSet, u, roleTag)
	if not (UnitExists and UnitExists(u)) then return end
	local nm = UnitName and UnitName(u)
	if not nm then return end
	local short = CachedShortName(nm)
	if short == "" or inGroupSet[short] then return end
	local _, cls = UnitClass and UnitClass(u)
	inGroupSet[short] = true
	list[#list + 1] = {
		name = short,
		class = cls or LookupMemberClass(short),
		status = roleTag,
		online = (UnitIsConnected and UnitIsConnected(u) ~= false) or true,
	}
end

function PluribusRaidCommand:GetCurrentGroupRoster()
	local list = {}
	local inGroupSet = {}

	if IsInRaid and IsInRaid() then
		local n = (GetNumGroupMembers and GetNumGroupMembers()) or (GetNumRaidMembers and GetNumRaidMembers()) or 0
		for i = 1, math.min(40, n) do AddRosterUnit(list, inGroupSet, "raid" .. i, "RAID") end
	elseif IsInGroup and IsInGroup() then
		AddRosterUnit(list, inGroupSet, "player", "PARTY")
		for i = 1, 4 do AddRosterUnit(list, inGroupSet, "party" .. i, "PARTY") end
	else
		AddRosterUnit(list, inGroupSet, "player", "SOLO")
	end

	-- Append Standby Bench members not already in Raid
	for nm in pairs(self.config.clmStandby or {}) do
		if not inGroupSet[nm] then
			inGroupSet[nm] = true
			table.insert(list, {
				name = nm,
				class = LookupMemberClass(nm),
				status = "STANDBY",
				online = true,
			})
		end
	end

	-- Append tracked DKP raiders from OfficerDashboard so you always see the full guild DKP table
	if _G.PluribusOfficerDashboard and _G.PluribusOfficerDashboard.GetRankedDKP then
		local ranked = _G.PluribusOfficerDashboard:GetRankedDKP()
		for _, p in ipairs(ranked or {}) do
			if p.name and not inGroupSet[p.name] then
				inGroupSet[p.name] = true
				table.insert(list, {
					name = p.name,
					class = (p.class and p.class ~= "UNKNOWN") and p.class or LookupMemberClass(p.name),
					status = "GUILD",
					online = false,
				})
			end
		end
	end

	-- Attach live DKP/EP from OfficerDashboard
	for _, entry in ipairs(list) do
		local ep, gp, prio = 0, 100, 0
		if _G.PluribusOfficerDashboard and _G.PluribusOfficerDashboard.GetPlayerDKP then
			ep, gp, prio = _G.PluribusOfficerDashboard:GetPlayerDKP(entry.name)
		end
		entry.dkp = math.floor(ep or 0)
		entry.gp = math.floor(gp or 100)
		entry.prio = prio or 0
	end

	local order = { RAID = 1, PARTY = 1, SOLO = 1, STANDBY = 2, GUILD = 3 }
	table.sort(list, function(a, b)
		local oa, ob = order[a.status] or 9, order[b.status] or 9
		if oa ~= ob then return oa < ob end
		if a.dkp ~= b.dkp then return a.dkp > b.dkp end
		return a.name < b.name
	end)
	return list, inGroupSet
end

function PluribusRaidCommand:GetStandbyCandidates()
	local _, inGroupSet = self:GetCurrentGroupRoster()
	local out = {}
	local seen = {}
	if _G.PluribusHive and _G.PluribusHive.GetGuildMemberRoster then
		local roster = _G.PluribusHive:GetGuildMemberRoster()
		for _, m in ipairs(roster or {}) do
			if m.name and m.online and not self.config.clmStandby[m.name] and not inGroupSet[m.name] then
				seen[m.name] = true
				table.insert(out, { name = m.name, class = m.class or "WARRIOR", level = m.level or 60, zone = m.zone or "" })
			end
		end
	elseif GetNumGuildMembers and GetGuildRosterInfo then
		local n = GetNumGuildMembers() or 0
		for i = 1, n do
			local full, _, _, lvl, _, zone, _, _, online, _, cls = GetGuildRosterInfo(i)
			if full and online then
				local short = tostring(full):gsub("%-.+$", "")
				if short ~= "" and not self.config.clmStandby[short] and not inGroupSet[short] and not seen[short] then
					seen[short] = true
					table.insert(out, { name = short, class = cls or "WARRIOR", level = lvl or 60, zone = zone or "" })
				end
			end
		end
	end
	table.sort(out, function(a, b) return a.name < b.name end)
	return out
end

function PluribusRaidCommand:AwardRaidPoints(points, reason)
	points = tonumber(points) or 10
	reason = tostring(reason or "Raid Boss Kill")
	local count = 0
	local recipients = {}

	if IsInRaid and IsInRaid() then
		local n = (GetNumGroupMembers and GetNumGroupMembers()) or (GetNumRaidMembers and GetNumRaidMembers()) or 0
		for i = 1, math.min(40, n) do
			local nm = UnitName and UnitName("raid" .. i)
			if nm then recipients[nm:gsub("%-.+$", "")] = true end
		end
	elseif IsInGroup and IsInGroup() then
		local me = UnitName and UnitName("player")
		if me then recipients[me:gsub("%-.+$", "")] = true end
		for i = 1, 4 do
			local nm = UnitName and UnitName("party" .. i)
			if nm then recipients[nm:gsub("%-.+$", "")] = true end
		end
	else
		local me = UnitName and UnitName("player")
		if me then recipients[me:gsub("%-.+$", "")] = true end
	end
	-- Include CLM Standby Bench!
	for nm in pairs(self.config.clmStandby or {}) do
		recipients[nm] = true
	end

	for nm in pairs(recipients) do
		count = count + 1
		if _G.PluribusOfficerDashboard and _G.PluribusOfficerDashboard.AdjustPlayerDKP then
			pcall(_G.PluribusOfficerDashboard.AdjustPlayerDKP, _G.PluribusOfficerDashboard, nm, points, reason)
		end
	end
	if _G.PluribusUIFramework then
		_G.PluribusUIFramework:ShowNotification(string.format("CLM Punkte vergeben: %+d DKP an %d Spieler (inkl. Standby) - %s", points, count, reason), 3.0)
	end
	self:NotifyCLMRefresh()
	return count
end

function PluribusRaidCommand:StartCLMAuction(itemText, itemID, itemLink, minBid, duration)
	local resolvedID = tonumber(itemID) or ExtractItemIDFromText(itemLink) or ExtractItemIDFromText(itemText)
	local cleanName = StripLinkToName(itemText)
	if cleanName == "" and resolvedID and _G.PluribusUtils then
		cleanName = (_G.PluribusUtils:GetItemInfo(resolvedID)) or ("Item #" .. tostring(resolvedID))
	end
	if cleanName == "" then
		if _G.PluribusUIFramework then
			_G.PluribusUIFramework:ShowNotification("|cfff87171Bitte wähle zuerst ein Item aus Tasche/Loot oder füge einen Item-Link ein.|r", 2.6)
		end
		return false
	end
	if resolvedID and not itemLink and _G.PluribusUtils then
		local _, lk = _G.PluribusUtils:GetItemInfo(resolvedID)
		itemLink = lk
	end

	local me = GetShortPlayerName()
	local dur = math.max(15, math.min(180, tonumber(duration) or 45))
	local mBid = math.max(0, math.floor(tonumber(minBid) or 10))
	local auc = {
		id = string.format("AUC_%d_%d", time(), math.random(100, 999)),
		host = me,
		itemID = resolvedID or 0,
		itemLink = itemLink,
		itemText = cleanName:sub(1, 56),
		minBid = mBid,
		duration = dur,
		endsAt = time() + dur,
		bids = {},
	}
	self.activeAuction = auc

	if _G.PluribusHive and _G.PluribusHive.Send then
		local ch = (IsInRaid and IsInRaid()) and "RAID" or "GUILD"
		local wire = table.concat({
			auc.id,
			tostring(auc.itemID),
			auc.itemText:gsub("|", "/"),
			tostring(auc.minBid),
			tostring(dur),
		}, "|")
		pcall(_G.PluribusHive.Send, _G.PluribusHive, "CLM_AUC", wire, ch)
	end

	if _G.PluribusUIFramework then
		_G.PluribusUIFramework:ShowNotification(string.format("|cff4ade80CLM Auktion gestartet:|r %s (Min %d DKP, %ds)", auc.itemText, mBid, dur), 3.0)
	end
	self:ShowCLMBidPopup(auc)
	self:NotifyCLMRefresh()
	return true
end

function PluribusRaidCommand:SubmitCLMBid(amount)
	local auc = self.activeAuction
	if not auc then return false end
	local me = GetShortPlayerName()
	local myDkp = 0
	if _G.PluribusOfficerDashboard and _G.PluribusOfficerDashboard.GetPlayerDKP then
		myDkp = math.floor((_G.PluribusOfficerDashboard:GetPlayerDKP(me)) or 0)
	end
	local amt = math.floor(tonumber(amount) or 0)
	if amt >= 0 and amt < (auc.minBid or 0) then
		if _G.PluribusUIFramework then
			_G.PluribusUIFramework:ShowNotification(string.format("|cfffbbf24Mindestgebot ist %d DKP.|r", auc.minBid or 0), 2.2)
		end
		return false
	end

	auc.bids[me] = {
		player = me,
		amount = amt, -- -1 means PASS
		dkp = myDkp,
		class = GetMyClassFile(),
		ts = time(),
	}
	if _G.PluribusHive and _G.PluribusHive.Send then
		local ch = (IsInRaid and IsInRaid()) and "RAID" or "GUILD"
		local wire = table.concat({ auc.id, tostring(amt), tostring(myDkp), GetMyClassFile() }, "|")
		pcall(_G.PluribusHive.Send, _G.PluribusHive, "CLM_BID", wire, ch)
	end
	self:RefreshCLMBidPopup()
	self:NotifyCLMRefresh()
	return true
end

function PluribusRaidCommand:AwardCLMLoot(winnerName, cost, itemText, itemID, itemLink, reason)
	local winner = tostring(winnerName or ""):gsub("%-.+$", "")
	if winner == "" then return false end
	local resolvedName = StripLinkToName(itemText)
	if resolvedName == "" and itemID and _G.PluribusUtils then
		resolvedName = (_G.PluribusUtils:GetItemInfo(itemID)) or ("Item #" .. tostring(itemID))
	end
	if resolvedName == "" then resolvedName = "Raid-Item" end
	local dkpCost = math.max(0, math.floor(tonumber(cost) or 0))

	if _G.PluribusOfficerDashboard and _G.PluribusOfficerDashboard.AwardLootWithDKP then
		_G.PluribusOfficerDashboard:AwardLootWithDKP(winner, resolvedName, itemLink, dkpCost, reason or "CLM Vergabe")
	end

	local aucId = self.activeAuction and self.activeAuction.id or "DIRECT"
	if _G.PluribusHive and _G.PluribusHive.Send then
		local ch = (IsInRaid and IsInRaid()) and "RAID" or "GUILD"
		local wire = table.concat({ aucId, winner, tostring(dkpCost), resolvedName:gsub("|", "/") }, "|")
		pcall(_G.PluribusHive.Send, _G.PluribusHive, "CLM_END", wire, ch)
	end

	self.activeAuction = nil
	if self.bidPopup then self.bidPopup:Hide() end

	if _G.PluribusUIFramework then
		_G.PluribusUIFramework:ShowNotification(string.format("|cff4ade80Loot vergeben:|r %s -> |cfffbbf24%s|r (%d DKP)", resolvedName, winner, dkpCost), 3.4)
	end
	self:NotifyCLMRefresh()
	return true
end

function PluribusRaidCommand:CancelCLMAuction()
	if not self.activeAuction then return end
	local aucId = self.activeAuction.id
	self.activeAuction = nil
	if self.bidPopup then self.bidPopup:Hide() end
	if _G.PluribusHive and _G.PluribusHive.Send then
		local ch = (IsInRaid and IsInRaid()) and "RAID" or "GUILD"
		pcall(_G.PluribusHive.Send, _G.PluribusHive, "CLM_END", aucId .. "||0|Abgebrochen", ch)
	end
	self:NotifyCLMRefresh()
end

function PluribusRaidCommand:GetHighestCLMBid(auc)
	auc = auc or self.activeAuction
	if not auc then return 0, nil end
	local hi, who = 0, nil
	for _, b in pairs(auc.bids or {}) do
		if (b.amount or -1) > hi then
			hi = b.amount
			who = b.player
		end
	end
	return hi, who
end

function PluribusRaidCommand:ShowCLMBidPopup(auc)
	local UI = _G.PluribusUIFramework
	if not UI or not auc then return end
	local bp = self.bidPopup
	if not bp then
		bp = UI:CreateFrame("PluribusCLMBidPopup", UIParent, 336, 178, "CLM Loot-Auktion")
		bp:SetPoint("TOP", UIParent, "TOP", 0, -130)
		bp:SetFrameStrata("DIALOG")
		bp:SetScript("OnUpdate", function(selfF, elapsed)
			selfF._acc = (selfF._acc or 0) + (elapsed or 0)
			if selfF._acc < 0.25 then return end
			selfF._acc = 0
			local a = PluribusRaidCommand.activeAuction
			if not a then selfF:Hide(); return end
			local rem = math.max(0, (a.endsAt or 0) - time())
			if selfF._timerBar then
				local pct = math.max(0, math.min(100, (rem / math.max(1, a.duration or 45)) * 100))
				selfF._timerBar:SetBarData(pct, rem > 0 and ("Verbleibend: " .. rem .. "s") or "Zeit abgelaufen (Warte auf Vergabe)", "", 0.22, 0.74, 0.97)
			end
		end)
		if UI.MakeResizable then
			UI:MakeResizable(bp, {
				storageKey = "PluribusCLMBidPopup",
				minWidth = 310,
				minHeight = 166,
				maxWidth = 680,
				maxHeight = 320,
				defaultWidth = 336,
				defaultHeight = 178,
				onResize = function(_, _, isFinal)
					if isFinal and bp:IsShown() then
						PluribusRaidCommand:RefreshCLMBidPopup()
					end
				end,
			})
		end
		self.bidPopup = bp
	end
	self:RefreshCLMBidPopup()
	bp:Show()
	if UI.BringToFront then UI:BringToFront(bp) end
end

function PluribusRaidCommand:RefreshCLMBidPopup()
	local bp = self.bidPopup
	local auc = self.activeAuction
	local UI = _G.PluribusUIFramework
	if not bp or not UI or not auc then return end
	local c = bp.content
	UI:ClearContainer(c)
	local bw = math.max(300, math.floor((bp:GetWidth() or 336) + 0.5))

	local slot = UI:CreateItemSlot(c, 36, { itemID = auc.itemID, link = auc.itemLink, quality = 4 })
	slot:SetPoint("TOPLEFT", c, "TOPLEFT", 10, -8)

	local iLbl = UI:CreateLabel(c, "|cffa335ee" .. tostring(auc.itemText or "Item"):sub(1, math.max(24, math.floor((bw - 70) / 7))) .. "|r", 1, 1, 1, "GameFontNormal")
	iLbl:SetPoint("TOPLEFT", slot, "TOPRIGHT", 8, -2)

	local hi, hiWho = self:GetHighestCLMBid(auc)
	local me = GetShortPlayerName()
	local myDkp = (_G.PluribusOfficerDashboard and _G.PluribusOfficerDashboard.GetPlayerDKP) and math.floor(_G.PluribusOfficerDashboard:GetPlayerDKP(me) or 0) or 0
	local hiTxt = hiWho and string.format("Höchstgebot: |cff4ade80%d DKP|r (%s)", hi, hiWho) or string.format("Mindestgebot: |cfffbbf24%d DKP|r (noch keine Gebote)", auc.minBid or 0)
	local subLbl = UI:CreateLabel(c, hiTxt .. "  |cff94a3b8Dein DKP: " .. myDkp .. "|r", 1, 1, 1, "GameFontHighlightSmall")
	subLbl:SetPoint("BOTTOMLEFT", slot, "BOTTOMRIGHT", 8, 2)
	subLbl:SetWidth(math.max(220, bw - 72))
	if subLbl.SetWordWrap then subLbl:SetWordWrap(false) end

	local tBar = UI:CreateStatusBar(c, math.max(280, bw - 24), 16, 0.22, 0.74, 0.97)
	tBar:SetPoint("TOPLEFT", slot, "BOTTOMLEFT", 0, -8)
	tBar:SetPoint("TOPRIGHT", c, "TOPRIGHT", -12, -52)
	local rem = math.max(0, (auc.endsAt or 0) - time())
	tBar:SetBarData(math.max(0, math.min(100, (rem / math.max(1, auc.duration or 45)) * 100)), "Verbleibend: " .. rem .. "s", "", 0.22, 0.74, 0.97)
	bp._timerBar = tBar

	local nextBid = math.max(auc.minBid or 10, hi > 0 and (hi + 5) or (auc.minBid or 10))
	local bidBox = UI:CreateInputBox(c, 64, 24)
	bidBox:SetPoint("TOPLEFT", tBar, "BOTTOMLEFT", 0, -10)
	bidBox:SetText(tostring(nextBid))

	local bidBtn = UI:CreateButton(c, "Bieten", 74, 24, function()
		PluribusRaidCommand:SubmitCLMBid(tonumber(bidBox:GetText()) or nextBid)
	end, true)
	bidBtn:SetPoint("LEFT", bidBox, "RIGHT", 6, 0)

	local quickBtn = UI:CreateButton(c, "+5 (" .. nextBid .. ")", 78, 24, function()
		PluribusRaidCommand:SubmitCLMBid(nextBid)
	end)
	quickBtn:SetPoint("LEFT", bidBtn, "RIGHT", 5, 0)

	local passBtn = UI:CreateButton(c, "Passen", 66, 24, function()
		PluribusRaidCommand:SubmitCLMBid(-1)
		bp:Hide()
	end)
	passBtn:SetPoint("LEFT", quickBtn, "RIGHT", 5, 0)

	local myBid = auc.bids and auc.bids[me]
	local stText = myBid and (myBid.amount < 0 and "|cff94a3b8Du hast gepasst.|r" or ("|cff4ade80Dein Gebot: " .. myBid.amount .. " DKP|r")) or ("|cff94a3b8Leitung: " .. tostring(auc.host or "Raidleiter") .. "|r")
	local stLbl = UI:CreateLabel(c, stText, 1, 1, 1, "GameFontHighlightSmall")
	stLbl:SetPoint("BOTTOMLEFT", c, "BOTTOMLEFT", 10, 8)
end

function PluribusRaidCommand:HandleIncomingCLMAuction(sender, payload)
	local short = tostring(sender or ""):gsub("%-.+$", "")
	if short == GetShortPlayerName() then return end
	local id, idStr, iName, minStr, durStr = tostring(payload or ""):match("^([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)$")
	if not id or not iName then return end
	local itemID = tonumber(idStr) or 0
	local _, iLink = itemID > 0 and _G.PluribusUtils and _G.PluribusUtils:GetItemInfo(itemID) or nil, nil
	local dur = math.max(15, tonumber(durStr) or 45)
	self.activeAuction = {
		id = id,
		host = short,
		itemID = itemID,
		itemLink = iLink,
		itemText = iName,
		minBid = tonumber(minStr) or 0,
		duration = dur,
		endsAt = time() + dur,
		bids = {},
	}
	self:ShowCLMBidPopup(self.activeAuction)
	self:NotifyCLMRefresh()
end

function PluribusRaidCommand:HandleIncomingCLMBid(sender, payload)
	local auc = self.activeAuction
	if not auc then return end
	local short = tostring(sender or ""):gsub("%-.+$", "")
	if short == "" or short == GetShortPlayerName() then return end
	local id, amtStr, dkpStr, cls = tostring(payload or ""):match("^([^|]+)|([^|]+)|([^|]+)|(.*)$")
	if not id or id ~= auc.id then return end
	auc.bids[short] = {
		player = short,
		amount = tonumber(amtStr) or 0,
		dkp = tonumber(dkpStr) or 0,
		class = (cls and cls ~= "") and cls or LookupMemberClass(short),
		ts = time(),
	}
	self:RefreshCLMBidPopup()
	self:NotifyCLMRefresh()
end

function PluribusRaidCommand:HandleIncomingCLMEnd(sender, payload)
	local short = tostring(sender or ""):gsub("%-.+$", "")
	if short == GetShortPlayerName() then return end
	local id, winner, costStr, itemName = tostring(payload or ""):match("^([^|]+)|([^|]*)|([^|]*)|(.*)$")
	if self.activeAuction and (not id or id == self.activeAuction.id) then
		self.activeAuction = nil
		if self.bidPopup then self.bidPopup:Hide() end
	end
	if winner and winner ~= "" and _G.PluribusUIFramework then
		_G.PluribusUIFramework:ShowNotification(string.format("|cfffbbf24CLM Vergabe:|r %s geht an |cff4ade80%s|r (%d DKP)", tostring(itemName or "Item"), winner, tonumber(costStr) or 0), 3.2)
	end
	self:NotifyCLMRefresh()
end

function PluribusRaidCommand:NotifyCLMRefresh()
	if self.window and self.window:IsVisible() and self.activeTab == "clm" then
		self:RefreshWindow()
	end
	if _G.PluribusMainWindow and _G.PluribusMainWindow:IsVisible()
		and _G.PluribusMainFrame and _G.PluribusMainFrame.currentTab == "Guild Hub"
		and _G.PluribusMainFrame.hubSubTab == "clm" then
		_G.PluribusMainFrame:ShowTab(_G.PluribusMainWindow, "Guild Hub")
	end
end

-- ============================================================================
-- UNIFIED OBSIDIAN WINDOW (Raid Note | Buff Check | Guild Exchange | CLM Loot)
-- ============================================================================
function PluribusRaidCommand:CreateWindow()
	if self.window then return self.window end
	local UI = _G.PluribusUIFramework
	if not UI then return nil end

	local f = UI:CreateFrame("PluribusRaidCommandWindow", UIParent, 760, 520, "Pluribus Raid Command & Exchange", "Raid-Notiz · Buff-Check · Gilden-Marktplatz · CLM Loot Council")
	f:SetPoint("CENTER")

	local tabs = {
		{ id = "note",        label = "Raid-Notiz (MRT)",  w = 132 },
		{ id = "consumables", label = "Consumables",       w = 114 },
		{ id = "inspect",     label = "Buff & WB Check",   w = 128 },
		{ id = "exchange",    label = "Gilden-Marktplatz", w = 134 },
		{ id = "clm",         label = "CLM Loot & DKP",    w = 122 },
	}
	f.tabBtns = {}
	local tx = 14
	for _, td in ipairs(tabs) do
		local b = UI:CreateButton(f.content, td.label, td.w, 24, function()
			PluribusRaidCommand.activeTab = td.id
			PluribusRaidCommand:RefreshWindow()
		end)
		b:SetPoint("TOPLEFT", f.content, "TOPLEFT", tx, -6)
		f.tabBtns[td.id] = b
		tx = tx + td.w + 5
	end

	local body = CreateFrame("Frame", nil, f.content)
	body:SetPoint("TOPLEFT", f.content, "TOPLEFT", 12, -36)
	body:SetPoint("BOTTOMRIGHT", f.content, "BOTTOMRIGHT", -12, 10)
	f.body = body

	if UI.MakeResizable then
		UI:MakeResizable(f, {
			key = "raidcmd",
			minW = 660,
			minH = 420,
			maxW = 1140,
			maxH = 820,
			onResize = function(nw, nh, isFinal)
				if isFinal and f:IsVisible() then
					PluribusRaidCommand:RefreshWindow()
				end
			end,
		})
	end

	f:Hide()
	self.window = f
	return f
end

function PluribusRaidCommand:Open(tabId)
	if not self.initialized and self.Initialize then self:Initialize() end
	if tabId then self.activeTab = tabId end
	local f = self:CreateWindow()
	if not f then return end
	f:Show()
	if _G.PluribusUIFramework and _G.PluribusUIFramework.BringToFront then
		_G.PluribusUIFramework:BringToFront(f)
	end
	self:RefreshWindow()
end

function PluribusRaidCommand:Toggle(tabId)
	if not self.initialized and self.Initialize then self:Initialize() end
	local f = self:CreateWindow()
	if not f then return end
	if f:IsVisible() and (not tabId or tabId == self.activeTab) then
		f:Hide()
	else
		self:Open(tabId)
	end
end

function PluribusRaidCommand:RefreshWindow()
	local f = self.window
	if not f or not f:IsVisible() then return end
	local UI = _G.PluribusUIFramework
	if not UI then return end
	if not self.config and self.LoadConfig then self:LoadConfig() end
	self.config = self.config or {}

	for id, b in pairs(f.tabBtns or {}) do
		if b.SetActiveState then b:SetActiveState(id == self.activeTab) end
	end

	local p = f.body
	UI:ClearContainer(p)
	local w = math.max(620, math.floor((f:GetWidth() or 760) - 40))
	local tab = self.activeTab

	-- TAB 1: RAID NOTE (MRT)
	if tab == "note" then
		local card = UI:CreateSection(p, "Geteilte Raid-Notiz (Icons: {skull} {cross} {square} {moon} {star} {triangle} {diamond} {circle})", w, 444)
		card:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -2)

		local ovBtn = UI:CreateButton(card, self.config.showNoteOverlay and "Overlay: AN" or "Overlay: AUS", 112, 22, function()
			PluribusRaidCommand.config.showNoteOverlay = not PluribusRaidCommand.config.showNoteOverlay
			PluribusRaidCommand:SaveConfig()
			PluribusRaidCommand:RefreshNoteOverlay()
			PluribusRaidCommand:RefreshWindow()
		end, self.config.showNoteOverlay)
		ovBtn:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -28)

		local lockBtn = UI:CreateButton(card, self.config.noteLocked and "Gesperrt" or "Bewegbar", 92, 22, function()
			PluribusRaidCommand.config.noteLocked = not PluribusRaidCommand.config.noteLocked
			PluribusRaidCommand:SaveConfig()
			PluribusRaidCommand:RefreshWindow()
		end)
		lockBtn:SetPoint("LEFT", ovBtn, "RIGHT", 6, 0)

		local eb = CreateFrame("EditBox", nil, card, BackdropTemplateMixin and "BackdropTemplate" or nil)
		eb:SetMultiLine(true)
		eb:SetAutoFocus(false)
		eb:SetFontObject("GameFontHighlightSmall")
		eb:SetSize(w - 24, 240)
		eb:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -58)
		eb:SetTextInsets(8, 8, 8, 8)
		UI:ApplyBackdrop(eb, 0.04, 0.06, 0.10, 0.96, 0.24, 0.34, 0.48, 0.95)
		eb:SetText(self.config.raidNoteText or "")
		eb:SetScript("OnEscapePressed", function(selfE) selfE:ClearFocus() end)

		local sendBtn = UI:CreateButton(card, "An Raid / Gilde senden", 168, 22, function()
			PluribusRaidCommand:BroadcastRaidNote(eb:GetText())
			PluribusRaidCommand:RefreshWindow()
		end, true)
		sendBtn:SetPoint("LEFT", lockBtn, "RIGHT", 8, 0)

		local saveBtn = UI:CreateButton(card, "Lokal speichern", 118, 22, function()
			PluribusRaidCommand.config.raidNoteText = eb:GetText()
			PluribusRaidCommand:SaveConfig()
			PluribusRaidCommand:RefreshNoteOverlay()
			PluribusRaidCommand:RefreshWindow()
		end)
		saveBtn:SetPoint("LEFT", sendBtn, "RIGHT", 6, 0)

		-- Live Preview
		local prevCard = UI:CreateCard(card, w - 24, 120)
		prevCard:SetPoint("TOPLEFT", eb, "BOTTOMLEFT", 0, -10)
		local pHdr = UI:CreateLabel(prevCard, "|cff38bdf8Live-Vorschau:|r", 1, 1, 1, "GameFontHighlightSmall")
		pHdr:SetPoint("TOPLEFT", prevCard, "TOPLEFT", 8, -6)
		local pTxt = UI:CreateLabel(prevCard, FormatRaidNoteMarkup(self.config.raidNoteText or ""), 0.92, 0.96, 1.0, "GameFontHighlightSmall")
		pTxt:SetPoint("TOPLEFT", prevCard, "TOPLEFT", 8, -22)
		pTxt:SetWidth(w - 42)
		pTxt:SetJustifyH("LEFT")

	-- TAB 2: RAID BUFF / FLASK / WORLD BUFF INSPECTOR
	elseif tab == "inspect" then
		local rows = self:ScanRaidBuffs()
		local hdr = UI:CreateLabel(p, string.format("|cff38bdf8Raid Buff & Consumable Inspector|r (%d Spieler gescannt)", #rows), 1, 1, 1, "GameFontHighlightSmall")
		hdr:SetPoint("TOPLEFT", p, "TOPLEFT", 6, -4)

		local refBtn = UI:CreateButton(p, "Neu scannen", 104, 20, function() PluribusRaidCommand:RefreshWindow() end, true)
		refBtn:SetPoint("TOPRIGHT", p, "TOPRIGHT", -6, -2)

		local cdBtn = UI:CreateButton(p, "Cooldown-Leiste", 114, 20, function()
			if _G.PluribusHiveUI and _G.PluribusHiveUI.ToggleCooldownOverlay then _G.PluribusHiveUI:ToggleCooldownOverlay() end
		end)
		cdBtn:SetPoint("RIGHT", refBtn, "LEFT", -6, 0)

		local scroll = UI:CreateScrollFrame(p, "PluribusRaidInspectScroll", w, 412)
		scroll:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -28)
		local sc = scroll.content
		local sy = -4
		for idx, r in ipairs(rows) do
			local row = UI:CreateListRow(sc, w - 26, 26, idx)
			row:SetPoint("TOPLEFT", sc, "TOPLEFT", 2, sy)
			local _, _, _, hex = UI:GetClassColor(r.class)
			local function ok(b, lbl) return b and ("|cff4ade80" .. lbl .. "|r") or ("|cff64748b" .. lbl .. "|r") end
			local wbStr = r.wbCount > 0 and ("|cfffbbf24WB:" .. r.wbCount .. "|r") or "|cff64748bWB:0|r"
			local line = string.format("%s%-15s|r  %s  ·  %s  ·  %s  ·  %s  ·  %s  ·  %s",
				hex, r.name:sub(1, 15), ok(r.hasFort, "Seelenst."), ok(r.hasMotw, "MdW"), ok(r.hasInt, "Int"), ok(r.hasFlask, "Fläschchen"), ok(r.hasFood, "Food"), wbStr)
			local l = UI:CreateLabel(row, line, 1, 1, 1, "GameFontHighlightSmall")
			l:SetPoint("LEFT", row, "LEFT", 8, 0)
			sy = sy - 28
		end
		sc:SetHeight(math.max(400, math.abs(sy) + 12))

	-- TAB 3: GUILD EXCHANGE (GUILD TRADE CENTER STYLE)
	elseif tab == "exchange" then
		local h = math.max(380, math.floor((f:GetHeight() or 520) - 82))
		self:RenderExchangeInto(p, w, h, function() PluribusRaidCommand:RefreshWindow() end)

	-- TAB 4: CORELOOTMANAGER (CLM) UNIFIED COCKPIT
	elseif tab == "clm" then
		local h = math.max(380, math.floor((f:GetHeight() or 520) - 82))
		self:RenderCLMInto(p, w, h, function() PluribusRaidCommand:RefreshWindow() end)

	-- TAB 5: PERSONALIZED RAID CONSUMABLES ADVISOR (Per Class, Spec & Selected Raid!)
	elseif tab == "consumables" then
		local raids = {
			{ key = "mc",     label = "Molten Core" },
			{ key = "onyxia", label = "Onyxia" },
			{ key = "bwl",    label = "BWL" },
			{ key = "zg",     label = "Zul'Gurub" },
			{ key = "aq20",   label = "AQ20" },
			{ key = "aq40",   label = "AQ40" },
			{ key = "naxx",   label = "Naxxramas" },
		}
		local selRaid = self.config.selectedRaid or "mc"
		local rx = 2
		for _, rd in ipairs(raids) do
			local rw = (#rd.label >= 10) and 98 or 78
			local rb = UI:CreateButton(p, rd.label, rw, 22, function()
				PluribusRaidCommand.config.selectedRaid = rd.key
				PluribusRaidCommand:SaveConfig()
				PluribusRaidCommand:RefreshWindow()
			end, selRaid == rd.key)
			rb:SetPoint("TOPLEFT", p, "TOPLEFT", rx, -2)
			rx = rx + rw + 4
		end

		local plan = self:GetRaidConsumablesForPlayer(selRaid)
		local readyCount, totalCount = 0, #plan.items
		local missingItems = {}
		for _, it in ipairs(plan.items) do
			if (it.haveTotal or 0) >= (it.qty or 1) then
				readyCount = readyCount + 1
			else
				table.insert(missingItems, it)
			end
		end
		local readyPct = totalCount > 0 and math.floor((readyCount / totalCount) * 100 + 0.5) or 100

		local sumCard = UI:CreateCard(p, w, 66)
		sumCard:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -28)
		local sHdr = UI:CreateLabel(sumCard, string.format(
			"|cff38bdf8%s|r  |cff94a3b8— Empfohlen für|r |cfffbbf24%s (%s)|r",
			plan.raidTitle, plan.specLabel, plan.roleLabel), 1, 1, 1, "GameFontNormalSmall")
		sHdr:SetPoint("TOPLEFT", sumCard, "TOPLEFT", 10, -8)

		local restockBtn = UI:CreateButton(sumCard, "Fehlende -> Restocker", 150, 20, function()
			local added = 0
			if _G.PluribusHiveRestocker and _G.PluribusHiveRestocker.SetTarget then
				for _, it in ipairs(missingItems) do
					pcall(function() _G.PluribusHiveRestocker:SetTarget(it.id, it.qty or 2) end)
					added = added + 1
				end
			end
			if added > 0 then
				UI:ShowNotification("|cff4ade80" .. added .. " fehlende Raid-Consumables in den Auto-Restocker übernommen!|r", 2.8)
			elseif #missingItems == 0 then
				UI:ShowNotification("|cff4ade80Du bist zu 100% bereit für " .. plan.raidTitle .. "!|r", 2.4)
			else
				local missNames = {}
				for _, it in ipairs(missingItems) do
					table.insert(missNames, string.format("%dx %s", math.max(1, (it.qty or 1) - (it.haveTotal or 0)), it.name))
				end
				print("|cff38bdf8[Pluribus Consumables — " .. plan.raidTitle .. "]|r Fehlend: " .. table.concat(missNames, ", "))
				UI:ShowNotification("|cfffbbf24Einkaufsliste für " .. plan.raidTitle .. " im Chat ausgegeben.|r", 2.8)
			end
		end, #missingItems > 0)
		restockBtn:SetPoint("TOPRIGHT", sumCard, "TOPRIGHT", -10, -6)

		if UI.CreateVisualGauge then
			local gr, gg, gb = 0.24, 0.84, 0.48
			if readyPct < 50 then gr, gg, gb = 0.92, 0.34, 0.34
			elseif readyPct < 100 then gr, gg, gb = 0.94, 0.68, 0.20 end
			local ttLines = {
				{ left = "Bereit:", right = string.format("%d / %d (%d%%)", readyCount, totalCount, readyPct) },
				{ left = "Raid-Hinweis:", right = plan.raidTip or "-" },
			}
			for _, it in ipairs(missingItems) do
				table.insert(ttLines, {
					left = "  Fehlt: " .. tostring(it.name),
					right = string.format("|cfff87171%d / %d|r", it.haveTotal or 0, it.qty or 1),
				})
			end
			local rg = UI:CreateVisualGauge(sumCard, w - 20, 22, {
				pct = readyPct, r = gr, g = gg, b = gb,
				label = "Raid-Vorbereitung (" .. plan.raidTitle .. ")",
				rightText = string.format("%d / %d bereit", readyCount, totalCount),
				tooltipTitle = "Consumables-Status: " .. plan.raidTitle,
				tooltipLines = ttLines,
			})
			rg:SetPoint("BOTTOMLEFT", sumCard, "BOTTOMLEFT", 10, 8)
		end

		local listCard = UI:CreateCard(p, w, 344)
		listCard:SetPoint("TOPLEFT", sumCard, "BOTTOMLEFT", 0, -6)
		listCard:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -2, 2)
		local scroll = UI:CreateScrollFrame(listCard, "PluribusConsumablesScroll", w - 16, 330)
		scroll:SetPoint("TOPLEFT", listCard, "TOPLEFT", 8, -7)
		scroll:SetPoint("BOTTOMRIGHT", listCard, "BOTTOMRIGHT", -24, 7)

		local sc = scroll.content
		local cy = -2
		local rowW = math.max(540, w - 38)
		for idx, it in ipairs(plan.items) do
			local row = UI:CreateListRow(sc, rowW, 38, idx)
			row:SetPoint("TOPLEFT", sc, "TOPLEFT", 0, cy)

			local _, iLink, iQual = PluribusUtils:GetItemInfo(it.id)
			local slotIcon = UI:CreateItemSlot(row, 28, { itemID = it.id, link = iLink, quality = iQual or 2 })
			slotIcon:SetPoint("LEFT", row, "LEFT", 6, 0)

			local catCol = (it.cat == "Raid-Schutz" and "|cfffbbf24")
				or (it.cat == "Fläschchen" and "|cffc084fc")
				or (it.cat == "Waffe" and "|cff38bdf8")
				or "|cff94a3b8"
			local nameL = UI:CreateLabel(row, string.format("%s[%s]|r |cffffffff%s|r", catCol, it.cat, it.name), 1, 1, 1, "GameFontHighlightSmall")
			nameL:SetPoint("TOPLEFT", slotIcon, "TOPRIGHT", 8, -2)

			local whyL = UI:CreateLabel(row, tostring(it.reason or ""), 0.64, 0.74, 0.86, "GameFontHighlightSmall")
			whyL:SetPoint("BOTTOMLEFT", slotIcon, "BOTTOMRIGHT", 8, 2)

			local have = it.haveTotal or 0
			local want = math.max(1, it.qty or 1)
			local pct = math.min(100, math.floor((have / want) * 100 + 0.5))
			local br, bg, bb = 0.24, 0.84, 0.48
			if have == 0 then br, bg, bb = 0.92, 0.34, 0.34
			elseif have < want then br, bg, bb = 0.94, 0.68, 0.20 end

			if UI.CreateVisualGauge then
				local g = UI:CreateVisualGauge(row, 152, 20, {
					pct = pct, r = br, g = bg, b = bb,
					label = have >= want and "|cff4ade80Bereit|r" or string.format("%d / %d", have, want),
					rightText = "",
					tooltipTitle = it.name,
					tooltipLines = {
						{ left = "Taschen:", right = tostring(it.haveBags or 0) },
						{ left = "Gesamt (inkl. Bank):", right = tostring(have) },
						{ left = "Empfohlen für " .. plan.raidTitle .. ":", right = tostring(want) .. "x" },
						tostring(it.reason or ""),
					},
				})
				g:SetPoint("RIGHT", row, "RIGHT", -8, 0)
			end
			cy = cy - 40
		end
		sc:SetHeight(math.max(300, math.abs(cy) + 12))
	end
end

-- ============================================================================
-- PER-RAID & PER-CLASS/SPEC CONSUMABLES ENGINE (Warcraft Forever 1.60.1)
-- ============================================================================
local RAID_META = {
	mc     = { title = "Molten Core",          tip = "Feuerschutztränke (Ragnaros/Geddon) & Entfluchen/Reinigung" },
	onyxia = { title = "Onyxia's Lair",        tip = "Feuerschutztrank gegen Tiefen Atem + Onyxienschuppenumhang" },
	bwl    = { title = "Blackwing Lair",       tip = "Onyxienschuppenumhang Pflicht! Feuer- & Schattenschutz + Trank der Erholung" },
	zg     = { title = "Zul'Gurub (20er)",     tip = "Naturschutz & Giftentfernung (Venoxis/Hakkar)" },
	aq20   = { title = "Ruins of AQ (AQ20)",   tip = "Naturschutz & Arkanschutz (Moam/Ossirian)" },
	aq40   = { title = "Ahn'Qiraj (AQ40)",     tip = "Viel Naturschutz (Huhuran/Viscidus) + Schattenschutz (C'Thun) + LIPs" },
	naxx   = { title = "Naxxramas",            tip = "Frostschutz (Sapphiron/KT) + Schattenschutz (Loatheb) + Untoten-Öl/Wetzstein" },
}

function PluribusRaidCommand:GetRaidConsumablesForPlayer(raidKey)
	raidKey = RAID_META[raidKey] and raidKey or "mc"
	local meta = RAID_META[raidKey]
	local cls = (_G.PluribusHive and _G.PluribusHive.GetPlayerClass and _G.PluribusHive:GetPlayerClass()) or (select(2, UnitClass("player"))) or "WARRIOR"
	local specKey, specLabel = "Standard", cls
	if _G.PluribusGearAdvisor and _G.PluribusGearAdvisor.GetActiveProfile then
		local sk, prof = _G.PluribusGearAdvisor:GetActiveProfile()
		specKey = sk or specKey
		specLabel = (prof and prof.label) or specKey
	end

	-- Determine role archetype from class + talent spec
	local role = "MELEE"
	local roleLabel = "Nahkampf-DPS"
	if specKey == "Protection" or specKey == "FeralBear" then
		role, roleLabel = "TANK", "Tank"
	elseif specKey == "Holy" or specKey == "Restoration" then
		role, roleLabel = "HEALER", "Heiler"
	elseif cls == "HUNTER" then
		role, roleLabel = "HUNTER", "Jäger (Fernkampf)"
	elseif cls == "MAGE" or cls == "WARLOCK" or specKey == "Shadow" or specKey == "Elemental" or specKey == "Balance" then
		role, roleLabel = "CASTER", "Zauber-DPS"
	end

	local list = {}
	local function Add(id, name, cat, qty, reason)
		local haveBags = (GetItemCount and GetItemCount(id, false)) or 0
		local haveTotal = (GetItemCount and GetItemCount(id, true)) or haveBags
		table.insert(list, {
			id = id, name = name, cat = cat, qty = qty, reason = reason,
			haveBags = haveBags, haveTotal = haveTotal,
		})
	end

	-- 1. Role & Class Core Consumables
	if role == "TANK" then
		Add(13510, "Fläschchen der Titanen", "Fläschchen", 1, "+1200 Gesundheit — absoluter Pflicht-Puffer für Bosse")
		Add(13452, "Elixier des Mungos", "Elixier", 3, "+25 Beweglichkeit & +2% Krit (Ausweichen + Bedrohung)")
		Add(13445, "Elixier der überragenden Verteidigung", "Elixier", 3, "+450 Rüstung für geringeren Boss-Schaden")
		Add(13455, "Großer Steinschildtrank", "Trank", 5, "+2000 Rüstung für 2 Min bei schweren Boss-Phasen")
		Add(3825,  "Elixier der Seelenstärke", "Elixier", 3, "+120 Gesundheit (stapelt mit Titanen)")
		Add(20452, "Geräucherte Wüstenknödel", "Buff-Food", 5, "+20 Stärke für maximale Bedrohung")
		if cls == "WARRIOR" then
			Add(12404, "Verdichteter Wetzstein", "Waffe", 4, "+8 Waffenschaden für mehr Wut & Bedrohung")
		elseif cls == "PALADIN" then
			Add(20749, "Hervorragendes Zauberöl", "Waffe", 2, "+36 Zaubermacht für Weihe- & Heilig-Bedrohung")
		end
	elseif role == "HEALER" then
		Add(13511, "Fläschchen der destillierten Weisheit", "Fläschchen", 1, "+2000 Mana für lange Bosskämpfe")
		Add(20007, "Magierbluttrank", "Elixier", 3, "+12 Mana alle 5 Sek. (1 Std.)")
		Add(20748, "Hervorragendes Manaöl", "Waffe", 2, "+12 MP5 & +25 Heilung auf der Waffe")
		Add(13444, "Erheblicher Manatrank", "Trank", 10, "Sofortiges Mana in kritischen Heilphasen")
		Add(20520, "Dunkelrune", "Trank", 5, "Zusätzliches Mana auf eigenem Cooldown (stapelt mit Manatrank)")
		Add(13931, "Nachtflossensuppe", "Buff-Food", 6, "+8 Mana alle 5 Sek.")
	elseif role == "CASTER" then
		Add(13512, "Fläschchen der obersten Macht", "Fläschchen", 1, "+150 Zaubermacht für 2 Stunden")
		Add(13454, "Großes Arkanelixier", "Elixier", 3, "+35 Zaubermacht (Basis für alle Caster)")
		if cls == "MAGE" and specKey == "Fire" then
			Add(21546, "Elixier der großen Feuermacht", "Elixier", 3, "+40 Feuerzaubermacht (stapelt mit Arkanelixier)")
		elseif cls == "MAGE" then
			Add(17708, "Elixier der Frostmacht", "Elixier", 3, "+15 Frostzaubermacht")
		elseif cls == "WARLOCK" or specKey == "Shadow" then
			Add(9264, "Elixier der Schattenmacht", "Elixier", 3, "+40 Schattenzaubermacht (stapelt mit Arkanelixier)")
		end
		Add(20749, "Hervorragendes Zauberöl", "Waffe", 2, "+36 Zaubermacht & +1% Zauberkrit")
		Add(13444, "Erheblicher Manatrank", "Trank", 8, "Konstanter Mana-Nachschub bei langen Bossen")
		Add(20520, "Dunkelrune", "Trank", 4, "Extra-Mana ohne Trank-Cooldown")
		Add(13931, "Nachtflossensuppe", "Buff-Food", 5, "+8 MP5 für entspannte Rotation")
	elseif role == "HUNTER" then
		Add(13452, "Elixier des Mungos", "Elixier", 3, "+25 Beweglichkeit & +2% Krit")
		Add(20007, "Magierbluttrank", "Elixier", 3, "+12 MP5 für durchgehende Schüsse")
		Add(13928, "Gegrillter Kalmar", "Buff-Food", 6, "+10 Beweglichkeit")
		Add(13444, "Erheblicher Manatrank", "Trank", 6, "Mana-Nachschub in langen Kämpfen")
		Add(20520, "Dunkelrune", "Trank", 4, "Zusätzliches Mana auf eigenem CD")
	else -- MELEE
		Add(13452, "Elixier des Mungos", "Elixier", 3, "+25 Beweglichkeit & +2% Krit")
		Add(9206,  "Elixier der Riesen", "Elixier", 3, "+25 Stärke (Nahkampf-Angriffskraft)")
		Add(12820, "Winterfallfeuerwasser", "Elixier", 4, "+35 Nahkampf-Angriffskraft (20 Min)")
		Add(20452, "Geräucherte Wüstenknödel", "Buff-Food", 6, "+20 Stärke")
		if cls == "WARRIOR" then
			Add(13442, "Mächtiger Wuttrank", "Trank", 6, "Sofortige Wut + 60 Stärke im Execute/Burst")
		end
		if cls ~= "DRUID" then
			Add(12404, "Verdichteter Wetzstein", "Waffe", 4, "+8 Waffenschaden (oder Elementarwetzstein für Krit)")
		end
	end

	-- 2. Raid-Specific Protection & Encounter Consumables
	if raidKey == "mc" then
		Add(13457, "Großer Feuerschutztrank", "Raid-Schutz", 5, "Pflicht bei Ragnaros & Baron Geddon")
		Add(9030,  "Trank der Erholung", "Raid-Schutz", 3, "Entfernt Magie/Fluch/Gift (Lucifron/Gehennas)")
		Add(3387,  "Begrenzter Unverwundbarkeitstrank", "Raid-Schutz", 2, "Notfall-Aggro-Schutz bei Adds")
	elseif raidKey == "onyxia" then
		Add(13457, "Großer Feuerschutztrank", "Raid-Schutz", 3, "Schützt vor Feuerbällen & Tiefem Atem")
		Add(15138, "Umhang aus Onyxienschuppen", "Raid-Schutz", 1, "Reduziert Schattenflamme / Vorbereitung für BWL")
	elseif raidKey == "bwl" then
		Add(15138, "Umhang aus Onyxienschuppen", "Raid-Schutz", 1, "PFLICHT für Schattenflamme (Feuerschwinge bis Nefarian)")
		Add(13457, "Großer Feuerschutztrank", "Raid-Schutz", 6, "Vaelastrasz, Feuerschwinge & Flammenmaul")
		Add(13459, "Großer Schattenschutztrank", "Raid-Schutz", 3, "Nefarian Schattenflamme & Phase 2")
		Add(9030,  "Trank der Erholung", "Raid-Schutz", 4, "Chromaggus Brutgebrechen sofort entfernen")
	elseif raidKey == "zg" then
		Add(13458, "Großer Naturschutztrank", "Raid-Schutz", 3, "Hohepriester Venoxis & Hakkar Giftwolken")
		Add(5634,  "Trank der freien Aktion", "Raid-Schutz", 2, "Verhindert Betäubung bei Mandokir/Trash")
	elseif raidKey == "aq20" then
		Add(13458, "Großer Naturschutztrank", "Raid-Schutz", 3, "Buru & Ayamiss Gift-Schaden")
		Add(13461, "Großer Arkanschutztrank", "Raid-Schutz", 2, "Moam & Ossirian Arkanschaden")
	elseif raidKey == "aq40" then
		Add(13458, "Großer Naturschutztrank", "Raid-Schutz", 8, "Pflicht für Prinzessin Huhuran & Viscidus!")
		Add(13459, "Großer Schattenschutztrank", "Raid-Schutz", 4, "Zwillingsimperatoren & C'Thun")
		Add(3387,  "Begrenzter Unverwundbarkeitstrank", "Raid-Schutz", 5, "Lebensretter bei Sartura, Fankriss & Trash")
		Add(9030,  "Trank der Erholung", "Raid-Schutz", 4, "Entfernt Gift/Krankheit bei Viscidus & Huhuran")
	elseif raidKey == "naxx" then
		Add(13456, "Großer Frostschutztrank", "Raid-Schutz", 8, "Pflicht für Sapphiron & Kel'Thuzad!")
		Add(13459, "Großer Schattenschutztrank", "Raid-Schutz", 6, "Pflicht für Loatheb & Vier Reiter!")
		Add(13458, "Großer Naturschutztrank", "Raid-Schutz", 4, "Heigan & Maexxna Gift-Salve")
		if role == "CASTER" or role == "HEALER" then
			Add(23123, "Gesegnetes Zauberöl", "Waffe", 3, "+60 Zaubermacht gegen Untote (Naxxramas BiS!)")
		elseif role ~= "HUNTER" and cls ~= "DRUID" then
			Add(23122, "Geweihter Wetzstein", "Waffe", 4, "+100 Angriffskraft gegen Untote (Naxxramas BiS!)")
		end
		Add(3387,  "Begrenzter Unverwundbarkeitstrank", "Raid-Schutz", 5, "Notfallschutz bei Patchwerk, Anub & Trash")
	end

	return {
		raidKey = raidKey,
		raidTitle = meta.title,
		raidTip = meta.tip,
		cls = cls,
		specKey = specKey,
		specLabel = specLabel,
		role = role,
		roleLabel = roleLabel,
		items = list,
	}
end

-- ============================================================================
-- EMBEDDABLE GUILD MARKETPLACE RENDERER (GuildTradeCenter Split-Pane Style)
-- ============================================================================
function PluribusRaidCommand:RenderExchangeInto(parent, width, height, onRefresh)
	local UI = _G.PluribusUIFramework
	if not UI or not parent then return end
	if not self.initialized then self:Initialize() end
	local w = math.max(600, math.floor(width or 720))
	local h = math.max(360, math.floor(height or 410))
	local refresh = onRefresh or function() self:RefreshWindow() end
	local me = GetShortPlayerName()

	-- Row 1: GTC Top Search & Action Bar
	local topBar = UI:CreateCard(parent, w, 38)
	topBar:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -2)

	local sLbl = UI:CreateLabel(topBar, "Suche:", 0.78, 0.86, 0.94, "GameFontHighlightSmall")
	sLbl:SetPoint("LEFT", topBar, "LEFT", 10, 0)

	local searchBox = UI:CreateInputBox(topBar, 170, 22)
	searchBox:SetPoint("LEFT", sLbl, "RIGHT", 6, 0)
	searchBox:SetText(self.exchangeSearch or "")
	searchBox:SetScript("OnEnterPressed", function(sb)
		sb:ClearFocus()
		PluribusRaidCommand.exchangeSearch = sb:GetText() or ""
		refresh()
	end)

	local goBtn = UI:CreateButton(topBar, "Finden", 54, 22, function()
		PluribusRaidCommand.exchangeSearch = searchBox:GetText() or ""
		refresh()
	end)
	goBtn:SetPoint("LEFT", searchBox, "RIGHT", 4, 0)

	-- Type Filter Pills (ALL | WTS | WTB | CRAFT | FREE)
	local prevF = goBtn
	local typeDefs = {
		{ k = "ALL",   l = "Alle",  w = 42 },
		{ k = "WTS",   l = "WTS",   w = 42 },
		{ k = "WTB",   l = "WTB",   w = 42 },
		{ k = "CRAFT", l = "CRAFT", w = 52 },
		{ k = "FREE",  l = "FREE",  w = 44 },
	}
	for idx, td in ipairs(typeDefs) do
		local tb = UI:CreateButton(topBar, td.l, td.w, 22, function()
			PluribusRaidCommand.exchangeFilter = td.k
			refresh()
		end, self.exchangeFilter == td.k)
		tb:SetPoint("LEFT", prevF, "RIGHT", idx == 1 and 8 or 3, 0)
		prevF = tb
	end

	local newBtn = UI:CreateButton(topBar, self.exchangeShowForm and "Formular zu" or "+ Angebot", 88, 22, function()
		PluribusRaidCommand.exchangeShowForm = not PluribusRaidCommand.exchangeShowForm
		refresh()
	end, not self.exchangeShowForm)
	newBtn:SetPoint("RIGHT", topBar, "RIGHT", -8, 0)

	local syncBtn = UI:CreateButton(topBar, "Sync", 46, 22, function()
		PluribusRaidCommand:RequestExchangeSync()
		UI:ShowNotification("|cff38bdf8Gilden-Marktplatz Sync angefragt...|r", 2.2)
	end)
	syncBtn:SetPoint("RIGHT", newBtn, "LEFT", -4, 0)

	local bodyTopY = -44
	local bodyH = h - 46

	-- Optional Collapsible "Neues Angebot" Composer Drawer (with 1-Click Bag Item Picker!)
	if self.exchangeShowForm then
		local draft = self.exchangeDraft
		local formH = 98
		local form = UI:CreateCard(parent, w, formH)
		form:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, bodyTopY)
		bodyTopY = bodyTopY - (formH + 6)
		bodyH = bodyH - (formH + 6)

		-- Row 1 inside composer: Bag Picker + Item Box + Qty + Price + Publish
		local pickBtn = UI:CreateButton(form, "Aus Tasche wählen", 122, 22, function(btnSelf)
			PluribusRaidCommand:OpenBagItemPicker(btnSelf, false, function(it)
				draft.itemID = it.itemID
				draft.itemLink = it.itemLink
				draft.itemText = it.name or ""
				draft.qty = tostring(it.count or 1)
				draft.category = DetectItemCategory(it.itemID, draft.kind)
				local ah = _G.PluribusHiveAuction and _G.PluribusHiveAuction.GetPrice and _G.PluribusHiveAuction:GetPrice(it.itemID)
				if ah and ah.copper and ah.copper > 0 and draft.kind ~= "FREE" then
					local g = math.floor(ah.copper / 10000)
					local s = math.floor((ah.copper % 10000) / 100)
					draft.priceText = g > 0 and (s > 0 and (g .. "g " .. s .. "s") or (g .. "g")) or (s .. "s")
				end
				refresh()
			end)
		end, true)
		pickBtn:SetPoint("TOPLEFT", form, "TOPLEFT", 8, -8)

		local itemBox = UI:CreateInputBox(form, 188, 22, nil, {
			mode = "item",
			onItemPicked = function(iid, ilink, iname)
				draft.itemID = iid
				draft.itemLink = ilink
				draft.itemText = iname or ""
			end,
		})
		itemBox:SetPoint("LEFT", pickBtn, "RIGHT", 6, 0)
		itemBox:SetText(draft.itemText or "")
		itemBox:HookScript("OnEditFocusGained", function(eb) PluribusRaidCommand._activeItemInput = { box = eb, draft = draft, onUpdate = refresh } end)
		itemBox:HookScript("OnTextChanged", function(eb) draft.itemText = eb:GetText() or "" end)

		local qLbl = UI:CreateLabel(form, "Anz:", 0.74, 0.82, 0.90, "GameFontHighlightSmall")
		qLbl:SetPoint("LEFT", itemBox, "RIGHT", 6, 0)
		local qtyBox = UI:CreateInputBox(form, 38, 22)
		qtyBox:SetPoint("LEFT", qLbl, "RIGHT", 4, 0)
		qtyBox:SetText(draft.qty or "1")
		qtyBox:SetScript("OnTextChanged", function(eb) draft.qty = eb:GetText() or "1" end)

		local pLbl = UI:CreateLabel(form, "Preis:", 0.74, 0.82, 0.90, "GameFontHighlightSmall")
		pLbl:SetPoint("LEFT", qtyBox, "RIGHT", 6, 0)
		local priceBox = UI:CreateInputBox(form, 78, 22)
		priceBox:SetPoint("LEFT", pLbl, "RIGHT", 4, 0)
		priceBox:SetText(draft.kind == "FREE" and "Gratis" or (draft.priceText or "VB"))
		priceBox:SetScript("OnTextChanged", function(eb) draft.priceText = eb:GetText() or "" end)

		local postBtn = UI:CreateButton(form, "Einstellen", 82, 22, function()
			local ok = PluribusRaidCommand:PostExchangeOrder(
				draft.kind,
				itemBox:GetText(),
				qtyBox:GetText(),
				priceBox:GetText(),
				draft.note,
				draft.category,
				draft.itemID,
				draft.itemLink
			)
			if ok then
				draft.itemID, draft.itemLink, draft.itemText, draft.qty, draft.note = nil, nil, "", "1", ""
				PluribusRaidCommand.exchangeShowForm = false
				UI:ShowNotification("|cff4ade80Angebot im Gilden-Marktplatz veröffentlicht & synchronisiert!|r", 2.5)
				refresh()
			else
				UI:ShowNotification("|cfff87171Bitte Item aus Tasche wählen oder Namen eingeben.|r", 2.4)
			end
		end, true)
		postBtn:SetPoint("RIGHT", form, "RIGHT", -8, 27)

		-- Row 2 inside composer: Type pills + Category selector
		local tx = 8
		for _, k in ipairs({ "WTS", "WTB", "CRAFT", "FREE" }) do
			local kb = UI:CreateButton(form, k, 52, 20, function()
				draft.kind = k
				if k == "FREE" then draft.priceText = "Gratis"
				elseif draft.priceText == "Gratis" then draft.priceText = "VB" end
				refresh()
			end, draft.kind == k)
			kb:SetPoint("TOPLEFT", form, "TOPLEFT", tx, -38)
			tx = tx + 56
		end

		local catX = tx + 8
		for _, cd in ipairs({
			{ k = "MATS", l = "Mats", w = 48 },
			{ k = "CONSUMABLES", l = "Verbrauch", w = 72 },
			{ k = "GEAR", l = "Gear", w = 46 },
			{ k = "RECIPES", l = "Rezepte", w = 62 },
			{ k = "SERVICE", l = "Dienst", w = 54 },
		}) do
			local cb = UI:CreateButton(form, cd.l, cd.w, 20, function()
				draft.category = cd.k
				refresh()
			end, draft.category == cd.k)
			cb:SetPoint("TOPLEFT", form, "TOPLEFT", catX, -38)
			catX = catX + cd.w + 4
		end

		-- Row 3 inside composer: Note + Shift-Click tip
		local nLbl = UI:CreateLabel(form, "Notiz:", 0.74, 0.82, 0.90, "GameFontHighlightSmall")
		nLbl:SetPoint("BOTTOMLEFT", form, "BOTTOMLEFT", 10, 11)
		local noteBox = UI:CreateInputBox(form, 340, 20)
		noteBox:SetPoint("LEFT", nLbl, "RIGHT", 6, 0)
		noteBox:SetText(draft.note or "")
		noteBox:SetScript("OnTextChanged", function(eb) draft.note = eb:GetText() or "" end)

		local tipLbl = UI:CreateLabel(form, "|cff94a3b8Tipp: Shift-Klick auf Items oder 'Aus Tasche wählen'|r", 1, 1, 1, "GameFontHighlightSmall")
		tipLbl:SetPoint("RIGHT", form, "RIGHT", -10, -28)
	end

	-- Compute counts per category & filtered/sorted listings
	local allPosts = self.config.exchangePosts or {}
	local catCounts = { ALL = 0, MATS = 0, CONSUMABLES = 0, GEAR = 0, RECIPES = 0, SERVICE = 0, MINE = 0 }
	for _, post in ipairs(allPosts) do
		local cKey = post.category or DetectItemCategory(post.itemID, post.kind)
		catCounts.ALL = catCounts.ALL + 1
		catCounts[cKey] = (catCounts[cKey] or 0) + 1
		if post.author == me then catCounts.MINE = catCounts.MINE + 1 end
	end

	-- Left Category Sidebar (GTC style: 146px)
	local sideW = 146
	local sideCard = UI:CreateCard(parent, sideW, bodyH)
	sideCard:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, bodyTopY)

	local cHdr = UI:CreateLabel(sideCard, "|cff38bdf8Kategorien|r", 1, 1, 1, "GameFontNormalSmall")
	cHdr:SetPoint("TOPLEFT", sideCard, "TOPLEFT", 10, -8)

	local cy = -28
	for _, cat in ipairs(GEX_CATEGORIES) do
		local cnt = catCounts[cat.key] or 0
		local lbl = string.format("%s (%d)", cat.label, cnt)
		local cb = UI:CreateButton(sideCard, lbl, sideW - 14, 24, function()
			PluribusRaidCommand.exchangeCategory = cat.key
			refresh()
		end, self.exchangeCategory == cat.key)
		cb:SetPoint("TOPLEFT", sideCard, "TOPLEFT", 7, cy)
		cy = cy - 28
	end

	-- Sort controls at bottom of sidebar
	local sortHdr = UI:CreateLabel(sideCard, "|cff94a3b8Sortierung:|r", 1, 1, 1, "GameFontHighlightSmall")
	sortHdr:SetPoint("BOTTOMLEFT", sideCard, "BOTTOMLEFT", 10, 62)
	local sDefs = { { k = "recent", l = "Neueste" }, { k = "price", l = "Preis" }, { k = "name", l = "Name" } }
	for i, sd in ipairs(sDefs) do
		local sb = UI:CreateButton(sideCard, sd.l, sideW - 14, 18, function()
			PluribusRaidCommand.exchangeSort = sd.k
			refresh()
		end, self.exchangeSort == sd.k)
		sb:SetPoint("BOTTOMLEFT", sideCard, "BOTTOMLEFT", 7, 42 - (i - 1) * 20)
	end

	-- Right Listings Browser Card
	local listW = w - sideW - 6
	local listCard = UI:CreateCard(parent, listW, bodyH)
	listCard:SetPoint("TOPLEFT", sideCard, "TOPRIGHT", 6, 0)

	local q = (self.exchangeSearch or ""):lower():match("^%s*(.-)%s*$")
	local filtered = {}
	for _, post in ipairs(allPosts) do
		local cKey = post.category or DetectItemCategory(post.itemID, post.kind)
		local okType = (self.exchangeFilter == "ALL") or (post.kind == self.exchangeFilter)
		local okCat = (self.exchangeCategory == "ALL")
			or (self.exchangeCategory == "MINE" and post.author == me)
			or (cKey == self.exchangeCategory)
		local okQ = true
		if q ~= "" then
			local hay = (tostring(post.itemText) .. " " .. tostring(post.author) .. " " .. tostring(post.note) .. " " .. tostring(post.kind)):lower()
			okQ = hay:find(q, 1, true) ~= nil
		end
		if okType and okCat and okQ then
			table.insert(filtered, post)
		end
	end

	table.sort(filtered, function(a, b)
		if self.exchangeSort == "price" then
			return (a.priceCopper or ParsePriceToCopper(a.priceText)) < (b.priceCopper or ParsePriceToCopper(b.priceText))
		elseif self.exchangeSort == "name" then
			return tostring(a.itemText or "") < tostring(b.itemText or "")
		else
			return (a.ts or 0) > (b.ts or 0)
		end
	end)

	local listHdr = UI:CreateLabel(listCard, string.format("|cfffbbf24%s|r  |cff94a3b8(%d Angebote)|r", GetCategoryLabel(self.exchangeCategory), #filtered), 1, 1, 1, "GameFontHighlightSmall")
	listHdr:SetPoint("TOPLEFT", listCard, "TOPLEFT", 10, -8)

	local scroll = UI:CreateScrollFrame(listCard, "PluribusGTCExchangeScroll", listW - 14, bodyH - 34)
	scroll:SetPoint("TOPLEFT", listCard, "TOPLEFT", 7, -26)
	local sc = scroll.content
	local sy = -2
	local rowW = listW - 38

	for idx, post in ipairs(filtered) do
		local row = UI:CreateListRow(sc, rowW, 42, idx)
		row:SetPoint("TOPLEFT", sc, "TOPLEFT", 0, sy)

		local iQuality = 1
		local resolvedLink = post.itemLink
		if post.itemID and post.itemID > 0 and _G.PluribusUtils then
			local _, lk, ql = _G.PluribusUtils:GetItemInfo(post.itemID)
			if ql then iQuality = ql end
			if lk then resolvedLink = lk end
		end

		local slot = UI:CreateItemSlot(row, 32, {
			itemID = (post.itemID and post.itemID > 0) and post.itemID or nil,
			link = resolvedLink,
			quality = iQuality,
			count = (post.qty or 1) > 1 and post.qty or nil,
		})
		slot:SetPoint("LEFT", row, "LEFT", 6, 0)

		local kCol = post.kind == "FREE" and "|cff4ade80"
			or (post.kind == "WTB" and "|cfffbbf24"
			or (post.kind == "CRAFT" and "|cffa855f7" or "|cff38bdf8"))
		local qCol = (_G.PluribusUtils and _G.PluribusUtils.GetQualityColor and post.itemID and post.itemID > 0)
			and _G.PluribusUtils:GetQualityColor(iQuality) or "|cffffffff"

		local titleLine = string.format("%s[%s]|r %s%s|r |cff94a3b8x%d|r", kCol, post.kind, qCol, tostring(post.itemText or "?"):sub(1, 30), post.qty or 1)
		local l1 = UI:CreateLabel(row, titleLine, 1, 1, 1, "GameFontHighlightSmall")
		l1:SetPoint("TOPLEFT", slot, "TOPRIGHT", 8, -2)
		l1:SetWidth(rowW - 210)
		if l1.SetWordWrap then l1:SetWordWrap(false) end

		local _, _, _, aHex = UI:GetClassColor(post.authorClass or LookupMemberClass(post.author))
		local age = FormatRelativeAge(post.ts)
		local notePart = (post.note and post.note ~= "") and (" · " .. post.note:sub(1, 28)) or ""
		local subLine = string.format("%s%s|r |cff94a3b8%s%s|r", aHex or "|cffffffff", post.author or "?", age, notePart)
		local l2 = UI:CreateLabel(row, subLine, 1, 1, 1, "GameFontHighlightSmall")
		l2:SetPoint("BOTTOMLEFT", slot, "BOTTOMRIGHT", 8, 2)
		l2:SetWidth(rowW - 210)
		if l2.SetWordWrap then l2:SetWordWrap(false) end

		local isOwn = (post.author == me)
		local priceCol = post.kind == "FREE" and "|cff4ade80" or "|cffffd700"
		local pLbl = UI:CreateLabel(row, priceCol .. tostring(post.priceText or "VB") .. "|r", 1, 1, 1, "GameFontNormalSmall")

		if isOwn then
			local delBtn = UI:CreateButton(row, "Verkauft / X", 84, 22, function()
				PluribusRaidCommand:RemoveExchangePost(post.id, true)
				UI:ShowNotification("|cff94a3b8Angebot entfernt & an Gilde gemeldet.|r", 2.0)
				refresh()
			end)
			delBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)
			pLbl:SetPoint("RIGHT", delBtn, "LEFT", -10, 0)
		else
			local mailBtn = UI:CreateButton(row, "Post", 44, 22, function()
				if _G.PluribusHiveMail and _G.PluribusHiveMail.OpenComposer then
					local subj = string.format("[Gilden-Markt] %s %dx %s", post.kind, post.qty or 1, post.itemText)
					local bodyTxt = string.format("Hallo %s, ich interessiere mich für dein Angebot (%dx %s für %s).", post.author, post.qty or 1, post.itemText, post.priceText or "VB")
					_G.PluribusHiveMail:OpenComposer(post.author, subj, bodyTxt, (post.itemID and post.itemID > 0) and { itemID = post.itemID } or nil)
				end
			end)
			mailBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)

			local wBtn = UI:CreateButton(row, "Flüstern", 62, 22, function()
				if SendChatMessage and not (InCombatLockdown and InCombatLockdown()) then
					pcall(SendChatMessage, string.format("[Gilden-Markt] Hallo! Interesse an: [%s] %dx %s (%s)", post.kind, post.qty or 1, post.itemText, post.priceText or "VB"), "WHISPER", nil, post.author)
					UI:ShowNotification("|cff4ade80Nachricht an " .. post.author .. " gesendet.|r", 2.0)
				end
			end, true)
			wBtn:SetPoint("RIGHT", mailBtn, "LEFT", -4, 0)
			pLbl:SetPoint("RIGHT", wBtn, "LEFT", -10, 0)
		end

		sy = sy - 44
	end

	if #filtered == 0 then
		local empty = UI:CreateLabel(sc, "Keine passenden Angebote gefunden.\nKlicke oben auf '+ Angebot' (mit 1-Klick Taschen-Auswahl) oder 'Sync' um Angebote von Online-Gildenmitgliedern zu laden!", 0.68, 0.78, 0.88)
		empty:SetPoint("TOPLEFT", sc, "TOPLEFT", 10, -14)
		empty:SetWidth(rowW - 20)
	end
	sc:SetHeight(math.max(bodyH - 42, math.abs(sy) + 12))
end

-- ============================================================================
-- EMBEDDABLE CORELOOTMANAGER (CLM) UNIFIED 3-SUBVIEW COCKPIT
-- ============================================================================
function PluribusRaidCommand:RenderCLMInto(parent, width, height, onRefresh)
	local UI = _G.PluribusUIFramework
	if not UI or not parent then return end
	if not self.initialized then self:Initialize() end
	local w = math.max(600, math.floor(width or 720))
	local h = math.max(360, math.floor(height or 410))
	local refresh = onRefresh or function() self:RefreshWindow() end

	-- Top CLM Navigation & Quick Raid Awards Bar
	local navBar = UI:CreateCard(parent, w, 38)
	navBar:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -2)

	local subTabs = {
		{ id = "roster",  label = "Raid & DKP",       w = 96 },
		{ id = "auction", label = self.activeAuction and "|cff4ade80Auktion (AKTIV)|r" or "Loot-Auktion", w = 114 },
		{ id = "standby", label = "Standby & Verlauf", w = 128 },
	}
	local sx = 8
	for _, st in ipairs(subTabs) do
		local b = UI:CreateButton(navBar, st.label, st.w, 24, function()
			PluribusRaidCommand.clmSubTab = st.id
			refresh()
		end, self.clmSubTab == st.id)
		b:SetPoint("LEFT", navBar, "LEFT", sx, 0)
		sx = sx + st.w + 4
	end

	local offBtn = UI:CreateButton(navBar, "Audit-Log", 72, 24, function()
		if _G.PluribusOfficerDashboard then
			_G.PluribusOfficerDashboard:OpenTransactionHistory("", "ALL")
		end
	end)
	offBtn:SetPoint("RIGHT", navBar, "RIGHT", -8, 0)

	local onTimeBtn = UI:CreateButton(navBar, "On-Time +" .. (self.config.clmOnTimeBonus or 10), 92, 24, function()
		PluribusRaidCommand:AwardRaidPoints(PluribusRaidCommand.config.clmOnTimeBonus or 10, "On-Time Bonus")
		refresh()
	end)
	onTimeBtn:SetPoint("RIGHT", offBtn, "LEFT", -4, 0)

	local bossBtn = UI:CreateButton(navBar, "Boss-Kill +" .. (self.config.clmBossBonus or 15), 104, 24, function()
		PluribusRaidCommand:AwardRaidPoints(PluribusRaidCommand.config.clmBossBonus or 15, "Boss Kill")
		refresh()
	end, true)
	bossBtn:SetPoint("RIGHT", onTimeBtn, "LEFT", -4, 0)

	local bodyY = -44
	local bodyH = h - 46

	-- ------------------------------------------------------------------------
	-- CLM SUBVIEW 1: LIVE RAID & STANDBY DKP ROSTER + INLINE +/- & BONUS BAR
	-- ------------------------------------------------------------------------
	if self.clmSubTab == "roster" then
		local bonusBar = UI:CreateCard(parent, w, 36)
		bonusBar:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, bodyY)

		local bLbl = UI:CreateLabel(bonusBar, "|cff38bdf8Raid-Bonus (inkl. Standby):|r", 1, 1, 1, "GameFontHighlightSmall")
		bLbl:SetPoint("LEFT", bonusBar, "LEFT", 10, 0)

		local ptsBox = UI:CreateInputBox(bonusBar, 48, 22)
		ptsBox:SetPoint("LEFT", bLbl, "RIGHT", 6, 0)
		ptsBox:SetText(self.clmCustomAwardPts or "15")
		ptsBox:SetScript("OnTextChanged", function(eb) PluribusRaidCommand.clmCustomAwardPts = eb:GetText() or "15" end)

		local rLbl = UI:CreateLabel(bonusBar, "Grund:", 0.76, 0.84, 0.92, "GameFontHighlightSmall")
		rLbl:SetPoint("LEFT", ptsBox, "RIGHT", 8, 0)
		local rBox = UI:CreateInputBox(bonusBar, 190, 22)
		rBox:SetPoint("LEFT", rLbl, "RIGHT", 6, 0)
		rBox:SetText(self.clmCustomAwardReason or "Boss Kill")
		rBox:SetScript("OnTextChanged", function(eb) PluribusRaidCommand.clmCustomAwardReason = eb:GetText() or "" end)

		local giveBtn = UI:CreateButton(bonusBar, "An Raid vergeben", 118, 22, function()
			local pts = tonumber(ptsBox:GetText()) or 0
			if pts ~= 0 then
				PluribusRaidCommand:AwardRaidPoints(pts, rBox:GetText() ~= "" and rBox:GetText() or "Raid Bonus")
				refresh()
			end
		end, true)
		giveBtn:SetPoint("RIGHT", bonusBar, "RIGHT", -8, 0)

		local roster = self:GetCurrentGroupRoster()
		local listCard = UI:CreateCard(parent, w, bodyH - 42)
		listCard:SetPoint("TOPLEFT", bonusBar, "BOTTOMLEFT", 0, -6)

		local sbCount = 0
		for _ in pairs(self.config.clmStandby or {}) do sbCount = sbCount + 1 end
		local hdr = UI:CreateLabel(listCard, string.format("|cfffbbf24CLM Raid- & Gilden-DKP Tabelle|r  |cff94a3b8(%d Spieler · %d auf Standby-Bank · Direkte Synchronisation mit Officer Dashboard)|r", #roster, sbCount), 1, 1, 1, "GameFontHighlightSmall")
		hdr:SetPoint("TOPLEFT", listCard, "TOPLEFT", 10, -8)

		local scroll = UI:CreateScrollFrame(listCard, "PluribusCLMRosterScroll", w - 14, bodyH - 76)
		scroll:SetPoint("TOPLEFT", listCard, "TOPLEFT", 7, -26)
		local sc = scroll.content
		local sy = -2
		local rowW = w - 38

		for idx, m in ipairs(roster) do
			local row = UI:CreateListRow(sc, rowW, 28, idx)
			row:SetPoint("TOPLEFT", sc, "TOPLEFT", 0, sy)

			local ic = UI:CreateClassIcon(row, m.class, 18)
			ic:SetPoint("LEFT", row, "LEFT", 6, 0)

			local _, _, _, hex = UI:GetClassColor(m.class)
			local tag = m.status == "RAID" and "|cff4ade80[Raid]|r"
				or (m.status == "STANDBY" and "|cfffbbf24[Standby]|r"
				or (m.status == "PARTY" and "|cff38bdf8[Gruppe]|r"
				or (m.status == "SOLO" and "|cff38bdf8[Du]|r" or "|cff94a3b8[Gilde]|r")))

			local nLbl = UI:CreateLabel(row, string.format("%s%s|r  %s", hex or "|cffffffff", m.name, tag), 1, 1, 1, "GameFontHighlightSmall")
			nLbl:SetPoint("LEFT", ic, "RIGHT", 6, 0)
			nLbl:SetWidth(210)
			if nLbl.SetWordWrap then nLbl:SetWordWrap(false) end

			local dkpCol = (m.dkp or 0) > 0 and "|cff4ade80" or "|cff94a3b8"
			local dLbl = UI:CreateLabel(row, string.format("%s%d DKP|r  |cff94a3b8(PR %.2f)|r", dkpCol, m.dkp or 0, m.prio or 0), 1, 1, 1, "GameFontHighlightSmall")
			dLbl:SetPoint("LEFT", nLbl, "RIGHT", 8, 0)

			local lootBtn = UI:CreateButton(row, "Loot ->", 58, 20, function()
				PluribusRaidCommand.clmAuctionDraft.directTarget = m.name
				PluribusRaidCommand.clmSubTab = "auction"
				refresh()
			end)
			lootBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)

			local p10Btn = UI:CreateButton(row, "+10", 36, 20, function()
				if _G.PluribusOfficerDashboard then
					_G.PluribusOfficerDashboard:AdjustPlayerDKP(m.name, 10, "CLM Quick +10")
					refresh()
				end
			end, true)
			p10Btn:SetPoint("RIGHT", lootBtn, "LEFT", -4, 0)

			local m10Btn = UI:CreateButton(row, "-10", 36, 20, function()
				if _G.PluribusOfficerDashboard then
					_G.PluribusOfficerDashboard:AdjustPlayerDKP(m.name, -10, "CLM Quick -10")
					refresh()
				end
			end)
			m10Btn:SetPoint("RIGHT", p10Btn, "LEFT", -4, 0)

			sy = sy - 30
		end
		sc:SetHeight(math.max(bodyH - 84, math.abs(sy) + 12))

	-- ------------------------------------------------------------------------
	-- CLM SUBVIEW 2: LIVE LOOT AUCTION & 1-CLICK DIRECT AWARD
	-- ------------------------------------------------------------------------
	elseif self.clmSubTab == "auction" then
		local draft = self.clmAuctionDraft
		local topH = 98
		local topCard = UI:CreateCard(parent, w, topH)
		topCard:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, bodyY)

		local pickBtn = UI:CreateButton(topCard, "Aus Loot / Tasche", 122, 22, function(btnSelf)
			PluribusRaidCommand:OpenBagItemPicker(btnSelf, true, function(it)
				draft.itemID = it.itemID
				draft.itemLink = it.itemLink
				draft.itemText = it.name or ""
				refresh()
			end)
		end, true)
		pickBtn:SetPoint("TOPLEFT", topCard, "TOPLEFT", 8, -8)

		local itemBox = UI:CreateInputBox(topCard, 210, 22, nil, {
			mode = "item",
			onItemPicked = function(iid, ilink, iname)
				draft.itemID = iid
				draft.itemLink = ilink
				draft.itemText = iname or ""
			end,
		})
		itemBox:SetPoint("LEFT", pickBtn, "RIGHT", 6, 0)
		itemBox:SetText(draft.itemText or "")
		itemBox:HookScript("OnEditFocusGained", function(eb) PluribusRaidCommand._activeItemInput = { box = eb, draft = draft, onUpdate = refresh } end)
		itemBox:HookScript("OnTextChanged", function(eb) draft.itemText = eb:GetText() or "" end)

		local mLbl = UI:CreateLabel(topCard, "Min-DKP:", 0.76, 0.84, 0.92, "GameFontHighlightSmall")
		mLbl:SetPoint("LEFT", itemBox, "RIGHT", 8, 0)
		local minBox = UI:CreateInputBox(topCard, 46, 22, nil, false)
		minBox:SetPoint("LEFT", mLbl, "RIGHT", 4, 0)
		minBox:SetText(draft.minBid or "10")
		minBox:SetScript("OnTextChanged", function(eb) draft.minBid = eb:GetText() or "10" end)

		local startBtn = UI:CreateButton(topCard, self.activeAuction and "Auktion abbrechen" or "Auktion starten", 122, 22, function()
			if PluribusRaidCommand.activeAuction then
				PluribusRaidCommand:CancelCLMAuction()
			else
				PluribusRaidCommand:StartCLMAuction(itemBox:GetText(), draft.itemID, draft.itemLink, minBox:GetText(), draft.duration or 45)
				-- Remove matching item from queue once auction starts
				if PluribusRaidCommand.RemoveQueuedItemByName then
					PluribusRaidCommand:RemoveQueuedItemByName(itemBox:GetText(), draft.itemID)
				end
			end
			refresh()
		end, not self.activeAuction)
		startBtn:SetPoint("RIGHT", topCard, "RIGHT", -8, 28)

		-- Row 2: Direct 1-Click Award (with Player Autocomplete!)
		local dLbl = UI:CreateLabel(topCard, "|cfffbbf24Direkt-Vergabe:|r", 1, 1, 1, "GameFontHighlightSmall")
		dLbl:SetPoint("TOPLEFT", topCard, "TOPLEFT", 10, -40)

		local targetName = (draft.directTarget and draft.directTarget ~= "") and draft.directTarget or GetShortPlayerName()
		local playerBox = UI:CreateInputBox(topCard, 148, 22, nil, {
			mode = "player",
			onPlayerPicked = function(pName)
				draft.directTarget = pName
			end,
		})
		playerBox:SetPoint("TOPLEFT", topCard, "TOPLEFT", 10, -64)
		playerBox:SetText(targetName)
		playerBox:HookScript("OnTextChanged", function(eb)
			local t = eb:GetText() or ""
			if t ~= "" then draft.directTarget = t end
		end)

		local cLbl = UI:CreateLabel(topCard, "DKP:", 0.76, 0.84, 0.92, "GameFontHighlightSmall")
		cLbl:SetPoint("LEFT", playerBox, "RIGHT", 8, 0)
		local costBox = UI:CreateInputBox(topCard, 52, 22, nil, false)
		costBox:SetPoint("LEFT", cLbl, "RIGHT", 4, 0)
		costBox:SetText(draft.directCost or "20")
		costBox:SetScript("OnTextChanged", function(eb) draft.directCost = eb:GetText() or "0" end)

		local awardDirectBtn = UI:CreateButton(topCard, "Direkt vergeben", 118, 22, function()
			local iTxt = itemBox:GetText() or ""
			if iTxt == "" then
				UI:ShowNotification("|cfff87171Bitte wähle oben zuerst ein Item aus.|r", 2.2)
				return
			end
			PluribusRaidCommand:AwardCLMLoot(targetName, tonumber(costBox:GetText()) or 0, iTxt, draft.itemID, draft.itemLink, "CLM Direkt-Vergabe")
			draft.itemID, draft.itemLink, draft.itemText = nil, nil, ""
			refresh()
		end, true)
		awardDirectBtn:SetPoint("LEFT", costBox, "RIGHT", 8, 0)

		if self.activeAuction then
			local popupBtn = UI:CreateButton(topCard, "Bieter-Fenster", 102, 22, function()
				PluribusRaidCommand:ShowCLMBidPopup(PluribusRaidCommand.activeAuction)
			end)
			popupBtn:SetPoint("RIGHT", topCard, "RIGHT", -8, -24)
		end

		-- Bottom: Live Bids Table (when auction active) OR Quick Raider Selection Grid
		local botH = bodyH - topH - 6
		local botCard = UI:CreateCard(parent, w, botH)
		botCard:SetPoint("TOPLEFT", topCard, "BOTTOMLEFT", 0, -6)

		if self.activeAuction then
			local auc = self.activeAuction
			local rem = math.max(0, (auc.endsAt or 0) - time())
			local bHdr = UI:CreateLabel(botCard, string.format("|cff4ade80Laufende Auktion:|r |cffa335ee%s|r  |cff94a3b8(Min %d DKP · noch %ds)|r", auc.itemText, auc.minBid or 0, rem), 1, 1, 1, "GameFontHighlightSmall")
			bHdr:SetPoint("TOPLEFT", botCard, "TOPLEFT", 10, -8)

			local bids = {}
			for _, b in pairs(auc.bids or {}) do table.insert(bids, b) end
			table.sort(bids, function(a, b)
				if (a.amount or -1) ~= (b.amount or -1) then return (a.amount or -1) > (b.amount or -1) end
				return (a.dkp or 0) > (b.dkp or 0)
			end)

			local scroll = UI:CreateScrollFrame(botCard, "PluribusCLMBidsScroll", w - 14, botH - 34)
			scroll:SetPoint("TOPLEFT", botCard, "TOPLEFT", 7, -26)
			local sc = scroll.content
			local sy = -2
			local rowW = w - 38

			for idx, b in ipairs(bids) do
				local row = UI:CreateListRow(sc, rowW, 28, idx)
				row:SetPoint("TOPLEFT", sc, "TOPLEFT", 0, sy)
				local ic = UI:CreateClassIcon(row, b.class, 18)
				ic:SetPoint("LEFT", row, "LEFT", 6, 0)
				local _, _, _, hex = UI:GetClassColor(b.class)
				local amtStr = (b.amount or -1) < 0 and "|cff94a3b8Gepasst|r" or string.format("|cff4ade80%d DKP Gebot|r", b.amount)
				local l = UI:CreateLabel(row, string.format("%s%s|r  -  %s  |cff94a3b8(Konto: %d DKP)|r", hex or "|cffffffff", b.player, amtStr, b.dkp or 0), 1, 1, 1, "GameFontHighlightSmall")
				l:SetPoint("LEFT", ic, "RIGHT", 8, 0)

				if (b.amount or -1) >= 0 then
					local winBtn = UI:CreateButton(row, "Zuschlagen", 86, 20, function()
						PluribusRaidCommand:AwardCLMLoot(b.player, b.amount, auc.itemText, auc.itemID, auc.itemLink, "CLM Auktion")
						draft.itemID, draft.itemLink, draft.itemText = nil, nil, ""
						refresh()
					end, idx == 1)
					winBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)
				end
				sy = sy - 30
			end
			if #bids == 0 then
				local em = UI:CreateLabel(sc, "Warte auf Gebote aus dem Raid... Alle Online-Spieler mit Pluribus haben das Bieter-Fenster erhalten.", 0.72, 0.80, 0.90)
				em:SetPoint("TOPLEFT", sc, "TOPLEFT", 10, -12)
				em:SetWidth(rowW - 20)
			end
			sc:SetHeight(math.max(botH - 42, math.abs(sy) + 12))
		else
			local qList = self.auctionQueue or {}
			local qHdr = UI:CreateLabel(botCard, string.format("|cfffbbf24Auto-Loot Auktions-Queue (%d)|r |cff94a3b8(Gelootete Raid-Items landen automatisch hier):|r", #qList), 1, 1, 1, "GameFontHighlightSmall")
			qHdr:SetPoint("TOPLEFT", botCard, "TOPLEFT", 10, -8)

			if #qList > 0 then
				local clrQBtn = UI:CreateButton(botCard, "Queue leeren", 94, 18, function()
					PluribusRaidCommand.auctionQueue = {}
					PluribusRaidCommand:UpdateAuctionQueueAlertButton()
					refresh()
				end)
				clrQBtn:SetPoint("TOPRIGHT", botCard, "TOPRIGHT", -8, -5)
			end

			local scroll = UI:CreateScrollFrame(botCard, "PluribusCLMQuickAwardScroll", w - 14, botH - 34)
			scroll:SetPoint("TOPLEFT", botCard, "TOPLEFT", 7, -26)
			local sc = scroll.content
			local sy = -2
			local rowW = w - 38

			for qi, qit in ipairs(qList) do
				local row = UI:CreateListRow(sc, rowW, 28, qi)
				row:SetPoint("TOPLEFT", sc, "TOPLEFT", 0, sy)
				local lbl = UI:CreateLabel(row, string.format("%s |cff94a3b8(%s)|r", qit.itemLink or qit.itemName or "Item", qit.source or "Loot"), 1, 1, 1, "GameFontHighlightSmall")
				lbl:SetPoint("LEFT", row, "LEFT", 8, 0)
				lbl:SetWidth(rowW - 190)

				local goBtn = UI:CreateButton(row, "Auktion starten", 104, 20, function()
					draft.itemID = qit.itemID
					draft.itemLink = qit.itemLink
					draft.itemText = qit.itemName or ""
					PluribusRaidCommand:StartCLMAuction(draft.itemText, draft.itemID, draft.itemLink, draft.minBid or "10", draft.duration or 45)
					table.remove(PluribusRaidCommand.auctionQueue, qi)
					PluribusRaidCommand:UpdateAuctionQueueAlertButton()
					refresh()
				end, true)
				goBtn:SetPoint("RIGHT", row, "RIGHT", -32, 0)

				local delBtn = UI:CreateButton(row, "X", 22, 20, function()
					table.remove(PluribusRaidCommand.auctionQueue, qi)
					PluribusRaidCommand:UpdateAuctionQueueAlertButton()
					refresh()
				end)
				delBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)
				sy = sy - 30
			end

			if #qList == 0 then
				local em = UI:CreateLabel(sc, "Keine gelooteten Items in der Queue. Sobald im Raid seltene/epische Beute gelootet wird, erscheint sie hier & außerhalb des Kampfes ein Schnell-Button!", 0.68, 0.78, 0.88, "GameFontHighlightSmall")
				em:SetPoint("TOPLEFT", sc, "TOPLEFT", 8, sy - 4)
				em:SetWidth(rowW - 16)
				sy = sy - 34
			end

			-- Quick Raider Selection Grid below queue
			local rHdr = UI:CreateLabel(sc, "|cff38bdf8Schnellwahl Empfänger (1 Klick setzt Direkt-Vergabe):|r", 1, 1, 1, "GameFontHighlightSmall")
			rHdr:SetPoint("TOPLEFT", sc, "TOPLEFT", 6, sy - 6)
			sy = sy - 24
			local roster = self:GetCurrentGroupRoster()
			local cols = 3
			local cellW = math.floor((w - 50) / cols)
			local startY = sy
			for idx, m in ipairs(roster) do
				local col = (idx - 1) % cols
				local rIdx = math.floor((idx - 1) / cols)
				local _, _, _, hex = UI:GetClassColor(m.class)
				local lbl = string.format("%s%s|r (%d)", hex or "|cffffffff", m.name:sub(1, 13), m.dkp or 0)
				local btn = UI:CreateButton(sc, lbl, cellW - 4, 24, function()
					draft.directTarget = m.name
					refresh()
				end, targetName == m.name)
				btn:SetPoint("TOPLEFT", sc, "TOPLEFT", col * cellW, startY - rIdx * 28)
				sy = startY - (rIdx + 1) * 28
			end
			sc:SetHeight(math.max(botH - 42, math.abs(sy) + 12))
		end

	-- ------------------------------------------------------------------------
	-- CLM SUBVIEW 3: ZERO-TYPING STANDBY BENCH + LIVE LOOT & DKP HISTORY
	-- ------------------------------------------------------------------------
	else
		local topH = math.floor(bodyH * 0.56)
		local halfW = math.floor((w - 6) / 2)

		-- Left: Active Standby Bench
		local sbCard = UI:CreateCard(parent, halfW, topH)
		sbCard:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, bodyY)

		local sNames = {}
		for nm in pairs(self.config.clmStandby or {}) do table.insert(sNames, nm) end
		table.sort(sNames)

		local sbHdr = UI:CreateLabel(sbCard, string.format("|cff4ade80Aktive Standby-Bank (%d)|r", #sNames), 1, 1, 1, "GameFontHighlightSmall")
		sbHdr:SetPoint("TOPLEFT", sbCard, "TOPLEFT", 10, -8)

		local clrBtn = UI:CreateButton(sbCard, "Leeren", 56, 18, function()
			PluribusRaidCommand.config.clmStandby = {}
			PluribusRaidCommand:SaveConfig()
			refresh()
		end)
		clrBtn:SetPoint("TOPRIGHT", sbCard, "TOPRIGHT", -6, -6)

		local tgtBtn = UI:CreateButton(sbCard, "+ Ziel", 52, 18, function()
			if UnitExists and UnitExists("target") and UnitIsPlayer and UnitIsPlayer("target") then
				local nm = (UnitName("target") or ""):gsub("%-.+$", "")
				if nm ~= "" then
					PluribusRaidCommand.config.clmStandby[nm] = time()
					PluribusRaidCommand:SaveConfig()
					refresh()
				end
			else
				UI:ShowNotification("|cfffbbf24Wähle erst einen Spieler als Ziel an oder klicke rechts einen Online-Gildi an.|r", 2.4)
			end
		end, true)
		tgtBtn:SetPoint("RIGHT", clrBtn, "LEFT", -4, 0)

		local sbScroll = UI:CreateScrollFrame(sbCard, "PluribusCLMStandbyLeftScroll", halfW - 14, topH - 34)
		sbScroll:SetPoint("TOPLEFT", sbCard, "TOPLEFT", 7, -26)
		local sy = -2
		for idx, nm in ipairs(sNames) do
			local row = UI:CreateListRow(sbScroll.content, halfW - 38, 24, idx)
			row:SetPoint("TOPLEFT", sbScroll.content, "TOPLEFT", 0, sy)
			local _, _, _, hex = UI:GetClassColor(LookupMemberClass(nm))
			local l = UI:CreateLabel(row, "|cff4ade80[SB]|r " .. (hex or "|cffffffff") .. nm .. "|r", 1, 1, 1, "GameFontHighlightSmall")
			l:SetPoint("LEFT", row, "LEFT", 6, 0)
			local rm = UI:CreateButton(row, "X", 22, 18, function()
				PluribusRaidCommand.config.clmStandby[nm] = nil
				PluribusRaidCommand:SaveConfig()
				refresh()
			end)
			rm:SetPoint("RIGHT", row, "RIGHT", -4, 0)
			sy = sy - 26
		end
		if #sNames == 0 then
			local em = UI:CreateLabel(sbScroll.content, "Standby-Bank leer.\nKlicke rechts auf ein Online-Gildenmitglied um es mit 1 Klick hinzuzufügen!", 0.68, 0.78, 0.88, "GameFontHighlightSmall")
			em:SetPoint("TOPLEFT", sbScroll.content, "TOPLEFT", 6, -8)
			em:SetWidth(halfW - 44)
		end
		sbScroll.content:SetHeight(math.max(topH - 40, math.abs(sy) + 8))

		-- Right: 1-Click Online Guildmates Picker (zero typing!)
		local candCard = UI:CreateCard(parent, w - halfW - 6, topH)
		candCard:SetPoint("TOPLEFT", sbCard, "TOPRIGHT", 6, 0)

		local cands = self:GetStandbyCandidates()
		local cHdr = UI:CreateLabel(candCard, string.format("|cff38bdf8Online Gildis (1-Klick -> Standby: %d)|r", #cands), 1, 1, 1, "GameFontHighlightSmall")
		cHdr:SetPoint("TOPLEFT", candCard, "TOPLEFT", 10, -8)

		local cScroll = UI:CreateScrollFrame(candCard, "PluribusCLMCandsRightScroll", (w - halfW - 6) - 14, topH - 34)
		cScroll:SetPoint("TOPLEFT", candCard, "TOPLEFT", 7, -26)
		local cy = -2
		for idx, c in ipairs(cands) do
			local row = UI:CreateListRow(cScroll.content, (w - halfW - 6) - 38, 24, idx, function()
				PluribusRaidCommand.config.clmStandby[c.name] = time()
				PluribusRaidCommand:SaveConfig()
				refresh()
			end)
			row:SetPoint("TOPLEFT", cScroll.content, "TOPLEFT", 0, cy)
			local _, _, _, hex = UI:GetClassColor(c.class)
			local l = UI:CreateLabel(row, string.format("%s%s|r |cff94a3b8Lv%d|r", hex or "|cffffffff", c.name, c.level or 60), 1, 1, 1, "GameFontHighlightSmall")
			l:SetPoint("LEFT", row, "LEFT", 6, 0)
			local addB = UI:CreateButton(row, "+ Standby", 68, 18, function()
				PluribusRaidCommand.config.clmStandby[c.name] = time()
				PluribusRaidCommand:SaveConfig()
				refresh()
			end, true)
			addB:SetPoint("RIGHT", row, "RIGHT", -4, 0)
			cy = cy - 26
		end
		if #cands == 0 then
			local em = UI:CreateLabel(cScroll.content, "Alle Online-Gildenmitglieder sind bereits im Raid oder auf der Standby-Bank.", 0.68, 0.78, 0.88, "GameFontHighlightSmall")
			em:SetPoint("TOPLEFT", cScroll.content, "TOPLEFT", 6, -8)
			em:SetWidth((w - halfW - 6) - 44)
		end
		cScroll.content:SetHeight(math.max(topH - 40, math.abs(cy) + 8))

		-- Bottom: Recent CLM Loot & DKP History (live from OfficerDashboard)
		local histH = bodyH - topH - 6
		local histCard = UI:CreateCard(parent, w, histH)
		histCard:SetPoint("TOPLEFT", sbCard, "BOTTOMLEFT", 0, -6)

		local txList = (_G.PluribusOfficerDashboard and _G.PluribusOfficerDashboard.GetUnifiedTransactions)
			and _G.PluribusOfficerDashboard:GetUnifiedTransactions({ category = "ALL" }) or {}
		local clmTx = {}
		for _, tx in ipairs(txList) do
			if tx.category == "LOOT" or tx.category == "DKP" then
				table.insert(clmTx, tx)
				if #clmTx >= 25 then break end
			end
		end

		local hHdr = UI:CreateLabel(histCard, string.format("|cfffbbf24Letzter Loot- & DKP-Verlauf (%d Einträge)|r", #clmTx), 1, 1, 1, "GameFontHighlightSmall")
		hHdr:SetPoint("TOPLEFT", histCard, "TOPLEFT", 10, -8)

		local hScroll = UI:CreateScrollFrame(histCard, "PluribusCLMHistScroll", w - 14, histH - 32)
		hScroll:SetPoint("TOPLEFT", histCard, "TOPLEFT", 7, -24)
		local hy = -2
		for idx, tx in ipairs(clmTx) do
			local row = UI:CreateListRow(hScroll.content, w - 38, 22, idx)
			row:SetPoint("TOPLEFT", hScroll.content, "TOPLEFT", 0, hy)
			local col = tx.category == "LOOT" and "|cffc084fc[LOOT]|r" or "|cff4ade80[DKP]|r"
			local itemPart = (tx.itemName and tx.itemName ~= "") and (" " .. tx.itemName) or ""
			local amtPart = (tonumber(tx.amount) or 0) ~= 0 and string.format(" (%+d %s)", tonumber(tx.amount), tx.unit ~= "" and tx.unit or "DKP") or ""
			local txt = string.format("%s |cffffffff%s|r%s%s |cff94a3b8- %s (%s)|r",
				col, tostring(tx.player or "?"), itemPart, amtPart, tostring(tx.reason or ""):sub(1, 28), FormatRelativeAge(tx.timestamp))
			local l = UI:CreateLabel(row, txt, 1, 1, 1, "GameFontHighlightSmall")
			l:SetPoint("LEFT", row, "LEFT", 6, 0)
			hy = hy - 24
		end
		if #clmTx == 0 then
			local em = UI:CreateLabel(hScroll.content, "Noch keine CLM Loot- oder DKP-Buchungen vorhanden.", 0.68, 0.78, 0.88, "GameFontHighlightSmall")
			em:SetPoint("TOPLEFT", hScroll.content, "TOPLEFT", 8, -8)
		end
		hScroll.content:SetHeight(math.max(histH - 38, math.abs(hy) + 8))
	end
end

-- ============================================================================
-- AUTO-LOOT AUCTION QUEUE & OUT-OF-COMBAT FLOATING AUCTION BUTTON
-- ============================================================================
PluribusRaidCommand.auctionQueue = PluribusRaidCommand.auctionQueue or {}
PluribusRaidCommand._recentLootKeys = PluribusRaidCommand._recentLootKeys or {}

function PluribusRaidCommand:RemoveQueuedItemByName(itemName, itemID)
	local q = self.auctionQueue or {}
	for i = #q, 1, -1 do
		if (itemID and q[i].itemID == itemID) or (itemName and q[i].itemName == itemName) then
			table.remove(q, i)
			break
		end
	end
	self:UpdateAuctionQueueAlertButton()
end

function PluribusRaidCommand:EnqueueLootedItem(itemLink, itemID, itemName, quality, source)
	if not itemLink and not itemID then return end
	local iid = tonumber(itemID) or (itemLink and tonumber(tostring(itemLink):match("item:(%d+)")))
	local name = itemName or (itemLink and tostring(itemLink):match("%[([^%]]+)%]")) or (iid and GetItemInfo and GetItemInfo(iid))
	if not name or name == "" then return end
	local qual = tonumber(quality)
	if not qual and itemLink and GetItemInfo then
		local _, _, q = GetItemInfo(itemLink)
		qual = q
	end
	-- Default threshold: Rare (3) or Epic+ (4/5) in Raid/Party, or Epic+ (4/5) anywhere
	local inRaidOrGroup = (IsInRaid and IsInRaid()) or (IsInGroup and IsInGroup())
	local minQual = inRaidOrGroup and 3 or 4
	if (qual or 0) < minQual then return end

	local now = GetTime and GetTime() or 0
	local dedupKey = tostring(iid or name)
	if self._recentLootKeys[dedupKey] and (now - self._recentLootKeys[dedupKey]) < 8 then
		return
	end
	self._recentLootKeys[dedupKey] = now

	self.auctionQueue = self.auctionQueue or {}
	table.insert(self.auctionQueue, {
		itemID = iid,
		itemLink = itemLink,
		itemName = name,
		quality = qual or 3,
		source = source or (UnitExists and UnitExists("target") and UnitName("target")) or "Raid-Loot",
		addedAt = time and time() or 0,
	})
	self:UpdateAuctionQueueAlertButton()
end

function PluribusRaidCommand:OpenAuctionWindowFromQueue()
	self.clmSubTab = "auction"
	local q = self.auctionQueue or {}
	if q[1] then
		self.clmAuctionDraft = self.clmAuctionDraft or {}
		self.clmAuctionDraft.itemID = q[1].itemID
		self.clmAuctionDraft.itemLink = q[1].itemLink
		self.clmAuctionDraft.itemText = q[1].itemName or ""
	end
	if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
		_G.PluribusMainFrame:OpenToTab("Raid & DBM")
	elseif _G.PluribusMainFrame and _G.PluribusMainFrame.Show then
		_G.PluribusMainFrame:Show()
	end
	if self.RefreshUI then self:RefreshUI() end
end

function PluribusRaidCommand:UpdateAuctionQueueAlertButton()
	local q = self.auctionQueue or {}
	local inCombat = InCombatLockdown and InCombatLockdown()
	local btn = _G.PluribusRaidAuctionQueueBtn

	if #q == 0 or inCombat then
		if btn and btn:IsShown() then btn:Hide() end
		return
	end

	if not btn then
		local UI = _G.PluribusUIFramework
		btn = CreateFrame("Frame", "PluribusRaidAuctionQueueBtn", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
		btn:SetSize(184, 34)
		btn:SetPoint("TOP", UIParent, "TOP", 0, -110)
		btn:SetFrameStrata("HIGH")
		btn:SetClampedToScreen(true)
		btn:SetMovable(true)
		btn:EnableMouse(true)
		btn:RegisterForDrag("LeftButton")
		btn:SetScript("OnDragStart", btn.StartMoving)
		btn:SetScript("OnDragStop", btn.StopMovingOrSizing)
		if UI and UI.ApplyBackdrop then
			UI:ApplyBackdrop(btn, 0.08, 0.06, 0.14, 0.96, 0.96, 0.74, 0.16, 1)
		end
		if UI and UI.MakeResizable then
			UI:MakeResizable(btn, { minWidth = 148, minHeight = 28, maxWidth = 340, maxHeight = 64 })
		end

		local clickBtn = CreateFrame("Button", nil, btn)
		clickBtn:SetPoint("TOPLEFT", 4, -4)
		clickBtn:SetPoint("BOTTOMRIGHT", -16, 4)
		clickBtn:SetScript("OnClick", function()
			PluribusRaidCommand:OpenAuctionWindowFromQueue()
		end)
		local fs = clickBtn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		fs:SetAllPoints(clickBtn)
		fs:SetJustifyH("CENTER")
		btn.label = fs
	end

	local nextName = q[1] and (q[1].itemName or "Loot") or "Loot"
	if #nextName > 16 then nextName = nextName:sub(1, 15) .. ".." end
	btn.label:SetText(string.format("|cffffd100Auktion (%d):|r |cffa335ee%s|r", #q, nextName))
	btn:Show()
end

function PluribusRaidCommand:Initialize()
	if self.initialized then return end
	self.initialized = true
	self:LoadConfig()

	-- Auto-Loot Watcher + Out-of-Combat Floating Auction Button Controller
	local lootWatch = CreateFrame("Frame")
	lootWatch:RegisterEvent("LOOT_OPENED")
	lootWatch:RegisterEvent("CHAT_MSG_LOOT")
	lootWatch:RegisterEvent("PLAYER_REGEN_DISABLED")
	lootWatch:RegisterEvent("PLAYER_REGEN_ENABLED")
	lootWatch:SetScript("OnEvent", function(_, ev, msg)
		if ev == "PLAYER_REGEN_DISABLED" or ev == "PLAYER_REGEN_ENABLED" then
			PluribusRaidCommand:UpdateAuctionQueueAlertButton()
		elseif ev == "LOOT_OPENED" then
			local okN, rawNum = false, 0
			if GetNumLootItems then okN, rawNum = pcall(GetNumLootItems) end
			local num = (okN and tonumber(rawNum)) or 0
			local src = "Boss-Loot"
			if UnitExists and UnitName and UnitExists("target") then
				local okU, uName = pcall(UnitName, "target")
				if okU and type(uName) == "string" and uName ~= "" then src = uName end
			end
			for slot = 1, num do
				local okL, link = false, nil
				if GetLootSlotLink then okL, link = pcall(GetLootSlotLink, slot) end
				if okL and link then
					local name, quality
					if GetLootSlotInfo then
						local okI, _, n, _, _, q = pcall(GetLootSlotInfo, slot)
						if okI then name, quality = n, q end
					end
					PluribusRaidCommand:EnqueueLootedItem(link, nil, name, quality, src)
				end
			end
		elseif ev == "CHAT_MSG_LOOT" and type(msg) == "string" then
			local link = msg:match("(|c%x+|Hitem:[^|]+|h%[[^%]]+%]|h|r)")
			if link then
				PluribusRaidCommand:EnqueueLootedItem(link, nil, nil, nil, "Gelootet")
			end
		end
	end)

	-- Taint-free Shift-Click item link support for Guild Marketplace & CLM Auction inputs
	if hooksecurefunc and ChatEdit_InsertLink and not self._shiftLinkHooked then
		self._shiftLinkHooked = true
		hooksecurefunc("ChatEdit_InsertLink", function(link)
			local target = PluribusRaidCommand._activeItemInput
			if not target or not target.box or not link then return end
			if target.box.HasFocus and target.box:HasFocus() then
				local id = ExtractItemIDFromText(link)
				local clean = StripLinkToName(link)
				if target.draft then
					target.draft.itemID = id
					target.draft.itemLink = link
					target.draft.itemText = clean
					if target.draft.category then
						target.draft.category = DetectItemCategory(id, target.draft.kind)
					end
				end
				target.box:SetText(clean)
				if target.onUpdate then target.onUpdate() end
			end
		end)
	end

	if _G.PluribusHive and _G.PluribusHive.RegisterHandler then
		_G.PluribusHive:RegisterHandler("RNOTE", function(sender, body)
			PluribusRaidCommand:HandleIncomingNote(sender, body)
		end)
		_G.PluribusHive:RegisterHandler("GEX", function(sender, body)
			PluribusRaidCommand:HandleIncomingExchange(sender, body)
		end)
		_G.PluribusHive:RegisterHandler("GEX_DEL", function(sender, body)
			PluribusRaidCommand:HandleIncomingExchangeDelete(sender, body)
		end)
		_G.PluribusHive:RegisterHandler("GEX_REQ", function(sender)
			PluribusRaidCommand:HandleIncomingExchangeSyncRequest(sender)
		end)
		_G.PluribusHive:RegisterHandler("CLM_AUC", function(sender, body)
			PluribusRaidCommand:HandleIncomingCLMAuction(sender, body)
		end)
		_G.PluribusHive:RegisterHandler("CLM_BID", function(sender, body)
			PluribusRaidCommand:HandleIncomingCLMBid(sender, body)
		end)
		_G.PluribusHive:RegisterHandler("CLM_END", function(sender, body)
			PluribusRaidCommand:HandleIncomingCLMEnd(sender, body)
		end)
	end
	self:RefreshNoteOverlay()
end

return PluribusRaidCommand
