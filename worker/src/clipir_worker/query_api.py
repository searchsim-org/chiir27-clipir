"""Agent Query API — local HTTP server for read-only knowledge base access.

AI agents query this server to read procedures, profile, decisions,
triggers, constraints, context, and daily summaries from the knowledge
base.  An optional ``ActivitySearcher`` can be provided for full-text
search over VLM annotations.

The server binds to ``127.0.0.1`` only (no external access) and runs
in a daemon thread so it can be started alongside the worker process.

Usage::

    from clipir_worker.knowledge_base import KnowledgeBase
    from clipir_worker.query_api import QueryAPIServer

    kb = KnowledgeBase()
    server = QueryAPIServer(kb, port=9477)
    server.start()
    # ... server is now accepting requests ...
    server.stop()
"""

from __future__ import annotations

import http.server
import json
import logging
import re
import threading
from dataclasses import asdict
from typing import Any

from clipir_worker.knowledge_base import KnowledgeBase

logger = logging.getLogger(__name__)

_VERSION = "0.1.0"


def _config_path():
    from pathlib import Path
    import platform
    if platform.system() == "Darwin":
        return Path.home() / "Library" / "Application Support" / "clipir" / "config.toml"
    return Path.home() / ".config" / "clipir" / "config.toml"


def _read_actions_field(key: str, default: str = "") -> str:
    """Read a key from the ``[actions]`` block of config.toml."""
    try:
        text = _config_path().read_text(encoding="utf-8")
    except Exception:
        return default
    in_section = False
    for raw in text.splitlines():
        line = raw.strip()
        if line.startswith("["):
            in_section = line == "[actions]"
            continue
        if in_section and line.startswith(key):
            _, _, val = line.partition("=")
            return val.strip().strip("\"'") or default
    return default


def _read_gemini_api_key() -> str:
    """Read the Gemini key from the macOS Keychain (stored by the app under
    service com.clipir.app, account clipir-gemini-key)."""
    import platform
    import subprocess
    if platform.system() != "Darwin":
        import os
        return os.environ.get("GEMINI_API_KEY", "")
    try:
        result = subprocess.run(
            ["/usr/bin/security", "find-generic-password",
             "-s", "com.clipir.app", "-a", "clipir-gemini-key", "-w"],
            capture_output=True, text=True, timeout=5)
        if result.returncode == 0:
            return result.stdout.strip()
    except Exception:
        pass
    return ""


# Chat command detection (Home chat -> real actions)
_OPEN_RE = re.compile(
    r"^\s*(?:hey\s+clipir[,\s]+)?(?:please\s+)?(?:(?:can|could|would)\s+you\s+)?"
    r"(?:please\s+)?(?:open|launch|bring up|pull up|re-?open|fire up|start up|"
    r"take me (?:back )?to)\s+(?P<t>.+)$",
    re.I,
)
_QUESTION_RE = re.compile(
    r"\?|^\s*(?:what|when|why|where|who|which|how|is|are|was|were|do|did|does|"
    r"can you tell|could you tell|show me what|remind me (?:what|when|who|how))\b",
    re.I,
)


_AFFIRM_RE = re.compile(
    r"^\s*(?:yes|yeah|yep|yup|sure|ok|okay|fine|please(?:\s+do)?|do it|go ahead|"
    r"sounds good|that works|go for it|reopen them|open them|open those|let's do it|"
    r"y)\b[\s.!]*$",
    re.I,
)
_OFFER_RE = re.compile(
    r"would you like|want me to|shall i|should i|do you want|i can (?:open|reopen)|"
    r"\b(?:re-?open|open|bring up|pull up)\b",
    re.I,
)
# Pronoun targets that aren't openable on their own.
_VAGUE = {
    "those files", "these files", "those", "these", "them", "it", "that",
    "the files", "the file", "everything", "the documents", "those documents",
    "that for you", "this for you", "this", "that one", "the document", "the doc",
}
# Common home folders we can resolve to a real path.
_HOME_FOLDERS = {
    "documents": "Documents", "downloads": "Downloads", "desktop": "Desktop",
    "pictures": "Pictures", "movies": "Movies", "music": "Music",
    "home": "", "library": "Library",
}


def _resolve_target(target: str) -> str:
    """Map a known folder reference to a real path; otherwise return as-is."""
    from pathlib import Path
    t = re.sub(r"\s+folder$", "", target.strip().rstrip("/"), flags=re.I).lower()
    if t in _HOME_FOLDERS:
        name = _HOME_FOLDERS[t]
        return str(Path.home() / name) if name else str(Path.home())
    if t == "applications":
        return "/Applications"
    return target


def _detect_open_command(message: str) -> str:
    """Return the thing to open if `message` is an open command, else ""."""
    m = _OPEN_RE.match(message or "")
    if not m:
        return ""
    target = m.group("t").strip().strip("\"'’").rstrip(".!?").strip()
    target = re.sub(r"^(the|my|a|an)\s+", "", target, flags=re.I)
    target = re.sub(r"^(document|file|app|application|doc|note|folder|window|tab)\s+",
                    "", target, flags=re.I)
    target = re.sub(r"^(titled|called|named|for)\s+", "", target, flags=re.I)
    target = re.sub(r"\s+(app|application)$", "", target, flags=re.I)
    target = target.strip().strip("\"'’").strip()
    if not target or "?" in target:
        return ""
    return target


def _looks_like_question(message: str) -> bool:
    return bool(_QUESTION_RE.search(message or ""))


# ---- File search ("find/search for psd files over 100MB") -------------------

_SEARCH_RE = re.compile(r"\b(search|find|locate|look for|list|show me)\b", re.I)
_SIZE_UNITS = {"b": 1, "kb": 1_000, "mb": 1_000_000, "gb": 1_000_000_000,
               "tb": 1_000_000_000_000}
_SIZE_RE = re.compile(
    r"(more than|over|larger than|bigger than|greater than|at least|above|>=?|"
    r"less than|under|smaller than|below|<=?)\s*(\d+(?:\.\d+)?)\s*(tb|gb|mb|kb|b)\b",
    re.I,
)
_KNOWN_EXTS = {
    "psd", "ai", "eps", "sketch", "fig", "xd", "pdf", "png", "jpg", "jpeg", "gif",
    "tiff", "tif", "svg", "heic", "webp", "raw", "doc", "docx", "pages", "key",
    "ppt", "pptx", "xls", "xlsx", "numbers", "csv", "txt", "md", "rtf", "mp4",
    "mov", "avi", "mkv", "m4v", "mp3", "wav", "aiff", "flac", "zip", "dmg", "iso",
    "json", "xml", "html", "css", "js", "ts", "py", "swift", "rs",
}
_CATEGORIES = {
    "image": "public.image", "images": "public.image", "photo": "public.image",
    "photos": "public.image", "picture": "public.image", "pictures": "public.image",
    "screenshot": "public.image", "screenshots": "public.image",
    "video": "public.movie", "videos": "public.movie", "movie": "public.movie",
    "movies": "public.movie", "audio": "public.audio", "music": "public.audio",
    "song": "public.audio", "songs": "public.audio", "pdf": "com.adobe.pdf",
}
_HOME_SCOPES = {"documents": "Documents", "downloads": "Downloads", "desktop": "Desktop",
                "pictures": "Pictures", "movies": "Movies", "music": "Music"}


def _parse_size(message: str):
    """Return (min_bytes, max_bytes) from phrases like 'more than 100MB'."""
    lo = hi = None
    for kw, num, unit in _SIZE_RE.findall(message or ""):
        n = int(float(num) * _SIZE_UNITS[unit.lower()])
        k = kw.lower()
        if any(w in k for w in ("less", "under", "smaller", "below", "<")):
            hi = n
        else:
            lo = n
    return lo, hi


def _parse_filetype(message: str):
    """Return (extension, uti_category) found in the message."""
    m = (message or "").lower()
    em = re.search(r"\.?([a-z0-9]{2,6})\s+files?\b", m) or re.search(r"\.([a-z0-9]{2,6})\b", m)
    if em and em.group(1) in _KNOWN_EXTS:
        return em.group(1), None
    for word, uti in _CATEGORIES.items():
        if re.search(rf"\b{word}\b", m):
            return None, uti
    return None, None


