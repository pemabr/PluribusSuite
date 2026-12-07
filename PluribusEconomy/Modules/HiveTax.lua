-- Pluribus Treasury & Financial Ledger
-- Original clean-room Pluribus Suite implementation (GPLv3 License) for WoW Classic 1.12–1.15 & Warcraft Forever 1.60.1.
-- Personal & Session Gold Income/Expense Ledger (Loot, Quests, Vendor, Repairs, AH, Mail & Net Gold/Hr)
-- plus Guild Treasury tracking (Guild Tax, Banker Mail/Trade Detection & HiveMind Compliance Ledger).
-- Strict Lua 5.1, zero CLEU, 100% Blizzard-taint-free.

PluribusHiveTax = {
	initialized = false,
	lastMoney = nil,
	inLootWindow = false,
	lastLootClosedAt = 0,
	mailOpen = false,
	merchantOpen = false,
	_inboxSnapshot = {},
	_prevAhSaleTotal = 0,
	_recentTaxedMailCopper = 0,
	_recentTaxedMailAt = 0,
	_recentTaxedLootCopper = 0,
	_recentTaxedLootAt = 0,
	_recentTaxedQuestCopper = 0,
	_recentTaxedQuestAt = 0,
	_pendingQuestRewardCopper = 0,
	_questTurnedInAt = 0,
	lastTradeTarget = nil,
	lastTradeMoney = 0,
	guildBankOpen = false,
	guildBankBar = nil,
	_depositingViaButton = false,
	_pendingGuildBankDeposit = nil,
	sessionLedger = {
		startedAt = 0,
		income = 0,
		expense = 0,
		byCategory = {
			loot = { inc = 0, exp = 0 },
			quest = { inc = 0, exp = 0 },
			vendor = { inc = 0, exp = 0 },
			ah = { inc = 0, exp = 0 },
			repair = { inc = 0, exp = 0 },
			mail = { inc = 0, exp = 0 },
			other = { inc = 0, exp = 0 },
		},
	},
}
_G.PluribusHiveTax = PluribusHiveTax
_G.PluribusTreasury = PluribusHiveTax

-- Module-local tracker so we NEVER write custom keys onto Blizzard's GuildBankFrame (zero taint)
local hookedGuildBankFrames = {}

local function EnsureTaxDB()
	local db = PluribusHive:GetDB()
	db.tax = db.tax or {}
	local t = db.tax
	t.policy = t.policy or {
		enabled = true,
		tariffMode = "progressive",      -- "progressive" | "flat"
		ratePct = 10,                    -- Basis-Einkommensteuersatz (%)
		ahRatePct = 10,                  -- Gewerbe-/Umsatzsteuer auf Auktionshaus-Gewinne (%)
		soliPct = 5.5,                   -- Solidaritätszuschlag (% auf berechnete Einkommensteuer)
		freibetragCopper = 100000,       -- Grundfreibetrag (10g steuerfrei)
		minTaxLevel = 10,                -- Stufen-Freibetrag / Twink-Schutz (bis inkl. Lvl X steuerfrei)
		kleinbetragCopper = 10000,       -- Kleinbetragsgrenze / Bagatellgrenze (1g)
		deductExpenses = true,           -- Werbungskosten (Reparaturen, Reagenzien, Munition, Flug) absetzen
		deductExpensePct = 100,          -- Absetzbare Quote der Werbungskosten (50 / 75 / 100%)
		petTaxEnabled = true,            -- Haustiersteuer (Jäger-Begleiter, Dämonen, Haustiere)
		petTaxWeeklyCopper = 10000,      -- Haustiersteuer pro Woche (Standard: 1g)
		luxuryTaxWeeklyCopper = 0,       -- Optionale Reittier-/Luxussteuer pro Woche
		lateFeePct = 0,                  -- Säumniszuschlag (%) bei überfälliger Steuerschuld
		overdueThresholdCopper = 100000, -- Ab diesem offenen Betrag gilt der Bescheid als ÜBERFÄLLIG (10g)
		evasionCheck = true,             -- Steuerfahndung: prüft unexplained Goldzuwachs bei deaktiviertem Addon
		showGuildBankBar = true,         -- 1-Klick "Steuern zahlen"-Leiste an der Gildenbank anzeigen
		taxLootGold = true,
		taxQuestGold = true,
		taxAuctionSales = true,
		taxVendorSales = false,
		weeklyFlatCopper = 0,
		bankerName = "",
		updatedAt = 0,
		updatedBy = "",
		_ahTaxMigrated = true,
		_finanzamtV2 = true,
	}
	local p = t.policy
	-- Migrate older SavedVariables cleanly with sensible German Finanzamt defaults
	if p._ahTaxMigrated ~= true then
		p.taxAuctionSales = true
		p._ahTaxMigrated = true
	end
	if p.taxVendorSales == nil then p.taxVendorSales = false end
	if p.tariffMode == nil then p.tariffMode = "progressive" end
	if p.ahRatePct == nil then p.ahRatePct = tonumber(p.ratePct) or 10 end
	if p.soliPct == nil then p.soliPct = 5.5 end
	if p.freibetragCopper == nil then p.freibetragCopper = 100000 end
	if p.minTaxLevel == nil then p.minTaxLevel = 10 end
	if p.kleinbetragCopper == nil then p.kleinbetragCopper = 10000 end
	if p.deductExpenses == nil then p.deductExpenses = true end
	if p.deductExpensePct == nil then p.deductExpensePct = 100 end
	if p.petTaxEnabled == nil then p.petTaxEnabled = true end
	if p.petTaxWeeklyCopper == nil then p.petTaxWeeklyCopper = 10000 end
	if p.luxuryTaxWeeklyCopper == nil then p.luxuryTaxWeeklyCopper = 0 end
	if p.lateFeePct == nil then p.lateFeePct = 0 end
	if p.overdueThresholdCopper == nil then p.overdueThresholdCopper = 100000 end
	if p.evasionCheck == nil then p.evasionCheck = true end
	if p.showGuildBankBar == nil then p.showGuildBankBar = true end
	p._finanzamtV2 = true

	t.members = t.members or {}
	t.history = t.history or {}
	return t
end

function PluribusHiveTax:PruneDuplicateTaxMembers()
	local t = EnsureTaxDB()
	local me = PluribusHive:GetPlayerShortName()
	local meKey = PluribusHive:CanonicalKey(me)
	local byCanon = {}
	local dirty = false

	for rawName, rec in pairs(t.members or {}) do
		if type(rec) == "table" then
			local cKey = PluribusHive:CanonicalKey(rawName)
			local norm = PluribusHive:NormalizeName(rawName)
			if cKey ~= "" then
				local targetName = (cKey == meKey) and me or norm
				if rawName ~= targetName then dirty = true end
				local existing = byCanon[cKey]
				if not existing then
					rec.name = targetName
					byCanon[cKey] = { name = targetName, rec = rec }
				else
					dirty = true
					local dst = existing.rec
					dst.grossEarned = math.max(tonumber(dst.grossEarned) or 0, tonumber(rec.grossEarned) or 0)
					dst.taxAccrued = math.max(tonumber(dst.taxAccrued) or 0, tonumber(rec.taxAccrued) or 0)
					dst.taxPaid = math.max(tonumber(dst.taxPaid) or 0, tonumber(rec.taxPaid) or 0)
					dst.lastPaymentAt = math.max(tonumber(dst.lastPaymentAt) or 0, tonumber(rec.lastPaymentAt) or 0)
					dst.updatedAt = math.max(tonumber(dst.updatedAt) or 0, tonumber(rec.updatedAt) or 0)
					if (not dst.class or dst.class == "") and rec.class then dst.class = rec.class end
					dst.name = targetName
					existing.name = targetName
				end
			else
				dirty = true
			end
		end
	end

	if dirty then
		local rebuilt = {}
		for _, entry in pairs(byCanon) do
			rebuilt[entry.name] = entry.rec
		end
		t.members = rebuilt
	end
end

function PluribusHiveTax:GetPolicy()
	return EnsureTaxDB().policy
end

local function MakeSteuernummer(name)
	local s = tostring(name or "AZEROTH")
	local h = 1337
	for i = 1, #s do
		h = (h * 33 + string.byte(s, i)) % 89999
	end
	return string.format("FA-AZ-%05d", 10000 + h)
end

local function EnsureMemberFields(rec, name)
	rec.name = name or rec.name or ""
	rec.grossEarned = math.floor(tonumber(rec.grossEarned) or 0)
	rec.taxAccrued = math.floor(tonumber(rec.taxAccrued) or 0)
	rec.taxPaid = math.floor(tonumber(rec.taxPaid) or 0)
	rec.lastPaymentAt = tonumber(rec.lastPaymentAt) or 0
	rec.updatedAt = tonumber(rec.updatedAt) or time()
	rec.steuernummer = rec.steuernummer or MakeSteuernummer(rec.name)
	rec.incomeBySource = rec.incomeBySource or { loot = 0, quest = 0, ah = 0, vendor = 0 }
	rec.deductibleExpenses = math.floor(tonumber(rec.deductibleExpenses) or 0)
	rec._deductibleCredit = math.floor(tonumber(rec._deductibleCredit) or 0)
	rec.expenseByType = rec.expenseByType or { repair = 0, consumables = 0, travel = 0 }
	rec.taxBreakdown = rec.taxBreakdown or { incomeTax = 0, ahTax = 0, soli = 0, petTax = 0, luxuryTax = 0, lateFee = 0 }
	rec.taxBreakdown.incomeTax = math.floor(tonumber(rec.taxBreakdown.incomeTax) or 0)
	rec.taxBreakdown.ahTax = math.floor(tonumber(rec.taxBreakdown.ahTax) or 0)
	rec.taxBreakdown.soli = math.floor(tonumber(rec.taxBreakdown.soli) or 0)
	rec.taxBreakdown.petTax = math.floor(tonumber(rec.taxBreakdown.petTax) or 0)
	rec.taxBreakdown.luxuryTax = math.floor(tonumber(rec.taxBreakdown.luxuryTax) or 0)
	rec.taxBreakdown.lateFee = math.floor(tonumber(rec.taxBreakdown.lateFee) or 0)
	rec.hasPet = rec.hasPet == true
	rec.petLabel = rec.petLabel or ""
	rec.hasMount = rec.hasMount == true
	rec.evasionDelta = math.floor(tonumber(rec.evasionDelta) or 0)
	rec.evasionFlag = rec.evasionFlag == true
	return rec
end

function PluribusHiveTax:GetMyRecord()
	self:PruneDuplicateTaxMembers()
	local t = EnsureTaxDB()
	local me = PluribusHive:GetPlayerShortName()
	if not t.members[me] then
		t.members[me] = {
			name = me,
			class = PluribusHive:GetPlayerClass(),
			grossEarned = 0,
			taxAccrued = 0,
			taxPaid = 0,
			lastPaymentAt = 0,
			updatedAt = time(),
		}
	end
	t.members[me].class = PluribusHive:GetPlayerClass()
	return EnsureMemberFields(t.members[me], me)
end

