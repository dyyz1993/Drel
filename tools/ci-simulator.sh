#!/bin/bash
# The one simulator the Drel CI jobs may touch.
#
# A CI job that shuts every simulator on the runner down at once also shuts
# down the ones other CI jobs and people are testing on: a UI test in flight
# on another simulator dies with `Connection interrupted`. The jobs go through
# this script instead, which only ever names one device.
#
# Usage:
#   tools/ci-simulator.sh udid                    print the CI simulator's UDID
#   tools/ci-simulator.sh boot [udid]             boot that device and wait
#                                                 until it is up (default: the
#                                                 CI simulator)
#   tools/ci-simulator.sh prepare [udid]          `boot`, then silence the UI
#                                                 test subsystem's logging and
#                                                 pin the simulator's location
#   tools/ci-simulator.sh restore-logging [udid]  put that logging setting back
#   tools/ci-simulator.sh shutdown [udid]         shut that device down; a
#                                                 device that is missing,
#                                                 already shut down or not
#                                                 answering is not an error
#   tools/ci-simulator.sh within <seconds> -- <command…>
#                                                 run the command and stop it,
#                                                 with everything it started,
#                                                 when it has not finished in
#                                                 time (exit 124)
#
# Every simulator call has a time limit (`DREL_CI_SIMCTL_SECONDS`, default
# 300). On the hosted runner image of 2026-12-16 the simulator service now and
# then stops answering, and `simctl bootstatus` then never returns: on
# 2026-12-20 a smoke job spent about eighty minutes in these calls with nothing
# watching them — the watchdog around xcodebuild starts only afterwards — and
# ended at its two-hour limit with no log. A call that runs out of time makes
# `boot` and `prepare` fail, so the job's next attempt begins instead of the
# whole job timing out. Only the processes started here are stopped (xcrun
# execs simctl, so that is one process and what it spawns); the simulator
# service they talk to is never touched.
#
# The CI simulator is found by name (`DREL_CI_SIMULATOR_NAME`, default
# "Drel iPhone CI") in `xcrun simctl list devices available`. Nothing here
# addresses more than the one device it is given.
set -euo pipefail

NAME="${DREL_CI_SIMULATOR_NAME:-Drel iPhone CI}"
LIMIT="${DREL_CI_SIMCTL_SECONDS:-300}"

