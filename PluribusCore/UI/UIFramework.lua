-- PluribusCore UI Framework
-- Top-of-the-line flat obsidian/light UI toolkit with BackdropTemplateMixin safety for WoW Forever (Interface 16001)

PluribusUIFramework = {
	theme = "obsidian",
	fonts = {},
	colors = {},
	windows = {},
	windowStack = {},
	WINDOW_BASE_LEVEL = 20,
	WINDOW_LEVEL_STRIDE = 40,
}

PluribusUIFramework.CLASS_COLORS = {
	WARRIOR = { 0.78, 0.61, 0.43, "|cffc79c6e" },
	PALADIN = { 0.96, 0.55, 0.73, "|cfff58cba" },
	HUNTER  = { 0.67, 0.83, 0.45, "|cffabd473" },
	ROGUE   = { 1.00, 0.96, 0.41, "|cfffff569" },
	PRIEST  = { 1.00, 1.00, 1.00, "|cffffffff" },
	SHAMAN  = { 0.00, 0.44, 0.87, "|cff0070de" },
	MAGE    = { 0.41, 0.80, 0.94, "|cff69ccf0" },
	WARLOCK = { 0.58, 0.51, 0.79, "|cff9482c9" },
	DRUID   = { 1.00, 0.49, 0.04, "|cffff7d0a" },
}

local BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil

local FLAT_BACKDROP = {
	bgFile = "Interface\\Buttons\\WHITE8X8",
	edgeFile = "Interface\\Buttons\\WHITE8X8",
	tile = false,
	edgeSize = 1,
	insets = { left = 1, right = 1, top = 1, bottom = 1 },
}

PluribusUIFramework.PROFESSION_ICONS = {
	Alchemy = "Interface\\Icons\\Trade_Alchemy",
	Blacksmithing = "Interface\\Icons\\Trade_BlackSmithing",
	Enchanting = "Interface\\Icons\\Trade_Engraving",
	Engineering = "Interface\\Icons\\Trade_Engineering",
	Herbalism = "Interface\\Icons\\Trade_Herbalism",
	Leatherworking = "Interface\\Icons\\INV_Misc_ArmorKit_17",
	Mining = "Interface\\Icons\\Trade_Mining",
	Skinning = "Interface\\Icons\\INV_Misc_Pelt_Wolf_01",
	Tailoring = "Interface\\Icons\\Trade_Tailoring",
	Cooking = "Interface\\Icons\\INV_Misc_Food_15",
	["First Aid"] = "Interface\\Icons\\Spell_Holy_SealOfSacrifice",
	Fishing = "Interface\\Icons\\Trade_Fishing",
	Jewelcrafting = "Interface\\Icons\\INV_Misc_Gem_01",
	Inscription = "Interface\\Icons\\INV_Inscription_Tradeskill01",
}

local PROFESSION_ICON_ALIASES = {
	["alchemy"] = "Alchemy", ["alchemie"] = "Alchemy", ["alchimie"] = "Alchemy",
	["blacksmithing"] = "Blacksmithing", ["schmiedekunst"] = "Blacksmithing", ["schmieden"] = "Blacksmithing",
	["enchanting"] = "Enchanting", ["verzauberkunst"] = "Enchanting", ["verzaubern"] = "Enchanting",
	["engineering"] = "Engineering", ["ingenieurskunst"] = "Engineering",
	["herbalism"] = "Herbalism", ["kräuterkunde"] = "Herbalism", ["kraeuterkunde"] = "Herbalism",
	["leatherworking"] = "Leatherworking", ["lederverarbeitung"] = "Leatherworking",
	["mining"] = "Mining", ["bergbau"] = "Mining",
	["skinning"] = "Skinning", ["kürschnerei"] = "Skinning", ["kuerschnerei"] = "Skinning",
	["tailoring"] = "Tailoring", ["schneiderei"] = "Tailoring",
	["cooking"] = "Cooking", ["kochkunst"] = "Cooking", ["kochen"] = "Cooking",
	["first aid"] = "First Aid", ["erste hilfe"] = "First Aid",
	["fishing"] = "Fishing", ["angeln"] = "Fishing",
	["jewelcrafting"] = "Jewelcrafting", ["juwelenschleifen"] = "Jewelcrafting", ["juwelierskunst"] = "Jewelcrafting",
	["inscription"] = "Inscription", ["inschriftenkunde"] = "Inscription",
}

PluribusUIFramework.CLASS_ICON_COORDS = {
	WARRIOR = { 0, 0.25, 0, 0.25 },
	MAGE    = { 0.25, 0.49609375, 0, 0.25 },
	ROGUE   = { 0.49609375, 0.7421875, 0, 0.25 },
	DRUID   = { 0.7421875, 0.98828125, 0, 0.25 },
	HUNTER  = { 0, 0.25, 0.25, 0.5 },
	SHAMAN  = { 0.25, 0.49609375, 0.25, 0.5 },
	PRIEST  = { 0.49609375, 0.7421875, 0.25, 0.5 },
	WARLOCK = { 0.7421875, 0.98828125, 0.25, 0.5 },
	PALADIN = { 0, 0.25, 0.5, 0.75 },
}

function PluribusUIFramework:GetProfessionIcon(profName)
	local raw = tostring(profName or ""):match("^%s*(.-)%s*$") or ""
	if self.PROFESSION_ICONS[raw] then
		return self.PROFESSION_ICONS[raw]
	end
	local canon = PROFESSION_ICON_ALIASES[raw:lower()]
	if canon and self.PROFESSION_ICONS[canon] then
		return self.PROFESSION_ICONS[canon]
	end
	return "Interface\\Icons\\INV_Misc_Book_09"
end

function PluribusUIFramework:CreateIconBadge(parent, iconPath, size, borderR, borderG, borderB)
	size = size or 24
	local holder = CreateFrame("Frame", nil, parent, BACKDROP_TEMPLATE)
	holder:SetSize(size, size)
	self:ApplyBackdrop(holder, 0.04, 0.06, 0.10, 0.96, borderR or 0.32, borderG or 0.56, borderB or 0.84, 0.92)
	local tex = holder:CreateTexture(nil, "ARTWORK")
	tex:SetPoint("TOPLEFT", holder, "TOPLEFT", 2, -2)
	tex:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", -2, 2)
	tex:SetTexture(iconPath or "Interface\\Icons\\INV_Misc_QuestionMark")
	tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	holder.icon = tex
	return holder
end

function PluribusUIFramework:CreateClassIcon(parent, className, size)
	size = size or 20
	local key = string.upper(tostring(className or "WARRIOR"):gsub("%s+", ""))
	local coords = self.CLASS_ICON_COORDS[key] or self.CLASS_ICON_COORDS.WARRIOR
	local r, g, b = self:GetClassColor(key)
	local holder = CreateFrame("Frame", nil, parent, BACKDROP_TEMPLATE)
	holder:SetSize(size, size)
	self:ApplyBackdrop(holder, 0.04, 0.06, 0.10, 0.95, r, g, b, 0.85)
	local tex = holder:CreateTexture(nil, "ARTWORK")
	tex:SetPoint("TOPLEFT", holder, "TOPLEFT", 1, -1)
	tex:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", -1, 1)
	tex:SetTexture("Interface\\GLUES\\CHARACTERCREATE\\UI-CHARACTERCREATE-CLASSES")
	tex:SetTexCoord(coords[1] + 0.015, coords[2] - 0.015, coords[3] + 0.015, coords[4] - 0.015)
	holder.icon = tex
	return holder
end

function PluribusUIFramework:CreateProfessionIcon(parent, profName, size)
	return self:CreateIconBadge(parent, self:GetProfessionIcon(profName), size or 22, 0.85, 0.68, 0.22)
end

-- Rich graphical banner header card with framed WoW icon emblem, colored left accent stripe, title & subtitle
function PluribusUIFramework:CreateBannerCard(parent, width, height, iconPath, titleText, subtitleText, accentR, accentG, accentB, rightReserve)
	local ar, ag, ab = accentR or 0.22, accentG or 0.74, accentB or 0.97
	local reserve = rightReserve ~= nil and rightReserve or 16
	local card = CreateFrame("Frame", nil, parent, BACKDROP_TEMPLATE)
	card:SetSize(width or 700, height or 58)
	self:ApplyBackdrop(card, 0.07, 0.10, 0.16, 0.96, ar * 0.65, ag * 0.65, ab * 0.65, 0.88)

	-- Subtle decorative highlight wash
	local wash = card:CreateTexture(nil, "BACKGROUND")
	wash:SetPoint("TOPLEFT", card, "TOPLEFT", 1, -1)
	wash:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -1, 1)
	wash:SetTexture("Interface\\QuestFrame\\UI-QuestLogTitleHighlight")
	wash:SetBlendMode("ADD")
	wash:SetVertexColor(ar, ag, ab, 0.14)
	wash._plbPreserve = true

	-- Left accent bar
	local stripe = card:CreateTexture(nil, "OVERLAY")
	stripe:SetWidth(4)
	stripe:SetPoint("TOPLEFT", card, "TOPLEFT", 1, -1)
	stripe:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 1, 1)
	if stripe.SetColorTexture then
		stripe:SetColorTexture(ar, ag, ab, 0.95)
	else
		stripe:SetTexture("Interface\\Buttons\\WHITE8X8")
		stripe:SetVertexColor(ar, ag, ab, 0.95)
	end
	stripe._plbPreserve = true

	local iconSize = math.min(40, (height or 58) - 16)
	local badge = self:CreateIconBadge(card, iconPath or "Interface\\Icons\\Spell_Nature_AstralRecalGroup", iconSize, ar, ag, ab)
	badge:SetPoint("LEFT", card, "LEFT", 12, 0)
	card.badge = badge

	local title = card:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", badge, "TOPRIGHT", 10, -2)
	title:SetPoint("RIGHT", card, "RIGHT", -reserve, 0)
	title:SetJustifyH("LEFT")
	if title.SetWordWrap then title:SetWordWrap(false) end
	title:SetText(titleText or "")
	title._plbPreserve = true
	card.titleLabel = title

	local sub = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -3)
	sub:SetPoint("RIGHT", card, "RIGHT", -reserve, 0)
	sub:SetJustifyH("LEFT")
	if sub.SetWordWrap then sub:SetWordWrap(false) end
	sub:SetTextColor(0.76, 0.84, 0.92, 1)
	sub:SetText(subtitleText or "")
	sub._plbPreserve = true
	card.subLabel = sub

	function card:SetRightReserve(px)
		local r = math.max(12, tonumber(px) or 16)
		self.titleLabel:ClearAllPoints()
		self.titleLabel:SetPoint("TOPLEFT", self.badge, "TOPRIGHT", 10, -2)
		self.titleLabel:SetPoint("RIGHT", self, "RIGHT", -r, 0)
		self.subLabel:ClearAllPoints()
		self.subLabel:SetPoint("TOPLEFT", self.titleLabel, "BOTTOMLEFT", 0, -3)
		self.subLabel:SetPoint("RIGHT", self, "RIGHT", -r, 0)
	end

	return card
end

-- Taint-free flat themed dropdown menu (no Blizzard UIDropDownMenu taint!)
-- options = { { key/value = "k", label = "Label", icon = "Interface\\Icons\\..." }, ... }
function PluribusUIFramework:CreateFlatDropdown(parent, width, height, options, selectedKey, onSelect, placeholder)
	width = width or 190
	height = height or 26
	options = options or {}

	local function OptKey(opt)
		if not opt then return nil end
		if opt.key ~= nil then return opt.key end
		return opt.value
	end

	local btn = CreateFrame("Button", nil, parent, BACKDROP_TEMPLATE)
	btn:SetSize(width, height)
	self:ApplyBackdrop(btn, 0.08, 0.12, 0.19, 0.98, 0.26, 0.46, 0.72, 0.95)

	local iconTex = btn:CreateTexture(nil, "ARTWORK")
	iconTex:SetSize(height - 8, height - 8)
	iconTex:SetPoint("LEFT", btn, "LEFT", 5, 0)
	iconTex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	iconTex:Hide()
	btn.iconTex = iconTex

	local lbl = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	lbl:SetPoint("LEFT", btn, "LEFT", 8, 0)
	lbl:SetPoint("RIGHT", btn, "RIGHT", -20, 0)
	lbl:SetJustifyH("LEFT")
	if lbl.SetWordWrap then lbl:SetWordWrap(false) end
	btn.label = lbl

	local arrow = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	arrow:SetPoint("RIGHT", btn, "RIGHT", -7, 0)
	arrow:SetText("|cff38bdf8v|r")
	btn.arrow = arrow

	btn._options = options
	btn._selectedKey = selectedKey

	local function FindOpt(k)
		if k == nil then return nil end
		for _, opt in ipairs(btn._options) do
			if OptKey(opt) == k then return opt end
		end
		return nil
	end

	local function UpdateDisplay(k)
		local opt = FindOpt(k)
		if not opt and not placeholder then
			opt = btn._options[1]
		end
		btn._selectedKey = opt and OptKey(opt) or k
		if opt and opt.icon then
			iconTex:SetTexture(opt.icon)
			iconTex:Show()
			lbl:ClearAllPoints()
			lbl:SetPoint("LEFT", iconTex, "RIGHT", 6, 0)
			lbl:SetPoint("RIGHT", btn, "RIGHT", -20, 0)
		else
			iconTex:Hide()
			lbl:ClearAllPoints()
			lbl:SetPoint("LEFT", btn, "LEFT", 8, 0)
			lbl:SetPoint("RIGHT", btn, "RIGHT", -20, 0)
		end
		lbl:SetText(opt and opt.label or tostring(placeholder or k or "Select..."))
	end
	UpdateDisplay(selectedKey)

	function btn:SetSelected(k)
		UpdateDisplay(k)
	end

	local function CloseMenu()
		if PluribusUIFramework._activeDropdownMenu then
			PluribusUIFramework._activeDropdownMenu:Hide()
			PluribusUIFramework._activeDropdownMenu = nil
		end
	end

	btn:SetScript("OnMouseDown", function(selfBtn)
		PluribusUIFramework:BringOwnerToFront(selfBtn)
	end)

	btn:SetScript("OnClick", function(selfBtn)
		PluribusUIFramework:BringOwnerToFront(selfBtn)
		if selfBtn._menu and selfBtn._menu:IsShown() then
			CloseMenu()
			return
		end
		CloseMenu()

		local rowH = 24
		local maxVis = math.min(#selfBtn._options, 12)
		if maxVis == 0 then return end
		local menuH = maxVis * rowH + 8
		local menu = CreateFrame("Frame", nil, UIParent, BACKDROP_TEMPLATE)
		menu:SetSize(math.max(width, 210), menuH)
		menu:SetPoint("TOPLEFT", selfBtn, "BOTTOMLEFT", 0, -2)
		menu:SetFrameStrata("TOOLTIP")
		menu:SetFrameLevel(200)
		menu:SetClampedToScreen(true)
		menu:EnableMouse(true)
		PluribusUIFramework:ApplyBackdrop(menu, 0.06, 0.09, 0.14, 0.99, 0.22, 0.74, 0.97, 1)

		for idx, opt in ipairs(selfBtn._options) do
			if idx > maxVis then break end
			local oKey = OptKey(opt)
			local itemBtn = CreateFrame("Button", nil, menu, BACKDROP_TEMPLATE)
			itemBtn:SetSize(math.max(width, 210) - 6, rowH - 2)
			itemBtn:SetPoint("TOPLEFT", menu, "TOPLEFT", 3, -4 - (idx - 1) * rowH)
			local isSel = (oKey == selfBtn._selectedKey)
			if isSel then
				PluribusUIFramework:ApplyBackdrop(itemBtn, 0.14, 0.34, 0.58, 0.96, 0.22, 0.74, 0.97, 0.9)
			else
				PluribusUIFramework:ApplyBackdrop(itemBtn, 0.08, 0.11, 0.17, 0.85, 0.18, 0.24, 0.34, 0.4)
			end

			local textOffset = 8
			if opt.icon then
				local ic = itemBtn:CreateTexture(nil, "ARTWORK")
				ic:SetSize(16, 16)
				ic:SetPoint("LEFT", itemBtn, "LEFT", 6, 0)
				ic:SetTexture(opt.icon)
				ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
				textOffset = 27
			end

			local txt = itemBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			txt:SetPoint("LEFT", itemBtn, "LEFT", textOffset, 0)
			txt:SetPoint("RIGHT", itemBtn, "RIGHT", -6, 0)
			txt:SetJustifyH("LEFT")
			if txt.SetWordWrap then txt:SetWordWrap(false) end
			txt:SetText(isSel and ("|cff38bdf8" .. tostring(opt.label or oKey) .. "|r") or tostring(opt.label or oKey))

			itemBtn:SetScript("OnEnter", function(sb)
				PluribusUIFramework:ApplyBackdrop(sb, 0.16, 0.26, 0.42, 0.98, 0.22, 0.74, 0.97, 1)
			end)
			itemBtn:SetScript("OnLeave", function(sb)
				if oKey == selfBtn._selectedKey then
					PluribusUIFramework:ApplyBackdrop(sb, 0.14, 0.34, 0.58, 0.96, 0.22, 0.74, 0.97, 0.9)
				else
					PluribusUIFramework:ApplyBackdrop(sb, 0.08, 0.11, 0.17, 0.85, 0.18, 0.24, 0.34, 0.4)
				end
			end)
			itemBtn:SetScript("OnClick", function()
				UpdateDisplay(oKey)
				CloseMenu()
				if onSelect then onSelect(oKey, opt) end
			end)
		end

		menu:SetScript("OnHide", function()
			if PluribusUIFramework._activeDropdownMenu == menu then
				PluribusUIFramework._activeDropdownMenu = nil
			end
		end)
		selfBtn:HookScript("OnHide", function()
			if menu:IsShown() then menu:Hide() end
		end)

		selfBtn._menu = menu
		PluribusUIFramework._activeDropdownMenu = menu
		menu:Show()
	end)

	return btn
end

function PluribusUIFramework:GetClassColor(className)
	local key = string.upper(tostring(className or "WARRIOR"):gsub("%s+", ""))
	local c = self.CLASS_COLORS[key] or { 0.22, 0.74, 0.97, "|cff38bdf8" }
	return c[1], c[2], c[3], c[4]
end

-- Safe Escape-to-close registration (never mutates UISpecialFrames in combat lockdown)
function PluribusUIFramework:RegisterEscClose(frameName)
	if not frameName or type(UISpecialFrames) ~= "table" then return end
	if InCombatLockdown and InCombatLockdown() then return end
	for _, existing in ipairs(UISpecialFrames) do
		if existing == frameName then return end
	end
	table.insert(UISpecialFrames, frameName)
end

-- Safe backdrop helper compatible with WoW Classic / WoW Forever / Legacy clients
function PluribusUIFramework:ApplyBackdrop(frame, bgR, bgG, bgB, bgA, borderR, borderG, borderB, borderA)
	if not frame then return end
	if not frame.SetBackdrop and BackdropTemplateMixin and Mixin then
		Mixin(frame, BackdropTemplateMixin)
	end
	if frame.SetBackdrop then
		frame:SetBackdrop(FLAT_BACKDROP)
		frame:SetBackdropColor(bgR or 0.07, bgG or 0.09, bgB or 0.13, bgA or 0.96)
		frame:SetBackdropBorderColor(borderR or 0.22, borderG or 0.28, borderB or 0.38, borderA or 0.9)
	else
		if not frame._plbBg then
			local bg = frame:CreateTexture(nil, "BACKGROUND")
			bg:SetAllPoints()
			frame._plbBg = bg
		end
		if frame._plbBg.SetColorTexture then
			frame._plbBg:SetColorTexture(bgR or 0.07, bgG or 0.09, bgB or 0.13, bgA or 0.96)
		else
			frame._plbBg:SetTexture(bgR or 0.07, bgG or 0.09, bgB or 0.13, bgA or 0.96)
		end
	end
end

-- Cleanly clear child frames and non-preserved regions inside a container (preserves NineSlice & backdrops!)
function PluribusUIFramework:ClearContainer(container)
	if not container then return end
	local children = { container:GetChildren() }
	for _, child in ipairs(children) do
		if child and child ~= container.NineSlice and not child._plbPreserve then
			child:Hide()
			child:SetParent(nil)
		end
	end
	local regions = { container:GetRegions() }
	for _, region in ipairs(regions) do
		if region and not region._plbPreserve then
			local layer = region.GetDrawLayer and region:GetDrawLayer() or nil
			if layer ~= "BACKGROUND" then
				region:Hide()
			end
		end
	end
end

function PluribusUIFramework:Initialize()
	if PluribusStorageManager and PluribusStorageManager.GetProfile then
		self.theme = PluribusStorageManager:GetProfile("theme", "obsidian")
	end
	self:LoadTheme(self.theme)
	if PluribusUtils and PluribusUtils.Info then
		PluribusUtils:Info("UI Framework initialized (" .. tostring(self.theme) .. ")", "UIFramework")
	end
end

function PluribusUIFramework:LoadTheme(themeName)
	self.theme = themeName or "obsidian"
	if PluribusStorageManager and PluribusStorageManager.SetProfile then
		PluribusStorageManager:SetProfile("theme", self.theme)
	end

	if self.theme == "light" then
		self:ApplyLightTheme()
	elseif self.theme == "classic" or self.theme == "default" then
		self:ApplyDefaultTheme()
	else
		self:ApplyDarkTheme()
	end

	if PluribusMessaging and PLURIBUS_EVENTS and PLURIBUS_EVENTS.UI_THEME_CHANGED then
		PluribusMessaging:Publish(PLURIBUS_EVENTS.UI_THEME_CHANGED, self.theme)
	end
end

function PluribusUIFramework:ApplyDefaultTheme()
	self.palette = {
		bg = { 0.06, 0.08, 0.12, 0.97 },
		header = { 0.10, 0.13, 0.19, 1.0 },
		panel = { 0.09, 0.12, 0.17, 0.96 },
		rowAlt = { 0.12, 0.15, 0.21, 0.85 },
		rowHover = { 0.16, 0.22, 0.32, 0.95 },
		border = { 0.22, 0.30, 0.42, 0.95 },
		accent = { 0.14, 0.50, 0.94, 1.0 },
		accentHover = { 0.22, 0.58, 1.00, 1.0 },
		gold = { 0.92, 0.72, 0.22, 1.0 },
		success = { 0.18, 0.76, 0.44, 1.0 },
		danger = { 0.88, 0.26, 0.28, 1.0 },
		text = { 0.95, 0.97, 1.0, 1.0 },
		muted = { 0.60, 0.68, 0.78, 1.0 },
	}
	self.colors = {
		primary = "|cff38bdf8",
		secondary = "|cff4ade80",
		gold = "|cfffbbf24",
		text = "|cffffffff",
		text_muted = "|cff94a3b8",
		success = "|cff4ade80",
		warning = "|cfffbbf24",
		error = "|cfff87171",
	}
end

function PluribusUIFramework:ApplyDarkTheme()
	self:ApplyDefaultTheme()
end

function PluribusUIFramework:ApplyLightTheme()
	self.palette = {
		bg = { 0.95, 0.96, 0.98, 0.98 },
		header = { 0.88, 0.91, 0.96, 1.0 },
		panel = { 1.0, 1.0, 1.0, 0.98 },
		rowAlt = { 0.93, 0.95, 0.98, 0.95 },
		rowHover = { 0.85, 0.90, 0.97, 1.0 },
		border = { 0.74, 0.79, 0.86, 1.0 },
		accent = { 0.11, 0.33, 0.86, 1.0 },
		accentHover = { 0.16, 0.41, 0.94, 1.0 },
		gold = { 0.80, 0.55, 0.08, 1.0 },
		success = { 0.12, 0.62, 0.34, 1.0 },
		danger = { 0.80, 0.20, 0.22, 1.0 },
		text = { 0.08, 0.11, 0.17, 1.0 },
		muted = { 0.38, 0.44, 0.54, 1.0 },
	}
	self.colors = {
		primary = "|cff1d4ed8",
		secondary = "|cff15803d",
		gold = "|cffb45309",
		text = "|cff0f172a",
		text_muted = "|cff64748b",
		success = "|cff16a34a",
		warning = "|cffd97706",
		error = "|cffdc2626",
	}
end

PluribusUIFramework:ApplyDefaultTheme()

-- Recursive subtree frame-level propagation so overlapping Pluribus windows never mush together
local function ApplySubtreeLevels(frame, level, depth)
	if not frame or depth > 12 then return end
	if InCombatLockdown and InCombatLockdown() then return end
	if frame._plbIgnoreStackLevel then return end
	if frame.IsProtected and frame:IsProtected() then return end
	if frame.SetFrameLevel then
		pcall(frame.SetFrameLevel, frame, level)
	end
	if not frame.GetChildren then return end
	local parentStrata = frame.GetFrameStrata and frame:GetFrameStrata() or nil
	local children = { frame:GetChildren() }
	for _, child in ipairs(children) do
		if child and not child._plbIgnoreStackLevel and not (child.IsProtected and child:IsProtected()) then
			local cStrata = child.GetFrameStrata and child:GetFrameStrata() or parentStrata
			if not parentStrata or cStrata == parentStrata then
				local offset = child._plbLevelOffset or 1
				ApplySubtreeLevels(child, level + offset, depth + 1)
			end
		end
	end
end

-- Raise a managed Pluribus window cleanly on top of all other open Pluribus windows
function PluribusUIFramework:BringToFront(frame)
	if not frame then return end
	if InCombatLockdown and InCombatLockdown() then return end
	local stack = self.windowStack
	for i = #stack, 1, -1 do
		if stack[i] == frame or stack[i] == nil then
			table.remove(stack, i)
		end
	end
	table.insert(stack, frame)

	local slot = 0
	for _, win in ipairs(stack) do
		if win and win.IsShown and win:IsShown() then
			slot = slot + 1
			local baseLevel = self.WINDOW_BASE_LEVEL + (slot - 1) * self.WINDOW_LEVEL_STRIDE
			ApplySubtreeLevels(win, baseLevel, 0)
		end
	end
	-- Also ensure the target window gets the top band if it is in the middle of showing
	if frame.IsShown and not frame:IsShown() then
		local topLevel = self.WINDOW_BASE_LEVEL + slot * self.WINDOW_LEVEL_STRIDE
		ApplySubtreeLevels(frame, topLevel, 0)
	end
end

-- Walk up the parent chain from any clicked child widget and raise its owning Pluribus window
function PluribusUIFramework:BringOwnerToFront(widget)
	local cur = widget
	local hops = 0
	while cur and hops < 16 do
		if cur._plbManagedWindow then
			self:BringToFront(cur)
			return cur
		end
		cur = cur.GetParent and cur:GetParent() or nil
		hops = hops + 1
	end
	return nil
end

-- Register any top-level Pluribus window for automatic Z-order layering on show, click, and drag
function PluribusUIFramework:RegisterWindow(frame, dragHandle)
	if not frame or frame._plbManagedWindow then return frame end
	frame._plbManagedWindow = true
	if frame.SetFrameStrata then
		pcall(frame.SetFrameStrata, frame, "HIGH")
	end
	-- Disable Blizzard's naive +1 SetToplevel so our 40-level bands never collapse into colliding levels
	if frame.SetToplevel then
		pcall(frame.SetToplevel, frame, false)
	end

	local foundWin = false
	for _, w in ipairs(self.windows) do
		if w == frame then foundWin = true break end
	end
	if not foundWin then
		table.insert(self.windows, frame)
	end
	table.insert(self.windowStack, frame)

	if frame.HookScript then
		pcall(frame.HookScript, frame, "OnShow", function(selfFrame)
			PluribusUIFramework:BringToFront(selfFrame)
		end)
		pcall(frame.HookScript, frame, "OnMouseDown", function(selfFrame)
			PluribusUIFramework:BringToFront(selfFrame)
		end)
	end

	if dragHandle and dragHandle ~= frame and dragHandle.HookScript then
		pcall(dragHandle.HookScript, dragHandle, "OnMouseDown", function()
			PluribusUIFramework:BringToFront(frame)
		end)
	end

	self:BringToFront(frame)
	return frame
end

-- Create a top-tier flat bordered window frame with accent hairline, draggable title bar, Z-order stacking & Escape close
function PluribusUIFramework:CreateFrame(name, parent, width, height, titleText, subtitleText)
	local p = self.palette
	local frame = CreateFrame("Frame", name, parent or UIParent, BACKDROP_TEMPLATE)
	frame:SetSize(width or 680, height or 480)
	frame:SetFrameStrata("HIGH")
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	self:ApplyBackdrop(frame, p.bg[1], p.bg[2], p.bg[3], p.bg[4], p.border[1], p.border[2], p.border[3], p.border[4])

	local scale = self:GetUIScale()
	if scale and scale ~= 1.0 then
		pcall(frame.SetScale, frame, scale)
	end

	if name then
		self:RegisterEscClose(name)
	end

	-- Top accent hairline
	local accentLine = frame:CreateTexture(nil, "OVERLAY")
	accentLine:SetHeight(2)
	accentLine:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
	accentLine:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -1, -1)
	if accentLine.SetColorTexture then
		accentLine:SetColorTexture(p.accent[1], p.accent[2], p.accent[3], 1)
	else
		accentLine:SetTexture(p.accent[1], p.accent[2], p.accent[3], 1)
	end
	accentLine._plbPreserve = true

	local header = nil
	if titleText then
		header = CreateFrame("Frame", nil, frame, BACKDROP_TEMPLATE)
		header:SetHeight(38)
		header:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -3)
		header:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -1, -3)
		header._plbLevelOffset = 2
		self:ApplyBackdrop(header, p.header[1], p.header[2], p.header[3], p.header[4], p.border[1], p.border[2], p.border[3], 0.55)

		-- Subtle arcane crest icon + glow wash in window header
		local hWash = header:CreateTexture(nil, "BACKGROUND")
		hWash:SetAllPoints(header)
		hWash:SetTexture("Interface\\QuestFrame\\UI-QuestLogTitleHighlight")
		hWash:SetBlendMode("ADD")
		hWash:SetVertexColor(0.22, 0.62, 0.95, 0.16)

		local crest = header:CreateTexture(nil, "ARTWORK")
		crest:SetSize(24, 24)
		crest:SetPoint("LEFT", header, "LEFT", 8, 0)
		crest:SetTexture("Interface\\AddOns\\PluribusCore\\Media\\PluribusOrb")
		frame.headerCrest = crest

		local title = header:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
		title:SetPoint("LEFT", crest, "RIGHT", 8, 0)
		title:SetText(self.colors.primary .. titleText .. "|r")
		frame.titleText = title
		frame.header = header

		if subtitleText then
			local sub = header:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			sub:SetPoint("LEFT", title, "RIGHT", 10, -1)
			sub:SetWidth(math.max(90, (width or 680) - 440))
			sub:SetJustifyH("LEFT")
			if sub.SetWordWrap then sub:SetWordWrap(false) end
			sub:SetText(self.colors.text_muted .. subtitleText .. "|r")
			frame.subtitleText = sub
		end

		frame:SetMovable(true)
		header:EnableMouse(true)
		header:RegisterForDrag("LeftButton")
		header:SetScript("OnMouseDown", function()
			PluribusUIFramework:BringToFront(frame)
		end)
		header:SetScript("OnDragStart", function()
			if InCombatLockdown and InCombatLockdown() and frame.IsProtected and frame:IsProtected() then return end
			PluribusUIFramework:BringToFront(frame)
			frame:StartMoving()
		end)
		header:SetScript("OnDragStop", function()
			if InCombatLockdown and InCombatLockdown() and frame.IsProtected and frame:IsProtected() then return end
			frame:StopMovingOrSizing()
			PluribusUIFramework:BringToFront(frame)
		end)

		local closeBtn = self:CreateButton(header, "X", 24, 22, function()
			frame:Hide()
		end)
		closeBtn:SetPoint("RIGHT", header, "RIGHT", -6, 0)
		frame.closeBtn = closeBtn
		frame.headerRightAnchor = closeBtn

		-- Automatic "Bug / Idee" GitHub Issues button on every Pluribus window header (width >= 440)
		if (width or 680) >= 440 and name ~= "PluribusGitHubIssueDialog" then
			local ctxLabel = titleText
			local fbBtn = self:CreateButton(header, "Bug / Idee", 72, 22, function()
				PluribusUIFramework:OpenIssueReporter(ctxLabel, "issues")
			end)
			fbBtn:SetPoint("RIGHT", closeBtn, "LEFT", -4, 0)
			fbBtn:HookScript("OnEnter", function(selfB)
				if GameTooltip then
					GameTooltip:SetOwner(selfB, "ANCHOR_BOTTOM")
					GameTooltip:SetText("|cff38bdf8Bug melden / Feature anfragen|r")
					GameTooltip:AddLine("Öffnet den GitHub-Issues-Link für dieses AddOn zum schnellen Kopieren (Strg+C).", 0.80, 0.86, 0.94, true)
					GameTooltip:Show()
				end
			end)
			fbBtn:HookScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
			frame.feedbackBtn = fbBtn
			frame.headerRightAnchor = fbBtn
		end
	end

	-- Guaranteed content container anchored below header so child windows (Forever, Codex, RaidCommand, ErrorLogger) never crash or overlap header
	local content = CreateFrame("Frame", nil, frame)
	if header then
		content:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -42)
	else
		content:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
	end
	content:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
	content._plbPreserve = true
	frame.content = content

	-- Register top-level UIParent windows in the Z-order manager so moving/clicking brings them cleanly on top
	if not parent or parent == UIParent then
		self:RegisterWindow(frame, header)
	else
		table.insert(self.windows, frame)
	end

	-- Enable resizing out-of-the-box on every Pluribus window, modal, and popout created via UI:CreateFrame
	local initW = math.floor((width or 680) + 0.5)
	local initH = math.floor((height or 480) + 0.5)
	self:MakeResizable(frame, {
		minWidth = math.max(180, math.min(initW, 300)),
		minHeight = math.max(110, math.min(initH, 180)),
		maxWidth = math.max(initW + 520, 1480),
		maxHeight = math.max(initH + 460, 980),
		defaultWidth = initW,
		defaultHeight = initH,
		storageKey = name,
	})

	return frame
