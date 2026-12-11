-- PluribusHive Inventory & Bank Sharing Module
-- Tracks all Alts & Guildmates' bags + bank (if allowed, default ON)
-- Embeds a Bagnon-style character switcher button directly into WoW's Bag frame

PluribusHiveInventory = {
	initialized = false,
	scanPending = false,
	bankOpen = false,
	bagButtonAttached = false,
	pendingUnifiedRefresh = false,
}
_G.PluribusHiveInventory = PluribusHiveInventory

-- Module-local registries so we NEVER write custom fields onto Blizzard's secure ContainerFrames/ItemButtons
local attachedHosts = {}
local unifiedBagContainers = {}
local unifiedSlotButtons = {}
local unifiedUpgDots = {}
local unifiedTrashBadges = {}

local function GetContainerSlots(bag)
	if C_Container and C_Container.GetContainerNumSlots then
		return C_Container.GetContainerNumSlots(bag) or 0
	elseif GetContainerNumSlots then
		return GetContainerNumSlots(bag) or 0
	end
	return 0
end

local function GetContainerSlotItem(bag, slot)
	if C_Container and C_Container.GetContainerItemInfo then
		local info = C_Container.GetContainerItemInfo(bag, slot)
		if info and info.itemID then
			return info.itemID, info.stackCount or 1, info.hyperlink, info.quality, info.isLocked, info.iconFileID
		end
		return nil
	elseif GetContainerItemInfo then
		local tex, count, locked, quality, _, _, link = GetContainerItemInfo(bag, slot)
		if link then
			local itemID = PluribusUtils and PluribusUtils:GetItemIDFromHyperlink(link)
			if quality == nil and itemID and PluribusUtils then
				quality = select(3, PluribusUtils:GetItemInfo(itemID))
			end
			return itemID, count or 1, link, quality, locked, tex
		end
	end
	return nil
end

local function ApplySlotIconTexture(btn, iconTex)
	if not btn then return end
	if SetItemButtonTexture then
		pcall(SetItemButtonTexture, btn, iconTex)
	end
	local btnName = btn.GetName and btn:GetName() or nil
	local icon = btn.icon or btn.Icon or (btnName and _G[btnName .. "IconTexture"]) or nil
	if icon and icon.SetTexture then
		if iconTex then
			icon:SetTexture(iconTex)
			icon:SetAlpha(1)
			icon:Show()
		else
			icon:SetTexture(nil)
			icon:SetAlpha(0)
			icon:Hide()
		end
	end
end

-- ============================================================================
-- CUSTOM TRASH LIST (Player-marked items auto-sold along with Gray Junk!)
-- ============================================================================
function PluribusHiveInventory:GetCustomTrashDB()
	local db = PluribusHive and PluribusHive:GetDB()
	if not db then return {} end
	db.customTrash = db.customTrash or {}
	return db.customTrash
end

function PluribusHiveInventory:IsCustomTrash(itemID)
	itemID = tonumber(itemID)
	if not itemID or itemID <= 0 then return false end
	return self:GetCustomTrashDB()[itemID] == true
end

function PluribusHiveInventory:GetCustomTrashList()
	local out = {}
	for itemID, flagged in pairs(self:GetCustomTrashDB()) do
		local id = tonumber(itemID)
		if id and id > 0 and flagged == true then
			local name, link, quality, _, _, _, _, _, _, icon, sellPrice = PluribusUtils:GetItemInfo(id)
			table.insert(out, {
				itemID = id,
				name = name or ("Item #" .. id),
				link = link,
				quality = quality or 1,
				icon = icon or PluribusUtils:GetItemIcon(id),
				sellPrice = tonumber(sellPrice) or 0,
			})
		end
	end
	table.sort(out, function(a, b) return (a.name or "") < (b.name or "") end)
	return out
end

function PluribusHiveInventory:GetCustomTrashCount()
	local n = 0
	for _, flagged in pairs(self:GetCustomTrashDB()) do
		if flagged == true then n = n + 1 end
	end
	return n
end

function PluribusHiveInventory:ToggleCustomTrash(itemID)
	itemID = tonumber(itemID)
	if not itemID or itemID <= 0 then return false end
	local tbl = self:GetCustomTrashDB()
	local nowTrash = not (tbl[itemID] == true)
	tbl[itemID] = nowTrash or nil
	local itemName, itemLink = PluribusUtils:GetItemInfo(itemID)
	local label = itemLink or itemName or ("Item #" .. itemID)
	if _G.PluribusUIFramework then
		if nowTrash then
			_G.PluribusUIFramework:ShowNotification("|cfff97316Als Trash markiert (Auto-Verkauf):|r " .. label, 2.8)
		else
			_G.PluribusUIFramework:ShowNotification("|cff38bdf8Trash-Markierung entfernt:|r " .. label, 2.4)
		end
	end
	if self.unifiedBagFrame and self.unifiedBagFrame:IsShown() then
		self:RefreshUnifiedBagWindow()
	end
	if self.trashManagerFrame and self.trashManagerFrame:IsShown() then
		self:RefreshTrashManagerWindow()
	end
	return nowTrash
end

function PluribusHiveInventory:IsSellableTrash(itemID, quality, sellPrice)
	if not itemID or itemID <= 0 then return false end
	if (tonumber(sellPrice) or 0) <= 0 then return false end
	if quality == 0 then return true end
	return self:IsCustomTrash(itemID)
end

