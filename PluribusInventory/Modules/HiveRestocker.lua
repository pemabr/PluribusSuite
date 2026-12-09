-- ============================================================================
-- Pluribus Quartermaster — Multi-Profile Auto-Restock & Bank Manager
-- Original clean-room implementation for the Pluribus Suite (GPLv3 License).
--   * Multi-Profile Restock Lists (Standard, Raid, PvP, Custom) + Import/Export
--   * Stack-Aware Automated Vendor Buying & Bank Withdraw/Deposit with Shift-bypass
--   * 1-Click sync of missing consumables to Pluribus To-Do & Pluribus Market Shopping List
-- ============================================================================

PluribusHiveRestocker = PluribusHiveRestocker or {
	initialized = false,
	frame = nil,
	activeTab = "restocker", -- restocker | connoisseur | presets | io
	merchantOpen = false,
	bankOpen = false,
	merchantBtn = nil,
	bankBtn = nil,
	_bankMoveQueue = {},
	_bankPumpActive = false,
}
_G.PluribusHiveRestocker = PluribusHiveRestocker
_G.PluribusQuartermaster = PluribusHiveRestocker

-- Curated Classic Class Starter Presets (Reagents, Poisons, Ammo, Water/Food, Bandages, Raid Consumables)
local CLASS_PRESETS = {
	MAGE = {
		label = "Magier (Runen, Pulver & Raid)",
		items = {
			{ id = 17031, name = "Rune of Teleportation", amount = 20 },
			{ id = 17032, name = "Rune of Portals", amount = 20 },
			{ id = 17020, name = "Arcane Powder", amount = 40 },
			{ id = 17056, name = "Light Feather", amount = 20 },
			{ id = 13444, name = "Major Mana Potion", amount = 10, buy = false, bank = true },
			{ id = 14530, name = "Heavy Runecloth Bandage", amount = 20, buy = false, bank = true },
		},
	},
	PRIEST = {
		label = "Priester (Kerzen, Wasser & Tränke)",
		items = {
			{ id = 17029, name = "Sacred Candle", amount = 40 },
			{ id = 17056, name = "Light Feather", amount = 20 },
			{ id = 8766,  name = "Morning Glory Dew", amount = 40 },
			{ id = 13444, name = "Major Mana Potion", amount = 10, buy = false, bank = true },
			{ id = 13931, name = "Nightfin Soup", amount = 10, buy = false, bank = true },
			{ id = 14530, name = "Heavy Runecloth Bandage", amount = 20, buy = false, bank = true },
		},
	},
	ROGUE = {
		label = "Schurke (Gifte, Blend-/Blitzpulver & Disteltee)",
		items = {
			{ id = 5140,  name = "Flash Powder", amount = 20 },
			{ id = 5530,  name = "Blinding Powder", amount = 20, buy = false, bank = true },
			{ id = 8928,  name = "Instant Poison VI", amount = 20, buy = false, bank = true },
			{ id = 7676,  name = "Thistle Tea", amount = 10, buy = false, bank = true },
			{ id = 8952,  name = "Roasted Quail", amount = 20 },
			{ id = 14530, name = "Heavy Runecloth Bandage", amount = 20, buy = false, bank = true },
		},
	},
	HUNTER = {
		label = "Jäger (Pfeile/Kugeln, Tierfutter & Wasser)",
		items = {
			{ id = 11285, name = "Jagged Arrow", amount = 1600 },
			{ id = 11284, name = "Accurate Slugs", amount = 800, enabled = false },
			{ id = 8952,  name = "Roasted Quail", amount = 40 },
			{ id = 8766,  name = "Morning Glory Dew", amount = 20 },
			{ id = 14530, name = "Heavy Runecloth Bandage", amount = 20, buy = false, bank = true },
		},
	},
	WARRIOR = {
		label = "Krieger (Essen, Verbände, Heiltränke & Wetzsteine)",
		items = {
			{ id = 8952,  name = "Roasted Quail", amount = 40 },
			{ id = 14530, name = "Heavy Runecloth Bandage", amount = 20, buy = false, bank = true },
			{ id = 13446, name = "Major Healing Potion", amount = 10, buy = false, bank = true },
			{ id = 12404, name = "Dense Sharpening Stone", amount = 10, buy = false, bank = true },
			{ id = 3387,  name = "Limited Invulnerability Potion", amount = 5, buy = false, bank = true },
		},
	},
	PALADIN = {
		label = "Paladin (Symbole, Wasser & Tränke)",
		items = {
			{ id = 21177, name = "Symbol of Kings", amount = 100 },
			{ id = 17033, name = "Symbol of Divinity", amount = 10 },
			{ id = 8766,  name = "Morning Glory Dew", amount = 40 },
			{ id = 13444, name = "Major Mana Potion", amount = 10, buy = false, bank = true },
			{ id = 14530, name = "Heavy Runecloth Bandage", amount = 20, buy = false, bank = true },
		},
	},
	SHAMAN = {
		label = "Schamane (Ankhs, Fischöl, Schuppen & Wasser)",
		items = {
			{ id = 17030, name = "Ankh", amount = 10 },
			{ id = 17057, name = "Shiny Fish Scales", amount = 20 },
			{ id = 17058, name = "Fish Oil", amount = 20 },
			{ id = 8766,  name = "Morning Glory Dew", amount = 40 },
			{ id = 13444, name = "Major Mana Potion", amount = 10, buy = false, bank = true },
		},
	},
	DRUID = {
		label = "Druide (Samen, Dornwurzel, Wasser & Tränke)",
		items = {
			{ id = 17026, name = "Wild Thornroot", amount = 40 },
			{ id = 17038, name = "Ironwood Seed", amount = 20 },
			{ id = 8766,  name = "Morning Glory Dew", amount = 40 },
			{ id = 13444, name = "Major Mana Potion", amount = 10, buy = false, bank = true },
			{ id = 14530, name = "Heavy Runecloth Bandage", amount = 20, buy = false, bank = true },
		},
	},
	WARLOCK = {
		label = "Hexenmeister (Dämonensteine, Wasser & Bandagen)",
		items = {
			{ id = 5565,  name = "Infernal Stone", amount = 5 },
			{ id = 16583, name = "Demonic Figurine", amount = 5 },
			{ id = 8766,  name = "Morning Glory Dew", amount = 40 },
			{ id = 8952,  name = "Roasted Quail", amount = 20 },
			{ id = 14530, name = "Heavy Runecloth Bandage", amount = 20, buy = false, bank = true },
		},
	},
}

local CLASS_ORDER = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }

-- Container helpers (Classic Era + 1.60.1 C_Container / legacy compatibility)
local function GetBagNumSlots(bag)
	if C_Container and C_Container.GetContainerNumSlots then
		return C_Container.GetContainerNumSlots(bag) or 0
	elseif GetContainerNumSlots then
		return GetContainerNumSlots(bag) or 0
	end
	return 0
end

local function GetBagItemData(bag, slot)
	if C_Container and C_Container.GetContainerItemInfo then
		local info = C_Container.GetContainerItemInfo(bag, slot)
		if info and info.itemID then
			return info.itemID, info.stackCount or 1, info.isLocked, info.hyperlink
		end
		return nil, 0, false, nil
	elseif GetContainerItemInfo then
		local _, count, locked, _, _, _, link, _, _, itemID = GetContainerItemInfo(bag, slot)
		if not itemID and link and _G.PluribusUtils then
			itemID = _G.PluribusUtils:GetItemIDFromHyperlink(link)
		end
		return itemID, count or 1, locked, link
	end
	return nil, 0, false, nil
end

local function UseBagItemSafe(bag, slot)
	if InCombatLockdown and InCombatLockdown() then return end
	if C_Container and C_Container.UseContainerItem then
		pcall(C_Container.UseContainerItem, bag, slot)
	elseif UseContainerItem then
		pcall(UseContainerItem, bag, slot)
	end
end

local function SplitBagItemSafe(bag, slot, qty)
	if InCombatLockdown and InCombatLockdown() then return end
	if C_Container and C_Container.SplitContainerItem then
		pcall(C_Container.SplitContainerItem, bag, slot, qty)
	elseif SplitContainerItem then
		pcall(SplitContainerItem, bag, slot, qty)
	end
end

