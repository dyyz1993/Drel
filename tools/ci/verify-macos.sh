#!/usr/bin/env bash
# Run from the checkout under test. The driver can live in a separate checkout.
set -euo pipefail
export COCOAPODS_DISABLE_STATS=true
# The build job has already generated this workspace and compiled Debug.
if (( $# > 1 )) || [[ -n "${1:-}" && ${1:-} != --unit-tests-only ]]; then
    echo "usage: $0 [--unit-tests-only]" >&2
    exit 2
fi
units_only=false
if [[ ${1:-} == --unit-tests-only ]]; then units_only=true; fi
sha=$(git rev-parse HEAD)
[[ "$sha" == "${EXPECTED_SHA:-$sha}" ]] || { echo 'Unexpected source revision' >&2; exit 1; }
out="$PWD/build/verification"
mkdir -p "$out"
report="$out/results.md"
if [[ -e "$report" ]]; then
    echo 'Use a fresh checkout to avoid mixing results from different runs.' >&2
    exit 1
fi

report_line() {
    printf '%s\n' "$*" | tee -a "$report"
    if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then printf '%s\n' "$*" >> "$GITHUB_STEP_SUMMARY"; fi
}

report_line "## Simulator verification for $sha"
report_line "$(xcodebuild -version | paste -sd ' ' -)"
report_line "iOS SDK $(xcrun --sdk iphonesimulator --show-sdk-version)"
pin=$(cat framework-revision.txt)
[[ "$pin" =~ ^[a-f0-9]{40}$ ]] || { echo 'Invalid framework revision' >&2; exit 1; }
export WBK_FRAMEWORK_PATH=../WebBridgeKit-Framework
if [[ ! -e "$WBK_FRAMEWORK_PATH" ]]; then
    git init -q "$WBK_FRAMEWORK_PATH"
    git -C "$WBK_FRAMEWORK_PATH" fetch -q --depth 1 https://github.com/dyyz1993/WebBridgeKit-Framework.git "$pin"
    git -C "$WBK_FRAMEWORK_PATH" checkout -q --detach FETCH_HEAD
fi
if [[ $(git -C "$WBK_FRAMEWORK_PATH" rev-parse HEAD) != "$pin" ]] ||
   [[ -n $(git -C "$WBK_FRAMEWORK_PATH" status --porcelain) ]]; then
    echo 'The adjacent SDK must be clean and match framework-revision.txt. Use a fresh checkout.' >&2
    exit 1
fi
report_line "WebBridgeKit $pin"
if ! $units_only; then
    xcodegen generate
    pod install
fi
bash tools/verify-project-generated.sh
workspace=Drel.xcworkspace

# The same destination and DerivedData are reused within one revision only.
failures=0
run_xcode() {
    local name=$1
    shift
    local bundle="$out/$name.xcresult" log="$out/$name.log" status=0
    echo "::group::$name"
    xcodebuild -quiet "$@" -workspace "$workspace" -sdk iphonesimulator \
        -derivedDataPath "$PWD/build/DerivedData" -resultBundlePath "$bundle" \
        CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO > "$log" 2>&1 || status=$?
    echo "::endgroup::"
    if [[ $status != 0 ]]; then
        # Diagnostics stay visible via the check API even if artifact storage is full.
        grep -E 'error:|Test Case .* failed|Testing failed|^xcodebuild:' "$log" | head -n 6 | \
            sed 's/%/%25/g; s/^/::error::/' || true
        tail -n 20 "$log"
    fi
    if [[ $1 == test ]]; then
        if ! xcrun xcresulttool get test-results summary --path "$bundle" > "$out/$name.json" ||
           ! python3 - "$out/$name.json" "$name" "$report" <<'PY'
import json, os, sys
from pathlib import Path
data = json.loads(Path(sys.argv[1]).read_text())
passed, failed, skipped = (data[k + "Tests"] for k in ("passed", "failed", "skipped"))
text = f"{sys.argv[2]} — {passed} passed, {failed} failed, {skipped} skipped"
print(f"::notice::{text}")
for path in [sys.argv[3], os.environ.get("GITHUB_STEP_SUMMARY")]:
    if path:
        with open(path, "a") as report:
            print(f"- {text}", file=report)
if failed or not passed or data.get("result") != "Passed":
    sys.exit(1)
PY
        then
            status=1
        fi
    fi
    if [[ $status != 0 ]]; then
        report_line "- $name failed (exit $status)"
        echo "::error::$name failed. See the build log and result bundle."
        failures=$((failures+1))
    else
        echo "::notice::$name succeeded"
        report_line "- $name succeeded"
    fi
}

if ! $units_only; then
    for cfg in Debug Release Drel15Release; do
        run_xcode "Drel-$cfg" build -scheme Drel -configuration "$cfg" \
            -destination 'generic/platform=iOS Simulator'
    done
fi
if [[ -f tools/test-launch-data-preservation.sh ]]; then
    bash tools/test-launch-data-preservation.sh
fi

# Create a disposable device compatible with an installed runtime. Never erase
# or change a developer's existing simulator, including on a local Mac.
udid=$(python3 - <<'PY'
import json, os, subprocess, sys

def simctl(*args):
    return subprocess.check_output(["xcrun", "simctl", *args], text=True, timeout=180).strip()

devices = json.loads(simctl("list", "devices", "available", "-j"))["devices"]
options = []
for runtime, items in devices.items():
    if ".iOS-" not in runtime:
        continue
    version = tuple(int(part) for part in runtime.split(".iOS-")[-1].split("-"))
    for item in items:
        model = item.get("deviceTypeIdentifier", "")
        if ".iPhone-" in model and item.get("isAvailable"):
            options.append((version, runtime, model))
if not options:
    sys.exit("No installed iPhone simulator runtime. Tests cannot run.")
_, runtime, model = max(options)
print(f"Testing on {runtime} {model}", file=sys.stderr)
print(simctl("create", f"PR-check-{os.getpid()}", model, runtime))
PY
)
[[ "$udid" =~ ^[A-Fa-f0-9-]{36}$ ]] || { echo 'Could not create simulator' >&2; exit 1; }
cleanup() {
    xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
    xcrun simctl delete "$udid" || true
}
trap cleanup EXIT
python3 - "$udid" <<'PY'
import plistlib, sys
from pathlib import Path
prefs = Path.home() / "Library/Developer/CoreSimulator/Devices" / sys.argv[1] / "data/Library/Preferences/.GlobalPreferences.plist"
prefs.parent.mkdir(exist_ok=True, parents=True)
values = plistlib.loads(prefs.read_bytes()) if prefs.exists() else {}
values.update(AppleLanguages=["zh-Hans"], AppleLocale="zh_CN")
prefs.write_bytes(plistlib.dumps(values, fmt=plistlib.FMT_BINARY))
PY
python3 - "$udid" <<'PY'
import subprocess, sys
subprocess.run(["xcrun", "simctl", "bootstatus", sys.argv[1], "-b"], timeout=300, check=True)
PY
destination="platform=iOS Simulator,id=$udid"
# Only start fixture services automatically on a disposable hosted VM.
if [[ ${RUNNER_ENVIRONMENT:-} == github-hosted ]]; then
    # Revisions before the Go port cleanup still use SWIFT_PORT for status.
    SWIFT_PORT=8080 bash scripts/services.sh start
    SWIFT_PORT=8080 bash scripts/services.sh verify
fi
run_xcode DrelTests test -scheme Drel -configuration Debug \
    -destination "$destination" -parallel-testing-enabled NO -only-testing:DrelTests
if ! $units_only; then
    run_xcode DrelSmokeTests test -scheme DrelUITests -configuration Debug \
        -destination "$destination" -parallel-testing-enabled NO -only-testing:DrelUITests/DrelSmokeTests
fi
if [[ $failures != 0 ]]; then
    echo "$failures Xcode invocation(s) failed." >&2
    exit 1
fi
