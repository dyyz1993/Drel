#!/usr/bin/env bash
# Compatibility entry point for existing automation.
set -euo pipefail
# This command has always resolved relative --out paths at the repository root.
cd "$(dirname "${BASH_SOURCE[0]}")/.."
exec "$PWD/tools/selfhosted/build-package.sh" "$@"
