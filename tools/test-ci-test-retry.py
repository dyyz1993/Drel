#!/usr/bin/env python3
"""Prove ``ci-test-retry.py`` without Xcode or a simulator.

The hosted UI test jobs retry a failed attempt by running only what has not
passed yet. Two things carry that: the skip arguments read from an attempt's
result bundle, and the one report merged out of the per-attempt ones. These
cases pin both — in particular that only a passed case is ever skipped, and
that an unreadable bundle fails the command instead of naming nothing as if
that were a clean answer — and that a bundle xcodebuild never finished is
refused without a wait.

Usage:
    python3 tools/test-ci-test-retry.py
"""

from __future__ import annotations

import json
import os
import pathlib
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ElementTree

ROOT = pathlib.Path(__file__).resolve().parent.parent
TOOL = ROOT / "tools" / "ci-test-retry.py"
TARGET = "DrelUITests"


def test_case(suite: str, name: str, result: str, children: list[dict] | None = None) -> dict:
    node: dict = {
        "nodeType": "Test Case",
        "name": f"{name}()",
        "nodeIdentifier": f"{suite}/{name}()",
    }
    if result is not None:
        node["result"] = result
    if children:
        node["children"] = children
    return node


def test_suite(name: str, result: str, children: list[dict]) -> dict:
    return {"nodeType": "Test Suite", "name": name, "result": result, "children": children}


# The shape `xcrun xcresulttool get test-results tests` prints (Xcode 27): a
# plan, the bundle, suites, and the cases as `Suite/testMethod()`.
TREE = {
    "devices": [],
    "testNodes": [
        {
            "nodeType": "Test Plan",
            "name": "All tests",
            "result": "Failed",
            "children": [
                {
                    "nodeType": "UI testing bundle",
                    "name": "DrelUITests.xctest",
                    "result": "Failed",
                    "children": [
                        test_suite(
                            "DrelSmokeTests",
                            "Failed",
                            [
                                test_case("DrelSmokeTests", "testHomeLoads", "Passed"),
                                test_case(
                                    "DrelSmokeTests",
                                    "testInboxShowsArrivalTime",
                                    "Failed",
                                    [
                                        {
                                            "nodeType": "Failure Message",
                                            "name": 'XCTAssertEqual failed: ("21:52") '
                                            'is not equal to ("20:52")',
                                        }
                                    ],
                                ),
                                test_case("DrelSmokeTests", "testSettingsOpens", "Skipped"),
                                # The runner died inside this one; no result was recorded.
                                test_case("DrelSmokeTests", "testAboutShowsVersion", None),
                            ],
                        ),
                        test_suite(
                            "ScreenshotAnnotationEditorTests",
                            "Passed",
                            [
                                test_case(
                                    "ScreenshotAnnotationEditorTests", "testArrowRenders", "Passed"
                                )
                            ],
                        ),
                    ],
                }
            ],
        }
    ],
    "testPlanConfigurations": [],
}


def run(*arguments: str, xcresulttool: str = "", seconds: str = "") -> subprocess.CompletedProcess:
    environment = dict(os.environ)
    environment.pop("XCRESULTTOOL", None)
    environment.pop("XCRESULTTOOL_SECONDS", None)
    if xcresulttool:
        environment["XCRESULTTOOL"] = xcresulttool
    if seconds:
        environment["XCRESULTTOOL_SECONDS"] = seconds
    return subprocess.run(
        [sys.executable, str(TOOL), *arguments],
        capture_output=True,
        text=True,
        env=environment,
    )


def junit(cases: list[tuple[str, str]]) -> str:
    """An xcpretty junit report: one suite, `(test name, failure message)` pairs."""
    body = ""
    for name, message in cases:
        body += f'\n    <testcase classname="DrelSmokeTests" name="{name}" time="10.5">'
        if message:
            body += f'\n      <failure message="{message}">assertion text</failure>\n    '
        body += "</testcase>"
    failures = sum(1 for _, message in cases if message)
    return (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        f'<testsuites name="xcode" tests="{len(cases)}" failures="{failures}">\n'
        "  "
        f'<testsuite name="DrelUITests.xctest" tests="{len(cases)}" failures="{failures}" '
        f'time="31.5">{body}\n  </testsuite>\n</testsuites>\n'
    )


