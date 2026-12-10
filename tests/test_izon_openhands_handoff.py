"""The IZON handoff either starts one bounded OpenHands task or does nothing, safely.

The fake below speaks the documented Cloud API (`POST /api/v1/app-conversations`, its
`search` and `start-tasks` endpoints) over a real socket, so the tool's own HTTP path runs.
"""

import json
import os
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TOOL = ROOT / "tools" / "izon_openhands_handoff.py"
KEY = "test-key-not-a-real-secret"
HEAD = "b" * 40
REPO = "100ihrsmedmc/Izon-launcher"

REPORT = {
    "schema": "izon.dev-loop/1",
    "generated_at": "2026-12-02T00:00:00Z",
    "ref": "ci/izon-dev-loop",
    "base": "a" * 40,
    "head": HEAD,
    "commit": "c" * 40,
    "passed": False,
    "checks": [
        {"name": "python tests", "status": "fail", "pre_existing": False, "seconds": 1.0},
        {"name": "layers", "status": "pass", "seconds": 0.1},
    ],
    "changed_files": ["tools/izon_openhands_handoff.py"],
}


class FakeOpenHands:
    """A Cloud API stand-in; `requests` is what the tool sent."""

    def __init__(self):
        self.requests = []
        self.titles = []
        self.start_status = "READY"
        self.start_http = 200
        self.start_attempts = 0
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), self._handler())
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.url = f"http://127.0.0.1:{self.server.server_port}"

    def close(self):
        self.server.shutdown()
        self.server.server_close()

    def _handler(self):
        fake = self

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def _send(self, code, body):
                data = json.dumps(body).encode()
                self.send_response(code)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

            def do_GET(self):
                fake.requests.append(("GET", self.path))
                path = self.path.split("?", 1)[0]
                if path.endswith("/search"):
                    query = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
                    needle = query.get("title__contains", [""])[0]
                    items = [{"title": title} for title in fake.titles if needle in title]
                    self._send(200, {"items": items, "next_page_id": None})
                elif path.endswith("/start-tasks"):
                    self._send(200, [{
                        "id": "task-1",
                        "status": fake.start_status,
                        "app_conversation_id": "conv-1" if fake.start_status == "READY" else None,
                    }])
                elif path == "/api/v1/app-conversations":
                    self._send(200, [{
                        "id": "conv-1",
                        "conversation_url": "https://app.example/conversations/conv-1",
                    }])
                else:
                    self._send(404, {"detail": "not found"})

            def do_POST(self):
                length = int(self.headers.get("Content-Length", 0))
                body = json.loads(self.rfile.read(length) or b"{}")
                fake.requests.append(("POST", self.path, body, dict(self.headers)))
                fake.start_attempts += 1
                if fake.start_http != 200:
                    self._send(fake.start_http, {"detail": "refused"})
                    return
                self._send(200, {"id": "task-1", "status": "WORKING"})

        return Handler


