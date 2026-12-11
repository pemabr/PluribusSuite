-- Pluribus GearAdvisor, Cap Guardian & Live Loot Tracker
-- Original clean-room Pluribus Suite implementation (GPLv3 License) for WoW Classic 1.12–1.15 & Warcraft Forever 1.60.1.
-- Features equippable bag upgrade arrows, quest reward upgrade badges, cap guardian, stat scoring,
-- and a floating real-time session loot feed with quality filters, AH loot valuation & gold/hour tracking.
-- Strict Lua 5.1, zero CLEU, 100% Blizzard-taint-free.

PluribusGearAdvisor = {
	initialized = false,
	subTab = "overview", -- overview | lab | roadmap | talents | xpbar
	labSlot = "INVTYPE_CHEST",
	labCandidateLink = nil,
	xpBarFrame = nil,
	lootTrackerFrame = nil,
	lootMinQuality = 0,  -- 0 = All, 2 = Uncommon+, 3 = Rare+
	scanTooltip = nil,
	statCache = {},
	_gearRevision = 1,
	_evalCache = {},
	_capTotalsCache = nil,
	_capTotalsRev = 0,
	_setCountsCache = nil,
	_setCountsRev = 0,
	_simProfCache = {},
	_bagArrowRefreshPending = false,
	session = {
		startedAt = 0,
		xpGained = 0,
		copperLooted = 0,
		ahValueLooted = 0,
		itemsLooted = 0,
		lootLog = {},
	},
}
_G.PluribusGearAdvisor = PluribusGearAdvisor
_G.PluribusHiveGearJudge = PluribusGearAdvisor
_G.PluribusLootTracker = PluribusGearAdvisor

local function L(key, ...)
	if _G.PluribusL and _G.PluribusL.Get then
		return _G.PluribusL:Get(key, ...)
	end
	return key
end

local EQUIP_SLOTS = {
	INVTYPE_HEAD = { 1 },
	INVTYPE_NECK = { 2 },
	INVTYPE_SHOULDER = { 3 },
	INVTYPE_CLOAK = { 15 },
	INVTYPE_CHEST = { 5 },
	INVTYPE_ROBE = { 5 },
	INVTYPE_WRIST = { 9 },
	INVTYPE_HAND = { 10 },
	INVTYPE_WAIST = { 6 },
	INVTYPE_LEGS = { 7 },
	INVTYPE_FEET = { 8 },
	INVTYPE_FINGER = { 11, 12 },
	INVTYPE_TRINKET = { 13, 14 },
	INVTYPE_WEAPON = { 16, 17 },
	INVTYPE_2HWEAPON = { 16 },
	INVTYPE_WEAPONMAINHAND = { 16 },
	INVTYPE_WEAPONOFFHAND = { 17 },
	INVTYPE_HOLDABLE = { 17 },
	INVTYPE_SHIELD = { 17 },
	INVTYPE_RANGED = { 18 },
	INVTYPE_RANGEDRIGHT = { 18 },
	INVTYPE_THROWN = { 18 },
	INVTYPE_RELIC = { 18 },
}

local SLOT_LABELS = {
	INVTYPE_HEAD = "Head / Kopf", INVTYPE_NECK = "Neck / Hals", INVTYPE_SHOULDER = "Shoulder / Schulter",
	INVTYPE_CLOAK = "Back / Rücken", INVTYPE_CHEST = "Chest / Brust", INVTYPE_WRIST = "Wrist / Handgelenk",
	INVTYPE_HAND = "Hands / Hände", INVTYPE_WAIST = "Waist / Taille", INVTYPE_LEGS = "Legs / Beine",
	INVTYPE_FEET = "Feet / Füße", INVTYPE_FINGER = "Ring", INVTYPE_TRINKET = "Trinket / Schmuck",
	INVTYPE_WEAPON = "1H Weapon", INVTYPE_2HWEAPON = "2H Weapon",
	INVTYPE_SHIELD = "Shield / Offhand", INVTYPE_RANGED = "Ranged / Wand",
}

-- Authentic Classic 1.60.1 Class & Spec Profiles (all 9 classes, complete major specs!)
local SPEC_PROFILES = {
	WARRIOR = {
		Fury = {
			label = "Warrior — Fury Dual-Wield",
			caps = { hit = 6, crit = 35, defense = 0 },
			preferSlowMH = true,
			weights = { STR = 2.1, AGI = 1.6, STA = 0.5, AP = 1.0, CRIT = 28.0, HIT = 32.0, DPS = 10.5, ARMOR = 0.02 },
			talents = "17/34/0 Fury Raid (Cruelty 5, Flurry 5, Bloodthirst 1, Impale 2)",
		},
		Arms = {
			label = "Warrior — Arms 2H / Leveling",
			caps = { hit = 6, crit = 30, defense = 0 },
			preferSlowMH = true,
			weights = { STR = 2.2, AGI = 1.4, STA = 0.8, AP = 1.0, CRIT = 25.0, HIT = 26.0, DPS = 12.0, ARMOR = 0.04 },
			talents = "31/20/0 Arms (Mortal Strike 1, Sweeping Strikes 1, Cruelty 5)",
		},
		Protection = {
			label = "Warrior — Protection Tank",
			caps = { hit = 6, defense = 440 },
			weights = { STA = 2.6, DEF = 3.2, DODGE = 20.0, PARRY = 20.0, BLOCK = 14.0, STR = 1.1, AGI = 1.4, HIT = 22.0, ARMOR = 0.16, DPS = 4.5 },
			talents = "11/5/35 Prot (Defiance 5, Shield Slam 1, Tactical Mastery 5)",
		},
	},
	PALADIN = {
		Holy = {
			label = "Paladin — Holy Healer",
			caps = { spellHit = 0 },
			weights = { HEAL = 1.8, SP = 1.2, INT = 2.0, MP5 = 4.6, SPELLCRIT = 22.0, STA = 0.7, SPI = 0.4, ARMOR = 0.04 },
			talents = "31/20/0 Holy (Divine Favor 1, Illumination 5, Blessing of Kings 1)",
		},
		Protection = {
			label = "Paladin — Protection Tank",
			caps = { defense = 440 },
			weights = { STA = 2.5, DEF = 3.0, SP = 1.4, INT = 1.1, BLOCK = 16.0, DODGE = 18.0, PARRY = 18.0, ARMOR = 0.16, STR = 0.8 },
			talents = "11/31/9 Prot (Consecration 1, Holy Shield 1, Blessing of Sanctuary 1)",
		},
		Retribution = {
			label = "Paladin — Retribution / Leveling",
			caps = { hit = 6 },
			preferSlowMH = true,
			weights = { STR = 2.1, AGI = 1.3, STA = 0.9, INT = 0.7, AP = 0.95, CRIT = 22.0, HIT = 24.0, DPS = 11.5, SP = 0.6 },
			talents = "11/7/33 Retribution (Seal of Command 1, Vengeance 5, Consecration 1)",
		},
	},
	HUNTER = {
		Marksmanship = {
			label = "Hunter — Marksmanship Raid",
			caps = { hit = 9 },
			weights = { AGI = 2.5, RAP = 1.05, AP = 0.9, CRIT = 28.0, HIT = 32.0, INT = 0.6, STA = 0.6, DPS = 11.5 },
			talents = "20/31/0 Trueshot Aura (Lethal Shots 5, Mortal Shots 5, Trueshot Aura 1)",
		},
		BeastMastery = {
			label = "Hunter — Beast Mastery Leveling",
			caps = { hit = 6 },
			weights = { AGI = 2.3, RAP = 1.0, AP = 0.9, CRIT = 22.0, HIT = 24.0, INT = 0.8, STA = 0.9, SPI = 0.5, DPS = 11.0 },
			talents = "31/20/0 Beast Mastery (Bestial Wrath 1, Frenzy 5, Aimed Shot 1)",
		},
	},
	ROGUE = {
		Combat = {
			label = "Rogue — Combat Swords",
			caps = { hit = 9 },
			preferSlowMH = true,
			weights = { AGI = 2.2, STR = 1.05, AP = 1.0, CRIT = 24.0, HIT = 29.0, STA = 0.5, DPS = 10.5 },
			talents = "19/32/0 Combat Swords (Precision 5, Blade Flurry 1, Adrenaline Rush 1)",
		},
		Daggers = {
			label = "Rogue — Combat / Seal Fate Daggers",
			caps = { hit = 9 },
			weights = { AGI = 2.3, STR = 1.0, AP = 1.0, CRIT = 27.0, HIT = 28.0, STA = 0.5, DPS = 10.0 },
			talents = "15/31/5 Combat Daggers (Opportunity 5, Imp. Backstab 3, Adrenaline Rush 1)",
		},
	},
	PRIEST = {
		Holy = {
			label = "Priest — Holy / Disc Healer",
			caps = { spellHit = 0 },
			weights = { HEAL = 1.9, SP = 1.2, INT = 1.8, SPI = 1.6, MP5 = 4.8, STA = 0.7, SPELLCRIT = 12.0 },
			talents = "21/30/0 PI/Holy (Meditation 3, Spiritual Guidance 5, Inner Focus 1)",
		},
		Shadow = {
			label = "Priest — Shadow DPS / Leveling",
			caps = { spellHit = 16 },
			weights = { SP = 2.0, SHADOW = 2.0, SPELLHIT = 20.0, INT = 1.2, SPI = 1.1, STA = 0.8, SPELLCRIT = 13.0, MP5 = 2.5 },
			talents = "14/0/37 Shadow (Spirit Tap 5, Shadow Weaving 5, Shadowform 1)",
		},
	},
	SHAMAN = {
		Restoration = {
			label = "Shaman — Restoration Healer",
			caps = { spellHit = 0 },
			weights = { HEAL = 1.9, SP = 1.2, MP5 = 5.0, INT = 1.8, STA = 0.8, SPELLCRIT = 14.0, SPI = 0.5 },
			talents = "0/5/46 Resto (Mana Tide 1, Nature's Swiftness 1, Healing Way 3)",
		},
		Elemental = {
			label = "Shaman — Elemental Caster",
			caps = { spellHit = 16 },
			weights = { SP = 2.0, NATURE = 2.0, FIRE = 1.5, SPELLCRIT = 22.0, SPELLHIT = 20.0, INT = 1.5, MP5 = 3.5, STA = 0.8 },
			talents = "30/0/21 Ele/Resto (Elemental Mastery 1, Nature's Swiftness 1)",
		},
		Enhancement = {
			label = "Shaman — Enhancement / Leveling",
			caps = { hit = 6 },
			preferSlowMH = true,
			weights = { STR = 2.0, AGI = 1.5, INT = 0.9, STA = 1.0, AP = 0.95, CRIT = 22.0, HIT = 24.0, DPS = 10.5, SP = 0.7 },
			talents = "0/31/20 Enh/Resto (Flurry 5, Stormstrike 1, Nature's Guidance 3)",
		},
	},
	MAGE = {
		Frost = {
			label = "Mage — Frost DPS / Leveling",
			caps = { spellHit = 16 },
			weights = { SP = 2.0, FROST = 2.0, SPELLHIT = 22.0, SPELLCRIT = 16.0, INT = 1.4, STA = 0.7, SPI = 0.5, MP5 = 2.2 },
			talents = "17/0/34 Winter's Chill (Ice Shards 5, Ice Barrier 1, Arcane Subtlety 2)",
		},
		Fire = {
			label = "Mage — Fire Raid DPS",
			caps = { spellHit = 16 },
			weights = { SP = 2.0, FIRE = 2.0, SPELLCRIT = 24.0, SPELLHIT = 23.0, INT = 1.3, STA = 0.6, MP5 = 2.0 },
			talents = "17/31/3 Fire (Ignite 5, Combustion 1, Arcane Concentration 5)",
		},
	},
	WARLOCK = {
		Affliction = {
			label = "Warlock — SM/Ruin & Leveling",
			caps = { spellHit = 16 },
			weights = { SP = 2.0, SHADOW = 2.0, SPELLHIT = 21.0, SPELLCRIT = 16.0, STA = 1.2, INT = 1.1, SPI = 0.4, MP5 = 1.8 },
			talents = "30/0/21 SM/Ruin (Shadow Mastery 5, Nightfall 2, Ruin 1)",
		},
		Destruction = {
			label = "Warlock — DS/Ruin Raid",
			caps = { spellHit = 16 },
			weights = { SP = 2.1, SHADOW = 2.1, FIRE = 1.6, SPELLHIT = 24.0, SPELLCRIT = 21.0, STA = 0.9, INT = 1.0 },
			talents = "7/21/23 DS/Ruin (Demonic Sacrifice 1, Ruin 1, Imp. Shadow Bolt 5)",
		},
	},
	DRUID = {
		Restoration = {
			label = "Druid — Restoration Healer",
			caps = { spellHit = 0 },
			weights = { HEAL = 1.9, SP = 1.2, INT = 1.7, SPI = 1.5, MP5 = 4.8, STA = 0.8 },
			talents = "24/0/27 Moonglow (Nature's Swiftness 1, Moonglow 3, Gift of Nature 5)",
		},
		FeralCat = {
			label = "Druid — Feral Cat DPS",
			caps = { hit = 9 },
			weights = { STR = 2.2, AGI = 2.3, STA = 0.8, AP = 1.0, CRIT = 24.0, HIT = 28.0, DPS = 0.0 },
			talents = "14/32/5 Feral Cat (Furor 5, Heart of the Wild 5, Leader of the Pack 1)",
		},
		FeralBear = {
			label = "Druid — Feral Bear Tank",
			caps = { hit = 6, defense = 420 },
			weights = { STA = 2.8, AGI = 2.2, ARMOR = 0.28, DEF = 2.4, DODGE = 22.0, STR = 1.4, HIT = 20.0, AP = 0.8 },
			talents = "0/36/15 Bear Tank (Thick Hide 5, Feral Instinct 5, Furor 5)",
		},
		Balance = {
			label = "Druid — Balance Moonkin",
			caps = { spellHit = 16 },
			weights = { SP = 2.0, ARCANE = 1.9, NATURE = 1.9, SPELLCRIT = 20.0, SPELLHIT = 20.0, INT = 1.5, MP5 = 3.8, STA = 0.7 },
			talents = "31/0/20 Moonkin (Moonkin Form 1, Vengeance 5, Nature's Grace 1)",
		},
	},
}

-- Talent Tree Index -> Spec mapping (100% locale-independent: works identically on deDE & enUS!)
local CLASS_TREE_SPEC_MAP = {
	WARRIOR = { "Arms", "Fury", "Protection" },
	PALADIN = { "Holy", "Protection", "Retribution" },
	HUNTER  = { "BeastMastery", "Marksmanship", "Marksmanship" },
	ROGUE   = { "Daggers", "Combat", "Daggers" },
	PRIEST  = { "Holy", "Holy", "Shadow" },
	SHAMAN  = { "Elemental", "Enhancement", "Restoration" },
	MAGE    = { "Frost", "Fire", "Frost" },
	WARLOCK = { "Affliction", "Affliction", "Destruction" },
	DRUID   = { "Balance", "FeralCat", "Restoration" },
}

local CLASS_TREE_COLORS = {
	{ 0.92, 0.42, 0.28 }, -- Tree 1
	{ 0.22, 0.78, 0.96 }, -- Tree 2
	{ 0.30, 0.86, 0.50 }, -- Tree 3
}

local ROADMAP_SOURCES = {
	{ name = "Ragefire Chasm",       zone = "Orgrimmar",           x = 52.8, y = 49.0, minL = 13, maxL = 18, tier = "Dungeon", faction = "Horde",    atlasMod = "dungeons", atlasKeys = { "rfc" }, highlights = { "Chasm Belt", "Cursed Felblade", "Subterranean Cape" }, ilvl = 17 },
	{ name = "Deadmines",            zone = "Westfall",            x = 42.6, y = 71.7, minL = 17, maxL = 24, tier = "Dungeon", faction = "Both",     atlasMod = "dungeons", atlasKeys = { "dm_vc" }, highlights = { "Cruel Barb", "Defias Chest", "Smite's Hammer", "Emberstone Staff" }, ilvl = 22 },
	{ name = "Wailing Caverns",      zone = "The Barrens",         x = 46.0, y = 35.7, minL = 17, maxL = 24, tier = "Dungeon", faction = "Both",     atlasMod = "dungeons", atlasKeys = { "wc" }, highlights = { "Fang Set", "Crescent Staff", "Wingblade", "Living Root" }, ilvl = 22 },
	{ name = "Shadowfang Keep",      zone = "Silverpine Forest",   x = 44.8, y = 67.8, minL = 22, maxL = 30, tier = "Dungeon", faction = "Both",     atlasMod = "dungeons", atlasKeys = { "sfk" }, highlights = { "Robes of Arugal", "Meteor Shard", "Shadowfang", "Assassin's Blade" }, ilvl = 27 },
	{ name = "Blackfathom Deeps",    zone = "Ashenvale",           x = 14.5, y = 13.9, minL = 24, maxL = 32, tier = "Dungeon", faction = "Both",     atlasMod = "dungeons", atlasKeys = { "bfd" }, highlights = { "Strike of the Hydra", "Rod of the Sleepwalker", "Gravestone Scepter" }, ilvl = 29 },
	{ name = "The Stockade",         zone = "Stormwind City",      x = 40.6, y = 55.8, minL = 24, maxL = 31, tier = "Dungeon", faction = "Alliance", atlasMod = "dungeons", atlasKeys = { "stockade" }, highlights = { "Quest Rewards", "Kam's Walking Stick", "Bruegal's Knuckles" }, ilvl = 28 },
	{ name = "Gnomeregan",           zone = "Dun Morogh",          x = 24.0, y = 39.8, minL = 29, maxL = 38, tier = "Dungeon", faction = "Both",     atlasMod = "dungeons", atlasKeys = { "gnomeregan" }, highlights = { "Triprunner Dungarees", "Hydrocane", "Electrocutioner Leg", "Thermaplugg's Left Arm" }, ilvl = 35 },
	{ name = "Razorfen Kraul",       zone = "The Barrens",         x = 42.2, y = 89.6, minL = 29, maxL = 38, tier = "Dungeon", faction = "Both",     atlasMod = "dungeons", atlasKeys = { "rfk" }, highlights = { "Corpsemaker", "Quillward Harness", "Heart of Agamaggan", "Swinetusk Shank" }, ilvl = 35 },
	{ name = "Scarlet Monastery",    zone = "Tirisfal Glades",     x = 85.3, y = 32.2, minL = 30, maxL = 44, tier = "Dungeon", faction = "Both",     atlasMod = "dungeons", atlasKeys = { "sm_gy", "sm_lib", "sm_arm", "sm_cath" }, highlights = { "Herod's Shoulder", "Ravager", "Whitemane's Chapeau", "Hypnotic Blade", "Illusionary Rod" }, ilvl = 40 },
	{ name = "Razorfen Downs",       zone = "The Barrens",         x = 49.0, y = 94.0, minL = 36, maxL = 45, tier = "Dungeon", faction = "Both",     atlasMod = "dungeons", atlasKeys = { "rfd" }, highlights = { "Vanquisher's Sword", "Coldrage Dagger", "Icemetal Barbute", "Robes of the Lich" }, ilvl = 43 },
	{ name = "Uldaman",              zone = "Badlands",            x = 42.5, y = 13.4, minL = 39, maxL = 47, tier = "Dungeon", faction = "Both",     atlasMod = "dungeons", atlasKeys = { "uldaman" }, highlights = { "Stoneslayer", "Grimlok's Charge", "Galgann's Firehammer", "Archaedic Stone" }, ilvl = 46 },
	{ name = "Zul'Farrak",           zone = "Tanaris",             x = 38.7, y = 20.0, minL = 42, maxL = 52, tier = "Dungeon", faction = "Both",     atlasMod = "dungeons", atlasKeys = { "zf" }, highlights = { "Jang'thraze", "Carrot on a Stick", "Big Bad Pauldrons", "Zum'rah's Vexing Cane" }, ilvl = 49 },
	{ name = "Maraudon",             zone = "Desolace",            x = 29.1, y = 62.5, minL = 45, maxL = 54, tier = "Dungeon", faction = "Both",     atlasMod = "dungeons", atlasKeys = { "maraudon" }, highlights = { "Blackstone Ring", "Thrash Blade", "Princess's Ring", "Satyr's Bow", "Gatorbite Axe" }, ilvl = 52 },
	{ name = "Sunken Temple",        zone = "Swamp of Sorrows",    x = 70.0, y = 53.2, minL = 49, maxL = 56, tier = "Dungeon", faction = "Both",     atlasMod = "dungeons", atlasKeys = { "st" }, highlights = { "Dragon's Call", "Featherskin Cape", "Atal'ai Spaulders", "Class Quest Rewards" }, ilvl = 55 },
	{ name = "Blackrock Depths",     zone = "Burning Steppes",     x = 29.4, y = 38.3, minL = 52, maxL = 60, tier = "Dungeon", faction = "Both",     atlasMod = "dungeons", atlasKeys = { "brd" }, highlights = { "Hand of Justice", "Savage Gladiator Chain", "Ironfoe", "Briarwood Reed", "Ban'thok Sash" }, ilvl = 58 },
	{ name = "Lower Blackrock Spire", zone = "Burning Steppes",    x = 29.4, y = 38.3, minL = 55, maxL = 60, tier = "Dungeon", faction = "Both",     atlasMod = "dungeons", atlasKeys = { "lbrs" }, highlights = { "Omokk's Girth", "Voone's Vice Grips", "Skyshroud Leggings" }, ilvl = 59 },
	{ name = "Dire Maul",            zone = "Feralas",             x = 59.1, y = 44.3, minL = 55, maxL = 60, tier = "Dungeon", faction = "Both",     atlasMod = "dungeons", atlasKeys = { "dm_east", "dm_west", "dm_north" }, highlights = { "Tribute Buffs & Loot", "Mindtap Talisman", "Tarnished Elven Ring", "Quel'Serrar" }, ilvl = 61 },
	{ name = "Stratholme",           zone = "Eastern Plaguelands", x = 31.3, y = 15.7, minL = 57, maxL = 60, tier = "Dungeon", faction = "Both",     atlasMod = "dungeons", atlasKeys = { "stratholme" }, highlights = { "Cape of the Black Baron", "Mask of the Unforgiven", "Truefaith Patterns", "Diana's Pearl" }, ilvl = 61 },
	{ name = "Scholomance",          zone = "Western Plaguelands", x = 69.4, y = 72.9, minL = 57, maxL = 60, tier = "Dungeon", faction = "Both",     atlasMod = "dungeons", atlasKeys = { "scholomance" }, highlights = { "Cadaverous Armor", "Shadowcraft / Valor", "Ancient Bone Bow", "Dark Runes" }, ilvl = 61 },
	{ name = "Upper Blackrock Spire", zone = "Burning Steppes",    x = 29.4, y = 38.3, minL = 58, maxL = 60, tier = "Dungeon", faction = "Both",     atlasMod = "dungeons", atlasKeys = { "ubrs" }, highlights = { "Dal'Rend's Set", "Truestrike Shoulders", "Blackhand's Breadth", "Briarwood Reed" }, ilvl = 63 },
	{ name = "Zul'Gurub (20er)",     zone = "Stranglethorn Vale",  x = 53.8, y = 17.6, minL = 60, maxL = 60, tier = "Raid",    faction = "Both",     atlasMod = "raids",    atlasKeys = { "zg" }, minIlvlRec = 54, highlights = { "Bloodvine / ZG Enchants", "Jin'do's Hexxer", "Cloak of Consumption", "Zandalar Gear" }, ilvl = 66 },
	{ name = "Ruins of AQ (AQ20)",   zone = "Silithus",            x = 28.6, y = 92.4, minL = 60, maxL = 60, tier = "Raid",    faction = "Both",     atlasMod = "raids",    atlasKeys = { "aq20" }, minIlvlRec = 56, highlights = { "Cenarion Circle Sets", "Crossbow of Imminent Doom", "Bracers of Brutality", "Spellbooks" }, ilvl = 68 },
	{ name = "Molten Core",          zone = "Blackrock Mountain",  x = 29.4, y = 38.3, minL = 60, maxL = 60, tier = "Raid",    faction = "Both",     atlasMod = "raids",    atlasKeys = { "mc" }, minIlvlRec = 56, highlights = { "Tier 1 Sets", "Onslaught Girdle", "Choker of the Fire Lord", "Perdition's Blade" }, ilvl = 69 },
	{ name = "Onyxia's Lair",        zone = "Dustwallow Marsh",    x = 52.2, y = 76.1, minL = 60, maxL = 60, tier = "Raid",    faction = "Both",     atlasMod = "raids",    atlasKeys = { "onyxia" }, minIlvlRec = 56, highlights = { "Tier 2 Helms", "Onyxia Tooth Pendant", "Vis'kag the Bloodletter", "18-Slot Bag" }, ilvl = 71 },
	{ name = "Blackwing Lair",       zone = "Blackrock Mountain",  x = 29.4, y = 38.3, minL = 60, maxL = 60, tier = "Raid",    faction = "Both",     atlasMod = "raids",    atlasKeys = { "bwl" }, minIlvlRec = 63, highlights = { "Tier 2 Sets", "Drake Fang Talisman", "Neltharion's Tear", "Ashkandi" }, ilvl = 76 },
	{ name = "Ahn'Qiraj (AQ40)",     zone = "Silithus",            x = 28.6, y = 92.4, minL = 60, maxL = 60, tier = "Raid",    faction = "Both",     atlasMod = "raids",    atlasKeys = { "aq40" }, minIlvlRec = 69, highlights = { "Tier 2.5 Sets", "Dark Edge of Insanity", "Death's Sting", "Eye of C'Thun" }, ilvl = 82 },
	{ name = "Naxxramas",            zone = "Eastern Plaguelands", x = 39.8, y = 26.2, minL = 60, maxL = 60, tier = "Raid",    faction = "Both",     atlasMod = "raids",    atlasKeys = { "naxx" }, minIlvlRec = 74, highlights = { "Tier 3 Sets", "Hungering Cold", "Atiesh", "Slayer's Crest" }, ilvl = 89 },
}

