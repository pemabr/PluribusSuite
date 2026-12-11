-- PluribusCore HiveNavigation UI, Smart Multi-Modal Pathfinder Compass & Persistent World Map Pins
-- 1. Turn-by-turn Compass Arrow HUD powered by PluribusHivePathfinder (points along shortest-time roads,
--    passes, water/Aquatic-Form shortcuts, discovered Flight Paths, and guild-synced Boats/Zeppelins,
--    while avoiding high-level zones & mobs above the player's level!)
-- 2. Persistent World Map Pins & Instant Alt-Click Nav:
--    Alt+Left-Click on World Map navigates immediately; Ctrl+Left-Click places a persistent Pin & navigates!
-- 3. Auto-updating Dynamic Quest & To-Do Route with temporary Stop Skipping, categorized Azeroth destinations,
--    Map Pins manager, live Guildmate GPS, and /way support.

local PluribusNavigationUI = {
	mainWindow = nil,
	hudFrame = nil,
	activeWaypoint = nil,
	selectedCat = "Route",
	worldMapAttached = false,
	worldMapPinButtons = {},
	worldMapRouteLayer = nil,
	worldMapRouteBackLines = {},
	worldMapRouteLines = {},
	worldMapRouteDots = {},
	worldMapRoutePins = {},
	worldMapDynStopPins = {},
	minimapRouteLayer = nil,
	minimapRouteDots = {},
	minimapRouteDotRings = {},
	minimapEdgePip = nil,
	worldPathLayer = nil,
	worldPathChevrons = {},
	worldPathShadows = {},
	compassContextMenu = nil,
	worldMapClickHandlerAdded = false,
	_lastMapClickAt = 0,
	_worldMapRefreshPending = false,
	_worldMapForcePins = false,
	_worldMapRetryCount = 0,
	_lastRouteRenderKey = nil,
}
_G.PluribusNavigationUI = PluribusNavigationUI
_G.PluribusHiveNavigation = PluribusNavigationUI

local function L(key, ...)
	if _G.PluribusL and _G.PluribusL.Get then
		return _G.PluribusL:Get(key, ...)
	end
	return key
end

PluribusNavigationUI.DESTINATIONS = {
	Raids = {
		{ name = "Naxxramas", zone = "Eastern Plaguelands", x = 39.2, y = 26.4, icon = "Interface\\Icons\\Spell_Shadow_RaiseDead" },
		{ name = "Blackrock Mountain (MC / BWL)", zone = "Burning Steppes", x = 29.4, y = 38.2, icon = "Interface\\Icons\\Spell_Fire_LavaSpawn" },
		{ name = "Gates of Ahn'Qiraj (AQ20 / AQ40)", zone = "Silithus", x = 28.6, y = 92.4, icon = "Interface\\Icons\\INV_Misc_QirajiCrystal_05" },
		{ name = "Onyxia's Lair", zone = "Dustwallow Marsh", x = 52.2, y = 76.1, icon = "Interface\\Icons\\INV_Misc_Head_Dragon_01" },
		{ name = "Zul'Gurub", zone = "Stranglethorn Vale", x = 53.8, y = 17.6, icon = "Interface\\Icons\\INV_Bijou_Green" },
	},
	Dungeons = {
		{ name = "Stratholme (Main / Service)", zone = "Eastern Plaguelands", x = 31.2, y = 14.0, icon = "Interface\\Icons\\INV_Misc_Bone_Skull_01" },
		{ name = "Scholomance", zone = "Western Plaguelands", x = 69.4, y = 73.1, icon = "Interface\\Icons\\Spell_Shadow_AnimateDead" },
		{ name = "Dire Maul", zone = "Feralas", x = 59.1, y = 44.3, icon = "Interface\\Icons\\INV_Misc_Key_14" },
		{ name = "Blackrock Depths / UBRS", zone = "Searing Gorge", x = 35.1, y = 84.9, icon = "Interface\\Icons\\INV_Hammer_04" },
		{ name = "Scarlet Monastery", zone = "Tirisfal Glades", x = 85.2, y = 32.5, icon = "Interface\\Icons\\INV_Shield_10" },
	},
	Cities = {
		{ name = "Stormwind City", zone = "Elwynn Forest", x = 32.0, y = 49.5, icon = "Interface\\Icons\\INV_BannerPVP_02" },
		{ name = "Ironforge", zone = "Dun Morogh", x = 53.3, y = 34.8, icon = "Interface\\Icons\\Trade_BlackSmithing" },
		{ name = "Orgrimmar", zone = "Durotar", x = 45.8, y = 12.6, icon = "Interface\\Icons\\INV_BannerPVP_01" },
		{ name = "Undercity", zone = "Tirisfal Glades", x = 61.8, y = 65.2, icon = "Interface\\Icons\\Spell_Shadow_Charm" },
		{ name = "Booty Bay", zone = "Stranglethorn Vale", x = 27.4, y = 77.2, icon = "Interface\\Icons\\INV_Misc_Coin_01" },
		{ name = "Gadgetzan", zone = "Tanaris", x = 52.3, y = 27.6, icon = "Interface\\Icons\\Trade_Engineering" },
	},
	Bosses = {
		{ name = "Azuregos Spawn", zone = "Azshara", x = 56.1, y = 80.5, icon = "Interface\\Icons\\Spell_Frost_FrostBolt02" },
		{ name = "Lord Kazzak", zone = "Blasted Lands", x = 32.4, y = 48.2, icon = "Interface\\Icons\\Spell_Shadow_ShadowBolt" },
		{ name = "Emeriss / Dragons (Duskwood)", zone = "Duskwood", x = 46.8, y = 37.5, icon = "Interface\\Icons\\Spell_Nature_AbolishMagic" },
		{ name = "Dragons of Nightmare (Ashenvale)", zone = "Ashenvale", x = 93.7, y = 35.6, icon = "Interface\\Icons\\Spell_Nature_AbolishMagic" },
	},
}

-- ============================================================================
-- PERSISTENT WORLD MAP PINS (Set, Delete, Navigate, Render on WorldMapFrame)
-- ============================================================================
function PluribusNavigationUI:GetPinsDB()
	if _G.PluribusHive and _G.PluribusHive.GetDB then
		local db = _G.PluribusHive:GetDB()
		db.mapPins = db.mapPins or {}
		return db.mapPins
	end
	self._fallbackPins = self._fallbackPins or {}
	return self._fallbackPins
end

function PluribusNavigationUI:AddPin(name, zone, x, y, mapID)
	local pins = self:GetPinsDB()
	local nx = math.floor(math.max(0, math.min(100, tonumber(x) or 50)) * 10 + 0.5) / 10
	local ny = math.floor(math.max(0, math.min(100, tonumber(y) or 50)) * 10 + 0.5) / 10
	local pinZone = tostring(zone or (GetRealZoneText and GetRealZoneText()) or "Azeroth")
	local pinName = (name and name ~= "") and tostring(name) or (pinZone .. string.format(" (%.1f, %.1f)", nx, ny))
	local pin = {
		id = "pin_" .. tostring(time()) .. "_" .. tostring(math.random(100, 999)),
		name = pinName,
		zone = pinZone,
		x = nx,
		y = ny,
		mapID = tonumber(mapID) or 0,
		createdAt = time(),
	}
	table.insert(pins, 1, pin)
	while #pins > 50 do table.remove(pins) end

	if _G.PluribusUIFramework then
		_G.PluribusUIFramework:ShowNotification("|cff4ade80" .. L("NAV_PIN_ADDED", pin.name, pin.x, pin.y) .. "|r", 3)
	end
	self:RefreshWorldMapPins()
	return pin
end

function PluribusNavigationUI:DeletePin(pinId)
	local pins = self:GetPinsDB()
	for i, p in ipairs(pins) do
		if p.id == pinId then
			local removedName = p.name
			table.remove(pins, i)
			if _G.PluribusUIFramework then
				_G.PluribusUIFramework:ShowNotification("|cfffbbf24" .. L("NAV_PIN_REMOVED", removedName or "Pin") .. "|r", 2.5)
			end
			self:RefreshWorldMapPins()
			return true
		end
	end
	return false
end

function PluribusNavigationUI:ClearAllPins()
	local pins = self:GetPinsDB()
	for i = #pins, 1, -1 do
		table.remove(pins, i)
	end
	self:RefreshWorldMapPins()
end

function PluribusNavigationUI:GetCurrentViewedMapContext()
	local zoneName = (GetRealZoneText and GetRealZoneText()) or "Azeroth"
	local mapID = 0
	if _G.WorldMapFrame and _G.WorldMapFrame.GetMapID then
		local ok, mid = pcall(_G.WorldMapFrame.GetMapID, _G.WorldMapFrame)
		if ok and mid and mid > 0 then
			mapID = mid
			if C_Map and C_Map.GetMapInfo then
				local okI, info = pcall(C_Map.GetMapInfo, mid)
				if okI and info and info.name then
					zoneName = info.name
				end
			end
		end
	elseif GetMapInfo then
		local ok, mName = pcall(GetMapInfo)
		if ok and mName and mName ~= "" then
			zoneName = mName
		end
	end
	return zoneName, mapID
end

function PluribusNavigationUI:GetWorldMapCanvas()
	if _G.WorldMapFrame then
		if _G.WorldMapFrame.GetCanvas then
			local ok, c = pcall(_G.WorldMapFrame.GetCanvas, _G.WorldMapFrame)
			if ok and c then return c end
		end
		if _G.WorldMapFrame.ScrollContainer and _G.WorldMapFrame.ScrollContainer.Child then
			return _G.WorldMapFrame.ScrollContainer.Child
		end
	end
	return _G.WorldMapButton or _G.WorldMapDetailFrame or _G.WorldMapFrame
end

local function ZonesMatchCanonical(z1, z2)
	if not z1 or not z2 or z1 == "" or z2 == "" then return false end
	local pf = _G.PluribusHivePathfinder
	local c1 = (pf and pf.CanonicalZone and pf:CanonicalZone(z1)) or z1
	local c2 = (pf and pf.CanonicalZone and pf:CanonicalZone(z2)) or z2
	return tostring(c1):lower() == tostring(c2):lower()
end

local function ApplySolidTexture(tex, r, g, b, a)
	if not tex then return end
	if tex.SetColorTexture then
		tex:SetColorTexture(r, g, b, a or 1)
	else
		if tex.SetTexture then tex:SetTexture("Interface\\Buttons\\WHITE8X8") end
		if tex.SetVertexColor then tex:SetVertexColor(r, g, b, a or 1) end
	end
end

function PluribusNavigationUI:ScheduleWorldMapRefresh(forcePins)
	if forcePins then
		self._worldMapForcePins = true
		self._lastRouteRenderKey = nil
	end
	if self._worldMapRefreshPending then return end
	self._worldMapRefreshPending = true
	local function RunRefresh()
		PluribusNavigationUI._worldMapRefreshPending = false
		local doPins = PluribusNavigationUI._worldMapForcePins
		PluribusNavigationUI._worldMapForcePins = false
		if doPins then
			PluribusNavigationUI:RefreshWorldMapPins()
		else
			PluribusNavigationUI:RefreshWorldMapRoutePath(false)
		end
	end
	if C_Timer and C_Timer.After then
		C_Timer.After(0, RunRefresh)
	else
		RunRefresh()
	end
end

function PluribusNavigationUI:RefreshWorldMapPins()
	for _, btn in ipairs(self.worldMapPinButtons) do
		btn:Hide()
	end
	if not _G.WorldMapFrame or not _G.WorldMapFrame:IsShown() then
		self._worldMapRetryCount = 0
		return
	end

	local canvas = self:GetWorldMapCanvas()
	if not canvas then return end
	local cw = canvas:GetWidth() or 0
	local ch = canvas:GetHeight() or 0
	if cw <= 10 or ch <= 10 then
		if (self._worldMapRetryCount or 0) < 3 and C_Timer and C_Timer.After then
			self._worldMapRetryCount = (self._worldMapRetryCount or 0) + 1
			C_Timer.After(0.05, function()
				PluribusNavigationUI:RefreshWorldMapPins()
			end)
		end
		return
	end
	self._worldMapRetryCount = 0

	local viewedZone, viewedMapID = self:GetCurrentViewedMapContext()
	local pins = self:GetPinsDB()
	local poolIdx = 0

	-- Merge user pins + active ForeverCore Tracker targets (hunted items / pinned chapter) so tracker points ALWAYS appear on the map!
	local displayPins = {}
	for _, pin in ipairs(pins) do
		table.insert(displayPins, pin)
	end
	local fe = _G.PluribusHiveForever
	if fe and fe.config then
		if fe.config.pinnedChapter and fe.config.pinnedChapter.zone and fe.config.pinnedChapter.x and fe.config.pinnedChapter.y then
			local chp = fe.config.pinnedChapter
			table.insert(displayPins, {
				id = "forever_chapter",
				name = "[Abenteuer] " .. tostring(chp.title or chp.zone),
				zone = chp.zone,
				x = tonumber(chp.x) or 50,
				y = tonumber(chp.y) or 50,
				mapID = 0,
				isTracker = true,
			})
		end
		for itemID, h in pairs(fe.config.huntedItems or {}) do
			if h and h.zone and h.x and h.y then
				table.insert(displayPins, {
					id = "forever_hunt_" .. tostring(itemID),
					name = "[GearQuest] " .. tostring(h.name or ("Item #" .. tostring(itemID))),
					zone = h.zone,
					x = tonumber(h.x) or 50,
					y = tonumber(h.y) or 50,
					mapID = 0,
					isTracker = true,
				})
			end
		end
	end

	local pinLevel = math.max((canvas:GetFrameLevel() or 5) + 80, 2230)
	local pinStrata = (canvas.GetFrameStrata and canvas:GetFrameStrata()) or "HIGH"

	for _, pin in ipairs(displayPins) do
		local matchMap = (viewedMapID > 0 and pin.mapID and pin.mapID > 0 and pin.mapID == viewedMapID)
			or ZonesMatchCanonical(pin.zone, viewedZone)
		if matchMap then
			poolIdx = poolIdx + 1
			local btn = self.worldMapPinButtons[poolIdx]
			if not btn then
				btn = CreateFrame("Button", "PluribusWorldMapPin" .. poolIdx, canvas)
				btn:SetSize(20, 20)
				btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")

				local tex = btn:CreateTexture(nil, "OVERLAY")
				tex:SetAllPoints()
				tex:SetTexture("Interface\\AddOns\\PluribusCore\\Media\\CompassArrow")
				tex:SetVertexColor(0.22, 0.85, 1.0, 1.0)
				btn.tex = tex

				local ring = btn:CreateTexture(nil, "BACKGROUND")
				ring:SetSize(24, 24)
				ring:SetPoint("CENTER")
				ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
				ring:SetVertexColor(0.95, 0.75, 0.20, 0.95)

				btn:SetScript("OnClick", function(selfBtn, mouseBtn)
					local pRef = selfBtn._pinData
					if not pRef then return end
					if mouseBtn == "RightButton" then
						if not pRef.isTracker then
							PluribusNavigationUI:DeletePin(pRef.id)
						end
					else
						PluribusNavigationUI:SetWaypoint(pRef.name, pRef.zone, pRef.x, pRef.y, pRef.mapID)
					end
				end)
				btn:SetScript("OnEnter", function(selfBtn)
					local pRef = selfBtn._pinData
					if not pRef then return end
					GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
					GameTooltip:SetText((pRef.isTracker and "|cfffbbf24" or "|cff38bdf8") .. tostring(pRef.name) .. "|r")
					GameTooltip:AddLine(string.format("%s (%.1f, %.1f)", tostring(pRef.zone), tonumber(pRef.x) or 50, tonumber(pRef.y) or 50), 0.85, 0.92, 1.0)
					GameTooltip:AddLine("Linksklick: " .. L("TODO_NAV_ROUTE"), 0.29, 0.87, 0.50)
					if not pRef.isTracker then
						GameTooltip:AddLine("Rechtsklick: " .. L("DELETE"), 0.97, 0.44, 0.44)
					end
					GameTooltip:Show()
				end)
				btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

				self.worldMapPinButtons[poolIdx] = btn
			end

			btn._pinData = pin
			btn:SetParent(canvas)
			btn:SetFrameStrata(pinStrata)
			btn:SetFrameLevel(pinLevel)
			btn:ClearAllPoints()
			local px = (pin.x / 100) * cw
			local py = -(pin.y / 100) * ch
			btn:SetPoint("CENTER", canvas, "TOPLEFT", px, py)

			if pin.isTracker and btn.tex then
				btn.tex:SetVertexColor(0.98, 0.78, 0.24, 1.0)
			elseif btn.tex then
				btn.tex:SetVertexColor(0.22, 0.85, 1.0, 1.0)
			end
			btn:Show()
		end
	end

	self:RefreshWorldMapRoutePath(true)
end

-- Mode colors shared by World Map path, Minimap path, 3D Ground Path, and Compass HUD
local ROUTE_MODE_COLORS = {
	road      = { 0.29, 0.87, 0.50 }, -- Draußen / Laufen (Grün)
	water     = { 0.13, 0.83, 0.93 }, -- Schwimmen / Wasser (Cyan)
	indoor    = { 0.98, 0.58, 0.18 }, -- Drinnen / Höhle / Gebäude (Orange)
	up        = { 0.98, 0.86, 0.22 }, -- Hoch / Steil bergauf (Gelb)
	down      = { 0.96, 0.40, 0.84 }, -- Runter / Klippe / Sprung (Magenta)
	deathskip = { 0.96, 0.24, 0.28 }, -- Deathskip-Klippe (Rot)
	flight    = { 0.22, 0.74, 0.97 }, -- Flugroute (Himmelblau)
	boat      = { 0.98, 0.78, 0.24 }, -- Schiff (Gold)
	zeppelin  = { 0.98, 0.78, 0.24 }, -- Zeppelin (Gold)
	portal    = { 0.38, 0.72, 1.00 }, -- Magier-Portal (Azurblau)
	summon    = { 0.75, 0.45, 0.98 }, -- Hexer-Beschwörung (Violett)
}

local function GetRouteModeColor(mode)
	local m = tostring(mode or "road"):lower()
	return ROUTE_MODE_COLORS[m] or ROUTE_MODE_COLORS.road
end

local function GetSegmentVisualMode(seg)
	if not seg then return "road" end
	local m = tostring(seg.mode or "road"):lower()
	if m == "road" and seg.indoor == true then
		return "indoor"
	end
	return m
end

-- ============================================================================
-- WORLD MAP ROUTE PATH OVERLAY (Lines + Breadcrumb Trail + Interactive Leg Pins)
-- ============================================================================
function PluribusNavigationUI:HideWorldMapRoutePath()
	for _, ln in ipairs(self.worldMapRouteBackLines) do
		if ln and ln.Hide then ln:Hide() end
	end
	for _, ln in ipairs(self.worldMapRouteLines) do
		if ln and ln.Hide then ln:Hide() end
	end
	for _, dt in ipairs(self.worldMapRouteDots) do
		if dt and dt.Hide then dt:Hide() end
	end
	for _, pin in ipairs(self.worldMapRoutePins) do
		if pin and pin.Hide then pin:Hide() end
	end
	for _, dp in ipairs(self.worldMapDynStopPins) do
		if dp and dp.Hide then dp:Hide() end
	end
end

function PluribusNavigationUI:RefreshWorldMapDynamicStops(canvas, cw, ch, viewedZone)
	if not _G.PluribusHiveDynamicRoute or not _G.PluribusHiveDynamicRoute.GetActiveAndSkipped then return end
	local activeStops = _G.PluribusHiveDynamicRoute:GetActiveAndSkipped()
	if not activeStops or #activeStops == 0 then return end

	local pf = _G.PluribusHivePathfinder
	local vz = (pf and pf.CanonicalZone and pf:CanonicalZone(viewedZone)) or viewedZone
	local activeWpStopId = self.activeWaypoint and self.activeWaypoint._stopId
	local poolIdx = 0
	local dynLevel = math.max((canvas:GetFrameLevel() or 5) + 82, 2235)
	local dynStrata = (canvas.GetFrameStrata and canvas:GetFrameStrata()) or "HIGH"

	for stopIdx, stop in ipairs(activeStops) do
		if stop.id ~= activeWpStopId then
			local sz = (pf and pf.CanonicalZone and pf:CanonicalZone(stop.zone)) or stop.zone
			if sz and vz and sz:lower() == vz:lower() and stop.x and stop.y then
				poolIdx = poolIdx + 1
				if poolIdx > 24 then break end
				local btn = self.worldMapDynStopPins[poolIdx]
				if not btn then
					btn = CreateFrame("Button", "PluribusWorldMapDynStop" .. poolIdx, canvas)
					btn:SetSize(18, 18)
					btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
					local bg = btn:CreateTexture(nil, "BACKGROUND")
					bg:SetAllPoints()
					bg:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
					btn.bg = bg
					local core = btn:CreateTexture(nil, "ARTWORK")
					core:SetSize(11, 11)
					core:SetPoint("CENTER")
					btn.core = core
					local lbl = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
					lbl:SetPoint("CENTER")
					btn.lbl = lbl
					btn:SetScript("OnClick", function(selfBtn, mouseBtn)
						local sRef = selfBtn._stopData
						if not sRef or not _G.PluribusHiveDynamicRoute then return end
						if mouseBtn == "RightButton" then
							_G.PluribusHiveDynamicRoute:SkipStop(sRef.id)
						else
							_G.PluribusHiveDynamicRoute:FocusStop(sRef.id)
						end
					end)
					btn:SetScript("OnEnter", function(selfBtn)
						local sRef = selfBtn._stopData
						local sIdx = selfBtn._stopIdx or 1
						if not sRef then return end
						GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
						local tag = (sRef.kind == "todo") and "|cff38bdf8[To-Do]|r "
							or (sRef.isTurnIn and "|cff4ade80[Abgabe]|r " or "|cfffbbf24[Quest]|r ")
						GameTooltip:SetText(string.format("#%d %s%s", sIdx, tag, tostring(sRef.title)))
						if sRef.detail and sRef.detail ~= "" then
							GameTooltip:AddLine(tostring(sRef.detail), 0.85, 0.92, 1.0)
						end
						GameTooltip:AddLine(string.format("%s (%.1f, %.1f)", tostring(sRef.zone), sRef.x, sRef.y), 0.70, 0.80, 0.90)
						GameTooltip:AddLine("Linksklick / Left-Click: Jetzt ansteuern", 0.29, 0.87, 0.50)
						GameTooltip:AddLine("Rechtsklick / Right-Click: " .. L("NAV_ROUTE_SKIP"), 0.98, 0.78, 0.24)
						GameTooltip:Show()
					end)
					btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
					self.worldMapDynStopPins[poolIdx] = btn
				end
				local col = (stop.kind == "todo") and { 0.22, 0.74, 0.97 }
					or (stop.isTurnIn and { 0.29, 0.87, 0.50 } or { 0.98, 0.78, 0.24 })
				btn._stopData = stop
				btn._stopIdx = stopIdx
				btn:SetParent(canvas)
				btn:SetFrameStrata(dynStrata)
				btn:SetFrameLevel(dynLevel)
				btn.bg:SetVertexColor(col[1], col[2], col[3], 0.95)
				ApplySolidTexture(btn.core, col[1] * 0.45, col[2] * 0.45, col[3] * 0.45, 0.95)
				btn.lbl:SetText(tostring(stopIdx))
				btn:ClearAllPoints()
				btn:SetPoint("CENTER", canvas, "TOPLEFT", (stop.x / 100) * cw, -(stop.y / 100) * ch)
				btn:Show()
			end
		end
	end
end

function PluribusNavigationUI:RefreshWorldMapRoutePath(force)
	if not _G.WorldMapFrame or not _G.WorldMapFrame:IsShown() then
		self:HideWorldMapRoutePath()
		self._lastRouteRenderKey = nil
		return
	end

	local canvas = self:GetWorldMapCanvas()
	if not canvas then return end
	local cw = canvas:GetWidth() or 0
	local ch = canvas:GetHeight() or 0
	if cw <= 10 or ch <= 10 then
		if (self._worldMapRetryCount or 0) < 3 and C_Timer and C_Timer.After then
			self._worldMapRetryCount = (self._worldMapRetryCount or 0) + 1
			C_Timer.After(0.05, function()
				PluribusNavigationUI:RefreshWorldMapRoutePath(true)
			end)
		end
		return
	end

	local viewedZone, viewedMapID = self:GetCurrentViewedMapContext()
	local curZone = (GetRealZoneText and GetRealZoneText()) or ""
	local px, py = 0, 0
	if _G.PluribusUtils and _G.PluribusUtils.GetUnitMapPosition then
		local ux, uy = _G.PluribusUtils:GetUnitMapPosition("player")
		if ux and uy and (ux > 0 or uy > 0) then
			px, py = ux * 100, uy * 100
		end
	end

	local pf = _G.PluribusHivePathfinder
	local routeRev = (pf and pf.routeRevision) or 0
	local activeLegIdx = (pf and pf.activeRoute and pf.activeRoute.activeLegIdx) or 0
	local wpKey = self.activeWaypoint and (tostring(self.activeWaypoint.zone) .. ":" .. tostring(self.activeWaypoint.x) .. ":" .. tostring(self.activeWaypoint.y)) or "none"
	local renderKey = table.concat({
		tostring(viewedMapID or 0),
		tostring(viewedZone or ""),
		tostring(curZone or ""),
		tostring(routeRev),
		tostring(activeLegIdx),
		tostring(math.floor(px * 2)),
		tostring(math.floor(py * 2)),
		tostring(math.floor(cw)),
		tostring(math.floor(ch)),
		wpKey,
	}, "|")
	if not force and self._lastRouteRenderKey == renderKey then
		return
	end
	self._lastRouteRenderKey = renderKey

	self:HideWorldMapRoutePath()
	self:RefreshWorldMapDynamicStops(canvas, cw, ch, viewedZone)

	if not self.activeWaypoint then return end

	local pathData = nil
	if pf and pf.GetRoutePathForMap then
		pathData = pf:GetRoutePathForMap(viewedZone, curZone, px, py)
	end

	-- Guarantee our active Pluribus waypoint pin is ALWAYS displayed on its zone map (even if Pathfinder returned partial legs)
	if self.activeWaypoint then
		local wp = self.activeWaypoint
		local vz = pf and pf.CanonicalZone and pf:CanonicalZone(viewedZone) or viewedZone
		local wz = pf and pf.CanonicalZone and pf:CanonicalZone(wp.zone) or wp.zone
		local cz = pf and pf.CanonicalZone and pf:CanonicalZone(curZone) or curZone
		local sameViewedZone = (vz and wz and vz:lower() == wz:lower())
			or (wp.mapID and wp.mapID > 0 and viewedMapID and viewedMapID == wp.mapID)
		if sameViewedZone then
			pathData = pathData or { segments = {}, pins = {} }
			local hasFinalPin = false
			for _, pInf in ipairs(pathData.pins) do
				if pInf.isFinal then hasFinalPin = true; break end
			end
			if not hasFinalPin then
				if #pathData.segments == 0 and cz and vz and cz:lower() == vz:lower() and (px > 0 or py > 0) then
					table.insert(pathData.segments, { x1 = px, y1 = py, x2 = wp.x, y2 = wp.y, mode = "road" })
				end
				table.insert(pathData.pins, {
					x = wp.x, y = wp.y, mode = "road",
					label = wp.name or wp.zone, zone = wp.zone,
					etaSec = 0, isFinal = true, isNext = true, legIdx = #pathData.pins + 1,
				})
			end
		end
	end

	if not pathData or (#pathData.segments == 0 and #pathData.pins == 0) then return end

	if not self.worldMapRouteLayer then
		local layer = CreateFrame("Frame", "PluribusWorldMapRouteLayer", canvas)
		layer:EnableMouse(false)
		self.worldMapRouteLayer = layer
	end
	local layer = self.worldMapRouteLayer
	local layerStrata = (canvas.GetFrameStrata and canvas:GetFrameStrata()) or "HIGH"
	-- MapCanvasMixin detail/POI/blob layers sit near level 2000-2050 on Classic 1.60.1; sit clearly above them!
	local layerLevel = math.max((canvas:GetFrameLevel() or 5) + 60, 2200)
	layer:SetParent(canvas)
	layer:ClearAllPoints()
	layer:SetAllPoints(canvas)
	layer:SetFrameStrata(layerStrata)
	layer:SetFrameLevel(layerLevel)
	layer:Show()

	local lineIdx = 0
	local dotIdx = 0
	local canUseCreateLine = (layer.CreateLine ~= nil)

	for _, seg in ipairs(pathData.segments) do
		local x1 = (seg.x1 / 100) * cw
		local y1 = -(seg.y1 / 100) * ch
		local x2 = (seg.x2 / 100) * cw
		local y2 = -(seg.y2 / 100) * ch
		local col = GetRouteModeColor(GetSegmentVisualMode(seg))

		if canUseCreateLine then
			lineIdx = lineIdx + 1
			local backLine = self.worldMapRouteBackLines[lineIdx]
			if not backLine then
				backLine = layer:CreateLine(nil, "ARTWORK")
				self.worldMapRouteBackLines[lineIdx] = backLine
			end
			if backLine.SetThickness then backLine:SetThickness(6.0) end
			ApplySolidTexture(backLine, 0.03, 0.04, 0.07, 0.78)
			backLine:SetStartPoint("TOPLEFT", layer, x1, y1)
			backLine:SetEndPoint("TOPLEFT", layer, x2, y2)
			backLine:Show()

			local line = self.worldMapRouteLines[lineIdx]
			if not line then
				line = layer:CreateLine(nil, "OVERLAY")
				self.worldMapRouteLines[lineIdx] = line
			end
			if line.SetThickness then line:SetThickness(3.5) end
			ApplySolidTexture(line, col[1], col[2], col[3], 0.96)
			line:SetStartPoint("TOPLEFT", layer, x1, y1)
			line:SetEndPoint("TOPLEFT", layer, x2, y2)
			line:Show()
		end

		-- Crisp breadcrumb dots along the segment (provides direction rhythm & 100% fallback if CreateLine is absent)
		local segPxLen = math.sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2)
		local stepPx = canUseCreateLine and 18 or 9
		local steps = math.min(48, math.max(1, math.floor(segPxLen / stepPx)))
		for s = 1, steps - 1 do
			if dotIdx >= 180 then break end
			local t = s / steps
			local dx = x1 + (x2 - x1) * t
			local dy = y1 + (y2 - y1) * t
			dotIdx = dotIdx + 1
			local dot = self.worldMapRouteDots[dotIdx]
			if not dot then
				dot = layer:CreateTexture(nil, "OVERLAY", nil, 7)
				self.worldMapRouteDots[dotIdx] = dot
			end
			local dotSz = canUseCreateLine and 5 or 6
			dot:SetSize(dotSz, dotSz)
			ApplySolidTexture(dot, col[1], col[2], col[3], 0.98)
			dot:ClearAllPoints()
			dot:SetPoint("CENTER", layer, "TOPLEFT", dx, dy)
			dot:Show()
		end
	end

	-- Route waypoint node pins with mode colors & detailed hover tooltips
	local routePinLevel = layerLevel + 15
	for pIdx, pInfo in ipairs(pathData.pins) do
		if pIdx > 32 then break end
		local btn = self.worldMapRoutePins[pIdx]
		if not btn then
			btn = CreateFrame("Button", "PluribusWorldMapRoutePin" .. pIdx, canvas)
			btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
			local ring = btn:CreateTexture(nil, "BACKGROUND")
			ring:SetAllPoints()
			ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
			btn.ring = ring

			local core = btn:CreateTexture(nil, "OVERLAY")
			core:SetPoint("CENTER")
			btn.core = core

			local num = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			num:SetPoint("CENTER", btn, "CENTER", 0, 0)
			btn.num = num

			btn:SetScript("OnClick", function(selfBtn, mouseBtn)
				local info = selfBtn._pinInfo
				if not info then return end
				if mouseBtn == "RightButton" then
					PluribusNavigationUI:ClearWaypoint()
				elseif mouseBtn == "LeftButton" and (info.mode == "portal" or info.mode == "summon") and info.providerName then
					if _G.PluribusHiveGuildTransit and _G.PluribusHiveGuildTransit.OpenWhisperPrompt then
						_G.PluribusHiveGuildTransit:OpenWhisperPrompt(info.providerName, info.mode, info.label or info.zone)
					end
				end
			end)
			btn:SetScript("OnEnter", function(selfBtn)
				local info = selfBtn._pinInfo
				local idx = selfBtn._pinIdx or 1
				if not info then return end
				GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
				local titlePrefix = info.isFinal and "|cfffbbf24Destination:|r " or string.format("|cff38bdf8Step %d (%s):|r ", idx, tostring(info.mode or "road"):upper())
				GameTooltip:SetText(titlePrefix .. tostring(info.label))
				GameTooltip:AddLine(string.format("%s (%.1f, %.1f)", tostring(info.zone), info.x, info.y), 0.82, 0.90, 0.98)
				if info.providerName and (info.mode == "portal" or info.mode == "summon") then
					local pColor = (info.mode == "summon") and "|cffc084fc" or "|cff60a5fa"
					GameTooltip:AddLine(string.format("%sGuild %s:|r %s", pColor, tostring(info.spellLabel or info.mode), tostring(info.providerName)), 1, 1, 1)
					if info.mode == "summon" and info.helperPenaltySec and info.helperPenaltySec > 0 then
						GameTooltip:AddLine(string.format("Includes +%ds 2-helper buffer (%d guildmate(s) in zone)", math.floor(info.helperPenaltySec), tonumber(info.nearbyHelpers) or 0), 0.98, 0.78, 0.24)
					end
					GameTooltip:AddLine("Left-Click: " .. L("NAV_ASK_WHISPER") .. " " .. tostring(info.providerName), 0.29, 0.87, 0.50)
				end
				if info.etaSec and info.etaSec > 0 then
					local tag = info.isSynced and "Hive" or L("NAV_ESTIMATED")
					GameTooltip:AddLine(string.format("Leg ETA: ~%ds (%s)", math.floor(info.etaSec), tag), 0.29, 0.87, 0.50)
				end
				if info.waitSec and info.waitSec > 0 and info.mode ~= "portal" and info.mode ~= "summon" then
					GameTooltip:AddLine(string.format("Est. Wait: ~%ds", math.floor(info.waitSec)), 0.98, 0.78, 0.24)
				end
				GameTooltip:AddLine("Right-Click: " .. L("NAV_CLEAR_ROUTE"), 0.97, 0.44, 0.44)
				GameTooltip:Show()
			end)
			btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

			self.worldMapRoutePins[pIdx] = btn
		end

		local col = GetRouteModeColor(pInfo.mode)
		local sz = pInfo.isFinal and 22 or 16
		btn._pinInfo = pInfo
		btn._pinIdx = pIdx
		btn:SetParent(canvas)
		btn:SetSize(sz, sz)
		btn:SetFrameStrata(layerStrata)
		btn:SetFrameLevel(routePinLevel)
		btn.core:SetSize(sz - 6, sz - 6)

		if pInfo.isFinal then
			btn.core:SetTexture("Interface\\AddOns\\PluribusCore\\Media\\CompassArrow")
			btn.core:SetVertexColor(1.0, 0.85, 0.20, 1.0)
			btn.ring:SetVertexColor(0.22, 0.88, 0.97, 1.0)
			btn.num:SetText("")
		else
			ApplySolidTexture(btn.core, col[1], col[2], col[3], 0.95)
			btn.ring:SetVertexColor(col[1], col[2], col[3], 0.95)
			btn.num:SetText(tostring(pIdx))
		end

		btn:ClearAllPoints()
		btn:SetPoint("CENTER", canvas, "TOPLEFT", (pInfo.x / 100) * cw, -(pInfo.y / 100) * ch)
		btn:Show()
	end
end

-- ============================================================================
-- MINIMAP ROUTE PATH OVERLAY (Live Dotted Breadcrumb Trail + Rim Indicator)
-- ============================================================================
local MINIMAP_OUTDOOR_YARDS = { [0] = 233, [1] = 200, [2] = 166, [3] = 133, [4] = 100, [5] = 66 }
local MINIMAP_INDOOR_YARDS  = { [0] = 150, [1] = 120, [2] = 90,  [3] = 60,  [4] = 40,  [5] = 25 }

-- Analytically clip segment (x1,y1)->(x2,y2) to circle x^2 + y^2 <= r^2 so far targets (>1500 yds)
-- ALWAYS produce evenly spaced breadcrumb dots inside the minimap circle!
local function ClipSegmentToCircle(x1, y1, x2, y2, r)
	local dx = x2 - x1
	local dy = y2 - y1
	local a = dx * dx + dy * dy
	if a < 1e-6 then
		if (x1 * x1 + y1 * y1) <= r * r then
			return x1, y1, x2, y2
		end
		return nil
	end
	local b = 2 * (x1 * dx + y1 * dy)
	local c = (x1 * x1 + y1 * y1) - (r * r)
	local disc = b * b - 4 * a * c
	if disc < 0 then return nil end
	local sqrtD = math.sqrt(disc)
	local t0 = (-b - sqrtD) / (2 * a)
	local t1 = (-b + sqrtD) / (2 * a)
	if t1 < 0 or t0 > 1 then return nil end
	local ct0 = math.max(0, t0)
	local ct1 = math.min(1, t1)
	if ct1 <= ct0 then return nil end
	return x1 + dx * ct0, y1 + dy * ct0, x1 + dx * ct1, y1 + dy * ct1
end

function PluribusNavigationUI:HideMinimapRoutePath()
	for _, dt in ipairs(self.minimapRouteDots) do
		if dt and dt.Hide then dt:Hide() end
	end
	for _, rg in ipairs(self.minimapRouteDotRings) do
		if rg and rg.Hide then rg:Hide() end
	end
	if self.minimapEdgePip then
		self.minimapEdgePip:Hide()
	end
end

function PluribusNavigationUI:EnsureMinimapRouteLayer()
	if self.minimapRouteLayer then return self.minimapRouteLayer end
	if not _G.Minimap then return nil end

	local layer = CreateFrame("Frame", "PluribusMinimapRouteLayer", _G.Minimap)
	layer:SetAllPoints(_G.Minimap)
	layer:SetFrameStrata((_G.Minimap.GetFrameStrata and _G.Minimap:GetFrameStrata()) or "MEDIUM")
	layer:SetFrameLevel(math.max(15, ((_G.Minimap.GetFrameLevel and _G.Minimap:GetFrameLevel()) or 2) + 12))
	layer:EnableMouse(false)

	local pip = layer:CreateTexture(nil, "OVERLAY", nil, 7)
	pip:SetSize(13, 13)
	pip:SetTexture("Interface\\AddOns\\PluribusCore\\Media\\CompassArrow")
	pip:SetVertexColor(1.0, 0.85, 0.20, 1.0)
	pip:Hide()
	self.minimapEdgePip = pip

	local accum = 0
	layer:SetScript("OnUpdate", function(_, elapsed)
		accum = accum + (elapsed or 0)
		if accum < 0.10 then return end
		accum = 0
		PluribusNavigationUI:UpdateMinimapRoutePath()
	end)

	self.minimapRouteLayer = layer
	return layer
end

function PluribusNavigationUI:UpdateMinimapRoutePath()
	self:HideMinimapRoutePath()
	if not self.activeWaypoint or not _G.Minimap or not _G.Minimap:IsShown() then return end
	if IsInInstance then
		local inInst = IsInInstance()
		if inInst then return end
	end

	local layer = self:EnsureMinimapRouteLayer()
	if not layer then return end
	layer:SetFrameLevel(math.max(15, ((_G.Minimap.GetFrameLevel and _G.Minimap:GetFrameLevel()) or 2) + 12))
	layer:Show()

	local px, py = 0, 0
	if _G.PluribusUtils and _G.PluribusUtils.GetUnitMapPosition then
		local ux, uy = _G.PluribusUtils:GetUnitMapPosition("player")
		if ux and uy and (ux > 0 or uy > 0) then
			px, py = ux * 100, uy * 100
		end
	end
	if px == 0 and py == 0 then return end

	local curZone = (GetRealZoneText and GetRealZoneText()) or ""
	local pf = _G.PluribusHivePathfinder
	local pathData = (pf and pf.GetRoutePathForMap) and pf:GetRoutePathForMap(curZone, curZone, px, py) or nil
	local crossContinentDir = nil

	-- Fallback single direct segment if Pathfinder has no zone-matched segment yet
	if (not pathData or #pathData.segments == 0) and self.activeWaypoint then
		local wp = self.activeWaypoint
		local cz = pf and pf.CanonicalZone and pf:CanonicalZone(curZone) or curZone
		local wz = pf and pf.CanonicalZone and pf:CanonicalZone(wp.zone) or wp.zone
		local fallbackMode = (IsIndoors and IsIndoors()) and "indoor" or ((IsSwimming and IsSwimming()) and "water" or "road")
		if cz and wz and cz:lower() == wz:lower() then
			pathData = {
				segments = { { x1 = px, y1 = py, x2 = wp.x, y2 = wp.y, mode = fallbackMode } },
				pins = { { x = wp.x, y = wp.y, mode = fallbackMode, isFinal = true } },
			}
		elseif pf and pf.GetActiveLeg and pf.ProjectCoordToViewedMap and pf.ZONE_CONTINENT_BOUNDS then
			-- Cross-zone same-continent fallback: project player and next leg onto shared continent for true bearing!
			local leg = pf:GetActiveLeg(curZone, px, py)
			local tZone = (leg and leg.zone) or wp.zone
			local tx = (leg and leg.x) or wp.x
			local ty = (leg and leg.y) or wp.y
			local cBounds = pf.ZONE_CONTINENT_BOUNDS[cz]
			local tBounds = pf.ZONE_CONTINENT_BOUNDS[pf:CanonicalZone(tZone)]
			if cBounds and tBounds and cBounds.cont == tBounds.cont then
				local contName = (cBounds.cont == 1) and "Eastern Kingdoms" or "Kalimdor"
				local cpx, cpy = pf:ProjectCoordToViewedMap(curZone, px, py, contName)
				local ctx, cty = pf:ProjectCoordToViewedMap(tZone, tx, ty, contName)
				if cpx and cpy and ctx and cty then
					crossContinentDir = {
						dx = (ctx - cpx),
						dy = -(cty - cpy), -- screen Y is up
						mode = (leg and leg.mode) or fallbackMode,
					}
				end
			end
		end
	end
	if (not pathData or #pathData.segments == 0) and not crossContinentDir then return end

	local zoom = (_G.Minimap.GetZoom and _G.Minimap:GetZoom()) or 0
	local indoors = (IsIndoors and IsIndoors()) == true
	local radiusYards = (indoors and MINIMAP_INDOOR_YARDS[zoom]) or MINIMAP_OUTDOOR_YARDS[zoom] or 166
	local mw = (_G.Minimap.GetWidth and _G.Minimap:GetWidth()) or 0
	if mw < 60 then mw = 140 end
	local halfW = mw * 0.5
	local maxR = halfW * 0.88
	local zoneW, zoneH = 2800, 2800
	if _G.PluribusHiveTerrainMesh and _G.PluribusHiveTerrainMesh.GetZoneDims then
		zoneW, zoneH = _G.PluribusHiveTerrainMesh:GetZoneDims(curZone)
	end

	local rotate = (GetCVar and GetCVar("rotateMinimap") == "1")
	local facing = (rotate and GetPlayerFacing and GetPlayerFacing()) or 0
	local cosF = rotate and math.cos(facing) or 1
	local sinF = rotate and math.sin(facing) or 0

	local function RotateIfNeeded(mx, my)
		if rotate then
			return mx * cosF - my * sinF, mx * sinF + my * cosF
		end
		return mx, my
	end

	local function ProjectToMinimap(tx, ty)
		local dxYds = ((tx - px) / 100) * zoneW
		local dyYds = -((ty - py) / 100) * zoneH -- screen Y is up (+), map Y is down (+)
		local mx = (dxYds / radiusYards) * halfW
		local my = (dyYds / radiusYards) * halfW
		return RotateIfNeeded(mx, my)
	end

	local dotIdx = 0
	local maxDots = 68
	local rimX, rimY, rimAngle = nil, nil, 0
	local firstSegColor = GetRouteModeColor(crossContinentDir and crossContinentDir.mode or (pathData and pathData.segments[1] and GetSegmentVisualMode(pathData.segments[1])) or "road")

	local function PlaceMinimapDot(cx, cy, col, coreSz)
		if dotIdx >= maxDots then return end
		local ringSz = coreSz + 2
		dotIdx = dotIdx + 1
		local ring = self.minimapRouteDotRings[dotIdx]
		if not ring then
			ring = layer:CreateTexture(nil, "ARTWORK")
			self.minimapRouteDotRings[dotIdx] = ring
		end
		ring:SetSize(ringSz, ringSz)
		ApplySolidTexture(ring, 0.03, 0.04, 0.06, 0.88)
		ring:ClearAllPoints()
		ring:SetPoint("CENTER", layer, "CENTER", cx, cy)
		ring:Show()

		local dot = self.minimapRouteDots[dotIdx]
		if not dot then
			dot = layer:CreateTexture(nil, "OVERLAY", nil, 6)
			self.minimapRouteDots[dotIdx] = dot
		end
		dot:SetSize(coreSz, coreSz)
		ApplySolidTexture(dot, col[1], col[2], col[3], 0.98)
		dot:ClearAllPoints()
		dot:SetPoint("CENTER", layer, "CENTER", cx, cy)
		dot:Show()
	end

	if crossContinentDir then
		local rx, ry = RotateIfNeeded(crossContinentDir.dx, crossContinentDir.dy)
		local len = math.sqrt(rx * rx + ry * ry)
		if len > 1e-4 then
			local ux, uy = rx / len, ry / len
			rimX, rimY = ux * maxR, uy * maxR
			rimAngle = math.atan2(uy, ux) - (math.pi / 2)
			local d = 10
			while d < (maxR - 5) and dotIdx < maxDots do
				PlaceMinimapDot(ux * d, uy * d, firstSegColor, 4)
				d = d + 7
			end
		end
	else
		for sIdx, seg in ipairs(pathData.segments) do
			local x1, y1 = ProjectToMinimap(seg.x1, seg.y1)
			local x2, y2 = ProjectToMinimap(seg.x2, seg.y2)
			local segMode = GetSegmentVisualMode(seg)
			local col = GetRouteModeColor(segMode)
			local segLen = math.sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2)

			if sIdx == 1 and segLen > 2 then
				local distToEnd = math.sqrt(x2 * x2 + y2 * y2)
				if distToEnd > maxR then
					local ang = math.atan2(y2, x2)
					rimX = math.cos(ang) * maxR
					rimY = math.sin(ang) * maxR
					rimAngle = ang - (math.pi / 2)
				else
					rimX = x2
					rimY = y2
					rimAngle = math.atan2(y2 - y1, x2 - x1) - (math.pi / 2)
				end
			end

			local cx1, cy1, cx2, cy2 = ClipSegmentToCircle(x1, y1, x2, y2, maxR)
			if cx1 then
				local clipLen = math.sqrt((cx2 - cx1) ^ 2 + (cy2 - cy1) ^ 2)
				local steps = math.min(28, math.max(1, math.floor(clipLen / 6.5)))
				local coreSz = (segMode == "down" or segMode == "up" or segMode == "deathskip") and 5 or 4
				for k = 1, steps do
					if dotIdx >= maxDots then break end
					local t = k / steps
					local cx = cx1 + (cx2 - cx1) * t
					local cy = cy1 + (cy2 - cy1) * t
					local r = math.sqrt(cx * cx + cy * cy)
					if r >= 5 and r <= maxR then
						PlaceMinimapDot(cx, cy, col, coreSz)
					end
				end
			end
		end
	end

	-- Show directional pip at target (if inside minimap) or on minimap rim (if farther away)
	if self.minimapEdgePip and rimX and rimY then
		self.minimapEdgePip:SetVertexColor(firstSegColor[1], firstSegColor[2], firstSegColor[3], 1.0)
		self.minimapEdgePip:ClearAllPoints()
		self.minimapEdgePip:SetPoint("CENTER", layer, "CENTER", rimX, rimY)
		if self.minimapEdgePip.SetRotation then
			pcall(self.minimapEdgePip.SetRotation, self.minimapEdgePip, rimAngle)
		end
		self.minimapEdgePip:Show()
	end
end

-- ============================================================================
-- IN-WORLD 3D GROUND / WATER PATH PROJECTION (AUTO-HIDDEN IN COMBAT!)
-- ============================================================================
function PluribusNavigationUI:HideWorldPathOverlay()
	for _, chev in ipairs(self.worldPathChevrons) do
		if chev and chev.Hide then chev:Hide() end
	end
	for _, sh in ipairs(self.worldPathShadows) do
		if sh and sh.Hide then sh:Hide() end
	end
end

function PluribusNavigationUI:EnsureWorldPathOverlay()
	if self.worldPathLayer then return self.worldPathLayer end
	if not _G.UIParent then return nil end

	local layer = CreateFrame("Frame", "PluribusWorldPathOverlay", UIParent)
	layer:SetAllPoints(UIParent)
	layer:SetFrameStrata("BACKGROUND")
	layer:SetFrameLevel(0)
	layer:EnableMouse(false)

	pcall(layer.RegisterEvent, layer, "PLAYER_REGEN_DISABLED")
	pcall(layer.RegisterEvent, layer, "PLAYER_REGEN_ENABLED")
	layer:SetScript("OnEvent", function(_, ev)
		if ev == "PLAYER_REGEN_DISABLED" then
			PluribusNavigationUI:HideWorldPathOverlay()
		elseif ev == "PLAYER_REGEN_ENABLED" then
			PluribusNavigationUI:UpdateWorldPathOverlay()
		end
	end)

	local accum = 0
	layer:SetScript("OnUpdate", function(_, elapsed)
		accum = accum + (elapsed or 0)
		if accum < 0.045 then return end
		accum = 0
		PluribusNavigationUI:UpdateWorldPathOverlay()
	end)

	self.worldPathLayer = layer
	return layer
end

function PluribusNavigationUI:UpdateWorldPathOverlay()
	self:HideWorldPathOverlay()
	if not self.activeWaypoint then return end

	local cfg = (_G.PluribusHive and _G.PluribusHive.GetConfig and _G.PluribusHive:GetConfig()) or nil
	if cfg and cfg.navShowWorldPath == false then return end

	-- Automatically hide during combat, death, flight taxi, or inside instances
	if (UnitAffectingCombat and UnitAffectingCombat("player"))
		or (InCombatLockdown and InCombatLockdown())
		or (UnitIsDeadOrGhost and UnitIsDeadOrGhost("player"))
		or (UnitOnTaxi and UnitOnTaxi("player")) then
		return
	end
	if IsInInstance then
		local inInst = IsInInstance()
		if inInst then return end
	end

	local layer = self:EnsureWorldPathOverlay()
	if not layer then return end

	local px, py = 0, 0
	if _G.PluribusUtils and _G.PluribusUtils.GetUnitMapPosition then
		local ux, uy = _G.PluribusUtils:GetUnitMapPosition("player")
		if ux and uy and (ux > 0 or uy > 0) then
			px, py = ux * 100, uy * 100
		end
	end
	if px == 0 and py == 0 then return end

	local curZone = (GetRealZoneText and GetRealZoneText()) or ""
	local pf = _G.PluribusHivePathfinder
	local pathData = (pf and pf.GetRoutePathForMap) and pf:GetRoutePathForMap(curZone, curZone, px, py) or nil
	if (not pathData or #pathData.segments == 0) and self.activeWaypoint then
		local wp = self.activeWaypoint
		local cz = pf and pf.CanonicalZone and pf:CanonicalZone(curZone) or curZone
		local wz = pf and pf.CanonicalZone and pf:CanonicalZone(wp.zone) or wp.zone
		if cz and wz and cz:lower() == wz:lower() then
			local fallbackMode = (IsIndoors and IsIndoors()) and "indoor" or ((IsSwimming and IsSwimming()) and "water" or "road")
			pathData = {
				segments = { { x1 = px, y1 = py, x2 = wp.x, y2 = wp.y, mode = fallbackMode } },
			}
		end
	end
	if not pathData or #pathData.segments == 0 then return end

	local zoneW, zoneH = 2800, 2800
	if _G.PluribusHiveTerrainMesh and _G.PluribusHiveTerrainMesh.GetZoneDims then
		zoneW, zoneH = _G.PluribusHiveTerrainMesh:GetZoneDims(curZone)
	end

	local facing = (GetPlayerFacing and GetPlayerFacing()) or 0
	local fwdNorth = math.cos(facing)
	local fwdEast = -math.sin(facing)
	local rightNorth = math.sin(facing)
	local rightEast = math.cos(facing)

	local scrW = (UIParent and UIParent:GetWidth()) or 1280
	local scrH = (UIParent and UIParent:GetHeight()) or 720
	local maxHalfW = scrW * 0.45

	-- Sample evenly spaced 3D ground/water points along the path ahead of the player
	local samples = {}
	local accumDist = 0
	local nextSampleAt = 3.5
	local sampleStepYds = 4.2
	local maxAheadYds = 56.0

	for _, seg in ipairs(pathData.segments) do
		local dxYds = ((seg.x2 - seg.x1) / 100) * zoneW
		local dyYds = -((seg.y2 - seg.y1) / 100) * zoneH
		local segYds = math.sqrt(dxYds * dxYds + dyYds * dyYds)
		local segMode = GetSegmentVisualMode(seg)
		if segYds > 0.25 then
			local startDist = accumDist
			local endDist = accumDist + segYds
			while nextSampleAt <= endDist and nextSampleAt <= maxAheadYds and #samples < 18 do
				local frac = (nextSampleAt - startDist) / segYds
				local sxMap = seg.x1 + (seg.x2 - seg.x1) * frac
				local syMap = seg.y1 + (seg.y2 - seg.y1) * frac
				local eastYds = ((sxMap - px) / 100) * zoneW
				local northYds = -((syMap - py) / 100) * zoneH
				local forward = northYds * fwdNorth + eastYds * fwdEast
				local lateral = northYds * rightNorth + eastYds * rightEast

				if forward > 2.6 and forward < 58.0 then
					local projX = (lateral / (forward * 0.72)) * (scrW * 0.5)
					if math.abs(projX) <= maxHalfW then
						local projY = -scrH * (0.07 + 0.34 * (3.2 / (forward + 2.4)))
						table.insert(samples, {
							sx = projX,
							sy = projY,
							forward = forward,
							mode = segMode,
						})
					end
				end
				nextSampleAt = nextSampleAt + sampleStepYds
			end
			accumDist = endDist
			if accumDist > maxAheadYds or #samples >= 18 then break end
		end
	end

	local count = #samples
	for i = 1, count do
		local pt = samples[i]
		local nxt = samples[i + 1]
		local prev = samples[i - 1]
		local angle = 0
		if nxt then
			angle = math.atan2(nxt.sy - pt.sy, nxt.sx - pt.sx) - (math.pi / 2)
		elseif prev then
			angle = math.atan2(pt.sy - prev.sy, pt.sx - prev.sx) - (math.pi / 2)
		end

		local col = GetRouteModeColor(pt.mode)
		local sz = math.max(10, math.min(28, 30 * (5.6 / (pt.forward + 3.4))))
		local fadeIn = math.min(1.0, math.max(0.2, (pt.forward - 2.6) / 3.5))
		local fadeOut = math.min(1.0, math.max(0.15, (58.0 - pt.forward) / 18.0))
		local alpha = 0.84 * fadeIn * fadeOut

		local sh = self.worldPathShadows[i]
		if not sh then
			sh = layer:CreateTexture(nil, "BACKGROUND")
			sh:SetTexture("Interface\\AddOns\\PluribusCore\\Media\\CompassArrow")
			self.worldPathShadows[i] = sh
		end
		sh:SetSize(sz + 4, sz + 4)
		sh:SetVertexColor(0.0, 0.0, 0.0, alpha * 0.55)
		sh:ClearAllPoints()
		sh:SetPoint("CENTER", layer, "CENTER", pt.sx, pt.sy - 2)
		if sh.SetRotation then
			pcall(sh.SetRotation, sh, angle)
		end
		sh:Show()

		local chev = self.worldPathChevrons[i]
		if not chev then
			chev = layer:CreateTexture(nil, "ARTWORK")
			chev:SetTexture("Interface\\AddOns\\PluribusCore\\Media\\CompassArrow")
			self.worldPathChevrons[i] = chev
		end
		chev:SetSize(sz, sz)
		chev:SetVertexColor(col[1], col[2], col[3], alpha)
		chev:ClearAllPoints()
		chev:SetPoint("CENTER", layer, "CENTER", pt.sx, pt.sy)
		if chev.SetRotation then
			pcall(chev.SetRotation, chev, angle)
		end
		chev:Show()
	end
end

-- ============================================================================
-- FRAMELESS TRANSPARENT BACKGROUND COMPASS ARROW (Left-Drag Move, Right-Click Menu)
-- ============================================================================
function PluribusNavigationUI:RecomputeActiveRoute()
	local wp = self.activeWaypoint
	if not wp then return end
	self:SetWaypoint(wp.name, wp.zone, wp.x, wp.y, wp.mapID, {
		fromDynamicRoute = wp._fromDynamicRoute,
		fromForeverTracker = wp._fromForeverTracker,
		stopId = wp._stopId,
		stopIndex = wp._stopIndex,
		stopTotal = wp._stopTotal,
		silent = true,
		keepHidden = true,
	})
end

function PluribusNavigationUI:ShowCompassContextMenu(anchor)
	local UI = _G.PluribusUIFramework
	if not UI then return end
	local cfg = (_G.PluribusHive and _G.PluribusHive.GetConfig and _G.PluribusHive:GetConfig()) or {}

	if not self.compassContextMenu then
		local menu = CreateFrame("Frame", "PluribusCompassContextMenu", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
		menu:SetFrameStrata("FULLSCREEN_DIALOG")
		menu:SetFrameLevel(120)
		menu:SetClampedToScreen(true)
		menu:EnableMouse(true)
		local p = UI.palette
		UI:ApplyBackdrop(menu, p.bg[1], p.bg[2], p.bg[3], 0.96, p.border[1], p.border[2], p.border[3], 0.95)
		menu:Hide()
		if _G.UISpecialFrames then
			table.insert(_G.UISpecialFrames, "PluribusCompassContextMenu")
		end
		self.compassContextMenu = menu
	end

	local menu = self.compassContextMenu
	UI:ClearContainer(menu)

	local items = {}
	table.insert(items, {
		label = "Pfeil ausblenden",
		r = 0.98, g = 0.78, b = 0.24,
		fn = function()
			cfg.navArrowHidden = true
			if PluribusNavigationUI.hudFrame then PluribusNavigationUI.hudFrame:Hide() end
		end,
	})
	if self.activeWaypoint and self.activeWaypoint._fromDynamicRoute then
		table.insert(items, {
			label = L("NAV_ROUTE_SKIP"),
			r = 0.98, g = 0.86, b = 0.40,
			fn = function()
				if _G.PluribusHiveDynamicRoute and _G.PluribusHiveDynamicRoute.SkipActiveStop then
					_G.PluribusHiveDynamicRoute:SkipActiveStop()
				end
			end,
		})
	end
	if self.hudFrame and self.hudFrame._transitWhisper and self.hudFrame._transitWhisper.providerName then
		local ctx = self.hudFrame._transitWhisper
		table.insert(items, {
			label = L("NAV_ASK_WHISPER") .. ": " .. tostring(ctx.providerName),
			r = 0.60, g = 0.82, b = 1.0,
			fn = function()
				if _G.PluribusHiveGuildTransit and _G.PluribusHiveGuildTransit.OpenWhisperPrompt then
					_G.PluribusHiveGuildTransit:OpenWhisperPrompt(ctx.providerName, ctx.mode, ctx.destLabel)
				end
			end,
		})
	end
	if self.activeWaypoint then
		table.insert(items, {
			label = L("NAV_CLEAR_ROUTE"),
			r = 0.97, g = 0.44, b = 0.44,
			fn = function() PluribusNavigationUI:ClearWaypoint() end,
		})
	end

	local wpOn = (cfg.navShowWorldPath ~= false)
	table.insert(items, {
		label = "Bodenpfad (3D): " .. (wpOn and "|cff4ade80Ein|r" or "|cff94a3b8Aus|r"),
		fn = function()
			cfg.navShowWorldPath = not wpOn
			PluribusNavigationUI:UpdateWorldPathOverlay()
		end,
	})

	local dsOn = (cfg.navAllowDeathskip == true)
	table.insert(items, {
		label = "Deathskips (15m+): " .. (dsOn and "|cfff87171Ein|r" or "|cff94a3b8Aus|r"),
		fn = function()
			cfg.navAllowDeathskip = not dsOn
			PluribusNavigationUI:RecomputeActiveRoute()
		end,
	})

	table.insert(items, {
		label = "Position zurücksetzen",
		fn = function()
			cfg.navArrowPos = nil
			if PluribusNavigationUI.hudFrame then
				PluribusNavigationUI.hudFrame:ClearAllPoints()
				PluribusNavigationUI.hudFrame:SetPoint("TOP", UIParent, "TOP", 0, -110)
			end
		end,
	})
	table.insert(items, {
		label = "Navigation öffnen",
		r = 0.22, g = 0.74, b = 0.97,
		fn = function() PluribusNavigationUI:Toggle() end,
	})

	local mw = 198
	local rowH = 22
	local pad = 6
	menu:SetSize(mw, pad * 2 + 16 + #items * rowH)

	local hdr = UI:CreateLabel(menu, "|cff38bdf8Pluribus Nav-Pfeil|r", 0.22, 0.74, 0.97, "GameFontNormalSmall")
	hdr:SetPoint("TOPLEFT", menu, "TOPLEFT", 10, -pad)

	local y = -(pad + 16)
	for _, it in ipairs(items) do
		local rowBtn = CreateFrame("Button", nil, menu)
		rowBtn:SetSize(mw - 10, rowH)
		rowBtn:SetPoint("TOPLEFT", menu, "TOPLEFT", 5, y)
		local hl = rowBtn:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		if hl.SetColorTexture then hl:SetColorTexture(0.22, 0.74, 0.97, 0.22) end
		local txt = rowBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		txt:SetPoint("LEFT", rowBtn, "LEFT", 6, 0)
		txt:SetJustifyH("LEFT")
		txt:SetText(it.label)
		if it.r then txt:SetTextColor(it.r, it.g, it.b, 1) end
		local fn = it.fn
		rowBtn:SetScript("OnClick", function()
			menu:Hide()
			if fn then fn() end
		end)
		y = y - rowH
	end

	-- Position cleanly near cursor
	local cx, cy = GetCursorPosition and GetCursorPosition()
	local scale = (UIParent and UIParent:GetEffectiveScale()) or 1
	menu:ClearAllPoints()
	if cx and cy then
		menu:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", (cx / scale) + 4, (cy / scale) - 4)
	elseif anchor then
		menu:SetPoint("TOPLEFT", anchor, "BOTTOMRIGHT", 2, 0)
	else
		menu:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
	end
	menu:Show()
end

function PluribusNavigationUI:EnsureCompassHUD()
	if self.hudFrame then return self.hudFrame end
	local UI = _G.PluribusUIFramework
	if not UI then return nil end

	-- Transparent, frameless arrow on LOW strata (visible above world, behind modal dialogs!)
	local hud = CreateFrame("Frame", "PluribusCompassHUD", UIParent)
	hud:SetSize(212, 108)
	hud:SetFrameStrata("LOW")
	hud:SetFrameLevel(5)
	if hud.SetToplevel then hud:SetToplevel(false) end

	local cfg = (_G.PluribusHive and _G.PluribusHive.GetConfig and _G.PluribusHive:GetConfig()) or nil
	if cfg and type(cfg.navArrowPos) == "table" and cfg.navArrowPos.point then
		hud:SetPoint(cfg.navArrowPos.point, UIParent, cfg.navArrowPos.relPoint or cfg.navArrowPos.point, tonumber(cfg.navArrowPos.x) or 0, tonumber(cfg.navArrowPos.y) or -110)
	else
		hud:SetPoint("TOP", UIParent, "TOP", 0, -110)
	end

	hud:SetMovable(true)
	hud:EnableMouse(true)
	hud:SetClampedToScreen(true)
	hud:RegisterForDrag("LeftButton")
	hud:SetScript("OnDragStart", function(f)
		if PluribusNavigationUI.compassContextMenu then
			PluribusNavigationUI.compassContextMenu:Hide()
		end
		pcall(f.StartMoving, f)
	end)
	hud:SetScript("OnDragStop", function(f)
		pcall(f.StopMovingOrSizing, f)
		local pt, _, relPt, ox, oy = f:GetPoint(1)
		local c = (_G.PluribusHive and _G.PluribusHive.GetConfig and _G.PluribusHive:GetConfig()) or nil
		if c and pt then
			c.navArrowPos = { point = pt, relPoint = relPt or pt, x = math.floor((ox or 0) + 0.5), y = math.floor((oy or 0) + 0.5) }
		end
	end)
	hud:SetScript("OnMouseUp", function(selfHud, mouseBtn)
		if mouseBtn == "RightButton" then
			PluribusNavigationUI:ShowCompassContextMenu(selfHud)
		end
	end)
	hud:SetScript("OnEnter", function(selfHud)
		GameTooltip:SetOwner(selfHud, "ANCHOR_BOTTOM")
		GameTooltip:SetText("|cff38bdf8Pluribus Navigationspfeil|r")
		GameTooltip:AddLine("Linksklick + Ziehen: Verschieben", 0.82, 0.90, 0.98)
		GameTooltip:AddLine("Rechtsklick: Menü / Ausblenden", 0.98, 0.78, 0.24)
		GameTooltip:Show()
	end)
	hud:SetScript("OnLeave", function() GameTooltip:Hide() end)

	-- Soft silhouette shadow behind arrow so it stays legible on bright ground with 0% background box
	local arrowShadow = hud:CreateTexture(nil, "BACKGROUND")
	arrowShadow:SetSize(48, 48)
	arrowShadow:SetPoint("TOP", hud, "TOP", 1, -4)
	arrowShadow:SetTexture("Interface\\AddOns\\PluribusCore\\Media\\CompassArrow")
	arrowShadow:SetVertexColor(0, 0, 0, 0.55)
	hud.arrowShadow = arrowShadow

	local arrow = hud:CreateTexture(nil, "ARTWORK")
	arrow:SetSize(44, 44)
	arrow:SetPoint("TOP", hud, "TOP", 0, -2)
	arrow:SetTexture("Interface\\AddOns\\PluribusCore\\Media\\CompassArrow")
	hud.arrow = arrow

	local function StyleShadowedText(fs)
		if fs.SetShadowOffset then fs:SetShadowOffset(1.2, -1.2) end
		if fs.SetShadowColor then fs:SetShadowColor(0, 0, 0, 1) end
	end

	local title = hud:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("TOP", arrow, "BOTTOM", 0, -2)
	title:SetWidth(208)
	title:SetJustifyH("CENTER")
	title:SetText("|cff38bdf8Compass Ready|r")
	StyleShadowedText(title)
	hud.title = title

	local dist = hud:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	dist:SetPoint("TOP", title, "BOTTOM", 0, -1)
	dist:SetWidth(208)
	dist:SetJustifyH("CENTER")
	dist:SetTextColor(0.29, 0.87, 0.50, 1)
	dist:SetText("")
	StyleShadowedText(dist)
	hud.dist = dist

	local routeInfo = hud:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	routeInfo:SetPoint("TOP", dist, "BOTTOM", 0, -1)
	routeInfo:SetWidth(208)
	routeInfo:SetJustifyH("CENTER")
	routeInfo:SetTextColor(0.95, 0.78, 0.30, 1)
	routeInfo:SetText("")
	StyleShadowedText(routeInfo)
	hud.routeInfo = routeInfo

	-- Keep meta alias pointing to routeInfo-compatible hidden string for legacy callers
	local meta = hud:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	meta:SetPoint("TOP", routeInfo, "BOTTOM", 0, -1)
	meta:SetWidth(208)
	meta:SetJustifyH("CENTER")
	meta:SetTextColor(0.80, 0.88, 0.96, 1)
	meta:SetText("")
	StyleShadowedText(meta)
	hud.meta = meta

	-- Live smart turn-by-turn compass bearing loop (uses HivePathfinder active leg, NOT straight-line!)
	local accum = 0
	local DEFAULT_COMPASS_COLOR = { 0.22, 0.88, 0.97 }
	local transitWhisperBuf = { providerName = nil, mode = nil, destLabel = nil }
	hud._transitWhisperBuf = transitWhisperBuf
	local lastLegMode, lastLegLabel, lastLegZone, lastLegProvider, lastLegSynced, lastLegNum
	local lastLegLine = nil
	local lastEtaSec = nil
	local lastEtaTxt = ""
	local lastDistMode, lastDistYards, lastDistTX, lastDistTY, lastDistZone, lastDistEta
	local lastDistText = nil
	local lastCR, lastCG, lastCB = nil, nil, nil
	local lastAngle = nil

	hud:SetScript("OnUpdate", function(selfHud, elapsed)
		accum = accum + (elapsed or 0)
		if accum < 0.06 then return end
		accum = 0
		local wp = PluribusNavigationUI.activeWaypoint
		if not wp then return end

		local curZone = (GetRealZoneText and GetRealZoneText()) or wp.zone or "Azeroth"
		local px, py = 0, 0
		if _G.PluribusUtils and _G.PluribusUtils.GetUnitMapPosition then
			local ux, uy = _G.PluribusUtils:GetUnitMapPosition("player")
			px, py = (ux or 0) * 100, (uy or 0) * 100
		end

		local targetX, targetY = wp.x or 50, wp.y or 50
		local targetZone = wp.zone or curZone
		local modeColor = DEFAULT_COMPASS_COLOR

		-- Ask Smart Pathfinder for the next road/indoor/up/down/water/flight/ship/portal/summon/deathskip leg!
		local legMode = nil
		local legLabel = nil
		local legZone = nil
		local legProvider = nil
		local legSynced = nil
		local legNum = nil
		local pf = _G.PluribusHivePathfinder
		if pf and pf.GetActiveLeg then
			local leg = pf:GetActiveLeg(curZone, px, py)
			if leg then
				if leg.x and leg.y then
					targetX, targetY = leg.x, leg.y
				end
				if leg.zone and leg.zone ~= "" then
					targetZone = leg.zone
				end
				legMode = GetSegmentVisualMode(leg)
				modeColor = GetRouteModeColor(legMode) or DEFAULT_COMPASS_COLOR
				legLabel = leg.label
				legZone = leg.zone
				legProvider = leg.providerName
				legSynced = (leg.isSynced or leg.synced) and true or false
				if legMode == "flight" then
					legNum = leg.etaSec and math.floor(leg.etaSec) or -1
				elseif legMode == "boat" or legMode == "zeppelin" then
					legNum = leg.waitSec and math.floor(leg.waitSec) or -1
				elseif legMode == "down" then
					legNum = (leg.fallDmgPct and leg.fallDmgPct > 0) and math.floor(leg.fallDmgPct + 0.5) or 0
				else
					legNum = 0
				end
			end
		end

		if (legMode == "portal" or legMode == "summon") and legProvider then
			transitWhisperBuf.providerName = legProvider
			transitWhisperBuf.mode = legMode
			transitWhisperBuf.destLabel = legLabel or legZone
			selfHud._transitWhisper = transitWhisperBuf
		else
			selfHud._transitWhisper = nil
		end

		if legMode ~= lastLegMode or legLabel ~= lastLegLabel or legZone ~= lastLegZone
			or legProvider ~= lastLegProvider or legSynced ~= lastLegSynced or legNum ~= lastLegNum then
			lastLegMode, lastLegLabel, lastLegZone = legMode, legLabel, legZone
			lastLegProvider, lastLegSynced, lastLegNum = legProvider, legSynced, legNum
			local legLine = ""
			if legMode == "portal" then
				local who = legProvider and (" · " .. tostring(legProvider)) or ""
				legLine = "|cff60a5fa[" .. L("NAV_LEG_PORTAL") .. "]|r " .. tostring(legLabel or legZone) .. who
			elseif legMode == "summon" then
				local who = legProvider and (" · " .. tostring(legProvider)) or ""
				legLine = "|cffc084fc[" .. L("NAV_LEG_SUMMON") .. "]|r " .. tostring(legLabel or legZone) .. who
			elseif legMode == "flight" then
				local syncTag = legSynced and "Hive" or L("NAV_ESTIMATED")
				local durTxt = (legNum and legNum >= 0) and string.format(" (%ds · %s)", legNum, syncTag) or ""
				legLine = "|cff38bdf8[" .. L("NAV_LEG_FLIGHT") .. "]|r -> " .. tostring(legLabel or legZone) .. durTxt
			elseif legMode == "boat" or legMode == "zeppelin" then
				local waitTxt = ""
				if legNum and legNum >= 0 then
					local syncTag = legSynced and L("NAV_SYNCED") or L("NAV_ESTIMATED")
					waitTxt = string.format(" (%ds · %s)", legNum, syncTag)
				end
				legLine = "|cfffbbf24[" .. L(legMode == "boat" and "NAV_LEG_BOAT" or "NAV_LEG_ZEPPELIN") .. "]|r " .. tostring(legLabel or "") .. waitTxt
			elseif legMode == "water" then
				legLine = "|cff22d3ee[Schwimmen]|r -> " .. tostring(legLabel or legZone)
			elseif legMode == "indoor" then
				legLine = "|cfff97316[Drinnen]|r -> " .. tostring(legLabel or legZone)
			elseif legMode == "up" then
				legLine = "|cfffacc15[Hoch]|r -> " .. tostring(legLabel or legZone)
			elseif legMode == "down" then
				local fallStr = (legNum and legNum > 0) and string.format(" (-%d%% HP)", legNum) or ""
				legLine = "|cfff472b6[Runter" .. fallStr .. "]|r -> " .. tostring(legLabel or legZone)
			elseif legMode == "deathskip" then
				legLine = "|cfff87171[Deathskip]|r -> " .. tostring(legLabel or legZone)
			elseif legMode ~= nil then
				legLine = "|cff4ade80[Laufen]|r -> " .. tostring(legLabel or legZone)
			end
			if legLine ~= lastLegLine then
				lastLegLine = legLine
				selfHud.routeInfo:SetText(legLine)
			end
		end

		local sameLegZone = ZonesMatchCanonical(curZone, targetZone)
		local sameFinalZone = ZonesMatchCanonical(curZone, wp.zone)
		local facing = (GetPlayerFacing and GetPlayerFacing()) or 0

		local activeR = pf and pf.activeRoute
		local totalSec = activeR and (activeR.totalEtaSec or activeR.totalSec)
		local etaSec = (totalSec and totalSec > 0) and math.floor(totalSec) or 0
		if etaSec ~= lastEtaSec then
			lastEtaSec = etaSec
			if etaSec > 0 then
				lastEtaTxt = etaSec >= 60 and string.format(" · %dm%ds", math.floor(etaSec / 60), etaSec % 60) or string.format(" · %ds", etaSec)
			else
				lastEtaTxt = ""
			end
		end

		local dx, dy = 0, 0
		local hasBearing = false
		local distMode = 0
		local distYards = 0
		local roundedTX = math.floor((targetX or 0) * 10 + 0.5)
		local roundedTY = math.floor((targetY or 0) * 10 + 0.5)

		if sameLegZone then
			dx = targetX - px
			dy = targetY - py
			hasBearing = true
			distYards = (pf and pf.DistanceYards)
				and math.floor(pf:DistanceYards(curZone, px, py, targetX, targetY))
				or math.floor(math.sqrt(dx * dx + dy * dy) * 28)
			local finalYards = sameFinalZone
				and ((pf and pf.DistanceYards) and pf:DistanceYards(curZone, px, py, wp.x or 50, wp.y or 50)
					or (math.sqrt(((wp.x or 50) - px)^2 + ((wp.y or 50) - py)^2) * 28))
				or 999999
			if sameFinalZone and finalYards < 18 then
				distMode = 1
			else
				distMode = 2
			end
		else
			-- Cross-zone guard (Issue #9): NEVER subtract player's local coords from another zone's local coords!
			local cZoneCanon = (pf and pf.CanonicalZone and pf:CanonicalZone(curZone)) or curZone
			local tZoneCanon = (pf and pf.CanonicalZone and pf:CanonicalZone(targetZone)) or targetZone
			local cB = pf and pf.ZONE_CONTINENT_BOUNDS and pf.ZONE_CONTINENT_BOUNDS[cZoneCanon]
			local tB = pf and pf.ZONE_CONTINENT_BOUNDS and pf.ZONE_CONTINENT_BOUNDS[tZoneCanon]
			if cB and tB and cB.cont == tB.cont and pf.ProjectCoordToViewedMap then
				local contName = (cB.cont == 1) and "Eastern Kingdoms" or "Kalimdor"
				local cpx, cpy = pf:ProjectCoordToViewedMap(curZone, px, py, contName)
				local ctx, cty = pf:ProjectCoordToViewedMap(targetZone, targetX, targetY, contName)
				if cpx and cpy and ctx and cty then
					dx = ctx - cpx
					dy = cty - cpy
					hasBearing = true
				end
				distMode = 3
			else
				distMode = 4
			end
		end

		if distMode ~= lastDistMode or distYards ~= lastDistYards or roundedTX ~= lastDistTX
			or roundedTY ~= lastDistTY or targetZone ~= lastDistZone or etaSec ~= lastDistEta then
			lastDistMode, lastDistYards, lastDistTX, lastDistTY, lastDistZone, lastDistEta =
				distMode, distYards, roundedTX, roundedTY, targetZone, etaSec
			local distText
			if distMode == 1 then
				distText = "|cff4ade80" .. L("NAV_ARRIVED") .. "|r"
			elseif distMode == 2 then
				distText = string.format("|cff4ade80~%d yds|r |cffcbd5e1(%.1f, %.1f)%s|r", distYards, targetX, targetY, lastEtaTxt)
			elseif distMode == 3 then
				distText = string.format("|cfffbbf24-> %s|r |cffcbd5e1(%.1f, %.1f)%s|r", tostring(targetZone), targetX, targetY, lastEtaTxt)
			else
				distText = string.format("|cfffbbf24-> %s|r |cff94a3b8(anderer Kontinent)%s|r", tostring(targetZone), lastEtaTxt)
			end
			if distText ~= lastDistText then
				lastDistText = distText
				selfHud.dist:SetText(distText)
			end
		end

		local relAngle = hasBearing and (math.atan2(-dx, -dy) - facing) or 0
		if lastAngle == nil or math.abs(relAngle - lastAngle) > 0.002 then
			lastAngle = relAngle
			if selfHud.arrow.SetRotation then
				pcall(selfHud.arrow.SetRotation, selfHud.arrow, relAngle)
			end
			if selfHud.arrowShadow and selfHud.arrowShadow.SetRotation then
				pcall(selfHud.arrowShadow.SetRotation, selfHud.arrowShadow, relAngle)
			end
		end
		if modeColor[1] ~= lastCR or modeColor[2] ~= lastCG or modeColor[3] ~= lastCB then
			lastCR, lastCG, lastCB = modeColor[1], modeColor[2], modeColor[3]
			if selfHud.arrow.SetVertexColor then
				selfHud.arrow:SetVertexColor(lastCR, lastCG, lastCB, 1)
			end
		end
	end)

	hud:Hide()
	self.hudFrame = hud
	return hud
end

function PluribusNavigationUI:ToggleCompassHUD()
	local hud = self:EnsureCompassHUD()
	if not hud then return end
	local cfg = (_G.PluribusHive and _G.PluribusHive.GetConfig and _G.PluribusHive:GetConfig()) or nil
	if hud:IsShown() then
		if cfg then cfg.navArrowHidden = true end
		hud:Hide()
	else
		if cfg then cfg.navArrowHidden = false end
		hud:Show()
		if self.activeWaypoint then
			hud.title:SetText("|cff38bdf8" .. tostring(self.activeWaypoint.name):sub(1, 28) .. "|r")
			hud.meta:SetText("")
		else
			hud.title:SetText("|cff38bdf8Pluribus Pathfinder|r")
			hud.dist:SetText("Alt+Klick Karte · Rechtsklick: Menü")
			hud.routeInfo:SetText("")
			hud.meta:SetText("")
		end
	end
end

function PluribusNavigationUI:ClearWaypoint()
	self.activeWaypoint = nil
	if _G.PluribusHivePathfinder and _G.PluribusHivePathfinder.ClearRoute then
		_G.PluribusHivePathfinder:ClearRoute()
	end
	-- Keep Blizzard's native group-visible UserWaypoint untouched unless user explicitly enabled syncNativeBlizzardWaypoint!
	local cfg = (_G.PluribusHive and _G.PluribusHive.GetConfig and _G.PluribusHive:GetConfig()) or nil
	if cfg and cfg.syncNativeBlizzardWaypoint == true and not (InCombatLockdown and InCombatLockdown()) and C_Map and C_Map.ClearUserWaypoint then
		pcall(C_Map.ClearUserWaypoint)
	end
	if self.compassContextMenu then self.compassContextMenu:Hide() end
	if self.hudFrame then
		self.hudFrame:Hide()
	end
	self:HideWorldMapRoutePath()
	self:HideMinimapRoutePath()
	self:HideWorldPathOverlay()
	if self.mainWindow and self.mainWindow:IsShown() then self:Refresh() end
end

function PluribusNavigationUI:SetWaypoint(name, zone, x, y, mapID, opts)
	opts = type(opts) == "table" and opts or {}
	local nx = math.max(0, math.min(100, tonumber(x) or 50))
	local ny = math.max(0, math.min(100, tonumber(y) or 50))
	local destZone = tostring(zone or (GetRealZoneText and GetRealZoneText()) or "Azeroth")
	self.activeWaypoint = {
		name = tostring(name or "Waypoint"),
		zone = destZone,
		x = nx,
		y = ny,
		mapID = tonumber(mapID) or 0,
		_fromDynamicRoute = opts.fromDynamicRoute == true,
		_fromForeverTracker = opts.fromForeverTracker == true,
		_stopId = opts.stopId,
		_stopIndex = opts.stopIndex,
		_stopTotal = opts.stopTotal,
	}

	-- Compute multi-modal optimal route (roads, barriers, water/Robbe, cliff drop-offs, discovered FPs, guild-synced ships, level safety!)
	local routeSummary = destZone
	if _G.PluribusHivePathfinder and _G.PluribusHivePathfinder.SetRouteTo then
		local curZone = (GetRealZoneText and GetRealZoneText()) or destZone
		local px, py = 50, 50
		if _G.PluribusUtils and _G.PluribusUtils.GetUnitMapPosition then
			local ux, uy = _G.PluribusUtils:GetUnitMapPosition("player")
			if ux and uy and (ux > 0 or uy > 0) then
				px, py = ux * 100, uy * 100
			end
		end
		local route = _G.PluribusHivePathfinder:SetRouteTo(curZone, px, py, destZone, nx, ny, self.activeWaypoint.name)
		if route and route.summary then
			routeSummary = route.summary
		end
	end

	-- Keep Blizzard's native UserWaypoint (group-shared pin) 100% separate! Only sync if explicitly opted in.
	local cfg = (_G.PluribusHive and _G.PluribusHive.GetConfig and _G.PluribusHive:GetConfig()) or nil
	if cfg and cfg.syncNativeBlizzardWaypoint == true and not (InCombatLockdown and InCombatLockdown()) then
		local syncedNativeLeg = false
		if _G.PluribusHivePathfinder and _G.PluribusHivePathfinder.activeRoute and _G.PluribusHivePathfinder.activeRoute.legs then
			local firstLeg = _G.PluribusHivePathfinder.activeRoute.legs[1]
			if firstLeg and _G.PluribusHiveTerrainMesh and _G.PluribusHiveTerrainMesh.SyncNativeWaypointToActiveLeg then
				syncedNativeLeg = _G.PluribusHiveTerrainMesh:SyncNativeWaypointToActiveLeg(firstLeg)
			end
		end
		if not syncedNativeLeg and mapID and mapID > 0 and C_Map and C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates then
			pcall(function()
				C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, nx / 100, ny / 100))
				if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
					C_SuperTrack.SetSuperTrackedUserWaypoint(true)
				end
			end)
		end
	end

	if cfg and not opts.keepHidden then
		cfg.navArrowHidden = false
	end

	local hud = self:EnsureCompassHUD()
	if hud then
		local idxBadge = (opts.fromDynamicRoute and opts.stopIndex and opts.stopTotal)
			and string.format("|cff94a3b8(%d/%d)|r ", opts.stopIndex, opts.stopTotal) or ""
		hud.title:SetText(idxBadge .. "|cff38bdf8" .. self.activeWaypoint.name:sub(1, 28) .. "|r")
		hud.meta:SetText("")
		if not (cfg and cfg.navArrowHidden == true) then
			hud:Show()
		end
	end

	self:EnsureMinimapRouteLayer()
	self:UpdateMinimapRoutePath()
	self:EnsureWorldPathOverlay()
	self:UpdateWorldPathOverlay()
	self._lastRouteRenderKey = nil
	self:RefreshWorldMapRoutePath(true)

	if not opts.silent and _G.PluribusUIFramework then
		_G.PluribusUIFramework:ShowNotification(string.format("|cff4ade80Pathfinder:|r %s — %s", self.activeWaypoint.name, routeSummary), 3.5)
	end
	if self.mainWindow and self.mainWindow:IsShown() then self:Refresh() end
end

-- Extract normalized 0..100 World Map coordinates cleanly across zoomed ScrollContainer & legacy WorldMapButton
function PluribusNavigationUI:GetWorldMapClickCoords(clickedFrame)
	local wm = _G.WorldMapFrame
	if wm and wm.ScrollContainer and wm.ScrollContainer.GetNormalizedCursorPosition then
		local ok, ux, uy = pcall(wm.ScrollContainer.GetNormalizedCursorPosition, wm.ScrollContainer)
		if ok and type(ux) == "number" and type(uy) == "number" and ux >= 0 and ux <= 1 and uy >= 0 and uy <= 1 then
			return ux * 100, uy * 100
		end
	end

	local cx, cy = GetCursorPosition and GetCursorPosition()
	if not cx or not cy then return nil, nil end
	local canvas = (clickedFrame and clickedFrame.GetLeft and clickedFrame:GetLeft()) and clickedFrame or self:GetWorldMapCanvas()
	if not canvas or not canvas.GetLeft then return nil, nil end
	local scale = (canvas.GetEffectiveScale and canvas:GetEffectiveScale()) or 1
	cx, cy = cx / scale, cy / scale
	local left, top = canvas:GetLeft(), canvas:GetTop()
	local w, h = canvas:GetWidth(), canvas:GetHeight()
	if left and top and w and h and w > 0 and h > 0 then
		local nx = ((cx - left) / w) * 100
		local ny = ((top - cy) / h) * 100
		if nx >= 0 and nx <= 100 and ny >= 0 and ny <= 100 then
			return nx, ny
		end
	end
	return nil, nil
end

function PluribusNavigationUI:HandleWorldMapModifierClick(clickedFrame, mouseBtn)
	if mouseBtn and mouseBtn ~= "LeftButton" then return false end
	-- Leave Ctrl+Click 100% free for Blizzard's native group-visible map pin!
	-- Use Alt+Left-Click for private Pathfinder navigation, and Alt+Shift+Left-Click to save a persistent Pluribus Pin & navigate.
	local altDown = (IsAltKeyDown and IsAltKeyDown()) == true
	local shiftDown = (IsShiftKeyDown and IsShiftKeyDown()) == true
	if not altDown then return false end

	-- Debounce so multiple hooked map layers never double-fire on a single click
	local now = (GetTime and GetTime()) or 0
	if now > 0 and (now - (self._lastMapClickAt or 0)) < 0.18 then
		return true
	end

	local nx, ny = self:GetWorldMapClickCoords(clickedFrame)
	if not nx or not ny then return false end

	self._lastMapClickAt = now
	nx = math.floor(nx * 10 + 0.5) / 10
	ny = math.floor(ny * 10 + 0.5) / 10
	local zone, mapID = self:GetCurrentViewedMapContext()

	if shiftDown then
		-- Alt + Shift + Left-Click: save persistent Pluribus Pin AND start Pathfinder navigation
		local pin = self:AddPin(nil, zone, nx, ny, mapID)
		if pin then
			self:SetWaypoint(pin.name, pin.zone, pin.x, pin.y, pin.mapID)
		end
	else
		-- Alt + Left-Click: start private Smart Pathfinder navigation immediately (never touches native group pin!)
		local label = string.format("%s (%.1f, %.1f)", tostring(zone or "Azeroth"), nx, ny)
		self:SetWaypoint(label, zone, nx, ny, mapID)
	end
	return true
end

local hookedMapTargets = setmetatable({}, { __mode = "k" })

-- Attach World Map side tab (in-menu pagination!) + non-blocking Alt+Left-Click Instant Nav + Route Overlay!
-- CRITICAL: NEVER hook OnMouseDown/OnMouseUp on ScrollContainer.Child, GetWorldMapCanvas(), or WorldMapDetailFrame
-- because adding mouse scripts to child canvases swallows clicks and breaks Blizzard's zone click-to-open!
function PluribusNavigationUI:AttachToWorldMap()
	local host = _G.WorldMapFrame
	if not host or not _G.PluribusUIFramework then return end
	if InCombatLockdown and InCombatLockdown() then return end

	local function HookAllMapClickTargets()
		-- 1. Preferred modern Classic / Warcraft Forever API: AddCanvasClickHandler returns false for normal clicks
		--    so Blizzard's native zone click-to-open & right-click zoom-out remain 100% untouched!
		if host.AddCanvasClickHandler and not self.worldMapClickHandlerAdded then
			self.worldMapClickHandlerAdded = true
			pcall(host.AddCanvasClickHandler, host, function(_, mouseBtn)
				if mouseBtn == "LeftButton" and IsAltKeyDown and IsAltKeyDown() then
					return PluribusNavigationUI:HandleWorldMapModifierClick(nil, mouseBtn)
				end
				return false
			end, 10)
		elseif host.ScrollContainer and host.ScrollContainer.HookScript and not hookedMapTargets[host.ScrollContainer] then
			-- Fallback only if AddCanvasClickHandler is absent: hook ScrollContainer (NOT Child!) on OnMouseUp
			hookedMapTargets[host.ScrollContainer] = true
			pcall(host.ScrollContainer.HookScript, host.ScrollContainer, "OnMouseUp", function(sc, mouseBtn)
				if mouseBtn == "LeftButton" and IsAltKeyDown and IsAltKeyDown() then
					PluribusNavigationUI:HandleWorldMapModifierClick(sc, mouseBtn)
				end
			end)
		end

		-- 2. Legacy 1.12 / Classic WorldMapButton_OnClick (secure post-hook, never blocks zone clicks!)
		if hooksecurefunc and _G.WorldMapButton_OnClick and not self._worldMapButtonFnHooked then
			self._worldMapButtonFnHooked = true
			pcall(hooksecurefunc, "WorldMapButton_OnClick", function(btnFrame, mouseBtn)
				if mouseBtn == "LeftButton" and IsAltKeyDown and IsAltKeyDown() then
					PluribusNavigationUI:HandleWorldMapModifierClick(btnFrame, mouseBtn)
				end
			end)
		end
	end

	HookAllMapClickTargets()
	if self.worldMapAttached then return end
	self.worldMapAttached = true

	local UI = _G.PluribusUIFramework
	if not _G.PluribusHive or _G.PluribusHive:GetConfig().attachSideTabs ~= false then
		if UI.GetOrCreateHostPager then
			local pager = UI:GetOrCreateHostPager(host, "worldmap", {
				preferredY = -64,
				minYOffset = -64,
				insetLeft = 14,
				insetRight = 14,
				insetTop = 42,
				insetBottom = 18,
			})
			if pager and (not pager.HasPage or not pager:HasPage("forever_shortestpath")) then
				self.navSideTab = pager:AddPage({
					id = "forever_shortestpath",
					icon = "Interface\\Icons\\INV_Misc_Map_01",
					title = L("NAV_TITLE"),
					tooltip = L("NAV_PINS_HINT"),
					render = function(body, bw, bh)
						PluribusNavigationUI:RenderEmbedded(body, math.max(340, (bw or 580) - 8), math.max(320, (bh or 420) - 8), function()
							pager:RefreshActivePage()
						end)
					end,
				})
			end
		else
			local tab = UI:CreateSideTab(host, 1, {
				icon = "Interface\\Icons\\INV_Misc_Map_01",
				title = L("NAV_TITLE"),
				tooltip = L("NAV_PINS_HINT"),
				yOffset = -64,
				onClick = function() PluribusNavigationUI:Toggle() end,
			})
			self.navSideTab = tab
		end
	end

	if host.HookScript then
		pcall(host.HookScript, host, "OnShow", function()
			HookAllMapClickTargets()
			PluribusNavigationUI:ScheduleWorldMapRefresh(true)
		end)
		local wmAccum = 0
		pcall(host.HookScript, host, "OnUpdate", function(_, elapsed)
			if not PluribusNavigationUI.activeWaypoint then return end
			wmAccum = wmAccum + (elapsed or 0)
			if wmAccum < 0.45 then return end
			wmAccum = 0
			PluribusNavigationUI:RefreshWorldMapRoutePath(false)
		end)
	end
	if hooksecurefunc and _G.WorldMapFrame_Update then
		pcall(hooksecurefunc, "WorldMapFrame_Update", function()
			PluribusNavigationUI:ScheduleWorldMapRefresh(true)
		end)
	end
	if hooksecurefunc and host.OnMapChanged then
		pcall(hooksecurefunc, host, "OnMapChanged", function()
			PluribusNavigationUI:ScheduleWorldMapRefresh(true)
		end)
	end
	if hooksecurefunc and host.SetMapID then
		pcall(hooksecurefunc, host, "SetMapID", function()
			PluribusNavigationUI:ScheduleWorldMapRefresh(true)
		end)
	end
end

-- Clamp single-line label safely inside a row so it never overlaps right-side action buttons
local function ClampSingleLineLabel(lbl, maxW)
	if not lbl then return end
	if lbl.SetWidth then lbl:SetWidth(math.max(60, math.floor(maxW or 180))) end
	if lbl.SetHeight then lbl:SetHeight(15) end
	if lbl.SetJustifyH then lbl:SetJustifyH("LEFT") end
	if lbl.SetWordWrap then pcall(lbl.SetWordWrap, lbl, false) end
	if lbl.SetMaxLines then pcall(lbl.SetMaxLines, lbl, 1) end
end

-- Shared graphical Navigation renderer (Smart Pathfinder + World Map Pins + Guild GPS)
function PluribusNavigationUI:RenderEmbedded(parent, width, height, onRefresh)
	local UI = _G.PluribusUIFramework
	if not UI or not parent then return end
	local availW = tonumber(width) or (parent.GetWidth and parent:GetWidth()) or 724
	local availH = tonumber(height) or (parent.GetHeight and parent:GetHeight()) or 440
	local padX = 10
	local contentW = math.max(280, math.floor(availW - padX * 2))

	local pf = _G.PluribusHivePathfinder
	local routeMeta = (pf and pf.activeRoute and pf.activeRoute.summary) or nil
	local activeSub = self.activeWaypoint
		and string.format("|cff4ade80Route:|r %s — %s", tostring(self.activeWaypoint.name or ""), tostring(routeMeta or string.format("%s (%.1f, %.1f)", tostring(self.activeWaypoint.zone or ""), tonumber(self.activeWaypoint.x) or 50, tonumber(self.activeWaypoint.y) or 50)))
		or L("NAV_PINS_HINT")
	local bannerRightReserve = self.activeWaypoint and 216 or 126
	local banner = UI:CreateBannerCard(parent, contentW, 56, "Interface\\AddOns\\PluribusCore\\Media\\CompassArrow",
		"|cff38bdf8" .. L("NAV_TITLE") .. "|r", activeSub, 0.22, 0.74, 0.97, bannerRightReserve)
	banner:SetPoint("TOPLEFT", parent, "TOPLEFT", padX, -8)

	local hudBtn = UI:CreateButton(banner, (self.hudFrame and self.hudFrame:IsShown()) and L("NAV_COMPASS_HIDE") or L("NAV_COMPASS_SHOW"), 112, 24, function()
		PluribusNavigationUI:ToggleCompassHUD()
		if onRefresh then onRefresh() end
	end, true)
	hudBtn:SetPoint("RIGHT", banner, "RIGHT", -8, 0)

	if self.activeWaypoint then
		local clrBtn = UI:CreateButton(banner, L("NAV_CLEAR_ROUTE"), 88, 24, function()
			PluribusNavigationUI:ClearWaypoint()
			if onRefresh then onRefresh() end
		end)
		clrBtn:SetPoint("RIGHT", hudBtn, "LEFT", -6, 0)
	end

	-- Category Tabs (auto-wrapped cleanly so narrow hosts never clip horizontally)
	local pins = self:GetPinsDB()
	local dynRoute = _G.PluribusHiveDynamicRoute
	local dynActive, dynSkipped = {}, {}
	if dynRoute and dynRoute.GetActiveAndSkipped then
		dynActive, dynSkipped = dynRoute:GetActiveAndSkipped()
	end
	local gtProviders = (_G.PluribusHiveGuildTransit and _G.PluribusHiveGuildTransit.GetEligibleProviders)
		and _G.PluribusHiveGuildTransit:GetEligibleProviders()
		or { mages = {}, warlocks = {}, all = {}, skippedInstanced = 0 }
	local transitCount = #(gtProviders.all or {})
	local cats = {
		{ key = "Route",    label = L("NAV_CAT_ROUTE") .. " (" .. #dynActive .. ")", w = 84 },
		{ key = "Pins",     label = L("NAV_CAT_PINS") .. " (" .. #pins .. ")", w = 78 },
		{ key = "Transit",  label = L("NAV_CAT_TRANSIT") .. " (" .. transitCount .. ")", w = 104 },
		{ key = "Raids",    label = L("NAV_CAT_RAIDS"),    w = 54 },
		{ key = "Dungeons", label = L("NAV_CAT_DUNGEONS"), w = 72 },
		{ key = "Cities",   label = L("NAV_CAT_CITIES"),   w = 58 },
		{ key = "Bosses",   label = L("NAV_CAT_BOSSES"),   w = 68 },
		{ key = "Guild",    label = L("NAV_CAT_GUILD"),    w = 72 },
	}
	local catX = padX
	local catY = -70
	for _, cat in ipairs(cats) do
		if catX > padX and (catX + cat.w) > (padX + contentW) then
			catX = padX
			catY = catY - 26
		end
		local b = UI:CreateButton(parent, cat.label, cat.w, 22, function()
			PluribusNavigationUI.selectedCat = cat.key
			if onRefresh then onRefresh() end
		end)
		b:SetPoint("TOPLEFT", parent, "TOPLEFT", catX, catY)
		b:SetActiveState(self.selectedCat == cat.key)
		catX = catX + cat.w + 4
	end
	local curY = catY - 28

	-- Pathfinder Speed, Mode, 3D Path / Deathskip Toggles & Color Legend Strip
	local cfg = (_G.PluribusHive and _G.PluribusHive.GetConfig and _G.PluribusHive:GetConfig()) or {}
	local speedStrip = ""
	if pf and pf.GetTravelProfile then
		local prof = pf:GetTravelProfile()
		local fpCount = pf.GetDiscoveredFlightCount and pf:GetDiscoveredFlightCount() or 0
		local avoidStr = prof.avoidHighLevel and "|cff4ade80Safe|r" or "|cfffbbf24Direkt|r"
		local gtStr = prof.useGuildTransit
			and string.format("|cff60a5fa%dM|r/|cffc084fc%dW|r", #(gtProviders.mages or {}), #(gtProviders.warlocks or {}))
			or "|cff94a3b8Aus|r"
		speedStrip = string.format("Land: |cff38bdf8%d%%|r · Wasser: |cff22d3ee%d%%|r · FPs: |cfffbbf24%d|r · %s · Transit: %s",
			math.floor((prof.landMult or 1) * 100 + 0.5),
			math.floor((prof.waterMult or 0.67) * 100 + 0.5),
			fpCount, avoidStr, gtStr)
	end

	local dsOn = (cfg.navAllowDeathskip == true)
	local wpOn = (cfg.navShowWorldPath ~= false)
	local sLbl = UI:CreateLabel(parent, speedStrip, 0.78, 0.88, 0.96, "GameFontHighlightSmall")
	sLbl:SetPoint("TOPLEFT", parent, "TOPLEFT", padX + 2, curY - 3)

	if contentW >= 510 then
		ClampSingleLineLabel(sLbl, contentW - 242)
		local dsBtn = UI:CreateButton(parent, "Deathskip 15m+: " .. (dsOn and "Ein" or "Aus"), 118, 20, function()
			cfg.navAllowDeathskip = not (cfg.navAllowDeathskip == true)
			PluribusNavigationUI:RecomputeActiveRoute()
			if onRefresh then onRefresh() end
		end, dsOn)
		dsBtn:SetPoint("TOPRIGHT", parent, "TOPLEFT", padX + contentW, curY)

		local wpBtn = UI:CreateButton(parent, "3D-Bodenpfad: " .. (wpOn and "Ein" or "Aus"), 112, 20, function()
			cfg.navShowWorldPath = not (cfg.navShowWorldPath ~= false)
			PluribusNavigationUI:UpdateWorldPathOverlay()
			if onRefresh then onRefresh() end
		end, wpOn)
		wpBtn:SetPoint("RIGHT", dsBtn, "LEFT", -4, 0)
		curY = curY - 24
	else
		ClampSingleLineLabel(sLbl, contentW - 4)
		curY = curY - 18
		local wpBtn = UI:CreateButton(parent, "3D-Bodenpfad: " .. (wpOn and "Ein" or "Aus"), 118, 20, function()
			cfg.navShowWorldPath = not (cfg.navShowWorldPath ~= false)
			PluribusNavigationUI:UpdateWorldPathOverlay()
			if onRefresh then onRefresh() end
		end, wpOn)
		wpBtn:SetPoint("TOPLEFT", parent, "TOPLEFT", padX, curY)

		local dsBtn = UI:CreateButton(parent, "Deathskip 15m+: " .. (dsOn and "Ein" or "Aus"), 122, 20, function()
			cfg.navAllowDeathskip = not (cfg.navAllowDeathskip == true)
			PluribusNavigationUI:RecomputeActiveRoute()
			if onRefresh then onRefresh() end
		end, dsOn)
		dsBtn:SetPoint("LEFT", wpBtn, "RIGHT", 6, 0)
		curY = curY - 24
	end

	local legendLbl = UI:CreateLabel(parent,
		"Pfad-Farben: |cff4ade80■ Draußen|r  |cff22d3ee■ Schwimmen|r  |cfff97316■ Drinnen|r  |cfffacc15■ Hoch|r  |cfff472b6■ Runter/Klippe|r  |cfff87171■ Deathskip|r",
		0.76, 0.84, 0.92, "GameFontHighlightSmall")
	legendLbl:SetPoint("TOPLEFT", parent, "TOPLEFT", padX + 2, curY)
	legendLbl:SetWidth(math.max(220, contentW - 4))
	if legendLbl.SetJustifyH then legendLbl:SetJustifyH("LEFT") end
	local legendH = (contentW < 540) and 30 or 18
	curY = curY - legendH - 4

	local scrollH = math.max(170, math.floor(availH - math.abs(curY) - 8))
	local scroll = UI:CreateScrollFrame(parent, "PluribusNavListScroll", contentW, scrollH)
	scroll:SetPoint("TOPLEFT", parent, "TOPLEFT", padX, curY)

	local y = -2
	local rowW = math.max(240, contentW - 26)

	if self.selectedCat == "Route" then
		-- Active Guide Journey Banner (links 1-60 Leveling Guides & Wayfinder Guides directly into Navigation!)
		local hc = _G.PluribusHiveCompute
		local hf = _G.PluribusHiveForever
		local hcSum = hc and hc.GetActiveGuideSummary and hc:GetActiveGuideSummary() or nil
		local hfGuide = hf and hf.activeGuide or nil

		if hcSum and hcSum.active and hcSum.currentStep then
			local jCard = UI:CreateCard(scroll.content, rowW, 46)
			jCard:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)
			local cur = hcSum.currentStep
			local jTitle = UI:CreateLabel(jCard, string.format("|cff38bdf8Aktive Reise (%d/%d):|r |cffffffff%s|r", hcSum.currentIdx, hcSum.totalSteps, tostring(hcSum.title or "1-60 Guide")), 1, 1, 1, "GameFontHighlightSmall")
			jTitle:SetPoint("TOPLEFT", jCard, "TOPLEFT", 8, -6)
			ClampSingleLineLabel(jTitle, rowW - 196)
			local jSub = UI:CreateLabel(jCard, string.format("|cff4ade80>|r %s  ·  %s", tostring(cur.t or ""), tostring(cur.z or "")), 0.80, 0.88, 0.96, "GameFontHighlightSmall")
			jSub:SetPoint("TOPLEFT", jCard, "TOPLEFT", 8, -24)
			ClampSingleLineLabel(jSub, rowW - 196)

			local stopJBtn = UI:CreateButton(jCard, "Stopp", 52, 22, function()
				if hc and hc.StopGuideRoute then hc:StopGuideRoute() end
				if onRefresh then onRefresh() end
			end)
			stopJBtn:SetPoint("RIGHT", jCard, "RIGHT", -6, 0)

			local doneJBtn = UI:CreateButton(jCard, "Erledigt -> Weiter", 122, 22, function()
				if hc and hc.CompleteCurrentGuideStep then hc:CompleteCurrentGuideStep() end
				if onRefresh then onRefresh() end
			end, true)
			doneJBtn:SetPoint("RIGHT", stopJBtn, "LEFT", -4, 0)
			y = y - 50
		elseif hfGuide and hfGuide.steps and #hfGuide.steps > 0 then
			local jCard = UI:CreateCard(scroll.content, rowW, 46)
			jCard:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)
			local curIdx = math.max(1, math.min(#hfGuide.steps, tonumber(hfGuide.currentIdx) or 1))
			local cur = hfGuide.steps[curIdx]
			local jTitle = UI:CreateLabel(jCard, string.format("|cff38bdf8Aktive Reise (%d/%d):|r |cffffffff%s|r", curIdx, #hfGuide.steps, tostring(hfGuide.title or "Guide")), 1, 1, 1, "GameFontHighlightSmall")
			jTitle:SetPoint("TOPLEFT", jCard, "TOPLEFT", 8, -6)
			ClampSingleLineLabel(jTitle, rowW - 196)
			local jSub = UI:CreateLabel(jCard, string.format("|cff4ade80>|r %s%s", tostring(cur and cur.title or ""), (cur and cur.zone) and ("  ·  " .. tostring(cur.zone)) or ""), 0.80, 0.88, 0.96, "GameFontHighlightSmall")
			jSub:SetPoint("TOPLEFT", jCard, "TOPLEFT", 8, -24)
			ClampSingleLineLabel(jSub, rowW - 196)

			local stopJBtn = UI:CreateButton(jCard, "Stopp", 52, 22, function()
				if hf and hf.ClearActiveGuide then hf:ClearActiveGuide() end
				if onRefresh then onRefresh() end
			end)
			stopJBtn:SetPoint("RIGHT", jCard, "RIGHT", -6, 0)

			local doneJBtn = UI:CreateButton(jCard, "Erledigt -> Weiter", 122, 22, function()
				if hf and hf.CompleteCurrentActiveGuideStep then
					hf:CompleteCurrentActiveGuideStep()
				elseif hf and hf.AdvanceActiveGuide then
					hf:AdvanceActiveGuide(1)
				end
				if onRefresh then onRefresh() end
			end, true)
			doneJBtn:SetPoint("RIGHT", stopJBtn, "LEFT", -4, 0)
			y = y - 50
		elseif hc and (hc.SetAsCurrentJourney or hc.StartGuideRoute) then
			local jCard = UI:CreateCard(scroll.content, rowW, 34)
			jCard:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)
			local jLbl = UI:CreateLabel(jCard, "|cff94a3b8Keine aktive Guide-Reise — automatische Schritt-für-Schritt-Navigation starten:|r", 0.78, 0.86, 0.94, "GameFontHighlightSmall")
			jLbl:SetPoint("LEFT", jCard, "LEFT", 8, 0)
			ClampSingleLineLabel(jLbl, rowW - 188)
			local startJBtn = UI:CreateButton(jCard, "1-60 Guide als Reise starten", 172, 22, function()
				if hc.SetAsCurrentJourney then
					hc:SetAsCurrentJourney()
				else
					hc:StartGuideRoute()
				end
				if onRefresh then onRefresh() end
			end, true)
			startJBtn:SetPoint("RIGHT", jCard, "RIGHT", -6, 0)
			y = y - 38
		end

		local drDB = (dynRoute and dynRoute.GetDB) and dynRoute:GetDB() or { autoSync = true, includeQuests = false, includeTodos = false }
		local barBtns = {
			{ label = L("NAV_ROUTE_ADD_BOTH"), w = 132, primary = true, fn = function()
				if dynRoute then dynRoute:EnableSources(true, true, true) end
				if onRefresh then onRefresh() end
			end },
			{ label = L("NAV_ROUTE_ADD_QUESTS"), w = 78, primary = drDB.includeQuests == true, fn = function()
				if dynRoute then dynRoute:EnableSources(true, nil, true) end
				if onRefresh then onRefresh() end
			end },
			{ label = L("NAV_ROUTE_ADD_TODOS"), w = 78, primary = drDB.includeTodos == true, fn = function()
				if dynRoute then dynRoute:EnableSources(nil, true, true) end
				if onRefresh then onRefresh() end
			end },
			{ label = drDB.autoSync and L("NAV_ROUTE_AUTO_ON") or L("NAV_ROUTE_AUTO_OFF"), w = 114, primary = drDB.autoSync == true, fn = function()
				if dynRoute then dynRoute:SetAutoSync(not drDB.autoSync) end
				if onRefresh then onRefresh() end
			end },
			{ label = L("NAV_ROUTE_CLEAR"), w = 66, primary = false, fn = function()
				if dynRoute then dynRoute:ClearRoute() end
				if onRefresh then onRefresh() end
			end },
		}
		local bx, by = 0, y
		for _, bd in ipairs(barBtns) do
			if bx > 0 and (bx + bd.w) > rowW then
				bx = 0
				by = by - 26
			end
			local btn = UI:CreateButton(scroll.content, bd.label, bd.w, 22, bd.fn, bd.primary)
			btn:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", bx, by)
			bx = bx + bd.w + 5
		end
		y = by - 28

		local activeStop = (dynRoute and dynRoute.GetActiveStop) and dynRoute:GetActiveStop() or nil
		local activeId = activeStop and activeStop.id or nil

		if #dynActive > 0 then
			for idx, stop in ipairs(dynActive) do
				local isCur = (stop.id == activeId)
				local sRef = stop
				local row = UI:CreateListRow(scroll.content, rowW, 40, idx, function()
					if dynRoute then dynRoute:FocusStop(sRef.id) end
					if onRefresh then onRefresh() end
				end)
				row:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)

				local iconPath = (stop.kind == "todo") and "Interface\\Icons\\INV_Misc_Bag_08"
					or (stop.isTurnIn and "Interface\\GossipFrame\\ActiveQuestIcon" or "Interface\\GossipFrame\\AvailableQuestIcon")
				local br, bg, bb = 0.98, 0.78, 0.24
				if stop.kind == "todo" then
					br, bg, bb = 0.22, 0.74, 0.97
				elseif stop.isTurnIn then
					br, bg, bb = 0.29, 0.87, 0.50
				end
				local badge = UI:CreateIconBadge(row, iconPath, 26, br, bg, bb)
				badge:SetPoint("LEFT", row, "LEFT", 6, 0)

				local textW = math.max(80, rowW - 190)
				local kindTag = (stop.kind == "todo") and "|cff38bdf8[To-Do]|r"
					or (stop.isTurnIn and "|cff4ade80[Abgabe]|r" or "|cfffbbf24[Quest]|r")
				local curMark = isCur and "|cff4ade80> |r" or ""
				local l1 = UI:CreateLabel(row, string.format("%s|cff94a3b8#%d|r %s |cffffffff%s|r", curMark, idx, kindTag, tostring(stop.title or "Stopp")))
				l1:SetPoint("TOPLEFT", row, "TOPLEFT", 40, -5)
				ClampSingleLineLabel(l1, textW)

				local detStr = (stop.detail and stop.detail ~= "") and (tostring(stop.detail) .. "  ·  ") or ""
				local l2 = UI:CreateLabel(row, string.format("%s%s (|cfffbbf24%.1f, %.1f|r)", detStr, tostring(stop.zone or "Azeroth"), tonumber(stop.x) or 50, tonumber(stop.y) or 50), 0.72, 0.82, 0.92, "GameFontHighlightSmall")
				l2:SetPoint("TOPLEFT", row, "TOPLEFT", 40, -22)
				ClampSingleLineLabel(l2, textW)

				local skipBtn = UI:CreateButton(row, L("NAV_ROUTE_SKIP"), 62, 22, function()
					if dynRoute then dynRoute:SkipStop(sRef.id) end
					if onRefresh then onRefresh() end
				end)
				skipBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)

				local navBtn = UI:CreateButton(row, L("TODO_NAV_ROUTE"), 68, 22, function()
					if dynRoute then dynRoute:FocusStop(sRef.id) end
					if onRefresh then onRefresh() end
				end, isCur)
				navBtn:SetPoint("RIGHT", skipBtn, "LEFT", -5, 0)
				y = y - 42
			end
		elseif #dynSkipped == 0 then
			local em = UI:CreateBannerCard(scroll.content, rowW, 56, "Interface\\Icons\\INV_Misc_Map_01",
				"|cff38bdf8" .. L("NAV_CAT_ROUTE") .. "|r",
				L("NAV_ROUTE_EMPTY"),
				0.22, 0.74, 0.97)
			em:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)
			y = y - 62
		end

		if #dynSkipped > 0 then
			y = y - 6
			local skHdr = CreateFrame("Frame", nil, scroll.content)
			skHdr:SetSize(rowW, 24)
			skHdr:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)
			local skLbl = UI:CreateLabel(skHdr, "|cfffbbf24" .. L("NAV_ROUTE_SKIPPED_HDR", #dynSkipped) .. "|r", 0.98, 0.78, 0.24, "GameFontNormalSmall")
			skLbl:SetPoint("LEFT", skHdr, "LEFT", 4, 0)
			ClampSingleLineLabel(skLbl, rowW - 138)
			local restAllBtn = UI:CreateButton(skHdr, L("NAV_ROUTE_RESTORE_ALL"), 126, 20, function()
				if dynRoute then dynRoute:RestoreAllSkipped() end
				if onRefresh then onRefresh() end
			end)
			restAllBtn:SetPoint("RIGHT", skHdr, "RIGHT", 0, 0)
			y = y - 26

			for idx, stop in ipairs(dynSkipped) do
				local sRef = stop
				local row = UI:CreateListRow(scroll.content, rowW, 34, idx, function()
					if dynRoute then dynRoute:RestoreStop(sRef.id) end
					if onRefresh then onRefresh() end
				end)
				row:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)

				local kindTag = (stop.kind == "todo") and "|cff64748b[To-Do]|r" or "|cff64748b[Quest]|r"
				local l1 = UI:CreateLabel(row, string.format("%s |cff94a3b8%s|r  |cff64748b(%s %.1f, %.1f)|r", kindTag, tostring(stop.title), tostring(stop.zone or ""), tonumber(stop.x) or 50, tonumber(stop.y) or 50))
				l1:SetPoint("LEFT", row, "LEFT", 8, 0)
				ClampSingleLineLabel(l1, rowW - 92)

				local restBtn = UI:CreateButton(row, L("NAV_ROUTE_RESTORE"), 72, 22, function()
					if dynRoute then dynRoute:RestoreStop(sRef.id) end
					if onRefresh then onRefresh() end
				end, true)
				restBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)
				y = y - 36
			end
		end
	elseif self.selectedCat == "Pins" then
		if #pins > 0 then
			local delAll = UI:CreateButton(scroll.content, L("NAV_CLEAR_ALL_PINS"), 126, 22, function()
				PluribusNavigationUI:ClearAllPins()
				if onRefresh then onRefresh() end
			end)
			delAll:SetPoint("TOPRIGHT", scroll.content, "TOPRIGHT", -2, y)
			local hintL = UI:CreateLabel(scroll.content, "|cff94a3b8" .. L("NAV_PINS_HINT") .. "|r", 0.75, 0.85, 0.95, "GameFontHighlightSmall")
			hintL:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 4, y - 4)
			ClampSingleLineLabel(hintL, rowW - 138)
			y = y - 28

			for idx, pin in ipairs(pins) do
				local row = UI:CreateListRow(scroll.content, rowW, 40, idx, function()
					PluribusNavigationUI:SetWaypoint(pin.name, pin.zone, pin.x, pin.y, pin.mapID)
					if onRefresh then onRefresh() end
				end)
				row:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)

				local badge = UI:CreateIconBadge(row, "Interface\\Icons\\INV_Misc_Map_01", 26, 0.22, 0.74, 0.97)
				badge:SetPoint("LEFT", row, "LEFT", 6, 0)

				local textW = math.max(80, rowW - 166)
				local l1 = UI:CreateLabel(row, "|cffffffff" .. tostring(pin.name) .. "|r")
				l1:SetPoint("TOPLEFT", row, "TOPLEFT", 40, -5)
				ClampSingleLineLabel(l1, textW)
				local l2 = UI:CreateLabel(row, string.format("%s  ·  |cfffbbf24%.1f, %.1f|r", tostring(pin.zone), tonumber(pin.x) or 50, tonumber(pin.y) or 50), 0.72, 0.82, 0.92, "GameFontHighlightSmall")
				l2:SetPoint("TOPLEFT", row, "TOPLEFT", 40, -22)
				ClampSingleLineLabel(l2, textW)

				local delBtn = UI:CreateButton(row, "X", 24, 22, function()
					PluribusNavigationUI:DeletePin(pin.id)
					if onRefresh then onRefresh() end
				end)
				delBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)

				local goBtn = UI:CreateButton(row, L("TODO_NAV_ROUTE"), 82, 22, function()
					PluribusNavigationUI:SetWaypoint(pin.name, pin.zone, pin.x, pin.y, pin.mapID)
					if onRefresh then onRefresh() end
				end, true)
				goBtn:SetPoint("RIGHT", delBtn, "LEFT", -6, 0)
				y = y - 42
			end
		else
			local em = UI:CreateBannerCard(scroll.content, rowW, 56, "Interface\\Icons\\INV_Misc_Map_01",
				"|cff38bdf8" .. L("NAV_CAT_PINS") .. "|r",
				L("NAV_PINS_HINT"),
				0.22, 0.74, 0.97)
			em:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)
			y = y - 62
		end
	elseif self.selectedCat == "Transit" then
		local gtEnabled = (cfg.navUseGuildTransit ~= false)
		local toggleBtn = UI:CreateButton(scroll.content, gtEnabled and "Routing: ON" or "Routing: OFF", 104, 22, function()
			if _G.PluribusHive and _G.PluribusHive.SetConfig then
				_G.PluribusHive:SetConfig("navUseGuildTransit", not gtEnabled)
			end
			if onRefresh then onRefresh() end
		end, gtEnabled)
		toggleBtn:SetPoint("TOPRIGHT", scroll.content, "TOPRIGHT", -2, y)

		local headerDesc = L("NAV_GUILD_TRANSIT_DESC")
		if (gtProviders.skippedInstanced or 0) > 0 then
			headerDesc = headerDesc .. " · |cfffbbf24" .. L("NAV_TRANSIT_INSTANCED", gtProviders.skippedInstanced) .. "|r"
		end
		local tHint = UI:CreateLabel(scroll.content, "|cff94a3b8" .. headerDesc .. "|r", 0.75, 0.85, 0.95, "GameFontHighlightSmall")
		tHint:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 4, y - 3)
		tHint:SetWidth(math.max(120, rowW - 118))
		y = y - 34

		local rIdx = 0
		for _, m in ipairs(gtProviders.mages or {}) do
			rIdx = rIdx + 1
			local portalNames = {}
			for _, p in ipairs(m.portals or {}) do
				table.insert(portalNames, p.destLabel)
			end
			local pList = table.concat(portalNames, ", ")
			local row = UI:CreateListRow(scroll.content, rowW, 40, rIdx, function()
				PluribusNavigationUI:SetWaypoint(m.name .. " (Mage)", m.zone, m.x, m.y)
				if onRefresh then onRefresh() end
			end)
			row:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)

			local cIcon = UI:CreateClassIcon(row, "MAGE", 26)
			cIcon:SetPoint("LEFT", row, "LEFT", 6, 0)

			local textW = math.max(80, rowW - 204)
			local l1 = UI:CreateLabel(row, string.format("|cff69ccf0%s|r  |cff60a5fa[%s]|r  |cff94a3b8Lv%d · %s|r", m.name, L("NAV_LEG_PORTAL"), m.level or 60, m.zone or "Azeroth"))
			l1:SetPoint("TOPLEFT", row, "TOPLEFT", 40, -5)
			ClampSingleLineLabel(l1, textW)
			local l2 = UI:CreateLabel(row, string.format("Portals: |cffffffff%s|r  ·  ~%ds%s", pList, m.estimatedCostSec or 45, m.hasLiveGPS and " (Hive GPS)" or ""), 0.72, 0.82, 0.92, "GameFontHighlightSmall")
			l2:SetPoint("TOPLEFT", row, "TOPLEFT", 40, -22)
			ClampSingleLineLabel(l2, textW)

			local wBtn = UI:CreateButton(row, L("NAV_ASK_WHISPER"), 72, 22, function()
				if _G.PluribusHiveGuildTransit and _G.PluribusHiveGuildTransit.OpenWhisperPrompt then
					_G.PluribusHiveGuildTransit:OpenWhisperPrompt(m.name, "portal", portalNames[1] or "Capital")
				end
			end, true)
			wBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)

			local navBtn = UI:CreateButton(row, L("TODO_NAV_ROUTE"), 74, 22, function()
				PluribusNavigationUI:SetWaypoint(m.name .. " (Mage)", m.zone, m.x, m.y)
				if onRefresh then onRefresh() end
			end)
			navBtn:SetPoint("RIGHT", wBtn, "LEFT", -6, 0)
			y = y - 42
		end

		for _, wl in ipairs(gtProviders.warlocks or {}) do
			rIdx = rIdx + 1
			local row = UI:CreateListRow(scroll.content, rowW, 40, rIdx, function()
				PluribusNavigationUI:SetWaypoint(wl.name .. " (Summon)", wl.zone, wl.x, wl.y)
				if onRefresh then onRefresh() end
			end)
			row:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)

			local cIcon = UI:CreateClassIcon(row, "WARLOCK", 26)
			cIcon:SetPoint("LEFT", row, "LEFT", 6, 0)

			local textW = math.max(80, rowW - 204)
			local l1 = UI:CreateLabel(row, string.format("|cff9482c9%s|r  |cffc084fc[%s]|r  |cff94a3b8Lv%d · %s|r", wl.name, L("NAV_LEG_SUMMON"), wl.level or 60, wl.zone or "Azeroth"))
			l1:SetPoint("TOPLEFT", row, "TOPLEFT", 40, -5)
			ClampSingleLineLabel(l1, textW)
			local l2 = UI:CreateLabel(row, string.format("~%ds (incl. +%ds 2-helper buffer · %d guild in zone)%s", wl.estimatedCostSec or 155, wl.helperPenaltySec or 95, wl.nearbyHelpers or 0, wl.hasLiveGPS and " · GPS" or ""), 0.72, 0.82, 0.92, "GameFontHighlightSmall")
			l2:SetPoint("TOPLEFT", row, "TOPLEFT", 40, -22)
			ClampSingleLineLabel(l2, textW)

			local wBtn = UI:CreateButton(row, L("NAV_ASK_WHISPER"), 72, 22, function()
				if _G.PluribusHiveGuildTransit and _G.PluribusHiveGuildTransit.OpenWhisperPrompt then
					_G.PluribusHiveGuildTransit:OpenWhisperPrompt(wl.name, "summon", wl.zone)
				end
			end, true)
			wBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)

			local navBtn = UI:CreateButton(row, L("TODO_NAV_ROUTE"), 74, 22, function()
				PluribusNavigationUI:SetWaypoint(wl.name .. " (Summon)", wl.zone, wl.x, wl.y)
				if onRefresh then onRefresh() end
			end)
			navBtn:SetPoint("RIGHT", wBtn, "LEFT", -6, 0)
			y = y - 42
		end

		if rIdx == 0 then
			local em = UI:CreateBannerCard(scroll.content, rowW, 56, "Interface\\Icons\\Spell_Arcane_PortalStormWind",
				"|cff60a5fa" .. L("NAV_CAT_TRANSIT") .. "|r",
				L("NAV_TRANSIT_EMPTY"),
				0.38, 0.72, 1.00)
			em:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)
			y = y - 62
		end
	elseif self.selectedCat == "Guild" then
		local members = (_G.PluribusHive and _G.PluribusHive:GetOnlineMembers()) or {}
		local idx = 0
		for _, m in ipairs(members) do
			if not m.isSelf then
				idx = idx + 1
				local row = UI:CreateListRow(scroll.content, rowW, 34, idx, function()
					PluribusNavigationUI:SetWaypoint(m.name .. " (Guild)", m.zone or "Azeroth", (m.x or 0.5) * 100, (m.y or 0.5) * 100, m.mapID)
					if onRefresh then onRefresh() end
				end)
				row:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)

				local cIcon = UI:CreateClassIcon(row, m.class, 24)
				cIcon:SetPoint("LEFT", row, "LEFT", 6, 0)

				local _, _, _, hex = UI:GetClassColor(m.class)
				local l1 = UI:CreateLabel(row, string.format("%s%s|r  |cff94a3b8Lv%d · %s|r", hex, m.name, m.level or 60, m.zone or "Azeroth"))
				l1:SetPoint("LEFT", row, "LEFT", 38, 0)
				ClampSingleLineLabel(l1, rowW - 140)

				local goBtn = UI:CreateButton(row, L("TODO_NAV_ROUTE"), 86, 22, function()
					PluribusNavigationUI:SetWaypoint(m.name .. " (Guild)", m.zone or "Azeroth", (m.x or 0.5) * 100, (m.y or 0.5) * 100, m.mapID)
					if onRefresh then onRefresh() end
				end, true)
				goBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)
				y = y - 36
			end
		end
		if idx == 0 then
			local em = UI:CreateLabel(scroll.content, "No online guildmates with GPS pings right now.", 0.68, 0.78, 0.88)
			em:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 6, -8)
		end
	else
		local list = self.DESTINATIONS[self.selectedCat] or self.DESTINATIONS.Raids
		for idx, wp in ipairs(list) do
			local row = UI:CreateListRow(scroll.content, rowW, 40, idx, function()
				PluribusNavigationUI:SetWaypoint(wp.name, wp.zone, wp.x, wp.y)
				if onRefresh then onRefresh() end
			end)
			row:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 0, y)

			local badge = UI:CreateIconBadge(row, wp.icon or "Interface\\Icons\\INV_Misc_Map_01", 26, 0.22, 0.74, 0.97)
			badge:SetPoint("LEFT", row, "LEFT", 6, 0)

			local textW = math.max(80, rowW - 144)
			local l1 = UI:CreateLabel(row, "|cffffffff" .. tostring(wp.name) .. "|r")
			l1:SetPoint("TOPLEFT", row, "TOPLEFT", 40, -5)
			ClampSingleLineLabel(l1, textW)
			local l2 = UI:CreateLabel(row, string.format("%s  ·  |cfffbbf24%.1f, %.1f|r", tostring(wp.zone), tonumber(wp.x) or 50, tonumber(wp.y) or 50), 0.72, 0.82, 0.92, "GameFontHighlightSmall")
			l2:SetPoint("TOPLEFT", row, "TOPLEFT", 40, -22)
			ClampSingleLineLabel(l2, textW)

			local goBtn = UI:CreateButton(row, L("TODO_NAV_ROUTE"), 86, 22, function()
				PluribusNavigationUI:SetWaypoint(wp.name, wp.zone, wp.x, wp.y)
				if onRefresh then onRefresh() end
			end, true)
			goBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)
			y = y - 42
		end
	end
	scroll.content:SetHeight(math.max(180, math.abs(y) + 12))