-- Auto-sell all Poor (gray, quality == 0) AND player-marked Custom Trash items when a vendor window is open.
-- Hold Shift when talking to a vendor to temporarily skip automatic selling.
function PluribusHiveInventory:SellGrayTrash(silent)
	if InCombatLockdown and InCombatLockdown() then
		return 0, 0
	end
	if not (_G.MerchantFrame and _G.MerchantFrame:IsShown()) then
		if not silent and _G.PluribusUIFramework then
			_G.PluribusUIFramework:ShowNotification("|cfffbbf24Öffne zuerst einen Händler, um Graues & markierten Trash zu verkaufen.|r", 3)
		end
		return 0, 0
	end

	local soldStacks, soldItems, earnedCopper = 0, 0, 0
	local maxBag = NUM_BAG_SLOTS or 4
	local bagsToScan = {}
	for bag = 0, maxBag do
		bagsToScan[#bagsToScan + 1] = bag
	end
	if self.bankOpen then
		bagsToScan[#bagsToScan + 1] = BANK_CONTAINER or -1
		local maxBankBag = maxBag + (NUM_BANKBAGSLOTS or 7)
		for bag = maxBag + 1, maxBankBag do
			bagsToScan[#bagsToScan + 1] = bag
		end
	end
	local aborted = false
	for _, bag in ipairs(bagsToScan) do
		if aborted or (InCombatLockdown and InCombatLockdown()) or not (_G.MerchantFrame and _G.MerchantFrame:IsShown()) then
			aborted = true
			break
		end
		local slots = GetContainerSlots(bag)
		for slot = 1, slots do
			if (InCombatLockdown and InCombatLockdown()) or not (_G.MerchantFrame and _G.MerchantFrame:IsShown()) then
				aborted = true
				break
			end
			local itemID, count, _, quality, isLocked = GetContainerSlotItem(bag, slot)
			if itemID and not isLocked then
				local q = quality
				local sellPrice = 0
				if PluribusUtils and PluribusUtils.GetItemInfo then
					local _, _, infoQ, _, _, _, _, _, _, _, infoSell = PluribusUtils:GetItemInfo(itemID)
					if q == nil then q = infoQ end
					sellPrice = tonumber(infoSell) or 0
				end
				if self:IsSellableTrash(itemID, q, sellPrice) then
					-- Re-verify merchant is still open immediately before UseContainerItem so items are never accidentally used/equipped
					if (InCombatLockdown and InCombatLockdown()) or not (_G.MerchantFrame and _G.MerchantFrame:IsShown()) then
						aborted = true
						break
					end
					if C_Container and C_Container.UseContainerItem then
						pcall(C_Container.UseContainerItem, bag, slot)
					elseif UseContainerItem then
						pcall(UseContainerItem, bag, slot)
					end
					soldStacks = soldStacks + 1
					soldItems = soldItems + (count or 1)
					earnedCopper = earnedCopper + (sellPrice * (count or 1))
				end
			end
		end
	end

	if soldItems > 0 then
		local goldStr = (PluribusUtils and PluribusUtils:FormatGold(earnedCopper)) or (tostring(earnedCopper) .. "c")
		local msg = string.format("|cff4ade80Auto-verkauft: %d Trash-Item%s für %s.|r", soldItems, soldItems == 1 and "" or "s", goldStr)
		if _G.PluribusUIFramework then
			_G.PluribusUIFramework:ShowNotification(msg, 3)
		end
		if PluribusUtils and PluribusUtils.Print then
			PluribusUtils:Print(msg, "Bags")
		end
	elseif not silent and _G.PluribusUIFramework then
		_G.PluribusUIFramework:ShowNotification("|cff94a3b8Kein grauer oder markierter Trash in deinen Taschen.|r", 2.5)
	end

	return soldItems, earnedCopper
end

-- Auto-repair all equipped & bag gear at merchants
-- Payment modes (cfg.autoRepairMode):
--   "PERSONAL_ONLY"  (default) -> only own gold, never uses Guild Bank
--   "PERSONAL_FIRST"           -> own gold first, Guild Bank fallback
--   "GUILD_FIRST"              -> Guild Bank first, own gold fallback
--   "GUILD_ONLY"               -> only Guild Bank, never spends own gold
function PluribusHiveInventory:RepairAllGear(silent)
	if InCombatLockdown and InCombatLockdown() then
		return false, 0, nil
	end
	if not (CanMerchantRepair and CanMerchantRepair()) then
		return false, 0, nil
	end
	local cost, canRepair = 0, false
	if GetRepairAllCost then
		cost, canRepair = GetRepairAllCost()
	end
	cost = tonumber(cost) or 0
	if not canRepair or cost <= 0 then
		return false, 0, nil
	end

	local cfg = PluribusHive and PluribusHive:GetConfig() or {}
	local mode = cfg.autoRepairMode or "PERSONAL_ONLY"

	local function TryGuildRepair()
		if not (CanGuildBankRepair and CanGuildBankRepair() and RepairAllItems) then
			return false
		end
		local withdraw = (GetGuildBankWithdrawMoney and tonumber(GetGuildBankWithdrawMoney())) or 0
		local bankMoney = (GetGuildBankMoney and tonumber(GetGuildBankMoney())) or 0
		local allowed = (withdraw == -1) and bankMoney or math.min(withdraw, bankMoney)
		if allowed >= cost then
			pcall(RepairAllItems, true)
			return true
		end
		return false
	end

	local function TryPersonalRepair()
		local myMoney = (GetMoney and tonumber(GetMoney())) or 0
		if myMoney >= cost and RepairAllItems then
			pcall(RepairAllItems, false)
			return true
		end
		return false
	end

	local source = nil
	if mode == "GUILD_ONLY" then
		if TryGuildRepair() then source = "GUILD" end
	elseif mode == "GUILD_FIRST" then
		if TryGuildRepair() then
			source = "GUILD"
		elseif TryPersonalRepair() then
			source = "PERSONAL"
		end
	elseif mode == "PERSONAL_FIRST" then
		if TryPersonalRepair() then
			source = "PERSONAL"
		elseif TryGuildRepair() then
			source = "GUILD"
		end
	else
		-- Default: PERSONAL_ONLY (never touches Guild Bank)
		if TryPersonalRepair() then source = "PERSONAL" end
	end

	if not source then
		if not silent and _G.PluribusUIFramework then
			local hint = (mode == "GUILD_ONLY") and "Gildenbank-Reparatur nicht verfügbar/ausreichend" or "Nicht genug Gold für Auto-Reparatur"
			_G.PluribusUIFramework:ShowNotification("|cfff87171" .. hint .. " (" .. PluribusUtils:FormatGold(cost) .. ").|r", 3)
		end
		return false, 0, nil
	end

	local goldStr = (PluribusUtils and PluribusUtils:FormatGold(cost)) or (tostring(cost) .. "c")
	local srcStr = (source == "GUILD") and " (Gildenbank)" or " (Eigenes Gold)"
	local msg = "|cff4ade80Auto-Reparatur: " .. goldStr .. srcStr .. "|r"
	if _G.PluribusUIFramework then
		_G.PluribusUIFramework:ShowNotification(msg, 3)
	end
	if PluribusUtils and PluribusUtils.Print then
		PluribusUtils:Print(msg, "Bags")
	end
	return true, cost, source
end

-- Average equipped gear durability percentage (0..100) for Unified Bag footer
function PluribusHiveInventory:GetAverageDurabilityPct()
	if not GetInventoryItemDurability then return 100 end
	local curTotal, maxTotal = 0, 0
	for slot = 1, 18 do
		local cur, maxV = GetInventoryItemDurability(slot)
		if cur and maxV and maxV > 0 then
			curTotal = curTotal + cur
			maxTotal = maxTotal + maxV
		end
	end
	if maxTotal <= 0 then return 100 end
	return math.floor((curTotal / maxTotal) * 100 + 0.5)
end

-- Classify bag items for the non-tainting Unified Bag category filter strip & sorting (supports EN & DE clients)
local BAG_CATEGORY_SORT_ORDER = {
	HEARTH = 0,
	EQUIP = 1,
	CONSUMABLE = 2,
	QUEST = 3,
	CRAFT = 4,
	OTHER = 5,
	TRASH = 6,
}

function PluribusHiveInventory:GetItemBagCategory(itemID, quality, itemType, classID)
	if quality == 0 or self:IsCustomTrash(itemID) then
		return "TRASH"
	end
	local cid = tonumber(classID)
	if cid == 2 or cid == 4 then return "EQUIP" end
	if cid == 0 then return "CONSUMABLE" end
	if cid == 7 or cid == 9 then return "CRAFT" end
	if cid == 12 then return "QUEST" end
	local t = tostring(itemType or ""):lower()
	if t:find("weapon") or t:find("armor") or t:find("waffe") or t:find("rüstung") then return "EQUIP" end
	if t:find("consum") or t:find("verbrauch") then return "CONSUMABLE" end
	if t:find("trade") or t:find("reagent") or t:find("recipe") or t:find("handwer") or t:find("rezept") then return "CRAFT" end
	if t:find("quest") then return "QUEST" end
	return "OTHER"
end

function PluribusHiveInventory:GetItemSortOrder(itemID, quality, itemType, classID)
	if tonumber(itemID) == 6948 then
		return BAG_CATEGORY_SORT_ORDER.HEARTH
	end
	local cat = self:GetItemBagCategory(itemID, quality, itemType, classID)
	return BAG_CATEGORY_SORT_ORDER[cat] or BAG_CATEGORY_SORT_ORDER.OTHER
end

function PluribusHiveInventory:IsBagSortedViewEnabled()
	if _G.PluribusHive and _G.PluribusHive.GetConfig then
		return _G.PluribusHive:GetConfig().bagSortedView ~= false
	end
	return self._bagSortedView ~= false
end

function PluribusHiveInventory:SetBagSortedView(enabled)
	self._bagSortedView = enabled == true
	if _G.PluribusHive and _G.PluribusHive.SetConfig then
		_G.PluribusHive:SetConfig("bagSortedView", enabled == true)
	end
	self:RefreshUnifiedBagWindow()
end

local function PickupBagSlot(bag, slot)
	if C_Container and C_Container.PickupContainerItem then
		return pcall(C_Container.PickupContainerItem, bag, slot)
	elseif PickupContainerItem then
		return pcall(PickupContainerItem, bag, slot)
	end
	return false
end

local function GetBagFamilyType(bag)
	if bag == 0 then return 0 end
	if C_Container and C_Container.GetContainerNumFreeSlots then
		local ok, _, bagType = pcall(C_Container.GetContainerNumFreeSlots, bag)
		if ok then return tonumber(bagType) or 0 end
	elseif GetContainerNumFreeSlots then
		local ok, _, bagType = pcall(GetContainerNumFreeSlots, bag)
		if ok then return tonumber(bagType) or 0 end
	end
	return 0
end

local function GetBagItemMaxStack(itemID)
	if not itemID then return 1 end
	local maxStack = select(8, PluribusUtils:GetItemInfo(itemID))
	return math.max(1, tonumber(maxStack) or 1)
end

-- Internal Classic-compatible stepped physical container sorter (supports Bags 0..4 and Bank -1, 5..11)
local function ComparePhysicalSortEntries(a, b)
	local aHas = a.itemID ~= nil
	local bHas = b.itemID ~= nil
	if aHas ~= bHas then return aHas end
	if not aHas then
		if a.bag ~= b.bag then return a.bag < b.bag end
		return a.slot < b.slot
	end
	if a.catOrder ~= b.catOrder then return a.catOrder < b.catOrder end
	if a.quality ~= b.quality then return a.quality > b.quality end
	if a.name ~= b.name then return a.name < b.name end
	if a.count ~= b.count then return a.count > b.count end
	if a.itemID ~= b.itemID then return a.itemID < b.itemID end
	if a.bag ~= b.bag then return a.bag < b.bag end
	return a.slot < b.slot
end

function PluribusHiveInventory:SortPhysicalContainers(bagList, label, isBankSort)
	local UI = _G.PluribusUIFramework
	if InCombatLockdown and InCombatLockdown() then
		if UI then UI:ShowNotification("|cfffbbf24" .. tostring(label or "Taschen") .. " können im Kampf nicht sortiert werden.|r", 2.5) end
		return false
	end
	if isBankSort and not self.bankOpen then
		if UI then UI:ShowNotification("|cfffbbf24Öffne zuerst deine Bank zum Sortieren.|r", 2.5) end
		return false
	end
	if CursorHasItem and CursorHasItem() then
		if UI then UI:ShowNotification("|cfffbbf24Bitte lege zuerst das Item am Mauszeiger ab.|r", 2.5) end
		return false
	end
	if self._bagSortRunning then return true end

	-- Enable sorted visual mode as well so the window reflects the clean sort immediately
	if not self:IsBagSortedViewEnabled() then
		self:SetBagSortedView(true)
	end

	-- Snapshot regularSlots ONCE before starting the OnUpdate driver (avoids O(N*M) rebuilds every 0.06s tick)
	local regularSlots = {}
	for _, bag in ipairs(bagList or {}) do
		local family = (bag == (BANK_CONTAINER or -1) or bag == 0) and 0 or GetBagFamilyType(bag)
		if family == 0 then
			local num = GetContainerSlots(bag)
			for slot = 1, num do
				local itemID, count, _, quality = GetContainerSlotItem(bag, slot)
				local name, _, infoQ, _, _, itemType, _, maxStack, _, _, _, classID = nil, nil, nil, nil, nil, nil, nil, 1, nil, nil, nil, nil
				if itemID then
					name, _, infoQ, _, _, itemType, _, maxStack, _, _, _, classID = PluribusUtils:GetItemInfo(itemID)
				end
				local q = quality or infoQ or 1
				regularSlots[#regularSlots + 1] = {
					bag = bag,
					slot = slot,
					itemID = itemID,
					count = tonumber(count) or 0,
					maxStack = math.max(1, tonumber(maxStack) or GetBagItemMaxStack(itemID)),
					quality = q,
					name = tostring(name or (itemID and ("Item #" .. itemID) or "")):lower(),
					catOrder = itemID and PluribusHiveInventory:GetItemSortOrder(itemID, q, itemType, classID) or 99,
				}
			end
		end
	end

	-- Pre-plan partial stack merges (Phase 1) and target sorted order (Phase 2) once up front
	local mergeMoves = {}
	local simSlots = {}
	local partialTargetById = {}
	for i = 1, #regularSlots do
		local src = regularSlots[i]
		simSlots[i] = {
			bag = src.bag, slot = src.slot, itemID = src.itemID, count = src.count,
			maxStack = src.maxStack, quality = src.quality, name = src.name, catOrder = src.catOrder,
		}
		if src.itemID and src.maxStack > 1 and src.count < src.maxStack then
			local tIdx = partialTargetById[src.itemID]
			if tIdx and simSlots[tIdx] and simSlots[tIdx].count < simSlots[tIdx].maxStack then
				mergeMoves[#mergeMoves + 1] = { srcIdx = i, dstIdx = tIdx }
				local space = simSlots[tIdx].maxStack - simSlots[tIdx].count
				local moved = math.min(space, simSlots[i].count)
				simSlots[tIdx].count = simSlots[tIdx].count + moved
				simSlots[i].count = simSlots[i].count - moved
				if simSlots[i].count <= 0 then
					simSlots[i].itemID = nil
					simSlots[i].count = 0
					simSlots[i].catOrder = 99
					simSlots[i].name = ""
				elseif simSlots[tIdx].count >= simSlots[tIdx].maxStack then
					partialTargetById[src.itemID] = i
				end
			else
				partialTargetById[src.itemID] = i
			end
		end
	end

	local desired = {}
	for i = 1, #simSlots do
		desired[i] = simSlots[i]
	end
	table.sort(desired, ComparePhysicalSortEntries)

	-- Swap contents metadata between two regularSlots indices in-memory (keeps bag/slot coordinates fixed)
	local function SwapSlotMeta(a, b)
		a.itemID, b.itemID = b.itemID, a.itemID
		a.count, b.count = b.count, a.count
		a.maxStack, b.maxStack = b.maxStack, a.maxStack
		a.quality, b.quality = b.quality, a.quality
		a.name, b.name = b.name, a.name
		a.catOrder, b.catOrder = b.catOrder, a.catOrder
	end

	local function IsSlotLocked(st)
		if not st then return false end
		local _, _, _, _, locked = GetContainerSlotItem(st.bag, st.slot)
		return locked == true
	end

	self._bagSortRunning = true
	self._bagSortTicks = 0
	if not self._bagSortDriver then
		self._bagSortDriver = CreateFrame("Frame")
	end

	local mergePtr = 1
	local sortPtr = 1
	local lastSlotA, lastSlotB = nil, nil

	local function FinishSort(msg)
		PluribusHiveInventory._bagSortRunning = false
		if PluribusHiveInventory._bagSortDriver then
			PluribusHiveInventory._bagSortDriver:SetScript("OnUpdate", nil)
		end
		if isBankSort then
			PluribusHiveInventory:ScanBank()
			PluribusHiveInventory:RefreshUnifiedBankWindow()
		else
			PluribusHiveInventory:ScanBags()
			PluribusHiveInventory:RefreshUnifiedBagWindow()
		end
		if msg and UI then
			UI:ShowNotification(msg, 2.2)
		end
	end

	local function DoOneSortStep()
		if InCombatLockdown and InCombatLockdown() then
			FinishSort("|cfffbbf24Sortieren im Kampf pausiert.|r")
			return
		end
		if isBankSort and not PluribusHiveInventory.bankOpen then
			FinishSort("|cfffbbf24Bank geschlossen — Sortieren beendet.|r")
			return
		end
		if CursorHasItem and CursorHasItem() then
			return
		end
		-- Wait only on the 2 slots touched by the previous move (O(1) lock check)
		if IsSlotLocked(lastSlotA) or IsSlotLocked(lastSlotB) then
			return
		end

		-- Phase 1: Execute pre-planned partial stack merges one per tick
		while mergePtr <= #mergeMoves do
			local mv = mergeMoves[mergePtr]
			mergePtr = mergePtr + 1
			local src = regularSlots[mv.srcIdx]
			local dst = regularSlots[mv.dstIdx]
			if src and dst and src.itemID and dst.itemID == src.itemID and dst.count < dst.maxStack then
				if IsSlotLocked(src) or IsSlotLocked(dst) then
					mergePtr = mergePtr - 1
					return
				end
				PickupBagSlot(src.bag, src.slot)
				PickupBagSlot(dst.bag, dst.slot)
				if CursorHasItem and CursorHasItem() then
					PickupBagSlot(src.bag, src.slot)
					if CursorHasItem() and ClearCursor then
						ClearCursor()
					end
				end
				local space = dst.maxStack - dst.count
				local moved = math.min(space, src.count)
				dst.count = dst.count + moved
				src.count = src.count - moved
				if src.count <= 0 then
					src.itemID = nil
					src.count = 0
					src.catOrder = 99
					src.name = ""
				end
				lastSlotA, lastSlotB = src, dst
				return
			end
		end

		-- Phase 2: Advance sortPtr through pre-computed desired order (1 swap per tick, zero re-sort!)
		local nSlots = #regularSlots
		while sortPtr <= nSlots do
			local i = sortPtr
			local cur = regularSlots[i]
			local want = desired[i]
			sortPtr = sortPtr + 1
			if want and want.itemID and not (cur.itemID == want.itemID and cur.count == want.count) then
				local srcIdx = nil
				for j = i + 1, nSlots do
					local cand = regularSlots[j]
					if cand.itemID == want.itemID and cand.count == want.count then
						srcIdx = j
						break
					end
				end
				if not srcIdx then
					for j = i + 1, nSlots do
						if regularSlots[j].itemID == want.itemID then
							srcIdx = j
							break
						end
					end
				end
				if srcIdx then
					local src = regularSlots[srcIdx]
					if IsSlotLocked(src) or IsSlotLocked(cur) then
						sortPtr = i
						return
					end
					PickupBagSlot(src.bag, src.slot)
					PickupBagSlot(cur.bag, cur.slot)
					if CursorHasItem and CursorHasItem() then
						PickupBagSlot(src.bag, src.slot)
						if CursorHasItem() and ClearCursor then
							ClearCursor()
						end
					end
					SwapSlotMeta(src, cur)
					lastSlotA, lastSlotB = src, cur
					return
				end
			end
		end

		FinishSort("|cff4ade80" .. tostring(label or "Taschen") .. " sortiert!|r")
	end

	local accum = 0
	self._bagSortDriver:SetScript("OnUpdate", function(_, elapsed)
		accum = accum + (elapsed or 0)
		if accum < 0.06 then return end
		accum = 0
		PluribusHiveInventory._bagSortTicks = (PluribusHiveInventory._bagSortTicks or 0) + 1
		if PluribusHiveInventory._bagSortTicks > 180 then
			FinishSort("|cff4ade80" .. tostring(label or "Taschen") .. " sortiert!|r")
			return
		end
		DoOneSortStep()
	end)
	DoOneSortStep()
	return true
end

-- Physical Classic-compatible bag sorter (bags 0..4)
function PluribusHiveInventory:SortPhysicalBags()
	local maxBag = NUM_BAG_SLOTS or 4
	local bags = {}
	for bag = 0, maxBag do table.insert(bags, bag) end
	return self:SortPhysicalContainers(bags, "Taschen", false)
end

-- Physical Classic-compatible bank sorter (main bank -1 + bank bags 5..11)
function PluribusHiveInventory:SortPhysicalBank()
	local bags = { BANK_CONTAINER or -1 }
	local firstBankBag = (NUM_BAG_SLOTS or 4) + 1
	local lastBankBag = firstBankBag + (NUM_BANKBAGSLOTS or 6) - 1
	for bag = firstBankBag, lastBankBag do
		table.insert(bags, bag)
	end
	return self:SortPhysicalContainers(bags, "Bank", true)
end

-- Fast Auto-Loot helper (instantaneously loots all slots when WoW auto-loot is active)
local lastFastLootAt = 0
function PluribusHiveInventory:TryFastAutoLoot()
	if InCombatLockdown and InCombatLockdown() then return 0 end
	local cfg = PluribusHive and PluribusHive:GetConfig()
	if cfg and cfg.fastAutoLoot == false then return 0 end
	if not (GetNumLootItems and LootSlot) then return 0 end

	local autoDefault = GetCVarBool and GetCVarBool("autoLootDefault") or false
	local modPressed = IsModifiedClick and IsModifiedClick("AUTOLOOTTOGGLE") or false
	local shouldAuto = (autoDefault and not modPressed) or (not autoDefault and modPressed)
	if not shouldAuto then return 0 end

	local now = (GetTime and GetTime()) or 0
	if (now - lastFastLootAt) < 0.12 then return 0 end
	lastFastLootAt = now

	local num = tonumber(GetNumLootItems()) or 0
	if num <= 0 then return 0 end
	local looted = 0
	for i = num, 1, -1 do
		if InCombatLockdown and InCombatLockdown() then break end
		local ok = pcall(LootSlot, i)
		if ok then looted = looted + 1 end
	end
	return looted
end

function PluribusHiveInventory:PruneDuplicateCharacters()
	local db = PluribusHive:GetDB()
	local realm = PluribusHive:GetRealmKey()
	local me = PluribusHive:GetPlayerShortName()
	local meKey = PluribusHive:CanonicalKey(me)
	db.alts[realm] = db.alts[realm] or {}
	local realmAlts = db.alts[realm]

	-- 1. Merge any duplicate keys in db.alts[realm] (e.g. "leona" and "Leona Morgenröte" -> single canonical "Leona")
	local byKey = {}
	local keysToCheck = {}
	for k in pairs(realmAlts) do table.insert(keysToCheck, k) end
	for _, rawKey in ipairs(keysToCheck) do
		local rec = realmAlts[rawKey]
		local norm = PluribusHive:NormalizeName(rawKey)
		local cKey = PluribusHive:CanonicalKey(rawKey)
		if cKey ~= "" and type(rec) == "table" then
			local targetName = (cKey == meKey) and me or norm
			local existing = byKey[cKey]
			if not existing then
				byKey[cKey] = { targetName = targetName, rec = rec, rawKey = rawKey }
			else
				-- Merge fresher record & keep non-empty bank/bags
				local keep = ((rec.updatedAt or 0) >= (existing.rec.updatedAt or 0)) and rec or existing.rec
				local other = (keep == rec) and existing.rec or rec
				if not keep.bank or next(keep.bank) == nil then
					keep.bank = other.bank or {}
				end
				if not keep.bags or next(keep.bags) == nil then
					keep.bags = other.bags or {}
				end
				keep.name = targetName
				byKey[cKey].rec = keep
			end
		end
	end

	local rebuilt = {}
	for _, entry in pairs(byKey) do
		entry.rec.name = entry.targetName
		rebuilt[entry.targetName] = entry.rec
	end
	db.alts[realm] = rebuilt

	-- 2. Remove any self/alt duplicates from db.guildBags & db.guildProfs
	local ownKeys = { [meKey] = true }
	for k in pairs(rebuilt) do ownKeys[PluribusHive:CanonicalKey(k)] = true end

	local staleGuild = {}
	for memberName in pairs(db.guildBags or {}) do
		local mk = PluribusHive:CanonicalKey(memberName)
		if mk == "" or ownKeys[mk] then
			table.insert(staleGuild, memberName)
		end
	end
	for _, k in ipairs(staleGuild) do db.guildBags[k] = nil end
end

function PluribusHiveInventory:GetMyAltRecord()
	local db = PluribusHive:GetDB()
	local realm = PluribusHive:GetRealmKey()
	local me = PluribusHive:GetPlayerShortName()
	db.alts[realm] = db.alts[realm] or {}
	if not db.alts[realm][me] then
		self:PruneDuplicateCharacters()
	end
	db.alts[realm][me] = db.alts[realm][me] or {
		name = me,
		class = PluribusHive:GetPlayerClass(),
		level = UnitLevel and UnitLevel("player") or 60,
		gold = 0,
		bags = {},
		bank = {},
		updatedAt = 0,
	}
	return db.alts[realm][me]
end

function PluribusHiveInventory:ScanBags()
	local rec = self:GetMyAltRecord()
	local counts = {}
	for bag = 0, (NUM_BAG_SLOTS or 4) do
		local slots = GetContainerSlots(bag)
		for slot = 1, slots do
			local itemID, count = GetContainerSlotItem(bag, slot)
			if itemID and count and count > 0 then
				counts[itemID] = (counts[itemID] or 0) + count
			end
		end
	end
	rec.bags = counts
	rec.gold = GetMoney and GetMoney() or rec.gold or 0
	rec.class = PluribusHive:GetPlayerClass()
	rec.level = UnitLevel and UnitLevel("player") or rec.level or 60
	rec.updatedAt = time()
	self:InvalidateItemCountsIndex()
	return rec
end

function PluribusHiveInventory:ScanBank()
	local rec = self:GetMyAltRecord()
	local counts = {}
	local bankContainer = (Enum and Enum.BagIndex and Enum.BagIndex.Bank) or -1
	local mainSlots = GetContainerSlots(bankContainer)
	for slot = 1, mainSlots do
		local itemID, count = GetContainerSlotItem(bankContainer, slot)
		if itemID and count and count > 0 then
			counts[itemID] = (counts[itemID] or 0) + count
		end
	end
	local firstBankBag = (NUM_BAG_SLOTS or 4) + 1
	local lastBankBag = firstBankBag + (NUM_BANKBAGSLOTS or 7) - 1
	for bag = firstBankBag, lastBankBag do
		local slots = GetContainerSlots(bag)
		for slot = 1, slots do
			local itemID, count = GetContainerSlotItem(bag, slot)
			if itemID and count and count > 0 then
				counts[itemID] = (counts[itemID] or 0) + count
			end
		end
	end
	rec.bank = counts
	rec.gold = GetMoney and GetMoney() or rec.gold or 0
	rec.updatedAt = time()
	self:InvalidateItemCountsIndex()
	return rec
end

local function SerializeCounts(tbl)
	local parts = {}
	for itemID, qty in pairs(tbl or {}) do
		if type(itemID) == "number" and qty and qty > 0 then
			table.insert(parts, itemID .. ":" .. qty)
		end
	end
	return table.concat(parts, ",")
end

local function DeserializeCounts(str)
	local out = {}
	if not str or str == "" then return out end
	for idStr, qtyStr in str:gmatch("(%d+):(%d+)") do
		local id, qty = tonumber(idStr), tonumber(qtyStr)
		if id and qty and qty > 0 then
			out[id] = qty
		end
	end
	return out
end

function PluribusHiveInventory:BroadcastBags()
	local cfg = PluribusHive:GetConfig()
	if not cfg.shareBags then return end
	local rec = self:GetMyAltRecord()
	local payload = string.format("%s|%d|%d|%s",
		rec.class or "WARRIOR",
		rec.level or 60,
		rec.gold or 0,
		SerializeCounts(rec.bags)
	)
	PluribusHive:Send("BAGS", payload, "GUILD")
end

function PluribusHiveInventory:BroadcastBank()
	local cfg = PluribusHive:GetConfig()
	if not cfg.shareBank then return end
	local rec = self:GetMyAltRecord()
	local payload = string.format("%s|%d|%s",
		rec.class or "WARRIOR",
		rec.gold or 0,
		SerializeCounts(rec.bank)
	)
	PluribusHive:Send("BANK", payload, "GUILD")
end

function PluribusHiveInventory:ScheduleBagSync()
	if self.scanPending then return end
	self.scanPending = true
	if C_Timer and C_Timer.After then
		C_Timer.After(6, function()
			PluribusHiveInventory.scanPending = false
			PluribusHiveInventory:ScanBags()
			PluribusHiveInventory:BroadcastBags()
		end)
	else
		self.scanPending = false
		self:ScanBags()
		self:BroadcastBags()
	end
end

function PluribusHiveInventory:InvalidateItemCountsIndex()
	self._itemCountsDirty = true
end

function PluribusHiveInventory:RebuildItemCountsIndex()
	local db = PluribusHive:GetDB()
	local realm = PluribusHive:GetRealmKey()
	local me = PluribusHive:GetPlayerShortName()
	local meCanon = PluribusHive:CanonicalKey(me)
	local idx = {}

	local function ensureEntry(itemID)
		local e = idx[itemID]
		if not e then
			e = {
				selfBags = 0,
				selfBank = 0,
				alts = {},
				guild = {},
				totalAlts = 0,
				totalGuild = 0,
			}
			idx[itemID] = e
		end
		return e
	end

	local realmAlts = db.alts[realm] or {}
	local ownCanon = {}
	if meCanon ~= "" then ownCanon[meCanon] = true end

	for charName, rec in pairs(realmAlts) do
		local cCanon = PluribusHive:CanonicalKey(charName)
		if cCanon ~= "" then ownCanon[cCanon] = true end
		local normName = PluribusHive:NormalizeName(charName)
		local isMe = (cCanon == meCanon)
		local perItem = {}
		for itemID, qty in pairs(rec.bags or {}) do
			if qty and qty > 0 then
				perItem[itemID] = { b = qty, k = 0 }
			end
		end
		for itemID, qty in pairs(rec.bank or {}) do
			if qty and qty > 0 then
				local p = perItem[itemID]
				if p then p.k = qty else perItem[itemID] = { b = 0, k = qty } end
			end
		end
		for itemID, p in pairs(perItem) do
			local e = ensureEntry(itemID)
			if isMe then
				e.selfBags = p.b
				e.selfBank = p.k
			else
				local tot = p.b + p.k
				if tot > 0 then
					e.alts[#e.alts + 1] = { name = normName, class = rec.class, bags = p.b, bank = p.k, total = tot }
					e.totalAlts = e.totalAlts + tot
				end
			end
		end
	end

	local seenGuild = {}
	for memberName, rec in pairs(db.guildBags or {}) do
		local mCanon = PluribusHive:CanonicalKey(memberName)
		if mCanon ~= "" and not ownCanon[mCanon] and not seenGuild[mCanon] then
			seenGuild[mCanon] = true
			local mNorm = PluribusHive:NormalizeName(memberName)
			local perItem = {}
			for itemID, qty in pairs(rec.bags or {}) do
				if qty and qty > 0 then perItem[itemID] = { b = qty, k = 0 } end
			end
			for itemID, qty in pairs(rec.bank or {}) do
				if qty and qty > 0 then
					local p = perItem[itemID]
					if p then p.k = qty else perItem[itemID] = { b = 0, k = qty } end
				end
			end
			for itemID, p in pairs(perItem) do
				local tot = p.b + p.k
				if tot > 0 then
					local e = ensureEntry(itemID)
					e.guild[#e.guild + 1] = { name = mNorm, class = rec.class, bags = p.b, bank = p.k, total = tot }
					e.totalGuild = e.totalGuild + tot
				end
			end
		end
	end

	for _, e in pairs(idx) do
		if #e.alts > 1 then
			table.sort(e.alts, function(a, b) return a.total > b.total end)
		end
		if #e.guild > 1 then
			table.sort(e.guild, function(a, b) return a.total > b.total end)
		end
	end

	self._itemCountsIndex = idx
	self._itemCountsRealm = realm
	self._itemCountsDirty = false
end

local EMPTY_ITEM_COUNTS = { selfBags = 0, selfBank = 0, alts = {}, guild = {}, totalAlts = 0, totalGuild = 0 }

-- O(1) indexed cross-character & cross-guild item lookup (used by Tooltips, Professions, and Bag Viewer)
function PluribusHiveInventory:GetItemCounts(itemID)
	if not itemID then return nil end
	local realm = PluribusHive:GetRealmKey()
	if self._itemCountsDirty ~= false or not self._itemCountsIndex or self._itemCountsRealm ~= realm then
		self:RebuildItemCountsIndex()
	end
	local hit = self._itemCountsIndex[itemID]
	if hit then return hit end
	return EMPTY_ITEM_COUNTS
end

-- List all inspectable characters (self + alts + sharing guildmates) with strict case+surname deduplication
function PluribusHiveInventory:GetInspectableCharacters()
	self:PruneDuplicateCharacters()
	local db = PluribusHive:GetDB()
	local realm = PluribusHive:GetRealmKey()
	local me = PluribusHive:GetPlayerShortName()
	local meKey = PluribusHive:CanonicalKey(me)
	local list = {}
	local seenKey = {}

	local realmAlts = db.alts[realm] or {}
	for charName, rec in pairs(realmAlts) do
		local norm = PluribusHive:NormalizeName(charName)
		local ck = PluribusHive:CanonicalKey(charName)
		if ck ~= "" and not seenKey[ck] then
			seenKey[ck] = true
			table.insert(list, {
				name = norm,
				class = rec.class or "WARRIOR",
				level = rec.level or 60,
				gold = rec.gold or 0,
				bags = rec.bags or {},
				bank = rec.bank or {},
				updatedAt = rec.updatedAt or 0,
				group = (ck == meKey) and "YOU" or "ALT",
			})
		end
	end

	local staleKeys = {}
	for memberName, rec in pairs(db.guildBags or {}) do
		local norm = PluribusHive:NormalizeName(memberName)
		local ck = PluribusHive:CanonicalKey(memberName)
		if ck == "" or ck == meKey or seenKey[ck] then
			table.insert(staleKeys, memberName)
		else
			seenKey[ck] = true
			table.insert(list, {
				name = norm,
				class = rec.class or "WARRIOR",
				level = rec.level or 60,
				gold = rec.gold or 0,
				bags = rec.bags or {},
				bank = rec.bank or {},
				updatedAt = rec.updatedAt or 0,
				group = "GUILD",
			})
		end
	end
	for _, k in ipairs(staleKeys) do
		if db.guildBags then db.guildBags[k] = nil end
	end

	table.sort(list, function(a, b)
		local rank = { YOU = 1, ALT = 2, GUILD = 3 }
		if rank[a.group] ~= rank[b.group] then
			return rank[a.group] < rank[b.group]
		end
		return a.name < b.name
	end)
	return list
end

-- Search all bags & banks across alts and guild
function PluribusHiveInventory:SearchAll(query)
	local q = tostring(query or ""):lower():match("^%s*(.-)%s*$")
	local chars = self:GetInspectableCharacters()
	local results = {}
	for _, ch in ipairs(chars) do
		local merged = {}
		for id, cnt in pairs(ch.bags or {}) do
			merged[id] = { bags = cnt, bank = 0 }
		end
		for id, cnt in pairs(ch.bank or {}) do
			merged[id] = merged[id] or { bags = 0, bank = 0 }
			merged[id].bank = cnt
		end
		for itemID, counts in pairs(merged) do
			local itemName, itemLink, quality, _, _, _, _, _, _, icon = PluribusUtils:GetItemInfo(itemID)
			local displayName = itemName or ("Item #" .. itemID)
			if q == "" or displayName:lower():find(q, 1, true) or tostring(itemID) == q then
				table.insert(results, {
					owner = ch.name,
					ownerClass = ch.class,
					group = ch.group,
					itemID = itemID,
					name = displayName,
					link = itemLink,
					quality = quality or 1,
					icon = icon,
					bags = counts.bags,
					bank = counts.bank,
					total = counts.bags + counts.bank,
				})
			end
		end
	end
	table.sort(results, function(a, b)
		if a.name ~= b.name then return a.name < b.name end
		return a.total > b.total
	end)
	return results
end

-- Single crisp "Pluribus Taschen" button anchored directly onto WoW's Bag & Bank windows (parented to UIParent = ZERO taint!)
function PluribusHiveInventory:AttachToContainerHost(parent, isBank)
	if not parent or attachedHosts[parent] or not _G.PluribusUIFramework then return end
	if _G.PluribusHive and _G.PluribusHive:GetConfig().attachSideTabs == false then return end
	attachedHosts[parent] = true

	local UI = _G.PluribusUIFramework
	local btn = UI:CreateButton(UIParent, isBank and "Pluribus Bank" or "Pluribus Taschen", 118, 22, function()
		PluribusHiveInventory:ToggleBagToolsDrawer(nil, isBank and "BANK" or "ALL")
	end, true)
	if btn then
		btn:ClearAllPoints()
		btn:SetPoint("BOTTOMLEFT", parent, "TOPLEFT", 6, 4)
		btn:SetFrameStrata("HIGH")
		btn:SetShown(parent:IsShown() == true)
		btn:HookScript("OnEnter", function(selfB)
			if GameTooltip then
				GameTooltip:SetOwner(selfB, "ANCHOR_TOP")
				GameTooltip:SetText("|cff38bdf8Pluribus Taschen-Zentrale|r")
				GameTooltip:AddLine("Unified-Rucksack, Sortieren, Auto-Verkauf, Auto-Reparatur,", 0.82, 0.88, 0.96)
				GameTooltip:AddLine("Trash-Liste, Restocker & Alts/Gilden-Inventar an einem Ort.", 0.82, 0.88, 0.96)
				GameTooltip:Show()
			end
		end)
		btn:HookScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		if parent.HookScript then
			pcall(parent.HookScript, parent, "OnShow", function()
				local cfg = _G.PluribusHive and _G.PluribusHive:GetConfig()
				if cfg and cfg.attachSideTabs ~= false and not (cfg.replaceNativeBags == true) then
					btn:ClearAllPoints()
					btn:SetPoint("BOTTOMLEFT", parent, "TOPLEFT", 6, 4)
					btn:Show()
				else
					btn:Hide()
				end
			end)
			pcall(parent.HookScript, parent, "OnHide", function()
				btn:Hide()
			end)
		end
	end
end

function PluribusHiveInventory:AttachBagFrameButton()
	local comb = _G.ContainerFrameCombinedBags
	local c1 = _G.ContainerFrame1
	local bf = _G.BankFrame
	if self.bagButtonAttached
		and (not comb or attachedHosts[comb])
		and (not c1 or attachedHosts[c1])
		and (not bf or attachedHosts[bf]) then
		return
	end
	if comb then self:AttachToContainerHost(comb, false) end
	if c1 then self:AttachToContainerHost(c1, false) end
	if bf then self:AttachToContainerHost(bf, true) end
	self.bagButtonAttached = true
end

-- ============================================================================
-- UNIFIED RESIZABLE "PLURIBUS TASCHEN" DRAWER (All Bag Tools in One Place!)
-- ============================================================================
local REPAIR_MODES = {
	{ key = "PERSONAL_ONLY",  label = "Rep: Eigenes Gold" },
	{ key = "GUILD_FIRST",    label = "Rep: Gilde -> Eigen" },
	{ key = "PERSONAL_FIRST", label = "Rep: Eigen -> Gilde" },
	{ key = "GUILD_ONLY",     label = "Rep: Nur Gilde" },
}

function PluribusHiveInventory:EnsureBagToolsDrawer()
	if self.bagToolsDrawer then return self.bagToolsDrawer end
	local UI = _G.PluribusUIFramework
	if not UI then return nil end

	local f = UI:CreateFrame("PluribusBagToolsDrawer", UIParent, 620, 470, "Pluribus Taschen & Inventar", "Unified Bag · Sortieren · Auto-Trash & Reparatur · Alts & Gilde")
	f:SetPoint("CENTER", UIParent, "CENTER", 0, 10)
	f.selectedChar = nil
	f.filterScope = "ALL" -- ALL | BAGS | BANK
	f.searchText = ""

	local body = CreateFrame("Frame", nil, f.content)
	body:SetPoint("TOPLEFT", f.content, "TOPLEFT", 10, -8)
	body:SetPoint("BOTTOMRIGHT", f.content, "BOTTOMRIGHT", -10, 8)
	f.body = body

	if UI.MakeResizable then
		UI:MakeResizable(f, {
			storageKey = "PluribusBagToolsDrawer",
			minWidth = 520,
			minHeight = 360,
			maxWidth = 1080,
			maxHeight = 820,
			defaultWidth = 620,
			defaultHeight = 470,
			onResize = function(_, _, isFinal)
				if isFinal and f:IsShown() then
					PluribusHiveInventory:RefreshBagToolsDrawer()
				end
			end,
		})
	end

	f:Hide()
	self.bagToolsDrawer = f
	return f
end

function PluribusHiveInventory:OpenBagToolsDrawer(charName, scope)
	local f = self:EnsureBagToolsDrawer()
	if not f then return end
	if charName then f.selectedChar = charName end
	if scope then f.filterScope = scope end
	f:Show()
	self:RefreshBagToolsDrawer()
end

function PluribusHiveInventory:ToggleBagToolsDrawer(charName, scope)
	local f = self:EnsureBagToolsDrawer()
	if not f then return end
	if f:IsShown() and not charName then
		f:Hide()
	else
		self:OpenBagToolsDrawer(charName, scope)
	end
end

function PluribusHiveInventory:RefreshBagToolsDrawer()
	local f = self.bagToolsDrawer
	if not f or not f:IsShown() then return end
	local UI = _G.PluribusUIFramework
	if not UI then return end

	local p = f.body
	UI:ClearContainer(p)
	local pw = math.max(490, math.floor((f:GetWidth() or 620) - 24))
	local ph = math.max(300, math.floor((f:GetHeight() or 470) - 64))
	local cfg = _G.PluribusHive and _G.PluribusHive:GetConfig() or {}

	-- Row 1: Core Bag Controls (Unified Bag Toggle, Sort, Trash Sell, Trash List, Auto-Repair Mode)
	local ctrlCard = UI:CreateCard(p, pw, 66)
	ctrlCard:SetPoint("TOPLEFT", p, "TOPLEFT", 0, -2)

	local uniOn = cfg.replaceNativeBags == true
	local uniBtn = UI:CreateButton(ctrlCard, uniOn and "Unified Bag: AN" or "Unified Bag: AUS", 118, 22, function()
		if _G.PluribusHive then
			_G.PluribusHive:SetConfig("replaceNativeBags", not uniOn)
			PluribusHiveInventory:SyncNativeBagHooks()
		end
		PluribusHiveInventory:RefreshBagToolsDrawer()
	end, uniOn)
	uniBtn:SetPoint("TOPLEFT", ctrlCard, "TOPLEFT", 8, -8)

	local sortBtn = UI:CreateButton(ctrlCard, "Taschen sort.", 92, 22, function()
		PluribusHiveInventory:SortPhysicalBags()
	end)
	sortBtn:SetPoint("LEFT", uniBtn, "RIGHT", 5, 0)

	local sellBtn = UI:CreateButton(ctrlCard, "Trash verk.", 80, 22, function()
		PluribusHiveInventory:SellGrayTrash(false)
	end)
	sellBtn:SetPoint("LEFT", sortBtn, "RIGHT", 5, 0)

	local trashBtn = UI:CreateButton(ctrlCard, string.format("Trash (%d)", self:GetCustomTrashCount()), 76, 22, function()
		PluribusHiveInventory:ToggleTrashManagerWindow()
	end)
	trashBtn:SetPoint("LEFT", sellBtn, "RIGHT", 5, 0)

	local restockBtn = UI:CreateButton(ctrlCard, "Restock / Food", 98, 22, function()
		if _G.PluribusHiveRestocker and _G.PluribusHiveRestocker.Toggle then
			_G.PluribusHiveRestocker:Toggle("restocker")
		end
	end)
	restockBtn:SetPoint("LEFT", trashBtn, "RIGHT", 5, 0)

	-- Row 1b: Auto-Sell, Auto-Repair Mode, Fast Auto-Loot
	local sellAutoOn = cfg.autoSellJunk ~= false
	local autoSellBtn = UI:CreateButton(ctrlCard, sellAutoOn and "Auto-Verkauf: AN" or "Auto-Verkauf: AUS", 122, 20, function()
		if _G.PluribusHive then _G.PluribusHive:SetConfig("autoSellJunk", not sellAutoOn) end
		PluribusHiveInventory:RefreshBagToolsDrawer()
	end, sellAutoOn)
	autoSellBtn:SetPoint("TOPLEFT", ctrlCard, "TOPLEFT", 8, -36)

	local curRep = cfg.autoRepairMode or "PERSONAL_ONLY"
	local curRepLbl = "Rep: Eigenes Gold"
	local curRepIdx = 1
	for i, rm in ipairs(REPAIR_MODES) do
		if rm.key == curRep then curRepIdx = i; curRepLbl = rm.label; break end
	end
	local repBtn = UI:CreateButton(ctrlCard, curRepLbl, 136, 20, function()
		local nxt = REPAIR_MODES[(curRepIdx % #REPAIR_MODES) + 1]
		if _G.PluribusHive then _G.PluribusHive:SetConfig("autoRepairMode", nxt.key) end
		PluribusHiveInventory:RefreshBagToolsDrawer()
	end)
	repBtn:SetPoint("LEFT", autoSellBtn, "RIGHT", 6, 0)

	local fastLootOn = cfg.fastAutoLoot ~= false
	local lootBtn = UI:CreateButton(ctrlCard, fastLootOn and "Fast-Loot: AN" or "Fast-Loot: AUS", 104, 20, function()
		if _G.PluribusHive then _G.PluribusHive:SetConfig("fastAutoLoot", not fastLootOn) end
		PluribusHiveInventory:RefreshBagToolsDrawer()
	end, fastLootOn)
	lootBtn:SetPoint("LEFT", repBtn, "RIGHT", 6, 0)

	-- Row 2: Search & Scope Filter (with Item Autocomplete!)
	local filterCard = UI:CreateCard(p, pw, 34)
	filterCard:SetPoint("TOPLEFT", ctrlCard, "BOTTOMLEFT", 0, -6)

	local sLbl = UI:CreateLabel(filterCard, "Item suchen:", 0.76, 0.84, 0.94, "GameFontHighlightSmall")
	sLbl:SetPoint("LEFT", filterCard, "LEFT", 8, 0)

	local sBox
	sBox = UI:CreateInputBox(filterCard, 178, 22, function(selfBox)
		f.searchText = (selfBox and selfBox.GetText and selfBox:GetText()) or (sBox and sBox:GetText()) or ""
		PluribusHiveInventory:RefreshBagToolsDrawer()
	end)
	sBox:SetPoint("LEFT", sLbl, "RIGHT", 6, 0)
	sBox:SetText(f.searchText or "")
	if UI.EnhanceItemInput then
		UI:EnhanceItemInput(sBox, {
			onSelect = function(txt)
				f.searchText = txt or ""
				PluribusHiveInventory:RefreshBagToolsDrawer()
			end,
		})
	end

	local scopes = { { k = "ALL", l = "Alle", w = 48 }, { k = "BAGS", l = "Taschen", w = 64 }, { k = "BANK", l = "Bank", w = 50 } }
	local prevS = sBox
	for _, scDef in ipairs(scopes) do
		local sb = UI:CreateButton(filterCard, scDef.l, scDef.w, 20, function()
			f.filterScope = scDef.k
			PluribusHiveInventory:RefreshBagToolsDrawer()
		end, f.filterScope == scDef.k)
		sb:SetPoint("LEFT", prevS, "RIGHT", 5, 0)
		prevS = sb
	end

	-- Row 3: Left Character List (Self, Alts, Guild) + Right Item Grid/List
	local listH = math.max(160, ph - 114)
	local leftW = 166
	local rightW = math.max(300, pw - leftW - 8)
	local chars = self:GetInspectableCharacters()
	if not f.selectedChar and chars[1] then f.selectedChar = chars[1].name end

	local charScroll = UI:CreateScrollFrame(p, "PluribusBagDrawerCharsScroll", leftW, listH)
	charScroll:SetPoint("TOPLEFT", filterCard, "BOTTOMLEFT", 0, -6)
	local csc = charScroll.content
	local activeChar = chars[1]
	local cy = -2
	for _, ch in ipairs(chars) do
		if ch.name == f.selectedChar then activeChar = ch end
		local tag = (ch.group == "YOU" and "|cff4ade80[Du]|r ") or (ch.group == "ALT" and "|cff38bdf8[Alt]|r ") or "|cfffbbf24[G]|r "
		local cb = UI:CreateButton(csc, tag .. ch.name:sub(1, 13), leftW - 22, 24, function()
			f.selectedChar = ch.name
			PluribusHiveInventory:RefreshBagToolsDrawer()
		end, ch.name == f.selectedChar)
		cb:SetPoint("TOPLEFT", csc, "TOPLEFT", 2, cy)
		cy = cy - 27
	end
	csc:SetHeight(math.max(listH - 8, math.abs(cy) + 10))

	local itemScroll = UI:CreateScrollFrame(p, "PluribusBagDrawerItemsScroll", rightW, listH)
	itemScroll:SetPoint("TOPLEFT", charScroll, "TOPRIGHT", 8, 0)
	local isc = itemScroll.content
	local q = tostring(f.searchText or ""):lower():match("^%s*(.-)%s*$") or ""
	local iy = -2
	if q ~= "" then
		-- Global search across ALL alts & guild!
		local hits = self:SearchAll(q)
		for idx, it in ipairs(hits) do
			if idx > 80 then break end
			local row = UI:CreateListRow(isc, rightW - 24, 30, idx)
			row:SetPoint("TOPLEFT", isc, "TOPLEFT", 2, iy)
			local slot = UI:CreateItemSlot(row, 24, { itemID = it.itemID, name = it.name, link = it.link, quality = it.quality })
			slot:SetPoint("LEFT", row, "LEFT", 4, 0)
			local qCol = PluribusUtils:GetQualityColor(it.quality)
			local l1 = UI:CreateLabel(row, string.format("%s%s|r  |cff94a3b8(%s: %d Tasche / %d Bank)|r", qCol, it.name:sub(1, 22), it.owner, it.bags, it.bank), 1, 1, 1, "GameFontHighlightSmall")
			l1:SetPoint("LEFT", slot, "RIGHT", 6, 0)
			iy = iy - 32
		end
		if #hits == 0 then
			local em = UI:CreateLabel(isc, "Keine Treffer in Taschen oder Banken gefunden.", 0.72, 0.80, 0.90, "GameFontHighlightSmall")
			em:SetPoint("TOPLEFT", isc, "TOPLEFT", 8, -8)
		end
	elseif activeChar then
		local goldStr = PluribusUtils and PluribusUtils:FormatGold(activeChar.gold or 0) or "0c"
		local hdr = UI:CreateLabel(isc, string.format("|cffffffff%s|r (Lv%d) · Gold: |cfffbbf24%s|r", activeChar.name, activeChar.level or 60, goldStr), 1, 1, 1, "GameFontHighlightSmall")
		hdr:SetPoint("TOPLEFT", isc, "TOPLEFT", 6, -4)
		iy = -24
		local merged = {}
		if f.filterScope ~= "BANK" then
			for id, cnt in pairs(activeChar.bags or {}) do merged[id] = (merged[id] or 0) + cnt end
		end
		if f.filterScope ~= "BAGS" then
			for id, cnt in pairs(activeChar.bank or {}) do merged[id] = (merged[id] or 0) + cnt end
		end
		local items = {}
		for id, cnt in pairs(merged) do
			local nm, lnk, qual = PluribusUtils:GetItemInfo(id)
			table.insert(items, { itemID = id, count = cnt, name = nm or ("Item #" .. id), link = lnk, quality = qual or 1 })
		end
		table.sort(items, function(a, b)
			if a.quality ~= b.quality then return a.quality > b.quality end
			return a.name < b.name
		end)
		for idx, it in ipairs(items) do
			local row = UI:CreateListRow(isc, rightW - 24, 30, idx)
			row:SetPoint("TOPLEFT", isc, "TOPLEFT", 2, iy)
			local slot = UI:CreateItemSlot(row, 24, { itemID = it.itemID, name = it.name, link = it.link, quality = it.quality, count = it.count })
			slot:SetPoint("LEFT", row, "LEFT", 4, 0)
			local qCol = PluribusUtils:GetQualityColor(it.quality)
			local l1 = UI:CreateLabel(row, string.format("%s%s|r  |cff38bdf8x%d|r", qCol, it.name:sub(1, 28), it.count), 1, 1, 1, "GameFontHighlightSmall")
			l1:SetPoint("LEFT", slot, "RIGHT", 6, 0)
			iy = iy - 32
		end
	end
	isc:SetHeight(math.max(listH - 8, math.abs(iy) + 12))
end

-- ============================================================================
-- UNIFIED PLURIBUS RUCKSACK UI (100% Native Blizzard ContainerFrameItemButtonTemplate!)
-- Architectural guarantees for zero ADDON_ACTION_BLOCKED & full item interaction:
--   * Every slot is a native Blizzard ItemButton inheriting ContainerFrameItemButtonTemplate
--     inside a parent bag frame whose ID is set to the bag index (0..4), with slot:SetID(slot)
--     and slot:SetBagID(bag) (when supported by 1.15/1.60.1 ContainerFrameItemButtonMixin).
--   * NEVER replaces OnClick / OnDragStart / OnReceiveDrag / OnEnter / OnLeave or SplitStack.
--     Blizzard's own secure XML handlers execute UseContainerItem (use, equip, vendor sell,
--     bank/guild-bank deposit, mail/trade attach), PickupContainerItem (drag/move/drop),
--     ChatEdit_InsertLink (Shift-Click), Stack Split, and DressUpItemLink natively!
--   * NEVER writes custom keys or BackdropTemplate fields onto Blizzard's ItemButton; all
--     overlays (upgrade dot, custom trash badge) live in module-local registries parented to
--     a non-interactive overlay child frame.
--   * Suppresses Blizzard's native bag frames via a hidden parent frame (never calling
--     ContainerFrame:Hide() inside ContainerFrame_OnShow), eliminating UIPanel/ContainerFrame taint.
-- ============================================================================
local QUALITY_BORDER_RGB = {
	[0] = { 0.55, 0.55, 0.55 },
	[1] = { 0.48, 0.54, 0.64 },
	[2] = { 0.12, 0.88, 0.22 },
	[3] = { 0.18, 0.58, 1.00 },
	[4] = { 0.68, 0.28, 0.96 },
	[5] = { 1.00, 0.54, 0.12 },
}

local unifiedHiddenBagParent = nil
local unifiedSlotOverlays = {}
local unifiedSlotBorders = {}
local unifiedSlotRenderSig = setmetatable({}, { __mode = "k" })
local unifiedSlotPosKey = setmetatable({}, { __mode = "k" })

local function GetHiddenBagParent()
	if not unifiedHiddenBagParent then
		unifiedHiddenBagParent = CreateFrame("Frame", "PluribusHiddenNativeBagsHost", UIParent)
		unifiedHiddenBagParent:Hide()
	end
	return unifiedHiddenBagParent
end

local nativeBagOriginalParents = {}
local nativeBagReparented = {}

function PluribusHiveInventory:SyncNativeBagSuppression()
	if InCombatLockdown and InCombatLockdown() then
		self.pendingBagSuppressionSync = true
		return
	end
	local cfg = PluribusHive and PluribusHive:GetConfig()
	local suppress = cfg and cfg.replaceNativeBags == true
	-- CRITICAL: Never touch or reparent Blizzard's ContainerFrames unless the user explicitly enabled replaceNativeBags
	-- (or we are restoring frames that we previously reparented). Touching SetParent on native bags taints them!
	if not suppress and not next(nativeBagReparented) then
		return
	end
	local hiddenHost = suppress and GetHiddenBagParent() or nil
	local function ApplyParent(cf)
		if not cf or not cf.SetParent then return end
		if suppress then
			local curParent = cf.GetParent and cf:GetParent() or nil
			if curParent == hiddenHost then return end
			if not nativeBagOriginalParents[cf] and curParent then
				nativeBagOriginalParents[cf] = curParent
			end
			nativeBagReparented[cf] = true
			pcall(cf.SetParent, cf, hiddenHost)
		elseif nativeBagReparented[cf] then
			local targetParent = nativeBagOriginalParents[cf] or UIParent
			nativeBagReparented[cf] = nil
			pcall(cf.SetParent, cf, targetParent)
		end
	end
	ApplyParent(_G.ContainerFrameCombinedBags)
	local maxNative = _G.NUM_CONTAINER_FRAMES or 13
	for i = 1, maxNative do
		ApplyParent(_G["ContainerFrame" .. i])
	end
end

function PluribusHiveInventory:HideNativeContainers()
	self:SyncNativeBagSuppression()
end

function PluribusHiveInventory:SyncNativeBagHooks()
	self:SyncNativeBagSuppression()
	local cfg = PluribusHive and PluribusHive:GetConfig()
	if cfg and cfg.replaceNativeBags == true then
		self:ToggleUnifiedBagWindow(true)
	else
		if self.unifiedBagFrame and self.unifiedBagFrame:IsShown() and not (InCombatLockdown and InCombatLockdown()) then
			self.unifiedBagFrame:Hide()
		end
	end
end

local function GetOrCreateBagSlotButton(scrollContent, bag, slot)
	if not unifiedBagContainers[bag] then
		local bagWrap = CreateFrame("Frame", "PluribusUnifiedBagWrap" .. bag, scrollContent)
		bagWrap:SetAllPoints(scrollContent)
		bagWrap:SetID(bag)
		unifiedBagContainers[bag] = bagWrap
	end
	unifiedSlotButtons[bag] = unifiedSlotButtons[bag] or {}
	local btn = unifiedSlotButtons[bag][slot]
	if btn then return btn end

	if InCombatLockdown and InCombatLockdown() then
		return nil
	end

	local bagWrap = unifiedBagContainers[bag]
	local btnName = string.format("PluribusUnifiedBag_%d_Slot_%d", bag, slot)

	-- Use Blizzard's REAL native ItemButton + ContainerFrameItemButtonTemplate (zero taint, full native use/drag/sell/bank/mail!)
	local ok, created = pcall(CreateFrame, "ItemButton", btnName, bagWrap, "ContainerFrameItemButtonTemplate")
	if not ok or not created then
		ok, created = pcall(CreateFrame, "Button", btnName, bagWrap, "ContainerFrameItemButtonTemplate")
	end
	if not ok or not created then
		return nil
	end

	btn = created
	-- Use ONLY C-level Frame:SetID on parent (bag) and button (slot) — NEVER call btn:SetBagID(bag)
	-- because SetBagID writes a tainted Lua field `self.bagID` onto the ItemButton!
	btn:SetID(slot)
	btn:SetSize(37, 37)

	-- Separate mouse-disabled overlay frame so we NEVER write custom fields onto Blizzard's ItemButton
	local overlay = CreateFrame("Frame", nil, btn)
	overlay:SetAllPoints(btn)
	overlay:EnableMouse(false)
	unifiedSlotOverlays[btn] = overlay

	-- Uniform flat obsidian slot skinning (removes Blizzard's classic beveled quickslot border!)
	if _G.PluribusUIFramework and _G.PluribusUIFramework.SkinFlatItemSlot then
		_G.PluribusUIFramework:SkinFlatItemSlot(btn, overlay)
	end

	-- Subtle quality / custom-trash edge border (4 hairline textures on non-interactive overlay)
	local border = {}
	local top = overlay:CreateTexture(nil, "OVERLAY")
	top:SetPoint("TOPLEFT", overlay, "TOPLEFT", 0, 0)
	top:SetPoint("TOPRIGHT", overlay, "TOPRIGHT", 0, 0)
	top:SetHeight(2)
	local bot = overlay:CreateTexture(nil, "OVERLAY")
	bot:SetPoint("BOTTOMLEFT", overlay, "BOTTOMLEFT", 0, 0)
	bot:SetPoint("BOTTOMRIGHT", overlay, "BOTTOMRIGHT", 0, 0)
	bot:SetHeight(2)
	local lft = overlay:CreateTexture(nil, "OVERLAY")
	lft:SetPoint("TOPLEFT", overlay, "TOPLEFT", 0, 0)
	lft:SetPoint("BOTTOMLEFT", overlay, "BOTTOMLEFT", 0, 0)
	lft:SetWidth(2)
	local rgt = overlay:CreateTexture(nil, "OVERLAY")
	rgt:SetPoint("TOPRIGHT", overlay, "TOPRIGHT", 0, 0)
	rgt:SetPoint("BOTTOMRIGHT", overlay, "BOTTOMRIGHT", 0, 0)
	rgt:SetWidth(2)
	border.edges = { top, bot, lft, rgt }
	for _, tex in ipairs(border.edges) do
		if tex.SetColorTexture then
			tex:SetColorTexture(0.20, 0.27, 0.38, 0.85)
		else
			tex:SetTexture("Interface\\Buttons\\WHITE8X8")
			tex:SetVertexColor(0.20, 0.27, 0.38, 0.85)
		end
	end
	unifiedSlotBorders[btn] = border

	local dot = overlay:CreateTexture(nil, "OVERLAY")
	dot:SetSize(8, 8)
	dot:SetPoint("TOPLEFT", overlay, "TOPLEFT", 3, -3)
	if dot.SetColorTexture then
		dot:SetColorTexture(0.24, 0.94, 0.48, 1)
	else
		dot:SetTexture("Interface\\Buttons\\WHITE8X8")
		dot:SetVertexColor(0.24, 0.94, 0.48, 1)
	end
	dot:Hide()
	unifiedUpgDots[btn] = dot

	-- Custom Trash indicator badge (bottom-left orange T tag when marked as auto-sell trash)
	local trashTag = overlay:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	trashTag:SetPoint("BOTTOMLEFT", overlay, "BOTTOMLEFT", 3, 2)
	trashTag:SetText("|cfff97316T|r")
	trashTag:Hide()
	unifiedTrashBadges[btn] = trashTag

	-- Post-hook OnClick ONLY (NEVER SetScript!) to support Pluribus Market Alt+Click Selling (when AH open) or Alt+Click Custom Trash tagging
	if btn.HookScript then
		pcall(btn.HookScript, btn, "OnClick", function(selfBtn, mouseButton)
			if mouseButton == "LeftButton" and IsAltKeyDown and IsAltKeyDown() and not (CursorHasItem and CursorHasItem()) then
				local b = (selfBtn:GetParent() and selfBtn:GetParent():GetID()) or 0
				local s = selfBtn:GetID()
				if _G.AuctionFrame and _G.AuctionFrame:IsShown()
					and _G.PluribusMarket and _G.PluribusMarket.SelectBagItemByLocation then
					_G.PluribusMarket:SelectBagItemByLocation(b, s)
					return
				end
				local itemID = GetContainerSlotItem(b, s)
				if itemID then
					PluribusHiveInventory:ToggleCustomTrash(itemID)
				end
			end
		end)
	end

	unifiedSlotButtons[bag][slot] = btn
	return btn
end

local function SetSlotBorderColor(btn, r, g, b, a)
	local border = unifiedSlotBorders[btn]
	if not border or not border.edges then return end
	for _, tex in ipairs(border.edges) do
		if tex.SetColorTexture then
			tex:SetColorTexture(r, g, b, a or 0.95)
		else
			tex:SetVertexColor(r, g, b, a or 0.95)
		end
	end
end

local function UpdateSlotCooldown(btn, bag, slot)
	local btnName = btn.GetName and btn:GetName() or nil
	local cd = btn.Cooldown or (btnName and _G[btnName .. "Cooldown"]) or nil
	if not cd then return end
	local start, duration, enable = 0, 0, 0
	if C_Container and C_Container.GetContainerItemCooldown then
		start, duration, enable = C_Container.GetContainerItemCooldown(bag, slot)
	elseif GetContainerItemCooldown then
		start, duration, enable = GetContainerItemCooldown(bag, slot)
	end
	if CooldownFrame_Set then
		pcall(CooldownFrame_Set, cd, start or 0, duration or 0, enable == 1 or enable == true)
	elseif cd.SetCooldown then
		if (duration or 0) > 0 then
			cd:SetCooldown(start or 0, duration or 0)
		else
			cd:Hide()
		end
	end
end

function PluribusHiveInventory:EnsureUnifiedBagWindow()
	if self.unifiedBagFrame then return self.unifiedBagFrame end
	local UI = _G.PluribusUIFramework
	if not UI then return nil end
	local L = _G.PluribusL

	-- Build standalone window (NOT added to UISpecialFrames and skips BringToFront subtree level walks on secure slots!)
	local p = UI.palette
	local f = CreateFrame("Frame", "PluribusUnifiedBagFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	f:SetSize(492, 456)
	f:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -48, 96)
	f:SetFrameStrata("HIGH")
	f:SetClampedToScreen(true)
	f:EnableMouse(true)
	f:SetMovable(true)
	f._plbIgnoreStackLevel = true
	UI:ApplyBackdrop(f, p.bg[1], p.bg[2], p.bg[3], p.bg[4], p.border[1], p.border[2], p.border[3], p.border[4])

	local header = CreateFrame("Frame", nil, f, BackdropTemplateMixin and "BackdropTemplate" or nil)
	header:SetHeight(36)
	header:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -2)
	header:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -2)
	header:EnableMouse(true)
	header:RegisterForDrag("LeftButton")
	header:SetScript("OnDragStart", function()
		if InCombatLockdown and InCombatLockdown() then return end
		f:StartMoving()
	end)
	header:SetScript("OnDragStop", function()
		if InCombatLockdown and InCombatLockdown() then return end
		f:StopMovingOrSizing()
	end)
	UI:ApplyBackdrop(header, p.header[1], p.header[2], p.header[3], p.header[4], p.border[1], p.border[2], p.border[3], 0.55)

	local title = header:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("LEFT", header, "LEFT", 12, 0)
	title:SetText(UI.colors.primary .. (L and L:Get("TAB_BAGS") or "Taschen") .. " — Pluribus|r")

	local sub = header:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	sub:SetPoint("LEFT", title, "RIGHT", 10, -1)
	sub:SetTextColor(0.72, 0.80, 0.90, 1)
	sub:SetText("R: Benutzen · L: Ziehen · Alt+L: Trash")

	local closeBtn = UI:CreateButton(header, "X", 24, 22, function()
		if InCombatLockdown and InCombatLockdown() then
			UI:ShowNotification("Im Kampf gesperrt — schließt nach dem Kampf.", 2.0)
			return
		end
		f:Hide()
	end)
	closeBtn:SetPoint("RIGHT", header, "RIGHT", -6, 0)
	f.closeBtn = closeBtn

	local fbBtn = UI:CreateButton(header, "Bug / Idee", 72, 22, function()
		if UI and UI.OpenIssueReporter then
			UI:OpenIssueReporter("Pluribus Inventory", "issues")
		end
	end)
	fbBtn:SetPoint("RIGHT", closeBtn, "LEFT", -4, 0)
	f.feedbackBtn = fbBtn

	local searchBox = UI:CreateInputBox(f, 122, 22, function()
		PluribusHiveInventory:RefreshUnifiedBagWindow()
	end)
	searchBox:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -46)
	if UI.EnhanceItemInput then
		UI:EnhanceItemInput(searchBox, {
			onSelect = function() PluribusHiveInventory:RefreshUnifiedBagWindow() end,
		})
	end
	f.searchBox = searchBox

	local sortBtn = UI:CreateButton(f, "Sortieren", 68, 22, function()
		PluribusHiveInventory:SortPhysicalBags()
	end, true)
	sortBtn:SetPoint("LEFT", searchBox, "RIGHT", 4, 0)
	f.sortBtn = sortBtn

	local junkBtn = UI:CreateButton(f, "Trash verk.", 76, 22, function()
		PluribusHiveInventory:SellGrayTrash(false)
		PluribusHiveInventory:RefreshUnifiedBagWindow()
	end)
	junkBtn:SetPoint("LEFT", sortBtn, "RIGHT", 4, 0)

	local trashMgrBtn = UI:CreateButton(f, "Trash (0)", 70, 22, function()
		if GetCursorInfo then
			local kind, itemID = GetCursorInfo()
			if kind == "item" and itemID then
				PluribusHiveInventory:ToggleCustomTrash(itemID)
				if ClearCursor then pcall(ClearCursor) end
				return
			end
		end
		PluribusHiveInventory:ToggleTrashManagerWindow()
	end)
	trashMgrBtn:SetPoint("LEFT", junkBtn, "RIGHT", 4, 0)
	trashMgrBtn:SetScript("OnReceiveDrag", function()
		if GetCursorInfo then
			local kind, itemID = GetCursorInfo()
			if kind == "item" and itemID then
				PluribusHiveInventory:ToggleCustomTrash(itemID)
				if ClearCursor then pcall(ClearCursor) end
			end
		end
	end)
	f.trashMgrBtn = trashMgrBtn

	local altBtn = UI:CreateButton(f, "Tools", 44, 22, function()
		PluribusHiveInventory:ToggleBagToolsDrawer(nil, "ALL")
	end)
	altBtn:SetPoint("LEFT", trashMgrBtn, "RIGHT", 4, 0)

	local nativeBtn = UI:CreateButton(f, "Std", 38, 22, function()
		if InCombatLockdown and InCombatLockdown() then return end
		PluribusHive:SetConfig("replaceNativeBags", false)
		PluribusHiveInventory:SyncNativeBagSuppression()
		f:Hide()
		if _G.OpenAllBags then pcall(_G.OpenAllBags) end
	end)
	nativeBtn:SetPoint("LEFT", altBtn, "RIGHT", 4, 0)

	-- Category filter strip + Sorted/Original view toggle (works safely even during combat!)
	self.unifiedCategory = self.unifiedCategory or "ALL"
	local catDefs = {
		{ key = "ALL", label = "Alle", w = 46 },
		{ key = "EQUIP", label = "Ausr.", w = 54 },
		{ key = "CONSUMABLE", label = "Verbr.", w = 56 },
		{ key = "CRAFT", label = "Handw.", w = 62 },
		{ key = "QUEST", label = "Quest", w = 54 },
		{ key = "TRASH", label = "Trash", w = 52 },
	}
	f.catButtons = {}
	local prevCat = nil
	for _, cd in ipairs(catDefs) do
		local cb = UI:CreateButton(f, cd.label, cd.w, 20, function()
			PluribusHiveInventory.unifiedCategory = cd.key
			for k, b in pairs(f.catButtons or {}) do
				if b.SetActiveState then b:SetActiveState(k == cd.key) end
			end
			PluribusHiveInventory:RefreshUnifiedBagWindow()
		end, cd.key == self.unifiedCategory)
		if prevCat then
			cb:SetPoint("LEFT", prevCat, "RIGHT", 3, 0)
		else
			cb:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -74)
		end
		f.catButtons[cd.key] = cb
		prevCat = cb
	end

	local sortViewBtn = UI:CreateButton(f, self:IsBagSortedViewEnabled() and "Sortiert" or "Original", 72, 20, function()
		PluribusHiveInventory:SetBagSortedView(not PluribusHiveInventory:IsBagSortedViewEnabled())
	end, self:IsBagSortedViewEnabled())
	sortViewBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -74)
	f.sortViewBtn = sortViewBtn

	local scroll = UI:CreateScrollFrame(f, "PluribusUnifiedBagScroll", 464, 316)
	scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -100)
	f.scroll = scroll

	local footer = UI:CreateLabel(f, "", 0.85, 0.92, 0.98, "GameFontHighlightSmall")
	footer:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 12)
	f.footer = footer

	if UI.MakeResizable then
		UI:MakeResizable(f, {
			minWidth = 472,
			minHeight = 320,
			maxWidth = 960,
			maxHeight = 820,
			defaultWidth = 492,
			defaultHeight = 456,
			onResize = function(w, h, isFinal)
				if f.scroll then
					local sw = math.max(420, w - 28)
					local sh = math.max(180, h - 134)
					f.scroll:SetSize(sw, sh)
					if f.scroll.content then f.scroll.content:SetWidth(sw - 20) end
				end
				if isFinal and f:IsShown() then
					PluribusHiveInventory:RefreshUnifiedBagWindow()
				end
			end,
		})
	end

	f:Hide()
	self.unifiedBagFrame = f
	return f