def report_of(path: pathlib.Path) -> ElementTree.Element | None:
    return ElementTree.parse(path).getroot() if path.exists() else None


def main() -> int:
    failures: list[str] = []
    total = 0

    def case(name: str, condition: bool, detail: str = "") -> None:
        nonlocal total
        total += 1
        status = "ok" if condition else "FAIL"
        print(f"  [{status}] {name}" + (f" — {detail}" if detail and not condition else ""))
        if not condition:
            failures.append(name)

    with tempfile.TemporaryDirectory() as directory:
        work = pathlib.Path(directory)
        # A stand-in for `xcrun xcresulttool`: prints the bundle's saved tree,
        # fails on a marker, or never answers on another. Each call is recorded
        # in a file next to the bundle it was asked about.
        stub = work / "xcresulttool.py"
        stub.write_text(
            "import pathlib, sys, time\n"
            "bundle = pathlib.Path(sys.argv[-1])\n"
            "pathlib.Path(sys.argv[-1] + '.calls').open('a').write('asked\\n')\n"
            "if (bundle / 'never-answers').exists():\n"
            "    time.sleep(60)\n"
            "if (bundle / 'broken').exists():\n"
            "    sys.exit('The operation could not be completed.')\n"
            "sys.stdout.write((bundle / 'tree.json').read_text())\n",
            encoding="utf-8",
        )
        tool = f"{sys.executable} {stub}"

        def bundle_of(tree: dict, finished: bool = True, **markers: bool) -> pathlib.Path:
            """A result bundle directory holding the tree the stand-in prints.

            xcodebuild writes ``Info.plist`` last; ``finished=False`` leaves it
            out, as a run the watchdog stopped does.
            """
            path = work / f"attempt-{len(list(work.glob('attempt-*.xcresult')))}.xcresult"
            path.mkdir()
            (path / "tree.json").write_text(json.dumps(tree), encoding="utf-8")
            if finished:
                (path / "Info.plist").touch()
            for name, present in markers.items():
                if present:
                    (path / name).touch()
            return path

        finished = run("passed", "--target", TARGET, str(bundle_of(TREE)), xcresulttool=tool)
        lines = finished.stdout.split()
        case(
            "a passed case becomes a skip argument; a failed or skipped one does not",
            finished.returncode == 0
            and lines
            == [
                f"-skip-testing:{TARGET}/DrelSmokeTests/testHomeLoads",
                f"-skip-testing:{TARGET}/ScreenshotAnnotationEditorTests/testArrowRenders",
            ],
            f"exit={finished.returncode} out={finished.stdout!r} err={finished.stderr!r}",
        )
        case(
            "a case that recorded no result is not skipped",
            "-skip-testing:DrelUITests/DrelSmokeTests/testAboutShowsVersion" not in lines,
            f"out={lines}",
        )

        carried = json.loads(json.dumps(TREE))
        bundle = carried["testNodes"][0]["children"][0]
        bundle["children"][0]["children"][0]["nodeIdentifier"] = (
            f"{TARGET}/DrelSmokeTests/testHomeLoads()"
        )
        finished = run("passed", "--target", TARGET, str(bundle_of(carried)), xcresulttool=tool)
        case(
            "an identifier that already names the target is not prefixed twice",
            f"-skip-testing:{TARGET}/{TARGET}/" not in finished.stdout
            and f"-skip-testing:{TARGET}/DrelSmokeTests/testHomeLoads" in finished.stdout,
            f"out={finished.stdout!r}",
        )

        nameless = json.loads(json.dumps(TREE))
        for suite in nameless["testNodes"][0]["children"][0]["children"]:
            for node in suite["children"]:
                node["nodeIdentifier"] = "testWithoutASuite()"
        finished = run("passed", "--target", TARGET, str(bundle_of(nameless)), xcresulttool=tool)
        case(
            "a passed case that cannot be named is left to run again",
            finished.returncode == 0 and finished.stdout == "",
            f"exit={finished.returncode} out={finished.stdout!r}",
        )

        finished = run("passed", "--target", TARGET, str(bundle_of(TREE, broken=True)), xcresulttool=tool)
        case(
            "a bundle that cannot be read fails the command and names nothing",
            finished.returncode == 1 and finished.stdout == "" and "FAIL:" in finished.stderr,
            f"exit={finished.returncode} out={finished.stdout!r} err={finished.stderr!r}",
        )

        # The watchdog stopped attempt 1 before xcodebuild finished its bundle.
        # On 2026-12-20 xcresulttool sat on such a bundle for 18 to 50 minutes.
        unfinished = bundle_of(TREE, finished=False)
        finished = run("passed", "--target", TARGET, str(unfinished), xcresulttool=tool)
        case(
            "a bundle xcodebuild never finished is refused without asking xcresulttool",
            finished.returncode == 1
            and finished.stdout == ""
            and "was never finished" in finished.stderr
            and not pathlib.Path(f"{unfinished}.calls").exists(),
            f"exit={finished.returncode} out={finished.stdout!r} err={finished.stderr!r}",
        )

        # And a finished one that xcresulttool will not answer for is given up on.
        started = time.monotonic()
        finished = run(
            "passed", "--target", TARGET, str(bundle_of(TREE, **{"never-answers": True})),
            xcresulttool=tool, seconds="1",
        )
        took = time.monotonic() - started
        case(
            "xcresulttool that does not answer is stopped",
            finished.returncode == 1 and "did not finish within 1s" in finished.stderr and took < 30,
            f"exit={finished.returncode} took={took:.1f}s err={finished.stderr!r}",
        )

        # Attempt 1 ran three tests and failed two; attempt 2 ran those two and
        # one of them passed.
        first = work / "smoke-junit-attempt-1.xml"
        first.write_text(
            junit(
                [
                    ("testHomeLoads()", ""),
                    ("testInboxShowsArrivalTime()", "21:52 is not 20:52"),
                    ("testSettingsOpens()", "timed out"),
                ]
            ),
            encoding="utf-8",
        )
        second = work / "smoke-junit-attempt-2.xml"
        second.write_text(
            junit(
                [
                    ("testInboxShowsArrivalTime()", ""),
                    ("testSettingsOpens()", "timed out again"),
                ]
            ),
            encoding="utf-8",
        )
        merged = work / "smoke-junit.xml"
        finished = run("merge-junit", str(merged), str(first), str(second))
        report = report_of(merged)
        cases = report.findall(".//testcase") if report is not None else []
        case(
            "a retried test keeps its place and takes its later result",
            finished.returncode == 0
            and [(node.get("name"), node.find("failure") is not None) for node in cases]
            == [
                ("testHomeLoads()", False),
                ("testInboxShowsArrivalTime()", False),
                ("testSettingsOpens()", True),
            ]
            and cases[2].find("failure").get("message") == "timed out again",
            f"exit={finished.returncode} err={finished.stderr!r} cases={len(cases)}",
        )
        suite = report.find("testsuite") if report is not None else None
        case(
            "the suite and the root are counted from the merged cases",
            report is not None
            and (report.get("tests"), report.get("failures")) == ("3", "1")
            and (suite.get("tests"), suite.get("failures")) == ("3", "1")
            and suite.get("time") == "31.500",
            f"root={dict(report.attrib) if report is not None else None}",
        )

        # The first attempt's report was lost (xcpretty never wrote it).
        (work / "late.xml").write_text(junit([("testHomeLoads()", "")]), encoding="utf-8")
        finished = run("merge-junit", str(merged), str(work / "absent.xml"), str(work / "late.xml"))
        report = report_of(merged)
        case(
            "a report that cannot be read is left out; the rest still merge",
            finished.returncode == 0
            and report is not None
            and [node.get("name") for node in report.findall(".//testcase")] == ["testHomeLoads()"]
            and "absent.xml" in finished.stderr,
            f"exit={finished.returncode} err={finished.stderr!r}",
        )

        finished = run("merge-junit", str(merged), str(work / "absent.xml"))
        case(
            "nothing readable fails the command",
            finished.returncode == 1 and "FAIL:" in finished.stderr,
            f"exit={finished.returncode} err={finished.stderr!r}",
        )

    print()
    if failures:
        print(f"FAIL: {len(failures)} of the ci-test-retry cases failed: {failures}")
        return 1
    print(f"PASS: all {total} ci-test-retry cases hold.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
