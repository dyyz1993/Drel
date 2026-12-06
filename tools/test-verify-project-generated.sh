#!/usr/bin/env bash
# Proves that tools/verify-project-generated.sh goes red for every failure it
# claims to catch. Each case builds a throw-away mini repository under
# mktemp -d and runs the guard against it through DREL_REPO_ROOT. The real
# repository is only read (the script under test).
#
# Usage:  bash tools/test-verify-project-generated.sh
# Env:    BASH_BIN  bash used to run the guard (default: bash in PATH);
#                  BASH_BIN=/bin/bash proves the bash 3.2 baseline on macOS
# Exit:   0 = every case matched its expected exit code, 1 otherwise
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VERIFY="$HERE/verify-project-generated.sh"
BASH_BIN="${BASH_BIN:-bash}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/drel-verify-project-test.XXXXXX")"
FX="$WORK/fixture"
OUT="$WORK/out"
KEEP=0

cleanup() {
  if [[ "$KEEP" == "1" ]]; then
    echo "logs kept in: $OUT"
    return
  fi
  case "$WORK" in
    */drel-verify-project-test.*) rm -rf "$WORK" ;;
  esac
}
trap cleanup EXIT
mkdir -p "$OUT"

## ---------------------------------------------------------------------------
## fixture: a miniature Drel repository
##
##   App/Sources/A.swift, Sub/B.swift, Sub/Skip.swift (excluded), Name+Ext.swift, Info.plist (excluded)
##   App/Resources/logo.png, Tests/T.swift, Other/New.swift
##
## Knobs (environment) for the red cases:
##   SPEC_MODE       normal | root_only_skip | exclude_b | inline_sources | missing_path
##                   optional_missing_path | dir_then_file (a single-file entry after a directory entry)
##   PBX_FORMAT      multiline (Xcode/CocoaPods) | oneline (XcodeGen) | mixed (XcodeGen 2.49)
##   CP_PHASE        0 removes the "[CP] Check Pods Manifest.lock" phase
##   SINGLE_FILE     1 adds App/Single.swift (file entry) to the generated project
##   APP_IN_PHASE    build files kept in the Drel Sources phase (default "A B PLUS"; SINGLE = App/Single.swift)
##   TESTS_IN_PHASE  0 empties the DrelTests Sources phase
## ---------------------------------------------------------------------------
PBX_FORMAT="multiline"
CP_PHASE=1
APP_IN_PHASE="A B PLUS"
TESTS_IN_PHASE=1
SINGLE_FILE=0

write_spec() {
  local first_entry='      - path: App/Sources'
  local excludes=$'        excludes:\n          - "Info.plist"\n          - "**/Skip.swift"'
  local after_excludes=""
  case "${SPEC_MODE:-normal}" in
    normal) ;;
    root_only_skip) excludes=$'        excludes:\n          - "Info.plist"\n          - "Skip.swift"' ;;
    exclude_b) excludes=$'        excludes:\n          - "Info.plist"\n          - "**/Skip.swift"\n          - "**/B.swift"' ;;
    dir_then_file) after_excludes=$'\n      - App/Single.swift' ;;
    missing_path) first_entry='      - path: App/Missing' ;;
    optional_missing_path) first_entry=$'      - path: App/Missing\n        optional: true\n      - path: App/Sources' ;;
    *) echo "unknown SPEC_MODE $SPEC_MODE" >&2; return 1 ;;
  esac
  cat >"$FX/project.yml" <<YAML
name: Drel
options:
  createIntermediateGroups: true
targets:
  Drel:
    type: application
    platform: iOS
    deploymentTarget: "15.0"
    sources:
$first_entry
$excludes
$after_excludes
      - App/Resources
    settings:
      base:
        PRODUCT_NAME: Drel
        SWIFT_VERSION: "5.0"
      configs:
        Release:
          CODE_SIGN_STYLE: Manual
    postBuildScripts:
      - name: Strip fixtures
        script: |
          if [ "\${CONFIGURATION}" = "Release" ]; then
            find . -name "*.html" -delete
          fi
  DrelTests:
    type: bundle.unit-test
    platform: iOS
    sources:
      - Tests
      - Other
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.example.tests
schemes:
  Drel:
    build:
      targets:
        Drel: all
YAML
}

write_spec_inline_sources() {
  cat >"$FX/project.yml" <<'YAML'
name: Drel
targets:
  Drel:
    type: application
    platform: iOS
    sources: [App/Sources]
YAML
}

