#!/usr/bin/env python3
"""Prove ``ci-test-retry.py`` without Xcode or a simulator.

The hosted UI test jobs retry a failed attempt by running only what has not
passed yet. Two things carry that: the skip arguments read from an attempt's
result bundle, and the one report merged out of the per-attempt ones. These
cases pin both — in particular that only a passed case is ever skipped, and
that an unreadable bundle fails the command instead of naming nothing as if
that were a clean answer — and that a bundle xcodebuild never finished is
refused without a wait, its passes read from the raw log instead.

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

# What xcodebuild printed for that tree, as the watchdog keeps it (the job's
# raw log): one line per result, in the old `Test Case '-[...]'` form the
# hosted image's Xcode 27 prints. The runner hung inside testSettingsOpens —
# on 2026-12-25 that was "Terminate com.webbridgekit.superapp" and then
# nothing — and the watchdog stopped the command while the last line was
# being written. One passed case belongs to another target.
RAW_LOG = (
    "Test Suite 'Selected tests' started at 2026-12-25 04:23:38.102\n"
    "Test Case '-[DrelTests.PushCipherContractTests testRoundTrip]' passed (0.2 seconds).\n"
    "Test Case '-[DrelUITests.DrelSmokeTests testHomeLoads]' started.\n"
    "Test Case '-[DrelUITests.DrelSmokeTests testHomeLoads]' passed (12.5 seconds).\n"
    "Test Case '-[DrelUITests.DrelSmokeTests testInboxShowsArrivalTime]' started.\n"
    "    /path/DrelSmokeTests.swift:42: error: -[DrelUITests.DrelSmokeTests "
    "testInboxShowsArrivalTime] : XCTAssertEqual failed: (\"21:52\") is not equal to (\"20:52\")\n"
    "Test Case '-[DrelUITests.DrelSmokeTests testInboxShowsArrivalTime]' failed (10.1 seconds).\n"
    "Test Case '-[DrelUITests.ScreenshotAnnotationEditorTests testArrowRenders]' started.\n"
    "Test Case '-[DrelUITests.ScreenshotAnnotationEditorTests testArrowRenders]' passed (8.2 seconds).\n"
    "Test Case '-[DrelUITests.DrelSmokeTests testSettingsOpens]' started.\n"
    "    t =     0.04s             Terminate com.webbridgekit.superapp:35506\n"
    "Test Case '-[DrelUITests.DrelSmokeTests testAboutShowsVersion]' pass"
)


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
        from_bundle = lines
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

        # The watchdog stopped that run with cases already passed, and
        # xcodebuild had said which. On 2026-12-25 two attempts of the UI
        # fidelity job were stopped that way, at their ninth and eleventh
        # test, and the third began the whole suite again: only the bundle
        # had been asked.
        raw = work / "ui-fidelity-raw-attempt-1.log"
        raw.write_text(RAW_LOG, encoding="utf-8")
        finished = run(
            "passed", "--target", TARGET, str(unfinished), "--log", str(raw), xcresulttool=tool
        )
        case(
            "a bundle xcodebuild never finished is answered from its log, case for case as a bundle would",
            finished.returncode == 0
            and finished.stdout.split() == from_bundle
            and not pathlib.Path(f"{unfinished}.calls").exists(),
            f"exit={finished.returncode} out={finished.stdout!r} err={finished.stderr!r}",
        )
        case(
            "the case the log shows failed, still running, cut short or of another target is not skipped",
            all(
                name not in finished.stdout
                for name in (
                    "testInboxShowsArrivalTime",
                    "testSettingsOpens",
                    "testAboutShowsVersion",
                    "testRoundTrip",
                )
            ),
            f"out={finished.stdout!r}",
        )
        case(
            "and the job log says where the passes came from",
            "was never finished" in finished.stderr
            and str(raw) in finished.stderr
            and "FAIL:" not in finished.stderr,
            f"err={finished.stderr!r}",
        )

        finished = run(
            "passed", "--target", TARGET, str(unfinished), "--log", str(work / "absent.log"),
            xcresulttool=tool,
        )
        case(
            "with a log that cannot be read either, it fails and names nothing",
            finished.returncode == 1
            and finished.stdout == ""
            and "FAIL:" in finished.stderr
            and "absent.log" in finished.stderr,
            f"exit={finished.returncode} out={finished.stdout!r} err={finished.stderr!r}",
        )

        # Stopped before any test ran: the build alone. Nothing passed is the
        # answer then, and the next attempt runs the leg whole.
        (work / "build-only.log").write_text(
            "Build settings from command line:\n    CODE_SIGNING_ALLOWED = NO\n\n** BUILD SUCCEEDED **\n",
            encoding="utf-8",
        )
        finished = run(
            "passed", "--target", TARGET, str(unfinished), "--log", str(work / "build-only.log"),
            xcresulttool=tool,
        )
        case(
            "a log that names no passed case skips nothing, and is no error",
            finished.returncode == 0 and finished.stdout == "",
            f"exit={finished.returncode} out={finished.stdout!r} err={finished.stderr!r}",
        )

        # xcodebuild ends a result line with a full stop. A log whose lines
        # have none — the workflow harness's stand-in xcodebuild prints them
        # that way — is still a record of what passed.
        (work / "no-full-stop.log").write_text(
            "Test Case '-[DrelUITests.DrelSmokeTests testHomeLoads]' passed (12.5 seconds)\n",
            encoding="utf-8",
        )
        finished = run(
            "passed", "--target", TARGET, str(unfinished), "--log", str(work / "no-full-stop.log"),
            xcresulttool=tool,
        )
        case(
            "a passed line without the full stop is a pass too",
            finished.returncode == 0
            and finished.stdout.split() == [f"-skip-testing:{TARGET}/DrelSmokeTests/testHomeLoads"],
            f"exit={finished.returncode} out={finished.stdout!r} err={finished.stderr!r}",
        )

        # The watchdog keeps the log of a run it stops, so the reporter behind
        # it (xcpretty) wrote an empty report for that attempt — these are its
        # bytes (the smoke leg of run 51807184914). With --report the cases the
        # log names are written to it, the way xcpretty writes them (the UI
        # fidelity report of run 50497321198, 2026-12-19):
        #   <testsuites name='DrelUITests.xctest' tests='19' failures='0'>
        #     <testsuite name='DrelUITests.UIFidelityTests' tests='19' failures='0'>
        #       <testcase classname='DrelUITests.UIFidelityTests' name='testBadgesSection' time='79.091'/>
        EMPTY_REPORT = "<?xml version='1.0' encoding='UTF-8'?>\n<testsuites tests='0' failures='0'/>\n"
        attempt_report = work / "smoke-junit-attempt-1.xml"

        def written_report() -> ElementTree.Element:
            return ElementTree.parse(attempt_report).getroot()

        attempt_report.write_text(EMPTY_REPORT, encoding="utf-8")
        finished = run(
            "passed", "--target", TARGET, str(unfinished), "--log", str(raw), "--report", str(attempt_report),
            xcresulttool=tool,
        )
        written = written_report()
        suites = written.findall("testsuite")
        case(
            "a stopped attempt's report, which holds nothing, is written from its log the way xcpretty writes one",
            finished.returncode == 0
            and finished.stdout.split() == from_bundle
            and (written.tag, written.get("name"), written.get("tests"), written.get("failures"))
            == ("testsuites", "DrelUITests.xctest", "3", "1")
            and [(suite.get("name"), suite.get("tests"), suite.get("failures")) for suite in suites]
            == [
                ("DrelUITests.DrelSmokeTests", "2", "1"),
                ("DrelUITests.ScreenshotAnnotationEditorTests", "1", "0"),
            ]
            and [
                (
                    suite.get("name"),
                    case.get("name"),
                    case.get("classname"),
                    case.get("time"),
                    case.find("failure") is not None,
                )
                for suite in suites
                for case in suite.findall("testcase")
            ]
            == [
                ("DrelUITests.DrelSmokeTests", "testHomeLoads", "DrelUITests.DrelSmokeTests", "12.5", False),
                ("DrelUITests.DrelSmokeTests", "testInboxShowsArrivalTime", "DrelUITests.DrelSmokeTests", "10.1", True),
                ("DrelUITests.ScreenshotAnnotationEditorTests", "testArrowRenders", "DrelUITests.ScreenshotAnnotationEditorTests", "8.2", False),
            ],
            f"exit={finished.returncode} out={finished.stdout!r} err={finished.stderr!r} "
            f"report={ElementTree.tostring(written, encoding='unicode')[:700]}",
        )
        case(
            "and the job log says the report was written",
            f"the attempt's report is written to {attempt_report}" in finished.stderr,
            f"err={finished.stderr!r}",
        )

        # A report the reporter filled — the run ended on its own and its log
        # reached xcpretty — is not touched: it has what only xcpretty reads
        # from the log, the failures' text.
        filled = attempt_report.read_bytes()
        finished = run(
            "passed", "--target", TARGET, str(unfinished), "--log", str(raw), "--report", str(attempt_report),
            xcresulttool=tool,
        )
        case(
            "a report that already holds tests is left as it is",
            finished.returncode == 0 and attempt_report.read_bytes() == filled and "written to" not in finished.stderr,
            f"exit={finished.returncode} err={finished.stderr!r}",
        )

        attempt_report.write_text(EMPTY_REPORT, encoding="utf-8")
        finished = run(
            "passed", "--target", TARGET, str(unfinished), "--log", str(work / "build-only.log"),
            "--report", str(attempt_report), xcresulttool=tool,
        )
        case(
            "a run stopped before any test finished leaves its report as it is",
            finished.returncode == 0 and attempt_report.read_text(encoding="utf-8") == EMPTY_REPORT,
            f"exit={finished.returncode} err={finished.stderr!r} report={attempt_report.read_text(encoding='utf-8')!r}",
        )

        attempt_report.write_text(EMPTY_REPORT, encoding="utf-8")
        finished = run(
            "passed", "--target", TARGET, str(bundle_of(TREE)), "--log", str(raw), "--report", str(attempt_report),
            xcresulttool=tool,
        )
        case(
            "a bundle that can be read leaves the report to the reporter",
            finished.returncode == 0 and attempt_report.read_text(encoding="utf-8") == EMPTY_REPORT,
            f"exit={finished.returncode} err={finished.stderr!r} report={attempt_report.read_text(encoding='utf-8')!r}",
        )

        # A bundle that can be read stays the record, whatever the log says;
        # one that xcresulttool will not answer for falls back to the log.
        generous = work / "generous.log"
        generous.write_text(
            RAW_LOG
            + "\n"
            "Test Case '-[DrelUITests.DrelSmokeTests testAboutShowsVersion]' passed (3.0 seconds).\n"
            "Test Case '-[DrelUITests.DrelSmokeTests testHomeLoads2]' passed (3.0 seconds).\n",
            encoding="utf-8",
        )
        finished = run(
            "passed", "--target", TARGET, str(bundle_of(TREE)), "--log", str(generous), xcresulttool=tool
        )
        case(
            "a bundle that can be read is the record, whatever its log says",
            finished.returncode == 0 and finished.stdout.split() == from_bundle,
            f"exit={finished.returncode} out={finished.stdout!r} err={finished.stderr!r}",
        )
        finished = run(
            "passed", "--target", TARGET, str(bundle_of(TREE, broken=True)), "--log", str(raw),
            xcresulttool=tool,
        )
        case(
            "a bundle xcresulttool cannot read is answered from its log too",
            finished.returncode == 0 and finished.stdout.split() == from_bundle,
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
