-- PluribusCore Utilities
-- General utility functions used throughout the suite

PluribusUtils = {}

-- Logging function
function PluribusUtils:Log(level, message, source)
	if not level or level < PLURIBUS_CURRENT_LOG_LEVEL then
		return
	end
	
	source = source or "PluribusCore"
	local timestamp = date("%H:%M:%S")
	local levelName = ""
	
	if level == PLURIBUS_LOG_LEVEL.DEBUG then
		levelName = "DEBUG"
	elseif level == PLURIBUS_LOG_LEVEL.INFO then
		levelName = "INFO"
	elseif level == PLURIBUS_LOG_LEVEL.WARNING then
		levelName = "WARN"
	elseif level == PLURIBUS_LOG_LEVEL.ERROR then
		levelName = "ERROR"
	end
	
	local line = string.format("|cff00ccff[%s]|r |cff9999ff%s|r |cffcccccc%s|r: %s", PLURIBUS_SUITE_NAME, timestamp, levelName, tostring(message or ""))
	if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
		DEFAULT_CHAT_FRAME:AddMessage(line)
	elseif print then
		print(line)
	end
end

-- Debug wrapper
function PluribusUtils:Debug(message, source)
	self:Log(PLURIBUS_LOG_LEVEL.DEBUG, message, source)
end

-- Info wrapper
function PluribusUtils:Info(message, source)
	self:Log(PLURIBUS_LOG_LEVEL.INFO, message, source)
end

-- Warning wrapper
function PluribusUtils:Warning(message, source)
	self:Log(PLURIBUS_LOG_LEVEL.WARNING, message, source)
end

-- Error wrapper
function PluribusUtils:Error(message, source)
	self:Log(PLURIBUS_LOG_LEVEL.ERROR, message, source)
end

-- Table operations
function PluribusUtils:DeepCopy(obj)
	if type(obj) ~= "table" then return obj end
	
	local result = {}
	for k, v in pairs(obj) do
		result[k] = self:DeepCopy(v)
	end
	return result
end

function PluribusUtils:TableMerge(base, override)
	local result = type(base) == "table" and self:DeepCopy(base) or {}
	if type(override) ~= "table" then
		return result
	end
	for k, v in pairs(override) do
		if type(v) == "table" and type(result[k]) == "table" then
			result[k] = self:TableMerge(result[k], v)
		else
			result[k] = v
		end
	end
	return result
end

-- String operations
function PluribusUtils:Trim(str)
	return str:match("^%s*(.-)%s*$")
end

function PluribusUtils:Split(str, delimiter)
	local result = {}
	for part in str:gmatch("([^" .. delimiter .. "]+)") do
		table.insert(result, part)
	end
	return result
end

-- Validation
function PluribusUtils:IsValid(value)
	return value ~= nil and value ~= ""
end

function PluribusUtils:IsValidTable(tbl)
	return type(tbl) == "table" and #tbl > 0
end

-- Time operations
function PluribusUtils:GetTimeStamp()
	return time()
end

function PluribusUtils:FormatTime(seconds)
	local hours = math.floor(seconds / 3600)
	local minutes = math.floor((seconds % 3600) / 60)
	local secs = seconds % 60
	
	if hours > 0 then
		return string.format("%dh %dm %ds", hours, minutes, secs)
	elseif minutes > 0 then
		return string.format("%dm %ds", minutes, secs)
	else
		return string.format("%ds", secs)
	end
end

-- Number formatting
function PluribusUtils:FormatNumber(num)
	if not num then return "0" end
	
	local formatted = tostring(num)
	local k = tonumber(num) or num
	
	if k >= 1000000 then
		return string.format("%.1fM", k / 1000000)
	elseif k >= 1000 then
		return string.format("%.1fK", k / 1000)
	else
		return formatted
	end
end

