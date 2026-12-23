"""Offline R console + external HTTP responder. Does not contact a model."""
from contextlib import closing
import http.client
import json
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import time
import unittest


class TalkTests(unittest.TestCase):
    def exchange(self, path, payload=None, expected=200, auth=True):
        headers = {"Content-Type": "application/json"}
        if auth:
            headers["Authorization"] = "Bearer " + self.token
        with closing(http.client.HTTPConnection("127.0.0.1", self.port, timeout=3)) as conn:
            body = json.dumps(payload).encode() if payload is not None else None
            conn.request("POST" if body else "GET", "/v1/" + path, body, headers)
            response = conn.getresponse()
            self.assertEqual(response.status, expected)
            return json.loads(response.read())

    def wait_for(self, predicate):
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            if self.console.poll() is not None:
                self.fail(self.console.stdout.read().decode("utf8", "replace"))
            if predicate():
                return
            time.sleep(.05)
        self.fail("Console timed out")

    def test_interactive(self):
        with socket.socket() as unused:
            unused.bind(("127.0.0.1", 0))
            self.port = unused.getsockname()[1]
        with tempfile.TemporaryDirectory() as project:
            env = dict(os.environ, R_LIBS=os.environ["RBRIDGE_LIBRARY"])
            if os.name == "nt":
                args = [str(Path(env["RBRIDGE_RSCRIPT"]).with_name("Rterm.exe")), "--ess"]
            else:
                args = ["R", "--interactive"]
            self.console = subprocess.Popen(args + ["--vanilla", "--quiet"], cwd=project,
                env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            try:
                code = f'''library(RBridge)
bridge_listen({self.port}, backend="external")
writeLines(bridge_chat_status()$token_file, "ready")
bridge_talk("第一问", timeout=15)
/paste
line1
line2
/send
/clear
第三问
/exit
print(bridge_chat_status()$running)
bridge_chat_stop()
print(bridge_chat_status()$running)
quit("no")
'''
                ready = Path(project) / "ready"
                self.console.stdin.write(code.encode())
                self.console.stdin.flush()
                self.wait_for(lambda: ready.is_file() and ready.stat().st_size)
                key = Path(ready.read_text(encoding="utf8").strip())
                self.token = key.read_text().strip()
                self.exchange("status", expected=401, auth=False)
                self.assertEqual(self.exchange("status")["backend"], "external")
                history = []
                for index, question in enumerate(["第一问", "line1\nline2", "第三问"]):
                    self.wait_for(lambda: self.exchange("next")["pending"])
                    turn = self.exchange("next")
                    self.assertEqual(turn["text"], question)
                    self.assertEqual(turn["history"], history if index < 2 else [])
                    self.exchange("reply", {"id": "stale", "text": "wrong"}, 409)
                    # Response-only credentials may no longer create turns.
                    self.exchange("turn", {"text": "busy"}, 403)
                    self.exchange("stop", {}, 403)
                    answer = f"答复{index}"
                    body = {"id": turn["id"], "text": answer}
                    self.exchange("reply", body)
                    self.exchange("reply", body, 409)
                    history.append({"user": question, "assistant": answer})
                output = self.console.communicate(timeout=12)[0].decode("utf8", "replace")
                self.assertEqual(self.console.returncode, 0, output)
                for message in ["AI > 答复0", "AI > 答复1", "AI > 答复2", "[1] TRUE", "[1] FALSE"]:
                    self.assertIn(message, output)
                self.assertFalse(key.exists())
                with socket.socket() as probe:
                    self.assertNotEqual(probe.connect_ex(("127.0.0.1", self.port)), 0)
            finally:
                if self.console.poll() is None:
                    self.console.kill()
                    self.console.communicate()


if __name__ == "__main__":
    unittest.main(verbosity=2)
