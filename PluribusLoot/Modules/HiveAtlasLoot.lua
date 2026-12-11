-- ============================================================================
-- Pluribus Loot Vault — Classic Loot Browser, Wishlists & Drop Sources
-- Original clean-room implementation for the Pluribus Suite (GPLv3 License).
--   * All Classic/1.60.1 Dungeons, Raids, World Bosses, Tier Sets/Collections, PvP, Factions & Crafting
--   * Dynamic Guild/Server Custom Drop Enrichment from PluribusHiveNetworkDB & PluribusDB
--   * Multi-List Favourites / Wishlists with Notes, Import/Export & Drop/Roll Alerts
--   * Global Search, Class/Quality/Upgrade filters, Auto-Select Current Instance
--   * Live Integration with GearAdvisor (% Upgrade), HiveInventory, PluribusMarket & To-Do List
-- ============================================================================

PluribusHiveAtlasLoot = PluribusHiveAtlasLoot or {
	initialized = false,
	frame = nil,
	importModal = nil,
	activeModule = "raids",
	activeInstance = "mc",
	activePageIdx = 1,
	searchQuery = "",
	classFilter = "ALL",    -- "ALL" | "PLAYER" | classToken
	qualityFilter = 0,      -- 0=All, 3=Rare+, 4=Epic+, 5=Legendary
	upgradesOnly = false,
	compareItemA = nil,
	compareItemB = nil,
	_pendingItemIDs = {},
	_refreshTimer = false,
	_lastLootAlertAt = {},
}
_G.PluribusHiveAtlasLoot = PluribusHiveAtlasLoot

local CLASS_ORDER = {
	"ALL", "PLAYER",
	"WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID",
}

local CLASS_LABELS = {
	ALL = "Alle Klassen",
	PLAYER = "Meine Klasse",
	WARRIOR = "Krieger",
	PALADIN = "Paladin",
	HUNTER = "Jäger",
	ROGUE = "Schurke",
	PRIEST = "Priester",
	SHAMAN = "Schamane",
	MAGE = "Magier",
	WARLOCK = "Hexenmeister",
	DRUID = "Druide",
}

local QUALITY_FILTERS = {
	{ val = 0, label = "Alle Qualitäten" },
	{ val = 3, label = "Rar+" },
	{ val = 4, label = "Episch+" },
	{ val = 5, label = "Legendär" },
}

local function GetPlayerClassToken()
	if UnitClass then
		local _, tok = UnitClass("player")
		if tok then return tok end
	end
	return "WARRIOR"
end

local function GetItemDisplayData(itemID, fallbackName, fallbackQuality)
	itemID = tonumber(itemID) or 0
	local name, link, quality, icon
	if itemID > 0 and _G.PluribusUtils and _G.PluribusUtils.GetItemInfo then
		local n, l, q, _, _, _, _, _, _, tex = _G.PluribusUtils:GetItemInfo(itemID)
		name, link, quality, icon = n, l, q, tex
	elseif itemID > 0 and GetItemInfo then
		local n, l, q, _, _, _, _, _, _, tex = GetItemInfo(itemID)
		name, link, quality, icon = n, l, q, tex
	end
	if not icon and itemID > 0 and _G.PluribusUtils and _G.PluribusUtils.GetItemIcon then
		icon = _G.PluribusUtils:GetItemIcon(itemID)
	end
	local cached = (name ~= nil and name ~= "")
	if not cached then
		name = fallbackName or ("Item #" .. tostring(itemID))
		if itemID > 0 then
			if not PluribusHiveAtlasLoot._pendingItemIDs[itemID] then
				PluribusHiveAtlasLoot._pendingItemIDs[itemID] = 1
			end
			if PluribusHiveAtlasLoot.EnsurePendingPoll then
				PluribusHiveAtlasLoot:EnsurePendingPoll()
			end
		end
	end
	quality = tonumber(quality) or tonumber(fallbackQuality) or 3
	icon = icon or "Interface\\Icons\\INV_Misc_QuestionMark"
	return name, link, quality, icon, cached
end

local function GetQualityHex(q)
	if _G.PluribusUtils and _G.PluribusUtils.GetQualityColor then
		return _G.PluribusUtils:GetQualityColor(q)
	end
	local map = {
		[0] = "|cff9d9d9d",
		[1] = "|cffffffff",
		[2] = "|cff1eff00",
		[3] = "|cff0070dd",
		[4] = "|cffa335ee",
		[5] = "|cffff8000",
	}
	return map[tonumber(q) or 1] or "|cffffffff"
end

local function GetQualityRGB(q)
	if _G.PluribusUtils and _G.PluribusUtils.GetQualityRGB then
		return _G.PluribusUtils:GetQualityRGB(q)
	end
	local map = {
		[0] = { 0.62, 0.62, 0.62 },
		[1] = { 0.90, 0.90, 0.90 },
		[2] = { 0.12, 1.00, 0.00 },
		[3] = { 0.00, 0.44, 0.87 },
		[4] = { 0.64, 0.21, 0.93 },
		[5] = { 1.00, 0.50, 0.00 },
	}
	local c = map[tonumber(q) or 1] or map[1]
	return c[1], c[2], c[3]
end

local function BuildItemLinkSafe(itemID, fallbackName, quality)
	local name, link, q = GetItemDisplayData(itemID, fallbackName, quality)
	if link and link ~= "" then return link end
	local hex = GetQualityHex(q)
	return string.format("%s|Hitem:%d::::::::60:::::::|h[%s]|h|r", hex, tonumber(itemID) or 0, tostring(name))
end

-- ============================================================================
-- PERSISTENT DATABASE & MULTI-LIST WISHLISTS
-- ============================================================================
local function SyncWishlistOrder(db)
	local seen = {}
	local cleanOrder = {}
	for _, wid in ipairs(db.wishlistOrder) do
		if db.wishlists[wid] and not seen[wid] then
			seen[wid] = true
			table.insert(cleanOrder, wid)
		end
	end
	for wid in pairs(db.wishlists) do
		if not seen[wid] then
			seen[wid] = true
			table.insert(cleanOrder, wid)
		end
	end
	db.wishlistOrder = cleanOrder
end

