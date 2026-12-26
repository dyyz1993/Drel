#!/usr/bin/env bash
# Run the real architecture gate on an isolated source tree.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
cd "$fixture"
mkdir -p tools SuperApp/Sources NotificationServiceExtension SuperAppUITests
cp "$root"/tools/architecture-lint*.{sh,txt} "$root/tools/force-unwrap.yml" tools/
if [[ -f "$root/tools/check-ui-test-rules.py" ]]; then
    cp "$root/tools/check-ui-test-rules.py" tools/
fi
echo 'func testFixture() {}' > SuperAppUITests/Fixture.swift
mkdir -p SuperApp/Sources/Views
for file in Views/DiagnosticsView.swift ManifestCacheDemo.swift; do
    printf '#if DEBUG\n#endif\n' > "SuperApp/Sources/$file"
done
cat > SuperApp/Sources/Probe.swift <<'SWIFT'
let forced = value! // the comment must not hide the expression
let second = optionalArray[0]!
let comparison = first != second
let negation = !enabled
let text = "value!"
// let comment = ignored!
var implicit: String!
SWIFT

bash tools/architecture-lint.sh --ci > result
grep -F 'Probe.swift:1:' result
grep -F 'Probe.swift:2:' result
test "$(grep -c '(force_unwrapping)' result)" = 2
echo "PASS: two explicit unwraps, no operator, string, comment or type matches"
