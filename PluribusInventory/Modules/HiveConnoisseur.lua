-- ============================================================================
-- Pluribus Provisions — Smart Consumables, Auto-Macros & Quick-Bar
-- Original clean-room implementation for the Pluribus Suite (GPLv3 License).
--   * Comprehensive Classic Food, Water, Combo, Buff-Food, Potions, Healthstone, Mana Gem & Bandage DB
--   * Dynamic fallback bag scanner so custom 1.60.1 foods/drinks/potions work automatically
--   * Automatic combat-safe Macro updater + 100% taint-safe Obsidian Quick-Bar
-- ============================================================================

PluribusHiveConnoisseur = PluribusHiveConnoisseur or {
	initialized = false,
	quickBar = nil,
	quickButtons = {},
	pendingCombatUpdate = false,
	best = {},
	bagCounts = {},
}
_G.PluribusHiveConnoisseur = PluribusHiveConnoisseur
_G.PluribusProvisions = PluribusHiveConnoisseur

-- Catalog format: [itemID] = { cat, minLvl, value, conjured, bgOnly, buff, combo }
-- cat: "food" | "water" | "bufffood" | "health" | "mana" | "bandage"
local CATALOG = {
	-- Conjured Food (Mage)
	[5349]  = { cat = "food", minLvl = 1,  value = 61,   conjured = true }, -- Conjured Muffin
	[1113]  = { cat = "food", minLvl = 5,  value = 243,  conjured = true }, -- Conjured Bread
	[1114]  = { cat = "food", minLvl = 15, value = 552,  conjured = true }, -- Conjured Rye
	[1487]  = { cat = "food", minLvl = 25, value = 874,  conjured = true }, -- Conjured Pumpernickel
	[8075]  = { cat = "food", minLvl = 35, value = 1392, conjured = true }, -- Conjured Sourdough
	[8076]  = { cat = "food", minLvl = 45, value = 2148, conjured = true }, -- Conjured Sweet Roll
	[22895] = { cat = "food", minLvl = 55, value = 3180, conjured = true }, -- Conjured Cinnamon Roll

	-- Conjured Water (Mage)
	[5350]  = { cat = "water", minLvl = 1,  value = 151,  conjured = true }, -- Conjured Water
	[2288]  = { cat = "water", minLvl = 5,  value = 436,  conjured = true }, -- Conjured Fresh Water
	[2136]  = { cat = "water", minLvl = 15, value = 835,  conjured = true }, -- Conjured Purified Water
	[3772]  = { cat = "water", minLvl = 25, value = 1344, conjured = true }, -- Conjured Spring Water
	[8077]  = { cat = "water", minLvl = 35, value = 1992, conjured = true }, -- Conjured Mineral Water
	[8078]  = { cat = "water", minLvl = 45, value = 2934, conjured = true }, -- Conjured Sparkling Water
	[8079]  = { cat = "water", minLvl = 55, value = 4200, conjured = true }, -- Conjured Crystal Water

	-- Combo Food + Water (Manna Biscuits & Holiday/BG)
	[19301] = { cat = "food", minLvl = 51, value = 4410, combo = true },               -- Alterac Manna Biscuit
	[13724] = { cat = "food", minLvl = 45, value = 4410, combo = true },               -- Enriched Manna Biscuit
	[20062] = { cat = "food", minLvl = 45, value = 2550, bgOnly = true },              -- Arathi Basin Enriched Ration
	[20063] = { cat = "food", minLvl = 35, value = 1550, bgOnly = true },              -- Arathi Basin Field Ration
	[19060] = { cat = "food", minLvl = 45, value = 2550, bgOnly = true },              -- Warsong Gulch Enriched Ration
	[19061] = { cat = "food", minLvl = 35, value = 1550, bgOnly = true },              -- Warsong Gulch Iron Ration

	-- Standard Vendor / Cooked Food (non-buff)
	[117]   = { cat = "food", minLvl = 1,  value = 61 },   -- Tough Jerky
	[2070]  = { cat = "food", minLvl = 1,  value = 61 },   -- Darnassian Bleu
	[4540]  = { cat = "food", minLvl = 1,  value = 61 },   -- Tough Hunk of Bread
	[4536]  = { cat = "food", minLvl = 1,  value = 61 },   -- Shiny Red Apple
	[4604]  = { cat = "food", minLvl = 1,  value = 61 },   -- Forest Mushroom Cap
	[2287]  = { cat = "food", minLvl = 5,  value = 243 },  -- Haunch of Meat
	[4541]  = { cat = "food", minLvl = 5,  value = 243 },  -- Freshly Baked Bread
	[414]   = { cat = "food", minLvl = 5,  value = 243 },  -- Dalaran Sharp
	[4537]  = { cat = "food", minLvl = 5,  value = 243 },  -- Tel'Abim Banana
	[3770]  = { cat = "food", minLvl = 15, value = 552 },  -- Mutton Chop
	[4542]  = { cat = "food", minLvl = 15, value = 552 },  -- Moist Cornbread
	[422]   = { cat = "food", minLvl = 15, value = 552 },  -- Dwarven Mild
	[4538]  = { cat = "food", minLvl = 15, value = 552 },  -- Snapvine Watermelon
	[3771]  = { cat = "food", minLvl = 25, value = 874 },  -- Wild Hog Shank
	[4544]  = { cat = "food", minLvl = 25, value = 874 },  -- Mulgore Spice Bread
	[1707]  = { cat = "food", minLvl = 25, value = 874 },  -- Stormwind Brie
	[4539]  = { cat = "food", minLvl = 25, value = 874 },  -- Goldenbark Apple
	[4599]  = { cat = "food", minLvl = 35, value = 1392 }, -- Cured Ham Steak
	[4601]  = { cat = "food", minLvl = 35, value = 1392 }, -- Soft Banana Bread
	[3927]  = { cat = "food", minLvl = 35, value = 1392 }, -- Fine Aged Cheddar
	[4602]  = { cat = "food", minLvl = 35, value = 1392 }, -- Moon Harvest Pumpkin
	[8952]  = { cat = "food", minLvl = 45, value = 2148 }, -- Roasted Quail
	[8950]  = { cat = "food", minLvl = 45, value = 2148 }, -- Homemade Cherry Pie
	[8932]  = { cat = "food", minLvl = 45, value = 2148 }, -- Alterac Swiss
	[8953]  = { cat = "food", minLvl = 45, value = 2148 }, -- Deep Fried Plantains
	[8957]  = { cat = "food", minLvl = 45, value = 2148 }, -- Spinefin Halibut
	[21552] = { cat = "food", minLvl = 45, value = 2148 }, -- Striped Yellowtail

	-- Standard Vendor Water
	[159]   = { cat = "water", minLvl = 1,  value = 151 },  -- Refreshing Spring Water
	[1179]  = { cat = "water", minLvl = 5,  value = 436 },  -- Ice Cold Milk
	[1205]  = { cat = "water", minLvl = 15, value = 835 },  -- Melon Juice
	[1708]  = { cat = "water", minLvl = 25, value = 1344 }, -- Sweet Nectar
	[1645]  = { cat = "water", minLvl = 35, value = 1992 }, -- Moonberry Juice
	[8766]  = { cat = "water", minLvl = 45, value = 2934 }, -- Morning Glory Dew
	[18300] = { cat = "water", minLvl = 55, value = 4200 }, -- Hyjal Nectar
	[19299] = { cat = "water", minLvl = 55, value = 4200 }, -- Fizzy Faire Drink
	[13813] = { cat = "water", minLvl = 45, value = 4410, buff = true }, -- Blessed Sunfruit Juice

	-- Well-Fed Buff Food
	[20452] = { cat = "bufffood", minLvl = 55, value = 3200, buff = true }, -- Smoked Desert Dumplings (+20 Str)
	[21023] = { cat = "bufffood", minLvl = 55, value = 3300, buff = true }, -- Dirge's Kickin' Chimaerok Chops (+25 Sta)
	[13928] = { cat = "bufffood", minLvl = 35, value = 2600, buff = true }, -- Grilled Squid (+10 Agi)
	[13931] = { cat = "bufffood", minLvl = 35, value = 2600, buff = true }, -- Nightfin Soup (+8 Mp5)
	[18254] = { cat = "bufffood", minLvl = 45, value = 2500, buff = true }, -- Runn Tum Tuber Surprise (+10 Int)
	[13810] = { cat = "bufffood", minLvl = 45, value = 2400, buff = true }, -- Blessed Sunfruit (+10 Str)
	[18045] = { cat = "bufffood", minLvl = 40, value = 2148, buff = true }, -- Tender Wolf Steak (+12 Sta/Spi)
	[12218] = { cat = "bufffood", minLvl = 40, value = 2148, buff = true }, -- Monster Omelet (+12 Sta/Spi)
	[21217] = { cat = "bufffood", minLvl = 30, value = 1800, buff = true }, -- Sagefish Delight (+6 Mp5)
	[21072] = { cat = "bufffood", minLvl = 10, value = 900,  buff = true }, -- Smoked Sagefish (+3 Mp5)
	[13927] = { cat = "bufffood", minLvl = 35, value = 1900, buff = true }, -- Cooked Glossy Mightfish (+10 Sta)

	-- Healthstones (Warlock Conjured — highest priority when preferConjured=true!)
	[5512]  = { cat = "health", minLvl = 1,  value = 120,  conjured = true }, -- Minor Healthstone
	[5511]  = { cat = "health", minLvl = 12, value = 300,  conjured = true }, -- Lesser Healthstone
	[5509]  = { cat = "health", minLvl = 24, value = 600,  conjured = true }, -- Healthstone
	[5510]  = { cat = "health", minLvl = 36, value = 960,  conjured = true }, -- Greater Healthstone
	[9421]  = { cat = "health", minLvl = 48, value = 1440, conjured = true }, -- Major Healthstone
	[19013] = { cat = "health", minLvl = 48, value = 1500, conjured = true }, -- Major Healthstone (Imp 2/2)

	-- Healing Potions & Tubers
	[118]   = { cat = "health", minLvl = 1,  value = 85 },   -- Minor Healing Potion
	[858]   = { cat = "health", minLvl = 3,  value = 160 },  -- Lesser Healing Potion
	[929]   = { cat = "health", minLvl = 12, value = 310 },  -- Healing Potion
	[1710]  = { cat = "health", minLvl = 21, value = 525 },  -- Greater Healing Potion
	[3928]  = { cat = "health", minLvl = 35, value = 800 },  -- Superior Healing Potion
	[13446] = { cat = "health", minLvl = 45, value = 1400 }, -- Major Healing Potion
	[18839] = { cat = "health", minLvl = 35, value = 850, bgOnly = true },  -- Combat Healing Potion
	[17348] = { cat = "health", minLvl = 45, value = 1450, bgOnly = true }, -- Major Healing Draught
	[11951] = { cat = "health", minLvl = 45, value = 900 },  -- Whipper Root Tuber

	-- Mana Gems (Mage Conjured)
	[5514]  = { cat = "mana", minLvl = 28, value = 400,  conjured = true }, -- Mana Agate
	[5513]  = { cat = "mana", minLvl = 38, value = 600,  conjured = true }, -- Mana Jade
	[8007]  = { cat = "mana", minLvl = 48, value = 850,  conjured = true }, -- Mana Citrine
	[8008]  = { cat = "mana", minLvl = 58, value = 1100, conjured = true }, -- Mana Ruby

	-- Mana Potions & Runes
	[2455]  = { cat = "mana", minLvl = 5,  value = 160 },  -- Minor Mana Potion
	[3385]  = { cat = "mana", minLvl = 14, value = 320 },  -- Lesser Mana Potion
	[3827]  = { cat = "mana", minLvl = 22, value = 525 },  -- Mana Potion
	[6149]  = { cat = "mana", minLvl = 31, value = 800 },  -- Greater Mana Potion
	[13443] = { cat = "mana", minLvl = 41, value = 1050 }, -- Superior Mana Potion
	[13444] = { cat = "mana", minLvl = 49, value = 1800 }, -- Major Mana Potion
	[18841] = { cat = "mana", minLvl = 35, value = 1100, bgOnly = true }, -- Combat Mana Potion
	[17351] = { cat = "mana", minLvl = 45, value = 1850, bgOnly = true }, -- Major Mana Draught
	[11952] = { cat = "mana", minLvl = 45, value = 500 },  -- Night Dragon's Breath

	-- Bandages (First Aid + BG)
	[1251]  = { cat = "bandage", minLvl = 1,  value = 66 },   -- Linen Bandage
	[2581]  = { cat = "bandage", minLvl = 1,  value = 114 },  -- Heavy Linen Bandage
	[3530]  = { cat = "bandage", minLvl = 1,  value = 161 },  -- Wool Bandage
	[3531]  = { cat = "bandage", minLvl = 1,  value = 301 },  -- Heavy Wool Bandage
	[6450]  = { cat = "bandage", minLvl = 1,  value = 400 },  -- Silk Bandage
	[6451]  = { cat = "bandage", minLvl = 1,  value = 640 },  -- Heavy Silk Bandage
	[8544]  = { cat = "bandage", minLvl = 1,  value = 800 },  -- Mageweave Bandage
	[8545]  = { cat = "bandage", minLvl = 1,  value = 1104 }, -- Heavy Mageweave Bandage
	[14529] = { cat = "bandage", minLvl = 1,  value = 1360 }, -- Runecloth Bandage
	[14530] = { cat = "bandage", minLvl = 1,  value = 2000 }, -- Heavy Runecloth Bandage
	[19307] = { cat = "bandage", minLvl = 51, value = 2100, bgOnly = true }, -- Alterac Heavy Runecloth Bandage
	[20066] = { cat = "bandage", minLvl = 45, value = 2050, bgOnly = true }, -- Arathi Basin Runecloth Bandage
	[19066] = { cat = "bandage", minLvl = 45, value = 2050, bgOnly = true }, -- Warsong Gulch Runecloth Bandage
}

