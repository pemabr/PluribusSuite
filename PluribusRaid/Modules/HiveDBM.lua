-- ============================================================================
-- Pluribus Boss Alerts — Encounter Timers, Warnings, Range Radar & InfoFrame
-- Original clean-room implementation for the Pluribus Suite (GPLv3 License).
--   * Zero CLEU, 100% Blizzard-taint-free on Classic 1.12–1.15 & Warcraft Forever 1.60.1
--   * Standard + Emphasized Timer Bars, Special Warning Banner, Screen Flash & Sound Alerts
--   * Live Range Check Radar (/range), Encounter InfoFrame, Boss HP Bar & Pull/Break Sync
-- ============================================================================

PluribusHiveDBM = PluribusHiveDBM or {
	initialized = false,
	frame = nil,
	activeTab = "bosses",    -- bosses | tools | options | stats
	selectedRaid = "allmobs",
	anchorsUnlocked = false,
	timers = {},             -- array of active timer objects
	activeBoss = nil,
	bossStartTime = 0,
	bossLastHP = 100,
	triggeredPhases = {},
	seenSelfDebuffs = {},
	seenEnemyBuffs = {},
	lastSoundByKind = {},
	whisperReplyCooldown = {},
	rangeYards = 10,
	rangeOpen = false,
	infoOpen = false,
	hud = {},
}
_G.PluribusHiveDBM = PluribusHiveDBM

local CAT_COLORS = {
	tank      = { 0.90, 0.28, 0.28 },
	aoe       = { 0.96, 0.56, 0.16 },
	interrupt = { 0.18, 0.78, 0.96 },
	phase     = { 0.72, 0.38, 0.96 },
	special   = { 0.98, 0.80, 0.18 },
	curse     = { 0.24, 0.84, 0.46 },
	pvp       = { 0.26, 0.62, 0.98 },
	pull      = { 0.22, 0.82, 0.52 },
	["break"] = { 0.36, 0.72, 0.98 },
	custom    = { 0.85, 0.65, 0.28 },
}

local CAT_ICONS = {
	tank      = "Interface\\Icons\\Ability_Warrior_DefensiveStance",
	aoe       = "Interface\\Icons\\Spell_Fire_SelfDestruct",
	interrupt = "Interface\\Icons\\Ability_Kick",
	phase     = "Interface\\Icons\\Spell_Shadow_Twilight",
	special   = "Interface\\Icons\\Spell_Fire_Fireball02",
	curse     = "Interface\\Icons\\Spell_Nature_RemoveCurse",
	pvp       = "Interface\\Icons\\INV_BannerPVP_02",
	pull      = "Interface\\Icons\\Ability_DualWield",
	["break"] = "Interface\\Icons\\INV_Misc_PocketWatch_01",
	custom    = "Interface\\Icons\\INV_Misc_Food_64",
}

local function FormatClock(sec)
	sec = math.max(0, tonumber(sec) or 0)
	local m = math.floor(sec / 60)
	local s = math.floor(sec % 60)
	return string.format("%d:%02d", m, s)
end

local function GetGroupChannel()
	if IsInRaid and IsInRaid() then return "RAID" end
	if GetNumRaidMembers and (GetNumRaidMembers() or 0) > 0 then return "RAID" end
	if IsInGroup and IsInGroup() then return "PARTY" end
	if GetNumPartyMembers and (GetNumPartyMembers() or 0) > 0 then return "PARTY" end
	return nil
end

local function CanSendRaidWarning()
	if UnitIsGroupLeader and UnitIsGroupLeader("player") then return true end
	if UnitIsGroupAssistant and UnitIsGroupAssistant("player") then return true end
	if IsRaidLeader and IsRaidLeader() then return true end
	if IsRaidOfficer and IsRaidOfficer() then return true end
	return false
end

local function SendAddonPrefixSafe(prefix, msg, channel)
	if not channel or not msg then return end
	if C_ChatInfo and C_ChatInfo.SendAddonMessage then
		pcall(C_ChatInfo.SendAddonMessage, prefix, msg, channel)
	elseif SendAddonMessage then
		pcall(SendAddonMessage, prefix, msg, channel)
	end
end

-- ============================================================================
-- PERSISTENT DATABASE
-- ============================================================================
function PluribusHiveDBM:GetDB()
	local root
	if _G.PluribusHive and _G.PluribusHive.GetDB then
		root = _G.PluribusHive:GetDB()
	end
	if type(root) ~= "table" then
		_G.PluribusDBMFallbackDB = type(_G.PluribusDBMFallbackDB) == "table" and _G.PluribusDBMFallbackDB or {}
		root = _G.PluribusDBMFallbackDB
	end
	if type(root.dbm) ~= "table" then root.dbm = {} end
	local db = root.dbm
	if type(db.prefs) ~= "table" then db.prefs = {} end
	if db.prefs.enabled == nil then db.prefs.enabled = true end
	if db.prefs.specialWarnings == nil then db.prefs.specialWarnings = true end
	if db.prefs.screenFlash == nil then db.prefs.screenFlash = true end
	if db.prefs.soundAlerts == nil then db.prefs.soundAlerts = true end
	if db.prefs.emphasizeHuge == nil then db.prefs.emphasizeHuge = true end
	if db.prefs.emphasizeSec == nil then db.prefs.emphasizeSec = 5 end
	if db.prefs.audioCountdown == nil then db.prefs.audioCountdown = true end
	if db.prefs.autoRangeCheck == nil then db.prefs.autoRangeCheck = true end
	if db.prefs.showBossHP == nil then db.prefs.showBossHP = true end
	if db.prefs.showInfoFrame == nil then db.prefs.showInfoFrame = true end
	if db.prefs.autoWhisperReply == nil then db.prefs.autoWhisperReply = true end
	if db.prefs.sayOnBomb == nil then db.prefs.sayOnBomb = true end
	if db.prefs.pvpTimers == nil then db.prefs.pvpTimers = true end
	if db.prefs.trackNormalEnemies == nil then db.prefs.trackNormalEnemies = true end
	if db.prefs.trackAllEnemyCasts == nil then db.prefs.trackAllEnemyCasts = true end
	if db.prefs.trackEnemyBuffs == nil then db.prefs.trackEnemyBuffs = true end
	if db.prefs.soundOnlyImportant == nil then db.prefs.soundOnlyImportant = true end
	if db.prefs.soundChannel == nil then db.prefs.soundChannel = "Master" end
	if db.prefs.recordToDataDump == nil then db.prefs.recordToDataDump = true end
	if db.prefs.skipRaidCinematics == nil then db.prefs.skipRaidCinematics = false end
	if db.prefs.autoMarkBomb == nil then db.prefs.autoMarkBomb = true end

	if type(db.disabledBosses) ~= "table" then db.disabledBosses = {} end
	if type(db.records) ~= "table" then db.records = {} end -- [bossId] = { name, kills, wipes, bestTime }
	if type(db.positions) ~= "table" then db.positions = {} end
	return db
end

function PluribusHiveDBM:IsBossEnabled(bossId)
	local db = self:GetDB()
	if db.prefs.enabled == false then return false end
	return db.disabledBosses[bossId] ~= true
end

-- ============================================================================
-- TIMER ENGINE (Standard + Huge Emphasized Bars + Audio Countdown)
-- ============================================================================
function PluribusHiveDBM:StartTimer(key, label, duration, cat, icon, forceHuge)
	duration = tonumber(duration) or 0
	if duration <= 0 then return end
	local now = GetTime and GetTime() or 0
	local id = tostring(key or label)
	-- Replace existing timer with same key
	for i = #self.timers, 1, -1 do
		if self.timers[i].id == id then
			table.remove(self.timers, i)
		end
	end
	table.insert(self.timers, {
		id = id,
		label = tostring(label or "Timer"),
		duration = duration,
		startTime = now,
		endTime = now + duration,
		cat = cat or "special",
		icon = icon or CAT_ICONS[cat or "special"] or CAT_ICONS.special,
		forceHuge = forceHuge == true,
		lastCountTick = 6,
	})
	table.sort(self.timers, function(a, b) return a.endTime < b.endTime end)
	self:EnsureHUD()
end

function PluribusHiveDBM:CancelTimer(key)
	local id = tostring(key or "")
	for i = #self.timers, 1, -1 do
		if self.timers[i].id == id then
			table.remove(self.timers, i)
		end
	end
end

function PluribusHiveDBM:ClearBossTimers()
	for i = #self.timers, 1, -1 do
		local c = self.timers[i].cat
		if c ~= "pull" and c ~= "break" and c ~= "custom" and c ~= "pvp" then
			table.remove(self.timers, i)
		end
	end
end

-- ============================================================================
-- MULTI-TIER SOUND ALERT ENGINE (DRINGEND vs. WICHTIG vs. INFO — ZERO SPAM!)
-- ============================================================================
local SOUND_PROFILES = {
	urgent    = { id = 8959, altId = 12867, file = "Sound\\Interface\\AlarmClockWarning3.wav", fallback = "RaidWarning", cd = 1.6 },
	interrupt = { id = 8960, altId = 8959,  file = "Sound\\Interface\\RaidWarning.wav",        fallback = "ReadyCheck",  cd = 1.5 },
	avoid     = { id = 8959, altId = 8459,  file = "Sound\\Interface\\RaidWarning.wav",        fallback = "RaidWarning", cd = 1.8 },
	dispel    = { id = 3175, altId = 8960,  file = "Sound\\Interface\\MapPing.wav",            fallback = "MapPing",     cd = 2.0 },
	important = { id = 8960, altId = 3175,  file = "Sound\\Interface\\ReadyCheck.wav",         fallback = "ReadyCheck",  cd = 2.0 },
}

function PluribusHiveDBM:PlayAlertSound(soundKind, urgency, force)
	local db = self:GetDB()
	if not force and db.prefs.soundAlerts == false then return end
	local urg = tonumber(urgency) or 2
	if not force and urg < 2 and db.prefs.soundOnlyImportant ~= false then return end
	local kind = (soundKind and SOUND_PROFILES[soundKind]) and soundKind
		or (urg >= 3 and "urgent" or "important")
	if soundKind == "none" and not force then return end

	local prof = SOUND_PROFILES[kind] or SOUND_PROFILES.important
	local now = GetTime and GetTime() or 0
	self.lastSoundByKind = self.lastSoundByKind or {}
	if not force and (now - (self.lastSoundByKind[kind] or 0)) < (prof.cd or 1.6) then
		return
	end
	self.lastSoundByKind[kind] = now

	local ch = (db.prefs.soundChannel and db.prefs.soundChannel ~= "") and db.prefs.soundChannel or "Master"
	local played = false
	if PlaySound and prof.id then
		local ok, willPlay = pcall(PlaySound, prof.id, ch)
		if ok and willPlay ~= false then played = true end
	end
	if not played and PlaySoundFile and prof.file then
		local ok, willPlay = pcall(PlaySoundFile, prof.file, ch)
		if ok and willPlay ~= false then played = true end
	end
	if not played and PlaySound and prof.fallback then
		pcall(PlaySound, prof.fallback)
	end
	-- For URGENT (dringend, urgency >= 3), play a crisp secondary alarm chime 0.25s later so it never goes unnoticed!
	if urg >= 3 and C_Timer and C_Timer.After and PlaySound and prof.altId then
		C_Timer.After(0.24, function()
			if PluribusHiveDBM:GetDB().prefs.soundAlerts ~= false then
				pcall(PlaySound, prof.altId, ch)
			end
		end)
	end
end

