"""Real local R client, multiple independent command processes and HTTP credentials."""
import importlib.util
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import unittest

library = Path(os.environ["RBRIDGE_LIBRARY"]).resolve()
spec = importlib.util.spec_from_file_location("server", library / "RBridge/python/talk_server.py")
server = importlib.util.module_from_spec(spec)
spec.loader.exec_module(server)


class MultiTests(unittest.TestCase):
    def test_exclusive_port(self):
        with server.LoopbackServer(("127.0.0.1", 0), server.Handler) as active:
            with self.assertRaises(OSError):
                with server.LoopbackServer(active.server_address, server.Handler):
                    self.fail("Second listener on the same port")

    def test_delivery(self):
        chat = server.Conversation("external", Path.cwd(), "legacy")
        agents = {}
        for name in ("one", "two"):
            data = {"name": name, "backend": "external"}
            status, info = chat.route("POST", "/v1/register", data)
            self.assertEqual(status, 201)
            self.assertEqual(chat.route("POST", "/v1/register", data)[0], 409)
            agents[name] = chat.authenticate(("Bearer " + info["token"]).encode())
            self.assertIsNotNone(agents[name])
        first, second = agents.values()
        self.assertIsNot(first, second)
        self.assertIsNone(chat.authenticate(b"Bearer invalid"))
        for agent in agents.values():
            self.assertEqual(agent.status()["status"], "offline")
            chat.route("POST", "/v1/heartbeat", {}, agent)
            self.assertEqual(agent.status()["status"], "online")
            self.assertEqual(chat.route("POST", "/v1/reset", {}, agent)[0], 403)
        status, turn = chat.route("POST", "/v1/turn", {"text": "private", "agents": ["one"]})
        self.assertEqual(status, 202)
        self.assertEqual(chat.route("POST", "/v1/turn", {"text": "busy"})[0], 409)
        self.assertFalse(chat.route("GET", "/v1/next", {}, second)[1]["pending"])
        body = {"id": turn["id"], "text": "first"}
        self.assertEqual(chat.route("POST", "/v1/reply", body, second)[0], 409)
        self.assertEqual(chat.route("POST", "/v1/reply", body, first)[0], 200)
        self.assertEqual(chat.route("POST", "/v1/reply", body, first)[0], 409)
        status, turn = chat.route("POST", "/v1/turn", {"text": "both", "agents": ["all"]})
        self.assertEqual(turn["agents"], ["one", "two"])
        self.assertEqual(chat.route("POST", "/v1/reply", body, first)[0], 409)
        for name, agent in agents.items():
            delivery = chat.route("GET", "/v1/next", {}, agent)[1]
            self.assertTrue(delivery["pending"])
            self.assertEqual(len(delivery["history"]), int(name == "one"))
            self.assertEqual(chat.route("POST", "/v1/reply", dict(id=turn["id"], text=name), agent)[0], 200)
        for name in agents:
            self.assertEqual(chat.route("GET", "/v1/turn", dict(id=turn["id"], agent=name))[1]["delta"], name)
        chat.reset()
        self.assertFalse(first.history)
        second.last_seen -= 20
        self.assertEqual(second.status()["status"], "offline")
        self.assertEqual(chat.route("POST", "/v1/turn", {"text": "ping", "agents": ["two"]})[0], 409)
        self.assertEqual(chat.route("POST", "/v1/turn", {"text": "ping", "agents": ["all"]})[1]["agents"], ["one"])

    def test_processes(self):
        with socket.socket() as unused:
            unused.bind(("127.0.0.1", 0))
            port = unused.getsockname()[1]
        with tempfile.TemporaryDirectory() as scratch:
            folder = Path(scratch)
            worker = folder / "agent stub.py"
            worker.write_text('''import sys,time
prompt = sys.stdin.buffer.read().decode()
name = sys.argv[1]
if name == "alpha" and "chain-start" in prompt:
    answer = "done" if "R succeeded." in prompt else "```r" + chr(10) + "scores <- scores + 5L" + chr(10) + "```"
    sys.stdout.buffer.write(answer.encode())
    sys.exit(0)
if name == "beta":
    if "failure" in prompt:
        sys.exit(1)
    time.sleep(6 if "slow" in prompt else .3)
sys.stdout.buffer.write((name+"|"+prompt).encode())
''', encoding="utf8")
            runner = folder / "test.R"
            runner.write_text('''library(RBridge)
stopifnot(is.null(bridge_duo("/exit", chat=FALSE, port=as.integer(Sys.getenv("CHAT_PORT")))))
stopifnot(!bridge_chat_status()$running)
bridge_listen(as.integer(Sys.getenv("CHAT_PORT")), backend="external")
stopifnot(inherits(try(bridge_duo("ignore",chat=FALSE),silent=TRUE),"try-error"))
stopifnot(bridge_chat_status()$running)
agent_files <- lapply(c("alpha","beta"),function(name)
    bridge_register(name, command=Sys.getenv("PY"), args=c("-I","-B",Sys.getenv("STUB"),name)))
stopifnot(all(bridge_agents()$status=="online"),nrow(bridge_agents())==2)
both <- bridge_talk("你好", agent=c("alpha","beta"), chat=FALSE,timeout=12)
stopifnot(identical(names(both),c("alpha","beta")),all(grepl("你好",both)))
mock <- local({
  inputs <- c("@alpha private", "@beta isolated", "/share @alpha check", "/clear", "@all fresh", "/exit")
  function(prompt) { input <- inputs[1]; inputs <<- inputs[-1]; input }
})
output <- capture.output(last <- RBridge:::.talk_loop(RBridge:::.rb_registry$chat,NULL,TRUE,10,read=mock))
stopifnot(!any(grepl("beta.*private",output)),any(grepl("Previous answers",output)),
          any(grepl("beta[|]User: isolated",output)),all(grepl("fresh",last)),!any(grepl("private|isolated",last)))
scores <- 1L
read_auto <- local({
  inputs <- c("/auto", "AUTO", "@all skip", "/share @beta skip", "@beta skip",
              "chain-start", "/manual", "chain-start", "n", "/exit")
  function(prompt) { stopifnot(length(inputs)>0); input <- inputs[1]; inputs <<- inputs[-1]; input }
})
log_lines <- capture.output(RBridge:::.talk_loop(RBridge:::.rb_registry$chat,NULL,TRUE,10,
                          agent="alpha",read=read_auto,execute=TRUE))
stopifnot(scores==6L, sum(grepl("pinned",log_lines))==3L,any(grepl("Skipped",log_lines)),
          any(grepl("done",log_lines)))
partial <- bridge_talk("failure",agent="all",chat=FALSE,timeout=10)
stopifnot(!is.na(partial["alpha"]),is.na(partial["beta"]))
slow <- bridge_talk("slow",agent="all",chat=FALSE,timeout=2.5)
stopifnot(!is.na(slow["alpha"]),is.na(slow["beta"]))
again <- bridge_talk("recovered",agent="beta",chat=FALSE,timeout=3)
stopifnot(grepl("recovered",again))
bridge_chat_stop()
stopifnot(!bridge_chat_status()$running, !any(file.exists(vapply(agent_files,function(item)item$token_file,""))))
cat("PASS")
''', encoding="utf8")
            env = dict(os.environ, CHAT_PORT=str(port), PY=sys.executable, STUB=str(worker), R_LIBS=str(library))
            process = subprocess.run([env["RBRIDGE_RSCRIPT"], "--vanilla", str(runner)],
                cwd=folder, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=45)
            self.assertEqual(process.returncode, 0, process.stdout.decode("utf8", "replace"))
            self.assertIn(b"PASS", process.stdout)


if __name__ == "__main__":
    unittest.main(verbosity=2)
