# Extending ClipIR

ClipIR is meant to be adapted. This page is the map of the seams you would touch
to add a capability, swap a model, wire in a new modality, or change what a study
records. Symbols are given as names you can `grep` for, so they stay valid as the
code moves.

## Four extension points

A study usually changes one of four things. Each is a documented seam, not a
rewrite:

| Extension point | Where it lives | Recipe |
|---|---|---|
| **Capture source** | `crates/daemon`, `extension/`; events land in `events.db` | [Recipe 3](#recipe-3--add-an-input-modality-audio--whisper-planned-hook) |
| **Model backend** | `[vlm]` in `config.toml`; `worker/.../vlm_worker.py`, `backends/` | [Recipe 2](#recipe-2--swap-the-model-backend) |
| **Action set** | `worker/.../query_api.py` (detect) + `app/.../ActionExecutor.swift` (execute) | [Recipe 1](#recipe-1--add-a-toolaction-the-most-common-extension) |
| **Export / measures** | `worker/.../study_data.py`; routes `/measures`, `/export`; app `StudyDataModel.swift` | [Recipe 5](#recipe-5--add-a-study-measure-or-export-field) |

## Repository map

| Component | Language | Path | Role |
|---|---|---|---|
| Capture daemon | Rust | `crates/daemon` (+ `crates/storage`, `crates/common`) | always-on capture of screen/input; writes `events.db` |
| CLI | Rust | `crates/cli` (`clipir`) | control + status |
| Worker | Python | `worker/src/clipir_worker/` | annotation, episode/skill induction, action proposals, the query API |
| App | Swift | `app/ClipIRApp/Sources/ClipIRApp/` | native menu-bar app + windows |
| Browser extension | TypeScript | `extension/` | headless DOM/click capture |
| MCP server | — | ships as `clipir-mcp` | exposes ClipIR to external agents (Claude, Cursor, …) |

Build anything with the `justfile`: `just build-daemon build-cli build-app build-extension`, or `just package-pkg`.

## The integration surface: the query API

Most extension points meet at the worker's local HTTP API on **`127.0.0.1:9477`**
(all local). Existing routes include:

```
/recall            /chat              /skills            /search  /search/semantic
/actions/propose   /actions/execute   /actions/feedback
/procedures        /curation/*        /health  /version  /telemetry/trend
```

Add a route by extending the request dispatch (grep for the existing `path == "/recall"` block).

---

## Recipe 1 — Add a tool/action *(the most common extension)*

ClipIR's actions follow one pattern: **detect intent in the worker, execute
natively in the app.** The built-in tools (open a file/app, search files, web
search, quit an app, draft email, calendar, reminder) all use it.

1. **Detect** — add a `_detect_<name>_command(...)` in the worker query API next
   to the existing ones (`grep _detect_open_command`, `_detect_search_command`,
   `_detect_web_search`, `_detect_quit_app`). Return a typed action dict, e.g.
   `{"kind": "note", "title": ...}`. Wire it into `/chat` and/or
   `/actions/propose`.
2. **Execute** — add a matching method to Swift `ActionExecutor`
   (`app/.../Models/ActionExecutor.swift`) and a case in `ChatModel`
   (`Models/ChatModel.swift`) that calls it and shows an honest result bubble.
3. **Gate (optional)** — if it acts on the user's behalf, route it through the
   approval sheet (`ActionReviewSheet.swift`) like calendar/email do.

That's the whole loop. "Add image generation" or "voice chat" are just new tools
on this seam (image gen → a `_detect_image_command` + an executor that calls a
local/remote image model; voice chat → the audio-input hook below + a spoken
response tool).

## Recipe 2 — Swap the model backend

Annotation and reasoning go through a configurable model. In `config.toml`:

```toml
[vlm]
annotation_model = "gemma4:e4b-it-q8_0"   # local via Ollama; onboarding picks the tier by RAM
# base_url = "http://localhost:8080/v1"   # OpenAI-compatible: llama.cpp, LM Studio, vLLM
# mode = "remote"; provider = "openai"     # or a cloud API (keys live in Keychain)
```

Any OpenAI-compatible server drops in via `base_url` (llama.cpp's `llama-server`
is the recommended portable path; **vLLM is CUDA/Linux, not Apple-Silicon**).
Keep the default local. The embedding model is `[embedding]`.

## Recipe 3 — Add an input modality (audio / Whisper) *(planned hook)*

Capture sources feed the same annotate → index → propose pipeline. Today there
are two: the Rust daemon (screen/input) and the browser extension (DOM). A third
(microphone → Whisper transcript) slots in as a new source that writes the same
event shape into `events.db`. The capture-source protocol + a no-op stub is
**[planned]** — this is the seam a contributor adding voice would target.

## Recipe 4 — Add a reactive interaction (e.g. collaborative writing) *(planned hook)*

The built-in assistant is turn-based (you ask, it acts). A *reactive* mode —
"draft the related-work while I write the methodology," live critique — hooks
into the context feed (`Models/ContextFeed.swift` + the worker
`context_engine.py`) as a new proposal *kind* that fires on the live activity
stream rather than on a chat turn. The proposer plumbing exists; the reactive
trigger is **[planned]**.

## Recipe 5 — Add a study measure or export field

The **export** seam is the study point: what a participant can review and hand to
a researcher, as derived measures rather than raw screens. Because capture already
records the whole loop, a new dependent measure is a query over existing events,
not new instrumentation.

1. **Measure** — add a field to `measures()` in
   `worker/src/clipir_worker/study_data.py` (next to the existing resumption,
   acceptance, and per-stage-timing measures). It reads the local `events.db` and
   the knowledge store; `inventory()` lists what categories exist.
2. **Serve** — it is returned by `GET /measures` (`_handle_measures`) and included
   in the bundle written by `POST /export` (`_handle_export` → `export_bundle`).
3. **Review** — the participant inspects and redacts the inventory in the app's
   Your Data view (`app/.../Models/StudyDataModel.swift`) before anything is
   exported. Nothing leaves the device without this step.

A study's dependent variable therefore lands as one function over recorded events,
and the participant-controlled review-and-export gate is reused unchanged.

## Dev quickstart

```bash
just build-daemon build-cli        # Rust
cd worker && pip install -e ".[dev]" && python -m clipir_worker   # Python worker (:9477)
cd app/ClipIRApp && swift build    # Swift app
just build-extension               # Chrome extension
```

See [ARCHITECTURE](#) for the pipeline diagram, [DATA.md](DATA.md) for what's
stored, and [PRIVACY.md](PRIVACY.md) for the data model.
