-- ============================================================================
-- Pluribus Wayfinder — Journey, SkillUp, Adventure, GearQuest & Harvest Paths
-- Original clean-room implementation for the Pluribus Suite (GPLv3 License).
-- Strict Lua 5.1 / WoW Classic 1.12–1.15 & Warcraft Forever 1.60.1 (zero CLEU, 100% Blizzard-taint-free).
-- ============================================================================

PluribusHiveForever = {
	initialized = false,
	window = nil,
	trackerFrame = nil,
	toastFrame = nil,
	activeTab = "shortestpath", -- shortestpath | skillup | adventure | gearquest | gathering
	serviceFilter = "ALL",
	skillProf = "Alchemy",
	advMode = "zones",          -- zones | class
	advOnlyMyLevel = true,
	gqSlot = "ALL",
	gqRole = "AUTO",
	gqLevelCap = 60,
	gatherProf = "Herbalism",
	gatherSession = {
		startedAt = 0,
		nodes = 0,
		items = 0,
		copperEst = 0,
		byItem = {},
	},
	lastDockAlert = {},
	worldMapHooked = false,
	config = {
		showTracker = true,
		trackerLocked = false,
		trackerCollapsed = false,
		trackerPoint = { "TOPRIGHT", -22, -230 },
		worldMapShiftClick = true,
		dockArrivalAlert = true,
		calmMapMode = false,
		gearQuestToasts = true,
		gearQuestTooltips = true,
		huntedItems = {},       -- [itemID] = { id, name, slot, source, zone, x, y, reqLv }
		pinnedChapter = nil,    -- { zone, title, hub, x, y }
		pinnedSkillProf = nil,  -- e.g. "Alchemy"
	},
}
_G.PluribusHiveForever = PluribusHiveForever

-- ============================================================================
-- Persistence & Helpers
-- ============================================================================
function PluribusHiveForever:SaveConfig()
	if PluribusStorageManager and PluribusStorageManager.SetAddonSetting then
		PluribusStorageManager:SetAddonSetting("PluribusForever", "config", self.config)
	end
end

function PluribusHiveForever:LoadConfig()
	if PluribusStorageManager and PluribusStorageManager.GetAddonSetting then
		local saved = PluribusStorageManager:GetAddonSetting("PluribusForever", "config")
		if type(saved) == "table" then
			for k, v in pairs(saved) do
				self.config[k] = v
			end
		end
	end
	if type(self.config.huntedItems) ~= "table" then self.config.huntedItems = {} end
	if type(self.config.trackerPoint) ~= "table" then self.config.trackerPoint = { "TOPRIGHT", -22, -230 } end
end

local function FormatGold(copper)
	copper = math.floor(tonumber(copper) or 0)
	if copper <= 0 then return "|cff64748b—|r" end
	local g = math.floor(copper / 10000)
	local s = math.floor((copper % 10000) / 100)
	local c = copper % 100
	if g > 0 then
		return string.format("|cffffd700%dg|r |cffcbd5e1%ds|r", g, s)
	elseif s > 0 then
		return string.format("|cffcbd5e1%ds|r |cffd97706%dc|r", s, c)
	end
	return string.format("|cffd97706%dc|r", c)
end

local function FormatTimeMMSS(sec)
	sec = math.max(0, math.floor(tonumber(sec) or 0))
	local m = math.floor(sec / 60)
	local s = sec % 60
	if m > 0 then return string.format("%dm %02ds", m, s) end
	return string.format("%ds", s)
end

function PluribusHiveForever:GetPlayerFaction()
	if UnitFactionGroup then
		local f = UnitFactionGroup("player")
		if f == "Alliance" or f == "Horde" then return f end
	end
	return "Alliance"
end

function PluribusHiveForever:GetPlayerClass()
	if UnitClass then
		local _, c = UnitClass("player")
		if c then return c end
	end
	return "WARRIOR"
end

function PluribusHiveForever:GetPlayerLevel()
	return (UnitLevel and UnitLevel("player")) or 60
end

function PluribusHiveForever:GetAutoRole()
	local cls = self:GetPlayerClass()
	if cls == "WARRIOR" or cls == "ROGUE" then return "MELEE"
	elseif cls == "HUNTER" then return "HUNTER"
	elseif cls == "MAGE" or cls == "WARLOCK" then return "CASTER"
	elseif cls == "PRIEST" or cls == "PALADIN" or cls == "SHAMAN" or cls == "DRUID" then return "HEALER"
	end
	return "MELEE"
end

function PluribusHiveForever:GetMarketUnitPrice(itemID)
	itemID = tonumber(itemID)
	if not itemID then return 0 end
	if _G.PluribusMarket and _G.PluribusMarket.API and _G.PluribusMarket.API.GetMarketPrice then
		local p = tonumber(_G.PluribusMarket.API.GetMarketPrice(itemID)) or 0
		if p > 0 then return p end
	end
	if _G.PluribusHiveAuction and _G.PluribusHiveAuction.GetMarketPrice then
		local p = tonumber(_G.PluribusHiveAuction:GetMarketPrice(itemID)) or 0
		if p > 0 then return p end
	end
	return 0
end

function PluribusHiveForever:GetPlayerZoneAndCoords()
	local zone = (GetRealZoneText and GetRealZoneText()) or (GetZoneText and GetZoneText()) or "Elwynn Forest"
	if _G.PluribusHivePathfinder and _G.PluribusHivePathfinder.CanonicalZone then
		zone = _G.PluribusHivePathfinder:CanonicalZone(zone) or zone
	end
	local x, y = 50, 50
	if C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition then
		local mapID = C_Map.GetBestMapForUnit("player")
		if mapID then
			local pos = C_Map.GetPlayerMapPosition(mapID, "player")
			if pos and pos.GetXY then
				local px, py = pos:GetXY()
				if px and py and (px > 0 or py > 0) then
					x, y = px * 100, py * 100
				end
			end
		end
	elseif GetPlayerMapPosition then
		local px, py = GetPlayerMapPosition("player")
		if px and py and (px > 0 or py > 0) then
			x, y = px * 100, py * 100
		end
	end
	return zone, x, y
end

-- ============================================================================
-- 1. SHORTEST PATH FOREVER: JOURNEY PLANNER, WORLDMAP HOOK, SERVICES & TRANSIT
-- ============================================================================
function PluribusHiveForever:PlanJourneyTo(zone, x, y, label)
	if not zone or zone == "" then return false end
	x = tonumber(x) or 50
	y = tonumber(y) or 50
	label = label or zone

	local okRouted = false
	-- Route through PluribusNavigationUI:SetWaypoint so Pathfinder, Compass HUD, World Map pin & Minimap trail ALL activate!
	if _G.PluribusNavigationUI and _G.PluribusNavigationUI.SetWaypoint then
		local ok = pcall(_G.PluribusNavigationUI.SetWaypoint, _G.PluribusNavigationUI, label, zone, x, y, nil, { fromForeverTracker = true })
		if ok then okRouted = true end
	elseif _G.PluribusHivePathfinder and _G.PluribusHivePathfinder.SetRouteTo then
		local curZone, px, py = self:GetPlayerZoneAndCoords()
		local ok, route = pcall(_G.PluribusHivePathfinder.SetRouteTo, _G.PluribusHivePathfinder, curZone, px, py, zone, x, y, label)
		if ok and route then okRouted = true end
	end
	if _G.PluribusNavigationUI and _G.PluribusNavigationUI.RefreshWorldMapPins then
		_G.PluribusNavigationUI:RefreshWorldMapPins()
	end
	if _G.PluribusUtils and _G.PluribusUtils.Info then
		_G.PluribusUtils:Info(string.format("Pathfinder Route geplant: %s (%s %.1f, %.1f)", tostring(label), tostring(zone), x, y), "Forever")
	end
	self.config.showTracker = true
	self:SaveConfig()
	self:UpdateTracker()
	return okRouted
end

function PluribusHiveForever:ClearJourney()
	if _G.PluribusNavigationUI and _G.PluribusNavigationUI.ClearWaypoint then
		_G.PluribusNavigationUI:ClearWaypoint()
	elseif _G.PluribusHivePathfinder and _G.PluribusHivePathfinder.ClearRoute then
		_G.PluribusHivePathfinder:ClearRoute()
	end
	self:UpdateTracker()
end

function PluribusHiveForever:GetNearbyServices(kindFilter)
	local data = _G.PluribusHiveForeverData
	if not data or not data.SERVICES then return {} end
	local myFaction = self:GetPlayerFaction()
	local myZone, myX, myY = self:GetPlayerZoneAndCoords()
	local results = {}

	for _, svc in ipairs(data.SERVICES) do
		local factionOk = (svc.faction == "Neutral" or svc.faction == myFaction)
		local kindOk = (not kindFilter or kindFilter == "ALL" or svc.kind == kindFilter)
		if factionOk and kindOk then
			local sameZone = (svc.zone == myZone)
			local dx = (svc.x or 50) - myX
			local dy = (svc.y or 50) - myY
			local distScore = sameZone and math.sqrt(dx * dx + dy * dy) or (200 + math.sqrt(dx * dx + dy * dy))
			local estSec = sameZone and math.max(5, math.floor(distScore * 3.2)) or math.max(90, math.floor(distScore * 1.4))
			table.insert(results, {
				kind = svc.kind,
				faction = svc.faction,
				name = svc.name,
				zone = svc.zone,
				x = svc.x,
				y = svc.y,
				sameZone = sameZone,
				distScore = distScore,
				estSec = estSec,
			})
		end
	end

	table.sort(results, function(a, b)
		if a.sameZone ~= b.sameZone then return a.sameZone end
		if math.abs(a.distScore - b.distScore) > 0.01 then return a.distScore < b.distScore end
		return a.name < b.name
	end)
	return results
