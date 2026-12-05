#!/usr/bin/env python3
"""
PluribusDB Smart Sync, Auto-Discovery, Package Bootstrap & Cache Cleanup Manager
================================================================================
Provides zero-config automation for the PluribusDB Warcraft Forever (1.60.1) toolkit:
  1. Auto-installs missing optional Python packages (certifi + GPU PyTorch/DirectML).
  2. Auto-detects local Warcraft Forever installations (Windows/Registry/macOS/Linux/WSL)
     and automatically finds SavedVariables/PluribusCore.lua DataDumps.
  3. Always resolves output directly into the target PluribusDB addon directory.
  4. Verifies remote datasets via HTTP ETag / Last-Modified / HEAD + SHA-256 content diff
     before re-downloading or re-running heavy stages (GearSim / NavMesh).
  5. Cleans up stale caches, leftover temp files, legacy PluribusWowheadDB artifacts,
     and orphaned Data/*.lua files.
"""

from __future__ import annotations

import datetime
import hashlib
import importlib.util
import json
import os
import platform
import re
import shutil
import ssl
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any, Callable, Dict, Iterable, List, Optional, Sequence, Set, Tuple

KNOWN_PLURIBUS_DB_DATA_FILES: Set[str] = {
    "Items.lua",
    "Quests.lua",
    "NPCs.lua",
    "Objects.lua",
    "Spells.lua",
    "NavMesh.lua",
    "GearSimRankings.lua",
    "LevelingGuides.lua",
    "DBMAbilities.lua",
}

_GENERATED_AT_RE = re.compile(r'generatedAt\s*=\s*"[^"]*"')
_TIMESTAMP_COMMENT_RE = re.compile(r"^--\s*Generated:.*$", re.MULTILINE)


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        while True:
            chunk = fh.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def sha256_text(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def normalize_generated_lua(text: str) -> str:
    """Strip volatile timestamps when comparing whether a generated Lua file actually changed."""
    out = _GENERATED_AT_RE.sub('generatedAt = ""', text)
    out = _TIMESTAMP_COMMENT_RE.sub("-- Generated:", out)
    return out


def write_text_if_changed(path: Path, new_text: str, ignore_timestamp: bool = True) -> Tuple[bool, int]:
    """Write text atomically only if content differs from existing file. Returns (changed, byte_size)."""
    raw = new_text.encode("utf-8")
    if path.is_file():
        try:
            old_text = path.read_text(encoding="utf-8", errors="replace")
            if ignore_timestamp:
                if normalize_generated_lua(old_text) == normalize_generated_lua(new_text):
                    return False, len(old_text.encode("utf-8"))
            elif old_text == new_text:
                return False, len(raw)
        except Exception:
            pass
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_bytes(raw)
    tmp.replace(path)
    return True, len(raw)


def build_ssl_context() -> Optional[ssl.SSLContext]:
    """Use certifi CA bundle when available so Windows/macOS SSL verification works reliably."""
    try:
        import certifi  # type: ignore

        return ssl.create_default_context(cafile=certifi.where())
    except Exception:
        return None


# ============================================================================
# 1. AUTOMATIC PYTHON PACKAGE BOOTSTRAP
# ============================================================================


def _has_module(mod_name: str) -> bool:
    return importlib.util.find_spec(mod_name) is not None


def detect_gpu_accelerator() -> str:
    """Detect available GPU acceleration target: 'cuda', 'directml', 'mps', or 'cpu'."""
    sys_name = platform.system().lower()
    if sys_name == "darwin" and platform.machine().lower() in ("arm64", "aarch64"):
        return "mps"

    # Check NVIDIA GPU via nvidia-smi
    if shutil.which("nvidia-smi"):
        try:
            proc = subprocess.run(
                ["nvidia-smi", "-L"],
                capture_output=True,
                text=True,
                timeout=4,
                check=False,
            )
            if proc.returncode == 0 and "GPU " in (proc.stdout or ""):
                return "cuda"
        except Exception:
            pass

    # On Windows, detect AMD/Intel DirectX 12 GPU for torch-directml
    if sys_name == "windows":
        try:
            proc = subprocess.run(
                [
                    "powershell",
                    "-NoProfile",
                    "-Command",
                    "(Get-CimInstance Win32_VideoController | Select-Object -ExpandProperty Name) -join ';'",
                ],
                capture_output=True,
                text=True,
                timeout=5,
                check=False,
            )
            names = (proc.stdout or "").lower()
            if "nvidia" in names or "geforce" in names or "rtx" in names or "gtx" in names:
                return "cuda"
            if any(k in names for k in ("radeon", "amd ", "arc ", "intel(r) iris", "intel(r) uhd")):
                return "directml"
        except Exception:
            pass

    return "cpu"


def _pip_install(args: Sequence[str], log_fn: Callable[[str], None]) -> bool:
    cmd: Optional[List[str]] = None
    if _has_module("pip"):
        cmd = [sys.executable, "-m", "pip", "install", "--disable-pip-version-check", *args]
    else:
        uv_bin = shutil.which("uv")
        if uv_bin:
            cmd = [uv_bin, "pip", "install", "--python", sys.executable, *args]
        else:
            # Try bootstrapping pip once via ensurepip (no-op if venv lacks ensurepip)
            try:
                ep = subprocess.run(
                    [sys.executable, "-m", "ensurepip", "--upgrade"],
                    capture_output=True,
                    text=True,
                    timeout=120,
                    check=False,
                )
                if ep.returncode == 0 and _has_module("pip"):
                    cmd = [sys.executable, "-m", "pip", "install", "--disable-pip-version-check", *args]
            except Exception:
                pass

    if cmd is None:
        log_fn(
            f"[Setup] Hinweis: Weder 'pip' noch 'uv' in dieser Python-Umgebung verfügbar — "
            f"optionales Paket ({' '.join(args)}) übersprungen."
        )
        return False

    try:
        log_fn(f"[Setup] Installiere Python-Paket: {' '.join(args)} ...")
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=600, check=False)
        if proc.returncode == 0:
            log_fn(f"[Setup] Erfolgreich installiert: {' '.join(args)}")
            return True
        err_tail = (proc.stderr or proc.stdout or "").strip().splitlines()[-3:]
        log_fn(f"[Setup] Hinweis: Konnte {' '.join(args)} nicht installieren ({' | '.join(err_tail)})")
        return False
    except Exception as exc:
        log_fn(f"[Setup] Hinweis: Paket-Installation übersprungen ({exc})")
        return False


