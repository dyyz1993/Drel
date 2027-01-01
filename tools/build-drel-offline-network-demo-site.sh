#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
exec python3 "$ROOT/tools/drel_offline_packages.py" offline-network "${1:-$ROOT/build/drel-site-staging}"