write_locks() {
  printf 'PODS:\n  - FakePod (1.0.0)\n\nCOCOAPODS: 1.16.2\n' >"$FX/Podfile.lock"
  mkdir -p "$FX/Pods"
  cp "$FX/Podfile.lock" "$FX/Pods/Manifest.lock"
}

write_sources() {
  mkdir -p "$FX/App/Sources/Sub" "$FX/App/Resources" "$FX/Tests" "$FX/Other"
  echo 'let a = 1' >"$FX/App/Sources/A.swift"
  echo 'let b = 2' >"$FX/App/Sources/Sub/B.swift"
  echo 'let skip = 3' >"$FX/App/Sources/Sub/Skip.swift" # excluded by project.yml
  echo 'let plus = 4' >"$FX/App/Sources/Name+Ext.swift"   # quoted path in pbxproj
  echo 'let t = 5' >"$FX/Tests/T.swift"
  echo 'let other = 6' >"$FX/Other/New.swift"             # same basename as the collision trap
  printf '<?xml version="1.0"?>\n' >"$FX/App/Sources/Info.plist"
  printf 'png' >"$FX/App/Resources/logo.png"
  if [[ "${SPEC_MODE:-normal}" == "dir_then_file" ]]; then
    echo 'let single = 8' >"$FX/App/Single.swift"
  fi
}

## emit <id> <isa> <comment> [key = value ...]
emit() {
  local id="$1" isa="$2" comment="$3"
  shift 3
  local one_line=0
  case "$PBX_FORMAT" in
    oneline) one_line=1 ;;
    mixed) [[ "$isa" != "PBXNativeTarget" ]] && one_line=1 ;;
  esac
  if [[ "$one_line" == "1" ]]; then
    local body="isa = $isa;" kv
    for kv in "$@"; do body="$body $kv;"; done
    printf '\t\t%s /* %s */ = {%s };\n' "$id" "$comment" "$body"
  else
    printf '\t\t%s /* %s */ = {\n' "$id" "$comment"
    printf '\t\t\tisa = %s;\n' "$isa"
    local kv
    for kv in "$@"; do printf '\t\t\t%s;\n' "$kv"; done
    printf '\t\t};\n'
  fi
}

## section <name>: prints the Xcode-style "/* Begin|End <name> section */" markers
section() {
  if [[ -n "${PREV_SECTION:-}" ]]; then
    printf '/* End %s section */\n\n' "$PREV_SECTION"
  fi
  printf '/* Begin %s section */\n' "$1"
  PREV_SECTION="$1"
}