PluribusHiveConnoisseur.CATALOG = CATALOG

local MACRO_DEFS = {
	{ key = "food",     name = "PlbFood",     label = "Essen",       icon = "Interface\\Icons\\INV_Misc_Food_14" },
	{ key = "water",    name = "PlbWater",    label = "Trinken",     icon = "Interface\\Icons\\INV_Drink_07" },
	{ key = "eatdrink", name = "PlbEatDrink", label = "Essen+Trink", icon = "Interface\\Icons\\INV_Misc_Food_73CinnamonRoll" },
	{ key = "bufffood", name = "PlbBuffFood", label = "Buff-Food",   icon = "Interface\\Icons\\INV_Misc_Food_64" },
	{ key = "health",   name = "PlbHealth",   label = "Heiltrank",   icon = "Interface\\Icons\\INV_Potion_54" },
	{ key = "mana",     name = "PlbMana",     label = "Manatrank",   icon = "Interface\\Icons\\INV_Potion_76" },
	{ key = "bandage",  name = "PlbBandage",  label = "Verband",     icon = "Interface\\Icons\\INV_Misc_Bandage_12" },
}
PluribusHiveConnoisseur.MACRO_DEFS = MACRO_DEFS

local function IsInBattleground()
	if IsInInstance then
		local inInst, instType = IsInInstance()
		if inInst and instType == "pvp" then return true end
	end
	return false
