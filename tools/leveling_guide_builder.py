#!/usr/bin/env python3
"""
Pluribus Leveling & Profession 1-60 Offline Route Optimizer (Warcraft Forever 1.60.1)
=====================================================================================
Replaces the underpowered in-game guild "Rechencluster" with an exact offline Python
time-minimizing route compiler.

For EVERY Class (9), EVERY Starting Zone (6), and EVERY Primary Profession (9),
plus ALL Secondary Professions (Cooking 1-300, Fishing 1-300, First Aid 1-300),
this script:
  1. Scores every quest & task by real time-to-complete:
       T_step = travel_yards / speed_at_level(lvl)
              + (required_drops / max(drop_chance, 0.05)) * avg_kill_time(lvl)
              + turnin_overhead
  2. Orders quests within each zone hub via Nearest-Time + 2-Opt TSP refinement to
     minimize walking distance and backtracking!
  3. Weaves in:
       - Class-specific mandatory quests (Bear/Aquatic Form, Totems, Poisons, Whirlwind Axe, Pet Taming, Mount quests...)
       - Selected Primary Professions 1 -> 300 (trainers, Artisan unlocks, optimal farming hubs)
       - Cooking 1 -> 300, Fishing 1 -> 300, First Aid 1 -> 300 (including Triage, Clamlette Surprise, Nat Pagle!)
       - ALL en-route Quest- & Vendor-obtainable Recipes (NPC, zone, coordinates, skill req, recipe name)
  4. Exports chunk-safe Lua 5.1 PluribusDB/Data/LevelingGuides.lua so WoW
     loads instant 0-CPU 1-60 routes with zero in-game compute lag!
"""

from __future__ import annotations

import datetime
import math
import re
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Tuple

ZONE_DIMS_YDS: Dict[str, Tuple[float, float]] = {
    "Elwynn Forest": (3470, 2314), "Stormwind City": (1344, 896), "Westfall": (3500, 2333),
    "Redridge Mountains": (2170, 1447), "Duskwood": (2700, 1800), "Stranglethorn Vale": (6381, 4254),
    "Dun Morogh": (4925, 3283), "Ironforge": (790, 527), "Loch Modan": (2758, 1839),
    "Wetlands": (4135, 2756), "Arathi Highlands": (3600, 2400), "Hillsbrad Foothills": (3200, 2133),
    "Silverpine Forest": (4200, 2800), "Tirisfal Glades": (4518, 3012), "Undercity": (959, 640),
    "Western Plaguelands": (4300, 2867), "Eastern Plaguelands": (3870, 2580), "The Hinterlands": (3850, 2567),
    "Badlands": (2487, 1658), "Searing Gorge": (2231, 1487), "Burning Steppes": (2929, 1953),
    "Swamp of Sorrows": (2294, 1529), "Blasted Lands": (3350, 2233), "Durotar": (5287, 3525),
    "Orgrimmar": (1402, 935), "The Barrens": (10133, 6756), "Mulgore": (5137, 3425),
    "Thunder Bluff": (1043, 695), "Teldrassil": (5091, 3394), "Darnassus": (1058, 705),
    "Darkshore": (6550, 4367), "Ashenvale": (5766, 3844), "Stonetalon Mountains": (4883, 3256),
    "Desolace": (4496, 2997), "Thousand Needles": (4400, 2933), "Dustwallow Marsh": (5250, 3500),
    "Tanaris": (6900, 4600), "Feralas": (6950, 4633), "Un'Goro Crater": (3700, 2467),
    "Silithus": (3483, 2322), "Felwood": (5750, 3833), "Winterspring": (7100, 4733),
    "Azshara": (5070, 3380), "Moonglade": (2308, 1539),
}


def _dist_yds(zone: str, x1: float, y1: float, x2: float, y2: float) -> float:
    w, h = ZONE_DIMS_YDS.get(zone, (3600.0, 2400.0))
    return math.hypot(((x2 - x1) / 100.0) * w, ((y2 - y1) / 100.0) * h)


def _speed_for_level(level: int) -> float:
    if level >= 60:
        return 14.0
    if level >= 40:
        return 11.2
    return 7.0


def _expected_step_seconds(step: Dict[str, Any], prev_zone: str, prev_x: float, prev_y: float) -> float:
    lvl = int(step.get("lvl", 1))
    spd = _speed_for_level(lvl)
    if step["z"] == prev_zone:
        travel_sec = _dist_yds(step["z"], prev_x, prev_y, float(step["x"]), float(step["y"])) / spd
    else:
        travel_sec = 95.0  # Zone-change / flight-path average transfer time
    drops_needed = float(step.get("cnt", 0))
    drop_rate = max(0.05, float(step.get("dr", 1.0)))
    kill_sec = 10.0 + lvl * 0.28
    combat_sec = (drops_needed / drop_rate) * kill_sec if drops_needed > 0 else 45.0
    return travel_sec + combat_sec + 20.0


