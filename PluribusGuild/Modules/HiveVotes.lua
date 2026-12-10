-- PluribusHive Swarm Decisions (Weighted Guild Voting System)
-- Configurable per-rank vote weights & poll-creation permissions, P2P synced over PLBHIVE.
-- Supports both Weighted Single-Choice (all rank votes behind one option) and Split Vote Allocation
-- (distribute your rank's vote budget across options), plus optional 1-vote-per-main (via GRM alt links),
-- timed/manual closing, rank-verified anti-spoof comms, and Guild Chat announcements.

PluribusHiveVotes = PluribusHiveVotes or {
	initialized = false,
	selectedPollId = nil,
	subView = "polls", -- "polls" | "create" | "rules"
	_pollSeq = 0,
	_lastSyncReqAt = 0,
	_lastSyncReplyAt = 0,
	_expiryCheckAccum = 0,
	_draft = nil,
}
_G.PluribusHiveVotes = PluribusHiveVotes

local MAX_RANKS = 10           -- WoW Classic guild rank indices 0..9
local MAX_RANK_VOTES = 25      -- Sane upper bound per rank
local MAX_POLL_OPTIONS = 6
local MIN_POLL_OPTIONS = 2
local MAX_STORED_POLLS = 30
local MAX_TITLE_LEN = 80
local MAX_DESC_LEN = 140
local MAX_OPT_LEN = 48

-- ============================================================================
-- WIRE ESCAPING & SAFE STRING HELPERS (Lua 5.1)
-- ============================================================================

local function Trim(s)
	if s == nil then return "" end
	return tostring(s):match("^%s*(.-)%s*$") or ""
end

local function EscapeWire(str)
	if str == nil then return "" end
	local s = tostring(str)
	s = s:gsub("%%", "%%25")
	s = s:gsub("|", "%%7C")
	s = s:gsub(";", "%%3B")
	s = s:gsub(",", "%%2C")
	s = s:gsub("=", "%%3D")
	s = s:gsub(":", "%%3A")
	s = s:gsub("[%z\001-\031]", " ")
	return s
end

local function UnescapeWire(str)
	if str == nil then return "" end
	local s = tostring(str)
	s = s:gsub("%%(%x%x)", function(hex)
		local b = tonumber(hex, 16)
		if b and b >= 32 and b <= 126 then
			return string.char(b)
		end
		return " "
	end)
	return s
end

local function SplitSimple(str, sep)
	local out = {}
	if type(str) ~= "string" then return out end
	local start = 1
	while true do
		local pos = str:find(sep, start, true)
		if not pos then
			table.insert(out, str:sub(start))
			break
		end
		table.insert(out, str:sub(start, pos - 1))
		start = pos + #sep
	end
	return out
end

local function NormPlayerName(name)
	if _G.PluribusHive and _G.PluribusHive.NormalizeName then
		return _G.PluribusHive:NormalizeName(name)
	end
	return Trim(tostring(name or ""):gsub("%-.+$", ""))
end

local function CanonKey(name)
	if _G.PluribusHive and _G.PluribusHive.CanonicalKey then
		return _G.PluribusHive:CanonicalKey(name)
	end
	return NormPlayerName(name):lower()
end

local function GetMyName()
	if _G.PluribusHive and _G.PluribusHive.GetPlayerShortName then
		return _G.PluribusHive:GetPlayerShortName()
	end
	return NormPlayerName(UnitName and UnitName("player") or "Player")
end

local function FormatDurationShort(sec)
	sec = math.max(0, math.floor(tonumber(sec) or 0))
	if sec <= 0 then return "Ended" end
	if sec < 60 then return string.format("%ds", sec) end
	if sec < 3600 then return string.format("%dm", math.floor(sec / 60)) end
	if sec < 86400 then
		local h = math.floor(sec / 3600)
		local m = math.floor((sec % 3600) / 60)
		return m > 0 and string.format("%dh %dm", h, m) or string.format("%dh", h)
	end
	local d = math.floor(sec / 86400)
	local h = math.floor((sec % 86400) / 3600)
	return h > 0 and string.format("%dd %dh", d, h) or string.format("%dd", d)
end

-- ============================================================================
-- GUILD CONTEXT, RANK DISCOVERY & STORAGE
-- ============================================================================

function PluribusHiveVotes:GetGuildKey()
	local realm = (_G.PluribusHive and _G.PluribusHive.GetRealmKey and _G.PluribusHive:GetRealmKey())
		or (GetRealmName and GetRealmName())
		or "DefaultRealm"
	local gName = nil
	if IsInGuild and IsInGuild() and GetGuildInfo then
		local ok, gn = pcall(GetGuildInfo, "player")
		if ok and gn and gn ~= "" then gName = gn end
	elseif GetGuildInfo then
		local ok, gn = pcall(GetGuildInfo, "player")
		if ok and gn and gn ~= "" then gName = gn end
	end
	return tostring(realm) .. "::" .. tostring(gName or "__NOGUILD__")
end

local function DefaultRuleForRank(rankIndex)
	local idx = math.max(0, math.min(MAX_RANKS - 1, math.floor(tonumber(rankIndex) or 0)))
	if idx == 0 then
		return { votes = 3, canCreate = true }
	elseif idx == 1 then
		return { votes = 2, canCreate = true }
	end
	return { votes = 1, canCreate = false }
end

function PluribusHiveVotes:BuildDefaultPolicy()
	local ranks = {}
	for r = 0, MAX_RANKS - 1 do
		ranks[r] = DefaultRuleForRank(r)
	end
	return {
		version = 1,
		updatedAt = 0,
		updatedBy = "",
		officersCanConfig = true,
		oneVotePerMain = true,
		ranks = ranks,
	}
end

function PluribusHiveVotes:GetGuildDB()
	local hiveDB
	if _G.PluribusHive and _G.PluribusHive.GetDB then
		hiveDB = _G.PluribusHive:GetDB()
	else
		_G.PluribusCoreDB = _G.PluribusCoreDB or {}
		_G.PluribusCoreDB.hive = _G.PluribusCoreDB.hive or {}
		hiveDB = _G.PluribusCoreDB.hive
	end
	hiveDB.votes = hiveDB.votes or {}
	local gKey = self:GetGuildKey()
	local store = hiveDB.votes[gKey]
	if type(store) ~= "table" then
		store = {
			policy = self:BuildDefaultPolicy(),
			polls = {},
			deletedIds = {},
		}
		hiveDB.votes[gKey] = store
	end
	if type(store.policy) ~= "table" then
		store.policy = self:BuildDefaultPolicy()
	end
	if type(store.policy.ranks) ~= "table" then
		store.policy.ranks = self:BuildDefaultPolicy().ranks
	end
	for r = 0, MAX_RANKS - 1 do
		if type(store.policy.ranks[r]) ~= "table" then
			store.policy.ranks[r] = DefaultRuleForRank(r)
		end
	end
	if store.policy.officersCanConfig == nil then store.policy.officersCanConfig = true end
	if store.policy.oneVotePerMain == nil then store.policy.oneVotePerMain = true end
	store.polls = store.polls or {}
	store.deletedIds = store.deletedIds or {}
	return store
end

function PluribusHiveVotes:GetPolicy()
	return self:GetGuildDB().policy
end

-- Discover real WoW Classic guild ranks (0-based rankIndex -> rankName)
function PluribusHiveVotes:GetGuildRanks()
	local nameByIndex = {}
	local maxIdx = -1

	if GuildControlGetNumRanks and GuildControlGetRankName then
		local okNum, numRanks = pcall(GuildControlGetNumRanks)
		if okNum and type(numRanks) == "number" and numRanks > 0 then
			local limit = math.min(MAX_RANKS, math.floor(numRanks))
			for i = 1, limit do
				local okName, rName = pcall(GuildControlGetRankName, i)
				local idx = i - 1
				if okName and type(rName) == "string" and rName ~= "" then
					nameByIndex[idx] = rName
				else
					nameByIndex[idx] = (idx == 0 and "Guild Master") or (idx == 1 and "Officer") or ("Rank " .. tostring(idx + 1))
				end
				if idx > maxIdx then maxIdx = idx end
			end
		end
	end

	-- Supplement from live guild roster (catches ranks when GuildControlGetNumRanks returns 0)
	if GetNumGuildMembers and GetGuildRosterInfo then
		local okCnt, total = pcall(GetNumGuildMembers)
		total = (okCnt and tonumber(total)) or 0
		for i = 1, total do
			local okRow, _, rName, rIdx = pcall(GetGuildRosterInfo, i)
			if okRow and type(rIdx) == "number" and rIdx >= 0 and rIdx < MAX_RANKS then
				if not nameByIndex[rIdx] and type(rName) == "string" and rName ~= "" then
					nameByIndex[rIdx] = rName
				end
				if rIdx > maxIdx then maxIdx = rIdx end
			end
		end
	end

	-- Supplement from player's own GetGuildInfo
	if GetGuildInfo then
		local okP, _, rName, rIdx = pcall(GetGuildInfo, "player")
		if okP and type(rIdx) == "number" and rIdx >= 0 and rIdx < MAX_RANKS then
			if not nameByIndex[rIdx] and type(rName) == "string" and rName ~= "" then
				nameByIndex[rIdx] = rName
			end
			if rIdx > maxIdx then maxIdx = rIdx end
		end
	end

	-- Fallback when not in a guild or before initial roster sync
	if maxIdx < 0 then
		maxIdx = 4
		nameByIndex[0] = "Guild Master"
		nameByIndex[1] = "Officer"
		nameByIndex[2] = "Veteran"
		nameByIndex[3] = "Member"
		nameByIndex[4] = "Initiate"
	end

	local list = {}
	for idx = 0, maxIdx do
		table.insert(list, {
			rankIndex = idx,
			name = nameByIndex[idx] or ((idx == 0 and "Guild Master") or (idx == 1 and "Officer") or ("Rank " .. tostring(idx + 1))),
		})
	end
	return list
end

function PluribusHiveVotes:GetRankName(rankIndex)
	local idx = tonumber(rankIndex)
	if not idx then return "Unknown" end
	local ranks = self:GetGuildRanks()
	for i = 1, #ranks do
		if ranks[i].rankIndex == idx then
			return ranks[i].name
		end
	end
	if idx == 0 then return "Guild Master" end
	if idx == 1 then return "Officer" end
	return "Rank " .. tostring(idx + 1)
end

-- Resolve a guild member's actual 0-based guild rankIndex from the WoW client
function PluribusHiveVotes:GetMemberRankIndex(playerName)
	local me = GetMyName()
	local targetKey = (playerName and playerName ~= "") and CanonKey(playerName) or CanonKey(me)

	if targetKey == CanonKey(me) then
		if IsGuildLeader then
			local okL, isGM = pcall(IsGuildLeader)
			if okL and isGM == true then return 0 end
		end
		if GetGuildInfo then
			local ok, _, _, rIdx = pcall(GetGuildInfo, "player")
			if ok and type(rIdx) == "number" then
				return rIdx
			end
		end
	end

	if GetNumGuildMembers and GetGuildRosterInfo then
		local okCnt, total = pcall(GetNumGuildMembers)
		total = (okCnt and tonumber(total)) or 0
		for i = 1, total do
			local okRow, fullName, _, rIdx = pcall(GetGuildRosterInfo, i)
			if okRow and fullName and type(rIdx) == "number" then
				if CanonKey(fullName) == targetKey then
					return rIdx
				end
			end
		end
	end

	return nil
end

function PluribusHiveVotes:GetRankRule(rankIndex, policyOverride)
	local policy = policyOverride or self:GetPolicy()
	local idx = tonumber(rankIndex)
	if idx == nil then
		return { votes = 0, canCreate = false }
	end
	idx = math.max(0, math.min(MAX_RANKS - 1, math.floor(idx)))
	local rule = policy and policy.ranks and policy.ranks[idx]
	if type(rule) == "table" then
		local v = math.max(0, math.min(MAX_RANK_VOTES, math.floor(tonumber(rule.votes) or 0)))
		return { votes = v, canCreate = (rule.canCreate == true) }
	end
	return DefaultRuleForRank(idx)
end

function PluribusHiveVotes:GetRankVoteWeight(rankIndex, weightsMap)
	local idx = tonumber(rankIndex)
	if idx == nil then return 0 end
	idx = math.max(0, math.min(MAX_RANKS - 1, math.floor(idx)))
	if type(weightsMap) == "table" and weightsMap[idx] ~= nil then
		return math.max(0, math.min(MAX_RANK_VOTES, math.floor(tonumber(weightsMap[idx]) or 0)))
	end
	return self:GetRankRule(idx).votes
end

function PluribusHiveVotes:CanRankConfigure(rankIndex, policyOverride)
	local idx = tonumber(rankIndex)
	if idx == nil then return false end
	if idx == 0 then return true end
	local policy = policyOverride or self:GetPolicy()
	if policy and policy.officersCanConfig ~= false and idx == 1 then
		return true
	end
	return false
end

function PluribusHiveVotes:CanPlayerConfigure(playerName)
	local isSelf = (not playerName) or (CanonKey(playerName) == CanonKey(GetMyName()))
	if isSelf and IsGuildLeader then
		local okL, isGM = pcall(IsGuildLeader)
		if okL and isGM == true then return true end
	end
	local rIdx = self:GetMemberRankIndex(playerName)
	if rIdx == nil then
		-- Offline / not-in-guild local testing: allow self when no guild exists
		if isSelf and (not IsInGuild or not IsInGuild()) then
			return true
		end
		return false
	end
	return self:CanRankConfigure(rIdx)
end

function PluribusHiveVotes:CanPlayerCreateVote(playerName)
	local isSelf = (not playerName) or (CanonKey(playerName) == CanonKey(GetMyName()))
	local rIdx = self:GetMemberRankIndex(playerName)
	if rIdx == nil then
		if isSelf and (not IsInGuild or not IsInGuild()) then
			return self:GetRankRule(0).canCreate
		end
		return false
	end
	return self:GetRankRule(rIdx).canCreate == true
end

function PluribusHiveVotes:GetPlayerVoteWeight(playerName, poll)
	local isSelf = (not playerName) or (CanonKey(playerName) == CanonKey(GetMyName()))
	local rIdx = self:GetMemberRankIndex(playerName)
	if rIdx == nil then
		if isSelf and (not IsInGuild or not IsInGuild()) then
			rIdx = 0
		else
			return 0, nil
		end
	end
	local weights = poll and poll.rankWeights or nil
	return self:GetRankVoteWeight(rIdx, weights), rIdx
end

-- Resolve canonical voter identity (optionally deduplicating linked alts via PluribusHiveGRM)
function PluribusHiveVotes:ResolveVoterKey(playerName)
	local short = NormPlayerName(playerName or GetMyName())
	local key = CanonKey(short)
	local policy = self:GetPolicy()
	if policy and policy.oneVotePerMain and _G.PluribusHiveGRM and _G.PluribusHiveGRM.GetMainName then
		local ok, mainName = pcall(_G.PluribusHiveGRM.GetMainName, _G.PluribusHiveGRM, short)
		if ok and type(mainName) == "string" and mainName ~= "" then
			local mKey = CanonKey(mainName)
			if mKey ~= "" then
				return mKey, NormPlayerName(mainName)
			end
		end
	end
	return key, short
end

-- ============================================================================
-- POLICY CONFIGURATION & PRESETS
-- ============================================================================

function PluribusHiveVotes:SetRankRule(rankIndex, votes, canCreate, broadcast)
	if not self:CanPlayerConfigure() then
		return false, "no_permission"
	end
	local idx = tonumber(rankIndex)
	if idx == nil or idx < 0 or idx >= MAX_RANKS then
		return false, "invalid_rank"
	end
	idx = math.floor(idx)

	local policy = self:GetPolicy()
	local cur = self:GetRankRule(idx, policy)
	local newVotes = (votes ~= nil) and math.max(0, math.min(MAX_RANK_VOTES, math.floor(tonumber(votes) or 0))) or cur.votes
	local newCreate = cur.canCreate
	if canCreate ~= nil then
		newCreate = (canCreate == true)
	end

	policy.ranks[idx] = { votes = newVotes, canCreate = newCreate }
	policy.version = (tonumber(policy.version) or 0) + 1
	policy.updatedAt = time()
	policy.updatedBy = GetMyName()

	if broadcast ~= false then
		self:BroadcastPolicy()
	end
	self:NotifyUIUpdated()
	return true, policy.ranks[idx]
end

function PluribusHiveVotes:SetPolicyOption(key, value, broadcast)
	if not self:CanPlayerConfigure() then
		return false, "no_permission"
	end
	local policy = self:GetPolicy()
	if key == "officersCanConfig" then
		-- Only GM (rank 0) or non-guild local mode can toggle officer config access
		local myRank = self:GetMemberRankIndex()
		if myRank ~= nil and myRank ~= 0 then
			return false, "gm_only"
		end
		policy.officersCanConfig = (value == true)
	elseif key == "oneVotePerMain" then
		policy.oneVotePerMain = (value == true)
	else
		return false, "invalid_key"
	end
	policy.version = (tonumber(policy.version) or 0) + 1
	policy.updatedAt = time()
	policy.updatedBy = GetMyName()
	if broadcast ~= false then
		self:BroadcastPolicy()
	end
	self:NotifyUIUpdated()
	return true
end

-- One-click governance presets to quickly hivify the guild
function PluribusHiveVotes:ApplyPreset(presetKey, broadcast)
	if not self:CanPlayerConfigure() then
		return false, "no_permission"
	end
	local policy = self:GetPolicy()
	if presetKey == "flat_swarm" then
		-- Pure egalitarian Hive-Mind: every rank has 1 vote & anyone can start a vote
		for r = 0, MAX_RANKS - 1 do
			policy.ranks[r] = { votes = 1, canCreate = true }
		end
	elseif presetKey == "weighted_hive" then
		-- Weighted Swarm: GM 3, Officer 2, all others 1; GM/Officers/Rank 2 create
		for r = 0, MAX_RANKS - 1 do
			if r == 0 then
				policy.ranks[r] = { votes = 3, canCreate = true }
			elseif r == 1 then
				policy.ranks[r] = { votes = 2, canCreate = true }
			elseif r == 2 then
				policy.ranks[r] = { votes = 1, canCreate = true }
			else
				policy.ranks[r] = { votes = 1, canCreate = false }
			end
		end
	elseif presetKey == "officer_council" then
		-- Officer Council: GM 2, Officer 1, everyone else 0 (view-only); GM & Officer create
		for r = 0, MAX_RANKS - 1 do
			if r == 0 then
				policy.ranks[r] = { votes = 2, canCreate = true }
			elseif r == 1 then
				policy.ranks[r] = { votes = 1, canCreate = true }
			else
				policy.ranks[r] = { votes = 0, canCreate = false }
			end
		end
	else
		return false, "unknown_preset"
	end

	policy.version = (tonumber(policy.version) or 0) + 1
	policy.updatedAt = time()
	policy.updatedBy = GetMyName()
	if broadcast ~= false then
		self:BroadcastPolicy()
	end
	self:NotifyUIUpdated()
	return true
end

-- ============================================================================
-- POLL LIFECYCLE, BALLOTS & WEIGHTED TALLYING
-- ============================================================================

function PluribusHiveVotes:IsPollOpen(poll, nowOverride)
	if type(poll) ~= "table" then return false end
	if poll.closed then return false end
	local now = nowOverride or time()
	local closesAt = tonumber(poll.closesAt) or 0
	if closesAt > 0 and now >= closesAt then
		return false
	end
	return true
end

function PluribusHiveVotes:PruneOldPolls()
	local store = self:GetGuildDB()
	local list = {}
	for id, p in pairs(store.polls) do
		if type(p) == "table" then
			table.insert(list, p)
		else
			store.polls[id] = nil
		end
	end
	if #list <= MAX_STORED_POLLS then return end
	table.sort(list, function(a, b)
		local aOpen = self:IsPollOpen(a) and 1 or 0
		local bOpen = self:IsPollOpen(b) and 1 or 0
		if aOpen ~= bOpen then return aOpen > bOpen end
		return (tonumber(a.createdAt) or 0) > (tonumber(b.createdAt) or 0)
	end)
	for i = MAX_STORED_POLLS + 1, #list do
		store.polls[list[i].id] = nil
	end
end

function PluribusHiveVotes:CreatePoll(params, broadcast)
	if not self:CanPlayerCreateVote() then
		return nil, "no_permission"
	end
	if type(params) ~= "table" then
		return nil, "invalid_params"
	end

	local title = Trim(params.title):sub(1, MAX_TITLE_LEN)
	if #title < 3 then
		return nil, "title_too_short"
	end

	local cleanOpts = {}
	for _, rawOpt in ipairs(params.options or {}) do
		local o = Trim(rawOpt):sub(1, MAX_OPT_LEN)
		if o ~= "" then
			table.insert(cleanOpts, o)
			if #cleanOpts >= MAX_POLL_OPTIONS then break end
		end
	end
	if #cleanOpts < MIN_POLL_OPTIONS then
		return nil, "need_two_options"
	end

	local now = time()
	local durationSec = math.max(0, math.floor(tonumber(params.durationSec) or 0))
	local closesAt = (durationSec > 0) and (now + durationSec) or 0
	local mode = (params.mode == "split") and "split" or "single"
	local anonymous = (params.anonymous == true)
	local desc = Trim(params.description or ""):sub(1, MAX_DESC_LEN)

	local me = GetMyName()
	local myRank = self:GetMemberRankIndex()
	if myRank == nil then myRank = 0 end

	-- Snapshot current rank weights onto the poll so future rule edits don't rewrite history
	local policy = self:GetPolicy()
	local weightsSnap = {}
	for r = 0, MAX_RANKS - 1 do
		weightsSnap[r] = self:GetRankRule(r, policy).votes
	end

	self._pollSeq = (self._pollSeq or 0) + 1
	local pollId = string.format("v%d_%d_%s", now, self._pollSeq, CanonKey(me):sub(1, 8))

	local poll = {
		id = pollId,
		title = title,
		description = desc,
		creator = me,
		creatorRank = myRank,
		createdAt = now,
		closesAt = closesAt,
		closed = false,
		closedAt = nil,
		closedBy = nil,
		mode = mode,
		anonymous = anonymous,
		options = cleanOpts,
		ballots = {},
		rankWeights = weightsSnap,
	}

	local store = self:GetGuildDB()
	store.polls[pollId] = poll
	self.selectedPollId = pollId
	self:PruneOldPolls()

	if _G.PluribusHive and _G.PluribusHive.AddFeedEvent then
		_G.PluribusHive:AddFeedEvent("VOTE", string.format("%s started vote: %s", me, title))
	end

	if broadcast ~= false then
		self:BroadcastPoll(poll)
	end

	if params.announceGuildChat then
		self:AnnouncePollInGuildChat(poll, false)
	end

	self:NotifyUIUpdated()
	return poll, nil
end

-- Normalize & cap a ballot's allocation table so total votes never exceed maxWeight
local function ClampAllocation(alloc, numOptions, maxWeight, mode)
	local clean = {}
	local remaining = math.max(0, math.floor(tonumber(maxWeight) or 0))
	if remaining <= 0 or type(alloc) ~= "table" then
		return clean, 0
	end

	local totalUsed = 0
	for optIdx = 1, numOptions do
		local rawVal = tonumber(alloc[optIdx]) or tonumber(alloc[tostring(optIdx)]) or 0
		local v = math.max(0, math.floor(rawVal))
		if v > 0 and remaining > 0 then
			if mode ~= "split" then
				-- Single-choice weighted ballot puts ALL rank votes onto the first chosen option
				clean[optIdx] = remaining
				return clean, remaining
			end
			local take = math.min(v, remaining)
			clean[optIdx] = take
			remaining = remaining - take
			totalUsed = totalUsed + take
		end
	end
	return clean, totalUsed
end

-- Cast a weighted single-choice vote (optionIdx) OR a split-vote allocation table ({ [1]=2, [2]=1 })
function PluribusHiveVotes:CastVote(pollId, optionOrAlloc, broadcast)
	local store = self:GetGuildDB()
	local poll = store.polls[pollId]
	if not poll then return false, "poll_not_found" end
	if not self:IsPollOpen(poll) then return false, "poll_closed" end

	local me = GetMyName()
	local weight, myRank = self:GetPlayerVoteWeight(me, poll)
	if weight <= 0 then
		return false, "no_vote_weight"
	end

	local numOpts = #(poll.options or {})
	local rawAlloc = {}
	if type(optionOrAlloc) == "number" then
		local idx = math.floor(optionOrAlloc)
		if idx < 1 or idx > numOpts then return false, "invalid_option" end
		rawAlloc[idx] = weight
	elseif type(optionOrAlloc) == "table" then
		rawAlloc = optionOrAlloc
	else
		return false, "invalid_option"
	end

	local cleanAlloc, used = ClampAllocation(rawAlloc, numOpts, weight, poll.mode)
	if used <= 0 then
		return false, "empty_ballot"
	end

	local voterKey, displayVoter = self:ResolveVoterKey(me)
	poll.ballots = poll.ballots or {}
	local ballot = {
		voter = displayVoter,
		charName = me,
		rankIndex = myRank or 0,
		alloc = cleanAlloc,
		updatedAt = time(),
	}
	poll.ballots[voterKey] = ballot

	if broadcast ~= false then
		self:BroadcastBallot(poll.id, voterKey, ballot)
	end
	self:NotifyUIUpdated()
	return true, ballot
end

-- Adjust a single option by delta (+1 / -1) in split-vote mode
function PluribusHiveVotes:AdjustSplitVote(pollId, optionIdx, delta, broadcast)
	local store = self:GetGuildDB()
	local poll = store.polls[pollId]
	if not poll then return false, "poll_not_found" end
	if not self:IsPollOpen(poll) then return false, "poll_closed" end
	if poll.mode ~= "split" then
		return self:CastVote(pollId, optionIdx, broadcast)
	end

	local me = GetMyName()
	local weight, myRank = self:GetPlayerVoteWeight(me, poll)
	if weight <= 0 then return false, "no_vote_weight" end

	local numOpts = #(poll.options or {})
	local idx = math.floor(tonumber(optionIdx) or 0)
	if idx < 1 or idx > numOpts then return false, "invalid_option" end

	local voterKey, displayVoter = self:ResolveVoterKey(me)
	poll.ballots = poll.ballots or {}
	local curBallot = poll.ballots[voterKey]
	local nextAlloc = {}
	local used = 0
	if curBallot and type(curBallot.alloc) == "table" then
		for k, v in pairs(curBallot.alloc) do
			local ki = tonumber(k)
			local vi = math.max(0, math.floor(tonumber(v) or 0))
			if ki and ki >= 1 and ki <= numOpts and vi > 0 then
				nextAlloc[ki] = vi
				used = used + vi
			end
		end
	end

	local step = math.floor(tonumber(delta) or 0)
	if step > 0 then
		local room = math.max(0, weight - used)
		if room <= 0 then return false, "budget_exhausted" end
		nextAlloc[idx] = (nextAlloc[idx] or 0) + math.min(step, room)
	elseif step < 0 then
		local curVal = nextAlloc[idx] or 0
		if curVal <= 0 then return false, "already_zero" end
		local nv = math.max(0, curVal + step)
		nextAlloc[idx] = (nv > 0) and nv or nil
	end

	-- Allow clearing back to 0 votes (retract ballot)
	local cleanAlloc, totalUsed = ClampAllocation(nextAlloc, numOpts, weight, "split")
	local ballot = {
		voter = displayVoter,
		charName = me,
		rankIndex = myRank or 0,
		alloc = cleanAlloc,
		updatedAt = time(),
	}
	if totalUsed <= 0 then
		poll.ballots[voterKey] = nil
	else
		poll.ballots[voterKey] = ballot
	end

	if broadcast ~= false then
		self:BroadcastBallot(poll.id, voterKey, ballot)
	end
	self:NotifyUIUpdated()
	return true, ballot
end

function PluribusHiveVotes:CanManagePoll(poll, playerName)
	if type(poll) ~= "table" then return false end
	local who = playerName or GetMyName()
	if CanonKey(poll.creator) == CanonKey(who) then return true end
	return self:CanPlayerConfigure(who)
end

function PluribusHiveVotes:ClosePoll(pollId, broadcast, announceGuildChat)
	local store = self:GetGuildDB()
	local poll = store.polls[pollId]
	if not poll then return false, "poll_not_found" end
	if not self:CanManagePoll(poll) then return false, "no_permission" end

	poll.closed = true
	poll.closedAt = time()
	poll.closedBy = GetMyName()

	if broadcast ~= false then
		self:BroadcastClose(poll, false)
	end
	if announceGuildChat then
		self:AnnouncePollInGuildChat(poll, true)
	end
	self:NotifyUIUpdated()
	return true
end

function PluribusHiveVotes:DeletePoll(pollId, broadcast)
	local store = self:GetGuildDB()
	local poll = store.polls[pollId]
	if not poll then return false, "poll_not_found" end
	if not self:CanManagePoll(poll) then return false, "no_permission" end

	store.polls[pollId] = nil
	store.deletedIds[pollId] = time()
	if self.selectedPollId == pollId then
		self.selectedPollId = nil
	end

	if broadcast ~= false then
		self:BroadcastClose(poll, true)
	end
	self:NotifyUIUpdated()
	return true
end

-- Tally a poll using verified guild rank weights (caps each ballot against its voter's rank budget)
function PluribusHiveVotes:TallyPoll(poll)
	if type(poll) ~= "table" then
		return { totalVotes = 0, voterCount = 0, options = {}, winners = {}, maxVotes = 0 }
	end

	local numOpts = #(poll.options or {})
	local optStats = {}
	for i = 1, numOpts do
		optStats[i] = {
			index = i,
			label = tostring(poll.options[i] or ("Option " .. i)),
			votes = 0,
			pct = 0,
			voters = {},
		}
	end

	local totalVotes = 0
	local voterCount = 0
	local ballots = poll.ballots or {}

	for voterKey, b in pairs(ballots) do
		if type(b) == "table" and type(b.alloc) == "table" then
			-- Verify rank against live guild roster when available (prevents spoofed rank inflation)
			local liveRank = self:GetMemberRankIndex(b.charName or b.voter)
			local effRank = (liveRank ~= nil) and liveRank or (tonumber(b.rankIndex) or 9)
			local maxW = self:GetRankVoteWeight(effRank, poll.rankWeights)
			local cleanAlloc, used = ClampAllocation(b.alloc, numOpts, maxW, poll.mode)
			if used > 0 then
				voterCount = voterCount + 1
				totalVotes = totalVotes + used
				for optIdx, cnt in pairs(cleanAlloc) do
					if optStats[optIdx] and cnt > 0 then
						optStats[optIdx].votes = optStats[optIdx].votes + cnt
						if not poll.anonymous then
							table.insert(optStats[optIdx].voters, {
								name = b.voter or voterKey,
								votes = cnt,
								rankIndex = effRank,
							})
						end
					end
				end
			end
		end
	end

	local maxVotes = 0
	for i = 1, numOpts do
		local st = optStats[i]
		st.pct = (totalVotes > 0) and ((st.votes / totalVotes) * 100) or 0
		table.sort(st.voters, function(a, b)
			if a.votes ~= b.votes then return a.votes > b.votes end
			return tostring(a.name) < tostring(b.name)
		end)
		if st.votes > maxVotes then maxVotes = st.votes end
	end

	local winners = {}
	if maxVotes > 0 then
		for i = 1, numOpts do
			if optStats[i].votes == maxVotes then
				table.insert(winners, optStats[i])
			end
		end
	end

	return {
		totalVotes = totalVotes,
		voterCount = voterCount,
		options = optStats,
		winners = winners,
		maxVotes = maxVotes,
	}
end

function PluribusHiveVotes:GetSortedPolls()
	local store = self:GetGuildDB()
	local list = {}
	local now = time()
	for _, p in pairs(store.polls) do
		if type(p) == "table" then
			table.insert(list, p)
		end
	end
	table.sort(list, function(a, b)
		local aOpen = self:IsPollOpen(a, now) and 1 or 0
		local bOpen = self:IsPollOpen(b, now) and 1 or 0
		if aOpen ~= bOpen then return aOpen > bOpen end
		return (tonumber(a.createdAt) or 0) > (tonumber(b.createdAt) or 0)
	end)
	return list
end

function PluribusHiveVotes:GetMyBallot(poll)
	if type(poll) ~= "table" or type(poll.ballots) ~= "table" then return nil end
	local voterKey = self:ResolveVoterKey(GetMyName())
	return poll.ballots[voterKey]
end

function PluribusHiveVotes:GetPendingVoteCount()
	local polls = self:GetSortedPolls()
	local myWeight = self:GetPlayerVoteWeight(GetMyName())
	local count = 0
	local now = time()
	for i = 1, #polls do
		local p = polls[i]
		if self:IsPollOpen(p, now) then
			local w = self:GetPlayerVoteWeight(GetMyName(), p)
			if (w > 0 or myWeight > 0) and not self:GetMyBallot(p) then
				count = count + 1
			end
		end
	end
	return count
end

function PluribusHiveVotes:AnnouncePollInGuildChat(poll, isResult)
	if not poll or not SendChatMessage then return false end
	if IsInGuild and not IsInGuild() then return false end

	local msg
	if isResult then
		local tally = self:TallyPoll(poll)
		if #tally.winners == 0 then
			msg = string.format("[Pluribus Vote] Closed: \"%s\" — No votes cast.", tostring(poll.title))
		elseif #tally.winners == 1 then
			local w = tally.winners[1]
			msg = string.format("[Pluribus Vote] Result for \"%s\": Winner = %s (%d/%d votes, %d%% · %d voters)",
				tostring(poll.title), w.label, w.votes, tally.totalVotes, math.floor(w.pct + 0.5), tally.voterCount)
		else
			local names = {}
			for _, w in ipairs(tally.winners) do table.insert(names, w.label) end
			msg = string.format("[Pluribus Vote] Result for \"%s\": TIE between %s (%d votes each · %d total)",
				tostring(poll.title), table.concat(names, " & "), tally.maxVotes, tally.totalVotes)
		end
	else
		local optPreview = {}
		for i, o in ipairs(poll.options or {}) do
			table.insert(optPreview, string.format("%d) %s", i, tostring(o)))
		end
		msg = string.format("[Pluribus Vote] %s: %s — Type /vote to cast your swarm vote!",
			tostring(poll.title), table.concat(optPreview, " | "))
	end

	pcall(SendChatMessage, msg:sub(1, 240), "GUILD")
	return true
end

-- ============================================================================
-- P2P HIVE MESH SERIALIZATION & SYNC (PLBHIVE)
-- ============================================================================

local function SerializePolicy(policy)
	local rankParts = {}
	for r = 0, MAX_RANKS - 1 do
		local rule = policy.ranks and policy.ranks[r] or DefaultRuleForRank(r)
		table.insert(rankParts, string.format("%d=%d,%d", r, math.floor(tonumber(rule.votes) or 0), rule.canCreate and 1 or 0))
	end
	return table.concat({
		tostring(tonumber(policy.version) or 1),
		tostring(tonumber(policy.updatedAt) or 0),
		EscapeWire(policy.updatedBy or ""),
		policy.officersCanConfig ~= false and "1" or "0",
		policy.oneVotePerMain ~= false and "1" or "0",
		table.concat(rankParts, ";"),
	}, "|")
end

local function DeserializePolicy(body)
	local parts = SplitSimple(body, "|")
	if #parts < 6 then return nil end
	local ver = tonumber(parts[1])
	local updAt = tonumber(parts[2]) or 0
	if not ver or ver < 1 then return nil end

	local ranks = {}
	for r = 0, MAX_RANKS - 1 do
		ranks[r] = DefaultRuleForRank(r)
	end
	for _, entry in ipairs(SplitSimple(parts[6], ";")) do
		local rStr, vStr, cStr = entry:match("^(%d+)=(%d+),(%d)$")
		if rStr then
			local rIdx = tonumber(rStr)
			if rIdx and rIdx >= 0 and rIdx < MAX_RANKS then
				ranks[rIdx] = {
					votes = math.max(0, math.min(MAX_RANK_VOTES, tonumber(vStr) or 0)),
					canCreate = (cStr == "1"),
				}
			end
		end
	end

	return {
		version = math.floor(ver),
		updatedAt = math.floor(updAt),
		updatedBy = UnescapeWire(parts[3]),
		officersCanConfig = (parts[4] ~= "0"),
		oneVotePerMain = (parts[5] ~= "0"),
		ranks = ranks,
	}
end

local function SerializeWeights(weights)
	local parts = {}
	for r = 0, MAX_RANKS - 1 do
		local v = (type(weights) == "table" and weights[r] ~= nil) and math.floor(tonumber(weights[r]) or 0) or DefaultRuleForRank(r).votes
		table.insert(parts, tostring(r) .. "=" .. tostring(v))
	end
	return table.concat(parts, ",")
end

local function DeserializeWeights(raw)
	local out = {}
	for r = 0, MAX_RANKS - 1 do
		out[r] = DefaultRuleForRank(r).votes
	end
	for _, pair in ipairs(SplitSimple(raw or "", ",")) do
		local rStr, vStr = pair:match("^(%d+)=(%d+)$")
		if rStr then
			local rIdx = tonumber(rStr)
			if rIdx and rIdx >= 0 and rIdx < MAX_RANKS then
				out[rIdx] = math.max(0, math.min(MAX_RANK_VOTES, tonumber(vStr) or 0))
			end
		end
	end
	return out
end

local function SerializeAlloc(alloc)
	local parts = {}
	if type(alloc) == "table" then
		for k = 1, MAX_POLL_OPTIONS do
			local v = math.floor(tonumber(alloc[k]) or 0)
			if v > 0 then
				table.insert(parts, tostring(k) .. "=" .. tostring(v))
			end
		end
	end
	return table.concat(parts, ",")
end

local function DeserializeAlloc(raw)
	local out = {}
	for _, pair in ipairs(SplitSimple(raw or "", ",")) do
		local kStr, vStr = pair:match("^(%d+)=(%d+)$")
		if kStr then
			local k = tonumber(kStr)
			local v = tonumber(vStr)
			if k and v and k >= 1 and k <= MAX_POLL_OPTIONS and v > 0 then
				out[k] = math.floor(v)
			end
		end
	end
	return out
end

local function SerializePoll(poll)
	local optParts = {}
	for i, o in ipairs(poll.options or {}) do
		optParts[i] = EscapeWire(o)
	end
	return table.concat({
		EscapeWire(poll.id),
		EscapeWire(poll.title),
		EscapeWire(poll.description or ""),
		EscapeWire(poll.creator or ""),
		tostring(tonumber(poll.creatorRank) or 0),
		tostring(tonumber(poll.createdAt) or 0),
		tostring(tonumber(poll.closesAt) or 0),
		poll.closed and "1" or "0",
		tostring(tonumber(poll.closedAt) or 0),
		EscapeWire(poll.closedBy or ""),
		(poll.mode == "split") and "split" or "single",
		poll.anonymous and "1" or "0",
		SerializeWeights(poll.rankWeights),
		table.concat(optParts, ";"),
	}, "|")
end

local function DeserializePoll(body)
	local parts = SplitSimple(body, "|")
	if #parts < 14 then return nil end
	local id = UnescapeWire(parts[1])
	local title = Trim(UnescapeWire(parts[2])):sub(1, MAX_TITLE_LEN)
	if id == "" or #title < 3 then return nil end

	local opts = {}
	for _, rawO in ipairs(SplitSimple(parts[14], ";")) do
		local o = Trim(UnescapeWire(rawO)):sub(1, MAX_OPT_LEN)
		if o ~= "" then
			table.insert(opts, o)
			if #opts >= MAX_POLL_OPTIONS then break end
		end
	end
	if #opts < MIN_POLL_OPTIONS then return nil end

	return {
		id = id,
		title = title,
		description = Trim(UnescapeWire(parts[3])):sub(1, MAX_DESC_LEN),
		creator = NormPlayerName(UnescapeWire(parts[4])),
		creatorRank = math.max(0, math.min(MAX_RANKS - 1, math.floor(tonumber(parts[5]) or 0))),
		createdAt = math.floor(tonumber(parts[6]) or time()),
		closesAt = math.max(0, math.floor(tonumber(parts[7]) or 0)),
		closed = (parts[8] == "1"),
		closedAt = (tonumber(parts[9]) or 0) > 0 and math.floor(tonumber(parts[9])) or nil,
		closedBy = (parts[10] ~= "") and NormPlayerName(UnescapeWire(parts[10])) or nil,
		mode = (parts[11] == "split") and "split" or "single",
		anonymous = (parts[12] == "1"),
		rankWeights = DeserializeWeights(parts[13]),
		options = opts,
		ballots = {},
	}
end

local function SerializeBallot(pollId, voterKey, ballot)
	return table.concat({
		EscapeWire(pollId),
		EscapeWire(voterKey),
		EscapeWire(ballot.voter or voterKey),
		EscapeWire(ballot.charName or ballot.voter or voterKey),
		tostring(tonumber(ballot.rankIndex) or 0),
		tostring(tonumber(ballot.updatedAt) or time()),
		SerializeAlloc(ballot.alloc),
	}, "|")
end

local function DeserializeBallot(body)
	local parts = SplitSimple(body, "|")
	if #parts < 7 then return nil end
	local pollId = UnescapeWire(parts[1])
	local voterKey = UnescapeWire(parts[2])
	if pollId == "" or voterKey == "" then return nil end
	return {
		pollId = pollId,
		voterKey = voterKey,
		voter = NormPlayerName(UnescapeWire(parts[3])),
		charName = NormPlayerName(UnescapeWire(parts[4])),
		rankIndex = math.max(0, math.min(MAX_RANKS - 1, math.floor(tonumber(parts[5]) or 9))),
		updatedAt = math.floor(tonumber(parts[6]) or 0),
		alloc = DeserializeAlloc(parts[7]),
	}
end

function PluribusHiveVotes:BroadcastPolicy(target)
	if not (_G.PluribusHive and _G.PluribusHive.Send) then return false end
	local body = SerializePolicy(self:GetPolicy())
	if target and target ~= "" then
		return _G.PluribusHive:Send("VOTE_CFG", body, "WHISPER", target, false)
	end
	return _G.PluribusHive:Send("VOTE_CFG", body, "GUILD", nil, false)
end

function PluribusHiveVotes:BroadcastPoll(poll, target)
	if not poll or not (_G.PluribusHive and _G.PluribusHive.Send) then return false end
	local body = SerializePoll(poll)
	if target and target ~= "" then
		return _G.PluribusHive:Send("VOTE_NEW", body, "WHISPER", target, false)
	end
	return _G.PluribusHive:Send("VOTE_NEW", body, "GUILD", nil, false)
end

function PluribusHiveVotes:BroadcastBallot(pollId, voterKey, ballot, target)
	if not pollId or not ballot or not (_G.PluribusHive and _G.PluribusHive.Send) then return false end
	local body = SerializeBallot(pollId, voterKey, ballot)
	if target and target ~= "" then
		return _G.PluribusHive:Send("VOTE_CAST", body, "WHISPER", target, false)
	end
	return _G.PluribusHive:Send("VOTE_CAST", body, "GUILD", nil, false)
end

function PluribusHiveVotes:BroadcastClose(poll, isDelete)
	if not poll or not (_G.PluribusHive and _G.PluribusHive.Send) then return false end
	local body = table.concat({
		EscapeWire(poll.id),
		tostring(tonumber(poll.closedAt) or time()),
		EscapeWire(poll.closedBy or GetMyName()),
		isDelete and "1" or "0",
	}, "|")
	return _G.PluribusHive:Send("VOTE_CLOSE", body, "GUILD", nil, false)
end

function PluribusHiveVotes:RequestSync(force)
	local now = time()
	if not force and (now - (self._lastSyncReqAt or 0)) < 20 then return false end
	self._lastSyncReqAt = now
	if _G.PluribusHive and _G.PluribusHive.Send then
		local polVer = tonumber(self:GetPolicy().version) or 1
		return _G.PluribusHive:Send("VOTE_SYNC_REQ", tostring(polVer), "GUILD", nil, false)
	end
	return false
end

function PluribusHiveVotes:SendSnapshotToPeer(target)
	if not (_G.PluribusHive and _G.PluribusHive.Send) then return false end
	local now = time()
	if not target and (now - (self._lastSyncReplyAt or 0)) < 15 then return false end
	self._lastSyncReplyAt = now

	-- Send policy first
	self:BroadcastPolicy(target)

	-- Send up to 10 most recent polls + their ballots via gentle queue
	local polls = self:GetSortedPolls()
	local limit = math.min(10, #polls)
	for i = 1, limit do
		local p = polls[i]
		self:BroadcastPoll(p, target)
		for vk, b in pairs(p.ballots or {}) do
			self:BroadcastBallot(p.id, vk, b, target)
		end
	end
	return true
end

-- ============================================================================
-- INBOUND MESSAGE HANDLERS (RANK-VERIFIED ANTI-SPOOFING)
-- ============================================================================

function PluribusHiveVotes:OnReceivePolicy(sender, body)
	local incoming = DeserializePolicy(body)
	if not incoming then return false, "invalid_payload" end

	-- Verify sender's rank on local guild roster (if roster is known and sender is unauthorized, reject!)
	local senderRank = self:GetMemberRankIndex(sender)
	local curPolicy = self:GetPolicy()
	if senderRank ~= nil then
		-- Changing officersCanConfig requires GM (rank 0); otherwise any configured admin rank is accepted
		if incoming.officersCanConfig ~= curPolicy.officersCanConfig and senderRank ~= 0 then
			return false, "gm_only"
		end
		if not self:CanRankConfigure(senderRank, curPolicy) then
			return false, "unauthorized_sender"
		end
	end

	local curVer = tonumber(curPolicy.version) or 0
	local curUpd = tonumber(curPolicy.updatedAt) or 0
	if incoming.version < curVer or (incoming.version == curVer and incoming.updatedAt <= curUpd) then
		return false, "stale"
	end

	local store = self:GetGuildDB()
	store.policy = incoming
	self:NotifyUIUpdated()
	return true
end

function PluribusHiveVotes:OnReceivePoll(sender, body, isSync)
	local incoming = DeserializePoll(body)
	if not incoming then return false, "invalid_payload" end

	local store = self:GetGuildDB()
	if store.deletedIds and store.deletedIds[incoming.id] then
		return false, "deleted"
	end

	-- Verify creator's permission against guild roster when roster info is available
	local creatorName = (incoming.creator ~= "" and incoming.creator) or sender
	local creatorRank = self:GetMemberRankIndex(creatorName)
	if creatorRank ~= nil then
		if not self:GetRankRule(creatorRank).canCreate then
			return false, "unauthorized_creator"
		end
		incoming.creatorRank = creatorRank
	end

	local existing = store.polls[incoming.id]
	if existing then
		-- Merge close state without wiping ballots
		if incoming.closed and not existing.closed then
			existing.closed = true
			existing.closedAt = incoming.closedAt or time()
			existing.closedBy = incoming.closedBy or sender
		end
		self:NotifyUIUpdated()
		return true, "merged"
	end

	store.polls[incoming.id] = incoming
	self:PruneOldPolls()

	if not isSync and self:IsPollOpen(incoming) then
		if _G.PluribusHive and _G.PluribusHive.AddFeedEvent then
			_G.PluribusHive:AddFeedEvent("VOTE", string.format("%s started vote: %s", incoming.creator, incoming.title))
		end
		local cfg = (_G.PluribusHive and _G.PluribusHive.GetConfig and _G.PluribusHive:GetConfig()) or {}
		if cfg.voteAlertsEnabled ~= false and _G.PluribusUIFramework and _G.PluribusUIFramework.ShowNotification then
			_G.PluribusUIFramework:ShowNotification(
				string.format("|cffa78bfa[Swarm Vote]|r |cff38bdf8%s|r: %s — /vote", tostring(incoming.creator), tostring(incoming.title)),
				5.0
			)
		end
	end

	self:NotifyUIUpdated()
	return true, "created"
end

function PluribusHiveVotes:OnReceiveBallot(sender, body, distribution)
	local inc = DeserializeBallot(body)
	if not inc then return false, "invalid_payload" end

	local store = self:GetGuildDB()
	local poll = store.polls[inc.pollId]
	if not poll then return false, "unknown_poll" end
	if not self:IsPollOpen(poll) and distribution ~= "WHISPER" then
		-- Allow historical ballots arriving during WHISPER snapshot sync; reject live votes on closed polls
		if (inc.updatedAt or 0) > (poll.closedAt or poll.closesAt or 0) and (poll.closedAt or poll.closesAt or 0) > 0 then
			return false, "poll_closed"
		end
	end

	-- On direct GUILD broadcast, reject a player trying to forge another player's live ballot
	-- (WHISPER sync replays existing ballots from peers; GUILD live votes must come from the voter or an authorized sync)
	local senderKey = CanonKey(sender)
	local charKey = CanonKey(inc.charName)
	local voterKey, displayVoter = self:ResolveVoterKey(inc.charName ~= "" and inc.charName or inc.voter)
	if distribution == "GUILD" and senderKey ~= "" and charKey ~= "" and senderKey ~= charKey then
		-- Allow if sender is an officer/GM syncing, otherwise reject forgery
		local sRank = self:GetMemberRankIndex(sender)
		if sRank == nil or not self:CanRankConfigure(sRank) then
			return false, "forged_voter"
		end
	end

	-- Verify voter's real guild rank & clamp allocation against rank weight
	local liveRank = self:GetMemberRankIndex(inc.charName ~= "" and inc.charName or inc.voter)
	local effRank = (liveRank ~= nil) and liveRank or inc.rankIndex
	local maxW = self:GetRankVoteWeight(effRank, poll.rankWeights)
	local cleanAlloc, used = ClampAllocation(inc.alloc, #(poll.options or {}), maxW, poll.mode)

	poll.ballots = poll.ballots or {}
	local existing = poll.ballots[voterKey]
	if existing and (tonumber(existing.updatedAt) or 0) > (tonumber(inc.updatedAt) or 0) then
		return false, "stale"
	end

	if used <= 0 then
		poll.ballots[voterKey] = nil
	else
		poll.ballots[voterKey] = {
			voter = displayVoter,
			charName = inc.charName ~= "" and inc.charName or displayVoter,
			rankIndex = effRank,
			alloc = cleanAlloc,
			updatedAt = inc.updatedAt or time(),
		}
	end

	self:NotifyUIUpdated()
	return true
end

function PluribusHiveVotes:OnReceiveClose(sender, body)
	local parts = SplitSimple(body, "|")
	if #parts < 4 then return false, "invalid_payload" end
	local pollId = UnescapeWire(parts[1])
	local closedAt = tonumber(parts[2]) or time()
	local closedBy = NormPlayerName(UnescapeWire(parts[3]))
	local isDelete = (parts[4] == "1")

	local store = self:GetGuildDB()
	local poll = store.polls[pollId]
	if not poll then
		if isDelete then store.deletedIds[pollId] = closedAt end
		return false, "unknown_poll"
	end

	-- Verify sender is either the poll creator or an authorized rank
	local isCreator = (CanonKey(sender) == CanonKey(poll.creator))
	local senderRank = self:GetMemberRankIndex(sender)
	local isAuthorized = isCreator or (senderRank ~= nil and self:CanRankConfigure(senderRank))
	if not isAuthorized and senderRank ~= nil then
		return false, "unauthorized_close"
	end

	if isDelete then
		store.polls[pollId] = nil
		store.deletedIds[pollId] = closedAt
		if self.selectedPollId == pollId then self.selectedPollId = nil end
	else
		poll.closed = true
		poll.closedAt = closedAt
		poll.closedBy = closedBy ~= "" and closedBy or sender
	end

	self:NotifyUIUpdated()
	return true
end

-- ============================================================================
-- UI INTEGRATION (EMBEDDED INSIDE GUILD HUB -> VOTES SUBTAB)
-- ============================================================================

function PluribusHiveVotes:NotifyUIUpdated()
	if _G.PluribusMainWindow and _G.PluribusMainWindow:IsVisible()
		and _G.PluribusMainFrame and _G.PluribusMainFrame.currentTab == "Guild Hub"
		and _G.PluribusMainFrame.hubSubTab == "votes" then
		_G.PluribusMainFrame:ShowTab(_G.PluribusMainWindow, "Guild Hub")
	end
end

function PluribusHiveVotes:Open(subView)
	if subView then self.subView = subView end
	if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
		_G.PluribusMainFrame.hubSubTab = "votes"
		_G.PluribusMainFrame:OpenToTab("Guild Hub")
	end
end

local DURATION_PRESETS = {
	{ key = 300,    label = "5 min" },
	{ key = 900,    label = "15 min" },
	{ key = 3600,   label = "1 hour" },
	{ key = 86400,  label = "24 hours" },
	{ key = 259200, label = "3 days" },
	{ key = 604800, label = "7 days" },
	{ key = 0,      label = "No limit" },
}

local function GetDraft(self)
	if type(self._draft) ~= "table" then
		self._draft = {
			title = "",
			description = "",
			options = { "Yes", "No", "", "" },
			durationSec = 86400,
			mode = "single",
			anonymous = false,
			announceGuildChat = true,
		}
	end
	return self._draft
end

function PluribusHiveVotes:RenderInto(parent, width, height, onRefresh)
	local UI = _G.PluribusUIFramework
	if not UI or not parent then return end

	local w = math.floor(width or 728)
	local h = math.floor(height or 412)
	local refresh = function()
		if type(onRefresh) == "function" then
			onRefresh()
		else
			self:NotifyUIUpdated()
		end
	end

	local myName = GetMyName()
	local myWeight, myRankIdx = self:GetPlayerVoteWeight(myName)
	local myRankName = self:GetRankName(myRankIdx or 0)
	local canCreate = self:CanPlayerCreateVote(myName)
	local canConfig = self:CanPlayerConfigure(myName)
	local polls = self:GetSortedPolls()
	local openCount = 0
	for i = 1, #polls do
		if self:IsPollOpen(polls[i]) then openCount = openCount + 1 end
	end

	-- Top sub-bar inside Votes cockpit: View Switcher + Your Rank & Vote Power badge + Sync button
	local bar = UI:CreateCard(parent, w, 36)
	bar:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)

	local bPolls = UI:CreateButton(bar, string.format("Polls (%d open)", openCount), 106, 22, function()
		self.subView = "polls"
		refresh()
	end)
	bPolls:SetPoint("LEFT", bar, "LEFT", 8, 0)
	bPolls:SetActiveState(self.subView ~= "create" and self.subView ~= "rules")

	local bCreate = UI:CreateButton(bar, "+ New Vote", 86, 22, function()
		if not canCreate then
			UI:ShowNotification("|cfffbbf24Your rank (" .. myRankName .. ") does not have permission to create votes.|r", 3.2)
			return
		end
		self.subView = "create"
		refresh()
	end, canCreate)
	bCreate:SetPoint("LEFT", bPolls, "RIGHT", 5, 0)
	bCreate:SetActiveState(self.subView == "create")
	if not canCreate then bCreate:SetAlpha(0.45) end

	local bRules = UI:CreateButton(bar, "Rank Rules", 84, 22, function()
		self.subView = "rules"
		refresh()
	end)
	bRules:SetPoint("LEFT", bCreate, "RIGHT", 5, 0)
	bRules:SetActiveState(self.subView == "rules")

	local syncBtn = UI:CreateButton(bar, "Sync", 52, 22, function()
		self:RequestSync(true)
		self:SendSnapshotToPeer(nil)
		UI:ShowNotification("|cff38bdf8Swarm Votes sync requested across guild.|r", 2.4)
	end)
	syncBtn:SetPoint("RIGHT", bar, "RIGHT", -8, 0)

	local powerCol = myWeight > 0 and "|cff4ade80" or "|cfff87171"
	local powerTxt = string.format("|cff94a3b8Rank:|r %s · |cff94a3b8Power:|r %s%d vote%s|r · %s",
		myRankName, powerCol, myWeight, myWeight == 1 and "" or "s",
		canCreate and "|cff38bdf8Can Create|r" or "|cff64748bVoter|r")
	local powerLbl = UI:CreateLabel(bar, powerTxt, 0.90, 0.94, 0.98, "GameFontHighlightSmall")
	powerLbl:SetPoint("LEFT", bRules, "RIGHT", 10, 0)
	powerLbl:SetPoint("RIGHT", syncBtn, "LEFT", -8, 0)
	if powerLbl.SetJustifyH then powerLbl:SetJustifyH("RIGHT") end
	if powerLbl.SetWordWrap then powerLbl:SetWordWrap(false) end

	local bodyY = -42
	local bodyH = h - 42

	-- ========================================================================
	-- SUBVIEW 3: RANK RULES CONFIGURATION (Votes per Rank + Creator Rights)
	-- ========================================================================
	if self.subView == "rules" then
		local rulesCard = UI:CreateCard(parent, w, bodyH, "Swarm Governance — Votes & Creator Permissions per Guild Rank")
		rulesCard:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, bodyY)

		local policy = self:GetPolicy()
		local infoText = canConfig
			and "|cff94a3b8Configure how many votes each guild rank carries and which ranks may create new Swarm Votes. Changes sync automatically over PLBHIVE.|r"
			or "|cfffbbf24Read-only view: Only Guild Master" .. (policy.officersCanConfig ~= false and " & Officers" or "") .. " can edit Swarm Voting rules.|r"
		local infoLbl = UI:CreateLabel(rulesCard, infoText, 0.85, 0.90, 0.96, "GameFontHighlightSmall")
		infoLbl:SetPoint("TOPLEFT", rulesCard, "TOPLEFT", 12, -26)
		infoLbl:SetWidth(w - 24)
		if infoLbl.SetJustifyH then infoLbl:SetJustifyH("LEFT") end

		-- Preset buttons + global toggles row
		local presetY = -48
		local pLbl = UI:CreateLabel(rulesCard, "|cff38bdf8Presets:|r", 1, 1, 1, "GameFontHighlightSmall")
		pLbl:SetPoint("TOPLEFT", rulesCard, "TOPLEFT", 12, presetY - 4)

		local pFlat = UI:CreateButton(rulesCard, "Flat Swarm (1 all)", 118, 22, function()
			if self:ApplyPreset("flat_swarm") then
				UI:ShowNotification("|cff4ade80Applied Flat Swarm preset (1 vote all, all create).|r", 2.6)
			end
		end)
		pFlat:SetPoint("LEFT", pLbl, "RIGHT", 8, 0)
		if not canConfig then pFlat:SetAlpha(0.45) end

		local pWeighted = UI:CreateButton(rulesCard, "Weighted (3/2/1)", 114, 22, function()
			if self:ApplyPreset("weighted_hive") then
				UI:ShowNotification("|cff4ade80Applied Weighted Hive preset (GM 3, Officer 2, Members 1).|r", 2.6)
			end
		end)
		pWeighted:SetPoint("LEFT", pFlat, "RIGHT", 6, 0)
		if not canConfig then pWeighted:SetAlpha(0.45) end

		local pCouncil = UI:CreateButton(rulesCard, "Officer Council", 104, 22, function()
			if self:ApplyPreset("officer_council") then
				UI:ShowNotification("|cff4ade80Applied Officer Council preset (GM 2, Officer 1).|r", 2.6)
			end
		end)
		pCouncil:SetPoint("LEFT", pWeighted, "RIGHT", 6, 0)
		if not canConfig then pCouncil:SetAlpha(0.45) end

		-- Policy toggles (1 vote per main + Officers can configure)
		local mainCb = UI:CreateCheckbox(rulesCard, "1 vote per Main (GRM alts)", policy.oneVotePerMain ~= false, function(val)
			if not canConfig then refresh() return end
			self:SetPolicyOption("oneVotePerMain", val)
		end)
		mainCb:SetPoint("TOPRIGHT", rulesCard, "TOPRIGHT", -170, presetY - 2)
		if not canConfig then mainCb:SetAlpha(0.5) end

		local myRankNow = self:GetMemberRankIndex()
		local isGM = (myRankNow == nil or myRankNow == 0)
		local offCb = UI:CreateCheckbox(rulesCard, "Officers edit rules", policy.officersCanConfig ~= false, function(val)
			if not isGM then
				UI:ShowNotification("|cfffbbf24Only the Guild Master can change officer rule-edit permission.|r", 2.8)
				refresh()
				return
			end
			self:SetPolicyOption("officersCanConfig", val)
		end)
		offCb:SetPoint("TOPLEFT", rulesCard, "TOPLEFT", 12, presetY - 28)
		if not isGM then offCb:SetAlpha(0.5) end

		local verLbl = UI:CreateLabel(rulesCard,
			string.format("|cff64748bPolicy v%d%s|r", tonumber(policy.version) or 1,
				(policy.updatedBy and policy.updatedBy ~= "") and (" · Updated by " .. policy.updatedBy) or ""),
			0.65, 0.72, 0.82, "GameFontHighlightSmall")
		verLbl:SetPoint("TOPRIGHT", rulesCard, "TOPRIGHT", -14, presetY - 30)

		-- Rank table header
		local hdrY = -102
		local hRank = UI:CreateLabel(rulesCard, "|cff94a3b8Guild Rank|r", 1, 1, 1, "GameFontHighlightSmall")
		hRank:SetPoint("TOPLEFT", rulesCard, "TOPLEFT", 20, hdrY)
		local hVotes = UI:CreateLabel(rulesCard, "|cff94a3b8Votes per Member|r", 1, 1, 1, "GameFontHighlightSmall")
		hVotes:SetPoint("TOPLEFT", rulesCard, "TOPLEFT", 280, hdrY)
		local hCreate = UI:CreateLabel(rulesCard, "|cff94a3b8Can Create Votes|r", 1, 1, 1, "GameFontHighlightSmall")
		hCreate:SetPoint("TOPLEFT", rulesCard, "TOPLEFT", 480, hdrY)

		local scrollH = bodyH - 126
		local scroll = UI:CreateScrollFrame(rulesCard, "PluribusHiveVoteRulesScroll", w - 20, scrollH)
		scroll:SetPoint("TOPLEFT", rulesCard, "TOPLEFT", 10, -118)

		local ranks = self:GetGuildRanks()
		local ry = -2
		for idx, rk in ipairs(ranks) do
			local rIdx = rk.rankIndex
			local rule = self:GetRankRule(rIdx, policy)
			local row = UI:CreateListRow(scroll.content, w - 46, 30, idx)
			row:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, ry)

			local isMyRank = (myRankIdx == rIdx)
			local rColor = (rIdx == 0 and "|cfffbbf24") or (rIdx == 1 and "|cff38bdf8") or "|cffe2e8f0"
			local rTag = isMyRank and " |cff4ade80(You)|r" or ""
			local nameLbl = UI:CreateLabel(row, string.format("%s#%d  %s|r%s", rColor, rIdx + 1, tostring(rk.name), rTag))
			nameLbl:SetPoint("LEFT", row, "LEFT", 10, 0)

			local minusBtn = UI:CreateButton(row, "-", 24, 20, function()
				if not canConfig then return end
				self:SetRankRule(rIdx, math.max(0, rule.votes - 1), nil)
			end)
			minusBtn:SetPoint("LEFT", row, "LEFT", 268, 0)
			if not canConfig or rule.votes <= 0 then minusBtn:SetAlpha(0.45) end

			local vCol = rule.votes > 0 and "|cff4ade80" or "|cff64748b"
			local valLbl = UI:CreateLabel(row, string.format("%s%d|r %s", vCol, rule.votes, rule.votes == 1 and "vote" or "votes"))
			valLbl:SetPoint("LEFT", minusBtn, "RIGHT", 8, 0)
			valLbl:SetWidth(66)
			if valLbl.SetJustifyH then valLbl:SetJustifyH("CENTER") end

			local plusBtn = UI:CreateButton(row, "+", 24, 20, function()
				if not canConfig then return end
				self:SetRankRule(rIdx, math.min(MAX_RANK_VOTES, rule.votes + 1), nil)
			end)
			plusBtn:SetPoint("LEFT", valLbl, "RIGHT", 6, 0)
			if not canConfig or rule.votes >= MAX_RANK_VOTES then plusBtn:SetAlpha(0.45) end

			local zeroHint = rule.votes == 0 and "|cff64748b(View only)|r" or ""
			if zeroHint ~= "" then
				local zLbl = UI:CreateLabel(row, zeroHint, 0.6, 0.65, 0.72, "GameFontHighlightSmall")
				zLbl:SetPoint("LEFT", plusBtn, "RIGHT", 6, 0)
			end

			local createCb = UI:CreateCheckbox(row, rule.canCreate and "|cff4ade80Allowed|r" or "|cff94a3b8Disabled|r", rule.canCreate, function(val)
				if not canConfig then refresh() return end
				self:SetRankRule(rIdx, nil, val)
			end)
			createCb:SetPoint("LEFT", row, "LEFT", 472, 0)
			if not canConfig then createCb:SetAlpha(0.5) end

			ry = ry - 32
		end
		scroll.content:SetHeight(math.max(scrollH - 8, math.abs(ry) + 10))
		return
	end

	-- ========================================================================
	-- SUBVIEW 2: CREATE NEW SWARM VOTE
	-- ========================================================================
	if self.subView == "create" then
		local draft = GetDraft(self)
		local card = UI:CreateCard(parent, w, bodyH, "Create a Swarm Decision Poll")
		card:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, bodyY)

		local tLbl = UI:CreateLabel(card, "|cff38bdf8Question / Title:|r", 1, 1, 1)
		tLbl:SetPoint("TOPLEFT", card, "TOPLEFT", 14, -30)
		local titleBox = UI:CreateInputBox(card, 430, 24, "e.g. Which raid should we focus on Sunday?")
		titleBox:SetPoint("LEFT", tLbl, "RIGHT", 10, 0)
		titleBox:SetText(draft.title or "")
		titleBox:SetScript("OnTextChanged", function(selfBox) draft.title = selfBox:GetText() or "" end)

		local dLbl = UI:CreateLabel(card, "|cff94a3b8Note (optional):|r", 1, 1, 1)
		dLbl:SetPoint("TOPLEFT", card, "TOPLEFT", 14, -60)
		local descBox = UI:CreateInputBox(card, 430, 22, "Optional context or details for guild members")
		descBox:SetPoint("LEFT", titleBox, "LEFT", 0, -30)
		descBox:SetText(draft.description or "")
		descBox:SetScript("OnTextChanged", function(selfBox) draft.description = selfBox:GetText() or "" end)

		-- Options (2 to 6)
		local optHdr = UI:CreateLabel(card, "|cff38bdf8Vote Options (2–6):|r", 1, 1, 1)
		optHdr:SetPoint("TOPLEFT", card, "TOPLEFT", 14, -92)

		local addOptBtn = UI:CreateButton(card, "+ Option", 76, 20, function()
			if #draft.options < MAX_POLL_OPTIONS then
				table.insert(draft.options, "")
				refresh()
			end
		end)
		addOptBtn:SetPoint("LEFT", optHdr, "RIGHT", 12, 0)
		if #draft.options >= MAX_POLL_OPTIONS then addOptBtn:SetAlpha(0.45) end

		local optY = -116
		for i = 1, #draft.options do
			local idx = i
			local colX = ((idx - 1) % 2 == 0) and 14 or 366
			local rowY = optY - (math.floor((idx - 1) / 2) * 30)
			local oLbl = UI:CreateLabel(card, string.format("#%d", idx), 0.70, 0.80, 0.90)
			oLbl:SetPoint("TOPLEFT", card, "TOPLEFT", colX, rowY - 4)
			local oBox = UI:CreateInputBox(card, 276, 22, "Option " .. idx)
			oBox:SetPoint("LEFT", oLbl, "RIGHT", 6, 0)
			oBox:SetText(draft.options[idx] or "")
			oBox:SetScript("OnTextChanged", function(selfBox) draft.options[idx] = selfBox:GetText() or "" end)

			if #draft.options > MIN_POLL_OPTIONS then
				local rmBtn = UI:CreateButton(card, "x", 22, 22, function()
					table.remove(draft.options, idx)
					refresh()
				end)
				rmBtn:SetPoint("LEFT", oBox, "RIGHT", 4, 0)
			end
		end

		-- Duration selector buttons
		local durY = -214
		local durLbl = UI:CreateLabel(card, "|cff38bdf8Duration:|r", 1, 1, 1)
		durLbl:SetPoint("TOPLEFT", card, "TOPLEFT", 14, durY - 4)
		local prevDurBtn = durLbl
		for _, dp in ipairs(DURATION_PRESETS) do
			local dSec = dp.key
			local dBtn = UI:CreateButton(card, dp.label, 68, 22, function()
				draft.durationSec = dSec
				refresh()
			end)
			dBtn:SetPoint("LEFT", prevDurBtn, "RIGHT", (prevDurBtn == durLbl) and 10 or 5, 0)
			dBtn:SetActiveState(draft.durationSec == dSec)
			prevDurBtn = dBtn
		end

		-- Vote Mode selector (Weighted Single Pick vs Distribute Votes)
		local modeY = -248
		local modeLbl = UI:CreateLabel(card, "|cff38bdf8Ballot Mode:|r", 1, 1, 1)
		modeLbl:SetPoint("TOPLEFT", card, "TOPLEFT", 14, modeY - 4)

		local mSingle = UI:CreateButton(card, "Weighted Pick (all rank votes on 1 option)", 254, 22, function()
			draft.mode = "single"
			refresh()
		end)
		mSingle:SetPoint("LEFT", modeLbl, "RIGHT", 10, 0)
		mSingle:SetActiveState(draft.mode ~= "split")

		local mSplit = UI:CreateButton(card, "Distribute Votes (split rank votes)", 224, 22, function()
			draft.mode = "split"
			refresh()
		end)
		mSplit:SetPoint("LEFT", mSingle, "RIGHT", 8, 0)
		mSplit:SetActiveState(draft.mode == "split")

		-- Toggles
		local cbY = -284
		local anonCb = UI:CreateCheckbox(card, "Secret ballot (hide voter names)", draft.anonymous == true, function(val)
			draft.anonymous = val
		end)
		anonCb:SetPoint("TOPLEFT", card, "TOPLEFT", 14, cbY)

		local chatCb = UI:CreateCheckbox(card, "Announce new poll in Guild Chat (/g)", draft.announceGuildChat ~= false, function(val)
			draft.announceGuildChat = val
		end)
		chatCb:SetPoint("TOPLEFT", card, "TOPLEFT", 280, cbY)

		-- Submit & Cancel buttons
		local submitBtn = UI:CreateButton(card, "Launch Swarm Vote", 156, 28, function()
			local poll, err = self:CreatePoll(draft, true)
			if not poll then
				local reason = (err == "title_too_short" and "Please enter a question (at least 3 characters).")
					or (err == "need_two_options" and "Please fill in at least 2 options.")
					or (err == "no_permission" and "Your guild rank does not have permission to create votes.")
					or "Could not create vote."
				UI:ShowNotification("|cfff87171" .. reason .. "|r", 3.2)
				return
			end
			self._draft = nil
			self.subView = "polls"
			self.selectedPollId = poll.id
			UI:ShowNotification("|cff4ade80Swarm Vote launched and synced to guild!|r", 2.8)
			refresh()
		end, true)
		submitBtn:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -14, 14)

		local cancelBtn = UI:CreateButton(card, "Cancel", 80, 28, function()
			self.subView = "polls"
			refresh()
		end)
		cancelBtn:SetPoint("RIGHT", submitBtn, "LEFT", -8, 0)
		return
	end

	-- ========================================================================
	-- SUBVIEW 1: ACTIVE & PAST POLLS (Master-Detail Split View)
	-- ========================================================================
	local leftW = 248
	local rightW = w - leftW - 8

	local listCard = UI:CreateCard(parent, leftW, bodyH, string.format("Swarm Polls (%d)", #polls))
	listCard:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, bodyY)

	local detailCard = UI:CreateCard(parent, rightW, bodyH, "Ballot & Live Swarm Tally")
	detailCard:SetPoint("TOPLEFT", listCard, "TOPRIGHT", 8, 0)

	if #polls == 0 then
		local emptyL = UI:CreateLabel(listCard, "No guild votes yet.", 0.65, 0.72, 0.82)
		emptyL:SetPoint("TOPLEFT", listCard, "TOPLEFT", 12, -34)

		local emptyR = UI:CreateLabel(detailCard,
			"Start a Swarm Decision to let the guild vote with configurable per-rank vote weights.\n\n" ..
			(canCreate and "Click '+ New Vote' above to create the first poll, or 'Rank Rules' to tune how many votes each rank gets."
				or "Ask an authorized rank to create a poll, or click 'Rank Rules' to view your guild's voting weights."),
			0.75, 0.82, 0.90)
		emptyR:SetPoint("TOPLEFT", detailCard, "TOPLEFT", 14, -36)
		emptyR:SetWidth(rightW - 28)
		if emptyR.SetJustifyH then emptyR:SetJustifyH("LEFT") end
		return
	end

	-- Ensure a valid poll is selected
	local selectedPoll = nil
	if self.selectedPollId then
		for i = 1, #polls do
			if polls[i].id == self.selectedPollId then
				selectedPoll = polls[i]
				break
			end
		end
	end
	if not selectedPoll then
		selectedPoll = polls[1]
		self.selectedPollId = selectedPoll.id
	end

	-- Render left poll list
	local listScroll = UI:CreateScrollFrame(listCard, "PluribusHiveVoteListScroll", leftW - 16, bodyH - 36)
	listScroll:SetPoint("TOPLEFT", listCard, "TOPLEFT", 8, -28)
	local ly = -2
	local now = time()
	for idx, p in ipairs(polls) do
		local isOpen = self:IsPollOpen(p, now)
		local isSel = (p.id == selectedPoll.id)
		local tally = self:TallyPoll(p)
		local myB = self:GetMyBallot(p)

		local row = UI:CreateListRow(listScroll.content, leftW - 38, 44, idx, function()
			self.selectedPollId = p.id
			refresh()
		end)
		row:SetPoint("TOPLEFT", listScroll.content, "TOPLEFT", 0, ly)
		if isSel then
			UI:ApplyBackdrop(row, 0.10, 0.22, 0.36, 0.95, 0.22, 0.74, 0.97, 0.95)
		end

		local badge = isOpen and "|cff4ade80OPEN|r" or "|cff94a3b8CLOSED|r"
		local votedTag = myB and " |cff38bdf8[Voted]|r" or (isOpen and " |cfffbbf24[!]|r" or "")
		local l1 = UI:CreateLabel(row, tostring(p.title):sub(1, 28), 0.94, 0.96, 1.0)
		l1:SetPoint("TOPLEFT", row, "TOPLEFT", 7, -4)
		l1:SetPoint("RIGHT", row, "RIGHT", -6, 0)
		if l1.SetWordWrap then l1:SetWordWrap(false) end

		local timeStr = isOpen
			and ((tonumber(p.closesAt) or 0) > 0 and FormatDurationShort(p.closesAt - now) or "No limit")
			or "Done"
		local l2 = UI:CreateLabel(row, string.format("%s · %d votes · %s%s", badge, tally.totalVotes, timeStr, votedTag),
			0.70, 0.78, 0.88, "GameFontHighlightSmall")
		l2:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 7, 4)
		l2:SetPoint("RIGHT", row, "RIGHT", -6, 0)
		if l2.SetWordWrap then l2:SetWordWrap(false) end

		ly = ly - 46
	end
	listScroll.content:SetHeight(math.max(bodyH - 44, math.abs(ly) + 10))

	-- Render right poll detail + interactive ballot
	local p = selectedPoll
	local isOpen = self:IsPollOpen(p, now)
	local tally = self:TallyPoll(p)
	local pollWeight = self:GetPlayerVoteWeight(myName, p)
	local myBallot = self:GetMyBallot(p)
	local canManage = self:CanManagePoll(p, myName)

	local dScroll = UI:CreateScrollFrame(detailCard, "PluribusHiveVoteDetailScroll", rightW - 16, bodyH - 36)
	dScroll:SetPoint("TOPLEFT", detailCard, "TOPLEFT", 8, -28)
	local dc = dScroll.content
	local cw = rightW - 42
	local dy = -4

	local titleLbl = UI:CreateLabel(dc, "|cfff8fafc" .. tostring(p.title) .. "|r", 1, 1, 1, "GameFontNormalLarge")
	titleLbl:SetPoint("TOPLEFT", dc, "TOPLEFT", 4, dy)
	titleLbl:SetWidth(cw - 8)
	if titleLbl.SetJustifyH then titleLbl:SetJustifyH("LEFT") end
	dy = dy - 22

	local statusStr = isOpen
		and ((tonumber(p.closesAt) or 0) > 0 and ("|cff4ade80OPEN|r (" .. FormatDurationShort(p.closesAt - now) .. " left)") or "|cff4ade80OPEN|r (Manual close)")
		or "|cff94a3b8CLOSED|r"
	local modeStr = (p.mode == "split") and "Distribute Votes" or "Weighted Pick"
	local metaStr = string.format("%s · By |cff38bdf8%s|r · %s%s · %d votes (%d voters)",
		statusStr, tostring(p.creator or "?"), modeStr, p.anonymous and " · Secret" or "", tally.totalVotes, tally.voterCount)
	local metaLbl = UI:CreateLabel(dc, metaStr, 0.72, 0.80, 0.90, "GameFontHighlightSmall")
	metaLbl:SetPoint("TOPLEFT", dc, "TOPLEFT", 4, dy)
	metaLbl:SetWidth(cw - 8)
	if metaLbl.SetJustifyH then metaLbl:SetJustifyH("LEFT") end
	dy = dy - 18

	if p.description and p.description ~= "" then
		local descLbl = UI:CreateLabel(dc, "|cffcbd5e1" .. tostring(p.description) .. "|r", 0.80, 0.86, 0.92, "GameFontHighlightSmall")
		descLbl:SetPoint("TOPLEFT", dc, "TOPLEFT", 4, dy)
		descLbl:SetWidth(cw - 8)
		if descLbl.SetJustifyH then descLbl:SetJustifyH("LEFT") end
		dy = dy - 20
	end

	-- Calculate how many of my votes are allocated in this poll
	local myUsed = 0
	if myBallot and type(myBallot.alloc) == "table" then
		for _, v in pairs(myBallot.alloc) do myUsed = myUsed + (tonumber(v) or 0) end
	end

	local hintText
	if not isOpen then
		if #tally.winners == 1 then
			hintText = string.format("|cff4ade80Winner: %s (%d votes, %d%%)|r", tally.winners[1].label, tally.winners[1].votes, math.floor(tally.winners[1].pct + 0.5))
		elseif #tally.winners > 1 then
			local wn = {}
			for _, wObj in ipairs(tally.winners) do table.insert(wn, wObj.label) end
			hintText = "|cfffbbf24Tie: " .. table.concat(wn, " & ") .. " (" .. tally.maxVotes .. " votes each)|r"
		else
			hintText = "|cff94a3b8Closed with no votes cast.|r"
		end
	elseif pollWeight <= 0 then
		hintText = "|cfff87171Your rank has 0 votes for this poll (view only).|r"
	elseif p.mode == "split" then
		hintText = string.format("|cff38bdf8Distribute your %d rank vote%s using + / - (%d/%d used):|r",
			pollWeight, pollWeight == 1 and "" or "s", myUsed, pollWeight)
	else
		hintText = string.format("|cff38bdf8Click an option to cast your %d rank vote%s:|r",
			pollWeight, pollWeight == 1 and "" or "s")
	end

	local hintLbl = UI:CreateLabel(dc, hintText, 0.90, 0.94, 0.98, "GameFontHighlightSmall")
	hintLbl:SetPoint("TOPLEFT", dc, "TOPLEFT", 4, dy - 2)
	dy = dy - 22

	-- Option bars + interactive vote controls
	local winnerSet = {}
	for _, wObj in ipairs(tally.winners) do winnerSet[wObj.index] = true end

	for _, opt in ipairs(tally.options) do
		local optIdx = opt.index
		local myOptVotes = (myBallot and myBallot.alloc and tonumber(myBallot.alloc[optIdx])) or 0
		local isWinner = (not isOpen) and winnerSet[optIdx]
		local barW = (isOpen and p.mode == "split" and pollWeight > 0) and (cw - 74) or (cw - 8)

		local cr, cg, cb = 0.20, 0.55, 0.85
		if isWinner then
			cr, cg, cb = 0.18, 0.72, 0.42
		elseif myOptVotes > 0 then
			cr, cg, cb = 0.55, 0.36, 0.92
		end

		local barHolder = UI:CreateStatusBar(dc, barW, 28, cr, cg, cb)
		barHolder:SetPoint("TOPLEFT", dc, "TOPLEFT", 4, dy)

		local myTag = myOptVotes > 0 and string.format(" |cfffbbf24[+%d]|r", myOptVotes) or ""
		local winTag = isWinner and "|cff4ade80* |r" or ""
		local leftStr = string.format("%s%d. %s%s", winTag, optIdx, opt.label, myTag)
		local rightStr = string.format("%d vote%s (%d%%)", opt.votes, opt.votes == 1 and "" or "s", math.floor(opt.pct + 0.5))
		barHolder:SetBarData(opt.pct, leftStr, rightStr, cr, cg, cb)

		if isOpen and pollWeight > 0 and p.mode ~= "split" then
			barHolder:SetScript("OnClick", function()
				local ok, err = self:CastVote(p.id, optIdx, true)
				if ok then
					UI:ShowNotification(string.format("|cff4ade80Cast %d vote%s for \"%s\"!|r", pollWeight, pollWeight == 1 and "" or "s", opt.label), 2.4)
				elseif err then
					UI:ShowNotification("|cfff87171Could not cast vote (" .. tostring(err) .. ").|r", 2.4)
				end
			end)
		end

		if isOpen and p.mode == "split" and pollWeight > 0 then
			local mBtn = UI:CreateButton(dc, "-", 28, 28, function()
				self:AdjustSplitVote(p.id, optIdx, -1, true)
			end)
			mBtn:SetPoint("LEFT", barHolder, "RIGHT", 4, 0)
			if myOptVotes <= 0 then mBtn:SetAlpha(0.45) end

			local pBtn = UI:CreateButton(dc, "+", 28, 28, function()
				self:AdjustSplitVote(p.id, optIdx, 1, true)
			end, myUsed < pollWeight)
			pBtn:SetPoint("LEFT", mBtn, "RIGHT", 4, 0)
			if myUsed >= pollWeight then pBtn:SetAlpha(0.45) end
		end

		dy = dy - 32

		-- Show voters beneath option unless anonymous
		if not p.anonymous and #opt.voters > 0 then
			local vNames = {}
			for vi = 1, math.min(8, #opt.voters) do
				local vo = opt.voters[vi]
				table.insert(vNames, string.format("%s(%d)", tostring(vo.name), vo.votes))
			end
			if #opt.voters > 8 then
				table.insert(vNames, "+" .. tostring(#opt.voters - 8) .. " more")
			end
			local vLbl = UI:CreateLabel(dc, "|cff64748b  Voters: " .. table.concat(vNames, ", ") .. "|r",
				0.62, 0.70, 0.80, "GameFontHighlightSmall")
			vLbl:SetPoint("TOPLEFT", dc, "TOPLEFT", 6, dy + 2)
			vLbl:SetWidth(cw - 14)
			if vLbl.SetJustifyH then vLbl:SetJustifyH("LEFT") end
			dy = dy - 15
		end
	end

	-- Action buttons bar (Announce in /g, Close Poll, Delete Poll)
	dy = dy - 8
	local actX = 4
	local annBtn = UI:CreateButton(dc, isOpen and "Announce in /g" or "Post Result in /g", 122, 22, function()
		if self:AnnouncePollInGuildChat(p, not isOpen) then
			UI:ShowNotification("|cff4ade80Posted vote summary to Guild Chat.|r", 2.2)
		else
			UI:ShowNotification("|cfffbbf24Join a guild to announce in Guild Chat.|r", 2.4)
		end
	end)
	annBtn:SetPoint("TOPLEFT", dc, "TOPLEFT", actX, dy)
	actX = actX + 128

	if canManage and isOpen then
		local closeBtn = UI:CreateButton(dc, "Close Vote", 88, 22, function()
			self:ClosePoll(p.id, true, false)
			UI:ShowNotification("|cfffbbf24Vote closed.|r", 2.2)
		end)
		closeBtn:SetPoint("TOPLEFT", dc, "TOPLEFT", actX, dy)
		actX = actX + 94
	end

	if canManage then
		local delBtn = UI:CreateButton(dc, "Delete", 64, 22, function()
			self:DeletePoll(p.id, true)
			UI:ShowNotification("|cfff87171Vote deleted.|r", 2.2)
		end)
		delBtn:SetPoint("TOPLEFT", dc, "TOPLEFT", actX, dy)
	end

	dy = dy - 30
	dc:SetHeight(math.max(bodyH - 44, math.abs(dy) + 12))
end

-- ============================================================================
-- SLASH COMMAND HELPER
-- ============================================================================

function PluribusHiveVotes:HandleSlashCommand(args)
	local sub = args and args[1] and tostring(args[1]):lower() or ""
	if sub == "rules" or sub == "ranks" or sub == "config" then
		self:Open("rules")
	elseif sub == "new" or sub == "create" then
		self:Open("create")
	elseif sub == "sync" then
		self:RequestSync(true)
		self:SendSnapshotToPeer(nil)
		if _G.PluribusUtils and _G.PluribusUtils.Info then
			_G.PluribusUtils:Info("Requested Swarm Votes sync with guild.", "Votes")
		end
	else
		self:Open("polls")
	end
end

-- ============================================================================
-- INITIALIZATION & EVENT REGISTRATION
-- ============================================================================

function PluribusHiveVotes:Initialize()
	if self.initialized then return end
	self.initialized = true
	self:GetGuildDB()

	if _G.PluribusHive and _G.PluribusHive.RegisterHandler then
		_G.PluribusHive:RegisterHandler("VOTE_CFG", function(sender, body)
			PluribusHiveVotes:OnReceivePolicy(sender, body)
		end)
		_G.PluribusHive:RegisterHandler("VOTE_NEW", function(sender, body, dist)
			PluribusHiveVotes:OnReceivePoll(sender, body, dist == "WHISPER")
		end)
		_G.PluribusHive:RegisterHandler("VOTE_CAST", function(sender, body, dist)
			PluribusHiveVotes:OnReceiveBallot(sender, body, dist)
		end)
		_G.PluribusHive:RegisterHandler("VOTE_CLOSE", function(sender, body)
			PluribusHiveVotes:OnReceiveClose(sender, body)
		end)
		_G.PluribusHive:RegisterHandler("VOTE_SYNC_REQ", function(sender)
			PluribusHiveVotes:SendSnapshotToPeer(sender)
		end)
	end

	if _G.PluribusMessaging and _G.PluribusMessaging.Subscribe then
		pcall(function()
			_G.PluribusMessaging:Subscribe("HIVE_PEER_REQUESTED_SYNC", function(_, peer)
				if peer and peer ~= "" then
					PluribusHiveVotes:SendSnapshotToPeer(peer)
				end
			end)
		end)
	end

	local f = CreateFrame("Frame")
	pcall(f.RegisterEvent, f, "PLAYER_ENTERING_WORLD")
	pcall(f.RegisterEvent, f, "GUILD_ROSTER_UPDATE")
	f:SetScript("OnEvent", function(_, event)
		if event == "PLAYER_ENTERING_WORLD" then
			if C_Timer and C_Timer.After then
				C_Timer.After(6.0, function()
					if IsInGuild and IsInGuild() then
						PluribusHiveVotes:RequestSync(false)
					end
				end)
			end
		elseif event == "GUILD_ROSTER_UPDATE" then
			PluribusHiveVotes:NotifyUIUpdated()
		end
	end)
end

return PluribusHiveVotes
