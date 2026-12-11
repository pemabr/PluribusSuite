-- ============================================================================
-- Pluribus Entity Tips — Item, Unit, Spell & Aura Inspector
-- Original clean-room implementation for the Pluribus Suite (GPLv3 License).
-- Multi-API hooks for Warcraft Forever 1.60.1 (TooltipDataProcessor + OnTooltipSetItem/Unit + direct Set* hooks)
-- Displays on Items: You/Alts/Guild Bag+Bank counts, Guild Profession Needs, AH Market Price,
--                    Hive DB, GearAdvisor, and Entity IDs (ItemID, EnchantID, iLvl, Stack, IconID)
-- Displays on Mobs/NPCs: Active Quest objectives, NPC ID, and PluribusDB info
-- Displays on Spells/Auras: Spell ID & PluribusDB spell summary
-- ============================================================================

PluribusHiveTooltips = {
	initialized = false,
	_recentMobTargets = {},
	_lastObjSnapshot = {},
}
_G.PluribusHiveTooltips = PluribusHiveTooltips
_G.PluribusEntityTips = PluribusHiveTooltips

-- Module-local weak-keyed registry so we NEVER write custom properties onto Blizzard's GameTooltip / ItemRefTooltip!
local tooltipState = setmetatable({}, { __mode = "k" })
local function GetTooltipState(tt)
	local st = tooltipState[tt]
	if not st then
		st = {}
		tooltipState[tt] = st
	end
	return st
end

local function IsSecretVal(v)
	if v == nil then return false end
	if _G.PluribusUtils and _G.PluribusUtils.IsSecret then
		return _G.PluribusUtils:IsSecret(v)
	end
	if issecretvalue and issecretvalue(v) then return true end
	if canaccessvalue and not canaccessvalue(v) then return true end
	return false
end

local function SafeTooltipShow(tooltip)
	if not tooltip or not tooltip.Show then return end
	if InCombatLockdown and InCombatLockdown() then return end
	pcall(tooltip.Show, tooltip)
end

local function L(key, ...)
	if _G.PluribusL and _G.PluribusL.Get then
		return _G.PluribusL:Get(key, ...)
	end
	return key
end

local function FormatAge(ts)
	if not ts or ts <= 0 then return "" end
	local diff = math.max(0, time() - ts)
	if diff < 60 then return "now"
	elseif diff < 3600 then return math.floor(diff / 60) .. "m ago"
	elseif diff < 86400 then return math.floor(diff / 3600) .. "h ago"
	else return math.floor(diff / 86400) .. "d ago" end
end

local function HasAnyScannedAHPrices()
	if not _G.PluribusHive then return false end
	local db = _G.PluribusHive:GetDB()
	return db and db.prices and next(db.prices) ~= nil or false
end

local function TooltipAlreadyHasPluribus(tooltip)
	if not tooltip or not tooltip.GetName or not tooltip.NumLines then return false end
	local name = tooltip:GetName()
	if not name then return false end
	local num = tooltip:NumLines() or 0
	for i = math.max(1, num - 12), num do
		local leftFS = _G[name .. "TextLeft" .. i]
		local txt = leftFS and leftFS.GetText and leftFS:GetText()
		if type(txt) == "string" and (txt:find("AH Price:", 1, true) or txt:find("Hive Bags:", 1, true) or txt:find("GearAdvisor:", 1, true) or txt:find("AtlasLoot:", 1, true)) then
			return true
		end
	end
	return false
end

local function TooltipAlreadyHasUnitQuests(tooltip)
	if not tooltip or not tooltip.GetName or not tooltip.NumLines then return false end
	local name = tooltip:GetName()
	if not name then return false end
	local num = tooltip:NumLines() or 0
	for i = math.max(1, num - 12), num do
		local leftFS = _G[name .. "TextLeft" .. i]
		local txt = leftFS and leftFS.GetText and leftFS:GetText()
		if type(txt) == "string" and (
			txt:find("Questgeber:", 1, true)
			or txt:find("Quest Giver:", 1, true)
			or txt:find("Quest-Abgabe:", 1, true)
			or txt:find("Quest Turn-In:", 1, true)
			or txt:find("Quest-Ziel:", 1, true)
			or txt:find("Quest Target:", 1, true)
		) then
			return true
		end
	end
	return false
end

local function IsAllowedPlayerTooltip(tooltip)
	if not tooltip then return false end
	if tooltip._plbIsScanner then return false end
	if tooltip == _G.GameTooltip or tooltip == _G.ItemRefTooltip
		or tooltip == _G.ShoppingTooltip1 or tooltip == _G.ShoppingTooltip2 then
		return true
	end
	return false
end

-- ============================================================================
-- PASSIVE QUEST-NPC KNOWLEDGE INDEX (Local + Guild P2P + Optional QuestieDB)
-- ============================================================================
local QUEST_NPC_MAX_AGE_SEC = 30 * 86400
local QUEST_NPC_MAX_BUCKETS = 1500
local QUEST_NPC_PRUNE_INTERVAL = 3600

