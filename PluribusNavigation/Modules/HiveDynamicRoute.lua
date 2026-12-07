-- PluribusHive Dynamic Auto-Updating Quest & To-Do Route Engine (Warcraft Forever 1.60.1)
-- Combines active WoW Quest Log entries and Pluribus To-Do / Shopping List targets into a single
-- auto-updating, distance-optimized multi-stop route with temporary stop skipping & 1-click restore.

PluribusHiveDynamicRoute = {
	initialized = false,
	_syncPending = false,
	_lastSyncAt = 0,
}
_G.PluribusHiveDynamicRoute = PluribusHiveDynamicRoute

local function L(key, ...)
	if _G.PluribusL and _G.PluribusL.Get then
		return _G.PluribusL:Get(key, ...)
	end
	return key
end

local function CanonicalZone(z)
	if not z or z == "" then return "" end
	if _G.PluribusHivePathfinder and _G.PluribusHivePathfinder.CanonicalZone then
		return _G.PluribusHivePathfinder:CanonicalZone(z)
	end
	return tostring(z)
end

local CANONICAL_ZONE_LOWER_CACHE = {}
local CANONICAL_ZONE_LOWER_COUNT = 0
local function CanonicalZoneLower(z)
	if not z or z == "" then return "" end
	local cached = CANONICAL_ZONE_LOWER_CACHE[z]
	if cached ~= nil then return cached end
	if CANONICAL_ZONE_LOWER_COUNT > 500 then
		CANONICAL_ZONE_LOWER_CACHE = {}
		CANONICAL_ZONE_LOWER_COUNT = 0
	end
	local low = CanonicalZone(z):lower()
	CANONICAL_ZONE_LOWER_CACHE[z] = low
	CANONICAL_ZONE_LOWER_COUNT = CANONICAL_ZONE_LOWER_COUNT + 1
	return low
end

local function GetPlayerLocation()
	local zone = CanonicalZone((GetRealZoneText and GetRealZoneText()) or "Azeroth")
	local px, py = 50, 50
	if _G.PluribusUtils and _G.PluribusUtils.GetUnitMapPosition then
		local ux, uy = _G.PluribusUtils:GetUnitMapPosition("player")
		if ux and uy and (ux > 0 or uy > 0) then
			px, py = ux * 100, uy * 100
		end
	end
	return zone, px, py
end

local function GetZoneFallbackCoords(zoneName)
	local cz = CanonicalZone(zoneName)
	local pf = _G.PluribusHivePathfinder
	if pf and pf.NODES then
		for _, n in pairs(pf.NODES) do
			if n.zone and n.zone:lower() == cz:lower() then
				return n.zone, n.x or 50, n.y or 50
			end
		end
	end
	return (cz ~= "" and cz or "Azeroth"), 50, 50
end

local function GetCapitalAHCoords()
	local fac = UnitFactionGroup and select(1, pcall(UnitFactionGroup, "player")) and UnitFactionGroup("player") or "Alliance"
	if fac == "Horde" then
		return "Orgrimmar", 55.6, 64.0
	end
	return "Stormwind City", 53.6, 59.8
end

function PluribusHiveDynamicRoute:GetDB()
	local root = (_G.PluribusHive and _G.PluribusHive.GetDB and _G.PluribusHive:GetDB()) or self._fallbackDB
	if not root then
		self._fallbackDB = {}
		root = self._fallbackDB
	end
	root.dynamicRoute = root.dynamicRoute or {
		autoSync = true,
		includeQuests = false,
		includeTodos = false,
		stops = {},
		manualStops = {},
		skippedIds = {},
		activeStopId = nil,
		updatedAt = 0,
	}
	local dr = root.dynamicRoute
	dr.stops = dr.stops or {}
	dr.manualStops = dr.manualStops or {}
	dr.skippedIds = dr.skippedIds or {}
	if dr.autoSync == nil then dr.autoSync = true end
	return dr
end

-- ============================================================================
-- DISTANCE & NEAREST-NEIGHBOR + 2-OPT STOP ORDERING
-- ============================================================================
local function EstimateStopDistance(z1, x1, y1, z2, x2, y2)
	local c1 = CanonicalZoneLower(z1)
	local c2 = CanonicalZoneLower(z2)
	local dx = (tonumber(x2) or 50) - (tonumber(x1) or 50)
	local dy = (tonumber(y2) or 50) - (tonumber(y1) or 50)
	local localYds = math.sqrt(dx * dx + dy * dy) * 28
	if c1 == c2 then
		return localYds
	end
	local pf = _G.PluribusHivePathfinder
	if pf and pf.GetZoneContinent then
		local cont1 = pf:GetZoneContinent(z1)
		local cont2 = pf:GetZoneContinent(z2)
		if cont1 and cont2 and cont1 ~= cont2 then
			return 4500 + localYds
		end
	end
	return 1600 + localYds
end

