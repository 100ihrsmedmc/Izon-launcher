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
  base, changed files, every check's status and seconds), `report.md`, and one log per check.
- **Pull request comment**: the same Markdown, updated in place. The body starts with
  `<!-- izon-dev-loop -->`, which is how the next run finds it; there is never more than one.

`report.json` is the handoff: a reviewer reads `passed`, `checks[].status` and
`changed_files`, and knows whether to look at the diff.

## Safety

- One run per pull request or branch (`concurrency`), a newer push replacing the running one.
- The comment cannot start the loop: the workflow listens to `pull_request` and `push`, not to
  `issue_comment`, and the comment is posted by the workflow's own token.
- `permissions` is the minimum: read for the contents, actions and checks, write for the pull
  request comment only.
- The IPA job is separate, needs a passing report, and only starts on `workflow_dispatch` with
  `build_ipa` set. It dispatches `ios.yml` rather than copying it, publishes no release, and
  needs no signing secret: the project's IPA is unsigned by design
  (`CODE_SIGNING_ALLOWED=NO`).

## The OpenHands and ChatGPT boundary

**No OpenHands webhook, API or GitHub App is configured or documented in this repository.** A
search of the tree finds `openhands` only as branch-name globs (`ios-port, 'izon/**',
'openhands/**'` in `simulator.yml` and `ios/TESTING.md`). So this loop does not call OpenHands,
and it cannot wake a ChatGPT conversation: a GitHub event cannot resume a chat, and nothing here
pretends otherwise.

What the loop does give an agent is the handoff it needs to resume cheaply: `report.json` names
the commit, the changed files and the failing check, and the comment carries the same in
Markdown. An agent that is already running on the branch — an OpenHands conversation, a
reviewer, a person — reads that instead of re-deriving it.

If an OpenHands integration is set up later, these are the pieces, none of which exists today:

| Piece | Where it goes | Notes |
| --- | --- | --- |
| `OPENHANDS_WEBHOOK_SECRET` | repository secret | the HMAC secret of a custom webhook, if one is registered for this repository |
| `OPENHANDS_API_KEY` | repository secret | only if a job calls the OpenHands API to start a conversation |
| the automation itself | OpenHands automations | an event trigger on `workflow_run.completed` filtered to this workflow, or on `pull_request` |

Do not add either secret until an integration exists: a secret that nothing reads is a liability.
The workflow needs no secret today beyond the token GitHub gives every run.

## Running it by hand

Actions → **IZON dev loop** → Run workflow, on the branch you want checked. Set `build_ipa` to
also dispatch the iOS build once the report passes.
