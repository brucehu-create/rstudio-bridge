"""RBridge local CLI and Python SDK. No third-party modules required."""

import argparse
import http.client
import json
import os
from pathlib import Path
import re
import sys
import time
from urllib.parse import quote, urlencode, urlsplit
import uuid


class BridgeError(Exception):
    """The request was rejected or its result could not be determined."""


def lines(value):
    """Tolerate scalar fields from old R bridges."""
    if value is None:
        return []
    return value if isinstance(value, list) else [value]


class RBridge:
    """A loopback connection pinned to a specific R session after the handshake."""

    def __init__(self, url="http://127.0.0.1:18765", *, project=None, token_file=None,
                 timeout=600, client="python", expect_session=None, legacy=False):
        address = urlsplit(url)
        if (address.scheme != "http" or address.hostname not in ("127.0.0.1", "localhost")
                or address.username is not None or address.password is not None
                or address.query or address.fragment or address.path not in ("", "/")):
            raise BridgeError("Use a loopback URL. For a remote project, use a local SSH tunnel.")
        self.port = address.port or 80
        self.client = client
        self.timeout = timeout
        self.legacy = legacy
        self.expected = expect_session
        self.session_id = None
        self.revision = None
        self.project = Path(project).resolve() if project else None
        self.token = None
        if legacy and expect_session:
            raise BridgeError("A legacy server cannot validate a session id.")
        if token_file is None and not legacy:
            token_file = ((self.project or Path.cwd()) / ".rbridge"
                          / ("port-" + str(self.port)) / "token")
        if token_file is not None:
            self.token = Path(token_file).read_text(encoding="utf-8-sig").strip()
            if not self.token:
                raise BridgeError("Empty token file")
        if timeout <= 0 or not re.fullmatch(r"[a-zA-Z0-9_.-]{1,64}", client):
            raise BridgeError("Invalid timeout or client label")

    def _send(self, path, payload=None, *, request_id=None, revision=None):
        headers = {"Connection": "close"}
        if self.token:
            headers["X-Token"] = self.token
        if self.session_id:
            headers["X-Bridge-Session"] = self.session_id
        if request_id:
            headers["X-Request-Id"] = request_id
        if revision is not None:
            headers["X-Bridge-Revision"] = str(revision)
        body = None
        if payload is not None:
            headers["X-Bridge-Client"] = self.client
            headers["Content-Type"] = "application/json"
            body = json.dumps(payload, ensure_ascii=False, allow_nan=False).encode("utf-8")
        connection = http.client.HTTPConnection("127.0.0.1", self.port, timeout=self.timeout)
        try:
            connection.request("POST" if body is not None else "GET", path, body, headers)
            response = connection.getresponse()
            raw = response.read()
            media = response.getheader("Content-Type", "").split(";")[0].lower()
            if not 200 <= response.status < 300:
                message = raw.decode("utf-8", "replace")[:2048]
                try:
                    message = json.loads(message).get("error", message)
                except (ValueError, AttributeError):
                    pass
                raise BridgeError(f"HTTP {response.status} {message}")
            if media == "image/png":
                return raw
            if media == "application/json" or payload is not None:
                return json.loads(raw.decode("utf-8"))
            return raw.decode("utf-8")
        except (OSError, http.client.HTTPException, UnicodeError, json.JSONDecodeError) as exc:
            if payload is not None:
                raise BridgeError(f"Outcome unknown for {request_id}. Do not retry automatically. "
                                  f"Check --request {request_id}. {exc}") from exc
            raise BridgeError(f"Connection or response error: {exc}") from exc
        finally:
            connection.close()

    def session(self):
        if self.legacy:
            raise BridgeError("Legacy mode only supports synchronous evaluation.")
        info = self._send("/session")
        if not isinstance(info, dict) or not info.get("session_id"):
            raise BridgeError("Invalid session response")
        if (self.expected or self.session_id) and info["session_id"] != (self.expected or self.session_id):
            raise BridgeError("Session changed. Review its identity before continuing.")
        if self.project and Path(info["project"]).resolve() != self.project:
            raise BridgeError("The server project differs from --project")
        self.session_id = info["session_id"]
        self.revision = info["revision"]
        return info

    def get(self, path):
        if self.legacy:
            raise BridgeError("Legacy mode only supports synchronous evaluation.")
        if path == "/session":
            return self.session()
        if self.session_id is None:
            self.session()
        return self._send(path)

    def post(self, path, payload, *, request_id=None, revision=None):
        if self.legacy and path != "/eval":
            raise BridgeError("Legacy mode only supports synchronous evaluation.")
        if self.session_id is None and not self.legacy:
            self.session()
        request_id = request_id or uuid.uuid4().hex
        if not re.fullmatch(r"[a-zA-Z0-9_.-]{1,80}", request_id):
            raise BridgeError("Invalid request id")
        reply = self._send(path, payload, request_id=request_id, revision=revision)
        if not isinstance(reply, dict) or not isinstance(reply.get("success"), bool):
            raise BridgeError(f"Missing execution status for {request_id}. Verify before retrying.")
        if not self.legacy and reply.get("request_id") != request_id:
            raise BridgeError(f"Request id mismatch for {request_id}")
        if not reply["success"] and not reply.get("error"):
            reply["error"] = "\n".join(map(str, lines(reply.get("output")))) or "R evaluation failed"
            reply["output"] = []
        for field in ("output", "warnings", "messages", "new_variables", "naming_warnings"):
            if field in reply:
                reply[field] = lines(reply[field])
        self.revision = reply.get("revision")
        return reply

    def evaluate(self, code, *, plot=False, **options):
        return self.post("/eval", {"code": code, "plot": plot}, **options)

    def preview(self, name, *, offset=0, limit=1000, columns=None):
        query = urlencode({"offset": offset, "limit": limit, "column": columns or []}, doseq=True)
        return self.get("/data/" + quote(name, safe="") + "?" + query)

    def submit(self, code, **options):
        return self.post("/jobs", {"code": code}, **options)

    def job(self, job_id, wait=False):
        deadline = time.monotonic() + self.timeout
        while True:
            status = self.get("/jobs/" + quote(job_id, safe=""))
            if not wait or status["status"] != "running":
                return status
            if time.monotonic() >= deadline:
                raise BridgeError(f"Job {job_id} may still be running. Check --job {job_id}.")
            time.sleep(0.25)

    def cancel(self, job_id, **options):
        return self.post("/jobs/" + quote(job_id, safe="") + "/cancel", {}, **options)

    def save_plots(self, reply, directory):
        folder = Path(directory)
        folder.mkdir(parents=True, exist_ok=True)
        saved = []
        for name in reply.get("plots", []):
            if not re.fullmatch(r"[0-9a-f]{24}-[0-9]+\.png", name):
                raise BridgeError("Invalid plot identifier")
            image = self.get("/plots/" + name)
            if not isinstance(image, bytes) or not image.startswith(b"\x89PNG\r\n\x1a\n"):
                raise BridgeError("Invalid PNG response")
            with (folder / name).open("xb") as handle:
                handle.write(image)
            saved.append(str(folder / name))
        return saved


