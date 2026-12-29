import os
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
SHA = "0123456789abcdef" * 2 + "01234567"
STUB = r'''#!/bin/bash
set -eu
name=$(basename "$0")
echo "$name $*" >> "$CALLS"
case "$name $1" in
    "git rev-parse") echo "$EXPECTED_SHA" ;;
    "git -C") [[ $3 != rev-parse ]] || echo "$EXPECTED_SHA" ;;
    "xcrun --sdk") echo 26.1 ;;
    "xcodebuild -version") echo 'Xcode 26.1' ;;
    "xcrun simctl")
        case "$2" in
            list)
                if [[ $CASE == no-simulator ]]; then
                    echo '{"devices":{}}'
                else
                    echo '{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-1":[{"isAvailable":true,"deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro"}]}}'
                fi ;;
            create) echo 'AB012345-6789-ABCD-EF01-234567890123' ;;
            bootstatus) [[ $CASE != boot-failed ]] || exit 3 ;;
        esac ;;
    "xcodebuild -quiet")
        [[ "$CASE $2" != "test-failed test" ]] || exit 65
        [[ "$CASE $2" != "build-failed build" ]] || exit 65 ;;
    "xcrun xcresulttool")
        case "$CASE" in
            no-report) exit 3 ;;
            zero) echo '{"result":"Passed","passedTests":0,"failedTests":0,"skippedTests":1}' ;;
            red) echo '{"result":"Failed","passedTests":2,"failedTests":1,"skippedTests":0}' ;;
            *) echo '{"result":"Passed","passedTests":3,"failedTests":0,"skippedTests":0}' ;;
        esac ;;
esac
'''

class DriverTests(unittest.TestCase):
    def check_case(self, case, units_only=False):
        with tempfile.TemporaryDirectory() as tmp:
            base = pathlib.Path(tmp)
            work = base / "candidate with spaces"
            work.mkdir()
            (base / "WebBridgeKit-Framework").mkdir()
            (work / "framework-revision.txt").write_text(SHA)
            (work / "tools").mkdir()
            (work / "tools/verify-project-generated.sh").write_text("exit 0\n")
            calls = base / "calls"
            tools = base / "bin"
            tools.mkdir()
            for tool in ("git", "xcodegen", "pod", "xcrun", "xcodebuild"):
                path = tools / tool
                path.write_text(STUB)
                path.chmod(0o755)
            env = dict(HOME=tmp, EXPECTED_SHA=SHA, CALLS=str(calls), CASE=case,
                       PATH=f"{tools}:/usr/bin:/bin:/usr/local/bin")
            command = ["bash", str(ROOT / "tools/ci/verify-macos.sh")]
            if units_only:
                command.append("--unit-tests-only")
                (work / "scripts").mkdir()
                (work / "scripts/services.sh").write_text(
                    'echo "services $1" >> "$CALLS"\n'
                    '[[ "$1" != verify || "$CASE" != unhealthy ]]\n'
                )
                env["RUNNER_ENVIRONMENT"] = "github-hosted"
            proc = subprocess.run(command,
                                  env=env, cwd=work, text=True, capture_output=True)
            self.assertEqual(proc.returncode == 0, case == "ok", (case, proc.stderr, proc.stdout[-500:]))
            log = calls.read_text()
            if case == "unhealthy":
                self.assertIn("services verify", log)
                self.assertNotIn("xcodebuild -quiet test", log)
                self.assertIn("xcrun simctl delete AB012345-6789-ABCD-EF01-234567890123", log)
                return
            if units_only:
                self.assertNotIn("xcodebuild -quiet build", log)
                self.assertNotIn("xcodegen generate", log)
                self.assertNotIn("pod install", log)
                self.assertNotIn("DrelSmokeTests", log)
                self.assertIn("-only-testing:DrelTests", log)
                self.assertLess(log.index("services start"), log.index("services verify"))
                self.assertLess(log.index("services verify"), log.index("xcodebuild -quiet test"))
            else:
                self.assertIn("xcodebuild -quiet build", log)
            if case != "no-simulator":
                self.assertIn("xcrun simctl delete AB012345-6789-ABCD-EF01-234567890123", log)
            if case not in ("boot-failed", "no-simulator"):
                self.assertIn("xcodebuild -quiet test", log)
                self.assertIn("xcrun xcresulttool get test-results summary", log)

    def test_unit_gate(self):
        for case in ["ok", "zero", "red", "no-report", "test-failed", "unhealthy"]:
            with self.subTest(case=case):
                self.check_case(case, units_only=True)

    def test_verification(self):
        for case in ["ok", "no-simulator", "boot-failed", "zero", "red", "no-report", "test-failed", "build-failed"]:
            with self.subTest(case=case):
                self.check_case(case)

if __name__ == "__main__":
    unittest.main()
