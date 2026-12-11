-- PluribusHive Terrain NavMesh, Complete Azeroth Road/Barrier Topology & Game-Internal Map Integration
-- Replaces straight-line navigation with true terrain-, road-, and obstacle-aware pathfinding:
--   1. Complete Classic 1.60.1 Road, Pass, Bridge, Tunnel & Barrier topology for ALL Azeroth zones & capitals
--   2. Game-internal API integration:
--        - C_Map.GetWorldPosFromMapPos (real 3D world-yard zone calibration per uiMapID)
--        - C_Map.GetMapLinksForMap & C_AreaPoiInfo.GetAreaPOIForMap (internal gates, caves, bridges, ferries)
--        - C_Map.SetUserWaypoint + C_SuperTrack (turn-by-turn native waypoint sync to current road/mesh leg)
--   3. Live Walkable Breadcrumb NavMesh Recorder + Guild HiveMind Mesh Sync (MESHEDGE over PLBHIVE)
--   4. Runtime Stuck / Wall-Bump Obstacle Detector with automatic local re-routing around blocked terrain

PluribusHiveTerrainMesh = {
	initialized = false,
	zoneDimsCache = {},       -- [canonZone] = { w = yards, h = yards, measured = bool }
	internalNodesCache = {},  -- [canonZone] = { { id, x, y, label, kind }... }
	polyNavIndexCache = {},   -- [canonZone] = { aabb = ..., adj = ..., polyCount = int, portalCount = int }
	sessionObstacles = {},    -- [canonZone] = { { x1, y1, x2, y2, label, expiresAt }... }
	lastCell = nil,           -- { zone, gx, gy, x, y, t, surface }
	stuckTracker = nil,       -- { x, y, t, lastLegKey, bumps }
	lastNativeSyncKey = nil,
	lastRerouteAt = 0,
}
_G.PluribusHiveTerrainMesh = PluribusHiveTerrainMesh

local MESH_CELL_SIZE = 0.8 -- 0.8% map cell resolution (~16-30 yards, 3.5x finer than legacy 1.5%!)
local MAX_MESH_CELLS_PER_ZONE = 420
local MAX_MESH_EDGES_PER_ZONE = 960
local MAX_GRID_IDX = math.floor(100 / MESH_CELL_SIZE) + 1

-- Accurate Classic Azeroth zone dimensions in world yards (width, height)
-- Automatically refined at runtime via C_Map.GetWorldPosFromMapPos whenever available!
PluribusHiveTerrainMesh.ZONE_WORLD_DIMS = {
	-- Eastern Kingdoms
	["Elwynn Forest"]       = { w = 3470, h = 2314 },
	["Stormwind City"]      = { w = 1344, h = 896  },
	["Westfall"]            = { w = 3500, h = 2333 },
	["Redridge Mountains"]  = { w = 2170, h = 1447 },
	["Duskwood"]            = { w = 2700, h = 1800 },
	["Stranglethorn Vale"]  = { w = 6381, h = 4254 },
	["Dun Morogh"]          = { w = 4925, h = 3283 },
	["Ironforge"]           = { w = 790,  h = 527  },
	["Loch Modan"]          = { w = 2758, h = 1839 },
	["Wetlands"]            = { w = 4135, h = 2756 },
	["Arathi Highlands"]    = { w = 3600, h = 2400 },
	["Hillsbrad Foothills"] = { w = 3200, h = 2133 },
	["Alterac Mountains"]   = { w = 2800, h = 1867 },
	["Silverpine Forest"]   = { w = 4200, h = 2800 },
	["Tirisfal Glades"]     = { w = 4518, h = 3012 },
	["Undercity"]           = { w = 959,  h = 640  },
	["Western Plaguelands"] = { w = 4300, h = 2867 },
	["Eastern Plaguelands"] = { w = 3870, h = 2580 },
	["The Hinterlands"]     = { w = 3850, h = 2567 },
	["Badlands"]            = { w = 2487, h = 1658 },
	["Searing Gorge"]       = { w = 2231, h = 1487 },
	["Burning Steppes"]     = { w = 2929, h = 1953 },
	["Swamp of Sorrows"]    = { w = 2294, h = 1529 },
	["Blasted Lands"]       = { w = 3350, h = 2233 },
	["Deadwind Pass"]       = { w = 2500, h = 1667 },
	-- Kalimdor
	["Durotar"]             = { w = 5287, h = 3525 },
	["Orgrimmar"]           = { w = 1402, h = 935  },
	["The Barrens"]         = { w = 10133, h = 6756 },
	["Mulgore"]             = { w = 5137, h = 3425 },
	["Thunder Bluff"]       = { w = 1043, h = 695  },
	["Teldrassil"]          = { w = 5091, h = 3394 },
	["Darnassus"]           = { w = 1058, h = 705  },
	["Darkshore"]           = { w = 6550, h = 4367 },
	["Ashenvale"]           = { w = 5766, h = 3844 },
	["Stonetalon Mountains"]= { w = 4883, h = 3256 },
	["Desolace"]            = { w = 4496, h = 2997 },
	["Thousand Needles"]    = { w = 4400, h = 2933 },
	["Dustwallow Marsh"]    = { w = 5250, h = 3500 },
	["Tanaris"]             = { w = 6900, h = 4600 },
	["Feralas"]             = { w = 6950, h = 4633 },
	["Un'Goro Crater"]      = { w = 3700, h = 2467 },
	["Silithus"]            = { w = 3483, h = 2322 },
	["Felwood"]             = { w = 5750, h = 3833 },
	["Winterspring"]        = { w = 7100, h = 4733 },
	["Azshara"]             = { w = 5070, h = 3380 },
	["Moonglade"]           = { w = 2308, h = 1539 },
}

-- Extra German/English aliases & continent bounds for zones not in the base table
local EXTRA_ALIASES = {
	["alteracgebirge"] = "Alterac Mountains",
	["gebirgspass der totenwinde"] = "Deadwind Pass",
	["mondlichtung"] = "Moonglade",
	["moonglade"] = "Moonglade",
	["alterac mountains"] = "Alterac Mountains",
	["deadwind pass"] = "Deadwind Pass",
}

local EXTRA_CONTINENT_BOUNDS = {
	["Alterac Mountains"] = { cont = 1, l = 45.0, t = 31.5, w = 8.5, h = 7.0 },
	["Deadwind Pass"]     = { cont = 1, l = 51.0, t = 76.5, w = 5.0, h = 6.5 },
	["Moonglade"]         = { cont = 2, l = 50.5, t = 18.0, w = 6.5, h = 6.0 },
}

-- ============================================================================
-- COMPLETE CLASSIC AZEROTH ROAD & BARRIER EXTENSIONS (ALL REMAINING 22+ ZONES!)
-- ============================================================================
local EXTRA_ZONE_ROADS = {
	["Ironforge"] = {
		nodes = {
			gate        = { x = 14.5, y = 84.5, label = "Eisenschmiede-Tor" },
			commons     = { x = 28.0, y = 72.0, label = "Das allgemeine Viertel" },
			ah          = { x = 25.0, y = 74.5, label = "Auktionshaus" },
			bank        = { x = 35.5, y = 60.5, label = "Bank von Eisenschmiede" },
			mystic      = { x = 27.0, y = 26.0, label = "Mystikerviertel" },
			forlorn     = { x = 50.0, y = 18.0, label = "Die düstere Höhle" },
			military    = { x = 67.0, y = 72.0, label = "Militärviertel" },
			tinker      = { x = 68.5, y = 46.5, label = "Tüftlerstadt (Tiefenbahn)" },
			hall_exp    = { x = 74.0, y = 24.0, label = "Halle der Forscher" },
			great_forge = { x = 50.0, y = 44.0, label = "Die Große Schmiede" },
			high_seat   = { x = 40.5, y = 55.5, label = "Der Hohe Sitz" },
		},
		edges = {
			{ "gate", "commons" }, { "commons", "ah" }, { "commons", "bank" },
			{ "bank", "mystic" }, { "mystic", "forlorn" }, { "forlorn", "hall_exp" },
			{ "hall_exp", "tinker" }, { "tinker", "military" }, { "military", "commons" },
			{ "bank", "high_seat" }, { "high_seat", "great_forge" },
			{ "great_forge", "tinker" }, { "great_forge", "mystic" }, { "great_forge", "military" },
		},
	},
	["Loch Modan"] = {
		nodes = {
			north_pass  = { x = 21.0, y = 16.0, label = "Nordpass (Dun Morogh)" },
			south_pass  = { x = 20.5, y = 66.0, label = "Südpass (Dun Morogh)" },
			valley_kings= { x = 24.0, y = 72.5, label = "Tal der Könige" },
			thelsamar   = { x = 34.5, y = 49.0, label = "Thelsamar" },
			algaz_pass  = { x = 24.5, y = 18.5, label = "Dun-Algaz-Tunnel (Sumpfland)" },
			dam_west    = { x = 44.0, y = 14.0, label = "Steinwerkdamm West" },
			dam_east    = { x = 55.5, y = 13.5, label = "Steinwerkdamm Ost" },
			farstrider  = { x = 68.0, y = 55.0, label = "Oststraße (Weltenwanderer)" },
			lodge       = { x = 82.0, y = 64.5, label = "Jagdhütte der Weltenwanderer" },
			south_road  = { x = 47.0, y = 74.0, label = "Südstraße Loch Modan" },
			badlands_p  = { x = 47.0, y = 89.0, label = "Ödland-Pass" },
		},
		edges = {
			{ "north_pass", "algaz_pass" }, { "north_pass", "thelsamar" },
			{ "south_pass", "valley_kings" }, { "valley_kings", "thelsamar" },
			{ "thelsamar", "dam_west" }, { "dam_west", "dam_east" },
			{ "dam_east", "farstrider" }, { "farstrider", "lodge" },
			{ "valley_kings", "south_road" }, { "south_road", "badlands_p" },
			{ "south_road", "farstrider" },
		},
	},
	["Tirisfal Glades"] = {
		nodes = {
			deathknell  = { x = 31.5, y = 65.5, label = "Todesend-Straße" },
			west_road   = { x = 41.5, y = 55.0, label = "Weststraße Tirisfal" },
			brill       = { x = 60.5, y = 52.0, label = "Brill Kreuzung" },
			uc_zep      = { x = 61.6, y = 58.8, label = "Zeppelinturm Unterstadt" },
			uc_gate     = { x = 61.8, y = 65.2, label = "Unterstadt-Tor" },
			silverpine_p= { x = 55.0, y = 78.5, label = "Silberwald-Straße" },
			east_road   = { x = 73.5, y = 56.5, label = "Oststraße Bollwerk" },
			bulwark     = { x = 83.5, y = 69.5, label = "Das Bollwerk (WPL)" },
			sm_road     = { x = 78.5, y = 42.5, label = "Scharlachrotes Kloster Straße" },
			sm_gate     = { x = 85.2, y = 32.5, label = "Scharlachrotes Kloster" },
		},
		edges = {
			{ "deathknell", "west_road" }, { "west_road", "brill" },
			{ "brill", "uc_zep" }, { "uc_zep", "uc_gate" },
			{ "uc_gate", "silverpine_p" }, { "brill", "east_road" },
			{ "east_road", "bulwark" }, { "east_road", "sm_road" },
			{ "sm_road", "sm_gate" },
		},
	},
	["Undercity"] = {
		nodes = {
			courtyard   = { x = 66.0, y = 11.0, label = "Eingangshof (Aufzüge)" },
			outer_n     = { x = 66.0, y = 26.0, label = "Äußerer Ring Nord" },
			trade_ring  = { x = 66.0, y = 44.0, label = "Handelsviertel (Zentrum)" },
			apothecarium= { x = 52.0, y = 72.0, label = "Das Apothekarium" },
			war_quarter = { x = 78.0, y = 74.0, label = "Kriegsviertel" },
			magic_q     = { x = 82.0, y = 26.0, label = "Magieviertel" },
			rogue_q     = { x = 84.0, y = 56.0, label = "Schurkenviertel" },
			sewer_exit  = { x = 44.0, y = 30.0, label = "Kanalisations-Ausgang" },
		},
		edges = {
			{ "courtyard", "outer_n" }, { "outer_n", "trade_ring" },
			{ "trade_ring", "apothecarium" }, { "trade_ring", "war_quarter" },
			{ "trade_ring", "magic_q" }, { "trade_ring", "rogue_q" },
			{ "outer_n", "sewer_exit" }, { "outer_n", "magic_q" },
			{ "apothecarium", "war_quarter" }, { "war_quarter", "rogue_q" },
		},
	},
	["Silverpine Forest"] = {
		nodes = {
			tirisfal_p  = { x = 57.0, y = 8.0,  label = "Tirisfal-Straße" },
			north_road  = { x = 53.0, y = 26.0, label = "Nordstraße Silberwald" },
			sepulcher_j = { x = 49.5, y = 41.5, label = "Grabmal-Abzweigung" },
			sepulcher   = { x = 45.6, y = 42.6, label = "Das Grabmal" },
			sfk_road    = { x = 45.5, y = 60.0, label = "Burg Schattenfang Straße" },
			pyrewood    = { x = 44.5, y = 71.0, label = "Lohenscheit" },
			ambermill   = { x = 57.0, y = 62.5, label = "Mühlenbern-Straße" },
			hillsbrad_p = { x = 66.5, y = 79.0, label = "Vorgebirge-Pass" },
		},
		edges = {
			{ "tirisfal_p", "north_road" }, { "north_road", "sepulcher_j" },
			{ "sepulcher_j", "sepulcher" }, { "sepulcher_j", "sfk_road" },
			{ "sfk_road", "pyrewood" }, { "sepulcher_j", "ambermill" },
			{ "ambermill", "hillsbrad_p" },
		},
	},
	["Alterac Mountains"] = {
		nodes = {
			south_pass  = { x = 58.0, y = 86.0, label = "Südpass (Tarrens Mühle)" },
			mid_road    = { x = 51.0, y = 62.0, label = "Hauptstraße Alterac" },
			dalaran_rd  = { x = 28.0, y = 76.0, label = "Dalaran-Straße" },
			ruins_j     = { x = 42.5, y = 46.0, label = "Ruinen von Alterac" },
			chillwind_p = { x = 79.0, y = 43.0, label = "Zugwind-Pass (WPL)" },
		},
		edges = {
			{ "south_pass", "mid_road" }, { "mid_road", "dalaran_rd" },
			{ "mid_road", "ruins_j" }, { "mid_road", "chillwind_p" },
		},
	},
	["The Hinterlands"] = {
		nodes = {
			hillsbrad_p = { x = 9.0,  y = 58.0, label = "Vorgebirge-Pass" },
			aerie_peak  = { x = 14.5, y = 45.5, label = "Nistgipfel" },
			mid_road    = { x = 35.0, y = 55.0, label = "Zentralstraße Hinterland" },
			quel_danil  = { x = 32.0, y = 46.5, label = "Quel'Danil-Straße" },
			seradane    = { x = 54.0, y = 48.0, label = "Oststraße Jintha'Alor" },
			jintha_base = { x = 62.0, y = 68.0, label = "Jintha'Alor Aufgang" },
			revantusk   = { x = 77.5, y = 79.5, label = "Dorf der Bruchhauer" },
		},
		edges = {
			{ "hillsbrad_p", "aerie_peak" }, { "hillsbrad_p", "mid_road" },
			{ "aerie_peak", "mid_road" }, { "mid_road", "quel_danil" },
			{ "mid_road", "seradane" }, { "seradane", "jintha_base" },
			{ "jintha_base", "revantusk" },
		},
	},
	["Burning Steppes"] = {
		nodes = {
			redridge_p  = { x = 77.0, y = 75.5, label = "Rotkamm-Pass" },
			morgan      = { x = 84.3, y = 68.3, label = "Morgans Wacht" },
			east_road   = { x = 68.0, y = 56.0, label = "Oststraße Brennende Steppe" },
			flame_crest = { x = 65.0, y = 24.5, label = "Flammenkamm" },
			mid_road    = { x = 47.0, y = 50.0, label = "Hauptstraße Schwarzfels" },
			brm_gate    = { x = 29.4, y = 38.2, label = "Schwarzfels-Eingang" },
		},
		edges = {
			{ "redridge_p", "morgan" }, { "morgan", "east_road" },
			{ "east_road", "flame_crest" }, { "east_road", "mid_road" },
			{ "mid_road", "brm_gate" }, { "flame_crest", "brm_gate" },
		},
	},
	["Swamp of Sorrows"] = {
		nodes = {
			deadwind_p  = { x = 6.0,  y = 56.0, label = "Pass der Totenwinde" },
			west_road   = { x = 25.0, y = 53.0, label = "Weststraße Sumpf" },
			stonard     = { x = 46.5, y = 54.5, label = "Steinard" },
			blasted_p   = { x = 34.0, y = 78.0, label = "Pass Verwüstete Lande" },
			east_road   = { x = 64.0, y = 55.0, label = "Oststraße Tempel" },
			st_bridge   = { x = 70.0, y = 53.5, label = "Versunkener Tempel Brücke" },
			coast_road  = { x = 85.0, y = 56.0, label = "Nebelschilfküste" },
		},
		edges = {
			{ "deadwind_p", "west_road" }, { "west_road", "stonard" },
			{ "west_road", "blasted_p" }, { "stonard", "east_road" },
			{ "east_road", "st_bridge" }, { "east_road", "coast_road" },
		},
	},
	["Blasted Lands"] = {
		nodes = {
			swamp_pass  = { x = 51.5, y = 11.0, label = "Sumpf-Pass" },
			north_road  = { x = 55.0, y = 21.5, label = "Nordstraße Verwüstete Lande" },
			nethergarde = { x = 65.5, y = 24.3, label = "Burg Nethergarde" },
			mid_road    = { x = 54.0, y = 38.5, label = "Hauptstraße Dunkles Portal" },
			dark_portal = { x = 58.5, y = 56.0, label = "Das Dunkle Portal" },
			tainted_scar= { x = 35.0, y = 46.0, label = "Faulende Narbe Pfad" },
		},
		edges = {
			{ "swamp_pass", "north_road" }, { "north_road", "nethergarde" },
			{ "north_road", "mid_road" }, { "mid_road", "dark_portal" },
			{ "mid_road", "tainted_scar" },
		},
	},
	["Deadwind Pass"] = {
		nodes = {
			dusk_pass   = { x = 14.0, y = 52.0, label = "Dämmerwald-Pass" },
			mid_road    = { x = 44.0, y = 58.0, label = "Passstraße Totenwinde" },
			karazhan_j  = { x = 47.0, y = 72.0, label = "Turm-Zufahrt (Totenwinde)" },
			swamp_pass  = { x = 75.0, y = 56.0, label = "Sumpf-des-Elends-Pass" },
		},
		edges = {
			{ "dusk_pass", "mid_road" }, { "mid_road", "karazhan_j" },
			{ "mid_road", "swamp_pass" },
		},
	},
	["Mulgore"] = {
		nodes = {
			narache     = { x = 45.0, y = 78.0, label = "Camp Narache Straße" },
			bloodhoof   = { x = 47.5, y = 60.0, label = "Dorf der Bluthufe" },
			tb_south    = { x = 41.5, y = 36.5, label = "Donnerfels-Aufzug Süd" },
			tb_east     = { x = 47.0, y = 49.8, label = "Donnerfels-Straße" },
			barrens_gate= { x = 68.5, y = 60.0, label = "Brachland-Tor" },
		},
		edges = {
			{ "narache", "bloodhoof" }, { "bloodhoof", "tb_east" },
			{ "tb_east", "tb_south" }, { "bloodhoof", "barrens_gate" },
		},
	},
	["Thunder Bluff"] = {
		nodes = {
			lift_s      = { x = 35.0, y = 64.0, label = "Südaufzug" },
			lift_n      = { x = 51.0, y = 26.0, label = "Nordaufzug" },
			center      = { x = 46.0, y = 52.0, label = "Zentrale Anhöhe" },
			elder_rise  = { x = 72.0, y = 28.0, label = "Anhöhe der Ältesten" },
			spirit_rise = { x = 25.0, y = 24.0, label = "Anhöhe der Geister" },
			hunter_rise = { x = 58.0, y = 80.0, label = "Anhöhe der Jäger" },
		},
		edges = {
			{ "lift_s", "center" }, { "lift_n", "center" },
			{ "center", "elder_rise" }, { "center", "spirit_rise" },
			{ "center", "hunter_rise" },
		},
	},
	["Teldrassil"] = {
		nodes = {
			shadowglen  = { x = 59.0, y = 42.0, label = "Laubschattental Straße" },
			dolanaar    = { x = 55.5, y = 59.5, label = "Dolanaar" },
			west_road   = { x = 43.0, y = 56.0, label = "Weststraße Darnassus" },
			darn_gate   = { x = 36.5, y = 52.0, label = "Darnassus-Tor" },
			rutheran    = { x = 58.4, y = 94.0, label = "Rut'theran Hafen" },
		},
		edges = {
			{ "shadowglen", "dolanaar" }, { "dolanaar", "west_road" },
			{ "west_road", "darn_gate" }, { "darn_gate", "rutheran" },
		},
	},
	["Darnassus"] = {
		nodes = {
			gate        = { x = 30.0, y = 41.0, label = "Portal Rut'theran" },
			temple      = { x = 38.0, y = 80.0, label = "Tempel des Mondes" },
			warrior     = { x = 57.0, y = 42.0, label = "Terrasse der Krieger" },
			tradesmen   = { x = 60.0, y = 66.0, label = "Terrasse der Händler" },
			craftsmen   = { x = 60.0, y = 22.0, label = "Terrasse der Handwerker" },
			cenarion    = { x = 37.0, y = 22.0, label = "Enklave des Cenarius" },
		},
		edges = {
			{ "gate", "warrior" }, { "warrior", "tradesmen" },
			{ "tradesmen", "temple" }, { "warrior", "craftsmen" },
			{ "craftsmen", "cenarion" }, { "cenarion", "gate" },
		},
	},
	["Darkshore"] = {
		nodes = {
			north_road  = { x = 52.0, y = 24.0, label = "Nordstraße Dunkelküste" },
			auberdine   = { x = 37.0, y = 44.0, label = "Auberdine" },
			aub_dock    = { x = 33.2, y = 40.2, label = "Auberdine Pier" },
			mid_road    = { x = 41.0, y = 60.0, label = "Hauptstraße Dunkelküste" },
			south_road  = { x = 43.0, y = 78.0, label = "Südstraße Eschental" },
			ashen_pass  = { x = 43.5, y = 94.0, label = "Eschental-Pass" },
		},
		edges = {
			{ "north_road", "auberdine" }, { "auberdine", "aub_dock" },
			{ "auberdine", "mid_road" }, { "mid_road", "south_road" },
			{ "south_road", "ashen_pass" },
		},
	},
	["Stonetalon Mountains"] = {
		nodes = {
			barrens_p   = { x = 80.0, y = 88.0, label = "Brachland-Pass" },
			webwinder   = { x = 60.0, y = 68.0, label = "Weberpass Straße" },
			sun_rock    = { x = 46.5, y = 59.5, label = "Sonnenfels" },
			winds_road  = { x = 53.0, y = 46.0, label = "Steinkrallen-Hauptstraße" },
			peak        = { x = 36.5, y = 14.0, label = "Steinkrallengipfel" },
			charred_val = { x = 34.0, y = 68.0, label = "Verbranntes Tal (Desolace-Pass)" },
		},
		edges = {
			{ "barrens_p", "webwinder" }, { "webwinder", "sun_rock" },
			{ "webwinder", "winds_road" }, { "sun_rock", "winds_road" },
			{ "winds_road", "peak" }, { "sun_rock", "charred_val" },
		},
	},
	["Dustwallow Marsh"] = {
		nodes = {
			barrens_p   = { x = 29.0, y = 47.0, label = "Brachland-Pass" },
			brackenwall = { x = 36.0, y = 31.5, label = "Brackenwall" },
			mid_road    = { x = 46.0, y = 48.0, label = "Sumpfstraße Theramore" },
			sentry_pt   = { x = 55.5, y = 51.0, label = "Wachposten-Brücke" },
			theramore   = { x = 66.5, y = 51.5, label = "Insel Theramore" },
			ther_dock   = { x = 71.2, y = 56.4, label = "Theramore Hafen" },
			onyxia_rd   = { x = 52.0, y = 66.0, label = "Onyxias Hort Pfad" },
			onyxia      = { x = 52.2, y = 76.1, label = "Onyxias Hort" },
		},
		edges = {
			{ "barrens_p", "brackenwall" }, { "barrens_p", "mid_road" },
			{ "brackenwall", "mid_road" }, { "mid_road", "sentry_pt" },
			{ "sentry_pt", "theramore" }, { "theramore", "ther_dock" },
			{ "mid_road", "onyxia_rd" }, { "onyxia_rd", "onyxia" },
		},
	},
	["Silithus"] = {
		nodes = {
			ungoro_pass = { x = 80.0, y = 18.0, label = "Un'Goro-Pass" },
			north_road  = { x = 64.0, y = 26.0, label = "Nordstraße Silithus" },
			cenarion    = { x = 50.6, y = 34.5, label = "Burg Cenarius" },
			mid_road    = { x = 46.0, y = 54.0, label = "Südstraße Ahn'Qiraj" },
			aq_approach = { x = 35.0, y = 76.0, label = "Skarabäuswall Straße" },
			aq_gates    = { x = 28.6, y = 92.4, label = "Tore von Ahn'Qiraj" },
		},
		edges = {
			{ "ungoro_pass", "north_road" }, { "north_road", "cenarion" },
			{ "cenarion", "mid_road" }, { "mid_road", "aq_approach" },
			{ "aq_approach", "aq_gates" },
		},
	},
	["Winterspring"] = {
		nodes = {
			timbermaw   = { x = 28.0, y = 35.5, label = "Holzschlundfeste Ausgang" },
			west_road   = { x = 44.0, y = 36.5, label = "Weststraße Winterquell" },
			everlook    = { x = 61.5, y = 37.5, label = "Ewige Warte" },
			south_road  = { x = 58.0, y = 58.0, label = "Südstraße Frostsäbler" },
			darkwhisper = { x = 59.0, y = 78.0, label = "Dunkelflüsterschlucht" },
			north_road  = { x = 52.0, y = 22.0, label = "Nordpfad Frostsäblerfelsen" },
		},
		edges = {
			{ "timbermaw", "west_road" }, { "west_road", "everlook" },
			{ "west_road", "north_road" }, { "everlook", "south_road" },
			{ "south_road", "darkwhisper" },
		},
	},
	["Azshara"] = {
		nodes = {
			ashen_pass  = { x = 11.9, y = 77.6, label = "Eschental-Pass (Talrendis)" },
			valormok    = { x = 22.0, y = 52.0, label = "Valormok Straße" },
			mid_road    = { x = 34.0, y = 52.0, label = "Zentralstraße Azshara" },
			ruins_n     = { x = 42.0, y = 34.0, label = "Nordstraße Eldarath" },
			south_coast = { x = 48.0, y = 72.0, label = "Südstraße Küste" },
			azuregos    = { x = 56.1, y = 80.5, label = "Südküste Azshara" },
		},
		edges = {
			{ "ashen_pass", "valormok" }, { "valormok", "mid_road" },
			{ "mid_road", "ruins_n" }, { "mid_road", "south_coast" },
			{ "south_coast", "azuregos" },
		},
	},
	["Moonglade"] = {
		nodes = {
			timbermaw   = { x = 36.0, y = 72.0, label = "Holzschlundfeste Tunnel" },
			nighthaven  = { x = 54.0, y = 40.0, label = "Nachthafen" },
			lake_west   = { x = 42.0, y = 52.0, label = "Westufer Elune'ara" },
		},
		edges = {
			{ "timbermaw", "lake_west" }, { "lake_west", "nighthaven" },
		},
	},
}