end

local function IsPlayerMage()
	if UnitClass then
		local _, tok = UnitClass("player")
		return tok == "MAGE"
	end
	return false
end

local function GetContainerNumSlotsSafe(bag)
	if C_Container and C_Container.GetContainerNumSlots then
		return C_Container.GetContainerNumSlots(bag) or 0
	elseif GetContainerNumSlots then
		return GetContainerNumSlots(bag) or 0
	end
	return 0
end

local function GetContainerSlotItemSafe(bag, slot)
	if C_Container and C_Container.GetContainerItemInfo then
		local info = C_Container.GetContainerItemInfo(bag, slot)
		if info and info.itemID then
			return info.itemID, info.stackCount or 1, info.hyperlink
		end
		return nil, 0, nil
	elseif GetContainerItemInfo then
		local _, count, _, _, _, _, link, _, _, itemID = GetContainerItemInfo(bag, slot)
		if not itemID and link and _G.PluribusUtils then
			itemID = _G.PluribusUtils:GetItemIDFromHyperlink(link)
		end
		return itemID, count or 1, link
	end
	return nil, 0, nil
end

function PluribusHiveConnoisseur:GetDB()
	local root
	if _G.PluribusHive and _G.PluribusHive.GetDB then
		root = _G.PluribusHive:GetDB()
	else
		_G.PluribusConnoisseurFallbackDB = _G.PluribusConnoisseurFallbackDB or {}
		root = _G.PluribusConnoisseurFallbackDB
	end
	root.connoisseur = root.connoisseur or {}
	local db = root.connoisseur
	if db.enabled == nil then db.enabled = true end
	if db.preferConjured == nil then db.preferConjured = true end
	if db.preferBGItems == nil then db.preferBGItems = true end
	if db.preferSmallestStack == nil then db.preferSmallestStack = false end
	if db.avoidBuffFood == nil then db.avoidBuffFood = true end
	if db.autoUpdateMacros == nil then db.autoUpdateMacros = true end
	if db.mageAutoConjure == nil then db.mageAutoConjure = true end
	if db.bandageSelf == nil then db.bandageSelf = true end
	if db.showQuickBar == nil then db.showQuickBar = false end
	if db.quickBarLocked == nil then db.quickBarLocked = false end
	if db.quickBarVertical == nil then db.quickBarVertical = false end
	if db.quickBarScale == nil then db.quickBarScale = 1.0 end
	db.blacklist = db.blacklist or {}
	db.overrides = db.overrides or {} -- [cat] = itemID
	return db
