-- Pluribus Loot Vault Database (WoW Classic 1.12–1.15 & Warcraft Forever 1.60.1)
-- Original clean-room dataset covering Dungeons, Raids, World Bosses, Crafting, Factions, PvP, Collections & Tier Sets
-- Uses compact item tuples { itemID, fallbackName, quality, slotTag, rateOrReq, classToken } and builds an O(1) reverse
-- itemID -> sources[] index for instant Tooltip Drop-Source display & Global Search.

PluribusHiveAtlasLootData = PluribusHiveAtlasLootData or {
	MODULES = {},
	MODULE_ORDER = {
		"dungeons",
		"raids",
		"worldbosses",
		"collections",
		"pvp",
		"factions",
		"crafting",
	},
	ZONE_ALIASES = {},
	itemSources = {},
	indexed = false,
	stats = { instances = 0, pages = 0, entries = 0, uniqueItems = 0 },
}
_G.PluribusHiveAtlasLootData = PluribusHiveAtlasLootData

local M = PluribusHiveAtlasLootData.MODULES
local Z = PluribusHiveAtlasLootData.ZONE_ALIASES

local function AddModule(key, name, icon, desc)
	M[key] = {
		key = key,
		name = name,
		icon = icon,
		desc = desc,
		instances = {},
		instanceOrder = {},
	}
	return M[key]
end

local function AddInstance(modKey, instKey, name, levelRange, zoneTags, pages)
	local mod = M[modKey]
	if not mod then return end
	local inst = {
		key = instKey,
		moduleKey = modKey,
		name = name,
		levelRange = levelRange or "",
		pages = pages or {},
	}
	mod.instances[instKey] = inst
	table.insert(mod.instanceOrder, instKey)
	if type(zoneTags) == "table" then
		for _, tag in ipairs(zoneTags) do
			if type(tag) == "string" and tag ~= "" then
				Z[tag:lower()] = { moduleKey = modKey, instKey = instKey }
			end
		end
	end
end

-- ============================================================================
-- 1. DUNGEONS (All Classic 5-Man Dungeons & Wings)
-- ============================================================================
AddModule("dungeons", "Dungeons", "Interface\\Icons\\INV_Misc_Key_03", "Alle klassischen 5-Spieler-Dungeons (RFC bis Scholomance & Stratholme)")

AddInstance("dungeons", "rfc", "Ragefire Chasm (Flammenschlund)", "13-18", { "ragefire chasm", "flammenschlund" }, {
	{ key = "taragaman", name = "Taragaman the Hungerer", info = "Lv 16 Elite · Orgrimmar", items = {
		{ 14145, "Cursed Felblade", 2, "1H Schwert", "26%" },
		{ 14148, "Crystalline Cuffs", 2, "Handgelenk · Stoff", "28%" },
		{ 14149, "Subterranean Cape", 2, "Umhang", "28%" },
	}},
	{ key = "jergosh", name = "Jergosh the Invoker", info = "Lv 16 Elite · Orgrimmar", items = {
		{ 14150, "Robe of Evocation", 2, "Brust · Stoff", "33%" },
		{ 14151, "Chanting Blade", 2, "Dolch", "34%" },
		{ 14147, "Cavedweller Bracers", 2, "Handgelenk · Leder", "30%" },
	}},
	{ key = "bazzalan", name = "Bazzalan", info = "Lv 16 Elite · Endboss", items = {
		{ 14145, "Cursed Felblade", 2, "1H Schwert", "18%" },
		{ 14149, "Subterranean Cape", 2, "Umhang", "22%" },
	}},
})

AddInstance("dungeons", "wc", "Wailing Caverns (Höhlen des Wehklagens)", "17-24", { "wailing caverns", "höhlen des wehklagens" }, {
	{ key = "anacondra", name = "Lady Anacondra & Cobrahn", info = "Lv 20 Elite · Fanglords", items = {
		{ 10412, "Belt of the Fang", 2, "Taille · Leder (Set)", "16%" },
		{ 5404, "Serpent's Shoulders", 2, "Schultern · Leder", "24%" },
		{ 10410, "Leggings of the Fang", 3, "Beine · Leder (Set)", "30%" },
		{ 6460, "Cobrahn's Grasp", 2, "Taille · Kette", "32%" },
	}},
	{ key = "pythas_serpentis", name = "Lord Pythas & Lord Serpentis", info = "Lv 22 Elite · Fanglords", items = {
		{ 6472, "Stinging Viper", 3, "1H Streitkolben", "25%" },
		{ 6473, "Armor of the Fang", 3, "Brust · Leder (Set)", "24%" },
		{ 10411, "Footpads of the Fang", 2, "Füße · Leder (Set)", "22%" },
		{ 6469, "Venomstrike", 3, "Bogen", "26%" },
		{ 5970, "Serpent Gloves", 2, "Hände · Stoff", "26%" },
	}},
	{ key = "mutanus", name = "Mutanus the Devourer & Verdan", info = "Lv 22 Elite · Endboss", items = {
		{ 6461, "Slime-encrusted Pads", 3, "Schultern · Stoff", "24%" },
		{ 6463, "Deep Fathom Ring", 3, "Finger", "25%" },
		{ 6627, "Mutant Scale Breastplate", 3, "Brust · Kette", "24%" },
		{ 6629, "Sporid Cape", 2, "Umhang", "30%" },
		{ 6630, "Seedcloud Buckler", 3, "Schild", "25%" },
		{ 6631, "Living Root", 3, "Stab", "25%" },
	}},
})

AddInstance("dungeons", "dm_vc", "The Deadmines (Die Todesminen)", "17-26", { "the deadmines", "deadmines", "die todesminen", "todesminen" }, {
	{ key = "rhahk_sneed", name = "Rhahk'Zor & Sneed's Shredder", info = "Lv 19-20 Elite · Westfall", items = {
		{ 5187, "Rhahk'Zor's Hammer", 2, "2H Streitkolben", "35%" },
		{ 5194, "Taskmaster Axe", 2, "2H Axt", "32%" },
		{ 5195, "Gold-flecked Gloves", 2, "Hände · Stoff", "32%" },
		{ 2169, "Buzzer Blade", 2, "1H Schwert", "28%" },
	}},
	{ key = "gilnid_smite", name = "Gilnid & Mr. Smite", info = "Lv 20 Elite · Juggernaut", items = {
		{ 1156, "Lavishly Jeweled Ring", 3, "Finger", "28%" },
		{ 5199, "Smelting Pants", 2, "Beine · Leder", "32%" },
		{ 7230, "Smite's Mighty Hammer", 3, "2H Streitkolben", "26%" },
		{ 5196, "Smite's Reaver", 2, "1H Axt", "28%" },
		{ 5192, "Thief's Blade", 3, "1H Schwert", "24%" },
	}},
	{ key = "vancleef", name = "Edwin VanCleef & Captain Greenskin", info = "Lv 21 Elite · Endboss", items = {
		{ 5193, "Cape of the Brotherhood", 3, "Umhang", "24%" },
		{ 10399, "Blackened Defias Armor", 3, "Brust · Leder (Set)", "24%" },
		{ 5191, "Cruel Barb", 3, "1H Schwert", "22%" },
		{ 5201, "Emberstone Staff", 3, "Stab", "24%" },
		{ 5200, "Impaling Harpoon", 2, "Stangenwaffe", "28%" },
		{ 10403, "Blackened Defias Belt", 2, "Taille · Leder (Set)", "15%" },
	}},
})

AddInstance("dungeons", "sfk", "Shadowfang Keep (Burg Schattenfang)", "22-30", { "shadowfang keep", "burg schattenfang" }, {
	{ key = "silverlaine_springvale", name = "Baron Silverlaine & Commander Springvale", info = "Lv 24 Elite · Silverpine", items = {
		{ 6321, "Silverlaine's Family Seal", 3, "Finger", "28%" },
		{ 6323, "Baron's Scepter", 2, "1H Streitkolben", "32%" },
		{ 6320, "Commander's Crest", 3, "Schild", "28%" },
		{ 3191, "Arced War Axe", 2, "2H Axt", "30%" },
	}},
	{ key = "arugal", name = "Archmage Arugal & Fenrus", info = "Lv 26 Elite · Endboss", items = {
		{ 6324, "Robes of Arugal", 3, "Brust · Stoff", "28%" },
		{ 6220, "Meteor Shard", 3, "Dolch", "26%" },
		{ 6392, "Belt of Arugal", 3, "Taille · Stoff", "26%" },
		{ 6341, "Eerie Stable Lantern", 2, "Nebenhand", "30%" },
		{ 1483, "Face Smasher", 3, "1H Streitkolben", "14%" },
		{ 1482, "Shadowfang", 3, "1H Schwert (BoE)", "1%" },
		{ 1484, "Witching Stave", 3, "Stab (BoE)", "2%" },
		{ 1974, "Mindthrust Bracers", 3, "Handgelenk · Stoff (BoE)", "2%" },
	}},
})

AddInstance("dungeons", "bfd", "Blackfathom Deeps (Tiefschwarze Grotte)", "24-32", { "blackfathom deeps", "tiefschwarze grotte" }, {
	{ key = "ghamoora_sarevess", name = "Ghamoo-ra & Lady Sarevess", info = "Lv 25 Elite · Ashenvale", items = {
		{ 6907, "Tortoise Armor", 2, "Brust · Kette", "32%" },
		{ 6908, "Ghamoo-ra's Bind", 2, "Taille · Stoff", "32%" },
		{ 888, "Naga Battle Gloves", 3, "Hände · Leder", "24%" },
		{ 3078, "Naga Heartpiercer", 3, "Bogen", "26%" },
	}},
	{ key = "kelris_akumai", name = "Twilight Lord Kelris & Aku'mai", info = "Lv 28 Elite · Endboss", items = {
		{ 1155, "Rod of the Sleepwalker", 3, "Stab", "28%" },
		{ 6903, "Gaze Dreamer Pants", 3, "Beine · Stoff", "26%" },
		{ 6910, "Leech Pants", 3, "Beine · Leder", "28%" },
		{ 6911, "Moss Cinch", 3, "Taille · Stoff", "26%" },
		{ 6909, "Strike of the Hydra", 3, "2H Schwert", "26%" },
	}},
})

AddInstance("dungeons", "stockade", "The Stockade (Das Verlies)", "24-32", { "the stockade", "stockade", "das verlies" }, {
	{ key = "bazil_kam", name = "Kam Deepfury, Dextren & Bazil Thredd", info = "Lv 27-29 Elite · Stormwind", items = {
		{ 2280, "Kam's Walking Stick", 2, "Stab", "30%" },
		{ 5756, "Sliverblade", 2, "Dolch", "24%" },
		{ 2941, "Prison Shank", 2, "Dolch", "24%" },
		{ 2942, "Iron Knuckles", 2, "Faustwaffe", "24%" },
	}},
})

AddInstance("dungeons", "gnomeregan", "Gnomeregan", "29-38", { "gnomeregan" }, {
	{ key = "pummeler_electro", name = "Crowd Pummeler 9-60 & Electrocutioner", info = "Lv 32 Elite · Dun Morogh", items = {
		{ 9449, "Manual Crowd Pummeler", 3, "2H Streitkolben (Feral BiS!)", "33%" },
		{ 9448, "Spidertank Oilrag", 3, "Handgelenk · Stoff", "25%" },
		{ 9446, "Electrocutioner Leg", 3, "1H Schwert", "30%" },
		{ 9447, "Electrocutioner Lagnut", 3, "Finger", "28%" },
	}},
	{ key = "thermaplugg", name = "Mekgineer Thermaplugg", info = "Lv 35 Elite · Endboss", items = {
		{ 9458, "Thermaplugg's Central Core", 3, "Schild", "24%" },
		{ 9459, "Thermaplugg's Left Arm", 3, "2H Axt", "25%" },
		{ 9461, "Charged Gear", 3, "Finger", "24%" },
		{ 9492, "Electromagnetic Gigaflux Reactivator", 3, "Kopf · Stoff", "24%" },
		{ 9454, "Acidic Walkers", 3, "Füße · Stoff", "24%" },
	}},
})

AddInstance("dungeons", "rfk", "Razorfen Kraul (Kral der Klingenhauer)", "29-38", { "razorfen kraul", "kral der klingenhauer" }, {
	{ key = "agammagan_charlga", name = "Agathelos, Overlord Ramtusk & Charlga", info = "Lv 33 Elite · Barrens", items = {
		{ 6682, "Death Speaker Mantle", 3, "Schultern · Stoff", "25%" },
		{ 6685, "Death Speaker Scepter", 3, "1H Streitkolben", "25%" },
		{ 6686, "Tusken Helm", 3, "Kopf · Kette", "26%" },
		{ 6687, "Corpsemaker", 3, "2H Axt", "28%" },
		{ 6693, "Agamaggan's Clutch", 3, "Finger", "25%" },
		{ 6694, "Heart of Agamaggan", 3, "Schild", "25%" },
		{ 6688, "Whisperwind Headdress", 3, "Kopf · Leder", "24%" },
		{ 6689, "Wind Spirit Staff", 3, "Stab", "25%" },
	}},
})

AddInstance("dungeons", "sm_gy", "Scarlet Monastery: Graveyard (Kloster: Friedhof)", "26-36", { "scarlet monastery graveyard", "scharlachrotes kloster friedhof" }, {
	{ key = "thalnos", name = "Interrogator Vishas & Bloodmage Thalnos", info = "Lv 34 Elite · Tirisfal", items = {
		{ 7682, "Torturing Poker", 3, "Dolch", "32%" },
		{ 7683, "Bloody Brass Knuckles", 3, "Faustwaffe", "30%" },
		{ 7684, "Bloodmage Mantle", 3, "Schultern · Stoff", "32%" },
		{ 7685, "Orb of the Forgotten Seer", 3, "Nebenhand", "30%" },
		{ 7727, "Watchman Pauldrons", 3, "Schultern · Kette (Rare)", "28%" },
	}},
})

AddInstance("dungeons", "sm_lib", "Scarlet Monastery: Library (Kloster: Bibliothek)", "29-39", { "scarlet monastery library", "scharlachrotes kloster bibliothek" }, {
	{ key = "loksey_doan", name = "Houndmaster Loksey & Arcanist Doan", info = "Lv 37 Elite · Tirisfal", items = {
		{ 7710, "Loksey's Training Stick", 3, "Stab", "28%" },
		{ 7756, "Dog Training Gloves", 3, "Hände · Leder", "28%" },
		{ 7711, "Robe of Doan", 3, "Brust · Stoff", "26%" },
		{ 7712, "Mantle of Doan", 3, "Schultern · Stoff", "26%" },
		{ 7713, "Illusionary Rod", 3, "Stab", "28%" },
		{ 7714, "Hypnotic Blade", 3, "Dolch", "26%" },
		{ 7146, "The Scarlet Key", 2, "Schlüssel (Arm/Cath)", "100%" },
	}},
})

AddInstance("dungeons", "sm_arm", "Scarlet Monastery: Armory (Kloster: Waffenkammer)", "32-42", { "scarlet monastery armory", "scharlachrotes kloster waffenkammer", "scarlet monastery", "das scharlachrote kloster" }, {
	{ key = "herod", name = "Herod", info = "Lv 40 Elite · Endboss", items = {
		{ 7717, "Ravager", 3, "2H Axt (Wirbelwind!)", "26%" },
		{ 7718, "Herod's Shoulder", 3, "Schultern · Kette", "26%" },
		{ 7719, "Raging Berserker's Helm", 3, "Kopf · Kette", "26%" },
		{ 10330, "Scarlet Leggings", 3, "Beine · Kette (Set)", "24%" },
		{ 23192, "Tabard of the Scarlet Crusade", 2, "Wappenrock", "5%" },
	}},
})

