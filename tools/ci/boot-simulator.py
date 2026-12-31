"""Wait for the temporary simulator to finish its first boot before testing."""

import os
import subprocess
import sys
import time


def boot(udid):
    # Cold iOS 26 runtimes on the hosted Intel VMs can spend more than
    # five minutes on first-boot migration. Keep the shorter local limit.
    intel = os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted" and os.environ.get("RUNNER_ARCH") == "X64"
    limit = 900 if intel else 300
    start = time.monotonic()
    try:
        subprocess.run(["xcrun", "simctl", "bootstatus", udid, "-b"], timeout=limit, check=True)
    except subprocess.TimeoutExpired:
        sys.exit(f"::error::Simulator failed to finish booting in {limit}s. No tests started.")
    except subprocess.CalledProcessError as error:
        sys.exit(f"::error::Simulator boot failed with exit code {error.returncode}. No tests started.")
    print(f"::notice::Simulator ready in {time.monotonic() - start:.1f}s (limit {limit}s)")


if __name__ == "__main__":
    boot(sys.argv[1])
