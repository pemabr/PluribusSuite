#!/usr/bin/env python3
"""
Pluribus Warcraft Forever (1.60.1) Database & NavMesh Builder (v2.2.0)
============================================================================
Builds a standalone, zero-dependency Warcraft Forever (1.60.1 / TOC 16001)
database + terrain NavMesh addon (`PluribusDB`) inside
`tools/PluribusDB/` and optional drop-in NavMesh Lua for
`PluribusNavigation`.

STRICT WARCRAFT FOREVER PROTECTION (Default):
  - NEVER silently downloads WoW Classic Era (1.15.x), Season of Discovery (SoD),
    TBC (2.5.x), or WotLK datasets by accident!
  - First checks for authentic Warcraft Forever `1.60.*` DB2 data (via local
    `--forever-db2-dir` CSV exports or a `1.60.*` build on `wago.tools`).
  - Strips out Season of Discovery runes/incursions/Chronoboon, Hardcore-only
    entries, TBC/Outland/WotLK/Retail items/quests/spells/zones, and GM/DNT stubs.
  - Legacy Classic 1-60 baseline mirrors (`pfQuest` / `wow-classic-items`) and
    Wowhead Classic tooltips are DISABLED by default and only used if you
    explicitly opt in via `--allow-classic-base` (still strictly filtered!).

WARCRAFT FOREVER MAP DATA -> LUA CONVEX-POLYGON NAVMESH EXTRACTOR:
  - Reads local Warcraft Forever map data directly from `--wow-dir` or `--maps-dir`
    with ZERO third-party Python dependencies (pure Python stdlib):
      1. Loose/extracted WoW `.adt` terrain tiles (Azeroth / Kalimdor)
      2. Pre-extracted Recast/Detour `.mmtile` (`mmaps/` -- preserves native convex polygons!)
         or MaNGOS `.map` (`maps/`)
      3. Native WoW CASC storage (`Data/data/*.idx` + `Data/data/data.*` + `.build.info`)
      4. Legacy `.mpq` archives (`terrain.MPQ` / `patch*.MPQ`)
  - Decomposes walkable terrain by surface type (`0=ground`, `1=water`, `2=steep <=50 deg`)
    into strictly **convex polygons** with shared portal edges (`v`, `p`, `a`, `b`),
    enabling straight-line interior movement, exact travel/mount/swim speed weighting,
    and Simple Stupid Funnel string-pulling inside `PluribusNavigation`.
  - Strictly limited to Classic Azeroth (Map 0) & Kalimdor (Map 1) zones!

Usage:
  python tools/fetch_wowhead_db.py --wow-dir "C:\\Program Files (x86)\\World of Warcraft\\_forever_"
      Extracts Warcraft Forever map data into Lua NavMesh + builds PluribusDB.

  python tools/fetch_wowhead_db.py --wow-dir "C:\\Games\\World of Warcraft" --nav-only
      Fast NavMesh-only run: reads WoW Forever map data and writes Data/NavMesh.lua
      (and optional --nav-out PluribusNavigation/Data/ExtractedNavMesh.lua).

  python tools/fetch_wowhead_db.py --maps-dir ./extracted_maps --nav-only
      Builds Lua NavMesh directly from loose .adt, .map, or .mmtile files.

  python tools/fetch_wowhead_db.py --forever-db2-dir ./forever_db2_csv
      Compiles 100% pure Warcraft Forever 1.60.1 data from exported DB2 CSVs.

  python tools/fetch_wowhead_db.py --allow-classic-base --locale deDE
      Opt-in: merges shared 1-60 baseline tables with strict SoD/TBC exclusion.

  python tools/fetch_wowhead_db.py --seed-only
      Instant offline build (<1s) using only the curated Warcraft Forever seed.

  python tools/fetch_wowhead_db.py --self-test
      Runs Forever filter tests + binary ADT -> NavMesh -> Lua verification tests.
"""

from __future__ import annotations

import argparse
import bisect
import csv
import datetime
import heapq
import html
import io
import json
import math
import os
import re
import shutil
import socket
import struct
import sys
import tempfile
import time
import urllib.error
import urllib.request
import zlib
from pathlib import Path
from typing import Any, Callable, Dict, Iterable, List, Optional, Sequence, Set, Tuple

SCRIPT_VERSION = "2.2.0"
FOREVER_INTERFACE_TOC = "16001"
FOREVER_VERSION_PREFIX = "1.60."
SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent
DEFAULT_OUT_DIR = REPO_ROOT / "PluribusDB"
DEFAULT_CACHE_DIR = SCRIPT_DIR / ".wowhead_cache"


def _load_sync_manager() -> Any:
    if str(SCRIPT_DIR) not in sys.path:
        sys.path.insert(0, str(SCRIPT_DIR))
    import sync_manager as _sm  # type: ignore

    return _sm

USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
)

# Optional live tooltip endpoint (ONLY used when --wowhead-enrich + --allow-classic-base are set)
WOWHEAD_TOOLTIP_URL = "https://nether.wowhead.com/classic/tooltip/{kind}/{entity_id}?dataEnv=4&locale={locale_id}"
WOWHEAD_PAGE_URL = "https://www.wowhead.com/classic/{kind}={entity_id}"
WOWHEAD_LOCALE_IDS = {"enUS": 0, "deDE": 3}

# Legacy 1-60 baseline mirrors (ONLY downloaded when user explicitly passes --allow-classic-base)
PFQUEST_BASE = "https://raw.githubusercontent.com/shagu/pfQuest/master/db"
BULK_URLS = {
    "zones_enUS": f"{PFQUEST_BASE}/enUS/zones.lua",
    "zones_deDE": f"{PFQUEST_BASE}/deDE/zones.lua",
    "items_enUS": f"{PFQUEST_BASE}/enUS/items.lua",
    "items_deDE": f"{PFQUEST_BASE}/deDE/items.lua",
    "quests_enUS": f"{PFQUEST_BASE}/enUS/quests.lua",
    "quests_deDE": f"{PFQUEST_BASE}/deDE/quests.lua",
    "quests_data": f"{PFQUEST_BASE}/quests.lua",
    "units_enUS": f"{PFQUEST_BASE}/enUS/units.lua",
    "units_deDE": f"{PFQUEST_BASE}/deDE/units.lua",
    "units_data": f"{PFQUEST_BASE}/units.lua",
    "objects_enUS": f"{PFQUEST_BASE}/enUS/objects.lua",
    "objects_deDE": f"{PFQUEST_BASE}/deDE/objects.lua",
    "objects_data": f"{PFQUEST_BASE}/objects.lua",
    "classic_items_json": "https://raw.githubusercontent.com/nexus-devs/wow-classic-items/master/data/json/data.json",
    "classic_talents_json": "https://raw.githubusercontent.com/nexus-devs/wow-classic-items/master/data/json/talents.json",
    "wago_builds": "https://wago.tools/api/builds",
}

# Strict non-Forever exclusion patterns (Season of Discovery, Hardcore/Era-only, TBC, WotLK, Retail, GM stubs)
NON_FOREVER_NAME_KEYWORDS: Tuple[str, ...] = (
    # Season of Discovery (SoD) & Classic-Era-only mechanics
    "engrave ",
    "rune of ",
    "waylaid supplies",
    "nightmare incursion",
    "emerald warden",
    "blood moon",
    "stranglethorn blood",
    "tarnished undermine real",
    "scarlet enclave",
    "demon fall canyon",
    "chronoboon",
    "supercharged chronoboon",
    "boon of blackfathom",
    "spark of inspiration",
    "fervor of the temple explorer",
    "might of stormwind",
    "soul of iron",
    "mak'gora",
    "self-found",
    "season of discovery",
    "season of mastery",
    "supply officer",
    "wild offering",
    "reals vendor",
    "world buff displacer",
    # TBC / Outland / WotLK / Retail leaks
    "outland",
    "hellfire peninsula",
    "zangarmarsh",
    "terokkar forest",
    "nagrand",
    "blade's edge",
    "netherstorm",
    "shadowmoon valley",
    "shattrath",
    "eversong woods",
    "ghostlands",
    "silvermoon city",
    "azuremyst",
    "bloodmyst",
    "exodar",
    "isle of quel'danas",
    "karazhan",
    "gruul's lair",
    "magtheridon",
    "serpentshrine",
    "tempest keep",
    "black temple",
    "sunwell plateau",
    "zul'aman",
    "northrend",
    "borean tundra",
    "howling fjord",
    "dragonblight",
    "grizzly hills",
    "zul'drak",
    "sholazar basin",
    "storm peaks",
    "icecrown",
    "ulduar",
    "death knight",
    "draenei",
    "blood elf",
    "jewelcrafting",
    "inscription",
    "fel iron",
    "adamantite",
    "khorium",
    "cobalt ore",
    "saronite",
    "titanium vein",
    "felweed",
    "dreaming glory",
    "terocone",
    "mana thistle",
    "netherbloom",
    "ragveil",
    "ancient lichen",
    "nightmare vine",
    "netherweave",
    "frostweave",
    # GM / Placeholder / Test stubs
    "(only gm",
    "[dnt]",
    "[ph]",
    "<unused>",
    "deprecated",
    "new test again",
    "doodad_",
    "(old)",
    "(test)",
    "(dnd)",
)

NON_FOREVER_ZONES: Tuple[str, ...] = (
    "outland",
    "hellfire",
    "zangarmarsh",
    "terokkar",
    "nagrand",
    "blade's edge",
    "netherstorm",
    "shadowmoon valley",
    "shattrath",
    "eversong",
    "ghostlands",
    "silvermoon",
    "azuremyst",
    "bloodmyst",
    "exodar",
    "quel'danas",
    "karazhan",
    "gruul",
    "magtheridon",
    "serpentshrine",
    "tempest keep",
    "black temple",
    "sunwell",
    "zul'aman",
    "northrend",
    "borean",
    "howling fjord",
    "dragonblight",
    "grizzly hills",
    "zul'drak",
    "sholazar",
    "storm peaks",
    "icecrown",
    "ulduar",
    "scherbenwelt",
    "höllenfeuer",
    "zangarmarschen",
    "wälder von terokkar",
    "schergrat",
    "nethersturm",
    "schattenmondtal",
    "immensangwald",
    "geisterlande",
    "silbermond",
    "azurmythos",
    "blutmythos",
    "nordend",
    "eiskrone",
)


def is_excluded_non_forever_entry(
    kind: str,
    entity_id: int,
    name: str,
    *,
    zone: str = "",
    zones: Optional[Sequence[str]] = None,
    level: Optional[int] = None,
    from_classic_fallback: bool = False,
) -> bool:
    """Return True if an entry belongs to Classic Era/SoD, TBC, WotLK, Retail, or GM/test stubs."""
    low = (name or "").strip().lower()
    if not low:
        return True
    if low.startswith("zzold") or low.startswith("ph ") or low.startswith("test "):
        return True
    for kw in NON_FOREVER_NAME_KEYWORDS:
        if kw in low:
            return True

    # Zone checks (block Outland / Northrend / TBC / WotLK zones)
    zone_checks: List[str] = []
    if zone:
        zone_checks.append(zone.lower())
    if zones:
        zone_checks.extend(str(z).lower() for z in zones if z)
    for zlow in zone_checks:
        for bad_z in NON_FOREVER_ZONES:
            if bad_z in zlow:
                return True

    # Level checks (Warcraft Forever max character level is 60; raid bosses are 63)
    if level is not None and level > 63:
        return True

    # Strict ID ceiling when reading legacy Classic-Era / SoD / TBC fallback sources
    if from_classic_fallback:
        if kind == "item" and entity_id > 24500:
            return True
        if kind == "quest" and entity_id >= 9700:
            return True
        if kind == "spell" and entity_id >= 35000:
            return True
        if kind == "npc" and entity_id >= 19000:
            return True
        if kind == "object" and entity_id >= 183000:
            return True

    return False


def is_forbidden_entity(entity_id: int, name: str = "", kind: str = "entity") -> bool:
    """2-arg compatibility filter for datadump_importer.merge_dumps_into_db(is_forbidden_fn=...)."""
    try:
        eid = int(entity_id)
    except (TypeError, ValueError):
        eid = 0
    return is_excluded_non_forever_entry(kind, eid, name or "", from_classic_fallback=False)


QUALITY_NAME_TO_INT = {
    "poor": 0,
    "common": 1,
    "uncommon": 2,
    "rare": 3,
    "epic": 4,
    "legendary": 5,
    "artifact": 6,
}

# Known Classic Era gathering node keywords -> (profession, required skill)
GATHERING_HINTS: List[Tuple[str, str, int]] = [
    ("black lotus", "Herbalism", 300),
    ("icecap", "Herbalism", 290),
    ("plaguebloom", "Herbalism", 285),
    ("mountain silversage", "Herbalism", 280),
    ("dreamfoil", "Herbalism", 270),
    ("golden sansam", "Herbalism", 260),
    ("gromsblood", "Herbalism", 250),
    ("ghost mushroom", "Herbalism", 245),
    ("blindweed", "Herbalism", 235),
    ("sungrass", "Herbalism", 230),
    ("arthas' tears", "Herbalism", 220),
    ("purple lotus", "Herbalism", 210),
    ("firebloom", "Herbalism", 205),
    ("khadgar's whisker", "Herbalism", 185),
    ("goldthorn", "Herbalism", 170),
    ("fadeleaf", "Herbalism", 160),
    ("wintersbite", "Herbalism", 195),
    ("liferoot", "Herbalism", 150),
    ("kingsblood", "Herbalism", 125),
    ("wild steelbloom", "Herbalism", 115),
    ("grave moss", "Herbalism", 120),
    ("bruiseweed", "Herbalism", 100),
    ("stranglekelp", "Herbalism", 85),
    ("briarthorn", "Herbalism", 70),
    ("mageroyal", "Herbalism", 50),
    ("earthroot", "Herbalism", 15),
    ("silverleaf", "Herbalism", 1),
    ("peacebloom", "Herbalism", 1),
    ("rich thorium", "Mining", 275),
    ("small thorium", "Mining", 245),
    ("thorium vein", "Mining", 245),
    ("ooze covered rich thorium", "Mining", 275),
    ("ooze covered thorium", "Mining", 245),
    ("dark iron deposit", "Mining", 230),
    ("truesilver deposit", "Mining", 230),
    ("mithril deposit", "Mining", 175),
    ("gold vein", "Mining", 155),
    ("iron deposit", "Mining", 125),
    ("silver vein", "Mining", 75),
    ("tin vein", "Mining", 65),
    ("copper vein", "Mining", 1),
    ("incendicite mineral vein", "Mining", 65),
    ("floating wreckage", "Fishing", 205),
    ("school of", "Fishing", 100),
    ("patch of elemental water", "Fishing", 205),
    ("oil spill", "Fishing", 150),
    ("solid chest", "Treasure", 0),
    ("battered chest", "Treasure", 0),
    ("large iron bound chest", "Treasure", 0),
    ("large mithril bound chest", "Treasure", 0),
    ("large solid chest", "Treasure", 0),
    ("footlocker", "Treasure", 0),
]

# ---------------------------------------------------------------------------
# Curated Classic Era Seed Dataset
# Ensures iconic raid items, attunements, bosses, nodes, and world buffs
# always have hand-verified Classic metadata (and powers --seed-only mode).
# ---------------------------------------------------------------------------

SEED_ITEMS: Dict[int, Dict[str, Any]] = {
    19019: {"name": "Thunderfury, Blessed Blade of the Windseeker", "q": 5, "ilvl": 80, "slot": "One-Hand", "class": "Sword", "src": "Molten Core / Quest"},
    17182: {"name": "Sulfuras, Hand of Ragnaros", "q": 5, "ilvl": 80, "slot": "Two-Hand", "class": "Mace", "src": "Molten Core / Blacksmithing"},
    22589: {"name": "Atiesh, Greatstaff of the Guardian", "q": 5, "ilvl": 90, "slot": "Two-Hand", "class": "Staff", "src": "Naxxramas / Quest"},
    19364: {"name": "Ashkandi, Greatsword of the Brotherhood", "q": 4, "ilvl": 81, "slot": "Two-Hand", "class": "Sword", "src": "Blackwing Lair - Nefarian"},
    19379: {"name": "Neltharion's Tear", "q": 4, "ilvl": 83, "slot": "Trinket", "class": "Trinket", "src": "Blackwing Lair - Nefarian"},
    19370: {"name": "Chromatically Tempered Sword", "q": 4, "ilvl": 77, "slot": "One-Hand", "class": "Sword", "src": "Blackwing Lair - Chromaggus"},
    19349: {"name": "Elementium Reinforced Bulwark", "q": 4, "ilvl": 77, "slot": "Off-Hand", "class": "Shield", "src": "Blackwing Lair - Chromaggus"},
    19344: {"name": "Natural Alignment Crystal", "q": 4, "ilvl": 77, "slot": "Trinket", "class": "Trinket", "src": "Blackwing Lair - Chromaggus"},
    18821: {"name": "Quick Strike Ring", "q": 4, "ilvl": 67, "slot": "Finger", "class": "Ring", "src": "Molten Core"},
    18820: {"name": "Talisman of Ephemeral Power", "q": 4, "ilvl": 66, "slot": "Trinket", "class": "Trinket", "src": "Molten Core"},
    18803: {"name": "Finkle's Lava Dredger", "q": 4, "ilvl": 70, "slot": "Two-Hand", "class": "Mace", "src": "Molten Core - Majordomo"},
    17076: {"name": "Bonereaver's Edge", "q": 4, "ilvl": 77, "slot": "Two-Hand", "class": "Sword", "src": "Molten Core - Ragnaros"},
    18423: {"name": "Head of Onyxia", "q": 4, "ilvl": 60, "slot": "Quest", "class": "Quest", "src": "Onyxia's Lair"},
    18404: {"name": "Onyxia Tooth Pendant", "q": 4, "ilvl": 74, "slot": "Neck", "class": "Neck", "src": "Quest: Victory for the Alliance / For All To See"},
    11815: {"name": "Hand of Justice", "q": 3, "ilvl": 58, "slot": "Trinket", "class": "Trinket", "src": "Blackrock Depths - Emperor Dagran Thaurissan"},
    11726: {"name": "Savage Gladiator Chain", "q": 4, "ilvl": 57, "slot": "Chest", "class": "Mail", "src": "Blackrock Depths - Gorosh the Dervish"},
    13965: {"name": "Blackhand's Breadth", "q": 3, "ilvl": 63, "slot": "Trinket", "class": "Trinket", "src": "Quest: General Drakkisath's Demise"},
    12940: {"name": "Dal'Rend's Sacred Charge", "q": 3, "ilvl": 63, "slot": "Main Hand", "class": "Sword", "src": "UBRS - Warchief Rend Blackhand"},
    12939: {"name": "Dal'Rend's Tribal Guardian", "q": 3, "ilvl": 63, "slot": "Off Hand", "class": "Sword", "src": "UBRS - Warchief Rend Blackhand"},
    13353: {"name": "Baron Rivendare's Runeblade", "q": 4, "ilvl": 63, "slot": "Two-Hand", "class": "Sword", "src": "Stratholme - Baron Rivendare"},
    12640: {"name": "Lionheart Helm", "q": 4, "ilvl": 61, "slot": "Head", "class": "Plate", "src": "Blacksmithing (300)"},
    14551: {"name": "Edgemaster's Handguards", "q": 4, "ilvl": 49, "slot": "Hands", "class": "Mail", "src": "World Drop (BoE)"},
    21221: {"name": "Eye of C'Thun", "q": 4, "ilvl": 88, "slot": "Quest", "class": "Quest", "src": "Temple of Ahn'Qiraj - C'Thun"},
    21670: {"name": "Badge of the Swarmguard", "q": 4, "ilvl": 76, "slot": "Trinket", "class": "Trinket", "src": "Temple of Ahn'Qiraj - Battleguard Sartura"},
    22691: {"name": "Corrupted Ashbringer", "q": 4, "ilvl": 86, "slot": "Two-Hand", "class": "Sword", "src": "Naxxramas - Four Horsemen"},
    23054: {"name": "Gressil, Dawn of Ruin", "q": 4, "ilvl": 89, "slot": "One-Hand", "class": "Sword", "src": "Naxxramas - Kel'Thuzad"},
    16309: {"name": "Drakefire Amulet", "q": 3, "ilvl": 60, "slot": "Neck", "class": "Key", "src": "Onyxia Attunement Quest"},
    12344: {"name": "Seal of Ascension", "q": 3, "ilvl": 60, "slot": "Finger", "class": "Key", "src": "UBRS Attunement Quest"},
    11000: {"name": "Shadowforge Key", "q": 2, "ilvl": 52, "slot": "Key", "class": "Key", "src": "Blackrock Depths - Franclorn Forgewright"},
    13704: {"name": "Skeleton Key", "q": 2, "ilvl": 58, "slot": "Key", "class": "Key", "src": "Scholomance Attunement"},
    12382: {"name": "Key to the City", "q": 2, "ilvl": 58, "slot": "Key", "class": "Key", "src": "Stratholme - Magistrate Barthilas"},
    9240:  {"name": "Mallet of Zul'Farrak", "q": 2, "ilvl": 45, "slot": "Main Hand", "class": "Key", "src": "The Hinterlands - Altar of Zul"},
    17191: {"name": "Scepter of Celebras", "q": 2, "ilvl": 49, "slot": "Key", "class": "Key", "src": "Maraudon Quest"},
    13510: {"name": "Flask of the Titans", "q": 1, "ilvl": 60, "slot": "Consumable", "class": "Flask", "src": "Alchemy (300)"},
    13512: {"name": "Flask of Supreme Power", "q": 1, "ilvl": 60, "slot": "Consumable", "class": "Flask", "src": "Alchemy (300)"},
    13511: {"name": "Flask of Distilled Wisdom", "q": 1, "ilvl": 60, "slot": "Consumable", "class": "Flask", "src": "Alchemy (300)"},
    13442: {"name": "Mighty Rage Potion", "q": 1, "ilvl": 51, "slot": "Consumable", "class": "Potion", "src": "Alchemy (255)"},
    13444: {"name": "Major Mana Potion", "q": 1, "ilvl": 55, "slot": "Consumable", "class": "Potion", "src": "Alchemy (295)"},
    13446: {"name": "Major Healing Potion", "q": 1, "ilvl": 55, "slot": "Consumable", "class": "Potion", "src": "Alchemy (275)"},
    13457: {"name": "Greater Fire Protection Potion", "q": 1, "ilvl": 58, "slot": "Consumable", "class": "Potion", "src": "Alchemy (290)"},
    13458: {"name": "Greater Nature Protection Potion", "q": 1, "ilvl": 58, "slot": "Consumable", "class": "Potion", "src": "Alchemy (290)"},
    13459: {"name": "Greater Shadow Protection Potion", "q": 1, "ilvl": 58, "slot": "Consumable", "class": "Potion", "src": "Alchemy (290)"},
    13462: {"name": "Purification Potion", "q": 1, "ilvl": 57, "slot": "Consumable", "class": "Potion", "src": "Alchemy (285)"},
    9187:  {"name": "Elixir of Greater Agility", "q": 1, "ilvl": 48, "slot": "Consumable", "class": "Elixir", "src": "Alchemy (240)"},
    13452: {"name": "Elixir of the Mongoose", "q": 1, "ilvl": 56, "slot": "Consumable", "class": "Elixir", "src": "Alchemy (280)"},
    13468: {"name": "Black Lotus", "q": 2, "ilvl": 60, "slot": "Reagent", "class": "Herb", "src": "Herbalism (300) - EPL/Winterspring/Silithus/BS"},
    13465: {"name": "Mountain Silversage", "q": 1, "ilvl": 56, "slot": "Reagent", "class": "Herb", "src": "Herbalism (280)"},
    13466: {"name": "Plaguebloom", "q": 1, "ilvl": 57, "slot": "Reagent", "class": "Herb", "src": "Herbalism (285)"},
    13467: {"name": "Icecap", "q": 1, "ilvl": 58, "slot": "Reagent", "class": "Herb", "src": "Herbalism (290)"},
    13463: {"name": "Dreamfoil", "q": 1, "ilvl": 54, "slot": "Reagent", "class": "Herb", "src": "Herbalism (270)"},
    12363: {"name": "Arcane Crystal", "q": 2, "ilvl": 55, "slot": "Reagent", "class": "Ore", "src": "Rich Thorium Vein (Mining 275)"},
    10620: {"name": "Thorium Ore", "q": 1, "ilvl": 50, "slot": "Reagent", "class": "Ore", "src": "Thorium Vein (Mining 245)"},
    3858:  {"name": "Mithril Ore", "q": 1, "ilvl": 35, "slot": "Reagent", "class": "Ore", "src": "Mithril Deposit (Mining 175)"},
    12360: {"name": "Arcanite Bar", "q": 2, "ilvl": 58, "slot": "Reagent", "class": "Metal", "src": "Alchemy Transmute (275)"},
    20725: {"name": "Nexus Crystal", "q": 4, "ilvl": 60, "slot": "Reagent", "class": "Enchanting", "src": "Disenchanting Epics"},
    14344: {"name": "Large Brilliant Shard", "q": 3, "ilvl": 55, "slot": "Reagent", "class": "Enchanting", "src": "Disenchanting 51-60 Rares"},
    12808: {"name": "Essence of Undeath", "q": 2, "ilvl": 55, "slot": "Reagent", "class": "Elemental", "src": "Stratholme / Scholomance / EPL"},
    7078:  {"name": "Essence of Fire", "q": 2, "ilvl": 55, "slot": "Reagent", "class": "Elemental", "src": "Molten Core / Burning Steppes"},
    7080:  {"name": "Essence of Water", "q": 2, "ilvl": 55, "slot": "Reagent", "class": "Elemental", "src": "Felwood / EPL / Azshara"},
    12803: {"name": "Living Essence", "q": 2, "ilvl": 55, "slot": "Reagent", "class": "Elemental", "src": "Un'Goro / Felwood / Dire Maul"},
    14047: {"name": "Runecloth", "q": 1, "ilvl": 50, "slot": "Reagent", "class": "Cloth", "src": "Level 50-60 Humanoids"},
}

SEED_QUESTS: Dict[int, Dict[str, Any]] = {
    7848: {"name": "Attunement to the Core", "lvl": 60, "min": 55, "zone": "Blackrock Mountain", "side": "Both", "giver": "Lothos Riftwaker", "x": 38, "y": 54},
    7761: {"name": "Blackhand's Command", "lvl": 60, "min": 55, "zone": "Blackrock Mountain", "side": "Both", "giver": "Quartermaster Zigris / Scarshield Quartermaster", "x": 45, "y": 63},
    6502: {"name": "Drakefire Amulet", "lvl": 60, "min": 50, "zone": "Dustwallow Marsh", "side": "Alliance", "giver": "Haleh", "x": 54, "y": 51},
    6602: {"name": "Blood of the Black Dragon Champion", "lvl": 60, "min": 55, "zone": "Desolace", "side": "Horde", "giver": "Rexxar", "x": 52, "y": 46},
    9121: {"name": "The Dread Citadel - Naxxramas", "lvl": 60, "min": 60, "zone": "Eastern Plaguelands", "side": "Both", "giver": "Archmage Angela Dosantos", "x": 81, "y": 58},
    9122: {"name": "The Dread Citadel - Naxxramas (Revered)", "lvl": 60, "min": 60, "zone": "Eastern Plaguelands", "side": "Both", "giver": "Archmage Angela Dosantos", "x": 81, "y": 58},
    9123: {"name": "The Dread Citadel - Naxxramas (Exalted)", "lvl": 60, "min": 60, "zone": "Eastern Plaguelands", "side": "Both", "giver": "Archmage Angela Dosantos", "x": 81, "y": 58},
    4182: {"name": "Dragonkin Menace", "lvl": 54, "min": 48, "zone": "Burning Steppes", "side": "Alliance", "giver": "Helendis Riverhorn", "x": 85, "y": 69},
    4322: {"name": "Jail Break!", "lvl": 58, "min": 50, "zone": "Blackrock Depths", "side": "Alliance", "giver": "Marshal Windsor", "x": 42, "y": 50},
    6402: {"name": "Stormwind Rendezvous", "lvl": 60, "min": 50, "zone": "Stormwind City", "side": "Alliance", "giver": "Squire Rowe", "x": 65, "y": 76},
    4903: {"name": "Warlord's Command", "lvl": 60, "min": 55, "zone": "Badlands", "side": "Horde", "giver": "Warlord Goretooth", "x": 5, "y": 47},
    5102: {"name": "General Drakkisath's Demise", "lvl": 60, "min": 55, "zone": "Burning Steppes", "side": "Alliance", "giver": "Marshal Maxwell", "x": 84, "y": 69},
    3801: {"name": "Dark Iron Legacy", "lvl": 52, "min": 48, "zone": "Blackrock Mountain", "side": "Both", "giver": "Franclorn Forgewright", "x": 51, "y": 40},
    5538: {"name": "Araj's Scarab", "lvl": 60, "min": 55, "zone": "Western Plaguelands", "side": "Both", "giver": "Alchemist Arbington", "x": 42, "y": 84},
    7046: {"name": "The Scepter of Celebras", "lvl": 49, "min": 41, "zone": "Maraudon", "side": "Both", "giver": "Celebras the Redeemed", "x": 50, "y": 50},
    1053: {"name": "In the Name of the Light", "lvl": 40, "min": 34, "zone": "Southshore", "side": "Alliance", "giver": "Raleigh the Devout", "x": 51, "y": 58},
    1048: {"name": "Into The Scarlet Monastery", "lvl": 42, "min": 33, "zone": "Undercity", "side": "Horde", "giver": "Varimathras", "x": 56, "y": 92},
    2768: {"name": "Divino-matic Rod", "lvl": 47, "min": 40, "zone": "Tanaris", "side": "Both", "giver": "Chief Engineer Bilgewhizzle", "x": 52, "y": 28},
    2846: {"name": "Tiara of the Deep", "lvl": 46, "min": 40, "zone": "Dustwallow Marsh", "side": "Both", "giver": "Tabetha", "x": 46, "y": 57},
    5214: {"name": "The Great Fras Siabi", "lvl": 60, "min": 55, "zone": "Eastern Plaguelands", "side": "Both", "giver": "Smokey LaRue", "x": 81, "y": 58},
    7488: {"name": "Lethtendris's Web", "lvl": 57, "min": 54, "zone": "Feralas", "side": "Horde", "giver": "Latronicus Moonspear", "x": 75, "y": 44},
    7489: {"name": "Lethtendris's Web", "lvl": 57, "min": 54, "zone": "Feralas", "side": "Alliance", "giver": "Latronicus Moonspear", "x": 30, "y": 43},
    8286: {"name": "What Tomorrow Brings", "lvl": 60, "min": 60, "zone": "Tanaris", "side": "Both", "giver": "Anachronos", "x": 65, "y": 50},
    7785: {"name": "Examine the Vessel", "lvl": 60, "min": 60, "zone": "Silithus", "side": "Both", "giver": "Highlord Demitrian", "x": 21, "y": 9},
    7496: {"name": "Celebrating Good Times", "lvl": 60, "min": 60, "zone": "Stormwind City", "side": "Alliance", "giver": "Major Mattingly", "x": 65, "y": 76},
    7491: {"name": "For All To See", "lvl": 60, "min": 60, "zone": "Orgrimmar", "side": "Horde", "giver": "Overlord Runthak", "x": 51, "y": 83},
}

SEED_NPCS: Dict[int, Dict[str, Any]] = {
    11502: {"name": "Ragnaros", "lvl": 63, "type": "Elemental", "zone": "Molten Core", "boss": True},
    10184: {"name": "Onyxia", "lvl": 63, "type": "Dragonkin", "zone": "Onyxia's Lair", "boss": True},
    11583: {"name": "Nefarian", "lvl": 63, "type": "Dragonkin", "zone": "Blackwing Lair", "boss": True},
    14020: {"name": "Chromaggus", "lvl": 63, "type": "Dragonkin", "zone": "Blackwing Lair", "boss": True},
    13020: {"name": "Vaelastrasz the Corrupt", "lvl": 63, "type": "Dragonkin", "zone": "Blackwing Lair", "boss": True},
    14834: {"name": "Hakkar the Soulflayer", "lvl": 63, "type": "Dragonkin", "zone": "Zul'Gurub", "boss": True},
    15727: {"name": "C'Thun", "lvl": 63, "type": "Aberration", "zone": "Temple of Ahn'Qiraj", "boss": True},
    15990: {"name": "Kel'Thuzad", "lvl": 63, "type": "Undead", "zone": "Naxxramas", "boss": True},
    15989: {"name": "Sapphiron", "lvl": 63, "type": "Undead", "zone": "Naxxramas", "boss": True},
    16028: {"name": "Patchwerk", "lvl": 63, "type": "Undead", "zone": "Naxxramas", "boss": True},
    9019:  {"name": "Emperor Dagran Thaurissan", "lvl": 59, "type": "Humanoid", "zone": "Blackrock Depths", "boss": True},
    10363: {"name": "General Drakkisath", "lvl": 62, "type": "Dragonkin", "zone": "Upper Blackrock Spire", "boss": True},
    10440: {"name": "Baron Rivendare", "lvl": 62, "type": "Undead", "zone": "Stratholme", "boss": True},
    1853:  {"name": "Darkmaster Gandling", "lvl": 61, "type": "Humanoid", "zone": "Scholomance", "boss": True},
    639:   {"name": "Edwin VanCleef", "lvl": 21, "type": "Humanoid", "zone": "The Deadmines", "boss": True},
    3977:  {"name": "High Inquisitor Whitemane", "lvl": 42, "type": "Humanoid", "zone": "Scarlet Monastery", "boss": True},
    7267:  {"name": "Chief Ukorz Sandscalp", "lvl": 48, "type": "Humanoid", "zone": "Zul'Farrak", "boss": True},
    14387: {"name": "Lothos Riftwaker", "lvl": 60, "type": "Humanoid", "zone": "Blackrock Mountain", "boss": False},
    16116: {"name": "Archmage Angela Dosantos", "lvl": 60, "type": "Humanoid", "zone": "Eastern Plaguelands", "boss": False},
    10920: {"name": "Marshal Windsor", "lvl": 55, "type": "Humanoid", "zone": "Blackrock Depths", "boss": False},
    10929: {"name": "Haleh", "lvl": 60, "type": "Dragonkin", "zone": "Winterspring", "boss": False},
    10182: {"name": "Rexxar", "lvl": 60, "type": "Humanoid", "zone": "Desolace", "boss": False},
}