AddInstance("dungeons", "sm_cath", "Scarlet Monastery: Cathedral (Kloster: Kathedrale)", "35-45", { "scarlet monastery cathedral", "scharlachrotes kloster kathedrale" }, {
	{ key = "mograine_whitemane", name = "Scarlet Commander Mograine & Whitemane", info = "Lv 42 Elite · Endboss", items = {
		{ 7721, "Hand of Righteousness", 3, "1H Streitkolben", "25%" },
		{ 7722, "Triune Amulet", 3, "Hals", "25%" },
		{ 7723, "Mograine's Might", 3, "2H Streitkolben", "25%" },
		{ 7724, "Gauntlets of Divinity", 3, "Hände · Kette", "25%" },
		{ 7726, "Aegis of the Scarlet Commander", 3, "Schild", "25%" },
		{ 7720, "Whitemane's Chapeau", 3, "Kopf · Stoff", "32%" },
		{ 7725, "Amulet of Truesight", 3, "Hals", "24%" },
	}},
})

AddInstance("dungeons", "rfd", "Razorfen Downs (Hügel der Klingenhauer)", "37-46", { "razorfen downs", "hügel der klingenhauer" }, {
	{ key = "tuten_mordresh", name = "Tuten'kash, Mordresh & Glutton", info = "Lv 40 Elite · Barrens", items = {
		{ 10775, "Carapace of Tuten'kash", 3, "Brust · Platte", "28%" },
		{ 10777, "Arachnid Gloves", 3, "Hände · Leder", "28%" },
		{ 10770, "Mordresh's Lifeless Skull", 3, "Schild", "28%" },
		{ 10771, "Deathmage Sash", 3, "Taille · Stoff", "28%" },
	}},
	{ key = "amnennar", name = "Amnennar the Coldbringer", info = "Lv 41 Elite · Endboss", items = {
		{ 10761, "Coldrage Dagger", 3, "Dolch", "26%" },
		{ 10762, "Robes of the Lich", 3, "Brust · Stoff", "26%" },
		{ 10763, "Icemetal Barbute", 3, "Kopf · Platte", "24%" },
		{ 10764, "Deathchill Armor", 3, "Brust · Kette", "24%" },
		{ 10765, "Bonefingers", 3, "Hände · Leder", "24%" },
	}},
})

AddInstance("dungeons", "uldaman", "Uldaman", "41-51", { "uldaman" }, {
	{ key = "ironaya_galgann", name = "Ironaya, Obsidia & Ancient Stone Keeper", info = "Lv 44 Elite · Badlands", items = {
		{ 9408, "Ironshod Bludgeon", 3, "Stab", "28%" },
		{ 9409, "Ironaya's Bracers", 3, "Handgelenk · Kette", "28%" },
		{ 9411, "Rockshard Pauldrons", 3, "Schultern · Platte", "28%" },
		{ 9406, "Girdle of Golem Strength", 3, "Taille · Platte", "28%" },
	}},
	{ key = "archaedas", name = "Archaedas", info = "Lv 47 Elite · Endboss", items = {
		{ 9413, "The Rockpounder", 3, "2H Streitkolben", "24%" },
		{ 9414, "Oilskin Leggings", 3, "Beine · Leder", "25%" },
		{ 9415, "Grimlok's Tribal Vestments", 3, "Brust · Stoff", "24%" },
		{ 9416, "Grimlok's Charge", 3, "Stangenwaffe", "24%" },
		{ 9418, "Stoneslayer", 3, "2H Schwert", "24%" },
		{ 11118, "Archaedic Stone", 3, "Finger", "26%" },
	}},
})

AddInstance("dungeons", "zf", "Zul'Farrak", "44-54", { "zul'farrak", "zulfarrak" }, {
	{ key = "antusul_zumrah", name = "Antu'sul, Witch Doctor Zum'rah & Gahz'rilla", info = "Lv 48 Elite · Tanaris", items = {
		{ 9639, "The Hand of Antu'sul", 3, "1H Streitkolben", "24%" },
		{ 18082, "Zum'rah's Vexing Cane", 3, "Stab", "26%" },
		{ 18083, "Jumanza Grips", 3, "Hände · Stoff", "26%" },
		{ 9469, "Gahz'rilla Scale Armor", 3, "Brust · Kette", "28%" },
		{ 9467, "Gahz'rilla Fang", 3, "Dolch", "26%" },
	}},
	{ key = "ukorz", name = "Chief Ukorz Sandscalp (Sul'thraze)", info = "Lv 48 Elite · Endboss", items = {
		{ 9479, "Embrace of the Lycan", 3, "Kopf · Leder", "22%" },
		{ 9477, "The Chief's Enforcer", 3, "Stab", "22%" },
		{ 9379, "Sang'thraze the Deflector", 3, "1H Schwert (Teil)", "18%" },
		{ 11086, "Jang'thraze the Protector", 3, "1H Schwert (Teil)", "18%" },
		{ 9372, "Sul'thraze the Lasher", 4, "2H Schwert (Kombiniert!)", "Craft" },
		{ 9476, "Big Bad Pauldrons", 3, "Schultern · Platte", "22%" },
	}},
})

AddInstance("dungeons", "maraudon", "Maraudon", "46-55", { "maraudon" }, {
	{ key = "nox_celebras", name = "Noxxion, Razorlash & Celebras", info = "Lv 48-49 Elite · Desolace", items = {
		{ 17744, "Heart of Noxxion", 3, "Schmuck (Natur-Resi!)", "28%" },
		{ 17745, "Noxious Shooter", 3, "Zauberstab", "28%" },
		{ 17746, "Noxxion's Shackles", 3, "Handgelenk · Platte", "28%" },
		{ 17740, "Soothsayer's Headdress", 3, "Kopf · Leder", "28%" },
		{ 17739, "Grovekeeper's Drape", 3, "Umhang", "28%" },
	}},
	{ key = "theradras", name = "Princess Theradras & Rotgrip", info = "Lv 51 Elite · Endboss", items = {
		{ 17780, "Blade of Eternal Darkness", 4, "Dolch (Epic Farm BiS!)", "1%" },
		{ 17713, "Blackstone Ring", 3, "Finger (Melee Pre-BiS!)", "22%" },
		{ 17707, "Gemshard Heart", 3, "Hals", "22%" },
		{ 17710, "Charstone Dirk", 3, "Dolch", "22%" },
		{ 17711, "Elemental Rockridge Leggings", 3, "Beine · Kette", "22%" },
		{ 17714, "Bracers of the Stone Princess", 3, "Handgelenk · Kette", "22%" },
		{ 17715, "Eye of Theradras", 3, "Kopf · Stoff", "22%" },
		{ 17718, "Gizlock's Hypertech Buckler", 3, "Schild", "22%" },
	}},
})

AddInstance("dungeons", "st", "Sunken Temple (Der Versunkene Tempel)", "50-56", { "the temple of atal'hakkar", "sunken temple", "der versunkene tempel", "tempel von atal'hakkar" }, {
	{ key = "jammalan_hazzas", name = "Jammal'an the Prophet & Avatar of Hakkar", info = "Lv 54 Elite · Swamp of Sorrows", items = {
		{ 10843, "Featherskin Cape", 3, "Umhang", "22%" },
		{ 10844, "Spire of Hakkar", 3, "Stab", "24%" },
		{ 10845, "Warrior's Embrace", 3, "Brust · Platte", "24%" },
		{ 10846, "Bloodshot Greaves", 3, "Füße · Kette", "24%" },
		{ 10842, "Vestments of the Atal'ai Prophet", 3, "Brust · Stoff", "24%" },
		{ 10838, "Might of Hakkar", 3, "1H Streitkolben", "22%" },
	}},
	{ key = "eranikus", name = "Shade of Eranikus", info = "Lv 55 Elite · Endboss", items = {
		{ 10847, "Dragon's Call", 4, "1H Schwert (Epic!)", "2%" },
		{ 10828, "Dire Nail", 3, "Dolch", "22%" },
		{ 10829, "Dragon's Eye", 3, "Hals", "22%" },
		{ 10833, "Horns of Eranikus", 3, "Kopf · Kette", "22%" },
		{ 10835, "Crest of Supremacy", 3, "Schild", "22%" },
		{ 10836, "Rod of Corrosion", 3, "Zauberstab", "22%" },
		{ 10837, "Tooth of Eranikus", 3, "1H Axt", "22%" },
	}},
})

AddInstance("dungeons", "brd", "Blackrock Depths (Schwarzfelstiefen)", "52-60", { "blackrock depths", "schwarzfelstiefen", "brd" }, {
	{ key = "arena_gorosh", name = "Ring of Law (Gorosh the Dervish)", info = "Lv 56 Elite · Arena", items = {
		{ 11726, "Savage Gladiator Chain", 4, "Brust · Kette (Warri BiS!)", "8%" },
		{ 22271, "Leggings of Frenzied Magic", 3, "Beine · Stoff", "22%" },
		{ 22257, "Bloodclot Band", 3, "Finger", "22%" },
		{ 11679, "Rubicund Armguards", 3, "Handgelenk · Platte", "22%" },
	}},
	{ key = "angerforge_golem", name = "General Angerforge & Golem Lord Argelmach", info = "Lv 57 Elite · Upper City", items = {
		{ 11815, "Hand of Justice", 3, "Schmuck (Melee BiS!)", "4%" },
		{ 11810, "Force of Will", 3, "Schmuck (Tank)", "18%" },
		{ 11816, "Angerforge's Battle Axe", 3, "2H Axt", "22%" },
		{ 11817, "Lord General's Sword", 3, "1H Schwert", "22%" },
		{ 11820, "Royal Decorated Armor", 3, "Brust · Kette", "22%" },
		{ 11821, "Warstrife Leggings", 3, "Beine · Leder", "22%" },
		{ 11822, "Omnicast Boots", 3, "Füße · Stoff (Pre-BiS)", "22%" },
		{ 11819, "Second Wind", 3, "Schmuck (Healer Pre-BiS)", "22%" },
	}},
	{ key = "flamelash_seven", name = "Ambassador Flamelash & The Seven", info = "Lv 57 Elite · Molten Span", items = {
		{ 11808, "Circle of Flame", 4, "Kopf · Stoff (Feuer!)", "14%" },
		{ 11809, "Flame Wrath", 3, "Stangenwaffe", "22%" },
		{ 11832, "Burst of Knowledge", 3, "Schmuck (Caster)", "20%" },
		{ 11929, "Haunting Specter Leggings", 3, "Beine · Stoff", "18%" },
		{ 11926, "Deathdealer Breastplate", 3, "Brust · Platte", "18%" },
		{ 11920, "Wraith Scythe", 3, "1H Axt", "18%" },
		{ 11922, "Blood-etched Blade", 3, "Dolch", "18%" },
	}},
	{ key = "emperor", name = "Emperor Dagran Thaurissan", info = "Lv 59 Elite · Endboss", items = {
		{ 11684, "Ironfoe", 4, "1H Streitkolben (Epic!)", "2%" },
		{ 11815, "Hand of Justice", 3, "Schmuck (BRD · Imperator)", "18%" },
		{ 11924, "Robes of the Royal Crown", 3, "Brust · Stoff", "18%" },
		{ 11930, "The Emperor's New Cape", 3, "Umhang (Tank Pre-BiS)", "18%" },
		{ 11931, "Dreadforge Retaliator", 3, "2H Axt", "18%" },
		{ 11932, "Guiding Stave of Wisdom", 3, "Stab (Healer Pre-BiS)", "18%" },
		{ 11933, "Imperial Jewel", 3, "Hals (Melee Pre-BiS)", "18%" },
		{ 11934, "Emperor's Seal", 3, "Finger", "18%" },
	}},
})

AddInstance("dungeons", "lbrs", "Lower Blackrock Spire (Untere Schwarzfelsspitze)", "55-60", { "lower blackrock spire", "untere schwarzfelsspitze", "lbrs" }, {
	{ key = "omokk_voone", name = "Highlord Omokk, Shadow Hunter Vosh'gajin & Voone", info = "Lv 58-59 Elite", items = {
		{ 16670, "Boots of the Elements", 3, "Füße · Kette (T0)", "14%" },
		{ 15858, "Freewind Gust", 3, "Schultern · Stoff", "18%" },
		{ 13166, "Slamshot Shoulders", 3, "Schultern · Kette", "22%" },
		{ 13258, "Slaghide Gauntlets", 3, "Hände · Leder", "20%" },
		{ 13179, "Brazecore Armguards", 3, "Handgelenk · Stoff", "20%" },
		{ 13177, "Talisman of Evasion", 3, "Hals", "20%" },
		{ 12651, "Blackcrow", 3, "Armbrust (Pre-BiS!)", "20%" },
		{ 13255, "Trueaim Gauntlets", 3, "Hände · Kette", "18%" },
	}},
	{ key = "wyrmthalak", name = "Overlord Wyrmthalak & Mother Smolderweb", info = "Lv 60 Elite · Endboss", items = {
		{ 13143, "Mark of the Dragon Lord", 4, "Finger (Epic!)", "4%" },
		{ 13161, "Trindlehaven Staff", 3, "Stab", "18%" },
		{ 13162, "Reiver Claws", 3, "Hände · Platte", "18%" },
		{ 13163, "Relentless Scythe", 3, "Stangenwaffe", "18%" },
		{ 13164, "Heart of the Scale", 3, "Schmuck", "18%" },
		{ 13165, "Bluemaple Robes", 3, "Brust · Stoff", "18%" },
		{ 13183, "Venomspitter", 3, "1H Streitkolben", "18%" },
		{ 16715, "Wildheart Boots", 3, "Füße · Leder (T0)", "14%" },
	}},
})

AddInstance("dungeons", "ubrs", "Upper Blackrock Spire (Obere Schwarzfelsspitze)", "55-60", { "upper blackrock spire", "obere schwarzfelsspitze", "ubrs", "blackrock spire", "schwarzfelsspitze" }, {
	{ key = "jed_rend", name = "Jed Runewatcher & Warchief Rend Blackhand", info = "Lv 60 Elite · Arena", items = {
		{ 12930, "Briarwood Reed", 3, "Schmuck (Caster Pre-BiS!)", "30%" },
		{ 12590, "Felstriker", 4, "Dolch (Epic!)", "3%" },
		{ 12940, "Dal'Rend's Sacred Charge", 3, "1H Schwert (Set BiS!)", "10%" },
		{ 12939, "Dal'Rend's Tribal Guardian", 3, "1H Schwert (Set BiS!)", "10%" },
		{ 12936, "Battleborn Armbraces", 3, "Handgelenk · Platte", "18%" },
		{ 12935, "Warmaster Legguards", 3, "Beine · Platte", "18%" },
		{ 12587, "Eye of Rend", 3, "Kopf · Leder (Pre-BiS!)", "18%" },
		{ 12588, "Bonespike Shoulder", 3, "Schultern · Kette", "18%" },
		{ 12927, "Truestrike Shoulders", 3, "Schultern · Leder (Pre-BiS!)", "16%" },
	}},
	{ key = "beast_drakkisath", name = "The Beast & General Drakkisath", info = "Lv 62 Elite · Endboss", items = {
		{ 12731, "Pristine Hide of the Beast", 4, "Quest-Item (Epic!)", "4%" },
		{ 12592, "Blackblade of Shahram", 4, "2H Schwert (Epic!)", "3%" },
		{ 13141, "Tooth of Gnarr", 3, "Hals", "16%" },
		{ 12602, "Draconian Deflector", 3, "Schild (Tank Pre-BiS!)", "18%" },
		{ 12603, "Nightbrace Tunic", 3, "Brust · Leder", "16%" },
		{ 12609, "Polychromatic Visionwrap", 3, "Brust · Stoff", "16%" },
		{ 13090, "Cauterizing Band", 3, "Finger", "14%" },
		{ 16690, "Devout Robe", 3, "Brust · Stoff (T0)", "10%" },
		{ 16700, "Dreadmist Robe", 3, "Brust · Stoff (T0)", "10%" },
		{ 16730, "Breastplate of Valor", 3, "Brust · Platte (T0)", "10%" },
		{ 16721, "Shadowcraft Tunic", 3, "Brust · Leder (T0)", "10%" },
		{ 16688, "Magister's Robes", 3, "Brust · Stoff (T0)", "10%" },
	}},
})

