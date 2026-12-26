#!/usr/bin/env bash
# Exercise both public build commands without changing a deployment directory.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
scripts="$root/tools/selfhosted"
work="$(mktemp -d "${TMPDIR:-/tmp}/drel-build.XXXXXX")"
work="$(cd "$work" && pwd)"
trap 'rm -rf -- "$work"' EXIT

# Both paths must work when invoked from outside the checkout.
(
  cd "$work"
  unset DREL_NATIVE_ARCH
  DREL_NATIVE_OUTPUT_DIR="native output" "$scripts/build-native.sh"
  DREL_NATIVE_OUTPUT_DIR="legacy output" "$root/tools/build-drel-selfhosted-native.sh"
  "$root/tools/build-drel-selfhosted-package.sh" \
    --arch amd64 --domain example.invalid --out "$work/legacy package"
)
native="$work/native output/drel-selfhosted"
test -x "$native"
cmp "$native" "$work/legacy output/drel-selfhosted"
cmp "$native" "$work/legacy package/dist/drel-selfhosted"
echo "PASS: legacy build entry points produce the same binary"

for arch in amd64 arm64 arm; do
  out="$work/package $arch"
  (
    cd "$work"
    "$scripts/build-package.sh" --arch "$arch" --domain example.invalid --out "package $arch"
  )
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

for build in "$scripts/build-package.sh" "$root/tools/build-drel-selfhosted-package.sh"; do
  if "$build" --arch unsupported --domain example.invalid --out "$work/unsupported"; then
    echo "FAIL: accepted unsupported architecture" >&2
    exit 1
  else
    test "$?" -eq 1
  fi
done
echo "PASS: both entry points reject unsupported architectures"

for pair in "$scripts/create-pairing.sh" "$root/tools/create-drel-selfhost-pairing.sh"; do
  if "$pair" 2>/dev/null; then
    echo "FAIL: missing pairing address accepted" >&2
    exit 1
  else
    test "$?" -eq 64
  fi
done
echo "PASS: pairing entry points preserve the usage error"