-- Gold formatting
function PluribusUtils:FormatGold(copper)
	if not copper or copper == 0 then return "0g" end
	
	local gold = math.floor(copper / 10000)
	local silver = math.floor((copper % 10000) / 100)
	local copper_remainder = copper % 100
	
	local result = ""
	if gold > 0 then
		result = gold .. "g"
	end
	if silver > 0 then
		result = result .. (result ~= "" and " " or "") .. silver .. "s"
	end
	if copper_remainder > 0 then
		result = result .. (result ~= "" and " " or "") .. copper_remainder .. "c"
	end
	
	return result ~= "" and result or "0c"
end

-- Color utilities
function PluribusUtils:GetQualityColor(quality)
	local colors = {
		[0] = "|cff9d9d9d",	-- Poor (grey)
		[1] = "|cffffffff",	-- Common (white)
		[2] = "|cff1eff00",	-- Uncommon (green)
		[3] = "|cff0070dd",	-- Rare (blue)
		[4] = "|cffa335ee",	-- Epic (purple)
		[5] = "|cffff8000",	-- Legendary (orange)
		[6] = "|cffe6cc80",	-- Artifact (tan)
	}
	return colors[quality] or "|cffffffff"
end

function PluribusUtils:GetQualityRGB(quality)
	local rgb = {
		[0] = { 0.62, 0.62, 0.62 },
		[1] = { 0.86, 0.90, 0.95 },
		[2] = { 0.12, 1.00, 0.00 },
		[3] = { 0.00, 0.44, 0.87 },
		[4] = { 0.64, 0.21, 0.93 },
		[5] = { 1.00, 0.50, 0.00 },
		[6] = { 0.90, 0.80, 0.50 },
	}
	local c = rgb[quality] or rgb[1]
	return c[1], c[2], c[3]
end

-- ============================================================================
-- Warcraft Forever 1.60.1 / Modern WoW API Compatibility Wrappers (Taint-Free)
-- ============================================================================

function PluribusUtils:GetItemInfo(item)
	if not item then return nil end
	if C_Item and C_Item.GetItemInfo then
		return C_Item.GetItemInfo(item)
	elseif GetItemInfo then
		return GetItemInfo(item)
	end
	return nil
end

function PluribusUtils:GetItemIcon(item)
	if not item then return "Interface\\Icons\\INV_Misc_QuestionMark" end
	if C_Item and C_Item.GetItemIconByID then
		local ok, icon = pcall(C_Item.GetItemIconByID, item)
		if ok and icon then return icon end
	end
	if GetItemIcon then
		local ok, icon = pcall(GetItemIcon, item)
		if ok and icon then return icon end
	end
	local _, _, _, _, _, _, _, _, _, tex = self:GetItemInfo(item)
	return tex or "Interface\\Icons\\INV_Misc_QuestionMark"
end

function PluribusUtils:SetTooltipItem(tooltip, itemID, itemLink)
	if not tooltip then return false end
	if itemLink and tooltip.SetHyperlink then
		local ok = pcall(tooltip.SetHyperlink, tooltip, itemLink)
		if ok then return true end
	end
	local id = tonumber(itemID)
	if id and id > 0 then
		if tooltip.SetItemByID then
			local ok = pcall(tooltip.SetItemByID, tooltip, id)
			if ok then return true end
		end
		if tooltip.SetHyperlink then
			local ok = pcall(tooltip.SetHyperlink, tooltip, "item:" .. tostring(id))
			if ok then return true end
		end
	end
	return false
end

function PluribusUtils:GetItemCount(item, includeBank, includeUses, includeReagentBank)
	if not item then return 0 end
	if C_Item and C_Item.GetItemCount then
		return C_Item.GetItemCount(item, includeBank, includeUses, includeReagentBank) or 0
	elseif GetItemCount then
		return GetItemCount(item, includeBank, includeUses, includeReagentBank) or 0
	end
	return 0
end

function PluribusUtils:GetItemStats(itemLink)
	if not itemLink then return {} end
	if C_Item and C_Item.GetItemStats then
		return C_Item.GetItemStats(itemLink) or {}
	elseif GetItemStats then
		return GetItemStats(itemLink) or {}
	end
	return {}