AddInstance("dungeons", "dm_east", "Dire Maul: East (Düsterbruch: Ost)", "55-60", { "dire maul east", "düsterbruch ost", "dire maul", "düsterbruch" }, {
	{ key = "hydro_zevrim", name = "Hydrospawn, Zevrim Thornhoof & Lethtendris", info = "Lv 57-58 Elite · Feralas", items = {
		{ 18317, "Tempest Talisman", 3, "Hals", "22%" },
		{ 18308, "Clever Hat", 3, "Kopf · Stoff", "22%" },
		{ 18312, "Energized Chestplate", 3, "Brust · Platte", "22%" },
		{ 18313, "Helm of Awareness", 3, "Kopf · Kette", "22%" },
		{ 18319, "Fervent Helm", 3, "Kopf · Leder", "22%" },
	}},
	{ key = "alzzin", name = "Alzzin the Wildshaper", info = "Lv 58 Elite · Endboss", items = {
		{ 18323, "Satyr's Bow", 3, "Bogen (Melee Hit!)", "20%" },
		{ 18324, "Waveslicer", 3, "2H Axt", "20%" },
		{ 18325, "Felhide Cap", 3, "Kopf · Leder", "20%" },
		{ 18326, "Razor Gauntlets", 3, "Hände · Platte", "20%" },
		{ 18327, "Whipvine Cord", 3, "Taille · Stoff (Healer BiS)", "20%" },
		{ 18328, "Shadewood Cloak", 3, "Umhang", "20%" },
		{ 18309, "Gloves of Restoration", 3, "Hände · Leder (Healer BiS)", "20%" },
	}},
})

AddInstance("dungeons", "dm_west", "Dire Maul: West (Düsterbruch: West)", "57-60", { "dire maul west", "düsterbruch west" }, {
	{ key = "immolthar_tortheldrin", name = "Tendris, Immol'thar & Prince Tortheldrin", info = "Lv 60 Elite · Endboss", items = {
		{ 18397, "Elder Magus Pendant", 3, "Hals", "20%" },
		{ 18398, "Tidecrest", 3, "Finger", "20%" },
		{ 18389, "Cloak of the Cosmos", 3, "Umhang (Caster)", "20%" },
		{ 18390, "Tanglemoss Leggings", 3, "Beine · Leder", "20%" },
		{ 18384, "Bile-etched Spaulders", 3, "Schultern · Platte", "20%" },
		{ 18385, "Robe of Everlasting Night", 3, "Brust · Stoff (Caster BiS)", "20%" },
		{ 18386, "Padre's Trousers", 3, "Beine · Stoff (Healer BiS)", "20%" },
		{ 18372, "Blade of the New Moon", 3, "Dolch", "20%" },
		{ 18370, "Vigilance Charm", 3, "Schmuck (Tank)", "20%" },
	}},
})

AddInstance("dungeons", "dm_north", "Dire Maul: North / Tribute (Düsterbruch: Nord)", "58-60", { "dire maul north", "düsterbruch nord" }, {
	{ key = "gordok", name = "King Gordok & Gordok Tribute Chest", info = "Lv 60 Elite · Tribute Run", items = {
		{ 18500, "Tarnished Elven Ring", 3, "Finger (Melee/Hunter BiS!)", "22%" },
		{ 18495, "Redoubt Cloak", 3, "Umhang (Tank)", "20%" },
		{ 18520, "Barbarous Blade", 3, "2H Schwert (Hunter/Warri)", "20%" },
		{ 18521, "Grimy Metal Boots", 3, "Füße · Platte", "20%" },
		{ 18522, "Band of the Ogre King", 3, "Finger", "20%" },
		{ 18523, "Brightly Glowing Stone", 3, "Nebenhand (Healer BiS)", "20%" },
		{ 18524, "Leggings of Destruction", 3, "Beine · Kette", "20%" },
		{ 18525, "Bracers of Prosperity", 3, "Handgelenk · Leder (Healer)", "20%" },
		{ 18526, "Crown of the Ogre King", 3, "Kopf · Kette", "20%" },
		{ 18527, "Harmonious Gauntlets", 3, "Hände · Platte (Healer)", "20%" },
		{ 18534, "Rod of the Ogre Magi", 3, "Stab (Caster Pre-BiS!)", "20%" },
		{ 18537, "Counterattack Lodestone", 3, "Schmuck", "20%" },
		{ 18538, "Treant's Bane", 4, "2H Axt (Epic!)", "4%" },
	}},
})

AddInstance("dungeons", "stratholme", "Stratholme (Live & Undead)", "58-60", { "stratholme" }, {
	{ key = "live_balnazzar", name = "Cannon Master Willey & Balnazzar (Live)", info = "Lv 60 Elite · Scarlet Side", items = {
		{ 13380, "Willey's Portable Howitzer", 3, "Schusswaffe", "20%" },
		{ 13382, "Cannonball Runner", 3, "Schmuck", "18%" },
		{ 13348, "Demonshear", 3, "2H Schwert", "16%" },
		{ 13353, "Book of the Dead", 4, "Nebenhand (Epic!)", "4%" },
		{ 13358, "Wyrmtongue Shoulders", 3, "Schultern · Platte", "16%" },
		{ 13359, "Crown of Tyranny", 3, "Kopf · Kette", "16%" },
		{ 13360, "Gift of the Elven Magi", 3, "1H Schwert", "16%" },
		{ 13369, "Fire Striders", 3, "Füße · Stoff", "16%" },
		{ 18723, "Animated Chain Necklace", 3, "Hals (Healer Pre-BiS!)", "18%" },
	}},
	{ key = "ud_ramstein_baron", name = "Ramstein, Magistrate & Baron Rivendare (Undead)", info = "Lv 60 Elite · Endboss", items = {
		{ 13335, "Deathcharger's Reins", 4, "Reittier (Mount!)", "0.8%" },
		{ 13505, "Runeblade of Baron Rivendare", 4, "2H Schwert (Epic!)", "1.5%" },
		{ 13340, "Cape of the Black Baron", 3, "Umhang (Melee Pre-BiS!)", "16%" },
		{ 13344, "Dracorian Gauntlets", 3, "Hände · Kette", "16%" },
		{ 13345, "Seal of Rivendare", 3, "Finger (Healer)", "16%" },
		{ 13346, "Robes of the Exalted", 3, "Brust · Stoff (Healer BiS!)", "16%" },
		{ 13374, "Soulstealer Mantle", 3, "Schultern · Stoff", "16%" },
		{ 13375, "Crest of Retribution", 3, "Schild", "16%" },
		{ 13378, "Songbird Blouse", 3, "Brust · Stoff", "16%" },
		{ 13385, "Tome of Knowledge", 3, "Nebenhand", "16%" },
		{ 13515, "Ramstein's Lightning Bolts", 3, "Schmuck", "18%" },
		{ 16732, "Legplates of Valor", 3, "Beine · Platte (T0)", "10%" },
		{ 16709, "Shadowcraft Pants", 3, "Beine · Leder (T0)", "10%" },
	}},
})

AddInstance("dungeons", "scholomance", "Scholomance", "58-60", { "scholomance" }, {
	{ key = "rattlegore_ras", name = "Rattlegore, Ras Frostwhisper & Jandice Barov", info = "Lv 59-60 Elite", items = {
		{ 14536, "Bonebrace Hauberk", 3, "Brust · Platte", "18%" },
		{ 14616, "Bloodmail Boots", 3, "Füße · Kette (Set)", "18%" },
		{ 14522, "Maelstrom Leggings", 3, "Beine · Kette", "18%" },
		{ 13952, "Iceblade Hacker", 3, "1H Axt", "18%" },
		{ 13954, "Verdant Footpads", 3, "Füße · Leder (Healer)", "18%" },
		{ 13956, "Clutch of Andros", 3, "Taille · Stoff", "18%" },
		{ 13960, "Heart of the Fiend", 3, "Hals", "18%" },
		{ 14502, "Frostbite Girdle", 3, "Taille · Platte", "18%" },
		{ 18681, "Burial Shawl", 3, "Schultern · Stoff (Caster BiS)", "18%" },
	}},
	{ key = "gandling", name = "Darkmaster Gandling", info = "Lv 61 Elite · Endboss", items = {
		{ 13937, "Headmaster's Charge", 4, "Stab (Epic!)", "2%" },
		{ 13953, "Silent Fang", 3, "1H Schwert", "16%" },
		{ 13955, "Stoneform Shoulders", 3, "Schultern · Platte", "16%" },
		{ 13957, "Gargoyle Slashers", 3, "Hände · Leder", "16%" },
		{ 13964, "Witchblade", 3, "Dolch (Caster Pre-BiS!)", "16%" },
		{ 13982, "Warblade of Caer Darrow", 3, "2H Schwert", "16%" },
		{ 13984, "Darrowspike", 3, "1H Streitkolben", "16%" },
		{ 13986, "Crown of Caer Darrow", 3, "Kopf · Kette", "16%" },
		{ 16686, "Magister's Crown", 3, "Kopf · Stoff (T0)", "10%" },
		{ 16693, "Devout Crown", 3, "Kopf · Stoff (T0)", "10%" },
		{ 16731, "Helm of Valor", 3, "Kopf · Platte (T0)", "10%" },
		{ 16707, "Shadowcraft Cap", 3, "Kopf · Leder (T0)", "10%" },
	}},
})

-- ============================================================================
-- 2. RAIDS (MC, Onyxia, BWL, ZG, AQ20, AQ40, Naxxramas)
-- ============================================================================
AddModule("raids", "Raids", "Interface\\Icons\\INV_Helmet_06", "Alle klassischen Raid-Instanzen (MC, Onyxia, BWL, ZG, AQ20, AQ40, Naxxramas)")

AddInstance("raids", "mc", "Molten Core (Geschmolzener Kern)", "60 · 40-Man", { "molten core", "geschmolzener kern" }, {
	{ key = "lucifron_magmadar", name = "Lucifron & Magmadar", info = "Boss 1-2 · T1 Beine/Stiefel", items = {
		{ 18861, "Flamewaker Legplates", 4, "Beine · Platte", "16%" },
		{ 17077, "Crimson Shocker", 4, "Zauberstab", "16%" },
		{ 18870, "Helm of the Lifegiver", 4, "Kopf · Platte", "14%" },
		{ 17109, "Choker of Enlightenment", 4, "Hals (Caster)", "16%" },
		{ 17073, "Earthshaker", 4, "2H Streitkolben", "14%" },
		{ 17069, "Striker's Mark", 4, "Bogen (Melee/Hunter BiS!)", "14%" },
		{ 18823, "Aged Core Leather Gloves", 4, "Hände · Leder (Dagger BiS!)", "12%" },
		{ 18822, "Obsidian Edged Blade", 4, "2H Schwert (Warri!)", "12%" },
		{ 18820, "Talisman of Ephemeral Power", 4, "Schmuck (Caster BiS!)", "12%" },
		{ 18821, "Quick Strike Ring", 4, "Finger (Melee BiS!)", "12%" },
	}},
	{ key = "gehennas_garr", name = "Gehennas, Garr & Baron Geddon", info = "Boss 3-5 · Bindings!", items = {
		{ 18563, "Bindings of the Windseeker (Left)", 5, "Legendär · Quest (Garr)", "4%" },
		{ 18564, "Bindings of the Windseeker (Right)", 5, "Legendär · Quest (Geddon)", "4%" },
		{ 17071, "Gutgore Ripper", 4, "Dolch", "14%" },
		{ 17066, "Drillborer Disk", 4, "Schild (Tank!)", "14%" },
		{ 17110, "Seal of the Archmagus", 4, "Finger", "14%" },
		{ 18832, "Brutality Blade", 4, "1H Schwert (Melee BiS!)", "14%" },
		{ 19145, "Robe of Volatile Power", 4, "Brust · Stoff (Caster BiS!)", "12%" },
		{ 19147, "Ring of Spell Power", 4, "Finger (Caster BiS!)", "12%" },
		{ 19137, "Onslaught Girdle", 4, "Taille · Platte", "12%" },
	}},
	{ key = "shazzrah_golemagg", name = "Shazzrah, Sulfuron & Golemagg", info = "Boss 6-8", items = {
		{ 17103, "Azuresong Mageblade", 4, "1H Schwert (Caster BiS!)", "14%" },
		{ 18842, "Staff of Dominance", 4, "Stab (Caster BiS!)", "14%" },
		{ 17072, "Blastershot Launcher", 4, "Schusswaffe", "14%" },
		{ 17074, "Shadowstrike", 4, "Stangenwaffe", "16%" },
		{ 19143, "Flameguard Gauntlets", 4, "Hände · Platte (Fury BiS!)", "12%" },
		{ 19146, "Wristguards of Stability", 4, "Handgelenk · Platte (Fury BiS!)", "12%" },
		{ 19140, "Cauterizing Band", 4, "Finger (Healer BiS!)", "12%" },
		{ 18875, "Salamander Scale Pants", 4, "Beine · Leder (Healer BiS!)", "14%" },
	}},
	{ key = "majordomo", name = "Majordomo Executus (Cache)", info = "Boss 9 · Truhe", items = {
		{ 18703, "Ancient Petrified Leaf", 4, "Hunter Epic Quest", "50%", "HUNTER" },
		{ 18646, "The Eye of Divinity", 4, "Priest Benediction Quest", "50%", "PRIEST" },
		{ 18805, "Core Hound Tooth", 4, "Dolch (Rogue BiS!)", "16%" },
		{ 18810, "Wild Growth Spaulders", 4, "Schultern · Leder (Healer BiS!)", "16%" },
		{ 18808, "Gloves of the Hypnotic Flame", 4, "Hände · Stoff", "16%" },
		{ 18811, "Fireproof Cloak", 4, "Umhang", "16%" },
		{ 18812, "Wristguards of True Flight", 4, "Handgelenk · Kette (Hit!)", "16%" },
		{ 19139, "Fireguard Shoulders", 4, "Schultern · Platte", "16%" },
	}},
	{ key = "ragnaros", name = "Ragnaros", info = "Boss 10 · Endboss · T2 Beine", items = {
		{ 17204, "Eye of Sulfuras", 5, "Legendär · Sulfuras-Hand", "4%" },
		{ 18814, "Choker of the Fire Lord", 4, "Hals (Caster BiS!)", "15%" },
		{ 18815, "Essence of the Pure Flame", 4, "Schmuck", "15%" },
		{ 18816, "Perdition's Blade", 4, "Dolch (Rogue BiS!)", "15%" },
		{ 18817, "Crown of Destruction", 4, "Kopf · Kette (Melee/Hunter!)", "15%" },
		{ 17104, "Spinal Reaper", 4, "2H Axt (PvP/2H BiS!)", "15%" },
		{ 17076, "Bonereaver's Edge", 4, "2H Schwert (Warri BiS!)", "15%" },
		{ 19137, "Onslaught Girdle", 4, "Taille · Platte (Fury BiS!)", "15%" },
		{ 17106, "Malistar's Defender", 4, "Schild (Shaman/Pala)", "15%" },
		{ 19136, "Mana Igniting Cord", 4, "Taille · Stoff (Caster BiS!)", "15%" },
		{ 17102, "Cloak of the Shrouded Mists", 4, "Umhang (Melee/Hunter)", "15%" },
		{ 17107, "Dragon's Blood Cape", 4, "Umhang (Tank)", "15%" },
		{ 19138, "Band of Sulfuras", 4, "Finger", "15%" },
	}},
})