end

function PluribusHiveInventory:EnsureTrashManagerWindow()
	if self.trashManagerFrame then return self.trashManagerFrame end
	local UI = _G.PluribusUIFramework
	if not UI then return nil end

	local tf = UI:CreateFrame("PluribusTrashManagerFrame", UIParent, 310, 340,
		"Trash-Liste (Auto-Verkauf)",
		"Item ablegen oder Alt+Klick in Tasche")
	tf:SetFrameStrata("DIALOG")
	tf:SetPoint("RIGHT", self.unifiedBagFrame or UIParent, "LEFT", -10, 0)

	local dropBtn = UI:CreateButton(tf, "Item hier ablegen -> als Trash markieren", 282, 24, function()
		if GetCursorInfo then
			local kind, itemID = GetCursorInfo()
			if kind == "item" and itemID then
				PluribusHiveInventory:ToggleCustomTrash(itemID)
				if ClearCursor then pcall(ClearCursor) end
			end
		end
	end, true)
	dropBtn:SetPoint("TOPLEFT", tf, "TOPLEFT", 14, -46)
	dropBtn:SetPoint("TOPRIGHT", tf, "TOPRIGHT", -14, -46)
	dropBtn:SetScript("OnReceiveDrag", function()
		if GetCursorInfo then
			local kind, itemID = GetCursorInfo()
			if kind == "item" and itemID then
				PluribusHiveInventory:ToggleCustomTrash(itemID)
				if ClearCursor then pcall(ClearCursor) end
			end
		end
	end)

	local scroll = UI:CreateScrollFrame(tf, "PluribusTrashManagerScroll", 282, 250)
	scroll:SetPoint("TOPLEFT", tf, "TOPLEFT", 14, -76)
	scroll:SetPoint("BOTTOMRIGHT", tf, "BOTTOMRIGHT", -24, 14)
	tf.scroll = scroll

	if UI.MakeResizable then
		UI:MakeResizable(tf, {
			storageKey = "PluribusTrashManagerFrame",
			minWidth = 250,
			minHeight = 190,
			maxWidth = 720,
			maxHeight = 760,
			defaultWidth = 310,
			defaultHeight = 340,
			onResize = function(_, _, isFinal)
				if isFinal and tf:IsShown() then
					PluribusHiveInventory:RefreshTrashManagerWindow()
				end
			end,
		})
	end

	tf:Hide()
	self.trashManagerFrame = tf
	return tf
