#!/bin/bash
# Run an xcodebuild test command and stop it when the run gets stuck.
#
# On the hosted macOS image (20261216.0451 and later) a test run gets stuck in
# two ways. Some first attempts never reach the simulator's device service:
# xcodebuild logs `unable to connect to
# "com.apple.instruments.deviceservice.lockdown"` about ten minutes in and then
# sits for another half hour before it reports "The test runner hung before
# establishing connection." — no test runs, and on 2026-12-19 that cost 54 of
# the UI fidelity job's 60 minutes. And a test that relaunches the app can
# hang in "Setting up automation session": on 2026-12-20 the first test of the
# SDK lab leg sat there for 78 minutes. The next attempt, on a simulator that
# is already up, starts its tests in about three minutes.
#
# This wrapper runs the command with its output in a log file and stops it
# (exit 124) when it prints nothing for a stall period, or when no test suite
# has started and that connect error has been in the log for a grace period.
#
# The start budget is only a backstop, and a wide one. At twenty minutes it
# stopped a run on 2026-12-20 whose tests were two minutes under way: a slow
# build had taken seventeen, and the test lines had not reached the log file
# yet. On that image the build output arrives as it is printed, but what the
# UI tests print reached the file minutes late (inferred: the stop came at the
# end of the budget although the file had grown a moment before, so no stall
# explains it). A run that keeps printing is therefore left alone until it
# goes quiet; the stall period is longer than the quietest healthy phase seen
# there, three minutes between two batches of test output. A command that
# finishes on its own prints its log here and exits with the command's own
# status, so the caller can still pipe this into xcpretty.
#
# Usage:
#   tools/ci-xcodebuild-watchdog.sh --log RAW.log [--no-start-seconds N]
#       [--connect-error-grace-seconds N] [--stall-seconds N]
#       [--poll-seconds N] -- COMMAND ...
# The defaults are what CI uses; the tests pass small thresholds.
set -u

LOG=""
# The defaults are what CI uses; the CI_WATCHDOG_* variables only let a
# harness shrink them.
NO_START_SECONDS="${CI_WATCHDOG_NO_START_SECONDS:-3600}"
GRACE_SECONDS="${CI_WATCHDOG_GRACE_SECONDS:-180}"
STALL_SECONDS="${CI_WATCHDOG_STALL_SECONDS:-900}"
POLL_SECONDS="${CI_WATCHDOG_POLL_SECONDS:-15}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --log) LOG="$2"; shift 2 ;;
    --no-start-seconds) NO_START_SECONDS="$2"; shift 2 ;;
    --connect-error-grace-seconds) GRACE_SECONDS="$2"; shift 2 ;;
    --stall-seconds) STALL_SECONDS="$2"; shift 2 ;;
    --poll-seconds) POLL_SECONDS="$2"; shift 2 ;;
    --) shift; break ;;
    *) echo "usage: ci-xcodebuild-watchdog.sh --log RAW.log [--no-start-seconds N] [--connect-error-grace-seconds N] [--stall-seconds N] [--poll-seconds N] -- COMMAND ..." >&2; exit 2 ;;
  esac
done
if [[ -z "$LOG" || $# -eq 0 ]]; then
  echo "usage: ci-xcodebuild-watchdog.sh --log RAW.log [--no-start-seconds N] [--connect-error-grace-seconds N] [--stall-seconds N] [--poll-seconds N] -- COMMAND ..." >&2
  exit 2
fi

"$@" > "$LOG" 2>&1 &
COMMAND_PID=$!
STARTED_AT=$(date +%s)
CONNECT_ERROR_AT=""
LAST_SIZE=0
GREW_AT=$STARTED_AT
REASON=""

while kill -0 "$COMMAND_PID" 2>/dev/null; do
  sleep "$POLL_SECONDS"
  kill -0 "$COMMAND_PID" 2>/dev/null || break
  NOW=$(date +%s)
  SIZE="$(wc -c < "$LOG" 2>/dev/null || echo 0)"
  if [[ "$SIZE" != "$LAST_SIZE" ]]; then
    LAST_SIZE="$SIZE"
    GREW_AT=$NOW
  fi
  if (( NOW - GREW_AT >= STALL_SECONDS )); then
    REASON="it printed nothing for ${STALL_SECONDS}s"
  elif ! grep -q -E "Test Suite ('[^']*' )?started|Test Case '-\[.*\]' started" "$LOG" 2>/dev/null; then
    # Tests not under way yet.
    if [[ -z "$CONNECT_ERROR_AT" ]] \
      && grep -q 'unable to connect to "com.apple.instruments.deviceservice.lockdown"' "$LOG" 2>/dev/null; then
      CONNECT_ERROR_AT=$NOW
    fi
    if [[ -n "$CONNECT_ERROR_AT" ]] && (( NOW - CONNECT_ERROR_AT >= GRACE_SECONDS )); then
      REASON="the simulator's device service has been unreachable for ${GRACE_SECONDS}s and no test suite has started"
    elif (( NOW - STARTED_AT >= NO_START_SECONDS )); then
      REASON="no test suite started within ${NO_START_SECONDS}s"
    fi
  fi
  if [[ -n "$REASON" ]]; then
    kill "$COMMAND_PID" 2>/dev/null
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      kill -0 "$COMMAND_PID" 2>/dev/null || break
      sleep 1
    done
    kill -9 "$COMMAND_PID" 2>/dev/null
    break
  fi
done

wait "$COMMAND_PID" 2>/dev/null
STATUS=$?

if [[ -n "$REASON" ]]; then
  echo "ci-xcodebuild-watchdog: stopped the command: $REASON" >&2
  echo "--- last 40 lines of its output ---" >&2
  tail -n 40 "$LOG" >&2 2>/dev/null
  exit 124
fi

cat "$LOG"
exit "$STATUS"
