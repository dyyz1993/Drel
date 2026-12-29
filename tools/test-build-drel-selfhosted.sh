#!/usr/bin/env bash
# Exercise both public build commands without changing a deployment directory.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/drel-build.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT

# A relative path is interpreted at the caller, not inside Server/native.
(
  cd "$work"
  unset DREL_NATIVE_ARCH
  DREL_NATIVE_OUTPUT_DIR="native output" \
    bash "$root/tools/build-drel-selfhosted-native.sh"
)
native="$work/native output/drel-selfhosted"
test -x "$native"

for arch in amd64 arm64 arm; do
  out="$work/package $arch"
  bash "$root/tools/build-drel-selfhosted-package.sh" \
    --arch "$arch" --domain example.invalid --out "$out"
  binary="$out/dist/drel-selfhosted"
  test -x "$binary"
  test -s "$out/dist/drel-selfhosted.service"
  grep -Eq '^GATEWAY_PRIVATE_KEY=[A-Za-z0-9_-]{43}$' "$out/dist/drel.env"
  test -s "$out/dist/reverse-proxy.caddyfile"
  env_path="$(sed -n 's/^EnvironmentFile=//p' "$out/dist/drel-selfhosted.service")"
  test -n "$env_path"
  grep -Fq "dist/drel.env $env_path" "$out/DEPLOY.md"

  # Inspect Go's build metadata so the test works even on a different host OS.
  go version -m "$binary" >"$work/build-info"
  grep -Eq '^[[:space:]]+path[[:space:]]+drel-selfhosted$' "$work/build-info"
  for setting in GOOS=linux "GOARCH=$arch" CGO_ENABLED=0; do
    grep -Eq "^[[:space:]]+build[[:space:]]+$setting$" "$work/build-info"
  done
  echo "PASS: Linux $arch deployment package"
done

cmp "$native" "$work/package amd64/dist/drel-selfhosted"
echo "PASS: identical native and packaged amd64 binaries"

if bash "$root/tools/build-drel-selfhosted-package.sh" \
  --arch unsupported --domain example.invalid --out "$work/unsupported"; then
  echo "FAIL: accepted unsupported architecture" >&2
  exit 1
fi
echo "PASS: unsupported architecture rejected"