def ensure_python_packages(
    auto_install: bool = True,
    install_gpu_torch: bool = True,
    log_fn: Callable[[str], None] = print,
) -> Dict[str, Any]:
    """Ensure helpful Python packages (certifi + GPU PyTorch when a GPU is present) are installed."""
    summary: Dict[str, Any] = {
        "installed": [],
        "already_ok": [],
        "failed": [],
        "gpu_hint": "cpu",
    }

    if not auto_install:
        return summary

    # 1) Always ensure lightweight SSL certificate bundle (prevents SSL errors on Windows/macOS)
    if _has_module("certifi"):
        summary["already_ok"].append("certifi")
    else:
        if _pip_install(["certifi"], log_fn):
            summary["installed"].append("certifi")
        else:
            summary["failed"].append("certifi")

    # 2) Optional GPU acceleration for GearSim (only installs when a GPU is actually detected!)
    gpu_hint = detect_gpu_accelerator()
    summary["gpu_hint"] = gpu_hint
    if not install_gpu_torch or gpu_hint == "cpu":
        return summary

    if gpu_hint == "cuda":
        has_cuda_torch = False
        if _has_module("torch"):
            try:
                import torch  # type: ignore

                has_cuda_torch = bool(torch.cuda.is_available())
            except Exception:
                has_cuda_torch = False
        if has_cuda_torch:
            summary["already_ok"].append("torch(cuda)")
        elif not _has_module("torch"):
            if _pip_install(["torch", "--index-url", "https://download.pytorch.org/whl/cu124"], log_fn):
                summary["installed"].append("torch(cuda)")
            else:
                summary["failed"].append("torch(cuda)")
    elif gpu_hint == "directml":
        if _has_module("torch_directml"):
            summary["already_ok"].append("torch-directml")
        else:
            if _pip_install(["torch-directml"], log_fn):
                summary["installed"].append("torch-directml")
            else:
                summary["failed"].append("torch-directml")
    elif gpu_hint == "mps":
        if _has_module("torch"):
            summary["already_ok"].append("torch(mps)")
        else:
            if _pip_install(["torch"], log_fn):
                summary["installed"].append("torch(mps)")
            else:
                summary["failed"].append("torch(mps)")

    return summary


