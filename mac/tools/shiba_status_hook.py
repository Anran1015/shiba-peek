#!/usr/bin/env python3
"""Local status signal only. Never returns an approval decision or conversation text."""
from contextlib import contextmanager
import json
import os
from pathlib import Path
import sys
import tempfile
import time
import uuid


@contextmanager
def event_lock(path):
    with open(path, "a+b") as lock:
        if os.name == "nt":
            import msvcrt
            # Windows locks byte ranges, including ranges extending beyond EOF.
            deadline = time.monotonic() + 0.6
            while True:
                lock.seek(0)
                try:
                    msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
                    break
                except OSError:
                    if time.monotonic() >= deadline:
                        raise
                    time.sleep(0.01)
            try:
                yield
            finally:
                lock.seek(0)
                msvcrt.locking(lock.fileno(), msvcrt.LK_UNLCK, 1)
        else:
            import fcntl
            fcntl.flock(lock, fcntl.LOCK_EX)
            yield


def update(payload, directory=None):
    sid = str(payload.get("session_id", ""))
    try:
        session = uuid.UUID(sid)
        if os.name == "nt": sid = str(session)
    except ValueError:
        return
    home = Path(os.environ.get("CODEX_HOME", str(Path.home() / ".codex")))
    root = Path(directory) if directory else home / "shiba-peek" / "events"
    root.mkdir(parents=True, exist_ok=True, mode=0o700)
    event = payload.get("hook_event_name", "")
    tool = str(payload.get("tool_name", ""))
    explicit_call = str(payload.get("tool_use_id") or payload.get("tool_call_id") or payload.get("request_id") or payload.get("approval_id") or "")
    call = explicit_call or tool
    turn = str(payload.get("turn_id", ""))
    path = root / (sid + ".json")
    with event_lock(root / (sid + ".lock")):
        try:
            state = json.loads(path.read_text())
        except (OSError, ValueError):
            state = {"session_id": sid, "pending": {}, "turn_id": turn}
        if turn and state.get("turn_id") != turn:
            state["pending"] = {}
            state["turn_id"] = turn
        pending = state.setdefault("pending", {})
        correlated = set(state.get("approval_calls", []))
        def stable_id(key):
            if key.startswith(("call_", "call-")): return True
            try: uuid.UUID(key); return True
            except (ValueError, AttributeError): return False
        # Migrate old tool-name entries while preserving identifiable approvals.
        for key in list(pending):
            if pending[key] == "approval" and key not in correlated and not stable_id(key):
                del pending[key]
        if event == "PermissionRequest":
            if explicit_call:
                pending[explicit_call] = "approval"
                correlated.add(explicit_call)
        elif event == "PreToolUse" and ("request_user_input" in tool or "requestUserInput" in tool):
            pending[call] = "inputAsync" if "async" in tool.lower() else "input"
        elif event == "PostToolUse":
            if pending.get(call) != "inputAsync":
                pending.pop(call, None)
        elif event in ("UserPromptSubmit", "Stop", "Interrupt", "SessionEnd"):
            pending.clear()
        state["approval_calls"] = sorted(key for key in correlated if pending.get(key) == "approval")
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