local function PickupBagItemSafe(bag, slot)
	if InCombatLockdown and InCombatLockdown() then return end
	if C_Container and C_Container.PickupContainerItem then
		pcall(C_Container.PickupContainerItem, bag, slot)
	elseif PickupContainerItem then
		pcall(PickupContainerItem, bag, slot)
	end
end

local function GetAllBankBagIDs()
	local ids = { -1 } -- Main bank container
	local firstBankBag = (NUM_BAG_SLOTS or 4) + 1
	local lastBankBag = firstBankBag + (NUM_BANKBAGSLOTS or 6) - 1
	for b = firstBankBag, lastBankBag do
		table.insert(ids, b)
	end
	return ids
end

local function ScanAllBagCounts()
	local counts = {}
	for bag = 0, 4 do
		local slots = GetBagNumSlots(bag)
		for slot = 1, slots do
			local id, count = GetBagItemData(bag, slot)
			if id then
				counts[id] = (counts[id] or 0) + (tonumber(count) or 1)
			end
		end
	end
	return counts
end

local function ScanAllBankCountsLiveOrCached(items)
	local counts = {}
	if PluribusHiveRestocker.bankOpen then
		for _, bag in ipairs(GetAllBankBagIDs()) do
			local slots = GetBagNumSlots(bag)
			for slot = 1, slots do
				local id, count = GetBagItemData(bag, slot)
				if id then
					counts[id] = (counts[id] or 0) + (tonumber(count) or 1)
				end
			end
		end
		return counts
	end
	if _G.PluribusHiveInventory and _G.PluribusHiveInventory.GetItemCounts and type(items) == "table" then
		for _, rule in ipairs(items) do
			local id = rule and rule.itemID
			if id and counts[id] == nil then
				local c = _G.PluribusHiveInventory:GetItemCounts(id)
				counts[id] = (c and tonumber(c.selfBank)) or 0
			end
		end
	end
	return counts
end

local function CountItemInBags(itemID)
	local total = 0
	for bag = 0, 4 do
		local slots = GetBagNumSlots(bag)
		for slot = 1, slots do
			local id, count = GetBagItemData(bag, slot)
			if id == itemID then
				total = total + (tonumber(count) or 1)
			end
		end
	end
	return total
end

local function CountItemInBankLiveOrCached(itemID)
	if PluribusHiveRestocker.bankOpen then
		local total = 0
		for _, bag in ipairs(GetAllBankBagIDs()) do
			local slots = GetBagNumSlots(bag)
			for slot = 1, slots do
				local id, count = GetBagItemData(bag, slot)
				if id == itemID then
					total = total + (tonumber(count) or 1)
				end
			end
		end
		return total
	end
	if _G.PluribusHiveInventory and _G.PluribusHiveInventory.GetItemCounts then
		local c = _G.PluribusHiveInventory:GetItemCounts(itemID)
		if c and c.selfBank then return tonumber(c.selfBank) or 0 end
	end
	return 0
end

local function FindEmptySlot(bagList)
	for _, bag in ipairs(bagList) do
		local slots = GetBagNumSlots(bag)
		for slot = 1, slots do
			local id = GetBagItemData(bag, slot)
			if not id then
				return bag, slot
			end
		end
	end
	return nil, nil
end

local function GetItemNameAndIcon(itemID, fallbackName)
	local n, icon
	if _G.PluribusUtils and _G.PluribusUtils.GetItemInfo then
		local nm, _, _, _, _, _, _, _, _, tex = _G.PluribusUtils:GetItemInfo(itemID)
		n, icon = nm, tex
	elseif GetItemInfo then
		local nm, _, _, _, _, _, _, _, _, tex = GetItemInfo(itemID)
		n, icon = nm, tex
	end
	if not icon and _G.PluribusUtils and _G.PluribusUtils.GetItemIcon then
		icon = _G.PluribusUtils:GetItemIcon(itemID)
	end
	return n or fallbackName or ("Item #" .. tostring(itemID)), icon or "Interface\\Icons\\INV_Misc_QuestionMark"
end

-- ============================================================================
-- PERSISTENT MULTI-PROFILE DATABASE
-- ============================================================================
function PluribusHiveRestocker:GetDB()
	local root
	if _G.PluribusHive and _G.PluribusHive.GetDB then
		root = _G.PluribusHive:GetDB()
	else
		_G.PluribusRestockerFallbackDB = _G.PluribusRestockerFallbackDB or {}
		root = _G.PluribusRestockerFallbackDB
	end
	root.restocker = root.restocker or {}
	local db = root.restocker
	db.prefs = db.prefs or {}
	if db.prefs.autoBuyVendor == nil then db.prefs.autoBuyVendor = true end
	if db.prefs.autoRestockBank == nil then db.prefs.autoRestockBank = true end
	if db.prefs.autoDepositOverstock == nil then db.prefs.autoDepositOverstock = false end
	if db.prefs.skipVendorIfInBank == nil then db.prefs.skipVendorIfInBank = false end
	if db.prefs.minGoldReserve == nil then db.prefs.minGoldReserve = 0 end -- gold
	if db.prefs.announceSummary == nil then db.prefs.announceSummary = true end

	db.profiles = db.profiles or {}
	db.profileOrder = db.profileOrder or {}
	if not db.profiles["default"] then
		db.profiles["default"] = {
			id = "default",
			name = "Standard",
			items = {}, -- array of { itemID, name, amount, enabled, buyFromVendor, restockFromBank, depositOverstock }
		}
		table.insert(db.profileOrder, 1, "default")
	end
	-- Keep profileOrder clean
	local seen, clean = {}, {}
	for _, pid in ipairs(db.profileOrder) do
		if db.profiles[pid] and not seen[pid] then
			seen[pid] = true
			table.insert(clean, pid)
		end
	end
	for pid in pairs(db.profiles) do
		if not seen[pid] then
			seen[pid] = true
			table.insert(clean, pid)
		end
	end
	db.profileOrder = clean
	if not db.activeProfileId or not db.profiles[db.activeProfileId] then
		db.activeProfileId = db.profileOrder[1] or "default"
	end
	return db
end

function PluribusHiveRestocker:GetActiveProfile()
	local db = self:GetDB()
	return db.profiles[db.activeProfileId] or db.profiles["default"]
end

function PluribusHiveRestocker:CreateProfile(name)
	local clean = tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if clean == "" then return nil end
	local db = self:GetDB()
	local id = "rp_" .. tostring(time and time() or 1) .. "_" .. tostring(math.random(100, 999))
	db.profiles[id] = { id = id, name = clean:sub(1, 28), items = {} }
	table.insert(db.profileOrder, id)
	db.activeProfileId = id
	self:RefreshUI()
	return id
end

function PluribusHiveRestocker:DeleteProfile(pid)
	local db = self:GetDB()
	pid = pid or db.activeProfileId
	if pid == "default" or not db.profiles[pid] then return false end
	db.profiles[pid] = nil
	for i, id in ipairs(db.profileOrder) do
		if id == pid then table.remove(db.profileOrder, i); break end
	end
	if db.activeProfileId == pid then
		db.activeProfileId = db.profileOrder[1] or "default"
	end
	self:RefreshUI()
	return true
end

function PluribusHiveRestocker:AddOrUpdateItem(itemID, amount, opts)
	itemID = tonumber(itemID)
	amount = math.max(1, math.floor(tonumber(amount) or 20))
	if not itemID or itemID <= 0 then return false end
	local prof = self:GetActiveProfile()
	prof.items = prof.items or {}
	local name = (opts and opts.name) or select(1, GetItemNameAndIcon(itemID))

	for _, entry in ipairs(prof.items) do
		if entry.itemID == itemID then
			entry.amount = amount
			if opts then
				if opts.enabled ~= nil then entry.enabled = opts.enabled end
				if opts.buyFromVendor ~= nil then entry.buyFromVendor = opts.buyFromVendor end
				if opts.restockFromBank ~= nil then entry.restockFromBank = opts.restockFromBank end
				if opts.depositOverstock ~= nil then entry.depositOverstock = opts.depositOverstock end
			end
			if name and name ~= "" then entry.name = name end
			self:RefreshUI()
			return true
		end
	end

	table.insert(prof.items, {
		itemID = itemID,
		name = name,
		amount = amount,
		enabled = (opts and opts.enabled ~= nil) and opts.enabled or true,
		buyFromVendor = (opts and opts.buyFromVendor ~= nil) and opts.buyFromVendor or true,
		restockFromBank = (opts and opts.restockFromBank ~= nil) and opts.restockFromBank or true,
		depositOverstock = (opts and opts.depositOverstock ~= nil) and opts.depositOverstock or false,
	})
	self:RefreshUI()
	return true
