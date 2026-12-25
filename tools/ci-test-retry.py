#!/usr/bin/env python3
"""Read what a hosted UI test attempt passed, for the retry in ``ci.yml``.

A retry does not repeat the whole leg: it reruns only the tests that have not
passed. After each failed attempt the job asks this tool for the test cases
that passed in that attempt's result bundle and skips them from the next
attempt on. Nothing is skipped without a pass on record, so a test that never
ran — the runner died before reaching it — is run by the next attempt like a
failed one. A bundle the watchdog stopped xcodebuild before it was finished
cannot be read, but the raw log of that run says what passed, case by case:
given ``--log``, the tool answers from there. When neither can be read, the
tool fails and prints nothing, and the next attempt repeats the leg whole, as
every attempt did before 2026-12-19.

The reporter behind the watchdog (xcpretty) never sees the log of a stopped
run, so the report it wrote for that attempt holds nothing. Given that report
too, the tool writes the cases the log names into it, in xcpretty's shape:
once the next attempt skips them, the job's one report would otherwise lack
exactly those tests.

Usage:
    python3 tools/ci-test-retry.py passed --target DrelUITests ATTEMPT.xcresult [--log RAW.log] [--report ATTEMPT.xml]
        One ``-skip-testing:`` argument per passed test case, one per line.

    python3 tools/ci-test-retry.py merge-junit OUT.xml ATTEMPT_1.xml ATTEMPT_2.xml ...
        The one report a job publishes: every test of every attempt, and where
        a later attempt ran a test again, that later result.

``XCRESULTTOOL`` replaces the ``xcrun xcresulttool`` command, for the tests;
``XCRESULTTOOL_SECONDS`` (default 120) is how long it may take on one bundle.
"""

from __future__ import annotations

import argparse
import copy
import json
import os
import re
import shlex
import subprocess
import sys
import xml.etree.ElementTree as ElementTree
from collections.abc import Iterator

XCRESULTTOOL = os.environ.get("XCRESULTTOOL", "xcrun xcresulttool")
XCRESULTTOOL_SECONDS = int(os.environ.get("XCRESULTTOOL_SECONDS", "120"))

# What xcodebuild prints once a case is over, in its own words:
#   Test Case '-[DrelUITests.UIFidelityTests testFilterPillsSection]' passed (63.738 seconds).
# The full stop is optional: nothing else ends a line this way.
CASE_RESULT = re.compile(
    r"^Test Case '-\[(?P<suite>[^\s\]]+) (?P<case>[^\]]+)\]' (?P<result>passed|failed) "
    r"\((?P<seconds>[0-9.]+) seconds\)\.?\s*$",
    re.MULTILINE,
)


def result_tree(bundle: str) -> dict:
    """The ``test-results tests`` tree of one finished result bundle.

    xcodebuild writes a bundle's ``Info.plist`` last, so a bundle without one
    was interrupted. The watchdog stops such a run after fifteen minutes of
    silence, and on 2026-12-20 xcresulttool then sat on the unfinished bundle
    for 18 to 50 minutes before saying it has no ``Info.plist`` — time the
    next attempt never got. The file is checked first, and xcresulttool is
    stopped after ``XCRESULTTOOL_SECONDS`` whatever it is doing.
    """
    if not os.path.isfile(os.path.join(bundle, "Info.plist")):
        raise RuntimeError(f"{bundle} was never finished: it has no Info.plist, so nothing in it says what passed")
    command = shlex.split(XCRESULTTOOL) + ["get", "test-results", "tests", "--path", bundle]
    try:
        finished = subprocess.run(
            command, capture_output=True, text=True, timeout=XCRESULTTOOL_SECONDS
        )
    except subprocess.TimeoutExpired as error:
        raise RuntimeError(f"{' '.join(command)} did not finish within {XCRESULTTOOL_SECONDS}s") from error
    if finished.returncode != 0:
        raise RuntimeError(
            finished.stderr.strip() or f"{' '.join(command)} exited {finished.returncode}"
        )
    return json.loads(finished.stdout)


def read_log(log: str) -> str:
    try:
        with open(log, encoding="utf-8", errors="replace") as source:
            return source.read()
    except OSError as error:
        raise RuntimeError(f"and its log {log} cannot be read either: {error}") from error


