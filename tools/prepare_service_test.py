#!/usr/bin/env python3
"""The prepare service without a phone, a Mojang account or 700 MB of files.

A stub answers as Mojang's services do, and a two-line script stands in for `horizon-prepare`, so
what is tested here is the service itself: the gate (no token, a token that owns nothing, a token
that owns the game), the per-player cache (a second request does not prepare again), the zip it
serves, and that no token reaches the log.
"""
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request
import zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
OWNED = "0123456789abcdef0123456789abcdef"
failures = []


def check(name, condition, detail=""):
    print(("PASS  " if condition else "FAIL  ") + name + (f"  ({detail})" if detail and not condition else ""))
    if not condition:
        failures.append(name)


class Stub(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.headers.get("Authorization") != "Bearer good":
            self.send_error(401)
            return
        if self.path == "/entitlements/mcstore":
            body = {"items": [{"name": "product_minecraft"}, {"name": "game_minecraft"}]}
        elif self.path == "/minecraft/profile":
            body = {"id": OWNED, "name": "Tester"}
        else:
            self.send_error(404)
            return
        data = json.dumps(body).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def post(port, token):
    request = urllib.request.Request(f"http://127.0.0.1:{port}/prepare", method="POST", data=b"{}")
    if token:
        request.add_header("Authorization", f"Bearer {token}")
    try:
        with urllib.request.urlopen(request, timeout=120) as response:
            return response.status, response.read()
    except urllib.error.HTTPError as error:
        return error.code, error.read()


def wait_for(port, seconds=20):
    deadline = time.time() + seconds
    while time.time() < deadline:
        try:
            with urllib.request.urlopen(f"http://127.0.0.1:{port}/health", timeout=2):
                return True
        except Exception:
            time.sleep(0.2)
    return False


def main():
    work = tempfile.mkdtemp(prefix="izon-prepare-service-")
    counter = os.path.join(work, "prepares")
    fake = os.path.join(work, "fake-prepare")
    with open(fake, "w") as handle:
        handle.write(f"#!/bin/sh\nmkdir -p \"$3\"\necho '{{}}' > \"$3/horizon-resources.json\"\n"
                     f"echo one >> {counter}\n")
    os.chmod(fake, 0o755)

    stub = ThreadingHTTPServer(("127.0.0.1", 0), Stub)
    threading.Thread(target=stub.serve_forever, daemon=True).start()

    with open(os.path.join(work, "service.log"), "w") as log:
        service = subprocess.Popen(
            [sys.executable, os.path.join(HERE, "prepare_service.py"),
             "--port", "0", "--cache", os.path.join(work, "cache"),
             "--api-base", f"http://127.0.0.1:{stub.server_address[1]}",
             "--prepare-cmd", f"{fake} {{minecraft}} {{server}} {{out}} {{root}}",
             "--check-cmd", "true {out} {root}",
             "--fetch-cmd", "true {minecraft} {server}"],
            stdout=log, stderr=subprocess.STDOUT)
    try:
        port = None
        for _ in range(100):
            text = open(os.path.join(work, "service.log")).read()
            for line in text.splitlines():
                if "prepare service on " in line:
                    port = int(line.rsplit(":", 1)[1].split(",")[0])
                    break
            if port:
                break
            time.sleep(0.2)
        check("the service starts", port is not None, "no port line in its log")
        if not port:
            return 1
        check("it reports healthy", wait_for(port))

        status, body = post(port, "")
        check("no token is refused", status == 401, f"{status} {body[:80]!r}")

        status, body = post(port, "stolen")
        check("a token that owns nothing is refused", status == 403, f"{status} {body[:80]!r}")

        status, body = post(port, "good")
        check("the owner is served", status == 200, f"{status} {body[:80]!r}")
        archive = os.path.join(work, "served.zip")
        open(archive, "wb").write(body)
        names = zipfile.ZipFile(archive).namelist()
        check("the zip holds the resources", "horizon-resources.json" in names, str(names[:5]))

        status, body = post(port, "good")
        check("a second request is served from the cache", status == 200 and len(body) == os.path.getsize(archive),
              f"{status} {len(body)}")
        check("it prepared once", open(counter).read().count("one") == 1,
              open(counter).read().strip())

        log_text = open(os.path.join(work, "service.log")).read()
        check("the log names the profile", "Tester" in log_text, log_text[-200:])
        check("no token is logged", "good" not in log_text.replace("Tester", "").replace("goods", ""),
              log_text[-200:])
    finally:
        service.terminate()
        stub.shutdown()
    print()
    if failures:
        print(f"{len(failures)} failed: {', '.join(failures)}")
        return 1
    print("the prepare service: all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
