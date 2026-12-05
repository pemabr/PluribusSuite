import os
import re
import time
import json
import itertools
import urllib.parse
import requests
import torch

FOREVER_CACHE_FILE = "Forever_Cache.json"
FOREVER_CACHE_URL = (
    "https://raw.githubusercontent.com/Napalmsteak/WoW-Classic-Item-Caches/main/"
    + urllib.parse.quote("Forever Cache.json")
)
EXPORT_JSON_PATH = "gearjudge_export.json"

# ==============================================================================
# QUALITÄTS-PARAMETER (FÜR ÜBER-NACHT-LAUF AUF RTX 3070 OPTIMIERT)
# ==============================================================================
CANDIDATES_PER_SLOT = 15    # Diverse Top-Items pro Slot (Raw, Hit, Crit, Haste, Special)
ENCHANTS_PER_SLOT = 2       # Top-N Verzauberungen pro Slot werden mitoptimiert
BEAM_WIDTH = 50_000         # Parallele Top-Sets auf der GPU pro Schritt (~80-150 MB VRAM)
TARGET_LEVELS = [20, 30, 40, 50, 60]  # Für kompletten Nachtlauf: list(range(1, 61))

# ==============================================================================
# 1. WOW FOREVER REGELWERK
# ==============================================================================

CLASS_MASKS = {
    "Warrior": 1, "Paladin": 2, "Hunter": 4, "Rogue": 8,
    "Priest": 16, "Shaman": 64, "Mage": 128, "Warlock": 256, "Druid": 1024
}