write_pbxproj() {
  local P=A00000000000000000000001 MAING=A00000000000000000000002
  local G_APP=A00000000000000000000010 G_APP_SRC=A00000000000000000000011
  local G_TESTS=A00000000000000000000012 G_PRODUCTS=A00000000000000000000013
  local G_OTHER=A00000000000000000000014 G_SUB=A00000000000000000000015
  local F_A=A00000000000000000000020 F_B=A00000000000000000000021
  local F_PLUS=A00000000000000000000022 F_T=A00000000000000000000023
  local F_OTHER=A00000000000000000000024 F_PLIST=A00000000000000000000025
  local F_APP=A00000000000000000000026
  local B_A=A00000000000000000000030 B_B=A00000000000000000000031
  local B_PLUS=A00000000000000000000032 B_T=A00000000000000000000033
  local B_OTHER=A00000000000000000000034 B_PLIST=A00000000000000000000035
  local PH_SRC=A00000000000000000000040 PH_SRC_T=A00000000000000000000041
  local PH_CP=A00000000000000000000042 PH_RES=A00000000000000000000043
  local T_APP=A00000000000000000000050 T_TESTS=A00000000000000000000051
  local F_SINGLE=A00000000000000000000027 B_SINGLE=A00000000000000000000036

  local app_files="" name id
  for name in $APP_IN_PHASE; do
    case "$name" in
      A) id="$B_A" ;;
      B) id="$B_B" ;;
      PLUS) id="$B_PLUS" ;;
      SINGLE) id="$B_SINGLE" ;;
      *) echo "unknown APP_IN_PHASE entry $name" >&2; return 1 ;;
    esac
    app_files="$app_files
				$id,"
  done
  local tests_files=""
  if [[ "$TESTS_IN_PHASE" == "1" ]]; then
    tests_files="
				$B_T,
				$B_OTHER,"
  fi
  local app_phases="
				$PH_SRC,
				$PH_RES,"
  if [[ "$CP_PHASE" == "1" ]]; then
    app_phases="
				$PH_CP,$app_phases"
  fi
  local app_children="
				$G_APP_SRC /* Sources */,"
  if [[ "$SINGLE_FILE" == "1" ]]; then
    app_children="$app_children
				$F_SINGLE /* Single.swift */,"
  fi

  # Written line by line: bash 3.2 cannot parse a multi-line $(...) that
  # contains parentheses inside quotes, so no command substitution is nested
  # in a heredoc here.
  mkdir -p "$FX/Drel.xcodeproj"
  PREV_SECTION=""
  {
    printf '// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 56;\n\tobjects = {\n\n'
    section "PBXBuildFile"
    emit "$B_A" PBXBuildFile "A.swift in Sources" "fileRef = $F_A /* A.swift */"
    emit "$B_B" PBXBuildFile "B.swift in Sources" "fileRef = $F_B /* B.swift */"
    emit "$B_PLUS" PBXBuildFile "Name+Ext.swift in Sources" "fileRef = $F_PLUS /* Name+Ext.swift */"
    emit "$B_T" PBXBuildFile "T.swift in Sources" "fileRef = $F_T /* T.swift */"
    emit "$B_OTHER" PBXBuildFile "New.swift in Sources" "fileRef = $F_OTHER /* New.swift */"
    emit "$B_PLIST" PBXBuildFile "Info.plist in Resources" "fileRef = $F_PLIST /* Info.plist */"
    if [[ "$SINGLE_FILE" == "1" ]]; then
      emit "$B_SINGLE" PBXBuildFile "Single.swift in Sources" "fileRef = $F_SINGLE /* Single.swift */"
    fi

    section "PBXFileReference"
    emit "$F_A" PBXFileReference "A.swift" 'lastKnownFileType = sourcecode.swift' 'path = A.swift' 'sourceTree = "<group>"'
    emit "$F_B" PBXFileReference "B.swift" 'lastKnownFileType = sourcecode.swift' 'path = B.swift' 'sourceTree = "<group>"'
    emit "$F_PLUS" PBXFileReference "Name+Ext.swift" 'lastKnownFileType = sourcecode.swift' 'path = "Name+Ext.swift"' 'sourceTree = "<group>"'
    emit "$F_T" PBXFileReference "T.swift" 'lastKnownFileType = sourcecode.swift' 'path = T.swift' 'sourceTree = "<group>"'
    emit "$F_OTHER" PBXFileReference "New.swift" 'lastKnownFileType = sourcecode.swift' 'path = New.swift' 'sourceTree = "<group>"'
    emit "$F_PLIST" PBXFileReference "Info.plist" 'lastKnownFileType = text.plist.xml' 'path = Info.plist' 'sourceTree = "<group>"'
    emit "$F_APP" PBXFileReference "Drel.app" 'explicitFileType = wrapper.application' 'includeInIndex = 0' 'path = Drel.app' 'sourceTree = BUILT_PRODUCTS_DIR'
    if [[ "$SINGLE_FILE" == "1" ]]; then
      emit "$F_SINGLE" PBXFileReference "Single.swift" 'lastKnownFileType = sourcecode.swift' 'path = Single.swift' 'sourceTree = "<group>"'
    fi

    section "PBXGroup"
    emit "$MAING" PBXGroup '' "children = (
				$G_APP /* App */,
				$G_TESTS /* Tests */,
				$G_OTHER /* Other */,
				$G_PRODUCTS /* Products */,
			)" 'sourceTree = "<group>"'
    emit "$G_APP" PBXGroup "App" "children = ($app_children
			)" 'path = App' 'sourceTree = "<group>"'
    emit "$G_APP_SRC" PBXGroup "Sources" "children = (
				$F_A /* A.swift */,
				$G_SUB /* Sub */,
				$F_PLUS /* Name+Ext.swift */,
				$F_PLIST /* Info.plist */,
			)" 'path = Sources' 'sourceTree = "<group>"'
    emit "$G_SUB" PBXGroup "Sub" "children = (
				$F_B /* B.swift */,
			)" 'path = Sub' 'sourceTree = "<group>"'
    emit "$G_TESTS" PBXGroup "Tests" "children = (
				$F_T /* T.swift */,
			)" 'path = Tests' 'sourceTree = "<group>"'
    emit "$G_OTHER" PBXGroup "Other" "children = (
				$F_OTHER /* New.swift */,
			)" 'path = Other' 'sourceTree = "<group>"'
    emit "$G_PRODUCTS" PBXGroup "Products" "children = (
				$F_APP /* Drel.app */,
			)" 'name = Products' 'sourceTree = "<group>"'

    section "PBXNativeTarget"
    emit "$T_APP" PBXNativeTarget "Drel" 'buildConfigurationList = A00000000000000000000060 /* Build configuration list for PBXNativeTarget "Drel" */' "buildPhases = ($app_phases
			)" 'buildRules = (
			)' 'dependencies = (
			)' 'name = Drel' 'productName = Drel' "productReference = $F_APP /* Drel.app */" 'productType = "com.apple.product-type.application"'
    emit "$T_TESTS" PBXNativeTarget "DrelTests" 'buildConfigurationList = A00000000000000000000061 /* Build configuration list for PBXNativeTarget "DrelTests" */' "buildPhases = (
				$PH_SRC_T /* Sources */,
			)" 'buildRules = (
			)' 'dependencies = (
			)' 'name = DrelTests' 'productName = DrelTests' 'productType = "com.apple.product-type.bundle.unit-test"'

    section "PBXProject"
    emit "$P" PBXProject "Project object" "attributes = {
				LastUpgradeCheck = 1500;
				TargetAttributes = {
					$T_APP = {
						CreatedOnToolsVersion = 15.0;
					};
				};
			}" 'buildConfigurationList = A00000000000000000000062 /* Build configuration list for PBXProject "Drel" */' 'compatibilityVersion = "Xcode 14.0"' 'developmentRegion = en' 'hasScannedForEncodings = 0' 'knownRegions = (
				en,
				Base,
			)' "mainGroup = $MAING" "productRefGroup = $G_PRODUCTS /* Products */" 'projectDirPath = ""' 'projectRoot = ""' "targets = (
				$T_APP /* Drel */,
				$T_TESTS /* DrelTests */,
			)"

    section "PBXResourcesBuildPhase"
    emit "$PH_RES" PBXResourcesBuildPhase "Resources" 'buildActionMask = 2147483647' "files = (
				$B_PLIST /* Info.plist in Resources */,
			)" 'runOnlyForDeploymentPostprocessing = 0'

    section "PBXShellScriptBuildPhase"
    # shellcheck disable=SC2016  # ${PODS_PODFILE_DIR_PATH} is literal pbxproj content
    emit "$PH_CP" PBXShellScriptBuildPhase "[CP] Check Pods Manifest.lock" 'buildActionMask = 2147483647' 'files = (
			)' 'inputPaths = (
			)' 'name = "[CP] Check Pods Manifest.lock"' 'outputPaths = (
			)' 'runOnlyForDeploymentPostprocessing = 0' 'shellScript = "diff \"${PODS_PODFILE_DIR_PATH}/Podfile.lock\" \"${PODS_ROOT}/Manifest.lock\" > /dev/null\nif [ $? != 0 ] ; then\n    echo \"error: The sandbox is not in sync with the Podfile.lock. Run \\\"pod install\\\" or update your CocoaPods installation.\"\n    exit 1\nfi\n"' 'showEnvVarsInLog = 0'

    section "PBXSourcesBuildPhase"
    emit "$PH_SRC" PBXSourcesBuildPhase "Sources" 'buildActionMask = 2147483647' "files = ($app_files
			)" 'runOnlyForDeploymentPostprocessing = 0'
    emit "$PH_SRC_T" PBXSourcesBuildPhase "Sources" 'buildActionMask = 2147483647' "files = ($tests_files
			)" 'runOnlyForDeploymentPostprocessing = 0'
    printf '/* End %s section */\n' "$PREV_SECTION"
    printf '\t};\n\trootObject = %s /* Project object */;\n}\n' "$P"
  } >"$FX/Drel.xcodeproj/project.pbxproj"
}

