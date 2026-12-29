#!/usr/bin/env bash
# Exercise the real gate in a disposable source tree without changing the host app.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
cd "$fixture"
mkdir -p SuperApp/Sources tools bin
cp "$root/tools/design-lint.sh" tools/

cat > SuperApp/Sources/Valid.swift <<'SWIFT'
let x = cell.label
let y = view.secondaryLabel
let z = .labelText
let a = .tertiaryLabelAlt
if case .label = value {}
if case .label{
}
// let color = .label
SWIFT
echo 'let x = .secondaryLabel' > SuperApp/Sources/ThemeTokens.swift
bash tools/design-lint.sh --ci > clean.log

cat > SuperApp/Sources/Colors.swift <<'SWIFT'
let foreground = .label
let background = .secondaryLabel
paint(.tertiaryLabel)
SWIFT
status=0
bash tools/design-lint.sh --ci --verbose > violations.log || status=$?
test "$status" -eq 1
test "$(grep -Fc '[color:semantic-label]' violations.log)" -eq 3
for line in 1 2 3; do
    grep -F 'SuperApp/Sources/Colors.swift:'"$line" violations.log > /dev/null
done

# A failing search must never behave like a search with no matches.
printf '%s\n' '#!/bin/sh' 'exit 2' > bin/rg
chmod +x bin/rg
status=0
PATH="$fixture/bin:$PATH" bash tools/design-lint.sh --ci > failed.log 2>&1 || status=$?
test "$status" -eq 2
grep -F 'ripgrep failed' failed.log > /dev/null
echo 'PASS: clean and exempt sources, three semantic colors, and a failed ripgrep scan'
