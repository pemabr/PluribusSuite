-- ============================================================================
-- PluribusHiveDataDump :: In-Game World Data Collector, Cross-Client Sync &
-- SavedVariables DataDump Exporter (Warcraft Forever 1.60.1 / TOC 16001)
-- ============================================================================
-- Captures Items, NPCs, Kill/Drop rates, Vendor Recipes, Quests, Gathering
-- Objects, Trainer Spells & Indoor GPS hints passively while playing, syncs
-- compact deltas across Pluribus clients (Guild/Party/Raid), and persists to
-- PluribusCoreDB.DataDump for ingestion by:
--   python3 tools/fetch_wowhead_db.py --import-dump <SavedVariables/PluribusCore.lua>
-- ============================================================================

PluribusHiveDataDump = {
	initialized = false,
	lastSyncAt = 0,
	lastIndoorState = nil,
	lastIndoorZone = nil,
	lastTargetNpcID = nil,
	lastTargetName = nil,
	lastCastGather = nil,
	pendingDeltas = {},
	syncPeerStats = {},
	sessionNew = 0,
}
_G.PluribusHiveDataDump = PluribusHiveDataDump

local MAX_ITEMS = 8000
local MAX_NPCS = 5000
local MAX_QUESTS = 3500
local MAX_OBJECTS = 800
local MAX_SPELLS = 3000
local MAX_INDOOR = 1200

local function GetNow()
	return time and time() or 0
end

local function IsSecretVal(v)
	if v == nil then return false end
	if type(_G.issecretvalue) == "function" and _G.issecretvalue(v) == true then return true end
	if type(_G.canaccessvalue) == "function" and not _G.canaccessvalue(v) then return true end
	return false
end

local function SafeStr(v)
	if v == nil or IsSecretVal(v) then return nil end
	return tostring(v)
end

local function SafeNum(v, default)
	if v == nil or IsSecretVal(v) then return default end
	local n = tonumber(v)
	return n ~= nil and n or default
end

local function SafePrint(msg)
	if PluribusHive and PluribusHive.Print then
		PluribusHive:Print(msg)
	elseif _G.PluribusUtils and _G.PluribusUtils.Print then
		_G.PluribusUtils:Print(msg, "DataDump")
	end
end

local function SafeGetItemInfo(itemLinkOrID)
	if itemLinkOrID == nil or IsSecretVal(itemLinkOrID) then return nil end
	local fn = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	if not fn then return nil end
	local ok, name, link, quality, iLvl, reqLvl, itemType, subType, stackCount, equipLoc, tex, sellPrice = pcall(fn, itemLinkOrID)
	if not ok then return nil end
	return SafeStr(name), SafeStr(link), SafeNum(quality, nil), SafeNum(iLvl, nil), SafeNum(reqLvl, nil),
		SafeStr(itemType), SafeStr(subType), SafeNum(stackCount, nil), SafeStr(equipLoc), tex, SafeNum(sellPrice, nil)
end

local function SafeGetMerchantItemInfo(i)
	if _G.PluribusUtils and _G.PluribusUtils.GetMerchantItemInfo then
		return _G.PluribusUtils:GetMerchantItemInfo(i)
	end
	if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
		local ok, info = pcall(C_MerchantFrame.GetItemInfo, i)
		if ok and type(info) == "table" then
			return SafeStr(info.name), info.texture, SafeNum(info.price, 0), SafeNum(info.stackCount, 1), SafeNum(info.numAvailable, -1)
		end
	end
	if GetMerchantItemInfo then
		local ok, name, tex, price, qty, numAvail = pcall(GetMerchantItemInfo, i)
		if ok then
			return SafeStr(name), tex, SafeNum(price, 0), SafeNum(qty, 1), SafeNum(numAvail, -1)
		end
	end
	return nil
end

local function SafeGetSpellName(spell)
	if spell == nil or IsSecretVal(spell) then return "" end
	if type(spell) == "string" then return spell end
	if _G.PluribusUtils and _G.PluribusUtils.GetSpellName then
		return _G.PluribusUtils:GetSpellName(spell) or ""
	end
	if C_Spell and C_Spell.GetSpellName then
		local ok, n = pcall(C_Spell.GetSpellName, spell)
		if ok then return SafeStr(n) or "" end
	end
	if C_Spell and C_Spell.GetSpellInfo then
		local ok, info = pcall(C_Spell.GetSpellInfo, spell)
		if ok and type(info) == "table" then return SafeStr(info.name) or "" end
	end
	if GetSpellInfo then
		local ok, n = pcall(GetSpellInfo, spell)
		if ok then return SafeStr(n) or "" end
	end
	return ""
end

local function GetPlayerPos()
	local zone = SafeStr((GetRealZoneText and GetRealZoneText()) or (GetZoneText and GetZoneText())) or ""
	local x, y = 0, 0
	if C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition then
		local okMap, mapID = pcall(C_Map.GetBestMapForUnit, "player")
		if okMap and mapID and not IsSecretVal(mapID) then
			local okPos, pos = pcall(C_Map.GetPlayerMapPosition, mapID, "player")
			if okPos and pos then
				local px, py
				if pos.GetXY then
					local okXY, gx, gy = pcall(pos.GetXY, pos)
					if okXY then px, py = gx, gy end
				else
					px, py = pos.x, pos.y
				end
				px = SafeNum(px, 0) or 0
				py = SafeNum(py, 0) or 0
				x = math.floor(px * 1000 + 0.5) / 10
				y = math.floor(py * 1000 + 0.5) / 10
			end
		end
	elseif GetPlayerMapPosition then
		local okPos, px, py = pcall(GetPlayerMapPosition, "player")
		if okPos then
			px = SafeNum(px, 0) or 0
			py = SafeNum(py, 0) or 0
			x = math.floor(px * 1000 + 0.5) / 10
			y = math.floor(py * 1000 + 0.5) / 10
		end
	end
	return zone, x, y
end

local function ExtractNpcIDFromGUID(guid)
	if not guid or IsSecretVal(guid) or type(guid) ~= "string" then return nil end
	if not strsplit then return nil end
	local unitType, _, _, _, _, npcID = strsplit("-", guid)
	if unitType == "Creature" or unitType == "Vehicle" then
		return tonumber(npcID)
	end
	return nil
end