AddInstance("raids", "onyxia", "Onyxia's Lair (Onyxias Hort)", "60 · 40-Man", { "onyxia's lair", "onyxias hort" }, {
	{ key = "onyxia_boss", name = "Onyxia", info = "T2 Helme · Kopf von Onyxia", items = {
		{ 18422, "Head of Onyxia (Horde)", 4, "Quest (Onyxia Tooth Pendant)", "100%" },
		{ 18423, "Head of Onyxia (Alliance)", 4, "Quest (Onyxia Tooth Pendant)", "100%" },
		{ 17075, "Vis'kag the Bloodletter", 4, "1H Schwert (Melee BiS!)", "10%" },
		{ 17068, "Deathbringer", 4, "1H Axt (Orc Fury BiS!)", "10%" },
		{ 18813, "Ring of Binding", 4, "Finger", "14%" },
		{ 17064, "Shard of the Scale", 4, "Schmuck (Healer)", "14%" },
		{ 17078, "Sapphiron Drape", 4, "Umhang (Caster)", "16%" },
		{ 17067, "Ancient Cornerstone Grimoire", 4, "Nebenhand", "14%" },
		{ 17966, "Onyxia Hide Backpack", 4, "18-Platz Tasche", "100%" },
		{ 16914, "Netherwind Crown", 4, "Kopf · T2 Mage", "12%", "MAGE" },
		{ 16921, "Halo of Transcendence", 4, "Kopf · T2 Priest", "12%", "PRIEST" },
		{ 16929, "Nemesis Skullcap", 4, "Kopf · T2 Warlock", "12%", "WARLOCK" },
		{ 16908, "Bloodfang Hood", 4, "Kopf · T2 Rogue", "12%", "ROGUE" },
		{ 16900, "Stormrage Cover", 4, "Kopf · T2 Druid", "12%", "DRUID" },
		{ 16939, "Dragonstalker's Helm", 4, "Kopf · T2 Hunter", "12%", "HUNTER" },
		{ 16947, "Helmet of Ten Storms", 4, "Kopf · T2 Shaman", "12%", "SHAMAN" },
		{ 16955, "Judgement Crown", 4, "Kopf · T2 Paladin", "12%", "PALADIN" },
		{ 16963, "Helm of Wrath", 4, "Kopf · T2 Warrior", "12%", "WARRIOR" },
	}},
})

AddInstance("raids", "bwl", "Blackwing Lair (Pechschwingenhort)", "60 · 40-Man", { "blackwing lair", "pechschwingenhort", "bwl" }, {
	{ key = "razorgore_vael", name = "Razorgore & Vaelastrasz", info = "Boss 1-2 · T2 Armschienen/Gürtel", items = {
		{ 19334, "The Untamed Blade", 4, "2H Schwert", "15%" },
		{ 19335, "Spineshatter", 4, "1H Streitkolben", "15%" },
		{ 19336, "Arcane Infused Gem", 4, "Schmuck (Hunter)", "15%", "HUNTER" },
		{ 19337, "The Black Book", 4, "Schmuck (Warlock)", "15%", "WARLOCK" },
		{ 19346, "Dragonfang Blade", 4, "Dolch (Rogue BiS!)", "15%" },
		{ 19348, "Red Dragonscale Protector", 4, "Schild (Healer)", "15%" },
		{ 19371, "Pendant of the Fallen Dragon", 4, "Hals (Healer)", "15%" },
		{ 19372, "Helm of Endless Rage", 4, "Kopf · Platte (Fury BiS!)", "15%" },
	}},
	{ key = "broodlord_drakes", name = "Broodlord Lashlayer & 3 Drakes", info = "Boss 3-6 · T2 Stiefel/Hände/Schultern", items = {
		{ 19341, "Lifegiving Gem", 4, "Schmuck (Tank BiS!)", "15%" },
		{ 19342, "Venomous Totem", 4, "Schmuck (Rogue)", "15%", "ROGUE" },
		{ 19351, "Maladath, Runed Blade of the Black Flight", 4, "1H Schwert (Sword Skill!)", "14%" },
		{ 19374, "Bracers of Arcane Accuracy", 4, "Handgelenk · Stoff (Caster BiS!)", "15%" },
		{ 19373, "Black Brood Pauldrons", 4, "Schultern · Kette", "15%" },
		{ 19345, "Aegis of Preservation", 4, "Schmuck (Priest)", "15%", "PRIEST" },
		{ 19406, "Drake Fang Talisman", 4, "Schmuck (Melee BiS!!)", "14%" },
		{ 19395, "Rejuvenating Gem", 4, "Schmuck (Healer BiS!!)", "14%" },
		{ 19397, "Ring of Blackrock", 4, "Finger (Caster)", "14%" },
		{ 19405, "Malfurion's Blessed Bulwark", 4, "Brust · Leder (Feral/Fury)", "14%" },
		{ 19343, "Scrolls of Blinding Light", 4, "Schmuck (Paladin)", "14%", "PALADIN" },
		{ 19344, "Natural Alignment Crystal", 4, "Schmuck (Shaman)", "14%", "SHAMAN" },
	}},
	{ key = "chromaggus", name = "Chromaggus", info = "Boss 7 · T2 Schultern", items = {
		{ 19352, "Chromatically Tempered Sword", 4, "1H Schwert (Melee BiS!)", "14%" },
		{ 19361, "Ashjre'thul, Crossbow of Smiting", 4, "Armbrust (Hunter BiS!)", "14%" },
		{ 19347, "Claw of Chromaggus", 4, "Dolch (Caster BiS!)", "14%" },
		{ 19349, "Elementium Reinforced Bulwark", 4, "Schild (Tank BiS!)", "14%" },
		{ 19385, "Empowered Leggings", 4, "Beine · Stoff (Healer BiS!)", "14%" },
		{ 19386, "Elementium Threaded Cloak", 4, "Umhang (Tank)", "14%" },
		{ 19387, "Chromatic Boots", 4, "Füße · Platte (Fury BiS!)", "14%" },
		{ 19388, "Angelista's Grasp", 4, "Taille · Stoff (Hit!)", "14%" },
		{ 19391, "Shimmering Geta", 4, "Füße · Stoff (Healer)", "14%" },
	}},
	{ key = "nefarian", name = "Nefarian", info = "Boss 8 · Endboss · T2 Brust", items = {
		{ 19002, "Head of Nefarian (Horde)", 4, "Quest (Master Dragonslayer Ring)", "100%" },
		{ 19003, "Head of Nefarian (Alliance)", 4, "Quest (Master Dragonslayer Ring)", "100%" },
		{ 19363, "Crul'shorukh, Edge of Chaos", 4, "1H Axt (Orc Fury BiS!)", "14%" },
		{ 19364, "Ashkandi, Greatsword of the Brotherhood", 4, "2H Schwert (Iconic!)", "14%" },
		{ 19356, "Staff of the Shadow Flame", 4, "Stab (Caster BiS!)", "14%" },
		{ 19360, "Lok'amir il Romathis", 4, "1H Streitkolben (Healer BiS!)", "14%" },
		{ 19379, "Neltharion's Tear", 4, "Schmuck (Caster BiS!!)", "14%" },
		{ 19377, "Prestor's Talisman of Connivery", 4, "Hals (Melee/Hunter BiS!)", "14%" },
		{ 19378, "Cloak of the Brood Lord", 4, "Umhang (Caster BiS!)", "14%" },
		{ 19376, "Archimtiros' Ring of Reckoning", 4, "Finger (Tank)", "14%" },
		{ 19375, "Mish'undare, Circlet of the Mind Flayer", 4, "Kopf · Stoff (Caster BiS!)", "14%" },
		{ 19380, "Therazane's Link", 4, "Taille · Kette", "14%" },
		{ 19381, "Boots of the Shadow Flame", 4, "Füße · Leder (Rogue/Feral BiS!)", "14%" },
		{ 19382, "Pure Elementium Band", 4, "Finger (Healer BiS!)", "14%" },
	}},
})

AddInstance("raids", "zg", "Zul'Gurub", "60 · 20-Man", { "zul'gurub", "zulgurub" }, {
	{ key = "zg_priests", name = "High Priests (Jeklik, Venoxis, Mar'li, Thekal, Arlokk)", info = "Tiger & Raptor Mounts!", items = {
		{ 19902, "Swift Zulian Tiger", 4, "Reittier (Thekal Mount!)", "0.7%" },
		{ 19872, "Swift Razzashi Raptor", 4, "Reittier (Mandokir Mount!)", "0.7%" },
		{ 19910, "Arlokk's Grasp", 4, "Faustwaffe (Set)", "12%" },
		{ 19896, "Thekal's Grasp", 4, "Faustwaffe (Set)", "12%" },
		{ 19903, "Fang of Venoxis", 4, "Dolch (Healer)", "14%" },
		{ 19904, "Runed Bloodstained Hauberk", 4, "Brust · Platte", "14%" },
		{ 19920, "Primalist's Band", 4, "Finger (Healer)", "14%" },
		{ 19918, "Jeklik's Crusher", 4, "2H Streitkolben", "14%" },
		{ 19927, "Mar'li's Touch", 4, "Zauberstab", "14%" },
		{ 19909, "Will of Arlokk", 4, "Stab", "14%" },
	}},
	{ key = "zg_mandokir_jindo", name = "Bloodlord Mandokir, Gahz'ranka & Jin'do", info = "Zul'Gurub Bosses", items = {
		{ 19867, "Bloodlord's Defender", 4, "1H Schwert (Tank)", "14%" },
		{ 19866, "Warblade of the Hakkari (OH)", 4, "1H Schwert (Set)", "14%" },
		{ 19874, "Halberd of Smiting", 4, "Stangenwaffe", "14%" },
		{ 19891, "Jin'do's Bag of Whammies", 4, "Nebenhand (Caster Hit!)", "14%" },
		{ 19890, "Jin'do's Hexxer", 4, "1H Streitkolben (Healer)", "14%" },
		{ 19885, "Jin'do's Evil Eye", 4, "Hals (Healer BiS!)", "14%" },
		{ 19884, "Jin'do's Judgement", 4, "Stab (Caster Hit!)", "14%" },
		{ 19949, "Zandalarian Hero Medallion", 4, "Schmuck (Quest)", "Quest" },
	}},
	{ key = "hakkar", name = "Hakkar the Soulflayer", info = "Endboss · Herz von Hakkar", items = {
		{ 19802, "Heart of Hakkar", 4, "Quest (Zandalarian Hero Charm)", "100%" },
		{ 19865, "Warblade of the Hakkari (MH)", 4, "1H Schwert (Set)", "14%" },
		{ 19852, "Ancient Hakkari Manslayer", 4, "1H Axt", "14%" },
		{ 19853, "Gurubashi Dwarf Destroyer", 4, "Schusswaffe", "14%" },
		{ 19854, "Zin'rokh, Destroyer of Worlds", 4, "2H Schwert", "14%" },
		{ 19856, "The Eye of Hakkar", 4, "Hals (Melee/Hunter)", "14%" },
		{ 19857, "Cloak of Consumption", 4, "Umhang (Caster Hit!)", "14%" },
		{ 19859, "Fang of the Faceless", 4, "Dolch (Rogue/Hunter)", "14%" },
		{ 19861, "Touch of Chaos", 4, "Zauberstab", "14%" },
		{ 19862, "Aegis of the Blood God", 4, "Schild (Tank)", "14%" },
		{ 19864, "Bloodcaller", 4, "1H Schwert (Caster)", "14%" },
	}},
})

AddInstance("raids", "aq20", "Ruins of Ahn'Qiraj (AQ20)", "60 · 20-Man", { "ruins of ahn'qiraj", "ruinen von ahn'qiraj", "aq20" }, {
	{ key = "aq20_early", name = "Kurinnaxx, Rajaxx, Moam, Buru & Ayamiss", info = "Boss 1-5 · Skill-Bücher", items = {
		{ 21499, "Vestments of the Shifting Sands", 4, "Brust · Stoff (Caster)", "14%" },
		{ 21498, "Qiraji Sacrificial Dagger", 4, "Dolch", "14%" },
		{ 21472, "Dustwind Turban", 4, "Kopf · Stoff", "14%" },
		{ 21471, "Talon of Furious Concentration", 4, "Nebenhand (Caster)", "14%" },
		{ 21473, "Eye of Moam", 4, "Schmuck (Caster)", "14%" },
		{ 21485, "Buru's Skull Fragment", 4, "Schild", "14%" },
		{ 21479, "Gauntlets of the Immovable", 4, "Hände · Platte", "14%" },
		{ 21466, "Stinger of Ayamiss", 4, "1H Streitkolben", "14%" },
	}},
	{ key = "ossirian", name = "Ossirian the Unscarred", info = "Boss 6 · Endboss", items = {
		{ 21220, "Head of Ossirian the Unscarred", 4, "Quest (Amulet / Ring)", "100%" },
		{ 21452, "Staff of the Ruins", 4, "Stab (Caster BiS!)", "14%" },
		{ 21453, "Mantle of the Horusath", 4, "Schultern · Platte", "14%" },
		{ 21454, "Runic Stone Shoulders", 4, "Schultern · Kette", "14%" },
		{ 21455, "Southwind Helm", 4, "Kopf · Leder", "14%" },
		{ 21456, "Sandstorm Cloak", 4, "Umhang (Tank)", "14%" },
		{ 21457, "Bracers of Brutality", 4, "Handgelenk · Platte (Fury)", "14%" },
		{ 21458, "Gauntlets of New Life", 4, "Hände · Leder (Healer)", "14%" },
		{ 21459, "Crossbow of Imminent Doom", 4, "Armbrust (Melee Hit!)", "14%" },
		{ 21460, "Helm of Domination", 4, "Kopf · Platte", "14%" },
		{ 21464, "Shackles of the Unscarred", 4, "Handgelenk · Stoff", "14%" },
	}},
})

AddInstance("raids", "aq40", "Temple of Ahn'Qiraj (AQ40)", "60 · 40-Man", { "ahn'qiraj", "temple of ahn'qiraj", "tempel von ahn'qiraj", "aq40" }, {
	{ key = "skeram_fankriss", name = "Skeram, Bug Trio, Sartura & Fankriss", info = "Boss 1-4", items = {
		{ 21701, "Cloak of Concentrated Hatred", 4, "Umhang (Melee Hit!)", "14%" },
		{ 21702, "Amulet of Foul Warding", 4, "Hals (Natur-Resi)", "14%" },
		{ 21703, "Hammer of Ji'zhi", 4, "2H Streitkolben", "14%" },
		{ 21670, "Badge of the Swarmguard", 4, "Schmuck (Melee/Hunter BiS!)", "14%" },
		{ 21671, "Robes of the Battleguard", 4, "Brust · Stoff", "14%" },
		{ 21672, "Gloves of Enforcement", 4, "Hände · Leder (Melee BiS!)", "14%" },
		{ 21673, "Silithid Claw", 4, "Faustwaffe", "14%" },
		{ 21635, "Barb of the Sand Reaver", 4, "Stangenwaffe (Hunter BiS!)", "14%" },
		{ 21627, "Cloak of Untold Secrets", 4, "Umhang", "14%" },
		{ 21639, "Pauldrons of the Unrelenting", 4, "Schultern · Platte (Tank)", "14%" },
		{ 21647, "Fetish of the Sand Reaver", 4, "Schmuck (Threat-Drop!)", "14%" },
	}},
	{ key = "huhuran_twins_ouro", name = "Viscidus, Huhuran, Twin Emperors & Ouro", info = "Boss 5-8 · T2.5 Tokens", items = {
		{ 21625, "Scarab Brooch", 4, "Schmuck (Healer BiS!)", "14%" },
		{ 21616, "Huhuran's Stinger", 4, "Bogen (Hunter)", "14%" },
		{ 21618, "Hive Defiler Wristguards", 4, "Handgelenk · Platte (Fury BiS!)", "14%" },
		{ 21619, "Gloves of the Messiah", 4, "Hände · Stoff (Healer)", "14%" },
		{ 21620, "Ring of the Martyr", 4, "Finger (Healer BiS!)", "14%" },
		{ 21603, "Wand of Qiraji Nobility", 4, "Zauberstab (Caster)", "14%" },
		{ 21604, "Bracelets of Royal Redemption", 4, "Handgelenk · Stoff (Healer BiS)", "14%" },
		{ 21608, "Amulet of Vek'nilash", 4, "Hals (Caster BiS!)", "14%" },
		{ 21596, "Ring of the Godslayer", 4, "Finger (Hunter/Rogue)", "14%" },
		{ 21597, "Royal Scepter of Vek'lor", 4, "Nebenhand (Caster BiS!)", "14%" },
		{ 21601, "Ring of Emperor Vek'lor", 4, "Finger (Tank BiS!)", "14%" },
		{ 21610, "Wormscale Blocker", 4, "Schild (Healer)", "14%" },
		{ 21615, "Don Rigoberto's Lost Hat", 4, "Kopf · Stoff (Healer BiS!)", "14%" },
		{ 23557, "Larvae of the Great Worm", 4, "Schusswaffe (Melee)", "14%" },
		{ 23570, "Jom Gabbar", 4, "Schmuck (Melee/Hunter BiS!)", "14%" },
	}},
	{ key = "cthun", name = "C'Thun", info = "Boss 9 · Endboss", items = {
		{ 21221, "Eye of C'Thun", 4, "Quest (Amulet / Ring / Cloak)", "100%" },
		{ 21126, "Death's Sting", 4, "Dolch (Rogue/Warri BiS!!)", "12%" },
		{ 21134, "Dark Edge of Insanity", 4, "2H Axt (PvP BiS!)", "12%" },
		{ 21839, "Scepter of the False Prophet", 4, "1H Streitkolben (Healer BiS!!)", "12%" },
		{ 21581, "Gauntlets of Annihilation", 4, "Hände · Platte (Fury BiS!!)", "12%" },
		{ 21582, "Grasp of the Old God", 4, "Taille · Stoff (Healer BiS!)", "12%" },
		{ 21583, "Cloak of Clarity", 4, "Umhang (Healer BiS!)", "12%" },
		{ 21585, "Dark Storm Gauntlets", 4, "Hände · Stoff (Caster BiS!!)", "12%" },
		{ 21586, "Belt of Never-ending Agony", 4, "Taille · Leder (Rogue/Feral BiS!)", "12%" },
		{ 22730, "Eyestalk Waist Cord", 4, "Taille · Stoff (Caster BiS!!)", "12%" },
		{ 22731, "Cloak of the Devoured", 4, "Umhang (Caster BiS!)", "12%" },
		{ 22732, "Mark of C'Thun", 4, "Hals (Tank BiS!)", "12%" },
		{ 21579, "Vanquished Tentacle of C'Thun", 4, "Schmuck", "12%" },
	}},
})