## make_fixture [SPEC_MODE]
make_fixture() {
  rm -rf "$FX"
  mkdir -p "$FX"
  SPEC_MODE="${1:-normal}"
  if [[ "$SPEC_MODE" == "inline_sources" ]]; then write_spec_inline_sources; else write_spec; fi
  write_locks
  write_sources
  write_pbxproj
  SPEC_MODE=normal
  SINGLE_FILE=0
}

## ---------------------------------------------------------------------------
## case runner
## ---------------------------------------------------------------------------
CASE_NO=0
FAILED=0

## run_case <name> <expected exit> [expected substring ...]
run_case() {
  local name="$1" want="$2"
  shift 2
  CASE_NO=$((CASE_NO + 1))
  local log rc verdict
  log="$OUT/case-$(printf '%02d' "$CASE_NO").log"
  rc=0
  verdict=ok
  DREL_REPO_ROOT="$FX" "$BASH_BIN" "$VERIFY" >"$log" 2>&1 || rc=$?
  local last
  last="$(tail -n 1 "$log")"
  if [[ "$rc" -ne "$want" ]]; then
    verdict="WRONG EXIT CODE"
  elif [[ "$want" -eq 0 && "$last" != "PASS" ]]; then
    verdict="LAST LINE IS NOT PASS"
  elif [[ "$want" -ne 0 && ! "$last" =~ ^FAIL\ \([1-9][0-9]*\)$ ]]; then
    verdict="LAST LINE IS NOT FAIL (n)"
  fi
  local needle
  for needle in "$@"; do
    if ! grep -qF -- "$needle" "$log"; then verdict="OUTPUT LACKS: $needle"; fi
  done
  printf '[%02d] exit=%s expected=%s  %-58s last="%s"\n' "$CASE_NO" "$rc" "$want" "$name" "$last"
  if [[ "$verdict" != "ok" ]]; then
    FAILED=$((FAILED + 1))
    echo "     -> $verdict; first lines of output:"
    head -n 12 "$log" | sed 's/^/        /'
  fi
}

