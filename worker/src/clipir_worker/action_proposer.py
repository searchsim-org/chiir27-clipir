"""ClipIR Action Layer (mocked) — proactive, approval-gated proposals.

Watches observed context for actionable intent (e.g. "let's schedule a
follow-up") and PROPOSES a concrete action — a calendar invite, an email draft,
a reminder — that the user approves before anything happens. Nothing is executed
silently.

Execution is **mocked** in this slice: ``execute()`` returns a simulated result
and performs no real calendar/email/automation calls. The real executor
(Google **Gemini 2.5/3.x Computer Use**, which drives a real UI, or provider
APIs) slots in behind ``execute()`` later — its built-in "require confirmation
for sensitive actions" maps directly onto the approval gate here.

Detection is deterministic (rule-based) so it is testable without a model; an
optional ``LLMReasoner`` can enrich proposals when available.
"""

from __future__ import annotations

import hashlib
import re
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Any


@dataclass
class ActionProposal:
    """A proposed action awaiting user approval. Never executed automatically."""

    kind: str  # "calendar_invite" | "draft_email" | "reminder"
    title: str
    summary: str
    payload: dict[str, Any] = field(default_factory=dict)
    confidence: float = 0.5
    source_excerpt: str = ""
    status: str = "proposed"  # proposed -> executed | dismissed
    id: str = ""

    def to_dict(self) -> dict[str, Any]:
        return {
            "id": self.id,
            "kind": self.kind,
            "title": self.title,
            "summary": self.summary,
            "payload": self.payload,
            "confidence": self.confidence,
            "source_excerpt": self.source_excerpt,
            "status": self.status,
        }


# (kind, compiled pattern) — first match per kind wins.
_PATTERNS: list[tuple[str, "re.Pattern[str]"]] = [
    ("calendar_invite", re.compile(
        r"\b(schedule|set ?up|book|arrange|put in|pencil in)\b[^.?!]*?"
        r"\b(meeting|call|sync|follow[- ]?up|catch[- ]?up|chat|1[:-]?1)\b", re.I)),
    ("calendar_invite", re.compile(
        r"\bfollow[- ]?up\b[^.?!]*?\b(meeting|call|next week|tomorrow|monday|"
        r"tuesday|wednesday|thursday|friday)\b", re.I)),
    ("draft_email", re.compile(
        r"\b(email|e-mail|write to|reply to|send (?:an? )?(?:email|note|message) to|"
        r"follow up with)\b", re.I)),
    ("reminder", re.compile(r"\bremind me\b|\bdon'?t forget\b|\bremember to\b", re.I)),
]

# crude "when" hints to surface in the proposal payload
_WHEN = re.compile(
    r"\b(today|tomorrow|tonight|next week|this week|monday|tuesday|wednesday|"
    r"thursday|friday|saturday|sunday|\d{1,2}\s?(?:am|pm)|\d{1,2}:\d{2})\b", re.I)
# capitalized names near the intent (very rough person extraction)
_NAME = re.compile(r"\b(?:with|to|for)\s+([A-Z][a-z]+(?:\s+[A-Z][a-z]+)?)\b")


class ActionProposer:
    """Turns observed context into approval-gated action proposals (mocked exec)."""

    def __init__(self, llm_reasoner: Any = None, skillbook: Any = None) -> None:
        self._reasoner = llm_reasoner
        self._skillbook = skillbook

    def propose(self, context_text: str, *, max_proposals: int = 5) -> list[ActionProposal]:
        text = (context_text or "").strip()
        if not text:
            return []
        seen: set[str] = set()
        proposals: list[ActionProposal] = []
        for kind, pattern in _PATTERNS:
            if kind in seen:
                continue
            match = pattern.search(text)
            if match:
                seen.add(kind)
                proposals.append(self._build(kind, text, match))
        # Apply what we've learned: drop kinds the user keeps rejecting, rank the
        # rest by how often they're accepted. Best-effort — never blocks proposing.
        if self._skillbook is not None:
            try:
                proposals = self._skillbook.apply_to_proposals(proposals)
            except Exception:
                pass
        return proposals[:max_proposals]

    def execute(self, proposal: ActionProposal, *, approved: bool = False) -> dict[str, Any]:
        """Mock-execute an approved proposal. Refuses without explicit approval."""
        if not approved:
            return {
                "executed": False,
                "reason": "requires explicit user approval",
                "status": proposal.status,
            }
        if proposal.status == "executed":
            return {"executed": False, "reason": "already executed", "status": proposal.status}
        proposal.status = "executed"
        return {
            "executed": True,
            "mock": True,
            "kind": proposal.kind,
            "detail": f"[mock] {proposal.kind} created: {proposal.title}",
            "executed_at": datetime.now(timezone.utc).isoformat(),
        }

    # -- helpers ---------------------------------------------------------
    def _build(self, kind: str, text: str, match: "re.Match[str]") -> ActionProposal:
        excerpt = self._excerpt(text, match)
        when = (_WHEN.search(excerpt) or _WHEN.search(text))
        when_str = when.group(0) if when else ""
        names = [n.strip() for n in _NAME.findall(excerpt)]
        pid = hashlib.sha1(f"{kind}|{excerpt}".encode()).hexdigest()[:10]

        if kind == "calendar_invite":
            title = "Follow-up meeting" if "follow" in excerpt.lower() else "Meeting"
            return ActionProposal(
                kind=kind, title=title,
                summary=f"Propose a calendar invite{(' for ' + when_str) if when_str else ''}"
                        f"{(' with ' + ', '.join(names)) if names else ''}.",
                payload={"type": "calendar_invite", "suggested_when": when_str,
                         "attendees": names, "duration_min": 30, "title": title},
                confidence=0.7, source_excerpt=excerpt, id=pid)
        if kind == "draft_email":
            return ActionProposal(
                kind=kind, title="Draft email",
                summary=f"Draft an email{(' to ' + ', '.join(names)) if names else ''} for your review.",
                payload={"type": "draft_email", "to": names, "subject": "", "body_hint": excerpt},
                confidence=0.6, source_excerpt=excerpt, id=pid)
        return ActionProposal(
            kind="reminder", title="Reminder",
            summary=f"Set a reminder{(' for ' + when_str) if when_str else ''}.",
            payload={"type": "reminder", "when": when_str, "what": excerpt},
            confidence=0.6, source_excerpt=excerpt, id=pid)

    @staticmethod
    def _excerpt(text: str, match: "re.Match[str]", radius: int = 60) -> str:
        start = max(0, match.start() - radius)
        end = min(len(text), match.end() + radius)
        return text[start:end].strip()
