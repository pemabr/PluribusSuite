#!/usr/bin/env python3
"""
Pluribus DataDump Importer & Aggregator (Warcraft Forever 1.60.1)
=================================================================
Ingests one or many in-game Pluribus DataDumps:
  - WoW SavedVariables/PluribusCore.lua (extracts PluribusCoreDB["DataDump"])
  - Standalone exported .lua dump files (PluribusDataDump = { ... })
  - JSON dump files (.json)
  - Directories containing multiple players' dumps

Aggregates kill/drop counts into empirical drop rates, merges Items, NPCs,
Quests, Gathering Objects, Spells, Vendor Recipes, and Indoor/Z hints directly
into PluribusDB, GearJudge Simulator, and WoW-Pro Leveling Guides.
"""

from __future__ import annotations

import json
import re
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional, Sequence, Tuple, Union


# ============================================================================
# Zero-Dependency Recursive-Descent Lua Table Parser (SavedVariables safe)
# ============================================================================

_TOKEN_RE = re.compile(
    r"""
    (?P<WS>\s+)
    | (?P<LCOMMENT>--\[(?P<LCQ>=*)\[[\s\S]*?\](?P=LCQ)\])
    | (?P<COMMENT>--[^\n]*)
    | (?P<LSTRING>\[(?P<LSQ>=*)\[[\s\S]*?\](?P=LSQ)\])
    | (?P<DSTRING>"(?:\\.|[^"\\])*")
    | (?P<SSTRING>'(?:\\.|[^'\\])*')
    | (?P<NUMBER>-?(?:0x[0-9a-fA-F]+|\d+(?:\.\d+)?(?:[eE][+-]?\d+)?))
    | (?P<IDENT>[A-Za-z_][A-Za-z0-9_]*)
    | (?P<PUNCT>[{}\[\]=,;])
    """,
    re.VERBOSE,
)


def _unescape_lua_string(raw: str) -> str:
    quote = raw[0]
    inner = raw[1:-1]
    out: List[str] = []
    i = 0
    n = len(inner)
    while i < n:
        ch = inner[i]
        if ch == "\\" and i + 1 < n:
            nxt = inner[i + 1]
            if nxt == "n":
                out.append("\n")
                i += 2
            elif nxt == "r":
                out.append("\r")
                i += 2
            elif nxt == "t":
                out.append("\t")
                i += 2
            elif nxt in ("\\", '"', "'"):
                out.append(nxt)
                i += 2
            elif nxt.isdigit():
                j = i + 1
                digits = []
                while j < n and len(digits) < 3 and inner[j].isdigit():
                    digits.append(inner[j])
                    j += 1
                try:
                    out.append(chr(int("".join(digits))))
                except ValueError:
                    pass
                i = j
            else:
                out.append(nxt)
                i += 2
        else:
            out.append(ch)
            i += 1
    return "".join(out)


def _tokenize_lua(src: str) -> List[Tuple[str, str]]:
    tokens: List[Tuple[str, str]] = []
    for m in _TOKEN_RE.finditer(src):
        kind = m.lastgroup
        if kind in ("WS", "COMMENT", "LCOMMENT"):
            continue
        assert kind is not None
        tokens.append((kind, m.group(0)))
    return tokens