echo "guard under test: $VERIFY"
echo "bash: $("$BASH_BIN" --version | head -n 1)"
echo "awk: $(awk --version 2>/dev/null | head -n 1)"
echo

## --- green: every pbxproj layout the tooling writes -----------------------
make_fixture
run_case "good fixture, Xcode/CocoaPods multi-line pbxproj" 0 \
  "verified 5 .swift files in the Sources phases of 2 targets" "compile 6 .swift files (1 excluded), all referenced"

make_fixture
PBX_FORMAT=oneline write_pbxproj
run_case "good fixture, XcodeGen one-line pbxproj" 0

make_fixture
PBX_FORMAT=mixed write_pbxproj
run_case "good fixture, XcodeGen 2.49 mixed pbxproj" 0

## --- (a) project missing --------------------------------------------------
make_fixture
rm -rf "$FX/Drel.xcodeproj"
run_case "(a) Drel.xcodeproj missing (one problem, no follow-up noise)" 1 "Drel.xcodeproj/project.pbxproj is missing" "run: xcodegen generate" "FAIL (1)"

## --- (b) CocoaPods integration missing ------------------------------------
make_fixture
CP_PHASE=0 write_pbxproj
run_case "(b) no Check Pods Manifest.lock phase" 1 'Check Pods Manifest.lock" build phase' "run: pod install"

## --- (c) Pods manifest out of sync ----------------------------------------
make_fixture
printf 'PODS:\n  - FakePod (1.0.1)\n\nCOCOAPODS: 1.16.2\n' >"$FX/Pods/Manifest.lock"
run_case "(c) Pods/Manifest.lock differs from Podfile.lock" 1 "differs from Podfile.lock" "run: pod install"

make_fixture
rm "$FX/Pods/Manifest.lock"
run_case "(c) Pods/Manifest.lock missing" 1 "Pods/Manifest.lock is missing" "run: pod install"

make_fixture
rm "$FX/Podfile.lock"
run_case "(c) Podfile.lock missing" 1 "Podfile.lock is missing"

## --- (d) Sources phase references a deleted file -------------------------
make_fixture
rm "$FX/App/Sources/A.swift"
run_case "(d) referenced A.swift deleted from disk" 1 "references a file missing on disk: App/Sources/A.swift" "run: xcodegen generate"

make_fixture
mv "$FX/App/Sources/Sub/B.swift" "$FX/App/Sources/Sub/Renamed.swift"
run_case "(d)+(e) B.swift renamed: one missing, one unreferenced" 1 "missing on disk: App/Sources/Sub/B.swift" \
  "App/Sources/Sub/Renamed.swift is compiled per project.yml" "FAIL (2)"

