-- PluribusHive Forever Suite Database (WoW Classic 1.12–1.15 & Warcraft Forever 1.60.1)
-- Complete curated datasets for ALL 5 "... Forever" addons:
--   1. Shortest Path Forever  -> Nearby Services (Vendors, Repair, Trainers, Inns, Banks, AH, Flight, Mail, Dungeons)
--   2. SkillUp Forever        -> Optimal 1-300 Leveling Guides for all 8 crafting & secondary professions
--   3. Adventure Guide Forever-> 1-60 Zone Story Chapters (with Classic Quest IDs) & Class Quest Roadmaps
--   4. GearQuest Forever      -> 1-60 Slot-by-Slot Top Upgrades across all Roles/Classes with Boss/Quest/Zone sources
--   5. Gathering Guide Forever-> 1-300 Herbalism, Mining & Fishing Zone Brackets with Item IDs for live GPH
-- Strict Lua 5.1, zero CLEU, 100% Blizzard-taint-free.

PluribusHiveForeverData = {}
_G.PluribusHiveForeverData = PluribusHiveForeverData

-- ============================================================================
-- 1. SHORTEST PATH FOREVER: NEARBY SERVICES DATABASE
-- ============================================================================
PluribusHiveForeverData.SERVICE_KINDS = {
	{ id = "ALL",     label = "Alle Dienste" },
	{ id = "REPAIR",  label = "Reparatur / Händler" },
	{ id = "TRAINER", label = "Lehrer (Klasse/Beruf)" },
	{ id = "INN",     label = "Gasthaus (Ruhestein)" },
	{ id = "BANK",    label = "Bank" },
	{ id = "AH",      label = "Auktionshaus" },
	{ id = "FLIGHT",  label = "Flugmeister" },
	{ id = "MAIL",    label = "Briefkasten" },
	{ id = "DUNGEON", label = "Dungeon-Eingang" },
}

PluribusHiveForeverData.SERVICES = {
	-- Stormwind City (Alliance)
	{ kind = "AH",      faction = "Alliance", name = "Auktionshaus Sturmwind",        zone = "Stormwind City", x = 53.6, y = 59.7 },
	{ kind = "BANK",    faction = "Alliance", name = "Bank von Sturmwind",            zone = "Stormwind City", x = 57.1, y = 72.8 },
	{ kind = "FLIGHT",  faction = "Alliance", name = "Dungar Longdrink (Greifen)",    zone = "Stormwind City", x = 66.3, y = 62.1 },
	{ kind = "INN",     faction = "Alliance", name = "Die Goldene Rose (Gasthaus)",   zone = "Stormwind City", x = 52.8, y = 65.7 },
	{ kind = "MAIL",    faction = "Alliance", name = "Briefkasten Handelsdistrikt",   zone = "Stormwind City", x = 56.1, y = 65.4 },
	{ kind = "REPAIR",  faction = "Alliance", name = "Marda Weller (Waffen/Rep.)",    zone = "Stormwind City", x = 57.5, y = 57.1 },
	{ kind = "TRAINER", faction = "Alliance", name = "Klassen- & Berufslehrer SW",    zone = "Stormwind City", x = 74.2, y = 37.5 },
	{ kind = "DUNGEON", faction = "Alliance", name = "Das Verlies (Lv 22-30)",        zone = "Stormwind City", x = 42.3, y = 59.2 },
	-- Ironforge (Alliance)
	{ kind = "AH",      faction = "Alliance", name = "Auktionshaus Eisenschmiede",    zone = "Ironforge",      x = 23.8, y = 71.8 },
	{ kind = "BANK",    faction = "Alliance", name = "Bank von Eisenschmiede",        zone = "Ironforge",      x = 35.6, y = 60.7 },
	{ kind = "FLIGHT",  faction = "Alliance", name = "Gryth Thurden (Greifen)",       zone = "Ironforge",      x = 55.5, y = 47.7 },
	{ kind = "INN",     faction = "Alliance", name = "Steinfeuertaverne",             zone = "Ironforge",      x = 18.2, y = 51.4 },
	{ kind = "MAIL",    faction = "Alliance", name = "Briefkasten Das Commons",       zone = "Ironforge",      x = 33.4, y = 65.2 },
	{ kind = "REPAIR",  faction = "Alliance", name = "Große Schmiede (Reparatur)",    zone = "Ironforge",      x = 50.8, y = 42.8 },
	{ kind = "TRAINER", faction = "Alliance", name = "Halle der Waffen / Magie (IF)", zone = "Ironforge",      x = 65.9, y = 88.4 },
	-- Darnassus (Alliance)
	{ kind = "AH",      faction = "Alliance", name = "Auktionshaus Darnassus",        zone = "Darnassus",      x = 56.4, y = 52.8 },
	{ kind = "BANK",    faction = "Alliance", name = "Bank von Darnassus",            zone = "Darnassus",      x = 40.4, y = 43.2 },
	{ kind = "INN",     faction = "Alliance", name = "Gasthaus Handwerkerterrasse",   zone = "Darnassus",      x = 67.4, y = 15.6 },
	{ kind = "REPAIR",  faction = "Alliance", name = "Kriegerterrasse Reparatur",     zone = "Darnassus",      x = 57.8, y = 46.5 },
	{ kind = "FLIGHT",  faction = "Alliance", name = "Vesprystus (Rut'theran)",       zone = "Teldrassil",     x = 58.4, y = 94.0 },
	-- Elwynn / Westfall / Duskwood / Wetlands
	{ kind = "INN",     faction = "Alliance", name = "Gasthaus Goldhain",             zone = "Elwynn Forest",  x = 43.8, y = 65.8 },
	{ kind = "REPAIR",  faction = "Alliance", name = "Schmied Argus (Goldhain)",      zone = "Elwynn Forest",  x = 41.7, y = 65.6 },
	{ kind = "FLIGHT",  faction = "Alliance", name = "Thor (Späherkuppe)",            zone = "Westfall",       x = 56.6, y = 52.6 },
	{ kind = "DUNGEON", faction = "Neutral",  name = "Todesminen (Lv 17-24)",         zone = "Westfall",       x = 42.5, y = 71.7 },
	{ kind = "FLIGHT",  faction = "Alliance", name = "Felicia Maline (Dunkelhain)",   zone = "Duskwood",       x = 77.5, y = 44.3 },
	{ kind = "INN",     faction = "Alliance", name = "Scharlachroter Rabe (Duskwood)",zone = "Duskwood",       x = 73.8, y = 44.4 },
	{ kind = "FLIGHT",  faction = "Alliance", name = "Shellei Brondir (Menethil)",    zone = "Wetlands",       x = 9.5,  y = 59.7 },
	{ kind = "FLIGHT",  faction = "Alliance", name = "Caylais Mondfeder (Auberdine)", zone = "Darkshore",      x = 36.3, y = 45.6 },
	-- Orgrimmar (Horde)
	{ kind = "AH",      faction = "Horde",    name = "Auktionshaus Orgrimmar",        zone = "Orgrimmar",      x = 55.8, y = 64.7 },
	{ kind = "BANK",    faction = "Horde",    name = "Bank von Orgrimmar",            zone = "Orgrimmar",      x = 49.6, y = 69.2 },
	{ kind = "FLIGHT",  faction = "Horde",    name = "Doras (Windreiter)",            zone = "Orgrimmar",      x = 45.2, y = 63.9 },
	{ kind = "INN",     faction = "Horde",    name = "Gasthaus Tal der Stärke",       zone = "Orgrimmar",      x = 54.1, y = 68.4 },
	{ kind = "MAIL",    faction = "Horde",    name = "Briefkasten Tal der Stärke",    zone = "Orgrimmar",      x = 51.2, y = 70.6 },
	{ kind = "REPAIR",  faction = "Horde",    name = "Zendo'jian / Schmiede OG",      zone = "Orgrimmar",      x = 81.4, y = 21.8 },
	{ kind = "TRAINER", faction = "Horde",    name = "Tal der Ehre / Geister Lehrer", zone = "Orgrimmar",      x = 75.2, y = 34.2 },
	{ kind = "DUNGEON", faction = "Horde",    name = "Flammenschlund (Lv 13-18)",      zone = "Orgrimmar",      x = 52.8, y = 49.0 },
	-- Undercity (Horde)
	{ kind = "AH",      faction = "Horde",    name = "Auktionshaus Unterstadt",       zone = "Undercity",      x = 61.2, y = 38.4 },
	{ kind = "BANK",    faction = "Horde",    name = "Bank von Unterstadt",           zone = "Undercity",      x = 66.0, y = 45.2 },
	{ kind = "FLIGHT",  faction = "Horde",    name = "Michael Garrett (Flederm.)",    zone = "Undercity",      x = 63.3, y = 48.5 },
	{ kind = "INN",     faction = "Horde",    name = "Gasthaus Handelsviertel UC",    zone = "Undercity",      x = 67.6, y = 38.2 },
	{ kind = "REPAIR",  faction = "Horde",    name = "Kriegsviertel Reparatur UC",    zone = "Undercity",      x = 58.6, y = 89.4 },
	-- Thunder Bluff (Horde)
	{ kind = "AH",      faction = "Horde",    name = "Auktionshaus Donnerfels",       zone = "Thunder Bluff",  x = 40.4, y = 51.6 },
	{ kind = "BANK",    faction = "Horde",    name = "Bank von Donnerfels",           zone = "Thunder Bluff",  x = 47.4, y = 58.6 },
	{ kind = "FLIGHT",  faction = "Horde",    name = "Tal (Windreiter TB)",           zone = "Thunder Bluff",  x = 47.0, y = 49.8 },
	{ kind = "INN",     faction = "Horde",    name = "Gasthaus Donnerfels",           zone = "Thunder Bluff",  x = 45.8, y = 64.4 },
	-- Barrens / Crossroads / Neutral Hubs
	{ kind = "FLIGHT",  faction = "Horde",    name = "Devrak (Das Wegekreuz)",        zone = "The Barrens",    x = 51.5, y = 30.3 },
	{ kind = "INN",     faction = "Horde",    name = "Gasthaus Wegekreuz",            zone = "The Barrens",    x = 52.0, y = 29.9 },
	{ kind = "DUNGEON", faction = "Neutral",  name = "Höhlen des Wehklagens (17-24)", zone = "The Barrens",    x = 46.2, y = 35.8 },
	{ kind = "FLIGHT",  faction = "Neutral",  name = "Bragok (Ratschet)",             zone = "The Barrens",    x = 63.1, y = 37.2 },
	{ kind = "BANK",    faction = "Neutral",  name = "Goblin-Bank Ratschet",          zone = "The Barrens",    x = 62.6, y = 37.4 },
	{ kind = "AH",      faction = "Neutral",  name = "Neutrales AH Beutebucht",       zone = "Stranglethorn Vale", x = 26.8, y = 76.4 },
	{ kind = "BANK",    faction = "Neutral",  name = "Goblin-Bank Beutebucht",        zone = "Stranglethorn Vale", x = 26.6, y = 76.4 },
	{ kind = "INN",     faction = "Neutral",  name = "Zum Salzigen Seemann (BB)",     zone = "Stranglethorn Vale", x = 27.0, y = 77.2 },
	{ kind = "FLIGHT",  faction = "Neutral",  name = "Flugmeister Beutebucht",        zone = "Stranglethorn Vale", x = 27.5, y = 77.7 },
	{ kind = "AH",      faction = "Neutral",  name = "Neutrales AH Gadgetzan",        zone = "Tanaris",        x = 52.1, y = 27.9 },
	{ kind = "BANK",    faction = "Neutral",  name = "Goblin-Bank Gadgetzan",         zone = "Tanaris",        x = 52.3, y = 28.9 },
	{ kind = "INN",     faction = "Neutral",  name = "Gasthaus Gadgetzan",            zone = "Tanaris",        x = 52.5, y = 27.9 },
	{ kind = "FLIGHT",  faction = "Neutral",  name = "Flugmeister Gadgetzan",         zone = "Tanaris",        x = 51.0, y = 29.3 },
	{ kind = "INN",     faction = "Neutral",  name = "Kapelle d. hoffnungsv. Lichts", zone = "Eastern Plaguelands", x = 81.6, y = 59.8 },
	{ kind = "REPAIR",  faction = "Neutral",  name = "Argentumdämmerung Reparatur",   zone = "Eastern Plaguelands", x = 81.4, y = 59.6 },
	{ kind = "FLIGHT",  faction = "Neutral",  name = "Flugmeister Kapelle (EPL)",     zone = "Eastern Plaguelands", x = 81.6, y = 59.3 },
	{ kind = "INN",     faction = "Neutral",  name = "Gasthaus Ewige Warte",          zone = "Winterspring",   x = 61.3, y = 38.8 },
	-- Iconic Dungeon & Raid Entrances (Neutral)
	{ kind = "DUNGEON", faction = "Neutral",  name = "Burg Schattenfang (Lv 22-30)",  zone = "Silverpine Forest", x = 42.6, y = 67.8 },
	{ kind = "DUNGEON", faction = "Neutral",  name = "Tiefschwarze Grotte (24-32)",   zone = "Ashenvale",      x = 14.5, y = 14.2 },
	{ kind = "DUNGEON", faction = "Neutral",  name = "Gnomeregan (Lv 29-38)",         zone = "Dun Morogh",     x = 24.4, y = 39.8 },
	{ kind = "DUNGEON", faction = "Neutral",  name = "Scharlachrotes Kloster (30-42)",zone = "Tirisfal Glades",x = 85.3, y = 32.2 },
	{ kind = "DUNGEON", faction = "Neutral",  name = "Uldaman (Lv 40-48)",            zone = "Badlands",       x = 42.5, y = 13.5 },
	{ kind = "DUNGEON", faction = "Neutral",  name = "Zul'Farrak (Lv 44-50)",         zone = "Tanaris",        x = 38.7, y = 20.0 },
	{ kind = "DUNGEON", faction = "Neutral",  name = "Maraudon (Lv 46-54)",           zone = "Desolace",       x = 29.1, y = 62.5 },
	{ kind = "DUNGEON", faction = "Neutral",  name = "Versunkener Tempel (Lv 50-55)", zone = "Swamp of Sorrows", x = 70.0, y = 53.6 },
	{ kind = "DUNGEON", faction = "Neutral",  name = "Schwarzfels (BRD/LBRS/UBRS/MC)",zone = "Burning Steppes",x = 29.4, y = 38.2 },
	{ kind = "DUNGEON", faction = "Neutral",  name = "Düsterbruch (Lv 56-60)",        zone = "Feralas",        x = 59.2, y = 44.8 },
	{ kind = "DUNGEON", faction = "Neutral",  name = "Scholomance (Lv 58-60)",        zone = "Western Plaguelands", x = 69.4, y = 72.8 },
	{ kind = "DUNGEON", faction = "Neutral",  name = "Stratholme (Lv 58-60)",         zone = "Eastern Plaguelands", x = 31.2, y = 15.8 },
	{ kind = "DUNGEON", faction = "Neutral",  name = "Onyxias Hort (Raid 40)",        zone = "Dustwallow Marsh", x = 52.8, y = 76.2 },
	{ kind = "DUNGEON", faction = "Neutral",  name = "Zul'Gurub (Raid 20)",           zone = "Stranglethorn Vale", x = 52.2, y = 17.5 },
	{ kind = "DUNGEON", faction = "Neutral",  name = "Ahn'Qiraj Tore (AQ20/AQ40)",    zone = "Silithus",       x = 28.6, y = 92.4 },
}