function PluribusHiveTax:GetBalanceDue(rec)
	rec = rec or self:GetMyRecord()
	return math.max(0, math.floor((rec.taxAccrued or 0) - (rec.taxPaid or 0)))
end

function PluribusHiveTax:GetOwedCopper(rec)
	return self:GetBalanceDue(rec)
end

function PluribusHiveTax:GetCurrentTaxWeek()
	return math.floor((time and time() or 0) / (7 * 86400))
end

-- Progressive German income tax schedule (scaled cleanly around pol.ratePct) or flat rate
function PluribusHiveTax:GetEffectiveIncomeRatePct(netTaxableCopper)
	local pol = self:GetPolicy()
	local base = math.max(0, math.min(50, tonumber(pol.ratePct) or 0))
	if base <= 0 then return 0, "Steuerfrei (0%)" end
	if pol.tariffMode == "flat" then
		return base, string.format("Pauschaltarif (%d%%)", base)
	end
	local taxable = math.max(0, tonumber(netTaxableCopper) or 0)
	-- Progressive brackets: 0-25g (Eingangsstufe), 25-100g (Grundtarif), 100-300g (Spitzenzone), >300g (Höchststufe)
	if taxable < 250000 then
		local r = math.max(1, math.floor(base * 0.5 + 0.5))
		return r, string.format("Stufe I · Eingangstarif (%d%%)", r)
	elseif taxable < 1000000 then
		return base, string.format("Stufe II · Grundtarif (%d%%)", base)
	elseif taxable < 3000000 then
		local r = math.min(35, math.floor(base * 1.5 + 0.5))
		return r, string.format("Stufe III · Spitzensteuersatz (%d%%)", r)
	else
		local r = math.min(45, math.floor(base * 2.0 + 0.5))
		return r, string.format("Stufe IV · Reichensteuer (%d%%)", r)
	end
end

function PluribusHiveTax:GetMemberTaxStatus(rec, isSelf)
	rec = rec or self:GetMyRecord()
	local pol = self:GetPolicy()
	local due = self:GetBalanceDue(rec)
	local accrued = math.floor(rec.taxAccrued or 0)
	local overdueThresh = math.max(10000, tonumber(pol.overdueThresholdCopper) or 100000)
	local kleinbetrag = math.max(0, tonumber(pol.kleinbetragCopper) or 0)

	if rec.evasionFlag then
		return { code = "FAHNDUNG", label = "STEUERFAHNDUNG", color = "|cffff4444", r = 0.96, g = 0.28, b = 0.28 }
	end
	if isSelf and (pol.minTaxLevel or 0) > 0 and UnitLevel and (UnitLevel("player") or 60) <= (pol.minTaxLevel or 0) and due <= 0 then
		return { code = "BEFREIT", label = "STEUERFREI (LVL)", color = "|cff38bdf8", r = 0.22, g = 0.74, b = 0.97 }
	end
	if due >= overdueThresh then
		return { code = "ÜBERFÄLLIG", label = "ÜBERFÄLLIG", color = "|cfff87171", r = 0.95, g = 0.34, b = 0.34 }
	end
	if due > 0 and due > kleinbetrag then
		return { code = "OFFEN", label = "OFFEN", color = "|cfffbbf24", r = 0.95, g = 0.74, b = 0.20 }
	end
	if due > 0 and due <= kleinbetrag then
		return { code = "BAGATELLE", label = "KLEINBETRAG", color = "|cff94a3b8", r = 0.58, g = 0.64, b = 0.72 }
	end
	if accrued > 0 then
		return { code = "QUITT", label = "QUITT", color = "|cff4ade80", r = 0.24, g = 0.84, b = 0.48 }
	end
	return { code = "QUITT", label = "QUITT (0c)", color = "|cff4ade80", r = 0.24, g = 0.84, b = 0.48 }
end

function PluribusHiveTax:ComputeTaxCopper(copperEarned, ratePct)
	local earned = tonumber(copperEarned) or 0
	local rate = tonumber(ratePct)
	if rate == nil then rate = self:GetPolicy().ratePct or 0 end
	if earned <= 0 or rate <= 0 then return 0 end
	return math.floor((earned * rate) / 100 + 0.5)
end

function PluribusHiveTax:AddHistory(kind, copper, note)
	local t = EnsureTaxDB()
	table.insert(t.history, 1, {
		time = time(),
		kind = kind or "TAX",
		copper = math.floor(copper or 0),
		note = tostring(note or ""),
	})
	while #t.history > 80 do table.remove(t.history) end
end

function PluribusHiveTax:DetectPetOwnership()
	if UnitExists and UnitExists("pet") then
		local pname = (UnitName and UnitName("pet")) or "Begleiter"
		return true, pname
	end
	local cls = PluribusHive and PluribusHive.GetPlayerClass and PluribusHive:GetPlayerClass() or ""
	if cls == "HUNTER" then
		return true, "Jäger-Begleiter"
	elseif cls == "WARLOCK" then
		return true, "Hexer-Dämon"
	end
	-- Scan bags safely for non-combat companion pets (Classic/Forever)
	local numSlotsFn = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
	local itemIdFn = (C_Container and C_Container.GetContainerItemID) or GetContainerItemID
	local getItemInfoFn = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	if numSlotsFn and itemIdFn and (getItemInfoFn or (_G.PluribusUtils and _G.PluribusUtils.GetItemInfo)) then
		for bag = 0, 4 do
			local slots = numSlotsFn(bag) or 0
			for slot = 1, slots do
				local id = itemIdFn(bag, slot)
				if id then
					local name, _, _, _, _, _, subType
					if _G.PluribusUtils and _G.PluribusUtils.GetItemInfo then
						name, _, _, _, _, _, subType = _G.PluribusUtils:GetItemInfo(id)
					elseif getItemInfoFn then
						name, _, _, _, _, _, subType = getItemInfoFn(id)
					end
					if subType then
						local sl = tostring(subType):lower()
						if sl == "pet" or sl == "haustier" or sl == "companion pets" or sl == "begleiter" then
							return true, name or "Haustier"
						end
					end
				end
			end
		end
	end
	return false, ""
end

function PluribusHiveTax:DetectMountOwnership()
	if IsMounted and IsMounted() then return true end
	if GetNumSkillLines and GetSkillLineInfo then
		for i = 1, GetNumSkillLines() do
			local name, isHeader, _, rank = GetSkillLineInfo(i)
			if name and not isHeader then
				local low = string.lower(name)
				if (low == "riding" or low == "reiten") and (tonumber(rank) or 0) >= 75 then
					return true
				end
			end
		end
	end
	return false
end

function PluribusHiveTax:EvaluatePeriodicTaxes()
	local pol = self:GetPolicy()
	if not pol.enabled then return end
	local rec = self:GetMyRecord()
	local week = self:GetCurrentTaxWeek()
	local pLvl = (UnitLevel and UnitLevel("player")) or 60
	local isLevelExempt = (pol.minTaxLevel or 0) > 0 and pLvl <= (pol.minTaxLevel or 0)
	local changed = false

	-- 1. Haustiersteuer (wöchentlich bei Begleiter / Dämon / Haustier)
	local hasPet, petLabel = self:DetectPetOwnership()
	if hasPet then
		rec.hasPet = true
		if petLabel ~= "" then rec.petLabel = petLabel end
	end
	if pol.petTaxEnabled and (pol.petTaxWeeklyCopper or 0) > 0 and rec.hasPet and not isLevelExempt then
		if (tonumber(rec.lastPetTaxWeek) or 0) < week then
			rec.lastPetTaxWeek = week
			local amt = math.floor(pol.petTaxWeeklyCopper)
			rec.taxBreakdown.petTax = (rec.taxBreakdown.petTax or 0) + amt
			rec.taxAccrued = (rec.taxAccrued or 0) + amt
			if not rec.firstDueAt or rec.firstDueAt == 0 then rec.firstDueAt = time() end
			rec.updatedAt = time()
			self:AddHistory("PETTAX", amt, "Wöchentliche Haustiersteuer (" .. (rec.petLabel ~= "" and rec.petLabel or "Begleiter") .. ")")
			if _G.PluribusUIFramework then
				_G.PluribusUIFramework:ShowNotification("|cfffbbf24Finanzamt: Wöchentliche Haustiersteuer (" .. PluribusUtils:FormatGold(amt) .. ") festgesetzt!|r", 4.0)
			end
			changed = true
		end
	end

	-- 2. Reittier- / Luxussteuer (optional wöchentlich ab Mount)
	if self:DetectMountOwnership() then
		rec.hasMount = true
	end
	if (pol.luxuryTaxWeeklyCopper or 0) > 0 and rec.hasMount and not isLevelExempt then
		if (tonumber(rec.lastLuxuryTaxWeek) or 0) < week then
			rec.lastLuxuryTaxWeek = week
			local amt = math.floor(pol.luxuryTaxWeeklyCopper)
			rec.taxBreakdown.luxuryTax = (rec.taxBreakdown.luxuryTax or 0) + amt
			rec.taxAccrued = (rec.taxAccrued or 0) + amt
			if not rec.firstDueAt or rec.firstDueAt == 0 then rec.firstDueAt = time() end
			rec.updatedAt = time()
			self:AddHistory("LUXURY", amt, "Wöchentliche Reittier-/Luxussteuer")
			changed = true
		end
	end

	-- 3. Säumniszuschlag (optional bei >7 Tage überfälliger Restschuld)
	local due = self:GetBalanceDue(rec)
	local overdueThresh = math.max(10000, tonumber(pol.overdueThresholdCopper) or 100000)
	local refTime = math.max(tonumber(rec.lastPaymentAt) or 0, tonumber(rec.firstDueAt) or 0)
	if (pol.lateFeePct or 0) > 0 and due >= overdueThresh and refTime > 0 and (time() - refTime) >= (7 * 86400) then
		if (tonumber(rec.lastLateFeeWeek) or 0) < week then
			rec.lastLateFeeWeek = week
			local fee = math.floor((due * pol.lateFeePct) / 100 + 0.5)
			if fee > 0 then
				rec.taxBreakdown.lateFee = (rec.taxBreakdown.lateFee or 0) + fee
				rec.taxAccrued = (rec.taxAccrued or 0) + fee
				rec.updatedAt = time()
				self:AddHistory("LATEFEE", fee, string.format("Säumniszuschlag (%d%% auf überfällige Schuld)", pol.lateFeePct))
				changed = true
			end
		end
	end

	if changed then
		self:BroadcastMyLedger()
		self:RefreshGuildBankTaxBar()
		self:NotifyTaxChanged()
	end
end

