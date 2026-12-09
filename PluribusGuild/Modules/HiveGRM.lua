-- ============================================================================
-- Pluribus Roster Chronicle (PluribusGuild) — Guild Lifecycle, Alt Linking & Officer Audit
-- Original clean-room implementation for the Pluribus Suite (GPLv3 License).
--   * Automatic Roster Diff & Persistent Audit Log, Main/Alt Account Linking & Note Sync
--   * Guild/Officer Chat [MainName] Filter, Unit Tooltip Enrichment, Ban List & Safe-Zone Protection
--   * Smart Inactivity Scanner, CSV/TSV/Discord Export & Live Guild P2P Sync via PLBHIVE
-- ============================================================================

PluribusHiveGRM = PluribusHiveGRM or {
	initialized = false,
	frame = nil,
	activeTab = "members", -- members | alts | log | inactive | calendar | export
	searchQuery = "",
	memberFilter = "ALL",  -- ALL | ONLINE | ALTS | SAFE
	sortBy = "rank",       -- rank | name | level | offline | joined
	selectedMember = nil,
	logFilter = "ALL",     -- ALL | JOINLEAVE | RANK | NOTE | LEVEL | OTHER
	exportFormat = "csv",  -- csv | tsv | discord | summary
	pendingKick = nil,
	_birthdayChecked = false,
	_chatFilterHooked = false,
	_lastScanTime = 0,
}
_G.PluribusHiveGRM = PluribusHiveGRM

local MAX_EVENTS = 600
local MAX_BACKUPS = 10

local function ShortName(name)
	if type(name) ~= "string" then return "" end
	local s = name:gsub("%-.+$", ""):gsub("^%s+", ""):gsub("%s+$", "")
	return s
end

local function NormKey(name)
	return ShortName(name):lower()
end

local function TodayStr(ts)
	return date and date("%Y-%m-%d", ts or time()) or "2026-01-01"
end

local function TimestampStr(ts)
	return date and date("%d.%m. %H:%M", ts or time()) or ""
end

local function ParseDateToTime(dateStr)
	if type(dateStr) ~= "string" then return nil end
	local y, m, d = dateStr:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
	if not (y and m and d) then return nil end
	y, m, d = tonumber(y), tonumber(m), tonumber(d)
	if not y or not m or not d or m < 1 or m > 12 or d < 1 or d > 31 then return nil end
	-- Deterministic pure-Lua Gregorian date to Unix timestamp (12:00:00 UTC)
	local yr = (m <= 2) and (y - 1) or y
	local era = math.floor(yr / 400)
	local yoe = yr - era * 400
	local mp = (m > 2) and (m - 3) or (m + 9)
	local doy = math.floor((153 * mp + 2) / 5) + d - 1
	local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
	local daysSinceEpoch = era * 146097 + doe - 719468
	return daysSinceEpoch * 86400 + 43200
end

local function DaysSinceDate(dateStr)
	local t = ParseDateToTime(dateStr)
	if not t then return 0 end
	return math.max(0, math.floor((time() - t) / 86400))
end

local function FormatOfflineDays(days, isOnline)
	if isOnline then return "|cff4ade80Online|r" end
	days = tonumber(days) or 0
	if days <= 0 then return "|cffcbd5e1< 1 Tag|r" end
	if days < 14 then return "|cffcbd5e1" .. days .. "T|r" end
	if days < 30 then return "|cfffbbf24" .. days .. "T|r" end
	if days < 90 then return "|cfff97316" .. days .. "T|r" end
	return "|cfff87171" .. days .. "T|r"
end

local function SanitizePipe(s)
	return tostring(s or ""):gsub("|", "/"):gsub("[\r\n]", " ")
end

local function GetCurrentGuildKey()
	if not IsInGuild or not IsInGuild() then return nil, nil end
	local gName = GetGuildInfo and GetGuildInfo("player")
	if not gName or gName == "" then return nil, nil end
	local realm = (GetRealmName and GetRealmName()) or "Forever"
	return gName .. "-" .. realm, gName
end

-- ============================================================================
-- PERSISTENT PER-GUILD DATABASE
-- ============================================================================
function PluribusHiveGRM:GetRootDB()
	local root
	if _G.PluribusHive and _G.PluribusHive.GetDB then
		root = _G.PluribusHive:GetDB()
	else
		_G.PluribusGRMFallbackDB = _G.PluribusGRMFallbackDB or {}
		root = _G.PluribusGRMFallbackDB
	end
	root.grm = root.grm or {}
	local grm = root.grm
	grm.prefs = grm.prefs or {}
	if grm.prefs.enabled == nil then grm.prefs.enabled = true end
	if grm.prefs.showMainInChat == nil then grm.prefs.showMainInChat = true end
	if grm.prefs.colorMainInChat == nil then grm.prefs.colorMainInChat = true end
	if grm.prefs.showInTooltips == nil then grm.prefs.showInTooltips = true end
	if grm.prefs.announceChanges == nil then grm.prefs.announceChanges = true end
	if grm.prefs.announceBirthdays == nil then grm.prefs.announceBirthdays = true end
	if grm.prefs.autoDetectAltsFromNotes == nil then grm.prefs.autoDetectAltsFromNotes = true end
	if grm.prefs.autoSyncGuild == nil then grm.prefs.autoSyncGuild = true end
	if grm.prefs.inactivityDays == nil then grm.prefs.inactivityDays = 30 end
	if grm.prefs.inactivityCountMain == nil then grm.prefs.inactivityCountMain = true end
	if grm.prefs.confirmBeforeKick == nil then grm.prefs.confirmBeforeKick = true end
	grm.guilds = grm.guilds or {}
	return grm
end

function PluribusHiveGRM:GetGuildDB()
	local grm = self:GetRootDB()
	local gKey, gName = GetCurrentGuildKey()
	if not gKey then return nil, grm.prefs end
	if not grm.guilds[gKey] then
		grm.guilds[gKey] = {
			name = gName,
			initialized = false,
			members = {},   -- [lowerName] = member record
			former = {},    -- [lowerName] = departed member record
			events = {},    -- newest-first audit log
			banList = {},   -- [lowerName] = { name, reason, bannedBy, date, ts }
			backups = {},   -- snapshot history
		}
	end
	local gdb = grm.guilds[gKey]
	gdb.name = gName or gdb.name
	gdb.members = gdb.members or {}
	gdb.former = gdb.former or {}
	gdb.events = gdb.events or {}
	gdb.banList = gdb.banList or {}
	gdb.backups = gdb.backups or {}
	return gdb, grm.prefs
end

-- ============================================================================
-- AUDIT LOG & CHAT ANNOUNCEMENTS
-- ============================================================================
function PluribusHiveGRM:LogEvent(kind, memberName, detail, announce)
	local gdb, prefs = self:GetGuildDB()
	if not gdb then return end
	local now = time()
	local entry = {
		ts = now,
		dateStr = TimestampStr(now),
		kind = kind or "INFO",
		member = ShortName(memberName or ""),
		detail = tostring(detail or ""),
	}
	table.insert(gdb.events, 1, entry)
	while #gdb.events > MAX_EVENTS do
		table.remove(gdb.events)
	end

	if announce and prefs.announceChanges ~= false and _G.PluribusUtils and _G.PluribusUtils.Info then
		local tagColor = "|cff38bdf8"
		if kind == "JOIN" or kind == "PROMOTE" then tagColor = "|cff4ade80"
		elseif kind == "LEAVE" or kind == "DEMOTE" or kind == "BAN" then tagColor = "|cfff87171"
		elseif kind == "REJOIN" or kind == "BIRTHDAY" or kind == "ANNIVERSARY" then tagColor = "|cfffbbf24" end
		_G.PluribusUtils:Info(string.format("%s[GRM %s]|r %s: %s", tagColor, tostring(kind), entry.member, entry.detail), "GRM")
	end
end

-- ============================================================================
-- MAIN / ALT LINKING, FAMILY RESOLUTION & AUTO-DETECTION
-- ============================================================================
function PluribusHiveGRM:GetMember(name)
	local gdb = self:GetGuildDB()
	if not gdb or not name then return nil end
	return gdb.members[NormKey(name)]
end

local function RequestGuildRoster()
	if GuildRoster then
		pcall(GuildRoster)
	elseif C_GuildInfo and C_GuildInfo.GuildRoster then
		pcall(C_GuildInfo.GuildRoster)
	end
end

function PluribusHiveGRM:GetMainName(memberName)
	local gdb = self:GetGuildDB()
	if not gdb or not memberName or memberName == "" then return nil end
	local key = NormKey(memberName)
	local cur = gdb.members[key]
	if not cur or not cur.mainName or cur.mainName == "" then return nil end

	-- Fast path: direct 1-hop alt -> main (zero table allocations)
	local nextKey = NormKey(cur.mainName)
	if nextKey == key then return nil end
	local parent = gdb.members[nextKey]
	if not parent or not parent.mainName or parent.mainName == "" then
		return parent and parent.name or cur.mainName
	end

	-- Multi-hop chain resolution with cycle detection
	local seen = { [key] = true, [nextKey] = true }
	cur = parent
	while cur and cur.mainName and cur.mainName ~= "" do
		nextKey = NormKey(cur.mainName)
		if seen[nextKey] then break end
		seen[nextKey] = true
		parent = gdb.members[nextKey]
		if parent and parent.mainName and parent.mainName ~= "" then
			cur = parent
		else
			return parent and parent.name or cur.mainName
		end
	end
	return nil
end

local EMPTY_ALTS = {}

function PluribusHiveGRM:InvalidateAltIndex()
	self._altIndex = nil
	self._altIndexGdb = nil
end

