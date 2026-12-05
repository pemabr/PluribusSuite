-- ============================================================================
-- PluribusHiveCompute :: Offline Pre-Computed WoW-Pro 1-60 Leveling,
-- Profession 1-300, Recipe, Schlafsack, Checkpoint & AH-Boost Guide Viewer
-- + Live DataDump & Cross-Client Sync Panel (ZERO In-Game Compute Cluster!)
-- ============================================================================
-- All 1-60 routes, walking distances, drop-chance kill expectations,
-- professions 1-300 (Primary + Cooking/Fishing/First Aid + Quest/Vendor Recipes),
-- Schlafsack quest/usage, Checkpoints & AH-shortcuts are pre-compiled offline
-- by tools/fetch_wowhead_db.py (--guides-only) into WoW-Pro compatible format.
-- ============================================================================

PluribusHiveCompute = {
	initialized = false,
	subView = "guide", -- guide | wowpro | datadump
	selectedStart = nil,
	selectedClass = nil,
	selectedProf1 = nil,
	selectedProf2 = nil,
	includeSecondary = true,
	includeSleepingBag = true,
	includeAH = true,
	includeAttunements = true,
	activeCheckpoint = 1,
	customWoWProSteps = nil,
	lastRenderParent = nil,
}
_G.PluribusHiveCompute = PluribusHiveCompute

-- ============================================================================
-- PERSISTENT STORAGE & LIGHTWEIGHT FARM ROUTE HELPERS (COMPATIBILITY API)
-- ============================================================================
function PluribusHiveCompute:GetComputeDB()
	local db = PluribusHive and PluribusHive.GetDB and PluribusHive:GetDB() or (_G.PluribusCoreDB or {})
	db.compute = db.compute or {
		telemetry = {},
		guidePrefs = {},
		completedSteps = {},
		savedCheckpoint = 1,
	}
	db.compute.telemetry = db.compute.telemetry or {}
	db.compute.guidePrefs = db.compute.guidePrefs or {}
	db.compute.completedSteps = db.compute.completedSteps or {}
	return db.compute
end

function PluribusHiveCompute:GetItemValueCopper(itemID)
	if _G.PluribusHiveAuction and _G.PluribusHiveAuction.GetPrice then
		local p = _G.PluribusHiveAuction:GetPrice(itemID)
		if p and ((p.copper and p.copper > 0) or (p.buyout and p.buyout > 0)) then
			return p.copper or p.buyout
		end
	end
	local db = PluribusHive and PluribusHive.GetDB and PluribusHive:GetDB() or {}
	local pr = db.prices and db.prices[itemID]
	if pr and ((pr.copper and pr.copper > 0) or (pr.buyout and pr.buyout > 0)) then
		return pr.copper or pr.buyout
	end
	local FALLBACK = {
		[13468] = 650000, [12363] = 550000, [12811] = 350000, [15417] = 180000,
		[7080] = 160000,  [7082] = 180000,  [7076] = 85000,   [13466] = 28000,
		[13463] = 18000,  [13465] = 22000,  [13464] = 12000,  [8846] = 14000,
		[10620] = 9500,   [12365] = 4500,   [8170] = 6500,    [14047] = 3200,
		[14256] = 26000,  [13422] = 18000,  [7067] = 35000,   [7068] = 42000,
		[3858] = 5500,    [7912] = 4200,    [4338] = 2100,    [4304] = 3600,
		[3818] = 7500,    [3821] = 6200,    [3355] = 4800,    [2772] = 3200,
	}
	return FALLBACK[itemID] or 4500
end

