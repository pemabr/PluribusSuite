#!/usr/bin/env python3
"""
Pluribus GearJudge :: Warcraft Forever (1.60.1) GPU/CPU Gear, Set-Bonus, Talent & Spell Simulator
==================================================================================================
Integrated module for tools/fetch_wowhead_db.py (also runnable standalone).

Features:
- Builds directly on the RTX 3070 PyTorch CUDA / DirectML Beam Search + 2-Slot Pairwise Polish
  architecture, with a zero-dependency pure-Python stdlib fallback when PyTorch is not installed.
- Full Set Bonus Engine:
    * Curated Warcraft Forever / Classic 1-60 sets (Defias, Scarlet, Devilsaur, Dal'Rend,
      Bloodvine, Black Dragonscale, Tier 0/1/2/3, ZG, AQ20, PvP)
    * Automatic dynamic tooltip parsing of "Set: ..." and "(N) Set: ..." lines from Forever_Cache.json
    * Set Bonuses are evaluated live during BOTH Beam Search and 2-Slot Pairwise Polish!
- Full Level-Aware Simulation:
    * Enforces item req_level <= level, armor unlocks at Lvl 40, Dual Wield unlocks (Lvl 10/20)
    * Scales talent bonuses strictly to available talent points at level: max(0, level - 9)
    * Generates level-by-level Talent Build Order (for in-game PlayerTalentFrame overlay)
    * Generates level-aware Spell Rotation & Class Trainer Buy Recommendations
- Emits chunk-safe Lua 5.1 PluribusDB/Data/GearSimRankings.lua containing:
    * Per-slot pre-simulated ranking lists (score, enchant, reqLevel, setId, Quest/Dungeon source + coords)
    * Set bonus definitions (for live in-game set-delta calculation & upgrade/downgrade arrows)
    * Class+Role Talent Orders & Level-Aware Spell/Rotation guides
"""

from __future__ import annotations

import datetime
import itertools
import json
import math
import os
import re
import time
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Set, Tuple

try:
    import torch  # type: ignore
    HAS_TORCH = True
except ImportError:
    torch = None  # type: ignore
    HAS_TORCH = False

FOREVER_CACHE_URL = (
    "https://raw.githubusercontent.com/Napalmsteak/WoW-Classic-Item-Caches/main/"
    + urllib.parse.quote("Forever Cache.json")
)

CLASS_MASKS: Dict[str, int] = {
    "Warrior": 1, "Paladin": 2, "Hunter": 4, "Rogue": 8,
    "Priest": 16, "Shaman": 64, "Mage": 128, "Warlock": 256, "Druid": 1024,
}

CLASS_TO_TOKEN: Dict[str, str] = {
    "Warrior": "WARRIOR", "Paladin": "PALADIN", "Hunter": "HUNTER", "Rogue": "ROGUE",
    "Priest": "PRIEST", "Shaman": "SHAMAN", "Mage": "MAGE", "Warlock": "WARLOCK", "Druid": "DRUID",
}

RACES_BY_CLASS: Dict[str, List[str]] = {
    "Warrior": ["Human", "Dwarf", "Night Elf", "Gnome", "Orc", "Undead", "Tauren", "Troll"],
    "Paladin": ["Human", "Dwarf"],
    "Hunter":  ["Dwarf", "Night Elf", "Orc", "Tauren", "Troll"],
    "Rogue":   ["Human", "Dwarf", "Night Elf", "Gnome", "Orc", "Undead", "Troll"],
    "Priest":  ["Human", "Dwarf", "Night Elf", "Undead", "Troll"],
    "Shaman":  ["Orc", "Tauren", "Troll"],
    "Mage":    ["Human", "Gnome", "Undead", "Troll"],
    "Warlock": ["Human", "Gnome", "Orc", "Undead"],
    "Druid":   ["Night Elf", "Tauren"],
}

ROLES_BY_CLASS: Dict[str, List[str]] = {
    "Warrior": ["melee_dps", "tank"],
    "Paladin": ["healer", "melee_dps", "tank"],
    "Hunter":  ["ranged_dps"],
    "Rogue":   ["melee_dps"],
    "Priest":  ["healer", "caster_dps"],
    "Shaman":  ["healer", "melee_dps", "caster_dps"],
    "Mage":    ["caster_dps"],
    "Warlock": ["caster_dps"],
    "Druid":   ["melee_dps", "tank", "caster_dps", "healer"],
}

RELIC_SUBCLASS_BY_CLASS: Dict[str, int] = {"Paladin": 7, "Druid": 8, "Shaman": 9}

WEAPON_PROFICIENCIES: Dict[str, List[int]] = {
    "Druid":   [4, 5, 10, 13, 15],
    "Warrior": [0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 13, 14, 15, 18],
    "Paladin": [0, 1, 4, 5, 6, 7, 8, 14],
    "Rogue":   [0, 2, 3, 4, 7, 13, 15, 18],
    "Hunter":  [0, 1, 2, 3, 6, 7, 8, 10, 13, 15, 18],
    "Priest":  [4, 15, 19],
    "Mage":    [7, 10, 15, 19],
    "Warlock": [7, 10, 15, 19],
    "Shaman":  [0, 1, 4, 5, 10, 13, 14, 15],
}

STAT_KEYS: List[str] = [
    "str", "agi", "sta", "int", "spi",
    "ap", "feral_ap", "crit", "hit", "haste",
    "sp", "heal", "wpn_dps", "oh_dps",
    "armor", "defense", "expertise", "mp5",
    "avoidance", "special_dps_bonus",
]
NUM_STATS = len(STAT_KEYS)
STAT_INDEX: Dict[str, int] = {k: i for i, k in enumerate(STAT_KEYS)}

CLASS_SCHOOL_WEIGHTS: Dict[Tuple[str, str], Dict[str, float]] = {
    ("Mage", "caster_dps"):    {"frost": 0.90, "fire": 0.90, "arcane": 0.35},
    ("Warlock", "caster_dps"): {"shadow": 0.95, "fire": 0.45},
    ("Priest", "caster_dps"):  {"shadow": 0.95, "holy": 0.20},
    ("Priest", "healer"):      {"holy": 0.25},
    ("Shaman", "caster_dps"):  {"nature": 0.90, "fire": 0.35, "frost": 0.25},
    ("Shaman", "melee_dps"):   {"nature": 0.30, "fire": 0.20},
    ("Druid", "caster_dps"):   {"nature": 0.65, "arcane": 0.65},
    ("Paladin", "melee_dps"):  {"holy": 0.45},
    ("Paladin", "tank"):       {"holy": 0.60},
    ("Paladin", "healer"):     {"holy": 0.20},
}

SLOT_NAME_TO_ID: Dict[str, int] = {
    "Head": 1, "Neck": 2, "Shoulder": 3, "Back": 16, "Chest": 5, "Wrist": 9,
    "Hands": 10, "Waist": 6, "Legs": 7, "Feet": 8, "Finger": 11, "Trinket": 12,
    "One-Hand": 13, "Main Hand": 21, "Off Hand": 22, "Held In Off-hand": 23,
    "Two-Hand": 17, "Ranged": 15, "Relic": 28, "Thrown": 25, "Shield": 14,
}

SINGLE_SLOT_MAP: Dict[int, str] = {
    1: "HeadSlot", 2: "NeckSlot", 3: "ShoulderSlot", 16: "BackSlot",
    5: "ChestSlot", 9: "WristSlot", 10: "HandsSlot", 6: "WaistSlot",
    7: "LegsSlot", 8: "FeetSlot",
}

ALL_EXPORT_SLOTS: List[str] = [
    "HeadSlot", "NeckSlot", "ShoulderSlot", "BackSlot", "ChestSlot",
    "WristSlot", "HandsSlot", "WaistSlot", "LegsSlot", "FeetSlot",
    "Finger0Slot", "Finger1Slot", "Trinket0Slot", "Trinket1Slot",
    "MainHandSlot", "SecondaryHandSlot", "RangedSlot",
]

# ==============================================================================
# ENCHANTS & SPECIAL EFFECTS (Warcraft Forever 1.60.1)
# ==============================================================================

ENCHANTS_BY_SLOT: Dict[str, List[Dict[str, Any]]] = {
    "HeadSlot": [
        {"id": 2543, "name": "Arcanum der Schnelligkeit (+1% Tempo)", "req_lvl": 50, "stats": {"haste": 1.0}},
        {"id": 1506, "name": "Arcanum der Gier (+8 Stk)", "req_lvl": 45, "stats": {"str": 8.0}},
        {"id": 1508, "name": "Arcanum der Gier (+8 Bew)", "req_lvl": 45, "stats": {"agi": 8.0}},
        {"id": 2583, "name": "Präsenz der Macht (+10 Aus/+10 Vert/+15 Schildblock)", "req_lvl": 55, "classes": ["Warrior"], "stats": {"sta": 10.0, "defense": 10.0}},
        {"id": 2588, "name": "Präsenz des Sehens (+18 ZM/+1% Hit)", "req_lvl": 55, "classes": ["Mage"], "stats": {"sp": 18.0, "hit": 1.0}},
        {"id": 2590, "name": "Prophetische Aura (+24 Heil/+10 Aus)", "req_lvl": 55, "classes": ["Priest"], "stats": {"heal": 24.0, "sta": 10.0}},
        {"id": 2586, "name": "Ruf des Falken (+24 FK/+10 Aus/+1% Hit)", "req_lvl": 55, "classes": ["Hunter"], "stats": {"ap": 24.0, "sta": 10.0, "hit": 1.0}},
        {"id": 2585, "name": "Todesumarmung (+28 AP/+1% Ausw)", "req_lvl": 55, "classes": ["Rogue"], "stats": {"ap": 28.0, "avoidance": 1.0}},
        {"id": 2589, "name": "Hoodoo-Verhexung (+18 ZM/+10 Aus)", "req_lvl": 55, "classes": ["Warlock"], "stats": {"sp": 18.0, "sta": 10.0}},
        {"id": 2587, "name": "Woduo-Verzauberung (+15 ZM/+1% Krit)", "req_lvl": 55, "classes": ["Shaman"], "stats": {"sp": 15.0, "heal": 15.0, "crit": 1.0}},
        {"id": 2584, "name": "Synkretistisches Siegel (+10 Aus/+7 Vert/+24 Heil)", "req_lvl": 55, "classes": ["Paladin"], "stats": {"sta": 10.0, "defense": 7.0, "heal": 24.0}},
        {"id": 2591, "name": "Götze des Animisten (+10 Aus/+10 Int/+24 Heil)", "req_lvl": 55, "classes": ["Druid"], "stats": {"sta": 10.0, "int": 10.0, "heal": 24.0}},
    ],
    "ShoulderSlot": [
        {"id": 2717, "name": "Macht der Geißel (+26 AP/+1% Krit)", "req_lvl": 60, "stats": {"ap": 26.0, "crit": 1.0}},
        {"id": 2721, "name": "Kraft der Geißel (+15 ZM/+1% Krit)", "req_lvl": 60, "stats": {"sp": 15.0, "crit": 1.0}},
        {"id": 2715, "name": "Widerstand der Geißel (+31 Heil)", "req_lvl": 60, "stats": {"heal": 31.0}},
        {"id": 2716, "name": "Seelenstärke der Geißel (+16 Aus/+100 Rüst)", "req_lvl": 60, "stats": {"sta": 16.0, "armor": 100.0}},
        {"id": 2606, "name": "Siegel der Macht (+30 AP)", "req_lvl": 55, "stats": {"ap": 30.0}},
        {"id": 2605, "name": "Siegel des Mojos (+18 ZM)", "req_lvl": 55, "stats": {"sp": 18.0}},
        {"id": 2604, "name": "Siegel der Ruhe (+33 Heil)", "req_lvl": 55, "stats": {"heal": 33.0}},
    ],
    "BackSlot": [
        {"id": 849,  "name": "Geringe Beweglichkeit (+3 Bew)", "req_lvl": 20, "stats": {"agi": 3.0}},
        {"id": 1889, "name": "Überragende Verteidigung (+70 Rüst)", "req_lvl": 45, "stats": {"armor": 70.0}},
    ],
    "ChestSlot": [
        {"id": 1891, "name": "Große Werte (+4 Alle Werte)", "req_lvl": 45, "stats": {"str": 4.0, "agi": 4.0, "sta": 4.0, "int": 4.0, "spi": 4.0}},
        {"id": 1892, "name": "Erhebliche Gesundheit (+100 HP)", "req_lvl": 35, "stats": {"sta": 10.0}},
        {"id": 928,  "name": "Werte (+3 Alle Werte)", "req_lvl": 25, "stats": {"str": 3.0, "agi": 3.0, "sta": 3.0, "int": 3.0, "spi": 3.0}},
    ],
    "WristSlot": [
        {"id": 1885, "name": "Überragende Stärke (+9 Stk)", "req_lvl": 45, "stats": {"str": 9.0}},
        {"id": 1886, "name": "Überragende Ausdauer (+9 Aus)", "req_lvl": 45, "stats": {"sta": 9.0}},
        {"id": 2566, "name": "Heilkraft (+24 Heil)", "req_lvl": 50, "stats": {"heal": 24.0}},
        {"id": 1883, "name": "Große Intelligenz (+7 Int)", "req_lvl": 40, "stats": {"int": 7.0}},
        {"id": 927,  "name": "Stärke (+5 Stk)", "req_lvl": 20, "stats": {"str": 5.0}},
    ],
    "HandsSlot": [
        {"id": 2564, "name": "Überragende Beweglichkeit (+15 Bew)", "req_lvl": 50, "stats": {"agi": 15.0}},
        {"id": 927,  "name": "Große Stärke (+7 Stk)", "req_lvl": 35, "stats": {"str": 7.0}},
        {"id": 931,  "name": "Schwaches Tempo (+1% Tempo)", "req_lvl": 20, "stats": {"haste": 1.0}},
        {"id": 2617, "name": "Zaubermacht (+20 ZM)", "req_lvl": 55, "stats": {"sp": 20.0}},
        {"id": 2616, "name": "Heilkraft (+30 Heil)", "req_lvl": 55, "stats": {"heal": 30.0}},
    ],
    "LegsSlot": [
        {"id": 2543, "name": "Arcanum der Schnelligkeit (+1% Tempo)", "req_lvl": 50, "stats": {"haste": 1.0}},
        {"id": 1506, "name": "Arcanum der Gier (+8 Stk)", "req_lvl": 45, "stats": {"str": 8.0}},
        {"id": 1508, "name": "Arcanum der Gier (+8 Bew)", "req_lvl": 45, "stats": {"agi": 8.0}},
        {"id": 2583, "name": "Präsenz der Macht (+10 Aus/+10 Vert)", "req_lvl": 55, "classes": ["Warrior"], "stats": {"sta": 10.0, "defense": 10.0}},
        {"id": 2588, "name": "Präsenz des Sehens (+18 ZM/+1% Hit)", "req_lvl": 55, "classes": ["Mage"], "stats": {"sp": 18.0, "hit": 1.0}},
        {"id": 2590, "name": "Prophetische Aura (+24 Heil/+10 Aus)", "req_lvl": 55, "classes": ["Priest"], "stats": {"heal": 24.0, "sta": 10.0}},
        {"id": 2586, "name": "Ruf des Falken (+24 FK/+10 Aus/+1% Hit)", "req_lvl": 55, "classes": ["Hunter"], "stats": {"ap": 24.0, "sta": 10.0, "hit": 1.0}},
        {"id": 2585, "name": "Todesumarmung (+28 AP/+1% Ausw)", "req_lvl": 55, "classes": ["Rogue"], "stats": {"ap": 28.0, "avoidance": 1.0}},
        {"id": 2589, "name": "Hoodoo-Verhexung (+18 ZM/+10 Aus)", "req_lvl": 55, "classes": ["Warlock"], "stats": {"sp": 18.0, "sta": 10.0}},
        {"id": 2587, "name": "Woduo-Verzauberung (+15 ZM/+1% Krit)", "req_lvl": 55, "classes": ["Shaman"], "stats": {"sp": 15.0, "heal": 15.0, "crit": 1.0}},
        {"id": 2584, "name": "Synkretistisches Siegel (+10 Aus/+7 Vert/+24 Heil)", "req_lvl": 55, "classes": ["Paladin"], "stats": {"sta": 10.0, "defense": 7.0, "heal": 24.0}},
        {"id": 2591, "name": "Götze des Animisten (+10 Aus/+10 Int/+24 Heil)", "req_lvl": 55, "classes": ["Druid"], "stats": {"sta": 10.0, "int": 10.0, "heal": 24.0}},
    ],
    "FeetSlot": [
        {"id": 1887, "name": "Große Beweglichkeit (+7 Bew)", "req_lvl": 35, "stats": {"agi": 7.0}},
        {"id": 929,  "name": "Große Ausdauer (+7 Aus)", "req_lvl": 35, "stats": {"sta": 7.0}},
        {"id": 911,  "name": "Schwaches Tempo (Lauftempo)", "req_lvl": 1, "stats": {"agi": 1.0}},
    ],
    "Weapon1H": [
        {"id": 1900, "name": "Kreuzfahrer (~35 Avg Stk)", "req_lvl": 45, "stats": {"str": 35.0}},
        {"id": 2564, "name": "Beweglichkeit (+15 Bew)", "req_lvl": 45, "stats": {"agi": 15.0}},
        {"id": 2504, "name": "Zauberkraft (+30 ZM)", "req_lvl": 50, "stats": {"sp": 30.0}},
        {"id": 2505, "name": "Heilkraft (+55 Heil)", "req_lvl": 50, "stats": {"heal": 55.0}},
        {"id": 803,  "name": "Feurige Waffe (+4 Nahkampf-DPS)", "req_lvl": 1, "stats": {"wpn_dps": 4.0}},
    ],
    "Weapon2H": [
        {"id": 2646, "name": "Beweglichkeit (+25 Bew)", "req_lvl": 45, "stats": {"agi": 25.0}},
        {"id": 1900, "name": "Kreuzfahrer (~35 Avg Stk)", "req_lvl": 45, "stats": {"str": 35.0}},
        {"id": 2504, "name": "Zauberkraft (+30 ZM)", "req_lvl": 50, "stats": {"sp": 30.0}},
        {"id": 2505, "name": "Heilkraft (+55 Heil)", "req_lvl": 50, "stats": {"heal": 55.0}},
        {"id": 803,  "name": "Feurige Waffe (+4 Nahkampf-DPS)", "req_lvl": 1, "stats": {"wpn_dps": 4.0}},
    ],
    "WeaponFeral": [
        {"id": 2523, "name": "Eisengegengewicht (+3% Tempo)", "req_lvl": 25, "stats": {"haste": 3.0}},
        {"id": 2646, "name": "Beweglichkeit (+25 Bew)", "req_lvl": 45, "stats": {"agi": 25.0}},
    ],
    "Shield": [
        {"id": 929,  "name": "Große Ausdauer (+7 Aus)", "req_lvl": 30, "stats": {"sta": 7.0}},
        {"id": 1890, "name": "Überragende Willenskraft (+9 Will)", "req_lvl": 40, "stats": {"spi": 9.0}},
    ],
    "RangedWeapon": [
        {"id": 2523, "name": "Biznicks Zielfernrohr (+3% Hit)", "req_lvl": 50, "stats": {"hit": 3.0}},
        {"id": 664,  "name": "Heckenschützenzielfernrohr (+7 Schdn)", "req_lvl": 35, "stats": {"wpn_dps": 2.5}},
    ],
}

# Only non-numeric proc effects that tooltip stat parsing cannot derive directly
SPECIAL_EFFECTS: Dict[int, Dict[str, float]] = {
    9449:  {"haste": 25.0, "special_dps_bonus": 45.0},   # Manual Crowd Pummeler (3-charge 50% haste)
    11815: {"special_dps_bonus": 18.0},                  # Hand of Justice (2% extra swing proc)
    11684: {"special_dps_bonus": 30.0},                  # Ironfoe (extra swings proc)
    19019: {"special_dps_bonus": 42.0},                  # Thunderfury (proc + threat)
    22397: {"ap": 30.0},                                 # Idol of Brutality
}

# Unobtainable GM / Developer Testing / Removed placeholder items present in Classic item caches
UNOBTAINABLE_GM_IDS: Set[int] = {
    17, 192, 2586, 11508, 12064, 12947, 17142, 18582, 18583, 18584, 18968, 18970, 18982,
}

# ==============================================================================
# CLASSIC / WARCRAFT FOREVER SET BONUS CATALOG (evaluated live in Beam + Polish!)
# ==============================================================================
# Each set: id -> {name, items: [item_ids], bonuses: [(threshold, {stat: val}, label_de), ...]}

SIM_CLASSIC_SETS: Dict[str, Dict[str, Any]] = {
    "defias": {
        "name": "Schwärzliche Defiasrüstung",
        "items": [10399, 10400, 10401, 10402, 10403],
        "bonuses": [
            (2, {"armor": 25.0}, "(2) +25 Rüstung"),
            (3, {"agi": 4.0}, "(3) +4 Beweglichkeit"),
            (4, {"hit": 1.0}, "(4) +1% Trefferchance"),
            (5, {"ap": 10.0}, "(5) +10 Angriffskraft"),
        ],
    },
    "scarlet": {
        "name": "Kette des Scharlachroten Kreuzzugs",
        "items": [10328, 10329, 10330, 10331, 10332, 10333],
        "bonuses": [
            (2, {"armor": 10.0}, "(2) +10 Rüstung"),
            (3, {"defense": 2.0}, "(3) +2 Verteidigung"),
            (4, {"sta": 6.0}, "(4) +6 Ausdauer"),
            (5, {"hit": 1.0}, "(5) +1% Trefferchance"),
            (6, {"ap": 25.0}, "(6) +25 Angriffskraft"),
        ],
    },
    "devilsaur": {
        "name": "Teufelssaurier-Rüstung",
        "items": [15062, 15063],
        "bonuses": [
            (2, {"hit": 2.0}, "(2) +2% Trefferchance"),
        ],
    },
    "dalrend": {
        "name": "Dal'Rends Waffen",
        "items": [12940, 12939],
        "bonuses": [
            (2, {"ap": 50.0}, "(2) +50 Angriffskraft"),
        ],
    },
    "bloodvine": {
        "name": "Blutrebengewand",
        "items": [19682, 19683, 19684],
        "bonuses": [
            (3, {"crit": 2.0}, "(3) +2% Zauberkrit"),
        ],
    },
    "black_dragonscale": {
        "name": "Schwarze Drachenschuppenrüstung",
        "items": [15050, 15051, 15052, 16984],
        "bonuses": [
            (2, {"hit": 1.0}, "(2) +1% Trefferchance"),
            (3, {"crit": 2.0}, "(3) +2% Kritische Trefferchance"),
            (4, {"ap": 40.0}, "(4) +40 Angriffskraft"),
        ],
    },
    "valor_t0": {
        "name": "Schlachtrüstung der Ehre (T0)",
        "items": [16731, 16733, 16730, 16735, 16737, 16736, 16732, 16734],
        "bonuses": [
            (2, {"armor": 200.0}, "(2) +200 Rüstung"),
            (4, {"ap": 40.0}, "(4) +40 Angriffskraft"),
            (6, {"sta": 15.0, "defense": 5.0}, "(6) +15 Ausdauer & Block"),
        ],
    },
    "shadowcraft_t0": {
        "name": "Schattenkunst-Rüstung (T0)",
        "items": [16707, 16708, 16721, 16710, 16712, 16713, 16709, 16711],
        "bonuses": [
            (2, {"armor": 200.0}, "(2) +200 Rüstung"),
            (4, {"ap": 40.0}, "(4) +40 Angriffskraft"),
            (6, {"special_dps_bonus": 20.0}, "(6) Energie-Proc (+20 DPS)"),
        ],
    },
    "magister_t0": {
        "name": "Ornat des Magisters (T0)",
        "items": [16686, 16689, 16688, 16683, 16684, 16685, 16687, 16682],
        "bonuses": [
            (2, {"armor": 200.0}, "(2) +200 Rüstung"),
            (4, {"sp": 23.0}, "(4) +23 Zaubermacht"),
        ],
    },
    "might_t1": {
        "name": "Schlachtrüstung der Macht (T1)",
        "items": [16866, 16868, 16865, 16861, 16863, 16864, 16867, 16862],
        "bonuses": [
            (3, {"defense": 8.0, "armor": 150.0}, "(3) Schildblock + Vert"),
            (5, {"sta": 15.0, "hit": 1.0}, "(5) Bedrohung & Ausdauer"),
            (8, {"ap": 35.0, "sta": 20.0}, "(8) +35 AP / +20 Aus"),
        ],
    },
    "nightslayer_t1": {
        "name": "Rüstung des Nachtmeuchlers (T1)",
        "items": [16821, 16823, 16820, 16825, 16826, 16827, 16822, 16824],
        "bonuses": [
            (3, {"special_dps_bonus": 12.0}, "(3) Verschwinden-CD"),
            (5, {"special_dps_bonus": 22.0}, "(5) +10 Max Energie"),
            (8, {"crit": 2.0, "ap": 30.0}, "(8) +2% Krit / +30 AP"),
        ],
    },
    "arcanist_t1": {
        "name": "Ornat des Arkanisten (T1)",
        "items": [16795, 16797, 16798, 16799, 16801, 16802, 16796, 16800],
        "bonuses": [
            (3, {"sp": 18.0}, "(3) +18 Zaubermacht"),
            (5, {"hit": 1.0, "sp": 12.0}, "(5) -10 Widerstand / +1% Hit"),
            (8, {"sp": 20.0, "int": 10.0}, "(8) -15% Bedrohung / +20 ZM"),
        ],
    },
    "prophecy_t1": {
        "name": "Gewänder der Prophezeiung (T1)",
        "items": [16813, 16816, 16815, 16819, 16812, 16817, 16814, 16811],
        "bonuses": [
            (3, {"heal": 25.0}, "(3) -0.1s Blitzheilung"),
            (5, {"crit": 2.0, "heal": 20.0}, "(5) +2% Heilkrit"),
            (8, {"heal": 40.0, "spi": 15.0}, "(8) Gebet der Heilung +25% Krit"),
        ],
    },
    "giantstalker_t1": {
        "name": "Rüstung des Riesenjägers (T1)",
        "items": [16846, 16848, 16845, 16850, 16852, 16851, 16847, 16849],
        "bonuses": [
            (3, {"ap": 20.0}, "(3) Tierheilung +20 AP"),
            (5, {"sta": 15.0, "agi": 10.0}, "(5) Begleiter-Ausdauer"),
            (8, {"special_dps_bonus": 32.0}, "(8) +15% Mehrfachschuss-Schaden"),
        ],
    },
    "cenarion_t1": {
        "name": "Gewänder des Cenarius (T1)",
        "items": [16834, 16836, 16833, 16830, 16831, 16828, 16835, 16829],
        "bonuses": [
            (3, {"heal": 22.0, "sp": 15.0}, "(3) Dornen / +22 Heil"),
            (5, {"crit": 2.0}, "(5) +2% Zauberkrit"),
            (8, {"heal": 35.0, "spi": 15.0}, "(8) -50% Hurrikan / +35 Heil"),
        ],
    },
    "lawbringer_t1": {
        "name": "Rüstung der Gerechtigkeit (T1)",
        "items": [16854, 16856, 16853, 16857, 16860, 16858, 16855, 16859],
        "bonuses": [
            (3, {"heal": 25.0}, "(3) Richturteil des Lichts +Heil"),
            (5, {"crit": 1.0, "sp": 18.0}, "(5) +1% Krit / +18 ZM"),
            (8, {"heal": 38.0, "int": 12.0}, "(8) +38 Heilung / +12 Int"),
        ],
    },
    "earthfury_t1": {
        "name": "Die Wut der Erde (T1)",
        "items": [16842, 16844, 16841, 16840, 16839, 16838, 16843, 16837],
        "bonuses": [
            (3, {"heal": 24.0}, "(3) Totem-Reichweite / +24 Heil"),
            (5, {"int": 15.0, "spi": 15.0}, "(5) Mana-Rückerstattung"),
            (8, {"heal": 42.0}, "(8) Kettenheilung +Heil"),
        ],
    },
    "felheart_t1": {
        "name": "Teufelsherzroben (T1)",
        "items": [16808, 16807, 16809, 16804, 16805, 16806, 16810, 16803],
        "bonuses": [
            (3, {"sp": 18.0}, "(3) Blutsauger +15% / +18 ZM"),
            (5, {"sta": 20.0, "sp": 12.0}, "(5) Begleiter +Ausdauer"),
            (8, {"sp": 28.0, "crit": 1.0}, "(8) Schattenblitz -15% Mana"),
        ],
    },
    "wrath_t2": {
        "name": "Schlachtrüstung des Zorns (T2)",
        "items": [16963, 16961, 16966, 16959, 16964, 16960, 16962, 16965],
        "bonuses": [
            (3, {"ap": 30.0}, "(3) Schlachtruf +30 AP"),
            (5, {"defense": 10.0, "sta": 20.0}, "(5) Wutkosten-Reduktion & Def"),
            (8, {"sta": 25.0, "armor": 250.0}, "(8) Schildblock-Auslöser"),
        ],
    },
    "bloodfang_t2": {
        "name": "Blutfangrüstung (T2)",
        "items": [16908, 16832, 16905, 16911, 16907, 16910, 16909, 16906],
        "bonuses": [
            (3, {"special_dps_bonus": 15.0}, "(3) +5% Giftchance"),
            (5, {"special_dps_bonus": 18.0}, "(5) Finte / Bedrohung"),
            (8, {"special_dps_bonus": 38.0}, "(8) Blutfang-Proc (+38 DPS)"),
        ],
    },
    "netherwind_t2": {
        "name": "Ornat des Netherwinds (T2)",
        "items": [16914, 16917, 16916, 16918, 16913, 16818, 16915, 16912],
        "bonuses": [
            (3, {"sp": 22.0}, "(3) -Bedrohung / +22 ZM"),
            (5, {"sp": 18.0, "crit": 1.0}, "(5) +Radius / +1% Krit"),
            (8, {"special_dps_bonus": 42.0}, "(8) Sofortzauber-Proc (+42 DPS)"),
        ],
    },
}

