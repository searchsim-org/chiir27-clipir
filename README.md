<p align="center">
  <img src="resources/favicon.png" width="128" alt="ClipIR logo" />
</p>

<h1 align="center">ClipIR</h1>

<p align="center">
  An on-device research framework for <b>activity-learning assistants</b>,<br/>
  and a working local assistant for macOS.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/status-under%20double--blind%20review-b5651d" alt="Under double-blind review" />
  <img src="https://img.shields.io/badge/platform-macOS%2013%2B-555" alt="macOS 13+" />
  <img src="https://img.shields.io/badge/license-Apache%202.0-555" alt="Apache 2.0" />
</p>

<p align="center">
  <a href="#download-and-run">Download</a> ·
  <a href="#what-it-does">What it does</a> ·
  <a href="#for-researchers">For researchers</a> ·
  <a href="#reproduce-the-demonstration">Reproduce the study</a> ·
  <a href="#connect-an-agent">Agents</a> ·
  <a href="#privacy">Privacy</a>
</p>

---

## What this is

ClipIR is a working local assistant that watches your on-screen activity, tells you
where you left off, learns the workflows you repeat, and drafts follow-up actions
for you to approve. It is also **research software**: because the whole loop runs
on your own Mac, a study can read that loop as structured measures while the raw
activity stays on the device. It is built to study *activity-learning* assistants:
systems that learn from what a user does and act on their behalf.

> **Under Review Process:** this is the anonymized artifact for the paper under double-blind
> review. A prebuilt installer is in
> [`dist/`](dist/), and the demonstration study is reproducible from
> [`experiments/`](experiments/).

## Download and run

**1. Get the app.** Download the prebuilt installer:

> **[⬇ ClipIR-0.2.7.dmg](dist/ClipIR-0.2.7.dmg)** (macOS 13 or later, ~11 MB)

**2. Open it.** The build is not notarized with a paid Apple Developer ID, so the
first time macOS blocks it. Right-click the installer and choose **Open** to get
past Gatekeeper, then run it.

**3. First launch.** Onboarding walks you through screen-recording and
accessibility permissions, picks a local AI model sized to your Mac's memory, and
optionally installs the Chrome extension.

**Requirements**

