#!/bin/bash
# Prove ci-simulator.sh without Xcode: a stand-in xcrun records every call and
# acts out a simulator service that answers, hangs or fails.
#
# Usage:
#   bash tools/test-ci-simulator.sh
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
SIMULATOR="$HERE/ci-simulator.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/bin"
cat > "$WORK/bin/xcrun" <<'XRUN'
#!/bin/bash
# A stand-in for xcrun: it records the call and does what FAKE_SIMCTL says.
echo "xrun $*" >> "$FAKE_LOG"
if [[ "$*" == "simctl list devices available" ]]; then
  if [[ "${FAKE_SIMCTL:-}" == "hang-list" ]]; then exec sleep 300; fi
  cat <<'LIST'
== Devices ==
-- iOS 26.0 --
    iPhone 16 Pro (11111111-1111-1111-1111-111111111111) (Shutdown)
    Drel iPhone CI (ABCD-1234-5678-9ABC-DEF012345678) (Shutdown)
LIST
  exit 0
fi
for argument in "$@"; do
  case "$argument:${FAKE_SIMCTL:-}" in
    bootstatus:hang-bootstatus) exec sleep 300 ;;
    shutdown:hang-shutdown) exec sleep 300 ;;
  esac
done
case "$*" in
  "simctl boot "*)
    # What simctl says about a device that is already up.
    if [[ "${FAKE_SIMCTL:-}" == "already-booted" ]]; then
      echo "Unable to boot device in current state: Booted" >&2
      exit 149
    fi
    ;;
  *" bootstatus "*)
    if [[ "${FAKE_SIMCTL:-}" == "fail-bootstatus" ]]; then
      echo "Unable to boot device because it is in an unsupported state" >&2
      exit 3
    fi
    ;;
  "simctl location "*)
    if [[ "${FAKE_SIMCTL:-}" == "fail-location" ]]; then
      echo "location set failed" >&2
      exit 1
    fi
    ;;
esac
exit 0
XRUN
chmod +x "$WORK/bin/xcrun"
export PATH="$WORK/bin:$PATH"
export FAKE_LOG="$WORK/calls.log"
# The stand-in commands write the process ids they want checked for into it.
export WORK
: > "$FAKE_LOG"

UDID=ABCD-1234-5678-9ABC-DEF012345678

FAILED=0
check() {  # $1 = condition as a bash string, $2 = name, $3 = detail
  if eval "$1"; then
    echo "  [ok] $2"
  else
    echo "  [FAIL] $2 ($3)"
    FAILED=$((FAILED + 1))
  fi
}

run() {  # $1 = what the stand-in does ("" = answers), $2 = the limit in seconds, rest = arguments; sets RC, ELAPSED, OUT, ERR
  local acting="$1" limit="$2" begun out
  shift 2
  begun=$(date +%s)
  out="$(FAKE_SIMCTL="$acting" DREL_CI_SIMCTL_SECONDS="$limit" bash "$SIMULATOR" "$@" 2>"$WORK/stderr.log")"
  RC=$?
  ELAPSED=$(( $(date +%s) - begun ))
  OUT="$out"
  ERR="$(cat "$WORK/stderr.log")"
}

run_without_terminal() {  # the same, in a new session that has no controlling terminal, as a CI step has none
  local acting="$1" limit="$2" begun out
  shift 2
  begun=$(date +%s)
  out="$(python3 -c 'import os, subprocess, sys; sys.exit(subprocess.run(sys.argv[1:], stdin=subprocess.DEVNULL, preexec_fn=os.setsid).returncode)' env FAKE_SIMCTL="$acting" DREL_CI_SIMCTL_SECONDS="$limit" bash "$SIMULATOR" "$@" 2>"$WORK/stderr.log")"
  RC=$?
  ELAPSED=$(( $(date +%s) - begun ))
  OUT="$out"
  ERR="$(cat "$WORK/stderr.log")"
}

# ---- within: the time limit itself
run "" 30 within 30 -- bash -c 'echo started; exit 7'
check '[[ $RC == 7 && "$OUT" == "started" ]]' "within: a command that finishes in time gives its own status and output" "rc=$RC out=$OUT"
run "" 30 within 30 -- true
check '[[ $RC == 0 ]]' "within: success is success" "rc=$RC"