end

function PluribusUtils:GetItemIDFromHyperlink(link)
	if not link then return nil end
	if type(link) == "number" then return link end
	if GetItemInfoFromHyperlink then
		local ok, id = pcall(GetItemInfoFromHyperlink, link)
		if ok and tonumber(id) then
			return tonumber(id)
		end
	end
	if type(link) == "string" then
		local id = link:match("item:(%d+)")
		if id then return tonumber(id) end
		if tonumber(link) then return tonumber(link) end
	end
	return nil
end

function PluribusUtils:IsSecret(val)
	if val == nil then return false end
	if issecretvalue ~= nil and issecretvalue(val) then return true end
	if canaccessvalue ~= nil and not canaccessvalue(val) then return true end
	return false
end

function PluribusUtils:SafeNumber(val, default)
	if val == nil or self:IsSecret(val) or type(val) ~= "number" then
		return default
	end
	return val
end

function PluribusUtils:SafeString(val, default)
	if val == nil or self:IsSecret(val) or type(val) ~= "string" then
		return default
	end
	return val
end

-- Returns: rawHp, rawMaxHp, pctFractionOrNil, isSecret
-- rawHp/rawMaxHp can still be passed directly to C-side StatusBar:SetMinMaxValues/SetValue even when secret!
function PluribusUtils:SafeUnitHealth(unit)
	if not unit then return 1, 1, 1.0, false end
	local rawHp = UnitHealth and UnitHealth(unit) or nil
	local rawMax = UnitHealthMax and UnitHealthMax(unit) or nil
	if self:IsSecret(rawHp) or self:IsSecret(rawMax) then
		local pctF = nil
		if UnitHealthPercent then
			local ok, p = pcall(UnitHealthPercent, unit)
			if ok and not self:IsSecret(p) and type(p) == "number" then
				pctF = (p > 1) and (p / 100) or p
				pctF = math.max(0, math.min(1, pctF))
			end
		end
		return rawHp, rawMax, pctF, true
	end
	local hp = (type(rawHp) == "number") and rawHp or 1
	local maxHp = 1
	local okCalc, pctF = pcall(function()
		local m = (type(rawMax) == "number" and rawMax > 0) and rawMax or 1
		maxHp = m
		return math.max(0, math.min(1, hp / m))
	end)
	if not okCalc then
		return rawHp, rawMax, nil, true
	end
	return hp, maxHp, pctF, false
end

-- Returns: rawPower, rawMaxPower, pctFractionOrNil, isSecret
function PluribusUtils:SafeUnitPower(unit, powerType)
	if not unit then return 0, 1, 0, false end
	local pType = self:SafeNumber(powerType, nil)
	if pType == nil and UnitPowerType then
		local pt = UnitPowerType(unit)
		pType = self:SafeNumber(pt, 0)
	end
	pType = pType or 0
	local rawCur = (UnitPower and UnitPower(unit, pType)) or (UnitMana and UnitMana(unit)) or nil
	local rawMax = (UnitPowerMax and UnitPowerMax(unit, pType)) or (UnitManaMax and UnitManaMax(unit)) or nil
	if self:IsSecret(rawCur) or self:IsSecret(rawMax) then
		return rawCur, rawMax, nil, true
	end
	local curP = (type(rawCur) == "number") and rawCur or 0
	local maxP = 1
	local okCalc, pctF = pcall(function()
		local m = (type(rawMax) == "number" and rawMax > 0) and rawMax or 1
		maxP = m
		return math.max(0, math.min(1, curP / m))
	end)
	if not okCalc then
		return rawCur, rawMax, nil, true
	end
	return curP, maxP, pctF, false
end

local function IsLegacyRankAura(a2, a3, a4)
	if type(a2) ~= "string" then return false end
	if a2:find("\\", 1, true) or a2:find("/", 1, true) then return false end
	if type(a3) == "number" then return true end
	if type(a3) == "string" and (a3:find("\\", 1, true) or a3:find("/", 1, true)) then return true end
	if a2 == "" and type(a4) == "number" then return true end
	local low = a2:lower()
	if low:find("rank", 1, true) or low:find("rang", 1, true) then return true end
	return false
