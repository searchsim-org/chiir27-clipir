#!/usr/bin/env python3
"""Synthetic action-detection benchmark for the SIGIR-AP paper.

Generates a labeled set of activity snippets with gold action types, then scores
three systems on a held-out test split:

  - keyword:   naive fixed keyword lists per action type
  - embed-knn: nearest-centroid over seed examples using nomic-embed-text
               (real, on-device, via Ollama), threshold tuned on a dev split
  - clipir:    the live rule-based proposer (POST /actions/propose)

Reports trigger precision/recall/F1 and kind accuracy. Everything is real:
snippets are synthetic (releasable), the embeddings and the proposer are the
actual on-device components. Deterministic given the seed.

Run:
  PYTHONPATH=worker/src python3 experiments/benchmark.py
"""
from __future__ import annotations

import json
import random
import urllib.request
from pathlib import Path

SEED = 20260628
OLLAMA = "http://localhost:11434"
PROPOSE = "http://127.0.0.1:9477/actions/propose"
EMBED_MODEL = "nomic-embed-text"
OUT = Path(__file__).resolve().parent / "benchmark_results.json"

PEOPLE = ["Sam", "Dana", "Priya", "the design team", "the vendor", "finance",
          "Alex", "marketing", "the investors", "Chen", "the recruiter", "ops"]
TIMES = ["next week", "tomorrow", "on Friday", "Monday at 3pm", "this afternoon",
         "next Tuesday", "tonight", "by end of day", "first thing Monday"]
TOPICS = ["the Q3 budget", "the launch plan", "the API migration", "the contractor invoice",
          "the onboarding flow", "the security review", "the data model", "the press release",
          "the pricing page", "the incident report"]
TASKS = ["renew the SSL certificate", "back up the database", "submit the expense report",
         "rotate the API keys", "reply to the auditor", "update the changelog",
         "file the trademark", "cancel the trial subscription"]

CAL = [
    "let's schedule a {m} with {p} {t}",
    "can we set up a {m} with {p} {t}",
    "we should sync with {p} {t} about {top}",
    "put a review with {p} on the calendar {t}",
    "book a {m} with {p} {t}",
]
EMAIL = [
    "email {p} about {top}",
    "I need to reply to {p} about {top}",
    "draft a message to {p} regarding {top}",
    "send a note to {p} about {top}",
    "follow up with {p} on {top} over email",
]
REMIND = [
    "remind me to {task} {t}",
    "don't forget to {task} {t}",
    "remember to {task}",
    "I should {task} {t}, don't let me forget",
]
NEG = [
    "reviewing {top} in a spreadsheet",
    "debugging a null pointer in the parser",
    "reading the documentation for {top}",
    "scrolling through the news feed",
    "the build finished successfully",
    "refactoring the importer module",
    "watching a tutorial about {top}",
    "comparing two designs for {top}",
    "writing unit tests for the parser",
    "looking at the dashboard metrics",
    "merging the latest changes",
    "skimming an article about {top}",
]
MEET = ["meeting", "call", "sync", "follow-up", "catch-up"]


def fill(rng, tpl):
    return (tpl.replace("{p}", rng.choice(PEOPLE))
               .replace("{t}", rng.choice(TIMES))
               .replace("{top}", rng.choice(TOPICS))
               .replace("{task}", rng.choice(TASKS))
               .replace("{m}", rng.choice(MEET)))


def generate(rng, per_pos=55, neg=180):
    data = []
    for tpls, kind in ((CAL, "calendar_invite"), (EMAIL, "draft_email"), (REMIND, "reminder")):
        for _ in range(per_pos):
            data.append((fill(rng, rng.choice(tpls)), kind))
    for _ in range(neg):
        data.append((fill(rng, rng.choice(NEG)), None))
    rng.shuffle(data)
    return data


# ---- systems -------------------------------------------------------------
KW = {
    "calendar_invite": ["meeting", "schedule", "sync", " call", "follow-up", "catch-up", "calendar"],
    "draft_email": ["email", "write to", "send a note", "reply to", "draft a message", "message to"],
    "reminder": ["remind", "don't forget", "remember to"],
}


def sys_keyword(text):
    low = text.lower()
    for kind, kws in KW.items():
        if any(k in low for k in kws):
            return kind
    return None