def _parse_scope(message: str):
    from pathlib import Path
    m = re.search(r"\bin\s+(?:my\s+|the\s+)?(documents|downloads|desktop|pictures|movies|music)\b",
                  message or "", re.I)
    if m:
        return str(Path.home() / _HOME_SCOPES[m.group(1).lower()])
    return None


def _parse_name(message: str):
    m = re.search(r"\b(?:named|called)\s+[\"'“]?([\w .+-]{1,40}?)[\"'”]?(?:\s+(?:in|that|over|under|modified|from)\b|[.?!]*$)",
                  message or "", re.I)
    if m:
        return m.group(1).strip()
    m = re.search(r"\bwith\s+[\"'“]?([\w .+-]{1,40}?)[\"'”]?\s+in\s+(?:the|its)\s+name", message or "", re.I)
    return m.group(1).strip() if m else None


_DATE_TOKENS = {
    "today": "$time.today", "yesterday": "$time.yesterday",
    "this week": "$time.this_week", "this month": "$time.this_month",
    "this year": "$time.this_year",
}


def _parse_date(message: str):
    """Return an mdfind time token for a 'modified ...' phrase, else None."""
    m = (message or "").lower()
    if not re.search(r"\b(modified|changed|edited|created|from|since|recent)\b", m) \
       and not any(p in m for p in _DATE_TOKENS):
        return None
    r = re.search(r"last\s+(\d+)\s+(day|week|month)s?", m)
    if r:
        n, unit = int(r.group(1)), r.group(2)
        secs = n * {"day": 86400, "week": 604800, "month": 2592000}[unit]
        return f"$time.now(-{secs})"
    for phrase, tok in _DATE_TOKENS.items():
        if phrase in m:
            return tok
    if "recent" in m or "lately" in m:
        return "$time.this_week"
    return None


def _detect_search_command(message: str):
    if not _SEARCH_RE.search(message or ""):
        return None
    lo, hi = _parse_size(message)
    ext, category = _parse_filetype(message)
    name = _parse_name(message)
    modified = _parse_date(message)
    if not (ext or category or lo or hi or name or modified):
        return None
    return {"ext": ext, "category": category, "min": lo, "max": hi,
            "name": name, "modified": modified, "scope": _parse_scope(message)}


# ---- Other native commands (web search, screenshot, lock, quit app) ---------

_WEBSEARCH_RE = re.compile(
    r"\b(?:google|search\s+(?:the\s+)?(?:web|internet)(?:\s+for)?|look\s+up|"
    r"search\s+online\s+for)\s+(?P<q>.+)", re.I)
_SCREENSHOT_RE = re.compile(r"\b(?:take|grab|capture)\b[^.?!]*\bscreenshot|\bscreen\s?shot\b", re.I)
_LOCK_RE = re.compile(r"\block\s+(?:the\s+|my\s+)?(?:screen|mac|computer|laptop)\b|"
                      r"\b(?:sleep|turn off)\s+(?:the\s+|my\s+)?(?:screen|display)\b", re.I)
_QUIT_RE = re.compile(r"\bquit\s+(?:the\s+)?(?P<t>.+?)(?:\s+app)?[.?!]*$", re.I)


def _detect_web_search(message: str):
    m = _WEBSEARCH_RE.search(message or "")
    if not m:
        return None
    q = m.group("q").strip().strip("\"'“”").rstrip(".?!").strip()
    q = re.sub(r"\s+(?:online|on the (?:web|internet))$", "", q, flags=re.I).strip()
    return q or None


def _detect_screenshot(message: str):
    """Map a screenshot request to a typed action, e.g. {"kind": "screenshot"}."""
    return {"kind": "screenshot"} if _SCREENSHOT_RE.search(message or "") else None


def _detect_lock(message: str):
    """Map a lock/sleep request to a typed action, e.g. {"kind": "lock"}."""
    return {"kind": "lock"} if _LOCK_RE.search(message or "") else None


def _detect_quit_app(message: str):
    m = _QUIT_RE.match((message or "").strip())
    if not m:
        return None
    t = m.group("t").strip().strip("\"'“”")
    return t if t and t.lower() not in _VAGUE else None


def _scope_path(word):
    from pathlib import Path
    if word and word.lower() in _HOME_SCOPES:
        return str(Path.home() / _HOME_SCOPES[word.lower()])
    return None


_VOLUME_SET_RE = re.compile(r"\bvolume\b[^0-9]*(\d{1,3})\s*%?|\bset\s+(?:the\s+)?volume\s+to\s+(\d{1,3})", re.I)


def _detect_volume(message: str):
    m = message or ""
    if re.search(r"\bunmute\b|\bturn\s+(?:the\s+)?(?:sound|volume)\s+back\s+on\b", m, re.I):
        return {"kind": "volume", "op": "unmute"}
    if re.search(r"\bmute\b|\bsilence\b", m, re.I):
        return {"kind": "volume", "op": "mute"}
    sm = _VOLUME_SET_RE.search(m)
    if sm:
        val = int(sm.group(1) or sm.group(2))
        return {"kind": "volume", "op": "set", "value": max(0, min(100, val))}
    if re.search(r"\b(volume up|turn (?:it|the volume|the sound) up|louder|crank it)\b", m, re.I):
        return {"kind": "volume", "op": "up"}
    if re.search(r"\b(volume down|turn (?:it|the volume|the sound) down|quieter|lower the volume)\b", m, re.I):
        return {"kind": "volume", "op": "down"}
    return None


def _detect_media(message: str):
    m = (message or "").lower()
    if re.search(r"\b(next|skip)\b.*\b(song|track)\b|\bnext (song|track)\b|\bskip (?:this |the )?(?:song|track)\b", m):
        return {"kind": "media", "op": "next"}
    if re.search(r"\b(previous|last|go back a)\b.*\b(song|track)\b|\bprevious (song|track)\b", m):
        return {"kind": "media", "op": "previous"}
    if re.search(r"\bpause\b(?:\s+(?:the\s+)?(?:music|song|playback))?\b", m):
        return {"kind": "media", "op": "playpause"}
    if re.search(r"\b(?:play|resume)\s+(?:some\s+)?(?:music|the (?:song|track|music|playback))\b", m) \
       or re.match(r"^\s*(?:play|resume)\s+music\b", m):
        return {"kind": "media", "op": "playpause"}
    return None


def _detect_appearance(message: str):
    m = (message or "").lower()
    if not re.search(r"\b(dark|light)\s+(mode|theme)\b", m):
        return None
    if "light" in m:
        return {"kind": "appearance", "mode": "light"}
    if re.search(r"\b(turn off|disable|exit|leave|get out of)\b", m):
        return {"kind": "appearance", "mode": "light"}
    if re.search(r"\b(toggle|switch|flip)\b", m):
        return {"kind": "appearance", "mode": "toggle"}
    return {"kind": "appearance", "mode": "dark"}


def _detect_new_note(message: str):
    m = re.search(r"\b(?:make|take|create|write|jot down|add|start)\s+(?:me\s+)?(?:a\s+)?(?:new\s+|quick\s+)?"
                  r"note\b\s*(?:that|saying|about|:|-|to)?\s*(?P<t>.*)$", message or "", re.I)
    if not m:
        m = re.match(r"^\s*note\s+(?:that|to)\s+(?P<t>.+)$", message or "", re.I)
    if m:
        text = m.group("t").strip().strip("\"'“”").strip()
        if len(text) >= 2:
            return {"kind": "new_note", "text": text}
    return None


