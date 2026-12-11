-- PluribusHive On-Demand Network Game Database
-- Guild P2P on-demand item/quest/NPC lookup (DBREQ / DBRES) + periodic revision sync (DBVER)
-- Works standalone with built-in/Wowhead-synced PluribusWowheadCache AND integrates optional QuestieDB / WoWHeadDB / GathererDB

PluribusHiveNetworkDB = {
	initialized = false,
	pendingRequests = {},
	missingQueue = {},
	recentReqResponses = {},
	_recentReqCount = 0,
	_pendingDeltaBroadcast = false,
	_versionTicker = nil,
	lastVersionCheck = 0,
	lastPeerBroadcast = 0,
	dataRevision = 1,
	_countsInitialized = false,
	_counts = { items = 0, quests = 0, npcs = 0, missing = 0 },
}
_G.PluribusHiveNetworkDB = PluribusHiveNetworkDB

function PluribusHiveNetworkDB:GetDataRevision()
	return self.dataRevision or 1
end

function PluribusHiveNetworkDB:EnsureCounts(forceRefresh)
	if self._countsInitialized and not forceRefresh then
		return self._counts
	end
	local store = self:GetStore()
	local items, quests, npcs, missing = 0, 0, 0, 0
	for _ in pairs(store.items) do items = items + 1 end
	for _ in pairs(store.quests) do quests = quests + 1 end
	for _ in pairs(store.npcs) do npcs = npcs + 1 end
	for _ in pairs(self.missingQueue) do missing = missing + 1 end
	local c = self._counts
	if not c then
		c = {}
		self._counts = c
	end
	c.items = items
	c.quests = quests
	c.npcs = npcs
	c.missing = missing
	self._countsInitialized = true
	return c
end

function PluribusHiveNetworkDB:SyncCachedStats()
	local store = self:GetStore()
	local c = self._counts
	local stats = self._cachedStats
	if not stats then
		stats = {}
		self._cachedStats = stats
	end
	stats.revision = store.revision or 1
	stats.items = (c and c.items) or 0
	stats.quests = (c and c.quests) or 0
	stats.npcs = (c and c.npcs) or 0
	stats.missing = (c and c.missing) or 0
	stats.hasQuestieDB = _G.QuestieDB ~= nil
	stats.hasPluribusDB = _G.PluribusDB ~= nil
	stats.hasWowheadDB = (_G.PluribusDB ~= nil or _G.WoWHeadDB ~= nil or _G.WowHeadDB ~= nil)
	stats.hasGathererDB = (_G.GathererDB ~= nil or _G.GatherMate2 ~= nil)
	self._statsDirty = false
	return stats
end

function PluribusHiveNetworkDB:ScheduleSyncCachedStats()
	if not self._countsInitialized then return end
	self._statsDirty = true
	if self._statsSyncPending then return end
	local afterFn = (_G.PluribusCore and _G.PluribusCore.After) or (C_Timer and C_Timer.After)
	if afterFn then
		self._statsSyncPending = true
		local function flush()
			PluribusHiveNetworkDB._statsSyncPending = false
			if PluribusHiveNetworkDB._statsDirty then
				PluribusHiveNetworkDB:SyncCachedStats()
			end
		end
		if _G.PluribusCore and _G.PluribusCore.After then
			_G.PluribusCore:After(1.0, flush)
		else
			C_Timer.After(1.0, flush)
		end
	else
		self:SyncCachedStats()
	end
end

local VERSION_CHECK_INTERVAL = 900 -- 15 minutes periodic network update check
local DBREQ_RESPONSE_COOLDOWN = 12 -- seconds per kind:id before re-broadcasting DBRES
local DBREQ_CLEANUP_INTERVAL = 30 -- throttle recentReqResponses cleanup to at most once every 30s
local DBREQ_CLEANUP_BATCH_CAP = 64 -- cap entries scanned per cleanup pass
local DBVER_DELTA_COOLDOWN = 30 -- seconds between peer delta broadcasts
local PENDING_REQUEST_TTL = 3600 -- 1 hour TTL for pendingRequests and missingQueue
local MAX_QUEUE_ENTRIES = 500 -- hard cap to prevent unbounded memory growth