-- ============================================================================
-- SPECIAL WARNING BANNER + SCREEN EDGE FLASH + URGENCY SOUND
-- ============================================================================
function PluribusHiveDBM:ShowSpecialWarning(text, cat, playSnd, urgency, soundKind)
	local db = self:GetDB()
	if db.prefs.specialWarnings == false then return end
	self:EnsureHUD()

	local urg = tonumber(urgency) or ((cat == "interrupt" or cat == "aoe" or cat == "special") and 3 or 2)
	local sw = self.hud.specialWarn
	if not sw then return end
	local col = CAT_COLORS[cat or "special"] or CAT_COLORS.special
	local prefix = urg >= 3 and ">> [DRINGEND] " or ">> "
	sw.text:SetText(prefix .. tostring(text or "ACHTUNG!") .. " <<")
	sw.text:SetTextColor(col[1], col[2], col[3], 1)
	if _G.PluribusUIFramework then
		_G.PluribusUIFramework:ApplyBackdrop(sw, 0.08, 0.05, 0.07, 0.94, col[1], col[2], col[3], 0.98)
	end
	sw._hideAt = (GetTime and GetTime() or 0) + (urg >= 3 and 4.6 or 3.6)
	sw:SetAlpha(1)
	sw:Show()

	-- Screen-Edge Vignette Flash (stronger on URGENT alerts)
	if db.prefs.screenFlash ~= false and urg >= 2 and self.hud.flashFrame then
		local fl = self.hud.flashFrame
		local alpha = urg >= 3 and 0.65 or 0.42
		for _, edge in ipairs(fl.edges) do
			edge:SetColorTexture(col[1], col[2], col[3], alpha)
		end
		fl._endAt = (GetTime and GetTime() or 0) + (urg >= 3 and 0.85 or 0.55)
		fl:Show()
	end

	-- Urgency-tiered Sound Alert (DRINGEND & WICHTIG!)
	if playSnd ~= false then
		local sKind = soundKind or (cat == "interrupt" and "interrupt") or (cat == "aoe" and "avoid") or (cat == "curse" and "dispel") or (urg >= 3 and "urgent" or "important")
		self:PlayAlertSound(sKind, urg, false)
	end
end

-- ============================================================================
-- PULL, BREAK & PIZZA (CUSTOM) TIMERS + D4 DBM PROTOCOL SYNC
-- ============================================================================
function PluribusHiveDBM:StartPull(sec, fromSync)
	sec = math.max(3, math.min(60, math.floor(tonumber(sec) or 10)))
	self:StartTimer("dbm_pull", "PULL IN", sec, "pull", CAT_ICONS.pull, true)
	self:ShowSpecialWarning("PULL IN " .. tostring(sec) .. " SEKUNDEN!", "pull", true)

	if not fromSync then
		if C_PartyInfo and C_PartyInfo.DoCountdown and not (InCombatLockdown and InCombatLockdown()) then
			pcall(C_PartyInfo.DoCountdown, sec)
		end
		local ch = GetGroupChannel()
		if ch then
			SendAddonPrefixSafe("D4", "PT\t" .. tostring(sec) .. "\t0", ch)
			if _G.PluribusHive and _G.PluribusHive.SendUrgent then
				_G.PluribusHive:SendUrgent("DBM_PULL", tostring(sec), ch)
			end
			if SendChatMessage and not (InCombatLockdown and InCombatLockdown()) and type(_G.issecretvalue) ~= "function" then
				local chatType = (ch == "RAID" and CanSendRaidWarning()) and "RAID_WARNING" or ch
				pcall(SendChatMessage, "Pull in " .. tostring(sec) .. " Sekunden!", chatType)
			end
		end
		if _G.PluribusHiveRaidTools and _G.PluribusHiveRaidTools.StartPullTimer then
			-- Keep existing Marker Bar pull bar in sync locally without double chat spam
			_G.PluribusHiveRaidTools.pullEndTime = (GetTime and GetTime() or 0) + sec
			_G.PluribusHiveRaidTools.pullDuration = sec
		end
	end
end

function PluribusHiveDBM:StartBreak(minutes, fromSync)
	minutes = math.max(1, math.min(60, tonumber(minutes) or 5))
	local sec = math.floor(minutes * 60)
	self:StartTimer("dbm_break", "Raid-Pause (" .. tostring(minutes) .. " Min)", sec, "break", CAT_ICONS["break"], false)
	self:ShowSpecialWarning("RAID-PAUSE: " .. tostring(minutes) .. " MINUTEN", "break", true)

	if not fromSync then
		local ch = GetGroupChannel()
		if ch then
			SendAddonPrefixSafe("D4", "BT\t" .. tostring(sec), ch)
			if _G.PluribusHive and _G.PluribusHive.SendNormal then
				_G.PluribusHive:SendNormal("DBM_BREAK", tostring(sec), ch)
			end
			if SendChatMessage and not (InCombatLockdown and InCombatLockdown()) and type(_G.issecretvalue) ~= "function" then
				local chatType = (ch == "RAID" and CanSendRaidWarning()) and "RAID_WARNING" or ch
				pcall(SendChatMessage, "Raid-Pause für " .. tostring(minutes) .. " Minuten gestartet!", chatType)
			end
		end
	end
end

function PluribusHiveDBM:StartCustomTimer(sec, label, broadcast, fromSync)
	sec = math.max(2, math.min(3600, math.floor(tonumber(sec) or 60)))
	label = tostring(label or "Pizza-Timer"):gsub("\t", " "):gsub("|", "")
	if label == "" then label = "Pizza-Timer" end
	self:StartTimer("custom_" .. label, label, sec, "custom", CAT_ICONS.custom, sec <= 10)

	if broadcast and not fromSync then
		local ch = GetGroupChannel()
		if ch then
			SendAddonPrefixSafe("D4", "U\t" .. tostring(sec) .. "\t" .. label, ch)
			if _G.PluribusHive and _G.PluribusHive.SendNormal then
				_G.PluribusHive:SendNormal("DBM_CUSTOM", tostring(sec) .. "|" .. label, ch)
			end
			if _G.PluribusUIFramework then
				_G.PluribusUIFramework:ShowNotification("|cff38bdf8DBM Timer an Gruppe gesendet:|r " .. label .. " (" .. sec .. "s)", 2.5)
			end
		end
	end
end

-- ============================================================================
-- LIVE RANGE CHECK RADAR (/range <yards>)
-- ============================================================================
local function IsSecretDBM(v)
	return _G.PluribusUtils and _G.PluribusUtils.IsSecret and _G.PluribusUtils:IsSecret(v)
end

local function SafeStrDBM(v)
	if v == nil or IsSecretDBM(v) then return "" end
	return tostring(v)
end

local function EstimateUnitDistanceYards(unit)
	if not UnitExists or not UnitExists(unit) or UnitIsUnit(unit, "player") or UnitIsDeadOrGhost(unit) then
		return nil
	end
	local inInst = IsInInstance and select(1, IsInInstance())
	-- 1. Try UnitPosition only outside instances and out of combat (protected in instances/12.0!)
	if UnitPosition and not inInst and not (InCombatLockdown and InCombatLockdown()) then
		local ok1, py, px, _, pi = pcall(UnitPosition, "player")
		local ok2, uy, ux, _, ui = pcall(UnitPosition, unit)
		if ok1 and ok2 and px and py and ux and uy and not IsSecretDBM(px) and not IsSecretDBM(py) and not IsSecretDBM(ux) and not IsSecretDBM(uy) and pi == ui then
			local dx, dy = px - ux, py - uy
			return math.sqrt(dx * dx + dy * dy)
		end
	end
	-- 2. Universal CheckInteractDistance fallback (works in combat; strictly guarded against secret values)
	if CheckInteractDistance then
		local ok3, r3 = pcall(CheckInteractDistance, unit, 3)
		if ok3 and not IsSecretDBM(r3) and r3 then return 8 end
		local ok2, r2 = pcall(CheckInteractDistance, unit, 2)
		if ok2 and not IsSecretDBM(r2) and r2 then return 11 end
		local ok4, r4 = pcall(CheckInteractDistance, unit, 4)
		if ok4 and not IsSecretDBM(r4) and r4 then return 25 end
	end
	return 40
end

function PluribusHiveDBM:ToggleRangeCheck(yards, forceShow)
	if yards then self.rangeYards = math.max(5, math.min(40, math.floor(tonumber(yards) or 10))) end
	self:EnsureHUD()
	if forceShow == true then
		self.rangeOpen = true
	elseif forceShow == false then
		self.rangeOpen = false
	else
		self.rangeOpen = not self.rangeOpen
	end
	if self.hud.rangeFrame then
		self.hud.rangeFrame:SetShown(self.rangeOpen)
	end
end

local RANGE_SCAN_CHUNK_SIZE = 8