def _detect_new_folder(message: str):
    m = re.search(r"\b(?:make|create|new|add)\s+(?:me\s+)?(?:a\s+)?(?:new\s+)?folder\b"
                  r"(?:\s+(?:named|called)\s+[\"'“]?(?P<n>[\w .+-]{1,50}?)[\"'”]?)?"
                  r"(?:\s+(?:in|inside|on)\s+(?:my\s+|the\s+)?(?P<s>documents|downloads|desktop|pictures|movies|music))?\s*[.?!]*$",
                  message or "", re.I)
    if not m:
        return None
    return {"kind": "new_folder", "name": (m.group("n") or "New Folder").strip(),
            "scope": _scope_path(m.group("s"))}


def _detect_reveal(message: str):
    m = re.search(r"\b(?:reveal|show|find)\s+(?P<t>.+?)\s+in\s+(?:the\s+)?finder\b", message or "", re.I)
    if not m:
        return None
    t = re.sub(r"^(the|my|a)\s+", "", m.group("t").strip().strip("\"'“”"), flags=re.I).strip()
    return {"kind": "reveal_named", "target": t} if t and t.lower() not in _VAGUE else None


def _detect_clipboard(message: str):
    m = (message or "").strip()
    if re.search(r"\b(?:what(?:'s|s| is)?\s+(?:on|in)\s+(?:my\s+)?clipboard|read\s+(?:my\s+)?clipboard|"
                 r"show\s+(?:me\s+)?(?:my\s+)?clipboard|what did i (?:just )?copy)\b", m, re.I):
        return {"kind": "clipboard", "op": "read"}
    cm = re.search(r"\bcopy\b\s+(?:to\s+(?:the\s+)?clipboard[:,]?\s*)?(?P<t>.+?)"
                   r"(?:\s+to\s+(?:the\s+)?clipboard)?[.?!]*$", m, re.I)
    if cm:
        t = cm.group("t").strip().strip("\"'“”")
        if t and t.lower() not in _VAGUE:
            return {"kind": "clipboard", "op": "copy", "text": t}
    return None


def _detect_empty_trash(message: str):
    if re.search(r"\bempty\s+(?:the\s+|my\s+)?trash\b|\btake out the trash\b", message or "", re.I):
        return {"kind": "empty_trash"}
    return None


def _detect_timer(message: str):
    m = message or ""
    if not re.search(r"\btimer\b|\bset\s+(?:a\s+)?alarm\b", m, re.I):
        return None
    num = re.search(r"(\d+)\s*(hour|hr|minute|min|second|sec)s?", m, re.I)
    if num:
        n, unit = int(num.group(1)), num.group(2).lower()
    else:
        one = re.search(r"\b(?:a|an|one)\s+(hour|minute|second)\b", m, re.I)
        if not one:
            return None
        n, unit = 1, one.group(1).lower()
    secs = n * (3600 if unit[0] == "h" else 60 if unit[0] == "m" else 1)
    word = "hour" if unit[0] == "h" else "minute" if unit[0] == "m" else "second"
    return {"kind": "timer", "seconds": secs, "label": f"{n} {word}{'s' if n != 1 else ''}"}


def _detect_recording(message: str):
    m = message or ""
    if re.search(r"\b(?:stop|end|finish|pause)\s+(?:the\s+)?(?:focus\s+)?recording\b|\bstop recording\b", m, re.I):
        return {"kind": "recording", "op": "stop"}
    rm = re.search(r"\b(?:start|begin)\s+(?:a\s+)?(?:new\s+)?(?:focus\s+)?recording\b"
                   r"(?:\s+(?:of|for|called|titled|named)\s+(?P<t>.+))?", m, re.I)
    if rm:
        return {"kind": "recording", "op": "start", "title": (rm.groupdict().get("t") or "").strip().strip("\"'“”")}
    if re.search(r"\brecord\s+(?:my|this)\s+(?:session|workflow|task|screen)\b", m, re.I):
        return {"kind": "recording", "op": "start", "title": ""}
    return None


def _human_size(n: float) -> str:
    size = float(n)
    for unit in ("B", "KB", "MB", "GB"):
        if size < 1000:
            return f"{size:.0f} {unit}" if size == int(size) else f"{size:.1f} {unit}"
        size /= 1000.0
    return f"{size:.0f} TB" if size == int(size) else f"{size:.1f} TB"


def _describe_spec(spec) -> str:
    what = spec["ext"].upper() + " files" if spec["ext"] else (
        "files" if not spec.get("category") else spec["category"].split(".")[-1] + " files")
    if spec.get("name"):
        what += f" named “{spec['name']}”"
    if spec.get("min"):
        what += f" over {_human_size(spec['min'])}"
    if spec.get("max"):
        what += f" under {_human_size(spec['max'])}"
    if spec.get("scope"):
        what += f" in {spec['scope'].rsplit('/', 1)[-1]}"
    if spec.get("modified"):
        pretty = {"$time.today": "today", "$time.yesterday": "yesterday",
                  "$time.this_week": "this week", "$time.this_month": "this month",
                  "$time.this_year": "this year"}.get(spec["modified"], "recently")
        what += f" modified {pretty}"
    return what


def _run_file_search(spec, limit: int = 15):
    import os
    import subprocess
    clauses = []
    if spec["ext"]:
        clauses.append(f'kMDItemFSName == "*.{spec["ext"]}"c')
    if spec["category"]:
        clauses.append(f'kMDItemContentTypeTree == "{spec["category"]}"')
    if spec["min"] is not None:
        clauses.append(f"kMDItemFSSize > {spec['min']}")
    if spec["max"] is not None:
        clauses.append(f"kMDItemFSSize < {spec['max']}")
    if not clauses:
        return []
    args = ["/usr/bin/mdfind"]
    if spec["scope"]:
        args += ["-onlyin", spec["scope"]]
    args.append(" && ".join(clauses))
    try:
        out = subprocess.run(args, capture_output=True, text=True, timeout=12)
    except Exception:
        return []
    results = []
    for path in out.stdout.splitlines():
        if not path:
            continue
        try:
            results.append((path, os.path.getsize(path)))
        except OSError:
            continue
    results.sort(key=lambda x: x[1], reverse=True)
    return results[:limit]


def _is_affirmation(message: str) -> bool:
    return bool(_AFFIRM_RE.match(message or ""))


def _last_assistant_text(history) -> str:
    for m in reversed(history or []):
        if m.get("role") == "assistant":
            return m.get("text", "") or ""
    return ""


def _carryover_open_target(text: str) -> str:
    """Pull a concrete open-target out of a prior assistant offer, or "" if the
    offer was too vague to act on. Prefers a quoted title (the usual case:
    'a document titled "Project Outline"')."""
    text = text or ""
    # 1) A quoted title is the most reliable signal.
    q = re.search(r"[\"“]([^\"”]{2,})[\"”]", text)
    if q:
        cand = q.group(1).strip().rstrip(".!?,").strip()
        if cand and cand.lower() not in _VAGUE:
            return _resolve_target(cand)
    # 2) A home folder reference.
    folder = re.search(r"\b(documents|downloads|desktop|pictures|movies|music)\b", text, re.I)
    if folder:
        return _resolve_target(folder.group(1))
    # 3) A generic "open X", dropping trailing "for you" / "again".
    m = re.search(r"\b(?:re-?open|open|bring up|pull up)\s+(.+?)"
                  r"(?:\s+(?:for you|for me|again))?[.?!]*$", text, re.I)
    if m:
        cand = m.group(1).strip().strip("\"'’")
        cand = re.sub(r"\s+(?:for you|for me)$", "", cand, flags=re.I).strip()
        if not cand or cand.lower() in _VAGUE:
            return ""
        return _resolve_target(cand)
    return ""


# URL patterns
_PROCEDURE_SLUG_RE = re.compile(r"^/procedures/([a-zA-Z0-9_-]+)$")
_CONTEXT_NAME_RE = re.compile(r"^/context/([a-zA-Z0-9_-]+)$")
_DAILY_DATE_RE = re.compile(r"^/daily/(\d{4}-\d{2}-\d{2})$")
_BUNDLE_SLUG_RE = re.compile(r"^/bundle/([a-zA-Z0-9_-]+)$")


def _compute_freshness(proc: dict) -> float:
    """Compute freshness score, importing lazily to avoid circular imports."""
    try:
        from clipir_worker.staleness_detector import procedure_freshness
        return procedure_freshness(proc)
    except Exception:
        return 1.0


