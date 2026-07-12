# Reproducible demonstration: on-device action detectors

This is the study from the paper's Demonstration section. It compares three
on-device detectors of "actionable moments" (calendar invite, email draft,
reminder, or none) on a synthetic, releasable set of activity snippets:

- **keyword** — fixed keyword lists per action type (a lexical upper bound, since
  it shares vocabulary with the generator).
- **embed-knn** — nearest-centroid over seed examples using `nomic-embed-text`,
  the real on-device embedding model via Ollama; the decision threshold is tuned
  on a dev split.
- **clipir** — the live rule-based proposer, queried over the running worker's
  `POST /actions/propose` endpoint.

The snippets are generated, so they carry no real user data and the benchmark is
fully releasable. The embeddings and the proposer are the actual built-in
components, so the comparison runs the real system end to end.

## The synthetic generator

[`generator.py`](generator.py) instantiates personas (a designer, an engineer, a
PM) and tasks, and emits activity traces with gold labels for three things a study
needs:

- the **resume point**: where the user should pick up after an interruption;
- the **warranted action** per snippet (calendar invite / email draft / reminder, or none);
- the **appropriate moments**: the indices where an action is warranted.

The traces carry no real user data, so they are releasable, and generation is
seeded, so a study reproduces the same set. The action-type labels use the same
shape the detector scorers below consume (`action_snippets()`), so the same
scorers run over real logs or these synthetic traces.

```bash
python3 experiments/generator.py --selfcheck          # validate the gold labels
python3 experiments/generator.py --emit 40 --out traces.json
```

## Run the detector comparison

Prerequisites: Ollama running with `nomic-embed-text` pulled, and the ClipIR
worker running on `:9477` (see the top-level README for install).

```bash
ollama pull nomic-embed-text
clipir start all                      # worker must be listening on :9477

PYTHONPATH=worker/src python3 experiments/benchmark.py
```

It prints a P / R / F1 / kind-accuracy table and writes `benchmark_results.json`.
The generator is seeded (`SEED = 20260628`), so a run on the same models
reproduces the numbers in `benchmark_results.json`.

## What the reference run produced

345 snippets total, 242 in the held-out test split (118 positive, 124 negative):

| Detector                     | Precision | Recall | F1   | Kind acc. |
|------------------------------|-----------|--------|------|-----------|
| Keyword (lexical upper bound) | 1.00      | 0.93   | 0.97 | 0.91      |
| Embed-kNN (on-device)         | 0.94      | 0.98   | 0.95 | 0.89      |
| Rule-based proposer           | 1.00      | 0.45   | 0.62 | 0.42      |

The built-in rule-based proposer is precise but misses more than half the intents:
its patterns do not cover natural paraphrases such as "we should sync with X." A
semantic detector recovers almost all of that coverage at high precision, which
is a concrete, fixable weakness the demonstration surfaces in a deployed
component.

Values from Ollama embeddings and the live proposer will match the reference run
on the same models; small drift is expected across model or OS versions.
