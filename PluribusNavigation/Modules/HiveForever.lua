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
		local unitP = tonumber(self:GetMarketUnitPrice(m.id)) or 0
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
		local p = tonumber(self:GetMarketUnitPrice(id)) or 0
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
	body:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -8, 28)
	f.body = body

	local txt = UI:CreateLabel(body, "", 0.88, 0.92, 0.98, "GameFontHighlightSmall")
	txt:SetPoint("TOPLEFT", body, "TOPLEFT", 0, 0)
	txt:SetWidth(234)
	txt:SetJustifyH("LEFT")
	f.txt = txt

	-- Journey control bar (shown whenever a 1-60 or Wayfinder guide journey is active)
	local ctrlBar = CreateFrame("Frame", nil, f)
	ctrlBar:SetHeight(20)
	ctrlBar:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 8, 5)
	ctrlBar:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -18, 5)
	f.ctrlBar = ctrlBar

	local prevBtn = UI:CreateButton(ctrlBar, "<", 22, 18, function()
		local hc = _G.PluribusHiveCompute
		if hc and hc.activeGuideRoute and hc.activeGuideRoute.active then
			hc:AdvanceGuideStep(-1)
		elseif PluribusHiveForever.activeGuide then
			PluribusHiveForever:AdvanceActiveGuide(-1)
		end
	end)
	prevBtn:SetPoint("LEFT", ctrlBar, "LEFT", 0, 0)

	local doneNextBtn = UI:CreateButton(ctrlBar, "Erledigt -> Weiter", 118, 18, function()
		local hc = _G.PluribusHiveCompute
		if hc and hc.activeGuideRoute and hc.activeGuideRoute.active then
			hc:CompleteCurrentGuideStep()
		elseif PluribusHiveForever.activeGuide then
			PluribusHiveForever:CompleteCurrentActiveGuideStep()
		end
	end, true)
	doneNextBtn:SetPoint("LEFT", prevBtn, "RIGHT", 3, 0)

	local nextBtn = UI:CreateButton(ctrlBar, ">", 22, 18, function()
		local hc = _G.PluribusHiveCompute
		if hc and hc.activeGuideRoute and hc.activeGuideRoute.active then
			hc:AdvanceGuideStep(1)
		elseif PluribusHiveForever.activeGuide then
			PluribusHiveForever:AdvanceActiveGuide(1)
		end
	end)
	nextBtn:SetPoint("LEFT", doneNextBtn, "RIGHT", 3, 0)

	local stopBtn = UI:CreateButton(ctrlBar, "Stopp", 42, 18, function()
		local hc = _G.PluribusHiveCompute
		if hc and hc.activeGuideRoute and hc.activeGuideRoute.active then
			hc:StopGuideRoute()
		end
		if PluribusHiveForever.activeGuide then
			PluribusHiveForever:ClearActiveGuide()
		end
	end)
	stopBtn:SetPoint("LEFT", nextBtn, "RIGHT", 3, 0)
	ctrlBar:Hide()

	if UI.MakeResizable then
		UI:MakeResizable(f, {
			storageKey = "PluribusForeverTracker",
			minWidth = 232,
			minHeight = 76,
			maxWidth = 680,
			maxHeight = 560,
			defaultWidth = 252,
			defaultHeight = 168,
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

local function GetPlayerZoneAndCoordsForever()
	local zone = (GetRealZoneText and GetRealZoneText()) or (GetZoneText and GetZoneText()) or ""
	if C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition then
		local mapID = C_Map.GetBestMapForUnit("player")
		if mapID then
			local pos = C_Map.GetPlayerMapPosition(mapID, "player")
			if pos and pos.GetXY then
				local px, py = pos:GetXY()
				if px and py and (px > 0 or py > 0) then
					return zone, px * 100, py * 100
				end
			end
		end
	end
	if GetPlayerMapPosition then
		local px, py = GetPlayerMapPosition("player")
		if px and py and (px > 0 or py > 0) then
			return zone, px * 100, py * 100
		end
	end
	return zone, nil, nil
end

function PluribusHiveForever:IsActiveGuideStepDone(step, guide)
	if not step then return false end
	if step.done == true then return true end
	if step.questID and self:IsQuestCompleted(step.questID) then
		return true
	end
	if type(step.questIDs) == "table" and #step.questIDs > 0 then
		local d, t = self:GetChapterProgress(step.questIDs)
		if t > 0 and d >= t then return true end
	end
	if step.skillProf and step.targetSkill then
		local curSkill = self:GetPlayerSkillRank(step.skillProf)
		if curSkill >= (tonumber(step.targetSkill) or 999) then
			return true
		end
	end
	if step.itemID then
		if GetItemCount and (GetItemCount(step.itemID, true) or 0) > 0 then
			return true
		end
		if guide and guide.kind == "GearQuest" and step.wasHunted and not self:IsItemHunted(step.itemID) then
			return true
		end
	end
	if step.completeOnArrive and step.zone and tonumber(step.x) and tonumber(step.y) then
		local pZone, px, py = GetPlayerZoneAndCoordsForever()
		if px and py and pZone ~= "" and tostring(pZone):lower() == tostring(step.zone):lower() then
			local dx = px - tonumber(step.x)
			local dy = py - tonumber(step.y)
			if math.sqrt(dx * dx + dy * dy) <= 2.5 then
				return true
			end
		end
	end
	return false
end

function PluribusHiveForever:NavigateToActiveGuideStep(step, guideTitle)
	if not step then return false end
	if step.zone and step.zone ~= "" and tonumber(step.x) and tonumber(step.y) then
		return self:PlanJourneyTo(step.zone, tonumber(step.x), tonumber(step.y), step.title or guideTitle or "Guide-Ziel")
	end
	return false
end

function PluribusHiveForever:SetActiveGuide(guideDef)
	if not guideDef or not guideDef.steps or #guideDef.steps == 0 then return false end
	-- Clear any competing 1-60 Leveling Guide route so only one journey drives auto-navigation
	local hc = _G.PluribusHiveCompute
	if hc and hc.activeGuideRoute and hc.activeGuideRoute.active and hc.StopGuideRoute then
		pcall(hc.StopGuideRoute, hc)
	end

	local ag = {
		id = guideDef.id or "forever_guide",
		kind = guideDef.kind or "GUIDE",
		title = guideDef.title or "Guide",
		steps = guideDef.steps,
		currentIdx = math.max(1, math.min(#guideDef.steps, tonumber(guideDef.currentIdx) or 1)),
	}
	-- If no explicit start index was forced, automatically skip already-completed steps!
	if not guideDef.forceStartIdx then
		local firstOpen = nil
		for i = ag.currentIdx, #ag.steps do
			if not self:IsActiveGuideStepDone(ag.steps[i], ag) then
				firstOpen = i
				break
			end
		end
		if firstOpen then ag.currentIdx = firstOpen end
	end

	self.activeGuide = ag
	self.config.activeGuide = ag
	self.config.showTracker = true
	self.config.trackerCollapsed = false
	self:SaveConfig()

	local cur = ag.steps[ag.currentIdx]
	if cur and guideDef.autoRoute ~= false then
		self:NavigateToActiveGuideStep(cur, ag.title)
	end
	if _G.PluribusUIFramework and _G.PluribusUIFramework.ShowNotification and cur then
		_G.PluribusUIFramework:ShowNotification(
			string.format("|cff38bdf8Aktuelle Reise gestartet (%d/%d):|r %s", ag.currentIdx, #ag.steps, tostring(cur.title or ag.title)),
			3.0
		)
	end
	self:UpdateTracker()
	if self.window and self.window:IsVisible() then self:RefreshWindow() end
	return true
end

function PluribusHiveForever:SetGuideAsJourney(guideDef)
	return self:SetActiveGuide(guideDef)
end

function PluribusHiveForever:AdvanceActiveGuide(delta)
	local ag = self.activeGuide
	if not ag or not ag.steps or #ag.steps == 0 then return false end
	ag.currentIdx = math.max(1, math.min(#ag.steps, (ag.currentIdx or 1) + (delta or 1)))
	self.config.activeGuide = ag
	self:SaveConfig()
	local cur = ag.steps[ag.currentIdx]
	if cur then
		self:NavigateToActiveGuideStep(cur, ag.title)
	end
	self:UpdateTracker()
	if self.window and self.window:IsVisible() then self:RefreshWindow() end
	return true
end

function PluribusHiveForever:CompleteCurrentActiveGuideStep()
	local ag = self.activeGuide
	if not ag or not ag.steps or #ag.steps == 0 then return false end
	local cur = ag.steps[ag.currentIdx or 1]
	if cur then cur.done = true end

	local nextIdx = nil
	for i = (ag.currentIdx or 1) + 1, #ag.steps do
		if not self:IsActiveGuideStepDone(ag.steps[i], ag) then
			nextIdx = i
			break
		end
	end
	if nextIdx then
		ag.currentIdx = nextIdx
		self.config.activeGuide = ag
		self:SaveConfig()
		local nxt = ag.steps[nextIdx]
		self:NavigateToActiveGuideStep(nxt, ag.title)
		if _G.PluribusUIFramework and _G.PluribusUIFramework.ShowNotification then
			_G.PluribusUIFramework:ShowNotification(
				string.format("|cff4ade80Aufgabe erledigt!|r Nächster Schritt (%d/%d): |cfffbbf24%s|r", nextIdx, #ag.steps, tostring(nxt.title or "")),
				3.0
			)
		end
	else
		self.config.activeGuide = nil
		self:SaveConfig()
		if _G.PluribusUIFramework and _G.PluribusUIFramework.ShowNotification then
			_G.PluribusUIFramework:ShowNotification("|cff4ade80Alle Aufgaben dieser Guide-Reise abgeschlossen!|r", 3.5)
		end
		self.activeGuide = nil
	end
	self:UpdateTracker()
	if self.window and self.window:IsVisible() then self:RefreshWindow() end
	return true
end

function PluribusHiveForever:CheckAutoAdvanceActiveGuide()
	local ag = self.activeGuide
	if not ag or not ag.steps or #ag.steps == 0 then return false end
	local idx = math.max(1, math.min(#ag.steps, tonumber(ag.currentIdx) or 1))
	local cur = ag.steps[idx]
	if not cur then return false end
	if not self:IsActiveGuideStepDone(cur, ag) then return false end

	cur.done = true
	local nextIdx = nil
	for i = idx + 1, #ag.steps do
		if not self:IsActiveGuideStepDone(ag.steps[i], ag) then
			nextIdx = i
			break
		end
	end
	if nextIdx then
		ag.currentIdx = nextIdx
		self.config.activeGuide = ag
		self:SaveConfig()
		local nxt = ag.steps[nextIdx]
		self:NavigateToActiveGuideStep(nxt, ag.title)
		if _G.PluribusUIFramework and _G.PluribusUIFramework.ShowNotification then
			_G.PluribusUIFramework:ShowNotification(
				string.format("|cff4ade80Auto-Fortschritt (%d/%d):|r Nächste Aufgabe -> |cfffbbf24%s|r", nextIdx, #ag.steps, tostring(nxt.title or "")),
				3.2
			)
		end
	else
		self.activeGuide = nil
		self.config.activeGuide = nil
		self:SaveConfig()
		if _G.PluribusUIFramework and _G.PluribusUIFramework.ShowNotification then
			_G.PluribusUIFramework:ShowNotification("|cff4ade80Guide-Reise vollständig abgeschlossen!|r", 3.5)
		end
	end
	self:UpdateTracker()
	if self.window and self.window:IsVisible() then self:RefreshWindow() end
	return true
end

function PluribusHiveForever:ClearActiveGuide(silent)
	self.activeGuide = nil
	self.config.activeGuide = nil
	self:SaveConfig()
	if not silent then
		self:ClearJourney()
	end
	self:UpdateTracker()
	if self.window and self.window:IsVisible() then self:RefreshWindow() end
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
	local hasActiveGuide = false

	-- 0. Active 1-60 / WoW-Pro Guide Route (with current + instructions + 40/40 QL alert + next 3 upcoming steps!)
	local hc = _G.PluribusHiveCompute
	local gSum = hc and hc.GetActiveGuideSummary and hc:GetActiveGuideSummary() or nil
	if gSum and gSum.active and gSum.currentStep then
		hasContent = true
		hasActiveGuide = true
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

	-- 0b. Active Forever Multi-Step Guide (SkillUp / Adventure / GearQuest / Gathering)
	local ag = self.activeGuide
	if ag and ag.steps and #ag.steps > 0 then
		hasContent = true
		hasActiveGuide = true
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
		if f.ctrlBar then f.ctrlBar:Hide() end
		if f._plbResizeGrip then f._plbResizeGrip:Hide() end
		f:SetHeight(24)
		if f.colBtn and f.colBtn.SetText then f.colBtn:SetText("+") end
	else
		f.body:Show()
		if f.ctrlBar then f.ctrlBar:SetShown(hasActiveGuide) end
		if f._plbResizeGrip then f._plbResizeGrip:Show() end
		f.txt:SetWidth(math.max(180, math.floor((f:GetWidth() or 252) - 18)))
		f.txt:SetText(table.concat(lines, "\n"))
		local ctrlPad = hasActiveGuide and 28 or 6
		local autoH = math.max(76, math.min(290, 34 + ctrlPad + #lines * 14))
		if f._userSizedH then
			f:SetHeight(math.max(76, f._userSizedH))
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

local function ClampForeverLabel(lbl, maxW)
	if not lbl then return end
	if lbl.SetWidth then lbl:SetWidth(math.max(60, math.floor(maxW or 180))) end
	if lbl.SetHeight then lbl:SetHeight(15) end
	if lbl.SetJustifyH then lbl:SetJustifyH("LEFT") end
	if lbl.SetWordWrap then pcall(lbl.SetWordWrap, lbl, false) end
	if lbl.SetMaxLines then pcall(lbl.SetMaxLines, lbl, 1) end
end

function PluribusHiveForever:RenderTabInto(tabKey, p, width, height, onRefresh)
	local UI = _G.PluribusUIFramework
	local data = _G.PluribusHiveForeverData
	if not UI or not data or not p then return end

	local w = math.max(260, math.floor(tonumber(width) or (p.GetWidth and p:GetWidth()) or 720))
	local h = math.max(240, math.floor(tonumber(height) or (p.GetHeight and p:GetHeight()) or 440))
	local tab = tabKey or self.activeTab or "shortestpath"
	local refreshFn = onRefresh or function() self:RefreshWindow() end

	-- ------------------------------------------------------------------------
	-- TAB 1: SHORTEST PATH FOREVER
	-- ------------------------------------------------------------------------
	if tab == "shortestpath" then
		local topH = (w >= 540) and 126 or 148
		local topCard = UI:CreateSection(p, "Multi-Modaler Routenplaner & Live-Schiffszeiten (Alt+Klick auf Weltkarte!)", w, topH)
		topCard:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -2)

		local pf = _G.PluribusHivePathfinder
		local activeTxt = "|cff94a3b8Keine aktive Route — wähle unten einen Dienst oder Alt+Klicke auf die Weltkarte.|r"
		if pf and pf.activeRoute then
			local r = pf.activeRoute
			activeTxt = string.format("|cff4ade80Aktive Route:|r %s (%s) · ETA: |cfffbbf24%s|r", tostring(r.destLabel or r.destZone), tostring(r.destZone or ""), FormatTimeMMSS(r.totalSec or 0))
		end
		local aLbl = UI:CreateLabel(topCard, activeTxt, 1, 1, 1, "GameFontHighlightSmall")
		aLbl:SetPoint("TOPLEFT", topCard, "TOPLEFT", 10, -24)
		ClampForeverLabel(aLbl, w - 246)

		local clearBtn = UI:CreateButton(topCard, "Route löschen", 100, 20, function()
			PluribusHiveForever:ClearJourney()
			refreshFn()
		end)
		clearBtn:SetPoint("TOPRIGHT", topCard, "TOPRIGHT", -8, -22)

		local navBtn = UI:CreateButton(topCard, "Pathfinder-Karte", 114, 20, function()
			if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
				_G.PluribusMainFrame:OpenToTab("Navigation")
			end
		end, true)
		navBtn:SetPoint("RIGHT", clearBtn, "LEFT", -6, 0)

		-- Live Boat / Zeppelin Departure Row (responsive card width)
		local sched = self:GetLiveTransitSchedule()
		local cardCount = (w >= 620) and math.min(3, #sched) or ((w >= 420) and math.min(2, #sched) or math.min(1, #sched))
		local cardW = (cardCount > 0) and math.floor((w - 20 - (cardCount - 1) * 8) / cardCount) or (w - 20)
		local sx = 10
		for idx = 1, cardCount do
			local s = sched[idx]
			local box = UI:CreateCard(topCard, cardW, 62)
			box:SetPoint("TOPLEFT", topCard, "TOPLEFT", sx, -50)
			local kindTag = s.kind == "zeppelin" and "|cfff87171ZEPPELIN|r" or "|cff38bdf8SCHIFF|r"
			local t1 = UI:CreateLabel(box, kindTag .. " " .. s.fromLabel .. " <-> " .. s.toLabel, 1, 1, 1, "GameFontHighlightSmall")
			t1:SetPoint("TOPLEFT", box, "TOPLEFT", 8, -7)
			ClampForeverLabel(t1, cardW - 14)
			local syncBadge = s.synced and "|cff4ade80Gilde-Sync|r" or "|cff94a3b8Geschätzt|r"
			local t2 = UI:CreateLabel(box, "Abfahrt: |cfffbbf24" .. FormatTimeMMSS(s.waitSec) .. "|r · " .. syncBadge, 0.85, 0.90, 0.96, "GameFontHighlightSmall")
			t2:SetPoint("TOPLEFT", box, "TOPLEFT", 8, -25)
			ClampForeverLabel(t2, cardW - 14)
			local t3 = UI:CreateLabel(box, "Fahrt: ~" .. tostring(s.sailSec) .. "s · Zyklus: " .. tostring(s.cycleSec) .. "s", 0.62, 0.70, 0.80, "GameFontHighlightSmall")
			t3:SetPoint("TOPLEFT", box, "TOPLEFT", 8, -42)
			ClampForeverLabel(t3, cardW - 14)
			sx = sx + cardW + 8
		end

		-- Nearby Services Filter Pills (auto-wrapped)
		local fx, fy = 2, -(topH + 8)
		for _, sk in ipairs(data.SERVICE_KINDS) do
			local bw = math.min(90, math.max(52, #sk.label * 5 + 14))
			if fx > 2 and (fx + bw) > w then
				fx = 2
				fy = fy - 24
			end
			local fb = UI:CreateButton(p, sk.label:sub(1, 12), bw, 20, function()
				PluribusHiveForever.serviceFilter = sk.id
				refreshFn()
			end)
			fb:SetPoint("TOPLEFT", p, "TOPLEFT", fx, fy)
			if fb.SetActiveState then fb:SetActiveState(self.serviceFilter == sk.id) end
			fx = fx + bw + 4
		end
		local listTopY = fy - 26

		local scroll = UI:CreateScrollFrame(p, "PluribusForeverServicesScroll", w, math.max(160, h - math.abs(listTopY) - 6))
		scroll:SetPoint("TOPLEFT", p, "TOPLEFT", 2, listTopY)
		local sc = scroll.content
		local rowW = math.max(220, w - 26)
		local services = self:GetNearbyServices(self.serviceFilter)
		local sy = -4
		for idx, svc in ipairs(services) do
			local row = UI:CreateListRow(sc, rowW, 28, idx)
			row:SetPoint("TOPLEFT", sc, "TOPLEFT", 2, sy)
			local kColor = (svc.kind == "DUNGEON" and "|cffa855f7") or (svc.kind == "AH" and "|cfffbbf24") or (svc.kind == "FLIGHT" and "|cff38bdf8") or "|cff4ade80"
			local l1 = UI:CreateLabel(row, string.format("%s[%s]|r |cffffffff%s|r · |cff94a3b8%s (~%s)|r", kColor, svc.kind, svc.name, svc.zone, FormatTimeMMSS(svc.estSec)), 1, 1, 1, "GameFontHighlightSmall")
			l1:SetPoint("LEFT", row, "LEFT", 8, 0)
			ClampForeverLabel(l1, rowW - 94)
			local rBtn = UI:CreateButton(row, "Route", 74, 20, function()
				PluribusHiveForever:PlanJourneyTo(svc.zone, svc.x, svc.y, svc.name)
				refreshFn()
			end, true)
			rBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)
			sy = sy - 30
		end
		sc:SetHeight(math.max(180, math.abs(sy) + 12))

	-- ------------------------------------------------------------------------
	-- TAB 2: SKILLUP FOREVER (1-300 OPTIMIZER + JOURNEY MODE)
	-- ------------------------------------------------------------------------
	elseif tab == "skillup" then
		local px, py = 2, -2
		for _, pr in ipairs(data.SKILLUP_PROFS) do
			local bw = 84
			if px > 2 and (px + bw) > w then
				px = 2
				py = py - 25
			end
			local pb = UI:CreateButton(p, pr.label, bw, 22, function()
				PluribusHiveForever.skillProf = pr.id
				refreshFn()
			end)
			pb:SetPoint("TOPLEFT", p, "TOPLEFT", px, py)
			if pb.SetActiveState then pb:SetActiveState(self.skillProf == pr.id) end
			px = px + bw + 4
		end
		local afterProfY = py - 28

		local curSkill, maxSkill = self:GetPlayerSkillRank(self.skillProf)
		local steps = data.SKILLUP_GUIDES[self.skillProf] or {}
		local totalEstCopper = 0
		for _, st in ipairs(steps) do
			if st.max > curSkill then
				local _, tot = self:EstimateStepCost(st)
				totalEstCopper = totalEstCopper + tot
			end
		end

		local guideId = "skillup:" .. tostring(self.skillProf)
		local isThisJourney = (self.activeGuide and self.activeGuide.id == guideId) == true

		local sumCard = UI:CreateCard(p, w, 40)
		sumCard:SetPoint("TOPLEFT", p, "TOPLEFT", 2, afterProfY)
		local sLbl = UI:CreateLabel(sumCard, string.format("|cff38bdf8%s|r · Skill: |cff4ade80%d/%d|r · Restkosten: %s",
			self.skillProf, curSkill, maxSkill, FormatGold(totalEstCopper)), 1, 1, 1, "GameFontHighlightSmall")
		sLbl:SetPoint("LEFT", sumCard, "LEFT", 10, 0)
		ClampForeverLabel(sLbl, w - 200)

		local journeyBtn = UI:CreateButton(sumCard, isThisJourney and "Reise aktiv (Stopp)" or "Als aktuelle Reise starten", 178, 22, function()
			if isThisJourney then
				PluribusHiveForever.config.pinnedSkillProf = nil
				PluribusHiveForever:ClearActiveGuide()
			else
				PluribusHiveForever.config.pinnedSkillProf = PluribusHiveForever.skillProf
				local gSteps = {}
				local startI = 1
				for i, st in ipairs(steps) do
					gSteps[#gSteps + 1] = {
						title = string.format("%d-%d: %s (x%d)", st.min or 1, st.max or 300, tostring(st.recipe or ""), st.crafts or 1),
						note = st.note or "",
						skillProf = PluribusHiveForever.skillProf,
						targetSkill = st.max or 300,
					}
					if curSkill >= (st.min - 1) and curSkill < st.max then startI = i end
				end
				PluribusHiveForever:SetGuideAsJourney({
					id = guideId,
					kind = "SkillUp",
					title = PluribusHiveForever.skillProf .. " (1-300)",
					steps = gSteps,
					currentIdx = startI,
					autoRoute = false,
				})
			end
			refreshFn()
		end, not isThisJourney)
		journeyBtn:SetPoint("RIGHT", sumCard, "RIGHT", -8, 0)

		local listY = afterProfY - 46
		local scroll = UI:CreateScrollFrame(p, "PluribusForeverSkillUpScroll", w, math.max(160, h - math.abs(listY) - 6))
		scroll:SetPoint("TOPLEFT", p, "TOPLEFT", 2, listY)
		local sc = scroll.content
		local rowW = math.max(220, w - 26)
		local sy = -4

		for idx, st in ipairs(steps) do
			local done = curSkill >= st.max
			local isCurrent = (curSkill >= (st.min - 1) and curSkill < st.max)
			local chance, _, cHex = self:GetSkillUpChance(math.max(curSkill, st.min), st.orange, st.yellow, st.green, st.gray)
			local _, totC = self:EstimateStepCost(st)

			local row = UI:CreateListRow(sc, rowW, 46, idx)
			row:SetPoint("TOPLEFT", sc, "TOPLEFT", 2, sy)

			local badge = done and "|cff4ade80[FERTIG]|r " or (isCurrent and "|cfffbbf24[AKTIV]|r " or "|cff94a3b8")
			local textW = math.max(100, rowW - 180)
			local l1 = UI:CreateLabel(row, string.format("%s|cffffffff%d–%d:|r %s%s|r |cff94a3b8(x%d · %d%%)|r",
				badge, st.min, st.max, cHex, st.recipe, st.crafts, chance), 1, 1, 1, "GameFontHighlightSmall")
			l1:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -6)
			ClampForeverLabel(l1, textW)

			local matParts = {}
			for _, m in ipairs(st.mats or {}) do
				table.insert(matParts, string.format("%dx %s", (m.qty or 1) * (st.crafts or 1), m.name))
			end
			local l2 = UI:CreateLabel(row, "Zutaten: " .. table.concat(matParts, ", ") .. "  ·  " .. tostring(st.note or ""), 0.72, 0.80, 0.90, "GameFontHighlightSmall")
			l2:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -24)
			ClampForeverLabel(l2, textW)

			local costLbl = UI:CreateLabel(row, FormatGold(totC), 1, 1, 1, "GameFontHighlightSmall")
			costLbl:SetPoint("RIGHT", row, "RIGHT", -108, 0)

			local shopBtn = UI:CreateButton(row, "+ Einkauf", 94, 22, function()
				PluribusHiveForever:SyncSkillStepToShopping(PluribusHiveForever.skillProf, st)
			end, isCurrent)
			shopBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)
			sy = sy - 50
		end
		sc:SetHeight(math.max(200, math.abs(sy) + 12))

	-- ------------------------------------------------------------------------
	-- TAB 3: ADVENTURE GUIDE FOREVER (1-60 CHAPTERS & CLASS QUESTS)
	-- ------------------------------------------------------------------------
	elseif tab == "adventure" then
		local topX, topY = 2, -2
		local zBtn = UI:CreateButton(p, "Zonen-Kapitel (1-60)", 148, 22, function()
			PluribusHiveForever.advMode = "zones"
			refreshFn()
		end)
		zBtn:SetPoint("TOPLEFT", p, "TOPLEFT", topX, topY)
		if zBtn.SetActiveState then zBtn:SetActiveState(self.advMode == "zones") end
		topX = topX + 154

		local cBtn = UI:CreateButton(p, "Klassen-Quests (" .. self:GetPlayerClass() .. ")", 168, 22, function()
			PluribusHiveForever.advMode = "class"
			refreshFn()
		end)
		cBtn:SetPoint("TOPLEFT", p, "TOPLEFT", topX, topY)
		if cBtn.SetActiveState then cBtn:SetActiveState(self.advMode == "class") end
		topX = topX + 174

		if self.advMode == "zones" then
			local lvW = 178
			if topX + lvW > w then topX = 2; topY = topY - 26 end
			local lvBtn = UI:CreateButton(p, self.advOnlyMyLevel and ("Filter: Mein Level (" .. self:GetPlayerLevel() .. ")") or "Filter: Alle Zonen (1-60)", lvW, 22, function()
				PluribusHiveForever.advOnlyMyLevel = not PluribusHiveForever.advOnlyMyLevel
				refreshFn()
			end)
			lvBtn:SetPoint("TOPLEFT", p, "TOPLEFT", topX, topY)
			if lvBtn.SetActiveState then lvBtn:SetActiveState(self.advOnlyMyLevel) end
		else
			local classGuideId = "classquests:" .. tostring(self:GetPlayerClass())
			local isClassJourney = (self.activeGuide and self.activeGuide.id == classGuideId) == true
			local cjW = 204
			if topX + cjW > w then topX = 2; topY = topY - 26 end
			local cjBtn = UI:CreateButton(p, isClassJourney and "Klassen-Reise stoppen" or "Als aktuelle Reise starten", cjW, 22, function()
				if isClassJourney then
					PluribusHiveForever:ClearActiveGuide()
				else
					local list = data.CLASS_QUESTS[self:GetPlayerClass()] or {}
					local gSteps = {}
					for _, cq in ipairs(list) do
						gSteps[#gSteps + 1] = {
							title = string.format("[Lv %d] %s", cq.lv or 1, tostring(cq.title or "")),
							note = tostring(cq.reward or ""),
							questID = cq.questID,
							zone = cq.zone,
							x = cq.x,
							y = cq.y,
						}
					end
					PluribusHiveForever:SetGuideAsJourney({
						id = classGuideId,
						kind = "Klasse",
						title = "Klassen-Quests (" .. self:GetPlayerClass() .. ")",
						steps = gSteps,
						currentIdx = 1,
						autoRoute = true,
					})
				end
				refreshFn()
			end, not isClassJourney)
			cjBtn:SetPoint("TOPLEFT", p, "TOPLEFT", topX, topY)
		end

		local listTopY = topY - 28
		local scroll = UI:CreateScrollFrame(p, "PluribusForeverAdvScroll", w, math.max(160, h - math.abs(listTopY) - 6))
		scroll:SetPoint("TOPLEFT", p, "TOPLEFT", 2, listTopY)
		local sc = scroll.content
		local rowW = math.max(220, w - 26)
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
					local zGuideId = "adv:" .. tostring(z.zone)
					local isZoneJourney = (self.activeGuide and self.activeGuide.id == zGuideId) == true
					local cardH = 34 + #z.chapters * 30
					local card = UI:CreateSection(sc, string.format("%s (Lv %d-%d) · %d/%d", z.de or z.zone, z.minL, z.maxL, zDone, zTot), rowW, cardH)
					card:SetPoint("TOPLEFT", sc, "TOPLEFT", 2, sy)

					local zRef = z
					local rZoneBtn = UI:CreateButton(card, isZoneJourney and "Reise aktiv (Stopp)" or "Als aktuelle Reise starten", 164, 18, function()
						if isZoneJourney then
							PluribusHiveForever:ClearActiveGuide()
						else
							local gSteps = {}
							for _, ch in ipairs(zRef.chapters or {}) do
								gSteps[#gSteps + 1] = {
									title = ch.title,
									note = ch.hub or zRef.zone,
									questIDs = ch.questIDs,
									zone = zRef.zone,
									x = ch.x or zRef.x,
									y = ch.y or zRef.y,
								}
							end
							PluribusHiveForever:SetGuideAsJourney({
								id = zGuideId,
								kind = "Abenteuer",
								title = zRef.de or zRef.zone,
								steps = gSteps,
								currentIdx = 1,
								autoRoute = true,
							})
						end
						refreshFn()
					end, not isZoneJourney)
					rZoneBtn:SetPoint("TOPRIGHT", card, "TOPRIGHT", -8, -4)

					local cy = -28
					for cIdx, ch in ipairs(z.chapters) do
						local d, t = self:GetChapterProgress(ch.questIDs)
						local complete = (t > 0 and d >= t)
						local row = UI:CreateListRow(card, math.max(180, rowW - 16), 26, cIdx)
						row:SetPoint("TOPLEFT", card, "TOPLEFT", 8, cy)
						local stIcon = complete and "|cff4ade80[OK]|r " or string.format("|cfffbbf24[%d/%d]|r ", d, t)
						local cl = UI:CreateLabel(row, stIcon .. "|cffffffff" .. ch.title .. "|r  |cff94a3b8— " .. tostring(ch.hub or "") .. "|r", 1, 1, 1, "GameFontHighlightSmall")
						cl:SetPoint("LEFT", row, "LEFT", 8, 0)
						ClampForeverLabel(cl, math.max(80, rowW - 108))

						local chRef = ch
						local cIdxRef = cIdx
						local pinCh = UI:CreateButton(row, "Ab hier", 64, 18, function()
							PluribusHiveForever:PinAdventureChapter(zRef.zone, chRef, zRef.x, zRef.y)
							local gSteps = {}
							for _, ch2 in ipairs(zRef.chapters or {}) do
								gSteps[#gSteps + 1] = {
									title = ch2.title,
									note = ch2.hub or zRef.zone,
									questIDs = ch2.questIDs,
									zone = zRef.zone,
									x = ch2.x or zRef.x,
									y = ch2.y or zRef.y,
								}
							end
							PluribusHiveForever:SetGuideAsJourney({
								id = zGuideId,
								kind = "Abenteuer",
								title = zRef.de or zRef.zone,
								steps = gSteps,
								currentIdx = cIdxRef,
								forceStartIdx = true,
								autoRoute = true,
							})
							refreshFn()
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
				local row = UI:CreateListRow(sc, rowW, 44, idx)
				row:SetPoint("TOPLEFT", sc, "TOPLEFT", 2, sy)
				local tag = done and "|cff4ade80[ABGESCHLOSSEN]|r " or string.format("|cfffbbf24[Lv %d]|r ", cq.lv or 1)
				local l1 = UI:CreateLabel(row, tag .. "|cffffffff" .. cq.title .. "|r", 1, 1, 1, "GameFontHighlightSmall")
				l1:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -6)
				ClampForeverLabel(l1, rowW - 100)
				local l2 = UI:CreateLabel(row, "Belohnung: |cff38bdf8" .. tostring(cq.reward) .. "|r · " .. tostring(cq.zone), 0.76, 0.84, 0.94, "GameFontHighlightSmall")
				l2:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -23)
				ClampForeverLabel(l2, rowW - 100)
				local cqRef = cq
				local goBtn = UI:CreateButton(row, "Route", 74, 22, function()
					PluribusHiveForever:PlanJourneyTo(cqRef.zone, cqRef.x, cqRef.y, cqRef.title)
					refreshFn()
				end, not done)
				goBtn:SetPoint("RIGHT", row, "RIGHT", -8, 0)
				sy = sy - 48
			end
		end
		sc:SetHeight(math.max(200, math.abs(sy) + 12))

	-- ------------------------------------------------------------------------
	-- TAB 4: GEARQUEST FOREVER (SLOT UPGRADES, 0-100 SCORE & JOURNEY MODE)
	-- ------------------------------------------------------------------------
	elseif tab == "gearquest" then
		local score, counted = self:GetCharacterGearQuestScore()
		local items = self:GetTopUpgrades(self.gqSlot, self.gqRole, self.gqLevelCap)
		local gqGuideId = "gearquest:" .. tostring(self.gqRole) .. ":" .. tostring(self.gqSlot)
		local isGQJourney = (self.activeGuide and self.activeGuide.kind == "GearQuest") == true

		local sumCard = UI:CreateCard(p, w, 40)
		sumCard:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -2)
		local scHex = score >= 80 and "|cff4ade80" or (score >= 55 and "|cfffbbf24" or "|cfff87171")
		local sLbl = UI:CreateLabel(sumCard, string.format("GearQuest: %s%d/100|r (%d Slots) · Rolle: |cff38bdf8%s|r",
			scHex, score, counted, self.gqRole == "AUTO" and ("Auto: " .. self:GetAutoRole()) or self.gqRole), 1, 1, 1, "GameFontHighlightSmall")
		sLbl:SetPoint("LEFT", sumCard, "LEFT", 10, 0)
		ClampForeverLabel(sLbl, w - 204)

		local gqJourneyBtn = UI:CreateButton(sumCard, isGQJourney and "Jagd-Reise stoppen" or "Als aktuelle Reise starten", 182, 22, function()
			if isGQJourney then
				PluribusHiveForever:ClearActiveGuide()
			else
				local sourceList = self:GetSortedHuntedItems()
				local fromHunts = (#sourceList > 0)
				if not fromHunts then sourceList = items end
				local gSteps = {}
				for i, it in ipairs(sourceList) do
					if i > 12 then break end
					gSteps[#gSteps + 1] = {
						title = tostring(it.name or "Upgrade") .. " (" .. tostring(it.source or it.zone or "") .. ")",
						note = tostring(it.source or ""),
						itemID = it.id,
						wasHunted = fromHunts,
						zone = it.zone,
						x = it.x,
						y = it.y,
					}
				end
				PluribusHiveForever:SetGuideAsJourney({
					id = gqGuideId,
					kind = "GearQuest",
					title = fromHunts and "GearQuest Jagd-Liste" or ("GearQuest " .. tostring(self.gqSlot)),
					steps = gSteps,
					currentIdx = 1,
					autoRoute = true,
				})
			end
			refreshFn()
		end, not isGQJourney)
		gqJourneyBtn:SetPoint("RIGHT", sumCard, "RIGHT", -8, 0)

		-- Role selector + Level cap (auto-wrapped)
		local roles = { "AUTO", "MELEE", "TANK", "HUNTER", "CASTER", "HEALER" }
		local rx, ry = 2, -48
		for _, r in ipairs(roles) do
			local bw = 64
			if rx > 2 and (rx + bw) > w then rx = 2; ry = ry - 24 end
			local rRef = r
			local rb = UI:CreateButton(p, rRef, bw, 20, function()
				PluribusHiveForever.gqRole = rRef
				refreshFn()
			end)
			rb:SetPoint("TOPLEFT", p, "TOPLEFT", rx, ry)
			if rb.SetActiveState then rb:SetActiveState(self.gqRole == rRef) end
			rx = rx + bw + 4
		end
		if rx + 186 > w then rx = 2; ry = ry - 24 end
		local lvMinus = UI:CreateButton(p, "Lv -10", 52, 20, function()
			PluribusHiveForever.gqLevelCap = math.max(20, (PluribusHiveForever.gqLevelCap or 60) - 10)
			refreshFn()
		end)
		lvMinus:SetPoint("TOPLEFT", p, "TOPLEFT", rx + 6, ry)
		local lvLbl = UI:CreateLabel(p, "Lv<=" .. tostring(self.gqLevelCap), 0.96, 0.80, 0.30, "GameFontHighlightSmall")
		lvLbl:SetPoint("LEFT", lvMinus, "RIGHT", 6, 0)
		local lvPlus = UI:CreateButton(p, "Lv +10", 52, 20, function()
			PluribusHiveForever.gqLevelCap = math.min(60, (PluribusHiveForever.gqLevelCap or 60) + 10)
			refreshFn()
		end)
		lvPlus:SetPoint("LEFT", lvLbl, "RIGHT", 6, 0)

		-- Slot selector (auto-wrapped)
		local sx, sySlot = 2, ry - 26
		for _, sl in ipairs(data.GEAR_SLOTS) do
			local bw = 82
			if sx > 2 and (sx + bw) > w then sx = 2; sySlot = sySlot - 22 end
			local slRef = sl
			local sb = UI:CreateButton(p, slRef.label, bw, 18, function()
				PluribusHiveForever.gqSlot = slRef.id
				refreshFn()
			end)
			sb:SetPoint("TOPLEFT", p, "TOPLEFT", sx, sySlot)
			if sb.SetActiveState then sb:SetActiveState(self.gqSlot == slRef.id) end
			sx = sx + bw + 4
		end

		local listY = sySlot - 24
		local scroll = UI:CreateScrollFrame(p, "PluribusForeverGQScroll", w, math.max(150, h - math.abs(listY) - 6))
		scroll:SetPoint("TOPLEFT", p, "TOPLEFT", 2, listY)
		local sc = scroll.content
		local rowW = math.max(220, w - 26)
		local iy = -4
		for idx, it in ipairs(items) do
			local itRef = it
			local hunted = self:IsItemHunted(it.id)
			local row = UI:CreateListRow(sc, rowW, 40, idx)
			row:SetPoint("TOPLEFT", sc, "TOPLEFT", 2, iy)
			local tHex = it.tier == "Raid BiS" and "|cffa855f7" or (it.tier == "Pre-BiS" and "|cff38bdf8" or "|cff4ade80")
			local textW = math.max(80, rowW - 160)
			local l1 = UI:CreateLabel(row, string.format("%s[%s]|r |cffffffff%s|r |cff94a3b8(%s · Lv%d)|r", tHex, it.tier, it.name, it.slot, it.reqLv or 1), 1, 1, 1, "GameFontHighlightSmall")
			l1:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -5)
			ClampForeverLabel(l1, textW)
			local l2 = UI:CreateLabel(row, "Quelle: " .. tostring(it.source) .. " (" .. tostring(it.zone) .. ")", 0.72, 0.80, 0.90, "GameFontHighlightSmall")
			l2:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -22)
			ClampForeverLabel(l2, textW)

			row:SetScript("OnEnter", function(selfRow)
				if GameTooltip then
					GameTooltip:SetOwner(selfRow, "ANCHOR_RIGHT")
					pcall(GameTooltip.SetHyperlink, GameTooltip, "item:" .. tostring(itRef.id))
					GameTooltip:Show()
				end
			end)
			row:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)

			local rBtn = UI:CreateButton(row, "Route", 62, 22, function()
				PluribusHiveForever:PlanJourneyTo(itRef.zone, itRef.x, itRef.y, itRef.name .. " (" .. itRef.source .. ")")
			end)
			rBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)

			local hBtn = UI:CreateButton(row, hunted and "Gejagt" or "Jagen", 72, 22, function()
				PluribusHiveForever:ToggleHunt(itRef)
				refreshFn()
			end, hunted)
			hBtn:SetPoint("RIGHT", rBtn, "LEFT", -4, 0)
			iy = iy - 44
		end
		sc:SetHeight(math.max(200, math.abs(iy) + 12))

	-- ------------------------------------------------------------------------
	-- TAB 5: GATHERING GUIDE FOREVER (1-300 HERB / MINING / FISHING + JOURNEY MODE)
	-- ------------------------------------------------------------------------
	elseif tab == "gathering" then
		local gProfs = {
			{ id = "Herbalism", label = "Kräuterkunde" },
			{ id = "Mining",    label = "Bergbau" },
			{ id = "Fishing",   label = "Angeln" },
		}
		local gx, gyTop = 2, -2
		for _, gp in ipairs(gProfs) do
			local bw = 110
			if gx > 2 and (gx + bw) > w then gx = 2; gyTop = gyTop - 26 end
			local gpRef = gp
			local gb = UI:CreateButton(p, gpRef.label, bw, 22, function()
				PluribusHiveForever.gatherProf = gpRef.id
				refreshFn()
			end)
			gb:SetPoint("TOPLEFT", p, "TOPLEFT", gx, gyTop)
			if gb.SetActiveState then gb:SetActiveState(self.gatherProf == gpRef.id) end
			gx = gx + bw + 5
		end
		if gx + 148 > w then gx = 2; gyTop = gyTop - 26 end
		local calmBtn = UI:CreateButton(p, "Ruhige Karte: " .. (self.config.calmMapMode and "AN" or "AUS"), 146, 22, function()
			PluribusHiveForever:ToggleCalmMapMode()
			refreshFn()
		end, self.config.calmMapMode)
		calmBtn:SetPoint("TOPLEFT", p, "TOPLEFT", gx + 4, gyTop)

		local curSkill, maxSkill = self:GetPlayerSkillRank(self.gatherProf)
		local elapsedHr = math.max(0.01, ((time() - (self.gatherSession.startedAt or time())) / 3600))
		local nodesHr = math.floor((self.gatherSession.nodes or 0) / elapsedHr)
		local gph = math.floor((self.gatherSession.copperEst or 0) / elapsedHr)
		local brackets = data.GATHERING_GUIDES[self.gatherProf] or {}
		local gatherGuideId = "gather:" .. tostring(self.gatherProf)
		local isGatherJourney = (self.activeGuide and self.activeGuide.id == gatherGuideId) == true

		local sumY = gyTop - 28
		local sumCard = UI:CreateCard(p, w, 40)
		sumCard:SetPoint("TOPLEFT", p, "TOPLEFT", 2, sumY)
		local sLbl = UI:CreateLabel(sumCard, string.format("|cff4ade80%s|r %d/%d · Session: %d (%d/Std) · %s/Std",
			self.gatherProf, curSkill, maxSkill, self.gatherSession.nodes or 0, nodesHr, FormatGold(gph)), 1, 1, 1, "GameFontHighlightSmall")
		sLbl:SetPoint("LEFT", sumCard, "LEFT", 10, 0)
		ClampForeverLabel(sLbl, w - 278)

		local resetBtn = UI:CreateButton(sumCard, "Reset", 58, 22, function()
			PluribusHiveForever.gatherSession = { startedAt = time(), nodes = 0, items = 0, copperEst = 0, byItem = {} }
			refreshFn()
		end)
		resetBtn:SetPoint("RIGHT", sumCard, "RIGHT", -8, 0)

		local startGatherBtn = UI:CreateButton(sumCard, isGatherJourney and "Reise aktiv (Stopp)" or "Als aktuelle Reise starten", 182, 22, function()
			if isGatherJourney then
				PluribusHiveForever:ClearActiveGuide()
			else
				local gSteps = {}
				for _, b2 in ipairs(brackets) do
					gSteps[#gSteps + 1] = {
						title = string.format("[%d-%d] %s", b2.min or 1, b2.max or 300, b2.de or b2.zone),
						note = tostring(b2.nodes or ""),
						skillProf = PluribusHiveForever.gatherProf,
						targetSkill = b2.max or 300,
						zone = b2.zone,
						x = b2.x,
						y = b2.y,
					}
				end
				PluribusHiveForever:SetGuideAsJourney({
					id = gatherGuideId,
					kind = "Sammeln",
					title = PluribusHiveForever.gatherProf .. " (1-300)",
					steps = gSteps,
					currentIdx = 1,
					autoRoute = true,
				})
			end
			refreshFn()
		end, not isGatherJourney)
		startGatherBtn:SetPoint("RIGHT", resetBtn, "LEFT", -6, 0)

		local listY = sumY - 46
		local scroll = UI:CreateScrollFrame(p, "PluribusForeverGatherScroll", w, math.max(150, h - math.abs(listY) - 6))
		scroll:SetPoint("TOPLEFT", p, "TOPLEFT", 2, listY)
		local sc = scroll.content
		local rowW = math.max(220, w - 26)
		local gy = -4
		for idx, br in ipairs(brackets) do
			local active = (curSkill >= (br.min - 1) and curSkill < br.max)
			local estGph = self:EstimateBracketGPH(br)
			local row = UI:CreateListRow(sc, rowW, 52, idx)
			row:SetPoint("TOPLEFT", sc, "TOPLEFT", 2, gy)

			local textW = math.max(100, rowW - 122)
			local badge = active and "|cff4ade80[EMPFOHLEN]|r " or string.format("|cff38bdf8[%d–%d]|r ", br.min, br.max)
			local l1 = UI:CreateLabel(row, string.format("%s|cffffffff%s|r · ~%d/Std · %s/Std", badge, br.de or br.zone, br.nodesPerHr or 40, FormatGold(estGph)), 1, 1, 1, "GameFontHighlightSmall")
			l1:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -5)
			ClampForeverLabel(l1, textW)
			local l2 = UI:CreateLabel(row, "Vorkommen: |cfffbbf24" .. tostring(br.nodes) .. "|r", 0.80, 0.86, 0.94, "GameFontHighlightSmall")
			l2:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -20)
			ClampForeverLabel(l2, textW)
			local l3 = UI:CreateLabel(row, "Tipp: " .. tostring(br.tip), 0.62, 0.72, 0.82, "GameFontHighlightSmall")
			l3:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -35)
			ClampForeverLabel(l3, textW)

			local idxRef = idx
			local routeBtn = UI:CreateButton(row, "Ab hier", 96, 22, function()
				local gSteps = {}
				for _, b2 in ipairs(brackets) do
					gSteps[#gSteps + 1] = {
						title = string.format("[%d-%d] %s", b2.min or 1, b2.max or 300, b2.de or b2.zone),
						note = tostring(b2.nodes or ""),
						skillProf = PluribusHiveForever.gatherProf,
						targetSkill = b2.max or 300,
						zone = b2.zone,
						x = b2.x,
						y = b2.y,
					}
				end
				PluribusHiveForever:SetGuideAsJourney({
					id = gatherGuideId,
					kind = "Sammeln",
					title = PluribusHiveForever.gatherProf .. " (1-300)",
					steps = gSteps,
					currentIdx = idxRef,
					forceStartIdx = true,
					autoRoute = true,
				})
				refreshFn()
			end, active)
			routeBtn:SetPoint("RIGHT", row, "RIGHT", -8, 0)
			gy = gy - 56
		end
		sc:SetHeight(math.max(200, math.abs(gy) + 12))
	end
end

function PluribusHiveForever:RenderEmbedded(parent, width, height, onRefresh)
	local UI = _G.PluribusUIFramework
	if not UI or not parent then return end
	local w = math.max(300, math.floor(tonumber(width) or (parent.GetWidth and parent:GetWidth()) or 720))
	local h = math.max(280, math.floor(tonumber(height) or (parent.GetHeight and parent:GetHeight()) or 440))
	local refreshFn = onRefresh or function()
		UI:ClearContainer(parent)
		self:RenderEmbedded(parent, w, h, onRefresh)
	end

	local tabDefs = {
		{ id = "skillup",      label = "SkillUp (1-300)", w = 122 },
		{ id = "adventure",    label = "Abenteuer (1-60)", w = 132 },
		{ id = "gearquest",    label = "GearQuest",       w = 96 },
		{ id = "gathering",    label = "Sammeln (1-300)", w = 124 },
		{ id = "shortestpath", label = "Dienste & Schiffe", w = 132 },
	}
	if not self.activeTab or self.activeTab == "" then self.activeTab = "skillup" end

	local tx, ty = 10, -8
	for _, td in ipairs(tabDefs) do
		if tx > 10 and (tx + td.w) > (w - 10) then
			tx = 10
			ty = ty - 26
		end
		local tdRef = td
		local b = UI:CreateButton(parent, tdRef.label, tdRef.w, 22, function()
			PluribusHiveForever.activeTab = tdRef.id
			refreshFn()
		end)
		b:SetPoint("TOPLEFT", parent, "TOPLEFT", tx, ty)
		if b.SetActiveState then b:SetActiveState(self.activeTab == tdRef.id) end
		tx = tx + tdRef.w + 5
	end

	local bodyY = ty - 28
	local bodyW = math.max(260, w - 20)
	local bodyH = math.max(200, h - math.abs(bodyY) - 8)
	local body = CreateFrame("Frame", nil, parent)
	body:SetSize(bodyW, bodyH)
	body:SetPoint("TOPLEFT", parent, "TOPLEFT", 10, bodyY)

	self:RenderTabInto(self.activeTab, body, bodyW, bodyH, refreshFn)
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

	local bodyW = math.max(480, math.floor((f.GetWidth and f:GetWidth() or 760) - 36))
	local bodyH = math.max(320, math.floor((f.GetHeight and f:GetHeight() or 520) - 96))
	self:RenderTabInto(self.activeTab, p, bodyW, bodyH, function()
		PluribusHiveForever:RefreshWindow()
	end)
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

	-- Restore persisted active Wayfinder journey if saved
	if self.config and self.config.activeGuide and self.config.activeGuide.steps and #self.config.activeGuide.steps > 0 and not self.activeGuide then
		self.activeGuide = self.config.activeGuide
	end

	-- Build periodic ticker for Tracker + Auto-Advance + Live Dock Arrival Alerts (1.5s cadence, lightweight)
	local ev = CreateFrame("Frame")
	for _, e in ipairs({
		"PLAYER_ENTERING_WORLD",
		"CHAT_MSG_LOOT",
		"QUEST_TURNED_IN",
		"QUEST_LOG_UPDATE",
		"SKILL_LINES_CHANGED",
		"ZONE_CHANGED_NEW_AREA",
		"PLAYER_LEVEL_UP",
	}) do
		pcall(ev.RegisterEvent, ev, e)
	end

	ev:SetScript("OnEvent", function(_, event, arg1)
		if event == "PLAYER_ENTERING_WORLD" then
			PluribusHiveForever:HookWorldMapShiftClick()
			PluribusHiveForever:CheckAutoAdvanceActiveGuide()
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
					PluribusHiveForever.gatherSession = PluribusHiveForever.gatherSession or {}
					local gs = PluribusHiveForever.gatherSession
					local unitPrice = tonumber(PluribusHiveForever:GetMarketUnitPrice(itemID)) or 0
					gs.nodes = (gs.nodes or 0) + 1
					gs.items = (gs.items or 0) + qty
					gs.copperEst = (gs.copperEst or 0) + (unitPrice * qty)
				end
			end
			PluribusHiveForever:CheckAutoAdvanceActiveGuide()
		else
			PluribusHiveForever:CheckAutoAdvanceActiveGuide()
			PluribusHiveForever:ScheduleTrackerUpdate()
		end
	end)

	local accum = 0
	ev:SetScript("OnUpdate", function(_, elapsed)
		accum = accum + (elapsed or 0)
		if accum >= 1.5 then
			accum = 0
			PluribusHiveForever:CheckDockAlerts()
			PluribusHiveForever:CheckAutoAdvanceActiveGuide()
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