local EXTRA_ZONE_BARRIERS = {
	["Ironforge"] = {
		-- Central lava pit around The Great Forge (forces routing around ring bridges!)
		{ 43.0, 38.0, 57.0, 38.0, "Lavagraben Nord" },
		{ 43.0, 50.0, 57.0, 50.0, "Lavagraben Süd" },
		{ 43.0, 38.0, 43.0, 50.0, "Lavagraben West" },
		{ 57.0, 38.0, 57.0, 50.0, "Lavagraben Ost" },
	},
	["Loch Modan"] = {
		-- The Loch central lake (forces routing around west/east shores or over Stonewrought Dam!)
		{ 47.0, 22.0, 58.0, 62.0, "Der Loch (See)" },
		{ 58.0, 22.0, 47.0, 62.0, "Der Loch (Ostbecken)" },
	},
	["Westfall"] = {
		-- Steep eastern ridge separating Moonbrook and Duskwood road
		{ 52.0, 56.0, 58.0, 74.0, "Westfall-Felskante" },
	},
	["Duskwood"] = {
		-- Twilight Grove mountain crater ring
		{ 44.0, 32.0, 52.0, 41.0, "Dämmerhain-Kraterwand" },
	},
	["Wetlands"] = {
		-- Southern mountain spine blocking direct Dun Modr / Dun Algaz line
		{ 22.0, 66.0, 46.0, 66.0, "Südmassiv Sumpfland" },
		{ 30.0, 24.0, 44.0, 42.0, "Nordklippe Sumpfland" },
	},
	["Arathi Highlands"] = {
		-- Thoradin's Wall (only open at gate 21.0, 30.0) & Stromgarde walls
		{ 21.0, 12.0, 21.0, 26.0, "Thoradinswall Nord" },
		{ 21.0, 34.0, 21.0, 60.0, "Thoradinswall Süd" },
		{ 23.0, 54.0, 30.0, 66.0, "Stromgarde-Mauern" },
	},
	["Hillsbrad Foothills"] = {
		-- Northern Alterac mountain wall & Southshore bay
		{ 24.0, 28.0, 52.0, 28.0, "Alterac-Steilwand" },
	},
	["Tirisfal Glades"] = {
		-- Brightwater Lake & Undercity ruins outer wall (open at main gate 61.8, 65.2)
		{ 65.0, 42.0, 74.0, 52.0, "Glanzwassersee" },
		{ 55.0, 65.0, 59.5, 65.0, "Ruinenmauer Lordaeron West" },
		{ 64.5, 65.0, 70.0, 65.0, "Ruinenmauer Lordaeron Ost" },
	},
	["Undercity"] = {
		-- Inner green slime canal (forces using ring bridges!)
		{ 58.0, 34.0, 74.0, 34.0, "Schleimkanal Nord" },
		{ 58.0, 54.0, 74.0, 54.0, "Schleimkanal Süd" },
	},
	["Silverpine Forest"] = {
		-- Lordamere Lake (east) & Shadowfang mountain wall
		{ 58.0, 22.0, 72.0, 52.0, "Lordameresee" },
	},
	["Western Plaguelands"] = {
		-- Darrowmere Lake (only passable via Caer Darrow bridge 65.5, 73.5!)
		{ 64.0, 62.0, 74.0, 70.0, "Darromersee Nord" },
		{ 64.0, 77.0, 74.0, 86.0, "Darromersee Süd" },
	},
	["Eastern Plaguelands"] = {
		-- Plaguewood & mountain divide around Stratholme
		{ 22.0, 24.0, 29.0, 36.0, "Pestwald-Felsgrat West" },
		{ 37.0, 20.0, 46.0, 34.0, "Pestwald-Felsgrat Ost" },
	},
	["The Hinterlands"] = {
		-- Central mountain ridge separating Aerie Peak & Jintha'Alor
		{ 40.0, 36.0, 54.0, 44.0, "Hinterland-Gebirgsgrat" },
	},
	["Burning Steppes"] = {
		-- Blackrock lava chasm & northern cliffs
		{ 42.0, 30.0, 58.0, 42.0, "Lavaspalte Brennende Steppe" },
	},
	["Swamp of Sorrows"] = {
		-- Pool of Tears deep swamp around Sunken Temple (use bridge at 70.0, 53.5!)
		{ 64.0, 44.0, 76.0, 48.0, "Tränenteich Nord" },
		{ 64.0, 58.0, 76.0, 62.0, "Tränenteich Süd" },
	},
	["Blasted Lands"] = {
		-- Tainted Scar chasm cliffs
		{ 40.0, 34.0, 48.0, 56.0, "Faulende Narbe Klippe" },
	},
	["Durotar"] = {
		-- Thunder Ridge / Southfury canyon cliffs
		{ 42.0, 20.0, 48.0, 34.0, "Donnergrat Klippe" },
		{ 39.0, 46.0, 46.0, 66.0, "Klingenhügel-Felsgrat" },
	},
	["The Barrens"] = {
		-- Stonetalon mountain wall & Wailing Caverns ridge
		{ 36.0, 34.0, 42.0, 52.0, "West-Steilwand Brachland" },
		{ 54.0, 50.0, 62.0, 64.0, "Ostgrat Brachland" },
	},
	["Mulgore"] = {
		-- Thunder Bluff plateau cliffs (only accessible via South/North lifts!)
		{ 35.0, 24.0, 48.0, 32.0, "Donnerfels-Steilwand" },
	},
	["Thunder Bluff"] = {
		-- Chasms between mesas (forces crossing wooden bridges via Center!)
		{ 36.0, 34.0, 42.0, 44.0, "Schlucht Geisteranhöhe" },
		{ 54.0, 34.0, 64.0, 44.0, "Schlucht Ältestenanhöhe" },
	},
	["Teldrassil"] = {
		-- Lake Al'Ameth & Darnassus cliffs
		{ 50.0, 66.0, 62.0, 76.0, "See von Al'Ameth" },
	},
	["Darkshore"] = {
		-- Eastern mountain wall
		{ 52.0, 42.0, 56.0, 78.0, "Ostgebirge Dunkelküste" },
	},
	["Ashenvale"] = {
		-- Central mountain ridge separating Astranaar & Felwood pass
		{ 42.0, 30.0, 52.0, 46.0, "Eschental-Felsgrat" },
	},
	["Stonetalon Mountains"] = {
		-- Deep mountain canyon walls
		{ 40.0, 34.0, 50.0, 54.0, "Steinkrallen-Canyonwand" },
	},
	["Desolace"] = {
		-- Maraudon canyon cliffs & Mannoroc ridge
		{ 42.0, 62.0, 56.0, 78.0, "Desolace-Felswand" },
	},
	["Dustwallow Marsh"] = {
		-- Theramore sea strait (forces crossing Sentry Point Bridge at 55.5, 51.0!)
		{ 58.0, 34.0, 62.0, 48.0, "Theramore-Meeresenge Nord" },
		{ 58.0, 55.0, 62.0, 70.0, "Theramore-Meeresenge Süd" },
	},
	["Felwood"] = {
		-- Toxic crater & eastern mountain wall
		{ 48.0, 34.0, 56.0, 50.0, "Teufelswald-Klippe" },
	},
	["Winterspring"] = {
		-- Ice Thistle mountain ridge
		{ 46.0, 44.0, 54.0, 66.0, "Eisdistel-Kamm" },
	},
	["Azshara"] = {
		-- High coastal cliffs separating plateau from Bay of Storms
		{ 44.0, 42.0, 62.0, 54.0, "Azshara-Steilküste" },
	},
	["Silithus"] = {
		-- Hive'Regal & Hive'Zora rock walls
		{ 54.0, 58.0, 68.0, 72.0, "Bau'Regal Felswand" },
	},
}