# ============================================================================
# 2. AUTOMATIC WARCRAFT FOREVER & PLURIBUSDB PATH DISCOVERY
# ============================================================================


def _score_wow_forever_dir(path: Path) -> int:
    """Return >0 if path looks like a Warcraft Forever (1.60.1) directory; higher = better match."""
    try:
        if not path.is_dir():
            return 0
    except OSError:
        return 0

    name_low = path.name.lower()
    # Reject explicit non-Forever sibling flavor folders
    if name_low in ("_retail_", "_classic_", "_classic_era_", "_cata_", "_ptr_", "_beta_", "_xptr_"):
        return 0

    score = 0
    has_addons = (path / "Interface" / "AddOns").is_dir() or (path / "Interface").is_dir()
    has_wtf = (path / "WTF").is_dir()
    has_data = (path / "Data").is_dir() or (path.parent / "Data").is_dir()
    has_exe = any(
        (path / exe).is_file()
        for exe in ("Wow.exe", "WowClassic.exe", "Warcraft Forever.exe", "WarcraftForever.exe", "Wow-64.exe")
    )

    if not (has_addons or has_wtf or has_exe or (path / "Data").is_dir()):
        return 0

    if has_addons:
        score += 30
    if has_wtf:
        score += 20
    if has_data:
        score += 20
    if has_exe:
        score += 20

    # Check Warcraft Forever markers
    if "forever" in name_low:
        score += 80
    elif "forever" in str(path).lower():
        score += 45

    # Inspect .build.info in path or parent
    for binfo in (path / ".build.info", path.parent / ".build.info"):
        if binfo.is_file():
            try:
                head = binfo.read_text(encoding="utf-8", errors="ignore")[:4096].lower()
                if "1.60." in head or "forever" in head:
                    score += 100
                    break
            except OSError:
                pass

    # Bonus if Pluribus addons are already installed here
    addons_dir = path / "Interface" / "AddOns"
    if (addons_dir / "PluribusCore").is_dir() or (addons_dir / "PluribusDB").is_dir():
        score += 90

    return score


def _collect_windows_registry_wow_paths() -> List[Path]:
    found: List[Path] = []
    if platform.system().lower() != "windows":
        return found
    try:
        import winreg  # type: ignore

        reg_keys = [
            (winreg.HKEY_LOCAL_MACHINE, r"SOFTWARE\WOW6432Node\Blizzard Entertainment\World of Warcraft"),
            (winreg.HKEY_LOCAL_MACHINE, r"SOFTWARE\Blizzard Entertainment\World of Warcraft"),
            (winreg.HKEY_CURRENT_USER, r"SOFTWARE\Blizzard Entertainment\World of Warcraft"),
        ]
        for root, subkey in reg_keys:
            try:
                with winreg.OpenKey(root, subkey) as key:
                    val, _ = winreg.QueryValueEx(key, "InstallPath")
                    if val:
                        p = Path(str(val))
                        found.extend([p, p / "_forever_", p.parent / "_forever_"])
            except OSError:
                continue
    except Exception:
        pass
    return found


