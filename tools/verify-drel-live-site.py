#!/usr/bin/env python3
"""Prove the live website serves the files that were just deployed.

Usage:
    python3 tools/verify-drel-live-site.py [--dir build/drel-site-staging] [--origin https://drel.app]

Compares the bytes of a few build-output files (the skill index, the skill
manifest, one schema, one offline package) with what the public origin
returns. The Cloudflare edge answers a request without a User-Agent with 403,
so every request names one. The check retries for a short while because a
Pages deployment is accepted before every edge location serves it.
"""
from __future__ import annotations

import argparse
import hashlib
import sys
import time
import urllib.request
from pathlib import Path

# Byte-exact on the wire: none of these are minified or rewritten by Pages.
PROBES = [
    "skills/index.json",
    "skills.json",
    "schemas/message-v1.schema.json",
    "robots.txt",
]

USER_AGENT = "drel-site-verify/1.0 (+https://github.com/dyyz1993/Drel)"
ATTEMPTS = 8
WAIT_SECONDS = 15


def fetch(url: str) -> tuple[int, bytes]:
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Cache-Control": "no-cache"})
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return response.status, response.read()
    except urllib.error.HTTPError as error:
        return error.code, b""


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--dir", default="build/drel-site-staging")
    parser.add_argument("--origin", default="https://drel.app")
    args = parser.parse_args()
    root = Path(args.dir)

    probes = [name for name in PROBES if (root / name).is_file()]
    if not probes:
        print("FAIL no probe file exists under %s: %s" % (root, ", ".join(PROBES)))
        return 1

    passed = failed = 0
    for name in probes:
        url = "%s/%s" % (args.origin.rstrip("/"), name)
        expected = hashlib.sha256((root / name).read_bytes()).hexdigest()
        for attempt in range(1, ATTEMPTS + 1):
            status, body = fetch(url)
            actual = hashlib.sha256(body).hexdigest() if body else "-"
            if status == 200 and actual == expected:
                print("PASS %-36s sha256 %s (attempt %d)" % (name, expected[:16], attempt))
                passed += 1
                break
            if attempt == ATTEMPTS:
                print("FAIL %-36s HTTP %s sha256 %s, expected %s" % (name, status, actual[:16], expected[:16]))
                failed += 1
                break
            time.sleep(WAIT_SECONDS)

    print("Summary: %d passed, %d failed" % (passed, failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