function PluribusHiveDBM:UpdateRangeFrame()
	local rf = self.hud.rangeFrame
	if not rf or not rf:IsShown() then return end
	local lim = self.rangeYards or 10
	local now = (GetTime and GetTime()) or 0

	local isRaid = (IsInRaid and IsInRaid()) or (GetNumRaidMembers and (GetNumRaidMembers() or 0) > 0)
	local count = isRaid and ((GetNumGroupMembers and GetNumGroupMembers()) or (GetNumRaidMembers and GetNumRaidMembers()) or 0)
		or ((GetNumSubgroupMembers and GetNumSubgroupMembers()) or (GetNumPartyMembers and GetNumPartyMembers()) or 0)

	local prefix = isRaid and "raid" or "party"
	self._rangeUnitCache = self._rangeUnitCache or {}
	local cache = self._rangeUnitCache
	if self._rangeCachePrefix ~= prefix then
		self._rangeCachePrefix = prefix
		for k in pairs(cache) do cache[k] = nil end
		self._rangeScanCursor = 1
	end

	-- Chunk distance checks (<= 8 units/tick) so 40-man raids never fire 40 synchronous API calls in one frame
	if count > 0 then
		local startIdx = self._rangeScanCursor or 1
		if startIdx < 1 or startIdx > count then startIdx = 1 end
		local batch = math.min(count, RANGE_SCAN_CHUNK_SIZE)
		for step = 0, batch - 1 do
			local idx = ((startIdx - 1 + step) % count) + 1
			local unit = prefix .. idx
			local dist = EstimateUnitDistanceYards(unit)
			if dist then
				local nm = UnitName and UnitName(unit) or unit
				local cls
				if UnitClass then
					local _, c = UnitClass(unit)
					cls = c
				end
				cache[idx] = { name = nm, class = cls, dist = dist, at = now }
			else
				cache[idx] = nil
			end
		end
		self._rangeScanCursor = ((startIdx - 1 + batch) % count) + 1
	end

	local nearby = {}
	for idx, entry in pairs(cache) do
		if idx > count or (now > 0 and entry.at and (now - entry.at) > 3.0) then
			cache[idx] = nil
		elseif entry.dist and entry.dist <= lim then
			table.insert(nearby, entry)
		end
	end
	table.sort(nearby, function(a, b) return a.dist < b.dist end)

	local UI = _G.PluribusUIFramework
	rf.title:SetText(string.format("|cff38bdf8Abstand (%dm):|r %s%d|r", lim, #nearby > 0 and "|cfff87171" or "|cff4ade80", #nearby))
	if UI then
		if #nearby > 0 then
			UI:ApplyBackdrop(rf, 0.16, 0.05, 0.06, 0.92, 0.94, 0.28, 0.28, 0.95)
		else
			UI:ApplyBackdrop(rf, 0.05, 0.12, 0.08, 0.90, 0.22, 0.80, 0.44, 0.90)
		end
	end

	if #nearby == 0 then
		rf.body:SetText("|cff4ade80[OK] Sicher! Niemand innerhalb " .. lim .. "m.|r")
	else
		local lines = {}
		for i = 1, math.min(6, #nearby) do
			local p = nearby[i]
			local hex = (UI and p.class and select(4, UI:GetClassColor(p.class))) or "|cffffffff"
			table.insert(lines, string.format("%s%s|r |cff94a3b8(~%dm)|r", hex, tostring(p.name):sub(1, 14), math.floor(p.dist + 0.5)))
		end
		if #nearby > 6 then
			table.insert(lines, "|cfff87171+" .. (#nearby - 6) .. " weitere!|r")
		end
		rf.body:SetText(table.concat(lines, "\n"))
	end
end

-- ============================================================================
-- LIVE ENCOUNTER INFOFRAME (/dbm info)
-- ============================================================================
function PluribusHiveDBM:ToggleInfoFrame(forceShow)
	self:EnsureHUD()
	if forceShow == true then self.infoOpen = true
	elseif forceShow == false then self.infoOpen = false
	else self.infoOpen = not self.infoOpen end
	if self.hud.infoFrame then
		self.hud.infoFrame:SetShown(self.infoOpen)
	end
end

function PluribusHiveDBM:UpdateInfoFrame()
	local inf = self.hud.infoFrame
	if not inf or not inf:IsShown() then return end

	local lines = {}
	if self.activeBoss then
		local elapsed = math.max(0, (GetTime and GetTime() or 0) - (self.bossStartTime or 0))
		table.insert(lines, string.format("|cfffbbf24%s|r  (%s)", self.activeBoss.name, FormatClock(elapsed)))
		table.insert(lines, string.format("Boss HP: |cff4ade80%.1f%%|r", self.bossLastHP or 100))
	else
		table.insert(lines, "|cff38bdf8Pluribus DBM InfoFrame|r")
		table.insert(lines, "|cff94a3b8Kein aktiver Bosskampf|r")
	end

	-- Live Raid Alive/Dead & Healer avg Mana %
	local isRaid = (IsInRaid and IsInRaid()) or (GetNumRaidMembers and (GetNumRaidMembers() or 0) > 0)
	local n = isRaid and ((GetNumGroupMembers and GetNumGroupMembers()) or (GetNumRaidMembers and GetNumRaidMembers()) or 0)
		or ((GetNumSubgroupMembers and GetNumSubgroupMembers()) or (GetNumPartyMembers and GetNumPartyMembers()) or 0)
	if n > 0 then
		local alive, total = 0, 0
		local healManaSum, healCnt = 0, 0
		for i = 1, n do
			local u = isRaid and ("raid" .. i) or ("party" .. i)
			if UnitExists and UnitExists(u) then
				total = total + 1
				if not UnitIsDeadOrGhost(u) then
					alive = alive + 1
					local _, cls = UnitClass(u)
					if cls == "PRIEST" or cls == "PALADIN" or cls == "SHAMAN" or cls == "DRUID" then
						local mp = UnitPower and UnitPower(u, 0) or (UnitMana and UnitMana(u)) or 0
						local mpMax = UnitPowerMax and UnitPowerMax(u, 0) or (UnitManaMax and UnitManaMax(u)) or 1
						local safeMp = (_G.PluribusUtils and _G.PluribusUtils.SafeNumber) and _G.PluribusUtils:SafeNumber(mp, nil) or (type(mp) == "number" and mp or nil)
						local safeMpMax = (_G.PluribusUtils and _G.PluribusUtils.SafeNumber) and _G.PluribusUtils:SafeNumber(mpMax, nil) or (type(mpMax) == "number" and mpMax or nil)
						if safeMp and safeMpMax and safeMpMax > 0 then
							healManaSum = healManaSum + (safeMp / safeMpMax) * 100
							healCnt = healCnt + 1
						end
					end
				end
			end
		end
		table.insert(lines, string.format("Gruppe am Leben: |cff4ade80%d / %d|r", alive, total))
		if healCnt > 0 then
			table.insert(lines, string.format("Heiler Ø Mana: |cff38bdf8%d%%|r (%d)", math.floor(healManaSum / healCnt + 0.5), healCnt))
		end
	end

	inf.body:SetText(table.concat(lines, "\n"))
end

-- ============================================================================
-- BUILD ALL LIVE DBM HUD FRAMES (Zero Taint, Draggable & Lockable!)
-- ============================================================================
local function MakeDraggableAnchor(frame, posKey, defaultPt, defaultX, defaultY)
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", function(selfF)
		if InCombatLockdown and InCombatLockdown() then return end
		if PluribusHiveDBM.anchorsUnlocked or selfF._alwaysDraggable then
			selfF:StartMoving()
		end
	end)
	frame:SetScript("OnDragStop", function(selfF)
		if InCombatLockdown and InCombatLockdown() then return end
		selfF:StopMovingOrSizing()
		local db = PluribusHiveDBM:GetDB()
		if type(db) == "table" then
			if type(db.positions) ~= "table" then db.positions = {} end
			local pt, _, relPt, x, y = selfF:GetPoint(1)
			db.positions[posKey] = { pt or defaultPt, relPt or defaultPt, math.floor(x or defaultX), math.floor(y or defaultY) }
		end
	end)
	local db = PluribusHiveDBM:GetDB()
	local positions = (type(db) == "table" and type(db.positions) == "table") and db.positions or nil
	local saved = positions and positions[posKey]
	frame:ClearAllPoints()
	if type(saved) == "table" and saved[1] then
		frame:SetPoint(saved[1], UIParent, saved[2] or defaultPt, saved[3] or defaultX, saved[4] or defaultY)
	else
		frame:SetPoint(defaultPt, UIParent, defaultPt, defaultX, defaultY)
	end
end

function PluribusHiveDBM:EnsureHUD()
	if self.hud.ready then return end
	local UI = _G.PluribusUIFramework
	if not UI then return end
	self.hud.ready = true

	-- 1. Standard Timers Anchor
	local normAnchor = CreateFrame("Frame", "PluribusDBMTimerAnchor", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	normAnchor:SetSize(230, 22)
	UI:ApplyBackdrop(normAnchor, 0.08, 0.12, 0.18, 0.85, 0.22, 0.74, 0.97, 0.90)
	local nLbl = UI:CreateLabel(normAnchor, "DBM Timer (Ziehen zum Verschieben)", 0.72, 0.88, 1, "GameFontHighlightSmall")
	nLbl:SetPoint("CENTER")
	normAnchor.label = nLbl
	MakeDraggableAnchor(normAnchor, "normalTimers", "RIGHT", -220, 120)
	normAnchor:EnableMouse(false)
	normAnchor:SetAlpha(0)
	self.hud.normAnchor = normAnchor

	-- 2. Huge / Emphasized Timers Anchor
	local hugeAnchor = CreateFrame("Frame", "PluribusDBMHugeAnchor", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	hugeAnchor:SetSize(286, 24)
	UI:ApplyBackdrop(hugeAnchor, 0.18, 0.09, 0.07, 0.88, 0.98, 0.56, 0.18, 0.95)
	local hLbl = UI:CreateLabel(hugeAnchor, "DBM HUGE Timer (<= 5s)", 1, 0.82, 0.45, "GameFontHighlightSmall")
	hLbl:SetPoint("CENTER")
	hugeAnchor.label = hLbl
	MakeDraggableAnchor(hugeAnchor, "hugeTimers", "CENTER", 0, -90)
	hugeAnchor:EnableMouse(false)
	hugeAnchor:SetAlpha(0)
	self.hud.hugeAnchor = hugeAnchor

	-- Pre-allocate reusable pool of timer bars (10 normal + 5 huge -> ZERO GC churn during raid!)
	local function CreateTimerBarPool(anchor, count, width, height)
		local pool = {}
		for i = 1, count do
			local bar = CreateFrame("StatusBar", nil, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
			bar:SetSize(width, height)
			bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
			bar:SetMinMaxValues(0, 1)
			bar:SetFrameStrata("MEDIUM")
			UI:ApplyBackdrop(bar, 0.06, 0.08, 0.12, 0.92, 0.22, 0.30, 0.42, 0.92)

			local ic = bar:CreateTexture(nil, "OVERLAY")
			ic:SetSize(height - 2, height - 2)
			ic:SetPoint("LEFT", bar, "LEFT", 1, 0)
			ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
			bar.icon = ic

			local leftFS = bar:CreateFontString(nil, "OVERLAY", height >= 26 and "GameFontNormal" or "GameFontHighlightSmall")
			leftFS:SetPoint("LEFT", ic, "RIGHT", 6, 0)
			leftFS:SetPoint("RIGHT", bar, "RIGHT", -46, 0)
			leftFS:SetJustifyH("LEFT")
			if leftFS.SetWordWrap then leftFS:SetWordWrap(false) end
			bar.leftFS = leftFS

			local rightFS = bar:CreateFontString(nil, "OVERLAY", height >= 26 and "GameFontNormal" or "GameFontHighlightSmall")
			rightFS:SetPoint("RIGHT", bar, "RIGHT", -6, 0)
			rightFS:SetJustifyH("RIGHT")
			bar.rightFS = rightFS

			bar:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -((i - 1) * (height + 3) + 2))
			bar:Hide()
			pool[i] = bar
		end
		return pool
	end
	self.hud.normBars = CreateTimerBarPool(normAnchor, 10, 230, 20)
	self.hud.hugeBars = CreateTimerBarPool(hugeAnchor, 5, 286, 26)

	if UI.MakeResizable then
		UI:MakeResizable(normAnchor, {
			storageKey = "PluribusDBMTimerAnchor",
			minWidth = 170,
			minHeight = 20,
			maxWidth = 520,
			maxHeight = 40,
			defaultWidth = 230,
			defaultHeight = 22,
			onResize = function(nw)
				for _, bar in ipairs(PluribusHiveDBM.hud.normBars or {}) do
					bar:SetWidth(nw)
				end
			end,
		})
		UI:MakeResizable(hugeAnchor, {
			storageKey = "PluribusDBMHugeAnchor",
			minWidth = 200,
			minHeight = 22,
			maxWidth = 600,
			maxHeight = 46,
			defaultWidth = 286,
			defaultHeight = 24,
			onResize = function(nw)
				for _, bar in ipairs(PluribusHiveDBM.hud.hugeBars or {}) do
					bar:SetWidth(nw)
				end
			end,
		})
	end

	-- 3. Center-Screen Special Warning Banner
	local sw = CreateFrame("Frame", "PluribusDBMSpecialWarnFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	sw:SetSize(520, 44)
	sw:SetFrameStrata("HIGH")
	UI:ApplyBackdrop(sw, 0.12, 0.05, 0.07, 0.94, 0.98, 0.78, 0.18, 0.98)
	local swTxt = sw:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	swTxt:SetPoint("CENTER")
	sw.text = swTxt
	MakeDraggableAnchor(sw, "specialWarn", "CENTER", 0, 160)
	if UI.MakeResizable then
		UI:MakeResizable(sw, {
			storageKey = "PluribusDBMSpecialWarnFrame",
			minWidth = 260,
			minHeight = 36,
			maxWidth = 980,
			maxHeight = 140,
			defaultWidth = 520,
			defaultHeight = 44,
			onResize = function(nw)
				if sw.text then sw.text:SetWidth(math.max(220, nw - 20)) end
			end,
		})
	end
	sw:Hide()
	self.hud.specialWarn = sw

	-- 4. Screen Edge Vignette Flash
	local fl = CreateFrame("Frame", nil, UIParent)
	fl:SetAllPoints(UIParent)
	fl:SetFrameStrata("BACKGROUND")
	fl.edges = {}
	local tTop = fl:CreateTexture(nil, "BACKGROUND"); tTop:SetPoint("TOPLEFT"); tTop:SetPoint("TOPRIGHT"); tTop:SetHeight(16); table.insert(fl.edges, tTop)
	local tBot = fl:CreateTexture(nil, "BACKGROUND"); tBot:SetPoint("BOTTOMLEFT"); tBot:SetPoint("BOTTOMRIGHT"); tBot:SetHeight(16); table.insert(fl.edges, tBot)
	local tLft = fl:CreateTexture(nil, "BACKGROUND"); tLft:SetPoint("TOPLEFT"); tLft:SetPoint("BOTTOMLEFT"); tLft:SetWidth(16); table.insert(fl.edges, tLft)
	local tRgt = fl:CreateTexture(nil, "BACKGROUND"); tRgt:SetPoint("TOPRIGHT"); tRgt:SetPoint("BOTTOMRIGHT"); tRgt:SetWidth(16); table.insert(fl.edges, tRgt)
	fl:Hide()
	self.hud.flashFrame = fl

	-- 5. Range Check Radar Frame
	local rf = CreateFrame("Frame", "PluribusDBMRangeFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	rf:SetSize(168, 126)
	rf:SetFrameStrata("MEDIUM")
	rf:EnableMouse(true)
	rf._alwaysDraggable = true
	UI:ApplyBackdrop(rf, 0.05, 0.10, 0.08, 0.92, 0.22, 0.80, 0.44, 0.90)
	local rTitle = UI:CreateLabel(rf, "|cff38bdf8Abstand (10m):|r 0", 1, 1, 1, "GameFontHighlightSmall")
	rTitle:SetPoint("TOPLEFT", rf, "TOPLEFT", 8, -7)
	rf.title = rTitle
	local rClose = UI:CreateButton(rf, "X", 18, 16, function() PluribusHiveDBM:ToggleRangeCheck(nil, false) end)
	rClose:SetPoint("TOPRIGHT", rf, "TOPRIGHT", -5, -5)
	local rBody = UI:CreateLabel(rf, "|cff4ade80[OK] Sicher!|r", 0.88, 0.94, 0.98, "GameFontHighlightSmall")
	rBody:SetPoint("TOPLEFT", rf, "TOPLEFT", 8, -26)
	rBody:SetWidth(152)
	if rBody.SetJustifyH then rBody:SetJustifyH("LEFT") end
	rf.body = rBody
	MakeDraggableAnchor(rf, "rangeFrame", "RIGHT", -24, -40)
	if UI.MakeResizable then
		UI:MakeResizable(rf, {
			storageKey = "PluribusDBMRangeFrame",
			minWidth = 148,
			minHeight = 82,
			maxWidth = 480,
			maxHeight = 480,
			defaultWidth = 168,
			defaultHeight = 126,
			onResize = function(nw)
				if rf.body then rf.body:SetWidth(math.max(128, nw - 18)) end
			end,
		})
	end
	rf:Hide()
	self.hud.rangeFrame = rf

	-- 6. InfoFrame
	local inf = CreateFrame("Frame", "PluribusDBMInfoFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	inf:SetSize(210, 96)
	inf:SetFrameStrata("MEDIUM")
	inf:EnableMouse(true)
	inf._alwaysDraggable = true
	UI:ApplyBackdrop(inf, 0.06, 0.08, 0.13, 0.92, 0.22, 0.62, 0.92, 0.92)
	local iClose = UI:CreateButton(inf, "X", 18, 16, function() PluribusHiveDBM:ToggleInfoFrame(false) end)
	iClose:SetPoint("TOPRIGHT", inf, "TOPRIGHT", -5, -5)
	local iBody = UI:CreateLabel(inf, "", 0.88, 0.94, 0.98, "GameFontHighlightSmall")
	iBody:SetPoint("TOPLEFT", inf, "TOPLEFT", 8, -8)
	iBody:SetWidth(180)
	if iBody.SetJustifyH then iBody:SetJustifyH("LEFT") end
	inf.body = iBody
	MakeDraggableAnchor(inf, "infoFrame", "RIGHT", -24, 90)
	if UI.MakeResizable then
		UI:MakeResizable(inf, {
			storageKey = "PluribusDBMInfoFrame",
			minWidth = 160,
			minHeight = 72,
			maxWidth = 560,
			maxHeight = 520,
			defaultWidth = 210,
			defaultHeight = 96,
			onResize = function(nw)
				if inf.body then inf.body:SetWidth(math.max(132, nw - 28)) end
			end,
		})
	end
	inf:Hide()
	self.hud.infoFrame = inf

	-- 7. Boss Health Bar
	local bhp = CreateFrame("StatusBar", "PluribusDBMBossHPFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	bhp:SetSize(280, 24)
	bhp:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
	bhp:SetMinMaxValues(0, 100)
	bhp:SetStatusBarColor(0.84, 0.22, 0.24, 0.95)
	bhp:SetFrameStrata("MEDIUM")
	bhp:EnableMouse(true)
	bhp._alwaysDraggable = true
	UI:ApplyBackdrop(bhp, 0.06, 0.08, 0.12, 0.94, 0.88, 0.30, 0.30, 0.92)
	local bL = bhp:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	bL:SetPoint("LEFT", bhp, "LEFT", 8, 0)
	bhp.leftFS = bL
	local bR = bhp:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	bR:SetPoint("RIGHT", bhp, "RIGHT", -20, 0)
	bhp.rightFS = bR
	MakeDraggableAnchor(bhp, "bossHP", "TOP", 0, -84)
	if UI.MakeResizable then
		UI:MakeResizable(bhp, {
			storageKey = "PluribusDBMBossHPFrame",
			minWidth = 180,
			minHeight = 20,
			maxWidth = 680,
			maxHeight = 56,
			defaultWidth = 280,
			defaultHeight = 24,
		})
	end
	bhp:Hide()
	self.hud.bossHP = bhp

	-- High-efficiency OnUpdate driver (~25Hz bar update, 4Hz Range/Info update)
	local driver = CreateFrame("Frame")
	local barAcc, auxAcc = 0, 0
	driver:SetScript("OnUpdate", function(_, elapsed)
		barAcc = barAcc + elapsed
		auxAcc = auxAcc + elapsed
		local now = GetTime and GetTime() or 0

		if barAcc >= 0.04 then
			barAcc = 0
			PluribusHiveDBM:TickBars(now)
		end
		if auxAcc >= 0.25 then
			auxAcc = 0
			if PluribusHiveDBM.rangeOpen then PluribusHiveDBM:UpdateRangeFrame() end
			if PluribusHiveDBM.infoOpen then PluribusHiveDBM:UpdateInfoFrame() end
		end
	end)
	self.hud.driver = driver
end

local function PaintTimerPool(pool, list, now)
	for i, bar in ipairs(pool or {}) do
		local t = list[i]
		if t then
			local rem = math.max(0, t.endTime - now)
			local pct = math.max(0, math.min(1, rem / math.max(0.1, t.duration)))
			local c = CAT_COLORS[t.cat] or CAT_COLORS.special
			bar:SetValue(pct)
			bar:SetStatusBarColor(c[1], c[2], c[3], 0.90)
			bar.icon:SetTexture(t.icon)
			bar.leftFS:SetText(t.label)
			bar.rightFS:SetText(rem >= 60 and FormatClock(rem) or string.format("%.1fs", rem))
			bar:Show()
		else
			bar:Hide()
		end
	end
end

function PluribusHiveDBM:TickBars(now)
	now = now or (GetTime and GetTime() or 0)
	local db = self:GetDB()
	local prefs = (type(db) == "table" and type(db.prefs) == "table") and db.prefs or {}
	local emphSec = tonumber(prefs.emphasizeSec) or 5
	local doEmph = (prefs.emphasizeHuge ~= false)

	-- Special Warning & Flash fade
	local sw = self.hud.specialWarn
	if sw and sw:IsShown() and sw._hideAt and now >= sw._hideAt then
		if not self.anchorsUnlocked then sw:Hide() end
	end
	local fl = self.hud.flashFrame
	if fl and fl:IsShown() and fl._endAt then
		if now >= fl._endAt then
			fl:Hide()
		else
			local rem = (fl._endAt - now) / 0.65
			fl:SetAlpha(math.max(0, math.min(1, rem)))
		end
	end

	-- Prune expired timers & route into reusable Normal vs Huge lists (zero 25Hz table churn)
	local normList = self._normList
	if not normList then
		normList = {}
		self._normList = normList
	else
		for i = #normList, 1, -1 do normList[i] = nil end
	end
	local hugeList = self._hugeList
	if not hugeList then
		hugeList = {}
		self._hugeList = hugeList
	else
		for i = #hugeList, 1, -1 do hugeList[i] = nil end
	end

	for i = #self.timers, 1, -1 do
		local t = self.timers[i]
		local rem = t.endTime - now
		if rem <= 0 then
			table.remove(self.timers, i)
		else
			-- Audio 5..4..3..2..1 countdown on emphasized/pull timers
			if prefs.audioCountdown ~= false and (t.forceHuge or (doEmph and rem <= emphSec)) then
				local ceilSec = math.ceil(rem)
				if ceilSec <= 5 and ceilSec >= 1 and ceilSec < (t.lastCountTick or 6) then
					t.lastCountTick = ceilSec
					if PlaySound then pcall(PlaySound, 3175) end
				end
			end
			if t.forceHuge or (doEmph and rem <= emphSec) then
				hugeList[#hugeList + 1] = t
			else
				normList[#normList + 1] = t
			end
		end
	end

	PaintTimerPool(self.hud.normBars, normList, now)
	PaintTimerPool(self.hud.hugeBars, hugeList, now)

	-- Update Boss HP Bar if active
	if self.activeBoss and self.hud.bossHP and prefs.showBossHP ~= false then
		local elapsed = math.max(0, now - (self.bossStartTime or now))
		self.hud.bossHP:SetValue(self.bossLastHP or 100)
		self.hud.bossHP.leftFS:SetText(string.format("%s (%s)", self.activeBoss.name:sub(1, 22), FormatClock(elapsed)))
		self.hud.bossHP.rightFS:SetText(string.format("%.1f%%", self.bossLastHP or 100))
		self.hud.bossHP:Show()
	elseif self.hud.bossHP and not self.anchorsUnlocked then
		self.hud.bossHP:Hide()
	end
end

function PluribusHiveDBM:SetAnchorsUnlocked(unlocked)
	self:EnsureHUD()
	self.anchorsUnlocked = unlocked == true
	local a = self.anchorsUnlocked and 1 or 0
	for _, fr in ipairs({ self.hud.normAnchor, self.hud.hugeAnchor }) do
		if fr then
			fr:EnableMouse(self.anchorsUnlocked)
			fr:SetAlpha(a)
		end
	end
	if self.anchorsUnlocked then
		self:ShowSpecialWarning("Anker entsperrt — Verschiebe alle DBM-Fenster nach Wunsch!", "special", false)
		if self.hud.specialWarn then self.hud.specialWarn:EnableMouse(true) end
		if self.hud.bossHP then
			self.hud.bossHP.leftFS:SetText("Boss HP Anker (Ziehen)")
			self.hud.bossHP.rightFS:SetText("65.0%")
			self.hud.bossHP:SetValue(65)
			self.hud.bossHP:Show()
		end
	else
		if self.hud.specialWarn then
			self.hud.specialWarn:EnableMouse(false)
			self.hud.specialWarn:Hide()
		end
		if self.hud.bossHP and not self.activeBoss then self.hud.bossHP:Hide() end
	end
	self:RefreshUI()
end

function PluribusHiveDBM:RunTestMode()
	self:EnsureHUD()
	self:StartTimer("test_1", "Herod: Wirbelwind (RAUS!)", 12, "aoe", CAT_ICONS.aoe, false)
	self:StartTimer("test_2", "Kultist: Große Heilung [KICK!]", 7, "interrupt", CAT_ICONS.interrupt, false)
	self:StartTimer("test_3", "Mob: Gedankenkontrolle (DRINGEND!)", 5, "special", CAT_ICONS.special, true)
	self:StartTimer("test_4", "Elite: Wutanfall (Tank-CD!)", 18, "tank", CAT_ICONS.tank, false)
	self:ShowSpecialWarning("DBM TEST — SOFORT UNTERBRECHEN: Große Heilung!", "interrupt", true, 3, "urgent")
	self:ToggleRangeCheck(10, true)
	self:ToggleInfoFrame(true)
end

-- ============================================================================
-- ENCOUNTER LIFECYCLE, TRIGGER MATCHING & KILL/WIPE RECORDS
-- ============================================================================
function PluribusHiveDBM:StartBossEncounter(boss)
	if not boss or not self:IsBossEnabled(boss.id) then return end
	if self.activeBoss and self.activeBoss.id == boss.id then return end

	local db = self:GetDB()
	self.activeBoss = boss
	self.bossStartTime = GetTime and GetTime() or 0
	self.bossLastHP = 100
	self.triggeredPhases = {}
	self.seenSelfDebuffs = {}
	self:ClearBossTimers()

	-- Start opening timers & enrage
	for _, tm in ipairs(boss.timers or {}) do
		if tm.first and tm.first > 0 then
			self:StartTimer(boss.id .. "_" .. tm.key, tm.label, tm.first, tm.cat, tm.icon, false)
		end
	end
	if boss.enrage and boss.enrage > 0 then
		self:StartTimer(boss.id .. "_enrage", "Berserker (Enrage)", boss.enrage, "special", CAT_ICONS.special, false)
	end
	if boss.range and db.prefs.autoRangeCheck ~= false then
		self:ToggleRangeCheck(boss.range, true)
	end
	if db.prefs.showInfoFrame ~= false then
		self:ToggleInfoFrame(true)
	end
	if _G.PluribusUIFramework then
		_G.PluribusUIFramework:ShowNotification("|cff38bdf8Pluribus DBM Kampf gestartet:|r " .. boss.name, 2.5)
	end
end

function PluribusHiveDBM:EndBossEncounter(victory)
	if not self.activeBoss then return end
	local boss = self.activeBoss
	local elapsed = math.max(1, (GetTime and GetTime() or 0) - (self.bossStartTime or 0))
	local db = self:GetDB()

	db.records[boss.id] = db.records[boss.id] or { name = boss.name, kills = 0, wipes = 0, bestTime = nil }
	local rec = db.records[boss.id]
	rec.name = boss.name

	if victory then
		rec.kills = (rec.kills or 0) + 1
		local isRecord = (not rec.bestTime) or (elapsed < rec.bestTime)
		if isRecord then rec.bestTime = elapsed end
		local msg = string.format("|cff4ade80%s besiegt in %s!|r%s (%d Siege / %d Wipes)",
			boss.name, FormatClock(elapsed), isRecord and " |cfffbbf24(NEUER REKORD!)|r" or "", rec.kills, rec.wipes or 0)
		if _G.PluribusUIFramework then _G.PluribusUIFramework:ShowNotification(msg, 4.5) end
		if _G.PluribusUtils and _G.PluribusUtils.Info then _G.PluribusUtils:Info(msg, "DBM") end
	else
		rec.wipes = (rec.wipes or 0) + 1
		local msg = string.format("|cfff87171Wipe bei %s nach %s (%.1f%% HP).|r", boss.name, FormatClock(elapsed), self.bossLastHP or 0)
		if _G.PluribusUIFramework then _G.PluribusUIFramework:ShowNotification(msg, 3.8) end
	end

	self.activeBoss = nil
	self:ClearBossTimers()
	if self.hud.bossHP and not self.anchorsUnlocked then self.hud.bossHP:Hide() end
	self:RefreshUI()
end

function PluribusHiveDBM:MatchTriggerText(text)
	if type(text) ~= "string" or text == "" then return end
	local low = text:lower()
	local db = self:GetDB()

	-- 1. Active boss ability triggers
	if self.activeBoss then
		for _, tm in ipairs(self.activeBoss.timers or {}) do
			for _, trig in ipairs(tm.triggers or {}) do
				if low:find(trig, 1, true) then
					if tm.cd and tm.cd > 0 then
						self:StartTimer(self.activeBoss.id .. "_" .. tm.key, tm.label, tm.cd, tm.cat, tm.icon, false)
					end
					if tm.warn and tm.warn ~= "" then
						self:ShowSpecialWarning(tm.warn, tm.cat, true)
					end
					return
				end
			end
		end
	end

	-- 2. Normal / Elite / Dungeon Trash flee & help emotes (from Python DBMAbilities rules)
	if db.prefs.trackNormalEnemies ~= false then
		local data = _G.PluribusHiveDBMData
		local emMatch = data and data.MatchGeneralEnemySpell and data:MatchGeneralEnemySpell(text, nil, "emote") or nil
		if emMatch then
			local now = GetTime and GetTime() or 0
			if (now - (self._lastFleeWarnAt or 0)) >= 4.0 then
				self._lastFleeWarnAt = now
				self:ShowSpecialWarning(emMatch.warn or "GEGNER FLIEHT — VERLANGSAMEN / STUNNEN!", emMatch.cat or "special", true, emMatch.urgency or 2, emMatch.sound or "important")
			end
			return
		end
	end

	-- 3. PvP Battleground capture timers (Arathi Basin 60s / Alterac Valley 240s / BG start)
	if db.prefs.pvpTimers ~= false then
		local inInst, instType = IsInInstance and IsInInstance()
		if inInst and instType == "pvp" then
			if low:find("1 minute", 1, true) or low:find("60 second", 1, true) or low:find("60 sek", 1, true) then
				self:StartTimer("pvp_start", "Schlachtfeld startet!", 60, "pvp", CAT_ICONS.pvp, false)
			elseif low:find("30 second", 1, true) or low:find("30 sek", 1, true) then
				self:StartTimer("pvp_start", "Schlachtfeld startet!", 30, "pvp", CAT_ICONS.pvp, false)
			elseif low:find("claims the", 1, true) or low:find("assaulted the", 1, true) or low:find("hat die ", 1, true) or low:find("hat den ", 1, true) or low:find("angegriffen", 1, true) then
				local shortLbl = text:sub(1, 34)
				local dur = (low:find("tower", 1, true) or low:find("turm", 1, true) or low:find("graveyard", 1, true) or low:find("friedhof", 1, true) or low:find("bunker", 1, true)) and 240 or 60
				self:StartTimer("pvp_" .. shortLbl, shortLbl, dur, "pvp", CAT_ICONS.pvp, false)
			end
		end
	end
end

function PluribusHiveDBM:CancelUnitCastTimer(unit)
	if not unit or type(unit) ~= "string" then return end
	local id = "mobcast_" .. unit
	for i = #self.timers, 1, -1 do
		if self.timers[i].id == id then
			table.remove(self.timers, i)
		end
	end
end

function PluribusHiveDBM:HandleEnemyUnitCast(unit, isChannel, fallbackSpellName, fallbackSpellId)
	local db = self:GetDB()
	if db.prefs.trackNormalEnemies == false then return end
	if not unit or type(unit) ~= "string" then return end
	if unit == "player" or unit == "pet" then return end
	if not (UnitExists and UnitExists(unit)) then return end
	-- Track hostile enemies only (target, focus, nameplates, bosses, party/raid targets)
	local okAtk, canAtk = pcall(UnitCanAttack, "player", unit)
	if not okAtk or not canAtk then return end

	local cName, _, cTex, cStart, cEnd, _, _, cNotInt, cSpellId
	if isChannel and UnitChannelInfo then
		local okC, n, _, tex, sMs, eMs, _, ni, sid = pcall(UnitChannelInfo, unit)
		if okC then cName, cTex, cStart, cEnd, cNotInt, cSpellId = n, tex, sMs, eMs, ni, sid end
	elseif not isChannel and UnitCastingInfo then
		local okC, n, _, tex, sMs, eMs, _, _, ni, sid = pcall(UnitCastingInfo, unit)
		if okC then cName, cTex, cStart, cEnd, cNotInt, cSpellId = n, tex, sMs, eMs, ni, sid end
	end

	local spellName = SafeStrDBM(cName)
	local spellId = (not IsSecretDBM(cSpellId) and tonumber(cSpellId)) or tonumber(fallbackSpellId) or nil
	local dur = 2.5

	-- Fallback when UnitCastingInfo/UnitChannelInfo is unavailable (e.g. legacy 1.12 or stripped unit API):
	-- resolve spell metadata (name, icon, castTime) directly from event args via C_Spell / GetSpellInfo
	if spellName == "" then
		spellName = SafeStrDBM(fallbackSpellName)
	end
	local spellQuery = spellId or (spellName ~= "" and spellName or nil)
	if spellQuery and (spellName == "" or not cStart or not cEnd or not cTex) then
		if C_Spell and C_Spell.GetSpellInfo then
			local okI, info = pcall(C_Spell.GetSpellInfo, spellQuery)
			if okI and type(info) == "table" then
				if spellName == "" then spellName = SafeStrDBM(info.name) end
				if not cTex then cTex = info.iconID end
				if not cStart and tonumber(info.castTime) and tonumber(info.castTime) > 0 then
					dur = math.max(0.6, math.min(20, tonumber(info.castTime) / 1000))
				end
			end
		elseif GetSpellInfo then
			local okI, sName, _, sIcon, sCastMs = pcall(GetSpellInfo, spellQuery)
			if okI then
				if spellName == "" then spellName = SafeStrDBM(sName) end
				if not cTex then cTex = sIcon end
				if not cStart and tonumber(sCastMs) and tonumber(sCastMs) > 0 then
					dur = math.max(0.6, math.min(20, tonumber(sCastMs) / 1000))
				end
			end
		end
	end
	if spellName == "" then return end

	local sNum = (not IsSecretDBM(cStart)) and tonumber(cStart) or nil
	local eNum = (not IsSecretDBM(cEnd)) and tonumber(cEnd) or nil
	if sNum and eNum and eNum > sNum then
		dur = math.max(0.6, math.min(20, (eNum - sNum) / 1000))
	end

	-- Feed real Forever enemy cast into HiveDataDump so Python compiles future raids/mobs automatically!
	if db.prefs.recordToDataDump ~= false and _G.PluribusHiveDataDump and _G.PluribusHiveDataDump.RecordMobAbility then
		pcall(_G.PluribusHiveDataDump.RecordMobAbility, _G.PluribusHiveDataDump, unit, spellName, spellId, dur, isChannel)
	end

	local data = _G.PluribusHiveDBMData
	local matched = data and data.MatchGeneralEnemySpell and data:MatchGeneralEnemySpell(spellName, spellId, "cast") or nil
	local isPrimaryUnit = (unit == "target" or unit == "focus" or unit:sub(1, 4) == "boss")
	local urgency = (matched and tonumber(matched.urgency)) or 1

	-- For non-target nameplates/party targets, alert on any important/urgent ability (urgency >= 2)!
	if not matched and not (isPrimaryUnit and db.prefs.trackAllEnemyCasts ~= false) then
		return
	end
	if not isPrimaryUnit and urgency < 2 then
		return
	end

	local unitLabel = SafeStrDBM(UnitName and UnitName(unit))
	local shortMob = (unitLabel ~= "" and (unitLabel:sub(1, 14) .. ": ") or "")
	local cat = (matched and matched.cat) or "interrupt"
	local icon = (not IsSecretDBM(cTex) and cTex) or CAT_ICONS[cat] or CAT_ICONS.interrupt
	local unInt = (not IsSecretDBM(cNotInt)) and (cNotInt == true) or false
	local suffix = (cat == "interrupt" and not unInt) and " [KICK]" or ""

	self:StartTimer("mobcast_" .. unit, shortMob .. spellName .. suffix, dur, cat, icon, urgency >= 3 or (matched ~= nil and dur <= 3.5))

	if matched and matched.warn and matched.warn ~= "" and urgency >= 2 then
		local now = GetTime and GetTime() or 0
		local wKey = unit .. "_" .. spellName
		self._lastMobWarn = self._lastMobWarn or {}
		if (now - (self._lastMobWarn[wKey] or 0)) >= 2.8 then
			self._lastMobWarn[wKey] = now
			local warnMsg = (unitLabel ~= "" and (unitLabel .. " — ") or "") .. matched.warn
			local shouldPlaySound = (urgency >= 3) or isPrimaryUnit or (cat == "interrupt")
			self:ShowSpecialWarning(warnMsg, cat, shouldPlaySound, urgency, matched.sound)
		end
	end
end

-- Warn immediately when ANY hostile mob gains Enrage, Frenzy, Magic Reflection, Retaliation, Shield, etc.!
function PluribusHiveDBM:CheckEnemyUnitBuffs(unit)
	local db = self:GetDB()
	if db.prefs.trackNormalEnemies == false or db.prefs.trackEnemyBuffs == false then return end
	if not unit or unit == "player" or unit == "pet" then return end
	if not (UnitExists and UnitExists(unit)) then return end
	local okAtk, canAtk = pcall(UnitCanAttack, "player", unit)
	if not okAtk or not canAtk then return end
	local data = _G.PluribusHiveDBMData
	if not data or not data.MatchGeneralEnemySpell then return end

	local uGuid = (UnitGUID and SafeStrDBM(UnitGUID(unit))) or unit
	local uName = SafeStrDBM(UnitName and UnitName(unit))
	local now = GetTime and GetTime() or 0
	self.seenEnemyBuffs = self.seenEnemyBuffs or {}

	local getBuffData = C_UnitAuras and C_UnitAuras.GetBuffDataByIndex
	local unitBuffFn = (not getBuffData) and UnitBuff or nil
	if not getBuffData and not unitBuffFn then return end

	for i = 1, 20 do
		local bName, spellId
		if getBuffData then
			local a = getBuffData(unit, i)
			if not a then break end
			bName = SafeStrDBM(a.name)
			spellId = (not IsSecretDBM(a.spellId)) and tonumber(a.spellId) or nil
		else
			local n, _, _, _, _, _, _, _, _, sid = unitBuffFn(unit, i)
			if not n then break end
			bName = SafeStrDBM(n)
			spellId = (not IsSecretDBM(sid)) and tonumber(sid) or nil
		end
		if bName ~= "" then
			local m = data:MatchGeneralEnemySpell(bName, spellId, "buff")
			if m and (m.urgency or 1) >= 2 and (m.cat == "special" or m.cat == "tank") then
				local bKey = uGuid .. "_" .. bName
				if (now - (self.seenEnemyBuffs[bKey] or 0)) >= 12.0 then
					self.seenEnemyBuffs[bKey] = now
					local msg = (uName ~= "" and (uName .. " — ") or "") .. (m.warn ~= "" and m.warn or bName)
					self:ShowSpecialWarning(msg, m.cat or "special", true, m.urgency or 3, m.sound or "urgent")
				end
			end
		end
	end
end

local _debuffLowerCache = {}
local _debuffLowerCount = 0
local _debuffKeyCache = {}

local function GetCachedDebuffLower(name)
	local s = (type(name) == "string") and name or tostring(name)
	local low = _debuffLowerCache[s]
	if low ~= nil then return low, _debuffKeyCache[s] end
	if _debuffLowerCount >= 512 then
		local oldK = next(_debuffLowerCache)
		if oldK ~= nil then
			_debuffLowerCache[oldK] = nil
			_debuffKeyCache[oldK] = nil
			_debuffLowerCount = _debuffLowerCount - 1
		end
	end
	low = s:lower()
	local dk = "univ_" .. low
	_debuffLowerCache[s] = low
	_debuffKeyCache[s] = dk
	_debuffLowerCount = _debuffLowerCount + 1
	return low, dk
end

function PluribusHiveDBM:CheckPlayerSelfDebuffs()
	local db = self:GetDB()
	local data = _G.PluribusHiveDBMData
	local activeNow = self._activeSelfDebuffs
	if not activeNow then
		activeNow = {}
		self._activeSelfDebuffs = activeNow
	else
		for k in pairs(activeNow) do activeNow[k] = nil end
	end
	local getDebuffData = C_UnitAuras and C_UnitAuras.GetDebuffDataByIndex
	local unitDebuffFn = (not getDebuffData) and UnitDebuff or nil
	if not getDebuffData and not unitDebuffFn then return end
	for i = 1, 24 do
		local name, spellId
		if getDebuffData then
			local d = getDebuffData("player", i)
			if not d then break end
			name = d.name
			spellId = (not IsSecretDBM(d.spellId)) and tonumber(d.spellId) or nil
		else
			local n, _, _, _, _, _, _, _, _, sid = unitDebuffFn("player", i)
			if not n then break end
			name = n
			spellId = (not IsSecretDBM(sid)) and tonumber(sid) or nil
		end
		if IsSecretDBM(name) then name = nil end
		if name then
			local low, dk = GetCachedDebuffLower(name)
			-- 1. Active boss self-debuffs
			if self.activeBoss and self.activeBoss.selfDebuffs then
				for _, sd in ipairs(self.activeBoss.selfDebuffs) do
					if low:find(sd.match, 1, true) then
						activeNow[sd.match] = true
						if not self.seenSelfDebuffs[sd.match] then
							self.seenSelfDebuffs[sd.match] = true
							self:ShowSpecialWarning(sd.warn, "special", true, 3, "urgent")
						end
					end
				end
			end
			-- 2. Universal dangerous debuffs from ANY mob (cursed, webbed, MC, bomb, deep sleep, etc.)
			if db.prefs.trackNormalEnemies ~= false and data and data.MatchGeneralEnemySpell then
				local m = data:MatchGeneralEnemySpell(name, spellId, "debuff")
				if m and (m.urgency or 1) >= 2 and m.warn and m.warn ~= "" then
					activeNow[dk] = true
					if not self.seenSelfDebuffs[dk] then
						self.seenSelfDebuffs[dk] = true
						self:ShowSpecialWarning("AUF DIR: " .. m.warn, m.cat or "curse", true, m.urgency or 2, m.sound or "dispel")
					end
				end
			end
		end
	end
	for k in pairs(self.seenSelfDebuffs) do
		if not activeNow[k] then self.seenSelfDebuffs[k] = nil end
	end
end

function PluribusHiveDBM:CheckBossHealthAndPhases(unit)
	if not self.activeBoss or not UnitExists or not UnitExists(unit) then return end
	local rawNm = UnitName and UnitName(unit) or ""
	local nm = (_G.PluribusUtils and _G.PluribusUtils.SafeString) and _G.PluribusUtils:SafeString(rawNm, "") or tostring(rawNm or "")
	if nm == "" then return end
	local data = _G.PluribusHiveDBMData
	local matched = data and data:FindBossByName(nm)
	if not matched or matched.id ~= self.activeBoss.id then return end

	local isDead = UnitIsDead and UnitIsDead(unit)
	if _G.PluribusUtils and _G.PluribusUtils.IsSecret and _G.PluribusUtils:IsSecret(isDead) then
		isDead = false
	end

	local rawHp = UnitHealth and UnitHealth(unit) or 0
	local rawHpMax = UnitHealthMax and UnitHealthMax(unit) or 1
	local hp = (_G.PluribusUtils and _G.PluribusUtils.SafeNumber) and _G.PluribusUtils:SafeNumber(rawHp, nil) or (type(rawHp) == "number" and rawHp or nil)
	local hpMax = (_G.PluribusUtils and _G.PluribusUtils.SafeNumber) and _G.PluribusUtils:SafeNumber(rawHpMax, nil) or (type(rawHpMax) == "number" and rawHpMax or nil)

	if isDead then
		self.bossLastHP = 0
		self:EndBossEncounter(true)
		return
	end

	if not hp or not hpMax or hpMax <= 0 then return end
	local pct = (hp / hpMax) * 100
	self.bossLastHP = pct

	if hp <= 0 then
		self:EndBossEncounter(true)
		return
	end

	for _, ph in ipairs(self.activeBoss.phases or {}) do
		if pct <= ph.hp and not self.triggeredPhases[ph.hp] then
			self.triggeredPhases[ph.hp] = true
			self:ShowSpecialWarning(ph.msg, "phase", true)
		end
	end
end

-- ============================================================================
-- OBSIDIAN DBM CONTROL PANEL UI (/dbm)
-- ============================================================================
function PluribusHiveDBM:CreateFrame()
	if self.frame then return self.frame end
	local UI = _G.PluribusUIFramework
	if not UI then return nil end

	local f = UI:CreateFrame("PluribusDBMFrame", UIParent, 800, 540, "Pluribus Deadly Boss Mods (DBM)", "Boss-Timer · Spezialwarnungen · Range-Radar · InfoFrame · Pull/Pause · Rekorde")
	f:SetPoint("CENTER")
	f:Hide()

	if f.header and f.closeBtn then
		local optBtn = UI:CreateButton(f.header, "Optionen", 72, 22, function()
			if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then
				_G.PluribusSettingsPanel:Open("Raid, DBM & Cooldowns")
			end
		end)
		optBtn:SetPoint("RIGHT", f.headerRightAnchor or f.closeBtn, "LEFT", -6, 0)

		local lockBtn = UI:CreateButton(f.header, "Anker bewegen", 104, 22, function()
			PluribusHiveDBM:SetAnchorsUnlocked(not PluribusHiveDBM.anchorsUnlocked)
		end)
		lockBtn:SetPoint("RIGHT", optBtn, "LEFT", -6, 0)
		f.lockBtn = lockBtn
	end

	local tabBar = CreateFrame("Frame", nil, f)
	tabBar:SetSize(776, 26)
	tabBar:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -46)
	f.tabs = {}
	local tabDefs = {
		{ key = "bosses",  label = "Module (Raids, Dungeons & Mobs)", w = 236 },
		{ key = "tools",   label = "Live-Tools (Pull/Pause/HUD)", w = 216 },
		{ key = "stats",   label = "Kampf-Statistik", w = 160 },
	}
	local tx = 0
	for _, td in ipairs(tabDefs) do
		local b = UI:CreateButton(tabBar, td.label, td.w, 24, function()
			PluribusHiveDBM.activeTab = td.key
			PluribusHiveDBM:RefreshUI()
		end)
		b:SetPoint("TOPLEFT", tabBar, "TOPLEFT", tx, 0)
		f.tabs[td.key] = b
		tx = tx + td.w + 5
	end

	local bodyCard = UI:CreateCard(f, 776, 452)
	bodyCard:SetPoint("TOPLEFT", tabBar, "BOTTOMLEFT", 0, -6)
	bodyCard:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 12)
	local scroll = UI:CreateScrollFrame(bodyCard, "PluribusDBMScroll", 762, 438)
	scroll:SetPoint("TOPLEFT", bodyCard, "TOPLEFT", 7, -7)
	scroll:SetPoint("BOTTOMRIGHT", bodyCard, "BOTTOMRIGHT", -24, 7)
	f.bodyCard = bodyCard
	f.scroll = scroll
	f.bodyContent = scroll.content

	if UI.MakeResizable then
		UI:MakeResizable(f, {
			key = "dbm",
			minW = 680,
			minH = 400,
			maxW = 1180,
			maxH = 820,
			onResize = function(nw, nh, isFinal)
				if f.scroll and f.scroll.content then
					f.scroll.content:SetWidth(math.max(620, nw - 66))
				end
				if isFinal and f:IsVisible() then
					PluribusHiveDBM:RefreshUI()
				end
			end,
		})
	end

	self.frame = f
	return f
end

local function RenderBossesTab(c, w)
	local UI = _G.PluribusUIFramework
	local dbm = PluribusHiveDBM
	local data = _G.PluribusHiveDBMData
	if not data then return -40 end
	if data.BuildIndex then data:BuildIndex() end
	local db = dbm:GetDB()
	local y = -2

	-- Info banner showing Python-generated DB source & Forever raid notice
	local infoCard = UI:CreateCard(c, w, 46)
	infoCard:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
	local srcTxt = string.format("|cff38bdf8Quelle: %s|r  |cff4ade80(%d Regeln · Warntöne aktiv)|r", tostring(data.sourceLabel or "Python"), #(data.GENERAL_ENEMY_SPELLS or {}))
	local i1 = UI:CreateLabel(infoCard, srcTxt, 1, 1, 1, "GameFontHighlightSmall")
	i1:SetPoint("TOPLEFT", infoCard, "TOPLEFT", 10, -7)
	local i2 = UI:CreateLabel(infoCard, "|cfffbbf24Hinweis:|r " .. tostring(data.raidsNotice or ""), 0.85, 0.88, 0.94, "GameFontHighlightSmall")
	i2:SetPoint("TOPLEFT", i1, "BOTTOMLEFT", 0, -4)
	i2:SetWidth(w - 20); i2:SetJustifyH("LEFT")
	y = y - 52

	-- Category filter tabs (Python-generated groups: Alle Mobs, Dungeons, DataDump Gelernt, PvP)
	local rx = 0
	for idx, rKey in ipairs(data.RAID_ORDER or {}) do
		local grp = data.RAIDS[rKey]
		if grp then
			local short = grp.name:gsub("%s*%([^)]+%)$", ""):sub(1, 22)
			local btn = UI:CreateButton(c, short, 174, 24, function()
				dbm.selectedRaid = rKey
				dbm:RefreshUI()
			end, dbm.selectedRaid == rKey)
			btn:SetPoint("TOPLEFT", c, "TOPLEFT", rx, y)
			rx = rx + 178
			if idx % 4 == 0 then
				rx = 0
				y = y - 28
			end
		end
	end
	if rx > 0 then y = y - 30 end
	y = y - 4

	local grp = data.RAIDS[dbm.selectedRaid] or data.RAIDS[data.RAID_ORDER[1]]
	if not grp then return y end

	local gHdr = UI:CreateLabel(c, string.format("|cff38bdf8%s|r  |cff94a3b8— %s|r", grp.name, grp.subtitle or ""), 1, 1, 1, "GameFontNormal")
	gHdr:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
	y = y - 22

	if #(grp.bosses or {}) == 0 then
		local empty = UI:CreateLabel(c, "Noch keine Einträge in dieser Kategorie. Sobald du neue Forever-Mobs oder zukünftige Raids bekämpfst, zeichnet HiveDataDump deren Fähigkeiten auf -> Python-Skript (--import-dump) kompiliert sie automatisch hierher!", 0.75, 0.82, 0.92, "GameFontHighlightSmall")
		empty:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y - 6)
		empty:SetWidth(w - 16); empty:SetJustifyH("LEFT")
		return y - 46
	end

	for idx, boss in ipairs(grp.bosses or {}) do
		local enabled = db.disabledBosses[boss.id] ~= true
		local rec = db.records[boss.id]
		local card = UI:CreateListRow(c, w, 54, idx, nil)
		card:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)

		local tgl = UI:CreateButton(card, enabled and "|cff4ade80AN|r" or "|cfff87171AUS|r", 42, 22, function()
			db.disabledBosses[boss.id] = enabled and true or nil
			dbm:RefreshUI()
		end, enabled)
		tgl:SetPoint("LEFT", card, "LEFT", 8, 0)

		local recTxt = rec and string.format(" |cff4ade80(%dS / %dW%s)|r", rec.kills or 0, rec.wipes or 0, rec.bestTime and (" · Rekord " .. FormatClock(rec.bestTime)) or "") or ""
		local rngTxt = boss.range and (" |cfffbbf24[" .. boss.range .. "m Abstand]|r") or ""
		local l1 = UI:CreateLabel(card, "|cffffffff" .. boss.name .. "|r" .. rngTxt .. recTxt, 1, 1, 1, "GameFontNormal")
		l1:SetPoint("TOPLEFT", tgl, "TOPRIGHT", 10, 10)

		local abNames = {}
		for _, t in ipairs(boss.timers or {}) do
			table.insert(abNames, t.label:gsub("%s*%([^)]+%)", "") .. (t.cd > 0 and (" (" .. t.cd .. "s)") or ""))
		end
		local l2 = UI:CreateLabel(card, "|cff94a3b8Timer: " .. table.concat(abNames, " · "):sub(1, 96) .. "|r", 0.72, 0.80, 0.90, "GameFontHighlightSmall")
		l2:SetPoint("TOPLEFT", l1, "BOTTOMLEFT", 0, -4)

		local simBtn = UI:CreateButton(card, "Vorschau", 72, 22, function()
			for _, t in ipairs(boss.timers or {}) do
				dbm:StartTimer("sim_" .. t.key, t.label, math.min(20, math.max(5, t.first > 0 and t.first or t.cd or 10)), t.cat, t.icon, false)
			end
			if boss.range then dbm:ToggleRangeCheck(boss.range, true) end
			dbm:ShowSpecialWarning("Boss-Vorschau: " .. boss.name, "phase", true)
		end)
		simBtn:SetPoint("RIGHT", card, "RIGHT", -8, 0)

		y = y - 58
	end
	return y
end

local function RenderToolsTab(c, w)
	local UI = _G.PluribusUIFramework
	local dbm = PluribusHiveDBM
	local y = -4

	-- Pull & Break Card
	local pbCard = UI:CreateCard(c, w, 74)
	pbCard:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
	local pbTitle = UI:CreateLabel(pbCard, "|cff38bdf8Pull- & Pausen-Timer (Voll kompatibel mit DBM D4 & BigWigs Sync):|r", 1, 1, 1, "GameFontNormal")
	pbTitle:SetPoint("TOPLEFT", pbCard, "TOPLEFT", 12, -10)

	local p10 = UI:CreateButton(pbCard, "Pull 10s", 88, 24, function() dbm:StartPull(10) end, true)
	p10:SetPoint("TOPLEFT", pbTitle, "BOTTOMLEFT", 0, -10)
	local p15 = UI:CreateButton(pbCard, "Pull 15s", 88, 24, function() dbm:StartPull(15) end)
	p15:SetPoint("LEFT", p10, "RIGHT", 6, 0)
	local b5 = UI:CreateButton(pbCard, "Pause 5 Min", 104, 24, function() dbm:StartBreak(5) end)
	b5:SetPoint("LEFT", p15, "RIGHT", 12, 0)
	local b10 = UI:CreateButton(pbCard, "Pause 10 Min", 108, 24, function() dbm:StartBreak(10) end)
	b10:SetPoint("LEFT", b5, "RIGHT", 6, 0)
	local stopBtn = UI:CreateButton(pbCard, "Alle Timer leeren", 128, 24, function()
		dbm.timers = {}
		UI:ShowNotification("|cff94a3b8Alle DBM-Timer geleert.|r", 2.0)
	end)
	stopBtn:SetPoint("RIGHT", pbCard, "RIGHT", -12, -12)
	y = y - 82

	-- HUD Modules Card (Range Check, InfoFrame, Unlock Anchors)
	local hudCard = UI:CreateCard(c, w, 108)
	hudCard:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
	local hudTitle = UI:CreateLabel(hudCard, "|cff4ade80HUD-Fenster (Abstands-Radar, InfoFrame & Anker-Positionierung):|r", 1, 1, 1, "GameFontNormal")
	hudTitle:SetPoint("TOPLEFT", hudCard, "TOPLEFT", 12, -10)

	local r10 = UI:CreateButton(hudCard, "Abstand 10m", 102, 24, function() dbm:ToggleRangeCheck(10) end)
	r10:SetPoint("TOPLEFT", hudTitle, "BOTTOMLEFT", 0, -10)
	local r15 = UI:CreateButton(hudCard, "Abstand 15m", 102, 24, function() dbm:ToggleRangeCheck(15) end)
	r15:SetPoint("LEFT", r10, "RIGHT", 6, 0)
	local r20 = UI:CreateButton(hudCard, "Abstand 20m", 102, 24, function() dbm:ToggleRangeCheck(20) end)
	r20:SetPoint("LEFT", r15, "RIGHT", 6, 0)
	local infBtn = UI:CreateButton(hudCard, "InfoFrame An/Aus", 132, 24, function() dbm:ToggleInfoFrame() end)
	infBtn:SetPoint("LEFT", r20, "RIGHT", 10, 0)

	local ulkBtn = UI:CreateButton(hudCard, dbm.anchorsUnlocked and "Anker sperren" or "Anker entsperren", 180, 26, function()
		dbm:SetAnchorsUnlocked(not dbm.anchorsUnlocked)
	end)
	ulkBtn:SetPoint("TOPLEFT", r10, "BOTTOMLEFT", 0, -10)

	return y - 116
end

local function RenderStatsTab(c, w)
	local UI = _G.PluribusUIFramework
	local db = PluribusHiveDBM:GetDB()
	local y = -4
	local rows = {}
	for id, rec in pairs(db.records or {}) do
		table.insert(rows, { id = id, name = rec.name or id, kills = rec.kills or 0, wipes = rec.wipes or 0, bestTime = rec.bestTime })
	end
	table.sort(rows, function(a, b) return a.kills > b.kills end)

	if #rows == 0 then
		local empty = UI:CreateLabel(c, "Noch keine Boss-Rekorde aufgezeichnet. Sobald du deinen ersten Boss mit Pluribus DBM bekämpfst, erscheinen hier Siege, Wipes & Bestzeiten!", 0.74, 0.82, 0.92)
		empty:SetPoint("TOPLEFT", c, "TOPLEFT", 8, -12)
		empty:SetWidth(w - 16)
		return -60
	end

	for idx, r in ipairs(rows) do
		local row = UI:CreateListRow(c, w, 30, idx, nil)
		row:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
		local l1 = UI:CreateLabel(row, "|cffffffff" .. r.name .. "|r", 1, 1, 1, "GameFontNormal")
		l1:SetPoint("LEFT", row, "LEFT", 10, 0)
		local l2 = UI:CreateLabel(row, string.format("|cff4ade80%d Siege|r  ·  |cfff87171%d Wipes|r  ·  Bestzeit: |cfffbbf24%s|r",
			r.kills, r.wipes, r.bestTime and FormatClock(r.bestTime) or "-"), 1, 1, 1, "GameFontHighlightSmall")
		l2:SetPoint("RIGHT", row, "RIGHT", -10, 0)
		y = y - 32
	end

	local rstBtn = UI:CreateButton(c, "Alle Kampf-Statistiken zurücksetzen", 240, 24, function()
		db.records = {}
		PluribusHiveDBM:RefreshUI()
	end)
	rstBtn:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y - 10)
	return y - 42
end

function PluribusHiveDBM:RefreshUI()
	local f = self.frame
	local UI = _G.PluribusUIFramework
	if not f or not f:IsVisible() or not UI then return end

	if f.lockBtn then
		f.lockBtn:SetText(self.anchorsUnlocked and "Anker sperren" or "Anker bewegen")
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
	local w = math.max(620, math.floor((f:GetWidth() or 800) - 66))
	c:SetWidth(w)
	local endY = -100
	if self.activeTab == "options" then
		self.activeTab = "bosses"
	end
	if self.activeTab == "bosses" then endY = RenderBossesTab(c, w)
	elseif self.activeTab == "tools" then endY = RenderToolsTab(c, w)
	elseif self.activeTab == "stats" then endY = RenderStatsTab(c, w) end
	c:SetHeight(math.max(420, math.abs(endY) + 20))
end

function PluribusHiveDBM:Open(tabKey)
	if not self.initialized and self.Initialize then self:Initialize() end
	if tabKey then self.activeTab = tabKey end
	local f = self:CreateFrame()
	if not f then return end
	f:Show()
	if _G.PluribusUIFramework and _G.PluribusUIFramework.BringToFront then
		_G.PluribusUIFramework:BringToFront(f)
	end
	self:RefreshUI()
end

function PluribusHiveDBM:Toggle(tabKey)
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
-- INITIALIZATION & EVENT REGISTRATION (Zero CLEU, Zero Taint)
-- ============================================================================
function PluribusHiveDBM:Initialize()
	if self.initialized then return end
	self.initialized = true

	if _G.PluribusHiveDBMData and _G.PluribusHiveDBMData.BuildIndex then
		_G.PluribusHiveDBMData:BuildIndex()
	end
	if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
		pcall(C_ChatInfo.RegisterAddonMessagePrefix, "D4")
		pcall(C_ChatInfo.RegisterAddonMessagePrefix, "BigWigs")
	elseif RegisterAddonMessagePrefix then
		pcall(RegisterAddonMessagePrefix, "D4")
		pcall(RegisterAddonMessagePrefix, "BigWigs")
	end

	-- Listen to PLBHIVE DBM messages as well
	if _G.PluribusHive and _G.PluribusHive.RegisterHandler then
		_G.PluribusHive:RegisterHandler("DBM_PULL", function(sender, payload)
			if sender == _G.PluribusHive:GetPlayerShortName() then return end
			local sec = tonumber(payload)
			if sec and sec > 0 then PluribusHiveDBM:StartPull(sec, true) end
		end)
		_G.PluribusHive:RegisterHandler("DBM_BREAK", function(sender, payload)
			if sender == _G.PluribusHive:GetPlayerShortName() then return end
			local sec = tonumber(payload)
			if sec and sec > 0 then PluribusHiveDBM:StartBreak(sec / 60, true) end
		end)
		_G.PluribusHive:RegisterHandler("DBM_CUSTOM", function(sender, payload)
			if sender == _G.PluribusHive:GetPlayerShortName() then return end
			local secStr, lbl = tostring(payload or ""):match("^(%d+)|(.*)$")
			if secStr then PluribusHiveDBM:StartCustomTimer(tonumber(secStr), lbl, false, true) end
		end)
	end

	local evFrame = CreateFrame("Frame")
	local events = {
		"ENCOUNTER_START",
		"ENCOUNTER_END",
		"PLAYER_REGEN_DISABLED",
		"PLAYER_REGEN_ENABLED",
		"PLAYER_TARGET_CHANGED",
		"UNIT_HEALTH",
		"UNIT_AURA",
		"UNIT_SPELLCAST_START",
		"UNIT_SPELLCAST_STOP",
		"UNIT_SPELLCAST_INTERRUPTED",
		"UNIT_SPELLCAST_SUCCEEDED",
		"UNIT_SPELLCAST_CHANNEL_START",
		"UNIT_SPELLCAST_CHANNEL_STOP",
		"CHAT_MSG_MONSTER_YELL",
		"CHAT_MSG_MONSTER_EMOTE",
		"CHAT_MSG_RAID_BOSS_EMOTE",
		"CHAT_MSG_BG_SYSTEM_HORDE",
		"CHAT_MSG_BG_SYSTEM_ALLIANCE",
		"CHAT_MSG_BG_SYSTEM_NEUTRAL",
		"CHAT_MSG_WHISPER",
		"CHAT_MSG_ADDON",
		"CINEMATIC_START",
	}
	for _, ev in ipairs(events) do
		pcall(evFrame.RegisterEvent, evFrame, ev)
	end

	evFrame:SetScript("OnEvent", function(_, event, arg1, arg2, arg3, arg4, arg5)
		local db = PluribusHiveDBM:GetDB()
		if db.prefs.enabled == false then return end
		local data = _G.PluribusHiveDBMData

		if event == "ENCOUNTER_START" then
			local bName = SafeStrDBM(arg2)
			local boss = bName ~= "" and data and data:FindBossByName(bName)
			if boss then PluribusHiveDBM:StartBossEncounter(boss) end
		elseif event == "ENCOUNTER_END" then
			local suc = (not IsSecretDBM(arg5)) and (tonumber(arg5) == 1) or false
			PluribusHiveDBM:EndBossEncounter(suc)
		elseif event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_TARGET_CHANGED" then
			if event == "PLAYER_TARGET_CHANGED" then
				PluribusHiveDBM:CancelUnitCastTimer("target")
				if UnitExists and UnitExists("target") then
					if UnitCastingInfo and pcall(function() return UnitCastingInfo("target") end) and UnitCastingInfo("target") then
						PluribusHiveDBM:HandleEnemyUnitCast("target", false, nil)
					elseif UnitChannelInfo and pcall(function() return UnitChannelInfo("target") end) and UnitChannelInfo("target") then
						PluribusHiveDBM:HandleEnemyUnitCast("target", true, nil)
					end
				end
			end
			local inCombat = (event == "PLAYER_REGEN_DISABLED") or (UnitAffectingCombat and UnitAffectingCombat("player"))
			if inCombat and UnitExists and UnitExists("target") then
				local tName = SafeStrDBM(UnitName and UnitName("target"))
				local boss = tName ~= "" and data and data:FindBossByName(tName)
				if boss then
					PluribusHiveDBM:StartBossEncounter(boss)
					PluribusHiveDBM:CheckBossHealthAndPhases("target")
				end
			end
		elseif event == "PLAYER_REGEN_ENABLED" then
			if PluribusHiveDBM.activeBoss then
				local died = UnitIsDeadOrGhost and UnitIsDeadOrGhost("player")
				PluribusHiveDBM:EndBossEncounter(not died and (PluribusHiveDBM.bossLastHP or 100) <= 2)
			end
		elseif event == "UNIT_HEALTH" then
			if PluribusHiveDBM.activeBoss and not IsSecretDBM(arg1) and (arg1 == "target" or arg1 == "boss1" or arg1 == "focus") then
				PluribusHiveDBM:CheckBossHealthAndPhases(arg1)
			end
		elseif event == "UNIT_AURA" and not IsSecretDBM(arg1) then
			if arg1 == "player" then
				PluribusHiveDBM:CheckPlayerSelfDebuffs()
			elseif type(arg1) == "string" and arg1 ~= "pet" then
				PluribusHiveDBM:CheckEnemyUnitBuffs(arg1)
			end
		elseif event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_INTERRUPTED" or event == "UNIT_SPELLCAST_CHANNEL_STOP" then
			if not IsSecretDBM(arg1) and type(arg1) == "string" then
				PluribusHiveDBM:CancelUnitCastTimer(arg1)
			end
		elseif event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_SUCCEEDED" or event == "UNIT_SPELLCAST_CHANNEL_START" then
			if not IsSecretDBM(arg1) and arg1 ~= "player" and arg1 ~= "pet" then
				local spellId = (not IsSecretDBM(arg3)) and tonumber(arg3) or nil
				local spellName
				if spellId then
					if _G.PluribusUtils and _G.PluribusUtils.GetSpellName then
						spellName = _G.PluribusUtils:GetSpellName(spellId)
					elseif C_Spell and C_Spell.GetSpellName then
						local okS, n = pcall(C_Spell.GetSpellName, spellId)
						if okS then spellName = n end
					elseif C_Spell and C_Spell.GetSpellInfo then
						local okS, info = pcall(C_Spell.GetSpellInfo, spellId)
						if okS and type(info) == "table" then spellName = info.name end
					elseif GetSpellInfo then
						local okS, n = pcall(GetSpellInfo, spellId)
						if okS then spellName = n end
					end
				end
				if not spellName and not IsSecretDBM(arg2) and type(arg2) == "string" then
					spellName = arg2
				end
				spellName = SafeStrDBM(spellName)
				if spellName ~= "" then
					if not PluribusHiveDBM.activeBoss and UnitName and data then
						local uName = SafeStrDBM(UnitName(arg1))
						local b = uName ~= "" and data:FindBossByName(uName)
						if b then PluribusHiveDBM:StartBossEncounter(b) end
					end
					PluribusHiveDBM:MatchTriggerText(spellName)
				end
				if event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_CHANNEL_START" then
					PluribusHiveDBM:HandleEnemyUnitCast(arg1, event == "UNIT_SPELLCAST_CHANNEL_START", spellName, spellId)
				elseif event == "UNIT_SPELLCAST_SUCCEEDED" and spellName ~= "" and data and data.MatchGeneralEnemySpell then
					local okAtk, canAtk = pcall(UnitCanAttack, "player", arg1)
					if okAtk and canAtk and db.prefs.trackNormalEnemies ~= false then
						if db.prefs.recordToDataDump ~= false and _G.PluribusHiveDataDump and _G.PluribusHiveDataDump.RecordMobAbility then
							pcall(_G.PluribusHiveDataDump.RecordMobAbility, _G.PluribusHiveDataDump, arg1, spellName, spellId, 0, false)
						end
						local m = data:MatchGeneralEnemySpell(spellName, spellId, nil)
						local urg = m and (tonumber(m.urgency) or 1) or 1
						if m and urg >= 2 and m.warn and m.warn ~= "" then
							local uLbl = SafeStrDBM(UnitName and UnitName(arg1))
							local nowT = GetTime and GetTime() or 0
							local wk = tostring(arg1) .. "_inst_" .. spellName
							PluribusHiveDBM._lastMobWarn = PluribusHiveDBM._lastMobWarn or {}
							if (nowT - (PluribusHiveDBM._lastMobWarn[wk] or 0)) >= 3.5 then
								PluribusHiveDBM._lastMobWarn[wk] = nowT
								local playS = (urg >= 3) or (arg1 == "target" or arg1 == "focus")
								PluribusHiveDBM:ShowSpecialWarning((uLbl ~= "" and (uLbl .. " — ") or "") .. m.warn, m.cat, playS, urg, m.sound)
							end
						end
					end
				end
			end
		elseif event == "CHAT_MSG_MONSTER_YELL" or event == "CHAT_MSG_MONSTER_EMOTE" or event == "CHAT_MSG_RAID_BOSS_EMOTE"
			or event == "CHAT_MSG_BG_SYSTEM_HORDE" or event == "CHAT_MSG_BG_SYSTEM_ALLIANCE" or event == "CHAT_MSG_BG_SYSTEM_NEUTRAL" then
			local senderTxt = SafeStrDBM(arg2)
			local bodyTxt = SafeStrDBM(arg1)
			if not PluribusHiveDBM.activeBoss and senderTxt ~= "" and data then
				local b = data:FindBossByName(senderTxt)
				if b then PluribusHiveDBM:StartBossEncounter(b) end
			end
			if bodyTxt ~= "" then
				PluribusHiveDBM:MatchTriggerText(bodyTxt)
			end
		elseif event == "CHAT_MSG_WHISPER" then
			-- Automatic WHISPER SendChatMessage in combat is blocked on WoW 1.60.1 (ADDON_ACTION_BLOCKED); skip cleanly
		elseif event == "CHAT_MSG_ADDON" then
			if not IsSecretDBM(arg1) and not IsSecretDBM(arg2) and (arg1 == "D4" or arg1 == "BigWigs") and type(arg2) == "string" then
				local myName = SafeStrDBM(UnitName and UnitName("player"))
				local senderShort = SafeStrDBM(arg4):gsub("%-.+$", "")
				if senderShort ~= myName then
					local cmd, v1, v2
					if strsplit then
						cmd, v1, v2 = strsplit("\t", arg2)
					else
						cmd, v1, v2 = arg2:match("^([^\t]+)\t?([^\t]*)\t?(.*)$")
					end
					if arg1 == "D4" then
						if cmd == "PT" and tonumber(v1) then
							PluribusHiveDBM:StartPull(tonumber(v1), true)
						elseif cmd == "BT" and tonumber(v1) then
							PluribusHiveDBM:StartBreak(tonumber(v1) / 60, true)
						elseif cmd == "U" and tonumber(v1) then
							PluribusHiveDBM:StartCustomTimer(tonumber(v1), (v2 and v2 ~= "") and v2 or "Raid-Timer", false, true)
						end
					elseif arg1 == "BigWigs" then
						local bwCmd, bwVal = arg2:match("^(%a+)%s+(%d+)")
						if bwCmd == "Pull" and tonumber(bwVal) then
							PluribusHiveDBM:StartPull(tonumber(bwVal), true)
						elseif bwCmd == "Break" and tonumber(bwVal) then
							PluribusHiveDBM:StartBreak(tonumber(bwVal) / 60, true)
						end
					end
				end
			end
		elseif event == "CINEMATIC_START" then
			if db.prefs.skipRaidCinematics == true and not (InCombatLockdown and InCombatLockdown()) then
				local inInst = IsInInstance and select(1, IsInInstance())
				if inInst and CinematicFrame_CancelCinematic then
					pcall(CinematicFrame_CancelCinematic)
				end
			end
		end
	end)
	self.eventFrame = evFrame
end

return PluribusHiveDBM
