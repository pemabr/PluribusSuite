-- Pluribus Codex: Attunement Chronicle, Auto-WorldMap Instance Atlas, Dungeon Quest Prep & Encounter Journal
-- Original Pluribus Suite implementation for Warcraft Forever 1.60.1 (TOC 16001).
-- Features:
--   * Automatic Atlas Dungeon Map replacement on WorldMapFrame when inside a dungeon (with 1-click toggle back)
--   * 1-Click "Quests & Prequests" multi-step prep route & resizable HUD tracker (collects all prequests + dungeon quests, then routes to entrance)
--   * Interactive schematic boss maps with role tactics & AtlasLoot jump
--   * Attunement progress & Guild Matrix sync via HiveMind
-- Strict Lua 5.1, zero CLEU, 100% Blizzard-taint-free.

PluribusCodex = {
	initialized = false,
	window = nil,
	activeTab = "atlas",    -- atlas | journal | attune | guild
	selectedChain = "keys",
	selectedInstance = "dm",
	guildAttunements = {},  -- [playerName] = { [chainId] = pct, ts = time() }
	worldMapOverlay = nil,
	worldMapRestoreBtn = nil,
	manualWorldMapOverride = false,
	lastInstanceKey = nil,
	prepState = nil,        -- { inst = inst, steps = {}, currentIdx = 1 }
	prepFrame = nil,
	config = {
		autoSyncGuild = true,
		autoReplaceWorldMap = true,
		showRoleTips = "ALL", -- ALL | TANK | HEALER | DPS
		announceComplete = true,
	},
}
_G.PluribusCodex = PluribusCodex

-- ============================================================================
-- 1. ATTUNEMENT CHAINS & DUNGEON KEYS (Warcraft Forever 1.60.1)
-- ============================================================================
PluribusCodex.ATTUNEMENTS = {
	{
		id = "keys",
		name = "Dungeon-Schlüssel & Zepter",
		category = "Keys",
		faction = "Neutral",
		zone = "Eastern Plaguelands", x = 31.2, y = 15.8,
		steps = {
			{ itemID = 7146,  title = "Der scharlachrote Schlüssel", note = "Bibliothek (SM) -> Öffnet Waffenkammer & Kathedrale." },
			{ itemID = 9240,  title = "Hammer von Zul'Farrak", note = "Altar in Jintha'Alor (Hinterland) -> Beschwört Gahz'rilla." },
			{ itemID = 11000, title = "Schattenschmiedeschlüssel (BRD)", note = "Geist von Franclorn Schmiedevater (tot vor BRD)." },
			{ itemID = 17191, title = "Zepter von Celebras (Maraudon)", note = "Portal direkt zu Prinzessin Theradras." },
			{ itemID = 18249, title = "Mondsichelschlüssel (Düsterbruch)", note = "Pusillin in DM Ost -> Öffnet DM Nord & West." },
			{ itemID = 13704, title = "Skelettschlüssel (Scholomance)", note = "Questreihe in Zugwindlager / Bollwerk." },
			{ itemID = 12382, title = "Schlüssel zur Stadt (Stratholme)", note = "Magistrat Barthilas -> Öffnet Dienstboteneingang." },
			{ itemID = 12344, title = "Siegel des Aufstiegs (UBRS)", note = "3 Edelsteine aus LBRS + Emberstrife in Düstermarschen." },
		},
	},
	{
		id = "mc",
		name = "Geschmolzener Kern (Kommend)",
		category = "Raid",
		faction = "Neutral",
		zone = "Burning Steppes", x = 29.4, y = 38.2,
		steps = {
			{ questID = 7848, title = "Einstimmung auf den Kern", note = "Vorbereitung: Kernfragment in BRD sammeln & bei Lothos abgeben (Raid auf Forever noch kommend)." },
		},
	},
	{
		id = "bwl",
		name = "Pechschwingenhort (Kommend)",
		category = "Raid",
		faction = "Neutral",
		zone = "Burning Steppes", x = 29.4, y = 38.2,
		steps = {
			{ questID = 7761, title = "Schwarzfausts Befehl", note = "Vorbereitung: Brief vom Rüstmeister vor UBRS looten, Drakkisaths Kugel berühren." },
		},
	},
	{
		id = "onyxia_a",
		name = "Onyxias Hort (Allianz · Kommend)",
		category = "Raid",
		faction = "Alliance",
		zone = "Burning Steppes", x = 84.6, y = 68.8,
		itemKey = 16309,
		steps = {
			{ questID = 4182, title = "Drachkin-Bedrohung", note = "Helendis Flussbau in Morgans Wacht (Brennende Steppe)." },
			{ questID = 4183, title = "Die wahren Meister (1)", note = "Brief nach Seenhain zu Magistrat Solomon bringen." },
			{ questID = 4184, title = "Die wahren Meister (2)", note = "Nach Sturmwind zu Hochlord Bolvar Fordragon." },
			{ questID = 4185, title = "Die wahren Meister (3)", note = "Mit Lady Katrana Prestor sprechen." },
			{ questID = 4186, title = "Die wahren Meister (4)", note = "Zurück nach Seenhain & Morgans Wacht." },
			{ questID = 4223, title = "Die wahren Meister (5)", note = "Marschall Maxwell in Morgans Wacht." },
			{ questID = 4224, title = "Die wahren Meister (6)", note = "Zerknitterte Notiz in BRD finden." },
			{ questID = 4241, title = "Marschall Windsor (BRD)", note = "Marschall Windsor im BRD-Gefängnis besuchen." },
			{ questID = 4242, title = "Verlorene Hoffnung", note = "Bericht an Marschall Maxwell." },
			{ questID = 4264, title = "Eine zerknitterte Notiz", note = "Drop von BRD-Mobs -> Windsor übergeben." },
			{ questID = 4282, title = "Ein Funken Hoffnung", note = "Infos von General Zornesschmied & Golemlord Argelmach." },
			{ questID = 4322, title = "Gefängnisausbruch!", note = "Marschall Windsor aus BRD eskortieren." },
			{ questID = 6402, title = "Treffen in Sturmwind", note = "Große Sturmwind-Parade mit Windsor." },
			{ questID = 6403, title = "Die große Maskerade", note = "Lady Prestor entlarven -> Winterquell." },
			{ questID = 6502, title = "Blut des Schwarzdrachen-Champions", note = "General Drakkisath in UBRS -> Drachenfeueramulett." },
		},
	},
	{
		id = "onyxia_h",
		name = "Onyxias Hort (Horde · Kommend)",
		category = "Raid",
		faction = "Horde",
		zone = "Badlands", x = 5.8, y = 47.6,
		itemKey = 16309,
		steps = {
			{ questID = 4903, title = "Befehl des Kriegsherrn", note = "Kriegsherr Bluthauer in Kargath -> LBRS Bosse + Dokumente." },
			{ questID = 4941, title = "Eitriggs Weisheit", note = "Mit Eitrigg & Thrall in Orgrimmar sprechen." },
			{ questID = 4974, title = "Für die Horde!", note = "Kriegshäuptling Rend Schwarzfaust in UBRS töten." },
			{ questID = 6566, title = "Was der Wind erzählt", note = "Thrall in Orgrimmar." },
			{ questID = 6567, title = "Der Champion der Horde", note = "Rexxar in Desolace / Feralas finden." },
			{ questID = 6568, title = "Das Testament von Rexxar", note = "Myranda die Vettel in den Westlichen Pestländern." },
			{ questID = 6569, title = "Augen der Täuschung", note = "20 Schwarze Drachkinaugen aus UBRS." },
			{ questID = 6570, title = "Glutschwinge", note = "Mit Glutschwinge in den Düstermarschen sprechen." },
			{ questID = 6582, title = "Die Prüfung der Schädel (1-3)", note = "3 Welt-Drachen in Winterquell, Sumpf & Tanaris." },
			{ questID = 6584, title = "Die Prüfung der Schädel: Axtroz", note = "Axtroz im Sumpfland töten." },
			{ questID = 6585, title = "Aufstieg...", note = "Zurück zu Rexxar." },
			{ questID = 6601, title = "Blut des Schwarzdrachen-Champions", note = "General Drakkisath in UBRS -> Drachenfeueramulett." },
		},
	},
}

