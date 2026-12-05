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


# ==============================================================================
# 1. STARTING ZONES (LEVEL 1-12, ALL 6 CLASSIC STARTING ZONES)
# ==============================================================================

START_ZONES: Dict[str, Dict[str, Any]] = {
    "elwynn": {
        "name": "Wald von Elwynn (Mensch)",
        "faction": "Alliance",
        "races": ["Human"],
        "steps": [
            {"lvl": 1,  "k": "quest", "q": 783,  "z": "Elwynn Forest", "x": 48.2, "y": 42.9, "t": "Bedrohung von innen -> Kobolde in Nordhain", "cnt": 8, "dr": 1.0, "xp": 340, "fixed": True},
            {"lvl": 2,  "k": "quest", "q": 5261, "z": "Elwynn Forest", "x": 47.6, "y": 35.4, "t": "Eagan Peltskinner: 8 Jungwölfe (Fleisch für Kochen behalten!)", "cnt": 8, "dr": 0.75, "xp": 450},
            {"lvl": 3,  "k": "quest", "q": 7,    "z": "Elwynn Forest", "x": 49.5, "y": 38.0, "t": "Säuberung der Kobold-Mine (Nordhain)", "cnt": 10, "dr": 1.0, "xp": 620},
            {"lvl": 4,  "k": "quest", "q": 3904, "z": "Elwynn Forest", "x": 54.0, "y": 44.5, "t": "Millys Ernte + Garrick Schleichfuß (Defias-Weinberg)", "cnt": 8, "dr": 0.9, "xp": 920},
            {"lvl": 5,  "k": "quest", "q": 60,   "z": "Elwynn Forest", "x": 42.1, "y": 65.9, "t": "Goldhain: Ruhestein setzen, Erste Hilfe & Kochen lernen!", "cnt": 0, "dr": 1.0, "xp": 450, "fixed": True},
            {"lvl": 6,  "k": "quest", "q": 85,   "z": "Elwynn Forest", "x": 38.6, "y": 81.8, "t": "Fargotiefmine + Koboldkerzen (8 Kerzen, ~65% Drop)", "cnt": 8, "dr": 0.65, "xp": 1150},
            {"lvl": 7,  "k": "quest", "q": 88,   "z": "Elwynn Forest", "x": 69.5, "y": 79.4, "t": "Prinzessin muss sterben! (Brackwells Kürbisbeet)", "cnt": 1, "dr": 1.0, "xp": 1200},
            {"lvl": 8,  "k": "quest", "q": 40,   "z": "Elwynn Forest", "x": 74.0, "y": 72.2, "t": "Holzfällerlager des Osttals: Murlocs & Wölfe", "cnt": 10, "dr": 0.60, "xp": 1450},
            {"lvl": 9,  "k": "quest", "q": 176,  "z": "Elwynn Forest", "x": 27.6, "y": 93.0, "t": "Gesucht: Hogger! (Gruppe oder Kiten -> Lvl 10-11)", "cnt": 1, "dr": 1.0, "xp": 1950},
            {"lvl": 11, "k": "quest", "q": 109,  "z": "Westfall",      "x": 56.3, "y": 47.5, "t": "Späherkuppe Westfall: Flugpunkt & Eintopf-Quest annehmen!", "cnt": 0, "dr": 1.0, "xp": 850, "fixed": True},
        ],
    },
    "dun_morogh": {
        "name": "Dun Morogh (Zwerg / Gnom)",
        "faction": "Alliance",
        "races": ["Dwarf", "Gnome"],
        "steps": [
            {"lvl": 1,  "k": "quest", "q": 179,  "z": "Dun Morogh", "x": 29.9, "y": 71.2, "t": "Eisklammtal: Wölfe & Troggs (Fleisch für Kochen sammeln!)", "cnt": 8, "dr": 0.80, "xp": 420, "fixed": True},
            {"lvl": 3,  "k": "quest", "q": 182,  "z": "Dun Morogh", "x": 22.7, "y": 71.4, "t": "Die Trollhöhle: Frostmähnen-Welpen", "cnt": 10, "dr": 1.0, "xp": 720},
            {"lvl": 5,  "k": "quest", "q": 384,  "z": "Dun Morogh", "x": 46.7, "y": 53.8, "t": "Kharanos: Ruhestein, Berufe & Bier-Eberrippchen (Kochrezept!)", "cnt": 6, "dr": 0.70, "xp": 980, "fixed": True},
            {"lvl": 7,  "k": "quest", "q": 312,  "z": "Dun Morogh", "x": 38.5, "y": 54.0, "t": "Tundras Vorräte + Wendigos in der Eisbärenhöhle", "cnt": 10, "dr": 0.65, "xp": 1350},
            {"lvl": 9,  "k": "quest", "q": 412,  "z": "Dun Morogh", "x": 68.7, "y": 56.0, "t": "Steinbruch Gol'Bolar & Piloten-Quests -> Loch Modan", "cnt": 10, "dr": 0.70, "xp": 1750},
            {"lvl": 11, "k": "quest", "q": 418,  "z": "Loch Modan", "x": 34.5, "y": 49.0, "t": "Thelsamar: Flugpunkt & Thelsamar-Blutwurst (Kochrezept!)", "cnt": 9, "dr": 0.55, "xp": 1900, "fixed": True},
        ],
    },
    "teldrassil": {
        "name": "Teldrassil (Nachtelf)",
        "faction": "Alliance",
        "races": ["Night Elf"],
        "steps": [
            {"lvl": 1,  "k": "quest", "q": 456,  "z": "Teldrassil", "x": 58.7, "y": 44.3, "t": "Laubschattental: Nachtsäbler & Eber", "cnt": 8, "dr": 1.0, "xp": 410, "fixed": True},
            {"lvl": 3,  "k": "quest", "q": 916,  "z": "Teldrassil", "x": 57.8, "y": 35.0, "t": "Waldweber-Gift (10 Giftbeutel, ~65% Drop)", "cnt": 10, "dr": 0.65, "xp": 780},
            {"lvl": 5,  "k": "quest", "q": 2159, "z": "Teldrassil", "x": 55.6, "y": 59.8, "t": "Dolanaar: Ruhestein, Kochen/Angeln/Erste Hilfe lernen", "cnt": 0, "dr": 1.0, "xp": 650, "fixed": True},
            {"lvl": 7,  "k": "quest", "q": 488,  "z": "Teldrassil", "x": 60.4, "y": 56.3, "t": "Zenns Gebot (Eulen/Säbler/Spinnen effizient kombinieren)", "cnt": 9, "dr": 0.60, "xp": 1350},
            {"lvl": 9,  "k": "quest", "q": 932,  "z": "Teldrassil", "x": 45.0, "y": 58.0, "t": "Gewundener Hass (Lord Melenas) + Relikte des Erwachens", "cnt": 5, "dr": 0.9, "xp": 1800},
            {"lvl": 11, "k": "quest", "q": 983,  "z": "Darkshore",  "x": 37.0, "y": 44.0, "t": "Auberdine (Dunkelküste): Flugpunkt & Hafen-Quest-Hub", "cnt": 6, "dr": 0.70, "xp": 1650, "fixed": True},
        ],
    },
    "durotar": {
        "name": "Durotar (Orc / Troll)",
        "faction": "Horde",
        "races": ["Orc", "Troll"],
        "steps": [
            {"lvl": 1,  "k": "quest", "q": 4641, "z": "Durotar", "x": 43.3, "y": 68.5, "t": "Tal der Prüfungen: Eber, Skorpide & Sarkoth", "cnt": 10, "dr": 0.75, "xp": 540, "fixed": True},
            {"lvl": 4,  "k": "quest", "q": 792,  "z": "Durotar", "x": 42.6, "y": 54.0, "t": "Brennende Klinge in der Höhle -> Auf nach Klingenhügel", "cnt": 12, "dr": 0.85, "xp": 890},
            {"lvl": 6,  "k": "quest", "q": 784,  "z": "Durotar", "x": 51.9, "y": 43.5, "t": "Klingenhügel: Berufe & Kochen/Erste Hilfe lernen + Sen'jin", "cnt": 10, "dr": 0.70, "xp": 1150, "fixed": True},
            {"lvl": 8,  "k": "quest", "q": 815,  "z": "Durotar", "x": 62.0, "y": 82.0, "t": "Echoinseln: Raptoreneier & Zalazane (hohe XP-Dichte!)", "cnt": 10, "dr": 0.65, "xp": 1650},
            {"lvl": 10, "k": "quest", "q": 835,  "z": "Durotar", "x": 52.0, "y": 27.0, "t": "Schädelspalter-Höhle + Orgrimmar Flugpunkt -> Wegekreuz", "cnt": 10, "dr": 0.70, "xp": 1950},
            {"lvl": 12, "k": "quest", "q": 844,  "z": "The Barrens", "x": 51.5, "y": 30.3, "t": "Das Wegekreuz (Brachland): Ruhestein & alle Quests annehmen", "cnt": 7, "dr": 0.65, "xp": 1750, "fixed": True},
        ],
    },
    "mulgore": {
        "name": "Mulgore (Tauren)",
        "faction": "Horde",
        "races": ["Tauren"],
        "steps": [
            {"lvl": 1,  "k": "quest", "q": 747,  "z": "Mulgore", "x": 44.9, "y": 77.1, "t": "Camp Narache: Ebenenschreiter & Pumas (Fleisch für Kochen!)", "cnt": 10, "dr": 0.80, "xp": 500, "fixed": True},
            {"lvl": 4,  "k": "quest", "q": 750,  "z": "Mulgore", "x": 50.0, "y": 81.0, "t": "Dornennarben-Stacheleber -> Auf nach Dorf der Bluthufe", "cnt": 10, "dr": 0.85, "xp": 860},
            {"lvl": 6,  "k": "quest", "q": 766,  "z": "Mulgore", "x": 47.0, "y": 60.5, "t": "Dorf der Bluthufe: Berufe, Angeln & Mazzranache", "cnt": 6, "dr": 0.60, "xp": 1250, "fixed": True},
            {"lvl": 9,  "k": "quest", "q": 772,  "z": "Mulgore", "x": 59.0, "y": 25.0, "t": "Venture Co. Mine & Donnerfels Flugpunkt -> Wegekreuz", "cnt": 12, "dr": 0.75, "xp": 1850},
            {"lvl": 12, "k": "quest", "q": 844,  "z": "The Barrens", "x": 51.5, "y": 30.3, "t": "Das Wegekreuz (Brachland): Ruhestein & Haupt-Questschleife", "cnt": 7, "dr": 0.65, "xp": 1750, "fixed": True},
        ],
    },
    "tirisfal": {
        "name": "Tirisfal (Untoter)",
        "faction": "Horde",
        "races": ["Undead"],
        "steps": [
            {"lvl": 1,  "k": "quest", "q": 363,  "z": "Tirisfal Glades", "x": 30.8, "y": 66.2, "t": "Todesend: Geistlose Zombies & Nachtweber", "cnt": 10, "dr": 0.85, "xp": 520, "fixed": True},
            {"lvl": 4,  "k": "quest", "q": 3902, "z": "Tirisfal Glades", "x": 36.0, "y": 62.0, "t": "Scharlachrote in Todesend -> Auf nach Brill", "cnt": 10, "dr": 0.80, "xp": 890},
            {"lvl": 6,  "k": "quest", "q": 367,  "z": "Tirisfal Glades", "x": 60.6, "y": 51.8, "t": "Brill: Ruhestein, Berufe & Eine neue Seuche", "cnt": 8, "dr": 0.65, "xp": 1250, "fixed": True},
            {"lvl": 9,  "k": "quest", "q": 374,  "z": "Tirisfal Glades", "x": 79.0, "y": 55.0, "t": "Scharlachrote Höfe + Unterstadt -> Zeppelin Orgrimmar / Silberwald", "cnt": 10, "dr": 0.70, "xp": 1850},
            {"lvl": 12, "k": "quest", "q": 421,  "z": "Silverpine Forest", "x": 45.6, "y": 42.6, "t": "Das Grabmal (Silberwald): Flugpunkt & Questschleife / Brachland", "cnt": 8, "dr": 0.75, "xp": 1900, "fixed": True},
        ],
    },
}

