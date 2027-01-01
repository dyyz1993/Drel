"""Create an isolated iPhone from the installed, available simulator pairs."""

import json
import os
import re
import subprocess
import sys


def simctl(*args):
    return subprocess.check_output(["xcrun", "simctl", *args], text=True, timeout=180).strip()


def available():
    return json.loads(simctl("list", "devices", "available", "-j"))["devices"]


def candidates(devices):
    options = set()
    for runtime, items in devices.items():
        # Device-specific runtimes may end in e.g. -iPhone19-4.
        match = re.search(r"\.iOS-(\d+(?:-\d+)*)", runtime)
        if not match:
            continue
        version = tuple(int(part) for part in match[1].split("-"))
        for item in items:
            model = item.get("deviceTypeIdentifier", "")
            if ".iPhone-" in model and item.get("isAvailable"):
                options.add((version, runtime, model))
    return sorted(options, reverse=True)


def create():
    label = f"PR-check-{os.getpid()}"
    for _, runtime, model in candidates(available()):
        try:
            udid = simctl("create", label, model, runtime)
        except subprocess.CalledProcessError:
            continue
        # Some simctl versions emit an error string on stdout.
        if not re.fullmatch(r"[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}", udid):
            continue
        if any(d.get("udid") == udid and d.get("isAvailable") for d in available().get(runtime, [])):
            print(f"Testing on {runtime} {model}", file=sys.stderr)
            return udid
        # Only dispose of the new device returned by our own create call.
        subprocess.run(["xcrun", "simctl", "delete", udid], timeout=60, check=False)
    sys.exit("No compatible iPhone simulator could be created. Tests cannot run.")


if __name__ == "__main__":
    print(create())