-- ============================================================================
-- 2. SKILLUP FOREVER: OPTIMAL 1-300 CLASSIC PROFESSION LEVELING GUIDES
-- ============================================================================
PluribusHiveForeverData.SKILLUP_PROFS = {
	{ id = "Alchemy",        label = "Alchemie",       de = "Alchemie" },
	{ id = "Blacksmithing",  label = "Schmiedekunst",  de = "Schmiedekunst" },
	{ id = "Enchanting",     label = "Verzauberkunst", de = "Verzauberkunst" },
	{ id = "Engineering",    label = "Ingenieurskunst",de = "Ingenieurskunst" },
	{ id = "Leatherworking", label = "Lederverarbeitung", de = "Lederverarbeitung" },
	{ id = "Tailoring",      label = "Schneiderei",    de = "Schneiderei" },
	{ id = "Cooking",        label = "Kochkunst",      de = "Kochkunst" },
	{ id = "First Aid",      label = "Erste Hilfe",    de = "Erste Hilfe" },
}

-- Each step: minSkill, maxSkill, recipe, orange, yellow, green, gray, crafts, mats = { {id, name, qtyPerCraft} }, note
PluribusHiveForeverData.SKILLUP_GUIDES = {
	Alchemy = {
		{ min = 1,   max = 60,  recipe = "Schwacher Heiltrank",            orange = 1,   yellow = 55,  green = 75,  gray = 95,  crafts = 65,  mats = { { id = 2447, name = "Friedensblume", qty = 1 }, { id = 765, name = "Silberblatt", qty = 1 }, { id = 3371, name = "Leere Phiole", qty = 1 } }, note = "Lehrer (1)" },
		{ min = 60,  max = 110, recipe = "Geringer Heiltrank",             orange = 55,  yellow = 110, green = 130, gray = 150, crafts = 55,  mats = { { id = 118, name = "Schwacher Heiltrank", qty = 1 }, { id = 2450, name = "Wilddornrose", qty = 1 } }, note = "Nutzt Tränke aus Schritt 1!" },
		{ min = 110, max = 140, recipe = "Heiltrank",                      orange = 110, yellow = 140, green = 160, gray = 180, crafts = 35,  mats = { { id = 2453, name = "Beulengras", qty = 1 }, { id = 2450, name = "Wilddornrose", qty = 1 }, { id = 3372, name = "Verbleite Phiole", qty = 1 } }, note = "Geselle (75)" },
		{ min = 140, max = 155, recipe = "Geringer Manatrank",             orange = 120, yellow = 150, green = 170, gray = 190, crafts = 20,  mats = { { id = 785, name = "Maguskönigskraut", qty = 1 }, { id = 3820, name = "Würgetang", qty = 1 }, { id = 3371, name = "Leere Phiole", qty = 1 } }, note = "Günstige Brücke bis 155" },
		{ min = 155, max = 185, recipe = "Großer Heiltrank",               orange = 155, yellow = 185, green = 205, gray = 225, crafts = 35,  mats = { { id = 3357, name = "Lebenswurz", qty = 1 }, { id = 3356, name = "Königsblut", qty = 1 }, { id = 3372, name = "Verbleite Phiole", qty = 1 } }, note = "Experte (150)" },
		{ min = 185, max = 210, recipe = "Elixier der Beweglichkeit",      orange = 185, yellow = 210, green = 230, gray = 250, crafts = 30,  mats = { { id = 3820, name = "Würgetang", qty = 1 }, { id = 3821, name = "Golddorn", qty = 1 }, { id = 3372, name = "Verbleite Phiole", qty = 1 } }, note = "Verkauft sich gut im AH" },
		{ min = 210, max = 215, recipe = "Elixier der großen Verteidigung",orange = 195, yellow = 215, green = 235, gray = 255, crafts = 8,   mats = { { id = 3355, name = "Wildstahlblume", qty = 1 }, { id = 3821, name = "Golddorn", qty = 1 }, { id = 3372, name = "Verbleite Phiole", qty = 1 } }, note = "Schnell bis 215" },
		{ min = 215, max = 230, recipe = "Überragender Heiltrank",         orange = 215, yellow = 245, green = 265, gray = 285, crafts = 18,  mats = { { id = 8838, name = "Sonnengras", qty = 1 }, { id = 3358, name = "Khadgars Schnurrbart", qty = 1 }, { id = 8925, name = "Kristallphiole", qty = 1 } }, note = "Fachmann ab 225" },
		{ min = 230, max = 250, recipe = "Elixier der Untotenentdeckung",  orange = 230, yellow = 255, green = 275, gray = 295, crafts = 24,  mats = { { id = 8839, name = "Arthas' Tränen", qty = 1 }, { id = 8925, name = "Kristallphiole", qty = 1 } }, note = "Sehr billiges Kraut!" },
		{ min = 250, max = 265, recipe = "Elixier der großen Beweglichkeit",orange = 240,yellow = 265, green = 285, gray = 305, crafts = 20,  mats = { { id = 8838, name = "Sonnengras", qty = 1 }, { id = 3821, name = "Golddorn", qty = 1 }, { id = 8925, name = "Kristallphiole", qty = 1 } }, note = "Hoher AH-Wiederverkauf" },
		{ min = 265, max = 285, recipe = "Überragender Manatrank",         orange = 260, yellow = 285, green = 305, gray = 325, crafts = 25,  mats = { { id = 8838, name = "Sonnengras", qty = 2 }, { id = 8839, name = "Blindkraut", qty = 2 }, { id = 8925, name = "Kristallphiole", qty = 1 } }, note = "Händler-Rezept (Schlingendorntal/EPL)" },
		{ min = 285, max = 300, recipe = "Erheblicher Heiltrank",          orange = 275, yellow = 295, green = 310, gray = 325, crafts = 22,  mats = { { id = 13464, name = "Goldener Sansam", qty = 2 }, { id = 13465, name = "Bergsilbersalbei", qty = 1 }, { id = 8925, name = "Kristallphiole", qty = 1 } }, note = "Raid-Trank (Winterspring Händler)" },
	},
	Blacksmithing = {
		{ min = 1,   max = 30,  recipe = "Rauer Wetzstein",                orange = 1,   yellow = 25,  green = 45,  gray = 65,  crafts = 35,  mats = { { id = 2835, name = "Rauer Stein", qty = 1 } }, note = "Lehrer" },
		{ min = 30,  max = 65,  recipe = "Rauer Schleifstein",             orange = 25,  yellow = 60,  green = 80,  gray = 100, crafts = 40,  mats = { { id = 2835, name = "Rauer Stein", qty = 2 } }, note = "Aufheben für spätere Schritte" },
		{ min = 65,  max = 75,  recipe = "Grober Wetzstein",               orange = 65,  yellow = 85,  green = 105, gray = 125, crafts = 12,  mats = { { id = 2836, name = "Grober Stein", qty = 1 } }, note = "Geselle" },
		{ min = 75,  max = 90,  recipe = "Grober Schleifstein",            orange = 75,  yellow = 95,  green = 115, gray = 135, crafts = 20,  mats = { { id = 2836, name = "Grober Stein", qty = 2 } }, note = "Aufheben!" },
		{ min = 90,  max = 100, recipe = "Runenverzierte Kupferstulpen",   orange = 90,  yellow = 110, green = 130, gray = 150, crafts = 12,  mats = { { id = 2840, name = "Kupferbarren", qty = 8 }, { id = 3470, name = "Rauer Schleifstein", qty = 2 } }, note = "Verbraucht Schleifsteine" },
		{ min = 100, max = 125, recipe = "Raue Bronzeschultern",           orange = 110, yellow = 130, green = 150, gray = 170, crafts = 28,  mats = { { id = 2841, name = "Bronzebarren", qty = 5 }, { id = 3478, name = "Grober Schleifstein", qty = 1 } }, note = "Sehr konstant" },
		{ min = 125, max = 150, recipe = "Schwerer Schleifstein",          orange = 125, yellow = 150, green = 170, gray = 190, crafts = 35,  mats = { { id = 2838, name = "Schwerer Stein", qty = 3 } }, note = "Aufheben bis 200!" },
		{ min = 150, max = 165, recipe = "Goldene Rute / Grüne Eisenbeine",orange = 150, yellow = 175, green = 195, gray = 215, crafts = 18,  mats = { { id = 3575, name = "Eisenbarren", qty = 8 }, { id = 3486, name = "Schwerer Schleifstein", qty = 1 } }, note = "Experte (150)" },
		{ min = 165, max = 200, recipe = "Grüne Eisenarmschienen",         orange = 165, yellow = 190, green = 210, gray = 230, crafts = 40,  mats = { { id = 3575, name = "Eisenbarren", qty = 6 }, { id = 2605, name = "Grüner Farbstoff", qty = 1 } }, note = "Farbstoff beim Händler" },
		{ min = 200, max = 215, recipe = "Robuster Schleifstein",          orange = 200, yellow = 215, green = 230, gray = 245, crafts = 20,  mats = { { id = 7912, name = "Robuster Stein", qty = 4 } }, note = "Aufheben für Mithril!" },
		{ min = 215, max = 250, recipe = "Schwere Mithrilhandschuhe",      orange = 215, yellow = 240, green = 260, gray = 280, crafts = 40,  mats = { { id = 3860, name = "Mithrilbarren", qty = 6 }, { id = 4338, name = "Magierstoff", qty = 4 } }, note = "Fachmann ab 225" },
		{ min = 250, max = 275, recipe = "Verdichteter Wetzstein",         orange = 250, yellow = 270, green = 285, gray = 300, crafts = 30,  mats = { { id = 12365, name = "Verdichteter Stein", qty = 1 } }, note = "Sehr günstig bis 275!" },
		{ min = 275, max = 300, recipe = "Imperiale Plattenarmschienen",   orange = 275, yellow = 295, green = 310, gray = 325, crafts = 30,  mats = { { id = 12359, name = "Thoriumbarren", qty = 12 } }, note = "Pläne in Gadgetzan (Quest)" },
	},
	Enchanting = {
		{ min = 1,   max = 50,  recipe = "Entzaubern / Runenverz. Kupferrute", orange = 1, yellow = 45, green = 60, gray = 75, crafts = 45, mats = { { id = 10940, name = "Seltsamer Staub", qty = 1 } }, note = "Entzaubern skillt bis 50 kostenlos!" },
		{ min = 50,  max = 90,  recipe = "Armschiene - Schwache Gesundheit",   orange = 1, yellow = 75, green = 95, gray = 115, crafts = 45, mats = { { id = 10940, name = "Seltsamer Staub", qty = 1 } }, note = "Geselle" },
		{ min = 90,  max = 105, recipe = "Armschiene - Schwache Ausdauer",     orange = 50, yellow = 95, green = 115, gray = 135, crafts = 20, mats = { { id = 10940, name = "Seltsamer Staub", qty = 3 } }, note = "Staub-effizient" },
		{ min = 105, max = 135, recipe = "Armschiene - Geringe Ausdauer",      orange = 110, yellow = 135, green = 155, gray = 175, crafts = 35, mats = { { id = 11083, name = "Seelenstaub", qty = 2 } }, note = "Experte ab 125" },
		{ min = 135, max = 155, recipe = "Armschiene - Geringe Stärke",        orange = 140, yellow = 160, green = 180, gray = 200, crafts = 22, mats = { { id = 11083, name = "Seelenstaub", qty = 2 } }, note = "Günstig mit Seelenstaub" },
		{ min = 155, max = 185, recipe = "Armschiene - Willenskraft",          orange = 165, yellow = 185, green = 205, gray = 225, crafts = 35, mats = { { id = 11134, name = "Geringe Mystikeressenz", qty = 1 } }, note = "Stabil bis 185" },
		{ min = 185, max = 220, recipe = "Armschiene - Stärke",                orange = 180, yellow = 210, green = 230, gray = 250, crafts = 40, mats = { { id = 11137, name = "Visionsstaub", qty = 1 } }, note = "Sehr billig!" },
		{ min = 220, max = 245, recipe = "Umhang - Große Verteidigung",        orange = 205, yellow = 235, green = 255, gray = 275, crafts = 30, mats = { { id = 11137, name = "Visionsstaub", qty = 3 } }, note = "Fachmann in Uldaman (Annora)" },
		{ min = 245, max = 265, recipe = "Armschiene - Große Stärke",          orange = 240, yellow = 265, green = 285, gray = 305, crafts = 24, mats = { { id = 11176, name = "Traumstaub", qty = 2 }, { id = 11175, name = "Große Netheressenz", qty = 1 } }, note = "Gute Raid-Stufe" },
		{ min = 265, max = 290, recipe = "Schild - Große Ausdauer",            orange = 265, yellow = 285, green = 300, gray = 315, crafts = 30, mats = { { id = 11176, name = "Traumstaub", qty = 10 } }, note = "Rezept beim Händler (Darnassus/UC)" },
		{ min = 290, max = 300, recipe = "Umhang - Überragende Verteidigung",  orange = 285, yellow = 300, green = 315, gray = 330, crafts = 14, mats = { { id = 16204, name = "Illusionsstaub", qty = 8 } }, note = "Mondlichtung Händler (Lorelae)" },
	},
	Engineering = {
		{ min = 1,   max = 40,  recipe = "Raues Sprengpulver",             orange = 1,   yellow = 30,  green = 50,  gray = 70,  crafts = 45,  mats = { { id = 2835, name = "Rauer Stein", qty = 1 } }, note = "Aufheben!" },
		{ min = 40,  max = 50,  recipe = "Handvoll Kupferbolzen",          orange = 30,  yellow = 45,  green = 60,  gray = 75,  crafts = 15,  mats = { { id = 2840, name = "Kupferbarren", qty = 1 } }, note = "Aufheben!" },
		{ min = 50,  max = 75,  recipe = "Kupferrohr",                     orange = 50,  yellow = 70,  green = 85,  gray = 100, crafts = 28,  mats = { { id = 2840, name = "Kupferbarren", qty = 2 }, { id = 2880, name = "Schwaches Flux", qty = 1 } }, note = "Geselle" },
		{ min = 75,  max = 95,  recipe = "Grobes Sprengpulver",            orange = 75,  yellow = 95,  green = 110, gray = 125, crafts = 25,  mats = { { id = 2836, name = "Grober Stein", qty = 1 } }, note = "Aufheben!" },
		{ min = 95,  max = 125, recipe = "Silberkontakt / Bronzeröhre",    orange = 105, yellow = 125, green = 145, gray = 165, crafts = 35,  mats = { { id = 2841, name = "Bronzebarren", qty = 2 }, { id = 2880, name = "Schwaches Flux", qty = 1 } }, note = "Experte ab 125" },
		{ min = 125, max = 150, recipe = "Schweres Sprengpulver",          orange = 125, yellow = 145, green = 160, gray = 175, crafts = 35,  mats = { { id = 2838, name = "Schwerer Stein", qty = 1 } }, note = "Für Bomben aufheben" },
		{ min = 150, max = 175, recipe = "Goldener Kraftkern / Eisengranate",orange = 150,yellow = 175, green = 195, gray = 215, crafts = 30, mats = { { id = 3575, name = "Eisenbarren", qty = 1 }, { id = 4377, name = "Schweres Sprengpulver", qty = 1 }, { id = 4306, name = "Seidenstoff", qty = 1 } }, note = "Top PvP/PvE Granaten!" },
		{ min = 175, max = 195, recipe = "Robuste Sprengstoffladung",      orange = 175, yellow = 195, green = 210, gray = 225, crafts = 25,  mats = { { id = 7912, name = "Robuster Stein", qty = 2 } }, note = "Aufheben!" },
		{ min = 195, max = 215, recipe = "Mithrilrohr",                    orange = 195, yellow = 215, green = 235, gray = 255, crafts = 22,  mats = { { id = 3860, name = "Mithrilbarren", qty = 3 } }, note = "Gute AH-Nachfrage" },
		{ min = 215, max = 238, recipe = "Mithrilgehäuse",                 orange = 215, yellow = 235, green = 255, gray = 275, crafts = 26,  mats = { { id = 3860, name = "Mithrilbarren", qty = 3 } }, note = "Fachmann in Gadgetzan" },
		{ min = 238, max = 250, recipe = "Hochexplosive Bombe",            orange = 235, yellow = 255, green = 275, gray = 295, crafts = 15,  mats = { { id = 10561, name = "Mithrilgehäuse", qty = 2 }, { id = 10505, name = "Robustes Sprengpulver", qty = 2 } }, note = "Nutzt Gehäuse aus 215-238" },
		{ min = 250, max = 260, recipe = "Verdichtetes Sprengpulver",      orange = 250, yellow = 265, green = 280, gray = 295, crafts = 16,  mats = { { id = 12365, name = "Verdichteter Stein", qty = 2 } }, note = "Aufheben für 285+" },
		{ min = 260, max = 285, recipe = "Thoriumapparat",                 orange = 260, yellow = 280, green = 295, gray = 310, crafts = 30,  mats = { { id = 12359, name = "Thoriumbarren", qty = 3 }, { id = 14047, name = "Runenstoff", qty = 1 } }, note = "Sehr günstig bis 285" },
		{ min = 285, max = 300, recipe = "Thoriumgranate / Thoriumröhre",  orange = 275, yellow = 295, green = 310, gray = 325, crafts = 20,  mats = { { id = 12359, name = "Thoriumbarren", qty = 6 } }, note = "Top Raid-Nutzen" },
	},
	Leatherworking = {
		{ min = 1,   max = 45,  recipe = "Leichtes Rüstungsset",           orange = 1,   yellow = 35,  green = 55,  gray = 75,  crafts = 50,  mats = { { id = 2318, name = "Leichtes Leder", qty = 1 } }, note = "Lehrer" },
		{ min = 45,  max = 85,  recipe = "Geprägte Lederhandschuhe",       orange = 55,  yellow = 80,  green = 100, gray = 120, crafts = 45,  mats = { { id = 2318, name = "Leichtes Leder", qty = 3 }, { id = 2320, name = "Grober Faden", qty = 2 } }, note = "Geselle" },
		{ min = 85,  max = 100, recipe = "Feiner Ledergürtel",             orange = 80,  yellow = 100, green = 120, gray = 140, crafts = 18,  mats = { { id = 2318, name = "Leichtes Leder", qty = 6 }, { id = 2320, name = "Grober Faden", qty = 2 } }, note = "Direkt beim Händler verkaufbar" },
		{ min = 100, max = 125, recipe = "Mittleres Rüstungsset",          orange = 100, yellow = 120, green = 140, gray = 160, crafts = 30,  mats = { { id = 2319, name = "Mittleres Leder", qty = 4 }, { id = 2321, name = "Feiner Faden", qty = 1 } }, note = "Experte ab 125" },
		{ min = 125, max = 155, recipe = "Dunkler Ledergürtel",            orange = 125, yellow = 150, green = 170, gray = 190, crafts = 35,  mats = { { id = 2319, name = "Mittleres Leder", qty = 6 }, { id = 2321, name = "Feiner Faden", qty = 2 } }, note = "Stabil bis 155" },
		{ min = 155, max = 180, recipe = "Hügelwachengürtel / Schweres Set",orange = 150,yellow = 175, green = 195, gray = 215, crafts = 30,  mats = { { id = 4234, name = "Schweres Leder", qty = 5 }, { id = 2321, name = "Feiner Faden", qty = 1 } }, note = "Schweres Leder" },
		{ min = 180, max = 205, recipe = "Barbarische Schultern",          orange = 175, yellow = 200, green = 220, gray = 240, crafts = 30,  mats = { { id = 4234, name = "Schweres Leder", qty = 8 }, { id = 2321, name = "Feiner Faden", qty = 2 } }, note = "Hoher Händlerwert" },
		{ min = 205, max = 235, recipe = "Nachtschleicherstirnband",       orange = 205, yellow = 230, green = 250, gray = 270, crafts = 35,  mats = { { id = 4304, name = "Dickes Leder", qty = 5 }, { id = 4291, name = "Seidenfaden", qty = 2 } }, note = "Fachmann ab 225 (Feralas/Hinterland)" },
		{ min = 235, max = 250, recipe = "Nachtschleicherhose",            orange = 230, yellow = 250, green = 270, gray = 290, crafts = 18,  mats = { { id = 4304, name = "Dickes Leder", qty = 10 }, { id = 4291, name = "Seidenfaden", qty = 4 } }, note = "Schnell bis 250" },
		{ min = 250, max = 265, recipe = "Unverwüstliches Rüstungsset",    orange = 250, yellow = 265, green = 280, gray = 295, crafts = 18,  mats = { { id = 8170, name = "Unverwüstliches Leder", qty = 5 } }, note = "Sehr nützlich!" },
		{ min = 265, max = 285, recipe = "Tückische Lederarmschienen",     orange = 265, yellow = 285, green = 300, gray = 315, crafts = 24,  mats = { { id = 8170, name = "Unverwüstliches Leder", qty = 8 }, { id = 14341, name = "Runenfaden", qty = 1 } }, note = "Muster in Winterspring" },
		{ min = 285, max = 300, recipe = "Tückisches Lederstirnband",      orange = 275, yellow = 295, green = 310, gray = 325, crafts = 20,  mats = { { id = 8170, name = "Unverwüstliches Leder", qty = 12 }, { id = 14341, name = "Runenfaden", qty = 1 } }, note = "Günstigster Weg zu 300" },
	},
	Tailoring = {
		{ min = 1,   max = 50,  recipe = "Leinenstoffballen",              orange = 1,   yellow = 25,  green = 40,  gray = 55,  crafts = 70,  mats = { { id = 2589, name = "Leinenstoff", qty = 2 } }, note = "Aufheben für Schritt 2!" },
		{ min = 50,  max = 75,  recipe = "Verstärktes Leinencape",         orange = 50,  yellow = 70,  green = 85,  gray = 100, crafts = 28,  mats = { { id = 2996, name = "Leinenstoffballen", qty = 2 }, { id = 2320, name = "Grober Faden", qty = 3 } }, note = "Geselle" },
		{ min = 75,  max = 105, recipe = "Wollstoffballen",                orange = 75,  yellow = 95,  green = 110, gray = 125, crafts = 40,  mats = { { id = 2592, name = "Wollstoff", qty = 3 } }, note = "Aufheben!" },
		{ min = 105, max = 125, recipe = "Doppeltgenähte Wollschultern",   orange = 110, yellow = 130, green = 150, gray = 170, crafts = 24,  mats = { { id = 2997, name = "Wollstoffballen", qty = 3 }, { id = 2321, name = "Feiner Faden", qty = 2 } }, note = "Experte ab 125" },
		{ min = 125, max = 145, recipe = "Seidenstoffballen",              orange = 125, yellow = 145, green = 160, gray = 175, crafts = 35,  mats = { { id = 4306, name = "Seidenstoff", qty = 4 } }, note = "Alle Seide zu Ballen!" },
		{ min = 145, max = 175, recipe = "Azurschimmernde Seidenkapuze",   orange = 145, yellow = 170, green = 190, gray = 210, crafts = 35,  mats = { { id = 4305, name = "Seidenstoffballen", qty = 2 }, { id = 6260, name = "Blauer Farbstoff", qty = 2 }, { id = 2321, name = "Feiner Faden", qty = 1 } }, note = "Günstigste Seiden-Stufe" },
		{ min = 175, max = 185, recipe = "Magierstoffballen",              orange = 175, yellow = 185, green = 200, gray = 215, crafts = 20,  mats = { { id = 4338, name = "Magierstoff", qty = 5 } }, note = "Aufheben!" },
		{ min = 185, max = 215, recipe = "Purpurrote Seidenweste",         orange = 185, yellow = 210, green = 230, gray = 250, crafts = 35,  mats = { { id = 4305, name = "Seidenstoffballen", qty = 4 }, { id = 2604, name = "Roter Farbstoff", qty = 2 }, { id = 2321, name = "Feiner Faden", qty = 2 } }, note = "Hoher Händlerwert" },
		{ min = 215, max = 230, recipe = "Schwarze Magierstoffhose",       orange = 215, yellow = 235, green = 255, gray = 275, crafts = 18,  mats = { { id = 4339, name = "Magierstoffballen", qty = 2 }, { id = 4291, name = "Seidenfaden", qty = 3 } }, note = "Fachmann ab 225 (Theramore/Tarrens Mühle)" },
		{ min = 230, max = 250, recipe = "Schwarzes Magierstoffstirnband", orange = 230, yellow = 250, green = 270, gray = 290, crafts = 24,  mats = { { id = 4339, name = "Magierstoffballen", qty = 3 }, { id = 8343, name = "Schwerer Seidenfaden", qty = 2 } }, note = "Super Entzauber-Futter" },
		{ min = 250, max = 260, recipe = "Runenstoffballen",               orange = 250, yellow = 260, green = 275, gray = 290, crafts = 20,  mats = { { id = 14047, name = "Runenstoff", qty = 5 } }, note = "Aufheben!" },
		{ min = 260, max = 280, recipe = "Runenstoffgürtel",               orange = 255, yellow = 275, green = 290, gray = 305, crafts = 24,  mats = { { id = 14048, name = "Runenstoffballen", qty = 3 }, { id = 14341, name = "Runenfaden", qty = 1 } }, note = "Stabil bis 280" },
		{ min = 280, max = 300, recipe = "Runenstoffstirnband",            orange = 280, yellow = 300, green = 315, gray = 330, crafts = 24,  mats = { { id = 14048, name = "Runenstoffballen", qty = 4 }, { id = 14341, name = "Runenfaden", qty = 1 } }, note = "Muster in Ewige Warte (Qia)" },
	},
	Cooking = {
		{ min = 1,   max = 40,  recipe = "Gewürztes Wolfsfleisch",         orange = 1,   yellow = 35,  green = 55,  gray = 75,  crafts = 45,  mats = { { id = 2672, name = "Zähes Wolfsfleisch", qty = 1 }, { id = 2678, name = "Milde Gewürze", qty = 1 } }, note = "Lehrer" },
		{ min = 40,  max = 80,  recipe = "Geräuchertes Bärenfleisch",      orange = 40,  yellow = 75,  green = 95,  gray = 115, crafts = 45,  mats = { { id = 3173, name = "Bärenfleisch", qty = 1 } }, note = "Geselle" },
		{ min = 80,  max = 130, recipe = "Gekochte Muscheln",              orange = 50,  yellow = 100, green = 125, gray = 150, crafts = 55,  mats = { { id = 5503, name = "Muschelfleisch", qty = 1 }, { id = 159, name = "Erfrischendes Quellwasser", qty = 1 } }, note = "Sehr billig!" },
		{ min = 130, max = 175, recipe = "Seltsam schmeckendes Omelett",   orange = 130, yellow = 165, green = 185, gray = 205, crafts = 50,  mats = { { id = 3685, name = "Raptorei", qty = 1 }, { id = 2692, name = "Scharfe Gewürze", qty = 1 } }, note = "Experten-Kochbuch (Eschental/Schattenbeute)" },
		{ min = 175, max = 225, recipe = "Gerösteter Raptor",              orange = 175, yellow = 215, green = 235, gray = 255, crafts = 55,  mats = { { id = 12184, name = "Raptorfleisch", qty = 1 }, { id = 2692, name = "Scharfe Gewürze", qty = 1 } }, note = "Arathi / Düstermarschen" },
		{ min = 225, max = 250, recipe = "Monsteromelett",                 orange = 225, yellow = 255, green = 275, gray = 295, crafts = 28,  mats = { { id = 12207, name = "Riesenei", qty = 1 }, { id = 3713, name = "Lindernde Gewürze", qty = 2 } }, note = "Fachmann-Quest in Gadgetzan!" },
		{ min = 250, max = 285, recipe = "Zartes Wolfsteak",               orange = 225, yellow = 265, green = 285, gray = 305, crafts = 40,  mats = { { id = 12208, name = "Zartes Wolfsfleisch", qty = 1 }, { id = 3713, name = "Lindernde Gewürze", qty = 1 } }, note = "Felwood / Hinterland" },
		{ min = 285, max = 300, recipe = "Geräucherte Wüstenknödel",       orange = 285, yellow = 305, green = 320, gray = 335, crafts = 18,  mats = { { id = 20424, name = "Sandwurmfleisch", qty = 1 }, { id = 3713, name = "Lindernde Gewürze", qty = 1 } }, note = "Silithus Quest (+20 STR Bufffood!)" },
	},
	["First Aid"] = {
		{ min = 1,   max = 40,  recipe = "Leinenverband",                  orange = 1,   yellow = 40,  green = 55,  gray = 70,  crafts = 45,  mats = { { id = 2589, name = "Leinenstoff", qty = 1 } }, note = "Lehrer" },
		{ min = 40,  max = 80,  recipe = "Schwerer Leinenverband",         orange = 40,  yellow = 75,  green = 90,  gray = 105, crafts = 45,  mats = { { id = 2589, name = "Leinenstoff", qty = 2 } }, note = "Geselle" },
		{ min = 80,  max = 115, recipe = "Wollverband",                    orange = 80,  yellow = 115, green = 130, gray = 145, crafts = 40,  mats = { { id = 2592, name = "Wollstoff", qty = 1 } }, note = "Lehrer" },
		{ min = 115, max = 150, recipe = "Schwerer Wollverband",           orange = 115, yellow = 150, green = 165, gray = 180, crafts = 40,  mats = { { id = 2592, name = "Wollstoff", qty = 2 } }, note = "Experten-Buch in Stromgarde / Brackenwall" },
		{ min = 150, max = 180, recipe = "Seidenverband",                  orange = 150, yellow = 180, green = 195, gray = 210, crafts = 35,  mats = { { id = 4306, name = "Seidenstoff", qty = 1 } }, note = "Handbuch" },
		{ min = 180, max = 210, recipe = "Schwerer Seidenverband",         orange = 180, yellow = 210, green = 225, gray = 240, crafts = 35,  mats = { { id = 4306, name = "Seidenstoff", qty = 2 } }, note = "Handbuch" },
		{ min = 210, max = 240, recipe = "Magierstoffverband",             orange = 210, yellow = 240, green = 255, gray = 270, crafts = 35,  mats = { { id = 4338, name = "Magierstoff", qty = 1 } }, note = "Fachmann-Quest (Theramore / Hammerfall) ab Lv 35!" },
		{ min = 240, max = 260, recipe = "Schwerer Magierstoffverband",    orange = 240, yellow = 260, green = 275, gray = 290, crafts = 24,  mats = { { id = 4338, name = "Magierstoff", qty = 2 } }, note = "Trauma-Doktor" },
		{ min = 260, max = 290, recipe = "Runenstoffverband",              orange = 260, yellow = 290, green = 305, gray = 320, crafts = 35,  mats = { { id = 14047, name = "Runenstoff", qty = 1 } }, note = "Trauma-Doktor" },
		{ min = 290, max = 300, recipe = "Schwerer Runenstoffverband",     orange = 290, yellow = 305, green = 320, gray = 335, crafts = 12,  mats = { { id = 14047, name = "Runenstoff", qty = 2 } }, note = "Raid-Pflichtverband!" },
	},
}

