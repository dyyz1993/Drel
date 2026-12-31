#!/usr/bin/env bash
# Install only for this GitHub Actions job. Avoid Homebrew dependency upgrades.
set -euo pipefail

if command -v rg >/dev/null && rg --version; then
  exit 0
fi

version=16.0.0
case "$(uname -sm)" in
  'Darwin arm64')
    arch=aarch64
    digest=5a145656d5067144001bfce6648767fd3254599aa736f1ffdb7fb907760b8ca1
    ;;
  'Darwin x86_64')
    arch=x86_64
    digest=aa9183b0e0bfac03c5818895ad18b75001c402d230063898abfe5a58cd413caa
    ;;
  *)
    echo 'Expected a macOS runner with Apple silicon or Intel.' >&2
    exit 1
    ;;
esac

asset="ripgrep-$version-$arch-apple-darwin"
dir=$(mktemp -d "$RUNNER_TEMP/ripgrep.XXXXXX")
cd "$dir"
curl --fail --silent --show-error --location --retry 2 --max-time 90 \
  "https://github.com/BurntSushi/ripgrep/releases/download/$version/$asset.tar.gz" -o rg.tar.gz
echo "$digest  rg.tar.gz" | shasum -a 256 -c -
tar -xzf rg.tar.gz "$asset/rg"
"$dir/$asset/rg" --version
echo "$dir/$asset" >> "$GITHUB_PATH"