end

function PluribusHiveRestocker:SetTarget(itemID, amount, opts)
	return self:AddOrUpdateItem(itemID, amount, opts)
end

function PluribusHiveRestocker:RemoveItem(itemID)
	itemID = tonumber(itemID)
	local prof = self:GetActiveProfile()
	if not prof or not prof.items then return end
	for i, entry in ipairs(prof.items) do
		if entry.itemID == itemID then
			table.remove(prof.items, i)
			break
		end
	end
	self:RefreshUI()
end

function PluribusHiveRestocker:ApplyClassPreset(classToken)
	local preset = CLASS_PRESETS[classToken]
	if not preset then return 0 end
	local added = 0
	for _, it in ipairs(preset.items) do
		local ok = self:AddOrUpdateItem(it.id, it.amount, {
			name = it.name,
			enabled = (it.enabled ~= false),
			buyFromVendor = (it.buy ~= false),
			restockFromBank = (it.bank ~= false),
			depositOverstock = false,
		})
		if ok then added = added + 1 end
	end
	if _G.PluribusUIFramework then
		_G.PluribusUIFramework:ShowNotification("|cff4ade80Vorlage geladen:|r " .. preset.label .. " (" .. added .. " Items)", 2.8)
	end
	self:RefreshUI()
	return added
end

function PluribusHiveRestocker:ExportProfile()
	local prof = self:GetActiveProfile()
	local parts = {}
	for _, e in ipairs((prof and prof.items) or {}) do
		table.insert(parts, string.format("%d=%d:%d%d%d",
			e.itemID, e.amount,
			e.buyFromVendor ~= false and 1 or 0,
			e.restockFromBank ~= false and 1 or 0,
			e.depositOverstock and 1 or 0))
	end
	return table.concat(parts, ",")
end

function PluribusHiveRestocker:ImportProfile(raw)
	if type(raw) ~= "string" or raw == "" then return 0 end
	local count = 0
	for token in raw:gmatch("[^,%s;]+") do
		local idStr, qtyStr, flags = token:match("^(%d+)=(%d+):?(%d*)$")
		if not idStr then
			idStr, qtyStr = token:match("^(%d+)[xX*](%d+)$")
		end
		if not idStr then
			idStr = token:match("item:(%d+)") or token:match("^(%d+)$")
			qtyStr = "20"
		end
		local id = tonumber(idStr)
		local qty = tonumber(qtyStr) or 20
		if id and id > 0 then
			local buyF, bankF, depF = true, true, false
			if flags and #flags >= 3 then
				buyF = (flags:sub(1, 1) == "1")
				bankF = (flags:sub(2, 2) == "1")
				depF = (flags:sub(3, 3) == "1")
			end
			self:AddOrUpdateItem(id, qty, { buyFromVendor = buyF, restockFromBank = bankF, depositOverstock = depF })
			count = count + 1
		end
	end
	self:RefreshUI()
	return count
end

-- ============================================================================
-- AUTOMATED STACK-AWARE VENDOR BUYING ENGINE
-- ============================================================================
function PluribusHiveRestocker:RestockFromMerchant(manual)
	if not self.merchantOpen then
		if manual and _G.PluribusUIFramework then
			_G.PluribusUIFramework:ShowNotification("|cfffbbf24Bitte zuerst einen Händler öffnen.|r", 2.2)
		end
		return 0, 0
	end
	if not GetMerchantNumItems or not BuyMerchantItem then return 0, 0 end

	local db = self:GetDB()
	local prof = self:GetActiveProfile()
	if not prof or not prof.items or #prof.items == 0 then return 0, 0 end

	-- Build lookup of everything this merchant sells
	local numMerch = GetMerchantNumItems() or 0
	local merchById = {}
	local merchByName = {}
	for i = 1, numMerch do
		local name, _, price, quantity, numAvailable, isUsable
		if _G.PluribusUtils and _G.PluribusUtils.GetMerchantItemInfo then
			name, _, price, quantity, numAvailable, isUsable = _G.PluribusUtils:GetMerchantItemInfo(i)
		elseif C_MerchantFrame and C_MerchantFrame.GetItemInfo then
			local info = C_MerchantFrame.GetItemInfo(i)
			if info then name, price, quantity, numAvailable, isUsable = info.name, info.price, info.stackCount, info.numAvailable, info.isUsable end
		elseif GetMerchantItemInfo then
			name, _, price, quantity, numAvailable, isUsable = GetMerchantItemInfo(i)
		end
		local link = GetMerchantItemLink and GetMerchantItemLink(i)
		local id = link and _G.PluribusUtils and _G.PluribusUtils:GetItemIDFromHyperlink(link)
		if (not id) and GetMerchantItemID then
			local ok, mid = pcall(GetMerchantItemID, i)
			if ok then id = tonumber(mid) end
		end
		local maxStack = (GetMerchantItemMaxStack and GetMerchantItemMaxStack(i)) or 20
		local rec = {
			index = i,
			itemID = id,
			name = name,
			price = tonumber(price) or 0,
			quantity = math.max(1, tonumber(quantity) or 1), -- items received per 1 purchase click
			numAvailable = tonumber(numAvailable) or -1,    -- -1 = unlimited
			isUsable = (isUsable ~= false),
			maxStack = math.max(1, tonumber(maxStack) or 20),
		}
		if id and id > 0 then merchById[id] = rec end
		if name and name ~= "" then merchByName[name:lower()] = rec end
	end

	local goldReserveCopper = math.max(0, (tonumber(db.prefs.minGoldReserve) or 0) * 10000)
	local moneyLeft = (GetMoney and GetMoney()) or 0
	local boughtItems = 0
	local totalSpent = 0
	local summaryParts = {}

	for _, rule in ipairs(prof.items) do
		if rule.enabled ~= false and rule.buyFromVendor ~= false then
			local m = merchById[rule.itemID] or (rule.name and merchByName[tostring(rule.name):lower()])
			if m and m.isUsable and (m.numAvailable == -1 or m.numAvailable > 0) then
				local inBags = CountItemInBags(rule.itemID)
				local needed = (tonumber(rule.amount) or 0) - inBags
				if needed > 0 and db.prefs.skipVendorIfInBank then
					local inBank = CountItemInBankLiveOrCached(rule.itemID)
					needed = needed - inBank
				end
				if needed > 0 then
					-- Number of purchase units needed (vendor may sell 5x water or 200x arrows per unit!)
					local purchasesNeeded = math.ceil(needed / m.quantity)
					if m.numAvailable > 0 then
						purchasesNeeded = math.min(purchasesNeeded, m.numAvailable)
					end
					-- Enforce minimum gold reserve
					if m.price > 0 then
						local spendable = math.max(0, moneyLeft - goldReserveCopper)
						local maxAfford = math.floor(spendable / m.price)
						purchasesNeeded = math.min(purchasesNeeded, maxAfford)
					end

					if purchasesNeeded > 0 then
						-- Split into safe BuyMerchantItem calls respecting maxStack
						local maxPurchasePerCall = math.max(1, math.floor(m.maxStack / m.quantity))
						local remaining = purchasesNeeded
						local actualPurchases = 0
						while remaining > 0 do
							local batch = math.min(remaining, maxPurchasePerCall)
							local ok = pcall(BuyMerchantItem, m.index, batch)
							if not ok then break end
							actualPurchases = actualPurchases + batch
							remaining = remaining - batch
						end
						if actualPurchases > 0 then
							local itemCount = actualPurchases * m.quantity
							local cost = actualPurchases * m.price
							moneyLeft = math.max(0, moneyLeft - cost)
							boughtItems = boughtItems + itemCount
							totalSpent = totalSpent + cost
							table.insert(summaryParts, string.format("%dx %s", itemCount, m.name or rule.name or ("#" .. rule.itemID)))
						end
					end
				end
			end
		end
	end

	if boughtItems > 0 and db.prefs.announceSummary ~= false then
		local goldTxt = (_G.PluribusUtils and _G.PluribusUtils:FormatGold(totalSpent)) or (tostring(totalSpent) .. "c")
		local msg = string.format("|cff4ade80Restocker gekauft (%s):|r %s", goldTxt, table.concat(summaryParts, ", "))
		if _G.PluribusUIFramework then
			_G.PluribusUIFramework:ShowNotification(msg, 3.8)
		end
		if _G.PluribusUtils and _G.PluribusUtils.Info then
			_G.PluribusUtils:Info(msg, "Restocker")
		end
	elseif manual and _G.PluribusUIFramework then
		_G.PluribusUIFramework:ShowNotification("|cff94a3b8Restocker: Alle Vorräte dieses Händlers sind bereits aufgefüllt.|r", 2.4)
	end

	self:RefreshUI()
	return boughtItems, totalSpent