end

-- Attach a clean bottom-right resize handle to any Pluribus window or popout with SavedVariables persistence
function PluribusUIFramework:MakeResizable(frame, opts, pMinH, pMaxW, pMaxH)
	if not frame then return nil end
	if type(opts) == "number" then
		opts = { minWidth = opts, minHeight = pMinH, maxWidth = pMaxW, maxHeight = pMaxH }
	elseif type(opts) ~= "table" then
		opts = {}
	end

	local initW = math.max(80, math.floor((frame.GetWidth and frame:GetWidth() or 420) + 0.5))
	local initH = math.max(32, math.floor((frame.GetHeight and frame:GetHeight() or 320) + 0.5))

	local minW = opts.minWidth or opts.minW or math.max(160, math.min(initW, 300))
	local minH = opts.minHeight or opts.minH or math.max(64, math.min(initH, 180))
	local maxW = opts.maxWidth or opts.maxW or math.max(initW + 480, 1480)
	local maxH = opts.maxHeight or opts.maxH or math.max(initH + 420, 980)
	local key = opts.storageKey or opts.key or (frame.GetName and frame:GetName()) or nil

	frame:SetResizable(true)
	if frame.SetResizeBounds then
		pcall(frame.SetResizeBounds, frame, minW, minH, maxW, maxH)
	else
		if frame.SetMinResize then pcall(frame.SetMinResize, frame, minW, minH) end
		if frame.SetMaxResize then pcall(frame.SetMaxResize, frame, maxW, maxH) end
	end

	frame._plbResizeCfg = {
		minW = minW,
		minH = minH,
		maxW = maxW,
		maxH = maxH,
		key = key,
		blockInCombat = opts.blockInCombat == true,
	}
	if opts.defaultWidth or opts.defaultW or not frame._plbDefaultW then
		frame._plbDefaultW = opts.defaultWidth or opts.defaultW or initW
	end
	if opts.defaultHeight or opts.defaultH or not frame._plbDefaultH then
		frame._plbDefaultH = opts.defaultHeight or opts.defaultH or initH
	end
	if opts.onResize ~= nil then
		frame._plbOnResize = opts.onResize
	end

	-- Restore saved dimensions if present (clamped safely to the active bounds)
	local restoredW, restoredH = nil, nil
	if key and _G.PluribusCoreDB and type(_G.PluribusCoreDB.windowSizes) == "table" then
		local saved = _G.PluribusCoreDB.windowSizes[key]
		if type(saved) == "table" and tonumber(saved.w) and tonumber(saved.h) then
			restoredW = math.max(minW, math.min(maxW, math.floor(saved.w)))
			restoredH = math.max(minH, math.min(maxH, math.floor(saved.h)))
			frame:SetSize(restoredW, restoredH)
			if frame.subtitleText and frame.titleText then
				frame.subtitleText:SetWidth(math.max(60, restoredW - 380))
			end
		end
	end

	if frame._plbResizeGrip then
		local g = frame._plbResizeGrip
		g._plbLevelOffset = 35
		if not (InCombatLockdown and InCombatLockdown() and frame.IsProtected and frame:IsProtected()) then
			pcall(g.SetFrameLevel, g, (frame:GetFrameLevel() or 10) + 35)
		end
		if restoredW and restoredH and frame._plbOnResize then
			pcall(frame._plbOnResize, restoredW, restoredH, true)
		end
		return g
	end

	local grip = CreateFrame("Button", nil, frame)
	grip:SetSize(18, 18)
	grip:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, 1)
	grip:SetFrameLevel((frame:GetFrameLevel() or 10) + 35)
	grip:EnableMouse(true)
	grip._plbPreserve = true
	grip._plbLevelOffset = 35

	-- Crisp 3-line diagonal grip texture (100% vector color textures, zero missing-font glyphs)
	local lines = {}
	local defs = {
		{ w = 11, h = 1.5, x = -2, y = 2 },
		{ w = 7.5, h = 1.5, x = -2, y = 5.5 },
		{ w = 4, h = 1.5, x = -2, y = 9 },
	}
	for i, d in ipairs(defs) do
		local t = grip:CreateTexture(nil, "OVERLAY")
		t:SetSize(d.w, d.h)
		t:SetPoint("BOTTOMRIGHT", grip, "BOTTOMRIGHT", d.x, d.y)
		if t.SetColorTexture then
			t:SetColorTexture(0.54, 0.66, 0.80, 0.85)
		else
			t:SetTexture("Interface\\Buttons\\WHITE8X8")
			t:SetVertexColor(0.54, 0.66, 0.80, 0.85)
		end
		lines[i] = t
	end

	local function PaintGrip(r, g, b, a)
		for _, t in ipairs(lines) do
			if t.SetColorTexture then
				t:SetColorTexture(r, g, b, a)
			else
				t:SetVertexColor(r, g, b, a)
			end
		end
	end

	grip:SetScript("OnEnter", function(selfG)
		PaintGrip(0.22, 0.74, 0.97, 1)
		if GameTooltip then
			GameTooltip:SetOwner(selfG, "ANCHOR_TOPLEFT")
			GameTooltip:AddLine("Fenstergröße anpassen (Ziehen)", 1, 1, 1)
			GameTooltip:AddLine("Rechtsklick: Standardgröße", 0.68, 0.78, 0.88)
			GameTooltip:Show()
		end
	end)
	grip:SetScript("OnLeave", function()
		PaintGrip(0.54, 0.66, 0.80, 0.85)
		if GameTooltip then GameTooltip:Hide() end
	end)

	local function SaveAndNotify(isFinal)
		local cfg = frame._plbResizeCfg or {}
		local cMinW = cfg.minW or 160
		local cMinH = cfg.minH or 64
		local cMaxW = cfg.maxW or 1480
		local cMaxH = cfg.maxH or 980
		local cKey = cfg.key
		local w = math.max(cMinW, math.min(cMaxW, math.floor((frame:GetWidth() or cMinW) + 0.5)))
		local h = math.max(cMinH, math.min(cMaxH, math.floor((frame:GetHeight() or cMinH) + 0.5)))
		if isFinal and cKey then
			_G.PluribusCoreDB = _G.PluribusCoreDB or {}
			_G.PluribusCoreDB.windowSizes = _G.PluribusCoreDB.windowSizes or {}
			_G.PluribusCoreDB.windowSizes[cKey] = { w = w, h = h }
		end
		if frame.subtitleText and frame.titleText then
			frame.subtitleText:SetWidth(math.max(60, w - 380))
		end
		if frame._plbOnResize then
			pcall(frame._plbOnResize, w, h, isFinal)
		end
	end

	local function IsCombatLockedForFrame(f)
		if not (InCombatLockdown and InCombatLockdown()) then return false end
		local cfg = f._plbResizeCfg
		if cfg and cfg.blockInCombat then return true end
		if f.IsProtected and f:IsProtected() then return true end
		return false
	end

	local sizing = false
	local throttle = 0
	grip:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	grip:SetScript("OnMouseDown", function(_, mouseBtn)
		if IsCombatLockedForFrame(frame) then return end
		if mouseBtn == "RightButton" then
			frame:SetSize(frame._plbDefaultW or initW, frame._plbDefaultH or initH)
			SaveAndNotify(true)
			return
		end
		if frame._plbManagedWindow then
			PluribusUIFramework:BringToFront(frame)
		end
		sizing = true
		throttle = 0
		frame:StartSizing("BOTTOMRIGHT")
	end)
	grip:SetScript("OnMouseUp", function(_, mouseBtn)
		if mouseBtn == "RightButton" or not sizing then return end
		sizing = false
		if not IsCombatLockedForFrame(frame) then
			pcall(frame.StopMovingOrSizing, frame)
		end
		SaveAndNotify(true)
	end)
	grip:SetScript("OnUpdate", function(_, elapsed)
		if not sizing then return end
		if IsCombatLockedForFrame(frame) then
			sizing = false
			return
		end
		throttle = throttle + (elapsed or 0)
		if throttle >= 0.06 then
			throttle = 0
			SaveAndNotify(false)
		end
	end)

	if frame.HookScript then
		pcall(frame.HookScript, frame, "OnShow", function(selfF)
			if selfF._plbResizeGrip and not IsCombatLockedForFrame(selfF) then
				pcall(selfF._plbResizeGrip.SetFrameLevel, selfF._plbResizeGrip, (selfF:GetFrameLevel() or 10) + 35)
			end
		end)
		pcall(frame.HookScript, frame, "OnHide", function(selfF)
			if sizing then
				sizing = false
				if not IsCombatLockedForFrame(selfF) then
					pcall(selfF.StopMovingOrSizing, selfF)
				end
			end
		end)
	end

	frame._plbResizeGrip = grip
	if restoredW and restoredH and frame._plbOnResize then
		pcall(frame._plbOnResize, restoredW, restoredH, true)
	end
	return grip
end

-- Create an elevated section card container
function PluribusUIFramework:CreateCard(parent, width, height, titleText)
	local p = self.palette
	local card = CreateFrame("Frame", nil, parent, BACKDROP_TEMPLATE)
	card:SetSize(width or 300, height or 140)
	self:ApplyBackdrop(card, p.panel[1], p.panel[2], p.panel[3], p.panel[4], p.border[1], p.border[2], p.border[3], 0.7)

	if titleText then
		local hdr = card:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		hdr:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -8)
		hdr:SetText(self.colors.gold .. titleText .. "|r")
		hdr._plbPreserve = true
		card.title = hdr
	end

	return card
end

-- Create a titled section container (title-first convenience alias of CreateCard)
function PluribusUIFramework:CreateSection(parent, titleText, width, height)
	return self:CreateCard(parent, width, height, titleText)
end

-- Create a compact KPI metric tile
function PluribusUIFramework:CreateMetricTile(parent, width, height, labelText, valueText, colorHex)
	local card = self:CreateCard(parent, width or 140, height or 56)
	local val = card:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	val:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -8)
	val:SetText((colorHex or self.colors.primary) .. tostring(valueText or "0") .. "|r")
	val._plbPreserve = true

	local lbl = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	lbl:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 10, 8)
	lbl:SetText(self.colors.text_muted .. tostring(labelText or "") .. "|r")
	lbl._plbPreserve = true

	card.valueLabel = val
	card.nameLabel = lbl
	function card:SetValue(newVal, newColor)
		self.valueLabel:SetText((newColor or PluribusUIFramework.colors.primary) .. tostring(newVal) .. "|r")
	end
	return card
end

-- Create a real WoW StatusBar (for DPS/HPS meters, Boss Timers, Healer Bars, Skill Progress)
function PluribusUIFramework:CreateStatusBar(parent, width, height, r, g, b)
	local p = self.palette
	local holder = CreateFrame("Button", nil, parent, BACKDROP_TEMPLATE)
	holder:SetSize(width or 300, height or 22)
	self:ApplyBackdrop(holder, 0.04, 0.06, 0.09, 0.95, p.border[1], p.border[2], p.border[3], 0.65)

	local bar = CreateFrame("StatusBar", nil, holder)
	bar:SetPoint("TOPLEFT", holder, "TOPLEFT", 1, -1)
	bar:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", -1, 1)
	bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
	bar:SetMinMaxValues(0, 100)
	bar:SetValue(0)
	bar:SetStatusBarColor(r or p.accent[1], g or p.accent[2], b or p.accent[3], 0.92)

	local rightText = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	rightText:SetPoint("RIGHT", bar, "RIGHT", -7, 0)
	rightText:SetJustifyH("RIGHT")
	if rightText.SetWordWrap then rightText:SetWordWrap(false) end

	local leftText = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	leftText:SetPoint("LEFT", bar, "LEFT", 7, 0)
	leftText:SetPoint("RIGHT", rightText, "LEFT", -8, 0)
	leftText:SetJustifyH("LEFT")
	if leftText.SetWordWrap then leftText:SetWordWrap(false) end

	holder.bar = bar
	holder.leftText = leftText
	holder.rightText = rightText

	function holder:SetBarData(pct, leftStr, rightStr, cr, cg, cb)
		self.bar:SetValue(math.max(0, math.min(100, pct or 0)))
		if cr and cg and cb then
			self.bar:SetStatusBarColor(cr, cg, cb, 0.92)
		end
		if leftStr ~= nil then self.leftText:SetText(leftStr) end
		if rightStr ~= nil then self.rightText:SetText(rightStr) end
	end

	return holder
end

