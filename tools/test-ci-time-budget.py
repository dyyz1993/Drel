#!/usr/bin/env python3
"""Prove ``verify-ci-time-budget.py`` against small workflows.

The rule: in the jobs that run the UI tests, every step from the test step on
has a time limit, and the limits with the setup and the runner's own teardown
stay under the job's — for each leg of a matrix on its own. A step before the
tests that has a limit of its own — the smoke legs' build — is counted too,
and one that is not a setup step must have one. These cases pin what the check
refuses, and that it reads a step's limit wherever in the step it stands and
takes a script's lines for what they are.

Usage:
    python3 tools/test-ci-time-budget.py
"""

from __future__ import annotations

import pathlib
import subprocess
import sys
import tempfile

TOOL = pathlib.Path(__file__).resolve().parent / "verify-ci-time-budget.py"
TEST_STEPS = {
    "smoke-tests": "Run Smoke Tests (retry what has not passed)",
    "ui-fidelity": "Run UI Fidelity Tests (retry what has not passed)",
}
FITTING = [("Upload Test Results", "10"), ("Scan Crash Logs", "8")]


def job(
    job_id: str,
    limit: str = "120",
    test: str | None = "50",
    later: list[tuple[str, str | None]] | None = None,
    legs: list[int] | None = None,
    test_name: str | None = None,
    earlier: list[tuple[str, str | None]] | None = None,
) -> str:
    """One job shaped like the real ones: the same indentation, a script with a
    comment and a matrix-like line in it, and a last step whose limit follows
    its script. `earlier` are steps between the setup and the tests."""
    lines = [f"  {job_id}:", f"    timeout-minutes: {limit}"]
    if legs is not None:
        lines += ["    strategy:", "      matrix:", "        include:"]
        for leg in legs:
            lines += [f"          - title: leg {leg}", f"            timeout: {leg}"]
    lines += [
        "    steps:",
        "      - uses: actions/checkout@v4",
        "      - name: Setup Project",
        "        run: |",
        "          make ready",
    ]
    for name, step_limit in earlier or []:
        lines.append(f"      - name: {name}")
        if step_limit is not None:
            lines.append(f"        timeout-minutes: {step_limit}")
        lines += ["        run: |", "          xcodebuild build-for-testing"]
    lines.append(f"      - name: {test_name or TEST_STEPS[job_id]}")
    if test is not None:
        lines.append(f"        timeout-minutes: {test}")
    lines += [
        "        env:",
        "          CI: 'true'",
        "        run: |",
        "          xcodebuild test",
        "            timeout: 999",
        "          # a comment inside the script",
    ]
    for name, step_limit in later if later is not None else FITTING:
        lines.append(f"      - name: {name}")
        if step_limit is not None:
            lines.append(f"        timeout-minutes: {step_limit}")
        lines += ["        if: always()", "        run: |", "          echo done"]
    lines += ["      - name: Last Step", "        run: |", "          echo last", "        timeout-minutes: 1"]
    return "\n".join(lines)


def workflow(*jobs: str) -> str:
    return "name: ci\non: push\njobs:\n" + "\n".join(jobs) + "\n"


