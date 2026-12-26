#!/usr/bin/env python3
"""The simulator jobs end by their steps' limits, not by the job's own.

A job stopped by its own time limit leaves nothing to read: on 2026-12-19 six
smoke jobs ended that way without a log, a report or a named failing test, and
on 2026-12-20 a smoke leg ran its two hours out in one upload step, before its
report. So in the two jobs that run the UI tests, every step from the test
step on has a time limit, and the limits of those steps, with the minutes the
setup and the runner's own teardown may take, stay under the job's limit for
each leg of its matrix. A runner that stops answering then costs the job
minutes per step, and the job still publishes its report and its log.

A step before the tests that has a limit of its own — the smoke legs build the
app in one, since 2026-12-26 — is part of that sum, and a step before the tests
that is not one of the setup's must have a limit: the setup's minutes are not
room for a build.

The workflow is read line by line, for what this file needs: a job's
`timeout-minutes`, the `timeout` of each matrix leg, and each step's `name`
and `timeout-minutes`. No YAML package — the macOS runner image has none.

Usage:
    python3 tools/verify-ci-time-budget.py [<workflow>]
"""

from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
WORKFLOW = ROOT / ".github/workflows/ci.yml"

# The jobs that run the UI tests, and the step in each that runs them.
TEST_STEPS = {
    "smoke-tests": "Run Smoke Tests (retry what has not passed)",
    "ui-fidelity": "Run UI Fidelity Tests (retry what has not passed)",
}

# What the steps before the test may take. In the hosted runs measured on
# 2026-12-15 and 2026-12-20 they took at most seven minutes — the project
# setup 3:14 and the simulator's preparation 5:47 were the longest single
# steps. They have no limits of their own; every simulator call in them
# does (tools/ci-simulator.sh).
SETUP_MINUTES = 12

# The steps those minutes are for. Any other step before the tests — a build,
# an upload — brings a `timeout-minutes` of its own, which is added to the
# sum; without one the check names it.
SETUP_STEPS = {None, "Download DerivedData", "Setup Project", "Cleanup & Prepare Simulator"}

# What the runner's own closing takes after the last step of the workflow:
# the checkout action's post step and the job's completion. On 2026-12-20,
# on a runner that was starved, they took 7 to 20 and more than 25 minutes:
# both smoke legs finished their last step at 177 minutes, and the job's
# limit of 200 cut the completion — which left no job log behind.
TEARDOWN_MINUTES = 30

JOB_ID = re.compile(r"^  ([A-Za-z0-9_-]+):\s*$")
JOB_KEY = re.compile(r"^    ([A-Za-z-]+):(?:\s+(.*))?$")
LEG_TIMEOUT = re.compile(r"^            timeout:\s+(\d+)\s*$")
STEP_START = re.compile(r"^      -(?: (.*))?$")
STEP_KEY = re.compile(r"^        ([A-Za-z-]+):(?:\s+(.*))?$")
BLOCK_SCALAR = re.compile(r"^[|>][-++]?$")


def unquote(value: str) -> str:
    value = value.strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
        return value[1:-1]
    return value


def read(path: pathlib.Path) -> dict[str, dict]:
    """The jobs of a workflow: each one's limit, its matrix legs' limits, its steps."""
    jobs: dict[str, dict] = {}
    job: dict | None = None
    step: dict | None = None
    scalar = False  # inside a block scalar, whose lines are not structure
    for line in path.read_text(encoding="utf-8").splitlines():
        if scalar:
            # A block scalar's lines are indented deeper than its key (eight
            # spaces); the first line that is not ends it.
            if not line.strip() or line.startswith(" " * 10):
                continue
            scalar = False
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        found = JOB_ID.match(line)
        if found:
            job = jobs.setdefault(found.group(1), {"limit": None, "legs": [], "steps": []})
            step = None
            continue
        if job is None:
            continue
        found = LEG_TIMEOUT.match(line)
        if found:
            job["legs"].append(int(found.group(1)))
            continue
        if line.startswith("      -") and (len(line) == 7 or line[7] == " "):
            step = {"name": None, "limit": None}
            job["steps"].append(step)
            first = unquote(line[7:])
            if first.startswith("name:"):
                step["name"] = unquote(first[len("name:") :])
            continue
        found = STEP_KEY.match(line)
        if found and step is not None:
            key, value = found.group(1), found.group(2) or ""
            if key == "timeout-minutes":
                step["limit"] = value.strip()
            elif key == "name" and step["name"] is None:
                step["name"] = unquote(value)
            elif BLOCK_SCALAR.match(value.strip()):
                scalar = True
            continue
        found = JOB_KEY.match(line)
        if found and found.group(1) == "timeout-minutes":
            job["limit"] = (found.group(2) or "").strip()
            step = None
    return jobs


