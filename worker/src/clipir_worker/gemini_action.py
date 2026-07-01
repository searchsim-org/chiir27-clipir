"""Gemini Computer Use action backend (optional, cloud).

Carries out an approved action by driving a real browser with Google's
**Gemini 2.5 Computer Use** model. This is the opt-in alternative to the default
local (EventKit + mail draft) path; the user selects it in Settings → Actions
and supplies a Gemini API key.

Honesty contract (the project rule is *never mock or fall back*): the heavy
dependencies — ``google-genai`` and ``playwright`` — are imported lazily and are
NOT part of the core worker install. If they're missing, or no API key is set,
``execute()`` returns a clear, explicit error describing what's needed. It never
fabricates a success. The real agentic loop below runs only when everything is
present.

Setup to actually run this path:
    /usr/local/lib/clipir/venv/bin/pip install "clipir-worker[actions-gemini]"
    /usr/local/lib/clipir/venv/bin/playwright install chromium
Then choose "Gemini Computer Use" in Settings and paste a Google AI Studio key.

The browser runs from a persistent profile (``~/.clipir/cu-profile``) so you log
in to Google once and the session persists for later actions.
"""

from __future__ import annotations

import base64
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any

# Gemini Computer Use returns coordinates on a 0..1000 normalized grid.
_COORD_SPACE = 1000
_DEFAULT_MODEL = "gemini-2.5-computer-use-preview-10-2025"
_MAX_STEPS = 18
_VIEWPORT = {"width": 1280, "height": 800}

# Where each action kind sends the agent to start.
_START_URL = {
    "calendar_invite": "https://calendar.google.com/calendar/u/0/r/eventedit",
    "reminder": "https://calendar.google.com/calendar/u/0/r/eventedit",
    "draft_email": "https://mail.google.com/mail/u/0/#inbox",
}


@dataclass
class ExecResult:
    ok: bool
    detail: str
    steps: int = 0

    def to_dict(self) -> dict[str, Any]:
        return {"executed": self.ok, "detail": self.detail, "steps": self.steps,
                "backend": "gemini"}


def _missing(detail: str) -> ExecResult:
    return ExecResult(ok=False, detail=detail)


