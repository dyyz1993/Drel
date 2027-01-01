#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ARCHIVE_PATH="${1:-/tmp/wbk-v2-runtime-release/Drel-1.5.0-90.xcarchive}"
EXPECTED_BUILD="${DREL_V2_EXPECTED_BUILD:-90}"
EXPECTED_VERSION="${DREL_V2_EXPECTED_VERSION:-1.5.1}"
SIGNING_MODE="${DREL_V2_ARCHIVE_SIGNING:-distribution}"
APP_PATH="${DREL_V2_EXPORTED_APP_PATH:-$ARCHIVE_PATH/Products/Applications/Drel.app}"
PLIST="$APP_PATH/Info.plist"

fail() { echo "FAIL: $*" >&2; exit 1; }
value() { /usr/libexec/PlistBuddy -c "Print :$1" "$PLIST" 2>/dev/null || true; }

[[ -d "$APP_PATH" ]] || fail "Drel.app missing from archive"
[[ "$(value CFBundleIdentifier)" == "com.webbridgekit.superapp" ]] || fail "unexpected bundle identifier"
[[ "$(value CFBundleShortVersionString)" == "$EXPECTED_VERSION" ]] || fail "archive is not version $EXPECTED_VERSION"
[[ "$(value CFBundleVersion)" == "$EXPECTED_BUILD" ]] || fail "archive is not build $EXPECTED_BUILD"
[[ -f "$ARCHIVE_PATH/Info.plist" ]] || fail "archive metadata missing"
/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties' "$ARCHIVE_PATH/Info.plist" >/dev/null 2>&1 || fail "archive ApplicationProperties missing"
codesign --verify --deep --strict --verbose=2 "$APP_PATH" >/dev/null 2>&1 || fail "archive app signature invalid"
SIGNING_DETAILS="$(codesign -dv --verbose=4 "$APP_PATH" 2>&1 || true)"
case "$SIGNING_MODE" in
    development)
        grep -q 'Authority=Apple Development:' <<<"$SIGNING_DETAILS" || fail "staging archive is not development signed"
        ;;
    distribution)
        grep -q 'Authority=Apple Distribution:' <<<"$SIGNING_DETAILS" || fail "exported app is not distribution signed"
        ;;
    *) fail "unknown signing mode: $SIGNING_MODE" ;;
esac
PROFILE="$APP_PATH/embedded.mobileprovision"
[[ -f "$PROFILE" ]] || fail "embedded App Store provisioning profile missing"
PROFILE_PLIST="$(mktemp)"
trap 'rm -f "$PROFILE_PLIST"' EXIT
security cms -D -i "$PROFILE" >"$PROFILE_PLIST" 2>/dev/null || fail "embedded provisioning profile is invalid"
PROFILE_ENTITLEMENTS="$(/usr/libexec/PlistBuddy -c 'Print :Entitlements' "$PROFILE_PLIST" 2>/dev/null || true)"
[[ "$PROFILE_ENTITLEMENTS" == *"com.apple.developer.team-identifier"* ]] || fail "profile team entitlement missing"
if [[ "$SIGNING_MODE" == "distribution" ]]; then
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:get-task-allow' "$PROFILE_PLIST" 2>/dev/null || true)" == "false" ]] || fail "profile permits debugging"
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:aps-environment' "$PROFILE_PLIST" 2>/dev/null || true)" == "production" ]] || fail "profile is not App Store/production push signed"
    ! /usr/libexec/PlistBuddy -c 'Print :ProvisionedDevices' "$PROFILE_PLIST" >/dev/null 2>&1 || fail "profile is development/ad-hoc, not App Store"
fi
[[ "$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.developer.usernotifications.communication' "$PROFILE_PLIST" 2>/dev/null || true)" == "true" ]] || fail "profile lacks Communication Notifications entitlement"

for key in NSCameraUsageDescription NSPhotoLibraryAddUsageDescription NSContactsUsageDescription NSMicrophoneUsageDescription NSSpeechRecognitionUsageDescription NSLocationWhenInUseUsageDescription NSBluetoothAlwaysUsageDescription; do
    [[ -n "$(value "$key")" ]] || fail "required privacy usage string missing: $key"