def minutes(value: str | None) -> int | None:
    return int(value) if value is not None and value.isdigit() else None


def job_limits(job: dict) -> list[int]:
    """The job's limit, or the limit of each leg when it comes from the matrix."""
    if "matrix." in (job["limit"] or ""):
        return job["legs"]
    single = minutes(job["limit"])
    return [single] if single is not None else []


def tally(word: str, items: list) -> str:
    """`3 later steps 19`: how many steps, and what their limits add up to."""
    return f"{len(items)} {word}{'' if len(items) == 1 else 's'} {sum(minutes(item['limit']) or 0 for item in items)}"


def check(path: pathlib.Path) -> list[str]:
    failures: list[str] = []
    jobs = read(path)
    for job_id, test_name in TEST_STEPS.items():
        job = jobs.get(job_id)
        if job is None:
            failures.append(f"{job_id}: no such job in the workflow")
            continue
        steps = job["steps"]
        index = next((i for i, item in enumerate(steps) if item["name"] == test_name), None)
        if index is None:
            failures.append(f'{job_id}: no step named "{test_name}"')
            continue
        test_limit = minutes(steps[index]["limit"])
        if test_limit is None:
            failures.append(f'{job_id}: "{test_name}" has no timeout-minutes')
        earlier = steps[:index]
        counted = [item for item in earlier if minutes(item["limit"]) is not None]
        for item in earlier:
            if item["name"] not in SETUP_STEPS and minutes(item["limit"]) is None:
                failures.append(f'{job_id}: "{item["name"]}" comes before the tests and has no timeout-minutes')
        later = steps[index + 1 :]
        for item in later:
            if minutes(item["limit"]) is None:
                failures.append(f'{job_id}: "{item["name"]}" comes after the tests and has no timeout-minutes')
        after = sum(minutes(item["limit"]) or 0 for item in later)
        limits = job_limits(job)
        if not limits:
            failures.append(f"{job_id}: its time limit is neither a number nor a matrix leg's")
        total = sum(minutes(item["limit"]) or 0 for item in counted) + (test_limit or 0) + after + SETUP_MINUTES + TEARDOWN_MINUTES
        tight = sorted({limit for limit in limits if total > limit})
        if tight:
            lead = f"the {len(counted)} step{'s' if len(counted) != 1 else ''} before the tests, " if counted else ""
            failures.append(
                f"{job_id}: {lead}the test step, the {len(later)} steps after it, the setup and the runner's "
                f"teardown may take {total} minutes in a job limited to {', '.join(str(limit) for limit in tight)}"
            )
        print(
            f"{job_id}: test {test_limit} + {tally('earlier step', counted)} + {len(later)} later steps {after}"
            f" + setup {SETUP_MINUTES} + teardown {TEARDOWN_MINUTES} = {total},"
            f" against the job's {', '.join(str(limit) for limit in limits) or 'missing limit'}"
        )
    return failures


def main() -> int:
    path = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else WORKFLOW
    if not path.is_file():
        print(f"{path} is missing.", file=sys.stderr)
        return 1
    print(f"Workflow: {path}")
    failures = check(path)
    print()
    if failures:
        for failure in failures:
            print(f"FAIL {failure}")
        print(f"\nSummary: 0 passed, {len(failures)} failed.")
        return 1
    print("\nSummary: all checks passed.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