SEED_OBJECTS: Dict[int, Dict[str, Any]] = {
    176589: {"name": "Black Lotus", "prof": "Herbalism", "skill": 300, "zones": ["Eastern Plaguelands", "Winterspring", "Silithus", "Burning Steppes"]},
    176586: {"name": "Mountain Silversage", "prof": "Herbalism", "skill": 280, "zones": ["Winterspring", "Eastern Plaguelands", "Un'Goro Crater", "Azshara"]},
    176587: {"name": "Plaguebloom", "prof": "Herbalism", "skill": 285, "zones": ["Eastern Plaguelands", "Western Plaguelands", "Felwood"]},
    176588: {"name": "Icecap", "prof": "Herbalism", "skill": 290, "zones": ["Winterspring"]},
    176584: {"name": "Dreamfoil", "prof": "Herbalism", "skill": 270, "zones": ["Un'Goro Crater", "Azshara", "Eastern Plaguelands", "Burning Steppes"]},
    176583: {"name": "Golden Sansam", "prof": "Herbalism", "skill": 260, "zones": ["Azshara", "Un'Goro Crater", "Feralas", "The Hinterlands"]},
    142145: {"name": "Gromsblood", "prof": "Herbalism", "skill": 250, "zones": ["Felwood", "Blasted Lands", "Desolace", "Ashenvale"]},
    142144: {"name": "Ghost Mushroom", "prof": "Herbalism", "skill": 245, "zones": ["The Hinterlands", "Maraudon", "Dire Maul"]},
    142141: {"name": "Arthas' Tears", "prof": "Herbalism", "skill": 220, "zones": ["Western Plaguelands", "Eastern Plaguelands", "Felwood"]},
    142140: {"name": "Purple Lotus", "prof": "Herbalism", "skill": 210, "zones": ["Azshara", "Feralas", "The Hinterlands", "Tanaris"]},
    2041:   {"name": "Liferoot", "prof": "Herbalism", "skill": 150, "zones": ["Stranglethorn Vale", "Wetlands", "Hillsbrad Foothills"]},
    1620:   {"name": "Mageroyal", "prof": "Herbalism", "skill": 50, "zones": ["Westfall", "The Barrens", "Loch Modan", "Silverpine Forest"]},
    1618:   {"name": "Peacebloom", "prof": "Herbalism", "skill": 1, "zones": ["Elwynn Forest", "Durotar", "Dun Morogh", "Teldrassil"]},
    175404: {"name": "Rich Thorium Vein", "prof": "Mining", "skill": 275, "zones": ["Eastern Plaguelands", "Winterspring", "Un'Goro Crater", "Silithus", "Burning Steppes"]},
    324:    {"name": "Small Thorium Vein", "prof": "Mining", "skill": 245, "zones": ["Un'Goro Crater", "Felwood", "Azshara", "Western Plaguelands"]},
    165658: {"name": "Dark Iron Deposit", "prof": "Mining", "skill": 230, "zones": ["Burning Steppes", "Searing Gorge", "Blackrock Depths"]},
    2047:   {"name": "Truesilver Deposit", "prof": "Mining", "skill": 230, "zones": ["The Hinterlands", "Tanaris", "Feralas", "Azshara"]},
    2040:   {"name": "Mithril Deposit", "prof": "Mining", "skill": 175, "zones": ["Badlands", "The Hinterlands", "Tanaris", "Feralas"]},
    1735:   {"name": "Iron Deposit", "prof": "Mining", "skill": 125, "zones": ["Arathi Highlands", "Thousand Needles", "Alterac Mountains"]},
    1732:   {"name": "Tin Vein", "prof": "Mining", "skill": 65, "zones": ["Redridge Mountains", "The Barrens", "Hillsbrad Foothills"]},
    1731:   {"name": "Copper Vein", "prof": "Mining", "skill": 1, "zones": ["Elwynn Forest", "Durotar", "Dun Morogh", "Darkshore"]},
    2844:   {"name": "Solid Chest", "prof": "Treasure", "skill": 0, "zones": ["Eastern Plaguelands", "Winterspring", "Western Plaguelands", "Burning Steppes"]},
    180685: {"name": "Floating Wreckage", "prof": "Fishing", "skill": 205, "zones": ["Azshara", "Tanaris", "Stranglethorn Vale", "Feralas"]},
}

SEED_SPELLS: Dict[int, Dict[str, Any]] = {
    22888: {"name": "Rallying Cry of the Dragonslayer", "school": "World Buff", "desc": "+140 AP, +5% Melee Crit, +10% Spell Crit (2h)"},
    24425: {"name": "Spirit of Zandalar", "school": "World Buff", "desc": "+15% All Stats, +10% Movement Speed (2h)"},
    16609: {"name": "Warchief's Blessing", "school": "World Buff", "desc": "+300 HP, +15% Melee Haste, +10 MP5 (1h)"},
    15366: {"name": "Songflower Serenade", "school": "World Buff", "desc": "+5% Crit, +15 All Stats (1h)"},
    22817: {"name": "Fengus' Ferocity", "school": "World Buff", "desc": "+200 Attack Power (2h, DMT)"},
    22818: {"name": "Mol'dar's Moxie", "school": "World Buff", "desc": "+15% Stamina (2h, DMT)"},
    22820: {"name": "Slip'kik's Savvy", "school": "World Buff", "desc": "+3% Spell Crit (2h, DMT)"},
    17626: {"name": "Flask of the Titans", "school": "Flask", "desc": "+1200 Max Health (2h, persists through death)"},
    17628: {"name": "Supreme Power", "school": "Flask", "desc": "+150 Spell Damage (2h, persists through death)"},
    17627: {"name": "Distilled Wisdom", "school": "Flask", "desc": "+2000 Max Mana (2h, persists through death)"},
    23028: {"name": "Arcane Brilliance", "school": "Raid Buff", "desc": "+31 Intellect to party/raid"},
    21564: {"name": "Prayer of Fortitude", "school": "Raid Buff", "desc": "+54 Stamina to party/raid"},
    21850: {"name": "Gift of the Wild", "school": "Raid Buff", "desc": "+12 All Stats, +285 Armor, +20 All Resist"},
    25898: {"name": "Greater Blessing of Kings", "school": "Raid Buff", "desc": "+10% All Stats"},
    25899: {"name": "Greater Blessing of Sanctuary", "school": "Raid Buff", "desc": "Reduces damage taken by up to 24"},
    25916: {"name": "Greater Blessing of Might", "school": "Raid Buff", "desc": "+185 Attack Power"},
    25918: {"name": "Greater Blessing of Wisdom", "school": "Raid Buff", "desc": "+33 Mana per 5 sec"},
    20475: {"name": "Living Bomb", "school": "Boss Mechanic", "desc": "Baron Geddon - run out of raid before 8s detonation!"},
    18173: {"name": "Burning Adrenaline", "school": "Boss Mechanic", "desc": "Vaelastrasz - instant casts, explodes on death!"},
    23170: {"name": "Brood Affliction: Bronze", "school": "Boss Mechanic", "desc": "Chromaggus - use Hourglass Sand immediately!"},
    28089: {"name": "Polarity Shift", "school": "Boss Mechanic", "desc": "Thaddius - stack with matching +/- polarity!"},
    29204: {"name": "Fungal Creep", "school": "Boss Mechanic", "desc": "Loatheb - +50% Crit, zero threat for 90s"},
}


# ---------------------------------------------------------------------------
# Console Progress Reporting (ASCII-safe for Windows PowerShell & POSIX)
# ---------------------------------------------------------------------------

def format_duration(seconds: float) -> str:
    if seconds < 0:
        seconds = 0.0
    if seconds < 10.0:
        return f"{seconds:.1f}s"
    total_secs = int(round(seconds))
    if total_secs < 60:
        return f"{total_secs}s"
    mins, secs = divmod(total_secs, 60)
    if mins < 60:
        return f"{mins}m {secs:02d}s"
    hrs, mins = divmod(mins, 60)
    return f"{hrs}h {mins:02d}m {secs:02d}s"


def format_bytes(num_bytes: float) -> str:
    if num_bytes < 1024:
        return f"{int(num_bytes)} B"
    if num_bytes < 1024 * 1024:
        return f"{num_bytes / 1024:.1f} KB"
    return f"{num_bytes / (1024 * 1024):.1f} MB"


def render_progress_bar(current: float, total: float, width: int = 16) -> str:
    if total <= 0:
        return "[" + ("#" * width) + "]"
    ratio = max(0.0, min(1.0, current / total))
    filled = int(round(ratio * width))
    return "[" + ("#" * filled) + ("-" * (width - filled)) + "]"


class ProgressReporter:
    """Zero-dependency, PowerShell-safe terminal progress reporter."""

    def __init__(self, verbose: bool = False, quiet: bool = False) -> None:
        self.verbose = verbose
        self.quiet = quiet
        self.is_tty = bool(getattr(sys.stdout, "isatty", lambda: False)())
        self._last_line_len = 0
        self._inline_active = False

    def _term_width(self) -> int:
        try:
            cols = shutil.get_terminal_size(fallback=(100, 24)).columns
            return max(60, min(cols, 180))
        except Exception:
            return 100

    def _clear_inline(self) -> None:
        if self._inline_active:
            sys.stdout.write("\r" + (" " * self._last_line_len) + "\r")
            sys.stdout.flush()
            self._inline_active = False
            self._last_line_len = 0

    def log(self, message: str) -> None:
        if self.quiet:
            return
        self._clear_inline()
        sys.stdout.write(message + "\n")
        sys.stdout.flush()

    def warn(self, message: str) -> None:
        self._clear_inline()
        sys.stderr.write(message + "\n")
        sys.stderr.flush()

    def write_inline(self, line: str, emit_line: bool = False) -> None:
        if self.quiet:
            return
        if self.verbose or not self.is_tty:
            if self.verbose or emit_line:
                sys.stdout.write(line + "\n")
                sys.stdout.flush()
            return

        max_len = self._term_width() - 1
        if len(line) > max_len:
            line = line[: max_len - 3] + "..."
        pad = max(0, self._last_line_len - len(line))
        sys.stdout.write("\r" + line + (" " * pad))
        sys.stdout.flush()
        self._last_line_len = len(line)
        self._inline_active = True

    def update(
        self,
        *,
        step_label: str,
        current: int,
        total: int,
        live_count: int,
        cache_count: int,
        miss_count: int,
        eta_seconds: Optional[float],
        detail: str,
        emit_line: bool = False,
    ) -> None:
        pct = (100.0 * current / total) if total > 0 else 100.0
        bar = render_progress_bar(current, total, width=16)
        eta_txt = format_duration(eta_seconds) if eta_seconds is not None else "--"
        stats = f"L:{live_count} C:{cache_count} M:{miss_count}"
        line = f"{step_label} {bar} {pct:5.1f}% ({current}/{total}) {stats} ETA {eta_txt} | {detail}"
        self.write_inline(line, emit_line=emit_line)

    def finish_inline(self, summary: str) -> None:
        if self.quiet:
            return
        self._clear_inline()
        sys.stdout.write(summary + "\n")
        sys.stdout.flush()


# ---------------------------------------------------------------------------
# Networking Helpers, Streaming Bulk Downloader & Wowhead Tooltip Client
# ---------------------------------------------------------------------------

_ORIG_GETADDRINFO = socket.getaddrinfo


def configure_console() -> None:
    """Ensure unbuffered, encoding-safe stdout/stderr on Windows PowerShell."""
    for stream in (sys.stdout, sys.stderr):
        reconfigure = getattr(stream, "reconfigure", None)
        if callable(reconfigure):
            try:
                reconfigure(line_buffering=True, errors="replace")
            except Exception:
                pass


def enable_ipv4_only() -> None:
    """Restrict DNS lookups to IPv4 (fixes broken IPv6/DS-Lite stalls on Windows)."""
    def _ipv4_getaddrinfo(host, port, family=0, type=0, proto=0, flags=0):
        return _ORIG_GETADDRINFO(host, port, socket.AF_INET, type, proto, flags)
    socket.getaddrinfo = _ipv4_getaddrinfo


def build_url_opener(no_proxy: bool = False) -> urllib.request.OpenerDirector:
    if no_proxy:
        return urllib.request.build_opener(urllib.request.ProxyHandler({}))
    return urllib.request.build_opener()


def _make_request(url: str, referer: Optional[str] = None) -> urllib.request.Request:
    headers = {
        "User-Agent": USER_AGENT,
        "Accept": "application/json, text/plain, */*",
    }
    if referer:
        headers["Referer"] = referer
    return urllib.request.Request(url, headers=headers)


def download_bulk_cached(
    url: str,
    cache_path: Path,
    label: str,
    reporter: ProgressReporter,
    timeout: float = 20.0,
    opener: Optional[urllib.request.OpenerDirector] = None,
    force_refresh: bool = False,
) -> Optional[str]:
    """Download a bulk dataset with conditional HTTP (ETag/Last-Modified/HEAD) + SHA-256 content diffing."""
    cache_path.parent.mkdir(parents=True, exist_ok=True)
    sm = _load_sync_manager()
    state = sm.SyncState(cache_path.parent)
    last_ui = [0.0]

    def _on_progress(downloaded: int, total_bytes: int, elapsed: float) -> None:
        now = time.monotonic()
        if now - last_ui[0] < 0.12:
            return
        last_ui[0] = now
        speed = format_bytes(downloaded / max(0.01, elapsed)) + "/s"
        if total_bytes > 0:
            pct = min(100.0, 100.0 * downloaded / total_bytes)
            bar = render_progress_bar(downloaded, total_bytes, width=16)
            line = (
                f"  [fetch] {label} {bar} {pct:5.1f}% "
                f"({format_bytes(downloaded)}/{format_bytes(total_bytes)}) {speed}"
            )
        else:
            line = f"  [fetch] {label} {format_bytes(downloaded)} ({speed})"
        reporter.write_inline(line, emit_line=False)

    raw, changed, status = sm.smart_fetch_bytes(
        url=url,
        cache_path=cache_path,
        state=state,
        user_agent=USER_AGENT,
        timeout=timeout,
        opener=opener,
        force_refresh=force_refresh,
        progress_cb=_on_progress,
        log_fn=None,
        label=label,
    )
    if raw is None:
        reporter.warn(f"  [warn] Download fehlgeschlagen für {label} (Status: {status})")
        return None
    if status in ("not-modified", "same-hash"):
        reporter.finish_inline(f"  [aktuell] {label} ({format_bytes(len(raw))}, unverändert: {status})")
    elif status == "offline-cache":
        reporter.finish_inline(f"  [cache/offline] {label} ({format_bytes(len(raw))}, Remote nicht erreichbar)")
    else:
        tag = "aktualisiert" if status == "updated" else "geladen"
        reporter.finish_inline(f"  [fetch] {label} -- {format_bytes(len(raw))} ({tag})")
    return raw.decode("utf-8", errors="replace")


def resolve_forever_build(
    cache_dir: Path,
    reporter: ProgressReporter,
    timeout: float = 10.0,
    opener: Optional[urllib.request.OpenerDirector] = None,
    force_refresh: bool = False,
) -> Optional[str]:
    """Query wago.tools ONLY for Warcraft Forever (1.60.*) builds — NEVER Classic Era (1.15.*)."""
    txt = download_bulk_cached(
        BULK_URLS["wago_builds"],
        cache_dir / "wago_builds.json",
        "Warcraft Forever 1.60.* build manifest (wago.tools)",
        reporter,
        timeout=timeout,
        opener=opener,
        force_refresh=force_refresh,
    )
    if not txt:
        return None
    try:
        data = json.loads(txt)
        if not isinstance(data, dict):
            return None
        # 1) Prefer explicit Forever product keys if present
        for product_key, builds in data.items():
            if "forever" in str(product_key).lower() and isinstance(builds, list):
                for entry in builds:
                    ver = str(entry.get("version") or "") if isinstance(entry, dict) else ""
                    if ver.startswith(FOREVER_VERSION_PREFIX):
                        return ver
        # 2) Otherwise accept ANY product entry whose version strictly matches 1.60.*
        for _, builds in data.items():
            if not isinstance(builds, list):
                continue
            for entry in builds:
                ver = str(entry.get("version") or "") if isinstance(entry, dict) else ""
                if ver.startswith(FOREVER_VERSION_PREFIX):
                    return ver
    except Exception:
        return None
    return None


def _parse_csv_rows(csv_text: str) -> Iterable[Dict[str, str]]:
    reader = csv.DictReader(io.StringIO(csv_text))
    for row in reader:
        if row:
            yield row


def _first_nonempty(row: Dict[str, str], keys: Sequence[str]) -> str:
    for k in keys:
        val = row.get(k)
        if val is not None and str(val).strip() != "":
            return str(val).strip()
    return ""


def parse_forever_db2_tables(
    tables: Dict[str, Optional[str]],
    reporter: ProgressReporter,
) -> Tuple[
    Dict[int, Dict[str, Any]],
    Dict[int, Dict[str, Any]],
    Dict[int, Dict[str, Any]],
    Dict[int, Dict[str, Any]],
    Dict[int, Dict[str, Any]],
    int,
]:
    """Parse authentic Warcraft Forever 1.60.* DB2 CSV tables (ItemSparse, QuestV2, Creature, GameObjects, SpellName)."""
    items: Dict[int, Dict[str, Any]] = {}
    quests: Dict[int, Dict[str, Any]] = {}
    npcs: Dict[int, Dict[str, Any]] = {}
    objects: Dict[int, Dict[str, Any]] = {}
    spells: Dict[int, Dict[str, Any]] = {}
    skipped = 0

    item_csv = tables.get("ItemSparse")
    if item_csv:
        for row in _parse_csv_rows(item_csv):
            raw_id = _first_nonempty(row, ("ID", "Id", "id"))
            if not raw_id.isdigit():
                continue
            iid = int(raw_id)
            name = _first_nonempty(row, ("Display_lang", "Name_lang", "Name", "Display"))
            if is_excluded_non_forever_entry("item", iid, name, from_classic_fallback=False):
                skipped += 1
                continue
            rec: Dict[str, Any] = {"name": name}
            q_raw = _first_nonempty(row, ("OverallQualityID", "Quality"))
            if q_raw.isdigit():
                rec["q"] = int(q_raw)
            ilvl_raw = _first_nonempty(row, ("ItemLevel",))
            if ilvl_raw.isdigit() and int(ilvl_raw) > 0:
                rec["ilvl"] = int(ilvl_raw)
            items[iid] = rec

    quest_csv = tables.get("QuestV2")
    if quest_csv:
        for row in _parse_csv_rows(quest_csv):
            raw_id = _first_nonempty(row, ("ID", "Id", "id"))
            if not raw_id.isdigit():
                continue
            qid = int(raw_id)
            name = _first_nonempty(row, ("LogTitle", "Name_lang", "Title"))
            lvl_raw = _first_nonempty(row, ("QuestLevel", "Level"))
            lvl = int(lvl_raw) if lvl_raw.isdigit() else None
            if is_excluded_non_forever_entry("quest", qid, name, level=lvl, from_classic_fallback=False):
                skipped += 1
                continue
            rec = {"name": name}
            if lvl is not None and lvl > 0:
                rec["lvl"] = lvl
            quests[qid] = rec

    npc_csv = tables.get("Creature")
    if npc_csv:
        for row in _parse_csv_rows(npc_csv):
            raw_id = _first_nonempty(row, ("ID", "Id", "id"))
            if not raw_id.isdigit():
                continue
            nid = int(raw_id)
            name = _first_nonempty(row, ("Name_lang", "Name[0]", "Name"))
            if is_excluded_non_forever_entry("npc", nid, name, from_classic_fallback=False):
                skipped += 1
                continue
            npcs[nid] = {"name": name}

    obj_csv = tables.get("GameObjects")
    if obj_csv:
        for row in _parse_csv_rows(obj_csv):
            raw_id = _first_nonempty(row, ("ID", "Id", "id"))
            if not raw_id.isdigit():
                continue
            oid = int(raw_id)
            name = _first_nonempty(row, ("Name_lang", "Name"))
            if is_excluded_non_forever_entry("object", oid, name, from_classic_fallback=False):
                skipped += 1
                continue
            rec = {"name": name}
            prof, skill = infer_object_profession(name)
            if prof:
                rec["prof"] = prof
            if skill > 0:
                rec["skill"] = skill
            objects[oid] = rec

    spell_csv = tables.get("SpellName")
    if spell_csv:
        for row in _parse_csv_rows(spell_csv):
            raw_id = _first_nonempty(row, ("ID", "Id", "id"))
            if not raw_id.isdigit():
                continue
            spid = int(raw_id)
            spname = _first_nonempty(row, ("Name_lang", "Name"))
            if is_excluded_non_forever_entry("spell", spid, spname, from_classic_fallback=False):
                skipped += 1
                continue
            spells[spid] = {"name": spname}

    reporter.log(
        f"[Forever DB2] Parsed {len(items):,} items, {len(quests):,} quests, "
        f"{len(npcs):,} NPCs, {len(objects):,} objects, {len(spells):,} spells "
        f"({skipped:,} non-Forever/stub rows excluded)."
    )
    return items, quests, npcs, objects, spells, skipped


def build_forever_database_from_local_db2(
    db2_dir: Path,
    reporter: ProgressReporter,
) -> Tuple[
    Dict[int, Dict[str, Any]],
    Dict[int, Dict[str, Any]],
    Dict[int, Dict[str, Any]],
    Dict[int, Dict[str, Any]],
    Dict[int, Dict[str, Any]],
    bool,
]:
    tables: Dict[str, Optional[str]] = {}
    found_any = False
    for tbl in ("ItemSparse", "QuestV2", "Creature", "GameObjects", "SpellName"):
        for cand in (db2_dir / f"{tbl}.csv", db2_dir / f"{tbl.lower()}.csv"):
            if cand.exists() and cand.stat().st_size > 0:
                reporter.log(f"  [local-db2] Reading {cand.name}...")
                tables[tbl] = cand.read_text(encoding="utf-8", errors="replace")
                found_any = True
                break
    if not found_any:
        return {}, {}, {}, {}, {}, False
    items, quests, npcs, objects, spells, _ = parse_forever_db2_tables(tables, reporter)
    got_data = any([items, quests, npcs, objects, spells])
    return items, quests, npcs, objects, spells, got_data


def build_forever_database_from_wago(
    forever_build: str,
    cache_dir: Path,
    reporter: ProgressReporter,
    timeout: float = 20.0,
    opener: Optional[urllib.request.OpenerDirector] = None,
    force_refresh: bool = False,
) -> Tuple[
    Dict[int, Dict[str, Any]],
    Dict[int, Dict[str, Any]],
    Dict[int, Dict[str, Any]],
    Dict[int, Dict[str, Any]],
    Dict[int, Dict[str, Any]],
    bool,
]:
    bulk_dir = cache_dir / f"forever_{forever_build}"
    bulk_dir.mkdir(parents=True, exist_ok=True)
    tables: Dict[str, Optional[str]] = {}
    for tbl in ("ItemSparse", "QuestV2", "Creature", "GameObjects", "SpellName"):
        url = f"https://wago.tools/db2/{tbl}/csv?build={forever_build}"
        tables[tbl] = download_bulk_cached(
            url,
            bulk_dir / f"wago_{tbl}_{forever_build}.csv",
            f"Warcraft Forever DB2 {tbl} ({forever_build})",
            reporter,
            timeout=max(timeout, 25.0),
            opener=opener,
            force_refresh=force_refresh,
        )
    if not any(tables.values()):
        return {}, {}, {}, {}, {}, False
    items, quests, npcs, objects, spells, _ = parse_forever_db2_tables(tables, reporter)
    got_data = any([items, quests, npcs, objects, spells])
    return items, quests, npcs, objects, spells, got_data


# ---------------------------------------------------------------------------
# Fast Parsers for Full Classic Era Bulk Datasets
# ---------------------------------------------------------------------------

def lua_unescape(text: str) -> str:
    return (
        text.replace('\\"', '"')
        .replace("\\'", "'")
        .replace("\\n", " ")
        .replace("\\r", " ")
        .replace("\\\\", "\\")
        .strip()
    )


def parse_pf_flat_string_table(lua_text: str) -> Dict[int, str]:
    """Parse `[123] = "Name",` tables from pfQuest localization Lua files."""
    out: Dict[int, str] = {}
    for m in re.finditer(r'^\s*\[(\d+)\]\s*=\s*"((?:\\.|[^"\\])*)"', lua_text, re.M):
        out[int(m.group(1))] = lua_unescape(m.group(2))
    return out


def parse_pf_quests_enUS(lua_text: str) -> Dict[int, str]:
    """Parse quest titles (`["T"]`) from pfQuest enUS/quests.lua."""
    out: Dict[int, str] = {}
    cur_id: Optional[int] = None
    id_re = re.compile(r'^\s{2}\[(\d+)\]\s*=\s*\{')
    title_re = re.compile(r'\["T"\]\s*=\s*"((?:\\.|[^"\\])*)"')
    for line in lua_text.splitlines():
        m_id = id_re.match(line)
        if m_id:
            cur_id = int(m_id.group(1))
            continue
        if cur_id is not None:
            m_t = title_re.search(line)
            if m_t:
                out[cur_id] = lua_unescape(m_t.group(1))
                cur_id = None
    return out


def parse_pf_quests_data(lua_text: str) -> Dict[int, Dict[str, Any]]:
    """Parse quest level, min level, race bitmask, and start giver from pfQuest db/quests.lua."""
    out: Dict[int, Dict[str, Any]] = {}
    blocks = re.split(r'(?m)^  \[(\d+)\] = \{', lua_text)
    # blocks = [header, id1, body1, id2, body2, ...]
    for i in range(1, len(blocks) - 1, 2):
        qid = int(blocks[i])
        body = blocks[i + 1]
        rec: Dict[str, Any] = {}
        m_lvl = re.search(r'\["lvl"\]\s*=\s*(\d+)', body)
        if m_lvl:
            rec["lvl"] = int(m_lvl.group(1))
        m_min = re.search(r'\["min"\]\s*=\s*(\d+)', body)
        if m_min:
            rec["min"] = int(m_min.group(1))
        m_race = re.search(r'\["race"\]\s*=\s*(\d+)', body)
        if m_race:
            mask = int(m_race.group(1))
            is_ally = bool(mask & 77)
            is_horde = bool(mask & 178)
            if is_ally and not is_horde:
                rec["side"] = "Alliance"
            elif is_horde and not is_ally:
                rec["side"] = "Horde"
            else:
                rec["side"] = "Both"
        m_start_u = re.search(r'\["start"\]\s*=\s*\{[^}]*\["U"\]\s*=\s*\{\s*(\d+)', body, re.S)
        if m_start_u:
            rec["start_npc"] = int(m_start_u.group(1))
        out[qid] = rec
    return out


def parse_pf_coords_blocks(
    lua_text: str,
    zones: Dict[int, str],
    collect_all_zones: bool = False,
) -> Dict[int, Dict[str, Any]]:
    """Parse pfQuest db/units.lua or db/objects.lua spawn coordinates & level."""
    out: Dict[int, Dict[str, Any]] = {}
    blocks = re.split(r'(?m)^  \[(\d+)\] = \{', lua_text)
    coord_re = re.compile(r'\[\d+\]\s*=\s*\{\s*([\d.]+)\s*,\s*([\d.]+)\s*,\s*(\d+)')
    lvl_re = re.compile(r'\["lvl"\]\s*=\s*"([^"]+)"')
    for i in range(1, len(blocks) - 1, 2):
        eid = int(blocks[i])
        body = blocks[i + 1]
        rec: Dict[str, Any] = {}

        m_lvl = lvl_re.search(body)
        if m_lvl:
            raw_lvl = m_lvl.group(1).strip()
            if raw_lvl == "??":
                rec["lvl"] = 63
                rec["boss"] = True
            else:
                m_num = re.search(r'(\d+)$', raw_lvl)
                if m_num:
                    lv = int(m_num.group(1))
                    rec["lvl"] = lv
                    if lv >= 63:
                        rec["boss"] = True

        if collect_all_zones:
            z_seen: List[str] = []
            for mc in coord_re.finditer(body):
                zid = int(mc.group(3))
                zname = zones.get(zid)
                if zname and zname not in z_seen:
                    z_seen.append(zname)
                    if len(z_seen) >= 6:
                        break
            if z_seen:
                rec["zones"] = z_seen
        else:
            mc = coord_re.search(body)
            if mc:
                rec["x"] = round(float(mc.group(1)), 1)
                rec["y"] = round(float(mc.group(2)), 1)
                zid = int(mc.group(3))
                if zid in zones:
                    rec["zone"] = zones[zid]
        out[eid] = rec
    return out


def format_classic_item_source(src: Any) -> str:
    if not isinstance(src, dict):
        return ""
    cat = str(src.get("category") or "").strip()
    if cat == "Boss Drop":
        name = str(src.get("name") or "").strip()
        zone = str(src.get("zone") or "").strip()
        if name and zone:
            return f"{zone} - {name}"
        return name or zone or "Boss Drop"
    if cat == "Quest":
        quests = src.get("quests")
        if isinstance(quests, list) and quests:
            qname = str(quests[0].get("name") or "").strip()
            if qname:
                return f"Quest: {qname}"
        return "Quest"
    if cat == "Vendor":
        return "Vendor"
    if cat == "Drop":
        name = str(src.get("name") or "").strip()
        return f"Drop: {name}" if name else "World Drop"
    return cat


def infer_object_profession(name: str) -> Tuple[str, int]:
    low = name.lower()
    for needle, prof, skill in GATHERING_HINTS:
        if needle in low:
            return prof, skill
    return "", 0