ITEM_TO_CURATED_SET: Dict[int, str] = {}
for _sid, _sdef in SIM_CLASSIC_SETS.items():
    for _iid in _sdef["items"]:
        ITEM_TO_CURATED_SET[_iid] = _sid

# ==============================================================================
# CURATED ITEM SOURCES (Quests / Dungeons / Raids / Craft + Map Coords)
# ==============================================================================
# Used both for curated offline baseline AND to enrich Forever_Cache.json items with direct routes!

ITEM_SOURCES: Dict[int, Dict[str, Any]] = {
    # Level 15-25 (Deadmines, Wailing Caverns, SFK, Quests)
    10399: {"k": "dungeon", "inst": "dm", "z": "Westfall", "x": 42.5, "y": 71.7, "l": "Todesminen: Edwin van Cleef"},
    10400: {"k": "dungeon", "inst": "dm", "z": "Westfall", "x": 42.5, "y": 71.7, "l": "Todesminen: Defias-Piraten"},
    10401: {"k": "dungeon", "inst": "dm", "z": "Westfall", "x": 42.5, "y": 71.7, "l": "Todesminen: Defias-Aufseher"},
    10402: {"k": "dungeon", "inst": "dm", "z": "Westfall", "x": 42.5, "y": 71.7, "l": "Todesminen: Defias-Minenarbeiter"},
    10403: {"k": "dungeon", "inst": "dm", "z": "Westfall", "x": 42.5, "y": 71.7, "l": "Todesminen: Vorarbeiter"},
    5193:  {"k": "dungeon", "inst": "dm", "z": "Westfall", "x": 42.5, "y": 71.7, "l": "Todesminen: Edwin van Cleef"},
    5200:  {"k": "dungeon", "inst": "dm", "z": "Westfall", "x": 42.5, "y": 71.7, "l": "Todesminen: Kapitän Grünhaut"},
    5195:  {"k": "dungeon", "inst": "dm", "z": "Westfall", "x": 42.5, "y": 71.7, "l": "Todesminen: Mr. Smite"},
    7230:  {"k": "dungeon", "inst": "dm", "z": "Westfall", "x": 42.5, "y": 71.7, "l": "Todesminen: Mr. Smite"},
    2041:  {"k": "quest",   "q": 166, "inst": "dm", "z": "Westfall", "x": 56.3, "y": 47.5, "l": "Quest: Die Bruderschaft der Defias"},
    2042:  {"k": "quest",   "q": 166, "inst": "dm", "z": "Westfall", "x": 56.3, "y": 47.5, "l": "Quest: Die Bruderschaft der Defias"},
    6505:  {"k": "quest",   "q": 914, "inst": "wc", "z": "The Barrens", "x": 46.0, "y": 36.4, "l": "Quest: Anführer des Giftzahns (HdW)"},
    6504:  {"k": "quest",   "q": 914, "inst": "wc", "z": "The Barrens", "x": 46.0, "y": 36.4, "l": "Quest: Anführer des Giftzahns (HdW)"},
    6473:  {"k": "dungeon", "inst": "wc", "z": "The Barrens", "x": 46.0, "y": 36.4, "l": "Höhlen des Wehklagens: Lord Cobrahn"},
    6324:  {"k": "dungeon", "inst": "sfk", "z": "Silverpine Forest", "x": 44.8, "y": 67.8, "l": "Burg Schattenfang: Erzmagier Arugal"},
    6220:  {"k": "dungeon", "inst": "sfk", "z": "Silverpine Forest", "x": 44.8, "y": 67.8, "l": "Burg Schattenfang: Kommandant Frühlingtal"},
    # Level 30-45 (Scarlet Monastery, Gnomeregan, RFD, Uldaman, ZF, Class Quests)
    6975:  {"k": "quest",   "q": 1791, "z": "The Barrens", "x": 68.6, "y": 49.2, "l": "Krieger-Quest: Wirbelwindaxt (Lvl 30)"},
    10328: {"k": "dungeon", "inst": "sm", "z": "Tirisfal Glades", "x": 85.2, "y": 32.5, "l": "Scharlachrotes Kloster: Herodes"},
    10329: {"k": "dungeon", "inst": "sm", "z": "Tirisfal Glades", "x": 85.2, "y": 32.5, "l": "Scharlachrotes Kloster: Waffenkammer"},
    10330: {"k": "dungeon", "inst": "sm", "z": "Tirisfal Glades", "x": 85.2, "y": 32.5, "l": "Scharlachrotes Kloster: Kathedrale"},
    10331: {"k": "dungeon", "inst": "sm", "z": "Tirisfal Glades", "x": 85.2, "y": 32.5, "l": "Scharlachrotes Kloster: Herodes"},
    10332: {"k": "dungeon", "inst": "sm", "z": "Tirisfal Glades", "x": 85.2, "y": 32.5, "l": "Scharlachrotes Kloster: Waffenkammer"},
    10333: {"k": "dungeon", "inst": "sm", "z": "Tirisfal Glades", "x": 85.2, "y": 32.5, "l": "Scharlachrotes Kloster: Bibliothek"},
    7717:  {"k": "dungeon", "inst": "sm", "z": "Tirisfal Glades", "x": 85.2, "y": 32.5, "l": "Scharlachrotes Kloster: Herodes"},
    7719:  {"k": "dungeon", "inst": "sm", "z": "Tirisfal Glades", "x": 85.2, "y": 32.5, "l": "Scharlachrotes Kloster: Herodes"},
    7720:  {"k": "dungeon", "inst": "sm", "z": "Tirisfal Glades", "x": 85.2, "y": 32.5, "l": "Scharlachrotes Kloster: Hochinquisitorin Weißsträhne"},
    7721:  {"k": "dungeon", "inst": "sm", "z": "Tirisfal Glades", "x": 85.2, "y": 32.5, "l": "Scharlachrotes Kloster: Kommandant Mograine"},
    6802:  {"k": "quest",   "q": 1053, "inst": "sm", "z": "Desolace", "x": 64.6, "y": 10.5, "l": "Quest: Im Namen des Lichts (Kloster)"},
    6830:  {"k": "quest",   "q": 1053, "inst": "sm", "z": "Desolace", "x": 64.6, "y": 10.5, "l": "Quest: Im Namen des Lichts (Kloster)"},
    9449:  {"k": "dungeon", "inst": "gnom", "z": "Dun Morogh", "x": 24.0, "y": 39.8, "l": "Gnomeregan: Meuteverprügler 9-60"},
    9624:  {"k": "quest",   "q": 2951, "inst": "gnom", "z": "Ironforge", "x": 68.5, "y": 46.5, "l": "Quest: Der große Verrat (Gnomeregan)"},
    10775: {"k": "dungeon", "inst": "rfd", "z": "The Barrens", "x": 49.0, "y": 93.8, "l": "Hügel der Klingenhauer: Amnennar"},
    10750: {"k": "dungeon", "inst": "rfd", "z": "The Barrens", "x": 49.0, "y": 93.8, "l": "Hügel der Klingenhauer: Mordresh"},
    9418:  {"k": "dungeon", "inst": "ulda", "z": "Badlands", "x": 42.8, "y": 13.4, "l": "Uldaman: Archaedas"},
    9379:  {"k": "dungeon", "inst": "zf", "z": "Tanaris", "x": 38.7, "y": 20.0, "l": "Zul'Farrak: Antu'sul"},
    9479:  {"k": "dungeon", "inst": "zf", "z": "Tanaris", "x": 38.7, "y": 20.0, "l": "Zul'Farrak: Häuptling Ukorz"},
    11122: {"k": "quest",   "q": 2846, "inst": "zf", "z": "The Hinterlands", "x": 32.0, "y": 46.5, "l": "Quest: Tiara der Tiefen (ZF)"},
    # Level 48-60 Pre-BiS (Maraudon, ST, BRD, LBRS/UBRS, Strat, Scholo, Craft, Quests)
    17780: {"k": "quest",   "q": 7065, "inst": "mara", "z": "Desolace", "x": 29.0, "y": 62.5, "l": "Quest: Verderbnis der Erde (Maraudon)"},
    17713: {"k": "dungeon", "inst": "mara", "z": "Desolace", "x": 29.0, "y": 62.5, "l": "Maraudon: Prinzessin Theradras"},
    19120: {"k": "quest",   "q": 7843, "z": "The Hinterlands", "x": 77.5, "y": 79.5, "l": "Quest: Hauptmanns-Rune (Hinterland)"},
    15062: {"k": "craft",   "z": "Un'Goro Crater", "x": 50.0, "y": 50.0, "l": "Lederverarbeitung: Teufelssauriergamaschen"},
    15063: {"k": "craft",   "z": "Un'Goro Crater", "x": 50.0, "y": 50.0, "l": "Lederverarbeitung: Teufelssaurierstulpen"},
    19682: {"k": "craft",   "z": "Stranglethorn Vale", "x": 52.0, "y": 17.5, "l": "Schneiderei: Blutrebenweste (ZG-Ruf)"},
    19683: {"k": "craft",   "z": "Stranglethorn Vale", "x": 52.0, "y": 17.5, "l": "Schneiderei: Blutrebengamaschen (ZG-Ruf)"},
    19684: {"k": "craft",   "z": "Stranglethorn Vale", "x": 52.0, "y": 17.5, "l": "Schneiderei: Blutrebenstiefel (ZG-Ruf)"},
    11815: {"k": "dungeon", "inst": "brd", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "l": "Schwarzfelstiefen: Imperator Thaurissan"},
    11726: {"k": "dungeon", "inst": "brd", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "l": "Schwarzfelstiefen: Gorosh (Arena)"},
    11684: {"k": "dungeon", "inst": "brd", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "l": "Schwarzfelstiefen: Imperator Thaurissan"},
    11782: {"k": "dungeon", "inst": "brd", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "l": "Schwarzfelstiefen: Bael'Gar"},
    12940: {"k": "dungeon", "inst": "ubrs", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "l": "UBRS: Kriegshäuptling Schwarzfaust"},
    12939: {"k": "dungeon", "inst": "ubrs", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "l": "UBRS: Kriegshäuptling Schwarzfaust"},
    12930: {"k": "dungeon", "inst": "ubrs", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "l": "UBRS: Jed Runenblick"},
    12927: {"k": "dungeon", "inst": "ubrs", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "l": "UBRS: Kriegshäuptling Schwarzfaust"},
    13965: {"k": "quest",   "q": 5102, "inst": "ubrs", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "l": "Quest: General Drakkisaths Ableben (UBRS)"},
    13404: {"k": "dungeon", "inst": "strat", "z": "Eastern Plaguelands", "x": 31.2, "y": 15.8, "l": "Stratholme: Baron Totenschwur"},
    13346: {"k": "dungeon", "inst": "strat", "z": "Eastern Plaguelands", "x": 31.2, "y": 15.8, "l": "Stratholme: Baron Totenschwur"},
    13353: {"k": "dungeon", "inst": "strat", "z": "Eastern Plaguelands", "x": 31.2, "y": 15.8, "l": "Stratholme: Ramstein"},
    13968: {"k": "dungeon", "inst": "scholo", "z": "Western Plaguelands", "x": 69.4, "y": 73.2, "l": "Scholomance: Dunkelmeister Gandling"},
    13952: {"k": "dungeon", "inst": "scholo", "z": "Western Plaguelands", "x": 69.4, "y": 73.2, "l": "Scholomance: Ras Frostraunen"},
    12640: {"k": "craft",   "z": "Stormwind City", "x": 64.0, "y": 37.0, "l": "Schmiedekunst: Löwenherzhelm"},
    14551: {"k": "world",   "z": "Eastern Plaguelands", "x": 50.0, "y": 50.0, "l": "Welt-Drop / AH: Klingenmeister-Handschuhe"},
    8345:  {"k": "craft",   "z": "Darnassus", "x": 64.0, "y": 21.0, "l": "Lederverarbeitung: Wolfskopf-Helm (Feral BiS)"},
    18523: {"k": "dungeon", "inst": "dmn", "z": "Feralas", "x": 62.5, "y": 24.9, "l": "Düsterbruch Nord: Tributkiste"},
    18500: {"k": "dungeon", "inst": "dmn", "z": "Feralas", "x": 62.5, "y": 24.9, "l": "Düsterbruch Nord: Tributkiste"},
    # Level 60 Raids (MC, Onyxia, BWL)
    18821: {"k": "raid", "inst": "mc", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "l": "Geschmolzener Kern: Ragnaros"},
    19138: {"k": "raid", "inst": "mc", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "l": "Geschmolzener Kern: Ragnaros"},
    18803: {"k": "raid", "inst": "mc", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "l": "Geschmolzener Kern: Majordomus"},
    19140: {"k": "raid", "inst": "mc", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "l": "Geschmolzener Kern: Ragnaros"},
    18820: {"k": "raid", "inst": "mc", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "l": "Geschmolzener Kern: Magmadar"},
    18404: {"k": "quest", "q": 7496, "inst": "ony", "z": "Dustwallow Marsh", "x": 52.8, "y": 76.4, "l": "Quest: Kopf von Onyxia (Onyxias Hort)"},
    19379: {"k": "raid", "inst": "bwl", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "l": "Pechschwingenhort: Nefarian"},
    19406: {"k": "raid", "inst": "bwl", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "l": "Pechschwingenhort: Ebonroc"},
    19395: {"k": "raid", "inst": "bwl", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "l": "Pechschwingenhort: BWL-Drachen"},
    19363: {"k": "raid", "inst": "bwl", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "l": "Pechschwingenhort: Nefarian"},
    19352: {"k": "raid", "inst": "bwl", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "l": "Pechschwingenhort: Chromaggus"},
    19375: {"k": "raid", "inst": "bwl", "z": "Burning Steppes", "x": 29.4, "y": 38.2, "l": "Pechschwingenhort: Nefarian"},
}

# ==============================================================================
# LEVEL-BY-LEVEL TALENT ORDERS & SPELL/ROTATION/TRAINER GUIDES (ALL 9 CLASSES)
# ==============================================================================
# Talent entries: {t=tree(1..3), i=talentIdx, n=name, r=maxRank, lvl=startLevel}
# Rotation entries: {lvl=minLvl, s=spellName, c=condition}
# Trainer entries: {lvl=minLvl, s=spellName, p="MUSS"|"OPT", n=note}

