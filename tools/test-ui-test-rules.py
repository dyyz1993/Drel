#!/usr/bin/env python3
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


class UITestRules(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        self.sources = root / "SuperAppUITests"
        (root / "tools").mkdir()
        self.script = root / "tools/check-ui-test-rules.py"
        shutil.copyfile(Path(__file__).with_name(self.script.name), self.script)
        (root / "tools/architecture-lint-sleep-baseline.txt").write_text(
            "SuperAppUITests/Old.swift 1\n"
        )

    def check(self, status):
        run = subprocess.run([sys.executable, self.script], capture_output=True, text=True)
        self.assertEqual(run.returncode, status, run.stderr + run.stdout)
        return run.stdout + run.stderr

    def test_missing_and_empty_source_trees_fail(self):
        self.assertIn("no Swift files", self.check(1))
        self.sources.mkdir()
        self.assertIn("no Swift files", self.check(1))

    def test_real_calls_and_skip_reasons(self):
        self.sources.mkdir()
        (self.sources / "Old.swift").write_text(
            'Thread.sleep(forTimeInterval: 1) // legacy\n'
            '/* sleep(1) */ let text = "sleep(1)"\n'
            'throw XCTSkip("requires device")\nthrow XCTSkip()\n'
        )
        report = self.check(0)
        self.assertIn("1 Swift files, 1 waits", report)
        self.assertEqual(report.count("WARN "), 1)
        self.assertIn("Old.swift:4", report)

    def test_each_file_has_its_own_budget(self):
        self.sources.mkdir()
        (self.sources / "Old.swift").write_text("sleep(1); usleep(2) // extra")
        (self.sources / "New.swift").write_text("Task.sleep(nanoseconds: 1)")
        report = self.check(1)
        self.assertIn("2 over budget", report)
        self.assertIn("New.swift", report)
        self.assertIn("Old.swift", report)


if __name__ == "__main__":
    unittest.main()
