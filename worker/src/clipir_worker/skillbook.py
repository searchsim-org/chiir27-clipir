"""Skillbook — ClipIR's persistent learning loop for the Action Layer.

This is the ACE (Agentic Context Engine) *pattern* — Agent / Reflector /
SkillManager — implemented natively on the worker's existing local-LLM reasoner.
It deliberately does NOT depend on the ``ace-framework`` package: that package
pins ``pydantic-ai`` versions that conflict with the worker's Ollama client, and
re-pinning would risk the working capture/annotation pipeline. The behaviour is
the same — learn from outcomes, curate a durable skillbook, feed it back — with
no new runtime dependency.

How it learns:

* **Trace** every decision the user makes on a suggested action (approved,
  dismissed, executed, failed). Cheap, deterministic, append-only.
* **Reflect** periodically: the local LLM reads recent traces and distils them
  into short, durable *strategies* (e.g. "User dismisses reminder suggestions —
  stop offering them"). Strategies are de-duplicated and weighted by support.
* **Apply** (the Agent step): when proposing actions, drop kinds the user keeps
  dismissing and rank the rest by how often they're accepted.

Everything is best-effort and self-contained: all I/O is guarded, so a broken or
missing skillbook never affects proposing or the rest of the worker.
"""

from __future__ import annotations

import json
import time
from pathlib import Path
from typing import Any

_MAX_TRACES = 400          # rolling window kept on disk
_MAX_SKILLS = 60
_REFLECT_TRACE_FLOOR = 3   # need at least this many new traces to reflect
# A kind is suppressed once the user has clearly rejected it.
_SUPPRESS_DISMISS_MIN = 3


