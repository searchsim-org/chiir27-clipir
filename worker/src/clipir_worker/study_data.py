"""Study-data inventory and export for ClipIR.

Two read-only capabilities that make ClipIR usable as a study tool:

- ``inventory()`` — every category ClipIR has captured: what it is, where it
  lives, how much there is, and whether it leaves the device (nothing does).
- ``export_bundle()`` — copy the captured data into one zip with a documented
  manifest and a measures file, so a participant can hand it to a researcher.

Everything is local; nothing is uploaded. The export copies from the store, it
never moves or mutates the originals, and it reads ``events.db`` through a
read-only connection + the SQLite backup API so the live database is untouched.
"""
from __future__ import annotations

import json
import os
import shutil
import sqlite3
import tempfile
import time
import zipfile
from pathlib import Path


def data_dir() -> Path:
    """The on-device store (mirrors clipir_worker.main)."""
    mac = Path.home() / "Library" / "Application Support" / "clipir"
    return mac if mac.exists() else Path.home() / ".local" / "share" / "clipir"


KNOWLEDGE_DIR = Path.home() / ".clipir" / "knowledge"


def _db_path() -> Path:
    return data_dir() / "events.db"


def _bytes(p: Path) -> int:
    if not p.exists():
        return 0
    if p.is_file():
        try:
            return p.stat().st_size
        except OSError:
            return 0
    total = 0
    for root, _dirs, files in os.walk(p):
        for name in files:
            try:
                total += (Path(root) / name).stat().st_size
            except OSError:
                pass
    return total


def _rows(table: str) -> int | None:
    db = _db_path()
    if not db.exists():
        return None
    try:
        con = sqlite3.connect(f"file:{db}?mode=ro", uri=True, timeout=2.0)
    except sqlite3.Error:
        return None
    try:
        return int(con.execute(f"SELECT count(*) FROM {table}").fetchone()[0])
    except sqlite3.Error:
        return None
    finally:
        con.close()


def _json_len(p: Path, key: str | None = None) -> int | None:
    if not p.exists():
        return None
    try:
        data = json.loads(p.read_text(encoding="utf-8"))
    except (json.JSONDecodeError, OSError, UnicodeDecodeError):
        return None
    if isinstance(data, list):
        return len(data)
    if isinstance(data, dict):
        if key and isinstance(data.get(key), list):
            return len(data[key])
        return len(data)
    return None


def _categories() -> list[dict]:
    """Single source of truth for the captured categories, shared by
    ``inventory()`` and ``export_bundle()``."""
    d = data_dir()
    return [
        {"category": "activity_events",
         "what": "App/window/title and timestamps of your activity",
         "path": str(d / "events.db"), "count": _rows("events"), "unit": "rows"},
        {"category": "annotations_episodes",
         "what": "Model descriptions grouped into tasks and episodes",
         "path": str(d / "events.db"), "count": _rows("episodes"), "unit": "episodes"},
        {"category": "skills",
         "what": "Reusable routines induced from repeated activity",
         "path": str(d / "events.db"), "count": _rows("generated_sops"), "unit": "skills"},
        {"category": "embeddings",
         "what": "Vectors for semantic search over your activity",
         "path": str(d / "events.db"), "count": _rows("vector_store"), "unit": "vectors"},
        {"category": "chat",
         "what": "Your messages and the assistant's replies",
         "path": str(d / "chats.json"), "count": _json_len(d / "chats.json"), "unit": "messages"},
        {"category": "skillbook",
         "what": "Which action types you accept, edit, or dismiss (feedback)",
         "path": str(KNOWLEDGE_DIR / "skillbook.json"),
         "count": _json_len(KNOWLEDGE_DIR / "skillbook.json"), "unit": "entries"},
        {"category": "recall_cache",
         "what": "The pre-baked 'where you left off' summary",
         "path": str(d / "recall-cache.json"), "count": None, "unit": "cache"},
        {"category": "observations",
         "what": "Session-continuity spans, activity clusters, telemetry",
         "path": str(KNOWLEDGE_DIR / "observations"), "count": None, "unit": "files"},
        {"category": "screenshots",
         "what": "Frames captured for annotation, deleted immediately after",
         "path": str(d / "screenshots"), "count": None, "unit": "transient"},
        {"category": "config",
         "what": "Your settings", "path": str(d / "config.toml"),
         "count": None, "unit": "file"},
    ]


