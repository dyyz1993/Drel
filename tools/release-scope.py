#!/usr/bin/env python3
"""Say how much of CI a release must pass before drel.app is published.

The user set the rule on 2026-12-20: a small release is tested for what it
changed, a big one gets the full regression.

    patch  the marketing version changes only in its third part (1.5.8 → 1.5.9,
           or a new build of the same version). The release notes gate already
           demands a Scope / Verified / Evidence record for every entry, so
           the gate asks for the CI jobs that do not run the simulator suites.
    full   the major or minor part changes (1.5.9 → 1.6.0, 1.9.9 → 2.0.0), or
           there is no earlier release to compare with. Every CI job must pass,
           the simulator suites included.

Usage:
    python3 tools/release-scope.py [--changelog CHANGELOG.md] [--version 1.5.9]

Prints `patch` or `full`. The version is the one given (a tag such as
v1.5.9+187 is accepted) or the newest one in the changelog; the release it
follows is the next heading below it.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

HEADING = re.compile(r"^## \[(\d+)\.(\d+)\.(\d+)\]", re.MULTILINE)
VERSION = re.compile(r"^v?(\d+)\.(\d+)\.(\d+)(?:\+\d+)?$")


def releases(changelog: str) -> list[tuple[int, int, int]]:
    return [(int(m[0]), int(m[1]), int(m[2])) for m in HEADING.findall(changelog)]


def scope(version: tuple[int, int, int], previous: tuple[int, int, int] | None) -> str:
    """`full` when the major or minor part moves, or there is nothing to compare."""
    if previous is None or version[:2] != previous[:2]:
        return "full"
    return "patch"


def resolve_version(text: str) -> tuple[int, int, int]:
    matched = VERSION.match(text.strip())
    if not matched:
        raise SystemExit(f"not a marketing version: {text}")
    return (int(matched[1]), int(matched[2]), int(matched[3]))


def describe(version: tuple[int, int, int], previous: tuple[int, int, int] | None) -> str:
    name = ".".join(str(part) for part in version)
    verdict = scope(version, previous)
    if previous is None:
        return f"release {name} has no earlier release in the changelog: {verdict}"
    before = ".".join(str(part) for part in previous)
    kind = "changes the major or minor part" if verdict == "full" else "changes only the patch part"
    return f"release {name} follows {before} and {kind}: {verdict}"


def main() -> int:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument("--changelog", default="CHANGELOG.md")
    parser.add_argument("--version", help="the release being published; default: the newest in the changelog")
    options = parser.parse_args()

    try:
        text = Path(options.changelog).read_text(encoding="utf-8")
    except OSError as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1
    listed = releases(text)
    if options.version:
        version = resolve_version(options.version)
        if version not in listed:
            print(f"FAIL: {options.version} has no section in {options.changelog}", file=sys.stderr)
            return 1
        previous = listed[listed.index(version) + 1] if listed.index(version) + 1 < len(listed) else None
    elif listed:
        version, previous = listed[0], (listed[1] if len(listed) > 1 else None)
    else:
        print(f"FAIL: no release heading in {options.changelog}", file=sys.stderr)
        return 1

    print(describe(version, previous), file=sys.stderr)
    print(scope(version, previous))
    return 0


if __name__ == "__main__":
    sys.exit(main())
