#!/usr/bin/env python3
"""Prove ``release-scope.py`` against small changelogs.

The rule is the user's (2026-12-20): a small release is tested for what it
changed, a big one gets the full regression. These cases pin where the line
falls — the third part of the version moves, or the major or minor part does —
and that anything the tool cannot place is never called small.

Usage:
    python3 tools/test-release-scope.py
"""

from __future__ import annotations

import pathlib
import subprocess
import sys
import tempfile

TOOL = pathlib.Path(__file__).resolve().parent / "release-scope.py"
CHANGELOG = "# Changelog\n\n" + "".join(
    f"## [{version}] — 2026-12-20\n\n- An entry. — Scope: `App` — Verified: simulator — Evidence: [r](docs/release/x.md)\n\n"
    for version in ("1.5.9", "1.5.8", "1.5.7", "1.5.1", "1.4.1", "1.0.1")
)
FIRST = "# Changelog\n\n## [1.0.0] — 2026-12-20\n\n- An entry.\n"


def main() -> int:
    failures: list[str] = []

    def case(name: str, condition: bool, detail: str = "") -> None:
        status = "ok" if condition else "FAIL"
        print(f"  [{status}] {name}" + (f" — {detail}" if detail and not condition else ""))
        if not condition:
            failures.append(name)

    with tempfile.TemporaryDirectory() as directory:
        work = pathlib.Path(directory)

        def scope(changelog: str, *arguments: str) -> subprocess.CompletedProcess:
            path = work / "CHANGELOG.md"
            path.write_text(changelog, encoding="utf-8")
            return subprocess.run(
                [sys.executable, str(TOOL), "--changelog", str(path), *arguments],
                capture_output=True,
                text=True,
            )

        finished = scope(CHANGELOG)
        case(
            "the newest release is compared with the one before it",
            finished.returncode == 0 and finished.stdout.strip() == "patch" and "1.5.9 follows 1.5.8" in finished.stderr,
            f"exit={finished.returncode} out={finished.stdout!r} err={finished.stderr!r}",
        )
        finished = scope(CHANGELOG, "--version", "1.4.1")
        case(
            "1.4.1 after 1.0.1 moves the minor part: full",
            finished.returncode == 0 and finished.stdout.strip() == "full" and "1.4.1 follows 1.0.1" in finished.stderr,
            f"exit={finished.returncode} out={finished.stdout!r} err={finished.stderr!r}",
        )
        finished = scope(CHANGELOG.replace("## [1.5.9]", "## [2.0.0]"))
        case(
            "2.0.0 after 1.5.8 moves the major part: full",
            finished.returncode == 0 and finished.stdout.strip() == "full",
            f"exit={finished.returncode} out={finished.stdout!r}",
        )
        finished = scope(CHANGELOG, "--version", "v1.5.8+190")
        case(
            "a tag with a build number names its marketing version",
            finished.returncode == 0 and finished.stdout.strip() == "patch" and "1.5.8 follows 1.5.7" in finished.stderr,
            f"exit={finished.returncode} out={finished.stdout!r} err={finished.stderr!r}",
        )
        finished = scope(CHANGELOG + "\n## [Unreleased]\n\n- In progress.\n")
        case(
            "an Unreleased heading is not a release",
            finished.returncode == 0 and finished.stdout.strip() == "patch" and "1.5.9 follows 1.5.8" in finished.stderr,
            f"exit={finished.returncode} out={finished.stdout!r} err={finished.stderr!r}",
        )
        finished = scope(FIRST)
        case(
            "a first release has nothing to compare with: full",
            finished.returncode == 0 and finished.stdout.strip() == "full" and "no earlier release" in finished.stderr,
            f"exit={finished.returncode} out={finished.stdout!r} err={finished.stderr!r}",
        )
        finished = scope(CHANGELOG, "--version", "9.9.9")
        case(
            "a version with no section is an error, not a guess",
            finished.returncode == 1 and finished.stdout == "" and "no section" in finished.stderr,
            f"exit={finished.returncode} out={finished.stdout!r} err={finished.stderr!r}",
        )
        finished = scope(CHANGELOG, "--version", "next")
        case(
            "something that is not a version is an error",
            finished.returncode != 0 and finished.stdout == "",
            f"exit={finished.returncode} out={finished.stdout!r}",
        )
        finished = scope("# Changelog\n\nNothing yet.\n")
        case(
            "a changelog without a release is an error",
            finished.returncode == 1 and "no release heading" in finished.stderr,
            f"exit={finished.returncode} err={finished.stderr!r}",
        )

    print()
    if failures:
        print(f"FAIL: {len(failures)} of the release-scope cases failed: {failures}")
        return 1
    print("PASS: all 9 release-scope cases hold.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