function PluribusHiveTooltips:PruneQuestNpcIndex(maxAgeSec, maxBuckets)
	local idx
	if _G.PluribusHive and _G.PluribusHive.GetDB then
		local db = _G.PluribusHive:GetDB()
		idx = db and db.questNpcIndex
	else
		idx = self._fallbackIndex
	end
	if type(idx) ~= "table" then return 0 end
	idx.npcs = idx.npcs or {}
	idx.quests = idx.quests or {}

	local now = time and time() or 0
	local cutoff = now - (tonumber(maxAgeSec) or QUEST_NPC_MAX_AGE_SEC)
	local cap = tonumber(maxBuckets) or QUEST_NPC_MAX_BUCKETS
	local removed = 0
	local referencedQuests = {}
	local npcList = {}

	for npcKey, rec in pairs(idx.npcs) do
		if type(rec) ~= "table" then
			idx.npcs[npcKey] = nil
			removed = removed + 1
		else
			local latestSeen = 0
			local hasAny = false
			for _, field in ipairs({ "starts", "ends", "objectives" }) do
				local tbl = rec[field]
				if type(tbl) == "table" then
					for qKey, qEntry in pairs(tbl) do
						local seenAt = (type(qEntry) == "table" and tonumber(qEntry.seenAt)) or 0
						if seenAt > 0 and seenAt < cutoff then
							tbl[qKey] = nil
							removed = removed + 1
						else
							hasAny = true
							referencedQuests[qKey] = true
							if seenAt > latestSeen then latestSeen = seenAt end
						end
					end
				end
			end
			if not hasAny then
				idx.npcs[npcKey] = nil
				removed = removed + 1
			else
				npcList[#npcList + 1] = { key = npcKey, seenAt = latestSeen }
			end
		end
	end

	-- Cap total NPC buckets by evicting the oldest entries first
	if #npcList > cap then
		table.sort(npcList, function(a, b) return a.seenAt < b.seenAt end)
		local excess = #npcList - cap
		for i = 1, excess do
			idx.npcs[npcList[i].key] = nil
			removed = removed + 1
		end
	end

	-- Remove orphaned quest entries no longer referenced by any NPC bucket
	for qKey in pairs(idx.quests) do
		if not referencedQuests[qKey] then
			idx.quests[qKey] = nil
			removed = removed + 1
		end
	end

	self._lastQuestNpcPruneAt = now
	return removed
end

local function EnsureQuestNpcIndex()
	local idx
	if _G.PluribusHive and _G.PluribusHive.GetDB then
		local db = _G.PluribusHive:GetDB()
		db.questNpcIndex = db.questNpcIndex or { npcs = {}, quests = {} }
		db.questNpcIndex.npcs = db.questNpcIndex.npcs or {}
		db.questNpcIndex.quests = db.questNpcIndex.quests or {}
		idx = db.questNpcIndex
	else
		PluribusHiveTooltips._fallbackIndex = PluribusHiveTooltips._fallbackIndex or { npcs = {}, quests = {} }
		idx = PluribusHiveTooltips._fallbackIndex
	end
	local now = time and time() or 0
	if (now - (PluribusHiveTooltips._lastQuestNpcPruneAt or 0)) >= QUEST_NPC_PRUNE_INTERVAL then
		PluribusHiveTooltips:PruneQuestNpcIndex()
	end
	return idx
end

local function ExtractNpcIdFromGUID(guid)
	if type(guid) ~= "string" then return nil end
	if _G.PluribusUtils and _G.PluribusUtils.IsSecret and _G.PluribusUtils:IsSecret(guid) then return nil end
	local unitType, _, _, _, _, npcId = guid:match("^(%a+)%-(%d+)%-(%d+)%-(%d+)%-(%d+)%-(%d+)")
	if (unitType == "Creature" or unitType == "Vehicle") and npcId then
		return tonumber(npcId)
	end
	return nil
end

local function GetCurrentZoneCoords()
	local z = (GetRealZoneText and GetRealZoneText()) or "Azeroth"
	local x, y = 50, 50
	if _G.PluribusUtils and _G.PluribusUtils.GetUnitMapPosition then
		local ux, uy = _G.PluribusUtils:GetUnitMapPosition("player")
		if ux and uy and (ux > 0 or uy > 0) then
			x = math.floor(ux * 1000 + 0.5) / 10
			y = math.floor(uy * 1000 + 0.5) / 10
		end
	end
	return z, x, y
end

local function IsQuestCompletedByPlayer(questID)
	questID = tonumber(questID)
	if not questID or questID <= 0 then return false end
	if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then
		local ok, done = pcall(C_QuestLog.IsQuestFlaggedCompleted, questID)
		if ok and done == true then return true end
	elseif IsQuestFlaggedCompleted then
		local ok, done = pcall(IsQuestFlaggedCompleted, questID)
		if ok and done == true then return true end
	end
	return false
end

local OBJ_CACHE_MAX = 500
local NORMALIZE_OBJ_CACHE = {}
local NORMALIZE_OBJ_ORDER = {}
local NORMALIZE_OBJ_HEAD = 1
local NORMALIZE_OBJ_TAIL = 0
local NORMALIZE_OBJ_CACHE_COUNT = 0

local function NormalizeObjectiveName(txt)
	if type(txt) ~= "string" then return "" end
	local cached = NORMALIZE_OBJ_CACHE[txt]
	if cached ~= nil then return cached end
	local s = txt:lower()
	-- Strip trailing progress counts like ": 3/10" or "(3/10)" or "3/10"
	s = s:gsub("%s*:%s*%d+%s*/%s*%d+.*$", "")
	s = s:gsub("%s*%(%s*%d+%s*/%s*%d+%s*%)", "")
	s = s:gsub("%s+%d+%s*/%s*%d+.*$", "")
	-- Strip common EN & DE action verbs/suffixes
	s = s:gsub("%s+slain$", ""):gsub("%s+killed$", ""):gsub("%s+defeated$", ""):gsub("%s+collected$", ""):gsub("%s+found$", "")
	s = s:gsub("%s+getötet$", ""):gsub("%s+getoetet$", ""):gsub("%s+besiegt$", ""):gsub("%s+gesammelt$", ""):gsub("%s+erledigt$", ""):gsub("%s+gefunden$", "")
	s = s:gsub("^%s+", ""):gsub("%s+$", "")
	NORMALIZE_OBJ_TAIL = NORMALIZE_OBJ_TAIL + 1
	NORMALIZE_OBJ_ORDER[NORMALIZE_OBJ_TAIL] = txt
	NORMALIZE_OBJ_CACHE[txt] = s
	NORMALIZE_OBJ_CACHE_COUNT = NORMALIZE_OBJ_CACHE_COUNT + 1
	while NORMALIZE_OBJ_CACHE_COUNT > OBJ_CACHE_MAX and NORMALIZE_OBJ_HEAD <= NORMALIZE_OBJ_TAIL do
		local oldK = NORMALIZE_OBJ_ORDER[NORMALIZE_OBJ_HEAD]
		NORMALIZE_OBJ_ORDER[NORMALIZE_OBJ_HEAD] = nil
		NORMALIZE_OBJ_HEAD = NORMALIZE_OBJ_HEAD + 1
		if oldK ~= nil and NORMALIZE_OBJ_CACHE[oldK] ~= nil then
			NORMALIZE_OBJ_CACHE[oldK] = nil
			NORMALIZE_OBJ_CACHE_COUNT = NORMALIZE_OBJ_CACHE_COUNT - 1
		end
	end
	return s
end

local STEM_OBJ_CACHE = {}
local STEM_OBJ_ORDER = {}
local STEM_OBJ_HEAD = 1
local STEM_OBJ_TAIL = 0
local STEM_OBJ_CACHE_COUNT = 0

local function StemObjectiveText(str)
	local cached = STEM_OBJ_CACHE[str]
	if cached ~= nil then return cached end
	local stemmed = str:gsub("ies$", "y"):gsub("ves$", "f"):gsub("es$", ""):gsub("s$", ""):gsub("en$", ""):gsub("er$", "")
	STEM_OBJ_TAIL = STEM_OBJ_TAIL + 1
	STEM_OBJ_ORDER[STEM_OBJ_TAIL] = str
	STEM_OBJ_CACHE[str] = stemmed
	STEM_OBJ_CACHE_COUNT = STEM_OBJ_CACHE_COUNT + 1
	while STEM_OBJ_CACHE_COUNT > OBJ_CACHE_MAX and STEM_OBJ_HEAD <= STEM_OBJ_TAIL do
		local oldK = STEM_OBJ_ORDER[STEM_OBJ_HEAD]
		STEM_OBJ_ORDER[STEM_OBJ_HEAD] = nil
		STEM_OBJ_HEAD = STEM_OBJ_HEAD + 1
		if oldK ~= nil and STEM_OBJ_CACHE[oldK] ~= nil then
			STEM_OBJ_CACHE[oldK] = nil
			STEM_OBJ_CACHE_COUNT = STEM_OBJ_CACHE_COUNT - 1
		end
	end
	return stemmed
end

local function UnitMatchesObjectiveText(unitName, objText)
	if type(unitName) ~= "string" or unitName == "" or type(objText) ~= "string" or objText == "" then
		return false
	end
	local uLow = unitName:lower():gsub("^%s+", ""):gsub("%s+$", "")
	if #uLow < 3 then return false end
	local oClean = NormalizeObjectiveName(objText)
	if #oClean < 3 then return false end

	if oClean == uLow or oClean:find(uLow, 1, true) or uLow:find(oClean, 1, true) then
		return true
	end
	-- Handle English/German plural forms (cached per normalized token to avoid per-hover gsub churn)
	local uStem = StemObjectiveText(uLow)
	local oStem = StemObjectiveText(oClean)
	if #uStem >= 4 and (oClean:find(uStem, 1, true) or oStem:find(uStem, 1, true)) then
		return true
	end
	if #oStem >= 4 and uLow:find(oStem, 1, true) then
		return true
	end
	-- Multi-word overlap (at least 2 meaningful tokens >= 4 chars match, e.g. "Defias" + "Bandit")
	local uWords, matchCount = {}, 0
	for w in uLow:gmatch("[%a\195\164\195\182\195\188\195\159%-]+") do
		if #w >= 4 then uWords[w] = true end
	end
	for w in oClean:gmatch("[%a\195\164\195\182\195\188\195\159%-]+") do
		if #w >= 4 then
			if uWords[w] then
				matchCount = matchCount + 1
			else
				local ws = w:gsub("s$", ""):gsub("en$", "")
				if #ws >= 4 and uWords[ws] then matchCount = matchCount + 1 end
			end
		end
	end
	return matchCount >= 2
end

function PluribusHiveTooltips:RecordNpcQuestRelation(npcID, npcName, kind, questID, questTitle, questLevel, zone, x, y, broadcast)
	if (not npcID or npcID <= 0) and (not npcName or npcName == "") then return end
	if not questTitle or questTitle == "" then return end
	local idx = EnsureQuestNpcIndex()
	local qid = tonumber(questID) or 0
	local qKey = (qid > 0) and tostring(qid) or ("t:" .. tostring(questTitle):lower())
	local z, cx, cy = zone, tonumber(x), tonumber(y)
	if not z or not cx or not cy then
		z, cx, cy = GetCurrentZoneCoords()
	end

	local function UpsertNpcBucket(key)
		if not key or key == "" then return end
		local rec = idx.npcs[key]
		if not rec then
			rec = { id = tonumber(npcID) or 0, name = npcName or "", zone = z, x = cx, y = cy, starts = {}, ends = {}, objectives = {} }
			idx.npcs[key] = rec
		end
		if npcID and npcID > 0 then rec.id = tonumber(npcID) end
		if npcName and npcName ~= "" then rec.name = npcName end
		if z and z ~= "" then rec.zone = z; rec.x = cx; rec.y = cy end
		rec.starts = rec.starts or {}
		rec.ends = rec.ends or {}
		rec.objectives = rec.objectives or {}
		local targetTbl = (kind == "start" and rec.starts) or (kind == "end" and rec.ends) or rec.objectives
		targetTbl[qKey] = {
			id = qid,
			title = tostring(questTitle),
			level = tonumber(questLevel) or 0,
			seenAt = time(),
		}
	end

	if npcID and tonumber(npcID) and tonumber(npcID) > 0 then
		UpsertNpcBucket("id:" .. tostring(tonumber(npcID)))
	end
	if npcName and npcName ~= "" then
		UpsertNpcBucket("name:" .. tostring(npcName):lower())
	end

	-- Also store quest coordinates for HiveDynamicRoute!
	local qRec = idx.quests[qKey]
	if not qRec then
		qRec = { id = qid, title = tostring(questTitle), level = tonumber(questLevel) or 0 }
		idx.quests[qKey] = qRec
	end
	qRec.title = tostring(questTitle)
	if kind == "start" then
		qRec.startNpc = npcName
		qRec.startZone, qRec.startX, qRec.startY = z, cx, cy
	elseif kind == "end" then
		qRec.endNpc = npcName
		qRec.endZone, qRec.endX, qRec.endY = z, cx, cy
	else
		qRec.objZone, qRec.objX, qRec.objY = z, cx, cy
	end

	-- Share compactly over guild background channel so guildmates passively learn Quest NPCs too
	if broadcast ~= false and _G.PluribusHive and _G.PluribusHive.SendBackground then
		local cleanName = tostring(npcName or ""):gsub("|", "")
		local cleanTitle = tostring(questTitle or ""):gsub("|", "")
		local cleanZone = tostring(z or ""):gsub("|", "")
		local payload = string.format("%s|%d|%s|%d|%s|%d|%s|%.1f|%.1f",
			tostring(kind or "obj"), tonumber(npcID) or 0, cleanName, qid, cleanTitle, tonumber(questLevel) or 0, cleanZone, cx or 50, cy or 50)
		local dedupKey = "QNPC_" .. tostring(kind) .. "_" .. tostring(npcID or cleanName) .. "_" .. qKey
		_G.PluribusHive:SendBackground("QNPC", payload, dedupKey, "GUILD")
	end
end

-- Used by HiveDynamicRoute to get learned Turn-In or Objective coordinates for active quests
function PluribusHiveTooltips:GetLearnedQuestCoords(questID, questTitle, isComplete)
	local idx = EnsureQuestNpcIndex()
	local qid = tonumber(questID) or 0
	local rec = (qid > 0 and idx.quests[tostring(qid)]) or (questTitle and idx.quests["t:" .. tostring(questTitle):lower()]) or nil
	if not rec then return nil, nil, nil end
	if isComplete and rec.endZone and rec.endX and rec.endY then
		return rec.endZone, rec.endX, rec.endY
	end
	if rec.objZone and rec.objX and rec.objY then
		return rec.objZone, rec.objX, rec.objY
	end
	if rec.endZone and rec.endX and rec.endY then
		return rec.endZone, rec.endX, rec.endY
	end
	if rec.startZone and rec.startX and rec.startY then
		return rec.startZone, rec.startX, rec.startY
	end
	return nil, nil, nil
end

function PluribusHiveTooltips:InvalidateQuestLogCache()
	self._questLogCache = nil
	self._questLogCacheTime = 0
end

function PluribusHiveTooltips:CollectActiveQuestLog(forceRefresh)
	local now = (GetTime and GetTime()) or 0
	if not forceRefresh and self._questLogCache and self._questLogCacheTime
		and now >= self._questLogCacheTime and (now - self._questLogCacheTime) < 0.5 then
		local c = self._questLogCache
		return c.list, c.byId, c.byTitle
	end

	local activeById = {}
	local activeByTitle = {}
	local activeList = {}
	if not _G.PluribusUtils or not _G.PluribusUtils.GetQuestLogCount then
		return activeList, activeById, activeByTitle
	end
	local count = _G.PluribusUtils:GetQuestLogCount() or 0
	for i = 1, count do
		local title, level, isHeader, questID, isComplete = _G.PluribusUtils:GetQuestLogEntry(i)
		if title and not isHeader then
			local objs = (_G.PluribusUtils.GetQuestLogObjectives and _G.PluribusUtils:GetQuestLogObjectives(i)) or {}
			local allDone = (isComplete == 1 or isComplete == true)
			if not allDone and #objs > 0 then
				allDone = true
				for _, o in ipairs(objs) do
					if not o.finished then allDone = false; break end
				end
			end
			local qEntry = {
				index = i,
				id = tonumber(questID) or 0,
				title = tostring(title),
				level = tonumber(level) or 0,
				isComplete = allDone,
				objectives = objs,
			}
			table.insert(activeList, qEntry)
			if qEntry.id > 0 then activeById[qEntry.id] = qEntry end
			activeByTitle[qEntry.title:lower()] = qEntry
		end
	end
	self._questLogCache = { list = activeList, byId = activeById, byTitle = activeByTitle }
	self._questLogCacheTime = now
	return activeList, activeById, activeByTitle
end

-- Query ALL 4 sources for a hovered Mob/NPC: Live Quest Log, Learned Local+Guild Index, Optional QuestieDB, PluribusQuestDB
function PluribusHiveTooltips:GetUnitQuestInfo(unitName, npcID)
	local starts, ends, objectives = {}, {}, {}
	local seenStart, seenEnd, seenObj = {}, {}, {}

	local activeList, activeById, activeByTitle = self:CollectActiveQuestLog()

	local function IsActiveQuest(qid, title)
		if qid and qid > 0 and activeById[qid] then return activeById[qid] end
		if title and activeByTitle[tostring(title):lower()] then return activeByTitle[tostring(title):lower()] end
		return nil
	end

	local function AddStart(qid, title, level)
		if not title or title == "" then return end
		if IsActiveQuest(qid, title) or IsQuestCompletedByPlayer(qid) then return end
		local k = (qid and qid > 0) and tostring(qid) or title:lower()
		if seenStart[k] then return end
		seenStart[k] = true
		table.insert(starts, { id = tonumber(qid) or 0, title = tostring(title), level = tonumber(level) or 0 })
	end

	local function AddEnd(qid, title, level, ready)
		if not title or title == "" then return end
		local k = (qid and qid > 0) and tostring(qid) or title:lower()
		if seenEnd[k] then return end
		seenEnd[k] = true
		table.insert(ends, { id = tonumber(qid) or 0, title = tostring(title), level = tonumber(level) or 0, ready = ready == true })
	end

	local function AddObj(qid, title, progress, finished)
		if not title or title == "" then return end
		local k = ((qid and qid > 0) and tostring(qid) or title:lower()) .. "|" .. tostring(progress or "")
		if seenObj[k] then return end
		seenObj[k] = true
		table.insert(objectives, { id = tonumber(qid) or 0, title = tostring(title), progress = progress or "", finished = finished == true })
	end

	-- 1. Live WoW Quest Log objective matching (works immediately for every active kill/collect quest!)
	if unitName and unitName ~= "" then
		for _, q in ipairs(activeList) do
			for _, obj in ipairs(q.objectives or {}) do
				if obj.text and UnitMatchesObjectiveText(unitName, obj.text) then
					local prog = obj.text:match("(%d+%s*/%s*%d+)") or (obj.finished and "Fertig" or "")
					AddObj(q.id, q.title, prog, obj.finished)
				end
			end
		end
	end

	-- 2. Learned Local + Guild P2P Quest-NPC Knowledge Index
	local idx = EnsureQuestNpcIndex()
	local buckets = {}
	if npcID and tonumber(npcID) and tonumber(npcID) > 0 and idx.npcs["id:" .. tostring(tonumber(npcID))] then
		table.insert(buckets, idx.npcs["id:" .. tostring(tonumber(npcID))])
	end
	if unitName and unitName ~= "" and idx.npcs["name:" .. tostring(unitName):lower()] then
		table.insert(buckets, idx.npcs["name:" .. tostring(unitName):lower()])
	end
	for _, b in ipairs(buckets) do
		for _, q in pairs(b.starts or {}) do
			AddStart(q.id, q.title, q.level)
		end
		for _, q in pairs(b.ends or {}) do
			local act = IsActiveQuest(q.id, q.title)
			if act then
				AddEnd(act.id, act.title, act.level, act.isComplete)
			end
		end
		for _, q in pairs(b.objectives or {}) do
			local act = IsActiveQuest(q.id, q.title)
			if act then
				local prog = ""
				if act.objectives and act.objectives[1] and act.objectives[1].text then
					prog = act.objectives[1].text:match("(%d+%s*/%s*%d+)") or ""
				end
				AddObj(act.id, act.title, prog, act.isComplete)
			end
		end
	end

	-- 3. Optional QuestieDB enrichment (if user has Questie installed alongside Pluribus!)
	if npcID and tonumber(npcID) and tonumber(npcID) > 0 and _G.QuestieDB then
		pcall(function()
			local qdb = _G.QuestieDB
			local npc = (qdb.GetNPC and qdb:GetNPC(npcID)) or (qdb.npcData and qdb.npcData[npcID]) or nil
			if type(npc) == "table" then
				local qStarts = npc.questStarts or npc[11]
				if type(qStarts) == "table" then
					for _, qid in ipairs(qStarts) do
						local qObj = qdb.GetQuest and qdb:GetQuest(qid)
						local qName = (qObj and qObj.name) or (qdb.QueryQuestSingle and qdb.QueryQuestSingle(qid, "name"))
						local qLvl = (qObj and qObj.level) or (qdb.QueryQuestSingle and qdb.QueryQuestSingle(qid, "questLevel")) or 0
						if qName then AddStart(qid, qName, qLvl) end
					end
				end
				local qEnds = npc.questEnds or npc[12]
				if type(qEnds) == "table" then
					for _, qid in ipairs(qEnds) do
						local act = activeById[qid]
						if act then
							AddEnd(act.id, act.title, act.level, act.isComplete)
						end
					end
				end
			end
			-- Check if any active quest's QuestieDB objectives explicitly list this npcID
			if qdb.GetQuest then
				for _, act in ipairs(activeList) do
					if act.id > 0 then
						local qObj = qdb:GetQuest(act.id)
						if qObj and type(qObj.Objectives) == "table" then
							for _, o in ipairs(qObj.Objectives) do
								if o.Id == npcID or (type(o.spawnList) == "table" and o.spawnList[npcID]) then
									local prog = (o.Collected and o.Needed) and (tostring(o.Collected) .. "/" .. tostring(o.Needed)) or ""
									AddObj(act.id, act.title, prog, o.Completed == true)
								end
							end
						end
					end
				end
			end
		end)
	end

	-- 4. PluribusQuestDB fallback (check known quests referencing this NPC/mob name)
	if unitName and unitName ~= "" and _G.PluribusQuestDB and type(_G.PluribusQuestDB.quests) == "table" then
		local uLow = unitName:lower()
		for qid, q in pairs(_G.PluribusQuestDB.quests) do
			if type(q) == "table" and q.name then
				if q.giver and tostring(q.giver):lower() == uLow then
					AddStart(qid, q.name, q.level)
				end
				if q.turnin and tostring(q.turnin):lower() == uLow then
					local act = IsActiveQuest(qid, q.name)
					if act then AddEnd(act.id, act.title, act.level, act.isComplete) end
				end
			end
		end
	end

	return starts, ends, objectives
end

function PluribusHiveTooltips:EnrichUnitTooltip(tooltip, unitToken, explicitGUID)
	if not IsAllowedPlayerTooltip(tooltip) then return end
	local ttState = GetTooltipState(tooltip)
	if ttState.enrichingUnit then return end
	if _G.PluribusGearAdvisor and _G.PluribusGearAdvisor._scanningTooltip then return end
	local cfg = PluribusHive and PluribusHive.GetConfig and PluribusHive:GetConfig() or {}
	if cfg.showTooltips == false then return end

	local unit = unitToken
	if not unit and tooltip.GetUnit then
		local ok, _, ttUnit = pcall(tooltip.GetUnit, tooltip)
		if ok and ttUnit then unit = ttUnit end
	end

	-- For player characters: enrich with Guild Roster Manager (GRM) Main/Alt, Join Date, Note & Ban-List info (never mob quests!)
	if unit and UnitIsPlayer then
		local okP, isPlayer = pcall(UnitIsPlayer, unit)
		if okP and isPlayer then
			if _G.PluribusHiveGRM and _G.PluribusHiveGRM.GetPlayerTooltipLines and UnitName then
				local okN, pName = pcall(UnitName, unit)
				if okN and type(pName) == "string" and pName ~= "" then
					local playerKey = "player:" .. pName
					if ttState.injectedUnit == playerKey then return end
					ttState.injectedUnit = playerKey
					ttState.enrichingUnit = true
					pcall(function()
						local gLines = _G.PluribusHiveGRM:GetPlayerTooltipLines(pName)
						if gLines and #gLines > 0 then
							tooltip:AddLine(" ")
							for _, ln in ipairs(gLines) do
								tooltip:AddDoubleLine(ln.left, ln.right, 1, 1, 1, 1, 1, 1)
							end
							SafeTooltipShow(tooltip)
						end
					end)
					ttState.enrichingUnit = false
				end
			end
			return
		end
	end

	local unitName = nil
	if unit and UnitName then
		local okN, n = pcall(UnitName, unit)
		if okN and type(n) == "string" and n ~= "" then
			if not (_G.PluribusUtils and _G.PluribusUtils.IsSecret and _G.PluribusUtils:IsSecret(n)) then
				unitName = n
			end
		end
	end
	if not unitName and not explicitGUID and not unit then return end
	if not unitName and tooltip.GetName then
		local l1 = _G[tooltip:GetName() .. "TextLeft1"]
		local txt = l1 and l1.GetText and l1:GetText()
		if type(txt) == "string" and txt ~= "" then unitName = txt end
	end

	local guid = explicitGUID
	if not guid and unit and UnitGUID then
		local okG, g = pcall(UnitGUID, unit)
		if okG and type(g) == "string" then guid = g end
	end
	local npcID = ExtractNpcIdFromGUID(guid)
	if not unitName and not npcID then return end

	local unitKey = tostring(npcID or "") .. ":" .. tostring(unitName or "")
	if ttState.injectedUnit == unitKey then return end
	if TooltipAlreadyHasUnitQuests(tooltip) then
		ttState.injectedUnit = unitKey
		return
	end
	ttState.injectedUnit = unitKey

	ttState.enrichingUnit = true
	local okErr = pcall(function()
		local starts, ends, objectives = PluribusHiveTooltips:GetUnitQuestInfo(unitName, npcID)
		local showNpcId = (cfg.showIdTip ~= false and cfg.showIdTipNpc ~= false and npcID and npcID > 0)
		if #starts == 0 and #ends == 0 and #objectives == 0 and not showNpcId then return end

		tooltip:AddLine(" ")
		if showNpcId then
			tooltip:AddDoubleLine("|cff64748bNPC ID:|r", "|cffcbd5e1" .. tostring(npcID) .. "|r", 1, 1, 1, 1, 1, 1)
		end
		local maxPerSection = 4
		for i, q in ipairs(ends) do
			if i > maxPerSection then break end
			local lvlPart = (q.level and q.level > 0) and string.format("[%d] ", q.level) or ""
			local st = q.ready and " |cff4ade80(Fertig)|r" or " |cff94a3b8(Aktiv)|r"
			tooltip:AddDoubleLine("|cff4ade80? " .. L("TT_QUEST_TURNIN") .. "|r", "|cffffffff" .. lvlPart .. q.title .. "|r" .. st, 1, 1, 1, 1, 1, 1)
		end
		for i, q in ipairs(starts) do
			if i > maxPerSection then break end
			local lvlPart = (q.level and q.level > 0) and string.format("[%d] ", q.level) or ""
			tooltip:AddDoubleLine("|cfffbbf24! " .. L("TT_QUEST_GIVER") .. "|r", "|cfffef08a" .. lvlPart .. q.title .. "|r", 1, 1, 1, 1, 1, 1)
		end
		for i, o in ipairs(objectives) do
			if i > maxPerSection then break end
			local progStr = (o.progress and o.progress ~= "")
				and (o.finished and (" |cff4ade80(" .. o.progress .. ")|r") or (" |cfffbbf24(" .. o.progress .. ")|r"))
				or (o.finished and " |cff4ade80(Fertig)|r" or "")
			tooltip:AddDoubleLine("|cff38bdf8• " .. L("TT_QUEST_OBJECTIVE") .. "|r", "|cffe2e8f0" .. o.title .. "|r" .. progStr, 1, 1, 1, 1, 1, 1)
		end
		ttState.injectedUnit = tostring(npcID or unitName)
		SafeTooltipShow(tooltip)
	end)
	ttState.enrichingUnit = false
	if not okErr and PluribusUtils and PluribusUtils.Debug then
		PluribusUtils:Debug("Unit tooltip enrich skipped", "Tooltips")
	end
end

function PluribusHiveTooltips:InitializeQuestNpcLearner()
	if self._learnerInit then return end
	self._learnerInit = true

	-- Receive guildmates' discovered Quest NPCs via Hive P2P!
	if _G.PluribusHive and _G.PluribusHive.RegisterHandler then
		_G.PluribusHive:RegisterHandler("QNPC", function(_, body)
			local kind, npcIdStr, npcName, qidStr, qTitle, qLvlStr, z, xStr, yStr =
				tostring(body or ""):match("^([^|]+)|(%d+)|([^|]*)|(%d+)|([^|]+)|(%d+)|([^|]*)|([^|]*)|?(.*)$")
			if kind and qTitle and qTitle ~= "" then
				PluribusHiveTooltips:RecordNpcQuestRelation(
					tonumber(npcIdStr), npcName, kind, tonumber(qidStr), qTitle, tonumber(qLvlStr),
					z, tonumber(xStr), tonumber(yStr), false
				)
			end
		end)
	end

	local function GetCurrentNpcIdentity()
		local unit = (UnitExists and UnitExists("npc")) and "npc" or ((UnitExists and UnitExists("target")) and "target" or nil)
		if not unit then return nil, nil end
		if UnitIsPlayer and UnitIsPlayer(unit) then return nil, nil end
		local name = UnitName and UnitName(unit)
		local guid = UnitGUID and UnitGUID(unit)
		return ExtractNpcIdFromGUID(guid), name
	end

	local function SnapshotObjectives()
		local snap = {}
		local activeList = PluribusHiveTooltips:CollectActiveQuestLog()
		for _, q in ipairs(activeList) do
			for idx, o in ipairs(q.objectives or {}) do
				local cur = tonumber((o.text or ""):match("(%d+)%s*/%s*%d+")) or (o.finished and 1 or 0)
				snap[tostring(q.id) .. ":" .. tostring(q.title) .. ":" .. tostring(idx)] = {
					cur = cur, id = q.id, title = q.title, level = q.level,
				}
			end
		end
		return snap
	end

	self._lastObjSnapshot = SnapshotObjectives()

	local f = CreateFrame("Frame")
	for _, ev in ipairs({
		"QUEST_DETAIL",
		"QUEST_GREETING",
		"GOSSIP_SHOW",
		"QUEST_PROGRESS",
		"QUEST_COMPLETE",
		"QUEST_LOG_UPDATE",
		"PLAYER_TARGET_CHANGED",
		"UNIT_DIED",
	}) do
		pcall(f.RegisterEvent, f, ev)
	end
	f:SetScript("OnEvent", function(_, ev)
		if ev == "PLAYER_TARGET_CHANGED" then
			if UnitExists and UnitExists("target") and not (UnitIsPlayer and UnitIsPlayer("target")) then
				local n = UnitName and UnitName("target")
				local nid = ExtractNpcIdFromGUID(UnitGUID and UnitGUID("target"))
				if n and n ~= "" then
					PluribusHiveTooltips._lastTargetMob = { id = nid, name = n, at = (GetTime and GetTime()) or 0 }
				end
			end
		elseif ev == "QUEST_DETAIL" then
			local nid, nName = GetCurrentNpcIdentity()
			local qTitle = GetTitleText and GetTitleText()
			local qid = (GetQuestID and GetQuestID()) or 0
			if nName and qTitle and qTitle ~= "" then
				PluribusHiveTooltips:RecordNpcQuestRelation(nid, nName, "start", qid, qTitle, 0)
			end
		elseif ev == "QUEST_GREETING" then
			local nid, nName = GetCurrentNpcIdentity()
			if nName then
				local numAvail = (GetNumAvailableQuests and GetNumAvailableQuests()) or 0
				for i = 1, numAvail do
					local qTitle = GetAvailableTitle and GetAvailableTitle(i)
					if qTitle and qTitle ~= "" then
						PluribusHiveTooltips:RecordNpcQuestRelation(nid, nName, "start", 0, qTitle, 0)
					end
				end
				local numActive = (GetNumActiveQuests and GetNumActiveQuests()) or 0
				for i = 1, numActive do
					local qTitle = GetActiveTitle and GetActiveTitle(i)
					if qTitle and qTitle ~= "" then
						PluribusHiveTooltips:RecordNpcQuestRelation(nid, nName, "end", 0, qTitle, 0)
					end
				end
			end
		elseif ev == "GOSSIP_SHOW" then
			local nid, nName = GetCurrentNpcIdentity()
			if nName then
				if C_GossipInfo and C_GossipInfo.GetAvailableQuests then
					local ok, avail = pcall(C_GossipInfo.GetAvailableQuests)
					if ok and type(avail) == "table" then
						for _, q in ipairs(avail) do
							if q.title then
								PluribusHiveTooltips:RecordNpcQuestRelation(nid, nName, "start", q.questID or 0, q.title, q.questLevel or 0)
							end
						end
					end
				end
				if C_GossipInfo and C_GossipInfo.GetActiveQuests then
					local ok, act = pcall(C_GossipInfo.GetActiveQuests)
					if ok and type(act) == "table" then
						for _, q in ipairs(act) do
							if q.title then
								PluribusHiveTooltips:RecordNpcQuestRelation(nid, nName, "end", q.questID or 0, q.title, q.questLevel or 0)
							end
						end
					end
				end
			end
		elseif ev == "QUEST_PROGRESS" or ev == "QUEST_COMPLETE" then
			local nid, nName = GetCurrentNpcIdentity()
			local qTitle = GetTitleText and GetTitleText()
			local qid = (GetQuestID and GetQuestID()) or 0
			if nName and qTitle and qTitle ~= "" then
				PluribusHiveTooltips:RecordNpcQuestRelation(nid, nName, "end", qid, qTitle, 0)
			end
		elseif ev == "QUEST_LOG_UPDATE" then
			PluribusHiveTooltips:InvalidateQuestLogCache()
			-- Debounce burst QUEST_LOG_UPDATE events when opening the Quest Log (Issue #16)
			local function RunSnapshot()
				PluribusHiveTooltips._questSnapPending = false
				PluribusHiveTooltips:InvalidateQuestLogCache()
				local nowSnap = SnapshotObjectives()
				local prev = PluribusHiveTooltips._lastObjSnapshot or {}
				local mob = PluribusHiveTooltips._lastTargetMob
				local now = (GetTime and GetTime()) or 0
				if mob and mob.name and (now - (mob.at or 0)) <= 6.5 then
					for k, curInfo in pairs(nowSnap) do
						local pInfo = prev[k]
						if pInfo and curInfo.cur > pInfo.cur then
							PluribusHiveTooltips:RecordNpcQuestRelation(mob.id, mob.name, "obj", curInfo.id, curInfo.title, curInfo.level)
						end
					end
				end
				PluribusHiveTooltips._lastObjSnapshot = nowSnap
			end
			if C_Timer and C_Timer.After then
				if not PluribusHiveTooltips._questSnapPending then
					PluribusHiveTooltips._questSnapPending = true
					C_Timer.After(0.25, RunSnapshot)
				end
			else
				RunSnapshot()
			end
		end
	end)
end

function PluribusHiveTooltips:EnrichItemTooltip(tooltip, itemID, stackCount, itemLink)
	if IsSecretVal(itemID) or IsSecretVal(itemLink) then return end
	itemID = tonumber(itemID)
	if not IsAllowedPlayerTooltip(tooltip) or not itemID or itemID <= 0 then return end
	local ttState = GetTooltipState(tooltip)
	if ttState.enriching then return end
	if _G.PluribusGearAdvisor and _G.PluribusGearAdvisor._scanningTooltip then return end
	local cfg = (PluribusHive and PluribusHive.GetConfig and PluribusHive:GetConfig()) or {}
	if cfg.showTooltips == false then return end

	-- Fast O(1) duplicate guard via tooltipState (reset on OnTooltipCleared/OnHide)
	if ttState.injectedItem == itemID then
		return
	end
	if TooltipAlreadyHasPluribus(tooltip) then
		ttState.injectedItem = itemID
		return
	end
	ttState.injectedItem = itemID
	ttState.enriching = true
	local okErr, errMsg = pcall(self._DoEnrichItemTooltip, self, tooltip, itemID, stackCount, itemLink, cfg)
	ttState.enriching = false
	if not okErr and PluribusUtils and PluribusUtils.Debug then
		PluribusUtils:Debug("Tooltip enrich skipped: " .. tostring(errMsg), "Tooltips")
	end
end

function PluribusHiveTooltips:_DoEnrichItemTooltip(tooltip, itemID, stackCount, itemLink, cfg)
	local lines = {}

	-- 1. You / Alts / Guild Bag + Bank Counts
	if cfg.showTooltipCounts and _G.PluribusHiveInventory then
		local c = _G.PluribusHiveInventory:GetItemCounts(itemID)
		if c then
			local selfBags = tonumber(c.selfBags) or 0
			local selfBank = tonumber(c.selfBank) or 0
			local myTotal = selfBags + selfBank
			local segs = {}
			if myTotal > 0 then
				if selfBank > 0 then
					table.insert(segs, string.format("You: %d (%d bag, %d bank)", myTotal, selfBags, selfBank))
				else
					table.insert(segs, string.format("You: %d", myTotal))
				end
			end
			local MAX_HOLDERS = 3
			local totalAlts = tonumber(c.totalAlts) or 0
			local altsList = type(c.alts) == "table" and c.alts or {}
			if totalAlts > 0 and #altsList > 0 then
				local altNames = {}
				for i, a in ipairs(altsList) do
					if i <= MAX_HOLDERS then
						table.insert(altNames, tostring(a.name or "?") .. "(" .. tostring(tonumber(a.total) or 0) .. ")")
					end
				end
				if #altsList > MAX_HOLDERS then table.insert(altNames, "+" .. (#altsList - MAX_HOLDERS) .. " more") end
				table.insert(segs, "Alts: " .. table.concat(altNames, ", "))
			elseif totalAlts > 0 then
				table.insert(segs, string.format("Alts: %d", totalAlts))
			end
			local totalGuild = tonumber(c.totalGuild) or 0
			local guildList = type(c.guild) == "table" and c.guild or {}
			if totalGuild > 0 and #guildList > 0 then
				local gNames = {}
				for i, g in ipairs(guildList) do
					if i <= MAX_HOLDERS then
						table.insert(gNames, tostring(g.name or "?") .. "(" .. tostring(tonumber(g.total) or 0) .. ")")
					end
				end
				if #guildList > MAX_HOLDERS then table.insert(gNames, "+" .. (#guildList - MAX_HOLDERS) .. " more") end
				local gHdr = (#guildList > MAX_HOLDERS) and ("Guild(" .. totalGuild .. "): ") or "Guild: "
				table.insert(segs, gHdr .. table.concat(gNames, ", "))
			elseif totalGuild > 0 then
				table.insert(segs, string.format("Guild: %d", totalGuild))
			end
			if #segs > 0 then
				table.insert(lines, {
					left = "|cff38bdf8Hive Bags:|r",
					right = "|cffe2e8f0" .. table.concat(segs, "  ·  ") .. "|r",
				})
			end
		end
	end

	-- 2. Guild Profession Needs (with emerald highlight when YOU don't need it!)
	if cfg.showTooltipProfNeeds and _G.PluribusHiveProfessions then
		local neededBy, isSurplus = _G.PluribusHiveProfessions:GetGuildNeedsForItem(itemID)
		if #neededBy > 0 then
			local who = {}
			local MAX_NEEDS = 3
			for i, n in ipairs(neededBy) do
				if i <= MAX_NEEDS then
					local lvlPart = (n.level and n.level > 0) and (" " .. n.level) or ""
					table.insert(who, string.format("%s (%s%s)", n.name, n.prof, lvlPart))
				end
			end
			if #neededBy > MAX_NEEDS then
				table.insert(who, "+" .. (#neededBy - MAX_NEEDS) .. " more")
			end
			if isSurplus then
				table.insert(lines, {
					left = "|cff4ade80Guild Needs (Surplus!):|r",
					right = "|cffbbf7d0" .. table.concat(who, ", ") .. "|r",
				})
			else
				table.insert(lines, {
					left = "|cff93c5fdGuild Also Needs:|r",
					right = "|cffcbd5e1" .. table.concat(who, ", ") .. "|r",
				})
			end
		end
	end

	-- 3. Guild-Synced AH Market Price, Price History, Vendor & Mean Disenchant Value (Pluribus Market)
	if cfg.showTooltipPrices ~= false and _G.PluribusHiveAuction then
		local price = _G.PluribusHiveAuction:GetPrice(itemID)
		local qty = tonumber(stackCount) or 1
		if price and price.copper and price.copper > 0 then
			local age = FormatAge(price.seenAt)
			local agePart = age ~= "" and (" |cff94a3b8(" .. age .. ")|r") or ""
			local stackPart = (qty > 1) and (" |cffcbd5e1(x" .. qty .. ": " .. PluribusUtils:FormatGold(price.copper * qty) .. ")|r") or ""
			table.insert(lines, {
				left = "|cfffbbf24AH Price:|r",
				right = "|cfffef08a" .. PluribusUtils:FormatGold(price.copper) .. "|r" .. stackPart .. agePart,
			})
		elseif HasAnyScannedAHPrices() then
			table.insert(lines, {
				left = "|cfffbbf24AH Price:|r",
				right = "|cff94a3b8No AH listings|r",
			})
		else
			table.insert(lines, {
				left = "|cfffbbf24AH Price:|r",
				right = "|cff94a3b8Open AH to auto-scan|r",
			})
		end
		-- Price History (multi-day average & trend %)
		if cfg.showTooltipPriceHistory ~= false and _G.PluribusMarket and _G.PluribusMarket.GetPriceHistoryStats then
			local hist = _G.PluribusMarket:GetPriceHistoryStats(itemID)
			if hist and hist.avgCopper and hist.avgCopper > 0 and hist.days >= 1 then
				local trendStr = ""
				if hist.trendPct ~= nil then
					local tCol = (hist.trendPct < 0) and "|cff4ade80" or (hist.trendPct > 0 and "|cfff87171" or "|cff94a3b8")
					local tSign = (hist.trendPct > 0) and "+" or ""
					trendStr = string.format(" %s(%s%d%%)|r", tCol, tSign, hist.trendPct)
				end
				table.insert(lines, {
					left = "|cff93c5fdAH Verlauf:|r",
					right = string.format("|cffcbd5e1Ø%dT %s|r%s", hist.days, PluribusUtils:FormatGold(hist.avgCopper), trendStr),
				})
			end
		end
		-- Vendor Sell Value (unit + stack)
		if cfg.showTooltipVendor ~= false then
			local sellPrice = select(11, PluribusUtils:GetItemInfo(itemID))
			if tonumber(sellPrice) and tonumber(sellPrice) > 0 then
				local vQty = (qty > 1) and (" |cff94a3b8(x" .. qty .. ": " .. PluribusUtils:FormatGold(sellPrice * qty) .. ")|r") or ""
				table.insert(lines, {
					left = "|cff94a3b8Vendor:|r",
					right = "|cffcbd5e1" .. PluribusUtils:FormatGold(sellPrice) .. "|r" .. vQty,
				})
			end
		end
		-- Mean Disenchant Value for equippable green/blue/epic items
		if cfg.showTooltipDisenchant ~= false and _G.PluribusMarket and _G.PluribusMarket.CalculateMeanDisenchantValue then
			local deInfo = _G.PluribusMarket:CalculateMeanDisenchantValue(itemID)
			if deInfo and deInfo.meanCopper and deInfo.meanCopper > 0 then
				local dealTag = (price and price.copper and price.copper > 0 and price.copper < deInfo.meanCopper)
					and " |cff4ade80(DE Deal!)|r" or ""
				table.insert(lines, {
					left = "|cffa855f7Ø Entzaubern:|r",
					right = "|cffd8b4fe" .. PluribusUtils:FormatGold(deInfo.meanCopper) .. "|r" .. dealTag,
				})
			end
		end
	end

	-- 3b. Custom Trash Auto-Sell indicator
	if _G.PluribusHiveInventory and _G.PluribusHiveInventory.IsCustomTrash and _G.PluribusHiveInventory:IsCustomTrash(itemID) then
		table.insert(lines, {
			left = "|cfff97316Trash (Auto-Verkauf):|r",
			right = "|cfffdba74Wird beim Händler verkauft (Alt+Klick: aus)|r",
		})
	end

	-- 4. AtlasLoot Drop Source & Multi-List Wishlist Indicator
	if _G.PluribusHiveAtlasLoot then
		if cfg.showTooltipWishlist ~= false and _G.PluribusHiveAtlasLoot.GetWishlistListsForItem then
			local wLists = _G.PluribusHiveAtlasLoot:GetWishlistListsForItem(itemID)
			if wLists and #wLists > 0 then
				local wNames = {}
				for _, wl in ipairs(wLists) do
					local noteStr = (wl.note and wl.note ~= "") and (" [" .. wl.note:sub(1, 20) .. "]") or ""
					table.insert(wNames, tostring(wl.name) .. noteStr)
				end
				table.insert(lines, {
					left = "|cfffbbf24* Wunschliste:|r",
					right = "|cfffef08a" .. table.concat(wNames, ", "):sub(1, 56) .. "|r",
				})
			end
		end
		if cfg.showTooltipAtlasLoot ~= false and _G.PluribusHiveAtlasLoot.FormatPrimarySource then
			local alSrc = _G.PluribusHiveAtlasLoot:FormatPrimarySource(itemID)
			if alSrc and alSrc ~= "" then
				table.insert(lines, {
					left = "|cff38bdf8AtlasLoot:|r",
					right = "|cffe2e8f0" .. alSrc:sub(1, 58) .. "|r",
				})
			end
		end
	end

	-- 4a. GearQuest Forever Tracked Hunt & Upgrade Source Badge
	if _G.PluribusHiveForever and _G.PluribusHiveForever.GetItemTooltipLines then
		local gqLines = _G.PluribusHiveForever:GetItemTooltipLines(itemID)
		if gqLines then
			for _, gl in ipairs(gqLines) do
				table.insert(lines, gl)
			end
		end
	end

	-- 4b. Wowhead / Guild P2P Network Game Data (on-demand P2P lookup on miss)
	if cfg.showTooltipGameDB and _G.PluribusHiveNetworkDB then
		local entry = _G.PluribusHiveNetworkDB:GetItem(itemID)
		if entry and entry.source and entry.source ~= "" then
			table.insert(lines, {
				left = "|cff94a3b8Hive DB:|r",
				right = "|cffcbd5e1" .. entry.source:sub(1, 56) .. "|r",
			})
		else
			_G.PluribusHiveNetworkDB:RequestItem(itemID)
		end
	end

	-- 5. Pluribus GearAdvisor: % Upgrade/Downgrade, Cap Guardian warnings & Alt BoE checks
	if cfg.showGearJudgeTooltips ~= false and _G.PluribusHiveGearJudge and _G.PluribusHiveGearJudge.EvaluateItem then
		local ttLink = itemLink
		if not ttLink and tooltip.GetItem then
			local ok, _, linkFromTT = pcall(tooltip.GetItem, tooltip)
			if ok and linkFromTT then ttLink = linkFromTT end
		end
		local eval = _G.PluribusHiveGearJudge:EvaluateItem(ttLink or itemID)
		if eval and eval.equippable then
			local L = _G.PluribusL
			local pct = tonumber(eval.pctDelta or eval.pct) or 0
			local verdictStr
			if eval.isEquipped then
				verdictStr = "|cff94a3b8" .. (L and L:Get("GEAR_SIDEGRADE") or "Equipped") .. "|r"
			elseif math.abs(pct) < 0.25 then
				verdictStr = "|cff94a3b8" .. (L and L:Get("GEAR_SIDEGRADE") or "Sidegrade") .. " (0.0%)|r"
			elseif pct > 0 then
				verdictStr = string.format("|cff4ade80+%.1f%% %s|r |cff94a3b8(%s)|r", pct, L and L:Get("GEAR_UPGRADE") or "Upgrade", tostring(eval.specName or "Spec"))
			else
				verdictStr = string.format("|cfff87171%.1f%% %s|r |cff94a3b8(%s)|r", pct, L and L:Get("GEAR_DOWNGRADE") or "Downgrade", tostring(eval.specName or "Spec"))
			end
			table.insert(lines, {
				left = "|cff38bdf8" .. (L and L:Get("GEAR_TOOLTIP_LABEL") or "GearAdvisor:") .. "|r",
				right = verdictStr,
			})
			if eval.capWarning and eval.capWarning ~= "" then
				table.insert(lines, {
					left = "|cfffbbf24" .. (L and L:Get("GEAR_CAP_LABEL") or "Cap Guardian:") .. "|r",
					right = "|cfffef08a" .. tostring(eval.capWarning) .. "|r",
				})
			end
			if _G.PluribusHiveGearJudge.GetAltUpgradesForItem then
				local alts = _G.PluribusHiveGearJudge:GetAltUpgradesForItem(ttLink or itemID)
				if alts and #alts > 0 then
					local altParts = {}
					local MAX_ALT_BOE = 3
					for idx, a in ipairs(alts) do
						if idx <= MAX_ALT_BOE then
							table.insert(altParts, string.format("%s (+%.1f%%)", tostring(a.name or "Alt"), tonumber(a.pct) or 0))
						end
					end
					if #alts > MAX_ALT_BOE then
						table.insert(altParts, "+" .. tostring(#alts - MAX_ALT_BOE) .. " more")
					end
					table.insert(lines, {
						left = "|cffc084fc" .. (L and L:Get("GEAR_ALT_BOE") or "Alt BoE Upgrade:") .. "|r",
						right = "|cffe9d5ff" .. table.concat(altParts, ", ") .. "|r",
					})
				end
			end
		end
	end

	if #lines == 0 then return end

	-- 6. idTip Entity Inspector (ItemID, EnchantID, IconID, iLvl & MaxStack)
	if cfg.showIdTip ~= false and cfg.showIdTipItem ~= false then
		local idParts = { "ItemID: |cffffffff" .. tostring(itemID) .. "|r" }
		local enchID = type(itemLink) == "string" and tonumber(itemLink:match("item:%d+:(%d+)")) or nil
		if enchID and enchID > 0 and cfg.showIdTipEnchant ~= false then
			table.insert(idParts, "Enchant: |cff38bdf8" .. tostring(enchID) .. "|r")
		end
		if GetItemInfo then
			local _, _, _, ilvl, _, _, _, maxStack, _, iconTex = GetItemInfo(itemLink or itemID)
			if ilvl and ilvl > 0 then table.insert(idParts, "iLvl: " .. tostring(ilvl)) end
			if maxStack and maxStack > 1 then table.insert(idParts, "Stack: " .. tostring(maxStack)) end
			if iconTex and cfg.showIdTipIcon == true then table.insert(idParts, "Icon: " .. tostring(iconTex)) end
		end
		table.insert(lines, {
			left = "|cff64748bEntity IDs:|r",
			right = "|cff94a3b8" .. table.concat(idParts, "  ·  ") .. "|r",
		})
	end

	tooltip:AddLine(" ")
	for _, ln in ipairs(lines) do
		tooltip:AddDoubleLine(ln.left, ln.right, 1, 1, 1, 1, 1, 1)
	end
	SafeTooltipShow(tooltip)
end

function PluribusHiveTooltips:InjectSpellIDLine(tooltip, spellID, label)
	if IsSecretVal(spellID) then return end
	spellID = tonumber(spellID)
	if not IsAllowedPlayerTooltip(tooltip) or not spellID or spellID <= 0 then return end
	local cfg = PluribusHive:GetConfig()
	if cfg.showTooltips == false or cfg.showIdTip == false or cfg.showIdTipSpell == false then return end
	local st = GetTooltipState(tooltip)
	if st.injectedSpell == spellID then return end
	st.injectedSpell = spellID
	local iconPart = ""
	if cfg.showIdTipIcon == true and GetSpellTexture then
		local tex = GetSpellTexture(spellID)
		if tex and not IsSecretVal(tex) then iconPart = "  ·  Icon: " .. tostring(tex) end
	end
	tooltip:AddDoubleLine("|cff64748b" .. tostring(label or "Spell ID") .. ":|r", "|cffcbd5e1" .. tostring(spellID) .. iconPart .. "|r", 1, 1, 1, 1, 1, 1)
	SafeTooltipShow(tooltip)
end

local function EnrichFromTooltipGetItem(tt, fallbackID, fallbackCount, fallbackLink)
	if not tt then return end
	local link = fallbackLink
	local itemID = tonumber(fallbackID)
	if (not itemID or not link) and tt.GetItem then
		local ok, _, ttLink = pcall(tt.GetItem, tt)
		if ok and ttLink then
			link = link or ttLink
			itemID = itemID or (PluribusUtils and PluribusUtils:GetItemIDFromHyperlink(ttLink))
		end
	end
	if itemID and itemID > 0 then
		PluribusHiveTooltips:EnrichItemTooltip(tt, itemID, fallbackCount, link)
	end
end

local function GetBagSlotItemInfo(bag, slot)
	if C_Container and C_Container.GetContainerItemInfo then
		local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
		if ok and type(info) == "table" then
			return info.itemID, info.stackCount, info.hyperlink
		end
	end
	local id = GetContainerItemID and GetContainerItemID(bag, slot) or nil
	local link = GetContainerItemLink and GetContainerItemLink(bag, slot) or nil
	local cnt = 1
	if GetContainerItemInfo then
		local _, c = GetContainerItemInfo(bag, slot)
		cnt = tonumber(c) or 1
	end
	if not id and link and PluribusUtils then
		id = PluribusUtils:GetItemIDFromHyperlink(link)
	end
	return id, cnt, link
end

function PluribusHiveTooltips:Initialize()
	if self.initialized then return end
	self.initialized = true
	self:InitializeQuestNpcLearner()

	-- 1. Modern TooltipDataProcessor hooks (Items + Units/Mobs/NPCs — strictly ignores hidden scanner tooltips!)
	if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
		if Enum.TooltipDataType.Item then
			pcall(function()
				TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
					if not IsAllowedPlayerTooltip(tooltip) or not data then return end
					if GetTooltipState(tooltip).enriching then return end
					if _G.PluribusGearAdvisor and _G.PluribusGearAdvisor._scanningTooltip then return end
					local itemID = data.id
					local link = data.hyperlink
					if not itemID and tooltip.GetItem then
						local ok, _, ttLink = pcall(tooltip.GetItem, tooltip)
						if ok and ttLink then
							link = link or ttLink
							itemID = PluribusUtils and PluribusUtils:GetItemIDFromHyperlink(ttLink)
						end
					end
					if itemID then
						PluribusHiveTooltips:EnrichItemTooltip(tooltip, itemID, nil, link)
					end
				end)
			end)
		end
		if Enum.TooltipDataType.Unit then
			pcall(function()
				TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip, data)
					if not IsAllowedPlayerTooltip(tooltip) then return end
					local guid = data and data.guid
					PluribusHiveTooltips:EnrichUnitTooltip(tooltip, nil, guid)
				end)
			end)
		end
		if Enum.TooltipDataType.Spell then
			pcall(function()
				TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Spell, function(tooltip, data)
					if data and data.id then PluribusHiveTooltips:InjectSpellIDLine(tooltip, data.id, "Spell ID") end
				end)
			end)
		end
		if Enum.TooltipDataType.UnitAura then
			pcall(function()
				TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.UnitAura, function(tooltip, data)
					if data and data.id then PluribusHiveTooltips:InjectSpellIDLine(tooltip, data.id, "Aura Spell ID") end
				end)
			end)
		end
	end

	-- 2. Classic / Warcraft Forever GameTooltip & ItemRefTooltip script hooks + direct method hooks
	local function HookTooltip(tt)
		if not tt then return end
		if tt.HookScript then
			pcall(tt.HookScript, tt, "OnTooltipCleared", function(selfTT)
				local st = tooltipState[selfTT]
				if st then
					st.injectedItem = nil
					st.injectedUnit = nil
					st.injectedSpell = nil
				end
			end)
			pcall(tt.HookScript, tt, "OnHide", function(selfTT)
				local st = tooltipState[selfTT]
				if st then
					st.injectedItem = nil
					st.injectedUnit = nil
					st.injectedSpell = nil
				end
			end)
			pcall(tt.HookScript, tt, "OnTooltipSetItem", function(selfTT)
				EnrichFromTooltipGetItem(selfTT)
			end)
			pcall(tt.HookScript, tt, "OnTooltipSetUnit", function(selfTT)
				PluribusHiveTooltips:EnrichUnitTooltip(selfTT)
			end)
			pcall(tt.HookScript, tt, "OnShow", function(selfTT)
				EnrichFromTooltipGetItem(selfTT)
				if selfTT == _G.GameTooltip and selfTT.GetUnit then
					local ok, _, u = pcall(selfTT.GetUnit, selfTT)
					if ok and u then
						PluribusHiveTooltips:EnrichUnitTooltip(selfTT, u)
					end
				end
			end)
		end

		if hooksecurefunc then
			if tt == _G.GameTooltip and tt.SetUnit then
				pcall(hooksecurefunc, tt, "SetUnit", function(selfTT, unit)
					PluribusHiveTooltips:EnrichUnitTooltip(selfTT, unit)
				end)
			end
			if tt.SetBagItem then
				pcall(hooksecurefunc, tt, "SetBagItem", function(selfTT, bag, slot)
					local id, cnt, link = GetBagSlotItemInfo(bag, slot)
					EnrichFromTooltipGetItem(selfTT, id, cnt, link)
				end)
			end
			if tt.SetInventoryItem then
				pcall(hooksecurefunc, tt, "SetInventoryItem", function(selfTT, unit, slot)
					local id = GetInventoryItemID and GetInventoryItemID(unit, slot) or nil
					local link = GetInventoryItemLink and GetInventoryItemLink(unit, slot) or nil
					local cnt = GetInventoryItemCount and GetInventoryItemCount(unit, slot) or 1
					EnrichFromTooltipGetItem(selfTT, id, cnt, link)
				end)
			end
			if tt.SetItemByID then
				pcall(hooksecurefunc, tt, "SetItemByID", function(selfTT, itemID)
					if itemID then
						PluribusHiveTooltips:EnrichItemTooltip(selfTT, itemID)
					end
				end)
			end
			if tt.SetHyperlink then
				pcall(hooksecurefunc, tt, "SetHyperlink", function(selfTT, link)
					local itemID = link and PluribusUtils and PluribusUtils:GetItemIDFromHyperlink(link)
					if itemID then
						PluribusHiveTooltips:EnrichItemTooltip(selfTT, itemID, nil, link)
					else
						EnrichFromTooltipGetItem(selfTT)
					end
				end)
			end
			for _, methodName in ipairs({
				"SetAuctionItem",
				"SetTradeSkillItem",
				"SetMerchantItem",
				"SetLootItem",
				"SetInboxItem",
				"SetQuestItem",
				"SetCraftItem",
				"SetGuildBankItem",
			}) do
				if tt[methodName] then
					pcall(hooksecurefunc, tt, methodName, function(selfTT)
						EnrichFromTooltipGetItem(selfTT)
					end)
				end
			end
			-- Classic idTip Spell & Aura hooks
			if tt.SetSpellByID then
				pcall(hooksecurefunc, tt, "SetSpellByID", function(selfTT, spellID)
					if spellID and not IsSecretVal(spellID) then
						PluribusHiveTooltips:InjectSpellIDLine(selfTT, spellID, "Spell ID")
					end
				end)
			end
			if tt.SetSpellBookItem then
				pcall(hooksecurefunc, tt, "SetSpellBookItem", function(selfTT)
					if selfTT.GetSpell then
						local ok, _, spellID = pcall(selfTT.GetSpell, selfTT)
						if ok and spellID and not IsSecretVal(spellID) then PluribusHiveTooltips:InjectSpellIDLine(selfTT, spellID, "Spell ID") end
					end
				end)
			end
			if tt.SetAction then
				pcall(hooksecurefunc, tt, "SetAction", function(selfTT)
					if selfTT.GetSpell then
						local ok, _, spellID = pcall(selfTT.GetSpell, selfTT)
						if ok and spellID and not IsSecretVal(spellID) then PluribusHiveTooltips:InjectSpellIDLine(selfTT, spellID, "Spell ID") end
					end
				end)
			end
			local function GetNormalizedAuraSpellID(unit, index, filter)
				if not unit or not index then return nil end
				if _G.PluribusUtils and _G.PluribusUtils.GetUnitAura then
					local _, _, _, _, _, _, _, _, _, spellID = _G.PluribusUtils:GetUnitAura(unit, index, filter)
					if spellID and not IsSecretVal(spellID) then
						return tonumber(spellID)
					end
					return nil
				end
				local getAuraData = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
				if getAuraData then
					local aura = getAuraData(unit, index, filter)
					if type(aura) == "table" and aura.spellId and not IsSecretVal(aura.spellId) then
						return tonumber(aura.spellId)
					end
					return nil
				end
				local fn = (filter == "HARMFUL" and UnitDebuff) or (filter == "HELPFUL" and UnitBuff) or UnitAura or UnitBuff
				if fn then
					local _, a2, a3, a4, _, _, _, _, _, spellID = fn(unit, index, filter)
					if spellID and not IsSecretVal(spellID) then
						-- Guard against legacy 7-return rank-shifted signature where a2 is rank string and a4 is count
						local isLegacyRank = (type(a2) == "string" and (type(a4) == "number" or a4 == nil) and type(a3) ~= "number")
						if not isLegacyRank then
							return tonumber(spellID)
						end
					end
				end
				return nil
			end
			if tt.SetUnitBuff then
				pcall(hooksecurefunc, tt, "SetUnitBuff", function(selfTT, unit, index, filter)
					local spellID = GetNormalizedAuraSpellID(unit, index, filter or "HELPFUL")
					if spellID then PluribusHiveTooltips:InjectSpellIDLine(selfTT, spellID, "Aura Spell ID") end
				end)
			end
			if tt.SetUnitDebuff then
				pcall(hooksecurefunc, tt, "SetUnitDebuff", function(selfTT, unit, index, filter)
					local spellID = GetNormalizedAuraSpellID(unit, index, filter or "HARMFUL")
					if spellID then PluribusHiveTooltips:InjectSpellIDLine(selfTT, spellID, "Aura Spell ID") end
				end)
			end
			if tt.SetUnitAura then
				pcall(hooksecurefunc, tt, "SetUnitAura", function(selfTT, unit, index, filter)
					local spellID = GetNormalizedAuraSpellID(unit, index, filter)
					if spellID then PluribusHiveTooltips:InjectSpellIDLine(selfTT, spellID, "Aura Spell ID") end
				end)
			end
		end
	end

	HookTooltip(_G.GameTooltip)
	HookTooltip(_G.ItemRefTooltip)
	HookTooltip(_G.ShoppingTooltip1)
	HookTooltip(_G.ShoppingTooltip2)
end

return PluribusHiveTooltips