local function ExtractItemIDFromLink(link)
	if not link or IsSecretVal(link) or type(link) ~= "string" then return nil end
	return tonumber(link:match("item:(%d+)"))
end

function PluribusHiveDataDump:GetDumpDB()
	_G.PluribusCoreDB = _G.PluribusCoreDB or {}
	local dd = _G.PluribusCoreDB.DataDump
	if type(dd) ~= "table" then
		dd = {
			schema = "1.0",
			client = "1.60.1",
			updatedAt = GetNow(),
			autoCollect = true,
			autoSync = true,
			items = {},
			npcs = {},
			quests = {},
			objects = {},
			spells = {},
			indoor = {},
			mobAbilities = {},
			contributors = {},
		}
		_G.PluribusCoreDB.DataDump = dd
	end
	dd.items = dd.items or {}
	dd.npcs = dd.npcs or {}
	dd.quests = dd.quests or {}
	dd.objects = dd.objects or {}
	dd.spells = dd.spells or {}
	dd.indoor = dd.indoor or {}
	dd.mobAbilities = dd.mobAbilities or {}
	dd.contributors = dd.contributors or {}
	if dd.autoCollect == nil then dd.autoCollect = true end
	if dd.autoSync == nil then dd.autoSync = true end
	return dd
end

local function CountKeys(tbl)
	local n = 0
	if type(tbl) == "table" then
		for _ in pairs(tbl) do n = n + 1 end
	end
	return n
end

-- O(1) cached bucket counters to avoid O(N*M) full table scans inside bag/quest/mouseover loops
function PluribusHiveDataDump:GetBucketCount(bucket, tbl)
	self._counts = self._counts or {}
	if self._counts[bucket] == nil then
		self._counts[bucket] = CountKeys(tbl)
	end
	return self._counts[bucket]
end

function PluribusHiveDataDump:BumpBucketCount(bucket, delta)
	self._counts = self._counts or {}
	if self._counts[bucket] ~= nil then
		self._counts[bucket] = math.max(0, self._counts[bucket] + (delta or 1))
	end
end

function PluribusHiveDataDump:GetStats()
	local dd = self:GetDumpDB()
	local dropEntries = 0
	local vendorRecipes = 0
	for _, npc in pairs(dd.npcs) do
		if type(npc) == "table" then
			if type(npc.drops) == "table" then
				for _ in pairs(npc.drops) do dropEntries = dropEntries + 1 end
			end
			if type(npc.vendor) == "table" then
				for _, v in pairs(npc.vendor) do
					local vn = type(v) == "table" and tostring(v.name or "") or tostring(v or "")
					local low = string.lower(vn)
					if low:find("rezept:") or low:find("recipe:") or low:find("pläne:") or low:find("plans:")
						or low:find("muster:") or low:find("pattern:") or low:find("bauplan:") or low:find("schematic:")
						or low:find("formel:") or low:find("formula:") or low:find("handbuch:") or low:find("manual:") then
						vendorRecipes = vendorRecipes + 1
					end
				end
			end
		end
	end
	return {
		items = CountKeys(dd.items),
		npcs = CountKeys(dd.npcs),
		quests = CountKeys(dd.quests),
		objects = CountKeys(dd.objects),
		spells = CountKeys(dd.spells),
		indoor = #(dd.indoor or {}),
		drops = dropEntries,
		vendorRecipes = vendorRecipes,
		contributors = CountKeys(dd.contributors),
		pending = #(self.pendingDeltas or {}),
		sessionNew = self.sessionNew or 0,
	}
end

function PluribusHiveDataDump:QueueDelta(kind, key, rec)
	if not kind or not key or not rec then return end
	if #(self.pendingDeltas) >= 80 then
		table.remove(self.pendingDeltas, 1)
	end
	table.insert(self.pendingDeltas, { k = kind, id = key, d = rec, ts = GetNow() })
end

-- ============================================================================
-- RECORDERS (Items, NPCs, Drops, Vendors, Quests, Objects, Spells, Indoor)
-- ============================================================================
function PluribusHiveDataDump:RecordItem(itemLinkOrID, extraSet)
	local dd = self:GetDumpDB()
	if not dd.autoCollect then return end
	if itemLinkOrID == nil or IsSecretVal(itemLinkOrID) then return end
	local iid = type(itemLinkOrID) == "number" and itemLinkOrID or ExtractItemIDFromLink(itemLinkOrID)
	if not iid or iid <= 0 then return end
	self._seenItems = self._seenItems or {}
	if self._seenItems[iid] and dd.items[iid] and (not extraSet or extraSet == "") then
		return
	end
	local isNew = (dd.items[iid] == nil)
	if isNew and self:GetBucketCount("items", dd.items) >= MAX_ITEMS then return end

	local name, _, quality, iLvl, reqLvl, itemType, subType, _, equipLoc, _, sellPrice = SafeGetItemInfo(itemLinkOrID)
	if not name or name == "" then return end

	local rec = dd.items[iid] or {}
	rec.name = name
	rec.q = quality
	rec.iLvl = iLvl
	rec.reqLvl = reqLvl
	rec.type = itemType
	rec.subType = subType
	if equipLoc and equipLoc ~= "" then rec.slot = equipLoc end
	if sellPrice and sellPrice > 0 then rec.sell = sellPrice end
	if extraSet and extraSet ~= "" then rec.set = extraSet end
	rec.ts = GetNow()
	dd.items[iid] = rec
	dd.updatedAt = rec.ts
	self._seenItems[iid] = true

	if isNew then
		self:BumpBucketCount("items", 1)
		self.sessionNew = (self.sessionNew or 0) + 1
		self:QueueDelta("I", iid, { name = name, q = quality, iLvl = iLvl, reqLvl = reqLvl, slot = rec.slot, sell = rec.sell })
	end
end

