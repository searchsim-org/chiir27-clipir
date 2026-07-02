# What ClipIR captures, and where it lives

ClipIR runs entirely on your machine. This page is the honest, itemized list of
what it records, where each item is stored, how long it is kept, and whether it
ever leaves the device. Nothing here is sent anywhere by default.

> Status legend: **[now]** shipping today · **[partial]** captured but not yet
> surfaced/exported as a first-class item · **[planned]** on the near-term
> roadmap (see the study-support work).

## The short answers

Common questions from researchers evaluating ClipIR as a study tool:

| Do we capture… | Answer | Where |
|---|---|---|
| When you interact with ClipIR, and for how long | **[partial]** | `observations/continuity_spans.json`, session pause state; explicit per-interaction durations are **[planned]** |
| What you typed to it | **[now]** | `chats.json` |
| The assistant's responses | **[now]** | `chats.json` |
| The model's intermediate reasoning | **[partial]** | derived annotations and SOP rationales are stored; raw per-turn chat reasoning is **[planned]** |
| The raw screen (pixels) | **not retained** | screenshots are deleted immediately after annotation |

## What is recorded

| Data | What it is | Stored in | Retention | Leaves device? |
|---|---|---|---|---|
| Activity events | app, window/'page' title, timestamps, coarse input signals | `events.db` → `events` (+ `events_fts` search index) | until you delete | no |
| Screenshots | frames captured for annotation | `screenshots/` (transient) | **deleted after annotation** | no |
| Annotations | the local vision-language model's description of each frame and the likely next step | `events.db` (`preserved_text`, on events/episodes) | until you delete | no (unless you enable a cloud model — see below) |
| Task segments & episodes | activity grouped into tasks and episodes | `events.db` → `task_segments`, `episodes`, `translated_episodes` | until you delete | no |
| Embeddings | vectors for semantic search over your activity | `events.db` → `vector_store` | until you delete | no |
| Skills / procedures (SOPs) | reusable routines induced from repeated activity | `sop-registry.json`, `sops-index.json`, `~/.clipir/knowledge/procedures/` | until you delete | no |
| Skillbook | which action types you accept/dismiss/edit (the feedback loop) | `~/.clipir/knowledge/skillbook.json` | until you delete | no |
| Chat history | your messages and the assistant's replies | `chats.json` | until you delete | no (unless cloud model enabled) |
| Recall cache | the pre-baked "where you left off" summary | `recall-cache.json` | rolling | no |
| Observations | session-continuity spans, activity clusters, daily rollups, telemetry | `~/.clipir/knowledge/observations/` | until you delete | no |
| Status | health/heartbeat for the app UI | `daemon-status.json`, `worker-status.json` | rolling | no |
| Config | your settings | `config.toml` (sections incl. `[privacy]`, `[privacy.zones]`, `[export]`, `[vlm]`) | until you delete | no |
| Cloud API keys (optional) | only if you connect a cloud model | macOS **Keychain** (`com.clipir.app`), never in files | until you remove | used only to call that provider |

## Where it all lives

- **`~/Library/Application Support/clipir/`** — the main store (`events.db`, the JSON caches, screenshots-in-transit, config, logs).
- **`~/.clipir/knowledge/`** — the learned layer (`skillbook.json`, `observations/`, `procedures/`).

The app's **Open storage folder** button takes you here. A live **Data Inventory**
panel that shows these categories with counts and sizes is **[planned]**.

## What leaves your device

**By default: nothing.** Capture, annotation (local `gemma`-class model via
Ollama), embedding, skill induction, and action proposals all run locally.

The one exception is opt-in: if you switch the model to a **cloud provider**
under `[vlm]`/`[llm]` in `config.toml` (or in Settings), then the text/frames
sent for annotation go to that provider under your own API key. Local is the
default and the recommended mode for studies.

## Controlling and exporting your data

- **Review / remove:** you can inspect and delete items today via the storage
  folder; an in-app search + redact/delete flow is **[planned]**.
- **Delete everything:** remove the two directories above (a one-click
  "Delete all my data" control is **[planned]**).
- **Export a study bundle:** a documented, categorized export (with per-category
  include/exclude and a destination you choose) is **[planned]** — see
  [PRIVACY.md](PRIVACY.md) for the governance model and the study workflow.

See also: [PRIVACY.md](PRIVACY.md) (ownership, redaction, offline) and
[EXTENDING.md](EXTENDING.md) (how to add your own capture, models, or actions).