def main() -> int:
    failures: list[str] = []

    def case(name: str, condition: bool, detail: str = "") -> None:
        status = "ok" if condition else "FAIL"
        print(f"  [{status}] {name}" + (f" — {detail}" if detail and not condition else ""))
        if not condition:
            failures.append(name)

    with tempfile.TemporaryDirectory() as directory:
        work = pathlib.Path(directory)

        def check(text: str) -> subprocess.CompletedProcess:
            path = work / "ci.yml"
            path.write_text(text, encoding="utf-8")
            return subprocess.run([sys.executable, str(TOOL), str(path)], capture_output=True, text=True)

        def refused(finished: subprocess.CompletedProcess) -> list[str]:
            return [line for line in finished.stdout.splitlines() if line.startswith("FAIL ")]

        good = job("smoke-tests", legs=None) + "\n" + job("ui-fidelity", limit="130")
        finished = check(workflow(good))
        case(
            "limits that fit pass, with the last step's read after its script",
            finished.returncode == 0 and "Summary: all checks passed." in finished.stdout and "test 50 + 0 earlier steps 0 + 3 later steps 19 + setup 12 + teardown 30 = 111" in finished.stdout,
            f"exit={finished.returncode} out={finished.stdout!r} err={finished.stderr!r}",
        )

        finished = check(
            workflow(
                job("smoke-tests", limit="130", earlier=[("Build for testing", "40")]) + "\n" + job("ui-fidelity", limit="130")
            )
        )
        case(
            "a limited step before the tests is counted in the budget",
            finished.returncode == 1
            and refused(finished)
            == ["FAIL smoke-tests: the 1 step before the tests, the test step, the 3 steps after it, the setup and the runner's teardown may take 151 minutes in a job limited to 130"],
            f"exit={finished.returncode} out={finished.stdout!r}",
        )

        finished = check(
            workflow(
                job("smoke-tests", limit="160", earlier=[("Build for testing", "40")]) + "\n" + job("ui-fidelity", limit="130")
            )
        )
        case(
            "and is on the line when it fits",
            finished.returncode == 0
            and "test 50 + 1 earlier step 40 + 3 later steps 19 + setup 12 + teardown 30 = 151, against the job's 160" in finished.stdout,
            f"exit={finished.returncode} out={finished.stdout!r}",
        )

        finished = check(
            workflow(
                job("smoke-tests", limit="160", earlier=[("Build for testing", None)]) + "\n" + job("ui-fidelity", limit="130")
            )
        )
        case(
            "a step before the tests that has no limit is refused by name; the setup steps are the exception",
            finished.returncode == 1
            and refused(finished) == ['FAIL smoke-tests: "Build for testing" comes before the tests and has no timeout-minutes'],
            f"exit={finished.returncode} out={finished.stdout!r}",
        )

        finished = check(
            workflow(
                job(
                    "smoke-tests",
                    limit="${{ matrix.timeout }}",
                    legs=[200, 150],
                    earlier=[("Build for testing", "40"), ("Upload the build log", "5")],
                )
                + "\n"
                + job("ui-fidelity", limit="130")
            )
        )
        case(
            "every limited step before the tests is counted, for each matrix leg on its own",
            finished.returncode == 1
            and refused(finished)
            == ["FAIL smoke-tests: the 2 steps before the tests, the test step, the 3 steps after it, the setup and the runner's teardown may take 156 minutes in a job limited to 150"]
            and "test 50 + 2 earlier steps 45 + 3 later steps 19 + setup 12 + teardown 30 = 156, against the job's 200, 150" in finished.stdout,
            f"exit={finished.returncode} out={finished.stdout!r}",
        )

        finished = check(workflow(job("smoke-tests", later=[("Upload Test Results", None)]) + "\n" + job("ui-fidelity", limit="130")))
        case(
            "a step after the tests without a limit is refused by name",
            finished.returncode == 1
            and refused(finished) == ['FAIL smoke-tests: "Upload Test Results" comes after the tests and has no timeout-minutes'],
            f"exit={finished.returncode} out={finished.stdout!r}",
        )

        finished = check(workflow(job("smoke-tests", test=None) + "\n" + job("ui-fidelity", limit="130")))
        case(
            "a test step without a limit is refused",
            finished.returncode == 1
            and refused(finished) == ['FAIL smoke-tests: "Run Smoke Tests (retry what has not passed)" has no timeout-minutes'],
            f"exit={finished.returncode} out={finished.stdout!r}",
        )

        finished = check(workflow(job("smoke-tests", limit="110") + "\n" + job("ui-fidelity", limit="110")))
        case(
            "limits that overrun the job are refused with the numbers, once per limit",
            finished.returncode == 1
            and all(
                line in refused(finished)
                for line in (
                    "FAIL smoke-tests: the test step, the 3 steps after it, the setup and the runner's teardown may take 111 minutes in a job limited to 110",
                    "FAIL ui-fidelity: the test step, the 3 steps after it, the setup and the runner's teardown may take 111 minutes in a job limited to 110",
                )
            )
            and len(refused(finished)) == 2,
            f"exit={finished.returncode} out={finished.stdout!r}",
        )

        finished = check(
            workflow(job("smoke-tests", limit="${{ matrix.timeout }}", legs=[120, 110, 110]) + "\n" + job("ui-fidelity", limit="130"))
        )
        case(
            "each matrix leg is checked on its own, and a script's lines are not legs",
            finished.returncode == 1
            and refused(finished) == ["FAIL smoke-tests: the test step, the 3 steps after it, the setup and the runner's teardown may take 111 minutes in a job limited to 110"]
            and "against the job's 120, 110, 110" in finished.stdout,
            f"exit={finished.returncode} out={finished.stdout!r}",
        )

        finished = check(
            workflow(job("smoke-tests", test_name="Run the whole leg three times") + "\n" + job("ui-fidelity", limit="130"))
        )
        case(
            "a renamed test step is an error, not a pass",
            finished.returncode == 1
            and refused(finished) == ['FAIL smoke-tests: no step named "Run Smoke Tests (retry what has not passed)"'],
            f"exit={finished.returncode} out={finished.stdout!r}",
        )

        finished = check(workflow(job("smoke-tests")))
        case(
            "a job that is not in the workflow is an error",
            finished.returncode == 1 and refused(finished) == ["FAIL ui-fidelity: no such job in the workflow"],
            f"exit={finished.returncode} out={finished.stdout!r}",
        )

    print()
    if failures:
        print(f"FAIL: {len(failures)} of the ci-time-budget cases failed: {failures}")
        return 1
    print("PASS: all 11 ci-time-budget cases hold.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