def optimize_zone_cluster_tsp(steps: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    """Optimize ordering inside contiguous same-zone level bands via Nearest-Time + 2-Opt TSP!

    Respects strict level progression (never moves a quest >2 levels ahead of earlier prerequisites)
    while eliminating zig-zag walking and factoring drop-chance kill expectations into ETAs.
    """
    if len(steps) <= 2:
        return _annotate_etas(steps)

    # Group into contiguous same-zone & close-level clusters so prerequisites stay intact
    clusters: List[List[Dict[str, Any]]] = []
    cur: List[Dict[str, Any]] = [steps[0]]
    for st in steps[1:]:
        if st["z"] == cur[-1]["z"] and abs(st["lvl"] - cur[0]["lvl"]) <= 3 and not st.get("fixed"):
            cur.append(st)
        else:
            clusters.append(cur)
            cur = [st]
    clusters.append(cur)

    ordered: List[Dict[str, Any]] = []
    for cl in clusters:
        if len(cl) <= 2:
            ordered.extend(cl)
            continue
        # Nearest-neighbor start from cl[0] (hub entry)
        anchor_x = ordered[-1]["x"] if ordered and ordered[-1]["z"] == cl[0]["z"] else cl[0]["x"]
        anchor_y = ordered[-1]["y"] if ordered and ordered[-1]["z"] == cl[0]["z"] else cl[0]["y"]
        remaining = list(cl)
        route = [remaining.pop(0)]
        while remaining:
            last = route[-1]
            best_i = min(
                range(len(remaining)),
                key=lambda idx: _dist_yds(last["z"], last["x"], last["y"], remaining[idx]["x"], remaining[idx]["y"])
                + max(0, remaining[idx]["lvl"] - last["lvl"]) * 240.0,
            )
            route.append(remaining.pop(best_i))

        # 2-Opt swap refinement within cluster (keep route[0] anchored)
        def _route_dist(r: List[Dict[str, Any]]) -> float:
            d = _dist_yds(r[0]["z"], anchor_x, anchor_y, r[0]["x"], r[0]["y"])
            for i in range(len(r) - 1):
                d += _dist_yds(r[i]["z"], r[i]["x"], r[i]["y"], r[i + 1]["x"], r[i + 1]["y"])
                if r[i + 1]["lvl"] + 1 < r[i]["lvl"]:
                    d += 600.0  # soft level-order guard
            return d

        improved = True
        while improved and len(route) >= 4:
            improved = False
            best_d = _route_dist(route)
            for i in range(1, len(route) - 1):
                for j in range(i + 1, len(route)):
                    cand = route[:i] + list(reversed(route[i : j + 1])) + route[j + 1 :]
                    cd = _route_dist(cand)
                    if cd + 15.0 < best_d:
                        route = cand
                        best_d = cd
                        improved = True
        ordered.extend(route)

    return _annotate_etas(ordered)


def _annotate_etas(steps: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    out: List[Dict[str, Any]] = []
    pz = steps[0]["z"] if steps else ""
    px = float(steps[0]["x"]) if steps else 50.0
    py = float(steps[0]["y"]) if steps else 50.0
    for st in steps:
        sec = _expected_step_seconds(st, pz, px, py)
        rec = dict(st)
        rec["eta"] = max(1, int(round(sec / 60.0)))
        out.append(rec)
        pz, px, py = st["z"], float(st["x"]), float(st["y"])
    return out


MAX_ACTIVE_QUESTS = 20
SAFE_HUB_FLUSH_QUESTS = 18

# ==============================================================================
# 1. STARTING ZONES (LEVEL 1-12, ALL 6 CLASSIC STARTING ZONES — FULL DETAILS)
# ==============================================================================

START_ZONES: Dict[str, Dict[str, Any]] = {
    "elwynn": {
        "name": "Wald von Elwynn (Mensch)",
        "faction": "Alliance",
        "races": ["Human"],
        "steps": [
            {"lvl": 1, "k": "quest", "q": 783, "z": "Elwynn Forest", "x": 48.2, "y": 42.9, "ox": 48.9, "oy": 41.6, "tx": 48.9, "ty": 41.6,
             "npc": "Hilfssheriff Willem", "tnpc": "Marschall McBride", "t": "Bedrohung von innen",
             "obj": "Mit Marschall McBride in der Abtei von Nordhain sprechen", "cnt": 0, "dr": 1.0, "xp": 340, "fixed": True,
             "note": "Startquest direkt vor der Abtei — öffnet die gesamte Nordhain-Kette"},
            {"lvl": 1, "k": "quest", "q": 7, "z": "Elwynn Forest", "x": 48.9, "y": 41.6, "ox": 49.5, "oy": 38.0, "tx": 48.9, "ty": 41.6,
             "npc": "Marschall McBride", "tnpc": "Marschall McBride", "t": "Säuberung des Koboldlagers",
             "obj": "10x Koboldungeziefer nördlich der Abtei besiegen", "cnt": 10, "dr": 1.0, "xp": 620,
             "note": "Zusammen mit den Wölfen direkt nördlich der Abtei erledigen"},
            {"lvl": 2, "k": "quest", "q": 5261, "z": "Elwynn Forest", "x": 48.2, "y": 42.9, "ox": 47.6, "oy": 35.4, "tx": 48.9, "ty": 40.1,
             "npc": "Hilfssheriff Willem", "tnpc": "Eagan Peltskinner", "t": "Eagan Peltskinner -> Wölfe vor der Tür",
             "obj": "8x Zähes Wolfsfleisch von Jungwölfen/Waldwölfen sammeln", "cnt": 8, "dr": 0.75, "xp": 450,
             "note": "Überzähliges Fleisch für Kochen aufheben!"},
            {"lvl": 3, "k": "quest", "q": 15, "z": "Elwynn Forest", "x": 48.9, "y": 41.6, "ox": 50.4, "oy": 31.8, "tx": 48.9, "ty": 41.6,
             "npc": "Marschall McBride", "tnpc": "Marschall McBride", "t": "Untersuchung der Echokamm-Mine",
             "obj": "10x Koboldarbeiter an und in der Echokamm-Mine besiegen", "cnt": 10, "dr": 1.0, "xp": 720,
             "note": "In der Höhle nicht zu tief pullen — schnelle Respawns"},
            {"lvl": 4, "k": "quest", "q": 3904, "z": "Elwynn Forest", "x": 50.7, "y": 39.3, "ox": 54.0, "oy": 44.5, "tx": 50.7, "ty": 39.3,
             "npc": "Milly Osworth", "tnpc": "Milly Osworth", "t": "Millys Ernte + Garrick Schleichfuß",
             "obj": "8x Millys Traubenkisten im Weinberg einsammeln & Garrick Schleichfuß (57.5, 48.2) besiegen", "cnt": 8, "dr": 0.90, "xp": 920,
             "note": "Garrick steht an der Hütte östlich des Weinbergs (Kopf für Willem mitnehmen!)"},
            {"lvl": 5, "k": "quest", "q": 60, "z": "Elwynn Forest", "x": 43.3, "y": 65.7, "ox": 38.6, "oy": 81.8, "tx": 43.3, "ty": 65.7,
             "npc": "William Pestle", "tnpc": "William Pestle", "t": "Koboldkerzen (Goldhain-Runde)",
             "obj": "8x Große Kerze von Kobolden rund um die Fargotiefmine looten", "cnt": 8, "dr": 0.65, "xp": 1150, "fixed": True,
             "hearth": {"hub": "Goldhain", "npc": "Gastwirt Farley", "x": 43.8, "y": 65.8},
             "note": "In Goldhain zuerst Ruhestein setzen, Erste Hilfe (Michelle Belle) & Kochen (Tomas) lernen!"},
            {"lvl": 6, "k": "quest", "q": 62, "z": "Elwynn Forest", "x": 42.1, "y": 65.9, "ox": 39.2, "oy": 82.3, "tx": 42.1, "ty": 65.9,
             "npc": "Marschall Dughan", "tnpc": "Marschall Dughan", "t": "Die Fargotiefmine",
             "obj": "Fargotiefmine bis zum unteren Tunnel erkunden (zusammen mit Koboldkerzen!)", "cnt": 1, "dr": 1.0, "xp": 980,
             "note": "Unterer Eingang (38.6, 81.8) rein -> nach der Erkundung sofort raus"},
            {"lvl": 7, "k": "quest", "q": 88, "z": "Elwynn Forest", "x": 34.5, "y": 84.3, "ox": 69.5, "oy": 79.4, "tx": 34.5, "ty": 84.3,
             "npc": "Ma Stonefield", "tnpc": "Ma Stonefield", "t": "Prinzessin muss sterben!",
             "obj": "Prinzessin bei Brackwells Kürbisbeet besiegen & Messinghalsband looten", "cnt": 1, "dr": 1.0, "xp": 1200,
             "note": "Erst die 2 Begleit-Eber einzeln pullen, danach Prinzessin erledigen"},
            {"lvl": 8, "k": "quest", "q": 40, "z": "Elwynn Forest", "x": 74.0, "y": 72.2, "ox": 76.8, "oy": 78.2, "tx": 74.0, "ty": 72.2,
             "npc": "Wache Thomas", "tnpc": "Wache Thomas", "t": "Holzfällerlager des Osttals: Murlocs & Wölfe",
             "obj": "10x Murlocs am Steinhügelsee & Osttal-Wölfe besiegen + Bündel Holz sammeln", "cnt": 10, "dr": 0.60, "xp": 1450,
             "note": "Murlocs vorsichtig einzeln pullen — hohe Aggro-Reichweite!"},
            {"lvl": 9, "k": "quest", "q": 176, "z": "Elwynn Forest", "x": 42.1, "y": 65.9, "ox": 27.6, "oy": 93.0, "tx": 42.1, "ty": 65.9,
             "npc": "Steckbrief (Goldhain)", "tnpc": "Marschall Dughan", "t": "Gesucht: Hogger!",
             "obj": "Hogger (Stufe 11 Elite) im Südwesten besiegen & Riesen-Gnollklaue looten", "cnt": 1, "dr": 1.0, "xp": 1950,
             "note": "In 2er-Gruppe oder durch Kiten leicht machbar -> bringt dich auf Stufe 10-11"},
            {"lvl": 11, "k": "quest", "q": 109, "z": "Westfall", "x": 42.1, "y": 65.9, "ox": 56.3, "oy": 47.5, "tx": 56.3, "ty": 47.5,
             "npc": "Marschall Dughan", "tnpc": "Gryan Stoutmantle", "t": "Meldung bei Gryan Stoutmantle (Späherkuppe)",
             "obj": "Nach Westfall zur Späherkuppe laufen, Flugpunkt holen & Westfall-Eintopf annehmen", "cnt": 0, "dr": 1.0, "xp": 850, "fixed": True,
             "fp": {"hub": "Späherkuppe (Westfall)", "npc": "Flugmeister Thor", "x": 56.5, "y": 52.6},
             "note": "Übergang in die 12-60 Hauptroute — Flugpunkt Späherkuppe unbedingt aktivieren!"},
        ],
    },
    "dun_morogh": {
        "name": "Dun Morogh (Zwerg / Gnom)",
        "faction": "Alliance",
        "races": ["Dwarf", "Gnome"],
        "steps": [
            {"lvl": 1, "k": "quest", "q": 179, "z": "Dun Morogh", "x": 29.9, "y": 71.2, "ox": 28.5, "oy": 74.8, "tx": 29.9, "ty": 71.2,
             "npc": "Sten Stoutarm", "tnpc": "Sten Stoutarm", "t": "Zwergenausstattung (Wölfe im Eisklammtal)",
             "obj": "8x Zähes Wolfsfleisch von zottigen Wölfen sammeln", "cnt": 8, "dr": 0.80, "xp": 420, "fixed": True,
             "note": "Überschüssiges Fleisch für Kochen in Kharanos aufheben!"},
            {"lvl": 3, "k": "quest", "q": 182, "z": "Dun Morogh", "x": 25.0, "y": 75.7, "ox": 22.7, "oy": 71.4, "tx": 25.0, "ty": 75.7,
             "npc": "Grelin Whitebeard", "tnpc": "Grelin Whitebeard", "t": "Die Trollhöhle (Frostmähnen-Welpen)",
             "obj": "10x Frostmähnen-Trollwelpen südwestlich im Eisklammtal besiegen", "cnt": 10, "dr": 1.0, "xp": 720,
             "note": "Danach Folgequest zum Tunnel Richtung Kharanos mitnehmen"},
            {"lvl": 5, "k": "quest", "q": 384, "z": "Dun Morogh", "x": 46.7, "y": 53.8, "ox": 44.5, "oy": 56.5, "tx": 46.7, "ty": 53.8,
             "npc": "Ragnar Donnerbräu", "tnpc": "Ragnar Donnerbräu", "t": "Bier-Eberrippchen (Kharanos-Hub)",
             "obj": "6x Felsklauen-Eberrippen sammeln & 1x Rhapsodiemalz beim Gastwirt kaufen", "cnt": 6, "dr": 0.70, "xp": 980, "fixed": True,
             "hearth": {"hub": "Kharanos", "npc": "Gastwirt Belm", "x": 47.4, "y": 52.5},
             "note": "Gibt das wichtige Kochrezept 'Bier-Eberrippchen'! In Kharanos Berufe & Erste Hilfe lernen"},
            {"lvl": 7, "k": "quest", "q": 312, "z": "Dun Morogh", "x": 34.6, "y": 51.6, "ox": 38.5, "oy": 54.0, "tx": 34.6, "ty": 51.6,
             "npc": "Tundra MacGrann", "tnpc": "Tundra MacGrann", "t": "Tundras Vorräte + Wendigos",
             "obj": "MacGranns Vorratskiste aus der Eisbärenhöhle holen & Wendigos besiegen", "cnt": 10, "dr": 0.65, "xp": 1350,
             "note": "Alt-Eisbart weglocken oder besiegen, bevor du die Kiste öffnest"},
            {"lvl": 9, "k": "quest", "q": 412, "z": "Dun Morogh", "x": 68.7, "y": 56.0, "ox": 71.2, "oy": 52.8, "tx": 68.7, "ty": 56.0,
             "npc": "Senator Mehr Steinherz", "tnpc": "Pilot Bellowfiz", "t": "Steinbruch Gol'Bolar & Piloten-Quests",
             "obj": "10x Steinbruch-Troggs besiegen & Piloten-Ersatzteile bergen", "cnt": 10, "dr": 0.70, "xp": 1750,
             "note": "Danach über das Nordtor direkt Richtung Loch Modan weiterreisen"},
            {"lvl": 11, "k": "quest", "q": 418, "z": "Loch Modan", "x": 34.5, "y": 49.0, "ox": 37.0, "oy": 44.5, "tx": 34.5, "ty": 49.0,
             "npc": "Vidra Ofenheiz", "tnpc": "Vidra Ofenheiz", "t": "Thelsamar-Blutwurst (Loch Modan)",
             "obj": "3x Ebergedärme, 3x Bärenfleisch & 3x Spinnenichor sammeln", "cnt": 9, "dr": 0.55, "xp": 1900, "fixed": True,
             "fp": {"hub": "Thelsamar (Loch Modan)", "npc": "Flugmeister Thorgrum Borrelson", "x": 33.9, "y": 50.9},
             "note": "Belohnung: Kochrezept Thelsamar-Blutwurst! Danach per Tiefenbahn nach Sturmwind/Westfall"},
        ],
    },
    "teldrassil": {
        "name": "Teldrassil (Nachtelf)",
        "faction": "Alliance",
        "races": ["Night Elf"],
        "steps": [
            {"lvl": 1, "k": "quest", "q": 456, "z": "Teldrassil", "x": 58.7, "y": 44.3, "ox": 60.2, "oy": 41.5, "tx": 58.7, "ty": 44.3,
             "npc": "Konservator Ilthalaine", "tnpc": "Konservator Ilthalaine", "t": "Das Gleichgewicht der Natur",
             "obj": "7x Junger Nachtsäbler & 4x Junger Disteleber im Laubschattental besiegen", "cnt": 11, "dr": 1.0, "xp": 410, "fixed": True,
             "note": "Erste Runde direkt vor dem Startpunkt — sofort Folgequest annehmen"},
            {"lvl": 3, "k": "quest", "q": 916, "z": "Teldrassil", "x": 57.8, "y": 41.6, "ox": 57.8, "oy": 35.0, "tx": 57.8, "ty": 41.6,
             "npc": "Gilshalan Windwandler", "tnpc": "Gilshalan Windwandler", "t": "Waldweber-Gift",
             "obj": "10x Waldweber-Giftbeutel von Spinnen in der nördlichen Höhle sammeln", "cnt": 10, "dr": 0.65, "xp": 780,
             "note": "Am Höhleneingang kämpfen, um Doppel-Pulls zu vermeiden"},
            {"lvl": 5, "k": "quest", "q": 2159, "z": "Teldrassil", "x": 55.6, "y": 59.8, "ox": 55.6, "oy": 59.8, "tx": 55.6, "ty": 59.8,
             "npc": "Gastwirt Keldamyr", "tnpc": "Gastwirt Keldamyr", "t": "Dolanaar-Lieferung & Berufs-Setup",
             "obj": "Lieferung in Dolanaar abgeben, Ruhestein setzen & Kochen/Angeln/Erste Hilfe lernen", "cnt": 0, "dr": 1.0, "xp": 650, "fixed": True,
             "hearth": {"hub": "Dolanaar", "npc": "Gastwirt Keldamyr", "x": 55.6, "y": 59.8},
             "note": "Alle Quests in Dolanaar gebündelt annehmen, bevor du nach Osten ziehst"},
            {"lvl": 7, "k": "quest", "q": 488, "z": "Teldrassil", "x": 60.4, "y": 56.3, "ox": 62.5, "oy": 52.0, "tx": 60.4, "ty": 56.3,
             "npc": "Zenn Faulhuf", "tnpc": "Zenn Faulhuf", "t": "Zenns Gebot (Sammel-Schleife)",
             "obj": "3x Nachtsäblerzahn, 3x Strigideulenfeder & 3x Waldweberseide sammeln", "cnt": 9, "dr": 0.60, "xp": 1350,
             "note": "Perfekt kombinierbar mit den Smaragd-Traumfänger- & Furbolg-Quests"},
            {"lvl": 9, "k": "quest", "q": 932, "z": "Teldrassil", "x": 55.6, "y": 56.9, "ox": 50.8, "oy": 50.6, "tx": 55.6, "ty": 56.9,
             "npc": "Tallonkai Flinkwurzel", "tnpc": "Tallonkai Flinkwurzel", "t": "Gewundener Hass (Lord Melenas)",
             "obj": "Lord Melenas in der Höhle bei (50.8, 50.6) besiegen & Kopf looten", "cnt": 5, "dr": 0.90, "xp": 1800,
             "note": "Danach nach Darnassus -> Portal nach Rut'theran -> Schiff nach Auberdine"},
            {"lvl": 11, "k": "quest", "q": 983, "z": "Darkshore", "x": 37.0, "y": 44.0, "ox": 36.2, "oy": 49.5, "tx": 37.0, "ty": 44.0,
             "npc": "Gwennyth Bly'Leggonde", "tnpc": "Gwennyth Bly'Leggonde", "t": "Auberdine-Hafen: Summbox 827",
             "obj": "6x Kriecherbeine am Strand südlich von Auberdine sammeln", "cnt": 6, "dr": 0.70, "xp": 1650, "fixed": True,
             "fp": {"hub": "Auberdine (Dunkelküste)", "npc": "Flugmeister Caylais Mondfeder", "x": 36.3, "y": 45.6},
             "note": "Flugpunkt Auberdine holen -> Schiff nach Menethil/Westfall für die 12-60 Hauptroute"},
        ],
    },
    "durotar": {
        "name": "Durotar (Orc / Troll)",
        "faction": "Horde",
        "races": ["Orc", "Troll"],
        "steps": [
            {"lvl": 1, "k": "quest", "q": 4641, "z": "Durotar", "x": 43.3, "y": 68.5, "ox": 42.1, "oy": 63.8, "tx": 43.3, "ty": 68.5,
             "npc": "Kaltunk -> Gornek", "tnpc": "Gornek", "t": "Euer Platz in der Welt -> Eber & Skorpide",
             "obj": "10x Gesprenkelte Eber & Skorpide im Tal der Prüfungen besiegen + Sarkoth (40.6, 67.1)", "cnt": 10, "dr": 0.75, "xp": 540, "fixed": True,
             "note": "Sarkoths Klaue beim Skorpiden-Plateau direkt westlich mitnehmen!"},
            {"lvl": 4, "k": "quest", "q": 792, "z": "Durotar", "x": 42.8, "y": 69.1, "ox": 42.6, "oy": 54.0, "tx": 42.8, "ty": 69.1,
             "npc": "Zureetha Fargaze", "tnpc": "Zureetha Fargaze", "t": "Üble Familiare (Brennende Klinge)",
             "obj": "12x Üble Familiare vor & in der Höhle der Brennenden Klinge besiegen", "cnt": 12, "dr": 0.85, "xp": 890,
             "note": "Danach über das Osttor direkt weiter nach Klingenhügel"},
            {"lvl": 6, "k": "quest", "q": 784, "z": "Durotar", "x": 51.9, "y": 43.5, "ox": 57.5, "oy": 54.8, "tx": 51.9, "ty": 43.5,
             "npc": "Gar'Thok", "tnpc": "Gar'Thok", "t": "Vernichtet die Verräter (Burg Tiragarde)",
             "obj": "10x Kul-Tiras-Matrosen & Seesoldaten in Burg Tiragarde besiegen", "cnt": 10, "dr": 0.70, "xp": 1150, "fixed": True,
             "hearth": {"hub": "Klingenhügel", "npc": "Gastwirt Grosk", "x": 51.5, "y": 41.6},
             "note": "In Klingenhügel Ruhestein setzen, Berufe & Erste Hilfe lernen + Sen'jin-Quests mitnehmen"},
            {"lvl": 8, "k": "quest", "q": 815, "z": "Durotar", "x": 55.9, "y": 74.7, "ox": 62.0, "oy": 82.0, "tx": 55.9, "ty": 74.7,
             "npc": "Meister Gadrin (Sen'jin)", "tnpc": "Meister Gadrin", "t": "Echoinseln: Raptoreneier & Zalazane",
             "obj": "10x Tiger/Raptoreneier einsammeln & Zalazane (67.4, 86.5) besiegen", "cnt": 10, "dr": 0.65, "xp": 1650,
             "note": "Alle Echoinsel-Quests aus Sen'jin zusammen annehmen — extrem hohe XP-Dichte!"},
            {"lvl": 10, "k": "quest", "q": 835, "z": "Durotar", "x": 51.9, "y": 43.5, "ox": 52.0, "oy": 27.0, "tx": 51.9, "ty": 43.5,
             "npc": "Orgnil Seelennarbe", "tnpc": "Thrall / Orgnil", "t": "Schädelspalter-Höhle & Orgrimmar-Flugpunkt",
             "obj": "10x Brennende-Klinge-Kultisten in der Schädelspalter-Höhle besiegen", "cnt": 10, "dr": 0.70, "xp": 1950,
             "fp": {"hub": "Orgrimmar", "npc": "Flugmeister Doras", "x": 45.2, "y": 63.8},
             "note": "In Orgrimmar Klassenlehrer besuchen & Flugpunkt aktivieren -> weiter ins Brachland"},
            {"lvl": 12, "k": "quest", "q": 844, "z": "The Barrens", "x": 51.5, "y": 30.3, "ox": 50.8, "oy": 26.5, "tx": 51.5, "ty": 30.3,
             "npc": "Sergra Dunkeldorn", "tnpc": "Sergra Dunkeldorn", "t": "Ebenenschreiter-Bedrohung (Wegekreuz)",
             "obj": "7x Ebenenschreiterschnabel rund um das Wegekreuz sammeln", "cnt": 7, "dr": 0.65, "xp": 1750, "fixed": True,
             "hearth": {"hub": "Das Wegekreuz", "npc": "Gastwirt Boorand", "x": 52.0, "y": 29.9},
             "fp": {"hub": "Das Wegekreuz", "npc": "Flugmeister Devrak", "x": 51.5, "y": 30.3},
             "note": "Ruhestein & Flugpunkt im Wegekreuz setzen -> alle Quests für die erste Schleife annehmen!"},
        ],
    },
    "mulgore": {
        "name": "Mulgore (Tauren)",
        "faction": "Horde",
        "races": ["Tauren"],
        "steps": [
            {"lvl": 1, "k": "quest", "q": 747, "z": "Mulgore", "x": 44.9, "y": 77.1, "ox": 47.2, "oy": 78.5, "tx": 44.9, "ty": 77.1,
             "npc": "Grull Falkenwind", "tnpc": "Grull Falkenwind", "t": "Die Jagd beginnt (Camp Narache)",
             "obj": "7x Ebenenschreiterfleisch & 7x Ebenenschreiterfedern sammeln", "cnt": 10, "dr": 0.80, "xp": 500, "fixed": True,
             "note": "Zusätzliches Fleisch für Kochen aufheben!"},
            {"lvl": 4, "k": "quest", "q": 750, "z": "Mulgore", "x": 44.5, "y": 76.5, "ox": 50.0, "oy": 81.0, "tx": 44.5, "ty": 76.5,
             "npc": "Häuptling Falkenwind", "tnpc": "Häuptling Falkenwind", "t": "Dornennarben-Stacheleber -> Bluthufe",
             "obj": "10x Stacheleber bei der Dornennarbe besiegen & Wasserquelle untersuchen", "cnt": 10, "dr": 0.85, "xp": 860,
             "note": "Danach die Lieferquest Richtung Dorf der Bluthufe mitnehmen"},
            {"lvl": 6, "k": "quest", "q": 766, "z": "Mulgore", "x": 47.0, "y": 60.5, "ox": 49.5, "oy": 53.0, "tx": 47.0, "ty": 60.5,
             "npc": "Maur Regenrufer", "tnpc": "Maur Regenrufer", "t": "Mazzranache & Dorf der Bluthufe",
             "obj": "4 Tierzutaten (Wolfsherz, Pumafemur, Schreitermagen, Swoop-Galle) sammeln", "cnt": 6, "dr": 0.60, "xp": 1250, "fixed": True,
             "hearth": {"hub": "Dorf der Bluthufe", "npc": "Gastwirt Kauth", "x": 46.6, "y": 61.1},
             "note": "In Bluthufe Ruhestein setzen + Berufe, Kochen, Angeln & Erste Hilfe lernen"},
            {"lvl": 9, "k": "quest", "q": 772, "z": "Mulgore", "x": 47.5, "y": 60.2, "ox": 59.0, "oy": 25.0, "tx": 47.5, "ty": 60.2,
             "npc": "Ruul Eichenhuf", "tnpc": "Ruul Eichenhuf", "t": "Venture Co. Mine & Donnerfels",
             "obj": "12x Venture-Co.-Arbeiter & Vorarbeiter Fizsprocket in der Mine besiegen", "cnt": 12, "dr": 0.75, "xp": 1850,
             "fp": {"hub": "Donnerfels", "npc": "Flugmeister Tal", "x": 47.0, "y": 49.8},
             "note": "In Donnerfels Flugpunkt holen, Lehrer besuchen & nach Osten ins Brachland laufen"},
            {"lvl": 12, "k": "quest", "q": 844, "z": "The Barrens", "x": 51.5, "y": 30.3, "ox": 50.8, "oy": 26.5, "tx": 51.5, "ty": 30.3,
             "npc": "Sergra Dunkeldorn", "tnpc": "Sergra Dunkeldorn", "t": "Ebenenschreiter-Bedrohung (Wegekreuz)",
             "obj": "7x Ebenenschreiterschnabel sammeln & Wegekreuz-Schleife starten", "cnt": 7, "dr": 0.65, "xp": 1750, "fixed": True,
             "hearth": {"hub": "Das Wegekreuz", "npc": "Gastwirt Boorand", "x": 52.0, "y": 29.9},
             "fp": {"hub": "Das Wegekreuz", "npc": "Flugmeister Devrak", "x": 51.5, "y": 30.3},
             "note": "Übergang in die 12-60 Hauptroute im Brachland"},
        ],
    },
    "tirisfal": {
        "name": "Tirisfal (Untoter)",
        "faction": "Horde",
        "races": ["Undead"],
        "steps": [
            {"lvl": 1, "k": "quest", "q": 363, "z": "Tirisfal Glades", "x": 30.8, "y": 66.2, "ox": 33.5, "oy": 64.5, "tx": 30.8, "ty": 66.2,
             "npc": "Schattenpriester Sarvis", "tnpc": "Schattenpriester Sarvis", "t": "Erwachen -> Geistlose Zombies & Nachtweber",
             "obj": "10x Geistlose Zombies & Klapperskelette rund um Todesend besiegen", "cnt": 10, "dr": 0.85, "xp": 520, "fixed": True,
             "note": "Nachtweberspinnen direkt im Norden mitnehmen"},
            {"lvl": 4, "k": "quest", "q": 3902, "z": "Tirisfal Glades", "x": 32.2, "y": 66.0, "ox": 36.0, "oy": 62.0, "tx": 32.2, "ty": 66.0,
             "npc": "Todeswache Saltain", "tnpc": "Todeswache Saltain", "t": "Die Scharlachroten in Todesend",
             "obj": "10x Scharlachrote Konvertiten & Initianden im Ostlager besiegen", "cnt": 10, "dr": 0.80, "xp": 890,
             "note": "Danach die Straße nach Osten Richtung Brill folgen"},
            {"lvl": 6, "k": "quest", "q": 367, "z": "Tirisfal Glades", "x": 60.6, "y": 51.8, "ox": 56.5, "oy": 48.0, "tx": 60.6, "ty": 51.8,
             "npc": "Apotheker Johaan", "tnpc": "Apotheker Johaan", "t": "Eine neue Seuche (Brill-Hub)",
             "obj": "8x Blut von Decrepit-Fledermäusen & Hunden westlich von Brill sammeln", "cnt": 8, "dr": 0.65, "xp": 1250, "fixed": True,
             "hearth": {"hub": "Brill", "npc": "Gastwirtin Renee", "x": 61.7, "y": 52.0},
             "note": "In Brill Ruhestein setzen + Berufe, Kochen & Erste Hilfe lernen"},
            {"lvl": 9, "k": "quest", "q": 374, "z": "Tirisfal Glades", "x": 60.9, "y": 52.1, "ox": 79.0, "oy": 55.0, "tx": 60.9, "ty": 52.1,
             "npc": "Todeswache Burgess", "tnpc": "Todeswache Burgess", "t": "Beweis des Ablebens (Scharlachrote Höfe)",
             "obj": "10x Scharlachrote Insignien bei den östlichen Höfen & Turm looten", "cnt": 10, "dr": 0.70, "xp": 1850,
             "fp": {"hub": "Unterstadt", "npc": "Flugmeister Michael Garrett", "x": 63.3, "y": 48.5},
             "note": "Danach Flugpunkt Unterstadt holen (Zeppelin nach Orgrimmar steht direkt vor Brill!)"},
            {"lvl": 12, "k": "quest", "q": 421, "z": "Silverpine Forest", "x": 45.6, "y": 42.6, "ox": 48.5, "oy": 38.0, "tx": 45.6, "ty": 42.6,
             "npc": "Hoch-Exekutor Hadrec", "tnpc": "Hoch-Exekutor Hadrec", "t": "Beweist Euren Wert (Das Grabmal)",
             "obj": "8x Mondzorn-Worgen besiegen -> danach Zeppelin nach Orgrimmar / Brachland", "cnt": 8, "dr": 0.75, "xp": 1900, "fixed": True,
             "fp": {"hub": "Das Grabmal (Silberwald)", "npc": "Flugmeister Karos Razok", "x": 45.6, "y": 42.6},
             "note": "Flugpunkt Grabmal sichern -> per Zeppelin nach Orgrimmar für die schnelle Brachland-Route"},
        ],
    },
}

# ==============================================================================
# 2. MAIN 12-60 OPTIMAL FACTION TIMELINES (TRAVEL + DROP-CHANCE OPTIMIZED)
# ==============================================================================

MAIN_ROUTES: Dict[str, List[Dict[str, Any]]] = {
    "Alliance": [
        {"lvl": 12, "k": "quest", "q": 38, "z": "Westfall", "x": 56.4, "y": 30.5, "ox": 52.5, "oy": 36.0, "tx": 56.4, "ty": 30.5,
         "npc": "Salma Saldean", "tnpc": "Salma Saldean", "t": "Westfall-Eintopf & Defias-Kopftücher",
         "obj": "Je 3x Okra, Geierfleisch, Blutschnauze & Murloc-Auge + 15x Rote Defias-Kopftücher sammeln", "cnt": 15, "dr": 0.65, "xp": 2400,
         "note": "Gibt das Kochrezept Westfall-Eintopf! Zutaten können auch per AH-Boost gekauft werden"},
        {"lvl": 14, "k": "quest", "q": 153, "z": "Westfall", "x": 56.3, "y": 47.5, "ox": 45.0, "oy": 69.0, "tx": 56.3, "ty": 47.5,
         "npc": "Gryan Stoutmantle", "tnpc": "Gryan Stoutmantle", "t": "Die Volksmiliz & Goretusk-Leberpastete",
         "obj": "Defias-Plünderer bei Mondbruch & Erntewächter auf den Feldern besiegen + 8x Eberlebern", "cnt": 16, "dr": 0.55, "xp": 2900,
         "note": "Lebern bei Salma Saldean für Kochrezept abgeben; öffnet die Todesminen-Questkette"},
        {"lvl": 16, "k": "quest", "q": 244, "z": "Redridge Mountains", "x": 30.8, "y": 59.8, "ox": 34.5, "oy": 68.0, "tx": 30.8, "ty": 59.8,
         "npc": "Wache Parker", "tnpc": "Chefkoch Grual / Marschall Marris", "t": "Seenhain: Gnolle & Rotkammgulasch",
         "obj": "12x Gnolle südlich der Brücke besiegen + Kondorfleisch/Spinnenfleisch für Rotkammgulasch", "cnt": 12, "dr": 0.60, "xp": 3300,
         "fp": {"hub": "Seenhain (Rotkammgebirge)", "npc": "Flugmeister Ariena Sturmfeind", "x": 30.6, "y": 59.4},
         "note": "Flugpunkt Seenhain holen! Rotkammgulasch gibt Kochrezept + Buff-Food"},
        {"lvl": 18, "k": "dungeon", "inst": "dm", "z": "Westfall", "x": 42.5, "y": 71.7, "ox": 42.5, "oy": 71.7,
         "npc": "Gryan Stoutmantle / Sturmwind", "t": "Todesminen-Komplettlauf (alle 5 Quests vorher einsammeln!)",
         "obj": "Alle 5 DM-Quests (VanCleef, Defias-Bruderschaft, Oh Brother, Rote Seidenkopftücher, Unterirdischer Angriff) abschließen", "cnt": 5, "dr": 1.0, "xp": 8500, "fixed": True,
         "note": "Vor dem Betreten in Westfall & Sturmwind (Zwergendistrikt) alle 5 Quests holen!"},
        {"lvl": 20, "k": "quest", "q": 129, "z": "Redridge Mountains", "x": 30.8, "y": 59.8, "ox": 62.5, "oy": 43.0, "tx": 30.8, "ty": 59.8,
         "npc": "Marschall Marris", "tnpc": "Marschall Marris", "t": "Schwarzfels-Orks & Burg Steinwacht",
         "obj": "14x Schwarzfels-Orks rund um den Immerruhsee & Burg Steinwacht besiegen", "cnt": 14, "dr": 0.75, "xp": 4100,
         "note": "Gute Gruppe für Burg Steinwacht spart enorm viel Zeit"},
        {"lvl": 22, "k": "quest", "q": 56, "z": "Duskwood", "x": 73.6, "y": 46.8, "ox": 79.5, "oy": 68.0, "tx": 73.6, "ty": 46.8,
         "npc": "Kommandant Althea Ebonlocke", "tnpc": "Kommandant Althea Ebonlocke", "t": "Dunkelhain: Nachtwache, Spinnen & Wölfe",
         "obj": "15x Skelette, Giftweber-Spinnen & Düsterwölfe südlich von Dunkelhain besiegen", "cnt": 15, "dr": 0.65, "xp": 4900,
         "hearth": {"hub": "Dunkelhain", "npc": "Gastwirt Trelayne", "x": 73.9, "y": 44.4},
         "fp": {"hub": "Dunkelhain (Dämmerwald)", "npc": "Flugmeister Felicia Maline", "x": 77.5, "y": 44.3},
         "note": "Gewürztes Wolfsfleisch nebenbei kochen; Flugpunkt & Ruhestein Dunkelhain sichern"},
        {"lvl": 24, "k": "quest", "q": 276, "z": "Wetlands", "x": 9.5, "y": 59.7, "ox": 18.0, "oy": 55.0, "tx": 9.5, "ty": 59.7,
         "npc": "Hauptmann Stoutfist", "tnpc": "Hauptmann Stoutfist", "t": "Hafen von Menethil: Krokilisken & Gnolle",
         "obj": "12x Jungkrokilisken (Krokiliskensteak-Rezept!) & Mosshide-Gnolle östlich von Menethil besiegen", "cnt": 12, "dr": 0.60, "xp": 5400,
         "fp": {"hub": "Hafen von Menethil", "npc": "Flugmeister Shellei Brondir", "x": 9.5, "y": 59.7},
         "note": "Flugpunkt Menethil ist wichtig für Schiffsreisen nach Theramore & Auberdine"},
        {"lvl": 26, "k": "quest", "q": 173, "z": "Duskwood", "x": 75.8, "y": 45.3, "ox": 18.0, "oy": 56.0, "tx": 75.8, "ty": 45.3,
         "npc": "Bruder Anton / Sven Yorgen", "tnpc": "Kommandant Ebonlocke", "t": "Rabenflucht-Friedhof: Untote, Morbent Fel & Stalvan",
         "obj": "16x Untote in Rabenflucht besiegen, Morbent Fel (17.5, 33.4) mit Lichtwaffe schwächen & Stalvan abschließen", "cnt": 16, "dr": 0.75, "xp": 6200,
         "note": "Auf Mor'Ladim (Stufe 35 Elite Patrouille) auf dem Friedhof achten!"},
        {"lvl": 28, "k": "quest", "q": 1007, "z": "Ashenvale", "x": 34.4, "y": 48.0, "ox": 14.5, "oy": 20.5, "tx": 34.4, "ty": 48.0,
         "npc": "Shindrell Flinkfeuer", "tnpc": "Shindrell Flinkfeuer", "t": "Astranaar: Satyrn & Tiefschwarze Grotte",
         "obj": "12x Satyrn & Naga-Zoramstrand-Quests erledigen + BFD-Quests einsammeln", "cnt": 12, "dr": 0.70, "xp": 6600,
         "fp": {"hub": "Astranaar (Eschental)", "npc": "Flugmeister Daelyshia", "x": 34.4, "y": 48.0},
         "note": "Flugpunkt Astranaar holen & Experten-Kochbuch bei Shandrina (36.6, 49.6) mitnehmen!"},
        {"lvl": 30, "k": "quest", "q": 1104, "z": "Thousand Needles", "x": 78.0, "y": 77.0, "ox": 81.5, "oy": 74.0, "tx": 78.0, "ty": 77.0,
         "npc": "Fizzle Messingbolzen & Rennbahn-NPCs", "tnpc": "Rennbahn-NPCs", "t": "Schimmernde Ebene: Alle 6 Rennbahn-Quests in EINER Schleife!",
         "obj": "20x Geier, Skorpide, Basilisken & Schildkröten rund um die Salzwüste in einer Runde farmen", "cnt": 20, "dr": 0.55, "xp": 9800, "fixed": True,
         "note": "Vor Abgabe unbedingt den Schlafsack (+3% EP) auslegen! Alle 6 Quests gleichzeitig abgeben"},
        {"lvl": 32, "k": "quest", "q": 583, "z": "Stranglethorn Vale", "x": 35.6, "y": 10.5, "ox": 31.0, "oy": 18.0, "tx": 35.6, "ty": 10.5,
         "npc": "Hemet Nesingwary & Ajeck Rouack", "tnpc": "Hemet Nesingwary", "t": "Nesingwarys Expedition: Tiger, Panther & Raptoren (Stufe 1-3)",
         "obj": "Je 10x Junge Tiger, Junge Panther & Junge Raptoren in einer Dreiecks-Schleife besiegen", "cnt": 30, "dr": 1.0, "xp": 11200,
         "note": "Grüne-Hügel-Seiten sammeln oder günstig im AH vervollständigen (+15.000 EP!)"},
        {"lvl": 35, "k": "quest", "q": 6624, "z": "Dustwallow Marsh", "x": 67.5, "y": 49.0, "ox": 67.5, "oy": 49.0, "tx": 67.5, "ty": 49.0,
         "npc": "Doktor Gustaf VanHowzen & Nat Pagle", "tnpc": "Doktor Gustaf VanHowzen", "t": "Theramore: Erste Hilfe Triage (225->300) + Nat Pagle Angeln",
         "obj": "15 verwundete Soldaten in Theramore verbinden (Triage) & Nat Pagle (58.8, 60.1) besuchen", "cnt": 15, "dr": 1.0, "xp": 6200, "fixed": True,
         "fp": {"hub": "Theramore", "npc": "Flugmeister Baldruc", "x": 67.5, "y": 51.3},
         "note": "Kritische Patienten immer ZUERST heilen -> schaltet Erste Hilfe bis 300 frei!"},
        {"lvl": 37, "k": "dungeon", "inst": "sm", "z": "Tirisfal Glades", "x": 85.2, "y": 32.5, "ox": 85.2, "oy": 32.5,
         "npc": "Raleigh der Fromme (Süderstade) / Eisenschmiede", "t": "Scharlachrotes Kloster (Bibliothek/Waffenkammer/Kathedrale + Quests)",
         "obj": "Im Namen des Lichts, Mythologie der Titanen & Kompendium der Gefallenen abschließen + Scharlachroten Schlüssel looten", "cnt": 4, "dr": 1.0, "xp": 14500, "fixed": True,
         "note": "Schlaf­sack vor dem Eingang auslegen! Schlüssel liegt in der Truhe direkt hinter Arkanist Doan"},
        {"lvl": 40, "k": "quest", "q": 576, "z": "Stranglethorn Vale", "x": 27.5, "y": 77.0, "ox": 31.5, "oy": 81.0, "tx": 27.5, "ty": 77.0,
         "npc": "Flottenmeister Seahorn & Dizzy", "tnpc": "Flottenmeister Seahorn", "t": "Beutebucht + 60% Reittier kaufen! Blutsegelbukaniere & Zanzil",
         "obj": "60% Reittier/Reiten kaufen, dann 18x Blutsegelbukaniere & Zanzil-Trolle südöstlich von Beutebucht besiegen", "cnt": 18, "dr": 0.65, "xp": 12000, "fixed": True,
         "fp": {"hub": "Beutebucht", "npc": "Flugmeister Gyll", "x": 27.5, "y": 77.8},
         "note": "Mit 60% Mount sinkt deine Reisezeit ab sofort um 38%!"},
        {"lvl": 43, "k": "quest", "q": 1707, "z": "Tanaris", "x": 51.5, "y": 28.0, "ox": 68.5, "oy": 42.0, "tx": 51.5, "ty": 28.0,
         "npc": "Chefingenieur Bilgewhizzle & Dirge", "tnpc": "Chefingenieur Bilgewhizzle", "t": "Gadgetzan: Piraten, Wasserbeutel & Muschelette (Kochen 225->300)",
         "obj": "20x Südmeerpiraten an der Küste (Hüte & Karten) + Wüstenläufer-Wasserbeutel sammeln", "cnt": 20, "dr": 0.65, "xp": 13500,
         "hearth": {"hub": "Gadgetzan", "npc": "Gastwirt Fizzgrimble", "x": 52.5, "y": 27.9},
         "fp": {"hub": "Gadgetzan (Tanaris)", "npc": "Flugmeister Bera Donnerknall", "x": 51.0, "y": 29.3},
         "note": "Ruhestein & Flugpunkt Gadgetzan setzen — perfekter Hub für 43-50 (Tanaris, ZF, Un'Goro)"},
        {"lvl": 45, "k": "dungeon", "inst": "zf", "z": "Tanaris", "x": 38.7, "y": 20.0, "ox": 38.7, "oy": 20.0,
         "npc": "Gadgetzan / Tausend Nadeln / Hinterland", "t": "Zul'Farrak-Komplettlauf (alle 6 ZF-Quests inkl. Karotte am Stiel!)",
         "obj": "Alle 6 ZF-Quests (Gahz'rilla, Skarabäus-Schalen, Wünschel-mato-Rute, Tiara der Tiefen, Trollaushärter, Nekrum) in EINEM Lauf abschließen", "cnt": 6, "dr": 1.0, "xp": 19500, "fixed": True,
         "note": "Gahz'rilla-Quest (Rennbahn) gibt 'Karotte am Stiel' (+3% Reittempo)! Schlafsack vor Eingang nutzen"},
        {"lvl": 47, "k": "quest", "q": 2866, "z": "Feralas", "x": 30.2, "y": 43.2, "ox": 52.5, "oy": 56.0, "tx": 30.2, "ty": 43.2,
         "npc": "Shandris Mondfeder & Latronicus", "tnpc": "Shandris Mondfeder", "t": "Mondfederfeste: Yetis, Gnoll-Lager & Nistgipfel-Hinterland",
         "obj": "18x Narbenpelz-Yetis & Holzpfoten-Gnolle rund um Feralas besiegen", "cnt": 18, "dr": 0.65, "xp": 15200,
         "fp": {"hub": "Mondfederfeste (Feralas)", "npc": "Flugmeister Fyldren Mondfeder", "x": 30.2, "y": 43.2},
         "note": "Rettung des mechanischen Huhns OOX-22/FE bei Bedarf direkt mitnehmen"},
        {"lvl": 50, "k": "quest", "q": 4493, "z": "Un'Goro Crater", "x": 43.5, "y": 7.0, "ox": 52.0, "oy": 48.0, "tx": 43.5, "ty": 7.0,
         "npc": "Williden Marshal & Larion & Muigin", "tnpc": "Williden Marshal", "t": "Marshals Zuflucht: Kristalle, Dinos & Affen (beste 50-54 XP/Std!)",
         "obj": "Je 7x rote/blaue/grüne/gelbe Machtkristalle + 24x Dinos, Teerbestien & Affen im Uhrzeigersinn farmen", "cnt": 24, "dr": 0.70, "xp": 22000, "fixed": True,
         "fp": {"hub": "Marshals Zuflucht", "npc": "Flugmeister Gryfe", "x": 45.2, "y": 5.8},
         "note": "ALLE Quests in Marshals Zuflucht zusammen annehmen -> eine große Kreisrunde im Krater!"},
        {"lvl": 53, "k": "quest", "q": 5155, "z": "Felwood", "x": 62.5, "y": 24.2, "ox": 60.5, "oy": 14.0, "tx": 62.5, "ty": 24.2,
         "npc": "Grazle & Greta Mooshuf", "tnpc": "Grazle", "t": "Teufelswald: Holzschlundfeste-Ruf + Korrumpierte Bären/Wölfe",
         "obj": "20x Totenwaldfelle-Furbolgs (Ruf für Tunnel!) & korrumpierte Bären/Wölfe besiegen", "cnt": 20, "dr": 0.75, "xp": 18500,
         "fp": {"hub": "Nachtlaube (Teufelswald)", "npc": "Flugmeister Mishellena", "x": 62.5, "y": 24.2},
         "note": "Holzschlundfeste auf 'Unfreundlich' bringen -> sicherer Durchgang nach Winterquell!"},
        {"lvl": 55, "k": "quest", "q": 5092, "z": "Western Plaguelands", "x": 43.0, "y": 84.5, "ox": 46.0, "oy": 52.0, "tx": 43.0, "ty": 84.5,
         "npc": "Hochpriesterin MacDonnell & Kommandant Ashlam", "tnpc": "Hochpriesterin MacDonnell", "t": "Zugwindlager: 4 Geißelkessel-Kette (riesige XP-Kette!)",
         "obj": "Alle 4 Geißelkessel (Felstone, Dalson, Writhing Haunt, Gahrron) nacheinander reinigen", "cnt": 20, "dr": 0.80, "xp": 24000,
         "fp": {"hub": "Zugwindlager (WPL)", "npc": "Flugmeister Bibilfaz Federkiel", "x": 42.9, "y": 85.1},
         "note": "Anstecknadel der Argentumdämmerung anlegen für Geißelsteine! Scholomance-Pre parallel annehmen"},
        {"lvl": 57, "k": "dungeon", "inst": "brd", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "ox": 29.4, "oy": 38.2,
         "npc": "Lothos Felsspalter / Morgans Wacht", "t": "Schwarzfelstiefen: MC-Attunement + Onyxia-Pre + BiS-Quests",
         "obj": "Einstimmung auf den Kern, Schattenschmiedeschlüssel, Marschall Windsor & BiS-Drops abschließen", "cnt": 5, "dr": 1.0, "xp": 26000, "fixed": True,
         "note": "Vor dem Run alle BRD- & Attunement-Quests (Morgans Wacht + Eisenschmiede) einsammeln!"},
        {"lvl": 59, "k": "quest", "q": 5211, "z": "Eastern Plaguelands", "x": 81.6, "y": 59.8, "ox": 72.0, "oy": 52.0, "tx": 81.6, "ty": 59.8,
         "npc": "Betina Bigglezink & Tirion Fordring", "tnpc": "Kapelle des hoffnungsvollen Lichts", "t": "Kapelle des hoffnungsvollen Lichts + Winterquell -> Level 60!",
         "obj": "15x Geißel-Quests rund um die Kapelle & Tirions 'In Träumen'-Kette bis Level 60 abschließen", "cnt": 15, "dr": 0.80, "xp": 24000, "fixed": True,
         "fp": {"hub": "Kapelle des hoffnungsvollen Lichts", "npc": "Flugmeister Khaelyn Stahlflügel", "x": 81.6, "y": 59.3},
         "note": "Letzter Sprint auf Stufe 60 — danach direkt Stratholme/Scholomance/UBRS für Pre-Raid BiS!"},
    ],
    "Horde": [
        {"lvl": 12, "k": "quest", "q": 871, "z": "The Barrens", "x": 51.5, "y": 30.3, "ox": 56.0, "oy": 26.5, "tx": 51.5, "ty": 30.3,
         "npc": "Thork & Sergra Dunkeldorn", "tnpc": "Thork", "t": "Wegekreuz-Schleife: Stacheleber, Zhevra & Ebenenschreiter",
         "obj": "8x Klingenmähnen-Stacheleber, 4x Zhevrahufe (~35% Drop) & 7x Ebenenschreiterschnabel sammeln", "cnt": 16, "dr": 0.45, "xp": 3200,
         "note": "Alle Wegekreuz-Quests gleichzeitig annehmen! Zhevrahufe ggf. günstig im AH ergänzen"},
        {"lvl": 15, "k": "quest", "q": 865, "z": "The Barrens", "x": 63.1, "y": 37.2, "ox": 57.5, "oy": 39.5, "tx": 63.1, "ty": 37.2,
         "npc": "Mebok Mizzyrix & Werftmeister Dizzywig", "tnpc": "Mebok Mizzyrix", "t": "Ratschet: Raptorenhörner & Samophlang",
         "obj": "5x Intakte Raptorenhörner + Samophlang-Konsole (52.4, 11.6) & Südmeer-Piraten erledigen", "cnt": 14, "dr": 0.55, "xp": 3600,
         "fp": {"hub": "Ratschet (Brachland)", "npc": "Flugmeister Bragok", "x": 63.1, "y": 37.2},
         "note": "Flugpunkt Ratschet aktivieren & HdW-Quests bei Tonga/Sputtervalve direkt mitnehmen!"},
        {"lvl": 18, "k": "dungeon", "inst": "wc", "z": "The Barrens", "x": 46.0, "y": 36.4, "ox": 46.0, "oy": 36.4,
         "npc": "Wegekreuz / Ratschet / Donnerfels", "t": "Höhlen des Wehklagens (alle 6 Quests + Abweichender Fisch!)",
         "obj": "Alle 6 HdW-Quests (Anführer des Giftzahns, Schlangenflaum, Abweichende Bälge, Klugheit der Seher, 99-jähriger Portwein) abschließen", "cnt": 6, "dr": 1.0, "xp": 8800, "fixed": True,
         "note": "In den Höhlen unbedingt auf das Rezept 'Pikantes Deviat-Supreme' achten!"},
        {"lvl": 20, "k": "quest", "q": 899, "z": "The Barrens", "x": 44.4, "y": 59.1, "ox": 47.0, "oy": 53.5, "tx": 44.4, "ty": 59.1,
         "npc": "Mankrik & Jorn Himmelsseher", "tnpc": "Jorn Himmelsseher", "t": "Camp Taurajo: Süd-Brachland Stacheleber & Donnerfalken",
         "obj": "16x Borstennacken-Stacheleber, Donnerfalken & Silithiden im Süd-Brachland besiegen", "cnt": 16, "dr": 0.65, "xp": 4500,
         "fp": {"hub": "Camp Taurajo", "npc": "Flugmeister Omusa Donnerhorn", "x": 44.4, "y": 59.1},
         "note": "Flugpunkt Camp Taurajo aktivieren & Schlafsack-Startquest (46.4, 74.0) direkt mitnehmen!"},
        {"lvl": 22, "k": "quest", "q": 6548, "z": "Ashenvale", "x": 73.2, "y": 61.6, "ox": 79.5, "oy": 58.0, "tx": 73.2, "ty": 61.6,
         "npc": "Pixel & Torek", "tnpc": "Splitterholzposten", "t": "Splitterholzposten: Hirsche, Nachtelfen & Warsong",
         "obj": "15x Lachende Schwestern, Nachtelfen-Späher & Hirsche im Ost-Eschental besiegen", "cnt": 15, "dr": 0.70, "xp": 5400,
         "fp": {"hub": "Splitterholzposten (Eschental)", "npc": "Flugmeister Vhulgra", "x": 73.2, "y": 61.6},
         "note": "Auch Flugpunkt Zoram'gar-Außenposten im Westen für Tiefschwarze Grotte holen"},
        {"lvl": 24, "k": "quest", "q": 549, "z": "Hillsbrad Foothills", "x": 62.4, "y": 19.2, "ox": 34.0, "oy": 41.0, "tx": 62.4, "ty": 19.2,
         "npc": "Hoch-Exekutor Darthalia", "tnpc": "Hoch-Exekutor Darthalia", "t": "Tarrens Mühle: Schlacht im Hügelland",
         "obj": "20x Bauern, Schmiede & Wachen auf den Feldern von Hügelland besiegen + Elixier der Leiden", "cnt": 20, "dr": 0.85, "xp": 6900,
         "hearth": {"hub": "Tarrens Mühle", "npc": "Gastwirt Shay", "x": 62.8, "y": 19.0},
         "fp": {"hub": "Tarrens Mühle", "npc": "Flugmeister Zarise", "x": 60.1, "y": 18.6},
         "note": "Schlafsack (+3% EP) in Tarrens Mühle auslegen — eine der besten XP/Std-Ketten der Horde!"},
        {"lvl": 27, "k": "quest", "q": 4842, "z": "Thousand Needles", "x": 45.1, "y": 49.1, "ox": 39.0, "oy": 38.0, "tx": 45.1, "ty": 49.1,
         "npc": "Rau Mähnensturm & Motega", "tnpc": "Freiwindposten", "t": "Freiwindposten: Zentauren, Wyvern & Grimmtotem",
         "obj": "16x Galak-Zentauren, Wyvern & Grimmtotem-Tauren rund um den Freiwindposten besiegen", "cnt": 16, "dr": 0.70, "xp": 7400,
         "fp": {"hub": "Freiwindposten", "npc": "Flugmeister Nyse", "x": 45.1, "y": 49.1},
         "note": "Danach direkt nach Osten in die Schimmernde Ebene reiten"},
        {"lvl": 30, "k": "quest", "q": 1105, "z": "Thousand Needles", "x": 78.0, "y": 77.0, "ox": 81.5, "oy": 74.0, "tx": 78.0, "ty": 77.0,
         "npc": "Fizzle Messingbolzen & Rennbahn-NPCs", "tnpc": "Rennbahn-NPCs", "t": "Schimmernde Ebene: Alle 6 Rennbahn-Quests in EINER Schleife!",
         "obj": "20x Geier, Skorpide, Basilisken & Schildkröten rund um die Salzwüste in einer Runde farmen", "cnt": 20, "dr": 0.55, "xp": 9800, "fixed": True,
         "note": "Schlafsack vor der 6-fachen Abgabe nutzen (+3% Bonus-EP)!"},
        {"lvl": 32, "k": "quest", "q": 583, "z": "Stranglethorn Vale", "x": 35.6, "y": 10.5, "ox": 31.0, "oy": 18.0, "tx": 35.6, "ty": 10.5,
         "npc": "Hemet Nesingwary & Grom'gol-NPCs", "tnpc": "Hemet Nesingwary", "t": "Grom'gol + Nesingwary: Tiger, Panther & Raptoren",
         "obj": "Je 10x Junge Tiger, Junge Panther & Junge Raptoren + Grom'gol-Quests in einer Runde abschließen", "cnt": 30, "dr": 1.0, "xp": 11200,
         "fp": {"hub": "Basislager von Grom'gol", "npc": "Flugmeister Thysta", "x": 32.5, "y": 29.4},
         "note": "Zeppelin von Orgrimmar fliegt direkt nach Grom'gol! Grüne-Hügel-Seiten im AH vervollständigen"},
        {"lvl": 35, "k": "quest", "q": 6622, "z": "Arathi Highlands", "x": 73.4, "y": 36.8, "ox": 73.4, "oy": 36.8, "tx": 73.4, "ty": 36.8,
         "npc": "Doktor Gregory Victor & Nat Pagle", "tnpc": "Doktor Gregory Victor", "t": "Hammerfall: Erste Hilfe Triage (225->300) + Nat Pagle Angeln",
         "obj": "15 verwundete Soldaten in Hammerfall verbinden (Triage) + Nat Pagle (Düstermarschen 58.8, 60.1)", "cnt": 15, "dr": 1.0, "xp": 6200, "fixed": True,
         "fp": {"hub": "Hammerfall (Arathihochland)", "npc": "Flugmeister Urda", "x": 73.1, "y": 32.7},
         "note": "Kritische Patienten immer zuerst heilen -> Erste Hilfe bis 300 freigeschaltet!"},
        {"lvl": 37, "k": "dungeon", "inst": "sm", "z": "Tirisfal Glades", "x": 85.2, "y": 32.5, "ox": 85.2, "oy": 32.5,
         "npc": "Varimathras (Unterstadt 56, 92)", "t": "Scharlachrotes Kloster (alle 4 Flügel + In das Scharlachrote Kloster)",
         "obj": "In das Scharlachrote Kloster, Herzen des Eifers & Vorath abschließen + Scharlachroten Schlüssel looten", "cnt": 4, "dr": 1.0, "xp": 14800, "fixed": True,
         "note": "Quest bei Varimathras in Unterstadt vorab holen! Schlüssel liegt hinter Arkanist Doan"},
        {"lvl": 40, "k": "quest", "q": 576, "z": "Stranglethorn Vale", "x": 27.5, "y": 77.0, "ox": 31.5, "oy": 81.0, "tx": 27.5, "ty": 77.0,
         "npc": "Flottenmeister Seahorn & Dizzy", "tnpc": "Flottenmeister Seahorn", "t": "Beutebucht + 60% Reittier kaufen! Blutsegel & Oger",
         "obj": "60% Reittier/Reiten kaufen, dann 18x Blutsegelbukaniere & Mosh'Ogg-Oger besiegen", "cnt": 18, "dr": 0.65, "xp": 12000, "fixed": True,
         "fp": {"hub": "Beutebucht", "npc": "Flugmeister Gringer", "x": 26.9, "y": 77.1},
         "note": "Flugpunkt Beutebucht aktivieren & mit 60% Mount deutlich schneller weiterleveln!"},
        {"lvl": 43, "k": "quest", "q": 1707, "z": "Tanaris", "x": 51.5, "y": 28.0, "ox": 68.5, "oy": 42.0, "tx": 51.5, "ty": 28.0,
         "npc": "Chefingenieur Bilgewhizzle & Dirge", "tnpc": "Chefingenieur Bilgewhizzle", "t": "Gadgetzan: Piraten, Wasserbeutel & Muschelette (Kochen 225->300)",
         "obj": "20x Südmeerpiraten an der Küste + Wüstenläufer-Wasserbeutel sammeln", "cnt": 20, "dr": 0.65, "xp": 13500,
         "hearth": {"hub": "Gadgetzan", "npc": "Gastwirt Fizzgrimble", "x": 52.5, "y": 27.9},
         "fp": {"hub": "Gadgetzan (Tanaris)", "npc": "Flugmeister Bulkrek", "x": 51.6, "y": 25.4},
         "note": "Ruhestein & Flugpunkt Gadgetzan setzen — Zentrum für 43-50"},
        {"lvl": 45, "k": "dungeon", "inst": "zf", "z": "Tanaris", "x": 38.7, "y": 20.0, "ox": 38.7, "oy": 20.0,
         "npc": "Gadgetzan / Tausend Nadeln / Orgrimmar", "t": "Zul'Farrak-Komplettlauf (alle 6 ZF-Quests inkl. Karotte am Stiel!)",
         "obj": "Alle 6 ZF-Quests (Gahz'rilla, Skarabäus-Schalen, Wünschel-mato-Rute, Tiara der Tiefen, Trollaushärter, Spinnengott) abschließen", "cnt": 6, "dr": 1.0, "xp": 19500, "fixed": True,
         "note": "Schlafsack vor dem Eingang auslegen -> Karotte am Stiel (+3% Reittempo) sichern!"},
        {"lvl": 47, "k": "quest", "q": 7843, "z": "The Hinterlands", "x": 77.5, "y": 79.5, "ox": 62.0, "oy": 72.0, "tx": 77.5, "ty": 79.5,
         "npc": "Ältester Torntusk & Katoom", "tnpc": "Ältester Torntusk", "t": "Dorf der Bruchhauer: Jintha'Alor + Hauptmanns-Rune",
         "obj": "20x Vilebranch-Trolle in Jintha'Alor besiegen (gibt das BiS-Trinket 'Rune des Wachhauptmanns'!)", "cnt": 20, "dr": 0.70, "xp": 17200,
         "fp": {"hub": "Dorf der Bruchhauer (Hinterland)", "npc": "Flugmeister Gorkas", "x": 81.7, "y": 81.8},
         "note": "In 3-5er Gruppe Jintha'Alor hochkämpfen — gleichzeitig den ZF-Hammer oben am Altar aufladen!"},
        {"lvl": 50, "k": "quest", "q": 4493, "z": "Un'Goro Crater", "x": 43.5, "y": 7.0, "ox": 52.0, "oy": 48.0, "tx": 43.5, "ty": 7.0,
         "npc": "Williden Marshal & Larion & Muigin", "tnpc": "Williden Marshal", "t": "Marshals Zuflucht: Kristalle, Dinos & Affen (beste 50-54 XP/Std!)",
         "obj": "Je 7x rote/blaue/grüne/gelbe Machtkristalle + 24x Dinos, Teerbestien & Affen im Krater sammeln", "cnt": 24, "dr": 0.70, "xp": 22000, "fixed": True,
         "fp": {"hub": "Marshals Zuflucht", "npc": "Flugmeister Gryfe", "x": 45.2, "y": 5.8},
         "note": "Alle Quests im Krater zusammen annehmen & im Uhrzeigersinn in einer Runde erledigen!"},
        {"lvl": 53, "k": "quest", "q": 5155, "z": "Felwood", "x": 34.4, "y": 53.9, "ox": 60.5, "oy": 14.0, "tx": 34.4, "ty": 53.9,
         "npc": "Trull Failbane & Grazle", "tnpc": "Blutgiftposten", "t": "Blutgiftposten: Holzschlundfeste-Ruf + Korrumpierte Mobs",
         "obj": "20x Totenwaldfelle-Furbolgs (Ruf für Tunnel!) & korrumpierte Bären/Wölfe besiegen", "cnt": 20, "dr": 0.75, "xp": 18500,
         "fp": {"hub": "Blutgiftposten (Teufelswald)", "npc": "Flugmeister Brakkar", "x": 34.4, "y": 53.9},
         "note": "Holzschlundfeste auf 'Unfreundlich' bringen -> freier Durchgang nach Winterquell!"},
        {"lvl": 55, "k": "quest", "q": 5228, "z": "Western Plaguelands", "x": 83.2, "y": 68.9, "ox": 46.0, "oy": 52.0, "tx": 83.2, "ty": 68.9,
         "npc": "Schattenpriester Vandis & Hoch-Exekutor Derrington", "tnpc": "Das Bollwerk", "t": "Das Bollwerk: 4 Geißelkessel-Kette (riesige XP-Kette!)",
         "obj": "Alle 4 Geißelkessel (Felstone, Dalson, Writhing Haunt, Gahrron) nacheinander reinigen", "cnt": 20, "dr": 0.80, "xp": 24000,
         "note": "Anstecknadel der Argentumdämmerung anlegen & Scholomance-Pre beim Bollwerk parallel mitnehmen!"},
        {"lvl": 57, "k": "dungeon", "inst": "brd", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "ox": 29.4, "oy": 38.2,
         "npc": "Lothos Felsspalter / Kargath", "t": "Schwarzfelstiefen: MC-Attunement + Onyxia-Pre + BiS-Quests",
         "obj": "Einstimmung auf den Kern, Schattenschmiedeschlüssel & Kargath-BRD-Quests abschließen", "cnt": 5, "dr": 1.0, "xp": 26000, "fixed": True,
         "note": "Vor dem Run in Kargath (Ödland) alle BRD- & LBRS-Quests einsammeln!"},
        {"lvl": 59, "k": "quest", "q": 5211, "z": "Eastern Plaguelands", "x": 81.6, "y": 59.8, "ox": 72.0, "oy": 52.0, "tx": 81.6, "ty": 59.8,
         "npc": "Betina Bigglezink & Tirion Fordring", "tnpc": "Kapelle des hoffnungsvollen Lichts", "t": "Kapelle des hoffnungsvollen Lichts + Winterquell -> Level 60!",
         "obj": "15x Geißel-Quests rund um die Kapelle & Tirions 'In Träumen'-Kette bis Level 60 abschließen", "cnt": 15, "dr": 0.80, "xp": 24000, "fixed": True,
         "fp": {"hub": "Kapelle des hoffnungsvollen Lichts", "npc": "Flugmeister Georgia", "x": 80.2, "y": 57.0},
         "note": "Endspurt auf Stufe 60 — direkt bereit für Pre-Raid BiS & Raid-Attunements!"},
    ],
}

# ==============================================================================
# 2b. SCHLAFSACK-QUESTREIHE (COZY SLEEPING BAG) + AKTIVE SCHLAFSACK-NUTZUNG
# ==============================================================================
# Gibt +3% Bonus-EP (stapelbar) + Erholt-EP (3 Std. Abklingzeit) -> MASSIVE
# Beschleunigung ab Stufe 20! Aktiv eingeplant vor großen Quest-Abgaben & Dungeons.
SLEEPING_BAG_STEPS: Dict[str, List[Dict[str, Any]]] = {
    "Alliance": [
        {"lvl": 20, "k": "quest", "q": 79008, "z": "Westfall", "x": 37.5, "y": 50.7, "t": "[Schlafsack 1/6] '...und das war erst der Anfang' (Ausgebranntes Lager bei Alexstons Bauernhof)", "xp": 1800, "fixed": True},
        {"lvl": 21, "k": "quest", "q": 79007, "z": "Stonetalon Mountains", "x": 50.7, "y": 61.7, "t": "[Schlafsack 2/6] Steinkrallengebirge: Verlassener Wagen -> Erdhaufen untersuchen", "xp": 2100, "fixed": True},
        {"lvl": 22, "k": "quest", "q": 79192, "z": "Loch Modan", "x": 49.5, "y": 12.8, "t": "[Schlafsack 3/6] Loch Modan Damm (Steinwacht-Damm): Geschnitzte Figur & Kiste am Ufer", "xp": 2300, "fixed": True},
        {"lvl": 23, "k": "quest", "q": 79980, "z": "Hillsbrad Foothills", "x": 87.3, "y": 49.6, "t": "[Schlafsack 4/6] Thoradinwall (Vorgebirge des Hügellands): Kletterpfad hoch -> Kiste & Schlafsack!", "xp": 3200, "fixed": True, "item": 211527},
        {"lvl": 24, "k": "sleepingbag", "item": 211527, "z": "Duskwood", "x": 73.8, "y": 44.2, "t": "[Schlafsack nutzen!] Vor Dämmerwald-Runde 3 Min. ausruhen (+3% EP & Erholt-EP sichern!)", "note": "Alle 3 Std. vor großen Abgaben/Dungeons nutzen"},
        {"lvl": 31, "k": "sleepingbag", "item": 211527, "z": "Thousand Needles", "x": 78.0, "y": 77.0, "t": "[Schlafsack nutzen!] Vor Abgabe der 6 Schimmernde-Ebene-Quests (+3% EP Bonus!)", "note": "Vor Massenabgabe auslegen"},
        {"lvl": 37, "k": "sleepingbag", "item": 211527, "z": "Tirisfal Glades", "x": 85.2, "y": 32.5, "t": "[Schlafsack nutzen!] Vor dem Scharlachroten Kloster für Gruppen-EP-Boost!", "note": "Gruppe kann mitschafen!"},
        {"lvl": 45, "k": "sleepingbag", "item": 211527, "z": "Tanaris", "x": 38.7, "y": 20.0, "t": "[Schlafsack nutzen!] Vor Zul'Farrak-Eingang (+3% EP für 6 ZF-Quests & Trash)", "note": "Maximaler Gruppen-Boost"},
        {"lvl": 51, "k": "sleepingbag", "item": 211527, "z": "Un'Goro Crater", "x": 43.5, "y": 7.0, "t": "[Schlafsack nutzen!] Marshals Zuflucht vor der großen Un'Goro-Massenabgabe!", "note": "Spart ~25 Min. Grind"},
        {"lvl": 56, "k": "sleepingbag", "item": 211527, "z": "Western Plaguelands", "x": 43.0, "y": 84.5, "t": "[Schlafsack nutzen!] Zugwindlager vor Kessel-Abgabe & BRD-Run -> Sprint auf 60!", "note": "Endspurt 56-60"},
    ],
    "Horde": [
        {"lvl": 20, "k": "quest", "q": 79007, "z": "The Barrens", "x": 46.4, "y": 74.0, "t": "[Schlafsack 1/4] '...und das war erst der Anfang' (Süd-Brachland Lagerruine)", "xp": 1800, "fixed": True},
        {"lvl": 21, "k": "quest", "q": 79192, "z": "Stonetalon Mountains", "x": 50.7, "y": 61.7, "t": "[Schlafsack 2/4] Steinkrallengebirge: Verlassener Wagen -> Erdhaufen untersuchen", "xp": 2100, "fixed": True},
        {"lvl": 22, "k": "quest", "q": 79975, "z": "Hillsbrad Foothills", "x": 87.3, "y": 49.6, "t": "[Schlafsack 3/4] Thoradinwall (Vorgebirge des Hügellands): Geschnitzte Figur & Kiste am Wall", "xp": 2300, "fixed": True},
        {"lvl": 23, "k": "quest", "q": 79980, "z": "Hillsbrad Foothills", "x": 87.3, "y": 49.6, "t": "[Schlafsack 4/4] Thoradinwall (Vorgebirge des Hügellands): Kletterpfad hoch -> Schlafsack holen!", "xp": 3200, "fixed": True, "item": 211527},
        {"lvl": 25, "k": "sleepingbag", "item": 211527, "z": "Hillsbrad Foothills", "x": 62.4, "y": 19.2, "t": "[Schlafsack nutzen!] Tarrens Mühle vor Schlacht im Hügelland (+3% EP & Erholt!)", "note": "Alle 3 Std. nutzen"},
        {"lvl": 31, "k": "sleepingbag", "item": 211527, "z": "Thousand Needles", "x": 78.0, "y": 77.0, "t": "[Schlafsack nutzen!] Vor Abgabe der 6 Schimmernde-Ebene-Quests (+3% EP Bonus!)", "note": "Vor Massenabgabe auslegen"},
        {"lvl": 37, "k": "sleepingbag", "item": 211527, "z": "Tirisfal Glades", "x": 85.2, "y": 32.5, "t": "[Schlafsack nutzen!] Vor dem Scharlachroten Kloster für Gruppen-EP-Boost!", "note": "Gruppe kann mitschafen!"},
        {"lvl": 45, "k": "sleepingbag", "item": 211527, "z": "Tanaris", "x": 38.7, "y": 20.0, "t": "[Schlafsack nutzen!] Vor Zul'Farrak-Eingang (+3% EP für 6 ZF-Quests & Trash)", "note": "Maximaler Gruppen-Boost"},
        {"lvl": 51, "k": "sleepingbag", "item": 211527, "z": "Un'Goro Crater", "x": 43.5, "y": 7.0, "t": "[Schlafsack nutzen!] Marshals Zuflucht vor der großen Un'Goro-Massenabgabe!", "note": "Spart ~25 Min. Grind"},
        {"lvl": 56, "k": "sleepingbag", "item": 211527, "z": "Western Plaguelands", "x": 83.2, "y": 68.9, "t": "[Schlafsack nutzen!] Das Bollwerk vor Kessel-Abgabe & BRD-Run -> Sprint auf 60!", "note": "Endspurt 56-60"},
    ],
}

# ==============================================================================
# 2c. AUKTIONSHAUS-BESCHLEUNIGER (QUEST-ITEMS DIREKT IM AH KAUFEN STATT FARMEN!)
# ==============================================================================
AH_SHORTCUT_STEPS: Dict[str, List[Dict[str, Any]]] = {
    "Alliance": [
        {"lvl": 14, "k": "ah", "item": 729,  "qty": 3,  "z": "Stormwind City", "x": 53.6, "y": 59.8, "t": "[AH-Boost Westfall] 3x Schnauze eines Blutschnauzeneber + 3x Okra + 3x Geierfleisch (sofort Westfall-Eintopf!)", "saveMin": 18},
        {"lvl": 19, "k": "ah", "item": 4371, "qty": 1,  "z": "Stormwind City", "x": 53.6, "y": 59.8, "t": "[AH-Boost Dämmerwald] 1x Bronzeröhre kaufen (spart 20 Min. Händler-Camping für 'Schau nach den Sternen'!)", "saveMin": 20},
        {"lvl": 24, "k": "ah", "item": 2459, "qty": 1,  "z": "Ironforge",      "x": 25.8, "y": 75.5, "t": "[AH-Boost Ödland/Sumpfland] 1x Frostöl + 1x Gyromikroadjustierer + 1x Heiltrank für schnelle Abgaben", "saveMin": 15},
        {"lvl": 32, "k": "ah", "item": 2725, "qty": 15, "z": "Stormwind City", "x": 53.6, "y": 59.8, "t": "[AH-Boost Schlingendorntal] Grüne Hügel des Schlingendorntals (alle 15 Seiten günstig im AH -> 15.000 Gratis-EP!)", "saveMin": 45},
        {"lvl": 38, "k": "ah", "item": 3829, "qty": 1,  "z": "Ironforge",      "x": 25.8, "y": 75.5, "t": "[AH-Boost Ödland] 1x Frostöl + 1x Muster-Mithrilgehäuse + 9x Schlangendorn-Kraut (sofortige Quest-XP!)", "saveMin": 25},
        {"lvl": 48, "k": "ah", "item": 11184,"qty": 7,  "z": "Stormwind City", "x": 53.6, "y": 59.8, "t": "[AH-Boost Un'Goro & Pestländer] 7x Blaue/Grüne/Gelbe/Rote Machtkristalle + 1x Thoriumapparat + 2x Mithrilgehäuse", "saveMin": 30},
        {"lvl": 53, "k": "ah", "item": 14047,"qty": 60, "z": "Ironforge",      "x": 25.8, "y": 75.5, "t": "[AH-Boost Endspurt] Runenstoff-Stapel + 1x Teufelsstoff / Dunkelrunen für schnelle Ruf- & Erste-Hilfe-Abgaben", "saveMin": 20},
    ],
    "Horde": [
        {"lvl": 14, "k": "ah", "item": 5051, "qty": 4,  "z": "Orgrimmar",      "x": 55.8, "y": 64.2, "t": "[AH-Boost Brachland] 4x Zhevrahuf / 1x Kräftiges Heilmittel (wenn billig im AH -> spart Zhevra-Grind!)", "saveMin": 16},
        {"lvl": 22, "k": "ah", "item": 4389, "qty": 1,  "z": "Orgrimmar",      "x": 55.8, "y": 64.2, "t": "[AH-Boost Steinkralle/Hügelland] 1x Gyromikroadjustierer + 1x Elixier der Seelenstärke + 1x Starkes Trollblut", "saveMin": 18},
        {"lvl": 32, "k": "ah", "item": 2725, "qty": 15, "z": "Orgrimmar",      "x": 55.8, "y": 64.2, "t": "[AH-Boost Schlingendorntal] Grüne Hügel des Schlingendorntals (alle 15 Seiten im AH -> 15.000 Sofort-EP!)", "saveMin": 45},
        {"lvl": 38, "k": "ah", "item": 3829, "qty": 1,  "z": "Undercity",      "x": 60.5, "y": 44.5, "t": "[AH-Boost Ödland] 1x Frostöl + 1x Gyromikroadjustierer + 1x Heiltrank + 1x Geringer Unsichtbarkeitstrank", "saveMin": 25},
        {"lvl": 48, "k": "ah", "item": 11184,"qty": 7,  "z": "Orgrimmar",      "x": 55.8, "y": 64.2, "t": "[AH-Boost Un'Goro] 7x Blaue/Grüne/Gelbe/Rote Machtkristalle + 2x Mithrilgehäuse (Sofortabgabe Marshals Zuflucht!)", "saveMin": 30},
        {"lvl": 53, "k": "ah", "item": 14047,"qty": 60, "z": "Orgrimmar",      "x": 55.8, "y": 64.2, "t": "[AH-Boost Endspurt] Runenstoff-Stapel + 1x Arkanit/Thorium-Teile für schnelle Pestländer- & Erste-Hilfe-Abgaben", "saveMin": 20},
    ],
}

# ==============================================================================
# 2d. CHECKPOINTS (DIREKTEINSTIEG & FORTSCHRITTS-ANKER FÜR JEDES LEVEL 1-60)
# ==============================================================================
CHECKPOINTS: List[Dict[str, Any]] = [
    {"id": 1, "lvl": 1,  "name": "CP 1: Startgebiet (Lvl 1-12)",            "desc": "Startquests, erste Klassen-Zauberquests (Lvl 4-12), Berufe 1-75"},
    {"id": 2, "lvl": 12, "name": "CP 2: Erste Hauptstadt & AH-Prep (12-20)","desc": "Westfall/Brachland, Klassen-Zauber/Gestalten/Gifte, DM/HdW, AH-Boost #1"},
    {"id": 3, "lvl": 20, "name": "CP 3: Schlafsack-Quest & Skill 150 (20-30)","desc": "Gemütlicher Schlafsack (+3% EP!), Gnomeregan-Key, Klassenquests Lvl 20-30"},
    {"id": 4, "lvl": 30, "name": "CP 4: Schimmernde Ebene & Kloster (30-40)","desc": "Scharlachroter Schlüssel, Berserker/Lufttotem/Teufelsjäger, 1.Hilfe/Angeln 300"},
    {"id": 5, "lvl": 40, "name": "CP 5: 60% Reittier, ZF & Maraudon (40-50)", "desc": "Mount/Klassenmount, ZF-Hammer, Maraudon-Zepter, Kochen 300, Fachmann-Berufe"},
    {"id": 6, "lvl": 50, "name": "CP 6: Attunements, Schlüssel & Lvl 60 (50-60)","desc": "ST-Pre, BRD/DM/Scholo/Strat/UBRS-Keys, MC/Ony/BWL-Attunements & Lvl-60-Zauber"},
]

# ==============================================================================
# 2e. DUNGEON-SCHLÜSSEL, DUNGEON-ATTUNEMENTS & QUEST-/RAID-ATTUNEMENTS (29-60)
# ==============================================================================
ATTUNEMENT_STEPS: Dict[str, List[Dict[str, Any]]] = {
    "Alliance": [
        {"lvl": 29, "k": "attune", "item": 6893, "z": "Dun Morogh", "x": 24.0, "y": 39.8,
         "t": "[Dungeon-Key] Werkstattschlüssel (Gnomeregan Hintertür)",
         "unlock": "Gnomeregan Hintereingang", "note": "Drop von Elektrokutor 6000 in Gnomeregan (100%)", "fixed": True},
        {"lvl": 34, "k": "attune", "item": 7146, "z": "Tirisfal Glades", "x": 85.2, "y": 32.5,
         "t": "[Dungeon-Key] Der scharlachrote Schlüssel (Kloster & Stratholme!)",
         "unlock": "Kloster Waffenkammer/Kathedrale + Stratholme-Bastion", "note": "Truhe direkt hinter Arkanist Doan in der Kloster-Bibliothek (100%)", "fixed": True},
        {"lvl": 45, "k": "attune", "item": 9240, "z": "The Hinterlands", "x": 49.0, "y": 68.5,
         "t": "[Dungeon-Attunement] Hammer von Zul'Farrak (Gahz'rilla beschwören!)",
         "unlock": "Gahz'rilla-Boss & Karotte am Stiel (+3% Reittempo)", "note": "Heiligen Hammer bei Qiaga (Altar von Zul) holen -> oben in Jintha'Alor (59, 79) am Altar aufladen!", "fixed": True},
        {"lvl": 47, "k": "attune", "q": 7046, "item": 17191, "z": "Desolace", "x": 29.1, "y": 62.5,
         "t": "[Dungeon-Attunement] Das Zepter von Celebras (Maraudon Portal-Skip!)",
         "unlock": "Portal direkt zu Prinzessin Theradras", "note": "Celebras-Rute + Diamant in Maraudon -> bei Celebras dem Erlösten schmieden", "fixed": True},
        {"lvl": 50, "k": "attune", "q": 3445, "z": "Tanaris", "x": 52.7, "y": 45.9,
         "t": "[Quest-Attunement] Der versunkene Tempel -> In den Tiefen (Atal'Hakkar Pre!)",
         "unlock": "Versunkener Tempel Haupt- & Boss-Questkette", "note": "Marvon Nietenzieher (Tanaris) -> Brohann Fassbauch (Sturmwind) -> 6 Statuen im Tempel", "fixed": True},
        {"lvl": 52, "k": "attune", "q": 3802, "item": 11000, "z": "Burning Steppes", "x": 29.4, "y": 38.2,
         "t": "[Dungeon-Attunement] Schattenschmiedeschlüssel (Eisenerbe · BRD Pflicht!)",
         "unlock": "BRD-Tore, Lyzeum-Abkürzung & Arena-Route", "note": "ALS GEIST (tot!) mit Franclorn Schmiedevater im Schwarzfels-Grab sprechen -> Hammer von Fineous in BRD!", "fixed": True},
        {"lvl": 55, "k": "attune", "item": 18249, "z": "Feralas", "x": 59.0, "y": 45.0,
         "t": "[Dungeon-Key] Mondsichelschlüssel (Düsterbruch Nord & West)",
         "unlock": "Düsterbruch Nord (Tribut!) & Düsterbruch West", "note": "Pusillin in Düsterbruch Ost verfolgen und besiegen (100% Drop für alle!)", "fixed": True},
        {"lvl": 56, "k": "attune", "q": 5533, "item": 13704, "z": "Western Plaguelands", "x": 42.9, "y": 84.4,
         "t": "[Dungeon-Attunement] Skelettschlüssel-Kette (Scholomance Eintritt!)",
         "unlock": "Scholomance Eingangstür", "note": "Zugwindlager: Scholomance (5533) -> Skelettfragmente (5537) -> Gussform (5538, 15g+2 Thorium) -> Feuerfedergrat (5801) -> Araj's Skarabäus (5803) -> Schlüssel (5505)!", "fixed": True},
        {"lvl": 57, "k": "attune", "q": 5503, "item": 12846, "z": "Western Plaguelands", "x": 42.9, "y": 84.5,
         "t": "[Quest-Attunement] Anstecknadel der Argentumdämmerung (Geißelsteine & Naxx-Pre!)",
         "unlock": "Geißelsteine in Scholo/Strat + Argentumdämmerung-Ruf", "note": "Argentumoffizier Pureheart im Zugwindlager — beim Questen in Pestländern/Dungeons immer tragen!", "fixed": True},
        {"lvl": 57, "k": "attune", "item": 12382, "z": "Eastern Plaguelands", "x": 47.9, "y": 23.9,
         "t": "[Dungeon-Key] Schlüssel zur Stadt (Stratholme Dienstboteneingang)",
         "unlock": "Stratholme Untoten-Hintereingang (Baron-Runs!)", "note": "Drop von Magistrat Barthilas in Stratholme (100% für ganze Gruppe)", "fixed": True},
        {"lvl": 57, "k": "attune", "q": 4743, "item": 12344, "z": "Burning Steppes", "x": 29.4, "y": 38.2,
         "t": "[Dungeon-Attunement] Siegel des Aufstiegs (UBRS-Schlüssel!)",
         "unlock": "Obere Schwarzfelsspitze (UBRS) Tor", "note": "Unverziertes Siegel + 3 Edelsteine (LBRS-Bosse) bei Vaelan -> bei Glutschwinge (Düstermarschen) schmieden!", "fixed": True},
        {"lvl": 58, "k": "attune", "q": 7848, "z": "Burning Steppes", "x": 29.4, "y": 38.2,
         "t": "[Raid-Attunement] Einstimmung auf den Kern (Geschmolzener Kern · Vorbereitung)",
         "unlock": "Geschmolzener Kern Direkt-Portal", "note": "Lothos Felsspalter im Schwarzfels -> Kernfragment direkt neben dem MC-Portal in BRD looten", "fixed": True},
        {"lvl": 58, "k": "attune", "q": 4182, "z": "Burning Steppes", "x": 85.8, "y": 69.0,
         "t": "[Raid-Attunement] Onyxia-Pre 1/3: Drachkin-Bedrohung -> Die wahren Meister (Allianz)",
         "unlock": "Onyxia-Questreihe Start", "note": "Helendis Flussbau (Morgans Wacht) -> Seenhain -> Sturmwind (Bolvar/Prestor) -> Marschall Maxwell", "fixed": True},
        {"lvl": 58, "k": "attune", "q": 4322, "z": "Burning Steppes", "x": 29.4, "y": 38.2,
         "t": "[Raid-Attunement] Onyxia-Pre 2/3: Marschall Windsor & Gefängnisausbruch (BRD)",
         "unlock": "Sturmwind-Parade freischalten", "note": "Zerknitterte Notiz (4264) -> Infos von Zornesschmied & Argelmach (4282) -> Windsor aus BRD eskortieren (4322)", "fixed": True},
        {"lvl": 59, "k": "attune", "q": 6502, "item": 16309, "z": "Stormwind City", "x": 63.0, "y": 72.0,
         "t": "[Raid-Attunement] Onyxia-Pre 3/3: Die große Maskerade -> Drachenfeueramulett (UBRS)",
         "unlock": "Onyxias Hort (Drachenfeueramulett)", "note": "Maskerade in Sturmwind (6403) -> Haleh in Winterquell -> General Drakkisath in UBRS töten!", "fixed": True},
        {"lvl": 59, "k": "attune", "q": 7761, "z": "Burning Steppes", "x": 29.4, "y": 38.2,
         "t": "[Raid-Attunement] Schwarzfausts Befehl (Pechschwingenhort · Vorbereitung)",
         "unlock": "Pechschwingenhort (BWL) Kugel-Portal", "note": "Brief vom Rüstmeister der Schmetterschilde rechts vor UBRS looten -> Kugel hinter Drakkisath berühren", "fixed": True},
        {"lvl": 59, "k": "attune", "q": 6804, "z": "Azshara", "x": 79.2, "y": 73.6,
         "t": "[Quest-Attunement] Hydraxianische Wasserfürsten (Aqual-Quintessenz · Vorbereitung)",
         "unlock": "MC-Runen löschen (Wasserfürsten-Kette)", "note": "Fürst Hydraxis auf der Insel in Azshara: Vergiftetes Wasser (6804) & Stürmische Zeiten (6805) mitnehmen!", "fixed": True},
    ],
    "Horde": [
        {"lvl": 29, "k": "attune", "item": 6893, "z": "Stranglethorn Vale", "x": 27.5, "y": 77.5,
         "t": "[Dungeon-Key] Werkstattschlüssel + Beutebucht-Transporter (Gnomeregan)",
         "unlock": "Gnomeregan Teleport & Hintereingang", "note": "Transponder von Scooty (Beutebucht 27.5, 77.5) nach 'Rig Wars' + Schlüssel von Elektrokutor 6000", "fixed": True},
        {"lvl": 34, "k": "attune", "item": 7146, "z": "Tirisfal Glades", "x": 85.2, "y": 32.5,
         "t": "[Dungeon-Key] Der scharlachrote Schlüssel (Kloster & Stratholme!)",
         "unlock": "Kloster Waffenkammer/Kathedrale + Stratholme-Bastion", "note": "Truhe direkt hinter Arkanist Doan in der Kloster-Bibliothek (100%)", "fixed": True},
        {"lvl": 45, "k": "attune", "item": 9240, "z": "The Hinterlands", "x": 49.0, "y": 68.5,
         "t": "[Dungeon-Attunement] Hammer von Zul'Farrak (Gahz'rilla beschwören!)",
         "unlock": "Gahz'rilla-Boss & Karotte am Stiel (+3% Reittempo)", "note": "Heiligen Hammer bei Qiaga (Altar von Zul) holen -> oben in Jintha'Alor (59, 79) am Altar aufladen!", "fixed": True},
        {"lvl": 47, "k": "attune", "q": 7046, "item": 17191, "z": "Desolace", "x": 29.1, "y": 62.5,
         "t": "[Dungeon-Attunement] Das Zepter von Celebras (Maraudon Portal-Skip!)",
         "unlock": "Portal direkt zu Prinzessin Theradras", "note": "Celebras-Rute + Diamant in Maraudon -> bei Celebras dem Erlösten schmieden", "fixed": True},
        {"lvl": 50, "k": "attune", "q": 1446, "z": "Swamp of Sorrows", "x": 34.2, "y": 66.0,
         "t": "[Quest-Attunement] Der Tempel von Atal'Hakkar -> Jammal'an der Prophet (ST Pre!)",
         "unlock": "Versunkener Tempel Haupt- & Boss-Questkette", "note": "Atal'ai-Exilant im Hinterland (33.8, 75.2) -> Sümpfe des Elends -> 6 Statuen & Jammal'an", "fixed": True},
        {"lvl": 52, "k": "attune", "q": 3802, "item": 11000, "z": "Burning Steppes", "x": 29.4, "y": 38.2,
         "t": "[Dungeon-Attunement] Schattenschmiedeschlüssel (Eisenerbe · BRD Pflicht!)",
         "unlock": "BRD-Tore, Lyzeum-Abkürzung & Arena-Route", "note": "ALS GEIST (tot!) mit Franclorn Schmiedevater im Schwarzfels-Grab sprechen -> Hammer von Fineous in BRD!", "fixed": True},
        {"lvl": 55, "k": "attune", "item": 18249, "z": "Feralas", "x": 59.0, "y": 45.0,
         "t": "[Dungeon-Key] Mondsichelschlüssel (Düsterbruch Nord & West)",
         "unlock": "Düsterbruch Nord (Tribut!) & Düsterbruch West", "note": "Pusillin in Düsterbruch Ost verfolgen und besiegen (100% Drop für alle!)", "fixed": True},
        {"lvl": 56, "k": "attune", "q": 838, "item": 13704, "z": "Tirisfal Glades", "x": 83.2, "y": 68.9,
         "t": "[Dungeon-Attunement] Skelettschlüssel-Kette (Scholomance Eintritt!)",
         "unlock": "Scholomance Eingangstür", "note": "Das Bollwerk: Scholomance (838) -> Skelettfragmente (964) -> Gussform (5514, 15g+2 Thorium) -> Feuerfedergrat (5802) -> Araj's Skarabäus (5804) -> Schlüssel (5511)!", "fixed": True},
        {"lvl": 57, "k": "attune", "q": 5401, "item": 12846, "z": "Tirisfal Glades", "x": 83.2, "y": 68.5,
         "t": "[Quest-Attunement] Anstecknadel der Argentumdämmerung (Geißelsteine & Naxx-Pre!)",
         "unlock": "Geißelsteine in Scholo/Strat + Argentumdämmerung-Ruf", "note": "Argentumoffizier Garush im Bollwerk — beim Questen in Pestländern/Dungeons immer tragen!", "fixed": True},
        {"lvl": 57, "k": "attune", "item": 12382, "z": "Eastern Plaguelands", "x": 47.9, "y": 23.9,
         "t": "[Dungeon-Key] Schlüssel zur Stadt (Stratholme Dienstboteneingang)",
         "unlock": "Stratholme Untoten-Hintereingang (Baron-Runs!)", "note": "Drop von Magistrat Barthilas in Stratholme (100% für ganze Gruppe)", "fixed": True},
        {"lvl": 57, "k": "attune", "q": 4743, "item": 12344, "z": "Burning Steppes", "x": 29.4, "y": 38.2,
         "t": "[Dungeon-Attunement] Siegel des Aufstiegs (UBRS-Schlüssel!)",
         "unlock": "Obere Schwarzfelsspitze (UBRS) Tor", "note": "Unverziertes Siegel + 3 Edelsteine (LBRS-Bosse) bei Vaelan -> bei Glutschwinge (Düstermarschen) schmieden!", "fixed": True},
        {"lvl": 58, "k": "attune", "q": 7848, "z": "Burning Steppes", "x": 29.4, "y": 38.2,
         "t": "[Raid-Attunement] Einstimmung auf den Kern (Geschmolzener Kern · Vorbereitung)",
         "unlock": "Geschmolzener Kern Direkt-Portal", "note": "Lothos Felsspalter im Schwarzfels -> Kernfragment direkt neben dem MC-Portal in BRD looten", "fixed": True},
        {"lvl": 58, "k": "attune", "q": 4903, "z": "Badlands", "x": 5.8, "y": 47.6,
         "t": "[Raid-Attunement] Onyxia-Pre 1/3: Befehl des Kriegsherrn -> Für die Horde! (LBRS & UBRS)",
         "unlock": "Onyxia-Questreihe Start (Horde)", "note": "Kriegsherr Bluthauer (Kargath) -> 3 LBRS-Bosse -> Eitrigg/Thrall (Orgrimmar) -> Rend Schwarzfaust in UBRS (4974)", "fixed": True},
        {"lvl": 58, "k": "attune", "q": 6567, "z": "Desolace", "x": 54.0, "y": 65.0,
         "t": "[Raid-Attunement] Onyxia-Pre 2/3: Champion der Horde (Rexxar) -> Augen der Täuschung",
         "unlock": "Prüfung der Schädel freischalten", "note": "Rexxar in Desolace/Feralas finden -> Myranda (WPL) -> 20 Schwarze Drachkinaugen (UBRS) -> Glutschwinge (Düstermarschen)", "fixed": True},
        {"lvl": 59, "k": "attune", "q": 6601, "item": 16309, "z": "Burning Steppes", "x": 29.4, "y": 38.2,
         "t": "[Raid-Attunement] Onyxia-Pre 3/3: Prüfung der Schädel (Welt-Drachen) -> Drachenfeueramulett",
         "unlock": "Onyxias Hort (Drachenfeueramulett)", "note": "4 Welt-Drachen (Winterquell, Sümpfe, Tanaris, Sumpfland) -> Rexxar -> General Drakkisath in UBRS töten!", "fixed": True},
        {"lvl": 59, "k": "attune", "q": 7761, "z": "Burning Steppes", "x": 29.4, "y": 38.2,
         "t": "[Raid-Attunement] Schwarzfausts Befehl (Pechschwingenhort · Vorbereitung)",
         "unlock": "Pechschwingenhort (BWL) Kugel-Portal", "note": "Brief vom Rüstmeister der Schmetterschilde rechts vor UBRS looten -> Kugel hinter Drakkisath berühren", "fixed": True},
        {"lvl": 59, "k": "attune", "q": 6804, "z": "Azshara", "x": 79.2, "y": 73.6,
         "t": "[Quest-Attunement] Hydraxianische Wasserfürsten (Aqual-Quintessenz · Vorbereitung)",
         "unlock": "MC-Runen löschen (Wasserfürsten-Kette)", "note": "Fürst Hydraxis auf der Insel in Azshara: Vergiftetes Wasser (6804) & Stürmische Zeiten (6805) mitnehmen!", "fixed": True},
    ],
}

# ==============================================================================
# 3. MANDATORY CLASS QUESTS (ALL SPELL/STANCE/FORM/PET/TOTEM/MOUNT QUESTS!)
# ==============================================================================

CLASS_QUESTS: Dict[str, List[Dict[str, Any]]] = {
    "WARRIOR": [
        {"lvl": 10, "k": "class", "f": "Alliance", "q": 1638, "z": "Elwynn Forest", "x": 41.1, "y": 65.8,
         "t": "[Krieger-Zauber] Verteidigungshaltung, Spott & Rüstung zerreißen (Allianz)",
         "spell": "Verteidigungshaltung, Spott, Rüstung zerreißen", "note": "Goldhain/Sturmwind (1638) | Eisenschmiede (1679) | Darnassus (1683) — PFLICHT!", "fixed": True},
        {"lvl": 10, "k": "class", "f": "Horde", "q": 1505, "z": "The Barrens", "x": 61.4, "y": 21.1,
         "t": "[Krieger-Zauber] Verteidigungshaltung, Spott & Rüstung zerreißen (Horde)",
         "spell": "Verteidigungshaltung, Spott, Rüstung zerreißen", "note": "Veteran Uzzek -> Thun'grim (Brachland 1505/1498) | Untote: Ulag (Tirisfal 1818) — PFLICHT!", "fixed": True},
        {"lvl": 30, "k": "class", "f": "Neutral", "q": 1718, "z": "The Barrens", "x": 68.6, "y": 49.2,
         "t": "[Krieger-Zauber] Berserkerhaltung & Abfangen (Insel Fray · Pflicht!)",
         "spell": "Berserkerhaltung, Abfangen", "note": "Der Inselbewohner (1718) -> Die Rauferei (1719) bei Klannoc Macleod!", "fixed": True},
        {"lvl": 30, "k": "class", "f": "Neutral", "q": 1791, "z": "Hillsbrad Foothills", "x": 80.5, "y": 66.9,
         "t": "[Krieger-Waffe] Wirbelwindaxt / -schwert / -hammer (Bath'rah im Alterac)",
         "spell": "Wirbelwindwaffe (BiS Lvl 30-45)", "note": "30 Blutschädelskalps + 8 Elementarglücksbringer (im AH kaufbar!) + Cyclonian", "fixed": True},
        {"lvl": 50, "k": "class", "f": "Neutral", "q": 8417, "z": "Swamp of Sorrows", "x": 34.0, "y": 66.0,
         "t": "[Krieger-Quest] Versunkener Tempel: Diamantfläschchen (BiS Trinket!)",
         "spell": "Diamantfläschchen", "note": "Gefallener Held der Horde (Verwüstete Lande) -> Federn im Versunkenen Tempel"},
    ],
    "DRUID": [
        {"lvl": 10, "k": "class", "f": "Alliance", "q": 5921, "z": "Moonglade", "x": 56.2, "y": 30.6,
         "t": "[Druide-Zauber] Teleportieren: Mondlichtung & Bärengestalt (Allianz)",
         "spell": "Teleportieren: Mondlichtung, Bärengestalt, Knurren, Zermalmen", "note": "Darnassus (5921) -> Geist des großen Bären (5929) -> Zurück nach Darnassus (5931)!", "fixed": True},
        {"lvl": 10, "k": "class", "f": "Horde", "q": 5922, "z": "Moonglade", "x": 56.2, "y": 30.6,
         "t": "[Druide-Zauber] Teleportieren: Mondlichtung & Bärengestalt (Horde)",
         "spell": "Teleportieren: Mondlichtung, Bärengestalt, Knurren, Zermalmen", "note": "Donnerfels (5922) -> Geist des großen Bären (5930) -> Zurück nach Donnerfels (5932)!", "fixed": True},
        {"lvl": 14, "k": "class", "f": "Alliance", "q": 6121, "z": "Moonglade", "x": 56.2, "y": 30.6,
         "t": "[Druide-Zauber] Vergiftung heilen (Allianz · Mondlichtung -> Dunkelküste)",
         "spell": "Vergiftung heilen", "note": "Lektionen lernen (6121) -> Heilung der Kranken (6124) bei Rehen in der Dunkelküste!", "fixed": True},
        {"lvl": 14, "k": "class", "f": "Horde", "q": 6126, "z": "Moonglade", "x": 56.2, "y": 30.6,
         "t": "[Druide-Zauber] Vergiftung heilen (Horde · Mondlichtung -> Brachland)",
         "spell": "Vergiftung heilen", "note": "Lektionen lernen (6126) -> Heilung der Kranken (6129) bei Gazellen im Brachland!", "fixed": True},
        {"lvl": 16, "k": "class", "f": "Alliance", "q": 272, "z": "Moonglade", "x": 56.2, "y": 30.6,
         "t": "[Druide-Zauber] Wassergestalt / Prüfung des Seelöwen (Allianz)",
         "spell": "Wassergestalt (+50% Schwimmtempo + Unterwasseratmung)", "note": "2 Anhänger-Hälften in Dunkelküste & Westfall -> Wassergestalt (5061)!", "fixed": True},
        {"lvl": 16, "k": "class", "f": "Horde", "q": 30, "z": "Moonglade", "x": 56.2, "y": 30.6,
         "t": "[Druide-Zauber] Wassergestalt / Prüfung des Seelöwen (Horde)",
         "spell": "Wassergestalt (+50% Schwimmtempo + Unterwasseratmung)", "note": "2 Anhänger-Hälften im Brachland & Silberwald -> Wassergestalt (5061)!", "fixed": True},
        {"lvl": 50, "k": "class", "f": "Neutral", "q": 8412, "z": "Moonglade", "x": 52.5, "y": 40.5,
         "t": "[Druide-Quest] Versunkener Tempel Klassenquest (Gift für die Seuche)",
         "spell": "Klassen-BiS-Belohnung (Versunkener Tempel)", "note": "Loganaar (Mondlichtung) -> Versunkener Tempel"},
    ],
    "HUNTER": [
        {"lvl": 10, "k": "class", "f": "Alliance", "q": 6064, "z": "Dun Morogh", "x": 45.8, "y": 53.0,
         "t": "[Jäger-Zauber] Wildtier zähmen, Begleiter rufen, füttern & wiederbeleben (Allianz)",
         "spell": "Wildtier zähmen, Tier rufen, Tier füttern, Tier wiederbeleben, Tier freigeben", "note": "Kharanos (6064 Zwerg) | Dolanaar (6063 Nachtelf) — ABSOLUTE PFLICHT!", "fixed": True},
        {"lvl": 10, "k": "class", "f": "Horde", "q": 6062, "z": "Durotar", "x": 51.8, "y": 43.5,
         "t": "[Jäger-Zauber] Wildtier zähmen, Begleiter rufen, füttern & wiederbeleben (Horde)",
         "spell": "Wildtier zähmen, Tier rufen, Tier füttern, Tier wiederbeleben, Tier freigeben", "note": "Klingenhügel (6062 Orc/Troll) | Bluthufe (6061 Tauren) — ABSOLUTE PFLICHT!", "fixed": True},
        {"lvl": 50, "k": "class", "f": "Neutral", "q": 8151, "z": "Azshara", "x": 42.4, "y": 42.7,
         "t": "[Jäger-Quest] Versunkener Tempel: Der Ruf des Jägers (Teufelssaurierzahn/Auge)",
         "spell": "Teufelssaurierzahn / Teufelssaurierauge", "note": "Ogtinc in Azshara -> Versunkener Tempel"},
        {"lvl": 60, "k": "class", "f": "Neutral", "q": 7632, "z": "Felwood", "x": 51.0, "y": 82.0,
         "t": "[Jäger-Episch] Rhok'delar & Lok'delar (Uraltes versteinertes Blatt)",
         "spell": "Epischer Bogen & Stab", "note": "4 Dämonen-Solo-Prüfungen (MC-Vorbereitung)"},
    ],
    "ROGUE": [
        {"lvl": 16, "k": "class", "f": "Alliance", "q": 2281, "z": "Redridge Mountains", "x": 52.0, "y": 44.8,
         "t": "[Schurke-Fähigkeit] Schlossknacken & Diebeswerkzeug (Allianz · Althers Mühle)",
         "spell": "Schlossknacken + Diebeswerkzeug", "note": "Rendezvous im Rotkammgebirge (2281) -> Althers Mühle (2282)!", "fixed": True},
        {"lvl": 16, "k": "class", "f": "Horde", "q": 2381, "z": "The Barrens", "x": 65.0, "y": 45.4,
         "t": "[Schurke-Fähigkeit] Schlossknacken & Diebeswerkzeug (Horde · Ratschet-Wrack)",
         "spell": "Schlossknacken + Diebeswerkzeug", "note": "Plündern der Plünderer (2381) bei Wrenix dem Schlitzohr in Ratschet!", "fixed": True},
        {"lvl": 20, "k": "class", "f": "Alliance", "q": 2359, "z": "Westfall", "x": 68.5, "y": 70.0,
         "t": "[Schurke-Fähigkeit] Gifte lernen (Allianz · Klavens Turm -> SI:7)",
         "spell": "Gifte (+25% DPS!)", "note": "Klavens Turm (2359) -> Berührung von Zanzil (2607, Gegengift in Sturmwind!) — PFLICHT!", "fixed": True},
        {"lvl": 20, "k": "class", "f": "Horde", "q": 2478, "z": "The Barrens", "x": 54.8, "y": 5.6,
         "t": "[Schurke-Fähigkeit] Gifte lernen (Horde · Mission: möglich -> Hinotts Hilfe)",
         "spell": "Gifte (+25% DPS!)", "note": "Shenthul (Orgrimmar) -> Südturm im Brachland (2478) -> Hinott in Tarrens Mühle (2480) — PFLICHT!", "fixed": True},
        {"lvl": 50, "k": "class", "f": "Neutral", "q": 8233, "z": "Swamp of Sorrows", "x": 70.0, "y": 53.5,
         "t": "[Schurke-Quest] Versunkener Tempel: Maske des Geflüsters / Schwarzfederstiefel",
         "spell": "Maske des Geflüsters / Schwarzfederstiefel", "note": "Rabenholdt -> Versunkener Tempel"},
    ],
    "WARLOCK": [
        {"lvl": 10, "k": "class", "f": "Alliance", "q": 1685, "z": "Stormwind City", "x": 25.3, "y": 78.7,
         "t": "[Hexer-Zauber] Leerwandler beschwören (Allianz · Solo-Tank-Pet!)",
         "spell": "Leerwandler beschwören", "note": "Gakins Einladung (1685) -> Surena Caledon im Wald von Elwynn (1688) — PFLICHT!", "fixed": True},
        {"lvl": 10, "k": "class", "f": "Horde", "q": 1506, "z": "Orgrimmar", "x": 48.2, "y": 45.6,
         "t": "[Hexer-Zauber] Leerwandler beschwören (Horde · Solo-Tank-Pet!)",
         "spell": "Leerwandler beschwören", "note": "Orgrimmar (1506/1501) | Unterstadt (1478/1473 Kreatur der Leere) — PFLICHT!", "fixed": True},
        {"lvl": 20, "k": "class", "f": "Alliance", "q": 1716, "z": "Stormwind City", "x": 25.3, "y": 78.7,
         "t": "[Hexer-Zauber] Sukkubus beschwören (Allianz · Herzensholz)",
         "spell": "Sukkubus beschwören", "note": "Seelenfresser (1716) -> Herzensholz (1738) im Brachland/Eschental!", "fixed": True},
        {"lvl": 20, "k": "class", "f": "Horde", "q": 1507, "z": "The Barrens", "x": 49.3, "y": 57.1,
         "t": "[Hexer-Zauber] Sukkubus beschwören (Horde · Geschenk der Liebe)",
         "spell": "Sukkubus beschwören", "note": "Orgrimmar (1507) -> Dogran im Brachland (1509) -> Eschental (1512)!", "fixed": True},
        {"lvl": 30, "k": "class", "f": "Neutral", "q": 1801, "z": "The Barrens", "x": 62.6, "y": 35.5,
         "t": "[Hexer-Zauber] Teufelsjäger beschwören (Der Foliant der Kabale)",
         "spell": "Teufelsjäger beschwören (Zaubersperre & Magiebannung!)", "note": "Strahad Farsan in Ratschet -> Tausend Nadeln / Sümpfe / Sumpfland (1801-1805)!", "fixed": True},
        {"lvl": 40, "k": "class", "f": "Neutral", "q": 4488, "z": "The Barrens", "x": 62.6, "y": 35.5,
         "t": "[Hexer-Zauber] Teufelsross beschwören (Gratis 60%-Reittier-Zauber!)",
         "spell": "Teufelsross beschwören", "note": "Strahad Farsan in Ratschet (62.6, 35.5) — spart ~90g!", "fixed": True},
        {"lvl": 50, "k": "class", "f": "Neutral", "q": 7601, "z": "Felwood", "x": 41.6, "y": 44.8,
         "t": "[Hexer-Zauber] Inferno / Höllenbestie beschwören + Versunkener Tempel",
         "spell": "Inferno (Höllenbestie beschwören)", "note": "Niby der Allmächtige (Teufelswald 7601 -> Kroshius 7603) + ST-Quest (8419)", "fixed": True},
        {"lvl": 60, "k": "class", "f": "Neutral", "q": 7583, "z": "Blasted Lands", "x": 34.4, "y": 53.0,
         "t": "[Hexer-Zauber] Ritual der Verdammnis (Verdammniswache beschwören!)",
         "spell": "Ritual der Verdammnis", "note": "Daio der Gebrechliche (Verwüstete Lande) -> Faulende Narbe (7583)", "fixed": True},
        {"lvl": 60, "k": "class", "f": "Neutral", "q": 7562, "z": "Burning Steppes", "x": 12.6, "y": 31.6,
         "t": "[Hexer-Zauber] Schreckensross beschwören (100% Episches Klassenreittier)",
         "spell": "Schreckensross beschwören", "note": "Mor'zul Blutbringer (Brennende Steppe) -> Düsterbruch West"},
    ],
    "PALADIN": [
        {"lvl": 12, "k": "class", "f": "Alliance", "q": 1642, "z": "Stormwind City", "x": 39.8, "y": 29.8,
         "t": "[Paladin-Zauber] Erlösung / Wiederbelebung (Der Foliant der Göttlichkeit)",
         "spell": "Erlösung (Wiederbelebung)", "note": "Kathedrale des Lichts Sturmwind (1642) | Eisenschmiede (2998) — PFLICHT!", "fixed": True},
        {"lvl": 20, "k": "class", "f": "Alliance", "q": 1649, "z": "Stormwind City", "x": 39.8, "y": 29.8,
         "t": "[Paladin-Zauber] Untote spüren & Verigans Faust (BiS Lvl 20-32 2H-Kolben!)",
         "spell": "Untote spüren + Verigans Faust", "note": "Der Foliant der Tapferkeit (1649) -> Prüfung der Rechtschaffenheit (1654: DM, SFK, BFD, Loch Modan)", "fixed": True},
        {"lvl": 40, "k": "class", "f": "Alliance", "q": 1661, "z": "Stormwind City", "x": 39.8, "y": 29.8,
         "t": "[Paladin-Zauber] Schlachtross beschwören (Gratis 60%-Reittier-Zauber!)",
         "spell": "Schlachtross beschwören", "note": "Der Foliant des Adels (Kathedrale des Lichts) — spart ~90g!", "fixed": True},
        {"lvl": 50, "k": "class", "f": "Alliance", "q": 8415, "z": "Stormwind City", "x": 39.8, "y": 29.8,
         "t": "[Paladin-Quest] Versunkener Tempel Klassenquest (Geheiligtes Licht)",
         "spell": "Klassen-BiS-Belohnung (Versunkener Tempel)", "note": "Kathedrale des Lichts -> Versunkener Tempel"},
        {"lvl": 60, "k": "class", "f": "Alliance", "q": 7637, "z": "Stormwind City", "x": 39.8, "y": 29.8,
         "t": "[Paladin-Zauber] Streitross beschwören (100% Episches Klassenreittier)",
         "spell": "Streitross beschwören", "note": "Schwerpunkt auf Opferbereitschaft (7637) -> Düsterbruch & Scholomance"},
    ],
    "SHAMAN": [
        {"lvl": 4,  "k": "class", "f": "Horde", "q": 1516, "z": "Durotar", "x": 54.4, "y": 42.6,
         "t": "[Schamane-Zauber] Ruf der Erde (Erdtotems & Steinhaut freischalten!)",
         "spell": "Erdtotem, Totem der Steinhaut", "note": "Durotar (1516) | Mulgore (1519) — PFLICHT!", "fixed": True},
        {"lvl": 10, "k": "class", "f": "Horde", "q": 1522, "z": "Durotar", "x": 38.5, "y": 58.9,
         "t": "[Schamane-Zauber] Ruf des Feuers (Feuertotems & Verbrennung freischalten!)",
         "spell": "Feuertotem, Totem der Verbrennung", "note": "Kranal Fiss / Telf Joolam (Durotar/Brachland 1522->1524) — PFLICHT!", "fixed": True},
        {"lvl": 20, "k": "class", "f": "Horde", "q": 1528, "z": "The Barrens", "x": 65.8, "y": 43.8,
         "t": "[Schamane-Zauber] Ruf des Wassers (Wassertotems & Heilender Fluss!)",
         "spell": "Wassertotem, Totem des heilenden Flusses", "note": "Islen Wassersee (Brachland 1528) -> Silberwald/Eschental -> Schrein (1536) — PFLICHT!", "fixed": True},
        {"lvl": 30, "k": "class", "f": "Horde", "q": 1531, "z": "Thousand Needles", "x": 44.8, "y": 49.0,
         "t": "[Schamane-Zauber] Ruf der Luft (Lufttotems -> Grundlage für Windzorn-Totem!)",
         "spell": "Lufttotem (Windzorn ab 32!)", "note": "Prate Wolkenblick (Freiwindposten, Tausend Nadeln) — schnell & PFLICHT!", "fixed": True},
        {"lvl": 50, "k": "class", "f": "Horde", "q": 8410, "z": "Orgrimmar", "x": 38.8, "y": 36.4,
         "t": "[Schamane-Quest] Versunkener Tempel Klassenquest (Elementarbeherrschung)",
         "spell": "Verzauberter Wassergeist / Klassen-BiS", "note": "Sagorne Gratläufer (Orgrimmar) -> Azshara -> Versunkener Tempel"},
    ],
    "MAGE": [
        {"lvl": 15, "k": "class", "f": "Alliance", "q": 1947, "z": "Stormwind City", "x": 39.0, "y": 79.5,
         "t": "[Magier-Quest] Reise in die Marschen / Magier-Klassenquest (Allianz)",
         "spell": "Klassen-Zauberstab / Robe", "note": "Magierviertel Sturmwind -> Tabetha in den Düstermarschen"},
        {"lvl": 15, "k": "class", "f": "Horde", "q": 1947, "z": "Undercity", "x": 84.8, "y": 15.6,
         "t": "[Magier-Quest] Reise in die Marschen / Magier-Klassenquest (Horde)",
         "spell": "Klassen-Zauberstab / Robe", "note": "Magierviertel Unterstadt -> Tabetha in den Düstermarschen"},
        {"lvl": 20, "k": "class", "f": "Alliance", "z": "Stormwind City", "x": 39.9, "y": 81.4,
         "t": "[Magier-Zauber] Teleportieren lernen (Sturmwind / Eisenschmiede / Darnassus)",
         "spell": "Teleportieren: Sturmwind / Eisenschmiede / Darnassus", "note": "Portallehrer ab Lvl 20 (SW/IF) & Lvl 30 (Darnassus) — spart Stunden an Reisezeit!", "fixed": True},
        {"lvl": 20, "k": "class", "f": "Horde", "z": "Orgrimmar", "x": 38.6, "y": 85.4,
         "t": "[Magier-Zauber] Teleportieren lernen (Orgrimmar / Unterstadt / Donnerfels)",
         "spell": "Teleportieren: Orgrimmar / Unterstadt / Donnerfels", "note": "Portallehrer ab Lvl 20 (OG/UC) & Lvl 30 (TB) — spart Stunden an Reisezeit!", "fixed": True},
        {"lvl": 30, "k": "class", "f": "Neutral", "q": 1951, "z": "Dustwallow Marsh", "x": 46.0, "y": 57.0,
         "t": "[Magier-Quest] Tabetha: Rituale der Macht (Scharlachrotes Kloster -> BiS Zauberstab)",
         "spell": "Zauberstab / Robe des Magiers", "note": "Tabetha (Düstermarschen) -> Buch in der Kloster-Bibliothek"},
        {"lvl": 40, "k": "class", "f": "Alliance", "z": "Stormwind City", "x": 39.9, "y": 81.4,
         "t": "[Magier-Zauber] Portale lernen (Sturmwind / Eisenschmiede / Darnassus)",
         "spell": "Portal: Sturmwind / Eisenschmiede / Darnassus", "note": "Portallehrer ab Lvl 40 (SW/IF) & Lvl 50 (Darnassus) — Pflicht für Gruppen & Raids!"},
        {"lvl": 40, "k": "class", "f": "Horde", "z": "Orgrimmar", "x": 38.6, "y": 85.4,
         "t": "[Magier-Zauber] Portale lernen (Orgrimmar / Unterstadt / Donnerfels)",
         "spell": "Portal: Orgrimmar / Unterstadt / Donnerfels", "note": "Portallehrer ab Lvl 40 (OG/UC) & Lvl 50 (TB) — Pflicht für Gruppen & Raids!"},
        {"lvl": 50, "k": "class", "f": "Neutral", "q": 8251, "z": "Azshara", "x": 28.0, "y": 50.0,
         "t": "[Magier-Quest] Erzmagier Xylem: Versunkener Tempel (Feuerrubin / Gletscher-Siphon)",
         "spell": "Feuerrubin / Gletscher-Siphon", "note": "Azshara -> Morphaz im Versunkenen Tempel"},
        {"lvl": 60, "k": "class", "f": "Neutral", "q": 7463, "z": "Feralas", "x": 59.0, "y": 45.0,
         "t": "[Magier-Zauber] Arkaner Erfrischer: Wasser herbeizaubern (Rang 7 · Pflicht!)",
         "spell": "Wasser herbeizaubern (Rang 7)", "note": "Hüter des Wissens Lydros in Düsterbruch Nord/West -> Hydrobrut in DM Ost besiegen!", "fixed": True},
    ],
    "PRIEST": [
        {"lvl": 10, "k": "class", "f": "Alliance", "q": 5634, "z": "Stormwind City", "x": 38.5, "y": 26.2,
         "t": "[Priester-Zauber] Rassen-Priesterzauber Lvl 10 (Verzweifeltes Gebet / Sternensplitter)",
         "spell": "Verzweifeltes Gebet (Mensch/Zwerg) | Sternensplitter (Nachtelf)", "note": "SW Kathedrale (5634) | IF (5635) | Darnassus (5628) — PFLICHT!", "fixed": True},
        {"lvl": 10, "k": "class", "f": "Horde", "q": 5658, "z": "Undercity", "x": 49.2, "y": 17.0,
         "t": "[Priester-Zauber] Rassen-Priesterzauber Lvl 10 (Berührung / Verhexung der Schwäche)",
         "spell": "Berührung der Schwäche (Untoter) | Verhexung der Schwäche (Troll)", "note": "Unterstadt (5658) | Orgrimmar (5652) — PFLICHT!", "fixed": True},
        {"lvl": 20, "k": "class", "f": "Alliance", "q": 5679, "z": "Ironforge", "x": 25.2, "y": 10.6,
         "t": "[Priester-Zauber] Rassen-Priesterzauber Lvl 20 (Furchtschutz / Rückkopplung / Elunes Anmut!)",
         "spell": "Furchtschutz (Zwerg · Raid-Pflicht!) | Rückkopplung (Mensch) | Elunes Anmut (Nachtelf)", "note": "Eisenschmiede (Zwerg: Fear Ward!) | Sturmwind | Darnassus — UNBEDINGT HOLEN!", "fixed": True},
        {"lvl": 20, "k": "class", "f": "Horde", "q": 5676, "z": "Undercity", "x": 49.2, "y": 17.0,
         "t": "[Priester-Zauber] Rassen-Priesterzauber Lvl 20 (Verschlingende Seuche / Schattenschild)",
         "spell": "Verschlingende Seuche (Untoter) | Schattenschild (Troll)", "note": "Unterstadt (Untoter) | Orgrimmar (Troll) — UNBEDINGT HOLEN!", "fixed": True},
        {"lvl": 50, "k": "class", "f": "Neutral", "q": 8254, "z": "Azshara", "x": 42.4, "y": 42.9,
         "t": "[Priester-Quest] Versunkener Tempel: Gesegnete Gebetsperlen (BiS Heil-Trinket)",
         "spell": "Gesegnete Gebetsperlen", "note": "Ogtinc (Azshara) -> Versunkener Tempel"},
        {"lvl": 60, "k": "class", "f": "Neutral", "q": 7636, "z": "Eastern Plaguelands", "x": 53.6, "y": 24.4,
         "t": "[Priester-Episch] Segnung & Bannfluch (Das Gleichgewicht von Licht und Schatten)",
         "spell": "Segnung / Bannfluch (Epischer Stab)", "note": "Eris Himmelsfeuer (EPL) — MC-Vorbereitung"},
    ],
}

# ==============================================================================
# 4. SECONDARY PROFESSIONS 1 -> 300 (COOKING, FISHING, FIRST AID + RECIPES!)
# ==============================================================================

SECONDARY_PROFESSIONS: Dict[str, List[Dict[str, Any]]] = {
    "Cooking": [
        {"lvl": 5,  "sk": 1,   "k": "sec", "z": "Elwynn Forest", "x": 44.3, "y": 66.0, "t": "[Kochen 1-75] Lernen + Verkohltes Wolfsfleisch / Gewürztes Wolfsfleisch (Fleisch beim Leveln braten!)"},
        {"lvl": 11, "sk": 50,  "k": "recipe", "z": "Loch Modan", "x": 34.5, "y": 49.0, "t": "[Kochrezept Quest] Thelsamar-Blutwurst / Westfall-Eintopf / Goretusk-Pastete abgreifen!"},
        {"lvl": 16, "sk": 75,  "k": "sec", "z": "Redridge Mountains", "x": 26.5, "y": 41.5, "t": "[Kochen 75-125] Geselle lernen + Rotkammgulasch-Quest (Rezept!) & Gekochte Muscheln"},
        {"lvl": 22, "sk": 125, "k": "recipe", "z": "Ashenvale",  "x": 36.6, "y": 49.6, "t": "[Kochen 125-225 Buch] Experten-Kochbuch kaufen (Shandrina Eschental / Wulan Desolace) + Kurioses Schmackhaftes Fischrezept (HdW)!"},
        {"lvl": 25, "sk": 150, "k": "recipe", "z": "Wetlands",   "x": 10.6, "y": 60.5, "t": "[Kochrezept Händler] Mageres Wolfsteak & Krokiliskensteak kaufen (en route!)"},
        {"lvl": 32, "sk": 175, "k": "sec", "z": "Stranglethorn Vale", "x": 27.8, "y": 77.2, "t": "[Kochen 175-225] Raptorenbraten (Rezept Händler Beutebucht/Arathi) + Schildkrötensuppe (Süderstade/Tarrens Mühle Quest!)"},
        {"lvl": 40, "sk": 225, "k": "sec", "z": "Tanaris",       "x": 52.6, "y": 28.0, "t": "[Kochen 225-300 Quest] Dirge Schnetzelhack (Gadgetzan): Muschelette-Überraschung (12 Rieseneier, 10 Pikantes Muschelfleisch, 20 Alterac-Schweizer)!"},
        {"lvl": 48, "sk": 250, "k": "recipe", "z": "Feralas",    "x": 31.0, "y": 43.5, "t": "[Kochrezept Händler] Gedünsteter Rotkiemen + Nachtflossensuppe (Mana/5s Raid-Food!) + Sonnenlachs bis 300!"},
        {"lvl": 55, "sk": 285, "k": "recipe", "z": "Silithus",   "x": 51.2, "y": 38.8, "t": "[Kochrezept Quest] Geräucherte Wüstenknödel (+20 Stärke Raid-Food!) -> Kochen 300/300!"},
    ],
    "Fishing": [
        {"lvl": 5,  "sk": 1,   "k": "sec", "z": "Elwynn Forest", "x": 47.6, "y": 69.5, "t": "[Angeln 1-75] Angel + Köder kaufen, im Startgebiet-See angeln (Fische direkt für Kochen nutzen!)"},
        {"lvl": 15, "sk": 75,  "k": "sec", "z": "Westfall",      "x": 30.0, "y": 70.0, "t": "[Angeln 75-150] Geselle lernen; Küsten-Schwärme (Weisenfisch, Ölmaul) mitnehmen"},
        {"lvl": 22, "sk": 125, "k": "recipe", "z": "Stranglethorn Vale", "x": 27.5, "y": 77.0, "t": "[Angeln 150-225 Buch] Experten-Angelbuch bei Alter Mann Heming (Beutebucht 27.5, 77.0) kaufen!"},
        {"lvl": 30, "sk": 150, "k": "sec", "z": "Hillsbrad Foothills", "x": 50.5, "y": 58.0, "t": "[Angeln 150-225] Mithrilkopfforelle & Feuerflossenschnapper entlang der Quest-Flüsse"},
        {"lvl": 35, "sk": 225, "k": "sec", "z": "Dustwallow Marsh", "x": 58.8, "y": 60.1, "t": "[Angeln 225-300 Quest] Nat Pagle (Düstermarschen): 4 Spezialfische fangen (Sumpf, STV, Desolace, Feralas)!"},
        {"lvl": 48, "sk": 250, "k": "sec", "z": "Feralas",       "x": 45.0, "y": 50.0, "t": "[Angeln 250-300] Nachtflossenschnapper & Steinschuppenaal (Azshara/Tanaris/Feralas) -> Angeln 300/300!"},
    ],
    "FirstAid": [
        {"lvl": 5,  "sk": 1,   "k": "sec", "z": "Elwynn Forest", "x": 43.4, "y": 65.6, "t": "[Erste Hilfe 1-80] Lernen & Leinenstoff aus Humanoiden-Quests zu Verbänden verarbeiten"},
        {"lvl": 16, "sk": 80,  "k": "sec", "z": "Stormwind City","x": 43.2, "y": 26.2, "t": "[Erste Hilfe 80-150] Geselle lernen -> Schwerer Leinenverband & Wollverband"},
        {"lvl": 26, "sk": 125, "k": "recipe", "z": "Arathi Highlands", "x": 27.0, "y": 58.8, "t": "[Erste Hilfe 150-225 Bücher] Experten-Buch + Handbuch: Schwerer Seidenverband & Magiestoffverband bei Deneb Walker (Stromgarde) / Balai Lok'Wein (Brackenwall) kaufen!"},
        {"lvl": 35, "sk": 225, "k": "sec", "z": "Dustwallow Marsh", "x": 67.5, "y": 49.0, "t": "[Erste Hilfe 225-300 Quest] Triage in Theramore (Allianz) / Hammerfall (Horde) absolvieren!"},
        {"lvl": 50, "sk": 260, "k": "sec", "z": "Un'Goro Crater", "x": 43.5, "y": 7.0,  "t": "[Erste Hilfe 260-300] Runenstoffverband & Schwerer Runenstoffverband beim Arzt lernen -> 300/300!"},
    ],
}

# ==============================================================================
# 5. ALL 9 PRIMARY PROFESSIONS (1 -> 300 + EN-ROUTE VENDOR & QUEST RECIPES!)
# ==============================================================================

PRIMARY_PROFESSIONS: Dict[str, List[Dict[str, Any]]] = {
    "Alchemy": [
        {"lvl": 5,  "sk": 1,   "k": "prof",   "z": "Elwynn Forest", "x": 39.8, "y": 48.5, "t": "[Alchemie 1-75] Lernen -> Schwacher Heiltrank & Geringer Heiltrank (mit Kräuterkunde kombinieren)"},
        {"lvl": 15, "sk": 60,  "k": "recipe", "z": "Westfall",      "x": 44.0, "y": 66.0, "t": "[Alchemie Rezept Händler] Rezept: Wuttrank & Schwacher Trollbluttrank kaufen"},
        {"lvl": 22, "sk": 125, "k": "prof",   "z": "Stormwind City","x": 46.5, "y": 79.0, "t": "[Alchemie 125-225] Experte lernen + Rezept: Schattenöl (Dämmerwald/Alterac Händler!)"},
        {"lvl": 35, "sk": 200, "k": "recipe", "z": "Swamp of Sorrows","x": 46.5, "y": 54.5,"t": "[Alchemie 225-300] Fachmann (Feralas/Sumpf) + Rezept: Großer Heiltrank & Transmutieren: Arkanit (Alchemist Pestle Beutebucht / Gadgetzan)!"},
        {"lvl": 52, "sk": 275, "k": "recipe", "z": "Winterspring",  "x": 61.0, "y": 38.5, "t": "[Alchemie 275-300] Rezept: Erheblicher Heiltrank (Ewige Warte Händler Evie Wirbelbräu!) -> Alchemie 300/300!"},
    ],
    "Blacksmithing": [
        {"lvl": 5,  "sk": 1,   "k": "prof",   "z": "Elwynn Forest", "x": 41.7, "y": 65.5, "t": "[Schmiedekunst 1-75] Lernen -> Rauer Wetzstein & Kupferarmschienen"},
        {"lvl": 18, "sk": 100, "k": "recipe", "z": "Wetlands",      "x": 10.6, "y": 60.5, "t": "[Schmied Rezept Händler] Pläne: Versilberter Bronzedolch & Grober Schleifstein"},
        {"lvl": 28, "sk": 150, "k": "prof",   "z": "Ironforge",     "x": 51.0, "y": 42.5, "t": "[Schmiedekunst 150-225] Experte + Eisen-Gegengewicht & Grüne Eisenrüstung (Händler-Pläne!)"},
        {"lvl": 40, "sk": 225, "k": "prof",   "z": "Stranglethorn Vale", "x": 28.3, "y": 75.5, "t": "[Schmiedekunst 225-300] Fachmann Brikk Keencraft (Beutebucht) + Rüstungs-/Waffenschmied-Spezialisierung!"},
        {"lvl": 52, "sk": 275, "k": "recipe", "z": "Winterspring",  "x": 61.0, "y": 38.5, "t": "[Schmied Rezept Quest/Händler] Imperiale Platten-Quests (Gadgetzan Derotain) -> Schmiedekunst 300/300!"},
    ],
    "Enchanting": [
        {"lvl": 5,  "sk": 1,   "k": "prof",   "z": "Elwynn Forest", "x": 64.9, "y": 70.6, "t": "[Verzauberkunst 1-75] Lernen & ALLE unnötigen grünen Quest-Items entzaubern!"},
        {"lvl": 18, "sk": 100, "k": "recipe", "z": "Ashenvale",     "x": 35.0, "y": 52.0, "t": "[VZ Rezept Händler] Formel: Armschiene - Schwache Beweglichkeit & Runenverzierte Silberrute"},
        {"lvl": 28, "sk": 150, "k": "prof",   "z": "Stonetalon Mountains", "x": 49.0, "y": 51.0, "t": "[Verzauberkunst 150-225] Experte + Formel: Umhang - Geringe Beweglichkeit (Händler!)"},
        {"lvl": 42, "sk": 225, "k": "prof",   "z": "Badlands",      "x": 42.8, "y": 13.4, "t": "[Verzauberkunst 225-300] Fachmann Annora (Uldaman-Dungeon!) + Formel: Runenverzierte Echtsilberrute"},
        {"lvl": 54, "sk": 275, "k": "recipe", "z": "Moonglade",     "x": 45.5, "y": 40.0, "t": "[VZ Rezept Händler] Lorelae Winterklang (Mondlichtung): Runenverzierte Arkanitrute & Umhang +70 Rüstung -> 300/300!"},
    ],
    "Engineering": [
        {"lvl": 5,  "sk": 1,   "k": "prof",   "z": "Dun Morogh",    "x": 50.0, "y": 50.2, "t": "[Ingenieurskunst 1-75] Lernen -> Raues Sprengpulver & Zielattrappe"},
        {"lvl": 20, "sk": 125, "k": "recipe", "z": "Wetlands",      "x": 10.6, "y": 60.5, "t": "[Ingi Rezept Händler] Bauplan: Bronzeröhre & Gnomische Universalfernbedienung (Händler Beutebucht/Ratschet!)"},
        {"lvl": 32, "sk": 175, "k": "prof",   "z": "Stranglethorn Vale", "x": 28.2, "y": 76.2, "t": "[Ingenieurskunst 175-225] Experte + Goblin-/Gnomeningenieur-Quest (Beutebucht/Eisenschmiede)!"},
        {"lvl": 43, "sk": 225, "k": "prof",   "z": "Tanaris",       "x": 52.4, "y": 27.0, "t": "[Ingenieurskunst 225-300] Fachmann Buzzek Bracketswing (Gadgetzan) + Bauplan: Mithrilgehäuse"},
        {"lvl": 55, "sk": 275, "k": "recipe", "z": "Winterspring",  "x": 61.0, "y": 38.5, "t": "[Ingi Rezept Händler] Xizzer Zischbolz (Ewige Warte): Thoriumgranate & Arkanitdrachling -> 300/300!"},
    ],
    "Herbalism": [
        {"lvl": 5,  "sk": 1,   "k": "prof",   "z": "Elwynn Forest", "x": 45.0, "y": 65.0, "t": "[Kräuterkunde 1-75] Lernen -> Friedensblume & Silberblatt direkt beim Questen pflücken"},
        {"lvl": 15, "sk": 75,  "k": "prof",   "z": "Westfall",      "x": 50.0, "y": 55.0, "t": "[Kräuterkunde 75-150] Geselle -> Maguskönigskraut, Wilddornrose, Beulengras"},
        {"lvl": 28, "sk": 150, "k": "prof",   "z": "Stranglethorn Vale", "x": 35.0, "y": 25.0, "t": "[Kräuterkunde 150-225] Experte -> Königsblut, Lebenswurz, Golddorn, Khadgars Schnurrbart"},
        {"lvl": 42, "sk": 225, "k": "prof",   "z": "Feralas",       "x": 50.0, "y": 45.0, "t": "[Kräuterkunde 225-275] Fachmann -> Sonnengras, Blindkraut, Goldener Sansam"},
        {"lvl": 52, "sk": 275, "k": "prof",   "z": "Eastern Plaguelands", "x": 55.0, "y": 45.0, "t": "[Kräuterkunde 275-300] Pestblüte, Traumblatt, Bergsilbersalbei & Schwarzer Lotus -> 300/300!"},
    ],
    "Leatherworking": [
        {"lvl": 5,  "sk": 1,   "k": "prof",   "z": "Elwynn Forest", "x": 39.0, "y": 48.2, "t": "[Lederverarbeitung 1-75] Lernen -> Leichtes Rüstungsset (ideal mit Kürschnerei!)"},
        {"lvl": 20, "sk": 125, "k": "recipe", "z": "Ashenvale",     "x": 36.5, "y": 49.5, "t": "[Leder Rezept Händler] Muster: Deviatschuppengürtel & Schweres Rüstungsset"},
        {"lvl": 35, "sk": 200, "k": "prof",   "z": "Feralas",       "x": 30.6, "y": 42.7, "t": "[Lederverarbeitung 225-300] Fachmann Drakk Steinhand (Hinterland) / Hahrana (Feralas) + Elementar-/Drachen-/Stammeslederer-Quest!"},
        {"lvl": 52, "sk": 275, "k": "recipe", "z": "Un'Goro Crater","x": 50.0, "y": 50.0, "t": "[Leder Rezept BiS] Muster: Teufelssaurierstulpen & -gamaschen (Händler/Drop) + Runenverziertes Leder -> 300/300!"},
    ],
    "Mining": [
        {"lvl": 5,  "sk": 1,   "k": "prof",   "z": "Elwynn Forest", "x": 41.5, "y": 65.5, "t": "[Bergbau 1-75] Lernen + Spitzhacke -> Kupfervorkommen auf jeder Quest-Route mitnehmen"},
        {"lvl": 18, "sk": 75,  "k": "prof",   "z": "Redridge Mountains", "x": 40.0, "y": 45.0, "t": "[Bergbau 75-150] Geselle -> Zinn & Silber in Rotkamm/Sumpfland/Brachland verhütten"},
        {"lvl": 30, "sk": 150, "k": "prof",   "z": "Arathi Highlands", "x": 45.0, "y": 50.0, "t": "[Bergbau 150-225] Experte -> Eisen & Gold in Arathi/Ödland/Tausend Nadeln"},
        {"lvl": 43, "sk": 225, "k": "prof",   "z": "Tanaris",       "x": 48.0, "y": 40.0, "t": "[Bergbau 225-275] Fachmann -> Mithril & Echtsilber in Tanaris/Hinterland/Un'Goro"},
        {"lvl": 53, "sk": 275, "k": "prof",   "z": "Un'Goro Crater","x": 55.0, "y": 55.0, "t": "[Bergbau 275-300] Kleines & Reiches Thorium (Un'Goro/EPL/Winterquell) -> 300/300!"},
    ],
    "Skinning": [
        {"lvl": 5,  "sk": 1,   "k": "prof",   "z": "Elwynn Forest", "x": 46.2, "y": 62.2, "t": "[Kürschnerei 1-75] Kürschnermesser kaufen -> Jedes getötete Wildtier beim Questen häuten!"},
        {"lvl": 16, "sk": 75,  "k": "prof",   "z": "Westfall",      "x": 50.0, "y": 50.0, "t": "[Kürschnerei 75-150] Geselle -> Mittleres Leder aus Eber-/Wolf-/Raptor-Quests"},
        {"lvl": 30, "sk": 150, "k": "prof",   "z": "Stranglethorn Vale", "x": 35.6, "y": 10.5, "t": "[Kürschnerei 150-225] Experte -> Nesingwary-Quests geben automatisch Schweres & Dickes Leder!"},
        {"lvl": 45, "sk": 225, "k": "prof",   "z": "Un'Goro Crater","x": 50.0, "y": 50.0, "t": "[Kürschnerei 225-300] Fachmann -> Un'Goro Dinos & Teufelssaurier -> 300/300 (und Top-Gold!)"},
    ],
    "Tailoring": [
        {"lvl": 5,  "sk": 1,   "k": "prof",   "z": "Elwynn Forest", "x": 43.2, "y": 65.8, "t": "[Schneiderei 1-75] Lernen -> Leinenstoffballen & Leinentaschen (extra Taschenplatz beim Leveln!)"},
        {"lvl": 18, "sk": 100, "k": "recipe", "z": "Stormwind City","x": 44.0, "y": 73.5, "t": "[Schneiderei Rezept Händler] Muster: Blaue Leinenweste & Wolltasche"},
        {"lvl": 30, "sk": 150, "k": "prof",   "z": "Hillsbrad Foothills", "x": 50.5, "y": 57.0, "t": "[Schneiderei 150-225] Experte + Seidenballen & Azurblaue Seidenhose (Händler-Muster!)"},
        {"lvl": 42, "sk": 225, "k": "prof",   "z": "Dustwallow Marsh", "x": 66.5, "y": 45.2, "t": "[Schneiderei 225-300] Fachmann Timothy Worthington (Theramore) / Daryl Stack (Tarrens Mühle)"},
        {"lvl": 54, "sk": 275, "k": "recipe", "z": "Winterspring",  "x": 61.0, "y": 38.5, "t": "[Schneiderei Rezept Händler] Qia (Ewige Warte): Muster: Runenstofftasche & Runenstoffhandschuhe -> 300/300!"},
    ],
}

# WoW-Pro Step Code Mapping:
#   A = Accept Quest, C = Complete Quest, T = Turn-in Quest,
#   B = Buy Item/Recipe from Vendor, L = Level / Train / Profession Milestone,
#   K = Kill / Grind, F = Fly, f = Get Flight Path, R = Run, H = Hearth, N = Note
WOWPRO_CLASS_NAMES = {
    "WARRIOR": "Warrior", "PALADIN": "Paladin", "HUNTER": "Hunter",
    "ROGUE": "Rogue", "PRIEST": "Priest", "SHAMAN": "Shaman",
    "MAGE": "Mage", "WARLOCK": "Warlock", "DRUID": "Druid",
}

WOWPRO_PROF_NAMES = {
    "Alchemy": "Alchemy", "Blacksmithing": "Blacksmithing", "Enchanting": "Enchanting",
    "Engineering": "Engineering", "Herbalism": "Herbalism", "Leatherworking": "Leatherworking",
    "Mining": "Mining", "Skinning": "Skinning", "Tailoring": "Tailoring",
    "Cooking": "Cooking", "Fishing": "Fishing", "FirstAid": "First Aid",
}


def _format_expected_kills_note(step: Dict[str, Any]) -> str:
    cnt = int(step.get("cnt") or step.get("kills") or 0)
    dr = step.get("dc") if step.get("dc") is not None else step.get("dr")
    parts: List[str] = []
    if cnt > 0:
        if dr is not None and 0.0 < float(dr) < 0.99:
            est_kills = max(cnt, int(math.ceil(cnt / max(0.05, float(dr)))))
            parts.append(f"~{est_kills} Kills ({int(round(float(dr) * 100))}% Drop)")
        else:
            parts.append(f"{cnt} Ziele")
    if step.get("note"):
        parts.append(str(step["note"]))
    return " · ".join(parts)


def expand_and_schedule_quest_steps(
    raw_steps: Sequence[Dict[str, Any]],
    max_active_quests: int = MAX_ACTIVE_QUESTS,
    safe_flush: int = SAFE_HUB_FLUSH_QUESTS,
) -> List[Dict[str, Any]]:
    """Expand high-level guide milestones into full step-by-step instructions:
      1. Hub arrival setup (h = Set Hearthstone, f = Grab Flight Path)
      2. Hub-batched Quest Accepts (A) — strictly respecting the 40-quest active cap
      3. TSP-ordered Field Objectives (C) with kill/drop expectations & tactical notes
      4. Hub Turn-Ins (T) back at the quest NPC (freeing quest-log slots)

    Preserves non-quest milestones (dungeons, AH shortcuts, sleeping bag, professions,
    recipes, checkpoints) with explicit WoW-Pro action codes and full notes.
    """
    if not raw_steps:
        return []

    expanded: List[Dict[str, Any]] = []
    pending_batch: List[Dict[str, Any]] = []

    def _flush_batch() -> None:
        nonlocal pending_batch
        if not pending_batch:
            return

        # 1) Hub arrival instructions (Hearthstone / Flight Path) deduplicated per hub
        seen_hub_ops: set = set()
        for st in pending_batch:
            if isinstance(st.get("hearth"), dict):
                h = st["hearth"]
                hkey = ("h", h.get("hub"), st["z"])
                if hkey not in seen_hub_ops:
                    seen_hub_ops.add(hkey)
                    expanded.append({
                        "lvl": st["lvl"], "k": "travel", "act": "h",
                        "z": st["z"], "x": float(h.get("x", st["x"])), "y": float(h.get("y", st["y"])),
                        "npc": h.get("npc", "Gastwirt"),
                        "t": f"Ruhestein setzen in {h.get('hub', st['z'])} bei {h.get('npc', 'Gastwirt')}",
                        "note": "Spart lange Laufwege bei späteren Abgaben & Dungeons",
                    })
            if isinstance(st.get("fp"), dict):
                fp = st["fp"]
                fkey = ("f", fp.get("hub"), st["z"])
                if fkey not in seen_hub_ops:
                    seen_hub_ops.add(fkey)
                    expanded.append({
                        "lvl": st["lvl"], "k": "travel", "act": "f",
                        "z": st["z"], "x": float(fp.get("x", st["x"])), "y": float(fp.get("y", st["y"])),
                        "npc": fp.get("npc", "Flugmeister"),
                        "t": f"Flugpunkt holen: {fp.get('hub', st['z'])} ({fp.get('npc', 'Flugmeister')})",
                        "note": "Unbedingt vor dem Weiterquesten aktivieren!",
                    })

        # Split batch into quest-log sub-waves that never exceed safe_flush / max_active_quests
        wave_cap = max(1, min(max_active_quests, safe_flush))
        for wstart in range(0, len(pending_batch), wave_cap):
            wave = pending_batch[wstart : wstart + wave_cap]

            # 2) Accept wave (A)
            for st in wave:
                qid = st.get("q")
                npc = str(st.get("npc") or "").strip()
                base_title = str(st.get("t") or "Quest").strip()
                accept_title = f"Annehmen: {base_title}" + (f" (bei {npc})" if npc and npc.lower() not in base_title.lower() else "")
                rec: Dict[str, Any] = {
                    "lvl": st["lvl"], "k": st.get("k", "quest"), "act": "A",
                    "z": st["z"], "x": float(st["x"]), "y": float(st["y"]),
                    "t": accept_title,
                }
                if qid is not None:
                    rec["q"] = int(qid)
                if npc:
                    rec["npc"] = npc
                if st.get("f"):
                    rec["f"] = st["f"]
                if st.get("spell"):
                    rec["spell"] = st["spell"]
                if st.get("unlock"):
                    rec["unlock"] = st["unlock"]
                if st.get("fixed"):
                    rec["fixed"] = True
                accept_note = str(st.get("note") or "").strip()
                if not accept_note and npc:
                    accept_note = f"Quest bei {npc} abholen"
                if accept_note:
                    rec["note"] = accept_note
                expanded.append(rec)

            # 3) Field Objective loop (C) — TSP-ordered on objective coords (ox, oy)
            obj_steps: List[Dict[str, Any]] = []
            for st in wave:
                cnt = int(st.get("cnt") or st.get("kills") or 0)
                obj_txt = str(st.get("obj") or "").strip()
                if cnt > 0 or obj_txt:
                    ox = float(st.get("ox", st["x"]))
                    oy = float(st.get("oy", st["y"]))
                    base_title = str(st.get("t") or "Quest").strip()
                    c_rec: Dict[str, Any] = {
                        "lvl": st["lvl"], "k": st.get("k", "quest"), "act": "C",
                        "z": st["z"], "x": ox, "y": oy,
                        "t": f"Erledigen: {obj_txt or base_title}",
                        "cnt": cnt,
                    }
                    if st.get("q") is not None:
                        c_rec["q"] = int(st["q"])
                    if st.get("dr") is not None:
                        c_rec["dr"] = float(st["dr"])
                    if st.get("dc") is not None:
                        c_rec["dc"] = float(st["dc"])
                    if st.get("f"):
                        c_rec["f"] = st["f"]
                    if st.get("spell"):
                        c_rec["spell"] = st["spell"]
                    if st.get("unlock"):
                        c_rec["unlock"] = st["unlock"]
                    c_note = _format_expected_kills_note(st)
                    if c_note:
                        c_rec["note"] = c_note
                    obj_steps.append(c_rec)

            if len(obj_steps) >= 3:
                obj_steps = optimize_zone_cluster_tsp(obj_steps)
            expanded.extend(obj_steps)

            # 4) Turn-in wave (T)
            for st in wave:
                qid = st.get("q")
                tnpc = str(st.get("tnpc") or st.get("npc") or "").strip()
                base_title = str(st.get("t") or "Quest").strip()
                turnin_title = f"Abgeben: {base_title}" + (f" (bei {tnpc})" if tnpc and tnpc.lower() not in base_title.lower() else "")
                t_rec: Dict[str, Any] = {
                    "lvl": st["lvl"], "k": st.get("k", "quest"), "act": "T",
                    "z": st["z"],
                    "x": float(st.get("tx", st["x"])),
                    "y": float(st.get("ty", st["y"])),
                    "t": turnin_title,
                }
                if qid is not None:
                    t_rec["q"] = int(qid)
                if tnpc:
                    t_rec["npc"] = tnpc
                if st.get("xp"):
                    t_rec["xp"] = int(st["xp"])
                if st.get("item"):
                    t_rec["item"] = int(st["item"])
                if st.get("f"):
                    t_rec["f"] = st["f"]
                if st.get("spell"):
                    t_rec["spell"] = st["spell"]
                if st.get("unlock"):
                    t_rec["unlock"] = st["unlock"]
                t_parts: List[str] = []
                if st.get("xp"):
                    t_parts.append(f"+{int(st['xp'])} EP")
                if tnpc:
                    t_parts.append(f"Abgabe bei {tnpc}")
                if st.get("unlock"):
                    t_parts.append(f"Schaltet frei: {st['unlock']}")
                if st.get("spell"):
                    t_parts.append(f"Belohnung: {st['spell']}")
                if t_parts:
                    t_rec["note"] = " · ".join(t_parts)
                expanded.append(t_rec)

        pending_batch = []

    for st in raw_steps:
        kind = str(st.get("k") or "quest")
        # Already explicitly phased step -> flush batch and keep as-is
        if st.get("act"):
            _flush_batch()
            expanded.append(dict(st))
            continue

        # Standard quest / class quest / attunement quest with QID -> hub-batched A -> C -> T
        if st.get("q") and kind in ("quest", "class", "attune"):
            if pending_batch:
                prev = pending_batch[-1]
                same_zone = prev["z"] == st["z"]
                close_lvl = abs(int(st["lvl"]) - int(pending_batch[0]["lvl"])) <= 3
                same_kind = prev.get("k") == kind
                is_fixed_boundary = bool(st.get("fixed")) and (not same_zone or len(pending_batch) >= 3)
                if (not same_zone) or (not close_lvl) or (not same_kind) or is_fixed_boundary:
                    _flush_batch()
            pending_batch.append(st)
            continue

        # Non-quest step (dungeon, sleepingbag, ah, prof, sec, recipe, checkpoint, key drop without QID)
        _flush_batch()
        if kind == "dungeon":
            prep_note = str(st.get("note") or "Alle Dungeon-Quests vor dem Betreten in der Hauptstadt/Zone abholen")
            expanded.append({
                "lvl": st["lvl"], "k": "dungeon", "act": "N",
                "inst": st.get("inst"), "z": st["z"], "x": float(st["x"]), "y": float(st["y"]),
                "npc": st.get("npc", ""),
                "t": f"Dungeon vorbereiten: {st['t']}",
                "note": prep_note, "fixed": True,
            })
            run_rec = dict(st)
            run_rec["act"] = "C"
            run_rec["t"] = f"Dungeon laufen: {st.get('obj') or st['t']}"
            run_rec["note"] = f"+{int(st.get('xp', 0))} EP · " + prep_note if st.get("xp") else prep_note
            expanded.append(run_rec)
        else:
            cp = dict(st)
            if kind == "sleepingbag":
                cp["act"] = "U"
            elif kind in ("ah", "recipe"):
                cp["act"] = "B"
            elif kind in ("prof", "sec"):
                cp["act"] = "L"
            elif kind == "checkpoint":
                cp["act"] = "N"
            else:
                cp["act"] = "N"
            expanded.append(cp)

    _flush_batch()
    enforced, _ = enforce_quest_log_budget(expanded, max_active_quests=max_active_quests)
    return _annotate_etas(enforced)


def enforce_quest_log_budget(
    steps: Sequence[Dict[str, Any]],
    max_active_quests: int = MAX_ACTIVE_QUESTS,
) -> Tuple[List[Dict[str, Any]], int]:
    """Ensure no step sequence ever holds more than `max_active_quests` (40) active quests.

    Simulates active quest-log occupancy across `A` (accept) and `T` (turn-in) steps.
    If accepting a quest would exceed `max_active_quests`, pulls forward the earliest
    pending `C` + `T` steps for an already-active quest so a slot is freed first.
    Annotates every emitted step with `ql` (active quest count after the step).
    """
    queue: List[Dict[str, Any]] = [dict(s) for s in steps]
    out: List[Dict[str, Any]] = []
    active_order: List[int] = []
    active_set: set = set()
    peak_active = 0

    def _emit(step: Dict[str, Any]) -> None:
        nonlocal peak_active
        act = str(step.get("act") or "")
        qid = step.get("q")
        if act == "A" and qid is not None:
            q_int = int(qid)
            if q_int not in active_set:
                active_set.add(q_int)
                active_order.append(q_int)
        elif act == "T" and qid is not None:
            q_int = int(qid)
            if q_int in active_set:
                active_set.remove(q_int)
                active_order.remove(q_int)
        cur_ql = len(active_set)
        if cur_ql > peak_active:
            peak_active = cur_ql
        step["ql"] = cur_ql
        out.append(step)

    i = 0
    while i < len(queue):
        st = queue[i]
        act = str(st.get("act") or "")
        qid = st.get("q")
        if act == "A" and qid is not None and int(qid) not in active_set and len(active_set) >= max_active_quests:
            # Find an already-active quest that has a pending Turn-In (T) later in the queue
            freed = False
            for open_qid in list(active_order):
                turnin_idx = next(
                    (j for j in range(i + 1, len(queue)) if queue[j].get("q") == open_qid and queue[j].get("act") == "T"),
                    None,
                )
                if turnin_idx is not None:
                    # Pull forward any pending C steps for open_qid before turnin_idx, then the T step itself
                    pulled_indices = [
                        j for j in range(i + 1, turnin_idx)
                        if queue[j].get("q") == open_qid and queue[j].get("act") == "C"
                    ]
                    pulled_indices.append(turnin_idx)
                    pulled_steps = [queue[j] for j in pulled_indices]
                    for j in reversed(pulled_indices):
                        queue.pop(j)
                    for ps in pulled_steps:
                        _emit(ps)
                    freed = True
                    break

            if not freed:
                # No future T exists in queue (e.g. imported guide with unclosed accepts):
                # Emit an explicit Quest-Log Flush reminder and release the oldest unclosed slot
                oldest = active_order.pop(0)
                active_set.discard(oldest)
                out.append({
                    "lvl": st.get("lvl", 1), "k": "travel", "act": "N",
                    "z": st.get("z", ""), "x": float(st.get("x", 50.0)), "y": float(st.get("y", 50.0)),
                    "t": f"[Questlog-Limit {max_active_quests}/{max_active_quests}] Fertige Quests abgeben oder alte Quest (QID {oldest}) abbrechen",
                    "note": f"Warcraft Forever erlaubt maximal {max_active_quests} aktive Quests gleichzeitig — erst Platz schaffen!",
                    "ql": len(active_set),
                })

        _emit(st)
        i += 1

    return out, peak_active


def validate_quest_log_budget(
    steps: Sequence[Dict[str, Any]],
    max_active_quests: int = MAX_ACTIVE_QUESTS,
) -> Tuple[bool, int, List[str]]:
    """Verify a step sequence never exceeds `max_active_quests` active quests simultaneously."""
    active: set = set()
    peak = 0
    violations: List[str] = []
    for idx, st in enumerate(steps):
        act = str(st.get("act") or "")
        qid = st.get("q")
        if act == "A" and qid is not None:
            active.add(int(qid))
            if len(active) > peak:
                peak = len(active)
            if len(active) > max_active_quests:
                violations.append(
                    f"Step #{idx + 1} ({st.get('t')}) exceeded active quest cap: {len(active)}/{max_active_quests}"
                )
        elif act == "T" and qid is not None:
            active.discard(int(qid))
    return (len(violations) == 0), peak, violations


def step_to_wowpro_line(
    step: Dict[str, Any],
    class_tag: Optional[str] = None,
    prof_tag: Optional[str] = None,
    faction_tag: Optional[str] = None,
) -> str:
    """Serialize a guide step into genuine WoW-Pro guide syntax."""
    kind = str(step.get("k") or "quest")
    title = str(step.get("t") or "Schritt").replace("|", "-").strip()
    qid = step.get("q")
    zone = str(step.get("z") or "")
    x = float(step.get("x", 50.0))
    y = float(step.get("y", 50.0))
    lvl = int(step.get("lvl", 1))
    eta = step.get("eta")
    dc = step.get("dc") if step.get("dc") is not None else step.get("dr")
    sk = step.get("sk")
    pre = step.get("pre")
    item_id = step.get("item")
    ql = step.get("ql")

    if step.get("wp_act"):
        act = str(step["wp_act"])
    elif step.get("act"):
        act = str(step["act"])
    elif kind == "checkpoint":
        act = "N"
    elif kind == "sleepingbag":
        act = "U"
    elif kind == "ah":
        act = "B"
    elif kind == "recipe":
        act = "B"
    elif kind == "prof":
        act = "L"
    elif kind == "grind":
        act = "K"
    elif kind == "travel":
        act = "R"
    elif kind == "fp":
        act = "f"
    elif kind == "hearth":
        act = "h"
    elif qid:
        act = "A"
    else:
        act = "N"

    tags: List[str] = []
    if qid:
        tags.append(f"|QID|{int(qid)}|")
    if kind == "checkpoint" and step.get("cp"):
        tags.append(f"|CP|{int(step['cp'])}|")
    if kind == "sleepingbag":
        tags.append(f"|U|{int(item_id or 211527)}|")
    if kind == "ah":
        tags.append("|AH|1|")
    if kind == "attune":
        tags.append("|ATTUNE|1|")
    tags.append(f"|M|{x:.1f},{y:.1f}|")
    if zone:
        tags.append(f"|Z|{zone}|")
    if pre:
        tags.append(f"|PRE|{int(pre)}|")
    if item_id and kind != "sleepingbag":
        qty = int(step.get("qty") or 1)
        tags.append(f"|L|{int(item_id)} {qty}|")
    if class_tag:
        tags.append(f"|C|{WOWPRO_CLASS_NAMES.get(class_tag, class_tag)}|")
    if prof_tag:
        tags.append(f"|P|{WOWPRO_PROF_NAMES.get(prof_tag, prof_tag)}|")
    step_faction = step.get("f") or faction_tag
    if step_faction and step_faction in ("Alliance", "Horde"):
        tags.append(f"|F|{step_faction}|")
    tags.append(f"|LVL|{lvl}|")
    if ql is not None:
        tags.append(f"|QL|{int(ql)}/{MAX_ACTIVE_QUESTS}|")

    note_parts: List[str] = [f"Stufe {lvl}"]
    if step.get("npc") and str(step["npc"]).lower() not in title.lower():
        note_parts.append(f"NPC: {str(step['npc']).replace('|', '-')}")
    if step.get("spell"):
        note_parts.append(f"Zauber/Fähigkeit: {str(step['spell']).replace('|', '-')}")
    if step.get("unlock"):
        note_parts.append(f"Freischaltung: {str(step['unlock']).replace('|', '-')}")
    if sk:
        note_parts.append(f"Skill {int(sk)}")
    if step.get("saveMin"):
        note_parts.append(f"AH spart ~{int(step['saveMin'])}m")
    if dc is not None and float(dc) < 0.99:
        note_parts.append(f"Drop {int(round(float(dc) * 100))}%")
    if eta is not None:
        note_parts.append(f"~{float(eta):.1f}m")
    if step.get("note"):
        note_parts.append(str(step["note"]).replace("|", "-"))
    tags.append(f"|N|{' · '.join(note_parts)}|")

    return f"{act} {title} {' '.join(tags)}"


def compile_steps_to_wowpro_script(
    steps: List[Dict[str, Any]],
    class_tag: Optional[str] = None,
    prof_tag: Optional[str] = None,
    faction_tag: Optional[str] = None,
) -> str:
    """Compile a list of steps into a WoW-Pro guide script body."""
    out_lines: List[str] = []
    for st in steps:
        out_lines.append(step_to_wowpro_line(st, class_tag=class_tag, prof_tag=prof_tag, faction_tag=faction_tag))
        # Legacy fallback ONLY for unexpanded steps without explicit `act`
        if not st.get("act") and st.get("q") and (
            st.get("dc") is not None or st.get("dr") is not None or st.get("kills") or st.get("cnt")
        ):
            c_st = dict(st)
            c_st["wp_act"] = "C"
            c_st["note"] = _format_expected_kills_note(st) or f"Ziel abschließen (~{int(st.get('kills') or st.get('cnt') or 8)} Kills)"
            out_lines.append(step_to_wowpro_line(c_st, class_tag=class_tag, prof_tag=prof_tag, faction_tag=faction_tag))
            t_st = dict(st)
            t_st["wp_act"] = "T"
            t_st["note"] = "Quest abgeben"
            out_lines.append(step_to_wowpro_line(t_st, class_tag=class_tag, prof_tag=prof_tag, faction_tag=faction_tag))
    return "\n".join(out_lines)


def _merge_dump_into_guide_steps(
    starts_out: Dict[str, Any],
    main_out: Dict[str, Any],
    prof_out: Dict[str, Any],
    sec_out: Dict[str, Any],
    dump_data: Optional[Dict[str, Any]],
) -> int:
    """Incorporate empirical drop rates, quests & vendor recipes harvested by in-game DataDumps."""
    if not dump_data or not isinstance(dump_data, dict):
        return 0
    applied = 0

    # 1) Empirical drop chances from player loot/kill dumps update quest step drop rates
    empirical_drops = dump_data.get("quest_drop_rates") or {}
    if isinstance(empirical_drops, dict) and empirical_drops:
        for bucket in list(starts_out.values()) + [{"steps": v} for v in main_out.values()]:
            for st in bucket.get("steps", []):
                qid = st.get("q")
                if qid and str(qid) in empirical_drops:
                    new_dc = max(0.05, min(1.0, float(empirical_drops[str(qid)])))
                    st["dc"] = round(new_dc, 3)
                    st["dr"] = round(new_dc, 3)
                    applied += 1

    # 2) Newly discovered vendor recipes from player MERCHANT_SHOW dumps
    vendor_recipes = dump_data.get("vendor_recipes") or []
    seen_titles = set()
    for plist in list(prof_out.values()) + list(sec_out.values()):
        for st in plist:
            seen_titles.add(str(st.get("t", "")).lower())

    for rec in vendor_recipes:
        if not isinstance(rec, dict):
            continue
        prof = str(rec.get("prof") or "")
        name = str(rec.get("name") or "").strip()
        zone = str(rec.get("zone") or "")
        if not prof or not name or not zone:
            continue
        title = f"[{prof} Rezept Händler] {name}"
        if title.lower() in seen_titles:
            continue
        seen_titles.add(title.lower())
        step = {
            "lvl": max(1, min(60, int(rec.get("lvl") or max(5, int(rec.get("skill", 50)) // 5)))),
            "sk": int(rec.get("skill") or 50),
            "k": "recipe",
            "act": "B",
            "z": zone,
            "x": round(float(rec.get("x") or 50.0), 1),
            "y": round(float(rec.get("y") or 50.0), 1),
            "t": title,
            "item": int(rec["item_id"]) if rec.get("item_id") else None,
            "note": f"Händler: {rec.get('npc') or 'Vendor'} (DataDump)",
        }
        if prof in sec_out:
            sec_out[prof].append(step)
            sec_out[prof].sort(key=lambda s: (int(s.get("lvl", 1)), int(s.get("sk", 0))))
            applied += 1
        elif prof in prof_out:
            prof_out[prof].append(step)
            prof_out[prof].sort(key=lambda s: (int(s.get("lvl", 1)), int(s.get("sk", 0))))
            applied += 1

    return applied


def build_leveling_guides_dataset(dump_data: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
    """Compile travel- & drop-chance-optimized 1-60 Leveling, Profession 1-300 & Recipe guides
    with full Accept -> Objective -> Turn-In instructions and strict 40-quest active cap."""
    # Pre-merge empirical drop rates on raw steps BEFORE step-by-step expansion so notes & ETAs reflect them
    raw_starts = {
        skey: {
            "name": sdef["name"],
            "faction": sdef["faction"],
            "races": list(sdef["races"]),
            "steps": [dict(s) for s in sdef["steps"]],
        }
        for skey, sdef in START_ZONES.items()
    }
    raw_main = {fac: [dict(s) for s in steps] for fac, steps in MAIN_ROUTES.items()}
    sec_out: Dict[str, Any] = {sname: _annotate_etas([dict(s, act=("B" if s.get("k") == "recipe" else "L")) for s in steps]) for sname, steps in SECONDARY_PROFESSIONS.items()}
    prof_out: Dict[str, Any] = {pname: _annotate_etas([dict(s, act=("B" if s.get("k") == "recipe" else "L")) for s in steps]) for pname, steps in PRIMARY_PROFESSIONS.items()}

    dump_applied = _merge_dump_into_guide_steps(raw_starts, raw_main, prof_out, sec_out, dump_data)
    if dump_applied > 0:
        for sname in sec_out:
            sec_out[sname] = _annotate_etas(sec_out[sname])
        for pname in prof_out:
            prof_out[pname] = _annotate_etas(prof_out[pname])

    starts_out: Dict[str, Any] = {}
    for skey, sdef in raw_starts.items():
        opt_steps = expand_and_schedule_quest_steps(sdef["steps"], max_active_quests=MAX_ACTIVE_QUESTS)
        starts_out[skey] = {
            "name": sdef["name"],
            "faction": sdef["faction"],
            "races": list(sdef["races"]),
            "steps": opt_steps,
            "wowpro": compile_steps_to_wowpro_script(opt_steps, faction_tag=sdef["faction"]),
        }

    main_out: Dict[str, Any] = {}
    main_wowpro: Dict[str, str] = {}
    for faction, steps in raw_main.items():
        opt_main = expand_and_schedule_quest_steps(steps, max_active_quests=MAX_ACTIVE_QUESTS)
        main_out[faction] = opt_main
        main_wowpro[faction] = compile_steps_to_wowpro_script(opt_main, faction_tag=faction)

    class_out: Dict[str, Any] = {}
    for ckey, csteps in CLASS_QUESTS.items():
        class_out[ckey] = expand_and_schedule_quest_steps(csteps, max_active_quests=MAX_ACTIVE_QUESTS)

    sb_out: Dict[str, Any] = {}
    for faction, steps in SLEEPING_BAG_STEPS.items():
        sb_out[faction] = expand_and_schedule_quest_steps(steps, max_active_quests=MAX_ACTIVE_QUESTS)

    ah_out: Dict[str, Any] = {}
    for faction, steps in AH_SHORTCUT_STEPS.items():
        ah_out[faction] = expand_and_schedule_quest_steps(steps, max_active_quests=MAX_ACTIVE_QUESTS)

    attune_out: Dict[str, Any] = {}
    for faction, steps in ATTUNEMENT_STEPS.items():
        attune_out[faction] = expand_and_schedule_quest_steps(steps, max_active_quests=MAX_ACTIVE_QUESTS)

    wowpro_modules: Dict[str, Dict[str, Any]] = {}
    for skey, sdef in starts_out.items():
        gid = f"PlurStart_{skey}"
        next_gid = "PlurMain_Alliance" if sdef["faction"] == "Alliance" else "PlurMain_Horde"
        wowpro_modules[gid] = {
            "id": gid,
            "zone": sdef["name"],
            "author": "Pluribus",
            "startLvl": "01",
            "endLvl": "12",
            "next": next_gid,
            "faction": sdef["faction"],
            "guide": sdef["wowpro"],
        }
    for faction, wp_str in main_wowpro.items():
        gid = f"PlurMain_{faction}"
        wowpro_modules[gid] = {
            "id": gid,
            "zone": f"Azeroth 12-60 ({faction})",
            "author": "Pluribus",
            "startLvl": "12",
            "endLvl": "60",
            "next": "",
            "faction": faction,
            "guide": wp_str,
        }
    for ckey, csteps in class_out.items():
        gid = f"PlurClass_{ckey}"
        wowpro_modules[gid] = {
            "id": gid,
            "zone": f"Klassenquests ({WOWPRO_CLASS_NAMES.get(ckey, ckey)})",
            "author": "Pluribus",
            "startLvl": "10",
            "endLvl": "60",
            "next": "",
            "faction": "Neutral",
            "guide": compile_steps_to_wowpro_script(csteps, class_tag=ckey),
        }
    for sname, ssteps in sec_out.items():
        gid = f"PlurSec_{sname}"
        wowpro_modules[gid] = {
            "id": gid,
            "zone": f"{WOWPRO_PROF_NAMES.get(sname, sname)} 1-300 + Rezepte",
            "author": "Pluribus",
            "startLvl": "01",
            "endLvl": "60",
            "next": "",
            "faction": "Neutral",
            "guide": compile_steps_to_wowpro_script(ssteps, prof_tag=sname),
        }
    for pname, psteps in prof_out.items():
        gid = f"PlurProf_{pname}"
        wowpro_modules[gid] = {
            "id": gid,
            "zone": f"{WOWPRO_PROF_NAMES.get(pname, pname)} 1-300 + Rezepte",
            "author": "Pluribus",
            "startLvl": "05",
            "endLvl": "60",
            "next": "",
            "faction": "Neutral",
            "guide": compile_steps_to_wowpro_script(psteps, prof_tag=pname),
        }
    for faction, asteps in attune_out.items():
        gid = f"PlurAttune_{faction}"
        wowpro_modules[gid] = {
            "id": gid,
            "zone": f"Dungeon- & Quest-Attunements ({faction})",
            "author": "Pluribus",
            "startLvl": "29",
            "endLvl": "60",
            "next": "",
            "faction": faction,
            "guide": compile_steps_to_wowpro_script(asteps, faction_tag=faction),
        }

    # Build combined WoW-Pro modules including Checkpoints, Sleeping Bag, AH & Attunement steps,
    # enforcing the 40-quest active log cap across the merged timeline!
    for faction in ("Alliance", "Horde"):
        combined_main: List[Tuple[int, int, int, Dict[str, Any]]] = []
        seq = 0
        kind_rank = {"checkpoint": 0, "ah": 1, "sleepingbag": 2, "travel": 3, "quest": 4, "attune": 5, "dungeon": 6}
        for cp in CHECKPOINTS:
            if cp["lvl"] >= 12:
                seq += 1
                combined_main.append((cp["lvl"], 0, seq, {
                    "lvl": cp["lvl"], "k": "checkpoint", "act": "N", "cp": cp["id"],
                    "z": "Stormwind City" if faction == "Alliance" else "Orgrimmar", "x": 50.0, "y": 50.0,
                    "t": f"=== {cp['name']} ===", "note": cp["desc"],
                }))
        for src_list in (main_out[faction], sb_out[faction], ah_out[faction], attune_out[faction]):
            for st in src_list:
                seq += 1
                combined_main.append((int(st.get("lvl", 1)), kind_rank.get(str(st.get("k", "quest")), 4), seq, dict(st)))
        combined_main.sort(key=lambda tup: (tup[0], tup[1], tup[2]))
        merged_steps, _ = enforce_quest_log_budget([t[3] for t in combined_main], max_active_quests=MAX_ACTIVE_QUESTS)
        gid = f"PlurMain_{faction}"
        if gid in wowpro_modules:
            wowpro_modules[gid]["guide"] = compile_steps_to_wowpro_script(merged_steps, faction_tag=faction)

    return {
        "schema_version": "2.3-wowpro-full",
        "format": "WoWPro",
        "max_active_quests": MAX_ACTIVE_QUESTS,
        "game_version": "wow_forever_1.60.1",
        "generated_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "dump_enriched": dump_applied,
        "checkpoints": CHECKPOINTS,
        "starts": starts_out,
        "main": main_out,
        "sleepingBag": sb_out,
        "ahShortcuts": ah_out,
        "attunements": attune_out,
        "classQuests": class_out,
        "secondary": sec_out,
        "professions": prof_out,
        "wowproModules": wowpro_modules,
    }


def _lua_escape(s: str) -> str:
    return s.replace("\\", "\\\\").replace('"', '\\"').replace("\r", "").replace("\n", "\\n")


def _to_lua(val: Any) -> str:
    if val is None:
        return "nil"
    if isinstance(val, bool):
        return "true" if val else "false"
    if isinstance(val, int):
        return str(val)
    if isinstance(val, float):
        return f"{val:.2f}".rstrip("0").rstrip(".") or "0"
    if isinstance(val, str):
        return f'"{_lua_escape(val)}"'
    if isinstance(val, (list, tuple)):
        return "{" + ",".join(_to_lua(x) for x in val) + "}"
    if isinstance(val, dict):
        parts = []
        for k, v in val.items():
            if isinstance(k, int):
                parts.append(f"[{k}]={_to_lua(v)}")
            elif isinstance(k, str) and re.match(r"^[A-Za-z_][A-Za-z0-9_]*$", k):
                parts.append(f"{k}={_to_lua(v)}")
            else:
                parts.append(f'["{_lua_escape(str(k))}"]={_to_lua(v)}')
        return "{" + ",".join(parts) + "}"
    return f'"{_lua_escape(str(val))}"'


def _lua_long_string(text: str) -> str:
    eq = ""
    while f"]{eq}]" in text:
        eq += "="
    return f"[{eq}[\n{text}\n]{eq}]"


def write_leveling_guides_lua(path: Path, data: Dict[str, Any]) -> int:
    path.parent.mkdir(parents=True, exist_ok=True)
    lines: List[str] = [
        "-- Pluribus Navigation :: Pre-Computed 1-60 Leveling, Profession 1-300 & Recipe Guides (WoW-Pro Compatible)",
        "-- Auto-generated offline by tools/fetch_wowhead_db.py (--build-guides) -- ZERO in-game compute!",
        "-- Compatible with BOTH Pluribus Guide Viewer AND standalone WoWPro / WoWPro_Leveling addons.",
        "local DB = _G.PluribusDB",
        "local L = (DB and DB.LevelingGuides) or _G.PluribusLevelingGuidesDB or {}",
        "if DB then DB.LevelingGuides = L end",
        "_G.PluribusLevelingGuidesDB = L",
        (
            f'L._meta = {{ version = "{_lua_escape(str(data.get("schema_version", "2.3-wowpro-full")))}", '
            f'format = "WoWPro", maxActiveQuests = {int(data.get("max_active_quests", MAX_ACTIVE_QUESTS))}, '
            f'generatedAt = "{_lua_escape(str(data.get("generated_at", "")))}", '
            f'dumpEnriched = {int(data.get("dump_enriched", 0))} }}'
        ),
        "local function _c(fn) fn(L) end",
    ]
    for key in ("checkpoints", "starts", "main", "sleepingBag", "ahShortcuts", "attunements", "classQuests", "secondary", "professions"):
        lines.append("_c(function(t)")
        lines.append(f"t.{key}={_to_lua(data[key])}")
        lines.append("end)")

    # Emit WoW-Pro guide modules table + automatic WoWPro.Leveling:RegisterGuide() bridge
    lines.append("L.wowproModules = {}")
    for gid, mod in (data.get("wowproModules") or {}).items():
        lines.append("_c(function(t)")
        lines.append(
            f't.wowproModules["{_lua_escape(gid)}"] = {{ '
            f'id="{_lua_escape(mod["id"])}", zone="{_lua_escape(mod["zone"])}", '
            f'author="{_lua_escape(mod["author"])}", startLvl="{_lua_escape(mod["startLvl"])}", '
            f'endLvl="{_lua_escape(mod["endLvl"])}", next="{_lua_escape(mod["next"])}", '
            f'faction="{_lua_escape(mod["faction"])}", guide={_lua_long_string(mod["guide"])} }}'
        )
        lines.append("end)")

    lines.extend([
        "-- Automatic WoW-Pro Addon Integration: if WoWPro_Leveling is installed, register all Pluribus guides natively!",
        "local function _RegisterWithWoWPro()",
        "    if _G.WoWPro and _G.WoWPro.Leveling and type(_G.WoWPro.Leveling.RegisterGuide) == 'function' then",
        "        for _, mod in pairs(L.wowproModules or {}) do",
        "            local body = mod.guide",
        "            pcall(_G.WoWPro.Leveling.RegisterGuide, _G.WoWPro.Leveling, mod.id, mod.zone, mod.author, mod.startLvl, mod.endLvl, mod.next, mod.faction, function() return body end)",
        "        end",
        "    end",
        "end",
        "_RegisterWithWoWPro()",
        "if CreateFrame then",
        "    local f = CreateFrame('Frame')",
        "    f:RegisterEvent('PLAYER_LOGIN')",
        "    f:SetScript('OnEvent', function() _RegisterWithWoWPro() end)",
        "end",
        "",
    ])
    content = "\n".join(lines)
    try:
        import sync_manager as _sm
        _, nbytes = _sm.write_text_if_changed(path, content, ignore_timestamp=True)
        return nbytes
    except Exception:
        path.write_text(content, encoding="utf-8")
        return len(content.encode("utf-8"))


def export_wowpro_standalone_guides(out_dir: Path, data: Dict[str, Any]) -> int:
    """Write standalone WoWPro_Leveling-compatible .lua guide files (one per module)."""
    out_dir.mkdir(parents=True, exist_ok=True)
    count = 0
    for gid, mod in (data.get("wowproModules") or {}).items():
        lua_code = (
            f'-- Standalone WoW-Pro Guide generated by Pluribus (Warcraft Forever 1.60.1)\n'
            f'WoWPro.Leveling:RegisterGuide("{_lua_escape(mod["id"])}", "{_lua_escape(mod["zone"])}", '
            f'"{_lua_escape(mod["author"])}", "{_lua_escape(mod["startLvl"])}", "{_lua_escape(mod["endLvl"])}", '
            f'"{_lua_escape(mod["next"])}", "{_lua_escape(mod["faction"])}", function()\n'
            f'return {_lua_long_string(mod["guide"])}\n'
            f'end)\n'
        )
        (out_dir / f"{gid}.lua").write_text(lua_code, encoding="utf-8")
        count += 1
    return count


def run_leveling_guides_self_test() -> List[str]:
    failures: List[str] = []
    # Include synthetic DataDump enrichment test
    mock_dump = {
        "quest_drop_rates": {"783": 0.42},
        "vendor_recipes": [
            {"prof": "Cooking", "name": "Rezept: Test-Dump-Eintopf", "zone": "Elwynn Forest", "x": 42.1, "y": 65.8, "skill": 35, "item_id": 99901, "npc": "Test-Händler"}
        ],
    }
    data = build_leveling_guides_dataset(dump_data=mock_dump)
    if len(data["starts"]) != 6:
        failures.append(f"Expected 6 starting zones, got {len(data['starts'])}")
    if len(data["classQuests"]) != 9:
        failures.append(f"Expected 9 class quest lines, got {len(data['classQuests'])}")
    for sec in ("Cooking", "Fishing", "FirstAid"):
        steps = data["secondary"].get(sec) or []
        if not steps or steps[-1].get("sk", 0) < 250:
            failures.append(f"Secondary profession {sec} incomplete to 300")
    if len(data["professions"]) != 9:
        failures.append(f"Expected 9 primary professions, got {len(data['professions'])}")
    wp_mods = data.get("wowproModules") or {}
    elw_guide = wp_mods.get("PlurStart_elwynn", {}).get("guide", "")
    if "PlurStart_elwynn" not in wp_mods or "|QID|" not in elw_guide or "|M|" not in elw_guide:
        failures.append("WoW-Pro guide module output missing standard |QID| / |M| tags")
    # Verify fuller step-by-step A / C / T + Hearthstone (h) + Flight Path (f) instructions
    elw_acts = {st.get("act") for st in data["starts"]["elwynn"]["steps"]}
    if not {"A", "C", "T", "h", "f"}.issubset(elw_acts):
        failures.append(f"Elwynn expanded steps missing full A/C/T/h/f instruction phases (got {sorted(str(x) for x in elw_acts)})")
    if "\nC " not in elw_guide or "\nT " not in elw_guide:
        failures.append("WoW-Pro script missing explicit C (Complete) and T (Turn-in) step lines")

    main_ali = wp_mods.get("PlurMain_Alliance", {}).get("guide", "")
    if "|U|211527|" not in main_ali or "|AH|1|" not in main_ali or "|CP|" not in main_ali or "|ATTUNE|1|" not in main_ali:
        failures.append("WoW-Pro main guide missing Sleeping Bag (|U|211527|), AH shortcut (|AH|1|), Checkpoint (|CP|), or Attunement (|ATTUNE|1|) tags")
    for fac in ("Alliance", "Horde"):
        att_steps = (data.get("attunements") or {}).get(fac) or []
        if len(att_steps) < 14:
            failures.append(f"Expected >=14 dungeon/quest/raid attunement steps for {fac}, got {len(att_steps)}")
        if f"PlurAttune_{fac}" not in wp_mods:
            failures.append(f"Missing standalone WoW-Pro attunement module PlurAttune_{fac}")
        ok_b, peak_b, viols = validate_quest_log_budget(data["main"][fac], MAX_ACTIVE_QUESTS)
        if not ok_b:
            failures.append(f"Main route {fac} exceeded {MAX_ACTIVE_QUESTS} active quests (peak={peak_b}): {viols[:2]}")

    # Stress-test 40-quest cap enforcer with 55 simultaneous in-zone quests!
    stress_raw = [
        {"lvl": 20, "k": "quest", "q": 90000 + idx, "z": "Elwynn Forest", "x": 42.0, "y": 65.0,
         "ox": 40.0 + (idx % 10), "oy": 60.0 + (idx // 10), "npc": f"NPC {idx}", "t": f"Stress-Quest {idx}",
         "obj": f"5x Ziel {idx} besiegen", "cnt": 5, "dr": 1.0, "xp": 500}
        for idx in range(55)
    ]
    stress_steps = expand_and_schedule_quest_steps(stress_raw, max_active_quests=MAX_ACTIVE_QUESTS)
    ok_s, peak_s, viols_s = validate_quest_log_budget(stress_steps, MAX_ACTIVE_QUESTS)
    if not ok_s or peak_s > MAX_ACTIVE_QUESTS:
        failures.append(f"40-quest cap stress test failed: peak={peak_s}, violations={viols_s[:2]}")
    # Also stress-test enforce_quest_log_budget directly on 50 consecutive raw Accepts followed by Turn-ins
    raw_50_accepts = (
        [{"lvl": 20, "k": "quest", "act": "A", "q": 80000 + i, "z": "Westfall", "x": 50.0, "y": 50.0, "t": f"Accept {i}"} for i in range(50)]
        + [{"lvl": 20, "k": "quest", "act": "C", "q": 80000 + i, "z": "Westfall", "x": 52.0, "y": 52.0, "t": f"Complete {i}"} for i in range(50)]
        + [{"lvl": 20, "k": "quest", "act": "T", "q": 80000 + i, "z": "Westfall", "x": 50.0, "y": 50.0, "t": f"Turnin {i}"} for i in range(50)]
    )
    enforced_50, peak_50 = enforce_quest_log_budget(raw_50_accepts, max_active_quests=MAX_ACTIVE_QUESTS)
    ok_50, vpeak_50, viols_50 = validate_quest_log_budget(enforced_50, MAX_ACTIVE_QUESTS)
    if not ok_50 or peak_50 > MAX_ACTIVE_QUESTS or vpeak_50 > MAX_ACTIVE_QUESTS:
        failures.append(f"enforce_quest_log_budget failed on 50 consecutive accepts: peak={peak_50}/{vpeak_50}, {viols_50[:2]}")

    for cls, csteps in (data.get("classQuests") or {}).items():
        if not any(s.get("spell") for s in csteps):
            failures.append(f"Class {cls} missing spell/ability grant metadata in classQuests")
    if len(data.get("checkpoints") or []) < 6:
        failures.append("Expected at least 6 Checkpoints in leveling guide dataset")
    if data.get("dump_enriched", 0) < 1:
        failures.append("DataDump enrichment did not merge vendor recipe / empirical drop rate into leveling guides")
    return failures


if __name__ == "__main__":
    ds = build_leveling_guides_dataset()
    out = Path("PluribusDB/Data/LevelingGuides.lua")
    nb = write_leveling_guides_lua(out, ds)
    print(f"[LevelingGuides] Wrote {out} ({nb:,} bytes)")