-- Create a unified horizontal tab bar with active state indicator
function PluribusUIFramework:CreateTabBar(parent, tabs, onSelect, totalWidth)
	local p = self.palette
	local bar = CreateFrame("Frame", nil, parent, BACKDROP_TEMPLATE)
	bar:SetSize(totalWidth or 640, 30)
	self:ApplyBackdrop(bar, p.header[1], p.header[2], p.header[3], 0.75, p.border[1], p.border[2], p.border[3], 0.5)

	bar.buttons = {}
	local count = math.max(1, #(tabs or {}))
	local btnW = math.floor(((totalWidth or 640) - 8 - (count - 1) * 4) / count)

	for i, tab in ipairs(tabs or {}) do
		local btn = self:CreateButton(bar, tab.label or tab.name, btnW, 24, function()
			for key, b in pairs(bar.buttons) do
				b:SetActiveState(key == tab.key)
			end
			if onSelect then onSelect(tab.key) end
		end)
		btn:SetPoint("LEFT", bar, "LEFT", 4 + (i - 1) * (btnW + 4), 0)
		bar.buttons[tab.key] = btn
	end

	function bar:SelectTab(key)
		for k, b in pairs(self.buttons) do
			b:SetActiveState(k == key)
		end
		if onSelect then onSelect(key) end
	end

	return bar
end

function PluribusUIFramework:GetUIScale()
	if _G.PluribusHive and _G.PluribusHive.GetConfig then
		local sc = tonumber(_G.PluribusHive:GetConfig().uiScale)
		if sc and sc >= 0.65 and sc <= 1.5 then return sc end
	end
	return 1.0
end

function PluribusUIFramework:SetUIScale(scale)
	scale = math.max(0.7, math.min(1.4, tonumber(scale) or 1.0))
	if _G.PluribusHive and _G.PluribusHive.SetConfig then
		_G.PluribusHive:SetConfig("uiScale", scale)
	end
	for _, win in ipairs(self.windows or {}) do
		if win and win.SetScale then
			pcall(win.SetScale, win, scale)
		end
	end
end

local STRATA_RANK = {
	BACKGROUND = 1,
	LOW = 2,
	MEDIUM = 3,
	HIGH = 4,
	DIALOG = 5,
	FULLSCREEN = 6,
	FULLSCREEN_DIALOG = 7,
	TOOLTIP = 8,
}
local STRATA_BY_RANK = {
	"BACKGROUND",
	"LOW",
	"MEDIUM",
	"HIGH",
	"DIALOG",
	"FULLSCREEN",
	"FULLSCREEN_DIALOG",
	"TOOLTIP",
}

local function GetStrataRank(strata)
	return STRATA_RANK[strata or "MEDIUM"] or 3
end

local function ComputeHostStrataAndLevel(root, skipFrame, depth)
	local bestRank = GetStrataRank(root and root.GetFrameStrata and root:GetFrameStrata() or "MEDIUM")
	local bestLevel = (root and root.GetFrameLevel and root:GetFrameLevel()) or 5
	if not root or (depth or 0) >= 10 or not root.GetChildren then
		return bestRank, bestLevel
	end
	local ok, children = pcall(function() return { root:GetChildren() } end)
	if not ok or type(children) ~= "table" then
		return bestRank, bestLevel
	end
	for i = 1, #children do
		local child = children[i]
		if child and child ~= skipFrame and not child._plbDrawer and not child._plbSideTab then
			local cRank = GetStrataRank(child.GetFrameStrata and child:GetFrameStrata() or nil)
			if cRank < 8 and cRank > bestRank then bestRank = cRank end
			local cLvl = (child.GetFrameLevel and child:GetFrameLevel()) or 0
			if cLvl > bestLevel then bestLevel = cLvl end
			local subRank, subLvl = ComputeHostStrataAndLevel(child, skipFrame, (depth or 0) + 1)
			if subRank < 8 and subRank > bestRank then bestRank = subRank end
			if subLvl > bestLevel then bestLevel = subLvl end
		end
	end
	return bestRank, bestLevel
end

local function PromoteOverlayStrata(maxHostRank)
	-- Strictly promote above hostFrame & native descendants (MEDIUM->HIGH, HIGH->DIALOG, etc.), always staying below TOOLTIP (8)
	local promotedRank = math.min(7, math.max(4, (maxHostRank or 3) + 1))
	return STRATA_BY_RANK[promotedRank] or "HIGH"
end

local function ApplyOverlaySubtree(node, strata, baseLevel, depth)
	if not node or (depth or 0) > 12 then return baseLevel end
	if node.SetFrameStrata then pcall(node.SetFrameStrata, node, strata) end
	if node.SetFrameLevel then pcall(node.SetFrameLevel, node, baseLevel) end
	local maxUsed = baseLevel
	if node.GetScrollChild then
		local okSC, sc = pcall(node.GetScrollChild, node)
		if okSC and sc and sc ~= node then
			local used = ApplyOverlaySubtree(sc, strata, baseLevel + 2, (depth or 0) + 1)
			if used > maxUsed then maxUsed = used end
		end
	end
	if node.GetChildren then
		local okC, children = pcall(function() return { node:GetChildren() } end)
		if okC and type(children) == "table" then
			for i = 1, #children do
				local ch = children[i]
				if ch and ch ~= node then
					local used = ApplyOverlaySubtree(ch, strata, baseLevel + 2, (depth or 0) + 1)
					if used > maxUsed then maxUsed = used end
				end
			end
		end
	end
	return maxUsed
end

function PluribusUIFramework:RaiseOverlayAboveHost(overlay, hostFrame, extraTabs)
	if not overlay or not hostFrame then return nil, nil end
	local hostRank, maxLevel = ComputeHostStrataAndLevel(hostFrame, overlay, 0)
	local targetStrata = PromoteOverlayStrata(hostRank)
	local targetLevel = math.max((hostFrame:GetFrameLevel() or 5) + 70, maxLevel + 25)
	ApplyOverlaySubtree(overlay, targetStrata, targetLevel, 0)
	if type(extraTabs) == "table" then
		for _, tab in ipairs(extraTabs) do
			if tab then
				if tab.SetFrameStrata then pcall(tab.SetFrameStrata, tab, targetStrata) end
				if tab.SetFrameLevel then pcall(tab.SetFrameLevel, tab, targetLevel + 10) end
			end
		end
	end
	return targetStrata, targetLevel
end

local function IsInteriorNativeControl(frame)
	local name = frame and frame.GetName and frame:GetName() or ""
	if name == "" then return false end
	if name == "PaperDollItemsFrame"
		or name:find("Slot$", 1)
		or name:find("^Character.+Slot")
		or name:find("^Inspect.+Slot")
		or name:find("^ContainerFrame%d+Item")
		or name:find("^MailItem%d+")
		or name:find("^TradeSkillSkill%d+")
		or name:find("^Craft%d+")
		or name:find("^SkillRankFrame")
		or name:find("CloseButton$", 1)
	then
		return true
	end
	return false
end

local function DetectHostVisualRight(hostFrame, hostRight)
	if not hostFrame or not hostRight then return hostRight end
	local closeBtn = hostFrame.CloseButton
	if not closeBtn then
		local hName = hostFrame.GetName and hostFrame:GetName() or nil
		if hName and hName ~= "" then
			closeBtn = _G[hName .. "CloseButton"]
		end
	end
	if closeBtn and closeBtn.GetRight then
		local cr = closeBtn:GetRight()
		if cr and cr < (hostRight - 14) and cr > (hostRight - 70) then
			return cr + 4
		end
	end
	return hostRight
end

-- Inspect a native WoW window (and its parent if nested, e.g. SkillFrame inside CharacterFrame)
-- to find the lowest visible native right-edge tab so Pluribus side tabs NEVER overlap native tabs
function PluribusUIFramework:FindSafeSideTabStartY(hostFrame, tabCount, spacing, preferredY, minYOffset, selfTabSet)
	local startY = preferredY or -46
	if minYOffset and minYOffset < startY then
		startY = minYOffset
	end
	if not hostFrame or not hostFrame.GetTop or not hostFrame.GetRight then
		return startY
	end

	local hostTop = hostFrame:GetTop()
	local hostRight = hostFrame:GetRight()
	local hostBottom = hostFrame.GetBottom and hostFrame:GetBottom() or nil
	if not hostTop or not hostRight then
		return startY
	end

	local visualRight = DetectHostVisualRight(hostFrame, hostRight)
	local effectiveRight = visualRight or hostRight
	local lowestRelBottom = nil

	local function recordBlocker(cBottom, cTop)
		if not cBottom then return end
		-- Ignore bottom tab strips protruding below the host window's bottom edge
		if hostBottom and cTop and cTop <= (hostBottom + 8) then return end
		local relBottom = cBottom - hostTop
		if relBottom < -10 and (not lowestRelBottom or relBottom < lowestRelBottom) then
			lowestRelBottom = relBottom
		end
	end

	local function scanChildrenOf(container, depth)
		if not container or not container.GetChildren or (depth or 0) > 4 then return end
		local ok, children = pcall(function() return { container:GetChildren() } end)
		if not ok or type(children) ~= "table" then return end
		for _, child in ipairs(children) do
			if child and not child._plbDrawer and child.IsShown and child:IsShown() then
				local isOwnTab = (selfTabSet and selfTabSet[child]) or (not selfTabSet and child._plbSideTab)
				if not isOwnTab and not IsInteriorNativeControl(child) then
					local cLeft = child.GetLeft and child:GetLeft()
					local cRight = child.GetRight and child:GetRight()
					local cTop = child.GetTop and child:GetTop()
					local cBottom = child.GetBottom and child:GetBottom()
					local cH = (cTop and cBottom) and (cTop - cBottom) or 0
					local cW = (cLeft and cRight) and (cRight - cLeft) or 0
					-- Detect native side tabs / right-edge bookmarks (and sibling host Pluribus side tabs!)
					if cLeft and cRight and cTop and cBottom and cH >= 18 and cH <= 96 and cW <= 96 then
						if cRight >= (effectiveRight - 22) and cLeft >= (effectiveRight - 72) then
							recordBlocker(cBottom, cTop)
						end
					end
					-- Recurse into sub-panels (e.g. PaperDollFrame -> PaperDollSidebarTabs) unless it's a Pluribus side tab
					if not child._plbSideTab then
						scanChildrenOf(child, (depth or 0) + 1)
					end
				end
			end
		end
	end

	scanChildrenOf(hostFrame, 0)
	local parent = hostFrame.GetParent and hostFrame:GetParent()
	if parent and parent ~= UIParent and parent ~= WorldFrame then
		scanChildrenOf(parent, 0)
	end

	-- Also check known Blizzard SpellBook / Character / TradeSkill / Guild / Communities / Dungeon Finder native side tabs
	local function checkNativeTab(tabObj)
		if not tabObj or not tabObj.IsShown or not tabObj:IsShown() then return end
		if selfTabSet and selfTabSet[tabObj] then return end
		local cRight = tabObj.GetRight and tabObj:GetRight()
		local cBottom = tabObj.GetBottom and tabObj:GetBottom()
		local cTop = tabObj.GetTop and tabObj:GetTop()
		if cRight and cBottom and cRight >= (effectiveRight - 36) then
			recordBlocker(cBottom, cTop)
		end
	end

	for _, fieldName in ipairs({ "ChatTab", "RosterTab", "GuildBenefitsTab", "GuildInfoTab", "GuildPerksTab", "RecruitmentTab", "GuildNewsTab" }) do
		if hostFrame[fieldName] then checkNativeTab(hostFrame[fieldName]) end
		if parent and parent[fieldName] then checkNativeTab(parent[fieldName]) end
	end

	-- Classic / SoD / Cata CharacterFrame right-edge controls (Rune engraving button, Gear Manager, Sidebar Tabs, Expand)
	if hostFrame == _G.CharacterFrame or parent == _G.CharacterFrame then
		for _, gName in ipairs({ "RuneFrameControlButton", "GearManagerToggleButton", "CharacterFrameExpandButton", "PaperDollSidebarTab1", "PaperDollSidebarTab2", "PaperDollSidebarTab3", "PaperDollSidebarTab4" }) do
			if _G[gName] then checkNativeTab(_G[gName]) end
		end
	end

	for i = 1, 12 do
		for _, prefix in ipairs({ "SpellBookSkillLineTab", "TradeSkillFrameTab", "CraftFrameTab", "ProfessionsFrameTab", "PaperDollSidebarTab", "GuildFrameTab", "CommunitiesFrameTab", "PVEFrameTab", "LFGParentFrameTab" }) do
			local gTab = _G[prefix .. i]
			if gTab and gTab.IsShown and gTab:IsShown() then
				local p = gTab.GetParent and gTab:GetParent()
				local gp = p and p.GetParent and p:GetParent() or nil
				if p == hostFrame or p == parent or gp == hostFrame or gp == parent then
					checkNativeTab(gTab)
				end
			end
		end
	end

	if lowestRelBottom then
		local belowNative = math.floor(lowestRelBottom - 14)
		if belowNative < startY then
			startY = belowNative
		end
	end

	return startY
end

-- Position a vertical list of Pluribus side tabs cleanly below any native right-edge tabs on hostFrame
function PluribusUIFramework:LayoutSideTabs(hostFrame, tabList, opts)
	if not hostFrame or not tabList or #tabList == 0 then return end
	if InCombatLockdown and InCombatLockdown() and hostFrame.IsProtected and hostFrame:IsProtected() then
		return
	end
	opts = opts or {}
	local spacing = opts.spacing or 44
	local xOff = opts.xOffset ~= nil and opts.xOffset or 0
	local selfTabSet = {}
	for _, tab in ipairs(tabList) do
		if tab then selfTabSet[tab] = true end
	end
	local startY = self:FindSafeSideTabStartY(hostFrame, #tabList, spacing, opts.preferredY or -46, opts.minYOffset, selfTabSet)
	local hostRank, maxLevel = ComputeHostStrataAndLevel(hostFrame, nil, 0)
	local tabStrata = PromoteOverlayStrata(hostRank)
	local tabLevel = math.max((hostFrame:GetFrameLevel() or 5) + 80, maxLevel + 35)

	for i, tab in ipairs(tabList) do
		if tab then
			local yPos = startY - (i - 1) * spacing
			tab._baseX = xOff
			tab._baseY = yPos
			tab:ClearAllPoints()
			tab:SetPoint("TOPLEFT", hostFrame, "TOPRIGHT", xOff + (tab._isActive and 3 or 0), yPos)
			if tab.SetFrameStrata then pcall(tab.SetFrameStrata, tab, tabStrata) end
			if tab.SetFrameLevel then pcall(tab.SetFrameLevel, tab, tabLevel) end
		end
	end

	-- Keep an associated drawer cleanly aligned to the right of the tab column without overlapping it
	if opts.drawer and tabList[1] then
		local drawerGap = opts.drawerGap or ((opts.size or 38) + 10)
		local drawerY = opts.drawerYOffset ~= nil and opts.drawerYOffset or math.max(-14, startY + 6)
		opts.drawer:ClearAllPoints()
		opts.drawer:SetPoint("TOPLEFT", hostFrame, "TOPRIGHT", xOff + drawerGap, drawerY)
	end

	return startY
end

-- Authentic native WoW SpellBook / SkillLine right-edge bookmark tab
-- opts = { icon, title, tooltip, onClick, xOffset, yOffset, spacing, size }
function PluribusUIFramework:CreateSideTab(hostFrame, index, opts)
	if not hostFrame then return nil end
	opts = opts or {}
	local size = opts.size or 34
	local spacing = opts.spacing or 46
	local xOff = opts.xOffset ~= nil and opts.xOffset or -2
	local yOff = opts.yOffset ~= nil and opts.yOffset or (-44 - ((index or 1) - 1) * spacing)

	local tab = CreateFrame("Button", nil, hostFrame)
	tab:SetSize(size, size)
	tab._plbLevelOffset = 14
	local hostRank, maxLevel = ComputeHostStrataAndLevel(hostFrame, nil, 0)
	if tab.SetFrameStrata then pcall(tab.SetFrameStrata, tab, PromoteOverlayStrata(hostRank)) end
	tab:SetFrameLevel(math.max((hostFrame:GetFrameLevel() or 5) + 80, maxLevel + 35))
	tab:SetPoint("TOPLEFT", hostFrame, "TOPRIGHT", xOff, yOff)
	tab._baseX = xOff
	tab._baseY = yOff
	tab._host = hostFrame
	tab._isActive = false
	tab._plbSideTab = true

	-- Native WoW SpellBook right-edge bookmark backing (matches classic WoW UI seamlessly!)
	local bg = tab:CreateTexture(nil, "BACKGROUND")
	bg:SetTexture("Interface\\SpellBook\\SpellBook-SkillLineTab")
	local bgScale = size / 32
	bg:SetSize(math.floor(64 * bgScale + 0.5), math.floor(64 * bgScale + 0.5))
	bg:SetPoint("TOPLEFT", tab, "TOPLEFT", -math.floor(3 * bgScale + 0.5), math.floor(11 * bgScale + 0.5))
	tab.wowTabBg = bg

	-- Subtle dark icon frame inset inside the WoW bookmark
	local iconBorder = tab:CreateTexture(nil, "BORDER")
	iconBorder:SetPoint("TOPLEFT", tab, "TOPLEFT", 1, -1)
	iconBorder:SetPoint("BOTTOMRIGHT", tab, "BOTTOMRIGHT", -1, 1)
	if iconBorder.SetColorTexture then
		iconBorder:SetColorTexture(0.08, 0.06, 0.04, 0.85)
	else
		iconBorder:SetTexture("Interface\\Buttons\\WHITE8X8")
		iconBorder:SetVertexColor(0.08, 0.06, 0.04, 0.85)
	end

	-- Crisp WoW icon
	local icon = tab:CreateTexture(nil, "ARTWORK")
	icon:SetPoint("TOPLEFT", tab, "TOPLEFT", 2, -2)
	icon:SetPoint("BOTTOMRIGHT", tab, "BOTTOMRIGHT", -2, 2)
	icon:SetTexture(opts.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
	icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	tab.icon = icon

	-- Authentic WoW golden active-page checked highlight
	local checked = tab:CreateTexture(nil, "OVERLAY")
	checked:SetAllPoints(tab)
	checked:SetTexture("Interface\\Buttons\\CheckButtonHilight")
	checked:SetBlendMode("ADD")
	checked:Hide()
	tab.checkedTex = checked

	-- Hover glow (standard WoW square button highlight)
	local hl = tab:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints(icon)
	hl:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
	hl:SetBlendMode("ADD")
	hl:SetAlpha(0.65)

	-- Optional compact badge count in bottom-right corner
	local badgeBg = tab:CreateTexture(nil, "OVERLAY")
	badgeBg:SetSize(16, 13)
	badgeBg:SetPoint("BOTTOMRIGHT", tab, "BOTTOMRIGHT", 1, -1)
	if badgeBg.SetColorTexture then
		badgeBg:SetColorTexture(0.10, 0.42, 0.24, 0.96)
	else
		badgeBg:SetTexture("Interface\\Buttons\\WHITE8X8")
		badgeBg:SetVertexColor(0.10, 0.42, 0.24, 0.96)
	end
	badgeBg:Hide()
	tab.badgeBg = badgeBg

	local badgeText = tab:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	badgeText:SetPoint("CENTER", badgeBg, "CENTER", 0, 0)
	badgeText:SetTextColor(1, 0.96, 0.82, 1)
	badgeText:Hide()
	tab.badgeText = badgeText

	function tab:SetBadge(count, r, g, b)
		local n = tonumber(count) or 0
		if n > 0 then
			local txt = n > 99 and "99+" or tostring(n)
			self.badgeText:SetText(txt)
			self.badgeBg:SetWidth(n > 9 and 20 or 15)
			if r and g and b then
				if self.badgeBg.SetColorTexture then
					self.badgeBg:SetColorTexture(r, g, b, 0.96)
				else
					self.badgeBg:SetVertexColor(r, g, b, 0.96)
				end
			end
			self.badgeBg:Show()
			self.badgeText:Show()
		else
			self.badgeBg:Hide()
			self.badgeText:Hide()
		end
	end

	function tab:SetActiveState(active)
		self._isActive = active == true
		if self.checkedTex then
			self.checkedTex:SetShown(self._isActive)
		end
		if self.wowTabBg then
			if self._isActive then
				self.wowTabBg:SetVertexColor(1.0, 0.95, 0.78, 1.0)
			else
				self.wowTabBg:SetVertexColor(0.92, 0.88, 0.80, 1.0)
			end
		end
		if not (InCombatLockdown and InCombatLockdown() and self._host and self._host.IsProtected and self._host:IsProtected()) then
			self:ClearAllPoints()
			self:SetPoint("TOPLEFT", self._host, "TOPRIGHT", (self._baseX or -2) + (self._isActive and 2 or 0), self._baseY or -44)
		end
	end

	tab:SetScript("OnEnter", function(selfTab)
		if selfTab.wowTabBg and not selfTab._isActive then
			selfTab.wowTabBg:SetVertexColor(1.0, 0.96, 0.84, 1.0)
		end
		if GameTooltip and (opts.title or opts.tooltip) then
			GameTooltip:SetOwner(selfTab, "ANCHOR_RIGHT")
			GameTooltip:AddLine("|cffffd100" .. tostring(opts.title or "Pluribus") .. "|r", 1, 1, 1)
			if opts.tooltip then
				GameTooltip:AddLine(tostring(opts.tooltip), 0.92, 0.90, 0.82, true)
			end
			GameTooltip:Show()
		end
	end)

	tab:SetScript("OnLeave", function(selfTab)
		selfTab:SetActiveState(selfTab._isActive)
		if GameTooltip then GameTooltip:Hide() end
	end)

	tab:SetScript("OnMouseDown", function(selfTab)
		PluribusUIFramework:BringOwnerToFront(selfTab)
	end)

	if opts.onClick then
		tab:SetScript("OnClick", function(selfTab, mouseBtn)
			PluribusUIFramework:BringOwnerToFront(selfTab)
			opts.onClick(selfTab, mouseBtn)
		end)
	end

	return tab
end

-- ============================================================================
-- UNIFIED IN-MENU HOST PAGINATION (Side tabs switch pages INSIDE the open WoW
-- window instead of spawning separate floating windows!)
-- ============================================================================
local hostPagers = setmetatable({}, { __mode = "k" })

function PluribusUIFramework:GetOrCreateHostPager(hostFrame, hostKey, opts)
	if not hostFrame then return nil end
	if hostPagers[hostFrame] then return hostPagers[hostFrame] end
	opts = opts or {}

	local insetL = opts.insetLeft or 10
	local insetR = opts.insetRight or 10
	local insetT = opts.insetTop or 62
	local insetB = opts.insetBottom or 28

	-- Single embedded page frame overlaying the interior body of hostFrame (same window!)
	local overlay = CreateFrame("Frame", "PluribusHostPage_" .. tostring(hostKey or "win"), hostFrame, BACKDROP_TEMPLATE)
	overlay:SetPoint("TOPLEFT", hostFrame, "TOPLEFT", insetL, -insetT)
	overlay:SetPoint("BOTTOMRIGHT", hostFrame, "BOTTOMRIGHT", -insetR, insetB)
	local initHostRank, initMaxLvl = ComputeHostStrataAndLevel(hostFrame, overlay, 0)
	local initStrata = PromoteOverlayStrata(initHostRank)
	local initLevel = math.max((hostFrame:GetFrameLevel() or 5) + 70, initMaxLvl + 25)
	overlay:SetFrameStrata(initStrata)
	overlay:SetFrameLevel(initLevel)
	overlay:EnableMouse(true) -- Prevent clicks passing through to hidden native page underneath
	overlay._plbDrawer = true

	-- Solid opaque backing so underlying Blizzard split-pane dividers (e.g. CommunitiesFrame, CharacterModelFrame, TradeSkillFrame) never bleed through
	local solidBg = overlay:CreateTexture(nil, "BACKGROUND", nil, -8)
	solidBg:SetPoint("TOPLEFT", overlay, "TOPLEFT", 2, -2)
	solidBg:SetPoint("BOTTOMRIGHT", overlay, "BOTTOMRIGHT", -2, 2)
	if solidBg.SetColorTexture then
		solidBg:SetColorTexture(0.06, 0.07, 0.10, 1.0)
	end

	-- Classic WoW-harmonized dark parchment/stone interior panel with warm gold trim
	if overlay.SetBackdrop then
		overlay:SetBackdrop({
			bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = true, tileSize = 32, edgeSize = 14,
			insets = { left = 3, right = 3, top = 3, bottom = 3 },
		})
		overlay:SetBackdropColor(0.07, 0.08, 0.11, 1.0)
		overlay:SetBackdropBorderColor(0.76, 0.62, 0.30, 0.95)
	end

	-- Top pagination header strip inside the open menu
	local hdr = CreateFrame("Frame", nil, overlay)
	hdr:SetHeight(28)
	hdr:SetPoint("TOPLEFT", overlay, "TOPLEFT", 6, -6)
	hdr:SetPoint("TOPRIGHT", overlay, "TOPRIGHT", -6, -6)
	local hdrBg = hdr:CreateTexture(nil, "BACKGROUND")
	hdrBg:SetAllPoints(hdr)
	if hdrBg.SetColorTexture then
		hdrBg:SetColorTexture(0.14, 0.11, 0.07, 0.90)
	end
	local hdrLine = hdr:CreateTexture(nil, "ARTWORK")
	hdrLine:SetHeight(1)
	hdrLine:SetPoint("BOTTOMLEFT", hdr, "BOTTOMLEFT", 0, 0)
	hdrLine:SetPoint("BOTTOMRIGHT", hdr, "BOTTOMRIGHT", 0, 0)
	if hdrLine.SetColorTexture then
		hdrLine:SetColorTexture(0.76, 0.62, 0.30, 0.55)
	end

	local pageIcon = hdr:CreateTexture(nil, "ARTWORK")
	pageIcon:SetSize(18, 18)
	pageIcon:SetPoint("LEFT", hdr, "LEFT", 6, 0)
	pageIcon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

	local pageTitle = hdr:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	pageTitle:SetPoint("LEFT", pageIcon, "RIGHT", 6, 0)
	pageTitle:SetTextColor(1.0, 0.85, 0.25, 1)

	local pageCounter = hdr:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	pageCounter:SetPoint("RIGHT", hdr, "RIGHT", -84, 0)
	pageCounter:SetTextColor(0.84, 0.80, 0.68, 1)

	local backBtn = self:CreateButton(hdr, "< Zurück", 74, 20, function()
		if hostPagers[hostFrame] then
			hostPagers[hostFrame]:HidePage()
		end
	end)
	backBtn:SetPoint("RIGHT", hdr, "RIGHT", -4, 0)

	-- Dynamic interior scroll frame that adapts to hostFrame's exact width & height
	local bodyHolder = CreateFrame("Frame", nil, overlay)
	bodyHolder:SetPoint("TOPLEFT", hdr, "BOTTOMLEFT", 0, -4)
	bodyHolder:SetPoint("BOTTOMRIGHT", overlay, "BOTTOMRIGHT", -6, 6)

	local scroll = self:CreateScrollFrame(bodyHolder, "PluribusHostPageScroll_" .. tostring(hostKey or "win"), 300, 300)
	scroll:SetPoint("TOPLEFT", bodyHolder, "TOPLEFT", 0, 0)
	scroll:SetPoint("BOTTOMRIGHT", bodyHolder, "BOTTOMRIGHT", 0, 0)
	overlay.scroll = scroll
	overlay.scrollContent = scroll.content
	overlay.bodyHolder = bodyHolder
	overlay:Hide()

	local pager = {
		host = hostFrame,
		key = hostKey,
		overlay = overlay,
		pages = {},
		pageById = {},
		tabs = {},
		activePageId = nil,
		visibilityListeners = {},
		preferredY = opts.preferredY or -56,
		minYOffset = opts.minYOffset or -56,
		spacing = opts.spacing or 46,
		tabSize = opts.tabSize or 34,
	}

	local function NotifyVisibility(isShown, activeId)
		for _, fn in ipairs(pager.visibilityListeners) do
			pcall(fn, isShown, activeId)
		end
	end

	function pager:OnVisibilityChanged(fn)
		if type(fn) == "function" then
			table.insert(self.visibilityListeners, fn)
		end
	end

	function pager:GetActivePageId()
		return self.activePageId
	end

	function pager:HasPage(pageId)
		return self.pageById[pageId] ~= nil
	end

	function pager:RaiseOverlay()
		local targetStrata, targetLevel = PluribusUIFramework:RaiseOverlayAboveHost(overlay, hostFrame, self.tabs)
		if targetLevel then
			if hdr.SetFrameLevel then pcall(hdr.SetFrameLevel, hdr, targetLevel + 2) end
			if bodyHolder.SetFrameLevel then pcall(bodyHolder.SetFrameLevel, bodyHolder, targetLevel + 2) end
			if scroll.SetFrameLevel then pcall(scroll.SetFrameLevel, scroll, targetLevel + 3) end
			if scroll.content then
				ApplyOverlaySubtree(scroll.content, targetStrata, targetLevel + 5, 0)
			end
		end
		return targetStrata, targetLevel
	end

	function pager:SyncDimensions()
		local bw = math.max(240, (bodyHolder:GetWidth() or (hostFrame:GetWidth() or 360) - insetL - insetR - 12))
		local bh = math.max(200, (bodyHolder:GetHeight() or (hostFrame:GetHeight() or 420) - insetT - insetB - 44))
		if scroll.content then
			scroll.content:SetWidth(math.max(216, bw - 22))
		end
		return math.max(216, bw - 22), bh
	end

	function pager:HidePage()
		local wasShown = overlay:IsShown() or self.activePageId ~= nil
		self.activePageId = nil
		overlay:Hide()
		for _, pDef in ipairs(self.pages) do
			if pDef.tab then pDef.tab:SetActiveState(false) end
		end
		if wasShown then
			NotifyVisibility(false, nil)
		end
	end

	function pager:ShowPage(pageId, forceOpen)
		local pDef = self.pageById[pageId]
		if not pDef then return end
		if not forceOpen and self.activePageId == pageId and overlay:IsShown() then
			self:HidePage()
			return
		end
		self.activePageId = pageId
		for _, p in ipairs(self.pages) do
			if p.tab then p.tab:SetActiveState(p.id == pageId) end
		end
		pageIcon:SetTexture(pDef.icon or "Interface\\Icons\\INV_Misc_Book_09")
		pageTitle:SetText(tostring(pDef.title or "Pluribus"))
		local pageNum = 1
		for idx, p in ipairs(self.pages) do
			if p.id == pageId then pageNum = idx + 1 break end
		end
		pageCounter:SetText(string.format("Seite %d/%d", pageNum, #self.pages + 1))

		self:RaiseOverlay()
		overlay:Show()
		NotifyVisibility(true, pageId)

		local cw, ch = self:SyncDimensions()
		PluribusUIFramework:ClearContainer(scroll.content)
		if scroll.SetVerticalScroll then pcall(scroll.SetVerticalScroll, scroll, 0) end
		if pDef.render then
			pcall(pDef.render, scroll.content, cw, ch, function()
				if pager.activePageId == pageId and overlay:IsShown() then
					pager:RefreshActivePage()
				end
			end, overlay)
		end
		-- Re-raise entire rendered subtree (including scroll.content & newly created buttons/cards) strictly above native UI!
		self:RaiseOverlay()
		if C_Timer and C_Timer.After then
			C_Timer.After(0, function()
				if pager.activePageId == pageId and overlay:IsShown() then
					pager:RaiseOverlay()
				end
			end)
		end
	end

	function pager:OpenPage(pageId)
		self:ShowPage(pageId, true)
	end

	function pager:RefreshActivePage()
		if not self.activePageId or not overlay:IsShown() then return end
		local pDef = self.pageById[self.activePageId]
		if not pDef or not pDef.render then return end
		local cw, ch = self:SyncDimensions()
		PluribusUIFramework:ClearContainer(scroll.content)
		pcall(pDef.render, scroll.content, cw, ch, function()
			if pager.activePageId == pDef.id and overlay:IsShown() then
				pager:RefreshActivePage()
			end
		end, overlay)
		self:RaiseOverlay()
	end

	function pager:RelayoutTabs()
		if InCombatLockdown and InCombatLockdown() and hostFrame.IsProtected and hostFrame:IsProtected() then
			return
		end
		PluribusUIFramework:LayoutSideTabs(hostFrame, self.tabs, {
			preferredY = self.preferredY,
			minYOffset = self.minYOffset,
			spacing = self.spacing,
			size = self.tabSize,
			xOffset = -2,
		})
	end

	function pager:AddPage(pageDef)
		if not pageDef or not pageDef.id then return nil end
		if self.pageById[pageDef.id] then
			return self.pageById[pageDef.id].tab
		end
		local idx = #self.pages + 1
		local tab = PluribusUIFramework:CreateSideTab(hostFrame, idx, {
			icon = pageDef.icon,
			title = pageDef.title,
			tooltip = pageDef.tooltip,
			size = self.tabSize,
			spacing = self.spacing,
			xOffset = -2,
			onClick = function()
				if pageDef.onBeforeOpen then
					pcall(pageDef.onBeforeOpen)
				end
				pager:ShowPage(pageDef.id)
			end,
		})
		pageDef.tab = tab
		table.insert(self.pages, pageDef)
		self.pageById[pageDef.id] = pageDef
		table.insert(self.tabs, tab)
		self:RelayoutTabs()
		return tab
	end

	if hostFrame.HookScript then
		pcall(hostFrame.HookScript, hostFrame, "OnShow", function()
			pager:RelayoutTabs()
			if overlay:IsShown() then pager:RaiseOverlay() end
			if C_Timer and C_Timer.After then
				C_Timer.After(0.05, function()
					pager:RelayoutTabs()
					if overlay:IsShown() then pager:RaiseOverlay() end
				end)
				C_Timer.After(0.25, function()
					pager:RelayoutTabs()
					if overlay:IsShown() then pager:RaiseOverlay() end
				end)
			end
		end)
		pcall(hostFrame.HookScript, hostFrame, "OnMouseDown", function()
			if overlay:IsShown() then
				pager:RaiseOverlay()
			end
		end)
		pcall(hostFrame.HookScript, hostFrame, "OnHide", function()
			pager:HidePage()
		end)
	end

	-- Re-layout CharacterFrame side tabs whenever PaperDollFrame opens (SidebarTabs / RuneButton may appear dynamically!)
	if hostFrame == _G.CharacterFrame and _G.PaperDollFrame and _G.PaperDollFrame.HookScript then
		pcall(_G.PaperDollFrame.HookScript, _G.PaperDollFrame, "OnShow", function()
			pager:RelayoutTabs()
			if C_Timer and C_Timer.After then
				C_Timer.After(0.08, function() pager:RelayoutTabs() end)
			end
		end)
	end

	-- Switching any native Blizzard bottom tab on this host automatically returns to Page 1!
	if hooksecurefunc and _G.PanelTemplates_SetTab then
		pcall(hooksecurefunc, "PanelTemplates_SetTab", function(frame)
			if frame == hostFrame then
				if pager.activePageId then pager:HidePage() end
				pager:RelayoutTabs()
			end
		end)
	end
	if hooksecurefunc and hostFrame == _G.CharacterFrame and _G.CharacterFrame_ShowSubFrame then
		pcall(hooksecurefunc, "CharacterFrame_ShowSubFrame", function()
			if pager.activePageId then pager:HidePage() end
			pager:RelayoutTabs()
		end)
	end
	-- CommunitiesFrame (Guild & Communities) uses SetDisplayMode / SelectClub instead of PanelTemplates_SetTab
	if hooksecurefunc then
		if hostFrame.SetDisplayMode then
			pcall(hooksecurefunc, hostFrame, "SetDisplayMode", function()
				if pager.activePageId then pager:HidePage() end
			end)
		end
		if hostFrame.SelectClub then
			pcall(hooksecurefunc, hostFrame, "SelectClub", function()
				if pager.activePageId then pager:HidePage() end
			end)
		end
	end

	hostPagers[hostFrame] = pager
	return pager
end

-- Bagnon-style visual item icon slot with quality border, stack count, location badge & full WoW tooltip
-- itemData = { itemID, name, link, quality, icon, count, isBank, isSurplus, owner, extraTooltip }
function PluribusUIFramework:CreateItemSlot(parent, size, itemData, onClick)
	size = size or 38
	itemData = itemData or {}
	local slot = CreateFrame("Button", nil, parent, BACKDROP_TEMPLATE)
	slot:SetSize(size, size)
	slot:RegisterForClicks("LeftButtonUp", "RightButtonUp")

	local q = itemData.quality or 1
	local qr, qg, qb = 0.30, 0.38, 0.50
	if q >= 2 or q == 0 then
		if _G.PluribusUtils and _G.PluribusUtils.GetQualityRGB then
			qr, qg, qb = _G.PluribusUtils:GetQualityRGB(q)
		end
	end
	self:ApplyBackdrop(slot, 0.05, 0.07, 0.11, 0.96, qr, qg, qb, q >= 2 and 0.95 or 0.72)

	local iconTex = itemData.icon or (_G.PluribusUtils and _G.PluribusUtils:GetItemIcon(itemData.itemID)) or "Interface\\Icons\\INV_Misc_QuestionMark"
	local icon = slot:CreateTexture(nil, "ARTWORK")
	icon:SetPoint("TOPLEFT", slot, "TOPLEFT", 2, -2)
	icon:SetPoint("BOTTOMRIGHT", slot, "BOTTOMRIGHT", -2, 2)
	icon:SetTexture(iconTex)
	icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	slot.icon = icon

	local hl = slot:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints(icon)
	hl:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
	hl:SetBlendMode("ADD")
	hl:SetAlpha(0.45)

	-- Stack count in bottom-right
	local count = tonumber(itemData.count) or 1
	if count > 1 then
		local cntBg = slot:CreateTexture(nil, "OVERLAY")
		cntBg:SetPoint("BOTTOMRIGHT", slot, "BOTTOMRIGHT", -2, 2)
		cntBg:SetSize(count >= 100 and 24 or 17, 12)
		if cntBg.SetColorTexture then
			cntBg:SetColorTexture(0, 0, 0, 0.72)
		else
			cntBg:SetTexture("Interface\\Buttons\\WHITE8X8")
			cntBg:SetVertexColor(0, 0, 0, 0.72)
		end

		local cntLbl = slot:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
		cntLbl:SetPoint("BOTTOMRIGHT", slot, "BOTTOMRIGHT", -3, 3)
		cntLbl:SetText(tostring(count))
		cntLbl:SetTextColor(1, 1, 1, 1)
		slot.countText = cntLbl
	end

	-- Bank indicator badge (top-left blue B)
	if itemData.isBank then
		local bTag = slot:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		bTag:SetPoint("TOPLEFT", slot, "TOPLEFT", 3, -2)
		bTag:SetText("|cff60a5faB|r")
	end

	-- Guild surplus indicator pip (top-right emerald dot when a guildmate needs this surplus mat)
	if itemData.isSurplus then
		local pip = slot:CreateTexture(nil, "OVERLAY")
		pip:SetSize(7, 7)
		pip:SetPoint("TOPRIGHT", slot, "TOPRIGHT", -3, -3)
		if pip.SetColorTexture then
			pip:SetColorTexture(0.29, 0.87, 0.50, 1)
		else
			pip:SetTexture("Interface\\Buttons\\WHITE8X8")
			pip:SetVertexColor(0.29, 0.87, 0.50, 1)
		end
	end

	slot:SetScript("OnEnter", function(selfSlot)
		if GameTooltip then
			GameTooltip:SetOwner(selfSlot, "ANCHOR_RIGHT")
			local ok = _G.PluribusUtils and _G.PluribusUtils:SetTooltipItem(GameTooltip, itemData.itemID, itemData.link)
			if not ok then
				GameTooltip:AddLine(itemData.name or ("Item #" .. tostring(itemData.itemID or "?")), 1, 1, 1)
			end
			if itemData.extraTooltip then
				GameTooltip:AddLine(itemData.extraTooltip, 0.45, 0.82, 1.0, true)
			end
			GameTooltip:Show()
		end
	end)

	slot:SetScript("OnLeave", function()
		if GameTooltip then GameTooltip:Hide() end
	end)

	slot:SetScript("OnMouseDown", function(selfSlot)
		PluribusUIFramework:BringOwnerToFront(selfSlot)
	end)

	slot:SetScript("OnClick", function(selfSlot, mouseBtn)
		PluribusUIFramework:BringOwnerToFront(selfSlot)
		if IsShiftKeyDown and IsShiftKeyDown() and ChatEdit_InsertLink then
			local link = itemData.link
			if not link and itemData.itemID and _G.PluribusUtils then
				local _, resolvedLink = _G.PluribusUtils:GetItemInfo(itemData.itemID)
				link = resolvedLink
			end
			if link then
				pcall(ChatEdit_InsertLink, link)
				return
			end
		end
		if onClick then
			onClick(selfSlot, mouseBtn, itemData)
		end
	end)

	return slot
end

-- Create a zebra-striped hoverable list row
function PluribusUIFramework:CreateListRow(parent, width, height, index, onclick)
	local p = self.palette
	local row = CreateFrame("Button", nil, parent, BACKDROP_TEMPLATE)
	row:SetSize(width or 500, height or 26)
	local base = (index % 2 == 0) and p.rowAlt or p.panel
	self:ApplyBackdrop(row, base[1], base[2], base[3], base[4], p.border[1], p.border[2], p.border[3], 0.35)

	row:SetScript("OnEnter", function(selfRow)
		PluribusUIFramework:ApplyBackdrop(selfRow, p.rowHover[1], p.rowHover[2], p.rowHover[3], p.rowHover[4], p.accent[1], p.accent[2], p.accent[3], 0.8)
	end)
	row:SetScript("OnLeave", function(selfRow)
		PluribusUIFramework:ApplyBackdrop(selfRow, base[1], base[2], base[3], base[4], p.border[1], p.border[2], p.border[3], 0.35)
	end)
	row:SetScript("OnMouseDown", function(selfRow)
		PluribusUIFramework:BringOwnerToFront(selfRow)
	end)
	if onclick then
		row:SetScript("OnClick", function(selfRow, mouseBtn)
			PluribusUIFramework:BringOwnerToFront(selfRow)
			onclick(selfRow, mouseBtn)
		end)
	end
	return row
end

-- Sleek flat styled button with hover highlight
function PluribusUIFramework:CreateButton(parent, text, width, height, onclick, isPrimary)
	if type(onclick) == "string" then
		isPrimary = (onclick == "primary")
		onclick = nil
	end
	local p = self.palette
	local btn = CreateFrame("Button", nil, parent, BACKDROP_TEMPLATE)
	btn:SetSize(width or 110, height or 26)

	local base = isPrimary and p.accent or p.panel
	local hover = isPrimary and p.accentHover or p.rowHover
	self:ApplyBackdrop(btn, base[1], base[2], base[3], 1, p.border[1], p.border[2], p.border[3], 0.9)

	local fs = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	fs:SetPoint("CENTER")
	fs:SetText(text or "")
	if isPrimary then
		fs:SetTextColor(1, 1, 1, 1)
	else
		fs:SetTextColor(p.text[1], p.text[2], p.text[3], 1)
	end
	btn.label = fs

	btn:SetScript("OnEnter", function(selfBtn)
		PluribusUIFramework:ApplyBackdrop(selfBtn, hover[1], hover[2], hover[3], 1, p.accent[1], p.accent[2], p.accent[3], 1)
	end)
	btn:SetScript("OnLeave", function(selfBtn)
		local activeBase = selfBtn._isActive and p.accent or base
		PluribusUIFramework:ApplyBackdrop(selfBtn, activeBase[1], activeBase[2], activeBase[3], 1, p.border[1], p.border[2], p.border[3], 0.9)
	end)

	function btn:SetActiveState(active)
		self._isActive = active
		local bg = active and p.accent or base
		PluribusUIFramework:ApplyBackdrop(self, bg[1], bg[2], bg[3], 1, p.border[1], p.border[2], p.border[3], 0.9)
		if active then
			self.label:SetTextColor(1, 1, 1, 1)
		else
			self.label:SetTextColor(p.text[1], p.text[2], p.text[3], 1)
		end
	end

	btn:SetScript("OnMouseDown", function(selfBtn)
		PluribusUIFramework:BringOwnerToFront(selfBtn)
	end)

	if type(onclick) == "function" then
		btn:SetScript("OnClick", function(selfBtn, mouseBtn)
			PluribusUIFramework:BringOwnerToFront(selfBtn)
			onclick(selfBtn, mouseBtn)
		end)
	end

	return btn
end

function PluribusUIFramework:CreateLabel(parent, text, r, g, b, fontObject)
	local p = self.palette
	local label = parent:CreateFontString(nil, "OVERLAY", fontObject or "GameFontHighlightSmall")
	label:SetText(text or "")
	label:SetJustifyH("LEFT")
	label:SetTextColor(r or p.text[1], g or p.text[2], b or p.text[3], 1)
	return label
end

-- ============================================================================
-- UNIVERSAL ITEM (DRAG&DROP + LINK + AUTOCOMPLETE) & PLAYER AUTOCOMPLETE ENGINE
-- ============================================================================
local _focusedItemInput = nil
local _itemLinkHooked = false
local _acPopup = nil

local function EnsureChatLinkHook()
	if _itemLinkHooked then return end
	_itemLinkHooked = true
	if hooksecurefunc and _G.ChatEdit_InsertLink then
		hooksecurefunc("ChatEdit_InsertLink", function(text)
			if not text or text == "" then return end
			local box = _focusedItemInput
			if box and box.IsShown and box:IsShown() and box.HasFocus and box:HasFocus() then
				local itemID = tonumber(tostring(text):match("item:(%d+)"))
				local itemName = tostring(text):match("%[([^%]]+)%]") or (itemID and GetItemInfo and GetItemInfo(itemID)) or text
				local insertVal = (box._plbItemOpts and box._plbItemOpts.insertLink) and text or itemName
				box:SetText(insertVal)
				if box._plbItemOpts and box._plbItemOpts.onItemPicked then
					pcall(box._plbItemOpts.onItemPicked, itemID, text, itemName)
				end
				if _acPopup then _acPopup:Hide() end
			end
		end)
	end
end

local function GetAutocompletePopup()
	if _acPopup then return _acPopup end
	local f = CreateFrame("Frame", "PluribusUIAutocompleteMenu", UIParent, BACKDROP_TEMPLATE)
	f:SetSize(240, 28)
	f:SetFrameStrata("TOOLTIP")
	f:SetClampedToScreen(true)
	PluribusUIFramework:ApplyBackdrop(f, 0.05, 0.07, 0.12, 0.98, 0.25, 0.62, 0.92, 1)
	f.rows = {}
	for i = 1, 8 do
		local b = CreateFrame("Button", nil, f)
		b:SetHeight(22)
		b:SetPoint("TOPLEFT", 4, -4 - (i - 1) * 22)
		b:SetPoint("TOPRIGHT", -4, -4 - (i - 1) * 22)
		local hl = b:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints(b)
		hl:SetTexture("Interface\\Buttons\\WHITE8X8")
		hl:SetVertexColor(0.22, 0.56, 0.88, 0.28)
		local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		fs:SetPoint("LEFT", 6, 0)
		fs:SetPoint("RIGHT", -6, 0)
		fs:SetJustifyH("LEFT")
		if fs.SetWordWrap then fs:SetWordWrap(false) end
		b.label = fs
		b:SetScript("OnClick", function(selfBtn)
			local owner = f.owner
			local rec = selfBtn.rec
			if owner and rec then
				owner._plbSuppressAC = true
				owner:SetText(rec.insertText or rec.label or "")
				owner._plbSuppressAC = false
				if owner._plbItemOpts and owner._plbItemOpts.onItemPicked and rec.kind == "item" then
					pcall(owner._plbItemOpts.onItemPicked, rec.itemID, rec.itemLink, rec.itemName)
				elseif owner._plbPlayerOpts and owner._plbPlayerOpts.onPlayerPicked and rec.kind == "player" then
					pcall(owner._plbPlayerOpts.onPlayerPicked, rec.insertText)
				end
				if owner.ClearFocus then owner:ClearFocus() end
			end
			f:Hide()
		end)
		b:Hide()
		f.rows[i] = b
	end
	f:Hide()
	_acPopup = f
	return f
end

local QUALITY_HEX = {
	[0] = "|cff9d9d9d", [1] = "|cffffffff", [2] = "|cff1eff00",
	[3] = "|cff0070dd", [4] = "|cffa335ee", [5] = "|cffff8000",
}

local function CollectItemSuggestions(query, maxResults)
	local q = string.lower(tostring(query or ""):match("^%s*(.-)%s*$") or "")
	if #q < 2 then return {} end
	local out, seen = {}, {}
	local limit = maxResults or 8

	local function addItem(name, iid, link, qual, sourceTag)
		if not name or name == "" then return end
		local low = string.lower(name)
		if not low:find(q, 1, true) then return end
		if seen[low] then return end
		seen[low] = true
		local qHex = QUALITY_HEX[tonumber(qual) or 1] or "|cffffffff"
		local tag = sourceTag and (" |cff64748b(" .. sourceTag .. ")|r") or ""
		table.insert(out, {
			kind = "item",
			itemID = tonumber(iid),
			itemLink = link,
			itemName = name,
			insertText = name,
			label = qHex .. name .. "|r" .. tag,
			starts = (low:sub(1, #q) == q) and 0 or 1,
		})
	end

	-- 1) Bags (fastest + most relevant!)
	local getSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
	local getLink = (C_Container and C_Container.GetContainerItemLink) or GetContainerItemLink
	if getSlots and getLink then
		for bag = 0, 4 do
			for s = 1, (getSlots(bag) or 0) do
				local link = getLink(bag, s)
				if link then
					local iid = tonumber(link:match("item:(%d+)"))
					local name, _, qual
					if _G.PluribusUtils and _G.PluribusUtils.GetItemInfo then
						name, _, qual = _G.PluribusUtils:GetItemInfo(link)
					elseif C_Item and C_Item.GetItemInfo then
						name, _, qual = C_Item.GetItemInfo(link)
					elseif GetItemInfo then
						name, _, qual = GetItemInfo(link)
					end
					name = name or link:match("%[([^%]]+)%]")
					addItem(name, iid, link, qual, "Tasche")
				end
			end
		end
	end

	-- 2) PluribusCoreDB.DataDump.items
	local ddItems = _G.PluribusCoreDB and _G.PluribusCoreDB.DataDump and _G.PluribusCoreDB.DataDump.items
	if type(ddItems) == "table" then
		for iid, rec in pairs(ddItems) do
			if type(rec) == "table" and rec.name then
				addItem(rec.name, iid, nil, rec.q or rec.quality, "Dump")
				if #out >= limit * 3 then break end
			end
		end
	end

	-- 3) PluribusDB.Items (uses lazy O(k) bigram search index when available)
	local pdb = _G.PluribusDB
	if type(pdb) == "table" and #out < limit * 2 then
		if type(pdb.FindByName) == "function" then
			local hits = pdb:FindByName("item", q, limit * 4)
			for _, hit in ipairs(hits) do
				local rec = hit.data
				if type(rec) == "table" and rec.name then
					addItem(rec.name, hit.id, nil, rec.q or rec.quality, "DB")
					if #out >= limit * 4 then break end
				end
			end
		elseif type(pdb.Items) == "table" then
			for iid, rec in pairs(pdb.Items) do
				local name, qual
				if type(rec) == "table" then
					name, qual = rec.name, rec.q or rec.quality
				elseif type(rec) == "string" then
					local qStr, _, nStr = string.match(rec, "^(%d*)|(%d*)|(.*)$")
					name, qual = nStr or rec, tonumber(qStr)
				end
				if name then
					addItem(name, iid, nil, qual, "DB")
					if #out >= limit * 4 then break end
				end
			end
		end
	end

	-- 4) Auction Price DB
	local hiveDB = _G.PluribusHive and _G.PluribusHive.GetDB and _G.PluribusHive:GetDB()
	if hiveDB and type(hiveDB.prices) == "table" and #out < limit * 2 then
		for iid, pr in pairs(hiveDB.prices) do
			if type(pr) == "table" and pr.name then
				addItem(pr.name, iid, nil, pr.quality, "AH")
				if #out >= limit * 4 then break end
			end
		end
	end

	table.sort(out, function(a, b)
		if a.starts ~= b.starts then return a.starts < b.starts end
		return (a.itemName or "") < (b.itemName or "")
	end)
	while #out > limit do table.remove(out) end
	return out
end

local function CollectPlayerSuggestions(query, maxResults)
	local q = string.lower(tostring(query or ""):match("^%s*(.-)%s*$") or "")
	if #q < 1 then return {} end
	local out, seen = {}, {}
	local limit = maxResults or 8

	local function addPlayer(rawName, tag)
		if not rawName or rawName == "" then return end
		local short = tostring(rawName):gsub("%-.*$", "")
		local low = string.lower(short)
		if not low:find(q, 1, true) then return end
		if seen[low] then return end
		seen[low] = true
		table.insert(out, {
			kind = "player",
			insertText = short,
			label = "|cff38bdf8" .. short .. "|r" .. (tag and (" |cff64748b(" .. tag .. ")|r") or ""),
			starts = (low:sub(1, #q) == q) and 0 or 1,
		})
	end

	-- 1) Current Target (if player)
	if UnitExists and UnitExists("target") and UnitIsPlayer and UnitIsPlayer("target") then
		addPlayer(UnitName("target"), "Ziel")
	end

	-- 2) Party / Raid
	if IsInRaid and IsInRaid() then
		for i = 1, (GetNumGroupMembers and GetNumGroupMembers() or 0) do
			local n = GetRaidRosterInfo and GetRaidRosterInfo(i)
			if n then addPlayer(n, "Raid") end
		end
	elseif IsInGroup and IsInGroup() then
		for i = 1, 4 do
			if UnitExists and UnitExists("party" .. i) then
				addPlayer(UnitName("party" .. i), "Gruppe")
			end
		end
	end

	-- 3) Guild Roster
	if IsInGuild and IsInGuild() and GetNumGuildMembers and GetGuildRosterInfo then
		local total = GetNumGuildMembers() or 0
		for i = 1, math.min(total, 500) do
			local n, _, _, lvl, _, _, _, _, online = GetGuildRosterInfo(i)
			if n then addPlayer(n, online and "Gilde · Online" or "Gilde") end
		end
	end

	-- 4) Friends List
	if C_FriendList and C_FriendList.GetNumFriends and C_FriendList.GetFriendInfoByIndex then
		for i = 1, (C_FriendList.GetNumFriends() or 0) do
			local info = C_FriendList.GetFriendInfoByIndex(i)
			if info and info.name then addPlayer(info.name, "Freund") end
		end
	elseif GetNumFriends and GetFriendInfo then
		for i = 1, (GetNumFriends() or 0) do
			local n = GetFriendInfo(i)
			if n then addPlayer(n, "Freund") end
		end
	end

	-- 5) Known Hive Members / Alts
	local hiveDB = _G.PluribusHive and _G.PluribusHive.GetDB and _G.PluribusHive:GetDB()
	if hiveDB and type(hiveDB.members) == "table" then
		for nameKey in pairs(hiveDB.members) do addPlayer(nameKey, "Gilde") end
	end
	if hiveDB and type(hiveDB.alts) == "table" then
		for altKey in pairs(hiveDB.alts) do addPlayer(altKey, "Twink") end
	end

	table.sort(out, function(a, b)
		if a.starts ~= b.starts then return a.starts < b.starts end
		return (a.insertText or "") < (b.insertText or "")
	end)
	while #out > limit do table.remove(out) end
	return out