function PluribusHiveAtlasLoot:GetDB()
	local root
	if _G.PluribusHive and _G.PluribusHive.GetDB then
		root = _G.PluribusHive:GetDB()
	else
		_G.PluribusAtlasLootFallbackDB = _G.PluribusAtlasLootFallbackDB or {}
		root = _G.PluribusAtlasLootFallbackDB
	end
	root.atlasLoot = root.atlasLoot or {}
	local db = root.atlasLoot
	db.prefs = db.prefs or {}
	if db.prefs.autoSelectInstance == nil then db.prefs.autoSelectInstance = true end
	if db.prefs.defaultClassFilter == nil then db.prefs.defaultClassFilter = "ALL" end
	if db.prefs.showDropRates == nil then db.prefs.showDropRates = true end
	if db.prefs.showGearUpgrade == nil then db.prefs.showGearUpgrade = true end
	if db.prefs.showAhPrice == nil then db.prefs.showAhPrice = true end
	if db.prefs.wishlistLootAlert == nil then db.prefs.wishlistLootAlert = true end

	db.wishlists = db.wishlists or {}
	local needsSync = (self._syncedWishlistDB ~= db) or (type(db.wishlistOrder) ~= "table") or (#db.wishlistOrder == 0)
	db.wishlistOrder = db.wishlistOrder or {}
	if not db.wishlists["default"] then
		db.wishlists["default"] = {
			id = "default",
			name = "BiS / Wunschliste",
			items = {},
		}
		table.insert(db.wishlistOrder, 1, "default")
		needsSync = true
	end
	if needsSync then
		SyncWishlistOrder(db)
		self._syncedWishlistDB = db
	end
	if not db.activeWishlistId or not db.wishlists[db.activeWishlistId] then
		db.activeWishlistId = db.wishlistOrder[1] or "default"
	end
	return db
end

function PluribusHiveAtlasLoot:GetActiveWishlist()
	local db = self:GetDB()
	return db.wishlists[db.activeWishlistId] or db.wishlists["default"]
end

function PluribusHiveAtlasLoot:GetWishlistItemCount(listId)
	local db = self:GetDB()
	local list = listId and db.wishlists[listId] or self:GetActiveWishlist()
	if not list or not list.items then return 0 end
	local n = 0
	for _ in pairs(list.items) do n = n + 1 end
	return n
end

function PluribusHiveAtlasLoot:GetTotalWishlistCount()
	local db = self:GetDB()
	local seen = {}
	local total = 0
	for _, list in pairs(db.wishlists) do
		for id in pairs(list.items or {}) do
			if not seen[id] then
				seen[id] = true
				total = total + 1
			end
		end
	end
	return total
end

function PluribusHiveAtlasLoot:IsItemWishlisted(itemID, listId, db, activeWL)
	itemID = tonumber(itemID)
	if not itemID or itemID <= 0 then return false end
	db = db or self:GetDB()
	if listId then
		local list = db.wishlists[listId]
		return list and list.items and list.items[itemID] ~= nil or false
	end
	local active = activeWL or (db.wishlists and db.wishlists[db.activeWishlistId]) or self:GetActiveWishlist()
	return active and active.items and active.items[itemID] ~= nil or false
end

function PluribusHiveAtlasLoot:GetWishlistListsForItem(itemID)
	itemID = tonumber(itemID)
	if not itemID or itemID <= 0 then return nil end
	local db = self:GetDB()
	local matched = {}
	for _, wid in ipairs(db.wishlistOrder) do
		local list = db.wishlists[wid]
		if list and list.items and list.items[itemID] then
			table.insert(matched, {
				id = wid,
				name = list.name,
				note = list.items[itemID].note,
			})
		end
	end
	return #matched > 0 and matched or nil
end

local _wlTimestampSeq = 0
local function SafeTimestamp()
	if type(time) == "function" then
		local t = time()
		if type(t) == "number" and t > 0 then
			return t
		end
	end
	if type(date) == "function" then
		local ok, s = pcall(date, "%s")
		local n = ok and tonumber(s) or nil
		if n and n > 0 then
			return n
		end
	end
	_wlTimestampSeq = _wlTimestampSeq + 1
	local gt = (type(GetTime) == "function" and tonumber(GetTime())) or 0
	return math.floor(gt) + _wlTimestampSeq
end

function PluribusHiveAtlasLoot:ToggleWishlistItem(itemID, listId, meta)
	itemID = tonumber(itemID)
	if not itemID or itemID <= 0 then return false end
	local db = self:GetDB()
	local list = (listId and db.wishlists[listId]) or self:GetActiveWishlist()
	if not list then return false end
	list.items = list.items or {}

	local displayName = (meta and meta.fallbackName) or select(1, GetItemDisplayData(itemID))
	if list.items[itemID] then
		list.items[itemID] = nil
		if _G.PluribusUIFramework and _G.PluribusUIFramework.ShowNotification then
			_G.PluribusUIFramework:ShowNotification("|cff94a3b8Aus '" .. list.name .. "' entfernt:|r " .. displayName, 2.0)
		end
		self:RefreshUI()
		return false
	else
		list.items[itemID] = {
			itemID = itemID,
			addedAt = SafeTimestamp(),
			note = (meta and meta.note) or "",
			fallbackName = (meta and meta.fallbackName) or displayName,
			quality = (meta and meta.quality) or select(3, GetItemDisplayData(itemID)) or 3,
			sourceText = (meta and meta.sourceText) or self:FormatPrimarySource(itemID) or "",
		}
		if _G.PluribusUIFramework and _G.PluribusUIFramework.ShowNotification then
			_G.PluribusUIFramework:ShowNotification("|cfffbbf24* Zu '" .. list.name .. "' hinzugefügt:|r " .. displayName, 2.2)
		end
		self:RefreshUI()
		return true
	end
end

function PluribusHiveAtlasLoot:SetWishlistItemNote(itemID, note, listId)
	itemID = tonumber(itemID)
	if not itemID then return end
	local db = self:GetDB()
	local list = (listId and db.wishlists[listId]) or self:GetActiveWishlist()
	if list and list.items and list.items[itemID] then
		list.items[itemID].note = tostring(note or ""):sub(1, 80)
		self:RefreshUI()
	end
end

function PluribusHiveAtlasLoot:CreateWishlist(name)
	local clean = tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if clean == "" then return nil end
	local db = self:GetDB()
	_wlTimestampSeq = _wlTimestampSeq + 1
	local id = "wl_" .. tostring(SafeTimestamp()) .. "_" .. tostring(_wlTimestampSeq) .. "_" .. tostring(math.random(100, 999))
	db.wishlists[id] = { id = id, name = clean:sub(1, 32), items = {} }
	table.insert(db.wishlistOrder, id)
	db.activeWishlistId = id
	self:RefreshUI()
	return id
end

function PluribusHiveAtlasLoot:RenameWishlist(listId, newName)
	local clean = tostring(newName or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if clean == "" then return false end
	local db = self:GetDB()
	local list = db.wishlists[listId or db.activeWishlistId]
	if not list then return false end
	list.name = clean:sub(1, 32)
	self:RefreshUI()
	return true
end

function PluribusHiveAtlasLoot:DeleteWishlist(listId)
	local db = self:GetDB()
	local target = listId or db.activeWishlistId
	if target == "default" or not db.wishlists[target] then return false end
	db.wishlists[target] = nil
	for i, wid in ipairs(db.wishlistOrder) do
		if wid == target then
			table.remove(db.wishlistOrder, i)
			break
		end
	end
	if db.activeWishlistId == target then
		db.activeWishlistId = db.wishlistOrder[1] or "default"
	end
	self:RefreshUI()
	return true
end

function PluribusHiveAtlasLoot:ExportWishlist(listId)
	local db = self:GetDB()
	local list = (listId and db.wishlists[listId]) or self:GetActiveWishlist()
	if not list then return "" end
	local parts = {}
	for id in pairs(list.items or {}) do
		table.insert(parts, "item:" .. tostring(id))
	end
	table.sort(parts)
	return table.concat(parts, ",")
end

function PluribusHiveAtlasLoot:ImportWishlist(rawText, listId)
	if type(rawText) ~= "string" or rawText == "" then return 0 end
	local db = self:GetDB()
	local list = (listId and db.wishlists[listId]) or self:GetActiveWishlist()
	if not list then return 0 end
	list.items = list.items or {}

	local added = 0
	local foundIDs = {}
	-- Support AtlasLoot format (item:19019), WoW hyperlinks (|Hitem:19019:...), and bare numeric IDs
	for idStr in rawText:gmatch("item:(%d+)") do
		local id = tonumber(idStr)
		if id and id > 0 then foundIDs[id] = true end
	end
	if next(foundIDs) == nil then
		for idStr in rawText:gmatch("(%d+)") do
			local id = tonumber(idStr)
			if id and id >= 100 and id <= 999999 then foundIDs[id] = true end
		end
	end

	for id in pairs(foundIDs) do
		if not list.items[id] then
			local n, _, q = GetItemDisplayData(id)
			list.items[id] = {
				itemID = id,
				addedAt = SafeTimestamp(),
				note = "",
				fallbackName = n,
				quality = q or 3,
				sourceText = self:FormatPrimarySource(id) or "",
			}
			added = added + 1
		end
	end
	self:RefreshUI()
	return added
end

-- ============================================================================
-- DATA QUERY, TOOLTIP SOURCE LOOKUP & GLOBAL SEARCH
-- ============================================================================
function PluribusHiveAtlasLoot:GetItemSources(itemID)
	itemID = tonumber(itemID)
	if not itemID or itemID <= 0 then return nil end
	local data = _G.PluribusHiveAtlasLootData
	local out = {}
	if data and data.GetItemSources then
		local src = data:GetItemSources(itemID)
		if src then
			for _, s in ipairs(src) do
				table.insert(out, s)
			end
		end
	end
	-- Also enrich with dynamic guild-discovered drops (1.60.1 custom items!)
	if #out == 0 and _G.PluribusHiveNetworkDB and _G.PluribusHiveNetworkDB.GetItem then
		local net = _G.PluribusHiveNetworkDB:GetItem(itemID)
		if net and net.source and net.source ~= "" then
			table.insert(out, {
				moduleKey = "learned",
				moduleName = "Gilden-DB",
				instKey = "learned",
				instName = "Gilden-Sichtung",
				bossKey = "learned",
				bossName = net.source,
				dropRate = "",
				slot = "",
			})
		end
	end
	return #out > 0 and out or nil
end

function PluribusHiveAtlasLoot:FormatPrimarySource(itemID)
	local sources = self:GetItemSources(itemID)
	if not sources or #sources == 0 then return nil end
	local s = sources[1]
	local ratePart = (s.dropRate and s.dropRate ~= "") and (" (" .. s.dropRate .. ")") or ""
	if s.instName and s.bossName and s.instName ~= s.bossName then
		return string.format("%s — %s%s", s.bossName, s.instName, ratePart)
	end
	return string.format("%s%s", s.bossName or s.instName or "AtlasLoot", ratePart)
end

function PluribusHiveAtlasLoot:SelectCurrentInstance()
	local data = _G.PluribusHiveAtlasLootData
	if not data or not data.FindInstanceForZone then return false end
	local candidates = {}
	if GetInstanceInfo then
		local ok, instName = pcall(GetInstanceInfo)
		if ok and instName and instName ~= "" then table.insert(candidates, instName) end
	end
	if GetRealZoneText then
		local z = GetRealZoneText()
		if z and z ~= "" then table.insert(candidates, z) end
	end
	if GetZoneText then
		local z = GetZoneText()
		if z and z ~= "" then table.insert(candidates, z) end
	end
	for _, zName in ipairs(candidates) do
		local modKey, instKey = data:FindInstanceForZone(zName)
		if modKey and instKey then
			self.activeModule = modKey
			self.activeInstance = instKey
			self.activePageIdx = 1
			self.searchQuery = ""
			return true, modKey, instKey
		end
	end
	return false
end

function PluribusHiveAtlasLoot:OpenToItem(itemID)
	local sources = self:GetItemSources(itemID)
	if sources and sources[1] and sources[1].moduleKey ~= "learned" then
		local s = sources[1]
		self.activeModule = s.moduleKey
		self.activeInstance = s.instKey
		self.searchQuery = ""
		local data = _G.PluribusHiveAtlasLootData
		local inst = data and data.MODULES[s.moduleKey] and data.MODULES[s.moduleKey].instances[s.instKey]
		self.activePageIdx = 1
		if inst and inst.pages then
			for idx, p in ipairs(inst.pages) do
				if p.key == s.bossKey then
					self.activePageIdx = idx
					break
				end
			end
		end
	end
	self:Open(self.activeModule, self.activeInstance, self.activePageIdx)
end

function PluribusHiveAtlasLoot:PassesFilters(itemID, fallbackName, quality, classToken)
	local q = tonumber(quality) or 1
	if self.qualityFilter and self.qualityFilter > 0 and q < self.qualityFilter then
		return false
	end
	if self.classFilter and self.classFilter ~= "ALL" then
		local wantClass = (self.classFilter == "PLAYER") and GetPlayerClassToken() or self.classFilter
		if classToken and classToken ~= "" and classToken ~= wantClass then
			return false
		end
	end
	if self.upgradesOnly then
		if not (_G.PluribusHiveGearJudge and _G.PluribusHiveGearJudge.EvaluateItem) then
			return false
		end
		local eval = _G.PluribusHiveGearJudge:EvaluateItem(itemID)
		if not eval or not eval.equippable or (tonumber(eval.pctDelta or eval.pct) or 0) <= 0.25 then
			return false
		end
	end
	return true
end

function PluribusHiveAtlasLoot:BuildSearchIndex(data)
	data = data or _G.PluribusHiveAtlasLootData
	if not data then return {} end
	if not data.indexed then data:BuildIndex() end
	if self._searchIndex and self._searchIndexDataRef == data then
		return self._searchIndex
	end
	local flat = {}
	for _, modKey in ipairs(data.MODULE_ORDER) do
		local mod = data.MODULES[modKey]
		if mod then
			for _, instKey in ipairs(mod.instanceOrder) do
				local inst = mod.instances[instKey]
				if inst then
					local instLow = (inst.name or ""):lower()
					for pIdx, page in ipairs(inst.pages or {}) do
						local bossLow = (page.name or ""):lower()
						for _, tup in ipairs(page.items or {}) do
							local itemID = tonumber(tup[1]) or 0
							flat[#flat + 1] = {
								itemID = itemID,
								fallbackName = tup[2],
								fbLow = (tup[2] or ""):lower(),
								quality = tup[3],
								slot = tup[4] or "",
								slotLow = (tup[4] or ""):lower(),
								dropRate = tup[5] or "",
								classToken = tup[6],
								moduleKey = modKey,
								moduleName = mod.name,
								instKey = instKey,
								instName = inst.name,
								instLow = instLow,
								pageIdx = pIdx,
								bossName = page.name,
								bossLow = bossLow,
								dedup = tostring(itemID) .. "_" .. instKey .. "_" .. tostring(pIdx),
							}
						end
					end
				end
			end
		end
	end
	self._searchIndex = flat
	self._searchIndexDataRef = data
	return flat
end

function PluribusHiveAtlasLoot:GlobalSearch(query)
	local q = tostring(query or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
	if q == "" then return {} end
	local data = _G.PluribusHiveAtlasLootData
	if not data then return {} end

	local flatIndex = self:BuildSearchIndex(data)
	local numericId = tonumber(q)
	local results = {}
	local seen = {}

	self._liveNameLowerCache = self._liveNameLowerCache or {}
	local liveCache = self._liveNameLowerCache

	for i = 1, #flatIndex do
		local entry = flatIndex[i]
		local itemID = entry.itemID
		local cachedLiveLow = liveCache[itemID]
		local hit = (numericId and itemID == numericId)
			or (entry.fbLow:find(q, 1, true) ~= nil)
			or (entry.slotLow:find(q, 1, true) ~= nil)
			or (entry.bossLow:find(q, 1, true) ~= nil)
			or (entry.instLow:find(q, 1, true) ~= nil)
			or (cachedLiveLow ~= nil and cachedLiveLow:find(q, 1, true) ~= nil)
		if hit then
			local liveName, _, liveQ = GetItemDisplayData(itemID, entry.fallbackName, entry.quality)
			if liveName and liveName ~= "" then
				liveCache[itemID] = liveName:lower()
			end
			if self:PassesFilters(itemID, entry.fallbackName, liveQ or entry.quality, entry.classToken) then
				local dedup = entry.dedup
				if not seen[dedup] then
					seen[dedup] = true
					results[#results + 1] = {
						itemID = itemID,
						fallbackName = entry.fallbackName,
						quality = liveQ or entry.quality or 3,
						slot = entry.slot,
						dropRate = entry.dropRate,
						classToken = entry.classToken,
						moduleKey = entry.moduleKey,
						moduleName = entry.moduleName,
						instKey = entry.instKey,
						instName = entry.instName,
						pageIdx = entry.pageIdx,
						bossName = entry.bossName,
					}
					if #results >= 80 then return results end
				end
			end
		end
	end

	-- Also search dynamic guild-learned HiveNetworkDB items (1.60.1 custom drops!)
	if #results < 80 and _G.PluribusHive and _G.PluribusHive.GetDB then
		local hdb = _G.PluribusHive:GetDB()
		local itemsTbl = hdb and hdb.networkDB and hdb.networkDB.items
		if type(itemsTbl) == "table" then
			for idKey, rec in pairs(itemsTbl) do
				local id = tonumber(idKey)
				if id and id > 0 and type(rec) == "table" then
					local nLow = tostring(rec.name or ""):lower()
					local sLow = tostring(rec.source or ""):lower()
					if (numericId and id == numericId) or nLow:find(q, 1, true) or sLow:find(q, 1, true) then
						local dedup = "net_" .. tostring(id)
						if not seen[dedup] and self:PassesFilters(id, rec.name, rec.quality or 3, nil) then
							seen[dedup] = true
							table.insert(results, {
								itemID = id,
								fallbackName = rec.name or ("Item #" .. id),
								quality = rec.quality or 3,
								slot = "Gilden-DB",
								dropRate = "",
								moduleKey = "learned",
								moduleName = "Gilden-DB",
								instKey = "learned",
								instName = "Gilden-Sichtung",
								pageIdx = 1,
								bossName = rec.source or "World / Custom Drop",
							})
							if #results >= 80 then break end
						end
					end
				end
			end
		end
	end

	return results
end

-- ============================================================================
-- WISHLIST DROP & LOOT ROLL ALERTS (Non-intrusive, Zero Taint)
-- ============================================================================
function PluribusHiveAtlasLoot:NotifyWishlistDrop(itemID, contextLabel)
	itemID = tonumber(itemID)
	if not itemID or itemID <= 0 then return end
	local db = self:GetDB()
	if db.prefs.wishlistLootAlert == false then return end

	local lists = self:GetWishlistListsForItem(itemID)
	if not lists or #lists == 0 then return end

	local now = GetTime and GetTime() or 0
	if (now - (self._lastLootAlertAt[itemID] or 0)) < 8 then return end
	self._lastLootAlertAt[itemID] = now

	local listNames = {}
	for _, l in ipairs(lists) do table.insert(listNames, l.name) end
	local name, _, q = GetItemDisplayData(itemID)
	local msg = string.format("|cfffbbf24* AtlasLoot Wunschliste (%s):|r %s%s|r %s",
		table.concat(listNames, ", "), GetQualityHex(q), name, contextLabel or "ist gedroppt!")
	if _G.PluribusUIFramework and _G.PluribusUIFramework.ShowNotification then
		_G.PluribusUIFramework:ShowNotification(msg, 5.5)
	end
	if PlaySound then
		pcall(PlaySound, 8959) -- Raid warning / loot chime
	end
end

-- ============================================================================
-- IMPORT / EXPORT & NEW WISHLIST MODAL
-- ============================================================================
function PluribusHiveAtlasLoot:OpenWishlistModal(mode)
	local UI = _G.PluribusUIFramework
	if not UI then return end
	if not self.importModal then
		local modal = UI:CreateFrame("PluribusAtlasLootModal", UIParent, 440, 270, "AtlasLoot Wunschliste", "Import / Export / Verwalten")
		modal:SetPoint("CENTER")
		modal:SetFrameStrata("DIALOG")
		modal:Hide()

		local infoLbl = UI:CreateLabel(modal, "", 0.80, 0.88, 0.96, "GameFontHighlightSmall")
		infoLbl:SetPoint("TOPLEFT", modal, "TOPLEFT", 16, -46)
		infoLbl:SetWidth(408)
		modal.infoLbl = infoLbl

		local boxBg = UI:CreateCard(modal, 408, 134)
		boxBg:SetPoint("TOPLEFT", modal, "TOPLEFT", 16, -72)
		boxBg:SetPoint("BOTTOMRIGHT", modal, "BOTTOMRIGHT", -16, 48)

		local editBox = CreateFrame("EditBox", "PluribusAtlasLootModalEdit", boxBg)
		editBox:SetMultiLine(true)
		editBox:SetAutoFocus(true)
		editBox:SetFontObject(ChatFontNormal)
		editBox:SetPoint("TOPLEFT", boxBg, "TOPLEFT", 8, -8)
		editBox:SetPoint("BOTTOMRIGHT", boxBg, "BOTTOMRIGHT", -8, 8)
		editBox:SetScript("OnEscapePressed", function(selfBox) selfBox:ClearFocus(); modal:Hide() end)
		modal.editBox = editBox

		local okBtn = UI:CreateButton(modal, "Übernehmen", 140, 26, function()
			local m = modal._mode
			local txt = modal.editBox:GetText() or ""
			if m == "import" then
				local cnt = PluribusHiveAtlasLoot:ImportWishlist(txt)
				UI:ShowNotification("|cff4ade80" .. tostring(cnt) .. " Item(s) in die Wunschliste importiert!|r", 2.5)
				modal:Hide()
			elseif m == "create" then
				if PluribusHiveAtlasLoot:CreateWishlist(txt) then
					UI:ShowNotification("|cff4ade80Wunschliste '" .. txt .. "' erstellt.|r", 2.0)
					modal:Hide()
				end
			elseif m == "rename" then
				if PluribusHiveAtlasLoot:RenameWishlist(nil, txt) then
					UI:ShowNotification("|cff4ade80Wunschliste umbenannt.|r", 2.0)
					modal:Hide()
				end
			elseif m == "note" and modal._noteItemID then
				PluribusHiveAtlasLoot:SetWishlistItemNote(modal._noteItemID, txt)
				UI:ShowNotification("|cff4ade80Notiz gespeichert.|r", 2.0)
				modal:Hide()
			else
				modal:Hide()
			end
		end, true)
		okBtn:SetPoint("BOTTOMRIGHT", modal, "BOTTOMRIGHT", -22, 14)
		modal.okBtn = okBtn

		local cancelBtn = UI:CreateButton(modal, "Schließen", 96, 26, function()
			modal:Hide()
		end)
		cancelBtn:SetPoint("RIGHT", okBtn, "LEFT", -8, 0)

		if UI.MakeResizable then
			UI:MakeResizable(modal, {
				storageKey = "PluribusAtlasLootModal",
				minWidth = 340,
				minHeight = 200,
				maxWidth = 920,
				maxHeight = 680,
				defaultWidth = 440,
				defaultHeight = 270,
				onResize = function(nw)
					if modal.infoLbl then modal.infoLbl:SetWidth(math.max(300, nw - 32)) end
				end,
			})
		end

		self.importModal = modal
	end

	local modal = self.importModal
	modal._mode = mode
	modal._noteItemID = nil
	if mode == "export" then
		local wl = self:GetActiveWishlist()
		modal.infoLbl:SetText("AtlasLoot Export für |cfffbbf24" .. (wl and wl.name or "Wunschliste") .. "|r — Strg+A & Strg+C zum Kopieren:")
		modal.editBox:SetText(self:ExportWishlist())
		modal.editBox:HighlightText()
		modal.okBtn:SetText("Fertig")
	elseif mode == "import" then
		modal.infoLbl:SetText("AtlasLoot Import — Füge item:IDs (z.B. item:19019,item:17182) oder Item-Nummern ein:")
		modal.editBox:SetText("")
		modal.okBtn:SetText("Importieren")
	elseif mode == "create" then
		modal.infoLbl:SetText("Name für neue Wunschliste eingeben (z.B. Tank BiS, PvP, Twink):")
		modal.editBox:SetText("")
		modal.okBtn:SetText("Erstellen")
	elseif mode == "rename" then
		local wl = self:GetActiveWishlist()
		modal.infoLbl:SetText("Neuen Namen für Wunschliste eingeben:")
		modal.editBox:SetText(wl and wl.name or "")
		modal.editBox:HighlightText()
		modal.okBtn:SetText("Umbenennen")
	end
	modal:Show()
	modal.editBox:SetFocus()
end

function PluribusHiveAtlasLoot:OpenNoteModal(itemID, currentNote)
	self:OpenWishlistModal("note")
	if self.importModal then
		self.importModal._mode = "note"
		self.importModal._noteItemID = tonumber(itemID)
		local n = select(1, GetItemDisplayData(itemID))
		self.importModal.infoLbl:SetText("Notiz für |cfffbbf24" .. tostring(n) .. "|r (z.B. 'Prio 1', 'Mit Gilde farmen'):")
		self.importModal.editBox:SetText(currentNote or "")
		self.importModal.editBox:HighlightText()
		self.importModal.okBtn:SetText("Speichern")
	end
end

-- ============================================================================
-- OBSIDIAN ATLASLOOT BROWSER WINDOW
-- ============================================================================
function PluribusHiveAtlasLoot:CreateFrame()
	if self.frame then return self.frame end
	local UI = _G.PluribusUIFramework
	if not UI then return nil end

	local data = _G.PluribusHiveAtlasLootData
	if data and not data.indexed then data:BuildIndex() end

	local f = UI:CreateFrame("PluribusAtlasLootFrame", UIParent, 840, 560, "Pluribus AtlasLoot", "Dungeons · Raids · Sets · PvP · Fraktionen · Berufe · Wunschlisten")
	f:SetPoint("CENTER")
	f:Hide()

	-- Header quick buttons: Current Instance + Settings
	if f.header and f.closeBtn then
		local setBtn = UI:CreateButton(f.header, "Optionen", 72, 22, function()
			if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then
				_G.PluribusSettingsPanel:Open("AtlasLoot & Drops")
			end
		end)
		setBtn:SetPoint("RIGHT", f.headerRightAnchor or f.closeBtn, "LEFT", -6, 0)

		local curBtn = UI:CreateButton(f.header, "Aktuelle Instanz", 112, 22, function()
			local ok = PluribusHiveAtlasLoot:SelectCurrentInstance()
			if ok then
				if f.searchBox then f.searchBox:SetText("") end
				PluribusHiveAtlasLoot:RefreshUI()
			else
				UI:ShowNotification("|cff94a3b8Du bist aktuell in keinem erkannten Dungeon/Raid.|r", 2.2)
			end
		end, true)
		curBtn:SetPoint("RIGHT", setBtn, "LEFT", -6, 0)
	end

	-- 1. Top Module Tab Bar (8 tabs)
	local tabBar = CreateFrame("Frame", nil, f)
	tabBar:SetSize(816, 26)
	tabBar:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -46)
	f.modTabs = {}

	local tabDefs = {
		{ key = "dungeons",    label = "Dungeons",   w = 88 },
		{ key = "raids",       label = "Raids",      w = 72 },
		{ key = "worldbosses", label = "Weltbosse",  w = 88 },
		{ key = "collections", label = "Sets",       w = 68 },
		{ key = "pvp",         label = "PvP",        w = 62 },
		{ key = "factions",    label = "Fraktionen", w = 92 },
		{ key = "crafting",    label = "Berufe",     w = 76 },
		{ key = "wishlist",    label = "* Wunschliste", w = 128 },
	}
	local tx = 0
	for _, td in ipairs(tabDefs) do
		local btn = UI:CreateButton(tabBar, td.label, td.w, 24, function()
			PluribusHiveAtlasLoot.activeModule = td.key
			PluribusHiveAtlasLoot.searchQuery = ""
			if f.searchBox then f.searchBox:SetText("") end
			if td.key ~= "wishlist" and data and data.MODULES[td.key] then
				local mod = data.MODULES[td.key]
				if not mod.instances[PluribusHiveAtlasLoot.activeInstance] then
					PluribusHiveAtlasLoot.activeInstance = mod.instanceOrder[1]
					PluribusHiveAtlasLoot.activePageIdx = 1
				end
			end
			PluribusHiveAtlasLoot:RefreshUI()
		end)
		btn:SetPoint("TOPLEFT", tabBar, "TOPLEFT", tx, 0)
		f.modTabs[td.key] = btn
		tx = tx + td.w + 4
	end

	-- 2. Global Search & Filter Strip
	local filterBar = UI:CreateCard(f, 816, 34)
	filterBar:SetPoint("TOPLEFT", tabBar, "BOTTOMLEFT", 0, -4)
	filterBar:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, -76)

	local sLbl = UI:CreateLabel(filterBar, "|cff38bdf8Suche:|r", 1, 1, 1, "GameFontHighlightSmall")
	sLbl:SetPoint("LEFT", filterBar, "LEFT", 8, 0)

	local searchBox = UI:CreateInputBox(filterBar, 232, 22, nil, "item")
	searchBox:SetPoint("LEFT", sLbl, "RIGHT", 6, 0)
	local searchDebounce = nil
	searchBox:HookScript("OnTextChanged", function(selfBox, userInput)
		if not userInput then return end
		local txt = selfBox:GetText() or ""
		PluribusHiveAtlasLoot.searchQuery = txt
		if C_Timer and C_Timer.After then
			if searchDebounce then searchDebounce = false end
			local token = {}
			searchDebounce = token
			C_Timer.After(0.18, function()
				if searchDebounce == token then
					PluribusHiveAtlasLoot:RefreshUI()
				end
			end)
		else
			PluribusHiveAtlasLoot:RefreshUI()
		end
	end)
	f.searchBox = searchBox

	local clrSearchBtn = UI:CreateButton(filterBar, "X", 22, 22, function()
		PluribusHiveAtlasLoot.searchQuery = ""
		searchBox:SetText("")
		searchBox:ClearFocus()
		PluribusHiveAtlasLoot:RefreshUI()
	end)
	clrSearchBtn:SetPoint("LEFT", searchBox, "RIGHT", 4, 0)

	local classBtn = UI:CreateButton(filterBar, "Klasse: Alle", 128, 22, function()
		local curIdx = 1
		for i, tok in ipairs(CLASS_ORDER) do
			if tok == PluribusHiveAtlasLoot.classFilter then curIdx = i; break end
		end
		local nextIdx = (curIdx % #CLASS_ORDER) + 1
		PluribusHiveAtlasLoot.classFilter = CLASS_ORDER[nextIdx]
		PluribusHiveAtlasLoot:RefreshUI()
	end)
	classBtn:SetPoint("LEFT", clrSearchBtn, "RIGHT", 8, 0)
	f.classBtn = classBtn

	local qualBtn = UI:CreateButton(filterBar, "Qualität: Alle", 118, 22, function()
		local curIdx = 1
		for i, qf in ipairs(QUALITY_FILTERS) do
			if qf.val == PluribusHiveAtlasLoot.qualityFilter then curIdx = i; break end
		end
		local nextIdx = (curIdx % #QUALITY_FILTERS) + 1
		PluribusHiveAtlasLoot.qualityFilter = QUALITY_FILTERS[nextIdx].val
		PluribusHiveAtlasLoot:RefreshUI()
	end)
	qualBtn:SetPoint("LEFT", classBtn, "RIGHT", 6, 0)
	f.qualBtn = qualBtn

	local upgBtn = UI:CreateButton(filterBar, "Nur Upgrades", 104, 22, function()
		PluribusHiveAtlasLoot.upgradesOnly = not PluribusHiveAtlasLoot.upgradesOnly
		PluribusHiveAtlasLoot:RefreshUI()
	end)
	upgBtn:SetPoint("LEFT", qualBtn, "RIGHT", 6, 0)
	f.upgBtn = upgBtn

	local statsLbl = UI:CreateLabel(filterBar, "", 0.65, 0.76, 0.88, "GameFontHighlightSmall")
	statsLbl:SetPoint("RIGHT", filterBar, "RIGHT", -8, 0)
	f.statsLbl = statsLbl

	-- 3. Left Navigation Rail (Instances & Bosses / Wishlists)
	local leftCard = UI:CreateCard(f, 226, 434)
	leftCard:SetPoint("TOPLEFT", filterBar, "BOTTOMLEFT", 0, -6)
	leftCard:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 12)
	local leftScroll = UI:CreateScrollFrame(leftCard, "PluribusAtlasLootNavScroll", 214, 422)
	leftScroll:SetPoint("TOPLEFT", leftCard, "TOPLEFT", 6, -6)
	leftScroll:SetPoint("BOTTOMRIGHT", leftCard, "BOTTOMRIGHT", -24, 6)
	f.navContent = leftScroll.content

	-- 4. Right Loot Content Card
	local rightCard = UI:CreateCard(f, 584, 434)
	rightCard:SetPoint("TOPLEFT", leftCard, "TOPRIGHT", 6, 0)
	rightCard:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 12)

	-- Page Header inside Right Card
	local pageHdr = CreateFrame("Frame", nil, rightCard)
	pageHdr:SetHeight(40)
	pageHdr:SetPoint("TOPLEFT", rightCard, "TOPLEFT", 8, -6)
	pageHdr:SetPoint("TOPRIGHT", rightCard, "TOPRIGHT", -8, -6)

	local pageTitle = UI:CreateLabel(pageHdr, "", 0.22, 0.74, 0.97, "GameFontNormal")
	pageTitle:SetPoint("TOPLEFT", pageHdr, "TOPLEFT", 2, -2)
	pageTitle:SetWidth(370)
	if pageTitle.SetJustifyH then pageTitle:SetJustifyH("LEFT") end
	f.pageTitle = pageTitle

	local pageSub = UI:CreateLabel(pageHdr, "", 0.68, 0.78, 0.88, "GameFontHighlightSmall")
	pageSub:SetPoint("TOPLEFT", pageTitle, "BOTTOMLEFT", 0, -3)
	pageSub:SetWidth(370)
	if pageSub.SetJustifyH then pageSub:SetJustifyH("LEFT") end
	f.pageSub = pageSub

	local nextBtn = UI:CreateButton(pageHdr, "Weiter >", 76, 22, function()
		PluribusHiveAtlasLoot:StepPage(1)
	end)
	nextBtn:SetPoint("TOPRIGHT", pageHdr, "TOPRIGHT", 0, -4)
	f.nextBtn = nextBtn

	local prevBtn = UI:CreateButton(pageHdr, "< Zurück", 76, 22, function()
		PluribusHiveAtlasLoot:StepPage(-1)
	end)
	prevBtn:SetPoint("RIGHT", nextBtn, "LEFT", -4, 0)
	f.prevBtn = prevBtn

	-- Bottom Compare / Shortcut Bar
	local compareBar = UI:CreateCard(rightCard, 568, 56)
	compareBar:SetPoint("BOTTOMLEFT", rightCard, "BOTTOMLEFT", 8, 8)
	compareBar:SetPoint("BOTTOMRIGHT", rightCard, "BOTTOMRIGHT", -8, 8)
	f.compareBar = compareBar

	-- Loot Scroll Area
	local lootScroll = UI:CreateScrollFrame(rightCard, "PluribusAtlasLootItemsScroll", 568, 314)
	lootScroll:SetPoint("TOPLEFT", pageHdr, "BOTTOMLEFT", 0, -4)
	lootScroll:SetPoint("BOTTOMRIGHT", compareBar, "TOPRIGHT", -18, 6)
	f.lootScroll = lootScroll
	f.lootContent = lootScroll.content

	if UI.MakeResizable then
		UI:MakeResizable(f, {
			storageKey = "PluribusAtlasLootFrame",
			minWidth = 740,
			minHeight = 440,
			maxWidth = 1440,
			maxHeight = 960,
			defaultWidth = 840,
			defaultHeight = 560,
			onResize = function(nw, nh, isFinal)
				if f.lootScroll and f.lootScroll.content then
					f.lootScroll.content:SetWidth(math.max(460, nw - 296))
				end
				if isFinal and f:IsVisible() then
					PluribusHiveAtlasLoot:RefreshUI()
				end
			end,
		})
	end

	-- Live GET_ITEM_INFO_RECEIVED debounced refresh (guarded for legacy clients) + throttled poll fallback
	pcall(f.RegisterEvent, f, "GET_ITEM_INFO_RECEIVED")
	f:SetScript("OnEvent", function(selfF, ev, arg1)
		if ev == "GET_ITEM_INFO_RECEIVED" and selfF:IsVisible() then
			local id = tonumber(arg1)
			if id and PluribusHiveAtlasLoot._pendingItemIDs[id] then
				PluribusHiveAtlasLoot._pendingItemIDs[id] = nil
				if next(PluribusHiveAtlasLoot._pendingItemIDs) == nil and selfF.SetScript then
					selfF:SetScript("OnUpdate", nil)
				end
				if not PluribusHiveAtlasLoot._refreshTimer then
					PluribusHiveAtlasLoot._refreshTimer = true
					if _G.PluribusCore and _G.PluribusCore.After then
						_G.PluribusCore:After(0.25, function()
							PluribusHiveAtlasLoot._refreshTimer = false
							if selfF:IsVisible() then
								PluribusHiveAtlasLoot:RefreshUI()
							end
						end)
					elseif C_Timer and C_Timer.After then
						C_Timer.After(0.25, function()
							PluribusHiveAtlasLoot._refreshTimer = false
							if selfF:IsVisible() then
								PluribusHiveAtlasLoot:RefreshUI()
							end
						end)
					else
						PluribusHiveAtlasLoot._refreshTimer = false
						PluribusHiveAtlasLoot:RefreshUI()
					end
				end
			end
		end
	end)
	if f.HookScript then
		pcall(f.HookScript, f, "OnHide", function(selfF)
			if selfF.SetScript then
				selfF:SetScript("OnUpdate", nil)
			end
		end)
		pcall(f.HookScript, f, "OnShow", function()
			PluribusHiveAtlasLoot:EnsurePendingPoll()
		end)
	end

	self.frame = f
	return f
end

function PluribusHiveAtlasLoot:EnsurePendingPoll()
	local f = self.frame
	if not f or not f.SetScript or not f:IsVisible() then return end
	if next(self._pendingItemIDs) == nil then
		f:SetScript("OnUpdate", nil)
		return
	end
	if f.GetScript and f:GetScript("OnUpdate") then return end
	local elapsedAcc = 0
	f:SetScript("OnUpdate", function(selfF, dt)
		elapsedAcc = elapsedAcc + (dt or 0)
		if elapsedAcc < 0.35 then return end
		elapsedAcc = 0
		if not selfF:IsVisible() or next(PluribusHiveAtlasLoot._pendingItemIDs) == nil then
			selfF:SetScript("OnUpdate", nil)
			return
		end
		local resolvedAny = false
		local toClear = {}
		for id, tries in pairs(PluribusHiveAtlasLoot._pendingItemIDs) do
			local n
			if _G.PluribusUtils and _G.PluribusUtils.GetItemInfo then
				n = _G.PluribusUtils:GetItemInfo(id)
			elseif GetItemInfo then
				n = GetItemInfo(id)
			elseif C_Item and C_Item.GetItemInfo then
				local ok, cn = pcall(C_Item.GetItemInfo, id)
				if ok then n = cn end
			end
			if n and n ~= "" then
				toClear[id] = true
				resolvedAny = true
			else
				local nextTries = (tonumber(tries) or 1) + 1
				if nextTries > 10 then
					toClear[id] = true
				else
					PluribusHiveAtlasLoot._pendingItemIDs[id] = nextTries
				end
			end
		end
		for id in pairs(toClear) do
			PluribusHiveAtlasLoot._pendingItemIDs[id] = nil
		end
		if next(PluribusHiveAtlasLoot._pendingItemIDs) == nil then
			selfF:SetScript("OnUpdate", nil)
		end
		if resolvedAny and selfF:IsVisible() then
			PluribusHiveAtlasLoot:RefreshUI()
		end
	end)
end

function PluribusHiveAtlasLoot:StepPage(delta)
	local data = _G.PluribusHiveAtlasLootData
	local mod = data and data.MODULES[self.activeModule]
	local inst = mod and mod.instances[self.activeInstance]
	if not inst or not inst.pages or #inst.pages == 0 then return end
	local n = #inst.pages
	local idx = ((self.activePageIdx - 1 + delta) % n) + 1
	self.activePageIdx = idx
	self:RefreshUI()
end

function PluribusHiveAtlasLoot:RenderCompareBar()
	local f = self.frame
	local UI = _G.PluribusUIFramework
	if not f or not f.compareBar or not UI then return end
	local bar = f.compareBar
	UI:ClearContainer(bar)

	if not self.compareItemA and not self.compareItemB then
		local hint = UI:CreateLabel(bar,
			"|cff38bdf8Klick-Tipps:|r  |cffcbd5e1Hover|r Tooltip  ·  |cffcbd5e1Shift+Klick|r Chat-Link  ·  |cffcbd5e1Strg+Klick|r Anprobe (Dressing Room)  ·  |cffcbd5e1Alt+Klick|r * Wunschliste  ·  |cffcbd5e1[Vgl]|r Vergleich",
			0.74, 0.82, 0.92, "GameFontHighlightSmall")
		hint:SetPoint("LEFT", bar, "LEFT", 10, 0)
		hint:SetWidth(548)
		return
	end

	local function RenderSlot(xOff, slotLabel, itemID, clearFn)
		local slotW = 248
		local holder = CreateFrame("Button", nil, bar)
		holder:SetSize(slotW, 44)
		holder:SetPoint("LEFT", bar, "LEFT", xOff, 0)
		if not itemID then
			local e = UI:CreateLabel(holder, "|cff64748b" .. slotLabel .. ": Klicke [Vgl] bei einem 2. Item|r", nil, nil, nil, "GameFontHighlightSmall")
			e:SetPoint("LEFT", holder, "LEFT", 4, 0)
			return
		end
		local name, _, q, icon = GetItemDisplayData(itemID)
		local tex = holder:CreateTexture(nil, "ARTWORK")
		tex:SetSize(30, 30)
		tex:SetPoint("LEFT", holder, "LEFT", 2, 0)
		tex:SetTexture(icon)
		local nLbl = UI:CreateLabel(holder, GetQualityHex(q) .. tostring(name):sub(1, 24) .. "|r", nil, nil, nil, "GameFontHighlightSmall")
		nLbl:SetPoint("TOPLEFT", tex, "TOPRIGHT", 6, -1)

		local evalTxt = self:FormatPrimarySource(itemID) or ""
		if _G.PluribusHiveGearJudge and _G.PluribusHiveGearJudge.EvaluateItem then
			local ev = _G.PluribusHiveGearJudge:EvaluateItem(itemID)
			if ev and ev.equippable then
				local pct = tonumber(ev.pctDelta or ev.pct) or 0
				local col = (pct > 0.25 and "|cff4ade80") or (pct < -0.25 and "|cfff87171") or "|cff94a3b8"
				evalTxt = string.format("%s%+.1f%%|r · %s", col, pct, evalTxt:sub(1, 22))
			end
		end
		local sLbl = UI:CreateLabel(holder, "|cff94a3b8" .. evalTxt:sub(1, 34) .. "|r", nil, nil, nil, "GameFontHighlightSmall")
		sLbl:SetPoint("BOTTOMLEFT", tex, "BOTTOMRIGHT", 6, 1)

		holder:SetScript("OnEnter", function(selfBtn)
			if GameTooltip and _G.PluribusUtils then
				GameTooltip:SetOwner(selfBtn, "ANCHOR_TOP")
				_G.PluribusUtils:SetTooltipItem(GameTooltip, itemID)
				GameTooltip:Show()
			end
		end)
		holder:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		holder:SetScript("OnClick", function() clearFn() end)
	end

	RenderSlot(8, "Vergleich A", self.compareItemA, function()
		self.compareItemA = self.compareItemB
		self.compareItemB = nil
		self:RenderCompareBar()
	end)
	RenderSlot(260, "Vergleich B", self.compareItemB, function()
		self.compareItemB = nil
		self:RenderCompareBar()
	end)

	local clrBtn = UI:CreateButton(bar, "Leeren", 52, 22, function()
		self.compareItemA = nil
		self.compareItemB = nil
		self:RenderCompareBar()
	end)
	clrBtn:SetPoint("RIGHT", bar, "RIGHT", -6, 0)
end

local _subPartsScratch = {}

local function HideLootPool(parent)
	if not parent then return end
	local pool = parent._plbLootRowPool
	if pool then
		for i = 1, #pool do
			pool[i]:Hide()
		end
	end
	if parent._plbLootEmptyLbl then
		parent._plbLootEmptyLbl:Hide()
	end
end

local function ShowLootEmptyMessage(parent, UI, text, lootW, yOff)
	local lbl = parent._plbLootEmptyLbl
	if not lbl then
		lbl = UI:CreateLabel(parent, text, 0.72, 0.80, 0.90)
		parent._plbLootEmptyLbl = lbl
	end
	lbl:ClearAllPoints()
	lbl:SetPoint("TOPLEFT", parent, "TOPLEFT", 10, yOff or -14)
	lbl:SetWidth((lootW or 546) - 20)
	lbl:SetText(text)
	lbl:Show()
	return lbl
end

local function AcquirePooledLootRow(parent, idx, rowW, UI)
	local pool = parent._plbLootRowPool
	if not pool then
		pool = {}
		parent._plbLootRowPool = pool
	end
	local row = pool[idx]
	if row then
		return row
	end

	row = UI:CreateListRow(parent, rowW, 42, idx, nil)
	row:RegisterForClicks("LeftButtonUp", "RightButtonUp")

	-- Icon with quality border (created once per pooled row)
	local iconBg = CreateFrame("Frame", nil, row, BackdropTemplateMixin and "BackdropTemplate" or nil)
	iconBg:SetSize(34, 34)
	iconBg:SetPoint("LEFT", row, "LEFT", 5, 0)
	local iconTex = iconBg:CreateTexture(nil, "ARTWORK")
	iconTex:SetPoint("TOPLEFT", iconBg, "TOPLEFT", 2, -2)
	iconTex:SetPoint("BOTTOMRIGHT", iconBg, "BOTTOMRIGHT", -2, 2)
	iconTex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	row._iconBg = iconBg
	row._iconTex = iconTex

	-- Item Name + Subline labels (created once per pooled row)
	local nameLbl = UI:CreateLabel(row, "", 1, 1, 1, "GameFontNormal")
	nameLbl:SetPoint("TOPLEFT", iconBg, "TOPRIGHT", 8, -2)
	if nameLbl.SetJustifyH then nameLbl:SetJustifyH("LEFT") end
	if nameLbl.SetWordWrap then nameLbl:SetWordWrap(false) end
	row._nameLbl = nameLbl

	local subLbl = UI:CreateLabel(row, "", 0.72, 0.80, 0.90, "GameFontHighlightSmall")
	subLbl:SetPoint("BOTTOMLEFT", iconBg, "BOTTOMRIGHT", 8, 2)
	if subLbl.SetJustifyH then subLbl:SetJustifyH("LEFT") end
	if subLbl.SetWordWrap then subLbl:SetWordWrap(false) end
	row._subLbl = subLbl

	-- Action buttons (created once per pooled row, reading mutable row._* metadata)
	local starBtn = UI:CreateButton(row, "-", 26, 24, function()
		local id = row._itemID
		if not id then return end
		PluribusHiveAtlasLoot:ToggleWishlistItem(id, nil, {
			fallbackName = row._name,
			quality = row._quality,
			sourceText = row._sourceText or PluribusHiveAtlasLoot:FormatPrimarySource(id),
		})
	end, false)
	starBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)
	row._starBtn = starBtn

	local cmpBtn = UI:CreateButton(row, "Vgl", 34, 24, function()
		local id = row._itemID
		if not id then return end
		if not PluribusHiveAtlasLoot.compareItemA or PluribusHiveAtlasLoot.compareItemA == id then
			PluribusHiveAtlasLoot.compareItemA = id
		else
			PluribusHiveAtlasLoot.compareItemB = id
		end
		PluribusHiveAtlasLoot:RenderCompareBar()
	end)
	cmpBtn:SetPoint("RIGHT", starBtn, "LEFT", -4, 0)
	row._cmpBtn = cmpBtn

	local noteBtn = UI:CreateButton(row, "Notiz", 44, 24, function()
		if row._itemID then
			PluribusHiveAtlasLoot:OpenNoteModal(row._itemID, row._note)
		end
	end)
	noteBtn:SetPoint("RIGHT", cmpBtn, "LEFT", -4, 0)
	row._noteBtn = noteBtn

	local todoBtn = UI:CreateButton(row, "+ToDo", 46, 24, function()
		local id = row._itemID
		if not id then return end
		if _G.PluribusHiveProfessions and _G.PluribusHiveProfessions.AddNeededMaterial then
			_G.PluribusHiveProfessions:AddNeededMaterial(id, 1)
			local uiFw = _G.PluribusUIFramework
			if uiFw and uiFw.ShowNotification then
				uiFw:ShowNotification("|cff4ade80Zur To-Do Liste hinzugefügt:|r " .. tostring(row._name or ""), 2.2)
			end
		end
	end)
	todoBtn:SetPoint("RIGHT", cmpBtn, "LEFT", -4, 0)
	row._todoBtn = todoBtn

	local gLbl = UI:CreateLabel(row, "", 1, 1, 1, "GameFontHighlightSmall")
	gLbl:SetPoint("RIGHT", todoBtn, "LEFT", -8, 0)
	row._gLbl = gLbl

	-- Full AtlasLoot Tooltip + Click Interactions (wired once per pooled row)
	row:SetScript("OnEnter", function(selfRow)
		if GameTooltip and _G.PluribusUtils and selfRow._itemID then
			GameTooltip:SetOwner(selfRow, "ANCHOR_RIGHT")
			_G.PluribusUtils:SetTooltipItem(GameTooltip, selfRow._itemID)
			GameTooltip:Show()
		end
	end)
	row:SetScript("OnLeave", function()
		if GameTooltip then GameTooltip:Hide() end
	end)
	row:SetScript("OnClick", function(selfRow, button)
		local id = selfRow._itemID
		if not id then return end
		local itemLink = BuildItemLinkSafe(id, selfRow._name, selfRow._quality)
		if IsShiftKeyDown and IsShiftKeyDown() then
			if ChatEdit_InsertLink then
				pcall(ChatEdit_InsertLink, itemLink)
			elseif _G.ChatFrame1EditBox and _G.ChatFrame1EditBox:IsShown() then
				_G.ChatFrame1EditBox:Insert(itemLink)
			end
			return
		end
		if IsControlKeyDown and IsControlKeyDown() then
			if DressUpItemLink then
				pcall(DressUpItemLink, itemLink)
			end
			return
		end
		if IsAltKeyDown and IsAltKeyDown() then
			PluribusHiveAtlasLoot:ToggleWishlistItem(id, nil, {
				fallbackName = selfRow._name,
				quality = selfRow._quality,
				sourceText = selfRow._sourceText or PluribusHiveAtlasLoot:FormatPrimarySource(id),
			})
			return
		end
		if button == "RightButton" then
			if (selfRow._isSearchMode or selfRow._isWishlistMode) and selfRow._moduleKey and selfRow._moduleKey ~= "learned" then
				PluribusHiveAtlasLoot:OpenToItem(id)
			elseif _G.PluribusMarket and _G.PluribusMarket.OpenShoppingForItem and _G.AuctionFrame and _G.AuctionFrame:IsShown() then
				_G.PluribusMarket:OpenShoppingForItem(selfRow._name)
			else
				PluribusHiveAtlasLoot:ToggleWishlistItem(id, nil, {
					fallbackName = selfRow._name,
					quality = selfRow._quality,
					sourceText = selfRow._sourceText or PluribusHiveAtlasLoot:FormatPrimarySource(id),
				})
			end
		end
	end)

	pool[idx] = row
	return row
