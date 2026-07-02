# Privacy & ownership

ClipIR captures some of the most sensitive data a person produces — a running
record of their screen. The design principle is simple: **that data stays with
the person who made it, and they stay in control of it.** On-device is not a way
to avoid rich data; it is what lets rich data be captured and used responsibly,
at the source.

## Local-first, by default

- Capture, annotation, embedding, skill induction, and action proposals all run
  **on your machine**. See [DATA.md](DATA.md) for the exact inventory and paths.
- **Nothing leaves the device by default.** The only exception is opt-in: if you
  connect a cloud model (`[vlm]`/`[llm]` set to a remote provider), the content
  sent for annotation goes to that provider under your own key. Local is default
  and is the recommended mode for studies.
- ClipIR runs **fully offline** with local models — no network is required for
  the core loop.

## Data minimization

- **Screenshots are deleted immediately after annotation.** ClipIR keeps the
  model's short text description, not the pixels. (`delete_screenshot_after_processing`,
  on by default.)
- Near-duplicate and idle frames are dropped before annotation, so far less is
  recorded than is seen.
- **Redaction** is built in: sensitive fields (passwords and similar) are
  redacted at capture in the browser extension, a scanner flags things like
  SSNs, and you can define `[privacy.zones]` in `config.toml` to exclude apps or
  sites from capture entirely.

## You are in control

- **Pause / resume** at any time (a Toggl-style toggle) — ClipIR only records
  while you have it on.
- **Review and remove**: open the storage folder to inspect or delete anything
  today; an in-app search + redact/delete flow is **[planned]**.
- **Delete everything**: removing `~/Library/Application Support/clipir/` and
  `~/.clipir/` erases all captured data (a one-click "Delete all my data"
  control is **[planned]**).
- **Explicit export only**: data is never uploaded. A study export is an action
  *you* take, to a destination *you* choose, showing exactly what is included
  (the detailed export flow is **[planned]** — see below).

## Using ClipIR for user studies

Because everything is local, a study collects data the way browser-history
studies do: the participant runs ClipIR, reviews and redacts what they are
willing to share, and hands over an explicit export. The intended workflow:

1. Participant runs a task (optionally tagged as a session).
2. They **review** the captured timeline and remove/redact anything sensitive
   or out of scope.
3. They click **Export** and see a categorized summary (counts, sizes,
   destination) before anything is written.
4. The researcher receives a documented bundle plus derived **measures**
   (resumption lag, acceptance, edit distance, skill drift, timing).

This mirrors the manual-review-before-release practice that real assistant-log
releases have required, and it keeps consent and control with the participant.
The review/redact and export steps are the active build items; the governance
model above is the design they implement.

## What we do not do

- No background upload, telemetry, or analytics leaves the device.
- No auto-classifier decides for you what is "safe" to record — you decide, via
  pause, zones, and review. (Automatic content gating is intentionally avoided;
  it is error-prone on exactly the content that matters.)

See [DATA.md](DATA.md) for the full inventory and [EXTENDING.md](EXTENDING.md)
for how capture, models, and storage can be adapted.
