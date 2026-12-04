#!/usr/bin/env python3
"""Merge only Shiba Peek hooks; keep other hooks and exact Codex trust rules."""
import argparse
import datetime
import json
import os
from pathlib import Path
import shlex
import shutil
import sys
import tempfile

EVENTS = ("UserPromptSubmit", "PreToolUse", "PermissionRequest", "PostToolUse", "Stop", "Interrupt", "SessionEnd")


def hook_handler(executable, script, windows):
    if windows:
        # Codex's native Windows shell is PowerShell. Single quotes are literal there;
        # doubling an embedded quote preserves names with spaces, $ or apostrophes.
        def literal(path):
            return "'" + str(path).replace("'", "''") + "'"
        command = "& " + literal(executable) + " " + literal(script)
        return {"type": "command", "command": command, "commandWindows": command, "timeout": 1}
    return {"type": "command", "command": shlex.quote(executable) + " " + shlex.quote(str(script)), "timeout": 1}


def install(home, script, apply=False):
    path = home / "hooks.json"
    existing = json.loads(path.read_text(encoding="utf-8-sig")) if path.exists() else {}
    hooks = existing.setdefault("hooks", {})
    handler = hook_handler(sys.executable, script.resolve(), os.name == "nt")
    for event in EVENTS:
        groups = hooks.setdefault(event, [])
        # Idempotent upgrades remove only this notifier's old handler entries.
        for group in groups:
            group["hooks"] = [h for h in group.get("hooks", []) if "shiba_status_hook.py" not in h.get("command", "")]
        groups[:] = [g for g in groups if g.get("hooks")]
        groups.append({"hooks": [handler.copy()]})
    text = json.dumps(existing, ensure_ascii=False, indent=2) + "\n"
    if not apply:
        try:
            print(text)
        except UnicodeEncodeError:
            print(json.dumps(existing, ensure_ascii=True, indent=2))
        return
    home.mkdir(parents=True, exist_ok=True)
    if path.exists():
        stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S-%f")
        shutil.copy2(path, home / ("hooks.json.before-shiba-" + stamp))
    fd, temporary = tempfile.mkstemp(prefix=".shiba-hooks-", dir=str(home))
    with os.fdopen(fd, "w", encoding="utf-8") as target:
        target.write(text)
    os.replace(temporary, path)
    try:
        print("已添加柴犬状态钩子：" + str(path))
        print("请在 Codex CLI 的 /hooks 中审阅并信任新增钩子，再在桌面版打开新聊天。")
    except UnicodeEncodeError:
        print("Shiba Peek hooks saved to " + ascii(str(path)))
        print("Review and trust the new hooks in Codex CLI /hooks, then open a new desktop chat.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--home", type=Path, default=Path(os.environ.get("CODEX_HOME", str(Path.home() / ".codex"))))
    parser.add_argument("--script", type=Path, default=Path(__file__).with_name("shiba_status_hook.py"))
    args = parser.parse_args()
    install(args.home, args.script, args.apply)
