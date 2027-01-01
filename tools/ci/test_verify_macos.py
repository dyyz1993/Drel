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
                    echo '{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4":[{"udid":"AB012345-6789-ABCD-EF01-234567890123","isAvailable":true,"deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro"}]}}'
                fi ;;
            create) echo 'AB012345-6789-ABCD-EF01-234567890123' ;;
            bootstatus) [[ $CASE != boot-failed ]] || exit 3 ;;
        esac ;;
    "xcodebuild -quiet")
        [[ "$CASE $2" != "test-failed test-without-building" ]] || exit 65
        [[ "$CASE $2" != "bundle-failed build-for-testing" ]] || exit 65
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
    def check_case(self, case, units_only=False, separate=False):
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
            if units_only or separate:
                (work / "scripts").mkdir()
                (work / "scripts/services.sh").write_text(
                    'echo "services $1" >> "$CALLS"\n'
                    '[[ "$1" != verify || "$CASE" != unhealthy ]]\n'
                )
                env["RUNNER_ENVIRONMENT"] = "github-hosted"
            def run(*args):
                return subprocess.run(command + list(args), env=env, cwd=work,
                                      text=True, capture_output=True)

            if separate:
                output = base / "step-output"
                env["GITHUB_OUTPUT"] = str(output)
                prepared = run("--prepare-tests")
                self.assertNotIn("simctl bootstatus", calls.read_text())
                self.assertNotIn("services start", calls.read_text())
                if case in {"bundle-failed", "no-simulator"}:
                    self.assertNotEqual(prepared.returncode, 0)
                    self.assertFalse(output.exists())
                    if case == "bundle-failed":
                        self.assertIn("simctl delete", calls.read_text())
                    return
                self.assertEqual(prepared.returncode == 0, case != "build-failed", prepared.stderr)
                self.assertNotIn("simctl delete", calls.read_text())
                device = "AB012345-6789-ABCD-EF01-234567890123"
                self.assertEqual(output.read_text().strip(), f"device_id={device}")
                env["PREPARED_DEVICE"] = device
                if case == "bad-id":
                    env["PREPARED_DEVICE"] = "all"
                if case == "stale-build":
                    (work / "build/verification/results.md").write_text("another SHA")
                if case == "local":
                    del env["RUNNER_ENVIRONMENT"]
                proc = run("--run-tests")
                if case in {"bad-id", "stale-build", "local"}:
                    self.assertNotEqual(proc.returncode, 0)
                    self.assertNotIn("simctl bootstatus", calls.read_text())
                    self.assertNotIn("simctl delete", calls.read_text())
                    return
                self.assertEqual(proc.returncode == 0, case in {"ok", "build-failed"}, proc.stderr)
            else:
                proc = run()
                self.assertEqual(proc.returncode == 0, case == "ok", (case, proc.stderr, proc.stdout[-500:]))
            log = calls.read_text()
            for line in log.splitlines():
                if not line.startswith("xcodebuild -quiet "):
                    continue
                self.assertIn("-sdk iphonesimulator", line)
                if line.startswith("xcodebuild -quiet build "):
                    self.assertIn("CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO", line)
                    self.assertNotIn("CODE_SIGN_IDENTITY=", line)
                else:
                    self.assertIn("CODE_SIGN_IDENTITY=-", line)
                    self.assertNotIn("CODE_SIGNING_ALLOWED=NO", line)
                    self.assertNotIn("CODE_SIGNING_REQUIRED=NO", line)
                    self.assertNotIn("-allowProvisioningUpdates", line)
            if case != "no-simulator":
                self.assertEqual(log.count("simctl create"), 1)
                self.assertEqual(log.count("simctl delete"), 1)
                self.assertEqual(log.count("build-for-testing -scheme Drel "), 1)
                if case == "bundle-failed":
                    self.assertNotIn("simctl bootstatus", log)
                    self.assertNotIn("test-without-building", log)
                    return
                self.assertLess(log.index("build-for-testing"), log.index("simctl bootstatus"))
                self.assertNotIn("xcodebuild -quiet test ", log)
                if case not in {"boot-failed", "unhealthy"}:
                    self.assertLess(log.index("simctl bootstatus"), log.index("test-without-building"))
                    self.assertEqual(log.count("test-without-building -scheme Drel "), 1 if units_only else 2)
                    self.assertIn("-only-testing:DrelTests", log)
                    if not units_only:
                        self.assertIn("-only-testing:DrelUITests/DrelSmokeTests", log)
            if case == "unhealthy":
                self.assertIn("services verify", log)
                self.assertNotIn("xcodebuild -quiet test", log)
                self.assertIn("xcrun simctl delete AB012345-6789-ABCD-EF01-234567890123", log)
                return
            if units_only:
                self.assertNotIn("xcodebuild -quiet build ", log)
                self.assertNotIn("xcodegen generate", log)
                self.assertNotIn("pod install", log)
                self.assertNotIn("DrelSmokeTests", log)
                self.assertIn("-only-testing:DrelTests", log)
                self.assertLess(log.index("services start"), log.index("services verify"))
                self.assertLess(log.index("services verify"), log.index("xcodebuild -quiet test"))
            else:
                self.assertIn("xcodebuild -quiet build ", log)
            if case != "no-simulator":
                self.assertIn("xcrun simctl delete AB012345-6789-ABCD-EF01-234567890123", log)
            if case == "boot-failed":
                self.assertNotIn("xcodebuild -quiet test", log)
                self.assertIn("Simulator boot failed with exit code 3", proc.stderr)
            if case not in ("boot-failed", "no-simulator"):
                self.assertIn("xcodebuild -quiet test-without-building", log)
                self.assertIn("xcrun xcresulttool get test-results summary", log)

    def test_hosted_steps(self):
        for case in ["ok", "no-simulator", "boot-failed", "zero", "red", "no-report", "test-failed",
                     "build-failed", "bundle-failed", "unhealthy", "bad-id", "stale-build", "local"]:
            with self.subTest(case=case):
                self.check_case(case, separate=True)

    def test_unit_gate(self):
        for case in ["ok", "zero", "red", "no-report", "test-failed", "unhealthy", "bundle-failed"]:
            with self.subTest(case=case):
                self.check_case(case, units_only=True)

    def test_verification(self):
        for case in ["ok", "no-simulator", "boot-failed", "zero", "red", "no-report", "test-failed", "build-failed", "bundle-failed"]:
            with self.subTest(case=case):
                self.check_case(case)

if __name__ == "__main__":
    unittest.main()