-- ============================================================================
-- 3. ADVENTURE GUIDE FOREVER: 1-60 ZONE STORY CHAPTERS & CLASS QUESTS
-- ============================================================================
PluribusHiveForeverData.ADVENTURE_ZONES = {
	{
		zone = "Elwynn Forest", de = "Wald von Elwynn", minL = 1, maxL = 12, faction = "Alliance", x = 42.1, y = 65.9,
		chapters = {
			{ title = "Nordhain & Kobold-Plage", questIDs = { 783, 7, 15, 21 }, hub = "Nordhain (48, 42)" },
			{ title = "Goldhain & Defias-Banditen", questIDs = { 60, 47, 85, 112 }, hub = "Goldhain (42, 66)" },
			{ title = "Hogger & Flussufer-Gnolle", questIDs = { 176, 88, 106 }, hub = "Goldhain / Holzfällerlager" },
		},
	},
	{
		zone = "Dun Morogh", de = "Dun Morogh", minL = 1, maxL = 12, faction = "Alliance", x = 46.8, y = 52.4,
		chapters = {
			{ title = "Eisklammtal & Trolle", questIDs = { 179, 170, 182, 218 }, hub = "Ambossar (29, 71)" },
			{ title = "Kharanos & Brauerei", questIDs = { 384, 312, 313, 400 }, hub = "Kharanos (47, 52)" },
			{ title = "Frostmähnen & Gnomeregan-Vorposten", questIDs = { 287, 412, 413 }, hub = "Kharanos / Brewnall" },
		},
	},
	{
		zone = "Durotar", de = "Durotar", minL = 1, maxL = 12, faction = "Horde", x = 52.0, y = 43.2,
		chapters = {
			{ title = "Tal der Prüfungen", questIDs = { 4641, 788, 790, 792 }, hub = "Tal der Prüfungen (43, 68)" },
			{ title = "Klingenhügel & Echoinseln", questIDs = { 784, 825, 826, 817 }, hub = "Klingenhügel / Sen'jin" },
			{ title = "Brennende Klinge & Fizzle", questIDs = { 806, 834, 835 }, hub = "Klingenhügel (52, 43)" },
		},
	},
	{
		zone = "Tirisfal Glades", de = "Tirisfal", minL = 1, maxL = 12, faction = "Horde", x = 60.8, y = 51.8,
		chapters = {
			{ title = "Todesend Erwachen", questIDs = { 363, 364, 3901, 380 }, hub = "Todesend (32, 66)" },
			{ title = "Brill & Scharlachroter Kreuzzug", questIDs = { 404, 426, 374, 427 }, hub = "Brill (61, 52)" },
			{ title = "Agamand-Mühlen", questIDs = { 361, 358, 354, 362 }, hub = "Brill (61, 52)" },
		},
	},
	{
		zone = "Westfall", de = "Westfall", minL = 10, maxL = 20, faction = "Alliance", x = 56.3, y = 47.6,
		chapters = {
			{ title = "Volksmiliz & Erntegolems", questIDs = { 12, 13, 14, 9 }, hub = "Späherkuppe (56, 48)" },
			{ title = "Die Bruderschaft der Defias", questIDs = { 65, 132, 135, 141, 142, 155 }, hub = "Späherkuppe -> Sturmwind" },
			{ title = "Todesminen & Edwin van Cleef", questIDs = { 166, 2040, 373 }, hub = "Mondbruch (42, 72)" },
		},
	},
	{
		zone = "The Barrens", de = "Das Brachland", minL = 10, maxL = 25, faction = "Horde", x = 51.5, y = 30.3,
		chapters = {
			{ title = "Das Wegekreuz & Stacheleber", questIDs = { 844, 869, 871, 872 }, hub = "Wegekreuz (52, 30)" },
			{ title = "Ratschet & Südmeerpiraten", questIDs = { 887, 890, 895, 896 }, hub = "Ratschet (63, 37)" },
			{ title = "Höhlen des Wehklagens", questIDs = { 914, 1486, 1487, 6981 }, hub = "Wehklagen-Höhle (46, 36)" },
			{ title = "Camp Taurajo & Stachelrücken", questIDs = { 882, 878, 879, 843 }, hub = "Camp Taurajo (45, 59)" },
		},
	},
	{
		zone = "Redridge Mountains", de = "Rotkammgebirge", minL = 15, maxL = 25, faction = "Alliance", x = 30.6, y = 59.8,
		chapters = {
			{ title = "Seenhain & Schwarzfels-Orcs", questIDs = { 244, 246, 20, 125 }, hub = "Seenhain (31, 60)" },
			{ title = "Burg Steinwacht & Morganth", questIDs = { 91, 180, 19, 115 }, hub = "Seenhain (31, 60)" },
		},
	},
	{
		zone = "Duskwood", de = "Dämmerwald", minL = 18, maxL = 30, faction = "Alliance", x = 73.8, y = 44.4,
		chapters = {
			{ title = "Die Legende von Stalvan", questIDs = { 66, 67, 68, 69, 98 }, hub = "Dunkelhain (74, 44)" },
			{ title = "Mor'Ladim & Rabenflucht", questIDs = { 228, 229, 231, 225 }, hub = "Rabenflucht (18, 56)" },
			{ title = "Die Sichel von Elune & Kleiner", questIDs = { 57, 58, 174, 177 }, hub = "Dunkelhain (74, 44)" },
		},
	},
	{
		zone = "Ashenvale", de = "Eschental", minL = 18, maxL = 30, faction = "Neutral", x = 36.6, y = 49.6,
		chapters = {
			{ title = "Astranaar / Splitterholzposten", questIDs = { 1008, 1020, 6441, 6503 }, hub = "Astranaar / Splitterholz" },
			{ title = "Tiefschwarze Grotte (BFD)", questIDs = { 971, 1199, 6562, 6563 }, hub = "Zoramstrand (14, 14)" },
		},
	},
	{
		zone = "Hillsbrad Foothills", de = "Vorgebirge des Hügellands", minL = 20, maxL = 30, faction = "Neutral", x = 62.4, y = 20.6,
		chapters = {
			{ title = "Tarrens Mühle / Süderstade", questIDs = { 527, 528, 549, 505 }, hub = "Tarrens Mühle / Süderstade" },
			{ title = "Elixier der Pein & Yeti-Höhle", questIDs = { 509, 513, 552, 553 }, hub = "Hügelland" },
		},
	},
	{
		zone = "Stranglethorn Vale", de = "Schlingendorntal", minL = 30, maxL = 45, faction = "Neutral", x = 35.6, y = 10.6,
		chapters = {
			{ title = "Nesingwarys Großwildjagd", questIDs = { 185, 188, 190, 193, 194, 197, 208 }, hub = "Nesingwarys Lager (35, 11)" },
			{ title = "Die Grünen Hügel (Seiten)", questIDs = { 338, 339, 340, 341, 342 }, hub = "Nesingwarys Lager (35, 11)" },
			{ title = "Beutebucht & Blutsegelbukaniere", questIDs = { 575, 595, 597, 608, 609 }, hub = "Beutebucht (27, 77)" },
		},
	},
	{
		zone = "Desolace", de = "Desolace", minL = 30, maxL = 40, faction = "Neutral", x = 56.2, y = 59.4,
		chapters = {
			{ title = "Zentauren-Klans (Gelkis / Magram)", questIDs = { 1368, 1367, 1387 }, hub = "Zentral-Desolace" },
			{ title = "Maraudon & Szepter von Celebras", questIDs = { 7046, 7064, 7065, 7067 }, hub = "Maraudon (29, 62)" },
		},
	},
	{
		zone = "Tanaris", de = "Tanaris", minL = 40, maxL = 50, faction = "Neutral", x = 52.2, y = 28.0,
		chapters = {
			{ title = "Gadgetzan & Ödlandbanditen", questIDs = { 1690, 1707, 1691, 992 }, hub = "Gadgetzan (52, 28)" },
			{ title = "Zul'Farrak & Hammer von Zul'Farrak", questIDs = { 2768, 2846, 2865, 3042 }, hub = "Zul'Farrak (39, 20)" },
			{ title = "Südmeerfreibeuter & Schiffsjunge", questIDs = { 8365, 8366, 2875 }, hub = "Dampfdruckpier (67, 23)" },
		},
	},
	{
		zone = "Un'Goro Crater", de = "Krater von Un'Goro", minL = 48, maxL = 55, faction = "Neutral", x = 44.6, y = 8.2,
		chapters = {
			{ title = "Marshals Zuflucht & Kristalle", questIDs = { 4284, 4285, 4287, 4288 }, hub = "Marshals Zuflucht (45, 8)" },
			{ title = "Linkens Abenteuer (Bumerang!)", questIDs = { 3908, 3909, 3912, 3942, 3962 }, hub = "Marshals Zuflucht (45, 8)" },
			{ title = "Teufelssaurier & Gorishi-Schwarm", questIDs = { 4496, 4501, 4503, 4504 }, hub = "Krater von Un'Goro" },
		},
	},
	{
		zone = "Western Plaguelands", de = "Westliche Pestländer", minL = 51, maxL = 58, faction = "Neutral", x = 43.0, y = 84.6,
		chapters = {
			{ title = "Die Geißelkessel (Kessel-Reihe)", questIDs = { 5215, 5216, 5219, 5222, 5225 }, hub = "Zugwindlager / Bollwerk" },
			{ title = "Scholomance Schlüssel-Reihe", questIDs = { 5533, 5537, 5538, 5511, 5505 }, hub = "Scholomance (69, 73)" },
		},
	},
	{
		zone = "Eastern Plaguelands", de = "Östliche Pestländer", minL = 53, maxL = 60, faction = "Neutral", x = 81.6, y = 59.8,
		chapters = {
			{ title = "Tirion Fordring & In Träumen", questIDs = { 5542, 5543, 5544, 5742, 5944 }, hub = "Thondroril-Fluss (7, 43)" },
			{ title = "Pamela Redpath (Darrowshire)", questIDs = { 5142, 5149, 5152, 5721 }, hub = "Darroheim (36, 90)" },
			{ title = "Naxxramas & Stratholme Einstimmung", questIDs = { 9121, 5243, 5263, 6163 }, hub = "Kapelle d. Lichts (81, 60)" },
		},
	},
	{
		zone = "Burning Steppes", de = "Brennende Steppe", minL = 50, maxL = 60, faction = "Neutral", x = 29.4, y = 38.2,
		chapters = {
			{ title = "Onyxia-Einstimmung (Allianz/Horde)", questIDs = { 4182, 4322, 6502, 4903 }, hub = "Morgans Wacht / Flammenkamm" },
			{ title = "Geschmolzener Kern & BWL Einstimmung", questIDs = { 7848, 7761 }, hub = "Schwarzfels (29, 38)" },
		},
	},
}

