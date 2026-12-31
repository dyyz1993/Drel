#!/usr/bin/env bash
set -euo pipefail

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
out_dir="${DREL_NATIVE_OUTPUT_DIR:-$root_dir/Server/native/dist}"
arch="${DREL_NATIVE_ARCH-amd64}"
case "$arch" in
  amd64|arm64|arm) ;;
  *) echo "Unsupported architecture: $arch" >&2; exit 1 ;;
esac

mkdir -p "$out_dir"
# Resolve caller-relative output before Go changes to the module directory.
out_dir="$(cd "$out_dir" && pwd)"

# Keep exported source archives and Git checkouts reproducible.
GOOS=linux GOARCH="$arch" CGO_ENABLED=0 \
  go -C "$root_dir/Server/native" build -buildvcs=false -trimpath -ldflags='-s -w' \
  -o "$out_dir/drel-selfhosted" .
chmod 0755 "$out_dir/drel-selfhosted"
shasum -a 256 "$out_dir/drel-selfhosted"
