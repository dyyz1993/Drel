#!/bin/bash
# The one simulator the Drel CI jobs may touch.
#
# A CI job that shuts every simulator on the runner down at once also shuts
# down the ones other CI jobs and people are testing on: a UI test in flight
# on another simulator dies with `Connection interrupted`. The jobs go through
# this script instead, which only ever names one device.
#
# Usage:
#   tools/ci-simulator.sh udid              print the CI simulator's UDID
#   tools/ci-simulator.sh shutdown [udid]   shut that device down (default:
#                                           the CI simulator); a device that
#                                           is missing or already shut down
#                                           is not an error
#
# The CI simulator is found by name (`DREL_CI_SIMULATOR_NAME`, default
# "Drel iPhone CI") in `xcrun simctl list devices available`. Nothing here
# addresses more than the one device it is given.
set -euo pipefail

NAME="${DREL_CI_SIMULATOR_NAME:-Drel iPhone CI}"

ci_udid() {
  local listing
  listing="$(xcrun simctl list devices available)"
  awk -v name="$NAME" '
    $0 ~ "^    " name " \\(" && match($0, /\([0-9A-Fa-f-]+\)/) {
      print substr($0, RSTART + 1, RLENGTH - 2)
      exit
    }' <<< "$listing"
}

case "${1:-}" in
  udid)
    id="$(ci_udid)"
    if [ -z "$id" ]; then
      echo "no simulator named \"$NAME\"" >&2
      exit 1
    fi
    echo "$id"
    ;;
  shutdown)
    id="${2:-$(ci_udid)}"
    if [ -z "$id" ]; then
      exit 0
    fi
    xcrun simctl shutdown "$id" >/dev/null 2>&1 || true
    ;;
  *)
    echo "usage: $0 udid | shutdown [udid]" >&2
    exit 2
    ;;
esac
