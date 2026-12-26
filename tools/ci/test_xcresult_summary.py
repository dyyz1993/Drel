import contextlib
import io
from pathlib import Path
import runpy
import tempfile
import unittest

SUMMARIZE = runpy.run_path(str(Path(__file__).with_name("report-xcresult.py")))["summarize"]


class SummaryTests(unittest.TestCase):
    def report(self, items, passed=2, failed=1, result="Failed"):
        with tempfile.TemporaryDirectory() as root:
            reports = [Path(root) / file for file in ("results.md", "step summary.md")]
            data = dict(passedTests=passed, failedTests=failed, skippedTests=1,
                        result=result, testFailures=items)
            stdout = io.StringIO()
            with contextlib.redirect_stdout(stdout):
                ok = SUMMARIZE(data, "DrelTests", reports)
            self.assertEqual(reports[0].read_text(), reports[1].read_text())
            return ok, stdout.getvalue(), reports[0].read_text()

    def test_lists_each_failed_test_once_without_its_assertions(self):
        item = dict(testIdentifierString="Class/testSave()", failureText="private detail")
        ok, notes, markdown = self.report([item, item, dict(testName="Class/testOther()")], failed=2)
        self.assertFalse(ok)
        for text in (notes, markdown):
            self.assertIn("2 passed, 2 failed, 1 skipped", text)
            self.assertEqual(text.count("Class/testSave()"), 1)
            self.assertIn("Class/testOther()", text)
            self.assertNotIn("private detail", text)

    def test_caps_the_check_annotation_without_truncating_the_summary(self):
        ok, notes, markdown = self.report([dict(testName=f"Case/test{i}()") for i in range(50)], failed=50)
        self.assertFalse(ok)
        self.assertEqual(len(notes.splitlines()), 2)
        self.assertIn("(+34 more)", notes)
        self.assertNotIn("test49()", notes)
        self.assertIn("test49()", markdown)

    def test_rejects_unsafe_identifiers_and_never_prints_failure_text(self):
        items = [dict(testName=value) for value in ("\n::error::bad", "%0A::bad", "`Bad`", "X" * 201, None)]
        ok, notes, markdown = self.report(items)
        self.assertFalse(ok)
        self.assertEqual(len(notes.splitlines()), 1)
        self.assertNotIn("::error::", markdown)
        self.assertNotIn("`", markdown)

    def test_requires_a_real_pass_and_consistent_counts(self):
        self.assertTrue(self.report([], failed=0, result="Passed")[0])
        self.assertFalse(self.report([], passed=0, failed=0, result="Passed")[0])
        self.assertFalse(self.report([], failed=0, result="Failed")[0])
        self.assertFalse(self.report([dict(testName="Case/test()")], failed=0, result="Passed")[0])


if __name__ == "__main__":
    unittest.main()
