#!/usr/bin/env python3
"""The prepare service without a phone, a Mojang account or 700 MB of files.

A stub answers as Mojang's services do, and two-line scripts stand in for the download and for
`horizon-prepare` (which takes three seconds, so the queue can be watched), so what is tested here
is the service itself: the gate (no token, a token that owns nothing, a token that owns the game),
the shared download (one set of Mojang files for every player), the job a player waits on and the
number ahead of them, the queue that turns the next player away with 429, the per-player cache, the
zip it serves, the eviction when the cache passes its size, and that no token reaches the log.
"""
import http.client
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
OTHER = "fedcba9876543210fedcba9876543210"
THIRD = "aaaabbbbccccddddaaaabbbbccccdddd"
FOURTH = "ddddaaaabbbbccccddddaaaabbbbcccc"
FIFTH = "ccccddddaaaabbbbccccddddaaaabbbb"
OWNERS = {
    "Bearer good": (OWNED, "Tester"),
    "Bearer other": (OTHER, "Second"),
    "Bearer third": (THIRD, "Third"),
    "Bearer fourth": (FOURTH, "Fourth"),
    "Bearer fifth": (FIFTH, "Fifth"),
}
failures = []


def check(name, condition, detail=""):
    print(("PASS  " if condition else "FAIL  ") + name + (f"  ({detail})" if detail and not condition else ""))
    if not condition:
        failures.append(name)


