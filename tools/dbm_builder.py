#!/usr/bin/env python3
"""
Pluribus Warcraft Forever (1.60.1) Universal DBM Ability & Alert Compiler
=========================================================================
Generates `PluribusDB/Data/DBMAbilities.lua` directly from:
  1. Warcraft Forever 1.60.1 Spell & NPC datasets (local DB2 / seed / baseline)
  2. Empirical in-game combat casts & buffs recorded via Pluribus DataDumps
     (--import-dump SavedVariables/PluribusCore.lua)
  3. Universal EN + DE enemy ability classifier covering ALL mobs (open-world,
     elites, dungeon trash, dungeon bosses, PvP) with 3 urgency tiers:
       - urgency = 3 (URGENT / DRINGEND): Loud alarm sound + screen flash + HUGE bar
       - urgency = 2 (IMPORTANT / WICHTIG): Clear warning sound + banner + bar
       - urgency = 1 (INFO): Visual timer bar only (silent, zero audio spam)

IMPORTANT FOR WARCRAFT FOREVER:
  - Raids are NOT released yet on Warcraft Forever! Therefore this compiler
    deliberately omits speculative/unreleased Classic Era raid boss modules
    (MC/BWL/AQ/Naxx) that would contain wrong timers/mechanics.
  - Once Forever raids or custom encounters launch, players automatically
    capture real enemy abilities via HiveDataDump and re-run this script
    with `--import-dump` to compile 100% authentic Forever raid modules.
"""

from __future__ import annotations

import datetime
import re
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Tuple


# ============================================================================
# 1. Universal Enemy Spell Rules (ALL Mobs: Open World, Elites, Dungeons, PvP)
# ============================================================================
# Fields:
#   match   : lowercase substring (EN or DE)
#   cat     : "interrupt" | "aoe" | "tank" | "curse" | "special" | "phase"
#   urgency : 3 = URGENT (loud alarm + flash), 2 = IMPORTANT (warning sound), 1 = INFO (silent)
#   sound   : "urgent" | "interrupt" | "avoid" | "dispel" | "important" | "none"
#   scope   : "cast" | "buff" | "debuff" | "emote" | "any"
#   warn    : German callout text

