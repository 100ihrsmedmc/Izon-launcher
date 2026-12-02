"""The zero-secret automation definition is failure-only and is created inactive.

The fake speaks the documented automation API (`/v1/validate`, `/v1/preset/prompt`,
`/v1/{id}`) over a real socket, so the tool's own HTTP path runs.
"""

import json
import os
import subprocess
import sys
import tempfile
import threading
import unittest
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TOOL = ROOT / "tools" / "izon_openhands_automation.py"
KEY = "test-key-not-a-real-secret"
REPO = "100ihrsmedmc/Izon-launcher"
AUTOMATION_ID = "123e4567-e89b-12d3-a456-426614174000"


def automation(state="INACTIVE", **overrides):
    body = {
        "id": AUTOMATION_ID,
        "name": "IZON dev loop failure follow-up",
        "state": state,
        "enabled": state == "ACTIVE",
        "trigger": {
            "type": "event",
            "source": "github",
            "on": "workflow_run.completed",
            "filter": "workflow_run.conclusion == 'failure'",
        },
        "timeout": 1800,
        "last_triggered_at": None,
    }
    body.update(overrides)
    return body


class FakeAutomationApi:
    def __init__(self):
        self.requests = []
        self.automations = []
        self.matched = None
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

            def _read(self):
                length = int(self.headers.get("Content-Length", 0))
                return json.loads(self.rfile.read(length) or b"{}")

            def do_GET(self):
                fake.requests.append(("GET", self.path))
                path = self.path.split("?", 1)[0]
                if path == "/api/automation/v1":
                    self._send(200, {"automations": fake.automations,
                                     "total": len(fake.automations)})
                elif path.startswith("/api/automation/v1/"):
                    found = next((a for a in fake.automations
                                  if a["id"] == path.rsplit("/", 1)[-1]), None)
                    self._send(200 if found else 404, found or {"detail": "not found"})
                else:
                    self._send(404, {"detail": "not found"})

            def do_POST(self):
                body = self._read()
                fake.requests.append(("POST", self.path, body, dict(self.headers)))
                if self.path == "/api/automation/v1/validate":
                    sample = body.get("sampleEvent") or {}
                    run = sample.get("workflow_run") or {}
                    repository = sample.get("repository") or {}
                    pull_requests = run.get("pull_requests") or []
                    base_refs = [pr.get("base", {}).get("ref", "") for pr in pull_requests]
                    matched = (
                        run.get("name") == "IZON dev loop"
                        and run.get("path") == ".github/workflows/izon-dev-loop.yml"
                        and run.get("event") == "pull_request"
                        and run.get("conclusion") == "failure"
                        and repository.get("full_name") == REPO
                        and (run.get("head_repository") or {}).get("full_name")
                        == repository.get("full_name")
                        and run.get("run_attempt") == 1
                        and bool(pull_requests)
                        and any(ref.startswith(("ios-port", "izon/", "openhands/"))
                                for ref in base_refs)
                        and (run.get("actor") or {}).get("login")
                        not in {"openhands-agent", "openhands-ai[bot]", "openhands[bot]"}
                        and (run.get("triggering_actor") or {}).get("login")
                        not in {"openhands-agent", "openhands-ai[bot]", "openhands[bot]"}
                        and (run.get("head_commit") or {}).get("author", {}).get("email")
                        not in {"openhands@all-hands.dev"}
                    )
                    if fake.matched is not None:
                        matched = fake.matched
                    self._send(200, {"valid": True, "errors": [],
                                     "sampleEventMatched": matched})
                elif self.path == "/api/automation/v1/preset/prompt":
                    created = automation(state=body.get("state", "ACTIVE"))
                    created.update({k: body[k] for k in
                                    ("name", "trigger", "prompt", "timeout", "repos")
                                    if k in body})
                    fake.automations.append(created)
                    self._send(201, created)
                else:
                    self._send(404, {"detail": "not found"})

            def do_PATCH(self):
                body = self._read()
                fake.requests.append(("PATCH", self.path, body, dict(self.headers)))
                automation_id = self.path.rsplit("/", 1)[-1]
                found = next((a for a in fake.automations
                              if a["id"] == automation_id), None)
                if not found:
                    self._send(404, {"detail": "not found"})
                    return
                found.update(body)
                if "state" in body:
                    found["enabled"] = body["state"] == "ACTIVE"
                self._send(200, found)

        return Handler