function PluribusHiveDataDump:RecordUnit(unit)
	local dd = self:GetDumpDB()
	if not dd.autoCollect or not unit or IsSecretVal(unit) or not UnitExists then return nil end
	local okEx, exists = pcall(UnitExists, unit)
	if not okEx or not exists then return nil end
	if UnitIsPlayer then
		local okP, isP = pcall(UnitIsPlayer, unit)
		if okP and isP then return nil end
	end
	local guid = UnitGUID and UnitGUID(unit)
	local nid = ExtractNpcIDFromGUID(guid)
	if not nid or nid <= 0 then return nil end
	local isNew = (dd.npcs[nid] == nil)
	if isNew and self:GetBucketCount("npcs", dd.npcs) >= MAX_NPCS then return nid end

	local name = UnitName and SafeStr(UnitName(unit)) or nil
	local lvl = UnitLevel and SafeNum(UnitLevel(unit), 0) or 0
	local cls = (UnitClassification and SafeStr(UnitClassification(unit))) or "normal"
	local zone, x, y = GetPlayerPos()

	local rec = dd.npcs[nid] or { drops = {}, vendor = {} }
	if name and name ~= "" then rec.name = name end
	if lvl and lvl > 0 then rec.lvl = lvl end
	if cls and cls ~= "" then rec.cls = cls end
	if zone ~= "" and (x > 0 or y > 0) then
		rec.zone = zone
		rec.x = x
		rec.y = y
	end
	rec.ts = GetNow()
	dd.npcs[nid] = rec
	dd.updatedAt = rec.ts
	if isNew then self:BumpBucketCount("npcs", 1) end

	if isNew and name then
		self.sessionNew = (self.sessionNew or 0) + 1
		self:QueueDelta("N", nid, { name = name, lvl = rec.lvl, cls = cls, zone = zone, x = x, y = y })
	end
	return nid
end

function PluribusHiveDataDump:RecordMerchant()
	local dd = self:GetDumpDB()
	if not dd.autoCollect then return end
	local nid = self:RecordUnit("npc") or self:RecordUnit("target")
	if not nid then return end
	local npc = dd.npcs[nid]
	if not npc then return end
	npc.vendor = npc.vendor or {}

	local num = (GetMerchantNumItems and SafeNum(GetMerchantNumItems(), 0)) or 0
	for i = 1, num do
		local link = GetMerchantItemLink and GetMerchantItemLink(i)
		local iid = ExtractItemIDFromLink(link)
		if iid then
			self:RecordItem(link)
			local name, _, price, _, numAvailable = SafeGetMerchantItemInfo(i)
			local isNew = (npc.vendor[iid] == nil)
			npc.vendor[iid] = {
				name = name or "",
				price = price or 0,
				limited = (numAvailable and numAvailable >= 0) or false,
			}
			if isNew then
				self.sessionNew = (self.sessionNew or 0) + 1
				self:QueueDelta("V", tostring(nid) .. ":" .. tostring(iid), {
					nid = nid, npcName = npc.name, zone = npc.zone, x = npc.x, y = npc.y,
					iid = iid, name = name or "", price = price or 0, limited = npc.vendor[iid].limited,
				})
			end
		end
	end
end

function PluribusHiveDataDump:RecordLoot()
	local dd = self:GetDumpDB()
	if not dd.autoCollect or not GetNumLootItems then return end
	local okN, rawNum = pcall(GetNumLootItems)
	local num = (okN and SafeNum(rawNum, 0)) or 0
	if num <= 0 then return end

	local nid = self:RecordUnit("target") or self.lastTargetNpcID
	local zone, x, y = GetPlayerPos()

	if nid and dd.npcs[nid] then
		local npc = dd.npcs[nid]
		npc.kills = (npc.kills or 0) + 1
		npc.drops = npc.drops or {}
		local droppedIDs = {}
		for slot = 1, num do
			local link = GetLootSlotLink and GetLootSlotLink(slot)
			local iid = ExtractItemIDFromLink(link)
			if iid then
				self:RecordItem(link)
				npc.drops[iid] = (npc.drops[iid] or 0) + 1
				table.insert(droppedIDs, iid)
			end
		end
		if #droppedIDs > 0 then
			self:QueueDelta("D", nid, { nid = nid, name = npc.name, zone = zone, x = x, y = y, drops = droppedIDs })
		end
	elseif self.lastCastGather and zone ~= "" and (x > 0 or y > 0) then
		-- Gathering node / chest loot
		self:RecordObject(self.lastCastGather.name, self.lastCastGather.kind, zone, x, y)
		for slot = 1, num do
			local link = GetLootSlotLink and GetLootSlotLink(slot)
			if link then self:RecordItem(link) end
		end
	end
end

function PluribusHiveDataDump:RecordObject(objName, kind, zone, x, y)
	local dd = self:GetDumpDB()
	objName = SafeStr(objName)
	zone = SafeStr(zone)
	x = SafeNum(x, 0) or 0
	y = SafeNum(y, 0) or 0
	if not dd.autoCollect or not objName or objName == "" or not zone or zone == "" then return end
	if not dd.objects[objName] and CountKeys(dd.objects) >= MAX_OBJECTS then return end
	local rec = dd.objects[objName] or { name = objName, kind = kind or "node", spawns = {} }
	rec.spawns = rec.spawns or {}
	-- Deduplicate spawns within 1.5% map units
	for _, sp in ipairs(rec.spawns) do
		if sp.z == zone and math.abs((sp.x or 0) - x) < 1.5 and math.abs((sp.y or 0) - y) < 1.5 then
			dd.objects[objName] = rec
			return
		end
	end
	if #rec.spawns < 200 then
		table.insert(rec.spawns, { z = zone, x = x, y = y })
		self.sessionNew = (self.sessionNew or 0) + 1
		self:QueueDelta("O", objName, { name = objName, kind = rec.kind, z = zone, x = x, y = y })
	end
	dd.objects[objName] = rec
	dd.updatedAt = GetNow()
end

