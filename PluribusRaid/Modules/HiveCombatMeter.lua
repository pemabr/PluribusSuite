-- PluribusCore Integrated Combat Meter (HiveCombatMeter)
-- Self-contained real-time Damage (DPS), Healing (HPS) & Deaths tracker for WoW Classic Era / Forever 1.60.1
-- Strictly Lua 5.1 compatible, zero external addon dependencies.

local PluribusCombatMeter = {
	mode = "dps", -- dps | hps | deaths
	inCombat = false,
	startTime = nil,
	duration = 0,
	actors = {},  -- [name] = { name, class, damage, healing, deaths }
	deaths = {},  -- { { name, class, time, killer, spell, amount } }
	frame = nil,
	initialized = false,
	lastRefresh = 0,
}

_G.PluribusCombatMeter = PluribusCombatMeter
_G.PluribusHiveCombatMeter = PluribusCombatMeter

local function CleanName(raw)
	if not raw then return "Unknown" end
	return tostring(raw):gsub("%-.+$", "")
end

local CL_AFFIL_MINE = 0x00000001
local CL_AFFIL_PARTY = 0x00000002
local CL_AFFIL_RAID = 0x00000004
local CL_REACTION_FRIENDLY = 0x00000010

local function GetSafeRaidCount()
	if GetNumRaidMembers then
		local r = GetNumRaidMembers() or 0
		if r > 0 then return r end
	end
	if IsInRaid and IsInRaid() and GetNumGroupMembers then
		return GetNumGroupMembers() or 0
	end
	return 0
end

local function GetSafePartyCount()
	if GetNumPartyMembers then
		local p = GetNumPartyMembers() or 0
		if p > 0 then return p end
	end
	if GetNumSubgroupMembers then
		local s = GetNumSubgroupMembers() or 0
		if s > 0 then return s end
	end
	if GetNumGroupMembers then
		local g = GetNumGroupMembers() or 0
		if g > 1 then return g - 1 end
	end
	return 0
end

local function GetSafeGroupSize()
	if GetNumGroupMembers then
		local g = GetNumGroupMembers() or 0
		if g > 0 then return g end
	end
	local r = GetSafeRaidCount()
	if r > 0 then return r end
	local p = GetSafePartyCount()
	return p > 0 and (p + 1) or 0
end

local function ResolveUnitClass(name)
	if not name then return "WARRIOR" end
	local clean = CleanName(name)
	-- Fast O(1) Hive guild/party cache lookup first before iterating up to 40 raid unit tokens
	if _G.PluribusHive and _G.PluribusHive.members and _G.PluribusHive.members[clean] and _G.PluribusHive.members[clean].class then
		return _G.PluribusHive.members[clean].class
	end
	if UnitName and UnitClass then
		if CleanName(UnitName("player")) == clean then
			local _, c = UnitClass("player")
			if c then return c end
		end
		local raidN = GetSafeRaidCount()
		if raidN > 0 then
			for i = 1, math.min(40, raidN) do
				local u = "raid" .. i
				if UnitExists(u) and CleanName(UnitName(u)) == clean then
					local _, c = UnitClass(u)
					if c then return c end
				end
			end
		else
			local partyN = GetSafePartyCount()
			if partyN > 0 then
				for i = 1, math.min(4, partyN) do
					local u = "party" .. i
					if UnitExists(u) and CleanName(UnitName(u)) == clean then
						local _, c = UnitClass(u)
						if c then return c end
					end
				end
			end
		end
	end
	return "WARRIOR"
end

local function IsFriendlyGroupMember(flags, name)
	if not name then return false end
	if UnitName and CleanName(UnitName("player")) == CleanName(name) then
		return true
	end
	local numFlags = tonumber(flags)
	if numFlags then
		local affilMask = (COMBATLOG_OBJECT_AFFILIATION_MINE or CL_AFFIL_MINE)
			+ (COMBATLOG_OBJECT_AFFILIATION_PARTY or CL_AFFIL_PARTY)
			+ (COMBATLOG_OBJECT_AFFILIATION_RAID or CL_AFFIL_RAID)
		if bit and bit.band then
			if bit.band(numFlags, affilMask) > 0 then
				return true
			end
		else
			-- Pure Lua 5.1 fallback for affiliation bits (0x1 | 0x2 | 0x4)
			if (math.floor(numFlags) % 8) > 0 then
				return true
			end
		end
	end
	return false