end

function PluribusHiveForever:GetLiveTransitSchedule()
	local pf = _G.PluribusHivePathfinder
	if not pf or not pf.SHIP_ROUTES then return {} end
	local myFaction = self:GetPlayerFaction():upper()
	local now = time()
	local out = {}

	for id, r in pairs(pf.SHIP_ROUTES) do
		if r.faction == "NEUTRAL" or r.faction == myFaction then
			local waitSec, sailSec, synced = nil, nil, false
			if pf.GetShipTiming then
				local a, b, c = pf:GetShipTiming(id, now)
				if type(a) == "table" then
					waitSec = tonumber(a.waitSec)
					sailSec = tonumber(a.sailSec)
					synced = a.synced == true
				else
					waitSec = tonumber(a)
					sailSec = tonumber(b)
					synced = c == true
				end
			end
			waitSec = waitSec or ((r.cycleSec or 240) - (now % (r.cycleSec or 240)))
			table.insert(out, {
				id = id,
				kind = r.kind or "boat",
				fromLabel = r.fromLabel or id,
				toLabel = r.toLabel or "",
				sailSec = sailSec or r.sailSec or 65,
				cycleSec = r.cycleSec or 240,
				waitSec = math.max(0, math.floor(waitSec)),
				synced = synced,
			})
		end
	end
	table.sort(out, function(a, b) return a.waitSec < b.waitSec end)
	return out
end

function PluribusHiveForever:CheckDockAlerts()
	if not self.config.dockArrivalAlert then return end
	local sched = self:GetLiveTransitSchedule()
	local now = GetTime and GetTime() or 0
	for _, s in ipairs(sched) do
		if s.synced and s.waitSec > 0 and s.waitSec <= 12 then
			local last = self.lastDockAlert[s.id] or 0
			if (now - last) >= 45 then
				self.lastDockAlert[s.id] = now
				if PlaySound then pcall(PlaySound, 8959) end
				if _G.PluribusUIFramework and _G.PluribusUIFramework.ShowNotification then
					local kindTxt = s.kind == "zeppelin" and "Zeppelin" or "Schiff"
					_G.PluribusUIFramework:ShowNotification(string.format("%s %s <-> %s legt in %ds ab!", kindTxt, s.fromLabel, s.toLabel, s.waitSec), 3.5)
				end
			end
		end
	end
end

