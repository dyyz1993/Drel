#!/bin/bash
# Prove ci-xcodebuild-watchdog.sh without Xcode: a stand-in command acts out
# each kind of xcodebuild run, and the thresholds are seconds instead of
# minutes.
#
# Usage:
#   bash tools/test-ci-xcodebuild-watchdog.sh
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
WATCHDOG="$HERE/ci-xcodebuild-watchdog.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

STUB="$WORK/stub.sh"
cat > "$STUB" <<'STUB'
#!/bin/bash
# A stand-in for xcodebuild. The first argument says how the run goes; what it
# prints is xcodebuild's own wording.
CONNECT='iOSSimulator: <DVTiPhoneSimulator> unable to connect to "com.apple.instruments.deviceservice.lockdown" - timed out after 120 seconds'
STARTED="Test Suite 'DrelUITests.xctest' started at 2026-12-19T22:03:48.000Z"
case "$1" in
  pass)
    echo "Building"; echo "$STARTED"; sleep 1
    echo "Test Case '-[DrelUITests.UIFidelityTests testA]' started."; echo "** TEST SUCCEEDED **"; exit 0 ;;
  fail)
    echo "$STARTED"; sleep 1; echo "** TEST FAILED **"; exit 65 ;;
  connect-error)
    echo "Building"; echo "$CONNECT"; exec sleep 300 ;;
  silent)
    echo "Building"; exec sleep 300 ;;
  error-after-start)
    echo "$STARTED"; sleep 1; echo "$CONNECT"; sleep 4; echo "** TEST SUCCEEDED **"; exit 0 ;;
  late-start)
    sleep 2; echo "$STARTED"; sleep 2; echo "** TEST SUCCEEDED **"; exit 0 ;;
  stall)
    echo "$STARTED"; echo "Setting up automation session"; exec sleep 300 ;;
  quiet-then-finish)
    echo "$STARTED"; sleep 3; echo "** TEST SUCCEEDED **"; exit 0 ;;
esac
STUB

FAILED=0
check() {  # $1 = condition as a bash string, $2 = name
  if eval "$1"; then
    echo "  [ok] $2"
  else
    echo "  [FAIL] $2 ($3)"
    FAILED=$((FAILED + 1))
  fi
}

run() {  # $1 = scenario, rest = watchdog options; sets RC, ELAPSED, OUT, ERR
  local scenario="$1" begun out
  shift
  begun=$(date +%s)
  out="$(bash "$WATCHDOG" --log "$WORK/raw.log" "$@" -- bash "$STUB" "$scenario" 2>"$WORK/stderr.log")"
  RC=$?
  ELAPSED=$(( $(date +%s) - begun ))
  OUT="$out"
  ERR="$(cat "$WORK/stderr.log")"
}

run pass
check '[[ $RC == 0 && "$OUT" == *"TEST SUCCEEDED"* ]]' "a run that finishes on its own exits with its status and prints its log" "rc=$RC out=$OUT"
check '[[ -z "$ERR" ]]' "and says nothing on stderr" "err=$ERR"

run fail
check '[[ $RC == 65 && "$OUT" == *"TEST FAILED"* ]]' "a failing run keeps xcodebuild's 65" "rc=$RC out=$OUT"

run connect-error --connect-error-grace-seconds 2 --poll-seconds 1
check '[[ $RC == 124 && $ELAPSED -le 20 ]]' "a run stuck on the simulator's connect error is stopped after the grace period" "rc=$RC seconds=$ELAPSED"
check '[[ "$ERR" == *"ci-xcodebuild-watchdog: stopped the command"* && "$ERR" == *"unable to connect to"* ]]' "and says why, with the tail of the run's output" "err=$ERR"

run silent --no-start-seconds 3 --poll-seconds 1
check '[[ $RC == 124 && $ELAPSED -le 20 ]]' "a run that says nothing is stopped when the start budget runs out" "rc=$RC seconds=$ELAPSED"

run error-after-start --no-start-seconds 2 --connect-error-grace-seconds 1 --poll-seconds 1
check '[[ $RC == 0 && $ELAPSED -ge 5 && "$OUT" == *"TEST SUCCEEDED"* ]]' "a connect error logged after the tests started is ignored" "rc=$RC seconds=$ELAPSED out=$OUT"

run late-start --no-start-seconds 3 --poll-seconds 1
check '[[ $RC == 0 && "$OUT" == *"TEST SUCCEEDED"* ]]' "a run whose tests start just inside the budget is left alone" "rc=$RC out=$OUT"

run stall --stall-seconds 2 --poll-seconds 1
check '[[ $RC == 124 && $ELAPSED -le 20 ]]' "a run whose tests started and then went silent is stopped after the stall period" "rc=$RC seconds=$ELAPSED"
check '[[ "$ERR" == *"printed nothing for 2s"* && "$ERR" == *"Setting up automation session"* ]]' "and the reason and the last lines are on stderr" "err=$ERR"

run quiet-then-finish --stall-seconds 10 --poll-seconds 1
check '[[ $RC == 0 && "$OUT" == *"TEST SUCCEEDED"* ]]' "a short silence inside the stall period is not a stall" "rc=$RC out=$OUT"

bash "$WATCHDOG" --log "$WORK/raw.log" >/dev/null 2>&1
USAGE_RC=$?
check '[[ $USAGE_RC == 2 ]]' "no command is a usage error" "rc=$USAGE_RC"

# The defaults are what CI runs with. A twenty-minute start budget stopped a
# run whose tests were under way (2026-12-20): a slow build and the late test
# output of that image need this much room.
DEFAULTS="$(grep -E '^((NO_START|STALL)_SECONDS)=' "$WATCHDOG")"
check '[[ "$DEFAULTS" == *"NO_START_SECONDS=\"\${CI_WATCHDOG_NO_START_SECONDS:-3600}\""* && "$DEFAULTS" == *"STALL_SECONDS=\"\${CI_WATCHDOG_STALL_SECONDS:-900}\""* ]]' "the start budget stays at an hour and the stall period at fifteen minutes" "defaults=$DEFAULTS"

echo
if [[ $FAILED -eq 0 ]]; then
  echo "PASS: all 13 ci-xcodebuild-watchdog cases hold."
else
  echo "FAIL: $FAILED of the 13 ci-xcodebuild-watchdog cases failed."
fi
exit $(( FAILED != 0 ))