-- ============================================================================
-- MICRO-TOPOLOGY OVERLAY: ELEVATORS, CAVES, TUNNELS, CITY INTERIORS & PASSES
-- Merged into ALL existing zones (both HivePathfinder.ZONE_ROADS & EXTRA_ZONE_ROADS)
-- ============================================================================
local MICRO_TOPOLOGY_ADDITIONS = {
	["Stormwind City"] = {
		nodes = {
			bank_sw      = { x = 57.2, y = 72.5, label = "Bank von Sturmwind", indoor = true },
			tram_entry   = { x = 66.8, y = 34.4, label = "Tiefenbahn-Eingang (Sturmwind)", indoor = true },
			mage_tower   = { x = 49.0, y = 87.0, label = "Magierturm / Portalrampe", indoor = true },
			stockade     = { x = 42.5, y = 65.5, label = "Das Verlies (Eingang)", indoor = true },
			sw_flight    = { x = 66.3, y = 62.1, label = "Greifenmeister Sturmwind" },
			park_bridge  = { x = 38.5, y = 60.5, label = "Parkbrücke Sturmwind" },
			si7_hall     = { x = 75.5, y = 60.0, label = "SI:7 Halle (Altstadt)", indoor = true },
		},
		edges = {
			{ "trade", "bank_sw" }, { "bank_sw", "valley" }, { "trade", "sw_flight" },
			{ "sw_flight", "old_town" }, { "old_town", "si7_hall" },
			{ "dwarven", "tram_entry" }, { "mage_q", "mage_tower" },
			{ "mage_q", "park_bridge" }, { "canal_n", "stockade" }, { "stockade", "park_bridge" },
		},
		barriers = {
			{ 53.0, 64.0, 56.0, 69.0, "Bank- & AH-Gebäudeblock" },
		},
	},
	["Ironforge"] = {
		nodes = {
			tram_if      = { x = 76.5, y = 51.2, label = "Tiefenbahn-Eingang (Eisenschmiede)", indoor = true },
			if_flight    = { x = 55.6, y = 47.8, label = "Greifenmeister Eisenschmiede" },
			hall_arms    = { x = 70.5, y = 84.0, label = "Halle der Waffen", indoor = true },
			hall_myst    = { x = 26.0, y = 8.5,  label = "Halle der Mysterien", indoor = true },
			forge_br_w   = { x = 42.5, y = 50.0, label = "Schmiedebrücke West" },
			forge_br_e   = { x = 58.0, y = 48.0, label = "Schmiedebrücke Ost" },
			forge_br_n   = { x = 49.5, y = 33.5, label = "Schmiedebrücke Nord" },
			forge_br_s   = { x = 49.5, y = 59.0, label = "Schmiedebrücke Süd" },
		},
		edges = {
			{ "tinker", "tram_if" }, { "great_forge", "if_flight" },
			{ "military", "hall_arms" }, { "mystic", "hall_myst" },
			{ "bank", "forge_br_w" }, { "forge_br_w", "great_forge" },
			{ "tinker", "forge_br_e" }, { "forge_br_e", "great_forge" },
			{ "forlorn", "forge_br_n" }, { "forge_br_n", "great_forge" },
			{ "commons", "forge_br_s" }, { "forge_br_s", "great_forge" },
		},
		barriers = {
			-- Central molten lava trench around The Great Forge (forces crossing the 4 bridges!)
			{ 43.0, 36.0, 48.0, 36.0, "Lavagraben Eisenschmiede NW" },
			{ 52.0, 36.0, 57.0, 36.0, "Lavagraben Eisenschmiede NO" },
			{ 43.0, 56.0, 48.0, 56.0, "Lavagraben Eisenschmiede SW" },
			{ 52.0, 56.0, 57.0, 56.0, "Lavagraben Eisenschmiede SO" },
		},
	},
	["Undercity"] = {
		nodes = {
			lift_north   = { x = 66.0, y = 44.0, label = "Aufzug Unterstadt (Nord)", indoor = true },
			lift_west    = { x = 51.0, y = 44.0, label = "Aufzug Unterstadt (West)", indoor = true },
			lift_south   = { x = 55.5, y = 59.0, label = "Aufzug Unterstadt (Süd)", indoor = true },
			courtyard    = { x = 66.0, y = 10.5, label = "Innenhof Ruinen von Lordaeron" },
			ruins_gate   = { x = 66.0, y = 2.5,  label = "Haupttor Lordaeron" },
			sewer_tunnel = { x = 27.0, y = 56.0, label = "Abwasserkanal-Hintereingang", indoor = true },
			uc_flight    = { x = 63.3, y = 48.5, label = "Fledermausführer Unterstadt", indoor = true },
			royal_q      = { x = 58.0, y = 91.0, label = "Königliches Viertel (Sylvanas)", indoor = true },
			canal_br_n   = { x = 66.0, y = 32.0, label = "Kanalbrücke Nord" },
			canal_br_s   = { x = 66.0, y = 56.5, label = "Kanalbrücke Süd" },
			canal_br_w   = { x = 53.5, y = 44.0, label = "Kanalbrücke West" },
			canal_br_e   = { x = 78.5, y = 44.0, label = "Kanalbrücke Ost" },
		},
		edges = {
			{ "ruins_gate", "courtyard" }, { "courtyard", "lift_north" },
			{ "lift_north", "uc_flight" }, { "lift_west", "uc_flight" }, { "lift_south", "uc_flight" },
			{ "uc_flight", "canal_br_n" }, { "uc_flight", "canal_br_s" },
			{ "uc_flight", "canal_br_w" }, { "uc_flight", "canal_br_e" },
			{ "canal_br_s", "royal_q" }, { "canal_br_w", "sewer_tunnel" },
		},
		barriers = {
			{ 56.0, 36.0, 56.0, 42.0, "Schleimkanal West-Nord" },
			{ 56.0, 46.0, 56.0, 52.0, "Schleimkanal West-Süd" },
			{ 76.0, 36.0, 76.0, 42.0, "Schleimkanal Ost-Nord" },
			{ 76.0, 46.0, 76.0, 52.0, "Schleimkanal Ost-Süd" },
		},
	},
	["Thunder Bluff"] = {
		nodes = {
			lift_west    = { x = 31.0, y = 66.0, label = "West-Aufzug Donnerfels" },
			lift_east    = { x = 47.5, y = 68.0, label = "Ost-Aufzug Donnerfels" },
			lower_rise   = { x = 43.0, y = 58.0, label = "Untere Anhöhe" },
			middle_rise  = { x = 46.0, y = 52.0, label = "Mittlere Anhöhe (Rampe)" },
			high_rise    = { x = 58.0, y = 51.0, label = "Hohe Anhöhe (Cairne)" },
			tb_flight    = { x = 47.0, y = 49.8, label = "Windreitermeister (Turm)" },
			spirit_br    = { x = 32.0, y = 34.0, label = "Brücke zur Geisteranhöhe" },
			spirit_rise  = { x = 25.0, y = 24.0, label = "Anhöh. der Geister" },
			elder_br     = { x = 61.5, y = 36.0, label = "Brücke zur Ältestenanhöhe" },
			elder_rise   = { x = 73.0, y = 28.0, label = "Anhöhe der Ältesten" },
			hunter_br    = { x = 52.5, y = 68.5, label = "Brücke zur Jägeranhöhe" },
			hunter_rise  = { x = 58.5, y = 80.5, label = "Anhöhe der Jäger" },
		},
		edges = {
			{ "lift_west", "lower_rise" }, { "lift_east", "lower_rise" },
			{ "lower_rise", "middle_rise" }, { "middle_rise", "tb_flight" },
			{ "middle_rise", "high_rise" }, { "lower_rise", "spirit_br" },
			{ "spirit_br", "spirit_rise" }, { "high_rise", "elder_br" },
			{ "elder_br", "elder_rise" }, { "lower_rise", "hunter_br" },
			{ "hunter_br", "hunter_rise" },
		},
		barriers = {
			{ 44.0, 74.0, 51.0, 82.0, "Schlucht Jägeranhöhe West" },
			{ 63.0, 62.0, 74.0, 74.0, "Schlucht Jägeranhöhe Ost" },
		},
	},
	["Orgrimmar"] = {
		nodes = {
			og_ah        = { x = 54.0, y = 73.5, label = "Auktionshaus Orgrimmar", indoor = true },
			og_bank      = { x = 49.5, y = 69.0, label = "Bank von Orgrimmar", indoor = true },
			og_flight    = { x = 45.2, y = 63.8, label = "Windreiterturm Orgrimmar" },
			drag_tunnel  = { x = 56.0, y = 46.0, label = "Die Gasse (Tunnel)", indoor = true },
			cleft_ramp   = { x = 48.0, y = 46.0, label = "Kluft der Schatten (Eingang)", indoor = true },
			rfc_portal   = { x = 52.5, y = 49.0, label = "Flammenschlund (RFC Eingang)", indoor = true },
			spirits_br   = { x = 38.5, y = 72.0, label = "Tal der Geister Brücke" },
			west_gate    = { x = 16.5, y = 63.0, label = "Westtor Orgrimmar (Eschental)" },
		},
		edges = {
			{ "og_ah", "og_bank" }, { "og_bank", "og_flight" },
			{ "og_bank", "drag_tunnel" }, { "drag_tunnel", "cleft_ramp" },
			{ "cleft_ramp", "rfc_portal" }, { "og_flight", "spirits_br" },
			{ "spirits_br", "west_gate" },
		},
		barriers = {
			{ 32.0, 52.0, 42.0, 60.0, "Orgrimmar West-Canyon" },
		},
	},
	["Darnassus"] = {
		nodes = {
			pink_portal  = { x = 30.5, y = 41.5, label = "Portal nach Rut'theran", indoor = true },
			temple_br    = { x = 38.0, y = 76.0, label = "Brücke Tempel des Mondes" },
			temple_moon  = { x = 38.0, y = 84.0, label = "Tempel des Mondes", indoor = true },
			cenarion     = { x = 35.0, y = 14.0, label = "Enklave des Cenarius" },
			craftsmen    = { x = 60.0, y = 24.0, label = "Terrasse der Handwerker" },
			tradesmen    = { x = 62.0, y = 66.0, label = "Terrasse der Händler" },
			warriors     = { x = 58.0, y = 42.0, label = "Terrasse der Krieger" },
		},
		edges = {
			{ "pink_portal", "warriors" }, { "warriors", "craftsmen" },
			{ "warriors", "tradesmen" }, { "warriors", "cenarion" },
			{ "warriors", "temple_br" }, { "temple_br", "temple_moon" },
		},
		barriers = {
			{ 43.0, 68.0, 52.0, 74.0, "Tempelgraben Ost" },
		},
	},
	["Burning Steppes"] = {
		nodes = {
			brm_south    = { x = 29.2, y = 38.2, label = "Schwarzfels Südeingang (Rampe)" },
			brm_chain    = { x = 26.8, y = 36.2, label = "Schwarzfels Kette / Innenring", indoor = true },
			brm_brd      = { x = 25.6, y = 37.6, label = "Schwarzfelstiefen (BRD Tunnel)", indoor = true },
			brm_mc       = { x = 27.0, y = 36.8, label = "Lothos / Geschmolzener Kern", indoor = true },
			brm_ubrs     = { x = 28.0, y = 35.2, label = "Schwarzfelsspitze (LBRS/UBRS Balkon)", indoor = true },
			brm_bwl      = { x = 28.6, y = 35.8, label = "Pechschwingenhort (BWL Kugel)", indoor = true },
			brm_north    = { x = 29.0, y = 33.5, label = "Schwarzfels Nordausgang (Sengende Schlucht)", indoor = true },
			dreadmaul    = { x = 79.0, y = 44.0, label = "Schreckensfels-Pass" },
		},
		edges = {
			{ "brm_south", "brm_chain" }, { "brm_chain", "brm_brd" },
			{ "brm_chain", "brm_mc" }, { "brm_chain", "brm_ubrs" },
			{ "brm_ubrs", "brm_bwl" }, { "brm_chain", "brm_north" },
		},
		barriers = {
			{ 20.0, 38.0, 27.5, 42.0, "Schwarzfels Südmassiv West" },
			{ 31.0, 38.0, 38.0, 42.0, "Schwarzfels Südmassiv Ost" },
		},
	},
	["Thousand Needles"] = {
		nodes = {
			great_lift_t = { x = 32.2, y = 22.0, label = "Der Große Aufzug (Oben / Brachland)" },
			great_lift_b = { x = 32.2, y = 25.0, label = "Der Große Aufzug (Talboden)" },
			freewind_lft = { x = 47.0, y = 50.8, label = "Freiwindposten Aufzug" },
			shimmer_gate = { x = 72.0, y = 73.0, label = "Schimmernde Ebene Einfahrt" },
			tanaris_pass = { x = 76.0, y = 95.0, label = "Pass nach Tanaris" },
		},
		edges = {
			{ "great_lift_t", "great_lift_b" }, { "great_lift_b", "freewind_lft" },
			{ "freewind_lft", "shimmer_gate" }, { "shimmer_gate", "tanaris_pass" },
		},
	},
	["Dun Morogh"] = {
		nodes = {
			coldridge_tn = { x = 34.0, y = 71.0, label = "Eisklammtal-Tunnel", indoor = true },
			gnomeregan   = { x = 24.5, y = 39.5, label = "Gnomeregan Haupteingang", indoor = true },
			north_gate   = { x = 84.0, y = 51.0, label = "Nordtor-Pass (Tunnel nach Loch Modan)", indoor = true },
			south_gate   = { x = 85.0, y = 53.0, label = "Südtor-Pass (Tunnel nach Loch Modan)", indoor = true },
			if_ramp      = { x = 53.5, y = 35.5, label = "Eisenschmiede-Rampe" },
		},
		edges = {
			{ "coldridge_tn", "gnomeregan" }, { "if_ramp", "north_gate" },
			{ "north_gate", "south_gate" },
		},
	},
	["Loch Modan"] = {
		nodes = {
			dun_algaz_s  = { x = 25.0, y = 18.0, label = "Dun Algaz Tunnel Süd (Sumpfland)", indoor = true },
			stonewrought = { x = 48.0, y = 12.0, label = "Steinwerkdamm" },
			badlands_ps  = { x = 47.0, y = 85.0, label = "Pass ins Ödland" },
		},
		edges = {
			{ "dun_algaz_s", "stonewrought" },
		},
		barriers = {
			{ 40.0, 32.0, 56.0, 62.0, "Der Loch (See)" },
		},
	},
	["Felwood"] = {
		nodes = {
			timbermaw_s  = { x = 64.8, y = 8.2,  label = "Holzschlundfeste Tunnel (Eingang)", indoor = true },
			timbermaw_hub= { x = 65.2, y = 5.0,  label = "Holzschlundfeste Kreuzung (Winterquell/Mondlichtung)", indoor = true },
			jaedenar_cv  = { x = 36.0, y = 56.0, label = "Jaedenar Schattenfeste (Höhle)", indoor = true },
		},
		edges = {
			{ "timbermaw_s", "timbermaw_hub" },
		},
		barriers = {
			{ 56.0, 10.0, 63.5, 10.0, "Holzschlund-Gebirge West" },
			{ 67.0, 10.0, 76.0, 14.0, "Holzschlund-Gebirge Ost" },
		},
	},
	["Winterspring"] = {
		nodes = {
			timbermaw_ws = { x = 27.8, y = 34.5, label = "Holzschlundfeste Ausgang (Winterquell)", indoor = true },
			darkwhisper  = { x = 59.0, y = 78.0, label = "Dunkelflüsterschlucht Brücke" },
		},
		edges = {
			{ "timbermaw_ws", "darkwhisper" },
		},
	},
	["Elwynn Forest"] = {
		nodes = {
			fargodeep    = { x = 39.0, y = 82.0, label = "Tiefenschachtmine (Eingang)", indoor = true },
			jasperlode   = { x = 61.8, y = 54.0, label = "Jaspismine (Eingang)", indoor = true },
		},
		edges = {
			{ "goldshire", "fargodeep" }, { "east_road1", "jasperlode" },
		},
	},
	["Redridge Mountains"] = {
		nodes = {
			lakeshire_br = { x = 30.5, y = 53.5, label = "Brücke von Seenhain" },
			stonewatch_br= { x = 71.0, y = 58.0, label = "Steinwacht-Brücke" },
		},
		edges = {
			{ "lakeshire_br", "stonewatch_br" },
		},
	},
	["Duskwood"] = {
		nodes = {
			raven_hill   = { x = 20.0, y = 54.0, label = "Rabenflucht Friedhof" },
			twilight_rmp = { x = 47.0, y = 39.0, label = "Dämmerungshain Rampe" },
		},
		edges = {
			{ "raven_hill", "twilight_rmp" },
		},
	},
	["Stranglethorn Vale"] = {
		nodes = {
			bb_tunnel    = { x = 30.8, y = 68.5, label = "Beutebucht Tunnel", indoor = true },
			zg_bridge    = { x = 53.5, y = 17.5, label = "Zul'Gurub Brücke" },
			nesingwary_br= { x = 35.6, y = 10.8, label = "Nesingwary Lager Brücke" },
			gurubashi    = { x = 30.0, y = 47.5, label = "Arena der Gurubashi" },
		},
		edges = {
			{ "nesingwary_br", "zg_bridge" }, { "gurubashi", "bb_tunnel" },
		},
	},
	["Searing Gorge"] = {
		nodes = {
			cauldron_w   = { x = 34.0, y = 50.0, label = "Kessel-Rampe West" },
			cauldron_e   = { x = 55.5, y = 48.0, label = "Kessel-Rampe Ost" },
			sg_gate      = { x = 63.5, y = 62.5, label = "Tor zur Sengenden Schlucht" },
		},
		edges = {
			{ "cauldron_w", "cauldron_e" }, { "cauldron_e", "sg_gate" },
		},
	},
	["Tirisfal Glades"] = {
		nodes = {
			sm_courtyard = { x = 85.2, y = 32.8, label = "Scharlachrotes Kloster (Vorhof)", indoor = true },
			bulwark_br   = { x = 83.0, y = 70.0, label = "Das Bollwerk (Übergang WPL)" },
			uc_sewer_out = { x = 51.8, y = 72.5, label = "Unterstadt Abwasserkanal-Ausgang", indoor = true },
		},
		edges = {
			{ "bulwark_br", "sm_courtyard" },
		},
	},
	["Western Plaguelands"] = {
		nodes = {
			caer_bridge  = { x = 65.5, y = 73.5, label = "Brücke nach Caer Darrow (Scholomance)" },
			scholo_entry = { x = 69.0, y = 73.0, label = "Scholomance Eingang", indoor = true },
		},
		edges = {
			{ "caer_bridge", "scholo_entry" },
		},
	},
	["Eastern Plaguelands"] = {
		nodes = {
			strat_main   = { x = 31.0, y = 16.5, label = "Stratholme Haupttor", indoor = true },
			strat_serv   = { x = 47.8, y = 23.5, label = "Stratholme Dienstboteneingang", indoor = true },
		},
		edges = {
			{ "strat_main", "strat_serv" },
		},
	},
	["Desolace"] = {
		nodes = {
			maraudon_cv  = { x = 29.0, y = 62.5, label = "Maraudon Höhleneingang (Lila/Orange)", indoor = true },
		},
		edges = {},
	},
	["Feralas"] = {
		nodes = {
			dm_courtyard = { x = 60.5, y = 35.0, label = "Düsterbruch Innenhof (Ost/Nord/West)" },
		},
		edges = {},
	},
	["Un'Goro Crater"] = {
		nodes = {
			ungoro_ramp  = { x = 29.0, y = 6.0,  label = "Un'Goro Nordrampe (Tanaris)" },
			silithus_ps  = { x = 28.0, y = 79.0, label = "Pass nach Silithus" },
		},
		edges = {
			{ "ungoro_ramp", "silithus_ps" },
		},
	},
}