end

-- ============================================================================
-- AUTOMATED BANK WITHDRAW & OVERSTOCK DEPOSIT ENGINE (Exact Stack Splitting!)
-- ============================================================================
local function ScheduleBankPumpStep(delay, fn)
	if _G.PluribusCore and _G.PluribusCore.After then
		_G.PluribusCore:After(delay, fn)
		return
	end
	if C_Timer and C_Timer.After then
		C_Timer.After(delay, fn)
		return
	end
	if CreateFrame then
		local tf = PluribusHiveRestocker._bankPumpTimerFrame
		if not tf then
			tf = CreateFrame("Frame")
			PluribusHiveRestocker._bankPumpTimerFrame = tf
		end
		local elapsedTotal = 0
		tf:SetScript("OnUpdate", function(selfF, elapsed)
			elapsedTotal = elapsedTotal + (elapsed or 0)
			if elapsedTotal >= delay then
				selfF:SetScript("OnUpdate", nil)
				fn()
			end
		end)
		return
	end
	-- Headless fallback with no timer API or frame engine: halt gracefully instead of unbounded recursion
	PluribusHiveRestocker._bankPumpActive = false
end

function PluribusHiveRestocker:PumpBankQueue()
	if self._bankPumpActive then return end
	if (InCombatLockdown and InCombatLockdown()) or not self.bankOpen or #self._bankMoveQueue == 0 then
		self._bankMoveQueue = {}
		return
	end
	self._bankPumpActive = true

	local function Step()
		if (InCombatLockdown and InCombatLockdown()) or not PluribusHiveRestocker.bankOpen or #PluribusHiveRestocker._bankMoveQueue == 0 then
			PluribusHiveRestocker._bankPumpActive = false
			PluribusHiveRestocker._bankMoveQueue = {}
			if PluribusHiveRestocker._bankPumpTimerFrame then
				PluribusHiveRestocker._bankPumpTimerFrame:SetScript("OnUpdate", nil)
			end
			PluribusHiveRestocker:RefreshUI()
			return
		end
		local job = table.remove(PluribusHiveRestocker._bankMoveQueue, 1)
		if job then
			local id, stack, locked = GetBagItemData(job.srcBag, job.srcSlot)
			if id == job.itemID and not locked then
				if job.qty >= stack then
					UseBagItemSafe(job.srcBag, job.srcSlot)
				else
					local destBag, destSlot = FindEmptySlot(job.destBags)
					if destBag and destSlot then
						if ClearCursor then ClearCursor() end
						SplitBagItemSafe(job.srcBag, job.srcSlot, job.qty)
						PickupBagItemSafe(destBag, destSlot)
						if ClearCursor then ClearCursor() end
					end
				end
			end
		end
		if (InCombatLockdown and InCombatLockdown()) or #PluribusHiveRestocker._bankMoveQueue == 0 or not PluribusHiveRestocker.bankOpen then
			PluribusHiveRestocker._bankPumpActive = false
			PluribusHiveRestocker._bankMoveQueue = {}
			PluribusHiveRestocker:RefreshUI()
			return
		end
		ScheduleBankPumpStep(0.18, Step)
	end
	Step()
end

function PluribusHiveRestocker:RestockFromBank(manual)
	if not self.bankOpen then
		if manual and _G.PluribusUIFramework then
			_G.PluribusUIFramework:ShowNotification("|cfffbbf24Bitte zuerst die Bank öffnen.|r", 2.2)
		end
		return 0, 0
	end
	local db = self:GetDB()
	local prof = self:GetActiveProfile()
	if not prof or not prof.items or #prof.items == 0 then return 0, 0 end

	local playerBags = { 0, 1, 2, 3, 4 }
	local bankBags = GetAllBankBagIDs()
	local withdrawn, deposited = 0, 0
	self._bankMoveQueue = {}

	for _, rule in ipairs(prof.items) do
		if rule.enabled ~= false then
			local inBags = CountItemInBags(rule.itemID)
			local target = tonumber(rule.amount) or 0
			local diff = target - inBags

			-- 1. Withdraw missing items from Bank -> Bags
			if diff > 0 and rule.restockFromBank ~= false then
				local need = diff
				for _, bBag in ipairs(bankBags) do
					if need <= 0 then break end
					local slots = GetBagNumSlots(bBag)
					for bSlot = 1, slots do
						if need <= 0 then break end
						local id, stack, locked = GetBagItemData(bBag, bSlot)
						if id == rule.itemID and not locked and stack > 0 then
							local take = math.min(need, stack)
							table.insert(self._bankMoveQueue, {
								srcBag = bBag,
								srcSlot = bSlot,
								itemID = rule.itemID,
								qty = take,
								destBags = playerBags,
							})
							need = need - take
							withdrawn = withdrawn + take
						end
					end
				end

			-- 2. Deposit excess overstock from Bags -> Bank
			elseif diff < 0 and (rule.depositOverstock or db.prefs.autoDepositOverstock) then
				local excess = -diff
				for _, pBag in ipairs(playerBags) do
					if excess <= 0 then break end
					local slots = GetBagNumSlots(pBag)
					for pSlot = 1, slots do
						if excess <= 0 then break end
						local id, stack, locked = GetBagItemData(pBag, pSlot)
						if id == rule.itemID and not locked and stack > 0 then
							local give = math.min(excess, stack)
							table.insert(self._bankMoveQueue, {
								srcBag = pBag,
								srcSlot = pSlot,
								itemID = rule.itemID,
								qty = give,
								destBags = bankBags,
							})
							excess = excess - give
							deposited = deposited + give
						end
					end
				end
			end
		end
	end

	if #self._bankMoveQueue > 0 then
		self:PumpBankQueue()
		if db.prefs.announceSummary ~= false and _G.PluribusUIFramework then
			_G.PluribusUIFramework:ShowNotification(string.format(
				"|cff38bdf8Bank Restocker:|r %d aus Bank geholt · %d Überbestand eingelagert.",
				withdrawn, deposited), 3.4)
		end
	elseif manual and _G.PluribusUIFramework then
		_G.PluribusUIFramework:ShowNotification("|cff94a3b8Bank Restocker: Taschen entsprechen bereits deinem Profil.|r", 2.4)
	end

	return withdrawn, deposited
end

-- Push all missing items to Pluribus To-Do / Pluribus Market Shopping List
function PluribusHiveRestocker:SendMissingToTodo()
	if not (_G.PluribusHiveProfessions and _G.PluribusHiveProfessions.AddNeededMaterial) then return 0 end
	local prof = self:GetActiveProfile()
	local sent = 0
	for _, rule in ipairs((prof and prof.items) or {}) do
		if rule.enabled ~= false then
			local have = CountItemInBags(rule.itemID)
			local missing = (tonumber(rule.amount) or 0) - have
			if missing > 0 then
				_G.PluribusHiveProfessions:AddNeededMaterial(rule.itemID, missing)
				sent = sent + 1
			end
		end
	end
	if _G.PluribusUIFramework then
		if sent > 0 then
			_G.PluribusUIFramework:ShowNotification("|cff4ade80" .. sent .. " fehlende Restock-Item(s) zur To-Do & AH-Einkaufsliste hinzugefügt!|r", 3.0)
		else
			_G.PluribusUIFramework:ShowNotification("|cff94a3b8Keine fehlenden Restock-Items vorhanden.|r", 2.2)
		end
	end
	return sent
end