CLASS_ROLE_GUIDES: Dict[Tuple[str, str], Dict[str, Any]] = {
    ("Warrior", "melee_dps"): {
        "buildName": "17/34/0 DW Furor (Leveln: Waffen -> Furor)",
        "talents": [
            {"t": 2, "i": 1, "n": "Grausamkeit", "r": 5, "lvl": 10},
            {"t": 2, "i": 4, "n": "Entfesselter Zorn", "r": 5, "lvl": 15},
            {"t": 2, "i": 8, "n": "Blutwahnsinn / Durchdringendes Heulen", "r": 1, "lvl": 20},
            {"t": 2, "i": 9, "n": "Verbesserter Schlachtruf", "r": 4, "lvl": 21},
            {"t": 2, "i": 10, "n": "Beidhändigkeits-Spezialisierung", "r": 5, "lvl": 25},
            {"t": 2, "i": 12, "n": "Wutanfall", "r": 5, "lvl": 30},
            {"t": 2, "i": 13, "n": "Todeswunsch", "r": 1, "lvl": 35},
            {"t": 2, "i": 16, "n": "Schlaghagel", "r": 5, "lvl": 36},
            {"t": 2, "i": 17, "n": "Blutdurst", "r": 1, "lvl": 40},
            {"t": 1, "i": 1, "n": "Verbesserter Heldenhafter Stoß", "r": 3, "lvl": 41},
            {"t": 1, "i": 2, "n": "Abwehr", "r": 2, "lvl": 44},
            {"t": 1, "i": 5, "n": "Taktiker", "r": 5, "lvl": 46},
            {"t": 1, "i": 9, "n": "Tiefe Wunden", "r": 3, "lvl": 51},
            {"t": 1, "i": 11, "n": "Durchbohren", "r": 2, "lvl": 54},
            {"t": 1, "i": 8, "n": "Aggressionskontrolle", "r": 1, "lvl": 56},
        ],
        "rotation": [
            {"lvl": 1,  "s": "Schlachtruf", "c": "Immer aktiv halten (+AP)"},
            {"lvl": 24, "s": "Hinrichten", "c": "Ziel < 20% HP (oberste Prio!)"},
            {"lvl": 40, "s": "Blutdurst", "c": "Sofort auf Cooldown (6s)"},
            {"lvl": 36, "s": "Wirbelwind", "c": "Auf Cooldown (Berserkerhaltung)"},
            {"lvl": 10, "s": "Überwältigen", "c": "Wenn Ziel ausweicht"},
            {"lvl": 1,  "s": "Heldenhafter Stoß", "c": "Nur als Wut-Dump ab >55 Wut"},
            {"lvl": 10, "s": "Rüstung zerreißen", "c": "Bis 5 Stapel auf Bossen"},
        ],
        "trainer": [
            {"lvl": 1,  "s": "Schlachtruf & Heldenhafter Stoß", "p": "MUSS", "n": "Kern-Buff & Wut-Dump"},
            {"lvl": 4,  "s": "Sturmangriff", "p": "MUSS", "n": "Schneller Kampfstart & Wut"},
            {"lvl": 10, "s": "Rüstung zerreißen & Überwältigen", "p": "MUSS", "n": "Pflicht für Dungeons & DPS"},
            {"lvl": 20, "s": "Spalten & Beidhändigkeit", "p": "MUSS", "n": "2-Ziel-Schaden & DW-Unlock"},
            {"lvl": 24, "s": "Hinrichten", "p": "MUSS", "n": "Stärkster Finisher (<20% HP)"},
            {"lvl": 30, "s": "Berserkerhaltung (Klassenquest)", "p": "MUSS", "n": "+3% Krit & Wirbelwind"},
            {"lvl": 36, "s": "Wirbelwind", "p": "MUSS", "n": "Pflicht-AoE & Single-Target"},
            {"lvl": 38, "s": "Zuschlagen", "p": "MUSS", "n": "Zauberunterbrechung"},
        ],
    },
    ("Warrior", "tank"): {
        "buildName": "11/5/35 Tief-Schutz (Raid/Dungeon Tank)",
        "talents": [
            {"t": 3, "i": 1, "n": "Schild-Spezialisierung", "r": 5, "lvl": 10},
            {"t": 3, "i": 2, "n": "Vorahnung", "r": 5, "lvl": 15},
            {"t": 3, "i": 5, "n": "Zähigkeit", "r": 5, "lvl": 20},
            {"t": 3, "i": 6, "n": "Letztes Gefecht", "r": 1, "lvl": 25},
            {"t": 3, "i": 7, "n": "Verbesserter Schildblock", "r": 1, "lvl": 26},
            {"t": 3, "i": 9, "n": "Trotz", "r": 5, "lvl": 27},
            {"t": 3, "i": 10, "n": "Verbessertes Rüstung zerreißen", "r": 3, "lvl": 32},
            {"t": 3, "i": 14, "n": "Erschütternder Schlag", "r": 1, "lvl": 35},
            {"t": 3, "i": 16, "n": "Einhandwaffen-Spezialisierung", "r": 5, "lvl": 36},
            {"t": 3, "i": 17, "n": "Schildschlag", "r": 1, "lvl": 40},
            {"t": 1, "i": 2, "n": "Abwehr", "r": 5, "lvl": 41},
            {"t": 1, "i": 5, "n": "Taktiker", "r": 5, "lvl": 46},
            {"t": 2, "i": 1, "n": "Grausamkeit", "r": 5, "lvl": 51},
        ],
        "rotation": [
            {"lvl": 10, "s": "Verteidigungshaltung", "c": "Immer aktiv als Tank"},
            {"lvl": 40, "s": "Schildschlag", "c": "Höchste Bedrohung auf Cooldown"},
            {"lvl": 14, "s": "Rache", "c": "Sofort wenn ausgelöst (5 Wut!)"},
            {"lvl": 10, "s": "Rüstung zerreißen", "c": "Haupt-Aggro-Filler"},
            {"lvl": 16, "s": "Schildblock", "c": "Aktiv gegen Crushing Blows"},
            {"lvl": 14, "s": "Demoralisierender Ruf", "c": "Auf Boss & Mob-Gruppen"},
            {"lvl": 10, "s": "Spott", "c": "Nur bei Aggro-Verlust"},
        ],
        "trainer": [
            {"lvl": 10, "s": "Verteidigungshaltung & Spott (Quest)", "p": "MUSS", "n": "Tank-Grundlage"},
            {"lvl": 14, "s": "Rache & Demoralisierender Ruf", "p": "MUSS", "n": "Günstigste Aggro & -Schaden"},
            {"lvl": 16, "s": "Schildblock", "p": "MUSS", "n": "Pflicht gegen kritische Treffer"},
            {"lvl": 18, "s": "Schildhieb", "p": "MUSS", "n": "Zauber unterbrechen"},
            {"lvl": 28, "s": "Schildwall", "p": "MUSS", "n": "Notfall-Cooldown (-75% Schdn)"},
        ],
    },
    ("Rogue", "melee_dps"): {
        "buildName": "19/32/0 Kampf-Schwerter",
        "talents": [
            {"t": 2, "i": 2, "n": "Verbesserter Finsterer Stoß", "r": 2, "lvl": 10},
            {"t": 2, "i": 3, "n": "Blitzartige Reflexe", "r": 3, "lvl": 12},
            {"t": 2, "i": 5, "n": "Abwehr", "r": 5, "lvl": 15},
            {"t": 2, "i": 6, "n": "Präzision", "r": 5, "lvl": 20},
            {"t": 2, "i": 10, "n": "Beidhändigkeits-Spezialisierung", "r": 5, "lvl": 25},
            {"t": 2, "i": 13, "n": "Klingenwirbel", "r": 1, "lvl": 30},
            {"t": 2, "i": 14, "n": "Schwert-Spezialisierung", "r": 5, "lvl": 31},
            {"t": 2, "i": 16, "n": "Waffenexperte", "r": 2, "lvl": 36},
            {"t": 2, "i": 17, "n": "Aggression", "r": 3, "lvl": 38},
            {"t": 2, "i": 19, "n": "Adrenalinrausch", "r": 1, "lvl": 41},
            {"t": 1, "i": 3, "n": "Tücke", "r": 5, "lvl": 42},
            {"t": 1, "i": 4, "n": "Skrupellosigkeit", "r": 3, "lvl": 47},
            {"t": 1, "i": 6, "n": "Verbessertes Zerhäckseln", "r": 3, "lvl": 50},
            {"t": 1, "i": 9, "n": "Unerbittliche Stöße", "r": 1, "lvl": 53},
            {"t": 1, "i": 10, "n": "Tödlichkeit", "r": 5, "lvl": 54},
        ],
        "rotation": [
            {"lvl": 10, "s": "Zerhäckseln", "c": "100% Uptime (+30% Angriffstempo!)"},
            {"lvl": 1,  "s": "Finsterer Stoß", "c": "Haupt-Combopunkt-Erzeuger"},
            {"lvl": 1,  "s": "Ausweiden", "c": "Bei 5 Combopunkten wenn Zerhäckseln läuft"},
            {"lvl": 30, "s": "Klingenwirbel", "c": "Auf Cooldown (bes. bei 2 Mobs)"},
            {"lvl": 40, "s": "Adrenalinrausch", "c": "Bei Bossen + Klingenwirbel"},
            {"lvl": 12, "s": "Tritt", "c": "Zauber unterbrechen"},
        ],
        "trainer": [
            {"lvl": 1,  "s": "Finsterer Stoß & Ausweiden", "p": "MUSS", "n": "Haupt-DPS-Tasten"},
            {"lvl": 10, "s": "Zerhäckseln & Beidhändigkeit", "p": "MUSS", "n": "Größter DPS-Schub"},
            {"lvl": 12, "s": "Tritt & Solarplexus", "p": "MUSS", "n": "Interrupt & Kontrolle"},
            {"lvl": 20, "s": "Gifte (Klassenquest)", "p": "MUSS", "n": "Sofort wirkendes Gift auf beide Waffen"},
            {"lvl": 22, "s": "Verschwinden", "p": "MUSS", "n": "Aggro-Reset & Überleben"},
        ],
    },
    ("Hunter", "ranged_dps"): {
        "buildName": "20/31/0 Treffsicherheit (Leveln: BM -> MM)",
        "talents": [
            {"t": 2, "i": 2, "n": "Effizienz", "r": 5, "lvl": 10},
            {"t": 2, "i": 4, "n": "Tödliche Schüsse", "r": 5, "lvl": 15},
            {"t": 2, "i": 6, "n": "Gezielter Schuss", "r": 1, "lvl": 20},
            {"t": 2, "i": 7, "n": "Falkenauge", "r": 3, "lvl": 21},
            {"t": 2, "i": 9, "n": "Todbringende Schüsse", "r": 5, "lvl": 24},
            {"t": 2, "i": 11, "n": "Sperrfeuer", "r": 3, "lvl": 29},
            {"t": 2, "i": 13, "n": "Distanzwaffen-Spezialisierung", "r": 5, "lvl": 32},
            {"t": 2, "i": 14, "n": "Aura des Volltreffers", "r": 1, "lvl": 40},
            {"t": 1, "i": 1, "n": "Verbesserter Aspekt des Falken", "r": 5, "lvl": 41},
            {"t": 1, "i": 5, "n": "Entfesselter Zorn", "r": 5, "lvl": 46},
            {"t": 1, "i": 8, "n": "Wildheit", "r": 5, "lvl": 51},
        ],
        "rotation": [
            {"lvl": 4,  "s": "Aspekt des Falken", "c": "Im Kampf immer aktiv"},
            {"lvl": 6,  "s": "Mal des Jägers", "c": "Auf Boss / Hauptziel"},
            {"lvl": 20, "s": "Gezielter Schuss", "c": "Zwischen Automatischen Schüssen timen"},
            {"lvl": 18, "s": "Mehrfachschuss", "c": "Auf Cooldown (ohne Autoshot-Clip)"},
            {"lvl": 4,  "s": "Schlangenbiss", "c": "Solo-Leveln (im Raid Debuff-Limit beachten)"},
            {"lvl": 30, "s": "Totstellen", "c": "Aggro-Reset"},
        ],
        "trainer": [
            {"lvl": 4,  "s": "Aspekt des Falken & Schlangenbiss", "p": "MUSS", "n": "Grund-DPS"},
            {"lvl": 10, "s": "Wildtier zähmen (Klassenquest)", "p": "MUSS", "n": "Katze/Eber als Tank-Pet"},
            {"lvl": 18, "s": "Mehrfachschuss", "p": "MUSS", "n": "Kern-Rotation"},
            {"lvl": 20, "s": "Aspekt des Geparden", "p": "MUSS", "n": "+30% Tempo auch in Innenräumen!"},
            {"lvl": 30, "s": "Totstellen", "p": "MUSS", "n": "Aggro-Reset & Trinken im Raid"},
            {"lvl": 60, "s": "Einlullender Schuss (MC Buch)", "p": "MUSS", "n": "Pflicht für Raids"},
        ],
    },
    ("Mage", "caster_dps"): {
        "buildName": "17/0/34 Frost / Arkan (Leveln & MC/BWL)",
        "talents": [
            {"t": 3, "i": 2, "n": "Verbesserter Frostblitz", "r": 5, "lvl": 10},
            {"t": 3, "i": 3, "n": "Elementare Präzision", "r": 3, "lvl": 15},
            {"t": 3, "i": 4, "n": "Eissplitter", "r": 5, "lvl": 18},
            {"t": 3, "i": 7, "n": "Stechendes Eis", "r": 3, "lvl": 23},
            {"t": 3, "i": 8, "n": "Kälteeinbruch", "r": 1, "lvl": 26},
            {"t": 3, "i": 10, "n": "Arktische Reichweite", "r": 2, "lvl": 27},
            {"t": 3, "i": 11, "n": "Frostkanalisierung", "r": 3, "lvl": 29},
            {"t": 3, "i": 12, "n": "Zertrümmern", "r": 5, "lvl": 32},
            {"t": 3, "i": 13, "n": "Eisblock", "r": 1, "lvl": 37},
            {"t": 3, "i": 16, "n": "Winterkälte", "r": 5, "lvl": 38},
            {"t": 3, "i": 17, "n": "Eisbarriere", "r": 1, "lvl": 43},
            {"t": 1, "i": 1, "n": "Arkanes Feingefühl", "r": 2, "lvl": 44},
            {"t": 1, "i": 2, "n": "Arkaner Fokus", "r": 3, "lvl": 46},
            {"t": 1, "i": 6, "n": "Arkane Konzentration", "r": 5, "lvl": 49},
        ],
        "rotation": [
            {"lvl": 4,  "s": "Frostblitz", "c": "Hauptzauber (höchster Rang)"},
            {"lvl": 1,  "s": "Arkane Intelligenz", "c": "Auf Gruppe & sich selbst aktiv halten"},
            {"lvl": 10, "s": "Frostnova", "c": "Nahkämpfer einfrieren -> Abstand gewinnen"},
            {"lvl": 20, "s": "Hervorrufung", "c": "Bei <20% Mana im Kampf"},
            {"lvl": 20, "s": "Blizzard", "c": "Bei 4+ Gegnern (AoE)"},
            {"lvl": 1,  "s": "Feuerschlag", "c": "Finisher bei wenig HP"},
        ],
        "trainer": [
            {"lvl": 1,  "s": "Arkane Intelligenz & Frostblitz (Lvl 4)", "p": "MUSS", "n": "Kern-Buff & Hauptzauber"},
            {"lvl": 6,  "s": "Wasser herbeizaubern", "p": "MUSS", "n": "Gratis Mana"},
            {"lvl": 8,  "s": "Verwandlung", "p": "MUSS", "n": "Dungeon-CC"},
            {"lvl": 10, "s": "Frostnova", "p": "MUSS", "n": "Lebensretter & Shatter-Kombo"},
            {"lvl": 20, "s": "Blinzeln & Hervorrufung", "p": "MUSS", "n": "Mobilität & Mana-Reset"},
            {"lvl": 24, "s": "Gegenzauber", "p": "MUSS", "n": "Pflicht-Interrupt"},
        ],
    },
    ("Warlock", "caster_dps"): {
        "buildName": "7/21/23 DS/Ruin (Leveln: Gebrechen -> Zerstörung)",
        "talents": [
            {"t": 1, "i": 2, "n": "Verbesserte Verderbnis", "r": 5, "lvl": 10},
            {"t": 1, "i": 1, "n": "Unterdrückung", "r": 2, "lvl": 15},
            {"t": 3, "i": 1, "n": "Verbesserter Schattenblitz", "r": 5, "lvl": 17},
            {"t": 3, "i": 2, "n": "Katastrophe", "r": 5, "lvl": 22},
            {"t": 3, "i": 3, "n": "Bann", "r": 5, "lvl": 27},
            {"t": 3, "i": 7, "n": "Verwüstung", "r": 5, "lvl": 32},
            {"t": 3, "i": 14, "n": "Verderben (Ruin)", "r": 1, "lvl": 37},
            {"t": 2, "i": 3, "n": "Dämonische Umarmung", "r": 5, "lvl": 38},
            {"t": 2, "i": 13, "n": "Dämonische Opferung", "r": 1, "lvl": 58},
        ],
        "rotation": [
            {"lvl": 8,  "s": "Fluch der Elemente / Schatten / Pein", "c": "Zuerst auf Ziel setzen"},
            {"lvl": 4,  "s": "Verderbnis", "c": "Aktiv halten (Solo/5er)"},
            {"lvl": 1,  "s": "Schattenblitz", "c": "Hauptzauber-Spam"},
            {"lvl": 6,  "s": "Aderlass", "c": "Wenn Mana < 30% und HP > 60%"},
            {"lvl": 14, "s": "Blutsauger", "c": "HP beim Leveln regenerieren"},
        ],
        "trainer": [
            {"lvl": 1,  "s": "Schattenblitz & Wichtel", "p": "MUSS", "n": "Haupt-DPS & Blutpakt-Buff"},
            {"lvl": 4,  "s": "Verderbnis", "p": "MUSS", "n": "Kern-DoT"},
            {"lvl": 6,  "s": "Aderlass", "p": "MUSS", "n": "Endloses Mana"},
            {"lvl": 10, "s": "Leerwandler (Klassenquest)", "p": "MUSS", "n": "Solo-Tank-Pet"},
            {"lvl": 32, "s": "Fluch der Elemente", "p": "MUSS", "n": "Raid-Debuff"},
            {"lvl": 40, "s": "Teufelsross (Klassenquest)", "p": "MUSS", "n": "Gratis 60% Reittier!"},
        ],
    },
    ("Priest", "healer"): {
        "buildName": "21/30/0 Disziplin/Heilig (Raid & Dungeon Heiler)",
        "talents": [
            {"t": 2, "i": 1, "n": "Heilfokus", "r": 2, "lvl": 10},
            {"t": 2, "i": 2, "n": "Verbesserte Erneuerung", "r": 3, "lvl": 12},
            {"t": 2, "i": 5, "n": "Göttlicher Furor", "r": 5, "lvl": 15},
            {"t": 2, "i": 7, "n": "Inspiration", "r": 3, "lvl": 20},
            {"t": 2, "i": 10, "n": "Verbesserte Heilung", "r": 3, "lvl": 23},
            {"t": 2, "i": 13, "n": "Geistige Führung", "r": 5, "lvl": 26},
            {"t": 2, "i": 14, "n": "Spirituelle Heilung", "r": 5, "lvl": 31},
            {"t": 1, "i": 2, "n": "Zauberstab-Spezialisierung", "r": 5, "lvl": 36},
            {"t": 1, "i": 5, "n": "Verbessertes Machtwort: Seelenstärke", "r": 2, "lvl": 41},
            {"t": 1, "i": 8, "n": "Meditation", "r": 3, "lvl": 43},
            {"t": 1, "i": 12, "n": "Göttlicher Wille", "r": 1, "lvl": 56},
        ],
        "rotation": [
            {"lvl": 1,  "s": "Machtwort: Seelenstärke", "c": "Alle Spieler gebufft halten!"},
            {"lvl": 16, "s": "Heilung / Große Heilung (Downrank)", "c": "Mana-effiziente Tank-Heilung"},
            {"lvl": 20, "s": "Blitzheilung", "c": "Notfall-Heilung bei schnellem Schaden"},
            {"lvl": 8,  "s": "Erneuerung", "c": "HoT auf Tank & Gruppenmitglieder"},
            {"lvl": 6,  "s": "Machtwort: Schild", "c": "Notfall-Schutz (nicht auf Krieger vor Pull!)"},
            {"lvl": 18, "s": "Magiebannung", "c": "Sofort Magie-Debuffs entfernen"},
        ],
        "trainer": [
            {"lvl": 1,  "s": "Machtwort: Seelenstärke & Geringes Heilen", "p": "MUSS", "n": "Pflicht-Buff & Heilung"},
            {"lvl": 8,  "s": "Erneuerung", "p": "MUSS", "n": "Kern-HoT"},
            {"lvl": 18, "s": "Magiebannung", "p": "MUSS", "n": "Pflicht-Dispel in Dungeons"},
            {"lvl": 20, "s": "Blitzheilung", "p": "MUSS", "n": "Schnelle Rettung"},
            {"lvl": 30, "s": "Gebet der Heilung", "p": "MUSS", "n": "Gruppenheilung"},
            {"lvl": 40, "s": "Große Heilung", "p": "MUSS", "n": "Raid-Hauptheilung"},
        ],
    },
    ("Priest", "caster_dps"): {
        "buildName": "13/0/38 Schattenpriester",
        "talents": [
            {"t": 3, "i": 1, "n": "Willensentzug", "r": 5, "lvl": 10},
            {"t": 3, "i": 3, "n": "Schattenaffinität / Schattenfokus", "r": 5, "lvl": 15},
            {"t": 3, "i": 6, "n": "Gedankenschinden", "r": 1, "lvl": 20},
            {"t": 3, "i": 11, "n": "Schattenwirken", "r": 5, "lvl": 25},
            {"t": 3, "i": 13, "n": "Vampirumarmung", "r": 1, "lvl": 30},
            {"t": 3, "i": 15, "n": "Dunkelheit", "r": 5, "lvl": 35},
            {"t": 3, "i": 16, "n": "Schattengestalt", "r": 1, "lvl": 40},
            {"t": 1, "i": 2, "n": "Zauberstab-Spezialisierung", "r": 5, "lvl": 41},
        ],
        "rotation": [
            {"lvl": 40, "s": "Schattengestalt", "c": "Immer aktiv (+15% Schattenschaden)"},
            {"lvl": 4,  "s": "Schattenwort: Schmerz", "c": "Sofort auf jedes Ziel"},
            {"lvl": 10, "s": "Gedankenschlag", "c": "Auf Cooldown (8s)"},
            {"lvl": 20, "s": "Gedankenschinden", "c": "Haupt-Filler zwischen Gedankenschlag"},
            {"lvl": 30, "s": "Vampirumarmung", "c": "Passiver Gruppen-Heal"},
        ],
        "trainer": [
            {"lvl": 4,  "s": "Schattenwort: Schmerz", "p": "MUSS", "n": "Kern-DoT"},
            {"lvl": 10, "s": "Gedankenschlag", "p": "MUSS", "n": "Burst-Zauber"},
            {"lvl": 18, "s": "Magiebannung", "p": "MUSS", "n": "Utility"},
            {"lvl": 40, "s": "Schattengestalt (Talent)", "p": "MUSS", "n": "Massiver DPS-Sprung"},
        ],
    },
    ("Druid", "melee_dps"): {
        "buildName": "14/32/5 HotW Feral Katze (Powershift)",
        "talents": [
            {"t": 2, "i": 1, "n": "Wildheit", "r": 5, "lvl": 10},
            {"t": 2, "i": 5, "n": "Schnelligkeit der Wildnis", "r": 2, "lvl": 15},
            {"t": 2, "i": 7, "n": "Geschärfte Klauen", "r": 3, "lvl": 17},
            {"t": 2, "i": 8, "n": "Verbessertes Schreddern", "r": 2, "lvl": 20},
            {"t": 2, "i": 9, "n": "Raubtierschläge", "r": 3, "lvl": 22},
            {"t": 2, "i": 10, "n": "Blutraserei", "r": 2, "lvl": 25},
            {"t": 2, "i": 12, "n": "Ungezähmte Wut", "r": 2, "lvl": 27},
            {"t": 2, "i": 13, "n": "Feenfeuer (Tiergestalt)", "r": 1, "lvl": 30},
            {"t": 2, "i": 14, "n": "Herz der Wildnis", "r": 5, "lvl": 31},
            {"t": 2, "i": 16, "n": "Rudelführer", "r": 1, "lvl": 40},
            {"t": 3, "i": 2, "n": "Ingrimm", "r": 5, "lvl": 41},
            {"t": 1, "i": 6, "n": "Waffenbalance", "r": 5, "lvl": 46},
            {"t": 1, "i": 9, "n": "Omen der Klarsicht", "r": 1, "lvl": 51},
        ],
        "rotation": [
            {"lvl": 20, "s": "Katzengestalt", "c": "Kampfform (+30% Lauftempo mit Talent)"},
            {"lvl": 30, "s": "Feenfeuer (Tiergestalt)", "c": "Auf Boss aktiv halten (-Rüstung)"},
            {"lvl": 22, "s": "Schreddern", "c": "Hinter dem Boss (Haupt-DPS!)"},
            {"lvl": 20, "s": "Klaue", "c": "Solo von vorne"},
            {"lvl": 32, "s": "Wilder Biss", "c": "Finisher bei 5 Combopunkten"},
            {"lvl": 24, "s": "Tigerfuror", "c": "Vor Burst / wenn Energie hoch"},
        ],
        "trainer": [
            {"lvl": 1,  "s": "Mal der Wildnis & Dornen", "p": "MUSS", "n": "Stärkster Gruppenbuff"},
            {"lvl": 10, "s": "Bärengestalt (Klassenquest)", "p": "MUSS", "n": "Tank & Überleben"},
            {"lvl": 16, "s": "Wassergestalt (Quest)", "p": "MUSS", "n": "Robbe: +50% Schwimmtempo!"},
            {"lvl": 20, "s": "Katzengestalt & Klaue", "p": "MUSS", "n": "Schnellstes Leveln"},
            {"lvl": 22, "s": "Schreddern", "p": "MUSS", "n": "Raid-Hauptangriff"},
            {"lvl": 30, "s": "Reisegestalt", "p": "MUSS", "n": "+40% draußen ab Lvl 30!"},
            {"lvl": 32, "s": "Wilder Biss", "p": "MUSS", "n": "Haupt-Finisher"},
        ],
    },
    ("Druid", "tank"): {
        "buildName": "11/35/5 Bären-Tank (Feral)",
        "talents": [
            {"t": 2, "i": 1, "n": "Wildheit", "r": 5, "lvl": 10},
            {"t": 2, "i": 3, "n": "Dickes Fell", "r": 5, "lvl": 15},
            {"t": 2, "i": 6, "n": "Wilde Attacke", "r": 1, "lvl": 20},
            {"t": 2, "i": 7, "n": "Geschärfte Klauen", "r": 3, "lvl": 21},
            {"t": 2, "i": 9, "n": "Raubtierschläge", "r": 3, "lvl": 24},
            {"t": 2, "i": 13, "n": "Feenfeuer (Tiergestalt)", "r": 1, "lvl": 30},
            {"t": 2, "i": 14, "n": "Herz der Wildnis", "r": 5, "lvl": 31},
            {"t": 2, "i": 16, "n": "Rudelführer", "r": 1, "lvl": 40},
            {"t": 3, "i": 2, "n": "Ingrimm", "r": 5, "lvl": 41},
        ],
        "rotation": [
            {"lvl": 10, "s": "Bärengestalt / Terrorbärengestalt", "c": "Tank-Form (+360% Rüstung)"},
            {"lvl": 10, "s": "Zermalmen", "c": "Jeden Autohit für Einzelziel-Aggro"},
            {"lvl": 16, "s": "Prankenhieb", "c": "Auf 2-3 Gegner & als Wut-Dump"},
            {"lvl": 14, "s": "Demoralisierendes Gebrüll", "c": "Aktiv auf allen Mobs"},
            {"lvl": 30, "s": "Feenfeuer (Tiergestalt)", "c": "Pull & -Rüstung"},
            {"lvl": 10, "s": "Knurren", "c": "Spott bei Aggro-Verlust"},
        ],
        "trainer": [
            {"lvl": 10, "s": "Bärengestalt, Zermalmen & Knurren", "p": "MUSS", "n": "Tank-Grundausstattung"},
            {"lvl": 16, "s": "Prankenhieb", "p": "MUSS", "n": "Gruppen-Aggro"},
            {"lvl": 40, "s": "Terrorbärengestalt", "p": "MUSS", "n": "Massiver Rüstungs- & HP-Sprung"},
        ],
    },
    ("Druid", "healer"): {
        "buildName": "24/0/27 Mondschein / Schnelligkeit der Natur",
        "talents": [
            {"t": 3, "i": 1, "n": "Verbessertes Mal der Wildnis", "r": 5, "lvl": 10},
            {"t": 3, "i": 4, "n": "Fokus der Natur", "r": 5, "lvl": 15},
            {"t": 3, "i": 7, "n": "Intensität", "r": 3, "lvl": 20},
            {"t": 3, "i": 10, "n": "Verbesserte Verjüngung", "r": 3, "lvl": 23},
            {"t": 3, "i": 11, "n": "Schnelligkeit der Natur", "r": 1, "lvl": 30},
            {"t": 3, "i": 12, "n": "Geschenk der Natur", "r": 5, "lvl": 31},
            {"t": 1, "i": 4, "n": "Mondschein", "r": 3, "lvl": 36},
            {"t": 1, "i": 11, "n": "Mondglühen", "r": 5, "lvl": 45},
        ],
        "rotation": [
            {"lvl": 1,  "s": "Mal der Wildnis", "c": "Alle Spieler gebufft halten"},
            {"lvl": 1,  "s": "Heilende Berührung (Rang 4 / Max)", "c": "Hauptheilung (Mana-effizient)"},
            {"lvl": 4,  "s": "Verjüngung", "c": "HoT auf Tank & bewegungsintensive Kämpfe"},
            {"lvl": 12, "s": "Nachwachsen", "c": "Schnelle Heilung + HoT"},
            {"lvl": 40, "s": "Anregen", "c": "Auf sich selbst oder Hauptheiler"},
        ],
        "trainer": [
            {"lvl": 1,  "s": "Mal der Wildnis & Heilende Berührung", "p": "MUSS", "n": "Kern-Buff & Heilung"},
            {"lvl": 4,  "s": "Verjüngung", "p": "MUSS", "n": "Haupt-HoT"},
            {"lvl": 20, "s": "Wiedergeburt", "p": "MUSS", "n": "Battle-Rez im Kampf"},
            {"lvl": 24, "s": "Fluch aufheben", "p": "MUSS", "n": "Pflicht-Dispel"},
            {"lvl": 40, "s": "Anregen", "p": "MUSS", "n": "Mana-CD"},
        ],
    },
    ("Druid", "caster_dps"): {
        "buildName": "31/0/20 Mondkin Gleichgewicht",
        "talents": [
            {"t": 1, "i": 1, "n": "Verbesserter Zorn", "r": 5, "lvl": 10},
            {"t": 1, "i": 3, "n": "Verbessertes Mondfeuer", "r": 2, "lvl": 15},
            {"t": 1, "i": 7, "n": "Rache", "r": 5, "lvl": 20},
            {"t": 1, "i": 11, "n": "Mondglühen", "r": 5, "lvl": 30},
            {"t": 1, "i": 13, "n": "Mondfuror", "r": 5, "lvl": 35},
            {"t": 1, "i": 14, "n": "Mondkingestalt", "r": 1, "lvl": 40},
            {"t": 3, "i": 7, "n": "Intensität", "r": 3, "lvl": 41},
        ],
        "rotation": [
            {"lvl": 40, "s": "Mondkingestalt", "c": "+3% Zauberkrit Aura für Gruppe!"},
            {"lvl": 4,  "s": "Mondfeuer", "c": "DoT aktiv halten"},
            {"lvl": 20, "s": "Sternenfeuer", "c": "Hauptzauber im Raid"},
            {"lvl": 1,  "s": "Zorn", "c": "Schneller Zauber beim Leveln"},
            {"lvl": 40, "s": "Anregen", "c": "Mana-Regeneration"},
        ],
        "trainer": [
            {"lvl": 1,  "s": "Zorn & Mondfeuer (Lvl 4)", "p": "MUSS", "n": "Kern-Schaden"},
            {"lvl": 20, "s": "Sternenfeuer", "p": "MUSS", "n": "Haupt-Raidzauber"},
            {"lvl": 40, "s": "Anregen & Mondkingestalt", "p": "MUSS", "n": "Mana & Gruppen-Aura"},
        ],
    },
    ("Paladin", "healer"): {
        "buildName": "31/20/0 Heilig-Paladin (Lichtblitz-Spam)",
        "talents": [
            {"t": 1, "i": 2, "n": "Göttliche Intelligenz", "r": 5, "lvl": 10},
            {"t": 1, "i": 3, "n": "Spiritueller Fokus", "r": 5, "lvl": 15},
            {"t": 1, "i": 7, "n": "Illumination", "r": 5, "lvl": 20},
            {"t": 1, "i": 9, "n": "Göttliche Gunst", "r": 1, "lvl": 30},
            {"t": 1, "i": 11, "n": "Heilige Macht", "r": 5, "lvl": 31},
            {"t": 1, "i": 14, "n": "Heiliger Schock", "r": 1, "lvl": 40},
            {"t": 2, "i": 4, "n": "Segen der Könige", "r": 1, "lvl": 51},
        ],
        "rotation": [
            {"lvl": 1,  "s": "Segen der Weisheit / Könige / Macht", "c": "Alle Spieler gebufft halten!"},
            {"lvl": 20, "s": "Lichtblitz", "c": "Hauptheilung (extrem mana-effizient!)"},
            {"lvl": 1,  "s": "Heiliges Licht", "c": "Große Tank-Heilung bei hartem Schaden"},
            {"lvl": 42, "s": "Reinigung des Glaubens", "c": "Magie, Gift & Krankheit entfernen!"},
            {"lvl": 30, "s": "Göttliche Gunst", "c": "Garantierter Krit auf Heiliges Licht"},
        ],
        "trainer": [
            {"lvl": 1,  "s": "Heiliges Licht & Segen der Macht", "p": "MUSS", "n": "Basis-Heilung & Buff"},
            {"lvl": 14, "s": "Segen der Weisheit", "p": "MUSS", "n": "Pflicht für Heiler & Caster"},
            {"lvl": 20, "s": "Lichtblitz", "p": "MUSS", "n": "Haupt-Heilzauber"},
            {"lvl": 26, "s": "Segen der Rettung", "p": "MUSS", "n": "-30% Aggro für DPS im Raid!"},
            {"lvl": 42, "s": "Reinigung des Glaubens", "p": "MUSS", "n": "Bester Dispel im Spiel"},
        ],
    },
    ("Paladin", "melee_dps"): {
        "buildName": "11/7/33 Vergelter (Zweihand)",
        "talents": [
            {"t": 3, "i": 2, "n": "Segnung", "r": 5, "lvl": 10},
            {"t": 3, "i": 5, "n": "Abwehr", "r": 5, "lvl": 15},
            {"t": 3, "i": 7, "n": "Überzeugung", "r": 5, "lvl": 20},
            {"t": 3, "i": 8, "n": "Siegel des Befehls", "r": 1, "lvl": 25},
            {"t": 3, "i": 10, "n": "Streben nach Gerechtigkeit", "r": 2, "lvl": 26},
            {"t": 3, "i": 12, "n": "Zweihandwaffen-Spezialisierung", "r": 3, "lvl": 28},
            {"t": 3, "i": 14, "n": "Rache", "r": 5, "lvl": 35},
            {"t": 1, "i": 1, "n": "Göttliche Stärke", "r": 5, "lvl": 43},
            {"t": 1, "i": 6, "n": "Weihe", "r": 1, "lvl": 53},
        ],
        "rotation": [
            {"lvl": 25, "s": "Siegel des Befehls (langsame 2H)", "c": "Aktiv halten & auf Stun richten"},
            {"lvl": 4,  "s": "Richturteil", "c": "Auf Cooldown (8s)"},
            {"lvl": 20, "s": "Weihe", "c": "Bei mehreren Gegnern"},
            {"lvl": 44, "s": "Hammer des Zorns", "c": "Ziel < 20% HP"},
        ],
        "trainer": [
            {"lvl": 4,  "s": "Richturteil & Siegel des Kreuzfahrers", "p": "MUSS", "n": "Grund-DPS"},
            {"lvl": 8,  "s": "Hammer der Gerechtigkeit", "p": "MUSS", "n": "Stun -> doppelter SoC-Schaden"},
            {"lvl": 40, "s": "Schlachtross (Gratis Mount!)", "p": "MUSS", "n": "Kein Gold für 60% Mount nötig"},
        ],
    },
    ("Paladin", "tank"): {
        "buildName": "11/31/9 Schutz-Paladin (AoE Tank)",
        "talents": [
            {"t": 1, "i": 1, "n": "Göttliche Stärke", "r": 5, "lvl": 10},
            {"t": 1, "i": 6, "n": "Weihe", "r": 1, "lvl": 20},
            {"t": 2, "i": 1, "n": "Verbesserte Aura der Hingabe", "r": 5, "lvl": 21},
            {"t": 2, "i": 2, "n": "Verschanzen", "r": 5, "lvl": 26},
            {"t": 2, "i": 6, "n": "Verbesserter Zorn der Gerechtigkeit", "r": 3, "lvl": 31},
            {"t": 2, "i": 8, "n": "Schild-Spezialisierung", "r": 3, "lvl": 34},
            {"t": 2, "i": 12, "n": "Segen des Refugiums", "r": 1, "lvl": 40},
            {"t": 2, "i": 15, "n": "Heiliger Schild", "r": 1, "lvl": 50},
        ],
        "rotation": [
            {"lvl": 16, "s": "Zorn der Gerechtigkeit", "c": "IMMER aktiv (+Heilig-Aggro!)"},
            {"lvl": 20, "s": "Weihe", "c": "Haupt-AoE-Aggro auf Cooldown"},
            {"lvl": 50, "s": "Heiliger Schild", "c": "Immer aktiv für Block & Aggro"},
            {"lvl": 1,  "s": "Siegel der Rechtschaffenheit", "c": "Einzelziel-Bedrohung"},
        ],
        "trainer": [
            {"lvl": 16, "s": "Zorn der Gerechtigkeit", "p": "MUSS", "n": "Pflicht für Paladin-Aggro"},
            {"lvl": 20, "s": "Weihe (Heilig-Talent)", "p": "MUSS", "n": "AoE-Aggro-Anker"},
            {"lvl": 22, "s": "Aura der Vergeltung", "p": "MUSS", "n": "Reflektierter Heiligschaden = Aggro"},
        ],
    },
    ("Shaman", "healer"): {
        "buildName": "0/5/46 Wiederherstellung (Kettenheilung)",
        "talents": [
            {"t": 3, "i": 1, "n": "Verbesserte Welle der Heilung", "r": 5, "lvl": 10},
            {"t": 3, "i": 2, "n": "Gezeitenfokus", "r": 5, "lvl": 15},
            {"t": 3, "i": 6, "n": "Heilfokus", "r": 5, "lvl": 20},
            {"t": 3, "i": 9, "n": "Heilung der Ahnen", "r": 3, "lvl": 25},
            {"t": 3, "i": 11, "n": "Schnelligkeit der Natur", "r": 1, "lvl": 30},
            {"t": 3, "i": 13, "n": "Läuterung", "r": 5, "lvl": 31},
            {"t": 3, "i": 15, "n": "Totem der Manaflut", "r": 1, "lvl": 40},
        ],
        "rotation": [
            {"lvl": 40, "s": "Kettenheilung (Rang 1 & 3)", "c": "Stärkste Gruppenheilung im Spiel!"},
            {"lvl": 1,  "s": "Welle der Heilung", "c": "Große Tank-Heilung"},
            {"lvl": 20, "s": "Geringe Welle der Heilung", "c": "Schnelle Notfall-Heilung"},
            {"lvl": 32, "s": "Totem des Windzorns / der Manaquelle", "c": "Immer für Gruppe stellen"},
        ],
        "trainer": [
            {"lvl": 1,  "s": "Welle der Heilung", "p": "MUSS", "n": "Grund-Heilung"},
            {"lvl": 20, "s": "Geringe Welle der Heilung & Geisterwolf", "p": "MUSS", "n": "Notfall-Heal & +40% Tempo"},
            {"lvl": 32, "s": "Totem des Windzorns", "p": "MUSS", "n": "Bester Melee-Gruppenbuff"},
            {"lvl": 40, "s": "Kettenheilung", "p": "MUSS", "n": "Raid-Hauptzauber"},
        ],
    },
    ("Shaman", "melee_dps"): {
        "buildName": "0/31/20 Verstärker (Windzorn 2H / 1H)",
        "talents": [
            {"t": 2, "i": 2, "n": "Schild-Spezialisierung / Wissen der Ahnen", "r": 5, "lvl": 10},
            {"t": 2, "i": 4, "n": "Donnernde Stöße", "r": 5, "lvl": 15},
            {"t": 2, "i": 6, "n": "Verbesserter Geisterwolf", "r": 2, "lvl": 20},
            {"t": 2, "i": 8, "n": "Zweihandäxte und -streitkolben", "r": 1, "lvl": 22},
            {"t": 2, "i": 10, "n": "Schlaghagel", "r": 5, "lvl": 25},
            {"t": 2, "i": 13, "n": "Waffenbeherrschung", "r": 5, "lvl": 35},
            {"t": 2, "i": 15, "n": "Sturmschlag", "r": 1, "lvl": 40},
        ],
        "rotation": [
            {"lvl": 30, "s": "Waffe des Windzorns", "c": "Immer auf Hauptwaffe aktiv!"},
            {"lvl": 40, "s": "Sturmschlag", "c": "Auf Cooldown (20s)"},
            {"lvl": 4,  "s": "Erdschock (Rang 1 Interrupt / Max DPS)", "c": "Auf Cooldown / Unterbrechen"},
            {"lvl": 8,  "s": "Blitzschlagschild", "c": "Immer aktiv halten"},
            {"lvl": 32, "s": "Totem des Windzorns / der Erdstärke", "c": "Für Melee-Gruppe stellen"},
        ],
        "trainer": [
            {"lvl": 4,  "s": "Erdschock & Waffe des Felsbeißers", "p": "MUSS", "n": "Interrupt & Früh-DPS"},
            {"lvl": 20, "s": "Geisterwolf", "p": "MUSS", "n": "+40% Lauftempo draußen"},
            {"lvl": 30, "s": "Waffe des Windzorns", "p": "MUSS", "n": "Kern-Schaden"},
            {"lvl": 32, "s": "Totem des Windzorns", "p": "MUSS", "n": "Pflicht in Gruppen"},
        ],
    },
    ("Shaman", "caster_dps"): {
        "buildName": "30/0/21 Elementar / Schnelligkeit der Natur",
        "talents": [
            {"t": 1, "i": 1, "n": "Erschütterung", "r": 5, "lvl": 10},
            {"t": 1, "i": 2, "n": "Konvektion", "r": 5, "lvl": 15},
            {"t": 1, "i": 6, "n": "Elementarfokus", "r": 1, "lvl": 20},
            {"t": 1, "i": 10, "n": "Ruf des Donners", "r": 5, "lvl": 25},
            {"t": 1, "i": 12, "n": "Elementarfuror", "r": 1, "lvl": 30},
            {"t": 1, "i": 14, "n": "Blitzschlagbeherrschung", "r": 5, "lvl": 35},
            {"t": 3, "i": 11, "n": "Schnelligkeit der Natur", "r": 1, "lvl": 56},
        ],
        "rotation": [
            {"lvl": 1,  "s": "Blitzschlag", "c": "Hauptzauber"},
            {"lvl": 32, "s": "Kettenblitzschlag", "c": "Auf Cooldown (bes. 2-3 Ziele)"},
            {"lvl": 4,  "s": "Erdschock / Flammenschock", "c": "Bewegung & Interrupt"},
            {"lvl": 10, "s": "Totem der Verbrennung", "c": "Passiver Extra-Schaden"},
        ],
        "trainer": [
            {"lvl": 1,  "s": "Blitzschlag", "p": "MUSS", "n": "Hauptzauber"},
            {"lvl": 32, "s": "Kettenblitzschlag", "p": "MUSS", "n": "Burst-Kern"},
        ],
    },
}

