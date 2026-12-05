#!/usr/bin/env python3
"""
PluribusDB One-Command Updater (Warcraft Forever 1.60.1)
========================================================
Ein einziger Befehl für alles:

    python3 tools/update_pluribus.py

Was automatisch passiert:
  1. Fehlende hilfreiche Python-Pakete (certifi + GPU PyTorch falls GPU vorhanden) nachinstallieren
  2. Lokale Warcraft Forever Installation & SavedVariables/PluribusCore.lua DataDumps automatisch finden
  3. Ausgabe immer direkt nach PluribusDB (<WoW Forever>/Interface/AddOns/PluribusDB oder <Repo>/PluribusDB)
  4. Vor jedem Download/Rebuild per HTTP ETag/Last-Modified + SHA-256 prüfen, ob sich Daten überhaupt geändert haben
  5. Alte/verwaiste Caches, temporäre Dateien & Legacy-PluribusWowheadDB-Reste aufräumen
  6. Datenbank, NavMesh (mit Warnung statt leerem NavMesh bei unlesbaren Maps), GearSim, Guides & DBM aktualisieren
"""

from __future__ import annotations

import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from fetch_wowhead_db import main


if __name__ == "__main__":
    raise SystemExit(main())