end

local function EnsureActor(name)
	local clean = CleanName(name)
	local a = PluribusCombatMeter.actors[clean]
	if not a then
		a = {
			name = clean,
			class = ResolveUnitClass(clean),
			damage = 0,
			healing = 0,
			deaths = 0,
		}
		PluribusCombatMeter.actors[clean] = a
	end
	return a
end

function PluribusCombatMeter:GetDuration()
	if self.inCombat and self.startTime then
		return math.max(1, (GetTime and GetTime() or 0) - self.startTime)
	end
	return math.max(1, self.duration or 0)
end

function PluribusCombatMeter:Reset()
	self.actors = {}
	self.deaths = {}
	self.duration = 0
	self.startTime = self.inCombat and (GetTime and GetTime() or 0) or nil
	self:Refresh(true)
	if _G.PluribusUIFramework then
		_G.PluribusUIFramework:ShowNotification("Combat Meter Segment zurückgesetzt.", 2.0)
	end
end

function PluribusCombatMeter:GetSortedRows(mode)
	mode = mode or self.mode or "dps"
	local dur = self:GetDuration()
	local rows = {}
	if mode == "deaths" then
		for _, d in ipairs(self.deaths) do
			table.insert(rows, d)
		end
		return rows
	end
	for _, a in pairs(self.actors) do
		local total = (mode == "hps") and (a.healing or 0) or (a.damage or 0)
		if total > 0 then
			table.insert(rows, {
				name = a.name,
				class = a.class,
				total = total,
				perSec = total / dur,
			})
		end
	end
	table.sort(rows, function(x, y) return x.total > y.total end)
	return rows
end

