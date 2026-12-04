import importlib.util
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("hook", Path(__file__).with_name("shiba_status_hook.py"))
hook = importlib.util.module_from_spec(spec)
spec.loader.exec_module(hook)
installer_spec = importlib.util.spec_from_file_location("installer", Path(__file__).with_name("install_hooks.py"))
installer = importlib.util.module_from_spec(installer_spec)
installer_spec.loader.exec_module(installer)


class HookTests(unittest.TestCase):
    def test_parallel_requests_are_correlated_and_do_not_leak_text(self):
        with tempfile.TemporaryDirectory() as d:
            sid = "00000000-0000-0000-0000-000000000001"
            def emit(event, call):
                hook.update(dict(session_id=sid, turn_id="turn1", hook_event_name=event,
                                 tool_use_id=call, tool_name="shell", tool_input={"secret": "do not persist"}), d)
            emit("PermissionRequest", "a")
            emit("PermissionRequest", "b")
            emit("PostToolUse", "unrelated")
            emit("PostToolUse", "a")
            value = (Path(d) / (sid + ".json")).read_text()
            self.assertEqual(json.loads(value)["pending"], {"b": "approval"})
            self.assertNotIn("secret", value)
            self.assertNotIn("do not persist", value)
            emit("Stop", "")
            self.assertEqual(json.loads((Path(d) / (sid + ".json")).read_text())["pending"], {})

    def test_uncorrelated_auto_review_cannot_leave_approval_badge(self):
        with tempfile.TemporaryDirectory() as d:
            sid = "00000000-0000-0000-0000-000000000001"
            def emit(event, tool, call=None):
                payload = dict(session_id=sid, turn_id="t", hook_event_name=event, tool_name=tool)
                if call: payload["tool_use_id"] = call
                hook.update(payload, d)
            path = Path(d) / (sid + ".json")
            emit("PermissionRequest", "mcp__codex_app__send_message_to_thread")
            self.assertEqual(json.loads(path.read_text())["pending"], {})
            emit("PermissionRequest", "shell", "real-human-wait")
            emit("PostToolUse", "functions.exec", "unrelated-wrapper")
            self.assertEqual(json.loads(path.read_text())["pending"], {"real-human-wait":"approval"})
            state = json.loads(path.read_text())
            state["pending"]["mcp__codex_app__send_message_to_thread"] = "approval"
            path.write_text(json.dumps(state))
            emit("PreToolUse", "functions.exec", "another-call")
            self.assertEqual(json.loads(path.read_text())["pending"], {"real-human-wait":"approval"})
            emit("PostToolUse", "shell", "real-human-wait")
            self.assertEqual(json.loads(path.read_text())["pending"], {})

    def test_request_id_is_correlated_and_same_name_requests_stay_independent(self):
        with tempfile.TemporaryDirectory() as d:
            sid = "00000000-0000-0000-0000-000000000001"
            def emit(event, request):
                hook.update(dict(session_id=sid,turn_id="t",hook_event_name=event,tool_name="same-tool",request_id=request),d)
            emit("PermissionRequest","request-1")
            emit("PermissionRequest","request-2")
            emit("PostToolUse","request-1")
            state=json.loads((Path(d)/(sid+".json")).read_text())
            self.assertEqual(state["pending"],{"request-2":"approval"})
            self.assertEqual(state["approval_calls"],["request-2"])

    def test_powershell_command_quotes_literal_paths_and_receives_stdin(self):
        shell = shutil.which("pwsh") or shutil.which("powershell.exe")
        if not shell:
            self.skipTest("PowerShell is not installed")
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            scripts = root / "我的 $Pet's files"
            scripts.mkdir()
            callback = scripts / "shiba_status_hook.py"
            shutil.copyfile(spec.origin, callback)
            handler = installer.hook_handler(sys.executable, callback, True)
            sid = "00000000-0000-0000-0000-000000000001"
            result = subprocess.run([shell, "-NoProfile", "-NonInteractive", "-Command", handler["commandWindows"]],
                input=json.dumps(dict(session_id=sid,turn_id="t",hook_event_name="PermissionRequest",request_id="explicit-1",tool_name="Bash")),
                text=True,capture_output=True,env=dict(os.environ,CODEX_HOME=str(root / "isolated-codex")),check=True)
            self.assertEqual(result.stdout.strip(), "")
            record = json.loads((root / "isolated-codex" / "shiba-peek" / "events" / (sid + ".json")).read_text())
            self.assertEqual(record["approval_calls"], ["explicit-1"])

    def test_concurrent_hook_processes_keep_independent_requests(self):
        with tempfile.TemporaryDirectory() as d:
            sid = "00000000-0000-0000-0000-000000000001"
            env = dict(os.environ,CODEX_HOME=d)
            processes = []
            for i in range(6):
                proc = subprocess.Popen([sys.executable,"-B",spec.origin],stdin=subprocess.PIPE,stdout=subprocess.PIPE,env=env)
                proc.stdin.write(json.dumps(dict(session_id=sid,turn_id="one",tool_name="Bash",hook_event_name="PermissionRequest",approval_id="request-"+str(i))).encode())
                proc.stdin.close()
                processes.append(proc)
            for proc in processes:
                self.assertEqual(proc.stdout.read(), b"");proc.stdout.close();self.assertEqual(proc.wait(timeout=10),0)
            record = json.loads((Path(d)/"shiba-peek"/"events"/(sid+".json")).read_text())
            self.assertEqual(set(record["approval_calls"]),{"request-"+str(i) for i in range(6)})

    def test_installer_preserves_other_hooks_and_is_idempotent(self):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d)
            original = {"hooks": {"Stop": [{"hooks": [{"type": "command", "command": "echo keep"}]}]}}
            (p / "hooks.json").write_text(json.dumps(original))
            script = Path(__file__).with_name("shiba_status_hook.py")
            installer.install(p, script, True)
            installer.install(p, script, True)
            actual = json.loads((p / "hooks.json").read_text())
            commands = [h["command"] for g in actual["hooks"]["Stop"] for h in g["hooks"]]
            self.assertIn("echo keep", commands)
            self.assertEqual(len(commands), 2)


if __name__ == "__main__":
    unittest.main()