end

-- Dynamic fallback classifier for custom 1.60.1 items not yet in CATALOG
local function ClassifyUnknownConsumable(itemID)
	if not itemID or itemID <= 0 then return nil end
	local name, _, _, itemLevel, minLevel, itemType, itemSubType = nil, nil, nil, 0, 0, nil, nil
	if _G.PluribusUtils and _G.PluribusUtils.GetItemInfo then
		name, _, _, itemLevel, minLevel, itemType, itemSubType = _G.PluribusUtils:GetItemInfo(itemID)
	elseif GetItemInfo then
		name, _, _, itemLevel, minLevel, itemType, itemSubType = GetItemInfo(itemID)
	end
	if not name then return nil end
	local tLow = tostring(itemType or ""):lower()
	local sLow = tostring(itemSubType or ""):lower()
	local nLow = tostring(name):lower()
	local isConsumable = tLow:find("consumable", 1, true) or tLow:find("verbrauchbar", 1, true)
	if not isConsumable then return nil end

	local val = math.max(50, (tonumber(itemLevel) or 1) * 45)
	if sLow:find("bandage", 1, true) or sLow:find("verband", 1, true) or nLow:find("bandage", 1, true) or nLow:find("verband", 1, true) then
		return { cat = "bandage", minLvl = tonumber(minLevel) or 1, value = val }
	end
	if sLow:find("potion", 1, true) or sLow:find("trank", 1, true) or nLow:find("potion", 1, true) or nLow:find("trank", 1, true) then
		if nLow:find("mana", 1, true) then
			return { cat = "mana", minLvl = tonumber(minLevel) or 1, value = val }
		elseif nLow:find("heal", 1, true) or nLow:find("heil", 1, true) then
			return { cat = "health", minLvl = tonumber(minLevel) or 1, value = val }
		end
	end
	if sLow:find("food", 1, true) or sLow:find("drink", 1, true) or sLow:find("essen", 1, true) or sLow:find("trinken", 1, true) then
		local isConj = nLow:find("conjured", 1, true) or nLow:find("herbeigezaubert", 1, true)
		if nLow:find("water", 1, true) or nLow:find("wasser", 1, true) or nLow:find("milk", 1, true) or nLow:find("milch", 1, true)
			or nLow:find("juice", 1, true) or nLow:find("saft", 1, true) or nLow:find("nectar", 1, true) or nLow:find("nektar", 1, true)
			or nLow:find("dew", 1, true) or nLow:find("tau", 1, true) or nLow:find("drink", 1, true) or nLow:find("trank", 1, true) then
			return { cat = "water", minLvl = tonumber(minLevel) or 1, value = val, conjured = isConj }
		end
		return { cat = "food", minLvl = tonumber(minLevel) or 1, value = val, conjured = isConj }
	end
	return nil
