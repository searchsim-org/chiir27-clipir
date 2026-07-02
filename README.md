<p align="center">
  <img src="resources/favicon.png" width="140" alt="ClipIR" />
</p>

<h1 align="center">ClipIR</h1>

<p align="center">
  A local assistant for macOS. It records what you do on your computer, helps you<br/>
  resume where you stopped, and carries out routine follow-up tasks with your approval.
</p>

<p align="center">
  <a href="#what-it-does">What it does</a> &middot;
  <a href="#how-it-works">How it works</a> &middot;
  <a href="#actions">Actions</a> &middot;
  <a href="#routines-and-agents">Routines and agents</a> &middot;
  <a href="#install">Install</a> &middot;
  <a href="#privacy">Privacy</a>
</p>

---

## What it does

ClipIR observes your on-screen activity locally and uses that history for four things. Everything runs on your Mac and nothing is uploaded.

### Recall

ClipIR can tell you what you were working on and where you stopped, based on what it observed. The Home screen is a chat: ask a question such as "what was I doing before lunch?" and you get an answer drawn from your recent activity, including the apps and people involved. Recall is computed in the background, so it is ready as soon as you open the app.

> You were reviewing the Q3 budget in Numbers and drafting a reply to Sam about the
> contractor invoice. You had written two of three points. A reasonable next step is
> to finish the reply.

### Actions

When ClipIR detects a follow-up task in your activity, such as scheduling a meeting, sending an email, or setting a reminder, it suggests a specific action. You review and edit it, then ClipIR carries it out:

- Calendar events and reminders are created through EventKit and appear in the Calendar and Reminders apps.
- Emails open as a pre-filled draft in your mail app for you to send.

No action runs without your approval. By default everything runs locally with no API key. An optional Gemini Computer Use backend can perform browser-based tasks if you enable it.

### Routines