def build_filtered_vanilla_baseline(
    cache_dir: Path,
    reporter: ProgressReporter,
    timeout: float = 20.0,
    opener: Optional[urllib.request.OpenerDirector] = None,
    force_refresh: bool = False,
    locale: str = "deDE",
) -> Tuple[
    Dict[int, Dict[str, Any]],
    Dict[int, Dict[str, Any]],
    Dict[int, Dict[str, Any]],
    Dict[int, Dict[str, Any]],
    Dict[int, Dict[str, Any]],
    bool,
]:
    """Opt-in ONLY (`--allow-classic-base`): builds a strictly Forever-filtered 1-60 baseline.

    Every single item, quest, NPC, object, zone, and talent/spell passes through
    `is_excluded_non_forever_entry(..., from_classic_fallback=True)` so Season of
    Discovery (SoD), Hardcore/Era-only, TBC/Outland, WotLK, and Retail entries
    can NEVER enter PluribusDB. Also NEVER downloads Classic Era SpellName DB2.
    """
    bulk_dir = cache_dir / "bulk_filtered"
    bulk_dir.mkdir(parents=True, exist_ok=True)
    loc = "deDE" if locale.lower() == "dede" else "enUS"

    items: Dict[int, Dict[str, Any]] = {}
    quests: Dict[int, Dict[str, Any]] = {}
    npcs: Dict[int, Dict[str, Any]] = {}
    objects: Dict[int, Dict[str, Any]] = {}
    spells: Dict[int, Dict[str, Any]] = {}
    excluded_count = 0

    reporter.log(f"[1/5 Zones] Downloading 1-60 zone index ({loc}) with Forever filter...")
    zones_txt = download_bulk_cached(
        BULK_URLS[f"zones_{loc}"], bulk_dir / f"pf_zones_{loc}.lua", f"Zones ({loc})",
        reporter, timeout=timeout, opener=opener, force_refresh=force_refresh,
    )
    raw_zones = parse_pf_flat_string_table(zones_txt) if zones_txt else {}
    zones = {
        zid: zname
        for zid, zname in raw_zones.items()
        if not is_excluded_non_forever_entry("zone", zid, zname, zone=zname, from_classic_fallback=True)
    }
    reporter.log(f"[1/5 Zones] Kept {len(zones):,} Forever-compatible zones.")

    # --- 2. Items ---
    reporter.log(f"[2/5 Items] Downloading 1-60 item baseline ({loc}) with strict SoD/TBC filter...")
    pf_items_txt = download_bulk_cached(
        BULK_URLS[f"items_{loc}"], bulk_dir / f"pf_items_{loc}.lua", f"Baseline Items ({loc})",
        reporter, timeout=timeout, opener=opener, force_refresh=force_refresh,
    )
    classic_items_txt = download_bulk_cached(
        BULK_URLS["classic_items_json"], bulk_dir / "classic_items.json", "1-60 Item Metadata",
        reporter, timeout=max(timeout, 30.0), opener=opener, force_refresh=force_refresh,
    )
    pf_item_names = parse_pf_flat_string_table(pf_items_txt) if pf_items_txt else {}
    for iid, iname in pf_item_names.items():
        if is_excluded_non_forever_entry("item", iid, iname, from_classic_fallback=True):
            excluded_count += 1
            continue
        items[iid] = {"name": iname}

    if classic_items_txt:
        try:
            raw_items = json.loads(classic_items_txt)
            if isinstance(raw_items, list):
                for entry in raw_items:
                    if not isinstance(entry, dict):
                        continue
                    iid = entry.get("itemId")
                    if not isinstance(iid, int):
                        continue
                    if iid not in pf_item_names and iid > 24500:
                        excluded_count += 1
                        continue
                    name = str(pf_item_names.get(iid) or entry.get("name") or "").strip()
                    src_txt = format_classic_item_source(entry.get("source"))
                    if is_excluded_non_forever_entry("item", iid, name, zone=src_txt, from_classic_fallback=True):
                        excluded_count += 1
                        continue
                    rec: Dict[str, Any] = {"name": name}
                    q_raw = entry.get("quality")
                    if isinstance(q_raw, str):
                        rec["q"] = QUALITY_NAME_TO_INT.get(q_raw.lower(), 1)
                    elif isinstance(q_raw, int):
                        rec["q"] = q_raw
                    ilvl = entry.get("itemLevel")
                    if isinstance(ilvl, int) and ilvl > 0:
                        rec["ilvl"] = ilvl
                    slot = str(entry.get("slot") or "").strip()
                    if slot and slot != "Non-equippable":
                        rec["slot"] = slot
                    cls = str(entry.get("subclass") or entry.get("class") or "").strip()
                    if cls:
                        rec["class"] = cls
                    icon = str(entry.get("icon") or "").strip()
                    if icon:
                        rec["icon"] = icon
                    if src_txt:
                        rec["src"] = src_txt
                    items[iid] = rec
        except Exception as exc:
            reporter.warn(f"  [warn] Could not parse item metadata JSON ({exc})")
    reporter.log(f"[2/5 Items] Compiled {len(items):,} Forever-safe items.")

    # --- 3. NPCs ---
    reporter.log(f"[3/5 NPCs] Downloading 1-60 NPC baseline ({loc})...")
    units_en_txt = download_bulk_cached(
        BULK_URLS[f"units_{loc}"], bulk_dir / f"pf_units_{loc}.lua", f"Baseline NPC Names ({loc})",
        reporter, timeout=timeout, opener=opener, force_refresh=force_refresh,
    )
    units_data_txt = download_bulk_cached(
        BULK_URLS["units_data"], bulk_dir / "pf_units_data.lua", "Baseline NPC Spawns",
        reporter, timeout=timeout, opener=opener, force_refresh=force_refresh,
    )
    unit_names = parse_pf_flat_string_table(units_en_txt) if units_en_txt else {}
    unit_meta = parse_pf_coords_blocks(units_data_txt, zones, collect_all_zones=False) if units_data_txt else {}

    for uid, uname in unit_names.items():
        meta = unit_meta.get(uid) or {}
        if is_excluded_non_forever_entry(
            "npc", uid, uname,
            zone=str(meta.get("zone") or ""),
            level=meta.get("lvl") if isinstance(meta.get("lvl"), int) else None,
            from_classic_fallback=True,
        ):
            excluded_count += 1
            continue
        rec = {"name": uname}
        if "lvl" in meta:
            rec["lvl"] = meta["lvl"]
        if meta.get("zone"):
            rec["zone"] = meta["zone"]
        if meta.get("boss"):
            rec["boss"] = True
        npcs[uid] = rec
    reporter.log(f"[3/5 NPCs] Compiled {len(npcs):,} Forever-safe NPCs & bosses.")

    # --- 4. Quests ---
    reporter.log(f"[4/5 Quests] Downloading 1-60 quest baseline ({loc})...")
    quests_en_txt = download_bulk_cached(
        BULK_URLS[f"quests_{loc}"], bulk_dir / f"pf_quests_{loc}.lua", f"Baseline Quest Titles ({loc})",
        reporter, timeout=timeout, opener=opener, force_refresh=force_refresh,
    )
    quests_data_txt = download_bulk_cached(
        BULK_URLS["quests_data"], bulk_dir / "pf_quests_data.lua", "Baseline Quest Metadata",
        reporter, timeout=timeout, opener=opener, force_refresh=force_refresh,
    )
    quest_titles = parse_pf_quests_enUS(quests_en_txt) if quests_en_txt else {}
    quest_meta = parse_pf_quests_data(quests_data_txt) if quests_data_txt else {}

    for qid, qtitle in quest_titles.items():
        qm = quest_meta.get(qid) or {}
        giver_id = qm.get("start_npc")
        gm = unit_meta.get(giver_id) if isinstance(giver_id, int) else None
        qzone = str((gm or {}).get("zone") or "")
        qlvl = qm.get("lvl") if isinstance(qm.get("lvl"), int) else None
        if is_excluded_non_forever_entry("quest", qid, qtitle, zone=qzone, level=qlvl, from_classic_fallback=True):
            excluded_count += 1
            continue
        rec = {"name": qtitle}
        if qlvl is not None:
            rec["lvl"] = qlvl
        if "min" in qm:
            rec["min"] = qm["min"]
        if "side" in qm:
            rec["side"] = qm["side"]
        if isinstance(giver_id, int):
            gname = unit_names.get(giver_id)
            if gname:
                rec["giver"] = gname
            if gm:
                if gm.get("zone"):
                    rec["zone"] = gm["zone"]
                if "x" in gm and "y" in gm:
                    rec["x"] = gm["x"]
                    rec["y"] = gm["y"]
        quests[qid] = rec
    reporter.log(f"[4/5 Quests] Compiled {len(quests):,} Forever-safe quests.")

    # --- 5. Objects & Gathering Nodes ---
    reporter.log(f"[5/5 Objects] Downloading 1-60 gathering nodes & objects ({loc})...")
    objs_en_txt = download_bulk_cached(
        BULK_URLS[f"objects_{loc}"], bulk_dir / f"pf_objects_{loc}.lua", f"Baseline Object Names ({loc})",
        reporter, timeout=timeout, opener=opener, force_refresh=force_refresh,
    )
    objs_data_txt = download_bulk_cached(
        BULK_URLS["objects_data"], bulk_dir / "pf_objects_data.lua", "Baseline Object Spawns",
        reporter, timeout=timeout, opener=opener, force_refresh=force_refresh,
    )
    obj_names = parse_pf_flat_string_table(objs_en_txt) if objs_en_txt else {}
    obj_meta = parse_pf_coords_blocks(objs_data_txt, zones, collect_all_zones=True) if objs_data_txt else {}

    for oid, oname in obj_names.items():
        om = obj_meta.get(oid) or {}
        ozones = om.get("zones") or []
        if is_excluded_non_forever_entry("object", oid, oname, zones=ozones, from_classic_fallback=True):
            excluded_count += 1
            continue
        rec = {"name": oname}
        prof, skill = infer_object_profession(oname)
        if prof:
            rec["prof"] = prof
        if skill > 0:
            rec["skill"] = skill
        if ozones:
            rec["zones"] = ozones
        objects[oid] = rec
    reporter.log(
        f"[5/5 Objects] Compiled {len(objects):,} Forever-safe objects "
        f"(total Classic-Era/SoD/TBC/stub entries filtered out: {excluded_count:,})."
    )

    # Note: We intentionally DO NOT pull `wow_classic_era` SpellName DB2 here because it contains
    # Season of Discovery (SoD) runes/abilities and Classic-Era-only spells. Use `--forever-db2-dir`
    # or a Wago `1.60.*` build for full Warcraft Forever spells.
    got_bulk = (len(items) > 0) or (len(quests) > 0) or (len(npcs) > 0)
    return items, quests, npcs, objects, spells, got_bulk


# ---------------------------------------------------------------------------
# Wowhead Live Tooltip Enricher (for custom IDs or --wowhead-enrich)
# ---------------------------------------------------------------------------

def preflight_check(
    cache_dir: Path,
    timeout: float = 6.0,
    opener: Optional[urllib.request.OpenerDirector] = None,
    locale: str = "deDE",
) -> Tuple[bool, str, float]:
    """Quick single-request connectivity check against Wowhead tooltips (opt-in only)."""
    t0 = time.monotonic()
    locale_id = WOWHEAD_LOCALE_IDS.get(locale, 0)
    url = WOWHEAD_TOOLTIP_URL.format(kind="item", entity_id=19019, locale_id=locale_id)
    req = _make_request(url, referer="https://www.wowhead.com/classic/")
    open_fn = opener.open if opener is not None else urllib.request.urlopen
    try:
        with open_fn(req, timeout=min(timeout, 6.0)) as resp:
            raw = resp.read().decode("utf-8", errors="replace")
            data = json.loads(raw)
            elapsed = time.monotonic() - t0
            if isinstance(data, dict) and data.get("name"):
                cache_dir.mkdir(parents=True, exist_ok=True)
                (cache_dir / f"item_19019_{locale_id}.json").write_text(
                    json.dumps(data, ensure_ascii=False), encoding="utf-8"
                )
                return True, f"HTTP 200 ({data['name']})", elapsed
            return False, "Unexpected non-JSON response from Wowhead", elapsed
    except urllib.error.HTTPError as exc:
        return False, f"HTTP {exc.code} {exc.reason}", time.monotonic() - t0
    except Exception as exc:
        return False, f"{type(exc).__name__}: {exc}", time.monotonic() - t0


def fetch_json_cached_with_status(
    kind: str,
    entity_id: int,
    cache_dir: Path,
    delay: float,
    timeout: float = 8.0,
    retries: int = 1,
    warn_fn: Optional[Callable[[str], None]] = None,
    opener: Optional[urllib.request.OpenerDirector] = None,
    locale: str = "deDE",
) -> Tuple[Optional[Dict[str, Any]], str]:
    locale_id = WOWHEAD_LOCALE_IDS.get(locale, 0)
    cache_dir.mkdir(parents=True, exist_ok=True)
    cache_file = cache_dir / f"{kind}_{entity_id}_{locale_id}.json"
    if cache_file.exists():
        try:
            cached = json.loads(cache_file.read_text(encoding="utf-8"))
            if isinstance(cached, dict) and cached.get("name"):
                return cached, "cache"
        except Exception:
            pass

    url = WOWHEAD_TOOLTIP_URL.format(kind=kind, entity_id=entity_id, locale_id=locale_id)
    req = _make_request(url, referer="https://www.wowhead.com/classic/")
    open_fn = opener.open if opener is not None else urllib.request.urlopen

    last_err: Optional[Exception] = None
    for attempt in range(retries + 1):
        try:
            if delay > 0:
                time.sleep(delay)
            with open_fn(req, timeout=timeout) as resp:
                raw = resp.read().decode("utf-8", errors="replace")
                data = json.loads(raw)
                if isinstance(data, dict) and data.get("name"):
                    cache_file.write_text(
                        json.dumps(data, ensure_ascii=False), encoding="utf-8"
                    )
                    return data, "live"
                return None, "miss"
        except urllib.error.HTTPError as exc:
            last_err = exc
            if exc.code == 404:
                return None, "miss"
            if exc.code in (403, 429):
                msg = f"[warn] Wowhead returned HTTP {exc.code} for {kind}:{entity_id}"
                if warn_fn is not None:
                    warn_fn(msg)
                else:
                    sys.stderr.write(msg + "\n")
                return None, "blocked"
            if attempt < retries:
                time.sleep(min(2.0, max(delay, 0.4) * (attempt + 1)))
        except Exception as exc:
            last_err = exc
            if attempt < retries:
                time.sleep(min(2.0, max(delay, 0.4) * (attempt + 1)))

    msg = f"[warn] Failed to fetch {kind}:{entity_id} ({last_err})"
    if warn_fn is not None:
        warn_fn(msg)
    else:
        sys.stderr.write(msg + "\n")
    return None, "error"


def fetch_json_cached(
    kind: str,
    entity_id: int,
    cache_dir: Path,
    delay: float,
    timeout: float = 8.0,
    retries: int = 1,
) -> Optional[Dict[str, Any]]:
    data, _ = fetch_json_cached_with_status(
        kind=kind,
        entity_id=entity_id,
        cache_dir=cache_dir,
        delay=delay,
        timeout=timeout,
        retries=retries,
    )
    return data


def strip_html(text: str) -> str:
    clean = re.sub(r"<br\s*/?>", " ", text, flags=re.IGNORECASE)
    clean = re.sub(r"<[^>]+>", "", clean)
    clean = html.unescape(clean)
    clean = re.sub(r"\s+", " ", clean).strip()
    return clean