def parser():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--url", default=os.environ.get("RBRIDGE_URL"))
    ap.add_argument("--daemon", action="store_true", help="Use standalone port 18768")
    ap.add_argument("--project", help="Local R project used to find credentials and check identity")
    ap.add_argument("--token-file", help="Explicit token path for this endpoint")
    ap.add_argument("--client", default="python")
    ap.add_argument("--timeout", type=float, default=600.0)
    ap.add_argument("--expect-session")
    ap.add_argument("--if-revision", type=int)
    ap.add_argument("--request-id")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--legacy", action="store_true", help="Old local /eval only, requires --url")
    action = ap.add_mutually_exclusive_group()
    action.add_argument("-c", "--code")
    action.add_argument("-f", "--file")
    for flag in ("session", "objects", "guide", "history", "audit", "jobs", "stop"):
        action.add_argument("--" + flag, action="store_true")
    for flag in ("job", "cancel", "request", "data", "attach", "annotate"):
        action.add_argument("--" + flag)
    ap.add_argument("--value", help="JSON for --attach")
    ap.add_argument("--description")
    ap.add_argument("--overwrite", action="store_true")
    ap.add_argument("--column", action="append")
    ap.add_argument("--offset", type=int, default=0)
    ap.add_argument("--limit", type=int, default=1000)
    ap.add_argument("--plot-dir", help="Capture plots and save PNG files here")
    ap.add_argument("--submit", action="store_true", help="Run code in a new R process")
    ap.add_argument("--wait", action="store_true", help="Wait for --submit or --job")
    return ap