ClipIR identifies workflows you repeat across sessions and saves them as Routines, including the steps, the decision criteria, and the limits you tend to follow. You can run a Routine yourself, or hand it to an AI coding agent through the MCP server. See [Routines and agents](#routines-and-agents).

### Learning

ClipIR adjusts its suggestions based on which ones you approve and which you dismiss. If you repeatedly dismiss a type of suggestion, it stops offering it. This preference data is stored locally.

## How it works

A local pipeline turns screen activity into recall, routines, and suggestions. Each stage runs on your Mac.

| Stage | What it does |
|-------|-------------|
| 1. Capture | A Rust daemon takes half-resolution screenshots and records OS and clipboard events. Near-duplicate frames are dropped using perceptual hashing. |
| 2. Annotate | A local vision model (Gemma 4 or Qwen 3.5 via Ollama) describes each frame: the app, the URL, the current task, and the likely next step. |
| 3. Classify | An eight-class taxonomy separates work activity from non-work. |
| 4. Embed | Each annotation is stored in a local vector index (nomic-embed-text, 768 dimensions) for similarity search. Image embeddings are optional. |
| 5. Recall | Recent activity is summarized into a short report (what you did, where you stopped, who was involved) and cached for instant access. |
| 6. Routines | Recurring workflows are matched across sessions by meaning. After enough evidence, ClipIR extracts the steps and criteria into a Routine. |
| 7. Suggest | Follow-up tasks found in your activity become suggestions that require your approval. |
| 8. Review | You approve every action and every Routine before it runs. Your decisions feed the learning step. |

No cloud service is required.

## Documentation

Deeper docs for adopting, extending, or running studies with ClipIR:

- [What ClipIR captures](docs/DATA.md) - the exact inventory of what is recorded, where it is stored, and what (nothing, by default) leaves your device.
- [Privacy and ownership](docs/PRIVACY.md) - local-first design, redaction, deletion, and the data model for user studies.
- [Extending ClipIR](docs/EXTENDING.md) - where the seams are: add a tool, swap the model backend, or wire in a new capture modality.

## Actions

Approving a suggestion opens an editable form (title, time, people, body). When you confirm, ClipIR performs the action. There are two backends, selected in Settings under Actions.

| Backend | How it runs | Requires |
|---------|-------------|----------|
| On this Mac (default) | EventKit for calendar events and reminders; a pre-filled draft in your mail app for email. Runs locally. | Nothing |
| Gemini Computer Use (optional) | The worker drives a browser through Google Gemini 2.5 Computer Use to complete the task. | A Gemini API key and Playwright |

ClipIR proposes, you confirm, then it acts. If the optional backend is not configured, ClipIR reports that clearly and does not claim the action succeeded.

## Routines and agents

Routines use the same file format as Claude Code skills. Each Routine records the steps, the strategy behind them, the selection criteria, the limits, and a confidence score based on how often the workflow was observed.

```
Reddit community marketing
Daily engagement workflow. 6 steps. Learned over 4 sessions.

STRATEGY
Browse target subreddits for posts about marketing or growth. Engage with
high-signal posts (10+ comments, under 48 hours old, not promotional) using
replies that acknowledge the problem, share experience, and mention the product.

STEPS                                  LIMITS
1. Open r/startups                     Max 5 replies per day
2. Skip promotional or < 10 comments   Never reuse identical phrasing
3. Read the post and top comments      Never reply to your own posts
4. Reply: acknowledge, share, mention  Keep an empathy-first tone
5. Submit and verify it stayed up
6. Repeat for r/marketing              About 15 min, 9 to 10am. Confidence 89%.
```

You review the strategy, steps, and limits, then approve the Routine for agents. Nothing reaches an agent without your sign-off, and six checks must pass first: lifecycle, trust, freshness, preflight, evidence, and execution history.

### Connect an agent

MCP server. One config line works with any MCP-compatible agent:

```json
{ "mcpServers": { "clipir": { "command": "clipir-mcp" } } }
```

It exposes eight tools: `list_ready_skills`, `get_skill(slug)`, `search_skills(query)`, `list_all_skills`, `get_user_profile`, and three feedback tools (`report_execution_start`, `report_step_result`, `report_execution_complete`). The feedback tools let a Routine improve when an agent runs it: successes raise its confidence, repeated deviations become decision branches, and repeated failures move it back to draft.

```bash
clipir connect claude-code   # Routines appear as /slash-commands
clipir connect codex         # generates AGENTS.md
clipir connect openclaw      # syncs to the workspace
```

REST API on localhost:9477:

```bash
curl http://localhost:9477/recall                  # where you left off
curl http://localhost:9477/ready                    # Routines ready for agents
curl -X POST http://localhost:9477/chat          -d '{"message":"what was I doing?"}'
curl -X POST http://localhost:9477/actions/propose  -d '{"context":"schedule a follow-up with Sam"}'
curl -X POST http://localhost:9477/search/semantic  -d '{"query":"deploy to production"}'
```

## Menu bar and window

ClipIR runs in the menu bar and opens a window with a sidebar:

- Home: the chat with the assistant, and the recall summary.
- Routines: browse learned workflows, review and approve drafts, and see confidence and evidence.
- Recap: a daily summary of what you worked on and what needs attention.
- Drafts: suggestions waiting for your review.
- Settings: model, capture, action backend, data, and privacy.

## Install

### Download and run

Download the latest `.dmg` (or `.pkg`) from the [Releases page](https://github.com/searchsim-org/ClipIR/releases), open it, and double-click the installer. The build is not notarized with a paid Apple Developer ID, so the first time you may need to right-click the installer and choose Open to get past Gatekeeper.

The installer sets up the menu bar app, the local capture daemon, and the Python worker. On first launch, onboarding covers permissions, the local AI model (recommended automatically for your Mac's memory), and the optional Chrome extension.

Requirements: macOS 13 or later, Python 3.11 or later on the system (the installer builds the worker's virtual environment from it), and, for local AI, Ollama with a vision model.

<details>
<summary>Developer and advanced install</summary>

```bash
git clone https://github.com/searchsim-org/ClipIR.git && cd ClipIR
just build-all          # Rust daemon and CLI, Python worker, SwiftUI app, extension
./scripts/setup.sh
clipir doctor          # verify prerequisites
clipir start all       # start daemon and worker
```

Build the installers (writes `.pkg`, `.dmg`, and checksums to `target/`):

```bash
scripts/build-dmg.sh
```

AI models. ClipIR checks available memory during onboarding and recommends a tier. All models run locally through Ollama.

| Memory | Model | Download |
|--------|-------|----------|
| 8 GB | Qwen 3.5 (2B and 4B) | about 6 GB |
| 16 GB | Gemma 4 E4B | about 10 GB |
| 24 GB | Gemma 4 E4B Q8 | about 12 GB |
| 48 GB or more | Gemma 4 31B | about 20 GB |

```bash
ollama pull gemma4              # recommended for 16 GB or more
ollama pull nomic-embed-text    # semantic search
```

Homebrew:

```bash
brew tap searchsim-org/clipir
brew install --HEAD clipir
```

</details>

### Choose your AI model

ClipIR defaults to local models through Ollama (Gemma 4 for 16 GB or more, Qwen 3.5 for 8 GB). You can change the backend in Settings or in `config.toml`.

| Backend | Best for |
|---------|----------|
| Ollama (default) | Local and private |
| MLX | Fastest on Apple Silicon |
| llama.cpp | Cross-platform local |
| OpenAI, Anthropic, Google | Highest quality (remote, opt-in) |

## Privacy

Everything runs on your machine:

- Local first. Capture, recall, routines, and the model all run on your Mac. Cloud use is opt-in with explicit consent (remote model providers, and the optional Gemini action backend).
- Screenshots are temporary. They are deleted after annotation, and only structured text remains. Image embeddings are computed before deletion.
- Automatic redaction. API keys, tokens, passwords, and card numbers are removed before storage. Password and card fields are never captured.
- Your data stays local. The vector index, routines, profiles, and the learning data live in `~/Library/Application Support/clipir` and `~/.clipir`. They are never uploaded.
- Configurable retention. Raw events are pruned after 14 days by default. Extracted evidence is kept.
- No telemetry. Nothing is sent off the machine.

<details>
<summary>Architecture</summary>

```
                              You work normally
                                    |
                                    v
Chrome extension ------> Daemon (Rust) --SQLite WAL--> Worker (Python)
  DOM snapshots            Screenshots                   |
  Click targets            OS events                     v
  Form field IDs           Clipboard                local pipeline:
                           Perceptual dedup          annotation, classification
                                                     embeddings, recall
                    Menu bar app (SwiftUI)           routine induction
                    Home chat, Routines              action suggestions
                    Recap, Drafts, Settings          learning data
                                                          |
                                                          v
                                              +------------------------+
                                              |     Knowledge base      |
                                              |  Recall and timeline    |
                                              |  Routines               |
                                              |  Vector index (768d)    |
                                              |  Voice and user profile |
                                              |  Action learning data   |
                                              +-----+-------------+-----+
                                                    |             |
                          Local actions <-----------+             +------> MCP and REST
                          EventKit, mail draft                            Claude Code, Codex
                          (or Gemini Computer Use)                        OpenClaw, localhost:9477
```

| Component | Language | Role |
|-----------|----------|------|
| Daemon | Rust | Capture: screenshots, OS events, clipboard, deduplication |
| Worker | Python | Pipeline, recall, routine induction, action suggestions and execution, learning, vector index |
| App | SwiftUI | Menu bar and window: Home chat, Routines, Recap, Drafts, Settings; runs local actions |
| Extension | TypeScript | Chrome MV3: DOM snapshots, click targets, form-field context |
| CLI | Rust | Service management, recall, focus recording, agent connection |
| MCP server | Python | Agent interface: eight tools including execution feedback |
| Knowledge base | SQLite and JSON | Vector index, routines, profiles, evidence, learning data |

</details>

<details>
<summary>CLI reference</summary>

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

## Changelog

### v0.2.x

- Recall and a Home chat: a grounded summary of where you left off, and a chat with the assistant, both from local activity.
- Actions: calendar events, reminders, and email drafts that run on your Mac (EventKit and mail draft), with an optional Gemini Computer Use backend. Every action requires approval.
- Learning: local preference data that adapts suggestions to what you approve and dismiss.
- Redesigned app: menu bar and sidebar window (Home, Routines, Recap, Drafts, Settings) in a dark theme.
- Local model tiers: memory-aware recommendations. Gemma 4 through Ollama for 16 GB or more, Qwen 3.5 for 8 GB.

## License

[Apache 2.0](LICENSE)