local ITEM_FARM_ROUTES = {
	[765]   = { zone = "Elwynn Forest",       x = 48.0, y = 52.0, source = "Silberblatt",                  yieldHr = 40 },
	[2447]  = { zone = "Elwynn Forest",       x = 42.5, y = 64.0, source = "Friedensblume",                yieldHr = 45 },
	[2449]  = { zone = "The Barrens",         x = 46.2, y = 38.4, source = "Erdwurzel",                    yieldHr = 28 },
	[785]   = { zone = "Loch Modan",          x = 44.0, y = 56.0, source = "Maguskönigskraut",             yieldHr = 30 },
	[2450]  = { zone = "Hillsbrad Foothills", x = 52.0, y = 44.0, source = "Wilddornrose",                 yieldHr = 32 },
	[2453]  = { zone = "Redridge Mountains",  x = 34.0, y = 48.0, source = "Beulengras",                   yieldHr = 28 },
	[3355]  = { zone = "Stranglethorn Vale",  x = 35.0, y = 26.0, source = "Wildstahlblume",               yieldHr = 24 },
	[3356]  = { zone = "Swamp of Sorrows",    x = 46.0, y = 48.0, source = "Königsblut",                   yieldHr = 30 },
	[3357]  = { zone = "Swamp of Sorrows",    x = 62.0, y = 38.0, source = "Lebenswurz",                   yieldHr = 26 },
	[3818]  = { zone = "Swamp of Sorrows",    x = 54.0, y = 52.0, source = "Blassblatt",                   yieldHr = 24 },
	[3820]  = { zone = "Stranglethorn Vale",  x = 26.0, y = 44.0, source = "Würgetang (Küste)",            yieldHr = 34 },
	[3821]  = { zone = "Arathi Highlands",    x = 46.0, y = 58.0, source = "Golddorn",                     yieldHr = 26 },
	[8831]  = { zone = "The Hinterlands",     x = 52.0, y = 46.0, source = "Lila Lotus",                   yieldHr = 18 },
	[8838]  = { zone = "Feralas",             x = 56.0, y = 54.0, source = "Sonnengras",                   yieldHr = 28 },
	[8846]  = { zone = "Felwood",             x = 42.4, y = 44.2, source = "Gromsblut",                    yieldHr = 22 },
	[13463] = { zone = "Azshara",             x = 54.6, y = 50.8, source = "Traumblatt",                   yieldHr = 24 },
	[13464] = { zone = "Azshara",             x = 46.0, y = 56.0, source = "Goldener Sansam",              yieldHr = 26 },
	[13465] = { zone = "Winterspring",        x = 56.0, y = 44.0, source = "Bergsilbersalbei",             yieldHr = 20 },
	[13466] = { zone = "Eastern Plaguelands", x = 58.2, y = 36.4, source = "Pestblüte",                    yieldHr = 20 },
	[13467] = { zone = "Winterspring",        x = 64.0, y = 52.0, source = "Eiskappe",                     yieldHr = 22 },
	[13468] = { zone = "Eastern Plaguelands", x = 58.2, y = 36.4, source = "Schwarzer Lotus",              yieldHr = 1 },
	[2770]  = { zone = "Durotar",             x = 48.0, y = 36.0, source = "Kupferader",                   yieldHr = 48 },
	[2840]  = { zone = "Elwynn Forest",       x = 62.0, y = 50.0, source = "Kupferader -> Barren",         yieldHr = 48 },
	[2771]  = { zone = "Redridge Mountains",  x = 42.0, y = 36.0, source = "Zinnader",                     yieldHr = 38 },
	[2772]  = { zone = "Arathi Highlands",    x = 56.0, y = 62.4, source = "Eisenvorkommen",               yieldHr = 36 },
	[3858]  = { zone = "Badlands",            x = 52.4, y = 36.0, source = "Mithrilvorkommen",             yieldHr = 40 },
	[10620] = { zone = "Un'Goro Crater",      x = 64.2, y = 38.5, source = "Reiches Thoriumvorkommen",     yieldHr = 38 },
	[12363] = { zone = "Eastern Plaguelands", x = 46.8, y = 29.4, source = "Arkankristall (Thorium)",      yieldHr = 2 },
	[2589]  = { zone = "Westfall",            x = 46.0, y = 66.0, source = "Defias (Leinenstoff)",         yieldHr = 70 },
	[2592]  = { zone = "Hillsbrad Foothills", x = 62.0, y = 32.0, source = "Syndikat (Wollstoff)",         yieldHr = 60 },
	[4306]  = { zone = "Tirisfal Glades",     x = 85.3, y = 32.2, source = "Kloster (Seidenstoff)",        yieldHr = 75 },
	[4338]  = { zone = "Tanaris",             x = 68.4, y = 41.2, source = "Südmeerpiraten (Magiestoff)",  yieldHr = 64 },
	[14047] = { zone = "Western Plaguelands", x = 46.0, y = 17.8, source = "Herdweiler (Runenstoff)",      yieldHr = 60 },
	[15417] = { zone = "Un'Goro Crater",      x = 50.4, y = 62.0, source = "Teufelssaurierleder",          yieldHr = 5 },
	[7080]  = { zone = "Felwood",             x = 40.5, y = 19.6, source = "Essenz des Wassers",           yieldHr = 6 },
	[12811] = { zone = "Eastern Plaguelands", x = 31.3, y = 15.7, source = "Stratholme (Kugel der Rechtsch.)", yieldHr = 2 },
	[13422] = { zone = "Azshara",             x = 68.5, y = 62.2, source = "Steinschuppenaal",             yieldHr = 28 },
}

function PluribusHiveCompute:GetFarmRouteForItem(itemID)
	itemID = tonumber(itemID)
	local direct = itemID and ITEM_FARM_ROUTES[itemID]
	if direct then
		local goldHr = math.floor(self:GetItemValueCopper(itemID) * (direct.yieldHr or 10))
		return {
			zone = direct.zone, x = direct.x, y = direct.y, source = direct.source, yieldHr = direct.yieldHr,
			yieldText = string.format("~%d/h · ~%s/h", direct.yieldHr or 10, PluribusUtils and PluribusUtils:FormatGold(goldHr) or ""),
			note = string.format("~%d/h (%s)", direct.yieldHr or 10, direct.source),
		}
	end
	return nil
end