class Skillbook:
    """Durable store of learned action strategies + the decision traces behind
    them. Backed by a single JSON file under the knowledge dir."""

    def __init__(self, path: Path) -> None:
        self.path = Path(path)
        self._data: dict[str, Any] = {"skills": [], "traces": [], "reflected_at": 0}
        self._reflected_trace_count = 0
        self._load()

    # -- persistence -----------------------------------------------------
    def _load(self) -> None:
        try:
            raw = self.path.read_text(encoding="utf-8")
            data = json.loads(raw)
            if isinstance(data, dict):
                self._data = {
                    "skills": list(data.get("skills", [])),
                    "traces": list(data.get("traces", [])),
                    "reflected_at": data.get("reflected_at", 0),
                }
                self._reflected_trace_count = int(data.get("reflected_trace_count", 0))
        except Exception:
            pass

    def _save(self) -> None:
        try:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            payload = dict(self._data)
            payload["reflected_trace_count"] = self._reflected_trace_count
            tmp = self.path.with_suffix(".tmp")
            tmp.write_text(json.dumps(payload, indent=2), encoding="utf-8")
            tmp.replace(self.path)
        except Exception:
            pass

    # -- traces (the evidence) ------------------------------------------
    def record_trace(self, kind: str, title: str, decision: str, detail: str = "") -> None:
        """Record a user decision. ``decision`` ∈ {approved, executed, dismissed, failed}."""
        if not kind:
            return
        trace = {
            "ts": int(time.time()),
            "kind": kind,
            "title": (title or "")[:120],
            "decision": decision,
            "detail": (detail or "")[:160],
        }
        traces = self._data.setdefault("traces", [])
        traces.append(trace)
        if len(traces) > _MAX_TRACES:
            del traces[: len(traces) - _MAX_TRACES]
        self._save()

    def _stats_by_kind(self) -> dict[str, dict[str, int]]:
        stats: dict[str, dict[str, int]] = {}
        for t in self._data.get("traces", []):
            k = t.get("kind", "")
            s = stats.setdefault(k, {"approved": 0, "dismissed": 0})
            if t.get("decision") in ("approved", "executed"):
                s["approved"] += 1
            elif t.get("decision") == "dismissed":
                s["dismissed"] += 1
        return stats

    # -- apply (the Agent step) -----------------------------------------
    def apply_to_proposals(self, proposals: list) -> list:
        """Drop kinds the user consistently rejects; rank the rest by how often
        they're accepted. ``proposals`` are ActionProposal-like objects with a
        ``.kind`` attribute. Pure/deterministic — no model call."""
        stats = self._stats_by_kind()

        def keep(p: Any) -> bool:
            s = stats.get(getattr(p, "kind", ""), None)
            if not s:
                return True
            # Suppress only with clear, one-sided rejection.
            return not (s["dismissed"] >= _SUPPRESS_DISMISS_MIN and s["approved"] == 0)

        def score(p: Any) -> float:
            s = stats.get(getattr(p, "kind", ""), None)
            if not s:
                return 0.0
            total = s["approved"] + s["dismissed"]
            return (s["approved"] / total) if total else 0.0

        kept = [p for p in proposals if keep(p)]
        kept.sort(key=score, reverse=True)
        return kept

    # -- reflect (the Reflector + SkillManager) -------------------------
    def should_reflect(self) -> bool:
        new_traces = len(self._data.get("traces", [])) - self._reflected_trace_count
        return new_traces >= _REFLECT_TRACE_FLOOR

    def reflect(self, reasoner: Any) -> int:
        """Distil recent traces into durable strategies via the local LLM.
        Returns the number of skills added or strengthened. Safe to call often;
        it self-throttles on trace volume."""
        traces = self._data.get("traces", [])
        if not reasoner or len(traces) < _REFLECT_TRACE_FLOOR:
            return 0

        recent = traces[-60:]
        lines = [
            f"- {t.get('decision', '?')}: {t.get('kind', '?')} \"{t.get('title', '')}\""
            for t in recent
        ]
        prompt = (
            "These are the user's recent decisions on actions ClipIR suggested "
            "(calendar invites, email drafts, reminders):\n\n"
            + "\n".join(lines)
            + "\n\nExtract a few DURABLE preferences that should guide future "
            "suggestions. Only include patterns with clear, repeated evidence. "
            "Each strategy: one short imperative sentence, plus the action kind it "
            "applies to (calendar_invite, draft_email, reminder, or 'any').\n"
            'Respond as JSON: {"strategies": [{"text": "...", "kind": "..."}]}. '
            "If there isn't clear evidence yet, return an empty list."
        )
        system = ("You curate a concise skillbook of user preferences. Be "
                  "conservative: no speculation, only well-supported patterns.")
        try:
            result = reasoner.reason_json(prompt, system=system, caller="skillbook.reflect")
        except Exception:
            return 0
        if not getattr(result, "success", False) or not isinstance(result.value, dict):
            self._reflected_trace_count = len(traces)
            self._save()
            return 0

        changed = 0
        for item in result.value.get("strategies", []) or []:
            if not isinstance(item, dict):
                continue
            text = str(item.get("text", "")).strip()
            kind = str(item.get("kind", "any")).strip() or "any"
            if text:
                changed += self._upsert_skill(text, kind)

        self._reflected_trace_count = len(traces)
        self._data["reflected_at"] = int(time.time())
        self._save()
        return changed

    def _upsert_skill(self, text: str, kind: str) -> int:
        norm = " ".join(text.lower().split())
        skills = self._data.setdefault("skills", [])
        for s in skills:
            if " ".join(str(s.get("text", "")).lower().split()) == norm:
                s["support"] = int(s.get("support", 1)) + 1
                s["weight"] = min(1.0, float(s.get("weight", 0.5)) + 0.15)
                s["updated"] = int(time.time())
                return 1
        skills.append({
            "id": f"sk{int(time.time()*1000) % 10_000_000}",
            "text": text, "kind": kind, "support": 1, "weight": 0.5,
            "created": int(time.time()), "updated": int(time.time()),
        })
        # Keep the strongest skills if we overflow.
        if len(skills) > _MAX_SKILLS:
            skills.sort(key=lambda s: (s.get("weight", 0), s.get("support", 0)), reverse=True)
            del skills[_MAX_SKILLS:]
        return 1

    # -- read access -----------------------------------------------------
    def skills(self) -> list[dict[str, Any]]:
        return sorted(self._data.get("skills", []),
                      key=lambda s: (s.get("weight", 0), s.get("support", 0)), reverse=True)

    def summary(self) -> dict[str, Any]:
        return {
            "skill_count": len(self._data.get("skills", [])),
            "trace_count": len(self._data.get("traces", [])),
            "skills": self.skills()[:12],
            "by_kind": self._stats_by_kind(),
            "reflected_at": self._data.get("reflected_at", 0),
        }