-- Static file-scope comparator & reusable scratch table for PruneRequestQueues (Issue #156)
local _pruneOrderScratch = {}
local _pruneItemPool = {}
local function ComparePruneEntries(a, b)
	return a.ts < b.ts
end

function PluribusHiveNetworkDB:PruneRequestQueues(now, nowUnix)
	now = now or (GetTime and GetTime()) or 0
	nowUnix = nowUnix or (time and time()) or 0

	local pendingCount = 0
	for k, ts in pairs(self.pendingRequests) do
		if type(ts) ~= "number" or (now - ts) > PENDING_REQUEST_TTL or ts > (now + 60) then
			self.pendingRequests[k] = nil
		else
			pendingCount = pendingCount + 1
		end
	end
	if pendingCount > MAX_QUEUE_ENTRIES then
		local nOrd = 0
		for k, ts in pairs(self.pendingRequests) do
			nOrd = nOrd + 1
			local rec = _pruneItemPool[nOrd]
			if not rec then
				rec = {}
				_pruneItemPool[nOrd] = rec
			end
			rec.k = k
			rec.ts = ts
			_pruneOrderScratch[nOrd] = rec
		end
		for i = nOrd + 1, #_pruneOrderScratch do
			_pruneOrderScratch[i] = nil
		end
		table.sort(_pruneOrderScratch, ComparePruneEntries)
		local toDrop = nOrd - MAX_QUEUE_ENTRIES
		for i = 1, toDrop do
			self.pendingRequests[_pruneOrderScratch[i].k] = nil
		end
		for i = 1, nOrd do
			_pruneOrderScratch[i] = nil
		end
	end

	local missingCount = 0
	local removedMissing = 0
	for k, entry in pairs(self.missingQueue) do
		local seenAt = type(entry) == "table" and tonumber(entry.seenAt) or 0
		if seenAt > 0 and nowUnix > 0 and (nowUnix - seenAt) > PENDING_REQUEST_TTL then
			self.missingQueue[k] = nil
			removedMissing = removedMissing + 1
		else
			missingCount = missingCount + 1
		end
	end
	if missingCount > MAX_QUEUE_ENTRIES then
		local nOrd = 0
		for k, entry in pairs(self.missingQueue) do
			nOrd = nOrd + 1
			local rec = _pruneItemPool[nOrd]
			if not rec then
				rec = {}
				_pruneItemPool[nOrd] = rec
			end
			rec.k = k
			rec.ts = (type(entry) == "table" and tonumber(entry.seenAt)) or 0
			_pruneOrderScratch[nOrd] = rec
		end
		for i = nOrd + 1, #_pruneOrderScratch do
			_pruneOrderScratch[i] = nil
		end
		table.sort(_pruneOrderScratch, ComparePruneEntries)
		local toDrop = nOrd - MAX_QUEUE_ENTRIES
		for i = 1, toDrop do
			self.missingQueue[_pruneOrderScratch[i].k] = nil
			removedMissing = removedMissing + 1
		end
		for i = 1, nOrd do
			_pruneOrderScratch[i] = nil
		end
		missingCount = MAX_QUEUE_ENTRIES
	end

	if removedMissing > 0 and self._countsInitialized and self._counts then
		self._counts.missing = missingCount
		self:ScheduleSyncCachedStats()
	end
	self._lastQueuePrune = now
end

local function SafeClean(str)
	return tostring(str or ""):gsub("[|\t\r\n]", " "):sub(1, 140)
end

function PluribusHiveNetworkDB:GetStore()
	local db = PluribusHive:GetDB()
	db.gameDB = db.gameDB or { revision = 1, updatedAt = 0, items = {}, quests = {}, npcs = {} }
	db.gameDB.items = db.gameDB.items or {}
	db.gameDB.quests = db.gameDB.quests or {}
	db.gameDB.npcs = db.gameDB.npcs or {}
	return db.gameDB
end

-- Merge bundled / companion-fetched PluribusWowheadCache into persistent Hive DB
function PluribusHiveNetworkDB:SeedFromWowheadCache()
	local cache = _G.PluribusWowheadCache
	if type(cache) ~= "table" then return 0 end
	local store = self:GetStore()
	local added = 0

	if (cache.revision or 1) > (store.revision or 0) then
		store.revision = cache.revision
		store.updatedAt = cache.updatedAt or time()
	end

	local newItems, newQuests, newNpcs = 0, 0, 0
	for id, entry in pairs(cache.items or {}) do
		local numID = tonumber(id)
		if numID and type(entry) == "table" then
			local existing = store.items[numID]
			if not existing or (cache.revision or 1) >= (existing.rev or 0) then
				if not existing then newItems = newItems + 1 end
				store.items[numID] = {
					id = numID,
					name = entry.name or ("Item #" .. numID),
					quality = entry.quality or 1,
					ilvl = entry.ilvl or 0,
					source = entry.source or "",
					rev = cache.revision or 1,
					via = "Wowhead",
				}
				added = added + 1
			end
		end
	end

	for id, entry in pairs(cache.quests or {}) do
		local numID = tonumber(id)
		if numID and type(entry) == "table" then
			local existing = store.quests[numID]
			if not existing or (cache.revision or 1) >= (existing.rev or 0) then
				if not existing then newQuests = newQuests + 1 end
				store.quests[numID] = {
					id = numID,
					name = entry.name or ("Quest #" .. numID),
					level = entry.level or 0,
					zone = entry.zone or "",
					summary = entry.summary or "",
					rev = cache.revision or 1,
					via = "Wowhead",
				}
				added = added + 1
			end
		end
	end

	for id, entry in pairs(cache.npcs or {}) do
		local numID = tonumber(id)
		if numID and type(entry) == "table" then
			local existing = store.npcs[numID]
			if not existing or (cache.revision or 1) >= (existing.rev or 0) then
				if not existing then newNpcs = newNpcs + 1 end
				store.npcs[numID] = {
					id = numID,
					name = entry.name or ("NPC #" .. numID),
					zone = entry.zone or "",
					note = entry.note or "",
					rev = cache.revision or 1,
					via = "Wowhead",
				}
				added = added + 1
			end
		end
	end

	if added > 0 then
		if self._countsInitialized then
			self._counts.items = (self._counts.items or 0) + newItems
			self._counts.quests = (self._counts.quests or 0) + newQuests
			self._counts.npcs = (self._counts.npcs or 0) + newNpcs
		end
		self.dataRevision = (self.dataRevision or 1) + 1
		if self._countsInitialized then
			self:SyncCachedStats()
		end
	end

	return added
end

-- Query PluribusDB and optional external databases (QuestieDB / WoWHeadDB) if installed, never required
function PluribusHiveNetworkDB:LookupOptionalExternal(kind, id)
	id = tonumber(id)
	if not id then return nil end

	-- First-class PluribusDB addon (generated via tools/fetch_wowhead_db.py)
	local pdb = _G.PluribusDB
	if type(pdb) == "table" then
		local e = nil
		if type(pdb.Lookup) == "function" then
			e = pdb:Lookup(kind, id)
		else
			local raw = (kind == "item" and pdb.Items and pdb.Items[id])
				or (kind == "quest" and pdb.Quests and pdb.Quests[id])
				or (kind == "npc" and pdb.NPCs and pdb.NPCs[id])
				or (kind == "object" and pdb.Objects and pdb.Objects[id])
				or (kind == "spell" and pdb.Spells and pdb.Spells[id])
			if type(raw) == "table" then
				e = raw
			elseif type(raw) == "string" then
				if kind == "item" then
					local qStr, ilvlStr, name = string.match(raw, "^(%d*)|(%d*)|(.*)$")
					if name ~= nil then
						e = { name = name, q = tonumber(qStr), ilvl = tonumber(ilvlStr) }
					else
						e = { name = raw }
					end
				else
					e = { name = raw }
				end
			end
		end
		if type(e) == "table" then
			if kind == "item" then
				return { id = id, name = e.name or ("Item #" .. id), quality = e.q or e.quality or 1, ilvl = e.ilvl or 0, source = e.src or e.source or "PluribusDB", via = "PluribusDB" }
			elseif kind == "quest" then
				local summary = (e.giver and e.giver ~= "" and ("Giver: " .. e.giver) or "")
				return { id = id, name = e.name or ("Quest #" .. id), level = e.lvl or e.level or 0, zone = e.zone or "", summary = summary ~= "" and summary or "PluribusDB", via = "PluribusDB" }
			elseif kind == "npc" then
				local note = (e.boss and "Boss" or (e.type or "NPC")) .. (e.lvl and (" Lv" .. tostring(e.lvl)) or "")
				return { id = id, name = e.name or ("NPC #" .. id), zone = e.zone or "", note = note, via = "PluribusDB" }
			elseif kind == "object" then
				return { id = id, name = e.name or ("Object #" .. id), prof = e.prof or "", skill = e.skill or 0, zones = e.zones or {}, via = "PluribusDB" }
			elseif kind == "spell" then
				return { id = id, name = e.name or ("Spell #" .. id), school = e.school or "Spell", desc = e.desc or "", via = "PluribusDB" }
			end
		end
	end

	-- Optional WoWHeadDB
	local wh = _G.WoWHeadDB or _G.WowHeadDB
	if type(wh) == "table" then
		if kind == "item" and wh.items and wh.items[id] then
			local e = wh.items[id]
			return { id = id, name = e.name or ("Item #" .. id), quality = e.quality or 1, ilvl = e.ilvl or 0, source = e.source or e.drop or "WoWHeadDB", via = "WoWHeadDB" }
		elseif kind == "quest" and wh.quests and wh.quests[id] then
			local e = wh.quests[id]
			return { id = id, name = e.name or ("Quest #" .. id), level = e.level or 0, zone = e.zone or "", summary = e.summary or "WoWHeadDB", via = "WoWHeadDB" }
		elseif kind == "npc" and wh.npcs and wh.npcs[id] then
			local e = wh.npcs[id]
			return { id = id, name = e.name or ("NPC #" .. id), zone = e.zone or "", note = e.note or "WoWHeadDB", via = "WoWHeadDB" }
		end
	end

	-- Optional QuestieDB
	if kind == "quest" and _G.QuestieDB and _G.QuestieDB.GetQuest then
		local ok, q = pcall(_G.QuestieDB.GetQuest, _G.QuestieDB, id)
		if ok and type(q) == "table" and q.name then
			return { id = id, name = q.name, level = q.level or 0, zone = tostring(q.zoneOrSort or ""), summary = "QuestieDB", via = "QuestieDB" }
		end
	end

	return nil
end

function PluribusHiveNetworkDB:GetEntry(kind, id)
	id = tonumber(id)
	if not id then return nil end
	local store = self:GetStore()
	local bucket, countKey
	if kind == "item" then
		bucket, countKey = store.items, "items"
	elseif kind == "quest" then
		bucket, countKey = store.quests, "quests"
	elseif kind == "npc" then
		bucket, countKey = store.npcs, "npcs"
	elseif kind == "object" or kind == "spell" then
		return self:LookupOptionalExternal(kind, id)
	else
		return nil
	end
	if bucket[id] then
		return bucket[id]
	end
	local ext = self:LookupOptionalExternal(kind, id)
	if ext then
		bucket[id] = ext
		if self._countsInitialized then
			self._counts[countKey] = (self._counts[countKey] or 0) + 1
			self:SyncCachedStats()
		end
		self.dataRevision = (self.dataRevision or 1) + 1
		return ext
	end
	return nil
end

function PluribusHiveNetworkDB:GetItem(itemID)
	return self:GetEntry("item", itemID)
end

function PluribusHiveNetworkDB:GetQuest(questID)
	return self:GetEntry("quest", questID)
end

-- Request missing data on-demand from guild peers (rate-limited per ID)
function PluribusHiveNetworkDB:RequestEntry(kind, id)
	id = tonumber(id)
	if not id or id <= 0 then return false end
	if kind ~= "item" and kind ~= "quest" and kind ~= "npc" then return false end
	if self:GetEntry(kind, id) then return true end
	if not PluribusHive:GetConfig().shareGameDB then return false end

	local key = kind .. ":" .. id
	local now = (GetTime and GetTime()) or 0
	if not self._lastQueuePrune or (now - self._lastQueuePrune) >= 300 then
		self:PruneRequestQueues(now)
	end
	if self.pendingRequests[key] and (now - self.pendingRequests[key]) < 120 then
		return false
	end
	self.pendingRequests[key] = now
	if not self.missingQueue[key] and self._countsInitialized then
		self._counts.missing = (self._counts.missing or 0) + 1
		self:SyncCachedStats()
	end
	self.missingQueue[key] = { kind = kind, id = id, seenAt = (time and time()) or 0 }

	PluribusHive:Send("DBREQ", string.format("%s|%d", kind, id), "GUILD")
	return true
end

function PluribusHiveNetworkDB:RequestItem(itemID)
	return self:RequestEntry("item", itemID)
end

function PluribusHiveNetworkDB:RequestQuest(questID)
	return self:RequestEntry("quest", questID)
end

-- Broadcast a version beacon so guildmates with newer Wowhead cache revisions can share updates
function PluribusHiveNetworkDB:CheckForNetworkUpdates()
	self:PruneRequestQueues()
	if not PluribusHive:GetConfig().shareGameDB then return end
	local stats = self:GetStats()
	self.lastVersionCheck = (GetTime and GetTime()) or 0
	PluribusHive:Send("DBVER", string.format("%d|%d", stats.revision or 1, stats.items or 0), "GUILD")
end

-- Share a compact batch of newer entries to a guildmate requesting updates
function PluribusHiveNetworkDB:SendRecentDelta(target, peerRev)
	local store = self:GetStore()
	local sent = 0
	for id, e in pairs(store.items) do
		if (e.rev or 1) > (peerRev or 0) then
			local payload = string.format("item|%d|%s|%d|%d|%s|%d",
				id, SafeClean(e.name), e.quality or 1, e.ilvl or 0, SafeClean(e.source), e.rev or store.revision or 1)
			PluribusHive:Send("DBRES", payload, target and "WHISPER" or "GUILD", target)
			sent = sent + 1
			if sent >= 25 then break end
		end
	end
end

function PluribusHiveNetworkDB:GetStats(forceRefresh)
	self:EnsureCounts(forceRefresh == true)
	return self:SyncCachedStats()
end

function PluribusHiveNetworkDB:GetMissingIDsString(kind)
	kind = kind or "item"
	local ids = {}
	for _, m in pairs(self.missingQueue) do
		if m.kind == kind then
			table.insert(ids, tostring(m.id))
		end
	end
	table.sort(ids)
	return table.concat(ids, ", ")
end

function PluribusHiveNetworkDB:Initialize()
	if self.initialized then return end
	self.initialized = true

	self:SeedFromWowheadCache()

	-- Respond to on-demand guild item/quest/NPC lookups (with per-key cooldown to prevent guild spam)
	PluribusHive:RegisterHandler("DBREQ", function(sender, body)
		if not PluribusHive:GetConfig().shareGameDB or type(body) ~= "string" then return end
		local kind, idStr = body:match("^([^|]+)|(%d+)$")
		local id = tonumber(idStr)
		if (kind ~= "item" and kind ~= "quest" and kind ~= "npc") or not id then return end

		local now = GetTime and GetTime() or 0
		local reqKey = kind .. ":" .. id
		local lastSent = PluribusHiveNetworkDB.recentReqResponses[reqKey]
		if lastSent and (now - lastSent) < DBREQ_RESPONSE_COOLDOWN then
			return
		end

		local entry = PluribusHiveNetworkDB:GetEntry(kind, id)
		if entry then
			local lastCleanup = PluribusHiveNetworkDB._lastRecentReqCleanup or -DBREQ_CLEANUP_INTERVAL
			if (PluribusHiveNetworkDB._recentReqCount or 0) >= 200 and (now - lastCleanup) >= DBREQ_CLEANUP_INTERVAL then
				PluribusHiveNetworkDB._lastRecentReqCleanup = now
				local scanned = 0
				for k, ts in pairs(PluribusHiveNetworkDB.recentReqResponses) do
					scanned = scanned + 1
					if (now - ts) >= DBREQ_RESPONSE_COOLDOWN then
						PluribusHiveNetworkDB.recentReqResponses[k] = nil
						PluribusHiveNetworkDB._recentReqCount = math.max(0, (PluribusHiveNetworkDB._recentReqCount or 0) - 1)
					end
					if scanned >= DBREQ_CLEANUP_BATCH_CAP then break end
				end
			end
			if not PluribusHiveNetworkDB.recentReqResponses[reqKey] then
				PluribusHiveNetworkDB._recentReqCount = (PluribusHiveNetworkDB._recentReqCount or 0) + 1
			end
			PluribusHiveNetworkDB.recentReqResponses[reqKey] = now

			local store = PluribusHiveNetworkDB:GetStore()
			if kind == "item" then
				local payload = string.format("item|%d|%s|%d|%d|%s|%d",
					id, SafeClean(entry.name), tonumber(entry.quality) or 1, tonumber(entry.ilvl) or 0, SafeClean(entry.source), tonumber(entry.rev or store.revision) or 1)
				PluribusHive:Send("DBRES", payload, "GUILD")
			elseif kind == "quest" then
				local z = tostring(entry.zone or "")
				local sum = tostring(entry.summary or "")
				local payload = string.format("quest|%d|%s|%d|0|%s|%d",
					id, SafeClean(entry.name), tonumber(entry.level) or 0, SafeClean(z .. (sum ~= "" and (" - " .. sum) or "")), tonumber(entry.rev or store.revision) or 1)
				PluribusHive:Send("DBRES", payload, "GUILD")
			elseif kind == "npc" then
				local z = tostring(entry.zone or "")
				local note = tostring(entry.note or "")
				local payload = string.format("npc|%d|%s|0|0|%s|%d",
					id, SafeClean(entry.name), SafeClean(z .. (note ~= "" and (" - " .. note) or "")), tonumber(entry.rev or store.revision) or 1)
				PluribusHive:Send("DBRES", payload, "GUILD")
			end
		end
	end)

	-- Receive P2P game database records from guildmates
	PluribusHive:RegisterHandler("DBRES", function(sender, body)
		if type(body) ~= "string" then return end
		local kind, idStr, name, n1, n2, desc, revStr = body:match("^([^|]+)|(%d+)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|?(.*)$")
		local id = tonumber(idStr)
		if (kind ~= "item" and kind ~= "quest" and kind ~= "npc") or not id or not name or name == "" then return end

		local safeSender = tostring(sender or "Peer")
		local store = PluribusHiveNetworkDB:GetStore()
		local rev = tonumber(revStr) or store.revision or 1
		if rev > (store.revision or 1) then
			store.revision = rev
			store.updatedAt = time and time() or 0
		end

		if kind == "item" then
			local isNew = store.items[id] == nil
			store.items[id] = { id = id, name = name, quality = tonumber(n1) or 1, ilvl = tonumber(n2) or 0, source = desc or "", rev = rev, via = "Hive:" .. safeSender }
			if isNew and PluribusHiveNetworkDB._countsInitialized then
				PluribusHiveNetworkDB._counts.items = (PluribusHiveNetworkDB._counts.items or 0) + 1
			end
		elseif kind == "quest" then
			local isNew = store.quests[id] == nil
			store.quests[id] = { id = id, name = name, level = tonumber(n1) or 0, zone = desc or "", summary = "", rev = rev, via = "Hive:" .. safeSender }
			if isNew and PluribusHiveNetworkDB._countsInitialized then
				PluribusHiveNetworkDB._counts.quests = (PluribusHiveNetworkDB._counts.quests or 0) + 1
			end
		elseif kind == "npc" then
			local isNew = store.npcs[id] == nil
			store.npcs[id] = { id = id, name = name, zone = desc or "", note = "", rev = rev, via = "Hive:" .. safeSender }
			if isNew and PluribusHiveNetworkDB._countsInitialized then
				PluribusHiveNetworkDB._counts.npcs = (PluribusHiveNetworkDB._counts.npcs or 0) + 1
			end
		end

		local mKey = kind .. ":" .. id
		local now = GetTime and GetTime() or 0
		if not PluribusHiveNetworkDB.recentReqResponses[mKey] then
			PluribusHiveNetworkDB._recentReqCount = (PluribusHiveNetworkDB._recentReqCount or 0) + 1
		end
		PluribusHiveNetworkDB.recentReqResponses[mKey] = now
		if PluribusHiveNetworkDB.missingQueue[mKey] ~= nil and PluribusHiveNetworkDB._countsInitialized then
			PluribusHiveNetworkDB._counts.missing = math.max(0, (PluribusHiveNetworkDB._counts.missing or 0) - 1)
		end
		PluribusHiveNetworkDB.missingQueue[mKey] = nil
		PluribusHiveNetworkDB.dataRevision = (PluribusHiveNetworkDB.dataRevision or 1) + 1
		if PluribusHiveNetworkDB._countsInitialized then
			PluribusHiveNetworkDB:ScheduleSyncCachedStats()
		end
	end)

	-- Periodic revision beacon: if we have a newer DB revision than a guildmate, push delta updates with jitter!
	PluribusHive:RegisterHandler("DBVER", function(sender, body)
		if not PluribusHive:GetConfig().shareGameDB or type(body) ~= "string" then return end
		local peerRevStr = body:match("^(%d+)")
		local peerRev = tonumber(peerRevStr) or 1
		local store = PluribusHiveNetworkDB:GetStore()
		if (store.revision or 1) > peerRev then
			local now = GetTime and GetTime() or 0
			if PluribusHiveNetworkDB._pendingDeltaBroadcast then return end
			if (now - PluribusHiveNetworkDB.lastPeerBroadcast) >= DBVER_DELTA_COOLDOWN then
				local function DispatchDelta()
					PluribusHiveNetworkDB._pendingDeltaBroadcast = false
					local ts = GetTime and GetTime() or 0
					if (ts - PluribusHiveNetworkDB.lastPeerBroadcast) < DBVER_DELTA_COOLDOWN then return end
					local liveStore = PluribusHiveNetworkDB:GetStore()
					if (liveStore.revision or 1) <= peerRev then return end
					PluribusHiveNetworkDB.lastPeerBroadcast = ts
					PluribusHiveNetworkDB:SendRecentDelta(sender, peerRev)
					PluribusHive:AddFeedEvent("DB", string.format("Shared DB rev %d updates with %s", tonumber(liveStore.revision) or 1, tostring(sender or "Peer")))
				end

				if C_Timer and C_Timer.After then
					PluribusHiveNetworkDB._pendingDeltaBroadcast = true
					local jitter = 0.5 + ((math.random and math.random() or 0.5) * 3.0)
					C_Timer.After(jitter, DispatchDelta)
				else
					DispatchDelta()
				end
			end
		end
	end)

	-- Late-load support if PluribusDB loads after PluribusCore
	local f = CreateFrame("Frame")
	pcall(f.RegisterEvent, f, "ADDON_LOADED")
	pcall(f.RegisterEvent, f, "PLAYER_ENTERING_WORLD")
	f:SetScript("OnEvent", function(_, event, addonName)
		if event == "ADDON_LOADED" and (addonName == "PluribusDB" or addonName == "WoWHeadDB" or addonName == "QuestieDB") then
			PluribusHiveNetworkDB:SeedFromWowheadCache()
		elseif event == "PLAYER_ENTERING_WORLD" then
			PluribusHiveNetworkDB:SeedFromWowheadCache()
			if C_Timer and C_Timer.After then
				C_Timer.After(12, function() PluribusHiveNetworkDB:CheckForNetworkUpdates() end)
			end
		end
	end)

	-- Periodic 15-minute network update check (prefer C_Timer.NewTicker to avoid a permanent per-frame OnUpdate)
	if C_Timer and C_Timer.NewTicker then
		self._versionTicker = C_Timer.NewTicker(VERSION_CHECK_INTERVAL, function()
			PluribusHiveNetworkDB:CheckForNetworkUpdates()
		end)
	else
		local checkAccum = 0
		f:SetScript("OnUpdate", function(_, elapsed)
			checkAccum = checkAccum + (elapsed or 0)
			if checkAccum >= VERSION_CHECK_INTERVAL then
				checkAccum = 0
				PluribusHiveNetworkDB:CheckForNetworkUpdates()
			end
		end)
	end
end

return PluribusHiveNetworkDB
