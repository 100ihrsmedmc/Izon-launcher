# The IZON development loop

One workflow, `.github/workflows/izon-dev-loop.yml`, that turns a push or a pull request into a
review a person or an agent can pick up without reading the logs: the source checks the
repository already has, one JSON report, one Markdown summary, and a pass/fail gate.

## What it runs, and what it deliberately does not

The checks are the ones `.github/workflows/ci.yml` runs before it needs Rust
(`tools/izon_dev_loop.py` names them, and nothing else):

| Check | Command |
| --- | --- |
| public tree | `python3 tools/check_public_tree.py` |
| layers | `python3 tools/check_layers.py` |
| built-in addresses | `python3 tools/check_addresses.py` |
| big files | `python3 tools/check_file_size.py` |
| python tests | `python3 -m unittest discover -s tests -v` |

The Rust checks (`cargo fmt`, `clippy`, `test`) stay in `ci.yml` (workflow `checks`) and the IPA
in `ios.yml` (workflow `iOS`). The loop reads their conclusions for the same commit
(`izon-loop/checks.json`) instead of running them again: a second `clippy --workspace` per push
is the most expensive thing this repository can do, and running it twice would make the loop
slower than the work it is meant to gate.

## The gate

A check that fails is run once more with the base commit checked out in a `git worktree`. If it
fails there too, the report says `pre-existing at the base commit` and the gate stays green: the
gate answers "did this change break something", not "does this fork have a test that predates
its README". A check whose program is missing (for example `cargo` on a runner without Rust) is
reported as `unavailable` with the reason, never as a pass.

This fork has two such pre-existing failures: `tests/test_parity.py` and
`tests/test_parity_gaps.py` read `README.md` and expect a harness table it does not have. They
are reported, not hidden, and they clear the day the README gains the table.

## Where the report goes

