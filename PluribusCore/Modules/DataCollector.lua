-- Data Collector Module
-- Gathers game data (quests, mobs, drops, gather nodes) and queues for sharing

local DataCollector = {
	collectingEnabled = true,
	batchSize = 50,
	maxQueueSize = 500,
	
	queues = {
		questData = {},
		mobData = {},
		dropData = {},
		gatherNodeData = {},
	},
	
	database = {
		seenQuests = {}, -- {questId = timestamp}
		seenMobs = {}, -- {mobId = {name, level, timestamp}}
		seenDrops = {}, -- {itemId = {mobId, dropRate, timestamp}}
		seenNodes = {}, -- {nodeId = {type, coords, timestamp}}
	},
	
	config = {
		collectQuestData = true,
		collectMobData = true,
		collectDropData = true,
		collectGatherNodes = true,
		shareDuringCombat = false,
		minShareInterval = 5, -- seconds
		lastShareTime = 0,
	},
}

_G.PluribusDataCollector = DataCollector

local function SafeNow()
	return (GetServerTime and GetServerTime()) or (time and time()) or 0
end

local function SafeIsSecret(val)
	if val == nil then return false end
	if PluribusUtils and PluribusUtils.IsSecret then
		return PluribusUtils:IsSecret(val)
	end
	if type(_G.issecretvalue) == "function" and _G.issecretvalue(val) == true then return true end
	return false
end

local function SafeStr(val)
	if val == nil or SafeIsSecret(val) then return nil end
	return tostring(val)
end

-- Initialize data collector
function DataCollector:Initialize()
	if self.initialized then return end
	self.initialized = true
	if PluribusUtils and PluribusUtils.Info then
		PluribusUtils:Info("Data collector initialized", "Core")
	end

	local frame = CreateFrame("Frame")
	for _, ev in ipairs({
		"QUEST_ACCEPTED",
		"QUEST_COMPLETE",
		"QUEST_TURN_IN",
		"PLAYER_TARGET_CHANGED",
		"LOOT_OPENED",
		"ZONE_CHANGED_NEW_AREA",
	}) do
		pcall(frame.RegisterEvent, frame, ev)
	end

	frame:SetScript("OnEvent", function(_, event, ...)
		if not DataCollector.collectingEnabled then
			return
		end
		local a1, a2 = ...
		pcall(function()
			if event == "QUEST_ACCEPTED" then
				DataCollector:OnQuestAccepted(a1, a2)
			elseif event == "QUEST_COMPLETE" then
				DataCollector:OnQuestComplete(a1)
			elseif event == "QUEST_TURN_IN" then
				DataCollector:OnQuestTurnIn(a1)
			elseif event == "PLAYER_TARGET_CHANGED" then
				if DataCollector.config.collectMobData and UnitExists and UnitExists("target") and (not UnitIsPlayer or not UnitIsPlayer("target")) then
					local guid = UnitGUID and UnitGUID("target")
					local name = UnitName and SafeStr(UnitName("target"))
					local level = UnitLevel and UnitLevel("target")
					if guid and name and not SafeIsSecret(guid) and type(guid) == "string" and strsplit then
						local npcId = tonumber((select(6, strsplit("-", guid))))
						if npcId and not DataCollector.database.seenMobs[npcId] then
							local safeLevel = (not SafeIsSecret(level) and tonumber(level)) or 0
							local zone = (GetZoneText and SafeStr(GetZoneText())) or ""
							local now = SafeNow()
							DataCollector.database.seenMobs[npcId] = {
								name = name,
								level = safeLevel,
								zone = zone,
								timestamp = now,
							}
							table.insert(DataCollector.queues.mobData, {
								id = npcId,
								name = name,
								level = safeLevel,
								zone = zone,
								timestamp = now,
							})
							DataCollector:CheckQueueSize()
						end
					end
				end
			elseif event == "LOOT_OPENED" then
				DataCollector:OnLootOpened()
			elseif event == "ZONE_CHANGED_NEW_AREA" then
				DataCollector:OnZoneChanged()
			end
		end)
	end)
	self._eventFrame = frame

	-- Enable periodic sharing
	if C_Timer and C_Timer.NewTicker then
		C_Timer.NewTicker(10, function()
			pcall(function()
				if DataCollector:ShouldShare() then
					DataCollector:ShareBatch()
				end
			end)
		end)
	end
end

-- Check if we should share data
function DataCollector:ShouldShare()
	-- Don't share during combat
	if self.config.shareDuringCombat == false and UnitAffectingCombat and UnitAffectingCombat("player") then
		return false
	end

	-- Check share interval
	local nowT = (GetTime and GetTime()) or 0
	local timeSinceShare = nowT - (self.config.lastShareTime or 0)
	if timeSinceShare < self.config.minShareInterval then
		return false
	end

	-- Check if we have data to share
	local totalQueued = #self.queues.questData + #self.queues.mobData +
	                   #self.queues.dropData + #self.queues.gatherNodeData

	return totalQueued > 0
end