-- ============================================================================
-- WOW-PRO PARSER & SERIALIZER (100% COMPATIBLE WITH WOW-PRO GUIDE SYNTAX)
-- ============================================================================
function PluribusHiveCompute:ParseWoWProGuide(rawText)
	local steps = {}
	if not rawText or rawText == "" then return steps end
	for line in tostring(rawText):gmatch("[^\r\n]+") do
		local trimmed = line:match("^%s*(.-)%s*$")
		if trimmed ~= "" and not trimmed:match("^%-%-") and not trimmed:match("^;") then
			local act, rest = trimmed:match("^([A-Za-z])%s+(.+)$")
			if act and rest then
				local title = rest:match("^(.-)%s*|") or rest
				title = title:match("^%s*(.-)%s*$")
				local qid = tonumber(rest:match("|QID|(%d+)|"))
				local mx, my = rest:match("|M|([%d%.]+),([%d%.]+)|")
				local zone = rest:match("|Z|([^|]+)|") or ""
				local note = rest:match("|N|([^|]+)|") or ""
				local lvl = tonumber(rest:match("|LVL|(%d+)|")) or 1
				local cp = tonumber(rest:match("|CP|(%d+)|"))
				local ah = rest:match("|AH|1|") ~= nil
				local att = rest:match("|ATTUNE|1|") ~= nil
				local useItem = tonumber(rest:match("|U|(%d+)|"))
				local prof = rest:match("|P|([^|]+)|")
				local cls = rest:match("|C|([^|]+)|")
				local fac = rest:match("|F|([^|]+)|")
				local kind = "quest"
				if cp then kind = "checkpoint"
				elseif useItem then kind = "sleepingbag"
				elseif ah then kind = "ah"
				elseif att then kind = "attune"
				elseif cls then kind = "class"
				elseif act == "B" then kind = "recipe"
				elseif act == "L" then kind = "prof"
				elseif act == "K" then kind = "grind"
				elseif act == "R" or act == "F" or act == "f" or act == "H" then kind = "travel"
				end
				table.insert(steps, {
					act = act, k = kind, q = qid, t = title, z = zone,
					x = tonumber(mx) or 50.0, y = tonumber(my) or 50.0,
					lvl = lvl, note = note, cp = cp, item = useItem,
					prof = prof, cls = cls, f = fac,
				})
			end
		end
	end
	return steps
end

function PluribusHiveCompute:ExportStepsToWoWPro(steps, title)
	local out = {
		'-- Pluribus WoW-Pro Guide Export (' .. tostring(title or "1-60") .. ')',
		'WoWPro.Leveling:RegisterGuide("PlurCustom", "' .. tostring(title or "Pluribus 1-60") .. '", "Pluribus", "01", "60", "", "' .. tostring(UnitFactionGroup and UnitFactionGroup("player") or "Alliance") .. '", function()',
		'return [[',
	}
	for _, st in ipairs(steps or {}) do
		local act = st.act or (st.k == "checkpoint" and "N") or (st.k == "sleepingbag" and "U") or ((st.k == "ah" or st.k == "recipe") and "B") or (st.k == "prof" and "L") or (st.q and "A") or "N"
		local tags = {}
		if st.q then table.insert(tags, "|QID|" .. tostring(st.q) .. "|") end
		if st.cp then table.insert(tags, "|CP|" .. tostring(st.cp) .. "|") end
		if st.k == "sleepingbag" then table.insert(tags, "|U|" .. tostring(st.item or 211527) .. "|") end
		if st.k == "ah" then table.insert(tags, "|AH|1|") end
		if st.k == "attune" then table.insert(tags, "|ATTUNE|1|") end
		table.insert(tags, string.format("|M|%.1f,%.1f|", tonumber(st.x) or 50, tonumber(st.y) or 50))
		if st.z and st.z ~= "" then table.insert(tags, "|Z|" .. tostring(st.z) .. "|") end
		if st.lvl then table.insert(tags, "|LVL|" .. tostring(st.lvl) .. "|") end
		local noteParts = {}
		if st.spell and st.spell ~= "" then table.insert(noteParts, "Zauber/Fähigkeit: " .. tostring(st.spell)) end
		if st.unlock and st.unlock ~= "" then table.insert(noteParts, "Freischaltung: " .. tostring(st.unlock)) end
		if st.note and st.note ~= "" then table.insert(noteParts, tostring(st.note)) end
		if #noteParts > 0 then table.insert(tags, "|N|" .. table.concat(noteParts, " · "):gsub("|", "-") .. "|") end
		table.insert(out, act .. " " .. tostring(st.t or "Schritt"):gsub("|", "-") .. " " .. table.concat(tags, " "))
	end
	table.insert(out, ']]')
	table.insert(out, 'end)')
	return table.concat(out, "\n")
end

-- ============================================================================
-- AUTO-DETECTION & GUIDE ASSEMBLY (INSTANT, ZERO CPU!)
-- ============================================================================
local START_KEYS = { "elwynn", "dun_morogh", "teldrassil", "durotar", "mulgore", "tirisfal" }
local START_LABELS = {
	elwynn = "Wald von Elwynn (Mensch)",
	dun_morogh = "Dun Morogh (Zwerg/Gnom)",
	teldrassil = "Teldrassil (Nachtelf)",
	durotar = "Durotar (Orc/Troll)",
	mulgore = "Mulgore (Tauren)",
	tirisfal = "Tirisfal (Untoter)",
}
local CLASS_LIST = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }
local PROF_LIST = { "NONE", "Herbalism", "Mining", "Skinning", "Alchemy", "Blacksmithing", "Enchanting", "Engineering", "Leatherworking", "Tailoring" }
local PROF_DE = {
	NONE = "Kein Beruf", Herbalism = "Kräuterkunde", Mining = "Bergbau", Skinning = "Kürschnerei",
	Alchemy = "Alchimie", Blacksmithing = "Schmiedekunst", Enchanting = "Verzauberkunst",
	Engineering = "Ingenieurskunst", Leatherworking = "Lederverarbeitung", Tailoring = "Schneiderei",
}

