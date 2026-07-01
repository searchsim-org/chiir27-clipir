"""ClipIR Context Core — recall.

Reconstructs the user's working context — *what was I doing, where did I stop,
who was I talking to, how do I pick it back up* — from observed on-screen
activity, synthesized by the local LLM (gemma4 via Ollama).

First slice of sub-project B. It composes two pieces that already work:
  - ``ActivitySearcher.session_recall`` for chronological retrieval, and
  - ``LLMReasoner.reason_json`` for local synthesis.

ACE (agentic-context-engine) was the planned learning backbone but is currently
incompatible with the installed pydantic-ai 2.0 (``RunUsage`` not callable). Its
self-improving "Skillbook" slots in behind this same interface once that's
resolved; the recall feature does not depend on it.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Any


@dataclass
class RecallResult:
    """Structured answer to "what was I doing?"."""

    summary: str
    last_activity: str
    who: list[str] = field(default_factory=list)
    resume_hint: str = ""
    apps_used: list[str] = field(default_factory=list)
    active_minutes: int = 0
    entry_count: int = 0
    date: str = ""
    generated_at: str = ""
    grounded: bool = False  # True when the LLM produced a grounded answer
    recent: list = field(default_factory=list)  # recent activity rows for the UI

    def to_dict(self) -> dict[str, Any]:
        return {
            "summary": self.summary,
            "last_activity": self.last_activity,
            "who": self.who,
            "resume_hint": self.resume_hint,
            "apps_used": self.apps_used,
            "active_minutes": self.active_minutes,
            "entry_count": self.entry_count,
            "date": self.date,
            "generated_at": self.generated_at,
            "grounded": self.grounded,
            "recent": self.recent,
        }


_SYSTEM = (
    "You are ClipIR, a context-recall assistant. Given a chronological log of "
    "what the user was doing on their Mac, reconstruct their working context so "
    "they can pick up exactly where they left off. Be concrete and concise. "
    "Never invent details that are not supported by the log."
)


class ContextEngine:
    """Synthesizes recall from observed activity using the local LLM."""

    def __init__(
        self,
        activity_searcher: Any = None,
        llm_reasoner: Any = None,
        *,
        db_path: Any = None,
    ) -> None:
        self._searcher = activity_searcher
        self._reasoner = llm_reasoner
        # When no searcher is injected, one is opened lazily from this path in
        # the calling thread (ActivitySearcher's SQLite connection is thread-bound).
        self._db_path = db_path

    @classmethod
    def from_db(
        cls,
        db_path: Any,
        *,
        model: str,
        ollama_host: str = "http://localhost:11434",
        vlm_queue: Any | None = None,
    ) -> "ContextEngine":
        """Build a self-contained engine from a database path and model name."""
        from clipir_worker.llm_reasoning import LLMReasoner, ReasoningConfig

        reasoner = LLMReasoner(
            config=ReasoningConfig(model=model, ollama_host=ollama_host),
            vlm_queue=vlm_queue,
        )
        # Defer ActivitySearcher creation to the first recall() call so its
        # thread-bound SQLite connection is opened in the consuming thread.
        return cls(None, reasoner, db_path=db_path)

    def _ensure_searcher(self) -> Any:
        """Return the activity searcher, opening one lazily in the current thread."""
        if self._searcher is None:
            if not self._db_path:
                raise RuntimeError("ContextEngine has no activity searcher and no db_path")
            from clipir_worker.activity_search import ActivitySearcher

            self._searcher = ActivitySearcher(self._db_path)
        return self._searcher

    def chat(self, message: str, history: list[dict[str, Any]] | None = None) -> str:
        """A free-text reply from ClipIR, grounded in the user's recent context.

        Used by the Home chat so the user can tell the watching assistant what to
        do. The local model answers; anything it cannot actually perform it
        describes and asks the user to confirm.
        """
        message = (message or "").strip()
        if not message:
            return "I've been keeping track of your work. What would you like to do?"

        # Build context from RAW recent activity (no extra LLM synthesis call) so
        # chat stays a single model call. The reply model grounds itself on these.
        ctx = ""
        try:
            timeline = self._ensure_searcher().session_recall()
            entries = list(getattr(timeline, "entries", []) or [])
            lines = []
            for e in entries[-25:]:
                app = str(getattr(e, "app", "") or "")
                what = str(getattr(e, "what_doing", "") or "")
                if app or what:
                    lines.append(f"- {app}: {what}".strip().rstrip(":").strip())
            if lines:
                ctx = "Recent activity (oldest to newest):\n" + "\n".join(lines[-15:])
                apps = list(getattr(timeline, "apps_used", []) or [])
                if apps:
                    ctx += f"\nApps used recently: {', '.join(str(a) for a in apps[:8])}"
        except Exception:
            ctx = ""

        convo = ""
        for m in (history or [])[-6:]:
            role = "User" if m.get("role") == "user" else "ClipIR"
            convo += f"{role}: {m.get('text', '')}\n"

        system = (
            "You are ClipIR, a friendly local assistant that has been quietly watching "
            "the user's work on their Mac. Be concise, warm, and practical. Use the recent "
            "context when it helps. You can open apps, files, and links, and prepare "
            "calendar events, reminders, and email drafts for the user to confirm. "
            "Do NOT claim you have done something you have not done: if a request is "
            "outside opening things or preparing a calendar event / reminder / email, say "
            "plainly that you can't do that yet rather than pretending. Reply in plain text."
        )
        prompt = f"{ctx}\n\n{convo}User: {message}\nClipIR:"
        try:
            result = self._reasoner.reason_text(prompt, system=system, caller="context_chat")
            text = (getattr(result, "text", None) or getattr(result, "value", None) or "")
            text = str(text).strip()
        except Exception:
            text = ""
        return text or (
            "I'm here and watching your work. Tell me what you'd like to do and I'll help "
            "or draft it for you to confirm."
        )

    def recall(
        self,
        *,
        date: str | None = None,
        app: str | None = None,
        start_time: str | None = None,
        end_time: str | None = None,
        max_entries: int = 120,
    ) -> RecallResult:
        """Reconstruct what the user was doing in the given window."""
        timeline = self._ensure_searcher().session_recall(
            date=date, app=app, start_time=start_time, end_time=end_time
        )
        entries = list(getattr(timeline, "entries", []) or [])
        now = datetime.now(timezone.utc).isoformat()
        tl_date = getattr(timeline, "date", "") or (date or "")
        apps_used = list(getattr(timeline, "apps_used", []) or [])
        active_minutes = int(getattr(timeline, "total_active_minutes", 0) or 0)

        if not entries:
            return RecallResult(
                summary="No recorded activity found for that period.",
                last_activity="",
                apps_used=apps_used,
                active_minutes=active_minutes,
                entry_count=0,
                date=tl_date,
                generated_at=now,
                grounded=False,
            )

        transcript = self._format_transcript(entries[-max_entries:])
        result = self._reasoner.reason_json(
            self._build_prompt(transcript), system=_SYSTEM, caller="context_recall"
        )
        data = (
            result.value
            if getattr(result, "success", False) and isinstance(result.value, dict)
            else {}
        )
        last = entries[-1]
        return RecallResult(
            summary=(str(data.get("summary", "")).strip() or self._fallback_summary(entries)),
            last_activity=(str(data.get("last_activity", "")).strip() or self._describe(last)),
            who=[str(w).strip() for w in (data.get("who") or []) if str(w).strip()],
            resume_hint=str(data.get("resume_hint", "")).strip(),
            apps_used=apps_used,
            active_minutes=active_minutes,
            entry_count=len(entries),
            date=tl_date,
            generated_at=now,
            grounded=bool(getattr(result, "success", False) and not getattr(result, "abstained", False)),
            recent=self._recent_rows(entries),
        )

    # -- helpers ---------------------------------------------------------
    @staticmethod
    def _recent_rows(entries: list[Any], limit: int = 8) -> list[dict[str, Any]]:
        """Recent activity rows (newest first) for the 'Recent' list.

        Times are converted from stored UTC to the user's local timezone so they
        match the clock on screen.
        """
        from datetime import datetime, timezone

        def _local_hm(ts: Any) -> str:
            try:
                if isinstance(ts, (int, float)):
                    dt = datetime.fromtimestamp(ts, tz=timezone.utc)
                elif isinstance(ts, str):
                    dt = datetime.fromisoformat(ts.replace("Z", "+00:00"))
                else:
                    dt = ts
                if getattr(dt, "tzinfo", None) is None:
                    dt = dt.replace(tzinfo=timezone.utc)
                return dt.astimezone().strftime("%H:%M")
            except Exception:
                return str(ts)[11:16]

        rows = []
        for e in reversed(entries[-limit:]):
            rows.append({
                "time": _local_hm(getattr(e, "timestamp", "")),
                "app": getattr(e, "app", ""),
                "what": getattr(e, "what_doing", ""),
            })
        return rows

    @staticmethod
    def _describe(entry: Any) -> str:
        ts = str(getattr(entry, "timestamp", ""))[11:16]
        what = getattr(entry, "what_doing", "")
        app = getattr(entry, "app", "")
        return f"{ts} — {what} ({app})".strip()

    def _format_transcript(self, entries: list[Any]) -> str:
        lines = []
        for e in entries:
            ts = str(getattr(e, "timestamp", ""))[11:16]
            lines.append(
                f"[{ts}] {getattr(e, 'app', '')} | "
                f"{getattr(e, 'location', '')} | {getattr(e, 'what_doing', '')}"
            )
        return "\n".join(lines)

    @staticmethod
    def _fallback_summary(entries: list[Any]) -> str:
        apps = ", ".join(dict.fromkeys(getattr(e, "app", "") for e in entries if getattr(e, "app", "")))
        return f"You worked across {apps}." if apps else "Activity recorded."

    @staticmethod
    def _build_prompt(transcript: str) -> str:
        return (
            "Here is a chronological log of the user's recent on-screen activity "
            "(time | app | location | what they were doing):\n\n"
            f"{transcript}\n\n"
            "Return a JSON object with exactly these keys:\n"
            '  "summary": 2-3 sentences on what they were working on,\n'
            '  "last_activity": the single most recent thing they were doing (where they stopped),\n'
            '  "who": array of people/contacts they appeared to communicate with (empty if none),\n'
            '  "resume_hint": one concrete next step to pick the task back up.\n'
            "Base everything ONLY on the log. Use an empty string/array for unknowns."
        )
