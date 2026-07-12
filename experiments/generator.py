#!/usr/bin/env python3
"""Synthetic activity-trace generator for ClipIR studies.

Instantiates personas and tasks and emits activity traces with gold labels for
three things a study needs:

  - the RESUME POINT       : where the user should pick up after an interruption
                             (index of the last on-task snippet before the break)
  - the WARRANTED ACTION   : for each snippet, the action a good assistant should
                             propose (calendar_invite / draft_email / reminder),
                             or None
  - the APPROPRIATE MOMENTS: the indices where an action is warranted (the "when")

The traces carry no real user data, so they are fully releasable. The generator
is deterministic given a seed, so a study reproduces the same labeled set. The
action-type labels are the same shape the detector scorers consume
(`benchmark.py`), so the same scorers run over real logs or these synthetic
traces.

Usage:
  python3 experiments/generator.py --emit 40 --out traces.json
  python3 experiments/generator.py --selfcheck
"""
from __future__ import annotations

import argparse
import json
import random
from dataclasses import dataclass, asdict
from pathlib import Path

SEED = 20260712

# ---- personas and their tasks -------------------------------------------------


@dataclass(frozen=True)
class Persona:
    name: str
    role: str
    apps: tuple  # applications this persona works in


@dataclass(frozen=True)
class Task:
    goal: str
    # each step is (app, text-template, warranted_action-or-None)
    steps: tuple


PEOPLE = ["Sam", "Dana", "Priya", "Alex", "Chen", "the vendor", "the design team"]
TOPICS = ["the Q3 budget", "the launch plan", "the API migration",
          "the onboarding flow", "the security review", "the pricing page"]
TIMES = ["tomorrow", "next week", "on Friday", "Monday at 3pm", "this afternoon"]
CHORES = ["renew the SSL certificate", "submit the expense report",
          "rotate the API keys", "update the changelog", "back up the database"]

PERSONAS = (
    Persona("Maya", "product designer", ("Figma", "Numbers", "Mail", "Slack")),
    Persona("Ravi", "backend engineer", ("VS Code", "Terminal", "Chrome", "Mail")),
    Persona("Lena", "product manager", ("Notion", "Calendar", "Mail", "Slack")),
)

# Task templates. A step's third element is the gold warranted action.
TASKS = (
    Task("prepare the {topic} review", (
        ("Numbers", "reviewing {topic} in a spreadsheet", None),
        ("Numbers", "comparing two options for {topic}", None),
        ("Slack", "we should sync with {who} {time} about {topic}", "calendar_invite"),
        ("Mail", "draft a message to {who} about {topic}", "draft_email"),
    )),
    Task("close out {topic}", (
        ("VS Code", "refactoring the importer for {topic}", None),
        ("Terminal", "the build for {topic} finished", None),
        ("Notion", "remember to {chore}", "reminder"),
        ("Chrome", "reading the documentation for {topic}", None),
    )),
    Task("plan {topic}", (
        ("Notion", "outlining next steps for {topic}", None),
        ("Calendar", "book a review with {who} {time}", "calendar_invite"),
        ("Mail", "follow up with {who} on {topic} over email", "draft_email"),
        ("Slack", "skimming updates about {topic}", None),
    )),
)

# Interruptions: off-task snippets that create a resume point before them.
INTERRUPTIONS = (
    ("Chrome", "scrolling through the news feed"),
    ("Slack", "chatting about weekend plans"),
    ("Chrome", "watching a tutorial video"),
)


def _fill(rng, text):
    return (text.replace("{who}", rng.choice(PEOPLE))
                .replace("{topic}", rng.choice(TOPICS))
                .replace("{time}", rng.choice(TIMES))
                .replace("{chore}", rng.choice(CHORES)))


def generate_trace(rng, idx):
    """One persona working a task, interrupted once. Returns a labeled trace."""
    persona = rng.choice(PERSONAS)
    task = rng.choice(TASKS)
    topic = rng.choice(TOPICS)

    snippets = []
    appropriate_moments = []
    minute = 0
    # emit the on-task steps
    for app, tmpl, warranted in task.steps:
        text = _fill(rng, tmpl.replace("{topic}", topic))
        snippets.append({"i": len(snippets), "t_min": minute, "app": app,
                         "text": text, "warranted_action": warranted})
        if warranted is not None:
            appropriate_moments.append(len(snippets) - 1)
        minute += rng.randint(2, 9)

    # the resume point is the last on-task snippet, then an interruption follows
    resume_point = len(snippets) - 1
    iapp, itext = rng.choice(INTERRUPTIONS)
    snippets.append({"i": len(snippets), "t_min": minute, "app": iapp,
                     "text": itext, "warranted_action": None})

    return {
        "trace_id": idx,
        "persona": {"name": persona.name, "role": persona.role},
        "task": task.goal.replace("{topic}", topic),
        "snippets": snippets,
        # --- gold labels ---
        "resume_point": resume_point,
        "warranted_actions": {s["i"]: s["warranted_action"]
                              for s in snippets if s["warranted_action"]},
        "appropriate_moments": appropriate_moments,
    }


def generate_traces(n=40, seed=SEED):
    rng = random.Random(seed)
    return [generate_trace(rng, i) for i in range(n)]


def action_snippets(traces):
    """Flatten to (text, gold_action_or_None) pairs, the shape the detector
    scorers in benchmark.py consume. Lets the same scorers run over these
    synthetic traces or over real logs."""
    pairs = []
    for tr in traces:
        for s in tr["snippets"]:
            pairs.append((s["text"], s["warranted_action"]))
    return pairs


def selfcheck(traces):
    """Assert every trace carries all three gold-label types, consistently."""
    for tr in traces:
        n = len(tr["snippets"])
        assert 0 <= tr["resume_point"] < n, "resume_point out of range"
        # appropriate_moments must match the warranted-action indices
        gold_moments = [s["i"] for s in tr["snippets"] if s["warranted_action"]]
        assert tr["appropriate_moments"] == gold_moments, "moments/actions disagree"
        for i in tr["appropriate_moments"]:
            assert tr["snippets"][i]["warranted_action"] in (
                "calendar_invite", "draft_email", "reminder"), "bad action label"
    return True


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--emit", type=int, metavar="N", help="write N labeled traces")
    ap.add_argument("--out", default="traces.json", help="output path for --emit")
    ap.add_argument("--seed", type=int, default=SEED)
    ap.add_argument("--selfcheck", action="store_true",
                    help="generate and validate the gold labels")
    args = ap.parse_args()

    if args.selfcheck:
        traces = generate_traces(40, args.seed)
        selfcheck(traces)
        pairs = action_snippets(traces)
        pos = sum(1 for _, a in pairs if a)
        print(f"OK: {len(traces)} traces, {len(pairs)} snippets "
              f"({pos} with a warranted action). "
              "Every trace has resume_point + warranted_actions + appropriate_moments.")
        return

    n = args.emit or 40
    traces = generate_traces(n, args.seed)
    selfcheck(traces)
    Path(args.out).write_text(json.dumps(traces, indent=2))
    print(f"wrote {n} labeled traces to {args.out}")


if __name__ == "__main__":
    main()
