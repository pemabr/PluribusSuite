-- Pluribus Vital Grid — Unified Healer, Cleanse & Sightline Engine
-- Original clean-room Pluribus Suite implementation (GPLv3 License) for WoW Classic 1.12–1.15 & Warcraft Forever 1.60.1.
-- Features click-cast matrix, SmartCast Rez, layout skins, bar groups, class-aware debuff priority,
-- 1-click cleanse micro-unit frames, and instant Line-of-Sight alerts.
-- Strict Lua 5.1, zero CLEU, 100% Blizzard-taint-free SecureUnitButtonTemplate architecture.

PluribusHealDecursive = {
	initialized = false,
	gridFrame = nil,
	unitButtons = {},
	pendingRebuild = false,
	lastSoundAt = 0,
	knownAfflicted = {},
	testBarCount = 0,          -- 0 = live, 5/10/20/40 = live on-screen Test Bars!
	readyCheckActive = false,
	readyCheckExpires = 0,
	sessionStats = { casts = 0, cleanses = 0, startedAt = 0 },
	lastCastTargetName = nil,
	lastCastSentAt = 0,
	losFlagged = {},           -- [lowerName] = expiresAt
	losWhisperCooldown = {},   -- [lowerName] = lastSentAt
	config = {
		enabled = true,
		showSolo = false,
		displayMode = "group",     -- always | group | off
		locked = false,
		compactMUF = false,
		frameWidth = 118,
		frameHeight = 46,
		columns = 5,
		scale = 1.0,
		-- Visuals & Bars
		showPowerBar = true,
		barColorMode = "class",    -- class | health | dark
		hpTextFormat = "deficit",  -- deficit | percent | current | none
		showIncomingHeals = true,
		showHoTTimers = true,
		showMissingBuffs = true,
		showRaidIcons = true,
		showRoleIcons = true,
		showReadyCheck = true,
		fadeOutOfRange = true,
		showAggro = true,
		-- Bar Groups & Sorting
		showMainTanks = true,
		showPets = false,
		showTarget = false,
		showFocus = false,
		sortBy = "group",          -- group | role | class | name | self_first
		groupFilter = { true, true, true, true, true, true, true, true },
		privateTanks = {},         -- [lowerName] = "Name"
		-- SmartCast, LoS Sightline & Decursive
		smartCastRes = true,
		showLoSAlerts = true,
		whisperOnLoS = false,
		highlightDebuffs = true,
		onlyDispellable = true,
		alertSound = true,
		customDebuffs = {},        -- user-added priority debuffs (lowercase)
		ignoredDebuffs = {},       -- user-added ignored debuffs (lowercase)
		point = { "BOTTOMLEFT", 24, 210 },
		activeSkin = "Standard",
		bindings = nil,            -- 20-slot click-cast matrix
		cleansePrimary = nil,
		cleanseSecondary = nil,
	},
}
_G.PluribusHealDecursive = PluribusHealDecursive
_G.PluribusVitalGrid = PluribusHealDecursive

local MAX_TILES = 50

-- All 20 Click-Cast slots (5 Mouse Buttons x 4 Modifiers)
PluribusHealDecursive.CLICK_SLOTS = {
	{ key = "Left-Click",   prefix = "",       btn = 1, label = "Linksklick" },
	{ key = "Right-Click",  prefix = "",       btn = 2, label = "Rechtsklick" },
	{ key = "Middle-Click", prefix = "",       btn = 3, label = "Mittelklick" },
	{ key = "Button4",      prefix = "",       btn = 4, label = "Maustaste 4" },
	{ key = "Button5",      prefix = "",       btn = 5, label = "Maustaste 5" },
	{ key = "Shift+Left",   prefix = "shift-", btn = 1, label = "Shift + Links" },
	{ key = "Shift+Right",  prefix = "shift-", btn = 2, label = "Shift + Rechts" },
	{ key = "Shift+Middle", prefix = "shift-", btn = 3, label = "Shift + Mitte" },
	{ key = "Shift+Btn4",   prefix = "shift-", btn = 4, label = "Shift + Taste 4" },
	{ key = "Shift+Btn5",   prefix = "shift-", btn = 5, label = "Shift + Taste 5" },
	{ key = "Ctrl+Left",    prefix = "ctrl-",  btn = 1, label = "Strg + Links" },
	{ key = "Ctrl+Right",   prefix = "ctrl-",  btn = 2, label = "Strg + Rechts" },
	{ key = "Ctrl+Middle",  prefix = "ctrl-",  btn = 3, label = "Strg + Mitte" },
	{ key = "Ctrl+Btn4",    prefix = "ctrl-",  btn = 4, label = "Strg + Taste 4" },
	{ key = "Ctrl+Btn5",    prefix = "ctrl-",  btn = 5, label = "Strg + Taste 5" },
	{ key = "Alt+Left",     prefix = "alt-",   btn = 1, label = "Alt + Links" },
	{ key = "Alt+Right",    prefix = "alt-",   btn = 2, label = "Alt + Rechts" },
	{ key = "Alt+Middle",   prefix = "alt-",   btn = 3, label = "Alt + Mitte" },
	{ key = "Alt+Btn4",     prefix = "alt-",   btn = 4, label = "Alt + Taste 4" },
	{ key = "Alt+Btn5",     prefix = "alt-",   btn = 5, label = "Alt + Taste 5" },
}

-- Built-in HealBot Skins / Layout Presets
PluribusHealDecursive.SKINS = {
	Standard = { frameWidth = 118, frameHeight = 46, columns = 5, scale = 1.00, showPowerBar = true,  barColorMode = "class",  hpTextFormat = "deficit", compactMUF = false },
	Raid40   = { frameWidth = 92,  frameHeight = 36, columns = 8, scale = 0.92, showPowerBar = false, barColorMode = "class",  hpTextFormat = "percent", compactMUF = false },
	Party    = { frameWidth = 148, frameHeight = 54, columns = 5, scale = 1.05, showPowerBar = true,  barColorMode = "health", hpTextFormat = "current", compactMUF = false },
	Square   = { frameWidth = 68,  frameHeight = 56, columns = 5, scale = 1.00, showPowerBar = true,  barColorMode = "class",  hpTextFormat = "percent", compactMUF = false },
	MUF      = { frameWidth = 118, frameHeight = 46, columns = 8, scale = 1.00, showPowerBar = false, barColorMode = "class",  hpTextFormat = "none",    compactMUF = true  },
}

-- Class-aware dispellable debuff types
PluribusHealDecursive.CLASS_DISPEL_TYPES = {
	PRIEST  = { Magic = true, Disease = true },
	PALADIN = { Magic = true, Poison = true, Disease = true },
	DRUID   = { Curse = true, Poison = true },
	SHAMAN  = { Poison = true, Disease = true },
	MAGE    = { Curse = true },
	WARLOCK = { Magic = true },
	WARRIOR = {},
	ROGUE   = {},
	HUNTER  = {},
}

-- Classic Raid Priority Debuffs (highlighted prominently even if non-dispellable!)
local DEFAULT_PRIORITY_DEBUFFS = {
	["living bomb"] = true, ["lebende bombe"] = true,
	["burning adrenaline"] = true, ["brennendes adrenalin"] = true,
	["mutating injection"] = true, ["mutierende injektion"] = true,
	["frost blast"] = true, ["frostschlag"] = true,
	["web spray"] = true, ["gespinstschauer"] = true,
	["web wrap"] = true, ["einspinnen"] = true,
	["mortal strike"] = true, ["tödlicher stoß"] = true,
	["gehennas' curse"] = true, ["gehennas' fluch"] = true,
	["lucifron's curse"] = true, ["lucifrons fluch"] = true,
	["brood affliction: bronze"] = true, ["brutgebrechen: bronze"] = true,
	["mark of kazzak"] = true, ["mal von kazzak"] = true,
	["corrupted healing"] = true, ["verderbte heilung"] = true,
	["necrotic aura"] = true, ["nekrotische aura"] = true,
	["positive charge"] = true, ["negative charge"] = true,
}

local DEFAULT_IGNORED_DEBUFFS = {
	["weakened soul"] = true, ["geschwächte seele"] = true,
	["forbearance"] = true, ["vorahnung"] = true,
	["sated"] = true, ["exhaustion"] = true,
}

local DEBUFF_COLORS = {
	Magic    = { r = 0.22, g = 0.74, b = 0.98, tag = "M", hex = "|cff38bdf8" },
	Curse    = { r = 0.68, g = 0.36, b = 0.98, tag = "F", hex = "|cffa855f7" },
	Poison   = { r = 0.24, g = 0.86, b = 0.44, tag = "G", hex = "|cff4ade80" },
	Disease  = { r = 0.96, g = 0.72, b = 0.16, tag = "K", hex = "|cfffbbf24" },
	Priority = { r = 0.98, g = 0.24, b = 0.34, tag = "!", hex = "|cfff87171" },
}
local DEBUFF_PRIORITY = { Priority = 0, Magic = 1, Curse = 2, Poison = 3, Disease = 4 }

-- Expanded Classic HoT, Shield & Defensive Buff Watcher (EN + DE)
local HOT_SPELLS = {
	{ id = 139,   en = "Renew",                   de = "Erneuerung",              tag = "R",  r = 0.30, g = 0.92, b = 0.52 },
	{ id = 17,    en = "Power Word: Shield",      de = "Machtwort: Schild",       tag = "S",  r = 0.95, g = 0.95, b = 1.00 },
	{ id = 774,   en = "Rejuvenation",            de = "Verjüngung",              tag = "V",  r = 0.85, g = 0.45, b = 0.98 },
	{ id = 8936,  en = "Regrowth",                de = "Nachwachsen",             tag = "N",  r = 0.35, g = 0.95, b = 0.68 },
	{ id = 974,   en = "Earth Shield",            de = "Erdschild",               tag = "E",  r = 0.96, g = 0.76, b = 0.26 },
	{ id = 1022,  en = "Blessing of Protection",  de = "Segen des Schutzes",      tag = "BoP",r = 0.98, g = 0.84, b = 0.25 },
	{ id = 1044,  en = "Blessing of Freedom",     de = "Segen der Freiheit",      tag = "BoF",r = 0.38, g = 0.86, b = 0.98 },
	{ id = 6940,  en = "Blessing of Sacrifice",   de = "Segen der Opferung",      tag = "BoS",r = 0.96, g = 0.46, b = 0.46 },
	{ id = 2893,  en = "Abolish Poison",          de = "Vergiftung aufheben",     tag = "AP", r = 0.32, g = 0.88, b = 0.48 },
	{ id = 552,   en = "Abolish Disease",         de = "Krankheit aufheben",      tag = "AD", r = 0.96, g = 0.80, b = 0.30 },
	{ id = 6346,  en = "Fear Ward",               de = "Furchtschutz",            tag = "FW", r = 0.94, g = 0.88, b = 0.42 },
	{ id = 29166, en = "Innervate",               de = "Anregen",                 tag = "IN", r = 0.30, g = 0.78, b = 0.98 },
}