end

local function SanitizeAuraTuple(utils, name, icon, count, dispelName, duration, expirationTime, sourceUnit, isStealable, nameplateShowPersonal, spellId, canApplyAura, isBossAura, isFromPlayer, nameplateShowAll)
	if name == nil then return nil end
	local sName = utils:SafeString(name, nil)
	local sIcon = utils:IsSecret(icon) and nil or icon
	local sCount = utils:SafeNumber(count, 0)
	local sDispel = utils:SafeString(dispelName, nil)
	local sDur = utils:SafeNumber(duration, 0)
	local sExp = utils:SafeNumber(expirationTime, 0)
	local sSrc = utils:SafeString(sourceUnit, nil)
	local sSteal = (not utils:IsSecret(isStealable)) and isStealable or false
	local sSpell = utils:SafeNumber(spellId, nil)
	return sName, sIcon, sCount, sDispel, sDur, sExp, sSrc, sSteal, nameplateShowPersonal, sSpell, canApplyAura, isBossAura, isFromPlayer, nameplateShowAll
end

local function NormalizeAuraTuple(utils, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15)
	if a1 == nil then return nil end
	if IsLegacyRankAura(a2, a3, a4) then
		return SanitizeAuraTuple(utils, a1, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15)
	end
	return SanitizeAuraTuple(utils, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14)
end

local _probedAuraDataFn = nil
local _probedUnitAuraFn = nil
local _probedUnitDebuffFn = nil
local _probedUnitBuffFn = nil

function PluribusUtils:GetUnitAura(unit, index, filter)
	if not unit or not index then return nil end
	local cUnitAuras = C_UnitAuras
	if cUnitAuras and cUnitAuras.GetAuraDataByIndex then
		local fn = cUnitAuras.GetAuraDataByIndex
		local aura
		if _probedAuraDataFn == fn then
			aura = fn(unit, index, filter)
		else
			local ok, res = pcall(fn, unit, index, filter)
			if not ok then return nil end
			_probedAuraDataFn = fn
			aura = res
		end
		if aura then
			return SanitizeAuraTuple(self, aura.name, aura.icon, aura.applications, aura.dispelName, aura.duration, aura.expirationTime, aura.sourceUnit, aura.isStealable, aura.nameplateShowPersonal, aura.spellId, aura.canApplyAura, aura.isBossAura, aura.isFromPlayerOrPlayerPet, aura.nameplateShowAll)
		end
		return nil
	end
	local unitAuraFn = UnitAura
	if unitAuraFn then
		if _probedUnitAuraFn == unitAuraFn then
			local a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15 = unitAuraFn(unit, index, filter)
			if a1 ~= nil then return NormalizeAuraTuple(self, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15) end
			return nil
		end
		local ok, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15 = pcall(unitAuraFn, unit, index, filter)
		if ok then
			_probedUnitAuraFn = unitAuraFn
			if a1 ~= nil then return NormalizeAuraTuple(self, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15) end
		end
		return nil
	end
	local unitDebuffFn = UnitDebuff
	if filter == "HARMFUL" and unitDebuffFn then
		if _probedUnitDebuffFn == unitDebuffFn then
			local a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15 = unitDebuffFn(unit, index)
			if a1 ~= nil then return NormalizeAuraTuple(self, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15) end
			return nil
		end
		local ok, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15 = pcall(unitDebuffFn, unit, index)
		if ok then
			_probedUnitDebuffFn = unitDebuffFn
			if a1 ~= nil then return NormalizeAuraTuple(self, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15) end
		end
		return nil
	end
	local unitBuffFn = UnitBuff
	if unitBuffFn then
		if _probedUnitBuffFn == unitBuffFn then
			local a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15 = unitBuffFn(unit, index)
			if a1 ~= nil then return NormalizeAuraTuple(self, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15) end
			return nil
		end
		local ok, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15 = pcall(unitBuffFn, unit, index)
		if ok then
			_probedUnitBuffFn = unitBuffFn
			if a1 ~= nil then return NormalizeAuraTuple(self, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15) end
		end
		return nil
	end
	return nil