def inventory() -> list[dict]:
    """Every captured category with its size on disk. ``leaves_device`` is
    always False: ClipIR does not upload."""
    out = []
    for c in _categories():
        c = dict(c)
        c["bytes"] = _bytes(Path(c["path"]))
        c["leaves_device"] = False
        out.append(c)
    return out


def measures() -> dict:
    """Best-effort study measures from what is available now. The loop measures
    (acceptance rate, resumption lag, edit distance, drift) require the
    interaction log and are reported as null until it lands."""
    inv = {c["category"]: c for c in _categories()}
    return {
        "generated_at": time.strftime("%Y-%m-%dT%H:%M:%S"),
        "corpus": {
            "activity_events": inv["activity_events"]["count"],
            "episodes": inv["annotations_episodes"]["count"],
            "skills": inv["skills"]["count"],
            "chat_messages": inv["chat"]["count"],
        },
        "loop": {
            "proposal_acceptance_rate": None,
            "resumption_lag_seconds": None,
            "edit_distance_mean": None,
            "skill_drift": None,
        },
        "note": "loop measures require the interaction log (planned); corpus counts are live",
    }


def _backup_db(dest: Path) -> bool:
    src = _db_path()
    if not src.exists():
        return False
    try:
        con = sqlite3.connect(f"file:{src}?mode=ro", uri=True, timeout=5.0)
    except sqlite3.Error:
        return False
    try:
        bck = sqlite3.connect(str(dest))
        try:
            con.backup(bck)
            return True
        finally:
            bck.close()
    except sqlite3.Error:
        return False
    finally:
        con.close()


# Verbatim files copied into the bundle, keyed by inventory category.
_FILE_CATEGORIES = {
    "chat": ["chats.json"],
    "skills": ["sops-index.json", "sop-registry.json"],
    "recall_cache": ["recall-cache.json"],
    "config": ["config.toml"],
}
_DB_CATEGORIES = {"activity_events", "annotations_episodes", "skills", "embeddings"}


def export_bundle(dest: str | None = None, include: list[str] | None = None) -> dict:
    """Write a zip of the captured data plus a manifest and measures. Read-only
    on the source. ``include`` optionally restricts to a subset of inventory
    categories; None means everything. Returns the path and a summary."""
    inv = inventory()
    want = set(include) if include else {c["category"] for c in inv}
    d = data_dir()
    stamp = time.strftime("%Y%m%d-%H%M%S")
    staging = Path(tempfile.mkdtemp(prefix="clipir-export-"))
    included: list[str] = []
    out_zip = Path(dest).expanduser() if dest else (d / f"clipir-study-{stamp}.zip")

    try:
        if want & _DB_CATEGORIES and _backup_db(staging / "events.db"):
            included.append("events.db")
        for cat, files in _FILE_CATEGORIES.items():
            if cat in want:
                for fname in files:
                    src = d / fname
                    if src.exists():
                        shutil.copy2(src, staging / fname)
                        included.append(fname)
        if "skillbook" in want and (KNOWLEDGE_DIR / "skillbook.json").exists():
            shutil.copy2(KNOWLEDGE_DIR / "skillbook.json", staging / "skillbook.json")
            included.append("skillbook.json")
        if "observations" in want and (KNOWLEDGE_DIR / "observations").exists():
            shutil.copytree(KNOWLEDGE_DIR / "observations", staging / "observations")
            included.append("observations/")

        manifest = {
            "schema": "clipir-study-bundle/1",
            "generated_at": time.strftime("%Y-%m-%dT%H:%M:%S"),
            "categories": [c for c in inv if c["category"] in want],
            "files": included,
            "note": "local export; nothing was uploaded",
        }
        (staging / "manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
        (staging / "measures.json").write_text(json.dumps(measures(), indent=2), encoding="utf-8")

        out_zip.parent.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(out_zip, "w", zipfile.ZIP_DEFLATED) as z:
            for root, _dirs, files in os.walk(staging):
                for name in files:
                    fp = Path(root) / name
                    z.write(fp, fp.relative_to(staging))
    finally:
        shutil.rmtree(staging, ignore_errors=True)

    return {
        "path": str(out_zip),
        "bytes": out_zip.stat().st_size if out_zip.exists() else 0,
        "included": included,
    }