function PluribusHiveDataDump:RecordQuest(phase)
	local dd = self:GetDumpDB()
	if not dd.autoCollect then return end
	local qid = GetQuestID and SafeNum(GetQuestID(), 0) or 0
	if not qid or qid <= 0 then return end
	if not dd.quests[qid] and CountKeys(dd.quests) >= MAX_QUESTS then return end

	local title = GetTitleText and SafeStr(GetTitleText()) or nil
	local zone, x, y = GetPlayerPos()
	local npcName = (UnitExists and UnitName and UnitExists("npc") and SafeStr(UnitName("npc")))
		or (UnitExists and UnitName and UnitExists("target") and SafeStr(UnitName("target")))
		or nil
	local isNew = (dd.quests[qid] == nil)
	local rec = dd.quests[qid] or {}
	if title and title ~= "" then rec.name = title end
	if phase == "DETAIL" then
		rec.startNpc = npcName or rec.startNpc
		if zone ~= "" then rec.startZone = zone; rec.startX = x; rec.startY = y end
	elseif phase == "COMPLETE" then
		rec.endNpc = npcName or rec.endNpc
		if zone ~= "" then rec.endZone = zone; rec.endX = x; rec.endY = y end
		if GetRewardXP then
			local rxp = SafeNum(GetRewardXP(), 0)
			if rxp and rxp > 0 then rec.xp = rxp end
		end
		if GetRewardMoney then
			local rm = SafeNum(GetRewardMoney(), 0)
			if rm and rm > 0 then rec.money = rm end
		end
	end
	local fac = UnitFactionGroup and SafeStr(UnitFactionGroup("player")) or nil
	if fac then rec.faction = fac end
	rec.ts = GetNow()
	dd.quests[qid] = rec
	dd.updatedAt = rec.ts

	if isNew or phase == "COMPLETE" then
		self.sessionNew = (self.sessionNew or 0) + 1
		self:QueueDelta("Q", qid, {
			name = rec.name, startNpc = rec.startNpc, startZone = rec.startZone, startX = rec.startX, startY = rec.startY,
			endNpc = rec.endNpc, endZone = rec.endZone, endX = rec.endX, endY = rec.endY, xp = rec.xp, money = rec.money,
		})
	end
end

function PluribusHiveDataDump:RecordQuestLog()
	local dd = self:GetDumpDB()
	if not dd.autoCollect then return end
	local n = 0
	if _G.PluribusUtils and _G.PluribusUtils.GetQuestLogCount then
		n = _G.PluribusUtils:GetQuestLogCount() or 0
	elseif C_QuestLog and C_QuestLog.GetNumQuestLogEntries then
		local ok, cnt = pcall(C_QuestLog.GetNumQuestLogEntries)
		n = (ok and SafeNum(cnt, 0)) or 0
	elseif GetNumQuestLogEntries then
		local ok, cnt = pcall(GetNumQuestLogEntries)
		n = (ok and SafeNum(cnt, 0)) or 0
	end
	if n <= 0 then return end
	local fac = UnitFactionGroup and SafeStr(UnitFactionGroup("player")) or nil
	for i = 1, n do
		local title, level, isHeader, qid
		if _G.PluribusUtils and _G.PluribusUtils.GetQuestLogEntry then
			title, level, isHeader, qid = _G.PluribusUtils:GetQuestLogEntry(i)
		elseif C_QuestLog and C_QuestLog.GetInfo then
			local ok, info = pcall(C_QuestLog.GetInfo, i)
			if ok and type(info) == "table" then
				title, level, isHeader, qid = info.title, info.level, info.isHeader, info.questID
			end
		elseif GetQuestLogTitle then
			local ok, t, lv, _, hdr, _, _, _, id = pcall(GetQuestLogTitle, i)
			if ok then title, level, isHeader, qid = t, lv, hdr, id end
		end
		qid = SafeNum(qid, 0)
		title = SafeStr(title)
		level = SafeNum(level, 0)
		if not isHeader and qid and qid > 0 then
			self._seenQuests = self._seenQuests or {}
			if not self._seenQuests[qid] or not dd.quests[qid] then
				local isNew = (dd.quests[qid] == nil)
				if not isNew or self:GetBucketCount("quests", dd.quests) < MAX_QUESTS then
					local rec = dd.quests[qid] or {}
					if title and title ~= "" then rec.name = title end
					if level and level > 0 then rec.lvl = level end
					if fac then rec.faction = fac end
					dd.quests[qid] = rec
					self._seenQuests[qid] = true
					if isNew then self:BumpBucketCount("quests", 1) end
				end
			end
		end
	end
end

function PluribusHiveDataDump:RecordTrainer()
	local dd = self:GetDumpDB()
	if not dd.autoCollect or not GetNumTrainerServices or not GetTrainerServiceInfo then return end
	self:RecordUnit("npc")
	local zone = SafeStr((GetRealZoneText and GetRealZoneText()) or (GetZoneText and GetZoneText())) or ""
	local trainerName = (UnitExists and UnitName and UnitExists("npc") and SafeStr(UnitName("npc"))) or ""
	local n = SafeNum(GetNumTrainerServices(), 0) or 0
	for i = 1, n do
		local ok, sName, sRank, sCat = pcall(GetTrainerServiceInfo, i)
		sName = ok and SafeStr(sName) or nil
		sRank = ok and SafeStr(sRank) or ""
		sCat = ok and SafeStr(sCat) or ""
		if sName and sName ~= "" and sCat ~= "header" then
			local cost = (GetTrainerServiceCost and SafeNum(GetTrainerServiceCost(i), 0)) or 0
			local reqLvl = (GetTrainerServiceLevelReq and SafeNum(GetTrainerServiceLevelReq(i), 0)) or 0
			local sid = 0
			if GetTrainerServiceItemLink then
				local okL, link = pcall(GetTrainerServiceItemLink, i)
				link = okL and SafeStr(link) or nil
				if link and link ~= "" then
					self:RecordItem(link)
					sid = tonumber(link:match("spell:(%d+)")) or tonumber(link:match("item:(%d+)")) or 0
				end
			end
			if sid == 0 then
				-- Deterministic hash key for classic trainer spell without direct spellID link
				local h = 700000
				for c = 1, #sName do h = (h * 31 + string.byte(sName, c)) % 900000 end
				sid = 700000 + h
			end
			if not dd.spells[sid] and self:GetBucketCount("spells", dd.spells) < MAX_SPELLS then
				dd.spells[sid] = { name = sName, rank = sRank, cost = cost, reqLvl = reqLvl, trainer = trainerName, zone = zone }
				self:BumpBucketCount("spells", 1)
				self.sessionNew = (self.sessionNew or 0) + 1
			end
		end
	end
end

function PluribusHiveDataDump:RecordBags()
	local dd = self:GetDumpDB()
	if not dd.autoCollect then return end
	local getSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
	local getLink = (C_Container and C_Container.GetContainerItemLink) or GetContainerItemLink
	if not getSlots or not getLink then return end
	for bag = 0, 4 do
		local okS, rawSlots = pcall(getSlots, bag)
		local slots = (okS and SafeNum(rawSlots, 0)) or 0
		for s = 1, slots do
			local okL, link = pcall(getLink, bag, s)
			if okL and link then self:RecordItem(link) end
		end
	end