AddInstance("raids", "naxx", "Naxxramas", "60 · 40-Man", { "naxxramas", "naxx" }, {
	{ key = "naxx_arachnid", name = "Arachnid Quarter (Anub'Rekhan, Faerlina, Maexxna)", info = "Spinnenviertel · T3 Armschienen/Hände", items = {
		{ 22938, "Cryptfiend Silk Cloak", 4, "Umhang (Tank BiS)", "14%" },
		{ 22939, "Band of Unanswered Prayers", 4, "Finger (Healer)", "14%" },
		{ 22936, "Wristguards of Vengeance", 4, "Handgelenk · Platte (Fury BiS!)", "14%" },
		{ 22940, "Icebane Pauldrons", 4, "Schultern · Platte", "14%" },
		{ 22942, "The Widow's Embrace", 4, "1H Streitkolben (Healer)", "14%" },
		{ 22943, "Malice Stone Pendant", 4, "Hals (Caster)", "14%" },
		{ 22804, "Maexxna's Fang", 4, "Dolch (Rogue BiS!)", "14%" },
		{ 22807, "Wraith Blade", 4, "1H Schwert (Caster BiS!!)", "14%" },
		{ 22954, "Kiss of the Spider", 4, "Schmuck (Melee BiS!!)", "14%" },
		{ 22947, "Pendant of Forgotten Names", 4, "Hals (Healer)", "14%" },
	}},
	{ key = "naxx_plague", name = "Plague Quarter (Noth, Heigan, Loatheb)", info = "Seuchenviertel · T3 Gürtel/Schultern", items = {
		{ 22816, "Hatchet of Sundered Bone", 4, "1H Axt (Orc Fury BiS!)", "14%" },
		{ 22820, "Wand of Fates", 4, "Zauberstab (Caster)", "14%" },
		{ 23029, "Noth's Frigid Heart", 4, "Nebenhand (Healer)", "14%" },
		{ 23030, "Cloak of the Scourge", 4, "Umhang (Melee)", "14%" },
		{ 23031, "Band of the Inevitable", 4, "Finger (Caster BiS!)", "14%" },
		{ 23035, "Preceptor's Hat", 4, "Kopf · Stoff", "14%" },
		{ 23036, "Necklace of Necropsy", 4, "Hals (Healer)", "14%" },
		{ 23038, "Band of Unnatural Forces", 4, "Finger (Melee BiS!!)", "14%" },
		{ 23039, "The Eye of Nerub", 4, "Stangenwaffe (Hunter)", "14%" },
		{ 22800, "Brimstone Staff", 4, "Stab (Caster)", "14%" },
		{ 23042, "Loatheb's Reflection", 4, "Schmuck", "14%" },
	}},
	{ key = "naxx_military", name = "Military Quarter (Razuvious, Gothik, Four Horsemen)", info = "Militärviertel · T3 Brust", items = {
		{ 23014, "Iblis, Blade of the Fallen Seraph", 4, "1H Schwert (Melee BiS!)", "14%" },
		{ 23017, "Veil of Eclipse", 4, "Umhang", "14%" },
		{ 23018, "Signet of the Fallen Defender", 4, "Finger (Tank)", "14%" },
		{ 23032, "Glacial Headdress", 4, "Kopf · Stoff", "14%" },
		{ 23023, "Sadist's Collar", 4, "Hals (Melee)", "14%" },
		{ 22691, "Corrupted Ashbringer", 4, "2H Schwert (Legendärer Kult!!)", "12%" },
		{ 22809, "Maul of the Redeemed Crusader", 4, "2H Streitkolben", "12%" },
		{ 22811, "Soulstring", 4, "Bogen (Melee/Hunter)", "12%" },
		{ 23025, "Seal of the Damned", 4, "Finger (Caster BiS!)", "12%" },
		{ 23071, "Leggings of Apocalypse", 4, "Beine · Leder (Rogue/Feral BiS!)", "12%" },
	}},
	{ key = "naxx_construct", name = "Construct Quarter (Patchwerk, Grobbulus, Gluth, Thaddius)", info = "Konstruktviertel · T3 Kopf/Beine", items = {
		{ 22818, "The Plague Bearer", 4, "Schild (Tank)", "14%" },
		{ 22815, "Severance", 4, "2H Axt", "14%" },
		{ 22960, "Cloak of Suturing", 4, "Umhang (Healer BiS!)", "14%" },
		{ 22961, "Band of Reanimation", 4, "Finger (Hunter/Rogue)", "14%" },
		{ 22806, "Widow's Remorse", 4, "1H Schwert (Tank)", "14%" },
		{ 22813, "Claymore of Unholy Might", 4, "2H Schwert", "14%" },
		{ 22988, "The End of Dreams", 4, "1H Streitkolben (Feral/Shadow)", "14%" },
		{ 22808, "The Castigator", 4, "1H Streitkolben (Fury BiS!)", "14%" },
		{ 22801, "Spire of Twilight", 4, "Stab (Healer)", "14%" },
		{ 23000, "Plated Abomination Ribcage", 4, "Brust · Platte (Fury BiS!)", "14%" },
		{ 23001, "Eye of Diminution", 4, "Schmuck (Caster)", "14%" },
	}},
	{ key = "naxx_frostwyrm", name = "Frostwyrm Lair (Sapphiron & Kel'Thuzad)", info = "Endbosse · BiS (Warcraft Forever)", items = {
		{ 23040, "Glyph of Deflection", 4, "Schmuck (Tank)", "14%" },
		{ 23041, "Slayer's Crest", 4, "Schmuck (Melee/Hunter BiS!!)", "14%" },
		{ 23043, "The Face of Death", 4, "Schild (Tank BiS!!)", "14%" },
		{ 23046, "The Restrained Essence of Sapphiron", 4, "Schmuck (Caster BiS!!)", "14%" },
		{ 23047, "Eye of the Dead", 4, "Schmuck (Healer BiS!!)", "14%" },
		{ 23049, "Sapphiron's Left Eye", 4, "Nebenhand (Caster BiS!!)", "14%" },
		{ 23050, "Cloak of the Necropolis", 4, "Umhang (Caster BiS!!)", "14%" },
		{ 23577, "The Hungering Cold", 4, "1H Schwert (Melee BiS!!)", "10%" },
		{ 22798, "Might of Menethil", 4, "2H Streitkolben (2H BiS!!)", "10%" },
		{ 22799, "Soulseeker", 4, "Stab (Caster BiS!!)", "10%" },
		{ 22802, "Kingsfall", 4, "Dolch (Rogue BiS!!)", "10%" },
		{ 22812, "Nerubian Slavemaker", 4, "Armbrust (Hunter BiS!!)", "10%" },
		{ 22819, "Shield of Condemnation", 4, "Schild (Healer BiS!!)", "10%" },
		{ 22821, "Doomfinger", 4, "Zauberstab (Caster BiS!!)", "10%" },
		{ 23054, "Gressil, Dawn of Ruin", 4, "1H Schwert (Fury/Rogue BiS!!)", "10%" },
		{ 23056, "Hammer of the Twisting Nether", 4, "1H Streitkolben (Healer BiS!!)", "10%" },
		{ 23057, "Gem of Trapped Innocents", 4, "Hals (Caster BiS!!)", "10%" },
		{ 23053, "Stormrage's Talisman of Seething", 4, "Hals (Melee BiS!!)", "10%" },
		{ 22520, "The Phylactery of Kel'Thuzad", 4, "Quest (Mark of the Champion!!)", "100%" },
	}},
})

-- ============================================================================
-- 3. WORLD BOSSES (Azuregos, Lord Kazzak, Dragons of Nightmare)
-- ============================================================================
AddModule("worldbosses", "Weltbosse", "Interface\\Icons\\INV_Misc_Head_Dragon_01", "Azuregos, Lord Kazzak & die 4 Drachen des Alptraums")

AddInstance("worldbosses", "azuregos", "Azuregos", "60 · Azshara", { "azshara" }, {
	{ key = "azuregos_loot", name = "Azuregos (Azshara)", info = "Weltboss · 40-Man", items = {
		{ 19132, "Crystal Adorned Crown", 4, "Kopf · Stoff (Healer BiS!)", "16%" },
		{ 19131, "Snowblind Shoes", 4, "Füße · Stoff (Healer)", "16%" },
		{ 19130, "Cold Snap", 4, "Zauberstab (Frost BiS!)", "16%" },
		{ 18541, "Puissant Cape", 4, "Umhang (Melee)", "16%" },
		{ 18542, "Typhoon", 4, "2H Schwert", "16%" },
		{ 18545, "Leggings of Arcane Supremacy", 4, "Beine · Stoff", "16%" },
		{ 18547, "Unmelting Ice Girdle", 4, "Taille · Platte", "16%" },
		{ 18208, "Drape of Benediction", 4, "Umhang (Healer)", "16%" },
		{ 18704, "Mature Blue Dragon Sinew", 4, "Hunter Epic Quiver", "100%", "HUNTER" },
		{ 17070, "Fang of the Mystics", 4, "Dolch (Caster)", "16%" },
	}},
})

AddInstance("worldbosses", "kazzak", "Lord Kazzak", "60 · Blasted Lands", { "blasted lands", "verwüstete lande" }, {
	{ key = "kazzak_loot", name = "Lord Kazzak (Verwüstete Lande)", info = "Weltboss · 40-Man", items = {
		{ 18546, "Infernal Headcage", 4, "Kopf · Kette", "16%" },
		{ 17111, "Blazefury Medallion", 4, "Hals", "16%" },
		{ 17112, "Empyrean Demolisher", 4, "1H Streitkolben (Fury BiS!)", "16%" },
		{ 17113, "Amberseal Keeper", 4, "Stab", "16%" },
		{ 18204, "Eskhandar's Pelt", 4, "Umhang", "16%" },
		{ 19133, "Fel Infused Leggings", 4, "Beine · Stoff (Shadow/Lock BiS!)", "16%" },
		{ 19134, "Flayed Doomguard Belt", 4, "Taille · Leder", "16%" },
		{ 19135, "Blacklight Bracer", 4, "Handgelenk · Stoff", "16%" },
		{ 18665, "The Eye of Shadow", 4, "Priest Benediction Quest", "100%", "PRIEST" },
	}},
})

AddInstance("worldbosses", "nightmare_dragons", "Dragons of Nightmare (Alptraumdrachen)", "60 · 4 Portale", {}, {
	{ key = "shared_dragons", name = "Shared & Emeriss / Lethon / Taerar / Ysondre", info = "Duskwood, Hinterlands, Feralas, Ashenvale", items = {
		{ 20579, "Green Dragonskin Cloak", 4, "Umhang (Natur-Resi)", "16%" },
		{ 20615, "Dragonspur Wraps", 4, "Handgelenk · Leder", "16%" },
		{ 20616, "Dragonbone Wristguards", 4, "Handgelenk · Platte", "16%" },
		{ 20617, "Ancient Corroded Leggings", 4, "Beine · Kette", "16%" },
		{ 20618, "Gloves of Delusional Power", 4, "Hände · Stoff (Caster)", "16%" },
		{ 20619, "Acid Inscribed Greaves", 4, "Füße · Platte", "16%" },
		{ 20620, "Staff of Rampant Growth", 4, "Stab (Healer)", "16%" },
		{ 20577, "Nightmare Blade", 4, "1H Schwert (Taerar)", "16%" },
		{ 20621, "Boots of the Endless Moor", 4, "Füße · Kette (Emeriss)", "16%" },
		{ 20623, "Circlet of Restless Dreams", 4, "Kopf · Leder (Emeriss)", "16%" },
		{ 20624, "Ring of the Unliving", 4, "Finger (Emeriss)", "16%" },
		{ 20628, "Deviate Growth Cap", 4, "Kopf · Leder (Lethon Healer BiS!)", "16%" },
		{ 20626, "Black Bark Wristbands", 4, "Handgelenk · Stoff (Lethon)", "16%" },
		{ 20631, "Mendicant's Slippers", 4, "Füße · Stoff (Taerar)", "16%" },
		{ 20635, "Jade Inlaid Vestments", 4, "Brust · Stoff (Ysondre)", "16%" },
		{ 20637, "Acid Inscribed Pauldrons", 4, "Schultern · Platte (Ysondre)", "16%" },
		{ 20638, "Leggings of the Demented Mind", 4, "Beine · Stoff (Ysondre)", "16%" },
	}},
})

-- ============================================================================
-- 4. COLLECTIONS & TIER SETS (T0, T0.5, T1, T2, T2.5, T3, ZG, Legendaries, Mounts)
-- ============================================================================
AddModule("collections", "Sets & Sammlungen", "Interface\\Icons\\INV_Chest_Plate06", "Tier-Sets (T0 bis T3, ZG), Legendäre Waffen, Reittiere & Weltereignisse")

