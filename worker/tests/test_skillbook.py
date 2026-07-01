"""Tests for the native Skillbook learning loop (ACE pattern)."""

from __future__ import annotations

from dataclasses import dataclass

from clipir_worker.skillbook import Skillbook


@dataclass
class _Prop:
    kind: str


@dataclass
class _Result:
    success: bool
    value: object
    abstained: bool = False


class _FakeReasoner:
    """Returns a fixed strategy list, mimicking LLMReasoner.reason_json."""

    def __init__(self, strategies):
        self._strategies = strategies
        self.calls = 0

    def reason_json(self, prompt, system="", caller="", think=None):
        self.calls += 1
        return _Result(success=True, value={"strategies": self._strategies})


def test_apply_suppresses_consistently_dismissed_kind(tmp_path):
    sb = Skillbook(tmp_path / "sb.json")
    for _ in range(3):
        sb.record_trace("reminder", "Ping", "dismissed")
    sb.record_trace("calendar_invite", "Sync", "approved")

    props = [_Prop("reminder"), _Prop("calendar_invite")]
    kept = sb.apply_to_proposals(props)
    kinds = [p.kind for p in kept]
    assert "reminder" not in kinds          # rejected 3x, never approved -> dropped
    assert "calendar_invite" in kinds


def test_apply_keeps_kind_with_mixed_signal(tmp_path):
    sb = Skillbook(tmp_path / "sb.json")
    sb.record_trace("reminder", "a", "dismissed")
    sb.record_trace("reminder", "b", "approved")
    kept = sb.apply_to_proposals([_Prop("reminder")])
    assert [p.kind for p in kept] == ["reminder"]   # not one-sided -> kept


def test_apply_ranks_by_acceptance(tmp_path):
    sb = Skillbook(tmp_path / "sb.json")
    # email accepted often, calendar rarely
    for _ in range(3):
        sb.record_trace("draft_email", "e", "approved")
    sb.record_trace("calendar_invite", "c", "approved")
    sb.record_trace("calendar_invite", "c", "dismissed")
    kept = sb.apply_to_proposals([_Prop("calendar_invite"), _Prop("draft_email")])
    assert kept[0].kind == "draft_email"   # higher acceptance ranks first


def test_reflect_persists_strategies_and_dedupes(tmp_path):
    path = tmp_path / "sb.json"
    sb = Skillbook(path)
    for _ in range(4):
        sb.record_trace("reminder", "x", "dismissed")
    reasoner = _FakeReasoner([{"text": "Stop suggesting reminders", "kind": "reminder"}])

    assert sb.should_reflect() is True
    added = sb.reflect(reasoner)
    assert added == 1
    assert any("reminder" in s["text"].lower() for s in sb.skills())

    # Reload from disk -> persisted.
    sb2 = Skillbook(path)
    assert sb2.summary()["skill_count"] == 1

    # Same strategy again -> strengthened, not duplicated.
    sb2.record_trace("reminder", "y", "dismissed")
    sb2.reflect(_FakeReasoner([{"text": "Stop suggesting reminders", "kind": "reminder"}]))
    assert sb2.summary()["skill_count"] == 1
    assert sb2.skills()[0]["support"] >= 2


def test_reflect_noop_without_enough_traces(tmp_path):
    sb = Skillbook(tmp_path / "sb.json")
    sb.record_trace("reminder", "x", "dismissed")
    assert sb.should_reflect() is False
    assert sb.reflect(_FakeReasoner([])) == 0