end

function PluribusHiveDataDump:SampleIndoorTransition()
	local dd = self:GetDumpDB()
	if not dd.autoCollect or not IsIndoors then return end
	local ind = IsIndoors() and true or false
	local zone, x, y = GetPlayerPos()
	if zone == "" or (x == 0 and y == 0) then return end
	if self.lastIndoorState ~= ind or self.lastIndoorZone ~= zone then
		self.lastIndoorState = ind
		self.lastIndoorZone = zone
		if #(dd.indoor) < MAX_INDOOR then
			-- Deduplicate within 1.5%
			for i = #dd.indoor, math.max(1, #dd.indoor - 30), -1 do
				local h = dd.indoor[i]
				if h.z == zone and h["in"] == ind and math.abs((h.x or 0) - x) < 1.5 and math.abs((h.y or 0) - y) < 1.5 then
					return
				end
			end
			table.insert(dd.indoor, { z = zone, x = x, y = y, ["in"] = ind })
		end
	end
end

function PluribusHiveDataDump:RecordMobAbility(unit, spellName, spellId, castSec, isChannel)
	local dd = self:GetDumpDB()
	spellName = SafeStr(spellName)
	if not dd.autoCollect or not spellName or spellName == "" then return end
	if not unit or IsSecretVal(unit) or not UnitExists then return end
	local okEx, exists = pcall(UnitExists, unit)
	if not okEx or not exists then return end
	if UnitIsPlayer then
		local okP, isP = pcall(UnitIsPlayer, unit)
		if okP and isP then return end
	end
	local guid = UnitGUID and UnitGUID(unit)
	local nid = ExtractNpcIDFromGUID(guid)
	local mname = UnitName and SafeStr(UnitName(unit)) or nil
	if not mname or mname == "" then return end
	local mkey = nid and tostring(nid) or mname
	dd.mobAbilities = dd.mobAbilities or {}
	if not dd.mobAbilities[mkey] and CountKeys(dd.mobAbilities) >= 1500 then return end

	local zone = SafeStr((GetRealZoneText and GetRealZoneText()) or (GetZoneText and GetZoneText())) or ""
	local cls = (UnitClassification and SafeStr(UnitClassification(unit))) or "normal"
	local rec = dd.mobAbilities[mkey] or { name = mname, zone = zone, cls = cls, spells = {} }
	rec.name = mname
	if zone ~= "" then rec.zone = zone end
	if cls and cls ~= "" then rec.cls = cls end
	rec.spells = rec.spells or {}

	local now = (GetTime and GetTime()) or 0
	local srec = rec.spells[spellName]
	local isNew = (srec == nil)
	local numSpellId = SafeNum(spellId, 0) or 0
	local numCastSec = SafeNum(castSec, 0) or 0
	if not srec then
		srec = { id = numSpellId, name = spellName, castSec = math.floor(numCastSec * 10 + 0.5) / 10, channel = isChannel == true, count = 0, avgCd = 0 }
		rec.spells[spellName] = srec
	end
	if numSpellId > 0 then srec.id = numSpellId end
	srec.count = (srec.count or 0) + 1
	self._mobSpellLastSeen = self._mobSpellLastSeen or {}
	local cdKey = mkey .. ":" .. spellName
	local prevT = self._mobSpellLastSeen[cdKey]
	if prevT and (now - prevT) >= 4 and (now - prevT) <= 180 then
		local obsCd = now - prevT
		srec.avgCd = (srec.avgCd and srec.avgCd > 0) and (math.floor(((srec.avgCd * 0.7) + (obsCd * 0.3)) * 10 + 0.5) / 10) or (math.floor(obsCd * 10 + 0.5) / 10)
	end
	self._mobSpellLastSeen[cdKey] = now
	dd.mobAbilities[mkey] = rec
	dd.updatedAt = GetNow()

	if isNew then
		self.sessionNew = (self.sessionNew or 0) + 1
		self:QueueDelta("M", mkey, { mkey = mkey, name = mname, zone = zone, cls = cls, sp = spellName, sid = srec.id, castSec = srec.castSec, ch = srec.channel })
	end
end