-- ============================================================================
-- 2. ALL WARCRAFT FOREVER 5-MAN DUNGEONS: ATLAS SCHEMATICS, BOSSES & QUEST CHAINS
-- ============================================================================
PluribusCodex.INSTANCES = {
	{
		id = "rfc", name = "Der Flammenschlund (RFC)", kind = "Dungeon", level = "13–18", players = 5,
		zone = "Orgrimmar", x = 52.8, y = 49.0, atlasKey = "RFC",
		mapZoneKeys = { "ragefire chasm", "der flammenschlund", "flammenschlund" },
		entrancePin = { x = 14, y = 20 },
		corridors = { { 14, 20, 36, 42 }, { 36, 42, 62, 34 }, { 36, 42, 60, 68 }, { 60, 68, 84, 72 } },
		layout = "Eingang (Kluft der Schatten) -> 1. Oggleflint -> 2. Taragaman der Hungerleider -> 3. Jergosh der Herbeirufer -> 4. Bazzalan.",
		bosses = {
			{ num = 1, name = "Oggleflint", x = 36, y = 42, tank = "Spalten abwenden.", heal = "Moderate Gruppe.", dps = "Troggs zuerst fokussieren." },
			{ num = 2, name = "Taragaman der Hungerleider", x = 62, y = 34, tank = "Nicht in die Lava kicken lassen (Rücken zur Felswand!).", heal = "Feuernova gegenheilen.", dps = "Abstand zur Lava halten." },
			{ num = 3, name = "Jergosh der Herbeirufer", x = 60, y = 68, tank = "Fluch der Schwäche ignorieren, Zauber kicken.", heal = "Feuerbrand heilen.", dps = "Kultisten-Adds zuerst." },
			{ num = 4, name = "Bazzalan", x = 84, y = 72, tank = "Kleine Patrouille vorher pullen.", heal = "Gift-Schaden beachten.", dps = "Voller Schaden auf Boss." },
		},
		quests = {
			{ q = 5728, name = "Verborgene Feinde", npc = "Thrall", zone = "Orgrimmar", x = 31.6, y = 37.8, faction = "Horde", minLvl = 12,
			  pre = {
				  { q = 5726, name = "Verborgene Feinde (1)", npc = "Thrall", zone = "Orgrimmar", x = 31.6, y = 37.8 },
				  { q = 5727, name = "Verborgene Feinde (2)", npc = "Neeru Feuerklinge", zone = "Orgrimmar", x = 49.6, y = 50.4 },
			  } },
			{ q = 5722, name = "Die Suche nach dem verlorenen Ranzen", npc = "Rahauro", zone = "Thunder Bluff", x = 70.4, y = 29.6, faction = "Horde", minLvl = 12 },
			{ q = 5723, name = "Die Macht des Feindes auf die Probe stellen", npc = "Rahauro", zone = "Thunder Bluff", x = 70.4, y = 29.6, faction = "Horde", minLvl = 12 },
			{ q = 5725, name = "Die Macht zu vernichten...", npc = "Varimathras", zone = "Undercity", x = 56.2, y = 92.2, faction = "Horde", minLvl = 13 },
			{ q = 5761, name = "Die Vernichtung der Bestie", npc = "Neeru Feuerklinge", zone = "Orgrimmar", x = 49.6, y = 50.4, faction = "Horde", minLvl = 13 },
		},
	},
	{
		id = "wc", name = "Höhlen des Wehklagens (WC)", kind = "Dungeon", level = "17–24", players = 5,
		zone = "The Barrens", x = 46.0, y = 35.7, atlasKey = "WC",
		mapZoneKeys = { "wailing caverns", "höhlen des wehklagens", "die höhlen des wehklagens" },
		entrancePin = { x = 48, y = 14 },
		corridors = { { 48, 14, 24, 34 }, { 24, 34, 20, 62 }, { 48, 14, 72, 34 }, { 72, 34, 80, 66 }, { 48, 14, 50, 82 } },
		layout = "4 Druiden des Giftzahns (Anacondra, Cobrahn, Pythas, Serpentis) -> Skum -> Verdan -> Naralex-Eskorte -> Mutanus der Verschlinger.",
		bosses = {
			{ num = 1, name = "Lady Anacondra & Lord Cobrahn", x = 24, y = 34, tank = "Heilende Berührung & Schlaf kicken!", heal = "Gift & Schlaf im Blick.", dps = "Adds zuerst, Zauber unterbrechen." },
			{ num = 2, name = "Lord Pythas & Skum", x = 20, y = 62, tank = "Blitzschlag kicken.", heal = "Stabile Tankheilung.", dps = "Fokus auf Boss." },
			{ num = 3, name = "Lord Serpentis & Verdan", x = 80, y = 66, tank = "Verdan schlägt extrem hart zu — Def-CDs!", heal = "Spitzenheilung bei Verdan!", dps = "Serpentis kicken, dann Verdan bursten." },
			{ num = 4, name = "Mutanus der Verschlinger", x = 50, y = 82, tank = "Nach Naralex-Eskorte spotten & Schlaf kicken.", heal = "Hoher Schaden während Schlaf.", dps = "Alle Wellen + Mutanus schnell töten." },
		},
		quests = {
			{ q = 914, name = "Die Anführer des Giftzahns", npc = "Nara Wildmähne", zone = "Thunder Bluff", x = 75.6, y = 31.4, faction = "Horde", minLvl = 15,
			  pre = { { q = 886, name = "Die Oasen des Brachlands", npc = "Erzdruide Hamuul", zone = "Thunder Bluff", x = 78.6, y = 28.6 } } },
			{ q = 1486, name = "Deviatbälge", npc = "Nalpak", zone = "The Barrens", x = 46.0, y = 35.7, faction = "Neutral", minLvl = 15 },
			{ q = 1487, name = "Deviatvernichtung", npc = "Ebru", zone = "The Barrens", x = 46.0, y = 35.7, faction = "Neutral", minLvl = 15 },
			{ q = 959, name = "Ärger auf den Docks", npc = "Kranführer Bigglefuzz", zone = "The Barrens", x = 63.0, y = 37.6, faction = "Neutral", minLvl = 14 },
			{ q = 1491, name = "Klugheitsgetränke", npc = "Mebok Mizzyrix", zone = "The Barrens", x = 62.4, y = 37.6, faction = "Neutral", minLvl = 15,
			  pre = { { q = 865, name = "Raptorhörner", npc = "Mebok Mizzyrix", zone = "The Barrens", x = 62.4, y = 37.6 } } },
		},
	},
	{
		id = "dm", name = "Die Todesminen (DM)", kind = "Dungeon", level = "17–24", players = 5,
		zone = "Westfall", x = 42.5, y = 71.7, atlasKey = "DM",
		mapZoneKeys = { "the deadmines", "deadmines", "die todesminen", "todesminen" },
		entrancePin = { x = 10, y = 48 },
		corridors = { { 10, 48, 28, 48 }, { 28, 48, 46, 36 }, { 46, 36, 62, 54 }, { 62, 54, 78, 54 }, { 78, 54, 90, 42 } },
		layout = "1. Rhahk'Zor -> 2. Sneed (Schredder) -> 3. Gilnid -> Kanonentor -> 4. Mr. Smite -> 5. Kapitän Grünhaut -> 6. Edwin van Cleef (Schiff).",
		bosses = {
			{ num = 1, name = "Rhahk'Zor", x = 28, y = 48, tank = "2 Wachen abspotten.", heal = "Einfacher Startboss.", dps = "Wachen zuerst." },
			{ num = 2, name = "Sneeds Schredder", x = 46, y = 36, tank = "Nach Zerstörung des Schredders Sneed sofort spotten.", heal = "Geringer Schaden.", dps = "Schredder -> Sneed." },
			{ num = 3, name = "Gilnid", x = 62, y = 54, tank = "Gießerei-Adds vorher säubern.", heal = "Geschmolzenes Metall heilen.", dps = "Fokus auf Gilnid." },
			{ num = 4, name = "Mr. Smite", x = 78, y = 54, tank = "Bei 66% & 33% Stun — sofort Aggro halten nach Waffenwechsel!", heal = "Hoher Schaden in Phase 3 (Hammer).", dps = "2 Piraten zuerst töten." },
			{ num = 5, name = "Edwin van Cleef", x = 90, y = 42, tank = "2 Defias-Leibwächter am Start + 2 bei 50% abspotten.", heal = "Starker Schaden bei Adds.", dps = "Adds CC/Fokus, dann Van Cleef." },
		},
		quests = {
			{ q = 166, name = "Die Bruderschaft der Defias (Van Cleef)", npc = "Gryan Starkmantel", zone = "Westfall", x = 56.3, y = 47.5, faction = "Alliance", minLvl = 15,
			  pre = {
				  { q = 65,  name = "Die Bruderschaft der Defias (1)", npc = "Gryan Starkmantel", zone = "Westfall", x = 56.3, y = 47.5 },
				  { q = 132, name = "Die Bruderschaft der Defias (2)", npc = "Wiley der Schwarze", zone = "Redridge Mountains", x = 26.6, y = 45.3 },
				  { q = 141, name = "Die Bruderschaft der Defias (3)", npc = "Gryan Starkmantel", zone = "Westfall", x = 56.3, y = 47.5 },
				  { q = 155, name = "Die Bruderschaft der Defias (Eskorte)", npc = "Der Defias-Verräter", zone = "Westfall", x = 42.6, y = 71.7 },
			  } },
			{ q = 214, name = "Rote Seidenkopftücher", npc = "Späherin Riell", zone = "Westfall", x = 56.7, y = 47.4, faction = "Alliance", minLvl = 15 },
			{ q = 167, name = "Oh Bruder...", npc = "Wilder Distel", zone = "Stormwind City", x = 65.4, y = 21.2, faction = "Alliance", minLvl = 15 },
			{ q = 168, name = "Erinnerungen sammeln", npc = "Wilder Distel", zone = "Stormwind City", x = 65.4, y = 21.2, faction = "Alliance", minLvl = 15 },
			{ q = 2040, name = "Unterirdischer Angriff", npc = "Shoni die Stille", zone = "Stormwind City", x = 55.6, y = 12.6, faction = "Alliance", minLvl = 15 },
		},
	},
	{
		id = "sfk", name = "Burg Schattenfang (SFK)", kind = "Dungeon", level = "22–30", players = 5,
		zone = "Silverpine Forest", x = 44.8, y = 67.8, atlasKey = "SFK",
		mapZoneKeys = { "shadowfang keep", "burg schattenfang" },
		entrancePin = { x = 14, y = 80 },
		corridors = { { 14, 80, 32, 66 }, { 32, 66, 52, 54 }, { 52, 54, 70, 42 }, { 70, 42, 84, 20 } },
		layout = "1. Rethilgore -> 2. Klingenklaues Hof -> 3. Kommandant Frühlingtal -> 4. Fenrus -> 5. Wolfmeister Nandos -> 6. Erzmagier Arugal.",
		bosses = {
			{ num = 1, name = "Rethilgore", x = 32, y = 66, tank = "Gefangene danach befreien für Türöffnung.", heal = "Lockerer Auftakt.", dps = "Schnell besiegen." },
			{ num = 2, name = "Baron Silberlein & Frühlingtal", x = 52, y = 54, tank = "Heilung von Frühlingtal kicken!", heal = "Fluch/Schatten gegenheilen.", dps = "Unterbrechen." },
			{ num = 3, name = "Fenrus & Nandos", x = 70, y = 42, tank = "Wölfe abspotten.", heal = "Stabil auf Tank.", dps = "Wölfe zuerst." },
			{ num = 4, name = "Erzmagier Arugal", x = 84, y = 20, tank = "Arugal teleportiert sich — in Sichtlinie locken!", heal = "Gedankenkontrolle (Fluch) sofort überstehen/CC!", dps = "LoS nutzen, kontrollierte Spieler sheepen/rooten!" },
		},
		quests = {
			{ q = 1013, name = "Das Buch von Ur", npc = "Hüter Bel'dugur", zone = "Undercity", x = 54.0, y = 54.6, faction = "Horde", minLvl = 18 },
			{ q = 1014, name = "Arugal muss sterben", npc = "Dalar Morgendämmer", zone = "Silverpine Forest", x = 44.2, y = 39.8, faction = "Horde", minLvl = 20 },
			{ q = 1098, name = "Todespirscher in Burg Schattenfang", npc = "Hoch-Exekutor Hadrec", zone = "Silverpine Forest", x = 43.4, y = 40.8, faction = "Horde", minLvl = 18 },
		},
	},
	{
		id = "bfd", name = "Tiefschwarze Grotte (BFD)", kind = "Dungeon", level = "24–32", players = 5,
		zone = "Ashenvale", x = 14.5, y = 14.2, atlasKey = "BFD",
		mapZoneKeys = { "blackfathom deeps", "tiefschwarze grotte" },
		entrancePin = { x = 12, y = 24 },
		corridors = { { 12, 24, 32, 34 }, { 32, 34, 52, 52 }, { 52, 52, 72, 62 }, { 72, 62, 88, 76 } },
		layout = "1. Ghamoo-ra -> 2. Lady Sarevess -> 3. Gelihast -> 4. Baron Aquanis -> 5. Twilight Lord Kelris -> 6. Aku'mai (4 Kerzen einzeln!).",
		bosses = {
			{ num = 1, name = "Ghamoo-ra & Lady Sarevess", x = 32, y = 34, tank = "Frostnova-Adds einfangen.", heal = "Eis-Schaden heilen.", dps = "Naga-Adds zuerst." },
			{ num = 2, name = "Gelihast & Baron Aquanis", x = 52, y = 52, tank = "Murlocs im Raum vorsichtig pullen.", heal = "Frostblitze heilen.", dps = "Fokus auf Boss." },
			{ num = 3, name = "Zwielichtlord Kelris", x = 72, y = 62, tank = "Gedankenschlag & Schlaf kicken!", heal = "NICHT alle 4 Kerzen gleichzeitig anzünden!", dps = "Kerzen EINZELN zünden -> Wellen töten!" },
			{ num = 4, name = "Aku'mai", x = 88, y = 76, tank = "Boss von der Gruppe wegdrehen (Atem).", heal = "Giftwolken dispellen.", dps = "Aus dem Giftatem raus." },
		},
		quests = {
			{ q = 971, name = "Wissen in der Tiefe", npc = "Gerrig Knochengriff", zone = "Ironforge", x = 50.8, y = 5.6, faction = "Alliance", minLvl = 18 },
			{ q = 1275, name = "Erforschung der Verderbnis", npc = "Gershala Nachtwisper", zone = "Darkshore", x = 38.4, y = 43.0, faction = "Alliance", minLvl = 18 },
			{ q = 1198, name = "Auf der Suche nach Thaelrid", npc = "Argentumwache Manados", zone = "Darnassus", x = 55.2, y = 23.6, faction = "Alliance", minLvl = 18 },
			{ q = 6562, name = "Ärger in der Tiefe", npc = "Je'neu Sancrea", zone = "Ashenvale", x = 11.6, y = 34.4, faction = "Horde", minLvl = 19 },
			{ q = 6564, name = "Treue zu den Alten Göttern", npc = "Je'neu Sancrea", zone = "Ashenvale", x = 11.6, y = 34.4, faction = "Horde", minLvl = 21,
			  pre = { { q = 6563, name = "Die Essenz von Aku'mai", npc = "Je'neu Sancrea", zone = "Ashenvale", x = 11.6, y = 34.4 } } },
		},
	},
	{
		id = "stockades", name = "Das Verlies (Stockade)", kind = "Dungeon", level = "24–32", players = 5,
		zone = "Stormwind City", x = 50.5, y = 66.2, atlasKey = "Stockades",
		mapZoneKeys = { "the stockade", "stormwind stockade", "das verlies", "verlies von sturmwind" },
		entrancePin = { x = 50, y = 14 },
		corridors = { { 50, 14, 50, 48 }, { 50, 48, 20, 62 }, { 50, 48, 80, 62 }, { 50, 48, 50, 84 } },
		layout = "Zentrale Kreuzung -> Westflügel (Targorr) | Südflügel (Kam Tiefenzorn) | Ostflügel (Bazil Thredd & Dextren Ward).",
		bosses = {
			{ num = 1, name = "Targorr der Schreckliche", x = 20, y = 62, tank = "Fliehende Mobs abfangen (Body-Pull-Gefahr!).", heal = "Achtung vor zusätzlichen Räumen.", dps = "Fliehende Gegner verlangsamen!" },
			{ num = 2, name = "Kam Tiefenzorn", x = 50, y = 84, tank = "Zelle erst freiräumen.", heal = "Stabil.", dps = "Fokus auf Boss." },
			{ num = 3, name = "Bazil Thredd & Dextren Ward", x = 80, y = 62, tank = "Dextren Ward wirkt Furcht — in leere Zelle ziehen!", heal = "Nach Furcht schnell nachheilen.", dps = "Keine Nachbarzellen pullen!" },
		},
		quests = {
			{ q = 377, name = "Verbrechen und Strafe", npc = "Ratsmann Millstipe", zone = "Duskwood", x = 72.6, y = 47.6, faction = "Alliance", minLvl = 22 },
			{ q = 386, name = "Was man sät...", npc = "Wachmann Bergrimm", zone = "Redridge Mountains", x = 30.0, y = 41.4, faction = "Alliance", minLvl = 22 },
			{ q = 387, name = "Niederschlagung des Aufstands", npc = "Wärter Thelwater", zone = "Stormwind City", x = 50.2, y = 66.8, faction = "Alliance", minLvl = 22 },
			{ q = 388, name = "Die Farbe des Blutes", npc = "Nikova Raskol", zone = "Stormwind City", x = 73.6, y = 46.8, faction = "Alliance", minLvl = 22 },
			{ q = 391, name = "Aufstand im Verlies", npc = "Wärter Thelwater", zone = "Stormwind City", x = 50.2, y = 66.8, faction = "Alliance", minLvl = 22,
			  pre = { { q = 387, name = "Niederschlagung des Aufstands", npc = "Wärter Thelwater", zone = "Stormwind City", x = 50.2, y = 66.8 } } },
		},
	},
	{
		id = "gnomer", name = "Gnomeregan", kind = "Dungeon", level = "29–38", players = 5,
		zone = "Dun Morogh", x = 24.0, y = 39.8, atlasKey = "Gnomeregan",
		mapZoneKeys = { "gnomeregan" },
		entrancePin = { x = 14, y = 20 },
		corridors = { { 14, 20, 34, 34 }, { 34, 34, 54, 48 }, { 54, 48, 72, 62 }, { 72, 62, 88, 78 } },
		layout = "1. Grubbis -> 2. Verflüssiger 9000 -> 3. Elektrokutionierer 6000 -> 4. Meuteverprügler 9-60 -> 5. Robogenieur Thermadraht.",
		bosses = {
			{ num = 1, name = "Verflüssiger 9000", x = 34, y = 34, tank = "Kleine Schleime binden.", heal = "Strahlung/Gift heilen.", dps = "Schleime schnell AoE." },
			{ num = 2, name = "Elektrokutionierer 6000", x = 54, y = 48, tank = "Kettenblitz — verteilt stehen.", heal = "Gruppenschaden heilen.", dps = "Alarmsirenen sofort töten!" },
			{ num = 3, name = "Meuteverprügler 9-60", x = 72, y = 62, tank = "Bei Pummel-Buff Def-CD ziehen.", heal = "Starker Tankschaden.", dps = "Hinter dem Boss stehen." },
			{ num = 4, name = "Robogenieur Thermadraht", x = 88, y = 78, tank = "Wandelnde Bomben meiden!", heal = "Verteilt stehen wegen Bomben-AoE.", dps = "1 Spieler drückt Knöpfe an den Säulen & Bomben töten!" },
		},
		quests = {
			{ q = 2922, name = "Rettet Techbots Hirn!", npc = "Tüftlermeister Oberfunks", zone = "Ironforge", x = 69.2, y = 50.0, faction = "Alliance", minLvl = 26 },
			{ q = 2924, name = "Grundlegende Kunstgriffe", npc = "Klockmort Spannerspan", zone = "Ironforge", x = 68.2, y = 46.2, faction = "Alliance", minLvl = 26 },
			{ q = 2929, name = "Der große Verrat", npc = "Hoch-Tüftler Mekkadrill", zone = "Ironforge", x = 69.2, y = 49.0, faction = "Alliance", minLvl = 28 },
			{ q = 2841, name = "Maschinenkriege", npc = "Nogg", zone = "Orgrimmar", x = 75.8, y = 25.2, faction = "Horde", minLvl = 26,
			  pre = { { q = 2842, name = "Chefingenieur Scooty", npc = "Scooty", zone = "Stranglethorn Vale", x = 27.4, y = 77.4 } } },
		},
	},
	{
		id = "rfk", name = "Kral der Klingenhauer (RFK)", kind = "Dungeon", level = "29–38", players = 5,
		zone = "The Barrens", x = 42.2, y = 89.5, atlasKey = "RFK",
		mapZoneKeys = { "razorfen kraul", "kral der klingenhauer" },
		entrancePin = { x = 14, y = 60 },
		corridors = { { 14, 60, 34, 48 }, { 34, 48, 56, 36 }, { 56, 36, 76, 52 }, { 76, 52, 88, 66 } },
		layout = "1. Roogug -> 2. Aggem Dornfluch -> 3. Todessprecher Jargba -> 4. Oberanführer Rammhauer -> 5. Agathelos -> 6. Charlga Klingenflanke.",
		bosses = {
			{ num = 1, name = "Aggem & Jargba", x = 34, y = 48, tank = "Gedankenkontrolle von Jargba kicken!", heal = "Magie dispellen.", dps = "Kicken & Adds zuerst." },
			{ num = 2, name = "Oberanführer Rammhauer", x = 56, y = 36, tank = "2 Eber-Begleiter abspotten.", heal = "Stabile Tankheilung.", dps = "Adds dann Boss." },
			{ num = 3, name = "Charlga Klingenflanke", x = 88, y = 66, tank = "Kettenblitz & Wucherwurzeln kicken!", heal = "Gruppen-Kettenblitz gegenheilen.", dps = "Verteilt stehen, kicken!" },
		},
		quests = {
			{ q = 1101, name = "Die Greisin des Krals", npc = "Falfindel Wegbahner", zone = "Darnassus", x = 41.2, y = 84.8, faction = "Alliance", minLvl = 29 },
			{ q = 1109, name = "Geht, guckt, Guano", npc = "Meisterapotheker Faranell", zone = "Undercity", x = 48.8, y = 69.2, faction = "Horde", minLvl = 27 },
			{ q = 1102, name = "Ein schreckliches Schicksal", npc = "Auld Steinklinge", zone = "Thunder Bluff", x = 36.2, y = 59.8, faction = "Horde", minLvl = 29 },
			{ q = 1142, name = "Die Sterblichkeit schwindet", npc = "Heralath Fallowbrook", zone = "The Barrens", x = 42.2, y = 89.5, faction = "Alliance", minLvl = 25 },
		},
	},
	{
		id = "sm", name = "Scharlachrotes Kloster (SM)", kind = "Dungeon", level = "30–42", players = 5,
		zone = "Tirisfal Glades", x = 85.3, y = 32.2, atlasKey = "SM",
		mapZoneKeys = { "scarlet monastery", "scharlachrotes kloster", "das scharlachrote kloster" },
		entrancePin = { x = 50, y = 86 },
		corridors = { { 50, 86, 20, 56 }, { 50, 86, 38, 32 }, { 50, 86, 66, 32 }, { 50, 86, 84, 56 } },
		layout = "4 Flügel: Friedhof (Lv30-34) | Bibliothek (Lv33-38, Schlüssel!) | Waffenkammer (Lv35-40, Herod) | Kathedrale (Lv37-42, Mograine & Weißsträhne).",
		bosses = {
			{ num = 1, name = "Blutmagier Thalnos (Friedhof)", x = 20, y = 56, tank = "Feuernova unterbrechen.", heal = "Schattenblitz heilen.", dps = "Schneller Fokus." },
			{ num = 2, name = "Arkanist Doan (Bibliothek)", x = 38, y = 32, tank = "Bei Arkanexplosion hinter Säule (LoS)!", heal = "Stille beachten, nach Detonation heilen.", dps = "Bei Blase sofort weglaufen -> Schlüssel aus Truhe!" },
			{ num = 3, name = "Herod (Waffenkammer)", x = 66, y = 32, tank = "Bei 'Klingen des Lichts' (Wirbelwind) Abstand halten.", heal = "Nach dem Tod spawnen ~20 Novizen — Mana sparen.", dps = "Während Wirbelwind raus aus Melee!" },
			{ num = 4, name = "Mograine & Weißsträhne (Kathedrale)", x = 84, y = 56, tank = "Weißsträhne unterbrechen wenn sie Mograine rezzt!", heal = "Tiefschlaf trifft alle — HoTs vorher setzen.", dps = "Nach Schlaf zuerst Weißsträhne nuken & kicken!" },
		},
		quests = {
			{ q = 1053, name = "Im Namen des Lichts", npc = "Raleigh der Fromme", zone = "Hillsbrad Foothills", x = 51.4, y = 58.6, faction = "Alliance", minLvl = 34,
			  pre = {
				  { q = 1051, name = "Vorrels Rache", npc = "Bruder Anton", zone = "Desolace", x = 66.4, y = 7.8 },
				  { q = 1052, name = "Auf dem Scharlachroten Pfad", npc = "Raleigh der Fromme", zone = "Hillsbrad Foothills", x = 51.4, y = 58.6 },
			  } },
			{ q = 1048, name = "In das Scharlachrote Kloster", npc = "Varimathras", zone = "Undercity", x = 56.2, y = 92.2, faction = "Horde", minLvl = 33 },
			{ q = 1049, name = "Kompendium der Gefallenen", npc = "Sage Wahrheitssucher", zone = "Thunder Bluff", x = 34.6, y = 47.2, faction = "Horde", minLvl = 30 },
			{ q = 1113, name = "Herzen des Eifers", npc = "Meisterapotheker Faranell", zone = "Undercity", x = 48.8, y = 69.2, faction = "Horde", minLvl = 30 },
			{ q = 1050, name = "Mythologie der Titanen", npc = "Bibliothekar Mae Paledust", zone = "Ironforge", x = 74.6, y = 11.8, faction = "Alliance", minLvl = 30 },
		},
	},
	{
		id = "rfd", name = "Hügel der Klingenhauer (RFD)", kind = "Dungeon", level = "37–46", players = 5,
		zone = "The Barrens", x = 49.0, y = 95.6, atlasKey = "RFD",
		mapZoneKeys = { "razorfen downs", "hügel der klingenhauer" },
		entrancePin = { x = 14, y = 46 },
		corridors = { { 14, 46, 36, 34 }, { 36, 34, 58, 52 }, { 58, 52, 76, 36 }, { 58, 52, 86, 70 } },
		layout = "1. Tuten'kash (Gong!) -> 2. Mordresh Feuerauge -> 3. Nimmersatt -> 4. Amnennar der Kältebringer.",
		bosses = {
			{ num = 1, name = "Tuten'kash", x = 36, y = 34, tank = "Gong 3x schlagen, Wellen sauber tanken.", heal = "Gift-Fluch heilen.", dps = "Spinnen-Wellen AoE." },
			{ num = 2, name = "Mordresh Feuerauge", x = 58, y = 52, tank = "Erst Skelette auf dem Platz säubern!", heal = "Feuernova gegenheilen.", dps = "Mordresh kicken." },
			{ num = 3, name = "Nimmersatt", x = 76, y = 36, tank = "Krankheitswolke wegdrehen.", heal = "Krankheit entfernen.", dps = "Schnell umhauen." },
			{ num = 4, name = "Amnennar der Kältebringer", x = 86, y = 70, tank = "Frostnova & Skelett-Adds einsammeln.", heal = "Magie dispellen.", dps = "Skelette sofort töten, Frostblitz kicken." },
		},
		quests = {
			{ q = 3636, name = "Bringt das Licht", npc = "Erzbischof Benedictus", zone = "Stormwind City", x = 39.6, y = 27.6, faction = "Alliance", minLvl = 37 },
			{ q = 3341, name = "Bringt das Ende", npc = "Andrew Brownell", zone = "Undercity", x = 72.2, y = 33.4, faction = "Horde", minLvl = 37 },
			{ q = 6626, name = "Ein böses Omen", npc = "Myriam Mondblüte", zone = "The Barrens", x = 49.0, y = 95.6, faction = "Neutral", minLvl = 35 },
		},
	},
	{
		id = "ulda", name = "Uldaman", kind = "Dungeon", level = "41–51", players = 5,
		zone = "Badlands", x = 42.8, y = 13.4, atlasKey = "Uldaman",
		mapZoneKeys = { "uldaman" },
		entrancePin = { x = 14, y = 24 },
		corridors = { { 14, 24, 34, 32 }, { 34, 32, 54, 48 }, { 54, 48, 72, 62 }, { 72, 62, 88, 78 } },
		layout = "1. Revelosh -> 2. Eisenaya -> 3. Uralter Steinbewahrer -> 4. Galgann Feuerhammer -> 5. Grimlok -> 6. Archaedas (Lv47!).",
		bosses = {
			{ num = 1, name = "Revelosh & Eisenaya", x = 34, y = 32, tank = "Kettenblitz kicken; Eisenaya dreht sich.", heal = "Stabil.", dps = "Fokus." },
			{ num = 2, name = "Uralter Steinbewahrer & Galgann", x = 54, y = 48, tank = "Sandstürmen ausweichen!", heal = "Aus dem Sandsturm laufen.", dps = "Adds bei Galgann zuerst." },
			{ num = 3, name = "Grimlok", x = 72, y = 62, tank = "Blutlust & Kettenblitz kicken!", heal = "Magie entfernen.", dps = "Basilisk zuerst, dann Grimlok." },
			{ num = 4, name = "Archaedas", x = 88, y = 78, tank = "Bei 66% & 33% wachen Steingolems auf — sofort binden!", heal = "Hoher Gruppenschaden in Phase 3!", dps = "Golems AoE oder Archaedas am Ende voll bursten!" },
		},
		quests = {
			{ q = 704, name = "Agmonds Schicksal", npc = "Prospektor Eisenband", zone = "Loch Modan", x = 65.8, y = 65.6, faction = "Alliance", minLvl = 38 },
			{ q = 2200, name = "Zurück nach Uldaman", npc = "Historiker Karnik", zone = "Ironforge", x = 77.4, y = 11.8, faction = "Alliance", minLvl = 38,
			  pre = { { q = 2398, name = "Die verschollenen Zwerge", npc = "Prospektor Sturmlanze", zone = "Ironforge", x = 74.6, y = 11.8 } } },
			{ q = 2278, name = "Die Platinscheiben", npc = "Stein der Weisen", zone = "Badlands", x = 42.8, y = 13.4, faction = "Neutral", minLvl = 40 },
			{ q = 2418, name = "Kraftsteine", npc = "Rigglefuzz", zone = "Badlands", x = 42.4, y = 52.8, faction = "Neutral", minLvl = 36 },
			{ q = 2283, name = "Die Wiederbeschaffung der Halskette", npc = "Dran Droffers", zone = "Orgrimmar", x = 59.4, y = 36.8, faction = "Horde", minLvl = 38 },
		},
	},
	{
		id = "zf", name = "Zul'Farrak (ZF)", kind = "Dungeon", level = "44–50", players = 5,
		zone = "Tanaris", x = 38.7, y = 20.0, atlasKey = "ZF",
		mapZoneKeys = { "zul'farrak", "zulfarrak" },
		entrancePin = { x = 50, y = 88 },
		corridors = { { 50, 88, 76, 62 }, { 50, 88, 50, 56 }, { 50, 56, 26, 46 }, { 50, 56, 52, 24 }, { 52, 24, 78, 22 } },
		layout = "Eingang -> 1. Antu'sul -> 2. Hexendoktor Zum'rah -> 3. Pyramiden-Event -> 4. Gahz'rilla (Gong) -> 5. Häuptling Ukorz.",
		bosses = {
			{ num = 1, name = "Antu'sul", x = 76, y = 62, tank = "Heilwelle & Totems sofort zerstören.", heal = "Viele kleine Basilisken-Adds.", dps = "Heiltotems sofort kaputthauen!" },
			{ num = 2, name = "Hexendoktor Zum'rah", x = 50, y = 56, tank = "Heilwelle & Schattenblitzsalve kicken!", heal = "Gräber nicht aus Versehen öffnen.", dps = "Schutzzaubertotem zerstören." },
			{ num = 3, name = "Pyramiden-Event", x = 26, y = 46, tank = "Oben auf der Treppe mit den NPCs verteidigen.", heal = "Wellen nonstop — kurze Trinkpausen nutzen.", dps = "AoE auf die Trolle, dann Sergeant Bly." },
			{ num = 4, name = "Gahz'rilla", x = 52, y = 24, tank = "Mit Rücken zur Wand tanken (Knockback!).", heal = "Frost-Atem & Stomp heilen.", dps = "Vorsicht vor Fallschaden." },
			{ num = 5, name = "Häuptling Ukorz Sandwüter", x = 78, y = 22, tank = "Ruuzlu & Ukorz trennen/tanken.", heal = "Spalten & Wirbelwind beachten.", dps = "Ruuzlu zuerst, dann Ukorz." },
		},
		quests = {
			{ q = 2865, name = "Skarabäuspanzer", npc = "Tran'rek", zone = "Tanaris", x = 51.6, y = 26.8, faction = "Neutral", minLvl = 40 },
			{ q = 3042, name = "Troll-Härter", npc = "Trenton Lichthammer", zone = "Tanaris", x = 51.4, y = 28.6, faction = "Neutral", minLvl = 40 },
			{ q = 2768, name = "Wünschel-mato-Rute", npc = "Chefingenieur Bilgewhizzle", zone = "Tanaris", x = 52.4, y = 28.4, faction = "Neutral", minLvl = 40 },
			{ q = 2770, name = "Gahz'rilla", npc = "Wizzle Messingbolzen", zone = "Thousand Needles", x = 78.2, y = 77.0, faction = "Neutral", minLvl = 40 },
			{ q = 2846, name = "Tiara der Tiefen", npc = "Tabetha", zone = "Dustwallow Marsh", x = 46.0, y = 57.0, faction = "Neutral", minLvl = 40 },
			{ q = 3527, name = "Die Prophezeiung von Mosh'aru", npc = "Yeh'kinya", zone = "Tanaris", x = 67.0, y = 22.4, faction = "Neutral", minLvl = 40,
			  pre = { { q = 3520, name = "Kreischergeister", npc = "Yeh'kinya", zone = "Tanaris", x = 67.0, y = 22.4 } } },
		},
	},
	{
		id = "mara", name = "Maraudon", kind = "Dungeon", level = "46–55", players = 5,
		zone = "Desolace", x = 29.1, y = 62.5, atlasKey = "Maraudon",
		mapZoneKeys = { "maraudon" },
		entrancePin = { x = 16, y = 30 },
		corridors = { { 16, 30, 38, 22 }, { 16, 30, 38, 56 }, { 38, 22, 62, 42 }, { 38, 56, 62, 42 }, { 62, 42, 86, 68 } },
		layout = "Orange (Noxxion, Schlingwurzler) | Lila (Lord Schlangenzunge) -> Celebras (Zepter!) -> Erdrutsch -> Tüftler Gizlock -> Faulschlamm -> Prinzessin Theradras.",
		bosses = {
			{ num = 1, name = "Noxxion & Schlingwurzler", x = 38, y = 22, tank = "Noxxion teilt sich in Adds — alle einfangen.", heal = "Gift entfernen.", dps = "Kleine Elementare sofort AoE." },
			{ num = 2, name = "Celebras der Verbannte", x = 62, y = 42, tank = "Wucherwurzeln & Zorn kicken -> Zepter-Quest!", heal = "Magie dispellen.", dps = "Verderbte Kräfte unterbrechen." },
			{ num = 3, name = "Faulschlamm & Erdrutsch", x = 62, y = 68, tank = "Krankheits-Nova und Betäubung.", heal = "Krankheit dispellen.", dps = "Aus AoE raus." },
			{ num = 4, name = "Prinzessin Theradras", x = 86, y = 68, tank = "Furcht & Rückstoß — niemals in die Gruppe drehen!", heal = "Staubfeld & Furcht gegenheilen.", dps = "Fernkämpfer max Range, Melees bei Staubfeld raus!" },
		},
		quests = {
			{ q = 7044, name = "Legenden von Maraudon (Zepter)", npc = "Cavindra", zone = "Desolace", x = 29.1, y = 62.5, faction = "Neutral", minLvl = 42 },
			{ q = 7029, name = "Schlangenzunges Verderbnis", npc = "Talendria", zone = "Desolace", x = 64.6, y = 10.6, faction = "Alliance", minLvl = 43 },
			{ q = 7028, name = "Verderbte Wurzeln", npc = "Wahrsagerin Urah", zone = "Desolace", x = 26.2, y = 68.2, faction = "Horde", minLvl = 43 },
			{ q = 7064, name = "Verderbnis von Erde und Saat", npc = "Selendra", zone = "Desolace", x = 26.4, y = 69.2, faction = "Horde", minLvl = 45 },
			{ q = 7065, name = "Verderbnis von Erde und Saat", npc = "Hüter Marandis", zone = "Desolace", x = 64.0, y = 11.8, faction = "Alliance", minLvl = 45 },
			{ q = 7066, name = "Samen des Lebens", npc = "Zaetar's Geist", zone = "Desolace", x = 29.1, y = 62.5, faction = "Neutral", minLvl = 45 },
		},
	},
	{
		id = "st", name = "Der Versunkene Tempel (ST)", kind = "Dungeon", level = "50–56", players = 5,
		zone = "Swamp of Sorrows", x = 69.8, y = 53.6, atlasKey = "ST",
		mapZoneKeys = { "the temple of atal'hakkar", "sunken temple", "der tempel von atal'hakkar", "versunkener tempel" },
		entrancePin = { x = 12, y = 50 },
		corridors = { { 12, 50, 34, 50 }, { 34, 50, 56, 26 }, { 34, 50, 56, 74 }, { 56, 26, 84, 50 }, { 56, 74, 84, 50 } },
		layout = "6 Troll-Minibosse (Balkon) -> 1. Atal'alarion (Statuen-Rätsel!) -> 2. Jammal'an der Prophet -> 3. Avatar von Hakkar -> 4. Eranikus' Schemen.",
		bosses = {
			{ num = 1, name = "Atal'alarion (6 Statuen)", x = 34, y = 50, tank = "Statuen-Reihenfolge: S -> N -> SW -> SO -> NW -> NO.", heal = "Stabil.", dps = "Statuen erst nach den 6 Minibossen drücken." },
			{ num = 2, name = "Jammal'an & Ogom", x = 56, y = 26, tank = "Totems & Verhexung (Gedankenkontrolle) unterbrechen!", heal = "Magie dispellen.", dps = "Heiltotems & Ogom zuerst!" },
			{ num = 3, name = "Avatar von Hakkar", x = 56, y = 74, tank = "Wellen + Blut saugen unterbrechen.", heal = "Hoher Gruppenschaden bei Wellen.", dps = "Eier/Wellen mit Blut löschen." },
			{ num = 4, name = "Eranikus' Schemen", x = 84, y = 50, tank = "Tiefschlaf (Tank schläft!) -> Offtank/CDs! Drachen vorher klären!", heal = "Giftatem & Schlaf gegenheilen.", dps = "Zuerst ALLE Drachen im Saal töten (sonst pullen sie mit!)." },
		},
		quests = {
			{ q = 3446, name = "In die Tiefen", npc = "Marvon Nietensucher", zone = "Tanaris", x = 52.6, y = 45.8, faction = "Neutral", minLvl = 47,
			  pre = { { q = 3444, name = "Der Steinkreis", npc = "Marvon Nietensucher", zone = "Tanaris", x = 52.6, y = 45.8 } } },
			{ q = 3447, name = "Geheimnis des Kreises", npc = "Marvon Nietensucher", zone = "Tanaris", x = 52.6, y = 45.8, faction = "Neutral", minLvl = 47 },
			{ q = 1475, name = "In den Tempel von Atal'Hakkar", npc = "Brohann Fassbauch", zone = "Stormwind City", x = 64.2, y = 20.8, faction = "Alliance", minLvl = 46 },
			{ q = 1446, name = "Jammal'an der Prophet", npc = "Geächteter Atal'ai", zone = "The Hinterlands", x = 33.8, y = 75.2, faction = "Neutral", minLvl = 46 },
			{ q = 3528, name = "Der Gott Hakkar", npc = "Yeh'kinya", zone = "Tanaris", x = 67.0, y = 22.4, faction = "Neutral", minLvl = 46,
			  pre = { { q = 3527, name = "Die Prophezeiung von Mosh'aru (ZF)", npc = "Yeh'kinya", zone = "Tanaris", x = 67.0, y = 22.4 } } },
		},
	},
	{
		id = "brd", name = "Schwarzfelstiefen (BRD)", kind = "Dungeon", level = "52–60", players = 5,
		zone = "Burning Steppes", x = 29.4, y = 38.2, atlasKey = "BRD",
		mapZoneKeys = { "blackrock depths", "schwarzfelstiefen" },
		entrancePin = { x = 12, y = 78 },
		corridors = { { 12, 78, 28, 62 }, { 28, 62, 46, 48 }, { 46, 48, 62, 34 }, { 62, 34, 78, 48 }, { 78, 48, 90, 26 } },
		layout = "Gefängnis -> 1. Arena (Gorosh!) -> 2. General Zornesschmied & Argelmach -> 3. Grimmiger Säufer -> 4. Sieben Zwerge -> 5. Lyzeum (Fackeln!) -> 6. Imperator Dagran Thaurissan.",
		bosses = {
			{ num = 1, name = "Ring des Gesetzes (Arena)", x = 28, y = 62, tank = "Wellen + Boss in der Mitte tanken.", heal = "Kurz trinken vor dem Boss.", dps = "Adds schnell töten." },
			{ num = 2, name = "General Zornesschmied & Argelmach", x = 46, y = 48, tank = "Bei Argelmach erst Golems pullen!", heal = "Kettenblitz gegenheilen.", dps = "Zornesschmied: Adds bei 50%." },
			{ num = 3, name = "Grimmiger Säufer & Botschafter Flammenschlag", x = 62, y = 34, tank = "Flammenschlag von brennenden Geistern wegtanken!", heal = "Starker Feuerschaden.", dps = "Brennende Geister sofort zerstören!" },
			{ num = 4, name = "Lyzeum (Fackelraum)", x = 78, y = 48, tank = "Schnell durch die nicht-Elite-Wellen, Fackelträger töten.", heal = "Immer in Bewegung bleiben (schneller Respawn!).", dps = "Beide Feuerschalen mit den Fackeln entzünden." },
			{ num = 5, name = "Imperator Dagran Thaurissan", x = 90, y = 26, tank = "Avatar der Flamme kicken/stunnen.", heal = "Prinzessin Moira heilt (Kicken!) — bei Quest am Leben lassen!", dps = "Moira nur kicken, nicht töten falls Quest aktiv." },
		},
		quests = {
			{ q = 4286, name = "Das Gute Zeug (Dunkeleisen)", npc = "Oralius", zone = "Burning Steppes", x = 84.6, y = 68.8, faction = "Alliance", minLvl = 50 },
			{ q = 4262, name = "Meister über alle (Schattenschmiedeschlüssel)", npc = "Franclorn Schmiedevater (Geist)", zone = "Burning Steppes", x = 29.4, y = 38.2, faction = "Neutral", minLvl = 50 },
			{ q = 4362, name = "Das Schicksal des Königreichs", npc = "König Magni Bronzebart", zone = "Ironforge", x = 39.2, y = 55.8, faction = "Alliance", minLvl = 54,
			  pre = { { q = 4341, name = "Kharan Mighthammer", npc = "König Magni Bronzebart", zone = "Ironforge", x = 39.2, y = 55.8 } } },
			{ q = 4003, name = "Die königliche Rettung", npc = "Thrall", zone = "Orgrimmar", x = 31.6, y = 37.8, faction = "Horde", minLvl = 54,
			  pre = { { q = 4001, name = "Was geht da vor?", npc = "Kriegsherr Bluthauer", zone = "Badlands", x = 5.8, y = 47.6 } } },
			{ q = 4123, name = "Das Herz des Berges", npc = "Maxwort Funkenlicht", zone = "Burning Steppes", x = 65.2, y = 23.8, faction = "Neutral", minLvl = 50 },
			{ q = 7848, name = "Einstimmung auf den Kern", npc = "Lothos Riftwaker", zone = "Burning Steppes", x = 29.4, y = 38.2, faction = "Neutral", minLvl = 55 },
		},
	},
	{
		id = "lbrs", name = "Untere Schwarzfelsspitze (LBRS)", kind = "Dungeon", level = "55–60", players = 5,
		zone = "Burning Steppes", x = 29.4, y = 38.2, atlasKey = "LBRS",
		mapZoneKeys = { "blackrock spire", "lower blackrock spire", "schwarzfelsspitze", "untere schwarzfelsspitze" },
		entrancePin = { x = 14, y = 20 },
		corridors = { { 14, 20, 34, 34 }, { 34, 34, 54, 48 }, { 54, 48, 72, 64 }, { 72, 64, 88, 76 } },
		layout = "1. Hochlord Omokk -> 2. Schattenjägerin Vosh'gajin -> 3. Kriegsmeister Voone -> 4. Mutter Glimmernetz -> 5. Quartiermeister Zigris -> 6. Oberanführer Wyrmthalak.",
		bosses = {
			{ num = 1, name = "Hochlord Omokk", x = 34, y = 34, tank = "Rücken zur Wand (Rückstoß!).", heal = "Enrage bei niedrigem HP.", dps = "2 Oger-Adds zuerst." },
			{ num = 2, name = "Vosh'gajin & Kriegsmeister Voone", x = 54, y = 48, tank = "Verhexung/Fluch auf Tank beachten.", heal = "Fluch entfernen!", dps = "Voone: Äxte-AoE ausweichen." },
			{ num = 3, name = "Mutter Glimmernetz & Zigris", x = 72, y = 64, tank = "Spinnen-Gift & Netz.", heal = "Gift entfernen.", dps = "Spinnen zuerst." },
			{ num = 4, name = "Oberanführer Wyrmthalak", x = 88, y = 76, tank = "Bei 50% ruft er 2 Elite-Adds -> sofort spotten!", heal = "Feuer-Atem & Add-Phase!", dps = "Adds CC/töten, dann Wyrmthalak." },
		},
		quests = {
			{ q = 4742, name = "Siegel des Aufstiegs (UBRS-Schlüssel)", npc = "Vaelan (innen rechts)", zone = "Burning Steppes", x = 29.4, y = 38.2, faction = "Neutral", minLvl = 55 },
			{ q = 4862, name = "Verzauberter Hochmut (Spinnen)", npc = "Kibler", zone = "Burning Steppes", x = 65.8, y = 22.0, faction = "Neutral", minLvl = 55 },
			{ q = 4903, name = "Befehl des Kriegsherrn", npc = "Kriegsherr Bluthauer", zone = "Badlands", x = 5.8, y = 47.6, faction = "Horde", minLvl = 55 },
			{ q = 5081, name = "Maxwells Mission", npc = "Marschall Maxwell", zone = "Burning Steppes", x = 84.6, y = 68.8, faction = "Alliance", minLvl = 55 },
		},
	},
	{
		id = "ubrs", name = "Obere Schwarzfelsspitze (UBRS)", kind = "Dungeon", level = "58–60", players = 10,
		zone = "Burning Steppes", x = 29.4, y = 38.2, atlasKey = "UBRS",
		mapZoneKeys = { "upper blackrock spire", "obere schwarzfelsspitze" },
		entrancePin = { x = 14, y = 50 },
		corridors = { { 14, 50, 32, 40 }, { 32, 40, 52, 50 }, { 52, 50, 72, 40 }, { 72, 40, 88, 52 } },
		layout = "Siegel-Tür -> 1. Glutseher -> 2. Stadion (Kriegshäuptling Rend) -> 3. Die Bestie -> 4. General Drakkisath.",
		bosses = {
			{ num = 1, name = "Feuerwache Glutseher", x = 32, y = 40, tank = "Nach 7 Beschwörern sofort spotten.", heal = "Feuer-AoE gegenheilen.", dps = "Verteilt stehen." },
			{ num = 2, name = "Kriegshäuptling Rend Schwarzfaust", x = 52, y = 50, tank = "Wellen -> Gyth (Drache) -> Rend!", heal = "Kurze Trinkpausen zwischen Wellen.", dps = "Gyth wegbomben, dann Rend." },
			{ num = 3, name = "Die Bestie", x = 72, y = 40, tank = "Furcht + Hochwerfen -> Rücken zur Wand!", heal = "Abstand halten wegen Furcht.", dps = "Hunde-Patrouille vorher killen." },
			{ num = 4, name = "General Drakkisath", x = 88, y = 52, tank = "2 Wächter zuerst töten oder kiten (Feuerbrand!).", heal = "Wenn MT verbrannt wird, sofort 2. Tank heilen!", dps = "2 Adds zuerst -> dann Drakkisath!" },
		},
		quests = {
			{ q = 5102, name = "General Drakkisaths Untergang", npc = "Marschall Maxwell", zone = "Burning Steppes", x = 84.6, y = 68.8, faction = "Alliance", minLvl = 58 },
			{ q = 4974, name = "Für die Horde!", npc = "Thrall", zone = "Orgrimmar", x = 31.6, y = 37.8, faction = "Horde", minLvl = 58 },
			{ q = 7761, name = "Schwarzfausts Befehl (BWL-Vorbereitung)", npc = "Rüstmeister vor UBRS", zone = "Burning Steppes", x = 29.4, y = 38.2, faction = "Neutral", minLvl = 58 },
		},
	},
	{
		id = "diremaul", name = "Düsterbruch (Ost / West / Nord)", kind = "Dungeon", level = "55–60", players = 5,
		zone = "Feralas", x = 59.0, y = 44.0, atlasKey = "DM_Feralas",
		mapZoneKeys = { "dire maul", "düsterbruch" },
		entrancePin = { x = 50, y = 84 },
		corridors = { { 50, 84, 78, 56 }, { 50, 84, 22, 56 }, { 50, 84, 50, 22 } },
		layout = "Ost (Pusillin -> Mondsichelschlüssel! -> Alzzin) | West (Immol'thar -> Prinz Tortheldrin) | Nord (Tribut-Run -> König Gordok!).",
		bosses = {
			{ num = 1, name = "Pusillin & Alzzin der Wildformer (Ost)", x = 78, y = 56, tank = "Pusillin jagen für Schlüssel! Alzzin wechselt Formen.", heal = "Wichtel-Welle bei 50%!", dps = "Wichtel sofort AoE." },
			{ num = 2, name = "Immol'thar & Prinz Tortheldrin (West)", x = 22, y = 56, tank = "5 Pylonen vorher zerstören! Augen von Immol'thar töten.", heal = "Arkan-Schaden gegenheilen.", dps = "Augen sofort fokussieren!" },
			{ num = 3, name = "König Gordok (Nord / Tribut-Run)", x = 50, y = 22, tank = "Für Tribut-Buffs alle anderen Wachen am Leben lassen!", heal = "Sturmangriff & Tödlicher Stoß auf Tank.", dps = "Cho'Rush nur CC oder ignorieren für Tribut-Kiste." },
		},
		quests = {
			{ q = 7441, name = "Pusillin und der Älteste Azj'Tordin", npc = "Azj'Tordin", zone = "Feralas", x = 76.6, y = 37.2, faction = "Neutral", minLvl = 54 },
			{ q = 7488, name = "Lethtendris' Netz", npc = "Latronicus Mondlanze", zone = "Feralas", x = 30.4, y = 46.2, faction = "Alliance", minLvl = 54 },
			{ q = 7489, name = "Lethtendris' Netz", npc = "Talo Dornhuf", zone = "Feralas", x = 76.2, y = 43.8, faction = "Horde", minLvl = 54 },
			{ q = 7461, name = "Der Wahnsinn im Inneren", npc = "Shen'dralar-Uralter", zone = "Feralas", x = 59.0, y = 44.0, faction = "Neutral", minLvl = 56 },
			{ q = 5518, name = "Der Ogeranzug der Gordok (Tribut)", npc = "Knot Thimblejack", zone = "Feralas", x = 59.0, y = 44.0, faction = "Neutral", minLvl = 56 },
		},
	},
	{
		id = "strat", name = "Stratholme (Lebend & Untot)", kind = "Dungeon", level = "58–60", players = 5,
		zone = "Eastern Plaguelands", x = 31.2, y = 15.8, atlasKey = "Strat",
		mapZoneKeys = { "stratholme" },
		entrancePin = { x = 14, y = 78 },
		corridors = { { 14, 78, 34, 34 }, { 34, 34, 54, 22 }, { 14, 78, 56, 70 }, { 56, 70, 74, 52 }, { 74, 52, 88, 32 } },
		layout = "Lebend: Scharlachrote Bastion -> Balnazzar. Untot (Dienstboteneingang, 45-Min Baron Run!): 3 Ziggurats -> Ramstein -> Baron Totenschwur.",
		bosses = {
			{ num = 1, name = "Kanonenmeister Willey & Balnazzar (Lebend)", x = 34, y = 34, tank = "Kanonen gegen Adds nutzen; Balnazzar: Schlaf & Gedankenkontrolle!", heal = "Magie & Schlaf dispellen.", dps = "MC-Spieler sheepen/unterbrechen." },
			{ num = 2, name = "3 Ziggurat-Bosse (Untot)", x = 56, y = 70, tank = "Nerub'enkan, Baroness Anastari (Besessenheit!), Maleki.", heal = "Besessenen Spieler auf 50% bringen!", dps = "Alle 5 Akolyten in jedem Ziggurat töten." },
			{ num = 3, name = "Ramstein der Verschlinger", x = 74, y = 52, tank = "Betäubung & Rückstoß! Danach Skelett-Welle AoE.", heal = "Hoher Nahkampfschaden.", dps = "Nach Ramstein sofort Skelett-Welle bomben!" },
			{ num = 4, name = "Baron Totenschwur", x = 88, y = 32, tank = "Todespakt-Skelette spotten, aus Todesaura ziehen.", heal = "Konstante Gruppen-Aura + Frostnova dispellen.", dps = "Skelette SOFORT töten bevor Baron sie opfert!" },
		},
		quests = {
			{ q = 5282, name = "Die Ruhelosen Seelen", npc = "Fürsorge-Verwalterin", zone = "Eastern Plaguelands", x = 81.4, y = 59.8, faction = "Neutral", minLvl = 56 },
			{ q = 5212, name = "Das Fleisch lügt nicht", npc = "Betina Bigglezink", zone = "Eastern Plaguelands", x = 81.4, y = 59.6, faction = "Neutral", minLvl = 56 },
			{ q = 5213, name = "Die aktive Agentin", npc = "Betina Bigglezink", zone = "Eastern Plaguelands", x = 81.4, y = 59.6, faction = "Neutral", minLvl = 56 },
			{ q = 5251, name = "Der Archivar", npc = "Herzog Nicholas Zverenhoff", zone = "Eastern Plaguelands", x = 81.4, y = 59.8, faction = "Neutral", minLvl = 56 },
			{ q = 5263, name = "Über allem steht der Scharlachrote Kreuzzug", npc = "Fürst Maxwell Tyrosus", zone = "Eastern Plaguelands", x = 81.6, y = 59.8, faction = "Neutral", minLvl = 57,
			  pre = { { q = 5262, name = "Die Wahrheit kommt ans Licht", npc = "Fürst Maxwell Tyrosus", zone = "Eastern Plaguelands", x = 81.6, y = 59.8 } } },
			{ q = 5243, name = "Häuser der Heiligen", npc = "Leonid Barthalomew", zone = "Eastern Plaguelands", x = 81.6, y = 58.0, faction = "Neutral", minLvl = 56 },
		},
	},
	{
		id = "scholo", name = "Scholomance", kind = "Dungeon", level = "58–60", players = 5,
		zone = "Western Plaguelands", x = 69.4, y = 72.8, atlasKey = "Scholo",
		mapZoneKeys = { "scholomance" },
		entrancePin = { x = 14, y = 20 },
		corridors = { { 14, 20, 34, 38 }, { 34, 38, 56, 30 }, { 34, 38, 54, 66 }, { 54, 66, 82, 50 } },
		layout = "Eingangshalle -> 1. Blutrippe (Schlüssel!) -> 2. Sichtkammer -> 3. Ras Frostraunen -> 4. 6 Mini-Boss-Räume -> 5. Dunkelmeister Gandling.",
		bosses = {
			{ num = 1, name = "Kirtonos & Blutrippe (Knochenkeller)", x = 34, y = 38, tank = "Blutrippe: Betäubung & hoher Schaden -> droppt Sichtkammer-Schlüssel!", heal = "Stabile Tankheilung.", dps = "Fokus." },
			{ num = 2, name = "Ras Frostraunen", x = 56, y = 30, tank = "Furcht + Frostnova (Aggro-Reset!) — schnell abspotten!", heal = "Magie entfernen & Gruppen-Frostsalve heilen.", dps = "Nach Frostnova Aggro beachten." },
			{ num = 3, name = "6 Mini-Boss-Räume", x = 54, y = 66, tank = "Alle 6 Räume leeren damit Dunkelmeister Gandling erscheint.", heal = "Magie/Krankheiten dispellen.", dps = "Konstrukte/Skelette schnell leeren." },
			{ num = 4, name = "Dunkelmeister Gandling", x = 82, y = 50, tank = "Bei Teleportation in Seitenraum Skelette töten.", heal = "Fluch/Magie auf Tank im Blick.", dps = "Teleportierte Spieler räumen ihren Raum sofort frei!" },
		},
		quests = {
			{ q = 5533, name = "Scholomance (Skelettschlüssel)", npc = "Kommandant Ashlam Valorfist", zone = "Western Plaguelands", x = 42.8, y = 84.0, faction = "Alliance", minLvl = 56,
			  pre = {
				  { q = 5537, name = "Skelettfragmente", npc = "Alchemist Arbington", zone = "Western Plaguelands", x = 42.6, y = 83.8 },
				  { q = 5538, name = "Gussform = Schlüssel", npc = "Alchemist Arbington", zone = "Western Plaguelands", x = 42.6, y = 83.8 },
			  } },
			{ q = 838, name = "Scholomance (Skelettschlüssel)", npc = "Hoch-Exekutor Derrington", zone = "Tirisfal Glades", x = 83.2, y = 68.8, faction = "Horde", minLvl = 56,
			  pre = {
				  { q = 964, name = "Skelettfragmente", npc = "Apotheker Dithers", zone = "Tirisfal Glades", x = 83.2, y = 69.2 },
				  { q = 5514, name = "Gussform = Schlüssel", npc = "Apotheker Dithers", zone = "Tirisfal Glades", x = 83.2, y = 69.2 },
			  } },
			{ q = 5382, name = "Doktor Theolen Krastinov, der Schlächter", npc = "Eva Sarkhoff", zone = "Western Plaguelands", x = 70.2, y = 73.8, faction = "Neutral", minLvl = 57,
			  pre = { { q = 5384, name = "Kirtonos der Herold", npc = "Eva Sarkhoff", zone = "Western Plaguelands", x = 70.2, y = 73.8 } } },
			{ q = 5466, name = "Der Lich Ras Frostraunen", npc = "Magistrat Marduke", zone = "Western Plaguelands", x = 70.4, y = 73.8, faction = "Neutral", minLvl = 58 },
			{ q = 5342, name = "Das letzte Vermächtnis (Barov)", npc = "Weldon Barov", zone = "Western Plaguelands", x = 43.4, y = 83.2, faction = "Alliance", minLvl = 57 },
			{ q = 5341, name = "Das Familienvermögen der Barovs", npc = "Alexi Barov", zone = "Tirisfal Glades", x = 83.4, y = 71.8, faction = "Horde", minLvl = 57 },
		},
	},
}