local function DetectPlayerDefaults(self)
	if not self.selectedClass then
		local _, cls = UnitClass and UnitClass("player")
		self.selectedClass = cls or "WARRIOR"
	end
	if not self.selectedStart then
		local _, race = UnitRace and UnitRace("player")
		local map = {
			Human = "elwynn", Dwarf = "dun_morogh", Gnome = "dun_morogh", NightElf = "teldrassil",
			Orc = "durotar", Troll = "durotar", Tauren = "mulgore", Scourge = "tirisfal",
		}
		self.selectedStart = map[race or ""] or "elwynn"
	end
	if not self.selectedProf1 or not self.selectedProf2 then
		local found = {}
		local deToEn = {
			["kräuterkunde"] = "Herbalism", ["herbalism"] = "Herbalism",
			["bergbau"] = "Mining", ["mining"] = "Mining",
			["kürschnerei"] = "Skinning", ["skinning"] = "Skinning",
			["alchimie"] = "Alchemy", ["alchemie"] = "Alchemy", ["alchemy"] = "Alchemy",
			["schmiedekunst"] = "Blacksmithing", ["blacksmithing"] = "Blacksmithing",
			["verzauberkunst"] = "Enchanting", ["enchanting"] = "Enchanting",
			["ingenieurskunst"] = "Engineering", ["engineering"] = "Engineering",
			["lederverarbeitung"] = "Leatherworking", ["leatherworking"] = "Leatherworking",
			["schneiderei"] = "Tailoring", ["tailoring"] = "Tailoring",
		}
		if GetNumSkillLines and GetSkillLineInfo then
			for i = 1, GetNumSkillLines() do
				local name, isHeader = GetSkillLineInfo(i)
				if name and not isHeader then
					local en = deToEn[string.lower(name)]
					if en then table.insert(found, en) end
				end
			end
		end
		self.selectedProf1 = self.selectedProf1 or found[1] or "Herbalism"
		self.selectedProf2 = self.selectedProf2 or found[2] or "Alchemy"
	end
	local cdb = self:GetComputeDB()
	if not self._cpInit then
		self._cpInit = true
		local plvl = UnitLevel and UnitLevel("player") or 1
		if cdb.savedCheckpoint then
			self.activeCheckpoint = cdb.savedCheckpoint
		else
			if plvl >= 50 then self.activeCheckpoint = 6
			elseif plvl >= 40 then self.activeCheckpoint = 5
			elseif plvl >= 30 then self.activeCheckpoint = 4
			elseif plvl >= 20 then self.activeCheckpoint = 3
			elseif plvl >= 12 then self.activeCheckpoint = 2
			else self.activeCheckpoint = 1 end
		end
	end
end

function PluribusHiveCompute:GetLevelingGuidesDB()
	if _G.PluribusDB and _G.PluribusDB.GetLevelingGuides then
		return _G.PluribusDB:GetLevelingGuides()
	end
	return _G.PluribusLevelingGuidesDB or (_G.PluribusDB and _G.PluribusDB.LevelingGuides)
end

function PluribusHiveCompute:BuildActiveGuideSteps()
	if self.customWoWProSteps and #self.customWoWProSteps > 0 then
		return self.customWoWProSteps, {}
	end
	DetectPlayerDefaults(self)
	local db = self:GetLevelingGuidesDB()
	if not db or not db.starts then return {}, {} end

	local startDef = db.starts[self.selectedStart] or db.starts["elwynn"]
	local faction = (startDef and startDef.faction) or (UnitFactionGroup and UnitFactionGroup("player")) or "Alliance"
	local steps = {}
	local function addList(list, tag)
		for _, s in ipairs(list or {}) do
			if not s.f or s.f == "Neutral" or s.f == faction then
				local cp = {}
				for k, v in pairs(s) do cp[k] = v end
				cp._tag = tag
				table.insert(steps, cp)
			end
		end
	end

	-- Inject Checkpoints
	local checkpoints = db.checkpoints or {}
	for _, cp in ipairs(checkpoints) do
		table.insert(steps, {
			lvl = cp.lvl or 1, k = "checkpoint", cp = cp.id,
			z = (faction == "Alliance" and "Stormwind City" or "Orgrimmar"), x = 50, y = 50,
			t = cp.name, note = cp.desc, _tag = "CP",
		})
	end

	addList(startDef and startDef.steps, "START")
	addList(db.main and db.main[faction], "MAIN")
	addList(db.classQuests and db.classQuests[self.selectedClass], "CLASS")
	if self.includeAttunements and db.attunements then
		addList(db.attunements[faction], "ATTUNE")
	end
	if self.includeSleepingBag and db.sleepingBag then
		addList(db.sleepingBag[faction], "SLEEP")
	end
	if self.includeAH and db.ahShortcuts then
		addList(db.ahShortcuts[faction], "AH")
	end
	if self.includeSecondary and db.secondary then
		addList(db.secondary.Cooking, "COOK")
		addList(db.secondary.Fishing, "FISH")
		addList(db.secondary.FirstAid, "AID")
	end
	if self.selectedProf1 and self.selectedProf1 ~= "NONE" and db.professions then
		addList(db.professions[self.selectedProf1], "PROF1")
	end
	if self.selectedProf2 and self.selectedProf2 ~= "NONE" and self.selectedProf2 ~= self.selectedProf1 and db.professions then
		addList(db.professions[self.selectedProf2], "PROF2")
	end

	local kindOrder = { checkpoint = 0, ah = 1, sleepingbag = 2, class = 3, quest = 4, attune = 5, dungeon = 6, recipe = 7, sec = 8, prof = 9 }
	table.sort(steps, function(a, b)
		local la, lb = tonumber(a.lvl) or 1, tonumber(b.lvl) or 1
		if la ~= lb then return la < lb end
		local ka, kb = kindOrder[a.k or "quest"] or 10, kindOrder[b.k or "quest"] or 10
		if ka ~= kb then return ka < kb end
		return tostring(a.t or "") < tostring(b.t or "")
	end)

	return steps, checkpoints