end

function PluribusHiveConnoisseur:ScanAndSelectBest()
	local db = self:GetDB()
	local playerLvl = (UnitLevel and UnitLevel("player")) or 60
	local inBG = IsInBattleground()

	local counts = {}      -- [itemID] = totalCount
	local minStack = {}    -- [itemID] = smallest stack size in bags
	local metas = {}       -- [itemID] = catalog meta

	self._unknownClassifyCache = self._unknownClassifyCache or {}
	local unknownCache = self._unknownClassifyCache
	local unknownCacheCount = self._unknownClassifyCacheCount or 0
	if unknownCacheCount > 500 then
		unknownCache = {}
		self._unknownClassifyCache = unknownCache
		unknownCacheCount = 0
	end

	for bag = 0, 4 do
		local slots = GetContainerNumSlotsSafe(bag)
		for slot = 1, slots do
			local itemID, stack = GetContainerSlotItemSafe(bag, slot)
			if itemID and itemID > 0 and not db.blacklist[itemID] then
				local meta = CATALOG[itemID]
				if not meta then
					local cached = unknownCache[itemID]
					if cached == nil then
						local classified = ClassifyUnknownConsumable(itemID)
						if classified ~= nil then
							unknownCache[itemID] = classified
							unknownCacheCount = unknownCacheCount + 1
							meta = classified
						else
							local loadedName = (_G.PluribusUtils and _G.PluribusUtils.GetItemInfo and _G.PluribusUtils:GetItemInfo(itemID))
								or (GetItemInfo and GetItemInfo(itemID))
							if loadedName then
								unknownCache[itemID] = false
								unknownCacheCount = unknownCacheCount + 1
							end
						end
					elseif cached ~= false then
						meta = cached
					end
				end
				if meta then
					counts[itemID] = (counts[itemID] or 0) + (tonumber(stack) or 1)
					if not minStack[itemID] or (tonumber(stack) or 1) < minStack[itemID] then
						minStack[itemID] = tonumber(stack) or 1
					end
					metas[itemID] = meta
				end
			end
		end
	end
	self._unknownClassifyCacheCount = unknownCacheCount

	self.bagCounts = counts

	local function ScoreItem(itemID, meta, targetCat)
		if not meta then return -1 end
		if (meta.minLvl or 1) > playerLvl then return -1 end
		if meta.bgOnly and not inBG then return -1 end
		if targetCat == "food" then
			if meta.cat == "bufffood" and db.avoidBuffFood ~= false then return -1 end
			if meta.cat ~= "food" and meta.cat ~= "bufffood" then return -1 end
		elseif targetCat == "water" then
			if meta.cat ~= "water" and not meta.combo then return -1 end
		elseif targetCat == "combo" then
			if not meta.combo then return -1 end
		else
			if meta.cat ~= targetCat then return -1 end
		end

		local score = tonumber(meta.value) or 100
		if db.overrides[targetCat] == itemID then
			score = score + 1000000
		end
		if meta.bgOnly and inBG and db.preferBGItems ~= false then
			score = score + 200000
		end
		if meta.conjured and db.preferConjured ~= false then
			score = score + 100000
		end
		if db.preferSmallestStack then
			-- Prefer clearing partial stacks within same tier
			local st = minStack[itemID] or 20
			score = score + math.max(0, 50 - st) * 150
		end
		return score
	end

	local best = {}
	for _, cat in ipairs({ "food", "water", "combo", "bufffood", "health", "mana", "bandage" }) do
		local bestID, bestScore = nil, -1
		for itemID, meta in pairs(metas) do
			if (counts[itemID] or 0) > 0 then
				local sc = ScoreItem(itemID, meta, cat)
				if sc > bestScore then
					bestScore = sc
					bestID = itemID
				end
			end
		end
		if bestID then
			local n, _, _, _, _, _, _, _, _, icon = nil, nil, nil, nil, nil, nil, nil, nil, nil, nil
			if _G.PluribusUtils and _G.PluribusUtils.GetItemInfo then
				n, _, _, _, _, _, _, _, _, icon = _G.PluribusUtils:GetItemInfo(bestID)
			elseif GetItemInfo then
				n, _, _, _, _, _, _, _, _, icon = GetItemInfo(bestID)
			end
			best[cat] = {
				itemID = bestID,
				name = n or ("Item #" .. tostring(bestID)),
				icon = icon or (_G.PluribusUtils and _G.PluribusUtils:GetItemIcon(bestID)) or "Interface\\Icons\\INV_Misc_QuestionMark",
				count = counts[bestID] or 0,
				meta = metas[bestID],
			}
		end
	end

	self.best = best
	return best
