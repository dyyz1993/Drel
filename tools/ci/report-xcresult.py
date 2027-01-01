"""Keep failing XCTest identifiers visible when PR builds omit artifacts."""

import json
import os
from pathlib import Path
import re
import sys


def summarize(data, suite, reports):
    passed, failed, skipped = (data[key + "Tests"] for key in ("passed", "failed", "skipped"))
    summary = f"{suite} — {passed} passed, {failed} failed, {skipped} skipped"
    print(f"::notice::{summary}")
    # The same test can fail at multiple assertions. Publish identifiers only,
    # never the assertion body, captured user data or arbitrary workflow commands.
    cases = []
    for item in data.get("testFailures") or []:
        name = item.get("testIdentifierString") or item.get("testName")
        if isinstance(name, str) and re.fullmatch(r"[A-Za-z0-9_./() -]{1,200}", name) and name.strip():
            cases.append(name.strip())
    names = list(dict.fromkeys(cases))
    if names:
        # One bounded annotation for the Checks API. The job summary has all names.
        shown = names[:16]
        more = f" (+{len(names) - len(shown)} more)" if len(names) > len(shown) else ""
        print(f"::notice::{suite} failed cases: {', '.join(shown)}{more}")
    for path in reports:
        if path:
            with open(path, "a", encoding="utf-8") as report:
                print(f"- {summary}", file=report)
                for name in names:
                    print(f"  - `{name}`", file=report)
    return passed > 0 and failed == 0 and data.get("result") == "Passed" and not data.get("testFailures")


if __name__ == "__main__":
    source, suite, output = sys.argv[1:]
    result = json.loads(Path(source).read_text())
    if not summarize(result, suite, [output, os.environ.get("GITHUB_STEP_SUMMARY")]):
        sys.exit(1)
