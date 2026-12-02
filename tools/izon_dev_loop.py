#!/usr/bin/env python3
"""The IZON development loop: the source checks, one machine-readable report.

Runs the checks `.github/workflows/ci.yml` runs before it needs Rust - the repository's own
tools and the Python tests - so a reviewer gets a pass/fail gate without building the game.
The Rust checks stay in `ci.yml` and the IPA in `ios.yml`; the loop reads their conclusions
(`.github/workflows/izon-dev-loop.yml`) instead of running them again.

A check that fails is run once more with the base commit checked out: a failure the change did
not cause is reported as `pre_existing` and does not fail the gate, so the gate means "this
change broke something", not "this fork's README predates a test".

Usage: python3 tools/izon_dev_loop.py --out izon-loop [--base HEAD^1] [--head HEAD]
Exit: 0 when no check the change could reach failed, 1 otherwise.
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

# Copied from `.github/workflows/ci.yml`'s verify job. A check the repository adds there
# belongs here too; this list is the only place the loop names a command. `takes` is the flag
# the check compares with a base; `requires` names a program it needs, so a runner without it
# reports `unavailable` rather than `fail`.
CHECKS = [
    ("public tree", ["tools/check_public_tree.py"], "range", None),
    ("layers", ["tools/check_layers.py"], "base", "cargo"),
    ("built-in addresses", ["tools/check_addresses.py"], "base", None),
    ("big files", ["tools/check_file_size.py"], "base", None),
    ("python tests", ["-m", "unittest", "discover", "-s", "tests", "-v"], None, None),
]

ROOT = Path(__file__).resolve().parents[1]


def argv_for(command: list[str], takes: str | None, base: str, head: str) -> list[str]:
    argv = [sys.executable, *command]
    if takes == "base" and base:
        argv += ["--base", base]
    if takes == "range" and base:
        argv += ["--range", f"{base}..{head}"]
    return argv


def execute(argv: list[str], cwd: Path) -> tuple[int, str, float]:
    started = time.time()
    result = subprocess.run(argv, capture_output=True, text=True, cwd=cwd)
    return (
        result.returncode,
        (result.stdout + result.stderr)[-200_000:],
        round(time.time() - started, 2),
    )


def run(name, command, takes, requires, base, head) -> dict:
    print(f"::group::{name}", flush=True)
    entry = {
        "name": name,
        "command": " ".join(["python3", *command]),
        "takes": takes,
        "requires": requires,
    }
    if requires and shutil.which(requires) is None:
        print(f"unavailable: `{requires}` is not installed on this runner", flush=True)
        print("::endgroup::", flush=True)
        return {**entry, "status": "unavailable", "reason": f"`{requires}` is not installed",
                "seconds": 0.0, "output": ""}
    code, output, seconds = execute(argv_for(command, takes, base, head), ROOT)
    print(output, flush=True)
    print("::endgroup::", flush=True)
    return {
        **entry,
        "status": "pass" if code == 0 else "fail",
        "exit_code": code,
        "seconds": seconds,
        "output": output,
    }


def fails_at_base(check: dict, base: str) -> bool | None:
    """Whether the same check fails with `base` checked out; None when it cannot be told."""
    if not base:
        return None
    with tempfile.TemporaryDirectory() as tmp:
        tree = Path(tmp) / "base"
        added = subprocess.run(
            ["git", "worktree", "add", "--detach", str(tree), base],
            capture_output=True,
            text=True,
            cwd=ROOT,
        )
        if added.returncode != 0:
            return None
        try:
            code, _, _ = execute(
                argv_for(check["command"].split()[1:], check["takes"], base, base), tree
            )
            return code != 0
        finally:
            subprocess.run(
                ["git", "worktree", "remove", "--force", str(tree)],
                capture_output=True,
                cwd=ROOT,
            )


def changed_files(base: str, head: str) -> list[str]:
    if not base:
        return []
    result = subprocess.run(
        ["git", "diff", "--name-only", f"{base}..{head}"], capture_output=True, text=True
    )
    return [line for line in result.stdout.splitlines() if line]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", default="izon-loop")
    parser.add_argument("--base", default="")
    parser.add_argument("--head", default="HEAD")
    parser.add_argument("--ref", default=os.environ.get("GITHUB_REF_NAME", ""))
    args = parser.parse_args()

    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    checks = [run(*check, args.base, args.head) for check in CHECKS]

    for check in checks:
        if check["status"] == "fail":
            check["pre_existing"] = fails_at_base(check, args.base)

    blocking = [c for c in checks if c["status"] == "fail" and c["pre_existing"] is not True]
    passed = not blocking
    commit = subprocess.run(
        ["git", "rev-parse", "HEAD"], capture_output=True, text=True, cwd=ROOT
    ).stdout.strip()
    report = {
        "schema": "izon.dev-loop/1",
        "generated_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "ref": args.ref,
        "base": args.base,
        "head": args.head,
        "commit": commit,
        "passed": passed,
        "checks": [{k: v for k, v in c.items() if k != "output"} for c in checks],
        "changed_files": changed_files(args.base, args.head),
    }

    for check in checks:
        (out / f"{check['name'].replace(' ', '-')}.log").write_text(check["output"])
    (out / "report.json").write_text(json.dumps(report, indent=2) + "\n")

    mark = {"pass": "pass", "fail": "**FAIL**", "unavailable": "unavailable"}
    lines = [
        "<!-- izon-dev-loop -->",
        f"### IZON dev loop: {'passed' if passed else 'failed'}",
        "",
        f"`{commit[:12]}` on `{args.ref}`"
        + (f", against `{args.base[:12]}`" if args.base else ""),
        "",
        "| check | result | seconds | note |",
        "| --- | --- | --- | --- |",
    ]
    for check in checks:
        note = ""
        if check.get("pre_existing") is True:
            note = "pre-existing at the base commit"
        elif check.get("pre_existing") is False:
            note = "**caused by this change**"
        elif check["status"] == "unavailable":
            note = check["reason"]
        lines.append(
            f"| {check['name']} | {mark[check['status']]} | {check['seconds']} | {note} |"
        )
    lines += [
        "",
        "The Rust checks are `checks` (`.github/workflows/ci.yml`); the IPA is `iOS`"
        " (`.github/workflows/ios.yml`). This loop reads their conclusions and does not run them.",
        "",
        f"Artifact: `izon-dev-loop-report` on this run. Files changed: {len(report['changed_files'])}.",
    ]
    (out / "report.md").write_text("\n".join(lines) + "\n")
    print("\n".join(lines), flush=True)
    return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