PluribusHiveForeverData.CLASS_QUESTS = {
	WARRIOR = {
		{ lv = 10, title = "Verteidigungshaltung & Spott", questID = 1638, reward = "Defensive Stance + Sunder", zone = "Stormwind City", x = 78.6, y = 45.6 },
		{ lv = 30, title = "Berserkerhaltung (Die Insel)", questID = 1718, reward = "Berserker Stance + Intercept", zone = "The Barrens", x = 68.6, y = 49.2 },
		{ lv = 30, title = "Wirbelwindwaffe (Cyclonian)", questID = 1792, reward = "Whirlwind Axe / Sword / Mace (Lv30 BiS!)", zone = "Hillsbrad Foothills", x = 80.2, y = 66.8 },
		{ lv = 50, title = "Versunkener Tempel — Diamantfläschchen!", questID = 8423, reward = "Diamond Flask (+75 STR & Heal Trinket!)", zone = "Swamp of Sorrows", x = 34.2, y = 66.0 },
	},
	PALADIN = {
		{ lv = 12, title = "Buch der Göttlichkeit (Erlösung)", questID = 1642, reward = "Redemption (Wiederbelebung)", zone = "Stormwind City", x = 39.8, y = 29.8 },
		{ lv = 20, title = "Die Prüfung der Rechtschaffenheit", questID = 1654, reward = "Verigan's Fist (2H Hammer BiS!)", zone = "Stormwind City", x = 39.8, y = 29.8 },
		{ lv = 40, title = "Schlachtross (Klassenmount)", questID = 3681, reward = "Summon Warhorse (60%)", zone = "Stormwind City", x = 38.6, y = 32.8 },
		{ lv = 60, title = "Streitross (100% Episches Mount)", questID = 7647, reward = "Summon Charger (100%)", zone = "Stormwind City", x = 38.6, y = 32.8 },
	},
	DRUID = {
		{ lv = 10, title = "Bärengestalt (Großer Bärengeist)", questID = 5929, reward = "Bear Form + Growl", zone = "Moonglade", x = 39.2, y = 27.5 },
		{ lv = 14, title = "Vergiftung heilen", questID = 6125, reward = "Cure Poison", zone = "Moonglade", x = 56.2, y = 30.4 },
		{ lv = 16, title = "Wassergestalt (Robbe)", questID = 31,   reward = "Aquatic Form (+50% Schwimmen)", zone = "Moonglade", x = 56.2, y = 30.4 },
		{ lv = 50, title = "Versunkener Tempel Klassenquest", questID = 8410, reward = "Grizzled Boots / Forest's Embrace", zone = "Moonglade", x = 56.2, y = 30.4 },
	},
	SHAMAN = {
		{ lv = 4,  title = "Ruf der Erde", questID = 1516, reward = "Earth Totem + Stoneskin", zone = "Durotar", x = 54.4, y = 42.6 },
		{ lv = 10, title = "Ruf des Feuers", questID = 1522, reward = "Fire Totem + Searing Totem", zone = "Durotar", x = 38.6, y = 58.9 },
		{ lv = 20, title = "Ruf des Wassers", questID = 1530, reward = "Water Totem + Healing Stream", zone = "The Barrens", x = 65.8, y = 43.8 },
		{ lv = 30, title = "Ruf der Luft", questID = 1531, reward = "Air Totem + Windfury", zone = "Thousand Needles", x = 44.8, y = 36.2 },
		{ lv = 50, title = "Versunkener Tempel (Klassenquest)", questID = 8412, reward = "Azurite / Enamored Water Spirit", zone = "Orgrimmar", x = 38.6, y = 36.0 },
	},
	WARLOCK = {
		{ lv = 10, title = "Leerwandler beschwören", questID = 1688, reward = "Summon Voidwalker", zone = "Stormwind City", x = 25.4, y = 78.2 },
		{ lv = 20, title = "Sukkubus beschwören", questID = 1716, reward = "Summon Succubus", zone = "Stormwind City", x = 25.4, y = 78.2 },
		{ lv = 30, title = "Teufelsjäger beschwören", questID = 1795, reward = "Summon Felhunter", zone = "The Barrens", x = 62.6, y = 35.4 },
		{ lv = 60, title = "Schreckensross (100% Episches Mount)", questID = 7631, reward = "Summon Dreadsteed (Düsterbruch)", zone = "Burning Steppes", x = 12.4, y = 31.6 },
	},
	PRIEST = {
		{ lv = 50, title = "Versunkener Tempel (Klassenquest)", questID = 8256, reward = "Blessed Prayer Beads / Woestave", zone = "Swamp of Sorrows", x = 70.0, y = 53.6 },
		{ lv = 60, title = "Das Gleichgewicht von Licht & Schatten", questID = 7622, reward = "Benediction / Anathema (Raid BiS!)", zone = "Eastern Plaguelands", x = 26.5, y = 74.2 },
	},
	HUNTER = {
		{ lv = 10, title = "Wildtier zähmen", questID = 6064, reward = "Tame Beast + Feed/Revive Pet", zone = "Elwynn Forest", x = 42.1, y = 65.9 },
		{ lv = 50, title = "Versunkener Tempel (Klassenquest)", questID = 8232, reward = "Devilsaur Eye / Hunting Spear", zone = "Azshara", x = 42.4, y = 42.6 },
		{ lv = 60, title = "Uraltes in Sehnen gehülltes Blatt", questID = 7632, reward = "Rhok'delar + Lok'delar (Raid BiS!)", zone = "Felwood", x = 46.8, y = 83.2 },
	},
	ROGUE = {
		{ lv = 16, title = "Schlossknacken & Diebeswerkzeug", questID = 2281, reward = "Lockpicking + Thistle Tea", zone = "Redridge Mountains", x = 28.1, y = 52.1 },
		{ lv = 20, title = "Klaven's Turm (Gifte)", questID = 2360, reward = "Poisons + Disteltee-Rezept!", zone = "Westfall", x = 68.4, y = 70.2 },
		{ lv = 50, title = "Versunkener Tempel (Klassenquest)", questID = 8235, reward = "Whisperwalk Boots / Ebon Mask", zone = "Swamp of Sorrows", x = 70.0, y = 53.6 },
	},
	MAGE = {
		{ lv = 30, title = "Tabethas Aufgabe (Zauberstab)", questID = 1951, reward = "Celestial Orb / Icefury Wand", zone = "Dustwallow Marsh", x = 46.0, y = 57.0 },
		{ lv = 50, title = "Versunkener Tempel (Klassenquest)", questID = 8253, reward = "Arcane Crystal Pendant / Glacial Spike", zone = "Azshara", x = 28.1, y = 50.1 },
		{ lv = 60, title = "Verwandlung: Schwein (Azshara)", questID = 9362, reward = "Polymorph: Pig", zone = "Azshara", x = 28.1, y = 50.1 },
	},
}