-- Attach compact Obsidian quick-buttons directly to MerchantFrame & BankFrame
function PluribusHiveRestocker:AttachMerchantButton()
	if self.merchantBtn or not _G.MerchantFrame or not _G.PluribusUIFramework then return end
	local btn = _G.PluribusUIFramework:CreateButton(_G.MerchantFrame, "Restock", 72, 22, function()
		if IsShiftKeyDown and IsShiftKeyDown() then
			PluribusHiveRestocker:Open("restocker")
		else
			PluribusHiveRestocker:RestockFromMerchant(true)
		end
	end, true)
	btn:SetPoint("TOPRIGHT", _G.MerchantFrame, "TOPRIGHT", -34, -26)
	btn:SetFrameLevel((_G.MerchantFrame:GetFrameLevel() or 5) + 12)
	btn:SetScript("OnEnter", function(selfB)
		if GameTooltip then
			GameTooltip:SetOwner(selfB, "ANCHOR_TOP")
			GameTooltip:SetText("Pluribus Restocker", 0.22, 0.74, 0.97)
			GameTooltip:AddLine("Linksklick: Fehlende Items bei diesem Händler kaufen", 0.85, 0.90, 0.96)
			GameTooltip:AddLine("Shift+Klick: Restocker-Konfiguration öffnen (/restocker)", 0.72, 0.80, 0.90)
			GameTooltip:Show()
		end
	end)
	btn:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	self.merchantBtn = btn
end

function PluribusHiveRestocker:AttachBankButton()
	if self.bankBtn or not _G.BankFrame or not _G.PluribusUIFramework then return end
	local btn = _G.PluribusUIFramework:CreateButton(_G.BankFrame, "Bank Restock", 96, 22, function()
		if IsShiftKeyDown and IsShiftKeyDown() then
			PluribusHiveRestocker:Open("restocker")
		else
			PluribusHiveRestocker:RestockFromBank(true)
		end
	end, true)
	btn:SetPoint("TOPRIGHT", _G.BankFrame, "TOPRIGHT", -34, -26)
	btn:SetFrameLevel((_G.BankFrame:GetFrameLevel() or 5) + 12)
	self.bankBtn = btn
end

-- ============================================================================
-- UNIFIED OBSIDIAN UI (Restocker + Connoisseur + Presets + Import/Export)
-- ============================================================================
function PluribusHiveRestocker:CreateFrame()
	if self.frame then return self.frame end
	local UI = _G.PluribusUIFramework
	if not UI then return nil end

	local f = UI:CreateFrame("PluribusConnoisseurRestockerFrame", UIParent, 790, 530, "Pluribus Connoisseur & Restocker", "Smart Essen/Trinken/Makros · Händler- & Bank-Nachschub")
	f:SetPoint("CENTER")
	f:Hide()

	if f.header and f.closeBtn then
		local setBtn = UI:CreateButton(f.header, "Optionen", 72, 22, function()
			if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then
				_G.PluribusSettingsPanel:Open("Connoisseur & Restocker")
			end
		end)
		setBtn:SetPoint("RIGHT", f.headerRightAnchor or f.closeBtn, "LEFT", -6, 0)
	end

	-- 3 Main Tabs (Import/Export via /restock export | /restock import <Code>)
	local tabBar = CreateFrame("Frame", nil, f)
	tabBar:SetSize(766, 26)
	tabBar:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -46)
	f.tabs = {}
	local tabDefs = {
		{ key = "restocker",   label = "Restocker (Händler & Bank)", w = 220 },
		{ key = "connoisseur", label = "Connoisseur (Essen & Makros)", w = 230 },
		{ key = "presets",     label = "Klassen-Vorlagen & Händler", w = 216 },
	}
	local tx = 0
	for _, td in ipairs(tabDefs) do
		local b = UI:CreateButton(tabBar, td.label, td.w, 24, function()
			PluribusHiveRestocker.activeTab = td.key
			PluribusHiveRestocker:RefreshUI()
		end)
		b:SetPoint("TOPLEFT", tabBar, "TOPLEFT", tx, 0)
		f.tabs[td.key] = b
		tx = tx + td.w + 5
	end

	local bodyCard = UI:CreateCard(f, 766, 442)
	bodyCard:SetPoint("TOPLEFT", tabBar, "BOTTOMLEFT", 0, -6)
	bodyCard:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 12)
	local scroll = UI:CreateScrollFrame(bodyCard, "PluribusRestockerScroll", 752, 428)
	scroll:SetPoint("TOPLEFT", bodyCard, "TOPLEFT", 7, -7)
	scroll:SetPoint("BOTTOMRIGHT", bodyCard, "BOTTOMRIGHT", -24, 7)
	f.scroll = scroll
	f.bodyContent = scroll.content

	if UI.MakeResizable then
		UI:MakeResizable(f, {
			storageKey = "PluribusConnoisseurRestockerFrame",
			minWidth = 680,
			minHeight = 380,
			maxWidth = 1380,
			maxHeight = 900,
			defaultWidth = 790,
			defaultHeight = 530,
			onResize = function(nw, nh, isFinal)
				if f.scroll and f.scroll.content then
					f.scroll.content:SetWidth(math.max(620, nw - 54))
				end
				if isFinal and f:IsVisible() then
					PluribusHiveRestocker:RefreshUI()
				end
			end,
		})
	end

	self.frame = f
	return f
end