-- ============================================================================
-- REAL WORLD-YARD DISTANCE & LIVE MAP-BOUNDS CALIBRATION (C_Map.GetWorldPosFromMapPos)
-- ============================================================================
function PluribusHiveTerrainMesh:CalibrateZoneBoundsForMapID(zoneName, mapID)
	local pf = _G.PluribusHivePathfinder
	if not (C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then
		return nil
	end
	if not mapID or mapID <= 0 then return nil end

	local cz = (pf and pf.CanonicalZone and pf:CanonicalZone(zoneName)) or tostring(zoneName or "")
	if cz == "" and C_Map.GetMapInfo then
		local okI, info = pcall(C_Map.GetMapInfo, mapID)
		if okI and info and info.name and info.name ~= "" then
			cz = (pf and pf.CanonicalZone and pf:CanonicalZone(info.name)) or info.name
		end
	end
	if cz == "" then return nil end

	local cached = self.zoneDimsCache[cz]
	if cached and cached.measured and cached.liveLeft and cached.mapID == mapID then
		return cached
	end

	-- Query WoW's internal 3D world-space transform at two interior map points (0.2,0.2) and (0.8,0.8)
	-- and extrapolate linearly to exact map boundaries (0,0) and (1,1) for 0.00-yard NavMesh alignment!
	local ok1, _, p1 = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(0.2, 0.2))
	local ok2, _, p2 = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(0.8, 0.8))
	if ok1 and ok2 and p1 and p2 and p1.x and p2.x and p1.y and p2.y then
		-- WoW world coords: world Y runs West(+)/East(-), world X runs North(+)/South(-)
		local dy = p2.y - p1.y
		local dx = p2.x - p1.x
		local spanW = math.abs(dy) / 0.6
		local spanH = math.abs(dx) / 0.6
		if spanW >= 250 and spanW <= 25000 and spanH >= 200 and spanH <= 25000 then
			local liveLeft = p1.y - (dy / 3.0)
			local liveRight = p2.y + (dy / 3.0)
			local liveTop = p1.x - (dx / 3.0)
			local liveBottom = p2.x + (dx / 3.0)
			local dims = {
				w = math.floor(spanW + 0.5),
				h = math.floor(spanH + 0.5),
				liveLeft = liveLeft,
				liveRight = liveRight,
				liveTop = liveTop,
				liveBottom = liveBottom,
				measured = true,
				mapID = mapID,
			}
			self.zoneDimsCache[cz] = dims
			-- Rebuild cached poly index with exact live map bounds so vertices align pixel-perfect!
			if self.polyNavIndexCache[cz] and not self.polyNavIndexCache[cz].liveCalibrated then
				self.polyNavIndexCache[cz] = nil
			end
			return dims
		end
	end
	return nil
end

function PluribusHiveTerrainMesh:CalibrateCurrentZoneDims()
	if not (C_Map and C_Map.GetBestMapForUnit) then
		return nil
	end
	local okM, mapID = pcall(C_Map.GetBestMapForUnit, "player")
	if not okM or not mapID or mapID <= 0 then return nil end

	local zoneName = (GetRealZoneText and GetRealZoneText()) or ""
	if C_Map.GetMapInfo then
		local okI, info = pcall(C_Map.GetMapInfo, mapID)
		if okI and info and info.name and info.name ~= "" then
			zoneName = info.name
		end
	end
	return self:CalibrateZoneBoundsForMapID(zoneName, mapID)
end

function PluribusHiveTerrainMesh:GetLiveZoneBounds(zoneName)
	local pf = _G.PluribusHivePathfinder
	local cz = (pf and pf.CanonicalZone and pf:CanonicalZone(zoneName)) or tostring(zoneName or "")
	if cz == "" then return nil end
	local cached = self.zoneDimsCache[cz]
	if cached and cached.measured and cached.liveLeft then
		return cached
	end
	-- Try calibrating from current player map if player is in this zone
	local cur = self:CalibrateCurrentZoneDims()
	if cur and self.zoneDimsCache[cz] and self.zoneDimsCache[cz].liveLeft then
		return self.zoneDimsCache[cz]
	end
	-- Also try WorldMapFrame's currently viewed mapID if it matches this zone
	local wm = _G.WorldMapFrame
	if wm and wm.GetMapID and C_Map and C_Map.GetMapInfo then
		local okW, wmID = pcall(wm.GetMapID, wm)
		if okW and wmID and wmID > 0 then
			local okI, info = pcall(C_Map.GetMapInfo, wmID)
			if okI and info and info.name then
				local wz = (pf and pf.CanonicalZone and pf:CanonicalZone(info.name)) or info.name
				if wz == cz then
					return self:CalibrateZoneBoundsForMapID(cz, wmID)
				end
			end
		end
	end
	return nil
end

function PluribusHiveTerrainMesh:GetZoneDims(zoneName)
	local pf = _G.PluribusHivePathfinder
	local cz = (pf and pf.CanonicalZone and pf:CanonicalZone(zoneName)) or tostring(zoneName or "")
	local dims = self.zoneDimsCache[cz]
	if dims and dims.w and dims.h then return dims.w, dims.h end
	local nav = self:GetExtractedNavMesh(cz)
	if nav and nav.b and nav.b[6] and nav.b[7] and nav.b[6] > 100 and nav.b[7] > 100 then
		return nav.b[6], nav.b[7]
	end
	dims = self.ZONE_WORLD_DIMS[cz]
	if dims then return dims.w, dims.h end
	return 3200, 2133 -- Standard Classic zone fallback (~32 yds/1% X, ~21.3 yds/1% Y)
end

function PluribusHiveTerrainMesh:DistanceYards(zoneName, ax, ay, bx, by)
	local w, h = self:GetZoneDims(zoneName)
	local dx = (((bx or 50) - (ax or 50)) / 100) * w
	local dy = (((by or 50) - (ay or 50)) / 100) * h
	return math.sqrt(dx * dx + dy * dy)
end

-- ============================================================================
-- GAME-INTERNAL MAP WAYPOINT & PORTAL INGESTION (MapLinks, AreaPOIs, TaxiNodes)
-- ============================================================================
function PluribusHiveTerrainMesh:ScanInternalMapWaypoints(mapID, zoneName)
	local pf = _G.PluribusHivePathfinder
	local cz = (pf and pf.CanonicalZone and pf:CanonicalZone(zoneName)) or tostring(zoneName or "")
	if cz == "" then return {} end

	if (not mapID or mapID <= 0) and C_Map and C_Map.GetBestMapForUnit then
		local okM, curMid = pcall(C_Map.GetBestMapForUnit, "player")
		if okM and curMid and curMid > 0 then
			local curZone = (GetRealZoneText and GetRealZoneText()) or ""
			if pf and pf:CanonicalZone(curZone) == cz then
				mapID = curMid
			end
		end
	end
	if not mapID or mapID <= 0 then
		return self.internalNodesCache[cz] or {}
	end
	if self.internalNodesCache[cz] and #self.internalNodesCache[cz] > 0 then
		return self.internalNodesCache[cz]
	end

	local collected = {}
	local seenCoord = {}
	local function PushNode(id, x, y, label, kind)
		if type(x) ~= "number" or type(y) ~= "number" then return end
		if x <= 0.5 or x >= 99.5 or y <= 0.5 or y >= 99.5 then return end
		local key = string.format("%d:%d", math.floor(x * 2), math.floor(y * 2))
		if seenCoord[key] then return end
		seenCoord[key] = true
		table.insert(collected, {
			id = id,
			x = math.floor(x * 10 + 0.5) / 10,
			y = math.floor(y * 10 + 0.5) / 10,
			label = (label and label ~= "") and tostring(label) or (cz .. " Wegpunkt"),
			kind = kind or "poi",
		})
	end

	-- 1. WoW Internal Map Links (zone border gates, dungeon portals, elevators, caves, trams)
	if C_Map and C_Map.GetMapLinksForMap then
		local ok, links = pcall(C_Map.GetMapLinksForMap, mapID)
		if ok and type(links) == "table" then
			for idx, lnk in ipairs(links) do
				if lnk and lnk.position and lnk.position.x and lnk.position.y then
					PushNode("maplink_" .. idx, lnk.position.x * 100, lnk.position.y * 100, lnk.name, "maplink")
				end
			end
		end
	end

	-- 2. WoW Internal Area POIs (bridges, towns, crossroads, docks, passes)
	if C_AreaPoiInfo and C_AreaPoiInfo.GetAreaPOIForMap and C_AreaPoiInfo.GetAreaPOIInfo then
		local ok, poiIDs = pcall(C_AreaPoiInfo.GetAreaPOIForMap, mapID)
		if ok and type(poiIDs) == "table" then
			for _, poiID in ipairs(poiIDs) do
				local okI, info = pcall(C_AreaPoiInfo.GetAreaPOIInfo, mapID, poiID)
				if okI and info and info.position and info.position.x and info.position.y then
					PushNode("poi_" .. tostring(poiID), info.position.x * 100, info.position.y * 100, info.name, "poi")
				end
			end
		end
	end

	-- 3. WoW Internal Taxi/Flight Master Positions on this Map
	if C_TaxiMap and C_TaxiMap.GetTaxiNodesForMap then
		local ok, nodes = pcall(C_TaxiMap.GetTaxiNodesForMap, mapID)
		if ok and type(nodes) == "table" then
			for idx, tn in ipairs(nodes) do
				if tn and tn.position and tn.position.x and tn.position.y then
					PushNode("taxi_" .. idx, tn.position.x * 100, tn.position.y * 100, tn.name, "flight")
				end
			end
		end
	end

	self.internalNodesCache[cz] = collected
	return collected
end

-- ============================================================================
-- PERSISTENT WALKABLE TERRAIN NAVMESH (BREADCRUMB GRAPH + HIVEMIND SYNC)
-- ============================================================================
function PluribusHiveTerrainMesh:GetMeshDB()
	local pf = _G.PluribusHivePathfinder
	if pf and pf.GetDB then
		local pdb = pf:GetDB()
		pdb.terrainMesh = pdb.terrainMesh or {}
		return pdb.terrainMesh
	end
	self._fallbackMesh = self._fallbackMesh or {}
	return self._fallbackMesh
end

local function QuantizeCell(x, y, indoor)
	local gx = math.max(0, math.min(MAX_GRID_IDX, math.floor((tonumber(x) or 50) / MESH_CELL_SIZE)))
	local gy = math.max(0, math.min(MAX_GRID_IDX, math.floor((tonumber(y) or 50) / MESH_CELL_SIZE)))
	local cx = math.floor(((gx + 0.5) * MESH_CELL_SIZE) * 10 + 0.5) / 10
	local cy = math.floor(((gy + 0.5) * MESH_CELL_SIZE) * 10 + 0.5) / 10
	local layerTag = indoor and "I" or "O"
	return gx, gy, cx, cy, tostring(gx) .. ":" .. tostring(gy) .. ":" .. layerTag, layerTag
end

local function CanonicalMeshEdgeKey(k1, k2)
	if k1 <= k2 then return k1 .. "|" .. k2 end
	return k2 .. "|" .. k1
end

function PluribusHiveTerrainMesh:GetZoneMesh(zoneName, createIfMissing)
	local pf = _G.PluribusHivePathfinder
	local cz = (pf and pf.CanonicalZone and pf:CanonicalZone(zoneName)) or tostring(zoneName or "")
	if cz == "" then return nil end
	local mdb = self:GetMeshDB()
	if not mdb[cz] and createIfMissing then
		mdb[cz] = { cells = {}, edges = {}, cellCount = 0, edgeCount = 0, indoorCount = 0 }
	end
	return mdb[cz]
end

function PluribusHiveTerrainMesh:RecordWalkableEdge(zoneName, x1, y1, x2, y2, surface, broadcast, indoor1, indoor2, subzone1, subzone2)
	local pf = _G.PluribusHivePathfinder
	local cz = (pf and pf.CanonicalZone and pf:CanonicalZone(zoneName)) or tostring(zoneName or "")
	if cz == "" then return false end

	local gx1, gy1, cx1, cy1, k1, l1 = QuantizeCell(x1, y1, indoor1 == true)
	local gx2, gy2, cx2, cy2, k2, l2 = QuantizeCell(x2, y2, indoor2 == true)
	if k1 == k2 then return false end
	-- Reject teleports / jumps across non-adjacent cells (must be within 3 fine cells Chebyshev distance)
	if math.abs(gx2 - gx1) > 3 or math.abs(gy2 - gy1) > 3 then return false end

	local isPortal = (l1 ~= l2) or (subzone1 and subzone2 and subzone1 ~= "" and subzone2 ~= "" and subzone1 ~= subzone2)
	local zm = self:GetZoneMesh(cz, true)
	local now = time()

	if not zm.cells[k1] then
		if (zm.cellCount or 0) >= MAX_MESH_CELLS_PER_ZONE then return false end
		zm.cells[k1] = { x = cx1, y = cy1, hits = 1, surface = surface or "ground", indoor = (l1 == "I"), subzone = subzone1 or "", t = now }
		zm.cellCount = (zm.cellCount or 0) + 1
		if l1 == "I" then zm.indoorCount = (zm.indoorCount or 0) + 1 end
	else
		zm.cells[k1].hits = math.min(255, (zm.cells[k1].hits or 1) + 1)
		zm.cells[k1].t = now
		if subzone1 and subzone1 ~= "" then zm.cells[k1].subzone = subzone1 end
	end

	if not zm.cells[k2] then
		if (zm.cellCount or 0) >= MAX_MESH_CELLS_PER_ZONE then return false end
		zm.cells[k2] = { x = cx2, y = cy2, hits = 1, surface = surface or "ground", indoor = (l2 == "I"), subzone = subzone2 or "", t = now }
		zm.cellCount = (zm.cellCount or 0) + 1
		if l2 == "I" then zm.indoorCount = (zm.indoorCount or 0) + 1 end
	else
		zm.cells[k2].hits = math.min(255, (zm.cells[k2].hits or 1) + 1)
		zm.cells[k2].t = now
		if subzone2 and subzone2 ~= "" then zm.cells[k2].subzone = subzone2 end
	end

	local ek = CanonicalMeshEdgeKey(k1, k2)
	local edge = zm.edges[ek]
	if not edge then
		if (zm.edgeCount or 0) >= MAX_MESH_EDGES_PER_ZONE then return false end
		zm.edges[ek] = { a = k1, b = k2, hits = 1, surface = surface or "ground", isPortal = isPortal == true, t = now }
		zm.edgeCount = (zm.edgeCount or 0) + 1
		edge = zm.edges[ek]
	else
		edge.hits = math.min(255, (edge.hits or 1) + 1)
		if isPortal then edge.isPortal = true end
		edge.t = now
	end

	-- Share verified walkable ground/doorway corridor with guildmates once traversed twice (zero spam!)
	if broadcast and edge.hits == 2 and PluribusHive and PluribusHive.SendBackground then
		local surfCode = (surface == "water") and "W" or (isPortal and "P" or "G")
		local payload = string.format("%s|%s|%s|%s", cz, k1, k2, surfCode)
		PluribusHive:SendBackground("MESHEDGE", payload, "ME:" .. cz .. ":" .. ek, "GUILD")
	end
	return true
end

function PluribusHiveTerrainMesh:ImportGuildMeshEdge(zoneName, k1, k2, surfCode)
	-- Backwards-compatible: supports both legacy "gx:gy" and new "gx:gy:O" / "gx:gy:I" indoor/outdoor cell keys
	local gx1, gy1, l1 = tostring(k1 or ""):match("^(%d+):(%d+):?([IO]?)$")
	local gx2, gy2, l2 = tostring(k2 or ""):match("^(%d+):(%d+):?([IO]?)$")
	gx1, gy1, gx2, gy2 = tonumber(gx1), tonumber(gy1), tonumber(gx2), tonumber(gy2)
	if not (gx1 and gy1 and gx2 and gy2) then return false end
	if gx1 > MAX_GRID_IDX or gy1 > MAX_GRID_IDX or gx2 > MAX_GRID_IDX or gy2 > MAX_GRID_IDX then return false end
	local cellScale = (l1 == "" and l2 == "") and 1.5 or MESH_CELL_SIZE
	local x1 = (gx1 + 0.5) * cellScale
	local y1 = (gy1 + 0.5) * cellScale
	local x2 = (gx2 + 0.5) * cellScale
	local y2 = (gy2 + 0.5) * cellScale
	local surf = (surfCode == "W") and "water" or "ground"
	return self:RecordWalkableEdge(zoneName, x1, y1, x2, y2, surf, false, l1 == "I", l2 == "I")
end

-- ============================================================================
-- SEAMLESS SHORTESTPATHFOREVER (SPF) BRIDGE (AUTO-DETECT + PATH QUERY + SYNC)
-- ============================================================================
local function IsAddOnLoadedSafe(name)
	if C_AddOns and C_AddOns.IsAddOnLoaded then
		local ok, loaded = pcall(C_AddOns.IsAddOnLoaded, name)
		if ok and loaded then return true end
	end
	if IsAddOnLoaded then
		local ok, loaded = pcall(IsAddOnLoaded, name)
		if ok and loaded then return true end
	end
	return false
end

local function IsAddOnInstalledSafe(name)
	if C_AddOns and C_AddOns.GetAddOnInfo then
		local ok, n = pcall(C_AddOns.GetAddOnInfo, name)
		if ok and n then return true end
	end
	if GetAddOnInfo then
		local ok, n = pcall(GetAddOnInfo, name)
		if ok and n then return true end
	end
	return false
end