done
for key in NSFaceIDUsageDescription NSMotionUsageDescription NSPhotoLibraryUsageDescription; do
    [[ -z "$(value "$key")" ]] || fail "deferred capability usage string leaked: $key"
done
strings -a "$APP_PATH/Drel" | grep -F -- 'drel.action.audioLevel.allowlisted' >/dev/null \
    || fail "audioLevel allowlist marker missing: DREL_151_MICROPHONE is not enabled"
# From 1.5.8 the release surface includes native media picking, so both
# allowlist entries must be compiled into the shipped binary.
if [[ "$EXPECTED_VERSION" != 1.5.[0-7] ]]; then
    for marker in 'drel.action.pickImage.allowlisted' 'drel.action.pickVideo.allowlisted'; do
        strings -a "$APP_PATH/Drel" | grep -F -- "$marker" >/dev/null \
            || fail "media pick allowlist marker missing: $marker (DREL_158_MEDIA_PICK is not enabled)"
    done
    # The allowlist markers live in the app and cannot tell a stale framework
    # checkout: its 1.4.6 podspec is byte-identical while the handlers are
    # missing. This literal only exists in WebBridgeKit 1.4.6 and later.
    strings -a "$APP_PATH/Drel" | grep -F -- 'onPickVideoProgress' >/dev/null \
        || fail "WebBridgeKit media handlers are not linked: the framework checkout predates 1.4.6 (no pickVideo handler)"
    # The SDK Lab loads its pages from the website; nothing of it ships in
    # the bundle, so the lab address must be compiled in.
    strings -a "$APP_PATH/Drel" | grep -F -- '/lab/v1/' >/dev/null \
        || fail "SDK Lab page address missing: the lab would have nothing to load"
fi
# From build 174 the release surface includes screenshot capture with the
# host annotation editor, and the WebP encoder must actually be linked.
if [[ "$EXPECTED_VERSION" != 1.5.[0-7] ]] && [[ "$EXPECTED_BUILD" -ge 174 ]]; then
    # `strings` is written to a file first: with `set -o pipefail` a `grep -q`
    # that exits early turns the writer's SIGPIPE (141) into a false failure.
    STRINGS_TMP="$(mktemp)"
    strings -a "$APP_PATH/Drel" > "$STRINGS_TMP"
    grep -F -- 'captureScreenshot' "$STRINGS_TMP" >/dev/null \
        || fail "captureScreenshot is not compiled in: DREL_159_SCREEN_CAPTURE is not enabled"
    # libwebp's lossless encoder asserts travel with the linked code; the
    # exported symbol names themselves are stripped in the archive.
    grep -q -E 'VP8L(AddVector|BackwardRefs)|VP8_ENC_' "$STRINGS_TMP" \
        || fail "libwebp encoder is not linked: captureScreenshot cannot produce WebP"
    rm -f "$STRINGS_TMP"
fi
# From build 183 the release surface includes Bluetooth scanning, so its
# allowlist entry must be compiled into the shipped binary.
if [[ "$EXPECTED_VERSION" != 1.5.[0-7] ]] && [[ "$EXPECTED_BUILD" -ge 183 ]]; then
    strings -a "$APP_PATH/Drel" | grep -F -- 'drel.action.bluetooth.allowlisted' >/dev/null \
        || fail "bluetooth allowlist marker missing: DREL_183_BLUETOOTH is not enabled"
fi
DREL_PRIVACY_REQUIRE_LOCATION=1 bash "$ROOT/tools/privacy-surface-check.sh" "$APP_PATH" \
    || fail "shipped binary needs a purpose string that the Store build strips"
[[ -z "$(value NSAppTransportSecurity:NSAllowsArbitraryLoads)" ]] || fail "arbitrary HTTP loading leaked"

for marker in 'wb-debug-panel' '--seed-stored-content-inbox=' '--pwa-v2-actions' 'fixture-share-demo' 'v2-actions.html' '--pwa-offline-query' 'OfflineQueryUITestFixture'; do
    if LC_ALL=C grep -aF -- "$marker" "$APP_PATH/Drel" >/dev/null; then
        fail "debug fixture leaked into Store binary: $marker"
    fi
done

echo "PASS: signed Drel $EXPECTED_VERSION ($EXPECTED_BUILD) $SIGNING_MODE app identity, privacy strings, and fixture boundary verified."