def parse_item_tooltip(data: Dict[str, Any], fallback: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
    out = dict(fallback or {})
    out["name"] = str(data.get("name") or out.get("name") or "Unknown Item")
    if "quality" in data and isinstance(data["quality"], int):
        out["q"] = data["quality"]
    tooltip = str(data.get("tooltip") or "")
    m_ilvl = re.search(r"Item Level\s*(?:<!--ilvl-->)?(\d+)", tooltip, re.IGNORECASE)
    if m_ilvl:
        out["ilvl"] = int(m_ilvl.group(1))
    if data.get("icon"):
        out["icon"] = str(data["icon"])
    out.setdefault("q", 1)
    out.setdefault("src", "Warcraft Forever DB")
    return out


def parse_quest_tooltip(data: Dict[str, Any], fallback: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
    out = dict(fallback or {})
    out["name"] = str(data.get("name") or out.get("name") or "Unknown Quest")
    tooltip = strip_html(str(data.get("tooltip") or ""))
    m_lvl = re.search(r"Level\s+(\d+)", tooltip, re.IGNORECASE)
    if m_lvl:
        out["lvl"] = int(m_lvl.group(1))
    out.setdefault("lvl", 60)
    return out


def parse_npc_tooltip(data: Dict[str, Any], fallback: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
    out = dict(fallback or {})
    out["name"] = str(data.get("name") or out.get("name") or "Unknown NPC")
    tooltip = strip_html(str(data.get("tooltip") or ""))
    m_lvl = re.search(r"Level\s+(\d+|\?\?)", tooltip, re.IGNORECASE)
    if m_lvl:
        out["lvl"] = 63 if m_lvl.group(1) == "??" else int(m_lvl.group(1))
    if out.get("lvl", 0) >= 63:
        out["boss"] = True
    return out


def parse_object_tooltip(data: Dict[str, Any], fallback: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
    out = dict(fallback or {})
    out["name"] = str(data.get("name") or out.get("name") or "Unknown Object")
    tooltip = strip_html(str(data.get("tooltip") or ""))
    m_req = re.search(r"Requires\s+(Herbalism|Mining|Fishing|Lockpicking)\s*\((\d+)\)", tooltip, re.IGNORECASE)
    if m_req:
        out["prof"] = m_req.group(1).title()
        out["skill"] = int(m_req.group(2))
    return out


def parse_spell_tooltip(data: Dict[str, Any], fallback: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
    out = dict(fallback or {})
    out["name"] = str(data.get("name") or out.get("name") or "Unknown Spell")
    if data.get("icon"):
        out["icon"] = str(data["icon"])
    tooltip = strip_html(str(data.get("tooltip") or ""))
    if tooltip and not out.get("desc"):
        out["desc"] = tooltip[:160]
    return out


# ---------------------------------------------------------------------------
# Safe Lua 5.1 Serializer (Chunked to avoid Lua 5.1 262k constant-pool limit!)
# ---------------------------------------------------------------------------

def lua_escape(value: str) -> str:
    return (
        value.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\r", " ")
        .replace("\n", " ")
    )


def to_lua_value(val: Any) -> str:
    if val is None:
        return "nil"
    if isinstance(val, bool):
        return "true" if val else "false"
    if isinstance(val, (int, float)):
        return str(val)
    if isinstance(val, str):
        return f'"{lua_escape(val)}"'
    if isinstance(val, (list, tuple)):
        return "{" + ",".join(to_lua_value(v) for v in val) + "}"
    if isinstance(val, dict):
        parts = []
        for k in sorted(val.keys()):
            v = val[k]
            if v is None or v == "" or v == []:
                continue
            if isinstance(k, str) and re.match(r"^[A-Za-z_][A-Za-z0-9_]*$", k):
                parts.append(f"{k}={to_lua_value(v)}")
            else:
                parts.append(f"[{to_lua_value(k)}]={to_lua_value(v)}")
        return "{" + ",".join(parts) + "}"
    return f'"{lua_escape(str(val))}"'


def encode_compact_db_entry(table_name: str, entry: Any) -> Any:
    """Losslessly compact simple DB entries into Lua strings to eliminate tens of
    thousands of tiny Lua table allocations at WoW login (saving RAM & GC time).

    - Items with only {name, q?, ilvl?} -> "<q>|<ilvl>|<name>"
      (decoded in Lua via string.match(s, "^(%d*)|(%d*)|(.*)$"), lossless even if name contains '|').
    - Spells / Objects / NPCs / Quests with only {name} -> "<name>".
    - Rich entries with additional fields remain standard readable Lua tables.
    """
    if not isinstance(entry, dict):
        return entry
    active = {k: v for k, v in entry.items() if v is not None and v != "" and v != []}
    if not active:
        return entry

    name = active.get("name")
    if not isinstance(name, str) or name == "":
        return entry

    keys = set(active.keys())
    if table_name == "Items":
        if keys <= {"name", "q", "ilvl"}:
            q_val = active.get("q")
            ilvl_val = active.get("ilvl")
            q_ok = q_val is None or (isinstance(q_val, int) and not isinstance(q_val, bool) and q_val >= 0)
            ilvl_ok = ilvl_val is None or (isinstance(ilvl_val, int) and not isinstance(ilvl_val, bool) and ilvl_val >= 0)
            if q_ok and ilvl_ok:
                q_str = "" if q_val is None else str(q_val)
                ilvl_str = "" if ilvl_val is None else str(ilvl_val)
                return f"{q_str}|{ilvl_str}|{name}"
        return entry

    if keys == {"name"}:
        return name

    return entry


def write_lua_table_file(
    path: Path,
    table_name: str,
    entries: Dict[int, Dict[str, Any]],
    header_note: str,
    chunk_size: int = 2000,
) -> int:
    """Write a Lua 5.1 safe table file split into anonymous loader closures.

    Splitting every 2,000 entries into `(function(T) ... end)(DB.<Table>)`
    prevents WoW Classic's Lua 5.1 VM from ever hitting the 262,144
    constant-table limit even with 50,000+ entries in one file.
    Simple entries are compactly stored as strings via encode_compact_db_entry()
    to drastically cut Lua RAM usage and load time while staying 100% readable.
    """
    path.parent.mkdir(parents=True, exist_ok=True)
    lines: List[str] = [
        f"-- PluribusDB :: {header_note}",
        "-- Auto-generated by tools/fetch_wowhead_db.py -- DO NOT hand-edit; re-run script to refresh.",
        "local DB = _G.PluribusDB",
        "if not DB then return end",
        "local T = {}",
        f"DB.{table_name} = T",
        "local function _c(fn) fn(T) end",
    ]
    sorted_ids = sorted(entries.keys())
    for start in range(0, len(sorted_ids), chunk_size):
        batch = sorted_ids[start : start + chunk_size]
        lines.append("_c(function(t)")
        for eid in batch:
            compact_val = encode_compact_db_entry(table_name, entries[eid])
            lines.append(f"t[{eid}]={to_lua_value(compact_val)}")
        lines.append("end)")
    lines.append("")
    content = "\n".join(lines)
    sm = _load_sync_manager()
    _, nbytes = sm.write_text_if_changed(path, content, ignore_timestamp=False)
    return nbytes


# ---------------------------------------------------------------------------
# Warcraft Forever Map Data Reader & Lua-Friendly NavMesh Compiler
# ---------------------------------------------------------------------------
# Supports:
#   1. Loose / extracted WoW .adt terrain files (Azeroth / Kalimdor)
#   2. Pre-extracted Recast/Detour .mmtile files (mmaps/000XXYY.mmtile, 001XXYY.mmtile)
#   3. Pre-extracted MaNGOS/Trinity .map files (maps/000XXYY.map, 001XXYY.map)
#   4. Native WoW CASC storage (Data/data/*.idx + Data/data/data.* + .build.info)
#   5. Legacy MPQ archives (terrain.MPQ / patch*.MPQ)
# Strictly scoped to Classic Azeroth (Map 0) & Kalimdor (Map 1) -- NEVER TBC/WotLK!

WOW_TILE_SIZE = 1600.0 / 3.0            # 533.3333333333334 yards per ADT tile
WOW_CHUNK_SIZE = WOW_TILE_SIZE / 16.0   # 33.333333333333336 yards per MCNK
WOW_UNIT_SIZE = WOW_CHUNK_SIZE / 8.0    # 4.166666666666667 yards per MCVT quad
WOW_MAP_HALF = 32.0 * WOW_TILE_SIZE     # 17066.666666666668 yards
COMMUNITY_LISTFILE_URL = "https://github.com/wowdev/wow-listfile/releases/latest/download/community-listfile.csv"

# Surface classification IDs for convex NavMesh polygons
NAV_SURF_BLOCK = -1   # Impassable cliff/mountain (>max_slope), lava/slime, or void
NAV_SURF_GROUND = 0   # Flat / comfortable outdoor walkable ground (uses live mount/land/travel speed)
NAV_SURF_WATER = 1    # Swimmable water (uses live swim / Aquatic Form speed)
NAV_SURF_STEEP = 2    # Climbable steep outdoor hill (35-50 deg, uses landSpeed * 0.80)
NAV_SURF_INDOOR = 3   # Indoor building / multi-story floor / cave / tunnel (NO mounting; uses on-foot indoor speed!)

# Accurate Classic 1.12 / Warcraft Forever 1.60.1 WorldMapArea bounds:
# zone_name -> (map_id, loc_left_y, loc_right_y, loc_top_x, loc_bottom_x)
# map_id: 0 = Azeroth (Eastern Kingdoms), 1 = Kalimdor
FOREVER_ZONE_BOUNDS: Dict[str, Tuple[int, float, float, float, float]] = {
    # Eastern Kingdoms (Map 0: Azeroth)
    "Elwynn Forest":        (0,  1535.42, -1935.42,  -7940.00, -10254.00),
    "Stormwind City":       (0,  1256.25,   -87.50,  -8160.42,  -9056.25),
    "Westfall":             (0,  3016.67,  -483.33,  -9291.67, -11625.00),
    "Redridge Mountains":   (0, -1570.83, -3741.67,  -8575.00, -10021.67),
    "Duskwood":             (0,   833.33, -1866.67,  -9716.67, -11516.67),
    "Stranglethorn Vale":   (0,  2245.83, -4135.42, -11270.83, -15525.00),
    "Dun Morogh":           (0,  1837.50, -3087.50,  -3875.00,  -7158.33),
    "Ironforge":            (0,  -713.54, -1503.54,  -4569.79,  -5096.46),
    "Loch Modan":           (0, -1993.75, -4752.08,  -4487.50,  -6326.04),
    "Wetlands":             (0,  -389.58, -4525.00,  -2141.67,  -4897.92),
    "Arathi Highlands":     (0,  -950.00, -4550.00,   -200.00,  -2600.00),
    "Hillsbrad Foothills":  (0,   983.33, -2216.67,    400.00,  -1733.33),
    "Alterac Mountains":    (0,   950.00, -1850.00,   1566.67,   -300.00),
    "Silverpine Forest":    (0,  3450.00,  -750.00,   1666.67,  -1133.33),
    "Tirisfal Glades":      (0,  3033.33, -1485.42,   3837.50,    825.00),
    "Undercity":            (0,   712.50,  -246.88,   1968.75,   1329.17),
    "Western Plaguelands":  (0,  -466.67, -4766.67,   3366.67,    500.00),
    "Eastern Plaguelands":  (0, -2287.50, -6158.33,   3804.17,   1223.96),
    "The Hinterlands":      (0, -1575.00, -5425.00,   1466.67,  -1100.00),
    "Badlands":             (0, -2106.25, -4593.75,  -5893.75,  -7552.08),
    "Searing Gorge":        (0,  -312.50, -2543.75,  -6100.00,  -7587.50),
    "Burning Steppes":      (0,  -441.67, -3370.83,  -7031.25,  -8983.33),
    "Swamp of Sorrows":     (0, -2222.92, -4516.67,  -9627.08, -11156.25),
    "Blasted Lands":        (0, -1512.50, -4862.50, -10425.00, -12658.33),
    "Deadwind Pass":        (0,  -916.67, -3416.67,  -9866.67, -11533.33),
    # Kalimdor (Map 1: Kalimdor)
    "Durotar":              (1, -1962.50, -7250.00,   1808.33,  -1716.67),
    "Orgrimmar":            (1, -3720.83, -5122.92,   2277.08,   1341.67),
    "The Barrens":          (1,  2575.00, -7558.33,   1600.00,  -5156.25),
    "Mulgore":              (1,  2204.17, -2933.33,   -404.17,  -3829.17),
    "Thunder Bluff":        (1,   656.25,  -387.50,   -841.67,  -1537.50),
    "Teldrassil":           (1,  3814.58, -1277.08,  11831.25,   8437.50),
    "Darnassus":            (1,  2983.33,  1925.00,  10268.75,   9562.50),
    "Darkshore":            (1,  3825.00, -2725.00,   8266.67,   3900.00),
    "Ashenvale":            (1,  1700.00, -4066.67,   4672.92,    829.17),
    "Stonetalon Mountains": (1,  3316.67, -1566.67,   3020.83,   -235.42),
    "Desolace":             (1,  4233.33,  -262.50,    452.08,  -2545.83),
    "Thousand Needles":     (1,  -433.33, -4833.33,  -3966.67,  -6900.00),
    "Dustwallow Marsh":     (1, -1500.00, -6750.00,  -2033.33,  -5533.33),
    "Tanaris":              (1,  -850.00, -7750.00,  -6250.00, -10850.00),
    "Feralas":              (1,  5441.67, -1508.33,  -2366.67,  -7000.00),
    "Un'Goro Crater":       (1,   533.33, -3166.67,  -5966.67,  -8433.33),
    "Silithus":             (1,  2645.83,  -837.50,  -5958.33,  -8281.25),
    "Felwood":              (1,  1925.00, -3825.00,   7133.33,   3300.00),
    "Winterspring":         (1, -1000.00, -8100.00,   8533.33,   3800.00),
    "Azshara":              (1, -3477.08, -8547.92,   5341.67,   1960.42),
    "Moonglade":            (1, -1381.25, -3689.58,   8491.67,   6952.08),
}

MAP_ID_TO_NAME: Dict[int, str] = {0: "Azeroth", 1: "Kalimdor"}
MAP_NAME_TO_ID: Dict[str, int] = {"azeroth": 0, "kalimdor": 1}


def load_zone_bounds_overrides(search_dirs: Sequence[Path], reporter: Optional[ProgressReporter] = None) -> Dict[str, Tuple[int, float, float, float, float]]:
    """Return FOREVER_ZONE_BOUNDS refined by any local WorldMapArea.csv / UiMapAssignment.csv."""
    bounds = dict(FOREVER_ZONE_BOUNDS)
    norm_lookup = {z.lower(): z for z in bounds}
    for d in search_dirs:
        if not d or not d.exists():
            continue
        for fname in ("WorldMapArea.csv", "worldmaparea.csv", "UiMapAssignment.csv", "uimapassignment.csv"):
            fpath = d / fname
            if not fpath.is_file():
                continue
            updated = 0
            try:
                with fpath.open("r", encoding="utf-8-sig", errors="replace", newline="") as fh:
                    reader = csv.DictReader(fh)
                    for row in reader:
                        zraw = (row.get("AreaName") or row.get("Name") or row.get("ZoneName") or "").strip()
                        if not zraw:
                            continue
                        cz = norm_lookup.get(zraw.lower())
                        if not cz:
                            continue
                        mid_raw = row.get("MapID") or row.get("ContinentID") or ""
                        try:
                            mid = int(float(mid_raw))
                        except (ValueError, TypeError):
                            continue
                        if mid not in (0, 1):
                            continue
                        try:
                            # WorldMapArea uses LocLeft/LocRight/LocTop/LocBottom;
                            # UiMapAssignment uses Region[0..5] (Xmin,Ymin,Zmin,Xmax,Ymax,Zmax)
                            if "LocLeft" in row and row.get("LocLeft"):
                                l = float(row["LocLeft"])
                                r = float(row["LocRight"])
                                t = float(row["LocTop"])
                                b = float(row["LocBottom"])
                            elif "Region[0]" in row and row.get("Region[0]"):
                                x_min = float(row["Region[0]"])
                                y_min = float(row["Region[1]"])
                                x_max = float(row["Region[3]"])
                                y_max = float(row["Region[4]"])
                                l, r, t, b = y_max, y_min, x_max, x_min
                            else:
                                continue
                        except (ValueError, TypeError):
                            continue
                        if l > r and t > b and (l - r) >= 200.0 and (t - b) >= 200.0:
                            bounds[cz] = (mid, round(l, 2), round(r, 2), round(t, 2), round(b, 2))
                            updated += 1
            except OSError:
                continue
            if updated > 0 and reporter is not None:
                reporter.log(f"[NavMesh] Refined {updated} zone world bounds from {fpath.name}.")
    return bounds


def _tiles_overlapping_zone(bounds: Tuple[int, float, float, float, float]) -> List[Tuple[int, int]]:
    """Return all (tx, ty) ADT tiles (0..63) overlapping a zone's world bounding box."""
    _, loc_left, loc_right, loc_top, loc_bottom = bounds
    tx_min = max(0, min(63, int(math.floor(32.0 - loc_left / WOW_TILE_SIZE))))
    tx_max = max(0, min(63, int(math.floor(32.0 - loc_right / WOW_TILE_SIZE))))
    ty_min = max(0, min(63, int(math.floor(32.0 - loc_top / WOW_TILE_SIZE))))
    ty_max = max(0, min(63, int(math.floor(32.0 - loc_bottom / WOW_TILE_SIZE))))
    out: List[Tuple[int, int]] = []
    for tx in range(tx_min, tx_max + 1):
        for ty in range(ty_min, ty_max + 1):
            out.append((tx, ty))
    return out


# ---------------------------------------------------------------------------
# Jenkins96 (lookup3 hashlittle2) for WoW CASC Root Filename Hashes
# ---------------------------------------------------------------------------

def _rot32(x: int, k: int) -> int:
    return ((x << k) | (x >> (32 - k))) & 0xFFFFFFFF


def jenkins96_hash(path_str: str) -> int:
    """Compute WoW's 64-bit Jenkins96 (pc<<32 | pb) hash for a normalized CASC file path."""
    data = path_str.replace("/", "\\").upper().encode("ascii", errors="ignore")
    length = len(data)
    a = b = c = (0xDEADBEEF + length) & 0xFFFFFFFF
    idx = 0
    while length - idx > 12:
        k0, k1, k2 = struct.unpack_from("<III", data, idx)
        a = (a + k0) & 0xFFFFFFFF
        b = (b + k1) & 0xFFFFFFFF
        c = (c + k2) & 0xFFFFFFFF
        a = (a - c) & 0xFFFFFFFF; a ^= _rot32(c, 4);  c = (c + b) & 0xFFFFFFFF
        b = (b - a) & 0xFFFFFFFF; b ^= _rot32(a, 6);  a = (a + c) & 0xFFFFFFFF
        c = (c - b) & 0xFFFFFFFF; c ^= _rot32(b, 8);  b = (b + a) & 0xFFFFFFFF
        a = (a - c) & 0xFFFFFFFF; a ^= _rot32(c, 16); c = (c + b) & 0xFFFFFFFF
        b = (b - a) & 0xFFFFFFFF; b ^= _rot32(a, 19); a = (a + c) & 0xFFFFFFFF
        c = (c - b) & 0xFFFFFFFF; c ^= _rot32(b, 4);  b = (b + a) & 0xFFFFFFFF
        idx += 12

    rem = data[idx:]
    rlen = len(rem)
    if rlen > 0:
        padded = rem + b"\x00" * (12 - rlen)
        k0, k1, k2 = struct.unpack("<III", padded)
        a = (a + k0) & 0xFFFFFFFF
        b = (b + k1) & 0xFFFFFFFF
        c = (c + k2) & 0xFFFFFFFF
        c ^= b; c = (c - _rot32(b, 14)) & 0xFFFFFFFF
        a ^= c; a = (a - _rot32(c, 11)) & 0xFFFFFFFF
        b ^= a; b = (b - _rot32(a, 25)) & 0xFFFFFFFF
        c ^= b; c = (c - _rot32(b, 16)) & 0xFFFFFFFF
        a ^= c; a = (a - _rot32(c, 4)) & 0xFFFFFFFF
        b ^= a; b = (b - _rot32(a, 14)) & 0xFFFFFFFF
        c ^= b; c = (c - _rot32(b, 24)) & 0xFFFFFFFF

    return (c << 32) | b


# ---------------------------------------------------------------------------
# Pure-Python WoW CASC Storage Reader (Data/data/*.idx + data.* + .build.info)
# ---------------------------------------------------------------------------

def decode_blte(raw: bytes) -> Optional[bytes]:
    """Decode a WoW BLTE-encoded block ('N' raw and 'Z' zlib chunks)."""
    if len(raw) < 8 or raw[:4] != b"BLTE":
        return None
    header_size = struct.unpack_from(">I", raw, 4)[0]
    if header_size == 0:
        if len(raw) < 9:
            return None
        mode = raw[8:9]
        payload = raw[9:]
        if mode == b"N":
            return payload
        if mode == b"Z":
            try:
                return zlib.decompress(payload)
            except zlib.error:
                return None
        return None

    if len(raw) < header_size or header_size < 12:
        return None
    chunk_count = (raw[9] << 16) | (raw[10] << 8) | raw[11]
    pos = 12
    chunks: List[Tuple[int, int]] = []
    for _ in range(chunk_count):
        if pos + 24 > header_size:
            return None
        comp_size, decomp_size = struct.unpack_from(">II", raw, pos)
        chunks.append((comp_size, decomp_size))
        pos += 24

    out = bytearray()
    data_pos = header_size
    for comp_size, _ in chunks:
        if comp_size < 1 or data_pos + comp_size > len(raw):
            return None
        mode = raw[data_pos : data_pos + 1]
        payload = raw[data_pos + 1 : data_pos + comp_size]
        data_pos += comp_size
        if mode == b"N":
            out.extend(payload)
        elif mode == b"Z":
            try:
                out.extend(zlib.decompress(payload))
            except zlib.error:
                return None
        elif mode == b"E":
            # Encrypted chunk (unreadable without TACT key)
            return None
        else:
            return None
    return bytes(out)


class CascStorage:
    """Zero-dependency pure-Python reader for WoW / Warcraft Forever CASC Data folders."""

    def __init__(self, root_dir: Path, data_dir: Path, reporter: Optional[ProgressReporter] = None) -> None:
        self.root_dir = root_dir
        self.data_dir = data_dir
        self.reporter = reporter
        self.build_key: str = ""
        self.product_name: str = ""
        self.version_str: str = ""
        self.encoding_ekey: bytes = b""
        self.root_ckey: bytes = b""
        self.root_ekey: bytes = b""
        self.index_map: Dict[bytes, Tuple[int, int, int]] = {}
        self._enc_data: bytes = b""
        self._enc_page_keys: List[bytes] = []
        self._enc_pages_offset: int = 0
        self._enc_page_size: int = 4096
        self._enc_ckey_size: int = 16
        self._enc_ekey_size: int = 16
        self.fdid_to_ckey: Dict[int, bytes] = {}
        self.hash_to_ckey: Dict[int, bytes] = {}
        self._archive_handles: Dict[int, Any] = {}

    def close(self) -> None:
        for fh in self._archive_handles.values():
            try:
                fh.close()
            except OSError:
                pass
        self._archive_handles.clear()

    def _log(self, msg: str) -> None:
        if self.reporter is not None:
            self.reporter.log(msg)

    def open(self, wanted_hashes: Set[int], wanted_fdids: Set[int]) -> bool:
        if not self.build_key and not self._parse_build_info():
            return False
        if not self.encoding_ekey and not self._parse_build_config():
            return False
        if not self.index_map and not self._load_indices():
            return False
        if not self._enc_page_keys and not self._load_encoding():
            return False
        if not self._load_root(wanted_hashes, wanted_fdids):
            return False
        return True

    def _parse_build_info(self) -> bool:
        candidates = [
            self.root_dir / ".build.info",
            self.root_dir.parent / ".build.info",
            self.data_dir.parent / ".build.info",
        ]
        build_info = next((p for p in candidates if p.is_file()), None)
        if not build_info:
            return False
        try:
            lines = [ln.strip() for ln in build_info.read_text(encoding="utf-8", errors="replace").splitlines() if ln.strip()]
        except OSError:
            return False
        if len(lines) < 2:
            return False
        cols = [c.split("!", 1)[0].strip() for c in lines[0].split("|")]
        rows: List[Dict[str, str]] = []
        for ln in lines[1:]:
            vals = ln.split("|")
            row = {cols[i]: (vals[i].strip() if i < len(vals) else "") for i in range(len(cols))}
            rows.append(row)

        def row_priority(r: Dict[str, str]) -> Tuple[int, int]:
            active = 1 if r.get("Active", "0") == "1" else 0
            prod = (r.get("Product") or "").lower()
            ver = (r.get("Version") or "").lower()
            tags = (r.get("Tags") or "").lower()
            if "forever" in prod or "forever" in tags or ver.startswith(FOREVER_VERSION_PREFIX):
                return (active, 4)
            if "classic_era" in prod or "classic" in prod:
                return (active, 2)
            return (active, 1)

        rows.sort(key=row_priority, reverse=True)
        chosen = rows[0]
        bk = chosen.get("Build Key", "").strip().lower()
        if len(bk) < 32:
            return False
        self.build_key = bk
        self.product_name = chosen.get("Product", "") or "unknown"
        self.version_str = chosen.get("Version", "") or "unknown"
        self._log(f"[CASC] Detected build '{self.product_name}' ({self.version_str}), key={bk[:12]}...")
        return True

    def _parse_build_config(self) -> bool:
        bk = self.build_key
        cfg_path = self.data_dir / "config" / bk[:2] / bk[2:4] / bk
        if not cfg_path.is_file():
            return False
        try:
            text = cfg_path.read_text(encoding="utf-8", errors="replace")
        except OSError:
            return False
        for line in text.splitlines():
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = [p.strip() for p in line.split("=", 1)]
            parts = v.split()
            if k == "encoding" and len(parts) >= 2:
                self.encoding_ekey = bytes.fromhex(parts[1])
            elif k == "root" and len(parts) >= 1:
                self.root_ckey = bytes.fromhex(parts[0])
                if len(parts) >= 2:
                    self.root_ekey = bytes.fromhex(parts[1])
        return bool(self.encoding_ekey and (self.root_ckey or self.root_ekey))

    def _load_indices(self) -> bool:
        idx_dir = self.data_dir / "data"
        if not idx_dir.is_dir():
            return False
        # Keep the latest .idx version per bucket (first 2 hex digits)
        best_per_bucket: Dict[str, Tuple[int, Path]] = {}
        for p in idx_dir.glob("*.idx"):
            m = re.match(r"^([0-9a-fA-F]{2})([0-9a-fA-F]{8})\.idx$", p.name)
            if not m:
                continue
            bucket = m.group(1).lower()
            ver = int(m.group(2), 16)
            prev = best_per_bucket.get(bucket)
            if prev is None or ver > prev[0]:
                best_per_bucket[bucket] = (ver, p)
        if not best_per_bucket:
            return False

        total_entries = 0
        for _, idx_path in sorted(best_per_bucket.values(), key=lambda x: x[1].name):
            try:
                raw = idx_path.read_bytes()
            except OSError:
                continue
            if len(raw) < 40:
                continue
            hdr_hash_size, _ = struct.unpack_from("<II", raw, 0)
            pos = 8
            if pos + hdr_hash_size > len(raw):
                continue
            version = struct.unpack_from("<H", raw, pos)[0]
            if version not in (7, 8):
                continue
            ekey_len = raw[pos + 6]
            size_len = raw[pos + 4]
            offset_len = raw[pos + 5]
            offset_bits = raw[pos + 7]
            entry_size = ekey_len + offset_len + size_len
            if entry_size <= 0 or ekey_len < 9 or offset_len < 4 or size_len < 4:
                continue
            # Entries block begins after 8 + hdr_hash_size, aligned to 16 bytes
            block_pos = (8 + hdr_hash_size + 15) & ~15
            if block_pos + 8 > len(raw):
                continue
            entries_size, _ = struct.unpack_from("<II", raw, block_pos)
            epos = block_pos + 8
            eend = min(len(raw), epos + entries_size)
            offset_mask = (1 << offset_bits) - 1
            while epos + entry_size <= eend:
                key9 = raw[epos : epos + 9]
                off_bytes = raw[epos + ekey_len : epos + ekey_len + offset_len]
                size_bytes = raw[epos + ekey_len + offset_len : epos + entry_size]
                packed_off = int.from_bytes(off_bytes, "big")
                enc_size = int.from_bytes(size_bytes, "little")
                archive_id = packed_off >> offset_bits
                archive_off = packed_off & offset_mask
                if enc_size > 0 and key9 not in self.index_map:
                    self.index_map[key9] = (archive_id, archive_off, enc_size)
                    total_entries += 1
                epos += entry_size
        self._log(f"[CASC] Loaded {len(best_per_bucket)} index buckets ({len(self.index_map):,} entries).")
        return len(self.index_map) > 0

    def read_by_ekey(self, ekey: bytes) -> Optional[bytes]:
        loc = self.index_map.get(ekey[:9])
        if not loc:
            return None
        archive_id, archive_off, enc_size = loc
        fh = self._archive_handles.get(archive_id)
        if fh is None:
            arch_path = self.data_dir / "data" / f"data.{archive_id:03d}"
            if not arch_path.is_file():
                return None
            try:
                fh = arch_path.open("rb")
            except OSError:
                return None
            self._archive_handles[archive_id] = fh
        try:
            fh.seek(archive_off)
            # CASC data entries have a 30-byte local header before the BLTE block
            chunk = fh.read(enc_size)
        except OSError:
            return None
        if len(chunk) < 34:
            return None
        if chunk[30:34] == b"BLTE":
            return decode_blte(chunk[30:])
        blte_idx = chunk.find(b"BLTE", 0, 64)
        if blte_idx >= 0:
            return decode_blte(chunk[blte_idx:])
        return None

    def _load_encoding(self) -> bool:
        enc = self.read_by_ekey(self.encoding_ekey)
        if not enc or len(enc) < 22 or enc[:2] != b"EN":
            return False
        ckey_size = enc[3]
        ekey_size = enc[4]
        ce_page_kb, _, ce_page_count, _, _, espec_size = struct.unpack_from(">HHIIBI", enc, 5)
        page_size = ce_page_kb * 1024
        idx_start = 22 + espec_size
        idx_stride = ckey_size + 16
        pages_start = idx_start + ce_page_count * idx_stride
        if pages_start > len(enc) or page_size <= 0:
            return False
        page_keys: List[bytes] = []
        for i in range(ce_page_count):
            off = idx_start + i * idx_stride
            page_keys.append(enc[off : off + ckey_size])
        self._enc_data = enc
        self._enc_page_keys = page_keys
        self._enc_pages_offset = pages_start
        self._enc_page_size = page_size
        self._enc_ckey_size = ckey_size
        self._enc_ekey_size = ekey_size
        return len(page_keys) > 0

    def ckey_to_ekey(self, ckey: bytes) -> Optional[bytes]:
        if not self._enc_page_keys:
            return None
        page_idx = bisect.bisect_right(self._enc_page_keys, ckey) - 1
        if page_idx < 0:
            return None
        p_start = self._enc_pages_offset + page_idx * self._enc_page_size
        p_end = min(len(self._enc_data), p_start + self._enc_page_size)
        pos = p_start
        ck_len = self._enc_ckey_size
        ek_len = self._enc_ekey_size
        data = self._enc_data
        while pos + 6 + ck_len <= p_end:
            key_count = data[pos]
            if key_count == 0:
                break
            # 1 byte key_count + 5 bytes file_size (big endian)
            ck_pos = pos + 6
            cur_ck = data[ck_pos : ck_pos + ck_len]
            ek_pos = ck_pos + ck_len
            if cur_ck == ckey:
                return data[ek_pos : ek_pos + ek_len]
            pos = ek_pos + key_count * ek_len
        return None

    def read_by_ckey(self, ckey: bytes) -> Optional[bytes]:
        ekey = self.ckey_to_ekey(ckey)
        if not ekey:
            return None
        return self.read_by_ekey(ekey)

    def _load_root(self, wanted_hashes: Set[int], wanted_fdids: Set[int]) -> bool:
        root_ekey = self.root_ekey or self.ckey_to_ekey(self.root_ckey)
        if not root_ekey:
            return False
        raw = self.read_by_ekey(root_ekey)
        if not raw or len(raw) < 16:
            return False

        pos = 0
        is_mfst = raw[:4] == b"TSFM"
        mfst_v2 = False
        if is_mfst:
            # Distinguish MFST v1 (12B: magic, total, named) vs v2 (24B: magic, hdr_size, version, total, named, pad)
            hdr_size_or_total = struct.unpack_from("<I", raw, 4)[0]
            if hdr_size_or_total in (20, 24) and struct.unpack_from("<I", raw, 8)[0] in (1, 2):
                pos = hdr_size_or_total
                mfst_v2 = True
            else:
                pos = 12

        total_len = len(raw)
        blocks_read = 0
        while pos + 12 <= total_len:
            if mfst_v2:
                if pos + 17 > total_len:
                    break
                num_rec, locale_flags, cf1, cf2, cf3 = struct.unpack_from("<IIIIB", raw, pos)
                content_flags = cf1 | cf2 | (cf3 << 17)
                pos += 17
            else:
                num_rec, content_flags, locale_flags = struct.unpack_from("<III", raw, pos)
                pos += 12

            if num_rec == 0 or num_rec > 2_000_000:
                break
            has_no_name_hash = bool(is_mfst and (content_flags & 0x10000000))
            fdids_end = pos + num_rec * 4
            if fdids_end > total_len:
                break

            # Decode delta-encoded FileDataIDs
            fdids = struct.unpack_from(f"<{num_rec}i", raw, pos)
            pos = fdids_end

            if is_mfst:
                ckeys_end = pos + num_rec * 16
                hashes_end = ckeys_end + (0 if has_no_name_hash else num_rec * 8)
                if hashes_end > total_len:
                    break
                cur_fdid = -1
                for i in range(num_rec):
                    cur_fdid += fdids[i] + 1
                    if wanted_fdids and cur_fdid in wanted_fdids and cur_fdid not in self.fdid_to_ckey:
                        self.fdid_to_ckey[cur_fdid] = raw[pos + i * 16 : pos + (i + 1) * 16]
                if not has_no_name_hash and wanted_hashes:
                    for i in range(num_rec):
                        nh = struct.unpack_from("<Q", raw, ckeys_end + i * 8)[0]
                        if nh in wanted_hashes and nh not in self.hash_to_ckey:
                            self.hash_to_ckey[nh] = raw[pos + i * 16 : pos + (i + 1) * 16]
                pos = hashes_end
            else:
                # Legacy root: interleaved (ckey[16], name_hash[8]) per record
                recs_end = pos + num_rec * 24
                if recs_end > total_len:
                    break
                cur_fdid = -1
                for i in range(num_rec):
                    cur_fdid += fdids[i] + 1
                    rpos = pos + i * 24
                    if wanted_fdids and cur_fdid in wanted_fdids and cur_fdid not in self.fdid_to_ckey:
                        self.fdid_to_ckey[cur_fdid] = raw[rpos : rpos + 16]
                    if wanted_hashes:
                        nh = struct.unpack_from("<Q", raw, rpos + 16)[0]
                        if nh in wanted_hashes and nh not in self.hash_to_ckey:
                            self.hash_to_ckey[nh] = raw[rpos : rpos + 16]
                pos = recs_end
            blocks_read += 1

        self._log(
            f"[CASC] Parsed root ({blocks_read} blocks): matched {len(self.hash_to_ckey)} ADT hashes, "
            f"{len(self.fdid_to_ckey)} FileDataIDs."
        )
        return (len(self.hash_to_ckey) + len(self.fdid_to_ckey)) > 0


def load_listfile_adt_fdids(
    listfile_path: Optional[Path],
    cache_dir: Path,
    wow_dir: Optional[Path],
    opener: Optional[urllib.request.OpenerDirector] = None,
    timeout: float = 15.0,
    allow_download: bool = False,
    reporter: Optional[ProgressReporter] = None,
) -> Dict[str, int]:
    """Map normalized lowercase ADT paths ('world/maps/azeroth/azeroth_XX_YY.adt') -> FileDataID."""
    candidates: List[Path] = []
    if listfile_path:
        candidates.append(listfile_path)
    if wow_dir:
        for base in (wow_dir, wow_dir.parent):
            candidates.append(base / "listfile.csv")
            candidates.append(base / "community-listfile.csv")
    cached_lf = cache_dir / "community-listfile.csv"
    candidates.append(cached_lf)

    chosen = next((p for p in candidates if p.is_file() and p.stat().st_size > 1024), None)
    if chosen is None and allow_download:
        try:
            cache_dir.mkdir(parents=True, exist_ok=True)
            if reporter:
                reporter.log("[CASC] Downloading WoW community-listfile.csv to resolve ADT FileDataIDs...")
            req = urllib.request.Request(COMMUNITY_LISTFILE_URL, headers={"User-Agent": USER_AGENT})
            with (opener.open(req, timeout=timeout) if opener else urllib.request.urlopen(req, timeout=timeout)) as resp:
                data = resp.read()
            if len(data) > 100_000:
                cached_lf.write_bytes(data)
                chosen = cached_lf
        except Exception as exc:
            if reporter:
                reporter.warn(f"[CASC] Could not download listfile ({exc}); using name-hash lookup only.")

    if chosen is None:
        return {}

    pat = re.compile(r"^world/maps/(azeroth|kalimdor)/(azeroth|kalimdor)_(\d+)_(\d+)\.adt$")
    mapping: Dict[str, int] = {}
    try:
        with chosen.open("r", encoding="utf-8", errors="ignore") as fh:
            for line in fh:
                if ";" not in line:
                    continue
                fid_s, path_s = line.strip().split(";", 1)
                norm = path_s.strip().replace("\\", "/").lower()
                if pat.match(norm) and fid_s.isdigit():
                    mapping[norm] = int(fid_s)
    except OSError:
        return {}
    if reporter and mapping:
        reporter.log(f"[CASC] Loaded {len(mapping):,} Classic Azeroth/Kalimdor ADT FileDataIDs from {chosen.name}.")
    return mapping


# ---------------------------------------------------------------------------
# Lightweight Pure-Python MPQ Archive Reader (Classic/Custom Repacks)
# ---------------------------------------------------------------------------

def _build_mpq_crypt_table() -> List[int]:
    table = [0] * 0x500
    seed = 0x00100001
    for i in range(0x100):
        idx = i
        for _ in range(5):
            seed = (seed * 125 + 3) % 0x2AAAAB
            t1 = (seed & 0xFFFF) << 16
            seed = (seed * 125 + 3) % 0x2AAAAB
            t2 = seed & 0xFFFF
            table[idx] = (t1 | t2) & 0xFFFFFFFF
            idx += 0x100
    return table


_MPQ_CRYPT_TABLE: Optional[List[int]] = None


def _mpq_crypt_table() -> List[int]:
    global _MPQ_CRYPT_TABLE
    if _MPQ_CRYPT_TABLE is None:
        _MPQ_CRYPT_TABLE = _build_mpq_crypt_table()
    return _MPQ_CRYPT_TABLE


def _mpq_hash_string(name: str, hash_type: int) -> int:
    tbl = _mpq_crypt_table()
    seed1 = 0x7FED7FED
    seed2 = 0xEEEEEEEE
    for ch in name.upper().encode("ascii", errors="ignore"):
        seed1 = (tbl[(hash_type << 8) + ch] ^ ((seed1 + seed2) & 0xFFFFFFFF)) & 0xFFFFFFFF
        seed2 = (ch + seed1 + seed2 + (seed2 << 5) + 3) & 0xFFFFFFFF
    return seed1


def _mpq_decrypt(buf: bytes, key: int) -> bytes:
    tbl = _mpq_crypt_table()
    seed = 0xEEEEEEEE
    n_words = len(buf) // 4
    out = bytearray(n_words * 4)
    for i in range(n_words):
        seed = (seed + tbl[0x400 + (key & 0xFF)]) & 0xFFFFFFFF
        val = struct.unpack_from("<I", buf, i * 4)[0]
        val ^= (key + seed) & 0xFFFFFFFF
        key = (((~key << 21) + 0x11111111) | (key >> 11)) & 0xFFFFFFFF
        seed = (val + seed + (seed << 5) + 3) & 0xFFFFFFFF
        struct.pack_into("<I", out, i * 4, val)
    return bytes(out)


class MpqReader:
    """Minimal pure-Python MPQ reader supporting uncompressed & zlib-compressed ADT files."""

    def __init__(self, path: Path) -> None:
        self.path = path
        self.fh = None
        self.header_offset = 0
        self.sector_size = 4096
        self.hash_table: List[Tuple[int, int, int, int]] = []
        self.block_table: List[Tuple[int, int, int, int]] = []

    def open(self) -> bool:
        try:
            self.fh = self.path.open("rb")
            raw_head = self.fh.read(65536)
        except OSError:
            return False
        off = raw_head.find(b"MPQ\x1a")
        if off < 0 or off + 32 > len(raw_head):
            self.close()
            return False
        self.header_offset = off
        _, _, _, _, sec_shift, ht_off, bt_off, ht_cnt, bt_cnt = struct.unpack_from("<IIIHHIIII", raw_head, off)
        self.sector_size = 512 << sec_shift
        if ht_cnt == 0 or bt_cnt == 0 or ht_cnt > 1_000_000 or bt_cnt > 1_000_000:
            self.close()
            return False
        try:
            self.fh.seek(off + ht_off)
            ht_raw = _mpq_decrypt(self.fh.read(ht_cnt * 16), _mpq_hash_string("(hash table)", 3))
            self.fh.seek(off + bt_off)
            bt_raw = _mpq_decrypt(self.fh.read(bt_cnt * 16), _mpq_hash_string("(block table)", 3))
        except OSError:
            self.close()
            return False
        self.hash_table = [struct.unpack_from("<IIII", ht_raw, i * 16) for i in range(ht_cnt)]
        self.block_table = [struct.unpack_from("<IIII", bt_raw, i * 16) for i in range(bt_cnt)]
        return True

    def close(self) -> None:
        if self.fh is not None:
            try:
                self.fh.close()
            except OSError:
                pass
            self.fh = None

    def read_file(self, filename: str) -> Optional[bytes]:
        if not self.fh or not self.hash_table:
            return None
        norm = filename.replace("/", "\\")
        ht_len = len(self.hash_table)
        mask = ht_len - 1
        start = _mpq_hash_string(norm, 0) & mask
        ha = _mpq_hash_string(norm, 1)
        hb = _mpq_hash_string(norm, 2)
        block_idx = None
        for step in range(ht_len):
            a, b, _, bidx = self.hash_table[(start + step) & mask]
            if bidx == 0xFFFFFFFF:
                return None
            if a == ha and b == hb and bidx < len(self.block_table):
                block_idx = bidx
                break
        if block_idx is None:
            return None
        file_pos, comp_size, file_size, flags = self.block_table[block_idx]
        if not (flags & 0x80000000) or file_size == 0:
            return None
        # Skip encrypted files unless fix-key is unneeded; standard ADTs are unencrypted
        if flags & 0x00010000:
            return None
        self.fh.seek(self.header_offset + file_pos)
        raw = self.fh.read(comp_size)
        is_single = bool(flags & 0x01000000)
        is_comp = bool(flags & 0x00000200)
        if not is_comp and not (flags & 0x00000100):
            return raw[:file_size]
        if is_single:
            if is_comp and len(raw) > 1 and raw[0] == 0x02:
                try:
                    return zlib.decompress(raw[1:])
                except zlib.error:
                    return None
            return raw[:file_size]
        num_sectors = (file_size + self.sector_size - 1) // self.sector_size
        if len(raw) < (num_sectors + 1) * 4:
            return None
        offsets = struct.unpack_from(f"<{num_sectors + 1}I", raw, 0)
        out = bytearray()
        for i in range(num_sectors):
            s0, s1 = offsets[i], offsets[i + 1]
            if s1 > len(raw) or s1 < s0:
                return None
            seg = raw[s0:s1]
            expected = min(self.sector_size, file_size - len(out))
            if len(seg) == expected:
                out.extend(seg)
            elif len(seg) > 1 and seg[0] == 0x02:
                try:
                    out.extend(zlib.decompress(seg[1:]))
                except zlib.error:
                    return None
            else:
                return None
        return bytes(out[:file_size])


# ---------------------------------------------------------------------------
# WoW Terrain Binary Parsers: .adt, .map (MaNGOS/Trinity), .mmtile (Detour)
# ---------------------------------------------------------------------------
# Every parser yields terrain samples:
#   Tuple[float, float, float, float, int] = (world_x, world_y, world_z, slope_deg, surface_flag)
#   surface_flag: 0 = ground, 1 = water, 2 = blocked (lava/slime/hole/void)

def _parse_mh2o_chunk(payload: bytes) -> Dict[Tuple[int, int], List[Tuple[int, int, int, int, int, float]]]:
    """Parse ADT MH2O liquid header into per-(ix, iy) chunk liquid rectangles."""
    result: Dict[Tuple[int, int], List[Tuple[int, int, int, int, int, float]]] = {}
    if len(payload) < 256 * 12:
        return result
    for idx in range(256):
        ofs_inst, layer_cnt, _ = struct.unpack_from("<III", payload, idx * 12)
        if layer_cnt == 0 or ofs_inst == 0 or ofs_inst + 24 > len(payload):
            continue
        ix = idx % 16
        iy = idx // 16
        rects: List[Tuple[int, int, int, int, int, float]] = []
        for li in range(min(layer_cnt, 4)):
            ioff = ofs_inst + li * 24
            if ioff + 24 > len(payload):
                break
            ltype, _lvf, min_h, max_h, x_off, y_off, w, h, _ofs_bmp, _ofs_vert = struct.unpack_from("<HHffBBBBII", payload, ioff)
            # Classify classic liquid types: 2/3/6/7/19/20/21 -> magma/slime (blocked=2), else water (1)
            if ltype in (3, 4, 7, 8, 19, 20, 21) or (ltype % 4 in (2, 3) and ltype not in (1, 2, 5, 13, 14)):
                lkind = 2
            else:
                lkind = 1
            h_surf = max_h if abs(max_h) < 1e5 else min_h
            rects.append((x_off, y_off, max(1, w), max(1, h), lkind, h_surf))
        if rects:
            result[(ix, iy)] = rects
    return result


def parse_adt_bytes(
    raw: bytes,
    tile_x: Optional[int] = None,
    tile_y: Optional[int] = None,
    max_slope_deg: float = 50.0,
) -> List[Tuple[float, float, float, float, int]]:
    """Parse a WoW .adt file (monolithic Classic or modern split-ADT) into terrain samples."""
    samples: List[Tuple[float, float, float, float, int]] = []
    n = len(raw)
    if n < 16:
        return samples

    mh2o_map: Dict[Tuple[int, int], List[Tuple[int, int, int, int, int, float]]] = {}
    mcnk_chunks: List[Tuple[int, int]] = []

    pos = 0
    while pos + 8 <= n:
        fourcc = raw[pos : pos + 4][::-1]
        csize = struct.unpack_from("<I", raw, pos + 4)[0]
        cstart = pos + 8
        cend = min(n, cstart + csize)
        if fourcc == b"MH2O":
            mh2o_map = _parse_mh2o_chunk(raw[cstart:cend])
        elif fourcc == b"MCNK":
            mcnk_chunks.append((cstart, cend))
        pos = cend if cend > pos + 8 else pos + 8

    for cstart, cend in mcnk_chunks:
        if cend - cstart < 128:
            continue
        flags, ix, iy = struct.unpack_from("<III", raw, cstart)
        if ix > 15 or iy > 15:
            continue
        holes_low = struct.unpack_from("<H", raw, cstart + 0x3C)[0]
        holes_high = struct.unpack_from("<Q", raw, cstart + 0x14)[0] if (flags & 0x10000) else 0
        pos_x, pos_y, pos_z = struct.unpack_from("<fff", raw, cstart + 0x68)

        # Anchor world coordinates from tile_x/tile_y when available for 100% alignment
        if tile_x is not None and tile_y is not None:
            chunk_wx = (32.0 - tile_y) * WOW_TILE_SIZE - iy * WOW_CHUNK_SIZE
            chunk_wy = (32.0 - tile_x) * WOW_TILE_SIZE - ix * WOW_CHUNK_SIZE
        else:
            chunk_wx = pos_x
            chunk_wy = pos_y
        base_z = pos_z if math.isfinite(pos_z) and abs(pos_z) < 20000.0 else 0.0

        # Scan subchunks inside MCNK for MCVT (145 floats) and legacy MCLQ
        mcvt: Optional[Tuple[float, ...]] = None
        mclq_tiles: Optional[bytes] = None
        mclq_max_h: float = -1e9
        mclq_kind: int = 0

        spos = cstart + 128
        while spos + 8 <= cend:
            sfcc = raw[spos : spos + 4][::-1]
            ssize = struct.unpack_from("<I", raw, spos + 4)[0]
            sdata = spos + 8
            snext = min(cend, sdata + ssize)
            if sfcc == b"MCVT" and (snext - sdata) >= 145 * 4:
                mcvt = struct.unpack_from("<145f", raw, sdata)
            elif sfcc == b"MCLQ" and (snext - sdata) >= 8 + 81 * 8 + 64:
                _lmin, lmax = struct.unpack_from("<ff", raw, sdata)
                mclq_max_h = lmax
                mclq_tiles = raw[sdata + 8 + 81 * 8 : sdata + 8 + 81 * 8 + 64]
                if flags & (0x10 | 0x20):
                    mclq_kind = 2  # magma / slime
                else:
                    mclq_kind = 1  # river / ocean
            spos = snext if snext > spos + 8 else spos + 8

        if mcvt is None:
            continue

        mh2o_rects = mh2o_map.get((ix, iy))
        # Aggregate each 2x2 block of MCVT quads (4x4 = 16 samples per MCNK, ~8.33 yds spacing)
        inv_unit = 1.0 / WOW_UNIT_SIZE
        inv_half_unit = 2.0 / WOW_UNIT_SIZE
        for br in range(0, 8, 2):
            for bc in range(0, 8, 2):
                max_grad = 0.0
                z_sum = 0.0
                surf_flag = 0
                has_hole = False
                for dr in range(2):
                    r = br + dr
                    row0 = r * 17
                    row1 = (r + 1) * 17
                    in_row = row0 + 9
                    for dc in range(2):
                        c = bc + dc
                        # Check terrain hole bitmask
                        if flags & 0x10000:
                            if (holes_high >> (r * 8 + c)) & 1:
                                has_hole = True
                        elif holes_low:
                            if (holes_low >> ((r // 2) * 4 + (c // 2))) & 1:
                                has_hole = True

                        h00 = mcvt[row0 + c]
                        h01 = mcvt[row0 + c + 1]
                        h10 = mcvt[row1 + c]
                        h11 = mcvt[row1 + c + 1]
                        hc = mcvt[in_row + c]
                        quad_z = base_z + hc
                        z_sum += quad_z

                        # Exact steepest triangle slope across the 4 triangles of this 4.17yd quad
                        for ha, hb in ((h00, h01), (h01, h11), (h11, h10), (h10, h00)):
                            g_edge = abs(hb - ha) * inv_unit
                            g_mid = abs(hc - 0.5 * (ha + hb)) * inv_half_unit
                            grad = math.hypot(g_edge, g_mid)
                            if grad > max_grad:
                                max_grad = grad

                        # Liquid check (MH2O first, fallback legacy MCLQ)
                        if mh2o_rects:
                            for rx, ry, rw, rh, lkind, lh in mh2o_rects:
                                if rx <= c < rx + rw and ry <= r < ry + rh:
                                    if lkind == 2 and (lh - quad_z) > -0.5:
                                        surf_flag = 2
                                    elif lkind == 1 and (lh - quad_z) > 1.35 and surf_flag < 2:
                                        surf_flag = 1
                        elif mclq_tiles is not None:
                            tbyte = mclq_tiles[r * 8 + c]
                            if (tbyte & 0x0F) != 0x0F:
                                if mclq_kind == 2 and (mclq_max_h - quad_z) > -0.5:
                                    surf_flag = 2
                                elif mclq_kind == 1 and (mclq_max_h - quad_z) > 1.35 and surf_flag < 2:
                                    surf_flag = 1

                slope_deg = math.degrees(math.atan(max_grad))
                if has_hole or slope_deg > max_slope_deg:
                    surf_flag = 2
                wx = chunk_wx - (br + 1.0) * WOW_UNIT_SIZE
                wy = chunk_wy - (bc + 1.0) * WOW_UNIT_SIZE
                wz = z_sum * 0.25
                samples.append((wx, wy, wz, slope_deg, surf_flag))

    return samples


def parse_mangos_map_bytes(
    raw: bytes,
    tile_x: int,
    tile_y: int,
    max_slope_deg: float = 50.0,
) -> List[Tuple[float, float, float, float, int]]:
    """Parse a MaNGOS / TrinityCore / CMaNGOS extracted .map terrain file."""
    samples: List[Tuple[float, float, float, float, int]] = []
    if len(raw) < 44 or raw[:4] != b"MAPS":
        return samples
    # Standard header: mapMagic(4), versionMagic(4), buildMagic(4), areaOff(4), areaSz(4),
    # heightOff(4), heightSz(4), liqOff(4), liqSz(4), holesOff(4), holesSz(4)
    _, _, _, _, _, h_off, h_sz, l_off, l_sz = struct.unpack_from("<4sIIiiiiii", raw, 0)
    if h_off <= 0 or h_off + 16 > len(raw):
        return samples
    hm_magic, h_flags, grid_h, grid_max_h = struct.unpack_from("<4sIff", raw, h_off)
    if hm_magic != b"MHGT":
        return samples

    # Build 129x129 height grid
    v9: Optional[List[float]] = None
    data_pos = h_off + 16
    if h_flags & 0x0001:  # MAP_HEIGHT_NO_HEIGHT -> flat grid_h
        v9 = [grid_h] * (129 * 129)
    elif h_flags & 0x0002:  # uint16 compressed
        if data_pos + 129 * 129 * 2 <= len(raw):
            vals = struct.unpack_from(f"<{129 * 129}H", raw, data_pos)
            scale = (grid_max_h - grid_h) / 65535.0
            v9 = [grid_h + v * scale for v in vals]
    elif h_flags & 0x0004:  # uint8 compressed
        if data_pos + 129 * 129 <= len(raw):
            vals = raw[data_pos : data_pos + 129 * 129]
            scale = (grid_max_h - grid_h) / 255.0
            v9 = [grid_h + v * scale for v in vals]
    else:  # raw float32
        if data_pos + 129 * 129 * 4 <= len(raw):
            v9 = list(struct.unpack_from(f"<{129 * 129}f", raw, data_pos))
    if not v9:
        return samples

    # Optional liquid map (MLIQ)
    liq_flags_grid: Optional[bytes] = None
    liq_h_grid: Optional[Tuple[float, ...]] = None
    liq_off_x = liq_off_y = liq_w = liq_h = 0
    liq_base_h = -1e9
    if l_off > 0 and l_off + 20 <= len(raw) and raw[l_off : l_off + 4] == b"MLIQ":
        lflags, _ltype, lox, loy, lw, lh, lb = struct.unpack_from("<HHBBBBf", raw, l_off + 4)
        liq_off_x, liq_off_y, liq_w, liq_h, liq_base_h = lox, loy, lw, lh, lb
        lpos = l_off + 16
        if not (lflags & 0x01) and lpos + 16 * 16 <= len(raw):
            liq_flags_grid = raw[lpos : lpos + 256]
            lpos += 256
        if not (lflags & 0x02) and lw > 0 and lh > 0 and lpos + lw * lh * 4 <= len(raw):
            liq_h_grid = struct.unpack_from(f"<{lw * lh}f", raw, lpos)

    tile_wx0 = (32.0 - tile_y) * WOW_TILE_SIZE
    tile_wy0 = (32.0 - tile_x) * WOW_TILE_SIZE
    inv_u = 1.0 / WOW_UNIT_SIZE

    for r in range(0, 128, 2):
        for c in range(0, 128, 2):
            h00 = v9[r * 129 + c]
            h01 = v9[r * 129 + c + 2]
            h10 = v9[(r + 2) * 129 + c]
            h11 = v9[(r + 2) * 129 + c + 2]
            z = 0.25 * (h00 + h01 + h10 + h11)
            gx = abs((h10 + h11) - (h00 + h01)) * 0.25 * inv_u
            gy = abs((h01 + h11) - (h00 + h10)) * 0.25 * inv_u
            slope_deg = math.degrees(math.atan(math.hypot(gx, gy)))
            surf = 2 if slope_deg > max_slope_deg else 0
            if surf < 2 and liq_flags_grid is not None:
                lf = liq_flags_grid[(r // 8) * 16 + (c // 8)]
                if lf & (0x04 | 0x08):  # magma / slime
                    surf = 2
                elif (lf & (0x01 | 0x02)) and liq_h_grid is not None:
                    lr, lc = r - liq_off_y, c - liq_off_x
                    if 0 <= lr < liq_h and 0 <= lc < liq_w:
                        lhv = liq_h_grid[lr * liq_w + lc]
                        if (lhv - z) > 1.35:
                            surf = 1
                elif (lf & (0x01 | 0x02)) and (liq_base_h - z) > 1.35:
                    surf = 1
            wx = tile_wx0 - (r + 1.0) * WOW_UNIT_SIZE
            wy = tile_wy0 - (c + 1.0) * WOW_UNIT_SIZE
            samples.append((wx, wy, z, slope_deg, surf))
    return samples


def parse_mmtile_polygons(raw: bytes) -> List[Tuple[int, float, List[Tuple[float, float, float]]]]:
    """Parse a Recast/Detour .mmtile file directly into native 3D convex polygons.

    Returns list of (surface_id, avg_z, [(world_x, world_y, world_z), ...]) preserving Recast's
    original 3D convex geometry for multi-story buildings, bridges, tunnels, and caves!
    """
    polys: List[Tuple[int, float, List[Tuple[float, float, float]]]] = []
    if len(raw) < 120 or raw[:4] not in (b"PAMM", b"MMAP"):
        return polys
    dpos = 20
    magic = struct.unpack_from("<I", raw, dpos)[0]
    if magic != 0x444E4156:  # 'DNAV'
        return polys
    poly_cnt, vert_cnt = struct.unpack_from("<II", raw, dpos + 24)
    if vert_cnt <= 0 or poly_cnt <= 0 or vert_cnt > 500_000 or poly_cnt > 500_000:
        return polys
    verts_off = dpos + 100
    polys_off = verts_off + vert_cnt * 12
    if polys_off + poly_cnt * 32 > len(raw):
        return polys

    verts = [struct.unpack_from("<fff", raw, verts_off + i * 12) for i in range(vert_cnt)]
    for pi in range(poly_cnt):
        poff = polys_off + pi * 32
        v_indices = struct.unpack_from("<6H", raw, poff + 4)
        pflags, vcnt, area_type = struct.unpack_from("<HBB", raw, poff + 28)
        if vcnt < 3 or vcnt > 6:
            continue
        area = area_type & 0x3F
        if area == 0:
            continue
        is_water = bool((pflags & 0x02) or area in (9, 10))
        is_indoor = bool((pflags & 0x04) or area in (11, 12, 13))
        if is_water:
            surf = NAV_SURF_WATER
        elif is_indoor:
            surf = NAV_SURF_INDOOR
        else:
            surf = NAV_SURF_GROUND
        pts: List[Tuple[float, float, float]] = []
        z_sum = 0.0
        valid = True
        for k in range(vcnt):
            vi = v_indices[k]
            if vi >= vert_cnt:
                valid = False
                break
            rx, ry, rz = verts[vi]
            # Recast -> WoW world coords: (wow_x, wow_y, wow_z) = (rc_z, rc_x, rc_y)
            pts.append((rz, rx, ry))
            z_sum += ry
        if valid and len(pts) >= 3:
            polys.append((surf, z_sum / vcnt, pts))
    return polys


# ---------------------------------------------------------------------------
# Convex Polygon NavMesh Compiler (Maximal Convex Decomposition + Portals)
# ---------------------------------------------------------------------------

def _tri_area2(ax: float, ay: float, bx: float, by: float, cx: float, cy: float) -> float:
    return (bx - ax) * (cy - ay) - (cx - ax) * (by - ay)


def _find_largest_rect(
    surf_grid: List[int],
    covered: List[bool],
    gw: int,
    gh: int,
    target_surf: int,
    y_min: int,
    y_max: int,
) -> Optional[Tuple[int, int, int, int, int]]:
    """Find largest uncovered axis-aligned rectangle of uniform surface via O(W*H) histogram scan.

    Returns (area, x0, y0, x1, y1) with exclusive upper bounds (x1, y1), or None.
    """
    heights = [0] * (gw + 1)
    best_area = 0
    best_rect: Optional[Tuple[int, int, int, int]] = None

    for y in range(y_min, y_max + 1):
        row_off = y * gw
        for x in range(gw):
            idx = row_off + x
            if surf_grid[idx] == target_surf and not covered[idx]:
                heights[x] += 1
            else:
                heights[x] = 0
        heights[gw] = 0

        stack: List[int] = []
        for x in range(gw + 1):
            cur_h = heights[x]
            while stack and heights[stack[-1]] > cur_h:
                h = heights[stack.pop()]
                left = (stack[-1] + 1) if stack else 0
                w = x - left
                area = w * h
                if area > best_area:
                    best_area = area
                    best_rect = (left, y - h + 1, x, y + 1)
            stack.append(x)

    if best_rect is None or best_area <= 0:
        return None
    return (best_area, best_rect[0], best_rect[1], best_rect[2], best_rect[3])


def _compile_convex_polygons_from_rects(
    rects: List[Tuple[int, int, int, int, int, float]],
    gw: int,
    gh: int,
    bounds: Tuple[int, float, float, float, float],
    surf_grid: Optional[List[int]] = None,
) -> Dict[str, Any]:
    """Convert disjoint convex rectangles into indexed vertex pool `v`, convex polygons `p`, and portals `a`.

    Portal tuple format:
      [pa, pb, va, vb]                 -> bidirectional walkable portal (dir = 0)
      [pa, pb, va, vb, 1, drop_yds]    -> ONE-WAY survivable cliff drop-off (pa -> pb ONLY; cannot climb back up!)
      [pa, pb, va, vb, 2, drop_yds]    -> ONE-WAY lethal deathskip cliff (pa -> pb ONLY; OFF by default in nav!)
    """
    map_id, loc_left, loc_right, loc_top, loc_bottom = bounds
    span_y = loc_left - loc_right
    span_x = loc_top - loc_bottom

    vert_map: Dict[Tuple[int, int], int] = {}
    flat_verts: List[float] = []

    def get_vert_idx(gx: int, gy: int) -> int:
        key = (gx, gy)
        existing = vert_map.get(key)
        if existing is not None:
            return existing
        vid = len(flat_verts) // 2 + 1  # 1-based Lua index
        mx = round((gx / gw) * 100.0, 2)
        my = round((gy / gh) * 100.0, 2)
        flat_verts.append(mx)
        flat_verts.append(my)
        vert_map[key] = vid
        return vid

    lua_polys: List[List[Any]] = []
    # Spatial edge buckets for O(P) exact portal adjacency + cliff drop-off detection
    left_edge_buckets: Dict[int, List[int]] = {}
    top_edge_buckets: Dict[int, List[int]] = {}

    for pid0, (surf, x0, y0, x1, y1, avg_z) in enumerate(rects):
        # Strictly convex CCW polygon in Y-down map% coordinates: (x0,y0)->(x1,y0)->(x1,y1)->(x0,y1)
        v1 = get_vert_idx(x0, y0)
        v2 = get_vert_idx(x1, y0)
        v3 = get_vert_idx(x1, y1)
        v4 = get_vert_idx(x0, y1)
        cx = round(((x0 + x1) * 0.5 / gw) * 100.0, 2)
        cy = round(((y0 + y1) * 0.5 / gh) * 100.0, 2)
        lua_polys.append([surf, cx, cy, int(round(avg_z)), v1, v2, v3, v4])
        left_edge_buckets.setdefault(x0, []).append(pid0)
        top_edge_buckets.setdefault(y0, []).append(pid0)

    portals: List[List[Any]] = []
    seen_pairs: Set[Tuple[int, int]] = set()
    seen_directed: Set[Tuple[int, int]] = set()

    def _emit_portal(pid_a: int, pid_b: int, va: int, vb: int, is_cliff_gap: bool = False) -> None:
        surf_a, _, _, _, _, za = rects[pid_a]
        surf_b, _, _, _, _, zb = rects[pid_b]
        dz = za - zb
        pa, pb = pid_a + 1, pid_b + 1
        if not is_cliff_gap and abs(dz) <= 6.5:
            pair = (pa, pb) if pa < pb else (pb, pa)
            if pair not in seen_pairs:
                seen_pairs.add(pair)
                portals.append([pa, pb, va, vb])
            return
        # Significant vertical drop (>6.5 yds) -> strictly ONE-WAY drop-off from higher to lower!
        drop_yds = abs(dz)
        if drop_yds < 5.5 or drop_yds > 260.0:
            return
        if dz > 0:
            hi_p, lo_p, lo_surf = pa, pb, surf_b
        else:
            hi_p, lo_p, lo_surf = pb, pa, surf_a
        # Never allow jumping directly through a ceiling into/out of an indoor cave layer
        if surf_a == NAV_SURF_INDOOR and surf_b == NAV_SURF_INDOOR and drop_yds > 18.0:
            return
        dir_key = (hi_p, lo_p)
        if dir_key in seen_directed or (min(hi_p, lo_p), max(hi_p, lo_p)) in seen_pairs:
            return
        # dir=1: survivable drop-off (or water landing = 0 fall dmg); dir=2: lethal deathskip cliff (>55 yds onto land)
        p_dir = 1 if (lo_surf == NAV_SURF_WATER or drop_yds <= 55.0) else 2
        seen_directed.add(dir_key)
        portals.append([hi_p, lo_p, va, vb, p_dir, round(drop_yds, 1)])

    for pid_a, (_, ax0, ay0, ax1, ay1, _) in enumerate(rects):
        # 1) Directly touching neighbors (gap = 0)
        for pid_b in left_edge_buckets.get(ax1, ()):
            _, _, by0, _, by1, _ = rects[pid_b]
            ov0 = ay0 if ay0 > by0 else by0
            ov1 = ay1 if ay1 < by1 else by1
            if ov1 > ov0:
                _emit_portal(pid_a, pid_b, get_vert_idx(ax1, ov0), get_vert_idx(ax1, ov1), is_cliff_gap=False)

        for pid_b in top_edge_buckets.get(ay1, ()):
            _, bx0, _, bx1, _, _ = rects[pid_b]
            ov0 = ax0 if ax0 > bx0 else bx0
            ov1 = ax1 if ax1 < bx1 else bx1
            if ov1 > ov0:
                _emit_portal(pid_a, pid_b, get_vert_idx(ov0, ay1), get_vert_idx(ov1, ay1), is_cliff_gap=False)

        # 2) Sheer cliff seams separated by 1..2 blocked cliff cells (jump down OK, NEVER walk up!)
        if surf_grid is not None:
            for gap in (1, 2):
                # Eastward cliff seam (ax1 + gap == bx0)
                bx_target = ax1 + gap
                if bx_target < gw:
                    for pid_b in left_edge_buckets.get(bx_target, ()):
                        _, _, by0, _, by1, _ = rects[pid_b]
                        ov0 = ay0 if ay0 > by0 else by0
                        ov1 = ay1 if ay1 < by1 else by1
                        if ov1 <= ov0:
                            continue
                        ym = (ov0 + ov1) // 2
                        # Verify intermediate cells are blocked cliff cells
                        if all(surf_grid[ym * gw + (ax1 + g)] == NAV_SURF_BLOCK for g in range(gap)):
                            mid_x = ax1 + (gap // 2)
                            _emit_portal(pid_a, pid_b, get_vert_idx(mid_x, ov0), get_vert_idx(mid_x, ov1), is_cliff_gap=True)
                # Southward cliff seam (ay1 + gap == by0)
                by_target = ay1 + gap
                if by_target < gh:
                    for pid_b in top_edge_buckets.get(by_target, ()):
                        _, bx0, _, bx1, _, _ = rects[pid_b]
                        ov0 = ax0 if ax0 > bx0 else bx0
                        ov1 = ax1 if ax1 < bx1 else bx1
                        if ov1 <= ov0:
                            continue
                        xm = (ov0 + ov1) // 2
                        if all(surf_grid[(ay1 + g) * gw + xm] == NAV_SURF_BLOCK for g in range(gap)):
                            mid_y = ay1 + (gap // 2)
                            _emit_portal(pid_a, pid_b, get_vert_idx(ov0, mid_y), get_vert_idx(ov1, mid_y), is_cliff_gap=True)

    return {
        "b": [map_id, round(loc_left, 1), round(loc_right, 1), round(loc_top, 1), round(loc_bottom, 1), int(round(span_y)), int(round(span_x))],
        "v": flat_verts,
        "p": lua_polys,
        "a": portals,
    }


def build_zone_navmesh_from_mmtile_polys(
    zone_name: str,
    bounds: Tuple[int, float, float, float, float],
    raw_polys: Sequence[Tuple[int, float, Sequence[Tuple[float, ...]]]],
    max_polys: int = 550,
) -> Optional[Dict[str, Any]]:
    """Build a 3D-layered Lua Convex Polygon NavMesh directly from native Recast/Detour .mmtile polygons.

    Preserves overlapping multi-story building floors, stairs, bridges, and caves by quantizing
    vertices in 3D (x, y, z) so separate stories NEVER merge through ceilings/floors, and
    auto-flags covered polygons (caves / lower building stories) as NAV_SURF_INDOOR (no mounting!).
    """
    map_id, loc_left, loc_right, loc_top, loc_bottom = bounds
    span_y = loc_left - loc_right
    span_x = loc_top - loc_bottom
    if span_y <= 1.0 or span_x <= 1.0 or not raw_polys:
        return None

    vert_map: Dict[Tuple[int, int, int], int] = {}
    flat_verts: List[float] = []

    def get_vert_idx_3d(mx: float, my: float, wz: float) -> int:
        # Snap to 0.02% (~0.6 yd) in XY and 1.5 yd in Z so shared Recast stair/ramp edges connect
        # while separate building stories or cave/surface layers remain strictly disjoint!
        qx = int(round(mx * 50.0))
        qy = int(round(my * 50.0))
        qz = int(round(wz / 1.5))
        key = (qx, qy, qz)
        existing = vert_map.get(key)
        if existing is not None:
            return existing
        vid = len(flat_verts) // 2 + 1
        flat_verts.append(round(qx / 50.0, 2))
        flat_verts.append(round(qy / 50.0, 2))
        vert_map[key] = vid
        return vid

    lua_polys: List[List[Any]] = []
    poly_bboxes: List[Tuple[float, float, float, float, float]] = []
    edge_owners: Dict[Tuple[int, int], List[int]] = {}

    for surf, avg_z, wpts in raw_polys:
        mpts: List[Tuple[float, float, float]] = []
        in_bounds = False
        for pt in wpts:
            wx, wy = pt[0], pt[1]
            wz = pt[2] if len(pt) >= 3 else avg_z
            mx = (loc_left - wy) / span_y * 100.0
            my = (loc_top - wx) / span_x * 100.0
            if 0.0 <= mx <= 100.0 and 0.0 <= my <= 100.0:
                in_bounds = True
            mpts.append((max(0.0, min(100.0, mx)), max(0.0, min(100.0, my)), wz))
        if not in_bounds or len(mpts) < 3:
            continue

        # Ensure positive winding (CCW in Y-down map% space)
        area2 = 0.0
        for i in range(len(mpts)):
            x1, y1, _ = mpts[i]
            x2, y2, _ = mpts[(i + 1) % len(mpts)]
            area2 += (x1 * y2 - x2 * y1)
        if abs(area2) < 1e-4:
            continue
        if area2 < 0:
            mpts.reverse()

        vids: List[int] = []
        for mx, my, wz in mpts:
            vid = get_vert_idx_3d(mx, my, wz)
            if not vids or vids[-1] != vid:
                vids.append(vid)
        if len(vids) >= 2 and vids[0] == vids[-1]:
            vids.pop()
        if len(vids) < 3:
            continue

        xs = [flat_verts[(vi - 1) * 2] for vi in vids]
        ys = [flat_verts[(vi - 1) * 2 + 1] for vi in vids]
        cx = round(sum(xs) / len(vids), 2)
        cy = round(sum(ys) / len(vids), 2)
        pid = len(lua_polys) + 1
        lua_polys.append([surf, cx, cy, int(round(avg_z))] + vids)
        poly_bboxes.append((min(xs), max(xs), min(ys), max(ys), avg_z))
        for i in range(len(vids)):
            va, vb = vids[i], vids[(i + 1) % len(vids)]
            ek = (va, vb) if va < vb else (vb, va)
            edge_owners.setdefault(ek, []).append(pid)
        if len(lua_polys) >= max_polys:
            break

    if not lua_polys:
        return None

    # Auto-detect covered caves & lower stories of multi-story buildings -> NAV_SURF_INDOOR (no mount!)
    for i, poly_i in enumerate(lua_polys):
        if poly_i[0] != NAV_SURF_GROUND:
            continue
        cx, cy, zi = poly_i[1], poly_i[2], poly_bboxes[i][4]
        for j, (bx0, bx1, by0, by1, zj) in enumerate(poly_bboxes):
            if i == j or (zj - zi) < 2.4:
                continue
            if bx0 <= cx <= bx1 and by0 <= cy <= by1:
                poly_i[0] = NAV_SURF_INDOOR
                break

    portals: List[List[Any]] = []
    seen_pairs: Set[Tuple[int, int]] = set()
    seen_dir: Set[Tuple[int, int]] = set()
    for (va, vb), owners in edge_owners.items():
        if len(owners) >= 2:
            for i in range(len(owners)):
                for j in range(i + 1, len(owners)):
                    pa, pb = owners[i], owners[j]
                    za = poly_bboxes[pa - 1][4]
                    zb = poly_bboxes[pb - 1][4]
                    dz = za - zb
                    if abs(dz) <= 6.0:
                        pair = (pa, pb) if pa < pb else (pb, pa)
                        if pair not in seen_pairs:
                            seen_pairs.add(pair)
                            portals.append([pa, pb, va, vb])
                    else:
                        # One-way outdoor cliff drop-off (never indoor ceiling jump!)
                        sa, sb = lua_polys[pa - 1][0], lua_polys[pb - 1][0]
                        if sa == NAV_SURF_INDOOR and sb == NAV_SURF_INDOOR:
                            continue
                        drop_yds = abs(dz)
                        if drop_yds > 260.0:
                            continue
                        hi_p, lo_p, lo_surf = (pa, pb, sb) if dz > 0 else (pb, pa, sa)
                        if (hi_p, lo_p) not in seen_dir:
                            seen_dir.add((hi_p, lo_p))
                            p_dir = 1 if (lo_surf == NAV_SURF_WATER or drop_yds <= 55.0) else 2
                            portals.append([hi_p, lo_p, va, vb, p_dir, round(drop_yds, 1)])

    return {
        "b": [map_id, round(loc_left, 1), round(loc_right, 1), round(loc_top, 1), round(loc_bottom, 1), int(round(span_y)), int(round(span_x))],
        "v": flat_verts,
        "p": lua_polys,
        "a": portals,
    }


def build_zone_navmesh(
    zone_name: str,
    bounds: Tuple[int, float, float, float, float],
    samples: Sequence[Tuple[float, float, float, float, int]],
    grid_size: int = 96,
    max_slope_deg: float = 50.0,
    max_polys: int = 320,
) -> Optional[Dict[str, Any]]:
    """Compile world terrain samples into a Convex Polygon NavMesh (v, p, a, b) with portal adjacency."""
    map_id, loc_left, loc_right, loc_top, loc_bottom = bounds
    span_y = loc_left - loc_right
    span_x = loc_top - loc_bottom
    if span_y <= 1.0 or span_x <= 1.0 or not samples:
        return None

    gw = max(32, min(160, int(grid_size)))
    gh = gw
    total_cells = gw * gh

    cnt_total = [0] * total_cells
    cnt_block = [0] * total_cells
    cnt_water = [0] * total_cells
    cnt_steep = [0] * total_cells
    z_accum = [0.0] * total_cells
    inv_span_y = gw / span_y
    inv_span_x = gh / span_x

    hits = 0
    for wx, wy, wz, slope_deg, surf_flag in samples:
        if wx > loc_top or wx < loc_bottom or wy > loc_left or wy < loc_right:
            continue
        gx = int((loc_left - wy) * inv_span_y)
        gy = int((loc_top - wx) * inv_span_x)
        if gx < 0 or gx >= gw or gy < 0 or gy >= gh:
            continue
        idx = gy * gw + gx
        cnt_total[idx] += 1
        z_accum[idx] += wz
        if surf_flag == 2 or slope_deg > max_slope_deg:
            cnt_block[idx] += 1
        elif surf_flag == 1:
            cnt_water[idx] += 1
        elif slope_deg > 35.0:
            cnt_steep[idx] += 1
        hits += 1

    if hits < 8:
        return None

    surf_grid: List[int] = [NAV_SURF_BLOCK] * total_cells
    z_grid: List[float] = [0.0] * total_cells
    walkable_count = 0

    for i in range(total_cells):
        tot = cnt_total[i]
        if tot == 0:
            continue
        z_grid[i] = z_accum[i] / tot
        if cnt_block[i] * 100 >= tot * 45:
            surf_grid[i] = NAV_SURF_BLOCK
        elif cnt_water[i] * 2 >= tot:
            surf_grid[i] = NAV_SURF_WATER
            walkable_count += 1
        elif cnt_steep[i] * 2 >= tot:
            surf_grid[i] = NAV_SURF_STEEP
            walkable_count += 1
        else:
            surf_grid[i] = NAV_SURF_GROUND
            walkable_count += 1

    if walkable_count < 4:
        return None

    # Gentle isolated 1-cell speckle cleanup (preserves all real 2+ cell cliffs & mountain ridges)
    cleaned = list(surf_grid)
    for y in range(1, gh - 1):
        row = y * gw
        for x in range(1, gw - 1):
            idx = row + x
            if surf_grid[idx] == NAV_SURF_BLOCK and cnt_total[idx] > 0:
                if (
                    surf_grid[idx - 1] != NAV_SURF_BLOCK
                    and surf_grid[idx + 1] != NAV_SURF_BLOCK
                    and surf_grid[idx - gw] != NAV_SURF_BLOCK
                    and surf_grid[idx + gw] != NAV_SURF_BLOCK
                ):
                    cleaned[idx] = NAV_SURF_STEEP
    surf_grid = cleaned

    # Decompose each walkable surface type into maximal disjoint convex polygons (largest first)
    covered = [False] * total_cells
    rects: List[Tuple[int, int, int, int, int, float]] = []
    poly_cap = max(32, int(max_polys))

    for surf in (NAV_SURF_GROUND, NAV_SURF_WATER, NAV_SURF_STEEP):
        y_rows = [y for y in range(gh) if any(surf_grid[y * gw + x] == surf for x in range(gw))]
        if not y_rows:
            continue
        y_lo, y_hi = y_rows[0], y_rows[-1]
        while len(rects) < poly_cap:
            found = _find_largest_rect(surf_grid, covered, gw, gh, surf, y_lo, y_hi)
            if found is None:
                break
            area, x0, y0, x1, y1 = found
            z_sum = 0.0
            for yy in range(y0, y1):
                ro = yy * gw
                for xx in range(x0, x1):
                    covered[ro + xx] = True
                    z_sum += z_grid[ro + xx]
            rects.append((surf, x0, y0, x1, y1, z_sum / area))

    if not rects:
        return None

    return _compile_convex_polygons_from_rects(rects, gw, gh, bounds, surf_grid=surf_grid)


def solve_convex_poly_path_py(
    nav: Dict[str, Any],
    sx: float,
    sy: float,
    dx: float,
    dy: float,
    land_speed: float = 7.0,
    water_speed: float = 4.72,
    indoor_speed: float = 7.0,
    start_z: Optional[float] = None,
    dest_z: Optional[float] = None,
    start_indoor: Optional[bool] = None,
    dest_indoor: Optional[bool] = None,
    hp_pct: float = 100.0,
    safe_fall: bool = False,
    allow_deathskip: bool = False,
    deathskip_min_save_sec: float = 900.0,
) -> Optional[Tuple[List[Tuple[float, float, int]], float]]:
    """Reference 3D-Layer, HP-Aware Cliff Drop-Off & Deathskip Polygon A* + SSFA Funnel solver."""
    v = nav["v"]
    polys = nav["p"]
    portals = nav["a"]
    w_yds, h_yds = float(nav["b"][5]), float(nav["b"][6])

    def dist_yds(ax: float, ay: float, bx: float, by: float) -> float:
        return math.hypot(((bx - ax) / 100.0) * w_yds, ((by - ay) / 100.0) * h_yds)

    def speed_for(surf: int) -> float:
        if surf == NAV_SURF_WATER:
            return max(0.5, water_speed)
        if surf == NAV_SURF_INDOOR:
            return max(0.5, indoor_speed)
        if surf == NAV_SURF_STEEP:
            return max(0.5, land_speed * 0.80)
        return max(0.5, land_speed)

    def point_in_poly(poly: List[Any], px: float, py: float) -> bool:
        vids = poly[4:]
        n = len(vids)
        for i in range(n):
            va, vb = vids[i], vids[(i + 1) % n]
            ax, ay = v[(va - 1) * 2], v[(va - 1) * 2 + 1]
            bx, by = v[(vb - 1) * 2], v[(vb - 1) * 2 + 1]
            if _tri_area2(ax, ay, bx, by, px, py) < -1e-4:
                return False
        return True

    def find_poly(px: float, py: float, pz: Optional[float] = None, prefer_indoor: Optional[bool] = None) -> Optional[int]:
        matches: List[int] = []
        for idx, poly in enumerate(polys, start=1):
            if point_in_poly(poly, px, py):
                matches.append(idx)
        if matches:
            if len(matches) == 1:
                return matches[0]
            def _rank_match(pid: int) -> Tuple[int, float]:
                p = polys[pid - 1]
                indoor_pen = 0
                if prefer_indoor is not None:
                    is_in = (p[0] == NAV_SURF_INDOOR)
                    if is_in != prefer_indoor:
                        indoor_pen = 1
                z_diff = abs(float(p[3]) - pz) if pz is not None else 0.0
                return (indoor_pen, z_diff)
            matches.sort(key=_rank_match)
            return matches[0]
        # Nearest centroid fallback (respecting Z layer if given)
        best_i, best_d = None, 1e12
        for idx, poly in enumerate(polys, start=1):
            d = (poly[1] - px) ** 2 + (poly[2] - py) ** 2
            if pz is not None:
                d += ((float(poly[3]) - pz) * 0.5) ** 2
            if d < best_d:
                best_d, best_i = d, idx
        return best_i

    sp = find_poly(sx, sy, start_z, start_indoor)
    gp = find_poly(dx, dy, dest_z, dest_indoor)
    if sp is None or gp is None:
        return None

    # Same convex polygon on the same floor/layer -> direct guaranteed straight line!
    if sp == gp:
        surf = polys[sp - 1][0]
        eta = dist_yds(sx, sy, dx, dy) / speed_for(surf)
        return [(sx, sy, surf), (dx, dy, surf)], eta

    # Build directed adjacency list: (to_poly, va, vb, p_dir, drop_yds)
    adj: Dict[int, List[Tuple[int, int, int, int, float]]] = {}
    for pt in portals:
        pa, pb, va, vb = int(pt[0]), int(pt[1]), int(pt[2]), int(pt[3])
        p_dir = int(pt[4]) if len(pt) >= 5 else 0
        drop_yds = float(pt[5]) if len(pt) >= 6 else 0.0
        if p_dir == 0:
            adj.setdefault(pa, []).append((pb, va, vb, 0, 0.0))
            adj.setdefault(pb, []).append((pa, va, vb, 0, 0.0))
        else:
            # Strictly ONE-WAY from pa -> pb (never pb -> pa!)
            adj.setdefault(pa, []).append((pb, va, vb, p_dir, drop_yds))

    max_spd = max(land_speed, water_speed, indoor_speed, 1.0)
    dismount_pen = 1.2 if (land_speed > indoor_speed + 1.5) else 0.0
    safety_margin_pct = 22.0

    def _fall_damage_pct(drop_yds: float, target_surf: int) -> float:
        if target_surf == NAV_SURF_WATER or safe_fall or drop_yds <= 13.0:
            return 0.0
        return max(0.0, (drop_yds - 13.0) * 2.0)

    def _run_astar(permit_deathskip: bool) -> Optional[Tuple[List[int], List[Tuple[int, int, int]], float, bool]]:
        g_score: Dict[int, float] = {sp: 0.0}
        entry_pt: Dict[int, Tuple[float, float]] = {sp: (sx, sy)}
        came_from: Dict[int, Tuple[int, int, int, bool]] = {}
        pq: List[Tuple[float, int]] = [(dist_yds(sx, sy, dx, dy) / max_spd, sp)]
        closed: Set[int] = set()

        while pq:
            _, cur = heapq.heappop(pq)
            if cur == gp:
                break
            if cur in closed:
                continue
            closed.add(cur)
            ex, ey = entry_pt[cur]
            cur_surf = polys[cur - 1][0]
            cur_spd = speed_for(cur_surf)
            g_cur = g_score[cur]

            for nb, va, vb, p_dir, drop_yds in adj.get(cur, ()):
                if nb in closed:
                    continue
                nxt_surf = polys[nb - 1][0]
                used_ds = False
                extra_pen = 0.0
                if p_dir > 0:
                    dmg = _fall_damage_pct(drop_yds, nxt_surf)
                    is_lethal = (p_dir == 2) or (dmg > max(0.0, hp_pct - safety_margin_pct))
                    if is_lethal:
                        if not permit_deathskip:
                            continue
                        used_ds = True
                        extra_pen += 120.0  # Spirit / corpse-run overhead
                    elif dmg > 0.0:
                        # Small recovery / caution penalty proportional to HP lost
                        extra_pen += (dmg / 100.0) * 6.0

                mx = 0.5 * (v[(va - 1) * 2] + v[(vb - 1) * 2])
                my = 0.5 * (v[(va - 1) * 2 + 1] + v[(vb - 1) * 2 + 1])
                step_time = dist_yds(ex, ey, mx, my) / cur_spd + extra_pen
                if cur_surf != NAV_SURF_INDOOR and nxt_surf == NAV_SURF_INDOOR:
                    step_time += dismount_pen
                elif cur_surf == NAV_SURF_INDOOR and nxt_surf != NAV_SURF_INDOOR and dismount_pen > 0.0:
                    step_time += 1.5
                if nb == gp:
                    step_time += dist_yds(mx, my, dx, dy) / speed_for(nxt_surf)
                alt_g = g_cur + step_time
                if alt_g < g_score.get(nb, 1e12):
                    g_score[nb] = alt_g
                    entry_pt[nb] = (mx, my)
                    came_from[nb] = (cur, va, vb, used_ds)
                    h = 0.0 if nb == gp else (dist_yds(mx, my, dx, dy) / max_spd)
                    heapq.heappush(pq, (alt_g + h, nb))

        if gp not in came_from:
            return None

        corridor: List[int] = [gp]
        raw_portals: List[Tuple[int, int, int]] = []
        any_ds = False
        cur = gp
        while cur != sp:
            prev_p, va, vb, uds = came_from[cur]
            if uds:
                any_ds = True
            corridor.append(prev_p)
            raw_portals.append((prev_p, va, vb))
            cur = prev_p
        corridor.reverse()
        raw_portals.reverse()
        return corridor, raw_portals, g_score[gp], any_ds

    normal_res = _run_astar(permit_deathskip=False)
    chosen = normal_res
    if allow_deathskip:
        ds_res = _run_astar(permit_deathskip=True)
        if ds_res and ds_res[3]:
            if normal_res is None or (normal_res[2] - ds_res[2]) >= deathskip_min_save_sec:
                chosen = ds_res
    if chosen is None:
        return None
    corridor, raw_portals, final_eta, _ = chosen

    # Build oriented funnel portals (Left, Right) + human steering margin ("Aufweichen", ~5.5 yds capped at 22%)
    corner_margin_yds = 5.5
    funnel_portals: List[Tuple[Tuple[float, float], Tuple[float, float]]] = [((sx, sy), (sx, sy))]
    for from_p, va, vb in raw_portals:
        cx, cy = polys[from_p - 1][1], polys[from_p - 1][2]
        ax, ay = v[(va - 1) * 2], v[(va - 1) * 2 + 1]
        bx, by = v[(vb - 1) * 2], v[(vb - 1) * 2 + 1]
        if _tri_area2(cx, cy, ax, ay, bx, by) < 0:
            ax, ay, bx, by = bx, by, ax, ay
        edge_len = dist_yds(ax, ay, bx, by)
        if edge_len > 2.0:
            inset = min(0.22, corner_margin_yds / edge_len)
            dax, day = bx - ax, by - ay
            ax, ay = ax + dax * inset, ay + day * inset
            bx, by = bx - dax * inset, by - day * inset
        funnel_portals.append(((ax, ay), (bx, by)))
    funnel_portals.append(((dx, dy), (dx, dy)))

    # Simple Stupid Funnel Algorithm (SSFA)
    waypoints: List[Tuple[float, float, int]] = [(sx, sy, polys[sp - 1][0])]
    apex = funnel_portals[0][0]
    p_left = apex
    p_right = apex
    apex_i = left_i = right_i = 0

    i = 1
    while i < len(funnel_portals):
        n_left, n_right = funnel_portals[i]
        # Update right vertex
        if _tri_area2(apex[0], apex[1], p_right[0], p_right[1], n_right[0], n_right[1]) <= 0.0:
            if apex == p_right or _tri_area2(apex[0], apex[1], p_left[0], p_left[1], n_right[0], n_right[1]) > 0.0:
                p_right = n_right
                right_i = i
            else:
                if p_left != waypoints[-1][:2]:
                    surf_tag = polys[corridor[min(left_i, len(corridor) - 1)] - 1][0]
                    waypoints.append((p_left[0], p_left[1], surf_tag))
                apex = p_left
                apex_i = left_i
                p_left = apex
                p_right = apex
                left_i = apex_i
                right_i = apex_i
                i = apex_i + 1
                continue
        # Update left vertex
        if _tri_area2(apex[0], apex[1], p_left[0], p_left[1], n_left[0], n_left[1]) >= 0.0:
            if apex == p_left or _tri_area2(apex[0], apex[1], p_right[0], p_right[1], n_left[0], n_left[1]) < 0.0:
                p_left = n_left
                left_i = i
            else:
                if p_right != waypoints[-1][:2]:
                    surf_tag = polys[corridor[min(right_i, len(corridor) - 1)] - 1][0]
                    waypoints.append((p_right[0], p_right[1], surf_tag))
                apex = p_right
                apex_i = right_i
                p_left = apex
                p_right = apex
                left_i = apex_i
                right_i = apex_i
                i = apex_i + 1
                continue
        i += 1

    if waypoints[-1][:2] != (dx, dy):
        waypoints.append((dx, dy, polys[gp - 1][0]))

    return waypoints, final_eta


def _resolve_wow_directories(wow_dir: Optional[Path], maps_dir: Optional[Path]) -> Tuple[Optional[Path], Optional[Path], List[Path]]:
    """Resolve user-provided --wow-dir / --maps-dir into (wow_root, casc_data_dir, loose_search_dirs)."""
    loose_dirs: List[Path] = []
    wow_root: Optional[Path] = None
    casc_data: Optional[Path] = None

    if maps_dir and maps_dir.exists():
        loose_dirs.append(maps_dir)

    if wow_dir and wow_dir.exists():
        p = wow_dir.resolve()
        # Support pointing at: WoW root, WoW/_forever_, WoW/Data, or a server dir
        candidates = [p, p.parent]
        for c in candidates:
            if (c / "Data" / "data").is_dir():
                wow_root = c
                casc_data = c / "Data"
                break
            if (c / "data").is_dir() and c.name.lower() == "data":
                wow_root = c.parent
                casc_data = c
                break
        for sub in (
            p,
            p / "World" / "Maps",
            p / "Data" / "World" / "Maps",
            p / "maps",
            p / "mmaps",
            p / "Data" / "maps",
            p / "Data" / "mmaps",
            p.parent / "maps",
            p.parent / "mmaps",
        ):
            if sub.is_dir() and sub not in loose_dirs:
                loose_dirs.append(sub)
        if wow_root is None:
            wow_root = p

    return wow_root, casc_data, loose_dirs


def extract_forever_navmesh(
    wow_dir: Optional[Path],
    maps_dir: Optional[Path],
    cache_dir: Path,
    grid_size: int = 96,
    max_slope_deg: float = 50.0,
    zone_filter: Optional[Sequence[str]] = None,
    listfile_path: Optional[Path] = None,
    forever_db2_dir: Optional[Path] = None,
    opener: Optional[urllib.request.OpenerDirector] = None,
    timeout: float = 15.0,
    reporter: Optional[ProgressReporter] = None,
) -> Tuple[Dict[str, Dict[str, Any]], str]:
    """Extract Classic Azeroth & Kalimdor terrain from Warcraft Forever folder into Convex Polygon NavMesh."""
    rep = reporter or ProgressReporter()
    if maps_dir is not None and not maps_dir.exists():
        rep.warn(f"[NavMesh] WARNUNG: Angegebener --maps-dir Pfad existiert nicht oder ist nicht lesbar: {maps_dir}")
    if wow_dir is not None and not wow_dir.exists():
        rep.warn(f"[NavMesh] WARNUNG: Angegebener --wow-dir Pfad existiert nicht oder ist nicht lesbar: {wow_dir}")
    wow_root, casc_data, loose_dirs = _resolve_wow_directories(wow_dir, maps_dir)
    if not loose_dirs and not casc_data:
        rep.warn(
            "[NavMesh] WARNUNG: Konnte keine gültigen Warcraft-Forever-Kartendateien öffnen "
            f"(wow_dir={wow_dir}, maps_dir={maps_dir}). Bestehendes NavMesh bleibt unverändert."
        )
        return {}, "none"
    read_errors: List[str] = []

    bounds_search: List[Path] = [d for d in loose_dirs]
    if forever_db2_dir:
        bounds_search.insert(0, forever_db2_dir)
    if wow_root:
        bounds_search.append(wow_root)
    zone_bounds = load_zone_bounds_overrides(bounds_search, reporter=rep)

    # Filter target zones if --nav-zones was specified
    if zone_filter:
        wanted_low = {z.strip().lower() for z in zone_filter if z.strip()}
        zone_bounds = {k: v for k, v in zone_bounds.items() if k.lower() in wanted_low}
        if not zone_bounds:
            rep.warn("[NavMesh] --nav-zones matched 0 Classic Azeroth/Kalimdor zones.")
            return {}, "none"

    # Compute exact set of needed (map_id, tx, ty) tiles across selected Classic Azeroth/Kalimdor zones
    needed_tiles: Dict[Tuple[int, int, int], List[str]] = {}
    for zname, zb in zone_bounds.items():
        mid = zb[0]
        for tx, ty in _tiles_overlapping_zone(zb):
            needed_tiles.setdefault((mid, tx, ty), []).append(zname)

    per_zone_samples: Dict[str, List[Tuple[float, float, float, float, int]]] = {z: [] for z in zone_bounds}
    per_zone_mm_polys: Dict[str, List[Tuple[int, float, List[Tuple[float, float]]]]] = {z: [] for z in zone_bounds}
    source_used = "none"
    is_mmtile = False
    tiles_parsed = 0

    def ingest_samples(mid: int, tx: int, ty: int, samples: List[Tuple[float, float, float, float, int]]) -> None:
        nonlocal tiles_parsed
        if not samples:
            return
        tiles_parsed += 1
        for zname in needed_tiles.get((mid, tx, ty), ()):
            _, loc_l, loc_r, loc_t, loc_b = zone_bounds[zname]
            bucket = per_zone_samples[zname]
            for s in samples:
                if loc_b <= s[0] <= loc_t and loc_r <= s[1] <= loc_l:
                    bucket.append(s)

    # 1) Loose .adt terrain files
    adt_re = re.compile(r"^(azeroth|kalimdor)_(\d+)_(\d+)\.adt$", re.IGNORECASE)
    found_adts: Dict[Tuple[int, int, int], Path] = {}
    for d in loose_dirs:
        if not d.is_dir():
            continue
        for root_str, _, filenames in os.walk(d):
            for fn in filenames:
                m = adt_re.match(fn)
                if not m:
                    continue
                mid = MAP_NAME_TO_ID[m.group(1).lower()]
                tx, ty = int(m.group(2)), int(m.group(3))
                if (mid, tx, ty) in needed_tiles and (mid, tx, ty) not in found_adts:
                    found_adts[(mid, tx, ty)] = Path(root_str) / fn

    if found_adts:
        source_used = "loose-adt"
        rep.log(f"[NavMesh] Found {len(found_adts):,} loose Classic Azeroth/Kalimdor .adt tiles. Parsing...")
        for (mid, tx, ty), p in sorted(found_adts.items()):
            try:
                raw = p.read_bytes()
            except OSError as exc:
                read_errors.append(f"ADT {p.name}: {exc}")
                continue
            ingest_samples(mid, tx, ty, parse_adt_bytes(raw, tile_x=tx, tile_y=ty, max_slope_deg=max_slope_deg))

    # 2) Pre-extracted Recast/Detour .mmtile files (000XXYY.mmtile / 001XXYY.mmtile -> native convex polygons!)
    if tiles_parsed == 0:
        mm_re = re.compile(r"^(000|001)(\d{2})(\d{2})\.mmtile$", re.IGNORECASE)
        found_mm: Dict[Tuple[int, int, int], Path] = {}
        for d in loose_dirs:
            if not d.is_dir():
                continue
            for root_str, _, filenames in os.walk(d):
                for fn in filenames:
                    m = mm_re.match(fn)
                    if not m:
                        continue
                    mid = int(m.group(1))
                    a, b = int(m.group(2)), int(m.group(3))
                    for tx, ty in ((b, a), (a, b)):
                        if (mid, tx, ty) in needed_tiles and (mid, tx, ty) not in found_mm:
                            found_mm[(mid, tx, ty)] = Path(root_str) / fn
                            break
        if found_mm:
            source_used = "mmtile-poly"
            is_mmtile = True
            rep.log(f"[NavMesh] Found {len(found_mm):,} Recast/Detour .mmtile files. Extracting native convex polygons...")
            for (mid, tx, ty), p in sorted(found_mm.items()):
                try:
                    raw = p.read_bytes()
                except OSError as exc:
                    read_errors.append(f"MMTile {p.name}: {exc}")
                    continue
                mpolys = parse_mmtile_polygons(raw)
                if mpolys:
                    tiles_parsed += 1
                    for zname, zb in zone_bounds.items():
                        if zb[0] != mid:
                            continue
                        _, loc_l, loc_r, loc_t, loc_b = zb
                        bucket = per_zone_mm_polys[zname]
                        for poly_entry in mpolys:
                            pts = poly_entry[2]
                            if any(loc_b <= pt[0] <= loc_t and loc_r <= pt[1] <= loc_l for pt in pts):
                                bucket.append(poly_entry)

    # 3) Pre-extracted MaNGOS / TrinityCore .map files (000XXYY.map / 001XXYY.map)
    if tiles_parsed == 0:
        map_re = re.compile(r"^(000|001)(\d{2})(\d{2})\.map$", re.IGNORECASE)
        found_maps: Dict[Tuple[int, int, int], Path] = {}
        for d in loose_dirs:
            if not d.is_dir():
                continue
            for root_str, _, filenames in os.walk(d):
                for fn in filenames:
                    m = map_re.match(fn)
                    if not m:
                        continue
                    mid = int(m.group(1))
                    ty, tx = int(m.group(2)), int(m.group(3))
                    if (mid, tx, ty) in needed_tiles and (mid, tx, ty) not in found_maps:
                        found_maps[(mid, tx, ty)] = Path(root_str) / fn
        if found_maps:
            source_used = "mangos-map"
            rep.log(f"[NavMesh] Found {len(found_maps):,} extracted .map terrain files. Parsing...")
            for (mid, tx, ty), p in sorted(found_maps.items()):
                try:
                    raw = p.read_bytes()
                except OSError as exc:
                    read_errors.append(f"MAP {p.name}: {exc}")
                    continue
                ingest_samples(mid, tx, ty, parse_mangos_map_bytes(raw, tile_x=tx, tile_y=ty, max_slope_deg=max_slope_deg))

    # 4) Native WoW CASC Storage (Data/data/*.idx + Data/data/data.* + .build.info)
    if tiles_parsed == 0 and casc_data and wow_root:
        rep.log(f"[NavMesh] Scanning native WoW CASC storage at {casc_data}...")
        wanted_hashes: Set[int] = set()
        path_by_tile: Dict[Tuple[int, int, int], str] = {}
        hash_by_tile: Dict[Tuple[int, int, int], int] = {}
        for mid, tx, ty in needed_tiles:
            mname = MAP_ID_TO_NAME[mid].lower()
            rel = f"world/maps/{mname}/{mname}_{tx}_{ty}.adt"
            path_by_tile[(mid, tx, ty)] = rel
            h = jenkins96_hash(rel)
            hash_by_tile[(mid, tx, ty)] = h
            wanted_hashes.add(h)

        lf_map = load_listfile_adt_fdids(
            listfile_path=listfile_path,
            cache_dir=cache_dir,
            wow_dir=wow_root,
            opener=opener,
            timeout=timeout,
            allow_download=False,
            reporter=rep,
        )
        wanted_fdids: Set[int] = {lf_map[rel] for rel in path_by_tile.values() if rel in lf_map}

        casc = CascStorage(wow_root, casc_data, reporter=rep)
        try:
            opened = casc.open(wanted_hashes, wanted_fdids)
            if not opened and not lf_map:
                lf_map = load_listfile_adt_fdids(
                    listfile_path=listfile_path,
                    cache_dir=cache_dir,
                    wow_dir=wow_root,
                    opener=opener,
                    timeout=timeout,
                    allow_download=True,
                    reporter=rep,
                )
                wanted_fdids = {lf_map[rel] for rel in path_by_tile.values() if rel in lf_map}
                if wanted_fdids:
                    opened = casc.open(wanted_hashes, wanted_fdids)

            if opened:
                source_used = f"casc-{casc.version_str or 'forever'}"
                matched_tiles: List[Tuple[int, int, int, bytes]] = []
                for key_tile, rel in sorted(path_by_tile.items()):
                    ck = casc.hash_to_ckey.get(hash_by_tile[key_tile])
                    if ck is None and rel in lf_map:
                        ck = casc.fdid_to_ckey.get(lf_map[rel])
                    if ck is not None:
                        matched_tiles.append((key_tile[0], key_tile[1], key_tile[2], ck))
                if not matched_tiles:
                    read_errors.append(f"CASC ({casc_data}): geöffnet, aber 0 Classic-ADT-Kacheln aufgelöst (evtl. listfile fehlt)")
                rep.log(f"[NavMesh] Extracting {len(matched_tiles):,} Classic Azeroth/Kalimdor ADT tiles from CASC...")
                for idx, (mid, tx, ty, ck) in enumerate(matched_tiles, start=1):
                    adt_raw = casc.read_by_ckey(ck)
                    if adt_raw:
                        ingest_samples(mid, tx, ty, parse_adt_bytes(adt_raw, tile_x=tx, tile_y=ty, max_slope_deg=max_slope_deg))
                    if idx % 40 == 0 or idx == len(matched_tiles):
                        rep.log(f"[NavMesh]   CASC tiles parsed: {idx}/{len(matched_tiles)}...")
            else:
                read_errors.append(f"CASC ({casc_data}): konnte nicht geöffnet werden (WoW ggf. noch geöffnet oder .build.info/Data nicht lesbar)")
        except Exception as exc:
            read_errors.append(f"CASC ({casc_data}): {type(exc).__name__}: {exc}")
        finally:
            casc.close()

    # 5) Legacy MPQ archives (terrain.MPQ, patch*.MPQ, etc.)
    if tiles_parsed == 0 and wow_root:
        mpq_files: List[Path] = []
        for base in (wow_root / "Data", wow_root):
            if base.is_dir():
                for p in sorted(base.glob("*.[mM][pP][qQ]")):
                    if p not in mpq_files:
                        mpq_files.append(p)
        mpq_files.sort(key=lambda p: (0 if "patch" in p.name.lower() else 1, p.name.lower()), reverse=False)
        if mpq_files:
            rep.log(f"[NavMesh] Scanning {len(mpq_files)} MPQ archive(s) for Classic Azeroth/Kalimdor ADTs...")
            loaded_tiles: Set[Tuple[int, int, int]] = set()
            for mpq_path in mpq_files:
                mr = MpqReader(mpq_path)
                if not mr.open():
                    read_errors.append(f"MPQ {mpq_path.name}: konnte nicht geöffnet werden")
                    continue
                try:
                    for mid, tx, ty in needed_tiles:
                        if (mid, tx, ty) in loaded_tiles:
                            continue
                        mname = MAP_ID_TO_NAME[mid]
                        adt_raw = mr.read_file(f"World\\Maps\\{mname}\\{mname}_{tx}_{ty}.adt")
                        if adt_raw:
                            loaded_tiles.add((mid, tx, ty))
                            ingest_samples(mid, tx, ty, parse_adt_bytes(adt_raw, tile_x=tx, tile_y=ty, max_slope_deg=max_slope_deg))
                finally:
                    mr.close()
            if loaded_tiles:
                source_used = "mpq-adt"

    if tiles_parsed == 0:
        detail = "; ".join(read_errors[:5]) if read_errors else "keine lesbaren .adt/.map/.mmtile/CASC/MPQ-Dateien gefunden"
        rep.warn(
            "\n"
            "========================================================================\n"
            "[NavMesh] WARNUNG: Kartendateien konnten NICHT geöffnet/gelesen werden!\n"
            f"  Geprüfte Quelle: wow_dir={wow_dir or 'nicht gesetzt'} | maps_dir={maps_dir or 'nicht gesetzt'}\n"
            f"  Ursache: {detail}\n"
            "  Hinweis: Falls Warcraft Forever gerade läuft, bitte WoW schließen (CASC-Lock)\n"
            "           oder --wow-dir / --maps-dir korrekt angeben.\n"
            "  Es wird KEIN leeres NavMesh ausgegeben!\n"
            "========================================================================"
        )
        return {}, "none"

    navmesh: Dict[str, Dict[str, Any]] = {}
    total_polys = 0
    total_portals = 0
    for zname in sorted(zone_bounds.keys()):
        if is_mmtile:
            zmp = per_zone_mm_polys.get(zname)
            if not zmp:
                continue
            compiled = build_zone_navmesh_from_mmtile_polys(zname, zone_bounds[zname], zmp)
        else:
            zsamp = per_zone_samples.get(zname)
            if not zsamp:
                continue
            compiled = build_zone_navmesh(
                zone_name=zname,
                bounds=zone_bounds[zname],
                samples=zsamp,
                grid_size=grid_size,
                max_slope_deg=max_slope_deg,
            )
        if compiled:
            navmesh[zname] = compiled
            total_polys += len(compiled["p"])
            total_portals += len(compiled["a"])

    rep.log(
        f"[NavMesh] Built Convex Polygon NavMesh from {source_used}: {len(navmesh)} Classic zones, "
        f"{total_polys:,} convex polygons, {total_portals:,} shared portals (from {tiles_parsed} map tiles)."
    )
    return navmesh, source_used


def write_navmesh_lua_file(
    path: Path,
    navmesh: Dict[str, Dict[str, Any]],
    source_label: str,
    generated_iso: str,
    max_slope_deg: float = 50.0,
) -> int:
    """Write a Lua 5.1 chunk-safe Convex Polygon NavMesh file for PluribusDB & PluribusNavigation."""
    path.parent.mkdir(parents=True, exist_ok=True)
    total_polys = sum(len(z.get("p", ())) for z in navmesh.values())
    total_portals = sum(len(z.get("a", ())) for z in navmesh.values())
    lines: List[str] = [
        f"-- Pluribus Navigation :: Warcraft Forever (1.60.1) Convex Polygon NavMesh ({len(navmesh)} Zones, {total_polys} Polygons)",
        "-- Auto-generated by tools/fetch_wowhead_db.py -- DO NOT hand-edit; re-run script to refresh.",
        "-- Format per zone (strictly convex CCW polygons; straight-line interior + speed-aware Funnel routing):",
        "--   b = {mapID,left,right,top,bottom,wYds,hYds}",
        "--   v = {x1,y1, x2,y2, ...} (shared vertex pool in map % 0..100)",
        "--   p = {{surf,cx,cy,z, v1,v2,...}, ...} (surf: 0=ground, 1=water, 2=steep)",
        "--   a = {{polyA,polyB, vLeft,vRight}, ...} (shared portal edges between adjacent convex polygons)",
        "local T = _G.PluribusExtractedNavMesh or {}",
        "_G.PluribusExtractedNavMesh = T",
        f'T._meta = {{ version = "{SCRIPT_VERSION}", format = "convex_poly", source = "{lua_escape(source_label)}", generatedAt = "{generated_iso}", maxSlope = {round(max_slope_deg, 1)}, zones = {len(navmesh)}, polys = {total_polys}, portals = {total_portals} }}',
        "if _G.PluribusDB then _G.PluribusDB.NavMesh = T end",
        "local function _c(fn) fn(T) end",
    ]
    for zname in sorted(navmesh.keys()):
        zdata = navmesh[zname]
        lines.append("_c(function(t)")
        lines.append(f't["{lua_escape(zname)}"]={to_lua_value(zdata)}')
        lines.append("end)")
    lines.append("")
    content = "\n".join(lines)
    sm = _load_sync_manager()
    _, nbytes = sm.write_text_if_changed(path, content, ignore_timestamp=True)
    return nbytes


def write_addon_files(
    out_dir: Path,
    items: Dict[int, Dict[str, Any]],
    quests: Dict[int, Dict[str, Any]],
    npcs: Dict[int, Dict[str, Any]],
    objects: Dict[int, Dict[str, Any]],
    spells: Dict[int, Dict[str, Any]],
    source_mode: str,
    reporter: Optional[ProgressReporter] = None,
    navmesh: Optional[Dict[str, Dict[str, Any]]] = None,
    nav_source: str = "none",
    nav_max_slope: float = 50.0,
    gearsim_data: Optional[Dict[str, Any]] = None,
    leveling_guides_data: Optional[Dict[str, Any]] = None,
    dbm_data: Optional[Dict[str, Any]] = None,
) -> None:
    out_dir.mkdir(parents=True, exist_ok=True)
    data_dir = out_dir / "Data"
    data_dir.mkdir(parents=True, exist_ok=True)

    generated_iso = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    nav_map = navmesh or {}

    # Preserve the suite version from PluribusCore/Core/Constants.lua (or existing PluribusDB.toc)
    # so running the local generator never desynchronizes versions across the 11 addons!
    toc_version = SCRIPT_VERSION
    existing_toc = out_dir / "PluribusDB.toc"
    constants_lua = REPO_ROOT / "PluribusCore" / "Core" / "Constants.lua"
    if constants_lua.is_file():
        m_ver = re.search(r'PLURIBUS_SUITE_VERSION\s*=\s*"([^"]+)"', constants_lua.read_text(encoding="utf-8", errors="ignore"))
        if m_ver:
            toc_version = m_ver.group(1)
    elif existing_toc.is_file():
        m_ver = re.search(r'^##\s*Version:\s*(.+)$', existing_toc.read_text(encoding="utf-8", errors="ignore"), re.MULTILINE)
        if m_ver:
            toc_version = m_ver.group(1).strip()

    toc_content = "\n".join([
        f"## Interface: {FOREVER_INTERFACE_TOC}",
        "## DefaultState: enabled",
        "## Title: |cff00ccffPluribus|r |cffffd100DB|r",
        "## Notes: Standalone Warcraft Forever (1.60.1) Multi-Source Database, GearSim, Leveling Guides, DBM Abilities & Terrain NavMesh for the Pluribus Suite. Strictly filtered against Classic Era/SoD/TBC leaks.",
        "## Author: Pluribus Suite Team",
        f"## Version: {toc_version}",
        "## X-Category: Data",
        "## X-License: GPLv3",
        "## LoadOnDemand: 0",
        "",
        "Init.lua",
        "Data\\Items.lua",
        "Data\\Quests.lua",
        "Data\\NPCs.lua",
        "Data\\Objects.lua",
        "Data\\Spells.lua",
        "Data\\NavMesh.lua",
        "Data\\GearSimRankings.lua",
        "Data\\LevelingGuides.lua",
        "Data\\DBMAbilities.lua",
        "",
    ])
    init_content = "\n".join([
        "-- ============================================================================",
        "-- PluribusDB :: Standalone Multi-Source Database Addon for Pluribus Suite",
        "-- Generated by tools/fetch_wowhead_db.py (GPLv3 License)",
        "-- ============================================================================",
        "local DB = {",
        f'    version = "{toc_version}",',
        '    format = "compact-v2",',
        '    targetClient = "1.60.1",',
        f'    generatedAt = "{generated_iso}",',
        f'    sourceMode = "{lua_escape(source_mode)}",',
        "    Items = {},",
        "    Quests = {},",
        "    NPCs = {},",
        "    Objects = {},",
        "    Spells = {},",
        "    NavMesh = {},",
        "    GearSim = {},",
        "    LevelingGuides = {},",
        "    DBM = {},",
        "}",
        "_G.PluribusDB = DB",
        "",
        "local KIND_FIELD = {",
        '    item = "Items",',
        '    quest = "Quests",',
        '    npc = "NPCs",',
        '    object = "Objects",',
        '    spell = "Spells",',
        "}",
        "",
        "local DECODE_CACHE_LIMIT = 256",
        "local SPACE_BYTE = 32",
        "local _decodeCache = {}",
        "local _decodeRaw = {}",
        "local _decodeOrder = {}",
        "local _countsCache = nil",
        "local _countsRefs = nil",
        "local _searchIndex = {}",
        "",
        "local function extractName(kind, raw)",
        '    local t = type(raw)',
        '    if t == "table" then',
        "        return raw.name",
        '    elseif t == "string" then',
        '        if kind == "item" then',
        '            local _, _, name = string.match(raw, "^(%d*)|(%d*)|(.*)$")',
        "            return name or raw",
        "        end",
        "        return raw",
        "    end",
        "    return nil",
        "end",
        "",
        "local function decodeRaw(kind, raw)",
        '    local t = type(raw)',
        '    if t == "table" then',
        "        return raw",
        '    elseif t == "string" then',
        '        if kind == "item" then',
        '            local qStr, ilvlStr, name = string.match(raw, "^(%d*)|(%d*)|(.*)$")',
        "            if name ~= nil then",
        "                local entry = { name = name }",
        '                if qStr ~= "" then entry.q = tonumber(qStr) end',
        '                if ilvlStr ~= "" then entry.ilvl = tonumber(ilvlStr) end',
        "                return entry",
        "            end",
        "        end",
        "        return { name = raw }",
        "    end",
        "    return nil",
        "end",
        "",
        "local function buildSearchIndex(kind, bucket)",
        "    local lowerMap = {}",
        "    local bigrams = {}",
        "    local count = 0",
        "    for id, raw in pairs(bucket) do",
        '        if id ~= "_meta" then',
        "            local name = extractName(kind, raw)",
        '            if name and name ~= "" then',
        "                local low = string.lower(name)",
        "                lowerMap[id] = low",
        "                count = count + 1",
        "                local len = #low",
        "                if len >= 2 then",
        "                    for i = 1, len - 1 do",
        "                        if string.byte(low, i) ~= SPACE_BYTE and string.byte(low, i + 1) ~= SPACE_BYTE then",
        "                            local bg = string.sub(low, i, i + 1)",
        "                            local list = bigrams[bg]",
        "                            if not list then",
        "                                bigrams[bg] = { id }",
        "                            elseif list[#list] ~= id then",
        "                                list[#list + 1] = id",
        "                            end",
        "                        end",
        "                    end",
        "                end",
        "            end",
        "        end",
        "    end",
        "    return { bucketRef = bucket, lower = lowerMap, bigrams = bigrams, count = count }",
        "end",
        "",
        "function DB:InvalidateCaches()",
        "    _decodeCache = {}",
        "    _decodeRaw = {}",
        "    _decodeOrder = {}",
        "    _countsCache = nil",
        "    _countsRefs = nil",
        "    _searchIndex = {}",
        "end",
        "",
        "function DB:IsSearchIndexed(kind)",
        "    local idx = _searchIndex[kind]",
        "    local field = KIND_FIELD[kind]",
        "    return idx ~= nil and field ~= nil and idx.bucketRef == self[field]",
        "end",
        "",
        "function DB:DecodeEntry(kind, raw)",
        "    return decodeRaw(kind, raw)",
        "end",
        "",
        "function DB:GetCounts()",
        "    if _countsCache and _countsRefs",
        "        and _countsRefs[1] == self.Items",
        "        and _countsRefs[2] == self.Quests",
        "        and _countsRefs[3] == self.NPCs",
        "        and _countsRefs[4] == self.Objects",
        "        and _countsRefs[5] == self.Spells",
        "        and _countsRefs[6] == self.NavMesh",
        "        and _countsRefs[7] == (self.GearSim and self.GearSim.profiles)",
        "        and _countsRefs[8] == (self.LevelingGuides and self.LevelingGuides.starts)",
        "        and _countsRefs[9] == (self.DBM and self.DBM.spellRules)",
        "    then",
        "        return {",
        "            items = _countsCache.items,",
        "            quests = _countsCache.quests,",
        "            npcs = _countsCache.npcs,",
        "            objects = _countsCache.objects,",
        "            spells = _countsCache.spells,",
        "            navMeshZones = _countsCache.navMeshZones,",
        "            gearSimProfiles = _countsCache.gearSimProfiles,",
        "            levelingStarts = _countsCache.levelingStarts,",
        "            dbmRules = _countsCache.dbmRules,",
        "        }",
        "    end",
        "    local function count(t)",
        "        local n = 0",
        "        if type(t) == 'table' then for k in pairs(t) do if k ~= '_meta' then n = n + 1 end end end",
        "        return n",
        "    end",
        "    local c = {",
        "        items = count(self.Items),",
        "        quests = count(self.Quests),",
        "        npcs = count(self.NPCs),",
        "        objects = count(self.Objects),",
        "        spells = count(self.Spells),",
        "        navMeshZones = count(self.NavMesh),",
        "        gearSimProfiles = count(self.GearSim and self.GearSim.profiles),",
        "        levelingStarts = count(self.LevelingGuides and self.LevelingGuides.starts),",
        "        dbmRules = count(self.DBM and self.DBM.spellRules),",
        "    }",
        "    _countsCache = c",
        "    _countsRefs = {",
        "        self.Items,",
        "        self.Quests,",
        "        self.NPCs,",
        "        self.Objects,",
        "        self.Spells,",
        "        self.NavMesh,",
        "        self.GearSim and self.GearSim.profiles,",
        "        self.LevelingGuides and self.LevelingGuides.starts,",
        "        self.DBM and self.DBM.spellRules,",
        "    }",
        "    return {",
        "        items = c.items,",
        "        quests = c.quests,",
        "        npcs = c.npcs,",
        "        objects = c.objects,",
        "        spells = c.spells,",
        "        navMeshZones = c.navMeshZones,",
        "        gearSimProfiles = c.gearSimProfiles,",
        "        levelingStarts = c.levelingStarts,",
        "        dbmRules = c.dbmRules,",
        "    }",
        "end",
        "",
        "function DB:GetNavMesh(zoneName)",
        "    if not zoneName or type(self.NavMesh) ~= 'table' then return nil end",
        "    return self.NavMesh[zoneName]",
        "end",
        "",
        "function DB:GetGearSim()",
        "    return self.GearSim or _G.PluribusGearSimDB",
        "end",
        "",
        "function DB:GetLevelingGuides()",
        "    return self.LevelingGuides or _G.PluribusLevelingGuidesDB",
        "end",
        "",
        "function DB:GetDBM()",
        "    return self.DBM or _G.PluribusDBMAbilitiesDB",
        "end",
        "",
        "function DB:GetName(kind, id)",
        "    local numId = tonumber(id)",
        "    if not numId then return nil end",
        "    local field = KIND_FIELD[kind]",
        "    local bucket = field and self[field]",
        '    if type(bucket) ~= "table" then return nil end',
        "    return extractName(kind, bucket[numId])",
        "end",
        "",
        "function DB:Lookup(kind, id)",
        "    local numId = tonumber(id)",
        "    if not numId then return nil end",
        "    local field = KIND_FIELD[kind]",
        "    local bucket = field and self[field]",
        '    if type(bucket) ~= "table" then return nil end',
        "    local raw = bucket[numId]",
        "    if raw == nil then return nil end",
        '    if type(raw) == "table" then return raw end',
        "",
        "    local cache = _decodeCache[kind]",
        "    local rawCache = _decodeRaw[kind]",
        "    if cache and rawCache and rawCache[numId] == raw and cache[numId] then",
        "        return cache[numId]",
        "    end",
        "",
        "    local decoded = decodeRaw(kind, raw)",
        "    if not decoded then return nil end",
        "",
        "    if not cache then",
        "        cache = {}",
        "        rawCache = {}",
        "        _decodeCache[kind] = cache",
        "        _decodeRaw[kind] = rawCache",
        "        _decodeOrder[kind] = { list = {}, head = 1, count = 0 }",
        "    end",
        "    local order = _decodeOrder[kind]",
        "    if cache[numId] == nil then",
        "        if order.count >= DECODE_CACHE_LIMIT then",
        "            local oldId = order.list[order.head]",
        "            if oldId ~= nil then",
        "                cache[oldId] = nil",
        "                rawCache[oldId] = nil",
        "            end",
        "            order.list[order.head] = numId",
        "            order.head = (order.head % DECODE_CACHE_LIMIT) + 1",
        "        else",
        "            order.count = order.count + 1",
        "            order.list[order.count] = numId",
        "        end",
        "    end",
        "    cache[numId] = decoded",
        "    rawCache[numId] = raw",
        "    return decoded",
        "end",
        "",
        "function DB:FindByName(kind, query, limit)",
        "    local field = KIND_FIELD[kind]",
        "    local bucket = field and self[field]",
        '    if type(bucket) ~= "table" or not query or query == "" then return {} end',
        "    local needle = string.lower(tostring(query))",
        "    local needleLen = #needle",
        "    if needleLen == 0 then return {} end",
        "",
        "    local maxHits = (limit == nil) and 100 or (tonumber(limit) or 100)",
        "    local idx = _searchIndex[kind]",
        "    if not idx or idx.bucketRef ~= bucket then",
        "        idx = buildSearchIndex(kind, bucket)",
        "        _searchIndex[kind] = idx",
        "    end",
        "",
        "    local hits = {}",
        "    local lowerMap = idx.lower",
        "",
        "    if needleLen >= 2 then",
        "        local bestBucket = nil",
        "        local bestLen = nil",
        "        local hadBigram = false",
        "        for i = 1, needleLen - 1 do",
        "            if string.byte(needle, i) ~= SPACE_BYTE and string.byte(needle, i + 1) ~= SPACE_BYTE then",
        "                hadBigram = true",
        "                local bg = string.sub(needle, i, i + 1)",
        "                local cand = idx.bigrams[bg]",
        "                if not cand then",
        "                    return hits",
        "                end",
        "                local cLen = #cand",
        "                if not bestLen or cLen < bestLen then",
        "                    bestBucket = cand",
        "                    bestLen = cLen",
        "                    if cLen <= 8 then break end",
        "                end",
        "            end",
        "        end",
        "        if hadBigram and bestBucket then",
        "            for i = 1, bestLen do",
        "                local id = bestBucket[i]",
        "                local low = lowerMap[id]",
        "                if low and string.find(low, needle, 1, true) then",
        "                    hits[#hits + 1] = { id = id, data = self:Lookup(kind, id) }",
        "                    if maxHits > 0 and #hits >= maxHits then",
        "                        return hits",
        "                    end",
        "                end",
        "            end",
        "            return hits",
        "        end",
        "    end",
        "",
        "    for id, low in pairs(lowerMap) do",
        "        if string.find(low, needle, 1, true) then",
        "            hits[#hits + 1] = { id = id, data = self:Lookup(kind, id) }",
        "            if maxHits > 0 and #hits >= maxHits then",
        "                return hits",
        "            end",
        "        end",
        "    end",
        "    return hits",
        "end",
        "",
    ])
    sm = _load_sync_manager()
    sm.write_text_if_changed(out_dir / "PluribusDB.toc", toc_content, ignore_timestamp=False)
    sm.write_text_if_changed(out_dir / "Init.lua", init_content, ignore_timestamp=True)

    files_spec = [
        ("Items.lua", "Items", items, f"Warcraft Forever Items ({len(items)})"),
        ("Quests.lua", "Quests", quests, f"Warcraft Forever Quests ({len(quests)})"),
        ("NPCs.lua", "NPCs", npcs, f"Warcraft Forever NPCs & Bosses ({len(npcs)})"),
        ("Objects.lua", "Objects", objects, f"Warcraft Forever Gathering Nodes & Objects ({len(objects)})"),
        ("Spells.lua", "Spells", spells, f"Warcraft Forever Spells, Buffs & Mechanics ({len(spells)})"),
    ]
    for fname, tname, data_map, note in files_spec:
        nbytes = write_lua_table_file(data_dir / fname, tname, data_map, note)
        if reporter is not None:
            reporter.log(f"  [write] Data/{fname} ({len(data_map):,} entries, {format_bytes(nbytes)})")

    nav_path = data_dir / "NavMesh.lua"
    if nav_map:
        nav_bytes = write_navmesh_lua_file(
            nav_path,
            nav_map,
            source_label=nav_source,
            generated_iso=generated_iso,
            max_slope_deg=nav_max_slope,
        )
        if reporter is not None:
            reporter.log(f"  [write] Data/NavMesh.lua ({len(nav_map):,} zones, {format_bytes(nav_bytes)})")
    elif nav_path.is_file() and nav_path.stat().st_size > 0:
        if reporter is not None:
            reporter.log("  [keep]  Data/NavMesh.lua (bestehendes NavMesh beibehalten — wird nicht mit leerem NavMesh überschrieben)")
    else:
        if reporter is not None:
            reporter.warn("  [warn]  Data/NavMesh.lua wurde NICHT erstellt (keine lesbaren Map-Dateien gefunden — kein leeres NavMesh geschrieben).")

    if gearsim_data is not None:
        import sys as _sys
        if str(SCRIPT_DIR) not in _sys.path:
            _sys.path.insert(0, str(SCRIPT_DIR))
        import gear_simulator as _gs
        sim_bytes = _gs.write_gearsim_lua_file(data_dir / "GearSimRankings.lua", gearsim_data)
        if reporter is not None:
            reporter.log(
                f"  [write] Data/GearSimRankings.lua ({len(gearsim_data.get('profiles', {})):,} profiles, "
                f"{format_bytes(sim_bytes)})"
            )

    if leveling_guides_data is not None:
        import sys as _sys
        if str(SCRIPT_DIR) not in _sys.path:
            _sys.path.insert(0, str(SCRIPT_DIR))
        import leveling_guide_builder as _lgb
        lg_bytes = _lgb.write_leveling_guides_lua(data_dir / "LevelingGuides.lua", leveling_guides_data)
        if reporter is not None:
            reporter.log(
                f"  [write] Data/LevelingGuides.lua ({len(leveling_guides_data.get('starts', {})):,} starts, "
                f"{len(leveling_guides_data.get('professions', {})):,} professions, {format_bytes(lg_bytes)})"
            )

    if dbm_data is not None:
        import sys as _sys
        if str(SCRIPT_DIR) not in _sys.path:
            _sys.path.insert(0, str(SCRIPT_DIR))
        import dbm_builder as _dbmb
        dbm_bytes = _dbmb.write_dbm_lua_file(data_dir / "DBMAbilities.lua", dbm_data)
        if reporter is not None:
            st = dbm_data.get("stats") or {}
            reporter.log(
                f"  [write] Data/DBMAbilities.lua ({st.get('universalRules', 0):,} rules, "
                f"{st.get('dungeonBosses', 0):,} Forever dungeon bosses, {st.get('learnedMobs', 0):,} learned mobs, "
                f"{format_bytes(dbm_bytes)})"
            )


def parse_id_list(raw: Optional[str]) -> List[int]:
    if not raw:
        return []
    ids: List[int] = []
    for part in raw.split(","):
        part = part.strip()
        if not part:
            continue
        if "-" in part:
            a, b = part.split("-", 1)
            if a.isdigit() and b.isdigit():
                lo, hi = int(a), int(b)
                if hi >= lo and (hi - lo) <= 5000:
                    ids.extend(range(lo, hi + 1))
        elif part.isdigit():
            ids.append(int(part))
    return ids


def build_target_ids(
    seed_map: Dict[int, Dict[str, Any]],
    extra_ids: Sequence[int],
    max_items: int,
) -> List[int]:
    # Prioritize user-requested extra IDs first, then curated seed IDs
    ordered = list(dict.fromkeys(list(extra_ids) + list(seed_map.keys())))
    return ordered[:max_items]


class CircuitBreakerError(RuntimeError):
    """Raised when consecutive network/HTTP errors exceed the safety threshold."""


def enrich_category(
    kind: str,
    ids: Sequence[int],
    base_map: Dict[int, Dict[str, Any]],
    seed_map: Dict[int, Dict[str, Any]],
    parser,
    cache_dir: Path,
    delay: float,
    max_items: int,
    progress: Optional[ProgressReporter] = None,
    step_index: int = 1,
    total_steps: int = 1,
    timeout: float = 8.0,
    retries: int = 1,
    max_consecutive_errors: int = 5,
    opener: Optional[urllib.request.OpenerDirector] = None,
    locale: str = "deDE",
) -> Dict[int, Dict[str, Any]]:
    reporter = progress or ProgressReporter()
    merged: Dict[int, Dict[str, Any]] = {k: dict(v) for k, v in base_map.items()}
    target_ids = list(dict.fromkeys(ids))[:max_items] if ids else build_target_ids(seed_map, [], max_items)
    total = len(target_ids)
    step_label = f"[WH {step_index}/{total_steps} {kind}]"
    locale_id = WOWHEAD_LOCALE_IDS.get(locale, 0)

    cached_flags = [(cache_dir / f"{kind}_{eid}_{locale_id}.json").exists() for eid in target_ids]
    remaining_uncached = sum(1 for is_cached in cached_flags if not is_cached)
    pre_cached = total - remaining_uncached

    reporter.log(
        f"{step_label} Enriching {total} {kind}s via Wowhead "
        f"({pre_cached} cached, {remaining_uncached} live)..."
    )

    live_hits = 0
    cache_hits = 0
    misses = 0
    consecutive_errors = 0
    live_attempts = 0
    live_elapsed = 0.0
    cat_start = time.monotonic()
    non_tty_interval = max(1, min(10, total // 10 or 1))

    for idx, eid in enumerate(target_ids, start=1):
        was_cached = cached_flags[idx - 1]
        seed_name = str(merged.get(eid, {}).get("name") or f"{kind} #{eid}")

        avg_live_sec = (live_elapsed / live_attempts) if live_attempts > 0 else (max(delay, 0.1) + 0.20)
        est_eta = remaining_uncached * avg_live_sec

        if not was_cached and reporter.is_tty and not reporter.verbose:
            reporter.update(
                step_label=step_label,
                current=idx - 1,
                total=total,
                live_count=live_hits,
                cache_count=cache_hits,
                miss_count=misses,
                eta_seconds=est_eta,
                detail=f"fetching {kind}:{eid} ({seed_name})",
                emit_line=False,
            )

        req_start = time.monotonic()
        data, status = fetch_json_cached_with_status(
            kind,
            eid,
            cache_dir=cache_dir,
            delay=delay,
            timeout=timeout,
            retries=retries,
            warn_fn=reporter.warn,
            opener=opener,
            locale=locale,
        )
        req_elapsed = time.monotonic() - req_start

        if not was_cached:
            remaining_uncached = max(0, remaining_uncached - 1)

        if status == "cache":
            cache_hits += 1
        elif status == "live":
            live_hits += 1
            live_attempts += 1
            live_elapsed += req_elapsed
            consecutive_errors = 0
        elif status == "miss":
            misses += 1
            consecutive_errors = 0
            if not was_cached:
                live_attempts += 1
                live_elapsed += req_elapsed
        else:
            misses += 1
            consecutive_errors += 1
            if not was_cached:
                live_attempts += 1
                live_elapsed += req_elapsed

        resolved_name = seed_name
        if data:
            parsed = parser(data, merged.get(eid))
            if not is_excluded_non_forever_entry(
                kind,
                eid,
                str(parsed.get("name") or ""),
                zone=str(parsed.get("zone") or ""),
                level=parsed.get("lvl") if isinstance(parsed.get("lvl"), int) else None,
                from_classic_fallback=True,
            ):
                merged[eid] = parsed
                resolved_name = str(merged[eid].get("name") or seed_name)
            else:
                status = "filtered"
                resolved_name = f"excluded non-Forever ({parsed.get('name', eid)})"

        avg_live_sec = (live_elapsed / live_attempts) if live_attempts > 0 else (max(delay, 0.1) + 0.20)
        eta_after = remaining_uncached * avg_live_sec
        should_emit = (idx == 1) or (idx == total) or (idx % non_tty_interval == 0)

        reporter.update(
            step_label=step_label,
            current=idx,
            total=total,
            live_count=live_hits,
            cache_count=cache_hits,
            miss_count=misses,
            eta_seconds=eta_after,
            detail=f"{status}: {kind}:{eid} {resolved_name}",
            emit_line=should_emit,
        )

        if max_consecutive_errors > 0 and consecutive_errors >= max_consecutive_errors:
            raise CircuitBreakerError(
                f"Stopped live Wowhead enrichment after {consecutive_errors} consecutive errors "
                f"(last status: {status} on {kind}:{eid})."
            )

    elapsed = time.monotonic() - cat_start
    enriched_total = live_hits + cache_hits
    reporter.finish_inline(
        f"{step_label} Done in {format_duration(elapsed)} -- "
        f"{len(merged):,} total entries ({enriched_total} enriched: "
        f"{live_hits} live, {cache_hits} cached, {misses} missed)"
    )
    return merged


def merge_seed_overlay(
    items: Dict[int, Dict[str, Any]],
    quests: Dict[int, Dict[str, Any]],
    npcs: Dict[int, Dict[str, Any]],
    objects: Dict[int, Dict[str, Any]],
    spells: Dict[int, Dict[str, Any]],
) -> None:
    for target, seed in (
        (items, SEED_ITEMS),
        (quests, SEED_QUESTS),
        (npcs, SEED_NPCS),
        (objects, SEED_OBJECTS),
        (spells, SEED_SPELLS),
    ):
        for eid, sdata in seed.items():
            merged = dict(target.get(eid, {}))
            merged.update(sdata)
            target[eid] = merged


def _build_synthetic_test_adt(tile_x: int, tile_y: int) -> bytes:
    """Construct a real binary WoW .adt tile for self-testing:
    - Flat walkable plain (z=50)
    - Impassable 75-deg mountain cliff ridge across chunk row iy=7..8 EXCEPT a walkable pass at ix=12..13
    - Swimmable river (MH2O water) across chunk row iy=3
    """
    out = bytearray()
    # MVER chunk
    out.extend(b"REVM" + struct.pack("<II", 4, 18))

    # MH2O chunk: 256 headers (3072B) + 16 water instances for iy=3
    mh2o_hdr = bytearray(256 * 12)
    mh2o_inst = bytearray()
    for ix in range(16):
        idx = 3 * 16 + ix
        ofs = len(mh2o_hdr) + len(mh2o_inst)
        struct.pack_into("<III", mh2o_hdr, idx * 12, ofs, 1, 0)
        # liquid_type=1 (water), lvf=0, min_h=55.0, max_h=55.0 (5 yds above z=50 ground), x=0,y=0,w=8,h=8
        mh2o_inst.extend(struct.pack("<HHffBBBBII", 1, 0, 55.0, 55.0, 0, 0, 8, 8, 0, 0))
    mh2o_payload = bytes(mh2o_hdr + mh2o_inst)
    out.extend(b"O2HM" + struct.pack("<I", len(mh2o_payload)) + mh2o_payload)

    # 16x16 MCNK chunks
    for iy in range(16):
        for ix in range(16):
            hdr = bytearray(128)
            wx = (32.0 - tile_y) * WOW_TILE_SIZE - iy * WOW_CHUNK_SIZE
            wy = (32.0 - tile_x) * WOW_TILE_SIZE - ix * WOW_CHUNK_SIZE
            struct.pack_into("<III", hdr, 0, 0, ix, iy)
            struct.pack_into("<fff", hdr, 0x68, wx, wy, 50.0)

            heights = [0.0] * 145
            # Impassable steep cliff ridge across iy=7..8 except mountain pass at ix=12..13
            if iy in (7, 8) and ix not in (12, 13):
                for r in range(9):
                    for c in range(9):
                        # Sawtooth 20yd jump per 4.17yd quad -> ~78 deg cliff slope!
                        heights[r * 17 + c] = 20.0 if (r % 2 == 1) else 0.0
                    if r < 8:
                        for c in range(8):
                            heights[r * 17 + 9 + c] = 20.0 if (r % 2 == 0) else 0.0

            mcvt_payload = struct.pack("<145f", *heights)
            mcvt_chunk = b"TVCM" + struct.pack("<I", len(mcvt_payload)) + mcvt_payload
            mcnk_payload = bytes(hdr) + mcvt_chunk
            out.extend(b"KNCM" + struct.pack("<I", len(mcnk_payload)) + mcnk_payload)

    return bytes(out)


def run_self_test() -> int:
    """Verify strict Warcraft Forever filtering + binary ADT -> NavMesh -> Lua pipeline."""
    must_reject = [
        ("spell", 402137, "Engrave Chest - Living Flame", "", None, True),
        ("spell", 430023, "Boon of Blackfathom", "", None, False),
        ("item", 184937, "Chronoboon Displacer", "", None, True),
        ("item", 211449, "Waylaid Supplies: Bronze Bars", "", None, True),
        ("item", 28288, "Abacus of Violent Odds", "Tempest Keep", None, True),
        ("quest", 81721, "Nightmare Incursion: Duskwood", "Duskwood", 50, True),
        ("quest", 10050, "Unrelenting Assault", "Hellfire Peninsula", 60, True),
        ("npc", 215000, "Emerald Warden Quartermaster", "Ashenvale", 60, True),
        ("npc", 19001, "Fel Reaver", "Hellfire Peninsula", 70, True),
        ("object", 181555, "Fel Iron Deposit", "Hellfire Peninsula", None, True),
        ("spell", 349863, "Supercharged Chronoboon Displacer", "", None, True),
    ]
    must_allow = [
        ("item", 19019, "Thunderfury, Blessed Blade of the Windseeker", "Molten Core", None, True),
        ("item", 11815, "Hand of Justice", "Blackrock Depths", None, True),
        ("quest", 7848, "Attunement to the Core", "Blackrock Mountain", 60, True),
        ("npc", 11502, "Ragnaros", "Molten Core", 63, True),
        ("object", 176589, "Black Lotus", "Eastern Plaguelands", None, True),
        ("spell", 21564, "Prayer of Fortitude", "", None, True),
    ]
    failures: List[str] = []
    for kind, eid, name, zone, lvl, fb in must_reject:
        if not is_excluded_non_forever_entry(kind, eid, name, zone=zone, level=lvl, from_classic_fallback=fb):
            failures.append(f"FAILED TO REJECT {kind}:{eid} ({name})")
    for kind, eid, name, zone, lvl, fb in must_allow:
        if is_excluded_non_forever_entry(kind, eid, name, zone=zone, level=lvl, from_classic_fallback=fb):
            failures.append(f"FALSELY REJECTED {kind}:{eid} ({name})")

    # NavMesh Binary ADT -> Convex Polygon Decomposition + Funnel + Speed-Aware Routing self-test
    # Use tile (31, 49) which sits squarely inside Elwynn Forest
    test_tx, test_ty = 31, 49
    adt_bytes = _build_synthetic_test_adt(test_tx, test_ty)
    samples = parse_adt_bytes(adt_bytes, tile_x=test_tx, tile_y=test_ty, max_slope_deg=50.0)
    if len(samples) != 16 * 16 * 16:
        failures.append(f"ADT parser expected 4096 samples, got {len(samples)}")

    tile_bounds = (
        0,
        (32.0 - test_tx) * WOW_TILE_SIZE,
        (31.0 - test_tx) * WOW_TILE_SIZE,
        (32.0 - test_ty) * WOW_TILE_SIZE,
        (31.0 - test_ty) * WOW_TILE_SIZE,
    )
    compiled = build_zone_navmesh("Elwynn Test", tile_bounds, samples, grid_size=64, max_slope_deg=50.0)
    if not compiled:
        failures.append("build_zone_navmesh returned None on valid synthetic ADT")
    else:
        v = compiled["v"]
        polys = compiled["p"]
        portals = compiled["a"]
        if len(polys) < 3 or len(portals) < 2:
            failures.append(f"Convex NavMesh too small: {len(polys)} polys, {len(portals)} portals")
        # Verify EVERY polygon is strictly convex (CCW winding in Y-down map% coords)
        for pidx, poly in enumerate(polys, start=1):
            vids = poly[4:]
            n_v = len(vids)
            if n_v < 3:
                failures.append(f"Polygon {pidx} has <3 vertices")
                continue
            for k in range(n_v):
                v0, v1, v2 = vids[k], vids[(k + 1) % n_v], vids[(k + 2) % n_v]
                cr = _tri_area2(
                    v[(v0 - 1) * 2], v[(v0 - 1) * 2 + 1],
                    v[(v1 - 1) * 2], v[(v1 - 1) * 2 + 1],
                    v[(v2 - 1) * 2], v[(v2 - 1) * 2 + 1],
                )
                if cr < -1e-4:
                    failures.append(f"Polygon {pidx} is non-convex (cross={cr:.4f})")
                    break

        # Verify distinct water and ground polygons exist
        has_water = any(p[0] == NAV_SURF_WATER for p in polys)
        has_ground = any(p[0] == NAV_SURF_GROUND for p in polys)
        if not (has_water and has_ground):
            failures.append(f"Expected both ground & water convex polygons (ground={has_ground}, water={has_water})")

        # Test 1: Two points inside the SAME southern flat convex polygon -> single straight line (2 points)!
        same_res = solve_convex_poly_path_py(compiled, 20.0, 75.0, 70.0, 80.0, land_speed=7.0, water_speed=4.72)
        if not same_res or len(same_res[0]) != 2:
            failures.append(f"Same convex polygon should yield 1 straight segment, got {same_res}")

        # Test 2: Route across cliff ridge (iy=7..8 -> y ~ 43.75..56.25%, pass at ix=12..13 -> x ~ 75..87.5%)
        pass_res = solve_convex_poly_path_py(compiled, 20.0, 32.0, 20.0, 75.0, land_speed=7.0, water_speed=4.72)
        if not pass_res:
            failures.append("Convex Poly A* + Funnel failed to route through mountain pass")
        else:
            wps, _ = pass_res
            # Funnel path MUST route east through the mountain pass (x >= 70%) around the cliff!
            if not any(wp[0] >= 70.0 for wp in wps):
                failures.append(f"Funnel path did not detour through eastern mountain pass: {wps}")

        # Test 3: Speed-aware Water vs Land polygon routing!
        # Construct a clean 4-polygon test: West land -> Water shortcut (center) vs Dry Land bridge (north) -> East land
        speed_nav = _compile_convex_polygons_from_rects(
            rects=[
                (NAV_SURF_GROUND, 0,  10, 10, 30, 50.0),  # Poly 1: West shore
                (NAV_SURF_WATER,  10, 15, 30, 30, 50.0),  # Poly 2: Lake (direct middle)
                (NAV_SURF_GROUND, 10, 0,  30, 15, 50.0),  # Poly 3: Dry land bridge (north)
                (NAV_SURF_GROUND, 30, 10, 40, 30, 50.0),  # Poly 4: East shore
            ],
            gw=40,
            gh=40,
            bounds=(0, 1000.0, 0.0, 1000.0, 0.0),
        )
        # Epic mount (14 yds/s land vs 4.72 yds/s swim) MUST take dry land bridge (y <= 38%)
        mount_res = solve_convex_poly_path_py(speed_nav, 12.0, 55.0, 88.0, 55.0, land_speed=14.0, water_speed=4.72)
        # Fast swimmer / Aquatic Form (7 yds/s land vs 10.5 yds/s swim) MUST swim straight across lake (y > 40%)
        swim_res = solve_convex_poly_path_py(speed_nav, 12.0, 55.0, 88.0, 55.0, land_speed=7.0, water_speed=10.5)
        if not mount_res or not any(wp[1] <= 40.0 for wp in mount_res[0]):
            failures.append(f"Mounted rider failed to detour onto dry land bridge around water: {mount_res}")
        if not swim_res or any(wp[1] < 40.0 for wp in swim_res[0]):
            failures.append(f"Fast swimmer failed to cut straight across water polygon: {swim_res}")

        # Test 4: Indoor No-Mount Penalty (mounted rider detours outdoors; unmounted cuts through indoor cave!)
        indoor_nav = _compile_convex_polygons_from_rects(
            rects=[
                (NAV_SURF_GROUND, 0,  10, 10, 30, 50.0),  # West outdoor
                (NAV_SURF_INDOOR, 10, 15, 30, 30, 50.0),  # Direct indoor tunnel / cave (NO MOUNT!)
                (NAV_SURF_GROUND, 10, 0,  30, 15, 50.0),  # Northern outdoor road bypass
                (NAV_SURF_GROUND, 30, 10, 40, 30, 50.0),  # East outdoor
            ],
            gw=40,
            gh=40,
            bounds=(0, 1000.0, 0.0, 1000.0, 0.0),
        )
        m_ind = solve_convex_poly_path_py(indoor_nav, 12.0, 55.0, 88.0, 55.0, land_speed=14.0, indoor_speed=7.0)
        f_ind = solve_convex_poly_path_py(indoor_nav, 12.0, 55.0, 88.0, 55.0, land_speed=7.0, indoor_speed=7.0)
        if not m_ind or not any(wp[1] <= 42.0 for wp in m_ind[0]):
            failures.append(f"Mounted rider failed to detour outdoors around no-mount indoor tunnel: {m_ind}")
        if not f_ind or any(wp[1] < 38.0 for wp in f_ind[0]):
            failures.append(f"Unmounted runner failed to cut straight through indoor tunnel: {f_ind}")

        # Test 5: Multi-Story 3D Building (overlapping 1st Floor z=50 & 2nd Floor z=58 connected ONLY by East Switchback Stairs z=50->54->58)
        b_bounds = (0, 1000.0, 0.0, 1000.0, 0.0)
        # Note: in world coords: mx = (1000 - wy)/10, my = (1000 - wx)/10 -> wy = 1000 - mx*10, wx = 1000 - my*10
        def _quad3d(pts_xyz):
            return [(1000.0 - py * 10.0, 1000.0 - px * 10.0, pz) for (px, py, pz) in pts_xyz]
        multi_raw = [
            # 1st floor (covered by 2nd floor -> auto-flagged NAV_SURF_INDOOR!)
            (NAV_SURF_GROUND, 50.0, _quad3d([(10, 20, 50.0), (60, 20, 50.0), (60, 50, 50.0), (10, 50, 50.0)])),
            # Lower stair flight going east from x=60 (z=50) to east landing x=80 (z=54)
            (NAV_SURF_INDOOR, 52.0, _quad3d([(60, 20, 50.0), (80, 20, 54.0), (80, 50, 54.0), (60, 50, 50.0)])),
            # East landing at x=80..95, y=20..80 (z=54) with explicit midpoint vertex (80,50,54)
            (NAV_SURF_INDOOR, 54.0, _quad3d([(80, 20, 54.0), (95, 20, 54.0), (95, 80, 54.0), (80, 80, 54.0), (80, 50, 54.0)])),
            # Upper stair flight going west from east landing x=80 (z=54) up to 2nd floor x=60 (z=58)
            (NAV_SURF_INDOOR, 56.0, _quad3d([(60, 50, 58.0), (80, 50, 54.0), (80, 80, 54.0), (60, 80, 58.0)])),
            # 2nd floor directly above 1st floor! (x=10..60, y=20..80, z=58) with explicit vertex (60,50,58)
            (NAV_SURF_INDOOR, 58.0, _quad3d([(10, 20, 58.0), (60, 20, 58.0), (60, 50, 58.0), (60, 80, 58.0), (10, 80, 58.0)])),
        ]
        multi_nav = build_zone_navmesh_from_mmtile_polys("Stormwind Tower Test", b_bounds, multi_raw)
        if not multi_nav:
            failures.append("build_zone_navmesh_from_mmtile_polys failed on 2-story building test")
        else:
            # 1st floor (covered by 2nd floor) MUST be auto-flagged NAV_SURF_INDOOR!
            if multi_nav["p"][0][0] != NAV_SURF_INDOOR:
                failures.append(f"Covered 1st floor was not auto-flagged NAV_SURF_INDOOR (got {multi_nav['p'][0][0]})")
            # Routing (20,35,z=50) -> (20,35,z=58) MUST climb via eastern stairs (x >= 55%) and NOT teleport vertically!
            climb = solve_convex_poly_path_py(multi_nav, 20.0, 35.0, 20.0, 35.0, start_z=50.0, dest_z=58.0)
            if not climb or not any(wp[0] >= 55.0 for wp in climb[0]):
                failures.append(f"Multi-story building path teleported through ceiling instead of taking stairs: {climb}")

        # Test 5b: One-way cliff drop-offs + HP survival + Deathskip (>= 15 min saved, default OFF)
        cliff_nav2 = _compile_convex_polygons_from_rects(
            rects=[
                (NAV_SURF_GROUND, 0,  20, 15, 40, 100.0),  # 1: High plateau (z=100, my=50..100)
                (NAV_SURF_GROUND, 15, 20, 40, 40, 68.0),   # 2: Lower valley (z=68 -> 32yd one-way drop!)
                (NAV_SURF_GROUND, 0,  12, 8,  20, 96.0),   # 3: Ramp entrance at plateau top (my=30..50)
                (NAV_SURF_GROUND, 0,  0,  10, 12, 92.0),   # 4: Ramp A (my=0..30)
                (NAV_SURF_GROUND, 10, 0,  18, 12, 86.0),   # 5: Ramp B
                (NAV_SURF_GROUND, 18, 0,  26, 12, 80.0),   # 6: Ramp C
                (NAV_SURF_GROUND, 26, 0,  33, 12, 74.0),   # 7: Ramp D
                (NAV_SURF_GROUND, 33, 0,  40, 12, 70.0),   # 8: Ramp E
                (NAV_SURF_GROUND, 33, 12, 40, 20, 69.0),   # 9: Ramp exit into lower valley (my=30..50)
            ],
            gw=40,
            gh=40,
            bounds=(0, 1000.0, 0.0, 1000.0, 0.0),
        )
        # Full HP going down (West -> East): takes direct one-way cliff drop (stays my >= 50)
        jump_down = solve_convex_poly_path_py(cliff_nav2, 15.0, 75.0, 65.0, 75.0, hp_pct=100.0)
        if not jump_down or any(wp[1] < 48.0 for wp in jump_down[0]):
            failures.append(f"Full-HP player failed to take survivable one-way cliff drop-off: {jump_down}")
        # Low HP (45%) going down (38% dmg leaves only 7% < 22% safety buffer): MUST refuse cliff drop and use north ramp!
        low_hp_down = solve_convex_poly_path_py(cliff_nav2, 15.0, 75.0, 65.0, 75.0, hp_pct=45.0)
        if not low_hp_down or not any(wp[1] < 35.0 for wp in low_hp_down[0]):
            failures.append(f"Low-HP player took unsafe cliff drop instead of safe ramp: {low_hp_down}")
        # Going UP (East -> West): MUST climb via north ramp and NEVER walk up the 32yd cliff!
        climb_up = solve_convex_poly_path_py(cliff_nav2, 65.0, 75.0, 15.0, 75.0, hp_pct=100.0)
        if not climb_up or not any(wp[1] < 35.0 for wp in climb_up[0]):
            failures.append(f"Path failed to detour via ramp when climbing UP a one-way cliff: {climb_up}")

        # Lethal 80yd deathskip cliff test: OFF by default, and ON only when saving >= 900s!
        ds_nav = _compile_convex_polygons_from_rects(
            rects=[
                (NAV_SURF_GROUND, 0,  20, 20, 40, 120.0),  # High cliff (z=120)
                (NAV_SURF_GROUND, 20, 20, 40, 40, 40.0),   # Deep gorge (z=40 -> 80yd lethal cliff, dir=2)
            ],
            gw=40,
            gh=40,
            bounds=(0, 1000.0, 0.0, 1000.0, 0.0),
        )
        ds_off = solve_convex_poly_path_py(ds_nav, 20.0, 75.0, 80.0, 75.0, allow_deathskip=False)
        ds_on = solve_convex_poly_path_py(ds_nav, 20.0, 75.0, 80.0, 75.0, allow_deathskip=True)
        if ds_off is not None:
            failures.append(f"Lethal deathskip cliff was used even though allow_deathskip=False: {ds_off}")
        if ds_on is None:
            failures.append("Lethal deathskip cliff failed when allow_deathskip=True and no normal route exists")

        # Verify Lua emitter + Jenkins96 hash + BLTE zlib decode
        with tempfile.TemporaryDirectory() as tmpd:
            out_lua = Path(tmpd) / "NavMesh.lua"
            nbytes = write_navmesh_lua_file(out_lua, {"Elwynn Forest": compiled}, "self-test-adt", "2026-01-01T00:00:00Z")
            lua_txt = out_lua.read_text(encoding="utf-8")
            if nbytes < 100 or "_G.PluribusExtractedNavMesh" not in lua_txt or 'format = "convex_poly"' not in lua_txt:
                failures.append("Generated Convex Polygon NavMesh.lua missing expected Lua exports")

        z_payload = b"N" + b"hello"
        blte_raw = b"BLTE" + struct.pack(">I", 0) + z_payload
        if decode_blte(blte_raw) != b"hello":
            failures.append("BLTE uncompressed decode self-test failed")
        z_comp = b"Z" + zlib.compress(b"warcraft-forever-navmesh")
        blte_z = b"BLTE" + struct.pack(">I", 0) + z_comp
        if decode_blte(blte_z) != b"warcraft-forever-navmesh":
            failures.append("BLTE zlib decode self-test failed")
        if jenkins96_hash("world/maps/azeroth/azeroth_31_49.adt") == 0:
            failures.append("Jenkins96 hash returned 0")

    # Test 6: Integrated GearJudge Set-Bonus & Level-Aware Simulator self-test
    if str(SCRIPT_DIR) not in sys.path:
        sys.path.insert(0, str(SCRIPT_DIR))
    try:
        import gear_simulator as _gs
        failures.extend(_gs.run_gear_sim_self_test())
    except Exception as exc:
        failures.append(f"GearSim self-test crashed: {exc}")

    # Test 7: Offline 1-60 Leveling + Profession (1-300 + Cooking/Fishing/First Aid + Recipes) Guide compiler self-test
    try:
        import leveling_guide_builder as _lgb
        failures.extend(_lgb.run_leveling_guides_self_test())
    except Exception as exc:
        failures.append(f"LevelingGuides self-test crashed: {exc}")

    # Test 8: In-Game DataDump Importer (SavedVariables PluribusCore.lua + JSON) self-test
    try:
        import datadump_importer as _ddi
        failures.extend(_ddi.run_datadump_self_test())
    except Exception as exc:
        failures.append(f"DataDump importer self-test crashed: {exc}")

    # Test 9: Python Universal DBM Ability & Alert Compiler (All Mobs + Urgency/Sound + No Unreleased Raids)
    try:
        import dbm_builder as _dbmb
        failures.extend(_dbmb.run_dbm_self_test())
    except Exception as exc:
        failures.append(f"DBM builder self-test crashed: {exc}")

    if failures:
        for line in failures:
            sys.stderr.write("[SELF-TEST FAIL] " + line + "\n")
        return 1
    print(
        f"[PluribusDB] Self-test PASSED: {len(must_reject)} Classic-Era/SoD/TBC leaks blocked, "
        f"{len(must_allow)} Warcraft Forever entries accepted, 3D Convex Polygon NavMesh (Indoor No-Mount, "
        f"Multi-Story Stairs, Human Portal Margin), GearJudge Set-Bonus/Level Simulator, WoW-Pro 1-60 Leveling/Profession "
        f"Guides (Schlafsack + Checkpoints + AH-Boosts), DataDump Importer & Universal DBM Ability Builder verified (TOC {FOREVER_INTERFACE_TOC}).",
        flush=True,
    )
    return 0


def main(argv: Optional[Sequence[str]] = None) -> int:
    configure_console()

    parser = argparse.ArgumentParser(
        description=(
            "Build the PluribusDB addon & Warcraft Forever Convex Polygon NavMesh (1.60.1 / TOC 16001) "
            "with strict protection against accidental Classic Era / SoD / TBC data leaks."
        )
    )
    parser.add_argument("--out", type=Path, default=None, help="Output PluribusDB addon directory (default: auto <WoW Forever>/Interface/AddOns/PluribusDB or <repo>/PluribusDB)")
    parser.add_argument("--cache", type=Path, default=DEFAULT_CACHE_DIR, help="Cache directory for downloaded datasets")
    parser.add_argument("--wow-dir", type=Path, default=None, help="Path to your local Warcraft Forever folder (auto-detected if omitted)")
    parser.add_argument("--maps-dir", type=Path, default=None, help="Optional directory containing extracted .adt, .map, or .mmtile map files")
    parser.add_argument("--nav-out", type=Path, default=None, help="Optional extra Lua output file path (e.g. PluribusNavigation/Data/ExtractedNavMesh.lua)")
    parser.add_argument("--nav-only", action="store_true", help="Only extract Warcraft Forever map data and write the Convex Polygon Lua NavMesh (skip DB/Wowhead downloads)")
    parser.add_argument("--skip-nav", action="store_true", help="Skip NavMesh extraction during the full one-command run")
    parser.add_argument("--nav-grid-size", type=int, default=96, help="Internal terrain sampling resolution before convex polygon decomposition (default: 96, range: 32..160)")
    parser.add_argument("--nav-max-slope", type=float, default=50.0, help="Maximum walkable terrain slope in degrees (default: 50.0)")
    parser.add_argument("--nav-zones", type=str, default="", help="Optional comma-separated Classic zone filter for NavMesh extraction (e.g. 'Elwynn Forest,Westfall')")
    parser.add_argument("--listfile", type=Path, default=None, help="Optional local WoW CASC community-listfile.csv path for FileDataID resolution")
    parser.add_argument("--forever-db2-dir", type=Path, default=None, help="Directory with exported Warcraft Forever 1.60.1 DB2 CSVs (ItemSparse.csv, SpellName.csv, QuestV2.csv, Creature.csv, GameObjects.csv)")
    parser.add_argument("--forever-build", type=str, default="", help="Explicit Warcraft Forever 1.60.* build version for wago.tools (e.g. 1.60.1.71139)")
    parser.add_argument("--locale", type=str, default="deDE", choices=["deDE", "enUS"], help="Preferred language for baseline datasets (default: deDE)")
    parser.add_argument("--seed-only", action="store_true", help="Offline mode: build immediately from the curated Warcraft Forever seed only")
    parser.add_argument("--allow-classic-base", action="store_true", help="Opt-in: allow downloading shared 1-60 baseline tables if no 1.60.* DB2 is available (still strictly filters out SoD, Chronoboon, Hardcore & TBC/WotLK)")
    parser.add_argument("--refresh", action="store_true", help="Force re-download and full rebuild even when cached files/stages are unchanged")
    parser.add_argument("--no-auto-install", action="store_true", help="Disable automatic pip installation of missing helper Python packages (certifi / GPU PyTorch)")
    parser.add_argument("--no-cleanup", action="store_true", help="Disable automatic cleanup of stale cache files, legacy artifacts, and orphaned Data/*.lua files")
    parser.add_argument("--wowhead-enrich", action="store_true", help="Opt-in live Wowhead tooltip enrichment (requires --allow-classic-base; filters out SoD/TBC IDs)")
    parser.add_argument("--items", type=str, default="", help="Extra item IDs or ranges to fetch live (requires --allow-classic-base)")
    parser.add_argument("--quests", type=str, default="", help="Extra quest IDs or ranges to fetch live (requires --allow-classic-base)")
    parser.add_argument("--npcs", type=str, default="", help="Extra NPC IDs or ranges to fetch live (requires --allow-classic-base)")
    parser.add_argument("--objects", type=str, default="", help="Extra gathering object IDs or ranges to fetch live (requires --allow-classic-base)")
    parser.add_argument("--spells", type=str, default="", help="Extra spell IDs or ranges to fetch live (requires --allow-classic-base)")
    parser.add_argument("--delay", type=float, default=0.35, help="Polite delay in seconds between live tooltip requests (default: 0.35)")
    parser.add_argument("--timeout", type=float, default=15.0, help="HTTP timeout in seconds (default: 15.0)")
    parser.add_argument("--retries", type=int, default=1, help="Retries per failed tooltip request (default: 1)")
    parser.add_argument("--max-errors", type=int, default=5, help="Abort live enrichment after N consecutive errors (default: 5)")
    parser.add_argument("--max-per-category", type=int, default=200, help="Max IDs per category for --wowhead-enrich")
    parser.add_argument("--ipv4", action="store_true", help="Force IPv4 DNS resolution")
    parser.add_argument("--no-proxy", action="store_true", help="Bypass system/Windows auto-proxy settings")
    parser.add_argument("--skip-preflight", action="store_true", help="Skip preflight check during live tooltip enrichment")
    parser.add_argument("--sim-gear", action="store_true", help="Run GPU/CPU GearJudge simulation (now enabled by default in full one-command runs unless --skip-sim)")
    parser.add_argument("--skip-sim", action="store_true", help="Skip GearJudge simulation during the full one-command run")
    parser.add_argument("--sim-only", action="store_true", help="Only run the GearJudge simulation and write Data/GearSimRankings.lua (skip DB/NavMesh downloads)")
    parser.add_argument("--sim-levels", type=str, default="10,15,20,25,30,35,40,45,50,55,60", help="Comma-separated levels or range for GearJudge simulation (e.g. '10,15,20,...,60' or '1-60')")
    parser.add_argument("--sim-beam", type=int, default=25000, help="GPU Beam Search width for GearJudge simulation (default: 25000; auto-scaled on CPU)")
    parser.add_argument("--sim-candidates", type=int, default=18, help="Diverse candidates per slot for GearJudge simulation (default: 18)")
    parser.add_argument("--forever-cache", type=Path, default=None, help="Path to local Forever_Cache.json for full-item GearJudge simulation (auto-downloaded unless --seed-only)")
    parser.add_argument("--sim-json-out", type=Path, default=None, help="Optional JSON export path for GearJudge simulation results")
    parser.add_argument("--build-guides", action="store_true", help="Compile optimal 1-60 WoW-Pro Leveling + Profession Guides into Data/LevelingGuides.lua")
    parser.add_argument("--guides-only", action="store_true", help="Only compile the WoW-Pro 1-60 Leveling & Profession Guides and write Data/LevelingGuides.lua")
    parser.add_argument("--wowpro-out", type=Path, default=None, help="Optional directory to also export standalone WoWPro_Leveling .lua guide files")
    parser.add_argument("--build-dbm", action="store_true", help="Compile universal all-mob DBM warnings & sound urgency database into Data/DBMAbilities.lua (strictly Forever-only, no unreleased raids)")
    parser.add_argument("--dbm-only", action="store_true", help="Only compile Data/DBMAbilities.lua (optionally merging --import-dump mob casts)")
    parser.add_argument("--import-dump", type=Path, action="append", default=[], help="Import one or more in-game Pluribus DataDumps (auto-discovers WTF/Account/*/SavedVariables/PluribusCore.lua if Warcraft Forever is found)")
    parser.add_argument("--self-test", action="store_true", help="Run built-in Forever filter + 3D Convex NavMesh + GearJudge Simulator + WoW-Pro Guides + DataDump Importer + Universal DBM self-test and exit")
    parser.add_argument("--verbose", action="store_true", help="Print a separate progress line for every entity")
    parser.add_argument("--quiet", action="store_true", help="Suppress progress updates and print only the final summary")
    args = parser.parse_args(argv)

    if args.self_test:
        return run_self_test()

    def _parse_sim_levels(spec: str) -> List[int]:
        out: List[int] = []
        for part in (spec or "").split(","):
            part = part.strip()
            if "-" in part:
                a, b = part.split("-", 1)
                if a.isdigit() and b.isdigit():
                    out.extend(range(max(1, int(a)), min(60, int(b)) + 1))
            elif part.isdigit():
                out.append(max(1, min(60, int(part))))
        return sorted(set(out)) or [10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60]

    run_start = time.monotonic()
    reporter = ProgressReporter(verbose=args.verbose, quiet=args.quiet)
    reporter.log(f"[PluribusDB] Builder v{SCRIPT_VERSION} (Warcraft Forever 1.60.1 / TOC {FOREVER_INTERFACE_TOC}) starting...")

    sm = _load_sync_manager()
    sync_state = sm.SyncState(args.cache)

    # 1) Auto-install helpful Python packages (certifi + GPU PyTorch when a GPU is detected)
    want_gpu_pkg = (not args.skip_sim) and (not args.nav_only) and (not args.guides_only) and (not args.dbm_only)
    sm.ensure_python_packages(
        auto_install=(not args.no_auto_install and not args.seed_only),
        install_gpu_torch=want_gpu_pkg,
        log_fn=reporter.log,
    )

    # 2) Auto-detect local Warcraft Forever installation & always output into PluribusDB
    wow_dir: Optional[Path] = None
    if args.wow_dir is not None:
        wow_dir = sm.detect_wow_forever_dir(explicit_dir=args.wow_dir, script_dir=SCRIPT_DIR)
        if wow_dir is None or not wow_dir.exists():
            reporter.warn(f"[AutoDetect] Angegebener --wow-dir Pfad existiert nicht: {args.wow_dir}")
            wow_dir = args.wow_dir
        else:
            reporter.log(f"[AutoDetect] Nutze Warcraft Forever Pfad: {wow_dir}")
    else:
        wow_dir = sm.detect_wow_forever_dir(explicit_dir=None, script_dir=SCRIPT_DIR)
        if wow_dir is not None:
            reporter.log(f"[AutoDetect] Warcraft Forever automatisch gefunden: {wow_dir}")
        elif not args.seed_only:
            reporter.log("[AutoDetect] Keine lokale Warcraft Forever Installation gefunden (nutze --wow-dir <Pfad> fuer NavMesh & Direkt-Output).")

    out_dir = sm.resolve_pluribus_db_out_dir(args.out, wow_dir, REPO_ROOT)
    args.out = out_dir
    reporter.log(f"[PluribusDB] Ziel-Addon-Ordner: {out_dir}")

    # 3) Auto-discover SavedVariables/PluribusCore.lua DataDumps (unless pure offline --seed-only)
    if args.seed_only:
        discovered_dumps = [p for p in args.import_dump if p.exists()]
    else:
        discovered_dumps = sm.discover_saved_dumps(wow_dir=wow_dir, explicit_dumps=args.import_dump)
        auto_cnt = max(0, len(discovered_dumps) - len(args.import_dump))
        if auto_cnt > 0:
            reporter.log(f"[AutoDetect] {auto_cnt} In-Game DataDump(s) in WTF/SavedVariables automatisch gefunden.")

    # 4) Clean up stale cache files, leftover .part/.tmp, legacy PluribusWowheadDB & orphaned Data/*.lua
    if not args.no_cleanup:
        sm.cleanup_stale_data(
            cache_dir=args.cache,
            out_dir=out_dir,
            script_dir=SCRIPT_DIR,
            log_fn=reporter.log,
        )

    # 4b) Auto-detect generator script changes -> automatically trigger full rebuild (--refresh)!
    scripts_sig = sm.compute_scripts_signature(SCRIPT_DIR)
    prev_scripts_sig = sync_state.data.get("last_scripts_sig")
    if prev_scripts_sig and prev_scripts_sig != scripts_sig and not args.refresh:
        reporter.log(
            "[AutoRebuild] Generator-Skripte wurden geändert — starte automatischen Komplett-Rebuild (--refresh)!"
        )
        args.refresh = True

    if args.ipv4:
        enable_ipv4_only()
        reporter.log("[PluribusDB] IPv4-only DNS mode enabled.")

    socket.setdefaulttimeout(args.timeout)
    opener = build_url_opener(no_proxy=args.no_proxy)

    # Fast path: --dbm-only compiles Data/DBMAbilities.lua immediately
    if args.dbm_only:
        if str(SCRIPT_DIR) not in sys.path:
            sys.path.insert(0, str(SCRIPT_DIR))
        import dbm_builder as _dbmb
        _di, _dq, _dn, _do, _ds = {}, {}, {}, {}, {}
        merge_seed_overlay(_di, _dq, _dn, _do, _ds)
        dump_enrichment_dbm: Optional[Dict[str, Any]] = None
        if discovered_dumps:
            import datadump_importer as _ddi
            dsum, dump_enrichment_dbm = _ddi.merge_dumps_into_db(discovered_dumps, _di, _dq, _dn, _do, _ds, is_forbidden_fn=is_forbidden_entity)
            reporter.log(
                f"[DataDump] Processed {dsum['files']} dump file(s): +{dsum['mob_abilities']} mob ability observations."
            )
        dbm_data = _dbmb.build_dbm_dataset(spells=_ds, npcs=_dn, dump_data=dump_enrichment_dbm)
        out_lua = out_dir / "Data" / "DBMAbilities.lua"
        nbytes = _dbmb.write_dbm_lua_file(out_lua, dbm_data)
        st = dbm_data.get("stats") or {}
        elapsed_dbm = time.monotonic() - run_start
        print(
            f"[PluribusDBM] Generated {out_lua} in {format_duration(elapsed_dbm)}: "
            f"{st.get('universalRules', 0):,} universal mob spell rules, {st.get('spellIdRules', 0):,} spell-ID rules, "
            f"{st.get('dungeonBosses', 0):,} Forever dungeon bosses, {st.get('learnedMobs', 0):,} DataDump mobs ({format_bytes(nbytes)}).",
            flush=True,
        )
        return 0

    # Fast path: --guides-only compiles Data/LevelingGuides.lua immediately
    if args.guides_only:
        if str(SCRIPT_DIR) not in sys.path:
            sys.path.insert(0, str(SCRIPT_DIR))
        import leveling_guide_builder as _lgb
        dump_enrichment_lg: Optional[Dict[str, Any]] = None
        if discovered_dumps:
            import datadump_importer as _ddi
            _di, _dq, _dn, _do, _ds = {}, {}, {}, {}, {}
            dsum, dump_enrichment_lg = _ddi.merge_dumps_into_db(discovered_dumps, _di, _dq, _dn, _do, _ds, is_forbidden_fn=is_forbidden_entity)
            reporter.log(
                f"[DataDump] Processed {dsum['files']} dump file(s): "
                f"+{dsum['vendor_recipes']} vendor recipes, +{dsum['drops_merged']} loot drops."
            )
        guides_data = _lgb.build_leveling_guides_dataset(dump_data=dump_enrichment_lg)
        out_lua = out_dir / "Data" / "LevelingGuides.lua"
        nbytes = _lgb.write_leveling_guides_lua(out_lua, guides_data)
        reporter.log(
            f"  [write] {out_lua} ({len(guides_data.get('starts', {})):,} starts, "
            f"{len(guides_data.get('wowproModules', {})):,} WoW-Pro modules, {format_bytes(nbytes)})"
        )
        if args.wowpro_out is not None:
            wp_cnt = _lgb.export_wowpro_standalone_guides(args.wowpro_out, guides_data)
            reporter.log(f"  [write] {args.wowpro_out} ({wp_cnt} standalone WoW-Pro .lua files)")
        elapsed_lg = time.monotonic() - run_start
        print(
            f"[PluribusLevelingGuides] Generated WoW-Pro compatible {out_lua} in {format_duration(elapsed_lg)}: "
            f"{len(guides_data.get('starts', {})):,} starting zones, {len(guides_data.get('classQuests', {})):,} classes, "
            f"{len(guides_data.get('professions', {})):,} primary professions + Cooking/Fishing/First Aid 1-300 + Schlafsack + Checkpoints + AH-Boosts.",
            flush=True,
        )
        return 0

    # Fast path: --sim-only checks Forever_Cache.json freshness and writes Data/GearSimRankings.lua
    if args.sim_only:
        if str(SCRIPT_DIR) not in sys.path:
            sys.path.insert(0, str(SCRIPT_DIR))
        import gear_simulator as _gs
        sim_lvls = _parse_sim_levels(args.sim_levels)
        cache_file = args.forever_cache or (args.cache / "Forever_Cache.json")
        out_lua = out_dir / "Data" / "GearSimRankings.lua"
        _, _, cache_hash = _gs.ensure_forever_cache(
            cache_path=cache_file,
            allow_download=not args.seed_only,
            force_refresh=args.refresh,
            sync_state=sync_state,
            opener=opener,
            log_fn=reporter.log,
        )
        sim_fp = sm.compute_stage_fingerprint({
            "stage": "gearsim",
            "ver": SCRIPT_VERSION,
            "scripts_sig": scripts_sig,
            "cache_hash": cache_hash,
            "levels": sim_lvls,
            "beam": args.sim_beam,
            "candidates": args.sim_candidates,
        })
        if not args.refresh and args.sim_json_out is None and sync_state.is_stage_up_to_date("gearsim", sim_fp, [out_lua]):
            print(
                f"[PluribusGearSim] Aktuell ({out_lua}): Forever_Cache.json & Simulation unverändert — übersprungen (--refresh zum Erzwingen).",
                flush=True,
            )
            return 0
        sim_data = _gs.simulate_all_profiles(
            levels=sim_lvls,
            cache_path=cache_file,
            allow_download=False,
            beam_width=args.sim_beam,
            candidates_per_slot=args.sim_candidates,
            log_fn=reporter.log,
            force_refresh=args.refresh,
            sync_state=sync_state,
            opener=opener,
        )
        nbytes = _gs.write_gearsim_lua_file(out_lua, sim_data)
        sync_state.mark_stage_complete("gearsim", sim_fp, [out_lua])
        reporter.log(f"  [write] {out_lua} ({len(sim_data.get('profiles', {})):,} profiles, {format_bytes(nbytes)})")
        if args.sim_json_out is not None:
            args.sim_json_out.parent.mkdir(parents=True, exist_ok=True)
            args.sim_json_out.write_text(json.dumps(sim_data, indent=2, ensure_ascii=False), encoding="utf-8")
            reporter.log(f"  [write] {args.sim_json_out}")
        elapsed_sim = time.monotonic() - run_start
        print(
            f"[PluribusGearSim] Generated {out_lua} ({sim_data.get('backend')}) in {format_duration(elapsed_sim)}: "
            f"{len(sim_data.get('profiles', {})):,} profiles, {sim_data.get('pool_size', 0):,} pool items "
            f"({len(sim_data.get('items', {})):,} ranked), {sim_data.get('sets_parsed', 0):,} sets parsed "
            f"({len(sim_data.get('sets', {})):,} exported), {sim_data.get('evaluations', 0):,} combinations evaluated.",
            flush=True,
        )
        return 0

    # Warcraft Forever Map Data -> Lua Convex Polygon NavMesh Extraction (auto when WoW Forever detected)
    navmesh: Dict[str, Dict[str, Any]] = {}
    nav_source = "none"
    nav_fp: Optional[str] = None
    nav_up_to_date = False
    nav_zone_filter = [z.strip() for z in args.nav_zones.split(",") if z.strip()] if args.nav_zones else None
    nav_out_file = out_dir / "Data" / "NavMesh.lua"

    if (wow_dir is not None or args.maps_dir is not None) and not args.skip_nav:
        maps_sig = sm.compute_wow_maps_signature(wow_dir, args.maps_dir)
        nav_fp = sm.compute_stage_fingerprint({
            "stage": "navmesh",
            "ver": SCRIPT_VERSION,
            "scripts_sig": scripts_sig,
            "maps_sig": maps_sig,
            "grid": args.nav_grid_size,
            "slope": args.nav_max_slope,
            "zones": nav_zone_filter or [],
        })
        if not args.refresh and args.nav_out is None and sync_state.is_stage_up_to_date("navmesh", nav_fp, [nav_out_file]):
            nav_up_to_date = True
            reporter.log("[NavMesh] Aktuell (Kartendateien & NavMesh.lua unverändert — übersprungen; --refresh zum Erzwingen).")
        else:
            navmesh, nav_source = extract_forever_navmesh(
                wow_dir=wow_dir,
                maps_dir=args.maps_dir,
                cache_dir=args.cache,
                grid_size=args.nav_grid_size,
                max_slope_deg=args.nav_max_slope,
                zone_filter=nav_zone_filter,
                listfile_path=args.listfile,
                forever_db2_dir=args.forever_db2_dir,
                opener=opener,
                timeout=args.timeout,
                reporter=reporter,
            )
    elif args.nav_only:
        reporter.warn(
            "[NavMesh] WARNUNG: --nav-only erfordert eine gefundene Warcraft Forever Installation "
            "oder --wow-dir <Pfad> / --maps-dir <Ordner>. Kein NavMesh erzeugt!"
        )
        return 2

    generated_iso = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

    # Fast path: --nav-only writes Data/NavMesh.lua ONLY if extraction succeeded (NEVER writes an empty NavMesh!)
    if args.nav_only:
        if nav_up_to_date:
            print(f"[PluribusNavMesh] Aktuell ({nav_out_file}): unverändert — übersprungen (--refresh zum Erzwingen).", flush=True)
            return 0
        if not navmesh:
            reporter.warn("[PluribusNavMesh] Abgebrochen: Es konnten keine Kartendateien gelesen werden — KEIN leeres NavMesh geschrieben!")
            return 1
        nav_targets: List[Path] = [nav_out_file]
        if args.nav_out is not None:
            nav_targets.append(args.nav_out)
        elif (REPO_ROOT / "PluribusNavigation" / "PluribusNavigation.toc").is_file():
            nav_targets.append(REPO_ROOT / "PluribusNavigation" / "Data" / "ExtractedNavMesh.lua")

        for tgt in dict.fromkeys(nav_targets):
            nbytes = write_navmesh_lua_file(
                tgt, navmesh, source_label=nav_source, generated_iso=generated_iso, max_slope_deg=args.nav_max_slope,
            )
            reporter.log(f"  [write] {tgt} ({len(navmesh):,} zones, {format_bytes(nbytes)})")

        if nav_fp is not None:
            sync_state.mark_stage_complete("navmesh", nav_fp, [nav_out_file])

        elapsed_nav = time.monotonic() - run_start
        total_polys = sum(len(z["p"]) for z in navmesh.values())
        total_portals = sum(len(z["a"]) for z in navmesh.values())
        print(
            f"[PluribusNavMesh] Generated Convex Polygon Lua NavMesh ({nav_source}) in {format_duration(elapsed_nav)}: "
            f"{len(navmesh):,} Classic zones, {total_polys:,} convex polygons, {total_portals:,} portals.",
            flush=True,
        )
        return 0

    items: Dict[int, Dict[str, Any]] = {}
    quests: Dict[int, Dict[str, Any]] = {}
    npcs: Dict[int, Dict[str, Any]] = {}
    objects: Dict[int, Dict[str, Any]] = {}
    spells: Dict[int, Dict[str, Any]] = {}

    source_mode = "forever-seed"
    interrupted = False
    aborted_reason: Optional[str] = None
    got_bulk = False

    if args.seed_only:
        reporter.log(f"[PluribusDB] Mode: {source_mode} (offline seed only) | Output: {out_dir}")
    else:
        reporter.log(f"[PluribusDB] Cache: {args.cache} | Output: {out_dir} | Locale: {args.locale}")
        try:
            # 1) Local Warcraft Forever 1.60.1 DB2 CSV directory (highest priority, 100% pure Forever)
            if args.forever_db2_dir is not None:
                reporter.log(f"[Forever DB2] Loading local Forever DB2 exports from {args.forever_db2_dir}...")
                items, quests, npcs, objects, spells, got_bulk = build_forever_database_from_local_db2(
                    args.forever_db2_dir, reporter,
                )
                if got_bulk:
                    source_mode = "forever-local-db2"
                else:
                    reporter.warn(f"[Forever DB2] No valid DB2 CSV files found in {args.forever_db2_dir}.")

            # 2) Wago.tools Warcraft Forever 1.60.* live DB2 (NEVER Classic Era 1.15.*)
            if not got_bulk:
                forever_ver = args.forever_build.strip()
                if forever_ver and not forever_ver.startswith(FOREVER_VERSION_PREFIX):
                    reporter.warn(
                        f"[PluribusDB] Rejected --forever-build '{forever_ver}': "
                        f"only '{FOREVER_VERSION_PREFIX}*' builds are allowed to prevent Classic Era leaks!"
                    )
                    forever_ver = ""
                if not forever_ver:
                    forever_ver = resolve_forever_build(
                        args.cache / "bulk_forever", reporter,
                        timeout=args.timeout, opener=opener, force_refresh=args.refresh,
                    ) or ""
                if forever_ver:
                    reporter.log(f"[Forever Wago] Found Warcraft Forever build {forever_ver}!")
                    items, quests, npcs, objects, spells, got_bulk = build_forever_database_from_wago(
                        forever_ver, args.cache, reporter,
                        timeout=args.timeout, opener=opener, force_refresh=args.refresh,
                    )
                    if got_bulk:
                        source_mode = f"forever-wago-{forever_ver}"

            # 3) Explicit opt-in ONLY for strictly filtered 1-60 baseline (blocks accidental Classic Era pulls!)
            if not got_bulk:
                if args.allow_classic_base:
                    reporter.log(
                        "[PluribusDB] --allow-classic-base enabled: loading 1-60 baseline with STRICT "
                        "SoD / Chronoboon / Hardcore / TBC / WotLK exclusion filter (no Classic Era SpellName DB2)..."
                    )
                    items, quests, npcs, objects, spells, got_bulk = build_filtered_vanilla_baseline(
                        cache_dir=args.cache,
                        reporter=reporter,
                        timeout=args.timeout,
                        opener=opener,
                        force_refresh=args.refresh,
                        locale=args.locale,
                    )
                    if got_bulk:
                        source_mode = f"forever-filtered-base-{args.locale}"
                    else:
                        aborted_reason = "Filtered baseline mirrors unreachable"
                else:
                    reporter.log(
                        "[PluribusDB] Strict Forever Guard: No public 1.60.* DB2 mirror found on wago.tools. "
                        "Skipping Classic Era / SoD sources to prevent Classic data leaks!"
                    )

            # 4) Optional Wowhead live enrichment (strictly gated behind --allow-classic-base)
            extra_items = parse_id_list(args.items)
            extra_quests = parse_id_list(args.quests)
            extra_npcs = parse_id_list(args.npcs)
            extra_objects = parse_id_list(args.objects)
            extra_spells = parse_id_list(args.spells)
            want_wh = args.wowhead_enrich or any([extra_items, extra_quests, extra_npcs, extra_objects, extra_spells])

            if want_wh and not args.allow_classic_base:
                reporter.warn(
                    "[PluribusDB] Blocked live Wowhead Classic enrichment because --allow-classic-base was not set "
                    "(prevents Classic Era / SoD tooltips from entering Warcraft Forever DB)."
                )
            elif want_wh:
                plan: List[Tuple[str, List[int], Dict[int, Dict[str, Any]], Dict[int, Dict[str, Any]], Any]] = []
                if args.wowhead_enrich or extra_items:
                    plan.append(("item", [i for i in extra_items if not is_excluded_non_forever_entry("item", i, f"id{i}", from_classic_fallback=True)], items, SEED_ITEMS, parse_item_tooltip))
                if args.wowhead_enrich or extra_quests:
                    plan.append(("quest", [i for i in extra_quests if not is_excluded_non_forever_entry("quest", i, f"id{i}", from_classic_fallback=True)], quests, SEED_QUESTS, parse_quest_tooltip))
                if args.wowhead_enrich or extra_npcs:
                    plan.append(("npc", [i for i in extra_npcs if not is_excluded_non_forever_entry("npc", i, f"id{i}", from_classic_fallback=True)], npcs, SEED_NPCS, parse_npc_tooltip))
                if args.wowhead_enrich or extra_objects:
                    plan.append(("object", [i for i in extra_objects if not is_excluded_non_forever_entry("object", i, f"id{i}", from_classic_fallback=True)], objects, SEED_OBJECTS, parse_object_tooltip))
                if args.wowhead_enrich or extra_spells:
                    plan.append(("spell", [i for i in extra_spells if not is_excluded_non_forever_entry("spell", i, f"id{i}", from_classic_fallback=True)], spells, SEED_SPELLS, parse_spell_tooltip))

                can_fetch_wh = True
                if not args.skip_preflight:
                    reporter.log("[PluribusDB] Testing Wowhead tooltip connection (nether.wowhead.com)...")
                    ok, detail, probe_sec = preflight_check(
                        cache_dir=args.cache, timeout=min(args.timeout, 8.0), opener=opener, locale=args.locale,
                    )
                    if ok:
                        reporter.log(f"[PluribusDB] Wowhead OK in {format_duration(probe_sec)}: {detail}")
                    else:
                        can_fetch_wh = False
                        reporter.warn(f"[PluribusDB] Wowhead tooltip preflight failed ({detail}); skipping live enrichment.")

                if can_fetch_wh:
                    source_mode = f"{source_mode}+wowhead"
                    total_steps = len(plan)
                    for step_idx, (kind, extra_ids, base_map, seed_map, entity_parser) in enumerate(plan, start=1):
                        enriched = enrich_category(
                            kind=kind,
                            ids=extra_ids,
                            base_map=base_map,
                            seed_map=seed_map,
                            parser=entity_parser,
                            cache_dir=args.cache,
                            delay=args.delay,
                            max_items=args.max_per_category,
                            progress=reporter,
                            step_index=step_idx,
                            total_steps=total_steps,
                            timeout=min(args.timeout, 10.0),
                            retries=args.retries,
                            max_consecutive_errors=args.max_errors,
                            opener=opener,
                            locale=args.locale,
                        )
                        if kind == "item":
                            items = enriched
                        elif kind == "quest":
                            quests = enriched
                        elif kind == "npc":
                            npcs = enriched
                        elif kind == "object":
                            objects = enriched
                        elif kind == "spell":
                            spells = enriched
        except CircuitBreakerError as exc:
            aborted_reason = str(exc)
            reporter.warn(f"\n[PluribusDB] {exc}\n[PluribusDB] Saving database with all downloaded entries...")
        except KeyboardInterrupt:
            interrupted = True
            reporter.warn(
                "\n[PluribusDB] Interrupted by user (Ctrl+C). "
                "Downloaded files are cached; writing partial addon files..."
            )

    # Overlay curated Warcraft Forever seed entries so iconic 1-60 raid/attunement entries are always present
    merge_seed_overlay(items, quests, npcs, objects, spells)

    # Ingest any discovered/explicit in-game Pluribus DataDumps
    dump_enrichment: Optional[Dict[str, Any]] = None
    if discovered_dumps:
        if str(SCRIPT_DIR) not in sys.path:
            sys.path.insert(0, str(SCRIPT_DIR))
        import datadump_importer as _ddi
        dsum, dump_enrichment = _ddi.merge_dumps_into_db(
            discovered_dumps, items, quests, npcs, objects, spells, is_forbidden_fn=is_forbidden_entity
        )
        reporter.log(
            f"[DataDump] Merged {dsum['files']} dump file(s): +{dsum['items']} items, +{dsum['npcs']} NPCs, "
            f"+{dsum['quests']} quests, +{dsum['objects']} objects, +{dsum['spells']} spells, "
            f"+{dsum['vendor_recipes']} vendor recipes, +{dsum['drops_merged']} loot drops."
        )
        source_mode = f"{source_mode}+datadump"

    if navmesh or nav_up_to_date:
        source_mode = f"{source_mode}+navmesh"

    # GearJudge Simulation: runs by default in full 1-command mode unless --skip-sim (skips if cache & output unchanged!)
    gearsim_data: Optional[Dict[str, Any]] = None
    sim_fp: Optional[str] = None
    sim_out_file = out_dir / "Data" / "GearSimRankings.lua"
    want_sim = (not args.skip_sim) and (not args.seed_only or args.sim_gear or args.forever_cache is not None)
    if want_sim:
        if str(SCRIPT_DIR) not in sys.path:
            sys.path.insert(0, str(SCRIPT_DIR))
        import gear_simulator as _gs
        sim_lvls = _parse_sim_levels(args.sim_levels)
        cache_file = args.forever_cache or (args.cache / "Forever_Cache.json")
        _, _, cache_hash = _gs.ensure_forever_cache(
            cache_path=cache_file,
            allow_download=not args.seed_only,
            force_refresh=args.refresh,
            sync_state=sync_state,
            opener=opener,
            log_fn=reporter.log,
        )
        sim_fp = sm.compute_stage_fingerprint({
            "stage": "gearsim",
            "ver": SCRIPT_VERSION,
            "scripts_sig": scripts_sig,
            "cache_hash": cache_hash,
            "levels": sim_lvls,
            "beam": args.sim_beam,
            "candidates": args.sim_candidates,
        })
        if not args.refresh and args.sim_json_out is None and sync_state.is_stage_up_to_date("gearsim", sim_fp, [sim_out_file]):
            reporter.log("[GearSim] Aktuell (Forever_Cache.json & GearSimRankings.lua unverändert — Simulation übersprungen).")
            source_mode = f"{source_mode}+gearsim"
        else:
            gearsim_data = _gs.simulate_all_profiles(
                levels=sim_lvls,
                cache_path=cache_file,
                allow_download=False,
                beam_width=args.sim_beam,
                candidates_per_slot=args.sim_candidates,
                log_fn=reporter.log,
                force_refresh=args.refresh,
                sync_state=sync_state,
                opener=opener,
            )
            source_mode = f"{source_mode}+gearsim"
            if args.sim_json_out is not None:
                args.sim_json_out.parent.mkdir(parents=True, exist_ok=True)
                args.sim_json_out.write_text(json.dumps(gearsim_data, indent=2, ensure_ascii=False), encoding="utf-8")

    leveling_guides_data: Optional[Dict[str, Any]] = None
    if args.build_guides or True:
        if str(SCRIPT_DIR) not in sys.path:
            sys.path.insert(0, str(SCRIPT_DIR))
        import leveling_guide_builder as _lgb
        leveling_guides_data = _lgb.build_leveling_guides_dataset(dump_data=dump_enrichment)
        source_mode = f"{source_mode}+guides"
        if args.wowpro_out is not None:
            wp_cnt = _lgb.export_wowpro_standalone_guides(args.wowpro_out, leveling_guides_data)
            reporter.log(f"  [write] {args.wowpro_out} ({wp_cnt} standalone WoW-Pro .lua files)")

    dbm_data: Optional[Dict[str, Any]] = None
    if args.build_dbm or True:
        if str(SCRIPT_DIR) not in sys.path:
            sys.path.insert(0, str(SCRIPT_DIR))
        import dbm_builder as _dbmb
        dbm_data = _dbmb.build_dbm_dataset(spells=spells, npcs=npcs, dump_data=dump_enrichment)
        source_mode = f"{source_mode}+dbm"

    reporter.log(f"[PluribusDB] Writing Lua addon files to {out_dir}...")
    write_addon_files(
        out_dir=out_dir,
        items=items,
        quests=quests,
        npcs=npcs,
        objects=objects,
        spells=spells,
        source_mode=source_mode,
        reporter=reporter,
        navmesh=navmesh,
        nav_source=nav_source,
        nav_max_slope=args.nav_max_slope,
        gearsim_data=gearsim_data,
        leveling_guides_data=leveling_guides_data,
        dbm_data=dbm_data,
    )

    if navmesh and nav_fp is not None:
        sync_state.mark_stage_complete("navmesh", nav_fp, [nav_out_file])
    if gearsim_data is not None and sim_fp is not None:
        sync_state.mark_stage_complete("gearsim", sim_fp, [sim_out_file])
    if not interrupted:
        sync_state.data["last_scripts_sig"] = scripts_sig
        sync_state.save()

    if navmesh and args.nav_out is not None:
        nbytes = write_navmesh_lua_file(
            args.nav_out, navmesh, source_label=nav_source, generated_iso=generated_iso, max_slope_deg=args.nav_max_slope,
        )
        reporter.log(f"  [write] {args.nav_out} ({len(navmesh):,} zones, {format_bytes(nbytes)})")

    total = len(items) + len(quests) + len(npcs) + len(objects) + len(spells)
    elapsed_all = time.monotonic() - run_start
    if interrupted:
        status_tag = "Partial build saved"
    elif aborted_reason and not got_bulk:
        status_tag = "Fallback seed build saved"
    else:
        status_tag = "Generated"
    nav_summary = f", {len(navmesh):,} NavMesh zones ({nav_source})" if navmesh else (", NavMesh up-to-date" if nav_up_to_date else "")
    print(
        f"[PluribusDB] {status_tag} {out_dir} ({source_mode}) in {format_duration(elapsed_all)}: "
        f"{len(items):,} items, {len(quests):,} quests, {len(npcs):,} NPCs, "
        f"{len(objects):,} objects, {len(spells):,} spells ({total:,} total{nav_summary}).",
        flush=True,
    )
    if wow_dir is not None and str(out_dir).lower().startswith(str(wow_dir).lower()):
        print(
            f"[PluribusDB] Fertig! Direkt in dein Warcraft Forever AddOns-Verzeichnis geschrieben: {out_dir} (/reload im Spiel genügt).",
            flush=True,
        )
    else:
        print(
            f"[PluribusDB] Nächster Schritt: Kopiere '{out_dir}' in deinen WoW '_forever_\\Interface\\AddOns\\' Ordner (oder starte mit --wow-dir <Pfad>).",
            flush=True,
        )
    return 130 if interrupted else 0


if __name__ == "__main__":
    raise SystemExit(main())