AddInstance("collections", "tier1", "Tier 1 Sets (Molten Core)", "Lv 60 · Raid Set", {}, {
	{ key = "t1_war_pal_sha", name = "Warrior (Might) / Paladin (Lawbringer) / Shaman (Earthfury)", info = "8-Teile Sets · Molten Core", items = {
		{ 16866, "Helm of Might", 4, "T1 Kopf · Warrior", "MC", "WARRIOR" },
		{ 16868, "Pauldrons of Might", 4, "T1 Schultern · Warrior", "MC", "WARRIOR" },
		{ 16865, "Breastplate of Might", 4, "T1 Brust · Warrior", "MC", "WARRIOR" },
		{ 16867, "Legplates of Might", 4, "T1 Beine · Warrior", "MC", "WARRIOR" },
		{ 16854, "Lawbringer Helm", 4, "T1 Kopf · Paladin", "MC", "PALADIN" },
		{ 16856, "Lawbringer Spaulders", 4, "T1 Schultern · Paladin", "MC", "PALADIN" },
		{ 16853, "Lawbringer Chestguard", 4, "T1 Brust · Paladin", "MC", "PALADIN" },
		{ 16855, "Lawbringer Legplates", 4, "T1 Beine · Paladin", "MC", "PALADIN" },
		{ 16842, "Earthfury Helmet", 4, "T1 Kopf · Shaman", "MC", "SHAMAN" },
		{ 16844, "Earthfury Epaulets", 4, "T1 Schultern · Shaman", "MC", "SHAMAN" },
		{ 16841, "Earthfury Vestments", 4, "T1 Brust · Shaman", "MC", "SHAMAN" },
		{ 16843, "Earthfury Legguards", 4, "T1 Beine · Shaman", "MC", "SHAMAN" },
	}},
	{ key = "t1_hun_rog_dru", name = "Hunter (Giantstalker) / Rogue (Nightslayer) / Druid (Cenarion)", info = "8-Teile Sets · Molten Core", items = {
		{ 16846, "Giantstalker's Helmet", 4, "T1 Kopf · Hunter", "MC", "HUNTER" },
		{ 16848, "Giantstalker's Epaulets", 4, "T1 Schultern · Hunter", "MC", "HUNTER" },
		{ 16845, "Giantstalker's Breastplate", 4, "T1 Brust · Hunter", "MC", "HUNTER" },
		{ 16847, "Giantstalker's Leggings", 4, "T1 Beine · Hunter", "MC", "HUNTER" },
		{ 16821, "Nightslayer Cover", 4, "T1 Kopf · Rogue", "MC", "ROGUE" },
		{ 16823, "Nightslayer Shoulder Pads", 4, "T1 Schultern · Rogue", "MC", "ROGUE" },
		{ 16820, "Nightslayer Chestpiece", 4, "T1 Brust · Rogue", "MC", "ROGUE" },
		{ 16822, "Nightslayer Pants", 4, "T1 Beine · Rogue", "MC", "ROGUE" },
		{ 16834, "Cenarion Helm", 4, "T1 Kopf · Druid", "MC", "DRUID" },
		{ 16836, "Cenarion Spaulders", 4, "T1 Schultern · Druid", "MC", "DRUID" },
		{ 16833, "Cenarion Vestments", 4, "T1 Brust · Druid", "MC", "DRUID" },
		{ 16835, "Cenarion Leggings", 4, "T1 Beine · Druid", "MC", "DRUID" },
	}},
	{ key = "t1_mag_pri_loc", name = "Mage (Arcanist) / Priest (Prophecy) / Warlock (Felheart)", info = "8-Teile Sets · Molten Core", items = {
		{ 16795, "Arcanist Crown", 4, "T1 Kopf · Mage", "MC", "MAGE" },
		{ 16797, "Arcanist Mantle", 4, "T1 Schultern · Mage", "MC", "MAGE" },
		{ 16798, "Arcanist Robes", 4, "T1 Brust · Mage", "MC", "MAGE" },
		{ 16796, "Arcanist Leggings", 4, "T1 Beine · Mage", "MC", "MAGE" },
		{ 16813, "Circlet of Prophecy", 4, "T1 Kopf · Priest", "MC", "PRIEST" },
		{ 16816, "Mantle of Prophecy", 4, "T1 Schultern · Priest", "MC", "PRIEST" },
		{ 16815, "Robes of Prophecy", 4, "T1 Brust · Priest", "MC", "PRIEST" },
		{ 16814, "Pants of Prophecy", 4, "T1 Beine · Priest", "MC", "PRIEST" },
		{ 16808, "Felheart Horns", 4, "T1 Kopf · Warlock", "MC", "WARLOCK" },
		{ 16807, "Felheart Shoulder Pads", 4, "T1 Schultern · Warlock", "MC", "WARLOCK" },
		{ 16809, "Felheart Robes", 4, "T1 Brust · Warlock", "MC", "WARLOCK" },
		{ 16810, "Felheart Pants", 4, "T1 Beine · Warlock", "MC", "WARLOCK" },
	}},
})

AddInstance("collections", "tier2", "Tier 2 Sets (BWL / Onyxia / Ragnaros)", "Lv 60 · Raid Set", {}, {
	{ key = "t2_all_1", name = "Wrath / Judgement / Ten Storms / Dragonstalker / Bloodfang", info = "8-Teile Sets · BWL, Onyxia & Ragnaros", items = {
		{ 16963, "Helm of Wrath", 4, "T2 Kopf · Warrior", "Onyxia", "WARRIOR" },
		{ 16966, "Breastplate of Wrath", 4, "T2 Brust · Warrior", "Nefarian", "WARRIOR" },
		{ 16961, "Pauldrons of Wrath", 4, "T2 Schultern · Warrior", "Chromaggus", "WARRIOR" },
		{ 16962, "Legplates of Wrath", 4, "T2 Beine · Warrior", "Ragnaros", "WARRIOR" },
		{ 16955, "Judgement Crown", 4, "T2 Kopf · Paladin", "Onyxia", "PALADIN" },
		{ 16958, "Judgement Breastplate", 4, "T2 Brust · Paladin", "Nefarian", "PALADIN" },
		{ 16953, "Judgement Spaulders", 4, "T2 Schultern · Paladin", "Chromaggus", "PALADIN" },
		{ 16954, "Judgement Legplates", 4, "T2 Beine · Paladin", "Ragnaros", "PALADIN" },
		{ 16947, "Helmet of Ten Storms", 4, "T2 Kopf · Shaman", "Onyxia", "SHAMAN" },
		{ 16950, "Breastplate of Ten Storms", 4, "T2 Brust · Shaman", "Nefarian", "SHAMAN" },
		{ 16939, "Dragonstalker's Helm", 4, "T2 Kopf · Hunter", "Onyxia", "HUNTER" },
		{ 16942, "Dragonstalker's Breastplate", 4, "T2 Brust · Hunter", "Nefarian", "HUNTER" },
		{ 16908, "Bloodfang Hood", 4, "T2 Kopf · Rogue", "Onyxia", "ROGUE" },
		{ 16905, "Bloodfang Chestpiece", 4, "T2 Brust · Rogue", "Nefarian", "ROGUE" },
	}},
	{ key = "t2_all_2", name = "Stormrage / Netherwind / Transcendence / Nemesis", info = "8-Teile Sets · BWL, Onyxia & Ragnaros", items = {
		{ 16900, "Stormrage Cover", 4, "T2 Kopf · Druid", "Onyxia", "DRUID" },
		{ 16897, "Stormrage Chestguard", 4, "T2 Brust · Druid", "Nefarian", "DRUID" },
		{ 16902, "Stormrage Pauldrons", 4, "T2 Schultern · Druid", "Chromaggus", "DRUID" },
		{ 16914, "Netherwind Crown", 4, "T2 Kopf · Mage", "Onyxia", "MAGE" },
		{ 16916, "Netherwind Robes", 4, "T2 Brust · Mage", "Nefarian", "MAGE" },
		{ 16917, "Netherwind Mantle", 4, "T2 Schultern · Mage", "Chromaggus", "MAGE" },
		{ 16921, "Halo of Transcendence", 4, "T2 Kopf · Priest", "Onyxia", "PRIEST" },
		{ 16923, "Robes of Transcendence", 4, "T2 Brust · Priest", "Nefarian", "PRIEST" },
		{ 16924, "Pauldrons of Transcendence", 4, "T2 Schultern · Priest", "Chromaggus", "PRIEST" },
		{ 16929, "Nemesis Skullcap", 4, "T2 Kopf · Warlock", "Onyxia", "WARLOCK" },
		{ 16931, "Nemesis Robes", 4, "T2 Brust · Warlock", "Nefarian", "WARLOCK" },
		{ 16932, "Nemesis Spaulders", 4, "T2 Schultern · Warlock", "Chromaggus", "WARLOCK" },
	}},
})

AddInstance("collections", "tier25", "Tier 2.5 Sets (Temple of Ahn'Qiraj / AQ40)", "Lv 60 · 5-Teile Set", {}, {
	{ key = "t25_all", name = "Conqueror / Avenger / Stormcaller / Striker / Deathdealer / Genesis / Enigma / Oracle / Doomcaller", info = "AQ40 Tokens + Brut von Nozdormu Ruf", items = {
		{ 21329, "Conqueror's Crown", 4, "T2.5 Kopf · Warrior", "AQ40", "WARRIOR" },
		{ 21331, "Conqueror's Breastplate", 4, "T2.5 Brust · Warrior", "AQ40", "WARRIOR" },
		{ 21387, "Avenger's Crown", 4, "T2.5 Kopf · Paladin", "AQ40", "PALADIN" },
		{ 21389, "Avenger's Breastplate", 4, "T2.5 Brust · Paladin", "AQ40", "PALADIN" },
		{ 21372, "Stormcaller's Diadem", 4, "T2.5 Kopf · Shaman", "AQ40", "SHAMAN" },
		{ 21366, "Striker's Diadem", 4, "T2.5 Kopf · Hunter", "AQ40", "HUNTER" },
		{ 21360, "Deathdealer's Helm", 4, "T2.5 Kopf · Rogue", "AQ40", "ROGUE" },
		{ 21364, "Deathdealer's Vest", 4, "T2.5 Brust · Rogue", "AQ40", "ROGUE" },
		{ 21353, "Genesis Helm", 4, "T2.5 Kopf · Druid", "AQ40", "DRUID" },
		{ 21347, "Enigma Circlet", 4, "T2.5 Kopf · Mage", "AQ40", "MAGE" },
		{ 21343, "Enigma Robes", 4, "T2.5 Brust · Mage", "AQ40", "MAGE" },
		{ 21348, "Tiara of the Oracle", 4, "T2.5 Kopf · Priest", "AQ40", "PRIEST" },
		{ 21337, "Doomcaller's Circlet", 4, "T2.5 Kopf · Warlock", "AQ40", "WARLOCK" },
		{ 21334, "Doomcaller's Robes", 4, "T2.5 Brust · Warlock", "AQ40", "WARLOCK" },
	}},
})

AddInstance("collections", "tier3", "Tier 3 Sets (Naxxramas)", "Lv 60 · 9-Teile BiS Set", {}, {
	{ key = "t3_all", name = "Dreadnaught / Redemption / Earthshatter / Cryptstalker / Bonescythe / Dreamwalker / Frostfire / Faith / Plagueheart", info = "Naxxramas Desecrated Tokens + Argentum-Quests", items = {
		{ 22418, "Dreadnaught Helmet", 4, "T3 Kopf · Warrior", "Naxx", "WARRIOR" },
		{ 22416, "Dreadnaught Breastplate", 4, "T3 Brust · Warrior", "Naxx", "WARRIOR" },
		{ 22428, "Redemption Headpiece", 4, "T3 Kopf · Paladin", "Naxx", "PALADIN" },
		{ 22425, "Redemption Tunic", 4, "T3 Brust · Paladin", "Naxx", "PALADIN" },
		{ 22466, "Earthshatter Headpiece", 4, "T3 Kopf · Shaman", "Naxx", "SHAMAN" },
		{ 22438, "Cryptstalker Headpiece", 4, "T3 Kopf · Hunter", "Naxx", "HUNTER" },
		{ 22436, "Cryptstalker Tunic", 4, "T3 Brust · Hunter", "Naxx", "HUNTER" },
		{ 22478, "Bonescythe Helmet", 4, "T3 Kopf · Rogue", "Naxx", "ROGUE" },
		{ 22476, "Bonescythe Breastplate", 4, "T3 Brust · Rogue", "Naxx", "ROGUE" },
		{ 22490, "Dreamwalker Headpiece", 4, "T3 Kopf · Druid", "Naxx", "DRUID" },
		{ 22498, "Frostfire Circlet", 4, "T3 Kopf · Mage", "Naxx", "MAGE" },
		{ 22496, "Frostfire Robe", 4, "T3 Brust · Mage", "Naxx", "MAGE" },
		{ 22514, "Circlet of Faith", 4, "T3 Kopf · Priest", "Naxx", "PRIEST" },
		{ 22512, "Robe of Faith", 4, "T3 Brust · Priest", "Naxx", "PRIEST" },
		{ 22506, "Plagueheart Circlet", 4, "T3 Kopf · Warlock", "Naxx", "WARLOCK" },
		{ 22504, "Plagueheart Robe", 4, "T3 Brust · Warlock", "Naxx", "WARLOCK" },
	}},
})

AddInstance("collections", "dungeon_sets", "Dungeon Sets 1 & 2 (T0 & T0.5)", "Lv 58-60 · 5-Man Sets", {}, {
	{ key = "t0_t05", name = "T0 (Valor/Shadowcraft/Magister/Devout) & T0.5 Upgrades", info = "Stratholme, Scholomance, UBRS, LBRS & Quest-Reihe", items = {
		{ 16730, "Breastplate of Valor", 3, "T0 Brust · Warrior", "UBRS", "WARRIOR" },
		{ 21997, "Breastplate of Heroism", 4, "T0.5 Brust · Warrior", "Quest", "WARRIOR" },
		{ 16721, "Shadowcraft Tunic", 3, "T0 Brust · Rogue", "UBRS", "ROGUE" },
		{ 22009, "Darkmantle Tunic", 4, "T0.5 Brust · Rogue (4pc BiS!)", "Quest", "ROGUE" },
		{ 16688, "Magister's Robes", 3, "T0 Brust · Mage", "UBRS", "MAGE" },
		{ 22069, "Sorcerer's Robes", 4, "T0.5 Brust · Mage", "Quest", "MAGE" },
		{ 16690, "Devout Robe", 3, "T0 Brust · Priest", "UBRS", "PRIEST" },
		{ 22083, "Virtuous Robe", 4, "T0.5 Brust · Priest", "Quest", "PRIEST" },
		{ 16700, "Dreadmist Robe", 3, "T0 Brust · Warlock", "UBRS", "WARLOCK" },
		{ 22075, "Deathmist Robe", 4, "T0.5 Brust · Warlock", "Quest", "WARLOCK" },
		{ 16674, "Beaststalker's Tunic", 3, "T0 Brust · Hunter", "UBRS", "HUNTER" },
		{ 22060, "Beastmaster's Tunic", 4, "T0.5 Brust · Hunter", "Quest", "HUNTER" },
		{ 16706, "Wildheart Vest", 3, "T0 Brust · Druid", "UBRS", "DRUID" },
		{ 22113, "Feralheart Vest", 4, "T0.5 Brust · Druid", "Quest", "DRUID" },
		{ 16726, "Lightforge Breastplate", 3, "T0 Brust · Paladin", "UBRS", "PALADIN" },
		{ 22089, "Soulforge Breastplate", 4, "T0.5 Brust · Paladin", "Quest", "PALADIN" },
		{ 16666, "Vest of Elements", 3, "T0 Brust · Shaman", "UBRS", "SHAMAN" },
		{ 22102, "Vest of The Five Thunders", 4, "T0.5 Brust · Shaman", "Quest", "SHAMAN" },
	}},
})