: > "$WORK/pids"
run "" 30 within 2 -- bash -c 'echo $$ > "$WORK/pids"; sleep 300'
pid="$(head -n 1 "$WORK/pids")"
check '[[ $RC == 124 && $ELAPSED -le 20 ]]' "within: a command that does not finish is stopped when the time is up" "rc=$RC seconds=$ELAPSED"
check '! kill -0 "$pid" 2>/dev/null' "within: and that command is gone" "pid=$pid is still running"

: > "$WORK/pids"
run "" 30 within 2 -- bash -c 'sleep 300 & echo $! > "$WORK/pids"; wait'
child="$(head -n 1 "$WORK/pids")"
check '[[ $RC == 124 ]] && ! kill -0 "$child" 2>/dev/null' "within: what the command started goes with it" "rc=$RC child=$child"

: > "$WORK/pids"
run "" 30 within 2 -- bash -c 'trap "" TERM; echo $$ > "$WORK/pids"; sleep 300 & wait'
pid="$(head -n 1 "$WORK/pids")"
check '[[ $RC == 124 && $ELAPSED -ge 5 && $ELAPSED -le 20 ]] && ! kill -0 "$pid" 2>/dev/null' "within: a command that ignores TERM is killed a few seconds later" "rc=$RC seconds=$ELAPSED pid=$pid"

: > "$WORK/pids"
run_without_terminal "" 2 within 2 -- bash -c 'echo $$ > "$WORK/pids"; sleep 8'
pid="$(head -n 1 "$WORK/pids")"
check '[[ $RC == 124 && $ELAPSED -le 20 ]] && ! kill -0 "$pid" 2>/dev/null' "within: holds in a session with no controlling terminal, which is what a CI step runs in" "rc=$RC seconds=$ELAPSED pid=$pid"

run "" 30 within
check '[[ $RC == 2 ]]' "within: no command is a usage error" "rc=$RC"
run "" 30 within soon -- true
check '[[ $RC == 2 ]]' "within: a time that is not a number of seconds is a usage error" "rc=$RC"
run "" 30 within 5 true
check '[[ $RC == 2 ]]' "within: the command follows --" "rc=$RC"

# On a starved runner one `sleep 1` took five seconds; the limit must not
# grow with them (2026-12-20: a 300-second shutdown ran for 27 minutes).
mkdir -p "$WORK/slow-bin"
printf '#!/bin/bash\nexec /bin/sleep 3\n' > "$WORK/slow-bin/sleep"
chmod +x "$WORK/slow-bin/sleep"
saved_path="$PATH"
PATH="$WORK/slow-bin:$PATH"
run "" 30 within 5 -- /bin/sleep 30
PATH="$saved_path"
check '[[ $RC == 124 && $ELAPSED -le 12 ]]' "within: the limit is wall-clock time, not turns of a loop that runs slow" "rc=$RC seconds=$ELAPSED"

# ---- udid
run "" 30 udid
check '[[ $RC == 0 && "$OUT" == "$UDID" ]]' "udid: finds the CI simulator by name" "rc=$RC out=$OUT"
run hang-list 2 udid
check '[[ $RC == 124 && $ELAPSED -le 20 ]]' "udid: a listing that never comes back is stopped at the limit" "rc=$RC seconds=$ELAPSED"
check '[[ "$ERR" == *"simctl list devices available did not finish (status 124)"* ]]' "and says which call did not finish" "err=$ERR"

# ---- boot
: > "$FAKE_LOG"
run "" 30 boot "$UDID"
check '[[ $RC == 0 && "$(cat "$FAKE_LOG")" == "$(printf "%s\n" "xrun simctl boot $UDID" "xrun simctl bootstatus $UDID -b")" ]]' "boot: boots the device and waits for it, in that order" "rc=$RC calls=$(cat "$FAKE_LOG")"
run already-booted 30 boot "$UDID"
check '[[ $RC == 0 ]]' "boot: a device that is already up is not an error" "rc=$RC err=$ERR"
run hang-bootstatus 2 boot "$UDID"
check '[[ $RC == 124 && $ELAPSED -le 20 ]]' "boot: a device that never finishes booting gives up at the limit" "rc=$RC seconds=$ELAPSED"
check '[[ "$ERR" == *"simctl bootstatus $UDID did not finish within 2s"* ]]' "and says which call did not finish" "err=$ERR"
run fail-bootstatus 30 boot "$UDID"
check '[[ $RC == 3 && "$ERR" == *"simctl bootstatus $UDID failed (status 3)"* ]]' "boot: a boot that fails keeps simctl's status" "rc=$RC err=$ERR"
: > "$FAKE_LOG"
run "" 30 boot
check '[[ $RC == 0 && "$(cat "$FAKE_LOG")" == "$(printf "%s\n" "xrun simctl list devices available" "xrun simctl boot $UDID" "xrun simctl bootstatus $UDID -b")" ]]' "boot: without a device it boots the CI simulator" "rc=$RC calls=$(cat "$FAKE_LOG")"
: > "$FAKE_LOG"
run "" 30 boot "id=$UDID"
check '[[ $RC == 0 && "$(cat "$FAKE_LOG")" == "$(printf "%s\n" "xrun simctl boot $UDID" "xrun simctl bootstatus $UDID -b")" ]]' "boot: xcodebuild's id= prefix is accepted and not passed to simctl" "rc=$RC calls=$(cat "$FAKE_LOG")"

