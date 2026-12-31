#!/usr/bin/env python3
"""Check the physical source directory of the DrelUITests target."""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "SuperAppUITests"
BASELINE = ROOT / "tools/architecture-lint-sleep-baseline.txt"
# Consume literals and comments as whole tokens, including trailing comments
# after a call. Count calls, not matching lines.
TOKENS = re.compile(
    r'//[^\n]*|/\*[\s\S]*?\*/|"""[\s\S]*?"""|"(?:\\.|[^"\\\n])*"'
    r'|(?P<wait>\b(?:u?sleep)\s*\()|(?P<skip>\bXCTSkip\s*\(\s*\))'
)


def check():
    files = sorted(SOURCE.rglob("*.swift"))
    if not files:
        sys.exit(f"ERROR no Swift files under {SOURCE}")
    limits = {}
    for line in BASELINE.read_text().splitlines():
        if line.strip() and not line.lstrip().startswith("#"):
            name, count = line.rsplit(maxsplit=1)
            limits[name] = int(count)

    total = excess = 0
    for path in files:
        name = path.relative_to(ROOT).as_posix()
        source = path.read_text()
        waits = []
        for hit in TOKENS.finditer(source):
            if hit.lastgroup == "wait":
                waits.append(hit.start())
            elif hit.lastgroup == "skip":
                line = source.count("\n", 0, hit.start()) + 1
                print(f"WARN {name}:{line} XCTSkip requires a reason")
        limit = limits.get(name, 0)
        total += len(waits)
        if len(waits) > limit:
            excess += len(waits) - limit
            print(f"ERROR {name} has {len(waits)} waits (limit {limit}). Use a condition.")
    print(f"UI tests: {len(files)} Swift files, {total} waits, {excess} over budget")
    return int(excess > 0)


if __name__ == "__main__":
    sys.exit(check())