class _LuaParser:
    def __init__(self, tokens: List[Tuple[str, str]]) -> None:
        self.tokens = tokens
        self.pos = 0

    def peek(self) -> Optional[Tuple[str, str]]:
        return self.tokens[self.pos] if self.pos < len(self.tokens) else None

    def next(self) -> Tuple[str, str]:
        tok = self.tokens[self.pos]
        self.pos += 1
        return tok

    def parse_value(self) -> Any:
        tok = self.peek()
        if tok is None:
            return None
        kind, val = tok
        if kind == "PUNCT" and val == "{":
            return self.parse_table()
        if kind in ("DSTRING", "SSTRING"):
            self.next()
            return _unescape_lua_string(val)
        if kind == "LSTRING":
            self.next()
            eq_end = val.find("[", 1)
            body = val[eq_end + 1 : -(eq_end + 1)]
            if body.startswith("\n"):
                body = body[1:]
            return body
        if kind == "NUMBER":
            self.next()
            if val.lower().startswith("0x") or val.lower().startswith("-0x"):
                return int(val, 16)
            if "." in val or "e" in val.lower():
                f = float(val)
                return int(f) if f.is_integer() and abs(f) < 1e12 else f
            return int(val)
        if kind == "IDENT":
            self.next()
            if val == "true":
                return True
            if val == "false":
                return False
            if val == "nil":
                return None
            return val
        self.next()
        return None

    def parse_table(self) -> Union[Dict[Any, Any], List[Any]]:
        self.next()  # consume '{'
        mapping: Dict[Any, Any] = {}
        array_idx = 1
        has_non_seq = False

        while self.pos < len(self.tokens):
            tok = self.peek()
            if tok is None:
                break
            if tok == ("PUNCT", "}"):
                self.next()
                break
            if tok[0] == "PUNCT" and tok[1] in (",", ";"):
                self.next()
                continue

            # Case 1: [key] = value
            if tok == ("PUNCT", "["):
                self.next()
                key = self.parse_value()
                if self.peek() == ("PUNCT", "]"):
                    self.next()
                if self.peek() == ("PUNCT", "="):
                    self.next()
                val = self.parse_value()
                mapping[key] = val
                if not isinstance(key, int) or key != array_idx:
                    has_non_seq = True
                else:
                    array_idx += 1
            # Case 2: ident = value
            elif (
                tok[0] == "IDENT"
                and self.pos + 1 < len(self.tokens)
                and self.tokens[self.pos + 1] == ("PUNCT", "=")
            ):
                key = self.next()[1]
                self.next()  # '='
                val = self.parse_value()
                mapping[key] = val
                has_non_seq = True
            # Case 3: positional array value
            else:
                val = self.parse_value()
                mapping[array_idx] = val
                array_idx += 1

            if self.peek() in (("PUNCT", ","), ("PUNCT", ";")):
                self.next()

        if not has_non_seq and mapping:
            return [mapping[i] for i in range(1, array_idx)]
        return mapping


def parse_lua_savedvariables(text: str) -> Dict[str, Any]:
    """Parse top-level global assignments from a WoW SavedVariables .lua file."""
    tokens = _tokenize_lua(text)
    parser = _LuaParser(tokens)
    result: Dict[str, Any] = {}
    while parser.pos < len(tokens):
        tok = parser.peek()
        if tok is None:
            break
        if (
            tok[0] == "IDENT"
            and parser.pos + 1 < len(tokens)
            and tokens[parser.pos + 1] == ("PUNCT", "=")
        ):
            name = parser.next()[1]
            parser.next()  # '='
            result[name] = parser.parse_value()
        else:
            parser.next()
    return result


def extract_dump_payload(raw_obj: Any) -> Optional[Dict[str, Any]]:
    """Locate the Pluribus DataDump dictionary inside a parsed Lua or JSON object."""
    if not isinstance(raw_obj, dict):
        return None
    # Direct dump shape
    if any(k in raw_obj for k in ("items", "npcs", "quests", "objects", "spells", "vendors", "indoor")):
        return raw_obj
    # SavedVariables PluribusCoreDB.DataDump
    core = raw_obj.get("PluribusCoreDB")
    if isinstance(core, dict):
        dd = core.get("DataDump") or core.get("dataDump")
        if isinstance(dd, dict):
            return dd
    # Standalone PluribusDataDump = { ... }
    for key in ("PluribusDataDump", "DataDump", "PluribusDump"):
        if isinstance(raw_obj.get(key), dict):
            return raw_obj[key]
    return None


def load_dump_file(path: Path) -> Optional[Dict[str, Any]]:
    """Load a single Pluribus DataDump from .lua (SavedVariables/export) or .json."""
    text = path.read_text(encoding="utf-8", errors="replace").strip()
    if not text:
        return None
    if path.suffix.lower() == ".json" or text.startswith("{"):
        try:
            obj = json.loads(text)
            return extract_dump_payload(obj)
        except json.JSONDecodeError:
            pass
    parsed = parse_lua_savedvariables(text)
    return extract_dump_payload(parsed)


def discover_dump_files(paths: Sequence[Path]) -> List[Path]:
    files: List[Path] = []
    for p in paths:
        if p.is_file():
            files.append(p)
        elif p.is_dir():
            for ext in ("*.lua", "*.json"):
                files.extend(sorted(p.rglob(ext)))
    return list(dict.fromkeys(files))