function PluribusHiveForever:HookWorldMapShiftClick()
	-- World Map clicks are unified cleanly in PluribusNavigationUI (Alt+Click = private Pathfinder waypoint,
	-- Alt+Shift+Click = persistent Pluribus Pin + Pathfinder; Ctrl+Click remains untouched for Blizzard's native group pin).
	if _G.PluribusNavigationUI and _G.PluribusNavigationUI.AttachToWorldMap then
		_G.PluribusNavigationUI:AttachToWorldMap()
	end
	self.worldMapHooked = true
end

-- ============================================================================
-- 2. SKILLUP FOREVER: 1-300 OPTIMIZER, SKILL-UP CHANCE & SHOPPING SYNC
-- ============================================================================
local PROF_ALIASES = {
	["alchemy"] = "Alchemy", ["alchemie"] = "Alchemy",
	["blacksmithing"] = "Blacksmithing", ["schmiedekunst"] = "Blacksmithing",
	["enchanting"] = "Enchanting", ["verzauberkunst"] = "Enchanting",
	["engineering"] = "Engineering", ["ingenieurskunst"] = "Engineering",
	["leatherworking"] = "Leatherworking", ["lederverarbeitung"] = "Leatherworking",
	["tailoring"] = "Tailoring", ["schneiderei"] = "Tailoring",
	["cooking"] = "Cooking", ["kochkunst"] = "Cooking",
	["first aid"] = "First Aid", ["erste hilfe"] = "First Aid",
	["herbalism"] = "Herbalism", ["kräuterkunde"] = "Herbalism",
	["mining"] = "Mining", ["bergbau"] = "Mining",
	["fishing"] = "Fishing", ["angeln"] = "Fishing",
}

function PluribusHiveForever:GetPlayerSkillRank(profKey)
	local target = tostring(profKey or "")
	if GetNumSkillLines and GetSkillLineInfo then
		local n = GetNumSkillLines() or 0
		for i = 1, n do
			local name, isHeader, _, rank, _, _, maxRank = GetSkillLineInfo(i)
			if name and not isHeader then
				local canon = PROF_ALIASES[name:lower()]
				if canon == target then
					return tonumber(rank) or 0, tonumber(maxRank) or 300
				end
			end
		end
	end
	return 0, 300
end

-- Authentic Classic WoW skill-up chance formula
function PluribusHiveForever:GetSkillUpChance(curSkill, orange, yellow, green, gray)
	curSkill = tonumber(curSkill) or 1
	if curSkill < (orange or 1) then return 0, "locked", "|cff94a3b8" end
	if curSkill < (yellow or orange) then return 100, "orange", "|cfff97316" end
	if curSkill >= (gray or 300) then return 0, "gray", "|cff64748b" end
	local pct = math.floor(((gray - curSkill) / math.max(1, gray - yellow)) * 100 + 0.5)
	pct = math.max(5, math.min(99, pct))
	if curSkill < (green or gray) then
		return pct, "yellow", "|cfffbbf24"
	end
	return pct, "green", "|cff4ade80"
end

function PluribusHiveForever:EstimateStepCost(step)
	local perCraft = 0
	for _, m in ipairs(step.mats or {}) do
		local unitP = self:GetMarketUnitPrice(m.id)
		perCraft = perCraft + unitP * (m.qty or 1)
	end
	local total = perCraft * (step.crafts or 1)
	return perCraft, total
end

function PluribusHiveForever:SyncSkillStepToShopping(profKey, step)
	if not step or not step.mats then return 0 end
	local added = 0
	local listName = "SkillUp: " .. tostring(profKey or "Beruf")
	if _G.PluribusMarket and _G.PluribusMarket.AddTermToActiveShoppingList then
		for _, m in ipairs(step.mats) do
			local needQty = (m.qty or 1) * (step.crafts or 1)
			pcall(_G.PluribusMarket.AddTermToActiveShoppingList, _G.PluribusMarket, m.name, m.id, needQty)
			added = added + 1
		end
	end
	if _G.PluribusMarket and _G.PluribusMarket.ToggleItemInTodo then
		for _, m in ipairs(step.mats) do
			local needQty = (m.qty or 1) * (step.crafts or 1)
			pcall(_G.PluribusMarket.ToggleItemInTodo, _G.PluribusMarket, m.id, needQty)
		end
	end
	if _G.PluribusUIFramework and _G.PluribusUIFramework.ShowNotification then
		_G.PluribusUIFramework:ShowNotification(string.format("%s (%d Zutaten) in Einkaufsliste & To-Do gespeichert!", step.recipe, added), 3.0)
	end
	return added
end

-- ============================================================================
-- 3. ADVENTURE GUIDE FOREVER: LIVE QUEST CHAPTER COMPLETION
-- ============================================================================
function PluribusHiveForever:IsQuestCompleted(questID)
	questID = tonumber(questID)
	if not questID then return false end
	if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then
		local ok, done = pcall(C_QuestLog.IsQuestFlaggedCompleted, questID)
		if ok then return done == true end
	end
	if IsQuestFlaggedCompleted then
		local ok, done = pcall(IsQuestFlaggedCompleted, questID)
		if ok then return done == true end
	end
	return false
end

function PluribusHiveForever:GetChapterProgress(questIDs)
	local done, total = 0, #(questIDs or {})
	for _, qid in ipairs(questIDs or {}) do
		if self:IsQuestCompleted(qid) then done = done + 1 end
	end
	return done, total
end

function PluribusHiveForever:PinAdventureChapter(zoneName, chapter, zx, zy)
	self.config.pinnedChapter = {
		zone = zoneName,
		title = chapter.title,
		hub = chapter.hub or zoneName,
		x = zx or 50,
		y = zy or 50,
		questIDs = chapter.questIDs,
	}
	self.config.showTracker = true
	self:SaveConfig()
	self:UpdateTracker()
end

-- ============================================================================
-- 4. GEARQUEST FOREVER: 0-100 SCORE, TOP 3 SLOT UPGRADES, HUNT TRACKER & TOAST
-- ============================================================================
function PluribusHiveForever:GetCharacterGearQuestScore()
	local totalScore, slotsCounted = 0, 0
	local myLv = math.max(1, self:GetPlayerLevel())
	local targetIlvl = math.max(10, myLv + 6)
	local slots = { 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16 }

	for _, slotID in ipairs(slots) do
		local link = GetInventoryItemLink and GetInventoryItemLink("player", slotID)
		if link and GetItemInfo then
			local _, _, quality, ilvl = GetItemInfo(link)
			ilvl = tonumber(ilvl) or 1
			quality = tonumber(quality) or 1
			local qualBonus = (quality == 5 and 22) or (quality == 4 and 15) or (quality == 3 and 8) or (quality == 2 and 2) or -10
			local raw = math.min(100, math.max(5, math.floor((ilvl / targetIlvl) * 85 + qualBonus)))
			totalScore = totalScore + raw
			slotsCounted = slotsCounted + 1
		end
	end
	if slotsCounted == 0 then return 0, 0 end
	return math.floor(totalScore / slotsCounted + 0.5), slotsCounted
end

function PluribusHiveForever:GetTopUpgrades(slotFilter, roleFilter, maxLevel)
	local data = _G.PluribusHiveForeverData
	if not data or not data.GEARQUEST_ITEMS then return {} end
	local role = (roleFilter and roleFilter ~= "AUTO") and roleFilter or self:GetAutoRole()
	local lvCap = tonumber(maxLevel) or 60
	local out = {}

	for _, it in ipairs(data.GEARQUEST_ITEMS) do
		local slotOk = (not slotFilter or slotFilter == "ALL" or it.slot == slotFilter)
		local lvOk = (it.reqLv or 1) <= (lvCap + 4)
		local roleOk = false
		for _, r in ipairs(it.roles or {}) do
			if r == role then roleOk = true; break end
		end
		if slotOk and lvOk and roleOk then
			table.insert(out, it)
		end
	end

	table.sort(out, function(a, b)
		if (a.reqLv or 0) ~= (b.reqLv or 0) then return (a.reqLv or 0) > (b.reqLv or 0) end
		return (a.name or "") < (b.name or "")
	end)
	return out
end

function PluribusHiveForever:IsItemHunted(itemID)
	return self.config.huntedItems and self.config.huntedItems[tonumber(itemID)] ~= nil
end

function PluribusHiveForever:ToggleHunt(entry)
	if not entry or not entry.id then return false end
	local id = tonumber(entry.id)
	self.config.huntedItems = self.config.huntedItems or {}
	local added
	if self.config.huntedItems[id] then
		self.config.huntedItems[id] = nil
		added = false
	else
		self.config.huntedItems[id] = {
			id = id,
			name = entry.name,
			slot = entry.slot,
			source = entry.source,
			zone = entry.zone,
			x = entry.x,
			y = entry.y,
			reqLv = entry.reqLv,
		}
		added = true
		self.config.showTracker = true
	end
	self:SaveConfig()
	self:UpdateTracker()
	return added
end

function PluribusHiveForever:ShowGearQuestToast(itemName, sourceText)
	if not self.config.gearQuestToasts then return end
	local UI = _G.PluribusUIFramework
	if not UI then return end

	if not self.toastFrame then
		local t = CreateFrame("Frame", "PluribusGearQuestToast", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
		t:SetSize(330, 62)
		t:SetPoint("TOP", UIParent, "TOP", 0, -120)
		t:SetFrameStrata("DIALOG")
		UI:ApplyBackdrop(t, 0.06, 0.09, 0.14, 0.97, 0.98, 0.78, 0.18, 0.98)

		local title = UI:CreateLabel(t, "|cfffbbf24GEARQUEST JAGD ERFOLGREICH!|r", 1, 1, 1, "GameFontNormal")
		title:SetPoint("TOP", t, "TOP", 0, -10)
		local body = UI:CreateLabel(t, "", 1, 1, 1, "GameFontHighlight")
		body:SetPoint("TOP", title, "BOTTOM", 0, -4)
		local sub = UI:CreateLabel(t, "", 0.68, 0.80, 0.92, "GameFontHighlightSmall")
		sub:SetPoint("BOTTOM", t, "BOTTOM", 0, 8)

		t.body = body
		t.sub = sub
		if UI.MakeResizable then
			UI:MakeResizable(t, {
				storageKey = "PluribusGearQuestToast",
				minWidth = 260,
				minHeight = 56,
				maxWidth = 620,
				maxHeight = 160,
			})
		end
		t:Hide()
		self.toastFrame = t
	end

	self.toastFrame.body:SetText("|cff4ade80" .. tostring(itemName) .. "|r")
	self.toastFrame.sub:SetText(tostring(sourceText or "Dein gejagtes Upgrade ist gedroppt!"))
	self.toastFrame:Show()
	if PlaySound then pcall(PlaySound, 888) end
	if C_Timer and C_Timer.After then
		C_Timer.After(6.0, function()
			if PluribusHiveForever.toastFrame then PluribusHiveForever.toastFrame:Hide() end
		end)
	end
end

function PluribusHiveForever:GetItemTooltipLines(itemID)
	if not self.config.gearQuestTooltips then return nil end
	itemID = tonumber(itemID)
	if not itemID then return nil end
	local lines = {}
	if self:IsItemHunted(itemID) then
		local h = self.config.huntedItems[itemID]
		table.insert(lines, {
			left = "|cfffbbf24GearQuest Jagd:|r",
			right = "|cff4ade80AKTIV VERFOLGT|r |cff94a3b8(" .. tostring(h.source or "") .. ")|r",
		})
	else
		local data = _G.PluribusHiveForeverData
		if data and data.GEARQUEST_ITEMS then
			for _, it in ipairs(data.GEARQUEST_ITEMS) do
				if it.id == itemID then
					table.insert(lines, {
						left = "|cff38bdf8GearQuest:|r",
						right = string.format("|cfffbbf24%s|r · %s", tostring(it.tier or "Upgrade"), tostring(it.source or "")),
					})
					break
				end
			end
		end
	end
	return #lines > 0 and lines or nil
end

-- ============================================================================
-- 5. GATHERING GUIDE FOREVER: BRACKET GPH, CALM MAP MODE & LIVE SESSION
-- ============================================================================
function PluribusHiveForever:EstimateBracketGPH(bracket)
	if not bracket or not bracket.itemIDs then return 0 end
	local sum, cnt = 0, 0
	for _, id in ipairs(bracket.itemIDs) do
		local p = self:GetMarketUnitPrice(id)
		if p > 0 then sum = sum + p; cnt = cnt + 1 end
	end
	if cnt == 0 then return 0 end
	local avgItem = sum / cnt
	return math.floor(avgItem * (bracket.nodesPerHr or 40) * 1.4)
end

function PluribusHiveForever:ToggleCalmMapMode(val)
	if val == nil then
		self.config.calmMapMode = not self.config.calmMapMode
	else
		self.config.calmMapMode = (val == true)
	end
	self:SaveConfig()
	if _G.PluribusUIFramework and _G.PluribusUIFramework.ShowNotification then
		_G.PluribusUIFramework:ShowNotification("Gathering Guide — Ruhiger Kartenmodus: " .. (self.config.calmMapMode and "AN" or "AUS"), 2.4)
	end
end

-- ============================================================================
-- 6. FOREVERCORE UNIFIED FLOATING OBJECTIVE / JOURNEY / HUNT TRACKER
-- ============================================================================
function PluribusHiveForever:GetSortedHuntedItems()
	local list = {}
	for k, h in pairs(self.config and self.config.huntedItems or {}) do
		if type(h) == "table" then
			table.insert(list, h)
		end
	end
	table.sort(list, function(a, b)
		local aid = tonumber(a.id) or 0
		local bid = tonumber(b.id) or 0
		if aid ~= bid then return aid < bid end
		return tostring(a.name or "") < tostring(b.name or "")
	end)
	return list
end

function PluribusHiveForever:CreateTracker()
	if self.trackerFrame then return self.trackerFrame end
	local UI = _G.PluribusUIFramework
	if not UI then return nil end

	local f = CreateFrame("Frame", "PluribusForeverTracker", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	f:SetSize(252, 160)
	local pt = self.config.trackerPoint or { "TOPRIGHT", -22, -230 }
	f:SetPoint(pt[1] or "TOPRIGHT", UIParent, pt[1] or "TOPRIGHT", pt[2] or -22, pt[3] or -230)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:SetClampedToScreen(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(selfF)
		if not PluribusHiveForever.config.trackerLocked then selfF:StartMoving() end
	end)
	f:SetScript("OnDragStop", function(selfF)
		selfF:StopMovingOrSizing()
		local p, _, _, x, y = selfF:GetPoint()
		PluribusHiveForever.config.trackerPoint = { p or "TOPRIGHT", math.floor(x or -22), math.floor(y or -230) }
		PluribusHiveForever:SaveConfig()
	end)
	UI:ApplyBackdrop(f, 0.05, 0.07, 0.11, 0.92, 0.22, 0.56, 0.88, 0.90)

	local hdr = UI:CreateLabel(f, "|cff38bdf8ForeverCore Tracker|r", 1, 1, 1, "GameFontHighlightSmall")
	hdr:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -6)

	local closeBtn = UI:CreateButton(f, "x", 16, 15, function()
		PluribusHiveForever.config.showTracker = false
		PluribusHiveForever:SaveConfig()
		f:Hide()
	end)
	closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -4)

	local openBtn = UI:CreateButton(f, "UI", 22, 15, function()
		PluribusHiveForever:Toggle()
	end)
	openBtn:SetPoint("RIGHT", closeBtn, "LEFT", -3, 0)

	local colBtn = UI:CreateButton(f, "-", 16, 15, function()
		PluribusHiveForever.config.trackerCollapsed = not PluribusHiveForever.config.trackerCollapsed
		PluribusHiveForever:SaveConfig()
		PluribusHiveForever:UpdateTracker()
	end)
	colBtn:SetPoint("RIGHT", openBtn, "LEFT", -3, 0)
	f.colBtn = colBtn

	local navActionBtn = UI:CreateButton(f, "Navi", 34, 15, function()
		local pf = _G.PluribusHivePathfinder
		if pf and pf.activeRoute then
			PluribusHiveForever:ClearJourney()
			return
		end
		-- Route to pinned chapter or first hunted GearQuest item via Pathfinder!
		local ch = PluribusHiveForever.config.pinnedChapter
		if ch and ch.zone then
			PluribusHiveForever:PlanJourneyTo(ch.zone, ch.x or 50, ch.y or 50, ch.title or ch.zone)
			return
		end
		local sortedHunts = PluribusHiveForever:GetSortedHuntedItems()
		for _, h in ipairs(sortedHunts) do
			if h and h.zone then
				PluribusHiveForever:PlanJourneyTo(h.zone, h.x or 50, h.y or 50, h.name or h.zone)
				return
			end
		end
		if _G.PluribusNavigationUI and _G.PluribusNavigationUI.ToggleCompassHUD then
			_G.PluribusNavigationUI:ToggleCompassHUD()
		end
	end, true)
	navActionBtn:SetPoint("RIGHT", colBtn, "LEFT", -3, 0)
	f.navActionBtn = navActionBtn

	local body = CreateFrame("Frame", nil, f)
	body:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -24)
	body:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -8, 6)
	f.body = body

	local txt = UI:CreateLabel(body, "", 0.88, 0.92, 0.98, "GameFontHighlightSmall")
	txt:SetPoint("TOPLEFT", body, "TOPLEFT", 0, 0)
	txt:SetWidth(234)
	txt:SetJustifyH("LEFT")
	f.txt = txt

	if UI.MakeResizable then
		UI:MakeResizable(f, {
			storageKey = "PluribusForeverTracker",
			minWidth = 210,
			minHeight = 68,
			maxWidth = 680,
			maxHeight = 560,
			defaultWidth = 252,
			defaultHeight = 160,
			onResize = function(nw, nh, isFinal)
				if f.txt then f.txt:SetWidth(math.max(180, nw - 18)) end
				if isFinal and not PluribusHiveForever.config.trackerCollapsed then
					f._userSizedH = nh
				end
			end,
		})
	end

	f:Hide()
	self.trackerFrame = f
	return f