end

local function ShowAutocompleteFor(input, items)
	local pop = GetAutocompletePopup()
	if not items or #items == 0 or not input:HasFocus() then
		if pop.owner == input then pop:Hide() end
		return
	end
	pop.owner = input
	pop:ClearAllPoints()
	pop:SetPoint("TOPLEFT", input, "BOTTOMLEFT", 0, -2)
	pop:SetWidth(math.max(220, input:GetWidth() or 220))
	local n = math.min(#items, #pop.rows)
	pop:SetHeight(n * 22 + 8)
	for i = 1, #pop.rows do
		local b = pop.rows[i]
		if i <= n then
			b.rec = items[i]
			b.label:SetText(items[i].label or items[i].insertText or "")
			b:Show()
		else
			b.rec = nil
			b:Hide()
		end
	end
	pop:Show()
end

function PluribusUIFramework:AttachItemInput(input, opts)
	if not input or input._plbItemAttached then return input end
	input._plbItemAttached = true
	input._plbItemOpts = type(opts) == "table" and opts or {}
	EnsureChatLinkHook()

	local function AcceptCursorItem(selfBox)
		if not GetCursorInfo then return false end
		local cType, itemID, itemLink = GetCursorInfo()
		if cType == "item" then
			local itemName = (itemLink and itemLink:match("%[([^%]]+)%]")) or (itemID and GetItemInfo and GetItemInfo(itemID)) or tostring(itemID or "")
			local val = selfBox._plbItemOpts.insertLink and (itemLink or itemName) or itemName
			selfBox._plbSuppressAC = true
			selfBox:SetText(val)
			selfBox._plbSuppressAC = false
			if ClearCursor then ClearCursor() end
			if selfBox._plbItemOpts.onItemPicked then
				pcall(selfBox._plbItemOpts.onItemPicked, itemID, itemLink, itemName)
			end
			if _acPopup then _acPopup:Hide() end
			return true
		end
		return false
	end

	local function SafeHook(box, script, fn)
		if not box or not box.HookScript then return end
		if box.HasScript and not box:HasScript(script) then return end
		pcall(box.HookScript, box, script, fn)
	end

	SafeHook(input, "OnReceiveDrag", function(selfBox) AcceptCursorItem(selfBox) end)
	SafeHook(input, "OnMouseUp", function(selfBox) AcceptCursorItem(selfBox) end)
	SafeHook(input, "OnEditFocusGained", function(selfBox) _focusedItemInput = selfBox end)
	SafeHook(input, "OnEditFocusLost", function(selfBox)
		if _focusedItemInput == selfBox then _focusedItemInput = nil end
		if C_Timer and C_Timer.After then
			C_Timer.After(0.18, function()
				if _acPopup and _acPopup.owner == selfBox and not selfBox:HasFocus() then _acPopup:Hide() end
			end)
		end
	end)
	SafeHook(input, "OnTextChanged", function(selfBox, isUser)
		if selfBox._plbSuppressAC then return end
		if isUser == false then return end
		local txt = selfBox:GetText() or ""
		if txt:find("|Hitem:", 1, true) then
			if _acPopup and _acPopup.owner == selfBox then _acPopup:Hide() end
			return
		end
		ShowAutocompleteFor(selfBox, CollectItemSuggestions(txt, 8))
	end)
	SafeHook(input, "OnTabPressed", function(selfBox)
		if _acPopup and _acPopup:IsShown() and _acPopup.owner == selfBox and _acPopup.rows[1] and _acPopup.rows[1]:IsShown() then
			_acPopup.rows[1]:Click()
		end
	end)
	return input
end

function PluribusUIFramework:AttachPlayerInput(input, opts)
	if not input or input._plbPlayerAttached then return input end
	input._plbPlayerAttached = true
	input._plbPlayerOpts = type(opts) == "table" and opts or {}

	local function SafeHook(box, script, fn)
		if not box or not box.HookScript then return end
		if box.HasScript and not box:HasScript(script) then return end
		pcall(box.HookScript, box, script, fn)
	end

	SafeHook(input, "OnEditFocusLost", function(selfBox)
		if C_Timer and C_Timer.After then
			C_Timer.After(0.18, function()
				if _acPopup and _acPopup.owner == selfBox and not selfBox:HasFocus() then _acPopup:Hide() end
			end)
		end
	end)
	SafeHook(input, "OnTextChanged", function(selfBox, isUser)
		if selfBox._plbSuppressAC then return end
		if isUser == false then return end
		ShowAutocompleteFor(selfBox, CollectPlayerSuggestions(selfBox:GetText() or "", 8))
	end)
	SafeHook(input, "OnTabPressed", function(selfBox)
		if _acPopup and _acPopup:IsShown() and _acPopup.owner == selfBox and _acPopup.rows[1] and _acPopup.rows[1]:IsShown() then
			_acPopup.rows[1]:Click()
		end
	end)
	return input
end

function PluribusUIFramework:CreateInputBox(parent, width, height, onchange, opts)
	local placeholderText = nil
	if type(onchange) == "string" then
		placeholderText = onchange
		onchange = nil
	elseif type(opts) == "table" and type(opts.placeholder) == "string" then
		placeholderText = opts.placeholder
	end

	local p = self.palette
	local input = CreateFrame("EditBox", nil, parent, BACKDROP_TEMPLATE)
	input:SetSize(width or 160, height or 24)
	input:SetAutoFocus(false)
	input:SetFontObject("ChatFontNormal")
	input:SetTextInsets(6, 6, 0, 0)
	self:ApplyBackdrop(input, 0.04, 0.06, 0.09, 1, p.border[1], p.border[2], p.border[3], 1)

	local placeholderFS = nil
	if placeholderText and placeholderText ~= "" then
		placeholderFS = input:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		placeholderFS:SetPoint("LEFT", input, "LEFT", 7, 0)
		placeholderFS:SetPoint("RIGHT", input, "RIGHT", -7, 0)
		if placeholderFS.SetJustifyH then placeholderFS:SetJustifyH("LEFT") end
		if placeholderFS.SetWordWrap then placeholderFS:SetWordWrap(false) end
		placeholderFS:SetTextColor(0.50, 0.58, 0.68, 0.85)
		placeholderFS:SetText(placeholderText)
		input.placeholder = placeholderFS
	end

	local function UpdatePlaceholder(selfBox)
		if not placeholderFS then return end
		local txt = (selfBox and selfBox.GetText and selfBox:GetText()) or ""
		local hasFocus = (selfBox and selfBox.HasFocus and selfBox:HasFocus()) or false
		if txt ~= "" or hasFocus then
			placeholderFS:Hide()
		else
			placeholderFS:Show()
		end
	end

	input:SetScript("OnMouseDown", function(selfBox)
		PluribusUIFramework:BringOwnerToFront(selfBox)
	end)
	input:SetScript("OnEscapePressed", function(selfBox)
		if _acPopup and _acPopup.owner == selfBox then _acPopup:Hide() end
		selfBox:ClearFocus()
	end)
	input:SetScript("OnEnterPressed", function(selfBox)
		if _acPopup and _acPopup:IsShown() and _acPopup.owner == selfBox and _acPopup.rows[1] and _acPopup.rows[1]:IsShown() then
			_acPopup.rows[1]:Click()
			return
		end
		selfBox:ClearFocus()
	end)

	if placeholderFS then
		input:SetScript("OnEditFocusGained", function(selfBox)
			UpdatePlaceholder(selfBox)
		end)
		input:SetScript("OnEditFocusLost", function(selfBox)
			UpdatePlaceholder(selfBox)
		end)
	end

	if type(onchange) == "function" then
		input:SetScript("OnTextChanged", function(selfBox, isUser)
			UpdatePlaceholder(selfBox)
			onchange(selfBox, isUser)
		end)
	elseif placeholderFS then
		input:SetScript("OnTextChanged", function(selfBox)
			UpdatePlaceholder(selfBox)
		end)
	end

	-- Expose convenient methods directly on every created input box
	function input:AttachItemInput(o) return PluribusUIFramework:AttachItemInput(self, o) end
	function input:AttachPlayerInput(o) return PluribusUIFramework:AttachPlayerInput(self, o) end

	local mode = (type(opts) == "string" and opts) or (type(opts) == "table" and opts.mode) or nil
	if mode == "item" then
		self:AttachItemInput(input, opts)
	elseif mode == "player" then
		self:AttachPlayerInput(input, opts)
	elseif (width or 160) >= 110 and opts ~= false then
		-- Every non-numeric wide input automatically supports Drag & Drop + Shift-Click Item Linking!
		-- Guard HookScript via HasScript + pcall because Classic Era EditBox does not support OnReceiveDrag.
		EnsureChatLinkHook()
		local function SafeHook(box, script, fn)
			if not box or not box.HookScript then return end
			if box.HasScript and not box:HasScript(script) then return end
			pcall(box.HookScript, box, script, fn)
		end
		local function TryAcceptCursorItem(selfBox)
			if not GetCursorInfo then return end
			local cType, itemID, itemLink = GetCursorInfo()
			if cType == "item" then
				local itemName = (itemLink and itemLink:match("%[([^%]]+)%]")) or (itemID and GetItemInfo and GetItemInfo(itemID)) or tostring(itemID or "")
				selfBox:SetText(itemName)
				if ClearCursor then ClearCursor() end
			end
		end
		SafeHook(input, "OnReceiveDrag", TryAcceptCursorItem)
		SafeHook(input, "OnMouseUp", TryAcceptCursorItem)
		SafeHook(input, "OnEditFocusGained", function(selfBox) _focusedItemInput = selfBox end)
		SafeHook(input, "OnEditFocusLost", function(selfBox)
			if _focusedItemInput == selfBox then _focusedItemInput = nil end
		end)
	end

	return input
end

function PluribusUIFramework:CreateEditBox(parent, width, height, onchange, opts)
	return self:CreateInputBox(parent, width, height, onchange, opts)
end

function PluribusUIFramework:CreateDropdown(parent, options, selected, onchange)
	local dropdown = CreateFrame("Frame", nil, parent, "UIDropDownMenuTemplate")
	local function DropdownInit(_, level)
		for _, option in ipairs(options or {}) do
			local info = UIDropDownMenu_CreateInfo()
			info.text = option
			info.value = option
			info.func = function()
				UIDropDownMenu_SetSelectedValue(dropdown, option)
				if onchange then onchange(option) end
			end
			UIDropDownMenu_AddButton(info, level)
		end
	end
	UIDropDownMenu_Initialize(dropdown, DropdownInit)
	UIDropDownMenu_SetSelectedValue(dropdown, selected or (options and options[1]))
	return dropdown
end

-- Taint-free flat obsidian skinning for native Blizzard Container / Bank / GuildBank ItemButtons.
-- NEVER writes custom Lua fields onto the secure ItemButton itself!
function PluribusUIFramework:SkinFlatItemSlot(btn, overlay)
	if not btn then return end
	local p = self.palette
	local btnName = btn.GetName and btn:GetName() or nil

	-- Hide Blizzard's beveled classic quickslot / parchment normal & border textures
	local nt = (btn.GetNormalTexture and btn:GetNormalTexture()) or (btnName and _G[btnName .. "NormalTexture"])
	if nt then
		pcall(nt.SetTexture, nt, nil)
		pcall(nt.SetAlpha, nt, 0)
	end
	for _, region in ipairs({
		btn.IconBorder,
		btn.SlotBackground,
		btn.BattlepayItemTexture,
		btn.NewItemTexture,
		btn.BagIndicator,
		btnName and _G[btnName .. "IconQuestTexture"],
	}) do
		if region and region.SetAlpha then
			pcall(region.SetAlpha, region, 0)
		end
	end

	-- Flat obsidian backing painted cleanly on btn BACKGROUND (sublevel -8), NEVER on overlay
	-- (overlay sits at a higher FrameLevel than btn, so painting slotBg on overlay would hide item icons!)
	local slotBg = btn:CreateTexture(nil, "BACKGROUND", nil, -8)
	slotBg:SetPoint("TOPLEFT", btn, "TOPLEFT", 1, -1)
	slotBg:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -1, 1)
	if slotBg.SetColorTexture then
		slotBg:SetColorTexture(p.bg[1] * 0.85, p.bg[2] * 0.85, p.bg[3] * 0.95, 0.94)
	else
		slotBg:SetTexture("Interface\\Buttons\\WHITE8X8")
		slotBg:SetVertexColor(p.bg[1] * 0.85, p.bg[2] * 0.85, p.bg[3] * 0.95, 0.94)
	end

	-- Crop & inset item icon so rounded Blizzard icon corners never peek out, keeping icon cleanly above slotBg
	local icon = btn.icon or btn.Icon or (btnName and _G[btnName .. "IconTexture"])
	if icon then
		pcall(icon.SetDrawLayer, icon, "ARTWORK", 1)
		pcall(icon.SetTexCoord, icon, 0.08, 0.92, 0.08, 0.92)
		pcall(icon.ClearAllPoints, icon)
		pcall(icon.SetPoint, icon, "TOPLEFT", btn, "TOPLEFT", 2, -2)
		pcall(icon.SetPoint, icon, "BOTTOMRIGHT", btn, "BOTTOMRIGHT", -2, 2)
		pcall(icon.SetAlpha, icon, 1)
		pcall(icon.Show, icon)
	end

	-- Replace classic golden highlight square with subtle flat cyan hover glow
	local hl = btn.GetHighlightTexture and btn:GetHighlightTexture()
	if hl then
		pcall(hl.ClearAllPoints, hl)
		pcall(hl.SetPoint, hl, "TOPLEFT", btn, "TOPLEFT", 2, -2)
		pcall(hl.SetPoint, hl, "BOTTOMRIGHT", btn, "BOTTOMRIGHT", -2, 2)
		if hl.SetColorTexture then
			pcall(hl.SetColorTexture, hl, 0.22, 0.74, 0.97, 0.22)
		else
			pcall(hl.SetTexture, hl, "Interface\\Buttons\\WHITE8X8")
			pcall(hl.SetVertexColor, hl, 0.22, 0.74, 0.97, 0.22)
		end
	end