function PluribusHiveGRM:RebuildAltIndex(gdb)
	local idx = {}
	if gdb and type(gdb.members) == "table" then
		for k, m in pairs(gdb.members) do
			local resolved = self:GetMainName(m.name)
			if resolved then
				local rootKey = NormKey(resolved)
				if rootKey ~= "" and rootKey ~= k then
					local bucket = idx[rootKey]
					if not bucket then
						bucket = {}
						idx[rootKey] = bucket
					end
					bucket[#bucket + 1] = m
				end
			end
		end
		for _, bucket in pairs(idx) do
			if #bucket > 1 then
				table.sort(bucket, function(a, b) return (a.name or "") < (b.name or "") end)
			end
		end
	end
	self._altIndex = idx
	self._altIndexGdb = gdb
	return idx
end

function PluribusHiveGRM:GetAltsOf(mainName)
	local gdb = self:GetGuildDB()
	if not gdb or not mainName or mainName == "" then return {} end
	local mKey = NormKey(mainName)
	if not self._altIndex or self._altIndexGdb ~= gdb then
		self:RebuildAltIndex(gdb)
	end
	return self._altIndex[mKey] or EMPTY_ALTS
end

function PluribusHiveGRM:LinkAlt(altName, mainName, broadcast, isAuto)
	local gdb, prefs = self:GetGuildDB()
	if not gdb then return false end
	local aKey = NormKey(altName)
	local mKey = NormKey(mainName)
	if aKey == "" or mKey == "" or aKey == mKey then return false end
	local alt = gdb.members[aKey]
	if not alt then return false end
	if isAuto and alt.mainManual then return false end

	-- Resolve root main so chains flatten cleanly
	local rootMain = self:GetMainName(mainName) or (gdb.members[mKey] and gdb.members[mKey].name) or ShortName(mainName)
	if NormKey(rootMain) == aKey then return false end

	if alt.mainName and NormKey(alt.mainName) == NormKey(rootMain) then
		return false
	end

	alt.mainName = rootMain
	alt.mainManual = not isAuto
	alt.updatedAt = time()
	self:InvalidateAltIndex()

	if _G.PluribusCharacterManager and _G.PluribusCharacterManager.LinkCharacterToMain then
		pcall(_G.PluribusCharacterManager.LinkCharacterToMain, _G.PluribusCharacterManager, alt.name, rootMain)
	end

	if not isAuto then
		self:LogEvent("ALT", alt.name, "Als Twink verknüpft mit Main: " .. rootMain, false)
	end

	if broadcast ~= false and prefs.autoSyncGuild ~= false and _G.PluribusHive and _G.PluribusHive.SendNormal then
		local payload = string.format("%s|%s|%d", SanitizePipe(alt.name), SanitizePipe(rootMain), alt.updatedAt)
		_G.PluribusHive:SendNormal("GRM_ALT", payload, "GUILD")
	end
	return true
end

function PluribusHiveGRM:UnlinkAlt(altName, broadcast)
	local gdb, prefs = self:GetGuildDB()
	if not gdb then return false end
	local alt = gdb.members[NormKey(altName)]
	if not alt or not alt.mainName then return false end
	local oldMain = alt.mainName
	alt.mainName = nil
	alt.mainManual = true
	alt.updatedAt = time()
	self:InvalidateAltIndex()
	self:LogEvent("ALT", alt.name, "Twink-Verknüpfung gelöst (vorher: " .. tostring(oldMain) .. ")", false)
	if broadcast ~= false and prefs.autoSyncGuild ~= false and _G.PluribusHive and _G.PluribusHive.SendNormal then
		local payload = string.format("%s||%d", SanitizePipe(alt.name), alt.updatedAt)
		_G.PluribusHive:SendNormal("GRM_ALT", payload, "GUILD")
	end
	return true
end

function PluribusHiveGRM:PromoteAltToMain(altName, broadcast)
	local gdb = self:GetGuildDB()
	if not gdb then return false end
	local alt = gdb.members[NormKey(altName)]
	if not alt then return false end
	local oldMainName = self:GetMainName(alt.name)
	if not oldMainName then return false end
	local oldMain = gdb.members[NormKey(oldMainName)]
	local siblings = {}
	for _, s in ipairs(self:GetAltsOf(oldMainName)) do
		siblings[#siblings + 1] = s
	end

	alt.mainName = nil
	alt.mainManual = true
	alt.updatedAt = time()
	self:InvalidateAltIndex()
	if oldMain then
		self:LinkAlt(oldMain.name, alt.name, broadcast, false)
	end
	for _, s in ipairs(siblings) do
		if NormKey(s.name) ~= NormKey(alt.name) then
			self:LinkAlt(s.name, alt.name, broadcast, false)
		end
	end
	self:LogEvent("ALT", alt.name, "Zum neuen Main befördert (vorher: " .. oldMainName .. ")", true)
	return true
end

local function GetPlayerGuildRankIndex()
	if GetGuildInfo then
		local ok, _, _, rankIdx = pcall(GetGuildInfo, "player")
		if ok and type(rankIdx) == "number" then
			return rankIdx
		end
	end
	return nil
end

function PluribusHiveGRM:CanEditMemberPublicNote()
	if CanEditPublicNote then
		local ok, allowed = pcall(CanEditPublicNote)
		return ok and allowed == true
	end
	local myRank = GetPlayerGuildRankIndex()
	return myRank ~= nil and myRank <= 1
end

function PluribusHiveGRM:CanEditMemberOfficerNote()
	if CanEditOfficerNote then
		local ok, allowed = pcall(CanEditOfficerNote)
		return ok and allowed == true
	end
	local myRank = GetPlayerGuildRankIndex()
	return myRank ~= nil and myRank <= 1
end

function PluribusHiveGRM:SetMemberPublicNote(rosterIndex, noteText)
	if not rosterIndex or not self:CanEditMemberPublicNote() then return false end
	local fn = GuildRosterSetPublicNote or GuildSetPublicNote
	if not fn then return false end
	local ok = pcall(fn, rosterIndex, tostring(noteText or ""))
	return ok == true
end

function PluribusHiveGRM:SetMemberOfficerNote(rosterIndex, noteText)
	if not rosterIndex or not self:CanEditMemberOfficerNote() then return false end
	local fn = GuildRosterSetOfficerNote or GuildSetOfficerNote
	if not fn then return false end
	local ok = pcall(fn, rosterIndex, tostring(noteText or ""))
	return ok == true
end

function PluribusHiveGRM:CanPromoteMember(targetRankIndex)
	if CanGuildPromote then
		local ok, allowed = pcall(CanGuildPromote)
		return ok and allowed == true
	end
	local myRank = GetPlayerGuildRankIndex()
	if myRank == nil or myRank > 1 then return false end
	if type(targetRankIndex) == "number" and targetRankIndex <= myRank then return false end
	return true
end

function PluribusHiveGRM:CanDemoteMember(targetRankIndex)
	if CanGuildDemote then
		local ok, allowed = pcall(CanGuildDemote)
		return ok and allowed == true
	end
	local myRank = GetPlayerGuildRankIndex()
	if myRank == nil or myRank > 1 then return false end
	if type(targetRankIndex) == "number" and targetRankIndex <= myRank then return false end
	return true
end

function PluribusHiveGRM:PromoteMember(memberName, targetRankIndex)
	if not memberName or not self:CanPromoteMember(targetRankIndex) then return false end
	local fn = GuildPromote or (C_GuildInfo and C_GuildInfo.Promote)
	if not fn then return false end
	local ok = pcall(fn, memberName)
	return ok == true
end

function PluribusHiveGRM:DemoteMember(memberName, targetRankIndex)
	if not memberName or not self:CanDemoteMember(targetRankIndex) then return false end
	local fn = GuildDemote or (C_GuildInfo and C_GuildInfo.Demote)
	if not fn then return false end
	local ok = pcall(fn, memberName)
	return ok == true
end

function PluribusHiveGRM:AutoDetectAltsFromNotes()
	local gdb = self:GetGuildDB()
	if not gdb then return 0 end
	local linked = 0
	local patterns = {
		"alt%s+of%s+([%a\195\128-\195\191]+)",
		"alt%s*[:%-]%s*([%a\195\128-\195\191]+)",
		"twink%s+von%s+([%a\195\128-\195\191]+)",
		"twink%s*[:%-]%s*([%a\195\128-\195\191]+)",
		"main%s*[:%-]%s*([%a\195\128-\195\191]+)",
		"%[([%a\195\128-\195\191]+)%]",
		"%(([%a\195\128-\195\191]+)%)",
	}
	for k, m in pairs(gdb.members) do
		if not m.mainName and not m.mainManual then
			local combined = (tostring(m.note or "") .. " " .. tostring(m.officerNote or "")):lower()
			if combined ~= " " then
				for _, pat in ipairs(patterns) do
					local candidate = combined:match(pat)
					if candidate and #candidate >= 3 and candidate ~= k and gdb.members[candidate] then
						if self:LinkAlt(m.name, gdb.members[candidate].name, false, true) then
							linked = linked + 1
						end
						break
					end
				end
			end
		end
	end
	return linked
end

function PluribusHiveGRM:SyncCustomNoteToAlts(memberName)
	local gdb = self:GetGuildDB()
	if not gdb then return 0 end
	local src = gdb.members[NormKey(memberName)]
	if not src then return 0 end
	local rootName = self:GetMainName(src.name) or src.name
	local root = gdb.members[NormKey(rootName)]
	local noteText = src.customNote or ""
	local count = 0
	if root and NormKey(root.name) ~= NormKey(src.name) then
		root.customNote = noteText
		self:BroadcastMemberMeta(root)
		count = count + 1
	end
	for _, alt in ipairs(self:GetAltsOf(rootName)) do
		if NormKey(alt.name) ~= NormKey(src.name) then
			alt.customNote = noteText
			self:BroadcastMemberMeta(alt)
			count = count + 1
		end
	end
	return count
end

-- ============================================================================
-- BAN LIST & REJOIN PROTECTION
-- ============================================================================
function PluribusHiveGRM:IsBanned(memberName)
	local gdb = self:GetGuildDB()
	if not gdb or not memberName then return nil end
	local direct = gdb.banList[NormKey(memberName)]
	if direct then return direct, false end
	local main = self:GetMainName(memberName)
	if main and gdb.banList[NormKey(main)] then
		return gdb.banList[NormKey(main)], true
	end
	return nil
end

function PluribusHiveGRM:AddToBanList(memberName, reason, broadcast)
	local gdb, prefs = self:GetGuildDB()
	if not gdb then return false end
	local clean = ShortName(memberName)
	if clean == "" then return false end
	local key = NormKey(clean)
	local me = UnitName and UnitName("player") or "Officer"
	local entry = {
		name = clean,
		reason = tostring(reason or "Kein Grund angegeben"):sub(1, 140),
		bannedBy = ShortName(me),
		date = TodayStr(),
		ts = time(),
	}
	gdb.banList[key] = entry
	self:LogEvent("BAN", clean, "Auf Ban-Liste gesetzt: " .. entry.reason, true)
	if broadcast ~= false and prefs.autoSyncGuild ~= false and _G.PluribusHive and _G.PluribusHive.SendNormal then
		local payload = string.format("ADD|%s|%s|%s|%d", SanitizePipe(clean), SanitizePipe(entry.reason), SanitizePipe(entry.bannedBy), entry.ts)
		_G.PluribusHive:SendNormal("GRM_BAN", payload, "GUILD")
	end
	return true
end

function PluribusHiveGRM:RemoveFromBanList(memberName, broadcast)
	local gdb, prefs = self:GetGuildDB()
	if not gdb then return false end
	local clean = ShortName(memberName)
	local key = NormKey(clean)
	if not gdb.banList[key] then return false end
	gdb.banList[key] = nil
	self:LogEvent("BAN", clean, "Von der Ban-Liste entfernt", false)
	if broadcast ~= false and prefs.autoSyncGuild ~= false and _G.PluribusHive and _G.PluribusHive.SendNormal then
		_G.PluribusHive:SendNormal("GRM_BAN", "DEL|" .. SanitizePipe(clean) .. "|||" .. tostring(time()), "GUILD")
	end
	return true
end

-- ============================================================================
-- METADATA SYNC & ROSTER BACKUP SNAPSHOTS
-- ============================================================================
function PluribusHiveGRM:BroadcastMemberMeta(m)
	local _, prefs = self:GetGuildDB()
	if not m or not prefs or prefs.autoSyncGuild == false then return end
	if not _G.PluribusHive or not _G.PluribusHive.SendBackground then return end
	m.updatedAt = time()
	local payload = string.format("%s|%s|%s|%d|%s|%d",
		SanitizePipe(m.name),
		SanitizePipe(m.joinDate or ""),
		SanitizePipe(m.birthday or ""),
		m.safe and 1 or 0,
		SanitizePipe(m.customNote or ""):sub(1, 90),
		m.updatedAt)
	_G.PluribusHive:SendBackground("GRM_META", payload, "GRM_M_" .. NormKey(m.name), "GUILD")
end

function PluribusHiveGRM:SyncFullGuildData()
	local gdb, prefs = self:GetGuildDB()
	if not gdb or not prefs or not _G.PluribusHive or not _G.PluribusHive.SendBackground then return 0 end
	local sent = 0
	for _, m in pairs(gdb.members) do
		if m.mainName and m.mainName ~= "" then
			local p = string.format("%s|%s|%d", SanitizePipe(m.name), SanitizePipe(m.mainName), m.updatedAt or time())
			_G.PluribusHive:SendBackground("GRM_ALT", p, "GRM_A_" .. NormKey(m.name), "GUILD")
			sent = sent + 1
		end
		if (m.customNote and m.customNote ~= "") or (m.birthday and m.birthday ~= "") or m.safe then
			self:BroadcastMemberMeta(m)
			sent = sent + 1
		end
	end
	for _, b in pairs(gdb.banList) do
		local p = string.format("ADD|%s|%s|%s|%d", SanitizePipe(b.name), SanitizePipe(b.reason), SanitizePipe(b.bannedBy), b.ts or time())
		_G.PluribusHive:SendBackground("GRM_BAN", p, "GRM_B_" .. NormKey(b.name), "GUILD")
		sent = sent + 1
	end
	return sent
end

function PluribusHiveGRM:CreateBackupSnapshot(label)
	local gdb = self:GetGuildDB()
	if not gdb then return nil end
	local total, online, alts = 0, 0, 0
	for _, m in pairs(gdb.members) do
		total = total + 1
		if m.isOnline then online = online + 1 end
		if m.mainName and m.mainName ~= "" then alts = alts + 1 end
	end
	local snap = {
		ts = time(),
		dateStr = TimestampStr(time()),
		label = tostring(label or "Manuelles Backup"),
		total = total,
		online = online,
		alts = alts,
	}
	table.insert(gdb.backups, 1, snap)
	while #gdb.backups > MAX_BACKUPS do
		table.remove(gdb.backups)
	end
	return snap
end

-- ============================================================================
-- FULL ROSTER SCAN & DIFF ENGINE (Joins, Rejoins, Leaves, Ranks, Notes, Levels)
-- ============================================================================
local function GetMemberOfflineDays(index, isOnline)
	if isOnline then return 0 end
	if GetGuildRosterLastOnline then
		local years, months, days, hours = GetGuildRosterLastOnline(index)
		if years then
			return math.floor((years or 0) * 365 + (months or 0) * 30 + (days or 0) + ((hours or 0) / 24))
		end
	end
	return 0
end

function PluribusHiveGRM:ScanRoster(isManual)
	if not IsInGuild or not IsInGuild() then return false end
	local gdb, prefs = self:GetGuildDB()
	if not gdb or prefs.enabled == false then return false end

	local total = (GetNumGuildMembers and GetNumGuildMembers()) or 0
	if total <= 0 then
		RequestGuildRoster()
		return false
	end

	local now = time()
	if not isManual and (now - (self._lastScanTime or 0)) < 1 then return false end
	self._lastScanTime = now

	local firstRun = not gdb.initialized
	local present = {}
	local today = TodayStr(now)

	for i = 1, total do
		local fullName, rank, rankIndex, level, classLoc, zone, note, officerNote, isOnline, status, classFile, _, _, _, _, _, guid = GetGuildRosterInfo(i)
		if fullName and fullName ~= "" then
			local short = ShortName(fullName)
			local key = NormKey(short)
			present[key] = true
			local offDays = GetMemberOfflineDays(i, isOnline)
			local existing = gdb.members[key]

			if not existing then
				local prevFormer = gdb.former[key]
				local rec = {
					rosterIndex = i,
					name = short,
					fullName = fullName,
					class = classFile or "WARRIOR",
					classLocalized = classLoc or classFile or "",
					level = tonumber(level) or 1,
					rank = rank or "Member",
					rankIndex = tonumber(rankIndex) or 9,
					note = note or "",
					officerNote = officerNote or "",
					zone = zone or "",
					isOnline = isOnline == true,
					status = status or 0,
					lastOnlineDays = offDays,
					lastSeen = isOnline and now or (now - offDays * 86400),
					joinDate = today,
					promoDate = today,
					birthday = prevFormer and prevFormer.birthday or "",
					customNote = prevFormer and prevFormer.customNote or "",
					mainName = prevFormer and prevFormer.mainName or nil,
					safe = false,
					guid = guid,
					updatedAt = now,
				}
				gdb.members[key] = rec

				if not firstRun then
					if prevFormer then
						local detail = string.format("Wieder beigetreten! (Ausgetreten am %s als %s%s)",
							prevFormer.leftDate or "?", prevFormer.rank or "?",
							(prevFormer.reason and prevFormer.reason ~= "") and (" — Grund: " .. prevFormer.reason) or "")
						self:LogEvent("REJOIN", short, detail, true)
						gdb.former[key] = nil
					else
						self:LogEvent("JOIN", short, string.format("Der Gilde beigetreten (Lv %d %s · %s)", rec.level, rec.classLocalized, rec.rank), true)
					end

					-- Check Ban List immediately on join!
					local banRec, viaMain = self:IsBanned(short)
					if banRec then
						local warnTxt = string.format("BAN-LISTEN-ALARM: %s%s ist beigetreten! Grund: %s",
							short, viaMain and (" (Twink von " .. banRec.name .. ")") or "", banRec.reason or "?")
						self:LogEvent("BAN", short, warnTxt, true)
						if _G.PluribusUIFramework then
							_G.PluribusUIFramework:ShowNotification("|cfff87171" .. warnTxt .. "|r", 6.0)
						end
					end
				end
			else
				existing.rosterIndex = i
				existing.fullName = fullName
				existing.class = classFile or existing.class
				existing.classLocalized = classLoc or existing.classLocalized
				existing.zone = zone or existing.zone
				existing.isOnline = isOnline == true
				existing.status = status or 0
				existing.lastOnlineDays = offDays
				if isOnline then existing.lastSeen = now end
				if guid then existing.guid = guid end

				local newLvl = tonumber(level) or existing.level
				if not firstRun and newLvl > (existing.level or 0) then
					self:LogEvent("LEVEL", short, string.format("Levelaufstieg: %d -> %d", existing.level or 0, newLvl), false)
				end
				existing.level = newLvl

				local newRankIdx = tonumber(rankIndex) or existing.rankIndex
				if not firstRun and existing.rankIndex ~= nil and newRankIdx ~= existing.rankIndex then
					if newRankIdx < existing.rankIndex then
						self:LogEvent("PROMOTE", short, string.format("Befördert: %s -> %s", existing.rank or "?", rank or "?"), true)
					else
						self:LogEvent("DEMOTE", short, string.format("Degradiert: %s -> %s", existing.rank or "?", rank or "?"), true)
					end
					existing.promoDate = today
				end
				existing.rank = rank or existing.rank
				existing.rankIndex = newRankIdx

				local newNote = note or ""
				if not firstRun and existing.note ~= nil and newNote ~= existing.note then
					self:LogEvent("NOTE", short, string.format("Notiz: '%s' -> '%s'", existing.note, newNote), false)
				end
				existing.note = newNote

				local newONote = officerNote or ""
				if not firstRun and existing.officerNote ~= nil and newONote ~= existing.officerNote and (CanViewOfficerNote and CanViewOfficerNote()) then
					self:LogEvent("ONOTE", short, string.format("Offiziersnotiz: '%s' -> '%s'", existing.officerNote, newONote), false)
				end
				if CanViewOfficerNote and CanViewOfficerNote() then
					existing.officerNote = newONote
				end
			end
		end
	end

	-- Detect members who left or were kicked since last scan
	if not firstRun then
		for key, oldRec in pairs(gdb.members) do
			if not present[key] then
				gdb.former[key] = {
					name = oldRec.name,
					class = oldRec.class,
					level = oldRec.level,
					rank = oldRec.rank,
					note = oldRec.note,
					officerNote = oldRec.officerNote,
					joinDate = oldRec.joinDate,
					leftDate = today,
					birthday = oldRec.birthday,
					customNote = oldRec.customNote,
					mainName = oldRec.mainName,
					reason = "",
				}
				gdb.members[key] = nil
				self:LogEvent("LEAVE", oldRec.name, string.format("Hat die Gilde verlassen / entfernt (Lv %d %s · %s)", oldRec.level or 0, oldRec.classLocalized or oldRec.class or "", oldRec.rank or "?"), true)
			end
		end
	else
		gdb.initialized = true
		self:CreateBackupSnapshot("Erst-Scan")
	end

	if prefs.autoDetectAltsFromNotes ~= false then
		self:AutoDetectAltsFromNotes()
	end

	if not self._birthdayChecked then
		self._birthdayChecked = true
		self:CheckBirthdaysAndAnniversaries()
	end

	self:InvalidateAltIndex()
	self:RefreshUI()
	return true
end

-- ============================================================================
-- BIRTHDAYS & GUILD ANNIVERSARIES
-- ============================================================================
function PluribusHiveGRM:GetUpcomingMilestones()
	local gdb = self:GetGuildDB()
	if not gdb then return {} end
	local todayMD = date and date("%d.%m.") or ""
	local curMonth = tonumber(date and date("%m") or 1)
	local curDay = tonumber(date and date("%d") or 1)
	local curYear = tonumber(date and date("%Y") or 2026)
	local items = {}

	for _, m in pairs(gdb.members) do
		-- Birthday (format DD.MM.)
		if m.birthday and m.birthday ~= "" then
			local bd, bm = m.birthday:match("^(%d%d?)%.(%d%d?)")
			if bd and bm then
				local dNum, mNum = tonumber(bd), tonumber(bm)
				local isToday = (dNum == curDay and mNum == curMonth)
				local diff = (mNum - curMonth) * 30 + (dNum - curDay)
				if diff < 0 then diff = diff + 365 end
				if isToday or diff <= 30 then
					table.insert(items, {
						kind = "BIRTHDAY",
						member = m,
						daysAway = isToday and 0 or diff,
						label = string.format("Geburtstag (%02d.%02d.)", dNum, mNum),
					})
				end
			end
		end
		-- Guild Anniversary (from joinDate YYYY-MM-DD)
		if m.joinDate and m.joinDate ~= "" then
			local jy, jm, jd = m.joinDate:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
			if jy and jm and jd then
				local yNum, mNum, dNum = tonumber(jy), tonumber(jm), tonumber(jd)
				local years = curYear - yNum
				if years >= 1 then
					local isToday = (dNum == curDay and mNum == curMonth)
					local diff = (mNum - curMonth) * 30 + (dNum - curDay)
					if diff < 0 then diff = diff + 365 end
					if isToday or diff <= 30 then
						table.insert(items, {
							kind = "ANNIVERSARY",
							member = m,
							daysAway = isToday and 0 or diff,
							label = string.format("%d-jähriges Gilden-Jubiläum (%02d.%02d.)", years, dNum, mNum),
						})
					end
				end
			end
		end
	end
	table.sort(items, function(a, b) return a.daysAway < b.daysAway end)
	return items
end

function PluribusHiveGRM:CheckBirthdaysAndAnniversaries()
	local _, prefs = self:GetGuildDB()
	if not prefs or prefs.announceBirthdays == false then return end
	local items = self:GetUpcomingMilestones()
	for _, it in ipairs(items) do
		if it.daysAway == 0 then
			self:LogEvent(it.kind, it.member.name, "HEUTE: " .. it.label .. "!", true)
		end
	end
end

-- ============================================================================
-- SMART INACTIVITY EVALUATION (Main-Activity Aware + Safe-Zone)
-- ============================================================================
function PluribusHiveGRM:GetEffectiveOfflineDays(m)
	local _, prefs = self:GetGuildDB()
	local days = m.isOnline and 0 or (tonumber(m.lastOnlineDays) or 0)
	if prefs and prefs.inactivityCountMain ~= false then
		local mainName = self:GetMainName(m.name)
		if mainName then
			local mainRec = self:GetMember(mainName)
			if mainRec then
				local mainDays = mainRec.isOnline and 0 or (tonumber(mainRec.lastOnlineDays) or 0)
				if mainDays < days then days = mainDays end
			end
		end
	end
	return days
end

function PluribusHiveGRM:GetInactiveMembers(minDays, includeSafe)
	local gdb, prefs = self:GetGuildDB()
	if not gdb then return {} end
	minDays = tonumber(minDays) or (prefs and prefs.inactivityDays) or 30
	local list = {}
	for _, m in pairs(gdb.members) do
		if includeSafe or not m.safe then
			local eff = self:GetEffectiveOfflineDays(m)
			if eff >= minDays then
				table.insert(list, { member = m, effectiveDays = eff })
			end
		end
	end
	table.sort(list, function(a, b) return a.effectiveDays > b.effectiveDays end)
	return list
end

-- ============================================================================
-- TOOLTIP INTEGRATION FOR PLAYER UNITS (Called by HiveTooltips.lua)
-- ============================================================================
function PluribusHiveGRM:GetPlayerTooltipLines(unitName)
	local gdb, prefs = self:GetGuildDB()
	if not gdb or not prefs or prefs.enabled == false or prefs.showInTooltips == false then
		return nil
	end
	local clean = ShortName(unitName)
	if clean == "" then return nil end

	local lines = {}
	local banRec, viaMain = self:IsBanned(clean)
	if banRec then
		table.insert(lines, {
			left = "|cfff87171GRM BAN-LISTE:|r",
			right = "|cfffca5a5" .. tostring(banRec.reason or "Gesperrt") .. (viaMain and (" (Main: " .. banRec.name .. ")") or "") .. "|r",
		})
	end

	local m = gdb.members[NormKey(clean)]
	if not m then
		return #lines > 0 and lines or nil
	end

	local mainName = self:GetMainName(m.name)
	if mainName then
		table.insert(lines, {
			left = "|cff38bdf8GRM Main:|r",
			right = "|cffe2e8f0" .. mainName .. "|r",
		})
	else
		local alts = self:GetAltsOf(m.name)
		if #alts > 0 then
			local names = {}
			for i = 1, math.min(3, #alts) do table.insert(names, alts[i].name) end
			if #alts > 3 then table.insert(names, "+" .. (#alts - 3)) end
			table.insert(lines, {
				left = "|cff38bdf8GRM Twinks (" .. #alts .. "):|r",
				right = "|cffcbd5e1" .. table.concat(names, ", ") .. "|r",
			})
		end
	end

	local daysIn = DaysSinceDate(m.joinDate)
	local joinStr = (m.joinDate and m.joinDate ~= "") and string.format(" · seit %s (%dT)", m.joinDate, daysIn) or ""
	local safeTag = m.safe and " |cff4ade80[Safe]|r" or ""
	table.insert(lines, {
		left = "|cff94a3b8GRM Gilde:|r",
		right = "|cffe2e8f0" .. tostring(m.rank or "Mitglied") .. joinStr .. "|r" .. safeTag,
	})

	if m.customNote and m.customNote ~= "" then
		table.insert(lines, {
			left = "|cfffbbf24GRM Notiz:|r",
			right = "|cfffef08a" .. tostring(m.customNote):sub(1, 54) .. "|r",
		})
	end

	return lines
end

-- ============================================================================
-- EXPORT GENERATOR (CSV / TSV / Discord Markdown / Summary)
-- ============================================================================
function PluribusHiveGRM:BuildExportText(fmt)
	local gdb = self:GetGuildDB()
	if not gdb then return "Keine Gilde aktiv." end
	local rows = {}
	for _, m in pairs(gdb.members) do table.insert(rows, m) end
	table.sort(rows, function(a, b)
		if (a.rankIndex or 9) ~= (b.rankIndex or 9) then return (a.rankIndex or 9) < (b.rankIndex or 9) end
		return (a.name or "") < (b.name or "")
	end)

	fmt = fmt or self.exportFormat or "csv"
	local out = {}
	if fmt == "csv" or fmt == "tsv" then
		local sep = (fmt == "tsv") and "\t" or ","
		table.insert(out, table.concat({ "Name", "Main", "Klasse", "Level", "Rang", "Beitritt", "OfflineTage", "Safe", "Geburtstag", "Notiz", "GRMNotiz" }, sep))
		local function esc(v)
			local s = tostring(v or ""):gsub("[\r\n]", " ")
			if fmt == "csv" and (s:find(",") or s:find('"')) then
				s = '"' .. s:gsub('"', '""') .. '"'
			end
			return s
		end
		for _, m in ipairs(rows) do
			local mainN = self:GetMainName(m.name) or "MAIN"
			table.insert(out, table.concat({
				esc(m.name), esc(mainN), esc(m.class), esc(m.level), esc(m.rank),
				esc(m.joinDate), esc(m.isOnline and 0 or (m.lastOnlineDays or 0)),
				esc(m.safe and "Ja" or "Nein"), esc(m.birthday), esc(m.note), esc(m.customNote)
			}, sep))
		end
	elseif fmt == "discord" then
		table.insert(out, "**" .. tostring(gdb.name or "Gilde") .. "** (" .. #rows .. " Mitglieder · Export " .. TodayStr() .. ")")
		table.insert(out, "```")
		table.insert(out, string.format("%-14s %-12s %-4s %-14s %-12s %s", "Name", "Main", "Lvl", "Rang", "Beitritt", "Notiz"))
		table.insert(out, string.rep("-", 72))
		for _, m in ipairs(rows) do
			local mainN = self:GetMainName(m.name) or "-"
			table.insert(out, string.format("%-14s %-12s %-4d %-14s %-12s %s",
				tostring(m.name):sub(1, 14), mainN:sub(1, 12), m.level or 0,
				tostring(m.rank or ""):sub(1, 14), tostring(m.joinDate or ""), tostring(m.note or ""):sub(1, 20)))
		end
		table.insert(out, "```")
	else
		local mains, alts, banned = 0, 0, 0
		for _, m in ipairs(rows) do
			if self:GetMainName(m.name) then alts = alts + 1 else mains = mains + 1 end
		end
		for _ in pairs(gdb.banList) do banned = banned + 1 end
		table.insert(out, string.format("Gilde: %s (%s)", tostring(gdb.name or "?"), TodayStr()))
		table.insert(out, string.format("Mitglieder: %d (Mains: %d · Twinks: %d · Ban-Liste: %d)", #rows, mains, alts, banned))
		table.insert(out, "Letzte 15 Ereignisse:")
		for i = 1, math.min(15, #gdb.events) do
			local ev = gdb.events[i]
			table.insert(out, string.format("[%s] [%s] %s: %s", ev.dateStr or "", ev.kind or "", ev.member or "", ev.detail or ""))
		end
	end
	return table.concat(out, "\n")
end

-- ============================================================================
-- SAFE GUILD & OFFICER CHAT FILTER ([MainName] Tag for Alts!)
-- ============================================================================
function PluribusHiveGRM:InstallChatFilter()
	if self._chatFilterHooked or not ChatFrame_AddMessageEventFilter then return end
	self._chatFilterHooked = true

	local function GuildChatMainFilter(_, _, msg, author, ...)
		local _, prefs = PluribusHiveGRM:GetGuildDB()
		if not prefs or prefs.enabled == false or prefs.showMainInChat == false then
			return false
		end
		if type(msg) ~= "string" or type(author) ~= "string" then
			return false
		end
		local mainName = PluribusHiveGRM:GetMainName(author)
		if mainName and mainName ~= "" and not msg:find("[" .. mainName .. "]", 1, true) then
			local tag = "|cff38bdf8[" .. mainName .. "]|r "
			if prefs.colorMainInChat ~= false and _G.PluribusUIFramework then
				local mainRec = PluribusHiveGRM:GetMember(mainName)
				if mainRec and mainRec.class then
					local _, _, _, hex = _G.PluribusUIFramework:GetClassColor(mainRec.class)
					if hex then tag = hex .. "[" .. mainName .. "]|r " end
				end
			end
			return false, tag .. msg, author, ...
		end
		return false
	end

	pcall(ChatFrame_AddMessageEventFilter, "CHAT_MSG_GUILD", GuildChatMainFilter)
	pcall(ChatFrame_AddMessageEventFilter, "CHAT_MSG_OFFICER", GuildChatMainFilter)
end

-- ============================================================================
-- OBSIDIAN GRM CONTROL PANEL UI (/grm)
-- ============================================================================
function PluribusHiveGRM:CreateFrame()
	if self.frame then return self.frame end
	local UI = _G.PluribusUIFramework
	if not UI then return nil end

	local f = UI:CreateFrame("PluribusGRMFrame", UIParent, 840, 560, "Pluribus Guild Roster Manager (GRM)", "Mitglieder-Verlauf · Main/Twink-System · Ban-Liste · Inaktiv-Prüfer · Kalender · Export")
	f:SetPoint("CENTER")
	f:Hide()

	if f.header and f.closeBtn then
		local syncBtn = UI:CreateButton(f.header, "Gilden-Sync", 86, 22, function()
			local n = PluribusHiveGRM:SyncFullGuildData()
			UI:ShowNotification("|cff38bdf8GRM Sync gesendet (" .. n .. " Datensätze an Gilde).|r", 2.5)
		end)
		syncBtn:SetPoint("RIGHT", f.headerRightAnchor or f.closeBtn, "LEFT", -6, 0)

		local scanBtn = UI:CreateButton(f.header, "Scan", 58, 22, function()
			RequestGuildRoster()
			PluribusHiveGRM:ScanRoster(true)
			UI:ShowNotification("|cff4ade80Gilden-Roster aktualisiert & verglichen.|r", 2.0)
		end, true)
		scanBtn:SetPoint("RIGHT", syncBtn, "LEFT", -6, 0)
	end

	local tabBar = CreateFrame("Frame", nil, f)
	tabBar:SetSize(816, 26)
	tabBar:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -46)
	f.tabs = {}
	local tabDefs = {
		{ key = "members",  label = "Mitglieder",      w = 114 },
		{ key = "alts",     label = "Main & Twinks",   w = 132 },
		{ key = "log",      label = "Verlauf (Log)",   w = 128 },
		{ key = "inactive", label = "Inaktiv & Ban",   w = 132 },
		{ key = "calendar", label = "Kalender",        w = 110 },
		{ key = "export",   label = "Export & Backup", w = 138 },
	}
	local tx = 0
	for _, td in ipairs(tabDefs) do
		local b = UI:CreateButton(tabBar, td.label, td.w, 24, function()
			PluribusHiveGRM.activeTab = td.key
			PluribusHiveGRM.pendingKick = nil
			PluribusHiveGRM:RefreshUI()
		end)
		b:SetPoint("TOPLEFT", tabBar, "TOPLEFT", tx, 0)
		f.tabs[td.key] = b
		tx = tx + td.w + 5
	end

	local bodyCard = UI:CreateCard(f, 816, 472)
	bodyCard:SetPoint("TOPLEFT", tabBar, "BOTTOMLEFT", 0, -6)
	bodyCard:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 12)
	local scroll = UI:CreateScrollFrame(bodyCard, "PluribusGRMScroll", 802, 458)
	scroll:SetPoint("TOPLEFT", bodyCard, "TOPLEFT", 7, -7)
	scroll:SetPoint("BOTTOMRIGHT", bodyCard, "BOTTOMRIGHT", -24, 7)
	f.bodyCard = bodyCard
	f.scroll = scroll
	f.bodyContent = scroll.content

	if UI.MakeResizable then
		UI:MakeResizable(f, {
			key = "grm",
			minW = 720,
			minH = 420,
			maxW = 1200,
			maxH = 820,
			onResize = function(nw, nh, isFinal)
				if f.scroll and f.scroll.content then
					f.scroll.content:SetWidth(math.max(660, nw - 54))
				end
				if isFinal and f:IsVisible() then
					PluribusHiveGRM:RefreshUI()
				end
			end,
		})
	end

	self.frame = f
	return f
end

-- ============================================================================
-- PUBLIC INTEGRATION API & ZERO-TYPING MEMBER PICKER FOR PLURIBUS SUITE
-- ============================================================================
function PluribusHiveGRM:GetMember(name)
	local gdb = self:GetGuildDB()
	if not gdb then return nil end
	if not next(gdb.members) and self.ScanRoster then
		self:ScanRoster(true)
	end
	return gdb.members[NormKey(name)]
end

function PluribusHiveGRM:GetMemberSummary(name)
	local m = self:GetMember(name)
	if not m then return nil end
	local mainN = self:GetMainName(m.name)
	local alts = self:GetAltsOf(m.name)
	return {
		record = m,
		name = m.name,
		mainName = mainN,
		alts = alts,
		altsCount = #alts,
		safe = m.safe == true,
		customNote = m.customNote or "",
		joinDate = m.joinDate or "",
		birthday = m.birthday or "",
		isBanned = self:IsBanned(m.name),
	}
end

function PluribusHiveGRM:OpenMemberPicker(anchor, title, excludeName, allowNone, onPick)
	local UI = _G.PluribusUIFramework
	local gdb = self:GetGuildDB()
	if not UI or not gdb then return end
	if not next(gdb.members) and self.ScanRoster then self:ScanRoster(true) end

	local pf = self._memberPickerFrame
	if not pf then
		pf = UI:CreateFrame("PluribusGRMMemberPicker", UIParent, 330, 356, title or "Gildenmitglied wählen")
		pf:SetFrameStrata("DIALOG")
		self._memberPickerFrame = pf
	end
	if pf.titleLabel then pf.titleLabel:SetText(title or "Gildenmitglied wählen") end
	pf:ClearAllPoints()
	if anchor then
		pf:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -4)
	else
		pf:SetPoint("CENTER")
	end

	local excludeKey = NormKey(excludeName or "")
	local filterText = ""
	local c = pf.content

	local function RenderList(scrollContent, query)
		UI:ClearContainer(scrollContent)
		local rowW = math.max(210, math.floor((pf:GetWidth() or 330) - 48))
		scrollContent:SetWidth(rowW + 4)
		local q = (query or ""):lower():match("^%s*(.-)%s*$")
		local y = -2

		if allowNone then
			local noneRow = UI:CreateListRow(scrollContent, rowW, 26, 0, function()
				pf:Hide()
				if onPick then onPick("") end
			end)
			noneRow:SetPoint("TOPLEFT", scrollContent, "TOPLEFT", 0, y)
			local nl = UI:CreateLabel(noneRow, "|cfffbbf24(Kein Main - Eigenständiger Main)|r", 1, 1, 1, "GameFontHighlightSmall")
			nl:SetPoint("LEFT", noneRow, "LEFT", 8, 0)
			y = y - 28
		end

		local list = {}
		local resolvedMainByMember = {}
		for _, m in pairs(gdb.members) do
			if NormKey(m.name) ~= excludeKey then
				local ok = (q == "") or (tostring(m.name or ""):lower():find(q, 1, true) ~= nil) or (tostring(m.rank or ""):lower():find(q, 1, true) ~= nil)
				if ok then
					resolvedMainByMember[m] = PluribusHiveGRM:GetMainName(m.name) or false
					table.insert(list, m)
				end
			end
		end
		table.sort(list, function(a, b)
			local aMain = resolvedMainByMember[a] == false
			local bMain = resolvedMainByMember[b] == false
			if aMain ~= bMain then return aMain end
			if (a.isOnline and 1 or 0) ~= (b.isOnline and 1 or 0) then return a.isOnline == true end
			return tostring(a.name or "") < tostring(b.name or "")
		end)

		for idx = 1, math.min(120, #list) do
			local m = list[idx]
			local row = UI:CreateListRow(scrollContent, rowW, 24, idx, function()
				pf:Hide()
				if onPick then onPick(m.name) end
			end)
			row:SetPoint("TOPLEFT", scrollContent, "TOPLEFT", 0, y)

			local ic = UI:CreateClassIcon(row, m.class, 16)
			ic:SetPoint("LEFT", row, "LEFT", 5, 0)
			local _, _, _, hex = UI:GetClassColor(m.class)
			local mainN = resolvedMainByMember[m]
			local tag = mainN and (" |cff94a3b8[" .. mainN .. "]|r") or " |cff4ade80(Main)|r"
			local lbl = UI:CreateLabel(row, string.format("%s%s|r |cff94a3b8Lv%d|r%s", hex or "|cffffffff", m.name, m.level or 0, tag), 1, 1, 1, "GameFontHighlightSmall")
			lbl:SetPoint("LEFT", ic, "RIGHT", 6, 0)
			y = y - 26
		end
		scrollContent:SetHeight(math.max(180, math.abs(y) + 10))
	end

	UI:ClearContainer(c)
	local sLbl = UI:CreateLabel(c, "Filter:", 0.76, 0.84, 0.92, "GameFontHighlightSmall")
	sLbl:SetPoint("TOPLEFT", c, "TOPLEFT", 10, -10)
	local sBox = UI:CreateInputBox(c, 250, 22, nil, "player")
	sBox:SetPoint("LEFT", sLbl, "RIGHT", 6, 0)
	sBox:SetPoint("RIGHT", c, "RIGHT", -12, 0)

	local scroll = UI:CreateScrollFrame(c, "PluribusGRMPickerScroll", 306, 276)
	scroll:SetPoint("TOPLEFT", c, "TOPLEFT", 10, -38)
	scroll:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", -24, 14)

	sBox:SetScript("OnTextChanged", function(eb)
		filterText = eb:GetText() or ""
		RenderList(scroll.content, filterText)
	end)

	if UI.MakeResizable then
		UI:MakeResizable(pf, {
			storageKey = "PluribusGRMMemberPicker",
			minWidth = 260,
			minHeight = 200,
			maxWidth = 740,
			maxHeight = 760,
			defaultWidth = 330,
			defaultHeight = 356,
			onResize = function(_, _, isFinal)
				if isFinal and pf:IsShown() then
					RenderList(scroll.content, filterText)
				end
			end,
		})
	end

	RenderList(scroll.content, "")
	pf:Show()
	if UI.BringToFront then UI:BringToFront(pf) end
end

-- Compact inline GRM editor embedded directly into Pluribus MainFrame -> Guild Hub -> Roster & GRM
function PluribusHiveGRM:RenderInlineQuickEditor(parent, width, memberName, onChanged, onClose)
	local UI = _G.PluribusUIFramework
	local m = self:GetMember(memberName)
	if not UI or not parent or not m then return nil end
	local w = math.max(580, math.floor(width or 698))
	local mainN = self:GetMainName(m.name)
	local alts = self:GetAltsOf(m.name)

	local card = UI:CreateCard(parent, w, 92)
	local _, _, _, hex = UI:GetClassColor(m.class)
	local famStr = mainN and ("|cff38bdf8Twink von " .. mainN .. "|r") or (#alts > 0 and ("|cff4ade80Main (" .. #alts .. " Twinks)|r") or "|cff94a3b8Eigenständiger Main|r")
	local hdr = UI:CreateLabel(card, string.format("%s%s|r  %s  |cff94a3b8· Beitritt: %s (%dT)|r",
		hex or "|cffffffff", m.name, famStr, m.joinDate or "?", DaysSinceDate(m.joinDate)), 1, 1, 1, "GameFontNormalSmall")
	hdr:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -7)

	local closeBtn = UI:CreateButton(card, "X", 22, 18, function()
		if onClose then onClose() end
	end)
	closeBtn:SetPoint("TOPRIGHT", card, "TOPRIGHT", -6, -5)

	local fullGrmBtn = UI:CreateButton(card, "Volles GRM", 78, 18, function()
		PluribusHiveGRM.selectedMember = m.name
		PluribusHiveGRM:Open("members")
	end)
	fullGrmBtn:SetPoint("RIGHT", closeBtn, "LEFT", -4, 0)

	-- Row 1: 1-Click Main Picker + Safe Toggle + Ban + Promote to Main
	local mainBtnLbl = mainN and ("Main: " .. mainN .. " (Ändern)") or "Als Twink verknüpfen..."
	local mainPickBtn = UI:CreateButton(card, mainBtnLbl, 174, 22, function(btnSelf)
		PluribusHiveGRM:OpenMemberPicker(btnSelf, "Main für " .. m.name .. " wählen", m.name, true, function(picked)
			if picked == "" then
				if m.mainName then PluribusHiveGRM:UnlinkAlt(m.name, true) end
			else
				PluribusHiveGRM:LinkAlt(m.name, picked, true, false)
			end
			UI:ShowNotification("|cff4ade80Main/Twink-Verknüpfung aktualisiert & synchronisiert!|r", 2.2)
			if onChanged then onChanged() end
		end)
	end, true)
	mainPickBtn:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -28)

	local safeBtn = UI:CreateButton(card, m.safe and "|cff4ade80Safe: AN|r" or "Safe: AUS", 78, 22, function()
		m.safe = not m.safe
		PluribusHiveGRM:BroadcastMemberMeta(m)
		if onChanged then onChanged() end
	end, m.safe)
	safeBtn:SetPoint("LEFT", mainPickBtn, "RIGHT", 6, 0)

	local jLbl = UI:CreateLabel(card, "Beitritt:", 0.74, 0.82, 0.90, "GameFontHighlightSmall")
	jLbl:SetPoint("LEFT", safeBtn, "RIGHT", 10, 0)
	local jBox = UI:CreateInputBox(card, 84, 22)
	jBox:SetPoint("LEFT", jLbl, "RIGHT", 4, 0)
	jBox:SetText(m.joinDate or TodayStr())

	local banBtn = UI:CreateButton(card, self:IsBanned(m.name) and "Entbannen" or "Ban-Liste", 78, 22, function()
		if PluribusHiveGRM:IsBanned(m.name) then
			PluribusHiveGRM:RemoveFromBanList(m.name, true)
		else
			PluribusHiveGRM:AddToBanList(m.name, m.customNote ~= "" and m.customNote or "Manuell gebannt", true)
		end
		if onChanged then onChanged() end
	end)
	banBtn:SetPoint("LEFT", jBox, "RIGHT", 8, 0)

	if mainN then
		local promBtn = UI:CreateButton(card, "-> Main", 62, 22, function()
			PluribusHiveGRM:PromoteAltToMain(m.name, true)
			if onChanged then onChanged() end
		end)
		promBtn:SetPoint("LEFT", banBtn, "RIGHT", 6, 0)
	end

	-- Row 2: GRM Custom Note + Save & Sync
	local nLbl = UI:CreateLabel(card, "GRM Notiz:", 0.74, 0.82, 0.90, "GameFontHighlightSmall")
	nLbl:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 10, 12)
	local nBox = UI:CreateInputBox(card, w - 280, 22)
	nBox:SetPoint("LEFT", nLbl, "RIGHT", 6, 0)
	nBox:SetText(m.customNote or "")

	local saveBtn = UI:CreateButton(card, "Speichern & Sync", 118, 22, function()
		local jd = (jBox:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
		if jd:match("^%d%d%d%d%-%d%d%-%d%d$") then m.joinDate = jd end
		m.customNote = nBox:GetText() or ""
		PluribusHiveGRM:BroadcastMemberMeta(m)
		UI:ShowNotification("|cff4ade80GRM-Profil für " .. m.name .. " gespeichert & synchronisiert.|r", 2.0)
		if onChanged then onChanged() end
	end, true)
	saveBtn:SetPoint("LEFT", nBox, "RIGHT", 6, 0)

	local syncAltsBtn = UI:CreateButton(card, "-> Twinks", 66, 22, function()
		m.customNote = nBox:GetText() or ""
		local cnt = PluribusHiveGRM:SyncCustomNoteToAlts(m.name)
		UI:ShowNotification("|cff38bdf8Notiz auf " .. cnt .. " Twinks kopiert.|r", 2.0)
	end)
	syncAltsBtn:SetPoint("LEFT", saveBtn, "RIGHT", 4, 0)

	return card
end

-- TAB 1: MEMBERS + INLINE INSPECTOR/EDITOR
local function RenderMembersTab(c, w)
	local UI = _G.PluribusUIFramework
	local grm = PluribusHiveGRM
	local gdb = grm:GetGuildDB()
	if not gdb then
		local lbl = UI:CreateLabel(c, "Du bist aktuell in keiner Gilde. Tritt einer Gilde bei, um den Guild Roster Manager zu nutzen.", 0.78, 0.85, 0.94)
		lbl:SetPoint("TOPLEFT", c, "TOPLEFT", 8, -12)
		return -50
	end

	local y = -2
	-- Top search & filter bar
	local bar = UI:CreateCard(c, w, 34)
	bar:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)

	local sLbl = UI:CreateLabel(bar, "Suche:", 0.78, 0.86, 0.95, "GameFontHighlightSmall")
	sLbl:SetPoint("LEFT", bar, "LEFT", 8, 0)
	local sBox = UI:CreateInputBox(bar, 150, 22)
	sBox:SetPoint("LEFT", sLbl, "RIGHT", 6, 0)
	sBox:SetText(grm.searchQuery or "")
	sBox:SetScript("OnEnterPressed", function(selfBox)
		grm.searchQuery = selfBox:GetText() or ""
		selfBox:ClearFocus()
		grm:RefreshUI()
	end)

	local goBtn = UI:CreateButton(bar, "OK", 34, 22, function()
		grm.searchQuery = sBox:GetText() or ""
		grm:RefreshUI()
	end, true)
	goBtn:SetPoint("LEFT", sBox, "RIGHT", 4, 0)

	local fDefs = {
		{ k = "ALL",    l = "Alle",   w = 48 },
		{ k = "ONLINE", l = "Online", w = 58 },
		{ k = "ALTS",   l = "Twinks", w = 58 },
		{ k = "SAFE",   l = "Safe",   w = 48 },
	}
	local prev = goBtn
	for _, fd in ipairs(fDefs) do
		local fb = UI:CreateButton(bar, fd.l, fd.w, 22, function()
			grm.memberFilter = fd.k
			grm:RefreshUI()
		end, grm.memberFilter == fd.k)
		fb:SetPoint("LEFT", prev, "RIGHT", 4, 0)
		prev = fb
	end

	local sortDefs = {
		{ k = "rank",    l = "Rang",    w = 48 },
		{ k = "name",    l = "Name",    w = 48 },
		{ k = "level",   l = "Lvl",     w = 38 },
		{ k = "offline", l = "Offline", w = 54 },
	}
	local sPrev = prev
	for idx, sd in ipairs(sortDefs) do
		local sb = UI:CreateButton(bar, sd.l, sd.w, 22, function()
			grm.sortBy = sd.k
			grm:RefreshUI()
		end, grm.sortBy == sd.k)
		sb:SetPoint("LEFT", sPrev, "RIGHT", idx == 1 and 12 or 3, 0)
		sPrev = sb
	end
	y = y - 40

	-- Inline Member Inspector Card when a member is selected
	local sel = grm.selectedMember and gdb.members[NormKey(grm.selectedMember)] or nil
	if sel then
		local ed = UI:CreateCard(c, w, 152)
		ed:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
		local _, _, _, hex = UI:GetClassColor(sel.class)
		local mainN = grm:GetMainName(sel.name)
		local alts = grm:GetAltsOf(sel.name)
		local headTxt = string.format("%s%s|r  |cff94a3b8Lv %d · %s · Beitritt: %s (%dT) · Letzte Beförderung: %s|r",
			hex or "|cffffffff", sel.name, sel.level or 0, sel.rank or "?", sel.joinDate or "?", DaysSinceDate(sel.joinDate), sel.promoDate or "?")
		local hLbl = UI:CreateLabel(ed, headTxt, 1, 1, 1, "GameFontNormal")
		hLbl:SetPoint("TOPLEFT", ed, "TOPLEFT", 10, -8)

		local closeEd = UI:CreateButton(ed, "Schließen", 72, 20, function()
			grm.selectedMember = nil
			grm:RefreshUI()
		end)
		closeEd:SetPoint("TOPRIGHT", ed, "TOPRIGHT", -8, -6)

		-- Row 1: Join Date, Birthday, Safe toggle, Main Link
		local jLbl = UI:CreateLabel(ed, "Beitritt (JJJJ-MM-TT):", 0.78, 0.86, 0.94, "GameFontHighlightSmall")
		jLbl:SetPoint("TOPLEFT", hLbl, "BOTTOMLEFT", 0, -10)
		local jBox = UI:CreateInputBox(ed, 92, 20)
		jBox:SetPoint("LEFT", jLbl, "RIGHT", 4, 0)
		jBox:SetText(sel.joinDate or TodayStr())

		local bLbl = UI:CreateLabel(ed, "Geburtstag (TT.MM.):", 0.78, 0.86, 0.94, "GameFontHighlightSmall")
		bLbl:SetPoint("LEFT", jBox, "RIGHT", 10, 0)
		local bBox = UI:CreateInputBox(ed, 60, 20)
		bBox:SetPoint("LEFT", bLbl, "RIGHT", 4, 0)
		bBox:SetText(sel.birthday or "")

		local mLbl = UI:CreateLabel(ed, "Main:", 0.78, 0.86, 0.94, "GameFontHighlightSmall")
		mLbl:SetPoint("LEFT", bBox, "RIGHT", 10, 0)
		local mainPickBtn = UI:CreateButton(ed, mainN or "Wählen (Main)...", 128, 20, function(btnSelf)
			grm:OpenMemberPicker(btnSelf, "Main für " .. sel.name .. " wählen", sel.name, true, function(picked)
				if picked == "" then
					if sel.mainName then grm:UnlinkAlt(sel.name, true) end
				else
					grm:LinkAlt(sel.name, picked, true, false)
				end
				UI:ShowNotification("|cff4ade80Main-Zuordnung aktualisiert.|r", 2.0)
				grm:RefreshUI()
			end)
		end, mainN ~= nil)
		mainPickBtn:SetPoint("LEFT", mLbl, "RIGHT", 4, 0)

		local safeBtn = UI:CreateButton(ed, sel.safe and "|cff4ade80Safe: AN|r" or "Safe: AUS", 78, 20, function()
			sel.safe = not sel.safe
			grm:BroadcastMemberMeta(sel)
			grm:RefreshUI()
		end, sel.safe)
		safeBtn:SetPoint("LEFT", mainPickBtn, "RIGHT", 8, 0)

		-- Row 2: Custom GRM Note + Save button + Sync to Alts
		local nLbl = UI:CreateLabel(ed, "GRM Notiz:", 0.78, 0.86, 0.94, "GameFontHighlightSmall")
		nLbl:SetPoint("TOPLEFT", jLbl, "BOTTOMLEFT", 0, -12)
		local nBox = UI:CreateInputBox(ed, 360, 20)
		nBox:SetPoint("LEFT", nLbl, "RIGHT", 6, 0)
		nBox:SetText(sel.customNote or "")

		local saveBtn = UI:CreateButton(ed, "Speichern & Sync", 118, 20, function()
			local jd = (jBox:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
			if jd:match("^%d%d%d%d%-%d%d%-%d%d$") then sel.joinDate = jd end
			sel.birthday = (bBox:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
			sel.customNote = nBox:GetText() or ""
			grm:BroadcastMemberMeta(sel)
			UI:ShowNotification("|cff4ade80GRM-Profil für " .. sel.name .. " gespeichert.|r", 2.0)
			grm:RefreshUI()
		end, true)
		saveBtn:SetPoint("LEFT", nBox, "RIGHT", 6, 0)

		local syncAltsBtn = UI:CreateButton(ed, "Notiz -> Twinks", 104, 20, function()
			sel.customNote = nBox:GetText() or ""
			local cnt = grm:SyncCustomNoteToAlts(sel.name)
			UI:ShowNotification("|cff38bdf8GRM Notiz auf " .. cnt .. " verknüpfte Charaktere kopiert.|r", 2.2)
		end)
		syncAltsBtn:SetPoint("LEFT", saveBtn, "RIGHT", 6, 0)

		-- Row 3: Blizzard Public Note & Officer Note inline editor (permission guarded)
		local pnLbl = UI:CreateLabel(ed, "Gildennotiz:", 0.78, 0.86, 0.94, "GameFontHighlightSmall")
		pnLbl:SetPoint("TOPLEFT", nLbl, "BOTTOMLEFT", 0, -12)
		local pnBox = UI:CreateInputBox(ed, 200, 20)
		pnBox:SetPoint("LEFT", pnLbl, "RIGHT", 6, 0)
		pnBox:SetText(sel.note or "")

		local setPnBtn = UI:CreateButton(ed, "Setzen", 56, 20, function()
			if grm:SetMemberPublicNote(sel.rosterIndex, pnBox:GetText() or "") then
				UI:ShowNotification("|cff4ade80Gildennotiz aktualisiert.|r", 2.0)
			else
				UI:ShowNotification("|cfff87171Keine Berechtigung für Gildennotizen.|r", 2.2)
			end
		end)
		setPnBtn:SetPoint("LEFT", pnBox, "RIGHT", 4, 0)

		local onLbl = UI:CreateLabel(ed, "Offi-Notiz:", 0.78, 0.86, 0.94, "GameFontHighlightSmall")
		onLbl:SetPoint("LEFT", setPnBtn, "RIGHT", 10, 0)
		local onBox = UI:CreateInputBox(ed, 170, 20)
		onBox:SetPoint("LEFT", onLbl, "RIGHT", 6, 0)
		onBox:SetText(sel.officerNote or "")

		local setOnBtn = UI:CreateButton(ed, "Setzen", 56, 20, function()
			if grm:SetMemberOfficerNote(sel.rosterIndex, onBox:GetText() or "") then
				UI:ShowNotification("|cff4ade80Offiziersnotiz aktualisiert.|r", 2.0)
			else
				UI:ShowNotification("|cfff87171Keine Berechtigung für Offiziersnotizen.|r", 2.2)
			end
		end)
		setOnBtn:SetPoint("LEFT", onBox, "RIGHT", 4, 0)

		-- Row 4: Quick Actions (Whisper, Invite, Promote/Demote, Ban)
		local wspBtn = UI:CreateButton(ed, "Flüstern", 70, 20, function()
			if ChatFrame_SendTell then pcall(ChatFrame_SendTell, sel.fullName or sel.name) end
		end)
		wspBtn:SetPoint("BOTTOMLEFT", ed, "BOTTOMLEFT", 10, 8)

		local invBtn = UI:CreateButton(ed, "Einladen", 70, 20, function()
			if InviteUnit then pcall(InviteUnit, sel.fullName or sel.name)
			elseif C_PartyInfo and C_PartyInfo.InviteUnit then pcall(C_PartyInfo.InviteUnit, sel.fullName or sel.name) end
		end)
		invBtn:SetPoint("LEFT", wspBtn, "RIGHT", 6, 0)

		local proBtn = UI:CreateButton(ed, "Befördern", 78, 20, function()
			if not grm:PromoteMember(sel.fullName or sel.name, sel.rankIndex) then
				UI:ShowNotification("|cfff87171Keine Beförderungs-Berechtigung.|r", 2.0)
			end
		end)
		proBtn:SetPoint("LEFT", invBtn, "RIGHT", 6, 0)

		local demBtn = UI:CreateButton(ed, "Degradieren", 86, 20, function()
			if not grm:DemoteMember(sel.fullName or sel.name, sel.rankIndex) then
				UI:ShowNotification("|cfff87171Keine Degradierungs-Berechtigung.|r", 2.0)
			end
		end)
		demBtn:SetPoint("LEFT", proBtn, "RIGHT", 6, 0)

		local banBtn = UI:CreateButton(ed, "Auf Ban-Liste", 96, 20, function()
			grm:AddToBanList(sel.name, sel.customNote ~= "" and sel.customNote or "Manuell gebannt", true)
			grm:RefreshUI()
		end)
		banBtn:SetPoint("LEFT", demBtn, "RIGHT", 10, 0)

		if mainN then
			local mkMainBtn = UI:CreateButton(ed, "Als Main setzen", 108, 20, function()
				grm:PromoteAltToMain(sel.name, true)
				grm:RefreshUI()
			end)
			mkMainBtn:SetPoint("LEFT", banBtn, "RIGHT", 6, 0)
		elseif #alts > 0 then
			local aLbl = UI:CreateLabel(ed, "|cff38bdf8" .. #alts .. " verknüpfte Twinks|r", 1, 1, 1, "GameFontHighlightSmall")
			aLbl:SetPoint("LEFT", banBtn, "RIGHT", 10, 0)
		end

		y = y - 158
	end

	-- Filtered & sorted member list
	local q = (grm.searchQuery or ""):lower()
	local rows = {}
	for _, m in pairs(gdb.members) do
		local mainN = grm:GetMainName(m.name)
		local okFilter = true
		if grm.memberFilter == "ONLINE" then okFilter = m.isOnline == true
		elseif grm.memberFilter == "ALTS" then okFilter = mainN ~= nil
		elseif grm.memberFilter == "SAFE" then okFilter = m.safe == true end

		if okFilter and q ~= "" then
			local hay = (tostring(m.name) .. " " .. tostring(m.rank) .. " " .. tostring(m.note) .. " " .. tostring(m.customNote) .. " " .. tostring(mainN or "")):lower()
			if not hay:find(q, 1, true) then okFilter = false end
		end
		if okFilter then table.insert(rows, m) end
	end

	table.sort(rows, function(a, b)
		if grm.sortBy == "name" then return (a.name or "") < (b.name or "")
		elseif grm.sortBy == "level" then return (a.level or 0) > (b.level or 0)
		elseif grm.sortBy == "offline" then
			local oa = a.isOnline and -1 or (a.lastOnlineDays or 0)
			local ob = b.isOnline and -1 or (b.lastOnlineDays or 0)
			if oa ~= ob then return oa < ob end
			return (a.name or "") < (b.name or "")
		else
			if (a.rankIndex or 9) ~= (b.rankIndex or 9) then return (a.rankIndex or 9) < (b.rankIndex or 9) end
			return (a.name or "") < (b.name or "")
		end
	end)

	local sumLbl = UI:CreateLabel(c, string.format("|cff94a3b8Angezeigt: %d Mitglieder — Klicke eine Zeile zum Bearbeiten (Main/Twink, Beitritt, Geburtstag, Notizen, Safe-Zone)|r", #rows), 0.78, 0.85, 0.94, "GameFontHighlightSmall")
	sumLbl:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
	y = y - 18

	local maxShow = math.min(#rows, 150)
	for idx = 1, maxShow do
		local m = rows[idx]
		local row = UI:CreateListRow(c, w, 26, idx, function()
			grm.selectedMember = m.name
			grm:RefreshUI()
		end)
		row:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)

		local ic = UI:CreateClassIcon(row, m.class, 18)
		ic:SetPoint("LEFT", row, "LEFT", 6, 0)

		local _, _, _, hex = UI:GetClassColor(m.class)
		local mainN = grm:GetMainName(m.name)
		local altTag = mainN and (" |cff38bdf8[" .. mainN .. "]|r") or ""
		local safeTag = m.safe and " |cff4ade80[Safe]|r" or ""
		local banTag = grm:IsBanned(m.name) and " |cfff87171[BAN]|r" or ""

		local nameLbl = UI:CreateLabel(row, string.format("%s%s|r |cff94a3b8Lv%d|r%s%s%s", hex or "|cffffffff", m.name, m.level or 0, altTag, safeTag, banTag), 1, 1, 1, "GameFontHighlightSmall")
		nameLbl:SetPoint("LEFT", ic, "RIGHT", 6, 0)
		nameLbl:SetWidth(270)
		if nameLbl.SetJustifyH then nameLbl:SetJustifyH("LEFT") end

		local rankLbl = UI:CreateLabel(row, tostring(m.rank or ""):sub(1, 16), 0.80, 0.86, 0.94, "GameFontHighlightSmall")
		rankLbl:SetPoint("LEFT", nameLbl, "RIGHT", 8, 0)
		rankLbl:SetWidth(118)
		if rankLbl.SetJustifyH then rankLbl:SetJustifyH("LEFT") end

		local notePreview = (m.customNote and m.customNote ~= "" and ("* " .. m.customNote)) or (m.note or "")
		local noteLbl = UI:CreateLabel(row, tostring(notePreview):sub(1, 28), 0.68, 0.76, 0.86, "GameFontHighlightSmall")
		noteLbl:SetPoint("LEFT", rankLbl, "RIGHT", 8, 0)
		noteLbl:SetWidth(186)
		if noteLbl.SetJustifyH then noteLbl:SetJustifyH("LEFT") end

		local joinLbl = UI:CreateLabel(row, tostring(m.joinDate or ""), 0.64, 0.72, 0.82, "GameFontHighlightSmall")
		joinLbl:SetPoint("RIGHT", row, "RIGHT", -68, 0)

		local offLbl = UI:CreateLabel(row, FormatOfflineDays(m.lastOnlineDays, m.isOnline), 1, 1, 1, "GameFontHighlightSmall")
		offLbl:SetPoint("RIGHT", row, "RIGHT", -8, 0)

		y = y - 28
	end
	if #rows > maxShow then
		local more = UI:CreateLabel(c, "|cff94a3b8... +" .. (#rows - maxShow) .. " weitere (nutze die Suche oben zum Filtern)|r", 0.72, 0.80, 0.90, "GameFontHighlightSmall")
		more:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y - 4)
		y = y - 22
	end
	return y
end

-- TAB 2: MAIN & ALTS FAMILY TREE
local function RenderAltsTab(c, w)
	local UI = _G.PluribusUIFramework
	local grm = PluribusHiveGRM
	local gdb = grm:GetGuildDB()
	if not gdb then return -40 end
	local y = -2

	-- Manual Link Card + Blizzard-Account & Note Auto-Detect buttons (2 clean rows, zero overlap)
	local linkCard = UI:CreateCard(c, w, 92)
	linkCard:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)

	local t1 = UI:CreateLabel(linkCard, "|cff38bdf8Main & Twink Verknüpfung (Blizzard-Account, Notizen & HiveMind Gilden-Sync):|r", 1, 1, 1, "GameFontNormal")
	t1:SetPoint("TOPLEFT", linkCard, "TOPLEFT", 10, -8)

	local aLbl = UI:CreateLabel(linkCard, "Twink:", 0.80, 0.88, 0.96, "GameFontHighlightSmall")
	aLbl:SetPoint("TOPLEFT", t1, "BOTTOMLEFT", 0, -10)
	local pickAltBtn = UI:CreateButton(linkCard, grm._draftLinkAlt and grm._draftLinkAlt ~= "" and grm._draftLinkAlt or "Twink wählen...", 142, 22, function(btnSelf)
		grm:OpenMemberPicker(btnSelf, "Twink auswählen", grm._draftLinkMain or "", false, function(picked)
			grm._draftLinkAlt = picked
			grm:RefreshUI()
		end)
	end, grm._draftLinkAlt ~= nil and grm._draftLinkAlt ~= "")
	pickAltBtn:SetPoint("LEFT", aLbl, "RIGHT", 6, 0)

	local mLbl = UI:CreateLabel(linkCard, "Main:", 0.80, 0.88, 0.96, "GameFontHighlightSmall")
	mLbl:SetPoint("LEFT", pickAltBtn, "RIGHT", 10, 0)
	local pickMainBtn = UI:CreateButton(linkCard, grm._draftLinkMain and grm._draftLinkMain ~= "" and grm._draftLinkMain or "Main wählen...", 142, 22, function(btnSelf)
		grm:OpenMemberPicker(btnSelf, "Main auswählen", grm._draftLinkAlt or "", false, function(picked)
			grm._draftLinkMain = picked
			grm:RefreshUI()
		end)
	end, grm._draftLinkMain ~= nil and grm._draftLinkMain ~= "")
	pickMainBtn:SetPoint("LEFT", mLbl, "RIGHT", 6, 0)

	local lnkBtn = UI:CreateButton(linkCard, "Verknüpfen", 94, 22, function()
		if grm._draftLinkAlt and grm._draftLinkMain and grm:LinkAlt(grm._draftLinkAlt, grm._draftLinkMain, true, false) then
			UI:ShowNotification("|cff4ade80" .. grm._draftLinkAlt .. " als Twink von " .. grm._draftLinkMain .. " verknüpft!|r", 2.2)
			grm._draftLinkAlt = nil
			grm:RefreshUI()
		else
			UI:ShowNotification("|cfff87171Bitte zuerst Twink und Main über die Auswahlknöpfe wählen.|r", 2.5)
		end
	end, true)
	lnkBtn:SetPoint("LEFT", pickMainBtn, "RIGHT", 8, 0)

	local bnetBtn = UI:CreateButton(linkCard, "Blizzard-Account Sync", 168, 22, function()
		local n, tag = grm:AutoDetectAltsFromBlizzardAccount(true)
		UI:ShowNotification(string.format("|cff4ade80Blizzard-Account Sync (%s): %d neue Twink-Links erstellt & synchronisiert.|r", tostring(tag or "Account"), n), 3.0)
		grm:RefreshUI()
	end, true)
	bnetBtn:SetPoint("BOTTOMLEFT", linkCard, "BOTTOMLEFT", 10, 8)

	local autoBtn = UI:CreateButton(linkCard, "Auto-Erkennung aus Notizen", 190, 22, function()
		local n = grm:AutoDetectAltsFromNotes()
		UI:ShowNotification("|cff38bdf8" .. n .. " neue Twink-Verknüpfungen aus Gildennotizen erkannt.|r", 2.6)
		grm:RefreshUI()
	end)
	autoBtn:SetPoint("LEFT", bnetBtn, "RIGHT", 8, 0)
	y = y - 100

	-- Group families (Mains that have at least 1 Alt)
	local families = {}
	for _, m in pairs(gdb.members) do
		if not grm:GetMainName(m.name) then
			local alts = grm:GetAltsOf(m.name)
			if #alts > 0 then
				table.insert(families, { main = m, alts = alts })
			end
		end
	end
	table.sort(families, function(a, b) return #a.alts > #b.alts end)

	if #families == 0 then
		local empty = UI:CreateLabel(c, "Noch keine Main/Twink-Familien verknüpft. Nutze oben 'Auto-Erkennung aus Notizen' oder verknüpfe Charaktere manuell!", 0.74, 0.82, 0.92)
		empty:SetPoint("TOPLEFT", c, "TOPLEFT", 8, y - 6)
		empty:SetWidth(w - 16)
		return y - 40
	end

	for idx, fam in ipairs(families) do
		local cardH = 30 + (#fam.alts * 24)
		local fc = UI:CreateCard(c, w, cardH)
		fc:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
		local _, _, _, mHex = UI:GetClassColor(fam.main.class)
		local hdr = UI:CreateLabel(fc, string.format("%s%s|r |cff4ade80(MAIN)|r  |cff94a3b8Lv %d · %s · %d Twinks|r",
			mHex or "|cffffffff", fam.main.name, fam.main.level or 0, fam.main.rank or "?", #fam.alts), 1, 1, 1, "GameFontNormal")
		hdr:SetPoint("TOPLEFT", fc, "TOPLEFT", 10, -7)

		local ay = -26
		for _, alt in ipairs(fam.alts) do
			local _, _, _, aHex = UI:GetClassColor(alt.class)
			local al = UI:CreateLabel(fc, string.format("   -> %s%s|r |cff94a3b8Lv %d · %s|r  (%s)",
				aHex or "|cffffffff", alt.name, alt.level or 0, alt.rank or "?", FormatOfflineDays(alt.lastOnlineDays, alt.isOnline)), 1, 1, 1, "GameFontHighlightSmall")
			al:SetPoint("TOPLEFT", fc, "TOPLEFT", 14, ay)

			local unlBtn = UI:CreateButton(fc, "Lösen", 54, 18, function()
				grm:UnlinkAlt(alt.name, true)
				grm:RefreshUI()
			end)
			unlBtn:SetPoint("TOPRIGHT", fc, "TOPRIGHT", -8, ay + 2)

			local pmBtn = UI:CreateButton(fc, "-> Main", 62, 18, function()
				grm:PromoteAltToMain(alt.name, true)
				grm:RefreshUI()
			end)
			pmBtn:SetPoint("RIGHT", unlBtn, "LEFT", -4, 0)

			ay = ay - 24
		end
		y = y - (cardH + 6)
	end
	return y
end

-- TAB 3: AUDIT LOG (CHANGE HISTORY)
local function RenderLogTab(c, w)
	local UI = _G.PluribusUIFramework
	local grm = PluribusHiveGRM
	local gdb = grm:GetGuildDB()
	if not gdb then return -40 end
	local y = -2

	local bar = UI:CreateCard(c, w, 34)
	bar:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
	local filters = {
		{ k = "ALL",       l = "Alle",             w = 54 },
		{ k = "JOINLEAVE", l = "Beitritt/Austritt", w = 116 },
		{ k = "RANK",      l = "Ränge",            w = 64 },
		{ k = "NOTE",      l = "Notizen",          w = 72 },
		{ k = "LEVEL",     l = "Level",            w = 56 },
		{ k = "OTHER",     l = "Twinks/Ban",       w = 88 },
	}
	local px = 8
	for _, fl in ipairs(filters) do
		local fb = UI:CreateButton(bar, fl.l, fl.w, 22, function()
			grm.logFilter = fl.k
			grm:RefreshUI()
		end, grm.logFilter == fl.k)
		fb:SetPoint("LEFT", bar, "LEFT", px, 0)
		px = px + fl.w + 5
	end

	local clrBtn = UI:CreateButton(bar, "Log leeren", 84, 22, function()
		gdb.events = {}
		grm:RefreshUI()
	end)
	clrBtn:SetPoint("RIGHT", bar, "RIGHT", -8, 0)
	y = y - 40

	local shown = 0
	for idx, ev in ipairs(gdb.events or {}) do
		local k = ev.kind or ""
		local match = (grm.logFilter == "ALL")
			or (grm.logFilter == "JOINLEAVE" and (k == "JOIN" or k == "REJOIN" or k == "LEAVE"))
			or (grm.logFilter == "RANK" and (k == "PROMOTE" or k == "DEMOTE"))
			or (grm.logFilter == "NOTE" and (k == "NOTE" or k == "ONOTE"))
			or (grm.logFilter == "LEVEL" and k == "LEVEL")
			or (grm.logFilter == "OTHER" and (k == "ALT" or k == "BAN" or k == "BIRTHDAY" or k == "ANNIVERSARY"))

		if match then
			shown = shown + 1
			if shown <= 150 then
				local row = UI:CreateListRow(c, w, 24, shown)
				row:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)

				local col = "|cff38bdf8"
				if k == "JOIN" or k == "PROMOTE" then col = "|cff4ade80"
				elseif k == "LEAVE" or k == "DEMOTE" or k == "BAN" then col = "|cfff87171"
				elseif k == "REJOIN" or k == "BIRTHDAY" or k == "ANNIVERSARY" then col = "|cfffbbf24" end

				local txt = string.format("|cff94a3b8%s|r  %s[%s]|r  |cffffffff%s|r — %s",
					ev.dateStr or "", col, k, ev.member or "", tostring(ev.detail or ""):sub(1, 88))
				local l = UI:CreateLabel(row, txt, 0.90, 0.94, 0.98, "GameFontHighlightSmall")
				l:SetPoint("LEFT", row, "LEFT", 8, 0)
				y = y - 26
			end
		end
	end

	if shown == 0 then
		local empty = UI:CreateLabel(c, "Noch keine Ereignisse in dieser Kategorie protokolliert. Alle zukünftigen Beitritte, Austritte, Beförderungen, Notiz- & Leveländerungen erscheinen hier automatisch.", 0.74, 0.82, 0.92)
		empty:SetPoint("TOPLEFT", c, "TOPLEFT", 8, y - 6)
		empty:SetWidth(w - 16)
		y = y - 40
	end
	return y
end

-- TAB 4: INACTIVITY SCANNER & BAN LIST
local function RenderInactiveAndBanTab(c, w)
	local UI = _G.PluribusUIFramework
	local grm = PluribusHiveGRM
	local gdb, prefs = grm:GetGuildDB()
	if not gdb then return -40 end
	local y = -2

	-- Inactivity controls
	local ctrl = UI:CreateCard(c, w, 64)
	ctrl:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
	local title = UI:CreateLabel(ctrl, "|cfff97316Inaktivitäts-Prüfer (Safe-Zone & Main-Aktivität geschützt — 2-Klick-Kick-Schutz):|r", 1, 1, 1, "GameFontNormal")
	title:SetPoint("TOPLEFT", ctrl, "TOPLEFT", 10, -8)

	local daysOpts = { 14, 30, 60, 90, 180 }
	local dx = 10
	for _, d in ipairs(daysOpts) do
		local dbBtn = UI:CreateButton(ctrl, ">" .. d .. "T", 54, 22, function()
			prefs.inactivityDays = d
			grm.pendingKick = nil
			grm:RefreshUI()
		end, (prefs.inactivityDays or 30) == d)
		dbBtn:SetPoint("TOPLEFT", ctrl, "TOPLEFT", dx, -34)
		dx = dx + 58
	end

	local mainAwareBtn = UI:CreateButton(ctrl, prefs.inactivityCountMain ~= false and "Main-Aktivität zählt: AN" or "Main-Aktivität zählt: AUS", 174, 22, function()
		prefs.inactivityCountMain = not (prefs.inactivityCountMain ~= false)
		grm:RefreshUI()
	end, prefs.inactivityCountMain ~= false)
	mainAwareBtn:SetPoint("TOPRIGHT", ctrl, "TOPRIGHT", -10, -34)
	y = y - 70

	local inactive = grm:GetInactiveMembers(prefs.inactivityDays or 30, false)
	if #inactive == 0 then
		local okL = UI:CreateLabel(c, "|cff4ade80[OK] Keine ungeschützten Mitglieder länger als " .. (prefs.inactivityDays or 30) .. " Tage inaktiv!|r", 1, 1, 1, "GameFontHighlightSmall")
		okL:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
		y = y - 24
	else
		for idx = 1, math.min(40, #inactive) do
			local it = inactive[idx]
			local m = it.member
			local row = UI:CreateListRow(c, w, 26, idx)
			row:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
			local _, _, _, hex = UI:GetClassColor(m.class)
			local l = UI:CreateLabel(row, string.format("%s%s|r |cff94a3b8Lv%d · %s|r  —  Offline: %s",
				hex or "|cffffffff", m.name, m.level or 0, m.rank or "?", FormatOfflineDays(it.effectiveDays, false)), 1, 1, 1, "GameFontHighlightSmall")
			l:SetPoint("LEFT", row, "LEFT", 8, 0)

			local isArmed = (grm.pendingKick == m.name)
			local kickBtn = UI:CreateButton(row, isArmed and "|cfff87171BESTÄTIGEN!|r" or "Entfernen", isArmed and 96 or 76, 20, function()
				if not (CanGuildRemove and CanGuildRemove()) then
					UI:ShowNotification("|cfff87171Keine Berechtigung zum Entfernen von Mitgliedern.|r", 2.2)
					return
				end
				if prefs.confirmBeforeKick ~= false and not isArmed then
					grm.pendingKick = m.name
					grm:RefreshUI()
				else
					grm.pendingKick = nil
					if GuildUninvite then pcall(GuildUninvite, m.fullName or m.name) end
				end
			end, isArmed)
			kickBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)

			local safeBtn = UI:CreateButton(row, "Safe", 46, 20, function()
				m.safe = true
				grm:BroadcastMemberMeta(m)
				grm:RefreshUI()
			end)
			safeBtn:SetPoint("RIGHT", kickBtn, "LEFT", -4, 0)

			y = y - 28
		end
	end

	y = y - 12
	-- Ban List Section
	local banCard = UI:CreateCard(c, w, 66)
	banCard:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
	local bTitle = UI:CreateLabel(banCard, "|cfff87171Gilden Ban-Liste (Blacklist — warnt Offiziere sofort bei Wiederbeitritt oder Twink-Beitritt):|r", 1, 1, 1, "GameFontNormal")
	bTitle:SetPoint("TOPLEFT", banCard, "TOPLEFT", 10, -8)

	local bnLbl = UI:CreateLabel(banCard, "Spieler:", 0.80, 0.88, 0.96, "GameFontHighlightSmall")
	bnLbl:SetPoint("TOPLEFT", bTitle, "BOTTOMLEFT", 0, -12)
	local bnBox = UI:CreateInputBox(banCard, 130, 22, nil, "player")
	bnBox:SetPoint("LEFT", bnLbl, "RIGHT", 6, 0)

	local brLbl = UI:CreateLabel(banCard, "Grund:", 0.80, 0.88, 0.96, "GameFontHighlightSmall")
	brLbl:SetPoint("LEFT", bnBox, "RIGHT", 10, 0)
	local brBox = UI:CreateInputBox(banCard, 270, 22)
	brBox:SetPoint("LEFT", brLbl, "RIGHT", 6, 0)

	local addBanBtn = UI:CreateButton(banCard, "Hinzufügen", 94, 22, function()
		if grm:AddToBanList(bnBox:GetText(), brBox:GetText(), true) then
			grm:RefreshUI()
		end
	end, true)
	addBanBtn:SetPoint("LEFT", brBox, "RIGHT", 8, 0)
	y = y - 72

	local banRows = {}
	for _, b in pairs(gdb.banList) do table.insert(banRows, b) end
	table.sort(banRows, function(a, b) return (a.ts or 0) > (b.ts or 0) end)

	if #banRows == 0 then
		local emptyB = UI:CreateLabel(c, "Die Gilden Ban-Liste ist aktuell leer.", 0.72, 0.80, 0.90, "GameFontHighlightSmall")
		emptyB:SetPoint("TOPLEFT", c, "TOPLEFT", 8, y)
		y = y - 24
	else
		for idx, b in ipairs(banRows) do
			local row = UI:CreateListRow(c, w, 26, idx)
			row:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
			local bl = UI:CreateLabel(row, string.format("|cfff87171%s|r  |cffcbd5e1— %s|r  |cff94a3b8(%s · von %s)|r",
				b.name or "?", b.reason or "", b.date or "", b.bannedBy or "?"), 1, 1, 1, "GameFontHighlightSmall")
			bl:SetPoint("LEFT", row, "LEFT", 8, 0)
			local delBtn = UI:CreateButton(row, "Entfernen", 76, 20, function()
				grm:RemoveFromBanList(b.name, true)
				grm:RefreshUI()
			end)
			delBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)
			y = y - 28
		end
	end
	return y
end

-- TAB 5: CALENDAR (BIRTHDAYS, ANNIVERSARIES & FORMER MEMBERS)
local function RenderCalendarTab(c, w)
	local UI = _G.PluribusUIFramework
	local grm = PluribusHiveGRM
	local gdb = grm:GetGuildDB()
	if not gdb then return -40 end
	local y = -2

	local h1 = UI:CreateLabel(c, "|cfffbbf24Anstehende Geburtstage & Gilden-Jubiläen (nächste 30 Tage):|r", 1, 1, 1, "GameFontNormal")
	h1:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
	y = y - 22

	local items = grm:GetUpcomingMilestones()
	if #items == 0 then
		local empty = UI:CreateLabel(c, "Keine anstehenden Geburtstage oder Jubiläen in den nächsten 30 Tagen. Trage Geburtstage im Tab 'Mitglieder' per Klick auf ein Mitglied ein!", 0.74, 0.82, 0.92, "GameFontHighlightSmall")
		empty:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
		empty:SetWidth(w - 12)
		y = y - 34
	else
		for idx, it in ipairs(items) do
			local row = UI:CreateListRow(c, w, 26, idx)
			row:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
			local when = it.daysAway == 0 and "|cff4ade80HEUTE!|r" or ("|cff38bdf8in " .. it.daysAway .. " Tagen|r")
			local l = UI:CreateLabel(row, string.format("%s  —  |cffffffff%s|r: %s", when, it.member.name, it.label), 1, 1, 1, "GameFontHighlightSmall")
			l:SetPoint("LEFT", row, "LEFT", 8, 0)
			y = y - 28
		end
	end

	y = y - 14
	local h2 = UI:CreateLabel(c, "|cff38bdf8Ehemalige Mitglieder (Wiederbeitritts-Überwachung):|r", 1, 1, 1, "GameFontNormal")
	h2:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
	y = y - 22

	local formers = {}
	for _, fm in pairs(gdb.former or {}) do table.insert(formers, fm) end
	table.sort(formers, function(a, b) return (a.leftDate or "") > (b.leftDate or "") end)

	if #formers == 0 then
		local ef = UI:CreateLabel(c, "Noch keine ausgeschiedenen Mitglieder gespeichert.", 0.72, 0.80, 0.90, "GameFontHighlightSmall")
		ef:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
		y = y - 24
	else
		for idx = 1, math.min(40, #formers) do
			local fm = formers[idx]
			local row = UI:CreateListRow(c, w, 26, idx)
			row:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
			local fl = UI:CreateLabel(row, string.format("|cffffffff%s|r |cff94a3b8Lv%d %s · %s · Ausgetreten: %s|r",
				fm.name or "?", fm.level or 0, fm.class or "", fm.rank or "?", fm.leftDate or "?"), 1, 1, 1, "GameFontHighlightSmall")
			fl:SetPoint("LEFT", row, "LEFT", 8, 0)

			local banBtn = UI:CreateButton(row, "Bannen", 62, 20, function()
				grm:AddToBanList(fm.name, "Ehemaliges Mitglied (" .. (fm.leftDate or "") .. ")", true)
				grm:RefreshUI()
			end)
			banBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)
			y = y - 28
		end
	end
	return y
end

-- TAB 6: EXPORT & BACKUPS
local function RenderExportTab(c, w)
	local UI = _G.PluribusUIFramework
	local grm = PluribusHiveGRM
	local gdb = grm:GetGuildDB()
	if not gdb then return -40 end
	local y = -2

	local fDefs = {
		{ k = "csv",     l = "CSV (Excel/Sheets)", w = 148 },
		{ k = "tsv",     l = "TSV (Tabulator)",    w = 128 },
		{ k = "discord", l = "Discord Tabelle",    w = 128 },
		{ k = "summary", l = "Kurzbericht",        w = 108 },
	}
	local fx = 0
	for _, fd in ipairs(fDefs) do
		local b = UI:CreateButton(c, fd.l, fd.w, 24, function()
			grm.exportFormat = fd.k
			grm:RefreshUI()
		end, grm.exportFormat == fd.k)
		b:SetPoint("TOPLEFT", c, "TOPLEFT", fx, y)
		fx = fx + fd.w + 6
	end

	local snapBtn = UI:CreateButton(c, "Backup-Snapshot erstellen", 174, 24, function()
		grm:CreateBackupSnapshot("Manuell")
		UI:ShowNotification("|cff4ade80Roster-Backup gespeichert!|r", 2.0)
		grm:RefreshUI()
	end, true)
	snapBtn:SetPoint("TOPRIGHT", c, "TOPRIGHT", 0, y)
	y = y - 32

	-- Multi-line copyable EditBox
	local boxCard = UI:CreateCard(c, w, 250)
	boxCard:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
	local eb = CreateFrame("EditBox", nil, boxCard)
	eb:SetMultiLine(true)
	eb:SetFontObject("GameFontHighlightSmall")
	eb:SetWidth(w - 20)
	eb:SetHeight(234)
	eb:SetPoint("TOPLEFT", boxCard, "TOPLEFT", 10, -8)
	eb:SetAutoFocus(false)
	eb:SetText(grm:BuildExportText(grm.exportFormat))
	eb:SetScript("OnEscapePressed", function(selfE) selfE:ClearFocus() end)
	eb:SetScript("OnEditFocusGained", function(selfE) selfE:HighlightText() end)

	local selAllBtn = UI:CreateButton(c, "Alles markieren (Strg+C zum Kopieren)", 260, 22, function()
		eb:SetFocus()
		eb:HighlightText()
	end)
	selAllBtn:SetPoint("TOPLEFT", boxCard, "BOTTOMLEFT", 0, -6)
	y = y - 286

	local bHdr = UI:CreateLabel(c, "|cff38bdf8Gespeicherte Roster-Snapshots (" .. #(gdb.backups or {}) .. "/" .. MAX_BACKUPS .. "):|r", 1, 1, 1, "GameFontNormal")
	bHdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
	y = y - 22
	for idx, sn in ipairs(gdb.backups or {}) do
		local row = UI:CreateListRow(c, w, 24, idx)
		row:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
		local sl = UI:CreateLabel(row, string.format("|cff94a3b8%s|r  |cffffffff%s|r  —  %d Mitglieder (%d Online · %d Twinks)",
			sn.dateStr or "", sn.label or "Backup", sn.total or 0, sn.online or 0, sn.alts or 0), 1, 1, 1, "GameFontHighlightSmall")
		sl:SetPoint("LEFT", row, "LEFT", 8, 0)
		y = y - 26
	end
	return y
end

function PluribusHiveGRM:RefreshUI()
	if not self._refreshingMainRoster and _G.PluribusMainWindow and _G.PluribusMainWindow:IsVisible()
		and _G.PluribusMainFrame and _G.PluribusMainFrame.currentTab == "Guild Hub"
		and _G.PluribusMainFrame.hubSubTab == "roster"
		and type(_G.PluribusMainFrame._refreshRosterList) == "function" then
		self._refreshingMainRoster = true
		pcall(_G.PluribusMainFrame._refreshRosterList)
		self._refreshingMainRoster = nil
	end
	local f = self.frame
	local UI = _G.PluribusUIFramework
	if not f or not f:IsVisible() or not UI then return end

	for key, btn in pairs(f.tabs or {}) do
		if key == self.activeTab then
			UI:ApplyBackdrop(btn, 0.14, 0.42, 0.66, 1, 0.30, 0.78, 0.98, 1)
		else
			UI:ApplyBackdrop(btn, 0.12, 0.15, 0.22, 0.95, 0.25, 0.30, 0.40, 0.8)
		end
	end

	local c = f.bodyContent
	UI:ClearContainer(c)
	local w = math.max(660, math.floor((f:GetWidth() or 840) - 66))
	c:SetWidth(w)
	local endY = -100
	if self.activeTab == "members" then endY = RenderMembersTab(c, w)
	elseif self.activeTab == "alts" then endY = RenderAltsTab(c, w)
	elseif self.activeTab == "log" then endY = RenderLogTab(c, w)
	elseif self.activeTab == "inactive" then endY = RenderInactiveAndBanTab(c, w)
	elseif self.activeTab == "calendar" then endY = RenderCalendarTab(c, w)
	elseif self.activeTab == "export" then endY = RenderExportTab(c, w) end
	c:SetHeight(math.max(440, math.abs(endY) + 24))
end

function PluribusHiveGRM:AutoDetectAltsFromBlizzardAccount(broadcast)
	local gdb = self:GetGuildDB()
	if not gdb then return 0, nil end
	local cm = _G.PluribusCharacterManager
	if not cm then return 0, nil end

	if cm.ScanBattleNetFriendCharacters then
		pcall(function() cm:ScanBattleNetFriendCharacters() end)
	end

	local guildName = GetGuildInfo and GetGuildInfo("player") or nil
	local bundle = cm.GetAccountBundle and cm:GetAccountBundle(guildName) or nil
	if not bundle then return 0, nil end

	local mainShort = bundle.mainName and ShortName(bundle.mainName) or nil
	if not mainShort or mainShort == "" then return 0, bundle.accountTag end

	-- Pick highest-level character that exists in current guild roster if mainShort isn't in guild
	if not gdb.members[NormKey(mainShort)] then
		local bestName, bestLvl = nil, -1
		for _, ch in ipairs(bundle.characters or {}) do
			local sn = ShortName(ch.name)
			local rec = gdb.members[NormKey(sn)]
			if rec and (rec.level or ch.level or 0) > bestLvl then
				bestLvl = rec.level or ch.level or 0
				bestName = rec.name
			end
		end
		mainShort = bestName or mainShort
	end

	local linkedCount = 0
	local charNames = {}
	local mainRec = gdb.members[NormKey(mainShort)]
	if mainRec then
		mainRec.accountTag = bundle.accountTag
		table.insert(charNames, mainRec.name)
	end

	for _, ch in ipairs(bundle.characters or {}) do
		local sn = ShortName(ch.name)
		local rec = gdb.members[NormKey(sn)]
		if rec then
			rec.accountTag = bundle.accountTag
			if NormKey(sn) ~= NormKey(mainShort) then
				table.insert(charNames, rec.name)
				if not rec.mainManual and NormKey(rec.mainName or "") ~= NormKey(mainShort) then
					if self:LinkAlt(rec.name, mainShort, false, true) then
						linkedCount = linkedCount + 1
					end
				end
			end
		end
	end

	if broadcast and #charNames >= 2 and _G.PluribusHive and _G.PluribusHive.Send then
		local payload = string.format("%s|%s|%s",
			tostring(bundle.accountTag or "BNET"):gsub("|", ""),
			tostring(mainShort):gsub("|", ""),
			table.concat(charNames, ","))
		_G.PluribusHive:Send("GRM_ACCT", payload, "GUILD")
	end

	return linkedCount, bundle.accountTag
end

function PluribusHiveGRM:Open(tabKey)
	if not self.initialized and self.Initialize then self:Initialize() end
	if tabKey then self.activeTab = tabKey end
	local f = self:CreateFrame()
	if not f then return end
	f:Show()
	if _G.PluribusUIFramework and _G.PluribusUIFramework.BringToFront then
		_G.PluribusUIFramework:BringToFront(f)
	end
	self:ScanRoster(false)
	self:AutoDetectAltsFromBlizzardAccount(false)
	self:RefreshUI()
end

function PluribusHiveGRM:Toggle(tabKey)
	if not self.initialized and self.Initialize then self:Initialize() end
	local f = self:CreateFrame()
	if not f then return end
	if f:IsVisible() and (not tabKey or self.activeTab == tabKey) then
		f:Hide()
	else
		self:Open(tabKey)
	end
end

-- ============================================================================
-- INITIALIZATION, EVENTS & PLBHIVE OFFICER SYNC HANDLERS
-- ============================================================================
function PluribusHiveGRM:Initialize()
	if self.initialized then return end
	self.initialized = true

	self:InstallChatFilter()

	-- Register Guild P2P Sync handlers over PLBHIVE
	if _G.PluribusHive and _G.PluribusHive.RegisterHandler then
		_G.PluribusHive:RegisterHandler("GRM_ALT", function(sender, payload)
			if sender == _G.PluribusHive:GetPlayerShortName() then return end
			local gdb, prefs = PluribusHiveGRM:GetGuildDB()
			if not gdb or not prefs or prefs.autoSyncGuild == false then return end
			local altN, mainN, tsStr = tostring(payload or ""):match("^([^|]+)|([^|]*)|(%d+)$")
			if not altN then return end
			local rec = gdb.members[NormKey(altN)]
			local ts = tonumber(tsStr) or 0
			if rec and ts > (rec.updatedAt or 0) then
				if mainN == "" then
					rec.mainName = nil
					rec.mainManual = true
				else
					rec.mainName = mainN
					rec.mainManual = true
				end
				rec.updatedAt = ts
				PluribusHiveGRM:RefreshUI()
			end
		end)

		_G.PluribusHive:RegisterHandler("GRM_META", function(sender, payload)
			if sender == _G.PluribusHive:GetPlayerShortName() then return end
			local gdb, prefs = PluribusHiveGRM:GetGuildDB()
			if not gdb or not prefs or prefs.autoSyncGuild == false then return end
			local name, jDate, bday, safeStr, cNote, tsStr = tostring(payload or ""):match("^([^|]+)|([^|]*)|([^|]*)|(%d+)|([^|]*)|(%d+)$")
			if not name then return end
			local rec = gdb.members[NormKey(name)]
			local ts = tonumber(tsStr) or 0
			if rec and ts > (rec.updatedAt or 0) then
				if jDate and jDate:match("^%d%d%d%d%-%d%d%-%d%d$") then rec.joinDate = jDate end
				if bday then rec.birthday = bday end
				rec.safe = (tonumber(safeStr) == 1)
				if cNote then rec.customNote = cNote end
				rec.updatedAt = ts
				PluribusHiveGRM:RefreshUI()
			end
		end)

		_G.PluribusHive:RegisterHandler("GRM_BAN", function(sender, payload)
			if sender == _G.PluribusHive:GetPlayerShortName() then return end
			local gdb, prefs = PluribusHiveGRM:GetGuildDB()
			if not gdb or not prefs or prefs.autoSyncGuild == false then return end
			local action, name, reason, by, tsStr = tostring(payload or ""):match("^([^|]+)|([^|]+)|([^|]*)|([^|]*)|(%d+)$")
			if not action or not name then return end
			local key = NormKey(name)
			local ts = tonumber(tsStr) or time()
			if action == "ADD" then
				if not gdb.banList[key] or ts > (gdb.banList[key].ts or 0) then
					gdb.banList[key] = { name = ShortName(name), reason = reason or "", bannedBy = by or sender, date = TodayStr(ts), ts = ts }
				end
			elseif action == "DEL" then
				gdb.banList[key] = nil
			end
			PluribusHiveGRM:RefreshUI()
		end)

		_G.PluribusHive:RegisterHandler("GRM_ACCT", function(sender, payload)
			if sender == _G.PluribusHive:GetPlayerShortName() then return end
			local gdb, prefs = PluribusHiveGRM:GetGuildDB()
			if not gdb or not prefs or prefs.autoSyncGuild == false then return end
			local acctTag, mainN, charCsv = tostring(payload or ""):match("^([^|]+)|([^|]+)|(.*)$")
			if not mainN or not charCsv then return end
			local mainShort = ShortName(mainN)
			local changed = false
			for cn in charCsv:gmatch("[^,]+") do
				local sn = ShortName(cn)
				local rec = gdb.members[NormKey(sn)]
				if rec then
					rec.accountTag = acctTag
					if NormKey(sn) ~= NormKey(mainShort) and not rec.mainManual and NormKey(rec.mainName or "") ~= NormKey(mainShort) then
						if PluribusHiveGRM:LinkAlt(rec.name, mainShort, false, true) then
							changed = true
						end
					end
				end
			end
			if changed then PluribusHiveGRM:RefreshUI() end
		end)
	end

	local ev = CreateFrame("Frame")
	for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "GUILD_ROSTER_UPDATE", "PLAYER_GUILD_UPDATE" }) do
		pcall(ev.RegisterEvent, ev, e)
	end
	ev:SetScript("OnEvent", function(_, event)
		if event == "PLAYER_ENTERING_WORLD" then
			if IsInGuild and IsInGuild() then
				RequestGuildRoster()
				if C_Timer and C_Timer.After then
					C_Timer.After(2.5, function()
						PluribusHiveGRM:ScanRoster(false)
						PluribusHiveGRM:AutoDetectAltsFromBlizzardAccount(true)
					end)
				end
			end
		elseif event == "GUILD_ROSTER_UPDATE" or event == "PLAYER_GUILD_UPDATE" then
			PluribusHiveGRM:ScanRoster(false)
			PluribusHiveGRM:AutoDetectAltsFromBlizzardAccount(false)
		end
	end)
	self.eventFrame = ev
end

return PluribusHiveGRM