# ==============================================================================
# CURATED WARCRAFT FOREVER ITEM POOL (Fallback & Immediate Baseline for Lvl 15-60)
# ==============================================================================
# Format: id, name, slot, req_lvl, class_id(2=wpn,4=armor), sub(armor:1=cloth,2=leather,3=mail,4=plate,6=shield; wpn:0=1hAxe,1=2hAxe,2=Bow,4=1hMace,5=2hMace,7=1hSword,8=2hSword,10=Staff,15=Dagger,19=Wand), stats, req_class_mask

def _mk_item(
    iid: int,
    name: str,
    slot: int,
    req_lvl: int,
    class_id: int,
    subclass_id: int,
    stats: Dict[str, float],
    req_class: int = 0,
    unique: bool = False,
    set_id: Optional[str] = None,
) -> Dict[str, Any]:
    full_stats = {k: 0.0 for k in STAT_KEYS}
    for k, v in stats.items():
        if k in full_stats:
            full_stats[k] = float(v)
    if iid in SPECIAL_EFFECTS:
        for k, v in SPECIAL_EFFECTS[iid].items():
            full_stats[k] = full_stats.get(k, 0.0) + v
    resolved_set = set_id or ITEM_TO_CURATED_SET.get(iid)
    return {
        "id": iid,
        "name": name,
        "slot": slot,
        "req_level": req_lvl,
        "item_level": req_lvl + 5,
        "req_class": req_class,
        "class_id": class_id,
        "subclass_id": subclass_id,
        "unique": unique,
        "set_id": resolved_set,
        "stats": full_stats,
        "source": ITEM_SOURCES.get(iid),
    }


SIM_CURATED_ITEMS: List[Dict[str, Any]] = [
    # --- LEVEL 15-25 (DM / WC / SFK / Early Quests) ---
    _mk_item(10399, "Schwärzliche Defiasrüstung", 5, 19, 4, 2, {"str": 4, "agi": 3, "sta": 11, "armor": 90}),
    _mk_item(10400, "Schwärzliche Defiasgamaschen", 7, 18, 4, 2, {"agi": 5, "sta": 4, "armor": 74}),
    _mk_item(10401, "Schwärzliche Defiashandschuhe", 10, 17, 4, 2, {"agi": 4, "sta": 3, "armor": 52}),
    _mk_item(10402, "Schwärzliche Defiasstiefel", 8, 17, 4, 2, {"agi": 4, "sta": 3, "armor": 56}),
    _mk_item(10403, "Schwärzlicher Defiasgürtel", 6, 17, 4, 2, {"str": 3, "agi": 3, "armor": 48}),
    _mk_item(5193,  "Umhang der Bruderschaft", 16, 17, 4, 1, {"agi": 6, "sta": 3, "armor": 21}),
    _mk_item(5200,  "Spießeisen-Harpune", 17, 18, 2, 6, {"str": 6, "sta": 5, "wpn_dps": 18.2}),
    _mk_item(5195,  "Goldflecken-Handschuhe", 10, 18, 4, 1, {"int": 6, "spi": 4, "sp": 5, "armor": 26}),
    _mk_item(7230,  "Smites mächtiger Hammer", 17, 18, 2, 5, {"str": 11, "agi": 4, "wpn_dps": 20.1}),
    _mk_item(2041,  "Tunika von Westfall", 5, 18, 4, 2, {"agi": 11, "sta": 5, "armor": 87}),
    _mk_item(2042,  "Stab von Westfall", 17, 18, 2, 10, {"int": 5, "spi": 11, "sp": 8, "heal": 8, "wpn_dps": 18.0}),
    _mk_item(6505,  "Kreszentischer Stab", 17, 18, 2, 10, {"sta": 7, "int": 7, "spi": 7, "sp": 8, "heal": 8, "wpn_dps": 19.2}),
    _mk_item(6504,  "Flügelklinge", 13, 18, 2, 7, {"agi": 4, "sta": 3, "wpn_dps": 15.1}),
    _mk_item(6473,  "Rüstung des Giftzahns", 5, 18, 4, 2, {"agi": 6, "sta": 7, "armor": 88}),
    _mk_item(6324,  "Roben von Arugal", 5, 24, 4, 1, {"agi": 3, "int": 9, "spi": 10, "sp": 11, "heal": 11, "armor": 47}),
    _mk_item(6220,  "Meteorsplitter", 13, 21, 2, 15, {"agi": 3, "wpn_dps": 16.5, "special_dps_bonus": 4.0}),
    _mk_item(6318,  "Odo's Leystab", 17, 22, 2, 10, {"int": 7, "spi": 9, "sp": 10, "heal": 10, "wpn_dps": 21.0}),
    _mk_item(6320,  "Kommandantenwappen", 14, 22, 4, 6, {"sta": 6, "spi": 3, "armor": 420}),
    _mk_item(6414,  "Siegelring von Silbermond", 11, 18, 4, 0, {"agi": 4, "sta": 3}),
    _mk_item(6463,  "Tiefwasser-Ring", 11, 19, 4, 0, {"int": 4, "spi": 4, "sp": 4, "heal": 4}),
    _mk_item(2933,  "Silberner Langbogen", 15, 18, 2, 2, {"agi": 3, "wpn_dps": 13.8}),
    _mk_item(5198,  "Keks' Rührstab", 15, 18, 2, 19, {"int": 2, "sp": 4, "wpn_dps": 16.0}),

    # --- LEVEL 28-44 (SM / Gnomeregan / RFD / Uldaman / ZF / Class Quests) ---
    _mk_item(6975,  "Wirbelwindaxt", 17, 30, 2, 1, {"str": 15, "sta": 14, "wpn_dps": 35.6}, req_class=1),
    _mk_item(10328, "Scharlachrote Brustplatte", 5, 34, 4, 3, {"str": 11, "sta": 11, "armor": 270}),
    _mk_item(10329, "Scharlachroter Gürtel", 6, 33, 4, 3, {"str": 8, "sta": 7, "armor": 155}),
    _mk_item(10330, "Scharlachrote Gamaschen", 7, 34, 4, 3, {"str": 13, "sta": 12, "armor": 236}),
    _mk_item(10331, "Scharlachrote Stulpen", 10, 34, 4, 3, {"str": 9, "sta": 8, "armor": 170}),
    _mk_item(10332, "Scharlachrote Stiefel", 8, 34, 4, 3, {"str": 9, "sta": 8, "armor": 185}),
    _mk_item(10333, "Scharlachrote Handgelenkschützer", 9, 32, 4, 3, {"str": 6, "sta": 6, "armor": 118}),
    _mk_item(7717,  "Verheerer", 17, 37, 2, 1, {"wpn_dps": 36.1, "special_dps_bonus": 10.0}),
    _mk_item(7719,  "Rasender Berserkerhelm", 1, 37, 4, 3, {"str": 14, "agi": 10, "sta": 8, "crit": 1.0, "armor": 248}),
    _mk_item(7720,  "Weißsträhnes Zylinder", 1, 39, 4, 1, {"int": 20, "spi": 20, "sp": 14, "heal": 22, "armor": 56}),
    _mk_item(7721,  "Hand der Rechtschaffenheit", 13, 39, 2, 4, {"str": 7, "agi": 7, "wpn_dps": 29.4}),
    _mk_item(6802,  "Schwert der Klarheit", 13, 34, 2, 7, {"str": 4, "agi": 6, "wpn_dps": 27.6}),
    _mk_item(6830,  "Kugel von Lorica", 23, 34, 4, 0, {"int": 7, "spi": 7, "sp": 10, "heal": 14}),
    _mk_item(9449,  "Manueller Meuteverprügler", 17, 29, 2, 5, {"str": 16, "agi": 5, "wpn_dps": 29.0}),
    _mk_item(9624,  "Dreifach-Gewebe-Gamaschen", 7, 30, 4, 2, {"agi": 18, "sta": 8, "armor": 112}),
    _mk_item(10775, "Karkassen-Gürtel", 6, 38, 4, 4, {"str": 11, "sta": 12, "armor": 250}),
    _mk_item(10750, "Klingen-Schultern des Scharfrichters", 3, 38, 4, 2, {"agi": 14, "sta": 9, "armor": 108}),
    _mk_item(9418,  "Steinschläger", 17, 44, 2, 5, {"str": 22, "sta": 10, "wpn_dps": 41.8}),
    _mk_item(9379,  "Sang'thraze der Abwehrer", 13, 44, 2, 7, {"str": 5, "sta": 8, "wpn_dps": 34.5}),
    _mk_item(9479,  "Umarmung des Lykaners", 1, 44, 4, 2, {"agi": 17, "sta": 10, "crit": 1.0, "armor": 128}),
    _mk_item(11122, "Karotte am Stiel", 12, 40, 4, 0, {"agi": 2, "sta": 2}),
    _mk_item(10761, "Kaltwut-Dolch", 13, 38, 2, 15, {"agi": 5, "wpn_dps": 28.4}),
    _mk_item(9422,  "Schattenklingen-Bogen", 15, 40, 2, 2, {"agi": 8, "wpn_dps": 29.8}),
    _mk_item(9484,  "Zauberstab von Zul'Farrak", 15, 43, 2, 19, {"int": 4, "sp": 9, "wpn_dps": 38.0}),
    _mk_item(10770, "Mordreshs Schädelschild", 14, 40, 4, 6, {"sta": 12, "defense": 5, "armor": 1280}),
    _mk_item(10772, "Glühende Runenkette", 2, 40, 4, 0, {"int": 9, "spi": 9, "sp": 11, "heal": 14}),
    _mk_item(10776, "Silbermond-Amulett", 2, 40, 4, 0, {"str": 8, "agi": 8, "sta": 6}),
    _mk_item(10777, "Ring des Blutritters", 11, 40, 4, 0, {"str": 7, "agi": 7, "sta": 5}),
    _mk_item(10778, "Siegel des Magiers", 11, 40, 4, 0, {"int": 8, "spi": 6, "sp": 10, "heal": 10}),

    # --- LEVEL 48-60 PRE-BIS & SETS (Maraudon, BRD, UBRS, Strat, Scholo, DM, Craft) ---
    _mk_item(8345,  "Wolfs头-Helm", 1, 40, 4, 2, {"spi": 10, "special_dps_bonus": 34.0, "armor": 116}, req_class=1024),
    _mk_item(17780, "Klinge der ewigen Dunkelheit / Thrash Blade", 13, 45, 2, 7, {"wpn_dps": 36.7, "special_dps_bonus": 14.0}),
    _mk_item(17713, "Schwarzmantelring", 11, 49, 4, 0, {"agi": 6, "ap": 20, "hit": 1.0}, unique=True),
    _mk_item(19120, "Rune des Wachhauptmanns", 12, 51, 4, 0, {"ap": 20, "hit": 1.0}, unique=True),
    _mk_item(15062, "Teufelssauriergamaschen", 7, 55, 4, 2, {"sta": 12, "ap": 46, "crit": 1.0, "armor": 148}),
    _mk_item(15063, "Teufelssaurierstulpen", 10, 53, 4, 2, {"sta": 9, "ap": 28, "crit": 1.0, "armor": 103}),
    # Non-set high raw-stat alternatives at Lvl 55-58 (so Devilsaur 2pc +2% Hit demonstrably beats them!)
    _mk_item(13398, "Stiefel der Schattenflamme-Alt / Blademaster Leggings", 7, 56, 4, 2, {"agi": 18, "sta": 14, "ap": 20, "armor": 152}),
    _mk_item(13405, "Stulpen der Knochenbrecher", 10, 55, 4, 2, {"agi": 16, "sta": 10, "ap": 14, "armor": 106}),
    _mk_item(19682, "Blutrebenweste", 5, 60, 4, 1, {"int": 13, "sp": 27, "hit": 2.0, "armor": 92}),
    _mk_item(19683, "Blutrebengamaschen", 7, 60, 4, 1, {"int": 6, "sp": 37, "hit": 1.0, "armor": 80}),
    _mk_item(19684, "Blutrebenstiefel", 8, 60, 4, 1, {"sp": 19, "hit": 1.0, "armor": 63}),
    _mk_item(11815, "Hand der Gerechtigkeit", 12, 53, 4, 0, {"ap": 20}, unique=True),
    _mk_item(11726, "Wilde Gladiatorenkette", 5, 52, 4, 3, {"str": 13, "agi": 14, "sta": 13, "crit": 2.0, "armor": 369}),
    _mk_item(11684, "Eisenfeind", 13, 55, 2, 4, {"wpn_dps": 47.7}),
    _mk_item(11782, "Bael'Gars Brustplatte", 5, 53, 4, 4, {"sta": 22, "defense": 10, "armor": 760}),
    _mk_item(12940, "Dal'Rends hochheilige Attacke", 21, 58, 2, 7, {"str": 4, "crit": 1.0, "wpn_dps": 41.4}, unique=True),
    _mk_item(12939, "Dal'Rends Stammeswächter", 22, 58, 2, 7, {"defense": 7, "armor": 100, "wpn_dps": 37.5}, unique=True),
    _mk_item(12930, "Dornholzrohr", 12, 55, 4, 0, {"sp": 29, "heal": 29}, unique=True),
    _mk_item(12927, "Truestrike-Schultern", 3, 55, 4, 2, {"ap": 24, "hit": 2.0, "armor": 129}),
    _mk_item(13965, "Schwarzfausts Breite", 12, 55, 4, 0, {"crit": 2.0}, unique=True),
    _mk_item(13404, "Maske der Unverziehenen", 1, 52, 4, 2, {"sta": 12, "hit": 2.0, "crit": 1.0, "armor": 123}),
    _mk_item(13346, "Roben der Erhabenen", 5, 58, 4, 1, {"int": 5, "spi": 11, "heal": 68, "armor": 84}),
    _mk_item(13353, "Buch der Toten / Ramsteins Blitzbolzen", 12, 58, 4, 0, {"sta": 15, "defense": 6, "armor": 120}, unique=True),
    _mk_item(13968, "Auge der Bestie", 12, 55, 4, 0, {"crit": 2.0, "sp": 12}, unique=True),
    _mk_item(13952, "Eisenschuppen-Stulpen", 10, 57, 4, 4, {"str": 14, "sta": 15, "defense": 7, "armor": 440}),
    _mk_item(12640, "Löwenherzhelm", 1, 56, 4, 4, {"str": 18, "hit": 2.0, "crit": 2.0, "armor": 565}),
    _mk_item(14551, "Klingenmeister-Handschuhe", 10, 44, 4, 3, {"armor": 201}),
    _mk_item(18523, "Glänzender Stein des Lichts", 23, 58, 4, 0, {"int": 11, "spi": 10, "heal": 33}),
    _mk_item(18500, "Tarnkappenring", 11, 58, 4, 0, {"agi": 15, "hit": 1.0}, unique=True),
    _mk_item(18323, "Satyrbogen", 15, 54, 2, 2, {"agi": 3, "hit": 1.0, "wpn_dps": 36.5}),
    _mk_item(18338, "Zauberstab der Biting Cold", 15, 57, 2, 19, {"sp": 16, "wpn_dps": 65.0}),
    _mk_item(18404, "Onyxiazahn-Anhänger", 2, 60, 4, 0, {"agi": 12, "sta": 9, "hit": 1.0, "crit": 1.0}),
    _mk_item(18814, "Halsreif des Feuerlords", 2, 60, 4, 0, {"int": 7, "sta": 7, "sp": 34, "heal": 34}),
    _mk_item(13397, "Steinhaut-Gargoyle-Umhang", 16, 56, 4, 1, {"str": 7, "agi": 8, "sta": 14, "armor": 43}),
    _mk_item(13386, "Archivarumhang", 16, 56, 4, 1, {"int": 7, "spi": 7, "sp": 18, "heal": 24, "armor": 40}),
    _mk_item(13956, "Kralle des Schwarzfels-Gürtels", 6, 56, 4, 4, {"str": 16, "sta": 14, "crit": 1.0, "armor": 410}),
    _mk_item(14611, "Blutketten-Armschienen", 9, 55, 4, 3, {"str": 10, "agi": 10, "sta": 8, "hit": 1.0, "armor": 175}),
    _mk_item(13409, "Trauerweiden-Armschienen", 9, 56, 4, 1, {"int": 10, "spi": 8, "sp": 16, "heal": 24, "armor": 38}),
    _mk_item(14616, "Blutketten-Stiefel", 8, 55, 4, 3, {"str": 12, "agi": 12, "sta": 10, "crit": 1.0, "armor": 270}),
    _mk_item(13369, "Feuerschreiter-Stiefel", 8, 57, 4, 4, {"str": 14, "sta": 16, "defense": 6, "armor": 490}),
    _mk_item(18389, "Umhang des Kosmos", 16, 58, 4, 1, {"int": 10, "sp": 14, "crit": 1.0, "armor": 44}),

    # --- LEVEL 60 RAIDS (MC / Onyxia / BWL) ---
    _mk_item(18821, "Schnellschlagring", 11, 60, 4, 0, {"str": 5, "sta": 8, "ap": 30, "crit": 1.0}, unique=True),
    _mk_item(19138, "Band von Sulfuras / Accuria", 11, 60, 4, 0, {"agi": 16, "sta": 10, "hit": 2.0}, unique=True),
    _mk_item(18803, "Finkles Lavabagger / Stab der Dominanz", 17, 60, 2, 10, {"int": 37, "sta": 16, "spi": 14, "sp": 40, "heal": 40, "crit": 1.0, "wpn_dps": 51.0}),
    _mk_item(19140, "Kauterisierendes Band", 11, 60, 4, 0, {"int": 12, "sta": 9, "heal": 46}, unique=True),
    _mk_item(18820, "Talisman der ephemeren Macht", 12, 60, 4, 0, {"sp": 35, "heal": 35}, unique=True),
    _mk_item(19379, "Neltharions Träne", 12, 60, 4, 0, {"sp": 44, "hit": 2.0}, unique=True),
    _mk_item(19406, "Drachenzahn-Talisman", 12, 60, 4, 0, {"ap": 56, "hit": 2.0}, unique=True),
    _mk_item(19395, "Verjüngender Edelstein", 12, 60, 4, 0, {"heal": 66, "spi": 12}, unique=True),
    _mk_item(19363, "Crul'shorukh, Schneide des Chaos", 13, 60, 2, 0, {"sta": 13, "ap": 36, "wpn_dps": 58.9}, unique=True),
    _mk_item(19352, "Chromatisch gehärtetes Schwert", 13, 60, 2, 7, {"str": 14, "agi": 14, "sta": 7, "wpn_dps": 56.5}, unique=True),
    _mk_item(19375, "Mish'undare, Reif des Gedankenschinders", 1, 60, 4, 1, {"int": 24, "sta": 15, "spi": 9, "sp": 35, "crit": 2.0, "armor": 93}),
    _mk_item(19349, "Elementiumverstärktes Bollwerk", 14, 60, 4, 6, {"sta": 22, "defense": 10, "armor": 2893}),
    _mk_item(19361, "Ashjre'thul, Armbrust der Pein", 15, 60, 2, 18, {"sta": 7, "ap": 36, "wpn_dps": 47.4}),
    _mk_item(19364, "Ashkandi, Großschwert der Bruderschaft", 17, 60, 2, 8, {"sta": 33, "ap": 86, "wpn_dps": 83.2}),
    _mk_item(19358, "Drachenzermalmer", 17, 60, 2, 5, {"str": 27, "sta": 22, "feral_ap": 280, "wpn_dps": 72.0}),
    # Tier 1 / Tier 2 key pieces (activates set bonuses!)
    _mk_item(16963, "Helm des Zorns", 1, 60, 4, 4, {"str": 17, "sta": 40, "defense": 11, "armor": 696}, req_class=1),
    _mk_item(16961, "Schulterstücke des Zorns", 3, 60, 4, 4, {"str": 13, "sta": 27, "defense": 7, "armor": 642}, req_class=1),
    _mk_item(16966, "Brustplatte des Zorns", 5, 60, 4, 4, {"str": 17, "sta": 40, "defense": 11, "armor": 857}, req_class=1),
    _mk_item(16908, "Blutfangkapuze", 1, 60, 4, 2, {"str": 10, "agi": 27, "sta": 24, "crit": 1.0, "armor": 190}, req_class=8),
    _mk_item(16832, "Blutfangschulterstücke", 3, 60, 4, 2, {"agi": 25, "sta": 17, "armor": 176}, req_class=8),
    _mk_item(16905, "Blutfangbrustharnisch", 5, 60, 4, 2, {"str": 12, "agi": 26, "sta": 17, "hit": 2.0, "crit": 1.0, "armor": 234}, req_class=8),
    _mk_item(16914, "Krone des Netherwinds", 1, 60, 4, 1, {"int": 26, "sta": 16, "spi": 7, "sp": 32, "armor": 89}, req_class=128),
    _mk_item(16917, "Mantel des Netherwinds", 3, 60, 4, 1, {"int": 13, "sta": 12, "spi": 12, "sp": 21, "armor": 82}, req_class=128),
    _mk_item(16916, "Roben des Netherwinds", 5, 60, 4, 1, {"int": 26, "sta": 16, "spi": 8, "sp": 32, "crit": 1.0, "armor": 110}, req_class=128),
]