end

-- Skin Blizzard's UIPanelScrollFrame scrollbar into a sleek flat obsidian rail (zero classic parchment chrome!)
function PluribusUIFramework:SkinScrollBar(scrollBar, uniqueName)
	if not scrollBar then return end
	local p = self.palette
	local sbName = scrollBar.GetName and scrollBar:GetName() or (uniqueName and (uniqueName .. "ScrollBar")) or nil

	-- Hide any classic textured track art regions
	if scrollBar.GetRegions then
		for _, reg in ipairs({ scrollBar:GetRegions() }) do
			if reg and reg.GetObjectType and reg:GetObjectType() == "Texture" then
				pcall(reg.SetAlpha, reg, 0)
			end
		end
	end

	scrollBar:SetWidth(12)
	self:ApplyBackdrop(scrollBar, 0.04, 0.06, 0.10, 0.88, p.border[1], p.border[2], p.border[3], 0.55)

	local thumb = (scrollBar.GetThumbTexture and scrollBar:GetThumbTexture()) or (sbName and _G[sbName .. "ThumbTexture"])
	if thumb then
		thumb:SetWidth(8)
		if thumb.SetColorTexture then
			thumb:SetColorTexture(p.accent[1], p.accent[2], p.accent[3], 0.82)
		else
			thumb:SetTexture("Interface\\Buttons\\WHITE8X8")
			thumb:SetVertexColor(p.accent[1], p.accent[2], p.accent[3], 0.82)
		end
		thumb:SetAlpha(1)
	end

	local upBtn = scrollBar.ScrollUpButton or (sbName and _G[sbName .. "ScrollUpButton"])
	local downBtn = scrollBar.ScrollDownButton or (sbName and _G[sbName .. "ScrollDownButton"])
	local function SkinArrowBtn(ab, glyph)
		if not ab then return end
		ab:SetSize(12, 12)
		if ab.GetNormalTexture and ab:GetNormalTexture() then ab:GetNormalTexture():SetAlpha(0) end
		if ab.GetPushedTexture and ab:GetPushedTexture() then ab:GetPushedTexture():SetAlpha(0) end
		if ab.GetDisabledTexture and ab:GetDisabledTexture() then ab:GetDisabledTexture():SetAlpha(0) end
		if ab.GetHighlightTexture and ab:GetHighlightTexture() then ab:GetHighlightTexture():SetAlpha(0) end
		self:ApplyBackdrop(ab, p.panel[1], p.panel[2], p.panel[3], 0.95, p.border[1], p.border[2], p.border[3], 0.7)
		if not ab._plbGlyph then
			local fs = ab:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			fs:SetPoint("CENTER", ab, "CENTER", 0, 0)
			fs:SetText(glyph)
			fs:SetTextColor(p.muted[1], p.muted[2], p.muted[3], 1)
			ab._plbGlyph = fs
		end
	end
	SkinArrowBtn(upBtn, "^")
	SkinArrowBtn(downBtn, "v")
