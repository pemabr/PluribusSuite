# Pluribus Python Database, NavMesh, DBM, GearSim & Guide Toolkit

This folder contains the Python 3 one-command compiler for **PluribusDB** (`Warcraft Forever 1.60.1` / `Interface: 16001`).

> **Quick Start (Ein Befehl für alles):**
> ```bash
> python3 tools/update_pluribus.py
> ```
> *(Funktioniert identisch mit `python3 tools/fetch_wowhead_db.py`.)*

## Was automatisch passiert

1. **Auto-Setup:** Installiert fehlende hilfreiche Python-Pakete automatisch (`certifi`, sowie GPU-`torch`/`torch-directml` falls eine GPU erkannt wird; abschaltbar mit `--no-auto-install`).
2. **Auto-Erkennung:** Findet deine lokale **Warcraft Forever** Installation (Windows Registry / Laufwerke `C:`–`H:` / macOS / Linux / Wine / Lutris / WSL) sowie alle `WTF/Account/*/SavedVariables/PluribusCore.lua` DataDumps automatisch.
3. **Direkt-Ausgabe nach `PluribusDB`:** Schreibt automatisch nach `<Warcraft Forever>/Interface/AddOns/PluribusDB` (oder `<Repo>/PluribusDB`, falls kein lokales WoW Forever gefunden wird).
4. **Smart Diff & Aktualitätsprüfung:** Prüft Remote-Quellen per HTTP `ETag` / `Last-Modified` (`304 Not Modified`) und SHA-256-Hash-Vergleich, bevor Daten neu geladen oder GearSim/NavMesh neu berechnet werden. Lua-Dateien werden nur bei echten Inhaltsänderungen neu geschrieben.
5. **Auto-Cleanup:** Räumt alte Caches (>30 Tage), temporäre `*.part`/`*.tmp`/`*.bak`, Legacy-`PluribusWowheadDB`-Reste und verwaiste `Data/*.lua`-Dateien automatisch auf (`--no-cleanup` zum Deaktivieren).
6. **NavMesh-Schutz:** Wenn Kartendateien nicht geöffnet werden können (z. B. CASC-Lock bei laufendem WoW oder falscher Pfad), wird eine deutliche Warnung ausgegeben und **kein** leeres NavMesh erzeugt (ein bestehendes `NavMesh.lua` bleibt erhalten).

## Included Scripts

- `update_pluribus.py` — One-command launcher for the complete PluribusDB pipeline.
- `sync_manager.py` — Auto-installer, Warcraft Forever & SavedVariables auto-discovery, HTTP ETag/SHA-256 diffing, stage fingerprinting, and stale cache cleanup.
- `fetch_wowhead_db.py` — Main CLI orchestrator (strict 1.60.1 Forever-only filtering, 3D Convex Polygon NavMesh compiler, and sub-builder integration).
- `dbm_builder.py` — Universal EN/DE DBM mob & dungeon boss ability alert compiler (`PluribusDB/Data/DBMAbilities.lua`).
- `gear_simulator.py` — Level-aware GearJudge stat-weight, set-bonus, talent & spell simulator (`PluribusDB/Data/GearSimRankings.lua`).
- `leveling_guide_builder.py` — 1–60 Leveling, Class Quest, Dungeon/Raid Attunement & 1–300 Profession route optimizer (`PluribusDB/Data/LevelingGuides.lua`).
- `datadump_importer.py` — Imports and aggregates in-game `SavedVariables/PluribusCore.lua` DataDumps into empirical drop rates, recipes, and boss/mob abilities.

## Optional Flags

```bash
# Vollständiges Update (alles automatisch)
python3 tools/update_pluribus.py

# Neu-Download & Neuberechnung erzwingen
python3 tools/update_pluribus.py --refresh

# Falls Warcraft Forever in einem ungewöhnlichen Pfad liegt
python3 tools/update_pluribus.py --wow-dir "D:\Games\Warcraft Forever"

# Schnelle Teil-Läufe (ohne Simulation / ohne NavMesh / nur Selbsttest)
python3 tools/update_pluribus.py --skip-sim
python3 tools/update_pluribus.py --skip-nav
python3 tools/update_pluribus.py --self-test
```