def detect_wow_forever_dir(
    explicit_dir: Optional[Path] = None,
    script_dir: Optional[Path] = None,
    extra_roots: Optional[Sequence[Path]] = None,
) -> Optional[Path]:
    """Automatically locate the local Warcraft Forever (1.60.1) installation folder."""
    if explicit_dir is not None:
        exp = explicit_dir.expanduser().resolve()
        if (exp / "_forever_").is_dir() and _score_wow_forever_dir(exp / "_forever_") > _score_wow_forever_dir(exp):
            return exp / "_forever_"
        return exp if exp.is_dir() else explicit_dir

    candidates: List[Path] = []

    # 1) Environment overrides
    for env_key in ("WOW_FOREVER_DIR", "WARCRAFT_FOREVER_DIR", "WOW_DIR"):
        raw = os.environ.get(env_key, "").strip()
        if raw:
            p = Path(raw).expanduser()
            candidates.extend([p, p / "_forever_"])

    # 2) Ancestor directories if script lives inside <WoW Forever>/Interface/AddOns/...
    base = (script_dir or Path(__file__).resolve().parent).resolve()
    for anc in [base, *base.parents]:
        candidates.append(anc)
        candidates.append(anc / "_forever_")

    # 3) Extra roots (used in unit tests or custom locations)
    for r in extra_roots or ():
        candidates.extend([r, r / "_forever_", r / "Warcraft Forever", r / "World of Warcraft" / "_forever_"])

    # 4) OS-specific standard install paths
    sys_name = platform.system().lower()
    home = Path.home()

    if sys_name == "windows":
        candidates.extend(_collect_windows_registry_wow_paths())
        drives = [f"{d}:\\" for d in "CDEFGH" if Path(f"{d}:\\").exists()]
        rel_paths = [
            r"Program Files (x86)\World of Warcraft\_forever_",
            r"Program Files\World of Warcraft\_forever_",
            r"Program Files (x86)\Warcraft Forever",
            r"Program Files\Warcraft Forever",
            r"Program Files (x86)\Warcraft Forever\_forever_",
            r"Games\World of Warcraft\_forever_",
            r"Games\Warcraft Forever",
            r"Games\Warcraft Forever\_forever_",
            r"Warcraft Forever",
            r"Warcraft Forever\_forever_",
            r"WoW Forever",
            r"World of Warcraft\_forever_",
            r"World of Warcraft",
        ]
        for drv in drives:
            for rel in rel_paths:
                candidates.append(Path(drv) / rel)
        candidates.extend([
            home / "Games" / "Warcraft Forever",
            home / "Games" / "World of Warcraft" / "_forever_",
            home / "Desktop" / "Warcraft Forever",
        ])
    elif sys_name == "darwin":
        candidates.extend([
            Path("/Applications/World of Warcraft/_forever_"),
            Path("/Applications/Warcraft Forever"),
            Path("/Applications/Warcraft Forever/_forever_"),
            home / "Applications" / "World of Warcraft" / "_forever_",
            home / "Applications" / "Warcraft Forever",
            home / "Games" / "Warcraft Forever",
        ])
    else:
        # Linux / SteamDeck / Lutris / Wine / WSL
        candidates.extend([
            home / "Games" / "warcraft-forever",
            home / "Games" / "Warcraft Forever",
            home / "Games" / "world-of-warcraft" / "drive_c" / "Program Files (x86)" / "World of Warcraft" / "_forever_",
            home / "Games" / "battlenet" / "drive_c" / "Program Files (x86)" / "World of Warcraft" / "_forever_",
            home / ".wine" / "drive_c" / "Program Files (x86)" / "World of Warcraft" / "_forever_",
            home / ".wine" / "drive_c" / "Program Files (x86)" / "Warcraft Forever",
            home / ".wine" / "drive_c" / "Games" / "Warcraft Forever",
        ])
        # WSL Windows drive mounts (/mnt/c..f)
        for drv in ("c", "d", "e", "f"):
            mnt = Path(f"/mnt/{drv}")
            if mnt.is_dir():
                candidates.extend([
                    mnt / "Program Files (x86)" / "World of Warcraft" / "_forever_",
                    mnt / "Program Files (x86)" / "Warcraft Forever",
                    mnt / "Games" / "Warcraft Forever",
                    mnt / "Games" / "World of Warcraft" / "_forever_",
                    mnt / "Warcraft Forever",
                ])

    best_path: Optional[Path] = None
    best_score = 0
    seen: Set[str] = set()
    for cand in candidates:
        try:
            key = str(cand.resolve())
        except OSError:
            continue
        if key in seen:
            continue
        seen.add(key)
        sc = _score_wow_forever_dir(cand)
        if sc > best_score:
            best_score = sc
            best_path = cand.resolve()

    return best_path if best_score >= 50 else None