-- ============================================================================
-- 2B. REAL WOW DUNGEON MAP DEFINITIONS (Blizzard C_Map uiMapIDs & Classic Tiles)
-- ============================================================================
PluribusCodex.INSTANCE_MAP_FLOORS = {
	rfc = {
		{ mapID = 213, label = "Flammenschlund", folder = "Ragefire", prefix = "Ragefire1_" },
	},
	wc = {
		{ mapID = 279, label = "Höhlen des Wehklagens", folder = "WailingCaverns", prefix = "WailingCaverns1_" },
	},
	dm = {
		{ mapID = 291, label = "Todesminen (Ebene 1)", folder = "TheDeadmines", prefix = "TheDeadmines1_" },
		{ mapID = 292, label = "Eiserne Bucht (Ebene 2)", folder = "TheDeadmines", prefix = "TheDeadmines2_" },
	},
	sfk = {
		{ mapID = 310, label = "Innenhof (Ebene 1)", folder = "ShadowfangKeep", prefix = "ShadowfangKeep1_" },
		{ mapID = 311, label = "Speisesaal (Ebene 2)", folder = "ShadowfangKeep", prefix = "ShadowfangKeep2_" },
		{ mapID = 316, label = "Arugals Turm (Ebene 6)", folder = "ShadowfangKeep", prefix = "ShadowfangKeep6_" },
	},
	bfd = {
		{ mapID = 221, label = "Teich von Ask'ar", folder = "BlackFathomDeeps", prefix = "BlackFathomDeeps1_" },
		{ mapID = 222, label = "Mondschrein-Sanktum", folder = "BlackFathomDeeps", prefix = "BlackFathomDeeps2_" },
		{ mapID = 223, label = "Vergessene Teiche", folder = "BlackFathomDeeps", prefix = "BlackFathomDeeps3_" },
	},
	stockades = {
		{ mapID = 225, label = "Das Verlies", folder = "TheStockade", prefix = "TheStockade1_" },
	},
	gnomer = {
		{ mapID = 226, label = "Halle der Zahnräder", folder = "Gnomeregan", prefix = "Gnomeregan1_" },
		{ mapID = 227, label = "Schlafquartiere", folder = "Gnomeregan", prefix = "Gnomeregan2_" },
		{ mapID = 228, label = "Startrampe", folder = "Gnomeregan", prefix = "Gnomeregan3_" },
		{ mapID = 229, label = "Tüftlerhof", folder = "Gnomeregan", prefix = "Gnomeregan4_" },
	},
	rfk = {
		{ mapID = 301, label = "Kral der Klingenhauer", folder = "RazorfenKraul", prefix = "RazorfenKraul1_" },
	},
	sm = {
		{ mapID = 302, label = "Friedhof", folder = "ScarletMonastery", prefix = "ScarletMonastery1_" },
		{ mapID = 303, label = "Bibliothek", folder = "ScarletMonastery", prefix = "ScarletMonastery2_" },
		{ mapID = 304, label = "Waffenkammer", folder = "ScarletMonastery", prefix = "ScarletMonastery3_" },
		{ mapID = 305, label = "Kathedrale", folder = "ScarletMonastery", prefix = "ScarletMonastery4_" },
	},
	rfd = {
		{ mapID = 300, label = "Hügel der Klingenhauer", folder = "RazorfenDowns", prefix = "RazorfenDowns1_" },
	},
	ulda = {
		{ mapID = 230, label = "Halle der Bewahrer", folder = "Uldaman", prefix = "Uldaman1_" },
		{ mapID = 231, label = "Khaz'goroths Sitz", folder = "Uldaman", prefix = "Uldaman2_" },
	},
	zf = {
		{ mapID = 219, label = "Zul'Farrak", folder = "ZulFarrak", prefix = "ZulFarrak1_" },
	},
	mara = {
		{ mapID = 280, label = "Höhlen von Maraudon", folder = "Maraudon", prefix = "Maraudon1_" },
		{ mapID = 281, label = "Zaetars Grab", folder = "Maraudon", prefix = "Maraudon2_" },
	},
	st = {
		{ mapID = 220, label = "Tempel von Atal'Hakkar", folder = "TempleOfAtalHakkar", prefix = "TempleOfAtalHakkar1_" },
	},
	brd = {
		{ mapID = 242, label = "Gefangenenblock", folder = "BlackrockDepths", prefix = "BlackrockDepths1_" },
		{ mapID = 243, label = "Schattenburg", folder = "BlackrockDepths", prefix = "BlackrockDepths2_" },
	},
	lbrs = {
		{ mapID = 250, label = "Tazz'Alor (Ebene 1)", folder = "BlackrockSpire", prefix = "BlackrockSpire1_" },
		{ mapID = 251, label = "Spinnenbau (Ebene 2)", folder = "BlackrockSpire", prefix = "BlackrockSpire2_" },
		{ mapID = 252, label = "Hordemar (Ebene 3)", folder = "BlackrockSpire", prefix = "BlackrockSpire3_" },
	},
	ubrs = {
		{ mapID = 253, label = "Schwarzfausthalle (Ebene 4)", folder = "BlackrockSpire", prefix = "BlackrockSpire4_" },
		{ mapID = 254, label = "Halle der Bindung (Ebene 5)", folder = "BlackrockSpire", prefix = "BlackrockSpire5_" },
		{ mapID = 255, label = "Drakkisaths Kammer (Ebene 6)", folder = "BlackrockSpire", prefix = "BlackrockSpire6_" },
	},
	diremaul = {
		{ mapID = 239, label = "Ost (Wucherborken)", folder = "DireMaul", prefix = "DireMaul6_" },
		{ mapID = 235, label = "West (Hauptstadtgärten)", folder = "DireMaul", prefix = "DireMaul2_" },
		{ mapID = 234, label = "Nord (Gordokhallen)", folder = "DireMaul", prefix = "DireMaul1_" },
	},
	strat = {
		{ mapID = 317, label = "Lebend (Kreuzzüglerplatz)", folder = "Stratholme", prefix = "Stratholme1_" },
		{ mapID = 318, label = "Untot (Spießrutenlauf)", folder = "Stratholme", prefix = "Stratholme2_" },
	},
	scholo = {
		{ mapID = 306, label = "Reliquiar (Ebene 1)", folder = "Scholomance", prefix = "Scholomance1_" },
		{ mapID = 307, label = "Kammer der Beschwörung", folder = "Scholomance", prefix = "Scholomance2_" },
		{ mapID = 308, label = "Oberes Arbeitszimmer", folder = "Scholomance", prefix = "Scholomance3_" },
		{ mapID = 309, label = "Dunkelmeisters Arbeitsz.", folder = "Scholomance", prefix = "Scholomance4_" },
	},
}

