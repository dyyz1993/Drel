"""Check the Go service port without starting, stopping, or probing real services."""

import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory
import unittest


SOURCE = Path(__file__).resolve().parents[1] / "services.sh"


class ServicePortTests(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        scripts = self.root / "scripts"
        scripts.mkdir()
        self.script = scripts / "services.sh"
        shutil.copyfile(SOURCE, self.script)
        self.env = dict(PATH=f"{self.root}:/usr/bin:/bin", DREL_PROTO_PORT="8083")
        commands = {
            "lsof": 'case "$2" in :8080|:8081|:8083) echo 1234 ;; *) exit 1 ;; esac',
            "curl": """case "${!#}" in
                http://localhost:8080/health) echo "${CODE:-204}" ;;
                http://localhost:8081/|http://localhost:8083/index.html) echo 200 ;;
                *) exit 1 ;;
            esac""",
        }
        for name, body in commands.items():
            path = self.root / name
            path.write_text("#!/bin/bash\n" + body + "\n")
            path.chmod(0o755)

    def invoke(self, name, **env):
        return subprocess.run(
            ["bash", str(self.script), name], text=True, capture_output=True,
            env={**self.env, **env}, timeout=10,
        )

    def test_already_running(self):
        proc = self.invoke("start")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("Backend (Go)", proc.stdout)
        self.assertIn("All 3 services running", proc.stdout)

    def test_stale_environment(self):
        proc = self.invoke("status", SWIFT_PORT="9876")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("localhost:8080", proc.stdout)
        self.assertNotIn("9876", proc.stdout)

    def test_health_codes(self):
        for code in ("200", "204", "503"):
            with self.subTest(code=code):
                proc = self.invoke("verify", CODE=code)
                self.assertEqual(proc.returncode, int(code == "503"), proc.stderr)
                self.assertIn("Backend /health -> " + code, proc.stdout)


if __name__ == "__main__":
    unittest.main()