function PluribusHiveTax:CheckTaxEvasion(curMoney)
	local pol = self:GetPolicy()
	local rec = self:GetMyRecord()
	curMoney = math.floor(tonumber(curMoney) or (GetMoney and GetMoney()) or 0)
	if pol.evasionCheck and rec.lastKnownMoney ~= nil then
		local diff = curMoney - (tonumber(rec.lastKnownMoney) or curMoney)
		-- Flag unexplained offline gold jumps >= 5g (addon disabled while farming/selling)
		if diff >= 50000 then
			rec.evasionDelta = (rec.evasionDelta or 0) + diff
			rec.evasionFlag = true
			self:AddHistory("EVASION", diff, "Steuerfahndung: Nicht erfasster Goldzuwachs seit letztem Logout (" .. PluribusUtils:FormatGold(diff) .. ")")
			if _G.PluribusUIFramework then
				_G.PluribusUIFramework:ShowNotification("|cffff4444Finanzamt-Steuerfahndung: +" .. PluribusUtils:FormatGold(diff) .. " außerhalb der Erfassung bemerkt!|r", 5.0)
			end
			self:BroadcastMyLedger()
		end
	end
	rec.lastKnownMoney = curMoney
end

function PluribusHiveTax:ClearEvasionFlag()
	local rec = self:GetMyRecord()
	rec.evasionFlag = false
	rec.evasionDelta = 0
	rec.lastKnownMoney = (GetMoney and GetMoney()) or rec.lastKnownMoney
	self:AddHistory("AUDIT", 0, "Steuerfahndung-Prüfung geklärt / erledigt")
	self:BroadcastMyLedger()
	self:NotifyTaxChanged()
end

function PluribusHiveTax:RecordDeductibleExpense(copperSpent, expenseType, note)
	local pol = self:GetPolicy()
	copperSpent = math.floor(tonumber(copperSpent) or 0)
	if copperSpent <= 0 then return 0 end
	local rec = self:GetMyRecord()
	local et = expenseType or "consumables"
	rec.expenseByType[et] = (rec.expenseByType[et] or 0) + copperSpent
	rec.deductibleExpenses = (rec.deductibleExpenses or 0) + copperSpent
	local pct = pol.deductExpenses and math.max(0, math.min(100, tonumber(pol.deductExpensePct) or 100)) or 0
	local credit = math.floor((copperSpent * pct) / 100 + 0.5)
	if credit > 0 then
		rec._deductibleCredit = (rec._deductibleCredit or 0) + credit
		self:AddHistory("DEDUCT", credit, string.format("Werbungskosten (%s · %d%% absetzbar)", note or et, pct))
		self:NotifyTaxChanged()
	end
	return credit
end

function PluribusHiveTax:RecordTaxableIncome(copperEarned, sourceLabel, sourceKey)
	local pol = self:GetPolicy()
	if not pol.enabled then return 0 end
	copperEarned = math.floor(tonumber(copperEarned) or 0)
	if copperEarned <= 0 then return 0 end

	local rec = self:GetMyRecord()
	local sKey = sourceKey
	if not sKey then
		local sl = tostring(sourceLabel or ""):lower()
		if sl:find("ah", 1, true) or sl:find("auktion", 1, true) then sKey = "ah"
		elseif sl:find("quest", 1, true) then sKey = "quest"
		elseif sl:find("händler", 1, true) or sl:find("vendor", 1, true) then sKey = "vendor"
		else sKey = "loot" end
	end
	rec.incomeBySource[sKey] = (rec.incomeBySource[sKey] or 0) + copperEarned

	local prevGross = rec.grossEarned or 0
	rec.grossEarned = prevGross + copperEarned
	rec.updatedAt = time()

	-- 1. Stufen-Freibetrag (Twink-Schutz bis Lvl X)
	local pLvl = (UnitLevel and UnitLevel("player")) or 60
	if (pol.minTaxLevel or 0) > 0 and pLvl <= (pol.minTaxLevel or 0) then
		return 0
	end

	-- 2. Werbungskosten-Abzug (senkt die Bemessungsgrundlage!)
	local taxableChunk = copperEarned
	if pol.deductExpenses and (rec._deductibleCredit or 0) > 0 then
		local used = math.min(taxableChunk, rec._deductibleCredit)
		taxableChunk = taxableChunk - used
		rec._deductibleCredit = rec._deductibleCredit - used
	end

	-- 3. Grundfreibetrag (Einnahmen bis zur Freigrenze bleiben 100% steuerfrei!)
	local freibetrag = math.max(0, math.floor(tonumber(pol.freibetragCopper) or 0))
	if freibetrag > 0 then
		local netAfterPrev = math.max(0, prevGross - (rec.deductibleExpenses or 0))
		if netAfterPrev < freibetrag then
			local freeRem = freibetrag - netAfterPrev
			local shielded = math.min(taxableChunk, freeRem)
			taxableChunk = taxableChunk - shielded
		end
	end

	if taxableChunk <= 0 then
		self:NotifyTaxChanged()
		return 0
	end

	-- 4. Steuersatz bestimmen: Gewerbe-/Umsatzsteuer (AH) vs. Einkommensteuer (Progressiv oder Pauschal)
	local baseRatePct = 0
	local isAH = (sKey == "ah")
	if isAH then
		baseRatePct = math.max(0, math.min(50, tonumber(pol.ahRatePct) or tonumber(pol.ratePct) or 0))
	else
		local netTotal = math.max(0, rec.grossEarned - (rec.deductibleExpenses or 0) - freibetrag)
		baseRatePct = self:GetEffectiveIncomeRatePct(netTotal)
	end
	if baseRatePct <= 0 then return 0 end

	local exactBaseTax = (taxableChunk * baseRatePct) / 100
	local soliRate = (not isAH) and math.max(0, tonumber(pol.soliPct) or 0) or 0
	local exactSoli = (exactBaseTax * soliRate) / 100

	-- Fractional carry accumulators prevent losing small copper tax amounts
	local baseWithCarry = exactBaseTax + (tonumber(rec._taxCarry) or 0)
	local baseDue = math.floor(baseWithCarry + 0.000001)
	rec._taxCarry = baseWithCarry - baseDue

	local soliWithCarry = exactSoli + (tonumber(rec._soliCarry) or 0)
	local soliDue = math.floor(soliWithCarry + 0.000001)
	rec._soliCarry = soliWithCarry - soliDue

	local totalDue = baseDue + soliDue
	if totalDue > 0 then
		if isAH then
			rec.taxBreakdown.ahTax = (rec.taxBreakdown.ahTax or 0) + baseDue
		else
			rec.taxBreakdown.incomeTax = (rec.taxBreakdown.incomeTax or 0) + baseDue
		end
		if soliDue > 0 then
			rec.taxBreakdown.soli = (rec.taxBreakdown.soli or 0) + soliDue
		end
		rec.taxAccrued = (rec.taxAccrued or 0) + totalDue
		if not rec.firstDueAt or rec.firstDueAt == 0 then rec.firstDueAt = time() end

		local taxName = isAH and string.format("USt/GewSt %d%%", baseRatePct) or string.format("ESt %d%%", baseRatePct)
		local soliTxt = soliDue > 0 and (" + Soli " .. PluribusUtils:FormatGold(soliDue)) or ""
		self:AddHistory("ACCRUED", totalDue, string.format("%s%s von %s (%s)", taxName, soliTxt, PluribusUtils:FormatGold(copperEarned), sourceLabel or "Loot"))
		self:BroadcastMyLedger()
		self:RefreshGuildBankTaxBar()
		self:NotifyTaxChanged()
	end
	return totalDue
end

function PluribusHiveTax:GetSteuerbescheid()
	local pol = self:GetPolicy()
	local rec = self:GetMyRecord()
	local pLvl = (UnitLevel and UnitLevel("player")) or 60
	local freibetrag = math.max(0, math.floor(tonumber(pol.freibetragCopper) or 0))
	local gross = math.floor(rec.grossEarned or 0)
	local dedPct = pol.deductExpenses and math.max(0, math.min(100, tonumber(pol.deductExpensePct) or 100)) or 0
	local deductibleRaw = math.floor(rec.deductibleExpenses or 0)
	local deductibleEff = math.floor((deductibleRaw * dedPct) / 100 + 0.5)
	local afterDed = math.max(0, gross - deductibleEff)
	local freibetragUsed = math.min(freibetrag, afterDed)
	local freibetragRem = math.max(0, freibetrag - freibetragUsed)
	local netTaxable = math.max(0, afterDed - freibetrag)
	local effRate, bracketLabel = self:GetEffectiveIncomeRatePct(netTaxable)
	local status = self:GetMemberTaxStatus(rec, true)
	local isLevelExempt = (pol.minTaxLevel or 0) > 0 and pLvl <= (pol.minTaxLevel or 0)

	local steuerklasse = "I (Einzelspieler)"
	if isLevelExempt then
		steuerklasse = "0 (Twink-/Stufen-Freibetrag)"
	elseif rec.hasPet then
		steuerklasse = "II (Begleiter-/Haustierhalter)"
	elseif rec.hasMount then
		steuerklasse = "III (Beritten)"
	end

	return {
		steuernummer = rec.steuernummer,
		steuerklasse = steuerklasse,
		status = status,
		isLevelExempt = isLevelExempt,
		playerLevel = pLvl,
		minTaxLevel = pol.minTaxLevel or 0,
		grossEarned = gross,
		incomeBySource = rec.incomeBySource,
		deductibleRaw = deductibleRaw,
		deductibleEff = deductibleEff,
		deductPct = dedPct,
		expenseByType = rec.expenseByType,
		freibetrag = freibetrag,
		freibetragUsed = freibetragUsed,
		freibetragRem = freibetragRem,
		netTaxable = netTaxable,
		effectiveRatePct = effRate,
		bracketLabel = bracketLabel,
		ahRatePct = pol.ahRatePct or pol.ratePct or 0,
		soliPct = pol.soliPct or 0,
		taxBreakdown = rec.taxBreakdown,
		taxAccrued = math.floor(rec.taxAccrued or 0),
		taxPaid = math.floor(rec.taxPaid or 0),
		balanceDue = self:GetBalanceDue(rec),
		hasPet = rec.hasPet,
		petLabel = rec.petLabel,
		petTaxEnabled = pol.petTaxEnabled == true,
		petTaxWeeklyCopper = pol.petTaxWeeklyCopper or 0,
		hasMount = rec.hasMount,
		luxuryTaxWeeklyCopper = pol.luxuryTaxWeeklyCopper or 0,
		evasionFlag = rec.evasionFlag,
		evasionDelta = rec.evasionDelta or 0,
	}
end

function PluribusHiveTax:NotifyTaxChanged()
	if _G.PluribusMessaging and _G.PluribusMessaging.Publish then
		pcall(function() _G.PluribusMessaging:Publish("HIVE_TAX_UPDATED") end)
	end
	if _G.PluribusMainFrame and _G.PluribusMainFrame.frame and _G.PluribusMainFrame.frame:IsShown() then
		if _G.PluribusMainFrame.RefreshSideBadges then
			_G.PluribusMainFrame:RefreshSideBadges(_G.PluribusMainFrame.frame)
		end
		if _G.PluribusMainFrame.currentTab == "Economy" and (_G.PluribusMainFrame.toolsSubTab == "tax" or _G.PluribusMainFrame.toolsSubTab == "cashflow") then
			_G.PluribusMainFrame:ShowTab(_G.PluribusMainFrame.frame, "Economy")
		end
	end
end