-- ============================================================================
-- SHARPIE-STYLE LIVE TALENT DISTRIBUTION & CLASS USABILITY ENGINE
-- ============================================================================
local _probedTalentTabFn = nil
local _probedNumTalentsFn = nil
local _probedTalentInfoFn = nil

function PluribusGearAdvisor:GetLiveTalentDistribution(cls)
	cls = cls or (PluribusHive and PluribusHive:GetPlayerClass()) or "WARRIOR"
	local map = CLASS_TREE_SPEC_MAP[cls] or { "Arms", "Fury", "Protection" }
	local pts = { 0, 0, 0 }
	local names = { map[1], map[2], map[3] }
	local total = 0

	local tabFn = GetTalentTabInfo
	if tabFn then
		for tab = 1, 3 do
			local ok, tName, tPts
			if _probedTalentTabFn == tabFn then
				ok = true
				local _
				tName, _, tPts = tabFn(tab)
			else
				local _
				ok, tName, _, tPts = pcall(tabFn, tab)
				if ok then _probedTalentTabFn = tabFn end
			end
			if ok then
				if type(tName) == "string" and tName ~= "" then names[tab] = tName end
				local p = tonumber(tPts) or 0
				pts[tab] = p
				total = total + p
			end
		end
	end

	-- Determine dominant tree index
	local domTab, domPts = 1, -1
	for i = 1, 3 do
		if pts[i] > domPts then
			domPts = pts[i]
			domTab = i
		end
	end

	local domSpec = map[domTab] or map[1]
	-- Refine Feral Druid: Bear Tank vs Cat DPS based on invested tank talents or active Bear form
	if cls == "DRUID" and domTab == 2 then
		local bearScore, catScore = 0, 0
		local infoFn = GetTalentInfo
		local numFn = GetNumTalents
		if infoFn and numFn then
			local okN, numT
			if _probedNumTalentsFn == numFn then
				okN = true
				numT = numFn(2)
			else
				okN, numT = pcall(numFn, 2)
				if okN then _probedNumTalentsFn = numFn end
			end
			if okN and numT and numT > 0 then
				for i = 1, numT do
					local okT, tName, rank
					if _probedTalentInfoFn == infoFn then
						okT = true
						local _, _, _
						tName, _, _, _, rank = infoFn(2, i)
					else
						local _, _, _
						okT, tName, _, _, _, rank = pcall(infoFn, 2, i)
						if okT then _probedTalentInfoFn = infoFn end
					end
					if okT and tName and (tonumber(rank) or 0) > 0 then
						local low = tostring(tName):lower()
						if low:find("thick hide", 1, true) or low:find("dickes fell", 1, true)
							or low:find("feral instinct", 1, true) or low:find("instinkt der wildnis", 1, true)
							or low:find("primal fury", 1, true) then
							bearScore = bearScore + (tonumber(rank) or 0)
						elseif low:find("feral swiftness", 1, true) or low:find("schnelligkeit der wildnis", 1, true)
							or low:find("blood frenzy", 1, true) or low:find("blutraserei", 1, true)
							or low:find("savage fury", 1, true) or low:find("wilde wut", 1, true) then
							catScore = catScore + (tonumber(rank) or 0)
						end
					end
				end
			end
		end
		-- Bear form (form 1) hints Bear Tank if talents are tied
		if GetShapeshiftForm and GetShapeshiftForm() == 1 then bearScore = bearScore + 2 end
		if bearScore > catScore + 1 then
			domSpec = "FeralBear"
		else
			domSpec = "FeralCat"
		end
	end

	return {
		cls = cls,
		pts = pts,
		names = names,
		total = total,
		splitStr = string.format("%d/%d/%d", pts[1], pts[2], pts[3]),
		dominantTab = domTab,
		dominantSpec = domSpec,
		treeSpecs = {
			map[1],
			(cls == "DRUID" and domSpec == "FeralBear") and "FeralBear" or map[2],
			map[3],
		},
	}
end

-- Strict Armor & Weapon Usability Check (EN + DE) so Upgrade Plan NEVER scores unusable drops!
local ARMOR_RANK = {
	cloth = 1, stoff = 1,
	leather = 2, leder = 2,
	mail = 3, kette = 3, schwere = 3,
	plate = 4, platte = 4,
}

local function GetClassMaxArmorRank(cls, lvl)
	lvl = lvl or 60
	if cls == "WARRIOR" or cls == "PALADIN" then
		return (lvl >= 40) and 4 or 3
	elseif cls == "HUNTER" or cls == "SHAMAN" then
		return (lvl >= 40) and 3 or 2
	elseif cls == "DRUID" or cls == "ROGUE" then
		return 2
	end
	return 1 -- MAGE, PRIEST, WARLOCK
end

local CLASS_FORBIDDEN_WEAPONS = {
	DRUID   = { sword = true, schwert = true, axe = true, axt = true, bow = true, bogen = true, gun = true, schusswaffe = true, crossbow = true, armbrust = true, wand = true, zauberstab = true, shield = true, schild = true, thrown = true, wurfwaffe = true },
	PRIEST  = { sword = true, schwert = true, axe = true, axt = true, bow = true, bogen = true, gun = true, schusswaffe = true, crossbow = true, armbrust = true, polearm = true, stangenwaffe = true, fist = true, faustwaffe = true, shield = true, schild = true, thrown = true, wurfwaffe = true },
	MAGE    = { axe = true, axt = true, mace = true, streitkolben = true, bow = true, bogen = true, gun = true, schusswaffe = true, crossbow = true, armbrust = true, polearm = true, stangenwaffe = true, fist = true, faustwaffe = true, shield = true, schild = true, thrown = true, wurfwaffe = true },
	WARLOCK = { axe = true, axt = true, mace = true, streitkolben = true, bow = true, bogen = true, gun = true, schusswaffe = true, crossbow = true, armbrust = true, polearm = true, stangenwaffe = true, fist = true, faustwaffe = true, shield = true, schild = true, thrown = true, wurfwaffe = true },
	ROGUE   = { polearm = true, stangenwaffe = true, staff = true, stab = true, wand = true, zauberstab = true, shield = true, schild = true, ["2h"] = true, zweihand = true },
	WARRIOR = { wand = true, zauberstab = true },
	PALADIN = { dagger = true, dolch = true, staff = true, stab = true, bow = true, bogen = true, gun = true, schusswaffe = true, crossbow = true, armbrust = true, wand = true, zauberstab = true, fist = true, faustwaffe = true, thrown = true, wurfwaffe = true },
	SHAMAN  = { sword = true, schwert = true, polearm = true, stangenwaffe = true, bow = true, bogen = true, gun = true, schusswaffe = true, crossbow = true, armbrust = true, wand = true, zauberstab = true, thrown = true, wurfwaffe = true },
	HUNTER  = { mace = true, streitkolben = true, wand = true, zauberstab = true, shield = true, schild = true },
}

function PluribusGearAdvisor:CanClassUseItem(itemLinkOrID, cls, playerLevel, slotTagHint, classTokenHint, hasPrefetched, pReqLvl, pItemType, pItemSubType, pEquipLoc)
	cls = cls or (PluribusHive and PluribusHive:GetPlayerClass()) or "WARRIOR"
	playerLevel = playerLevel or (UnitLevel and UnitLevel("player")) or 60

	if classTokenHint and classTokenHint ~= "" and classTokenHint ~= cls then
		return false
	end

	local maxArmor = GetClassMaxArmorRank(cls, playerLevel)
	local forbidden = CLASS_FORBIDDEN_WEAPONS[cls] or {}

	-- Quick check on AtlasLoot slotTag hint (works even before client caches item!)
	if type(slotTagHint) == "string" and slotTagHint ~= "" then
		local low = slotTagHint:lower()
		for k, rank in pairs(ARMOR_RANK) do
			if low:find(k, 1, true) and rank > maxArmor then
				return false
			end
		end
		for fk in pairs(forbidden) do
			if low:find(fk, 1, true) then
				return false
			end
		end
	end

	-- Full WoW GetItemInfo check when cached (reuse caller-provided metadata when available)
	if itemLinkOrID then
		local reqLvl, itemType, itemSubType, equipLoc
		if hasPrefetched then
			reqLvl, itemType, itemSubType, equipLoc = pReqLvl, pItemType, pItemSubType, pEquipLoc
		else
			local _, _, _, _, rLvl, iType, iSubType, _, eqLoc = PluribusUtils:GetItemInfo(itemLinkOrID)
			reqLvl, itemType, itemSubType, equipLoc = rLvl, iType, iSubType, eqLoc
		end
		if equipLoc and equipLoc ~= "" then
			if equipLoc == "INVTYPE_SHIELD" and forbidden.shield then return false end
			if equipLoc == "INVTYPE_2HWEAPON" and forbidden["2h"] then return false end
			if equipLoc == "INVTYPE_RANGEDRIGHT" and forbidden.wand and itemSubType and tostring(itemSubType):lower():find("wand") or (itemSubType and tostring(itemSubType):lower():find("zauberstab")) then
				if forbidden.wand then return false end
			end
			if equipLoc == "INVTYPE_CLOAK" then
				return true -- Everyone can wear cloaks
			end
		end
		if type(itemSubType) == "string" and itemSubType ~= "" then
			local subLow = itemSubType:lower()
			-- Armor tier check (skip cloaks/rings/necks/trinkets)
			if equipLoc ~= "INVTYPE_CLOAK" and equipLoc ~= "INVTYPE_NECK" and equipLoc ~= "INVTYPE_FINGER" and equipLoc ~= "INVTYPE_TRINKET" then
				for k, rank in pairs(ARMOR_RANK) do
					if subLow:find(k, 1, true) and rank > maxArmor then
						return false
					end
				end
			end
			for fk in pairs(forbidden) do
				if subLow:find(fk, 1, true) then
					return false
				end
			end
		end
		if reqLvl and tonumber(reqLvl) and tonumber(reqLvl) > (playerLevel + 6) then
			return false
		end
	end

	return true
end

