"""Tests for the ClipIR Context Core recall engine (sub-project B, slice 1)."""

from types import SimpleNamespace

from clipir_worker.context_engine import ContextEngine, RecallResult


def _entry(ts, app, location, what):
    return SimpleNamespace(timestamp=ts, app=app, location=location, what_doing=what, event_id="e")


class _FakeSearcher:
    def __init__(self, timeline):
        self._tl = timeline
        self.calls = []

    def session_recall(self, **kwargs):
        self.calls.append(kwargs)
        return self._tl


class _FakeReasoner:
    """Mimics LLMReasoner.reason_json -> ReasoningResult."""

    def __init__(self, value, success=True, abstained=False):
        self._r = SimpleNamespace(value=value, success=success, abstained=abstained)
        self.prompts = []

    def reason_json(self, prompt, system="", caller="", think=None):
        self.prompts.append((prompt, system))
        return self._r


def _timeline(entries, apps=None, minutes=0, date="2026-06-26"):
    return SimpleNamespace(
        entries=entries,
        apps_used=apps if apps is not None else [],
        total_active_minutes=minutes,
        date=date,
    )


def test_recall_synthesizes_structured_context():
    entries = [
        _entry("2026-06-26T09:00:00Z", "Slack", "#team", "replying to Sarah about the launch"),
        _entry("2026-06-26T09:05:00Z", "VS Code", "context_engine.py", "writing the recall module"),
    ]
    searcher = _FakeSearcher(_timeline(entries, apps=["Slack", "VS Code"], minutes=12))
    reasoner = _FakeReasoner({
        "summary": "Coordinating the launch in Slack, then coding the recall module.",
        "last_activity": "writing the recall module in VS Code",
        "who": ["Sarah"],
        "resume_hint": "Finish context_engine.py and reply to Sarah.",
    })
    engine = ContextEngine(searcher, reasoner)

    res = engine.recall(date="2026-06-26")

    assert isinstance(res, RecallResult)
    assert res.grounded is True
    assert res.entry_count == 2
    assert "launch" in res.summary
    assert res.last_activity == "writing the recall module in VS Code"
    assert res.who == ["Sarah"]
    assert res.resume_hint.startswith("Finish")
    assert res.apps_used == ["Slack", "VS Code"]
    assert res.active_minutes == 12
    # the searcher got the window filter; the transcript reached the LLM
    assert searcher.calls[0]["date"] == "2026-06-26"
    assert "replying to Sarah" in reasoner.prompts[0][0]


def test_recall_empty_period_is_not_grounded():
    searcher = _FakeSearcher(_timeline([], apps=[], minutes=0))
    reasoner = _FakeReasoner({})  # should never be consulted
    engine = ContextEngine(searcher, reasoner)

    res = engine.recall(date="2026-06-26")

    assert res.grounded is False
    assert res.entry_count == 0
    assert "No recorded activity" in res.summary
    assert reasoner.prompts == []  # no LLM call when there's nothing to recall


def test_recall_falls_back_when_llm_fails():
    entries = [_entry("2026-06-26T10:00:00Z", "Safari", "docs", "reading API docs")]
    searcher = _FakeSearcher(_timeline(entries, apps=["Safari"], minutes=3))
    reasoner = _FakeReasoner(None, success=False)  # model failed / no JSON
    engine = ContextEngine(searcher, reasoner)

    res = engine.recall(date="2026-06-26")

    assert res.grounded is False
    assert res.entry_count == 1
    assert "Safari" in res.summary           # deterministic fallback summary
    assert res.last_activity.endswith("(Safari)")  # derived from the last entry