AddInstance("collections", "legendaries_mounts", "Legendaries, Mounts & World Events", "Seltenheiten & Sammlungen", {}, {
	{ key = "legendaries", name = "Legendäre Gegenstände (Forever)", info = "Thunderfury, Sulfuras, Atiesh & Scarab Lord", items = {
		{ 19019, "Thunderfury, Blessed Blade of the Windseeker", 5, "1H Schwert (Tank BiS!!)", "MC Quest" },
		{ 17182, "Sulfuras, Hand of Ragnaros", 5, "2H Streitkolben", "MC Craft" },
		{ 22589, "Atiesh, Greatstaff of the Guardian (Mage)", 5, "Stab · Mage", "Naxx Quest", "MAGE" },
		{ 22630, "Atiesh, Greatstaff of the Guardian (Warlock)", 5, "Stab · Warlock", "Naxx Quest", "WARLOCK" },
		{ 22631, "Atiesh, Greatstaff of the Guardian (Priest)", 5, "Stab · Priest", "Naxx Quest", "PRIEST" },
		{ 22632, "Atiesh, Greatstaff of the Guardian (Druid)", 5, "Stab · Druid", "Naxx Quest", "DRUID" },
		{ 21176, "Black Qiraji Resonating Crystal", 5, "Legendäres Reittier", "AQ Tor-Event" },
	}},
	{ key = "rare_mounts", name = "Seltene Reittiere & Weltereignisse", info = "Dungeons, Raids, Ruf & Feste", items = {
		{ 13335, "Deathcharger's Reins", 4, "Mount · Stratholme", "0.8%" },
		{ 19902, "Swift Zulian Tiger", 4, "Mount · Zul'Gurub", "0.7%" },
		{ 19872, "Swift Razzashi Raptor", 4, "Mount · Zul'Gurub", "0.7%" },
		{ 13086, "Reins of the Winterspring Frostsaber", 4, "Mount · Winterquell (Allianz)", "Ehrfürchtig" },
		{ 19029, "Horn of the Frostwolf Howler", 4, "Mount · Alteractal (Horde)", "Ehrfürchtig" },
		{ 19030, "Stormpike Battle Charger", 4, "Mount · Alteractal (Allianz)", "Ehrfürchtig" },
		{ 21321, "Red Qiraji Resonating Crystal", 4, "Mount · AQ40 (Selten!)", "1.5%" },
		{ 21540, "Elune's Lantern", 2, "Mondfest", "Event" },
		{ 21215, "Graccu's Mince Meat Fruitcake", 1, "Winterhauchfest", "Event" },
	}},
})

-- ============================================================================
-- 5. PVP & BATTLEGROUNDS (Honor Ranks R1–R14, WSG, AB, AV)
-- ============================================================================
AddModule("pvp", "PvP & Schlachtfelder", "Interface\\Icons\\INV_BannerPVP_02", "Ehrenränge (Rang 1–14 Sets & Waffen), Warsong, Arathibecken & Alteractal")

AddInstance("pvp", "pvp_ranks", "Honor Ranks (Rang 1-14 Sets & Waffen)", "Forever PvP Belohnungen", {}, {
	{ key = "r14_weapons", name = "Rang 14 Waffen (Grand Marshal / High Warlord)", info = "Rang 14 · Epische PvP-Waffen", items = {
		{ 18827, "Grand Marshal's Handaxe", 4, "1H Axt (Allianz R14)", "Rang 14" },
		{ 18828, "High Warlord's Cleaver", 4, "1H Axt (Horde R14)", "Rang 14" },
		{ 12584, "Grand Marshal's Longsword", 4, "1H Schwert (Allianz R14)", "Rang 14" },
		{ 16345, "High Warlord's Blade", 4, "1H Schwert (Horde R14)", "Rang 14" },
		{ 18876, "Grand Marshal's Claymore", 4, "2H Schwert (Allianz R14)", "Rang 14" },
		{ 18877, "High Warlord's Greatsword", 4, "2H Schwert (Horde R14)", "Rang 14" },
		{ 23451, "Grand Marshal's Mageblade", 4, "1H Schwert Caster (Allianz)", "Rang 14" },
		{ 23466, "High Warlord's Spellblade", 4, "1H Schwert Caster (Horde)", "Rang 14" },
		{ 18836, "Grand Marshal's Repeater", 4, "Armbrust (Allianz R14)", "Rang 14" },
		{ 18837, "High Warlord's Crossbow", 4, "Armbrust (Horde R14)", "Rang 14" },
		{ 18873, "Grand Marshal's Stave", 4, "Stab (Allianz R14)", "Rang 14" },
		{ 18874, "High Warlord's War Staff", 4, "Stab (Horde R14)", "Rang 14" },
	}},
	{ key = "r12_r13_armor", name = "Rang 12-13 Epische Sets & Rang 1-11 Belohnungen", info = "Feldmarschall / Kriegsfürst + PvP-Insignien", items = {
		{ 18854, "Insignia of the Alliance", 2, "PvP-Schmuck (CC-Breaker)", "Rang 2" },
		{ 18845, "Insignia of the Horde", 2, "PvP-Schmuck (CC-Breaker)", "Rang 2" },
		{ 16478, "Field Marshal's Plate Helm", 4, "Kopf · Platte (R13)", "Rang 13", "WARRIOR" },
		{ 16542, "Warlord's Plate Headpiece", 4, "Kopf · Platte (R13)", "Rang 13", "WARRIOR" },
		{ 16455, "Field Marshal's Leather Mask", 4, "Kopf · Leder (R13)", "Rang 13", "ROGUE" },
		{ 16561, "Warlord's Leather Helm", 4, "Kopf · Leder (R13)", "Rang 13", "ROGUE" },
		{ 16441, "Field Marshal's Coronet", 4, "Kopf · Stoff (R13)", "Rang 13", "MAGE" },
		{ 16533, "Warlord's Silk Cowl", 4, "Kopf · Stoff (R13)", "Rang 13", "MAGE" },
		{ 16465, "Field Marshal's Chain Helm", 4, "Kopf · Kette (R13)", "Rang 13", "HUNTER" },
		{ 16566, "Warlord's Chain Helmet", 4, "Kopf · Kette (R13)", "Rang 13", "HUNTER" },
	}},
})

AddInstance("pvp", "bg_wsg", "Warsong Gulch (Kriegshymnenschlucht)", "Silberschwingen / Kriegshymnenklan", { "warsong gulch", "kriegshymnenschlucht" }, {
	{ key = "wsg_rep", name = "WSG Ruf-Belohnungen (Respektvoll & Ehrfürchtig)", info = "Armschienen & Beine (Pre-BiS / BiS!)", items = {
		{ 19578, "Berserker Bracers", 4, "Handgelenk · Platte (Fury BiS!)", "Ehrfürchtig" },
		{ 19587, "Forest Stalker's Bracers", 4, "Handgelenk · Leder (Rogue)", "Ehrfürchtig" },
		{ 19582, "Windtalker's Wristguards", 4, "Handgelenk · Kette", "Ehrfürchtig" },
		{ 19595, "Dryad's Wrist Bindings", 4, "Handgelenk · Stoff (Caster BiS!)", "Ehrfürchtig" },
		{ 22672, "Sentinel's Plate Legguards", 4, "Beine · Platte (Allianz)", "Ehrfürchtig" },
		{ 22740, "Outrider's Plate Legguards", 4, "Beine · Platte (Horde)", "Ehrfürchtig" },
		{ 19514, "Protector's Band", 3, "Finger (Lv 58)", "Respektvoll" },
		{ 19534, "Scout's Medallion", 3, "Hals (Lv 58)", "Respektvoll" },
	}},
})

AddInstance("pvp", "bg_ab", "Arathi Basin (Arathibecken)", "Bund von Arathor / Die Entweihten", { "arathi basin", "arathibecken" }, {
	{ key = "ab_rep", name = "Arathibecken Ruf-Belohnungen", info = "Epische Schultern, Stiefel & Gürtel", items = {
		{ 20057, "Highlander's Plate Spaulders", 4, "Schultern · Platte (Allianz)", "Ehrfürchtig" },
		{ 20212, "Defiler's Plate Spaulders", 4, "Schultern · Platte (Horde)", "Ehrfürchtig" },
		{ 20059, "Highlander's Leather Shoulders", 4, "Schultern · Leder (Allianz)", "Ehrfürchtig" },
		{ 20203, "Defiler's Lizardhide Shoulders", 4, "Schultern · Leder (Horde)", "Ehrfürchtig" },
		{ 20061, "Highlander's Epaulets", 4, "Schultern · Stoff (Allianz)", "Ehrfürchtig" },
		{ 20176, "Defiler's Epaulets", 4, "Schultern · Stoff (Horde)", "Ehrfürchtig" },
		{ 20048, "Highlander's Plate Greaves", 3, "Füße · Platte", "Respektvoll" },
		{ 20052, "Highlander's Leather Boots", 3, "Füße · Leder", "Respektvoll" },
		{ 20054, "Highlander's Cloth Boots", 3, "Füße · Stoff", "Respektvoll" },
		{ 20073, "Cloak of the Honor Guard", 3, "Umhang", "Ehrfürchtig" },
	}},
})

AddInstance("pvp", "bg_av", "Alterac Valley (Alteractal)", "Sturmlanze / Frostwolfklan", { "alterac valley", "alteractal" }, {
	{ key = "av_rep", name = "Alteractal Ruf-Belohnungen (Ehrfürchtig BiS!)", info = "Don Julio, Lobotomizer, Lei of the Lifegiver & Mounts", items = {
		{ 19325, "Don Julio's Band", 4, "Finger (Melee/Hunter BiS!)", "Ehrfürchtig" },
		{ 19323, "The Unstoppable Force", 4, "2H Streitkolben", "Ehrfürchtig" },
		{ 19324, "The Lobotomizer", 4, "Dolch", "Ehrfürchtig" },
		{ 19321, "The Immovable Object", 4, "Schild (Tank)", "Ehrfürchtig" },
		{ 19312, "Lei of the Lifegiver", 4, "Nebenhand (Healer BiS!!)", "Ehrfürchtig" },
		{ 19309, "Tome of Shadow Force", 4, "Nebenhand (Shadow BiS!)", "Ehrfürchtig" },
		{ 19310, "Tome of the Ice Lord", 4, "Nebenhand (Frost BiS!)", "Ehrfürchtig" },
		{ 19311, "Tome of Fiery Arcana", 4, "Nebenhand (Fire BiS!)", "Ehrfürchtig" },
		{ 19030, "Stormpike Battle Charger", 4, "Reittier (Allianz)", "Ehrfürchtig" },
		{ 19029, "Horn of the Frostwolf Howler", 4, "Reittier (Horde)", "Ehrfürchtig" },
		{ 19106, "Ice Barbed Spear", 3, "Stangenwaffe (Quest!)", "AV Quest" },
		{ 19108, "Wand of Biting Cold", 3, "Zauberstab (Quest!)", "AV Quest" },
	}},
})

-- ============================================================================
-- 6. FACTIONS / REPUTATION (Argent Dawn, Thorium, Timbermaw, Zandalar, Cenarion, Brood, DMF)
-- ============================================================================
AddModule("factions", "Fraktionen & Ruf", "Interface\\Icons\\INV_Jewelry_Talisman_07", "Argentumdämmerung, Thoriumbruderschaft, Holzschlundfeste, Zandalar, Cenarius & Dunkelmond")

AddInstance("factions", "argent_dawn", "Argent Dawn (Argentumdämmerung)", "Östliche Pestländer", {}, {
	{ key = "ad_rep", name = "Argentumdämmerung (Ruf & Schulter-Verzauberungen)", info = "Kapelle des Hoffnungsvollen Lichts", items = {
		{ 18171, "Arcane Mantle of the Dawn", 3, "Schulter-VZ (+5 Alle Resi)", "Ehrfürchtig" },
		{ 18182, "Chromatic Mantle of the Dawn", 3, "Schulter-VZ (+5 Alle Resi)", "Ehrfürchtig" },
		{ 19216, "Pattern: Argent Boots", 3, "Schmied-Muster", "Respektvoll" },
		{ 19217, "Pattern: Argent Shoulders", 3, "Schmied-Muster", "Ehrfürchtig" },
		{ 13482, "Recipe: Transmute Air to Fire", 2, "Alchemie-Rezept", "Wohlwollend" },
		{ 22688, "Verimonde's Gift / Naxx Attunement", 3, "Naxxramas-Zugang (Gratis!)", "Ehrfürchtig" },
	}},
})

AddInstance("factions", "thorium", "Thorium Brotherhood (Thoriumbruderschaft)", "Schwarzfelstiefen", {}, {
	{ key = "tb_rep", name = "Thoriumbruderschaft (Dunkeleisen & Feuer-Resi)", info = "Lokhtos Darkbargainer (BRD)", items = {
		{ 17051, "Plans: Dark Iron Bracers", 3, "Schmiedekunst", "Freundlich" },
		{ 17059, "Plans: Dark Iron Reaver", 4, "Schmiedekunst (Ehrfürchtig)", "Ehrfürchtig" },
		{ 17060, "Plans: Dark Iron Destroyer", 4, "Schmiedekunst (Ehrfürchtig)", "Ehrfürchtig" },
		{ 19209, "Plans: Lionheart / Nightfall", 4, "Pläne: Nachtlauer (2H Axt!)", "Ehrfürchtig" },
		{ 19220, "Pattern: Flarecore Leggings", 4, "Schneiderei (Feuer-Resi)", "Respektvoll" },
		{ 19330, "Pattern: Lava Belt", 4, "Lederverarbeitung", "Wohlwollend" },
		{ 19446, "Formula: Enchant Bracer - Mana Regeneration", 3, "Verzauberkunst", "Respektvoll" },
		{ 19447, "Formula: Enchant Bracer - Healing Power", 4, "Verzauberkunst (BiS!)", "Respektvoll" },
	}},
})

AddInstance("factions", "timbermaw", "Timbermaw Hold (Holzschlundfeste)", "Teufelswald / Winterquell", {}, {
	{ key = "tm_rep", name = "Holzschlundfeste (Rezepte & +15/+25 Beweglichkeit)", info = "Meilosh (Tunnel)", items = {
		{ 19445, "Formula: Enchant Weapon - Agility (+15)", 3, "Verzauberkunst (BiS!)", "Wohlwollend" },
		{ 22392, "Formula: Enchant 2H Weapon - Agility (+25)", 3, "Verzauberkunst (Hunter BiS!)", "Freundlich" },
		{ 21326, "Defender of the Timbermaw", 3, "Schmuck (Summon Furbolg)", "Ehrfürchtig" },
		{ 19204, "Plans: Heavy Timbermaw Boots", 3, "Schmiedekunst", "Respektvoll" },
		{ 19215, "Pattern: Wisdom of the Timbermaw", 3, "Schneiderei", "Respektvoll" },
		{ 19327, "Pattern: Timbermaw Brawlers", 3, "Lederverarbeitung", "Respektvoll" },
	}},
})

AddInstance("factions", "zandalar", "Zandalar Tribe (Stamm der Zandalari)", "Insel Yojamba (ZG)", {}, {
	{ key = "zt_rep", name = "Stamm der Zandalari (ZG Schulter-VZ & Blutreben-Set)", info = "Kopf/Bein- & Schulter-Verzauberungen", items = {
		{ 20077, "Zandalar Signet of Might", 4, "Schulter-VZ (+30 AP)", "Ehrfürchtig" },
		{ 20076, "Zandalar Signet of Mojo", 4, "Schulter-VZ (+18 Spelldmg)", "Ehrfürchtig" },
		{ 20078, "Zandalar Signet of Serenity", 4, "Schulter-VZ (+33 Heilung)", "Ehrfürchtig" },
		{ 19764, "Pattern: Bloodvine Vest", 3, "Schneiderei (Caster BiS!)", "Respektvoll" },
		{ 19765, "Pattern: Bloodvine Leggings", 3, "Schneiderei (Caster BiS!)", "Wohlwollend" },
		{ 19766, "Pattern: Bloodvine Boots", 3, "Schneiderei (Caster BiS!)", "Freundlich" },
		{ 20011, "Recipe: Mageblood Potion", 3, "Alchemie (Healer BiS!)", "Respektvoll" },
		{ 20013, "Recipe: Living Action Potion", 3, "Alchemie (PvP/Raid!)", "Ehrfürchtig" },
	}},
})