-- ============================================================================
-- Helpers: Quest Status, Key/Item Ownership, Instance Matching & Config Persistence
-- ============================================================================
function PluribusCodex:SaveConfig()
	if PluribusStorageManager and PluribusStorageManager.SetAddonSetting then
		PluribusStorageManager:SetAddonSetting("PluribusCodex", "config", self.config)
	end
end

function PluribusCodex:LoadConfig()
	if PluribusStorageManager and PluribusStorageManager.GetAddonSetting then
		local saved = PluribusStorageManager:GetAddonSetting("PluribusCodex", "config")
		if type(saved) == "table" then
			for k, v in pairs(saved) do self.config[k] = v end
		end
	end
end

local ITEM_PRESENCE_TTL = 3.0

function PluribusCodex:InvalidateItemPresenceCache()
	self._itemPresenceCache = {}
	self._itemPresenceCacheAt = 0
end

local function ExtractItemIDFromLink(link)
	if type(link) ~= "string" then return nil end
	return tonumber(link:match("item:(%d+)"))
end

local function ScanItemAnywhereUncached(itemID)
	-- 1. C_Item.GetItemCount or global GetItemCount (bags + bank + equipped)
	local countFn = (C_Item and C_Item.GetItemCount) or GetItemCount
	if countFn then
		local ok, cnt = pcall(countFn, itemID, true)
		if ok and tonumber(cnt) and tonumber(cnt) > 0 then
			return true
		end
	end

	-- 2. Equipped items (e.g. Drakefire Amulet 16309, Seal of Ascension 12344)
	if IsEquippedItem then
		local okEq, eq = pcall(IsEquippedItem, itemID)
		if okEq and eq then return true end
	end
	if GetInventoryItemID then
		for slot = 1, 19 do
			local okS, eqId = pcall(GetInventoryItemID, "player", slot)
			if okS and tonumber(eqId) == itemID then return true end
		end
	elseif GetInventoryItemLink then
		for slot = 1, 19 do
			local okL, link = pcall(GetInventoryItemLink, "player", slot)
			if okL and ExtractItemIDFromLink(link) == itemID then return true end
		end
	end

	-- 3. Classic container scanner (supports C_Container, GetContainerItemID, and Vanilla 1.60.1 GetContainerItemLink)
	local function ScanContainer(bagID, numSlotsFn, getItemIdFn, getItemInfoFn, getItemLinkFn)
		if not numSlotsFn then return false end
		local okSlots, slots = pcall(numSlotsFn, bagID)
		if okSlots and tonumber(slots) and tonumber(slots) > 0 then
			for s = 1, tonumber(slots) do
				local foundId = nil
				if getItemIdFn then
					local okI, id = pcall(getItemIdFn, bagID, s)
					if okI and id ~= nil then
						foundId = tonumber(id)
						if foundId == itemID then return true end
					end
				end
				if foundId == nil and getItemInfoFn then
					local okInfo, info = pcall(getItemInfoFn, bagID, s)
					if okInfo and type(info) == "table" and info.itemID ~= nil then
						foundId = tonumber(info.itemID)
						if foundId == itemID then return true end
					end
				end
				if foundId == nil and getItemLinkFn then
					local okL, link = pcall(getItemLinkFn, bagID, s)
					if okL and ExtractItemIDFromLink(link) == itemID then
						return true
					end
				end
			end
		end
		return false
	end

	-- Classic Keyring container (bag -2: Scarlet Key, Shadowforge Key, Crescent Key, etc.)
	if C_Container and ScanContainer(-2, C_Container.GetContainerNumSlots, C_Container.GetContainerItemID, C_Container.GetContainerItemInfo, C_Container.GetContainerItemLink) then
		return true
	end
	if ScanContainer(-2, GetContainerNumSlots, GetContainerItemID, nil, GetContainerItemLink) then
		return true
	end

	-- Pure Vanilla 1.60.1 fallback: if GetItemCount is absent, scan standard bags 0..NUM_BAG_SLOTS
	if not countFn then
		local maxBag = tonumber(NUM_BAG_SLOTS) or 4
		for bag = 0, maxBag do
			if C_Container and ScanContainer(bag, C_Container.GetContainerNumSlots, C_Container.GetContainerItemID, C_Container.GetContainerItemInfo, C_Container.GetContainerItemLink) then
				return true
			end
			if ScanContainer(bag, GetContainerNumSlots, GetContainerItemID, nil, GetContainerItemLink) then
				return true
			end
		end
	end

	return false