class AutomationToolTests(unittest.TestCase):
    def setUp(self):
        self.fake = FakeAutomationApi()
        self.addCleanup(self.fake.close)

    def run_tool(self, *args, api_key=KEY, base_url=None):
        environment = dict(os.environ)
        environment.pop("OPENHANDS_API_KEY", None)
        if api_key is not None:
            environment["OPENHANDS_API_KEY"] = api_key
        result = subprocess.run(
            [sys.executable, str(TOOL), *args,
             "--base-url", base_url or self.fake.url],
            env=environment, text=True, capture_output=True,
        )
        return result

    def test_the_filter_is_failure_only_and_excludes_the_loop_risks(self):
        result = self.run_tool("spec", api_key=None)
        self.assertEqual(result.returncode, 0, result.stderr)
        filter_expr = result.stdout.strip()
        for fragment in (
            "workflow_run.name == 'IZON dev loop'",
            "workflow_run.path == '.github/workflows/izon-dev-loop.yml'",
            "workflow_run.event == 'pull_request'",
            "workflow_run.conclusion == 'failure'",
            f"repository.full_name == '{REPO}'",
            "workflow_run.head_repository.full_name == repository.full_name",
            "workflow_run.run_attempt == `1`",
            "regex(join(',', workflow_run.pull_requests[].base.ref), "
            "'^(ios-port|izon/|openhands/)')",
            "workflow_run.actor.login",
            "workflow_run.triggering_actor.login",
            "workflow_run.head_commit.author.email",
        ):
            self.assertIn(fragment, filter_expr)
        self.assertNotIn("issue_comment", filter_expr)
        self.assertNotIn("push", filter_expr)

    def test_the_prompt_carries_the_hard_limits(self):
        result = self.run_tool("create", "--dry-run", api_key=None)
        self.assertEqual(result.returncode, 0, result.stderr)
        draft = json.loads(result.stdout)
        self.assertEqual(draft["trigger"]["on"], "workflow_run.completed")
        self.assertEqual(draft["state"], "INACTIVE")
        self.assertEqual(draft["timeout"], 1800)
        self.assertEqual(draft["repos"][0]["url"], REPO)
        for fragment in (
            "izon-dev-loop-report",
            "report.passed",
            "pre_existing",
            "2 fix attempts or 20 minutes",
            "Never merge",
            "never publish a release",
            "never push to the default branch",
            "Microsoft authentication",
            "shader code",
            "IPA release publishing",
            "izon-openhands-attempt",
            "Co-Authored-By",
        ):
            self.assertIn(fragment, draft["prompt"])

    def test_a_dry_run_without_a_key_sends_nothing(self):
        result = self.run_tool("validate", "--dry-run", api_key=None)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.fake.requests, [])

    def test_validate_sends_the_documented_envelope_and_reads_the_result(self):
        result = self.run_tool("validate")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        posts = [request for request in self.fake.requests if request[0] == "POST"]
        self.assertEqual(len(posts), 15)
        _, path, body, headers = posts[0]
        self.assertEqual(path, "/api/automation/v1/validate")
        self.assertEqual(headers["Authorization"], f"Bearer {KEY}")
        self.assertEqual(body["endpoint"], "/v1/preset/prompt")
        self.assertEqual(body["draft"]["trigger"]["on"], "workflow_run.completed")
        self.assertIn("sampleEvent", body)
        self.assertIn("positive", result.stdout)
        self.assertIn("matched=True", result.stdout)
        self.assertIn("green", result.stdout)

    def test_create_starts_inactive_and_matches_the_documented_contract(self):
        result = self.run_tool("create")
        self.assertEqual(result.returncode, 0, result.stderr)
        posts = [request for request in self.fake.requests
                 if request[0] == "POST" and request[1].endswith("/preset/prompt")]
        self.assertEqual(len(posts), 1)
        _, path, body, headers = posts[0]
        self.assertEqual(path, "/api/automation/v1/preset/prompt")
        self.assertEqual(headers["Authorization"], f"Bearer {KEY}")
        self.assertEqual(body["state"], "INACTIVE")
        self.assertEqual(body["trigger"]["source"], "github")
        self.assertEqual(body["trigger"]["on"], "workflow_run.completed")
        self.assertEqual(body["timeout"], 1800)
        self.assertEqual(body["repos"], [{"url": REPO, "provider": "github"}])
        self.assertEqual(self.fake.automations[0]["state"], "INACTIVE")

    def test_an_existing_automation_is_not_duplicated(self):
        self.fake.automations.append(automation(state="ACTIVE"))
        result = self.run_tool("create")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("already exists", result.stdout)
        self.assertFalse([request for request in self.fake.requests
                          if request[0] == "POST" and request[1].endswith("/preset/prompt")])

    def test_update_replaces_the_definition_without_creating_another(self):
        self.fake.automations.append(automation(state="INACTIVE"))
        result = self.run_tool("create", "--update")
        self.assertEqual(result.returncode, 0, result.stderr)
        patches = [request for request in self.fake.requests if request[0] == "PATCH"]
        self.assertEqual(len(patches), 1)
        self.assertIn("trigger", patches[0][2])
        self.assertFalse([request for request in self.fake.requests
                          if request[0] == "POST" and request[1].endswith("/preset/prompt")])

    def test_enable_patches_only_the_state(self):
        self.fake.automations.append(automation(state="INACTIVE"))
        result = self.run_tool("enable", "--id", AUTOMATION_ID)
        self.assertEqual(result.returncode, 0, result.stderr)
        patches = [request for request in self.fake.requests if request[0] == "PATCH"]
        self.assertEqual(len(patches), 1)
        self.assertEqual(patches[0][2], {"state": "ACTIVE"})
        self.assertEqual(self.fake.automations[0]["state"], "ACTIVE")

    def test_disable_patches_only_the_state(self):
        self.fake.automations.append(automation(state="ACTIVE"))
        result = self.run_tool("disable", "--id", AUTOMATION_ID)
        self.assertEqual(result.returncode, 0, result.stderr)
        patches = [request for request in self.fake.requests if request[0] == "PATCH"]
        self.assertEqual(len(patches), 1)
        self.assertEqual(patches[0][2], {"state": "INACTIVE"})
        self.assertEqual(self.fake.automations[0]["state"], "INACTIVE")

    def test_status_finds_the_automation_by_name(self):
        self.fake.automations.append(automation(state="ACTIVE"))
        result = self.run_tool("status")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(AUTOMATION_ID, result.stdout)
        self.assertIn("ACTIVE", result.stdout)

    def test_the_key_is_never_printed(self):
        result = self.run_tool("status")
        self.assertNotIn(KEY, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