-- Sharpie-style Weighted-Stat Upgrade Roadmap Planner:
-- Scans REAL boss drop tables from AtlasLootData, filters by class & level usability,
-- evaluates every drop against your currently equipped gear using your LIVE talent-blended stat weights,
-- and ranks instances by actual weighted-stat upgrade gain — NEVER blindly by item level!
function PluribusGearAdvisor:BuildUpgradeRoadmap(playerLevel, avgIlvl, playerFaction)
	local myLvl = math.max(1, math.min(60, tonumber(playerLevel) or (UnitLevel and UnitLevel("player")) or 60))
	local myIlvl = tonumber(avgIlvl) or 0
	if myIlvl <= 0 then myIlvl = math.max(10, myLvl) end
	local cls = (PluribusHive and PluribusHive:GetPlayerClass()) or "WARRIOR"
	local specKey, profile = self:GetActiveProfile()
	local capTotals = self:GetCurrentCapTotals()

	local fac = playerFaction
	if not fac and UnitFactionGroup then
		local ok, f = pcall(UnitFactionGroup, "player")
		if ok then fac = f end
	end

	local atlasData = _G.PluribusHiveAtlasLootData
	local requestedCache = 0

	local function ScanInstanceDrops(src)
		local upgrades = {}
		local usableCount = 0
		local uncachedCount = 0
		if not (atlasData and atlasData.MODULES and src.atlasMod and src.atlasKeys) then
			return upgrades, usableCount, uncachedCount
		end
		local mod = atlasData.MODULES[src.atlasMod]
		if not mod or not mod.instances then return upgrades, usableCount, uncachedCount end

		local seenIds = {}
		for _, instKey in ipairs(src.atlasKeys) do
			local inst = mod.instances[instKey]
			if inst and inst.pages then
				for _, page in ipairs(inst.pages) do
					for _, tuple in ipairs(page.items or {}) do
						local itemID = tonumber(tuple[1])
						local fallbackName = tuple[2]
						local quality = tonumber(tuple[3]) or 3
						local slotTag = tuple[4] or ""
						local classToken = tuple[6]
						if itemID and not seenIds[itemID] then
							seenIds[itemID] = true
							local iName, iLink, _, _, reqLvl, itemType, itemSubType, _, equipLoc = PluribusUtils:GetItemInfo(itemID)
							if self:CanClassUseItem(itemID, cls, myLvl, slotTag, classToken, true, reqLvl, itemType, itemSubType, equipLoc) then
								usableCount = usableCount + 1
								if iName and iLink then
									local ev = self:EvaluateItem(iLink)
									if ev and ev.equippable and ev.candidate then
										local reqL = ev.candidate.reqLevel or 0
										if reqL <= (myLvl + 5) and (ev.pct or 0) >= 1.0 then
											table.insert(upgrades, {
												itemID = itemID,
												link = iLink,
												name = iName or fallbackName or ("Item #" .. itemID),
												quality = ev.candidate.quality or quality,
												boss = page.name or src.name,
												slotTag = slotTag,
												equipLoc = ev.candidate.equipLoc,
												pct = ev.pct or 0,
												delta = ev.delta or 0,
												score = ev.candidate.score or 0,
												ilvl = ev.candidate.ilvl or src.ilvl,
												capWarning = ev.capWarning,
											})
										end
									end
								else
									uncachedCount = uncachedCount + 1
									if requestedCache < 45 and C_Item and C_Item.RequestLoadItemDataByID then
										pcall(C_Item.RequestLoadItemDataByID, itemID)
										requestedCache = requestedCache + 1
									end
								end
							end
						end
					end
				end
			end
		end

		table.sort(upgrades, function(a, b)
			if a.pct ~= b.pct then return a.pct > b.pct end
			return a.delta > b.delta
		end)
		return upgrades, usableCount, uncachedCount
	end

	local current, upcoming = {}, {}
	local totalPendingCache = 0

	for _, src in ipairs(ROADMAP_SOURCES) do
		local factionOk = (not src.faction) or src.faction == "Both" or (not fac) or (src.faction == fac)
		if factionOk then
			local isRaid = (src.tier == "Raid")
			if (not isRaid) or myLvl >= 58 then
				local inCurrent = false
				local inUpcoming = false
				local fitTag = "Ideal"

				if myLvl >= 58 then
					if src.maxL >= 58 then
						local minRec = src.minIlvlRec or 0
						if isRaid and myLvl < 60 then
							if minRec <= 58 then inUpcoming = true; fitTag = "Ab Lv 60" end
						elseif isRaid and myIlvl < (minRec - 10) then
							if myIlvl >= (minRec - 20) then inUpcoming = true; fitTag = "Erst ab Ø iLvl " .. minRec end
						else
							inCurrent = true
							fitTag = isRaid and "Raid" or "Dungeon"
						end
					end
				else
					if (myLvl >= src.minL - 2) and (myLvl <= src.maxL + 5) then
						inCurrent = true
						if myLvl >= src.minL and myLvl <= src.maxL then fitTag = "Ideal"
						elseif myLvl < src.minL then fitTag = "Knapp (+" .. (src.minL - myLvl) .. " Lv)"
						else fitTag = "Leicht" end
					elseif (src.minL > myLvl + 2) and (src.minL <= myLvl + 8) then
						inUpcoming = true
						fitTag = "In " .. (src.minL - myLvl) .. " Lv"
					end
				end

				if inCurrent or inUpcoming then
					local upgrades, usableCount, uncachedCount = ScanInstanceDrops(src)
					totalPendingCache = totalPendingCache + uncachedCount

					-- True Sharpie-style Weighted Upgrade Score: sum of top 4 real stat-weighted upgrades!
					local topGainSum = 0
					local topDeltaSum = 0
					for i = 1, math.min(4, #upgrades) do
						topGainSum = topGainSum + math.min(120, upgrades[i].pct or 0)
						topDeltaSum = topDeltaSum + (upgrades[i].delta or 0)
					end
					local bestPct = (upgrades[1] and upgrades[1].pct) or 0
					local midL = (src.minL + src.maxL) * 0.5
					local lvlBonus = math.max(0, 18 - math.abs(myLvl - midL) * 2.2)

					-- Real weighted score drives the ranking; usable drop count only acts as tie-breaker while items cache
					local weightedScore = (topGainSum * 1.1) + (#upgrades * 14) + (bestPct * 0.8) + lvlBonus
					if #upgrades == 0 and uncachedCount > 0 then
						weightedScore = (usableCount * 4.5) + lvlBonus
					elseif #upgrades == 0 then
						weightedScore = math.max(1, (usableCount * 1.5) + (lvlBonus * 0.5))
					end

					if #upgrades > 0 and bestPct >= 15 then
						fitTag = "Top-Upgrade"
					elseif #upgrades > 0 then
						fitTag = #upgrades .. " Upgrades"
					elseif uncachedCount > 0 then
						fitTag = "Lade Stats..."
					end

					local entry = {
						src = src,
						score = math.floor(weightedScore * 10 + 0.5) / 10,
						upgrades = upgrades,
						upgradeCount = #upgrades,
						usableCount = usableCount,
						uncachedCount = uncachedCount,
						bestPct = math.floor(bestPct * 10 + 0.5) / 10,
						totalGainPct = math.floor(topGainSum * 10 + 0.5) / 10,
						totalDelta = math.floor(topDeltaSum * 10 + 0.5) / 10,
						ilvlDelta = src.ilvl - myIlvl,
						fitTag = fitTag,
						specKey = specKey,
					}
					if inCurrent then
						table.insert(current, entry)
					else
						table.insert(upcoming, entry)
					end
				end
			end
		end
	end

	table.sort(current, function(a, b)
		if a.score ~= b.score then return a.score > b.score end
		if a.upgradeCount ~= b.upgradeCount then return a.upgradeCount > b.upgradeCount end
		return a.src.minL < b.src.minL
	end)
	table.sort(upcoming, function(a, b)
		if a.src.minL ~= b.src.minL then return a.src.minL < b.src.minL end
		return a.score > b.score
	end)

	self._roadmapPendingCache = totalPendingCache
	return current, upcoming, profile, capTotals
end

-- ============================================================================
-- PERSISTENT STORAGE & CUSTOM STAT WEIGHTS
-- ============================================================================
function PluribusGearAdvisor:GetGearDB()
	local db = PluribusHive:GetDB()
	db.gearAdvisor = db.gearAdvisor or db.gearJudge or {
		specOverride = {},
		customWeights = {}, -- [class:spec] = { [STAT] = weight }
		altGear = {},
		showXpBar = false,
	}
	db.gearAdvisor.customWeights = db.gearAdvisor.customWeights or {}
	db.gearAdvisor.specOverride = db.gearAdvisor.specOverride or {}
	db.gearAdvisor.altGear = db.gearAdvisor.altGear or {}
	return db.gearAdvisor
end

function PluribusGearAdvisor:GetActiveProfile(classOverride, specOverride)
	local cls = classOverride or (PluribusHive and PluribusHive:GetPlayerClass()) or "WARRIOR"
	local classTable = SPEC_PROFILES[cls] or SPEC_PROFILES.WARRIOR
	local gdb = self:GetGearDB()
	local me = PluribusHive and PluribusHive:GetPlayerShortName() or "Player"
	local chosenSpec = specOverride or (not classOverride and gdb.specOverride[me])
	local myLvl = (not classOverride and UnitLevel and UnitLevel("player")) or 60

	local rev = self._gearRevision or 1
	if self._activeProfileCacheRev ~= rev or type(self._activeProfileCache) ~= "table" then
		self._activeProfileCache = {}
		self._activeProfileCacheRev = rev
	end
	local cacheKey = tostring(cls) .. "|" .. tostring(chosenSpec or "") .. "|" .. tostring(myLvl) .. "|" .. (classOverride and "1" or "0")
	local cached = self._activeProfileCache[cacheKey]
	if cached then
		return cached.baseKey, cached.profile
	end

	local talentInfo = (not classOverride) and self:GetLiveTalentDistribution(cls) or nil
	local isAutoTalent = false

	local baseKey, baseProf
	if chosenSpec and classTable[chosenSpec] then
		baseKey, baseProf = chosenSpec, classTable[chosenSpec]
	elseif talentInfo and talentInfo.total > 0 and classTable[talentInfo.dominantSpec] then
		baseKey = talentInfo.dominantSpec
		baseProf = classTable[baseKey]
		isAutoTalent = true
	end
	if not baseProf then
		for k, v in pairs(classTable) do
			baseKey, baseProf = k, v
			break
		end
	end

	-- Clone weights so we can apply talent-distribution blending, level scaling, and user custom weights cleanly
	local merged = {}
	for k, v in pairs(baseProf.weights or {}) do merged[k] = v end

	-- Sharpie-style Talent-Distribution Hybrid Blending (when auto-detecting from real talents!)
	if isAutoTalent and talentInfo and talentInfo.total >= 5 then
		local blend = {}
		for treeIdx = 1, 3 do
			local frac = (talentInfo.pts[treeIdx] or 0) / talentInfo.total
			if frac >= 0.15 then
				local tSpec = talentInfo.treeSpecs[treeIdx]
				local tProf = tSpec and classTable[tSpec]
				if tProf and tProf.weights then
					for statK, statW in pairs(tProf.weights) do
						blend[statK] = (blend[statK] or 0) + (statW * frac)
					end
				end
			end
		end
		if next(blend) then
			for statK, blendedW in pairs(blend) do
				-- Keep 70% primary profile identity + 30% hybrid talent-split weighting
				local primaryW = merged[statK] or 0
				merged[statK] = math.floor(((primaryW * 0.70) + (blendedW * 0.30)) * 10 + 0.5) / 10
			end
		end
	end

	-- Sharpie-style Leveling Curve Scaling (Lv 1-57: Stamina/Spirit matter more, Raid Boss Hit Cap scales smoothly!)
	if myLvl < 58 then
		local lvlRatio = math.max(0.25, myLvl / 60)
		if merged.HIT then merged.HIT = math.floor((merged.HIT * (0.45 + 0.55 * lvlRatio)) * 10 + 0.5) / 10 end
		if merged.SPELLHIT then merged.SPELLHIT = math.floor((merged.SPELLHIT * (0.40 + 0.60 * lvlRatio)) * 10 + 0.5) / 10 end
		if merged.STA then merged.STA = math.floor((merged.STA * 1.35) * 10 + 0.5) / 10 end
		if merged.SPI and (merged.INT or merged.HEAL or merged.SP) then
			merged.SPI = math.floor((math.max(merged.SPI, 0.8) * 1.35) * 10 + 0.5) / 10
		end
	end

	-- Apply user-edited custom weights on top
	local wKey = cls .. ":" .. tostring(baseKey)
	local custom = gdb.customWeights[wKey]
	if custom then
		for k, v in pairs(custom) do merged[k] = v end
	end

	local profile = {
		label = baseProf.label,
		caps = baseProf.caps,
		preferSlowMH = baseProf.preferSlowMH,
		talents = baseProf.talents,
		weights = merged,
		talentInfo = talentInfo,
		isAutoTalent = isAutoTalent,
	}
	self._activeProfileCache[cacheKey] = {
		baseKey = baseKey,
		profile = profile,
	}
	return baseKey, profile
end

function PluribusGearAdvisor:AdjustCustomWeight(statKey, delta)
	local cls = PluribusHive:GetPlayerClass()
	local specKey, profile = self:GetActiveProfile()
	local gdb = self:GetGearDB()
	local wKey = cls .. ":" .. tostring(specKey)
	gdb.customWeights[wKey] = gdb.customWeights[wKey] or {}
	local cur = (gdb.customWeights[wKey][statKey] ~= nil) and gdb.customWeights[wKey][statKey] or (profile.weights[statKey] or 0)
	local nextVal = math.max(0, math.floor((cur + delta) * 10 + 0.5) / 10)
	gdb.customWeights[wKey][statKey] = nextVal
	self:InvalidateGearCaches(false)
end

function PluribusGearAdvisor:ResetCustomWeights()
	local cls = PluribusHive:GetPlayerClass()
	local specKey = self:GetActiveProfile()
	local gdb = self:GetGearDB()
	gdb.customWeights[cls .. ":" .. tostring(specKey)] = nil
	self:InvalidateGearCaches(false)
end

-- ============================================================================
-- DUAL EN + DE HIDDEN TOOLTIP + GetItemStats REAL STAT PARSER
-- ============================================================================
function PluribusGearAdvisor:GetScanTooltip()
	if not self.scanTooltip then
		local tt = CreateFrame("GameTooltip", "PluribusGearAdvisorScanTT", UIParent, "GameTooltipTemplate")
		tt:SetOwner(UIParent, "ANCHOR_NONE")
		tt._plbIsScanner = true
		self.scanTooltip = tt
	end
	return self.scanTooltip
end

local function EscapeLuaPattern(s)
	return tostring(s or ""):gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
end

local function AddUniqueLower(list, val)
	if type(val) ~= "string" or val == "" then return end
	local low = val:lower()
	for i = 1, #list do
		if list[i] == low then return end
	end
	list[#list + 1] = low
end

local function AddUniquePattern(list, prefix, label, suffix)
	if type(label) ~= "string" or label == "" then return end
	local pat = prefix .. EscapeLuaPattern(label:lower()) .. (suffix or "")
	for i = 1, #list do
		if list[i] == pat then return end
	end
	list[#list + 1] = pat
end

local _statLocaleCache = nil
local _statLocaleTag = nil

local function GetLocalizedStatPatterns()
	local loc = (GetLocale and GetLocale()) or "enUS"
	if _statLocaleCache and _statLocaleTag == loc then
		return _statLocaleCache
	end
	local t = {
		primary = {
			STR = {}, AGI = {}, STA = {}, INT = {}, SPI = {},
		},
		armor = {},
		dps = {},
		speed = {},
		skipPrefixes = {},
		secondary = {
			HEAL = {}, SP = {}, SHADOW = {}, FROST = {}, FIRE = {}, NATURE = {}, ARCANE = {},
			RAP = {}, AP = {}, SPELLHIT = {}, HIT = {}, SPELLCRIT = {}, CRIT = {},
			MP5 = {}, DEF = {}, DODGE = {}, PARRY = {}, BLOCK = {},
		},
	}

	-- Primary stats: WoW client globals first (supports all locales: enUS, deDE, frFR, esES, ruRU, zhCN, etc.) + EN/DE fallbacks
	local primDefs = {
		{ key = "STR", g1 = _G.ITEM_MOD_STRENGTH_SHORT, g2 = _G.SPELL_STAT1_NAME, fallbacks = { "strength", "stärke" } },
		{ key = "AGI", g1 = _G.ITEM_MOD_AGILITY_SHORT,  g2 = _G.SPELL_STAT2_NAME, fallbacks = { "agility", "beweglichkeit" } },
		{ key = "STA", g1 = _G.ITEM_MOD_STAMINA_SHORT,  g2 = _G.SPELL_STAT3_NAME, fallbacks = { "stamina", "ausdauer" } },
		{ key = "INT", g1 = _G.ITEM_MOD_INTELLECT_SHORT, g2 = _G.SPELL_STAT4_NAME, fallbacks = { "intellect", "intelligenz" } },
		{ key = "SPI", g1 = _G.ITEM_MOD_SPIRIT_SHORT,   g2 = _G.SPELL_STAT5_NAME, fallbacks = { "spirit", "willenskraft" } },
	}
	for _, def in ipairs(primDefs) do
		local bucket = t.primary[def.key]
		AddUniquePattern(bucket, "%+(%d+)%s+", def.g1)
		AddUniquePattern(bucket, "%+(%d+)%s+", def.g2)
		for _, fb in ipairs(def.fallbacks) do
			AddUniquePattern(bucket, "%+(%d+)%s+", fb)
		end
	end

	-- Armor, DPS, Speed
	AddUniquePattern(t.armor, "^(%d+)%s+", _G.ARMOR)
	AddUniquePattern(t.armor, "^(%d+)%s+", _G.RESISTANCE0_NAME)
	AddUniquePattern(t.armor, "^(%d+)%s+", "armor")
	AddUniquePattern(t.armor, "^(%d+)%s+", "rüstung")

	if type(_G.DPS_TEMPLATE) == "string" then
		local stripped = _G.DPS_TEMPLATE:gsub("%%[%.%d]*[fsd]", ""):gsub("[%(%)]", ""):match("^%s*(.-)%s*$")
		if stripped and stripped ~= "" then
			AddUniquePattern(t.dps, "%(([%d%.%,]+)%s+", stripped, "%)")
		end
	end
	AddUniquePattern(t.dps, "%(([%d%.%,]+)%s+", "damage per second", "%)")
	AddUniquePattern(t.dps, "%(([%d%.%,]+)%s+", "schaden pro sekunde", "%)")

	AddUniquePattern(t.speed, "", _G.SPEED, "%s+([%d%.%,]+)")
	AddUniquePattern(t.speed, "", "speed", "%s+([%d%.%,]+)")
	AddUniquePattern(t.speed, "", "tempo", "%s+([%d%.%,]+)")

	-- Skip prefixes (Set, Use, Chance on Hit)
	AddUniqueLower(t.skipPrefixes, _G.ITEM_SPELL_TRIGGER_ONUSE)
	AddUniqueLower(t.skipPrefixes, _G.ITEM_SPELL_TRIGGER_ONPROC)
	AddUniqueLower(t.skipPrefixes, "set:")
	AddUniqueLower(t.skipPrefixes, "use:")
	AddUniqueLower(t.skipPrefixes, "benutzen:")
	AddUniqueLower(t.skipPrefixes, "chance on hit:")
	AddUniqueLower(t.skipPrefixes, "chance bei treffer:")
	AddUniqueLower(t.skipPrefixes, "trefferchance:")

	-- Secondary stats (localized WoW globals + EN/DE phrases)
	local secDefs = {
		{ key = "HEAL",      g1 = _G.ITEM_MOD_SPELL_HEALING_DONE_SHORT, vals = { "healing done by spells", "heilung durch zauber", "healing spells" } },
		{ key = "SP",        g1 = _G.ITEM_MOD_SPELL_POWER_SHORT, g2 = _G.ITEM_MOD_SPELL_DAMAGE_DONE_SHORT, vals = { "damage and healing done by magical", "schaden und heilung durch magische", "spell power", "zaubermacht" } },
		{ key = "SHADOW",    vals = { "shadow spells", "schattenzauber" } },
		{ key = "FROST",     vals = { "frost spells", "frostzauber" } },
		{ key = "FIRE",      vals = { "fire spells", "feuerzauber" } },
		{ key = "NATURE",    vals = { "nature spells", "naturzauber" } },
		{ key = "ARCANE",    vals = { "arcane spells", "arkanzauber" } },
		{ key = "RAP",       g1 = _G.ITEM_MOD_RANGED_ATTACK_POWER_SHORT, vals = { "ranged attack power", "distanzangriffskraft" } },
		{ key = "AP",        g1 = _G.ITEM_MOD_ATTACK_POWER_SHORT, g2 = _G.ATTACK_POWER, vals = { "attack power", "angriffskraft" } },
		{ key = "SPELLHIT",  g1 = _G.ITEM_MOD_HIT_SPELL_RATING_SHORT, vals = { "chance to hit with spells", "trefferchance mit zaubern" } },
		{ key = "HIT",       g1 = _G.ITEM_MOD_HIT_RATING_SHORT, g2 = _G.ITEM_MOD_HIT_MELEE_RATING_SHORT, vals = { "chance to hit", "trefferchance" } },
		{ key = "SPELLCRIT", g1 = _G.ITEM_MOD_CRIT_SPELL_RATING_SHORT, vals = { "critical strike with spells", "kritischen zaubertreffer" } },
		{ key = "CRIT",      g1 = _G.ITEM_MOD_CRIT_RATING_SHORT, g2 = _G.ITEM_MOD_CRIT_MELEE_RATING_SHORT, vals = { "critical strike", "kritischen treffer" } },
		{ key = "MP5",       g1 = _G.ITEM_MOD_POWER_REGEN0_SHORT, vals = { "mana per 5", "mana alle 5" } },
		{ key = "DEF",       g1 = _G.ITEM_MOD_DEFENSE_SKILL_RATING_SHORT, g2 = _G.DEFENSE, vals = { "defense", "verteidigung" } },
		{ key = "DODGE",     g1 = _G.ITEM_MOD_DODGE_RATING_SHORT, g2 = _G.STAT_DODGE, vals = { "dodge", "auszuweichen", "ausweichwertung" } },
		{ key = "PARRY",     g1 = _G.ITEM_MOD_PARRY_RATING_SHORT, g2 = _G.STAT_PARRY, vals = { "parry", "parieren" } },
		{ key = "BLOCK",     g1 = _G.ITEM_MOD_BLOCK_RATING_SHORT, g2 = _G.STAT_BLOCK, vals = { "block", "blocken" } },
	}
	for _, def in ipairs(secDefs) do
		local bucket = t.secondary[def.key]
		AddUniqueLower(bucket, def.g1)
		AddUniqueLower(bucket, def.g2)
		for _, phrase in ipairs(def.vals) do
			AddUniqueLower(bucket, phrase)
		end
	end

	_statLocaleCache = t
	_statLocaleTag = loc
	return t
end

local function MatchAnyPhrase(low, phrases)
	for i = 1, #phrases do
		if low:find(phrases[i], 1, true) then
			return true
		end
	end
	return false
end

local PRIMARY_STAT_ORDER = { "STR", "AGI", "STA", "INT", "SPI" }
local SECONDARY_STAT_ORDER = {
	"HEAL", "SP", "SHADOW", "FROST", "FIRE", "NATURE", "ARCANE",
	"RAP", "AP", "SPELLHIT", "HIT", "SPELLCRIT", "CRIT",
	"MP5", "DEF", "DODGE", "PARRY", "BLOCK",
}

function PluribusGearAdvisor:ParseTooltipLine(line, stats)
	if type(line) ~= "string" or line == "" then return end
	local clean = line:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	local low = clean:lower():match("^%s*(.-)%s*$") or ""
	if low == "" then return end

	local lp = GetLocalizedStatPatterns()

	-- Skip inactive Set bonuses, temporary Use/Benutzen effects, and Chance-on-Hit / Trefferchance procs
	if low:match("^%(%d+%)%s*set:") then return end
	for i = 1, #lp.skipPrefixes do
		local pfx = lp.skipPrefixes[i]
		if low:sub(1, #pfx) == pfx then
			return
		end
	end

	-- Primary stats (client-localized globals + EN/DE)
	for i = 1, #PRIMARY_STAT_ORDER do
		local statKey = PRIMARY_STAT_ORDER[i]
		local pats = lp.primary[statKey]
		for j = 1, #pats do
			local v = tonumber(low:match(pats[j]))
			if v then
				stats[statKey] = stats[statKey] + v
				return
			end
		end
	end

	-- Armor
	for i = 1, #lp.armor do
		local v = tonumber(low:match(lp.armor[i]))
		if v then
			stats.ARMOR = math.max(stats.ARMOR, v)
			return
		end
	end

	-- Weapon DPS & Speed (handles decimal comma in German/European locales!)
	for i = 1, #lp.dps do
		local dpsStr = low:match(lp.dps[i])
		if dpsStr then
			stats.DPS = math.max(stats.DPS, tonumber((dpsStr:gsub(",", "."))) or 0)
			return
		end
	end
	for i = 1, #lp.speed do
		local spdStr = low:match(lp.speed[i])
		if spdStr then
			stats.SPEED = tonumber((spdStr:gsub(",", "."))) or stats.SPEED
			return
		end
	end

	-- Equip / Anlegen secondary stats
	local num = tonumber(clean:match("(%d+)"))
	if not num then return end

	for i = 1, #SECONDARY_STAT_ORDER do
		local sKey = SECONDARY_STAT_ORDER[i]
		if MatchAnyPhrase(low, lp.secondary[sKey]) then
			stats[sKey] = stats[sKey] + num
			if sKey == "SP" then
				stats.HEAL = stats.HEAL + num
			end
			return
		end
	end
end

local STAT_CACHE_MAX_ENTRIES = 600

local function NormalizeStatCacheKey(itemLinkOrID)
	if type(itemLinkOrID) == "number" then
		return itemLinkOrID
	end
	if type(itemLinkOrID) == "string" then
		local itemID, ench, g1, g2, g3, g4, suffix = itemLinkOrID:match("item:(%d+):([^:]*):([^:]*):([^:]*):([^:]*):([^:]*):([^:|]*)")
		if itemID then
			local idNum = tonumber(itemID)
			local enchNum = tonumber(ench) or 0
			local g1Num = tonumber(g1) or 0
			local g2Num = tonumber(g2) or 0
			local g3Num = tonumber(g3) or 0
			local g4Num = tonumber(g4) or 0
			local sufNum = tonumber(suffix) or 0
			if enchNum == 0 and g1Num == 0 and g2Num == 0 and g3Num == 0 and g4Num == 0 and sufNum == 0 then
				return idNum
			end
			return string.format("%d:%d:%d:%d:%d:%d:%d", idNum, enchNum, g1Num, g2Num, g3Num, g4Num, sufNum)
		end
		local bareID = itemLinkOrID:match("item:(%d+)") or itemLinkOrID:match("^(%d+)$")
		if bareID then
			return tonumber(bareID)
		end
	end
	return tostring(itemLinkOrID)
end

local function StoreStatCacheEntry(advisor, key, rec)
	if not key or not rec then return end
	local cache = advisor.statCache
	if cache[key] == nil then
		local order = advisor._statCacheOrder
		if not order then
			order = {}
			advisor._statCacheOrder = order
			advisor._statCacheHead = 1
			advisor._statCacheTail = 0
		end
		local tail = (advisor._statCacheTail or 0) + 1
		advisor._statCacheTail = tail
		order[tail] = key
		advisor._statCacheCount = (advisor._statCacheCount or 0) + 1
		local head = advisor._statCacheHead or 1
		while advisor._statCacheCount > STAT_CACHE_MAX_ENTRIES and head <= tail do
			local oldKey = order[head]
			order[head] = nil
			head = head + 1
			if oldKey ~= nil and cache[oldKey] ~= nil then
				cache[oldKey] = nil
				advisor._statCacheCount = advisor._statCacheCount - 1
			end
		end
		advisor._statCacheHead = head
	end
	cache[key] = rec
end

function PluribusGearAdvisor:InvalidateGearCaches(clearStats)
	self._gearRevision = (self._gearRevision or 1) + 1
	self._evalCache = {}
	self._evalCtxRev = nil
	self._activeProfileCache = {}
	self._activeProfileCacheRev = nil
	self._capTotalsCache = nil
	self._capTotalsRev = 0
	self._setCountsCache = nil
	self._setCountsRev = 0
	self._simProfCache = {}
	if clearStats then
		self.statCache = {}
		self._statCacheCount = 0
		self._statCacheOrder = nil
		self._statCacheHead = 1
		self._statCacheTail = 0
	end
end

local function TakeMaxStat(stats, k, val)
	if val and val > (stats[k] or 0) then
		stats[k] = val
	end
end

function PluribusGearAdvisor:ExtractItemStats(itemLinkOrID)
	local emptyStats = {
		STR = 0, AGI = 0, STA = 0, INT = 0, SPI = 0,
		AP = 0, RAP = 0, CRIT = 0, HIT = 0,
		SP = 0, HEAL = 0, SHADOW = 0, FROST = 0, FIRE = 0, NATURE = 0, ARCANE = 0,
		SPELLCRIT = 0, SPELLHIT = 0, MP5 = 0,
		DEF = 0, DODGE = 0, PARRY = 0, BLOCK = 0,
		ARMOR = 0, DPS = 0, SPEED = 0,
	}
	if not itemLinkOrID then return emptyStats, nil, 0, 0, 1, nil, nil end

	local cacheKey = NormalizeStatCacheKey(itemLinkOrID)
	if self.statCache[cacheKey] then
		local c = self.statCache[cacheKey]
		return c.stats, c.equipLoc, c.ilvl, c.reqLevel, c.quality, c.name, c.link
	end

	local name, link, quality, ilvl, reqLevel, _, _, _, equipLoc = PluribusUtils:GetItemInfo(itemLinkOrID)
	if (not equipLoc or equipLoc == "") then
		local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
		if getInstant then
			local okI, _, _, _, instantLoc = pcall(getInstant, link or itemLinkOrID)
			if okI and instantLoc and instantLoc ~= "" then
				equipLoc = instantLoc
			end
		end
	end

	local target = link or itemLinkOrID
	local resolvedKey = NormalizeStatCacheKey(target)

	if self.statCache[resolvedKey] then
		local c = self.statCache[resolvedKey]
		return c.stats, c.equipLoc, c.ilvl, c.reqLevel, c.quality, c.name, c.link
	end

	local resIlvl = tonumber(ilvl) or 0
	local resReq = tonumber(reqLevel) or 0
	local resQual = tonumber(quality) or 1

	-- FAST PATH (Issue #11): Never trigger synchronous ScanTT:SetHyperlink tooltip layout for non-equippable items
	-- (food, potions, reagents, trade goods, quest items, bags, gray trash)!
	if not equipLoc or equipLoc == "" or not EQUIP_SLOTS[equipLoc] then
		if name or equipLoc then
			local rec = {
				stats = emptyStats, equipLoc = equipLoc, ilvl = resIlvl,
				reqLevel = resReq, quality = resQual, name = name, link = link,
			}
			StoreStatCacheEntry(self, resolvedKey, rec)
		end
		return emptyStats, equipLoc, resIlvl, resReq, resQual, name, link
	end

	local stats = emptyStats

	-- Pass 1: Scan real rendered item tooltip text (accurate in Classic 1.60.1 EN + DE!)
	-- Guarded with _scanningTooltip so TooltipDataProcessor never re-enters ExtractItemStats
	local ttParsedAny = false
	if not self._scanningTooltip and type(target) == "string" and target:find("item:", 1, true) then
		local tt = self:GetScanTooltip()
		if tt and tt.SetHyperlink then
			self._scanningTooltip = true
			tt:ClearLines()
			local ok = pcall(tt.SetHyperlink, tt, target)
			if ok then
				local nLines = tt:NumLines() or 0
				for i = 2, nLines do
					local lfs = _G["PluribusGearAdvisorScanTTTextLeft" .. i]
					local rfs = _G["PluribusGearAdvisorScanTTTextRight" .. i]
					local lTxt = lfs and lfs:GetText()
					local rTxt = rfs and rfs:GetText()
					if lTxt then self:ParseTooltipLine(lTxt, stats) ttParsedAny = true end
					if rTxt then self:ParseTooltipLine(rTxt, stats) end
				end
			end
			self._scanningTooltip = false
		end
	end

	-- Pass 2: Merge GetItemStats (fills anything tooltip didn't expose)
	if GetItemStats and target then
		local ok, raw = pcall(GetItemStats, target)
		if ok and type(raw) == "table" then
			TakeMaxStat(stats, "STR", raw["ITEM_MOD_STRENGTH_SHORT"])
			TakeMaxStat(stats, "AGI", raw["ITEM_MOD_AGILITY_SHORT"])
			TakeMaxStat(stats, "STA", raw["ITEM_MOD_STAMINA_SHORT"])
			TakeMaxStat(stats, "INT", raw["ITEM_MOD_INTELLECT_SHORT"])
			TakeMaxStat(stats, "SPI", raw["ITEM_MOD_SPIRIT_SHORT"])
			TakeMaxStat(stats, "AP", raw["ITEM_MOD_ATTACK_POWER_SHORT"])
			TakeMaxStat(stats, "RAP", raw["ITEM_MOD_RANGED_ATTACK_POWER_SHORT"])
			TakeMaxStat(stats, "CRIT", (raw["ITEM_MOD_CRIT_RATING_SHORT"] or 0) + (raw["ITEM_MOD_CRIT_MELEE_RATING_SHORT"] or 0))
			TakeMaxStat(stats, "HIT", (raw["ITEM_MOD_HIT_RATING_SHORT"] or 0) + (raw["ITEM_MOD_HIT_MELEE_RATING_SHORT"] or 0))
			TakeMaxStat(stats, "SP", (raw["ITEM_MOD_SPELL_POWER_SHORT"] or 0) + (raw["ITEM_MOD_SPELL_DAMAGE_DONE_SHORT"] or 0))
			TakeMaxStat(stats, "HEAL", raw["ITEM_MOD_SPELL_HEALING_DONE_SHORT"] or stats.SP)
			TakeMaxStat(stats, "SPELLCRIT", raw["ITEM_MOD_CRIT_SPELL_RATING_SHORT"])
			TakeMaxStat(stats, "SPELLHIT", raw["ITEM_MOD_HIT_SPELL_RATING_SHORT"])
			TakeMaxStat(stats, "MP5", raw["ITEM_MOD_POWER_REGEN0_SHORT"])
			TakeMaxStat(stats, "DEF", raw["ITEM_MOD_DEFENSE_SKILL_RATING_SHORT"])
			TakeMaxStat(stats, "DODGE", raw["ITEM_MOD_DODGE_RATING_SHORT"])
			TakeMaxStat(stats, "PARRY", raw["ITEM_MOD_PARRY_RATING_SHORT"])
			TakeMaxStat(stats, "BLOCK", raw["ITEM_MOD_BLOCK_RATING_SHORT"])
			TakeMaxStat(stats, "ARMOR", raw["RESISTANCE0_NAME"])
			TakeMaxStat(stats, "DPS", raw["ITEM_MOD_DAMAGE_PER_SECOND_SHORT"])
		end
	end

	if ttParsedAny or resIlvl > 0 then
		local rec = {
			stats = stats, equipLoc = equipLoc, ilvl = resIlvl,
			reqLevel = resReq, quality = resQual, name = name, link = link,
		}
		StoreStatCacheEntry(self, resolvedKey, rec)
	end
	return stats, equipLoc, resIlvl, resReq, resQual, name, link
end

function PluribusGearAdvisor:GetCurrentCapTotals()
	local rev = self._gearRevision or 1
	if self._capTotalsCache and self._capTotalsRev == rev then
		return self._capTotalsCache
	end
	local totals = { hit = 0, spellHit = 0, defense = (UnitLevel and UnitLevel("player") or 60) * 5, crit = 0, avgIlvl = 0, equippedCount = 0 }
	if not GetInventoryItemLink then
		self._capTotalsCache = totals
		self._capTotalsRev = rev
		return totals
	end
	local ilvlSum = 0
	for slot = 1, 18 do
		if slot ~= 4 then
			local link = GetInventoryItemLink("player", slot)
			if link then
				local st, _, ilvl = self:ExtractItemStats(link)
				totals.hit = totals.hit + (st.HIT or 0)
				totals.spellHit = totals.spellHit + (st.SPELLHIT or 0)
				totals.defense = totals.defense + (st.DEF or 0)
				totals.crit = totals.crit + (st.CRIT or 0) + (st.SPELLCRIT or 0)
				if ilvl and ilvl > 0 then
					ilvlSum = ilvlSum + ilvl
					totals.equippedCount = totals.equippedCount + 1
				end
			end
		end
	end
	if totals.equippedCount > 0 then
		totals.avgIlvl = math.floor(ilvlSum / totals.equippedCount + 0.5)
	end
	self._capTotalsCache = totals
	self._capTotalsRev = rev
	return totals
end

function PluribusGearAdvisor:ScoreItem(itemLinkOrID, profile, capTotals)
	local stats, equipLoc, ilvl, reqLevel, quality, name, link = self:ExtractItemStats(itemLinkOrID)
	if not equipLoc or not EQUIP_SLOTS[equipLoc] then
		return nil
	end
	local _, activeProf = self:GetActiveProfile()
	profile = profile or activeProf
	capTotals = capTotals or self:GetCurrentCapTotals()

	local w = profile.weights or {}
	local caps = profile.caps or {}
	local score = 0

	for k, val in pairs(stats) do
		if val ~= 0 and w[k] then
			local mult = 1.0
			if k == "HIT" and caps.hit and caps.hit > 0 and capTotals.hit >= caps.hit then
				mult = 0.25
			elseif k == "SPELLHIT" and caps.spellHit and caps.spellHit > 0 and capTotals.spellHit >= caps.spellHit then
				mult = 0.25
			elseif k == "DEF" and caps.defense and caps.defense > 0 and capTotals.defense >= caps.defense then
				mult = 0.35
			end
			score = score + (val * w[k] * mult)
		end
	end

	-- Slow Main-Hand weapon bonus for Melee instant-strike specs (Mortal Strike, Sinister Strike, Stormstrike, Seal of Command)
	if profile.preferSlowMH and (stats.SPEED or 0) >= 2.4 and (stats.DPS or 0) > 0 and
		(equipLoc == "INVTYPE_2HWEAPON" or equipLoc == "INVTYPE_WEAPON" or equipLoc == "INVTYPE_WEAPONMAINHAND") then
		score = score + ((stats.SPEED - 2.2) * (stats.DPS * 0.45))
	end

	if score <= 0 and ilvl > 0 then
		score = ilvl * (1 + (math.max(1, quality) - 1) * 0.22)
	end

	return {
		score = math.floor(score * 10 + 0.5) / 10,
		stats = stats,
		equipLoc = equipLoc,
		ilvl = ilvl,
		reqLevel = reqLevel,
		quality = quality,
		name = name,
		link = link,
	}
end

-- ============================================================================
-- PRE-SIMULATED PYTHON GEARSIM LOOKUP (ITEMS + SET BONUSES + LEVEL + TALENTS + SPELLS)
-- ============================================================================
local ROLE_LABELS = {
	melee_dps = "Nahkampf-DPS",
	ranged_dps = "Fernkampf-DPS",
	caster_dps = "Zauber-DPS",
	tank = "Tank",
	healer = "Heiler",
}

local CLASS_ROLES = {
	WARRIOR = { "melee_dps", "tank" },
	PALADIN = { "healer", "tank", "melee_dps" },
	HUNTER  = { "ranged_dps" },
	ROGUE   = { "melee_dps" },
	PRIEST  = { "healer", "caster_dps" },
	SHAMAN  = { "healer", "caster_dps", "melee_dps" },
	MAGE    = { "caster_dps" },
	WARLOCK = { "caster_dps" },
	DRUID   = { "healer", "tank", "melee_dps", "caster_dps" },
}

local EQUIPLOC_TO_SIMSLOT = {
	INVTYPE_HEAD = "Head", INVTYPE_NECK = "Neck", INVTYPE_SHOULDER = "Shoulder",
	INVTYPE_CLOAK = "Back", INVTYPE_CHEST = "Chest", INVTYPE_ROBE = "Chest",
	INVTYPE_WRIST = "Wrist", INVTYPE_HAND = "Hands", INVTYPE_WAIST = "Waist",
	INVTYPE_LEGS = "Legs", INVTYPE_FEET = "Feet", INVTYPE_FINGER = "Finger1",
	INVTYPE_TRINKET = "Trinket1", INVTYPE_WEAPONMAINHAND = "MainHand",
	INVTYPE_WEAPON = "MainHand", INVTYPE_2HWEAPON = "MainHand",
	INVTYPE_WEAPONOFFHAND = "OffHand", INVTYPE_SHIELD = "OffHand",
	INVTYPE_HOLDABLE = "OffHand", INVTYPE_RANGED = "Ranged",
	INVTYPE_RANGEDRIGHT = "Ranged", INVTYPE_THROWN = "Ranged", INVTYPE_RELIC = "Ranged",
}

local SIMSLOT_TO_RANK_KEY = {
	Head = "HeadSlot", Neck = "NeckSlot", Shoulder = "ShoulderSlot",
	Back = "BackSlot", Chest = "ChestSlot", Wrist = "WristSlot",
	Hands = "HandsSlot", Waist = "WaistSlot", Legs = "LegsSlot",
	Feet = "FeetSlot", Finger1 = "Finger0Slot", Finger2 = "Finger1Slot",
	Trinket1 = "Trinket0Slot", Trinket2 = "Trinket1Slot",
	MainHand = "MainHandSlot", OffHand = "SecondaryHandSlot", Ranged = "RangedSlot",
}

function PluribusGearAdvisor:GetGearSimDB()
	if _G.PluribusDB and _G.PluribusDB.GetGearSim then
		return _G.PluribusDB:GetGearSim()
	end
	return _G.PluribusGearSimDB or (_G.PluribusDB and _G.PluribusDB.GearSim)
end

function PluribusGearAdvisor:GetSelectedSimRole()
	local gdb = self:GetGearDB()
	local _, cls = UnitClass and UnitClass("player")
	cls = cls or "WARRIOR"
	local valid = CLASS_ROLES[cls] or { "melee_dps" }
	if gdb.simRole then
		for _, r in ipairs(valid) do
			if r == gdb.simRole then return r end
		end
	end
	gdb.simRole = valid[1]
	return gdb.simRole
end

function PluribusGearAdvisor:CycleSimRole()
	local gdb = self:GetGearDB()
	local _, cls = UnitClass and UnitClass("player")
	cls = cls or "WARRIOR"
	local valid = CLASS_ROLES[cls] or { "melee_dps" }
	local cur = self:GetSelectedSimRole()
	for i, r in ipairs(valid) do
		if r == cur then
			gdb.simRole = valid[(i % #valid) + 1]
			break
		end
	end
	self:InvalidateGearCaches(false)
	self:ScheduleBagUpgradeArrowsRefresh()
	self:RefreshCharacterDrawer()
	self:RefreshTalentOverlay()
	return gdb.simRole
end

function PluribusGearAdvisor:GetActiveGearSimProfile(levelOverride)
	local gs = self:GetGearSimDB()
	if not gs or not gs.profiles then return nil, nil end
	local _, cls = UnitClass and UnitClass("player")
	cls = cls or "WARRIOR"
	local role = self:GetSelectedSimRole()
	local myLvl = tonumber(levelOverride) or (UnitLevel and UnitLevel("player")) or 60
	local pCacheKey = cls .. ":" .. role .. ":" .. tostring(myLvl)
	self._simProfCache = self._simProfCache or {}
	local cached = self._simProfCache[pCacheKey]
	if cached ~= nil then
		return (cached ~= false and cached or nil), gs
	end
	local bestLvl, bestProf = -1, nil
	local prefix = cls .. ":" .. role .. ":"
	for pKey, prof in pairs(gs.profiles) do
		if pKey:sub(1, #prefix) == prefix then
			local lv = tonumber(pKey:sub(#prefix + 1)) or 0
			if lv <= myLvl and lv > bestLvl then
				bestLvl = lv
				bestProf = prof
			end
		end
	end
	if not bestProf then
		-- Fallback to lowest available bracket for this class/role
		local lowLvl = 999
		for pKey, prof in pairs(gs.profiles) do
			if pKey:sub(1, #prefix) == prefix then
				local lv = tonumber(pKey:sub(#prefix + 1)) or 999
				if lv < lowLvl then lowLvl = lv; bestProf = prof end
			end
		end
	end
	self._simProfCache[pCacheKey] = bestProf or false
	return bestProf, gs
end

function PluribusGearAdvisor:GetEquippedSetCounts()
	local rev = self._gearRevision or 1
	if self._setCountsCache and self._setCountsRev == rev then
		return self._setCountsCache
	end
	local gs = self:GetGearSimDB()
	local counts = {}
	if not gs or not gs.items or not GetInventoryItemLink then
		self._setCountsCache = counts
		self._setCountsRev = rev
		return counts
	end
	for invSlot = 1, 18 do
		local lnk = GetInventoryItemLink("player", invSlot)
		local iid = lnk and tonumber(lnk:match("item:(%d+)"))
		local it = iid and gs.items[iid]
		if it and it.set and it.set ~= "" then
			counts[it.set] = (counts[it.set] or 0) + 1
		end
	end
	self._setCountsCache = counts
	self._setCountsRev = rev
	return counts
end

function PluribusGearAdvisor:GetGearSimGuide(clsOverride, roleOverride)
	local gs = self:GetGearSimDB()
	if not gs or not gs.guides then return nil end
	local _, cls = UnitClass and UnitClass("player")
	cls = clsOverride or cls or "WARRIOR"
	local role = roleOverride or self:GetSelectedSimRole()
	return gs.guides[cls .. ":" .. role]
end

function PluribusGearAdvisor:GetSimSlotRankingList(prof, simSlot)
	if not prof or not simSlot then return nil end
	local rankKey = SIMSLOT_TO_RANK_KEY[simSlot] or simSlot
	if prof.r and prof.r[rankKey] then
		return prof.r[rankKey]
	end
	if prof.slots and prof.slots[simSlot] then
		return prof.slots[simSlot]
	end
	return nil
end

function PluribusGearAdvisor:ScoreSimSetBonus(bonusEntry, weights)
	if not bonusEntry then return 0 end
	if bonusEntry.val then
		return tonumber(bonusEntry.val) or 35
	end
	local st = bonusEntry.st
	if type(st) ~= "table" then return 35 end
	local total = 0
	for k, v in pairs(st) do
		local w = (weights and tonumber(weights[k])) or 1.0
		total = total + (tonumber(v) or 0) * w
	end
	return total > 0 and total or 35
end

function PluribusGearAdvisor:GetGearSimRankInfo(itemID, equipLoc)
	local prof, gs = self:GetActiveGearSimProfile()
	if not prof or not gs or not itemID then return nil end
	local simSlot = EQUIPLOC_TO_SIMSLOT[equipLoc or ""]
	if not simSlot then return nil end
	local list = self:GetSimSlotRankingList(prof, simSlot)
	if not list then return nil end
	for rankIdx, entry in ipairs(list) do
		if entry.id == itemID then
			return {
				rank = rankIdx,
				score = tonumber(entry.sc or entry.s) or 0,
				enchant = entry.e,
				total = #list,
				slot = simSlot,
				itemMeta = gs.items and gs.items[itemID],
			}
		end
	end
	return nil
end

-- Accurate Slot Comparison: Uses Pre-Simulated Python GearSim Ranking + Live Set-Bonus Delta + Level Awareness!
function PluribusGearAdvisor:EvaluateItem(itemLinkOrID)
	if not itemLinkOrID then return nil end

	local specKey, profile = self:GetActiveProfile()
	local myLvl = UnitLevel and UnitLevel("player") or 60
	local simRole = self:GetSelectedSimRole()
	local rev = self._gearRevision or 1
	if self._evalCtxRev ~= rev or self._evalCtxSpec ~= specKey or self._evalCtxRole ~= simRole or self._evalCtxLvl ~= myLvl then
		self._evalCache = {}
		self._evalCtxRev = rev
		self._evalCtxSpec = specKey
		self._evalCtxRole = simRole
		self._evalCtxLvl = myLvl
	end
	local evalCache = self._evalCache
	local cachedEval = evalCache[itemLinkOrID]
	if cachedEval ~= nil then
		return cachedEval ~= false and cachedEval or nil
	end

	-- Fast bailout for non-equippable items BEFORE scanning 17 equipped slots!
	local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
	if getInstant then
		local okI, _, _, _, instantLoc = pcall(getInstant, itemLinkOrID)
		if okI and instantLoc ~= nil and (instantLoc == "" or not EQUIP_SLOTS[instantLoc]) then
			evalCache[itemLinkOrID] = false
			return nil
		end
	end

	local capTotals = self:GetCurrentCapTotals()
	local cand = self:ScoreItem(itemLinkOrID, profile, capTotals)
	if not cand then
		evalCache[itemLinkOrID] = false
		return nil
	end

	local slotIds = EQUIP_SLOTS[cand.equipLoc]
	if not slotIds then
		evalCache[itemLinkOrID] = false
		return nil
	end

	local _, myCls = UnitClass and UnitClass("player")
	local candID = cand.id or (cand.link and tonumber(tostring(cand.link):match("item:(%d+)")))
	local simProf, gs = self:GetActiveGearSimProfile(myLvl)

	-- Lookup pre-simulated Python ranking score if available for this exact class/role/level
	local candSimInfo = candID and self:GetGearSimRankInfo(candID, cand.equipLoc) or nil
	local candScore = candSimInfo and candSimInfo.score or cand.score

	local bestEqLink, bestEqEval = nil, nil
	local compareScore = 0
	local isEquipped = false

	if cand.equipLoc == "INVTYPE_2HWEAPON" then
		local mhLink = GetInventoryItemLink and GetInventoryItemLink("player", 16) or nil
		local ohLink = GetInventoryItemLink and GetInventoryItemLink("player", 17) or nil
		local mhEval = mhLink and self:ScoreItem(mhLink, profile, capTotals) or nil
		local ohEval = ohLink and self:ScoreItem(ohLink, profile, capTotals) or nil
		local mhID = mhLink and tonumber(mhLink:match("item:(%d+)"))
		local ohID = ohLink and tonumber(ohLink:match("item:(%d+)"))
		local mhSim = mhID and self:GetGearSimRankInfo(mhID, "INVTYPE_WEAPONMAINHAND")
		local ohSim = ohID and self:GetGearSimRankInfo(ohID, "INVTYPE_WEAPONOFFHAND")
		if candSimInfo and (mhSim or ohSim) then
			compareScore = (mhSim and mhSim.score or 0) + (ohSim and ohSim.score or 0)
		else
			compareScore = (mhEval and mhEval.score or 0) + (ohEval and ohEval.score or 0)
		end
		bestEqLink = mhLink
		bestEqEval = mhEval
		if cand.link and mhLink and cand.link == mhLink then isEquipped = true end
	else
		local worstScore = nil
		for _, sId in ipairs(slotIds) do
			local eqLink = GetInventoryItemLink and GetInventoryItemLink("player", sId) or nil
			if cand.link and eqLink and cand.link == eqLink then
				isEquipped = true
			end
			if eqLink then
				local eqEval = self:ScoreItem(eqLink, profile, capTotals)
				local eqID = tonumber(eqLink:match("item:(%d+)"))
				local eqSim = eqID and self:GetGearSimRankInfo(eqID, cand.equipLoc)
				local sc = (candSimInfo and eqSim and eqSim.score) or (eqEval and eqEval.score or 0)
				if not worstScore or sc < worstScore then
					worstScore = sc
					bestEqLink = eqLink
					bestEqEval = eqEval
				end
			else
				worstScore = 0
				bestEqLink = nil
				bestEqEval = nil
				break
			end
		end
		compareScore = worstScore or 0
	end

	-- Compute Set-Bonus Delta if candidate or equipped item belongs to a simulated Set!
	local setBonusDelta = 0
	if gs and gs.items and gs.sets and candID then
		local setCounts = self:GetEquippedSetCounts()
		local cMeta = gs.items[candID]
		local eqID = bestEqLink and tonumber(bestEqLink:match("item:(%d+)"))
		local eMeta = eqID and gs.items[eqID]
		local cSet = cMeta and cMeta.set
		local eSet = eMeta and eMeta.set
		local simWeights = simProf and simProf.w or nil
		if cSet and cSet ~= "" and cSet ~= eSet and gs.sets[cSet] then
			local curN = setCounts[cSet] or 0
			local nextN = curN + 1
			for _, b in ipairs(gs.sets[cSet].b or gs.sets[cSet].bonuses or {}) do
				if (b.c or b.n) == nextN then
					setBonusDelta = setBonusDelta + self:ScoreSimSetBonus(b, simWeights)
				end
			end
		end
		if eSet and eSet ~= "" and eSet ~= cSet and gs.sets[eSet] then
			local curN = setCounts[eSet] or 0
			for _, b in ipairs(gs.sets[eSet].b or gs.sets[eSet].bonuses or {}) do
				if (b.c or b.n) == curN then
					setBonusDelta = setBonusDelta - self:ScoreSimSetBonus(b, simWeights)
				end
			end
		end
	end

	local delta = (candScore - compareScore) + setBonusDelta
	local pct
	if compareScore <= 0 then
		pct = (candScore + setBonusDelta) > 0 and 100 or 0
	else
		pct = math.floor(((delta / math.max(1, compareScore)) * 100) * 10 + 0.5) / 10
	end

	local reqLvl = tonumber(cand.reqLevel) or 0
	local levelLocked = (reqLvl > myLvl)
	local canUse = true
	if self.CanClassUseItem then
		canUse = self:CanClassUseItem(itemLinkOrID, myCls, myLvl, cand.equipLoc)
	end

	local capWarning = nil
	local caps = profile.caps or {}
	if bestEqEval then
		local eqSt = bestEqEval.stats or {}
		local cSt = cand.stats or {}
		if caps.hit and caps.hit > 0 and capTotals.hit >= caps.hit and (capTotals.hit - (eqSt.HIT or 0) + (cSt.HIT or 0)) < caps.hit then
			capWarning = string.format("Hit < %d%% Cap!", caps.hit)
		elseif caps.spellHit and caps.spellHit > 0 and capTotals.spellHit >= caps.spellHit and (capTotals.spellHit - (eqSt.SPELLHIT or 0) + (cSt.SPELLHIT or 0)) < caps.spellHit then
			capWarning = string.format("Spell Hit < %d%% Cap!", caps.spellHit)
		elseif caps.defense and caps.defense > 0 and capTotals.defense >= caps.defense and (capTotals.defense - (eqSt.DEF or 0) + (cSt.DEF or 0)) < caps.defense then
			capWarning = string.format("Defense < %d Cap!", caps.defense)
		end
	end

	local result = {
		equippable = canUse,
		specName = (simProf and simProf.role) or specKey,
		simRank = candSimInfo and candSimInfo.rank or nil,
		setBonusDelta = setBonusDelta,
		levelLocked = levelLocked,
		candidate = cand,
		equipped = bestEqEval,
		equippedLink = bestEqLink,
		delta = delta,
		pct = pct,
		pctDelta = pct,
		isUpgrade = canUse and (not isEquipped) and (pct >= 0.5),
		isDowngrade = canUse and (not isEquipped) and (pct <= -0.5),
		isEquipped = isEquipped,
		capWarning = capWarning,
	}
	evalCache[itemLinkOrID] = result
	return result
end

function PluribusGearAdvisor:SnapshotMyGearForAlts()
	local gdb = self:GetGearDB()
	local me = PluribusHive:GetPlayerShortName()
	local specKey, profile = self:GetActiveProfile()
	local capTotals = self:GetCurrentCapTotals()
	local slots = {}

	if GetInventoryItemLink then
		for equipLoc, ids in pairs(EQUIP_SLOTS) do
			local minScore = nil
			for _, sid in ipairs(ids) do
				local link = GetInventoryItemLink("player", sid)
				local sc = 0
				if link then
					local ev = self:ScoreItem(link, profile, capTotals)
					sc = ev and ev.score or 0
				end
				if not minScore or sc < minScore then minScore = sc end
			end
			slots[equipLoc] = minScore or 0
		end
	end

	gdb.altGear[me] = {
		name = me,
		class = PluribusHive:GetPlayerClass(),
		level = UnitLevel and UnitLevel("player") or 60,
		spec = specKey,
		avgIlvl = capTotals.avgIlvl or 0,
		slots = slots,
		updatedAt = time(),
	}
end

function PluribusGearAdvisor:GetAltUpgradesForItem(itemLinkOrID)
	local gdb = self:GetGearDB()
	local me = PluribusHive:GetPlayerShortName()
	local _, equipLoc = self:ExtractItemStats(itemLinkOrID)
	if not equipLoc or not EQUIP_SLOTS[equipLoc] then return {} end

	local out = {}
	for altName, alt in pairs(gdb.altGear or {}) do
		if not PluribusHive:SamePlayer(altName, me) then
			local _, altProf = self:GetActiveProfile(alt.class, alt.spec)
			local cand = self:ScoreItem(itemLinkOrID, altProf, { hit = 0, spellHit = 0, defense = 300 })
			local eqScore = (alt.slots and alt.slots[equipLoc]) or 0
			if cand and cand.score > eqScore + 1 then
				local pct = eqScore > 0 and math.floor(((cand.score - eqScore) / eqScore) * 100 + 0.5) or 100
				if pct >= 2 then
					table.insert(out, { name = altName, class = alt.class, pct = pct })
				end
			end
		end
	end
	table.sort(out, function(a, b) return a.pct > b.pct end)
	return out
end

-- ============================================================================
-- EQUIPPABLE BAG UPGRADES (WITH 1-CLICK EQUIP) & LOOK-AHEAD
-- ============================================================================
function PluribusGearAdvisor:GetEquippableBagUpgrades()
	local myLvl = UnitLevel and UnitLevel("player") or 60
	local list = {}
	if not (C_Container and C_Container.GetContainerNumSlots or GetContainerNumSlots) then return list end

	for bag = 0, 4 do
		local slots = (C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerNumSlots(bag)) or (GetContainerNumSlots and GetContainerNumSlots(bag)) or 0
		for slot = 1, slots do
			local link = (C_Container and C_Container.GetContainerItemLink and C_Container.GetContainerItemLink(bag, slot)) or (GetContainerItemLink and GetContainerItemLink(bag, slot))
			if link then
				local ev = self:EvaluateItem(link)
				if ev and ev.isUpgrade and ev.candidate and (ev.candidate.reqLevel or 0) <= myLvl then
					table.insert(list, {
						bag = bag,
						slot = slot,
						link = link,
						name = ev.candidate.name or "Upgrade",
						equipLoc = ev.candidate.equipLoc,
						quality = ev.candidate.quality,
						pct = ev.pct,
						delta = ev.delta,
						capWarning = ev.capWarning,
					})
				end
			end
		end
	end
	table.sort(list, function(a, b) return a.pct > b.pct end)
	return list
end

function PluribusGearAdvisor:GetUpcomingBagUpgrades()
	local myLvl = UnitLevel and UnitLevel("player") or 60
	local upcoming = {}
	if not (C_Container and C_Container.GetContainerNumSlots or GetContainerNumSlots) then return upcoming end

	for bag = 0, 4 do
		local slots = (C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerNumSlots(bag)) or (GetContainerNumSlots and GetContainerNumSlots(bag)) or 0
		for slot = 1, slots do
			local link = (C_Container and C_Container.GetContainerItemLink and C_Container.GetContainerItemLink(bag, slot)) or (GetContainerItemLink and GetContainerItemLink(bag, slot))
			if link then
				local ev = self:EvaluateItem(link)
				if ev and ev.isUpgrade and ev.candidate and (ev.candidate.reqLevel or 0) > myLvl then
					table.insert(upcoming, {
						name = ev.candidate.name or "Upgrade",
						link = link,
						reqLevel = ev.candidate.reqLevel,
						pct = ev.pct,
					})
				end
			end
		end
	end
	table.sort(upcoming, function(a, b)
		if a.reqLevel ~= b.reqLevel then return a.reqLevel < b.reqLevel end
		return a.pct > b.pct
	end)
	return upcoming
end

local bagUpgradeArrows = setmetatable({}, { __mode = "k" })

-- Taint-free Upgrade (▲ green) / Downgrade (▼ red) / Future-Level (▲ gold) arrow badge for ANY equippable item button!
function PluribusGearAdvisor:UpdateItemArrowBadge(btn, link, precomputedEval)
	if not btn then return false end
	local arr = bagUpgradeArrows[btn]
	if not arr then
		arr = btn:CreateTexture(nil, "OVERLAY")
		arr:SetSize(13, 13)
		arr:SetPoint("TOPLEFT", btn, "TOPLEFT", 1, -1)
		arr:Hide()
		bagUpgradeArrows[btn] = arr
	end
	if not link or precomputedEval == false then
		arr:Hide()
		return false
	end
	local ev = (precomputedEval ~= nil) and precomputedEval or self:EvaluateItem(link)
	if not ev or not ev.equippable or ev.isEquipped then
		arr:Hide()
		return false
	end
	local myLvl = UnitLevel and UnitLevel("player") or 60
	local reqLvl = (ev.candidate and ev.candidate.reqLevel) or 0
	if ev.isUpgrade then
		arr:SetTexture("Interface\\Buttons\\Arrow-Up-Up")
		if reqLvl <= myLvl then
			arr:SetVertexColor(0.20, 0.96, 0.42, 1) -- Green Up: Immediate Upgrade!
		else
			arr:SetVertexColor(0.98, 0.78, 0.16, 0.95) -- Gold Up: Upgrade at higher level!
		end
		arr:Show()
		return true
	elseif ev.isDowngrade then
		arr:SetTexture("Interface\\Buttons\\Arrow-Down-Up")
		arr:SetVertexColor(0.96, 0.26, 0.26, 0.92) -- Red Down: Downgrade!
		arr:Show()
		return true
	else
		arr:Hide()
		return false
	end
end

function PluribusGearAdvisor:ScheduleBagUpgradeArrowsRefresh(delay)
	if self._bagArrowRefreshPending then return end
	self._bagArrowRefreshPending = true
	local function RunRefresh()
		PluribusGearAdvisor._bagArrowRefreshPending = false
		PluribusGearAdvisor:RefreshBagUpgradeArrows()
	end
	if C_Timer and C_Timer.After then
		C_Timer.After(delay or 0, RunRefresh)
	else
		RunRefresh()
	end
end

function PluribusGearAdvisor:RefreshBagUpgradeArrows()
	if InCombatLockdown and InCombatLockdown() then return end
	local getSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
	local getLink = (C_Container and C_Container.GetContainerItemLink) or GetContainerItemLink

	-- 1) Native Blizzard ContainerFrames 1..5
	for bagIdx = 1, 5 do
		local cf = _G["ContainerFrame" .. bagIdx]
		if cf and cf:IsShown() then
			local bagID = cf.GetID and cf:GetID() or (bagIdx - 1)
			local size = getSlots and getSlots(bagID) or 0
			for btnIdx = 1, size do
				local btn = _G["ContainerFrame" .. bagIdx .. "Item" .. btnIdx]
				if btn then
					local slotID = btn.GetID and btn:GetID() or btnIdx
					local link = getLink and getLink(bagID, slotID) or nil
					self:UpdateItemArrowBadge(btn, link)
				end
			end
		end
	end

	-- 2) Native Combined Bags (if active)
	if _G.ContainerFrameCombinedBags and _G.ContainerFrameCombinedBags:IsShown() and _G.ContainerFrameCombinedBags.Items then
		for _, btn in ipairs(_G.ContainerFrameCombinedBags.Items) do
			local bagID = btn.GetBagID and btn:GetBagID()
			local slotID = btn.GetID and btn:GetID()
			local link = (bagID ~= nil and slotID ~= nil and getLink) and getLink(bagID, slotID) or nil
			self:UpdateItemArrowBadge(btn, link)
		end
	end

	-- 3) Loot Window (LootButton1..4 & GroupLootFrame1..4)
	if _G.LootFrame and _G.LootFrame:IsShown() then
		for i = 1, 4 do
			local btn = _G["LootButton" .. i]
			if btn and btn:IsShown() then
				local slot = btn.slot or i
				local link = GetLootSlotLink and GetLootSlotLink(slot) or nil
				self:UpdateItemArrowBadge(btn, link)
			end
		end
	end
	for i = 1, 4 do
		local glf = _G["GroupLootFrame" .. i]
		if glf and glf:IsShown() and glf.IconFrame then
			local link = glf.rollID and GetLootRollItemLink and GetLootRollItemLink(glf.rollID) or nil
			self:UpdateItemArrowBadge(glf.IconFrame, link)
		end
	end

	-- 4) Merchant Window (MerchantItem1..10)
	if _G.MerchantFrame and _G.MerchantFrame:IsShown() then
		local page = _G.MerchantFrame.page or 1
		local perPage = _G.MERCHANT_ITEMS_PER_PAGE or 10
		for i = 1, perPage do
			local btn = _G["MerchantItem" .. i .. "ItemButton"]
			if btn and btn:IsShown() then
				local idx = (page - 1) * perPage + i
				local link = GetMerchantItemLink and GetMerchantItemLink(idx) or nil
				self:UpdateItemArrowBadge(btn, link)
			end
		end
	end
end

-- ============================================================================
-- GEAR-AWARE XP & LOOT BAR HUD (/xpbar)
-- ============================================================================
function PluribusGearAdvisor:GetSessionRates()
	local elapsedHrs = math.max(1 / 60, (time() - (self.session.startedAt or time())) / 3600)
	local xpHr = math.floor((self.session.xpGained or 0) / elapsedHrs)
	local goldHr = math.floor(((self.session.copperLooted or 0) + (self.session.ahValueLooted or 0)) / elapsedHrs)
	local curXp = UnitXP and UnitXP("player") or 0
	local maxXp = math.max(1, UnitXPMax and UnitXPMax("player") or 100)
	local rested = GetXPExhaustion and GetXPExhaustion() or 0
	local remXp = math.max(0, maxXp - curXp)
	local ttlMin = xpHr > 0 and math.floor((remXp / xpHr) * 60) or nil
	return {
		curXp = curXp, maxXp = maxXp, rested = rested,
		pct = math.floor((curXp / maxXp) * 1000 + 0.5) / 10,
		xpHr = xpHr, goldHr = goldHr, ttlMin = ttlMin,
	}
end

function PluribusGearAdvisor:ToggleXPBar(forceShow)
	local UI = _G.PluribusUIFramework
	if not UI then return end
	local gdb = self:GetGearDB()

	if not self.xpBarFrame then
		local f = CreateFrame("Frame", "PluribusGearXPBar", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
		f:SetSize(440, 38)
		f:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 118)
		f:SetFrameStrata("MEDIUM")
		f:SetMovable(true)
		f:EnableMouse(true)
		f:RegisterForDrag("LeftButton")
		f:SetScript("OnDragStart", f.StartMoving)
		f:SetScript("OnDragStop", f.StopMovingOrSizing)
		UI:ApplyBackdrop(f, 0.05, 0.07, 0.12, 0.94, 0.24, 0.34, 0.48, 0.95)

		local bar = UI:CreateStatusBar(f, 424, 16, 0.48, 0.32, 0.92)
		bar:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -5)
		bar:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -5)
		f.bar = bar

		local closeX = UI:CreateButton(f, "x", 16, 14, function()
			f:Hide()
			gdb.showXpBar = false
		end)
		closeX:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -20, 3)

		local sub = UI:CreateLabel(f, "", 0.78, 0.88, 0.96, "GameFontHighlightSmall")
		sub:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 8, 4)
		sub:SetPoint("RIGHT", closeX, "LEFT", -6, 0)
		if sub.SetWordWrap then sub:SetWordWrap(false) end
		f.sub = sub

		if UI.MakeResizable then
			UI:MakeResizable(f, {
				storageKey = "PluribusGearXPBar",
				minWidth = 260,
				minHeight = 36,
				maxWidth = 980,
				maxHeight = 84,
				defaultWidth = 440,
				defaultHeight = 38,
				onResize = function(nw, nh)
					if f.bar then
						f.bar:SetHeight(math.max(14, math.min(48, nh - 22)))
					end
				end,
			})
		end

		f:SetScript("OnUpdate", function(selfF, el)
			selfF._acc = (selfF._acc or 0) + (el or 0)
			if selfF._acc < 1.5 then return end
			selfF._acc = 0
			PluribusGearAdvisor:RefreshXPBar()
		end)
		self.xpBarFrame = f
	end

	local show = (forceShow ~= nil) and forceShow or (not self.xpBarFrame:IsVisible())
	gdb.showXpBar = show
	self.xpBarFrame:SetShown(show)
	if show then self:RefreshXPBar() end
end

function PluribusGearAdvisor:RefreshXPBar()
	local f = self.xpBarFrame
	if not f or not f:IsVisible() then return end
	local r = self:GetSessionRates()
	local ttlTxt = r.ttlMin and (r.ttlMin .. "m") or "—"
	f.bar:SetBarData(r.pct,
		string.format("Lv %d  ·  %.1f%% XP  (Rested: %d)", UnitLevel and UnitLevel("player") or 60, r.pct, r.rested),
		string.format("%dk XP/h · %s", math.floor(r.xpHr / 1000), ttlTxt),
		0.48, 0.32, 0.92)

	local up = self:GetUpcomingBagUpgrades()
	local nextTxt = up[1] and string.format("|cff4ade80Next: Lv%d %s (+%.1f%%)|r", up[1].reqLevel, tostring(up[1].name):sub(1, 18), up[1].pct) or ""
	f.sub:SetText(string.format("|cfffbbf24Farm: %s/h|r  %s", PluribusUtils:FormatGold(r.goldHr), nextTxt))
end

-- ============================================================================
-- MAINFRAME EMBEDDED UI: PLURIBUS GEARADVISOR
-- ============================================================================
function PluribusGearAdvisor:RenderPanel(parent, width, height, onRefresh)
	local UI = _G.PluribusUIFramework
	if not UI or not parent then return end
	local w = width or 726
	local h = height or 444
	local specKey, profile = self:GetActiveProfile()
	local caps = self:GetCurrentCapTotals()
	local cls = PluribusHive:GetPlayerClass()

	local banner = UI:CreateBannerCard(parent, w, 54, "Interface\\Icons\\INV_Misc_Gear_01",
		"|cfffbbf24" .. L("GEAR_TITLE") .. "|r  |cff94a3b8(" .. (profile.label or specKey) .. ")|r",
		string.format("Avg iLvl: |cff38bdf8%d|r  ·  Hit: |cff4ade80%d%%|r  ·  Spell Hit: |cff38bdf8%d%%|r  ·  Defense: |cfffbbf24%d|r",
			caps.avgIlvl or 0, caps.hit or 0, caps.spellHit or 0, caps.defense or 300),
		0.92, 0.72, 0.22)
	banner:SetPoint("TOPLEFT", parent, "TOPLEFT", 12, -10)

	local specOpts = {}
	for k in pairs(SPEC_PROFILES[cls] or SPEC_PROFILES.WARRIOR) do
		table.insert(specOpts, { value = k, label = k })
	end
	table.sort(specOpts, function(a, b) return a.label < b.label end)

	local specDrop = UI:CreateFlatDropdown(banner, 146, 24, specOpts, specKey, function(val)
		local gdb = PluribusGearAdvisor:GetGearDB()
		gdb.specOverride[PluribusHive:GetPlayerShortName()] = val
		PluribusGearAdvisor:SnapshotMyGearForAlts()
		if onRefresh then onRefresh() end
	end, "Spec...")
	specDrop:SetPoint("RIGHT", banner, "RIGHT", -10, 0)

	local defs = {
		{ id = "overview", label = L("GEAR_SUB_OVERVIEW"), w = 118 },
		{ id = "lab",      label = L("GEAR_SUB_LAB"),      w = 122 },
		{ id = "roadmap",  label = L("GEAR_SUB_ROADMAP"),  w = 126 },
		{ id = "talents",  label = L("GEAR_SUB_TALENTS"),  w = 114 },
		{ id = "xpbar",    label = L("GEAR_SUB_XPBAR"),    w = 118 },
	}
	local prevBtn = nil
	for _, d in ipairs(defs) do
		local b = UI:CreateButton(parent, d.label, d.w, 24, function()
			PluribusGearAdvisor.subTab = d.id
			if onRefresh then onRefresh() end
		end)
		if prevBtn then
			b:SetPoint("LEFT", prevBtn, "RIGHT", 6, 0)
		else
			b:SetPoint("TOPLEFT", banner, "BOTTOMLEFT", 0, -8)
		end
		b:SetActiveState(self.subTab == d.id)
		prevBtn = b
	end

	local scroll = UI:CreateScrollFrame(parent, "PluribusGearAdvisorScroll", w, h - 104)
	scroll:SetPoint("TOPLEFT", banner, "BOTTOMLEFT", 0, -40)
	local y = -2

	if self.subTab == "overview" then
		-- 1. Visual Cap Guardian Gauges (hover tooltip shows exact stats & cap info!)
		local pCaps = profile.caps or {}
		local capBars = {}
		if (pCaps.hit or 0) > 0 then
			table.insert(capBars, { label = "Trefferchance (Hit Cap)", cur = caps.hit, target = pCaps.hit, unit = "%" })
		end
		if (pCaps.spellHit or 0) > 0 then
			table.insert(capBars, { label = "Zaubertrefferchance (Spell Hit)", cur = caps.spellHit, target = pCaps.spellHit, unit = "%" })
		end
		if (pCaps.defense or 0) > 0 then
			table.insert(capBars, { label = "Verteidigung (Crit-Immunität)", cur = caps.defense, target = pCaps.defense, unit = " Def" })
		end
		for _, cb in ipairs(capBars) do
			local pct = math.min(100, math.floor((cb.cur / math.max(1, cb.target)) * 100))
			local capped = cb.cur >= cb.target
			if UI.CreateVisualGauge then
				local g = UI:CreateVisualGauge(scroll.content, w - 28, 22, {
					pct = pct,
					r = capped and 0.22 or 0.92, g = capped and 0.80 or 0.62, b = capped and 0.45 or 0.16,
					label = cb.label,
					rightText = capped and "|cff4ade80Erreicht|r" or (pct .. "%"),
					tooltipTitle = cb.label,
					tooltipLines = {
						{ left = "Aktuell:", right = tostring(cb.cur) .. cb.unit },
						{ left = "Ziel-Cap:", right = tostring(cb.target) .. cb.unit },
						capped and "|cff4ade80Cap erreicht! Überschüssiges Hit wird automatisch abgewertet.|r" or "|cfffbbf24Noch unter dem Cap — Trefferwertung hat volle Gewichtung.|r",
					},
				})
				g:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 2, y)
			else
				local bar = UI:CreateStatusBar(scroll.content, w - 28, 22, capped and 0.22 or 0.92, capped and 0.78 or 0.64, capped and 0.44 or 0.16)
				bar:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 2, y)
				bar:SetBarData(pct, cb.label, string.format("%d / %d%s", cb.cur, cb.target, cb.unit))
			end
			y = y - 26
		end

		-- 2. Equippable Bag Upgrades right here with 1-Click Equip!
		local bagUpgrades = self:GetEquippableBagUpgrades()
		if #bagUpgrades > 0 then
			local bHdr = UI:CreateLabel(scroll.content, "|cff4ade80" .. L("GEAR_BAG_UPGRADES", #bagUpgrades) .. "|r", 1, 1, 1, "GameFontNormal")
			bHdr:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 4, y - 4)
			y = y - 24
			for idx, up in ipairs(bagUpgrades) do
				local row = UI:CreateListRow(scroll.content, w - 28, 34, idx)
				row:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 2, y)
				local itemID = PluribusUtils:GetItemIDFromHyperlink(up.link)
				local slotIcon = UI:CreateItemSlot(row, 26, { itemID = itemID, link = up.link, quality = up.quality })
				slotIcon:SetPoint("LEFT", row, "LEFT", 6, 0)
				local warnStr = up.capWarning and (" |cfffbbf24[" .. up.capWarning .. "]|r") or ""
				local l1 = UI:CreateLabel(row, string.format("%s  |cff4ade80+%.1f%% %s|r%s", up.link or up.name, up.pct, L("GEAR_UPGRADE"), warnStr))
				l1:SetPoint("LEFT", slotIcon, "RIGHT", 8, 0)

				local eqBtn = UI:CreateButton(row, L("GEAR_EQUIP"), 72, 22, function()
					if InCombatLockdown and InCombatLockdown() then return end
					if EquipItemByName and up.link then
						pcall(EquipItemByName, up.link)
					elseif C_Container and C_Container.PickupContainerItem and AutoEquipCursorItem then
						pcall(C_Container.PickupContainerItem, up.bag, up.slot)
						pcall(AutoEquipCursorItem)
					elseif PickupContainerItem and AutoEquipCursorItem then
						pcall(PickupContainerItem, up.bag, up.slot)
						pcall(AutoEquipCursorItem)
					end
					if C_Timer and C_Timer.After then
						C_Timer.After(0.3, function() if onRefresh then onRefresh() end end)
					end
				end, true)
				eqBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)
				y = y - 36
			end
			y = y - 6
		end

		-- 3. Visual Equipped Slot Strength Bars (Weakest First — exact numbers in hover tooltip!)
		local eqList = {}
		local maxSlotScore = 1
		if GetInventoryItemLink then
			for slot = 1, 18 do
				if slot ~= 4 then
					local link = GetInventoryItemLink("player", slot)
					if link then
						local ev = self:ScoreItem(link, profile, caps)
						if ev then
							if ev.score > maxSlotScore then maxSlotScore = ev.score end
							table.insert(eqList, { slot = slot, link = link, ev = ev })
						end
					end
				end
			end
		end
		table.sort(eqList, function(a, b) return a.ev.score < b.ev.score end)

		local sHdr = UI:CreateLabel(scroll.content, "|cfffbbf24Ausrüstungs-Stärke nach Slot (schwächste zuerst — Mauszeiger für genaue Werte):|r")
		sHdr:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 4, y - 2)
		y = y - 22

		for idx, item in ipairs(eqList) do
			local relPct = math.min(100, math.floor((item.ev.score / maxSlotScore) * 100 + 0.5))
			local gr, gg, gb = 0.22, 0.78, 0.96
			if relPct < 45 then gr, gg, gb = 0.94, 0.36, 0.36
			elseif relPct < 75 then gr, gg, gb = 0.94, 0.68, 0.20
			else gr, gg, gb = 0.24, 0.84, 0.48 end

			local row = UI:CreateListRow(scroll.content, w - 28, 32, idx, function()
				PluribusGearAdvisor.labSlot = item.ev.equipLoc
				PluribusGearAdvisor.subTab = "lab"
				if onRefresh then onRefresh() end
			end)
			row:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 2, y)

			local itemID = PluribusUtils:GetItemIDFromHyperlink(item.link)
			local slotIcon = UI:CreateItemSlot(row, 24, { itemID = itemID, link = item.link, quality = item.ev.quality })
			slotIcon:SetPoint("LEFT", row, "LEFT", 6, 0)

			local slotLbl = UI:CreateLabel(row, SLOT_LABELS[item.ev.equipLoc] or item.ev.equipLoc, 0.85, 0.91, 0.98, "GameFontHighlightSmall")
			slotLbl:SetPoint("LEFT", slotIcon, "RIGHT", 8, 0)
			slotLbl:SetWidth(120)

			local gaugeW = math.max(180, (w - 28) - 180)
			if UI.CreateVisualGauge then
				local st = item.ev.stats or {}
				local ttLines = {
					{ left = "Gewichteter Score:", right = string.format("%.1f Pkt (%d%%)", item.ev.score, relPct) },
					{ left = "Item-Level:", right = tostring(item.ev.ilvl or 0) },
				}
				for sk, sw in pairs(profile.weights or {}) do
					if (st[sk] or 0) > 0 and sw > 0 then
						table.insert(ttLines, { left = "  " .. sk .. " (" .. tostring(st[sk]) .. "):", right = string.format("+%.1f Pkt", st[sk] * sw) })
					end
				end
				table.insert(ttLines, "|cff38bdf8Klicken -> Im Stat-Labor vergleichen|r")

				local g = UI:CreateVisualGauge(row, gaugeW, 20, {
					pct = relPct, r = gr, g = gg, b = gb,
					label = item.ev.name or "Item",
					rightText = "",
					tooltipTitle = item.link or item.ev.name or "Slot",
					tooltipLines = ttLines,
					onClick = function()
						PluribusGearAdvisor.labSlot = item.ev.equipLoc
						PluribusGearAdvisor.subTab = "lab"
						if onRefresh then onRefresh() end
					end,
				})
				g:SetPoint("RIGHT", row, "RIGHT", -8, 0)
			end
			y = y - 34
		end

	elseif self.subTab == "lab" then
		-- STAT LABORATORY: Side-by-Side Comparison + Visual Editable Custom Stat Weights!
		local slotOpts = {}
		for k, lbl in pairs(SLOT_LABELS) do
			table.insert(slotOpts, { value = k, label = lbl })
		end
		table.sort(slotOpts, function(a, b) return a.label < b.label end)

		local sDrop = UI:CreateFlatDropdown(scroll.content, 178, 24, slotOpts, self.labSlot, function(v)
			PluribusGearAdvisor.labSlot = v
			PluribusGearAdvisor.labCandidateLink = nil
			if onRefresh then onRefresh() end
		end, "Slot...")
		sDrop:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 2, y)

		local bagCands = {}
		for bag = 0, 4 do
			local num = (C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerNumSlots(bag)) or (GetContainerNumSlots and GetContainerNumSlots(bag)) or 0
			for s = 1, num do
				local link = (C_Container and C_Container.GetContainerItemLink and C_Container.GetContainerItemLink(bag, s)) or (GetContainerItemLink and GetContainerItemLink(bag, s))
				if link then
					local _, loc, _, _, _, nm = self:ExtractItemStats(link)
					if loc == self.labSlot or (self.labSlot == "INVTYPE_CHEST" and loc == "INVTYPE_ROBE") then
						table.insert(bagCands, { value = link, label = nm or "Bag Item" })
					end
				end
			end
		end
		if not self.labCandidateLink and bagCands[1] then
			self.labCandidateLink = bagCands[1].value
		end

		local cDrop = UI:CreateFlatDropdown(scroll.content, 280, 24,
			#bagCands > 0 and bagCands or { { value = "", label = "Keine passenden Items in Taschen" } },
			self.labCandidateLink or "",
			function(v)
				PluribusGearAdvisor.labCandidateLink = v ~= "" and v or nil
				if onRefresh then onRefresh() end
			end,
			"Taschen-Item...")
		cDrop:SetPoint("LEFT", sDrop, "RIGHT", 8, 0)
		y = y - 34

		local sIds = EQUIP_SLOTS[self.labSlot] or { 5 }
		local eqLink = GetInventoryItemLink and GetInventoryItemLink("player", sIds[1]) or nil
		local eqEval = eqLink and self:ScoreItem(eqLink, profile, caps) or nil
		local candEval = self.labCandidateLink and self:EvaluateItem(self.labCandidateLink) or nil

		local halfW = math.floor((w - 36) / 2)
		local leftCard = UI:CreateCard(scroll.content, halfW, 134, "Angelegt")
		leftCard:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 2, y)
		local lTxt = eqEval
			and string.format("%s\n|cff38bdf8Gewichteter Score: %.1f|r  (iLvl %d)", eqLink or "", eqEval.score, eqEval.ilvl)
			or "Leerer Slot (Score: 0)"
		local lLbl = UI:CreateLabel(leftCard, lTxt, 0.88, 0.93, 0.98)
		lLbl:SetPoint("TOPLEFT", leftCard, "TOPLEFT", 10, -28)
		lLbl:SetWidth(halfW - 20)

		local rightCard = UI:CreateCard(scroll.content, halfW, 134, "Kandidat")
		rightCard:SetPoint("TOPLEFT", leftCard, "TOPRIGHT", 8, 0)
		local rTxt
		if candEval and candEval.candidate then
			local c = candEval.candidate
			local vCol = candEval.pct >= 0 and "|cff4ade80+" or "|cfff87171"
			local warn = candEval.capWarning and ("\n|cfffbbf24WARNUNG: " .. candEval.capWarning .. "|r") or ""
			rTxt = string.format("%s\n%s%.1f%% (%+.1f Pkt)|r%s", c.link or c.name or "", vCol, candEval.pct, candEval.delta, warn)
		else
			rTxt = "Wähle oben ein Taschen-Item, um es visuell mit deinen Talent-Gewichten zu vergleichen."
		end
		local rLbl = UI:CreateLabel(rightCard, rTxt, 0.88, 0.93, 0.98)
		rLbl:SetPoint("TOPLEFT", rightCard, "TOPLEFT", 10, -28)
		rLbl:SetWidth(halfW - 20)

		-- Visual Comparison Bars inside cards
		if UI.CreateVisualGauge and (eqEval or (candEval and candEval.candidate)) then
			local maxCmp = math.max(1, eqEval and eqEval.score or 0, candEval and candEval.candidate and candEval.candidate.score or 0)
			if eqEval then
				local gL = UI:CreateVisualGauge(leftCard, halfW - 20, 22, {
					pct = (eqEval.score / maxCmp) * 100, r = 0.22, g = 0.74, b = 0.97,
					label = "Aktuelle Stärke", rightText = "",
					tooltipTitle = "Angelegtes Item",
					tooltipLines = { { left = "Score:", right = string.format("%.1f Pkt", eqEval.score) } },
				})
				gL:SetPoint("BOTTOMLEFT", leftCard, "BOTTOMLEFT", 10, 12)
			end
			if candEval and candEval.candidate then
				local isUp = (candEval.pct or 0) >= 0
				local gR = UI:CreateVisualGauge(rightCard, halfW - 20, 22, {
					pct = (candEval.candidate.score / maxCmp) * 100,
					r = isUp and 0.24 or 0.92, g = isUp and 0.84 or 0.34, b = isUp and 0.48 or 0.34,
					label = isUp and "Upgrade" or "Downgrade", rightText = string.format("%+.1f%%", candEval.pct or 0),
					tooltipTitle = "Kandidat-Vergleich",
					tooltipLines = { { left = "Score:", right = string.format("%.1f Pkt (%+.1f)", candEval.candidate.score, candEval.delta or 0) } },
				})
				gR:SetPoint("BOTTOMLEFT", rightCard, "BOTTOMLEFT", 10, 12)
			end
		end
		y = y - 144

		-- Visual Editable Custom Stat Weights Grid
		local wHdr = UI:CreateLabel(scroll.content, "|cfffbbf24" .. L("GEAR_WEIGHTS_TITLE") .. "|r", 1, 1, 1, "GameFontNormal")
		wHdr:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 4, y)
		local rstBtn = UI:CreateButton(scroll.content, L("GEAR_WEIGHTS_RESET"), 134, 20, function()
			PluribusGearAdvisor:ResetCustomWeights()
			if onRefresh then onRefresh() end
		end)
		rstBtn:SetPoint("TOPRIGHT", scroll.content, "TOPRIGHT", -26, y + 2)
		y = y - 24

		local statKeys = {}
		local maxWVal = 1
		for k, val in pairs(profile.weights or {}) do
			table.insert(statKeys, k)
			if val > maxWVal then maxWVal = val end
		end
		table.sort(statKeys, function(a, b) return (profile.weights[a] or 0) > (profile.weights[b] or 0) end)
		local colW = math.floor((w - 36) / 2)
		for idx, sk in ipairs(statKeys) do
			local col = (idx - 1) % 2
			local rowIdx = math.floor((idx - 1) / 2)
			local rx = 2 + col * (colW + 6)
			local ry = y - rowIdx * 28
			local wVal = profile.weights[sk] or 0
			local row = UI:CreateListRow(scroll.content, colW, 25, idx)
			row:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", rx, ry)

			if UI.CreateVisualGauge then
				local wg = UI:CreateVisualGauge(row, colW - 60, 19, {
					pct = math.min(100, (wVal / maxWVal) * 100),
					r = 0.22, g = 0.72, b = 0.96,
					label = sk,
					rightText = "",
					tooltipTitle = "Stat-Gewicht: " .. sk,
					tooltipLines = { { left = "Aktuelles Gewicht:", right = string.format("%.1f Pkt pro Punkt", wVal) } },
				})
				wg:SetPoint("LEFT", row, "LEFT", 4, 0)
			else
				local lbl = UI:CreateLabel(row, string.format("|cff38bdf8%s|r: %.1f", sk, wVal))
				lbl:SetPoint("LEFT", row, "LEFT", 8, 0)
			end
			local plusB = UI:CreateButton(row, "+", 22, 18, function()
				PluribusGearAdvisor:AdjustCustomWeight(sk, 0.5)
				if onRefresh then onRefresh() end
			end, true)
			plusB:SetPoint("RIGHT", row, "RIGHT", -4, 0)
			local minusB = UI:CreateButton(row, "-", 22, 18, function()
				PluribusGearAdvisor:AdjustCustomWeight(sk, -0.5)
				if onRefresh then onRefresh() end
			end)
			minusB:SetPoint("RIGHT", plusB, "LEFT", -3, 0)
		end
		y = y - (math.ceil(#statKeys / 2) * 28) - 10

	elseif self.subTab == "roadmap" then
		local myLvl = UnitLevel and UnitLevel("player") or 60
		local myIlvl = (caps.avgIlvl and caps.avgIlvl > 0) and caps.avgIlvl or math.max(10, myLvl)
		local ranked, upcoming, activeProf = self:BuildUpgradeRoadmap(myLvl, myIlvl)
		local tInfo = activeProf and activeProf.talentInfo

		-- Top Visual Talent-Distribution & Active Weight Summary Card (Sharpie's Style!)
		local topCard = UI:CreateCard(scroll.content, w - 28, 62)
		topCard:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 2, y)

		local topWeights = {}
		for sk, sw in pairs((activeProf and activeProf.weights) or {}) do
			if sw and sw > 0 then table.insert(topWeights, { k = sk, w = sw }) end
		end
		table.sort(topWeights, function(a, b) return a.w > b.w end)
		local topWStrs = {}
		for i = 1, math.min(5, #topWeights) do
			table.insert(topWStrs, topWeights[i].k)
		end

		local modeTag = (activeProf and activeProf.isAutoTalent) and "|cff4ade80Auto-Talente|r" or "|cfffbbf24Manueller Spec|r"
		local hdrL = UI:CreateLabel(topCard, string.format(
			"|cff38bdf8Upgrade-Plan nach Talent-Gewichtung|r (%s · Fokus: |cfffbbf24%s|r)",
			modeTag, table.concat(topWStrs, ", ")), 1, 1, 1, "GameFontHighlightSmall")
		hdrL:SetPoint("TOPLEFT", topCard, "TOPLEFT", 10, -8)

		if UI.CreateSplitBar and tInfo then
			local segs = {}
			local ttLines = {
				{ left = "Erkanntes Profil:", right = tostring(activeProf.label or specKey) },
				{ left = "Talent-Verteilung:", right = tInfo.splitStr },
			}
			for ti = 1, 3 do
				local col = CLASS_TREE_COLORS[ti]
				table.insert(segs, {
					value = math.max(tInfo.total == 0 and 1 or 0, tInfo.pts[ti] or 0),
					r = col[1], g = col[2], b = col[3],
					label = (tInfo.pts[ti] or 0) > 0 and (tostring(tInfo.names[ti]):sub(1, 10) .. " (" .. tInfo.pts[ti] .. ")") or "",
					title = tInfo.names[ti],
				})
				table.insert(ttLines, { left = "  " .. tostring(tInfo.names[ti]) .. ":", right = tostring(tInfo.pts[ti] or 0) .. " Pkt" })
			end
			table.insert(ttLines, "|cff38bdf8Top-Gewichte:|r")
			for i = 1, math.min(6, #topWeights) do
				table.insert(ttLines, { left = "  " .. topWeights[i].k, right = string.format("%.1f", topWeights[i].w) })
			end
			local tBar = UI:CreateSplitBar(topCard, w - 48, 22, segs, "Aktive Talent- & Stat-Gewichtung", ttLines)
			tBar:SetPoint("BOTTOMLEFT", topCard, "BOTTOMLEFT", 10, 8)
		end
		y = y - 70

		local maxRmScore = 1
		for _, r in ipairs(ranked) do
			if (r.score or 0) > maxRmScore then maxRmScore = r.score end
		end

		local function RenderRoadmapRow(idx, r, isUpcoming)
			local s = r.src
			local row = UI:CreateListRow(scroll.content, w - 28, 60, idx)
			row:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 2, y)

			local ic = s.tier == "Raid" and "Interface\\Icons\\INV_Misc_Head_Dragon_01" or "Interface\\Icons\\INV_Misc_Key_14"
			local br = isUpcoming and 0.45 or (s.tier == "Raid" and 0.92 or 0.22)
			local bg = isUpcoming and 0.52 or (s.tier == "Raid" and 0.62 or 0.74)
			local bb = isUpcoming and 0.64 or (s.tier == "Raid" and 0.18 or 0.97)
			local badge = UI:CreateIconBadge(row, ic, 34, br, bg, bb)
			badge:SetPoint("LEFT", row, "LEFT", 6, 0)

			local titleCol = isUpcoming and "|cffcbd5e1" or "|cfffbbf24"
			local prefix = isUpcoming and "" or ("#" .. idx .. " ")
			local l1 = UI:CreateLabel(row, string.format("%s%s%s|r  |cff94a3b8(%s · Lv %d-%d)|r",
				titleCol, prefix, s.name, s.tier, s.minL, s.maxL), 1, 1, 1, "GameFontNormalSmall")
			l1:SetPoint("TOPLEFT", badge, "TOPRIGHT", 8, -2)

			-- Visual Upgrade-Potential Gauge (hover tooltip shows ALL exact weighted drop upgrades!)
			local gaugeW = math.max(180, (w - 28) - 295)
			local pctFill = isUpcoming and 25 or math.max(8, math.min(100, math.floor((r.score / maxRmScore) * 100)))
			local gr, gg, gb = 0.24, 0.84, 0.48
			if isUpcoming then gr, gg, gb = 0.48, 0.56, 0.68
			elseif r.upgradeCount == 0 then gr, gg, gb = 0.40, 0.62, 0.82
			elseif (r.bestPct or 0) >= 15 then gr, gg, gb = 0.22, 0.92, 0.45 end

			local ttLines = {
				{ left = "Bewertung:", right = string.format("%.0f Pkt (%s)", r.score or 0, tostring(r.fitTag or "")) },
				{ left = "Passende Upgrades:", right = string.format("%d Items (+%.1f%% Potenzial)", r.upgradeCount or 0, r.totalGainPct or 0) },
			}
			for ui = 1, math.min(6, #(r.upgrades or {})) do
				local up = r.upgrades[ui]
				table.insert(ttLines, {
					left = "  " .. tostring(up.name):sub(1, 28) .. " (" .. tostring(up.boss):sub(1, 16) .. ")",
					right = string.format("|cff4ade80+%.1f%%|r", up.pct or 0),
				})
			end
			if #(r.upgrades or {}) == 0 then
				if (r.uncachedCount or 0) > 0 then
					table.insert(ttLines, "|cfffbbf24Lade Item-Stats vom Server... kurz warten oder neu öffnen.|r")
				else
					table.insert(ttLines, "|cff94a3b8Deine aktuelle Ausrüstung ist hier bereits stärker gewichtet.|r")
				end
			end

			if UI.CreateVisualGauge then
				local g = UI:CreateVisualGauge(row, gaugeW, 20, {
					pct = pctFill, r = gr, g = gg, b = gb,
					label = (r.upgradeCount or 0) > 0
						and string.format("%d Upgrades (Bestes: +%.0f%%)", r.upgradeCount, r.bestPct or 0)
						or tostring(r.fitTag or "Kein direktes Upgrade"),
					rightText = "",
					tooltipTitle = s.name .. " — Talent-Upgrade-Analyse",
					tooltipLines = ttLines,
				})
				g:SetPoint("BOTTOMLEFT", badge, "BOTTOMRIGHT", 8, 2)
			end

			-- Up to 3 clickable Top-Upgrade Item Icons with native Item Tooltip!
			local navBtn = UI:CreateButton(row, L("TODO_NAV_ROUTE"), 72, 22, function()
				if _G.PluribusNavigationUI then
					_G.PluribusNavigationUI:SetWaypoint(s.name, s.zone, s.x, s.y)
				end
			end, not isUpcoming)
			navBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)

			local prevIc = navBtn
			for ui = math.min(3, #(r.upgrades or {})), 1, -1 do
				local up = r.upgrades[ui]
				local icSlot = UI:CreateItemSlot(row, 28, { itemID = up.itemID, link = up.link, quality = up.quality })
				icSlot:SetPoint("RIGHT", prevIc, "LEFT", -4, 0)
				prevIc = icSlot
			end

			y = y - 64
		end

		if #ranked == 0 then
			local em = UI:CreateLabel(scroll.content,
				string.format("|cff94a3b8Auf Level %d lohnt sich Quest- & Open-World-Gear — erste Dungeons starten ab Level 13-17.|r", myLvl),
				0.78, 0.86, 0.94)
			em:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 6, y - 4)
			y = y - 28
		else
			for idx, r in ipairs(ranked) do
				RenderRoadmapRow(idx, r, false)
			end
		end

		if #upcoming > 0 then
			y = y - 6
			local uHdr = UI:CreateLabel(scroll.content, "|cff94a3b8Demnächst erreichbar (nächste Stufen):|r", 1, 1, 1, "GameFontNormalSmall")
			uHdr:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 4, y)
			y = y - 20
			for idx, r in ipairs(upcoming) do
				RenderRoadmapRow(idx, r, true)
			end
		end

		-- Auto-refresh once uncached dungeon drop items arrive from WoW server
		if (self._roadmapPendingCache or 0) > 0 and C_Timer and C_Timer.After and not self._roadmapRefetchScheduled then
			self._roadmapRefetchScheduled = true
			C_Timer.After(1.1, function()
				PluribusGearAdvisor._roadmapRefetchScheduled = false
				if onRefresh and _G.PluribusMainWindow and _G.PluribusMainWindow:IsVisible() and PluribusGearAdvisor.subTab == "roadmap" then
					onRefresh()
				end
			end)
		end

	elseif self.subTab == "talents" then
		local tCard = UI:CreateBannerCard(scroll.content, w - 28, 62, "Interface\\Icons\\Ability_Marksmanship",
			"|cff38bdf8" .. (profile.label or specKey) .. "|r",
			profile.talents or "Warcraft Forever 1.60.1 Build",
			0.22, 0.74, 0.97)
		tCard:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 2, y)
		y = y - 70

		local allSpecs = SPEC_PROFILES[cls] or SPEC_PROFILES.WARRIOR
		for sKey, sDef in pairs(allSpecs) do
			local card = UI:CreateCard(scroll.content, w - 28, 62, sDef.label)
			card:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 2, y)
			local lbl = UI:CreateLabel(card, "|cfffbbf24Build:|r " .. tostring(sDef.talents), 0.86, 0.92, 0.98)
			lbl:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -28)
			local useBtn = UI:CreateButton(card, sKey == specKey and "Active" or "Select", 90, 22, function()
				local gdb = PluribusGearAdvisor:GetGearDB()
				gdb.specOverride[PluribusHive:GetPlayerShortName()] = sKey
				if onRefresh then onRefresh() end
			end, sKey == specKey)
			useBtn:SetPoint("RIGHT", card, "RIGHT", -10, -4)
			y = y - 68
		end

	else
		local r = self:GetSessionRates()
		local toggleBtn = UI:CreateButton(scroll.content, (self.xpBarFrame and self.xpBarFrame:IsVisible()) and "Hide /xpbar" or "Show /xpbar", 150, 26, function()
			PluribusGearAdvisor:ToggleXPBar()
			if onRefresh then onRefresh() end
		end, true)
		toggleBtn:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 2, y)

		local ltBtn = UI:CreateButton(scroll.content, (self.lootTrackerFrame and self.lootTrackerFrame:IsVisible()) and "Hide Loot-Tracker" or "Show Loot-Tracker", 160, 26, function()
			PluribusGearAdvisor:ToggleLootTracker()
			if onRefresh then onRefresh() end
		end)
		ltBtn:SetPoint("LEFT", toggleBtn, "RIGHT", 8, 0)
		y = y - 36

		local statCard = UI:CreateCard(scroll.content, w - 28, 76, "Session XP & Loot")
		statCard:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 2, y)
		local sTxt = string.format("XP: |cff38bdf8%.1f%%|r (%d/%d · Rested %d)  ·  |cff4ade80%dk XP/h|r\nGold + AH Loot: |cfffbbf24%s/h|r  ·  Items: %d",
			r.pct, r.curXp, r.maxXp, r.rested, math.floor(r.xpHr / 1000), PluribusUtils:FormatGold(r.goldHr), self.session.itemsLooted or 0)
		local sLbl = UI:CreateLabel(statCard, sTxt, 0.88, 0.94, 0.98)
		sLbl:SetPoint("TOPLEFT", statCard, "TOPLEFT", 10, -28)
		y = y - 84

		local up = self:GetUpcomingBagUpgrades()
		local uHdr = UI:CreateLabel(scroll.content, "|cff4ade80Upcoming Bag Upgrades (" .. #up .. "):|r")
		uHdr:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 4, y)
		y = y - 20
		for idx, it in ipairs(up) do
			local row = UI:CreateListRow(scroll.content, w - 28, 30, idx)
			row:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 2, y)
			local l1 = UI:CreateLabel(row, string.format("Lv %d — %s  |cff4ade80+%.1f%%|r", it.reqLevel, it.link or it.name, it.pct))
			l1:SetPoint("LEFT", row, "LEFT", 8, 0)
			y = y - 32
		end
	end

	scroll.content:SetHeight(math.max(300, math.abs(y) + 14))