def _embed(text):
    req = urllib.request.Request(
        OLLAMA + "/api/embeddings",
        data=json.dumps({"model": EMBED_MODEL, "prompt": text}).encode(),
        headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.loads(r.read())["embedding"]


def _cos(a, b):
    import math
    dot = sum(x * y for x, y in zip(a, b))
    na = math.sqrt(sum(x * x for x in a)); nb = math.sqrt(sum(y * y for y in b))
    return dot / (na * nb) if na and nb else 0.0


SEEDS = {
    "calendar_invite": ["set up a meeting with the team tomorrow",
                        "schedule a call with the client next week",
                        "book a sync about the roadmap"],
    "draft_email": ["email the supplier about the order",
                    "reply to the customer about the refund",
                    "send a note to HR about the policy"],
    "reminder": ["remind me to pay the invoice tonight",
                "don't forget to renew the license",
                "remember to push the release"],
}


def build_centroids():
    cent = {}
    for kind, examples in SEEDS.items():
        vecs = [_embed(e) for e in examples]
        dim = len(vecs[0])
        cent[kind] = [sum(v[i] for v in vecs) / len(vecs) for i in range(dim)]
    return cent


def sys_embed(text, centroids, threshold):
    v = _embed(text)
    best, bestsim = None, -1.0
    for kind, c in centroids.items():
        s = _cos(v, c)
        if s > bestsim:
            best, bestsim = kind, s
    return best if bestsim >= threshold else None


def sys_clipir(text):
    req = urllib.request.Request(
        PROPOSE, data=json.dumps({"context": text}).encode(),
        headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=30) as r:
        kinds = [p["kind"] for p in json.loads(r.read()).get("proposals", [])]
    return kinds[0] if kinds else None


# ---- scoring -------------------------------------------------------------
def score(pairs):
    """pairs: list of (gold_or_None, pred_or_None)."""
    tp = fp = fn = 0
    kind_ok = kind_tot = 0
    for gold, pred in pairs:
        should = gold is not None
        fired = pred is not None
        if should and fired:
            tp += 1
        elif should and not fired:
            fn += 1
        elif (not should) and fired:
            fp += 1
        if should:
            kind_tot += 1
            if pred == gold:
                kind_ok += 1
    p = tp / (tp + fp) if (tp + fp) else 0.0
    r = tp / (tp + fn) if (tp + fn) else 0.0
    f1 = 2 * p * r / (p + r) if (p + r) else 0.0
    return {"precision": round(p, 3), "recall": round(r, 3), "f1": round(f1, 3),
            "kind_acc": round(kind_ok / kind_tot, 3) if kind_tot else 0.0,
            "tp": tp, "fp": fp, "fn": fn}


def main():
    rng = random.Random(SEED)
    data = generate(rng)
    # stratified-ish split: 30% dev (for the embedding threshold), 70% test
    rng.shuffle(data)
    cut = int(0.3 * len(data))
    dev, test = data[:cut], data[cut:]
    print(f"generated {len(data)} snippets (dev={len(dev)}, test={len(test)})")

    # embedding centroids + threshold tuned on dev
    print("building embedding centroids (nomic-embed-text)...")
    cent = build_centroids()
    print("embedding dev set + tuning threshold...")
    dev_vecs = [(_embed(t), g) for t, g in dev]

    def embed_pred_cached(v, threshold):
        best, bestsim = None, -1.0
        for kind, c in cent.items():
            s = _cos(v, c)
            if s > bestsim:
                best, bestsim = kind, s
        return best if bestsim >= threshold else None

    best_thr, best_f1 = 0.5, -1.0
    for thr in [round(x * 0.02, 2) for x in range(20, 45)]:  # 0.40..0.88
        pairs = [(g, embed_pred_cached(v, thr)) for v, g in dev_vecs]
        f1 = score(pairs)["f1"]
        if f1 > best_f1:
            best_f1, best_thr = f1, thr
    print(f"  tuned embedding threshold = {best_thr} (dev F1 {best_f1})")

    # evaluate all systems on TEST
    print("scoring systems on test split...")
    kw = score([(g, sys_keyword(t)) for t, g in test])
    emb = score([(g, embed_pred_cached(_embed(t), best_thr)) for t, g in test])
    clip = score([(g, sys_clipir(t)) for t, g in test])

    results = {
        "seed": SEED, "n_total": len(data), "n_dev": len(dev), "n_test": len(test),
        "class_balance": {"positives_per_test": sum(1 for _, g in test if g),
                          "negatives_test": sum(1 for _, g in test if g is None)},
        "embedding_threshold": best_thr,
        "systems": {
            "keyword": kw,
            "embed-knn (nomic-embed-text)": emb,
            "clipir (rule-based proposer)": clip,
        },
    }
    OUT.write_text(json.dumps(results, indent=2))

    print("\n## Action-detection benchmark (test split, real)")
    print(f"test n={len(test)} (pos={results['class_balance']['positives_per_test']}, "
          f"neg={results['class_balance']['negatives_test']}); embed thr={best_thr}\n")
    print(f"{'system':<32} {'P':>6} {'R':>6} {'F1':>6} {'kindAcc':>8}")
    for name, m in results["systems"].items():
        print(f"{name:<32} {m['precision']:>6} {m['recall']:>6} {m['f1']:>6} {m['kind_acc']:>8}")
    print(f"\nWrote {OUT}")


if __name__ == "__main__":
    main()