function PluribusHiveTax:RecordPayment(copperPaid, methodLabel)
	copperPaid = math.floor(tonumber(copperPaid) or 0)
	if copperPaid <= 0 then return false end
	local rec = self:GetMyRecord()
	rec.taxPaid = (rec.taxPaid or 0) + copperPaid
	rec.lastPaymentAt = time()
	rec.updatedAt = time()
	if self:GetBalanceDue(rec) <= 0 then
		rec.firstDueAt = 0
	end
	self:AddHistory("PAID", copperPaid, methodLabel or "Gildenbank-Einzahlung")
	self:BroadcastMyLedger()
	self:RefreshGuildBankTaxBar()
	self:NotifyTaxChanged()
	PluribusHive:AddFeedEvent("TAX", string.format("Finanzamt-Steuer bezahlt: %s (%s)", PluribusUtils:FormatGold(copperPaid), methodLabel or "Gildenbank"))
	if _G.PluribusUIFramework then
		_G.PluribusUIFramework:ShowNotification("|cff4ade80Finanzamt: Zahlung verbucht (" .. PluribusUtils:FormatGold(copperPaid) .. ")|r", 3.5)
	end
	return true
end

function PluribusHiveTax:UpdatePolicy(updates, broadcast)
	local pol = self:GetPolicy()
	for k, v in pairs(updates or {}) do
		pol[k] = v
	end
	pol.ratePct = math.max(0, math.min(50, tonumber(pol.ratePct) or 0))
	pol.ahRatePct = math.max(0, math.min(50, tonumber(pol.ahRatePct) or 0))
	pol.soliPct = math.max(0, math.min(25, tonumber(pol.soliPct) or 0))
	pol.freibetragCopper = math.max(0, math.floor(tonumber(pol.freibetragCopper) or 0))
	pol.minTaxLevel = math.max(0, math.min(60, math.floor(tonumber(pol.minTaxLevel) or 0)))
	pol.kleinbetragCopper = math.max(0, math.floor(tonumber(pol.kleinbetragCopper) or 0))
	pol.deductExpensePct = math.max(0, math.min(100, math.floor(tonumber(pol.deductExpensePct) or 100)))
	pol.petTaxWeeklyCopper = math.max(0, math.floor(tonumber(pol.petTaxWeeklyCopper) or 0))
	pol.luxuryTaxWeeklyCopper = math.max(0, math.floor(tonumber(pol.luxuryTaxWeeklyCopper) or 0))
	pol.lateFeePct = math.max(0, math.min(25, math.floor(tonumber(pol.lateFeePct) or 0)))
	pol.overdueThresholdCopper = math.max(10000, math.floor(tonumber(pol.overdueThresholdCopper) or 100000))
	pol.weeklyFlatCopper = math.max(0, math.floor(tonumber(pol.weeklyFlatCopper) or 0))
	pol.bankerName = PluribusHive:NormalizeName(pol.bankerName or "")
	pol.updatedAt = time()
	pol.updatedBy = PluribusHive:GetPlayerShortName()
	if broadcast ~= false then
		self:BroadcastPolicy()
	end
	self:EvaluatePeriodicTaxes()
	self:RefreshGuildBankTaxBar()
	self:NotifyTaxChanged()
	return pol
end

function PluribusHiveTax:BroadcastPolicy()
	local pol = self:GetPolicy()
	local payload = string.format("%d|%d|%d|%d|%d|%d|%s|%d|%d|%s|%d|%.1f|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d",
		pol.enabled and 1 or 0,
		math.floor(pol.ratePct or 0),
		pol.taxLootGold and 1 or 0,
		pol.taxQuestGold and 1 or 0,
		pol.taxAuctionSales and 1 or 0,
		math.floor(pol.weeklyFlatCopper or 0),
		(pol.bankerName or ""):gsub("|", ""),
		pol.updatedAt or time(),
		pol.taxVendorSales and 1 or 0,
		pol.tariffMode == "flat" and "flat" or "progressive",
		math.floor(pol.ahRatePct or 0),
		tonumber(pol.soliPct) or 0,
		math.floor(pol.freibetragCopper or 0),
		math.floor(pol.minTaxLevel or 0),
		pol.deductExpenses and 1 or 0,
		math.floor(pol.deductExpensePct or 100),
		pol.petTaxEnabled and 1 or 0,
		math.floor(pol.petTaxWeeklyCopper or 0),
		math.floor(pol.luxuryTaxWeeklyCopper or 0),
		math.floor(pol.lateFeePct or 0),
		math.floor(pol.overdueThresholdCopper or 100000),
		pol.evasionCheck and 1 or 0,
		math.floor(pol.kleinbetragCopper or 0)
	)
	PluribusHive:Send("TAXCFG", payload, "GUILD")
end

function PluribusHiveTax:BroadcastMyLedger()
	local rec = self:GetMyRecord()
	local payload = string.format("%s|%d|%d|%d|%d|%d|%d|%d",
		rec.class or "WARRIOR",
		math.floor(rec.grossEarned or 0),
		math.floor(rec.taxAccrued or 0),
		math.floor(rec.taxPaid or 0),
		rec.lastPaymentAt or 0,
		rec.hasPet and 1 or 0,
		rec.evasionFlag and 1 or 0,
		math.floor(rec.deductibleExpenses or 0)
	)
	PluribusHive:Send("TAXLOG", payload, "GUILD")
end

-- Returns sorted guild ledger + aggregate treasury totals (strictly deduplicated by CanonicalKey)
function PluribusHiveTax:GetGuildLedger()
	self:PruneDuplicateTaxMembers()
	local t = EnsureTaxDB()
	self:GetMyRecord()
	local rows = {}
	local seenCanon = {}
	local totalAccrued, totalPaid, totalDue = 0, 0, 0
	local overdueCount, evasionCount = 0, 0
	local me = PluribusHive:GetPlayerShortName()

	for memberName, rec in pairs(t.members or {}) do
		local cKey = PluribusHive:CanonicalKey(memberName)
		if cKey ~= "" and not seenCanon[cKey] and type(rec) == "table" then
			seenCanon[cKey] = true
			local displayName = PluribusHive:SamePlayer(memberName, me) and me or PluribusHive:NormalizeName(memberName)
			EnsureMemberFields(rec, displayName)
			local isSelf = PluribusHive:SamePlayer(memberName, me)
			local accrued = math.floor(rec.taxAccrued or 0)
			local paid = math.floor(rec.taxPaid or 0)
			local due = math.max(0, accrued - paid)
			local pct = accrued > 0 and math.min(100, math.floor((paid / accrued) * 100 + 0.5)) or 0
			local status = self:GetMemberTaxStatus(rec, isSelf)
			if status.code == "ÜBERFÄLLIG" then overdueCount = overdueCount + 1 end
			if status.code == "FAHNDUNG" then evasionCount = evasionCount + 1 end
			totalAccrued = totalAccrued + accrued
			totalPaid = totalPaid + paid
			totalDue = totalDue + due
			table.insert(rows, {
				name = displayName,
				class = rec.class or "WARRIOR",
				grossEarned = math.floor(rec.grossEarned or 0),
				deductibleExpenses = math.floor(rec.deductibleExpenses or 0),
				taxAccrued = accrued,
				taxPaid = paid,
				balanceDue = due,
				compliancePct = pct,
				lastPaymentAt = rec.lastPaymentAt or 0,
				hasPet = rec.hasPet == true,
				evasionFlag = rec.evasionFlag == true,
				status = status,
				isSelf = isSelf,
			})
		end
	end

	table.sort(rows, function(a, b)
		if a.evasionFlag ~= b.evasionFlag then return a.evasionFlag end
		if a.balanceDue ~= b.balanceDue then return a.balanceDue > b.balanceDue end
		if a.taxPaid ~= b.taxPaid then return a.taxPaid > b.taxPaid end
		return a.name < b.name
	end)

	return rows, {
		totalAccrued = totalAccrued,
		totalPaid = totalPaid,
		totalDue = totalDue,
		overdueCount = overdueCount,
		evasionCount = evasionCount,
		memberCount = #rows,
	}
end

-- Legacy alias redirected to direct Guild Bank deposit (no collector character needed)
function PluribusHiveTax:MailTaxToBanker()
	return self:DepositTaxToGuildBank()
end

-- Check whether Blizzard's Guild Bank window is currently open
function PluribusHiveTax:IsGuildBankOpen()
	if self.guildBankOpen then return true end
	if _G.PluribusHiveInventory and _G.PluribusHiveInventory.guildBankOpen then
		return true
	end
	if _G.GuildBankFrame and _G.GuildBankFrame.IsShown and _G.GuildBankFrame:IsShown() then
		return true
	end
	return false
end

-- Arm a pending Guild Bank deposit that is ONLY marked paid once PLAYER_MONEY confirms copper actually left the player's bags
function PluribusHiveTax:ArmPendingGuildBankDeposit(expectedCopper, methodLabel)
	local cashNow = (GetMoney and GetMoney()) or 0
	local pending = {
		expected = math.max(0, math.floor(tonumber(expectedCopper) or 0)),
		moneyBefore = cashNow,
		startedAt = (GetTime and GetTime()) or 0,
		method = methodLabel or "Gildenbank-Einzahlung",
		confirmed = false,
	}
	self._pendingGuildBankDeposit = pending
	if C_Timer and C_Timer.After then
		C_Timer.After(1.6, function()
			if PluribusHiveTax._pendingGuildBankDeposit == pending and not pending.confirmed then
				local curCash = (GetMoney and GetMoney()) or cashNow
				if curCash < pending.moneyBefore and PluribusHiveTax:IsGuildBankOpen() then
					local spent = pending.moneyBefore - curCash
					local dueNow = PluribusHiveTax:GetBalanceDue()
					local credited = math.min(spent, dueNow, pending.expected > 0 and pending.expected or spent)
					pending.confirmed = true
					PluribusHiveTax._pendingGuildBankDeposit = nil
					if credited > 0 then
						PluribusHiveTax:RecordPayment(credited, pending.method)
					end
				else
					PluribusHiveTax._pendingGuildBankDeposit = nil
					if _G.PluribusUIFramework then
						_G.PluribusUIFramework:ShowNotification("|cfff87171Gildenbank-Einzahlung nicht bestätigt (kein Gold abgezogen) — Steuer bleibt offen.|r", 4.0)
					end
					PluribusHiveTax:RefreshGuildBankTaxBar()
				end
			end
		end)
	end
	return pending
end