end

-- ============================================================================
-- Sharpie's Gear Judge: Quest Reward Upgrade Badges & Live Floating Loot Tracker
-- ============================================================================
local questUpgradeTags = setmetatable({}, { __mode = "k" })

function PluribusGearAdvisor:RefreshQuestRewardBadges()
	local numChoices = (GetNumQuestChoices and GetNumQuestChoices()) or 0
	if numChoices <= 0 then return end
	local bestIdx, bestPct = nil, 0.5
	for i = 1, math.min(6, numChoices) do
		local link = GetQuestItemLink and GetQuestItemLink("choice", i)
		if link then
			local ev = self:EvaluateItem(link)
			if ev and ev.equippable and (ev.pctDelta or ev.pct or 0) > bestPct then
				bestPct = ev.pctDelta or ev.pct or 0
				bestIdx = i
			end
		end
	end
	for i = 1, 6 do
		local btn = _G["QuestInfoRewardsFrameQuestInfoItem" .. i] or _G["QuestRewardItem" .. i]
		if btn then
			local tag = questUpgradeTags[btn]
			if not tag then
				tag = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
				tag:SetPoint("TOPLEFT", btn, "TOPLEFT", 2, -2)
				questUpgradeTags[btn] = tag
			end
			if bestIdx and i == bestIdx then
				tag:SetText(string.format("|cff4ade80+%.0f%% UP|r", bestPct))
				tag:Show()
			else
				tag:Hide()
			end
		end
	end