def _infer_profession_from_recipe_name(name: str) -> Optional[str]:
    low = name.lower()
    if any(k in low for k in ("rezept:", "recipe:")):
        if any(k in low for k in ("elixier", "trank", "fläschchen", "elixir", "potion", "flask", "transmut", "öl", "oil")):
            return "Alchemy"
        return "Cooking"
    if any(k in low for k in ("pläne:", "plans:")):
        return "Blacksmithing"
    if any(k in low for k in ("bauplan:", "schematic:")):
        return "Engineering"
    if any(k in low for k in ("muster:", "pattern:")):
        if any(k in low for k in ("leder", "schuppen", "balg", "rüstungsset", "leather", "scale", "hide", "armor kit")):
            return "Leatherworking"
        return "Tailoring"
    if any(k in low for k in ("formel:", "formula:")):
        return "Enchanting"
    if any(k in low for k in ("handbuch:", "manual:", "erste hilfe", "first aid", "verband", "bandage")):
        return "FirstAid"
    if any(k in low for k in ("angeln", "fishing", "köder", "lure")):
        return "Fishing"
    return None


def _to_int(val: Any, default: int = 0) -> int:
    try:
        return int(float(val))
    except (TypeError, ValueError):
        return default


def _to_float(val: Any, default: float = 0.0) -> float:
    try:
        return float(val)
    except (TypeError, ValueError):
        return default


