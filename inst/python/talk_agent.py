"""Connect a trusted, non-interactive UTF-8 stdin/stdout command to RBridge."""
import argparse
from http.client import HTTPConnection
import json
import os
from pathlib import Path
import subprocess
import sys


def request(port, token, route, body=None):
    conn = HTTPConnection("127.0.0.1", port, timeout=4)
    try:
        headers = {"Content-Type": "application/json", "Authorization": "Bearer " + token}
        data = json.dumps(body, ensure_ascii=False).encode() if body is not None else None
        conn.request("POST" if body is not None else "GET", "/v1/" + route, data, headers)
        response = conn.getresponse()
        if response.status == 409 and route == "reply":
            return {}  # The user cancelled or cleared the previous turn.
        if response.status != 200:
            raise RuntimeError("Agent connection closed")
        return json.loads(response.read())
    finally:
        conn.close()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("port", type=int)
    parser.add_argument("token_file", type=Path)
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    if not args.command:
        parser.error("Provide a command to read a prompt and print one response.")
    token = args.token_file.read_text(encoding="utf8").strip()
    import time
    env = {key: value for key, value in os.environ.items() if not key.startswith("RBRIDGE_")}
    while True:
        message = request(args.port, token, "next")
        if not message["pending"]:
            time.sleep(.4)
            continue
        # User text always travels over stdin, never through a command line or shell.
        lines = [message["instructions"]] if message["instructions"] else []
        for pair in message["history"]:
            lines.extend(["User: " + pair["user"], "Assistant: " + pair["assistant"]])
        lines.append("User: " + message["text"])
        body = {"id": message["id"], "failed": True}
        try:
            command = subprocess.Popen(args.command, stdin=subprocess.PIPE,
                env=env, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
            payload = ("\n".join(lines) + "\n").encode()
            try:
                while True:
                    try:
                        output, _ = command.communicate(payload, timeout=1)
                        break
                    except subprocess.TimeoutExpired:
                        payload = None
                        # A cancelled or superseded request should not block the next turn.
                        if request(args.port, token, "next").get("id") != message["id"]:
                            command.kill()
                            output, _ = command.communicate()
                            break
            finally:
                if command.poll() is None:
                    command.kill()
                    command.wait()
            if command.returncode != 0:
                raise subprocess.CalledProcessError(command.returncode, args.command)
            reply = output.decode("utf-8-sig").strip()
            candidate = {"id": message["id"], "text": reply}
            if reply and "\0" not in reply and len(json.dumps(candidate, ensure_ascii=False).encode()) <= 262144:
                body = candidate
        except (OSError, subprocess.SubprocessError, UnicodeError):
            pass
        request(args.port, token, "reply", body)


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError):
        sys.exit(1)