end

function PluribusHiveInventory:RefreshTrashManagerWindow()
	local tf = self.trashManagerFrame
	if not tf or not tf:IsShown() then return end
	local UI = _G.PluribusUIFramework
	local c = tf.scroll.content
	UI:ClearContainer(c)

	local rowW = math.max(200, math.floor((tf:GetWidth() or 310) - 50))
	c:SetWidth(rowW + 4)
	local nameChars = math.max(16, math.floor((rowW - 76) / 6))
	local list = self:GetCustomTrashList()
	local y = -2
	if #list == 0 then
		local em = UI:CreateLabel(c, "Noch keine Items markiert.\nAlt+Klick auf ein Item in deiner Tasche oder ziehe es oben auf den Button.", 0.72, 0.80, 0.90, "GameFontHighlightSmall")
		em:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
		em:SetWidth(rowW - 4)
		c:SetHeight(120)
		return
	end

	for idx, it in ipairs(list) do
		local row = UI:CreateListRow(c, rowW, 32, idx)
		row:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y)

		local slot = UI:CreateItemSlot(row, 24, { itemID = it.itemID, name = it.name, link = it.link, quality = it.quality })
		slot:SetPoint("LEFT", row, "LEFT", 4, 0)

		local qCol = PluribusUtils:GetQualityColor(it.quality)
		local lbl = UI:CreateLabel(row, qCol .. (it.name or ("Item #" .. it.itemID)):sub(1, nameChars) .. "|r", 1, 1, 1, "GameFontHighlightSmall")
		lbl:SetPoint("LEFT", slot, "RIGHT", 6, 0)

		local rmBtn = UI:CreateButton(row, "X", 24, 20, function()
			PluribusHiveInventory:ToggleCustomTrash(it.itemID)
		end)
		rmBtn:SetPoint("RIGHT", row, "RIGHT", -4, 0)
		y = y - 34
	end
	c:SetHeight(math.max(180, math.abs(y) + 8))
end