function PluribusCombatMeter:FormatReport(mode, limit)
	mode = mode or self.mode or "dps"
	limit = limit or 5
	local dur = self:GetDuration()
	local rows = self:GetSortedRows(mode)
	local lines = {
		string.format("[Pluribus Combat Meter] %s (%.1fs)", mode == "hps" and "Healing (HPS)" or (mode == "deaths" and "Deaths" or "Damage (DPS)"), dur)
	}
	if mode == "deaths" then
		for i = 1, math.min(limit, #rows) do
			local d = rows[i]
			table.insert(lines, string.format("%d. %s — %s (%s)", i, d.name, d.killer or "Unknown", d.timeStr or ""))
		end
	else
		for i = 1, math.min(limit, #rows) do
			local r = rows[i]
			table.insert(lines, string.format("%d. %s: %d (%.1f/s)", i, r.name, math.floor(r.total), r.perSec))
		end
	end
	return lines
end

function PluribusCombatMeter:ReportToChat()
	local lines = self:FormatReport(self.mode, 5)
	if #lines <= 1 then
		if _G.PluribusUIFramework then
			_G.PluribusUIFramework:ShowNotification("Keine Kampfdaten im aktuellen Segment.", 2.0)
		end
		return
	end
	local channel = nil
	if (IsInRaid and IsInRaid()) or GetSafeRaidCount() > 0 then
		channel = "RAID"
	elseif GetSafeGroupSize() > 1 then
		channel = "PARTY"
	end
	local inCombat = (InCombatLockdown and InCombatLockdown()) or false
	if not (channel and SendChatMessage and not inCombat) then
		for _, ln in ipairs(lines) do
			print("|cff38bdf8" .. ln .. "|r")
		end
		return
	end

	-- Throttle multi-line reports (0.5s spacing) to avoid server chat-flood disconnects
	local scheduleFn = nil
	if _G.PluribusCore and _G.PluribusCore.After then
		scheduleFn = function(delay, cb) _G.PluribusCore:After(delay, cb) end
	elseif C_Timer and C_Timer.After then
		scheduleFn = function(delay, cb) C_Timer.After(delay, cb) end
	end

	pcall(SendChatMessage, lines[1], channel)
	for i = 2, #lines do
		local lineText = lines[i]
		local delay = (i - 1) * 0.5
		if scheduleFn then
			scheduleFn(delay, function()
				if SendChatMessage and not (InCombatLockdown and InCombatLockdown()) then
					pcall(SendChatMessage, lineText, channel)
				end
			end)
		else
			pcall(SendChatMessage, lineText, channel)
		end
	end
end

local function IsSecretVal(v)
	if _G.PluribusUtils and _G.PluribusUtils.IsSecret then
		return _G.PluribusUtils:IsSecret(v)
	end
	if type(_G.issecretvalue) == "function" then
		local ok, res = pcall(_G.issecretvalue, v)
		if ok and res then return true end
	end
	return false
end

local function SafeNum(v)
	if v == nil or IsSecretVal(v) then return nil end
	local ok, n = pcall(tonumber, v)
	if ok and type(n) == "number" then return n end
	return nil
end

local function SafeStr(v)
	if v == nil or IsSecretVal(v) then return nil end
	local ok, s = pcall(tostring, v)
	if ok and type(s) == "string" then return s end
	return nil
end

-- WoW Forever 1.60.1 / 12.0 Native Blizzard C_DamageMeter Integration (zero CLEU, zero taint!)
function PluribusCombatMeter:ReadNativeDamageMeterRows(mode)
	local dm = _G.C_DamageMeter
	if not dm or type(dm.GetCombatSessionFromType) ~= "function" then return nil, nil end

	local sessionEnum = (_G.Enum and _G.Enum.DamageMeterSessionType) or {}
	local typeEnum = (_G.Enum and _G.Enum.DamageMeterType) or {}
	local meterType = (mode == "hps" and (typeEnum.HealingDone or 2))
		or (mode == "deaths" and (typeEnum.Deaths or 5))
		or (typeEnum.DamageDone or 0)

	local sessionOrder = {
		sessionEnum.Current or 1,
		sessionEnum.Overall or 0,
	}

	for _, sType in ipairs(sessionOrder) do
		local ok, session = pcall(dm.GetCombatSessionFromType, sType, meterType)
		if ok and type(session) == "table" and not IsSecretVal(session) then
			local sources = session.combatSources
			if type(sources) == "table" and not IsSecretVal(sources) and #sources > 0 then
				local dur = SafeNum(session.durationSeconds) or self:GetDuration()
				if dur <= 0 then dur = 1 end
				local out = {}
				for _, src in ipairs(sources) do
					if type(src) == "table" and not IsSecretVal(src) then
						local nm = SafeStr(src.name)
						local tot = SafeNum(src.totalAmount)
						local per = SafeNum(src.amountPerSecond)
						local cls = SafeStr(src.classFilename) or ResolveUnitClass(nm)
						if nm and tot and tot > 0 then
							if mode == "deaths" then
								table.insert(out, {
									name = CleanName(nm),
									class = cls,
									killer = string.format("%d Tode", math.floor(tot)),
									timeStr = "Live",
								})
							else
								table.insert(out, {
									name = CleanName(nm),
									class = cls,
									total = tot,
									perSec = per or (tot / dur),
								})
							end
						end
					end
				end
				if #out > 0 then
					if mode ~= "deaths" then
						table.sort(out, function(a, b) return a.total > b.total end)
					end
					return out, dur
				end
			end
		end
	end
	return nil, nil
end

function PluribusCombatMeter:RunTestPreview()
	local me = (UnitName and CleanName(UnitName("player"))) or "Spieler"
	local _, myCls = UnitClass and UnitClass("player") or nil, "DRUID"
	self.duration = 42.5
	self.inCombat = false
	self.actors = {
		[me] = { name = me, class = myCls or "WARRIOR", damage = 28450, healing = 19200, deaths = 0 },
		["Gilden-Krieger"] = { name = "Gilden-Krieger", class = "WARRIOR", damage = 31200, healing = 0, deaths = 0 },
		["Gilden-Magier"] = { name = "Gilden-Magier", class = "MAGE", damage = 26900, healing = 0, deaths = 0 },
		["Gilden-Priester"] = { name = "Gilden-Priester", class = "PRIEST", damage = 4800, healing = 34600, deaths = 0 },
		["Gilden-Schurke"] = { name = "Gilden-Schurke", class = "ROGUE", damage = 24100, healing = 0, deaths = 1 },
	}
	self.deaths = {
		{ name = "Gilden-Schurke", class = "ROGUE", killer = "Ragnaros (Test)", timeStr = date and date("%H:%M:%S") or "00:00" },
	}
	self:Refresh(true)
end

function PluribusCombatMeter:CreateWindow()
	if self.frame then return self.frame end
	local UI = _G.PluribusUIFramework
	if not UI then return nil end

	local f = UI:CreateFrame("PluribusCombatMeterFrame", UIParent, 490, 396, "Pluribus Combat Meter", "Live DPS · HPS · Deaths")
	f:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -316, 24)

	local tabs = {
		{ id = "dps", label = "Damage (DPS)", w = 124 },
		{ id = "hps", label = "Healing (HPS)", w = 124 },
		{ id = "deaths", label = "Deaths", w = 84 },
	}
	f.tabBtns = {}
	local tx = 14
	for _, td in ipairs(tabs) do
		local b = UI:CreateButton(f.content, td.label, td.w, 24, function()
			PluribusCombatMeter.mode = td.id
			PluribusCombatMeter:Refresh(true)
		end)
		b:SetPoint("TOPLEFT", f.content, "TOPLEFT", tx, -6)
		f.tabBtns[td.id] = b
		tx = tx + td.w + 6
	end

	local durLbl = UI:CreateLabel(f.content, "|cff94a3b8Segment:|r Aktuell  ·  |cff94a3b8Dauer:|r 0.0s", 0.82, 0.88, 0.96, "GameFontHighlightSmall")
	durLbl:SetPoint("TOPLEFT", f.content, "TOPLEFT", 14, -38)
	f.durLbl = durLbl

	local repBtn = UI:CreateButton(f.content, "Report", 64, 22, function()
		PluribusCombatMeter:ReportToChat()
	end, true)
	repBtn:SetPoint("TOPRIGHT", f.content, "TOPRIGHT", -14, -34)

	local rstBtn = UI:CreateButton(f.content, "Reset", 58, 22, function()
		PluribusCombatMeter:Reset()
	end)
	rstBtn:SetPoint("RIGHT", repBtn, "LEFT", -5, 0)

	local tstBtn = UI:CreateButton(f.content, "Test", 50, 22, function()
		PluribusCombatMeter:RunTestPreview()
	end)
	tstBtn:SetPoint("RIGHT", rstBtn, "LEFT", -5, 0)

	local listCard = UI:CreateCard(f.content, 462, 276)
	listCard:SetPoint("TOPLEFT", f.content, "TOPLEFT", 14, -64)
	listCard:SetPoint("BOTTOMRIGHT", f.content, "BOTTOMRIGHT", -14, 12)

	local scroll = UI:CreateScrollFrame(listCard, "PluribusCombatMeterScroll", 446, 260)
	scroll:SetPoint("TOPLEFT", listCard, "TOPLEFT", 8, -7)
	scroll:SetPoint("BOTTOMRIGHT", listCard, "BOTTOMRIGHT", -24, 7)
	f.listCard = listCard
	f.scroll = scroll

	f:SetScript("OnUpdate", function(selfF, el)
		selfF._tick = (selfF._tick or 0) + (el or 0)
		if selfF._tick < 0.75 then return end
		selfF._tick = 0
		if selfF:IsVisible() and (PluribusCombatMeter.inCombat or _G.C_DamageMeter) then
			PluribusCombatMeter:Refresh(true)
		end
	end)

	if UI.MakeResizable then
		UI:MakeResizable(f, {
			key = "combatmeter",
			minW = 420,
			minH = 260,
			maxW = 860,
			maxH = 720,
			onResize = function(nw, nh, isFinal)
				if f.scroll and f.scroll.content then
					f.scroll.content:SetWidth(math.max(360, nw - 66))
				end
				if isFinal and f:IsVisible() then
					PluribusCombatMeter:Refresh(true)
				end
			end,
		})
	end

	f:Hide()
	self.frame = f
	return f
end

function PluribusCombatMeter:Refresh(force)
	local f = self.frame
	if not f or not f:IsVisible() then return end
	local now = GetTime and GetTime() or 0
	if not force and (now - (self.lastRefresh or 0)) < 0.35 then return end
	self.lastRefresh = now

	local UI = _G.PluribusUIFramework
	if not UI then return end

	for id, b in pairs(f.tabBtns or {}) do
		if b.SetActiveState then b:SetActiveState(id == self.mode) end
	end

	-- Prefer Blizzard's native 12.0/1.60.1 C_DamageMeter feed when available (no CLEU needed!)
	local nativeRows, nativeDur = self:ReadNativeDamageMeterRows(self.mode)
	local rows = (nativeRows and #nativeRows > 0) and nativeRows or self:GetSortedRows(self.mode)
	local dur = nativeDur or self:GetDuration()
	local srcTag = (nativeRows and #nativeRows > 0) and " |cff4ade80(Live API)|r" or ""

	if f.durLbl then
		f.durLbl:SetText(string.format("|cff94a3b8Segment:|r %s  ·  |cff94a3b8Dauer:|r %.1fs%s",
			self.inCombat and "|cff4ade80Im Kampf|r" or "Aktuell", dur, srcTag))
	end

	local sc = f.scroll.content
	local barW = math.max(340, math.floor((f:GetWidth() or 490) - 76))
	sc:SetWidth(barW)

	self._barPool = self._barPool or {}
	self._deathRowPool = self._deathRowPool or {}

	if #rows == 0 then
		for i = 1, #self._barPool do self._barPool[i]:Hide() end
		for i = 1, #self._deathRowPool do self._deathRowPool[i]:Hide() end
		local emptyText = self.cleuRestricted
			and "|cff94a3b8Noch keine Kampfdaten in diesem Segment.\nStarte einen Kampf (nutzt Blizzard Live-DamageMeter API) oder klicke oben auf 'Test' für eine Vorschau.|r"
			or "|cff94a3b8Noch keine Kampfdaten aufgezeichnet. Starte einen Kampf für Live-DPS/HPS oder klicke 'Test'.|r"
		if not self._emptyLabel then
			self._emptyLabel = UI:CreateLabel(sc, emptyText, nil, nil, nil, "GameFontHighlightSmall")
			self._emptyLabel:SetPoint("TOPLEFT", sc, "TOPLEFT", 8, -10)
		else
			self._emptyLabel:SetText(emptyText)
		end
		self._emptyLabel:SetWidth(barW - 16)
		self._emptyLabel:Show()
		sc:SetHeight(240)
		return
	end

	if self._emptyLabel then
		self._emptyLabel:Hide()
	end

	local y = -2
	if self.mode == "deaths" then
		for i = 1, #self._barPool do self._barPool[i]:Hide() end
		for idx, d in ipairs(rows) do
			local row = self._deathRowPool[idx]
			if not row then
				row = UI:CreateListRow(sc, barW, 24, idx)
				local lbl = UI:CreateLabel(row, "", 1, 1, 1, "GameFontHighlightSmall")
				lbl:SetPoint("LEFT", row, "LEFT", 8, 0)
				row._lbl = lbl
				self._deathRowPool[idx] = row
			end
			row:SetWidth(barW)
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", sc, "TOPLEFT", 0, y)
			local _, _, _, hex = UI:GetClassColor(d.class)
			row._lbl:SetText(string.format("|cff94a3b8%s|r  %s%s|r  |cfff87171%s|r",
				d.timeStr or "", hex, d.name, d.killer or "Unbekannt"))
			row:Show()
			y = y - 26
		end
		for i = #rows + 1, #self._deathRowPool do
			self._deathRowPool[i]:Hide()
		end
	else
		for i = 1, #self._deathRowPool do self._deathRowPool[i]:Hide() end
		local maxVal = rows[1].total > 0 and rows[1].total or 1
		local sumTotal = 0
		for _, r in ipairs(rows) do sumTotal = sumTotal + r.total end
		if sumTotal <= 0 then sumTotal = 1 end

		for idx, r in ipairs(rows) do
			local cr, cg, cb = UI:GetClassColor(r.class)
			local bar = self._barPool[idx]
			if not bar then
				bar = UI:CreateStatusBar(sc, barW, 22, cr, cg, cb)
				self._barPool[idx] = bar
			end
			bar:SetWidth(barW)
			bar:ClearAllPoints()
			bar:SetPoint("TOPLEFT", sc, "TOPLEFT", 0, y)
			local pct = (r.total / maxVal) * 100
			local share = (r.total / sumTotal) * 100
			bar:SetBarData(
				pct,
				string.format("%d. %s", idx, r.name),
				string.format("%d (%.1f/s · %.0f%%)", math.floor(r.total), r.perSec, share),
				cr, cg, cb
			)
			bar:Show()
			y = y - 25
		end
		for i = #rows + 1, #self._barPool do
			self._barPool[i]:Hide()
		end
	end
	sc:SetHeight(math.max(240, math.abs(y) + 8))
end

function PluribusCombatMeter:Toggle(mode)
	if not self.initialized and self.Initialize then self:Initialize() end
	if mode then self.mode = mode end
	local f = self:CreateWindow()
	if not f then return end
	if f:IsVisible() and not mode then
		f:Hide()
	else
		f:Show()
		if _G.PluribusUIFramework and _G.PluribusUIFramework.BringToFront then
			_G.PluribusUIFramework:BringToFront(f)
		end
		self:Refresh(true)
	end
end

function PluribusCombatMeter:Show(mode)
	if not self.initialized and self.Initialize then self:Initialize() end
	if mode then self.mode = mode end
	local f = self:CreateWindow()
	if not f then return end
	f:Show()
	if _G.PluribusUIFramework and _G.PluribusUIFramework.BringToFront then
		_G.PluribusUIFramework:BringToFront(f)
	end
	self:Refresh(true)
end

local function IsRestrictedCombatLogEngine()
	return (type(_G.issecretvalue) == "function")
		or (type(_G.canaccessvalue) == "function")
		or (_G.C_DamageMeter ~= nil)
end

function PluribusCombatMeter:OnCombatLogEvent(...)
	if self.cleuRestricted then return end
	local subevent, sourceName, sourceFlags, destName, destFlags, a1, a2, a3, a4
	if CombatLogGetCurrentEventInfo then
		local ok, _, se, _, _, sName, sFlags, _, _, dName, dFlags, _, p12, p13, p14, p15 = pcall(CombatLogGetCurrentEventInfo)
		if not ok then return end
		subevent, sourceName, sourceFlags, destName, destFlags = se, sName, sFlags, dName, dFlags
		a1, a2, a3, a4 = p12, p13, p14, p15
	else
		local _, v2, v3, v4, v5, v6, v7, v8, v9, v10, v11, v12, v13, v14, v15 = ...
		if type(v3) == "boolean" or type(v6) == "number" then
			-- Standard 11-prefix CLEU payload (4.2+ / Classic Era / 1.60.1)
			subevent, sourceName, sourceFlags, destName, destFlags = v2, v5, v6, v9, v10
			a1, a2, a3, a4 = v12, v13, v14, v15
		else
			-- Legacy 8-prefix CLEU payload (3.x)
			subevent, sourceName, sourceFlags, destName, destFlags = v2, v4, v5, v7, v8
			a1, a2, a3, a4 = v9, v10, v11, v12
		end
	end
	if not subevent or IsSecretVal(subevent) then return end
	if IsSecretVal(sourceName) or IsSecretVal(sourceFlags) or IsSecretVal(destName) or IsSecretVal(destFlags) then return end
	if IsSecretVal(a1) or IsSecretVal(a4) then return end

	if subevent == "SWING_DAMAGE" then
		if IsFriendlyGroupMember(sourceFlags, sourceName) then
			local amt = tonumber(a1) or 0
			if amt > 0 then
				local act = EnsureActor(sourceName)
				act.damage = act.damage + amt
				self:Refresh(false)
			end
		end
	elseif subevent == "SPELL_DAMAGE" or subevent == "RANGE_DAMAGE" or subevent == "SPELL_PERIODIC_DAMAGE" or subevent == "DAMAGE_SHIELD" then
		if IsFriendlyGroupMember(sourceFlags, sourceName) then
			local amt = tonumber(a4) or 0
			if amt > 0 then
				local act = EnsureActor(sourceName)
				act.damage = act.damage + amt
				self:Refresh(false)
			end
		end
	elseif subevent == "SPELL_HEAL" or subevent == "SPELL_PERIODIC_HEAL" then
		if IsFriendlyGroupMember(sourceFlags, sourceName) then
			local amt = tonumber(a4) or 0
			if amt > 0 then
				local act = EnsureActor(sourceName)
				act.healing = act.healing + amt
				self:Refresh(false)
			end
		end
	elseif subevent == "UNIT_DIED" then
		if IsFriendlyGroupMember(destFlags, destName) then
			local act = EnsureActor(destName)
			act.deaths = (act.deaths or 0) + 1
			table.insert(self.deaths, 1, {
				name = act.name,
				class = act.class,
				killer = sourceName and CleanName(sourceName) or "Combat",
				timeStr = date and date("%H:%M:%S") or "",
			})
			while #self.deaths > 40 do table.remove(self.deaths) end
			self:Refresh(true)
		end
	end
end

function PluribusCombatMeter:Initialize()
	if self.initialized then return end
	self.initialized = true
	self.cleuRestricted = IsRestrictedCombatLogEngine()

	local f = CreateFrame("Frame")
	pcall(f.RegisterEvent, f, "PLAYER_REGEN_DISABLED")
	pcall(f.RegisterEvent, f, "PLAYER_REGEN_ENABLED")
	-- Never register COMBAT_LOG_EVENT_UNFILTERED on WoW 12.0/1.60.1 secret-value clients (triggers ADDON_ACTION_BLOCKED!)
	if not self.cleuRestricted then
		pcall(f.RegisterEvent, f, "COMBAT_LOG_EVENT_UNFILTERED")
	end
	f:SetScript("OnEvent", function(_, event, ...)
		if event == "PLAYER_REGEN_DISABLED" then
			PluribusCombatMeter.inCombat = true
			PluribusCombatMeter.startTime = GetTime and GetTime() or 0
			PluribusCombatMeter.duration = 0
			PluribusCombatMeter.actors = {}
			PluribusCombatMeter.deaths = {}
			PluribusCombatMeter:Refresh(true)
		elseif event == "PLAYER_REGEN_ENABLED" then
			if PluribusCombatMeter.startTime then
				PluribusCombatMeter.duration = math.max(1, (GetTime and GetTime() or 0) - PluribusCombatMeter.startTime)
			end
			PluribusCombatMeter.inCombat = false
			PluribusCombatMeter:Refresh(true)
		elseif event == "COMBAT_LOG_EVENT_UNFILTERED" and not PluribusCombatMeter.cleuRestricted then
			PluribusCombatMeter:OnCombatLogEvent(...)
		end
	end)
end

return PluribusCombatMeter