-- ============================================================================
-- 4. GEARQUEST FOREVER: 1-60 SLOT-BY-SLOT TOP UPGRADES CATALOG
-- ============================================================================
PluribusHiveForeverData.GEAR_SLOTS = {
	{ id = "ALL",      label = "Alle Slots",   invSlot = nil },
	{ id = "HEAD",     label = "Kopf",         invSlot = 1 },
	{ id = "NECK",     label = "Hals",         invSlot = 2 },
	{ id = "SHOULDER", label = "Schultern",    invSlot = 3 },
	{ id = "BACK",     label = "Umhang",       invSlot = 15 },
	{ id = "CHEST",    label = "Brust",        invSlot = 5 },
	{ id = "WRIST",    label = "Handgelenk",   invSlot = 9 },
	{ id = "HANDS",    label = "Hände",        invSlot = 10 },
	{ id = "WAIST",    label = "Taille",       invSlot = 6 },
	{ id = "LEGS",     label = "Beine",        invSlot = 7 },
	{ id = "FEET",     label = "Füße",         invSlot = 8 },
	{ id = "FINGER",   label = "Ring",         invSlot = 11 },
	{ id = "TRINKET",  label = "Schmuck",      invSlot = 13 },
	{ id = "WEAPON",   label = "Waffe",        invSlot = 16 },
	{ id = "OFFHAND",  label = "Schild/Neben", invSlot = 17 },
	{ id = "RANGED",   label = "Fernkampf",    invSlot = 18 },
}