end

function PluribusHiveAtlasLoot:RenderLootRow(parent, y, rowW, idx, entry, isWishlistMode, isSearchMode, db, activeWL)
	local UI = _G.PluribusUIFramework
	local itemID = tonumber(entry.itemID) or 0
	local name, link, quality, icon = GetItemDisplayData(itemID, entry.fallbackName, entry.quality)
	db = db or self:GetDB()
	local isWish = self:IsItemWishlisted(itemID, nil, db, activeWL)

	local row = AcquirePooledLootRow(parent, idx, rowW, UI)
	row:ClearAllPoints()
	row:SetSize(rowW, 42)
	row:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, y)
	if UI and UI.palette and UI.ApplyBackdrop then
		local p = UI.palette
		local base = (idx % 2 == 0) and p.rowAlt or p.panel
		UI:ApplyBackdrop(row, base[1], base[2], base[3], base[4], p.border[1], p.border[2], p.border[3], 0.35)
	end

	-- Bind mutable per-row state for recycled handlers
	row._itemID = itemID
	row._name = name
	row._quality = quality
	row._sourceText = entry.sourceText
	row._note = entry.note
	row._moduleKey = entry.moduleKey
	row._isWishlistMode = isWishlistMode == true
	row._isSearchMode = isSearchMode == true

	-- Update Icon + Quality border
	local qr, qg, qb = GetQualityRGB(quality)
	UI:ApplyBackdrop(row._iconBg, 0.05, 0.06, 0.09, 1, qr, qg, qb, 0.95)
	row._iconTex:SetTexture(icon)

	-- Update Item Name + Class tag
	local classPart = (entry.classToken and CLASS_LABELS[entry.classToken]) and (" |cff94a3b8[" .. CLASS_LABELS[entry.classToken] .. "]|r") or ""
	row._nameLbl:SetWidth(rowW - 224)
	row._nameLbl:SetText(GetQualityHex(quality) .. tostring(name) .. "|r" .. classPart)

	-- Subline: Slot + Drop Rate + Source (in Search/Wishlist mode) + Note + Owned/AH
	local subParts = _subPartsScratch
	for i = #subParts, 1, -1 do subParts[i] = nil end
	local subN = 0
	if entry.slot and entry.slot ~= "" then subN = subN + 1; subParts[subN] = entry.slot end
	if db.prefs.showDropRates ~= false and entry.dropRate and entry.dropRate ~= "" then
		subN = subN + 1; subParts[subN] = "|cfffbbf24" .. entry.dropRate .. "|r"
	end
	if (isSearchMode or isWishlistMode) and entry.sourceText and entry.sourceText ~= "" then
		subN = subN + 1; subParts[subN] = "|cff38bdf8" .. tostring(entry.sourceText):sub(1, 36) .. "|r"
	end
	if entry.note and entry.note ~= "" then
		subN = subN + 1; subParts[subN] = "|cffa855f7Notiz: " .. tostring(entry.note):sub(1, 22) .. "|r"
	end
	if _G.PluribusHiveInventory and _G.PluribusHiveInventory.GetItemCounts then
		local c = _G.PluribusHiveInventory:GetItemCounts(itemID)
		if c then
			local mine = (c.selfBags or 0) + (c.selfBank or 0)
			if mine > 0 then subN = subN + 1; subParts[subN] = "|cff4ade80Du:" .. mine .. "|r"
			elseif (c.totalAlts or 0) > 0 then subN = subN + 1; subParts[subN] = "|cff93c5fdTwink:" .. c.totalAlts .. "|r"
			elseif (c.totalGuild or 0) > 0 then subN = subN + 1; subParts[subN] = "|cffcbd5e1Gilde:" .. c.totalGuild .. "|r" end
		end
	end
	if db.prefs.showAhPrice ~= false and _G.PluribusHiveAuction and _G.PluribusHiveAuction.GetPrice then
		local p = _G.PluribusHiveAuction:GetPrice(itemID)
		if p and p.copper and p.copper > 0 and _G.PluribusUtils then
			subN = subN + 1; subParts[subN] = "|cfffef08aAH:" .. _G.PluribusUtils:FormatGold(p.copper) .. "|r"
		end
	end
	row._subLbl:SetWidth(rowW - 224)
	row._subLbl:SetText("|cff94a3b8" .. table.concat(subParts, "  ·  ") .. "|r")

	-- Update action buttons
	row._starBtn:SetText(isWish and "|cfffbbf24*|r" or "-")
	if row._starBtn.SetActiveState then
		row._starBtn:SetActiveState(isWish)
	end

	local rightAnchor
	if isWishlistMode then
		row._noteBtn:Show()
		row._todoBtn:Hide()
		rightAnchor = row._noteBtn
	else
		row._noteBtn:Hide()
		row._todoBtn:Show()
		rightAnchor = row._todoBtn
	end

	-- Live GearAdvisor % badge to the left of action buttons
	local showBadge = false
	if db.prefs.showGearUpgrade ~= false and _G.PluribusHiveGearJudge and _G.PluribusHiveGearJudge.EvaluateItem then
		local eval = _G.PluribusHiveGearJudge:EvaluateItem(link or itemID)
		if eval and eval.equippable then
			local pct = tonumber(eval.pctDelta or eval.pct) or 0
			local bTxt
			if eval.isEquipped then
				bTxt = "|cff94a3b8Angelegt|r"
			elseif pct > 0.25 then
				bTxt = string.format("|cff4ade80+%.1f%%|r", pct)
			elseif pct < -0.25 then
				bTxt = string.format("|cfff87171%.1f%%|r", pct)
			else
				bTxt = "|cff94a3b80.0%|r"
			end
			row._gLbl:ClearAllPoints()
			row._gLbl:SetPoint("RIGHT", rightAnchor, "LEFT", -8, 0)
			row._gLbl:SetText(bTxt)
			row._gLbl:Show()
			showBadge = true
		end
	end
	if not showBadge then
		row._gLbl:Hide()
	end

	row:Show()
	return y - 44