-- 1-Click Pay Tax directly into the open Guild Bank (strictly verified against actual GetMoney() deduction)
function PluribusHiveTax:DepositTaxToGuildBank()
	local due = self:GetBalanceDue()
	if due <= 0 then
		local rec = self:GetMyRecord()
		local msg = ((rec.taxAccrued or 0) > 0)
			and "|cff4ade80Keine offenen Gildensteuern — alles bezahlt!|r"
			or "|cff94a3b8Aktuell 0c offene Gildensteuern.|r"
		if _G.PluribusUIFramework then
			_G.PluribusUIFramework:ShowNotification(msg, 3)
		end
		self:RefreshGuildBankTaxBar()
		return false
	end

	if not self:IsGuildBankOpen() then
		if _G.PluribusUIFramework then
			_G.PluribusUIFramework:ShowNotification("|cfffbbf24Bitte öffne zuerst die Gildenbank, um Steuern einzuzahlen.|r", 3.5)
		end
		return false
	end

	if type(DepositGuildBankMoney) ~= "function" then
		if _G.PluribusUIFramework then
			_G.PluribusUIFramework:ShowNotification("|cfff87171Gildenbank-Einzahlung wird von diesem Client nicht unterstützt.|r", 3.5)
		end
		return false
	end

	local cash = (GetMoney and GetMoney()) or 0
	local payable = math.min(due, cash)
	if payable <= 0 then
		if _G.PluribusUIFramework then
			_G.PluribusUIFramework:ShowNotification("|cfff87171Nicht genug Gold im Inventar, um Steuern zu tilgen.|r", 3.5)
		end
		return false
	end

	local pending = self:ArmPendingGuildBankDeposit(payable, "Gildenbank-Einzahlung")
	self._depositingViaButton = true
	local ok = pcall(DepositGuildBankMoney, payable)
	self._depositingViaButton = false

	if not ok then
		if self._pendingGuildBankDeposit == pending then
			self._pendingGuildBankDeposit = nil
		end
		if _G.PluribusUIFramework then
			_G.PluribusUIFramework:ShowNotification("|cfff87171Einzahlung in die Gildenbank fehlgeschlagen — Steuer bleibt offen.|r", 3.5)
		end
		return false
	end

	-- Note: Payment is NOT marked paid here! It is strictly booked once PLAYER_MONEY confirms gold left bags.
	return true
end

-- Refresh text & button state on the attached Guild Bank tax strip (and Unified Guild Bank footer!)
function PluribusHiveTax:RefreshGuildBankTaxBar()
	if _G.PluribusHiveInventory and _G.PluribusHiveInventory.RefreshUnifiedGuildBankTaxStrip then
		_G.PluribusHiveInventory:RefreshUnifiedGuildBankTaxStrip()
	end
	local bar = self.guildBankBar
	if not bar then return end
	local pol = self:GetPolicy()
	if pol.showGuildBankBar == false then
		bar:Hide()
		return
	end
	if _G.PluribusHiveInventory and _G.PluribusHiveInventory.IsUnifiedGuildBankActive and _G.PluribusHiveInventory:IsUnifiedGuildBankActive() then
		bar:Hide()
		return
	end

	local due = self:GetBalanceDue()
	local rec = self:GetMyRecord()
	local status = self:GetMemberTaxStatus(rec, true)
	local cash = (GetMoney and GetMoney()) or 0
	local effRate = self:GetEffectiveIncomeRatePct()
	local tariffTag = (pol.tariffMode == "flat")
		and string.format("%d%% Pauschal", math.floor(pol.ratePct or 0))
		or string.format("%d%% Prog.", math.floor(effRate or pol.ratePct or 0))

	if due > 0 then
		bar.statusText:SetText(string.format(
			"|cfffbbf24Finanzamt|r %s[%s]|r |cff94a3b8(%s)|r  |cfff87171%s offen|r",
			status.color or "|cfffbbf24",
			status.code or "OFFEN",
			tariffTag,
			PluribusUtils:FormatGold(due)
		))
		if cash >= due then
			bar.payBtn:SetText("Steuern zahlen (" .. PluribusUtils:FormatGold(due) .. ")")
			bar.payBtn:SetEnabled(true)
			bar.payBtn:SetAlpha(1.0)
		elseif cash > 0 then
			bar.payBtn:SetText("Teilzahlung (" .. PluribusUtils:FormatGold(cash) .. ")")
			bar.payBtn:SetEnabled(true)
			bar.payBtn:SetAlpha(1.0)
		else
			bar.payBtn:SetText("Kein Gold dabei")
			bar.payBtn:SetEnabled(false)
			bar.payBtn:SetAlpha(0.55)
		end
	else
		local hasPaidHistory = (rec.taxAccrued or 0) > 0
		bar.statusText:SetText(string.format(
			"|cfffbbf24Finanzamt|r %s[%s]|r |cff94a3b8(%s)|r  %s",
			status.color or "|cff4ade80",
			status.code or "QUITT",
			tariffTag,
			hasPaidHistory and "|cff4ade80Quitt (0c)|r" or "|cff94a3b80c offen|r"
		))
		bar.payBtn:SetText(hasPaidHistory and "Quitt" or "0c offen")
		bar.payBtn:SetEnabled(false)
		bar.payBtn:SetAlpha(0.55)
	end
end