AddInstance("factions", "cenarion_brood", "Cenarion Circle & Brood of Nozdormu", "Silithus / AQ", {}, {
	{ key = "cc_brood", name = "Zirkel des Cenarius & Brut von Nozdormu", info = "Rockfury Bracers, Earthstrike & AQ40 Ringe", items = {
		{ 21186, "Rockfury Bracers", 4, "Handgelenk · Stoff (Caster BiS!)", "CC Quest" },
		{ 21180, "Earthstrike", 4, "Schmuck (Melee/Hunter BiS!)", "CC Quest" },
		{ 21189, "Might of Cenarius", 4, "Finger (Melee)", "CC Quest" },
		{ 21205, "Signet Ring of the Bronze Dragonflight", 4, "Finger · Agi (Ehrfürchtig)", "Brood" },
		{ 21210, "Signet Ring of the Bronze Dragonflight", 4, "Finger · Spell (Ehrfürchtig)", "Brood" },
		{ 21200, "Signet Ring of the Bronze Dragonflight", 4, "Finger · Tank (Ehrfürchtig)", "Brood" },
		{ 20732, "Formula: Enchant Cloak - Greater Fire Resistance", 3, "Verzauberkunst", "Respektvoll" },
		{ 20733, "Formula: Enchant Cloak - Greater Nature Resistance", 3, "Verzauberkunst", "Ehrfürchtig" },
	}},
})

AddInstance("factions", "darkmoon", "Darkmoon Faire (Dunkelmond-Jahrmarkt)", "Elwynn / Mulgore", {}, {
	{ key = "dmf_cards", name = "Dunkelmond-Karten & Amulette", info = "Blue Dragon, Maelstrom, Heroism, Twisting Nether", items = {
		{ 19288, "Darkmoon Card: Blue Dragon", 4, "Schmuck (Healer BiS!)", "Bestien-Set" },
		{ 19289, "Darkmoon Card: Maelstrom", 4, "Schmuck (Melee)", "Elementar-Set" },
		{ 19287, "Darkmoon Card: Heroism", 4, "Schmuck (Tank/Solo)", "Kriegsfürsten" },
		{ 19290, "Darkmoon Card: Twisting Nether", 4, "Schmuck (Self-Rez)", "Portal-Set" },
		{ 19491, "Amulet of the Darkmoon", 4, "Hals (1200 Lose)", "1200 Lose" },
		{ 19426, "Orb of the Darkmoon", 4, "Hals (Caster · 1200 Lose)", "1200 Lose" },
	}},
})

-- ============================================================================
-- 7. CRAFTING & PROFESSIONS (BS, Alchemy, Enchanting, Engineering, LW, Tailoring, Cooking)
-- ============================================================================
AddModule("crafting", "Berufe & Crafting", "Interface\\Icons\\Trade_BlackSmithing", "Epische & BiS Handwerksgegenstände aller Berufe (Schmied, Alchemie, VZ, Ingi, Leder, Schneider)")

AddInstance("crafting", "craft_bs", "Blacksmithing (Schmiedekunst)", "Skill 1-300", {}, {
	{ key = "bs_epic", name = "Epische & BiS Schmiede-Gegenstände", info = "Rüstungs- & Waffenschmied", items = {
		{ 12640, "Lionheart Helm", 4, "Kopf · Platte (Fury BiS)", "300 · Craft" },
		{ 22385, "Titanic Leggings", 4, "Beine · Platte (Fury BiS!!)", "300 · Craft" },
		{ 12639, "Stronghold Gauntlets", 4, "Hände · Platte (Disarm-Immun)", "300 · Craft" },
		{ 19169, "Nightfall", 4, "2H Axt (+15% Spell-Debuff!)", "300 · Thorium" },
		{ 12784, "Arcanite Reaper", 3, "2H Axt (Kult!)", "300 · Axt" },
		{ 17193, "Sulfuron Hammer", 4, "2H Streitkolben (Sulfuras)", "300 · Thorium" },
		{ 19164, "Dark Iron Helm", 4, "Kopf · Platte (Feuer-Resi)", "300 · Thorium" },
		{ 22196, "Thick Obsidian Breastplate", 4, "Brust · Platte (AQ40)", "300 · AQ40" },
		{ 22669, "Icebane Breastplate", 4, "Brust · Platte (Frost-Resi)", "300 · Naxx" },
		{ 12641, "Invulnerable Mail", 4, "Brust · Kette", "300 · Craft" },
	}},
})

AddInstance("crafting", "craft_alch", "Alchemy (Alchemie)", "Skill 1-300", {}, {
	{ key = "alch_raid", name = "Raid-Fläschchen, Elixiere & Tränke", info = "Pflicht-Consumables für Raids", items = {
		{ 13510, "Flask of the Titans", 1, "Fläschchen (+1200 HP)", "300 · Scholo/BWL" },
		{ 13512, "Flask of Supreme Power", 1, "Fläschchen (+150 Spelldmg)", "300 · Scholo/BWL" },
		{ 13511, "Flask of Distilled Wisdom", 1, "Fläschchen (+2000 Mana)", "300 · Scholo/BWL" },
		{ 13452, "Elixir of the Mongoose", 1, "Elixier (+25 Agi, +2% Crit)", "280 · Craft" },
		{ 13454, "Greater Arcane Elixir", 1, "Elixier (+35 Spelldmg)", "285 · Craft" },
		{ 20007, "Mageblood Potion", 1, "Trank (+12 Mp5)", "275 · Zandalar" },
		{ 13444, "Major Mana Potion", 1, "Manatrank", "295 · Craft" },
		{ 13457, "Greater Fire Protection Potion", 1, "Feuerschutztrank", "290 · Craft" },
		{ 13458, "Greater Nature Protection Potion", 1, "Naturschutztrank", "290 · Craft" },
		{ 13459, "Greater Shadow Protection Potion", 1, "Schattenschutztrank", "290 · Craft" },
		{ 13456, "Greater Frost Protection Potion", 1, "Frostschutztrank", "290 · Craft" },
		{ 3387, "Limited Invulnerability Potion", 1, "LIP (6s Physisch Immun)", "250 · Craft" },
		{ 5634, "Free Action Potion", 1, "FAP (30s Stun-Immun)", "150 · Craft" },
	}},
})

AddInstance("crafting", "craft_ench", "Enchanting (Verzauberkunst)", "Skill 1-300", {}, {
	{ key = "ench_bis", name = "BiS Verzauberungs-Formeln", info = "Waffen, Brust, Armschienen & Umhang", items = {
		{ 16252, "Formula: Enchant Weapon - Crusader", 3, "Waffe: Kreuzfahrer (Melee BiS)", "300 · Drop" },
		{ 18259, "Formula: Enchant Weapon - Spell Power (+30)", 3, "Waffe: +30 Zaubermacht", "300 · MC" },
		{ 18260, "Formula: Enchant Weapon - Healing Power (+55)", 3, "Waffe: +55 Heilung", "300 · MC" },
		{ 19445, "Formula: Enchant Weapon - Agility (+15)", 3, "Waffe: +15 Beweglichkeit", "290 · Timbermaw" },
		{ 16253, "Formula: Enchant Chest - Greater Stats (+4)", 3, "Brust: +4 Alle Werte", "300 · World Drop" },
		{ 19447, "Formula: Enchant Bracer - Healing Power (+24)", 4, "Armschienen: +24 Heilung", "300 · Thorium" },
		{ 20726, "Formula: Enchant Gloves - Threat", 4, "Hände: +2% Bedrohung (Tank)", "300 · AQ40" },
		{ 20729, "Formula: Enchant Gloves - Fire Power (+20)", 4, "Hände: +20 Feuermacht", "300 · AQ40" },
		{ 20728, "Formula: Enchant Gloves - Frost Power (+20)", 4, "Hände: +20 Frostmacht", "300 · AQ40" },
		{ 20727, "Formula: Enchant Gloves - Shadow Power (+20)", 4, "Hände: +20 Schattenmacht", "300 · AQ40" },
		{ 20731, "Formula: Enchant Gloves - Superior Agility (+15)", 4, "Hände: +15 Beweglichkeit", "300 · AQ40" },
	}},
})

AddInstance("crafting", "craft_eng", "Engineering (Ingenieurskunst)", "Skill 1-300", {}, {
	{ key = "eng_bis", name = "Raid- & PvP-Gadgets (Ingi Pflicht!)", info = "Sapper, Battle Chicken, Scope & Force Reactive Disk", items = {
		{ 10646, "Goblin Sapper Charge", 1, "AoE Sprengladung (Raid BiS!)", "205 · Goblin" },
		{ 10725, "Gnomish Battle Chicken", 2, "Schmuck (+5% Melee Haste!)", "230 · Gnomish" },
		{ 18168, "Force Reactive Disk", 4, "Schild (AoE Tank BiS!)", "300 · MC" },
		{ 18283, "Biznicks 247x128 Accurascope", 4, "Zielfernrohr (+3% Hit!)", "300 · MC" },
		{ 18232, "Field Repair Bot 74A", 1, "Reparaturbot (Raid)", "300 · BRD" },
		{ 18587, "Goblin Jumper Cables XL", 2, "Wiederbelebung (Ingi)", "265 · BRD" },
		{ 15993, "Thorium Grenade", 1, "Granate (AoE Stun)", "260 · Craft" },
		{ 10588, "Goblin Rocket Helmet", 3, "Kopf (PvP Charge)", "235 · Goblin" },
		{ 10577, "Goblin Mortar", 3, "Schmuck (AoE Stun)", "205 · Goblin" },
		{ 16022, "Arcanite Dragonling", 3, "Schmuck (Feuer-Debuff!)", "300 · Craft" },
	}},
})

AddInstance("crafting", "craft_lw", "Leatherworking (Lederverarbeitung)", "Skill 1-300", {}, {
	{ key = "lw_bis", name = "Epische & Pre-BiS Lederverarbeitung", info = "Teufelssaurier, Hide of the Wild & Corehound", items = {
		{ 15062, "Devilsaur Leggings", 3, "Beine · Leder (Set Pre-BiS!)", "300 · Craft" },
		{ 15063, "Devilsaur Gauntlets", 3, "Hände · Leder (Set Pre-BiS!)", "300 · Craft" },
		{ 18510, "Hide of the Wild", 4, "Umhang (Healer BiS!!)", "300 · DM Nord" },
		{ 18511, "Shifting Cloak", 4, "Umhang (Melee/Tank)", "300 · DM Nord" },
		{ 16982, "Corehound Boots", 4, "Füße · Leder (Feuer-Resi)", "300 · Thorium" },
		{ 19163, "Molten Belt", 4, "Taille · Leder", "300 · Thorium" },
		{ 19162, "Corehound Belt", 4, "Taille · Leder (Healer)", "300 · Thorium" },
		{ 15050, "Black Dragonscale Breastplate", 3, "Brust · Kette (Set)", "290 · Craft" },
		{ 22759, "Polar Tunic", 4, "Brust · Leder (Frost-Resi)", "300 · Naxx" },
	}},
})

AddInstance("crafting", "craft_tailor", "Tailoring (Schneiderei)", "Skill 1-300", {}, {
	{ key = "tailor_bis", name = "Epische & BiS Schneiderei", info = "Archmage, Truefaith, Void & Blutreben-Set", items = {
		{ 14152, "Robe of the Archmage", 4, "Brust · Stoff (Mage BiS!)", "300 · LBRS", "MAGE" },
		{ 14154, "Truefaith Vestments", 4, "Brust · Stoff (Priest BiS!)", "300 · Strat", "PRIEST" },
		{ 14153, "Robe of the Void", 4, "Brust · Stoff (Warlock)", "300 · Scholo", "WARLOCK" },
		{ 19682, "Bloodvine Vest", 3, "Brust · Stoff (Caster BiS!!)", "300 · ZG" },
		{ 19683, "Bloodvine Leggings", 3, "Beine · Stoff (Caster BiS!!)", "300 · ZG" },
		{ 19684, "Bloodvine Boots", 3, "Füße · Stoff (Caster BiS!!)", "300 · ZG" },
		{ 19156, "Flarecore Robe", 4, "Brust · Stoff (Feuer-Resi)", "300 · Thorium" },
		{ 14155, "Mooncloth Bag", 2, "16-Platz Tasche", "300 · Craft" },
		{ 21341, "Bottomless Bag", 4, "18-Platz Tasche", "300 · World Drop" },
		{ 22652, "Glacial Vest", 4, "Brust · Stoff (Frost-Resi)", "300 · Naxx" },
	}},
})

AddInstance("crafting", "craft_cook", "Cooking & First Aid (Kochkunst & Erste Hilfe)", "Skill 1-300", {}, {
	{ key = "cook_raid", name = "Raid Buff-Food & Verbände", info = "Buff-Food für Melee, Caster & Healer", items = {
		{ 20452, "Smoked Desert Dumplings", 1, "+20 Stärke (Melee BiS!)", "285 · Silithus" },
		{ 13928, "Grilled Squid", 1, "+10 Beweglichkeit (Agi BiS!)", "240 · Winter" },
		{ 13931, "Nightfin Soup", 1, "+8 Mp5 (Healer/Caster BiS!)", "250 · Nacht" },
		{ 18254, "Runn Tum Tuber Surprise", 1, "+10 Intelligenz (Caster)", "275 · DM Ost" },
		{ 21023, "Dirge's Kickin' Chimaerok Chops", 1, "+25 Ausdauer (Tank BiS!)", "300 · AQ Quest" },
		{ 6657, "Savory Deviate Delight", 1, "Pirat / Ninja Verwandlung!", "85 · Barrens" },
		{ 14530, "Heavy Runecloth Bandage", 1, "2000 Heilung (Erste Hilfe)", "290 · Erste Hilfe" },
	}},
})

-- ============================================================================
-- O(1) REVERSE INDEX BUILDER & ZONE RESOLVER
-- ============================================================================
function PluribusHiveAtlasLootData:BuildIndex()
	if self.indexed then return end
	self.indexed = true
	self.itemSources = {}
	local instCount, pageCount, entryCount, uniqueCount = 0, 0, 0, 0

	for _, modKey in ipairs(self.MODULE_ORDER) do
		local mod = self.MODULES[modKey]
		if mod then
			for _, instKey in ipairs(mod.instanceOrder) do
				local inst = mod.instances[instKey]
				if inst then
					instCount = instCount + 1
					for _, page in ipairs(inst.pages or {}) do
						pageCount = pageCount + 1
						for _, tup in ipairs(page.items or {}) do
							local itemID = tonumber(tup[1])
							if itemID and itemID > 0 then
								entryCount = entryCount + 1
								if not self.itemSources[itemID] then
									self.itemSources[itemID] = {}
									uniqueCount = uniqueCount + 1
								end
								table.insert(self.itemSources[itemID], {
									moduleKey = modKey,
									moduleName = mod.name,
									instKey = instKey,
									instName = inst.name,
									bossKey = page.key,
									bossName = page.name,
									fallbackName = tup[2],
									quality = tup[3] or 3,
									slot = tup[4] or "",
									dropRate = tup[5] or "",
									classToken = tup[6],
								})
							end
						end
					end
				end
			end
		end
	end

	self.stats = {
		instances = instCount,
		pages = pageCount,
		entries = entryCount,
		uniqueItems = uniqueCount,
	}
end

function PluribusHiveAtlasLootData:GetItemSources(itemID)
	if not self.indexed then self:BuildIndex() end
	itemID = tonumber(itemID)
	if not itemID or itemID <= 0 then return nil end
	return self.itemSources[itemID]
end

function PluribusHiveAtlasLootData:FindInstanceForZone(zoneName)
	if type(zoneName) ~= "string" or zoneName == "" then return nil, nil end
	local low = zoneName:lower():gsub("^%s+", ""):gsub("%s+$", "")
	local exact = self.ZONE_ALIASES[low]
	if exact then return exact.moduleKey, exact.instKey end
	for alias, target in pairs(self.ZONE_ALIASES) do
		if #alias >= 4 and (low:find(alias, 1, true) or alias:find(low, 1, true)) then
			return target.moduleKey, target.instKey
		end
	end
	return nil, nil
end

function PluribusHiveAtlasLootData:GetCounts()
	if not self.indexed then self:BuildIndex() end
	return self.stats
end

return PluribusHiveAtlasLootData