end

function PluribusHiveConnoisseur:BuildMacroBody(key)
	local db = self:GetDB()
	local b = self.best or {}
	local isMage = IsPlayerMage()

	if key == "food" then
		if b.food then
			return "#showtooltip item:" .. b.food.itemID .. "\n/use item:" .. b.food.itemID
		elseif isMage and db.mageAutoConjure ~= false then
			return "#showtooltip\n/cast Conjure Food"
		end
		return "#showtooltip\n/stopmacro"
	elseif key == "water" then
		if b.water then
			return "#showtooltip item:" .. b.water.itemID .. "\n/use item:" .. b.water.itemID
		elseif isMage and db.mageAutoConjure ~= false then
			return "#showtooltip\n/cast Conjure Water"
		end
		return "#showtooltip\n/stopmacro"
	elseif key == "eatdrink" then
		if b.combo then
			return "#showtooltip item:" .. b.combo.itemID .. "\n/use item:" .. b.combo.itemID
		end
		local lines = {}
		if b.water then
			table.insert(lines, "#showtooltip item:" .. b.water.itemID)
		elseif b.food then
			table.insert(lines, "#showtooltip item:" .. b.food.itemID)
		else
			table.insert(lines, "#showtooltip")
		end
		if b.food then table.insert(lines, "/use item:" .. b.food.itemID) end
		if b.water then table.insert(lines, "/use item:" .. b.water.itemID) end
		if #lines == 1 then table.insert(lines, "/stopmacro") end
		return table.concat(lines, "\n")
	elseif key == "bufffood" then
		if b.bufffood then
			return "#showtooltip item:" .. b.bufffood.itemID .. "\n/use item:" .. b.bufffood.itemID
		end
		return "#showtooltip\n/stopmacro"
	elseif key == "health" then
		if b.health then
			return "#showtooltip item:" .. b.health.itemID .. "\n/use item:" .. b.health.itemID
		end
		return "#showtooltip\n/stopmacro"
	elseif key == "mana" then
		if b.mana then
			return "#showtooltip item:" .. b.mana.itemID .. "\n/use item:" .. b.mana.itemID
		end
		return "#showtooltip\n/stopmacro"
	elseif key == "bandage" then
		if b.bandage then
			if db.bandageSelf ~= false then
				return "#showtooltip item:" .. b.bandage.itemID .. "\n/use [@player] item:" .. b.bandage.itemID
			end
			return "#showtooltip item:" .. b.bandage.itemID .. "\n/use item:" .. b.bandage.itemID
		end
		return "#showtooltip\n/stopmacro"
	end
	return "#showtooltip"
end

function PluribusHiveConnoisseur:UpdateMacros(createIfMissing)
	if InCombatLockdown and InCombatLockdown() then
		self.pendingCombatUpdate = true
		return 0
	end
	if not GetMacroIndexByName or not EditMacro then return 0 end

	local updated = 0
	for _, def in ipairs(MACRO_DEFS) do
		local body = self:BuildMacroBody(def.key)
		local idx = GetMacroIndexByName(def.name)
		if idx and idx > 0 then
			local iconToUse = "INV_MISC_QUESTIONMARK"
			if GetMacroInfo then
				local okInfo, _, existingIcon = pcall(GetMacroInfo, idx)
				if okInfo and existingIcon and existingIcon ~= "" then
					iconToUse = existingIcon
				end
			end
			pcall(EditMacro, idx, def.name, iconToUse, body)
			updated = updated + 1
		elseif createIfMissing and CreateMacro then
			-- Per-character macro (true) when space allows, else general
			local numGlobal, numChar = 0, 0
			if GetNumMacros then numGlobal, numChar = GetNumMacros() end
			local perChar = (numChar or 0) < 18
			if perChar or (numGlobal or 0) < 120 then
				local ok = pcall(CreateMacro, def.name, "INV_MISC_QUESTIONMARK", body, perChar)
				if ok then updated = updated + 1 end
			end
		end
	end
	return updated
end