class HandoffTests(unittest.TestCase):
    def setUp(self):
        self.fake = FakeOpenHands()
        self.addCleanup(self.fake.close)

    def run_tool(self, *, report=REPORT, checks=None, api_key=KEY, extra=(),
                 event="pull_request", actor="someone", head_author="someone",
                 head_repo="", pr=7, head=HEAD):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        root = Path(folder.name)
        (root / "report.json").write_text(json.dumps(report))
        argv = [
            sys.executable, str(TOOL),
            "--report", str(root / "report.json"),
            "--repo", REPO,
            "--head", head,
            "--branch", "ci/izon-dev-loop",
            "--event", event,
            "--actor", actor,
            "--head-author", head_author,
            "--head-repo", head_repo,
            "--out", str(root / "handoff"),
            "--base-url", self.fake.url,
            "--poll-timeout", "1",
            "--retry-delay", "0",
            *extra,
        ]
        if pr:
            argv += ["--pr", str(pr)]
        if checks is not None:
            (root / "checks.json").write_text(json.dumps(checks))
            argv += ["--checks", str(root / "checks.json")]
        environment = dict(os.environ)
        environment.pop("OPENHANDS_API_KEY", None)
        if api_key is not None:
            environment["OPENHANDS_API_KEY"] = api_key
        result = subprocess.run(argv, env=environment, text=True, capture_output=True)
        return result, root

    def document(self, root):
        return json.loads((root / "handoff" / "handoff.json").read_text())

    def test_a_missing_key_skips_without_calling_the_api(self):
        result, root = self.run_tool(api_key=None)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.document(root)["status"], "skipped_missing_secret")
        self.assertEqual(self.fake.requests, [])

    def test_the_start_payload_matches_the_documented_contract(self):
        result, root = self.run_tool()
        self.assertEqual(result.returncode, 0, result.stderr)
        posts = [request for request in self.fake.requests if request[0] == "POST"]
        self.assertEqual(len(posts), 1)
        _, path, body, headers = posts[0]
        self.assertEqual(path, "/api/v1/app-conversations")
        self.assertEqual(headers["Authorization"], f"Bearer {KEY}")
        self.assertEqual(body["selected_repository"], REPO)
        self.assertEqual(body["selected_branch"], "ci/izon-dev-loop")
        self.assertEqual(body["pr_number"], [7])
        self.assertEqual(body["title"], f"IZON dev loop {REPO}#7 {HEAD[:12]} attempt-1")
        prompt = body["initial_message"]["content"][0]["text"]
        self.assertIn("python tests", prompt)
        self.assertIn("Do not merge", prompt)
        self.assertIn(HEAD, prompt)
        self.assertEqual(self.document(root)["status"], "started")

    def test_an_attempt_already_recorded_for_the_commit_is_not_repeated(self):
        self.fake.titles = [f"IZON dev loop {REPO}#7 {HEAD[:12]} attempt-1"]
        result, root = self.run_tool(extra=["--max-attempts-per-commit", "1"])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.document(root)["status"], "skipped")
        self.assertFalse([request for request in self.fake.requests if request[0] == "POST"])

    def test_a_pull_request_over_its_budget_is_not_repeated(self):
        self.fake.titles = [
            f"IZON dev loop {REPO}#7 {'a' * 12} attempt-1",
            f"IZON dev loop {REPO}#7 {'c' * 12} attempt-1",
        ]
        result, root = self.run_tool(extra=["--max-attempts-per-pr", "2"])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.document(root)["status"], "skipped")
        self.assertFalse([request for request in self.fake.requests if request[0] == "POST"])

    def test_a_commit_the_openhands_bot_pushed_is_not_handed_off(self):
        result, root = self.run_tool(head_author="openhands-agent")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.document(root)["status"], "skipped")
        self.assertEqual(self.fake.requests, [])

    def test_a_comment_event_cannot_start_a_task(self):
        result, root = self.run_tool(event="issue_comment")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.document(root)["status"], "skipped")
        self.assertEqual(self.fake.requests, [])

    def test_a_fork_pull_request_is_not_handed_off(self):
        result, root = self.run_tool(head_repo="someone/fork")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.document(root)["status"], "skipped")
        self.assertEqual(self.fake.requests, [])

    def test_a_stale_report_is_not_handed_off(self):
        result, root = self.run_tool(head="d" * 40)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.document(root)["status"], "skipped")
        self.assertEqual(self.fake.requests, [])

    def test_a_passing_report_with_no_failing_check_starts_nothing(self):
        report = {**REPORT, "passed": True, "checks": [
            {"name": "python tests", "status": "pass", "seconds": 1.0},
        ]}
        checks = [{"name": "checks", "status": "completed", "conclusion": "success"}]
        result, root = self.run_tool(report=report, checks=checks)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.document(root)["status"], "skipped")
        self.assertEqual(self.fake.requests, [])

    def test_a_passing_report_with_a_failing_rust_check_is_handed_off(self):
        report = {**REPORT, "passed": True, "checks": [
            {"name": "python tests", "status": "pass", "seconds": 1.0},
        ]}
        checks = [{"name": "checks", "status": "completed", "conclusion": "failure"}]
        result, root = self.run_tool(report=report, checks=checks)
        self.assertEqual(result.returncode, 0, result.stderr)
        posts = [request for request in self.fake.requests if request[0] == "POST"]
        self.assertEqual(len(posts), 1)
        self.assertIn("`checks` check run", posts[0][2]["initial_message"]["content"][0]["text"])
        self.assertEqual(self.document(root)["status"], "started")

    def test_a_dry_run_needs_no_key_and_sends_nothing(self):
        result, root = self.run_tool(api_key=None, extra=["--dry-run"])
        self.assertEqual(result.returncode, 0, result.stderr)
        document = self.document(root)
        self.assertEqual(document["status"], "dry_run")
        self.assertTrue(document["payload"]["title"].endswith("attempt-1"))
        self.assertEqual(self.fake.requests, [])

    def test_the_key_is_never_written_or_printed(self):
        result, root = self.run_tool()
        written = "\n".join(path.read_text() for path in (root / "handoff").iterdir())
        self.assertNotIn(KEY, result.stdout + result.stderr + written)

    def test_retries_are_bounded(self):
        self.fake.start_http = 503
        result, root = self.run_tool(extra=["--retries", "2"])
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.fake.start_attempts, 3)
        self.assertEqual(self.document(root)["status"], "error")
        self.assertNotIn(KEY, result.stdout + result.stderr)

    def test_waiting_for_the_start_task_is_bounded(self):
        self.fake.start_status = "WORKING"
        started = time.monotonic()
        result, root = self.run_tool()
        self.assertLess(time.monotonic() - started, 10)
        self.assertEqual(result.returncode, 0, result.stderr)
        document = self.document(root)
        self.assertEqual(document["status"], "started")
        self.assertEqual(document["start_status"], "WORKING")
        self.assertNotIn("conversation_id", document)


if __name__ == "__main__":
    unittest.main()