function PluribusHiveInventory:ToggleTrashManagerWindow()
	local tf = self:EnsureTrashManagerWindow()
	if not tf then return end
	if tf:IsShown() then
		tf:Hide()
	else
		tf:ClearAllPoints()
		if self.unifiedBagFrame and self.unifiedBagFrame:IsShown() then
			tf:SetPoint("TOPRIGHT", self.unifiedBagFrame, "TOPLEFT", -8, 0)
		else
			tf:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
		end
		tf:Show()
		self:RefreshTrashManagerWindow()
	end
end

function PluribusHiveInventory:UpdateSingleBagSlotLock(bag, slot)
	if bag == nil or slot == nil then return false end
	local updated = false
	local bagBtn = unifiedSlotButtons[bag] and unifiedSlotButtons[bag][slot]
	if bagBtn and self.unifiedBagFrame and self.unifiedBagFrame:IsShown() then
		local _, _, _, _, isLocked = GetContainerSlotItem(bag, slot)
		if SetItemButtonDesaturated then
			pcall(SetItemButtonDesaturated, bagBtn, isLocked == true)
		end
		updated = true
	end
	if self.unifiedBankFrame and self.unifiedBankFrame:IsShown() and unifiedBankSlotButtons and unifiedBankSlotButtons[bag] and unifiedBankSlotButtons[bag][slot] then
		local bankBtn = unifiedBankSlotButtons[bag][slot]
		local _, _, _, _, isLocked = GetContainerSlotItem(bag, slot)
		if SetItemButtonDesaturated then
			pcall(SetItemButtonDesaturated, bankBtn, isLocked == true)
		end
		updated = true
	end
	return updated
end

function PluribusHiveInventory:RefreshVisibleBagCooldowns()
	if self.unifiedBagFrame and self.unifiedBagFrame:IsShown() then
		local maxBag = NUM_BAG_SLOTS or 4
		for bag = 0, maxBag do
			local rowBtns = unifiedSlotButtons[bag]
			if rowBtns then
				for slot, btn in pairs(rowBtns) do
					if btn and btn:IsShown() then
						UpdateSlotCooldown(btn, bag, slot)
					end
				end
			end
		end
	end
end

function PluribusHiveInventory:ScheduleUnifiedCooldownRefresh()
	if self._unifiedCdScheduled then return end
	if not (self.unifiedBagFrame and self.unifiedBagFrame:IsShown()) then return end
	self._unifiedCdScheduled = true
	local function RunCd()
		PluribusHiveInventory._unifiedCdScheduled = false
		PluribusHiveInventory:RefreshVisibleBagCooldowns()
	end
	if C_Timer and C_Timer.After then
		C_Timer.After(0.15, RunCd)
	else
		RunCd()
	end
end

function PluribusHiveInventory:ScheduleUnifiedBagRefresh(includeBank, delay)
	if includeBank then
		self._pendingBankRefresh = true
	end
	local bagShown = self.unifiedBagFrame and self.unifiedBagFrame:IsShown()
	local bankShown = includeBank and self.unifiedBankFrame and self.unifiedBankFrame:IsShown()
	if not bagShown and not bankShown then return end
	if self._unifiedRefreshScheduled then return end
	self._unifiedRefreshScheduled = true
	local function Run()
		PluribusHiveInventory._unifiedRefreshScheduled = false
		local doBank = PluribusHiveInventory._pendingBankRefresh
		PluribusHiveInventory._pendingBankRefresh = false
		if PluribusHiveInventory.unifiedBagFrame and PluribusHiveInventory.unifiedBagFrame:IsShown() then
			PluribusHiveInventory:RefreshUnifiedBagWindow()
		end
		if doBank and PluribusHiveInventory.unifiedBankFrame and PluribusHiveInventory.unifiedBankFrame:IsShown() then
			PluribusHiveInventory:RefreshUnifiedBankWindow()
		end
	end
	if C_Timer and C_Timer.After then
		C_Timer.After(delay ~= nil and delay or 0.04, Run)
	else
		Run()
	end
end

function PluribusHiveInventory:PrewarmUnifiedBagSlots()
	if self._prewarmStarted then return end
	local cfg = PluribusHive and PluribusHive:GetConfig()
	if not cfg or cfg.replaceNativeBags ~= true then return end
	if InCombatLockdown and InCombatLockdown() then return end
	if not (C_Timer and C_Timer.After) then return end
	self._prewarmStarted = true

	local f = self:EnsureUnifiedBagWindow()
	if not f or not f.scroll or not f.scroll.content then return end
	local c = f.scroll.content
	local queue = {}
	local maxBag = NUM_BAG_SLOTS or 4
	for bag = 0, maxBag do
		local slots = GetContainerSlots(bag)
		for slot = 1, slots do
			if not (unifiedSlotButtons[bag] and unifiedSlotButtons[bag][slot]) then
				table.insert(queue, { bag = bag, slot = slot })
			end
		end
	end
	if #queue == 0 then return end

	local cursor = 1
	local function Step()
		if InCombatLockdown and InCombatLockdown() then
			C_Timer.After(1.0, Step)
			return
		end
		local limit = math.min(#queue, cursor + 15)
		for i = cursor, limit do
			local it = queue[i]
			GetOrCreateBagSlotButton(c, it.bag, it.slot)
		end
		cursor = limit + 1
		if cursor <= #queue then
			C_Timer.After(0.08, Step)
		end
	end
	C_Timer.After(1.2, Step)
end

function PluribusHiveInventory:RefreshUnifiedBagWindow()
	local f = self.unifiedBagFrame
	if not f or not f:IsShown() then return end
	local c = f.scroll.content
	local inCombat = (InCombatLockdown and InCombatLockdown()) == true
	if inCombat then
		self.pendingUnifiedRefresh = true
	end

	local query = (f.searchBox and f.searchBox:GetText() or ""):lower():match("^%s*(.-)%s*$") or ""
	local activeCat = self.unifiedCategory or "ALL"
	local sortedView = self:IsBagSortedViewEnabled()
	if f.sortViewBtn then
		if f.sortViewBtn.SetText then f.sortViewBtn:SetText(sortedView and "Sortiert" or "Original") end
		if f.sortViewBtn.SetActiveState then f.sortViewBtn:SetActiveState(sortedView) end
	end

	local slotSize, gap = 37, 5
	local availW = (f.scroll and f.scroll.GetWidth and f.scroll:GetWidth() or 464) - 24
	local cols = math.max(8, math.floor((availW + gap) / (slotSize + gap)))
	local freeSlots, totalSlots, totalVal = 0, 0, 0
	local maxBag = NUM_BAG_SLOTS or 4
	local slotEntries = {}
	local gj = _G.PluribusGearAdvisor or _G.PluribusHiveGearJudge
	local gearRev = (gj and gj._gearRevision) or 0

	for bag = 0, maxBag do
		local slots = GetContainerSlots(bag)
		totalSlots = totalSlots + slots
		for slot = 1, slots do
			local btn = GetOrCreateBagSlotButton(c, bag, slot)
			local itemID, count, link, quality, isLocked, slotIcon = GetContainerSlotItem(bag, slot)

			if not itemID then
				freeSlots = freeSlots + 1
				table.insert(slotEntries, {
					bag = bag,
					slot = slot,
					btn = btn,
					itemID = nil,
					catOrder = 99,
					quality = -1,
					nameLower = "",
					count = 0,
					matches = (query == "" and activeCat == "ALL"),
				})
			else
				self._itemMetaCache = self._itemMetaCache or {}
				local meta = self._itemMetaCache[itemID]
				if not meta then
					local name, infoLink, infoQ, _, _, itemType, _, _, equipLoc, icon, sellPrice, classID = PluribusUtils:GetItemInfo(itemID)
					if name and name ~= "" then
						meta = {
							name = name,
							nameLower = name:lower(),
							link = infoLink,
							quality = infoQ,
							itemType = itemType,
							equipLoc = equipLoc,
							icon = icon,
							sellPrice = tonumber(sellPrice) or 0,
							classID = classID,
							cat = self:GetItemBagCategory(itemID, infoQ or 1, itemType, classID),
							catOrder = self:GetItemSortOrder(itemID, infoQ or 1, itemType, classID),
						}
						self._itemMetaCache[itemID] = meta
					else
						meta = {
							name = "Item #" .. itemID,
							nameLower = ("item #" .. itemID),
							link = nil,
							quality = 1,
							itemType = nil,
							equipLoc = nil,
							icon = nil,
							sellPrice = 0,
							classID = nil,
							cat = self:GetItemBagCategory(itemID, quality or 1, nil, nil),
							catOrder = self:GetItemSortOrder(itemID, quality or 1, nil, nil),
						}
					end
				end
				local itemIcon = slotIcon or meta.icon or PluribusUtils:GetItemIcon(itemID)
				local q = quality or meta.quality or 1
				local ah = _G.PluribusHiveAuction and _G.PluribusHiveAuction:GetPrice(itemID)
				local unitVal = (ah and ah.copper and ah.copper > 0) and ah.copper or meta.sellPrice
				totalVal = totalVal + unitVal * (count or 1)

				local isCustomTrash = self:IsCustomTrash(itemID)
				local isUpg = false
				local gearEval = false
				local isEquippableSlot = meta.equipLoc and meta.equipLoc ~= "" and meta.equipLoc ~= "INVTYPE_BAG"
				local evalLink = link or meta.link
				if isEquippableSlot and gj and gj.EvaluateItem and evalLink then
					if self._gearEvalCacheRev ~= gearRev then
						self._gearEvalCache = {}
						self._gearEvalCacheRev = gearRev
					end
					self._gearEvalCache = self._gearEvalCache or {}
					local cachedEv = self._gearEvalCache[evalLink]
					if cachedEv == nil then
						local ev = gj:EvaluateItem(evalLink)
						cachedEv = ev or false
						self._gearEvalCache[evalLink] = cachedEv
					end
					if cachedEv then
						gearEval = cachedEv
						if cachedEv.isUpgrade then isUpg = true end
					end
				end

				local catMatch = (activeCat == "ALL") or (meta.cat == activeCat)
				local matches = catMatch and ((query == "") or meta.nameLower:find(query, 1, true) ~= nil)

				slotEntries[#slotEntries + 1] = {
					bag = bag,
					slot = slot,
					btn = btn,
					itemID = itemID,
					link = evalLink,
					count = count or 1,
					isLocked = isLocked == true,
					itemIcon = itemIcon,
					quality = q,
					nameLower = meta.nameLower,
					catOrder = meta.catOrder,
					isCustomTrash = isCustomTrash,
					isUpg = isUpg,
					gearEval = gearEval,
					matches = matches,
				}
			end
		end

		-- Hide any previously allocated slot buttons beyond current bag's slot count (out of combat only)
		if not inCombat and unifiedSlotButtons[bag] then
			for s, b in pairs(unifiedSlotButtons[bag]) do
				if s > slots and b then
					b:Hide()
					unifiedSlotRenderSig[b] = nil
					unifiedSlotPosKey[b] = nil
				end
			end
		end
	end

	-- Display bags sorted by Category -> Quality -> Name (with matching filtered items first & empty slots last!)
	if sortedView and not inCombat then
		table.sort(slotEntries, function(a, b)
			local aHas = a.itemID ~= nil
			local bHas = b.itemID ~= nil
			if aHas ~= bHas then return aHas end
			if not aHas then
				if a.bag ~= b.bag then return a.bag < b.bag end
				return a.slot < b.slot
			end
			if (activeCat ~= "ALL" or query ~= "") and (a.matches ~= b.matches) then
				return a.matches
			end
			if a.catOrder ~= b.catOrder then return a.catOrder < b.catOrder end
			if a.quality ~= b.quality then return a.quality > b.quality end
			if a.nameLower ~= b.nameLower then return a.nameLower < b.nameLower end
			if a.count ~= b.count then return a.count > b.count end
			if a.bag ~= b.bag then return a.bag < b.bag end
			return a.slot < b.slot
		end)
	end

	local emptyAlphaKey = (query == "" and activeCat == "ALL") and "1" or "0"
	for idx, entry in ipairs(slotEntries) do
		local btn = entry.btn
		if btn then
			if not inCombat then
				local col = (idx - 1) % cols
				local row = math.floor((idx - 1) / cols)
				local posKey = col .. ":" .. row
				if unifiedSlotPosKey[btn] ~= posKey or not btn:IsShown() then
					unifiedSlotPosKey[btn] = posKey
					btn:ClearAllPoints()
					btn:SetPoint("TOPLEFT", c, "TOPLEFT", 4 + col * (slotSize + gap), -4 - row * (slotSize + gap))
					btn:Show()
				end
			end

			if entry.itemID then
				local sig = tostring(entry.itemID) .. "|" .. tostring(entry.count or 1) .. "|" .. (entry.isLocked and "1" or "0")
					.. "|" .. tostring(entry.quality or 1) .. "|" .. (entry.isCustomTrash and "1" or "0")
					.. "|" .. (entry.isUpg and "1" or "0") .. "|" .. (entry.matches and "1" or "0")
					.. "|" .. tostring(gearRev) .. "|" .. tostring(entry.itemIcon or "")
				if unifiedSlotRenderSig[btn] ~= sig then
					unifiedSlotRenderSig[btn] = sig
					ApplySlotIconTexture(btn, entry.itemIcon)
					if SetItemButtonCount then
						pcall(SetItemButtonCount, btn, entry.count or 1)
					end
					if SetItemButtonDesaturated then
						pcall(SetItemButtonDesaturated, btn, entry.isLocked == true)
					end
					local qc = QUALITY_BORDER_RGB[entry.quality] or QUALITY_BORDER_RGB[1]
					if entry.isCustomTrash then
						SetSlotBorderColor(btn, 0.96, 0.38, 0.14, 0.98)
					else
						SetSlotBorderColor(btn, qc[1], qc[2], qc[3], 0.95)
					end
					if unifiedTrashBadges[btn] then
						unifiedTrashBadges[btn]:SetShown(entry.isCustomTrash == true)
					end
					local arrowShown = false
					if gj and gj.UpdateItemArrowBadge then
						local okA, resA = pcall(gj.UpdateItemArrowBadge, gj, btn, entry.link, entry.gearEval)
						if okA and resA then arrowShown = true end
					end
					if unifiedUpgDots[btn] then
						unifiedUpgDots[btn]:SetShown((not arrowShown) and (entry.isUpg == true))
					end
					btn:SetAlpha(entry.matches and 1.0 or 0.16)
					UpdateSlotCooldown(btn, entry.bag, entry.slot)
				end
			else
				-- Empty real bag slot (droppable for dragging items into empty slots!)
				local sig = "EMPTY|" .. emptyAlphaKey
				if unifiedSlotRenderSig[btn] ~= sig then
					unifiedSlotRenderSig[btn] = sig
					ApplySlotIconTexture(btn, nil)
					if SetItemButtonCount then
						pcall(SetItemButtonCount, btn, 0)
					end
					if SetItemButtonDesaturated then
						pcall(SetItemButtonDesaturated, btn, false)
					end
					SetSlotBorderColor(btn, 0.20, 0.27, 0.38, 0.72)
					if gj and gj.UpdateItemArrowBadge then
						pcall(gj.UpdateItemArrowBadge, gj, btn, nil, false)
					end
					if unifiedUpgDots[btn] then
						unifiedUpgDots[btn]:Hide()
					end
					if unifiedTrashBadges[btn] then
						unifiedTrashBadges[btn]:Hide()
					end
					btn:SetAlpha((query == "" and activeCat == "ALL") and 0.85 or 0.14)
					UpdateSlotCooldown(btn, entry.bag, entry.slot)
				end
			end
		end
	end

	if not inCombat then
		local totalRows = math.max(1, math.ceil(math.max(1, #slotEntries) / cols))
		c:SetHeight(math.max(284, totalRows * (slotSize + gap) + 12))
	end
	if f.trashMgrBtn and f.trashMgrBtn.SetText then
		f.trashMgrBtn:SetText(string.format("Trash (%d)", self:GetCustomTrashCount()))
	end
	local gold = GetMoney and GetMoney() or 0
	local nowT = (GetTime and GetTime()) or 0
	if self._cachedDurPct == nil or (nowT - (self._cachedDurAt or 0)) > 2.5 then
		self._cachedDurPct = self:GetAverageDurabilityPct()
		self._cachedDurAt = nowT
	end
	local dur = self._cachedDurPct or 100
	local durCol = (dur >= 70 and "|cff4ade80") or (dur >= 35 and "|cfffbbf24") or "|cfff87171"
	f.footer:SetText(string.format("|cfffbbf24%s|r · |cff38bdf8%d/%d frei|r · Wert: |cff4ade80%s|r · Haltb.: %s%d%%|r",
		PluribusUtils:FormatGold(gold), freeSlots, totalSlots, PluribusUtils:FormatGold(totalVal), durCol, dur))
end

function PluribusHiveInventory:ToggleUnifiedBagWindow(forceOpen)
	if InCombatLockdown and InCombatLockdown() then
		return
	end
	local f = self:EnsureUnifiedBagWindow()
	if not f then return end
	local shouldShow = (forceOpen ~= nil) and forceOpen or (not f:IsShown())
	if shouldShow then
		self:HideNativeContainers()
		f:Show()
		self:RefreshUnifiedBagWindow()
	else
		f:Hide()
	end
end

-- ============================================================================
-- UNIFIED PERSONAL BANK & GUILD BANK UI (Identical Flat Obsidian Bag UI!)
-- ============================================================================
-- Native Blizzard BankFrame & GuildBankFrame suppression helper:
-- NEVER calls :Hide() on BankFrame/GuildBankFrame (which immediately disconnects the server bank session!).
-- Instead moves the native frame offscreen with alpha 0 & scale 0.001 so IsShown() stays true and the
-- server session remains 100% live, restoring original position/scale/alpha cleanly when switching to "Std".
local nativeFrameSavedState = {}
local function SuppressOffscreenNativeFrame(frame, suppress)
	if not frame then return end
	if InCombatLockdown and InCombatLockdown() then return end
	if suppress then
		if not nativeFrameSavedState[frame] then
			local pt, rel, relPt, x, y = nil, nil, nil, nil, nil
			if frame.GetPoint then
				pt, rel, relPt, x, y = frame:GetPoint(1)
			end
			nativeFrameSavedState[frame] = {
				alpha = (frame.GetAlpha and frame:GetAlpha()) or 1,
				scale = (frame.GetScale and frame:GetScale()) or 1,
				pt = pt, rel = rel, relPt = relPt, x = x, y = y,
			}
		end
		pcall(frame.SetAlpha, frame, 0)
		pcall(frame.SetScale, frame, 0.001)
		pcall(frame.EnableMouse, frame, false)
		pcall(frame.ClearAllPoints, frame)
		pcall(frame.SetPoint, frame, "TOPLEFT", UIParent, "BOTTOMRIGHT", 2400, -2400)
	else
		local st = nativeFrameSavedState[frame]
		if st then
			pcall(frame.SetAlpha, frame, st.alpha or 1)
			pcall(frame.SetScale, frame, st.scale or 1)
			pcall(frame.EnableMouse, frame, true)
			pcall(frame.ClearAllPoints, frame)
			if st.pt then
				pcall(frame.SetPoint, frame, st.pt, st.rel or UIParent, st.relPt or st.pt, st.x or 0, st.y or 0)
			else
				pcall(frame.SetPoint, frame, "TOPLEFT", UIParent, "TOPLEFT", 20, -110)
			end
			nativeFrameSavedState[frame] = nil
		end
	end
end

function PluribusHiveInventory:IsUnifiedUIEnabled()
	local cfg = _G.PluribusHive and _G.PluribusHive:GetConfig()
	return cfg and cfg.replaceNativeBags == true or false
end

function PluribusHiveInventory:IsUnifiedGuildBankActive()
	return self.guildBankOpen == true and self:IsUnifiedUIEnabled() and self.unifiedGuildBankFrame and self.unifiedGuildBankFrame:IsShown() == true
end

-- Module-local slot registries for Unified Bank (zero fields written onto Blizzard secure ItemButtons!)
local unifiedBankContainers = {}
local unifiedBankSlotButtons = {}
local unifiedBankSlotOverlays = {}
local unifiedBankSlotBorders = {}
local unifiedBankUpgDots = {}

local function SetBankSlotBorderColor(btn, r, g, b, a)
	local border = unifiedBankSlotBorders[btn]
	if not border or not border.edges then return end
	for _, tex in ipairs(border.edges) do
		if tex.SetColorTexture then
			tex:SetColorTexture(r, g, b, a or 0.95)
		else
			tex:SetTexture("Interface\\Buttons\\WHITE8X8")
			tex:SetVertexColor(r, g, b, a or 0.95)
		end
	end
end

local function GetOrCreateBankSlotButton(scrollContent, bag, slot)
	local bankContainerId = BANK_CONTAINER or -1
	if not unifiedBankContainers[bag] then
		local wrap = CreateFrame("Frame", "PluribusUnifiedBankWrap_" .. tostring(bag), scrollContent)
		wrap:SetAllPoints(scrollContent)
		wrap:SetID(bag)
		unifiedBankContainers[bag] = wrap
	end
	unifiedBankSlotButtons[bag] = unifiedBankSlotButtons[bag] or {}
	local btn = unifiedBankSlotButtons[bag][slot]
	if btn then return btn end

	if InCombatLockdown and InCombatLockdown() then
		return nil
	end

	local wrap = unifiedBankContainers[bag]
	local btnName = string.format("PluribusUnifiedBank_%s_Slot_%d", tostring(bag):gsub("%-", "M"), slot)
	local template = (bag == bankContainerId) and "BankItemButtonGenericTemplate" or "ContainerFrameItemButtonTemplate"

	local ok, created = pcall(CreateFrame, "ItemButton", btnName, wrap, template)
	if not ok or not created then
		ok, created = pcall(CreateFrame, "Button", btnName, wrap, template)
	end
	if not ok or not created then
		ok, created = pcall(CreateFrame, "Button", btnName, wrap, "ContainerFrameItemButtonTemplate")
	end
	if not ok or not created then
		return nil
	end

	btn = created
	btn:SetID(slot)
	btn:SetSize(37, 37)

	local overlay = CreateFrame("Frame", nil, btn)
	overlay:SetAllPoints(btn)
	overlay:EnableMouse(false)
	unifiedBankSlotOverlays[btn] = overlay

	if _G.PluribusUIFramework and _G.PluribusUIFramework.SkinFlatItemSlot then
		_G.PluribusUIFramework:SkinFlatItemSlot(btn, overlay)
	end

	local border = {}
	local top = overlay:CreateTexture(nil, "OVERLAY")
	top:SetPoint("TOPLEFT", overlay, "TOPLEFT", 0, 0)
	top:SetPoint("TOPRIGHT", overlay, "TOPRIGHT", 0, 0)
	top:SetHeight(2)
	local bot = overlay:CreateTexture(nil, "OVERLAY")
	bot:SetPoint("BOTTOMLEFT", overlay, "BOTTOMLEFT", 0, 0)
	bot:SetPoint("BOTTOMRIGHT", overlay, "BOTTOMRIGHT", 0, 0)
	bot:SetHeight(2)
	local lft = overlay:CreateTexture(nil, "OVERLAY")
	lft:SetPoint("TOPLEFT", overlay, "TOPLEFT", 0, 0)
	lft:SetPoint("BOTTOMLEFT", overlay, "BOTTOMLEFT", 0, 0)
	lft:SetWidth(2)
	local rgt = overlay:CreateTexture(nil, "OVERLAY")
	rgt:SetPoint("TOPRIGHT", overlay, "TOPRIGHT", 0, 0)
	rgt:SetPoint("BOTTOMRIGHT", overlay, "BOTTOMRIGHT", 0, 0)
	rgt:SetWidth(2)
	border.edges = { top, bot, lft, rgt }
	unifiedBankSlotBorders[btn] = border
	SetBankSlotBorderColor(btn, 0.20, 0.27, 0.38, 0.85)

	local dot = overlay:CreateTexture(nil, "OVERLAY")
	dot:SetSize(8, 8)
	dot:SetPoint("TOPLEFT", overlay, "TOPLEFT", 3, -3)
	if dot.SetColorTexture then
		dot:SetColorTexture(0.24, 0.94, 0.48, 1)
	else
		dot:SetTexture("Interface\\Buttons\\WHITE8X8")
		dot:SetVertexColor(0.24, 0.94, 0.48, 1)
	end
	dot:Hide()
	unifiedBankUpgDots[btn] = dot

	unifiedBankSlotButtons[bag][slot] = btn
	return btn
end

function PluribusHiveInventory:EnsureUnifiedBankWindow()
	if self.unifiedBankFrame then return self.unifiedBankFrame end
	local UI = _G.PluribusUIFramework
	if not UI then return nil end
	local p = UI.palette

	local f = CreateFrame("Frame", "PluribusUnifiedBankFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	f:SetSize(492, 492)
	f:SetPoint("CENTER", UIParent, "CENTER", -220, 20)
	f:SetFrameStrata("HIGH")
	f:SetClampedToScreen(true)
	f:EnableMouse(true)
	f:SetMovable(true)
	f._plbIgnoreStackLevel = true
	UI:ApplyBackdrop(f, p.bg[1], p.bg[2], p.bg[3], p.bg[4], p.border[1], p.border[2], p.border[3], p.border[4])

	local accentLine = f:CreateTexture(nil, "OVERLAY")
	accentLine:SetHeight(2)
	accentLine:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
	accentLine:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -1)
	if accentLine.SetColorTexture then
		accentLine:SetColorTexture(p.accent[1], p.accent[2], p.accent[3], 1)
	else
		accentLine:SetTexture("Interface\\Buttons\\WHITE8X8")
		accentLine:SetVertexColor(p.accent[1], p.accent[2], p.accent[3], 1)
	end

	local header = CreateFrame("Frame", nil, f, BackdropTemplateMixin and "BackdropTemplate" or nil)
	header:SetHeight(36)
	header:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -3)
	header:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -3)
	header:EnableMouse(true)
	header:RegisterForDrag("LeftButton")
	header:SetScript("OnDragStart", function()
		if InCombatLockdown and InCombatLockdown() then return end
		f:StartMoving()
	end)
	header:SetScript("OnDragStop", function()
		if InCombatLockdown and InCombatLockdown() then return end
		f:StopMovingOrSizing()
	end)
	UI:ApplyBackdrop(header, p.header[1], p.header[2], p.header[3], p.header[4], p.border[1], p.border[2], p.border[3], 0.55)

	local title = header:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("LEFT", header, "LEFT", 12, 0)
	title:SetText(UI.colors.primary .. "Bank — Pluribus|r")

	local sub = header:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	sub:SetPoint("LEFT", title, "RIGHT", 10, -1)
	sub:SetTextColor(0.72, 0.80, 0.90, 1)
	sub:SetText("R: Entnehmen · L: Ziehen")

	local closeBtn = UI:CreateButton(header, "X", 24, 22, function()
		if CloseBankFrame then pcall(CloseBankFrame) end
		f:Hide()
	end)
	closeBtn:SetPoint("RIGHT", header, "RIGHT", -6, 0)

	local searchBox = UI:CreateInputBox(f, 136, 22, function()
		PluribusHiveInventory:RefreshUnifiedBankWindow()
	end)
	searchBox:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -46)
	if UI.EnhanceItemInput then
		UI:EnhanceItemInput(searchBox, {
			onSelect = function() PluribusHiveInventory:RefreshUnifiedBankWindow() end,
		})
	end
	f.searchBox = searchBox

	local sortBtn = UI:CreateButton(f, "Sortieren", 68, 22, function()
		PluribusHiveInventory:SortPhysicalBank()
	end, true)
	sortBtn:SetPoint("LEFT", searchBox, "RIGHT", 4, 0)

	local buySlotBtn = UI:CreateButton(f, "+ Fach", 112, 22, function()
		if PurchaseSlot then
			pcall(PurchaseSlot)
			if C_Timer and C_Timer.After then
				C_Timer.After(0.25, function()
					PluribusHiveInventory:ScanBank()
					PluribusHiveInventory:RefreshUnifiedBankWindow()
				end)
			end
		end
	end)
	buySlotBtn:SetPoint("LEFT", sortBtn, "RIGHT", 4, 0)
	f.buySlotBtn = buySlotBtn

	local altBtn = UI:CreateButton(f, "Tools", 48, 22, function()
		PluribusHiveInventory:ToggleBagToolsDrawer(nil, "BANK")
	end)
	altBtn:SetPoint("LEFT", buySlotBtn, "RIGHT", 4, 0)

	local stdBtn = UI:CreateButton(f, "Std", 38, 22, function()
		if InCombatLockdown and InCombatLockdown() then return end
		PluribusHive:SetConfig("replaceNativeBags", false)
		PluribusHiveInventory:SyncNativeBagSuppression()
		SuppressOffscreenNativeFrame(_G.BankFrame, false)
		f:Hide()
	end)
	stdBtn:SetPoint("LEFT", altBtn, "RIGHT", 4, 0)

	self.unifiedBankCategory = self.unifiedBankCategory or "ALL"
	local catDefs = {
		{ key = "ALL", label = "Alle", w = 46 },
		{ key = "EQUIP", label = "Ausr.", w = 54 },
		{ key = "CONSUMABLE", label = "Verbr.", w = 56 },
		{ key = "CRAFT", label = "Handw.", w = 62 },
		{ key = "QUEST", label = "Quest", w = 54 },
		{ key = "TRASH", label = "Trash", w = 52 },
	}
	f.catButtons = {}
	local prevCat = nil
	for _, cd in ipairs(catDefs) do
		local cb = UI:CreateButton(f, cd.label, cd.w, 20, function()
			PluribusHiveInventory.unifiedBankCategory = cd.key
			for k, b in pairs(f.catButtons or {}) do
				if b.SetActiveState then b:SetActiveState(k == cd.key) end
			end
			PluribusHiveInventory:RefreshUnifiedBankWindow()
		end, cd.key == self.unifiedBankCategory)
		if prevCat then
			cb:SetPoint("LEFT", prevCat, "RIGHT", 3, 0)
		else
			cb:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -74)
		end
		f.catButtons[cd.key] = cb
		prevCat = cb
	end

	local sortViewBtn = UI:CreateButton(f, self:IsBagSortedViewEnabled() and "Sortiert" or "Original", 72, 20, function()
		PluribusHiveInventory:SetBagSortedView(not PluribusHiveInventory:IsBagSortedViewEnabled())
		PluribusHiveInventory:RefreshUnifiedBankWindow()
	end, self:IsBagSortedViewEnabled())
	sortViewBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -74)
	f.sortViewBtn = sortViewBtn

	local bagInfoLbl = UI:CreateLabel(f, "", 0.72, 0.82, 0.94, "GameFontHighlightSmall")
	bagInfoLbl:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -98)
	f.bagInfoLbl = bagInfoLbl

	local scroll = UI:CreateScrollFrame(f, "PluribusUnifiedBankScroll", 464, 336)
	scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -116)
	f.scroll = scroll

	local footer = UI:CreateLabel(f, "", 0.85, 0.92, 0.98, "GameFontHighlightSmall")
	footer:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 12)
	f.footer = footer

	if UI.MakeResizable then
		UI:MakeResizable(f, {
			minWidth = 472,
			minHeight = 340,
			maxWidth = 960,
			maxHeight = 840,
			defaultWidth = 492,
			defaultHeight = 492,
			onResize = function(w, h, isFinal)
				if f.scroll then
					local sw = math.max(420, w - 28)
					local sh = math.max(180, h - 150)
					f.scroll:SetSize(sw, sh)
					if f.scroll.content then f.scroll.content:SetWidth(sw - 20) end
				end
				if isFinal and f:IsShown() then
					PluribusHiveInventory:RefreshUnifiedBankWindow()
				end
			end,
		})
	end

	f:Hide()
	self.unifiedBankFrame = f
	return f