end

function PluribusNavigationUI:Toggle()
	if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
		_G.PluribusMainFrame:OpenToTab("Navigation")
		return
	end
	if not self.mainWindow then self:CreateMainWindow() end
	self.mainWindow:SetShown(not self.mainWindow:IsShown())
	if self.mainWindow:IsShown() then self:Refresh() end
end

function PluribusNavigationUI:CreateMainWindow()
	local frame = PluribusUIFramework:CreateFrame("PluribusNavigationMainWindow", UIParent, 660, 460, "Pluribus Navigation", "Smart Pathfinder & Map Pins")
	frame:SetPoint("CENTER")
	frame.body = CreateFrame("Frame", nil, frame)
	frame.body:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -40)
	frame.body:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
	self.mainWindow = frame
	self:Refresh()
end

function PluribusNavigationUI:Refresh()
	if not self.mainWindow then return end
	PluribusUIFramework:ClearContainer(self.mainWindow.body)
	self:RenderEmbedded(self.mainWindow.body, 636, 412, function() PluribusNavigationUI:Refresh() end)
end

function PluribusNavigationUI:Initialize()
	self:AttachToWorldMap()
	self:EnsureMinimapRouteLayer()
	self:EnsureWorldPathOverlay()
	if _G.PluribusMessaging and _G.PluribusMessaging.Subscribe then
		_G.PluribusMessaging:Subscribe("HIVE_ROUTE_CHANGED", function()
			PluribusNavigationUI:RefreshWorldMapRoutePath()
			PluribusNavigationUI:UpdateMinimapRoutePath()
			PluribusNavigationUI:UpdateWorldPathOverlay()
		end)
		_G.PluribusMessaging:Subscribe("HIVE_DYNAMIC_ROUTE_CHANGED", function()
			PluribusNavigationUI:RefreshWorldMapRoutePath()
			if PluribusNavigationUI.mainWindow and PluribusNavigationUI.mainWindow:IsShown() then
				PluribusNavigationUI:Refresh()
			end
		end)
	end
	local f = CreateFrame("Frame")
	pcall(f.RegisterEvent, f, "PLAYER_ENTERING_WORLD")
	pcall(f.RegisterEvent, f, "WORLD_MAP_UPDATE")
	pcall(f.RegisterEvent, f, "ZONE_CHANGED_NEW_AREA")
	f:SetScript("OnEvent", function(_, ev)
		if ev == "PLAYER_ENTERING_WORLD" then
			PluribusNavigationUI:AttachToWorldMap()
			PluribusNavigationUI:EnsureMinimapRouteLayer()
			PluribusNavigationUI:EnsureWorldPathOverlay()
		elseif ev == "WORLD_MAP_UPDATE" or ev == "ZONE_CHANGED_NEW_AREA" then
			PluribusNavigationUI:RefreshWorldMapPins()
			PluribusNavigationUI:UpdateMinimapRoutePath()
			PluribusNavigationUI:UpdateWorldPathOverlay()
		end
	end)
	if PluribusUtils and PluribusUtils.Info then
		PluribusUtils:Info("Smart Pathfinder, Frameless Compass, 3D Ground Path & Minimap Overlay initialized (/nav, /way)", "Navigation")
	end
end

return PluribusNavigationUI