end

function PluribusHiveAtlasLoot:RefreshUI()
	local f = self.frame
	local UI = _G.PluribusUIFramework
	local data = _G.PluribusHiveAtlasLootData
	if not f or not f:IsVisible() or not UI or not data then return end
	if not data.indexed then data:BuildIndex() end

	local db = self:GetDB()
	local isSearch = (type(self.searchQuery) == "string" and self.searchQuery:gsub("^%s+", "") ~= "")
	local isWishlist = (not isSearch and self.activeModule == "wishlist")

	-- Highlight active module tab & update wishlist count badge
	local totalWish = self:GetTotalWishlistCount()
	for key, btn in pairs(f.modTabs or {}) do
		local active = (not isSearch) and (self.activeModule == key)
		if key == "wishlist" then
			btn:SetText("* Wunschliste (" .. tostring(totalWish) .. ")")
		end
		if active then
			UI:ApplyBackdrop(btn, 0.14, 0.42, 0.66, 1, 0.30, 0.78, 0.98, 1)
		else
			UI:ApplyBackdrop(btn, 0.12, 0.15, 0.22, 0.95, 0.25, 0.30, 0.40, 0.8)
		end
	end

	-- Update filter button labels
	f.classBtn:SetText("Klasse: " .. (CLASS_LABELS[self.classFilter] or self.classFilter))
	for _, qf in ipairs(QUALITY_FILTERS) do
		if qf.val == self.qualityFilter then
			f.qualBtn:SetText(qf.label)
			break
		end
	end
	if self.upgradesOnly then
		UI:ApplyBackdrop(f.upgBtn, 0.10, 0.48, 0.28, 1, 0.28, 0.85, 0.50, 1)
	else
		UI:ApplyBackdrop(f.upgBtn, 0.12, 0.15, 0.22, 0.95, 0.25, 0.30, 0.40, 0.8)
	end
	local counts = data:GetCounts()
	f.statsLbl:SetText(string.format("|cff64748b%d Instanzen · %d Items|r", counts.instances or 0, counts.uniqueItems or 0))

	-- Clear Left Nav & recycle Right Loot Row pool (zero frame leaks on refresh)
	UI:ClearContainer(f.navContent)
	HideLootPool(f.lootContent)
	local navY = -2
	local lootY = -2
	local navW = 196
	local lootW = 546

	if isSearch then
		f.prevBtn:Hide()
		f.nextBtn:Hide()
		local results = self:GlobalSearch(self.searchQuery)
		f.pageTitle:SetText("|cff38bdf8Globale Suche:|r \"" .. tostring(self.searchQuery) .. "\"")
		f.pageSub:SetText(string.format("%d Treffer über alle Dungeons, Raids, Sets, PvP, Fraktionen, Berufe & Gilden-DB", #results))

		-- Left nav: Search breakdown by module
		local byMod = {}
		for _, r in ipairs(results) do
			byMod[r.moduleName or "Sonstige"] = (byMod[r.moduleName or "Sonstige"] or 0) + 1
		end
		local sHdr = UI:CreateLabel(f.navContent, "|cfffbbf24Treffer nach Bereich:|r", 1, 1, 1, "GameFontNormal")
		sHdr:SetPoint("TOPLEFT", f.navContent, "TOPLEFT", 4, navY)
		navY = navY - 22
		for mName, cnt in pairs(byMod) do
			local rLbl = UI:CreateLabel(f.navContent, string.format("• %s: |cff4ade80%d|r", mName, cnt), 0.84, 0.90, 0.96, "GameFontHighlightSmall")
			rLbl:SetPoint("TOPLEFT", f.navContent, "TOPLEFT", 8, navY)
			navY = navY - 18
		end
		local resetBtn = UI:CreateButton(f.navContent, "Suche zurücksetzen", navW - 8, 24, function()
			PluribusHiveAtlasLoot.searchQuery = ""
			if f.searchBox then f.searchBox:SetText("") end
			PluribusHiveAtlasLoot:RefreshUI()
		end)
		resetBtn:SetPoint("TOPLEFT", f.navContent, "TOPLEFT", 4, navY - 8)
		navY = navY - 38

		if #results == 0 then
			ShowLootEmptyMessage(f.lootContent, UI, "Keine Treffer gefunden. Tipp: Prüfe Klassen-/Qualitäts-Filter oder suche nach Boss-, Instanz- oder Item-Namen.", lootW, -12)
		else
			local activeWL = self:GetActiveWishlist()
			for idx, r in ipairs(results) do
				r.sourceText = string.format("%s (%s)", r.bossName or "", r.instName or "")
				lootY = self:RenderLootRow(f.lootContent, lootY, lootW, idx, r, false, true, db, activeWL)
			end
		end

	elseif isWishlist then
		f.prevBtn:Hide()
		f.nextBtn:Hide()
		local activeWL = self:GetActiveWishlist()
		f.pageTitle:SetText("|cfffbbf24* " .. tostring(activeWL and activeWL.name or "Wunschliste") .. "|r")
		f.pageSub:SetText("Rechtsklick springt direkt zum Boss · Notizen & Import/Export im linken Menü")

		-- Left nav: Wishlist manager
		local wlHdr = UI:CreateLabel(f.navContent, "|cfffbbf24Deine Wunschlisten:|r", 1, 1, 1, "GameFontNormal")
		wlHdr:SetPoint("TOPLEFT", f.navContent, "TOPLEFT", 4, navY)
		navY = navY - 22

		for _, wid in ipairs(db.wishlistOrder) do
			local wl = db.wishlists[wid]
			if wl then
				local cnt = self:GetWishlistItemCount(wid)
				local isCur = (wid == db.activeWishlistId)
				local btn = UI:CreateButton(f.navContent, string.format("%s (%d)", wl.name:sub(1, 18), cnt), navW - 6, 24, function()
					db.activeWishlistId = wid
					PluribusHiveAtlasLoot:RefreshUI()
				end, isCur)
				btn:SetPoint("TOPLEFT", f.navContent, "TOPLEFT", 2, navY)
				navY = navY - 27
			end
		end

		navY = navY - 8
		local newBtn = UI:CreateButton(f.navContent, "+ Neue Liste", navW - 6, 24, function()
			PluribusHiveAtlasLoot:OpenWishlistModal("create")
		end, true)
		newBtn:SetPoint("TOPLEFT", f.navContent, "TOPLEFT", 2, navY)
		navY = navY - 28

		local renBtn = UI:CreateButton(f.navContent, "Umbenennen", navW - 6, 22, function()
			PluribusHiveAtlasLoot:OpenWishlistModal("rename")
		end)
		renBtn:SetPoint("TOPLEFT", f.navContent, "TOPLEFT", 2, navY)
		navY = navY - 26

		if db.activeWishlistId ~= "default" then
			local delBtn = UI:CreateButton(f.navContent, "Liste löschen", navW - 6, 22, function()
				PluribusHiveAtlasLoot:DeleteWishlist(db.activeWishlistId)
			end)
			delBtn:SetPoint("TOPLEFT", f.navContent, "TOPLEFT", 2, navY)
			navY = navY - 26
		end

		navY = navY - 6
		local impBtn = UI:CreateButton(f.navContent, "AtlasLoot Import", navW - 6, 22, function()
			PluribusHiveAtlasLoot:OpenWishlistModal("import")
		end)
		impBtn:SetPoint("TOPLEFT", f.navContent, "TOPLEFT", 2, navY)
		navY = navY - 26

		local expBtn = UI:CreateButton(f.navContent, "AtlasLoot Export", navW - 6, 22, function()
			PluribusHiveAtlasLoot:OpenWishlistModal("export")
		end)
		expBtn:SetPoint("TOPLEFT", f.navContent, "TOPLEFT", 2, navY)
		navY = navY - 28

		-- Right: Items in active wishlist
		local wlEntries = {}
		for id, rec in pairs((activeWL and activeWL.items) or {}) do
			local srcs = self:GetItemSources(id)
			local s0 = srcs and srcs[1]
			if self:PassesFilters(id, rec.fallbackName, rec.quality or (s0 and s0.quality) or 3, s0 and s0.classToken) then
				table.insert(wlEntries, {
					itemID = id,
					fallbackName = rec.fallbackName,
					quality = rec.quality or (s0 and s0.quality) or 3,
					slot = (s0 and s0.slot) or "",
					dropRate = (s0 and s0.dropRate) or "",
					classToken = s0 and s0.classToken,
					sourceText = (rec.sourceText and rec.sourceText ~= "") and rec.sourceText or (self:FormatPrimarySource(id) or ""),
					note = rec.note,
					moduleKey = s0 and s0.moduleKey,
					instKey = s0 and s0.instKey,
				})
			end
		end
		table.sort(wlEntries, function(a, b) return (a.quality or 0) > (b.quality or 0) end)

		if #wlEntries == 0 then
			ShowLootEmptyMessage(f.lootContent, UI, "Diese Wunschliste ist leer.\nKlicke auf - oder nutze Alt+Klick bei jedem AtlasLoot-Item, um es hier zu speichern — du wirst automatisch benachrichtigt, sobald es im Raid/Dungeon droppt!", lootW, -14)
		else
			for idx, e in ipairs(wlEntries) do
				lootY = self:RenderLootRow(f.lootContent, lootY, lootW, idx, e, true, false, db, activeWL)
			end
		end

	else
		-- Standard Module -> Instance -> Boss/Page browsing
		local mod = data.MODULES[self.activeModule] or data.MODULES["raids"]
		if not mod.instances[self.activeInstance] then
			self.activeInstance = mod.instanceOrder[1]
			self.activePageIdx = 1
		end
		local activeInst = mod.instances[self.activeInstance]
		local pages = (activeInst and activeInst.pages) or {}
		if self.activePageIdx < 1 or self.activePageIdx > #pages then
			self.activePageIdx = 1
		end
		local activePage = pages[self.activePageIdx]

		f.prevBtn:SetShown(#pages > 1)
		f.nextBtn:SetShown(#pages > 1)

		-- Left Nav: Instances + expanded Boss/Page list under active instance
		for _, instKey in ipairs(mod.instanceOrder) do
			local inst = mod.instances[instKey]
			if inst then
				local isSelInst = (instKey == self.activeInstance)
				local shortName = tostring(inst.name):gsub("%s*%([^)]+%)$", "")
				local btn = UI:CreateButton(f.navContent, shortName:sub(1, 24), navW - 6, 24, function()
					PluribusHiveAtlasLoot.activeInstance = instKey
					PluribusHiveAtlasLoot.activePageIdx = 1
					PluribusHiveAtlasLoot:RefreshUI()
				end, isSelInst)
				btn:SetPoint("TOPLEFT", f.navContent, "TOPLEFT", 2, navY)
				navY = navY - 26

				if isSelInst and #(inst.pages or {}) > 0 then
					for pIdx, p in ipairs(inst.pages) do
						local isSelPage = (pIdx == self.activePageIdx)
						local pBtn = UI:CreateButton(f.navContent, (isSelPage and "> " or "  ") .. tostring(p.name):sub(1, 23), navW - 18, 20, function()
							PluribusHiveAtlasLoot.activePageIdx = pIdx
							PluribusHiveAtlasLoot:RefreshUI()
						end)
						if isSelPage then
							UI:ApplyBackdrop(pBtn, 0.14, 0.34, 0.54, 0.95, 0.28, 0.74, 0.96, 0.95)
						else
							UI:ApplyBackdrop(pBtn, 0.08, 0.10, 0.15, 0.85, 0.18, 0.22, 0.30, 0.6)
						end
						pBtn:SetPoint("TOPLEFT", f.navContent, "TOPLEFT", 14, navY)
						navY = navY - 22
					end
					navY = navY - 4
				end
			end
		end

		if activeInst and activePage then
			f.pageTitle:SetText(string.format("|cff38bdf8%s|r  —  |cffffffff%s|r", activeInst.name, activePage.name))
			f.pageSub:SetText(string.format("%s  ·  %s  ·  Seite %d / %d",
				activeInst.levelRange or "", activePage.info or "", self.activePageIdx, #pages))

			local shown = 0
			local activeWL = self:GetActiveWishlist()
			local pageSourceText = string.format("%s (%s)", activePage.name, activeInst.name)
			local rowEntry = self._renderEntryScratch or {}
			self._renderEntryScratch = rowEntry
			for _, tup in ipairs(activePage.items or {}) do
				local itemID = tonumber(tup[1]) or 0
				local _, _, liveQ = GetItemDisplayData(itemID, tup[2], tup[3])
				if self:PassesFilters(itemID, tup[2], liveQ or tup[3], tup[6]) then
					shown = shown + 1
					rowEntry.itemID = itemID
					rowEntry.fallbackName = tup[2]
					rowEntry.quality = liveQ or tup[3] or 3
					rowEntry.slot = tup[4] or ""
					rowEntry.dropRate = tup[5] or ""
					rowEntry.classToken = tup[6]
					rowEntry.sourceText = pageSourceText
					rowEntry.note = nil
					rowEntry.moduleKey = nil
					lootY = self:RenderLootRow(f.lootContent, lootY, lootW, shown, rowEntry, false, false, db, activeWL)
				end
			end
			if shown == 0 then
				ShowLootEmptyMessage(f.lootContent, UI, "Keine Items auf dieser Seite passen zu den aktiven Filtern (Klasse / Qualität / Nur Upgrades).", lootW, -14)
			end
		end
	end

	f.navContent:SetHeight(math.max(410, math.abs(navY) + 12))
	f.lootContent:SetHeight(math.max(304, math.abs(lootY) + 12))
	self:RenderCompareBar()
end

-- ============================================================================
-- PUBLIC OPEN / TOGGLE / INITIALIZE
-- ============================================================================
function PluribusHiveAtlasLoot:Open(moduleKey, instKey, pageIdx)
	local db = self:GetDB()
	local f = self:CreateFrame()
	if not f then return end

	if moduleKey then
		self.activeModule = moduleKey
		if instKey then self.activeInstance = instKey end
		if pageIdx then self.activePageIdx = tonumber(pageIdx) or 1 end
	elseif db.prefs.autoSelectInstance ~= false and not f:IsVisible() then
		-- Auto-Select Current Instance when opening inside a dungeon or raid!
		self:SelectCurrentInstance()
	end

	if self.classFilter == "ALL" and db.prefs.defaultClassFilter and db.prefs.defaultClassFilter ~= "ALL" then
		self.classFilter = db.prefs.defaultClassFilter
	end

	f:Show()
	self:RefreshUI()
end

function PluribusHiveAtlasLoot:Toggle()
	local f = self:CreateFrame()
	if not f then return end
	if f:IsVisible() then
		f:Hide()
	else
		self:Open()
	end
end

function PluribusHiveAtlasLoot:Initialize()
	if self.initialized then return end
	self.initialized = true

	if _G.PluribusHiveAtlasLootData and _G.PluribusHiveAtlasLootData.BuildIndex then
		_G.PluribusHiveAtlasLootData:BuildIndex()
	end
	local db = self:GetDB()
	if db.prefs.defaultClassFilter then
		self.classFilter = db.prefs.defaultClassFilter
	end

	-- Listen for Loot Drops & Loot Rolls to alert when a Wishlisted item drops!
	local evFrame = CreateFrame("Frame")
	for _, ev in ipairs({ "LOOT_OPENED", "START_LOOT_ROLL", "CHAT_MSG_LOOT" }) do
		pcall(evFrame.RegisterEvent, evFrame, ev)
	end
	evFrame:SetScript("OnEvent", function(_, event, arg1)
		local curDB = PluribusHiveAtlasLoot:GetDB()
		if curDB.prefs.wishlistLootAlert == false then return end
		if event == "LOOT_OPENED" and GetNumLootItems and GetLootSlotLink then
			local n = GetNumLootItems() or 0
			for i = 1, n do
				local link = GetLootSlotLink(i)
				local id = link and _G.PluribusUtils and _G.PluribusUtils:GetItemIDFromHyperlink(link)
				if id then
					PluribusHiveAtlasLoot:NotifyWishlistDrop(id, "liegt im Loot!")
				end
			end
		elseif event == "START_LOOT_ROLL" and arg1 and GetLootRollItemLink then
			local ok, link = pcall(GetLootRollItemLink, arg1)
			local id = ok and link and _G.PluribusUtils and _G.PluribusUtils:GetItemIDFromHyperlink(link)
			if id then
				PluribusHiveAtlasLoot:NotifyWishlistDrop(id, "— Würfelwurf aktiv!")
			end
		elseif event == "CHAT_MSG_LOOT" and type(arg1) == "string" then
			local idStr = arg1:match("Hitem:(%d+):")
			if idStr then
				PluribusHiveAtlasLoot:NotifyWishlistDrop(tonumber(idStr), "im Loot-Chat gesehen!")
			end
		end
	end)
	self.eventFrame = evFrame
end

return PluribusHiveAtlasLoot
