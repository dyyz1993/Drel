"""Exercise cold boot timing and failures without requiring CoreSimulator."""

import os
from pathlib import Path
import runpy
import subprocess
import unittest
from unittest.mock import patch

BOOT = runpy.run_path(str(Path(__file__).with_name("boot-simulator.py")))["boot"]
UDID = "ABCDEF12-1234-1234-1234-123456789012"


class BootTests(unittest.TestCase):
    def test_first_boot_taking_six_minutes(self):
        def slow_boot(command, *, timeout, check):
            self.assertEqual(command, ["xcrun", "simctl", "bootstatus", UDID, "-b"])
            self.assertTrue(check)
            if timeout < 360:
                raise subprocess.TimeoutExpired(command, timeout)

        for kind, arch in [("github-hosted", "X64"), ("github-hosted", "ARM64"),
                           ("self-hosted", "X64"), ("", "")]:
            with self.subTest(kind=kind, arch=arch), \
                    patch.dict(os.environ, RUNNER_ENVIRONMENT=kind, RUNNER_ARCH=arch), \
                    patch.object(subprocess, "run", side_effect=slow_boot) as run:
                if kind == "github-hosted" and arch == "X64":
                    BOOT(UDID)
                    self.assertEqual(run.call_args.kwargs["timeout"], 900)
                else:
                    with self.assertRaisesRegex(SystemExit, "300s"):
                        BOOT(UDID)
                self.assertEqual(run.call_count, 1)

    def test_hung_or_unavailable_device_still_fails(self):
        for failure, message in [(subprocess.TimeoutExpired("simctl", 900), "900s"),
                                 (subprocess.CalledProcessError(3, "simctl"), "exit code 3")]:
            with self.subTest(message=message), \
                    patch.dict(os.environ, RUNNER_ENVIRONMENT="github-hosted", RUNNER_ARCH="X64"), \
                    patch.object(subprocess, "run", side_effect=failure) as run, \
                    self.assertRaisesRegex(SystemExit, message):
                BOOT(UDID)
            self.assertEqual(run.call_count, 1)


if __name__ == "__main__":
    unittest.main()
