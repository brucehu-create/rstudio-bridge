"""Run against a fresh installation with RBRIDGE_LIBRARY set to its library directory."""
import http.client
import importlib.util
import json
import os
from pathlib import Path
import platform
import socket
import statistics
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch


library = Path(os.environ["RBRIDGE_LIBRARY"]).resolve()
client_file = library / "RBridge" / "python" / "rbridge_client.py"
daemon = library / "RBridge" / "exec" / "daemon.R"
rscript = os.environ.get("RBRIDGE_RSCRIPT", "Rscript")
spec = importlib.util.spec_from_file_location("rbridge_client", client_file)
client = importlib.util.module_from_spec(spec)
spec.loader.exec_module(client)


def start_server(project, interactive_script=None):
    with socket.socket() as selection:
        selection.bind(("127.0.0.1", 0))
        port = selection.getsockname()[1]
    env = os.environ.copy()
    env.pop("RBRIDGE_TOKEN_FILE", None)
    env.pop("RBRIDGE_URL", None)
    env["R_LIBS"] = str(library)
    server = subprocess.Popen([rscript, "--vanilla", str(interactive_script or daemon), str(project), str(port),
                               str(library)], cwd=project, env=env, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT)
    token_file = project / ".rbridge" / f"port-{port}" / "token"
    deadline = time.monotonic() + 20
    while time.monotonic() < deadline:
        if server.poll() is not None:
            raise RuntimeError(server.communicate()[0].decode("utf-8", "replace"))
        if token_file.exists() and token_file.stat().st_size:
            return server, port, token_file
        time.sleep(0.05)
    server.kill()
    raise RuntimeError(server.communicate()[0].decode("utf-8", "replace"))


class BridgeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.scratch = tempfile.TemporaryDirectory(prefix="RBridge regression ")
        cls.project = Path(cls.scratch.name).resolve() / "项目目录"
        cls.project.mkdir()
        cls.sentinel = cls.project / ".Rprofile"
        cls.original = b"stop('Do not load user profiles')\r\n\r\n"
        cls.sentinel.write_bytes(cls.original)
        cls.proc, cls.port, cls.token_file = start_server(cls.project)
        cls.url = "http://127.0.0.1:" + str(cls.port)
        cls.bridge = client.RBridge(cls.url, project=cls.project, timeout=30, client="regression")
        cls.info = cls.bridge.session()
        print("R", cls.info["r_version"], "package", cls.info["version"], "Python",
              platform.python_version(), flush=True)

    @classmethod
    def tearDownClass(cls):
        try:
            for job in cls.bridge.get("/jobs"):
                if job["status"] == "running":
                    cls.bridge.cancel(job["job_id"])
            cls.bridge.post("/shutdown", {})
            cls.proc.wait(timeout=8)
            if cls.proc.returncode != 0:
                raise AssertionError(f"Unexpected R process exit {cls.proc.returncode}")
            if cls.token_file.exists() or cls.sentinel.read_bytes() != cls.original:
                raise AssertionError("Token cleanup or profile preservation failed")
            print("Clean shutdown and .Rprofile preservation OK", flush=True)
        finally:
            if cls.proc.poll() is None:
                cls.proc.kill()
            cls.proc.communicate()
            cls.scratch.cleanup()

    def cli(self, *args, input_text=None):
        return subprocess.run([sys.executable, "-B", "-I", str(client_file), "--url", self.url,
                               "--project", str(self.project), *args], input=input_text,
                              capture_output=True, timeout=25, cwd=self.project, encoding="utf-8")

    def test_01_session(self):
        self.assertEqual(self.info["mode"], "daemon")
        self.assertEqual(self.bridge.get("/ping"), "pong")
        self.assertEqual(self.bridge.get("/objects"), [])
        self.assertTrue(self.info["has_jobs"])
        self.assertEqual(self.proc.pid, self.info["pid"])
        self.assertNotIn(self.token_file.read_text().strip(), str(self.info))

    def test_02_console(self):
        result = self.bridge.evaluate("sum(1:10); print(1); invisible(2); sample_count <- 12")
        self.assertEqual(result["output"], ["[1] 55", "[1] 1"])
        self.assertEqual(result["new_variables"], ["sample_count"])
        self.assertEqual(result["naming_warnings"], [])
        self.assertEqual(self.bridge.evaluate("invisible(NULL)")["output"], [])

    def test_03_console_error(self):
        record = self.bridge.evaluate("cat('开头\\n'); message('消息'); warning('警告'); "
                                      "partial_flag <- TRUE; stop('测试中止')")
        self.assertFalse(record["success"])
        self.assertEqual(record["error"], "测试中止")
        self.assertEqual(record["output"], ["开头"])
        self.assertEqual(record["messages"], ["消息"])
        self.assertEqual(record["warnings"], ["警告"])
        self.assertIn("partial_flag", record["new_variables"])
        self.assertTrue(record["partial_effects_possible"])
        self.assertTrue(self.bridge.preview("partial_flag")["value"][0])
        self.assertFalse(self.bridge.evaluate("z <- (")["success"])
        self.assertEqual(self.bridge.evaluate("10 + 1")["output"], ["[1] 11"])

    def test_04_precision(self):
        values = [0.04996, 0.05004, 0.0000123456789, 1.23e-8, 1.2345678901234567]
        self.bridge.evaluate("measures <- data.frame(value=c(" + ",".join(map(str, values)) + "))")
        table = self.bridge.preview("measures")
        self.assertEqual([row["value"] for row in table["data"]], values)
        self.assertFalse(table["truncated"])
        self.assertEqual(table["rows"], 5)
        self.assertEqual(table["colnames"], ["value"])

    def test_05_empty_table(self):
        self.bridge.evaluate("empty_table <- data.frame(value=numeric())")
        table = self.bridge.preview("empty_table")
        self.assertEqual((table["rows"], table["returned"], table["data"]), (0, 0, []))

    def test_06_columns(self):
        self.bridge.evaluate("records <- data.frame(样本=letters[1:5],score=1:5)")
        table = self.bridge.preview("records", offset=2, limit=2, columns=["样本"])
        self.assertEqual(table["data"], [{"样本": "c"}, {"样本": "d"}])
        self.assertTrue(table["truncated"])
        self.assertEqual(self.bridge.preview("records", offset=20)["data"], [])
        with self.assertRaisesRegex(client.BridgeError, "400"):
            self.bridge.preview("records", columns=["missing"])

    def test_07_attach_and_annotate(self):
        payload = {"name": "中文对象", "value": [10], "description": "初次 | 说明"}
        self.bridge.post("/attach", payload)
        self.assertEqual(self.bridge.preview("中文对象")["value"], [10])
        with self.assertRaisesRegex(client.BridgeError, "409"):
            self.bridge.post("/attach", {"name": "中文对象", "value": 21})
        self.bridge.post("/attach", {"name": "中文对象", "value": 20, "overwrite": True})
        self.assertNotIn("description", self.bridge.preview("中文对象"))
        self.bridge.post("/annotate", {"name": "中文对象", "description": "更新 | 说明"})
        record = self.bridge.preview("中文对象")
        self.assertEqual((record["description"], record["value"]), ("更新 | 说明", [20]))
        self.assertIn("更新 \\| 说明", self.bridge.get("/guide"))
        self.assertIn("中文对象", self.bridge.get("/audit"))
        self.assertNotIn("初次 | 说明", self.bridge.get("/audit"))

    def test_08_refresh(self):
        self.bridge.get("/guide")
        guide = Path(self.info["session_dir"]) / "environment_guide.md"
        original = guide.read_bytes()
        self.bridge.evaluate("cached_value <- 15")
        self.assertEqual(original, guide.read_bytes())
        self.assertIn("cached_value", self.bridge.get("/guide"))
        self.assertIn("cached_value", self.bridge.evaluate("rm(cached_value)")["removed_variables"])
        self.assertNotIn("cached_value", self.bridge.get("/guide"))

    def test_09_read_scope(self):
        with self.assertRaisesRegex(client.BridgeError, "404"):
            self.bridge.preview("letters")
        self.bridge.evaluate("makeActiveBinding('probe_binding',function() stop('not called'),.GlobalEnv)")
        try:
            details = [v for v in self.bridge.get("/objects") if v["name"] == "probe_binding"]
            self.assertEqual(details[0]["type"], "unavailable")
        finally:
            self.bridge.evaluate("rm(probe_binding)")

    def test_10_request_identity(self):
        self.bridge.evaluate("one_time <- 1", request_id="readback")
        with self.assertRaisesRegex(client.BridgeError, "409"):
            self.bridge.evaluate("one_time <- 5", request_id="readback")
        self.assertEqual(self.bridge.get("/requests/readback")["status"], "succeeded")
        self.assertEqual(self.bridge.preview("one_time")["value"], [1])
        stale = self.bridge.revision
        self.bridge.evaluate("invisible(NULL)")
        with self.assertRaisesRegex(client.BridgeError, "409"):
            self.bridge.evaluate("one_time <- 7", revision=stale)

    def test_11_session_guard(self):
        other = client.RBridge(self.url, project=self.project, expect_session="outdated")
        with self.assertRaisesRegex(client.BridgeError, "Session changed"):
            other.evaluate("stop('not evaluated')")
        with self.assertRaisesRegex(client.BridgeError, "project"):
            client.RBridge(self.url, project=self.project.parent, token_file=self.token_file).session()

    def test_12_private_local_transport(self):
        connection = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        connection.request("GET", "/session")
        response = connection.getresponse()
        self.assertEqual(response.status, 401)
        self.assertFalse(response.getheader("Access-Control-Allow-Origin"))
        response.read()
        connection.close()
        with self.assertRaises(client.BridgeError):
            client.RBridge("http://example.invalid:18765")

    def test_13_history(self):
        self.bridge.evaluate("audit_sample <- '中文'")
        self.assertIn("audit_sample", self.bridge.get("/history")["content"])
        self.assertIn("audit_sample", self.bridge.get("/code"))
        self.assertIn("audit_sample", self.bridge.get("/source"))
        audit = [json.loads(row) for row in self.bridge.get("/audit").splitlines()]
        self.assertEqual(audit[-1]["client"], "regression")
        self.assertEqual(audit[-1]["status"], "succeeded")

    def test_14_plots(self):
        reply = self.bridge.evaluate("plot(1:5); plot(5:1)", plot=True)
        self.assertTrue(reply["success"], reply)
        paths = self.bridge.save_plots(reply, self.project / "images")
        self.assertEqual(len(paths), 2)
        for image in paths:
            self.assertGreater(Path(image).stat().st_size, 1000)
        self.assertFalse((self.project / "Rplots.pdf").exists())

    def test_15_background(self):
        self.bridge.evaluate("parent_variable <- 42")
        reply = self.bridge.submit("Sys.sleep(1); cat(exists('parent_variable')); "
                                   "writeLines('job result', file.path(Sys.getenv('RBRIDGE_JOB_DIR'),'ok.txt'))")
        self.assertEqual(reply["status"], "running")
        self.assertNotEqual(reply["pid"], self.info["pid"])
        self.assertEqual(self.bridge.get("/ping"), "pong")
        self.assertEqual(self.bridge.job(reply["job_id"])["status"], "running")
        result = self.bridge.job(reply["job_id"], wait=True)
        self.assertEqual((result["status"], result["exit_code"]), ("succeeded", 0))
        self.assertIn("FALSE", result["stdout"])
        self.assertTrue((Path(result["directory"]) / "ok.txt").exists())

    def test_16_background_failure(self):
        reply = self.bridge.submit("stop('任务失败')")
        result = self.bridge.job(reply["job_id"], wait=True)
        self.assertEqual(result["status"], "failed")
        self.assertNotEqual(result["exit_code"], 0)
        self.assertIn("任务失败", result["stderr"])

    def test_17_background_cancel(self):
        reply = self.bridge.submit("Sys.sleep(30)")
        with self.assertRaisesRegex(client.BridgeError, "409"):
            self.bridge.post("/shutdown", {})
        self.assertEqual(self.bridge.cancel(reply["job_id"])["status"], "cancelled")
        self.assertEqual(self.bridge.get("/ping"), "pong")

    def test_18_cli_stdout(self):
        run = self.cli("-c", "print(sum(1:10)); sample_name <- 'abc'")
        self.assertEqual((run.returncode, run.stdout), (0, "[1] 55\n"))
        self.assertIn("new_variables: sample_name", run.stderr)
        self.assertEqual(self.cli(input_text="cat('中文测试')").stdout, "中文测试\n")
        script = self.project / "input.R"
        script.write_text("sum(1:5)", encoding="utf-8-sig")
        self.assertEqual(self.cli("-f", str(script)).stdout, "[1] 15\n")

    def test_19_cli_failure(self):
        run = self.cli("-c", "print(3);stop('运行中止')")
        self.assertEqual(run.returncode, 1)
        self.assertEqual(run.stdout, "[1] 3\n")
        self.assertIn("error: 运行中止", run.stderr)
        failed = self.cli("--token-file", str(self.project / "missing.token"), "-c", "1")
        self.assertEqual(failed.returncode, 2)

    def test_20_cli_json(self):
        result = self.cli("--json", "-c", "warning('提示');1+2")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout)["warnings"], ["提示"])

    def test_21_legacy_scalar(self):
        old = client.RBridge(self.url, legacy=True)
        with patch.object(old, "_send", return_value={"success": False, "output": "error"}):
            self.assertEqual(old.evaluate("unused")["error"], "error")
        with patch.object(old, "_send", return_value={"success": True, "output": "one"}):
            self.assertEqual(old.evaluate("unused")["output"], ["one"])
        with patch.object(old, "_send", return_value={}):
            with self.assertRaises(client.BridgeError):
                old.evaluate("unused")

    def test_22_seurat_metadata(self):
        record = self.bridge.evaluate("""
if (requireNamespace("SeuratObject",quietly=TRUE)) {
  toy_counts <- matrix(1:12, nrow=3, dimnames=list(paste0("item",1:3),paste0("col",1:4)))
  toy_object <- SeuratObject::CreateSeuratObject(toy_counts)
} else cat("no SeuratObject")
""")
        if record["output"] == ["no SeuratObject"]:
            self.skipTest("SeuratObject is optional")
        self.assertTrue(record["success"], record)
        info = self.bridge.preview("toy_object")
        self.assertEqual((info["features"], info["cells"]), (3, 4))
        self.assertIn("RNA", info["assays"])
        self.assertIn("counts", info["layers"]["RNA"])
        self.assertIn("meta_cols", info)
        self.assertEqual(info["reductions"], [])

    def test_23_automatic_plot(self):
        reply = self.bridge.evaluate("plot(1:3)")
        self.assertTrue(reply["success"], reply)
        self.assertEqual(len(reply["plots"]), 1)
        self.assertFalse((self.project / "Rplots.pdf").exists())
        self.assertEqual(self.bridge.evaluate("1 + 2")["plots"], [])

    def test_24_shared_workspace(self):
        # The host session has its own data before a client connects.
        script = self.project / "shared.R"
        script.write_text("""
library(RBridge)
existing_values <- c(10, 17, 28)
local({
  args <- commandArgs(trailingOnly=TRUE)
  start_bridge(port=as.integer(args[[2L]]), open_source=FALSE)
  on.exit(stop_bridge())
  deadline <- Sys.time() + 30
  while (!file.exists("done.flag") && Sys.time() < deadline) httpuv::service(50L)
  stopifnot(identical(existing_values, c(10,17,28)), identical(result_total, 55))
  writeLines(as.character(result_total), "shared-result.txt")
})
""", encoding="utf-8")
        proc, port, token = start_server(self.project, script)
        try:
            bridge = client.RBridge("http://127.0.0.1:" + str(port), project=self.project)
            self.assertEqual(bridge.session()["mode"], "session")
            self.assertEqual(bridge.preview("existing_values")["value"], [10, 17, 28])
            reply = bridge.evaluate("result_total <- sum(existing_values); result_total")
            self.assertEqual(reply["output"], ["[1] 55"])
            self.assertIn("result_total", reply["new_variables"])
            (self.project / "done.flag").touch()
            proc.wait(timeout=8)
            self.assertEqual(proc.returncode, 0, proc.communicate()[0])
            self.assertEqual((self.project / "shared-result.txt").read_text().strip(), "55")
            self.assertFalse(token.exists())
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.communicate()

    def test_25_latency(self):
        self.bridge.evaluate("invisible(list2env(setNames(as.list(seq_len(2000)),"
                             "sprintf('object_%05d',seq_len(2000))), envir=.GlobalEnv))")
        samples = []
        connection = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        try:
            for trial in range(19):
                begin = time.perf_counter()
                connection.request("POST", "/eval", json.dumps({"code": "invisible(NULL)"}),
                                   {"X-Token": self.bridge.token, "Content-Type": "application/json",
                                    "X-Bridge-Session": self.info["session_id"]})
                reply = json.loads(connection.getresponse().read())
                self.assertTrue(reply["success"])
                samples.append((time.perf_counter() - begin)*1000)
        finally:
            connection.close()
        print("2000 additional bindings, median ms (15 calls after 4 warmups)",
              round(statistics.median(samples[4:]), 2), flush=True)

if __name__ == "__main__":
    unittest.main(verbosity=2)