end

function PluribusGearAdvisor:ToggleLootTracker(forceShow)
	local UI = _G.PluribusUIFramework
	if not UI then return end
	if not self.lootTrackerFrame then
		local f = CreateFrame("Frame", "PluribusLootTrackerWindow", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
		f:SetSize(272, 224)
		f:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -24, 140)
		f:SetMovable(true)
		f:EnableMouse(true)
		f:SetClampedToScreen(true)
		f:RegisterForDrag("LeftButton")
		f:SetScript("OnDragStart", f.StartMoving)
		f:SetScript("OnDragStop", f.StopMovingOrSizing)
		UI:ApplyBackdrop(f, 0.05, 0.07, 0.11, 0.94, 0.22, 0.74, 0.52, 0.92)

		local hdr = UI:CreateLabel(f, "|cff4ade80Pluribus Loot Tracker|r", 1, 1, 1, "GameFontHighlightSmall")
		hdr:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -6)

		local closeB = UI:CreateButton(f, "x", 16, 15, function()
			f:Hide()
			PluribusGearAdvisor:GetGearDB().showLootTracker = false
		end)
		closeB:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -4)

		local rstB = UI:CreateButton(f, "Reset", 40, 15, function()
			PluribusGearAdvisor.session.startedAt = time()
			PluribusGearAdvisor.session.copperLooted = 0
			PluribusGearAdvisor.session.ahValueLooted = 0
			PluribusGearAdvisor.session.itemsLooted = 0
			PluribusGearAdvisor.session.lootLog = {}
			PluribusGearAdvisor:RefreshLootTracker()
		end)
		rstB:SetPoint("RIGHT", closeB, "LEFT", -3, 0)

		local fltB
		fltB = UI:CreateButton(f, "Alle", 36, 15, function()
			local nxt = { [0] = 2, [2] = 3, [3] = 0 }
			PluribusGearAdvisor.lootMinQuality = nxt[PluribusGearAdvisor.lootMinQuality or 0] or 0
			local lbl = (PluribusGearAdvisor.lootMinQuality == 3 and "Blau+") or (PluribusGearAdvisor.lootMinQuality == 2 and "Grün+") or "Alle"
			fltB:SetText(lbl)
			PluribusGearAdvisor:RefreshLootTracker()
		end)
		fltB:SetPoint("RIGHT", rstB, "LEFT", -3, 0)

		local sumL = UI:CreateLabel(f, "", 0.88, 0.94, 1.0, "GameFontHighlightSmall")
		sumL:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -24)
		sumL:SetWidth(256)
		sumL:SetJustifyH("LEFT")
		f.sumL = sumL

		local feedL = UI:CreateLabel(f, "", 0.86, 0.90, 0.96, "GameFontHighlightSmall")
		feedL:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -56)
		feedL:SetWidth(256)
		feedL:SetJustifyH("LEFT")
		f.feedL = feedL

		if UI.MakeResizable then
			UI:MakeResizable(f, {
				storageKey = "PluribusLootTrackerWindow",
				minWidth = 220,
				minHeight = 130,
				maxWidth = 720,
				maxHeight = 760,
				defaultWidth = 272,
				defaultHeight = 224,
				onResize = function(nw, nh, isFinal)
					local cw = math.max(196, nw - 16)
					if f.sumL then f.sumL:SetWidth(cw) end
					if f.feedL then f.feedL:SetWidth(cw) end
					if isFinal and f:IsVisible() then
						PluribusGearAdvisor:RefreshLootTracker()
					end
				end,
			})
		end

		f:Hide()
		self.lootTrackerFrame = f
	end

	local gdb = self:GetGearDB()
	if forceShow == true or not self.lootTrackerFrame:IsVisible() then
		gdb.showLootTracker = true
		self.lootTrackerFrame:Show()
		self:RefreshLootTracker()
	else
		gdb.showLootTracker = false
		self.lootTrackerFrame:Hide()
	end