def merge_dumps_into_db(
    dump_paths: Sequence[Path],
    items: Dict[int, Dict[str, Any]],
    quests: Dict[int, Dict[str, Any]],
    npcs: Dict[int, Dict[str, Any]],
    objects: Dict[int, Dict[str, Any]],
    spells: Dict[int, Dict[str, Any]],
    is_forbidden_fn: Optional[Any] = None,
) -> Tuple[Dict[str, int], Dict[str, Any]]:
    """
    Parse & aggregate all DataDump files into the Forever DB tables.
    Returns (summary_counts, enrichment_payload_for_guides_and_sim).
    """
    files = discover_dump_files(dump_paths)
    counts = {
        "files": 0,
        "items": 0,
        "npcs": 0,
        "quests": 0,
        "objects": 0,
        "spells": 0,
        "vendor_recipes": 0,
        "drops_merged": 0,
        "indoor_hints": 0,
        "mob_abilities": 0,
    }
    enrichment: Dict[str, Any] = {
        "quest_drop_rates": {},
        "vendor_recipes": [],
        "indoor_hints": [],
        "sim_items": [],
        "mob_abilities": {},
    }
    seen_vendor_keys = set()

    for fpath in files:
        payload = load_dump_file(fpath)
        if not payload:
            continue
        counts["files"] += 1

        # 1) Items
        raw_items = payload.get("items")
        if isinstance(raw_items, dict):
            for k, v in raw_items.items():
                iid = _to_int(k)
                if iid <= 0 or not isinstance(v, dict):
                    continue
                name = str(v.get("name") or "").strip()
                if is_forbidden_fn and is_forbidden_fn(iid, name):
                    continue
                existing = items.get(iid)
                if existing is None:
                    existing = {"name": name or f"Item #{iid}"}
                    items[iid] = existing
                    counts["items"] += 1
                else:
                    if name and (not existing.get("name") or existing["name"].startswith("Item #")):
                        existing["name"] = name
                for src_k, dst_k in (
                    ("quality", "quality"),
                    ("q", "quality"),
                    ("iLvl", "iLvl"),
                    ("reqLvl", "reqLvl"),
                    ("reqLevel", "reqLvl"),
                    ("slot", "slot"),
                    ("equipLoc", "slot"),
                    ("type", "type"),
                    ("subType", "subType"),
                    ("sell", "sellPrice"),
                    ("set", "setName"),
                ):
                    if v.get(src_k) is not None and v.get(src_k) != "":
                        existing[dst_k] = v[src_k]
                if isinstance(v.get("stats"), dict) and v["stats"]:
                    existing["stats"] = dict(v["stats"])
                existing["dumpSource"] = "player_dump"
                enrichment["sim_items"].append({"id": iid, **existing})

        # 2) NPCs (including Kills, Drops, Vendors & Trainers!)
        raw_npcs = payload.get("npcs")
        if isinstance(raw_npcs, dict):
            for k, v in raw_npcs.items():
                nid = _to_int(k)
                if nid <= 0 or not isinstance(v, dict):
                    continue
                name = str(v.get("name") or "").strip()
                if is_forbidden_fn and is_forbidden_fn(nid, name):
                    continue
                existing = npcs.get(nid)
                if existing is None:
                    existing = {"name": name or f"NPC #{nid}"}
                    npcs[nid] = existing
                    counts["npcs"] += 1
                elif name and not existing.get("name"):
                    existing["name"] = name

                if v.get("zone"):
                    existing["zone"] = str(v["zone"])
                if v.get("x") is not None and v.get("y") is not None:
                    existing["x"] = round(_to_float(v["x"]), 1)
                    existing["y"] = round(_to_float(v["y"]), 1)
                if v.get("lvl"):
                    existing["lvl"] = _to_int(v["lvl"])
                if v.get("cls"):
                    existing["classification"] = str(v["cls"])

                # Aggregate kill counts & empirical loot drop rates
                kills = _to_int(v.get("kills"))
                if kills > 0:
                    existing["kills"] = _to_int(existing.get("kills")) + kills
                raw_drops = v.get("drops")
                if isinstance(raw_drops, dict) and raw_drops:
                    dst_drops = existing.setdefault("drops", {})
                    tot_kills = max(1, _to_int(existing.get("kills"), 1))
                    for item_k, drop_cnt in raw_drops.items():
                        diid = _to_int(item_k)
                        dcnt = _to_int(drop_cnt)
                        if diid > 0 and dcnt > 0:
                            prev_c = _to_int(dst_drops.get(diid))
                            new_c = prev_c + dcnt
                            dst_drops[diid] = new_c
                            counts["drops_merged"] += 1
                            # If this item is linked to a quest in payload, compute empirical drop rate
                            qref = v.get("questDropFor", {}).get(str(diid)) if isinstance(v.get("questDropFor"), dict) else None
                            if qref:
                                enrichment["quest_drop_rates"][str(qref)] = min(1.0, new_c / float(tot_kills))

                # Vendor inventory & recipe discovery
                raw_vendor = v.get("vendor")
                if isinstance(raw_vendor, dict) and raw_vendor:
                    dst_v = existing.setdefault("vendor", {})
                    for vi_k, vi_v in raw_vendor.items():
                        viid = _to_int(vi_k)
                        if viid <= 0:
                            continue
                        vname = str(vi_v.get("name") or "") if isinstance(vi_v, dict) else str(vi_v)
                        vprice = _to_int(vi_v.get("price")) if isinstance(vi_v, dict) else 0
                        vlim = bool(vi_v.get("limited")) if isinstance(vi_v, dict) else False
                        dst_v[viid] = {"name": vname, "price": vprice, "limited": vlim}
                        prof = _infer_profession_from_recipe_name(vname)
                        if prof and existing.get("zone"):
                            vkey = (prof, vname.lower(), existing["zone"])
                            if vkey not in seen_vendor_keys:
                                seen_vendor_keys.add(vkey)
                                enrichment["vendor_recipes"].append({
                                    "prof": prof,
                                    "name": vname,
                                    "item_id": viid,
                                    "price": vprice,
                                    "limited": vlim,
                                    "npc": existing.get("name", ""),
                                    "npc_id": nid,
                                    "zone": existing.get("zone", ""),
                                    "x": existing.get("x", 50.0),
                                    "y": existing.get("y", 50.0),
                                    "skill": _to_int(vi_v.get("reqSkill") if isinstance(vi_v, dict) else 0, 50),
                                })
                                counts["vendor_recipes"] += 1

        # 3) Quests
        raw_quests = payload.get("quests")
        if isinstance(raw_quests, dict):
            for k, v in raw_quests.items():
                qid = _to_int(k)
                if qid <= 0 or not isinstance(v, dict):
                    continue
                qname = str(v.get("name") or v.get("title") or "").strip()
                if is_forbidden_fn and is_forbidden_fn(qid, qname):
                    continue
                existing = quests.get(qid)
                if existing is None:
                    existing = {"name": qname or f"Quest #{qid}"}
                    quests[qid] = existing
                    counts["quests"] += 1
                elif qname and not existing.get("name"):
                    existing["name"] = qname
                for field in ("lvl", "zone", "startNpc", "startZone", "startX", "startY", "endNpc", "endZone", "endX", "endY", "xp", "money", "pre", "faction"):
                    if v.get(field) is not None and v.get(field) != "":
                        existing[field] = v[field]
                if v.get("dropRate") is not None:
                    dr = _to_float(v["dropRate"])
                    if 0.01 <= dr <= 1.0:
                        enrichment["quest_drop_rates"][str(qid)] = dr

        # 4) Gathering Objects / Nodes
        raw_objs = payload.get("objects")
        if isinstance(raw_objs, dict):
            next_obj_id = max([int(k) for k in objects.keys() if isinstance(k, int)] or [900000]) + 1
            by_name: Dict[str, int] = {
                str(ov.get("name", "")).lower(): oid for oid, ov in objects.items() if isinstance(ov, dict)
            }
            for k, v in raw_objs.items():
                if not isinstance(v, dict):
                    continue
                oname = str(v.get("name") or k).strip()
                if not oname:
                    continue
                oid = _to_int(k) if str(k).isdigit() else by_name.get(oname.lower(), 0)
                if oid <= 0:
                    oid = next_obj_id
                    next_obj_id += 1
                    by_name[oname.lower()] = oid
                existing = objects.get(oid)
                if existing is None:
                    existing = {"name": oname, "kind": str(v.get("kind") or "node"), "spawns": []}
                    objects[oid] = existing
                    counts["objects"] += 1
                spawns = existing.setdefault("spawns", [])
                raw_spawns = v.get("spawns")
                if isinstance(raw_spawns, list) and len(spawns) < 250:
                    seen_spawns = {
                        (
                            str(s.get("z", "")),
                            round(_to_float(s.get("x")), 1),
                            round(_to_float(s.get("y")), 1),
                        )
                        for s in spawns
                        if isinstance(s, dict) and s.get("z")
                    }
                    for sp in raw_spawns:
                        if len(spawns) >= 250:
                            break
                        if isinstance(sp, dict) and sp.get("z"):
                            key = (
                                str(sp["z"]),
                                round(_to_float(sp.get("x")), 1),
                                round(_to_float(sp.get("y")), 1),
                            )
                            if key not in seen_spawns:
                                seen_spawns.add(key)
                                spawns.append({"z": key[0], "x": key[1], "y": key[2]})

        # 5) Spells / Trainer Recipes
        raw_spells = payload.get("spells")
        if isinstance(raw_spells, dict):
            for k, v in raw_spells.items():
                sid = _to_int(k)
                if sid <= 0 or not isinstance(v, dict):
                    continue
                sname = str(v.get("name") or "").strip()
                if is_forbidden_fn and is_forbidden_fn(sid, sname):
                    continue
                if sid not in spells:
                    spells[sid] = {"name": sname or f"Spell #{sid}"}
                    counts["spells"] += 1
                for fld in ("rank", "cost", "reqLvl", "prof", "trainer", "zone"):
                    if v.get(fld) is not None and v.get(fld) != "":
                        spells[sid][fld] = v[fld]

        # 6) Indoor/Cave/Building GPS hints for NavMesh enrichment
        raw_indoor = payload.get("indoor")
        if isinstance(raw_indoor, list):
            for hint in raw_indoor:
                if isinstance(hint, dict) and hint.get("z"):
                    enrichment["indoor_hints"].append({
                        "z": str(hint["z"]),
                        "x": round(_to_float(hint.get("x")), 1),
                        "y": round(_to_float(hint.get("y")), 1),
                        "indoor": bool(hint.get("in", True)),
                    })
                    counts["indoor_hints"] += 1

        # 7) Empirically observed Mob Abilities / Casts for Python DBM compiler
        raw_mabs = payload.get("mobAbilities")
        if isinstance(raw_mabs, dict):
            dst_mabs = enrichment["mob_abilities"]
            for mk, mv in raw_mabs.items():
                if not isinstance(mv, dict):
                    continue
                mkey = str(mk)
                mname = str(mv.get("name") or f"Mob #{mkey}").strip()
                if is_forbidden_fn and is_forbidden_fn(_to_int(mkey), mname):
                    continue
                rec = dst_mabs.setdefault(mkey, {
                    "name": mname,
                    "zone": str(mv.get("zone") or ""),
                    "cls": str(mv.get("cls") or "normal"),
                    "spells": {},
                })
                if mv.get("zone") and not rec["zone"]:
                    rec["zone"] = str(mv["zone"])
                if mv.get("cls"):
                    rec["cls"] = str(mv["cls"])
                raw_sp = mv.get("spells")
                if isinstance(raw_sp, dict):
                    for sk, sv in raw_sp.items():
                        if not isinstance(sv, dict):
                            continue
                        sp_name = str(sv.get("name") or sk).strip()
                        if not sp_name:
                            continue
                        s_entry = rec["spells"].setdefault(sp_name, {
                            "id": _to_int(sv.get("id")),
                            "name": sp_name,
                            "castSec": round(_to_float(sv.get("castSec")), 2),
                            "channel": bool(sv.get("channel")),
                            "avgCd": round(_to_float(sv.get("avgCd")), 1),
                            "count": 0,
                        })
                        if _to_int(sv.get("id")) > 0:
                            s_entry["id"] = _to_int(sv.get("id"))
                        s_entry["count"] += max(1, _to_int(sv.get("count"), 1))
                        if _to_float(sv.get("avgCd")) > 0:
                            s_entry["avgCd"] = round(_to_float(sv.get("avgCd")), 1)
                        counts["mob_abilities"] += 1

    return counts, enrichment