class Stub(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        token = self.headers.get("Authorization", "")
        owners = OWNERS
        if token not in owners:
            self.send_error(401)
            return
        if self.path == "/entitlements/mcstore":
            body = {"items": [{"name": "product_minecraft"}, {"name": "game_minecraft"}]}
        elif self.path == "/minecraft/profile":
            body = {"id": owners[token][0], "name": owners[token][1]}
        else:
            self.send_error(404)
            return
        data = json.dumps(body).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def request(port, path, token=None, method="GET"):
    connection = http.client.HTTPConnection("127.0.0.1", port, timeout=120)
    headers = {"Authorization": f"Bearer {token}"} if token else {}
    connection.request(method, path, headers=headers)
    response = connection.getresponse()
    body = response.read()
    status, header = response.status, dict(response.getheaders())
    connection.close()
    return status, body, header


def submit(port, token):
    status, body, header = request(port, "/prepare", token, "POST")
    return status, (json.loads(body) if body[:1] == b"{" else body), header


def job(port, job_id):
    status, body, _ = request(port, f"/job/{job_id}")
    return json.loads(body) if status == 200 else {"state": f"http {status}"}


def until_ready(port, job_id, seconds=90):
    deadline = time.time() + seconds
    while time.time() < deadline:
        state = job(port, job_id)
        if state.get("state") in ("ready", "failed"):
            return state
        time.sleep(0.3)
    return {"state": "timeout"}


def download(port, job_id, path):
    status, body, header = request(port, f"/job/{job_id}/zip")
    open(path, "wb").write(body)
    return status, len(body), header


def wait_for(port, seconds=20):
    deadline = time.time() + seconds
    while time.time() < deadline:
        try:
            with urllib.request.urlopen(f"http://127.0.0.1:{port}/health", timeout=2):
                return True
        except Exception:
            time.sleep(0.2)
    return False


def folder_size(path):
    total = 0
    for base, _, names in os.walk(path):
        for name in names:
            total += os.path.getsize(os.path.join(base, name))
    return total


def main():
    work = tempfile.mkdtemp(prefix="izon-prepare-service-")
    prepares = os.path.join(work, "prepares")
    fetches = os.path.join(work, "fetches")
    prepare = os.path.join(work, "fake-prepare")
    with open(prepare, "w") as handle:
        handle.write(f"#!/bin/sh\nsleep 3\nmkdir -p \"$3\"\n"
                     f"echo '{{}}' > \"$3/horizon-resources.json\"\n"
                     f"head -c 1048576 /dev/zero > \"$3/filler.bin\"\n"
                     f"echo \"$3\" >> {prepares}\n")
    os.chmod(prepare, 0o755)
    fetch = os.path.join(work, "fake-fetch")
    with open(fetch, "w") as handle:
        handle.write(f"#!/bin/sh\nmkdir -p \"$1/versions/26.3\"\n"
                     f"echo x > \"$1/versions/26.3/26.3.jar\"\n"
                     f"echo one >> {fetches}\n")
    os.chmod(fetch, 0o755)

    stub = ThreadingHTTPServer(("127.0.0.1", 0), Stub)
    threading.Thread(target=stub.serve_forever, daemon=True).start()
    cache = os.path.join(work, "cache")
    log_path = os.path.join(work, "service.log")

    with open(log_path, "w") as log:
        service = subprocess.Popen(
            [sys.executable, os.path.join(HERE, "prepare_service.py"),
             "--port", "0", "--cache", cache,
             "--api-base", f"http://127.0.0.1:{stub.server_address[1]}",
             "--prepare-cmd", f"{prepare} {{minecraft}} {{server}} {{out}} {{root}}",
             "--check-cmd", "true {out} {root}",
             "--fetch-cmd", f"{fetch} {{minecraft}} {{server}}",
             "--jobs", "1", "--queue", "2", "--keep-gb", "0.0015"],
            stdout=log, stderr=subprocess.STDOUT)
    try:
        port = None
        for _ in range(100):
            for line in open(log_path).read().splitlines():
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

        status, body, _ = submit(port, "")
        check("no token is refused", status == 401, f"{status} {body[:60]!r}")
        status, body, _ = submit(port, "stolen")
        check("a token that owns nothing is refused", status == 403, f"{status} {body[:60]!r}")

        status, answer, _ = submit(port, "good")
        check("the owner gets a job, not a hanging request",
              status == 202 and answer.get("job") and answer.get("ahead") == 0, f"{status} {answer}")
        first = until_ready(port, answer["job"])
        check("the job reaches ready", first.get("state") == "ready", str(first))

        status, size, header = download(port, answer["job"], os.path.join(work, "served.zip"))
        names = zipfile.ZipFile(os.path.join(work, "served.zip")).namelist()
        check("the zip holds the resources",
              status == 200 and "horizon-resources.json" in names, f"{status} {names[:4]}")
        check("it says whose folder it is", header.get("X-IZON-Profile") == "Tester", str(header))

        status, again, _ = submit(port, "good")
        second = until_ready(port, again["job"])
        check("a second request is served from the cache",
              second.get("state") == "ready" and open(prepares).read().count(OWNED) == 1,
              f"{second} {open(prepares).read().strip()}")

        status, running, _ = submit(port, "other")
        check("the next player is accepted", status == 202, f"{status} {running}")
        time.sleep(0.6)
        status, waiting, _ = submit(port, "third")
        check("a player behind them is told how many are ahead",
              status == 202 and waiting.get("ahead") == 1, f"{status} {waiting}")

        status, last, _ = submit(port, "fourth")
        check("the last place in the queue is taken",
              status == 202 and last.get("ahead") == 2, f"{status} {last}")

        status, refused, header = submit(port, "fifth")
        check("one player past the queue is turned away instead of hanging",
              status == 429 and header.get("Retry-After") == "60",
              f"{status} {header.get('Retry-After')}")

        status, body, _ = request(port, "/status")
        state = json.loads(body)
        check("the status shows what the queue holds",
              status == 200 and state["preparing"] == 1 and state["waiting"] == 2, str(state))

        check("the waiting player is prepared", until_ready(port, waiting["job"]).get("state") == "ready")
        check("and the one after them", until_ready(port, last["job"]).get("state") == "ready")
        check("and so is the one before them", until_ready(port, running["job"]).get("state") == "ready")
        check("the Mojang files were downloaded once", open(fetches).read().count("one") == 1,
              open(fetches).read().strip())

        total = sum(folder_size(os.path.join(cache, name)) for name in os.listdir(cache)
                    if name != "shared")
        check("the cache stays under its size, oldest player first",
              not os.path.exists(os.path.join(cache, OWNED)) and total <= 3 * 1048576,
              f"{total} bytes, {sorted(os.listdir(cache))}")

        status, back, _ = submit(port, "good")
        check("a dropped player is prepared again when they come back",
              status == 202 and until_ready(port, back["job"]).get("state") == "ready"
              and open(prepares).read().count(OWNED) == 2, open(prepares).read().strip())

        log_text = open(log_path).read()
        check("the log names the profile", "Tester" in log_text, log_text[-200:])
        check("no token is logged",
              "Bearer" not in log_text and "\nother" not in log_text, log_text[-200:])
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