def discover_saved_dumps(
    wow_dir: Optional[Path] = None,
    explicit_dumps: Sequence[Path] = (),
) -> List[Path]:
    """Find explicit --import-dump paths plus any WTF/Account/*/SavedVariables/PluribusCore.lua."""
    found: List[Path] = []
    seen: Set[str] = set()

    def _add(p: Path) -> None:
        try:
            rp = p.expanduser().resolve()
        except OSError:
            return
        key = str(rp)
        if key not in seen and rp.exists():
            seen.add(key)
            found.append(rp)

    for p in explicit_dumps:
        _add(p)

    if wow_dir is not None and wow_dir.is_dir():
        wtf_roots = [wow_dir / "WTF", wow_dir.parent / "WTF"]
        for wtf in wtf_roots:
            acc_dir = wtf / "Account"
            if acc_dir.is_dir():
                for sv in sorted(acc_dir.glob("*/SavedVariables/PluribusCore.lua")):
                    if sv.is_file() and sv.stat().st_size > 0:
                        _add(sv)
    return found


def resolve_pluribus_db_out_dir(
    explicit_out: Optional[Path],
    wow_dir: Optional[Path],
    repo_root: Path,
) -> Path:
    """Always resolve output cleanly to the target PluribusDB addon directory."""
    if explicit_out is not None:
        out = explicit_out.expanduser().resolve()
        # If user passed Interface/AddOns directly, automatically place inside PluribusDB/
        if out.name.lower() == "addons":
            return out / "PluribusDB"
        return out

    if wow_dir is not None and wow_dir.is_dir():
        addons = wow_dir / "Interface" / "AddOns"
        if addons.is_dir() or (wow_dir / "Interface").is_dir():
            return (addons / "PluribusDB").resolve()

    return (repo_root / "PluribusDB").resolve()


# ============================================================================
# 3. SMART CONDITIONAL HTTP FETCH & SHA-256 SYNC MANIFEST
# ============================================================================