def log_cases(log: str, target: str) -> list[dict]:
    """Every case of ``target`` the log shows a result for, in the order of the log.

    A line like ``CASE_RESULT`` is printed once a case is over, so it is as
    much a record as the bundle is. A case the log shows started and never
    finished, or whose last line was cut short when the watchdog stopped the
    command, has no result here and runs again. Neither has a case of another
    target. What the UI tests print can reach the log file minutes late on the
    hosted image, so the log can show fewer cases than ran, never one that did
    not.
    """
    cases = []
    for match in CASE_RESULT.finditer(read_log(log)):
        if match.group("suite").startswith(f"{target}."):
            cases.append(match.groupdict())
    return cases


def log_tree(log: str, target: str) -> dict:
    """What one raw xcodebuild log says passed, in the shape of ``result_tree``."""
    cases = [
        {
            "nodeType": "Test Case",
            "nodeIdentifier": f"{case['suite'][len(target) + 1:]}/{case['case']}()",
            "result": "Passed",
        }
        for case in log_cases(log, target)
        if case["result"] == "passed"
    ]
    return {"devices": [], "testNodes": [{"nodeType": "Test Plan", "children": cases}]}


def test_cases(node: dict) -> Iterator[dict]:
    """Every test case under ``node``, whichever plan, bundle or suite wraps it."""
    if node.get("nodeType") == "Test Case":
        yield node
    for child in node.get("children", []):
        yield from test_cases(child)


def skip_argument(node: dict, target: str) -> str | None:
    """``-skip-testing:Target/Suite/testMethod`` for a passed case, else ``None``.

    A case this cannot name is left alone on purpose: not skipped means it runs
    again, which costs one test and never hides one.
    """
    if node.get("result") != "Passed":
        return None
    identifier = (node.get("nodeIdentifier") or "").strip()
    if identifier.endswith("()"):
        identifier = identifier[:-2]
    if "/" not in identifier:
        return None
    if not identifier.startswith(f"{target}/"):
        identifier = f"{target}/{identifier}"
    return f"-skip-testing:{identifier}"


def passed_arguments(tree: dict, target: str) -> list[str]:
    """The skip arguments for every passed case of a ``result_tree``, in order."""
    arguments: list[str] = []
    for plan in tree.get("testNodes", []):
        for case in test_cases(plan):
            argument = skip_argument(case, target)
            if argument and argument not in arguments:
                arguments.append(argument)
    return arguments


def case_key(suite: ElementTree.Element, case: ElementTree.Element) -> tuple:
    return (suite.get("name"), case.get("classname"), case.get("name"))


def has(case: ElementTree.Element, tag: str) -> bool:
    return case.find(tag) is not None


def suite_named(root: ElementTree.Element, name: str) -> ElementTree.Element:
    """The suite ``name`` under ``root``, added as an empty one when missing."""
    if root.tag == "testsuite":
        return root
    for suite in root.iter("testsuite"):
        if suite.get("name") == name:
            return suite
    suite = ElementTree.SubElement(root, "testsuite", {"name": name})
    return suite


def recount(root: ElementTree.Element) -> None:
    """Count each suite, and the root, from the test cases they now hold."""
    for suite in root.iter("testsuite"):
        cases = suite.findall("testcase")
        suite.set("tests", str(len(cases)))
        suite.set("failures", str(sum(has(case, "failure") for case in cases)))
        if "errors" in suite.attrib:
            suite.set("errors", str(sum(has(case, "error") for case in cases)))
        if "time" in suite.attrib:
            suite.set("time", f"{sum(float(case.get('time') or 0) for case in cases):.3f}")
    if root.tag == "testsuites":
        suites = root.findall("testsuite")
        root.set("tests", str(sum(int(suite.get("tests", "0")) for suite in suites)))
        root.set("failures", str(sum(int(suite.get("failures", "0")) for suite in suites)))
        if "errors" in root.attrib:
            root.set("errors", str(sum(int(suite.get("errors", "0")) for suite in suites)))
        if "time" in root.attrib:
            root.set(
                "time",
                f"{sum(float(suite.get('time') or 0) for suite in suites):.3f}",
            )