function PluribusHiveTerrainMesh:DetectSPF(forceRefresh)
	local api = _G.ShortestPathForever or _G.SPF or _G.ShortestPath
	if not forceRefresh and self._cachedSPFInfo and self._cachedSPFApiRef == api then
		return self._cachedSPFInfo
	end

	local addonLoaded = IsAddOnLoadedSafe("ShortestPathForever") or IsAddOnLoadedSafe("ShortestPath") or IsAddOnLoadedSafe("SPF")
	local addonInstalled = addonLoaded or IsAddOnInstalledSafe("ShortestPathForever") or IsAddOnInstalledSafe("ShortestPath") or IsAddOnInstalledSafe("SPF")
	local loaded = addonLoaded or (type(api) == "table")

	local pathFn, pushFn, clearFn = nil, nil, nil
	if type(api) == "table" then
		pathFn = api.CalculatePath or api.ComputePath or api.FindPath or api.GetPath or api.Path
		pushFn = api.SetDestination or api.SetTarget or api.NavigateTo or api.StartPath or api.SetWaypoint
		clearFn = api.ClearPath or api.ClearDestination or api.StopPath or api.Clear
	end

	local mode = "none"
	if type(pathFn) == "function" then
		mode = "path_api"
	elseif type(pushFn) == "function" then
		mode = "target_push"
	elseif loaded then
		mode = "detected"
	end

	local info = {
		installed = addonInstalled,
		loaded = loaded,
		api = api,
		pathFn = pathFn,
		pushFn = pushFn,
		clearFn = clearFn,
		mode = mode,
	}
	self._cachedSPFInfo = info
	self._cachedSPFApiRef = api
	return info
end

function PluribusHiveTerrainMesh:IsSPFBridgeEnabled()
	local cfg = (_G.PluribusHive and _G.PluribusHive.GetConfig) and _G.PluribusHive:GetConfig() or {}
	return cfg.navUseSPFBridge ~= false
end