# ==============================================================================
# LEVEL-AWARE RULES & TOOLTIP PARSING (Forever_Cache.json + Dynamic Sets)
# ==============================================================================

def get_allowed_armor(wow_class: str, level: int) -> List[int]:
    if wow_class in ("Warrior", "Paladin"):
        return [1, 2, 3, 4] if level >= 40 else [1, 2, 3]
    if wow_class in ("Hunter", "Shaman"):
        return [1, 2, 3] if level >= 40 else [1, 2]
    if wow_class in ("Rogue", "Druid"):
        return [1, 2]
    return [1]


def can_dual_wield(wow_class: str, level: int) -> bool:
    if wow_class == "Rogue":
        return level >= 10
    if wow_class in ("Warrior", "Hunter"):
        return level >= 20
    return False


def parse_stats_from_text(text: str, *, include_school_sp: bool = False) -> Dict[str, Any]:
    """Parse Warcraft Forever 1.60.1 stats from plain text (base item OR single set-bonus line)."""
    def find_sum(pattern: str) -> float:
        total = 0.0
        for m in re.findall(pattern, text, re.IGNORECASE):
            val = m if isinstance(m, str) else next((x for x in m if x), "")
            if val:
                total += float(val.replace(",", ""))
        return total

    # Strip temporary Use:/Chance-on-hit buffs before reading permanent passive stats;
    # convert bounded Use: combat buffs into uptime-weighted equivalent stats separately.
    use_bonus_ap = 0.0
    use_bonus_sp = 0.0
    use_bonus_heal = 0.0
    use_bonus_haste = 0.0
    use_bonus_dps = 0.0
    for m_use in re.finditer(r"Use:\s*([^\n]+?)(?:\((\d+)\s*(Min|Sec)\s*Cooldown\))", text, re.IGNORECASE):
        utxt = m_use.group(1)
        cd_val = float(m_use.group(2))
        cd_sec = cd_val * 60.0 if m_use.group(3).lower().startswith("m") else max(15.0, cd_val)
        dur_m = re.search(r"for\s+(\d+)\s*sec", utxt, re.IGNORECASE)
        if dur_m:
            dur_sec = float(dur_m.group(1))
            uptime = min(0.65, max(0.03, dur_sec / max(dur_sec, cd_sec)))
            m_ap = re.search(r"(?:Increases\s+(?:your\s+)?(?:melee\s+and\s+ranged\s+)?Attack Power\s+by|\+)\s*(\d+)\s*(?:Attack Power)?", utxt, re.IGNORECASE)
            if m_ap and "attack power" in utxt.lower():
                use_bonus_ap += float(m_ap.group(1)) * uptime
            m_sp = re.search(r"damage and healing done by magical spells and effects by up to\s+(\d+)", utxt, re.IGNORECASE)
            if m_sp:
                use_bonus_sp += float(m_sp.group(1)) * uptime
                use_bonus_heal += float(m_sp.group(1)) * uptime
            m_hl = re.search(r"healing done by (?:spells and effects by )?up to\s+(\d+)", utxt, re.IGNORECASE)
            if m_hl:
                use_bonus_heal += float(m_hl.group(1)) * uptime
            m_hs = re.search(r"(?:attack speed|casting speed)[^0-9]{0,20}(\d+(?:\.\d+)?)%", utxt, re.IGNORECASE)
            if m_hs:
                use_bonus_haste += float(m_hs.group(1)) * uptime
            if "absorbs" in utxt.lower():
                use_bonus_dps += 1.5

    # Remove Use: and Chance on hit: segments so temporary durations don't inflate permanent stats
    passive = re.sub(r"Use:\s*[^.]+\.(?:\s*\([^)]*Cooldown\))?", " ", text, flags=re.IGNORECASE)
    passive = re.sub(r"Chance on hit:\s*[^.]+\.", " ", passive, flags=re.IGNORECASE)
    passive = re.sub(r"(?:(?!Equip:|Use:)[^.])*for\s+\d+\s+sec\.?", " ", passive, flags=re.IGNORECASE)

    stats: Dict[str, Any] = {k: 0.0 for k in STAT_KEYS}
    stats["str"] = find_sum(r"\+(\d+)\s+Strength") + find_sum(r"Increased Strength \+(\d+)")
    stats["agi"] = find_sum(r"\+(\d+)\s+Agility") + find_sum(r"Increased Agility \+(\d+)")
    stats["sta"] = find_sum(r"\+(\d+)\s+Stamina") + find_sum(r"Increased Stamina \+(\d+)")
    stats["int"] = find_sum(r"\+(\d+)\s+Intellect") + find_sum(r"Increased Intellect \+(\d+)")
    stats["spi"] = find_sum(r"\+(\d+)\s+Spirit") + find_sum(r"Increased Spirit \+(\d+)")

    # Parse passive stats from cleaned passive text
    def find_passive(pattern: str) -> float:
        total = 0.0
        for m in re.findall(pattern, passive, re.IGNORECASE):
            val = m if isinstance(m, str) else next((x for x in m if x), "")
            if val:
                total += float(val.replace(",", ""))
        return total

    stats["armor"] = find_passive(r"\+?(\d+)\s+Armor")
    stats["defense"] = find_passive(r"(?:Increased Defense \+|Increases defense rating by )(\d+(?:,\d+)?)")
    stats["ap"] = (
        find_passive(r"\+(\d+)\s+Attack Power(?! in Cat| against)")
        + find_passive(r"\+(\d+)\s+ranged Attack Power")
        + find_passive(r"Increases (?:your )?(?:melee and ranged )?attack power by (\d+)")
        + use_bonus_ap
    )
    stats["feral_ap"] = find_passive(r"\+(\d+)\s+Attack Power in Cat, Bear")
    stats["crit"] = find_passive(r"chance to get a critical strike(?: with (?:spells|melee attacks))? by (\d+(?:\.\d+)?)%")
    stats["hit"] = (
        find_passive(r"chance to hit(?: with (?:spells|ranged weapons))? by (\d+(?:\.\d+)?)%")
    )
    stats["haste"] = (
        find_passive(r"attack speed(?: and casting speed)? by (\d+(?:\.\d+)?)%")
        + find_passive(r"casting speed by (\d+(?:\.\d+)?)%")
        + use_bonus_haste
    )
    # Prevent double-counting when tooltip reads "attack speed and casting speed by N%"
    both_haste = find_passive(r"attack speed and casting speed by (\d+(?:\.\d+)?)%")
    if both_haste > 0:
        stats["haste"] = max(both_haste, stats["haste"] - both_haste)

    stats["expertise"] = find_passive(r"Reduces chance to be Dodged or Parried by (\d+(?:\.\d+)?)%")
    stats["mp5"] = find_passive(r"Restores \+?(\d+)\s+mana per 5 sec")
    dodge = find_passive(r"chance to Dodge an attack by (\d+(?:\.\d+)?)%")
    parry = find_passive(r"chance to Parry an attack by (\d+(?:\.\d+)?)%")
    block = find_passive(r"chance to Block attacks with a shield by (\d+(?:\.\d+)?)%")
    stats["avoidance"] = dodge + parry + (block * 0.45)

    wpn_skill = find_passive(r"Increased (?:Swords|Axes|Daggers|Maces|Two-Handed Swords|Two-Handed Axes|Two-Handed Maces|Bows|Guns|Crossbows) \+(\d+)")
    wpn_dmg = find_passive(r"\+(\d+)\s+Weapon Damage")
    spell_pen = find_passive(r"Your spells pierce (\d+)\s+Magical Resistance")
    stats["special_dps_bonus"] = use_bonus_dps + (wpn_skill * 2.8) + (spell_pen * 0.12)

    all_sp = find_passive(r"Increases damage and healing done by magical spells and effects by up to (\d+)")
    dmg_only_sp = find_passive(r"Increases damage done by magical spells and effects by up to (\d+)")
    split_sp = find_passive(r"and damage done by up to (\d+) for all magical spells")
    stats["sp"] = all_sp + dmg_only_sp + split_sp + use_bonus_sp
    stats["heal"] = (
        find_passive(r"Increases healing done by (?:magical )?(?:spells and effects by )?up to (\d+)")
        + all_sp
        + use_bonus_heal
    )

    dps_match = re.search(r"\((\d+(?:\.\d+)?)\s+damage per second\)", passive, re.IGNORECASE)
    if dps_match:
        stats["wpn_dps"] = float(dps_match.group(1))
    if wpn_dmg > 0:
        stats["wpn_dps"] += wpn_dmg * 0.55

    if include_school_sp:
        school_sp: Dict[str, float] = {}
        for sch in ("Shadow", "Frost", "Fire", "Arcane", "Holy", "Nature"):
            val = find_passive(rf"Increases damage done by {sch} spells and effects by up to (\d+)")
            if val > 0:
                school_sp[sch.lower()] = val
        stats["_school_sp"] = school_sp

    return stats


def parse_set_info_from_tooltip(html: str) -> Tuple[Optional[str], Optional[str], List[int], List[Tuple[int, Dict[str, float], str]]]:
    """Extract set slug, display name, member item IDs, and '(N) Set : ...' bonuses from Forever_Cache tooltipHtml."""
    if not html or ("item-set=" not in html and "Set" not in html):
        return None, None, [], []

    set_id_num: Optional[str] = None
    set_name: Optional[str] = None
    m_hdr = re.search(r'item-set=(-?\d+)/[^"]*"[^>]*>([^<]+)</a>', html, re.IGNORECASE)
    if m_hdr:
        set_id_num = m_hdr.group(1)
        set_name = re.sub(r"\s+", " ", m_hdr.group(2)).strip()

    member_ids = [int(x) for x in re.findall(r"<!--si(\d+)", html)]

    bonuses: List[Tuple[int, Dict[str, float], str]] = []
    seen_bonus: Set[Tuple[int, str]] = set()
    # Warcraft Forever HTML: <span>(2) Set : <a href="...">Bonus text.</a></span>
    for m_bon in re.finditer(r"\((\d+)\)\s*Set\s*:\s*(?:<a[^>]*>)?([^<]+)(?:</a>)?", html, re.IGNORECASE):
        cnt = int(m_bon.group(1))
        desc = re.sub(r"&nbsp;", " ", m_bon.group(2))
        desc = re.sub(r"\s+", " ", desc).strip()
        if not desc or (cnt, desc) in seen_bonus:
            continue
        seen_bonus.add((cnt, desc))
        st = parse_stats_from_text(desc, include_school_sp=False)
        nonzero = {k: round(float(v), 2) for k, v in st.items() if k in STAT_INDEX and float(v) > 0}
        # Capture non-numeric Warcraft Forever ability-modifier / proc / cooldown set bonuses
        if not nonzero:
            dl = desc.lower()
            if any(
                tok in dl
                for tok in (
                    "damage", "healing", "heal", "cooldown", "critical", "chance",
                    "energize", "bleed", "spell", "attack", "threat", "armor",
                    "mana", "rage", "energy", "duration", "stack", "increase",
                    "reduce", "proc", "trigger", "stance", "shield", "absorb",
                )
            ):
                scaled = 5.0 if cnt <= 2 else (8.0 if cnt <= 4 else (12.0 if cnt <= 6 else 16.0))
                nonzero = {"special_dps_bonus": scaled}
        if nonzero:
            bonuses.append((cnt, nonzero, f"({cnt}) {desc[:52]}"))

    if not set_name:
        return None, None, member_ids, bonuses
    slug = (
        f"set_{set_id_num}_" + re.sub(r"[^a-z0-9]+", "_", set_name.lower()).strip("_")[:22]
        if set_id_num
        else "set_" + re.sub(r"[^a-z0-9]+", "_", set_name.lower()).strip("_")[:28]
    )
    return slug, set_name, member_ids, bonuses


def parse_req_class_mask(html: str) -> int:
    text = re.sub(r"<[^>]+>", " ", html or "")
    m = re.search(r"Classes:\s*([A-Za-z,\s]+?)(?:Requires|Equip:|Use:|Set\s*:|$)", text)
    if not m:
        return 0
    mask = 0
    for cls_name, bit in CLASS_MASKS.items():
        if cls_name in m.group(1):
            mask |= bit
    return mask


def _extract_source_from_forever_entry(raw: Dict[str, Any], tooltip: str, item_id: int) -> Optional[Dict[str, Any]]:
    """Build compact source metadata from curated ITEM_SOURCES or Forever_Cache fields/tooltip."""
    curated = ITEM_SOURCES.get(item_id)
    if curated:
        return curated
    dropped_m = re.search(r"whtt-droppedby[^>]*>Dropped by:\s*([^<]+)<", tooltip, re.IGNORECASE)
    chance_m = re.search(r"whtt-dropchance[^>]*>Drop Chance:\s*([^<]+)<", tooltip, re.IGNORECASE)
    bosses = raw.get("bossNames") or []
    labels = raw.get("sourceLabels") or []
    if dropped_m:
        lbl = f"Drop: {dropped_m.group(1).strip()}"
        if chance_m:
            lbl += f" ({chance_m.group(1).strip()})"
        return {"t": "drop", "label": lbl}
    if bosses:
        return {"t": "boss", "label": f"Boss: {bosses[0]}"}
    if labels:
        clean = [str(x) for x in labels if str(x).lower() != "unknown source"]
        if clean:
            return {"t": "src", "label": " / ".join(clean[:2])}
    return None


def _resolve_cache_path(cache_path: Optional[Path]) -> Path:
    if cache_path is not None:
        return cache_path
    script_dir = Path(__file__).resolve().parent
    candidates = [
        Path("Forever_Cache.json"),
        script_dir / ".wowhead_cache" / "Forever_Cache.json",
        script_dir / "Forever_Cache.json",
    ]
    for c in candidates:
        if c.is_file():
            return c
    return script_dir / ".wowhead_cache" / "Forever_Cache.json"


def ensure_forever_cache(
    cache_path: Optional[Path] = None,
    allow_download: bool = True,
    force_refresh: bool = False,
    timeout: float = 25.0,
    sync_state: Optional[Any] = None,
    opener: Optional[Any] = None,
    log_fn=None,
) -> Tuple[Path, bool, str]:
    """Ensure Forever_Cache.json exists and verify via ETag/Last-Modified/SHA-256 if remote changed."""
    target_file = _resolve_cache_path(cache_path)
    if not allow_download:
        return target_file, False, "offline"

    try:
        import sys as _sys

        script_dir = str(Path(__file__).resolve().parent)
        if script_dir not in _sys.path:
            _sys.path.insert(0, script_dir)
        import sync_manager as _sm  # type: ignore

        state = sync_state or _sm.SyncState(target_file.parent)
        raw, changed, status = _sm.smart_fetch_bytes(
            url=FOREVER_CACHE_URL,
            cache_path=target_file,
            state=state,
            user_agent="PluribusDB/2.3",
            timeout=timeout,
            opener=opener,
            force_refresh=force_refresh,
            log_fn=log_fn,
            label="Forever_Cache.json (Warcraft Forever Items)",
        )
        if raw is not None:
            return target_file, changed, status
        return target_file, False, status
    except Exception:
        # Fallback if sync_manager is unavailable
        if target_file.is_file() and not force_refresh:
            return target_file, False, "cached"
        try:
            if log_fn:
                log_fn(f"[GearSim] Lade Forever_Cache.json herunter ({FOREVER_CACHE_URL})...")
            req = urllib.request.Request(FOREVER_CACHE_URL, headers={"User-Agent": "PluribusDB/2.3"})
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                data = resp.read()
            target_file.parent.mkdir(parents=True, exist_ok=True)
            target_file.write_bytes(data)
            return target_file, True, "downloaded"
        except Exception as exc:
            if log_fn:
                log_fn(f"[GearSim] Download fehlgeschlagen ({exc}); nutze kuratierten Warcraft Forever Item-Pool.")
            return target_file, False, "failed"


def load_simulation_pool(
    cache_path: Optional[Path] = None,
    allow_download: bool = True,
    timeout: float = 25.0,
    log_fn=None,
    force_refresh: bool = False,
    sync_state: Optional[Any] = None,
    opener: Optional[Any] = None,
) -> Tuple[List[Dict[str, Any]], Dict[str, Dict[str, Any]]]:
    """Load Forever_Cache.json (verified via ETag/SHA-256 diff unless disabled) merged with curated Warcraft Forever items & sets."""
    sets_registry: Dict[str, Dict[str, Any]] = {
        sid: {
            "name": sdef["name"],
            "items": list(sdef["items"]),
            "bonuses": list(sdef["bonuses"]),
        }
        for sid, sdef in SIM_CLASSIC_SETS.items()
    }

    target_file, _, _ = ensure_forever_cache(
        cache_path=cache_path,
        allow_download=allow_download,
        force_refresh=force_refresh,
        timeout=timeout,
        sync_state=sync_state,
        opener=opener,
        log_fn=log_fn,
    )
    raw_items: Optional[List[Dict[str, Any]]] = None

    if target_file.is_file():
        try:
            raw_items = json.loads(target_file.read_text(encoding="utf-8"))
        except Exception as exc:
            if log_fn:
                log_fn(f"[GearSim] Warnung: Konnte {target_file} nicht lesen ({exc}); nutze kuratierten Pool.")

    by_id: Dict[int, Dict[str, Any]] = {}
    for it in SIM_CURATED_ITEMS:
        st_full = {k: float(it["stats"].get(k, 0.0)) for k in STAT_KEYS}
        cp = dict(it)
        cp["stats"] = st_full
        cp["school_sp"] = {}
        by_id[it["id"]] = cp

    if raw_items:
        skipped = 0
        loaded = 0
        dynamic_sets_added = 0
        for raw in raw_items:
            item_id = int(raw.get("itemId", 0) or 0)
            if item_id <= 0:
                continue
            name = str(raw.get("name") or f"Item {item_id}")
            tooltip = str(raw.get("tooltipHtml") or "")
            if (
                item_id in UNOBTAINABLE_GM_IDS
                or "[TMP]" in name
                or "[PH]" in name
                or "Testing" in name
                or re.match(r"^\d+\s+(Green|Blue|Epic)\s+", name)
                or 'class="q6"' in tooltip
                or "&lt;Random enchantment&gt;" in tooltip
            ):
                skipped += 1
                continue

            slot_match = re.search(r'<table width="100%"><tr><td>([^<]+)</td>', tooltip)
            if not slot_match:
                continue
            slot_id = SLOT_NAME_TO_ID.get(slot_match.group(1).strip(), 0)
            if slot_id == 0:
                continue

            sc_match = re.search(r"<!--scstart(\d+):(-?\d+)-->", tooltip)
            class_id = int(sc_match.group(1)) if sc_match else 4
            subclass_id = int(sc_match.group(2)) if sc_match else 0
            if class_id == 4 and subclass_id == 6:
                slot_id = 14

            ilvl_match = re.search(r"<!--ilvl-->(\d+)", tooltip)
            rlvl_match = re.search(r"<!--rlvl-->(\d+)", tooltip)
            item_level = int(ilvl_match.group(1)) if ilvl_match else 1
            req_level = int(rlvl_match.group(1)) if rlvl_match else 1

            # CRITICAL: Strip the set-bonus section BEFORE parsing individual item base stats
            # so 2pc/4pc/6pc set bonuses are NEVER baked into a single worn item!
            base_html = tooltip
            set_idx = tooltip.find("item-set=")
            if set_idx != -1:
                cut = tooltip.rfind("<br", 0, set_idx)
                base_html = tooltip[: cut if cut != -1 else set_idx]
            else:
                set_m = re.search(r"\(\d+\)\s*Set\s*:", tooltip, re.IGNORECASE)
                if set_m:
                    base_html = tooltip[: set_m.start()]

            plain = re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", re.sub(r"<!--.*?-->", "", base_html)))
            parsed = parse_stats_from_text(plain, include_school_sp=True)
            school_sp = parsed.pop("_school_sp", {}) or {}
            stats: Dict[str, float] = {k: float(parsed.get(k, 0.0)) for k in STAT_KEYS}
            # Block unobtainable GM/test outlier items with Unknown source and impossible stats
            src_labels_raw = raw.get("sourceLabels") or []
            if (
                (not src_labels_raw or src_labels_raw == ["Unknown source"])
                and item_id not in ITEM_SOURCES
                and (stats["crit"] >= 10.0 or stats["haste"] >= 10.0 or stats["hit"] >= 10.0)
            ):
                skipped += 1
                continue
            if item_id in SPECIAL_EFFECTS:
                for k, v in SPECIAL_EFFECTS[item_id].items():
                    if k in STAT_INDEX:
                        stats[k] = stats.get(k, 0.0) + float(v)

            set_id = ITEM_TO_CURATED_SET.get(item_id)
            slug, sname, member_ids, sbonuses = parse_set_info_from_tooltip(tooltip)
            if set_id:
                # Preserve curated set ID, but enrich missing bonuses/members if Forever updated the set
                if item_id not in sets_registry[set_id]["items"]:
                    sets_registry[set_id]["items"].append(item_id)
            elif slug and sname and sbonuses:
                if slug not in sets_registry:
                    sets_registry[slug] = {"name": sname, "items": list(member_ids), "bonuses": sbonuses}
                    dynamic_sets_added += 1
                else:
                    if len(sbonuses) > len(sets_registry[slug]["bonuses"]):
                        sets_registry[slug]["bonuses"] = sbonuses
                if item_id not in sets_registry[slug]["items"]:
                    sets_registry[slug]["items"].append(item_id)
                set_id = slug

            by_id[item_id] = {
                "id": item_id,
                "name": name,
                "slot": slot_id,
                "req_level": req_level,
                "item_level": item_level,
                "req_class": parse_req_class_mask(base_html),
                "class_id": class_id,
                "subclass_id": subclass_id,
                "unique": "Unique" in base_html,
                "set_id": set_id,
                "stats": stats,
                "school_sp": school_sp,
                "source": _extract_source_from_forever_entry(raw, tooltip, item_id),
            }
            loaded += 1
        if log_fn:
            log_fn(
                f"[GearSim] {loaded:,} Forever-Cache-Items + {len(sets_registry):,} Sets geladen "
                f"(+{dynamic_sets_added:,} dynamische Forever-Sets, {skipped:,} übersprungen)."
            )
    else:
        if log_fn:
            log_fn(
                f"[GearSim] Offline-Modus: {len(by_id)} kuratierte Warcraft Forever Items + {len(sets_registry)} Sets geladen."
            )

    return list(by_id.values()), sets_registry