end

function PluribusHiveForever:SetActiveGuide(guideDef)
	if not guideDef or not guideDef.steps or #guideDef.steps == 0 then return false end
	local idx = math.max(1, math.min(#guideDef.steps, tonumber(guideDef.currentIdx) or 1))
	self.activeGuide = {
		id = guideDef.id or "forever_guide",
		kind = guideDef.kind or "GUIDE",
		title = guideDef.title or "Guide",
		steps = guideDef.steps,
		currentIdx = idx,
	}
	self.config.showTracker = true
	self.config.trackerCollapsed = false
	self:SaveConfig()
	local cur = self.activeGuide.steps[idx]
	if cur and cur.zone and cur.x and cur.y and guideDef.autoRoute ~= false then
		self:PlanJourneyTo(cur.zone, cur.x, cur.y, cur.title or self.activeGuide.title)
	end
	self:UpdateTracker()
	return true
end

function PluribusHiveForever:AdvanceActiveGuide(delta)
	local ag = self.activeGuide
	if not ag or not ag.steps or #ag.steps == 0 then return false end
	ag.currentIdx = math.max(1, math.min(#ag.steps, (ag.currentIdx or 1) + (delta or 1)))
	local cur = ag.steps[ag.currentIdx]
	if cur and cur.zone and cur.x and cur.y then
		self:PlanJourneyTo(cur.zone, cur.x, cur.y, cur.title or ag.title)
	end
	self:UpdateTracker()
	return true
end

function PluribusHiveForever:ClearActiveGuide()
	self.activeGuide = nil
	self:UpdateTracker()
end

function PluribusHiveForever:ScheduleTrackerUpdate()
	if C_Timer and C_Timer.After then
		if self._trackerUpdatePending then return end
		self._trackerUpdatePending = true
		C_Timer.After(0.25, function()
			PluribusHiveForever._trackerUpdatePending = false
			PluribusHiveForever:UpdateTracker()
		end)
	else
		self:UpdateTracker()
	end
end

function PluribusHiveForever:UpdateTracker()
	local f = self:CreateTracker()
	if not f then return end
	if not self.config.showTracker then
		f:Hide()
		return
	end

	local lines = {}
	local hasContent = false

	-- 0. Active 1-60 / WoW-Pro Guide Route (with current + instructions + 40/40 QL alert + next 3 upcoming steps!)
	local hc = _G.PluribusHiveCompute
	local gSum = hc and hc.GetActiveGuideSummary and hc:GetActiveGuideSummary() or nil
	if gSum and gSum.active and gSum.currentStep then
		hasContent = true
		local cur = gSum.currentStep
		local qlTag = ""
		if gSum.liveQuestCount and gSum.maxActiveQuests then
			local qc = (gSum.liveQuestCount >= 39) and "|cffff5555" or ((gSum.liveQuestCount >= 35) and "|cfffbbf24" or "|cff4ade80")
			qlTag = string.format(" %s[QL %d/%d]|r", qc, gSum.liveQuestCount, gSum.maxActiveQuests)
		end
		table.insert(lines, string.format("|cff00ccff[Guide %d/%d]|r%s |cffffffff%s|r", gSum.currentIdx, gSum.totalSteps, qlTag, tostring(cur.t or "")))
		if gSum.questLogFull then
			table.insert(lines, "  |cffff5555! Questlog voll (40/40) — erst Quests abgeben!|r")
		end
		local locStr = ""
		if cur.npc and cur.npc ~= "" then
			locStr = tostring(cur.npc) .. " · "
		end
		if cur.z and cur.z ~= "" then
			locStr = locStr .. string.format("%s (%.1f, %.1f)", tostring(cur.z), tonumber(cur.x) or 50, tonumber(cur.y) or 50)
		end
		if locStr ~= "" then
			table.insert(lines, "  |cff4ade80>|r " .. locStr)
		end
		if cur.note and cur.note ~= "" then
			table.insert(lines, "    |cffcbd5e1" .. tostring(cur.note):sub(1, 56) .. "|r")
		end
		for ui = 1, math.min(3, #(gSum.upcomingSteps or {})) do
			local up = gSum.upcomingSteps[ui]
			if up and up.step then
				local prefix = (ui == 1) and "  |cff94a3b8Nächster:|r " or "  |cff64748b+|r "
				table.insert(lines, prefix .. tostring(up.step.t or ""))
			end
		end
	end

	-- 0b. Active Forever Multi-Step Guide (SkillUp / Adventure / Gathering)
	local ag = self.activeGuide
	if ag and ag.steps and #ag.steps > 0 then
		hasContent = true
		local idx = math.max(1, math.min(#ag.steps, ag.currentIdx or 1))
		local cur = ag.steps[idx]
		table.insert(lines, string.format("|cff38bdf8[%s %d/%d]|r |cffffffff%s|r", tostring(ag.kind or "Guide"), idx, #ag.steps, tostring(ag.title or "")))
		if cur then
			table.insert(lines, "  |cff4ade80>|r " .. tostring(cur.title or ""))
			if cur.note and cur.note ~= "" then
				table.insert(lines, "    |cff94a3b8" .. tostring(cur.note):sub(1, 44) .. "|r")
			end
		end
		for ni = idx + 1, math.min(#ag.steps, idx + 3) do
			local ns = ag.steps[ni]
			if ns then
				table.insert(lines, "  |cff64748b+|r " .. tostring(ns.title or ""):sub(1, 40))
			end
		end
	end

	-- 0c. Active Pluribus Codex Attunement / Dungeon Prep Guide (Issue #7)
	local cdx = _G.PluribusCodex
	if cdx and cdx.prepState and cdx.prepState.steps and #cdx.prepState.steps > 0 then
		hasContent = true
		local ps = cdx.prepState
		local cIdx = math.max(1, math.min(#ps.steps, ps.currentIdx or 1))
		local curS = ps.steps[cIdx]
		local pLabel = (ps.mode == "attune") and "Einstimmung" or "Dungeon-Prep"
		local pTitle = ps.title or (ps.chain and ps.chain.name) or (ps.inst and ps.inst.name) or pLabel
		table.insert(lines, string.format("|cfffbbf24[%s %d/%d]|r |cffffffff%s|r", pLabel, cIdx, #ps.steps, tostring(pTitle)))
		if curS then
			table.insert(lines, "  |cff4ade80>|r " .. tostring(curS.title or ""))
		end
		for ni = cIdx + 1, math.min(#ps.steps, cIdx + 2) do
			local ns = ps.steps[ni]
			if ns then
				table.insert(lines, "  |cff64748b+|r " .. tostring(ns.title or ""):sub(1, 40))
			end
		end
	end

	-- 1. Active Shortest Path Journey
	local pf = _G.PluribusHivePathfinder
	if pf and pf.activeRoute then
		hasContent = true
		local r = pf.activeRoute
		local leg = (r.legs and r.legs[pf.activeLegIndex or 1]) or nil
		local eta = r.totalSec and FormatTimeMMSS(r.totalSec) or "—"
		table.insert(lines, "|cff38bdf8[Shortest Path]|r " .. tostring(r.destLabel or r.destZone or "Ziel"))
		if leg then
			local legTxt = pf.FormatLegSummary and pf:FormatLegSummary(leg) or (tostring(leg.kind or "Reise") .. " -> " .. tostring(leg.toLabel or leg.toZone or ""))
			table.insert(lines, "  |cff4ade80>|r " .. tostring(legTxt) .. " |cff94a3b8(ETA " .. eta .. ")|r")
		end
	end

	-- 2. Next Boat / Zeppelin countdown
	local sched = self:GetLiveTransitSchedule()
	if sched[1] and sched[1].synced then
		hasContent = true
		local s = sched[1]
		local icon = s.kind == "zeppelin" and "ZEP" or "BOOT"
		table.insert(lines, string.format("|cfffbbf24[%s]|r %s -> %s: |cffffffff%s|r", icon, s.fromLabel, s.toLabel, FormatTimeMMSS(s.waitSec)))
	end

	-- 3. Pinned GearQuest Hunts (deterministically sorted by item ID)
	local huntCount = 0
	for _, h in ipairs(self:GetSortedHuntedItems()) do
		if huntCount < 3 then
			if huntCount == 0 then table.insert(lines, "|cfffbbf24[GearQuest Jagd]|r") end
			table.insert(lines, "  |cff4ade80-|r " .. tostring(h.name) .. " |cff94a3b8(" .. tostring(h.zone or "") .. ")|r")
			huntCount = huntCount + 1
			hasContent = true
		end
	end

	-- 4. Pinned Adventure Chapter
	if self.config.pinnedChapter then
		hasContent = true
		local ch = self.config.pinnedChapter
		local d, t = self:GetChapterProgress(ch.questIDs)
		table.insert(lines, string.format("|cffa855f7[Abenteuer]|r %s (%d/%d)", tostring(ch.title), d, t))
		table.insert(lines, "  |cff94a3b8Hub: " .. tostring(ch.hub or ch.zone) .. "|r")
	end

	-- 5. Pinned SkillUp Profession
	if self.config.pinnedSkillProf then
		hasContent = true
		local rk, mx = self:GetPlayerSkillRank(self.config.pinnedSkillProf)
		table.insert(lines, string.format("|cff4ade80[SkillUp]|r %s: |cffffffff%d / %d|r", tostring(self.config.pinnedSkillProf), rk, mx))
	end

	if not hasContent then
		table.insert(lines, "|cff94a3b8Keine aktive Reise oder Jagd.|r")
		table.insert(lines, "|cff64748bAlt+Klick auf Weltkarte oder /forever|r")
	end

	if f.navActionBtn and f.navActionBtn.SetText then
		local hasActiveRoute = (pf and pf.activeRoute ~= nil)
		f.navActionBtn:SetText(hasActiveRoute and "Stop" or "Navi")
	end

	if self.config.trackerCollapsed then
		f.body:Hide()
		if f._plbResizeGrip then f._plbResizeGrip:Hide() end
		f:SetHeight(24)
		if f.colBtn and f.colBtn.SetText then f.colBtn:SetText("+") end
	else
		f.body:Show()
		if f._plbResizeGrip then f._plbResizeGrip:Show() end
		f.txt:SetWidth(math.max(180, math.floor((f:GetWidth() or 252) - 18)))
		f.txt:SetText(table.concat(lines, "\n"))
		local autoH = math.max(68, math.min(260, 34 + #lines * 14))
		if f._userSizedH then
			f:SetHeight(math.max(68, f._userSizedH))
		else
			f:SetHeight(autoH)
		end
		if f.colBtn and f.colBtn.SetText then f.colBtn:SetText("-") end
	end
	f:Show()
end

-- ============================================================================
-- 7. UNIFIED 5-TAB OBSIDIAN FOREVER SUITE WINDOW
-- ============================================================================
function PluribusHiveForever:CreateWindow()
	if self.window then return self.window end
	local UI = _G.PluribusUIFramework
	if not UI then return nil end

	local f = UI:CreateFrame("PluribusForeverWindow", UIParent, 760, 520, "Pluribus Forever Suite", "Shortest Path · SkillUp · Adventure · GearQuest · Gathering")
	f:SetPoint("CENTER")

	-- Top bar: Tracker Toggle + GearQuest Score Badge
	local trkBtn = UI:CreateButton(f.header, "Tracker", 64, 22, function()
		PluribusHiveForever.config.showTracker = not PluribusHiveForever.config.showTracker
		PluribusHiveForever:SaveConfig()
		PluribusHiveForever:UpdateTracker()
	end)
	trkBtn:SetPoint("RIGHT", f.headerRightAnchor or f.closeBtn, "LEFT", -6, 0)

	local tabDefs = {
		{ id = "shortestpath", label = "Shortest Path",   w = 128 },
		{ id = "skillup",      label = "SkillUp (1-300)", w = 136 },
		{ id = "adventure",    label = "Adventure Guide", w = 136 },
		{ id = "gearquest",    label = "GearQuest",       w = 114 },
		{ id = "gathering",    label = "Gathering Guide", w = 138 },
	}
	f.tabButtons = {}
	local tx = 14
	for _, td in ipairs(tabDefs) do
		local b = UI:CreateButton(f.content, td.label, td.w, 24, function()
			PluribusHiveForever.activeTab = td.id
			PluribusHiveForever:RefreshWindow()
		end)
		b:SetPoint("TOPLEFT", f.content, "TOPLEFT", tx, -6)
		f.tabButtons[td.id] = b
		tx = tx + td.w + 6
	end

	local body = CreateFrame("Frame", nil, f.content)
	body:SetPoint("TOPLEFT", f.content, "TOPLEFT", 12, -36)
	body:SetPoint("BOTTOMRIGHT", f.content, "BOTTOMRIGHT", -12, 10)
	f.body = body

	if UI.MakeResizable then
		UI:MakeResizable(f, {
			minWidth = 720,
			minHeight = 460,
			maxWidth = 1180,
			maxHeight = 860,
			defaultWidth = 760,
			defaultHeight = 520,
			onResize = function(_, _, isFinal)
				if isFinal and f:IsVisible() then
					PluribusHiveForever:RefreshWindow()
				end
			end,
		})
	end

	f:Hide()
	self.window = f
	return f
end

function PluribusHiveForever:Open(tabId)
	if tabId then self.activeTab = tabId end
	local f = self:CreateWindow()
	if not f then return end
	f:Show()
	self:RefreshWindow()
end

function PluribusHiveForever:Toggle(tabId)
	local f = self:CreateWindow()
	if not f then return end
	if f:IsVisible() and (not tabId or tabId == self.activeTab) then
		f:Hide()
	else
		self:Open(tabId)
	end
end

function PluribusHiveForever:RefreshWindow()
	local f = self.window
	if not f or not f:IsVisible() then return end
	local UI = _G.PluribusUIFramework
	local data = _G.PluribusHiveForeverData
	if not UI or not data then return end

	for id, btn in pairs(f.tabButtons or {}) do
		if btn.SetActiveState then btn:SetActiveState(id == self.activeTab) end
	end

	local p = f.body
	UI:ClearContainer(p)

	local tab = self.activeTab
	local w = 720

	-- ------------------------------------------------------------------------
	-- TAB 1: SHORTEST PATH FOREVER
	-- ------------------------------------------------------------------------
	if tab == "shortestpath" then
		local topCard = UI:CreateSection(p, "Multi-Modaler Routenplaner & Live-Schiffszeiten (Alt+Klick auf Weltkarte!)", w, 128)
		topCard:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -2)

		local pf = _G.PluribusHivePathfinder
		local activeTxt = "|cff94a3b8Keine aktive Route — wähle unten einen Dienst oder Alt+Klicke auf die Weltkarte.|r"
		if pf and pf.activeRoute then
			local r = pf.activeRoute
			activeTxt = string.format("|cff4ade80Aktive Route:|r %s (%s) · ETA: |cfffbbf24%s|r", tostring(r.destLabel or r.destZone), tostring(r.destZone or ""), FormatTimeMMSS(r.totalSec or 0))
		end
		local aLbl = UI:CreateLabel(topCard, activeTxt, 1, 1, 1, "GameFontHighlightSmall")
		aLbl:SetPoint("TOPLEFT", topCard, "TOPLEFT", 12, -24)

		local clearBtn = UI:CreateButton(topCard, "Route löschen", 104, 20, function()
			PluribusHiveForever:ClearJourney()
			PluribusHiveForever:RefreshWindow()
		end)
		clearBtn:SetPoint("TOPRIGHT", topCard, "TOPRIGHT", -10, -22)

		local navBtn = UI:CreateButton(topCard, "Pathfinder-Karte", 118, 20, function()
			if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
				_G.PluribusMainFrame:OpenToTab("Navigation")
			end
		end, true)
		navBtn:SetPoint("RIGHT", clearBtn, "LEFT", -6, 0)

		-- Live Boat / Zeppelin Departure Row
		local sched = self:GetLiveTransitSchedule()
		local sx = 12
		for idx = 1, math.min(3, #sched) do
			local s = sched[idx]
			local box = UI:CreateCard(topCard, 226, 62)
			box:SetPoint("TOPLEFT", topCard, "TOPLEFT", sx, -52)
			local kindTag = s.kind == "zeppelin" and "|cfff87171ZEPPELIN|r" or "|cff38bdf8SCHIFF|r"
			local t1 = UI:CreateLabel(box, kindTag .. " " .. s.fromLabel .. " <-> " .. s.toLabel, 1, 1, 1, "GameFontHighlightSmall")
			t1:SetPoint("TOPLEFT", box, "TOPLEFT", 8, -8)
			local syncBadge = s.synced and "|cff4ade80Gilde-Sync|r" or "|cff94a3b8Geschätzt|r"
			local t2 = UI:CreateLabel(box, "Abfahrt in: |cfffbbf24" .. FormatTimeMMSS(s.waitSec) .. "|r  ·  " .. syncBadge, 0.85, 0.90, 0.96, "GameFontHighlightSmall")
			t2:SetPoint("TOPLEFT", box, "TOPLEFT", 8, -26)
			local t3 = UI:CreateLabel(box, "Überfahrt: ~" .. tostring(s.sailSec) .. "s · Zyklus: " .. tostring(s.cycleSec) .. "s", 0.62, 0.70, 0.80, "GameFontHighlightSmall")
			t3:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 8, 6)
			sx = sx + 234
		end

		-- Nearby Services Filter Pills
		local fx = 2
		for _, sk in ipairs(data.SERVICE_KINDS) do
			local bw = math.min(92, math.max(54, #sk.label * 5 + 14))
			local fb = UI:CreateButton(p, sk.label:sub(1, 12), bw, 20, function()
				PluribusHiveForever.serviceFilter = sk.id
				PluribusHiveForever:RefreshWindow()
			end)
			fb:SetPoint("TOPLEFT", p, "TOPLEFT", fx, -138)
			if fb.SetActiveState then fb:SetActiveState(self.serviceFilter == sk.id) end
			fx = fx + bw + 4
		end

		-- Nearby Services Scroll List
		local scroll = UI:CreateScrollFrame(p, "PluribusForeverServicesScroll", w, 290)
		scroll:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -164)
		local sc = scroll.content
		local services = self:GetNearbyServices(self.serviceFilter)
		local sy = -4
		for idx, svc in ipairs(services) do
			local row = UI:CreateListRow(sc, w - 26, 26, idx)
			row:SetPoint("TOPLEFT", sc, "TOPLEFT", 2, sy)
			local kColor = (svc.kind == "DUNGEON" and "|cffa855f7") or (svc.kind == "AH" and "|cfffbbf24") or (svc.kind == "FLIGHT" and "|cff38bdf8") or "|cff4ade80"
			local l1 = UI:CreateLabel(row, string.format("%s[%s]|r |cffffffff%s|r", kColor, svc.kind, svc.name), 1, 1, 1, "GameFontHighlightSmall")
			l1:SetPoint("LEFT", row, "LEFT", 8, 0)
			local zTxt = string.format("%s (%.1f, %.1f) · ~%s", svc.zone, svc.x, svc.y, FormatTimeMMSS(svc.estSec))
			local l2 = UI:CreateLabel(row, zTxt, svc.sameZone and 0.40 or 0.65, svc.sameZone and 0.90 or 0.74, svc.sameZone and 0.60 or 0.84, "GameFontHighlightSmall")
			l2:SetPoint("RIGHT", row, "RIGHT", -90, 0)
			local rBtn = UI:CreateButton(row, "Route", 74, 20, function()
				PluribusHiveForever:PlanJourneyTo(svc.zone, svc.x, svc.y, svc.name)
				PluribusHiveForever:RefreshWindow()
			end, true)
			rBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)
			sy = sy - 28
		end
		sc:SetHeight(math.max(280, math.abs(sy) + 12))

	-- ------------------------------------------------------------------------
	-- TAB 2: SKILLUP FOREVER (1-300 OPTIMIZER)
	-- ------------------------------------------------------------------------
	elseif tab == "skillup" then
		local px = 2
		for _, pr in ipairs(data.SKILLUP_PROFS) do
			local pb = UI:CreateButton(p, pr.label, 85, 22, function()
				PluribusHiveForever.skillProf = pr.id
				PluribusHiveForever:RefreshWindow()
			end)
			pb:SetPoint("TOPLEFT", p, "TOPLEFT", px, -2)
			if pb.SetActiveState then pb:SetActiveState(self.skillProf == pr.id) end
			px = px + 89
		end

		local curSkill, maxSkill = self:GetPlayerSkillRank(self.skillProf)
		local steps = data.SKILLUP_GUIDES[self.skillProf] or {}
		local totalEstCopper = 0
		for _, st in ipairs(steps) do
			if st.max > curSkill then
				local _, tot = self:EstimateStepCost(st)
				totalEstCopper = totalEstCopper + tot
			end
		end

		local sumCard = UI:CreateCard(p, w, 40)
		sumCard:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -30)
		local sLbl = UI:CreateLabel(sumCard, string.format("|cff38bdf8%s|r · Dein Skill: |cff4ade80%d / %d|r · Geschätzte Restkosten (Live AH): %s",
			self.skillProf, curSkill, maxSkill, FormatGold(totalEstCopper)), 1, 1, 1, "GameFontHighlightSmall")
		sLbl:SetPoint("LEFT", sumCard, "LEFT", 10, 0)

		local pinBtn = UI:CreateButton(sumCard, (self.config.pinnedSkillProf == self.skillProf) and "Im Tracker [OK]" or "Im Tracker", 104, 22, function()
			if PluribusHiveForever.config.pinnedSkillProf == PluribusHiveForever.skillProf then
				PluribusHiveForever.config.pinnedSkillProf = nil
				if PluribusHiveForever.activeGuide and PluribusHiveForever.activeGuide.kind == "SkillUp" then
					PluribusHiveForever.activeGuide = nil
				end
			else
				PluribusHiveForever.config.pinnedSkillProf = PluribusHiveForever.skillProf
				local gSteps = {}
				local startI = 1
				for i, st in ipairs(steps) do
					gSteps[#gSteps + 1] = {
						title = string.format("%d-%d: %s (x%d)", st.min or 1, st.max or 300, tostring(st.recipe or ""), st.crafts or 1),
						note = st.note or "",
					}
					if curSkill >= (st.min - 1) and curSkill < st.max then startI = i end
				end
				PluribusHiveForever:SetActiveGuide({
					id = "skillup:" .. tostring(PluribusHiveForever.skillProf),
					kind = "SkillUp",
					title = PluribusHiveForever.skillProf,
					steps = gSteps,
					currentIdx = startI,
					autoRoute = false,
				})
			end
			PluribusHiveForever:SaveConfig()
			PluribusHiveForever:UpdateTracker()
			PluribusHiveForever:RefreshWindow()
		end, true)
		pinBtn:SetPoint("RIGHT", sumCard, "RIGHT", -8, 0)

		local scroll = UI:CreateScrollFrame(p, "PluribusForeverSkillUpScroll", w, 376)
		scroll:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -76)
		local sc = scroll.content
		local sy = -4

		for idx, st in ipairs(steps) do
			local done = curSkill >= st.max
			local isCurrent = (curSkill >= (st.min - 1) and curSkill < st.max)
			local chance, _, cHex = self:GetSkillUpChance(math.max(curSkill, st.min), st.orange, st.yellow, st.green, st.gray)
			local perC, totC = self:EstimateStepCost(st)

			local row = UI:CreateListRow(sc, w - 26, 46, idx)
			row:SetPoint("TOPLEFT", sc, "TOPLEFT", 2, sy)

			local badge = done and "|cff4ade80[FERTIG]|r " or (isCurrent and "|cfffbbf24[AKTIV]|r " or "|cff94a3b8")
			local l1 = UI:CreateLabel(row, string.format("%s|cffffffff%d–%d:|r %s%s|r |cff94a3b8(x%d · %d%% Chance)|r",
				badge, st.min, st.max, cHex, st.recipe, st.crafts, chance), 1, 1, 1, "GameFontHighlightSmall")
			l1:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -5)

			local matParts = {}
			for _, m in ipairs(st.mats or {}) do
				table.insert(matParts, string.format("%dx %s", (m.qty or 1) * (st.crafts or 1), m.name))
			end
			local l2 = UI:CreateLabel(row, "Zutaten: " .. table.concat(matParts, ", ") .. "  ·  " .. tostring(st.note or ""), 0.72, 0.80, 0.90, "GameFontHighlightSmall")
			l2:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 8, 5)

			local costLbl = UI:CreateLabel(row, FormatGold(totC), 1, 1, 1, "GameFontHighlightSmall")
			costLbl:SetPoint("RIGHT", row, "RIGHT", -114, 0)

			local shopBtn = UI:CreateButton(row, "+ Einkauf", 98, 22, function()
				PluribusHiveForever:SyncSkillStepToShopping(PluribusHiveForever.skillProf, st)
			end, isCurrent)
			shopBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)
			sy = sy - 50
		end
		sc:SetHeight(math.max(360, math.abs(sy) + 12))

	-- ------------------------------------------------------------------------
	-- TAB 3: ADVENTURE GUIDE FOREVER (1-60 CHAPTERS & CLASS QUESTS)
	-- ------------------------------------------------------------------------
	elseif tab == "adventure" then
		local zBtn = UI:CreateButton(p, "Zonen-Kapitel (1-60)", 154, 22, function()
			PluribusHiveForever.advMode = "zones"
			PluribusHiveForever:RefreshWindow()
		end)
		zBtn:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -2)
		if zBtn.SetActiveState then zBtn:SetActiveState(self.advMode == "zones") end

		local cBtn = UI:CreateButton(p, "Klassen-Quests (" .. self:GetPlayerClass() .. ")", 174, 22, function()
			PluribusHiveForever.advMode = "class"
			PluribusHiveForever:RefreshWindow()
		end)
		cBtn:SetPoint("LEFT", zBtn, "RIGHT", 6, 0)
		if cBtn.SetActiveState then cBtn:SetActiveState(self.advMode == "class") end

		if self.advMode == "zones" then
			local lvBtn = UI:CreateButton(p, self.advOnlyMyLevel and ("Filter: Mein Level (" .. self:GetPlayerLevel() .. ")") or "Filter: Alle Zonen (1-60)", 186, 22, function()
				PluribusHiveForever.advOnlyMyLevel = not PluribusHiveForever.advOnlyMyLevel
				PluribusHiveForever:RefreshWindow()
			end)
			lvBtn:SetPoint("LEFT", cBtn, "RIGHT", 8, 0)
			if lvBtn.SetActiveState then lvBtn:SetActiveState(self.advOnlyMyLevel) end
		end

		local scroll = UI:CreateScrollFrame(p, "PluribusForeverAdvScroll", w, 420)
		scroll:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -32)
		local sc = scroll.content
		local sy = -4
		local myLv = self:GetPlayerLevel()
		local myFaction = self:GetPlayerFaction()

		if self.advMode == "zones" then
			for _, z in ipairs(data.ADVENTURE_ZONES) do
				local factionOk = (z.faction == "Neutral" or z.faction == myFaction)
				local lvOk = (not self.advOnlyMyLevel) or (myLv >= (z.minL - 4) and myLv <= (z.maxL + 5))
				if factionOk and lvOk then
					local zDone, zTot = 0, 0
					for _, ch in ipairs(z.chapters) do
						local d, t = self:GetChapterProgress(ch.questIDs)
						zDone, zTot = zDone + d, zTot + t
					end
					local cardH = 34 + #z.chapters * 30
					local card = UI:CreateSection(sc, string.format("%s (Lv %d-%d) · Fortschritt: %d/%d Quests", z.de or z.zone, z.minL, z.maxL, zDone, zTot), w - 26, cardH)
					card:SetPoint("TOPLEFT", sc, "TOPLEFT", 2, sy)

					local rZoneBtn = UI:CreateButton(card, "Route + Tracker", 112, 18, function()
						local gSteps = {}
						for _, ch in ipairs(z.chapters or {}) do
							gSteps[#gSteps + 1] = { title = ch.title, note = ch.hub or z.zone, zone = z.zone, x = z.x, y = z.y }
						end
						PluribusHiveForever:SetActiveGuide({
							id = "adv:" .. tostring(z.zone),
							kind = "Abenteuer",
							title = z.de or z.zone,
							steps = gSteps,
							currentIdx = 1,
							autoRoute = true,
						})
					end, true)
					rZoneBtn:SetPoint("TOPRIGHT", card, "TOPRIGHT", -8, -4)

					local cy = -28
					for cIdx, ch in ipairs(z.chapters) do
						local d, t = self:GetChapterProgress(ch.questIDs)
						local complete = (t > 0 and d >= t)
						local row = UI:CreateListRow(card, w - 42, 26, cIdx)
						row:SetPoint("TOPLEFT", card, "TOPLEFT", 8, cy)
						local stIcon = complete and "|cff4ade80[[OK]]|r " or string.format("|cfffbbf24[%d/%d]|r ", d, t)
						local cl = UI:CreateLabel(row, stIcon .. "|cffffffff" .. ch.title .. "|r  |cff94a3b8— " .. tostring(ch.hub or "") .. "|r", 1, 1, 1, "GameFontHighlightSmall")
						cl:SetPoint("LEFT", row, "LEFT", 8, 0)

						local pinCh = UI:CreateButton(row, "Tracker", 62, 18, function()
							PluribusHiveForever:PinAdventureChapter(z.zone, ch, z.x, z.y)
							local gSteps = {}
							for _, ch2 in ipairs(z.chapters or {}) do
								gSteps[#gSteps + 1] = { title = ch2.title, note = ch2.hub or z.zone, zone = z.zone, x = z.x, y = z.y }
							end
							PluribusHiveForever:SetActiveGuide({
								id = "adv:" .. tostring(z.zone),
								kind = "Abenteuer",
								title = z.de or z.zone,
								steps = gSteps,
								currentIdx = cIdx,
								autoRoute = true,
							})
							PluribusHiveForever:RefreshWindow()
						end)
						pinCh:SetPoint("RIGHT", row, "RIGHT", -6, 0)
						cy = cy - 28
					end
					sy = sy - (cardH + 8)
				end
			end
		else
			local list = data.CLASS_QUESTS[self:GetPlayerClass()] or {}
			for idx, cq in ipairs(list) do
				local done = self:IsQuestCompleted(cq.questID)
				local row = UI:CreateListRow(sc, w - 26, 44, idx)
				row:SetPoint("TOPLEFT", sc, "TOPLEFT", 2, sy)
				local tag = done and "|cff4ade80[ABGESCHLOSSEN]|r " or string.format("|cfffbbf24[Lv %d]|r ", cq.lv or 1)
				local l1 = UI:CreateLabel(row, tag .. "|cffffffff" .. cq.title .. "|r", 1, 1, 1, "GameFontHighlightSmall")
				l1:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -6)
				local l2 = UI:CreateLabel(row, "Belohnung: |cff38bdf8" .. tostring(cq.reward) .. "|r · " .. tostring(cq.zone), 0.76, 0.84, 0.94, "GameFontHighlightSmall")
				l2:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 8, 6)
				local goBtn = UI:CreateButton(row, "Route", 74, 22, function()
					PluribusHiveForever:PlanJourneyTo(cq.zone, cq.x, cq.y, cq.title)
				end, not done)
				goBtn:SetPoint("RIGHT", row, "RIGHT", -8, 0)
				sy = sy - 48
			end
		end
		sc:SetHeight(math.max(400, math.abs(sy) + 12))

	-- ------------------------------------------------------------------------
	-- TAB 4: GEARQUEST FOREVER (SLOT UPGRADES, 0-100 SCORE & HUNT TRACKER)
	-- ------------------------------------------------------------------------
	elseif tab == "gearquest" then
		local score, counted = self:GetCharacterGearQuestScore()
		local sumCard = UI:CreateCard(p, w, 40)
		sumCard:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -2)
		local scHex = score >= 80 and "|cff4ade80" or (score >= 55 and "|cfffbbf24" or "|cfff87171")
		local sLbl = UI:CreateLabel(sumCard, string.format("GearQuest Score: %s%d / 100|r (%d Slots) · Rolle: |cff38bdf8%s|r · Klicke 'Jagen' für Drop-Toast & Tracker!",
			scHex, score, counted, self.gqRole == "AUTO" and ("Auto: " .. self:GetAutoRole()) or self.gqRole), 1, 1, 1, "GameFontHighlightSmall")
		sLbl:SetPoint("LEFT", sumCard, "LEFT", 10, 0)

		-- Role selector
		local roles = { "AUTO", "MELEE", "TANK", "HUNTER", "CASTER", "HEALER" }
		local rx = 2
		for _, r in ipairs(roles) do
			local rb = UI:CreateButton(p, r, 68, 20, function()
				PluribusHiveForever.gqRole = r
				PluribusHiveForever:RefreshWindow()
			end)
			rb:SetPoint("TOPLEFT", p, "TOPLEFT", rx, -48)
			if rb.SetActiveState then rb:SetActiveState(self.gqRole == r) end
			rx = rx + 72
		end

		-- Level cap simulator stepper
		local lvMinus = UI:CreateButton(p, "Lv -10", 54, 20, function()
			PluribusHiveForever.gqLevelCap = math.max(20, (PluribusHiveForever.gqLevelCap or 60) - 10)
			PluribusHiveForever:RefreshWindow()
		end)
		lvMinus:SetPoint("TOPLEFT", p, "TOPLEFT", rx + 12, -48)
		local lvLbl = UI:CreateLabel(p, "Sim Lv <= " .. tostring(self.gqLevelCap), 0.96, 0.80, 0.30, "GameFontHighlightSmall")
		lvLbl:SetPoint("LEFT", lvMinus, "RIGHT", 6, 0)
		local lvPlus = UI:CreateButton(p, "Lv +10", 54, 20, function()
			PluribusHiveForever.gqLevelCap = math.min(60, (PluribusHiveForever.gqLevelCap or 60) + 10)
			PluribusHiveForever:RefreshWindow()
		end)
		lvPlus:SetPoint("LEFT", lvLbl, "RIGHT", 6, 0)

		-- Slot selector (2 compact rows)
		local sx, sySlot = 2, -74
		for i, sl in ipairs(data.GEAR_SLOTS) do
			local sb = UI:CreateButton(p, sl.label, 84, 18, function()
				PluribusHiveForever.gqSlot = sl.id
				PluribusHiveForever:RefreshWindow()
			end)
			sb:SetPoint("TOPLEFT", p, "TOPLEFT", sx, sySlot)
			if sb.SetActiveState then sb:SetActiveState(self.gqSlot == sl.id) end
			sx = sx + 88
			if i == 8 then sx = 2; sySlot = -96 end
		end

		local scroll = UI:CreateScrollFrame(p, "PluribusForeverGQScroll", w, 330)
		scroll:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -120)
		local sc = scroll.content
		local items = self:GetTopUpgrades(self.gqSlot, self.gqRole, self.gqLevelCap)
		local iy = -4
		for idx, it in ipairs(items) do
			local hunted = self:IsItemHunted(it.id)
			local row = UI:CreateListRow(sc, w - 26, 40, idx)
			row:SetPoint("TOPLEFT", sc, "TOPLEFT", 2, iy)
			local tHex = it.tier == "Raid BiS" and "|cffa855f7" or (it.tier == "Pre-BiS" and "|cff38bdf8" or "|cff4ade80")
			local l1 = UI:CreateLabel(row, string.format("%s[%s]|r |cffffffff%s|r |cff94a3b8(%s · Lv%d)|r", tHex, it.tier, it.name, it.slot, it.reqLv or 1), 1, 1, 1, "GameFontHighlightSmall")
			l1:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -5)
			local l2 = UI:CreateLabel(row, "Quelle: " .. tostring(it.source) .. " (" .. tostring(it.zone) .. ")", 0.72, 0.80, 0.90, "GameFontHighlightSmall")
			l2:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 8, 5)

			row:SetScript("OnEnter", function(selfRow)
				if GameTooltip then
					GameTooltip:SetOwner(selfRow, "ANCHOR_RIGHT")
					pcall(GameTooltip.SetHyperlink, GameTooltip, "item:" .. tostring(it.id))
					GameTooltip:Show()
				end
			end)
			row:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)

			local rBtn = UI:CreateButton(row, "Route", 64, 22, function()
				PluribusHiveForever:PlanJourneyTo(it.zone, it.x, it.y, it.name .. " (" .. it.source .. ")")
			end)
			rBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)

			local hBtn = UI:CreateButton(row, hunted and "Gejagt [OK]" or "Jagen", 76, 22, function()
				PluribusHiveForever:ToggleHunt(it)
				PluribusHiveForever:RefreshWindow()
			end, hunted)
			hBtn:SetPoint("RIGHT", rBtn, "LEFT", -4, 0)
			iy = iy - 44
		end
		sc:SetHeight(math.max(320, math.abs(iy) + 12))

	-- ------------------------------------------------------------------------
	-- TAB 5: GATHERING GUIDE FOREVER (1-300 HERB / MINING / FISHING + CALM MAP)
	-- ------------------------------------------------------------------------
	elseif tab == "gathering" then
		local gProfs = {
			{ id = "Herbalism", label = "Kräuterkunde" },
			{ id = "Mining",    label = "Bergbau" },
			{ id = "Fishing",   label = "Angeln" },
		}
		local gx = 2
		for _, gp in ipairs(gProfs) do
			local gb = UI:CreateButton(p, gp.label, 114, 22, function()
				PluribusHiveForever.gatherProf = gp.id
				PluribusHiveForever:RefreshWindow()
			end)
			gb:SetPoint("TOPLEFT", p, "TOPLEFT", gx, -2)
			if gb.SetActiveState then gb:SetActiveState(self.gatherProf == gp.id) end
			gx = gx + 120
		end

		local calmBtn = UI:CreateButton(p, "Ruhige Karte: " .. (self.config.calmMapMode and "AN" or "AUS"), 148, 22, function()
			PluribusHiveForever:ToggleCalmMapMode()
			PluribusHiveForever:RefreshWindow()
		end, self.config.calmMapMode)
		calmBtn:SetPoint("LEFT", p, "TOPLEFT", gx + 12, -13)

		local curSkill, maxSkill = self:GetPlayerSkillRank(self.gatherProf)
		local elapsedHr = math.max(0.01, ((time() - (self.gatherSession.startedAt or time())) / 3600))
		local nodesHr = math.floor((self.gatherSession.nodes or 0) / elapsedHr)
		local gph = math.floor((self.gatherSession.copperEst or 0) / elapsedHr)

		local sumCard = UI:CreateCard(p, w, 40)
		sumCard:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -30)
		local sLbl = UI:CreateLabel(sumCard, string.format("|cff4ade80%s|r Skill: |cffffffff%d/%d|r · Session: %d Knoten (%d/Std) · Live-Wert: %s/Std",
			self.gatherProf, curSkill, maxSkill, self.gatherSession.nodes or 0, nodesHr, FormatGold(gph)), 1, 1, 1, "GameFontHighlightSmall")
		sLbl:SetPoint("LEFT", sumCard, "LEFT", 10, 0)

		local resetBtn = UI:CreateButton(sumCard, "Session Reset", 96, 22, function()
			PluribusHiveForever.gatherSession = { startedAt = time(), nodes = 0, items = 0, copperEst = 0, byItem = {} }
			PluribusHiveForever:RefreshWindow()
		end)
		resetBtn:SetPoint("RIGHT", sumCard, "RIGHT", -8, 0)

		local scroll = UI:CreateScrollFrame(p, "PluribusForeverGatherScroll", w, 376)
		scroll:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -76)
		local sc = scroll.content
		local brackets = data.GATHERING_GUIDES[self.gatherProf] or {}
		local gy = -4
		for idx, br in ipairs(brackets) do
			local active = (curSkill >= (br.min - 1) and curSkill < br.max)
			local estGph = self:EstimateBracketGPH(br)
			local row = UI:CreateListRow(sc, w - 26, 52, idx)
			row:SetPoint("TOPLEFT", sc, "TOPLEFT", 2, gy)

			local badge = active and "|cff4ade80[EMPFOHLEN]|r " or string.format("|cff38bdf8[%d–%d]|r ", br.min, br.max)
			local l1 = UI:CreateLabel(row, string.format("%s|cffffffff%s|r · ~%d Knoten/Std · Est. %s/Std", badge, br.de or br.zone, br.nodesPerHr or 40, FormatGold(estGph)), 1, 1, 1, "GameFontHighlightSmall")
			l1:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -5)
			local l2 = UI:CreateLabel(row, "Vorkommen: |cfffbbf24" .. tostring(br.nodes) .. "|r", 0.80, 0.86, 0.94, "GameFontHighlightSmall")
			l2:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -20)
			local l3 = UI:CreateLabel(row, "Tipp: " .. tostring(br.tip), 0.62, 0.72, 0.82, "GameFontHighlightSmall")
			l3:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 8, 4)

			local routeBtn = UI:CreateButton(row, "Route + Tracker", 104, 22, function()
				local gSteps = {}
				for _, b2 in ipairs(brackets) do
					gSteps[#gSteps + 1] = {
						title = string.format("[%d-%d] %s", b2.min or 1, b2.max or 300, b2.de or b2.zone),
						note = tostring(b2.nodes or ""),
						zone = b2.zone,
						x = b2.x,
						y = b2.y,
					}
				end
				PluribusHiveForever:SetActiveGuide({
					id = "gather:" .. tostring(PluribusHiveForever.gatherProf),
					kind = "Sammeln",
					title = PluribusHiveForever.gatherProf,
					steps = gSteps,
					currentIdx = idx,
					autoRoute = true,
				})
			end, active)
			routeBtn:SetPoint("RIGHT", row, "RIGHT", -8, 0)
			gy = gy - 56
		end
		sc:SetHeight(math.max(360, math.abs(gy) + 12))
	end
