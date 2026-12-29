#!/usr/bin/env bash
# Exercise the Store launch extensions against in-memory stores on Linux or macOS.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Keep both extensions intact, including conditional compilation. Their Store
# paths need only Foundation and the test doubles supplied by the runner.
for file in AppDelegate+LaunchFixtures.swift AppDelegate+Migrations.swift; do
    {
        echo 'import Foundation'
        sed '/^import /d' "SuperApp/Sources/Application/$file"
    } > "$work/$file"
done

status=0
for policy in container managed; do
    flags=(-D DREL_CONTAINER_ONLY)
    if [[ "$policy" == managed ]]; then
        flags+=(-D DREL_V2_MANAGED_ACTIONS_ONLY)
    fi
    swiftc -parse-as-library -swift-version 5 "${flags[@]}" "$work"/*.swift \
        tools/fixtures/LaunchDataPreservation.swift -o "$work/check"
    echo "Store launch ($policy)"
    "$work/check" || status=1
done
exit "$status"