-- Share a batch of data
function DataCollector:ShareBatch()
	local batch = {
		quests = {},
		mobs = {},
		drops = {},
		nodes = {},
		source = (UnitName and SafeStr(UnitName("player"))) or "",
		realm = (GetRealmName and SafeStr(GetRealmName())) or "",
		guildName = (GetGuildInfo and SafeStr(GetGuildInfo("player"))) or nil,
		timestamp = SafeNow(),
	}

	-- Gather quest data
	for i = 1, math.min(self.batchSize, #self.queues.questData) do
		table.insert(batch.quests, self.queues.questData[i])
	end
	for i = 1, #batch.quests do
		table.remove(self.queues.questData, 1)
	end

	-- Gather mob data
	for i = 1, math.min(self.batchSize, #self.queues.mobData) do
		table.insert(batch.mobs, self.queues.mobData[i])
	end
	for i = 1, #batch.mobs do
		table.remove(self.queues.mobData, 1)
	end

	-- Gather drop data
	for i = 1, math.min(self.batchSize, #self.queues.dropData) do
		table.insert(batch.drops, self.queues.dropData[i])
	end
	for i = 1, #batch.drops do
		table.remove(self.queues.dropData, 1)
	end

	-- Gather node data
	for i = 1, math.min(self.batchSize, #self.queues.gatherNodeData) do
		table.insert(batch.nodes, self.queues.gatherNodeData[i])
	end
	for i = 1, #batch.nodes do
		table.remove(self.queues.gatherNodeData, 1)
	end

	-- Only send if we have data
	if #batch.quests > 0 or #batch.mobs > 0 or #batch.drops > 0 or #batch.nodes > 0 then
		if PluribusMessaging and PluribusMessaging.Publish then
			PluribusMessaging:Publish("share_data", batch)
		end
		self.config.lastShareTime = (GetTime and GetTime()) or 0
	end
end

-- Quest accepted (supports both Classic (questLogIndex, questId) and Retail (questId) signatures)
function DataCollector:OnQuestAccepted(arg1, arg2)
	if not self.config.collectQuestData then
		return
	end
	local questLogIndex, questId
	if arg2 ~= nil and not SafeIsSecret(arg2) and tonumber(arg2) then
		questLogIndex = tonumber(arg1)
		questId = tonumber(arg2)
	elseif arg1 ~= nil and not SafeIsSecret(arg1) and tonumber(arg1) then
		questId = tonumber(arg1)
	end
	if not questId or questId <= 0 then return end

	local questName, questLevel
	if PluribusUtils and PluribusUtils.GetQuestLogEntry and questLogIndex then
		local t, lv = PluribusUtils:GetQuestLogEntry(questLogIndex)
		questName = SafeStr(t)
		questLevel = tonumber(lv) or 0
	end
	if (not questName or questName == "") and PluribusUtils and PluribusUtils.GetQuestTitleByID then
		questName = SafeStr(PluribusUtils:GetQuestTitleByID(questId))
	end
	questName = questName or ("Quest #" .. tostring(questId))
	questLevel = questLevel or 0

	local px, py, mapID = 0, 0, nil
	if PluribusUtils and PluribusUtils.GetUnitMapPosition then
		px, py, mapID = PluribusUtils:GetUnitMapPosition("player")
	end

	local questData = {
		id = questId,
		name = questName,
		level = questLevel,
		zone = (GetZoneText and SafeStr(GetZoneText())) or "",
		startLocation = { mapID = mapID, x = px or 0, y = py or 0 },
		timestamp = SafeNow(),
	}

	table.insert(self.queues.questData, questData)
	self:CheckQueueSize()

	self.database.seenQuests[questId] = SafeNow()
end

-- Quest completed
function DataCollector:OnQuestComplete(questId)
	if PluribusMessaging and PluribusMessaging.Publish then
		PluribusMessaging:Publish("quest_completed", questId)
	end
end

-- Quest turned in
function DataCollector:OnQuestTurnIn(questId)
	-- Could track quest reward data
end

-- Combat log event - track mobs and drops
function DataCollector:OnCombatLogEvent(timestamp, subevent, hideCaster, casterGUID, casterName, casterFlags, casterRaidFlags, targetGUID, targetName, targetFlags, targetRaidFlags, spellId, spellName, ...)
	if subevent ~= "UNIT_DIED" then
		return
	end
	if not targetFlags or not bit or not bit.band or not COMBATLOG_OBJECT_TYPE_NPC then
		return
	end
	if bit.band(targetFlags, COMBATLOG_OBJECT_TYPE_NPC) == 0 then
		return
	end
	if not self.config.collectMobData then
		return
	end
	if type(targetGUID) ~= "string" or SafeIsSecret(targetGUID) then
		return
	end

	-- Extract mob info from GUID
	local mobId = strsplit and tonumber((select(6, strsplit("-", targetGUID)))) or nil
	if not mobId then
		return
	end
	local safeName = SafeStr(targetName) or ("NPC #" .. tostring(mobId))

	-- Store mob data
	if not self.database.seenMobs[mobId] then
		self.database.seenMobs[mobId] = {
			name = safeName,
			level = 0,
			type = "humanoid",
			zone = (GetZoneText and SafeStr(GetZoneText())) or "",
			timestamp = SafeNow(),
		}

		local mobData = {
			id = mobId,
			name = safeName,
			level = self.database.seenMobs[mobId].level,
			zone = self.database.seenMobs[mobId].zone,
			timestamp = SafeNow(),
		}

		table.insert(self.queues.mobData, mobData)
		self:CheckQueueSize()
	end
end

-- Loot opened - track drops
function DataCollector:OnLootOpened()
	if not self.config.collectDropData or not GetNumLootItems or not GetLootSlotLink then
		return
	end

	local okN, rawLoot = pcall(GetNumLootItems)
	local numLoot = (okN and not SafeIsSecret(rawLoot) and tonumber(rawLoot)) or 0
	for i = 1, numLoot do
		local okL, itemLink = pcall(GetLootSlotLink, i)
		if okL and itemLink and not SafeIsSecret(itemLink) and type(itemLink) == "string" then
			local itemId = tonumber(string.match(itemLink, "item:(%d+)"))
			if itemId then
				if not self.database.seenDrops[itemId] then
					local itemName, _, itemRarity
					if PluribusUtils and PluribusUtils.GetItemInfo then
						itemName, _, itemRarity = PluribusUtils:GetItemInfo(itemId)
					elseif GetItemInfo then
						itemName, _, itemRarity = GetItemInfo(itemId)
					end
					self.database.seenDrops[itemId] = {
						name = SafeStr(itemName) or ("Item #" .. tostring(itemId)),
						rarity = tonumber(itemRarity) or 1,
						timestamp = SafeNow(),
					}

					local dropData = {
						itemId = itemId,
						itemName = self.database.seenDrops[itemId].name,
						rarity = self.database.seenDrops[itemId].rarity,
						zone = (GetZoneText and SafeStr(GetZoneText())) or "",
						timestamp = SafeNow(),
					}

					table.insert(self.queues.dropData, dropData)
					self:CheckQueueSize()
				end
			end
		end
	end
end

-- Zone changed - check for gather nodes nearby
function DataCollector:OnZoneChanged()
	if not self.config.collectGatherNodes then
		return
	end
end

-- Check queue size and prevent overflow
function DataCollector:CheckQueueSize()
	local qList = {
		self.queues.questData,
		self.queues.mobData,
		self.queues.dropData,
		self.queues.gatherNodeData,
	}
	local totalQueued = #qList[1] + #qList[2] + #qList[3] + #qList[4]
	if totalQueued <= self.maxQueueSize then
		return
	end

	if self:ShouldShare() then
		self:ShareBatch()
		totalQueued = #qList[1] + #qList[2] + #qList[3] + #qList[4]
	end

	-- If still above maxQueueSize (combat lockdown or share throttle active), trim oldest entries from largest queue(s)
	local excess = totalQueued - self.maxQueueSize
	while excess > 0 do
		local largest = nil
		local maxLen = 0
		for i = 1, #qList do
			local len = #qList[i]
			if len > maxLen then
				maxLen = len
				largest = qList[i]
			end
		end
		if not largest or maxLen == 0 then
			break
		end
		table.remove(largest, 1)
		excess = excess - 1
	end
end

-- Get database statistics
function DataCollector:GetStats()
	local sizeFn = function(t)
		if PluribusUtils and PluribusUtils.TableSize then return PluribusUtils:TableSize(t) end
		local n = 0; if type(t) == "table" then for _ in pairs(t) do n = n + 1 end end; return n
	end
	return {
		questsTracked = sizeFn(self.database.seenQuests),
		mobsTracked = sizeFn(self.database.seenMobs),
		dropsTracked = sizeFn(self.database.seenDrops),
		nodesTracked = sizeFn(self.database.seenNodes),
		questsQueued = #self.queues.questData,
		mobsQueued = #self.queues.mobData,
		dropsQueued = #self.queues.dropData,
		nodesQueued = #self.queues.gatherNodeData,
	}
end

-- Display collection statistics
function DataCollector:DisplayStats()
	local stats = self:GetStats()

	print("|cffffd700=== DATA COLLECTION STATS ===|r")
	print("Quests Tracked: " .. stats.questsTracked .. " (" .. stats.questsQueued .. " queued)")
	print("Mobs Tracked: " .. stats.mobsTracked .. " (" .. stats.mobsQueued .. " queued)")
	print("Drops Tracked: " .. stats.dropsTracked .. " (" .. stats.dropsQueued .. " queued)")
	print("Nodes Tracked: " .. stats.nodesTracked .. " (" .. stats.nodesQueued .. " queued)")
	print("Collecting: " .. (self.collectingEnabled and "YES" or "NO"))
end

-- Toggle collection
function DataCollector:SetEnabled(enabled)
	self.collectingEnabled = enabled
	if PluribusUtils and PluribusUtils.Info then
		PluribusUtils:Info("Data collection " .. (enabled and "enabled" or "disabled"), "Core")
	end
end

return DataCollector