-- ============================================================================
-- CROSS-CLIENT SYNC (Guild / Party / Raid via PluribusHive Comms!)
-- ============================================================================
function PluribusHiveDataDump:MergeRemoteDelta(delta, sender)
	if type(delta) ~= "table" or not delta.k or not delta.d then return false end
	local dd = self:GetDumpDB()
	local changed = false
	local k, id, d = delta.k, delta.id, delta.d

	if k == "I" and type(d) == "table" and tonumber(id) then
		local iid = tonumber(id)
		if not dd.items[iid] and CountKeys(dd.items) < MAX_ITEMS then
			dd.items[iid] = { name = d.name, q = d.q, iLvl = d.iLvl, reqLvl = d.reqLvl, slot = d.slot, sell = d.sell, ts = GetNow(), src = sender }
			changed = true
		end
	elseif k == "N" and type(d) == "table" and tonumber(id) then
		local nid = tonumber(id)
		if not dd.npcs[nid] and CountKeys(dd.npcs) < MAX_NPCS then
			dd.npcs[nid] = { name = d.name, lvl = d.lvl, cls = d.cls, zone = d.zone, x = d.x, y = d.y, drops = {}, vendor = {}, ts = GetNow(), src = sender }
			changed = true
		end
	elseif k == "V" and type(d) == "table" and tonumber(d.nid) and tonumber(d.iid) then
		local nid, iid = tonumber(d.nid), tonumber(d.iid)
		local npc = dd.npcs[nid] or { name = d.npcName or ("NPC #" .. nid), zone = d.zone, x = d.x, y = d.y, drops = {}, vendor = {} }
		npc.vendor = npc.vendor or {}
		if not npc.vendor[iid] then
			npc.vendor[iid] = { name = d.name or "", price = d.price or 0, limited = d.limited or false }
			dd.npcs[nid] = npc
			changed = true
		end
	elseif k == "D" and type(d) == "table" and tonumber(d.nid) and type(d.drops) == "table" then
		local nid = tonumber(d.nid)
		local npc = dd.npcs[nid] or { name = d.name or ("NPC #" .. nid), zone = d.zone, x = d.x, y = d.y, drops = {}, vendor = {} }
		npc.kills = (npc.kills or 0) + 1
		npc.drops = npc.drops or {}
		for _, diid in ipairs(d.drops) do
			local n = tonumber(diid)
			if n then npc.drops[n] = (npc.drops[n] or 0) + 1 end
		end
		dd.npcs[nid] = npc
		changed = true
	elseif k == "Q" and type(d) == "table" and tonumber(id) then
		local qid = tonumber(id)
		local q = dd.quests[qid] or {}
		for _, fld in ipairs({ "name", "startNpc", "startZone", "startX", "startY", "endNpc", "endZone", "endX", "endY", "xp", "money" }) do
			if d[fld] ~= nil and q[fld] == nil then
				q[fld] = d[fld]
				changed = true
			end
		end
		dd.quests[qid] = q
	elseif k == "O" and type(d) == "table" and d.name and d.z then
		local rec = dd.objects[d.name] or { name = d.name, kind = d.kind or "node", spawns = {} }
		rec.spawns = rec.spawns or {}
		local dup = false
		for _, sp in ipairs(rec.spawns) do
			if sp.z == d.z and math.abs((sp.x or 0) - (d.x or 0)) < 1.5 and math.abs((sp.y or 0) - (d.y or 0)) < 1.5 then
				dup = true; break
			end
		end
		if not dup and #rec.spawns < 200 then
			table.insert(rec.spawns, { z = d.z, x = d.x, y = d.y })
			dd.objects[d.name] = rec
			changed = true
		end
	elseif k == "M" and type(d) == "table" and d.mkey and d.sp then
		dd.mobAbilities = dd.mobAbilities or {}
		if dd.mobAbilities[d.mkey] or CountKeys(dd.mobAbilities) < 1500 then
			local rec = dd.mobAbilities[d.mkey] or { name = d.name or d.mkey, zone = d.zone or "", cls = d.cls or "normal", spells = {} }
			rec.spells = rec.spells or {}
			if not rec.spells[d.sp] then
				rec.spells[d.sp] = { id = tonumber(d.sid) or 0, name = d.sp, castSec = tonumber(d.castSec) or 0, channel = d.ch == true, count = 1, avgCd = 0 }
				dd.mobAbilities[d.mkey] = rec
				changed = true
			end
		end
	end

	if changed and sender then
		dd.contributors[sender] = (dd.contributors[sender] or 0) + 1
		dd.updatedAt = GetNow()
		self.syncPeerStats[sender] = (self.syncPeerStats[sender] or 0) + 1
	end
	return changed
end