## --- (e) new file not referenced -----------------------------------------
make_fixture
echo 'let n = 7' >"$FX/App/Sources/NewFile.swift"
run_case "(e) NewFile.swift added, never referenced" 1 "App/Sources/NewFile.swift is compiled per project.yml but referenced by no Sources build phase"

make_fixture
echo 'let n = 7' >"$FX/App/Sources/New.swift" ## Other/New.swift IS referenced
run_case "(e) same basename elsewhere must not satisfy (New.swift)" 1 "App/Sources/New.swift is compiled per project.yml"

make_fixture
APP_IN_PHASE="A B" write_pbxproj
run_case "(e) file reference kept, dropped from the Sources phase" 1 "App/Sources/Name+Ext.swift is compiled per project.yml"

make_fixture
TESTS_IN_PHASE=0 write_pbxproj
run_case "(e) DrelTests Sources phase emptied by hand" 1 "Tests/T.swift is compiled per project.yml" "Other/New.swift is compiled per project.yml" "FAIL (2)"

## A single-file sources entry right after a directory entry used to lose its
## record (command substitution strips the trailing newline, records glued).
make_fixture dir_then_file
SINGLE_FILE=1 APP_IN_PHASE="A B PLUS SINGLE" write_pbxproj
run_case "(e) file entry after a directory entry is checked (record glue)" 0 "compile 7 .swift files (1 excluded)"

make_fixture dir_then_file
SINGLE_FILE=1 write_pbxproj
run_case "(e) file entry after a directory entry, unreferenced" 1 "App/Single.swift is compiled per project.yml"

## The listing is capped but the count stays exact.
make_fixture
for i in $(seq -w 1 60); do echo "let n$i = 0" >"$FX/App/Sources/Generated$i.swift"; done
run_case "(e) 60 unreferenced files: 50 listed, count exact" 1 "and 10 more" "FAIL (51)"

## An unparseable project must fail loudly, never pass.
make_fixture
printf 'this is not a pbxproj\n' >"$FX/Drel.xcodeproj/project.pbxproj"
run_case "pbxproj is not a project file" 1 "cannot parse Drel.xcodeproj/project.pbxproj" "FAIL (1)"

## --- excludes follow XcodeGen semantics ----------------------------------
make_fixture root_only_skip
run_case "excludes glob is relative to the entry (Sub/Skip.swift still compiled)" 1 "App/Sources/Sub/Skip.swift is compiled per project.yml"

## --- (f) the spec stopped compiling a file the project still compiles -----
make_fixture exclude_b
run_case "(f) excludes added in project.yml, project still compiles B.swift" 1 \
  "App/Sources/Sub/B.swift is compiled by a Sources build phase but no longer listed in project.yml" "FAIL (1)"

make_fixture exclude_b
APP_IN_PHASE="A PLUS" write_pbxproj
run_case "(f) sanity: same spec after regeneration passes" 0

## --- project.yml problems are loud, never silent -------------------------
make_fixture inline_sources
run_case "project.yml uses an inline sources list (unsupported)" 1 "cannot parse project.yml" "FAIL (1)"

make_fixture missing_path
run_case "project.yml lists a missing, non-optional source path" 1 "does not exist: App/Missing"

make_fixture optional_missing_path
run_case "missing path marked optional: true is tolerated" 0

make_fixture
rm "$FX/project.yml"
run_case "project.yml missing (one problem, no follow-up noise)" 1 "project.yml is missing" "FAIL (1)"

## --- root resolution ------------------------------------------------------
make_fixture
mkdir -p "$FX/tools"
cp "$VERIFY" "$FX/tools/"
CASE_NO=$((CASE_NO + 1))
log="$OUT/case-$(printf '%02d' "$CASE_NO").log"
rc=0
"$BASH_BIN" "$FX/tools/verify-project-generated.sh" >"$log" 2>&1 || rc=$?
last="$(tail -n 1 "$log")"
printf '[%02d] exit=%s expected=0  %-58s last="%s"\n' "$CASE_NO" "$rc" "default root = the script's own repository" "$last"
if [[ "$rc" -ne 0 || "$last" != "PASS" ]]; then
  FAILED=$((FAILED + 1)); echo "     -> WRONG; output:"; sed 's/^/        /' "$log"
fi

echo
if [[ "$FAILED" -gt 0 ]]; then
  echo "FAIL: $FAILED of $CASE_NO cases"
  KEEP=1
  exit 1
fi
echo "PASS: all $CASE_NO cases matched their expected exit code"