-- Full Smart Class Buff Catalog for HealBot 1-Click Buffing (EN + DE)
local CLASS_BUFF_CATALOG = {
	PRIEST = {
		{ id = "fort",   label = "Seelenst.", spellID = 1243,  en = "Power Word: Fortitude", de = "Machtwort: Seelenstärke", groupSpellID = 21562, groupEN = "Prayer of Fortitude",         groupDE = "Gebet der Seelenstärke",   match = { "power word: fortitude", "prayer of fortitude", "machtwort: seelenstärke", "gebet der seelenstärke" } },
		{ id = "spirit", label = "Willen",    spellID = 14752, en = "Divine Spirit",         de = "Göttlicher Willen",       groupSpellID = 27681, groupEN = "Prayer of Spirit",            groupDE = "Gebet der Willenskraft",   match = { "divine spirit", "prayer of spirit", "göttlicher willen", "gebet der willenskraft" } },
		{ id = "shadow", label = "Schatten",  spellID = 976,   en = "Shadow Protection",     de = "Schattenschutz",          groupSpellID = 27683, groupEN = "Prayer of Shadow Protection", groupDE = "Gebet des Schattenschutzes", match = { "shadow protection", "prayer of shadow", "schattenschutz", "gebet des schattenschutzes" } },
	},
	DRUID = {
		{ id = "motw",   label = "Wildnis",   spellID = 1126,  en = "Mark of the Wild",      de = "Mal der Wildnis",         groupSpellID = 21849, groupEN = "Gift of the Wild",            groupDE = "Gabe der Wildnis",         match = { "mark of the wild", "gift of the wild", "mal der wildnis", "gabe der wildnis" } },
		{ id = "thorns", label = "Dornen",    spellID = 467,   en = "Thorns",                de = "Dornen",                  match = { "thorns", "dornen" } },
	},
	MAGE = {
		{ id = "ai",     label = "Intell.",   spellID = 1459,  en = "Arcane Intellect",      de = "Arkane Intelligenz",      groupSpellID = 23028, groupEN = "Arcane Brilliance",           groupDE = "Arkane Brillanz",          match = { "arcane intellect", "arcane brilliance", "arkane intelligenz", "arkane brillanz" } },
	},
	PALADIN = {
		{ id = "bok",    label = "Könige",    spellID = 20217, en = "Blessing of Kings",     de = "Segen der Könige",        groupSpellID = 25898, groupEN = "Greater Blessing of Kings",     groupDE = "Großer Segen der Könige",     match = { "blessing of kings", "segen der könige" } },
		{ id = "bom",    label = "Macht",     spellID = 19740, en = "Blessing of Might",     de = "Segen der Macht",         groupSpellID = 25782, groupEN = "Greater Blessing of Might",     groupDE = "Großer Segen der Macht",      match = { "blessing of might", "segen der macht" } },
		{ id = "bow",    label = "Weisheit",  spellID = 19742, en = "Blessing of Wisdom",    de = "Segen der Weisheit",      groupSpellID = 25894, groupEN = "Greater Blessing of Wisdom",    groupDE = "Großer Segen der Weisheit",   match = { "blessing of wisdom", "segen der weisheit" } },
		{ id = "bosalv", label = "Rettung",   spellID = 1038,  en = "Blessing of Salvation", de = "Segen der Rettung",       groupSpellID = 25895, groupEN = "Greater Blessing of Salvation", groupDE = "Großer Segen der Rettung",    match = { "blessing of salvation", "segen der rettung" } },
		{ id = "bosanc", label = "Refugium",  spellID = 20911, en = "Blessing of Sanctuary", de = "Segen des Refugiums",     groupSpellID = 25899, groupEN = "Greater Blessing of Sanctuary", groupDE = "Großer Segen des Refugiums",  match = { "blessing of sanctuary", "segen des refugiums" } },
		{ id = "bol",    label = "Licht",     spellID = 19977, en = "Blessing of Light",     de = "Segen des Lichts",        groupSpellID = 25890, groupEN = "Greater Blessing of Light",     groupDE = "Großer Segen des Lichts",     match = { "blessing of light", "segen des lichts" } },
	},
	WARLOCK = {
		{ id = "ub",     label = "Atem",      spellID = 5697,  en = "Unending Breath",       de = "Unendlicher Atem",        match = { "unending breath", "unendlicher atem" } },
	},
	SHAMAN = {
		{ id = "ww",     label = "Wasser",    spellID = 546,   en = "Water Walking",         de = "Wasserwandeln",           match = { "water walking", "wasserwandeln" } },
	},
	WARRIOR = {
		{ id = "bs",     label = "Schlachtr.",spellID = 6673,  en = "Battle Shout",          de = "Schlachtruf",             selfOnly = true, match = { "battle shout", "schlachtruf" } },
	},
}
local CLASS_RAID_BUFFS = {
	PRIEST  = CLASS_BUFF_CATALOG.PRIEST[1].match,
	DRUID   = CLASS_BUFF_CATALOG.DRUID[1].match,
	MAGE    = CLASS_BUFF_CATALOG.MAGE[1].match,
	PALADIN = { "blessing of ", "greater blessing of ", "segen der ", "segen des ", "großer segen" },
}

local POWER_COLORS = {
	[0] = { 0.18, 0.56, 0.96 }, -- Mana
	[1] = { 0.92, 0.26, 0.26 }, -- Rage
	[2] = { 0.96, 0.56, 0.22 }, -- Focus
	[3] = { 0.96, 0.86, 0.26 }, -- Energy
}

local function ResolveSpell(spellID, fallbackEN, fallbackDE)
	if spellID then
		if C_Spell and C_Spell.GetSpellName then
			local ok, name = pcall(C_Spell.GetSpellName, spellID)
			if ok and name and name ~= "" then return name end
		end
		if GetSpellInfo then
			local ok, name = pcall(GetSpellInfo, spellID)
			if ok and name and name ~= "" then return name end
		end
	end
	local loc = (GetLocale and GetLocale()) or "enUS"
	if loc == "deDE" or loc == "deAT" or loc == "deCH" then
		return fallbackDE or fallbackEN or ""
	end
	return fallbackEN or fallbackDE or ""
end

function PluribusHealDecursive:GetClassResSpell(classFile)
	local cls = classFile or self:GetPlayerClass()
	if cls == "PRIEST"  then return ResolveSpell(2006,  "Resurrection",     "Auferstehung") end
	if cls == "PALADIN" then return ResolveSpell(7328,  "Redemption",       "Erlösung") end
	if cls == "SHAMAN"  then return ResolveSpell(2008,  "Ancestral Spirit", "Geist der Ahnen") end
	if cls == "DRUID"   then return ResolveSpell(20484, "Rebirth",          "Wiedergeburt") end
	return nil
end

function PluribusHealDecursive:GetClassBuffList(classFile)
	local cls = classFile or self:GetPlayerClass()
	return CLASS_BUFF_CATALOG[cls] or {}
end

function PluribusHealDecursive:GetActiveClassBuffDef(classFile)
	local list = self:GetClassBuffList(classFile)
	if #list == 0 then return nil end
	local wanted = self.config and self.config.selectedBuffId
	if wanted then
		for _, def in ipairs(list) do
			if def.id == wanted then return def end
		end
	end
	return list[1]
end

function PluribusHealDecursive:ResolveBuffSpellName(def, preferGroup)
	if not def then return nil end
	if preferGroup and def.groupSpellID then
		local known = false
		if IsSpellKnown then
			local ok, k = pcall(IsSpellKnown, def.groupSpellID)
			if ok and k then known = true end
		elseif IsPlayerSpell then
			local ok, k = pcall(IsPlayerSpell, def.groupSpellID)
			if ok and k then known = true end
		end
		if known then
			return ResolveSpell(def.groupSpellID, def.groupEN, def.groupDE)
		end
	end
	return ResolveSpell(def.spellID, def.en, def.de)
end

