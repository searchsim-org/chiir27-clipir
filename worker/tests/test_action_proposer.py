"""Tests for the ClipIR Action Layer (mocked) proposer."""

from clipir_worker.action_proposer import ActionProposal, ActionProposer


def test_detects_scheduling_intent_as_calendar_invite():
    p = ActionProposer()
    proposals = p.propose(
        "Great chatting — let's schedule a follow-up meeting with Sarah next week."
    )
    kinds = [pr.kind for pr in proposals]
    assert "calendar_invite" in kinds
    invite = next(pr for pr in proposals if pr.kind == "calendar_invite")
    assert invite.status == "proposed"
    assert invite.payload["suggested_when"].lower() == "next week"
    assert "Sarah" in invite.payload["attendees"]
    assert invite.id  # stable id assigned


def test_detects_email_intent():
    p = ActionProposer()
    proposals = p.propose("I should send an email to Marco about the invoice.")
    assert any(pr.kind == "draft_email" for pr in proposals)


def test_no_actionable_intent_returns_nothing():
    p = ActionProposer()
    assert p.propose("Just reading some documentation, nothing to do.") == []
    assert p.propose("") == []


def test_execution_is_approval_gated_and_mocked():
    p = ActionProposer()
    proposal = p.propose("schedule a follow-up call tomorrow")[0]

    # Without approval: refused, status unchanged.
    blocked = p.execute(proposal)
    assert blocked["executed"] is False
    assert "approval" in blocked["reason"]
    assert proposal.status == "proposed"

    # With approval: mocked execution, status advances.
    done = p.execute(proposal, approved=True)
    assert done["executed"] is True
    assert done["mock"] is True
    assert proposal.status == "executed"

    # Re-executing is refused.
    again = p.execute(proposal, approved=True)
    assert again["executed"] is False


def test_proposal_serializes():
    p = ActionProposer()
    proposal = p.propose("remind me to file the report on Friday")[0]
    d = proposal.to_dict()
    assert d["kind"] == "reminder"
    assert set(d) >= {"id", "kind", "title", "summary", "payload", "status"}