local function RenderRestockerTab(c, w)
	local UI = _G.PluribusUIFramework
	local rs = PluribusHiveRestocker
	local db = rs:GetDB()
	local prof = rs:GetActiveProfile()
	local y = -2

	-- Profile & Action Bar
	local profBar = UI:CreateCard(c, w, 36)
	profBar:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)

	local pLbl = UI:CreateLabel(profBar, "|cff38bdf8Profil:|r", 1, 1, 1, "GameFontHighlightSmall")
	pLbl:SetPoint("LEFT", profBar, "LEFT", 8, 0)

	local pSwitch = UI:CreateButton(profBar, tostring(prof.name) .. " v", 128, 22, function()
		local curIdx = 1
		for i, pid in ipairs(db.profileOrder) do
			if pid == db.activeProfileId then curIdx = i; break end
		end
		local nextIdx = (curIdx % #db.profileOrder) + 1
		db.activeProfileId = db.profileOrder[nextIdx]
		rs:RefreshUI()
	end)
	pSwitch:SetPoint("LEFT", pLbl, "RIGHT", 6, 0)

	local newProfBox = UI:CreateInputBox(profBar, 108, 22)
	newProfBox:SetPoint("LEFT", pSwitch, "RIGHT", 6, 0)
	newProfBox:SetText("Raid")

	local newProfBtn = UI:CreateButton(profBar, "+ Profil", 64, 22, function()
		local nm = newProfBox:GetText()
		if nm and nm ~= "" then
			rs:CreateProfile(nm)
			UI:ShowNotification("|cff4ade80Restocker-Profil '" .. nm .. "' erstellt.|r", 2.2)
		end
	end)
	newProfBtn:SetPoint("LEFT", newProfBox, "RIGHT", 4, 0)

	if db.activeProfileId ~= "default" then
		local delProfBtn = UI:CreateButton(profBar, "Löschen", 62, 22, function()
			rs:DeleteProfile(db.activeProfileId)
		end)
		delProfBtn:SetPoint("LEFT", newProfBtn, "RIGHT", 4, 0)
	end

	local todoBtn = UI:CreateButton(profBar, "Fehlende -> To-Do", 126, 22, function()
		rs:SendMissingToTodo()
	end)
	todoBtn:SetPoint("RIGHT", profBar, "RIGHT", -8, 0)

	local bankBtn = UI:CreateButton(profBar, "Bank abgl.", 78, 22, function()
		rs:RestockFromBank(true)
	end)
	bankBtn:SetPoint("RIGHT", todoBtn, "LEFT", -4, 0)

	local buyBtn = UI:CreateButton(profBar, "Kaufen", 62, 22, function()
		rs:RestockFromMerchant(true)
	end, true)
	buyBtn:SetPoint("RIGHT", bankBtn, "LEFT", -4, 0)
	y = y - 42

	-- Quick-Add Bar (supports ItemID, Name, Shift+Click Link, or Drag-Drop onto button!)
	local addBar = UI:CreateCard(c, w, 38)
	addBar:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)

	local aLbl = UI:CreateLabel(addBar, "|cff4ade80+ Item hinzufügen:|r", 1, 1, 1, "GameFontHighlightSmall")
	aLbl:SetPoint("LEFT", addBar, "LEFT", 8, 0)

	local itemBox = UI:CreateInputBox(addBar, 250, 22, nil, "item")
	itemBox:SetPoint("LEFT", aLbl, "RIGHT", 6, 0)
	itemBox:SetText("")

	local qtyLbl = UI:CreateLabel(addBar, "Menge:", 0.78, 0.86, 0.94, "GameFontHighlightSmall")
	qtyLbl:SetPoint("LEFT", itemBox, "RIGHT", 8, 0)

	local qtyBox = UI:CreateInputBox(addBar, 52, 22)
	qtyBox:SetPoint("LEFT", qtyLbl, "RIGHT", 4, 0)
	qtyBox:SetText("20")

	local addBtn = UI:CreateButton(addBar, "Hinzufügen", 88, 22, function()
		local raw = tostring(itemBox:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
		local qty = tonumber(qtyBox:GetText()) or 20
		local id = tonumber(raw)
		if not id then
			local linkId = raw:match("Hitem:(%d+):") or raw:match("item:(%d+)")
			id = tonumber(linkId)
		end
		if not id and raw ~= "" and GetItemInfo then
			local _, link = GetItemInfo(raw)
			if link and _G.PluribusUtils then
				id = _G.PluribusUtils:GetItemIDFromHyperlink(link)
			end
		end
		if id and id > 0 then
			rs:AddOrUpdateItem(id, qty)
			itemBox:SetText("")
		else
			UI:ShowNotification("|cfff87171Bitte ItemID, Item-Link (Shift+Klick) oder Item aus Tasche auf 'Ablegen' ziehen.|r", 3.0)
		end
	end, true)
	addBtn:SetPoint("LEFT", qtyBox, "RIGHT", 6, 0)

	local dropBtn = UI:CreateButton(addBar, "Item ablegen", 96, 22, function()
		if GetCursorInfo then
			local infoType, itemID = GetCursorInfo()
			if infoType == "item" and tonumber(itemID) then
				local qty = tonumber(qtyBox:GetText()) or 20
				rs:AddOrUpdateItem(tonumber(itemID), qty)
				if ClearCursor then ClearCursor() end
				return
			end
		end
		UI:ShowNotification("|cff38bdf8Ziehe ein Item aus deinen Taschen hierher und klicke zum Hinzufügen!|r", 2.5)
	end)
	dropBtn:SetPoint("LEFT", addBtn, "RIGHT", 6, 0)
	dropBtn:SetScript("OnReceiveDrag", function()
		if GetCursorInfo then
			local infoType, itemID = GetCursorInfo()
			if infoType == "item" and tonumber(itemID) then
				local qty = tonumber(qtyBox:GetText()) or 20
				rs:AddOrUpdateItem(tonumber(itemID), qty)
				if ClearCursor then ClearCursor() end
			end
		end
	end)
	y = y - 44

	-- Active Profile Items List
	local items = prof.items or {}
	if #items == 0 then
		local emptyCard = UI:CreateCard(c, w, 78)
		emptyCard:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
		local eLbl = UI:CreateLabel(emptyCard,
			"Dein Restocker-Profil '" .. tostring(prof.name) .. "' ist noch leer.\nNutze oben 'Item ablegen' / ItemID ODER lade mit 1 Klick eine fertige Vorlage für deine Klasse:",
			0.78, 0.86, 0.94, "GameFontHighlightSmall")
		eLbl:SetPoint("TOPLEFT", emptyCard, "TOPLEFT", 12, -10)
		eLbl:SetWidth(w - 24)

		local _, myClass = UnitClass and UnitClass("player") or nil, "WARRIOR"
		local quickPresetBtn = UI:CreateButton(emptyCard, "Klassen-Vorlage für meinen Charakter laden", 280, 24, function()
			rs:ApplyClassPreset(myClass or "WARRIOR")
		end, true)
		quickPresetBtn:SetPoint("BOTTOMLEFT", emptyCard, "BOTTOMLEFT", 12, 10)
		return y - 84
	end

	local bagCounts = ScanAllBagCounts()
	local bankCounts = ScanAllBankCountsLiveOrCached(items)

	for idx, rule in ipairs(items) do
		local row = UI:CreateListRow(c, w, 38, idx, nil)
		row:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)

		local enBtn = UI:CreateButton(row, rule.enabled ~= false and "|cff4ade80[OK]|r" or " ", 22, 22, function()
			rule.enabled = (rule.enabled == false)
			rs:RefreshUI()
		end)
		enBtn:SetPoint("LEFT", row, "LEFT", 6, 0)

		local name, icon = GetItemNameAndIcon(rule.itemID, rule.name)
		local tex = row:CreateTexture(nil, "ARTWORK")
		tex:SetSize(28, 28)
		tex:SetPoint("LEFT", enBtn, "RIGHT", 6, 0)
		tex:SetTexture(icon)
		tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)

		local inBags = bagCounts[rule.itemID] or 0
		local inBank = bankCounts[rule.itemID] or 0
		local okCol = (inBags >= (rule.amount or 1)) and "|cff4ade80" or "|cfffbbf24"

		local nLbl = UI:CreateLabel(row, tostring(name):sub(1, 30), 0.95, 0.97, 1, "GameFontNormal")
		nLbl:SetPoint("TOPLEFT", tex, "TOPRIGHT", 8, -1)

		local sLbl = UI:CreateLabel(row, string.format("Taschen: %s%d / %d|r  ·  Bank: |cff93c5fd%d|r  ·  ID: %d",
			okCol, inBags, rule.amount or 0, inBank, rule.itemID), 0.72, 0.80, 0.90, "GameFontHighlightSmall")
		sLbl:SetPoint("BOTTOMLEFT", tex, "BOTTOMRIGHT", 8, 1)

		-- Right controls: Delete | +10 | -10 | Overstock | Bank | Buy
		local delBtn = UI:CreateButton(row, "X", 24, 22, function()
			rs:RemoveItem(rule.itemID)
		end)
		delBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)

		local plusBtn = UI:CreateButton(row, "+10", 34, 22, function()
			rule.amount = (rule.amount or 0) + (IsShiftKeyDown and IsShiftKeyDown() and 100 or 10)
			rs:RefreshUI()
		end)
		plusBtn:SetPoint("RIGHT", delBtn, "LEFT", -4, 0)

		local minusBtn = UI:CreateButton(row, "-10", 34, 22, function()
			rule.amount = math.max(1, (rule.amount or 10) - (IsShiftKeyDown and IsShiftKeyDown() and 100 or 10))
			rs:RefreshUI()
		end)
		minusBtn:SetPoint("RIGHT", plusBtn, "LEFT", -4, 0)

		local ovBtn = UI:CreateButton(row, rule.depositOverstock and "|cffc084fcEinlag.|r" or "|cff64748bEinlag.|r", 54, 22, function()
			rule.depositOverstock = not rule.depositOverstock
			rs:RefreshUI()
		end)
		ovBtn:SetPoint("RIGHT", minusBtn, "LEFT", -6, 0)

		local bnkBtn = UI:CreateButton(row, rule.restockFromBank ~= false and "|cff38bdf8Bank|r" or "|cff64748bBank|r", 46, 22, function()
			rule.restockFromBank = (rule.restockFromBank == false)
			rs:RefreshUI()
		end)
		bnkBtn:SetPoint("RIGHT", ovBtn, "LEFT", -4, 0)

		local buyTgl = UI:CreateButton(row, rule.buyFromVendor ~= false and "|cff4ade80Kauf|r" or "|cff64748bKauf|r", 46, 22, function()
			rule.buyFromVendor = (rule.buyFromVendor == false)
			rs:RefreshUI()
		end)
		buyTgl:SetPoint("RIGHT", bnkBtn, "LEFT", -4, 0)

		row:SetScript("OnEnter", function(selfR)
			if GameTooltip and _G.PluribusUtils then
				GameTooltip:SetOwner(selfR, "ANCHOR_RIGHT")
				_G.PluribusUtils:SetTooltipItem(GameTooltip, rule.itemID)
				GameTooltip:Show()
			end
		end)
		row:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)

		y = y - 40
	end
	return y
end