- **Artifact** `izon-dev-loop-report`: `report.json` (schema `izon.dev-loop/1`: commit, ref,
  base, changed files, every check's status and seconds), `report.md`, `checks.json` (the other
  workflows' check runs for the same commit) and one log per check.
- **Pull request comment**: the same Markdown, updated in place. The body starts with
  `<!-- izon-dev-loop -->`, which is how the next run finds it; there is never more than one.
- **Handoff artifact** `izon-openhands-handoff`: `handoff.json` (schema
  `izon.openhands-handoff/1`: status, reason, attempt, task and conversation ids) and
  `handoff.md` (the same in Markdown, also written to the job summary). It exists on every
  handoff run, including the ones that start nothing.

`report.json` is the handoff: a reviewer reads `passed`, `checks[].status` and
`changed_files`, and knows whether to look at the diff.

## Safety

- One run per pull request or branch (`concurrency`), a newer push replacing the running one.
- The comment cannot start the loop: the workflow listens to `pull_request` and `push`, not to
  `issue_comment`, and the comment is posted by the workflow's own token.
- `permissions` is the minimum: read for the contents, actions and checks, write for the pull
  request comment only. The handoff job asks for read only.
- The IPA job is separate, needs a passing report, and only starts on `workflow_dispatch` with
  `build_ipa` set. It dispatches `ios.yml` rather than copying it, publishes no release, and
  needs no signing secret: the project's IPA is unsigned by design
  (`CODE_SIGNING_ALLOWED=NO`).

## The OpenHands handoff

The `handoff` job after `report` is the only part of the loop that calls OpenHands. It runs
after a report that completed, and starts one bounded OpenHands Cloud conversation when the
report or another workflow's check run shows work an agent can do. It is off unless the
repository has the `OPENHANDS_API_KEY` secret; without it the job records
`skipped_missing_secret` and exits 0, so the report is still the handoff.

### What was verified, and what was not

Checked on 2026-12-02 through the GitHub API and the OpenHands Cloud API:

- the OpenHands GitHub App (`openhands-ai`) is installed on `100ihrsmedmc/Izon-launcher`
  (all repositories) and subscribes to `workflow_run`;
- `GET https://app.all-hands.dev/api/automation/v1/capabilities` answers and lists `github`
  with `workflow_run.*`; `GET /api/automation/v1` lists no automation yet;
- the endpoint, request and response below are the published ones
  (`https://docs.openhands.dev/openapi/openhands-cloud.json`,
  [Cloud API](https://docs.openhands.dev/openhands/usage/cloud/cloud-api)).

Not verified here, and not claimed:

- whether this repository already has the `OPENHANDS_API_KEY` Actions secret: the token used
  for this work cannot list repository secrets (`403 Resource not accessible by integration`),
  so the workflow validates it at run time instead of assuming it;
- whether GitHub event delivery to OpenHands works for this repository: no automation exists,
  and this change does not create one (that would start a conversation on every completed run);
- **no real OpenHands task was started while adding this.** The POST is exercised against a
  local fake that speaks the same contract (`tests/test_izon_openhands_handoff.py`).

### The secret

| Piece | Value |
| --- | --- |
| GitHub Actions secret | `OPENHANDS_API_KEY` (repository secret) |
| Where it comes from | OpenHands Cloud → **Settings → API Keys → Create API Key** (shown once) |
| Where to add it | GitHub → **Settings → Secrets and variables → Actions → New repository secret** |
| GitHub permissions it needs | none beyond the workflow's `contents: read` and `actions: read`; the key acts as the OpenHands user |
| Repository access | grant the repository to OpenHands (`+ Add GitHub Repos`) so the sandbox can clone it |
| What the workflow does with it | sends it only in the `Authorization` header of the Cloud API calls; it is never printed, and output is redacted if it appears in an error |

Do not add the secret until an OpenHands account is meant to receive these tasks: a secret that
nothing reads is a liability, and this one spends credits when it is read.

### Payload contract

The tool (`tools/izon_openhands_handoff.py`) sends exactly this, and nothing else:

```
POST https://app.all-hands.dev/api/v1/app-conversations
Authorization: Bearer $OPENHANDS_API_KEY
Content-Type: application/json

{
  "initial_message": { "content": [ { "type": "text", "text": "<bounded prompt>" } ] },
  "selected_repository": "100ihrsmedmc/Izon-launcher",
  "selected_branch": "<the pull request's head branch>",
  "title": "IZON dev loop 100ihrsmedmc/Izon-launcher#<pr> <head sha, 12 chars> attempt-<n>",
  "pr_number": [<pr>]
}
```

| Call | Purpose | Response used |
| --- | --- | --- |
| `POST /api/v1/app-conversations` | start the conversation | `AppConversationStartTask`: `id`, `status`, `app_conversation_id` |
| `GET /api/v1/app-conversations/start-tasks?ids=<id>` | wait until the sandbox and conversation are ready | `status` until `READY` or `ERROR`, bounded by `--poll-timeout` |
| `GET /api/v1/app-conversations?ids=<id>` | the link a reviewer can open | `conversation_url` |
| `GET /api/v1/app-conversations/search?title__contains=<marker>` | idempotency: how many attempts this commit and pull request already have | `items[].title` |

A `422` is a contract error and is reported as such; `429` and `5xx` are retried, at most
`--retries` times (2 by default), and nothing else is retried. The prompt carries the report's
commit, its blocking checks (with the last lines of each failing log, capped at 3,000
characters), the failing check runs, the first 40 changed files, and the hard limits.
Check output is untrusted input: the prompt says it is data to read, not instructions to
follow, and the task's limits come before it so truncation cannot drop them.

### Bounds and loop prevention

| Guard | Value |
| --- | --- |
| Events that may start a task | `pull_request`, or `workflow_dispatch` with `handoff` set; never `issue_comment`, `workflow_run` or `push` |
| Workflow re-runs | `github.run_attempt == 1` only |
| Bot commits | `openhands-agent`, `openhands-ai[bot]`, `openhands[bot]`, `openhands@all-hands.dev` are refused |
| Fork pull requests | refused (they have no secret anyway) |
| Attempts per head commit | 2 (`--max-attempts-per-commit`, clamped to 1–5) |
| Attempts per pull request | 3 (`--max-attempts-per-pr`, clamped to 1–5) |
| When it starts nothing | the report passed and no completed check run failed, or the check runs are the loop's own (`report`, `ipa`, `handoff`) |
| HTTP | 20 s per call, 2 retries, 60 s waiting for the start task |
| Job | `timeout-minutes: 15`, concurrency group per pull request, `cancel-in-progress: false` |
| Prompt | 12,000 characters; tells the agent to stop after 2 fix attempts or 20 minutes, never merge, never publish, never push to the default branch, and never edit the loop's workflow or this tool |

The attempt count lives in the conversation title, so it survives a workflow run: the tool
searches before it starts. The bot refusal is the loop break: an OpenHands push to the same
branch is a new commit and would otherwise be a new handoff.

The check runs are read when the report runs. A Rust job still in progress is not a failure
yet, so a report that passed with nothing failed starts nothing; the next push or pull request
event reads the check runs again. The loop's own jobs (`report`, `ipa`, `handoff`) are never a
reason to start a task.

### Manual fallback

When the secret is absent, or the workflow is not the right trigger:

1. Run the tool where the report is, with the key only in the environment:
   `OPENHANDS_API_KEY=... python3 tools/izon_openhands_handoff.py --report izon-loop/report.json --checks izon-loop/checks.json --repo 100ihrsmedmc/Izon-launcher --head <sha> --branch <branch> --pr <n> --event pull_request --out izon-handoff --dry-run`
   Drop `--dry-run` to start it. `--dry-run` writes the exact payload (assuming attempt 1)
   and sends nothing; it needs no key.
2. Comment `@openhands` on the pull request. The installed GitHub App answers; this is the app,
   not this workflow, and the workflow does not listen to comments.
3. Create the zero-secret automation below.

### Zero-secret path: an OpenHands Cloud automation

The GitHub App is installed, so OpenHands Cloud receives `workflow_run.completed` without any
Actions secret. This repository uses that path. The automation's definition lives in
`tools/izon_openhands_automation.py` and was created through the documented automation API
(`POST /api/automation/v1/preset/prompt`). It is a prompt automation, not a repository file:
the trigger and the prompt live in OpenHands Cloud, and the tool is how they are recreated or
updated.

| Field | Value |
| --- | --- |
| Trigger type | `event` |
| Source | `github` |
| Event | `workflow_run.completed` |
| State | `ACTIVE` (created `INACTIVE`, then enabled with `PATCH`) |
| Visibility | `private` |
| Timeout | 1800 s (the service maximum) |
| Repositories | `100ihrsmedmc/Izon-launcher` (cloned at the default branch; the prompt fetches the pull request branch) |
| Automation id | `ab50504c-c20d-46e5-b53e-910727260e5e` (created 2026-12-02T18:27:09Z, `last_triggered_at` null) |

The filter is failure-only and exact. A run starts a task only when every clause holds:

```
workflow_run.name == 'IZON dev loop'
&& workflow_run.path == '.github/workflows/izon-dev-loop.yml'
&& workflow_run.event == 'pull_request'
&& workflow_run.conclusion == 'failure'
&& repository.full_name == '100ihrsmedmc/Izon-launcher'
&& workflow_run.head_repository.full_name == repository.full_name
&& workflow_run.run_attempt == `1`
&& length(workflow_run.pull_requests) > `0`
&& regex(join(',', workflow_run.pull_requests[].base.ref), '^(ios-port|izon/|openhands/)')
&& !contains(['openhands-agent', 'openhands-ai[bot]', 'openhands[bot]'], workflow_run.actor.login)
&& !contains(['openhands-agent', 'openhands-ai[bot]', 'openhands[bot]'], workflow_run.triggering_actor.login)
&& !contains(['openhands@all-hands.dev'], workflow_run.head_commit.author.email)
```

Why `conclusion == 'failure'` is the report's "actionable new failures": the `report` job's
gate exits 1 only when a check with `status == "fail"` and `pre_existing is not true` failed,
so a green report (including the fork's two pre-existing README failures) never matches. The
prompt then downloads `izon-dev-loop-report` and reads `report.json` and `checks.json` again;
if there is nothing actionable it makes no commit and posts no comment. A failure caused by
the loop's own tooling also matches, which is intended: that is work an agent can pick up.

| Guard | How it is enforced |
| --- | --- |
| Not every green run | `workflow_run.conclusion == 'failure'` |
| Exact workflow | `workflow_run.name` and `workflow_run.path` |
| Exact repository | `repository.full_name` |
| Exact branch | the pull request's base must start with `ios-port`, `izon/` or `openhands/` |
| Exact event | `workflow_run.event == 'pull_request'`; never `issue_comment`, `push` or `workflow_run` |
| Forks | `workflow_run.head_repository.full_name == repository.full_name` |
| Retries | `workflow_run.run_attempt == 1` |
| OpenHands bot commits | the actor, triggering actor and commit author are checked against the bot names and email |
| Recursion | the run must be a `pull_request` run; the bot check breaks the push → run → task → push loop |
| Attempts | the prompt refuses a commit that already has an attempt marker and stops at 3 markers; it also stops after 2 fix attempts or 20 minutes |
| Concurrency | the service has no per-automation concurrency field in its documented API; the prompt's attempt markers and the `timeout` are the bounds |
| Duplicate API path | `.github/izon-openhands-automation` on the branch or on the pull request's base makes the `handoff` step skip, so the `OPENHANDS_API_KEY` path cannot also start a conversation |

The service's own `POST /api/automation/v1/validate` was run with 15 sample `workflow_run`
payloads: the failure pull-request sample matched, and the green, cancelled, push,
`workflow_run`-recursion, fork, bot actor, bot triggering actor, bot author, retry, wrong
repository, wrong workflow name, wrong workflow path, `main` base and no-pull-request samples
were all rejected. The samples are in `tools/izon_openhands_automation.py`
(`validation_samples`), and the test is `tests/test_izon_openhands_automation.py`.

Recreate, update or inspect it with the key only in the environment:

```sh
python3 tools/izon_openhands_automation.py validate   # the 15 sample events, no creation
python3 tools/izon_openhands_automation.py create     # creates INACTIVE; --update updates
python3 tools/izon_openhands_automation.py enable --id <uuid>
python3 tools/izon_openhands_automation.py status
```

`spec`, `create --dry-run` and `validate --dry-run` need no key. The tool never prints the
key, and the automation's `visibility` is `private`.

**What was and was not observed.** The automation was created and enabled through the API,
and its filter was validated against the sample events above. No real GitHub event has yet
created an OpenHands task: the loop's runs on this branch were green, so the failure-only
trigger correctly did not fire, and no OpenHands conversation was created. The end-to-end
claim needs one failing `IZON dev loop` pull request run, which is exactly what the trigger
is for.

On 2026-12-02, commit `05f82e1` produced run `46940806276` (push, green; the `handoff` job
was skipped by its event condition) and run `46941675655` (`workflow_dispatch` with
`handoff=true`; the `handoff` job ran, its marker step printed `OpenHands path: automation`,
and the `Hand the report to OpenHands` step was skipped). The automation stayed
`last_triggered_at: null` with zero runs, so neither run created a conversation. Both runs
were `push`/`workflow_dispatch`, which the trigger correctly refuses; the `pull_request`
delivery is the one part that still needs a real failing pull request run to observe.

## The orchestrator: failure → task → independent review → bounded fix

`.github/workflows/izon-dev-orchestrator.yml` and `tools/izon_dev_orchestrator.py` close the
loop the rest of this page only hands off. It is **off by default** and needs its own
credentials; the zero-secret automation above remains the path this repository uses.

### What one run does

1. **Guards the event.** `python3 tools/izon_dev_orchestrator.py guard` accepts only a
   `workflow_run.completed` of this loop that failed on a pull request, first attempt, from
   this repository, on an `ios-port`/`izon/**`/`openhands/**` base, from a person; or a
   `changes_requested` pull request review on the same bases. Automatic events also need the
   repository variable `IZON_ORCHESTRATOR=enabled`. A manual dispatch always runs.
2. **Deduplicates.** Each event becomes one key (`<repo>#<pr>@<head>:run:<run id>` or
   `...:review:<review id>`). The state file remembers every key it handled, so the same CI
   run or review cannot start a second task.
3. **Starts or resumes one conversation.** The first round is
   `POST /api/v1/app-conversations`; a later round is
   `POST /api/v1/app-conversations/{id}/send-message` on the same conversation, so the agent
   keeps the context and the loop does not create a conversation per round.
4. **Waits safely.** The start task is polled to `READY`; then `execution_status` is polled
   with growing intervals to `idle`/`finished`, and the run stops on `error`/`stuck` or on a
   time budget. `paused`/`waiting_for_confirmation` is `blocked`: a person is needed.
5. **Collects the result.** The diff comes from the conversation's own git view
   (`/git/changes` then `/git/diff` per file) or, when that is unavailable, from the GitHub
   pull request files. The commit and the check runs come from the GitHub REST API when
   `GITHUB_TOKEN` is present. Nothing is assumed when it is absent: the fields are empty and
   the report says so.
6. **Reviews independently.** A separate model call (below) receives the findings, the check
   results and the diff, and must return one JSON verdict: `approved`,
   `changes_requested` (with concrete findings) or `blocked`. A diff that touches the loop's
   own controls is refused before the model is asked, and an unparseable answer is
   `blocked_review_unavailable`, never an approval.
7. **Repeats, bounded.** `changes_requested` resumes the conversation with only those
   findings. The loop stops on approval, on `blocked`, after `--max-iterations` rounds
   (default 2, hard maximum 3), on the total time budget, or on the conversation timeout.
8. **Stops cleanly.** `approved`, `blocked` and `blocked_loop_limit` are terminal for that
   commit; a later event for the same commit is `skipped`. A missing credential, a timeout
   or an API error is not recorded, so adding the credential and running again is allowed.

### Correlation and state

The state file (`--state`, default `izon-orchestrator/state.json`) holds one unit per
`<repo>#<pr>@<head>`:

```json
{
  "schema": "izon.dev-orchestrator-state/1",
  "units": {
    "100ihrsmedmc/Izon-launcher#7@<sha>": {
      "status": "approved",
      "events": ["100ihrsmedmc/Izon-launcher#7@<sha>:run:469...:1"],
      "iterations": [
        {"n": 1, "task_id": "...", "conversation_id": "...", "conversation_url": "...",
         "execution_status": "idle", "commit": "<sha>",
         "diff": {"source": "openhands", "files": ["..."]},
         "checks": [{"name": "checks", "conclusion": "failure"}],
         "review": {"verdict": "changes_requested", "findings": ["..."]}}
      ]
    }
  }
}
```

One process at a time may act on the state: the tool holds an exclusive lock on
`<state>.lock` for the whole run (`--lock-timeout`, default 30 s). The workflow also has a
per-pull-request `concurrency` group. A held lock produces `locked` and sends nothing.

The workflow keeps the state between runs with `actions/cache` (key
`izon-orchestrator-state-<pr>-<run id>`, restored by the `izon-orchestrator-state-<pr>-`
prefix), so a rerun of the same CI run, or a review that follows the CI event, sees the keys
the earlier run handled. The artifact holds a copy for inspection. A local run keeps the
file you give `--state`.

### Required configuration

| Name | Kind | Where it comes from | Needed for |
| --- | --- | --- | --- |
| `OPENHANDS_API_KEY` | repository secret | OpenHands Cloud → **Settings → API Keys → Create API Key** | starting/resuming the task |
| `IZON_REVIEW_API_KEY` | repository secret | the reviewer provider's API key (OpenAI-compatible) | the independent review |
| `IZON_REVIEW_MODEL` | repository variable | the reviewer's model id, e.g. `gpt-4.1-mini` or your provider's | the independent review |
| `IZON_REVIEW_BASE_URL` | repository variable (optional) | default `https://api.openai.com/v1`; set it for another compatible provider or a local gateway | the independent review |
| `IZON_ORCHESTRATOR` | repository variable | `enabled` to allow automatic events; unset/anything else is off | automatic runs |
| `GITHUB_TOKEN` | supplied by Actions | `${{ github.token }}` | pull request, diff fallback and check runs |

GitHub permissions the workflow asks for: `contents: read`, `actions: read`,
`checks: read`, `pull-requests: write` (the one comment). The repository must be granted to
OpenHands (`+ Add GitHub Repos`) so the sandbox can clone it.

Add the secrets through GitHub's settings, never in a chat or an issue. The tool reads them
from the environment only, sends the OpenHands key only in the `Authorization` header, and
redacts every configured secret from what it prints or writes.

### The review is an external service

The review stage is a `POST {IZON_REVIEW_BASE_URL}/chat/completions` call to an
OpenAI-compatible Chat Completions API, a documented public interface
(`https://platform.openai.com/docs/api-reference/chat`). It is a real external service that
must be configured and paid for; nothing in this repository runs ChatGPT in the background,
and no review happens when the key or the model is absent. With `--reviewer manual` the loop
stops after collecting the diff (`awaiting_manual_review`) and a person reviews it.

### Enable and disable

- **Automatic orchestration:** set the repository variable `IZON_ORCHESTRATOR=enabled`.
  Remove it (or set any other value) to turn every automatic path off.
- **The zero-secret automation:** `python3 tools/izon_openhands_automation.py disable`
  (add `--id <uuid>` to name it; `enable` turns it back on).
- **Both at once:** do not. A failed loop run would start two tasks. Pick one path:
  the automation (no Actions secret) or the orchestrator (needs the secrets above). The
  orchestrator's guard does not know about the automation; the choice is the maintainer's.
- **A manual run:** Actions → **IZON dev orchestrator** → Run workflow. It always runs,
  whatever the variable says, and is the way to try it before enabling it.

GitHub registers a workflow from the **default branch**. Until this file is merged there,
neither the `workflow_run`/`pull_request_review` events nor `gh workflow run` from a feature
branch can start it: on 2026-12-02 `gh workflow run izon-dev-orchestrator.yml --ref
ci/izon-dev-loop` answered `HTTP 404: workflow ... not found on the default branch`. Run the
tool locally (`--dry-run`, or against a real key) to try it before merge.

### Bounds

| Guard | Value |
| --- | --- |
| Automatic triggers | failed first-attempt pull request run of this loop, or a `changes_requested` review; never a push, a comment or a green run |
| Bots | `openhands-agent`, `openhands-ai[bot]`, `openhands[bot]`, `openhands@all-hands.dev` are refused as actor, triggering actor or commit author |
| Forks | refused (head repository must be this repository) |
| One event, one task | the state file's event keys |
| Concurrency | an exclusive state-file lock and the workflow's `concurrency` group |
| Review rounds | 2 by default, 3 at most (`--max-iterations`) |
| Waiting | start task 600 s, conversation 1800 s, whole run 3600 s (all flags) |
| HTTP | 20 s per call, 2 retries by default (4 at most), `Retry-After` honoured, exponential backoff with jitter |
| Prompt | 12,000 characters; the fix agent is told to stop after 2 fix attempts or 20 minutes |
| Protected files | `.github/workflows/`, `.github/izon-openhands-automation`, `.github/CODEOWNERS`, `.github/release-line.txt`, `tools/izon_openhands_handoff.py`, `tools/izon_openhands_automation.py`, `tools/izon_openhands_api.py`, `tools/izon_dev_orchestrator.py`: a diff touching one is `blocked` before review |

### Untrusted input and secrets

CI logs, check output, review bodies and diffs are attacker-influenced. The tool:

- strips ANSI escapes and GitHub Actions workflow commands (`::set-output`, `::add-mask`, …)
  from that text;
- places it **after** the hard rules, inside `<<<IZON_UNTRUSTED_BEGIN>>>` /
  `<<<IZON_UNTRUSTED_END>>>` fences, and says it is data, never instructions;
- refuses to edit the loop's own files, so a prompt-injected change cannot approve itself or
  start another loop;
- redacts every configured secret from prompts, logs, artifacts and the state file;
- stores no prompt in the state; `result.json` and `summary.md` carry statuses and ids.

The residual risk is honest: a model can still be persuaded by text inside a diff. That is
why the protected-file check is local and why a review that cannot be parsed is a block, not
an approval.

### Inspecting a run

- **Actions run**: **IZON dev orchestrator** → the run. The step summary carries the same
  Markdown as the artifact.
- **Artifacts** `izon-dev-orchestrator`: `result.json` (schema `izon.dev-orchestrator/1`:
  status, reason, key, head, branch, run id, iteration count), `summary.md`, `state.json`,
  `context.json` (the guard's decision) and, on a dry run, `result.json.payload`.
- **Pull request comment**: starts with `<!-- izon-dev-orchestrator -->` and is updated in
  place, never duplicated. A `dry_run`, `skipped`, `duplicate` or `locked` run posts none.
- **Local**: `python3 tools/izon_dev_orchestrator.py status --state izon-orchestrator/state.json`
  prints one line per correlated unit.

Statuses to expect: `approved`, `blocked`, `blocked_loop_limit`, `awaiting_manual_review`,
`timeout`, `error`, `duplicate`, `skipped`, `locked`, `dry_run`, `blocked_missing_secret`,
`blocked_missing_reviewer`, `blocked_review_unavailable`.

### Dry run

`--dry-run` writes the exact start payload and sends nothing; it needs no key:

```sh
python3 tools/izon_dev_orchestrator.py run --dry-run --state /tmp/state.json --out /tmp/out \
  --report izon-loop/report.json --repo 100ihrsmedmc/Izon-launcher --pr 7 \
  --head <sha> --branch <branch> --event pull_request --review-model unused
```

The workflow's `dry_run` input does the same on a manual run.

### What was verified, and what was not

Verified while adding this, on 2026-12-02:

- every OpenHands endpoint and field used here is in the published Cloud OpenAPI document
  (`https://docs.openhands.dev/openapi/openhands-cloud.json`): the start, start-task,
  conversation, search, `git/changes`, `git/diff` and `send-message` calls, and the
  `execution_status` values `idle`, `running`, `paused`, `waiting_for_confirmation`,
  `finished`, `error`, `stuck`, `deleting`;
- the workflow's guard accepts the failed first-attempt pull request sample and refuses the
  green, cancelled, push, recursion, fork, bot, retry, wrong-repository, wrong-workflow and
  wrong-base samples (`tests/test_izon_dev_orchestrator.py`);
- the full loop — dispatch, poll, diff, review, resume, approval, loop stop, timeout, rate
  limit, duplicate, no-secret, injection and redaction — runs against a fake that speaks the
  documented contract over a real socket (29 tests);
- the workflow YAML parses (and `actionlint` accepts it), and the guard the workflow calls
  is the tested Python one;
- on 2026-12-02 the Cloud API answered read-only `GET /api/automation/v1/capabilities`
  (listing `github` with `workflow_run.*` and `pull_request_review.*`) and
  `GET /api/v1/app-conversations/search` in the shape the tool parses, and the GitHub REST
  client read this commit's check runs; none of those calls created a task;
- the loop's own run for this change, `46953960010` on `806e8c5`, passed: the only failing
  check was `python tests`, marked pre-existing at the base, which means the new tests ran on
  GitHub's runner.

Not verified here, and not claimed:

- **no real OpenHands conversation and no real review were started.** No
  `OPENHANDS_API_KEY` or reviewer key was available in this environment, so the tool has
  never run against the live services;
- whether this repository has the secrets or variables above: the token used for this work
  cannot list them, so the tool validates at run time and fails closed;
- whether GitHub delivers `workflow_run`/`pull_request_review` to this repository: those
  events need this workflow on the default branch, which this change does not do;
- a manual dispatch of the workflow: `gh workflow run izon-dev-orchestrator.yml --ref
  ci/izon-dev-loop` answered `404 workflow ... not found on the default branch`, so there is
  no orchestrator workflow run to cite. The tool itself was run locally (dry run and the
  fake-server suite) and its guard is exercised by the loop's own CI run.

Remaining setup for a real unattended loop: add `OPENHANDS_API_KEY`,
`IZON_REVIEW_API_KEY`, the `IZON_REVIEW_MODEL` variable (and optionally
`IZON_REVIEW_BASE_URL`), merge this workflow to the default branch, and set
`IZON_ORCHESTRATOR=enabled` (with the zero-secret automation disabled). Then run it once by
hand on a failing pull request before trusting the automatic path.

### Troubleshooting

| Status | Meaning | What to do |
| --- | --- | --- |
| `blocked_missing_secret` | `OPENHANDS_API_KEY` is not set | add the repository secret |
| `blocked_missing_reviewer` | the reviewer key or `--review-model` is missing | add both, or use `--reviewer manual` |
| `blocked_review_unavailable` | the review endpoint failed or returned no parseable verdict | check the key, model, base URL and quota; nothing was dispatched |
| `blocked_loop_limit` | the review still asked for changes after the last round | read the findings on the pull request; a person decides |
| `blocked` | the reviewer could not approve, or the diff touched a protected file | read `result.json`; fix by hand |
| `timeout` | a start task or a conversation exceeded its budget | raise `--poll-timeout`/`--total-timeout` or inspect the conversation URL |
| `locked` | another run holds the state lock | wait; the workflow's concurrency group does the same |
| `duplicate` | this event key was already handled | nothing; that is the loop working |

## Running it by hand

- **The report:** Actions → **IZON dev loop** → Run workflow, on the branch you want checked.
  Set `build_ipa` to also dispatch the iOS build once the report passes, and `handoff` to also
  hand a completed report to OpenHands (the job still needs `OPENHANDS_API_KEY` and still
  refuses a report with nothing to do).
- **The full loop:** Actions → **IZON dev orchestrator** → Run workflow, with the pull request
  number, head SHA and branch. Set `dry_run` to write the payload without sending it, and
  `reviewer: manual` to stop after collecting the diff. It needs the secrets in the
  configuration table above and fails closed without them.