# ==============================================================================
# LEVEL-SCALED TALENTS & STAT WEIGHTS
# ==============================================================================

def get_heuristic_weights(wow_class: str, role: str) -> Dict[str, float]:
    w = {k: 0.0 for k in STAT_KEYS}
    if role == "melee_dps":
        if wow_class == "Druid":
            w.update({"str": 2.4, "agi": 1.6, "ap": 1.0, "feral_ap": 1.0, "crit": 26.0, "hit": 30.0, "haste": 20.0, "expertise": 26.0, "special_dps_bonus": 12.0})
        elif wow_class == "Warrior":
            w.update({"str": 2.1, "agi": 1.3, "ap": 1.0, "crit": 28.0, "hit": 32.0, "haste": 22.0, "expertise": 28.0, "wpn_dps": 15.0, "oh_dps": 9.0, "special_dps_bonus": 12.0})
        else:
            w.update({"str": 1.2, "agi": 1.9, "ap": 1.0, "crit": 28.0, "hit": 30.0, "haste": 20.0, "expertise": 26.0, "wpn_dps": 15.0, "oh_dps": 9.5, "special_dps_bonus": 12.0})
    elif role == "ranged_dps":
        w.update({"agi": 2.2, "ap": 1.0, "crit": 30.0, "hit": 32.0, "haste": 18.0, "wpn_dps": 18.0, "special_dps_bonus": 12.0})
    elif role == "caster_dps":
        w.update({"int": 0.45, "crit": 13.0, "hit": 16.0, "sp": 1.0, "haste": 15.0, "mp5": 0.9, "special_dps_bonus": 10.0})
    elif role == "healer":
        w.update({"int": 0.85, "spi": 0.95, "crit": 8.0, "heal": 1.0, "sp": 0.15, "haste": 11.0, "mp5": 2.8, "special_dps_bonus": 6.0})
    elif role == "tank":
        w.update({"sta": 2.8, "armor": 0.16, "defense": 4.2, "avoidance": 14.0, "agi": 1.6, "str": 1.2, "hit": 20.0, "expertise": 20.0, "wpn_dps": 4.0, "special_dps_bonus": 8.0})
    return w


def get_level_scaled_talent_presets(wow_class: str, role: str, level: int) -> List[Dict[str, Any]]:
    """Return talent presets strictly scaled to talent points unlockable at `level` (max(0, level - 9))."""
    pts = max(0, level - 9)
    frac = min(1.0, pts / 51.0)

    def scale_tree(base: Dict[str, Any]) -> Dict[str, Any]:
        t = dict(base)
        t["points_spent"] = pts
        t["dmg_mult"] = 1.0 + (base.get("dmg_mult", 1.0) - 1.0) * frac
        t["str_mult"] = 1.0 + (base.get("str_mult", 1.0) - 1.0) * frac
        t["bonus_crit"] = base.get("bonus_crit", 0.0) * frac
        t["bonus_hit"] = base.get("bonus_hit", 0.0) * frac
        t["flurry"] = base.get("flurry", 0.0) * (1.0 if level >= 36 else 0.0)
        t["oh_mult"] = 0.50 + (base.get("oh_mult", 0.50) - 0.50) * (1.0 if level >= 25 else frac * 0.5)
        t["pred_ap_per_lvl"] = base.get("pred_ap_per_lvl", 0.0) * (1.0 if level >= 22 else 0.0)
        return t

    raw_presets = {
        ("Druid", "melee_dps"): [
            {"name": "14/32/5 HotW Feral",  "str_mult": 1.20, "pred_ap_per_lvl": 1.5, "dmg_mult": 1.10, "bonus_crit": 3.0},
            {"name": "0/30/21 NS Feral",    "str_mult": 1.00, "pred_ap_per_lvl": 1.5, "dmg_mult": 1.00, "bonus_crit": 3.0},
        ],
        ("Warrior", "melee_dps"): [
            {"name": "17/34/0 DW Furor",    "flurry": 0.30, "oh_mult": 0.625, "bonus_crit": 5.0, "dmg_mult": 1.05},
            {"name": "31/20/0 2H Waffen",   "flurry": 0.00, "oh_mult": 0.500, "bonus_crit": 5.0, "dmg_mult": 1.10},
        ],
        ("Rogue", "melee_dps"): [
            {"name": "19/32/0 Kampf-Schwerter", "oh_mult": 0.75, "bonus_crit": 5.0, "bonus_hit": 5.0, "dmg_mult": 1.05},
            {"name": "15/31/5 Kampf-Dolche",    "oh_mult": 0.75, "bonus_crit": 8.0, "bonus_hit": 5.0, "dmg_mult": 1.05},
        ],
        ("Hunter", "ranged_dps"): [
            {"name": "20/31/0 Treffsicherheit", "dmg_mult": 1.10, "bonus_crit": 5.0, "bonus_hit": 3.0},
            {"name": "2/31/18 Überleben/MM",    "dmg_mult": 1.08, "bonus_crit": 7.0, "bonus_hit": 3.0},
        ],
        ("Mage", "caster_dps"): [
            {"name": "17/0/34 Arkan/Frost", "dmg_mult": 1.10, "bonus_crit": 6.0, "bonus_hit": 6.0},
            {"name": "2/48/1 Feuer",        "dmg_mult": 1.15, "bonus_crit": 10.0, "bonus_hit": 0.0},
        ],
        ("Warlock", "caster_dps"): [
            {"name": "7/21/23 DS/Ruin",     "dmg_mult": 1.15, "bonus_crit": 5.0, "bonus_hit": 0.0},
            {"name": "30/0/21 SM/Ruin",     "dmg_mult": 1.10, "bonus_crit": 5.0, "bonus_hit": 0.0},
        ],
    }
    base_list = raw_presets.get(
        (wow_class, role),
        [{"name": CLASS_ROLE_GUIDES.get((wow_class, role), {}).get("buildName", f"Standard {wow_class} {role}"), "dmg_mult": 1.0, "bonus_crit": 2.0, "bonus_hit": 0.0}],
    )
    return [scale_tree(b) for b in base_list]


# ==============================================================================
# CANDIDATE SELECTION (PRESERVING SET PIECES + DIVERSE STATS)
# ==============================================================================