function PluribusHiveDataDump:BroadcastDeltas(manual, channel)
	if not PluribusHive or not PluribusHive.Send then return 0 end
	local dd = self:GetDumpDB()
	if not manual and not dd.autoSync then return 0 end
	if InCombatLockdown and InCombatLockdown() then return 0 end

	local targetChan = channel
	if not targetChan then
		if IsInGuild and IsInGuild() then targetChan = "GUILD"
		elseif IsInRaid and IsInRaid() then targetChan = "RAID"
		elseif IsInGroup and IsInGroup() then targetChan = "PARTY"
		else return 0 end
	end

	local batch = {}
	-- If manual sync and no pending deltas, sample up to 12 recent entries so peers still sync!
	if #(self.pendingDeltas) == 0 and manual then
		local sent = 0
		for qid, q in pairs(dd.quests) do
			if sent >= 4 then break end
			table.insert(batch, { k = "Q", id = qid, d = { name = q.name, startNpc = q.startNpc, startZone = q.startZone, startX = q.startX, startY = q.startY, endNpc = q.endNpc, endZone = q.endZone, endX = q.endX, endY = q.endY, xp = q.xp } })
			sent = sent + 1
		end
		for nid, npc in pairs(dd.npcs) do
			if sent >= 8 then break end
			table.insert(batch, { k = "N", id = nid, d = { name = npc.name, lvl = npc.lvl, cls = npc.cls, zone = npc.zone, x = npc.x, y = npc.y } })
			sent = sent + 1
		end
		for oname, o in pairs(dd.objects) do
			if sent >= 12 then break end
			local sp = type(o) == "table" and o.spawns and o.spawns[1]
			if sp then
				table.insert(batch, { k = "O", id = oname, d = { name = oname, kind = o.kind, z = sp.z, x = sp.x, y = sp.y } })
				sent = sent + 1
			end
		end
	else
		local maxBatch = math.min(12, #(self.pendingDeltas))
		for _ = 1, maxBatch do
			table.insert(batch, table.remove(self.pendingDeltas, 1))
		end
	end

	if #batch == 0 then return 0 end
	local wire = PluribusHiveDataDump._SerializeJSON and PluribusHiveDataDump._SerializeJSON({ v = 1, batch = batch }) or nil
	if not wire or wire == "" then return 0 end
	PluribusHive:Send("DUMP_BATCH", wire, targetChan, nil, false)
	self.lastSyncAt = GetNow()
	if manual then
		SafePrint(string.format("|cff00ff88DataDump Sync:|r %d Einträge an %s gesendet!", #batch, targetChan))
	end
	return #batch
end

function PluribusHiveDataDump:RequestPeerSync()
	if not PluribusHive or not PluribusHive.Send then return end
	local chan = (IsInGuild and IsInGuild() and "GUILD") or (IsInRaid and IsInRaid() and "RAID") or (IsInGroup and IsInGroup() and "PARTY")
	if not chan then
		SafePrint("|cffffcc00DataDump Sync:|r Keine Gilde oder Gruppe aktiv.")
		return
	end
	PluribusHive:Send("DUMP_REQ", tostring(GetNow()), chan, nil, true)
	self:BroadcastDeltas(true, chan)
end

-- ============================================================================
-- EXPORTABLE LUA / JSON DATADUMP WINDOW (RESIZABLE!)
-- ============================================================================
local function EscapeJSON(s)
	s = tostring(s or "")
	s = s:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n"):gsub("\r", "")
	return '"' .. s .. '"'
end

local function SerializeJSON(val, depth)
	depth = depth or 0
	if depth > 6 then return "null" end
	local t = type(val)
	if t == "nil" then return "null"
	elseif t == "boolean" then return val and "true" or "false"
	elseif t == "number" then return tostring(val)
	elseif t == "string" then return EscapeJSON(val)
	elseif t == "table" then
		local isArr = true
		local maxI, cnt = 0, 0
		for k in pairs(val) do
			cnt = cnt + 1
			if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then isArr = false; break end
			if k > maxI then maxI = k end
		end
		if isArr and maxI == cnt and cnt > 0 then
			local parts = {}
			for i = 1, maxI do parts[i] = SerializeJSON(val[i], depth + 1) end
			return "[" .. table.concat(parts, ",") .. "]"
		else
			local parts = {}
			for k, v in pairs(val) do
				table.insert(parts, EscapeJSON(tostring(k)) .. ":" .. SerializeJSON(v, depth + 1))
			end
			return "{" .. table.concat(parts, ",") .. "}"
		end
	end
	return "null"
end

PluribusHiveDataDump._SerializeJSON = SerializeJSON

-- Lightweight pure-Lua 5.1 JSON decoder for cross-client DUMP_BATCH sync
local function DecodeJSON(str)
	if type(str) ~= "string" or str == "" then return nil end
	local pos, len = 1, #str
	local parseVal
	local function skipWS()
		while pos <= len do
			local c = str:byte(pos)
			if c == 32 or c == 9 or c == 10 or c == 13 then pos = pos + 1 else break end
		end
	end
	local function parseStr()
		pos = pos + 1 -- skip opening "
		local out = {}
		while pos <= len do
			local ch = str:sub(pos, pos)
			if ch == '"' then pos = pos + 1; return table.concat(out) end
			if ch == "\\" then
				pos = pos + 1
				local esc = str:sub(pos, pos)
				if esc == "n" then table.insert(out, "\n")
				elseif esc == "r" then table.insert(out, "\r")
				elseif esc == "t" then table.insert(out, "\t")
				else table.insert(out, esc) end
				pos = pos + 1
			else
				table.insert(out, ch)
				pos = pos + 1
			end
		end
		return table.concat(out)
	end
	local function parseNum()
		local s, e = str:find("^-?%d+%.?%d*[eE]?[+-]?%d*", pos)
		if not s then return nil end
		pos = e + 1
		return tonumber(str:sub(s, e))
	end
	local function parseArr()
		pos = pos + 1
		local arr = {}
		skipWS()
		if str:sub(pos, pos) == "]" then pos = pos + 1; return arr end
		while pos <= len do
			skipWS()
			table.insert(arr, parseVal())
			skipWS()
			local sep = str:sub(pos, pos)
			if sep == "," then pos = pos + 1
			elseif sep == "]" then pos = pos + 1; break
			else break end
		end
		return arr
	end
	local function parseObj()
		pos = pos + 1
		local obj = {}
		skipWS()
		if str:sub(pos, pos) == "}" then pos = pos + 1; return obj end
		while pos <= len do
			skipWS()
			if str:sub(pos, pos) ~= '"' then break end
			local k = parseStr()
			skipWS()
			if str:sub(pos, pos) ~= ":" then break end
			pos = pos + 1
			skipWS()
			obj[k] = parseVal()
			skipWS()
			local sep = str:sub(pos, pos)
			if sep == "," then pos = pos + 1
			elseif sep == "}" then pos = pos + 1; break
			else break end
		end
		return obj
	end
	parseVal = function()
		skipWS()
		local ch = str:sub(pos, pos)
		if ch == '"' then return parseStr()
		elseif ch == "{" then return parseObj()
		elseif ch == "[" then return parseArr()
		elseif str:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
		elseif str:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
		elseif str:sub(pos, pos + 3) == "null" then pos = pos + 4; return nil
		else return parseNum() end
	end
	local ok, res = pcall(parseVal)
	return ok and res or nil
end

function PluribusHiveDataDump:OpenExportModal()
	local UI = PluribusUIFramework
	local f = _G.PluribusDataDumpExportFrame
	if not f then
		f = CreateFrame("Frame", "PluribusDataDumpExportFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
		f:SetSize(640, 440)
		f:SetPoint("CENTER")
		f:SetFrameStrata("DIALOG")
		f:SetMovable(true)
		f:EnableMouse(true)
		f:RegisterForDrag("LeftButton")
		f:SetScript("OnDragStart", f.StartMoving)
		f:SetScript("OnDragStop", f.StopMovingOrSizing)
		if UI and UI.ApplyBackdrop then
			UI:ApplyBackdrop(f, 0.05, 0.08, 0.13, 0.98, 0.24, 0.36, 0.52, 0.95)
		end
		if UI and UI.MakeResizable then
			UI:MakeResizable(f, { storageKey = "PluribusDataDumpExportFrame", minWidth = 440, minHeight = 300, maxWidth = 1080, maxHeight = 780 })
		end

		local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
		title:SetPoint("TOPLEFT", 14, -12)
		title:SetText("|cff00ccffPluribus DataDump Export|r |cff888888(SavedVariables oder Copy-Paste JSON)|r")

		local closeBtn = CreateFrame("Button", nil, f, "UIPanelCloseButton")
		closeBtn:SetPoint("TOPRIGHT", -4, -4)

		local hint = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		hint:SetPoint("TOPLEFT", 14, -36)
		hint:SetPoint("TOPRIGHT", -14, -36)
		hint:SetJustifyH("LEFT")
		hint:SetText("|cff00ff88Hinweis:|r Dein kompletter Dump wird bei /reload automatisch in |cffffd100WTF\\Account\\<ACC>\\SavedVariables\\PluribusCore.lua|r gespeichert! Python-Import: |cff00ccffpython3 tools/fetch_wowhead_db.py --import-dump PluribusCore.lua|r")

		local sf = CreateFrame("ScrollFrame", "PluribusDataDumpScroll", f, "UIPanelScrollFrameTemplate")
		sf:SetPoint("TOPLEFT", 14, -68)
		sf:SetPoint("BOTTOMRIGHT", -34, 44)

		local eb = CreateFrame("EditBox", nil, sf)
		eb:SetMultiLine(true)
		eb:SetFontObject("ChatFontNormal")
		eb:SetWidth(580)
		eb:SetAutoFocus(false)
		eb:SetScript("OnEscapePressed", function() f:Hide() end)
		sf:SetScrollChild(eb)
		f.editBox = eb

		local selBtn = UI and UI:CreateButton(f, "Alles markieren (Strg+C)", 180, 26, function()
			eb:SetFocus()
			eb:HighlightText()
		end, true) or CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
		selBtn:SetSize(180, 26)
		selBtn:SetPoint("BOTTOMLEFT", 14, 10)

		local clrBtn = UI and UI:CreateButton(f, "Dump zurücksetzen", 140, 26, function()
			if _G.PluribusCoreDB then _G.PluribusCoreDB.DataDump = nil end
			PluribusHiveDataDump:GetDumpDB()
			eb:SetText("{}")
			SafePrint("|cffff8800DataDump zurückgesetzt.|r")
		end, false) or CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
		clrBtn:SetSize(140, 26)
		clrBtn:SetPoint("BOTTOMRIGHT", -24, 10)
	end

	local dd = self:GetDumpDB()
	local jsonStr = SerializeJSON({
		schema = dd.schema,
		client = dd.client,
		updatedAt = dd.updatedAt,
		items = dd.items,
		npcs = dd.npcs,
		quests = dd.quests,
		objects = dd.objects,
		spells = dd.spells,
		indoor = dd.indoor,
		mobAbilities = dd.mobAbilities,
	})
	f.editBox:SetText(jsonStr)
	f.editBox:HighlightText()
	f:Show()
end

-- ============================================================================
-- INITIALIZATION & EVENT HOOKS
-- ============================================================================
function PluribusHiveDataDump:Initialize()
	if self.initialized then return end
	self.initialized = true
	self:GetDumpDB()

	if PluribusHive and PluribusHive.RegisterHandler then
		PluribusHive:RegisterHandler("DUMP_BATCH", function(sender, body)
			local data = type(body) == "table" and body or DecodeJSON(body)
			if type(data) ~= "table" or type(data.batch) ~= "table" then return end
			local merged = 0
			for _, delta in ipairs(data.batch) do
				if self:MergeRemoteDelta(delta, sender) then
					merged = merged + 1
				end
			end
			if merged > 0 and _G.PluribusMainFrame and _G.PluribusMainFrame:IsShown() and _G.PluribusHiveCompute and _G.PluribusHiveCompute.RefreshUI then
				_G.PluribusHiveCompute:RefreshUI()
			end
		end)

		PluribusHive:RegisterHandler("DUMP_REQ", function(sender)
			if not sender or (PluribusHive.SamePlayer and PluribusHive:SamePlayer(sender, PluribusHive:GetPlayerShortName())) then return end
			self:BroadcastDeltas(false)
		end)
	end

	local f = CreateFrame("Frame")
	for _, ev in ipairs({
		"PLAYER_TARGET_CHANGED",
		"UPDATE_MOUSEOVER_UNIT",
		"MERCHANT_SHOW",
		"LOOT_OPENED",
		"QUEST_DETAIL",
		"QUEST_COMPLETE",
		"QUEST_LOG_UPDATE",
		"TRAINER_SHOW",
		"BAG_UPDATE_DELAYED",
		"ZONE_CHANGED",
		"ZONE_CHANGED_INDOORS",
		"ZONE_CHANGED_NEW_AREA",
		"UNIT_SPELLCAST_SENT",
	}) do
		pcall(f.RegisterEvent, f, ev)
	end

	local tick = 0
	f:SetScript("OnUpdate", function(_, elapsed)
		tick = tick + (elapsed or 0)
		if tick >= 2.5 then
			tick = 0
			pcall(self.SampleIndoorTransition, self)
			if #(self.pendingDeltas) >= 6 and (GetNow() - (self.lastSyncAt or 0)) >= 45 then
				pcall(self.BroadcastDeltas, self, false)
			end
		end
	end)

	f:SetScript("OnEvent", function(_, event, arg1, arg2, arg3, arg4)
		pcall(function()
			if event == "PLAYER_TARGET_CHANGED" then
				local nid = self:RecordUnit("target")
				if nid then
					self.lastTargetNpcID = nid
					self.lastTargetName = UnitName and SafeStr(UnitName("target")) or nil
				end
			elseif event == "UPDATE_MOUSEOVER_UNIT" then
				self:RecordUnit("mouseover")
			elseif event == "MERCHANT_SHOW" then
				self:RecordMerchant()
			elseif event == "LOOT_OPENED" then
				self:RecordLoot()
			elseif event == "QUEST_DETAIL" then
				self:RecordQuest("DETAIL")
			elseif event == "QUEST_COMPLETE" then
				self:RecordQuest("COMPLETE")
			elseif event == "QUEST_LOG_UPDATE" then
				if C_Timer and C_Timer.After then
					if not self._questLogDebounce then
						self._questLogDebounce = true
						C_Timer.After(0.35, function()
							self._questLogDebounce = false
							pcall(self.RecordQuestLog, self)
						end)
					end
				else
					self:RecordQuestLog()
				end
			elseif event == "TRAINER_SHOW" then
				self:RecordTrainer()
			elseif event == "BAG_UPDATE_DELAYED" then
				if C_Timer and C_Timer.After then
					if not self._bagsDebounce then
						self._bagsDebounce = true
						C_Timer.After(0.45, function()
							self._bagsDebounce = false
							pcall(self.RecordBags, self)
						end)
					end
				else
					self:RecordBags()
				end
			elseif event == "ZONE_CHANGED" or event == "ZONE_CHANGED_INDOORS" or event == "ZONE_CHANGED_NEW_AREA" then
				self:SampleIndoorTransition()
			elseif event == "UNIT_SPELLCAST_SENT" and not IsSecretVal(arg1) and arg1 == "player" then
				local targetName = SafeStr(arg2)
				local spellName = SafeGetSpellName(arg4)
				local low = string.lower(spellName)
				if targetName and targetName ~= "" then
					if low:find("kräuter") or low:find("herb") then
						self.lastCastGather = { name = targetName, kind = "herb" }
					elseif low:find("bergbau") or low:find("mining") then
						self.lastCastGather = { name = targetName, kind = "ore" }
					elseif low:find("öffnen") or low:find("opening") then
						self.lastCastGather = { name = targetName, kind = "chest" }
					end
				end
			end
		end)
	end)
end

return PluribusHiveDataDump
