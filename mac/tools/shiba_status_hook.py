#!/usr/bin/env python3
"""Local status signal only. Never returns an approval decision or conversation text."""
import fcntl
import json
import os
from pathlib import Path
import sys
import tempfile
import time
import uuid


def update(payload, directory=None):
    sid = str(payload.get("session_id", ""))
    try:
        uuid.UUID(sid)
    except ValueError:
        return
    home = Path(os.environ.get("CODEX_HOME", str(Path.home() / ".codex")))
    root = Path(directory) if directory else home / "shiba-peek" / "events"
    root.mkdir(parents=True, exist_ok=True, mode=0o700)
    event = payload.get("hook_event_name", "")
    tool = str(payload.get("tool_name", ""))
    call = str(payload.get("tool_use_id") or payload.get("tool_call_id") or tool)
    turn = str(payload.get("turn_id", ""))
    path = root / (sid + ".json")
    with open(root / (sid + ".lock"), "a", encoding="utf-8") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        try:
            state = json.loads(path.read_text())
        except (OSError, ValueError):
            state = {"session_id": sid, "pending": {}, "turn_id": turn}
        if turn and state.get("turn_id") != turn:
            state["pending"] = {}
            state["turn_id"] = turn
        pending = state.setdefault("pending", {})
        if event == "PermissionRequest":
            pending[call] = "approval"
        elif event == "PreToolUse" and ("request_user_input" in tool or "requestUserInput" in tool):
            pending[call] = "inputAsync" if "async" in tool.lower() else "input"
        elif event == "PostToolUse":
            if pending.get(call) != "inputAsync":
                pending.pop(call, None)
        elif event in ("UserPromptSubmit", "Stop", "Interrupt", "SessionEnd"):
            pending.clear()
        state["updated_at"] = time.time()
        state["last_event"] = event
        fd, name = tempfile.mkstemp(prefix=".event-", dir=str(root))
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as target:
                json.dump(state, target, separators=(",", ":"))
            os.replace(name, path)
        finally:
            if os.path.exists(name):
                os.unlink(name)


if __name__ == "__main__":
    try:
        update(json.load(sys.stdin))
    except Exception:
        pass  # Failing to notify must never block Codex or change an approval.
    sys.exit(0)