end

function PluribusCodex:HasItemAnywhere(itemID)
	itemID = tonumber(itemID)
	if not itemID then return false end

	local now = (GetTime and GetTime()) or 0
	local cache = self._itemPresenceCache
	if not cache or (now - (self._itemPresenceCacheAt or 0)) > ITEM_PRESENCE_TTL then
		cache = {}
		self._itemPresenceCache = cache
		self._itemPresenceCacheAt = now
	end
	local cached = cache[itemID]
	if cached ~= nil then
		return cached
	end

	local found = ScanItemAnywhereUncached(itemID)
	cache[itemID] = found
	return found
end

function PluribusCodex:IsQuestCompleted(questID)
	questID = tonumber(questID)
	if not questID then return false end
	if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then
		local ok, done = pcall(C_QuestLog.IsQuestFlaggedCompleted, questID)
		if ok and done then return true end
	end
	if IsQuestFlaggedCompleted then
		local ok, done = pcall(IsQuestFlaggedCompleted, questID)
		if ok and done then return true end
	end
	if GetQuestsCompleted then
		local ok, tbl = pcall(GetQuestsCompleted)
		if ok and type(tbl) == "table" and tbl[questID] then return true end
	end
	return false
end

local function ResolveCodexQuestTitle(questID)
	questID = tonumber(questID)
	if not questID then return nil end
	local map = PluribusCodex._questTitleById
	if not map then
		map = {}
		for _, chain in ipairs(PluribusCodex.ATTUNEMENTS or {}) do
			for _, st in ipairs(chain.steps or {}) do
				if st.questID and st.title and not map[st.questID] then
					map[st.questID] = st.title
				end
			end
		end
		for _, inst in pairs(PluribusCodex.INSTANCES or {}) do
			for _, q in ipairs(inst.quests or {}) do
				if q.id and q.title and not map[q.id] then
					map[q.id] = q.title
				end
				for _, pq in ipairs(q.prequests or {}) do
					if pq.id and pq.title and not map[pq.id] then
						map[pq.id] = pq.title
					end
				end
			end
		end
		PluribusCodex._questTitleById = map
	end
	if map[questID] then return map[questID] end
	if _G.PluribusQuestDB and type(_G.PluribusQuestDB.quests) == "table" then
		local q = _G.PluribusQuestDB.quests[questID]
		if type(q) == "table" and q.name then return q.name end
	end
	return nil
end

function PluribusCodex:IsQuestInLog(questID, titleHint)
	questID = tonumber(questID)
	if questID and C_QuestLog and C_QuestLog.IsOnQuest then
		local ok, onQ = pcall(C_QuestLog.IsOnQuest, questID)
		if ok and onQ then return true end
	end
	local effectiveHint = titleHint
	if (not effectiveHint or effectiveHint == "") and questID then
		effectiveHint = ResolveCodexQuestTitle(questID)
	end
	local lowHint = effectiveHint and tostring(effectiveHint):lower() or nil
	local n = 0
	if _G.PluribusUtils and _G.PluribusUtils.GetQuestLogCount then
		n = _G.PluribusUtils:GetQuestLogCount() or 0
	elseif C_QuestLog and C_QuestLog.GetNumQuestLogEntries then
		local ok, cnt = pcall(C_QuestLog.GetNumQuestLogEntries)
		n = (ok and tonumber(cnt)) or 0
	elseif GetNumQuestLogEntries then
		n = tonumber(GetNumQuestLogEntries()) or 0
	end
	for i = 1, n do
		local title, isHeader, qid
		if _G.PluribusUtils and _G.PluribusUtils.GetQuestLogEntry then
			local t, _, hdr, id = _G.PluribusUtils:GetQuestLogEntry(i)
			title, isHeader, qid = t, hdr, id
		elseif C_QuestLog and C_QuestLog.GetInfo then
			local ok, info = pcall(C_QuestLog.GetInfo, i)
			if ok and type(info) == "table" then
				title, isHeader, qid = info.title, info.isHeader, info.questID
			end
		elseif GetQuestLogTitle then
			local ok, t, _, _, hdr, _, _, _, id = pcall(GetQuestLogTitle, i)
			if ok then title, isHeader, qid = t, hdr, id end
		end
		if not isHeader then
			if not qid and GetQuestLink then
				local okL, link = pcall(GetQuestLink, i)
				if okL and type(link) == "string" then
					qid = tonumber(link:match("quest:(%d+)"))
				end
			end
			if questID and tonumber(qid) == questID then return true end
			if lowHint and title and tostring(title):lower():find(lowHint, 1, true) then return true end
		end
	end
	return false
end

function PluribusCodex:IsStepComplete(step, chain, stepIdx)
	if not step then return false end
	if step.itemID and self:HasItemAnywhere(step.itemID) then
		return true
	end
	if step.questID and self:IsQuestCompleted(step.questID) then
		return true
	end
	-- Linear attunement chains: if final key item is owned or a later quest in the chain is done/in-log,
	-- earlier prerequisite steps are inherently complete!
	if chain and chain.category == "Raid" then
		if chain.itemKey and self:HasItemAnywhere(chain.itemKey) then
			return true
		end
		if stepIdx and chain.steps then
			for j = stepIdx + 1, #chain.steps do
				local later = chain.steps[j]
				if later and later.questID and (self:IsQuestCompleted(later.questID) or self:IsQuestInLog(later.questID, later.title)) then
					return true
				end
			end
		end
	end
	return false
end

function PluribusCodex:GetVisibleAttunements()
	local myFaction = UnitFactionGroup and UnitFactionGroup("player") or nil
	local out = {}
	for _, ch in ipairs(self.ATTUNEMENTS or {}) do
		if not myFaction or not ch.faction or ch.faction == "Neutral" or ch.faction == myFaction then
			table.insert(out, ch)
		end
	end
	if #out == 0 then return self.ATTUNEMENTS or {} end
	return out
end

function PluribusCodex:GetChainProgress(chain)
	if not chain then return 0, 0, 0 end
	local steps = chain.steps or {}
	local tot = #steps
	if chain.itemKey and self:HasItemAnywhere(chain.itemKey) then
		return tot, tot, 100
	end
	local done = 0
	for idx, st in ipairs(steps) do
		if self:IsStepComplete(st, chain, idx) then done = done + 1 end
	end
	local pct = tot > 0 and math.floor((done / tot) * 100 + 0.5) or 0
	return done, tot, pct
end

function PluribusCodex:GetInstanceById(id)
	for _, inst in ipairs(self.INSTANCES) do
		if inst.id == id then return inst end
	end
	return self.INSTANCES[1]
end

function PluribusCodex:GetCurrentInstanceMatch()
	local inInst, instType = false, "none"
	if IsInInstance then
		inInst, instType = IsInInstance()
	end
	if not inInst or (instType ~= "party" and instType ~= "raid") then
		return nil
	end
	local candidates = {}
	if GetInstanceInfo then
		local instName = GetInstanceInfo()
		if instName and instName ~= "" then table.insert(candidates, tostring(instName):lower()) end
	end
	if GetRealZoneText then
		local rz = GetRealZoneText()
		if rz and rz ~= "" then table.insert(candidates, tostring(rz):lower()) end
	end
	if GetZoneText then
		local z = GetZoneText()
		if z and z ~= "" then table.insert(candidates, tostring(z):lower()) end
	end
	for _, inst in ipairs(self.INSTANCES) do
		for _, cand in ipairs(candidates) do
			for _, key in ipairs(inst.mapZoneKeys or {}) do
				if cand == key or cand:find(key, 1, true) or key:find(cand, 1, true) then
					return inst
				end
			end
		end
	end
	return nil
end

function PluribusCodex:BroadcastMyAttunements()
	if not self.config.autoSyncGuild then return end
	local myName = (_G.PluribusHive and _G.PluribusHive.GetPlayerShortName and _G.PluribusHive:GetPlayerShortName()) or (UnitName and UnitName("player")) or "Player"
	local entry = { ts = time() }
	local parts = {}
	for _, ch in ipairs(self.ATTUNEMENTS) do
		local _, _, pct = self:GetChainProgress(ch)
		entry[ch.id] = pct
		table.insert(parts, ch.id .. "=" .. tostring(pct))
	end
	self.guildAttunements[myName] = entry
	if _G.PluribusHive and _G.PluribusHive.Send then
		pcall(_G.PluribusHive.Send, _G.PluribusHive, "ATTUNE", table.concat(parts, ","), "GUILD")
	end
end

function PluribusCodex:HandleHiveAttuneMessage(sender, payload)
	if not sender or not payload then return end
	local short = tostring(sender):gsub("%-.+$", "")
	local entry = self.guildAttunements[short] or {}
	entry.ts = time()
	for id, pctStr in tostring(payload):gmatch("([%w_]+)=(%d+)") do
		entry[id] = tonumber(pctStr) or 0
	end
	self.guildAttunements[short] = entry
end

-- ============================================================================
-- 3. REAL BLIZZARD DUNGEON MAP RENDERER (C_Map Art Tiles + Classic WorldMap Tiles)
-- ============================================================================
function PluribusCodex:GetInstanceFloors(inst)
	if not inst then return {} end
	local floors = self.INSTANCE_MAP_FLOORS and self.INSTANCE_MAP_FLOORS[inst.id]
	if floors and #floors > 0 then return floors end
	return {}
end