def run_datadump_self_test() -> List[str]:
    failures: List[str] = []
    sample_sv = '''
PluribusCoreDB = {
    ["DataDump"] = {
        ["items"] = {
            [19019] = { ["name"] = "Donnerzorn", ["quality"] = 5, ["iLvl"] = 80, ["reqLvl"] = 60, ["slot"] = "INVTYPE_WEAPON" },
        },
        ["npcs"] = {
            [352] = {
                ["name"] = "Dungar Longdrink",
                ["zone"] = "Stormwind City",
                ["x"] = 66.3,
                ["y"] = 62.1,
                ["kills"] = 10,
                ["drops"] = { [765] = 4 },
                ["vendor"] = {
                    [2697] = { ["name"] = "Rezept: Gewürzter Wolfskebab", ["price"] = 250, ["limited"] = false, ["reqSkill"] = 25 },
                },
            },
        },
        ["quests"] = {
            [783] = { ["name"] = "Eine Bedrohung innerhalb", ["lvl"] = 1, ["startZone"] = "Elwynn Forest", ["startX"] = 48.9, ["startY"] = 41.6, ["dropRate"] = 0.65 },
        },
        ["objects"] = {
            ["Silberblatt"] = { ["name"] = "Silberblatt", ["kind"] = "herb", ["spawns"] = { { ["z"] = "Elwynn Forest", ["x"] = 45.2, ["y"] = 61.3 } } },
        },
        ["indoor"] = {
            { ["z"] = "Elwynn Forest", ["x"] = 43.8, ["y"] = 65.8, ["in"] = true },
        },
    },
}
'''
    parsed = parse_lua_savedvariables(sample_sv)
    payload = extract_dump_payload(parsed)
    if not payload:
        return ["SavedVariables Lua parser failed to extract PluribusCoreDB.DataDump"]

    import tempfile
    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td) / "PluribusCore.lua"
        tmp.write_text(sample_sv, encoding="utf-8")
        it, qu, np, ob, sp = {}, {}, {}, {}, {}
        summary, enrich = merge_dumps_into_db([tmp], it, qu, np, ob, sp)
        if 19019 not in it or it[19019]["name"] != "Donnerzorn":
            failures.append("DataDump importer failed to parse item 19019")
        if 352 not in np or np[352].get("drops", {}).get(765) != 4:
            failures.append("DataDump importer failed to aggregate NPC drops")
        if summary["vendor_recipes"] != 1 or enrich["vendor_recipes"][0]["prof"] != "Cooking":
            failures.append(f"DataDump importer failed to detect Cooking vendor recipe: {enrich['vendor_recipes']}")
        if summary["quests"] != 1 or enrich["quest_drop_rates"].get("783") != 0.65:
            failures.append("DataDump importer failed to extract quest drop rate")
        if summary["objects"] != 1 or summary["indoor_hints"] != 1:
            failures.append("DataDump importer failed to extract gathering object or indoor hint")
    return failures