end

function PluribusUtils:GetSpellCooldown(spell)
	if not spell then return 0, 0, 1 end
	if C_Spell and C_Spell.GetSpellCooldown then
		local ok, cd = pcall(C_Spell.GetSpellCooldown, spell)
		if ok and cd then
			local st = self:SafeNumber(cd.startTime, 0)
			local dur = self:SafeNumber(cd.duration, 0)
			local en = (not self:IsSecret(cd.isEnabled) and cd.isEnabled) and 1 or 0
			return st, dur, en
		end
		return 0, 0, 1
	elseif GetSpellCooldown then
		local ok, st, dur, en = pcall(GetSpellCooldown, spell)
		if ok then
			return self:SafeNumber(st, 0), self:SafeNumber(dur, 0), self:SafeNumber(en, 1)
		end
	end
	return 0, 0, 1
end

function PluribusUtils:GetQuestLogCount()
	if C_QuestLog and C_QuestLog.GetNumQuestLogEntries then
		local ok, count = pcall(C_QuestLog.GetNumQuestLogEntries)
		if ok and type(count) == "number" then return count end
	elseif GetNumQuestLogEntries then
		local ok, count = pcall(GetNumQuestLogEntries)
		if ok and type(count) == "number" then return count end
	end
	return 0
end

function PluribusUtils:GetQuestLogEntry(index)
	if C_QuestLog and C_QuestLog.GetInfo then
		local ok, info = pcall(C_QuestLog.GetInfo, index)
		if ok and type(info) == "table" then
			return info.title, info.level or 0, info.isHeader, info.questID, info.isComplete
		end
		return nil
	elseif GetQuestLogTitle then
		local ok, title, level, _, isHeader, _, isComplete, _, questID = pcall(GetQuestLogTitle, index)
		if ok then
			return title, level or 0, isHeader, questID, isComplete
		end
	end
	return nil
end

function PluribusUtils:GetQuestTitleByID(questID)
	if not questID then return nil end
	if C_QuestLog and C_QuestLog.GetTitleForQuestID then
		local ok, title = pcall(C_QuestLog.GetTitleForQuestID, questID)
		if ok and title and title ~= "" then return title end
	end
	local count = self:GetQuestLogCount()
	for i = 1, count do
		local title, _, isHeader, qid = self:GetQuestLogEntry(i)
		if not isHeader and qid == questID and title then
			return title
		end
	end
	return nil
end

function PluribusUtils:GetQuestObjectives(questID)
	if not questID then return {} end
	if C_QuestLog and C_QuestLog.GetQuestObjectives then
		local ok, objs = pcall(C_QuestLog.GetQuestObjectives, questID)
		if ok and type(objs) == "table" then
			return objs
		end
	end
	return {}
end

function PluribusUtils:GetUnitMapPosition(unit)
	unit = unit or "player"
	if C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition then
		local okMap, mapID = pcall(C_Map.GetBestMapForUnit, unit)
		if okMap and mapID then
			local okPos, pos = pcall(C_Map.GetPlayerMapPosition, mapID, unit)
			if okPos and pos and pos.GetXY then
				local x, y = pos:GetXY()
				if x and y then
					return x, y, mapID
				end
			end
		end
	end
	if GetPlayerMapPosition then
		local ok, x, y = pcall(GetPlayerMapPosition, unit)
		if ok and x and y then
			return x, y, nil
		end
	end
	return 0, 0, nil
end