# ---- prepare
: > "$FAKE_LOG"
run "" 30 prepare "$UDID"
check '[[ $RC == 0 && "$(cat "$FAKE_LOG")" == "$(printf "%s\n" "xrun simctl boot $UDID" "xrun simctl bootstatus $UDID -b" "xrun simctl spawn $UDID log config --mode level:off --subsystem com.apple.dt.xctest" "xrun simctl location $UDID set 31.2304,121.4737")" ]]' "prepare: boots, silences the UI test logging and pins the location, in that order" "rc=$RC calls=$(cat "$FAKE_LOG")"
: > "$FAKE_LOG"
run fail-location 30 prepare "$UDID"
check '[[ $RC == 1 && "$(wc -l < "$FAKE_LOG" | tr -d " ")" == 4 ]]' "prepare: a location that cannot be set fails after the other three calls" "rc=$RC calls=$(cat "$FAKE_LOG")"
check '[[ "$ERR" == *"simctl location $UDID failed (status 1)"* ]]' "and says which call failed" "err=$ERR"
run hang-bootstatus 2 prepare "$UDID"
check '[[ $RC == 124 && $ELAPSED -le 20 ]]' "prepare: a device that never finishes booting gives up at the limit" "rc=$RC seconds=$ELAPSED"

# ---- restore-logging
: > "$FAKE_LOG"
run "" 30 restore-logging "$UDID"
check '[[ $RC == 0 && "$(cat "$FAKE_LOG")" == "xrun simctl spawn $UDID log config --reset --subsystem com.apple.dt.xctest" ]]' "restore-logging: puts the setting back on that one device" "rc=$RC calls=$(cat "$FAKE_LOG")"

# ---- shutdown
: > "$FAKE_LOG"
run "" 30 shutdown "$UDID"
check '[[ $RC == 0 && "$(cat "$FAKE_LOG")" == "xrun simctl shutdown $UDID" ]]' "shutdown: shuts that one device down" "rc=$RC calls=$(cat "$FAKE_LOG")"
: > "$FAKE_LOG"
run "" 30 shutdown
check '[[ $RC == 0 && "$(cat "$FAKE_LOG")" == "$(printf "%s\n" "xrun simctl list devices available" "xrun simctl shutdown $UDID")" ]]' "shutdown: without a device it shuts the CI simulator down" "rc=$RC calls=$(cat "$FAKE_LOG")"
: > "$FAKE_LOG"
run "" 30 shutdown "id=$UDID"
check '[[ $RC == 0 && "$(cat "$FAKE_LOG")" == "xrun simctl shutdown $UDID" ]]' "shutdown: xcodebuild's id= prefix is accepted too" "rc=$RC calls=$(cat "$FAKE_LOG")"
run hang-shutdown 2 shutdown "$UDID"
check '[[ $RC == 0 && $ELAPSED -le 20 ]]' "shutdown: a device that does not answer is left alone, not an error" "rc=$RC seconds=$ELAPSED"
check '[[ "$ERR" == *"simctl shutdown $UDID did not finish within 2s"* ]]' "and the job log says so" "err=$ERR"

# ---- usage
run "" 30 frobnicate
check '[[ $RC == 2 ]]' "an unknown command is a usage error" "rc=$RC"
run "" 30
check '[[ $RC == 2 ]]' "no command is a usage error" "rc=$RC"

echo
if [[ $FAILED -eq 0 ]]; then
  echo "PASS: all 33 ci-simulator cases hold."
else
  echo "FAIL: $FAILED of the 33 ci-simulator cases failed."
fi
exit $(( FAILED != 0 ))