-- ============================================================================
-- TAINT-SAFE FLOATING CONNOISSEUR QUICK-BAR (Zero BackdropTemplate on Secure!)
-- ============================================================================
function PluribusHiveConnoisseur:CreateQuickBar()
	if self.quickBar then return self.quickBar end
	if InCombatLockdown and InCombatLockdown() then
		self.pendingCombatUpdate = true
		return nil
	end
	local UI = _G.PluribusUIFramework
	if not UI then return nil end

	-- Outer decorative container (normal Frame, safe for BackdropTemplate)
	local bar = CreateFrame("Frame", "PluribusConnoisseurBar", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	bar:SetSize(272, 46)
	bar:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 168)
	bar:SetFrameStrata("MEDIUM")
	bar:SetClampedToScreen(true)
	bar:SetMovable(true)
	bar:EnableMouse(true)
	bar:RegisterForDrag("LeftButton")
	UI:ApplyBackdrop(bar, 0.06, 0.08, 0.13, 0.92, 0.22, 0.56, 0.78, 0.90)

	bar:SetScript("OnDragStart", function(selfBar)
		if InCombatLockdown and InCombatLockdown() then return end
		local db = PluribusHiveConnoisseur:GetDB()
		if not db.quickBarLocked then
			selfBar:StartMoving()
		end
	end)
	bar:SetScript("OnDragStop", function(selfBar)
		if InCombatLockdown and InCombatLockdown() then return end
		selfBar:StopMovingOrSizing()
		local db = PluribusHiveConnoisseur:GetDB()
		local pt, _, relPt, x, y = selfBar:GetPoint(1)
		db.quickBarPos = { pt or "BOTTOM", relPt or "BOTTOM", math.floor(x or 0), math.floor(y or 168) }
	end)

	local slotDefs = {
		{ key = "food",     short = "Ess" },
		{ key = "water",    short = "Trk" },
		{ key = "bufffood", short = "Buf" },
		{ key = "health",   short = "HP" },
		{ key = "mana",     short = "MP" },
		{ key = "bandage",  short = "Vbd" },
	}
	self.quickButtons = {}

	for idx, sd in ipairs(slotDefs) do
		-- Pure SecureActionButtonTemplate (NEVER mixed with BackdropTemplate -> ZERO Blizzard Taint!)
		local btn = CreateFrame("Button", "PluribusConnQuickBtn_" .. sd.key, bar, "SecureActionButtonTemplate")
		btn:SetSize(38, 38)
		btn:RegisterForClicks("AnyUp")
		btn:SetAttribute("type", "macro")
		btn:SetAttribute("macrotext", "")

		local bg = btn:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints(btn)
		bg:SetColorTexture(0.10, 0.13, 0.19, 0.95)

		local icon = btn:CreateTexture(nil, "ARTWORK")
		icon:SetPoint("TOPLEFT", btn, "TOPLEFT", 2, -2)
		icon:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -2, 2)
		icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		btn.icon = icon

		local countFS = btn:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
		countFS:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -2, 2)
		btn.countFS = countFS

		local tagFS = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		tagFS:SetPoint("TOPLEFT", btn, "TOPLEFT", 2, -2)
		tagFS:SetText("|cff94a3b8" .. sd.short .. "|r")
		btn.tagFS = tagFS

		btn:SetScript("OnEnter", function(selfBtn)
			if GameTooltip then
				GameTooltip:SetOwner(selfBtn, "ANCHOR_TOP")
				local info = PluribusHiveConnoisseur.best and PluribusHiveConnoisseur.best[sd.key]
				if info and info.itemID and _G.PluribusUtils then
					_G.PluribusUtils:SetTooltipItem(GameTooltip, info.itemID)
				else
					GameTooltip:SetText("Connoisseur: " .. sd.short, 0.22, 0.74, 0.97)
					GameTooltip:AddLine("Kein passendes Item in den Taschen.", 0.75, 0.80, 0.88)
				end
				GameTooltip:Show()
			end
		end)
		btn:SetScript("OnLeave", function()
			if GameTooltip then GameTooltip:Hide() end
		end)

		btn._connKey = sd.key
		self.quickButtons[idx] = btn
	end

	local db = self:GetDB()
	if type(db.quickBarPos) == "table" and db.quickBarPos[1] then
		bar:ClearAllPoints()
		bar:SetPoint(db.quickBarPos[1], UIParent, db.quickBarPos[2] or "BOTTOM", db.quickBarPos[3] or 0, db.quickBarPos[4] or 168)
	end
	if UI and UI.MakeResizable then
		UI:MakeResizable(bar, {
			storageKey = "PluribusConnoisseurBar",
			blockInCombat = true,
			minWidth = 46,
			minHeight = 42,
			maxWidth = 640,
			maxHeight = 420,
			onResize = function(newW, newH, isFinal)
				if not isFinal or (InCombatLockdown and InCombatLockdown()) then return end
				local base = (db.quickBarVertical and 260 or 260)
				local ref = db.quickBarVertical and newH or newW
				db.quickBarScale = math.max(0.65, math.min(1.65, ref / base))
				bar:SetScale(db.quickBarScale)
			end,
		})
	end
	bar:Hide()
	self.quickBar = bar
	self:LayoutQuickBar()
	return bar