-- Roles: MELEE, TANK, HUNTER, CASTER, HEALER
PluribusHiveForeverData.GEARQUEST_ITEMS = {
	-- HEAD
	{ id = 7719,  name = "Raging Berserker's Helm",   slot = "HEAD",     roles = { "MELEE", "TANK" },    reqLv = 37, tier = "Leveling", source = "Herod (Scharlachrotes Kloster)", zone = "Tirisfal Glades", x = 85.3, y = 32.2 },
	{ id = 13404, name = "Mask of the Unforgiven",    slot = "HEAD",     roles = { "MELEE", "HUNTER" },  reqLv = 52, tier = "Pre-BiS",  source = "Der Unverziehene (Stratholme)", zone = "Eastern Plaguelands", x = 31.2, y = 15.8 },
	{ id = 12640, name = "Lionheart Helm",            slot = "HEAD",     roles = { "MELEE" },            reqLv = 56, tier = "Raid BiS", source = "Schmiedekunst (300)", zone = "Ironforge", x = 50.8, y = 42.8 },
	{ id = 12952, name = "Gyth's Skull",              slot = "HEAD",     roles = { "TANK" },             reqLv = 55, tier = "Pre-BiS",  source = "Rend Schwarzfaust (UBRS)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	{ id = 7720,  name = "Whitemane's Chapeau",       slot = "HEAD",     roles = { "CASTER", "HEALER" }, reqLv = 39, tier = "Leveling", source = "Hochinquisitorin Weißsträhne (SM)", zone = "Tirisfal Glades", x = 85.3, y = 32.2 },
	{ id = 18727, name = "Crimson Felt Hat",          slot = "HEAD",     roles = { "CASTER" },           reqLv = 54, tier = "Pre-BiS",  source = "Magistrat Barthilas (Stratholme)", zone = "Eastern Plaguelands", x = 31.2, y = 15.8 },
	{ id = 18490, name = "Insightful Hood",           slot = "HEAD",     roles = { "HEALER" },           reqLv = 56, tier = "Pre-BiS",  source = "Cho'Rush der Beobachter (DM Nord)", zone = "Feralas", x = 59.2, y = 44.8 },
	-- NECK
	{ id = 15411, name = "Mark of Fordring",          slot = "NECK",     roles = { "MELEE", "HUNTER" },  reqLv = 52, tier = "Pre-BiS",  source = "Quest: In Träumen (EPL)", zone = "Eastern Plaguelands", x = 7.5, y = 43.6 },
	{ id = 18404, name = "Onyxia Tooth Pendant",      slot = "NECK",     roles = { "MELEE", "HUNTER", "TANK" }, reqLv = 60, tier = "Raid BiS", source = "Kopf von Onyxia (Onyxias Hort)", zone = "Dustwallow Marsh", x = 52.8, y = 76.2 },
	{ id = 18691, name = "Dark Advisor's Pendant",    slot = "NECK",     roles = { "CASTER" },           reqLv = 56, tier = "Pre-BiS",  source = "Dunkelmeister Gandling (Scholo)", zone = "Western Plaguelands", x = 69.4, y = 72.8 },
	{ id = 18723, name = "Animated Chain Necklace",   slot = "NECK",     roles = { "HEALER" },           reqLv = 56, tier = "Pre-BiS",  source = "Ramstein der Verschlinger (Strat)", zone = "Eastern Plaguelands", x = 31.2, y = 15.8 },
	-- SHOULDER
	{ id = 7718,  name = "Herod's Shoulder",          slot = "SHOULDER", roles = { "MELEE", "TANK" },    reqLv = 37, tier = "Leveling", source = "Herod (Scharlachrotes Kloster)", zone = "Tirisfal Glades", x = 85.3, y = 32.2 },
	{ id = 12927, name = "Truestrike Shoulders",      slot = "SHOULDER", roles = { "MELEE", "HUNTER" },  reqLv = 55, tier = "Pre-BiS",  source = "Feuerwache Glutseher (UBRS)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	{ id = 14552, name = "Stockade Pauldrons",        slot = "SHOULDER", roles = { "TANK" },             reqLv = 50, tier = "Pre-BiS",  source = "Welt-Drop / Auktionshaus", zone = "Stormwind City", x = 53.6, y = 59.7 },
	{ id = 11782, name = "Boreal Mantle",             slot = "SHOULDER", roles = { "CASTER" },           reqLv = 52, tier = "Pre-BiS",  source = "Wärter Stilgiss (BRD)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	{ id = 15061, name = "Living Shoulders",          slot = "SHOULDER", roles = { "HEALER" },           reqLv = 49, tier = "Pre-BiS",  source = "Lederverarbeitung / AH", zone = "Ironforge", x = 23.8, y = 71.8 },
	-- BACK
	{ id = 13340, name = "Cape of the Black Baron",   slot = "BACK",     roles = { "MELEE", "HUNTER" },  reqLv = 58, tier = "Pre-BiS",  source = "Baron Totenschwur (Stratholme)", zone = "Eastern Plaguelands", x = 31.2, y = 15.8 },
	{ id = 11930, name = "The Emperor's New Cape",    slot = "BACK",     roles = { "TANK" },             reqLv = 54, tier = "Pre-BiS",  source = "Imperator Dagran Thaurissan (BRD)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	{ id = 13386, name = "Archivist Cape",            slot = "BACK",     roles = { "CASTER" },           reqLv = 56, tier = "Pre-BiS",  source = "Archivar Galford (Stratholme)", zone = "Eastern Plaguelands", x = 31.2, y = 15.8 },
	{ id = 18510, name = "Hide of the Wild",          slot = "BACK",     roles = { "HEALER" },           reqLv = 57, tier = "Raid BiS", source = "Lederverarbeitung (Düsterbruch)", zone = "Feralas", x = 59.2, y = 44.8 },
	-- CHEST
	{ id = 10399, name = "Blackened Defias Armor",    slot = "CHEST",    roles = { "MELEE", "HUNTER" },  reqLv = 19, tier = "Leveling", source = "Edwin van Cleef (Todesminen)", zone = "Westfall", x = 42.5, y = 71.7 },
	{ id = 11726, name = "Savage Gladiator Chain",    slot = "CHEST",    roles = { "MELEE", "HUNTER" },  reqLv = 52, tier = "Raid BiS", source = "Gorosh der Derwisch (BRD Arena!)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	{ id = 14637, name = "Cadaverous Armor",          slot = "CHEST",    roles = { "MELEE", "HUNTER" },  reqLv = 56, tier = "Pre-BiS",  source = "Scholomance Bosse", zone = "Western Plaguelands", x = 69.4, y = 72.8 },
	{ id = 15413, name = "Ornate Adamantium Breastplate", slot = "CHEST", roles = { "TANK" },             reqLv = 52, tier = "Pre-BiS",  source = "Quest: In Träumen (EPL)", zone = "Eastern Plaguelands", x = 7.5, y = 43.6 },
	{ id = 14152, name = "Robe of the Archmage",      slot = "CHEST",    roles = { "CASTER" },           reqLv = 57, tier = "Raid BiS", source = "Schneiderei (300, LBRS Muster)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	{ id = 14154, name = "Truefaith Vestments",       slot = "CHEST",    roles = { "HEALER" },           reqLv = 57, tier = "Raid BiS", source = "Schneiderei (300, Strat Muster)", zone = "Eastern Plaguelands", x = 31.2, y = 15.8 },
	-- HANDS
	{ id = 15063, name = "Devilsaur Gauntlets",       slot = "HANDS",    roles = { "MELEE", "HUNTER" },  reqLv = 53, tier = "Pre-BiS",  source = "Lederverarbeitung (Teufelssaurier)", zone = "Un'Goro Crater", x = 44.6, y = 8.2 },
	{ id = 14551, name = "Edgemaster's Handguards",   slot = "HANDS",    roles = { "MELEE", "TANK" },    reqLv = 44, tier = "Raid BiS", source = "Welt-Drop / AH (+7 Waffenskill!)", zone = "Stormwind City", x = 53.6, y = 59.7 },
	{ id = 13253, name = "Hands of Power",            slot = "HANDS",    roles = { "CASTER" },           reqLv = 55, tier = "Pre-BiS",  source = "Quarzschuppen (LBRS)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	{ id = 12554, name = "Hands of the Exalted Herald",slot = "HANDS",   roles = { "HEALER" },           reqLv = 54, tier = "Pre-BiS",  source = "Prinzessin Moira Bronzebart (BRD)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	-- WAIST
	{ id = 13142, name = "Brigam Girdle",             slot = "WAIST",    roles = { "TANK", "MELEE" },    reqLv = 58, tier = "Pre-BiS",  source = "General Drakkisath (UBRS)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	{ id = 13959, name = "Omokk's Girth Restrainer",  slot = "WAIST",    roles = { "MELEE" },            reqLv = 55, tier = "Pre-BiS",  source = "Quest: Hochlord Omokk (LBRS)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	{ id = 11662, name = "Ban'thok Sash",             slot = "WAIST",    roles = { "CASTER" },           reqLv = 49, tier = "Pre-BiS",  source = "Ok'thor der Zerstörer (BRD Arena)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	{ id = 18327, name = "Whipvine Cord",             slot = "WAIST",    roles = { "HEALER" },           reqLv = 54, tier = "Pre-BiS",  source = "Alzzin der Wildformer (DM Ost)", zone = "Feralas", x = 59.2, y = 44.8 },
	-- LEGS
	{ id = 15062, name = "Devilsaur Leggings",        slot = "LEGS",     roles = { "MELEE", "HUNTER" },  reqLv = 55, tier = "Pre-BiS",  source = "Lederverarbeitung (2er Set +2% Hit!)", zone = "Un'Goro Crater", x = 44.6, y = 8.2 },
	{ id = 14554, name = "Cloudkeeper Legplates",     slot = "LEGS",     roles = { "MELEE" },            reqLv = 57, tier = "Raid BiS", source = "Welt-Drop / AH", zone = "Stormwind City", x = 53.6, y = 59.7 },
	{ id = 13170, name = "Skyshroud Leggings",        slot = "LEGS",     roles = { "CASTER" },           reqLv = 55, tier = "Pre-BiS",  source = "Hochlord Omokk (LBRS)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	{ id = 18386, name = "Padre's Trousers",          slot = "LEGS",     roles = { "HEALER" },           reqLv = 56, tier = "Pre-BiS",  source = "Illyanna Rabeneiche (DM West)", zone = "Feralas", x = 59.2, y = 44.8 },
	-- FEET
	{ id = 14616, name = "Bloodmail Boots",           slot = "FEET",     roles = { "MELEE" },            reqLv = 56, tier = "Pre-BiS",  source = "Scholomance Bosse", zone = "Western Plaguelands", x = 69.4, y = 72.8 },
	{ id = 11822, name = "Omnicast Boots",            slot = "FEET",     roles = { "CASTER" },           reqLv = 54, tier = "Pre-BiS",  source = "Golemlord Argelmach (BRD)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	{ id = 18507, name = "Boots of the Full Moon",    slot = "FEET",     roles = { "HEALER" },           reqLv = 56, tier = "Pre-BiS",  source = "Wache Fengus (DM Nord)", zone = "Feralas", x = 59.2, y = 44.8 },
	-- FINGER
	{ id = 17713, name = "Blackstone Ring",           slot = "FINGER",   roles = { "MELEE", "HUNTER", "TANK" }, reqLv = 49, tier = "Pre-BiS", source = "Prinzessin Theradras (Maraudon)", zone = "Desolace", x = 29.1, y = 62.5 },
	{ id = 18500, name = "Tarnished Elven Ring",      slot = "FINGER",   roles = { "MELEE", "HUNTER" },  reqLv = 56, tier = "Pre-BiS",  source = "Tribut-Truhe (DM Nord)", zone = "Feralas", x = 59.2, y = 44.8 },
	{ id = 12543, name = "Songstone of Ironforge",    slot = "FINGER",   roles = { "CASTER", "HEALER" }, reqLv = 52, tier = "Pre-BiS",  source = "Quest: Prinzessin retten (BRD)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	{ id = 16058, name = "Fordring's Seal",           slot = "FINGER",   roles = { "HEALER" },           reqLv = 52, tier = "Pre-BiS",  source = "Quest: In Träumen (EPL)", zone = "Eastern Plaguelands", x = 7.5, y = 43.6 },
	-- TRINKET
	{ id = 11815, name = "Hand of Justice",           slot = "TRINKET",  roles = { "MELEE", "TANK" },    reqLv = 53, tier = "Raid BiS", source = "General Zornesschmied / Imperator (BRD)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	{ id = 13965, name = "Blackhand's Breadth",       slot = "TRINKET",  roles = { "MELEE", "HUNTER" },  reqLv = 55, tier = "Pre-BiS",  source = "Quest: General Drakkisath (UBRS)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	{ id = 20130, name = "Diamond Flask",             slot = "TRINKET",  roles = { "MELEE", "TANK" },    reqLv = 50, tier = "Raid BiS", source = "Krieger Lv 50 Quest (ST)", zone = "Swamp of Sorrows", x = 70.0, y = 53.6 },
	{ id = 12930, name = "Briarwood Reed",            slot = "TRINKET",  roles = { "CASTER", "HEALER" }, reqLv = 55, tier = "Pre-BiS",  source = "Jed Runenblick (UBRS Rare!)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	{ id = 11819, name = "Second Wind",               slot = "TRINKET",  roles = { "HEALER" },           reqLv = 54, tier = "Pre-BiS",  source = "Golemlord Argelmach (BRD)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	-- WEAPON
	{ id = 6975,  name = "Whirlwind Axe",             slot = "WEAPON",   roles = { "MELEE" },            reqLv = 30, tier = "Leveling", source = "Krieger Lv 30 Quest (Cyclonian)", zone = "Hillsbrad Foothills", x = 80.2, y = 66.8 },
	{ id = 6830,  name = "Bonebiter",                 slot = "WEAPON",   roles = { "MELEE" },            reqLv = 34, tier = "Leveling", source = "Quest: Im Namen des Lichts (SM)", zone = "Tirisfal Glades", x = 85.3, y = 32.2 },
	{ id = 12940, name = "Dal'Rend's Sacred Charge",  slot = "WEAPON",   roles = { "MELEE" },            reqLv = 58, tier = "Pre-BiS",  source = "Kriegshäuptling Rend (UBRS)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	{ id = 15806, name = "Mirah's Song",              slot = "WEAPON",   roles = { "MELEE", "TANK" },    reqLv = 55, tier = "Pre-BiS",  source = "Quest: Kirtonos der Herold (Scholo)", zone = "Western Plaguelands", x = 69.4, y = 72.8 },
	{ id = 18348, name = "Quel'Serrar",               slot = "WEAPON",   roles = { "TANK" },             reqLv = 60, tier = "Raid BiS", source = "Foliant (DM) + Onyxia Atem", zone = "Feralas", x = 59.2, y = 44.8 },
	{ id = 13964, name = "Witchblade",                slot = "WEAPON",   roles = { "CASTER" },           reqLv = 57, tier = "Pre-BiS",  source = "Dunkelmeister Gandling (Scholo)", zone = "Western Plaguelands", x = 69.4, y = 72.8 },
	{ id = 11923, name = "The Hammer of Grace",       slot = "WEAPON",   roles = { "HEALER" },           reqLv = 52, tier = "Pre-BiS",  source = "Truhe der Sieben (BRD)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	-- OFFHAND / SHIELD
	{ id = 12602, name = "Draconian Deflector",       slot = "OFFHAND",  roles = { "TANK" },             reqLv = 58, tier = "Pre-BiS",  source = "General Drakkisath (UBRS)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	{ id = 12939, name = "Dal'Rend's Tribal Guardian",slot = "OFFHAND",  roles = { "MELEE" },            reqLv = 58, tier = "Pre-BiS",  source = "Kriegshäuptling Rend (UBRS)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	{ id = 11904, name = "Spirit of Aquementas",      slot = "OFFHAND",  roles = { "CASTER", "HEALER" }, reqLv = 50, tier = "Pre-BiS",  source = "Quest: Aquementas (Un'Goro/Tanaris)", zone = "Tanaris", x = 70.2, y = 49.0 },
	-- RANGED
	{ id = 17069, name = "Striker's Mark",            slot = "RANGED",   roles = { "MELEE", "HUNTER" },  reqLv = 60, tier = "Raid BiS", source = "Magmadar (Geschmolzener Kern)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	{ id = 12651, name = "Blackcrow",                 slot = "RANGED",   roles = { "MELEE", "HUNTER" },  reqLv = 54, tier = "Pre-BiS",  source = "Schattenjägerin Vosh'gajin (LBRS)", zone = "Burning Steppes", x = 29.4, y = 38.2 },
	{ id = 13938, name = "Bonecreeper Stylus",        slot = "RANGED",   roles = { "CASTER", "HEALER" }, reqLv = 57, tier = "Pre-BiS",  source = "Dunkelmeister Gandling (Scholo)", zone = "Western Plaguelands", x = 69.4, y = 72.8 },
}

-- ============================================================================
-- 5. GATHERING GUIDE FOREVER: 1-300 HERBALISM, MINING & FISHING BRACKETS
-- ============================================================================
PluribusHiveForeverData.GATHERING_GUIDES = {
	Herbalism = {
		{ min = 1,   max = 70,  zone = "Elwynn Forest",       de = "Wald von Elwynn / Durotar", x = 44.0, y = 62.0, nodes = "Friedensblume, Silberblatt, Erdwurzel", itemIDs = { 2447, 765, 2449 }, nodesPerHr = 55, tip = "Runde entlang der Flüsse & Straßen." },
		{ min = 70,  max = 115, zone = "The Barrens",         de = "Brachland / Rotkammgebirge", x = 51.0, y = 34.0, nodes = "Maguskönigskraut, Wilddornrose, Beulengras", itemIDs = { 785, 2450, 2453 }, nodesPerHr = 50, tip = "Oasen im Brachland oder Hügel um Seenhain." },
		{ min = 115, max = 170, zone = "Hillsbrad Foothills", de = "Vorgebirge des Hügellands",  x = 52.0, y = 42.0, nodes = "Wildstahlblume, Königsblut, Lebenswurz", itemIDs = { 3355, 3356, 3357 }, nodesPerHr = 48, tip = "Flussufer für Lebenswurz, Hänge für Wildstahlblume." },
		{ min = 170, max = 205, zone = "Stranglethorn Vale",  de = "Schlingendorntal / Sumpf",   x = 38.0, y = 44.0, nodes = "Blassblatt, Golddorn, Khadgars Schnurrbart", itemIDs = { 3818, 3821, 3358 }, nodesPerHr = 45, tip = "Sümpfe des Elends für Blindkraut ab 235!" },
		{ min = 205, max = 235, zone = "The Hinterlands",     de = "Das Hinterland / Feralas",   x = 54.0, y = 52.0, nodes = "Sonnengras, Golddorn, Geisterpilz", itemIDs = { 8838, 3821, 8845 }, nodesPerHr = 42, tip = "Außenring im Hinterland — extrem ruhige Route." },
		{ min = 235, max = 275, zone = "Felwood",             de = "Teufelswald / Un'Goro",      x = 48.0, y = 56.0, nodes = "Traumblatt, Gromsblut, Bergsilbersalbei", itemIDs = { 13463, 8846, 13465 }, nodesPerHr = 40, tip = "Top Raid-Kräuter mit sehr hohem Gold/Std.!" },
		{ min = 275, max = 300, zone = "Eastern Plaguelands", de = "Östliche Pestländer / Winterspring", x = 56.0, y = 48.0, nodes = "Pestblüte, Eisblume, Bergsilbersalbei, Schwarzer Lotus", itemIDs = { 13466, 13467, 13465, 13468 }, nodesPerHr = 34, tip = "Endgame Flask-Kräuter — höchster Profit im Spiel." },
	},
	Mining = {
		{ min = 1,   max = 65,  zone = "Dun Morogh",          de = "Dun Morogh / Durotar",       x = 48.0, y = 48.0, nodes = "Kupfervorkommen (Kupfererz + Rauer Stein)", itemIDs = { 2770, 2835 }, nodesPerHr = 52, tip = "Schmelzen bringt dich bis 50 ohne Abbauen!" },
		{ min = 65,  max = 125, zone = "Redridge Mountains",  de = "Rotkamm / Brachland / Steinkrallen", x = 36.0, y = 44.0, nodes = "Zinnvorkommen, Silbervorkommen", itemIDs = { 2771, 2775, 2836 }, nodesPerHr = 45, tip = "Bronze schmelzen bis 115 spart viel Zeit." },
		{ min = 125, max = 175, zone = "Thousand Needles",    de = "Tausend Nadeln / Arathi",    x = 52.0, y = 46.0, nodes = "Eisenvorkommen, Goldvorkommen", itemIDs = { 2772, 2776, 2838 }, nodesPerHr = 44, tip = "Canyon-Wände in Tausend Nadeln abfliegen/ablaufen." },
		{ min = 175, max = 245, zone = "Badlands",            de = "Ödland / Hinterland",        x = 46.0, y = 52.0, nodes = "Mithrilvorkommen, Echtsilber", itemIDs = { 3858, 7911, 7912 }, nodesPerHr = 42, tip = "Ödland-Außenrunde = dichteste Mithril-Route." },
		{ min = 245, max = 275, zone = "Un'Goro Crater",      de = "Krater von Un'Goro",         x = 52.0, y = 50.0, nodes = "Kleines Thoriumvorkommen, Echtsilber", itemIDs = { 10620, 12365 }, nodesPerHr = 40, tip = "Einmal im Uhrzeigersinn am Kraterrand entlang." },
		{ min = 275, max = 300, zone = "Eastern Plaguelands", de = "Östliche Pestländer / Winterspring", x = 52.0, y = 44.0, nodes = "Reiches Thoriumvorkommen (Arkaner Kristall!)", itemIDs = { 10620, 12363, 12361 }, nodesPerHr = 32, tip = "Arkane Kristalle + Blauer Saphir = Jackpot!" },
	},
	Fishing = {
		{ min = 1,   max = 75,  zone = "Elwynn Forest",       de = "Startzone / Hauptstadt",     x = 44.0, y = 66.0, nodes = "Glänzender Kleinfisch, Langzahniger Matschschnapper", itemIDs = { 6291, 6289 }, nodesPerHr = 90, tip = "Direkt am Fluss in Goldhain oder Orgrimmar." },
		{ min = 75,  max = 150, zone = "The Barrens",         de = "Brachland (Oasen) / Westfall", x = 55.0, y = 42.0, nodes = "Deviatfisch! (Wehklagen-Oasen), Ölmaul", itemIDs = { 6522, 6358 }, nodesPerHr = 85, tip = "Deviatfisch bringt schon ab Skill 75 super Gold!" },
		{ min = 150, max = 225, zone = "Stranglethorn Vale",  de = "Schlingendorntal / Düstermarschen", x = 28.0, y = 74.0, nodes = "Feuerflossenschnapper, Mithrilkopfforelle", itemIDs = { 6359, 8365 }, nodesPerHr = 80, tip = "Experten-Angelbuch bei Alter Mann Heming (BB)!" },
		{ min = 225, max = 300, zone = "Azshara",             de = "Azshara / Tanaris / EPL",    x = 56.0, y = 64.0, nodes = "Winterkalmar, Steinschuppenaal, Nachtflossenschnapper", itemIDs = { 13755, 13422, 13759 }, nodesPerHr = 75, tip = "Nat Pagle Quest in Düstermarschen ab 225 (Lv 35)!" },
	},
}

return PluribusHiveForeverData