end

-- ============================================================================
-- 8. INITIALIZATION & ZERO-CLEU EVENT LISTENERS
-- ============================================================================
local GATHER_ITEM_SET = nil
local function IsGatherItem(itemID)
	if not GATHER_ITEM_SET then
		GATHER_ITEM_SET = {}
		local data = _G.PluribusHiveForeverData
		if data and data.GATHERING_GUIDES then
			for _, list in pairs(data.GATHERING_GUIDES) do
				for _, br in ipairs(list) do
					for _, id in ipairs(br.itemIDs or {}) do GATHER_ITEM_SET[id] = true end
				end
			end
		end
	end
	return GATHER_ITEM_SET[tonumber(itemID)] == true
end

function PluribusHiveForever:Initialize()
	if self.initialized then return end
	self.initialized = true
	self.gatherSession.startedAt = time()
	self:LoadConfig()

	-- Build periodic ticker for Tracker + Live Dock Arrival Alerts (1.0s cadence, lightweight)
	local ev = CreateFrame("Frame")
	for _, e in ipairs({
		"PLAYER_ENTERING_WORLD",
		"CHAT_MSG_LOOT",
		"QUEST_TURNED_IN",
		"QUEST_LOG_UPDATE",
		"SKILL_LINES_CHANGED",
		"ZONE_CHANGED_NEW_AREA",
	}) do
		pcall(ev.RegisterEvent, ev, e)
	end

	ev:SetScript("OnEvent", function(_, event, arg1)
		if event == "PLAYER_ENTERING_WORLD" then
			PluribusHiveForever:HookWorldMapShiftClick()
			PluribusHiveForever:UpdateTracker()
		elseif event == "CHAT_MSG_LOOT" and type(arg1) == "string" then
			local idStr = arg1:match("Hitem:(%d+):")
			local itemID = tonumber(idStr)
			if itemID then
				-- GearQuest Hunt Drop Detection!
				if PluribusHiveForever:IsItemHunted(itemID) then
					local h = PluribusHiveForever.config.huntedItems[itemID]
					PluribusHiveForever:ShowGearQuestToast(h.name or ("Item #" .. itemID), "Gedroppt! (" .. tostring(h.source or "") .. ")")
					PluribusHiveForever.config.huntedItems[itemID] = nil
					PluribusHiveForever:SaveConfig()
					PluribusHiveForever:UpdateTracker()
				end
				-- Gathering Guide Session Tracker!
				if IsGatherItem(itemID) then
					local qty = tonumber(arg1:match("x(%d+)")) or 1
					local gs = PluribusHiveForever.gatherSession
					gs.nodes = (gs.nodes or 0) + 1
					gs.items = (gs.items or 0) + qty
					gs.copperEst = (gs.copperEst or 0) + (PluribusHiveForever:GetMarketUnitPrice(itemID) * qty)
				end
			end
		else
			PluribusHiveForever:ScheduleTrackerUpdate()
		end
	end)

	local accum = 0
	ev:SetScript("OnUpdate", function(_, elapsed)
		accum = accum + (elapsed or 0)
		if accum >= 1.5 then
			accum = 0
			PluribusHiveForever:CheckDockAlerts()
			if PluribusHiveForever.trackerFrame and PluribusHiveForever.trackerFrame:IsVisible() then
				PluribusHiveForever:UpdateTracker()
			end
		end
	end)

	if _G.PluribusMessaging and _G.PluribusMessaging.Subscribe then
		_G.PluribusMessaging:Subscribe("HIVE_ROUTE_CHANGED", function()
			PluribusHiveForever:UpdateTracker()
			if PluribusHiveForever.window and PluribusHiveForever.window:IsVisible() then
				PluribusHiveForever:RefreshWindow()
			end
		end)
	end

	self:HookWorldMapShiftClick()
	self:UpdateTracker()
end

return PluribusHiveForever