class QueryAPIHandler(http.server.BaseHTTPRequestHandler):
    """HTTP request handler for the knowledge base query API.

    Each handler method reads from ``self.server.knowledge_base``.
    ``POST /search`` reads from ``self.server.activity_searcher`` if
    available.
    """

    # Suppress default stderr logging — route through Python logger instead
    def log_message(self, format: str, *args: Any) -> None:  # noqa: A002
        logger.debug("QueryAPI %s %s", self.client_address[0], format % args)

    # ------------------------------------------------------------------
    # GET dispatcher
    # ------------------------------------------------------------------

    def do_GET(self) -> None:  # noqa: N802
        """Route GET requests to the appropriate handler."""
        path = self.path.split("?")[0]  # strip query string

        try:
            if path == "/health":
                self._handle_health()
            elif path == "/inventory":
                self._handle_inventory()
            elif path == "/measures":
                self._handle_measures()
            elif path == "/procedures":
                self._handle_procedures_list()
            elif _PROCEDURE_SLUG_RE.match(path):
                slug = _PROCEDURE_SLUG_RE.match(path).group(1)  # type: ignore[union-attr]
                self._handle_procedure_detail(slug)
            elif path == "/profile":
                self._handle_profile()
            elif path == "/decisions":
                self._handle_decisions()
            elif path == "/triggers":
                self._handle_triggers()
            elif path == "/constraints":
                self._handle_constraints()
            elif _CONTEXT_NAME_RE.match(path):
                name = _CONTEXT_NAME_RE.match(path).group(1)  # type: ignore[union-attr]
                self._handle_context(name)
            elif _DAILY_DATE_RE.match(path):
                date = _DAILY_DATE_RE.match(path).group(1)  # type: ignore[union-attr]
                self._handle_daily(date)
            elif _BUNDLE_SLUG_RE.match(path):
                slug = _BUNDLE_SLUG_RE.match(path).group(1)  # type: ignore[union-attr]
                self._handle_bundle(slug)
            elif path == "/ready":
                self._handle_ready()
            elif path == "/available":
                self._handle_available()
            elif path == "/curation/queue":
                self._handle_curation_queue()
            elif path == "/curation/merges":
                self._handle_curation_merges()
            elif path == "/curation/upgrades":
                self._handle_curation_upgrades()
            elif path == "/curation/families":
                self._handle_curation_families()
            elif path == "/curation/summary":
                self._handle_curation_summary()
            elif path.startswith("/validate/"):
                slug = path[len("/validate/"):]
                if slug:
                    self._handle_validate(slug)
                else:
                    self._send_error(400, "Missing slug")
            elif path.startswith("/curation/drift/"):
                slug = path[len("/curation/drift/"):]
                if slug:
                    self._handle_curation_drift(slug)
                else:
                    self._send_error(400, "Missing slug")
            elif path == "/health/detailed":
                self._handle_health_detailed()
            elif path == "/telemetry/trend":
                self._handle_telemetry_trend()
            elif path == "/version":
                self._handle_version()
            elif path == "/recall":
                self._handle_recall()
            elif path == "/skills":
                self._handle_skills()
            else:
                self._send_error(404, f"Not found: {path}")
        except Exception:
            logger.exception("Internal error handling GET %s", path)
            self._send_error(500, "Internal server error")

    def _handle_skills(self) -> None:
        """GET /skills — what ClipIR has learned about the user's action prefs."""
        skillbook = getattr(self.server, "skillbook", None)  # type: ignore[attr-defined]
        if skillbook is None:
            self._send_json({"skill_count": 0, "trace_count": 0, "skills": [], "by_kind": {}})
            return
        try:
            self._send_json(skillbook.summary())
        except Exception:
            self._send_json({"skill_count": 0, "trace_count": 0, "skills": [], "by_kind": {}})

    def _handle_recall(self) -> None:
        """GET /recall?date=&app=&start=&end= — LLM-synthesized context recall.

        Answers "what was I doing / where did I stop / who was I talking to" from
        observed activity. ``date`` defaults to today when omitted.
        """
        from urllib.parse import urlparse, parse_qs

        engine = getattr(self.server, "context_engine", None)  # type: ignore[attr-defined]
        if engine is None:
            self._send_json({"error": "context engine unavailable", "grounded": False})
            return
        q = parse_qs(urlparse(self.path).query)

        def _g(key: str):
            val = q.get(key, [None])[0]
            return val or None

        result = engine.recall(
            date=_g("date"), app=_g("app"), start_time=_g("start"), end_time=_g("end")
        )
        self._send_json(result.to_dict())

    # ------------------------------------------------------------------
    # POST dispatcher
    # ------------------------------------------------------------------

    def do_POST(self) -> None:  # noqa: N802
        """Route POST requests to the appropriate handler."""
        path = self.path.split("?")[0]

        try:
            if path == "/search":
                self._handle_search()
            elif path == "/curation/merge":
                self._handle_curation_merge_action()
            elif path == "/curation/promote":
                self._handle_curation_promote()
            elif path == "/curation/demote":
                self._handle_curation_demote()
            elif path == "/curation/archive":
                self._handle_curation_archive()
            elif path == "/curation/dismiss-merge":
                self._handle_curation_dismiss_merge()
            elif path == "/curation/dismiss-drift":
                self._handle_curation_dismiss_drift()
            elif path == "/search/semantic":
                self._handle_semantic_search()
            elif path == "/actions/propose":
                self._handle_propose()
            elif path == "/actions/execute":
                self._handle_execute()
            elif path == "/actions/feedback":
                self._handle_feedback()
            elif path == "/chat":
                self._handle_chat()
            elif path == "/export":
                self._handle_export()
            else:
                self._send_error(404, f"Not found: {path}")
        except Exception:
            logger.exception("Internal error handling POST %s", path)
            self._send_error(500, "Internal server error")

    def _handle_inventory(self) -> None:
        """GET /inventory -> the data inventory: what is captured and where."""
        from clipir_worker import study_data
        self._send_json({"inventory": study_data.inventory()})

    def _handle_measures(self) -> None:
        """GET /measures -> best-effort study measures from the local store."""
        from clipir_worker import study_data
        self._send_json(study_data.measures())

    def _handle_export(self) -> None:
        """POST /export {"include": [...], "dest": "..."} -> write a study bundle zip."""
        content_length = int(self.headers.get("Content-Length", 0))
        raw = self.rfile.read(content_length) if content_length else b"{}"
        try:
            body = json.loads(raw or b"{}")
        except (json.JSONDecodeError, UnicodeDecodeError) as exc:
            self._send_error(400, f"Invalid JSON: {exc}")
            return
        from clipir_worker import study_data
        result = study_data.export_bundle(dest=body.get("dest"), include=body.get("include"))
        self._send_json(result)

    def _handle_propose(self) -> None:
        """POST /actions/propose  {"context": "..."} -> approval-gated proposals."""
        proposer = getattr(self.server, "action_proposer", None)  # type: ignore[attr-defined]
        if proposer is None:
            self._send_error(501, "Action layer not available")
            return
        content_length = int(self.headers.get("Content-Length", 0))
        raw = self.rfile.read(content_length) if content_length else b"{}"
        try:
            body = json.loads(raw or b"{}")
        except (json.JSONDecodeError, UnicodeDecodeError) as exc:
            self._send_error(400, f"Invalid JSON: {exc}")
            return
        proposals = proposer.propose(body.get("context", "") or "")
        self._send_json(
            {"proposals": [p.to_dict() for p in proposals], "count": len(proposals)}
        )

    def _handle_execute(self) -> None:
        """POST /actions/execute {"action": {...}} -> run via the Gemini Computer
        Use backend (the local backend executes in the app, not here). Returns an
        honest result; never fakes success."""
        content_length = int(self.headers.get("Content-Length", 0))
        raw = self.rfile.read(content_length) if content_length else b"{}"
        try:
            body = json.loads(raw or b"{}")
        except (json.JSONDecodeError, UnicodeDecodeError) as exc:
            self._send_error(400, f"Invalid JSON: {exc}")
            return
        action = body.get("action") or {}
        if not action.get("kind"):
            self._send_error(400, "Missing action.kind")
            return

        api_key = _read_gemini_api_key()
        if not api_key:
            self._send_json({"executed": False,
                             "detail": "No Gemini API key is set. Add one in Settings → Actions.",
                             "backend": "gemini"})
            return
        try:
            from clipir_worker.gemini_action import GeminiActionExecutor
        except Exception as exc:
            self._send_json({"executed": False,
                             "detail": f"Gemini backend unavailable: {exc}", "backend": "gemini"})
            return
        model = _read_actions_field("gemini_model", "") or None
        executor = GeminiActionExecutor(api_key, model=model) if model else GeminiActionExecutor(api_key)
        result = executor.execute(action)
        self._send_json(result.to_dict())

    def _handle_feedback(self) -> None:
        """POST /actions/feedback {kind, title, decision} -> record a decision the
        skillbook learns from. decision ∈ {approved, executed, dismissed, failed}."""
        skillbook = getattr(self.server, "skillbook", None)  # type: ignore[attr-defined]
        content_length = int(self.headers.get("Content-Length", 0))
        raw = self.rfile.read(content_length) if content_length else b"{}"
        try:
            body = json.loads(raw or b"{}")
        except (json.JSONDecodeError, UnicodeDecodeError) as exc:
            self._send_error(400, f"Invalid JSON: {exc}")
            return
        if skillbook is not None:
            try:
                skillbook.record_trace(
                    body.get("kind", ""), body.get("title", ""),
                    body.get("decision", ""), body.get("detail", ""))
            except Exception:
                logger.debug("skillbook.record_trace failed", exc_info=True)
        self._send_json({"recorded": True})

    def _handle_chat(self) -> None:
        """POST /chat {"message","history"} -> {"reply", "action"}.

        The chat can now act, not just talk. A message is first checked for a
        command: "open X" becomes a native open action the app runs; a
        scheduling / email / reminder request becomes an approval-gated proposal
        the app surfaces for review. Anything else is a normal grounded reply
        with action=null. Nothing is claimed done that wasn't.
        """
        content_length = int(self.headers.get("Content-Length", 0))
        raw = self.rfile.read(content_length) if content_length else b"{}"
        try:
            body = json.loads(raw or b"{}")
        except (json.JSONDecodeError, UnicodeDecodeError) as exc:
            self._send_error(400, f"Invalid JSON: {exc}")
            return
        message = body.get("message", "") or ""
        history = body.get("history") or []
        need_target = ("I'm not sure which file or app you mean. Tell me the name — "
                       "for example \"open Q3 Budget\" or \"open Safari\" — and I'll open it.")

        # 0) file search ("find psd files over 100MB"). The worker only PARSES the
        # request; the app runs the Spotlight query and reveals the matches,
        # because a background launchd process has no access to the user's
        # Spotlight session / protected folders. Runs before "open" so a compound
        # "open Finder and search ..." is treated as the search it really is.
        spec = _detect_search_command(message)
        if spec:
            self._send_json({"reply": "", "action": {
                "kind": "search",
                "ext": spec["ext"], "category": spec["category"],
                "min": spec["min"], "max": spec["max"], "scope": spec["scope"],
                "name": spec["name"], "modified": spec["modified"],
                "describe": _describe_spec(spec),
            }})
            return

        # 0b) other native tasks (not Finder): web search, screenshot, lock, quit.
        web = _detect_web_search(message)
        if web:
            self._send_json({"reply": "", "action": {"kind": "web_search", "query": web}})
            return
        shot = _detect_screenshot(message)
        if shot:
            self._send_json({"reply": "", "action": shot})
            return
        lock = _detect_lock(message)
        if lock:
            self._send_json({"reply": "", "action": lock})
            return
        quit_target = _detect_quit_app(message)
        if quit_target:
            self._send_json({"reply": "", "action": {"kind": "quit_app", "target": quit_target}})
            return
        for detector in (_detect_volume, _detect_media, _detect_appearance,
                         _detect_new_note, _detect_new_folder, _detect_reveal,
                         _detect_clipboard, _detect_empty_trash, _detect_timer,
                         _detect_recording):
            action = detector(message)
            if action:
                self._send_json({"reply": "", "action": action})
                return

        # 1) "open X" -> native open. Reply is left empty: the app reports the
        # real outcome ("Opened X." or "I couldn't find X.") as the one bubble,
        # so we never pre-claim a success that might fail.
        raw = _detect_open_command(message)
        if raw:
            if raw.lower() in _VAGUE:
                self._send_json({"reply": need_target, "action": None})
                return
            self._send_json({"reply": "", "action": {"kind": "open", "target": _resolve_target(raw)}})
            return

        # 1b) "yes" / "do it" answering a prior offer to open something.
        if _is_affirmation(message) and _OFFER_RE.search(_last_assistant_text(history)):
            target = _carryover_open_target(_last_assistant_text(history))
            if target:
                self._send_json({"reply": "", "action": {"kind": "open", "target": target}})
            else:
                self._send_json({"reply": need_target, "action": None})
            return

        # 2) schedule / email / reminder request -> approval-gated proposal.
        proposer = getattr(self.server, "action_proposer", None)  # type: ignore[attr-defined]
        if proposer is not None and not _looks_like_question(message):
            try:
                proposals = proposer.propose(message)
            except Exception:
                proposals = []
            if proposals:
                p = proposals[0]
                self._send_json({
                    "reply": f"Sure — {p.summary} I've prepared it for you to review.",
                    "action": p.to_dict(),
                })
                return

        # 3) plain grounded reply.
        engine = getattr(self.server, "context_engine", None)  # type: ignore[attr-defined]
        if engine is None or not hasattr(engine, "chat"):
            self._send_error(501, "Chat not available")
            return
        reply = engine.chat(message, history)
        self._send_json({"reply": reply, "action": None})

    # ------------------------------------------------------------------
    # Endpoint handlers
    # ------------------------------------------------------------------

    def _handle_health(self) -> None:
        self._send_json({"status": "ok", "version": _VERSION})

    def _handle_procedures_list(self) -> None:
        kb: KnowledgeBase = self.server.knowledge_base  # type: ignore[attr-defined]
        procedures = kb.list_procedures()
        summaries = []
        for proc in procedures:
            summaries.append({
                "id": proc.get("id", proc.get("slug", "")),
                "title": proc.get("title", ""),
                "confidence": proc.get("confidence", proc.get("confidence_avg")),
                "last_observed": proc.get("staleness", {}).get("last_observed", proc.get("generated_at")),
                "trust_level": proc.get("constraints", {}).get("trust_level", "observe"),
                "freshness_score": _compute_freshness(proc),
                "lifecycle_state": proc.get("lifecycle_state", "observed"),
            })
        self._send_json({"procedures": summaries, "count": len(summaries)})

    def _handle_procedure_detail(self, slug: str) -> None:
        kb: KnowledgeBase = self.server.knowledge_base  # type: ignore[attr-defined]
        procedure = kb.get_procedure(slug)
        if procedure is None:
            self._send_error(404, f"Procedure not found: {slug}")
            return
        self._send_json(procedure)

    def _handle_profile(self) -> None:
        kb: KnowledgeBase = self.server.knowledge_base  # type: ignore[attr-defined]
        self._send_json(kb.get_profile())

    def _handle_decisions(self) -> None:
        kb: KnowledgeBase = self.server.knowledge_base  # type: ignore[attr-defined]
        self._send_json(kb.get_decisions())

    def _handle_triggers(self) -> None:
        kb: KnowledgeBase = self.server.knowledge_base  # type: ignore[attr-defined]
        self._send_json(kb.get_triggers())

    def _handle_constraints(self) -> None:
        kb: KnowledgeBase = self.server.knowledge_base  # type: ignore[attr-defined]
        self._send_json(kb.get_constraints())

    def _handle_context(self, name: str) -> None:
        kb: KnowledgeBase = self.server.knowledge_base  # type: ignore[attr-defined]
        self._send_json(kb.get_context(name))

    def _handle_daily(self, date: str) -> None:
        kb: KnowledgeBase = self.server.knowledge_base  # type: ignore[attr-defined]
        summary = kb.get_daily_summary(date)
        if summary is None:
            self._send_error(404, f"No daily summary for: {date}")
            return
        self._send_json(summary)

    def _handle_search(self) -> None:
        searcher = getattr(self.server, "activity_searcher", None)
        if searcher is None:
            self._send_error(
                501,
                "Search is not available — no ActivitySearcher configured",
            )
            return

        # Read and parse request body
        content_length = int(self.headers.get("Content-Length", 0))
        if content_length == 0:
            self._send_error(400, "Request body is required")
            return

        raw = self.rfile.read(content_length)
        try:
            body = json.loads(raw)
        except (json.JSONDecodeError, UnicodeDecodeError) as exc:
            self._send_error(400, f"Invalid JSON: {exc}")
            return

        query = body.get("query", "")
        if not query:
            self._send_error(400, "Missing 'query' field")
            return

        limit = body.get("limit", 20)
        date = body.get("date")
        app = body.get("app")

        results = searcher.search(query, limit=limit, date=date, app=app)

        # Convert SearchResult dataclass instances to dicts
        serialized = []
        for r in results:
            if hasattr(r, "__dataclass_fields__"):
                serialized.append(asdict(r))
            elif isinstance(r, dict):
                serialized.append(r)
            else:
                serialized.append(str(r))

        self._send_json({
            "query": query,
            "results": serialized,
            "count": len(serialized),
        })

    def _handle_semantic_search(self) -> None:
        """POST /search/semantic — vector similarity search across the KB."""
        vector_kb = getattr(self.server, "vector_kb", None)
        if vector_kb is None:
            self._send_error(
                501,
                "Semantic search not available — no vector KB configured",
            )
            return

        content_length = int(self.headers.get("Content-Length", 0))
        if content_length == 0:
            self._send_error(400, "Request body is required")
            return

        raw = self.rfile.read(content_length)
        try:
            body = json.loads(raw)
        except (json.JSONDecodeError, UnicodeDecodeError) as exc:
            self._send_error(400, f"Invalid JSON: {exc}")
            return

        query = body.get("query", "")
        if not query:
            self._send_error(400, "Missing 'query' field")
            return

        top_k = body.get("limit", 10)
        source_types = body.get("source_types")
        min_score = body.get("min_score", 0.3)

        results = vector_kb.search(
            query,
            top_k=top_k,
            source_types=source_types,
            min_score=min_score,
        )

        self._send_json({
            "query": query,
            "results": [
                {
                    "source_type": r.source_type,
                    "source_id": r.source_id,
                    "score": r.score,
                    "model": r.model,
                }
                for r in results
            ],
            "count": len(results),
        })

    def _handle_bundle(self, slug: str) -> None:
        """Return a complete agent handoff bundle for a procedure."""
        # Try BundleCompiler first, fall back to manual assembly
        bundle_compiler = getattr(self.server, "bundle_compiler", None)
        if bundle_compiler is not None:
            try:
                from dataclasses import asdict as _asdict
                bundle = bundle_compiler.compile(slug)
                if bundle is None:
                    self._send_error(404, f"Procedure not found: {slug}")
                    return

                # Load the full procedure for the response body
                kb: KnowledgeBase = self.server.knowledge_base  # type: ignore[attr-defined]
                procedure = kb.get_procedure(slug) or {}

                # Run preflight if verifier is available
                preflight = None
                verifier = getattr(self.server, "procedure_verifier", None)
                if verifier is not None:
                    try:
                        pf_result = verifier.preflight(slug)
                        preflight = {
                            "can_execute": pf_result.can_execute,
                            "can_draft": pf_result.can_draft,
                            "errors": [{"name": c.name, "detail": c.detail} for c in pf_result.errors],
                            "warnings": [{"name": c.name, "detail": c.detail} for c in pf_result.warnings],
                        }
                    except Exception:
                        pass

                # Execution stats
                execution_stats = None
                exec_monitor = getattr(self.server, "execution_monitor", None)
                if exec_monitor is not None:
                    try:
                        execution_stats = exec_monitor.get_success_rate(slug)
                    except Exception:
                        pass

                self._send_json({
                    "slug": bundle.slug,
                    "executable": bundle.readiness.can_execute,
                    "procedure": procedure,
                    "lifecycle_state": bundle.readiness.lifecycle_state,
                    "trust_level": bundle.readiness.trust_level,
                    "freshness_score": bundle.readiness.freshness,
                    "readiness": _asdict(bundle.readiness),
                    "compiled_outputs": [_asdict(co) for co in bundle.compiled_outputs],
                    "preflight": preflight,
                    "execution_stats": execution_stats,
                    "chain": procedure.get("chain", {}),
                    "recurrence": procedure.get("recurrence", {}),
                })
                return
            except Exception:
                logger.debug("BundleCompiler failed, falling back", exc_info=True)

        kb: KnowledgeBase = self.server.knowledge_base  # type: ignore[attr-defined]
        procedure = kb.get_procedure(slug)
        if procedure is None:
            self._send_error(404, f"Procedure not found: {slug}")
            return

        # Compute freshness score
        from clipir_worker.staleness_detector import procedure_freshness
        freshness = procedure_freshness(procedure)

        # Get trust level and constraints
        constraints = procedure.get("constraints", {})
        trust_level = constraints.get("trust_level", "observe")

        # Get global constraints
        global_constraints = kb.get_constraints()

        # Build staleness info
        staleness = procedure.get("staleness", {})

        # Run preflight check if verifier is available
        preflight = None
        verifier = getattr(self.server, "procedure_verifier", None)
        if verifier is not None:
            try:
                result = verifier.preflight(slug)
                preflight = {
                    "can_execute": result.can_execute,
                    "can_draft": result.can_draft,
                    "errors": [{"name": c.name, "detail": c.detail} for c in result.errors],
                    "warnings": [{"name": c.name, "detail": c.detail} for c in result.warnings],
                }
            except Exception:
                pass

        # Build export paths
        export_paths = {}
        # Check known export locations
        from pathlib import Path
        kb_path = kb.root / "procedures" / f"{slug}.json"
        if kb_path.is_file():
            export_paths["knowledge_base"] = str(kb_path)

        openclaw_path = Path.home() / ".openclaw" / "workspace" / "memory" / "apprentice" / "sops" / f"sop.{slug}.md"
        if openclaw_path.is_file():
            export_paths["openclaw"] = str(openclaw_path)

        skill_md_path = Path.home() / ".openclaw" / "workspace" / "memory" / "apprentice" / "skills" / f"SKILL.{slug}.md"
        if skill_md_path.is_file():
            export_paths["skill_md"] = str(skill_md_path)

        claude_skill_path = Path.home() / ".claude" / "skills" / slug / "SKILL.md"
        if claude_skill_path.is_file():
            export_paths["claude_skill"] = str(claude_skill_path)

        # Execution history
        exec_monitor = getattr(self.server, "execution_monitor", None)
        execution_stats = None
        if exec_monitor is not None:
            try:
                execution_stats = exec_monitor.get_success_rate(slug)
            except Exception:
                pass

        # Determine executability for the fallback path
        _executable = False
        if preflight is not None and preflight.get("can_execute"):
            _lifecycle = procedure.get("lifecycle_state", "observed")
            if _lifecycle == "agent_ready" and trust_level in ("execute_with_approval", "autonomous"):
                _executable = True

        bundle = {
            "slug": slug,
            "executable": _executable,
            "procedure": procedure,
            "trust_level": trust_level,
            "freshness_score": freshness,
            "staleness": {
                "status": staleness.get("status", "unknown"),
                "last_observed": staleness.get("last_observed"),
                "last_confirmed": staleness.get("last_confirmed"),
            },
            "constraints": {
                "procedure": constraints,
                "global": global_constraints,
            },
            "preflight": preflight,
            "export_paths": export_paths,
            "execution_stats": execution_stats,
            "chain": procedure.get("chain", {}),
            "recurrence": procedure.get("recurrence", {}),
        }

        self._send_json(bundle)

    def _handle_validate(self, slug: str) -> None:
        """Run runtime validation for a procedure."""
        runtime_validator = getattr(self.server, "runtime_validator", None)
        if runtime_validator is None:
            self._send_error(501, "Runtime validation not configured")
            return
        from dataclasses import asdict as _asdict
        checks = runtime_validator.validate_environment(slug)
        all_passed = all(c.passed for c in checks)
        self._send_json({
            "slug": slug,
            "all_passed": all_passed,
            "checks": [_asdict(c) for c in checks],
            "count": len(checks),
        })

    # ------------------------------------------------------------------
    # Curation GET handlers
    # ------------------------------------------------------------------

    def _handle_curation_queue(self) -> None:
        curator = getattr(self.server, "procedure_curator", None)
        if curator is None:
            self._send_error(501, "Curation not configured")
            return
        items = curator.build_curation_queue()
        self._send_json({"items": [asdict(i) for i in items], "count": len(items)})

    def _handle_curation_merges(self) -> None:
        curator = getattr(self.server, "procedure_curator", None)
        if curator is None:
            self._send_error(501, "Curation not configured")
            return
        candidates = curator.detect_merge_candidates()
        self._send_json({"merge_candidates": [asdict(c) for c in candidates], "count": len(candidates)})

    def _handle_curation_upgrades(self) -> None:
        curator = getattr(self.server, "procedure_curator", None)
        if curator is None:
            self._send_error(501, "Curation not configured")
            return
        candidates = curator.detect_upgrade_candidates()
        self._send_json({"upgrade_candidates": [asdict(c) for c in candidates], "count": len(candidates)})

    def _handle_curation_drift(self, slug: str) -> None:
        curator = getattr(self.server, "procedure_curator", None)
        if curator is None:
            self._send_error(501, "Curation not configured")
            return
        reports = curator.detect_drift(slug)
        self._send_json({"slug": slug, "drift_reports": [asdict(r) for r in reports], "count": len(reports)})

    def _handle_curation_families(self) -> None:
        curator = getattr(self.server, "procedure_curator", None)
        if curator is None:
            self._send_error(501, "Curation not configured")
            return
        families = curator.build_families()
        self._send_json({"families": [asdict(f) for f in families], "count": len(families)})

    def _handle_curation_summary(self) -> None:
        curator = getattr(self.server, "procedure_curator", None)
        if curator is None:
            self._send_error(501, "Curation not configured")
            return
        summary = curator.curate()
        self._send_json(asdict(summary))

    # ------------------------------------------------------------------
    # Curation POST handlers
    # ------------------------------------------------------------------

    def _handle_curation_merge_action(self) -> None:
        curator = getattr(self.server, "procedure_curator", None)
        if curator is None:
            self._send_error(501, "Curation not configured")
            return
        body = self._read_json_body()
        if body is None:
            return
        slug_a = body.get("slug_a", "")
        slug_b = body.get("slug_b", "")
        if not slug_a or not slug_b:
            self._send_error(400, "Missing slug_a or slug_b")
            return
        result = curator.execute_merge(slug_a, slug_b, actor="human")
        self._send_json(result)

    def _handle_curation_promote(self) -> None:
        curator = getattr(self.server, "procedure_curator", None)
        if curator is None:
            self._send_error(501, "Curation not configured")
            return
        body = self._read_json_body()
        if body is None:
            return
        slug = body.get("slug", "")
        to_state = body.get("to_state", "")
        reason = body.get("reason", "")
        if not slug or not to_state:
            self._send_error(400, "Missing slug or to_state")
            return
        result = curator.execute_promote(slug, to_state, actor="human", reason=reason)
        self._send_json(result)

    def _handle_curation_demote(self) -> None:
        curator = getattr(self.server, "procedure_curator", None)
        if curator is None:
            self._send_error(501, "Curation not configured")
            return
        body = self._read_json_body()
        if body is None:
            return
        slug = body.get("slug", "")
        to_state = body.get("to_state", "")
        reason = body.get("reason", "")
        if not slug or not to_state:
            self._send_error(400, "Missing slug or to_state")
            return
        result = curator.execute_demote(slug, to_state, actor="human", reason=reason)
        self._send_json(result)

    def _handle_curation_archive(self) -> None:
        curator = getattr(self.server, "procedure_curator", None)
        if curator is None:
            self._send_error(501, "Curation not configured")
            return
        body = self._read_json_body()
        if body is None:
            return
        slug = body.get("slug", "")
        reason = body.get("reason", "")
        if not slug:
            self._send_error(400, "Missing slug")
            return
        result = curator.execute_archive(slug, actor="human", reason=reason)
        self._send_json(result)

    def _handle_curation_dismiss_merge(self) -> None:
        curator = getattr(self.server, "procedure_curator", None)
        if curator is None:
            self._send_error(501, "Curation not configured")
            return
        body = self._read_json_body()
        if body is None:
            return
        slug_a = body.get("slug_a", "")
        slug_b = body.get("slug_b", "")
        if not slug_a or not slug_b:
            self._send_error(400, "Missing slug_a or slug_b")
            return
        curator.dismiss_merge(slug_a, slug_b)
        self._send_json({"success": True, "dismissed": [slug_a, slug_b]})

    def _handle_curation_dismiss_drift(self) -> None:
        curator = getattr(self.server, "procedure_curator", None)
        if curator is None:
            self._send_error(501, "Curation not configured")
            return
        body = self._read_json_body()
        if body is None:
            return
        slug = body.get("slug", "")
        drift_type = body.get("drift_type", "")
        if not slug or not drift_type:
            self._send_error(400, "Missing slug or drift_type")
            return
        curator.dismiss_drift(slug, drift_type)
        self._send_json({"success": True, "slug": slug, "drift_type": drift_type})

    def _handle_ready(self) -> None:
        """Return ONLY procedures that are ready for agent execution.

        Strict endpoint: every procedure in the response has passed all
        readiness gates (lifecycle=agent_ready, trust=execute+, freshness,
        preflight).  If it's in this response, an agent can execute it.

        For discovery of all procedures including drafts, use ``/available``.
        """
        kb: KnowledgeBase = self.server.knowledge_base  # type: ignore[attr-defined]
        from clipir_worker.staleness_detector import procedure_freshness
        from clipir_worker.bundle_compiler import BundleCompiler
        from clipir_worker.lifecycle_manager import ProcedureLifecycle

        verifier = getattr(self.server, "procedure_verifier", None)
        procedures = kb.list_procedures()
        ready = []

        for proc in procedures:
            slug = proc.get("id", proc.get("slug", ""))
            if not slug:
                continue

            # Use the canonical readiness computation
            lifecycle_str = proc.get("lifecycle_state", "observed")
            try:
                lifecycle = ProcedureLifecycle(lifecycle_str)
            except ValueError:
                continue

            constraints = proc.get("constraints", {})
            trust_level = constraints.get("trust_level", "observe")
            freshness = procedure_freshness(proc)

            # Run preflight if verifier available
            preflight = None
            if verifier is not None:
                try:
                    preflight = verifier.preflight(slug)
                except Exception:
                    pass

            readiness = BundleCompiler.compute_readiness(
                lifecycle_state=lifecycle,
                trust_level=trust_level,
                freshness=freshness,
                preflight=preflight,
            )

            # STRICT: only include if can_execute is True
            if not readiness.can_execute:
                continue

            ready.append({
                "id": slug,
                "title": proc.get("title", ""),
                "trust_level": trust_level,
                "executable": True,
                "freshness_score": freshness,
                "confidence": proc.get("confidence_avg", 0.0),
                "last_observed": proc.get("staleness", {}).get("last_observed"),
                "apps": proc.get("apps_involved", []),
                "chain": proc.get("chain", {}),
                "lifecycle_state": lifecycle_str,
            })

        self._send_json({
            "ready_procedures": ready,
            "count": len(ready),
        })

    def _handle_available(self) -> None:
        """Return ALL procedures with readiness info for discovery.

        Unlike ``/ready`` which only returns executable procedures,
        this endpoint returns every procedure with its full readiness
        assessment, including ``blocked_by`` reasons.  Use this for
        browsing, dashboards, and agent discovery of draft work.
        """
        kb: KnowledgeBase = self.server.knowledge_base  # type: ignore[attr-defined]
        from clipir_worker.staleness_detector import procedure_freshness
        from clipir_worker.bundle_compiler import BundleCompiler
        from clipir_worker.lifecycle_manager import ProcedureLifecycle

        procedures = kb.list_procedures()
        available = []

        for proc in procedures:
            slug = proc.get("id", proc.get("slug", ""))
            if not slug:
                continue

            lifecycle_str = proc.get("lifecycle_state", "observed")
            try:
                lifecycle = ProcedureLifecycle(lifecycle_str)
            except ValueError:
                lifecycle = ProcedureLifecycle.OBSERVED

            constraints = proc.get("constraints", {})
            trust_level = constraints.get("trust_level", "observe")
            freshness = procedure_freshness(proc)

            readiness = BundleCompiler.compute_readiness(
                lifecycle_state=lifecycle,
                trust_level=trust_level,
                freshness=freshness,
            )

            available.append({
                "id": slug,
                "title": proc.get("title", ""),
                "trust_level": trust_level,
                "can_execute": readiness.can_execute,
                "can_draft": readiness.can_draft,
                "freshness_score": freshness,
                "confidence": proc.get("confidence_avg", 0.0),
                "last_observed": proc.get("staleness", {}).get("last_observed"),
                "apps": proc.get("apps_involved", []),
                "lifecycle_state": lifecycle_str,
                "blocked_by": readiness.reasons if readiness.reasons else [],
            })

        self._send_json({
            "available_procedures": available,
            "count": len(available),
        })

    # ------------------------------------------------------------------
    # Telemetry / version handlers
    # ------------------------------------------------------------------

    def _handle_health_detailed(self) -> None:
        telemetry = getattr(self.server, "ops_telemetry", None)
        if telemetry is None:
            self._send_error(501, "Telemetry not configured")
            return
        self._send_json(telemetry.get_health_snapshot())

    def _handle_telemetry_trend(self) -> None:
        telemetry = getattr(self.server, "ops_telemetry", None)
        if telemetry is None:
            self._send_error(501, "Telemetry not configured")
            return
        self._send_json({"trend": telemetry.get_trend(7)})

    def _handle_version(self) -> None:
        from clipir_worker.procedure_schema import PROCEDURE_SCHEMA_VERSION
        self._send_json({
            "worker_version": "0.2.0",
            "schema_version": PROCEDURE_SCHEMA_VERSION,
        })

    # ------------------------------------------------------------------
    # Request helpers
    # ------------------------------------------------------------------

    def _read_json_body(self) -> dict | None:
        """Read and parse JSON request body. Returns None on error (sends 400)."""
        try:
            content_length = int(self.headers.get("Content-Length", 0))
            if content_length == 0:
                self._send_error(400, "Empty request body")
                return None
            body = self.rfile.read(content_length)
            return json.loads(body)
        except (json.JSONDecodeError, ValueError) as exc:
            self._send_error(400, f"Invalid JSON: {exc}")
            return None

    # ------------------------------------------------------------------
    # Response helpers
    # ------------------------------------------------------------------

    def _send_json(self, data: dict | list, status: int = 200) -> None:
        """Send a JSON response with proper headers."""
        body = json.dumps(data, default=str).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _send_error(self, status: int, message: str) -> None:
        """Send a JSON error response."""
        self._send_json({"error": message}, status=status)