end

function PluribusHiveInventory:RefreshUnifiedBankWindow()
	local f = self.unifiedBankFrame
	if not f or not f:IsShown() then return end
	local c = f.scroll.content
	local inCombat = (InCombatLockdown and InCombatLockdown()) == true

	local query = (f.searchBox and f.searchBox:GetText() or ""):lower():match("^%s*(.-)%s*$") or ""
	local activeCat = self.unifiedBankCategory or "ALL"
	local sortedView = self:IsBagSortedViewEnabled()
	if f.sortViewBtn then
		if f.sortViewBtn.SetText then f.sortViewBtn:SetText(sortedView and "Sortiert" or "Original") end
		if f.sortViewBtn.SetActiveState then f.sortViewBtn:SetActiveState(sortedView) end
	end

	-- Update bank bag slot purchase button
	local numSlotsBought, isFull = 0, true
	if GetNumBankSlots then
		numSlotsBought, isFull = GetNumBankSlots()
	end
	if f.buySlotBtn then
		if isFull then
			f.buySlotBtn:SetText("Alle Fächer")
			f.buySlotBtn:SetAlpha(0.55)
		else
			local cost = GetBankSlotCost and GetBankSlotCost(numSlotsBought) or 0
			f.buySlotBtn:SetText("+ Fach (" .. PluribusUtils:FormatGold(cost) .. ")")
			f.buySlotBtn:SetAlpha(1.0)
		end
	end

	local slotSize, gap = 37, 5
	local availW = (f.scroll and f.scroll.GetWidth and f.scroll:GetWidth() or 464) - 24
	local cols = math.max(8, math.floor((availW + gap) / (slotSize + gap)))
	local freeSlots, totalSlots, totalVal = 0, 0, 0
	local slotEntries = {}
	local bankContainerId = BANK_CONTAINER or -1
	local bagList = { bankContainerId }
	local firstBankBag = (NUM_BAG_SLOTS or 4) + 1
	local lastBankBag = firstBankBag + (NUM_BANKBAGSLOTS or 6) - 1
	local equippedBankBags = 0
	for bag = firstBankBag, lastBankBag do
		local bSlots = GetContainerSlots(bag)
		if bSlots > 0 then equippedBankBags = equippedBankBags + 1 end
		table.insert(bagList, bag)
	end

	local gj = _G.PluribusGearAdvisor or _G.PluribusHiveGearJudge
	for _, bag in ipairs(bagList) do
		local slots = GetContainerSlots(bag)
		totalSlots = totalSlots + slots
		for slot = 1, slots do
			local btn = GetOrCreateBankSlotButton(c, bag, slot)
			local itemID, count, link, quality, isLocked, slotIcon = GetContainerSlotItem(bag, slot)

			if not itemID then
				freeSlots = freeSlots + 1
				table.insert(slotEntries, {
					bag = bag, slot = slot, btn = btn, itemID = nil,
					catOrder = 99, quality = -1, nameLower = "", count = 0,
					matches = (query == "" and activeCat == "ALL"),
				})
			else
				local name, infoLink, infoQ, _, _, itemType, _, _, equipLoc, icon, sellPrice, classID = PluribusUtils:GetItemInfo(itemID)
				local dName = name or ("Item #" .. itemID)
				local itemIcon = slotIcon or icon or PluribusUtils:GetItemIcon(itemID)
				local q = quality or infoQ or 1
				local ah = _G.PluribusHiveAuction and _G.PluribusHiveAuction:GetPrice(itemID)
				local unitVal = (ah and ah.copper and ah.copper > 0) and ah.copper or (tonumber(sellPrice) or 0)
				totalVal = totalVal + unitVal * (count or 1)

				local isUpg = false
				local gearEval = false
				local isEquippableSlot = equipLoc and equipLoc ~= "" and equipLoc ~= "INVTYPE_BAG"
				if isEquippableSlot and gj and gj.EvaluateItem and (link or infoLink) then
					local ev = gj:EvaluateItem(link or infoLink)
					if ev then
						gearEval = ev
						if ev.isUpgrade then isUpg = true end
					end
				end

				local itemCat = self:GetItemBagCategory(itemID, q, itemType, classID)
				local catMatch = (activeCat == "ALL") or (itemCat == activeCat)
				local matches = catMatch and ((query == "") or dName:lower():find(query, 1, true) ~= nil)

				table.insert(slotEntries, {
					bag = bag, slot = slot, btn = btn, itemID = itemID, link = link or infoLink,
					count = count or 1, isLocked = isLocked == true,
					itemIcon = itemIcon, quality = q, nameLower = dName:lower(),
					catOrder = self:GetItemSortOrder(itemID, q, itemType, classID),
					isUpg = isUpg, gearEval = gearEval, matches = matches,
				})
			end
		end

		if not inCombat and unifiedBankSlotButtons[bag] then
			for s, b in pairs(unifiedBankSlotButtons[bag]) do
				if s > slots and b then b:Hide() end
			end
		end
	end

	if sortedView and not inCombat then
		table.sort(slotEntries, function(a, b)
			local aHas = a.itemID ~= nil
			local bHas = b.itemID ~= nil
			if aHas ~= bHas then return aHas end
			if not aHas then
				if a.bag ~= b.bag then return a.bag < b.bag end
				return a.slot < b.slot
			end
			if (activeCat ~= "ALL" or query ~= "") and (a.matches ~= b.matches) then
				return a.matches
			end
			if a.catOrder ~= b.catOrder then return a.catOrder < b.catOrder end
			if a.quality ~= b.quality then return a.quality > b.quality end
			if a.nameLower ~= b.nameLower then return a.nameLower < b.nameLower end
			if a.count ~= b.count then return a.count > b.count end
			if a.bag ~= b.bag then return a.bag < b.bag end
			return a.slot < b.slot
		end)
	end

	for idx, entry in ipairs(slotEntries) do
		local btn = entry.btn
		if btn then
			if not inCombat then
				local col = (idx - 1) % cols
				local row = math.floor((idx - 1) / cols)
				btn:ClearAllPoints()
				btn:SetPoint("TOPLEFT", c, "TOPLEFT", 4 + col * (slotSize + gap), -4 - row * (slotSize + gap))
				btn:Show()
			end

			if entry.itemID then
				ApplySlotIconTexture(btn, entry.itemIcon)
				if SetItemButtonCount then pcall(SetItemButtonCount, btn, entry.count or 1) end
				if SetItemButtonDesaturated then pcall(SetItemButtonDesaturated, btn, entry.isLocked == true) end
				local qc = QUALITY_BORDER_RGB[entry.quality] or QUALITY_BORDER_RGB[1]
				SetBankSlotBorderColor(btn, qc[1], qc[2], qc[3], 0.95)
				local arrowShown = false
				if gj and gj.UpdateItemArrowBadge then
					local okA, resA = pcall(gj.UpdateItemArrowBadge, gj, btn, entry.link, entry.gearEval)
					if okA and resA then arrowShown = true end
				end
				if unifiedBankUpgDots[btn] then unifiedBankUpgDots[btn]:SetShown((not arrowShown) and (entry.isUpg == true)) end
				btn:SetAlpha(entry.matches and 1.0 or 0.16)
			else
				ApplySlotIconTexture(btn, nil)
				if SetItemButtonCount then pcall(SetItemButtonCount, btn, 0) end
				if SetItemButtonDesaturated then pcall(SetItemButtonDesaturated, btn, false) end
				SetBankSlotBorderColor(btn, 0.20, 0.27, 0.38, 0.72)
				if gj and gj.UpdateItemArrowBadge then
					pcall(gj.UpdateItemArrowBadge, gj, btn, nil, false)
				end
				if unifiedBankUpgDots[btn] then unifiedBankUpgDots[btn]:Hide() end
				btn:SetAlpha((query == "" and activeCat == "ALL") and 0.85 or 0.14)
			end
		end
	end

	if not inCombat then
		local totalRows = math.max(1, math.ceil(math.max(1, #slotEntries) / cols))
		c:SetHeight(math.max(306, totalRows * (slotSize + gap) + 12))
	end

	if f.bagInfoLbl then
		f.bagInfoLbl:SetText(string.format("Bank-Taschen: |cff38bdf8%d/%d gekauft|r · |cff4ade80%d ausgerüstet|r",
			tonumber(numSlotsBought) or 0, NUM_BANKBAGSLOTS or 6, equippedBankBags))
	end
	local gold = GetMoney and GetMoney() or 0
	f.footer:SetText(string.format("|cfffbbf24%s|r · Bank: |cff38bdf8%d/%d frei|r · Bankwert: |cff4ade80%s|r",
		PluribusUtils:FormatGold(gold), freeSlots, totalSlots, PluribusUtils:FormatGold(totalVal)))
end

function PluribusHiveInventory:OpenUnifiedBankWindow()
	if InCombatLockdown and InCombatLockdown() then return end
	if not self:IsUnifiedUIEnabled() then
		SuppressOffscreenNativeFrame(_G.BankFrame, false)
		return
	end
	SuppressOffscreenNativeFrame(_G.BankFrame, true)
	local f = self:EnsureUnifiedBankWindow()
	if not f then return end
	f:Show()
	self:RefreshUnifiedBankWindow()
	-- Open Unified Bags right alongside Unified Bank for effortless dragging & right-click deposits!
	self:ToggleUnifiedBagWindow(true)
	if self.unifiedBagFrame and self.unifiedBagFrame:IsShown() then
		self.unifiedBagFrame:ClearAllPoints()
		self.unifiedBagFrame:SetPoint("TOPLEFT", f, "TOPRIGHT", 10, 0)
	end
end

function PluribusHiveInventory:CloseUnifiedBankWindow()
	if InCombatLockdown and InCombatLockdown() then
		self.pendingBankClose = true
		return
	end
	if self.unifiedBankFrame and self.unifiedBankFrame:IsShown() then
		self.unifiedBankFrame:Hide()
	end
	SuppressOffscreenNativeFrame(_G.BankFrame, false)
end

-- ============================================================================
-- UNIFIED GUILD BANK UI (Same Flat Obsidian Bag UI + Integrated Guild Tax!)
-- ============================================================================
local MAX_GUILDBANK_SLOTS_PER_TAB = 98

local function CreateGuildBankSlotButton(parent, index)
	local gbSlot = CreateFrame("Button", "PluribusUnifiedGBSlot_" .. index, parent)
	gbSlot:SetSize(37, 37)
	gbSlot:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	gbSlot:RegisterForDrag("LeftButton")

	local bg = gbSlot:CreateTexture(nil, "BACKGROUND")
	bg:SetPoint("TOPLEFT", gbSlot, "TOPLEFT", 1, -1)
	bg:SetPoint("BOTTOMRIGHT", gbSlot, "BOTTOMRIGHT", -1, 1)
	if bg.SetColorTexture then bg:SetColorTexture(0.05, 0.07, 0.11, 0.94)
	else bg:SetTexture("Interface\\Buttons\\WHITE8X8"); bg:SetVertexColor(0.05, 0.07, 0.11, 0.94) end

	local icon = gbSlot:CreateTexture(nil, "ARTWORK")
	icon:SetPoint("TOPLEFT", gbSlot, "TOPLEFT", 2, -2)
	icon:SetPoint("BOTTOMRIGHT", gbSlot, "BOTTOMRIGHT", -2, 2)
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	gbSlot.icon = icon

	local hl = gbSlot:CreateTexture(nil, "HIGHLIGHT")
	hl:SetPoint("TOPLEFT", gbSlot, "TOPLEFT", 2, -2)
	hl:SetPoint("BOTTOMRIGHT", gbSlot, "BOTTOMRIGHT", -2, 2)
	if hl.SetColorTexture then hl:SetColorTexture(0.22, 0.74, 0.97, 0.24)
	else hl:SetTexture("Interface\\Buttons\\WHITE8X8"); hl:SetVertexColor(0.22, 0.74, 0.97, 0.24) end

	local countText = gbSlot:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
	countText:SetPoint("BOTTOMRIGHT", gbSlot, "BOTTOMRIGHT", -3, 3)
	countText:SetTextColor(1, 1, 1, 1)
	gbSlot.countText = countText

	local top = gbSlot:CreateTexture(nil, "OVERLAY")
	top:SetPoint("TOPLEFT", gbSlot, "TOPLEFT", 0, 0); top:SetPoint("TOPRIGHT", gbSlot, "TOPRIGHT", 0, 0); top:SetHeight(2)
	local bot = gbSlot:CreateTexture(nil, "OVERLAY")
	bot:SetPoint("BOTTOMLEFT", gbSlot, "BOTTOMLEFT", 0, 0); bot:SetPoint("BOTTOMRIGHT", gbSlot, "BOTTOMRIGHT", 0, 0); bot:SetHeight(2)
	local lft = gbSlot:CreateTexture(nil, "OVERLAY")
	lft:SetPoint("TOPLEFT", gbSlot, "TOPLEFT", 0, 0); lft:SetPoint("BOTTOMLEFT", gbSlot, "BOTTOMLEFT", 0, 0); lft:SetWidth(2)
	local rgt = gbSlot:CreateTexture(nil, "OVERLAY")
	rgt:SetPoint("TOPRIGHT", gbSlot, "TOPRIGHT", 0, 0); rgt:SetPoint("BOTTOMRIGHT", gbSlot, "BOTTOMRIGHT", 0, 0); rgt:SetWidth(2)
	gbSlot._edges = { top, bot, lft, rgt }

	function gbSlot:SetBorderRGB(r, g, b, a)
		for _, tex in ipairs(self._edges) do
			if tex.SetColorTexture then tex:SetColorTexture(r, g, b, a or 0.95)
			else tex:SetTexture("Interface\\Buttons\\WHITE8X8"); tex:SetVertexColor(r, g, b, a or 0.95) end
		end
	end
	gbSlot:SetBorderRGB(0.20, 0.27, 0.38, 0.80)

	gbSlot:SetScript("OnEnter", function(selfSlot)
		if GameTooltip and selfSlot._gbTab and selfSlot._gbSlot then
			GameTooltip:SetOwner(selfSlot, "ANCHOR_RIGHT")
			if GameTooltip.SetGuildBankItem then
				pcall(GameTooltip.SetGuildBankItem, GameTooltip, selfSlot._gbTab, selfSlot._gbSlot)
			end
			GameTooltip:Show()
		end
	end)
	gbSlot:SetScript("OnLeave", function()
		if GameTooltip then GameTooltip:Hide() end
	end)
	gbSlot:SetScript("OnClick", function(selfSlot, mouseBtn)
		local tab, slot = selfSlot._gbTab, selfSlot._gbSlot
		if not tab or not slot then return end
		if mouseBtn == "RightButton" then
			if AutoStoreGuildBankItem then
				pcall(AutoStoreGuildBankItem, tab, slot)
			end
			return
		end
		if IsShiftKeyDown and IsShiftKeyDown() then
			local link = GetGuildBankItemLink and GetGuildBankItemLink(tab, slot)
			if link and ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow() and ChatEdit_InsertLink then
				pcall(ChatEdit_InsertLink, link)
				return
			end
			local _, count = GetGuildBankItemInfo and GetGuildBankItemInfo(tab, slot)
			if count and count > 1 and OpenStackSplitFrame then
				selfSlot.SplitStack = function(_, splitAmt)
					if SplitGuildBankItem then pcall(SplitGuildBankItem, tab, slot, splitAmt) end
				end
				pcall(OpenStackSplitFrame, count, selfSlot, "BOTTOMLEFT", "TOPLEFT")
				return
			end
		end
		if PickupGuildBankItem then
			pcall(PickupGuildBankItem, tab, slot)
		end
	end)
	gbSlot:SetScript("OnDragStart", function(selfSlot)
		if selfSlot._gbTab and selfSlot._gbSlot and PickupGuildBankItem then
			pcall(PickupGuildBankItem, selfSlot._gbTab, selfSlot._gbSlot)
		end
	end)
	gbSlot:SetScript("OnReceiveDrag", function(selfSlot)
		if selfSlot._gbTab and selfSlot._gbSlot and PickupGuildBankItem then
			pcall(PickupGuildBankItem, selfSlot._gbTab, selfSlot._gbSlot)
		end
	end)

	return gbSlot
end

function PluribusHiveInventory:EnsureUnifiedGuildBankWindow()
	if self.unifiedGuildBankFrame then return self.unifiedGuildBankFrame end
	local UI = _G.PluribusUIFramework
	if not UI then return nil end
	local p = UI.palette

	local f = CreateFrame("Frame", "PluribusUnifiedGuildBankFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	f:SetSize(492, 540)
	f:SetPoint("CENTER", UIParent, "CENTER", -225, 16)
	f:SetFrameStrata("HIGH")
	f:SetClampedToScreen(true)
	f:EnableMouse(true)
	f:SetMovable(true)
	f._plbIgnoreStackLevel = true
	UI:ApplyBackdrop(f, p.bg[1], p.bg[2], p.bg[3], p.bg[4], p.border[1], p.border[2], p.border[3], p.border[4])

	local accentLine = f:CreateTexture(nil, "OVERLAY")
	accentLine:SetHeight(2)
	accentLine:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
	accentLine:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -1)
	if accentLine.SetColorTexture then accentLine:SetColorTexture(p.accent[1], p.accent[2], p.accent[3], 1)
	else accentLine:SetTexture("Interface\\Buttons\\WHITE8X8"); accentLine:SetVertexColor(p.accent[1], p.accent[2], p.accent[3], 1) end

	local header = CreateFrame("Frame", nil, f, BackdropTemplateMixin and "BackdropTemplate" or nil)
	header:SetHeight(36)
	header:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -3)
	header:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -3)
	header:EnableMouse(true)
	header:RegisterForDrag("LeftButton")
	header:SetScript("OnDragStart", function()
		if InCombatLockdown and InCombatLockdown() then return end
		f:StartMoving()
	end)
	header:SetScript("OnDragStop", function()
		if InCombatLockdown and InCombatLockdown() then return end
		f:StopMovingOrSizing()
	end)
	UI:ApplyBackdrop(header, p.header[1], p.header[2], p.header[3], p.header[4], p.border[1], p.border[2], p.border[3], 0.55)

	local title = header:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("LEFT", header, "LEFT", 12, 0)
	title:SetText(UI.colors.primary .. "Gildenbank — Pluribus|r")
	f.title = title

	local sub = header:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	sub:SetPoint("LEFT", title, "RIGHT", 10, -1)
	sub:SetTextColor(0.72, 0.80, 0.90, 1)
	sub:SetText("R: Entnehmen · L: Ziehen")
	f.sub = sub

	local closeBtn = UI:CreateButton(header, "X", 24, 22, function()
		if CloseGuildBankFrame then pcall(CloseGuildBankFrame) end
		f:Hide()
	end)
	closeBtn:SetPoint("RIGHT", header, "RIGHT", -6, 0)

	-- Guild Bank Tab Strip (up to 8 flat obsidian tab buttons with icons)
	local tabStrip = CreateFrame("Frame", nil, f)
	tabStrip:SetSize(464, 28)
	tabStrip:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -44)
	f.tabStrip = tabStrip
	f.gbTabButtons = {}

	-- Search & action row
	local searchBox = UI:CreateInputBox(f, 168, 22, function()
		PluribusHiveInventory:RefreshUnifiedGuildBankWindow()
	end)
	searchBox:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -76)
	f.searchBox = searchBox

	local sortViewBtn = UI:CreateButton(f, self:IsBagSortedViewEnabled() and "Sortiert" or "Original", 72, 22, function()
		PluribusHiveInventory:SetBagSortedView(not PluribusHiveInventory:IsBagSortedViewEnabled())
		PluribusHiveInventory:RefreshUnifiedGuildBankWindow()
	end, self:IsBagSortedViewEnabled())
	sortViewBtn:SetPoint("LEFT", searchBox, "RIGHT", 4, 0)
	f.sortViewBtn = sortViewBtn

	local queryBtn = UI:CreateButton(f, "Aktual.", 56, 22, function()
		local cur = (GetCurrentGuildBankTab and GetCurrentGuildBankTab()) or 1
		if QueryGuildBankTab then pcall(QueryGuildBankTab, cur) end
		PluribusHiveInventory:RefreshUnifiedGuildBankWindow()
	end)
	queryBtn:SetPoint("LEFT", sortViewBtn, "RIGHT", 4, 0)

	local taxHubBtn = UI:CreateButton(f, "Steuer-Tab", 72, 22, function()
		if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
			_G.PluribusMainFrame:OpenToTab("Guild Tax")
		end
	end)
	taxHubBtn:SetPoint("LEFT", queryBtn, "RIGHT", 4, 0)

	local stdBtn = UI:CreateButton(f, "Std", 38, 22, function()
		if InCombatLockdown and InCombatLockdown() then return end
		PluribusHive:SetConfig("replaceNativeBags", false)
		PluribusHiveInventory:SyncNativeBagSuppression()
		SuppressOffscreenNativeFrame(_G.GuildBankFrame, false)
		f:Hide()
		if _G.PluribusHiveTax and _G.PluribusHiveTax.AttachToGuildBank then
			_G.PluribusHiveTax:AttachToGuildBank()
		end
	end)
	stdBtn:SetPoint("LEFT", taxHubBtn, "RIGHT", 4, 0)

	-- Category filter strip
	self.unifiedGBCategory = self.unifiedGBCategory or "ALL"
	local catDefs = {
		{ key = "ALL", label = "Alle", w = 48 },
		{ key = "EQUIP", label = "Ausr.", w = 56 },
		{ key = "CONSUMABLE", label = "Verbr.", w = 58 },
		{ key = "CRAFT", label = "Handw.", w = 64 },
		{ key = "QUEST", label = "Quest", w = 56 },
		{ key = "TRASH", label = "Trash", w = 54 },
	}
	f.catButtons = {}
	local prevCat = nil
	for _, cd in ipairs(catDefs) do
		local cb = UI:CreateButton(f, cd.label, cd.w, 20, function()
			PluribusHiveInventory.unifiedGBCategory = cd.key
			for k, b in pairs(f.catButtons or {}) do
				if b.SetActiveState then b:SetActiveState(k == cd.key) end
			end
			PluribusHiveInventory:RefreshUnifiedGuildBankWindow()
		end, cd.key == self.unifiedGBCategory)
		if prevCat then cb:SetPoint("LEFT", prevCat, "RIGHT", 4, 0)
		else cb:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -102) end
		f.catButtons[cd.key] = cb
		prevCat = cb
	end

	-- Scrollable 98-slot Guild Bank Grid (10 columns)
	local scroll = UI:CreateScrollFrame(f, "PluribusUnifiedGBScroll", 464, 330)
	scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -128)
	f.scroll = scroll
	f.gbSlots = {}
	for i = 1, MAX_GUILDBANK_SLOTS_PER_TAB do
		f.gbSlots[i] = CreateGuildBankSlotButton(scroll.content, i)
	end

	-- Integrated Footer Card: Gold Balance + Deposit/Withdraw + 1-Click Guild Tax Payment (NO patchwork floating bar!)
	local footerCard = CreateFrame("Frame", nil, f, BackdropTemplateMixin and "BackdropTemplate" or nil)
	footerCard:SetSize(464, 68)
	footerCard:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 10)
	UI:ApplyBackdrop(footerCard, p.panel[1], p.panel[2], p.panel[3], 0.96, p.border[1], p.border[2], p.border[3], 0.75)
	f.footerCard = footerCard

	local goldLbl = UI:CreateLabel(footerCard, "Gildenbank: |cfffbbf240c|r", 0.90, 0.94, 0.98, "GameFontHighlightSmall")
	goldLbl:SetPoint("TOPLEFT", footerCard, "TOPLEFT", 8, -8)
	f.goldLbl = goldLbl

	local amtBox = UI:CreateInputBox(footerCard, 56, 20)
	amtBox:SetPoint("TOPRIGHT", footerCard, "TOPRIGHT", -144, -5)
	amtBox:SetText("10")
	f.amtBox = amtBox

	local gSuffix = UI:CreateLabel(footerCard, "|cfffbbf24g|r", 1, 1, 1, "GameFontHighlightSmall")
	gSuffix:SetPoint("LEFT", amtBox, "RIGHT", 3, 0)

	local depBtn = UI:CreateButton(footerCard, "Einzahlen", 62, 20, function()
		local g = tonumber(amtBox:GetText()) or 0
		local copper = math.floor(g * 10000 + 0.5)
		if copper > 0 and DepositGuildBankMoney then
			pcall(DepositGuildBankMoney, copper)
		end
	end)
	depBtn:SetPoint("LEFT", gSuffix, "RIGHT", 4, 0)

	local wdBtn = UI:CreateButton(footerCard, "Abheben", 58, 20, function()
		local g = tonumber(amtBox:GetText()) or 0
		local copper = math.floor(g * 10000 + 0.5)
		if copper > 0 and WithdrawGuildBankMoney then
			pcall(WithdrawGuildBankMoney, copper)
		end
	end)
	wdBtn:SetPoint("LEFT", depBtn, "RIGHT", 4, 0)
	f.wdBtn = wdBtn

	-- Row 2: Integrated Guild Tax Strip
	local taxLbl = UI:CreateLabel(footerCard, "|cfffbbf24Gildensteuer:|r |cff4ade80Alles bezahlt|r", 1, 1, 1, "GameFontHighlightSmall")
	taxLbl:SetPoint("BOTTOMLEFT", footerCard, "BOTTOMLEFT", 8, 9)
	f.taxLbl = taxLbl

	local payTaxBtn = UI:CreateButton(footerCard, "Steuern tilgen", 184, 22, function()
		if _G.PluribusHiveTax and _G.PluribusHiveTax.DepositTaxToGuildBank then
			_G.PluribusHiveTax:DepositTaxToGuildBank()
		end
		PluribusHiveInventory:RefreshUnifiedGuildBankTaxStrip()
	end, true)
	payTaxBtn:SetPoint("BOTTOMRIGHT", footerCard, "BOTTOMRIGHT", -8, 6)
	f.payTaxBtn = payTaxBtn

	if UI.MakeResizable then
		UI:MakeResizable(f, {
			minWidth = 476,
			minHeight = 380,
			maxWidth = 980,
			maxHeight = 860,
			defaultWidth = 492,
			defaultHeight = 540,
			onResize = function(w, h, isFinal)
				local innerW = math.max(440, w - 28)
				if f.tabStrip then f.tabStrip:SetWidth(innerW) end
				if f.footerCard then f.footerCard:SetWidth(innerW) end
				if f.scroll then
					local sh = math.max(180, h - 210)
					f.scroll:SetSize(innerW, sh)
					if f.scroll.content then f.scroll.content:SetWidth(innerW - 20) end
				end
				if isFinal and f:IsShown() then
					PluribusHiveInventory:RefreshUnifiedGuildBankWindow()
				end
			end,
		})
	end

	f:Hide()
	self.unifiedGuildBankFrame = f
	return f
