#!/usr/bin/env bash
# Run from the checkout under test. The driver can live in a separate checkout.
set -euo pipefail
export COCOAPODS_DISABLE_STATS=true
# The PR build job already generated the workspace in unit-only mode.
# Only the two separate steps on a disposable GitHub VM hand off a device.
mode=${1:-}
case "$mode" in
    ""|--unit-tests-only) ;;
    --prepare-tests|--run-tests)
        [[ ${RUNNER_ENVIRONMENT:-} == github-hosted ]] || exit 2 ;;
    *) echo "Unknown verification mode" >&2; exit 2 ;;
esac
(( $# <= 1 )) || exit 2
sha=$(git rev-parse HEAD)
[[ "$sha" == "${EXPECTED_SHA:-$sha}" ]] || { echo 'Unexpected source revision' >&2; exit 1; }
out="$PWD/build/verification"
mkdir -p "$out"
report="$out/results.md"
if [[ $mode == --run-tests ]]; then
    [[ -f "$report" && $(head -n 1 "$report") == "## Simulator verification for $sha" ]] ||
        { echo "Missing build report for this revision" >&2; exit 1; }
elif [[ -e "$report" ]]; then
    echo 'Use a fresh checkout to avoid mixing results from different runs.' >&2
    exit 1
fi

report_line() {
    printf '%s\n' "$*" | tee -a "$report"
    if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then printf '%s\n' "$*" >> "$GITHUB_STEP_SUMMARY"; fi
}

export WBK_FRAMEWORK_PATH=../WebBridgeKit-Framework
prepare_workspace() {
    report_line "## Simulator verification for $sha"
    report_line "$(xcodebuild -version | paste -sd ' ' -)"
    report_line "iOS SDK $(xcrun --sdk iphonesimulator --show-sdk-version)"
    pin=$(cat framework-revision.txt)
    [[ "$pin" =~ ^[a-f0-9]{40}$ ]] || { echo 'Invalid framework revision' >&2; exit 1; }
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
    if [[ $mode != --unit-tests-only ]]; then
        xcodegen generate
        pod install
    fi
    bash tools/verify-project-generated.sh
}
workspace=Drel.xcworkspace

# The same destination and DerivedData are reused within one revision only.
failures=0
run_xcode() {
    local name=$1
    shift
    local bundle="$out/$name.xcresult" log="$out/$name.log" status=0
    # The simulator test host needs its Keychain and App Group entitlements.
    # Ad-hoc signing uses no signing certificate or provisioning profile.
    local -a signing=(CODE_SIGN_IDENTITY=-)
    if [[ $1 == build ]]; then
        signing=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
    fi
    echo "::group::$name"
    xcodebuild -quiet "$@" -workspace "$workspace" -sdk iphonesimulator \
        -derivedDataPath "$PWD/build/DerivedData" -resultBundlePath "$bundle" \
        "${signing[@]}" > "$log" 2>&1 || status=$?
    echo "::endgroup::"
    if [[ $status != 0 ]]; then
        # Diagnostics stay visible via the check API even if artifact storage is full.
        grep -E 'error:|Test Case .* failed|Testing failed|^xcodebuild:' "$log" | head -n 6 | \
            sed 's/%/%25/g; s/^/::error::/' || true
        tail -n 20 "$log"
    fi
    if [[ $1 == test-without-building ]]; then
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

# Create a disposable device compatible with an installed runtime. Never erase
# or change a developer's existing simulator, including on a local Mac.
create_device() {
    python3 - <<'PY'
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
}
cleanup() {
    xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
    xcrun simctl delete "$udid" || true
}
seed_language() {
    python3 - "$udid" <<'PY'
import plistlib, sys
from pathlib import Path
prefs = Path.home() / "Library/Developer/CoreSimulator/Devices" / sys.argv[1] / "data/Library/Preferences/.GlobalPreferences.plist"
prefs.parent.mkdir(exist_ok=True, parents=True)
values = plistlib.loads(prefs.read_bytes()) if prefs.exists() else {}
values.update(AppleLanguages=["zh-Hans"], AppleLocale="zh_CN")
prefs.write_bytes(plistlib.dumps(values, fmt=plistlib.FMT_BINARY))
PY
}

if [[ $mode == --run-tests ]]; then
    udid=${PREPARED_DEVICE:-}
else
    prepare_workspace
    if [[ $mode != --unit-tests-only ]]; then
        for cfg in Debug Release Drel15Release; do
            run_xcode "Drel-$cfg" build -scheme Drel -configuration "$cfg" \
                -destination 'generic/platform=iOS Simulator'
        done
    fi
    if [[ -f tools/test-launch-data-preservation.sh ]]; then
        bash tools/test-launch-data-preservation.sh
    fi
    udid=$(create_device)
fi
uuid_pattern='^[a-fA-F0-9]{8}(-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$'
[[ "$udid" =~ $uuid_pattern ]] ||
    { echo 'Invalid temporary simulator ID' >&2; exit 1; }
trap cleanup EXIT
destination="platform=iOS Simulator,id=$udid"
if [[ $mode != --run-tests ]]; then
    # The Drel scheme contains both bundles. Compile once with the device
    # off, then run the two filters against that same build and destination.
    seed_language
    prior=$failures
    run_xcode DrelTestBundles build-for-testing -scheme Drel -configuration Debug \
        -destination "$destination" -jobs 2
    if [[ $failures != "$prior" ]]; then exit 1; fi
    if [[ $mode == --prepare-tests ]]; then
        echo "device_id=$udid" >> "$GITHUB_OUTPUT"
        trap - EXIT
        exit "$failures"
    fi
fi
python3 "$(dirname "${BASH_SOURCE[0]}")/boot-simulator.py" "$udid"
# Only start fixture services automatically on a disposable hosted VM.
if [[ ${RUNNER_ENVIRONMENT:-} == github-hosted ]]; then
    # Revisions before the Go port cleanup still use SWIFT_PORT for status.
    SWIFT_PORT=8080 bash scripts/services.sh start
    SWIFT_PORT=8080 bash scripts/services.sh verify
fi
run_xcode DrelTests test-without-building -scheme Drel -configuration Debug \
    -destination "$destination" -parallel-testing-enabled NO -only-testing:DrelTests
if [[ $mode != --unit-tests-only ]]; then
    run_xcode DrelSmokeTests test-without-building -scheme Drel -configuration Debug \
        -destination "$destination" -parallel-testing-enabled NO -only-testing:DrelUITests/DrelSmokeTests
fi
if [[ $failures != 0 ]]; then
    echo "$failures Xcode invocation(s) failed." >&2
    exit 1
fi