function PluribusHiveTerrainMesh:QuerySPFPath(zone, sx, sy, dx, dy, speeds, opts)
	if not self:IsSPFBridgeEnabled() then return nil end
	local info = self:DetectSPF()
	if not (info.loaded and type(info.pathFn) == "function") then return nil end

	local pf = _G.PluribusHivePathfinder
	local cz = pf and pf:CanonicalZone(zone) or tostring(zone or "")
	local landSpeed = (speeds and speeds.landSpeed) or 7.0

	-- Safely attempt calling SPF's path solver (supports both module:Fn(...) and module.Fn(...))
	local ok, rawPath = pcall(info.pathFn, info.api, cz, sx, sy, cz, dx, dy)
	if not ok or type(rawPath) ~= "table" or #rawPath == 0 then
		ok, rawPath = pcall(info.pathFn, cz, sx, sy, cz, dx, dy)
	end
	if not ok or type(rawPath) ~= "table" or #rawPath == 0 then
		return nil
	end

	local legs = {}
	local totalEta = 0
	local lastX, lastY = sx, sy
	local learnEnabled = ((_G.PluribusHive and _G.PluribusHive.GetConfig) and _G.PluribusHive:GetConfig().navLearnMesh ~= false)

	for i, wp in ipairs(rawPath) do
		local wx = tonumber(type(wp) == "table" and (wp.x or wp[1]) or nil)
		local wy = tonumber(type(wp) == "table" and (wp.y or wp[2]) or nil)
		if wx and wy then
			if wx > 0 and wx <= 1.0 and wy > 0 and wy <= 1.0 then
				wx, wy = wx * 100, wy * 100
			end
			local dYds = self:DistanceYards(cz, lastX, lastY, wx, wy)
			if dYds >= 10 or i == #rawPath then
				local legEta = math.max(1, math.floor(dYds / landSpeed))
				table.insert(legs, {
					label = (type(wp) == "table" and wp.label) or (i == #rawPath and (opts and opts.destName or cz)) or ("SPF Pfad #" .. i),
					zone = cz,
					x = wx,
					y = wy,
					mode = "road",
					isRoad = true,
					viaSPF = true,
					distYards = math.floor(dYds),
					etaSec = legEta,
				})
				if learnEnabled and i > 1 then
					self:RecordWalkableEdge(cz, lastX, lastY, wx, wy, "ground", false, false, false)
				end
				totalEta = totalEta + legEta
				lastX, lastY = wx, wy
			end
		end
	end

	if #legs > 0 then
		return legs, totalEta
	end
	return nil
end

function PluribusHiveTerrainMesh:SyncRouteToSPF(destZone, dx, dy, destName)
	if not self:IsSPFBridgeEnabled() then return false end
	local info = self:DetectSPF()
	if not (info.loaded and type(info.pushFn) == "function") then return false end
	local pf = _G.PluribusHivePathfinder
	local cz = pf and pf:CanonicalZone(destZone) or tostring(destZone or "")
	local ok = pcall(info.pushFn, info.api, cz, dx, dy, destName or cz)
	if not ok then
		ok = pcall(info.pushFn, cz, dx, dy, destName or cz)
	end
	return ok == true
end

function PluribusHiveTerrainMesh:ClearSPFRoute()
	local info = self:DetectSPF()
	if info.loaded and type(info.clearFn) == "function" then
		pcall(info.clearFn, info.api)
	end
end

-- ============================================================================
-- WARCRAFT FOREVER EXTRACTED CONVEX POLYGON NAVMESH + SPEED-AWARE A* + FUNNEL
-- ============================================================================
-- Data format (emitted by tools/fetch_wowhead_db.py):
--   z.b = { mapID, locLeft, locRight, locTop, locBottom, wYds, hYds }
--   z.v = { x1, y1, x2, y2, ... }                     -- 1-based vertex pool (map % 0..100)
--   z.p = { { surf, cx, cy, z, v1, v2, ... }, ... }   -- strictly convex CCW polygons (Y-down map%)
--                                                     -- surf: 0=ground, 1=water, 2=steep slope
--   z.a = { { polyA, polyB, vA, vB }, ... }           -- shared portal edges between convex polygons

local function TriArea2(ax, ay, bx, by, cx, cy)
	return (bx - ax) * (cy - ay) - (cx - ax) * (by - ay)
end

local function PointsAlmostEqual(ax, ay, bx, by)
	local dx = ax - bx
	local dy = ay - by
	return (dx * dx + dy * dy) < 1e-6
end

local function SegmentRayIntersectParam(x1, y1, x2, y2, x3, y3, x4, y4)
	-- Returns parameter t in [0..1] along (x1,y1)->(x2,y2) if it intersects portal (x3,y3)->(x4,y4)
	local rdx, rdy = x2 - x1, y2 - y1
	local sdx, sdy = x4 - x3, y4 - y3
	local denom = rdx * sdy - rdy * sdx
	if math.abs(denom) < 1e-8 then
		return nil
	end
	local qpx, qpy = x3 - x1, y3 - y1
	local t = (qpx * sdy - qpy * sdx) / denom
	local u = (qpx * rdy - qpy * rdx) / denom
	if t >= -1e-4 and t <= 1.0001 and u >= -1e-4 and u <= 1.0001 then
		return t
	end
	return nil
end

local function PolyHeapPush(heapId, heapF, heapN, id, fv)
	heapN = heapN + 1
	local i = heapN
	heapId[i], heapF[i] = id, fv
	while i > 1 do
		local p = math.floor(i * 0.5)
		if heapF[p] <= heapF[i] then break end
		heapId[p], heapId[i] = heapId[i], heapId[p]
		heapF[p], heapF[i] = heapF[i], heapF[p]
		i = p
	end
	return heapN
end

local function PolyHeapPop(heapId, heapF, heapN)
	if heapN == 0 then return nil, 0 end
	local top = heapId[1]
	heapId[1], heapF[1] = heapId[heapN], heapF[heapN]
	heapId[heapN], heapF[heapN] = nil, nil
	heapN = heapN - 1
	local i = 1
	while true do
		local l, r, s = i * 2, i * 2 + 1, i
		if l <= heapN and heapF[l] < heapF[s] then s = l end
		if r <= heapN and heapF[r] < heapF[s] then s = r end
		if s == i then break end
		heapId[i], heapId[s] = heapId[s], heapId[i]
		heapF[i], heapF[s] = heapF[s], heapF[i]
		i = s
	end
	return top, heapN
end

local function PointInConvexPoly(verts, poly, px, py)
	local nVerts = #poly - 4
	if nVerts < 3 then return false end
	for i = 1, nVerts do
		local j = (i < nVerts) and (i + 1) or 1
		local vi = poly[4 + i]
		local vj = poly[4 + j]
		local ax, ay = verts[vi * 2 - 1], verts[vi * 2]
		local bx, by = verts[vj * 2 - 1], verts[vj * 2]
		if not (ax and ay and bx and by) then return false end
		if TriArea2(ax, ay, bx, by, px, py) < -1e-4 then
			return false
		end
	end
	return true
end

function PluribusHiveTerrainMesh:GetExtractedNavMeshTable()
	if type(_G.PluribusExtractedNavMesh) == "table" then
		return _G.PluribusExtractedNavMesh
	end
	if type(_G.PluribusDB) == "table" and type(_G.PluribusDB.NavMesh) == "table" then
		return _G.PluribusDB.NavMesh
	end
	return nil
end

function PluribusHiveTerrainMesh:GetExtractedNavMesh(zoneName)
	local tbl = self:GetExtractedNavMeshTable()
	if not tbl then return nil end
	local pf = _G.PluribusHivePathfinder
	local cz = (pf and pf.CanonicalZone and pf:CanonicalZone(zoneName)) or tostring(zoneName or "")
	local z = tbl[cz]
	if type(z) == "table" and type(z.p) == "table" and type(z.v) == "table" and #z.p > 0 then
		return z
	end
	return nil
end

function PluribusHiveTerrainMesh:BuildPolyNavIndex(zoneName)
	local pf = _G.PluribusHivePathfinder
	local cz = (pf and pf.CanonicalZone and pf:CanonicalZone(zoneName)) or tostring(zoneName or "")
	local liveBounds = self:GetLiveZoneBounds(cz)
	local cached = self.polyNavIndexCache[cz]
	if cached then
		-- If live in-game map bounds just became available, rebuild once so coordinates align 100%
		if cached.liveCalibrated or not liveBounds then
			return cached
		end
	end

	local nav = self:GetExtractedNavMesh(cz)
	if not nav then return nil end

	local rawVerts = nav.v
	local rawPolys = nav.p
	local portals = nav.a or {}
	local nPolys = #rawPolys

	-- Coordinate calibration: convert NavMesh static-bound % -> WoW world (wx, wy) -> Live in-game map %!
	-- Eliminates any offset/scale drift between compiled FOREVER_ZONE_BOUNDS and the live Warcraft Forever client map.
	local verts = rawVerts
	local polys = rawPolys
	local liveCalibrated = false
	if liveBounds and nav.b and nav.b[2] and nav.b[3] and nav.b[4] and nav.b[5] then
		local navL, navR, navT, navB = tonumber(nav.b[2]), tonumber(nav.b[3]), tonumber(nav.b[4]), tonumber(nav.b[5])
		local liveL, liveR, liveT, liveB = liveBounds.liveLeft, liveBounds.liveRight, liveBounds.liveTop, liveBounds.liveBottom
		local navSpanY = (navL and navR) and (navL - navR) or 0
		local navSpanX = (navT and navB) and (navT - navB) or 0
		local liveSpanY = (liveL and liveR) and (liveR - liveL) or 0
		local liveSpanX = (liveT and liveB) and (liveB - liveT) or 0
		if math.abs(navSpanY) > 100 and math.abs(navSpanX) > 100 and math.abs(liveSpanY) > 100 and math.abs(liveSpanX) > 100 then
			local function NavToLive(nx, ny)
				local wy = navL - (nx / 100.0) * navSpanY
				local wx = navT - (ny / 100.0) * navSpanX
				local mx = ((wy - liveL) / liveSpanY) * 100.0
				local my = ((wx - liveT) / liveSpanX) * 100.0
				return mx, my
			end
			-- Only allocate transformed tables if there is a meaningful (>0.05%) difference
			local t0x, t0y = NavToLive(0, 0)
			local t1x, t1y = NavToLive(100, 100)
			if math.abs(t0x) > 0.05 or math.abs(t0y) > 0.05 or math.abs(t1x - 100) > 0.05 or math.abs(t1y - 100) > 0.05 then
				verts = {}
				for vi = 1, #rawVerts, 2 do
					local mx, my = NavToLive(rawVerts[vi], rawVerts[vi + 1])
					verts[vi] = mx
					verts[vi + 1] = my
				end
				polys = {}
				for i = 1, nPolys do
					local rp = rawPolys[i]
					local cp = {}
					for k = 1, #rp do cp[k] = rp[k] end
					local cx, cy = NavToLive(rp[2] or 50, rp[3] or 50)
					cp[2], cp[3] = cx, cy
					polys[i] = cp
				end
			end
			liveCalibrated = true
		end
	end

	local aabb = {}
	local adj = {}
	for i = 1, nPolys do
		local poly = polys[i]
		local minX, maxX, minY, maxY = 1e9, -1e9, 1e9, -1e9
		for k = 5, #poly do
			local vi = poly[k]
			local vx, vy = verts[vi * 2 - 1], verts[vi * 2]
			if vx and vy then
				if vx < minX then minX = vx end
				if vx > maxX then maxX = vx end
				if vy < minY then minY = vy end
				if vy > maxY then maxY = vy end
			end
		end
		aabb[i] = { minX - 1e-3, maxX + 1e-3, minY - 1e-3, maxY + 1e-3 }
		adj[i] = {}
	end

	local portalCount = 0
	for _, pt in ipairs(portals) do
		local pa, pb, va, vb = pt[1], pt[2], pt[3], pt[4]
		local pDir = tonumber(pt[5]) or 0 -- 0=bidirectional, 1=one-way safe/survivable drop-off, 2=one-way lethal deathskip cliff
		local dropYds = tonumber(pt[6]) or 0
		if pa and pb and va and vb and adj[pa] and adj[pb] then
			local ax, ay = verts[va * 2 - 1], verts[va * 2]
			local bx, by = verts[vb * 2 - 1], verts[vb * 2]
			if ax and ay and bx and by then
				local mx, my = (ax + bx) * 0.5, (ay + by) * 0.5
				if pDir == 0 then
					table.insert(adj[pa], { to = pb, va = va, vb = vb, ax = ax, ay = ay, bx = bx, by = by, mx = mx, my = my, dir = 0, dropYds = 0 })
					table.insert(adj[pb], { to = pa, va = va, vb = vb, ax = ax, ay = ay, bx = bx, by = by, mx = mx, my = my, dir = 0, dropYds = 0 })
				else
					-- Strictly ONE-WAY cliff drop-off: pa -> pb ONLY (never pb -> pa!)
					local dzFallback = math.max(0, (polys[pa][4] or 0) - (polys[pb][4] or 0))
					local dY = dropYds > 0 and dropYds or dzFallback
					table.insert(adj[pa], { to = pb, va = va, vb = vb, ax = ax, ay = ay, bx = bx, by = by, mx = mx, my = my, dir = pDir, dropYds = dY })
				end
				portalCount = portalCount + 1
			end
		end
	end

	local idx = {
		nav = nav,
		verts = verts,
		polys = polys,
		aabb = aabb,
		adj = adj,
		polyCount = nPolys,
		portalCount = portalCount,
		liveCalibrated = liveCalibrated,
	}
	self.polyNavIndexCache[cz] = idx
	return idx
end

function PluribusHiveTerrainMesh:FindContainingPoly(zoneName, px, py, preferZ, preferIndoor)
	local idx = self:BuildPolyNavIndex(zoneName)
	if not idx then return nil, false, nil end
	local x = tonumber(px) or 50
	local y = tonumber(py) or 50
	local verts, polys, aabb = idx.verts, idx.polys, idx.aabb

	-- Pass 1: Fast AABB reject + exact CCW convex half-space containment test.
	-- Multi-story buildings and caves can have overlapping 2D polygons at different Z heights/indoor flags:
	-- collect all containing matches and pick the exact matching floor/layer!
	local bestMatch, bestRank, bestZDiff = nil, 99, 1e12
	for i = 1, idx.polyCount do
		local bb = aabb[i]
		if x >= bb[1] and x <= bb[2] and y >= bb[3] and y <= bb[4] then
			if PointInConvexPoly(verts, polys[i], x, y) then
				local p = polys[i]
				local isIn = (p[1] == 3)
				local rank = 0
				if preferIndoor ~= nil and isIn ~= preferIndoor then
					rank = 1
				end
				local zDiff = preferZ and math.abs((p[4] or 0) - preferZ) or 0
				if not bestMatch or rank < bestRank or (rank == bestRank and zDiff < bestZDiff) then
					bestMatch = i
					bestRank = rank
					bestZDiff = zDiff
				end
			end
		end
	end
	if bestMatch then
		return bestMatch, true, idx
	end

	-- Pass 2: Nearest convex polygon centroid fallback (respecting indoor/Z layer when given)
	local bestIdx, bestDist2 = nil, 1e12
	for i = 1, idx.polyCount do
		local poly = polys[i]
		local dx = (poly[2] or 50) - x
		local dy = (poly[3] or 50) - y
		local d2 = dx * dx + dy * dy
		if preferIndoor ~= nil and ((poly[1] == 3) ~= preferIndoor) then
			d2 = d2 + 25.0
		end
		if preferZ then
			local dz = ((poly[4] or 0) - preferZ) * 0.25
			d2 = d2 + dz * dz
		end
		if d2 < bestDist2 then
			bestDist2 = d2
			bestIdx = i
		end
	end
	return bestIdx, false, idx
end

function PluribusHiveTerrainMesh:SampleExtractedSurface(zoneName, xPct, yPct, preferZ, preferIndoor)
	local polyIdx, inside, idx = self:FindContainingPoly(zoneName, xPct, yPct, preferZ, preferIndoor)
	if not polyIdx or not idx then return nil end
	if not inside then return -1 end
	return idx.polys[polyIdx][1] or 0
end

-- Convex Portal Ray-Walk:
-- Inside a single convex polygon, any straight line is mathematically guaranteed unobstructed (O(1)).
-- Across multiple polygons, walk strictly along intersecting shared portal edges; exiting a non-portal edge means cliff/wall!
function PluribusHiveTerrainMesh:IsExtractedSegmentBlocked(zoneName, x1, y1, x2, y2, startIndoor, destIndoor)
	local startIdx, startInside, idx = self:FindContainingPoly(zoneName, x1, y1, nil, startIndoor)
	if not idx or not startIdx then return false, nil end
	local endIdx, endInside = self:FindContainingPoly(zoneName, x2, y2, nil, destIndoor)
	if not endIdx then return false, nil end

	-- Convex Straight-Line Guarantee: both endpoints inside the same convex polygon on the same floor => 100% clear!
	if startIdx == endIdx and startInside and endInside then
		return false, nil
	end

	-- Walk portal-to-portal along the ray (x1,y1) -> (x2,y2)
	local cur = startIdx
	local prev = nil
	local tCur = -1e-4
	local visited = { [cur] = true }

	for _ = 1, 64 do
		if cur == endIdx then
			return false, nil
		end
		local bestNext, bestT = nil, nil
		for _, edge in ipairs(idx.adj[cur] or {}) do
			if (edge.dir or 0) == 0 and edge.to ~= prev and not visited[edge.to] then
				local t = SegmentRayIntersectParam(x1, y1, x2, y2, edge.ax, edge.ay, edge.bx, edge.by)
				if t and t >= (tCur - 1e-4) then
					if not bestT or t > bestT then
						bestT = t
						bestNext = edge.to
					end
				end
			end
		end
		if not bestNext then
			return true, "Steilhang / Gebirge (Poly-NavMesh)"
		end
		prev = cur
		cur = bestNext
		tCur = bestT
		visited[cur] = true
	end

	return (cur ~= endIdx), (cur ~= endIdx and "Steilhang / Gebirge (Poly-NavMesh)" or nil)
end

-- Live player HP & fall-damage mitigation awareness (keeps player alive on cliff drops!)
local SAFE_FALL_BUFF_PATTERNS = {
	"slow fall", "langsamer fall", "levitate", "levitieren",
	"divine shield", "gottesschild", "blessing of protection", "segen des schutzes",
	"ice block", "eisblock", "parachute", "fallschirm", "noggenfogger",
}

function PluribusHiveTerrainMesh:GetPlayerFallSurvivalState()
	local hpPct = 100
	if _G.PluribusUtils and _G.PluribusUtils.SafeUnitHealth then
		local hp, maxHp, pctF, isSecret = _G.PluribusUtils:SafeUnitHealth("player")
		if type(pctF) == "number" and not _G.PluribusUtils:IsSecret(pctF) then
			local okPct, computed = pcall(function() return math.max(0, math.min(100, pctF * 100)) end)
			if okPct and type(computed) == "number" then
				hpPct = computed
			end
		elseif not isSecret and type(hp) == "number" and type(maxHp) == "number" then
			local okDiv, computed = pcall(function()
				if maxHp > 0 then
					return math.max(0, math.min(100, (hp / maxHp) * 100))
				end
				return 100
			end)
			if okDiv and type(computed) == "number" then
				hpPct = computed
			end
		end
	elseif UnitHealth and UnitHealthMax then
		local okH, hp = pcall(UnitHealth, "player")
		local okM, maxHp = pcall(UnitHealthMax, "player")
		if okH and okM and hp ~= nil and maxHp ~= nil then
			local secret = (issecretvalue ~= nil and (issecretvalue(hp) or issecretvalue(maxHp)))
				or (canaccessvalue ~= nil and (not canaccessvalue(hp) or not canaccessvalue(maxHp)))
			if not secret and type(hp) == "number" and type(maxHp) == "number" then
				local okDiv, computed = pcall(function()
					if maxHp > 0 then
						return math.max(0, math.min(100, (hp / maxHp) * 100))
					end
					return 100
				end)
				if okDiv and type(computed) == "number" then
					hpPct = computed
				end
			end
		end
	end

	local immune = false
	local dropReduceYds = 0
	local _, classToken = UnitClass and UnitClass("player")
	if classToken == "ROGUE" then
		dropReduceYds = 12 -- Safe Fall passive
	elseif classToken == "DRUID" and GetShapeshiftFormID then
		local okF, formId = pcall(GetShapeshiftFormID)
		if okF and formId == 1 then -- Cat Form Feline Grace
			dropReduceYds = 12
		end
	end

	local getBuffData = C_UnitAuras and C_UnitAuras.GetBuffDataByIndex
	local unitBuffFn = (not getBuffData) and UnitBuff or nil
	if getBuffData or unitBuffFn then
		for i = 1, 32 do
			local name = nil
			if getBuffData then
				local bd = getBuffData("player", i)
				if bd and bd.name then name = bd.name end
			else
				name = unitBuffFn("player", i)
			end
			if not name then break end
			local low = tostring(name):lower()
			for _, pat in ipairs(SAFE_FALL_BUFF_PATTERNS) do
				if low:find(pat, 1, true) then
					immune = true
					break
				end
			end
			if immune then break end
		end
	end

	return {
		hpPct = hpPct,
		immune = immune,
		dropReduceYds = dropReduceYds,
		safetyMarginPct = 22, -- Never plan a normal drop that leaves <22% HP!
	}
end

function PluribusHiveTerrainMesh:EstimateFallDamagePct(dropYds, targetSurf, fallState)
	if targetSurf == 1 then return 0 end -- Water landing = 0 fall damage
	if fallState and fallState.immune then return 0 end
	local effDrop = (tonumber(dropYds) or 0) - ((fallState and fallState.dropReduceYds) or 0)
	if effDrop <= 13 then return 0 end
	return math.max(0, (effDrop - 13) * 2.0)
end

-- Speed-Aware 3D Convex Polygon A* + Simple Stupid Funnel Algorithm (SSFA)
-- Supports: Mount vs Swim vs Indoor/Cave (no mount!), Multi-Story Z, One-Way Cliff Drop-Offs with live HP survival,
-- and optional Deathskips (OFF by default; even when ON only chosen when saving >= 15–20 minutes!).
function PluribusHiveTerrainMesh:ComputeConvexPolyPath(zoneName, sx, sy, dx, dy, speeds, opts)
	local pf = _G.PluribusHivePathfinder
	local cz = (pf and pf.CanonicalZone and pf:CanonicalZone(zoneName)) or tostring(zoneName or "")
	local startIndoor = (opts and opts.startIndoor ~= nil) and (opts.startIndoor == true)
		or ((IsIndoors and IsIndoors()) and true or false)
	local destIndoor = (opts and opts.destIndoor ~= nil) and (opts.destIndoor == true) or nil
	local startIdx, startInside, idx = self:FindContainingPoly(cz, sx, sy, opts and opts.startZ, startIndoor)
	if not idx or not startIdx then return nil end
	local goalIdx, goalInside = self:FindContainingPoly(cz, dx, dy, opts and opts.destZ, destIndoor)
	if not goalIdx then return nil end

	local landSpeed = math.max(1.0, (speeds and speeds.landSpeed) or 7.0)
	local waterSpeed = math.max(1.0, (speeds and speeds.waterSpeed) or 4.72)
	local indoorSpeed = math.max(1.0, (speeds and speeds.indoorSpeed) or math.min(landSpeed, 7.0))
	local steepSpeed = landSpeed * 0.80
	local maxSpeed = math.max(landSpeed, waterSpeed, indoorSpeed, 1.0)
	local dismountPen = (landSpeed > indoorSpeed + 1.5) and 1.2 or 0.0
	local polys = idx.polys

	local cfg = (_G.PluribusHive and _G.PluribusHive.GetConfig and _G.PluribusHive:GetConfig()) or {}
	local allowDeathskip = (cfg.navAllowDeathskip == true)
	local deathskipMinSaveSec = math.max(900, tonumber(cfg.navDeathskipMinSaveSec) or 900) -- At least 15 minutes saved
	local fallState = self:GetPlayerFallSurvivalState()

	local function SpeedForSurf(surf)
		if surf == 1 then return waterSpeed end
		if surf == 3 then return indoorSpeed end
		if surf == 2 then return steepSpeed end
		return landSpeed
	end

	-- O(1) Convex Straight-Line Fast Path
	if startIdx == goalIdx and startInside and goalInside then
		local hitStatic = pf and pf:SegmentHitsBarrier(cz, sx, sy, dx, dy)
		local hitObs = self:SegmentHitsSessionObstacle(cz, sx, sy, dx, dy)
		if not hitStatic and not hitObs then
			local surf = polys[startIdx][1] or 0
			local dYds = self:DistanceYards(cz, sx, sy, dx, dy)
			local spd = SpeedForSurf(surf)
			local eta = math.max(1, math.floor(dYds / spd + 0.5))
			return {
				{
					label = (opts and opts.destName) or cz,
					zone = cz,
					x = dx,
					y = dy,
					mode = (surf == 1) and "water" or ((surf == 3) and "indoor" or ((surf == 2) and "up" or "road")),
					isRoad = false,
					isNavMesh = true,
					indoor = (surf == 3),
					z = polys[startIdx][4],
					distYards = math.floor(dYds),
					etaSec = eta,
				},
			}, eta
		end
	end

	-- Reusable Binary Min-Heap Polygon A* pass (run once without deathskips, optionally a second pass with deathskips)
	local function RunPolyAStar(permitDeathskip)
		local GOAL_NODE = 0
		local heapN, heapId, heapF = 0, {}, {}

		local gScore = { [startIdx] = 0 }
		local entryX = { [startIdx] = sx }
		local entryY = { [startIdx] = sy }
		local cameFrom = {}
		local cameEdge = {}
		local usedDSNode = {}
		local closed = {}

		heapN = PolyHeapPush(heapId, heapF, heapN, startIdx, self:DistanceYards(cz, sx, sy, dx, dy) / maxSpeed)

		local found = false
		local expansions = 0
		while heapN > 0 and expansions < 3200 do
			local cur
			cur, heapN = PolyHeapPop(heapId, heapF, heapN)
			if not cur then break end
			if cur == GOAL_NODE then
				found = true
				break
			end
			if not closed[cur] then
				closed[cur] = true
				expansions = expansions + 1
				local gCur = gScore[cur] or 1e12
				local ex, ey = entryX[cur] or sx, entryY[cur] or sy
				local curSurf = polys[cur][1] or 0
				local curSpd = SpeedForSurf(curSurf)

				if cur == goalIdx then
					local dEnd = self:DistanceYards(cz, ex, ey, dx, dy)
					local pen = self:SegmentHitsSessionObstacle(cz, ex, ey, dx, dy) and 25.0 or 1.0
					local altGoal = gCur + (dEnd / curSpd) * pen
					if altGoal < (gScore[GOAL_NODE] or 1e12) then
						gScore[GOAL_NODE] = altGoal
						cameFrom[GOAL_NODE] = cur
						heapN = PolyHeapPush(heapId, heapF, heapN, GOAL_NODE, altGoal)
					end
				end

				for _, edge in ipairs(idx.adj[cur] or {}) do
					local nxt = edge.to
					if not closed[nxt] then
						local nxtSurf = polys[nxt][1] or 0
						local eDir = edge.dir or 0
						local dropExtraPen = 0.0
						local edgeIsDS = false
						local canTraverse = true

						if eDir > 0 then
							local fallDmg = self:EstimateFallDamagePct(edge.dropYds or 0, nxtSurf, fallState)
							local maxSafeDmg = math.max(0, (fallState.hpPct or 100) - (fallState.safetyMarginPct or 22))
							local isLethalOrUnsafe = (eDir == 2) or (fallDmg > maxSafeDmg)
							if isLethalOrUnsafe then
								if not permitDeathskip then
									canTraverse = false
								else
									edgeIsDS = true
									dropExtraPen = 120.0 -- Spirit/corpse-run cost
								end
							elseif fallDmg > 0 then
								-- Account for HP recovery / caution proportional to fall damage
								dropExtraPen = (fallDmg / 100.0) * 6.0
							end
						end

						if canTraverse then
							local dStep = self:DistanceYards(cz, ex, ey, edge.mx, edge.my)
							local pen = self:SegmentHitsSessionObstacle(cz, ex, ey, edge.mx, edge.my) and 25.0 or 1.0
							local transPen = ((curSurf == 1) ~= (nxtSurf == 1)) and 0.35 or 0.0
							if curSurf ~= 3 and nxtSurf == 3 then
								transPen = transPen + dismountPen
							elseif curSurf == 3 and nxtSurf ~= 3 and dismountPen > 0 then
								transPen = transPen + 1.5
							end
							local altG = gCur + (dStep / curSpd) * pen + transPen + dropExtraPen
							if altG < (gScore[nxt] or 1e12) then
								gScore[nxt] = altG
								entryX[nxt] = edge.mx
								entryY[nxt] = edge.my
								cameFrom[nxt] = cur
								cameEdge[nxt] = edge
								usedDSNode[nxt] = edgeIsDS
								local hRem = self:DistanceYards(cz, edge.mx, edge.my, dx, dy) / maxSpeed
								heapN = PolyHeapPush(heapId, heapF, heapN, nxt, altG + hRem)
							end
						end
					end
				end
			end
		end

		if not found then return nil end

		local corridor = {}
		local edgesSeq = {}
		local anyDS = false
		local c = cameFrom[GOAL_NODE]
		while c do
			table.insert(corridor, 1, c)
			if c == startIdx then break end
			if usedDSNode[c] then anyDS = true end
			table.insert(edgesSeq, 1, cameEdge[c])
			c = cameFrom[c]
		end
		if #corridor == 0 then return nil end
		return { corridor = corridor, edgesSeq = edgesSeq, eta = gScore[GOAL_NODE] or 0, usedDeathskip = anyDS }
	end

	local normalRes = RunPolyAStar(false)
	local chosen = normalRes
	if allowDeathskip then
		local dsRes = RunPolyAStar(true)
		if dsRes and dsRes.usedDeathskip then
			-- Only allow Deathskip if no normal path exists OR it saves >= 15-20 minutes!
			if (not normalRes) or ((normalRes.eta - dsRes.eta) >= deathskipMinSaveSec) then
				chosen = dsRes
			end
		end
	end
	if not chosen then return nil end

	local corridor = chosen.corridor
	local edgesSeq = chosen.edgesSeq

	-- Build oriented portals using Convex Centroid Orientation Theorem + Human Steering Clearance ("Aufweichen")
	local cornerMarginYds = (opts and tonumber(opts.cornerMarginYards)) or 5.5
	local portals = { { sx, sy, sx, sy, nil } }
	for k = 1, #edgesSeq do
		local fromPoly = polys[corridor[k]]
		local edge = edgesSeq[k]
		local ax, ay, bx, by = edge.ax, edge.ay, edge.bx, edge.by
		local cx, cy = fromPoly[2] or ax, fromPoly[3] or ay
		if TriArea2(cx, cy, ax, ay, bx, by) < 0 then
			ax, ay, bx, by = bx, by, ax, ay
		end
		if cornerMarginYds > 0 then
			local edgeLen = self:DistanceYards(cz, ax, ay, bx, by)
			if edgeLen > 2.0 then
				local insetFrac = math.min(0.22, cornerMarginYds / edgeLen)
				local dax, day = bx - ax, by - ay
				ax = ax + dax * insetFrac
				ay = ay + day * insetFrac
				bx = bx - dax * insetFrac
				by = by - day * insetFrac
			end
		end
		table.insert(portals, { ax, ay, bx, by, edge })
	end
	table.insert(portals, { dx, dy, dx, dy, nil })

	-- Simple Stupid Funnel Algorithm (SSFA) string-pulling through convex polygon portals
	local waypoints = { { x = sx, y = sy, portalIdx = 1 } }
	local apexX, apexY = sx, sy
	local leftX, leftY = sx, sy
	local rightX, rightY = sx, sy
	local apexIdx, leftIdx, rightIdx = 1, 1, 1

	local i = 2
	local nPortals = #portals
	local guard = 0
	while i <= nPortals and guard < nPortals * 6 do
		guard = guard + 1
		local pt = portals[i]
		local pLeftX, pLeftY, pRightX, pRightY = pt[1], pt[2], pt[3], pt[4]
		local restarted = false

		if TriArea2(apexX, apexY, rightX, rightY, pRightX, pRightY) <= 0.0 then
			if PointsAlmostEqual(apexX, apexY, rightX, rightY) or TriArea2(apexX, apexY, leftX, leftY, pRightX, pRightY) > 0.0 then
				rightX, rightY = pRightX, pRightY
				rightIdx = i
			else
				local lastWp = waypoints[#waypoints]
				if not PointsAlmostEqual(lastWp.x, lastWp.y, leftX, leftY) then
					table.insert(waypoints, { x = leftX, y = leftY, portalIdx = leftIdx })
				end
				apexX, apexY = leftX, leftY
				apexIdx = leftIdx
				leftX, leftY = apexX, apexY
				rightX, rightY = apexX, apexY
				leftIdx, rightIdx = apexIdx, apexIdx
				i = apexIdx + 1
				restarted = true
			end
		end

		if not restarted then
			if TriArea2(apexX, apexY, leftX, leftY, pLeftX, pLeftY) >= 0.0 then
				if PointsAlmostEqual(apexX, apexY, leftX, leftY) or TriArea2(apexX, apexY, rightX, rightY, pLeftX, pLeftY) < 0.0 then
					leftX, leftY = pLeftX, pLeftY
					leftIdx = i
				else
					local lastWp = waypoints[#waypoints]
					if not PointsAlmostEqual(lastWp.x, lastWp.y, rightX, rightY) then
						table.insert(waypoints, { x = rightX, y = rightY, portalIdx = rightIdx })
					end
					apexX, apexY = rightX, rightY
					apexIdx = rightIdx
					leftX, leftY = apexX, apexY
					rightX, rightY = apexX, apexY
					leftIdx, rightIdx = apexIdx, apexIdx
					i = apexIdx + 1
					restarted = true
				end
			end
		end

		if not restarted then
			i = i + 1
		end
	end

	local lastWp = waypoints[#waypoints]
	if not PointsAlmostEqual(lastWp.x, lastWp.y, dx, dy) then
		table.insert(waypoints, { x = dx, y = dy, portalIdx = nPortals })
	end
	if #waypoints < 2 then return nil end

	-- Convert taut Funnel waypoints into speed-accurate navigation legs with rich surface/elevation/drop-off tags
	local legs = {}
	local totalEta = 0
	local prevX, prevY = sx, sy
	local prevZ = polys[startIdx] and polys[startIdx][4] or nil
	local prevPortalIdx = 1

	for w = 2, #waypoints do
		local wp = waypoints[w]
		local curPortalIdx = wp.portalIdx or nPortals
		local dYds = self:DistanceYards(cz, prevX, prevY, wp.x, wp.y)
		if dYds >= 4 or w == #waypoints then
			local midX, midY = (prevX + wp.x) * 0.5, (prevY + wp.y) * 0.5
			local midPoly = self:FindContainingPoly(cz, midX, midY, prevZ)
			local surf = (midPoly and polys[midPoly] and polys[midPoly][1]) or 0
			local midZ = (midPoly and polys[midPoly] and polys[midPoly][4]) or prevZ
			local zDelta = (prevZ and midZ) and (midZ - prevZ) or 0

			-- Check if any portal crossed in this leg was a one-way cliff drop-off or deathskip
			local crossedDropDir, crossedDropYds, crossedTargetSurf = 0, 0, surf
			for pIdx = prevPortalIdx, math.min(curPortalIdx, nPortals) do
				local pe = portals[pIdx] and portals[pIdx][5]
				if pe and (pe.dir or 0) > crossedDropDir then
					crossedDropDir = pe.dir or 0
					crossedDropYds = pe.dropYds or 0
					crossedTargetSurf = (polys[pe.to] and polys[pe.to][1]) or surf
				end
			end

			local fallDmgPct = (crossedDropDir > 0) and self:EstimateFallDamagePct(crossedDropYds, crossedTargetSurf, fallState) or 0
			local isDeathskip = (crossedDropDir == 2) or (crossedDropDir == 1 and fallDmgPct > math.max(0, (fallState.hpPct or 100) - (fallState.safetyMarginPct or 22)))
			local isDropOff = (crossedDropDir == 1 and not isDeathskip)
			local isWater = (surf == 1)
			local isIndoor = (surf == 3)

			local spd = SpeedForSurf(surf)
			local legEta = math.max(1, math.floor(dYds / spd + 0.5))
			if isDeathskip then legEta = legEta + 120 end

			local legMode, lbl
			if isDeathskip then
				legMode = "deathskip"
				lbl = string.format("Deathskip-Klippe (-%d yds)", math.floor(crossedDropYds + 0.5))
			elseif isDropOff then
				legMode = "down"
				if fallDmgPct > 0 then
					lbl = string.format("Klippe runter (~%d yds, -%d%% HP)", math.floor(crossedDropYds + 0.5), math.floor(fallDmgPct + 0.5))
				else
					lbl = string.format("Sicher runterspringen (~%d yds)", math.floor(crossedDropYds + 0.5))
				end
			elseif isWater then
				legMode = "water"
				lbl = (w == #waypoints) and ((opts and opts.destName) or "Schwimmen") or "Schwimmen"
			elseif isIndoor then
				legMode = "indoor"
				if zDelta >= 3 then
					lbl = "Innen · Treppe hoch"
				elseif zDelta <= -3 then
					lbl = "Innen · Treppe runter"
				else
					lbl = (w == #waypoints) and ((opts and opts.destName) or "Innenraum") or "Innenraum / Höhle"
				end
			elseif zDelta <= -4.5 then
				legMode = "down"
				lbl = (w == #waypoints) and ((opts and opts.destName) or "Bergab") or "Bergab"
			elseif zDelta >= 4.5 or surf == 2 then
				legMode = "up"
				lbl = (w == #waypoints) and ((opts and opts.destName) or "Bergauf") or "Bergauf / Steilhang"
			else
				legMode = "road"
				lbl = (w == #waypoints) and ((opts and opts.destName) or cz) or ("Draußen · Weg #" .. (w - 1))
			end

			table.insert(legs, {
				label = lbl,
				zone = cz,
				x = math.floor(wp.x * 100 + 0.5) / 100,
				y = math.floor(wp.y * 100 + 0.5) / 100,
				mode = legMode,
				isRoad = false,
				isNavMesh = true,
				indoor = isIndoor,
				z = midZ,
				zDelta = zDelta,
				dropYds = crossedDropYds,
				fallDmgPct = fallDmgPct,
				isDeathskip = isDeathskip,
				distYards = math.floor(dYds),
				etaSec = legEta,
			})
			totalEta = totalEta + legEta
			prevX, prevY, prevZ = wp.x, wp.y, midZ
			prevPortalIdx = curPortalIdx
		end
	end

	if #legs == 0 then return nil end
	return legs, totalEta
end

function PluribusHiveTerrainMesh:GetBackendStatus()
	local pf = _G.PluribusHivePathfinder
	local roadNodes, barrierCount = 0, 0
	if pf and pf.ZONE_ROADS then
		for _, rd in pairs(pf.ZONE_ROADS) do
			for _ in pairs(rd.nodes or {}) do roadNodes = roadNodes + 1 end
		end
	end
	if pf and pf.ZONE_BARRIERS then
		for _, bl in pairs(pf.ZONE_BARRIERS) do barrierCount = barrierCount + #bl end
	end
	local macroNodes = 0
	if pf and pf.NODES then
		for _ in pairs(pf.NODES) do macroNodes = macroNodes + 1 end
	end
	local learnedCells, learnedEdges, indoorCells = 0, 0, 0
	local mdb = self:GetMeshDB()
	for _, zm in pairs(mdb or {}) do
		learnedCells = learnedCells + (zm.cellCount or 0)
		learnedEdges = learnedEdges + (zm.edgeCount or 0)
		indoorCells = indoorCells + (zm.indoorCount or 0)
	end
	local extractedZones, extractedPolys, extractedPortals = 0, 0, 0
	local extractedSource = "none"
	local navTbl = self:GetExtractedNavMeshTable()
	if navTbl then
		if navTbl._meta and navTbl._meta.source then
			extractedSource = tostring(navTbl._meta.source)
		end
		for k, zd in pairs(navTbl) do
			if k ~= "_meta" and type(zd) == "table" and type(zd.p) == "table" and #zd.p > 0 then
				extractedZones = extractedZones + 1
				extractedPolys = extractedPolys + #zd.p
				extractedPortals = extractedPortals + (zd.a and #zd.a or 0)
			end
		end
	end
	local spf = self:DetectSPF()
	return {
		macroNodes = macroNodes,
		staticRoadNodes = roadNodes,
		totalStaticNodes = macroNodes + roadNodes,
		staticBarriers = barrierCount,
		learnedCells = learnedCells,
		learnedEdges = learnedEdges,
		indoorCells = indoorCells,
		extractedNavZones = extractedZones,
		extractedNavPolys = extractedPolys,
		extractedNavPortals = extractedPortals,
		extractedNavNodes = extractedPolys, -- backward-compatible alias
		extractedNavEdges = extractedPortals,
		extractedNavSource = extractedSource,
		cellSizePct = MESH_CELL_SIZE,
		spfInstalled = spf.installed,
		spfLoaded = spf.loaded,
		spfMode = spf.mode,
		spfEnabled = self:IsSPFBridgeEnabled(),
	}
end

-- ============================================================================
-- RUNTIME STUCK / OBSTACLE WALL-BUMP DETECTOR (AUTO-REROUTE AROUND WALLS!)
-- ============================================================================
function PluribusHiveTerrainMesh:AddSessionObstacle(zoneName, px, py, facingRad, label)
	local pf = _G.PluribusHivePathfinder
	local cz = (pf and pf.CanonicalZone and pf:CanonicalZone(zoneName)) or tostring(zoneName or "")
	if cz == "" then return end
	self.sessionObstacles[cz] = self.sessionObstacles[cz] or {}
	local list = self.sessionObstacles[cz]

	-- Place a short perpendicular barrier segment ~1.2% in front of the player along their blocked heading
	local dirX = -math.sin(facingRad or 0)
	local dirY = -math.cos(facingRad or 0)
	local cx = px + dirX * 1.1
	local cy = py + dirY * 1.1
	local perpX = -dirY * 1.6
	local perpY = dirX * 1.6

	table.insert(list, {
		x1 = cx - perpX,
		y1 = cy - perpY,
		x2 = cx + perpX,
		y2 = cy + perpY,
		label = label or "Erkanntes Hindernis",
		expiresAt = time() + 600,
	})
	while #list > 24 do table.remove(list, 1) end
end

function PluribusHiveTerrainMesh:SegmentHitsSessionObstacle(zoneName, x1, y1, x2, y2)
	local pf = _G.PluribusHivePathfinder
	if not pf then return false, nil end
	local cz = pf:CanonicalZone(zoneName)
	local list = self.sessionObstacles[cz]
	if not list or #list == 0 then return false, nil end
	local now = time()
	for i = #list, 1, -1 do
		local ob = list[i]
		if ob.expiresAt and ob.expiresAt < now then
			table.remove(list, i)
		elseif pf:SegmentsIntersect(x1, y1, x2, y2, ob.x1, ob.y1, ob.x2, ob.y2) then
			return true, ob.label
		end
	end
	return false, nil
end

function PluribusHiveTerrainMesh:SegmentBlocked(zoneName, x1, y1, x2, y2)
	local pf = _G.PluribusHivePathfinder
	if not pf then return false, nil end
	local hitStatic, reasonStatic = pf:SegmentHitsBarrier(zoneName, x1, y1, x2, y2)
	if hitStatic then return true, reasonStatic end
	local hitObs, reasonObs = self:SegmentHitsSessionObstacle(zoneName, x1, y1, x2, y2)
	if hitObs then return true, reasonObs end
	return self:IsExtractedSegmentBlocked(zoneName, x1, y1, x2, y2)
end

-- ============================================================================
-- TURN-BY-TURN NATIVE WOW WAYPOINT SYNC (C_Map.SetUserWaypoint + C_SuperTrack)
-- ============================================================================
function PluribusHiveTerrainMesh:SyncNativeWaypointToActiveLeg(leg)
	-- Never overwrite Blizzard's native group-visible UserWaypoint unless user explicitly opts in!
	local cfg = (_G.PluribusHive and _G.PluribusHive.GetConfig and _G.PluribusHive:GetConfig()) or nil
	if not (cfg and cfg.syncNativeBlizzardWaypoint == true) then return false end
	if not leg or not leg.x or not leg.y then return false end
	if not (C_Map and C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates) then
		return false
	end

	local pf = _G.PluribusHivePathfinder
	local curZone = pf and pf:CanonicalZone((GetRealZoneText and GetRealZoneText()) or "") or ""
	local legZone = pf and pf:CanonicalZone(leg.zone or "") or ""
	if curZone == "" or legZone == "" or curZone ~= legZone then
		return false
	end

	local mapID = 0
	if C_Map.GetBestMapForUnit then
		local okM, mid = pcall(C_Map.GetBestMapForUnit, "player")
		if okM and mid and mid > 0 then mapID = mid end
	end
	if mapID <= 0 then return false end

	local key = string.format("%d:%.1f:%.1f", mapID, leg.x, leg.y)
	if self.lastNativeSyncKey == key then return true end
	self.lastNativeSyncKey = key

	pcall(function()
		C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, leg.x / 100, leg.y / 100))
		if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
			C_SuperTrack.SetSuperTrackedUserWaypoint(true)
		end
	end)
	return true
end

-- ============================================================================
-- HYBRID TERRAIN-AWARE INTRA-ZONE NAVMESH ROUTER (ROADS + MESH + MAP LINKS)
-- ============================================================================
function PluribusHiveTerrainMesh:ComputeTerrainPath(zone, sx, sy, dx, dy, speeds, opts)
	opts = opts or {}
	local pf = _G.PluribusHivePathfinder
	if not pf then return nil end

	local cz = pf:CanonicalZone(zone)
	local landSpeed = (speeds and speeds.landSpeed) or 7.0
	local waterSpeed = (speeds and speeds.waterSpeed) or 4.72
	local directDist = self:DistanceYards(cz, sx, sy, dx, dy)
	local directBlocked, blockedBy = self:SegmentBlocked(cz, sx, sy, dx, dy)

	-- Optional High-Resolution ShortestPathForever (SPF) Bridge (when SPF is installed & exposes path solver)
	if directDist > 45 and not opts.skipSPF then
		local spfLegs, spfEta = self:QuerySPFPath(cz, sx, sy, dx, dy, speeds, opts)
		if spfLegs and #spfLegs > 0 then
			return spfLegs, spfEta, (directBlocked == true), blockedBy
		end
	end

	local roadNet = pf.ZONE_ROADS and pf.ZONE_ROADS[cz]
	local zoneMesh = self:GetZoneMesh(cz, false)
	local internalNodes = self:ScanInternalMapWaypoints(opts.mapID, cz)
	local extractedNav = self:GetExtractedNavMesh(cz)

	local hasMesh = zoneMesh and (zoneMesh.edgeCount or 0) > 0
	local hasInternal = internalNodes and #internalNodes > 0
	local hasExtractedNav = (extractedNav and type(extractedNav.p) == "table" and #extractedNav.p > 0) and true or false

	-- Convex Polygon NavMesh + Speed-Aware Polygon A* + SSFA Funnel!
	-- Automatically accounts for live Mount/Run/Travel speed vs Swim/Aquatic speed vs Steep slopes,
	-- and emits guaranteed straight lines inside every convex polygon.
	local polyLegs, polyEta = nil, nil
	if hasExtractedNav then
		polyLegs, polyEta = self:ComputeConvexPolyPath(cz, sx, sy, dx, dy, speeds, opts)
		-- Fast return when no static road network exists, or for short/medium stretches where the taut Funnel path is exact
		if polyLegs and #polyLegs > 0 and (not roadNet or directDist <= 220 or #polyLegs == 1) then
			return polyLegs, polyEta, (directBlocked == true), blockedBy
		end
	end

	-- Very short completely unobstructed stretch (< 75 yds): direct walk to destination
	if (not roadNet and not hasMesh and not hasInternal and not hasExtractedNav) or (directDist <= 75 and not directBlocked) then
		local eta = math.max(1, math.floor(directDist / landSpeed))
		return {
			{
				label = opts.destName or cz,
				zone = cz,
				x = dx,
				y = dy,
				mode = "road",
				isRoad = false,
				distYards = math.floor(directDist),
				etaSec = eta,
			},
		}, eta, false, nil
	end

	-- Assemble unified multi-layer zone navmesh:
	--   Layer A: Built-in Roads, Bridges, Gates, Elevators, Caves, Tunnels & Mountain Passes (0.68x cost)
	--   Layer B: Verified Walkable 0.8% Breadcrumb Mesh (indoor/outdoor-separated, guild-synced) (0.82x cost)
	--   Layer C: Game-Internal MapLinks / AreaPOIs / TaxiNodes (auto-bridged unobstructed)
	--   Layer D: Unverified Off-Road Fallback (1.55x cost, 35.0x blocked through walls/mountains!)
	local startIndoor = (IsIndoors and IsIndoors()) and true or false
	local pts = {
		__START__ = { x = sx, y = sy, label = "Start", layer = "end", indoor = startIndoor },
		__END__   = { x = dx, y = dy, label = opts.destName or cz, layer = "end", indoor = opts.destIndoor == true },
	}
	local allNodeIds = {}

	if roadNet and roadNet.nodes then
		for rid, rn in pairs(roadNet.nodes) do
			local nid = "r:" .. tostring(rid)
			pts[nid] = { x = rn.x, y = rn.y, label = rn.label or rid, layer = "road", indoor = rn.indoor == true }
			table.insert(allNodeIds, nid)
		end
	end

	if hasMesh and zoneMesh.cells then
		for ck, cell in pairs(zoneMesh.cells) do
			local nid = "m:" .. tostring(ck)
			local lbl = (cell.subzone and cell.subzone ~= "")
				and ((cell.indoor and "Innen: " or "Pfad: ") .. cell.subzone)
				or (cell.indoor and ("Innenraum (" .. cz .. ")") or ("Pfad (" .. cz .. ")"))
			pts[nid] = { x = cell.x, y = cell.y, label = lbl, layer = "mesh", surface = cell.surface, indoor = cell.indoor == true }
			table.insert(allNodeIds, nid)
		end
	end

	if hasInternal then
		for _, inNode in ipairs(internalNodes) do
			local nid = "i:" .. tostring(inNode.id)
			pts[nid] = { x = inNode.x, y = inNode.y, label = inNode.label, layer = "internal" }
			table.insert(allNodeIds, nid)
		end
	end

	local adj = {}
	local function AddLocalEdge(u, v, cost, mode, isRoad, distYds)
		adj[u] = adj[u] or {}
		table.insert(adj[u], { to = v, cost = cost, mode = mode or "road", isRoad = isRoad == true, distYds = distYds })
	end

	local ROAD_MULT = 0.68
	local MESH_MULT = 0.82
	local OFFROAD_MULT = 1.55
	local BARRIER_PENALTY = 35.0

	-- 1. Primary Road Network edges (guaranteed passable corridors, strongly preferred!)
	if roadNet and roadNet.edges then
		for _, e in ipairs(roadNet.edges) do
			local u, v = "r:" .. tostring(e[1]), "r:" .. tostring(e[2])
			if pts[u] and pts[v] then
				local d = self:DistanceYards(cz, pts[u].x, pts[u].y, pts[v].x, pts[v].y)
				local hitObs = self:SegmentHitsSessionObstacle(cz, pts[u].x, pts[u].y, pts[v].x, pts[v].y)
				local cost = (d / landSpeed) * (hitObs and BARRIER_PENALTY or ROAD_MULT)
				AddLocalEdge(u, v, cost, "road", true, d)
				AddLocalEdge(v, u, cost, "road", true, d)
			end
		end
	end

	-- 2. Verified Walkable Breadcrumb NavMesh edges (learned from real movement & guild sync!)
	if hasMesh and zoneMesh.edges then
		for _, me in pairs(zoneMesh.edges) do
			local u, v = "m:" .. tostring(me.a), "m:" .. tostring(me.b)
			if pts[u] and pts[v] then
				local d = self:DistanceYards(cz, pts[u].x, pts[u].y, pts[v].x, pts[v].y)
				local hit = self:SegmentBlocked(cz, pts[u].x, pts[u].y, pts[v].x, pts[v].y)
				local isWater = (me.surface == "water")
				local spd = isWater and waterSpeed or landSpeed
				local confBonus = (me.hits and me.hits >= 3) and 0.94 or 1.0
				local cost = (d / spd) * (hit and BARRIER_PENALTY or (MESH_MULT * confBonus))
				AddLocalEdge(u, v, cost, isWater and "water" or "road", not isWater, d)
				AddLocalEdge(v, u, cost, isWater and "water" or "road", not isWater, d)
			end
		end
	end

	-- 3. Stitch Breadcrumb Mesh & Game-Internal MapLink/POI nodes onto nearby unobstructed Road nodes
	if (hasMesh or hasInternal) and roadNet and roadNet.nodes then
		local roadIds = {}
		for rid in pairs(roadNet.nodes) do table.insert(roadIds, "r:" .. tostring(rid)) end

		for _, nid in ipairs(allNodeIds) do
			local np = pts[nid]
			if np.layer == "mesh" or np.layer == "internal" then
				local bestR, bestD = nil, 480
				for _, rid in ipairs(roadIds) do
					local rp = pts[rid]
					local d = self:DistanceYards(cz, np.x, np.y, rp.x, rp.y)
					if d < bestD and not self:SegmentBlocked(cz, np.x, np.y, rp.x, rp.y) then
						bestD = d
						bestR = rid
					end
				end
				if bestR then
					local cost = (bestD / landSpeed) * 1.08
					AddLocalEdge(nid, bestR, cost, "road", false, bestD)
					AddLocalEdge(bestR, nid, cost, "road", false, bestD)
				end
			end
		end
	end

	-- 4. Connect __START__ and __END__ to unobstructed road/mesh/internal nodes (strictly penalizing barriers & indoor wall-bleeding!)
	local WALL_LAYER_PENALTY = 6.5
	for _, nid in ipairs(allNodeIds) do
		local np = pts[nid]
		local ds = self:DistanceYards(cz, sx, sy, np.x, np.y)
		if np.layer == "road" or np.layer == "internal" or ds <= 650 then
			local sHit = self:SegmentBlocked(cz, sx, sy, np.x, np.y)
			local layerMismatch = (np.layer == "mesh" and (np.indoor == true) ~= startIndoor)
			local sMult = sHit and BARRIER_PENALTY or (layerMismatch and WALL_LAYER_PENALTY or OFFROAD_MULT)
			local sCost = (ds / landSpeed) * sMult
			AddLocalEdge("__START__", nid, sCost, "road", false, ds)
		end

		local de = self:DistanceYards(cz, np.x, np.y, dx, dy)
		if np.layer == "road" or np.layer == "internal" or de <= 650 then
			local eHit = self:SegmentBlocked(cz, np.x, np.y, dx, dy)
			local eCost = (de / landSpeed) * (eHit and BARRIER_PENALTY or OFFROAD_MULT)
			AddLocalEdge(nid, "__END__", eCost, "road", false, de)
		end
	end

	-- 5. Direct __START__ -> __END__ off-road link (ONLY viable when clear of barriers AND shorter than road!)
	local directCost = (directDist / landSpeed) * (directBlocked and BARRIER_PENALTY or OFFROAD_MULT)
	AddLocalEdge("__START__", "__END__", directCost, "road", false, directDist)

	-- 6. A* Search over unified zone terrain navmesh (admissible heuristic = dist / (landSpeed / ROAD_MULT))
	local minCostPerYard = ROAD_MULT / math.max(landSpeed, waterSpeed, 1)
	local gScore = { __START__ = 0 }
	local fScore = { __START__ = directDist * minCostPerYard }
	local prev = {}
	local open = { __START__ = true }
	local closed = {}

	while true do
		local cur, bestF = nil, 1e12
		for id in pairs(open) do
			local fv = fScore[id] or 1e12
			if fv < bestF then
				bestF = fv
				cur = id
			end
		end
		if not cur or cur == "__END__" then break end
		open[cur] = nil
		closed[cur] = true

		local gCur = gScore[cur] or 1e12
		for _, edge in ipairs(adj[cur] or {}) do
			if not closed[edge.to] then
				local altG = gCur + edge.cost
				if altG < (gScore[edge.to] or 1e12) then
					gScore[edge.to] = altG
					local tp = pts[edge.to]
					local hRem = tp and (self:DistanceYards(cz, tp.x, tp.y, dx, dy) * minCostPerYard) or 0
					fScore[edge.to] = altG + hRem
					prev[edge.to] = { node = cur, edge = edge }
					open[edge.to] = true
				end
			end
		end
	end

	-- If the Convex Polygon + SSFA Funnel path avoids a cliff that the road graph couldn't bypass cleanly,
	-- OR yields a genuinely faster travel time (e.g., Aquatic Form / Swim Speed across water or clean open terrain),
	-- prefer the exact Convex Polygon Funnel path!
	if polyLegs and #polyLegs > 0 then
		local roadBlockedPenalty = (gScore["__END__"] or 1e12) >= ((directDist / landSpeed) * (BARRIER_PENALTY * 0.65))
		if roadBlockedPenalty then
			return polyLegs, polyEta, true, blockedBy
		end
	end

	-- Reconstruct multi-waypoint terrain sequence
	local rawSeq = {}
	local cur = "__END__"
	while cur and cur ~= "__START__" do
		table.insert(rawSeq, 1, { id = cur, via = prev[cur] and prev[cur].edge or nil })
		cur = prev[cur] and prev[cur].node or nil
	end

	-- Collinear / dense-mesh waypoint smoothing (keeps every road corner & barrier turn, removes micro-stutter on straight mesh cells!)
	local seq = {}
	for i, step in ipairs(rawSeq) do
		local p = pts[step.id]
		if p then
			local prevStep = seq[#seq]
			local nextStep = rawSeq[i + 1]
			local keep = true
			if prevStep and nextStep and (p.layer == "mesh" or p.layer == "navmesh") then
				local pp = pts[prevStep.id]
				local np = pts[nextStep.id]
				if pp and np and (pp.layer == "mesh" or pp.layer == "navmesh") and (np.layer == "mesh" or np.layer == "navmesh") then
					local dSkip = self:DistanceYards(cz, pp.x, pp.y, np.x, np.y)
					if dSkip <= 180 and not self:SegmentBlocked(cz, pp.x, pp.y, np.x, np.y) then
						local vx1, vy1 = p.x - pp.x, p.y - pp.y
						local vx2, vy2 = np.x - p.x, np.y - p.y
						local l1 = math.sqrt(vx1 * vx1 + vy1 * vy1)
						local l2 = math.sqrt(vx2 * vx2 + vy2 * vy2)
						if l1 > 0.01 and l2 > 0.01 then
							local dot = (vx1 * vx2 + vy1 * vy2) / (l1 * l2)
							if dot > 0.96 then keep = false end
						end
					end
				end
			end
			if keep then table.insert(seq, step) end
		end
	end

	local legs = {}
	local totalEta = 0
	local lastX, lastY = sx, sy
	for i, step in ipairs(seq) do
		local p = pts[step.id]
		if p then
			local dYds = self:DistanceYards(cz, lastX, lastY, p.x, p.y)
			local isWater = (step.via and step.via.mode == "water")
			local legEta = math.max(1, math.floor(dYds / (isWater and waterSpeed or landSpeed)))
			if not (i == 1 and step.id ~= "__END__" and dYds < 32) then
				table.insert(legs, {
					label = p.label,
					zone = cz,
					x = p.x,
					y = p.y,
					mode = isWater and "water" or "road",
					isRoad = (p.layer == "road" or (step.via and step.via.isRoad)) == true,
					isMesh = (p.layer == "mesh") == true,
					isNavMesh = (p.layer == "navmesh") == true,
					distYards = math.floor(dYds),
					etaSec = legEta,
				})
				totalEta = totalEta + legEta
				lastX, lastY = p.x, p.y
			end
		end
	end

	if #legs == 0 then
		local eta = math.max(1, math.floor(directDist / landSpeed))
		legs = {
			{
				label = opts.destName or cz,
				zone = cz,
				x = dx,
				y = dy,
				mode = "road",
				distYards = math.floor(directDist),
				etaSec = eta,
			},
		}
		totalEta = eta
	end

	-- If the speed-aware Convex Polygon + SSFA Funnel route genuinely beats the road graph's real travel time
	-- by >= 10% (e.g., Aquatic Form / Swim Speed crossing water or Epic Mount cutting across open convex plains),
	-- prefer the taut Convex Polygon Funnel route!
	if polyLegs and #polyLegs > 0 and polyEta and polyEta < (totalEta * 0.90) then
		return polyLegs, polyEta, (directBlocked == true), blockedBy
	end

	return legs, totalEta, (directBlocked == true), blockedBy
end

-- ============================================================================
-- LIVE PLAYER MOVEMENT TRACKER (WALKABLE MESH RECORDER + STUCK/OFF-ROUTE CHECK)
-- ============================================================================
function PluribusHiveTerrainMesh:PollPlayerTerrain()
	local pf = _G.PluribusHivePathfinder
	if not pf then return end
	if IsInInstance then
		local inInst = IsInInstance()
		if inInst then
			self.lastCell = nil
			return
		end
	end
	if (UnitOnTaxi and UnitOnTaxi("player")) or (UnitIsDeadOrGhost and UnitIsDeadOrGhost("player")) or (IsFalling and IsFalling()) then
		self.lastCell = nil
		self.stuckTracker = nil
		return
	end

	local curZone = pf:CanonicalZone((GetRealZoneText and GetRealZoneText()) or "")
	if curZone == "" then return end

	local px, py = 0, 0
	if _G.PluribusUtils and _G.PluribusUtils.GetUnitMapPosition then
		local ux, uy = _G.PluribusUtils:GetUnitMapPosition("player")
		if ux and uy and (ux > 0 or uy > 0) then
			px, py = ux * 100, uy * 100
		end
	end
	if px == 0 and py == 0 then return end

	local now = (GetTime and GetTime()) or 0
	local speed = (GetUnitSpeed and GetUnitSpeed("player")) or 0
	local surface = (IsSwimming and IsSwimming()) and "water" or "ground"
	local isIndoor = (IsIndoors and IsIndoors()) and true or false
	local subzone = (GetSubZoneText and GetSubZoneText()) or (GetMinimapZoneText and GetMinimapZoneText()) or ""
	local learnEnabled = not (_G.PluribusHive and _G.PluribusHive.GetConfig and _G.PluribusHive:GetConfig().navLearnMesh == false)

	-- 1. Walkable 0.8% NavMesh Breadcrumb Recorder (Indoor/Outdoor & Subzone Doorway aware!)
	if learnEnabled then
		local gx, gy, _, _, ck = QuantizeCell(px, py, isIndoor)
		local prev = self.lastCell
		if prev and prev.zone == curZone then
			local dt = now - (prev.t or 0)
			local movedYds = self:DistanceYards(curZone, prev.x, prev.y, px, py)
			if dt > 0.15 and dt <= 6.0 and movedYds <= math.max(120, dt * 45) then
				if ck ~= prev.ck then
					self:RecordWalkableEdge(curZone, prev.x, prev.y, px, py, surface, true, prev.indoor == true, isIndoor, prev.subzone, subzone)
					self.lastCell = { zone = curZone, gx = gx, gy = gy, ck = ck, x = px, y = py, t = now, surface = surface, indoor = isIndoor, subzone = subzone }
				end
			elseif movedYds > 180 or dt > 6.0 then
				-- Teleport / Hearthstone / lag spike -> reset anchor cleanly
				self.lastCell = { zone = curZone, gx = gx, gy = gy, ck = ck, x = px, y = py, t = now, surface = surface, indoor = isIndoor, subzone = subzone }
			end
		else
			self.lastCell = { zone = curZone, gx = gx, gy = gy, ck = ck, x = px, y = py, t = now, surface = surface, indoor = isIndoor, subzone = subzone }
		end
	end

	-- 2. Stuck / Wall-Bump Detection & Automatic Off-Route Re-Routing (only while actively navigating!)
	local route = pf.activeRoute
	if route and route.legs and #route.legs > 0 then
		local activeLeg = route.legs[pf.activeLegIndex or 1]
		if activeLeg and pf:CanonicalZone(activeLeg.zone) == curZone and (activeLeg.mode == "road" or activeLeg.mode == "water") then
			local legKey = string.format("%s:%.1f:%.1f", curZone, activeLeg.x or 0, activeLeg.y or 0)
			if speed > 1.5 and surface == "ground" then
				local st = self.stuckTracker
				if not st or st.legKey ~= legKey then
					self.stuckTracker = { x = px, y = py, t = now, legKey = legKey }
				elseif (now - st.t) >= 2.4 then
					local netMoved = self:DistanceYards(curZone, st.x, st.y, px, py)
					if netMoved < 6.5 and (now - (self.lastRerouteAt or 0)) >= 4.0 then
						-- Player is pushing into an unmapped wall/cliff/fence! Mark obstacle & re-route immediately!
						local facing = (GetPlayerFacing and GetPlayerFacing()) or 0
						self:AddSessionObstacle(curZone, px, py, facing, "Hindernis erkannt")
						self.lastRerouteAt = now
						self.stuckTracker = { x = px, y = py, t = now, legKey = legKey }
						pf:SetRouteTo(curZone, px, py, route.destZone or curZone, route.destX or activeLeg.x, route.destY or activeLeg.y, route.destName)
						return
					end
					self.stuckTracker = { x = px, y = py, t = now, legKey = legKey }
				end
			else
				self.stuckTracker = nil
			end

			-- Dynamic off-route re-routing if player drifted far off the planned corridor in the same zone
			if pf:CanonicalZone(route.destZone) == curZone and (now - (self.lastRerouteAt or 0)) >= 5.0 then
				local distToLeg = self:DistanceYards(curZone, px, py, activeLeg.x, activeLeg.y)
				if distToLeg > math.max(380, (activeLeg.distYards or 250) * 1.65) then
					self.lastRerouteAt = now
					pf:SetRouteTo(curZone, px, py, route.destZone, route.destX, route.destY, route.destName)
				end
			end
		end
	else
		self.stuckTracker = nil
	end
end

-- ============================================================================
-- BOOTSTRAP: MERGE ALL EXTRA ZONES INTO HIVEPATHFINDER & HOOK EVENTS
-- ============================================================================
function PluribusHiveTerrainMesh:MergeTopologyIntoPathfinder()
	local pf = _G.PluribusHivePathfinder
	if not pf then return end

	pf.ZONE_ROADS = pf.ZONE_ROADS or {}
	for zName, data in pairs(EXTRA_ZONE_ROADS) do
		if not pf.ZONE_ROADS[zName] then
			pf.ZONE_ROADS[zName] = data
		end
	end

	pf.ZONE_BARRIERS = pf.ZONE_BARRIERS or {}
	for zName, bList in pairs(EXTRA_ZONE_BARRIERS) do
		if not pf.ZONE_BARRIERS[zName] then
			pf.ZONE_BARRIERS[zName] = bList
		end
	end

	-- Merge MICRO_TOPOLOGY_ADDITIONS (elevators, caves, tunnels, city interiors, BRM, Timbermaw) into ALL zones!
	if not pf._microTopologyMerged then
		pf._microTopologyMerged = true
		for zName, add in pairs(MICRO_TOPOLOGY_ADDITIONS) do
			pf.ZONE_ROADS[zName] = pf.ZONE_ROADS[zName] or { nodes = {}, edges = {} }
			local zr = pf.ZONE_ROADS[zName]
			zr.nodes = zr.nodes or {}
			zr.edges = zr.edges or {}

			local existingIds = {}
			for nid in pairs(zr.nodes) do existingIds[#existingIds + 1] = nid end

			for nid, nd in pairs(add.nodes or {}) do
				if not zr.nodes[nid] then
					zr.nodes[nid] = nd
					-- Auto-stitch micro node to nearest unobstructed existing road node if it has no explicit link to base roads
					local bestBase, bestD = nil, 460
					for _, eid in ipairs(existingIds) do
						local en = zr.nodes[eid]
						if en then
							local d = self:DistanceYards(zName, nd.x, nd.y, en.x, en.y)
							if d < bestD and not pf:SegmentHitsBarrier(zName, nd.x, nd.y, en.x, en.y) then
								bestD = d
								bestBase = eid
							end
						end
					end
					if bestBase then
						table.insert(zr.edges, { nid, bestBase })
					end
				end
			end
			for _, e in ipairs(add.edges or {}) do
				if zr.nodes[e[1]] and zr.nodes[e[2]] then
					table.insert(zr.edges, { e[1], e[2] })
				end
			end
			if add.barriers and #add.barriers > 0 then
				pf.ZONE_BARRIERS[zName] = pf.ZONE_BARRIERS[zName] or {}
				for _, b in ipairs(add.barriers) do
					table.insert(pf.ZONE_BARRIERS[zName], b)
				end
			end
		end
	end

	pf.ZONE_CONTINENT_BOUNDS = pf.ZONE_CONTINENT_BOUNDS or {}
	for zName, b in pairs(EXTRA_CONTINENT_BOUNDS) do
		if not pf.ZONE_CONTINENT_BOUNDS[zName] then
			pf.ZONE_CONTINENT_BOUNDS[zName] = b
		end
	end

	-- Extend CanonicalZone for Alterac Mountains / Deadwind Pass / Moonglade
	if not pf._terrainAliasWrapped then
		pf._terrainAliasWrapped = true
		local origCanon = pf.CanonicalZone
		pf.CanonicalZone = function(selfPf, zoneName)
			if zoneName and zoneName ~= "" then
				local low = tostring(zoneName):lower():match("^%s*(.-)%s*$") or ""
				if EXTRA_ALIASES[low] then return EXTRA_ALIASES[low] end
			end
			return origCanon(selfPf, zoneName)
		end
	end
end

function PluribusHiveTerrainMesh:Initialize()
	if self.initialized then return end
	self.initialized = true
	self:MergeTopologyIntoPathfinder()
	self:CalibrateCurrentZoneDims()

	-- Receive guild-synced walkable terrain mesh edges over PLBHIVE (supports G=ground, W=water, P=doorway/portal)
	if PluribusHive and PluribusHive.RegisterHandler then
		PluribusHive:RegisterHandler("MESHEDGE", function(_, body)
			local zName, k1, k2, surf = tostring(body or ""):match("^([^|]+)|([^|]+)|([^|]+)|([GWP])$")
			if zName and k1 and k2 then
				PluribusHiveTerrainMesh:ImportGuildMeshEdge(zName, k1, k2, surf)
			end
		end)
	end

	local f = CreateFrame("Frame")
	for _, ev in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA" }) do
		pcall(f.RegisterEvent, f, ev)
	end
	f:SetScript("OnEvent", function()
		PluribusHiveTerrainMesh.lastCell = nil
		PluribusHiveTerrainMesh.stuckTracker = nil
		PluribusHiveTerrainMesh:CalibrateCurrentZoneDims()
		local curZone = (GetRealZoneText and GetRealZoneText()) or ""
		if curZone ~= "" then
			PluribusHiveTerrainMesh:ScanInternalMapWaypoints(nil, curZone)
		end
	end)

	local accum = 0
	f:SetScript("OnUpdate", function(_, elapsed)
		accum = accum + (elapsed or 0)
		if accum < 0.35 then return end
		accum = 0
		PluribusHiveTerrainMesh:PollPlayerTerrain()
	end)
end

-- Merge static road/barrier topology immediately at load time so even pre-Initialize calls see ALL 40+ zones!
PluribusHiveTerrainMesh:MergeTopologyIntoPathfinder()

return PluribusHiveTerrainMesh