end

function PluribusHiveInventory:RefreshUnifiedGuildBankTaxStrip()
	local f = self.unifiedGuildBankFrame
	if not f or not f.taxLbl or not f.payTaxBtn then return end
	local tax = _G.PluribusHiveTax
	if not tax then
		f.taxLbl:SetText("|cff94a3b8Gildensteuer nicht aktiv|r")
		f.payTaxBtn:SetEnabled(false)
		f.payTaxBtn:SetAlpha(0.5)
		return
	end
	local due = tax:GetBalanceDue()
	local cash = (GetMoney and GetMoney()) or 0
	local pol = tax:GetPolicy()
	if due > 0 then
		f.taxLbl:SetText(string.format("|cfffbbf24Gildensteuer (%d%%):|r |cfff87171%s offen|r",
			math.floor(pol.ratePct or 0), PluribusUtils:FormatGold(due)))
		if cash >= due then
			f.payTaxBtn:SetText("Steuern tilgen (" .. PluribusUtils:FormatGold(due) .. ")")
			f.payTaxBtn:SetEnabled(true)
			f.payTaxBtn:SetAlpha(1.0)
		elseif cash > 0 then
			f.payTaxBtn:SetText("Teilzahlung (" .. PluribusUtils:FormatGold(cash) .. ")")
			f.payTaxBtn:SetEnabled(true)
			f.payTaxBtn:SetAlpha(1.0)
		else
			f.payTaxBtn:SetText("Kein Gold dabei")
			f.payTaxBtn:SetEnabled(false)
			f.payTaxBtn:SetAlpha(0.55)
		end
	else
		local rec = tax.GetMyRecord and tax:GetMyRecord() or nil
		local hasPaidHistory = rec and ((rec.taxAccrued or 0) > 0)
		f.taxLbl:SetText(string.format("|cfffbbf24Gildensteuer (%d%%):|r %s",
			math.floor(pol.ratePct or 0),
			hasPaidHistory and "|cff4ade80Alles bezahlt (0c)|r" or "|cff94a3b80c offen|r"))
		f.payTaxBtn:SetText(hasPaidHistory and "Bezahlt" or "0c offen")
		f.payTaxBtn:SetEnabled(false)
		f.payTaxBtn:SetAlpha(0.55)
	end
end