function PluribusUtils:GetMerchantItemInfo(index)
	if not index then return nil end
	if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
		local ok, info = pcall(C_MerchantFrame.GetItemInfo, index)
		if ok and type(info) == "table" then
			return info.name, info.texture, info.price or 0, info.stackCount or 1, info.numAvailable or -1, info.isUsable
		end
	end
	if GetMerchantItemInfo then
		local ok, name, tex, price, qty, numAvail, isUsable = pcall(GetMerchantItemInfo, index)
		if ok then
			return name, tex, price or 0, qty or 1, numAvail or -1, isUsable
		end
	end
	return nil
end

function PluribusUtils:GetSpellName(spell)
	if spell == nil or self:IsSecret(spell) then return nil end
	if C_Spell and C_Spell.GetSpellName then
		local ok, n = pcall(C_Spell.GetSpellName, spell)
		if ok then
			local s = self:SafeString(n, nil)
			if s and s ~= "" then return s end
		end
	end
	if C_Spell and C_Spell.GetSpellInfo then
		local ok, info = pcall(C_Spell.GetSpellInfo, spell)
		if ok and type(info) == "table" then
			local s = self:SafeString(info.name, nil)
			if s and s ~= "" then return s end
		end
	end
	if GetSpellInfo then
		local ok, n = pcall(GetSpellInfo, spell)
		if ok then
			local s = self:SafeString(n, nil)
			if s and s ~= "" then return s end
		end
	end
	return nil
end

function PluribusUtils:Print(message, tag)
	local prefix = tag and ("|cff00ccff[Pluribus:" .. tostring(tag) .. "]|r ") or "|cff00ccff[Pluribus]|r "
	local line = prefix .. tostring(message or "")
	if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
		DEFAULT_CHAT_FRAME:AddMessage(line)
	elseif print then
		print(line)
	end
end

function PluribusUtils:TableSize(tbl)
	if type(tbl) ~= "table" then return 0 end
	local n = 0
	for _ in pairs(tbl) do n = n + 1 end
	return n
end

-- Shared bootstrap fallback retry helper for sub-addons (avoids duplicating retry OnUpdate loops)
function PluribusUtils:ScheduleFallbackRetries(frame, initFn, isInitializedFn)
	if type(initFn) ~= "function" then return end
	local function isDone()
		return type(isInitializedFn) == "function" and isInitializedFn() == true
	end
	if isDone() then return end
	if frame and frame._plbRetryScheduled then return end

	local inCombat = InCombatLockdown and InCombatLockdown()
	if _G.PluribusCore and _G.PluribusCore.After then
		if frame then frame._plbRetryScheduled = true end
		_G.PluribusCore:After(0.5, function()
			if not isDone() then initFn() end
			if isDone() and frame and frame.UnregisterAllEvents then
				frame:UnregisterAllEvents()
			end
		end)
		_G.PluribusCore:After(2.0, function()
			if not isDone() then initFn() end
			if isDone() and frame and frame.UnregisterAllEvents then
				frame:UnregisterAllEvents()
			end
		end)
	elseif frame and frame.SetScript then
		-- Never mutate OnUpdate script via SetScript while in combat lockdown (prevents protected/secure taint)
		if inCombat then
			return
		end
		frame._plbRetryScheduled = true
		local retryElapsed = 0
		frame:SetScript("OnUpdate", function(selfFrame, elapsed)
			retryElapsed = retryElapsed + (elapsed or 0)
			if isDone() or retryElapsed >= 2.5 then
				if not isDone() then initFn() end
				if not (InCombatLockdown and InCombatLockdown()) then
					selfFrame:SetScript("OnUpdate", nil)
				end
				if isDone() and selfFrame.UnregisterAllEvents then
					selfFrame:UnregisterAllEvents()
				end
			elseif retryElapsed >= 0.5 then
				initFn()
				if isDone() then
					if not (InCombatLockdown and InCombatLockdown()) then
						selfFrame:SetScript("OnUpdate", nil)
					end
					if selfFrame.UnregisterAllEvents then
						selfFrame:UnregisterAllEvents()
					end
				end
			end
		end)
	end
end

return PluribusUtils