local function RenderConnoisseurTab(c, w)
	local UI = _G.PluribusUIFramework
	local con = _G.PluribusHiveConnoisseur
	if not con then return -40 end
	local db = con:GetDB()
	con:ScanAndSelectBest()
	local y = -2

	-- Top Action Bar: Create/Update All Macros + Toggle Quick-Bar
	local topCard = UI:CreateCard(c, w, 46)
	topCard:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)

	local macBtn = UI:CreateButton(topCard, "Alle 7 Connoisseur-Makros erstellen / aktualisieren", 310, 26, function()
		local n = con:UpdateMacros(true)
		UI:ShowNotification("|cff4ade80" .. tostring(n) .. " Makro(s) erstellt/aktualisiert (PlbFood, PlbWater, PlbEatDrink, PlbBuffFood, PlbHealth, PlbMana, PlbBandage)!|r", 3.5)
	end, true)
	macBtn:SetPoint("LEFT", topCard, "LEFT", 10, 0)

	local barBtn = UI:CreateButton(topCard, db.showQuickBar and "Quick-Leiste: AN" or "Quick-Leiste: AUS", 140, 26, function()
		db.showQuickBar = not db.showQuickBar
		con:RefreshQuickBar()
		PluribusHiveRestocker:RefreshUI()
	end, db.showQuickBar)
	barBtn:SetPoint("LEFT", macBtn, "RIGHT", 8, 0)

	local orientBtn = UI:CreateButton(topCard, db.quickBarVertical and "Vertikal" or "Horizontal", 86, 26, function()
		db.quickBarVertical = not db.quickBarVertical
		con:LayoutQuickBar()
		PluribusHiveRestocker:RefreshUI()
	end)
	orientBtn:SetPoint("LEFT", barBtn, "RIGHT", 6, 0)

	local lockBtn = UI:CreateButton(topCard, db.quickBarLocked and "Gesperrt" or "Bewegbar", 84, 26, function()
		db.quickBarLocked = not db.quickBarLocked
		PluribusHiveRestocker:RefreshUI()
	end)
	lockBtn:SetPoint("LEFT", orientBtn, "RIGHT", 6, 0)
	y = y - 52

	-- Live Detected Best Items Grid (7 categories)
	local hdr = UI:CreateLabel(c, "|cff38bdf8Aktuell gewählte Best-Items (automatisch in deinen Makros & Quick-Leiste):|r", 1, 1, 1, "GameFontNormal")
	hdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
	y = y - 20

	local rows = {
		{ key = "food",     macro = "PlbFood",     label = "Essen (Food)" },
		{ key = "water",    macro = "PlbWater",    label = "Trinken (Water)" },
		{ key = "combo",    macro = "PlbEatDrink", label = "Kombi (Essen+Trinken)" },
		{ key = "bufffood", macro = "PlbBuffFood", label = "Buff-Food (Satt)" },
		{ key = "health",   macro = "PlbHealth",   label = "Heiltrank / Gesundheitsstein" },
		{ key = "mana",     macro = "PlbMana",     label = "Manatrank / Mana-Edelstein" },
		{ key = "bandage",  macro = "PlbBandage",  label = "Verband (Erste Hilfe)" },
	}
	for idx, r in ipairs(rows) do
		local info = con.best and con.best[r.key]
		local row = UI:CreateListRow(c, w, 34, idx, nil)
		row:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)

		local tex = row:CreateTexture(nil, "ARTWORK")
		tex:SetSize(26, 26)
		tex:SetPoint("LEFT", row, "LEFT", 6, 0)
		tex:SetTexture(info and info.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
		tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)

		local lbl = UI:CreateLabel(row, string.format("|cff38bdf8%s|r  |cff64748b(%s)|r", r.label, r.macro), 1, 1, 1, "GameFontHighlightSmall")
		lbl:SetPoint("LEFT", tex, "RIGHT", 8, 0)
		lbl:SetWidth(240)

		local valTxt = info
			and string.format("|cff4ade80%s|r  |cfffbbf24(x%d)|r%s", info.name, info.count or 0, (info.meta and info.meta.conjured) and " |cff38bdf8[Herbeigezaubert]|r" or "")
			or "|cff64748bKein passendes Item in den Taschen|r"
		local valLbl = UI:CreateLabel(row, valTxt, 1, 1, 1, "GameFontHighlightSmall")
		valLbl:SetPoint("LEFT", lbl, "RIGHT", 8, 0)

		if info and info.itemID then
			local ignBtn = UI:CreateButton(row, "Ignorieren", 78, 22, function()
				con:ToggleBlacklist(info.itemID)
				UI:ShowNotification("|cfffbbf24" .. info.name .. " auf die Connoisseur-Blacklist gesetzt.|r", 2.4)
			end)
			ignBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)

			row:SetScript("OnEnter", function(selfR)
				if GameTooltip and _G.PluribusUtils then
					GameTooltip:SetOwner(selfR, "ANCHOR_RIGHT")
					_G.PluribusUtils:SetTooltipItem(GameTooltip, info.itemID)
					GameTooltip:Show()
				end
			end)
			row:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		end
		y = y - 36
	end

	-- Priority Rule Toggles
	y = y - 8
	local rules = {
		{ key = "preferConjured",      label = "Herbeigezaubertes (Magier-Wasser/Essen & Gesundheitssteine) zuerst verbrauchen" },
		{ key = "preferBGItems",       label = "Schlachtfeld-Items (AV/AB/WSG) in Schlachtfeldern bevorzugen" },
		{ key = "avoidBuffFood",       label = "Teures Buff-Food beim normalen Essen (PlbFood) schützen" },
		{ key = "preferSmallestStack", label = "Kleinste Stapel zuerst aufbrauchen (spart Taschenplätze)" },
		{ key = "mageAutoConjure",     label = "Magier: Automatisch Essen/Wasser herbeizaubern wenn Taschen leer sind" },
		{ key = "bandageSelf",         label = "Verbände automatisch auf dich selbst ([@player]) anwenden" },
		{ key = "autoUpdateMacros",    label = "Makros außerhalb des Kampfes automatisch aktuell halten" },
	}
	for _, rl in ipairs(rules) do
		local cb = UI:CreateCheckbox(c, rl.label, db[rl.key] ~= false, function(v)
			db[rl.key] = v
			con:RefreshAll()
		end)
		cb:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
		y = y - 24
	end

	-- Blacklist clear button if any items blacklisted
	local blCount = 0
	for _ in pairs(db.blacklist or {}) do blCount = blCount + 1 end
	if blCount > 0 then
		local clrBL = UI:CreateButton(c, "Connoisseur-Blacklist leeren (" .. blCount .. " ignorierte Items)", 300, 24, function()
			db.blacklist = {}
			con:RefreshAll()
		end)
		clrBL:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y - 4)
		y = y - 34
	end

	return y
end