function PluribusHiveInventory:RefreshUnifiedGuildBankWindow()
	local f = self.unifiedGuildBankFrame
	if not f or not f:IsShown() then return end
	local UI = _G.PluribusUIFramework
	local c = f.scroll.content

	local numTabs = (GetNumGuildBankTabs and GetNumGuildBankTabs()) or 0
	local curTab = (GetCurrentGuildBankTab and GetCurrentGuildBankTab()) or 1
	if curTab < 1 then curTab = 1 end
	if numTabs > 0 and curTab > numTabs then curTab = 1 end

	-- Rebuild / refresh Guild Bank tab buttons
	for _, tb in ipairs(f.gbTabButtons or {}) do tb:Hide() end
	local tabW = numTabs > 0 and math.min(92, math.floor((464 - (numTabs - 1) * 4) / numTabs)) or 72
	local activeTabName, activeRem = "Fach " .. tostring(curTab), nil
	for t = 1, numTabs do
		local name, icon, isViewable, _, _, remainingWithdrawals = GetGuildBankTabInfo(t)
		local tb = f.gbTabButtons[t]
		if not tb then
			tb = UI:CreateButton(f.tabStrip, "", tabW, 24, function()
				if SetCurrentGuildBankTab then pcall(SetCurrentGuildBankTab, t) end
				if QueryGuildBankTab then pcall(QueryGuildBankTab, t) end
				PluribusHiveInventory:RefreshUnifiedGuildBankWindow()
			end)
			local ic = tb:CreateTexture(nil, "ARTWORK")
			ic:SetSize(16, 16)
			ic:SetPoint("LEFT", tb, "LEFT", 4, 0)
			ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
			tb._tabIcon = ic
			tb.label:ClearAllPoints()
			tb.label:SetPoint("LEFT", ic, "RIGHT", 4, 0)
			tb.label:SetPoint("RIGHT", tb, "RIGHT", -4, 0)
			tb.label:SetJustifyH("LEFT")
			f.gbTabButtons[t] = tb
		end
		tb:SetWidth(tabW)
		tb:ClearAllPoints()
		tb:SetPoint("LEFT", f.tabStrip, "LEFT", (t - 1) * (tabW + 4), 0)
		tb._tabIcon:SetTexture(icon or "Interface\\Icons\\INV_Box_02")
		tb.label:SetText(tostring(name or ("Tab " .. t)):sub(1, 9))
		tb:SetActiveState(t == curTab)
		tb:SetAlpha(isViewable == false and 0.45 or 1.0)
		tb:Show()
		if t == curTab then
			activeTabName = name or ("Fach " .. t)
			activeRem = remainingWithdrawals
		end
	end

	local remTxt = ""
	if activeRem ~= nil then
		remTxt = (activeRem == -1) and " · Unbegrenzt" or (" · " .. tostring(activeRem) .. " Entnahmen")
	end
	if f.sub then
		f.sub:SetText(tostring(activeTabName) .. remTxt)
	end

	local query = (f.searchBox and f.searchBox:GetText() or ""):lower():match("^%s*(.-)%s*$") or ""
	local activeCat = self.unifiedGBCategory or "ALL"
	local sortedView = self:IsBagSortedViewEnabled()
	if f.sortViewBtn then
		if f.sortViewBtn.SetText then f.sortViewBtn:SetText(sortedView and "Sortiert" or "Original") end
		if f.sortViewBtn.SetActiveState then f.sortViewBtn:SetActiveState(sortedView) end
	end

	local entries = {}
	local freeSlots = 0
	for slot = 1, MAX_GUILDBANK_SLOTS_PER_TAB do
		local texture, itemCount, locked = nil, 0, false
		if GetGuildBankItemInfo and numTabs > 0 then
			texture, itemCount, locked = GetGuildBankItemInfo(curTab, slot)
		end
		local link = (GetGuildBankItemLink and numTabs > 0) and GetGuildBankItemLink(curTab, slot) or nil
		local itemID = link and tonumber(link:match("item:(%d+)")) or nil

		if not texture and not itemID then
			freeSlots = freeSlots + 1
			table.insert(entries, {
				tab = curTab, slot = slot, hasItem = false,
				catOrder = 99, quality = -1, nameLower = "", count = 0,
				matches = (query == "" and activeCat == "ALL"),
			})
		else
			local name, _, infoQ, _, _, itemType, _, _, _, icon, _, classID = nil, nil, 1, nil, nil, nil, nil, nil, nil, nil, nil, nil
			if itemID then
				name, _, infoQ, _, _, itemType, _, _, _, icon, _, classID = PluribusUtils:GetItemInfo(itemID)
			end
			local dName = name or (link and link:match("%[(.-)%]")) or (itemID and ("Item #" .. itemID)) or "Item"
			local q = infoQ or 1
			local itemCat = itemID and self:GetItemBagCategory(itemID, q, itemType, classID) or "OTHER"
			local catMatch = (activeCat == "ALL") or (itemCat == activeCat)
			local matches = catMatch and ((query == "") or dName:lower():find(query, 1, true) ~= nil)
			table.insert(entries, {
				tab = curTab, slot = slot, hasItem = true,
				itemID = itemID, texture = texture or icon,
				count = tonumber(itemCount) or 1, locked = locked == true,
				quality = q, nameLower = dName:lower(),
				catOrder = itemID and self:GetItemSortOrder(itemID, q, itemType, classID) or 50,
				matches = matches,
			})
		end
	end

	if sortedView then
		table.sort(entries, function(a, b)
			if a.hasItem ~= b.hasItem then return a.hasItem end
			if not a.hasItem then return a.slot < b.slot end
			if (activeCat ~= "ALL" or query ~= "") and (a.matches ~= b.matches) then
				return a.matches
			end
			if a.catOrder ~= b.catOrder then return a.catOrder < b.catOrder end
			if a.quality ~= b.quality then return a.quality > b.quality end
			if a.nameLower ~= b.nameLower then return a.nameLower < b.nameLower end
			if a.count ~= b.count then return a.count > b.count end
			return a.slot < b.slot
		end)
	end

	local slotSize, gap = 37, 6
	local availW = (f.scroll and f.scroll.GetWidth and f.scroll:GetWidth() or 464) - 24
	local cols = math.max(8, math.floor((availW + gap) / (slotSize + gap)))
	for idx, entry in ipairs(entries) do
		local btn = f.gbSlots[idx]
		if btn then
			local col = (idx - 1) % cols
			local row = math.floor((idx - 1) / cols)
			btn._gbTab = entry.tab
			btn._gbSlot = entry.slot
			btn:ClearAllPoints()
			btn:SetPoint("TOPLEFT", c, "TOPLEFT", 6 + col * (slotSize + gap), -4 - row * (slotSize + gap))
			btn:Show()
			if entry.hasItem then
				btn.icon:SetTexture(entry.texture)
				btn.icon:SetDesaturated(entry.locked == true)
				btn.icon:Show()
				btn.countText:SetText((entry.count and entry.count > 1) and tostring(entry.count) or "")
				local qc = QUALITY_BORDER_RGB[entry.quality] or QUALITY_BORDER_RGB[1]
				btn:SetBorderRGB(qc[1], qc[2], qc[3], 0.95)
				btn:SetAlpha(entry.matches and 1.0 or 0.16)
			else
				btn.icon:SetTexture(nil)
				btn.icon:Hide()
				btn.countText:SetText("")
				btn:SetBorderRGB(0.20, 0.27, 0.38, 0.68)
				btn:SetAlpha((query == "" and activeCat == "ALL") and 0.85 or 0.14)
			end
		end
	end

	local totalRows = math.max(1, math.ceil(#entries / cols))
	c:SetHeight(math.max(314, totalRows * (slotSize + gap) + 12))

	local gbMoney = (GetGuildBankMoney and GetGuildBankMoney()) or 0
	if f.goldLbl then
		f.goldLbl:SetText(string.format("Gildenbank: |cfffbbf24%s|r · |cff38bdf8%d/%d frei|r",
			PluribusUtils:FormatGold(gbMoney), freeSlots, MAX_GUILDBANK_SLOTS_PER_TAB))
	end
	if f.wdBtn and CanWithdrawGuildBankMoney then
		local canW = CanWithdrawGuildBankMoney()
		f.wdBtn:SetEnabled(canW == true)
		f.wdBtn:SetAlpha(canW and 1.0 or 0.45)
	end
	self:RefreshUnifiedGuildBankTaxStrip()
end

function PluribusHiveInventory:OpenUnifiedGuildBankWindow()
	if InCombatLockdown and InCombatLockdown() then return end
	if not self:IsUnifiedUIEnabled() then
		SuppressOffscreenNativeFrame(_G.GuildBankFrame, false)
		return
	end
	SuppressOffscreenNativeFrame(_G.GuildBankFrame, true)
	-- Hide the external floating tax bar because Guild Tax is natively integrated into our unified Guild Bank footer!
	if _G.PluribusHiveTax and _G.PluribusHiveTax.guildBankBar then
		_G.PluribusHiveTax.guildBankBar:Hide()
	end
	local f = self:EnsureUnifiedGuildBankWindow()
	if not f then return end
	f:Show()
	local cur = (GetCurrentGuildBankTab and GetCurrentGuildBankTab()) or 1
	if QueryGuildBankTab then pcall(QueryGuildBankTab, cur) end
	self:RefreshUnifiedGuildBankWindow()
	-- Open Unified Bags right beside Unified Guild Bank for seamless drag/drop & right-click deposit!
	self:ToggleUnifiedBagWindow(true)
	if self.unifiedBagFrame and self.unifiedBagFrame:IsShown() then
		self.unifiedBagFrame:ClearAllPoints()
		self.unifiedBagFrame:SetPoint("TOPLEFT", f, "TOPRIGHT", 10, 0)
	end
end

function PluribusHiveInventory:CloseUnifiedGuildBankWindow()
	if self.unifiedGuildBankFrame and self.unifiedGuildBankFrame:IsShown() then
		self.unifiedGuildBankFrame:Hide()
	end
	SuppressOffscreenNativeFrame(_G.GuildBankFrame, false)
end

function PluribusHiveInventory:Initialize()
	if self.initialized then return end
	self.initialized = true

	-- Receive guildmates' bags (strictly ignore own character & normalize name)
	PluribusHive:RegisterHandler("BAGS", function(sender, body)
		local norm = PluribusHive:NormalizeName(sender)
		if norm == "" or PluribusHive:SamePlayer(norm, PluribusHive:GetPlayerShortName()) then return end
		local cls, lvl, gold, itemsStr = body:match("^([^|]*)|([^|]*)|([^|]*)|(.*)$")
		local db = PluribusHive:GetDB()
		db.guildBags[norm] = db.guildBags[norm] or { name = norm, bags = {}, bank = {} }
		local rec = db.guildBags[norm]
		rec.class = cls ~= "" and cls or rec.class or "WARRIOR"
		rec.level = tonumber(lvl) or rec.level or 60
		rec.gold = tonumber(gold) or rec.gold or 0
		rec.bags = DeserializeCounts(itemsStr)
		rec.updatedAt = time()
		PluribusHiveInventory:InvalidateItemCountsIndex()
	end)

	-- Receive guildmates' bank (strictly ignore own character & normalize name)
	PluribusHive:RegisterHandler("BANK", function(sender, body)
		local norm = PluribusHive:NormalizeName(sender)
		if norm == "" or PluribusHive:SamePlayer(norm, PluribusHive:GetPlayerShortName()) then return end
		local cls, gold, itemsStr = body:match("^([^|]*)|([^|]*)|(.*)$")
		local db = PluribusHive:GetDB()
		db.guildBags[norm] = db.guildBags[norm] or { name = norm, bags = {}, bank = {} }
		local rec = db.guildBags[norm]
		rec.class = cls ~= "" and cls or rec.class or "WARRIOR"
		rec.gold = tonumber(gold) or rec.gold or 0
		rec.bank = DeserializeCounts(itemsStr)
		rec.updatedAt = time()
		PluribusHiveInventory:InvalidateItemCountsIndex()
	end)

	-- Share on peer sync request
	if _G.PluribusMessaging then
		_G.PluribusMessaging:Subscribe("HIVE_PEER_REQUESTED_SYNC", function()
			if C_Timer and C_Timer.After then
				C_Timer.After(math.random(1, 5), function()
					PluribusHiveInventory:BroadcastBags()
					PluribusHiveInventory:BroadcastBank()
				end)
			end
		end)
	end

	local f = CreateFrame("Frame")
	for _, ev in ipairs({
		"PLAYER_ENTERING_WORLD",
		"BAG_UPDATE",
		"BAG_UPDATE_DELAYED",
		"ITEM_LOCK_CHANGED",
		"BAG_UPDATE_COOLDOWN",
		"GET_ITEM_INFO_RECEIVED",
		"UPDATE_INVENTORY_DURABILITY",
		"PLAYER_EQUIPMENT_CHANGED",
		"PLAYER_REGEN_ENABLED",
		"BANKFRAME_OPENED",
		"BANKFRAME_CLOSED",
		"PLAYERBANKSLOTS_CHANGED",
		"PLAYERBANKBAGSLOTS_CHANGED",
		"GUILDBANKFRAME_OPENED",
		"GUILDBANKFRAME_CLOSED",
		"GUILDBANKBAGSLOTS_CHANGED",
		"GUILDBANK_UPDATE_TABS",
		"GUILDBANK_UPDATE_MONEY",
		"PLAYER_INTERACTION_MANAGER_FRAME_SHOW",
		"PLAYER_INTERACTION_MANAGER_FRAME_HIDE",
		"PLAYER_MONEY",
		"MERCHANT_SHOW",
		"LOOT_READY",
		"LOOT_OPENED",
	}) do
		pcall(f.RegisterEvent, f, ev)
	end

	local IT = Enum and Enum.PlayerInteractionType
	local TYPE_MERCHANT = (IT and IT.Merchant) or 5
	local TYPE_BANKER = (IT and IT.Banker) or 8
	local TYPE_GUILDBANK = (IT and IT.GuildBanker) or 10

	local function OnMerchantOpened()
		local cfg = PluribusHive and PluribusHive:GetConfig()
		local shiftHeld = IsShiftKeyDown and IsShiftKeyDown()
		if cfg and not shiftHeld then
			local doRepair = cfg.autoRepair ~= false
			local doSell = cfg.autoSellJunk ~= false
			local function RunMerchantQoL()
				if doRepair then PluribusHiveInventory:RepairAllGear(true) end
				if doSell then PluribusHiveInventory:SellGrayTrash(true) end
			end
			if doRepair or doSell then
				if C_Timer and C_Timer.After then
					C_Timer.After(0.15, RunMerchantQoL)
				else
					RunMerchantQoL()
				end
			end
		end
	end

	local function OnBankOpened()
		if PluribusHiveInventory.bankOpen then return end
		PluribusHiveInventory.bankOpen = true
		PluribusHiveInventory:AttachBagFrameButton()
		PluribusHiveInventory:ScanBank()
		PluribusHiveInventory:BroadcastBank()
		PluribusHiveInventory:OpenUnifiedBankWindow()
	end

	local function OnBankClosed()
		if not PluribusHiveInventory.bankOpen then return end
		PluribusHiveInventory.bankOpen = false
		PluribusHiveInventory:CloseUnifiedBankWindow()
		PluribusHiveInventory:BroadcastBank()
	end

	local function OnGuildBankOpened()
		if PluribusHiveInventory.guildBankOpen then
			if PluribusHiveInventory.unifiedGuildBankFrame and PluribusHiveInventory.unifiedGuildBankFrame:IsShown() then
				PluribusHiveInventory:RefreshUnifiedGuildBankWindow()
			end
			return
		end
		PluribusHiveInventory.guildBankOpen = true
		PluribusHiveInventory:OpenUnifiedGuildBankWindow()
	end

	local function OnGuildBankClosed()
		if not PluribusHiveInventory.guildBankOpen then return end
		PluribusHiveInventory.guildBankOpen = false
		PluribusHiveInventory:CloseUnifiedGuildBankWindow()
	end

	f:SetScript("OnEvent", function(_, event, arg1, arg2)
		if event == "PLAYER_ENTERING_WORLD" then
			PluribusHiveInventory:PruneDuplicateCharacters()
			PluribusHiveInventory:ScanBags()
			PluribusHiveInventory:AttachBagFrameButton()
			PluribusHiveInventory:SyncNativeBagSuppression()
			PluribusHiveInventory:PrewarmUnifiedBagSlots()
			if C_Timer and C_Timer.After then
				C_Timer.After(6, function()
					PluribusHiveInventory:BroadcastBags()
					PluribusHiveInventory:BroadcastBank()
				end)
			end
		elseif event == "BAG_UPDATE" then
			local isBankBag = arg1 ~= nil and (arg1 == (BANK_CONTAINER or -1) or arg1 > (NUM_BAG_SLOTS or 4))
			PluribusHiveInventory:ScheduleUnifiedBagRefresh(isBankBag, 0.04)
		elseif event == "BAG_UPDATE_DELAYED" or event == "PLAYER_MONEY" then
			if not PluribusHiveInventory.bagButtonAttached then
				PluribusHiveInventory:AttachBagFrameButton()
			end
			PluribusHiveInventory:ScheduleBagSync()
			PluribusHiveInventory:ScheduleUnifiedBagRefresh(PluribusHiveInventory.bankOpen == true, 0.04)
			if PluribusHiveInventory.unifiedGuildBankFrame and PluribusHiveInventory.unifiedGuildBankFrame:IsShown() then
				PluribusHiveInventory:RefreshUnifiedGuildBankTaxStrip()
			end
		elseif event == "ITEM_LOCK_CHANGED" then
			if arg1 ~= nil and arg2 ~= nil then
				PluribusHiveInventory:UpdateSingleBagSlotLock(arg1, arg2)
			end
		elseif event == "BAG_UPDATE_COOLDOWN" then
			PluribusHiveInventory:ScheduleUnifiedCooldownRefresh()
		elseif event == "GET_ITEM_INFO_RECEIVED" then
			if arg1 and PluribusHiveInventory._itemMetaCache then
				PluribusHiveInventory._itemMetaCache[arg1] = nil
			end
			PluribusHiveInventory:ScheduleUnifiedBagRefresh(PluribusHiveInventory.bankOpen == true, 0.15)
		elseif event == "UPDATE_INVENTORY_DURABILITY" or event == "PLAYER_EQUIPMENT_CHANGED" then
			PluribusHiveInventory._cachedDurPct = nil
			PluribusHiveInventory._gearEvalCacheRev = nil
			PluribusHiveInventory:ScheduleUnifiedBagRefresh(false, 0.12)
		elseif event == "PLAYER_REGEN_ENABLED" then
			if PluribusHiveInventory.pendingBagSuppressionSync then
				PluribusHiveInventory.pendingBagSuppressionSync = false
				PluribusHiveInventory:SyncNativeBagSuppression()
			end
			if PluribusHiveInventory.pendingUnifiedRefresh then
				PluribusHiveInventory.pendingUnifiedRefresh = false
				if PluribusHiveInventory.unifiedBagFrame and PluribusHiveInventory.unifiedBagFrame:IsShown() then
					PluribusHiveInventory:RefreshUnifiedBagWindow()
				end
				if PluribusHiveInventory.unifiedBankFrame and PluribusHiveInventory.unifiedBankFrame:IsShown() then
					PluribusHiveInventory:RefreshUnifiedBankWindow()
				end
			end
		elseif event == "LOOT_READY" or event == "LOOT_OPENED" then
			PluribusHiveInventory:TryFastAutoLoot()
		elseif event == "MERCHANT_SHOW" then
			OnMerchantOpened()
		elseif event == "BANKFRAME_OPENED" then
			OnBankOpened()
		elseif (event == "PLAYERBANKSLOTS_CHANGED" or event == "PLAYERBANKBAGSLOTS_CHANGED") and PluribusHiveInventory.bankOpen then
			PluribusHiveInventory:ScanBank()
			if PluribusHiveInventory.unifiedBankFrame and PluribusHiveInventory.unifiedBankFrame:IsShown() then
				PluribusHiveInventory:RefreshUnifiedBankWindow()
			end
		elseif event == "BANKFRAME_CLOSED" then
			OnBankClosed()
		elseif event == "GUILDBANKFRAME_OPENED" then
			OnGuildBankOpened()
		elseif event == "GUILDBANKBAGSLOTS_CHANGED" or event == "GUILDBANK_UPDATE_TABS" or event == "GUILDBANK_UPDATE_MONEY" then
			if PluribusHiveInventory.unifiedGuildBankFrame and PluribusHiveInventory.unifiedGuildBankFrame:IsShown() then
				PluribusHiveInventory:RefreshUnifiedGuildBankWindow()
			end
		elseif event == "GUILDBANKFRAME_CLOSED" then
			OnGuildBankClosed()
		elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" then
			if arg1 == TYPE_GUILDBANK then
				OnGuildBankOpened()
			elseif arg1 == TYPE_BANKER then
				OnBankOpened()
			elseif arg1 == TYPE_MERCHANT then
				OnMerchantOpened()
			end
		elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
			if arg1 == TYPE_GUILDBANK then
				OnGuildBankClosed()
			elseif arg1 == TYPE_BANKER then
				OnBankClosed()
			end
		end
	end)

	-- Hook native bag toggle/open/close safely (NEVER hook ContainerFrame_OnShow to call Hide()!)
	local lastBagToggleAt = 0
	if hooksecurefunc then
		for _, fnName in ipairs({ "ToggleAllBags", "ToggleBackpack", "OpenAllBags", "OpenBackpack" }) do
			if _G[fnName] then
				pcall(hooksecurefunc, fnName, function()
					PluribusHiveInventory:AttachBagFrameButton()
					local cfg = PluribusHive and PluribusHive:GetConfig()
					if cfg and cfg.replaceNativeBags == true and not (InCombatLockdown and InCombatLockdown()) then
						local now = (GetTime and GetTime()) or 0
						if fnName == "ToggleAllBags" or fnName == "ToggleBackpack" then
							if (now - lastBagToggleAt) > 0.06 then
								lastBagToggleAt = now
								PluribusHiveInventory:ToggleUnifiedBagWindow()
							end
						elseif fnName == "OpenAllBags" or fnName == "OpenBackpack" then
							if (now - lastBagToggleAt) > 0.06 then
								lastBagToggleAt = now
								PluribusHiveInventory:ToggleUnifiedBagWindow(true)
							end
						end
					end
				end)
			end
		end
		for _, closeFn in ipairs({ "CloseAllBags", "CloseBackpack" }) do
			if _G[closeFn] then
				pcall(hooksecurefunc, closeFn, function()
					if PluribusHiveInventory.unifiedBagFrame and PluribusHiveInventory.unifiedBagFrame:IsShown()
						and not (InCombatLockdown and InCombatLockdown()) then
						PluribusHiveInventory.unifiedBagFrame:Hide()
					end
				end)
			end
		end
	end
end

return PluribusHiveInventory