def select_diverse_candidates(scored_list: List[Tuple[float, Dict[str, Any]]], limit: int) -> List[Dict[str, Any]]:
    """Select top items by raw score PLUS Hit/Crit/Haste/Expertise/MP5/Avoidance/Special AND Set-Bonus pieces."""
    if not scored_list:
        return []
    selected_ids: Set[int] = set()
    result: List[Dict[str, Any]] = []

    def add_top(items_sorted: List[Tuple[float, Dict[str, Any]]], count: int) -> None:
        added = 0
        for _, it in items_sorted:
            if it["id"] not in selected_ids:
                selected_ids.add(it["id"])
                result.append(it)
                added += 1
                if added >= count or len(result) >= limit:
                    break

    by_score = sorted(scored_list, key=lambda x: x[0], reverse=True)
    add_top(by_score, max(1, (limit * 4) // 10))

    # Guarantee set pieces from DISTINCT sets enter the candidate pool so Beam Search evaluates 2pc/3pc/4pc synergies!
    set_items = [x for x in by_score if x[1].get("set_id")]
    if set_items and len(result) < limit:
        seen_sets: Set[str] = set()
        distinct_set_picks: List[Tuple[float, Dict[str, Any]]] = []
        for sc, it in set_items:
            sid = str(it.get("set_id") or "")
            if sid not in seen_sets:
                seen_sets.add(sid)
                distinct_set_picks.append((sc, it))
        add_top(distinct_set_picks, max(4, limit // 3))

    for stat_key in ("hit", "crit", "haste", "expertise", "mp5", "avoidance", "special_dps_bonus"):
        if len(result) >= limit:
            break
        by_stat = sorted(
            [x for x in scored_list if x[1]["stats"].get(stat_key, 0.0) > 0],
            key=lambda x: (x[1]["stats"][stat_key], x[0]),
            reverse=True,
        )
        add_top(by_stat, 2)

    if len(result) < limit:
        add_top(by_score, limit - len(result))
    return result


def pick_top_enchants(
    slot_key: str,
    weights: Dict[str, float],
    level: int,
    top_n: int,
    wow_class: Optional[str] = None,
) -> List[Dict[str, Any]]:
    enchants = [
        e for e in ENCHANTS_BY_SLOT.get(slot_key, [])
        if e.get("req_lvl", 1) <= level and (not e.get("classes") or not wow_class or wow_class in e["classes"])
    ]
    if not enchants:
        return [{"id": 0, "name": "Keine", "stats": {}}]
    ranked = sorted(
        enchants,
        key=lambda e: sum(e["stats"].get(k, 0.0) * weights.get(k, 0.0) for k in e["stats"]),
        reverse=True,
    )
    return ranked[:top_n]


def apply_enchant(item: Dict[str, Any], enchant: Dict[str, Any], *, as_offhand: bool = False) -> Dict[str, Any]:
    merged_stats = dict(item["stats"])
    if as_offhand and merged_stats.get("wpn_dps", 0.0) > 0:
        merged_stats["oh_dps"] = merged_stats.get("oh_dps", 0.0) + merged_stats["wpn_dps"]
        merged_stats["wpn_dps"] = 0.0
    for k, v in enchant["stats"].items():
        if k in STAT_INDEX:
            merged_stats[k] = merged_stats.get(k, 0.0) + float(v)
    return {
        "id": item["id"],
        "name": item["name"],
        "slot": item.get("slot", 0),
        "req_level": item.get("req_level", 1),
        "set_id": item.get("set_id"),
        "enchant_id": enchant["id"],
        "enchant_name": enchant["name"],
        "stats": merged_stats,
    }


def _project_item_for_class(it: Dict[str, Any], wow_class: str, role: str) -> Dict[str, Any]:
    """Fold highest class/role-relevant school spell power into `sp` without double-counting dual-school items."""
    sch = it.get("school_sp")
    if not sch:
        return it
    sw = CLASS_SCHOOL_WEIGHTS.get((wow_class, role))
    if not sw:
        return it
    bonus_sp = max((float(val) * float(sw.get(s_name, 0.0)) for s_name, val in sch.items()), default=0.0)
    if bonus_sp <= 0:
        return it
    cp = dict(it)
    st = dict(it["stats"])
    st["sp"] = st.get("sp", 0.0) + bonus_sp
    cp["stats"] = st
    return cp


def build_slot_groups(
    item_pool: List[Dict[str, Any]],
    wow_class: str,
    role: str,
    level: int,
    candidates_per_slot: int = 18,
    enchants_per_slot: int = 2,
) -> Tuple[List[Tuple[str, List[Dict[str, Any]]]], Dict[str, float], Dict[str, List[Tuple[float, Dict[str, Any]]]]]:
    class_bit = CLASS_MASKS[wow_class]
    allowed_armors = get_allowed_armor(wow_class, level)
    allowed_weapons = WEAPON_PROFICIENCIES[wow_class]
    dw_ok = can_dual_wield(wow_class, level)
    weights = get_heuristic_weights(wow_class, role)

    single_buckets: Dict[str, List[Tuple[float, Dict[str, Any]]]] = {s: [] for s in SINGLE_SLOT_MAP.values()}
    rings, trinkets, mh_list, oh_list, th_list, ranged_list = [], [], [], [], [], []

    def score_item(it: Dict[str, Any]) -> float:
        st = it["stats"]
        return sum(st.get(k, 0.0) * weights[k] for k in STAT_KEYS)

    for raw_it in item_pool:
        if raw_it["req_level"] > level:
            continue
        if raw_it["req_class"] > 0 and not (raw_it["req_class"] & class_bit):
            continue
        if raw_it["class_id"] == 4:
            sub = raw_it["subclass_id"]
            if sub in (1, 2, 3, 4) and sub not in allowed_armors:
                continue
            if sub in (7, 8, 9) and RELIC_SUBCLASS_BY_CLASS.get(wow_class) != sub:
                continue
            if sub == 6 and 14 not in allowed_weapons:
                continue
        if raw_it["class_id"] == 2 and raw_it["subclass_id"] not in allowed_weapons:
            continue

        it = _project_item_for_class(raw_it, wow_class, role)
        sc = score_item(it)
        slot = it["slot"]
        if slot in SINGLE_SLOT_MAP:
            single_buckets[SINGLE_SLOT_MAP[slot]].append((sc, it))
        elif slot == 11:
            rings.append((sc, it))
        elif slot == 12:
            trinkets.append((sc, it))
        elif slot in (13, 21):
            mh_list.append((sc, it))
            if slot == 13 and dw_ok:
                oh_list.append((sc, it))
        elif slot in (14, 23):
            oh_list.append((sc, it))
        elif slot == 22 and dw_ok:
            oh_list.append((sc, it))
        elif slot == 17:
            th_list.append((sc, it))
        elif slot in (15, 25, 26, 28):
            ranged_list.append((sc, it))

    groups: List[Tuple[str, List[Dict[str, Any]]]] = []
    empty_stats = {k: 0.0 for k in STAT_KEYS}

    for slot_name, bucket in single_buckets.items():
        diverse_items = select_diverse_candidates(bucket, candidates_per_slot)
        enchants = pick_top_enchants(slot_name, weights, level, enchants_per_slot, wow_class=wow_class)
        if diverse_items:
            cands = [apply_enchant(it, e) for it in diverse_items for e in enchants]
        else:
            cands = [{"id": 0, "name": "Leer", "slot": 0, "req_level": 1, "set_id": None, "enchant_id": 0, "enchant_name": "Keine", "stats": dict(empty_stats)}]
        groups.append((slot_name, cands))

    ring_limit = max(8, min(14, candidates_per_slot))
    ring_cands = select_diverse_candidates(rings, ring_limit)
    ring_pairs: List[Dict[str, Any]] = []
    for r1, r2 in itertools.combinations_with_replacement(ring_cands, 2):
        if r1["id"] == r2["id"] and r1.get("unique"):
            continue
        comb = {k: r1["stats"].get(k, 0.0) + r2["stats"].get(k, 0.0) for k in STAT_KEYS}
        ring_pairs.append({"items": [r1, r2], "set_ids": [r1.get("set_id"), r2.get("set_id")], "stats": comb})
    if not ring_pairs:
        if ring_cands:
            r1 = ring_cands[0]
            empty = {"id": 0, "name": "Leer", "set_id": None, "stats": dict(empty_stats)}
            ring_pairs = [{"items": [r1, empty], "set_ids": [r1.get("set_id"), None], "stats": dict(r1["stats"])}]
        else:
            empty = {"id": 0, "name": "Leer", "set_id": None, "stats": dict(empty_stats)}
            ring_pairs = [{"items": [empty, empty], "set_ids": [None, None], "stats": dict(empty_stats)}]
    groups.append(("Rings", ring_pairs))

    trink_limit = max(10, min(16, candidates_per_slot))
    trink_cands = select_diverse_candidates(trinkets, trink_limit)
    trink_pairs: List[Dict[str, Any]] = []
    for t1, t2 in itertools.combinations(trink_cands, 2):
        if t1["id"] == t2["id"] and t1.get("unique"):
            continue
        comb = {k: t1["stats"].get(k, 0.0) + t2["stats"].get(k, 0.0) for k in STAT_KEYS}
        trink_pairs.append({"items": [t1, t2], "set_ids": [t1.get("set_id"), t2.get("set_id")], "stats": comb})
    if not trink_pairs:
        if trink_cands:
            t1 = trink_cands[0]
            empty = {"id": 0, "name": "Leer", "set_id": None, "stats": dict(empty_stats)}
            trink_pairs = [{"items": [t1, empty], "set_ids": [t1.get("set_id"), None], "stats": dict(t1["stats"])}]
        else:
            empty = {"id": 0, "name": "Leer", "set_id": None, "stats": dict(empty_stats)}
            trink_pairs = [{"items": [empty, empty], "set_ids": [None, None], "stats": dict(empty_stats)}]
    groups.append(("Trinkets", trink_pairs))

    wpn_limit = max(7, min(10, candidates_per_slot))
    th_cands = select_diverse_candidates(th_list, wpn_limit)
    mh_cands = select_diverse_candidates(mh_list, wpn_limit)
    oh_cands = select_diverse_candidates(oh_list, wpn_limit)
    enchs_2h = pick_top_enchants("WeaponFeral" if (wow_class == "Druid" and role == "melee_dps") else "Weapon2H", weights, level, enchants_per_slot, wow_class=wow_class)
    enchs_1h = pick_top_enchants("Weapon1H", weights, level, 1, wow_class=wow_class)
    ench_shield = pick_top_enchants("Shield", weights, level, 1, wow_class=wow_class)[0]

    weapon_combos: List[Dict[str, Any]] = []
    for th in th_cands:
        for e in enchs_2h:
            th_e = apply_enchant(th, e)
            weapon_combos.append({"mh": th_e, "oh": None, "is_dw": 0.0, "set_ids": [th_e.get("set_id")], "stats": th_e["stats"]})

    for mh in mh_cands:
        mh_e = apply_enchant(mh, enchs_1h[0])
        if oh_cands:
            for oh in oh_cands:
                if mh["id"] == oh["id"] and mh.get("unique"):
                    continue
                is_dw_wpn = 1.0 if (oh["slot"] == 13 or oh["class_id"] == 2) else 0.0
                if is_dw_wpn:
                    oh_e = apply_enchant(oh, enchs_1h[0], as_offhand=True)
                elif oh["slot"] == 14:
                    oh_e = apply_enchant(oh, ench_shield)
                else:
                    oh_e = {"id": oh["id"], "name": oh["name"], "slot": oh["slot"], "req_level": oh.get("req_level", 1), "set_id": oh.get("set_id"), "enchant_id": 0, "enchant_name": "Keine", "stats": dict(oh["stats"])}
                comb = {k: mh_e["stats"].get(k, 0.0) + oh_e["stats"].get(k, 0.0) for k in STAT_KEYS}
                weapon_combos.append({"mh": mh_e, "oh": oh_e, "is_dw": is_dw_wpn, "set_ids": [mh_e.get("set_id"), oh_e.get("set_id")], "stats": comb})
        else:
            weapon_combos.append({"mh": mh_e, "oh": None, "is_dw": 0.0, "set_ids": [mh_e.get("set_id")], "stats": mh_e["stats"]})

    if not weapon_combos:
        empty_w = {"id": 0, "name": "Unbewaffnet", "slot": 0, "req_level": 1, "set_id": None, "enchant_id": 0, "enchant_name": "Keine", "stats": dict(empty_stats)}
        weapon_combos = [{"mh": empty_w, "oh": None, "is_dw": 0.0, "set_ids": [], "stats": dict(empty_stats)}]
    groups.append(("Weapons", weapon_combos))

    r_items = select_diverse_candidates(ranged_list, candidates_per_slot)
    enchs_scope = pick_top_enchants("RangedWeapon", weights, level, enchants_per_slot, wow_class=wow_class)
    if r_items:
        r_cands = []
        for r_item in r_items:
            if r_item["class_id"] == 2 and r_item["subclass_id"] in (2, 3, 18):
                for e in enchs_scope:
                    r_cands.append(apply_enchant(r_item, e))
            else:
                r_cands.append({"id": r_item["id"], "name": r_item["name"], "slot": r_item["slot"], "req_level": r_item.get("req_level", 1), "set_id": r_item.get("set_id"), "enchant_id": 0, "enchant_name": "Keine", "stats": dict(r_item["stats"])})
    else:
        r_cands = [{"id": 0, "name": "Leer", "req_level": 1, "set_id": None, "enchant_id": 0, "enchant_name": "Keine", "stats": dict(empty_stats)}]
    groups.append(("RangedSlot", r_cands))

    raw_buckets = dict(single_buckets)
    raw_buckets["Rings"] = rings
    raw_buckets["Trinkets"] = trinkets
    raw_buckets["MainHandSlot"] = mh_list + th_list
    raw_buckets["SecondaryHandSlot"] = oh_list
    raw_buckets["RangedSlot"] = ranged_list
    return groups, weights, raw_buckets


# ==============================================================================
# SET-BONUS-AWARE SCORE EVALUATORS (BOTH PYTORCH GPU/CPU & PURE PYTHON FALLBACK)
# ==============================================================================

def _collect_active_set_ids(groups: List[Tuple[str, List[Dict[str, Any]]]], sets_registry: Dict[str, Dict[str, Any]]) -> List[str]:
    found: Set[str] = set()
    for _, cands in groups:
        for c in cands:
            sid = c.get("set_id")
            if sid and sid in sets_registry:
                found.add(sid)
            for s in c.get("set_ids") or ():
                if s and s in sets_registry:
                    found.add(s)
    return sorted(found)


def _cand_set_vec(cand: Dict[str, Any], set_to_idx: Dict[str, int], num_sets: int) -> List[int]:
    vec = [0] * num_sets
    sid = cand.get("set_id")
    if sid and sid in set_to_idx:
        vec[set_to_idx[sid]] += 1
    for s in cand.get("set_ids") or ():
        if s and s in set_to_idx:
            vec[set_to_idx[s]] += 1
    return vec


def evaluate_single_py(
    stats: Sequence[float],
    set_counts: Sequence[int],
    active_sets: List[str],
    sets_registry: Dict[str, Dict[str, Any]],
    is_dw: float,
    tree: Dict[str, Any],
    wow_class: str,
    race: str,
    role: str,
    level: int,
) -> float:
    # Indices: 0:str 1:agi 2:sta 3:int 4:spi 5:ap 6:feral_ap 7:crit 8:hit 9:haste
    #          10:sp 11:heal 12:wpn_dps 13:oh_dps 14:armor 15:defense 16:expertise 17:mp5 18:avoidance 19:special_dps_bonus
    st = list(stats)
    for s_idx, cnt in enumerate(set_counts):
        if cnt <= 0:
            continue
        sdef = sets_registry.get(active_sets[s_idx])
        if not sdef:
            continue
        for thresh, bstats, _ in sdef["bonuses"]:
            if cnt >= thresh:
                for k, v in bstats.items():
                    idx = STAT_INDEX.get(k)
                    if idx is not None:
                        st[idx] += v

    racial_hit = 3.0 if (race in ("Human", "Orc") and role == "melee_dps") else 0.0
    if race == "Troll" and role == "ranged_dps":
        racial_hit = 3.0

    if role == "melee_dps" and wow_class == "Druid":
        eff_str = st[0] * tree.get("str_mult", 1.0)
        cat_ap = (eff_str * 2.0) + st[1] + st[5] + st[6] + (level * tree.get("pred_ap_per_lvl", 1.5))
        crit = (st[1] / 20.0) + st[7] + tree.get("bonus_crit", 0.0)
        hit = min(9.0, st[8] + racial_hit)
        exp_mult = 1.0 + min(6.5, st[16]) / 100.0
        haste_mult = 1.0 + (st[9] / 100.0)
        return ((cat_ap / 14.0) * 55.0 + st[19]) * ((100.0 - (9.0 - hit)) / 100.0) * exp_mult * (1.0 + crit / 100.0) * haste_mult * tree.get("dmg_mult", 1.0)

    if role == "melee_dps":
        total_ap = (st[0] * (2.0 if wow_class == "Warrior" else 1.0)) + st[1] + st[5]
        crit = (st[1] / 20.0) + st[7] + tree.get("bonus_crit", 0.0)
        raw_hit = st[8] + racial_hit + tree.get("bonus_hit", 0.0)
        if is_dw > 0.5:
            # Dual Wield: yellow attacks cap at 9%, white swings cap at 27% (~55% white / 45% yellow)
            yellow_miss = max(0.0, 9.0 - raw_hit)
            white_miss = max(0.0, 27.0 - raw_hit)
            hit_mult = (100.0 - (0.45 * yellow_miss + 0.55 * white_miss)) / 100.0
            wpn_dps = st[12] + (st[13] * tree.get("oh_mult", 0.5))
        else:
            hit_mult = (100.0 - max(0.0, 9.0 - raw_hit)) / 100.0
            wpn_dps = st[12]
        exp_mult = 1.0 + min(6.5, st[16]) / 100.0
        haste_mult = 1.0 + (st[9] / 100.0) + (tree.get("flurry", 0.0) * (crit / 100.0))
        return (wpn_dps + (total_ap / 14.0) + st[19]) * hit_mult * exp_mult * (1.0 + (crit / 100.0) * 1.15) * haste_mult * tree.get("dmg_mult", 1.0)

    if role == "ranged_dps":
        rap = (st[1] * 2.0) + st[5]
        crit = (st[1] / 53.0) + st[7] + tree.get("bonus_crit", 0.0)
        hit = min(9.0, st[8] + racial_hit + tree.get("bonus_hit", 0.0))
        haste_mult = 1.0 + (st[9] / 100.0)
        return (st[12] + (rap / 14.0) + st[19]) * ((100.0 - (9.0 - hit)) / 100.0) * (1.0 + (crit / 100.0) * 1.3) * haste_mult * tree.get("dmg_mult", 1.0)

    if role == "caster_dps":
        hit = min(16.0, st[8] + tree.get("bonus_hit", 0.0))
        crit = (st[3] / 59.5) + st[7] + tree.get("bonus_crit", 0.0)
        haste_mult = 1.0 + (st[9] / 100.0)
        sustain = st[3] * 0.25 + st[17] * 0.85
        return (st[10] * 1.2 + 250.0 + sustain + st[19]) * ((100.0 - (16.0 - hit)) / 100.0) * (1.0 + (crit / 100.0) * 0.5) * haste_mult * tree.get("dmg_mult", 1.0)

    if role == "healer":
        haste_mult = 1.0 + (st[9] / 100.0)
        return (st[11] * 1.0 + st[3] * 0.85 + st[4] * 0.95 + st[17] * 2.8 + st[19] * 2.0) * (1.0 + st[7] / 100.0) * haste_mult

    if role == "tank":
        threat_hit = min(9.0, st[8] + racial_hit)
        threat_exp = min(6.5, st[16])
        return (
            st[2] * 3.0
            + st[14] * 0.16
            + st[15] * 4.8
            + st[18] * 14.0
            + threat_hit * 15.0
            + threat_exp * 16.0
            + st[0] * 1.1
            + st[1] * 1.4
            + st[12] * 2.5
            + st[19] * 4.0
        )

    return st[5]


def _run_optimizer_py(
    groups: List[Tuple[str, List[Dict[str, Any]]]],
    talent_trees: List[Dict[str, Any]],
    sets_registry: Dict[str, Dict[str, Any]],
    wow_class: str,
    race: str,
    role: str,
    level: int,
    beam_width: int = 400,
) -> Tuple[float, str, List[int], Dict[str, Any], int]:
    active_sets = _collect_active_set_ids(groups, sets_registry)
    set_to_idx = {sid: i for i, sid in enumerate(active_sets)}
    num_sets = len(active_sets)
    eval_count = 0

    slot_stats = [
        [[float(c["stats"].get(k, 0.0)) for k in STAT_KEYS] for c in cands]
        for _, cands in groups
    ]
    slot_sets = [
        [_cand_set_vec(c, set_to_idx, num_sets) for c in cands]
        for _, cands in groups
    ]
    weapon_group_idx = next((i for i, (lbl, _) in enumerate(groups) if lbl == "Weapons"), -1)
    weapon_dw = [float(c.get("is_dw", 0.0)) for c in groups[weapon_group_idx][1]] if weapon_group_idx >= 0 else []

    num_slots = len(groups)
    best_overall_score = -1e9
    best_overall_tree = talent_trees[0]["name"]
    best_overall_indices = [0] * num_slots
    best_tree_obj = talent_trees[0]

    for tree in talent_trees:
        # Phase 1: Set-Bonus-Aware Beam Search
        beam = [([0.0] * NUM_STATS, [0] * num_sets, 0.0, ())]
        for s_idx in range(num_slots):
            s_st = slot_stats[s_idx]
            s_sc = slot_sets[s_idx]
            K = len(s_st)
            next_beam = []
            for b_st, b_sc, b_dw, b_ch in beam:
                for k in range(K):
                    nst = [b_st[j] + s_st[k][j] for j in range(NUM_STATS)]
                    nsc = [b_sc[j] + s_sc[k][j] for j in range(num_sets)]
                    ndw = weapon_dw[k] if s_idx == weapon_group_idx else b_dw
                    next_beam.append((nst, nsc, ndw, b_ch + (k,)))
            if len(next_beam) > beam_width:
                scored = [
                    (
                        evaluate_single_py(nst, nsc, active_sets, sets_registry, ndw, tree, wow_class, race, role, level),
                        idx,
                    )
                    for idx, (nst, nsc, ndw, _) in enumerate(next_beam)
                ]
                eval_count += len(next_beam)
                scored.sort(key=lambda x: x[0], reverse=True)
                beam = [next_beam[idx] for _, idx in scored[:beam_width]]
            else:
                beam = next_beam

        cur_score = -1e9
        cur_indices = [0] * num_slots
        for nst, nsc, ndw, ch in beam:
            sc = evaluate_single_py(nst, nsc, active_sets, sets_registry, ndw, tree, wow_class, race, role, level)
            eval_count += 1
            if sc > cur_score:
                cur_score = sc
                cur_indices = list(ch)

        # Phase 2: Exhaustive 2-Slot Pairwise Polish (solves 2pc/3pc Set Bonus swaps & Hit-cap pairs!)
        improved = True
        passes = 0
        while improved and passes < 4:
            improved = False
            passes += 1
            base_st = [sum(slot_stats[i][cur_indices[i]][j] for i in range(num_slots)) for j in range(NUM_STATS)]
            base_sc = [sum(slot_sets[i][cur_indices[i]][j] for i in range(num_slots)) for j in range(num_sets)]
            base_dw = weapon_dw[cur_indices[weapon_group_idx]] if weapon_group_idx >= 0 else 0.0

            for s1 in range(num_slots):
                k1 = len(slot_stats[s1])
                for s2 in range(s1 + 1, num_slots):
                    k2 = len(slot_stats[s2])
                    if k1 == 1 and k2 == 1:
                        continue
                    rem_st = [base_st[j] - slot_stats[s1][cur_indices[s1]][j] - slot_stats[s2][cur_indices[s2]][j] for j in range(NUM_STATS)]
                    rem_sc = [base_sc[j] - slot_sets[s1][cur_indices[s1]][j] - slot_sets[s2][cur_indices[s2]][j] for j in range(num_sets)]
                    best_p = cur_score
                    best_pair = None
                    for i1 in range(k1):
                        st1, sc1 = slot_stats[s1][i1], slot_sets[s1][i1]
                        for i2 in range(k2):
                            st2, sc2 = slot_stats[s2][i2], slot_sets[s2][i2]
                            pst = [rem_st[j] + st1[j] + st2[j] for j in range(NUM_STATS)]
                            psc = [rem_sc[j] + sc1[j] + sc2[j] for j in range(num_sets)]
                            pdw = weapon_dw[i1] if s1 == weapon_group_idx else (weapon_dw[i2] if s2 == weapon_group_idx else base_dw)
                            val = evaluate_single_py(pst, psc, active_sets, sets_registry, pdw, tree, wow_class, race, role, level)
                            eval_count += 1
                            if val > best_p + 1e-4:
                                best_p = val
                                best_pair = (i1, i2)
                    if best_pair is not None:
                        cur_score = best_p
                        cur_indices[s1], cur_indices[s2] = best_pair
                        base_st = [sum(slot_stats[i][cur_indices[i]][j] for i in range(num_slots)) for j in range(NUM_STATS)]
                        base_sc = [sum(slot_sets[i][cur_indices[i]][j] for i in range(num_slots)) for j in range(num_sets)]
                        base_dw = weapon_dw[cur_indices[weapon_group_idx]] if weapon_group_idx >= 0 else 0.0
                        improved = True

        if cur_score > best_overall_score:
            best_overall_score = cur_score
            best_overall_tree = tree["name"]
            best_overall_indices = cur_indices
            best_tree_obj = tree

    return best_overall_score, best_overall_tree, best_overall_indices, best_tree_obj, eval_count


def _evaluate_batch_gpu(
    stats: Any,
    set_counts: Any,
    set_bonus_rules: List[Tuple[int, int, Any]],
    is_dw: Any,
    tree: Dict[str, Any],
    wow_class: str,
    race: str,
    role: str,
    level: int,
) -> Any:
    eff = stats
    if set_bonus_rules:
        eff = stats.clone()
        for s_idx, thresh, bvec in set_bonus_rules:
            mask = (set_counts[:, s_idx] >= thresh).to(eff.dtype).unsqueeze(1)
            eff = eff + mask * bvec

    racial_hit = 3.0 if (race in ("Human", "Orc") and role == "melee_dps") else 0.0
    if race == "Troll" and role == "ranged_dps":
        racial_hit = 3.0

    if role == "melee_dps" and wow_class == "Druid":
        eff_str = eff[:, 0] * tree.get("str_mult", 1.0)
        cat_ap = (eff_str * 2.0) + eff[:, 1] + eff[:, 5] + eff[:, 6] + (level * tree.get("pred_ap_per_lvl", 1.5))
        crit = (eff[:, 1] / 20.0) + eff[:, 7] + tree.get("bonus_crit", 0.0)
        hit = torch.clamp(eff[:, 8] + racial_hit, max=9.0)
        exp_mult = 1.0 + torch.clamp(eff[:, 16], max=6.5) / 100.0
        haste_mult = 1.0 + (eff[:, 9] / 100.0)
        return ((cat_ap / 14.0) * 55.0 + eff[:, 19]) * ((100.0 - (9.0 - hit)) / 100.0) * exp_mult * (1.0 + crit / 100.0) * haste_mult * tree.get("dmg_mult", 1.0)
    if role == "melee_dps":
        total_ap = (eff[:, 0] * (2.0 if wow_class == "Warrior" else 1.0)) + eff[:, 1] + eff[:, 5]
        crit = (eff[:, 1] / 20.0) + eff[:, 7] + tree.get("bonus_crit", 0.0)
        raw_hit = eff[:, 8] + racial_hit + tree.get("bonus_hit", 0.0)
        yellow_miss = torch.clamp(9.0 - raw_hit, min=0.0)
        white_miss = torch.clamp(27.0 - raw_hit, min=0.0)
        dw_hit_mult = (100.0 - (0.45 * yellow_miss + 0.55 * white_miss)) / 100.0
        non_dw_hit_mult = (100.0 - yellow_miss) / 100.0
        hit_mult = torch.where(is_dw > 0.5, dw_hit_mult, non_dw_hit_mult)
        oh_mult = float(tree.get("oh_mult", 0.5))
        wpn_dps = torch.where(is_dw > 0.5, eff[:, 12] + eff[:, 13] * oh_mult, eff[:, 12])
        exp_mult = 1.0 + torch.clamp(eff[:, 16], max=6.5) / 100.0
        haste_mult = 1.0 + (eff[:, 9] / 100.0) + (tree.get("flurry", 0.0) * (crit / 100.0))
        return (wpn_dps + (total_ap / 14.0) + eff[:, 19]) * hit_mult * exp_mult * (1.0 + (crit / 100.0) * 1.15) * haste_mult * tree.get("dmg_mult", 1.0)
    if role == "ranged_dps":
        rap = (eff[:, 1] * 2.0) + eff[:, 5]
        crit = (eff[:, 1] / 53.0) + eff[:, 7] + tree.get("bonus_crit", 0.0)
        hit = torch.clamp(eff[:, 8] + racial_hit + tree.get("bonus_hit", 0.0), max=9.0)
        haste_mult = 1.0 + (eff[:, 9] / 100.0)
        return (eff[:, 12] + (rap / 14.0) + eff[:, 19]) * ((100.0 - (9.0 - hit)) / 100.0) * (1.0 + (crit / 100.0) * 1.3) * haste_mult * tree.get("dmg_mult", 1.0)
    if role == "caster_dps":
        hit = torch.clamp(eff[:, 8] + tree.get("bonus_hit", 0.0), max=16.0)
        crit = (eff[:, 3] / 59.5) + eff[:, 7] + tree.get("bonus_crit", 0.0)
        haste_mult = 1.0 + (eff[:, 9] / 100.0)
        sustain = eff[:, 3] * 0.25 + eff[:, 17] * 0.85
        return (eff[:, 10] * 1.2 + 250.0 + sustain + eff[:, 19]) * ((100.0 - (16.0 - hit)) / 100.0) * (1.0 + (crit / 100.0) * 0.5) * haste_mult * tree.get("dmg_mult", 1.0)
    if role == "healer":
        haste_mult = 1.0 + (eff[:, 9] / 100.0)
        return (eff[:, 11] * 1.0 + eff[:, 3] * 0.85 + eff[:, 4] * 0.95 + eff[:, 17] * 2.8 + eff[:, 19] * 2.0) * (1.0 + eff[:, 7] / 100.0) * haste_mult
    if role == "tank":
        threat_hit = torch.clamp(eff[:, 8] + racial_hit, max=9.0)
        threat_exp = torch.clamp(eff[:, 16], max=6.5)
        return (
            eff[:, 2] * 3.0
            + eff[:, 14] * 0.16
            + eff[:, 15] * 4.8
            + eff[:, 18] * 14.0
            + threat_hit * 15.0
            + threat_exp * 16.0
            + eff[:, 0] * 1.1
            + eff[:, 1] * 1.4
            + eff[:, 12] * 2.5
            + eff[:, 19] * 4.0
        )
    return eff[:, 5]


def get_compute_device(log_fn=None) -> Tuple[Any, str]:
    if not HAS_TORCH:
        if log_fn:
            log_fn("[GearSim] PyTorch nicht installiert -> nutze Pure-Python-Simulator (CUDA/DirectML automatisch aktiv sobald PyTorch installiert ist).")
        return None, "python-cpu"
    if torch.cuda.is_available():
        name = torch.cuda.get_device_name(0)
        if log_fn:
            log_fn(f"[GearSim] GPU aktiv (CUDA): {name}")
        return torch.device("cuda"), "pytorch-cuda"
    try:
        import torch_directml  # type: ignore
        if log_fn:
            log_fn("[GearSim] GPU aktiv (DirectML)")
        return torch_directml.device(), "pytorch-directml"
    except ImportError:
        pass
    if log_fn:
        log_fn("[GearSim] PyTorch läuft vektorisiert auf CPU.")
    return torch.device("cpu"), "pytorch-cpu"


def _run_optimizer_gpu(
    groups: List[Tuple[str, List[Dict[str, Any]]]],
    talent_trees: List[Dict[str, Any]],
    sets_registry: Dict[str, Dict[str, Any]],
    wow_class: str,
    race: str,
    role: str,
    level: int,
    device: Any,
    beam_width: int = 25000,
) -> Tuple[float, str, List[int], Dict[str, Any], int]:
    active_sets = _collect_active_set_ids(groups, sets_registry)
    set_to_idx = {sid: i for i, sid in enumerate(active_sets)}
    num_sets = max(1, len(active_sets))
    eval_count = 0

    set_bonus_rules: List[Tuple[int, int, Any]] = []
    for s_idx, sid in enumerate(active_sets):
        for thresh, bstats, _ in sets_registry[sid]["bonuses"]:
            vec = [float(bstats.get(k, 0.0)) for k in STAT_KEYS]
            set_bonus_rules.append((s_idx, thresh, torch.tensor([vec], dtype=torch.float32, device=device)))

    slot_tensors, slot_set_tensors = [], []
    weapon_group_idx = -1
    weapon_dw_tensor = None
    for idx, (label, cands) in enumerate(groups):
        mat = [[float(c["stats"].get(k, 0.0)) for k in STAT_KEYS] for c in cands]
        smat = [_cand_set_vec(c, set_to_idx, num_sets) for c in cands]
        slot_tensors.append(torch.tensor(mat, dtype=torch.float32, device=device))
        slot_set_tensors.append(torch.tensor(smat, dtype=torch.int16, device=device))
        if label == "Weapons":
            weapon_group_idx = idx
            weapon_dw_tensor = torch.tensor([float(c.get("is_dw", 0.0)) for c in cands], dtype=torch.float32, device=device)

    num_slots = len(groups)
    best_overall_score = -1e9
    best_overall_tree = talent_trees[0]["name"]
    best_overall_indices = [0] * num_slots
    best_tree_obj = talent_trees[0]

    for tree in talent_trees:
        beam_stats = torch.zeros((1, NUM_STATS), dtype=torch.float32, device=device)
        beam_sets = torch.zeros((1, num_sets), dtype=torch.int16, device=device)
        beam_is_dw = torch.zeros((1,), dtype=torch.float32, device=device)
        beam_choices = torch.empty((1, 0), dtype=torch.int32, device=device)

        for s_idx in range(num_slots):
            s_mat = slot_tensors[s_idx]
            s_smat = slot_set_tensors[s_idx]
            K = s_mat.shape[0]
            B = beam_stats.shape[0]
            exp_stats = (beam_stats.unsqueeze(1) + s_mat.unsqueeze(0)).reshape(B * K, NUM_STATS)
            exp_sets = (beam_sets.unsqueeze(1) + s_smat.unsqueeze(0)).reshape(B * K, num_sets)
            if s_idx == weapon_group_idx:
                exp_dw = weapon_dw_tensor.unsqueeze(0).expand(B, K).reshape(B * K)
            else:
                exp_dw = beam_is_dw.unsqueeze(1).expand(B, K).reshape(B * K)
            k_idx = torch.arange(K, dtype=torch.int32, device=device).unsqueeze(0).expand(B, K).reshape(B * K, 1)
            prev_choices = beam_choices.unsqueeze(1).expand(B, K, s_idx).reshape(B * K, s_idx)
            exp_choices = torch.cat([prev_choices, k_idx], dim=1)

            if B * K > beam_width:
                scores = _evaluate_batch_gpu(exp_stats, exp_sets, set_bonus_rules, exp_dw, tree, wow_class, race, role, level)
                eval_count += int(B * K)
                _, top_idx = torch.topk(scores, beam_width)
                beam_stats = exp_stats[top_idx]
                beam_sets = exp_sets[top_idx]
                beam_is_dw = exp_dw[top_idx]
                beam_choices = exp_choices[top_idx]
            else:
                beam_stats, beam_sets, beam_is_dw, beam_choices = exp_stats, exp_sets, exp_dw, exp_choices

        final_scores = _evaluate_batch_gpu(beam_stats, beam_sets, set_bonus_rules, beam_is_dw, tree, wow_class, race, role, level)
        eval_count += int(beam_stats.shape[0])
        best_val, best_pos = torch.max(final_scores, dim=0)
        cur_indices = beam_choices[best_pos].tolist()
        cur_score = best_val.item()

        improved = True
        passes = 0
        while improved and passes < 4:
            improved = False
            passes += 1
            base_stats = sum(slot_tensors[i][cur_indices[i]] for i in range(num_slots))
            base_sets = sum(slot_set_tensors[i][cur_indices[i]] for i in range(num_slots))
            base_dw = weapon_dw_tensor[cur_indices[weapon_group_idx]] if weapon_group_idx >= 0 else torch.tensor(0.0, device=device)
            for s1 in range(num_slots):
                for s2 in range(s1 + 1, num_slots):
                    k1, k2 = slot_tensors[s1].shape[0], slot_tensors[s2].shape[0]
                    if k1 == 1 and k2 == 1:
                        continue
                    rem_stats = base_stats - slot_tensors[s1][cur_indices[s1]] - slot_tensors[s2][cur_indices[s2]]
                    rem_sets = base_sets - slot_set_tensors[s1][cur_indices[s1]] - slot_set_tensors[s2][cur_indices[s2]]
                    pair_stats = (rem_stats.view(1, 1, NUM_STATS) + slot_tensors[s1].unsqueeze(1) + slot_tensors[s2].unsqueeze(0)).reshape(k1 * k2, NUM_STATS)
                    pair_sets = (rem_sets.view(1, 1, num_sets) + slot_set_tensors[s1].unsqueeze(1) + slot_set_tensors[s2].unsqueeze(0)).reshape(k1 * k2, num_sets)
                    if s1 == weapon_group_idx:
                        pair_dw = weapon_dw_tensor.unsqueeze(1).expand(k1, k2).reshape(k1 * k2)
                    elif s2 == weapon_group_idx:
                        pair_dw = weapon_dw_tensor.unsqueeze(0).expand(k1, k2).reshape(k1 * k2)
                    else:
                        pair_dw = base_dw.expand(k1 * k2)
                    p_scores = _evaluate_batch_gpu(pair_stats, pair_sets, set_bonus_rules, pair_dw, tree, wow_class, race, role, level)
                    eval_count += int(k1 * k2)
                    p_max, p_idx = torch.max(p_scores, dim=0)
                    if p_max.item() > cur_score + 1e-4:
                        cur_score = p_max.item()
                        flat_i = p_idx.item()
                        cur_indices[s1] = flat_i // k2
                        cur_indices[s2] = flat_i % k2
                        base_stats = sum(slot_tensors[i][cur_indices[i]] for i in range(num_slots))
                        base_sets = sum(slot_set_tensors[i][cur_indices[i]] for i in range(num_slots))
                        base_dw = weapon_dw_tensor[cur_indices[weapon_group_idx]] if weapon_group_idx >= 0 else torch.tensor(0.0, device=device)
                        improved = True

        if cur_score > best_overall_score:
            best_overall_score = cur_score
            best_overall_tree = tree["name"]
            best_overall_indices = cur_indices
            best_tree_obj = tree

    return best_overall_score, best_overall_tree, best_overall_indices, best_tree_obj, eval_count


# ==============================================================================
# PER-SLOT FULL-POOL RANKING COMPUTATION (SCORES ALL ELIGIBLE ITEMS RELATIVE TO BIS!)
# ==============================================================================

def compute_per_slot_rankings(
    groups: List[Tuple[str, List[Dict[str, Any]]]],
    raw_buckets: Dict[str, List[Tuple[float, Dict[str, Any]]]],
    weights: Dict[str, float],
    best_indices: List[int],
    best_tree: Dict[str, Any],
    sets_registry: Dict[str, Dict[str, Any]],
    wow_class: str,
    race: str,
    role: str,
    level: int,
    top_n: int = 12,
) -> Tuple[Dict[str, List[Dict[str, Any]]], List[str], int]:
    """Compute exact marginal ranking lists for each slot across BOTH beam candidates AND all eligible pool items."""
    extra_sets: Set[str] = set(_collect_active_set_ids(groups, sets_registry))
    for bucket in raw_buckets.values():
        for _, it in bucket:
            sid = it.get("set_id")
            if sid and sid in sets_registry:
                extra_sets.add(sid)
    active_sets = sorted(extra_sets)
    set_to_idx = {sid: i for i, sid in enumerate(active_sets)}
    num_sets = len(active_sets)
    eval_count = 0

    chosen = [groups[i][1][best_indices[i]] for i in range(len(groups))]
    base_st = [sum(float(c["stats"].get(k, 0.0)) for c in chosen) for k in STAT_KEYS]
    base_sc = [0] * num_sets
    for c in chosen:
        v = _cand_set_vec(c, set_to_idx, num_sets)
        for j in range(num_sets):
            base_sc[j] += v[j]

    weapon_group_idx = next((i for i, (lbl, _) in enumerate(groups) if lbl == "Weapons"), -1)
    base_dw = float(chosen[weapon_group_idx].get("is_dw", 0.0)) if weapon_group_idx >= 0 else 0.0

    active_bonus_labels: List[str] = []
    for s_idx, cnt in enumerate(base_sc):
        if cnt <= 0:
            continue
        sdef = sets_registry[active_sets[s_idx]]
        for thresh, _, lbl in sdef["bonuses"]:
            if cnt >= thresh:
                active_bonus_labels.append(f"{sdef['name']} {lbl}")

    rankings: Dict[str, List[Dict[str, Any]]] = {}

    for g_idx, (label, cands) in enumerate(groups):
        cur_c = chosen[g_idx]
        cur_v = _cand_set_vec(cur_c, set_to_idx, num_sets)
        rem_st = [base_st[j] - float(cur_c["stats"].get(STAT_KEYS[j], 0.0)) for j in range(NUM_STATS)]
        rem_sc = [base_sc[j] - cur_v[j] for j in range(num_sets)]

        def eval_cand(cand: Dict[str, Any], dw_override: Optional[float] = None) -> float:
            nonlocal eval_count
            eval_count += 1
            cv = _cand_set_vec(cand, set_to_idx, num_sets)
            nst = [rem_st[j] + float(cand["stats"].get(STAT_KEYS[j], 0.0)) for j in range(NUM_STATS)]
            nsc = [rem_sc[j] + cv[j] for j in range(num_sets)]
            ndw = dw_override if dw_override is not None else (float(cand.get("is_dw", 0.0)) if g_idx == weapon_group_idx else base_dw)
            return evaluate_single_py(nst, nsc, active_sets, sets_registry, ndw, best_tree, wow_class, race, role, level)

        if label in ("Rings", "Trinkets"):
            best_by_item: Dict[int, Tuple[float, Dict[str, Any]]] = {}
            for pair in cands:
                sc = eval_cand(pair)
                for it in pair["items"]:
                    iid = it.get("id", 0)
                    if iid > 0 and (iid not in best_by_item or sc > best_by_item[iid][0]):
                        best_by_item[iid] = (sc, it)
            # Also evaluate every remaining eligible Ring/Trinket from the full pool paired with BiS partner #1
            bis_partner = cur_c["items"][0] if cur_c.get("items") else None
            if bis_partner:
                for _, raw_it in raw_buckets.get(label, []):
                    iid = raw_it.get("id", 0)
                    if iid <= 0 or iid in best_by_item:
                        continue
                    if iid == bis_partner.get("id") and raw_it.get("unique"):
                        continue
                    comb = {k: raw_it["stats"].get(k, 0.0) + bis_partner["stats"].get(k, 0.0) for k in STAT_KEYS}
                    sc = eval_cand({"items": [raw_it, bis_partner], "set_ids": [raw_it.get("set_id"), bis_partner.get("set_id")], "stats": comb})
                    best_by_item[iid] = (sc, raw_it)
            ordered = sorted(best_by_item.values(), key=lambda x: x[0], reverse=True)[:top_n]
            entry_list = [{"id": it["id"], "sc": round(sc, 1)} for sc, it in ordered]
            slot_a = "Finger0Slot" if label == "Rings" else "Trinket0Slot"
            slot_b = "Finger1Slot" if label == "Rings" else "Trinket1Slot"
            rankings[slot_a] = entry_list
            rankings[slot_b] = entry_list
        elif label == "Weapons":
            best_mh: Dict[int, Tuple[float, Dict[str, Any]]] = {}
            best_oh: Dict[int, Tuple[float, Dict[str, Any]]] = {}
            for wc in cands:
                sc = eval_cand(wc)
                mh = wc["mh"]
                if mh and mh.get("id", 0) > 0:
                    if mh["id"] not in best_mh or sc > best_mh[mh["id"]][0]:
                        best_mh[mh["id"]] = (sc, mh)
                oh = wc.get("oh")
                if oh and oh.get("id", 0) > 0:
                    if oh["id"] not in best_oh or sc > best_oh[oh["id"]][0]:
                        best_oh[oh["id"]] = (sc, oh)
            # Also score full-pool MH/2H and OH weapons against the BiS opposite hand (never stacking OH onto a 2H weapon!)
            bis_mh = cur_c.get("mh")
            bis_oh = cur_c.get("oh")
            best_1h_e = pick_top_enchants("Weapon1H", weights, level, 1, wow_class=wow_class)[0]
            best_2h_e = pick_top_enchants("WeaponFeral" if (wow_class == "Druid" and role == "melee_dps") else "Weapon2H", weights, level, 1, wow_class=wow_class)[0]
            for _, raw_it in raw_buckets.get("MainHandSlot", []):
                iid = raw_it.get("id", 0)
                if iid <= 0 or iid in best_mh:
                    continue
                if raw_it["slot"] == 17:
                    w_e = apply_enchant(raw_it, best_2h_e)
                    sc = eval_cand({"set_ids": [w_e.get("set_id")], "stats": w_e["stats"]}, dw_override=0.0)
                    best_mh[iid] = (sc, w_e)
                else:
                    w_e = apply_enchant(raw_it, best_1h_e)
                    if bis_oh and bis_oh.get("id", 0) > 0 and not (iid == bis_oh.get("id") and raw_it.get("unique")):
                        comb = {k: w_e["stats"].get(k, 0.0) + bis_oh["stats"].get(k, 0.0) for k in STAT_KEYS}
                        sc = eval_cand({"set_ids": [w_e.get("set_id"), bis_oh.get("set_id")], "stats": comb}, dw_override=base_dw)
                    else:
                        sc = eval_cand({"set_ids": [w_e.get("set_id")], "stats": w_e["stats"]}, dw_override=0.0)
                    best_mh[iid] = (sc, w_e)
            # Pick a valid 1H partner for SecondaryHandSlot ranking (if BiS MH is 2H, use top 1H weapon instead!)
            partner_1h = bis_mh if (bis_mh and bis_mh.get("id", 0) > 0 and bis_mh.get("slot") != 17) else None
            if partner_1h is None:
                best_1h_pair = None
                for sc_m, mh_m in best_mh.values():
                    if mh_m.get("slot") != 17 and (best_1h_pair is None or sc_m > best_1h_pair[0]):
                        best_1h_pair = (sc_m, mh_m)
                if best_1h_pair is not None:
                    partner_1h = best_1h_pair[1]
            if partner_1h and partner_1h.get("id", 0) > 0:
                best_sh_e = pick_top_enchants("Shield", weights, level, 1, wow_class=wow_class)[0]
                for _, raw_it in raw_buckets.get("SecondaryHandSlot", []):
                    iid = raw_it.get("id", 0)
                    if iid <= 0 or iid in best_oh:
                        continue
                    if iid == partner_1h.get("id") and raw_it.get("unique"):
                        continue
                    is_dw_w = 1.0 if (raw_it["slot"] == 13 or raw_it["class_id"] == 2) else 0.0
                    if is_dw_w:
                        oh_e = apply_enchant(raw_it, best_1h_e, as_offhand=True)
                    elif raw_it["slot"] == 14:
                        oh_e = apply_enchant(raw_it, best_sh_e)
                    else:
                        oh_e = {"id": iid, "name": raw_it["name"], "slot": raw_it["slot"], "set_id": raw_it.get("set_id"), "enchant_name": "Keine", "stats": raw_it["stats"]}
                    comb = {k: partner_1h["stats"].get(k, 0.0) + oh_e["stats"].get(k, 0.0) for k in STAT_KEYS}
                    sc = eval_cand({"set_ids": [partner_1h.get("set_id"), oh_e.get("set_id")], "stats": comb}, dw_override=is_dw_w)
                    best_oh[iid] = (sc, oh_e)

            rankings["MainHandSlot"] = [
                {"id": it["id"], "sc": round(sc, 1), "e": it.get("enchant_name", "")}
                for sc, it in sorted(best_mh.values(), key=lambda x: x[0], reverse=True)[:top_n]
            ]
            rankings["SecondaryHandSlot"] = [
                {"id": it["id"], "sc": round(sc, 1), "e": it.get("enchant_name", "")}
                for sc, it in sorted(best_oh.values(), key=lambda x: x[0], reverse=True)[:top_n]
            ]
        else:
            best_single: Dict[int, Tuple[float, Dict[str, Any]]] = {}
            for cand in cands:
                iid = cand.get("id", 0)
                if iid <= 0:
                    continue
                sc = eval_cand(cand)
                if iid not in best_single or sc > best_single[iid][0]:
                    best_single[iid] = (sc, cand)
            # Score EVERY remaining eligible pool item for this slot against BiS + Set Bonuses!
            top_ench = pick_top_enchants(
                "RangedWeapon" if label == "RangedSlot" else label, weights, level, 1, wow_class=wow_class
            )[0]
            for _, raw_it in raw_buckets.get(label, []):
                iid = raw_it.get("id", 0)
                if iid <= 0 or iid in best_single:
                    continue
                if label == "RangedSlot" and not (raw_it["class_id"] == 2 and raw_it["subclass_id"] in (2, 3, 18)):
                    cand_e = {"id": iid, "name": raw_it["name"], "slot": raw_it["slot"], "set_id": raw_it.get("set_id"), "enchant_name": "Keine", "stats": raw_it["stats"]}
                else:
                    cand_e = apply_enchant(raw_it, top_ench)
                sc = eval_cand(cand_e)
                best_single[iid] = (sc, cand_e)
            rankings[label] = [
                {"id": it["id"], "sc": round(sc, 1), "e": it.get("enchant_name", "")}
                for sc, it in sorted(best_single.values(), key=lambda x: x[0], reverse=True)[:top_n]
            ]

    return rankings, active_bonus_labels, eval_count


# ==============================================================================
# MAIN SIMULATION DRIVER & LUA 5.1 EMITTER
# ==============================================================================

def simulate_all_profiles(
    levels: Sequence[int] = (10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60),
    cache_path: Optional[Path] = None,
    allow_download: bool = True,
    beam_width: int = 25000,
    candidates_per_slot: int = 18,
    classes_filter: Optional[Sequence[str]] = None,
    log_fn=None,
    force_refresh: bool = False,
    sync_state: Optional[Any] = None,
    opener: Optional[Any] = None,
) -> Dict[str, Any]:
    """Run full-pool Gear + Set Bonus + Level-Aware Talent Simulation across all classes, roles & levels."""
    t0 = time.monotonic()
    device, backend_label = get_compute_device(log_fn=log_fn)
    pool, sets_registry = load_simulation_pool(
        cache_path=cache_path,
        allow_download=allow_download,
        log_fn=log_fn,
        force_refresh=force_refresh,
        sync_state=sync_state,
        opener=opener,
    )
    pool_by_id = {it["id"]: it for it in pool}

    if backend_label == "python-cpu":
        effective_beam = min(beam_width, 150)
        ench_per_slot = 1
    elif backend_label == "pytorch-cpu":
        effective_beam = min(beam_width, 4000)
        ench_per_slot = 2
    else:
        effective_beam = beam_width
        ench_per_slot = 2

    target_classes = [c for c in RACES_BY_CLASS.keys() if not classes_filter or c in classes_filter]
    profiles_out: Dict[str, Any] = {}
    referenced_items: Set[int] = set()
    referenced_sets: Set[str] = set()

    total_jobs = sum(len(ROLES_BY_CLASS[c]) for c in target_classes) * len(levels)
    total_evals = 0
    done = 0

    if log_fn:
        log_fn(
            f"[GearSim] Starte Simulation: {total_jobs} Profile ({len(target_classes)} Klassen x {len(levels)} Stufen) "
            f"| Backend={backend_label} | Beam={effective_beam:,} | Kandidaten/Slot={candidates_per_slot} | Pool={len(pool):,} Items, {len(sets_registry):,} Sets"
        )

    for wow_class in target_classes:
        cls_token = CLASS_TO_TOKEN[wow_class]
        default_race = RACES_BY_CLASS[wow_class][0]
        for role in ROLES_BY_CLASS[wow_class]:
            for level in levels:
                talents = get_level_scaled_talent_presets(wow_class, role, level)
                groups, weights, raw_buckets = build_slot_groups(
                    pool, wow_class, role, level,
                    candidates_per_slot=candidates_per_slot,
                    enchants_per_slot=ench_per_slot,
                )
                if device is not None and HAS_TORCH:
                    score, best_tree_name, best_idx, best_tree_obj, opt_evals = _run_optimizer_gpu(
                        groups, talents, sets_registry, wow_class, default_race, role, level, device, beam_width=effective_beam
                    )
                else:
                    score, best_tree_name, best_idx, best_tree_obj, opt_evals = _run_optimizer_py(
                        groups, talents, sets_registry, wow_class, default_race, role, level, beam_width=effective_beam
                    )

                rankings, active_sets_lbl, rank_evals = compute_per_slot_rankings(
                    groups, raw_buckets, weights, best_idx, best_tree_obj, sets_registry,
                    wow_class, default_race, role, level, top_n=12,
                )
                total_evals += opt_evals + rank_evals

                for slist in rankings.values():
                    for rec in slist:
                        iid = rec["id"]
                        referenced_items.add(iid)
                        it_meta = pool_by_id.get(iid)
                        if it_meta and it_meta.get("set_id"):
                            referenced_sets.add(it_meta["set_id"])

                pkey = f"{cls_token}:{role}:{level}"
                profiles_out[pkey] = {
                    "score": round(score, 1),
                    "tree": best_tree_name,
                    "pts": max(0, level - 9),
                    "sets": active_sets_lbl,
                    "w": {k: v for k, v in weights.items() if v > 0},
                    "r": rankings,
                }
                done += 1
                if log_fn and (done % 10 == 0 or done == total_jobs):
                    el = max(0.01, time.monotonic() - t0)
                    eta = (el / done) * (total_jobs - done)
                    log_fn(
                        f"[GearSim] [{done}/{total_jobs}] {cls_token} {role} Lvl {level} -> "
                        f"Score {score:.1f} ({best_tree_name}) | {total_evals:,} Kombis | ETA {eta:.0f}s"
                    )

    # Export compact item metadata + sources + all curated/referenced set bonuses
    items_out: Dict[int, Dict[str, Any]] = {}
    for iid in sorted(referenced_items | set(ITEM_SOURCES.keys())):
        it = pool_by_id.get(iid)
        if not it:
            continue
        entry: Dict[str, Any] = {
            "n": it["name"],
            "sl": it["slot"],
            "rl": it["req_level"],
        }
        if it.get("set_id"):
            entry["set"] = it["set_id"]
            referenced_sets.add(it["set_id"])
        src = it.get("source") or ITEM_SOURCES.get(iid)
        if src:
            entry["src"] = src
        items_out[iid] = entry

    sets_out: Dict[str, Dict[str, Any]] = {}
    for sid in sorted(referenced_sets | set(SIM_CLASSIC_SETS.keys())):
        sdef = sets_registry.get(sid)
        if not sdef:
            continue
        sets_out[sid] = {
            "n": sdef["name"],
            "items": list(sdef["items"]),
            "b": [{"c": th, "st": bs, "l": lb} for th, bs, lb in sdef["bonuses"]],
        }

    guides_out: Dict[str, Any] = {}
    for (cls_name, role), gdef in CLASS_ROLE_GUIDES.items():
        guides_out[f"{CLASS_TO_TOKEN[cls_name]}:{role}"] = gdef

    elapsed = time.monotonic() - t0
    if log_fn:
        log_fn(
            f"[GearSim] Fertig in {elapsed:.1f}s ({backend_label}): {len(profiles_out)} Profile, "
            f"{len(items_out)} Items, {len(sets_out)} Sets, {total_evals:,} Gear-Kombinationen ausgewertet."
        )

    return {
        "schema_version": "3.1",
        "game_version": "wow_forever_1.60.1",
        "generated_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "levels": list(levels),
        "backend": backend_label,
        "pool_size": len(pool),
        "sets_parsed": len(sets_registry),
        "evaluations": total_evals,
        "sets": sets_out,
        "items": items_out,
        "guides": guides_out,
        "profiles": profiles_out,
    }


def _lua_escape(s: str) -> str:
    return (
        s.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\r", "")
        .replace("\n", "\\n")
    )


def _to_lua(val: Any) -> str:
    if val is None:
        return "nil"
    if isinstance(val, bool):
        return "true" if val else "false"
    if isinstance(val, int):
        return str(val)
    if isinstance(val, float):
        if math.isnan(val) or math.isinf(val):
            return "0"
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


def write_gearsim_lua_file(path: Path, sim_data: Dict[str, Any]) -> int:
    """Write chunk-safe Lua 5.1 PluribusDB/Data/GearSimRankings.lua."""
    path.parent.mkdir(parents=True, exist_ok=True)
    lines: List[str] = [
        "-- Pluribus GearJudge :: Pre-Simulated Warcraft Forever (1.60.1) Gear Rankings, Set Bonuses, Talents & Spells",
        "-- Auto-generated by tools/fetch_wowhead_db.py (--sim-gear) -- DO NOT hand-edit.",
        "local DB = _G.PluribusDB",
        "local G = (DB and DB.GearSim) or _G.PluribusGearSimDB or {}",
        "if DB then DB.GearSim = G end",
        "_G.PluribusGearSimDB = G",
        (
            f'G._meta = {{ version = "{_lua_escape(str(sim_data.get("schema_version", "3.1")))}", '
            f'backend = "{_lua_escape(str(sim_data.get("backend", "python-cpu")))}", '
            f'generatedAt = "{_lua_escape(str(sim_data.get("generated_at", "")))}", '
            f'poolSize = {int(sim_data.get("pool_size", 0))}, '
            f'evaluations = {int(sim_data.get("evaluations", 0))}, '
            f'levels = {_to_lua(sim_data.get("levels", []))} }}'
        ),
        "G.sets = G.sets or {}",
        "G.items = G.items or {}",
        "G.guides = G.guides or {}",
        "G.profiles = G.profiles or {}",
        "local function _c(fn) fn(G) end",
    ]

    # Chunk sets (40 per chunk)
    set_entries = sorted(sim_data.get("sets", {}).items())
    for i in range(0, len(set_entries), 40):
        lines.append("_c(function(g)")
        for sid, sdef in set_entries[i : i + 40]:
            lines.append(f'g.sets["{_lua_escape(sid)}"]={_to_lua(sdef)}')
        lines.append("end)")

    # Chunk items (60 per chunk to stay well under Lua 5.1 constant limits)
    item_entries = sorted(sim_data.get("items", {}).items(), key=lambda kv: int(kv[0]))
    for i in range(0, len(item_entries), 60):
        lines.append("_c(function(g)")
        for iid, idata in item_entries[i : i + 60]:
            lines.append(f"g.items[{int(iid)}]={_to_lua(idata)}")
        lines.append("end)")

    # Chunk class+role talent & spell guides
    for gkey, gdef in sorted(sim_data.get("guides", {}).items()):
        lines.append("_c(function(g)")
        lines.append(f'g.guides["{_lua_escape(gkey)}"]={_to_lua(gdef)}')
        lines.append("end)")

    # Chunk simulated profiles (10 per chunk)
    prof_entries = sorted(sim_data.get("profiles", {}).items())
    for i in range(0, len(prof_entries), 10):
        lines.append("_c(function(g)")
        for pkey, pdata in prof_entries[i : i + 10]:
            lines.append(f'g.profiles["{_lua_escape(pkey)}"]={_to_lua(pdata)}')
        lines.append("end)")

    lines.append("")
    content = "\n".join(lines)
    try:
        import sync_manager as _sm  # type: ignore

        _, nbytes = _sm.write_text_if_changed(path, content, ignore_timestamp=True)
        return nbytes
    except Exception:
        path.write_text(content, encoding="utf-8")
        return len(content.encode("utf-8"))


def run_gear_sim_self_test() -> List[str]:
    """Verify Warcraft Forever 1.60.1 set/stat parsing, Set Bonus synergy, Level-aware scaling & Lua export."""
    failures: List[str] = []

    # 1. Verify Warcraft Forever `Set :` tooltip parsing AND zero set-bonus leakage into single-item base stats
    sample_set_html = (
        '<table><tr><td><!--nstart--><b class="q4">Breastplate of Glory</b><!--nend-->'
        '<span class="q"><br>Item Level <!--ilvl-->65</span>'
        '<table width="100%"><tr><td>Chest</td><th><!--scstart4:4--><span class="q1">Plate</span><!--scend--></th></tr></table>'
        '<span><!--amr-->738 Armor</span><br><span>+12 Strength</span></td></tr></table>'
        '<table><tr><td>Requires Level <!--rlvl-->60<br>'
        '<span class="q2">Equip: Increases your attack speed and casting speed by 1%.</span><br>'
        '<span class="q2">Equip: Reduces chance to be Dodged or Parried by 1.1%.</span><br>'
        '<span class="q2">Restores +4 mana per 5 sec.</span><br>'
        '<br /><span class="q"><a href="/forever/item-set=2102/battlegear-of-glory" class="q">Battlegear of Glory</a> (0/6)</span>'
        '<div class="q0 indent"><span><!--si280902--><a href="/forever/item=280902">Breastplate of Glory</a></span></div>'
        '<br /><span class="q0"><span>(2) Set : <a href="/forever/spell=1">Increases your attack speed and casting speed by 2%.</a></span>'
        '<br /><span>(4) Set : <a href="/forever/spell=2">+50 Attack Power.</a></span></span></td></tr></table>'
    )
    slug, sname, members, sbonuses = parse_set_info_from_tooltip(sample_set_html)
    if sname != "Battlegear of Glory" or 280902 not in members or len(sbonuses) < 2:
        failures.append(f"Forever Set : parser failed: slug={slug}, name={sname}, members={members}, bonuses={sbonuses}")
    base_only = sample_set_html[: sample_set_html.rfind("<br", 0, sample_set_html.find("item-set="))]
    base_plain = re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", re.sub(r"<!--.*?-->", "", base_only)))
    base_st = parse_stats_from_text(base_plain, include_school_sp=True)
    if abs(base_st["haste"] - 1.0) > 1e-6:
        failures.append(f"Forever Haste parse/leak error: expected 1.0 (not 3.0), got {base_st['haste']}")
    if abs(base_st["expertise"] - 1.1) > 1e-6 or abs(base_st["mp5"] - 4.0) > 1e-6 or base_st["ap"] > 0:
        failures.append(f"Forever Expertise/MP5/Set-leak error: {base_st}")

    # 2. Verify Set Bonus synergy: Devilsaur 2pc (+2% Hit) MUST win Rogue melee_dps at Lvl 60
    sim = simulate_all_profiles(
        levels=[20, 60],
        cache_path=Path("/nonexistent_selftest_forever_cache.json"),
        allow_download=False,
        beam_width=200,
        candidates_per_slot=12,
        classes_filter=["Rogue", "Warrior"],
    )
    rogue60 = sim["profiles"].get("ROGUE:melee_dps:60")
    if not rogue60:
        failures.append("GearSim missing ROGUE:melee_dps:60 profile")
    else:
        top_legs = (rogue60["r"].get("LegsSlot") or [{}])[0].get("id")
        top_hands = (rogue60["r"].get("HandsSlot") or [{}])[0].get("id")
        if top_legs != 15062 or top_hands != 15063:
            failures.append(f"Devilsaur 2pc Set Bonus failed to win Rogue Lvl 60 Legs/Hands (got legs={top_legs}, hands={top_hands})")
        if not any("Teufelssaurier" in s for s in rogue60.get("sets", [])):
            failures.append(f"Devilsaur 2pc Set Bonus not recorded in active sets: {rogue60.get('sets')}")

    # 3. Verify Level-aware filtering & talent point scaling at Lvl 20
    warr20 = sim["profiles"].get("WARRIOR:melee_dps:20")
    if not warr20:
        failures.append("GearSim missing WARRIOR:melee_dps:20 profile")
    else:
        if warr20.get("pts") != 11:
            failures.append(f"Warrior Lvl 20 should have 11 talent points, got {warr20.get('pts')}")
        for sl, slist in warr20["r"].items():
            for rec in slist:
                im = sim["items"].get(rec["id"])
                if im and im.get("rl", 1) > 20:
                    failures.append(f"Level-leak in WARRIOR:melee_dps:20 {sl}: item {rec['id']} requires Lvl {im['rl']}")

    # 4. Verify guides & evaluation counter
    if "WARRIOR:melee_dps" not in sim["guides"] or not sim["guides"]["WARRIOR:melee_dps"].get("rotation"):
        failures.append("GearSim missing Warrior rotation/spell recommendations")
    if sim.get("evaluations", 0) < 500:
        failures.append(f"GearSim evaluated suspiciously few combinations: {sim.get('evaluations')}")

    return failures


if __name__ == "__main__":
    import argparse
    p = argparse.ArgumentParser(description="Pluribus GearJudge GPU/CPU Simulator (Warcraft Forever 1.60.1)")
    p.add_argument("--levels", type=str, default="10,15,20,25,30,35,40,45,50,55,60", help="Comma-separated levels or range (e.g. '10,15,20,25,30,35,40,45,50,55,60' or '1-60')")
    p.add_argument("--forever-cache", type=Path, default=None, help="Path to Forever_Cache.json (auto-located & downloaded by default)")
    p.add_argument("--offline", "--no-download", dest="offline", action="store_true", help="Skip downloading Forever_Cache.json (use local cache or curated seed only)")
    p.add_argument("--download", action="store_true", help="Force-enable Forever_Cache.json download (enabled by default)")
    p.add_argument("--beam", type=int, default=25000, help="Beam width (default: 25000 on GPU, auto-scaled on CPU)")
    p.add_argument("--candidates", type=int, default=18, help="Diverse candidates per slot for beam search (default: 18)")
    p.add_argument("--classes", type=str, default="", help="Optional comma-separated class filter (e.g. 'Warrior,Rogue')")
    p.add_argument("--lua-out", type=Path, default=Path("PluribusDB/Data/GearSimRankings.lua"), help="Lua output path")
    p.add_argument("--json-out", type=Path, default=None, help="Optional JSON output path")
    args = p.parse_args()

    lvls: List[int] = []
    for part in args.levels.split(","):
        part = part.strip()
        if "-" in part:
            a, b = part.split("-", 1)
            if a.isdigit() and b.isdigit():
                lvls.extend(range(max(1, int(a)), min(60, int(b)) + 1))
        elif part.isdigit():
            lvls.append(max(1, min(60, int(part))))
    lvls = sorted(set(lvls)) or [10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60]
    cls_filter = [c.strip() for c in args.classes.split(",") if c.strip()] or None

    res = simulate_all_profiles(
        levels=lvls,
        cache_path=args.forever_cache,
        allow_download=not args.offline,
        beam_width=args.beam,
        candidates_per_slot=args.candidates,
        classes_filter=cls_filter,
        log_fn=print,
    )
    nb = write_gearsim_lua_file(args.lua_out, res)
    print(f"[GearSim] Wrote {args.lua_out} ({nb:,} bytes)")
    if args.json_out:
        args.json_out.parent.mkdir(parents=True, exist_ok=True)
        args.json_out.write_text(json.dumps(res, indent=2, ensure_ascii=False), encoding="utf-8")
        print(f"[GearSim] Wrote {args.json_out}")