end

function PluribusGearAdvisor:RefreshLootTracker()
	local f = self.lootTrackerFrame
	if not f or not f:IsVisible() then return end
	local cw = math.max(196, math.floor((f:GetWidth() or 272) - 16))
	if f.sumL then f.sumL:SetWidth(cw) end
	if f.feedL then f.feedL:SetWidth(cw) end

	local r = self:GetSessionRates()
	local totVal = (self.session.copperLooted or 0) + (self.session.ahValueLooted or 0)
	f.sumL:SetText(string.format("Loot: |cffffd700%s|r  ·  |cff4ade80%s/Std|r\nItems: |cffffffff%d|r  ·  Bargeld: %s",
		PluribusUtils:FormatGold(totVal), PluribusUtils:FormatGold(r.goldHr), self.session.itemsLooted or 0, PluribusUtils:FormatGold(self.session.copperLooted or 0)))

	local maxLines = math.max(3, math.min(40, math.floor(((f:GetHeight() or 224) - 66) / 14)))
	local lines = {}
	local minQ = self.lootMinQuality or 0
	for _, entry in ipairs(self.session.lootLog or {}) do
		if (entry.quality or 1) >= minQ and #lines < maxLines then
			local upTag = (entry.upgradePct and entry.upgradePct > 0.5) and string.format(" |cff4ade80+%.0f%%|r", entry.upgradePct) or ""
			local valTag = (entry.valueCopper and entry.valueCopper > 0) and (" |cffffd700" .. PluribusUtils:FormatGold(entry.valueCopper) .. "|r") or ""
			table.insert(lines, string.format("%dx %s%s%s", entry.qty or 1, tostring(entry.link or entry.name), upTag, valTag))
		end
	end
	if #lines == 0 then
		table.insert(lines, "|cff64748bNoch kein Loot in dieser Session.|r")
	end
	f.feedL:SetText(table.concat(lines, "\n"))