local function RenderPresetsTab(c, w)
	local UI = _G.PluribusUIFramework
	local rs = PluribusHiveRestocker
	local y = -2

	local hdr = UI:CreateLabel(c, "|cff38bdf8Klassen-Starter-Vorlagen (1-Klick in dein aktives Restocker-Profil):|r", 1, 1, 1, "GameFontNormal")
	hdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
	y = y - 22

	for idx, cls in ipairs(CLASS_ORDER) do
		local p = CLASS_PRESETS[cls]
		if p then
			local row = UI:CreateListRow(c, w, 32, idx, nil)
			row:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
			local _, _, _, hex = UI:GetClassColor(cls)
			local lbl = UI:CreateLabel(row, hex .. p.label .. "|r |cff94a3b8(" .. #p.items .. " Items)|r", 1, 1, 1, "GameFontHighlightSmall")
			lbl:SetPoint("LEFT", row, "LEFT", 10, 0)
			local btn = UI:CreateButton(row, "+ Vorlage laden", 118, 22, function()
				rs:ApplyClassPreset(cls)
			end, true)
			btn:SetPoint("RIGHT", row, "RIGHT", -6, 0)
			y = y - 34
		end
	end

	-- Live Open Vendor Picker
	y = y - 10
	local vHdr = UI:CreateLabel(c, "|cfffbbf24Aktuell geöffneter Händler — 1-Klick zum Restocker hinzufügen:|r", 1, 1, 1, "GameFontNormal")
	vHdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
	y = y - 22

	if rs.merchantOpen and GetMerchantNumItems then
		local n = GetMerchantNumItems() or 0
		for i = 1, math.min(n, 40) do
			local name, tex, price, qty
			if _G.PluribusUtils and _G.PluribusUtils.GetMerchantItemInfo then
				name, tex, price, qty = _G.PluribusUtils:GetMerchantItemInfo(i)
			elseif C_MerchantFrame and C_MerchantFrame.GetItemInfo then
				local info = C_MerchantFrame.GetItemInfo(i)
				if info then name, tex, price, qty = info.name, info.texture, info.price, info.stackCount end
			elseif GetMerchantItemInfo then
				name, tex, price, qty = GetMerchantItemInfo(i)
			end
			local link = GetMerchantItemLink and GetMerchantItemLink(i)
			local id = link and _G.PluribusUtils and _G.PluribusUtils:GetItemIDFromHyperlink(link)
			if name and id then
				local row = UI:CreateListRow(c, w, 30, i, nil)
				row:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
				local ic = row:CreateTexture(nil, "ARTWORK")
				ic:SetSize(22, 22)
				ic:SetPoint("LEFT", row, "LEFT", 6, 0)
				ic:SetTexture(tex or "Interface\\Icons\\INV_Misc_QuestionMark")
				local pStr = (_G.PluribusUtils and _G.PluribusUtils:FormatGold(price or 0)) or ""
				local l = UI:CreateLabel(row, string.format("%s |cff94a3b8(x%d · %s)|r", name, qty or 1, pStr), 1, 1, 1, "GameFontHighlightSmall")
				l:SetPoint("LEFT", ic, "RIGHT", 8, 0)
				local addB = UI:CreateButton(row, "+ Restock (20)", 106, 20, function()
					rs:AddOrUpdateItem(id, math.max(20, qty or 1), { name = name })
					UI:ShowNotification("|cff4ade80" .. name .. " zum Restocker hinzugefügt.|r", 2.0)
				end)
				addB:SetPoint("RIGHT", row, "RIGHT", -6, 0)
				y = y - 32
			end
		end
	else
		local info = UI:CreateLabel(c, "Sprich einen Händler an, um hier direkt alle seine Waren per 1-Klick hinzuzufügen.", 0.68, 0.76, 0.86, "GameFontHighlightSmall")
		info:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
		y = y - 24
	end
	return y
end

-- Command-only Import/Export modal (/restock export | /restock io)
function PluribusHiveRestocker:OpenIOModal(importMode)
	local UI = _G.PluribusUIFramework
	if not UI then return end
	local f = _G.PluribusRestockerIOModal
	if not f then
		f = UI:CreateFrame("PluribusRestockerIOModal", UIParent, 560, 290, "Restocker Profil Import / Export", "Profil-String kopieren oder einfügen (itemID=Menge,...)")
		f:SetPoint("CENTER")
		f:SetFrameStrata("DIALOG")
		f:Hide()

		local card = UI:CreateCard(f, 536, 175)
		card:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -46)

		local editBox = CreateFrame("EditBox", "PluribusRestockerIOEditBox", card)
		editBox:SetMultiLine(true)
		editBox:SetAutoFocus(false)
		editBox:SetFontObject(ChatFontNormal)
		editBox:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -10)
		editBox:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -10, 10)
		editBox:SetScript("OnEscapePressed", function(selfB) selfB:ClearFocus(); f:Hide() end)
		f.editBox = editBox

		local impBtn = UI:CreateButton(f, "In aktives Profil importieren", 200, 26, function()
			local cnt = PluribusHiveRestocker:ImportProfile(editBox:GetText())
			UI:ShowNotification("|cff4ade80" .. tostring(cnt) .. " Restock-Regel(n) importiert!|r", 2.6)
			f:Hide()
			PluribusHiveRestocker:RefreshUI()
		end, true)
		impBtn:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 14)

		local expBtn = UI:CreateButton(f, "Export laden & markieren", 190, 26, function()
			editBox:SetText(PluribusHiveRestocker:ExportProfile())
			editBox:SetFocus()
			editBox:HighlightText()
		end)
		expBtn:SetPoint("LEFT", impBtn, "RIGHT", 8, 0)
	end

	if importMode then
		f.editBox:SetText("")
		f.editBox:SetFocus()
	else
		f.editBox:SetText(self:ExportProfile())
		f.editBox:SetFocus()
		f.editBox:HighlightText()
	end
	f:Show()
end

function PluribusHiveRestocker:RefreshUI()
	local f = self.frame
	local UI = _G.PluribusUIFramework
	if not f or not f:IsVisible() or not UI then return end

	if self.activeTab == "io" then
		self.activeTab = "restocker"
	end

	for key, btn in pairs(f.tabs or {}) do
		if key == self.activeTab then
			UI:ApplyBackdrop(btn, 0.14, 0.42, 0.66, 1, 0.30, 0.78, 0.98, 1)
		else
			UI:ApplyBackdrop(btn, 0.12, 0.15, 0.22, 0.95, 0.25, 0.30, 0.40, 0.8)
		end
	end

	local c = f.bodyContent
	UI:ClearContainer(c)
	local w = 724
	local endY = -100
	if self.activeTab == "restocker" then
		endY = RenderRestockerTab(c, w)
	elseif self.activeTab == "connoisseur" then
		endY = RenderConnoisseurTab(c, w)
	elseif self.activeTab == "presets" then
		endY = RenderPresetsTab(c, w)
	end
	c:SetHeight(math.max(410, math.abs(endY) + 20))
end

function PluribusHiveRestocker:Open(tabKey)
	if tabKey then self.activeTab = tabKey end
	local f = self:CreateFrame()
	if not f then return end
	f:Show()
	self:RefreshUI()
end

function PluribusHiveRestocker:Toggle(tabKey)
	local f = self:CreateFrame()
	if not f then return end
	if f:IsVisible() and (not tabKey or self.activeTab == tabKey) then
		f:Hide()
	else
		self:Open(tabKey)
	end
end

function PluribusHiveRestocker:Initialize()
	if self.initialized then return end
	self.initialized = true

	local f = CreateFrame("Frame")
	for _, ev in ipairs({
		"MERCHANT_SHOW",
		"MERCHANT_CLOSED",
		"BANKFRAME_OPENED",
		"BANKFRAME_CLOSED",
		"BAG_UPDATE_DELAYED",
	}) do
		pcall(f.RegisterEvent, f, ev)
	end

	f:SetScript("OnEvent", function(_, event)
		local db = PluribusHiveRestocker:GetDB()
		local shiftHeld = IsShiftKeyDown and IsShiftKeyDown()
		if event == "MERCHANT_SHOW" then
			PluribusHiveRestocker.merchantOpen = true
			PluribusHiveRestocker:AttachMerchantButton()
			if db.prefs.autoBuyVendor ~= false and not shiftHeld then
				-- Delay slightly so HiveInventory Auto-Repair & Auto-Sell Junk finish first
				if C_Timer and C_Timer.After then
					C_Timer.After(0.45, function()
						if PluribusHiveRestocker.merchantOpen then
							PluribusHiveRestocker:RestockFromMerchant(false)
						end
					end)
				else
					PluribusHiveRestocker:RestockFromMerchant(false)
				end
			end
			PluribusHiveRestocker:RefreshUI()
		elseif event == "MERCHANT_CLOSED" then
			PluribusHiveRestocker.merchantOpen = false
			PluribusHiveRestocker:RefreshUI()
		elseif event == "BANKFRAME_OPENED" then
			PluribusHiveRestocker.bankOpen = true
			PluribusHiveRestocker:AttachBankButton()
			if db.prefs.autoRestockBank ~= false and not shiftHeld then
				if C_Timer and C_Timer.After then
					C_Timer.After(0.35, function()
						if PluribusHiveRestocker.bankOpen then
							PluribusHiveRestocker:RestockFromBank(false)
						end
					end)
				else
					PluribusHiveRestocker:RestockFromBank(false)
				end
			end
			PluribusHiveRestocker:RefreshUI()
		elseif event == "BANKFRAME_CLOSED" then
			PluribusHiveRestocker.bankOpen = false
			PluribusHiveRestocker._bankMoveQueue = {}
			PluribusHiveRestocker._bankPumpActive = false
			PluribusHiveRestocker:RefreshUI()
		elseif event == "BAG_UPDATE_DELAYED" then
			if PluribusHiveRestocker.frame and PluribusHiveRestocker.frame:IsVisible() then
				PluribusHiveRestocker:RefreshUI()
			end
		end
	end)
	self.eventFrame = f
end

return PluribusHiveRestocker