function PluribusCodex:GetActiveFloorForInstance(inst)
	local floors = self:GetInstanceFloors(inst)
	if #floors == 0 then return nil, 1 end
	self.selectedFloorByInst = self.selectedFloorByInst or {}
	local idx = self.selectedFloorByInst[inst.id]

	-- Auto-match player's live dungeon floor if inside this instance and user hasn't picked another floor
	if not idx and C_Map and C_Map.GetBestMapForUnit then
		local okM, playerMapID = pcall(C_Map.GetBestMapForUnit, "player")
		if okM and playerMapID then
			for i, fl in ipairs(floors) do
				if fl.mapID == playerMapID then
					idx = i
					break
				end
			end
		end
	end
	idx = math.max(1, math.min(#floors, tonumber(idx) or 1))
	return floors[idx], idx, floors
end

function PluribusCodex:ResolveRealMapTiles(floorDef)
	if not floorDef then return nil end

	-- 1. Preferred: Official Blizzard C_Map art layers & tile FileDataIDs (WoW 1.60.1 / Modern Classic engine)
	if floorDef.mapID and C_Map and C_Map.GetMapArtLayers and C_Map.GetMapArtLayerTextures then
		local okL, layers = pcall(C_Map.GetMapArtLayers, floorDef.mapID)
		if okL and type(layers) == "table" and layers[1] then
			local layer = layers[1]
			local okT, textures = pcall(C_Map.GetMapArtLayerTextures, floorDef.mapID, 1)
			if okT and type(textures) == "table" and #textures > 0 then
				local tw = tonumber(layer.tileWidth) or 256
				local th = tonumber(layer.tileHeight) or 256
				local lw = tonumber(layer.layerWidth) or 1002
				local lh = tonumber(layer.layerHeight) or 668
				local cols = math.max(1, math.ceil(lw / tw))
				local rows = math.max(1, math.ceil(lh / th))
				return {
					source = "C_Map",
					mapID = floorDef.mapID,
					textures = textures,
					cols = cols,
					rows = rows,
					tileW = tw,
					tileH = th,
					layerW = lw,
					layerH = lh,
				}
			end
		end
	end

	-- 2. Classic Blizzard Interface\WorldMap\<Folder>\<Prefix><1..12> 4x3 tile grid (1002x668)
	if floorDef.folder and floorDef.prefix then
		local textures = {}
		for i = 1, 12 do
			textures[i] = string.format("Interface\\WorldMap\\%s\\%s%d", floorDef.folder, floorDef.prefix, i)
		end
		return {
			source = "WorldMapTiles",
			mapID = floorDef.mapID,
			textures = textures,
			cols = 4,
			rows = 3,
			tileW = 256,
			tileH = 256,
			layerW = 1002,
			layerH = 668,
		}
	end
	return nil
end

function PluribusCodex:RenderAtlasMapInto(canvas, inst, w, h, onFloorChanged)
	local UI = _G.PluribusUIFramework
	if not canvas or not inst or not UI then return end
	UI:ClearContainer(canvas)
	local cw = math.max(240, w or canvas:GetWidth() or 460)
	local ch = math.max(170, h or canvas:GetHeight() or 260)

	local floorDef, floorIdx, floors = self:GetActiveFloorForInstance(inst)
	local topOffset = 0

	-- Multi-floor / Multi-wing selector bar at top of real dungeon map
	if floors and #floors > 1 then
		topOffset = 26
		local fx = 6
		for idxF, fl in ipairs(floors) do
			local lbl = tostring(fl.label or ("Ebene " .. idxF))
			local bw = math.min(138, math.max(66, #lbl * 6 + 18))
			local fb = UI:CreateButton(canvas, lbl, bw, 20, function()
				PluribusCodex.selectedFloorByInst = PluribusCodex.selectedFloorByInst or {}
				PluribusCodex.selectedFloorByInst[inst.id] = idxF
				if type(onFloorChanged) == "function" then
					onFloorChanged(idxF)
				else
					PluribusCodex:RenderAtlasMapInto(canvas, inst, cw, ch)
				end
			end, idxF == floorIdx)
			fb:SetPoint("TOPLEFT", canvas, "TOPLEFT", fx, -4)
			fx = fx + bw + 4
		end
	end

	-- Aspect-preserving viewport for the real 1002x668 (3:2) Blizzard dungeon map
	local availW = cw - 8
	local availH = ch - topOffset - 8
	local mapTileInfo = self:ResolveRealMapTiles(floorDef)
	local aspect = (mapTileInfo and mapTileInfo.layerW and mapTileInfo.layerH and mapTileInfo.layerH > 0)
		and (mapTileInfo.layerW / mapTileInfo.layerH) or (1002 / 668)

	local mapW = availW
	local mapH = math.floor(mapW / aspect)
	if mapH > availH then
		mapH = availH
		mapW = math.floor(mapH * aspect)
	end
	local offX = math.floor((cw - mapW) / 2)
	local offY = topOffset + math.floor((availH - mapH) / 2) + 4

	local mapViewport = CreateFrame("Frame", nil, canvas)
	mapViewport:SetSize(mapW, mapH)
	mapViewport:SetPoint("TOPLEFT", canvas, "TOPLEFT", offX, -offY)
	canvas.mapViewport = mapViewport
	canvas.renderedMapSource = nil

	-- Subtle dark parchment frame behind map tiles
	local bg = mapViewport:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(mapViewport)
	if bg.SetColorTexture then
		bg:SetColorTexture(0.06, 0.08, 0.12, 0.96)
	else
		bg:SetTexture("Interface\\Buttons\\WHITE8X8")
		bg:SetVertexColor(0.06, 0.08, 0.12, 0.96)
	end

	-- Render real Blizzard Dungeon Map Tiles (4x3 grid cropped cleanly to exact layerW x layerH)
	local tilesRendered = 0
	if mapTileInfo and mapTileInfo.textures and #mapTileInfo.textures > 0 then
		local scaleX = mapW / (mapTileInfo.layerW or 1002)
		local scaleY = mapH / (mapTileInfo.layerH or 668)
		local cols = mapTileInfo.cols or 4
		local rows = mapTileInfo.rows or 3
		local tw = mapTileInfo.tileW or 256
		local th = mapTileInfo.tileH or 256

		for r = 1, rows do
			for c = 1, cols do
				local tIdx = (r - 1) * cols + c
				local texRef = mapTileInfo.textures[tIdx]
				if texRef then
					local rawX = (c - 1) * tw
					local rawY = (r - 1) * th
					local visW = math.min(tw, (mapTileInfo.layerW or 1002) - rawX)
					local visH = math.min(th, (mapTileInfo.layerH or 668) - rawY)
					if visW > 0 and visH > 0 then
						local tile = mapViewport:CreateTexture(nil, "ARTWORK")
						tile:SetPoint("TOPLEFT", mapViewport, "TOPLEFT", rawX * scaleX, -(rawY * scaleY))
						tile:SetSize(visW * scaleX + 0.5, visH * scaleY + 0.5)
						tile:SetTexture(texRef)
						if tile.SetTexCoord then
							tile:SetTexCoord(0, visW / tw, 0, visH / th)
						end
						tilesRendered = tilesRendered + 1
					end
				end
			end
		end
		canvas.renderedMapSource = mapTileInfo.source
		canvas.renderedTileCount = tilesRendered
		canvas.renderedMapID = mapTileInfo.mapID
	end

	-- Small floor/map badge in bottom-left of real dungeon map
	local badgeTxt = (floorDef and floorDef.label) and (tostring(floorDef.label) .. (floorDef.mapID and (" · Map #" .. floorDef.mapID) or "")) or tostring(inst.name)
	local mapTag = mapViewport:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	mapTag:SetPoint("BOTTOMLEFT", mapViewport, "BOTTOMLEFT", 6, 4)
	mapTag:SetText("|cff94a3b8" .. badgeTxt .. "|r")

	-- Live Player Position Arrow when currently inside this dungeon floor!
	if floorDef and floorDef.mapID and C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition then
		local okM, curMapID = pcall(C_Map.GetBestMapForUnit, "player")
		if okM and curMapID == floorDef.mapID then
			local okPos, pos = pcall(C_Map.GetPlayerMapPosition, curMapID, "player")
			if okPos and pos and pos.GetXY then
				local px, py = pos:GetXY()
				if type(px) == "number" and type(py) == "number" and (px > 0 or py > 0) then
					local pPin = mapViewport:CreateTexture(nil, "OVERLAY")
					pPin:SetSize(18, 18)
					pPin:SetPoint("CENTER", mapViewport, "TOPLEFT", px * mapW, -(py * mapH))
					pPin:SetTexture("Interface\\Minimap\\MinimapArrow")
					if GetPlayerFacing and pPin.SetRotation then
						local okF, facing = pcall(GetPlayerFacing)
						if okF and type(facing) == "number" then
							pcall(pPin.SetRotation, pPin, facing)
						end
					end
				end
			end
		end
	end

	-- Entrance Portal Marker [E]
	if inst.entrancePin then
		local ex = (inst.entrancePin.x / 100) * mapW
		local ey = (inst.entrancePin.y / 100) * mapH
		local ep = CreateFrame("Button", nil, mapViewport, BackdropTemplateMixin and "BackdropTemplate" or nil)
		ep:SetSize(22, 22)
		ep:SetPoint("CENTER", mapViewport, "TOPLEFT", ex, -ey)
		ep:SetFrameLevel((mapViewport:GetFrameLevel() or 5) + 4)
		UI:ApplyBackdrop(ep, 0.06, 0.34, 0.22, 0.94, 0.29, 0.87, 0.50, 1)
		local et = ep:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		et:SetPoint("CENTER")
		et:SetText("|cff4ade80E|r")
		ep:SetScript("OnEnter", function(selfBtn)
			GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
			GameTooltip:SetText("|cff4ade80Eingang: " .. inst.name .. "|r")
			GameTooltip:AddLine(string.format("Welt-Zone: %s (%.1f, %.1f)", inst.zone, inst.x, inst.y), 0.82, 0.88, 0.96)
			GameTooltip:AddLine("Klick: Route zum Eingang setzen", 0.55, 0.85, 1.0)
			GameTooltip:Show()
		end)
		ep:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		ep:SetScript("OnClick", function()
			PluribusCodex:RouteToLocation(inst.zone, inst.x, inst.y, inst.name .. " Eingang")
		end)
	end

	-- Interactive Boss Pins overlaid directly on the real Blizzard dungeon map
	for idx, boss in ipairs(inst.bosses or {}) do
		local bx = ((boss.x or (20 + idx * 16)) / 100) * mapW
		local by = ((boss.y or 50) / 100) * mapH
		local pin = CreateFrame("Button", nil, mapViewport, BackdropTemplateMixin and "BackdropTemplate" or nil)
		pin:SetSize(22, 22)
		pin:SetPoint("CENTER", mapViewport, "TOPLEFT", bx, -by)
		pin:SetFrameLevel((mapViewport:GetFrameLevel() or 5) + 5)
		UI:ApplyBackdrop(pin, 0.14, 0.08, 0.22, 0.92, 0.96, 0.72, 0.20, 1)
		local pt = pin:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		pt:SetPoint("CENTER")
		pt:SetText("|cfffbbf24" .. tostring(boss.num or idx) .. "|r")

		local lbl = mapViewport:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		lbl:SetPoint("TOP", pin, "BOTTOM", 0, -1)
		lbl:SetText("|cfff8fafc" .. tostring(boss.name or ""):sub(1, 16) .. "|r")

		pin:SetScript("OnEnter", function(selfBtn)
			GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
			GameTooltip:SetText(string.format("|cfffbbf24[%d] %s|r", boss.num or idx, tostring(boss.name)))
			if boss.tank then GameTooltip:AddLine("|cfffbbf24Tank:|r " .. boss.tank, 0.92, 0.94, 0.98, true) end
			if boss.heal then GameTooltip:AddLine("|cff4ade80Heiler:|r " .. boss.heal, 0.92, 0.94, 0.98, true) end
			if boss.dps  then GameTooltip:AddLine("|cfff87171DPS:|r " .. boss.dps, 0.92, 0.94, 0.98, true) end
			GameTooltip:AddLine("|cff38bdf8Klick: AtlasLoot für diesen Dungeon öffnen|r", 0.55, 0.85, 1.0)
			GameTooltip:Show()
		end)
		pin:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		pin:SetScript("OnClick", function()
			if _G.PluribusHiveAtlasLoot and _G.PluribusHiveAtlasLoot.Open then
				_G.PluribusHiveAtlasLoot:Open()
			elseif _G.PluribusHiveAtlasLoot and _G.PluribusHiveAtlasLoot.Toggle then
				_G.PluribusHiveAtlasLoot:Toggle()
			end
		end)
	end
end

-- ============================================================================
-- 4. AUTOMATIC WORLDMAP ATLAS DUNGEON REPLACEMENT (Zero-Taint Overlay!)
-- ============================================================================
function PluribusCodex:EnsureWorldMapOverlay()
	if self.worldMapOverlay then return self.worldMapOverlay end
	local wm = _G.WorldMapFrame
	local UI = _G.PluribusUIFramework
	if not wm or not UI then return nil end

	local host = wm.ScrollContainer or _G.WorldMapDetailFrame or wm
	local ov = CreateFrame("Frame", "PluribusAtlasWorldMapOverlay", wm, BackdropTemplateMixin and "BackdropTemplate" or nil)
	ov:SetPoint("TOPLEFT", host, "TOPLEFT", 2, -2)
	ov:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", -2, 2)
	ov:SetFrameStrata("HIGH")
	ov:SetFrameLevel((wm:GetFrameLevel() or 10) + 25)
	ov:EnableMouse(true)
	UI:ApplyBackdrop(ov, 0.05, 0.08, 0.13, 0.98, 0.24, 0.36, 0.52, 0.96)

	local topBar = CreateFrame("Frame", nil, ov, BackdropTemplateMixin and "BackdropTemplate" or nil)
	topBar:SetHeight(32)
	topBar:SetPoint("TOPLEFT", ov, "TOPLEFT", 6, -6)
	topBar:SetPoint("TOPRIGHT", ov, "TOPRIGHT", -6, -6)
	UI:ApplyBackdrop(topBar, 0.08, 0.12, 0.20, 0.96, 0.22, 0.32, 0.46, 0.90)
	ov.topBar = topBar

	local title = UI:CreateLabel(topBar, "|cff38bdf8Atlas Dungeon-Karte|r", 1, 1, 1, "GameFontNormal")
	title:SetPoint("LEFT", topBar, "LEFT", 10, 0)
	ov.title = title

	local stdBtn = UI:CreateButton(topBar, "Standard-Karte", 112, 22, function()
		PluribusCodex.manualWorldMapOverride = true
		ov:Hide()
		if PluribusCodex.worldMapRestoreBtn then PluribusCodex.worldMapRestoreBtn:Show() end
	end)
	stdBtn:SetPoint("RIGHT", topBar, "RIGHT", -6, 0)

	local lootBtn = UI:CreateButton(topBar, "Loot-Tabelle", 92, 22, function()
		if _G.PluribusHiveAtlasLoot and _G.PluribusHiveAtlasLoot.Toggle then
			_G.PluribusHiveAtlasLoot:Toggle()
		end
	end, true)
	lootBtn:SetPoint("RIGHT", stdBtn, "LEFT", -6, 0)

	local questBtn = UI:CreateButton(topBar, "Quests & Prequests", 132, 22, function()
		if ov._activeInst then
			PluribusCodex:StartDungeonQuestPrepRoute(ov._activeInst)
		end
	end)
	questBtn:SetPoint("RIGHT", lootBtn, "LEFT", -6, 0)

	local mapCanvas = CreateFrame("Frame", nil, ov, BackdropTemplateMixin and "BackdropTemplate" or nil)
	mapCanvas:SetPoint("TOPLEFT", topBar, "BOTTOMLEFT", 0, -6)
	mapCanvas:SetPoint("BOTTOMRIGHT", ov, "BOTTOMRIGHT", -246, 8)
	UI:ApplyBackdrop(mapCanvas, 0.04, 0.07, 0.11, 0.98, 0.20, 0.30, 0.44, 0.90)
	ov.mapCanvas = mapCanvas

	local sidePanel = CreateFrame("Frame", nil, ov, BackdropTemplateMixin and "BackdropTemplate" or nil)
	sidePanel:SetWidth(234)
	sidePanel:SetPoint("TOPRIGHT", topBar, "BOTTOMRIGHT", 0, -6)
	sidePanel:SetPoint("BOTTOMRIGHT", ov, "BOTTOMRIGHT", -6, 8)
	UI:ApplyBackdrop(sidePanel, 0.07, 0.10, 0.16, 0.96, 0.20, 0.30, 0.44, 0.90)
	ov.sidePanel = sidePanel

	ov:Hide()
	self.worldMapOverlay = ov

	-- Small floating button on WorldMapFrame to re-enable Atlas view if user switched to Standard Map
	local restoreBtn = UI:CreateButton(wm, "Atlas Dungeon-Karte", 138, 22, function()
		PluribusCodex.manualWorldMapOverride = false
		PluribusCodex:UpdateWorldMapOverlay()
	end, true)
	restoreBtn:SetFrameStrata("HIGH")
	restoreBtn:SetFrameLevel((wm:GetFrameLevel() or 10) + 26)
	restoreBtn:SetPoint("TOPRIGHT", host, "TOPRIGHT", -12, -10)
	restoreBtn:Hide()
	self.worldMapRestoreBtn = restoreBtn

	return ov
end

function PluribusCodex:UpdateWorldMapOverlay()
	local wm = _G.WorldMapFrame
	if not wm or not wm:IsShown() then
		if self.worldMapOverlay then self.worldMapOverlay:Hide() end
		if self.worldMapRestoreBtn then self.worldMapRestoreBtn:Hide() end
		return
	end
	local inst = self:GetCurrentInstanceMatch()
	if not inst or self.config.autoReplaceWorldMap == false then
		if self.worldMapOverlay then self.worldMapOverlay:Hide() end
		if self.worldMapRestoreBtn then self.worldMapRestoreBtn:Hide() end
		return
	end

	local ov = self:EnsureWorldMapOverlay()
	if not ov then return end

	if self.lastInstanceKey ~= inst.id then
		self.lastInstanceKey = inst.id
		self.manualWorldMapOverride = false
	end

	if self.manualWorldMapOverride then
		ov:Hide()
		if self.worldMapRestoreBtn then self.worldMapRestoreBtn:Show() end
		return
	end

	if self.worldMapRestoreBtn then self.worldMapRestoreBtn:Hide() end
	ov._activeInst = inst
	ov:Show()
	ov.title:SetText(string.format("|cff38bdf8Atlas Dungeon-Karte:|r |cffffffff%s|r |cff94a3b8(Lv %s · %dP)|r", inst.name, inst.level, inst.players))

	local cw = math.max(300, ov.mapCanvas:GetWidth() or 480)
	local ch = math.max(220, ov.mapCanvas:GetHeight() or 360)
	self:RenderAtlasMapInto(ov.mapCanvas, inst, cw, ch)

	-- Populate right-hand Boss & Quest Legend
	local UI = _G.PluribusUIFramework
	UI:ClearContainer(ov.sidePanel)
	local sh = UI:CreateLabel(ov.sidePanel, "|cfffbbf24Bosse & Taktik (Hover auf Pins)|r", 1, 1, 1, "GameFontHighlightSmall")
	sh:SetPoint("TOPLEFT", ov.sidePanel, "TOPLEFT", 8, -8)

	local scH = math.max(180, (ov.sidePanel:GetHeight() or 340) - 34)
	local scroll = UI:CreateScrollFrame(ov.sidePanel, nil, 220, scH)
	scroll:SetPoint("TOPLEFT", ov.sidePanel, "TOPLEFT", 6, -26)
	local sc = scroll.content
	local y = -2
	for idx, boss in ipairs(inst.bosses or {}) do
		local row = UI:CreateListRow(sc, 196, 44, idx)
		row:SetPoint("TOPLEFT", sc, "TOPLEFT", 2, y)
		local b1 = UI:CreateLabel(row, string.format("|cfffbbf24[%d]|r |cffffffff%s|r", boss.num or idx, tostring(boss.name)), 1, 1, 1, "GameFontHighlightSmall")
		b1:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -4)
		b1:SetWidth(184)
		if b1.SetWordWrap then b1:SetWordWrap(false) end
		local b2 = UI:CreateLabel(row, tostring(boss.tank or boss.dps or ""):sub(1, 52), 0.72, 0.80, 0.90, "GameFontHighlightSmall")
		b2:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -20)
		b2:SetWidth(184)
		y = y - 48
	end
	if inst.quests and #inst.quests > 0 then
		local qHdr = UI:CreateLabel(sc, "|cff38bdf8Dungeon-Quests:|r", 1, 1, 1, "GameFontHighlightSmall")
		qHdr:SetPoint("TOPLEFT", sc, "TOPLEFT", 4, y - 4)
		y = y - 22
		local myFaction = UnitFactionGroup and UnitFactionGroup("player") or "Alliance"
		for _, q in ipairs(inst.quests) do
			if q.faction == "Neutral" or q.faction == myFaction then
				local done = self:IsQuestCompleted(q.q)
				local active = self:IsQuestInLog(q.q, q.name)
				local tag = done and "|cff4ade80[OK]|r" or (active and "|cff38bdf8[LOG]|r" or "|cfffbbf24[OFFEN]|r")
				local ql = UI:CreateLabel(sc, tag .. " " .. tostring(q.name):sub(1, 24), 0.86, 0.90, 0.96, "GameFontHighlightSmall")
				ql:SetPoint("TOPLEFT", sc, "TOPLEFT", 4, y)
				ql:SetWidth(190)
				y = y - 16
			end
		end
	end
	sc:SetHeight(math.max(scH - 10, math.abs(y) + 12))
end

function PluribusCodex:HookWorldMap()
	local wm = _G.WorldMapFrame
	if not wm or self._worldMapHooked then return end
	self._worldMapHooked = true
	if wm.HookScript then
		pcall(wm.HookScript, wm, "OnShow", function()
			if C_Timer and C_Timer.After then
				C_Timer.After(0.05, function() PluribusCodex:UpdateWorldMapOverlay() end)
			else
				PluribusCodex:UpdateWorldMapOverlay()
			end
		end)
		pcall(wm.HookScript, wm, "OnHide", function()
			if PluribusCodex.worldMapOverlay then PluribusCodex.worldMapOverlay:Hide() end
			if PluribusCodex.worldMapRestoreBtn then PluribusCodex.worldMapRestoreBtn:Hide() end
		end)
	end
end

-- ============================================================================
-- 5. DUNGEON QUEST & PREQUEST COLLECTION ROUTE + RESIZABLE PREP TRACKER HUD
-- ============================================================================
function PluribusCodex:RouteToLocation(zone, x, y, label)
	if _G.PluribusHiveForever and _G.PluribusHiveForever.PlanJourneyTo then
		local ok = pcall(_G.PluribusHiveForever.PlanJourneyTo, _G.PluribusHiveForever, zone, x, y, label)
		if ok then return true end
	end
	if _G.PluribusNavigationUI and _G.PluribusNavigationUI.SetWaypoint then
		pcall(_G.PluribusNavigationUI.SetWaypoint, _G.PluribusNavigationUI, label or zone, zone, x, y)
		return true
	end
	if _G.PluribusUIFramework then
		_G.PluribusUIFramework:ShowNotification(string.format("|cff38bdf8Ziel:|r %s — %s (%.1f, %.1f)", tostring(label), tostring(zone), tonumber(x) or 50, tonumber(y) or 50), 3.0)
	end
	return false
end

function PluribusCodex:BuildDungeonPrepSteps(inst)
	if not inst then return {} end
	local myFaction = UnitFactionGroup and UnitFactionGroup("player") or "Alliance"
	local steps = {}
	local seenQ = {}

	for _, q in ipairs(inst.quests or {}) do
		if q.faction == "Neutral" or q.faction == myFaction then
			local mainDone = self:IsQuestCompleted(q.q)
			local mainInLog = self:IsQuestInLog(q.q, q.name)
			-- 1. Prequests first (only if main quest not yet completed or accepted)
			if not mainDone and not mainInLog and q.pre then
				for _, pre in ipairs(q.pre) do
					if pre.q and not seenQ[pre.q] then
						seenQ[pre.q] = true
						local pDone = self:IsQuestCompleted(pre.q)
						table.insert(steps, {
							kind = "PREQUEST",
							questID = pre.q,
							title = pre.name,
							npc = pre.npc,
							zone = pre.zone,
							x = pre.x,
							y = pre.y,
							done = pDone,
							inLog = self:IsQuestInLog(pre.q, pre.name),
						})
					end
				end
			end
			-- 2. Main Dungeon Quest pickup
			if q.q and not seenQ[q.q] then
				seenQ[q.q] = true
				table.insert(steps, {
					kind = "QUEST",
					questID = q.q,
					title = q.name,
					npc = q.npc,
					zone = q.zone,
					x = q.x,
					y = q.y,
					done = mainDone or mainInLog,
					inLog = mainInLog,
				})
			end
		end
	end

	-- 3. Final step: Enter the Dungeon!
	table.insert(steps, {
		kind = "ENTRANCE",
		title = "Dungeon betreten: " .. tostring(inst.name),
		npc = "Instanz-Eingang",
		zone = inst.zone,
		x = inst.x,
		y = inst.y,
		done = false,
	})
	return steps
end

function PluribusCodex:EnsurePrepTrackerFrame()
	if self.prepFrame then return self.prepFrame end
	local UI = _G.PluribusUIFramework
	if not UI then return nil end

	local f = UI:CreateFrame("PluribusDungeonPrepTracker", UIParent, 360, 320, "Dungeon-Quest Vorbereitung", "Prequests & Quests einsammeln")
	f:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -36, -150)

	local body = CreateFrame("Frame", nil, f.content)
	body:SetPoint("TOPLEFT", f.content, "TOPLEFT", 10, -8)
	body:SetPoint("BOTTOMRIGHT", f.content, "BOTTOMRIGHT", -10, 8)
	f.body = body

	if UI.MakeResizable then
		UI:MakeResizable(f, {
			storageKey = "PluribusDungeonPrepTracker",
			minWidth = 300,
			minHeight = 220,
			maxWidth = 640,
			maxHeight = 680,
			defaultWidth = 360,
			defaultHeight = 320,
			onResize = function(_, _, isFinal)
				if isFinal and f:IsVisible() then
					PluribusCodex:RefreshPrepTracker()
				end
			end,
		})
	end

	f:Hide()
	self.prepFrame = f
	return f
end

function PluribusCodex:BuildAttunementTrackerSteps(chain)
	if not chain then return {} end
	local steps = {}
	for idx, st in ipairs(chain.steps or {}) do
		local done = self:IsStepComplete(st, chain, idx)
		local inLog = (not done and st.questID) and self:IsQuestInLog(st.questID, st.title) or false
		steps[#steps + 1] = {
			kind = "ATTUNE",
			stepIdx = idx,
			rawStep = st,
			questID = st.questID,
			itemID = st.itemID,
			title = st.title or ("Schritt " .. tostring(idx)),
			npc = st.npc or st.note or chain.name,
			note = st.note or "",
			zone = st.zone or chain.zone or "Azeroth",
			x = tonumber(st.x) or tonumber(chain.x) or 50,
			y = tonumber(st.y) or tonumber(chain.y) or 50,
			done = done,
			inLog = inLog,
		}
	end
	return steps
end

function PluribusCodex:StartAttunementGuide(chainOrId, startIdx)
	local chain = chainOrId
	if type(chainOrId) == "string" then
		for _, ch in ipairs(self.ATTUNEMENTS or {}) do
			if ch.id == chainOrId then chain = ch; break end
		end
	end
	if type(chain) ~= "table" then return false end

	local steps = self:BuildAttunementTrackerSteps(chain)
	if #steps == 0 then return false end
	local firstOpen = tonumber(startIdx)
	if not firstOpen then
		firstOpen = #steps
		for i, st in ipairs(steps) do
			if not st.done then
				firstOpen = i
				break
			end
		end
	end
	firstOpen = math.max(1, math.min(#steps, firstOpen))

	self.prepState = {
		mode = "attune",
		chain = chain,
		title = chain.name,
		steps = steps,
		currentIdx = firstOpen,
	}
	local f = self:EnsurePrepTrackerFrame()
	if f then
		if f.title then f.title:SetText("Einstimmungs-Tracker") end
		if f.subtitle then f.subtitle:SetText(tostring(chain.name or "Einstimmung")) end
		f:Show()
	end
	self:RefreshPrepTracker()
	if _G.PluribusHiveForever and _G.PluribusHiveForever.UpdateTracker then
		pcall(_G.PluribusHiveForever.UpdateTracker, _G.PluribusHiveForever)
	end

	local cur = steps[firstOpen]
	if cur then
		self:RouteToLocation(cur.zone, cur.x, cur.y, string.format("[Einstimmung] %s", cur.title))
	end
	if _G.PluribusUIFramework and _G.PluribusUIFramework.ShowNotification then
		_G.PluribusUIFramework:ShowNotification(
			string.format("|cff38bdf8Einstimmungs-Guide gestartet:|r %s (Schritt %d/%d)", tostring(chain.name), firstOpen, #steps),
			3.2
		)
	end
	return true
end

function PluribusCodex:StartDungeonQuestPrepRoute(inst)
	if not inst then return end
	local steps = self:BuildDungeonPrepSteps(inst)
	local firstOpen = #steps
	for i, st in ipairs(steps) do
		if not st.done then
			firstOpen = i
			break
		end
	end
	self.prepState = {
		mode = "dungeon",
		inst = inst,
		title = inst.name,
		steps = steps,
		currentIdx = firstOpen,
	}
	local f = self:EnsurePrepTrackerFrame()
	if f then
		if f.title then f.title:SetText("Dungeon-Quest Vorbereitung") end
		if f.subtitle then f.subtitle:SetText("Prequests & Quests einsammeln") end
		f:Show()
	end
	self:RefreshPrepTracker()
	if _G.PluribusHiveForever and _G.PluribusHiveForever.UpdateTracker then
		pcall(_G.PluribusHiveForever.UpdateTracker, _G.PluribusHiveForever)
	end

	local cur = steps[firstOpen]
	if cur then
		self:RouteToLocation(cur.zone, cur.x, cur.y, string.format("[%s] %s (%s)", cur.kind == "PREQUEST" and "Prequest" or (cur.kind == "QUEST" and "Quest" or "Dungeon"), cur.title, cur.npc or cur.zone))
	end
	if _G.PluribusUIFramework then
		local openCount = 0
		for _, st in ipairs(steps) do if st.kind ~= "ENTRANCE" and not st.done then openCount = openCount + 1 end end
		if openCount > 0 then
			_G.PluribusUIFramework:ShowNotification(string.format("|cff38bdf8%s Prep-Route gestartet:|r %d Prequests/Quests vor dem Dungeon.", inst.name, openCount), 3.4)
		else
			_G.PluribusUIFramework:ShowNotification(string.format("|cff4ade80Alle %s Quests bereits vorhanden! Route direkt zum Eingang.|r", inst.name), 3.2)
		end
	end
end

function PluribusCodex:RefreshPrepTracker(autoAdvance)
	local st = self.prepState
	local f = self.prepFrame
	if not st or not f or not f:IsShown() then return end
	local UI = _G.PluribusUIFramework
	if not UI then return end

	-- Re-evaluate quest & attunement item completion status live
	for _, step in ipairs(st.steps or {}) do
		if step.kind == "ATTUNE" and st.chain then
			step.done = self:IsStepComplete(step.rawStep or step, st.chain, step.stepIdx)
			step.inLog = (not step.done and step.questID) and self:IsQuestInLog(step.questID, step.title) or false
		elseif step.kind == "PREQUEST" and step.questID then
			step.done = self:IsQuestCompleted(step.questID)
			step.inLog = self:IsQuestInLog(step.questID, step.title)
		elseif step.kind == "QUEST" and step.questID then
			step.inLog = self:IsQuestInLog(step.questID, step.title)
			step.done = self:IsQuestCompleted(step.questID) or step.inLog
		end
	end

	if autoAdvance then
		local cur = st.steps[st.currentIdx]
		if cur and cur.done and st.currentIdx < #st.steps then
			for i = st.currentIdx + 1, #st.steps do
				if not st.steps[i].done or st.steps[i].kind == "ENTRANCE" then
					st.currentIdx = i
					local nxt = st.steps[i]
					self:RouteToLocation(nxt.zone, nxt.x, nxt.y, nxt.title .. " (" .. tostring(nxt.npc or nxt.zone) .. ")")
					if UI.ShowNotification then
						UI:ShowNotification("|cff4ade80Schritt abgeschlossen!|r Nächster Schritt: |cfffbbf24" .. tostring(nxt.title) .. "|r", 3.0)
					end
					break
				end
			end
		end
	end

	local p = f.body
	UI:ClearContainer(p)
	local pw = math.max(270, math.floor((f:GetWidth() or 360) - 24))
	local ph = math.max(160, math.floor((f:GetHeight() or 320) - 66))

	local doneCnt = 0
	for _, s in ipairs(st.steps) do if s.done then doneCnt = doneCnt + 1 end end
	local displayTitle = st.title or (st.chain and st.chain.name) or (st.inst and st.inst.name) or "Guide"
	local totalGoal = (st.mode == "attune") and math.max(1, #st.steps) or math.max(1, #st.steps - 1)
	local hdr = UI:CreateLabel(p, string.format("|cffffffff%s|r · |cff4ade80%d/%d erledigt|r", tostring(displayTitle), doneCnt, totalGoal), 1, 1, 1, "GameFontHighlightSmall")
	hdr:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -2)

	local cur = st.steps[st.currentIdx] or st.steps[#st.steps]
	local routeBtn = UI:CreateButton(p, "Route setzen", 92, 22, function()
		if cur then PluribusCodex:RouteToLocation(cur.zone, cur.x, cur.y, cur.title) end
	end, true)
	routeBtn:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -20)

	local nextBtn = UI:CreateButton(p, "Nächster Schritt", 112, 22, function()
		if st.currentIdx < #st.steps then
			st.currentIdx = st.currentIdx + 1
			local nxt = st.steps[st.currentIdx]
			if nxt then PluribusCodex:RouteToLocation(nxt.zone, nxt.x, nxt.y, nxt.title) end
			PluribusCodex:RefreshPrepTracker()
			if _G.PluribusHiveForever and _G.PluribusHiveForever.UpdateTracker then
				pcall(_G.PluribusHiveForever.UpdateTracker, _G.PluribusHiveForever)
			end
		end
	end)
	nextBtn:SetPoint("LEFT", routeBtn, "RIGHT", 6, 0)

	local clearBtn = UI:CreateButton(p, "Fertig", 56, 22, function()
		PluribusCodex.prepState = nil
		f:Hide()
		if _G.PluribusHiveForever and _G.PluribusHiveForever.UpdateTracker then
			pcall(_G.PluribusHiveForever.UpdateTracker, _G.PluribusHiveForever)
		end
	end)
	clearBtn:SetPoint("RIGHT", p, "RIGHT", -2, -20)

	local scH = math.max(100, ph - 50)
	local scroll = UI:CreateScrollFrame(p, "PluribusDungeonPrepScroll", pw, scH)
	scroll:SetPoint("TOPLEFT", p, "TOPLEFT", 0, -48)
	local sc = scroll.content
	local y = -2
	for idx, step in ipairs(st.steps or {}) do
		local isCur = (idx == st.currentIdx)
		local row = UI:CreateListRow(sc, pw - 24, 38, idx, function()
			st.currentIdx = idx
			PluribusCodex:RouteToLocation(step.zone, step.x, step.y, step.title)
			PluribusCodex:RefreshPrepTracker()
		end)
		row:SetPoint("TOPLEFT", sc, "TOPLEFT", 2, y)

		local tag
		if step.done then
			tag = "|cff4ade80[OK]|r "
		elseif step.kind == "ATTUNE" then
			tag = step.inLog and "|cff38bdf8[LOG]|r " or string.format("|cfffbbf24[%d]|r ", step.stepIdx or idx)
		elseif step.kind == "PREQUEST" then
			tag = step.inLog and "|cfff97316[PRE·LOG]|r " or "|cfff97316[PRE]|r "
		elseif step.kind == "QUEST" then
			tag = "|cff38bdf8[QUEST]|r "
		else
			tag = "|cff4ade80[DUNGEON]|r "
		end
		local marker = isCur and "|cfffbbf24> |r" or ""
		local l1 = UI:CreateLabel(row, marker .. tag .. "|cffffffff" .. tostring(step.title) .. "|r", 1, 1, 1, "GameFontHighlightSmall")
		l1:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -4)
		l1:SetWidth(pw - 40)
		if l1.SetWordWrap then l1:SetWordWrap(false) end

		local l2 = UI:CreateLabel(row, string.format("%s · %s (%.1f, %.1f)", tostring(step.npc or "-"), tostring(step.zone or "-"), tonumber(step.x) or 50, tonumber(step.y) or 50), 0.72, 0.80, 0.90, "GameFontHighlightSmall")
		l2:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 6, 4)
		l2:SetWidth(pw - 40)
		if l2.SetWordWrap then l2:SetWordWrap(false) end
		y = y - 42
	end
	sc:SetHeight(math.max(scH - 8, math.abs(y) + 10))
end

-- ============================================================================
-- 6. UNIFIED OBSIDIAN CODEX WINDOW (Atlas | Journal | Attunements | Guild)
-- ============================================================================
function PluribusCodex:CreateWindow()
	if self.window then return self.window end
	local UI = _G.PluribusUIFramework
	if not UI then return nil end

	local f = UI:CreateFrame("PluribusCodexWindow", UIParent, 800, 540, "Pluribus Codex", "Instanz-Atlas · Dungeon-Quests & Prequests · Journal · Einstimmungen")
	f:SetPoint("CENTER")

	local tabs = {
		{ id = "atlas",   label = "Instanz-Atlas",     w = 136 },
		{ id = "journal", label = "Dungeon Journal",   w = 148 },
		{ id = "attune",  label = "Einstimmungen",     w = 144 },
		{ id = "guild",   label = "Gilden-Matrix",     w = 136 },
	}
	f.tabBtns = {}
	local tx = 14
	for _, td in ipairs(tabs) do
		local b = UI:CreateButton(f.content, td.label, td.w, 24, function()
			PluribusCodex.activeTab = td.id
			PluribusCodex:RefreshWindow()
		end)
		b:SetPoint("TOPLEFT", f.content, "TOPLEFT", tx, -6)
		f.tabBtns[td.id] = b
		tx = tx + td.w + 6
	end

	local autoMapBtn = UI:CreateButton(f.content, "Auto-Map: AN", 104, 24, function()
		PluribusCodex.config.autoReplaceWorldMap = not (PluribusCodex.config.autoReplaceWorldMap ~= false)
		PluribusCodex:SaveConfig()
		PluribusCodex:RefreshWindow()
		PluribusCodex:UpdateWorldMapOverlay()
	end)
	autoMapBtn:SetPoint("TOPRIGHT", f.content, "TOPRIGHT", -112, -6)
	f.autoMapBtn = autoMapBtn

	local syncBtn = UI:CreateButton(f.content, "Gilde Sync", 92, 24, function()
		PluribusCodex:BroadcastMyAttunements()
		if _G.PluribusUIFramework then _G.PluribusUIFramework:ShowNotification("Einstimmungs-Fortschritt an Gilde gesendet!", 2.2) end
		PluribusCodex:RefreshWindow()
	end, true)
	syncBtn:SetPoint("TOPRIGHT", f.content, "TOPRIGHT", -14, -6)

	local body = CreateFrame("Frame", nil, f.content)
	body:SetPoint("TOPLEFT", f.content, "TOPLEFT", 12, -36)
	body:SetPoint("BOTTOMRIGHT", f.content, "BOTTOMRIGHT", -12, 10)
	f.body = body

	if UI.MakeResizable then
		UI:MakeResizable(f, {
			storageKey = "PluribusCodexWindow",
			minWidth = 700,
			minHeight = 420,
			maxWidth = 1360,
			maxHeight = 920,
			defaultWidth = 800,
			defaultHeight = 540,
			onResize = function(_, _, isFinal)
				if isFinal and f:IsVisible() then
					PluribusCodex:RefreshWindow()
				end
			end,
		})
	end

	f:Hide()
	self.window = f
	return f
end

function PluribusCodex:Open(tabId)
	if tabId then self.activeTab = tabId end
	local f = self:CreateWindow()
	if not f then return end
	f:Show()
	self:RefreshWindow()
end

function PluribusCodex:Toggle(tabId)
	local f = self:CreateWindow()
	if not f then return end
	if f:IsVisible() and (not tabId or tabId == self.activeTab) then
		f:Hide()
	else
		self:Open(tabId)
	end
end

function PluribusCodex:RefreshWindow()
	local f = self.window
	if not f or not f:IsVisible() then return end
	local UI = _G.PluribusUIFramework
	if not UI then return end

	for id, b in pairs(f.tabBtns or {}) do
		if b.SetActiveState then b:SetActiveState(id == self.activeTab) end
	end
	if f.autoMapBtn then
		local on = self.config.autoReplaceWorldMap ~= false
		f.autoMapBtn:SetText(on and "|cff4ade80Auto-Map: AN|r" or "|cff94a3b8Auto-Map: AUS|r")
	end

	local p = f.body
	UI:ClearContainer(p)
	local w = math.max(660, math.floor((f:GetWidth() or 800) - 40))
	local h = math.max(360, math.floor((f:GetHeight() or 540) - 96))
	local tab = self.activeTab

	if tab == "attune" then
		local leftW = 224
		local rightW = math.max(420, w - leftW - 12)
		local leftCard = UI:CreateSection(p, "Schlüssel & Einstimmungen", leftW, h)
		leftCard:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -2)

		local visibleChains = self:GetVisibleAttunements()
		local activeChain = visibleChains[1] or self.ATTUNEMENTS[1]
		local ly = -28
		for _, ch in ipairs(visibleChains) do
			if ch.id == self.selectedChain then activeChain = ch end
			local _, _, pct = self:GetChainProgress(ch)
			local col = pct >= 100 and "|cff4ade80" or (pct > 0 and "|cfffbbf24" or "|cff94a3b8")
			local btn = UI:CreateButton(leftCard, string.format("%s (%s%d%%|r)", ch.name:sub(1, 20), col, pct), leftW - 18, 26, function()
				PluribusCodex.selectedChain = ch.id
				PluribusCodex:RefreshWindow()
			end)
			btn:SetPoint("TOPLEFT", leftCard, "TOPLEFT", 9, ly)
			if btn.SetActiveState then btn:SetActiveState(ch.id == activeChain.id) end
			ly = ly - 30
		end
		self.selectedChain = activeChain.id

		local d, t, pct = self:GetChainProgress(activeChain)
		local rightCard = UI:CreateSection(p, string.format("%s — %d/%d (%d%%)", activeChain.name, d, t, pct), rightW, h)
		rightCard:SetPoint("TOPLEFT", leftCard, "TOPRIGHT", 8, 0)

		local routeBtn = UI:CreateButton(rightCard, "Route zum Start", 108, 20, function()
			PluribusCodex:RouteToLocation(activeChain.zone, activeChain.x, activeChain.y, activeChain.name)
		end)
		routeBtn:SetPoint("TOPRIGHT", rightCard, "TOPRIGHT", -8, -4)

		local trackBtn = UI:CreateButton(rightCard, "Im Tracker verfolgen", 136, 20, function()
			PluribusCodex:StartAttunementGuide(activeChain)
		end, true)
		trackBtn:SetPoint("RIGHT", routeBtn, "LEFT", -6, 0)

		local scroll = UI:CreateScrollFrame(rightCard, "PluribusCodexAttuneScroll", rightW - 16, h - 40)
		scroll:SetPoint("TOPLEFT", rightCard, "TOPLEFT", 8, -30)
		local sc = scroll.content
		local sy = -4
		for idx, st in ipairs(activeChain.steps or {}) do
			local done = self:IsStepComplete(st, activeChain, idx)
			local inLog = (not done and st.questID) and self:IsQuestInLog(st.questID, st.title) or false
			local row = UI:CreateListRow(sc, rightW - 42, 38, idx, function()
				PluribusCodex:StartAttunementGuide(activeChain, idx)
			end)
			row:SetPoint("TOPLEFT", sc, "TOPLEFT", 2, sy)
			local icon = done and "|cff4ade80[OK]|r " or (inLog and "|cff38bdf8[LOG]|r " or string.format("|cfffbbf24[%d]|r ", idx))
			local idTag = st.questID and (" |cff64748bQ#" .. st.questID .. "|r") or (st.itemID and (" |cff64748bItem#" .. st.itemID .. "|r") or "")
			local l1 = UI:CreateLabel(row, icon .. "|cffffffff" .. st.title .. "|r" .. idTag, 1, 1, 1, "GameFontHighlightSmall")
			l1:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -4)
			local l2 = UI:CreateLabel(row, (st.note or "") .. "  |cff64748b(Klick = Tracker & Route)|r", 0.72, 0.80, 0.90, "GameFontHighlightSmall")
			l2:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 8, 4)
			sy = sy - 42
		end
		sc:SetHeight(math.max(h - 50, math.abs(sy) + 12))

	elseif tab == "journal" or tab == "atlas" then
		local leftW = 216
		local rightW = math.max(430, w - leftW - 12)
		local leftScroll = UI:CreateScrollFrame(p, "PluribusCodexInstListScroll", leftW, h)
		leftScroll:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -2)
		local lsc = leftScroll.content
		local activeInst = self.INSTANCES[1]
		local ly = -4
		for _, inst in ipairs(self.INSTANCES) do
			if inst.id == self.selectedInstance then activeInst = inst end
			local b = UI:CreateButton(lsc, string.format("|cff38bdf8[%s]|r %s", inst.level:match("^(%d+)") or "D", inst.name:sub(1, 19)), leftW - 26, 24, function()
				PluribusCodex.selectedInstance = inst.id
				PluribusCodex:RefreshWindow()
			end)
			b:SetPoint("TOPLEFT", lsc, "TOPLEFT", 4, ly)
			if b.SetActiveState then b:SetActiveState(inst.id == self.selectedInstance) end
			ly = ly - 27
		end
		lsc:SetHeight(math.max(h - 10, math.abs(ly) + 12))

		local rightCard = UI:CreateSection(p, string.format("%s (Lv %s · %dP)", activeInst.name, activeInst.level, activeInst.players), rightW, h)
		rightCard:SetPoint("TOPLEFT", leftScroll, "TOPRIGHT", 8, 0)
		if rightCard.title then
			rightCard.title:SetWidth(math.max(140, rightW - 320))
			if rightCard.title.SetWordWrap then rightCard.title:SetWordWrap(false) end
		end

		-- Action buttons: Hin-Navigieren | Quests & Prequests | Loot-Tabelle
		local lootBtn = UI:CreateButton(rightCard, "Loot", 54, 20, function()
			if _G.PluribusHiveAtlasLoot and _G.PluribusHiveAtlasLoot.Toggle then
				_G.PluribusHiveAtlasLoot:Toggle()
			end
		end)
		lootBtn:SetPoint("TOPRIGHT", rightCard, "TOPRIGHT", -8, -4)

		local prepBtn = UI:CreateButton(rightCard, "Quests & Prequests", 132, 20, function()
			PluribusCodex:StartDungeonQuestPrepRoute(activeInst)
		end, true)
		prepBtn:SetPoint("RIGHT", lootBtn, "LEFT", -5, 0)

		local routeBtn = UI:CreateButton(rightCard, "Hin-Navigieren", 104, 20, function()
			PluribusCodex:RouteToLocation(activeInst.zone, activeInst.x, activeInst.y, activeInst.name)
		end)
		routeBtn:SetPoint("RIGHT", prepBtn, "LEFT", -5, 0)

		local rScroll = UI:CreateScrollFrame(rightCard, "PluribusCodexDetailScroll", rightW - 16, h - 40)
		rScroll:SetPoint("TOPLEFT", rightCard, "TOPLEFT", 8, -30)
		local rsc = rScroll.content
		local innerW = rightW - 42
		local ry = -4

		-- Real Blizzard Dungeon Map (with Multi-Floor Selector & Boss Pins)
		if tab == "atlas" then
			local mapH = 268
			local mapBox = CreateFrame("Frame", nil, rsc, BackdropTemplateMixin and "BackdropTemplate" or nil)
			mapBox:SetSize(innerW, mapH)
			mapBox:SetPoint("TOPLEFT", rsc, "TOPLEFT", 2, ry)
			UI:ApplyBackdrop(mapBox, 0.04, 0.07, 0.11, 0.98, 0.22, 0.34, 0.48, 0.92)
			self:RenderAtlasMapInto(mapBox, activeInst, innerW, mapH, function()
				PluribusCodex:RefreshWindow()
			end)
			ry = ry - (mapH + 8)
		end

		-- Entrance & Layout Summary Card
		local atlasCard = UI:CreateCard(rsc, innerW, 74)
		atlasCard:SetPoint("TOPLEFT", rsc, "TOPLEFT", 2, ry)
		local aHdr = UI:CreateLabel(atlasCard, string.format("|cff38bdf8Eingang:|r |cfffbbf24%s (%.1f, %.1f)|r · |cff4ade80Ersetzt Weltkarte automatisch im Dungeon!|r", activeInst.zone, activeInst.x, activeInst.y), 1, 1, 1, "GameFontHighlightSmall")
		aHdr:SetPoint("TOPLEFT", atlasCard, "TOPLEFT", 8, -6)
		aHdr:SetWidth(innerW - 16); aHdr:SetJustifyH("LEFT")
		local aBody = UI:CreateLabel(atlasCard, activeInst.layout or "", 0.84, 0.90, 0.96, "GameFontHighlightSmall")
		aBody:SetPoint("TOPLEFT", atlasCard, "TOPLEFT", 8, -24)
		aBody:SetWidth(innerW - 16); aBody:SetJustifyH("LEFT")
		ry = ry - 82

		-- Dungeon Quests & Prequests Preview Section
		local prepSteps = self:BuildDungeonPrepSteps(activeInst)
		local qSteps = {}
		for _, s in ipairs(prepSteps) do if s.kind ~= "ENTRANCE" then table.insert(qSteps, s) end end
		if #qSteps > 0 then
			local qH = 30 + (#qSteps * 20)
			local qCard = UI:CreateSection(rsc, string.format("Dungeon-Quests & Prequests (%d Schritte)", #qSteps), innerW, qH)
			qCard:SetPoint("TOPLEFT", rsc, "TOPLEFT", 2, ry)
			for idxQ, qs in ipairs(qSteps) do
				local tag = qs.done and "|cff4ade80[OK]|r " or (qs.kind == "PREQUEST" and "|cfff97316[PRE]|r " or "|cff38bdf8[Q]|r ")
				local ql = UI:CreateLabel(qCard, string.format("%s%s — |cff94a3b8%s (%s)|r", tag, qs.title, qs.npc or "-", qs.zone or "-"), 0.92, 0.94, 0.98, "GameFontHighlightSmall")
				ql:SetPoint("TOPLEFT", qCard, "TOPLEFT", 8, -24 - (idxQ - 1) * 20)
				ql:SetWidth(innerW - 16)
				if ql.SetWordWrap then ql:SetWordWrap(false) end
			end
			ry = ry - (qH + 8)
		end

		-- Boss Tactics by Role
		local roleFilter = (self.config and self.config.showRoleTips) or "ALL"
		for _, boss in ipairs(activeInst.bosses or {}) do
			local lines = {}
			if roleFilter == "ALL" or roleFilter == "TANK" then table.insert(lines, "|cfffbbf24[Tank]|r " .. tostring(boss.tank)) end
			if roleFilter == "ALL" or roleFilter == "HEALER" then table.insert(lines, "|cff4ade80[Heiler]|r " .. tostring(boss.heal)) end
			if roleFilter == "ALL" or roleFilter == "DPS" then table.insert(lines, "|cfff87171[DPS]|r " .. tostring(boss.dps)) end
			local cardH = 30 + (#lines * 24)
			local bCard = UI:CreateSection(rsc, string.format("[%d] %s", boss.num or 0, boss.name), innerW, cardH)
			bCard:SetPoint("TOPLEFT", rsc, "TOPLEFT", 2, ry)
			for idxL, lineTxt in ipairs(lines) do
				local lbl = UI:CreateLabel(bCard, lineTxt, 0.92, 0.94, 0.98, "GameFontHighlightSmall")
				lbl:SetPoint("TOPLEFT", bCard, "TOPLEFT", 10, -24 - (idxL - 1) * 24)
				lbl:SetWidth(innerW - 20); lbl:SetJustifyH("LEFT")
			end
			ry = ry - (cardH + 8)
		end
		rsc:SetHeight(math.max(h - 50, math.abs(ry) + 12))

	elseif tab == "guild" then
		local hdr = UI:CreateLabel(p, "|cff38bdf8Gilden-Einstimmungs-Matrix|r — Live über HiveMind synchronisiert (Schlüssel · Vorbereitung kommender Raids)", 1, 1, 1, "GameFontHighlightSmall")
		hdr:SetPoint("TOPLEFT", p, "TOPLEFT", 6, -4)
		local scroll = UI:CreateScrollFrame(p, "PluribusCodexGuildScroll", w, h - 30)
		scroll:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -26)
		local sc = scroll.content
		local sy = -4
		local names = {}
		for nm in pairs(self.guildAttunements) do table.insert(names, nm) end
		table.sort(names)
		if #names == 0 then
			self:BroadcastMyAttunements()
			for nm in pairs(self.guildAttunements) do table.insert(names, nm) end
		end
		for idx, nm in ipairs(names) do
			local e = self.guildAttunements[nm] or {}
			local row = UI:CreateListRow(sc, w - 26, 26, idx)
			row:SetPoint("TOPLEFT", sc, "TOPLEFT", 2, sy)
			local function fmt(v)
				v = tonumber(v) or 0
				return (v >= 100 and "|cff4ade80100%|r") or (v > 0 and ("|cfffbbf24" .. v .. "%|r")) or "|cff64748b0%|r"
			end
			local ony = math.max(e.onyxia_a or 0, e.onyxia_h or 0)
			local txt = string.format("|cffffffff%-16s|r  Schlüssel: %s  ·  MC: %s  ·  Onyxia: %s  ·  BWL: %s",
				nm:sub(1, 16), fmt(e.keys), fmt(e.mc), fmt(ony), fmt(e.bwl))
			local l = UI:CreateLabel(row, txt, 1, 1, 1, "GameFontHighlightSmall")
			l:SetPoint("LEFT", row, "LEFT", 8, 0)
			sy = sy - 28
		end
		sc:SetHeight(math.max(h - 40, math.abs(sy) + 12))
	end
end

function PluribusCodex:Initialize()
	if self.initialized then return end
	self.initialized = true
	self:LoadConfig()
	self:HookWorldMap()

	if _G.PluribusHive and _G.PluribusHive.RegisterHandler then
		_G.PluribusHive:RegisterHandler("ATTUNE", function(sender, body)
			PluribusCodex:HandleHiveAttuneMessage(sender, body)
		end)
	end

	local ev = CreateFrame("Frame")
	for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE", "BAG_UPDATE", "BAG_UPDATE_DELAYED", "PLAYER_EQUIPMENT_CHANGED", "BANKFRAME_OPENED", "PLAYERBANKSLOTS_CHANGED" }) do
		pcall(ev.RegisterEvent, ev, e)
	end
	ev:SetScript("OnEvent", function(_, event)
		if event == "PLAYER_ENTERING_WORLD" then
			PluribusCodex:InvalidateItemPresenceCache()
			PluribusCodex:HookWorldMap()
			PluribusCodex:UpdateWorldMapOverlay()
			if C_Timer and C_Timer.After then
				C_Timer.After(4, function() PluribusCodex:BroadcastMyAttunements() end)
			end
		elseif event == "ZONE_CHANGED_NEW_AREA" then
			PluribusCodex.manualWorldMapOverride = false
			PluribusCodex:UpdateWorldMapOverlay()
		elseif event == "BAG_UPDATE" or event == "BANKFRAME_OPENED" or event == "PLAYERBANKSLOTS_CHANGED" then
			PluribusCodex:InvalidateItemPresenceCache()
		elseif event == "BAG_UPDATE_DELAYED" or event == "PLAYER_EQUIPMENT_CHANGED" then
			PluribusCodex:InvalidateItemPresenceCache()
			if PluribusCodex.window and PluribusCodex.window:IsVisible() and PluribusCodex.activeTab == "attune" then
				PluribusCodex:RefreshWindow()
			end
			if PluribusCodex.prepState and PluribusCodex.prepState.mode == "attune" and PluribusCodex.prepFrame and PluribusCodex.prepFrame:IsShown() then
				PluribusCodex:RefreshPrepTracker(true)
			end
		elseif event == "QUEST_ACCEPTED" or event == "QUEST_TURNED_IN" or event == "QUEST_LOG_UPDATE" then
			if event == "QUEST_TURNED_IN" then
				PluribusCodex:BroadcastMyAttunements()
			end
			if PluribusCodex.window and PluribusCodex.window:IsVisible() and PluribusCodex.activeTab == "attune" then
				PluribusCodex:RefreshWindow()
			end
			if PluribusCodex.prepState and PluribusCodex.prepFrame and PluribusCodex.prepFrame:IsShown() then
				PluribusCodex:RefreshPrepTracker(true)
			end
		end
	end)
end

return PluribusCodex