end

function PluribusUIFramework:CreateScrollFrame(parent, name, width, height)
	-- Append unique sequence suffix so UIPanelScrollFrameTemplate scrollbar globals NEVER collide on tab switches
	self._scrollSeq = (self._scrollSeq or 0) + 1
	local uniqueName = tostring(name or "PluribusScroll") .. "_" .. tostring(self._scrollSeq)
	local scroll = CreateFrame("ScrollFrame", uniqueName, parent, "UIPanelScrollFrameTemplate")
	scroll:SetSize(width, height)
	local sb = scroll.ScrollBar or _G[uniqueName .. "ScrollBar"]
	if sb then
		self:SkinScrollBar(sb, uniqueName)
	end
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(math.max(40, (width or 300) - 24), math.max(40, height or 200))
	scroll:SetScrollChild(content)
	scroll:Show()
	content:Show()
	scroll.content = content
	return scroll
end

-- True Windowed Virtual Scroll List:
-- Instantiates ONLY visible viewport row frames lazily on demand (O(visible) frames total
-- regardless of whether backing data has 50 or 50,000 items), supports smooth mouse wheel
-- and draggable proportional scrollbar, and defers heavy live hydration during rapid drags.
function PluribusUIFramework:CreateVirtualScrollList(parent, opts)
	opts = opts or {}
	local p = self.palette
	local width = tonumber(opts.width) or 724
	local height = tonumber(opts.height) or 290
	local rowHeight = tonumber(opts.rowHeight) or 34
	local rowGap = tonumber(opts.rowGap) or 2
	local stride = math.max(1, rowHeight + rowGap)
	local padTop = tonumber(opts.padTop) or 2
	local scrollBarWidth = tonumber(opts.scrollBarWidth) or 16
	local wheelStep = tonumber(opts.wheelStep) or 3
	local shiftWheelStep = tonumber(opts.shiftWheelStep) or 12
	local visibleCount = math.max(1, math.floor((height - padTop) / stride))
	local rowWidth = math.max(80, width - scrollBarWidth - 8)

	local viewport = CreateFrame("Frame", nil, parent)
	viewport:SetSize(width, height)
	viewport:EnableMouseWheel(true)
	if viewport.SetClipsChildren then
		viewport:SetClipsChildren(true)
	end

	-- Compact themed vertical scrollbar rail (up btn + slider + down btn)
	local upBtn = self:CreateButton(viewport, "^", scrollBarWidth, 16, nil)
	upBtn:SetPoint("TOPRIGHT", viewport, "TOPRIGHT", -2, -2)

	local downBtn = self:CreateButton(viewport, "v", scrollBarWidth, 16, nil)
	downBtn:SetPoint("BOTTOMRIGHT", viewport, "BOTTOMRIGHT", -2, 2)

	local trackHeight = math.max(32, height - 40)
	local slider = CreateFrame("Slider", nil, viewport, BACKDROP_TEMPLATE)
	slider:SetOrientation("VERTICAL")
	slider:SetWidth(scrollBarWidth)
	slider:SetPoint("TOPRIGHT", upBtn, "BOTTOMRIGHT", 0, -2)
	slider:SetPoint("BOTTOMRIGHT", downBtn, "TOPRIGHT", 0, 2)
	self:ApplyBackdrop(slider, 0.04, 0.06, 0.10, 0.92, p.border[1], p.border[2], p.border[3], 0.55)
	slider:SetMinMaxValues(0, 0)
	slider:SetValueStep(1)
	if slider.SetObeyStepOnDrag then
		slider:SetObeyStepOnDrag(true)
	end
	slider:SetValue(0)
	slider:EnableMouse(true)

	local thumb = slider:CreateTexture(nil, "OVERLAY")
	if thumb.SetColorTexture then
		thumb:SetColorTexture(p.accent[1], p.accent[2], p.accent[3], 0.88)
	else
		thumb:SetTexture("Interface\\Buttons\\WHITE8X8")
		thumb:SetVertexColor(p.accent[1], p.accent[2], p.accent[3], 0.88)
	end
	thumb:SetSize(math.max(8, scrollBarWidth - 4), 28)
	slider:SetThumbTexture(thumb)

	local dataList = {}
	local dataGen = 0
	local currentOffset = 0
	local lastRenderedOffset = -1
	local lastRenderedGen = -1
	local lastRenderedCount = -1
	local suppressSlider = false
	local isDragging = false
	local rowPool = {}
	local shownCount = 0

	-- Settle timer: after rapid scrollbar drag stops for 0.06s, hydrate live metadata on visible rows
	local settleFrame = CreateFrame("Frame", nil, viewport)
	settleFrame:Hide()
	local settleRem = 0
	local function HydrateVisibleAfterSettle()
		local total = #dataList
		local visEnd = math.min(total, currentOffset + visibleCount)
		if opts.bindRow then
			for slotIdx = 1, shownCount do
				local dataIdx = currentOffset + slotIdx
				local row = rowPool[slotIdx]
				local item = dataList[dataIdx]
				if row and item and row:IsShown() then
					opts.bindRow(row, item, dataIdx, slotIdx, false)
				end
			end
		end
		if opts.onSettle then
			opts.onSettle(currentOffset, total > 0 and (currentOffset + 1) or 0, visEnd, total)
		end
	end

	settleFrame:SetScript("OnUpdate", function(sf, elapsed)
		settleRem = settleRem - (elapsed or 0)
		if settleRem <= 0 then
			sf:Hide()
			if viewport:IsVisible() then
				HydrateVisibleAfterSettle()
			end
		end
	end)

	local function ScheduleSettle()
		settleRem = 0.06
		settleFrame:Show()
	end

	local function SyncScrollBar()
		local total = #dataList
		local maxOffset = math.max(0, total - visibleCount)
		if currentOffset > maxOffset then currentOffset = maxOffset end
		if currentOffset < 0 then currentOffset = 0 end

		suppressSlider = true
		slider:SetMinMaxValues(0, maxOffset)
		slider:SetValue(currentOffset)
		suppressSlider = false

		local scrollable = maxOffset > 0
		if scrollable then
			local ratio = math.min(1, visibleCount / math.max(1, total))
			local th = math.max(22, math.min(trackHeight - 4, math.floor(trackHeight * ratio)))
			thumb:SetHeight(th)
			slider:SetAlpha(1)
			slider:EnableMouse(true)
			upBtn:SetAlpha(currentOffset > 0 and 1 or 0.4)
			downBtn:SetAlpha(currentOffset < maxOffset and 1 or 0.4)
		else
			thumb:SetHeight(math.max(22, trackHeight - 4))
			slider:SetAlpha(0.32)
			slider:EnableMouse(false)
			upBtn:SetAlpha(0.32)
			downBtn:SetAlpha(0.32)
		end
	end

	local function RenderWindow(forceRebind, isFastScroll)
		local total = #dataList
		local maxOffset = math.max(0, total - visibleCount)
		if currentOffset > maxOffset then currentOffset = maxOffset end
		if currentOffset < 0 then currentOffset = 0 end

		if not forceRebind
			and currentOffset == lastRenderedOffset
			and dataGen == lastRenderedGen
			and total == lastRenderedCount then
			return
		end

		lastRenderedOffset = currentOffset
		lastRenderedGen = dataGen
		lastRenderedCount = total

		local visibleNow = 0
		for slotIdx = 1, visibleCount do
			local dataIdx = currentOffset + slotIdx
			local item = dataList[dataIdx]
			if item ~= nil then
				visibleNow = visibleNow + 1
				local row = rowPool[slotIdx]
				if not row and opts.createRow then
					row = opts.createRow(viewport, slotIdx, rowWidth, rowHeight)
					row:ClearAllPoints()
					row:SetPoint("TOPLEFT", viewport, "TOPLEFT", 2, -padTop - (slotIdx - 1) * stride)
					rowPool[slotIdx] = row
				end
				if row then
					if opts.bindRow then
						opts.bindRow(row, item, dataIdx, slotIdx, isFastScroll == true)
					end
					row:Show()
				end
			else
				local row = rowPool[slotIdx]
				if row then row:Hide() end
			end
		end
		shownCount = visibleNow

		for slotIdx = visibleNow + 1, #rowPool do
			if rowPool[slotIdx] then rowPool[slotIdx]:Hide() end
		end

		SyncScrollBar()
		if isFastScroll then
			ScheduleSettle()
		else
			settleFrame:Hide()
		end

		if opts.onScrollChanged then
			local firstIdx = total > 0 and (currentOffset + 1) or 0
			local lastIdx = math.min(total, currentOffset + visibleNow)
			opts.onScrollChanged(currentOffset, firstIdx, lastIdx, total)
		end
	end

	function viewport:SetOffset(newOffset, isFastScroll)
		local total = #dataList
		local maxOffset = math.max(0, total - visibleCount)
		local clamped = math.max(0, math.min(maxOffset, math.floor((tonumber(newOffset) or 0) + 0.5)))
		if clamped == currentOffset and lastRenderedGen == dataGen then
			return currentOffset
		end
		currentOffset = clamped
		RenderWindow(false, isFastScroll)
		return currentOffset
	end

	function viewport:ScrollBy(delta, isFastScroll)
		return self:SetOffset(currentOffset + (tonumber(delta) or 0), isFastScroll)
	end

	function viewport:ScrollToTop()
		return self:SetOffset(0, false)
	end

	function viewport:ScrollToBottom()
		return self:SetOffset(math.max(0, #dataList - visibleCount), false)
	end

	function viewport:SetData(items, preserveOffset)
		dataList = items or {}
		dataGen = dataGen + 1
		if not preserveOffset then
			currentOffset = 0
		else
			local maxOffset = math.max(0, #dataList - visibleCount)
			if currentOffset > maxOffset then currentOffset = maxOffset end
		end
		RenderWindow(true, false)
	end

	function viewport:RefreshVisible(forceRebind)
		if forceRebind then
			RenderWindow(true, false)
		else
			HydrateVisibleAfterSettle()
		end
	end

	function viewport:GetOffset() return currentOffset end
	function viewport:GetVisibleCount() return visibleCount end
	function viewport:GetShownCount() return shownCount end
	function viewport:GetRowPool() return rowPool end
	function viewport:GetDataCount() return #dataList end
	function viewport:GetVisibleRange()
		local total = #dataList
		if total <= 0 or shownCount <= 0 then return 0, 0, total end
		return currentOffset + 1, math.min(total, currentOffset + shownCount), total
	end

	upBtn:SetScript("OnClick", function()
		viewport:ScrollBy(-1, false)
	end)
	downBtn:SetScript("OnClick", function()
		viewport:ScrollBy(1, false)
	end)

	slider:SetScript("OnMouseDown", function()
		isDragging = true
	end)
	slider:SetScript("OnMouseUp", function()
		isDragging = false
		ScheduleSettle()
	end)
	slider:SetScript("OnValueChanged", function(_, value)
		if suppressSlider then return end
		local nextOff = math.floor((tonumber(value) or 0) + 0.5)
		local jump = math.abs(nextOff - currentOffset)
		viewport:SetOffset(nextOff, isDragging or jump > visibleCount)
	end)

	viewport:SetScript("OnMouseWheel", function(_, delta)
		local step = (IsShiftKeyDown and IsShiftKeyDown()) and shiftWheelStep or wheelStep
		viewport:ScrollBy(-(delta or 0) * step, false)
	end)

	viewport._slider = slider
	viewport._upBtn = upBtn
	viewport._downBtn = downBtn
	viewport._rowPool = rowPool
	SyncScrollBar()
	return viewport
end

function PluribusUIFramework:CreateCheckbox(parent, text, checked, onchange)
	local p = self.palette
	local checkbox = CreateFrame("CheckButton", nil, parent, BACKDROP_TEMPLATE)
	checkbox:SetSize(18, 18)
	self:ApplyBackdrop(checkbox, 0.04, 0.06, 0.10, 0.98, p.border[1], p.border[2], p.border[3], 0.95)

	local checkFill = checkbox:CreateTexture(nil, "ARTWORK")
	checkFill:SetPoint("TOPLEFT", checkbox, "TOPLEFT", 3, -3)
	checkFill:SetPoint("BOTTOMRIGHT", checkbox, "BOTTOMRIGHT", -3, 3)
	if checkFill.SetColorTexture then
		checkFill:SetColorTexture(0.22, 0.74, 0.97, 1)
	else
		checkFill:SetTexture("Interface\\Buttons\\WHITE8X8")
		checkFill:SetVertexColor(0.22, 0.74, 0.97, 1)
	end
	checkbox:SetCheckedTexture(checkFill)

	local hl = checkbox:CreateTexture(nil, "HIGHLIGHT")
	hl:SetPoint("TOPLEFT", checkbox, "TOPLEFT", 1, -1)
	hl:SetPoint("BOTTOMRIGHT", checkbox, "BOTTOMRIGHT", -1, 1)
	if hl.SetColorTexture then
		hl:SetColorTexture(0.22, 0.74, 0.97, 0.18)
	else
		hl:SetTexture("Interface\\Buttons\\WHITE8X8")
		hl:SetVertexColor(0.22, 0.74, 0.97, 0.18)
	end

	checkbox:SetChecked(checked == true)

	local function SyncVisual(selfBox)
		local isOn = selfBox:GetChecked() == true
		if isOn then
			PluribusUIFramework:ApplyBackdrop(selfBox, 0.08, 0.16, 0.28, 0.98, 0.22, 0.74, 0.97, 1)
		else
			PluribusUIFramework:ApplyBackdrop(selfBox, 0.04, 0.06, 0.10, 0.98, p.border[1], p.border[2], p.border[3], 0.95)
		end
	end
	SyncVisual(checkbox)

	if text then
		local label = self:CreateLabel(checkbox, text)
		label:SetPoint("LEFT", checkbox, "RIGHT", 6, 0)
		checkbox.label = label
	end

	checkbox:SetScript("OnClick", function(selfBox)
		PluribusUIFramework:BringOwnerToFront(selfBox)
		SyncVisual(selfBox)
		if onchange then
			onchange(selfBox:GetChecked() == true)
		end
	end)
	return checkbox
end

local function GetMinimapOrbitRadius()
	local mw = (Minimap and Minimap.GetWidth and Minimap:GetWidth()) or 0
	if mw < 60 then mw = 140 end
	return mw * 0.5 + 8
end

local function ConfigureMinimapButtonLayer(btn)
	if not btn or not Minimap then return end
	btn:SetFrameStrata("HIGH")
	local mLvl = (Minimap.GetFrameLevel and Minimap:GetFrameLevel()) or 5
	btn:SetFrameLevel(math.max(30, mLvl + 25))
	if btn.SetFixedFrameStrata then pcall(btn.SetFixedFrameStrata, btn, true) end
	if btn.SetFixedFrameLevel then pcall(btn.SetFixedFrameLevel, btn, true) end
	btn:EnableMouse(true)
	btn:SetClampedToScreen(true)
	btn:RegisterForClicks("AnyUp")
	btn:RegisterForDrag("LeftButton")
end

local function SafeInvokeMinimapClick(label, fn, mouseButton)
	if not fn then return end
	local ok, err = pcall(fn, mouseButton or "LeftButton")
	if not ok then
		local msg = tostring(label or "MinimapButton") .. ": " .. tostring(err)
		if _G.PluribusUtils and _G.PluribusUtils.Error then
			_G.PluribusUtils:Error(msg)
		end
		if _G.PluribusErrorLogger and _G.PluribusErrorLogger.Log then
			pcall(_G.PluribusErrorLogger.Log, _G.PluribusErrorLogger, "UIFramework", msg)
		end
	end
end

-- ============================================================================
-- ADDON AVAILABILITY DETECTION & GREYED-OUT UNAVAILABLE BUTTON HELPER
-- ============================================================================
local ADDON_RUNTIME_CHECKS = {
	PluribusCore       = function() return _G.PluribusCore ~= nil end,
	PluribusDB         = function() return _G.PluribusDB ~= nil end,
	PluribusEconomy    = function() return _G.PluribusHiveAuction ~= nil or _G.PluribusHiveProfessions ~= nil or _G.PluribusHiveTax ~= nil or _G.PluribusMarket ~= nil end,
	PluribusGear       = function() return _G.PluribusGearAdvisor ~= nil or _G.PluribusHiveGearJudge ~= nil end,
	PluribusGuild      = function() return _G.PluribusOfficerDashboard ~= nil or _G.PluribusHiveGRM ~= nil or _G.PluribusHiveMail ~= nil end,
	PluribusHealer     = function() return _G.PluribusHealDecursive ~= nil end,
	PluribusInventory  = function() return _G.PluribusHiveInventory ~= nil or _G.PluribusHiveRestocker ~= nil or _G.PluribusHiveConnoisseur ~= nil end,
	PluribusLoot       = function() return _G.PluribusHiveAtlasLoot ~= nil or _G.PluribusCodex ~= nil end,
	PluribusNavigation = function() return _G.PluribusNavigationUI ~= nil or _G.PluribusHivePathfinder ~= nil or _G.PluribusHiveForever ~= nil end,
	PluribusRaid       = function() return _G.PluribusHiveDBM ~= nil or _G.PluribusCombatMeter ~= nil or _G.PluribusHiveCooldowns ~= nil or _G.PluribusHiveRaidTools ~= nil end,
	PluribusTooltips   = function() return _G.PluribusHiveTooltips ~= nil end,
}

local function GetSingleAddonState(addonName)
	if not addonName or addonName == "" then return "loaded" end
	local runtimeCheck = ADDON_RUNTIME_CHECKS[addonName]
	if runtimeCheck and runtimeCheck() then
		return "loaded"
	end
	if C_AddOns and C_AddOns.IsAddOnLoaded then
		local ok, loaded = pcall(C_AddOns.IsAddOnLoaded, addonName)
		if ok and loaded then return "loaded" end
	elseif IsAddOnLoaded then
		local ok, loaded = pcall(IsAddOnLoaded, addonName)
		if ok and loaded then return "loaded" end
	end
	-- Distinguish installed-but-disabled vs not installed at all
	local installed = false
	if C_AddOns and C_AddOns.GetAddOnInfo then
		local ok, name = pcall(C_AddOns.GetAddOnInfo, addonName)
		if ok and name and name ~= "" then installed = true end
	elseif GetAddOnInfo then
		local ok, name = pcall(GetAddOnInfo, addonName)
		if ok and name and name ~= "" then installed = true end
	end
	if installed then return "disabled" end
	return "missing"
end

-- Returns state ("loaded" | "disabled" | "missing") and primary missing/disabled addonName
function PluribusUIFramework:GetAddonAvailability(addonNames, opts)
	if not addonNames then return "loaded", nil end
	local list = type(addonNames) == "table" and addonNames or { addonNames }
	if #list == 0 then return "loaded", nil end
	local requireAll = opts and opts.requireAll == true
	local firstDisabled, firstMissing = nil, nil
	local loadedCount = 0
	for _, name in ipairs(list) do
		local st = GetSingleAddonState(name)
		if st == "loaded" then
			loadedCount = loadedCount + 1
			if not requireAll then
				return "loaded", nil
			end
		elseif st == "disabled" then
			firstDisabled = firstDisabled or name
		else
			firstMissing = firstMissing or name
		end
	end
	if requireAll and loadedCount == #list then
		return "loaded", nil
	end
	if firstDisabled then
		return "disabled", firstDisabled
	end
	return "missing", firstMissing or list[1]
end

function PluribusUIFramework:GetModuleUnavailableTooltip(addonName, featureLabel, state)
	local label = tostring(featureLabel or addonName or "Modul")
	local addon = tostring(addonName or "Pluribus-Modul")
	if state == "disabled" then
		return "|cfffbbf24" .. label .. " (Deaktiviert)|r",
			"Das AddOn |cff38bdf8" .. addon .. "|r ist installiert, aber aktuell deaktiviert.",
			"Aktiviere |cff38bdf8" .. addon .. "|r im WoW-AddOn-Menü (ESC -> AddOns) und führe /reload aus."
	end
	return "|cfff87171" .. label .. " (Nicht installiert)|r",
		"Für diese Funktion wird das AddOn |cff38bdf8" .. addon .. "|r benötigt.",
		"Installiere |cff38bdf8" .. addon .. "|r (z.B. über CurseForge / Pluribus Suite) und aktiviere es im AddOn-Menü."
end

-- Visually grey out buttons whose underlying addon is missing/disabled and add install/activate tooltip
function PluribusUIFramework:ApplyModuleAvailabilityToButton(btn, addonNames, featureLabel, opts)
	if not btn or not addonNames then return "loaded" end
	opts = opts or {}
	local state, missingAddon = self:GetAddonAvailability(addonNames, opts)
	btn._plbRequiredAddons = addonNames
	btn._plbFeatureLabel = featureLabel
	btn._plbUnavailableState = state
	btn._plbMissingAddon = missingAddon
	btn._plbUnavailable = (state ~= "loaded")

	if state ~= "loaded" then
		if btn.SetAlpha then btn:SetAlpha(0.45) end
		if btn.icon and btn.icon.SetDesaturated then pcall(btn.icon.SetDesaturated, btn.icon, true) end
		if btn.label and btn.label.SetTextColor then btn.label:SetTextColor(0.56, 0.60, 0.68, 1) end
		if btn.SetBackdropColor then
			btn:SetBackdropColor(0.11, 0.13, 0.17, 0.85)
		end
		if btn.SetBackdropBorderColor then
			btn:SetBackdropBorderColor(0.28, 0.31, 0.38, 0.72)
		end
		if not opts.allowClick and btn.HookScript and not btn._plbAvailClickGuarded then
			btn._plbAvailClickGuarded = true
			local origClick = btn.GetScript and btn:GetScript("OnClick") or nil
			btn:SetScript("OnClick", function(selfB, mouseBtn)
				if selfB._plbUnavailable then
					local hdr, l1, l2 = PluribusUIFramework:GetModuleUnavailableTooltip(selfB._plbMissingAddon, selfB._plbFeatureLabel, selfB._plbUnavailableState)
					PluribusUIFramework:ShowNotification(hdr .. " — " .. l2, 3.6)
					return
				end
				if origClick then origClick(selfB, mouseBtn) end
			end)
		end
		if btn.HookScript and not btn._plbAvailTooltipHooked then
			btn._plbAvailTooltipHooked = true
			btn:HookScript("OnEnter", function(selfB)
				if selfB._plbUnavailable and GameTooltip then
					local hdr, l1, l2 = PluribusUIFramework:GetModuleUnavailableTooltip(selfB._plbMissingAddon, selfB._plbFeatureLabel, selfB._plbUnavailableState)
					if not GameTooltip:IsShown() or GameTooltip:GetOwner() ~= selfB then
						GameTooltip:SetOwner(selfB, opts.tooltipAnchor or "ANCHOR_TOP")
						GameTooltip:SetText(hdr)
					else
						GameTooltip:AddLine(" ")
						GameTooltip:AddLine(hdr, 1, 0.78, 0.25)
					end
					GameTooltip:AddLine(l1, 0.88, 0.90, 0.94, true)
					GameTooltip:AddLine(l2, 0.62, 0.84, 0.98, true)
					GameTooltip:Show()
				end
			end)
			btn:HookScript("OnLeave", function()
				if GameTooltip then GameTooltip:Hide() end
			end)
		end
	else
		if btn.SetAlpha then btn:SetAlpha(1.0) end
		if btn.icon and btn.icon.SetDesaturated then pcall(btn.icon.SetDesaturated, btn.icon, false) end
	end
	return state
end

function PluribusUIFramework:RepositionAllMinimapButtons()
	if not Minimap then return end
	if _G.PluribusMinimapButton and _G.PluribusMinimapButton._repositionOnRim then
		ConfigureMinimapButtonLayer(_G.PluribusMinimapButton)
		_G.PluribusMinimapButton._repositionOnRim()
	end
	for _, btn in pairs(self.minimapQuickButtons or {}) do
		if btn then
			if btn._refreshAvailability then btn._refreshAvailability() end
			if btn._repositionOnRim then
				ConfigureMinimapButtonLayer(btn)
				btn._repositionOnRim()
			end
		end
	end
end

function PluribusUIFramework:EnsureMinimapLayoutWatcher()
	if self._minimapLayoutWatcher then return end
	local watcher = CreateFrame("Frame")
	pcall(watcher.RegisterEvent, watcher, "PLAYER_ENTERING_WORLD")
	pcall(watcher.RegisterEvent, watcher, "ADDON_LOADED")
	pcall(watcher.RegisterEvent, watcher, "DISPLAY_SIZE_CHANGED")
	pcall(watcher.RegisterEvent, watcher, "UI_SCALE_CHANGED")
	watcher:SetScript("OnEvent", function()
		PluribusUIFramework:RepositionAllMinimapButtons()
		if C_Timer and C_Timer.After then
			C_Timer.After(1.0, function()
				PluribusUIFramework:RepositionAllMinimapButtons()
			end)
		end
	end)
	self._minimapLayoutWatcher = watcher
end

-- Draggable Minimap Suite Launcher Button
function PluribusUIFramework:CreateMinimapButton()
	if _G.PluribusMinimapButton or not Minimap then
		return _G.PluribusMinimapButton
	end

	-- True circular minimap orb with custom glowing Pluribus emblem (zero ugly square box!)
	local btn = CreateFrame("Button", "PluribusMinimapButton", Minimap)
	btn:SetSize(32, 32)
	ConfigureMinimapButtonLayer(btn)

	local savedAngle = (_G.PluribusHive and _G.PluribusHive.GetConfig and tonumber(_G.PluribusHive:GetConfig().minimapAngle)) or math.rad(215)
	local function PositionOnRim(angleRad)
		local r = GetMinimapOrbitRadius()
		btn:ClearAllPoints()
		btn:SetPoint("CENTER", Minimap, "CENTER", math.cos(angleRad) * r, math.sin(angleRad) * r)
	end
	btn._repositionOnRim = function()
		PositionOnRim(savedAngle)
	end
	PositionOnRim(savedAngle)

	-- Circular Pluribus Orb texture (64x64 anti-aliased RGBA TGA)
	local orbIcon = btn:CreateTexture(nil, "ARTWORK")
	orbIcon:SetAllPoints(btn)
	orbIcon:SetTexture("Interface\\AddOns\\PluribusCore\\Media\\PluribusOrb")
	btn.orbIcon = orbIcon

	-- Authentic circular WoW minimap hover halo
	local hl = btn:CreateTexture(nil, "HIGHLIGHT")
	hl:SetPoint("TOPLEFT", btn, "TOPLEFT", -2, 2)
	hl:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 2, -2)
	hl:SetTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	hl:SetBlendMode("ADD")

	-- Tiny circular HiveMind status pip on bottom-right rim
	local statusDot = btn:CreateTexture(nil, "OVERLAY")
	statusDot:SetSize(8, 8)
	statusDot:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -1, 1)
	statusDot:SetTexture("Interface\\COMMON\\Indicator-Green")
	btn.statusDot = statusDot

	local function RefreshOrbDot()
		local h = (_G.PluribusHive and _G.PluribusHive.GetNetworkHealth) and _G.PluribusHive:GetNetworkHealth() or nil
		if h and h.state then
			if h.state == "OFFLINE" then
				btn.statusDot:SetTexture("Interface\\COMMON\\Indicator-Red")
			elseif h.state == "DEGRADED" then
				btn.statusDot:SetTexture("Interface\\COMMON\\Indicator-Yellow")
			else
				btn.statusDot:SetTexture("Interface\\COMMON\\Indicator-Green")
			end
		end
		return h
	end

	local orbTick = 0
	local function IdleOnUpdate(_, elapsed)
		orbTick = orbTick + (elapsed or 0)
		if orbTick >= 3 then
			orbTick = 0
			RefreshOrbDot()
		end
	end
	btn:SetScript("OnUpdate", IdleOnUpdate)

	local function HandleOrbClick(mouseButton)
		if mouseButton == "RightButton" then
			if IsShiftKeyDown and IsShiftKeyDown() then
				if _G.PluribusOfficerDashboard and _G.PluribusOfficerDashboard.Toggle then
					_G.PluribusOfficerDashboard:Toggle()
				else
					PluribusUIFramework:ShowNotification("|cfffbbf24PluribusGuild (Officer Console) ist nicht geladen.|r", 3)
				end
			elseif _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Toggle then
				_G.PluribusSettingsPanel:Toggle()
			elseif _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then
				_G.PluribusSettingsPanel:Open()
			end
		else
			if _G.PluribusMainFrame and _G.PluribusMainFrame.Toggle then
				_G.PluribusMainFrame:Toggle()
			end
		end
	end

	-- Drag threshold (>6px movement): tiny jitter during click never cancels clicks!
	local dragStartX, dragStartY, dragMoved = 0, 0, false
	btn:SetScript("OnDragStart", function(selfBtn)
		selfBtn._dragging = true
		dragMoved = false
		dragStartX, dragStartY = (GetCursorPosition and GetCursorPosition()) or 0, 0
		if GetCursorPosition then
			dragStartX, dragStartY = GetCursorPosition()
		end
		selfBtn:SetScript("OnUpdate", function()
			local mx, my = Minimap:GetCenter()
			local cx, cy = GetCursorPosition and GetCursorPosition()
			local sc = (Minimap.GetEffectiveScale and Minimap:GetEffectiveScale()) or 1
			if cx and cy then
				local ddx = (cx - dragStartX) / sc
				local ddy = (cy - dragStartY) / sc
				if not dragMoved and ((ddx * ddx + ddy * ddy) >= 36) then
					dragMoved = true
				end
				if dragMoved and mx and my then
					savedAngle = math.atan2((cy / sc) - my, (cx / sc) - mx)
					PositionOnRim(savedAngle)
				end
			end
		end)
	end)
	btn:SetScript("OnDragStop", function(selfBtn)
		local wasMoved = dragMoved
		selfBtn._dragging = false
		dragMoved = false
		selfBtn:SetScript("OnUpdate", IdleOnUpdate)
		if wasMoved then
			if _G.PluribusHive and _G.PluribusHive.SetConfig then
				_G.PluribusHive:SetConfig("minimapAngle", savedAngle)
			end
		else
			-- Mouse moved <6px: user intended a click, not a drag!
			SafeInvokeMinimapClick("PluribusMinimapButton", HandleOrbClick, "LeftButton")
		end
	end)

	btn:SetScript("OnClick", function(_, mouseButton)
		SafeInvokeMinimapClick("PluribusMinimapButton", HandleOrbClick, mouseButton)
	end)

	btn:SetScript("OnEnter", function(selfBtn)
		local h = RefreshOrbDot()
		if GameTooltip then
			GameTooltip:SetOwner(selfBtn, "ANCHOR_LEFT")
			GameTooltip:AddLine("|cff38bdf8Pluribus Suite|r", 1, 1, 1)
			if h then
				GameTooltip:AddDoubleLine("HiveMind Network:", h.hex .. h.label .. " (" .. tostring(h.score or 0) .. "%)|r", 0.72, 0.80, 0.90, 1, 1, 1)
				GameTooltip:AddDoubleLine("Data Sync:", string.format("%d peers · %s · DB v%d", h.onlinePeers or 0, h.syncFreshness or "Never", h.dbRevision or 1), 0.72, 0.80, 0.90, 0.90, 0.95, 1)
				GameTooltip:AddLine(" ")
			end
			GameTooltip:AddLine("Linksklick: Pluribus Hub öffnen", 0.8, 0.9, 1)
			GameTooltip:AddLine("Rechtsklick: Einstellungen", 0.8, 0.9, 1)
			GameTooltip:AddLine("Shift + Rechtsklick: Officer Console", 0.7, 0.8, 0.9)
			GameTooltip:AddLine("Ziehen: Position auf Minimap ändern", 0.6, 0.7, 0.8)
			GameTooltip:Show()
		end
	end)
	btn:SetScript("OnLeave", function()
		if GameTooltip then GameTooltip:Hide() end
	end)

	-- Respect saved minimap orb visibility immediately
	if _G.PluribusHive and _G.PluribusHive.GetConfig and _G.PluribusHive:GetConfig().showMinimapOrb == false then
		btn:Hide()
	end

	-- Create compact circular satellite Minimap buttons for standalone HUD tools
	self:CreateMinimapQuickButtons()
	self:EnsureMinimapLayoutWatcher()
	if C_Timer and C_Timer.After then
		C_Timer.After(0.5, function()
			PluribusUIFramework:RepositionAllMinimapButtons()
		end)
	end

	return btn
end

-- Reusable circular draggable Minimap Quick-Button factory
function PluribusUIFramework:CreateSatelliteMinimapButton(opts)
	if not Minimap or not opts or not opts.globalName then return nil end
	if _G[opts.globalName] then return _G[opts.globalName] end

	local btn = CreateFrame("Button", opts.globalName, Minimap)
	btn:SetSize(26, 26)
	ConfigureMinimapButtonLayer(btn)

	local function GetSavedAngle()
		local cfg = (_G.PluribusHive and _G.PluribusHive.GetConfig) and _G.PluribusHive:GetConfig() or nil
		local angles = cfg and cfg.minimapAngles
		if type(angles) == "table" and tonumber(angles[opts.angleKey]) then
			return tonumber(angles[opts.angleKey])
		end
		return math.rad(opts.defaultDeg or 180)
	end

	local savedAngle = GetSavedAngle()
	local function PositionOnRim(angleRad)
		local r = GetMinimapOrbitRadius()
		btn:ClearAllPoints()
		btn:SetPoint("CENTER", Minimap, "CENTER", math.cos(angleRad) * r, math.sin(angleRad) * r)
	end
	btn._repositionOnRim = function()
		PositionOnRim(savedAngle)
	end
	PositionOnRim(savedAngle)

	-- Dark circular backing + icon + round border ring (with WHITE8X8 fallback for 1.12/1.60.1)
	local bg = btn:CreateTexture(nil, "BACKGROUND")
	bg:SetSize(20, 20)
	bg:SetPoint("CENTER")
	if bg.SetColorTexture then
		bg:SetColorTexture(0.06, 0.09, 0.14, 0.92)
	else
		bg:SetTexture("Interface\\Buttons\\WHITE8X8")
		bg:SetVertexColor(0.06, 0.09, 0.14, 0.92)
	end

	local icon = btn:CreateTexture(nil, "ARTWORK")
	icon:SetSize(16, 16)
	icon:SetPoint("CENTER")
	icon:SetTexture(opts.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	btn.icon = icon

	local border = btn:CreateTexture(nil, "OVERLAY")
	border:SetSize(44, 44)
	border:SetPoint("TOPLEFT", btn, "TOPLEFT", -1, 1)
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

	local hl = btn:CreateTexture(nil, "HIGHLIGHT")
	hl:SetPoint("TOPLEFT", btn, "TOPLEFT", -2, 2)
	hl:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 2, -2)
	hl:SetTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	hl:SetBlendMode("ADD")

	local dragStartX, dragStartY, dragMoved = 0, 0, false
	btn:SetScript("OnDragStart", function(selfBtn)
		dragMoved = false
		if GetCursorPosition then
			dragStartX, dragStartY = GetCursorPosition()
		else
			dragStartX, dragStartY = 0, 0
		end
		selfBtn:SetScript("OnUpdate", function()
			local mx, my = Minimap:GetCenter()
			local cx, cy = GetCursorPosition and GetCursorPosition()
			local sc = (Minimap.GetEffectiveScale and Minimap:GetEffectiveScale()) or 1
			if cx and cy then
				local ddx = (cx - dragStartX) / sc
				local ddy = (cy - dragStartY) / sc
				if not dragMoved and ((ddx * ddx + ddy * ddy) >= 36) then
					dragMoved = true
				end
				if dragMoved and mx and my then
					savedAngle = math.atan2((cy / sc) - my, (cx / sc) - mx)
					PositionOnRim(savedAngle)
				end
			end
		end)
	end)
	local function RefreshAvailability()
		if not opts.requiredAddons then
			btn._plbUnavailable = false
			btn:SetAlpha(1.0)
			if icon.SetDesaturated then pcall(icon.SetDesaturated, icon, false) end
			return "loaded"
		end
		local state, missingAddon = PluribusUIFramework:GetAddonAvailability(opts.requiredAddons)
		btn._plbUnavailable = (state ~= "loaded")
		btn._plbUnavailableState = state
		btn._plbMissingAddon = missingAddon
		if state ~= "loaded" then
			btn:SetAlpha(0.45)
			if icon.SetDesaturated then pcall(icon.SetDesaturated, icon, true) end
			if border.SetDesaturated then pcall(border.SetDesaturated, border, true) end
		else
			btn:SetAlpha(1.0)
			if icon.SetDesaturated then pcall(icon.SetDesaturated, icon, false) end
			if border.SetDesaturated then pcall(border.SetDesaturated, border, false) end
		end
		return state
	end
	btn._refreshAvailability = RefreshAvailability

	local function HandleSatelliteClick(mouseButton)
		RefreshAvailability()
		if btn._plbUnavailable then
			local hdr, _, l2 = PluribusUIFramework:GetModuleUnavailableTooltip(btn._plbMissingAddon, opts.title, btn._plbUnavailableState)
			PluribusUIFramework:ShowNotification(hdr .. " — " .. l2, 3.6)
			return
		end
		SafeInvokeMinimapClick(opts.globalName, opts.onClick, mouseButton)
	end

	btn:SetScript("OnDragStop", function(selfBtn)
		local wasMoved = dragMoved
		dragMoved = false
		selfBtn:SetScript("OnUpdate", nil)
		if wasMoved then
			if _G.PluribusHive and _G.PluribusHive.GetConfig and _G.PluribusHive.SetConfig then
				local cfg = _G.PluribusHive:GetConfig()
				local angles = type(cfg.minimapAngles) == "table" and cfg.minimapAngles or {}
				angles[opts.angleKey] = savedAngle
				_G.PluribusHive:SetConfig("minimapAngles", angles)
			end
		else
			HandleSatelliteClick("LeftButton")
		end
	end)

	btn:SetScript("OnClick", function(_, mouseButton)
		HandleSatelliteClick(mouseButton)
	end)

	btn:SetScript("OnEnter", function(selfBtn)
		RefreshAvailability()
		if GameTooltip then
			GameTooltip:SetOwner(selfBtn, "ANCHOR_LEFT")
			if selfBtn._plbUnavailable then
				local hdr, l1, l2 = PluribusUIFramework:GetModuleUnavailableTooltip(selfBtn._plbMissingAddon, opts.title, selfBtn._plbUnavailableState)
				GameTooltip:AddLine(hdr, 1, 1, 1)
				GameTooltip:AddLine(l1, 0.88, 0.90, 0.94, true)
				GameTooltip:AddLine(l2, 0.62, 0.84, 0.98, true)
			else
				GameTooltip:AddLine("|cff38bdf8" .. tostring(opts.title or "Pluribus") .. "|r", 1, 1, 1)
				for _, line in ipairs(opts.tooltipLines or {}) do
					GameTooltip:AddLine(line, 0.82, 0.90, 0.98)
				end
			end
			GameTooltip:AddLine("Ziehen: Position auf Minimap ändern", 0.58, 0.66, 0.76)
			GameTooltip:Show()
		end
	end)
	btn:SetScript("OnLeave", function()
		if GameTooltip then GameTooltip:Hide() end
	end)

	RefreshAvailability()

	local cfg = (_G.PluribusHive and _G.PluribusHive.GetConfig) and _G.PluribusHive:GetConfig() or {}
	if opts.configKey and cfg[opts.configKey] == false then
		btn:Hide()
	end

	return btn
end

function PluribusUIFramework:CreateMinimapQuickButtons()
	self.minimapQuickButtons = self.minimapQuickButtons or {}
	local defs = {
		{
			globalName = "PluribusMinimapBtn_LootTracker",
			angleKey = "lootTracker",
			configKey = "showMinimapLootTracker",
			requiredAddons = { "PluribusGear", "PluribusLoot" },
			defaultDeg = 188,
			icon = "Interface\\Icons\\INV_Misc_Bag_08",
			title = "Pluribus Loot-Tracker & AtlasLoot",
			tooltipLines = {
				"Linksklick: Schwebenden Loot-Tracker umschalten",
				"Rechtsklick: AtlasLoot / Loot Vault öffnen",
			},
			onClick = function(mouseButton)
				if mouseButton == "RightButton" then
					if _G.PluribusHiveAtlasLoot and _G.PluribusHiveAtlasLoot.Toggle then
						_G.PluribusHiveAtlasLoot:Toggle()
					else
						PluribusUIFramework:ShowNotification("|cfffbbf24PluribusLoot (AtlasLoot) ist nicht geladen.|r", 3)
					end
				else
					local gj = _G.PluribusGearAdvisor or _G.PluribusHiveGearJudge
					if gj and gj.ToggleLootTracker then
						gj:ToggleLootTracker()
					else
						PluribusUIFramework:ShowNotification("|cfffbbf24PluribusGear (Loot-Tracker) ist nicht geladen.|r", 3)
					end
				end
			end,
		},
		{
			globalName = "PluribusMinimapBtn_CombatMeter",
			angleKey = "combatMeter",
			configKey = "showMinimapCombatMeter",
			requiredAddons = { "PluribusRaid" },
			defaultDeg = 164,
			icon = "Interface\\Icons\\Ability_Warrior_Rampage",
			title = "Pluribus Combat Meter (DPS / HPS)",
			tooltipLines = {
				"Linksklick: Combat Meter ein-/ausblenden",
				"Rechtsklick: Kampf-Daten zurücksetzen",
			},
			onClick = function(mouseButton)
				if not _G.PluribusCombatMeter then
					PluribusUIFramework:ShowNotification("|cfffbbf24PluribusRaid (Combat Meter) ist nicht geladen.|r", 3)
					return
				end
				if mouseButton == "RightButton" then
					if _G.PluribusCombatMeter.Reset then _G.PluribusCombatMeter:Reset() end
				elseif _G.PluribusCombatMeter.Toggle then
					_G.PluribusCombatMeter:Toggle()
				end
			end,
		},
		{
			globalName = "PluribusMinimapBtn_RaidTools",
			angleKey = "raidTools",
			configKey = "showMinimapRaidTools",
			requiredAddons = { "PluribusRaid" },
			defaultDeg = 140,
			icon = "Interface\\Icons\\INV_Helmet_06",
			title = "Pluribus Raid & DBM Tools",
			tooltipLines = {
				"Linksklick: Deadly Boss Mods (DBM) öffnen",
				"Rechtsklick: Raid-Notiz & Buff-Check (MRT)",
				"Shift + Linksklick: Raid-Marker-Leiste umschalten",
			},
			onClick = function(mouseButton)
				if IsShiftKeyDown and IsShiftKeyDown() and mouseButton == "LeftButton" then
					if _G.PluribusHiveRaidTools and _G.PluribusHiveRaidTools.ToggleMarkerBar then
						_G.PluribusHiveRaidTools:ToggleMarkerBar()
					else
						PluribusUIFramework:ShowNotification("|cfffbbf24PluribusRaid (Marker-Leiste) ist nicht geladen.|r", 3)
					end
				elseif mouseButton == "RightButton" then
					if _G.PluribusRaidCommand and _G.PluribusRaidCommand.Open then
						_G.PluribusRaidCommand:Open("note")
					else
						PluribusUIFramework:ShowNotification("|cfffbbf24PluribusRaid (Raid Command) ist nicht geladen.|r", 3)
					end
				elseif _G.PluribusHiveDBM and _G.PluribusHiveDBM.Toggle then
					_G.PluribusHiveDBM:Toggle()
				else
					PluribusUIFramework:ShowNotification("|cfffbbf24PluribusRaid (DBM) ist nicht geladen.|r", 3)
				end
			end,
		},
		{
			globalName = "PluribusMinimapBtn_Wayfinder",
			angleKey = "wayfinder",
			configKey = "showMinimapWayfinder",
			requiredAddons = { "PluribusNavigation" },
			defaultDeg = 240,
			icon = "Interface\\Icons\\INV_Misc_Map_01",
			title = "Pluribus Navigation & Wayfinder",
			tooltipLines = {
				"Linksklick: Navigation & Pathfinder öffnen",
				"Shift + Linksklick: Navigations-Kompass HUD umschalten",
				"Rechtsklick: Forever Wayfinder & Sammelrouten öffnen",
			},
			onClick = function(mouseButton)
				if mouseButton == "RightButton" then
					if _G.PluribusHiveForever and _G.PluribusHiveForever.Toggle then
						_G.PluribusHiveForever:Toggle()
					elseif _G.PluribusNavigationUI and _G.PluribusNavigationUI.Toggle then
						_G.PluribusNavigationUI:Toggle()
					else
						PluribusUIFramework:ShowNotification("|cfffbbf24PluribusNavigation ist nicht geladen.|r", 3)
					end
				elseif IsShiftKeyDown and IsShiftKeyDown() then
					if _G.PluribusNavigationUI and _G.PluribusNavigationUI.ToggleCompassHUD then
						_G.PluribusNavigationUI:ToggleCompassHUD()
					else
						PluribusUIFramework:ShowNotification("|cfffbbf24PluribusNavigation ist nicht geladen.|r", 3)
					end
				elseif _G.PluribusNavigationUI and _G.PluribusNavigationUI.Toggle then
					_G.PluribusNavigationUI:Toggle()
				elseif _G.PluribusNavigationUI and _G.PluribusNavigationUI.ToggleCompassHUD then
					_G.PluribusNavigationUI:ToggleCompassHUD()
				else
					PluribusUIFramework:ShowNotification("|cfffbbf24PluribusNavigation ist nicht geladen.|r", 3)
				end
			end,
		},
	}

	for _, d in ipairs(defs) do
		local b = self:CreateSatelliteMinimapButton(d)
		if b then
			self.minimapQuickButtons[d.configKey] = b
		end
	end
end

function PluribusUIFramework:RefreshMinimapQuickButtons()
	local cfg = (_G.PluribusHive and _G.PluribusHive.GetConfig) and _G.PluribusHive:GetConfig() or {}
	for key, btn in pairs(self.minimapQuickButtons or {}) do
		if btn and btn.SetShown then
			btn:SetShown(cfg[key] ~= false)
		end
	end
	self:RepositionAllMinimapButtons()
end

-- Dedicated Shortcuts & Slash-Commands Cheat Sheet Window (replaces inline shortcut hints across all frames)
function PluribusUIFramework:OpenCheatSheet()
	local f = _G.PluribusCheatSheetFrame
	if not f then
		f = self:CreateFrame("PluribusCheatSheetFrame", UIParent, 680, 500, "Pluribus Shortcuts & Befehle", "Kompaktes Cheat Sheet für alle Befehle, Hotkeys & Minimap-Buttons")
		f:SetPoint("CENTER")
		f:SetFrameStrata("DIALOG")
		f:Hide()

		if self.MakeResizable then
			self:MakeResizable(f, { key = "cheatsheet", minW = 540, minH = 360, maxW = 960, maxH = 740 })
		end

		local scroll = self:CreateScrollFrame(f, "PluribusCheatSheetScroll", 652, 434)
		scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -48)
		scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -28, 14)

		local sections = {
			{
				title = "Minimap-Buttons & Hotkeys",
				items = {
					{ "Pluribus Orb (PLB)", "Linksklick: Hauptmenü · Rechtsklick: Einstellungen · Shift+Rechtsklick: Officer Console" },
					{ "Minimap: Loot-Tracker", "Linksklick: Schwebender Loot-Tracker · Rechtsklick: AtlasLoot / Loot Vault" },
					{ "Minimap: Combat Meter", "Linksklick: DPS/HPS Meter umschalten · Rechtsklick: Daten zurücksetzen" },
					{ "Minimap: Raid & DBM", "Linksklick: DBM · Rechtsklick: Raid-Notiz (MRT) · Shift+Linksklick: Marker-Leiste" },
					{ "Minimap: Kompass", "Linksklick: Kompass-HUD · Rechtsklick: Forever Wayfinder & Sammelrouten" },
					{ "Weltkarte Alt+Klick", "Route dorthin berechnen · Alt+Shift+Klick: Privaten Karten-Pin speichern" },
					{ "Gildenchat @Erwähnung", "@Name, @Mage, @Healer, @Alchemy oder @guild im /g Chat" },
				},
			},
			{
				title = "Navigation, Pins & Guides",
				items = {
					{ "/way <x> <y> [Name]", "Navigations-Ziel setzen (auch mit Komma, z.B. /way 42,5 61,0)" },
					{ "/pin [Name]", "Aktuelle Position als Pin speichern (/pin <x> <y> [Name] setzt Pin & Route)" },
					{ "/way clear · /way compass", "Aktive Route löschen oder Kompass-HUD ein-/ausblenden" },
					{ "/wowpro export | import | reset", "1-60 WoW-Pro Guide exportieren, importieren oder zurücksetzen" },
					{ "/datadump stats | export | sync | reset | toggle", "Welt-DataDump Statistik, JSON-Export, Peer-Sync oder Reset" },
				},
			},
			{
				title = "Raid, DBM, Combat & HealBot",
				items = {
					{ "/dbm pull <sek> · /dbm break <min>", "Synchronisierten Pull- oder Pausen-Timer starten" },
					{ "/dbm timer <sek> <Text>", "Lokalen eigenen Timer (Pizza-Timer) starten" },
					{ "/dbm raidtimer <sek> <Text>", "Eigenen Timer an den gesamten Raid senden" },
					{ "/dbm test · /dbm clear · /range <m>", "DBM-Testmodus, alle Timer leeren oder Abstands-Radar öffnen" },
					{ "/hb test <5|10|20|40|off> · /hb reset · /hb stats", "HealBot Test-Balken, Klassen-Standard oder Sitzungs-Statistik" },
					{ "/hb tank [Name] · /hb skin <name> · /decursive", "Private Tank umschalten, Skin wechseln oder Kompakt-MUF öffnen" },
					{ "/dps [hps|deaths|report|reset] · /rc · /cdconfig", "Combat Meter, Ready-Check Inspector oder Cooldown-Auswahl in Einstellungen" },
				},
			},
			{
				title = "Wirtschaft, Restocker, Gilde & Diagnose",
				items = {
					{ "/restock buy | bank | todo", "Beim Händler/Bank nachkaufen oder fehlende Items zur Einkaufsliste senden" },
					{ "/restock export · /restock import <Code>", "Restocker-Profil exportieren oder direkt per itemID=Menge importieren" },
					{ "/tax · /finanzamt [reset] · /mail", "Gildensteuer, Finanzamt-Cashflow oder Gilden-Postfach öffnen" },
					{ "/bags · /gearadvisor · /codex · /grm", "Taschen-UI, GearAdvisor, Codex/Attunements oder Guild Roster Manager" },
					{ "/sos · /idtip · /plberrors [clear|test]", "Open-World SOS senden, Tooltip-IDs umschalten oder Fehler-Log öffnen" },
					{ "/plbissue [bug|feature]", "GitHub Issues Link zum Bug melden oder Feature anfragen kopieren" },
					{ "/plbcmds · /shortcuts · /pluribus help", "Dieses Shortcuts Cheat Sheet jederzeit öffnen" },
				},
			},
		}

		local c = scroll.content
		local y = -4
		local rowW = 620
		for _, sec in ipairs(sections) do
			local hdr = self:CreateLabel(c, "|cfffbbf24" .. sec.title .. "|r", 1, 1, 1, "GameFontNormal")
			hdr:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
			y = y - 22

			for idx, item in ipairs(sec.items) do
				local row = self:CreateListRow(c, rowW, 24, idx)
				row:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)

				local cmdLbl = self:CreateLabel(row, "|cff38bdf8" .. item[1] .. "|r", 1, 1, 1, "GameFontHighlightSmall")
				cmdLbl:SetPoint("LEFT", row, "LEFT", 8, 0)
				cmdLbl:SetWidth(238)
				if cmdLbl.SetWordWrap then cmdLbl:SetWordWrap(false) end

				local descLbl = self:CreateLabel(row, item[2], 0.82, 0.88, 0.96, "GameFontHighlightSmall")
				descLbl:SetPoint("LEFT", cmdLbl, "RIGHT", 8, 0)
				descLbl:SetPoint("RIGHT", row, "RIGHT", -8, 0)
				if descLbl.SetWordWrap then descLbl:SetWordWrap(false) end

				y = y - 26
			end
			y = y - 8
		end
		c:SetHeight(math.max(410, math.abs(y) + 12))
	end

	f:Show()
	self:BringToFront(f)
	return f