# ==============================================================================
# 2. MAIN 12-60 OPTIMAL FACTION TIMELINES (TRAVEL + DROP-CHANCE OPTIMIZED)
# ==============================================================================

MAIN_ROUTES: Dict[str, List[Dict[str, Any]]] = {
    "Alliance": [
        {"lvl": 12, "k": "quest", "q": 38,   "z": "Westfall",           "x": 56.3, "y": 47.5, "t": "Westfall-Eintopf (Kochrezept!) + Defias-Kopftücher (65% Drop)", "cnt": 15, "dr": 0.65, "xp": 2400},
        {"lvl": 14, "k": "quest", "q": 153,  "z": "Westfall",           "x": 45.0, "y": 69.0, "t": "Goretusk-Leberpastete (Kochrezept!) + Erntewächter", "cnt": 16, "dr": 0.55, "xp": 2900},
        {"lvl": 16, "k": "quest", "q": 244,  "z": "Redridge Mountains", "x": 30.8, "y": 59.8, "t": "Seenhain: Flugpunkt, Rotkammgulasch (Kochrezept!) & Gnolle", "cnt": 12, "dr": 0.60, "xp": 3300},
        {"lvl": 18, "k": "dungeon","inst":"dm","z": "Westfall",         "x": 42.5, "y": 71.7, "t": "Todesminen-Komplettlauf (alle 5 Quests vorher einsammeln!)", "cnt": 5, "dr": 1.0, "xp": 8500, "fixed": True},
        {"lvl": 20, "k": "quest", "q": 129,  "z": "Redridge Mountains", "x": 30.8, "y": 59.8, "t": "Schwarzfels-Orks & Burg Steinwacht", "cnt": 14, "dr": 0.75, "xp": 4100},
        {"lvl": 22, "k": "quest", "q": 56,   "z": "Duskwood",           "x": 77.5, "y": 44.3, "t": "Dunkelhain: Nachtwache, Spinnen & Wölfe (Gewürztes Wolfsfleisch!)", "cnt": 15, "dr": 0.65, "xp": 4900},
        {"lvl": 24, "k": "quest", "q": 276,  "z": "Wetlands",           "x": 9.5,  "y": 59.7, "t": "Hafen von Menethil: Krokilisken (Krokiliskensteak Rezept!) & Gnolle", "cnt": 12, "dr": 0.60, "xp": 5400},
        {"lvl": 26, "k": "quest", "q": 173,  "z": "Duskwood",           "x": 18.0, "y": 56.0, "t": "Rabenflucht-Friedhof: Untote, Morbent Fel & Stalvan-Kette", "cnt": 16, "dr": 0.75, "xp": 6200},
        {"lvl": 28, "k": "quest", "q": 1007, "z": "Ashenvale",          "x": 34.4, "y": 48.0, "t": "Astranaar: Flugpunkt, Satyrn & Tiefschwarze Grotte Quests", "cnt": 12, "dr": 0.70, "xp": 6600},
        {"lvl": 30, "k": "quest", "q": 1104, "z": "Thousand Needles",   "x": 78.0, "y": 77.0, "t": "Schimmernde Ebene: Alle 6 Rennbahn-Quests in EINER Schleife!", "cnt": 20, "dr": 0.55, "xp": 9800, "fixed": True},
        {"lvl": 32, "k": "quest", "q": 583,  "z": "Stranglethorn Vale", "x": 35.6, "y": 10.5, "t": "Nesingwarys Expedition: Tiger, Panther & Raptoren (Stufe 1-3)", "cnt": 30, "dr": 1.0, "xp": 11200},
        {"lvl": 35, "k": "quest", "q": 6624, "z": "Dustwallow Marsh",   "x": 67.5, "y": 49.0, "t": "Theramore: Erste Hilfe Triage (225->300!) + Nat Pagle Angeln (225->300!)", "cnt": 15, "dr": 1.0, "xp": 6200, "fixed": True},
        {"lvl": 37, "k": "dungeon","inst":"sm","z": "Tirisfal Glades",  "x": 85.2, "y": 32.5, "t": "Scharlachrotes Kloster (Bibliothek/Waffenkammer/Kathedrale + Quests)", "cnt": 4, "dr": 1.0, "xp": 14500, "fixed": True},
        {"lvl": 40, "k": "quest", "q": 576,  "z": "Stranglethorn Vale", "x": 27.5, "y": 77.0, "t": "Beutebucht + 60% Reittier kaufen! Blutsegelbukaniere & Zanzil", "cnt": 18, "dr": 0.65, "xp": 12000, "fixed": True},
        {"lvl": 43, "k": "quest", "q": 1707, "z": "Tanaris",            "x": 51.5, "y": 28.0, "t": "Gadgetzan: Ruhestein, Muschelette (Kochen 225->300!) & Piraten", "cnt": 20, "dr": 0.65, "xp": 13500},
        {"lvl": 45, "k": "dungeon","inst":"zf","z": "Tanaris",          "x": 38.7, "y": 20.0, "t": "Zul'Farrak-Komplettlauf (alle 6 ZF-Quests inkl. Karotte am Stiel!)", "cnt": 6, "dr": 1.0, "xp": 19500, "fixed": True},
        {"lvl": 47, "k": "quest", "q": 2866, "z": "Feralas",            "x": 30.2, "y": 43.2, "t": "Mondfederfeste: Yetis, Gnoll-Lager & Nistgipfel-Hinterland", "cnt": 18, "dr": 0.65, "xp": 15200},
        {"lvl": 50, "k": "quest", "q": 4493, "z": "Un'Goro Crater",     "x": 43.5, "y": 7.0,  "t": "Marshals Zuflucht: Kristalle, Dinos & Affen (beste 50-54 XP/Std!)", "cnt": 24, "dr": 0.70, "xp": 22000, "fixed": True},
        {"lvl": 53, "k": "quest", "q": 5155, "z": "Felwood",            "x": 62.5, "y": 24.2, "t": "Teufelswald: Holzschlundfeste-Ruf + Korrumpierte Bären/Wölfe", "cnt": 20, "dr": 0.75, "xp": 18500},
        {"lvl": 55, "k": "quest", "q": 5092, "z": "Western Plaguelands","x": 43.0, "y": 84.5, "t": "Zugwindlager: 4 Geißelkessel-Kette (riesige XP-Kette!)", "cnt": 20, "dr": 0.80, "xp": 24000},
        {"lvl": 57, "k": "dungeon","inst":"brd","z":"Burning Steppes",  "x": 29.4, "y": 38.2, "t": "Schwarzfelstiefen: MC-Attunement + Onyxia-Pre + BiS-Quests", "cnt": 5, "dr": 1.0, "xp": 26000, "fixed": True},
        {"lvl": 59, "k": "quest", "q": 5211, "z": "Eastern Plaguelands","x": 81.6, "y": 59.8, "t": "Kapelle des hoffnungsvollen Lichts + Winterquell -> Level 60!", "cnt": 15, "dr": 0.80, "xp": 24000, "fixed": True},
    ],
    "Horde": [
        {"lvl": 12, "k": "quest", "q": 871,  "z": "The Barrens",        "x": 51.5, "y": 30.3, "t": "Wegekreuz-Schleife: Ebenenschreiter, Zhevra (35% Hufe!) & Stacheleber", "cnt": 16, "dr": 0.45, "xp": 3200},
        {"lvl": 15, "k": "quest", "q": 865,  "z": "The Barrens",        "x": 63.1, "y": 37.2, "t": "Ratschet: Flugpunkt, Raptorenhörner (55% Drop) & Samophlang", "cnt": 14, "dr": 0.55, "xp": 3600},
        {"lvl": 18, "k": "dungeon","inst":"wc","z": "The Barrens",      "x": 46.0, "y": 36.4, "t": "Höhlen des Wehklagens (alle 6 Quests + Abweichender Fisch!)", "cnt": 6, "dr": 1.0, "xp": 8800, "fixed": True},
        {"lvl": 20, "k": "quest", "q": 899,  "z": "The Barrens",        "x": 44.4, "y": 59.1, "t": "Camp Taurajo: Süd-Brachland Stacheleber & Donnerfalken", "cnt": 16, "dr": 0.65, "xp": 4500},
        {"lvl": 22, "k": "quest", "q": 6548, "z": "Ashenvale",          "x": 73.2, "y": 61.6, "t": "Splitterholzposten: Flugpunkt, Hirsche, Nachtelfen & Warsong", "cnt": 15, "dr": 0.70, "xp": 5400},
        {"lvl": 24, "k": "quest", "q": 549,  "z": "Hillsbrad Foothills","x": 62.4, "y": 19.2, "t": "Tarrens Mühle: Schlacht im Hügelland (sehr hohe XP/Std!)", "cnt": 20, "dr": 0.85, "xp": 6900},
        {"lvl": 27, "k": "quest", "q": 4842, "z": "Thousand Needles",   "x": 45.1, "y": 49.1, "t": "Freiwindposten: Zentauren, Wyvern & Grimmtotem", "cnt": 16, "dr": 0.70, "xp": 7400},
        {"lvl": 30, "k": "quest", "q": 1105, "z": "Thousand Needles",   "x": 78.0, "y": 77.0, "t": "Schimmernde Ebene: Alle 6 Rennbahn-Quests in EINER Schleife!", "cnt": 20, "dr": 0.55, "xp": 9800, "fixed": True},
        {"lvl": 32, "k": "quest", "q": 583,  "z": "Stranglethorn Vale", "x": 35.6, "y": 10.5, "t": "Grom'gol + Nesingwary: Tiger, Panther & Raptoren", "cnt": 30, "dr": 1.0, "xp": 11200},
        {"lvl": 35, "k": "quest", "q": 6622, "z": "Arathi Highlands",   "x": 73.4, "y": 36.8, "t": "Hammerfall: Erste Hilfe Triage (225->300!) + Brackenwall Nat Pagle!", "cnt": 15, "dr": 1.0, "xp": 6200, "fixed": True},
        {"lvl": 37, "k": "dungeon","inst":"sm","z": "Tirisfal Glades",  "x": 85.2, "y": 32.5, "t": "Scharlachrotes Kloster (alle 4 Flügel + In das Scharlachrote Kloster)", "cnt": 4, "dr": 1.0, "xp": 14800, "fixed": True},
        {"lvl": 40, "k": "quest", "q": 576,  "z": "Stranglethorn Vale", "x": 27.5, "y": 77.0, "t": "Beutebucht + 60% Reittier kaufen! Blutsegel & Oger", "cnt": 18, "dr": 0.65, "xp": 12000, "fixed": True},
        {"lvl": 43, "k": "quest", "q": 1707, "z": "Tanaris",            "x": 51.5, "y": 28.0, "t": "Gadgetzan: Ruhestein, Muschelette (Kochen 225->300!) & Piraten", "cnt": 20, "dr": 0.65, "xp": 13500},
        {"lvl": 45, "k": "dungeon","inst":"zf","z": "Tanaris",          "x": 38.7, "y": 20.0, "t": "Zul'Farrak-Komplettlauf (alle 6 ZF-Quests inkl. Karotte am Stiel!)", "cnt": 6, "dr": 1.0, "xp": 19500, "fixed": True},
        {"lvl": 47, "k": "quest", "q": 7843, "z": "The Hinterlands",    "x": 77.5, "y": 79.5, "t": "Dorf der Bruchhauer: Jintha'Alor + Hauptmanns-Rune (BiS Trinket!)", "cnt": 20, "dr": 0.70, "xp": 17200},
        {"lvl": 50, "k": "quest", "q": 4493, "z": "Un'Goro Crater",     "x": 43.5, "y": 7.0,  "t": "Marshals Zuflucht: Kristalle, Dinos & Affen (beste 50-54 XP/Std!)", "cnt": 24, "dr": 0.70, "xp": 22000, "fixed": True},
        {"lvl": 53, "k": "quest", "q": 5155, "z": "Felwood",            "x": 34.4, "y": 53.9, "t": "Blutgiftposten: Holzschlundfeste-Ruf + Korrumpierte Mobs", "cnt": 20, "dr": 0.75, "xp": 18500},
        {"lvl": 55, "k": "quest", "q": 5228, "z": "Western Plaguelands","x": 83.2, "y": 68.9, "t": "Das Bollwerk: 4 Geißelkessel-Kette (riesige XP-Kette!)", "cnt": 20, "dr": 0.80, "xp": 24000},
        {"lvl": 57, "k": "dungeon","inst":"brd","z":"Burning Steppes",  "x": 29.4, "y": 38.2, "t": "Schwarzfelstiefen: MC-Attunement + Onyxia-Pre + BiS-Quests", "cnt": 5, "dr": 1.0, "xp": 26000, "fixed": True},
        {"lvl": 59, "k": "quest", "q": 5211, "z": "Eastern Plaguelands","x": 81.6, "y": 59.8, "t": "Kapelle des hoffnungsvollen Lichts + Winterquell -> Level 60!", "cnt": 15, "dr": 0.80, "xp": 24000, "fixed": True},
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
        {"lvl": 20, "k": "quest", "q": 79007, "z": "The Barrens", "x": 46.4, "y": 74.0, "t": "[Schlafsack 1/6] '...und das war erst der Anfang' (Süd-Brachland Lagerruine)", "xp": 1800, "fixed": True},
        {"lvl": 21, "k": "quest", "q": 79008, "z": "Stonetalon Mountains", "x": 50.7, "y": 61.7, "t": "[Schlafsack 2/6] Steinkrallengebirge: Verlassener Wagen -> Erdhaufen untersuchen", "xp": 2100, "fixed": True},
        {"lvl": 22, "k": "quest", "q": 79192, "z": "Loch Modan", "x": 49.5, "y": 12.8, "t": "[Schlafsack 3/6] Loch Modan Damm (Steinwacht-Damm): Geschnitzte Figur & Kiste", "xp": 2300, "fixed": True},
        {"lvl": 23, "k": "quest", "q": 79980, "z": "Hillsbrad Foothills", "x": 87.3, "y": 49.6, "t": "[Schlafsack 4/6] Thoradinwall (Vorgebirge des Hügellands): Kletterpfad hoch -> Schlafsack holen!", "xp": 3200, "fixed": True, "item": 211527},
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
    dc = step.get("dc")
    sk = step.get("sk")
    pre = step.get("pre")
    item_id = step.get("item")

    if step.get("wp_act"):
        act = str(step["wp_act"])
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
        act = "H"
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

    note_parts: List[str] = [f"Stufe {lvl}"]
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
        # For quest steps with drop-chance objectives, emit explicit WoW-Pro C & T lines as companion steps
        if st.get("q") and (st.get("dc") is not None or st.get("kills")):
            c_st = dict(st)
            c_st["wp_act"] = "C"
            c_st["note"] = f"Ziel abschließen (~{int(st.get('kills', 8))} Kills)"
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
    """Compile travel- & drop-chance-optimized 1-60 Leveling, Profession 1-300 & Recipe guides in WoW-Pro format."""
    starts_out: Dict[str, Any] = {}
    for skey, sdef in START_ZONES.items():
        opt_steps = optimize_zone_cluster_tsp(list(sdef["steps"]))
        starts_out[skey] = {
            "name": sdef["name"],
            "faction": sdef["faction"],
            "races": list(sdef["races"]),
            "steps": opt_steps,
            "wowpro": compile_steps_to_wowpro_script(opt_steps, faction_tag=sdef["faction"]),
        }

    main_out: Dict[str, Any] = {}
    main_wowpro: Dict[str, str] = {}
    for faction, steps in MAIN_ROUTES.items():
        opt_main = optimize_zone_cluster_tsp(list(steps))
        main_out[faction] = opt_main
        main_wowpro[faction] = compile_steps_to_wowpro_script(opt_main, faction_tag=faction)

    sec_out: Dict[str, Any] = {}
    for sname, steps in SECONDARY_PROFESSIONS.items():
        sec_out[sname] = _annotate_etas(list(steps))

    prof_out: Dict[str, Any] = {}
    for pname, steps in PRIMARY_PROFESSIONS.items():
        prof_out[pname] = _annotate_etas(list(steps))

    dump_applied = _merge_dump_into_guide_steps(starts_out, main_out, prof_out, sec_out, dump_data)

    # Re-annotate ETAs & WoW-Pro strings if DataDump enriched drop rates or recipes
    if dump_applied > 0:
        for skey, sdef in starts_out.items():
            sdef["steps"] = optimize_zone_cluster_tsp(sdef["steps"])
            sdef["wowpro"] = compile_steps_to_wowpro_script(sdef["steps"], faction_tag=sdef["faction"])
        for faction, steps in main_out.items():
            main_out[faction] = optimize_zone_cluster_tsp(steps)
            main_wowpro[faction] = compile_steps_to_wowpro_script(main_out[faction], faction_tag=faction)
        for sname in sec_out:
            sec_out[sname] = _annotate_etas(sec_out[sname])
        for pname in prof_out:
            prof_out[pname] = _annotate_etas(prof_out[pname])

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
    for ckey, csteps in CLASS_QUESTS.items():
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

    sb_out: Dict[str, Any] = {}
    for faction, steps in SLEEPING_BAG_STEPS.items():
        sb_out[faction] = _annotate_etas(list(steps))

    ah_out: Dict[str, Any] = {}
    for faction, steps in AH_SHORTCUT_STEPS.items():
        ah_out[faction] = _annotate_etas(list(steps))

    attune_out: Dict[str, Any] = {}
    for faction, steps in ATTUNEMENT_STEPS.items():
        attune_out[faction] = _annotate_etas(list(steps))
        gid = f"PlurAttune_{faction}"
        wowpro_modules[gid] = {
            "id": gid,
            "zone": f"Dungeon- & Quest-Attunements ({faction})",
            "author": "Pluribus",
            "startLvl": "29",
            "endLvl": "60",
            "next": "",
            "faction": faction,
            "guide": compile_steps_to_wowpro_script(attune_out[faction], faction_tag=faction),
        }

    # Build combined WoW-Pro modules including Checkpoints, Sleeping Bag, AH & Attunement steps
    for faction in ("Alliance", "Horde"):
        combined_main = list(main_out[faction]) + list(sb_out[faction]) + list(ah_out[faction]) + list(attune_out[faction])
        for cp in CHECKPOINTS:
            if cp["lvl"] >= 12:
                combined_main.append({
                    "lvl": cp["lvl"],
                    "k": "checkpoint",
                    "cp": cp["id"],
                    "z": "Stormwind City" if faction == "Alliance" else "Orgrimmar",
                    "x": 50.0,
                    "y": 50.0,
                    "t": f"=== {cp['name']} ===",
                    "note": cp["desc"],
                })
        combined_main.sort(key=lambda s: (int(s.get("lvl", 1)), 0 if s.get("k") == "checkpoint" else (1 if s.get("k") == "ah" else (2 if s.get("k") == "sleepingbag" else (4 if s.get("k") == "attune" else 3)))))
        gid = f"PlurMain_{faction}"
        if gid in wowpro_modules:
            wowpro_modules[gid]["guide"] = compile_steps_to_wowpro_script(combined_main, faction_tag=faction)

    return {
        "schema_version": "2.2-wowpro",
        "format": "WoWPro",
        "game_version": "wow_forever_1.60.1",
        "generated_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "dump_enriched": dump_applied,
        "checkpoints": CHECKPOINTS,
        "starts": starts_out,
        "main": main_out,
        "sleepingBag": sb_out,
        "ahShortcuts": ah_out,
        "attunements": attune_out,
        "classQuests": CLASS_QUESTS,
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
            f'L._meta = {{ version = "{_lua_escape(str(data.get("schema_version", "2.0-wowpro")))}", '
            f'format = "WoWPro", generatedAt = "{_lua_escape(str(data.get("generated_at", "")))}", '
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
    if "PlurStart_elwynn" not in wp_mods or "|QID|" not in wp_mods["PlurStart_elwynn"]["guide"] or "|M|" not in wp_mods["PlurStart_elwynn"]["guide"]:
        failures.append("WoW-Pro guide module output missing standard |QID| / |M| tags")
    main_ali = wp_mods.get("PlurMain_Alliance", {}).get("guide", "")
    if "|U|211527|" not in main_ali or "|AH|1|" not in main_ali or "|CP|" not in main_ali or "|ATTUNE|1|" not in main_ali:
        failures.append("WoW-Pro main guide missing Sleeping Bag (|U|211527|), AH shortcut (|AH|1|), Checkpoint (|CP|), or Attunement (|ATTUNE|1|) tags")
    for fac in ("Alliance", "Horde"):
        att_steps = (data.get("attunements") or {}).get(fac) or []
        if len(att_steps) < 14:
            failures.append(f"Expected >=14 dungeon/quest/raid attunement steps for {fac}, got {len(att_steps)}")
        if f"PlurAttune_{fac}" not in wp_mods:
            failures.append(f"Missing standalone WoW-Pro attunement module PlurAttune_{fac}")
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

