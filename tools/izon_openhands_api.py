"""The small OpenHands Cloud API client the IZON loop tools share.

Only endpoints published in the Cloud OpenAPI document
(`https://docs.openhands.dev/openapi/openhands-cloud.json`) are used:

    POST /api/v1/app-conversations                        start a conversation
    GET  /api/v1/app-conversations/start-tasks?ids=...    the start task
    GET  /api/v1/app-conversations?ids=...                the conversation
    GET  /api/v1/app-conversations/search?title__contains=...
    GET  /api/v1/app-conversations/{id}/git/changes?path=...
    GET  /api/v1/app-conversations/{id}/git/diff?path=...&ref=...
    POST /api/v1/app-conversations/{id}/send-message      resume a conversation

`429` and `5xx` are retried with `Retry-After` when the service sends it, otherwise with
exponential backoff; nothing else is retried. The key is only ever placed in the
`Authorization` header, and `redact` removes it from any text written or printed.
"""

from __future__ import annotations

import json
import random
import time
import urllib.error
import urllib.parse
import urllib.request

DEFAULT_BASE_URL = "https://app.all-hands.dev"
RETRY_STATUSES = {429, 500, 502, 503, 504}
USER_AGENT = "izon-dev-loop/1"


class ApiError(RuntimeError):
    def __init__(self, status: int | None, detail: str, retry_after: float | None = None):
        super().__init__(detail)
        self.status = status
        self.detail = detail
        self.retry_after = retry_after


def redact(text: str, *secrets: str) -> str:
    for secret in secrets:
        if secret:
            text = text.replace(secret, "***")
    return text


def retry_after_seconds(headers) -> float | None:
    if headers is None:
        return None
    raw = headers.get("Retry-After")
    if not raw:
        return None
    try:
        return max(0.0, float(raw))
    except ValueError:
        return None


class CloudClient:
    def __init__(self, base_url: str = DEFAULT_BASE_URL, api_key: str = "",
                 timeout: float = 20.0, sleep=time.sleep):
        self.base_url = base_url.rstrip("/")
        self.api_key = api_key
        self.timeout = timeout
        self.sleep = sleep

    def request(self, method: str, path: str, body: dict | None = None,
                retries: int = 0, retry_delay: float = 2.0,
                max_retry_delay: float = 30.0, jitter: bool = True):
        data = json.dumps(body).encode() if body is not None else None
        last: ApiError | None = None
        for attempt in range(retries + 1):
            request = urllib.request.Request(
                self.base_url + path,
                data=data,
                method=method,
                headers={
                    "Authorization": f"Bearer {self.api_key}",
                    "Accept": "application/json",
                    "Content-Type": "application/json",
                    "User-Agent": USER_AGENT,
                },
            )
            try:
                with urllib.request.urlopen(request, timeout=self.timeout) as response:
                    raw = response.read().decode() or "null"
                try:
                    return json.loads(raw)
                except json.JSONDecodeError:
                    raise ApiError(None, "the API returned a body that is not JSON") from None
            except urllib.error.HTTPError as error:
                detail = error.read().decode(errors="replace")[:2000]
                last = ApiError(error.code, detail, retry_after_seconds(error.headers))
            except (urllib.error.URLError, TimeoutError, OSError) as error:
                last = ApiError(None, str(error))

            if last.status is not None and last.status not in RETRY_STATUSES:
                raise last
            if attempt == retries:
                raise last
            delay = retry_delay * (2 ** attempt)
            if last.retry_after is not None:
                delay = max(delay, last.retry_after)
            delay = min(delay, max_retry_delay)
            if jitter:
                delay += random.uniform(0, 0.25 * delay)
            self.sleep(delay)
        raise last or ApiError(None, "the request failed")

    # -- conversations -----------------------------------------------------

    def start_conversation(self, payload: dict, retries: int = 0,
                           retry_delay: float = 2.0) -> dict:
        return self.request("POST", "/api/v1/app-conversations", payload,
                            retries=retries, retry_delay=retry_delay) or {}

    def start_task(self, task_id: str) -> dict:
        body = self.request(
            "GET",
            "/api/v1/app-conversations/start-tasks"
            f"?ids={urllib.parse.quote(task_id)}",
        ) or {}
        items = body if isinstance(body, list) else body.get("items", [])
        return (items[0] or {}) if items else {}

    def conversation(self, conversation_id: str) -> dict:
        body = self.request(
            "GET",
            f"/api/v1/app-conversations?ids={urllib.parse.quote(conversation_id)}",
        ) or {}
        items = body if isinstance(body, list) else body.get("items", [])
        return (items[0] or {}) if items else {}

    def titles(self, query: str) -> list[str]:
        titles: list[str] = []
        page = ""
        for _ in range(3):
            path = ("/api/v1/app-conversations/search"
                    f"?title__contains={urllib.parse.quote(query)}&limit=50")
            if page:
                path += f"&page_id={urllib.parse.quote(page)}"
            body = self.request("GET", path) or {}
            titles += [item.get("title") or "" for item in body.get("items", [])]
            page = body.get("next_page_id") or ""
            if not page:
                break
        return titles

    def send_message(self, conversation_id: str, text: str,
                     retries: int = 0, retry_delay: float = 2.0) -> dict:
        return self.request(
            "POST",
            f"/api/v1/app-conversations/{urllib.parse.quote(conversation_id)}/send-message",
            {"role": "user", "content": [{"type": "text", "text": text}], "run": True},
            retries=retries,
            retry_delay=retry_delay,
        ) or {}

    # -- the sandbox's git view -------------------------------------------

    def git_changes(self, conversation_id: str, path: str) -> object:
        return self.request(
            "GET",
            f"/api/v1/app-conversations/{urllib.parse.quote(conversation_id)}/git/changes"
            f"?path={urllib.parse.quote(path)}",
        )

    def git_diff(self, conversation_id: str, path: str, ref: str = "") -> object:
        query = f"?path={urllib.parse.quote(path)}"
        if ref:
            query += f"&ref={urllib.parse.quote(ref)}"
        return self.request(
            "GET",
            f"/api/v1/app-conversations/{urllib.parse.quote(conversation_id)}/git/diff{query}",
        )

    # -- the compatibility surface the handoff tool used -------------------

    def start(self, payload: dict, retries: int, retry_delay: float) -> dict:
        return self.start_conversation(payload, retries=retries, retry_delay=retry_delay)

    def poll(self, task_id: str, budget: float, interval: float = 2.0) -> dict:
        deadline = time.monotonic() + budget
        task: dict = {}
        while True:
            task = self.start_task(task_id)
            if task.get("status") in {"READY", "ERROR"} or time.monotonic() >= deadline:
                return task
            self.sleep(min(interval, max(0.0, deadline - time.monotonic())))

    def conversation_url(self, conversation_id: str) -> str | None:
        try:
            return self.conversation(conversation_id).get("conversation_url")
        except ApiError:
            return None