RACES_BY_CLASS = {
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

ROLES_BY_CLASS = {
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

RELIC_SUBCLASS_BY_CLASS = {"Paladin": 7, "Druid": 8, "Shaman": 9}

def get_allowed_armor(wow_class: str, level: int):
    if wow_class in ["Warrior", "Paladin"]:
        return [1, 2, 3, 4] if level >= 40 else [1, 2, 3]
    if wow_class in ["Hunter", "Shaman"]:
        return [1, 2, 3] if level >= 40 else [1, 2]
    if wow_class in ["Rogue", "Druid"]:
        return [1, 2]
    return [1]

WEAPON_PROFICIENCIES = {
    "Druid":   [4, 5, 10, 13, 15],
    "Warrior": [0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 13, 14, 15, 18],
    "Paladin": [0, 1, 4, 5, 6, 7, 8, 14],
    "Rogue":   [0, 2, 3, 4, 7, 13, 15, 18],
    "Hunter":  [0, 1, 2, 3, 6, 7, 8, 10, 13, 15, 18],
    "Priest":  [4, 15, 19],
    "Mage":    [7, 10, 15, 19],
    "Warlock": [7, 10, 15, 19],
    "Shaman":  [0, 1, 4, 5, 10, 13, 14, 15]
}

CAN_DUAL_WIELD = {
    "Warrior": lambda lvl: lvl >= 20,
    "Rogue":   lambda lvl: lvl >= 10,
    "Hunter":  lambda lvl: lvl >= 20,
    "Druid":   lambda lvl: False,
    "Paladin": lambda lvl: False,
    "Priest":  lambda lvl: False,
    "Shaman":  lambda lvl: False,
    "Mage":    lambda lvl: False,
    "Warlock": lambda lvl: False
}

STAT_KEYS = [
    "str", "agi", "sta", "int", "spi", "ap", "feral_ap", "crit", "hit",
    "haste", "sp", "heal", "wpn_dps", "armor", "defense", "special_dps_bonus"
]
NUM_STATS = len(STAT_KEYS)

SLOT_NAME_TO_ID = {
    "Head": 1, "Neck": 2, "Shoulder": 3, "Back": 16, "Chest": 5, "Wrist": 9,
    "Hands": 10, "Waist": 6, "Legs": 7, "Feet": 8, "Finger": 11, "Trinket": 12,
    "One-Hand": 13, "Main Hand": 21, "Off Hand": 22, "Held In Off-hand": 23,
    "Two-Hand": 17, "Ranged": 15, "Relic": 28, "Thrown": 25
}

# ==============================================================================
# 2. CLASSIC ERA ENCHANTS & SPECIAL EFFECTS
# ==============================================================================

ENCHANTS_BY_SLOT = {
    "HeadSlot": [
        {"id": 2543, "name": "Lesser Arcanum of Rapidity (+1% Haste)", "stats": {"haste": 1.0}},
        {"id": 1506, "name": "Lesser Arcanum of Voracity (+8 Str)", "stats": {"str": 8.0}},
        {"id": 1508, "name": "Lesser Arcanum of Voracity (+8 Agi)", "stats": {"agi": 8.0}},
        {"id": 2583, "name": "Presence of Might (+10 Sta/+10 Def)", "stats": {"sta": 10.0, "defense": 10.0}},
        {"id": 2588, "name": "Presence of Sight (+18 SP/+1% Hit)", "stats": {"sp": 18.0, "hit": 1.0}},
        {"id": 2590, "name": "Prophetic Aura (+24 Heal/+10 Sta)", "stats": {"heal": 24.0, "sta": 10.0}},
        {"id": 2586, "name": "Falcon's Call (+24 RAP/+10 Sta/+1% Hit)", "stats": {"ap": 24.0, "sta": 10.0, "hit": 1.0}},
    ],
    "ShoulderSlot": [
        {"id": 2717, "name": "Might of the Scourge (+26 AP/+1% Crit)", "stats": {"ap": 26.0, "crit": 1.0}},
        {"id": 2721, "name": "Power of the Scourge (+15 SP/+1% Crit)", "stats": {"sp": 15.0, "crit": 1.0}},
        {"id": 2715, "name": "Resilience of the Scourge (+31 Heal)", "stats": {"heal": 31.0}},
        {"id": 2716, "name": "Fortitude of the Scourge (+16 Sta/+100 Armor)", "stats": {"sta": 16.0, "armor": 100.0}},
        {"id": 2606, "name": "Zandalar Signet of Might (+30 AP)", "stats": {"ap": 30.0}},
        {"id": 2605, "name": "Zandalar Signet of Mojo (+18 SP)", "stats": {"sp": 18.0}},
        {"id": 2604, "name": "Zandalar Signet of Serenity (+33 Heal)", "stats": {"heal": 33.0}},
    ],
    "BackSlot": [
        {"id": 849,  "name": "Lesser Agility (+3 Agi)", "stats": {"agi": 3.0}},
        {"id": 1889, "name": "Superior Defense (+70 Armor)", "stats": {"armor": 70.0}},
    ],
    "ChestSlot": [
        {"id": 1891, "name": "Greater Stats (+4 All Stats)", "stats": {"str": 4.0, "agi": 4.0, "sta": 4.0, "int": 4.0, "spi": 4.0}},
        {"id": 1892, "name": "Major Health (+100 HP)", "stats": {"sta": 10.0}},
    ],
    "WristSlot": [
        {"id": 1885, "name": "Superior Strength (+9 Str)", "stats": {"str": 9.0}},
        {"id": 1886, "name": "Superior Stamina (+9 Sta)", "stats": {"sta": 9.0}},
        {"id": 2566, "name": "Healing Power (+24 Heal)", "stats": {"heal": 24.0}},
        {"id": 1883, "name": "Greater Intellect (+7 Int)", "stats": {"int": 7.0}},
    ],
    "HandsSlot": [
        {"id": 2564, "name": "Superior Agility (+15 Agi)", "stats": {"agi": 15.0}},
        {"id": 927,  "name": "Greater Strength (+7 Str)", "stats": {"str": 7.0}},
        {"id": 931,  "name": "Minor Haste (+1% Haste)", "stats": {"haste": 1.0}},
        {"id": 2617, "name": "Shadow/Fire/Frost Power (+20 SP)", "stats": {"sp": 20.0}},
        {"id": 2616, "name": "Healing Power (+30 Heal)", "stats": {"heal": 30.0}},
    ],
    "LegsSlot": [
        {"id": 2543, "name": "Lesser Arcanum of Rapidity (+1% Haste)", "stats": {"haste": 1.0}},
        {"id": 1506, "name": "Lesser Arcanum of Voracity (+8 Str)", "stats": {"str": 8.0}},
        {"id": 1508, "name": "Lesser Arcanum of Voracity (+8 Agi)", "stats": {"agi": 8.0}},
        {"id": 2583, "name": "Presence of Might (+10 Sta/+10 Def)", "stats": {"sta": 10.0, "defense": 10.0}},
        {"id": 2588, "name": "Presence of Sight (+18 SP/+1% Hit)", "stats": {"sp": 18.0, "hit": 1.0}},
        {"id": 2590, "name": "Prophetic Aura (+24 Heal/+10 Sta)", "stats": {"heal": 24.0, "sta": 10.0}},
    ],
    "FeetSlot": [
        {"id": 1887, "name": "Greater Agility (+7 Agi)", "stats": {"agi": 7.0}},
        {"id": 929,  "name": "Greater Stamina (+7 Sta)", "stats": {"sta": 7.0}},
        {"id": 911,  "name": "Minor Speed", "stats": {"agi": 1.0}},
    ],
    "Weapon1H": [
        {"id": 1900, "name": "Crusader (~35 Avg Str)", "stats": {"str": 35.0}},
        {"id": 2564, "name": "Agility (+15 Agi)", "stats": {"agi": 15.0}},
        {"id": 2504, "name": "Spell Power (+30 SP)", "stats": {"sp": 30.0}},
        {"id": 2505, "name": "Healing Power (+55 Heal)", "stats": {"heal": 55.0}},
    ],
    "Weapon2H": [
        {"id": 2646, "name": "Agility (+25 Agi)", "stats": {"agi": 25.0}},
        {"id": 1900, "name": "Crusader (~35 Avg Str)", "stats": {"str": 35.0}},
        {"id": 2504, "name": "Spell Power (+30 SP)", "stats": {"sp": 30.0}},
        {"id": 2505, "name": "Healing Power (+55 Heal)", "stats": {"heal": 55.0}},
    ],
    "WeaponFeral": [
        {"id": 2523, "name": "Iron Counterweight (+3% Haste)", "stats": {"haste": 3.0}},
        {"id": 2646, "name": "Agility (+25 Agi)", "stats": {"agi": 25.0}},
    ],
    "Shield": [
        {"id": 929,  "name": "Greater Stamina (+7 Sta)", "stats": {"sta": 7.0}},
        {"id": 1890, "name": "Superior Spirit (+9 Spi)", "stats": {"spi": 9.0}},
    ],
    "RangedWeapon": [
        {"id": 2523, "name": "Biznicks 247x128 Accurascope (+3% Hit)", "stats": {"hit": 3.0}},
        {"id": 664,  "name": "Sniper Scope (+7 Dmg)", "stats": {"wpn_dps": 2.5}},
    ]
}

SPECIAL_EFFECTS = {
    9449:  {"haste": 25.0, "special_dps_bonus": 45.0},   # Manual Crowd Pummeler
    11815: {"special_dps_bonus": 22.0},                  # Hand of Justice
    11684: {"special_dps_bonus": 35.0},                  # Ironfoe
    14551: {"hit": 3.0, "special_dps_bonus": 18.0},      # Edgemaster's Handguards
    22397: {"ap": 30.0},                                 # Idol of Brutality
}

# ==============================================================================
# 3. GPU-ERKENNUNG
# ==============================================================================

def get_compute_device():
    if torch.cuda.is_available():
        print(f"[*] GPU aktiv (CUDA): {torch.cuda.get_device_name(0)}")
        return torch.device("cuda")
    try:
        import torch_directml
        print("[*] GPU aktiv (DirectML)")
        return torch_directml.device()
    except ImportError:
        pass
    print("[!] Läuft auf CPU.")
    return torch.device("cpu")

# ==============================================================================
# 4. DATENBANK LADEN & PARSEN
# ==============================================================================

def parse_stats_from_tooltip(html: str) -> dict:
    text = re.sub(r"<!--.*?-->", "", html or "")
    text = re.sub(r"<[^>]+>", " ", text)
    text = re.sub(r"\s+", " ", text)

    def find_sum(pattern):
        total = 0.0
        for m in re.findall(pattern, text, re.IGNORECASE):
            val = m if isinstance(m, str) else next((x for x in m if x), "")
            if val:
                total += float(val.replace(",", ""))
        return total

    stats = {k: 0.0 for k in STAT_KEYS}
    stats["str"] = find_sum(r"\+(\d+)\s+Strength")
    stats["agi"] = find_sum(r"\+(\d+)\s+Agility")
    stats["sta"] = find_sum(r"\+(\d+)\s+Stamina")
    stats["int"] = find_sum(r"\+(\d+)\s+Intellect")
    stats["spi"] = find_sum(r"\+(\d+)\s+Spirit")
    stats["armor"] = find_sum(r"\+?(\d+)\s+Armor")
    stats["defense"] = find_sum(r"(?:Increased Defense \+|Increases defense rating by )(\d+(?:,\d+)?)")
    stats["ap"] = find_sum(r"\+(\d+)\s+Attack Power(?! in Cat| against)")
    stats["feral_ap"] = find_sum(r"\+(\d+)\s+Attack Power in Cat, Bear")
    stats["crit"] = find_sum(r"chance to get a critical strike(?: with spells)? by (\d+(?:\.\d+)?)%")
    stats["hit"] = find_sum(r"chance to hit(?: with spells)? by (\d+(?:\.\d+)?)%")
    stats["haste"] = find_sum(r"attack speed by (\d+(?:\.\d+)?)%")
    stats["sp"] = (
        find_sum(r"Increases damage and healing done by magical spells and effects by up to (\d+)")
        + find_sum(r"and damage done by up to (\d+) for all magical spells")
    )
    stats["heal"] = (
        find_sum(r"Increases healing done by (?:spells and effects by )?up to (\d+)")
        + find_sum(r"Increases damage and healing done by magical spells and effects by up to (\d+)")
    )

    dps_match = re.search(r"\((\d+(?:\.\d+)?)\s+damage per second\)", text, re.IGNORECASE)
    if dps_match:
        stats["wpn_dps"] = float(dps_match.group(1))
    return stats

def parse_req_class_mask(html: str) -> int:
    text = re.sub(r"<[^>]+>", " ", html or "")
    m = re.search(r"Classes:\s*([A-Za-z,\s]+?)(?:Requires|Equip:|Use:|Set:|$)", text)
    if not m:
        return 0
    mask = 0
    for cls_name, bit in CLASS_MASKS.items():
        if cls_name in m.group(1):
            mask |= bit
    return mask

def load_all_forever_items() -> list:
    if not os.path.exists(FOREVER_CACHE_FILE):
        print("[*] Lade komplette WoW-Forever-Datenbank herunter...")
        resp = requests.get(FOREVER_CACHE_URL, timeout=60)
        resp.raise_for_status()
        with open(FOREVER_CACHE_FILE, "wb") as f:
            f.write(resp.content)

    with open(FOREVER_CACHE_FILE, "r", encoding="utf-8") as f:
        raw_items = json.load(f)

    pool = []
    skipped = 0

    for raw in raw_items:
        item_id = int(raw.get("itemId", 0))
        name = raw.get("name", f"Item {item_id}")
        tooltip = raw.get("tooltipHtml", "")

        if (
            "[TMP]" in name
            or "[PH]" in name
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

        stats = parse_stats_from_tooltip(tooltip)
        if item_id in SPECIAL_EFFECTS:
            for k, v in SPECIAL_EFFECTS[item_id].items():
                stats[k] = stats.get(k, 0.0) + v

        pool.append({
            "id": item_id,
            "name": name,
            "slot": slot_id,
            "req_level": req_level,
            "item_level": item_level,
            "req_class": parse_req_class_mask(tooltip),
            "class_id": class_id,
            "subclass_id": subclass_id,
            "unique": "Unique" in tooltip,
            "stats": stats,
        })

    print(f"[*] {len(pool)} ausrüstbare WoW-Forever-Items geladen ({skipped} Test-/Random-Items übersprungen).\n")
    return pool

# ==============================================================================
# 5. WEIGHTS, TALENTE & DIVERSE KANDIDATEN-AUSWAHL
# ==============================================================================

def get_heuristic_weights(wow_class: str, role: str):
    w = {k: 0.0 for k in STAT_KEYS}
    if role == "melee_dps":
        if wow_class == "Druid":
            w.update({"str": 2.4, "agi": 1.6, "ap": 1.0, "feral_ap": 1.0, "crit": 26.0, "hit": 30.0, "haste": 18.0, "special_dps_bonus": 12.0})
        elif wow_class == "Warrior":
            w.update({"str": 2.0, "agi": 1.2, "ap": 1.0, "crit": 28.0, "hit": 32.0, "haste": 18.0, "wpn_dps": 14.0, "special_dps_bonus": 12.0})
        else:
            w.update({"str": 1.2, "agi": 1.9, "ap": 1.0, "crit": 28.0, "hit": 30.0, "haste": 18.0, "wpn_dps": 14.0, "special_dps_bonus": 12.0})
    elif role == "ranged_dps":
        w.update({"agi": 2.2, "ap": 1.0, "crit": 30.0, "hit": 32.0, "haste": 16.0, "wpn_dps": 18.0, "special_dps_bonus": 12.0})
    elif role == "caster_dps":
        w.update({"int": 0.4, "crit": 12.0, "hit": 16.0, "sp": 1.0, "haste": 14.0, "special_dps_bonus": 10.0})
    elif role == "healer":
        w.update({"int": 0.8, "spi": 0.9, "crit": 8.0, "heal": 1.0, "sp": 0.2})
    elif role == "tank":
        w.update({"sta": 2.5, "armor": 0.15, "defense": 4.0, "agi": 1.5, "str": 1.2, "hit": 20.0})
    return w

def get_talent_presets(wow_class: str, role: str):
    presets = {
        ("Druid", "melee_dps"): [
            {"name": "14/32/5 HotW Feral",  "str_mult": 1.20, "pred_ap_per_lvl": 1.5, "dmg_mult": 1.10, "bonus_crit": 3.0},
            {"name": "0/30/21 NS Feral",    "str_mult": 1.00, "pred_ap_per_lvl": 1.5, "dmg_mult": 1.00, "bonus_crit": 3.0},
        ],
        ("Warrior", "melee_dps"): [
            {"name": "17/34/0 DW Fury",     "flurry": 0.30, "oh_mult": 0.625, "bonus_crit": 5.0, "dmg_mult": 1.05},
            {"name": "31/20/0 2H Arms",     "flurry": 0.00, "oh_mult": 0.500, "bonus_crit": 5.0, "dmg_mult": 1.10},
        ],
        ("Rogue", "melee_dps"): [
            {"name": "19/32/0 Combat Swords",  "oh_mult": 0.75, "bonus_crit": 5.0, "bonus_hit": 5.0, "dmg_mult": 1.05},
            {"name": "15/31/5 Combat Daggers", "oh_mult": 0.75, "bonus_crit": 8.0, "bonus_hit": 5.0, "dmg_mult": 1.05},
        ],
        ("Hunter", "ranged_dps"): [
            {"name": "20/31/0 Marksmanship", "dmg_mult": 1.10, "bonus_crit": 5.0, "bonus_hit": 3.0},
            {"name": "2/31/18 Survival/MM",  "dmg_mult": 1.08, "bonus_crit": 7.0, "bonus_hit": 3.0},
        ],
        ("Mage", "caster_dps"): [
            {"name": "17/0/34 Arcane/Frost", "dmg_mult": 1.10, "bonus_crit": 6.0, "bonus_hit": 6.0},
            {"name": "2/48/1 Fire",          "dmg_mult": 1.15, "bonus_crit": 10.0, "bonus_hit": 0.0},
        ],
        ("Warlock", "caster_dps"): [
            {"name": "7/21/23 DS/Ruin",      "dmg_mult": 1.15, "bonus_crit": 5.0, "bonus_hit": 0.0},
            {"name": "30/0/21 SM/Ruin",      "dmg_mult": 1.10, "bonus_crit": 5.0, "bonus_hit": 0.0},
        ],
    }
    return presets.get((wow_class, role), [{"name": f"Standard {wow_class} {role}", "dmg_mult": 1.0, "bonus_crit": 0.0, "bonus_hit": 0.0}])

def select_diverse_candidates(scored_list: list, limit: int) -> list:
    """Wählt Top-Items nach Gesamtscore PLUS Spezialisten für Hit, Crit, Haste und Special-Effects."""
    if not scored_list:
        return []
    selected_ids = set()
    result = []

    def add_top(items_sorted, count):
        added = 0
        for _, it in items_sorted:
            if it["id"] not in selected_ids:
                selected_ids.add(it["id"])
                result.append(it)
                added += 1
                if added >= count or len(result) >= limit:
                    break

    # 1. Beste nach Roh-Score
    by_score = sorted(scored_list, key=lambda x: x[0], reverse=True)
    add_top(by_score, max(1, limit // 2))

    # 2. Beste Hit-, Crit-, Haste- & Special-Effect-Items beimischen
    for stat_key in ["hit", "crit", "haste", "special_dps_bonus"]:
        if len(result) >= limit:
            break
        by_stat = sorted(
            [x for x in scored_list if x[1]["stats"].get(stat_key, 0.0) > 0],
            key=lambda x: (x[1]["stats"][stat_key], x[0]),
            reverse=True
        )
        add_top(by_stat, 2)

    # 3. Rest mit besten Roh-Score-Items auffüllen
    if len(result) < limit:
        add_top(by_score, limit - len(result))

    return result

def pick_top_enchants(slot_key: str, weights: dict, top_n: int):
    enchants = ENCHANTS_BY_SLOT.get(slot_key, [])
    if not enchants:
        return [{"id": 0, "name": "None", "stats": {}}]
    ranked = sorted(
        enchants,
        key=lambda e: sum(e["stats"].get(k, 0.0) * weights.get(k, 0.0) for k in e["stats"]),
        reverse=True
    )
    return ranked[:top_n]

def apply_enchant(item: dict, enchant: dict):
    merged_stats = dict(item["stats"])
    for k, v in enchant["stats"].items():
        merged_stats[k] = merged_stats.get(k, 0.0) + v
    return {
        "id": item["id"],
        "name": item["name"],
        "enchant_id": enchant["id"],
        "enchant_name": enchant["name"],
        "stats": merged_stats
    }

# ==============================================================================
# 6. KANDIDATEN-AUFBEREITUNG (ALLE 17 SLOTS + MULTI-ENCHANTS)
# ==============================================================================

SINGLE_SLOT_MAP = {
    1: "HeadSlot", 2: "NeckSlot", 3: "ShoulderSlot", 16: "BackSlot",
    5: "ChestSlot", 9: "WristSlot", 10: "HandsSlot", 6: "WaistSlot",
    7: "LegsSlot", 8: "FeetSlot"
}

def build_slot_groups(item_pool: list, wow_class: str, role: str, level: int):
    class_bit = CLASS_MASKS[wow_class]
    allowed_armors = get_allowed_armor(wow_class, level)
    allowed_weapons = WEAPON_PROFICIENCIES[wow_class]
    can_dw = CAN_DUAL_WIELD[wow_class](level)
    weights = get_heuristic_weights(wow_class, role)

    single_buckets = {slot_name: [] for slot_name in SINGLE_SLOT_MAP.values()}
    rings, trinkets, mh_list, oh_list, th_list, ranged_list = [], [], [], [], [], []

    def score_item(it):
        return sum(it["stats"].get(k, 0.0) * weights[k] for k in STAT_KEYS)

    for it in item_pool:
        if it["req_level"] > level:
            continue
        if it["req_class"] > 0 and not (it["req_class"] & class_bit):
            continue

        if it["class_id"] == 4:
            sub = it["subclass_id"]
            if sub in [1, 2, 3, 4] and sub not in allowed_armors:
                continue
            if sub in [7, 8, 9] and RELIC_SUBCLASS_BY_CLASS.get(wow_class) != sub:
                continue
            if sub == 6 and 14 not in allowed_weapons:
                continue

        if it["class_id"] == 2 and it["subclass_id"] not in allowed_weapons:
            continue

        sc = score_item(it)
        slot = it["slot"]

        if slot in SINGLE_SLOT_MAP:
            single_buckets[SINGLE_SLOT_MAP[slot]].append((sc, it))
        elif slot == 11:
            rings.append((sc, it))
        elif slot == 12:
            trinkets.append((sc, it))
        elif slot in [13, 21]:
            mh_list.append((sc, it))
            if slot == 13 and can_dw:
                oh_list.append((sc, it))
        elif slot in [14, 22, 23]:
            oh_list.append((sc, it))
        elif slot == 17:
            th_list.append((sc, it))
        elif slot in [15, 25, 26, 28]:
            ranged_list.append((sc, it))

    groups = []

    for slot_name, bucket in single_buckets.items():
        diverse_items = select_diverse_candidates(bucket, CANDIDATES_PER_SLOT)
        enchants = pick_top_enchants(slot_name, weights, ENCHANTS_PER_SLOT)
        if diverse_items:
            cands = [apply_enchant(it, e) for it in diverse_items for e in enchants]
        else:
            cands = [{"id": 0, "name": "Empty", "enchant_id": 0, "enchant_name": "None", "stats": {k: 0.0 for k in STAT_KEYS}}]
        groups.append((slot_name, cands))

    # Ringe (Paare aus diversen Top-Ringen)
    ring_cands = select_diverse_candidates(rings, 10)
    ring_pairs = []
    for r1, r2 in itertools.combinations(ring_cands, 2):
        if r1["id"] == r2["id"] and r1["unique"]:
            continue
        comb = {k: r1["stats"].get(k, 0.0) + r2["stats"].get(k, 0.0) for k in STAT_KEYS}
        ring_pairs.append({"items": [r1, r2], "stats": comb})
    if not ring_pairs:
        empty = {"id": 0, "name": "Empty", "stats": {k: 0.0 for k in STAT_KEYS}}
        ring_pairs = [{"items": [empty, empty], "stats": {k: 0.0 for k in STAT_KEYS}}]
    groups.append(("Rings", ring_pairs))

    # Schmuck (Paare aus diversen Top-Trinkets)
    trink_cands = select_diverse_candidates(trinkets, 10)
    trink_pairs = []
    for t1, t2 in itertools.combinations(trink_cands, 2):
        if t1["id"] == t2["id"] and t1["unique"]:
            continue
        comb = {k: t1["stats"].get(k, 0.0) + t2["stats"].get(k, 0.0) for k in STAT_KEYS}
        trink_pairs.append({"items": [t1, t2], "stats": comb})
    if not trink_pairs:
        empty = {"id": 0, "name": "Empty", "stats": {k: 0.0 for k in STAT_KEYS}}
        trink_pairs = [{"items": [empty, empty], "stats": {k: 0.0 for k in STAT_KEYS}}]
    groups.append(("Trinkets", trink_pairs))

    # Waffen (2H vs 1H+OH/Shield)
    th_cands = select_diverse_candidates(th_list, 8)
    mh_cands = select_diverse_candidates(mh_list, 8)
    oh_cands = select_diverse_candidates(oh_list, 8)

    enchs_2h = pick_top_enchants("WeaponFeral" if (wow_class == "Druid" and role == "melee_dps") else "Weapon2H", weights, ENCHANTS_PER_SLOT)
    enchs_1h = pick_top_enchants("Weapon1H", weights, 1)
    ench_shield = pick_top_enchants("Shield", weights, 1)[0]

    weapon_combos = []
    for th in th_cands:
        for e in enchs_2h:
            th_e = apply_enchant(th, e)
            weapon_combos.append({"mh": th_e, "oh": None, "is_dw": 0.0, "stats": th_e["stats"]})

    for mh in mh_cands:
        mh_e = apply_enchant(mh, enchs_1h[0])
        if oh_cands:
            for oh in oh_cands:
                if mh["id"] == oh["id"] and mh["unique"]:
                    continue
                is_dw_weapon = 1.0 if (oh["slot"] == 13 or oh["class_id"] == 2) else 0.0
                if is_dw_weapon:
                    oh_e = apply_enchant(oh, enchs_1h[0])
                elif oh["slot"] == 14:
                    oh_e = apply_enchant(oh, ench_shield)
                else:
                    oh_e = {"id": oh["id"], "name": oh["name"], "enchant_id": 0, "enchant_name": "None", "stats": oh["stats"]}
                comb = {k: mh_e["stats"].get(k, 0.0) + oh_e["stats"].get(k, 0.0) for k in STAT_KEYS}
                weapon_combos.append({"mh": mh_e, "oh": oh_e, "is_dw": is_dw_weapon, "stats": comb})
        else:
            weapon_combos.append({"mh": mh_e, "oh": None, "is_dw": 0.0, "stats": mh_e["stats"]})

    if not weapon_combos:
        empty = {"id": 0, "name": "Unarmed", "enchant_id": 0, "enchant_name": "None", "stats": {k: 0.0 for k in STAT_KEYS}}
        weapon_combos = [{"mh": empty, "oh": None, "is_dw": 0.0, "stats": empty["stats"]}]
    groups.append(("Weapons", weapon_combos))

    # Distanz / Relikt
    r_items = select_diverse_candidates(ranged_list, CANDIDATES_PER_SLOT)
    enchs_scope = pick_top_enchants("RangedWeapon", weights, ENCHANTS_PER_SLOT)
    if r_items:
        r_cands = []
        for r_item in r_items:
            if r_item["class_id"] == 2 and r_item["subclass_id"] in [2, 3, 18]:
                for e in enchs_scope:
                    r_cands.append(apply_enchant(r_item, e))
            else:
                r_cands.append({"id": r_item["id"], "name": r_item["name"], "enchant_id": 0, "enchant_name": "None", "stats": r_item["stats"]})
    else:
        r_cands = [{"id": 0, "name": "Empty", "enchant_id": 0, "enchant_name": "None", "stats": {k: 0.0 for k in STAT_KEYS}}]
    groups.append(("RangedSlot", r_cands))

    return groups, weights

# ==============================================================================
# 7. GPU BEAM SEARCH + EXHAUSTIVE 2-SLOT POLISH
# ==============================================================================

def evaluate_batch_gpu(stats: torch.Tensor, is_dw: torch.Tensor, tree: dict, wow_class: str, race: str, role: str, level: int):
    racial_hit = 3.0 if (race in ["Human", "Orc"] and role == "melee_dps") else 0.0
    if race == "Troll" and role == "ranged_dps":
        racial_hit = 3.0

    if role == "melee_dps" and wow_class == "Druid":
        eff_str = stats[:, 0] * tree.get("str_mult", 1.0)
        cat_ap = (eff_str * 2.0) + stats[:, 1] + stats[:, 5] + stats[:, 6] + (level * tree.get("pred_ap_per_lvl", 1.5))
        crit = (stats[:, 1] / 20.0) + stats[:, 7] + tree.get("bonus_crit", 0.0)
        hit = torch.clamp(stats[:, 8] + racial_hit, max=9.0)
        haste_mult = 1.0 + (stats[:, 9] / 100.0)
        return ((cat_ap / 14.0) * 55.0 + stats[:, 15]) * ((100.0 - (9.0 - hit)) / 100.0) * (1.0 + crit / 100.0) * haste_mult * tree.get("dmg_mult", 1.0)

    elif role == "melee_dps":
        total_ap = (stats[:, 0] * (2.0 if wow_class == "Warrior" else 1.0)) + stats[:, 1] + stats[:, 5]
        crit = (stats[:, 1] / 20.0) + stats[:, 7] + tree.get("bonus_crit", 0.0)
        hit_cap = torch.where(is_dw > 0.5, 27.0, 9.0)
        hit = torch.minimum(stats[:, 8] + racial_hit + tree.get("bonus_hit", 0.0), hit_cap)
        dw_wpn_mult = torch.where(is_dw > 0.5, 0.5 + tree.get("oh_mult", 0.5) * 0.5, 1.0)
        haste_mult = 1.0 + (stats[:, 9] / 100.0) + (tree.get("flurry", 0.0) * (crit / 100.0))
        return ((stats[:, 12] * dw_wpn_mult) + (total_ap / 14.0) + stats[:, 15]) * ((100.0 - (hit_cap - hit)) / 100.0) * (1.0 + (crit / 100.0) * 1.15) * haste_mult * tree.get("dmg_mult", 1.0)

    elif role == "ranged_dps":
        rap = (stats[:, 1] * 2.0) + stats[:, 5]
        crit = (stats[:, 1] / 53.0) + stats[:, 7] + tree.get("bonus_crit", 0.0)
        hit = torch.clamp(stats[:, 8] + racial_hit + tree.get("bonus_hit", 0.0), max=9.0)
        return (stats[:, 12] + (rap / 14.0) + stats[:, 15]) * ((100.0 - (9.0 - hit)) / 100.0) * (1.0 + (crit / 100.0) * 1.3) * tree.get("dmg_mult", 1.0)

    elif role == "caster_dps":
        hit = torch.clamp(stats[:, 8] + tree.get("bonus_hit", 0.0), max=16.0)
        crit = (stats[:, 3] / 59.5) + stats[:, 7] + tree.get("bonus_crit", 0.0)
        return (stats[:, 10] * 1.2 + 250.0 + stats[:, 15]) * ((100.0 - (16.0 - hit)) / 100.0) * (1.0 + (crit / 100.0) * 0.5) * tree.get("dmg_mult", 1.0)

    elif role == "healer":
        return (stats[:, 11] * 1.0 + stats[:, 3] * 0.8 + stats[:, 4] * 0.9) * (1.0 + stats[:, 7] / 100.0)

    elif role == "tank":
        return stats[:, 2] * 3.0 + stats[:, 13] * 0.15 + stats[:, 14] * 5.0 + stats[:, 8] * 15.0

    return stats[:, 5]

def run_hq_gpu_optimizer(groups: list, talent_trees: list, wow_class: str, race: str, role: str, level: int, device):
    slot_tensors = []
    weapon_group_idx = -1
    weapon_dw_tensor = None

    for idx, (label, cands) in enumerate(groups):
        mat = [[float(c["stats"].get(k, 0.0)) for k in STAT_KEYS] for c in cands]
        slot_tensors.append(torch.tensor(mat, dtype=torch.float32, device=device))
        if label == "Weapons":
            weapon_group_idx = idx
            weapon_dw_tensor = torch.tensor([c["is_dw"] for c in cands], dtype=torch.float32, device=device)

    num_slots = len(groups)
    best_overall_score = -1.0
    best_overall_tree = ""
    best_overall_indices = None

    for tree in talent_trees:
        # Phase 1: GPU Beam Search über alle 14 Slot-Gruppen
        beam_stats = torch.zeros((1, NUM_STATS), dtype=torch.float32, device=device)
        beam_is_dw = torch.zeros((1,), dtype=torch.float32, device=device)
        beam_choices = torch.empty((1, 0), dtype=torch.int32, device=device)

        for s_idx in range(num_slots):
            s_mat = slot_tensors[s_idx]
            K = s_mat.shape[0]
            B = beam_stats.shape[0]

            # [B, 1, Stats] + [1, K, Stats] -> [B*K, Stats]
            exp_stats = (beam_stats.unsqueeze(1) + s_mat.unsqueeze(0)).reshape(B * K, NUM_STATS)
            if s_idx == weapon_group_idx:
                exp_dw = weapon_dw_tensor.unsqueeze(0).expand(B, K).reshape(B * K)
            else:
                exp_dw = beam_is_dw.unsqueeze(1).expand(B, K).reshape(B * K)

            # Auswahl-Historie erweitern
            k_idx = torch.arange(K, dtype=torch.int32, device=device).unsqueeze(0).expand(B, K).reshape(B * K, 1)
            prev_choices = beam_choices.unsqueeze(1).expand(B, K, s_idx).reshape(B * K, s_idx)
            exp_choices = torch.cat([prev_choices, k_idx], dim=1)

            if B * K > BEAM_WIDTH:
                scores = evaluate_batch_gpu(exp_stats, exp_dw, tree, wow_class, race, role, level)
                _, top_idx = torch.topk(scores, BEAM_WIDTH)
                beam_stats = exp_stats[top_idx]
                beam_is_dw = exp_dw[top_idx]
                beam_choices = exp_choices[top_idx]
            else:
                beam_stats = exp_stats
                beam_is_dw = exp_dw
                beam_choices = exp_choices

        final_scores = evaluate_batch_gpu(beam_stats, beam_is_dw, tree, wow_class, race, role, level)
        best_val, best_pos = torch.max(final_scores, dim=0)
        cur_indices = beam_choices[best_pos].tolist()
        cur_score = best_val.item()

        # Phase 2: Exhaustive 2-Slot Pairwise Polish auf der GPU (löst Hit-Cap-Tauschpaare exakt)
        improved = True
        while improved:
            improved = False
            base_stats = sum(slot_tensors[i][cur_indices[i]] for i in range(num_slots))
            base_dw = weapon_dw_tensor[cur_indices[weapon_group_idx]] if weapon_group_idx >= 0 else torch.tensor(0.0, device=device)

            for s1 in range(num_slots):
                for s2 in range(s1 + 1, num_slots):
                    k1, k2 = slot_tensors[s1].shape[0], slot_tensors[s2].shape[0]
                    if k1 == 1 and k2 == 1:
                        continue
                    rem_stats = base_stats - slot_tensors[s1][cur_indices[s1]] - slot_tensors[s2][cur_indices[s2]]
                    pair_stats = (rem_stats.view(1, 1, NUM_STATS) + slot_tensors[s1].unsqueeze(1) + slot_tensors[s2].unsqueeze(0)).reshape(k1 * k2, NUM_STATS)

                    if s1 == weapon_group_idx:
                        pair_dw = weapon_dw_tensor.unsqueeze(1).expand(k1, k2).reshape(k1 * k2)
                    elif s2 == weapon_group_idx:
                        pair_dw = weapon_dw_tensor.unsqueeze(0).expand(k1, k2).reshape(k1 * k2)
                    else:
                        pair_dw = base_dw.expand(k1 * k2)

                    p_scores = evaluate_batch_gpu(pair_stats, pair_dw, tree, wow_class, race, role, level)
                    p_max, p_idx = torch.max(p_scores, dim=0)
                    if p_max.item() > cur_score + 1e-4:
                        cur_score = p_max.item()
                        flat_i = p_idx.item()
                        cur_indices[s1] = flat_i // k2
                        cur_indices[s2] = flat_i % k2
                        base_stats = sum(slot_tensors[i][cur_indices[i]] for i in range(num_slots))
                        base_dw = weapon_dw_tensor[cur_indices[weapon_group_idx]] if weapon_group_idx >= 0 else torch.tensor(0.0, device=device)
                        improved = True

        if cur_score > best_overall_score:
            best_overall_score = cur_score
            best_overall_tree = tree["name"]
            best_overall_indices = cur_indices

    chosen = {groups[i][0]: groups[i][1][best_overall_indices[i]] for i in range(num_slots)}
    return best_overall_score, best_overall_tree, chosen

# ==============================================================================
# 8. EXPORT & TABELLEN
# ==============================================================================

def format_slots_dict(chosen: dict):
    slots_export = {}
    for label, entry in chosen.items():
        if label == "Rings":
            for i, r in enumerate(entry["items"]):
                slots_export[f"Finger{i}Slot"] = {"item_id": r["id"], "item_name": r["name"], "enchant_id": 0, "enchant_name": "None"}
        elif label == "Trinkets":
            for i, t in enumerate(entry["items"]):
                slots_export[f"Trinket{i}Slot"] = {"item_id": t["id"], "item_name": t["name"], "enchant_id": 0, "enchant_name": "None"}
        elif label == "Weapons":
            mh, oh = entry["mh"], entry["oh"]
            slots_export["MainHandSlot"] = {"item_id": mh["id"], "item_name": mh["name"], "enchant_id": mh["enchant_id"], "enchant_name": mh["enchant_name"]}
            slots_export["SecondaryHandSlot"] = {
                "item_id": oh["id"] if oh else 0,
                "item_name": oh["name"] if oh else "Empty (2H)",
                "enchant_id": oh["enchant_id"] if oh else 0,
                "enchant_name": oh["enchant_name"] if oh else "None"
            }
        else:
            slots_export[label] = {
                "item_id": entry["id"], "item_name": entry["name"],
                "enchant_id": entry.get("enchant_id", 0), "enchant_name": entry.get("enchant_name", "None")
            }
    return slots_export

def print_detail_table(wow_class, race, role, level, entry):
    slots = entry["slots"]
    slot_order = [
        "HeadSlot", "NeckSlot", "ShoulderSlot", "BackSlot", "ChestSlot",
        "WristSlot", "HandsSlot", "WaistSlot", "LegsSlot", "FeetSlot",
        "Finger0Slot", "Finger1Slot", "Trinket0Slot", "Trinket1Slot",
        "MainHandSlot", "SecondaryHandSlot", "RangedSlot"
    ]
    print("\n" + "=" * 116)
    print(f"  DETAIL-VORSCHAU | {race} {wow_class} (Lvl {level}) | Rolle: {role}")
    print(f"  Talente: {entry['recommended_talents']} | Simulierter Score: {entry['simulated_score']}")
    print("=" * 116)
    print(f"  {'SLOT':<18} | {'ID':<6} | {'ITEM':<36} | {'VERZAUBERUNG':<46}")
    print("-" * 116)
    for s in slot_order:
        if s in slots:
            d = slots[s]
            print(f"  {s:<18} | {d['item_id']:<6} | {d['item_name'][:36]:<36} | {d['enchant_name'][:46]:<46}")
    print("=" * 116)

# ==============================================================================
# 9. MAIN MIT CHECKPOINTING & ETA
# ==============================================================================

def main():
    device = get_compute_device()
    pool = load_all_forever_items()

    total_profiles = sum(len(RACES_BY_CLASS[c]) * len(ROLES_BY_CLASS[c]) for c in RACES_BY_CLASS) * len(TARGET_LEVELS)
    print(f"[*] Starte High-Quality Optimierung für {total_profiles} Profile (Beam={BEAM_WIDTH:,}, Kand/Slot={CANDIDATES_PER_SLOT})...")

    export_data = {
        "schema_version": "2.1",
        "game_version": "wow_forever",
        "profiles": {}
    }

    summary_rows = []
    done = 0
    t_start = time.time()

    for wow_class, races in RACES_BY_CLASS.items():
        export_data["profiles"][wow_class] = {}
        for race in races:
            export_data["profiles"][wow_class][race] = {}
            for role in ROLES_BY_CLASS[wow_class]:
                export_data["profiles"][wow_class][race][role] = {}
                for level in TARGET_LEVELS:
                    talents = get_talent_presets(wow_class, role)
                    groups, weights = build_slot_groups(pool, wow_class, role, level)
                    score, best_tree, chosen = run_hq_gpu_optimizer(
                        groups, talents, wow_class, race, role, level, device
                    )
                    entry = {
                        "recommended_talents": best_tree,
                        "simulated_score": round(score, 2),
                        "stat_weights": {k: v for k, v in weights.items() if v > 0},
                        "slots": format_slots_dict(chosen)
                    }
                    export_data["profiles"][wow_class][race][role][str(level)] = entry
                    summary_rows.append((wow_class, race, role, level, best_tree, round(score, 2)))

                    done += 1
                    if done % 10 == 0 or done == total_profiles:
                        elapsed = time.time() - t_start
                        eta = (elapsed / done) * (total_profiles - done)
                        print(f"  [{done}/{total_profiles}] {wow_class} {race} {role} Lvl {level} -> {score:.1f} | ETA: {eta/60:.1f} min")

        # Auto-Checkpoint nach jeder Klasse
        with open(EXPORT_JSON_PATH, "w", encoding="utf-8") as f:
            json.dump(export_data, f, indent=2, ensure_ascii=False)

    print("\n" + "=" * 100)
    print(f"  FERTIG ({len(summary_rows)} Profile in {(time.time()-t_start)/60:.1f} min) | Export: {EXPORT_JSON_PATH}")
    print("=" * 100)
    print(f"  {'KLASSE':<10} | {'RASSE':<11} | {'ROLLE':<11} | {'LVL':<3} | {'TALENTE':<28} | {'SCORE':>10}")
    print("-" * 100)
    for row in summary_rows:
        if row[3] == max(TARGET_LEVELS):
            print(f"  {row[0]:<10} | {row[1]:<11} | {row[2]:<11} | {row[3]:<3} | {row[4][:28]:<28} | {row[5]:>10.2f}")
    print("=" * 100)

    lvl_key = str(max(TARGET_LEVELS))
    preview = export_data["profiles"]["Druid"]["Tauren"]["melee_dps"][lvl_key]
    print_detail_table("Druid", "Tauren", "melee_dps", int(lvl_key), preview)

if __name__ == "__main__":
    main()