end

function PluribusUIFramework:ToggleCheatSheet()
	local f = _G.PluribusCheatSheetFrame
	if f and f:IsShown() then
		f:Hide()
	else
		self:OpenCheatSheet()
	end
end

local function UrlEncodeSimple(str)
	local s = tostring(str or "")
	-- Strip WoW color escape sequences like |cff00ccff and |r
	s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	s = s:match("^%s*(.-)%s*$") or ""
	s = s:gsub("([^%w%-_%.~])", function(ch)
		return string.format("%%%02X", string.byte(ch))
	end)
	return s
end

-- Build the GitHub Issues URL for the requested mode ("issues" | "bug" | "feature")
function PluribusUIFramework:BuildGitHubIssueURL(contextTitle, mode)
	local base = _G.PLURIBUS_GITHUB_ISSUES_URL or "https://github.com/pemabr/PluribusSuite/issues"
	local m = string.lower(tostring(mode or "issues"))
	local cleanCtx = tostring(contextTitle or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):match("^%s*(.-)%s*$") or ""
	local ver = tostring(_G.PLURIBUS_SUITE_VERSION or "2.2.0")
	local prefix = cleanCtx ~= "" and (cleanCtx .. " (v" .. ver .. "): ") or ("Pluribus Suite (v" .. ver .. "): ")

	if m == "bug" then
		return base .. "/new?labels=type%3Abug&title=" .. UrlEncodeSimple("[Bug] " .. prefix)
	elseif m == "feature" or m == "enhancement" then
		return base .. "/new?labels=type%3Aenhancement&title=" .. UrlEncodeSimple("[Feature] " .. prefix)
	end
	return base