def dispatch(args):
    if args.legacy and not args.url:
        raise BridgeError("--legacy requires an explicit loopback --url")
    if args.wait and not (args.submit or args.job):
        raise BridgeError("--wait requires --submit or --job")
    if args.submit and args.plot_dir:
        raise BridgeError("For background plots, write files in the R script.")
    url = args.url or "http://127.0.0.1:" + ("18768" if args.daemon else "18765")
    bridge = RBridge(url, token_file=args.token_file, project=args.project, timeout=args.timeout,
                     client=args.client, expect_session=args.expect_session, legacy=args.legacy)
    options = {"request_id": args.request_id, "revision": args.if_revision}
    for key in ("session", "objects", "guide", "history", "audit", "jobs"):
        if getattr(args, key):
            return bridge.get("/" + key)
    if args.request:
        return bridge.get("/requests/" + quote(args.request, safe=""))
    if args.data:
        return bridge.preview(args.data, columns=args.column, offset=args.offset, limit=args.limit)
    if args.attach or args.annotate:
        body = {"name": args.attach or args.annotate}
        if args.description is not None:
            body["description"] = args.description
        if args.attach:
            if args.value is None:
                raise BridgeError("--attach requires --value")
            body.update(value=json.loads(args.value), overwrite=args.overwrite)
        return bridge.post("/attach" if args.attach else "/annotate", body, **options)
    if args.job:
        return bridge.job(args.job, wait=args.wait)
    if args.cancel:
        return bridge.cancel(args.cancel, **options)
    if args.stop:
        return bridge.post("/shutdown", {}, **options)
    if args.file:
        code = Path(args.file).read_text(encoding="utf-8-sig")
    elif args.code is not None:
        code = args.code
    elif not sys.stdin.isatty():
        code = sys.stdin.buffer.read().decode("utf-8-sig")
    else:
        return bridge.session()
    if args.submit:
        reply = bridge.submit(code, **options)
        if args.wait and reply["success"]:
            return bridge.job(reply["job_id"], wait=True)
        return reply
    reply = bridge.evaluate(code, plot=bool(args.plot_dir), **options)
    if args.plot_dir and reply.get("plots"):
        reply["saved_plots"] = bridge.save_plots(reply, args.plot_dir)
    return reply


def main():
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8", errors="replace")
    args = parser().parse_args()
    try:
        reply = dispatch(args)
    except (BridgeError, OSError, ValueError) as exc:
        if args.json:
            print(json.dumps({"success": False, "error": str(exc)}, ensure_ascii=False))
        else:
            print(f"RBridge: {exc}", file=sys.stderr)
        return 2
    if args.json:
        print(json.dumps(reply, ensure_ascii=False))
    elif isinstance(reply, str):
        print(reply)
    elif isinstance(reply, dict) and "output" in reply:
        for line in reply.get("output", []):
            print(line)
        for field in ("messages", "warnings", "naming_warnings", "saved_plots"):
            for line in reply.get(field, []):
                print(f"{field}: {line}", file=sys.stderr)
        if reply.get("new_variables"):
            print("new_variables: " + ", ".join(reply["new_variables"]), file=sys.stderr)
        if reply.get("plots") and not reply.get("saved_plots"):
            print("plots: " + ", ".join(reply["plots"]), file=sys.stderr)
        if reply.get("error"):
            print("error: " + reply["error"], file=sys.stderr)
        if reply.get("partial_effects_possible"):
            print("The workspace may have changed. Check --objects before retrying.", file=sys.stderr)
        if reply.get("audit_error"):
            print("audit warning: " + reply["audit_error"], file=sys.stderr)
    else:
        print(json.dumps(reply, ensure_ascii=False, indent=2))
    if isinstance(reply, dict) and (reply.get("success") is False or
                                    reply.get("status") == "failed" or
                                    (reply.get("status") == "cancelled" and not args.cancel)):
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
