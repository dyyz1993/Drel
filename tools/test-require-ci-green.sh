#!/bin/bash
# Prove require-ci-green.sh without GitHub: a stand-in answers the check-run
# request with a prepared list, and a changelog says which release is at stake.
#
# Usage:
#   bash tools/test-require-ci-green.sh
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
GATE="$HERE/require-ci-green.sh"
WORK="$(mktemp -d)"
SERVER_PID=""

cleanup() {
  if [[ -n "$SERVER_PID" ]]; then
    kill "$SERVER_PID" 2>/dev/null
    wait "$SERVER_PID" 2>/dev/null
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT

cat > "$WORK/server.py" <<'PY'
import http.server
import os


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = open(os.environ["CHECK_RUNS"], "rb").read()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
print(server.server_address[1], flush=True)
server.serve_forever()
PY
CHECK_RUNS="$WORK/check-runs.json" python3 "$WORK/server.py" > "$WORK/port" 2>/dev/null &
SERVER_PID=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do
  [[ -s "$WORK/port" ]] && break
  sleep 1
done
PORT="$(cat "$WORK/port")"
[[ -n "$PORT" ]] || { echo "FAIL: the stand-in server did not start"; exit 1; }

check_runs() {  # "Job=conclusion" ...: what GitHub would answer; a job left out has no check run
  python3 - "$WORK/check-runs.json" "$@" <<'PY'
import json
import sys

runs = [
    {
        "name": name,
        "status": "completed",
        "conclusion": conclusion,
        "started_at": "2026-12-20T00:00:00Z",
        "html_url": "https://example.invalid/" + name,
    }
    for name, conclusion in (argument.rsplit("=", 1) for argument in sys.argv[2:])
]
open(sys.argv[1], "w", encoding="utf-8").write(json.dumps({"check_runs": runs}))
PY
}

changelog() {  # versions newest first
  printf '# Changelog\n\n' > "$WORK/CHANGELOG.md"
  for version in "$@"; do
    printf '## [%s] — 2026-12-20\n\n- An entry. — Scope: `App` — Verified: simulator — Evidence: [record](docs/release/x.md)\n\n' "$version" >> "$WORK/CHANGELOG.md"
  done
}

gate() {  # $1 = scope; sets RC and OUT
  (cd "$WORK" && GITHUB_TOKEN=test GITHUB_REPOSITORY=example/drel GITHUB_API_URL="http://127.0.0.1:$PORT" bash "$GATE" abc123 0 "$1") > "$WORK/gate.out" 2>&1
  RC=$?
  OUT="$(cat "$WORK/gate.out")"
}

FAILED=0
check() {  # $1 = condition, $2 = name, $3 = detail
  if eval "$1"; then
    echo "  [ok] $2"
  else
    echo "  [FAIL] $2 ($3)"
    FAILED=$((FAILED + 1))
  fi
}

LINTS=("SwiftLint=success" "🎨 Design System Lint=success" "📋 Repository Conventions=success" "🔒 Release Purity=success")

changelog 1.5.9 1.5.8
check_runs "${LINTS[@]}" "Build=success" "Drel Smoke Tests=cancelled" "Drel UI Fidelity Tests=success"
gate auto
check '[[ $RC == 0 && "$OUT" == *"changes only the patch part"* && "$OUT" == *"5 CI jobs must pass"* ]]' \
  "a patch release needs the jobs that do not run the simulator suites; a cancelled smoke leg does not block it" "rc=$RC out=$OUT"

changelog 1.6.0 1.5.9
gate auto
check '[[ $RC == 1 && "$OUT" == *"changes the major or minor part"* && "$OUT" == *"BLOCKED  Drel Smoke Tests"* ]]' \
  "a release that moves the minor part needs every job; the same cancelled smoke leg blocks it" "rc=$RC out=$OUT"

changelog 2.0.0 1.9.9
gate auto
check '[[ $RC == 1 && "$OUT" == *"7 CI jobs must pass"* ]]' "a release that moves the major part needs every job" "rc=$RC out=$OUT"

changelog 1.5.9
gate auto
check '[[ $RC == 1 && "$OUT" == *"no earlier release"* ]]' "a first release with nothing to compare gets the full set" "rc=$RC out=$OUT"

changelog 1.5.9 1.5.8
check_runs "${LINTS[@]}" "Drel Smoke Tests=cancelled" "Drel UI Fidelity Tests=success"
gate auto
check '[[ $RC == 2 && "$OUT" == *"MISSING  Build"* ]]' "a job the release needs that never ran is not passed" "rc=$RC out=$OUT"

check_runs "${LINTS[@]}" "Build=success" "Drel Smoke Tests=success" "Drel UI Fidelity Tests=success"
gate full
check '[[ $RC == 0 && "$OUT" == *"release scope: full (given)"* && "$OUT" == *"7 CI jobs must pass"* ]]' "the scope can be given, and all seven green pass it" "rc=$RC out=$OUT"

gate banana
check '[[ $RC == 1 && "$OUT" == *"unknown scope"* ]]' "an unknown scope is refused" "rc=$RC out=$OUT"

echo
if [[ $FAILED -eq 0 ]]; then
  echo "PASS: all 7 require-ci-green cases hold."
else
  echo "FAIL: $FAILED of the 7 require-ci-green cases failed."
fi
exit $(( FAILED != 0 ))