end

local function IsStepDone(step, cdb)
	if step.q and C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted and C_QuestLog.IsQuestFlaggedCompleted(step.q) then
		return true
	end
	if step.q and IsQuestFlaggedCompleted and IsQuestFlaggedCompleted(step.q) then
		return true
	end
	if step.k == "attune" and step.item and GetItemCount and (GetItemCount(step.item, true) or 0) > 0 then
		return true
	end
	local key = tostring(step.lvl or 0) .. ":" .. tostring(step.t or "")
	return cdb.completedSteps and cdb.completedSteps[key] == true
end

function PluribusHiveCompute:NavigateToStep(step)
	if not step then return end
	if step.inst and _G.PluribusCodex and _G.PluribusCodex.StartDungeonQuestPrepRoute then
		for _, inst in ipairs(_G.PluribusCodex.INSTANCES or {}) do
			if inst.id == step.inst then
				_G.PluribusCodex:StartDungeonQuestPrepRoute(inst)
				return
			end
		end
	end
	if _G.PluribusHiveForever and _G.PluribusHiveForever.PlanJourneyTo and step.z and step.z ~= "" then
		_G.PluribusHiveForever:PlanJourneyTo(step.z, tonumber(step.x) or 50, tonumber(step.y) or 50, step.t or "Guide-Schritt")
	elseif _G.PluribusHive then
		_G.PluribusHive:Print(string.format("|cff00ccffGuide-Ziel:|r %s (%s %.1f, %.1f)", tostring(step.t), tostring(step.z), tonumber(step.x) or 50, tonumber(step.y) or 50))
	end
end