def merge_junit(paths: list[str]) -> ElementTree.Element:
    """One report out of the per-attempt ones: a later attempt's result wins.

    A report that cannot be read is left out and said on stderr; only when none
    can be read is that an error.
    """
    trees: list[ElementTree.Element] = []
    unreadable: list[str] = []
    for path in paths:
        try:
            trees.append(ElementTree.parse(path).getroot())
        except (ElementTree.ParseError, OSError, ValueError) as error:
            unreadable.append(f"{path}: {error}")
    if not trees:
        raise RuntimeError("; ".join(unreadable) or "no attempt report was given")
    for line in unreadable:
        print(f"{line} left out of the merged report", file=sys.stderr)

    merged = copy.deepcopy(trees[0])
    placed: dict[tuple, tuple[ElementTree.Element, ElementTree.Element]] = {}
    for suite in merged.iter("testsuite"):
        for case in suite.findall("testcase"):
            placed[case_key(suite, case)] = (suite, case)
    for later in trees[1:]:
        for suite in later.iter("testsuite"):
            for case in list(suite.findall("testcase")):
                key = case_key(suite, case)
                known = placed.get(key)
                if known is None:
                    home = suite_named(merged, suite.get("name") or "")
                    home.append(case)
                else:
                    # `case` takes the old element's place in its old suite.
                    home, old = known
                    position = list(home).index(old)
                    home.remove(old)
                    home.insert(position, case)
                placed[key] = (home, case)
    recount(merged)
    return merged


def log_report(log: str, target: str) -> ElementTree.Element:
    """The report of a run xcodebuild did not finish, the way xcpretty writes one.

    xcpretty's shape, as in the UI fidelity report of 2026-12-19: the bundle's
    name on the root, a suite per class named ``Target.Suite``, and a case with
    its class and its seconds. A failed case says that it failed; what it
    asserted is in the raw log, which only the reporter would have quoted.
    """
    root = ElementTree.Element("testsuites", {"name": f"{target}.xctest"})
    suites: dict[str, ElementTree.Element] = {}
    for case in log_cases(log, target):
        name = case["suite"]
        suite = suites.get(name)
        if suite is None:
            suite = ElementTree.SubElement(root, "testsuite", {"name": name})
            suites[name] = suite
        test = ElementTree.SubElement(
            suite,
            "testcase",
            {"classname": name, "name": case["case"], "time": case["seconds"]},
        )
        if case["result"] == "failed":
            ElementTree.SubElement(
                test, "failure", {"message": "failed; the assertion is in the attempt's raw log"}
            )
    recount(root)
    return root


def fill_report(path: str, log: str, target: str) -> str:
    """Write a stopped run's cases into its report, unless that already holds some.

    The watchdog keeps the log of a run it stops, so the reporter behind it
    wrote nothing; a report with tests in it is one the reporter filled, with
    what only it reads from the log, and is left alone. So is one whose run
    finished no test.
    """
    try:
        held = len(ElementTree.parse(path).getroot().findall(".//testcase"))
    except (ElementTree.ParseError, OSError, ValueError):
        held = 0
    if held or not log_cases(log, target):
        return "left as the reporter wrote it"
    ElementTree.ElementTree(log_report(log, target)).write(
        path, encoding="utf-8", xml_declaration=True
    )
    return f"written to {path}"


def main() -> int:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    commands = parser.add_subparsers(dest="command", required=True)

    passed = commands.add_parser("passed", help="what an attempt passed, as skip arguments")
    passed.add_argument("--target", required=True, help="the UI test target, e.g. DrelUITests")
    passed.add_argument("bundle", help="the attempt's .xcresult")
    passed.add_argument(
        "--log",
        help="the attempt's raw xcodebuild log, read when the bundle cannot be",
    )
    passed.add_argument(
        "--report",
        help="the attempt's junit report; when the passes come from the log, "
        "the cases the log names are written to it if it holds none",
    )

    merge = commands.add_parser("merge-junit", help="one report out of the per-attempt ones")
    merge.add_argument("output")
    merge.add_argument("attempt", nargs="+")

    options = parser.parse_args()
    try:
        if options.command == "passed":
            try:
                tree = result_tree(options.bundle)
            except (RuntimeError, OSError, ValueError) as bundle_error:
                if options.log is None:
                    raise
                tree = log_tree(options.log, options.target)
                print(
                    f"{bundle_error}; what passed is read from {options.log} instead",
                    file=sys.stderr,
                )
                if options.report:
                    print(
                        f"the attempt's report is {fill_report(options.report, options.log, options.target)}",
                        file=sys.stderr,
                    )
            for argument in passed_arguments(tree, options.target):
                print(argument)
        else:
            ElementTree.ElementTree(merge_junit(options.attempt)).write(
                options.output, encoding="utf-8", xml_declaration=True
            )
    except (RuntimeError, OSError, ValueError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