class QueryAPIServer:
    """Wraps HTTPServer, runs in a daemon thread.

    Parameters
    ----------
    knowledge_base:
        The KnowledgeBase instance to serve read-only data from.
    port:
        TCP port to bind to (default 9477).
    activity_searcher:
        Optional ActivitySearcher for ``POST /search``.
    execution_monitor:
        Optional execution monitor for success-rate stats in bundles.
    procedure_verifier:
        Optional procedure verifier for preflight checks in bundles.
    bundle_compiler:
        Optional BundleCompiler for the ``/bundle`` endpoint.
    procedure_curator:
        Optional ProcedureCurator for ``/curation/*`` endpoints.
    runtime_validator:
        Optional RuntimeValidator for ``/validate/{slug}`` endpoint.
    ops_telemetry:
        Optional OpsTelemetry for ``/health/detailed`` and ``/telemetry/trend`` endpoints.
    """

    def __init__(
        self,
        knowledge_base: KnowledgeBase,
        port: int = 9477,
        activity_searcher: Any = None,
        execution_monitor: Any = None,
        procedure_verifier: Any = None,
        bundle_compiler: Any = None,
        procedure_curator: Any = None,
        runtime_validator: Any = None,
        ops_telemetry: Any = None,
        vector_kb: Any = None,
        context_engine: Any = None,
        action_proposer: Any = None,
        skillbook: Any = None,
    ) -> None:
        self._knowledge_base = knowledge_base
        self._port = port
        self._activity_searcher = activity_searcher
        self._execution_monitor = execution_monitor
        self._procedure_verifier = procedure_verifier
        self._bundle_compiler = bundle_compiler
        self._procedure_curator = procedure_curator
        self._runtime_validator = runtime_validator
        self._ops_telemetry = ops_telemetry
        self._vector_kb = vector_kb
        self._context_engine = context_engine
        self._action_proposer = action_proposer
        self._skillbook = skillbook
        self._httpd: http.server.HTTPServer | None = None
        self._thread: threading.Thread | None = None
        self._running = False

    def start(self) -> None:
        """Launch the HTTP server in a daemon thread."""
        if self._running:
            logger.warning("QueryAPIServer is already running")
            return

        self._httpd = http.server.HTTPServer(
            ("127.0.0.1", self._port),
            QueryAPIHandler,
        )
        # Attach knowledge base and searcher to the server instance
        # so the handler can access them via self.server
        self._httpd.knowledge_base = self._knowledge_base  # type: ignore[attr-defined]
        self._httpd.activity_searcher = self._activity_searcher  # type: ignore[attr-defined]
        self._httpd.execution_monitor = self._execution_monitor  # type: ignore[attr-defined]
        self._httpd.procedure_verifier = self._procedure_verifier  # type: ignore[attr-defined]
        self._httpd.bundle_compiler = self._bundle_compiler  # type: ignore[attr-defined]
        self._httpd.procedure_curator = self._procedure_curator  # type: ignore[attr-defined]
        self._httpd.runtime_validator = self._runtime_validator  # type: ignore[attr-defined]
        self._httpd.ops_telemetry = self._ops_telemetry  # type: ignore[attr-defined]
        self._httpd.vector_kb = self._vector_kb  # type: ignore[attr-defined]
        self._httpd.context_engine = self._context_engine  # type: ignore[attr-defined]
        self._httpd.action_proposer = self._action_proposer  # type: ignore[attr-defined]
        self._httpd.skillbook = self._skillbook  # type: ignore[attr-defined]

        self._thread = threading.Thread(
            target=self._httpd.serve_forever,
            name="query-api",
            daemon=True,
        )
        self._thread.start()
        self._running = True
        logger.info("QueryAPIServer started on 127.0.0.1:%d", self._port)

    def stop(self) -> None:
        """Shutdown the server and wait for the thread to finish."""
        if not self._running or self._httpd is None:
            return
        self._httpd.shutdown()
        if self._thread is not None:
            self._thread.join(timeout=5.0)
        self._httpd.server_close()
        self._running = False
        self._httpd = None
        self._thread = None
        logger.info("QueryAPIServer stopped")

    @property
    def is_running(self) -> bool:
        """Return True if the server is currently running."""
        return self._running

    @property
    def port(self) -> int:
        """Return the port the server is bound to."""
        return self._port
