#!/usr/bin/env bash
# Run the exact PR snapshots listed in docs/verification/architecture-refactor-mac.md.
set -euo pipefail

usage() {
    echo 'Usage: bash tools/verify-refactor-mac.sh [prepare|all|86|187|87|88|89|90|189]'
    echo 'prepare checks out #86 and #187 without building. all runs both verification suites.'
    echo 'A PR number runs only that snapshot. DREL_CLONES may point to a parent of local clones.'
}

mode=${1:-all}
if (( $# > 1 )); then usage >&2; exit 2; fi
sdk=a0e3201a6999311d7bc9b5db0d9e24c900e0fe89
app=449e2c69b89136198f93db36e67f4f2508921e99
case "$mode" in
    -h|--help) usage; exit 0 ;;
    prepare|all|86|187) ;;
    87) sdk=2822077a1cdaf2b9b4e95536a27ec8f635ab948f ;;
    88) sdk=2ebdc3c24b36edb3cbfc261e31fda5e2ac964aba ;;
    89) sdk=81d85ff894cdceac30eda53a50a11f67cb4e2472 ;;
    90) sdk=85cf81b9f07c4846d015a7a0ca87b6e1405c04da ;;
    189) app=ce2cce141b466d2b475f13092b5ca464a9d49018 ;;
    *) usage >&2; exit 2 ;;
esac

# Only use the local mode of the CI drivers. Do not start hosted-only services.
unset EXPECTED_SHA GITHUB_STEP_SUMMARY RUNNER_ENVIRONMENT
if [[ "$mode" != prepare ]]; then
    [[ $(uname -s) == Darwin ]] || { echo 'Use macOS for builds, or prepare for checkout only.' >&2; exit 2; }
    for tool in xcodebuild xcrun git python3 pod xcodegen; do
        command -v "$tool" >/dev/null || { echo "Missing: $tool" >&2; exit 2; }
    done
    xcodebuild -version
    xcrun --sdk iphonesimulator --show-sdk-version
    xcrun simctl list runtimes
    pod --version
    xcodegen version
fi

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
root=$(mktemp -d "$HOME/Drel-check.XXXXXX")
echo "Results: $root"

checkout_revision() {
    local repo=$1 sha=$2 dest=$3 src
    src="https://github.com/dyyz1993/$repo.git"
    if [[ -n ${DREL_CLONES:-} && -d "$DREL_CLONES/$repo" ]] &&
       git -C "$DREL_CLONES/$repo" cat-file -e "$sha^{commit}" 2>/dev/null; then
        src=$(cd "$DREL_CLONES/$repo" && pwd)
    elif [[ "$repo" == Drel ]] && git -C "$repo_root" cat-file -e "$sha^{commit}" 2>/dev/null; then
        src=$repo_root
    elif [[ "$repo" == WebBridgeKit-Framework && -d "$root/SDK/.git" ]]; then
        src=$root/SDK
    fi
    git init -q "$dest"
    git -C "$dest" fetch -q --no-tags --depth 1 "$src" "$sha"
    git -C "$dest" checkout -q --detach FETCH_HEAD
    [[ $(git -C "$dest" rev-parse HEAD) == "$sha" ]] || { echo "Unexpected revision for $repo" >&2; exit 1; }
    printf '%s  %s\n' "${dest##*/}" "$sha" | tee -a "$root/revisions.txt"
}

# Stage all inputs before starting a potentially long build. Drel requires a
# clean sibling SDK, separate from the working copy used to build the SDK.
case "$mode" in
    prepare|all|86|87|88|89|90) checkout_revision WebBridgeKit-Framework "$sdk" "$root/SDK" ;;
esac
case "$mode" in
    prepare|all|187|189)
        checkout_revision Drel "$app" "$root/Drel"
        if [[ $(cat "$root/Drel/framework-revision.txt") != "$sdk" ]]; then
            echo 'Unexpected SDK pin in framework-revision.txt' >&2
            exit 1
        fi
        checkout_revision WebBridgeKit-Framework "$sdk" "$root/WebBridgeKit-Framework"
        ;;
esac
if [[ "$mode" == prepare ]]; then echo 'Revisions verified. No build requested.'; exit 0; fi

verify_checkout() {
    local dir=$1 sha=$2
    echo "Report: $dir/build/verification/results.md"
    (cd "$dir" && EXPECTED_SHA="$sha" bash tools/ci/verify-macos.sh) 2>&1 | tee "$dir.verify.log"
}

status=0
if [[ -d "$root/SDK" ]]; then
    verify_checkout "$root/SDK" "$sdk" || status=1
fi
if [[ -d "$root/Drel" ]]; then
    verify_checkout "$root/Drel" "$app" || status=1
fi
echo "Results: $root (exit $status)"
exit "$status"