-- Estimate duration (seconds) & XP/h efficiency for a route stop (Issue #15)
local function EstimateStopMetrics(stop)
	if not stop then return 30, 0, 1.0 end
	local phase = stop.phase or (stop.isTurnIn and "turnin" or "objective")
	local dropRate = tonumber(stop.dropRate)
	if not dropRate then
		if stop.isDropObjective then
			dropRate = 0.42
		else
			dropRate = 1.0
		end
	end
	dropRate = math.max(0.08, math.min(1.0, dropRate))

	local estDuration = tonumber(stop.estDurationSec)
	if not estDuration then
		if phase == "accept" or phase == "turnin" then
			estDuration = 15
		else
			local rem = math.max(1, tonumber(stop.remainingCount) or 4)
			if stop.isDropObjective or dropRate < 0.99 then
				-- Expected kills = remaining / dropRate; ~20s per kill+loot cycle in Classic
				estDuration = math.floor(rem * (20 / dropRate))
			else
				-- Kill / interact objective: ~16s per remaining target
				estDuration = math.floor(rem * 16)
			end
		end
	end

	local estXP = tonumber(stop.estXP)
	if not estXP then
		local lvl = math.max(1, tonumber(stop.level) or 20)
		estXP = (stop.kind == "quest" or phase == "accept" or phase == "turnin" or phase == "objective")
			and (lvl * 115 + 220) or 0
	end
	return math.max(10, estDuration), math.max(0, estXP), dropRate
end

local function RespectsPrecedence(arr)
	local pos = {}
	for i = 1, #arr do
		if arr[i] and arr[i].id then
			pos[arr[i].id] = i
		end
	end
	for i = 1, #arr do
		local req = arr[i] and arr[i].requiresId
		if req and pos[req] and pos[req] > i then
			return false
		end
	end
	return true
end

function PluribusHiveDynamicRoute:OptimizeStopOrder(stops, startZone, startX, startY)
	if not stops or #stops <= 1 then return stops or {} end
	local remaining = {}
	local knownIds = {}
	for i, s in ipairs(stops) do
		remaining[i] = s
		if s and s.id then knownIds[s.id] = true end
	end

	local ordered = {}
	local visited = {}
	local curZ, curX, curY = startZone or "Azeroth", startX or 50, startY or 50
	local lastPhase = nil

	-- Precompute hub density: hubs with multiple accepts/turn-ins get strong batching priority
	local function CountNearbySamePhase(candidate)
		local cPhase = candidate.phase or (candidate.isTurnIn and "turnin" or "objective")
		local nearby = 0
		for _, other in ipairs(remaining) do
			if other ~= candidate then
				local oPhase = other.phase or (other.isTurnIn and "turnin" or "objective")
				local sameBatchKind = (cPhase == oPhase) or ((cPhase == "accept" or cPhase == "turnin") and (oPhase == "accept" or oPhase == "turnin"))
				if sameBatchKind and EstimateStopDistance(candidate.zone, candidate.x, candidate.y, other.zone, other.x, other.y) <= 240 then
					nearby = nearby + 1
				end
			end
		end
		return nearby
	end

	while #remaining > 0 do
		local bestIdx, bestScore = nil, 999999999
		for i, s in ipairs(remaining) do
			-- Enforce prerequisite ordering (e.g. accept -> objective -> turnin) when prerequisite is in stop list
			local prereqMet = (not s.requiresId) or (not knownIds[s.requiresId]) or visited[s.requiresId]
			if prereqMet then
				local dist = EstimateStopDistance(curZ, curX, curY, s.zone, s.x, s.y)
				local travelSec = dist / 7.5
				local durSec, estXP, dropRate = EstimateStopMetrics(s)
				local phase = s.phase or (s.isTurnIn and "turnin" or "objective")
				local sameZone = CanonicalZoneLower(s.zone) == CanonicalZoneLower(curZ)

				-- Compute XP/h efficiency (higher XP/h reduces effective score; low-drop-rate slow quests are penalized unless clustered!)
				local totalSec = math.max(15, travelSec + durSec)
				local xpPerHour = (estXP > 0) and (estXP / (totalSec / 3600)) or 0
				s.estDurationSec = durSec
				s.estXP = estXP
				s.dropRate = dropRate
				s.xpPerHour = math.floor(xpPerHour)

				local score = dist
				-- 1. Hub batching: finish all accepts & ready turn-ins at the current hub together before leaving!
				if (phase == "accept" or phase == "turnin") and sameZone then
					if dist <= 220 then
						score = score * 0.42
					elseif phase == "accept" then
						score = score * 0.72
					elseif phase == "turnin" then
						score = score * 0.85
					end
					if lastPhase == "accept" and phase == "accept" and dist <= 260 then
						score = score * 0.65
					elseif lastPhase == "turnin" and phase == "turnin" and dist <= 260 then
						score = score * 0.65
					end
				end

				-- 2. Cluster density bonus: favor areas where multiple objectives/quests overlap
				local clusterN = CountNearbySamePhase(s)
				if clusterN > 0 then
					score = score * math.max(0.58, 1.0 - (math.min(clusterN, 4) * 0.09))
				end

				-- 3. Drop-rate / Duration XP/h weighting for quest objectives
				if phase == "objective" and estXP > 0 then
					-- Baseline Classic pace ~14,000 XP/h; slower low-drop-rate outliers get mild penalty so fast quests are done first
					local efficiency = math.max(0.35, math.min(2.2, xpPerHour / 14000))
					local timeFactor = 1.0 / (0.65 + 0.35 * efficiency)
					-- Extra penalty for very low drop-rate grinds (> 250s expected) when not right next to player
					if dropRate < 0.30 and durSec > 240 and dist > 160 then
						timeFactor = timeFactor * 1.22
					end
					score = score * timeFactor
				end

				if score < bestScore then
					bestScore = score
					bestIdx = i
				end
			end
		end

		-- Fallback if cyclic prerequisite prevented picking
		bestIdx = bestIdx or 1
		local chosen = table.remove(remaining, bestIdx)
		ordered[#ordered + 1] = chosen
		if chosen and chosen.id then visited[chosen.id] = true end
		lastPhase = chosen and (chosen.phase or (chosen.isTurnIn and "turnin" or "objective")) or nil
		curZ, curX, curY = chosen.zone, chosen.x, chosen.y
	end

	-- Precedence-preserving 2-Opt pass to untangle crossings cleanly (O(N^2), N <= 40)
	local n = #ordered
	if n >= 3 then
		local function PathCost(arr)
			local cost = EstimateStopDistance(startZone, startX, startY, arr[1].zone, arr[1].x, arr[1].y)
			for i = 1, #arr - 1 do
				cost = cost + EstimateStopDistance(arr[i].zone, arr[i].x, arr[i].y, arr[i + 1].zone, arr[i + 1].x, arr[i + 1].y)
			end
			-- Prevent 2-Opt from flipping symmetric loops backwards to visit slow low-drop-rate grinds first
			local nArr = #arr
			for i = 1, nArr do
				local s = arr[i]
				if s and (s.phase == "objective" or (not s.phase and not s.isTurnIn)) then
					local dr = tonumber(s.dropRate) or 1.0
					local dur = tonumber(s.estDurationSec) or 90
					if dr < 0.30 and dur > 240 then
						cost = cost + (nArr - i) * 35
					end
				end
			end
			return cost
		end
		local improved = true
		local passes = 0
		while improved and passes < 6 do
			improved = false
			passes = passes + 1
			local bestCost = PathCost(ordered)
			for i = 1, n - 1 do
				for k = i + 1, n do
					local a, b = i, k
					while a < b do
						ordered[a], ordered[b] = ordered[b], ordered[a]
						a = a + 1
						b = b - 1
					end
					local valid = RespectsPrecedence(ordered)
					local newCost = valid and PathCost(ordered) or (bestCost + 1)
					if valid and newCost + 5 < bestCost then
						bestCost = newCost
						improved = true
					else
						local ra, rb = i, k
						while ra < rb do
							ordered[ra], ordered[rb] = ordered[rb], ordered[ra]
							ra = ra + 1
							rb = rb - 1
						end
					end
				end
			end
		end
	end

	return ordered
end

-- Build a full batched Accept -> Clustered Objectives -> Batch Turn-In route from quest descriptors
function PluribusHiveDynamicRoute:BuildBatchedQuestRoute(questDefs, startZone, startX, startY)
	local stops = {}
	for idx, q in ipairs(questDefs or {}) do
		local qKey = tostring(q.questID or q.id or idx)
		local acceptId, objId = nil, nil
		if q.accept and q.accept.zone then
			acceptId = "q:" .. qKey .. ":accept"
			stops[#stops + 1] = {
				id = acceptId,
				kind = "quest",
				phase = "accept",
				questID = q.questID,
				level = q.level or 20,
				title = "Annehmen: " .. tostring(q.title or ("Quest #" .. qKey)),
				zone = q.accept.zone,
				x = q.accept.x or 50,
				y = q.accept.y or 50,
				estXP = q.estXP,
				estDurationSec = 15,
				dropRate = 1.0,
			}
		end
		if q.objective and q.objective.zone then
			objId = "q:" .. qKey .. ":obj"
			stops[#stops + 1] = {
				id = objId,
				kind = "quest",
				phase = "objective",
				requiresId = acceptId,
				questID = q.questID,
				level = q.level or 20,
				title = tostring(q.title or ("Quest #" .. qKey)),
				zone = q.objective.zone,
				x = q.objective.x or 50,
				y = q.objective.y or 50,
				estXP = q.estXP,
				dropRate = q.dropRate,
				isDropObjective = q.isDropObjective,
				remainingCount = q.remainingCount or 6,
				estDurationSec = q.estDurationSec,
			}
		end
		if q.turnin and q.turnin.zone then
			stops[#stops + 1] = {
				id = "q:" .. qKey .. ":turnin",
				kind = "quest",
				phase = "turnin",
				isTurnIn = true,
				requiresId = objId or acceptId,
				questID = q.questID,
				level = q.level or 20,
				title = "Abgeben: " .. tostring(q.title or ("Quest #" .. qKey)),
				zone = q.turnin.zone,
				x = q.turnin.x or 50,
				y = q.turnin.y or 50,
				estXP = q.estXP,
				estDurationSec = 15,
				dropRate = 1.0,
			}
		end
	end
	return self:OptimizeStopOrder(stops, startZone, startX, startY)
end

-- ============================================================================
-- COLLECT LIVE QUEST LOG & TO-DO STOPS
-- ============================================================================
local function LookupQuestCoords(questID, questTitle, fallbackZone, isComplete)
	-- 1. Learned local/guild Quest-NPC index (from PluribusHiveTooltips passive learning)
	if _G.PluribusHiveTooltips and _G.PluribusHiveTooltips.GetLearnedQuestCoords then
		local lz, lx, ly = _G.PluribusHiveTooltips:GetLearnedQuestCoords(questID, questTitle, isComplete)
		if lz and lx and ly then
			return CanonicalZone(lz), lx, ly
		end
	end

	-- 2. Optional PluribusDB quest coordinates
	local pdb = _G.PluribusDB
	if type(pdb) == "table" and questID then
		local qd = (type(pdb.Lookup) == "function" and pdb:Lookup("quest", questID))
			or ((pdb.Quests or pdb.quests) and (pdb.Quests or pdb.quests)[questID])
		if type(qd) == "table" and qd.zone and qd.x and qd.y then
			return CanonicalZone(qd.zone), tonumber(qd.x) or 50, tonumber(qd.y) or 50
		end
	end

	-- 3. Native Classic Quest POI helper if available
	if questID and _G.C_QuestLog and _G.C_QuestLog.GetNextWaypoint then
		local ok, mapID, wx, wy = pcall(_G.C_QuestLog.GetNextWaypoint, questID)
		if ok and mapID and wx and wy and (wx > 0 or wy > 0) then
			local zName = fallbackZone
			if C_Map and C_Map.GetMapInfo then
				local okI, info = pcall(C_Map.GetMapInfo, mapID)
				if okI and info and info.name then zName = info.name end
			end
			return CanonicalZone(zName), wx * 100, wy * 100, mapID
		end
	end

	-- 4. Zone hub fallback based on Quest Log header zone
	return GetZoneFallbackCoords(fallbackZone)
end

function PluribusHiveDynamicRoute:CollectActiveQuestStops()
	local stops = {}
	if not _G.PluribusUtils or not _G.PluribusUtils.GetQuestLogCount then return stops end
	local count = _G.PluribusUtils:GetQuestLogCount()
	local curZone = CanonicalZone((GetRealZoneText and GetRealZoneText()) or "Azeroth")
	local headerZone = curZone

	for i = 1, count do
		local title, level, isHeader, questID, isComplete = _G.PluribusUtils:GetQuestLogEntry(i)
		if title then
			if isHeader then
				headerZone = CanonicalZone(title)
			else
				local qid = tonumber(questID) or 0
				local rawObjs = (qid > 0) and _G.PluribusUtils:GetQuestObjectives(qid) or {}
				local doneObjs, totalObjs = 0, #rawObjs
				local firstOpenText = nil
				local remainingCount = 0
				local isDropObj = false
				for _, o in ipairs(rawObjs) do
					if o.finished then
						doneObjs = doneObjs + 1
					else
						local oTxt = tostring(o.text or "")
						if not firstOpenText and oTxt ~= "" then
							firstOpenText = oTxt
						end
						local curN, needN = oTxt:match("(%d+)%s*/%s*(%d+)")
						if curN and needN then
							remainingCount = remainingCount + math.max(1, (tonumber(needN) or 1) - (tonumber(curN) or 0))
						else
							remainingCount = remainingCount + 1
						end
						if o.type == "item" then
							isDropObj = true
						elseif oTxt ~= "" then
							local low = oTxt:lower()
							if not low:find("getötet", 1, true) and not low:find("slain", 1, true) and not low:find("erkundet", 1, true) and not low:find("explored", 1, true) and curN and needN then
								isDropObj = true
							end
						end
					end
				end
				local readyTurnIn = (isComplete == true or isComplete == 1) or (totalObjs > 0 and doneObjs >= totalObjs)
				local z, x, y, mapID = LookupQuestCoords(qid, title, headerZone ~= "" and headerZone or curZone, readyTurnIn)
				local pdbRef = _G.PluribusDB
				local pdbQ = type(pdbRef) == "table" and (
					(type(pdbRef.Lookup) == "function" and pdbRef:Lookup("quest", qid))
					or ((pdbRef.Quests or pdbRef.quests) and (pdbRef.Quests or pdbRef.quests)[qid])
				) or nil
				local qLvl = tonumber(level) or (type(pdbQ) == "table" and tonumber(pdbQ.lvl)) or 20
				local estXP = (type(pdbQ) == "table" and tonumber(pdbQ.xp)) or (qLvl * 115 + 220)
				local dropRate = (type(pdbQ) == "table" and tonumber(pdbQ.dropRate)) or (isDropObj and 0.42 or 1.0)
				local stopObj = {
					id = (qid > 0) and ("quest:" .. tostring(qid)) or ("questname:" .. tostring(title):lower()),
					kind = "quest",
					phase = readyTurnIn and "turnin" or "objective",
					questID = qid,
					level = qLvl,
					title = title,
					zone = z,
					x = x,
					y = y,
					mapID = mapID or 0,
					isTurnIn = readyTurnIn,
					isDropObjective = isDropObj,
					dropRate = dropRate,
					remainingCount = math.max(1, remainingCount),
					estXP = estXP,
				}
				local durSec = EstimateStopMetrics(stopObj)
				stopObj.estDurationSec = durSec
				local durMin = math.max(1, math.floor((durSec + 30) / 60))
				local detail
				if readyTurnIn then
					detail = "Abgabebereit · " .. tostring(z)
				elseif firstOpenText then
					detail = string.format("%s (~%dm)", firstOpenText, durMin)
				elseif totalObjs > 0 then
					detail = string.format("%d/%d Ziele · %s (~%dm)", doneObjs, totalObjs, tostring(z), durMin)
				else
					detail = string.format("%s (~%dm)", tostring(z), durMin)
				end
				stopObj.detail = detail
				table.insert(stops, stopObj)
			end
		end
	end
	return stops
end

function PluribusHiveDynamicRoute:CollectActiveTodoStops()
	local stops = {}
	local profs = _G.PluribusHiveProfessions
	if not profs or not profs.GetAggregatedShoppingMaterials then return stops end

	local ok, matMap = pcall(profs.GetAggregatedShoppingMaterials, profs)
	if not ok or type(matMap) ~= "table" then return stops end

	for _, m in pairs(matMap) do
		local itemID = tonumber(m.itemID)
		if itemID and itemID > 0 then
			local qty = tonumber(m.qty) or 1
			local owned = (profs.GetOwnedCount and profs:GetOwnedCount(itemID)) or 0
			if owned < qty then
				local name = _G.PluribusUtils and select(1, _G.PluribusUtils:GetItemInfo(itemID))
				local displayName = name or ("Item #" .. tostring(itemID))
				local mode = (profs.GetItemTodoMode and profs:GetItemTodoMode(itemID)) or "FARM"
				local z, x, y, detail
				if mode == "BUY" then
					z, x, y = GetCapitalAHCoords()
					detail = string.format("AH Kaufen (%d/%d) · %s", owned, qty, z)
				else
					local route = _G.PluribusHiveCompute and _G.PluribusHiveCompute.GetFarmRouteForItem
						and _G.PluribusHiveCompute:GetFarmRouteForItem(itemID, displayName)
					if route and route.zone then
						z = CanonicalZone(route.zone)
						x = tonumber(route.x) or 50
						y = tonumber(route.y) or 50
						detail = string.format("Farmen (%d/%d) · %s", owned, qty, tostring(route.source or z))
					else
						z, x, y = GetZoneFallbackCoords((GetRealZoneText and GetRealZoneText()) or "Azeroth")
						detail = string.format("Farmen (%d/%d)", owned, qty)
					end
				end
				table.insert(stops, {
					id = "todo:" .. tostring(itemID),
					kind = "todo",
					itemID = itemID,
					todoMode = mode,
					owned = owned,
					qty = qty,
					title = displayName,
					detail = detail,
					zone = z,
					x = x,
					y = y,
					mapID = 0,
				})
			end
		end
	end
	return stops
end

-- ============================================================================
-- CORE ROUTE OPERATIONS (BUILD, AUTO-SYNC, SKIP, RESTORE, FOCUS, CLEAR)
-- ============================================================================
function PluribusHiveDynamicRoute:GetActiveAndSkipped()
	local dr = self:GetDB()
	local active, skipped = {}, {}
	for _, s in ipairs(dr.stops or {}) do
		if dr.skippedIds[s.id] then
			table.insert(skipped, s)
		else
			table.insert(active, s)
		end
	end
	return active, skipped
end

function PluribusHiveDynamicRoute:GetActiveStop()
	local dr = self:GetDB()
	local active = self:GetActiveAndSkipped()
	if #active == 0 then return nil, 0, 0 end
	for idx, s in ipairs(active) do
		if s.id == dr.activeStopId then
			return s, idx, #active
		end
	end
	dr.activeStopId = active[1].id
	return active[1], 1, #active
end

function PluribusHiveDynamicRoute:NavigateToActiveStop(silent)
	local stop, idx, total = self:GetActiveStop()
	local nav = _G.PluribusNavigationUI
	if not stop then
		if nav and nav.activeWaypoint and nav.activeWaypoint._fromDynamicRoute then
			nav:ClearWaypoint()
		end
		return nil
	end
	if nav and nav.SetWaypoint then
		local prefix = stop.kind == "quest" and (stop.isTurnIn and "[Abgabe] " or "[Quest] ")
			or (stop.kind == "todo" and "[To-Do] " or "[Route] ")
		nav:SetWaypoint(prefix .. tostring(stop.title), stop.zone, stop.x, stop.y, stop.mapID, {
			fromDynamicRoute = true,
			stopId = stop.id,
			stopIndex = idx,
			stopTotal = total,
			silent = silent == true,
		})
	end
	return stop
end

function PluribusHiveDynamicRoute:PublishChanged()
	self._publishSeq = (self._publishSeq or 0) + 1
	if _G.PluribusMessaging and _G.PluribusMessaging.Publish then
		pcall(function() _G.PluribusMessaging:Publish("HIVE_DYNAMIC_ROUTE_CHANGED") end)
	end
	if _G.PluribusNavigationUI then
		if _G.PluribusNavigationUI.RefreshWorldMapRoutePath then
			_G.PluribusNavigationUI:RefreshWorldMapRoutePath()
		end
		if _G.PluribusNavigationUI.mainWindow and _G.PluribusNavigationUI.mainWindow:IsShown() then
			_G.PluribusNavigationUI:Refresh()
		end
	end
end

function PluribusHiveDynamicRoute:SyncFromSources(reason, silent)
	local dr = self:GetDB()
	local prevActiveId = dr.activeStopId
	local merged = {}
	local seen = {}

	if dr.includeQuests then
		for _, qs in ipairs(self:CollectActiveQuestStops()) do
			if not seen[qs.id] then
				seen[qs.id] = true
				table.insert(merged, qs)
			end
		end
	end
	if dr.includeTodos then
		for _, ts in ipairs(self:CollectActiveTodoStops()) do
			if not seen[ts.id] then
				seen[ts.id] = true
				table.insert(merged, ts)
			end
		end
	end
	for _, ms in ipairs(dr.manualStops or {}) do
		if ms and ms.id and not seen[ms.id] then
			seen[ms.id] = true
			table.insert(merged, ms)
		end
	end

	-- Prune skippedIds for stops that no longer exist (completed naturally!)
	for sid in pairs(dr.skippedIds) do
		if not seen[sid] then
			dr.skippedIds[sid] = nil
		end
	end

	-- Split active vs skipped and optimize only the active ones
	local activeRaw, skippedRaw = {}, {}
	for _, s in ipairs(merged) do
		if dr.skippedIds[s.id] then
			s.skipped = true
			table.insert(skippedRaw, s)
		else
			s.skipped = false
			table.insert(activeRaw, s)
		end
	end

	local pz, px, py = GetPlayerLocation()
	local orderedActive = self:OptimizeStopOrder(activeRaw, pz, px, py)

	-- Rebuild dr.stops with ordered active stops first, skipped stops after
	local finalStops = {}
	for _, s in ipairs(orderedActive) do table.insert(finalStops, s) end
	for _, s in ipairs(skippedRaw) do table.insert(finalStops, s) end
	dr.stops = finalStops
	dr.updatedAt = time()

	-- Preserve active stop if it still exists and isn't skipped; otherwise advance to next stop!
	local stillActive = false
	for _, s in ipairs(orderedActive) do
		if s.id == prevActiveId then
			stillActive = true
			break
		end
	end
	if not stillActive then
		dr.activeStopId = orderedActive[1] and orderedActive[1].id or nil
	end

	-- Update active navigation target if route is running or active stop changed
	local nav = _G.PluribusNavigationUI
	local navUsingRoute = nav and nav.activeWaypoint and nav.activeWaypoint._fromDynamicRoute
	if (not silent) or navUsingRoute or (prevActiveId and prevActiveId ~= dr.activeStopId) then
		if #orderedActive > 0 then
			self:NavigateToActiveStop(silent)
		elseif navUsingRoute then
			nav:ClearWaypoint()
			if _G.PluribusUIFramework then
				_G.PluribusUIFramework:ShowNotification("|cff4ade80Alle aktiven Routen-Stopps abgeschlossen!|r", 3.5)
			end
		end
	end

	self:PublishChanged()
	return #orderedActive, #skippedRaw
end

function PluribusHiveDynamicRoute:EnableSources(quests, todos, autoNavigate)
	local dr = self:GetDB()
	if quests ~= nil then dr.includeQuests = quests == true end
	if todos ~= nil then dr.includeTodos = todos == true end
	dr.autoSync = true
	local activeN, skippedN = self:SyncFromSources("user_add", not (autoNavigate ~= false))
	if _G.PluribusUIFramework then
		_G.PluribusUIFramework:ShowNotification(
			string.format("|cff38bdf8Dynamische Route aktualisiert:|r %d aktive Stopps%s",
				activeN, skippedN > 0 and (" (" .. skippedN .. " übersprungen)") or ""),
			3.0)
	end
	return activeN, skippedN
end

function PluribusHiveDynamicRoute:AddManualStop(title, zone, x, y, mapID)
	local dr = self:GetDB()
	local prevSeq = self._publishSeq or 0
	local ts = (time and time()) or 0
	local id = "custom:" .. tostring(ts) .. "_" .. tostring(math.random(100, 999))
	table.insert(dr.manualStops, {
		id = id,
		kind = "custom",
		title = tostring(title or "Custom Stop"),
		detail = string.format("%s (%.1f, %.1f)", tostring(zone or "Azeroth"), tonumber(x) or 50, tonumber(y) or 50),
		zone = CanonicalZone(zone or "Azeroth"),
		x = tonumber(x) or 50,
		y = tonumber(y) or 50,
		mapID = tonumber(mapID) or 0,
	})
	self:SyncFromSources("manual_add", false)
	if (self._publishSeq or 0) == prevSeq then
		self:PublishChanged()
	end
	return id
end

function PluribusHiveDynamicRoute:RemoveManualStop(stopId)
	local dr = self:GetDB()
	local prevSeq = self._publishSeq or 0
	for i = #dr.manualStops, 1, -1 do
		if dr.manualStops[i].id == stopId then
			table.remove(dr.manualStops, i)
		end
	end
	dr.skippedIds[stopId] = nil
	self:SyncFromSources("manual_remove", true)
	if (self._publishSeq or 0) == prevSeq then
		self:PublishChanged()
	end
end

-- Temporarily skip a stop ("vorerst überspringen") and immediately advance to the next stop!
function PluribusHiveDynamicRoute:SkipStop(stopId)
	local dr = self:GetDB()
	if not stopId then return false end
	local skippedTitle = nil
	for _, s in ipairs(dr.stops or {}) do
		if s.id == stopId then
			skippedTitle = s.title
			break
		end
	end
	dr.skippedIds[stopId] = true
	if dr.activeStopId == stopId then
		dr.activeStopId = nil
	end
	local activeN = self:SyncFromSources("skip", false)
	if _G.PluribusUIFramework and skippedTitle then
		_G.PluribusUIFramework:ShowNotification(
			string.format("|cfffbbf24Stopp vorerst übersprungen:|r %s (%d verbleibend)", tostring(skippedTitle), activeN),
			2.8)
	end
	return true
end

function PluribusHiveDynamicRoute:SkipActiveStop()
	local active = self:GetActiveStop()
	if not active then return false end
	return self:SkipStop(active.id)
end

function PluribusHiveDynamicRoute:RestoreStop(stopId)
	local dr = self:GetDB()
	if not stopId then return false end
	dr.skippedIds[stopId] = nil
	self:SyncFromSources("restore", false)
	return true
end

function PluribusHiveDynamicRoute:RestoreAllSkipped()
	local dr = self:GetDB()
	local prevSeq = self._publishSeq or 0
	dr.skippedIds = {}
	self:SyncFromSources("restore_all", false)
	if (self._publishSeq or 0) == prevSeq then
		self:PublishChanged()
	end
end

function PluribusHiveDynamicRoute:FocusStop(stopId)
	local dr = self:GetDB()
	if not stopId then return false end
	dr.skippedIds[stopId] = nil
	dr.activeStopId = stopId
	self:NavigateToActiveStop(false)
	self:PublishChanged()
	return true
end

function PluribusHiveDynamicRoute:SetAutoSync(enabled)
	local dr = self:GetDB()
	dr.autoSync = enabled == true
	if dr.autoSync and (dr.includeQuests or dr.includeTodos) then
		self:SyncFromSources("autosync_toggled", true)
	else
		self:PublishChanged()
	end
end

function PluribusHiveDynamicRoute:ClearRoute()
	local dr = self:GetDB()
	dr.includeQuests = false
	dr.includeTodos = false
	dr.stops = {}
	dr.manualStops = {}
	dr.skippedIds = {}
	dr.activeStopId = nil
	local nav = _G.PluribusNavigationUI
	if nav and nav.activeWaypoint and nav.activeWaypoint._fromDynamicRoute then
		nav:ClearWaypoint()
	end
	self:PublishChanged()
end

function PluribusHiveDynamicRoute:ScheduleAutoSync(reason)
	local dr = self:GetDB()
	if not dr.autoSync then return end
	if not dr.includeQuests and not dr.includeTodos then return end
	if self._syncPending then return end
	self._syncPending = true
	local run = function()
		PluribusHiveDynamicRoute._syncPending = false
		PluribusHiveDynamicRoute:SyncFromSources(reason or "auto", true)
	end
	if C_Timer and C_Timer.After then
		C_Timer.After(0.35, run)
	else
		run()
	end
end

-- ============================================================================
-- RIGHT-CLICK ON QUESTS TO NAVIGATE (QuestLog, QuestWatch & ObjectiveTracker)
-- ============================================================================
function PluribusHiveDynamicRoute:NavigateToQuest(questID, questTitle, fallbackZone, isComplete)
	local nav = _G.PluribusNavigationUI
	if not nav or not nav.SetWaypoint then return false end
	local qid = tonumber(questID) or 0
	local title = tostring(questTitle or ("Quest #" .. tostring(qid)))
	local curZone = CanonicalZone((GetRealZoneText and GetRealZoneText()) or "Azeroth")
	local z, x, y, mapID = LookupQuestCoords(qid, title, (fallbackZone and fallbackZone ~= "") and fallbackZone or curZone, isComplete == true)
	local prefix = (isComplete == true) and "[Abgabe] " or "[Quest] "
	nav:SetWaypoint(prefix .. title, z, x, y, mapID or 0)
	return true
end

function PluribusHiveDynamicRoute:AddQuestToDynamicRoute(questID, questTitle, fallbackZone, isComplete)
	local qid = tonumber(questID) or 0
	local title = tostring(questTitle or ("Quest #" .. tostring(qid)))
	local dr = self:GetDB()
	local stableId = (qid > 0) and ("quest:" .. tostring(qid)) or ("questname:" .. title:lower())
	dr.skippedIds[stableId] = nil

	if not dr.includeQuests then
		local curZone = CanonicalZone((GetRealZoneText and GetRealZoneText()) or "Azeroth")
		local z, x, y, mapID = LookupQuestCoords(qid, title, (fallbackZone and fallbackZone ~= "") and fallbackZone or curZone, isComplete == true)
		local exists = false
		for _, ms in ipairs(dr.manualStops or {}) do
			if ms.id == stableId then exists = true; break end
		end
		if not exists then
			table.insert(dr.manualStops, {
				id = stableId,
				kind = "quest",
				questID = qid,
				title = title,
				detail = (isComplete and "Abgabebereit · " or "") .. tostring(z),
				zone = z,
				x = x,
				y = y,
				mapID = mapID or 0,
				isTurnIn = isComplete == true,
			})
		end
	end
	dr.activeStopId = stableId
	self:SyncFromSources("quest_right_click", false)
	return true
end

function PluribusHiveDynamicRoute:ShowQuestNavContextMenu(anchorFrame, questInfo)
	if not questInfo or not questInfo.title then return end
	local UI = _G.PluribusUIFramework
	if not UI then
		self:NavigateToQuest(questInfo.questID, questInfo.title, questInfo.zone, questInfo.isComplete)
		return
	end

	if not self.questNavMenu then
		local menu = CreateFrame("Frame", "PluribusQuestNavContextMenu", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
		menu:SetFrameStrata("FULLSCREEN_DIALOG")
		menu:SetFrameLevel(125)
		menu:SetClampedToScreen(true)
		menu:EnableMouse(true)
		local p = UI.palette
		UI:ApplyBackdrop(menu, p.bg[1], p.bg[2], p.bg[3], 0.96, p.border[1], p.border[2], p.border[3], 0.95)
		menu:Hide()
		if _G.UISpecialFrames then
			table.insert(_G.UISpecialFrames, "PluribusQuestNavContextMenu")
		end
		self.questNavMenu = menu
	end

	local menu = self.questNavMenu
	UI:ClearContainer(menu)

	local qRef = questInfo
	local items = {
		{
			label = "Mit Pluribus navigieren",
			r = 0.29, g = 0.87, b = 0.50,
			fn = function()
				PluribusHiveDynamicRoute:NavigateToQuest(qRef.questID, qRef.title, qRef.zone, qRef.isComplete)
			end,
		},
		{
			label = "Zur Dynamischen Route hinzufügen",
			r = 0.22, g = 0.74, b = 0.97,
			fn = function()
				PluribusHiveDynamicRoute:AddQuestToDynamicRoute(qRef.questID, qRef.title, qRef.zone, qRef.isComplete)
			end,
		},
		{
			label = "Schließen",
			r = 0.72, g = 0.78, b = 0.86,
			fn = function() end,
		},
	}

	local mw = 224
	local rowH = 22
	local pad = 6
	menu:SetSize(mw, pad * 2 + 18 + #items * rowH)

	local shortTitle = tostring(qRef.title):sub(1, 28)
	local hdr = UI:CreateLabel(menu, "|cfffbbf24" .. shortTitle .. "|r", 0.98, 0.78, 0.24, "GameFontNormalSmall")
	hdr:SetPoint("TOPLEFT", menu, "TOPLEFT", 10, -pad)

	local y = -(pad + 18)
	for _, it in ipairs(items) do
		local btn = CreateFrame("Button", nil, menu)
		btn:SetSize(mw - 10, rowH)
		btn:SetPoint("TOPLEFT", menu, "TOPLEFT", 5, y)
		local hl = btn:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		if hl.SetColorTexture then hl:SetColorTexture(0.22, 0.74, 0.97, 0.22) end
		local txt = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		txt:SetPoint("LEFT", btn, "LEFT", 6, 0)
		txt:SetJustifyH("LEFT")
		txt:SetText(it.label)
		if it.r then txt:SetTextColor(it.r, it.g, it.b, 1) end
		local fn = it.fn
		btn:SetScript("OnClick", function()
			menu:Hide()
			if fn then fn() end
		end)
		y = y - rowH
	end

	local cx, cy = GetCursorPosition and GetCursorPosition()
	local scale = (UIParent and UIParent:GetEffectiveScale()) or 1
	menu:ClearAllPoints()
	if cx and cy then
		menu:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", (cx / scale) + 4, (cy / scale) - 4)
	elseif anchorFrame then
		menu:SetPoint("TOPLEFT", anchorFrame, "TOPRIGHT", 4, 0)
	else
		menu:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
	end
	menu:Show()
end

local function ResolveQuestInfoByLogIndex(questIdx)
	if not questIdx or questIdx <= 0 then return nil end
	if not _G.PluribusUtils or not _G.PluribusUtils.GetQuestLogEntry then return nil end
	local title, level, isHeader, questID, isComplete = _G.PluribusUtils:GetQuestLogEntry(questIdx)
	if not title or isHeader then return nil end

	-- Find nearest preceding zone header in the Quest Log
	local headerZone = CanonicalZone((GetRealZoneText and GetRealZoneText()) or "Azeroth")
	for i = questIdx - 1, 1, -1 do
		local hTitle, _, hIsHeader = _G.PluribusUtils:GetQuestLogEntry(i)
		if hIsHeader and hTitle then
			headerZone = CanonicalZone(hTitle)
			break
		end
	end
	return {
		questID = tonumber(questID) or 0,
		title = title,
		level = tonumber(level) or 0,
		zone = headerZone,
		isComplete = (isComplete == true or isComplete == 1),
	}
end

local hookedQuestButtons = setmetatable({}, { __mode = "k" })

function PluribusHiveDynamicRoute:HookQuestRightClickNavigation()
	local inCombat = (InCombatLockdown and InCombatLockdown()) == true

	local function HandleQuestRightClick(btnFrame, questInfo)
		if not questInfo then return end
		if IsShiftKeyDown and IsShiftKeyDown() then
			PluribusHiveDynamicRoute:NavigateToQuest(questInfo.questID, questInfo.title, questInfo.zone, questInfo.isComplete)
		else
			PluribusHiveDynamicRoute:ShowQuestNavContextMenu(btnFrame, questInfo)
		end
	end

	-- 1. Classic / Warcraft Forever QuestLogTitleButton1..25
	for i = 1, 25 do
		local btn = _G["QuestLogTitleButton" .. i]
		if btn and not hookedQuestButtons[btn] then
			hookedQuestButtons[btn] = true
			if not inCombat and btn.RegisterForClicks then
				pcall(btn.RegisterForClicks, btn, "LeftButtonUp", "RightButtonUp")
			end
			if btn.HookScript then
				pcall(btn.HookScript, btn, "OnClick", function(selfBtn, mouseBtn)
					if mouseBtn ~= "RightButton" then return end
					local offset = 0
					if FauxScrollFrame_GetOffset and _G.QuestLogListScrollFrame then
						offset = FauxScrollFrame_GetOffset(_G.QuestLogListScrollFrame) or 0
					end
					local qIdx = (selfBtn.GetID and selfBtn:GetID() or i) + offset
					local qInfo = ResolveQuestInfoByLogIndex(qIdx)
					HandleQuestRightClick(selfBtn, qInfo)
				end)
			end
		end
	end

	-- 2. Modern Classic QuestLogEx / QuestMapLogTitleButton fallback if present
	if hooksecurefunc and _G.QuestLogTitleButton_OnClick and not self._questTitleFnHooked then
		self._questTitleFnHooked = true
		pcall(hooksecurefunc, "QuestLogTitleButton_OnClick", function(selfBtn, mouseBtn)
			if mouseBtn ~= "RightButton" or not selfBtn then return end
			if hookedQuestButtons[selfBtn] then return end
			local offset = (FauxScrollFrame_GetOffset and _G.QuestLogListScrollFrame) and (FauxScrollFrame_GetOffset(_G.QuestLogListScrollFrame) or 0) or 0
			local qIdx = (selfBtn.GetID and selfBtn:GetID() or 0) + offset
			local qInfo = ResolveQuestInfoByLogIndex(qIdx)
			HandleQuestRightClick(selfBtn, qInfo)
		end)
	end

	-- 3. Classic QuestWatchFrame / QuestWatchLine1..30 (right-click tracked quest text to navigate!)
	if _G.QuestWatchFrame and not self._questWatchHooked then
		self._questWatchHooked = true
		if _G.QuestWatchFrame.HookScript then
			pcall(_G.QuestWatchFrame.HookScript, _G.QuestWatchFrame, "OnMouseUp", function(selfWatch, mouseBtn)
				if mouseBtn ~= "RightButton" then return end
				local numWatches = (GetNumQuestWatches and GetNumQuestWatches()) or 0
				if numWatches <= 0 then return end
				local _, cy = GetCursorPosition and GetCursorPosition()
				local scale = (selfWatch.GetEffectiveScale and selfWatch:GetEffectiveScale()) or 1
				local cursorY = cy and (cy / scale) or nil
				local bestWatchIdx = 1
				local bestDelta = 999999
				for wi = 1, 30 do
					local line = _G["QuestWatchLine" .. wi]
					if line and line:IsShown() and cursorY and line.GetTop and line.GetBottom then
						local mid = ((line:GetTop() or 0) + (line:GetBottom() or 0)) * 0.5
						local d = math.abs(cursorY - mid)
						if d < bestDelta then
							bestDelta = d
							local text = line.GetText and line:GetText() or ""
							-- Match quest watch index by title substring
							for k = 1, numWatches do
								local qLogIdx = GetQuestIndexForWatch and GetQuestIndexForWatch(k)
								local qi = qLogIdx and ResolveQuestInfoByLogIndex(qLogIdx)
								if qi and text ~= "" and text:find(qi.title, 1, true) then
									bestWatchIdx = k
									break
								end
							end
						end
					end
				end
				local qLogIdx = GetQuestIndexForWatch and GetQuestIndexForWatch(bestWatchIdx)
				local qInfo = qLogIdx and ResolveQuestInfoByLogIndex(qLogIdx)
				HandleQuestRightClick(selfWatch, qInfo)
			end)
		end
	end

	-- 4. Modern ObjectiveTracker dropdown hook (adds "Mit Pluribus navigieren" cleanly if UIDropDownMenu is used)
	if hooksecurefunc and _G.QuestObjectiveTracker_OnOpenDropDown and not self._objTrackerDropHooked then
		self._objTrackerDropHooked = true
		pcall(hooksecurefunc, "QuestObjectiveTracker_OnOpenDropDown", function(selfDrop)
			if not UIDropDownMenu_CreateInfo or not UIDropDownMenu_AddButton then return end
			local block = selfDrop and selfDrop.activeFrame
			local qid = block and block.id
			if not qid then return end
			local qTitle = (C_QuestLog and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(qid)) or ("Quest #" .. tostring(qid))
			local info = UIDropDownMenu_CreateInfo()
			info.text = "|cff38bdf8Mit Pluribus navigieren|r"
			info.notCheckable = 1
			info.func = function()
				PluribusHiveDynamicRoute:NavigateToQuest(qid, qTitle, nil, false)
			end
			UIDropDownMenu_AddButton(info, _G.UIDROPDOWN_MENU_LEVEL)
		end)
	end

	-- 5. Re-hook QuestLog buttons when QuestLogFrame is opened
	if _G.QuestLogFrame and _G.QuestLogFrame.HookScript and not self._questLogShowHooked then
		self._questLogShowHooked = true
		pcall(_G.QuestLogFrame.HookScript, _G.QuestLogFrame, "OnShow", function()
			PluribusHiveDynamicRoute:HookQuestRightClickNavigation()
		end)
	end
end

function PluribusHiveDynamicRoute:Initialize()
	if self.initialized then return end
	self.initialized = true
	self:GetDB()
	self:HookQuestRightClickNavigation()

	if _G.PluribusMessaging and _G.PluribusMessaging.Subscribe then
		_G.PluribusMessaging:Subscribe("HIVE_TODO_CHANGED", function()
			PluribusHiveDynamicRoute:ScheduleAutoSync("todo_changed")
		end)
	end

	local f = CreateFrame("Frame")
	for _, ev in ipairs({
		"PLAYER_ENTERING_WORLD",
		"QUEST_LOG_UPDATE",
		"QUEST_ACCEPTED",
		"QUEST_REMOVED",
		"QUEST_WATCH_UPDATE",
		"QUEST_TURNED_IN",
		"BAG_UPDATE_DELAYED",
		"ZONE_CHANGED_NEW_AREA",
	}) do
		pcall(f.RegisterEvent, f, ev)
	end
	f:SetScript("OnEvent", function(_, ev)
		if ev == "PLAYER_ENTERING_WORLD" then
			PluribusHiveDynamicRoute:HookQuestRightClickNavigation()
			local dr = PluribusHiveDynamicRoute:GetDB()
			if dr.autoSync and (dr.includeQuests or dr.includeTodos) then
				PluribusHiveDynamicRoute:ScheduleAutoSync("login")
			end
		else
			if ev == "QUEST_LOG_UPDATE" then
				if not PluribusHiveDynamicRoute._qlHookPending then
					PluribusHiveDynamicRoute._qlHookPending = true
					if C_Timer and C_Timer.After then
						C_Timer.After(0.3, function()
							PluribusHiveDynamicRoute._qlHookPending = false
							PluribusHiveDynamicRoute:HookQuestRightClickNavigation()
						end)
					else
						PluribusHiveDynamicRoute._qlHookPending = false
						PluribusHiveDynamicRoute:HookQuestRightClickNavigation()
					end
				end
			end
			local dr = PluribusHiveDynamicRoute:GetDB()
			if dr.autoSync and (dr.includeQuests or dr.includeTodos or (PluribusHiveDynamicRoute.activeStops and #PluribusHiveDynamicRoute.activeStops > 0)) then
				PluribusHiveDynamicRoute:ScheduleAutoSync(ev)
			end
		end
	end)
end

return PluribusHiveDynamicRoute