class SyncState:
    """Persists HTTP ETag/Last-Modified/SHA-256 metadata and build stage fingerprints."""

    def __init__(self, cache_dir: Path) -> None:
        self.cache_dir = cache_dir
        self.path = cache_dir / "sync_state.json"
        self.data: Dict[str, Any] = {"version": 1, "urls": {}, "stages": {}}
        self._load()

    def _load(self) -> None:
        if not self.path.is_file():
            return
        try:
            loaded = json.loads(self.path.read_text(encoding="utf-8"))
            if isinstance(loaded, dict):
                self.data["urls"] = dict(loaded.get("urls") or {})
                self.data["stages"] = dict(loaded.get("stages") or {})
        except Exception:
            pass

    def save(self) -> None:
        self.cache_dir.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(self.data, indent=2, sort_keys=True), encoding="utf-8")
        tmp.replace(self.path)

    def get_url_meta(self, url: str) -> Dict[str, Any]:
        return dict(self.data["urls"].get(url) or {})

    def set_url_meta(self, url: str, meta: Dict[str, Any]) -> None:
        self.data["urls"][url] = meta
        self.save()

    def is_stage_up_to_date(
        self,
        stage: str,
        fingerprint: str,
        required_outputs: Sequence[Path],
    ) -> bool:
        rec = self.data["stages"].get(stage)
        if not isinstance(rec, dict) or rec.get("fingerprint") != fingerprint:
            return False
        saved_hashes = rec.get("output_hashes") or {}
        for out_file in required_outputs:
            if not out_file.is_file() or out_file.stat().st_size == 0:
                return False
            expected = saved_hashes.get(str(out_file.resolve()))
            if expected and sha256_file(out_file) != expected:
                return False
        return True

    def mark_stage_complete(
        self,
        stage: str,
        fingerprint: str,
        outputs: Sequence[Path],
    ) -> None:
        hashes: Dict[str, str] = {}
        for out_file in outputs:
            if out_file.is_file():
                hashes[str(out_file.resolve())] = sha256_file(out_file)
        self.data["stages"][stage] = {
            "fingerprint": fingerprint,
            "output_hashes": hashes,
            "updated_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        }
        self.save()


def compute_stage_fingerprint(parts: Dict[str, Any]) -> str:
    canonical = json.dumps(parts, sort_keys=True, default=str)
    return sha256_text(canonical)


def compute_wow_maps_signature(wow_dir: Optional[Path], maps_dir: Optional[Path]) -> str:
    """Fast fingerprint of Warcraft Forever map/build files without reading gigabytes."""
    entries: List[str] = []
    if wow_dir is not None and wow_dir.is_dir():
        for name in (".build.info", "Data/data/shmem", "Data/config"):
            p = wow_dir / name
            if p.is_file():
                st = p.stat()
                entries.append(f"{name}:{st.st_size}:{int(st.st_mtime)}")
        for idx_root in (wow_dir / "Data" / "data", wow_dir.parent / "Data" / "data"):
            if idx_root.is_dir():
                for idx_f in sorted(idx_root.glob("*.idx"))[:32]:
                    st = idx_f.stat()
                    entries.append(f"idx:{idx_f.name}:{st.st_size}:{int(st.st_mtime)}")
                break
    if maps_dir is not None and maps_dir.is_dir():
        for ext in ("*.adt", "*.map", "*.mmtile"):
            files = sorted(maps_dir.rglob(ext))
            entries.append(f"maps:{ext}:{len(files)}:{sum(f.stat().st_size for f in files[:200])}")
    return sha256_text("|".join(entries) or "none")


GENERATOR_SCRIPT_NAMES = (
    "fetch_wowhead_db.py",
    "sync_manager.py",
    "gear_simulator.py",
    "dbm_builder.py",
    "leveling_guide_builder.py",
    "datadump_importer.py",
    "update_pluribus.py",
)


def compute_scripts_signature(script_dir: Path) -> str:
    """SHA-256 fingerprint across all PluribusDB Python generator scripts."""
    entries: List[str] = []
    for name in GENERATOR_SCRIPT_NAMES:
        p = script_dir / name
        if p.is_file():
            entries.append(f"{name}:{sha256_file(p)}")
    return sha256_text("|".join(entries) or "none")


def smart_fetch_bytes(
    url: str,
    cache_path: Path,
    state: SyncState,
    user_agent: str = "PluribusDB/2.3",
    timeout: float = 25.0,
    opener: Optional[urllib.request.OpenerDirector] = None,
    force_refresh: bool = False,
    progress_cb: Optional[Callable[[int, int, float], None]] = None,
    log_fn: Optional[Callable[[str], None]] = None,
    label: str = "",
) -> Tuple[Optional[bytes], bool, str]:
    """
    Fetch a remote URL with conditional HTTP validation (ETag / Last-Modified / HEAD)
    and SHA-256 content diffing against the local cache.

    Returns: (raw_bytes_or_None, changed_bool, status_code_str)
      status in {'not-modified', 'same-hash', 'updated', 'downloaded', 'offline-cache', 'failed'}
    """
    cache_path.parent.mkdir(parents=True, exist_ok=True)
    have_cache = cache_path.is_file() and cache_path.stat().st_size > 0
    meta = state.get_url_meta(url)
    existing_hash = meta.get("sha256") or (sha256_file(cache_path) if have_cache else "")

    ssl_ctx = build_ssl_context()
    disp = label or cache_path.name

    def _open(req: urllib.request.Request) -> Any:
        if opener is not None:
            return opener.open(req, timeout=timeout)
        if ssl_ctx is not None:
            return urllib.request.urlopen(req, timeout=timeout, context=ssl_ctx)
        return urllib.request.urlopen(req, timeout=timeout)

    # 1) If we have a cached file and aren't forced, probe freshness cleanly first:
    #    - If ETag or Last-Modified is known -> send conditional GET (304 = instant zero-transfer!)
    #    - If neither is stored yet -> try lightweight HEAD to compare Content-Length/ETag/Last-Modified
    if have_cache and not force_refresh and not meta.get("etag") and not meta.get("last_modified"):
        try:
            head_req = urllib.request.Request(url, method="HEAD", headers={"User-Agent": user_agent})
            with _open(head_req) as hresp:
                r_etag = (hresp.headers.get("ETag") or "").strip()
                r_lm = (hresp.headers.get("Last-Modified") or "").strip()
                r_cl = (hresp.headers.get("Content-Length") or "").strip()
                local_size = cache_path.stat().st_size
                if r_cl.isdigit() and int(r_cl) == local_size and (r_etag or r_lm):
                    state.set_url_meta(url, {
                        "etag": r_etag,
                        "last_modified": r_lm,
                        "content_length": local_size,
                        "sha256": existing_hash,
                        "checked_at": int(time.time()),
                    })
                    if log_fn:
                        log_fn(f"  [check] {disp}: unverändert ({local_size:,} B, Remote-Header identisch)")
                    return cache_path.read_bytes(), False, "not-modified"
        except Exception:
            pass

    headers: Dict[str, str] = {"User-Agent": user_agent, "Accept": "*/*"}
    if have_cache and not force_refresh:
        if meta.get("etag"):
            headers["If-None-Match"] = str(meta["etag"])
        if meta.get("last_modified"):
            headers["If-Modified-Since"] = str(meta["last_modified"])

    req = urllib.request.Request(url, headers=headers)
    tmp_path = cache_path.with_suffix(cache_path.suffix + ".part")
    t0 = time.monotonic()

    try:
        with _open(req) as resp:
            cl_hdr = resp.headers.get("Content-Length")
            total_bytes = int(cl_hdr) if (cl_hdr and cl_hdr.isdigit()) else 0
            chunks: List[bytes] = []
            downloaded = 0
            while True:
                block = resp.read(65536)
                if not block:
                    break
                chunks.append(block)
                downloaded += len(block)
                if progress_cb is not None:
                    progress_cb(downloaded, total_bytes, time.monotonic() - t0)

            raw = b"".join(chunks)
            new_hash = sha256_bytes(raw)
            new_meta = {
                "etag": (resp.headers.get("ETag") or "").strip(),
                "last_modified": (resp.headers.get("Last-Modified") or "").strip(),
                "content_length": len(raw),
                "sha256": new_hash,
                "checked_at": int(time.time()),
            }

            if have_cache and existing_hash == new_hash:
                if tmp_path.exists():
                    tmp_path.unlink(missing_ok=True)
                state.set_url_meta(url, new_meta)
                if log_fn:
                    log_fn(f"  [diff] {disp}: Inhalt identisch (SHA-256 unverändert)")
                return raw, False, "same-hash"

            tmp_path.write_bytes(raw)
            tmp_path.replace(cache_path)
            state.set_url_meta(url, new_meta)
            status = "updated" if have_cache else "downloaded"
            if log_fn:
                tag = "aktualisiert" if have_cache else "geladen"
                log_fn(f"  [fetch] {disp}: {tag} ({len(raw):,} B, neue Daten erkannt)")
            return raw, True, status

    except urllib.error.HTTPError as exc:
        if exc.code == 304 and have_cache:
            meta["checked_at"] = int(time.time())
            meta["sha256"] = existing_hash
            state.set_url_meta(url, meta)
            if log_fn:
                log_fn(f"  [check] {disp}: aktuell (HTTP 304 Not Modified)")
            return cache_path.read_bytes(), False, "not-modified"
        if tmp_path.exists():
            tmp_path.unlink(missing_ok=True)
        if have_cache:
            if log_fn:
                log_fn(f"  [warn] {disp}: Remote-Prüfung fehlgeschlagen (HTTP {exc.code}) — nutze lokalen Cache")
            return cache_path.read_bytes(), False, "offline-cache"
        if log_fn:
            log_fn(f"  [warn] {disp}: Download fehlgeschlagen (HTTP {exc.code})")
        return None, False, "failed"
    except Exception as exc:
        if tmp_path.exists():
            tmp_path.unlink(missing_ok=True)
        if have_cache:
            if log_fn:
                log_fn(f"  [warn] {disp}: Offline/Netzwerkfehler ({type(exc).__name__}) — nutze lokalen Cache")
            return cache_path.read_bytes(), False, "offline-cache"
        if log_fn:
            log_fn(f"  [warn] {disp}: Download fehlgeschlagen ({type(exc).__name__}: {exc})")
        return None, False, "failed"


# ============================================================================
# 4. AUTOMATIC CLEANUP OF OLD / STALE DATA
# ============================================================================


def cleanup_stale_data(
    cache_dir: Path,
    out_dir: Path,
    script_dir: Path,
    keep_cache_names: Optional[Set[str]] = None,
    max_age_days: int = 30,
    log_fn: Optional[Callable[[str], None]] = None,
) -> Dict[str, int]:
    """Remove leftover temp files, legacy PluribusWowheadDB artifacts, stale caches & orphaned Data/*.lua."""
    stats = {"removed_files": 0, "removed_dirs": 0, "freed_bytes": 0}
    keep = set(keep_cache_names or ()) | {"sync_state.json", "Forever_Cache.json", "wago_builds.json"}
    cutoff = time.time() - max_age_days * 86400

    def _rm_file(p: Path) -> None:
        try:
            sz = p.stat().st_size
            p.unlink()
            stats["removed_files"] += 1
            stats["freed_bytes"] += sz
        except OSError:
            pass

    def _rm_dir(d: Path) -> None:
        try:
            sz = sum(f.stat().st_size for f in d.rglob("*") if f.is_file())
            shutil.rmtree(d)
            stats["removed_dirs"] += 1
            stats["freed_bytes"] += sz
        except OSError:
            pass

    # 1) Remove temp/partial files in cache_dir and out_dir
    for root in (cache_dir, out_dir):
        if not root.is_dir():
            continue
        for pat in ("*.part", "*.tmp", "*.bak"):
            for f in root.rglob(pat):
                if f.is_file():
                    _rm_file(f)

    # 2) Remove accidental tools/PluribusDB output folder when out_dir is elsewhere
    legacy_tools_db = script_dir / "PluribusDB"
    try:
        if legacy_tools_db.is_dir() and legacy_tools_db.resolve() != out_dir.resolve():
            _rm_dir(legacy_tools_db)
    except OSError:
        pass

    # 3) Remove legacy PluribusWowheadDB artifacts inside tools/ or cache_dir
    for legacy_parent in (script_dir, cache_dir):
        if not legacy_parent.is_dir():
            continue
        for legacy in legacy_parent.glob("PluribusWowheadDB*"):
            if legacy.is_dir():
                _rm_dir(legacy)
            elif legacy.is_file():
                _rm_file(legacy)

    # 4) Prune orphaned .lua files in out_dir/Data not belonging to current PluribusDB manifest
    data_dir = out_dir / "Data"
    if data_dir.is_dir():
        for lua_f in data_dir.glob("*.lua"):
            if lua_f.name not in KNOWN_PLURIBUS_DB_DATA_FILES:
                _rm_file(lua_f)

    # 5) Prune stale cache files older than max_age_days (ignoring actively kept cache files)
    if cache_dir.is_dir():
        for f in cache_dir.rglob("*"):
            if not f.is_file():
                continue
            if f.name in keep:
                continue
            try:
                if f.stat().st_mtime < cutoff:
                    _rm_file(f)
            except OSError:
                pass
        # Remove empty subdirectories inside cache_dir
        for d in sorted((p for p in cache_dir.rglob("*") if p.is_dir()), reverse=True):
            try:
                if not any(d.iterdir()):
                    d.rmdir()
                    stats["removed_dirs"] += 1
            except OSError:
                pass

    if log_fn and (stats["removed_files"] > 0 or stats["removed_dirs"] > 0):
        mb = stats["freed_bytes"] / (1024.0 * 1024.0)
        log_fn(
            f"[Cleanup] Aufgeräumt: {stats['removed_files']} veraltete Datei(en), "
            f"{stats['removed_dirs']} Ordner ({mb:.2f} MB freigegeben)."
        )

    return stats