end

-- ============================================================================
-- CHARACTERFRAME DOCKED GEARJUDGE DRAWER (RESIZABLE) + TALENTFRAME OVERLAY
-- ============================================================================
local talentBadges = {}

function PluribusGearAdvisor:NavigateToItemSource(src)
	if not src then return end
	if src.inst and _G.PluribusCodex and _G.PluribusCodex.StartDungeonQuestPrepRoute then
		for _, inst in ipairs(_G.PluribusCodex.INSTANCES or {}) do
			if inst.id == src.inst or inst.short == src.inst then
				_G.PluribusCodex:StartDungeonQuestPrepRoute(inst)
				return
			end
		end
	end
	if src.z and src.z ~= "" and _G.PluribusHiveForever and _G.PluribusHiveForever.PlanJourneyTo then
		_G.PluribusHiveForever:PlanJourneyTo(src.z, tonumber(src.x) or 50, tonumber(src.y) or 50, src.label or "GearJudge-Ziel")
	elseif _G.PluribusHive then
		_G.PluribusHive:Print("|cff00ccffGearJudge Quelle:|r " .. tostring(src.label or src.z or "Unbekannt"))
	end
end

function PluribusGearAdvisor:OpenCharacterPanel()
	if not (InCombatLockdown and InCombatLockdown()) then
		if ToggleCharacter and _G.CharacterFrame and not _G.CharacterFrame:IsShown() then
			pcall(ToggleCharacter, "PaperDollFrame")
		elseif _G.CharacterFrame and not _G.CharacterFrame:IsShown() then
			pcall(_G.CharacterFrame.Show, _G.CharacterFrame)
		end
	end
	local pager = self:EnsureCharacterDrawer()
	if pager and pager.OpenPage then
		pager:OpenPage("gearjudge")
	end
end

function PluribusGearAdvisor:EnsureCharacterDrawer()
	if not _G.CharacterFrame then return nil end
	local UI = _G.PluribusUIFramework
	if not UI or not UI.GetOrCreateHostPager then return nil end
	if _G.PluribusHive and _G.PluribusHive:GetConfig().attachSideTabs == false then return nil end
	if InCombatLockdown and InCombatLockdown() then return self.characterPager end

	-- Hide legacy floating button/drawer if any old session created them
	if _G.PluribusCharGearToggleBtn and _G.PluribusCharGearToggleBtn.Hide then
		_G.PluribusCharGearToggleBtn:Hide()
	end
	if _G.PluribusCharacterGearDrawer and _G.PluribusCharacterGearDrawer.Hide then
		_G.PluribusCharacterGearDrawer:Hide()
	end

	local pager = UI:GetOrCreateHostPager(_G.CharacterFrame, "character", {
		preferredY = -66,
		minYOffset = -56,
		spacing = 46,
		tabSize = 34,
		insetLeft = 14,
		insetRight = 32,
		insetTop = 64,
		insetBottom = 74,
	})
	if not pager then return nil end
	self.characterPager = pager
	self.charSubTab = self.charSubTab or "gear"

	if not pager:HasPage("gearjudge") then
		pager:AddPage({
			id = "gearjudge",
			icon = "Interface\\Icons\\INV_Chest_Chain_04",
			title = "Pluribus GearJudge (Sim)",
			tooltip = "Ausrüstungs-Ranking, Zauber-Priorität & Talent-Empfehlungen direkt im Charakterfenster.",
			render = function(c, w, _, onRefresh)
				PluribusGearAdvisor:RenderGearJudgePageInto(c, w, onRefresh)
			end,
		})
	end

	return pager
end

