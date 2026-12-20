#!/usr/bin/env bash
# Refuse a release step until the CI it needs has passed on a commit.
#
# Usage:
#   GITHUB_TOKEN=… bash tools/require-ci-green.sh <sha> [wait-minutes] [scope]
#
# How much CI a release needs follows its size (tools/release-scope.py; the
# user's rule of 2026-12-20): a patch release — the third part of the version
# moves, or it is a new build of the same version — is tested for what it
# changed, and every changelog entry already has to carry its own
# Scope / Verified / Evidence record (the release notes gate, which is part of
# Repository Conventions). So a patch release asks for the CI jobs that do
# not run the simulator suites. A release that moves the major or minor part
# gets the full regression: every job of the `CI` workflow.
#
# <scope> is `auto` (the default: read from CHANGELOG.md in the checkout),
# `patch` or `full`.
#
# Each job that is needed must have a completed, successful check run on
# <sha>, so a release can never be published ahead of the tests that cover
# it. A job that failed or was cancelled fails the gate at once. A job that
# is still running, or has no check run yet (a tag pushed moments after its
# commit), is waited for up to <wait-minutes> (default 0: no waiting) and
# only then counts as not passed. Reruns replace the earlier attempt: only
# the newest check run per job name is looked at.
set -euo pipefail

SHA="${1:?usage: require-ci-green.sh <sha> [wait-minutes] [scope]}"
WAIT_MINUTES="${2:-0}"
SCOPE="${3:-auto}"
REPO="${GITHUB_REPOSITORY:-dyyz1993/Drel}"
API="${GITHUB_API_URL:-https://api.github.com}"

REQUIRED=(
  "SwiftLint"
  "Build"
  "🎨 Design System Lint"
  "📋 Repository Conventions"
  "🔒 Release Purity"
)

if [[ -z "${GITHUB_TOKEN:-}" ]]; then
  echo "::error::GITHUB_TOKEN is not set; cannot read the CI results for $SHA." >&2
  exit 1
fi

case "$SCOPE" in
  patch | full) echo "release scope: $SCOPE (given)" ;;
  auto)
    SCOPE="$(python3 "$(dirname "$0")/release-scope.py" --changelog "${RELEASE_CHANGELOG:-CHANGELOG.md}")" \
      || { echo "::error::could not tell the release scope from the changelog." >&2; exit 1; }
    ;;
  *) echo "::error::unknown scope '$SCOPE' (auto, patch or full)." >&2; exit 1 ;;
esac
if [[ "$SCOPE" == "full" ]]; then
  REQUIRED+=("Drel Smoke Tests" "Drel UI Fidelity Tests")
fi
echo "release scope: $SCOPE — ${#REQUIRED[@]} CI jobs must pass"

RUNS="$(mktemp)"
trap 'rm -f "$RUNS"' EXIT
DEADLINE=$(( $(date +%s) + WAIT_MINUTES * 60 ))

read_verdict() {
  # A commit carries well under 100 check runs (a handful of workflows), so one
  # page is enough; `filter=latest` keeps only the newest attempt of a rerun.
  curl -sS --fail -H "Authorization: Bearer $GITHUB_TOKEN" -H "Accept: application/vnd.github+json" \
    "$API/repos/$REPO/commits/$SHA/check-runs?per_page=100&filter=latest" > "$RUNS" \
    || { echo "::error::could not read the CI check runs of $SHA from $REPO." >&2; exit 1; }
  # Exit codes: 0 green, 1 a job failed, 2 jobs still pending.
  python3 - "$RUNS" "${REQUIRED[@]}" <<'PY'
import json, sys

path, required = sys.argv[1], sys.argv[2:]
with open(path, encoding="utf-8") as handle:
    runs = json.load(handle).get("check_runs", [])

newest = {}
for run in runs:
    if run.get("name") not in required:
        continue
    started = run.get("started_at") or run.get("completed_at") or ""
    current = newest.get(run["name"])
    if current is None or started >= current[0]:
        newest[run["name"]] = (started, run)

names = set(newest)
missing = sorted(set(required) - names)
pending = sorted(n for n in names if newest[n][1].get("status") != "completed")
blocked = sorted(
    n for n in names
    if newest[n][1].get("status") == "completed" and newest[n][1].get("conclusion") != "success"
)

for name in sorted(names):
    run = newest[name][1]
    if run.get("status") != "completed":
        print("pending  %s  (%s)" % (name, run.get("status")))
    elif run.get("conclusion") != "success":
        print("BLOCKED  %s  (%s/%s)  %s" % (name, run.get("status"), run.get("conclusion"), run.get("html_url", "")))
    else:
        print("passed   %s" % name)
for name in missing:
    print("MISSING  %s  no CI check run on this commit" % name)

if blocked:
    print("::error::CI failed on this commit (%d of %d jobs not passed); refusing to publish."
          % (len(blocked), len(required)))
    sys.exit(1)
if missing or pending:
    print("CI not finished on this commit: %d missing, %d still running" % (len(missing), len(pending)))
    sys.exit(2)
print("CI is green: %d/%d jobs passed" % (len(required), len(required)))
PY
}

while :; do
  set +e
  read_verdict
  verdict=$?
  set -e
  if [[ "$verdict" != "2" ]] || (( $(date +%s) >= DEADLINE )); then
    exit "$verdict"
  fi
  echo "waiting for CI on $SHA (next look in 60s)"
  sleep 60
done
