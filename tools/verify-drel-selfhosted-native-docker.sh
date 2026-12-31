#!/usr/bin/env bash
# Compatibility entry point for existing automation.
set -euo pipefail
exec "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/selfhosted/verify-native-docker.sh" "$@"