class GeminiActionExecutor:
    """Drives a browser via Gemini Computer Use to perform an approved action."""

    def __init__(self, api_key: str, *, model: str = _DEFAULT_MODEL,
                 profile_dir: Path | None = None) -> None:
        self._api_key = (api_key or "").strip()
        self._model = model or _DEFAULT_MODEL
        self._profile_dir = profile_dir or (Path.home() / ".clipir" / "cu-profile")

    # -- public ----------------------------------------------------------
    def execute(self, action: dict[str, Any]) -> ExecResult:
        """Run an approved action. ``action`` = {kind, title, when, attendees,
        subject, body, duration_min}. Returns an honest ExecResult."""
        if not self._api_key:
            return _missing("No Gemini API key is set. Add one in Settings → Actions.")

        try:
            from google import genai  # type: ignore
            from google.genai import types  # type: ignore
        except Exception:
            return _missing(
                "The Gemini backend needs the google-genai package. Install it with: "
                "pip install \"clipir-worker[actions-gemini]\".")
        try:
            from playwright.sync_api import sync_playwright  # type: ignore
        except Exception:
            return _missing(
                "The Gemini backend drives a browser and needs Playwright. Install it with: "
                "pip install \"clipir-worker[actions-gemini]\" && playwright install chromium.")

        kind = action.get("kind", "")
        start_url = _START_URL.get(kind, "https://www.google.com")
        goal = self._goal_text(action)

        client = genai.Client(api_key=self._api_key)
        tools = [types.Tool(computer_use=types.ComputerUse(
            environment=types.Environment.ENVIRONMENT_BROWSER))]
        config = types.GenerateContentConfig(tools=tools)

        self._profile_dir.mkdir(parents=True, exist_ok=True)
        try:
            with sync_playwright() as pw:
                context = pw.chromium.launch_persistent_context(
                    user_data_dir=str(self._profile_dir),
                    headless=False, viewport=_VIEWPORT,
                    args=["--disable-blink-features=AutomationControlled"])
                page = context.pages[0] if context.pages else context.new_page()
                page.set_viewport_size(_VIEWPORT)
                page.goto(start_url, wait_until="domcontentloaded")
                page.wait_for_timeout(1500)

                result = self._loop(client, types, config, page, goal)
                context.close()
                return result
        except Exception as exc:  # pragma: no cover - real browser failures
            return _missing(f"Gemini Computer Use run failed: {exc}")

    # -- the agentic loop ------------------------------------------------
    def _loop(self, client, types, config, page, goal: str) -> ExecResult:
        contents: list[Any] = [
            types.Content(role="user", parts=[
                types.Part(text=(
                    "You are operating a logged-in browser to complete a task the "
                    "user already approved. Be efficient and stop once it's done.\n\n"
                    f"Task: {goal}")),
                self._screenshot_part(types, page),
            ])
        ]

        for step in range(1, _MAX_STEPS + 1):
            response = client.models.generate_content(
                model=self._model, contents=contents, config=config)
            candidate = (response.candidates or [None])[0]
            if candidate is None or candidate.content is None:
                return ExecResult(False, "Gemini returned no action.", step)

            parts = candidate.content.parts or []
            calls = [p.function_call for p in parts if getattr(p, "function_call", None)]
            if not calls:
                text = " ".join(p.text for p in parts if getattr(p, "text", None)) or "Done."
                return ExecResult(True, text.strip()[:300], step)

            contents.append(candidate.content)
            # Execute each requested UI action, reply with the new screenshot.
            response_parts = []
            for call in calls:
                self._do_action(page, call.name, dict(call.args or {}))
                page.wait_for_timeout(700)
                response_parts.append(types.Part(
                    function_response=types.FunctionResponse(
                        name=call.name,
                        response={"url": page.url},
                        parts=[self._screenshot_inline(types, page)])))
            contents.append(types.Content(role="user", parts=response_parts))

        return ExecResult(False, "Stopped after the maximum number of steps without finishing.",
                          _MAX_STEPS)

    # -- browser action mapping -----------------------------------------
    def _do_action(self, page, name: str, args: dict[str, Any]) -> None:
        w, h = _VIEWPORT["width"], _VIEWPORT["height"]

        def px(x, y):
            return (float(x) / _COORD_SPACE * w, float(y) / _COORD_SPACE * h)

        if name in ("open_web_browser",):
            return
        if name == "navigate":
            url = args.get("url")
            if url:
                page.goto(url, wait_until="domcontentloaded")
        elif name == "go_back":
            page.go_back()
        elif name == "go_forward":
            page.go_forward()
        elif name in ("click_at", "double_click_at", "hover_at"):
            x, y = px(args.get("x", 0), args.get("y", 0))
            if name == "hover_at":
                page.mouse.move(x, y)
            else:
                page.mouse.click(x, y, click_count=2 if name == "double_click_at" else 1)
        elif name == "type_text_at":
            x, y = px(args.get("x", 0), args.get("y", 0))
            page.mouse.click(x, y)
            if args.get("clear_before_typing", True):
                page.keyboard.press("Meta+A")
                page.keyboard.press("Delete")
            page.keyboard.type(str(args.get("text", "")))
            if args.get("press_enter"):
                page.keyboard.press("Enter")
        elif name == "key_combination":
            keys = str(args.get("keys", "")).replace("+", "+")
            if keys:
                page.keyboard.press(keys)
        elif name in ("scroll_document", "scroll_at"):
            direction = str(args.get("direction", "down")).lower()
            dy = 600 if direction == "down" else -600
            page.mouse.wheel(0, dy)
        elif name == "wait_5_seconds":
            page.wait_for_timeout(5000)
        # Unknown actions are skipped; the next screenshot lets the model adapt.

    # -- helpers ---------------------------------------------------------
    def _screenshot_part(self, types, page):
        return self._screenshot_inline(types, page)

    def _screenshot_inline(self, types, page):
        png = page.screenshot(type="png")
        return types.Part(inline_data=types.Blob(
            mime_type="image/png", data=base64.b64encode(png)))

    @staticmethod
    def _goal_text(action: dict[str, Any]) -> str:
        kind = action.get("kind", "")
        if kind == "calendar_invite":
            who = action.get("attendees") or []
            who_s = f" Invite {', '.join(who)}." if who else ""
            return (f"In Google Calendar, create an event titled "
                    f"\"{action.get('title', 'Meeting')}\" on {action.get('when', 'the suggested time')} "
                    f"lasting {action.get('duration_min', 30)} minutes.{who_s} Save it.")
        if kind == "draft_email":
            to = action.get("to") or action.get("attendees") or []
            return (f"In Gmail, start composing an email to {', '.join(to) or 'the recipient'} "
                    f"with subject \"{action.get('subject', '')}\" and body \"{action.get('body', '')}\". "
                    f"Leave it as a draft for the user to review — do not send.")
        return (f"Create a reminder/task: \"{action.get('title') or action.get('what', '')}\" "
                f"for {action.get('when', 'the suggested time')}.")