within() {
  # Run a command and stop it, together with what it started, when it has not
  # finished after the given number of seconds. The status is the command's
  # own, or 124 when the command was stopped. The command is asked about by
  # its process id once a second, and stopped by process id too: nothing here
  # depends on job control, a terminal or a session, so it behaves the same
  # in a CI step as on a developer's machine. The limit is wall-clock time,
  # not turns of the loop: on a starved runner one `sleep 1` took five
  # seconds, and a 300-second limit on `simctl shutdown` ran for 27 minutes
  # (2026-12-20).
  local limit="${1:-}" pid status=0 started=$SECONDS
  if [[ $# -lt 3 || ! "$limit" =~ ^[0-9]+$ || "$2" != "--" ]]; then
    echo "usage: $0 within <seconds> -- command…" >&2
    return 2
  fi
  shift 2
  "$@" </dev/null &
  pid=$!
  while kill -0 "$pid" 2>/dev/null && (( SECONDS - started < limit )); do
    sleep 1
  done
  if kill -0 "$pid" 2>/dev/null; then
    # Out of time: TERM, five seconds, KILL.
    signal_tree "$pid" TERM
    started=$SECONDS
    while kill -0 "$pid" 2>/dev/null && (( SECONDS - started < 5 )); do
      sleep 1
    done
    kill -0 "$pid" 2>/dev/null && signal_tree "$pid" KILL
  fi
  # A command that was stopped by a signal it did not raise itself is reported
  # as "out of time", whatever number the shell gives it.
  wait "$pid" 2>/dev/null || status=$?
  case "$status" in
    143 | 137) status=124 ;;
  esac
  return "$status"
}

signal_tree() {  # $1 = process id, $2 = TERM or KILL: what it started first, then the process itself
  local child
  for child in $(ps -axo pid=,ppid= | awk -v parent="$1" '$2 == parent { print $1 }'); do
    signal_tree "$child" "$2" || true
  done
  # A process that has just gone is not an error here.
  kill "-$2" "$1" 2>/dev/null || true
}

simctl_bounded() {  # $1 = what, for the message; rest = the simctl arguments
  # Run one simctl command quietly. Its own status comes back, or 124 when it
  # did not finish within the limit; either way the reason is on stderr.
  local what="$1" status=0
  shift
  within "$LIMIT" -- xcrun simctl "$@" >/dev/null 2>&1 || status=$?
  if (( status == 124 )); then
    echo "ci-simulator: simctl $what did not finish within ${LIMIT}s" >&2
  elif (( status != 0 )); then
    echo "ci-simulator: simctl $what failed (status $status)" >&2
  fi
  return "$status"
}

ci_udid() {
  local listing status=0
  listing="$(within "$LIMIT" -- xcrun simctl list devices available)" || status=$?
  if (( status != 0 )); then
    echo "ci-simulator: simctl list devices available did not finish (status $status)" >&2
    return "$status"
  fi
  awk -v name="$NAME" '
    $0 ~ "^    " name " \\(" && match($0, /\([0-9A-Fa-f-]+\)/) {
      print substr($0, RSTART + 1, RLENGTH - 2)
      exit
    }' <<< "$listing"
}

ci_boot() {  # $1 = udid
  local id="$1" status=0
  # A device that is already up answers with an error; whether it booted here
  # or earlier does not matter, `bootstatus` is asked next.
  simctl_bounded "boot $id" boot "$id" || status=$?
  (( status != 124 )) || return 124
  simctl_bounded "bootstatus $id" bootstatus "$id" -b
}

ci_arg() {  # $1 = the argument given on the command line
  local id
  # xcodebuild's `id=` prefix is accepted: the jobs carry it on the device
  # they pass around, and simctl wants the bare UDID.
  id="${1:-}"
  id="${id#id=}"
  id="${id:-$(ci_udid)}"
  if [ -z "$id" ]; then
    echo "no simulator named \"$NAME\"" >&2
    exit 1
  fi
  echo "$id"
}

case "${1:-}" in
  within)
    shift
    within "$@"
    ;;
  udid)
    id="$(ci_udid)"
    if [ -z "$id" ]; then
      echo "no simulator named \"$NAME\"" >&2
      exit 1
    fi
    echo "$id"
    ;;
  boot | prepare | restore-logging)
    id="$(ci_arg "${2:-}")"
    case "$1" in
      boot | prepare) ci_boot "$id" ;;
    esac
    case "$1" in
      prepare)
        # XCTAutomationSupport logs every accessibility attribute it fetches at
        # Default level (518k lines in 14 minutes for one session). A process that
        # logs that much is quarantined by libtrace ("QUARANTINED DUE TO HIGH
        # LOGGING VOLUME" in the unified log), and a UI test that walks many
        # screens — the SDK Lab guard does 23 — did not get through a session
        # before this. That stream is diagnostics only; turn it off for this
        # simulator. The setting survives a simulator shutdown and boot, which
        # is why `restore-logging` is the job's last word on it. This is a
        # simulator-scoped `log config` (no sudo) and only touches
        # com.apple.dt.xctest on this one device.
        simctl_bounded "log config $id" spawn "$id" log config --mode "level:off" --subsystem com.apple.dt.xctest
        # The SDK Lab guard asks `getLocation` for a real fix: give the simulator
        # a location so CoreLocation answers coordinates.
        simctl_bounded "location $id" location "$id" set 31.2304,121.4737
        ;;
      restore-logging)
        simctl_bounded "log config --reset $id" spawn "$id" log config --reset --subsystem com.apple.dt.xctest || true
        ;;
    esac
    ;;
  shutdown)
    # How a job leaves the runner: a device that is not there, already off or
    # not answering is left alone, not an error.
    id=""
    if [ -n "${2:-}" ]; then id="${2#id=}"; else id="$(ci_udid)" || true; fi
    if [ -n "$id" ]; then
      simctl_bounded "shutdown $id" shutdown "$id" || true
    fi
    ;;
  *)
    echo "usage: $0 udid | boot [udid] | prepare [udid] | restore-logging [udid] | shutdown [udid] | within <seconds> -- command…" >&2
    exit 2
    ;;
esac