end

-- Copy-URL dialog for GitHub Issues (WoW addons cannot launch an external browser directly)
function PluribusUIFramework:OpenIssueReporter(contextTitle, mode)
	local f = _G.PluribusGitHubIssueDialog
	if not f then
		f = self:CreateFrame(
			"PluribusGitHubIssueDialog",
			UIParent,
			540,
			234,
			"Bug melden / Feature anfragen",
			"GitHub Issues (pemabr/PluribusSuite)"
		)
		f:SetPoint("CENTER")
		f:SetFrameStrata("DIALOG")
		f:Hide()

		local body = f.content or f

		local hint = self:CreateLabel(
			body,
			"WoW erlaubt AddOns keinen direkten Browser-Start. Kopiere den Link unten mit |cff38bdf8Strg+C (Ctrl+C)|r und füge ihn im Browser ein:",
			0.86, 0.90, 0.96, "GameFontHighlightSmall"
		)
		hint:SetPoint("TOPLEFT", body, "TOPLEFT", 14, -10)
		hint:SetWidth(510)
		hint:SetJustifyH("LEFT")

		local modeBtns = {}
		local function ApplyMode(newMode)
			f._mode = newMode or "issues"
			local url = PluribusUIFramework:BuildGitHubIssueURL(f._contextTitle, f._mode)
			f._currentURL = url
			for k, b in pairs(modeBtns) do
				if b.SetActiveState then b:SetActiveState(k == f._mode) end
			end
			if f.urlBox then
				f.urlBox:SetText(url)
				f.urlBox:SetFocus()
				f.urlBox:HighlightText()
			end
		end
		f.ApplyMode = ApplyMode

		local btnIssues = self:CreateButton(body, "GitHub Issues", 118, 24, function() ApplyMode("issues") end)
		btnIssues:SetPoint("TOPLEFT", hint, "BOTTOMLEFT", 0, -10)
		modeBtns.issues = btnIssues

		local btnBug = self:CreateButton(body, "Bug melden", 112, 24, function() ApplyMode("bug") end)
		btnBug:SetPoint("LEFT", btnIssues, "RIGHT", 6, 0)
		modeBtns.bug = btnBug

		local btnFeature = self:CreateButton(body, "Feature anfragen", 132, 24, function() ApplyMode("feature") end)
		btnFeature:SetPoint("LEFT", btnBug, "RIGHT", 6, 0)
		modeBtns.feature = btnFeature

		local urlBox = self:CreateInputBox(body, 386, 26)
		urlBox:SetPoint("TOPLEFT", btnIssues, "BOTTOMLEFT", 0, -12)
		urlBox:SetScript("OnEscapePressed", function() f:Hide() end)
		urlBox:SetScript("OnMouseUp", function(selfBox)
			selfBox:SetFocus()
			selfBox:HighlightText()
		end)
		urlBox:SetScript("OnTextChanged", function(selfBox, userInput)
			if userInput and f._currentURL and selfBox:GetText() ~= f._currentURL then
				selfBox:SetText(f._currentURL)
				selfBox:HighlightText()
			end
		end)
		f.urlBox = urlBox

		local copyBtn = self:CreateButton(body, "Markieren (Strg+C)", 120, 26, function()
			if f.urlBox then
				f.urlBox:SetFocus()
				f.urlBox:HighlightText()
			end
			if PluribusUIFramework.ShowNotification then
				PluribusUIFramework:ShowNotification("|cff4ade80Link markiert! Drücke Strg+C und öffne ihn im Browser.|r", 3.0)
			end
		end, true)
		copyBtn:SetPoint("LEFT", urlBox, "RIGHT", 6, 0)
		f.copyBtn = copyBtn

		local metaLbl = self:CreateLabel(body, "", 0.68, 0.78, 0.88, "GameFontHighlightSmall")
		metaLbl:SetPoint("TOPLEFT", urlBox, "BOTTOMLEFT", 2, -12)
		metaLbl:SetWidth(330)
		metaLbl:SetJustifyH("LEFT")
		f.metaLbl = metaLbl

		local errLogBtn = self:CreateButton(body, "Fehler-Log (/plberrors)", 150, 22, function()
			if _G.PluribusErrorLogger and _G.PluribusErrorLogger.Open then
				_G.PluribusErrorLogger:Open()
			end
		end)
		errLogBtn:SetPoint("TOPRIGHT", copyBtn, "BOTTOMRIGHT", 0, -10)
		f.errLogBtn = errLogBtn
	end

	f._contextTitle = contextTitle or "Pluribus Suite"
	local ver = tostring(_G.PLURIBUS_SUITE_VERSION or "2.2.0")
	local ch = tostring(_G.PLURIBUS_RELEASE_CHANNEL or "beta")
	if f.metaLbl then
		local cleanCtx = tostring(f._contextTitle):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
		f.metaLbl:SetText(string.format("Version: |cff38bdf8v%s|r (%s)  ·  Modul: |cffffffff%s|r", ver, ch, cleanCtx))
	end

	f:Show()
	self:BringToFront(f)
	if f.ApplyMode then
		f.ApplyMode(mode or "issues")
	end
	return f
end

function PluribusUIFramework:ShowNotification(message, duration)
	duration = duration or 3.5
	local notif = self:CreateFrame(nil, UIParent, 360, 44)
	notif:SetPoint("TOP", UIParent, "TOP", 0, -90)
	local msgLabel = self:CreateLabel(notif, message, nil, nil, nil, "GameFontHighlight")
	msgLabel:SetPoint("CENTER")
	local expireAt = GetTime() + duration
	notif:SetScript("OnUpdate", function(selfFrame)
		if GetTime() >= expireAt then
			selfFrame:Hide()
			selfFrame:SetScript("OnUpdate", nil)
		end
	end)
	notif:Show()
	return notif
end

-- Sleek visual gauge/meter with optional icon, tick marks, and rich hover tooltip for exact numbers
-- opts = { pct, r, g, b, label, rightText, icon, tooltipTitle, tooltipLines, onClick }
function PluribusUIFramework:CreateVisualGauge(parent, width, height, opts)
	opts = opts or {}
	local w = width or 240
	local h = height or 22
	local pct = math.max(0, math.min(100, tonumber(opts.pct) or 0))
	local r, g, b = opts.r or 0.22, opts.g or 0.74, opts.b or 0.97

	local f = CreateFrame(opts.onClick and "Button" or "Frame", nil, parent, BACKDROP_TEMPLATE)
	f:SetSize(w, h)
	self:ApplyBackdrop(f, 0.06, 0.08, 0.13, 0.96, 0.20, 0.27, 0.38, 0.88)

	local padL = 2
	if opts.icon then
		local icSz = math.max(14, h - 4)
		local ic = f:CreateTexture(nil, "ARTWORK")
		ic:SetSize(icSz, icSz)
		ic:SetPoint("LEFT", f, "LEFT", 2, 0)
		ic:SetTexture(opts.icon)
		ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		f.iconTex = ic
		padL = icSz + 5
	end

	local trackW = math.max(20, w - padL - 2)
	local fillW = math.max(0, math.floor((trackW * pct / 100) + 0.5))

	local fill = f:CreateTexture(nil, "BACKGROUND", nil, 1)
	fill:SetPoint("TOPLEFT", f, "TOPLEFT", padL, -2)
	fill:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", padL, 2)
	fill:SetWidth(math.max(1, fillW))
	fill:SetTexture("Interface\\Buttons\\WHITE8X8")
	fill:SetVertexColor(r, g, b, pct > 0 and 0.78 or 0)
	f.fillTex = fill

	local shine = f:CreateTexture(nil, "BACKGROUND", nil, 2)
	shine:SetPoint("TOPLEFT", fill, "TOPLEFT", 0, 0)
	shine:SetPoint("TOPRIGHT", fill, "TOPRIGHT", 0, 0)
	shine:SetHeight(math.max(2, math.floor(h * 0.35)))
	shine:SetTexture("Interface\\Buttons\\WHITE8X8")
	shine:SetVertexColor(1, 1, 1, pct > 0 and 0.14 or 0)

	-- Subtle quartile tick marks (25%, 50%, 75%)
	for _, q in ipairs({ 0.25, 0.50, 0.75 }) do
		local tick = f:CreateTexture(nil, "ARTWORK")
		tick:SetSize(1, math.max(4, h - 6))
		tick:SetPoint("LEFT", f, "LEFT", padL + math.floor(trackW * q), 0)
		tick:SetTexture("Interface\\Buttons\\WHITE8X8")
		tick:SetVertexColor(1, 1, 1, 0.10)
	end

	local lbl = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	lbl:SetPoint("LEFT", f, "LEFT", padL + 6, 0)
	lbl:SetJustifyH("LEFT")
	lbl:SetText(opts.label or "")
	f.label = lbl

	local rLbl = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	rLbl:SetPoint("RIGHT", f, "RIGHT", -6, 0)
	rLbl:SetJustifyH("RIGHT")
	rLbl:SetText(opts.rightText or "")
	f.rightLabel = rLbl

	if opts.tooltipTitle or opts.tooltipLines then
		f:EnableMouse(true)
		f:SetScript("OnEnter", function(selfF)
			selfF:SetBackdropBorderColor(r, g, b, 1)
			if GameTooltip then
				GameTooltip:SetOwner(selfF, "ANCHOR_TOP")
				if opts.tooltipTitle then
					GameTooltip:AddLine(opts.tooltipTitle, 1, 1, 1)
				end
				for _, ln in ipairs(opts.tooltipLines or {}) do
					if type(ln) == "table" then
						GameTooltip:AddDoubleLine(tostring(ln.left or ""), tostring(ln.right or ""), ln.lr or 0.75, ln.lg or 0.84, ln.lb or 0.94, ln.rr or 1, ln.rg or 1, ln.rb or 1)
					elseif type(ln) == "string" then
						GameTooltip:AddLine(ln, 0.86, 0.92, 0.98, true)
					end
				end
				GameTooltip:Show()
			end
		end)
		f:SetScript("OnLeave", function(selfF)
			selfF:SetBackdropBorderColor(0.20, 0.27, 0.38, 0.88)
			if GameTooltip then GameTooltip:Hide() end
		end)
	end

	if opts.onClick and f.SetScript then
		f:SetScript("OnClick", opts.onClick)
	end

	return f
end

-- Multi-segment proportional visual bar chart with hover tooltip (Talent split, Cashflow, Raid readiness)
-- segments = { { value, r, g, b, label }, ... }
function PluribusUIFramework:CreateSplitBar(parent, width, height, segments, tooltipTitle, tooltipLines)
	local w = width or 320
	local h = height or 18
	local f = CreateFrame("Frame", nil, parent, BACKDROP_TEMPLATE)
	f:SetSize(w, h)
	self:ApplyBackdrop(f, 0.06, 0.08, 0.13, 0.96, 0.20, 0.27, 0.38, 0.88)

	local total = 0
	for _, seg in ipairs(segments or {}) do
		total = total + math.max(0, tonumber(seg.value) or 0)
	end

	local innerW = math.max(10, w - 4)
	local curX = 2
	if total > 0 then
		for idx, seg in ipairs(segments or {}) do
			local val = math.max(0, tonumber(seg.value) or 0)
			if val > 0 then
				local segW = math.max(2, math.floor((val / total) * innerW + 0.5))
				if idx == #segments or (curX + segW) > (w - 2) then
					segW = math.max(1, (w - 2) - curX)
				end
				local tex = f:CreateTexture(nil, "BACKGROUND", nil, 1)
				tex:SetPoint("TOPLEFT", f, "TOPLEFT", curX, -2)
				tex:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", curX, 2)
				tex:SetWidth(segW)
				tex:SetTexture("Interface\\Buttons\\WHITE8X8")
				tex:SetVertexColor(seg.r or 0.3, seg.g or 0.7, seg.b or 0.95, 0.85)

				if seg.label and seg.label ~= "" and segW >= 34 then
					local sLbl = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
					sLbl:SetPoint("CENTER", tex, "CENTER", 0, 0)
					sLbl:SetText(seg.label)
				end
				curX = curX + segW
			end
		end
	else
		local emptyL = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		emptyL:SetPoint("CENTER", f, "CENTER", 0, 0)
		emptyL:SetText("|cff64748b-|r")
	end

	if tooltipTitle or tooltipLines or (segments and #segments > 0) then
		f:EnableMouse(true)
		f:SetScript("OnEnter", function(selfF)
			selfF:SetBackdropBorderColor(0.30, 0.78, 0.98, 1)
			if GameTooltip then
				GameTooltip:SetOwner(selfF, "ANCHOR_TOP")
				if tooltipTitle then
					GameTooltip:AddLine(tooltipTitle, 1, 1, 1)
				end
				if tooltipLines and #tooltipLines > 0 then
					for _, ln in ipairs(tooltipLines) do
						if type(ln) == "table" then
							GameTooltip:AddDoubleLine(tostring(ln.left or ""), tostring(ln.right or ""), ln.lr or 0.78, ln.lg or 0.86, ln.lb or 0.95, ln.rr or 1, ln.rg or 1, ln.rb or 1)
						elseif type(ln) == "string" then
							GameTooltip:AddLine(ln, 0.86, 0.92, 0.98, true)
						end
					end
				elseif total > 0 then
					for _, seg in ipairs(segments or {}) do
						local val = math.max(0, tonumber(seg.value) or 0)
						local pct = (val / total) * 100
						GameTooltip:AddDoubleLine(tostring(seg.title or seg.label or "Anteil"), string.format("%.0f%%", pct), seg.r or 0.8, seg.g or 0.85, seg.b or 0.95, 1, 1, 1)
					end
				end
				GameTooltip:Show()
			end
		end)
		f:SetScript("OnLeave", function(selfF)
			selfF:SetBackdropBorderColor(0.20, 0.27, 0.38, 0.88)
			if GameTooltip then GameTooltip:Hide() end
		end)
	end

	return f
end

_G.PluribusUIFramework = PluribusUIFramework
return PluribusUIFramework