-- ============================================================================
-- WOW-PRO IMPORT / EXPORT MODAL (RESIZABLE!)
-- ============================================================================
function PluribusHiveCompute:OpenWoWProModal(exportMode)
	local UI = PluribusUIFramework
	local f = _G.PluribusWoWProModal
	if not f then
		f = CreateFrame("Frame", "PluribusWoWProModal", UIParent, "BackdropTemplate")
		f:SetSize(640, 440)
		f:SetPoint("CENTER")
		f:SetFrameStrata("DIALOG")
		f:SetMovable(true)
		f:EnableMouse(true)
		f:RegisterForDrag("LeftButton")
		f:SetScript("OnDragStart", f.StartMoving)
		f:SetScript("OnDragStop", f.StopMovingOrSizing)
		if UI and UI.ApplyBackdrop then
			UI:ApplyBackdrop(f, 0.05, 0.08, 0.13, 0.98, 0.24, 0.36, 0.52, 0.95)
		end
		if UI and UI.MakeResizable then
			UI:MakeResizable(f, { storageKey = "PluribusWoWProModal", minWidth = 440, minHeight = 300, maxWidth = 1080, maxHeight = 780 })
		end

		f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
		f.title:SetPoint("TOPLEFT", 14, -12)

		local closeBtn = CreateFrame("Button", nil, f, "UIPanelCloseButton")
		closeBtn:SetPoint("TOPRIGHT", -4, -4)

		local sf = CreateFrame("ScrollFrame", "PluribusWoWProScroll", f, "UIPanelScrollFrameTemplate")
		sf:SetPoint("TOPLEFT", 14, -44)
		sf:SetPoint("BOTTOMRIGHT", -34, 44)

		local eb = CreateFrame("EditBox", nil, sf)
		eb:SetMultiLine(true)
		eb:SetFontObject("ChatFontNormal")
		eb:SetWidth(580)
		eb:SetAutoFocus(false)
		eb:SetScript("OnEscapePressed", function() f:Hide() end)
		sf:SetScrollChild(eb)
		f.editBox = eb

		f.importBtn = UI and UI:CreateButton(f, "Als WoW-Pro Guide laden", 190, 26, "primary") or CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
		f.importBtn:SetSize(190, 26)
		f.importBtn:SetPoint("BOTTOMLEFT", 14, 10)
		f.importBtn:SetScript("OnClick", function()
			local parsed = PluribusHiveCompute:ParseWoWProGuide(eb:GetText() or "")
			if #parsed > 0 then
				PluribusHiveCompute.customWoWProSteps = parsed
				PluribusHive:Print(string.format("|cff00ff88WoW-Pro Guide importiert:|r %d Schritte geladen!", #parsed))
				f:Hide()
				PluribusHiveCompute:RefreshUI()
			else
				PluribusHive:Print("|cffff5555Keine gültigen WoW-Pro Zeilen erkannt (z.B. 'A Questname |QID|783| |M|48.9,41.6|').|r")
			end
		end)

		f.resetBtn = UI and UI:CreateButton(f, "Standard 1-60 Guide", 160, 26, "default") or CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
		f.resetBtn:SetSize(160, 26)
		f.resetBtn:SetPoint("LEFT", f.importBtn, "RIGHT", 8, 0)
		f.resetBtn:SetScript("OnClick", function()
			PluribusHiveCompute.customWoWProSteps = nil
			f:Hide()
			PluribusHiveCompute:RefreshUI()
		end)
	end

	if exportMode then
		f.title:SetText("|cff00ccffWoW-Pro Guide Export|r |cff888888(Strg+C für WoWPro_Leveling)|r")
		local steps = self:BuildActiveGuideSteps()
		f.editBox:SetText(self:ExportStepsToWoWPro(steps, tostring(self.selectedStart or "1-60") .. " " .. tostring(self.selectedClass or "")))
		f.editBox:HighlightText()
	else
		f.title:SetText("|cff00ccffWoW-Pro Guide importieren|r |cff888888(Füge beliebigen WoW-Pro Code ein)|r")
		f.editBox:SetText("")
	end
	f:Show()
end

-- ============================================================================
-- RENDER PANEL (ZERO-CPU PRE-COMPUTED WOW-PRO GUIDES + DATADUMP & SYNC!)
-- ============================================================================
local function CycleValue(list, current)
	for i, v in ipairs(list) do
		if v == current then
			return list[(i % #list) + 1]
		end
	end
	return list[1]
end

function PluribusHiveCompute:RefreshUI()
	if self.lastRenderParent and self.lastRenderParent:IsShown() then
		self:RenderPanel(self.lastRenderParent)
	end
end

function PluribusHiveCompute:RenderPanel(parent)
	if not parent then return end
	self.lastRenderParent = parent
	DetectPlayerDefaults(self)
	local UI = PluribusUIFramework
	local cdb = self:GetComputeDB()

	-- Clean previous children cleanly
	for _, child in ipairs({ parent:GetChildren() }) do
		child:Hide()
		child:SetParent(nil)
	end
	for _, reg in ipairs({ parent:GetRegions() }) do
		if reg.Hide then reg:Hide() end
	end

	local header = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	header:SetPoint("TOPLEFT", 12, -10)
	header:SetText("|cff00ccff1-60 WoW-Pro Leveling- & Berufe-Guides|r |cff888888(Offline vorkompiliert · 0% In-Game CPU)|r")

	-- Sub-view tabs: [1-60 WoW-Pro Guide] | [DataDump & Client-Sync]
	local tabGuide = UI:CreateButton(parent, "1-60 WoW-Pro Guide", 155, 24, self.subView == "guide" and "primary" or "default")
	tabGuide:SetPoint("TOPLEFT", 12, -36)
	tabGuide:SetScript("OnClick", function() self.subView = "guide"; self:RenderPanel(parent) end)

	local tabDump = UI:CreateButton(parent, "DataDump & Client-Sync", 170, 24, self.subView == "datadump" and "primary" or "default")
	tabDump:SetPoint("LEFT", tabGuide, "RIGHT", 6, 0)
	tabDump:SetScript("OnClick", function() self.subView = "datadump"; self:RenderPanel(parent) end)

	if self.subView == "datadump" then
		self:RenderDataDumpSubPanel(parent)
		return
	end

	-- Filter / Profile Selectors Row
	local y = -68
	local btnStart = UI:CreateButton(parent, "Start: " .. (START_LABELS[self.selectedStart] or self.selectedStart), 185, 22, "default")
	btnStart:SetPoint("TOPLEFT", 12, y)
	btnStart:SetScript("OnClick", function()
		self.customWoWProSteps = nil
		self.selectedStart = CycleValue(START_KEYS, self.selectedStart)
		self:RenderPanel(parent)
	end)

	local btnClass = UI:CreateButton(parent, "Klasse: " .. tostring(self.selectedClass), 120, 22, "default")
	btnClass:SetPoint("LEFT", btnStart, "RIGHT", 5, 0)
	btnClass:SetScript("OnClick", function()
		self.customWoWProSteps = nil
		self.selectedClass = CycleValue(CLASS_LIST, self.selectedClass)
		self:RenderPanel(parent)
	end)

	local btnP1 = UI:CreateButton(parent, "Beruf 1: " .. (PROF_DE[self.selectedProf1] or self.selectedProf1), 145, 22, "default")
	btnP1:SetPoint("LEFT", btnClass, "RIGHT", 5, 0)
	btnP1:SetScript("OnClick", function()
		self.customWoWProSteps = nil
		self.selectedProf1 = CycleValue(PROF_LIST, self.selectedProf1)
		self:RenderPanel(parent)
	end)

	local btnP2 = UI:CreateButton(parent, "Beruf 2: " .. (PROF_DE[self.selectedProf2] or self.selectedProf2), 145, 22, "default")
	btnP2:SetPoint("LEFT", btnP1, "RIGHT", 5, 0)
	btnP2:SetScript("OnClick", function()
		self.customWoWProSteps = nil
		self.selectedProf2 = CycleValue(PROF_LIST, self.selectedProf2)
		self:RenderPanel(parent)
	end)

	-- Feature Toggle Row: [Sekundär 300] [Schlafsack] [AH-Boosts] [Attunements & Keys]
	y = y - 28
	local btnSec = UI:CreateButton(parent, (self.includeSecondary and "[X] " or "[ ] ") .. "Sekundär 300", 132, 22, self.includeSecondary and "primary" or "default")
	btnSec:SetPoint("TOPLEFT", 12, y)
	btnSec:SetScript("OnClick", function() self.includeSecondary = not self.includeSecondary; self:RenderPanel(parent) end)

	local btnSB = UI:CreateButton(parent, (self.includeSleepingBag and "[X] " or "[ ] ") .. "Schlafsack (+3%)", 142, 22, self.includeSleepingBag and "primary" or "default")
	btnSB:SetPoint("LEFT", btnSec, "RIGHT", 5, 0)
	btnSB:SetScript("OnClick", function() self.includeSleepingBag = not self.includeSleepingBag; self:RenderPanel(parent) end)

	local btnAH = UI:CreateButton(parent, (self.includeAH and "[X] " or "[ ] ") .. "AH-Boosts", 112, 22, self.includeAH and "primary" or "default")
	btnAH:SetPoint("LEFT", btnSB, "RIGHT", 5, 0)
	btnAH:SetScript("OnClick", function() self.includeAH = not self.includeAH; self:RenderPanel(parent) end)

	local btnAtt = UI:CreateButton(parent, (self.includeAttunements and "[X] " or "[ ] ") .. "Attunements & Keys", 162, 22, self.includeAttunements and "primary" or "default")
	btnAtt:SetPoint("LEFT", btnAH, "RIGHT", 5, 0)
	btnAtt:SetScript("OnClick", function() self.includeAttunements = not self.includeAttunements; self:RenderPanel(parent) end)

	local steps, checkpoints = self:BuildActiveGuideSteps()

	-- Jumpable Checkpoints Row!
	y = y - 28
	local cpLbl = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	cpLbl:SetPoint("TOPLEFT", 12, y - 4)
	cpLbl:SetText("|cffffd100Checkpoints:|r")

	local prevBtn = nil
	local cpMinLvl = 1
	for _, cp in ipairs(checkpoints) do
		local isAct = (self.activeCheckpoint == cp.id)
		if isAct then cpMinLvl = cp.lvl or 1 end
		local b = UI:CreateButton(parent, string.format("CP%d (%d)", cp.id, cp.lvl or 1), 66, 20, isAct and "primary" or "default")
		if not prevBtn then
			b:SetPoint("LEFT", cpLbl, "RIGHT", 8, 0)
		else
			b:SetPoint("LEFT", prevBtn, "RIGHT", 4, 0)
		end
		b:SetScript("OnClick", function()
			self.activeCheckpoint = cp.id
			cdb.savedCheckpoint = cp.id
			self:RenderPanel(parent)
		end)
		prevBtn = b
	end

	-- Scroll list of filtered steps from activeCheckpoint onwards
	local sf = CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
	sf:SetPoint("TOPLEFT", 10, y - 28)
	sf:SetPoint("BOTTOMRIGHT", -30, 10)

	local content = CreateFrame("Frame", nil, sf)
	content:SetWidth(math.max(540, (parent:GetWidth() or 620) - 48))
	sf:SetScrollChild(content)

	local cy = -4
	local shown = 0
	for idx, st in ipairs(steps) do
		if (tonumber(st.lvl) or 1) >= cpMinLvl or self.customWoWProSteps then
			shown = shown + 1
			local done = IsStepDone(st, cdb)
			local row = CreateFrame("Frame", nil, content, BackdropTemplateMixin and "BackdropTemplate" or nil)
			row:SetPoint("TOPLEFT", 2, cy)
			row:SetPoint("TOPRIGHT", -2, cy)
			row:SetHeight(st.k == "checkpoint" and 28 or 38)
			if UI and UI.ApplyBackdrop then
				if st.k == "checkpoint" then
					UI:ApplyBackdrop(row, 0.08, 0.15, 0.24, 0.94, 0.22, 0.62, 0.85, 0.85)
				else
					UI:ApplyBackdrop(row, 0.07, 0.10, 0.16, 0.88, 0.18, 0.26, 0.38, 0.70)
				end
			end

			local badgeColor = "|cffffd100"
			local badgeText = "Q"
			if st.k == "checkpoint" then badgeColor = "|cff00ffff"; badgeText = "CP"
			elseif st.k == "sleepingbag" then badgeColor = "|cffcc88ff"; badgeText = "SCHLAF"
			elseif st.k == "ah" then badgeColor = "|cff00ff88"; badgeText = "AH"
			elseif st.k == "attune" then badgeColor = "|cff38bdf8"; badgeText = "ATTUNE"
			elseif st.k == "recipe" then badgeColor = "|cffffaa44"; badgeText = "REZEPT"
			elseif st.k == "prof" or st.k == "sec" then badgeColor = "|cff66ccff"; badgeText = "BERUF"
			elseif st.k == "class" then badgeColor = "|cffff77cc"; badgeText = "KLASSE"
			elseif st.k == "dungeon" then badgeColor = "|cffff6644"; badgeText = "INI"
			end

			local txt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			txt:SetPoint("TOPLEFT", 8, -5)
			txt:SetPoint("TOPRIGHT", -135, -5)
			txt:SetJustifyH("LEFT")
			local prefix = done and "|cff666666[✓] " or (badgeColor .. "[" .. badgeText .. " L" .. tostring(st.lvl or 1) .. "]|r ")
			txt:SetText(prefix .. tostring(st.t or "Schritt"))

			if st.k ~= "checkpoint" then
				local sub = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
				sub:SetPoint("BOTTOMLEFT", 8, 4)
				sub:SetPoint("BOTTOMRIGHT", -135, 4)
				sub:SetJustifyH("LEFT")
				local meta = {}
				if st.spell and st.spell ~= "" then table.insert(meta, "|cffff99ddZauber: " .. tostring(st.spell) .. "|r") end
				if st.unlock and st.unlock ~= "" then table.insert(meta, "|cff38bdf8Freischaltung: " .. tostring(st.unlock) .. "|r") end
				if st.z and st.z ~= "" then table.insert(meta, string.format("%s (%.1f, %.1f)", st.z, tonumber(st.x) or 50, tonumber(st.y) or 50)) end
				if st.eta then table.insert(meta, string.format("~%.1f Min", tonumber(st.eta) or 0)) end
				if st.saveMin then table.insert(meta, string.format("AH spart ~%dm", tonumber(st.saveMin) or 0)) end
				if st.dr and tonumber(st.dr) < 0.99 then table.insert(meta, string.format("Drop %d%%", math.floor(tonumber(st.dr) * 100))) end
				if st.note and st.note ~= "" then table.insert(meta, tostring(st.note)) end
				sub:SetText(table.concat(meta, " · "))

				local doneBtn = UI:CreateButton(row, done and "✓" or "OK", 38, 22, done and "default" or "primary")
				doneBtn:SetPoint("RIGHT", -80, 0)
				doneBtn:SetScript("OnClick", function()
					local key = tostring(st.lvl or 0) .. ":" .. tostring(st.t or "")
					cdb.completedSteps[key] = not done
					self:RenderPanel(parent)
				end)

				local navBtn = UI:CreateButton(row, "Route", 68, 22, "primary")
				navBtn:SetPoint("RIGHT", -6, 0)
				navBtn:SetScript("OnClick", function()
					self:NavigateToStep(st)
				end)
			else
				local setCpBtn = UI:CreateButton(row, "Checkpoint", 84, 20, "default")
				setCpBtn:SetPoint("RIGHT", -6, 0)
				setCpBtn:SetScript("OnClick", function()
					self.activeCheckpoint = st.cp or 1
					cdb.savedCheckpoint = self.activeCheckpoint
					PluribusHive:Print("|cff00ffffCheckpoint gespeichert:|r " .. tostring(st.t))
				end)
			end

			cy = cy - (st.k == "checkpoint" and 32 or 42)
		end
	end

	if shown == 0 then
		local empty = content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		empty:SetPoint("TOPLEFT", 12, -16)
		empty:SetText("|cffffcc00Keine vorkompilierten Guides gefunden.|r Bitte 'PluribusDB' aktivieren oder via Python erzeugen (--guides-only).")
	end
	content:SetHeight(math.max(200, math.abs(cy) + 20))
end

function PluribusHiveCompute:RenderDataDumpSubPanel(parent)
	local UI = PluribusUIFramework
	local DD = _G.PluribusHiveDataDump
	if not DD then return end
	local dd = DD:GetDumpDB()
	local st = DD:GetStats()

	local box = CreateFrame("Frame", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	box:SetPoint("TOPLEFT", 12, -72)
	box:SetPoint("BOTTOMRIGHT", -12, 12)
	if UI and UI.ApplyBackdrop then
		UI:ApplyBackdrop(box, 0.06, 0.09, 0.15, 0.92, 0.20, 0.30, 0.44, 0.85)
	end

	local info = box:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	info:SetPoint("TOPLEFT", 14, -14)
	info:SetPoint("TOPRIGHT", -14, -14)
	info:SetJustifyH("LEFT")
	info:SetText(string.format(
		"|cff00ccffPassiver Warcraft Forever 1.60.1 Welt-Datensammler & Client-Sync|r\n\n" ..
		"• |cffffd100Items erfasst:|r %d    • |cffffd100NPCs/Mobs:|r %d    • |cffffd100Quests:|r %d\n" ..
		"• |cffffd100Loot-Drops:|r %d    • |cffffd100Händler-Rezepte:|r %d    • |cffffd100Erze/Kräuter:|r %d\n" ..
		"• |cffffd100Spells/Lehrer:|r %d    • |cffffd100Innenraum-Punkte:|r %d    • |cffffd100Sync-Peers:|r %d\n\n" ..
		"|cff88ccffSavedVariables-Pfad:|r WTF\\Account\\<ACC>\\SavedVariables\\PluribusCore.lua\n" ..
		"|cff88ccffPython-Import:|r python3 tools/fetch_wowhead_db.py --import-dump PluribusCore.lua",
		st.items, st.npcs, st.quests, st.drops, st.vendorRecipes, st.objects, st.spells, st.indoor, st.contributors
	))

	local y = -168
	local btnCollect = UI:CreateButton(box, (dd.autoCollect and "[X] " or "[ ] ") .. "Automatisch mitschreiben", 210, 26, dd.autoCollect and "primary" or "default")
	btnCollect:SetPoint("TOPLEFT", 14, y)
	btnCollect:SetScript("OnClick", function() dd.autoCollect = not dd.autoCollect; self:RenderPanel(parent) end)

	local btnAutoSync = UI:CreateButton(box, (dd.autoSync and "[X] " or "[ ] ") .. "Auto-Sync (Gilde/Gruppe)", 210, 26, dd.autoSync and "primary" or "default")
	btnAutoSync:SetPoint("LEFT", btnCollect, "RIGHT", 10, 0)
	btnAutoSync:SetScript("OnClick", function() dd.autoSync = not dd.autoSync; self:RenderPanel(parent) end)

	y = y - 38
	local btnSyncNow = UI:CreateButton(box, "Jetzt mit Clients synchronisieren", 225, 28, "primary")
	btnSyncNow:SetPoint("TOPLEFT", 14, y)
	btnSyncNow:SetScript("OnClick", function()
		DD:RequestPeerSync()
		self:RenderPanel(parent)
	end)
end

function PluribusHiveCompute:Initialize()
	if self.initialized then return end
	self.initialized = true
	self:GetComputeDB()
end

return PluribusHiveCompute