CURATED_UNIVERSAL_RULES: List[Dict[str, Any]] = [
    # --- URGENCY 3 (DRINGEND): Heals, Mind Control, Hard CC, Reflect, Bombs/Explosions ---
    {"match": "greater heal",        "cat": "interrupt", "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "SOFORT UNTERBRECHEN: Große Heilung!"},
    {"match": "große heilung",       "cat": "interrupt", "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "SOFORT UNTERBRECHEN: Große Heilung!"},
    {"match": "great heal",          "cat": "interrupt", "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "SOFORT UNTERBRECHEN: Große Heilung!"},
    {"match": "chain heal",          "cat": "interrupt", "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "SOFORT UNTERBRECHEN: Kettenheilung!"},
    {"match": "kettenheilung",       "cat": "interrupt", "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "SOFORT UNTERBRECHEN: Kettenheilung!"},
    {"match": "healing wave",        "cat": "interrupt", "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "SOFORT UNTERBRECHEN: Welle der Heilung!"},
    {"match": "welle der heilung",   "cat": "interrupt", "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "SOFORT UNTERBRECHEN: Welle der Heilung!"},
    {"match": "flash heal",          "cat": "interrupt", "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Blitzheilung!"},
    {"match": "blitzheilung",        "cat": "interrupt", "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Blitzheilung!"},
    {"match": "holy light",          "cat": "interrupt", "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Heiliges Licht!"},
    {"match": "heiliges licht",      "cat": "interrupt", "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Heiliges Licht!"},
    {"match": "healing touch",       "cat": "interrupt", "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Heilende Berührung!"},
    {"match": "heilende berührung",  "cat": "interrupt", "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Heilende Berührung!"},
    {"match": "regrowth",            "cat": "interrupt", "urgency": 2, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Nachwachsen!"},
    {"match": "nachwachsen",         "cat": "interrupt", "urgency": 2, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Nachwachsen!"},
    {"match": "dark mending",        "cat": "interrupt", "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "SOFORT UNTERBRECHEN: Dunkle Besserung!"},
    {"match": "dunkle besserung",    "cat": "interrupt", "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "SOFORT UNTERBRECHEN: Dunkle Besserung!"},
    {"match": "dunkle heilung",      "cat": "interrupt", "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "SOFORT UNTERBRECHEN: Dunkle Heilung!"},
    {"match": "healing ward",        "cat": "interrupt", "urgency": 2, "sound": "interrupt", "scope": "cast",   "warn": "HEIL-TOTEM ZERSTÖREN / KICKEN!"},
    {"match": "heal",                "cat": "interrupt", "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Gegner heilt!"},
    {"match": "heilung",             "cat": "interrupt", "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Gegner heilt!"},

    # Mind Control / Polymorph / Fear / Deep Sleep / Hex (DRINGEND!)
    {"match": "mind control",        "cat": "interrupt", "urgency": 3, "sound": "urgent",    "scope": "cast",   "warn": "DRINGEND KICKEN: Gedankenkontrolle!"},
    {"match": "gedankenkontrolle",   "cat": "interrupt", "urgency": 3, "sound": "urgent",    "scope": "cast",   "warn": "DRINGEND KICKEN: Gedankenkontrolle!"},
    {"match": "domination",          "cat": "interrupt", "urgency": 3, "sound": "urgent",    "scope": "cast",   "warn": "DRINGEND KICKEN: Beherrschung (MC)!"},
    {"match": "beherrschung",        "cat": "interrupt", "urgency": 3, "sound": "urgent",    "scope": "cast",   "warn": "DRINGEND KICKEN: Beherrschung (MC)!"},
    {"match": "possess",             "cat": "interrupt", "urgency": 3, "sound": "urgent",    "scope": "cast",   "warn": "DRINGEND KICKEN: Besessenheit!"},
    {"match": "polymorph",           "cat": "interrupt", "urgency": 3, "sound": "urgent",    "scope": "cast",   "warn": "SOFORT KICKEN: Verwandlung!"},
    {"match": "verwandlung",         "cat": "interrupt", "urgency": 3, "sound": "urgent",    "scope": "cast",   "warn": "SOFORT KICKEN: Verwandlung!"},
    {"match": "hex",                 "cat": "interrupt", "urgency": 3, "sound": "urgent",    "scope": "cast",   "warn": "SOFORT KICKEN: Verhexung!"},
    {"match": "verhexung",           "cat": "interrupt", "urgency": 3, "sound": "urgent",    "scope": "cast",   "warn": "SOFORT KICKEN: Verhexung!"},
    {"match": "fear",                "cat": "interrupt", "urgency": 3, "sound": "urgent",    "scope": "cast",   "warn": "SOFORT KICKEN: Furcht (Pull-Gefahr)!"},
    {"match": "furcht",              "cat": "interrupt", "urgency": 3, "sound": "urgent",    "scope": "cast",   "warn": "SOFORT KICKEN: Furcht (Pull-Gefahr)!"},
    {"match": "psychic scream",      "cat": "interrupt", "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "ACHTUNG: Psychischer Schrei (AoE Furcht)!"},
    {"match": "psychischer schrei",  "cat": "interrupt", "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "ACHTUNG: Psychischer Schrei (AoE Furcht)!"},
    {"match": "terrifying screech",  "cat": "interrupt", "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "ACHTUNG: Schreckensschrei (Furcht)!"},
    {"match": "bellowing roar",      "cat": "interrupt", "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "ACHTUNG: Dröhnendes Gebrüll (Furcht)!"},
    {"match": "intimidating roar",   "cat": "interrupt", "urgency": 2, "sound": "important", "scope": "any",    "warn": "ACHTUNG: Einschüchterndes Gebrüll!"},
    {"match": "deep sleep",          "cat": "phase",     "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "TIEFER SCHLAF — Phase / Heilung bereit!"},
    {"match": "tiefer schlaf",       "cat": "phase",     "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "TIEFER SCHLAF — Phase / Heilung bereit!"},
    {"match": "deep slumber",        "cat": "tank",      "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "TANK SCHLÄFT — Off-Tank / Bannen!"},
    {"match": "tiefer schlummer",    "cat": "tank",      "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "TANK SCHLÄFT — Off-Tank / Bannen!"},
    {"match": "sleep",               "cat": "interrupt", "urgency": 2, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Schlaf!"},
    {"match": "schlaf",              "cat": "interrupt", "urgency": 2, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Schlaf!"},
    {"match": "banish",              "cat": "interrupt", "urgency": 2, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Verbannen!"},
    {"match": "verbannen",           "cat": "interrupt", "urgency": 2, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Verbannen!"},
    {"match": "silence",             "cat": "interrupt", "urgency": 2, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Stille!"},
    {"match": "stille",              "cat": "interrupt", "urgency": 2, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Stille!"},
    {"match": "counterspell",        "cat": "interrupt", "urgency": 2, "sound": "important", "scope": "any",    "warn": "GEGENZAUBER — Caster aufpassen!"},
    {"match": "gegenzauber",         "cat": "interrupt", "urgency": 2, "sound": "important", "scope": "any",    "warn": "GEGENZAUBER — Caster aufpassen!"},

    # Reflect / Immunity / Explosion / Bomb (DRINGEND!)
    {"match": "magic reflection",    "cat": "special",   "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "ZAUBER STOPPEN: Magiereflexion aktiv!"},
    {"match": "magiereflexion",      "cat": "special",   "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "ZAUBER STOPPEN: Magiereflexion aktiv!"},
    {"match": "spell reflection",    "cat": "special",   "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "ZAUBER STOPPEN: Zauberreflexion!"},
    {"match": "zauberreflexion",     "cat": "special",   "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "ZAUBER STOPPEN: Zauberreflexion!"},
    {"match": "damage shield",       "cat": "special",   "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "NAHKAMPF STOPPEN: Schadensreflexion!"},
    {"match": "schadensschild",      "cat": "special",   "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "NAHKAMPF STOPPEN: Schadensreflexion!"},
    {"match": "retaliation",         "cat": "special",   "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "NAHKAMPF STOPPEN: Gegenschlag aktiv!"},
    {"match": "gegenschlag",         "cat": "special",   "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "NAHKAMPF STOPPEN: Gegenschlag aktiv!"},
    {"match": "explode",             "cat": "aoe",       "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "SOFORT WEG: Gegner explodiert!"},
    {"match": "explodieren",         "cat": "aoe",       "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "SOFORT WEG: Gegner explodiert!"},
    {"match": "self-destruct",       "cat": "aoe",       "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "SOFORT WEG: Selbstzerstörung!"},
    {"match": "selbstzerstörung",    "cat": "aoe",       "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "SOFORT WEG: Selbstzerstörung!"},
    {"match": "dark offering",       "cat": "special",   "urgency": 3, "sound": "urgent",    "scope": "cast",   "warn": "DRINGEND KICKEN: Dunkles Opfer!"},
    {"match": "sacrifice",           "cat": "special",   "urgency": 3, "sound": "urgent",    "scope": "cast",   "warn": "DRINGEND KICKEN: Opferung!"},

    # Dangerous AoE / Ground Effects / Heavy Nukes (DRINGEND & WICHTIG)
    {"match": "whirlwind",           "cat": "aoe",       "urgency": 3, "sound": "avoid",     "scope": "any",    "warn": "RAUS LAUFEN: Wirbelwind!"},
    {"match": "wirbelwind",          "cat": "aoe",       "urgency": 3, "sound": "avoid",     "scope": "any",    "warn": "RAUS LAUFEN: Wirbelwind!"},
    {"match": "blades of light",     "cat": "aoe",       "urgency": 3, "sound": "avoid",     "scope": "any",    "warn": "RAUS LAUFEN: Klingen des Lichts!"},
    {"match": "klingen des lichts",  "cat": "aoe",       "urgency": 3, "sound": "avoid",     "scope": "any",    "warn": "RAUS LAUFEN: Klingen des Lichts!"},
    {"match": "flamestrike",         "cat": "aoe",       "urgency": 3, "sound": "avoid",     "scope": "cast",   "warn": "RAUS / KICKEN: Flammenstoß!"},
    {"match": "flammenstoß",         "cat": "aoe",       "urgency": 3, "sound": "avoid",     "scope": "cast",   "warn": "RAUS / KICKEN: Flammenstoß!"},
    {"match": "blizzard",            "cat": "aoe",       "urgency": 2, "sound": "avoid",     "scope": "cast",   "warn": "RAUS AUS DEM BLIZZARD!"},
    {"match": "rain of fire",        "cat": "aoe",       "urgency": 2, "sound": "avoid",     "scope": "cast",   "warn": "RAUS AUS DEM FEUERREGEN!"},
    {"match": "feuerregen",          "cat": "aoe",       "urgency": 2, "sound": "avoid",     "scope": "cast",   "warn": "RAUS AUS DEM FEUERREGEN!"},
    {"match": "hellfire",            "cat": "aoe",       "urgency": 2, "sound": "avoid",     "scope": "cast",   "warn": "RAUS / KICKEN: Höllenfeuer!"},
    {"match": "höllenfeuer",         "cat": "aoe",       "urgency": 2, "sound": "avoid",     "scope": "cast",   "warn": "RAUS / KICKEN: Höllenfeuer!"},
    {"match": "arcane explosion",    "cat": "aoe",       "urgency": 2, "sound": "interrupt", "scope": "cast",   "warn": "KICKEN / ABSTAND: Arkane Explosion!"},
    {"match": "arkane explosion",    "cat": "aoe",       "urgency": 2, "sound": "interrupt", "scope": "cast",   "warn": "KICKEN / ABSTAND: Arkane Explosion!"},
    {"match": "shadow bolt volley",  "cat": "aoe",       "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "DRINGEND KICKEN: Schattenblitzsalve!"},
    {"match": "schattenblitzsalve",  "cat": "aoe",       "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "DRINGEND KICKEN: Schattenblitzsalve!"},
    {"match": "frostbolt volley",    "cat": "aoe",       "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "DRINGEND KICKEN: Frostblitzsalve!"},
    {"match": "frostblitzsalve",     "cat": "aoe",       "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "DRINGEND KICKEN: Frostblitzsalve!"},
    {"match": "chain lightning",     "cat": "aoe",       "urgency": 2, "sound": "interrupt", "scope": "cast",   "warn": "KICKEN / VERTEILEN: Kettenblitzschlag!"},
    {"match": "kettenblitzschlag",   "cat": "aoe",       "urgency": 2, "sound": "interrupt", "scope": "cast",   "warn": "KICKEN / VERTEILEN: Kettenblitzschlag!"},
    {"match": "pyroblast",           "cat": "aoe",       "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "SOFORT KICKEN: Pyroschlag!"},
    {"match": "pyroschlag",          "cat": "aoe",       "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "SOFORT KICKEN: Pyroschlag!"},
    {"match": "fireball volley",     "cat": "aoe",       "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "SOFORT KICKEN: Feuerballsalve!"},
    {"match": "feuerballsalve",      "cat": "aoe",       "urgency": 3, "sound": "interrupt", "scope": "cast",   "warn": "SOFORT KICKEN: Feuerballsalve!"},
    {"match": "poison bolt volley",  "cat": "aoe",       "urgency": 2, "sound": "dispel",    "scope": "cast",   "warn": "KICKEN / GIFT BANNEN: Giftblitzsalve!"},
    {"match": "giftblitzsalve",      "cat": "aoe",       "urgency": 2, "sound": "dispel",    "scope": "cast",   "warn": "KICKEN / GIFT BANNEN: Giftblitzsalve!"},
    {"match": "acid breath",         "cat": "aoe",       "urgency": 2, "sound": "avoid",     "scope": "any",    "warn": "NICHT VOR DEM MOB: Säureatem!"},
    {"match": "säureatem",           "cat": "aoe",       "urgency": 2, "sound": "avoid",     "scope": "any",    "warn": "NICHT VOR DEM MOB: Säureatem!"},
    {"match": "flame breath",        "cat": "aoe",       "urgency": 2, "sound": "avoid",     "scope": "any",    "warn": "NICHT VOR DEM MOB: Flammenatem!"},
    {"match": "flammenatem",         "cat": "aoe",       "urgency": 2, "sound": "avoid",     "scope": "any",    "warn": "NICHT VOR DEM MOB: Flammenatem!"},
    {"match": "frost breath",        "cat": "aoe",       "urgency": 2, "sound": "avoid",     "scope": "any",    "warn": "NICHT VOR DEM MOB: Frostatem!"},
    {"match": "frostatem",           "cat": "aoe",       "urgency": 2, "sound": "avoid",     "scope": "any",    "warn": "NICHT VOR DEM MOB: Frostatem!"},
    {"match": "fire nova",           "cat": "aoe",       "urgency": 2, "sound": "avoid",     "scope": "any",    "warn": "FEUERNOVA — Abstand halten!"},
    {"match": "feuernova",           "cat": "aoe",       "urgency": 2, "sound": "avoid",     "scope": "any",    "warn": "FEUERNOVA — Abstand halten!"},
    {"match": "frost nova",          "cat": "aoe",       "urgency": 2, "sound": "important", "scope": "any",    "warn": "FROSTNOVA — Bannen / Abstand!"},
    {"match": "frostnova",           "cat": "aoe",       "urgency": 2, "sound": "important", "scope": "any",    "warn": "FROSTNOVA — Bannen / Abstand!"},
    {"match": "blast wave",          "cat": "aoe",       "urgency": 2, "sound": "avoid",     "scope": "any",    "warn": "DRUCKWELLE — AoE-Schaden!"},
    {"match": "druckwelle",          "cat": "aoe",       "urgency": 2, "sound": "avoid",     "scope": "any",    "warn": "DRUCKWELLE — AoE-Schaden!"},
    {"match": "war stomp",           "cat": "aoe",       "urgency": 2, "sound": "important", "scope": "any",    "warn": "KRIEGSDONNER (AoE-Stun)!"},
    {"match": "kriegsdonner",        "cat": "aoe",       "urgency": 2, "sound": "important", "scope": "any",    "warn": "KRIEGSDONNER (AoE-Stun)!"},
    {"match": "trample",             "cat": "aoe",       "urgency": 2, "sound": "important", "scope": "any",    "warn": "TRAMPELN — AoE-Schaden!"},
    {"match": "earthquake",          "cat": "aoe",       "urgency": 2, "sound": "avoid",     "scope": "any",    "warn": "ERDBEBEN — AoE-Schaden!"},
    {"match": "erdbeben",            "cat": "aoe",       "urgency": 2, "sound": "avoid",     "scope": "any",    "warn": "ERDBEBEN — AoE-Schaden!"},
    {"match": "conflagration",       "cat": "tank",      "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "FEUERSBRUNST — Off-Tank / Abstand!"},
    {"match": "feuersbrunst",        "cat": "tank",      "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "FEUERSBRUNST — Off-Tank / Abstand!"},
    {"match": "dust field",          "cat": "aoe",       "urgency": 3, "sound": "avoid",     "scope": "any",    "warn": "STAUBFELD — Nahkämpfer raus (Aggro-Reset)!"},
    {"match": "staubfeld",           "cat": "aoe",       "urgency": 3, "sound": "avoid",     "scope": "any",    "warn": "STAUBFELD — Nahkämpfer raus (Aggro-Reset)!"},
    {"match": "thunderclap",         "cat": "aoe",       "urgency": 1, "sound": "none",      "scope": "any",    "warn": "Donnerknall"},
    {"match": "donnerknall",         "cat": "aoe",       "urgency": 1, "sound": "none",      "scope": "any",    "warn": "Donnerknall"},

    # Tank Busters, Enrage, Frenzy, Cleave, Aggro-Drops
    {"match": "enrage",              "cat": "tank",      "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "WUTANFALL — Tank-CD / Einlullen!"},
    {"match": "wutanfall",           "cat": "tank",      "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "WUTANFALL — Tank-CD / Einlullen!"},
    {"match": "frenzy",              "cat": "tank",      "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "RASEREI — Tank-CD / Einlullen!"},
    {"match": "raserei",             "cat": "tank",      "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "RASEREI — Tank-CD / Einlullen!"},
    {"match": "berserk",             "cat": "tank",      "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "BERSERKER — Höchste Gefahr!"},
    {"match": "berserker",           "cat": "tank",      "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "BERSERKER — Höchste Gefahr!"},
    {"match": "mortal strike",       "cat": "tank",      "urgency": 2, "sound": "important", "scope": "any",    "warn": "TÖDLICHER STOSS (-50% Heilung auf Tank)!"},
    {"match": "tödlicher stoß",      "cat": "tank",      "urgency": 2, "sound": "important", "scope": "any",    "warn": "TÖDLICHER STOSS (-50% Heilung auf Tank)!"},
    {"match": "execute",             "cat": "tank",      "urgency": 2, "sound": "important", "scope": "any",    "warn": "HINRICHTEN — Tank sofort hochheilen!"},
    {"match": "hinrichten",          "cat": "tank",      "urgency": 2, "sound": "important", "scope": "any",    "warn": "HINRICHTEN — Tank sofort hochheilen!"},
    {"match": "knock away",          "cat": "tank",      "urgency": 2, "sound": "important", "scope": "any",    "warn": "WEGSCHLAGEN — Aggro-Drop beachten!"},
    {"match": "wegschlagen",         "cat": "tank",      "urgency": 2, "sound": "important", "scope": "any",    "warn": "WEGSCHLAGEN — Aggro-Drop beachten!"},
    {"match": "wing buffet",         "cat": "tank",      "urgency": 2, "sound": "important", "scope": "any",    "warn": "FLÜGELSTOSS — Aggro-Reset!"},
    {"match": "flügelstoß",          "cat": "tank",      "urgency": 2, "sound": "important", "scope": "any",    "warn": "FLÜGELSTOSS — Aggro-Reset!"},
    {"match": "avatar of flame",     "cat": "special",   "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "AVATAR DER FLAMME — Hoher Feuerschaden!"},
    {"match": "avatar der flamme",   "cat": "special",   "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "AVATAR DER FLAMME — Hoher Feuerschaden!"},
    {"match": "thrash",              "cat": "tank",      "urgency": 1, "sound": "none",      "scope": "any",    "warn": "Prügel (Mehrfachschlag)"},
    {"match": "cleave",              "cat": "tank",      "urgency": 1, "sound": "none",      "scope": "any",    "warn": "Spalten — Nicht vor dem Mob stehen"},
    {"match": "spalten",             "cat": "tank",      "urgency": 1, "sound": "none",      "scope": "any",    "warn": "Spalten — Nicht vor dem Mob stehen"},
    {"match": "sunder armor",        "cat": "tank",      "urgency": 1, "sound": "none",      "scope": "any",    "warn": "Rüstung zerreißen"},
    {"match": "disarm",              "cat": "tank",      "urgency": 2, "sound": "important", "scope": "any",    "warn": "ENTWAFFNET!"},
    {"match": "entwaffnen",          "cat": "tank",      "urgency": 2, "sound": "important", "scope": "any",    "warn": "ENTWAFFNET!"},

    # Summons, Adds, Portals & Resurrects
    {"match": "summon",              "cat": "phase",     "urgency": 2, "sound": "important", "scope": "cast",   "warn": "BESCHWÖRUNG — Unterbrechen / Adds!"},
    {"match": "beschwören",          "cat": "phase",     "urgency": 2, "sound": "important", "scope": "cast",   "warn": "BESCHWÖRUNG — Unterbrechen / Adds!"},
    {"match": "raise dead",          "cat": "phase",     "urgency": 2, "sound": "important", "scope": "any",    "warn": "TOTE ERWECKEN — Skelette sofort AoE!"},
    {"match": "tote erwecken",       "cat": "phase",     "urgency": 2, "sound": "important", "scope": "any",    "warn": "TOTE ERWECKEN — Skelette sofort AoE!"},
    {"match": "resurrection",        "cat": "interrupt", "urgency": 3, "sound": "urgent",    "scope": "cast",   "warn": "DRINGEND KICKEN: Gegner belebt wieder!"},
    {"match": "auferstehung",        "cat": "interrupt", "urgency": 3, "sound": "urgent",    "scope": "cast",   "warn": "DRINGEND KICKEN: Gegner belebt wieder!"},
    {"match": "shadow portal",       "cat": "phase",     "urgency": 2, "sound": "important", "scope": "any",    "warn": "SCHATTENPORTAL — Raum schnell clearen!"},
    {"match": "schattenportal",      "cat": "phase",     "urgency": 2, "sound": "important", "scope": "any",    "warn": "SCHATTENPORTAL — Raum schnell clearen!"},
    {"match": "death pact",          "cat": "special",   "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "TODESPAKT — Skelette töten!"},
    {"match": "todespakt",           "cat": "special",   "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "TODESPAKT — Skelette töten!"},

    # Dangerous Dispellable Curses / Poisons / Diseases / Mana Burn / Drains
    {"match": "mana burn",           "cat": "interrupt", "urgency": 2, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Manabrand!"},
    {"match": "manabrand",           "cat": "interrupt", "urgency": 2, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Manabrand!"},
    {"match": "drain mana",          "cat": "interrupt", "urgency": 2, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Mana entziehen!"},
    {"match": "mana entziehen",      "cat": "interrupt", "urgency": 2, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Mana entziehen!"},
    {"match": "drain life",          "cat": "interrupt", "urgency": 2, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Blutsauger!"},
    {"match": "blutsauger",          "cat": "interrupt", "urgency": 2, "sound": "interrupt", "scope": "cast",   "warn": "UNTERBRECHEN: Blutsauger!"},
    {"match": "curse of tongues",    "cat": "curse",     "urgency": 2, "sound": "dispel",    "scope": "any",    "warn": "FLUCH DER SPRACHEN — Entfluchen!"},
    {"match": "fluch der sprachen",  "cat": "curse",     "urgency": 2, "sound": "dispel",    "scope": "any",    "warn": "FLUCH DER SPRACHEN — Entfluchen!"},
    {"match": "curse of the darkmaster", "cat": "curse", "urgency": 2, "sound": "dispel",    "scope": "any",    "warn": "FLUCH DES DUNKELMEISTERS — Entfluchen!"},
    {"match": "fluch des dunkelmeisters", "cat": "curse","urgency": 2, "sound": "dispel",    "scope": "any",    "warn": "FLUCH DES DUNKELMEISTERS — Entfluchen!"},
    {"match": "curse of blood",      "cat": "curse",     "urgency": 2, "sound": "dispel",    "scope": "any",    "warn": "FLUCH DES BLUTES — Entfluchen!"},
    {"match": "arugal's curse",      "cat": "curse",     "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "ARUGALS FLUCH (MC) — Entfluchen / CC!"},
    {"match": "arugals fluch",       "cat": "curse",     "urgency": 3, "sound": "urgent",    "scope": "any",    "warn": "ARUGALS FLUCH (MC) — Entfluchen / CC!"},
    {"match": "veil of shadow",      "cat": "curse",     "urgency": 2, "sound": "dispel",    "scope": "any",    "warn": "SCHLEIER DES SCHATTENS (-75% Heilung) — Entfluchen!"},
    {"match": "schleier des schattens", "cat": "curse",  "urgency": 2, "sound": "dispel",    "scope": "any",    "warn": "SCHLEIER DES SCHATTENS (-75% Heilung) — Entfluchen!"},
    {"match": "web",                 "cat": "curse",     "urgency": 2, "sound": "important", "scope": "debuff", "warn": "EINGESPONNEN — Bewegungsunfähig!"},
    {"match": "netz",                "cat": "curse",     "urgency": 2, "sound": "important", "scope": "debuff", "warn": "EINGESPONNEN — Bewegungsunfähig!"},
    {"match": "poison cloud",        "cat": "aoe",       "urgency": 2, "sound": "avoid",     "scope": "any",    "warn": "RAUS AUS DER GIFTWOLKE!"},
    {"match": "giftwolke",           "cat": "aoe",       "urgency": 2, "sound": "avoid",     "scope": "any",    "warn": "RAUS AUS DER GIFTWOLKE!"},
    {"match": "plague cloud",        "cat": "aoe",       "urgency": 2, "sound": "avoid",     "scope": "any",    "warn": "RAUS AUS DER SEUCHENWOLKE!"},
    {"match": "seuchenwolke",        "cat": "aoe",       "urgency": 2, "sound": "avoid",     "scope": "any",    "warn": "RAUS AUS DER SEUCHENWOLKE!"},

    # Standard Caster Bolts (INFO urgency = 1 -> visible castbar, silent so zero spam!)
    {"match": "shadow bolt",         "cat": "interrupt", "urgency": 1, "sound": "none",      "scope": "cast",   "warn": ""},
    {"match": "schattenblitz",       "cat": "interrupt", "urgency": 1, "sound": "none",      "scope": "cast",   "warn": ""},
    {"match": "frostbolt",           "cat": "interrupt", "urgency": 1, "sound": "none",      "scope": "cast",   "warn": ""},
    {"match": "frostblitz",          "cat": "interrupt", "urgency": 1, "sound": "none",      "scope": "cast",   "warn": ""},
    {"match": "fireball",            "cat": "interrupt", "urgency": 1, "sound": "none",      "scope": "cast",   "warn": ""},
    {"match": "feuerball",           "cat": "interrupt", "urgency": 1, "sound": "none",      "scope": "cast",   "warn": ""},
    {"match": "lightning bolt",      "cat": "interrupt", "urgency": 1, "sound": "none",      "scope": "cast",   "warn": ""},
    {"match": "blitzschlag",         "cat": "interrupt", "urgency": 1, "sound": "none",      "scope": "cast",   "warn": ""},
    {"match": "wrath",               "cat": "interrupt", "urgency": 1, "sound": "none",      "scope": "cast",   "warn": ""},
    {"match": "zorn",                "cat": "interrupt", "urgency": 1, "sound": "none",      "scope": "cast",   "warn": ""},
    {"match": "smite",               "cat": "interrupt", "urgency": 1, "sound": "none",      "scope": "cast",   "warn": ""},
    {"match": "göttliche pein",      "cat": "interrupt", "urgency": 1, "sound": "none",      "scope": "cast",   "warn": ""},

    # Flee & Help Emotes (WICHTIG — prevent extra pulls!)
    {"match": "attempts to run away", "cat": "special",  "urgency": 2, "sound": "important", "scope": "emote",  "warn": "GEGNER FLIEHT — Verlangsamen / Stunnen!"},
    {"match": "runs away in fear",    "cat": "special",  "urgency": 2, "sound": "important", "scope": "emote",  "warn": "GEGNER FLIEHT — Verlangsamen / Stunnen!"},
    {"match": "versucht zu fliehen",  "cat": "special",  "urgency": 2, "sound": "important", "scope": "emote",  "warn": "GEGNER FLIEHT — Verlangsamen / Stunnen!"},
    {"match": "voller furcht zu fliehen", "cat": "special", "urgency": 2, "sound": "important", "scope": "emote", "warn": "GEGNER FLIEHT — Verlangsamen / Stunnen!"},
    {"match": "calls for help",       "cat": "special",  "urgency": 2, "sound": "important", "scope": "emote",  "warn": "GEGNER RUFT UM HILFE — Add-Alarm!"},
    {"match": "ruft um hilfe",        "cat": "special",  "urgency": 2, "sound": "important", "scope": "emote",  "warn": "GEGNER RUFT UM HILFE — Add-Alarm!"},
]


# ============================================================================
# 2. Verified Warcraft Forever 5-Man Dungeon Encounters (NO Unreleased Raids!)
# ============================================================================

FOREVER_DUNGEON_BOSSES: List[Dict[str, Any]] = [
    {
        "id": "dng_taragaman", "name": "Taragaman der Hungerleider (RFC)", "zone": "Ragefire Chasm",
        "aliases": ["taragaman the hungerer", "taragaman der hungerleider"],
        "timers": [
            {"key": "nova", "label": "Feuernova (AoE)", "cd": 14, "first": 8, "cat": "aoe", "urgency": 2, "sound": "avoid",
             "triggers": ["fire nova", "feuernova"], "warn": "FEUERNOVA — Abstand halten!"},
            {"key": "uppercut", "label": "Aufwärtshaken (Knockback)", "cd": 12, "first": 10, "cat": "tank", "urgency": 2, "sound": "important",
             "triggers": ["uppercut", "aufwärtshaken"], "warn": "AUFWÄRTSHAKEN — Rücken weg von der Lava!"},
        ],
    },
    {
        "id": "dng_verdan", "name": "Verdan der Ewiglebende (HdW)", "zone": "Wailing Caverns",
        "aliases": ["verdan the everliving", "verdan der ewiglebende"],
        "timers": [
            {"key": "grasping", "label": "Wucherwurzeln (Knockdown)", "cd": 18, "first": 12, "cat": "aoe", "urgency": 2, "sound": "important",
             "triggers": ["grasping vines", "wucherwurzeln"], "warn": "WUCHERWURZELN — Heiler aufpassen!"},
        ],
    },
    {
        "id": "dng_vancleef", "name": "Edwin van Cleef (Todesminen)", "zone": "The Deadmines",
        "aliases": ["edwin vancleef", "edwin van cleef"],
        "phases": [{"hp": 50, "msg": "50% — Defias-Wachen erscheinen! Fokussieren / CC!", "urgency": 3}],
        "timers": [
            {"key": "thrash", "label": "Prügel (Tank-Spitze)", "cd": 14, "first": 10, "cat": "tank", "urgency": 1, "sound": "none",
             "triggers": ["thrash", "prügel"]},
        ],
    },
    {
        "id": "dng_smite", "name": "Mr. Smite / Herr Peiniger (Todesminen)", "zone": "The Deadmines",
        "aliases": ["mr. smite", "herr peiniger"],
        "phases": [
            {"hp": 66, "msg": "66% — Smite stampft (Stun) & wechselt Waffe!", "urgency": 3},
            {"hp": 33, "msg": "33% — Smite holt Hammer (Hoher Tank-Schaden)!", "urgency": 3},
        ],
        "timers": [
            {"key": "stomp", "label": "Smite-Stampfen (Gruppen-Stun)", "cd": 25, "first": 18, "cat": "aoe", "urgency": 3, "sound": "urgent",
             "triggers": ["smite stomp", "stampfen"], "warn": "GRUPPEN-STUN — Tank hochheilen!"},
        ],
    },
    {
        "id": "dng_arugal", "name": "Erzmagier Arugal (Burg Schattenfang)", "zone": "Shadowfang Keep",
        "aliases": ["archmage arugal", "erzmagier arugal"],
        "timers": [
            {"key": "curse", "label": "Arugals Fluch (Gedankenkontrolle!)", "cd": 24, "first": 16, "cat": "curse", "urgency": 3, "sound": "urgent",
             "triggers": ["arugal's curse", "arugals fluch"], "warn": "GEDANKENKONTROLLE — Ziel sheepen/CC!"},
            {"key": "volley", "label": "Leerblitz (UNTERBRECHEN!)", "cd": 10, "first": 6, "cat": "interrupt", "urgency": 3, "sound": "interrupt",
             "triggers": ["void bolt", "leerblitz"], "warn": "LEERBLITZ — SOFORT UNTERBRECHEN!"},
        ],
    },
    {
        "id": "dng_akumai", "name": "Aku'mai (Tiefschwarze Grotte)", "zone": "Blackfathom Deeps",
        "aliases": ["aku'mai"],
        "phases": [{"hp": 50, "msg": "50% — Raserei! Tank hochheilen!", "urgency": 2}],
        "timers": [
            {"key": "poison", "label": "Giftwolke (Raus laufen!)", "cd": 18, "first": 12, "cat": "aoe", "urgency": 2, "sound": "avoid",
             "triggers": ["poison cloud", "giftwolke"], "warn": "RAUS AUS DER GIFTWOLKE!"},
        ],
    },
    {
        "id": "dng_thermaplugg", "name": "Robogenieur Thermadraht (Gnomeregan)", "zone": "Gnomeregan",
        "aliases": ["mekgineer thermaplugg", "robogenieur thermadraht"],
        "timers": [
            {"key": "bombs", "label": "Wandelnde Bomben (Knöpfe drücken!)", "cd": 16, "first": 10, "cat": "special", "urgency": 3, "sound": "urgent",
             "triggers": ["walking bomb", "wandelnde bombe", "explosions!", "more bombs"], "warn": "BOMBEN — Knöpfe an Säulen drücken & Bomben kiten!"},
        ],
    },
    {
        "id": "dng_herod", "name": "Herod (Scharlachrotes Kloster)", "zone": "Scarlet Monastery",
        "aliases": ["herod"],
        "timers": [
            {"key": "ww", "label": "Wirbelwind (RAUS LAUFEN!)", "cd": 18, "first": 12, "cat": "aoe", "urgency": 3, "sound": "avoid",
             "triggers": ["blades of light", "klingen des lichts", "whirlwind", "wirbelwind"], "warn": "WIRBELWIND — NAHKÄMPFER SOFORT RAUS!"},
            {"key": "frenzy", "label": "Raserei (Tank-CD)", "cd": 25, "first": 20, "cat": "tank", "urgency": 2, "sound": "important",
             "triggers": ["frenzy", "raserei"], "warn": "HEROD IN RASEREI!"},
        ],
    },
    {
        "id": "dng_whitemane", "name": "Hochinquisitorin Weißsträhne (Kloster)", "zone": "Scarlet Monastery",
        "aliases": ["high inquisitor whitemane", "hochinquisitorin weißsträhne", "scarlet commander mograine", "mograine"],
        "timers": [
            {"key": "sleep", "label": "Tiefer Schlaf + Wiederbelebung!", "cd": 40, "first": 20, "cat": "phase", "urgency": 3, "sound": "urgent",
             "triggers": ["deep sleep", "tiefer schlaf", "arise, my champion", "erhebt euch"], "warn": "MOGRAINE WIRD WIEDERBELEBT — WEISSSTRÄHNE KICKEN!"},
            {"key": "heal", "label": "Heilung (SOFORT KICKEN!)", "cd": 12, "first": 8, "cat": "interrupt", "urgency": 3, "sound": "interrupt",
             "triggers": ["heal", "heilung"], "warn": "HEILUNG — SOFORT UNTERBRECHEN!"},
        ],
    },
    {
        "id": "dng_amnennar", "name": "Amnennar der Kältebringer (Hügel)", "zone": "Razorfen Downs",
        "aliases": ["amnennar the coldbringer", "amnennar der kältebringer"],
        "timers": [
            {"key": "fnova", "label": "Frostnova (Magie bannen)", "cd": 16, "first": 10, "cat": "aoe", "urgency": 2, "sound": "important",
             "triggers": ["frost nova", "frostnova"], "warn": "FROSTNOVA — Dispellen!"},
            {"key": "adds", "label": "Frostgeister beschwören", "cd": 25, "first": 18, "cat": "phase", "urgency": 2, "sound": "important",
             "triggers": ["summon frost spectres", "frostgeister"], "warn": "FROSTGEISTER — Schnell AoE!"},
        ],
    },
    {
        "id": "dng_archaedas", "name": "Archaedas (Uldaman)", "zone": "Uldaman",
        "aliases": ["archaedas"],
        "phases": [
            {"hp": 66, "msg": "66% — Wächter erwachen! Adds fokussieren!", "urgency": 2},
            {"hp": 33, "msg": "33% — Gewaltige Wächter erwachen! Voller Fokus!", "urgency": 3},
        ],
        "timers": [
            {"key": "tremor", "label": "Erschütterung (Gruppen-Stun)", "cd": 18, "first": 12, "cat": "aoe", "urgency": 2, "sound": "important",
             "triggers": ["ground tremor", "erschütterung"], "warn": "ERSCHÜTTERUNG (Stun)!"},
        ],
    },
    {
        "id": "dng_gahzrilla", "name": "Gahz'rilla (Zul'Farrak)", "zone": "Zul'Farrak",
        "aliases": ["gahz'rilla"],
        "timers": [
            {"key": "slam", "label": "Gahz'rilla-Schlag (Hochschleudern!)", "cd": 16, "first": 12, "cat": "aoe", "urgency": 3, "sound": "avoid",
             "triggers": ["gahz'rilla slam", "freeze solid", "einfrieren"], "warn": "HOCHSCHLEUDERN — Rücken zur Wand / Fallschaden!"},
        ],
    },
    {
        "id": "dng_theradras", "name": "Prinzessin Theradras (Maraudon)", "zone": "Maraudon",
        "aliases": ["princess theradras", "prinzessin theradras"],
        "timers": [
            {"key": "dust", "label": "Staubfeld (Aggro-Reset + Stun)", "cd": 22, "first": 14, "cat": "aoe", "urgency": 3, "sound": "urgent",
             "triggers": ["dust field", "staubfeld", "repulsive gaze", "abstoßender blick"], "warn": "STAUBFELD — Nahkämpfer raus, Aggro-Reset!"},
            {"key": "boulder", "label": "Felsbrocken", "cd": 14, "first": 10, "cat": "special", "urgency": 1, "sound": "none",
             "triggers": ["boulder", "felsbrocken"]},
        ],
    },
    {
        "id": "dng_eranikus", "name": "Schemen von Eranikus (Tempel)", "zone": "Sunken Temple",
        "aliases": ["shade of eranikus", "schemen von eranikus"],
        "timers": [
            {"key": "slumber", "label": "Tiefer Schlummer (Tank-Schlaf!)", "cd": 20, "first": 14, "cat": "tank", "urgency": 3, "sound": "urgent",
             "triggers": ["deep slumber", "tiefer schlummer"], "warn": "TANK SCHLÄFT — Off-Tank oder Heiler aufpassen!"},
            {"key": "breath", "label": "Säureatem (Nicht vor dem Boss!)", "cd": 15, "first": 10, "cat": "aoe", "urgency": 2, "sound": "avoid",
             "triggers": ["acid breath", "säureatem", "war stomp", "kriegsdonner"], "warn": "SÄUREATEM — Nicht vor dem Drachen stehen!"},
        ],
    },
    {
        "id": "dng_emperor", "name": "Imperator Dagran Thaurissan (BRT)", "zone": "Blackrock Depths",
        "aliases": ["emperor dagran thaurissan", "imperator dagran thaurissan"],
        "timers": [
            {"key": "avatar", "label": "Avatar der Flamme (Feuerschaden!)", "cd": 30, "first": 20, "cat": "special", "urgency": 3, "sound": "urgent",
             "triggers": ["avatar of flame", "avatar der flamme"], "warn": "AVATAR DER FLAMME — Hoher Feuerschaden!"},
            {"key": "hand", "label": "Hand von Thaurissan (Stun)", "cd": 18, "first": 12, "cat": "tank", "urgency": 2, "sound": "important",
             "triggers": ["hand of thaurissan", "hand von thaurissan"], "warn": "HAND VON THAURISSAN (Stun)!"},
        ],
    },
    {
        "id": "dng_rend", "name": "Kriegshäuptling Rend Schwarzfaust (UBRS)", "zone": "Blackrock Spire",
        "aliases": ["warchief rend blackhand", "kriegshäuptling rend schwarzfaust", "gyth"],
        "timers": [
            {"key": "ww", "label": "Wirbelwind (Nahkämpfer raus!)", "cd": 16, "first": 12, "cat": "aoe", "urgency": 3, "sound": "avoid",
             "triggers": ["whirlwind", "wirbelwind"], "warn": "WIRBELWIND — SOFORT RAUS!"},
            {"key": "cleave", "label": "Spalten (Nicht vor dem Boss)", "cd": 12, "first": 8, "cat": "tank", "urgency": 1, "sound": "none",
             "triggers": ["cleave", "spalten"]},
        ],
    },
    {
        "id": "dng_drakkisath", "name": "General Drakkisath (UBRS)", "zone": "Blackrock Spire",
        "aliases": ["general drakkisath"],
        "timers": [
            {"key": "conflag", "label": "Feuersbrunst (Off-Tank!)", "cd": 22, "first": 15, "cat": "tank", "urgency": 3, "sound": "urgent",
             "triggers": ["conflagration", "feuersbrunst"], "warn": "FEUERSBRUNST — Off-Tank übernimmt!"},
            {"key": "flamestrike", "label": "Flammenstoß (RAUS!)", "cd": 18, "first": 10, "cat": "aoe", "urgency": 3, "sound": "avoid",
             "triggers": ["flamestrike", "flammenstoß"], "warn": "FLAMMENSTOSS — SOFORT RAUS AUS DEM FEUER!"},
        ],
    },
    {
        "id": "dng_gordok", "name": "König Gordok (Düsterbruch Nord)", "zone": "Dire Maul",
        "aliases": ["king gordok", "könig gordok"],
        "timers": [
            {"key": "mortal", "label": "Tödlicher Stoß (-50% Heilung)", "cd": 14, "first": 10, "cat": "tank", "urgency": 2, "sound": "important",
             "triggers": ["mortal strike", "tödlicher stoß"], "warn": "TÖDLICHER STOSS auf Tank!"},
            {"key": "stomp", "label": "Kriegsdonner (Stun + Knockback)", "cd": 20, "first": 15, "cat": "aoe", "urgency": 2, "sound": "important",
             "triggers": ["war stomp", "kriegsdonner"], "warn": "KRIEGSDONNER — Tank-Position halten!"},
        ],
    },
    {
        "id": "dng_immolthar", "name": "Immol'thar (Düsterbruch West)", "zone": "Dire Maul",
        "aliases": ["immol'thar"],
        "timers": [
            {"key": "eye", "label": "Auge von Immol'thar (SOFORT TÖTEN!)", "cd": 20, "first": 14, "cat": "phase", "urgency": 3, "sound": "urgent",
             "triggers": ["portal of immol'thar", "auge von immol'thar"], "warn": "AUGE ERSCHIENEN — Sofort fokussieren!"},
            {"key": "frenzy", "label": "Raserei (Einlullen / CD)", "cd": 25, "first": 18, "cat": "special", "urgency": 3, "sound": "urgent",
             "triggers": ["frenzy", "raserei"], "warn": "RASEREI — Einlullender Schuss / Tank-CD!"},
        ],
    },
    {
        "id": "dng_gandling", "name": "Dunkelmeister Gandling (Scholomance)", "zone": "Scholomance",
        "aliases": ["darkmaster gandling", "dunkelmeister gandling"],
        "timers": [
            {"key": "tp", "label": "Schattenportal (Raum-Teleport)", "cd": 28, "first": 18, "cat": "phase", "urgency": 3, "sound": "urgent",
             "triggers": ["shadow portal", "schattenportal"], "warn": "TELEPORT — Raum schnell clearen!"},
            {"key": "curse", "label": "Fluch des Dunkelmeisters (Bannen!)", "cd": 20, "first": 12, "cat": "curse", "urgency": 2, "sound": "dispel",
             "triggers": ["curse of the darkmaster", "fluch des dunkelmeisters"], "warn": "FLUCH — Sofort bannen!"},
        ],
    },
    {
        "id": "dng_balnazzar", "name": "Balnazzar (Stratholme Live)", "zone": "Stratholme",
        "aliases": ["balnazzar", "grand crusader dathrohan", "oberster kreuzfahrer dathrohan"],
        "timers": [
            {"key": "mc", "label": "Beherrschung (Gedankenkontrolle!)", "cd": 22, "first": 16, "cat": "interrupt", "urgency": 3, "sound": "urgent",
             "triggers": ["domination", "beherrschung"], "warn": "GEDANKENKONTROLLE — Sheepen / Bannen!"},
            {"key": "sleep", "label": "Schlaf (Magie bannen)", "cd": 18, "first": 10, "cat": "curse", "urgency": 2, "sound": "dispel",
             "triggers": ["sleep", "schlaf"], "warn": "SCHLAF — Magie bannen!"},
        ],
    },
    {
        "id": "dng_rivendare", "name": "Baron Totenschwur (Stratholme Untot)", "zone": "Stratholme",
        "aliases": ["baron rivendare", "baron totenschwur"],
        "timers": [
            {"key": "skels", "label": "Skelette beschwören (AoE!)", "cd": 30, "first": 20, "cat": "phase", "urgency": 3, "sound": "urgent",
             "triggers": ["raise dead", "tote erwecken"], "warn": "SKELETTE — Sofort AoE (sonst Boss-Heilung)!"},
            {"key": "pact", "label": "Todespakt (Heilung verhindern!)", "cd": 24, "first": 22, "cat": "special", "urgency": 3, "sound": "urgent",
             "triggers": ["death pact", "todespakt"], "warn": "TODESPAKT — Skelette töten!"},
        ],
    },
]


# ============================================================================
# 3. Automatic Spell Classifier (for Forever DB2 Spells & DataDump Mob Casts)
# ============================================================================

_CLASSIFIER_PATTERNS: List[Tuple[re.Pattern[str], str, int, str, str, str]] = [
    # (regex, cat, urgency, sound, scope, warn_template)
    (re.compile(r"\b(heal\w*|heilung\w*|mending|besserung|rejuvenat\w*|verjüngung|regrowth|nachwachsen|renew\w*|erneuerung)", re.I),
     "interrupt", 3, "interrupt", "cast", "SOFORT UNTERBRECHEN: {name}!"),
    (re.compile(r"\b(mind control|gedankenkontrolle|dominat\w*|beherrschung|possess\w*|polymorph\w*|verwandlung|hex\w*|verhexung)", re.I),
     "interrupt", 3, "urgent", "cast", "DRINGEND KICKEN: {name}!"),
    (re.compile(r"\b(fear|furcht|psychic scream|psychischer schrei|panic|panik|bellowing roar|terrifying screech)", re.I),
     "interrupt", 3, "urgent", "any", "ACHTUNG FURCHT: {name}!"),
    (re.compile(r"\b(reflect\w*|reflexion|retaliat\w*|gegenschlag|damage shield|schadensschild)", re.I),
     "special", 3, "urgent", "any", "SCHADEN/ZAUBER STOPPEN: {name}!"),
    (re.compile(r"\b(enrag\w*|wutanfall|frenz\w*|raserei|berserk\w*)", re.I),
     "tank", 3, "urgent", "any", "WUTANFALL / RASEREI: {name}!"),
    (re.compile(r"\b(explod\w*|explos\w*|self[- ]destruct\w*|selbstzerstörung|detonat\w*|living bomb|lebende bombe)", re.I),
     "aoe", 3, "urgent", "any", "SOFORT WEG: {name}!"),
    (re.compile(r"\b(whirlwind|wirbelwind|flamestrike|flammenstoß|pyroblast|pyroschlag|volley|salve)", re.I),
     "aoe", 3, "avoid", "any", "RAUS / KICKEN: {name}!"),
    (re.compile(r"\b(blizzard|rain of fire|feuerregen|hellfire|höllenfeuer|breath|atem|nova|earthquake|erdbeben|stomp|kriegsdonner|cloud|wolke)", re.I),
     "aoe", 2, "avoid", "any", "ACHTUNG AoE: {name}!"),
    (re.compile(r"\b(curse|fluch|mana burn|manabrand|drain mana|veil of shadow|schleier)", re.I),
     "curse", 2, "dispel", "any", "BANNEN / KICKEN: {name}!"),
    (re.compile(r"\b(summon\w*|beschwör\w*|raise dead|tote erwecken|resurrect\w*|auferstehung|portal)", re.I),
     "phase", 2, "important", "cast", "ADDS / BESCHWÖRUNG: {name}!"),
    (re.compile(r"\b(mortal strike|tödlicher stoß|execute|hinrichten|knock away|wegschlagen|disarm\w*|entwaffn\w*)", re.I),
     "tank", 2, "important", "any", "TANK-WARNUNG: {name}!"),
    (re.compile(r"\b(sleep|schlaf|slumber|schlummer|banish\w*|verbannen|silenc\w*|stille)", re.I),
     "interrupt", 2, "interrupt", "cast", "UNTERBRECHEN: {name}!"),
]


def classify_enemy_spell(spell_name: str, spell_desc: str = "") -> Optional[Dict[str, Any]]:
    """Classify an arbitrary spell name/description into a DBM rule, or None if harmless."""
    name = (spell_name or "").strip()
    if not name or len(name) < 3:
        return None
    hay = f"{name} {spell_desc or ''}"
    for rx, cat, urgency, sound, scope, warn_tpl in _CLASSIFIER_PATTERNS:
        if rx.search(hay):
            return {
                "match": name.lower(),
                "cat": cat,
                "urgency": urgency,
                "sound": sound,
                "scope": scope,
                "warn": warn_tpl.format(name=name),
            }
    return None


def build_dbm_dataset(
    spells: Optional[Dict[int, Dict[str, Any]]] = None,
    npcs: Optional[Dict[int, Dict[str, Any]]] = None,
    dump_data: Optional[Dict[str, Any]] = None,
) -> Dict[str, Any]:
    """Compile the complete Warcraft Forever DBM dataset from Python + DataDumps."""
    # 1. Start with curated universal rules (deduplicated by match)
    rules_by_match: Dict[str, Dict[str, Any]] = {}
    ordered_rules: List[Dict[str, Any]] = []
    spell_id_rules: Dict[int, Dict[str, Any]] = {}

    def _add_rule(rule: Dict[str, Any]) -> None:
        m = str(rule.get("match") or "").strip().lower()
        if not m:
            return
        if m not in rules_by_match:
            clean = {
                "match": m,
                "cat": str(rule.get("cat") or "special"),
                "urgency": int(rule.get("urgency") or 2),
                "sound": str(rule.get("sound") or "important"),
                "scope": str(rule.get("scope") or "any"),
                "warn": str(rule.get("warn") or ""),
            }
            rules_by_match[m] = clean
            ordered_rules.append(clean)

    for r in CURATED_UNIVERSAL_RULES:
        _add_rule(r)

    # 2. Scan Warcraft Forever Spells DB (DB2 / seed / DataDump) to auto-index spell IDs
    auto_classified_spells = 0
    if spells:
        for sid, sdata in sorted(spells.items()):
            if not isinstance(sdata, dict):
                continue
            sname = str(sdata.get("name") or "").strip()
            sdesc = str(sdata.get("desc") or "").strip()
            if not sname:
                continue
            # Match existing curated rule first, else classify automatically
            low = sname.lower()
            matched_rule: Optional[Dict[str, Any]] = None
            for cr in CURATED_UNIVERSAL_RULES:
                if cr["match"] in low:
                    matched_rule = cr
                    break
            if matched_rule is None:
                matched_rule = classify_enemy_spell(sname, sdesc)
                if matched_rule is not None:
                    auto_classified_spells += 1
            if matched_rule is not None:
                spell_id_rules[int(sid)] = {
                    "name": sname,
                    "cat": matched_rule["cat"],
                    "urgency": matched_rule["urgency"],
                    "sound": matched_rule["sound"],
                    "scope": matched_rule["scope"],
                    "warn": matched_rule["warn"],
                }

    # 3. Compile empirically recorded mob abilities from DataDumps (--import-dump)
    learned_mobs: List[Dict[str, Any]] = []
    mob_abilities_src = (dump_data or {}).get("mob_abilities") or {}
    if isinstance(mob_abilities_src, dict):
        for npc_key, mrec in sorted(mob_abilities_src.items(), key=lambda kv: str(kv[0])):
            if not isinstance(mrec, dict):
                continue
            mname = str(mrec.get("name") or f"Mob #{npc_key}").strip()
            mzone = str(mrec.get("zone") or "Azeroth").strip()
            mcls = str(mrec.get("cls") or "normal").strip()
            sp_map = mrec.get("spells") or {}
            if not isinstance(sp_map, dict) or not sp_map:
                continue
            timers: List[Dict[str, Any]] = []
            for sp_key, srec in sp_map.items():
                if not isinstance(srec, dict):
                    continue
                sp_name = str(srec.get("name") or sp_key).strip()
                if not sp_name:
                    continue
                cls_rule = classify_enemy_spell(sp_name)
                if cls_rule is None:
                    # Still warn on empirically observed boss/elite casts even if custom Forever spell!
                    is_important_mob = mcls in ("worldboss", "boss", "elite", "rareelite")
                    cls_rule = {
                        "match": sp_name.lower(),
                        "cat": "special" if is_important_mob else "interrupt",
                        "urgency": 2 if is_important_mob else 1,
                        "sound": "important" if is_important_mob else "none",
                        "scope": "cast",
                        "warn": f"FÄHIGKEIT: {sp_name}!" if is_important_mob else "",
                    }
                else:
                    _add_rule(cls_rule)

                sid_val = int(srec.get("id") or 0)
                if sid_val > 0:
                    spell_id_rules[sid_val] = {
                        "name": sp_name,
                        "cat": cls_rule["cat"],
                        "urgency": cls_rule["urgency"],
                        "sound": cls_rule["sound"],
                        "scope": cls_rule["scope"],
                        "warn": cls_rule["warn"],
                    }

                est_cd = int(round(float(srec.get("avgCd") or 0)))
                timers.append({
                    "key": re.sub(r"[^a-z0-9_]", "", sp_name.lower().replace(" ", "_"))[:24] or "spell",
                    "label": sp_name,
                    "cd": max(0, est_cd),
                    "first": max(0, est_cd // 2) if est_cd > 0 else 0,
                    "cat": cls_rule["cat"],
                    "urgency": cls_rule["urgency"],
                    "sound": cls_rule["sound"],
                    "triggers": [sp_name.lower()],
                    "warn": cls_rule["warn"],
                })
            if timers:
                learned_mobs.append({
                    "id": f"dump_npc_{npc_key}",
                    "name": f"{mname} ({mzone})",
                    "zone": mzone,
                    "aliases": [mname.lower()],
                    "timers": timers,
                    "source": "datadump",
                })

    # 4. Build Groups (Strictly Warcraft Forever — NO unreleased Classic Raids!)
    groups: Dict[str, Dict[str, Any]] = {
        "allmobs": {
            "key": "allmobs",
            "name": "Alle Mobs & Fähigkeiten (Universal)",
            "subtitle": "Automatische Warnungen + Warntöne für ALLE Gegner (Open World, Elite, Dungeon-Trash & Bosse)",
            "bosses": [
                {
                    "id": "univ_heals",
                    "name": "Gegnerische Heilungen (DRINGEND · Ton: Unterbrechen)",
                    "aliases": [],
                    "timers": [{"key": "heal", "label": "Große Heilung / Welle der Heilung / Kettenheilung [KICK!]", "cd": 0, "first": 0, "cat": "interrupt", "urgency": 3, "sound": "interrupt", "triggers": []}],
                },
                {
                    "id": "univ_cc",
                    "name": "CC & Kontroll-Zauber (DRINGEND · Alarmton)",
                    "aliases": [],
                    "timers": [{"key": "cc", "label": "Gedankenkontrolle / Verwandlung / Furcht / Verhexung [SOFORT KICKEN!]", "cd": 0, "first": 0, "cat": "interrupt", "urgency": 3, "sound": "urgent", "triggers": []}],
                },
                {
                    "id": "univ_reflect",
                    "name": "Reflexion, Bomben & Explosionen (DRINGEND · Alarmton)",
                    "aliases": [],
                    "timers": [{"key": "ref", "label": "Magiereflexion / Gegenschlag / Explodieren [STOP / RAUS!]", "cd": 0, "first": 0, "cat": "special", "urgency": 3, "sound": "urgent", "triggers": []}],
                },
                {
                    "id": "univ_aoe",
                    "name": "AoE, Wirbelwind & Salven (DRINGEND/WICHTIG · Ton)",
                    "aliases": [],
                    "timers": [{"key": "aoe", "label": "Wirbelwind / Flammenstoß / Schattenblitzsalve / Pyroschlag / Atem [RAUS!]", "cd": 0, "first": 0, "cat": "aoe", "urgency": 3, "sound": "avoid", "triggers": []}],
                },
                {
                    "id": "univ_enrage",
                    "name": "Wutanfall, Raserei & Tank-Treffer (DRINGEND · Ton)",
                    "aliases": [],
                    "timers": [{"key": "enr", "label": "Wutanfall / Raserei / Tödlicher Stoß / Entwaffnen [TANK-CD!]", "cd": 0, "first": 0, "cat": "tank", "urgency": 3, "sound": "urgent", "triggers": []}],
                },
                {
                    "id": "univ_dispel",
                    "name": "Flüche, Manabrand, Beschwörungen & Flucht (WICHTIG · Ton)",
                    "aliases": [],
                    "timers": [{"key": "disp", "label": "Fluch / Manabrand / Beschwörung / Gegner flieht [BANNEN / STUN!]", "cd": 0, "first": 0, "cat": "curse", "urgency": 2, "sound": "dispel", "triggers": []}],
                },
            ],
        },
        "dungeons": {
            "key": "dungeons",
            "name": "5-Spieler Dungeons (Forever)",
            "subtitle": "Alle veröffentlichten Warcraft Forever 5-Spieler-Instanzen (RFC bis Stratholme/Scholo/UBRS)",
            "bosses": FOREVER_DUNGEON_BOSSES,
        },
        "learned": {
            "key": "learned",
            "name": "Gelernte Forever-Mobs & Raids (DataDump)",
            "subtitle": (
                f"{len(learned_mobs)} Mobs aus DataDump eingelesen · Forever-Raids erscheinen hier automatisch, "
                "sobald sie veröffentlicht & per DataDump + Python-Skript erfasst werden!"
            ),
            "bosses": learned_mobs,
        },
        "pvp": {
            "key": "pvp",
            "name": "PvP & Schlachtfelder",
            "subtitle": "Arathibecken · Alteractal · Kriegshymnenschlucht",
            "bosses": [
                {
                    "id": "pvp_bg",
                    "name": "Schlachtfeld-Timer (AB / AV / WSG)",
                    "aliases": [],
                    "timers": [
                        {"key": "ab_cap", "label": "Arathi Basis-Eroberung (60s)", "cd": 60, "first": 0, "cat": "pvp", "urgency": 2, "sound": "important", "triggers": ["claims the", "hat die", "hat den", "hat das", "erobert"]},
                        {"key": "av_cap", "label": "Alterac Turm/Friedhof (4m)", "cd": 240, "first": 0, "cat": "pvp", "urgency": 2, "sound": "important", "triggers": ["is under attack", "wird angegriffen"]},
                    ],
                }
            ],
        },
    }

    return {
        "version": "2.3.0",
        "targetClient": "1.60.1",
        "generatedAt": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "raidsReleased": False,
        "raidsNotice": "Warcraft Forever Raids sind noch nicht veröffentlicht. Keine ungeprüften Classic-Raid-Timer enthalten — echte Forever-Bosse werden über DataDump + Python-Skript erzeugt.",
        "groupOrder": ["allmobs", "dungeons", "learned", "pvp"],
        "groups": groups,
        "spellRules": ordered_rules,
        "spellIdRules": spell_id_rules,
        "stats": {
            "universalRules": len(ordered_rules),
            "spellIdRules": len(spell_id_rules),
            "dungeonBosses": len(FOREVER_DUNGEON_BOSSES),
            "learnedMobs": len(learned_mobs),
            "autoClassifiedSpells": auto_classified_spells,
        },
    }


def _lua_escape(val: str) -> str:
    return val.replace("\\", "\\\\").replace('"', '\\"').replace("\r", " ").replace("\n", " ")


def _to_lua(val: Any) -> str:
    if val is None:
        return "nil"
    if isinstance(val, bool):
        return "true" if val else "false"
    if isinstance(val, (int, float)):
        return str(val)
    if isinstance(val, str):
        return f'"{_lua_escape(val)}"'
    if isinstance(val, (list, tuple)):
        return "{" + ",".join(_to_lua(v) for v in val) + "}"
    if isinstance(val, dict):
        parts = []
        for k in sorted(val.keys(), key=lambda x: (0, x) if isinstance(x, int) else (1, str(x))):
            v = val[k]
            if v is None:
                continue
            if isinstance(k, str) and re.match(r"^[A-Za-z_][A-Za-z0-9_]*$", k):
                parts.append(f"{k}={_to_lua(v)}")
            else:
                parts.append(f"[{_to_lua(k)}]={_to_lua(v)}")
        return "{" + ",".join(parts) + "}"
    return f'"{_lua_escape(str(val))}"'


def write_dbm_lua_file(out_path: Path, dataset: Dict[str, Any]) -> int:
    """Write Lua 5.1 safe `PluribusDB/Data/DBMAbilities.lua`."""
    out_path.parent.mkdir(parents=True, exist_ok=True)
    lines: List[str] = [
        "-- PluribusDB :: Python-Generated Universal DBM Ability & Alert Database (Warcraft Forever 1.60.1)",
        "-- Auto-generated by tools/dbm_builder.py via tools/fetch_wowhead_db.py -- DO NOT hand-edit.",
        "-- Covers ALL mobs with abilities (Open World, Elites, Dungeon Trash, 5-Man Bosses, DataDump-learned Mobs).",
        "-- Deliberately excludes unreleased Classic Era raids until Forever raids launch & are verified.",
        "local DB = _G.PluribusDB",
        "local D = {",
        f'  version = "{_lua_escape(str(dataset.get("version", "2.3.0")))}",',
        f'  targetClient = "{_lua_escape(str(dataset.get("targetClient", "1.60.1")))}",',
        f'  generatedAt = "{_lua_escape(str(dataset.get("generatedAt", "")))}",',
        f'  raidsReleased = {"true" if dataset.get("raidsReleased") else "false"},',
        f'  raidsNotice = "{_lua_escape(str(dataset.get("raidsNotice", "")))}",',
        f'  groupOrder = {_to_lua(dataset.get("groupOrder", []))},',
        f'  stats = {_to_lua(dataset.get("stats", {}))},',
        "  groups = {},",
        "  spellRules = {},",
        "  spellIdRules = {},",
        "}",
        "_G.PluribusDBMAbilitiesDB = D",
        "if DB then DB.DBM = D end",
        "local function _c(fn) fn(D) end",
    ]

    # Emit groups
    for gkey in dataset.get("groupOrder", []):
        grp = (dataset.get("groups") or {}).get(gkey)
        if not grp:
            continue
        lines.append("_c(function(d)")
        lines.append(f"d.groups[{_to_lua(gkey)}]={_to_lua(grp)}")
        lines.append("end)")

    # Emit spellRules in chunks of 60
    srules = dataset.get("spellRules") or []
    for i in range(0, len(srules), 60):
        batch = srules[i : i + 60]
        lines.append("_c(function(d)")
        for idx, r in enumerate(batch, start=i + 1):
            lines.append(f"d.spellRules[{idx}]={_to_lua(r)}")
        lines.append("end)")

    # Emit spellIdRules in chunks of 200
    id_items = sorted((dataset.get("spellIdRules") or {}).items())
    for i in range(0, len(id_items), 200):
        batch = id_items[i : i + 200]
        lines.append("_c(function(d)")
        for sid, r in batch:
            lines.append(f"d.spellIdRules[{int(sid)}]={_to_lua(r)}")
        lines.append("end)")

    lines.append("")
    content = "\n".join(lines)
    try:
        import sync_manager as _sm
        _, nbytes = _sm.write_text_if_changed(out_path, content, ignore_timestamp=True)
        return nbytes
    except Exception:
        out_path.write_text(content, encoding="utf-8")
        return len(content.encode("utf-8"))


def run_dbm_self_test() -> List[str]:
    """Verify Python DBM generator: universal rules, urgency/sound tiers, no bogus Classic raids, DataDump ingestion."""
    failures: List[str] = []
    mock_spells = {
        2060: {"name": "Greater Heal", "desc": "Heals target for a large amount."},
        118: {"name": "Polymorph", "desc": "Transforms enemy into a sheep."},
        99991: {"name": "Forever Arcane Detonation", "desc": "Explodes dealing heavy AoE damage."},
    }
    mock_dump = {
        "mob_abilities": {
            "44444": {
                "name": "Forever Test Warden",
                "zone": "Elwynn Forest",
                "cls": "elite",
                "spells": {
                    "Shadow Bolt Volley": {"id": 9091, "name": "Shadow Bolt Volley", "castSec": 2.0, "avgCd": 14, "count": 5},
                    "Custom Forever Slam": {"id": 9092, "name": "Custom Forever Slam", "castSec": 1.5, "avgCd": 18, "count": 3},
                },
            }
        }
    }
    ds = build_dbm_dataset(spells=mock_spells, dump_data=mock_dump)

    # 1. Must NOT include unreleased Classic raids (mc, bwl, aq40, naxx)
    for forbidden_raid in ("mc", "onyxia", "bwl", "zg", "aq20", "aq40", "naxx"):
        if forbidden_raid in ds.get("groups", {}):
            failures.append(f"DBM builder must not include unreleased raid group '{forbidden_raid}'")

    # 2. Must have universal rules with urgency 3 + sound alerts
    rules = ds.get("spellRules") or []
    if len(rules) < 80:
        failures.append(f"Expected >=80 universal mob ability rules, got {len(rules)}")
    urgent_rules = [r for r in rules if r.get("urgency", 0) >= 3 and r.get("sound") not in ("", "none")]
    if len(urgent_rules) < 25:
        failures.append(f"Expected >=25 urgent rules with sound alerts, got {len(urgent_rules)}")

    # 3. Must classify custom Forever spells + DataDump mob abilities
    if 99991 not in ds.get("spellIdRules", {}):
        failures.append("DBM builder failed to auto-classify custom Forever spell 99991")
    learned = (ds.get("groups", {}).get("learned") or {}).get("bosses") or []
    if not any("Forever Test Warden" in b.get("name", "") for b in learned):
        failures.append("DBM builder failed to compile DataDump-recorded mob abilities into 'learned' group")

    # 4. Lua export check
    import tempfile
    with tempfile.TemporaryDirectory() as tmpd:
        p = Path(tmpd) / "DBMAbilities.lua"
        nbytes = write_dbm_lua_file(p, ds)
        txt = p.read_text(encoding="utf-8")
        if nbytes < 1000 or "_G.PluribusDBMAbilitiesDB" not in txt or "spellRules" not in txt:
            failures.append("Generated DBMAbilities.lua missing expected Lua exports")

    return failures