-- Attach a sleek, taint-free 1-click "Steuern zahlen" Finanzamt bar directly above Blizzard's GuildBankFrame
function PluribusHiveTax:AttachToGuildBank()
	local gbFrame = _G.GuildBankFrame
	local UI = _G.PluribusUIFramework
	if not gbFrame or not UI then return end

	if not self.guildBankBar then
		local bar = CreateFrame("Frame", "PluribusGuildBankTaxBar", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
		bar:SetHeight(34)
		bar:SetFrameStrata("HIGH")
		bar:SetClampedToScreen(true)
		bar:EnableMouse(true)
		UI:ApplyBackdrop(bar, 0.05, 0.08, 0.14, 0.96, 0.92, 0.72, 0.22, 0.92)

		local icon = bar:CreateTexture(nil, "ARTWORK")
		icon:SetSize(20, 20)
		icon:SetPoint("LEFT", bar, "LEFT", 10, 0)
		icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
		if icon.SetTexCoord then icon:SetTexCoord(0.08, 0.92, 0.08, 0.92) end

		local statusText = bar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		statusText:SetPoint("LEFT", icon, "RIGHT", 8, 0)
		statusText:SetJustifyH("LEFT")
		bar.statusText = statusText

		local hubBtn = UI:CreateButton(bar, "Finanzamt", 88, 24, function()
			if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
				_G.PluribusMainFrame.taxSubTab = "bescheid"
				_G.PluribusMainFrame:OpenToTab("Guild Tax")
			end
		end)
		hubBtn:SetPoint("RIGHT", bar, "RIGHT", -8, 0)
		bar.hubBtn = hubBtn

		local payBtn = UI:CreateButton(bar, "Steuern zahlen", 192, 24, function()
			PluribusHiveTax:DepositTaxToGuildBank()
		end, true)
		payBtn:SetPoint("RIGHT", hubBtn, "LEFT", -6, 0)
		bar.payBtn = payBtn

		statusText:SetPoint("RIGHT", payBtn, "LEFT", -8, 0)
		if statusText.SetWordWrap then statusText:SetWordWrap(false) end

		if UI.MakeResizable then
			UI:MakeResizable(bar, {
				storageKey = "PluribusGuildBankTaxBar",
				minWidth = 360,
				minHeight = 32,
				maxWidth = 900,
				maxHeight = 80,
			})
		end
		bar:Hide()
		self.guildBankBar = bar
	end

	self.guildBankBar:ClearAllPoints()
	self.guildBankBar:SetPoint("BOTTOMLEFT", gbFrame, "TOPLEFT", 6, 4)
	self.guildBankBar:SetPoint("BOTTOMRIGHT", gbFrame, "TOPRIGHT", -6, 4)

	local function ShouldHideExternalBar()
		local pol = PluribusHiveTax:GetPolicy()
		if pol.showGuildBankBar == false then return true end
		local inv = _G.PluribusHiveInventory
		return inv and inv.IsUnifiedGuildBankActive and inv:IsUnifiedGuildBankActive() == true
	end

	if not hookedGuildBankFrames[gbFrame] then
		hookedGuildBankFrames[gbFrame] = true
		pcall(gbFrame.HookScript, gbFrame, "OnShow", function()
			PluribusHiveTax.guildBankOpen = true
			if PluribusHiveTax.guildBankBar then
				if ShouldHideExternalBar() then
					PluribusHiveTax.guildBankBar:Hide()
				else
					PluribusHiveTax.guildBankBar:Show()
				end
				PluribusHiveTax:RefreshGuildBankTaxBar()
			end
		end)
		pcall(gbFrame.HookScript, gbFrame, "OnHide", function()
			PluribusHiveTax.guildBankOpen = false
			if PluribusHiveTax.guildBankBar then
				PluribusHiveTax.guildBankBar:Hide()
			end
		end)
	end

	if gbFrame:IsShown() then
		self.guildBankOpen = true
		if ShouldHideExternalBar() then
			self.guildBankBar:Hide()
		else
			self.guildBankBar:Show()
		end
		self:RefreshGuildBankTaxBar()
	end
end

-- Parse EN/DE text AND coin-texture chat strings (|TInterface\MoneyFrame\UI-GoldIcon...|t, "12 Gold, 34 Silber", "12g 34s 56c")
local function ParseLootCopper(msg)
	if type(msg) ~= "string" or msg == "" then return 0 end
	-- Strip WoW color escapes and thousands separators between digits
	local clean = msg:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	clean = clean:gsub("(%d)[%.,](%d%d%d)", "%1%2")

	-- 1. Coin texture icon format (e.g. 12|TInterface\MoneyFrame\UI-GoldIcon:0:0:2:0|t)
	local tg = tonumber(clean:match("(%d+)%s*|T[^|]*[Gg]old[Ii]con[^|]*|t")) or 0
	local ts = tonumber(clean:match("(%d+)%s*|T[^|]*[Ss]ilver[Ii]con[^|]*|t")) or 0
	local tc = tonumber(clean:match("(%d+)%s*|T[^|]*[Cc]opper[Ii]con[^|]*|t")) or 0
	if tg > 0 or ts > 0 or tc > 0 then
		return (tg * 10000) + (ts * 100) + tc
	end

	-- 2. Full EN + DE words (Gold / Silver / Silber / Copper / Kupfer)
	local g = tonumber(clean:match("(%d+)%s*[Gg]old")) or 0
	local s = tonumber(clean:match("(%d+)%s*[Ss]ilver")) or tonumber(clean:match("(%d+)%s*[Ss]ilber")) or 0
	local c = tonumber(clean:match("(%d+)%s*[Cc]opper")) or tonumber(clean:match("(%d+)%s*[Kk]upfer")) or 0
	if g > 0 or s > 0 or c > 0 then
		return (g * 10000) + (s * 100) + c
	end

	-- 3. Compact shorthand (e.g. "12g 34s 56c" or "12g 34s 56k") — strict Lua 5.1 safe (no %f frontier pattern)
	local padded = " " .. clean .. " "
	local cg = tonumber(padded:match("(%d+)%s*[gG][^%a]")) or 0
	local cs = tonumber(padded:match("(%d+)%s*[sS][^%a]")) or 0
	local cc = tonumber(padded:match("(%d+)%s*[cCkK][^%a]")) or 0
	return (cg * 10000) + (cs * 100) + cc
end
function PluribusHiveTax:ParseLootCopper(msg)
	return ParseLootCopper(msg)
end

-- Identify whether an inbox mail is an Auction House SALE payout (never outbid/expired/cancelled refund!)
function PluribusHiveTax:ClassifyAuctionMail(sender, subject, money, invoiceType, itemName)
	money = tonumber(money) or 0
	if money <= 0 then return false, nil end

	-- 1. Authoritative WoW API check: GetInboxInvoiceInfo returns "seller" ONLY for completed AH sales
	if invoiceType == "seller" then
		return true, (itemName and itemName ~= "") and itemName or subject or "AH Verkauf"
	end
	if invoiceType == "buyer" or invoiceType == "seller_temp_invoice" then
		return false, nil
	end

	-- 2. Localized EN/DE fallback when GetInboxInvoiceInfo is unavailable on custom/Classic servers
	local sLow = tostring(sender or ""):lower()
	local subjLow = tostring(subject or ""):lower()
	local isAhSender = sLow:find("auction house", 1, true)
		or sLow:find("auktionshaus", 1, true)
		or sLow:find("blackwater", 1, true)
		or sLow:find("schwarzmeer", 1, true)
	if not isAhSender then return false, nil end

	-- Explicitly exclude outbid refunds, expired auctions, cancelled auctions
	if subjLow:find("outbid", 1, true)
		or subjLow:find("überboten", 1, true)
		or subjLow:find("ueberboten", 1, true)
		or subjLow:find("expired", 1, true)
		or subjLow:find("abgelaufen", 1, true)
		or subjLow:find("cancelled", 1, true)
		or subjLow:find("canceled", 1, true)
		or subjLow:find("abgebrochen", 1, true)
		or subjLow:find("storniert", 1, true)
	then
		return false, nil
	end

	local isSaleSubject = subjLow:find("auction successful", 1, true)
		or subjLow:find("auktion erfolgreich", 1, true)
		or subjLow:find("sold", 1, true)
		or subjLow:find("verkauft", 1, true)
	if isSaleSubject then
		local extracted = tostring(subject or ""):match(":%s*(.+)$") or itemName or subject or "AH Verkauf"
		return true, extracted
	end
	return false, nil
end

function PluribusHiveTax:InspectInboxMail(index)
	if not index or not GetInboxHeaderInfo then return nil end
	local ok, _, _, sender, subject, money, codAmount = pcall(GetInboxHeaderInfo, index)
	if not ok then return nil end
	money = tonumber(money) or 0
	if money <= 0 or (tonumber(codAmount) or 0) > 0 then
		return { index = index, isAhSale = false, money = money, sender = sender, subject = subject }
	end
	local invoiceType, itemName = nil, nil
	if GetInboxInvoiceInfo then
		local okInv, iType, iName = pcall(GetInboxInvoiceInfo, index)
		if okInv then
			invoiceType, itemName = iType, iName
		end
	end
	local isAhSale, label = self:ClassifyAuctionMail(sender, subject, money, invoiceType, itemName)
	return {
		index = index,
		isAhSale = isAhSale,
		money = money,
		itemName = label or itemName or subject or "AH Verkauf",
		sender = sender,
		subject = subject,
	}
end

function PluribusHiveTax:SnapshotInbox()
	local snap = {}
	local totalAhCopper = 0
	local numItems = (GetInboxNumItems and select(1, GetInboxNumItems())) or 0
	for i = 1, numItems do
		local info = self:InspectInboxMail(i)
		if info then
			snap[i] = info
			if info.isAhSale and info.money > 0 then
				totalAhCopper = totalAhCopper + info.money
			end
		end
	end
	self._inboxSnapshot = snap
	return totalAhCopper
end

function PluribusHiveTax:HandleInboxMoneyCollected(mailIndex)
	local pol = self:GetPolicy()
	if not pol.enabled or not pol.taxAuctionSales then return end
	local idx = tonumber(mailIndex)
	if not idx or idx <= 0 then return end

	-- Prefer pre-loot snapshot (in case TakeInboxMoney already mutated the slot) or inspect live
	local info = (self._inboxSnapshot and self._inboxSnapshot[idx]) or self:InspectInboxMail(idx)
	if not info or not info.isAhSale or (info.money or 0) <= 0 or info._taxed then
		-- Fallback: re-inspect live in case snapshot was stale
		local live = self:InspectInboxMail(idx)
		if live and live.isAhSale and live.money > 0 and (not info or not info._taxed) then
			info = live
		else
			return
		end
	end

	info._taxed = true
	local now = (GetTime and GetTime()) or 0
	if (now - (self._recentTaxedMailAt or 0)) > 2.0 then
		self._recentTaxedMailCopper = 0
	end
	self._recentTaxedMailCopper = (self._recentTaxedMailCopper or 0) + info.money
	self._recentTaxedMailAt = now
	self._prevAhSaleTotal = math.max(0, (self._prevAhSaleTotal or 0) - info.money)

	self:RecordTaxableIncome(info.money, "AH Verkauf: " .. tostring(info.itemName or "Auktion"), "ah")
end

local function SplitPipe(str)
	local out = {}
	if type(str) ~= "string" then return out end
	local start = 1
	while true do
		local pos = str:find("|", start, true)
		if not pos then
			table.insert(out, str:sub(start))
			break
		end
		table.insert(out, str:sub(start, pos - 1))
		start = pos + 1
	end
	return out
end

function PluribusHiveTax:Initialize()
	if self.initialized then return end
	self.initialized = true
	EnsureTaxDB()
	self:GetMyRecord()

	-- Receive guild Finanzamt policy updates from officers / guild master (backward-compatible with 9-field & 23-field payloads)
	PluribusHive:RegisterHandler("TAXCFG", function(sender, body)
		local f = SplitPipe(body)
		if #f < 6 then return end
		local pol = PluribusHiveTax:GetPolicy()
		local incomingTs = tonumber(f[8]) or time()
		if incomingTs >= (pol.updatedAt or 0) then
			pol.enabled = (f[1] == "1")
			pol.ratePct = math.max(0, math.min(50, tonumber(f[2]) or 10))
			pol.taxLootGold = (f[3] == "1")
			pol.taxQuestGold = (f[4] == "1")
			pol.taxAuctionSales = (f[5] == "1")
			pol.weeklyFlatCopper = tonumber(f[6]) or 0
			pol.bankerName = PluribusHive:NormalizeName(f[7] or "")
			if f[9] and f[9] ~= "" then pol.taxVendorSales = (f[9] == "1") end
			if f[10] and f[10] ~= "" then pol.tariffMode = (f[10] == "flat") and "flat" or "progressive" end
			if f[11] and f[11] ~= "" then pol.ahRatePct = math.max(0, math.min(50, tonumber(f[11]) or pol.ratePct)) end
			if f[12] and f[12] ~= "" then pol.soliPct = math.max(0, math.min(25, tonumber(f[12]) or 0)) end
			if f[13] and f[13] ~= "" then pol.freibetragCopper = math.max(0, tonumber(f[13]) or 0) end
			if f[14] and f[14] ~= "" then pol.minTaxLevel = math.max(0, math.min(60, tonumber(f[14]) or 0)) end
			if f[15] and f[15] ~= "" then pol.deductExpenses = (f[15] == "1") end
			if f[16] and f[16] ~= "" then pol.deductExpensePct = math.max(0, math.min(100, tonumber(f[16]) or 100)) end
			if f[17] and f[17] ~= "" then pol.petTaxEnabled = (f[17] == "1") end
			if f[18] and f[18] ~= "" then pol.petTaxWeeklyCopper = math.max(0, tonumber(f[18]) or 0) end
			if f[19] and f[19] ~= "" then pol.luxuryTaxWeeklyCopper = math.max(0, tonumber(f[19]) or 0) end
			if f[20] and f[20] ~= "" then pol.lateFeePct = math.max(0, math.min(25, tonumber(f[20]) or 0)) end
			if f[21] and f[21] ~= "" then pol.overdueThresholdCopper = math.max(10000, tonumber(f[21]) or 100000) end
			if f[22] and f[22] ~= "" then pol.evasionCheck = (f[22] == "1") end
			if f[23] and f[23] ~= "" then pol.kleinbetragCopper = math.max(0, tonumber(f[23]) or 0) end
			pol.updatedAt = incomingTs
			pol.updatedBy = sender
			PluribusHiveTax:EvaluatePeriodicTaxes()
			PluribusHiveTax:RefreshGuildBankTaxBar()
			PluribusHiveTax:NotifyTaxChanged()
		end
	end)

	-- Receive guildmates' Finanzamt ledger summaries (backward-compatible with 5-field & 8-field payloads)
	PluribusHive:RegisterHandler("TAXLOG", function(sender, body)
		local f = SplitPipe(body)
		if #f < 4 or not tonumber(f[2]) then return end
		local t = EnsureTaxDB()
		local key = PluribusHive:NormalizeName(sender)
		if key == "" or PluribusHive:SamePlayer(key, PluribusHive:GetPlayerShortName()) then return end
		local prev = t.members[key] or {}
		local accrued = tonumber(f[3]) or 0
		local paid = tonumber(f[4]) or 0
		local due = math.max(0, accrued - paid)
		t.members[key] = EnsureMemberFields({
			name = key,
			class = (f[1] and f[1] ~= "") and f[1] or (prev.class or "WARRIOR"),
			grossEarned = tonumber(f[2]) or 0,
			taxAccrued = accrued,
			taxPaid = paid,
			lastPaymentAt = tonumber(f[5]) or 0,
			firstDueAt = due > 0 and (prev.firstDueAt and prev.firstDueAt > 0 and prev.firstDueAt or time()) or 0,
			hasPet = (f[6] == "1"),
			evasionFlag = (f[7] == "1"),
			deductibleExpenses = tonumber(f[8]) or prev.deductibleExpenses or 0,
			updatedAt = time(),
		}, key)
		PluribusHiveTax:NotifyTaxChanged()
	end)

	-- Auto-detect AH sale gold collected via Blizzard Mailbox, Shift-Click, Open All Mail, or Mail Addons!
	if hooksecurefunc then
		if _G.TakeInboxMoney then
			pcall(hooksecurefunc, "TakeInboxMoney", function(mailIndex)
				PluribusHiveTax:HandleInboxMoneyCollected(mailIndex)
			end)
		end
		if _G.AutoLootMailItem then
			pcall(hooksecurefunc, "AutoLootMailItem", function(mailIndex)
				PluribusHiveTax:HandleInboxMoneyCollected(mailIndex)
			end)
		end
		-- Auto-detect Werbungskosten (Reparaturen & Flugrouten)
		if _G.RepairAllItems then
			pcall(hooksecurefunc, "RepairAllItems", function(useGuildBank)
				if not useGuildBank then
					PluribusHiveTax._repairPendingAt = (GetTime and GetTime()) or 0
				end
			end)
		end
		if _G.RepairItem then
			pcall(hooksecurefunc, "RepairItem", function()
				PluribusHiveTax._repairPendingAt = (GetTime and GetTime()) or 0
			end)
		end
		if _G.TakeTaxiNode then
			pcall(hooksecurefunc, "TakeTaxiNode", function()
				PluribusHiveTax._taxiPendingAt = (GetTime and GetTime()) or 0
			end)
		end
	end

	-- Auto-detect manual gold deposits into the Guild Bank via hooksecurefunc("DepositGuildBankMoney")
	-- Strictly verified against actual PLAYER_MONEY drop so failed/cancelled deposits NEVER mark taxes paid!
	if hooksecurefunc and _G.DepositGuildBankMoney then
		pcall(hooksecurefunc, "DepositGuildBankMoney", function(copper)
			if PluribusHiveTax._depositingViaButton then return end
			local deposited = math.floor(tonumber(copper) or 0)
			if deposited <= 0 then return end
			if not PluribusHiveTax:IsGuildBankOpen() then return end
			local due = PluribusHiveTax:GetBalanceDue()
			if due > 0 then
				PluribusHiveTax:ArmPendingGuildBankDeposit(math.min(deposited, due), "Gildenbank (Manuell)")
			end
		end)
	end

	-- Sync ledger on guild sync requests
	if _G.PluribusMessaging then
		_G.PluribusMessaging:Subscribe("HIVE_PEER_REQUESTED_SYNC", function()
			if C_Timer and C_Timer.After then
				C_Timer.After(math.random(3, 7), function()
					PluribusHiveTax:BroadcastMyLedger()
				end)
			end
		end)
	end

	-- Track AH mailbox income, looted gold, quest gold, vendor sales, Werbungskosten, Haustiere, Logout & Guild Bank UI
	local f = CreateFrame("Frame")
	for _, ev in ipairs({
		"PLAYER_ENTERING_WORLD",
		"PLAYER_LOGOUT",
		"PLAYER_MONEY",
		"UNIT_PET",
		"CHAT_MSG_MONEY",
		"CHAT_MSG_SYSTEM",
		"LOOT_OPENED",
		"LOOT_READY",
		"LOOT_CLOSED",
		"MAIL_SHOW",
		"MAIL_INBOX_UPDATE",
		"MAIL_CLOSED",
		"MERCHANT_SHOW",
		"MERCHANT_CLOSED",
		"QUEST_PROGRESS",
		"QUEST_COMPLETE",
		"QUEST_TURNED_IN",
		"TRADE_SHOW",
		"TRADE_MONEY_CHANGED",
		"TRADE_ACCEPT_UPDATE",
		"GUILDBANKFRAME_OPENED",
		"GUILDBANKFRAME_CLOSED",
		"PLAYER_INTERACTION_MANAGER_FRAME_SHOW",
		"PLAYER_INTERACTION_MANAGER_FRAME_HIDE",
		"ADDON_LOADED",
	}) do
		pcall(f.RegisterEvent, f, ev)
	end
	local function HandleGuildBankOpened()
		PluribusHiveTax.guildBankOpen = true
		PluribusHiveTax:AttachToGuildBank()
		local function ShowTaxBarIfNative()
			PluribusHiveTax:AttachToGuildBank()
			local pol = PluribusHiveTax:GetPolicy()
			local unifiedActive = _G.PluribusHiveInventory and _G.PluribusHiveInventory.IsUnifiedGuildBankActive and _G.PluribusHiveInventory:IsUnifiedGuildBankActive()
			if PluribusHiveTax.guildBankBar and pol.showGuildBankBar ~= false and not unifiedActive and PluribusHiveTax.guildBankOpen then
				PluribusHiveTax.guildBankBar:Show()
				PluribusHiveTax:RefreshGuildBankTaxBar()
			elseif _G.PluribusHiveInventory and _G.PluribusHiveInventory.RefreshUnifiedGuildBankTaxStrip then
				_G.PluribusHiveInventory:RefreshUnifiedGuildBankTaxStrip()
			end
		end
		ShowTaxBarIfNative()
		if C_Timer and C_Timer.After then
			C_Timer.After(0.15, ShowTaxBarIfNative)
		end
	end
	local function HandleGuildBankClosed()
		PluribusHiveTax.guildBankOpen = false
		if PluribusHiveTax.guildBankBar then
			PluribusHiveTax.guildBankBar:Hide()
		end
	end
	local IT = Enum and Enum.PlayerInteractionType
	local TYPE_MERCHANT = (IT and IT.Merchant) or 5
	local TYPE_GUILDBANK = (IT and IT.GuildBanker) or 10
	local TYPE_MAIL = (IT and IT.MailInfo) or 17
	f:SetScript("OnEvent", function(_, ev, arg1, arg2, arg3)
		local now = (GetTime and GetTime()) or 0
		if ev == "PLAYER_ENTERING_WORLD" then
			local curMoney = (GetMoney and GetMoney()) or 0
			PluribusHiveTax.lastMoney = curMoney
			PluribusHiveTax:CheckTaxEvasion(curMoney)
			PluribusHiveTax:AttachToGuildBank()
			if C_Timer and C_Timer.After then
				C_Timer.After(5, function()
					PluribusHiveTax:EvaluatePeriodicTaxes()
				end)
				C_Timer.After(8, function() PluribusHiveTax:BroadcastMyLedger() end)
			end
		elseif ev == "PLAYER_LOGOUT" then
			local rec = PluribusHiveTax:GetMyRecord()
			rec.lastKnownMoney = (GetMoney and GetMoney()) or rec.lastKnownMoney or 0
		elseif ev == "UNIT_PET" and arg1 == "player" then
			PluribusHiveTax:EvaluatePeriodicTaxes()
		elseif ev == "ADDON_LOADED" and arg1 == "Blizzard_GuildBankUI" then
			PluribusHiveTax:AttachToGuildBank()
		elseif ev == "GUILDBANKFRAME_OPENED" then
			HandleGuildBankOpened()
		elseif ev == "GUILDBANKFRAME_CLOSED" then
			HandleGuildBankClosed()
		elseif ev == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" then
			if arg1 == TYPE_GUILDBANK then
				HandleGuildBankOpened()
			elseif arg1 == TYPE_MERCHANT then
				PluribusHiveTax.merchantOpen = true
			elseif arg1 == TYPE_MAIL then
				PluribusHiveTax.mailOpen = true
				PluribusHiveTax._prevAhSaleTotal = PluribusHiveTax:SnapshotInbox()
			end
		elseif ev == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
			if arg1 == TYPE_GUILDBANK then
				HandleGuildBankClosed()
			elseif arg1 == TYPE_MERCHANT then
				PluribusHiveTax.merchantOpen = false
			elseif arg1 == TYPE_MAIL then
				PluribusHiveTax.mailOpen = false
				PluribusHiveTax._inboxSnapshot = {}
				PluribusHiveTax._prevAhSaleTotal = 0
			end
		elseif ev == "LOOT_OPENED" or ev == "LOOT_READY" then
			PluribusHiveTax.inLootWindow = true
		elseif ev == "LOOT_CLOSED" then
			PluribusHiveTax.inLootWindow = false
			PluribusHiveTax.lastLootClosedAt = now
		elseif ev == "MERCHANT_SHOW" then
			PluribusHiveTax.merchantOpen = true
		elseif ev == "MERCHANT_CLOSED" then
			PluribusHiveTax.merchantOpen = false
		elseif ev == "MAIL_SHOW" then
			PluribusHiveTax.mailOpen = true
			PluribusHiveTax._prevAhSaleTotal = PluribusHiveTax:SnapshotInbox()
		elseif ev == "MAIL_INBOX_UPDATE" then
			if PluribusHiveTax.mailOpen or (_G.MailFrame and _G.MailFrame.IsShown and _G.MailFrame:IsShown()) then
				PluribusHiveTax.mailOpen = true
				local prevTotal = PluribusHiveTax._prevAhSaleTotal or 0
				local newTotal = PluribusHiveTax:SnapshotInbox()
				-- Safety net: if AH sale mails disappeared via an addon/API that bypassed TakeInboxMoney hook
				local pol = PluribusHiveTax:GetPolicy()
				if pol.enabled and pol.taxAuctionSales and prevTotal > newTotal then
					local diff = prevTotal - newTotal
					local recentHooked = ((now - (PluribusHiveTax._recentTaxedMailAt or 0)) <= 2.0) and (PluribusHiveTax._recentTaxedMailCopper or 0) or 0
					if diff > recentHooked and PluribusHiveTax._lastMailMoneyGainAt and (now - PluribusHiveTax._lastMailMoneyGainAt) <= 2.0 then
						local untaxed = diff - recentHooked
						PluribusHiveTax._recentTaxedMailCopper = recentHooked + untaxed
						PluribusHiveTax._recentTaxedMailAt = now
						PluribusHiveTax:RecordTaxableIncome(untaxed, "AH Verkauf (Post)", "ah")
					end
				end
				PluribusHiveTax._prevAhSaleTotal = newTotal
			end
		elseif ev == "MAIL_CLOSED" then
			PluribusHiveTax.mailOpen = false
			PluribusHiveTax._inboxSnapshot = {}
			PluribusHiveTax._prevAhSaleTotal = 0
		elseif ev == "QUEST_PROGRESS" or ev == "QUEST_COMPLETE" then
			if GetRewardMoney then
				local ok, reward = pcall(GetRewardMoney)
				if ok and tonumber(reward) and tonumber(reward) > 0 then
					PluribusHiveTax._pendingQuestRewardCopper = tonumber(reward)
				end
			end
		elseif ev == "QUEST_TURNED_IN" then
			local pol = PluribusHiveTax:GetPolicy()
			local moneyReward = tonumber(arg3) or 0
			if moneyReward <= 0 and (PluribusHiveTax._pendingQuestRewardCopper or 0) > 0 then
				moneyReward = PluribusHiveTax._pendingQuestRewardCopper
			end
			PluribusHiveTax._pendingQuestRewardCopper = 0
			PluribusHiveTax._questTurnedInAt = now
			if pol.enabled and pol.taxQuestGold and moneyReward > 0 then
				PluribusHiveTax._recentTaxedQuestCopper = moneyReward
				PluribusHiveTax._recentTaxedQuestAt = now
				PluribusHiveTax:RecordTaxableIncome(moneyReward, "Quest-Belohnung", "quest")
			end
		elseif ev == "CHAT_MSG_MONEY" then
			local pol = PluribusHiveTax:GetPolicy()
			if pol.enabled and pol.taxLootGold then
				local copper = ParseLootCopper(arg1)
				if copper > 0 then
					PluribusHiveTax._recentTaxedLootCopper = copper
					PluribusHiveTax._recentTaxedLootAt = now
					PluribusHiveTax:RecordTaxableIncome(copper, "Loot Gold", "loot")
				end
			end
		elseif ev == "CHAT_MSG_SYSTEM" then
			-- Classic fallback: "Received 1 Gold, 25 Silver." / "Ihr erhaltet 1 Gold, 25 Silber." on quest turn-in
			local pol = PluribusHiveTax:GetPolicy()
			if pol.enabled and pol.taxQuestGold and type(arg1) == "string" then
				local low = arg1:lower()
				if (low:find("received ", 1, true) or low:find("ihr erhaltet ", 1, true))
					and (now - (PluribusHiveTax._questTurnedInAt or 0)) <= 2.0
					and (now - (PluribusHiveTax._recentTaxedQuestAt or 0)) > 1.5
				then
					local copper = ParseLootCopper(arg1)
					if copper > 0 then
						PluribusHiveTax._recentTaxedQuestCopper = copper
						PluribusHiveTax._recentTaxedQuestAt = now
						PluribusHiveTax:RecordTaxableIncome(copper, "Quest-Belohnung", "quest")
					end
				end
			end
		elseif ev == "PLAYER_MONEY" then
			local curMoney = (GetMoney and GetMoney()) or 0
			local prevMoney = PluribusHiveTax.lastMoney
			PluribusHiveTax.lastMoney = curMoney
			local rec = PluribusHiveTax:GetMyRecord()
			rec.lastKnownMoney = curMoney

			if prevMoney ~= nil and curMoney > prevMoney then
				local delta = curMoney - prevMoney
				local pol = PluribusHiveTax:GetPolicy()

				if PluribusHiveTax.mailOpen or (_G.MailFrame and _G.MailFrame.IsShown and _G.MailFrame:IsShown()) then
					PluribusHiveTax.mailOpen = true
					PluribusHiveTax._lastMailMoneyGainAt = now
					-- If our TakeInboxMoney/AutoLootMailItem hook didn't fire (e.g. C-level Open All), match against snapshotted AH sale mails!
					if pol.enabled and pol.taxAuctionSales then
						local recentlyCovered = ((now - (PluribusHiveTax._recentTaxedMailAt or 0)) <= 1.5) and (PluribusHiveTax._recentTaxedMailCopper or 0) or 0
						if recentlyCovered >= delta then
							PluribusHiveTax._recentTaxedMailCopper = recentlyCovered - delta
						else
							-- Check if an untaxed AH sale mail in our snapshot matches this exact payout
							local matched = nil
							for _, m in pairs(PluribusHiveTax._inboxSnapshot or {}) do
								if m.isAhSale and not m._taxed and m.money == delta then
									matched = m
									break
								end
							end
							if matched then
								matched._taxed = true
								PluribusHiveTax._recentTaxedMailAt = now
								PluribusHiveTax._recentTaxedMailCopper = 0
								PluribusHiveTax._prevAhSaleTotal = math.max(0, (PluribusHiveTax._prevAhSaleTotal or 0) - delta)
								PluribusHiveTax:RecordTaxableIncome(delta, "AH Verkauf: " .. tostring(matched.itemName or "Auktion"), "ah")
							end
						end
					end
				elseif pol.enabled and pol.taxQuestGold
					and (now - (PluribusHiveTax._questTurnedInAt or 0)) <= 1.2
					and (now - (PluribusHiveTax._recentTaxedQuestAt or 0)) > 1.2
				then
					PluribusHiveTax._recentTaxedQuestAt = now
					PluribusHiveTax._recentTaxedQuestCopper = delta
					PluribusHiveTax:RecordTaxableIncome(delta, "Quest-Belohnung", "quest")
				elseif pol.enabled and pol.taxLootGold
					and (PluribusHiveTax.inLootWindow or (now - (PluribusHiveTax.lastLootClosedAt or 0)) <= 1.0)
					and not PluribusHiveTax.merchantOpen and not PluribusHiveTax.guildBankOpen
				then
					-- Fallback when CHAT_MSG_MONEY didn't fire or used an unrecognized locale string
					local recentlyCovered = ((now - (PluribusHiveTax._recentTaxedLootAt or 0)) <= 1.2) and (PluribusHiveTax._recentTaxedLootCopper or 0) or 0
					if recentlyCovered >= delta then
						PluribusHiveTax._recentTaxedLootCopper = recentlyCovered - delta
					elseif delta > recentlyCovered then
						local untaxed = delta - recentlyCovered
						PluribusHiveTax._recentTaxedLootAt = now
						PluribusHiveTax._recentTaxedLootCopper = 0
						PluribusHiveTax:RecordTaxableIncome(untaxed, "Loot Gold", "loot")
					end
				elseif pol.enabled and pol.taxVendorSales and PluribusHiveTax.merchantOpen then
					PluribusHiveTax:RecordTaxableIncome(delta, "Händler-Verkauf", "vendor")
				end
				-- Finanzamt Session Cashflow Tracking (Income)
				local cat = PluribusHiveTax.mailOpen and "ah" or ((now - (PluribusHiveTax._questTurnedInAt or 0)) <= 1.5 and "quest") or (PluribusHiveTax.merchantOpen and "vendor") or ((PluribusHiveTax.inLootWindow or (now - (PluribusHiveTax.lastLootClosedAt or 0)) <= 1.2) and "loot") or "other"
				PluribusHiveTax:RecordCashflow(delta, cat)
			elseif prevMoney ~= nil and curMoney < prevMoney then
				local delta = curMoney - prevMoney
				local spent = prevMoney - curMoney
				local wasGuildBankDeposit = false
				-- Confirm pending Guild Bank tax deposit ONLY when real copper left player bags!
				local pending = PluribusHiveTax._pendingGuildBankDeposit
				if pending and not pending.confirmed and PluribusHiveTax:IsGuildBankOpen() and (now - (pending.startedAt or 0)) <= 4.0 and spent > 0 then
					local dueNow = PluribusHiveTax:GetBalanceDue()
					local credited = math.min(spent, dueNow, pending.expected > 0 and pending.expected or spent)
					pending.confirmed = true
					PluribusHiveTax._pendingGuildBankDeposit = nil
					wasGuildBankDeposit = true
					if credited > 0 then
						PluribusHiveTax:RecordPayment(credited, pending.method or "Gildenbank-Einzahlung")
						local remaining = PluribusHiveTax:GetBalanceDue()
						if remaining > 0 and _G.PluribusUIFramework then
							_G.PluribusUIFramework:ShowNotification(
								"|cfffbbf24Teilzahlung verbucht (" .. PluribusUtils:FormatGold(credited) .. ") — Rest offen: " .. PluribusUtils:FormatGold(remaining) .. "|r",
								4.0
							)
						end
					end
				end

				-- Werbungskosten & Cashflow categorization
				local cat = "other"
				if not wasGuildBankDeposit then
					if (now - (PluribusHiveTax._repairPendingAt or 0)) <= 1.5 then
						PluribusHiveTax._repairPendingAt = 0
						cat = "repair"
						PluribusHiveTax:RecordDeductibleExpense(spent, "repair", "Ausrüstungs-Reparatur")
					elseif (now - (PluribusHiveTax._taxiPendingAt or 0)) <= 2.5 then
						PluribusHiveTax._taxiPendingAt = 0
						cat = "other"
						PluribusHiveTax:RecordDeductibleExpense(spent, "flight", "Flugmeister / Reisekosten")
					elseif PluribusHiveTax.merchantOpen and not PluribusHiveTax:IsGuildBankOpen() then
						cat = "vendor"
						PluribusHiveTax:RecordDeductibleExpense(spent, "consumable", "Händler / Reagenzien & Bedarf")
					elseif PluribusHiveTax.mailOpen then
						cat = "mail"
					end
				end
				PluribusHiveTax:RecordCashflow(delta, cat)
			end

			if PluribusHiveTax.guildBankBar and PluribusHiveTax.guildBankBar:IsShown() then
				PluribusHiveTax:RefreshGuildBankTaxBar()
			end
		end
	end)
end

-- Finanzamt-inspired Personal & Session Gold Ledger Helpers
local function NormalizeCategoryBucket(raw)
	if type(raw) == "table" then
		raw.inc = tonumber(raw.inc) or 0
		raw.exp = tonumber(raw.exp) or 0
		return raw
	end
	local num = tonumber(raw) or 0
	return {
		inc = num > 0 and num or 0,
		exp = num < 0 and math.abs(num) or 0,
	}
end

local function EnsureCashflowDB()
	local t = EnsureTaxDB()
	t.cashflow = t.cashflow or { totalIncome = 0, totalExpense = 0, byCategory = {} }
	t.cashflow.totalIncome = tonumber(t.cashflow.totalIncome) or 0
	t.cashflow.totalExpense = tonumber(t.cashflow.totalExpense) or 0
	t.cashflow.byCategory = t.cashflow.byCategory or {}
	return t.cashflow
end

function PluribusHiveTax:RecordCashflow(deltaCopper, category)
	deltaCopper = math.floor(tonumber(deltaCopper) or 0)
	if deltaCopper == 0 then return end
	local s = self.sessionLedger
	if not s.startedAt or s.startedAt == 0 then s.startedAt = time() end
	s.byCategory = s.byCategory or {}
	local cat = category or "other"
	local bucket = NormalizeCategoryBucket(s.byCategory[cat])
	s.byCategory[cat] = bucket

	local cf = EnsureCashflowDB()
	local pBucket = NormalizeCategoryBucket(cf.byCategory[cat])
	cf.byCategory[cat] = pBucket

	if deltaCopper > 0 then
		s.income = (s.income or 0) + deltaCopper
		bucket.inc = bucket.inc + deltaCopper
		cf.totalIncome = cf.totalIncome + deltaCopper
		pBucket.inc = pBucket.inc + deltaCopper
	else
		local absVal = math.abs(deltaCopper)
		s.expense = (s.expense or 0) + absVal
		bucket.exp = bucket.exp + absVal
		cf.totalExpense = cf.totalExpense + absVal
		pBucket.exp = pBucket.exp + absVal
	end
end

function PluribusHiveTax:GetFinancialSummary()
	local s = self.sessionLedger or {}
	s.byCategory = s.byCategory or {}
	local cf = EnsureCashflowDB()
	local elapsedHr = math.max(0.01, (time() - ((s.startedAt and s.startedAt > 0) and s.startedAt or time())) / 3600)
	local sInc = tonumber(s.income) or 0
	local sExp = tonumber(s.expense) or 0
	local sNet = sInc - sExp
	local tInc = tonumber(cf.totalIncome) or sInc
	local tExp = tonumber(cf.totalExpense) or sExp
	local tNet = tInc - tExp

	local safeCats = {}
	for _, k in ipairs({ "loot", "quest", "vendor", "ah", "repair", "mail", "other" }) do
		local b = NormalizeCategoryBucket(s.byCategory[k])
		s.byCategory[k] = b
		safeCats[k] = { inc = b.inc, exp = b.exp }
	end

	return {
		income = sInc,
		expense = sExp,
		net = sNet,
		sessionIncome = sInc,
		sessionExpense = sExp,
		sessionNet = sNet,
		totalIncome = tInc,
		totalExpense = tExp,
		totalNet = tNet,
		goldPerHour = math.floor(sNet / elapsedHr),
		byCategory = safeCats,
	}
end

function PluribusHiveTax:ResetCashflowSession()
	self.sessionLedger = {
		startedAt = time(),
		income = 0,
		expense = 0,
		byCategory = {
			loot = { inc = 0, exp = 0 },
			quest = { inc = 0, exp = 0 },
			vendor = { inc = 0, exp = 0 },
			ah = { inc = 0, exp = 0 },
			repair = { inc = 0, exp = 0 },
			mail = { inc = 0, exp = 0 },
			other = { inc = 0, exp = 0 },
		},
	}
end

return PluribusHiveTax