end

function PluribusHiveConnoisseur:LayoutQuickBar()
	if not self.quickBar then return end
	if InCombatLockdown and InCombatLockdown() then
		self.pendingCombatUpdate = true
		return
	end
	local db = self:GetDB()
	local vert = db.quickBarVertical == true
	local n = #self.quickButtons
	if vert then
		self.quickBar:SetSize(46, 8 + n * 42)
	else
		self.quickBar:SetSize(8 + n * 42, 46)
	end
	self.quickBar:SetScale(tonumber(db.quickBarScale) or 1.0)

	for idx, btn in ipairs(self.quickButtons) do
		btn:ClearAllPoints()
		if vert then
			btn:SetPoint("TOPLEFT", self.quickBar, "TOPLEFT", 4, -4 - (idx - 1) * 42)
		else
			btn:SetPoint("TOPLEFT", self.quickBar, "TOPLEFT", 4 + (idx - 1) * 42, -4)
		end
	end
	self.quickBar:SetShown(db.showQuickBar == true)
end

function PluribusHiveConnoisseur:RefreshQuickBar()
	local db = self:GetDB()
	local inCombat = InCombatLockdown and InCombatLockdown()
	if db.showQuickBar and not self.quickBar then
		if inCombat then
			self.pendingCombatUpdate = true
			return
		end
		self:CreateQuickBar()
	end
	if not self.quickBar then return end

	if inCombat then
		self.pendingCombatUpdate = true
	else
		self:LayoutQuickBar()
	end

	for _, btn in ipairs(self.quickButtons) do
		local key = btn._connKey
		local info = self.best and self.best[key]
		if info then
			btn.icon:SetTexture(info.icon)
			btn.icon:SetDesaturated(false)
			btn.countFS:SetText(tostring(info.count or 0))
		else
			local defIcon = "Interface\\Icons\\INV_Misc_QuestionMark"
			for _, d in ipairs(MACRO_DEFS) do
				if d.key == key then defIcon = d.icon; break end
			end
			btn.icon:SetTexture(defIcon)
			btn.icon:SetDesaturated(true)
			btn.countFS:SetText("0")
		end
		if not inCombat then
			local body = self:BuildMacroBody(key)
			btn:SetAttribute("type", "macro")
			btn:SetAttribute("macrotext", body)
		end
	end
end

function PluribusHiveConnoisseur:RefreshAll()
	local db = self:GetDB()
	if db.enabled == false then return end
	self:ScanAndSelectBest()
	if db.autoUpdateMacros ~= false then
		self:UpdateMacros(false)
	end
	self:RefreshQuickBar()
	if _G.PluribusHiveRestocker and _G.PluribusHiveRestocker.RefreshUI then
		_G.PluribusHiveRestocker:RefreshUI()
	end
end

function PluribusHiveConnoisseur:ToggleBlacklist(itemID)
	itemID = tonumber(itemID)
	if not itemID or itemID <= 0 then return end
	local db = self:GetDB()
	if db.blacklist[itemID] then
		db.blacklist[itemID] = nil
	else
		db.blacklist[itemID] = true
	end
	self:RefreshAll()
end

function PluribusHiveConnoisseur:SetOverride(cat, itemID)
	local db = self:GetDB()
	if not itemID or tonumber(itemID) <= 0 then
		db.overrides[cat] = nil
	else
		db.overrides[cat] = tonumber(itemID)
	end
	self:RefreshAll()
end

function PluribusHiveConnoisseur:Initialize()
	if self.initialized then return end
	self.initialized = true

	local f = CreateFrame("Frame")
	for _, ev in ipairs({
		"PLAYER_ENTERING_WORLD",
		"BAG_UPDATE_DELAYED",
		"PLAYER_LEVEL_UP",
		"PLAYER_REGEN_ENABLED",
		"ZONE_CHANGED_NEW_AREA",
	}) do
		pcall(f.RegisterEvent, f, ev)
	end

	local pendingBag = false
	f:SetScript("OnEvent", function(_, event)
		if event == "PLAYER_REGEN_ENABLED" then
			if PluribusHiveConnoisseur.pendingCombatUpdate then
				PluribusHiveConnoisseur.pendingCombatUpdate = false
				PluribusHiveConnoisseur:RefreshAll()
			end
		elseif event == "BAG_UPDATE_DELAYED" then
			if not pendingBag then
				pendingBag = true
				if C_Timer and C_Timer.After then
					C_Timer.After(0.25, function()
						pendingBag = false
						PluribusHiveConnoisseur:RefreshAll()
					end)
				else
					pendingBag = false
					PluribusHiveConnoisseur:RefreshAll()
				end
			end
		else
			PluribusHiveConnoisseur:RefreshAll()
		end
	end)
	self.eventFrame = f
end

return PluribusHiveConnoisseur