function PluribusHealDecursive:CycleClassBuff()
	local list = self:GetClassBuffList()
	if #list <= 1 then return end
	local cur = self:GetActiveClassBuffDef()
	local idx = 1
	for i, d in ipairs(list) do
		if cur and d.id == cur.id then idx = i; break end
	end
	local nxt = list[(idx % #list) + 1]
	self.config.selectedBuffId = nxt.id
	self:SaveConfig()
	self:UpdateAllTilesVisuals()
	if _G.PluribusUIFramework then
		_G.PluribusUIFramework:ShowNotification("|cff38bdf8HealBot Buff gewechselt:|r |cfffbbf24" .. tostring(self:ResolveBuffSpellName(nxt, false)) .. "|r", 2.0)
	end
end

function PluribusHealDecursive:GetClassDefaults(classFile)
	local cls = classFile or self:GetPlayerClass()
	if cls == "PRIEST" then
		return {
			cleansePrimary = ResolveSpell(527, "Dispel Magic", "Magiebannung"),
			cleanseSecondary = ResolveSpell(552, "Abolish Disease", "Krankheit aufheben"),
			bindings = {
				["Left-Click"]  = ResolveSpell(2061, "Flash Heal", "Blitzheilung"),
				["Right-Click"] = ResolveSpell(2060, "Greater Heal", "Große Heilung"),
				["Middle-Click"]= ResolveSpell(596,  "Prayer of Healing", "Gebet der Heilung"),
				["Button4"]     = "Target",
				["Button5"]     = "Menu",
				["Shift+Left"]  = ResolveSpell(139,  "Renew", "Erneuerung"),
				["Shift+Right"] = ResolveSpell(17,   "Power Word: Shield", "Machtwort: Schild"),
				["Ctrl+Left"]   = ResolveSpell(527,  "Dispel Magic", "Magiebannung"),
				["Ctrl+Right"]  = ResolveSpell(1243, "Power Word: Fortitude", "Machtwort: Seelenstärke"),
				["Alt+Left"]    = ResolveSpell(552,  "Abolish Disease", "Krankheit aufheben"),
				["Alt+Right"]   = ResolveSpell(2006, "Resurrection", "Auferstehung"),
			},
		}
	elseif cls == "DRUID" then
		return {
			cleansePrimary = ResolveSpell(2782, "Remove Curse", "Fluch aufheben"),
			cleanseSecondary = ResolveSpell(2893, "Abolish Poison", "Vergiftung aufheben"),
			bindings = {
				["Left-Click"]  = ResolveSpell(5185, "Healing Touch", "Heilende Berührung"),
				["Right-Click"] = ResolveSpell(8936, "Regrowth", "Nachwachsen"),
				["Middle-Click"]= ResolveSpell(18562,"Swiftmend", "Rasche Heilung"),
				["Button4"]     = "Target",
				["Button5"]     = "Menu",
				["Shift+Left"]  = ResolveSpell(774,  "Rejuvenation", "Verjüngung"),
				["Shift+Right"] = ResolveSpell(29166,"Innervate", "Anregen"),
				["Ctrl+Left"]   = ResolveSpell(2782, "Remove Curse", "Fluch aufheben"),
				["Ctrl+Right"]  = ResolveSpell(1126, "Mark of the Wild", "Mal der Wildnis"),
				["Alt+Left"]    = ResolveSpell(2893, "Abolish Poison", "Vergiftung aufheben"),
				["Alt+Right"]   = ResolveSpell(20484,"Rebirth", "Wiedergeburt"),
			},
		}
	elseif cls == "PALADIN" then
		return {
			cleansePrimary = ResolveSpell(4987, "Cleanse", "Reinigung des Glaubens"),
			cleanseSecondary = ResolveSpell(1152, "Purify", "Läutern"),
			bindings = {
				["Left-Click"]  = ResolveSpell(19750,"Flash of Light", "Lichtblitz"),
				["Right-Click"] = ResolveSpell(635,  "Holy Light", "Heiliges Licht"),
				["Middle-Click"]= ResolveSpell(20473,"Holy Shock", "Heiliger Schock"),
				["Button4"]     = "Target",
				["Button5"]     = "Menu",
				["Shift+Left"]  = ResolveSpell(1022, "Blessing of Protection", "Segen des Schutzes"),
				["Shift+Right"] = ResolveSpell(1044, "Blessing of Freedom", "Segen der Freiheit"),
				["Ctrl+Left"]   = ResolveSpell(4987, "Cleanse", "Reinigung des Glaubens"),
				["Ctrl+Right"]  = ResolveSpell(20217,"Blessing of Kings", "Segen der Könige"),
				["Alt+Left"]    = ResolveSpell(633,  "Lay on Hands", "Handauflegung"),
				["Alt+Right"]   = ResolveSpell(7328, "Redemption", "Erlösung"),
			},
		}
	elseif cls == "SHAMAN" then
		return {
			cleansePrimary = ResolveSpell(526,  "Cure Poison", "Vergiftung heilen"),
			cleanseSecondary = ResolveSpell(2870, "Cure Disease", "Krankheit heilen"),
			bindings = {
				["Left-Click"]  = ResolveSpell(8004, "Lesser Healing Wave", "Geringe Welle der Heilung"),
				["Right-Click"] = ResolveSpell(331,  "Healing Wave", "Welle der Heilung"),
				["Middle-Click"]= ResolveSpell(1064, "Chain Heal", "Kettenheilung"),
				["Button4"]     = "Target",
				["Button5"]     = "Menu",
				["Shift+Left"]  = ResolveSpell(16188,"Nature's Swiftness", "Schnelligkeit der Natur"),
				["Shift+Right"] = ResolveSpell(546,  "Water Walking", "Wasserwandeln"),
				["Ctrl+Left"]   = ResolveSpell(526,  "Cure Poison", "Vergiftung heilen"),
				["Alt+Left"]    = ResolveSpell(2870, "Cure Disease", "Krankheit heilen"),
				["Alt+Right"]   = ResolveSpell(2008, "Ancestral Spirit", "Geist der Ahnen"),
			},
		}
	elseif cls == "MAGE" then
		return {
			cleansePrimary = ResolveSpell(475, "Remove Lesser Curse", "Geringen Fluch aufheben"),
			cleanseSecondary = ResolveSpell(1459, "Arcane Intellect", "Arkane Intelligenz"),
			bindings = {
				["Left-Click"]  = ResolveSpell(475,  "Remove Lesser Curse", "Geringen Fluch aufheben"),
				["Right-Click"] = ResolveSpell(1459, "Arcane Intellect", "Arkane Intelligenz"),
				["Button4"]     = "Target",
				["Button5"]     = "Menu",
				["Shift+Left"]  = ResolveSpell(604,  "Dampen Magic", "Magie dämpfen"),
				["Shift+Right"] = ResolveSpell(1008, "Amplify Magic", "Magie verstärken"),
				["Ctrl+Left"]   = ResolveSpell(475,  "Remove Lesser Curse", "Geringen Fluch aufheben"),
			},
		}
	else
		return {
			cleansePrimary = "",
			cleanseSecondary = "",
			bindings = {
				["Left-Click"]  = "Target",
				["Right-Click"] = "Menu",
				["Shift+Left"]  = "Assist",
			},
		}
	end
end

function PluribusHealDecursive:GetPlayerClass()
	if UnitClass then
		local _, c = UnitClass("player")
		return c or "WARRIOR"
	end
	return "WARRIOR"
end

function PluribusHealDecursive:CanPlayerDispel(dispelType)
	if not dispelType then return false end
	local allowed = self.CLASS_DISPEL_TYPES[self:GetPlayerClass()]
	return allowed and allowed[dispelType] == true or false
end

local function IsInCombat()
	return (InCombatLockdown and InCombatLockdown())
		or (UnitAffectingCombat and UnitAffectingCombat("player"))
		or false
end

function PluribusHealDecursive:InvalidatePrimaryHealRangeSpell()
	self._cachedPrimaryHealSpellValid = false
	self._cachedPrimaryHealSpell = nil
end

function PluribusHealDecursive:SaveConfig()
	self:InvalidatePrimaryHealRangeSpell()
	if PluribusStorageManager and PluribusStorageManager.SetAddonSetting then
		PluribusStorageManager:SetAddonSetting("HiveHealBot", "unifiedConfig", self.config)
	end
end

function PluribusHealDecursive:LoadConfig()
	if PluribusStorageManager and PluribusStorageManager.GetAddonSetting then
		local saved = PluribusStorageManager:GetAddonSetting("HiveHealBot", "unifiedConfig")
		if type(saved) == "table" then
			for k, v in pairs(saved) do
				self.config[k] = v
			end
		end
	end
	local defaults = self:GetClassDefaults()
	if type(self.config.bindings) ~= "table" then
		self.config.bindings = defaults.bindings
	end
	if self.config.cleansePrimary == nil then self.config.cleansePrimary = defaults.cleansePrimary end
	if self.config.cleanseSecondary == nil then self.config.cleanseSecondary = defaults.cleanseSecondary end
	if type(self.config.groupFilter) ~= "table" then
		self.config.groupFilter = { true, true, true, true, true, true, true, true }
	end
	if type(self.config.privateTanks) ~= "table" then self.config.privateTanks = {} end
	if type(self.config.customDebuffs) ~= "table" then self.config.customDebuffs = {} end
	if type(self.config.ignoredDebuffs) ~= "table" then self.config.ignoredDebuffs = {} end

	-- Normalize 3-state displayMode (always | group | off) and keep legacy enabled/showSolo synced
	local dm = self.config.displayMode
	if dm ~= "always" and dm ~= "group" and dm ~= "off" then
		if self.config.enabled == false then
			dm = "off"
		elseif self.config.showSolo == true then
			dm = "always"
		else
			dm = "group"
		end
	end
	self.config.displayMode = dm
	self.config.enabled = (dm ~= "off")
	self.config.showSolo = (dm == "always")
	self:InvalidatePrimaryHealRangeSpell()
end

function PluribusHealDecursive:ResetClassDefaults()
	local defaults = self:GetClassDefaults()
	self.config.bindings = defaults.bindings
	self.config.cleansePrimary = defaults.cleansePrimary
	self.config.cleanseSecondary = defaults.cleanseSecondary
	self:InvalidatePrimaryHealRangeSpell()
	self:SaveConfig()
	self:RequestRebuild()
end

function PluribusHealDecursive:ApplySkin(skinName)
	local sk = self.SKINS[skinName]
	if not sk then return false end
	for k, v in pairs(sk) do
		self.config[k] = v
	end
	self.config.activeSkin = skinName
	self:SaveConfig()
	self:RequestRebuild()
	return true
end

function PluribusHealDecursive:TogglePrivateTank(targetName)
	local name = targetName
	if (not name or name == "") and UnitExists and UnitExists("target") and UnitIsPlayer and UnitIsPlayer("target") then
		name = UnitName("target")
	end
	if not name or name == "" then return nil end
	name = tostring(name):gsub("%-.+$", ""):gsub("^%s+", ""):gsub("%s+$", "")
	local key = name:lower()
	self.config.privateTanks = self.config.privateTanks or {}
	local added
	if self.config.privateTanks[key] then
		self.config.privateTanks[key] = nil
		added = false
	else
		self.config.privateTanks[key] = name
		added = true
	end
	self:SaveConfig()
	self:RequestRebuild()
	return name, added
end

function PluribusHealDecursive:SetTestBars(count)
	count = tonumber(count) or 0
	if IsInCombat() then
		self.testBarCount = 0
		return
	end
	self.testBarCount = math.max(0, math.min(40, math.floor(count)))
	if self.testBarCount > 0 then
		self.config.enabled = true
	end
	self:RebuildLayout()
end

-- ============================================================================
-- Aura, Debuff, Priority Debuff, HoT & Missing Buff Scanners
-- ============================================================================
local function IsSecretVal(v)
	if v == nil then return false end
	if issecretvalue and issecretvalue(v) then return true end
	if canaccessvalue and not canaccessvalue(v) then return true end
	return false
end

local function SafeNum(v, fallback)
	if v == nil or IsSecretVal(v) or type(v) ~= "number" then return fallback end
	return v
end

local function SafeStr(v, fallback)
	if v == nil or IsSecretVal(v) or type(v) ~= "string" then return fallback end
	return v
end

local AURA_LOWER_CACHE = {}
local AURA_LOWER_CACHE_COUNT = 0
local function GetLowerCached(str)
	if not str or str == "" then return "" end
	local low = AURA_LOWER_CACHE[str]
	if low ~= nil then return low end
	if AURA_LOWER_CACHE_COUNT > 500 then
		AURA_LOWER_CACHE = {}
		AURA_LOWER_CACHE_COUNT = 0
	end
	low = str:lower()
	AURA_LOWER_CACHE[str] = low
	AURA_LOWER_CACHE_COUNT = AURA_LOWER_CACHE_COUNT + 1
	return low
end

local function IsLegacyRankAura(a2, a3, a4)
	if type(a2) ~= "string" then return false end
	if a2:find("\\", 1, true) or a2:find("/", 1, true) then return false end
	if type(a3) == "number" then return true end
	if type(a3) == "string" and (a3:find("\\", 1, true) or a3:find("/", 1, true)) then return true end
	if a2 == "" and type(a4) == "number" then return true end
	local low = GetLowerCached(a2)
	if low:find("rank", 1, true) or low:find("rang", 1, true) then return true end
	return false
end

local function ScanUnitDebuff(unit, onlyDispellable)
	if not unit or not UnitExists or not UnitExists(unit) then return nil end
	local cfg = PluribusHealDecursive.config
	local best = nil
	local getDebuffData = C_UnitAuras and C_UnitAuras.GetDebuffDataByIndex
	local unitDebuffFn = (not getDebuffData) and UnitDebuff or nil
	if not getDebuffData and not unitDebuffFn then return nil end

	for i = 1, 40 do
		local name, icon, count, dispelType, duration, expirationTime
		if getDebuffData then
			local aura = getDebuffData(unit, i)
			if not aura then break end
			name = SafeStr(aura.name, nil)
			icon = IsSecretVal(aura.icon) and nil or aura.icon
			count = SafeNum(aura.applications, 0)
			dispelType = SafeStr(aura.dispelName, nil)
			duration = SafeNum(aura.duration, 0)
			expirationTime = SafeNum(aura.expirationTime, 0)
		else
			local a1, a2, a3, a4, a5, a6, a7 = unitDebuffFn(unit, i)
			if a1 == nil then break end
			local ic, cnt, dType, dur, exp
			if IsLegacyRankAura(a2, a3, a4) then
				ic, cnt, dType, dur, exp = a3, a4, a5, a6, a7
			else
				ic, cnt, dType, dur, exp = a2, a3, a4, a5, a6
			end
			name = SafeStr(a1, nil)
			icon = IsSecretVal(ic) and nil or ic
			count = SafeNum(cnt, 0)
			dispelType = SafeStr(dType, nil)
			duration = SafeNum(dur, 0)
			expirationTime = SafeNum(exp, 0)
		end

		if name or dispelType then
			local low = name and GetLowerCached(name) or ""
			local isIgnored = (low ~= "") and (DEFAULT_IGNORED_DEBUFFS[low] or (cfg.ignoredDebuffs and cfg.ignoredDebuffs[low]))
			if not isIgnored then
				local isPriority = (low ~= "") and (DEFAULT_PRIORITY_DEBUFFS[low] or (cfg.customDebuffs and cfg.customDebuffs[low]))
				local effType = isPriority and "Priority" or dispelType
				if effType and DEBUFF_COLORS[effType] then
					local canDispel = PluribusHealDecursive:CanPlayerDispel(dispelType)
					if isPriority or canDispel or not onlyDispellable then
						local prio = DEBUFF_PRIORITY[effType] or 9
						if canDispel then prio = prio - 10 end
						if isPriority then prio = prio - 20 end
						if not best or prio < best.prio then
							best = {
								name = name or effType,
								icon = icon,
								count = count or 0,
								dispelType = effType,
								duration = duration or 0,
								expirationTime = expirationTime or 0,
								canDispel = canDispel,
								isPriority = isPriority,
								prio = prio,
								color = DEBUFF_COLORS[effType],
							}
						end
					end
				end
			end
		end
	end
	return best
end
PluribusHealDecursive.ScanUnitDebuff = ScanUnitDebuff

-- Reusable scratch pool for ScanUnitHoTsAndMissingBuff (zero per-call table allocations)
local _scanHotPool = {
	{ tag = "", rem = 0, r = 0, g = 0, b = 0 },
	{ tag = "", rem = 0, r = 0, g = 0, b = 0 },
	{ tag = "", rem = 0, r = 0, g = 0, b = 0 },
}
local _scanHotOut = {}
local _hotPartsScratch = {}

local function ScanUnitHoTsAndMissingBuff(unit, checkMissingBuff)
	_scanHotOut[1] = nil
	_scanHotOut[2] = nil
	_scanHotOut[3] = nil
	local foundCount = 0
	local hasClassBuff = not checkMissingBuff
	if not unit or not UnitExists or not UnitExists(unit) then return _scanHotOut, false end
	local getBuffData = C_UnitAuras and C_UnitAuras.GetBuffDataByIndex
	local unitBuffFn = (not getBuffData) and UnitBuff or nil
	if not getBuffData and not unitBuffFn then return _scanHotOut, false end
	local now = GetTime()
	local activeBuffDef = checkMissingBuff and PluribusHealDecursive:GetActiveClassBuffDef() or nil
	local buffMatches = (activeBuffDef and activeBuffDef.match) or (checkMissingBuff and CLASS_RAID_BUFFS[PluribusHealDecursive:GetPlayerClass()]) or nil
	if not buffMatches then hasClassBuff = true end

	for i = 1, 40 do
		local name, expirationTime, spellId
		if getBuffData then
			local aura = getBuffData(unit, i)
			if not aura then break end
			name = SafeStr(aura.name, nil)
			expirationTime = SafeNum(aura.expirationTime, 0)
			spellId = SafeNum(aura.spellId, nil)
		else
			local a1, a2, a3, a4, _, a6, a7, _, _, a10, a11 = unitBuffFn(unit, i)
			if a1 == nil then break end
			local exp, sid
			if IsLegacyRankAura(a2, a3, a4) then
				exp, sid = a7, a11
			else
				exp, sid = a6, a10
			end
			name = SafeStr(a1, nil)
			expirationTime = SafeNum(exp, 0)
			spellId = SafeNum(sid, nil)
		end

		if name then
			if not hasClassBuff and buffMatches then
				local low = GetLowerCached(name)
				for _, pat in ipairs(buffMatches) do
					if low:find(pat, 1, true) then
						hasClassBuff = true
						break
					end
				end
			end
			if foundCount < 3 then
				for _, h in ipairs(HOT_SPELLS) do
					if (spellId and spellId == h.id) or name == h.en or name == h.de then
						local rem = (expirationTime > now) and math.ceil(expirationTime - now) or 0
						foundCount = foundCount + 1
						local slot = _scanHotPool[foundCount]
						slot.tag = h.tag
						slot.rem = rem
						slot.r = h.r
						slot.g = h.g
						slot.b = h.b
						_scanHotOut[foundCount] = slot
						break
					end
				end
			end
		end
	end
	return _scanHotOut, (not hasClassBuff)
end
PluribusHealDecursive.ScanUnitHoTsAndMissingBuff = ScanUnitHoTsAndMissingBuff

local NON_SPELL_BIND_ACTIONS = {
	target = true, ziel = true,
	menu = true, ["menü"] = true,
	focus = true, fokus = true,
	assist = true, ["unterstützen"] = true,
}

local PRIMARY_RANGE_SLOTS = { "Left-Click", "Right-Click", "Shift+Left", "Middle-Click" }

local function ExtractCastableSpellName(rawAction)
	if type(rawAction) ~= "string" then return nil end
	local s = rawAction:match("^%s*(.-)%s*$")
	if not s or s == "" then return nil end
	local low = s:lower()
	if NON_SPELL_BIND_ACTIONS[low] or low:sub(1, 5) == "item:" or low:sub(1, 6) == "macro:" then
		return nil
	end
	return s
end

local function GetPrimaryHealRangeSpell()
	if PluribusHealDecursive and PluribusHealDecursive._cachedPrimaryHealSpellValid then
		return PluribusHealDecursive._cachedPrimaryHealSpell
	end
	local resolved = nil
	local cfg = PluribusHealDecursive and PluribusHealDecursive.config
	local bindings = cfg and cfg.bindings
	if type(bindings) == "table" then
		for _, slotKey in ipairs(PRIMARY_RANGE_SLOTS) do
			local spell = ExtractCastableSpellName(bindings[slotKey])
			if spell then resolved = spell; break end
		end
	end
	if not resolved and cfg then
		resolved = ExtractCastableSpellName(cfg.cleansePrimary)
	end
	if not resolved and PluribusHealDecursive and PluribusHealDecursive.GetClassDefaults then
		local defs = PluribusHealDecursive:GetClassDefaults()
		if defs and type(defs.bindings) == "table" then
			for _, slotKey in ipairs(PRIMARY_RANGE_SLOTS) do
				local spell = ExtractCastableSpellName(defs.bindings[slotKey])
				if spell then resolved = spell; break end
			end
		end
	end
	if PluribusHealDecursive then
		PluribusHealDecursive._cachedPrimaryHealSpell = resolved
		PluribusHealDecursive._cachedPrimaryHealSpellValid = true
	end
	return resolved
end

local function IsUnitInHealRange(unit)
	if not unit or unit == "player" then return true end
	if UnitInRange then
		local ok, inRange, checked = pcall(UnitInRange, unit)
		if ok and not IsSecretVal(checked) and checked and not IsSecretVal(inRange) then
			return inRange == true
		end
	end
	local rangeSpell = GetPrimaryHealRangeSpell()
	if rangeSpell then
		if C_Spell and C_Spell.IsSpellInRange then
			local ok, res = pcall(C_Spell.IsSpellInRange, rangeSpell, unit)
			if ok and not IsSecretVal(res) and res ~= nil then
				return (res == true or res == 1)
			end
		elseif IsSpellInRange then
			local ok, res = pcall(IsSpellInRange, rangeSpell, unit)
			if ok and not IsSecretVal(res) and res ~= nil then
				return (res == 1 or res == true)
			end
		end
	end
	if not IsInCombat() and CheckInteractDistance then
		local ok, res = pcall(CheckInteractDistance, unit, 4)
		if ok and not IsSecretVal(res) and res ~= nil then return res == true end
	end
	return true
end

function PluribusHealDecursive:IsUnitInHealRange(unit)
	return IsUnitInHealRange(unit)
end

local function GetHealthGradientColor(pct)
	pct = math.max(0, math.min(1, pct or 1))
	if pct >= 0.5 then
		local t = (pct - 0.5) * 2
		return 0.96 - t * 0.72, 0.84, 0.20 + t * 0.14
	else
		local t = pct * 2
		return 0.92, 0.22 + t * 0.62, 0.22
	end
end

-- ============================================================================
-- Secure Attribute Binding (All 20 Slots + Special Actions + SmartCast Rez!)
-- ============================================================================
local function ApplyClickBind(btn, attrPrefix, btnIdx, rawAction, unit, allowSmartRez)
	local s = type(rawAction) == "string" and rawAction:match("^%s*(.-)%s*$") or ""
	local low = s:lower()

	-- Clear previous attrs on this slot first
	btn:SetAttribute(attrPrefix .. "spell" .. btnIdx, nil)
	btn:SetAttribute(attrPrefix .. "macro" .. btnIdx, nil)
	btn:SetAttribute(attrPrefix .. "macrotext" .. btnIdx, nil)
	btn:SetAttribute(attrPrefix .. "item" .. btnIdx, nil)

	if s == "" then
		if attrPrefix == "" and btnIdx == 1 then
			btn:SetAttribute("type1", "target")
		else
			btn:SetAttribute(attrPrefix .. "type" .. btnIdx, nil)
		end
		return
	end

	if low == "target" or low == "ziel" then
		btn:SetAttribute(attrPrefix .. "type" .. btnIdx, "target")
	elseif low == "menu" or low == "menü" then
		btn:SetAttribute(attrPrefix .. "type" .. btnIdx, "togglemenu")
	elseif low == "focus" or low == "fokus" then
		btn:SetAttribute(attrPrefix .. "type" .. btnIdx, "focus")
	elseif low == "assist" or low == "unterstützen" then
		btn:SetAttribute(attrPrefix .. "type" .. btnIdx, "assist")
	elseif low:sub(1, 5) == "item:" then
		local itemName = s:sub(6):match("^%s*(.-)%s*$")
		btn:SetAttribute(attrPrefix .. "type" .. btnIdx, "item")
		btn:SetAttribute(attrPrefix .. "item" .. btnIdx, itemName)
	elseif low:sub(1, 6) == "macro:" then
		local macroName = s:sub(7):match("^%s*(.-)%s*$")
		btn:SetAttribute(attrPrefix .. "type" .. btnIdx, "macro")
		btn:SetAttribute(attrPrefix .. "macro" .. btnIdx, macroName)
	else
		-- Spell cast (with optional SmartCast Out-of-Combat Auto-Resurrection on Left-Click!)
		local rezSpell = allowSmartRez and PluribusHealDecursive.config.smartCastRes and PluribusHealDecursive:GetClassResSpell() or nil
		if rezSpell and rezSpell ~= "" and unit and unit ~= "player" then
			btn:SetAttribute(attrPrefix .. "type" .. btnIdx, "macro")
			btn:SetAttribute(attrPrefix .. "macrotext" .. btnIdx, string.format("/cast [@%s,dead,nocombat] %s; [@%s] %s", unit, rezSpell, unit, s))
		else
			btn:SetAttribute(attrPrefix .. "type" .. btnIdx, "spell")
			btn:SetAttribute(attrPrefix .. "spell" .. btnIdx, s)
		end
	end
end

function PluribusHealDecursive:ApplyButtonSecureAttributes(tile, unit)
	if IsInCombat() then
		self.pendingRebuild = true
		return
	end
	local useKeyDown = (GetCVarBool and GetCVarBool("ActionButtonUseKeyDown")) and true or false
	tile:SetAttribute("useOnKeyDown", useKeyDown)
	tile:SetAttribute("unit", unit)

	local b = self.config.bindings or {}
	local c1 = self.config.cleansePrimary or ""
	local c2 = self.config.cleanseSecondary or ""

	for _, slot in ipairs(self.CLICK_SLOTS) do
		local action = b[slot.key]
		if self.config.compactMUF and slot.prefix == "" and slot.btn == 1 and c1 ~= "" then
			action = c1
		elseif self.config.compactMUF and slot.prefix == "" and slot.btn == 2 and c2 ~= "" then
			action = c2
		end
		local allowRez = (not self.config.compactMUF) and slot.prefix == "" and slot.btn == 1
		ApplyClickBind(tile, slot.prefix, slot.btn, action, unit, allowRez)
	end

	if tile.cleanseBtn then
		tile.cleanseBtn:SetAttribute("unit", unit)
		ApplyClickBind(tile.cleanseBtn, "", 1, c1, unit, false)
		ApplyClickBind(tile.cleanseBtn, "", 2, c2, unit, false)
	end
end

-- ============================================================================
-- Unit Roster Builder (Main Tanks, Private Tanks, Groups 1-8, Pets, Target/Focus, Sorting)
-- ============================================================================
local HEALER_CLASSES = { PRIEST = true, PALADIN = true, DRUID = true, SHAMAN = true }

local function AddUnitEntry(entries, seenUnits, privateTanks, unit, subGroup, raidRole, isPet, specialTag)
	if seenUnits[unit] then return end
	local isSelf = (UnitIsUnit and UnitIsUnit(unit, "player")) or (unit == "player")
	if isSelf and not specialTag and seenUnits.__playerAdded then return end
	seenUnits[unit] = true
	if isSelf and not specialTag then seenUnits.__playerAdded = true end
	local name = (UnitName and UnitName(unit)) or unit
	local short = tostring(name):gsub("%-.+$", "")
	local cls = "WARRIOR"
	if UnitClass then
		local _, c = UnitClass(unit)
		if c then cls = c end
	end
	local isPrivTank = privateTanks[short:lower()] ~= nil
	local assignedRole = (UnitGroupRolesAssigned and UnitGroupRolesAssigned(unit)) or nil
	local isTank = (raidRole == "MAINTANK" or raidRole == "MAINASSIST" or assignedRole == "TANK" or isPrivTank)
	local isHealer = (assignedRole == "HEALER") or (not isTank and not isPet and HEALER_CLASSES[cls])
	table.insert(entries, {
		unit = unit,
		name = short,
		class = cls,
		subGroup = subGroup or 1,
		isTank = isTank,
		isHealer = isHealer,
		isPet = isPet == true,
		isSelf = isSelf == true,
		specialTag = specialTag,
	})
end

local function BuildUnitEntries(cfg)
	local entries = {}
	local seenUnits = {}
	local privateTanks = cfg.privateTanks or {}
	local grpFilter = cfg.groupFilter or { true, true, true, true, true, true, true, true }

	local inRaid = (IsInRaid and IsInRaid()) or (GetNumRaidMembers and (GetNumRaidMembers() or 0) > 0)
	local inParty = (IsInGroup and IsInGroup()) or (GetNumPartyMembers and (GetNumPartyMembers() or 0) > 0)

	if inRaid then
		local n = (GetNumGroupMembers and GetNumGroupMembers()) or (GetNumRaidMembers and GetNumRaidMembers()) or 0
		for i = 1, math.min(40, n) do
			local u = "raid" .. i
			local _, _, subGroup, _, _, _, _, _, _, role = nil, nil, 1, nil, nil, nil, nil, nil, nil, nil
			if GetRaidRosterInfo then
				_, _, subGroup, _, _, _, _, _, _, role = GetRaidRosterInfo(i)
			end
			subGroup = subGroup or 1
			if grpFilter[subGroup] ~= false then
				AddUnitEntry(entries, seenUnits, privateTanks, u, subGroup, role, false)
				if cfg.showPets and UnitExists and UnitExists("raidpet" .. i) then
					AddUnitEntry(entries, seenUnits, privateTanks, "raidpet" .. i, subGroup, nil, true)
				end
			end
		end
		if not seenUnits.__playerAdded then
			AddUnitEntry(entries, seenUnits, privateTanks, "player", 1, nil, false)
		end
	elseif inParty then
		AddUnitEntry(entries, seenUnits, privateTanks, "player", 1, nil, false)
		if cfg.showPets and UnitExists and UnitExists("pet") then AddUnitEntry(entries, seenUnits, privateTanks, "pet", 1, nil, true) end
		for i = 1, 4 do
			if UnitExists and UnitExists("party" .. i) then
				AddUnitEntry(entries, seenUnits, privateTanks, "party" .. i, 1, nil, false)
				if cfg.showPets and UnitExists("partypet" .. i) then
					AddUnitEntry(entries, seenUnits, privateTanks, "partypet" .. i, 1, nil, true)
				end
			end
		end
	elseif cfg.showSolo then
		AddUnitEntry(entries, seenUnits, privateTanks, "player", 1, nil, false)
		if cfg.showPets and UnitExists and UnitExists("pet") then AddUnitEntry(entries, seenUnits, privateTanks, "pet", 1, nil, true) end
	end

	-- Optional Target & Focus special HealBot bars
	if cfg.showTarget then AddUnitEntry(entries, seenUnits, privateTanks, "target", 9, nil, false, "TGT") end
	if cfg.showFocus then AddUnitEntry(entries, seenUnits, privateTanks, "focus", 9, nil, false, "FOC") end

	-- Sorting
	local sortBy = cfg.sortBy or "group"
	table.sort(entries, function(a, b)
		if (a.specialTag ~= nil) ~= (b.specialTag ~= nil) then
			return a.specialTag == nil
		end
		if a.isPet ~= b.isPet then return not a.isPet end
		if cfg.showMainTanks and (a.isTank ~= b.isTank) then return a.isTank end
		if sortBy == "self_first" and (a.isSelf ~= b.isSelf) then return a.isSelf end
		if sortBy == "role" then
			local ra = a.isTank and 1 or (a.isHealer and 2 or 3)
			local rb = b.isTank and 1 or (b.isHealer and 2 or 3)
			if ra ~= rb then return ra < rb end
		elseif sortBy == "class" then
			if a.class ~= b.class then return a.class < b.class end
		elseif sortBy == "group" then
			if a.subGroup ~= b.subGroup then return a.subGroup < b.subGroup end
		end
		return (a.name or "") < (b.name or "")
	end)

	return entries
end
PluribusHealDecursive._BuildUnitEntries = BuildUnitEntries

-- ============================================================================
-- Secure Unit Tile Creation (Pure SecureUnitButtonTemplate — Zero Taint!)
-- ============================================================================
function PluribusHealDecursive:CreateUnitTile(parent, index)
	local useKeyDown = (GetCVarBool and GetCVarBool("ActionButtonUseKeyDown")) and true or false
	local okSec, tile = pcall(CreateFrame, "Button", "PluribusHealTile" .. index, parent, "SecureUnitButtonTemplate, SecureHandlerEnterLeaveTemplate")
	if not okSec or not tile then
		tile = CreateFrame("Button", "PluribusHealTile" .. index, parent, "SecureUnitButtonTemplate")
	end
	tile:RegisterForClicks("AnyDown", "AnyUp")
	tile:SetAttribute("useOnKeyDown", useKeyDown)
	-- Override global WoW keybindings (like Auto-Run on BUTTON4) while hovering this unit tile — 100% combat-safe & taint-free!
	tile:SetAttribute("_onenter", [[
		local name = self:GetName()
		if not name then return end
		self:SetBindingClick(true, "BUTTON4", name, "Button4")
		self:SetBindingClick(true, "SHIFT-BUTTON4", name, "Button4")
		self:SetBindingClick(true, "CTRL-BUTTON4", name, "Button4")
		self:SetBindingClick(true, "ALT-BUTTON4", name, "Button4")
		self:SetBindingClick(true, "BUTTON5", name, "Button5")
		self:SetBindingClick(true, "SHIFT-BUTTON5", name, "Button5")
		self:SetBindingClick(true, "CTRL-BUTTON5", name, "Button5")
		self:SetBindingClick(true, "ALT-BUTTON5", name, "Button5")
	]])
	tile:SetAttribute("_onleave", [[
		self:ClearBindings()
	]])
	tile:SetAttribute("_onhide", [[
		self:ClearBindings()
	]])

	local borderTex = tile:CreateTexture(nil, "BACKGROUND", nil, -2)
	borderTex:SetAllPoints(tile)
	borderTex:SetColorTexture(0.22, 0.30, 0.42, 0.92)
	tile._borderTex = borderTex

	local fillTex = tile:CreateTexture(nil, "BACKGROUND", nil, -1)
	fillTex:SetPoint("TOPLEFT", tile, "TOPLEFT", 1, -1)
	fillTex:SetPoint("BOTTOMRIGHT", tile, "BOTTOMRIGHT", -1, 1)
	fillTex:SetColorTexture(0.08, 0.11, 0.16, 0.96)
	tile._fillTex = fillTex

	-- Health StatusBar
	local hpBar = CreateFrame("StatusBar", nil, tile)
	hpBar:SetPoint("TOPLEFT", tile, "TOPLEFT", 2, -2)
	hpBar:SetPoint("BOTTOMRIGHT", tile, "BOTTOMRIGHT", -2, 6)
	hpBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
	hpBar:SetMinMaxValues(0, 100)
	hpBar:SetValue(100)
	tile.hpBar = hpBar

	local hpBg = hpBar:CreateTexture(nil, "BACKGROUND")
	hpBg:SetAllPoints(hpBar)
	hpBg:SetColorTexture(0.05, 0.07, 0.10, 0.95)

	-- Mana / Power Bar along the bottom (4px)
	local pwrBar = CreateFrame("StatusBar", nil, tile)
	pwrBar:SetPoint("BOTTOMLEFT", tile, "BOTTOMLEFT", 2, 2)
	pwrBar:SetPoint("BOTTOMRIGHT", tile, "BOTTOMRIGHT", -2, 2)
	pwrBar:SetHeight(4)
	pwrBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
	pwrBar:SetMinMaxValues(0, 100)
	pwrBar:SetValue(100)
	pwrBar:SetStatusBarColor(0.18, 0.56, 0.96, 0.95)
	tile.pwrBar = pwrBar

	-- Incoming Heal Prediction Overlay
	local incTex = hpBar:CreateTexture(nil, "ARTWORK")
	incTex:SetPoint("TOPLEFT", hpBar:GetStatusBarTexture(), "TOPRIGHT", 0, 0)
	incTex:SetPoint("BOTTOMLEFT", hpBar:GetStatusBarTexture(), "BOTTOMRIGHT", 0, 0)
	incTex:SetWidth(0)
	incTex:SetColorTexture(0.30, 0.96, 0.60, 0.55)
	incTex:Hide()
	tile.incTex = incTex

	local overlay = CreateFrame("Frame", nil, hpBar)
	overlay:SetAllPoints(hpBar)
	overlay:SetFrameLevel(hpBar:GetFrameLevel() + 2)

	-- Raid Target Icon (Skull/Cross/Star/etc.)
	local raidIcon = overlay:CreateTexture(nil, "OVERLAY")
	raidIcon:SetSize(13, 13)
	raidIcon:SetPoint("TOPLEFT", overlay, "TOPLEFT", 2, -2)
	raidIcon:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcons")
	raidIcon:Hide()
	tile.raidIcon = raidIcon

	local nameLbl = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	nameLbl:SetPoint("TOPLEFT", overlay, "TOPLEFT", 4, -2)
	nameLbl:SetPoint("RIGHT", overlay, "RIGHT", -22, 0)
	nameLbl:SetJustifyH("LEFT")
	if nameLbl.SetWordWrap then nameLbl:SetWordWrap(false) end
	tile.nameLbl = nameLbl

	local hpLbl = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	hpLbl:SetPoint("BOTTOMLEFT", overlay, "BOTTOMLEFT", 4, 2)
	hpLbl:SetJustifyH("LEFT")
	tile.hpLbl = hpLbl

	local hotLbl = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	hotLbl:SetPoint("BOTTOMRIGHT", overlay, "BOTTOMRIGHT", -3, 2)
	hotLbl:SetJustifyH("RIGHT")
	tile.hotLbl = hotLbl

	-- Dedicated 1-Click Decursive Cleanse Corner Button
	local cBtn = CreateFrame("Button", "PluribusDecursiveSquare" .. index, overlay, "SecureActionButtonTemplate")
	cBtn:SetSize(20, 18)
	cBtn:SetPoint("TOPRIGHT", overlay, "TOPRIGHT", -1, -1)
	cBtn:RegisterForClicks(useKeyDown and "LeftButtonDown" or "LeftButtonUp", useKeyDown and "RightButtonDown" or "RightButtonUp")
	local cBorder = cBtn:CreateTexture(nil, "BACKGROUND", nil, -2)
	cBorder:SetAllPoints(cBtn)
	cBorder:SetColorTexture(0.25, 0.72, 0.98, 0.95)
	cBtn._borderTex = cBorder
	local cFill = cBtn:CreateTexture(nil, "BACKGROUND", nil, -1)
	cFill:SetPoint("TOPLEFT", cBtn, "TOPLEFT", 1, -1)
	cFill:SetPoint("BOTTOMRIGHT", cBtn, "BOTTOMRIGHT", -1, 1)
	cFill:SetColorTexture(0.08, 0.14, 0.24, 0.95)
	cBtn._fillTex = cFill
	local cTxt = cBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	cTxt:SetPoint("CENTER")
	cTxt:SetText("M")
	cBtn.txt = cTxt
	cBtn:SetScript("OnEnter", function(selfBtn)
		if GameTooltip then
			GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
			GameTooltip:AddLine("|cff38bdf8Decursive 1-Klick Cleanse|r", 1, 1, 1)
			if selfBtn._debuffInfo then
				local d = selfBtn._debuffInfo
				GameTooltip:AddLine(string.format("%s%s (%s)|r", d.color.hex, tostring(d.name or "Debuff"), tostring(d.dispelType)), 1, 1, 1)
			end
			local c1 = PluribusHealDecursive.config.cleansePrimary or ""
			local c2 = PluribusHealDecursive.config.cleanseSecondary or ""
			if c1 ~= "" then GameTooltip:AddDoubleLine("Linksklick:", "|cff4ade80" .. c1 .. "|r", 0.75, 0.82, 0.90, 1, 1, 1) end
			if c2 ~= "" then GameTooltip:AddDoubleLine("Rechtsklick:", "|cff38bdf8" .. c2 .. "|r", 0.75, 0.82, 0.90, 1, 1, 1) end
			GameTooltip:Show()
		end
	end)
	cBtn:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	cBtn:Hide()
	tile.cleanseBtn = cBtn

	-- IMPORTANT: HookScript (never SetScript!) so SecureHandlerEnterLeaveTemplate's _onenter/_onleave stays intact!
	tile:HookScript("OnEnter", function(selfTile)
		local u = selfTile.unit
		if not u or not GameTooltip then return end
		GameTooltip:SetOwner(selfTile, "ANCHOR_RIGHT")
		local n = selfTile._testName or (UnitName and UnitName(u)) or u
		GameTooltip:AddLine("|cffffffff" .. tostring(n) .. "|r", 1, 1, 1)
		if selfTile._debuffInfo then
			local d = selfTile._debuffInfo
			GameTooltip:AddLine(string.format("Debuff: %s%s [%s]|r", d.color.hex, tostring(d.name), tostring(d.dispelType)), 1, 1, 1)
		end
		local b = PluribusHealDecursive.config.bindings or {}
		local shown = 0
		for _, slot in ipairs(PluribusHealDecursive.CLICK_SLOTS) do
			local sp = b[slot.key]
			if sp and sp ~= "" and shown < 8 then
				GameTooltip:AddDoubleLine(slot.label .. ":", "|cff4ade80" .. sp .. "|r", 0.75, 0.82, 0.90, 1, 1, 1)
				shown = shown + 1
			end
		end
		GameTooltip:Show()
	end)
	tile:HookScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)

	tile:Hide()
	return tile
end

function PluribusHealDecursive:CreateGridFrame()
	if self.gridFrame then return self.gridFrame end
	local UI = _G.PluribusUIFramework

	local f = CreateFrame("Frame", "PluribusHealDecursiveGrid", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	f:SetSize(240, 80)
	local pt = self.config.point or { "BOTTOMLEFT", 24, 210 }
	f:SetPoint(pt[1] or "BOTTOMLEFT", UIParent, pt[1] or "BOTTOMLEFT", pt[2] or 24, pt[3] or 210)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:SetClampedToScreen(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(selfF)
		if IsInCombat() then return end
		if not PluribusHealDecursive.config.locked then selfF:StartMoving() end
	end)
	f:SetScript("OnDragStop", function(selfF)
		if IsInCombat() then return end
		selfF:StopMovingOrSizing()
		local p, _, _, x, y = selfF:GetPoint()
		PluribusHealDecursive.config.point = { p or "CENTER", math.floor(x or 0), math.floor(y or 0) }
		PluribusHealDecursive:SaveConfig()
	end)
	local pal = UI and UI.palette
	if pal then
		UI:ApplyBackdrop(f, pal.bg[1], pal.bg[2], pal.bg[3], 0.94, pal.border[1], pal.border[2], pal.border[3], 0.92)
	else
		UI:ApplyBackdrop(f, 0.06, 0.08, 0.12, 0.94, 0.22, 0.30, 0.42, 0.92)
	end

	local hdr = UI:CreateLabel(f, "|cff38bdf8HealBot + Decursive|r", 1, 1, 1, "GameFontHighlightSmall")
	hdr:SetPoint("TOPLEFT", f, "TOPLEFT", 7, -5)
	f.hdr = hdr

	local closeBtn = UI:CreateButton(f, "x", 16, 15, function()
		if IsInCombat() then return end
		if PluribusHealDecursive.testBarCount > 0 then
			PluribusHealDecursive:SetTestBars(0)
			return
		end
		PluribusHealDecursive:SetDisplayMode("off")
	end)
	closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -3)

	local cfgBtn = UI:CreateButton(f, "Cfg", 28, 15, function()
		if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
			_G.PluribusMainFrame:OpenToTab("HealBot")
		end
	end)
	cfgBtn:SetPoint("RIGHT", closeBtn, "LEFT", -3, 0)

	local mufBtn = UI:CreateButton(f, "MUF", 32, 15, function()
		PluribusHealDecursive:ToggleCompactMUF()
	end)
	mufBtn:SetPoint("RIGHT", cfgBtn, "LEFT", -3, 0)
	f.mufBtn = mufBtn

	-- Combat-safe 1-Click Smart Buff SecureActionButton + Class Buff Cycle Button
	local buffList = self:GetClassBuffList()
	if #buffList > 0 then
		local rightAnchor = mufBtn
		if #buffList > 1 then
			local cycBtn = UI:CreateButton(f, "*", 16, 15, function()
				PluribusHealDecursive:CycleClassBuff()
			end)
			cycBtn:SetPoint("RIGHT", rightAnchor, "LEFT", -3, 0)
			cycBtn:HookScript("OnEnter", function(selfB)
				if GameTooltip then
					local curDef = PluribusHealDecursive:GetActiveClassBuffDef()
					GameTooltip:SetOwner(selfB, "ANCHOR_TOP")
					GameTooltip:SetText("|cff38bdf8Buff wechseln|r")
					GameTooltip:AddLine("Aktiv: |cfffbbf24" .. tostring(PluribusHealDecursive:ResolveBuffSpellName(curDef, false)) .. "|r", 1, 1, 1)
					GameTooltip:AddLine("Klicken zum Durchschalten aller Klassen-Buffs.", 0.78, 0.86, 0.94)
					GameTooltip:Show()
				end
			end)
			cycBtn:HookScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
			f.buffCycleBtn = cycBtn
			rightAnchor = cycBtn
		end

		local buffBtn = CreateFrame("Button", "PluribusHealBotSmartBuffBtn", f, "SecureActionButtonTemplate")
		buffBtn:SetSize(64, 15)
		buffBtn:SetPoint("RIGHT", rightAnchor, "LEFT", -3, 0)
		local useKD = (GetCVarBool and GetCVarBool("ActionButtonUseKeyDown")) and true or false
		buffBtn:RegisterForClicks("AnyDown", "AnyUp")
		buffBtn:SetAttribute("useOnKeyDown", useKD)
		local bBg = buffBtn:CreateTexture(nil, "BACKGROUND")
		bBg:SetAllPoints(buffBtn)
		if bBg.SetColorTexture then bBg:SetColorTexture(0.10, 0.24, 0.36, 0.94)
		else bBg:SetTexture("Interface\\Buttons\\WHITE8X8"); bBg:SetVertexColor(0.10, 0.24, 0.36, 0.94) end
		buffBtn._bg = bBg
		local bTxt = buffBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		bTxt:SetPoint("CENTER", 0, 0)
		bTxt:SetText("|cff4ade80Buff|r")
		buffBtn.txt = bTxt
		buffBtn:SetScript("OnEnter", function(selfB)
			if GameTooltip then
				local curDef = PluribusHealDecursive:GetActiveClassBuffDef()
				local spName = PluribusHealDecursive:ResolveBuffSpellName(curDef, (selfB._missingCount or 0) >= 3)
				GameTooltip:SetOwner(selfB, "ANCHOR_TOP")
				GameTooltip:SetText("|cff38bdf8HealBot 1-Klick Buffen|r")
				GameTooltip:AddLine("Zauber: |cfffbbf24" .. tostring(spName or "-") .. "|r", 1, 1, 1)
				if (selfB._missingCount or 0) > 0 then
					GameTooltip:AddLine(string.format("Fehlend: |cfffbbf24%d Spieler|r (Nächstes Ziel: %s)", selfB._missingCount, tostring(selfB._nextTargetName or "-")), 0.92, 0.94, 0.98)
				else
					GameTooltip:AddLine("|cff4ade80Alle Spieler in Reichweite sind gebufft!|r", 0.6, 1, 0.7)
				end
				GameTooltip:Show()
			end
		end)
		buffBtn:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		f.buffBtn = buffBtn
	end

	for i = 1, MAX_TILES do
		self.unitButtons[i] = self:CreateUnitTile(f, i)
	end

	if UI and UI.MakeResizable then
		UI:MakeResizable(f, {
			storageKey = "PluribusHealDecursiveGrid",
			blockInCombat = true,
			minWidth = 220,
			minHeight = 64,
			maxWidth = 1100,
			maxHeight = 760,
			onResize = function(newW, newH, isFinal)
				if not isFinal or IsInCombat() then return end
				if PluribusHealDecursive.config.compactMUF then return end
				local cols = math.max(1, math.min(10, tonumber(PluribusHealDecursive.config.columns) or 5))
				local shownCnt = 0
				for j = 1, MAX_TILES do
					if PluribusHealDecursive.unitButtons[j] and PluribusHealDecursive.unitButtons[j]:IsShown() then
						shownCnt = shownCnt + 1
					end
				end
				if shownCnt <= 0 then return end
				local actCols = math.min(shownCnt, cols)
				local rows = math.max(1, math.ceil(shownCnt / cols))
				local tileW = math.max(76, math.min(220, math.floor((newW - 12 - math.max(0, actCols - 1) * 4) / actCols)))
				local tileH = math.max(30, math.min(92, math.floor((newH - 34 - math.max(0, rows - 1) * 4) / rows)))
				PluribusHealDecursive.config.frameWidth = tileW
				PluribusHealDecursive.config.frameHeight = tileH
				PluribusHealDecursive:SaveConfig()
				PluribusHealDecursive:RebuildLayout()
			end,
		})
	end

	local accum = 0
	f:SetScript("OnUpdate", function(_, elapsed)
		accum = accum + (elapsed or 0)
		if accum >= 0.18 then
			accum = 0
			PluribusHealDecursive:UpdateAllTilesVisuals()
		end
	end)

	f:Hide()
	self.gridFrame = f
	return f
end

function PluribusHealDecursive:UpdateSmartBuffButton(missingList)
	local f = self.gridFrame
	if not f or not f.buffBtn then return end
	local btn = f.buffBtn
	local curDef = self:GetActiveClassBuffDef()
	if not curDef then
		if not IsInCombat() then
			btn:Hide()
		end
		return
	end
	if not btn:IsShown() and not IsInCombat() then
		btn:Show()
	end
	local list = missingList or {}
	local cnt = #list
	btn._missingCount = cnt
	local first = list[1]
	btn._nextTargetName = first and first.name or nil

	if cnt > 0 then
		btn.txt:SetText(string.format("|cfffbbf24Buff(%d)|r", cnt))
		if btn._bg then
			if btn._bg.SetColorTexture then btn._bg:SetColorTexture(0.42, 0.24, 0.06, 0.96)
			else btn._bg:SetVertexColor(0.42, 0.24, 0.06, 0.96) end
		end
	else
		btn.txt:SetText("|cff4ade80" .. tostring(curDef.label or "Buff"):sub(1, 6) .. "|r")
		if btn._bg then
			if btn._bg.SetColorTexture then btn._bg:SetColorTexture(0.08, 0.26, 0.18, 0.92)
			else btn._bg:SetVertexColor(0.08, 0.26, 0.18, 0.92) end
		end
	end

	-- Secure attribute updates strictly outside combat lockdown!
	if not IsInCombat() then
		local targetUnit = curDef.selfOnly and "player" or ((first and first.unit) or "player")
		local spellName = self:ResolveBuffSpellName(curDef, cnt >= 3)
		if spellName and spellName ~= "" then
			btn:SetAttribute("type", "spell")
			btn:SetAttribute("type1", "spell")
			btn:SetAttribute("unit", targetUnit)
			btn:SetAttribute("unit1", targetUnit)
			btn:SetAttribute("spell", spellName)
			btn:SetAttribute("spell1", spellName)
		end
	else
		self.pendingRebuild = true
	end
end

function PluribusHealDecursive:RequestRebuild()
	self:InvalidatePrimaryHealRangeSpell()
	if IsInCombat() then
		self.pendingRebuild = true
		return
	end
	self:RebuildLayout()
end

local TEST_CLASSES = { "WARRIOR", "PALADIN", "PRIEST", "DRUID", "SHAMAN", "MAGE", "WARLOCK", "ROGUE", "HUNTER" }

function PluribusHealDecursive:RebuildLayout()
	if IsInCombat() then
		self.pendingRebuild = true
		return
	end
	self.pendingRebuild = false
	local f = self:CreateGridFrame()
	local mode = self:GetDisplayMode()
	if self.testBarCount <= 0 then
		if mode == "off" then
			f:Hide()
			return
		end
		if mode == "group" and not self:IsInGroupOrRaid() then
			f:Hide()
			return
		end
	end

	local entries = {}
	if self.testBarCount > 0 then
		for i = 1, math.min(MAX_TILES, self.testBarCount) do
			table.insert(entries, {
				unit = "player",
				isTest = true,
				testIdx = i,
				name = (i == 1 and "MainTank") or (i == 2 and "OffTank") or ("Raid" .. i),
				class = TEST_CLASSES[((i - 1) % #TEST_CLASSES) + 1],
				isTank = (i <= 2),
				isHealer = (i == 3 or i == 4),
			})
		end
	else
		entries = BuildUnitEntries(self.config)
	end

	if #entries == 0 then
		f:Hide()
		return
	end

	local compact = self.config.compactMUF == true
	local showPwr = (not compact) and (self.config.showPowerBar ~= false)
	local w = compact and 38 or (tonumber(self.config.frameWidth) or 118)
	local h = compact and 34 or (tonumber(self.config.frameHeight) or 46)
	local cols = compact and math.max(5, math.min(10, tonumber(self.config.columns) or 5)) or math.max(1, math.min(10, tonumber(self.config.columns) or 5))
	local gap = 4
	local pad = 6
	local headerH = 22

	local actualCols = math.min(#entries, cols)
	local rows = math.ceil(#entries / cols)
	local gridW = math.max(256, pad * 2 + actualCols * w + math.max(0, actualCols - 1) * gap)
	local gridH = headerH + pad + rows * h + math.max(0, rows - 1) * gap + pad

	f:SetScale(tonumber(self.config.scale) or 1.0)
	f:SetSize(gridW, gridH)
	if f.hdr then
		if self.testBarCount > 0 then
			f.hdr:SetText("|cfffbbf24HealBot TEST (" .. self.testBarCount .. ")|r")
		else
			f.hdr:SetText(compact and "|cffa855f7MUF|r" or "|cff38bdf8HealBot|r")
		end
	end
	if f.mufBtn and f.mufBtn.SetActiveState then f.mufBtn:SetActiveState(compact) end

	for i = 1, MAX_TILES do
		local tile = self.unitButtons[i]
		local entry = entries[i]
		if entry then
			local col = (i - 1) % cols
			local row = math.floor((i - 1) / cols)
			tile.unit = entry.unit
			tile._entry = entry
			tile._testName = entry.isTest and entry.name or nil
			tile:ClearAllPoints()
			tile:SetSize(w, h)
			tile:SetPoint("TOPLEFT", f, "TOPLEFT", pad + col * (w + gap), -(headerH + row * (h + gap)))
			self:ApplyButtonSecureAttributes(tile, entry.unit)

			tile.hpBar:ClearAllPoints()
			tile.hpBar:SetPoint("TOPLEFT", tile, "TOPLEFT", 2, -2)
			tile.hpBar:SetPoint("BOTTOMRIGHT", tile, "BOTTOMRIGHT", -2, showPwr and 6 or 2)
			tile.pwrBar:SetShown(showPwr)

			if compact then
				tile.hpLbl:Hide()
				tile.hotLbl:Hide()
				tile.cleanseBtn:Hide()
				tile.raidIcon:Hide()
				tile._nameOffset = nil
				tile.nameLbl:ClearAllPoints()
				tile.nameLbl:SetPoint("CENTER", tile.hpBar, "CENTER", 0, 0)
				tile.nameLbl:SetJustifyH("CENTER")
			else
				tile.hpLbl:Show()
				tile.hotLbl:Show()
				tile._nameOffset = 4
				tile.nameLbl:ClearAllPoints()
				tile.nameLbl:SetPoint("TOPLEFT", tile.hpBar, "TOPLEFT", 4, -2)
				tile.nameLbl:SetPoint("RIGHT", tile.hpBar, "RIGHT", -22, 0)
				tile.nameLbl:SetJustifyH("LEFT")
			end
			tile:Show()
		else
			tile.unit = nil
			tile._entry = nil
			tile._testName = nil
			tile:Hide()
		end
	end

	f:Show()
	self:UpdateAllTilesVisuals()
end

-- ============================================================================
-- 100% Combat-Safe Visual Refresh
-- ============================================================================
function PluribusHealDecursive:UpdateAllTilesVisuals()
	if not self.gridFrame or not self.gridFrame:IsVisible() then return end
	local UI = _G.PluribusUIFramework
	local cfg = self.config
	local compact = cfg.compactMUF == true
	local anyNewDebuff = false
	local currentAfflicted = {}
	local missingBuffUnits = {}
	local now = GetTime and GetTime() or 0
	if self.readyCheckActive and now > (self.readyCheckExpires or 0) then
		self.readyCheckActive = false
	end

	for i = 1, MAX_TILES do
		local tile = self.unitButtons[i]
		local entry = tile and tile._entry
		local unit = tile and tile.unit
		if entry and unit and tile:IsVisible() then
			if entry.isTest and self.testBarCount > 0 then
				-- Rich simulated Test Bars preview
				local idx = entry.testIdx or i
				local pct = ((idx % 5) == 1 and 0.58) or ((idx % 5) == 3 and 0.42) or ((idx % 5) == 4 and 0.84) or 1.0
				local cr, cg, cb = UI:GetClassColor(entry.class)
				if cfg.barColorMode == "health" then cr, cg, cb = GetHealthGradientColor(pct)
				elseif cfg.barColorMode == "dark" then cr, cg, cb = 0.16, 0.22, 0.30 end
				tile.hpBar:SetMinMaxValues(0, 100)
				tile.hpBar:SetValue(math.floor(pct * 100))
				tile.hpBar:SetStatusBarColor(cr * 0.85, cg * 0.85, cb * 0.85, 0.95)
				if tile.pwrBar:IsShown() then
					tile.pwrBar:SetMinMaxValues(0, 100)
					tile.pwrBar:SetValue((idx % 3 == 0) and 45 or 85)
					local pc = POWER_COLORS[entry.class == "WARRIOR" and 1 or (entry.class == "ROGUE" and 3 or 0)]
					tile.pwrBar:SetStatusBarColor(pc[1], pc[2], pc[3], 0.95)
				end
				tile._borderTex:SetColorTexture((idx == 1) and 0.98 or ((idx == 2) and 0.22 or 0.22), (idx == 1) and 0.22 or ((idx == 2) and 0.74 or 0.30), (idx == 1) and 0.22 or ((idx == 2) and 0.98 or 0.42), 0.95)
				local roleTag = (cfg.showRoleIcons and entry.isTank) and "|cfffbbf24[T]|r " or ((cfg.showRoleIcons and entry.isHealer) and "|cff4ade80[H]|r " or "")
				tile.nameLbl:SetText(compact and entry.name:sub(1, 3) or (roleTag .. entry.name))
				if not compact then
					tile.hpLbl:SetText(pct < 1 and string.format("|cfffbbf24%d%%|r", math.floor(pct * 100)) or "|cff4ade80100%|r")
					tile.hotLbl:SetText((idx == 1) and "|cff4ade80R9 S|r" or ((idx == 3) and "|cfffbbf24B|r" or ""))
					local wantOff = 4
					if tile.raidIcon then
						if cfg.showRaidIcons and idx == 1 and SetRaidTargetIconTexture then
							SetRaidTargetIconTexture(tile.raidIcon, 6) -- Square on MT
							tile.raidIcon:Show()
							wantOff = 17
						else
							tile.raidIcon:Hide()
						end
					end
					if tile._nameOffset ~= wantOff then
						tile._nameOffset = wantOff
						tile.nameLbl:SetPoint("TOPLEFT", tile.hpBar, "TOPLEFT", wantOff, -2)
					end
					if tile.cleanseBtn and not IsInCombat() then
						if idx == 2 and cfg.highlightDebuffs then
							tile.cleanseBtn._fillTex:SetColorTexture(0.14, 0.48, 0.64, 1)
							tile.cleanseBtn._borderTex:SetColorTexture(0.22, 0.74, 0.98, 1)
							tile.cleanseBtn.txt:SetText("M8")
							tile.cleanseBtn:SetAlpha(1.0)
							tile.cleanseBtn:Show()
						else
							tile.cleanseBtn:Hide()
						end
					end
				end
				tile:SetAlpha((idx % 7 == 0) and 0.44 or 1.0)
			elseif UnitExists and UnitExists(unit) then
				local rawHp, rawMaxHp, pctF, hpIsSecret
				if _G.PluribusUtils and _G.PluribusUtils.SafeUnitHealth then
					rawHp, rawMaxHp, pctF, hpIsSecret = _G.PluribusUtils:SafeUnitHealth(unit)
				else
					rawHp = (UnitHealth and UnitHealth(unit)) or 1
					rawMaxHp = (UnitHealthMax and UnitHealthMax(unit)) or 1
					hpIsSecret = IsSecretVal(rawHp) or IsSecretVal(rawMaxHp)
					if not hpIsSecret then
						local sm = math.max(1, SafeNum(rawMaxHp, 1))
						pctF = math.max(0, math.min(1, SafeNum(rawHp, 1) / sm))
					end
				end
				local hp = (not hpIsSecret) and SafeNum(rawHp, 1) or nil
				local maxHp = (not hpIsSecret) and math.max(1, SafeNum(rawMaxHp, 1)) or nil
				local pct = pctF and math.floor(pctF * 100 + 0.5) or nil

				local rawDead = UnitIsDeadOrGhost and UnitIsDeadOrGhost(unit)
				local isDead = (not IsSecretVal(rawDead)) and (rawDead == true) or false
				local rawConn = UnitIsConnected and UnitIsConnected(unit)
				local isOffline = (rawConn ~= nil and not IsSecretVal(rawConn)) and (not rawConn) or false
				local rawName = UnitName and UnitName(unit)
				local uName = SafeStr(rawName, unit)
				local cls = "WARRIOR"
				if UnitClass then
					local _, c = UnitClass(unit)
					c = SafeStr(c, nil)
					if c then cls = c end
				end
				local cr, cg, cb = UI:GetClassColor(cls)

				-- Debuff Scan
				local debuff = cfg.highlightDebuffs and ScanUnitDebuff(unit, cfg.onlyDispellable ~= false) or nil
				tile._debuffInfo = debuff
				if debuff then
					local key = unit .. ":" .. tostring(debuff.name)
					currentAfflicted[key] = true
					if (debuff.canDispel or debuff.isPriority) and not self.knownAfflicted[key] then
						anyNewDebuff = true
					end
				end

				-- Health Bar Color Mode (C-side SetMinMaxValues/SetValue accepts secret numbers natively!)
				if hpIsSecret then
					pcall(tile.hpBar.SetMinMaxValues, tile.hpBar, 0, rawMaxHp)
					pcall(tile.hpBar.SetValue, tile.hpBar, isDead and 0 or rawHp)
				else
					tile.hpBar:SetMinMaxValues(0, maxHp)
					tile.hpBar:SetValue(isDead and 0 or hp)
				end
				if isOffline then
					tile.hpBar:SetStatusBarColor(0.32, 0.36, 0.42, 0.85)
				elseif isDead then
					tile.hpBar:SetStatusBarColor(0.28, 0.14, 0.16, 0.90)
				elseif compact and debuff then
					tile.hpBar:SetStatusBarColor(debuff.color.r, debuff.color.g, debuff.color.b, 1)
				elseif cfg.barColorMode == "health" then
					local gr, gg, gb = GetHealthGradientColor(pctF or 1.0)
					tile.hpBar:SetStatusBarColor(gr, gg, gb, 0.95)
				elseif cfg.barColorMode == "dark" then
					tile.hpBar:SetStatusBarColor(0.16, 0.22, 0.30, 0.96)
				else
					tile.hpBar:SetStatusBarColor(cr * 0.85, cg * 0.85, cb * 0.85, 0.95)
				end

				-- Power / Mana Bar (secret-safe)
				if tile.pwrBar:IsShown() then
					local pType = SafeNum(UnitPowerType and UnitPowerType(unit), 0)
					local rawP, rawMaxP, _, pIsSecret
					if _G.PluribusUtils and _G.PluribusUtils.SafeUnitPower then
						rawP, rawMaxP, _, pIsSecret = _G.PluribusUtils:SafeUnitPower(unit, pType)
					else
						rawP = (UnitPower and UnitPower(unit, pType)) or (UnitMana and UnitMana(unit)) or 0
						rawMaxP = (UnitPowerMax and UnitPowerMax(unit, pType)) or (UnitManaMax and UnitManaMax(unit)) or 1
						pIsSecret = IsSecretVal(rawP) or IsSecretVal(rawMaxP)
					end
					local pc = POWER_COLORS[pType] or POWER_COLORS[0]
					if pIsSecret then
						pcall(tile.pwrBar.SetMinMaxValues, tile.pwrBar, 0, rawMaxP)
						pcall(tile.pwrBar.SetValue, tile.pwrBar, isDead and 0 or rawP)
					else
						tile.pwrBar:SetMinMaxValues(0, math.max(1, SafeNum(rawMaxP, 1)))
						tile.pwrBar:SetValue(isDead and 0 or SafeNum(rawP, 0))
					end
					tile.pwrBar:SetStatusBarColor(pc[1], pc[2], pc[3], 0.92)
				end

				-- Border Priority: LoS Alert > Priority/Debuff > Aggro > Normal
				local shortLow = tostring(uName or ""):gsub("%-.+$", ""):lower()
				local isLoS = cfg.showLoSAlerts ~= false and (self.losFlagged[shortLow] or 0) > now
				local hasAggro = false
				if cfg.showAggro and UnitThreatSituation then
					local okT, threat = pcall(UnitThreatSituation, unit)
					local safeThreat = okT and SafeNum(threat, nil) or nil
					hasAggro = (safeThreat ~= nil and safeThreat >= 2)
				end
				if tile._borderTex then
					if isLoS then
						tile._borderTex:SetColorTexture(1.0, 0.56, 0.08, 1)
					elseif debuff then
						tile._borderTex:SetColorTexture(debuff.color.r, debuff.color.g, debuff.color.b, 1)
					elseif hasAggro then
						tile._borderTex:SetColorTexture(0.98, 0.22, 0.22, 1)
					else
						tile._borderTex:SetColorTexture(0.22, 0.30, 0.42, 0.90)
					end
				end

				-- Incoming Heal Prediction Overlay (skip Lua width math if HP or incoming heal is secret)
				if cfg.showIncomingHeals and not compact and not isDead and not hpIsSecret and hp and maxHp and UnitGetIncomingHeals then
					local okInc, rawInc = pcall(UnitGetIncomingHeals, unit)
					local inc = okInc and SafeNum(rawInc, 0) or 0
					if inc > 0 and hp < maxHp then
						local barW = tile.hpBar:GetWidth() or 100
						local incW = math.min(barW * ((maxHp - hp) / maxHp), barW * (inc / maxHp))
						if incW > 1 then tile.incTex:SetWidth(incW); tile.incTex:Show() else tile.incTex:Hide() end
					else
						tile.incTex:Hide()
					end
				else
					tile.incTex:Hide()
				end

				-- Labels, Icons, HoTs & Missing Buffs
				if compact then
					tile.nameLbl:SetText(debuff and ("|cffffffff" .. debuff.color.tag .. "|r") or tostring(uName):sub(1, 3))
				else
					-- Raid Target Icon
					local rIdx = cfg.showRaidIcons and GetRaidTargetIndex and SafeNum(GetRaidTargetIndex(unit), nil) or nil
					local wantOff = 4
					if tile.raidIcon and rIdx and rIdx >= 1 and rIdx <= 8 and SetRaidTargetIconTexture then
						SetRaidTargetIconTexture(tile.raidIcon, rIdx)
						tile.raidIcon:Show()
						wantOff = 17
					else
						if tile.raidIcon then tile.raidIcon:Hide() end
					end
					if tile._nameOffset ~= wantOff then
						tile._nameOffset = wantOff
						tile.nameLbl:SetPoint("TOPLEFT", tile.hpBar, "TOPLEFT", wantOff, -2)
					end

					local prefix = ""
					if entry.specialTag then prefix = "|cff38bdf8[" .. entry.specialTag .. "]|r "
					elseif cfg.showRoleIcons and entry.isTank then prefix = "|cfffbbf24[T]|r "
					elseif cfg.showRoleIcons and entry.isHealer then prefix = "|cff4ade80[H]|r " end
					if self.readyCheckActive and cfg.showReadyCheck and GetReadyCheckStatus then
						local rc = SafeStr(GetReadyCheckStatus(unit), nil)
						if rc == "ready" then prefix = "|cff4ade80[OK]|r "
						elseif rc == "notready" then prefix = "|cfff87171[X]|r "
						elseif rc == "waiting" then prefix = "|cfffbbf24?|r " end
					end

					local _, _, _, nameHex = UI:GetClassColor(cls)
					local nmColor = (cfg.barColorMode == "dark" and nameHex) or "|cffffffff"
					tile.nameLbl:SetText(prefix .. nmColor .. tostring(uName):sub(1, 11) .. "|r")

					-- HP Text Format (with Healer LoS Sightline override & secret-value safety)
					local rawRez = isDead and UnitHasIncomingResurrection and UnitHasIncomingResurrection(unit)
					local hasRez = (not IsSecretVal(rawRez)) and (rawRez == true) or false
					if isLoS then
						tile.hpLbl:SetText("|cfff97316LoS! Sichtlinie|r")
					elseif isOffline then
						tile.hpLbl:SetText("|cff94a3b8Offline|r")
					elseif isDead then
						tile.hpLbl:SetText(hasRez and "|cff4ade80+Rez...|r" or "|cfff87171Tot|r")
					elseif cfg.hpTextFormat == "none" then
						tile.hpLbl:SetText("")
					elseif hpIsSecret then
						if pct then
							tile.hpLbl:SetText(pct < 100 and string.format("|cfffbbf24%d%%|r", pct) or "|cff4ade80100%|r")
						else
							tile.hpLbl:SetText("")
						end
					elseif cfg.hpTextFormat == "percent" then
						tile.hpLbl:SetText((pct or 100) < 100 and string.format("|cfffbbf24%d%%|r", pct or 100) or "|cff4ade80100%|r")
					elseif cfg.hpTextFormat == "current" then
						local curS = hp >= 1000 and string.format("%.1fk", hp / 1000) or tostring(hp)
						local maxS = maxHp >= 1000 and string.format("%.1fk", maxHp / 1000) or tostring(maxHp)
						tile.hpLbl:SetText("|cffcbd5e1" .. curS .. "/" .. maxS .. "|r")
					else
						if hp < maxHp then
							local def = maxHp - hp
							local defStr = def >= 1000 and string.format("-%.1fk", def / 1000) or ("-" .. tostring(def))
							tile.hpLbl:SetText(string.format("|cfffbbf24%s|r |cffcbd5e1(%d%%)|r", defStr, pct or 100))
						else
							tile.hpLbl:SetText("|cff4ade80100%|r")
						end
					end

					-- HoT Timers + Missing Raid Buff Badge + Smart Buff Queue
					local partCount = 0
					local checkBuff = (not isDead) and (not isOffline) and (not entry.isPet) and (not entry.specialTag)
					local hots, missingBuff = ScanUnitHoTsAndMissingBuff(unit, checkBuff)
					if cfg.showHoTTimers then
						for hi = 1, #hots do
							local ht = hots[hi]
							partCount = partCount + 1
							_hotPartsScratch[partCount] = string.format("|cff4ade80%s%s|r", ht.tag, ht.rem > 0 and tostring(ht.rem) or "")
						end
					end
					if missingBuff then
						if IsUnitInHealRange(unit) then
							table.insert(missingBuffUnits, { unit = unit, name = uName })
						end
						if cfg.showMissingBuffs ~= false and partCount < 3 then
							partCount = partCount + 1
							_hotPartsScratch[partCount] = "|cfffbbf24[B]|r"
						end
					end
					tile.hotLbl:SetText(partCount > 0 and table.concat(_hotPartsScratch, " ", 1, partCount) or "")

					-- 1-Click Decursive Corner Cleanse Square
					if tile.cleanseBtn then
						tile.cleanseBtn._debuffInfo = debuff
						if debuff then
							tile.cleanseBtn._fillTex:SetColorTexture(debuff.color.r * 0.65, debuff.color.g * 0.65, debuff.color.b * 0.65, 1)
							tile.cleanseBtn._borderTex:SetColorTexture(debuff.color.r, debuff.color.g, debuff.color.b, 1)
							local rem = (debuff.expirationTime and debuff.expirationTime > now) and math.ceil(debuff.expirationTime - now) or 0
							tile.cleanseBtn.txt:SetText(rem > 0 and (debuff.color.tag .. rem) or debuff.color.tag)
							tile.cleanseBtn:SetAlpha(1.0)
							if not IsInCombat() then tile.cleanseBtn:Show() end
						else
							if not IsInCombat() then
								if (cfg.cleansePrimary or "") ~= "" then
									tile.cleanseBtn:Show()
									tile.cleanseBtn._fillTex:SetColorTexture(0.08, 0.11, 0.16, 0.45)
									tile.cleanseBtn._borderTex:SetColorTexture(0.25, 0.35, 0.48, 0.45)
									tile.cleanseBtn.txt:SetText("|cff64748b+|r")
									tile.cleanseBtn:SetAlpha(0.32)
								else
									tile.cleanseBtn:Hide()
								end
							else
								tile.cleanseBtn:SetAlpha(0.25)
								tile.cleanseBtn.txt:SetText("|cff64748b+|r")
							end
						end
					end
				end

				-- 40yd Range Fade
				if cfg.fadeOutOfRange and not isDead and not isOffline then
					tile:SetAlpha(IsUnitInHealRange(unit) and 1.0 or 0.42)
				else
					tile:SetAlpha(isOffline and 0.45 or 1.0)
				end
			else
				-- Target/Focus empty state
				tile.hpBar:SetMinMaxValues(0, 100)
				tile.hpBar:SetValue(0)
				tile.hpBar:SetStatusBarColor(0.18, 0.22, 0.28, 0.70)
				tile.nameLbl:SetText("|cff64748b[" .. tostring(entry.specialTag or unit) .. "]|r")
				tile.hpLbl:SetText("|cff64748bLeer|r")
				tile.hotLbl:SetText("")
				tile:SetAlpha(0.55)
			end
		end
	end

	self.knownAfflicted = currentAfflicted
	self:UpdateSmartBuffButton(missingBuffUnits)

	if anyNewDebuff and cfg.alertSound and PlaySound then
		if (now - self.lastSoundAt) >= 2.5 then
			self.lastSoundAt = now
			pcall(PlaySound, 8959)
		end
	end
end

function PluribusHealDecursive:IsInGroupOrRaid()
	local inRaid = (IsInRaid and IsInRaid()) or (GetNumRaidMembers and (GetNumRaidMembers() or 0) > 0)
	local inParty = (IsInGroup and IsInGroup()) or (GetNumPartyMembers and (GetNumPartyMembers() or 0) > 0)
	return (inRaid == true) or (inParty == true)
end

function PluribusHealDecursive:GetDisplayMode()
	local dm = self.config and self.config.displayMode
	if dm == "always" or dm == "group" or dm == "off" then
		return dm
	end
	if self.config and self.config.enabled == false then
		return "off"
	end
	if self.config and self.config.showSolo == true then
		return "always"
	end
	return "group"
end

function PluribusHealDecursive:SetDisplayMode(mode)
	local norm = (type(mode) == "string") and string.lower(mode) or "group"
	if norm == "on" or norm == "solo" then norm = "always" end
	if norm == "raid" or norm == "party" or norm == "auto" then norm = "group" end
	if norm == "hide" or norm == "disabled" or norm == "none" then norm = "off" end
	if norm ~= "always" and norm ~= "group" and norm ~= "off" then
		norm = "group"
	end
	self.config.displayMode = norm
	self.config.enabled = (norm ~= "off")
	self.config.showSolo = (norm == "always")
	self:SaveConfig()
	self:RequestRebuild()
	return norm
end

function PluribusHealDecursive:SetAlwaysShow(val)
	return self:SetDisplayMode((val == true) and "always" or "group")
end

function PluribusHealDecursive:ToggleGrid()
	if IsInCombat() then
		if _G.PluribusUIFramework then
			_G.PluribusUIFramework:ShowNotification("Im Kampf gesperrt — nach dem Kampf umschalten.", 2.2)
		end
		return
	end
	local cur = self:GetDisplayMode()
	if cur == "off" then
		self:SetDisplayMode("always")
	else
		self:SetDisplayMode("off")
	end
end

function PluribusHealDecursive:ToggleCompactMUF()
	if IsInCombat() then
		if _G.PluribusUIFramework then
			_G.PluribusUIFramework:ShowNotification("MUF-Modus wechselt automatisch nach dem Kampf.", 2.2)
		end
		self.config.compactMUF = not self.config.compactMUF
		self:SaveConfig()
		self.pendingRebuild = true
		return
	end
	self.config.compactMUF = not self.config.compactMUF
	if self:GetDisplayMode() == "off" then
		self:SetDisplayMode(self:IsInGroupOrRaid() and "group" or "always")
	else
		self:SaveConfig()
		self:RebuildLayout()
	end
end

function PluribusHealDecursive:Initialize()
	if self.initialized then return end
	self.initialized = true
	self.sessionStats.startedAt = time()
	self:LoadConfig()

	local ev = CreateFrame("Frame")
	for _, e in ipairs({
		"PLAYER_ENTERING_WORLD",
		"GROUP_ROSTER_UPDATE",
		"PARTY_MEMBERS_CHANGED",
		"RAID_ROSTER_UPDATE",
		"UNIT_PET",
		"PLAYER_REGEN_DISABLED",
		"PLAYER_REGEN_ENABLED",
		"UNIT_AURA",
		"PLAYER_TARGET_CHANGED",
		"READY_CHECK",
		"READY_CHECK_CONFIRM",
		"READY_CHECK_FINISHED",
		"UNIT_SPELLCAST_SENT",
		"UNIT_SPELLCAST_SUCCEEDED",
		"UI_ERROR_MESSAGE",
	}) do
		pcall(ev.RegisterEvent, ev, e)
	end
	ev:SetScript("OnEvent", function(_, event, arg1, arg2, arg3)
		if event == "PLAYER_REGEN_DISABLED" then
			if PluribusHealDecursive.testBarCount > 0 then
				PluribusHealDecursive.testBarCount = 0
				PluribusHealDecursive.pendingRebuild = true
			end
		elseif event == "PLAYER_REGEN_ENABLED" then
			if PluribusHealDecursive.pendingRebuild then
				PluribusHealDecursive:RebuildLayout()
			end
		elseif event == "UNIT_AURA" or event == "PLAYER_TARGET_CHANGED" then
			PluribusHealDecursive:UpdateAllTilesVisuals()
		elseif event == "READY_CHECK" or event == "READY_CHECK_CONFIRM" then
			PluribusHealDecursive.readyCheckActive = true
			PluribusHealDecursive.readyCheckExpires = (GetTime and GetTime() or 0) + 35
			PluribusHealDecursive:UpdateAllTilesVisuals()
		elseif event == "READY_CHECK_FINISHED" then
			PluribusHealDecursive.readyCheckActive = false
			PluribusHealDecursive:UpdateAllTilesVisuals()
		elseif event == "UNIT_SPELLCAST_SENT" and arg1 == "player" then
			if type(arg2) == "string" and arg2 ~= "" then
				PluribusHealDecursive.lastCastTargetName = arg2:gsub("%-.+$", "")
				PluribusHealDecursive.lastCastSentAt = (GetTime and GetTime()) or 0
			end
		elseif event == "UI_ERROR_MESSAGE" then
			local msg = type(arg2) == "string" and arg2 or (type(arg1) == "string" and arg1 or "")
			local low = msg:lower()
			if PluribusHealDecursive.config.showLoSAlerts ~= false and (low:find("line of sight", 1, true) or low:find("sichtfeld", 1, true) or low:find("sichtlinie", 1, true)) then
				local nowT = (GetTime and GetTime()) or 0
				local targetNm = ((nowT - (PluribusHealDecursive.lastCastSentAt or 0)) <= 2.5 and PluribusHealDecursive.lastCastTargetName) or (UnitExists and UnitExists("target") and UnitIsFriend and UnitIsFriend("player", "target") and UnitName("target")) or nil
				if targetNm and targetNm ~= "" then
					local short = targetNm:gsub("%-.+$", "")
					local key = short:lower()
					PluribusHealDecursive.losFlagged[key] = nowT + 3.5
					if PluribusHealDecursive.config.whisperOnLoS and SendChatMessage and (nowT - (PluribusHealDecursive.losWhisperCooldown[key] or 0)) >= 8.0 then
						PluribusHealDecursive.losWhisperCooldown[key] = nowT
						pcall(SendChatMessage, "[Heiler LoS] Du bist außer Sichtlinie — bitte kurz ins Sichtfeld!", "WHISPER", nil, short)
					end
					PluribusHealDecursive:UpdateAllTilesVisuals()
				end
			end
		elseif event == "UNIT_SPELLCAST_SUCCEEDED" and arg1 == "player" then
			local spId = tonumber(arg3)
			local spName = (spId and GetSpellInfo and GetSpellInfo(spId)) or (type(arg2) == "string" and arg2) or ""
			if spName ~= "" then
				local cfg = PluribusHealDecursive.config
				if spName == cfg.cleansePrimary or spName == cfg.cleanseSecondary then
					PluribusHealDecursive.sessionStats.cleanses = (PluribusHealDecursive.sessionStats.cleanses or 0) + 1
				else
					for _, sp in pairs(cfg.bindings or {}) do
						if sp == spName then
							PluribusHealDecursive.sessionStats.casts = (PluribusHealDecursive.sessionStats.casts or 0) + 1
							break
						end
					end
				end
			end
		else
			PluribusHealDecursive:RequestRebuild()
		end
	end)

	self:RequestRebuild()
end

return PluribusHealDecursive