- macOS 13 (Ventura) or later
- Python 3.11+ on the system (the installer builds the worker's virtual environment from it)
- For local AI: [Ollama](https://ollama.com) with a vision model (onboarding sets this up)

Prefer to build it yourself? See [Build from source](#build-from-source).

## What it does

Four things, all from activity ClipIR observed locally.

**Recall.** Ask what you were working on. The Home screen is a chat: "what was I
doing before lunch?" returns an answer drawn from your recent activity, including
the apps and people involved. Recall is computed in the background, so it is ready
the moment you open the app.

> You were reviewing the Q3 budget in Numbers and drafting a reply to Sam about the
> contractor invoice. You had written two of three points. A reasonable next step is
> to finish the reply.

**Actions.** When ClipIR spots a follow-up task in your activity (schedule a
meeting, send an email, set a reminder), it proposes a specific action. You review
and edit it, then ClipIR carries it out. Calendar events and reminders are written
through EventKit; email opens as a pre-filled draft in your mail app. No action
runs without your approval.

**Routines.** ClipIR notices workflows you repeat across sessions and saves them as
Routines: the steps, the decision criteria, and the limits you tend to follow. Run
a Routine yourself, or hand it to an AI coding agent through the MCP server (see
[Connect an agent](#connect-an-agent)).

**Learning.** ClipIR adapts to which suggestions you approve and which you dismiss.
A suggestion type you dismiss three times without ever accepting is dropped. This
preference data stays local.

## How it works

A local pipeline turns screen activity into recall, routines, and suggestions.
Each stage runs on your Mac.

| Stage | What it does |
|-------|-------------|
| 1. Capture | A Rust daemon records half-resolution screenshots plus OS and clipboard events. Near-duplicate frames are dropped with a perceptual hash (dHash). |
| 2. Annotate | A local vision model (via Ollama) describes each frame: the app, the activity, and the likely next step. |
| 3. Embed | Each annotation is embedded (`nomic-embed-text`, 768 dimensions) into a local vector store for similarity search. |
| 4. Recall | Recent activity is summarized into a short report and cached during idle time, so opening the app is a cache read. |
| 5. Routines | Recurring workflows are matched across sessions by meaning; after enough evidence, ClipIR extracts the steps and criteria into a Routine. |
| 6. Suggest | Follow-up tasks found in your activity become approval-gated suggestions. |
| 7. Review | You approve every action and Routine before it runs. Your decisions feed the learning step. |

No cloud service is required.

## For researchers

ClipIR records the full assistant loop (activity → learned skill → proposed action
→ your response) as structured events, so the measures a study needs come out
directly: resumption lag after an interruption, whether a proposal was accepted,
edit distance on accepted actions, skill formation and drift over time, and
per-stage timing. Capture and analysis run on the device, so a study collects only
these derived measures while the raw activity stays with the participant.

**Studies it supports**

| Study | What ClipIR provides |
|-------|----------------------|
| Effect of recall on resumption | on-device recall plus resumption-lag measures |
| When automation helps | the propose-accept-outcome loop, recorded locally |
| How skills form and drift | on-device skill induction over weeks |
| Trust and control of agent actions | the approval step plus accept/edit/dismiss logs |
| Detecting actionable moments | real logs, or the synthetic generator in [`experiments/`](experiments/) |

**Four extension points.** Each is a documented seam, not a rewrite (see
[docs/EXTENDING.md](docs/EXTENDING.md)):

- **Capture source:** screen and browser DOM today; a new modality is a new source that writes the common event shape.
- **Model backend:** an OpenAI-compatible interface. Point it at a different server by setting `backend = "openai-compat"` and `base_url` in `config.toml`.
- **Actions:** the seam most studies exercise. Add one with a *detect-in-worker, execute-in-app* pattern (a detector in `query_api.py`, an executor in `ActionExecutor.swift`, a case in `ChatModel.swift`, routed through the shared approval sheet if it is irreversible).
- **Export:** derived measures are a query over recorded events. Review and export are participant-controlled (`GET /measures`, `POST /export`; see [docs/PRIVACY.md](docs/PRIVACY.md)).

**Synthetic mode.** For work that needs ground truth or exact reproducibility, a
generator emits labeled activity snippets with gold action types; the same scorers
run over real logs or synthetic traces. The demonstration below uses this mode.

### Reproduce the demonstration

The paper's demonstration compares three on-device action detectors on a synthetic,
releasable test split. It runs end to end from a tracked script:

```bash
ollama pull nomic-embed-text
clipir start all                       # worker listening on :9477

PYTHONPATH=worker/src python3 experiments/benchmark.py
```

It reproduces the reference table (345 snippets, 242 in the test split):

| Detector | Precision | Recall | F1 | Kind acc. |
|----------|-----------|--------|----|-----------|
| Keyword (lexical upper bound) | 1.00 | 0.93 | 0.97 | 0.91 |
| Embed-kNN (on-device) | 0.94 | 0.98 | 0.95 | 0.89 |
| Rule-based proposer | 1.00 | 0.45 | 0.62 | 0.42 |

The built-in rule-based proposer is precise but misses more than half the intents;
a semantic detector recovers almost all of that coverage at high precision. Details
in [experiments/README.md](experiments/README.md).

**Deeper docs:** [What ClipIR captures](docs/DATA.md) · [Privacy and ownership](docs/PRIVACY.md) · [Extending ClipIR](docs/EXTENDING.md)

## Actions reference

Each action is one detector (in the worker) and one executor (in the app). Calendar,
email, and reminder require approval; the rest run on confirmation.

| Group | Actions |
|-------|---------|
| Files | open, reveal in Finder, search by type / size / name / date |
| Apps & system | open or quit an app, set volume, dark mode, screenshot, lock screen |
| Media | play or pause, next track, previous track |
| Notes & clipboard | new note, new folder, copy, read clipboard, empty Trash |
| Assistant | set a timer, start or stop a recording |
| Approval-gated | calendar invite, email draft, reminder |

Approving a suggestion opens an editable form (title, time, people, body). On
confirmation, ClipIR performs the action. There are two backends, chosen in
Settings:

| Backend | How it runs | Requires |
|---------|-------------|----------|
| On this Mac (default) | EventKit for calendar and reminders; a pre-filled draft in your mail app for email. Runs locally. | Nothing |
| Gemini Computer Use (optional) | The worker drives a browser through Gemini 2.5 Computer Use. | A Gemini API key and Playwright |

If the optional backend is not configured, ClipIR says so and does not claim the
action succeeded.

## Connect an agent

Routines use the same file format as Claude Code skills. Each records the steps,
the strategy, the selection criteria, the limits, and a confidence score. Nothing
reaches an agent without your sign-off.

**MCP server.** One config line works with any MCP-compatible agent:

```json
{ "mcpServers": { "clipir": { "command": "clipir-mcp" } } }
```

It exposes eight tools: `list_ready_skills`, `list_all_skills`, `get_skill`,
`search_skills`, `get_user_profile`, and three feedback tools
(`report_execution_start`, `report_step_result`, `report_execution_complete`). The
feedback tools let a Routine improve as an agent runs it: successes raise its
confidence, repeated deviations become decision branches, and repeated failures move
it back to draft.

```bash
clipir connect claude-code   # Routines appear as /slash-commands
clipir connect codex         # generates AGENTS.md
clipir connect openclaw      # syncs to the workspace
```

**REST API** on `localhost:9477`:

```bash
curl http://localhost:9477/recall                                        # where you left off
curl http://localhost:9477/ready                                         # Routines ready for agents
curl -X POST http://localhost:9477/chat          -d '{"message":"what was I doing?"}'
curl -X POST http://localhost:9477/actions/propose -d '{"context":"schedule a follow-up with Sam"}'
curl -X POST http://localhost:9477/search/semantic -d '{"query":"deploy to production"}'
```

## Privacy

Everything runs on your machine.

- **Local first.** Capture, recall, routines, and the model run on your Mac. Cloud use is opt-in with explicit consent (remote model providers, and the optional Gemini action backend).
- **Screenshots are temporary.** They are deleted after annotation; only structured text remains. Image embeddings are computed before deletion.
- **Automatic redaction.** API keys, tokens, passwords, and card numbers are removed before storage. Password and card fields are never captured.
- **Your data stays local.** The vector store, routines, profiles, and learning data live in `~/Library/Application Support/clipir` and `~/.clipir`. They are never uploaded.
- **Configurable retention.** Raw events are pruned after 14 days by default. Extracted evidence is kept.
- **No telemetry.** Nothing is sent off the machine.

<details>
<summary><b>Build from source</b></summary>

```bash
# from the repository root
just build-all          # Rust daemon and CLI, Python worker, SwiftUI app, extension
./scripts/setup.sh
clipir doctor           # verify prerequisites
clipir start all        # start daemon and worker
```

Build the installers (writes `.pkg`, `.dmg`, and checksums to `target/`):

```bash
scripts/build-dmg.sh
```

**Local AI models.** ClipIR checks available memory during onboarding and
recommends a tier. All models run locally through Ollama.

| Memory | Model | Download |
|--------|-------|----------|
| 8 GB | Qwen 3.5 (2B / 4B) | about 6 GB |
| 16 GB | Gemma 4 E4B | about 10 GB |
| 24 GB | Gemma 4 E4B Q8 | about 12 GB |
| 48 GB+ | Gemma 4 31B | about 20 GB |

```bash
ollama pull gemma4              # recommended for 16 GB or more
ollama pull nomic-embed-text    # semantic search
```

You can change the backend in Settings or in `config.toml`. Options: Ollama
(default, local), MLX (fastest on Apple Silicon), llama.cpp (cross-platform), or a
remote provider (OpenAI, Anthropic, Google) that is opt-in.
</details>

<details>
<summary><b>Architecture</b></summary>

```
                              You work normally
                                    |
                                    v
Chrome extension ------> Daemon (Rust) --SQLite WAL--> Worker (Python)
  DOM snapshots            Screenshots                   |
  Click targets            OS events                     v
  Form-field context       Clipboard                local pipeline:
                           Perceptual dedup          annotation, embeddings,
                                                     recall, routine induction,
                    Menu bar app (SwiftUI)           action suggestions,
                    Home chat, Routines              learning data
                    Recap, Drafts, Settings               |
                                                          v
                                              +------------------------+
                                              |     Knowledge base      |
                                              |  Recall and timeline    |
                                              |  Routines               |
                                              |  Vector store (768d)    |
                                              |  User profile           |
                                              |  Action learning data   |
                                              +-----+-------------+-----+
                                                    |             |
                          Local actions <-----------+             +------> MCP and REST
                          EventKit, mail draft                            Claude Code, Codex,
                          (or Gemini Computer Use)                        OpenClaw, localhost:9477
```

| Component | Language | Role |
|-----------|----------|------|
| Daemon | Rust | Capture: screenshots, OS events, clipboard, deduplication |
| Worker | Python | Pipeline, recall, routine induction, action suggestions and execution, learning, vector store |
| App | SwiftUI | Menu bar and window: Home chat, Routines, Recap, Drafts, Settings; runs local actions |
| Extension | TypeScript | Chrome MV3: DOM snapshots, click targets, form-field context |
| CLI | Rust | Service management, recall, focus recording, agent connection |
| MCP server | Python | Agent interface: eight tools including execution feedback |
| Knowledge base | SQLite and JSON | Vector store, routines, profiles, evidence, learning data |

</details>

<details>
<summary><b>CLI reference</b></summary>

| Command | Description |
|---------|-------------|
| `clipir status` | Service health and statistics |
| `clipir start all`, `clipir stop all` | Start or stop the daemon and worker |
| `clipir recall` | Print where you left off |
| `clipir focus start "title"`, `clipir focus stop` | Record a workflow into a Routine |
| `clipir skills list` | List Routines |
| `clipir skills approve <slug>` | Approve a Routine for agents |
| `clipir connect <agent>` | Set up an agent integration |
| `clipir search "query"` | Search your knowledge base |
| `clipir setup --vlm` | Configure the AI model or backend |
| `clipir doctor` | Pre-flight health check |
| `clipir watch` | Live dashboard |
| `clipir logs worker -f` | Follow worker logs |
| `clipir uninstall [--purge-data]` | Remove services (and optionally data) |

</details>

## Citation

This work is under double-blind review. Author and venue details are withheld for
anonymity and will be added on acceptance.

```bibtex
@misc{clipir_anon,
  title  = {{ClipIR}: An On-Device Research Framework for Activity-Learning Assistants},
  author = {Anonymous Author(s)},
  year   = {2026},
  note   = {Under double-blind review}
}
```

## License

[Apache 2.0](LICENSE)