function PluribusGearAdvisor:RenderGearJudgePageInto(sc, width, onRefresh)
	local UI = _G.PluribusUIFramework
	if not UI or not sc then return end
	local w = math.max(240, (width or 300) - 4)
	local myLvl = UnitLevel and UnitLevel("player") or 60
	local role = self:GetSelectedSimRole()
	local simProf, gs = self:GetActiveGearSimProfile(myLvl)
	self.charSubTab = self.charSubTab or "gear"

	local cy = -4
	local roleBtn = UI:CreateButton(sc, "Rolle: " .. (ROLE_LABELS[role] or role), math.min(164, w - 70), 22, function()
		PluribusGearAdvisor:CycleSimRole()
		if onRefresh then onRefresh() end
	end, true)
	roleBtn:SetPoint("TOPLEFT", sc, "TOPLEFT", 2, cy)

	local lvlLbl = sc:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	lvlLbl:SetPoint("LEFT", roleBtn, "RIGHT", 8, 0)
	lvlLbl:SetText(string.format("|cffffd100Stufe %d|r", myLvl))
	cy = cy - 28

	local tabW = math.floor((w - 12) / 3)
	local t1 = UI:CreateButton(sc, "Ausrüstung", tabW, 22, function()
		PluribusGearAdvisor.charSubTab = "gear"
		if onRefresh then onRefresh() end
	end, self.charSubTab == "gear")
	t1:SetPoint("TOPLEFT", sc, "TOPLEFT", 2, cy)
	local t2 = UI:CreateButton(sc, "Zauber", tabW, 22, function()
		PluribusGearAdvisor.charSubTab = "spells"
		if onRefresh then onRefresh() end
	end, self.charSubTab == "spells")
	t2:SetPoint("LEFT", t1, "RIGHT", 4, 0)
	local t3 = UI:CreateButton(sc, "Talente", tabW, 22, function()
		PluribusGearAdvisor.charSubTab = "talents"
		if onRefresh then onRefresh() end
	end, self.charSubTab == "talents")
	t3:SetPoint("LEFT", t2, "RIGHT", 4, 0)
	cy = cy - 30

	if not simProf then
		local em = sc:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		em:SetPoint("TOPLEFT", sc, "TOPLEFT", 4, cy)
		em:SetWidth(w - 8)
		em:SetJustifyH("LEFT")
		em:SetText("|cffffcc00Keine GearSim-Daten gefunden.|r Aktiviere 'PluribusDB' für Live-Simulationsprofile.")
		sc:SetHeight(math.max(180, math.abs(cy) + 48))
		return
	end

	-- Active Set Bonuses Summary Banner
	local setCounts = self:GetEquippedSetCounts()
	local setParts = {}
	for sId, cnt in pairs(setCounts) do
		local sDisplay = (gs and gs.sets and gs.sets[sId] and gs.sets[sId].n) or sId
		table.insert(setParts, string.format("%s (%d)", sDisplay, cnt))
	end
	if #setParts > 0 then
		local sTxt = sc:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		sTxt:SetPoint("TOPLEFT", sc, "TOPLEFT", 4, cy)
		sTxt:SetWidth(w - 8)
		sTxt:SetJustifyH("LEFT")
		sTxt:SetText("|cff4ade80Aktive Sets:|r " .. table.concat(setParts, ", "))
		cy = cy - 22
	end

	local guide = self:GetGearSimGuide(nil, role)

	if self.charSubTab == "gear" then
		local slotOrder = { "Head", "Neck", "Shoulder", "Back", "Chest", "Wrist", "Hands", "Waist", "Legs", "Feet", "Finger1", "Trinket1", "MainHand", "OffHand", "Ranged" }
		for _, sName in ipairs(slotOrder) do
			local list = self:GetSimSlotRankingList(simProf, sName)
			if list and #list > 0 then
				local top = list[1]
				local meta = gs and gs.items and gs.items[top.id]
				local row = CreateFrame("Frame", nil, sc, BackdropTemplateMixin and "BackdropTemplate" or nil)
				row:SetPoint("TOPLEFT", sc, "TOPLEFT", 2, cy)
				row:SetSize(w - 4, 42)
				if UI and UI.ApplyBackdrop then UI:ApplyBackdrop(row, 0.08, 0.11, 0.17, 0.92, 0.20, 0.28, 0.40, 0.85) end

				local hasRoute = meta and meta.src and (meta.src.z or meta.src.inst)
				local txtW = math.max(120, w - (hasRoute and 76 or 16))

				local lbl = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
				lbl:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -5)
				lbl:SetWidth(txtW)
				if lbl.SetWordWrap then lbl:SetWordWrap(false) end
				lbl:SetJustifyH("LEFT")
				local iName = (meta and meta.n) or ("Item #" .. tostring(top.id))
				local setTag = (meta and meta.set and meta.set ~= "") and (" |cff4ade80[Set]|r") or ""
				lbl:SetText(string.format("|cff38bdf8%s:|r |cffffd100%s|r%s", sName, iName, setTag))

				local sub = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
				sub:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -22)
				sub:SetWidth(txtW)
				if sub.SetWordWrap then sub:SetWordWrap(false) end
				sub:SetJustifyH("LEFT")
				local src = meta and meta.src
				local srcLabel = (src and (src.label or src.z)) or "Dungeon/Quest"
				local enchTxt = (top.e and top.e ~= "" and top.e ~= "Keine") and (" · VZ: " .. tostring(top.e)) or ""
				sub:SetText(string.format("Score: %.0f%s · %s", tonumber(top.sc or top.s) or 0, enchTxt, srcLabel))

				if hasRoute then
					local rBtn = UI:CreateButton(row, "Route", 56, 20, function()
						PluribusGearAdvisor:NavigateToItemSource(src)
					end, true)
					rBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)
				end
				cy = cy - 45
			end
		end
	elseif self.charSubTab == "spells" then
		local rotHdr = sc:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		rotHdr:SetPoint("TOPLEFT", sc, "TOPLEFT", 4, cy)
		rotHdr:SetText("|cff38bdf8Zauber- & Kampf-Priorität (Stufe " .. tostring(myLvl) .. "):|r")
		cy = cy - 18
		local rotList = (guide and guide.rotation) or simProf.rotation or {}
		local rotIdx = 0
		for _, entry in ipairs(rotList) do
			local reqLv = type(entry) == "table" and (tonumber(entry.lvl) or 1) or 1
			if reqLv <= myLvl then
				rotIdx = rotIdx + 1
				local fs = sc:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
				fs:SetPoint("TOPLEFT", sc, "TOPLEFT", 6, cy)
				fs:SetWidth(w - 12)
				fs:SetJustifyH("LEFT")
				if type(entry) == "table" then
					local spName = tostring(entry.s or entry.name or "")
					local cond = entry.c and (" |cff94a3b8- " .. tostring(entry.c) .. "|r") or ""
					fs:SetText(string.format("|cffffd100%d.|r %s%s", rotIdx, spName, cond))
				else
					fs:SetText(string.format("|cffffd100%d.|r %s", rotIdx, tostring(entry)))
				end
				cy = cy - 22
			end
		end
		cy = cy - 8
		local trHdr = sc:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		trHdr:SetPoint("TOPLEFT", sc, "TOPLEFT", 4, cy)
		trHdr:SetText("|cff4ade80Klassenlehrer-Zauber (bis Stufe " .. tostring(myLvl) .. "):|r")
		cy = cy - 18
		local trList = (guide and guide.trainer) or simProf.trainer or {}
		for _, sp in ipairs(trList) do
			local lv = type(sp) == "table" and (tonumber(sp.lvl) or 1) or 1
			if lv <= myLvl + 2 then
				local fs = sc:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
				fs:SetPoint("TOPLEFT", sc, "TOPLEFT", 6, cy)
				fs:SetWidth(w - 12)
				fs:SetJustifyH("LEFT")
				local tag = lv <= myLvl and "|cff4ade80[Lernen!]|r" or "|cff94a3b8[Bald]|r"
				local spTitle = type(sp) == "table" and tostring(sp.s or sp.name or "") or tostring(sp)
				local note = (type(sp) == "table" and sp.n) and (" |cff94a3b8(" .. tostring(sp.n) .. ")|r") or ""
				fs:SetText(string.format("%s L%d %s%s", tag, lv, spTitle, note))
				cy = cy - 18
			end
		end
	else
		local buildTitle = (guide and guide.buildName) or simProf.tree or simProf.build or "Standard"
		local tHdr = sc:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		tHdr:SetPoint("TOPLEFT", sc, "TOPLEFT", 4, cy)
		tHdr:SetWidth(w - 10)
		tHdr:SetJustifyH("LEFT")
		tHdr:SetText("|cff38bdf8Build:|r |cffffd100" .. tostring(buildTitle) .. "|r")
		cy = cy - 24

		local openTBtn = UI:CreateButton(sc, "Talentfenster mit Overlay öffnen", math.min(220, w - 8), 22, function()
			if ToggleTalentFrame then pcall(ToggleTalentFrame) end
			PluribusGearAdvisor:RefreshTalentOverlay()
		end, true)
		openTBtn:SetPoint("TOPLEFT", sc, "TOPLEFT", 4, cy)
		cy = cy - 30

		local ptsAvail = math.max(0, myLvl - 9)
		local pInfo = sc:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		pInfo:SetPoint("TOPLEFT", sc, "TOPLEFT", 4, cy)
		pInfo:SetText(string.format("|cff94a3b8Talentpunkte auf Stufe %d: %d|r", myLvl, ptsAvail))
		cy = cy - 20

		local talList = (guide and guide.talents) or simProf.talents or {}
		for idx, tStep in ipairs(talList) do
			local fs = sc:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			fs:SetPoint("TOPLEFT", sc, "TOPLEFT", 6, cy)
			fs:SetWidth(w - 12)
			fs:SetJustifyH("LEFT")
			fs:SetText(string.format("|cffffd100%d.|r %s |cff4ade80(Ziel: %d Pkt · Baum %d)|r", idx, tostring(tStep.n or tStep.name or "Talent"), tonumber(tStep.r or tStep.ranks) or 1, tonumber(tStep.t or tStep.tab) or 1))
			cy = cy - 18
		end
	end
	sc:SetHeight(math.max(220, math.abs(cy) + 16))
end

function PluribusGearAdvisor:RefreshCharacterDrawer()
	if self.characterPager and self.characterPager.overlay and self.characterPager.overlay:IsShown()
		and self.characterPager:GetActivePageId() == "gearjudge" then
		self.characterPager:RefreshActivePage()
	end
end

function PluribusGearAdvisor:RefreshTalentOverlay()
	local tf = _G.PlayerTalentFrame
	if not tf or not tf:IsShown() then return end
	local myLvl = UnitLevel and UnitLevel("player") or 60
	local simProf = self:GetActiveGearSimProfile(myLvl)
	local guide = self:GetGearSimGuide()
	if not simProf and not guide then return end

	if not _G.PluribusTalentOverlayBanner then
		local UI = _G.PluribusUIFramework
		local b = CreateFrame("Frame", "PluribusTalentOverlayBanner", tf, BackdropTemplateMixin and "BackdropTemplate" or nil)
		b:SetSize(330, 34)
		b:SetPoint("BOTTOMLEFT", tf, "TOPLEFT", 12, 2)
		if UI and UI.ApplyBackdrop then
			UI:ApplyBackdrop(b, 0.05, 0.08, 0.14, 0.96, 0.22, 0.85, 0.45, 1)
		end
		b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		b.text:SetPoint("LEFT", 8, 0)
		b.text:SetPoint("RIGHT", -8, 0)
		b.text:SetJustifyH("LEFT")
	end

	-- Find next talent to invest into across all 3 tabs
	local curTab = PanelTemplates_GetSelectedTab and PanelTemplates_GetSelectedTab(tf) or 1
	local nextRec = nil
	local targetByName = {}
	local talList = (guide and guide.talents) or (simProf and simProf.talents) or {}
	local buildTitle = (guide and guide.buildName) or (simProf and (simProf.tree or simProf.build)) or ""
	for _, tStep in ipairs(talList) do
		local tName = tostring(tStep.n or tStep.name or "")
		local tRanks = tonumber(tStep.r or tStep.ranks) or 1
		local tTab = tonumber(tStep.t or tStep.tab) or 1
		targetByName[string.lower(tName)] = { ranks = tRanks, tab = tTab, name = tName }
		if not nextRec and GetNumTalents and GetTalentInfo then
			for ti = 1, (GetNumTalents(tTab) or 0) do
				local n, _, _, _, curRank = GetTalentInfo(tTab, ti)
				if n and string.lower(n):find(string.lower(tName), 1, true) and (curRank or 0) < tRanks then
					nextRec = { name = n, tab = tTab, cur = curRank or 0, target = tRanks }
					break
				end
			end
		end
	end

	local banner = _G.PluribusTalentOverlayBanner
	if nextRec then
		banner.text:SetText(string.format("|cff00ccffGearJudge:|r |cffffd100%s|r -> Nächstes: |cff4ade80%s (%d/%d, Baum %d)|r", tostring(buildTitle), nextRec.name, nextRec.cur, nextRec.target, nextRec.tab))
	else
		banner.text:SetText(string.format("|cff00ccffGearJudge:|r |cffffd100%s|r (Rolle: %s)", tostring(buildTitle), ROLE_LABELS[self:GetSelectedSimRole()] or ""))
	end
	banner:Show()

	-- Draw taint-free rank badges & green glow on PlayerTalentFrameTalent1..24
	if GetNumTalents and GetTalentInfo then
		local numT = GetNumTalents(curTab) or 0
		for i = 1, 24 do
			local btn = _G["PlayerTalentFrameTalent" .. i]
			if btn then
				local badge = talentBadges[btn]
				if not badge then
					badge = CreateFrame("Frame", nil, btn)
					badge:SetAllPoints(btn)
					badge.fs = badge:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
					badge.fs:SetPoint("TOPLEFT", btn, "TOPLEFT", 1, -1)
					badge.glow = badge:CreateTexture(nil, "OVERLAY")
					badge.glow:SetAllPoints(btn)
					badge.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
					badge.glow:SetBlendMode("ADD")
					badge.glow:SetVertexColor(0.20, 0.98, 0.45, 0.95)
					badge.glow:Hide()
					badge:Hide()
					talentBadges[btn] = badge
				end
				if i <= numT then
					local n, _, _, _, curRank = GetTalentInfo(curTab, i)
					local matched = nil
					if n then
						local lowN = string.lower(n)
						for k, info in pairs(targetByName) do
							if info.tab == curTab and (lowN == k or lowN:find(k, 1, true) or k:find(lowN, 1, true)) then
								matched = info
								break
							end
						end
					end
					if matched then
						local isNext = nextRec and nextRec.tab == curTab and nextRec.name == n
						badge.fs:SetText(string.format("|cff4ade80%d/%d|r", curRank or 0, matched.ranks))
						badge.glow:SetShown(isNext == true)
						badge:Show()
					else
						badge:Hide()
					end
				else
					badge:Hide()
				end
			end
		end
	end
end

function PluribusGearAdvisor:HookTalentFrame()
	if self._talentHooked or not _G.PlayerTalentFrame then return end
	self._talentHooked = true
	_G.PlayerTalentFrame:HookScript("OnShow", function()
		PluribusGearAdvisor:RefreshTalentOverlay()
	end)
	if hooksecurefunc and _G.PlayerTalentFrame_Update then
		pcall(hooksecurefunc, "PlayerTalentFrame_Update", function()
			PluribusGearAdvisor:RefreshTalentOverlay()
		end)
	end
end

function PluribusGearAdvisor:Initialize()
	if self.initialized then return end
	self.initialized = true
	self.session.startedAt = time()
	self.session.lootLog = self.session.lootLog or {}
	self:GetGearDB()

	-- Dock GearJudge button & resizable drawer onto CharacterFrame
	if _G.CharacterFrame then
		self:EnsureCharacterDrawer()
		_G.CharacterFrame:HookScript("OnShow", function()
			PluribusGearAdvisor:EnsureCharacterDrawer()
			PluribusGearAdvisor:RefreshCharacterDrawer()
		end)
	end
	self:HookTalentFrame()

	local f = CreateFrame("Frame")
	for _, ev in ipairs({
		"ADDON_LOADED",
		"PLAYER_ENTERING_WORLD",
		"PLAYER_EQUIPMENT_CHANGED",
		"CHARACTER_POINTS_CHANGED",
		"ACTIVE_TALENT_GROUP_CHANGED",
		"PLAYER_LEVEL_UP",
		"BAG_UPDATE_DELAYED",
		"LOOT_OPENED",
		"START_LOOT_ROLL",
		"MERCHANT_SHOW",
		"MERCHANT_UPDATE",
		"CHAT_MSG_COMBAT_XP_GAIN",
		"CHAT_MSG_MONEY",
		"CHAT_MSG_LOOT",
		"QUEST_TURNED_IN",
		"QUEST_COMPLETE",
		"QUEST_DETAIL",
	}) do
		pcall(f.RegisterEvent, f, ev)
	end

	f:SetScript("OnEvent", function(_, event, arg1, arg2)
		if event == "ADDON_LOADED" and arg1 == "Blizzard_TalentUI" then
			PluribusGearAdvisor:HookTalentFrame()
		elseif event == "PLAYER_ENTERING_WORLD" then
			PluribusGearAdvisor:EnsureCharacterDrawer()
			PluribusGearAdvisor:HookTalentFrame()
			PluribusGearAdvisor:SnapshotMyGearForAlts()
			if PluribusGearAdvisor:GetGearDB().showXpBar then
				PluribusGearAdvisor:ToggleXPBar(true)
			end
			if PluribusGearAdvisor:GetGearDB().showLootTracker then
				PluribusGearAdvisor:ToggleLootTracker(true)
			end
		elseif event == "PLAYER_EQUIPMENT_CHANGED" or event == "CHARACTER_POINTS_CHANGED" or event == "ACTIVE_TALENT_GROUP_CHANGED" or event == "PLAYER_LEVEL_UP" then
			PluribusGearAdvisor:InvalidateGearCaches(false)
			PluribusGearAdvisor:SnapshotMyGearForAlts()
			PluribusGearAdvisor:ScheduleBagUpgradeArrowsRefresh(0.02)
			PluribusGearAdvisor:RefreshCharacterDrawer()
			PluribusGearAdvisor:RefreshTalentOverlay()
		elseif event == "BAG_UPDATE_DELAYED" then
			-- Skip redundant native bag arrow scan if Pluribus Unified Bags replaced native bags and no native container/loot/merchant frame is open
			local anyNativeVisible = (_G.LootFrame and _G.LootFrame:IsShown())
				or (_G.MerchantFrame and _G.MerchantFrame:IsShown())
				or (_G.ContainerFrameCombinedBags and _G.ContainerFrameCombinedBags:IsShown())
			if not anyNativeVisible then
				for i = 1, 5 do
					local cf = _G["ContainerFrame" .. i]
					if cf and cf:IsShown() then anyNativeVisible = true break end
				end
			end
			if anyNativeVisible then
				PluribusGearAdvisor:ScheduleBagUpgradeArrowsRefresh(0.20)
			end
		elseif event == "LOOT_OPENED" or event == "START_LOOT_ROLL" or event == "MERCHANT_SHOW" or event == "MERCHANT_UPDATE" then
			PluribusGearAdvisor:ScheduleBagUpgradeArrowsRefresh(0.08)
		elseif event == "QUEST_COMPLETE" or event == "QUEST_DETAIL" then
			if C_Timer and C_Timer.After then
				C_Timer.After(0.1, function() PluribusGearAdvisor:RefreshQuestRewardBadges() end)
			else
				PluribusGearAdvisor:RefreshQuestRewardBadges()
			end
		elseif event == "CHAT_MSG_COMBAT_XP_GAIN" and type(arg1) == "string" then
			local xp = tonumber(arg1:match("(%d+)%s+experience")) or tonumber(arg1:match("(%d+)%s+Erfahrung")) or tonumber(arg1:match("(%d+)")) or 0
			PluribusGearAdvisor.session.xpGained = (PluribusGearAdvisor.session.xpGained or 0) + xp
		elseif event == "QUEST_TURNED_IN" then
			local xp = tonumber(arg2) or 0
			PluribusGearAdvisor.session.xpGained = (PluribusGearAdvisor.session.xpGained or 0) + xp
		elseif event == "CHAT_MSG_MONEY" and type(arg1) == "string" then
			local g = tonumber(arg1:match("(%d+)%s*Gold")) or 0
			local s = tonumber(arg1:match("(%d+)%s*Silver")) or tonumber(arg1:match("(%d+)%s*Silber")) or 0
			local c = tonumber(arg1:match("(%d+)%s*Copper")) or tonumber(arg1:match("(%d+)%s*Kupfer")) or 0
			PluribusGearAdvisor.session.copperLooted = (PluribusGearAdvisor.session.copperLooted or 0) + g * 10000 + s * 100 + c
			PluribusGearAdvisor:RefreshLootTracker()
		elseif event == "CHAT_MSG_LOOT" and type(arg1) == "string" then
			local itemLink = arg1:match("(|c%x+|Hitem:[^|]+|h%[[^%]]+%]|h|r)")
			local id = tonumber(arg1:match("item:(%d+)"))
			if id then
				local qty = tonumber(arg1:match("x(%d+)")) or 1
				PluribusGearAdvisor.session.itemsLooted = (PluribusGearAdvisor.session.itemsLooted or 0) + qty
				local unitCopper = 0
				if _G.PluribusHiveAuction and _G.PluribusHiveAuction.GetPrice then
					local p = _G.PluribusHiveAuction:GetPrice(id)
					if p and p.copper and p.copper > 0 then unitCopper = p.copper end
				end
				local totalVal = unitCopper * qty
				if totalVal > 0 then
					PluribusGearAdvisor.session.ahValueLooted = (PluribusGearAdvisor.session.ahValueLooted or 0) + totalVal
				end
				local nm, _, qual = nil, nil, 1
				if GetItemInfo then nm, _, qual = GetItemInfo(itemLink or id) end
				local ev = itemLink and PluribusGearAdvisor:EvaluateItem(itemLink) or nil
				table.insert(PluribusGearAdvisor.session.lootLog, 1, {
					id = id,
					name = nm or ("Item #" .. id),
					link = itemLink or nm or ("Item #" .. id),
					quality = qual or 1,
					qty = qty,
					valueCopper = totalVal,
					upgradePct = (ev and ev.equippable and (ev.pctDelta or ev.pct)) or 0,
					ts = time(),
				})
				while #PluribusGearAdvisor.session.lootLog > 40 do table.remove(PluribusGearAdvisor.session.lootLog) end
				PluribusGearAdvisor:RefreshLootTracker()
			end
		end
	end)

	if hooksecurefunc and _G.ContainerFrame_Update then
		pcall(hooksecurefunc, "ContainerFrame_Update", function()
			PluribusGearAdvisor:ScheduleBagUpgradeArrowsRefresh(0)
		end)
	end
	if hooksecurefunc and _G.MerchantFrame_UpdateMerchantInfo then
		pcall(hooksecurefunc, "MerchantFrame_UpdateMerchantInfo", function()
			PluribusGearAdvisor:ScheduleBagUpgradeArrowsRefresh(0)
		end)
	end
end

return PluribusGearAdvisor
