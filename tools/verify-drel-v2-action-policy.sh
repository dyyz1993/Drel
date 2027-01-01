#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FRAMEWORK="${WBK_FRAMEWORK_PATH:-$ROOT/../WebBridgeKit-Framework}"
EXPECTED_VERSION="${DREL_V2_EXPECTED_VERSION:-1.5.11}"
EXPECTED_BUILD="${DREL_V2_EXPECTED_BUILD:-189}"
cd "$ROOT"

fail() { echo "FAIL: $*" >&2; exit 1; }

[[ -n "$EXPECTED_BUILD" ]] || fail "Drel 1.5 build number could not be resolved"

rg -q '^  Drel15Release: release$' project.yml || fail "Drel 1.5 release configuration missing"
rg -q '^  Drel15Store:$' project.yml || fail "Drel 1.5 Store scheme missing"
# The app and its embedded notification service must ship together.
python3 - "$EXPECTED_VERSION" "$EXPECTED_BUILD" <<'PYCODE'
import re
import sys
from pathlib import Path

project = Path("project.yml").read_text(encoding="utf-8")
for target in ("Drel", "NotificationServiceExtension"):
    block = re.search(rf"^  {target}:\n((?:^    .*\n|^\n)+)", project, re.M)
    config = block and re.search(r"^        Drel15Release:\n((?:^          .*\n)+)", block[1], re.M)
    if not config:
        sys.exit(f"FAIL: {target} has no Drel15Release settings")
    for key, expected in zip(("MARKETING_VERSION", "CURRENT_PROJECT_VERSION"), sys.argv[1:]):
        if re.findall(rf'^          {key}: "([^"\n]+)"$', config[1], re.M) != [expected]:
            sys.exit(f"FAIL: {target} must declare {key} {expected} in Drel15Release")
PYCODE
rg -A 2 '^        Drel15Release:$' project.yml | rg -q 'DREL_CONTAINER_ONLY DREL_RELEASE_MINIMAL_SETTINGS DREL_V2_MANAGED_ACTIONS_ONLY' || fail "Drel 1.5 host policy flags missing"
rg -A 2 '^        Drel15Release:$' project.yml | rg -q 'DREL_151_MICROPHONE' || fail "Drel 1.5 microphone allowlist flag missing"
rg -A 8 '^        Drel15Release:$' project.yml | rg -q 'CODE_SIGN_STYLE: Manual' || fail "Drel 1.5 must use manual App Store signing"
rg -A 8 '^        Drel15Release:$' project.yml | rg -q 'PROVISIONING_PROFILE_SPECIFIER: WebBridgeKit App Store' || fail "Drel 1.5 App Store profile missing"
rg -A 7 '^        Drel14Release:$' project.yml | rg -q 'MARKETING_VERSION: "1.4.1"' || fail "Drel 1.4.1 version was changed"
rg -A 7 '^        Drel14Release:$' project.yml | rg -q 'CURRENT_PROJECT_VERSION: "89"' || fail "Drel 1.4.1 build was changed"
rg -q '"haptic", "vibrate", "share", "fullscreen",' SuperApp/Sources/AppDelegate.swift || fail "Drel 1.5 action allowlist mismatch"
rg -q '"clipboard", "getLocation", "addToHomeScreen", "sensors", "getCapabilities"' SuperApp/Sources/AppDelegate.swift || fail "Drel 1.5 action allowlist mismatch"
rg -q '^  Drel151Release: release$' project.yml || fail "Drel 1.5.1 release configuration missing"
rg -q '^  Drel151Store:$' project.yml || fail "Drel 1.5.1 Store scheme missing"
rg -A 7 '^        Drel151Release:$' project.yml | rg -q 'DREL_CONTAINER_ONLY DREL_RELEASE_MINIMAL_SETTINGS DREL_V2_MANAGED_ACTIONS_ONLY DREL_151_MICROPHONE' || fail "Drel 1.5.1 microphone policy flags missing"
rg -A 7 '^        Drel151Release:$' project.yml | rg -q 'MARKETING_VERSION: "1.5.1"' || fail "Drel 1.5.1 version mismatch"
rg -A 7 '^        Drel151Release:$' project.yml | rg -q 'CURRENT_PROJECT_VERSION: "135"' || fail "Drel 1.5.1 build mismatch"
rg -q '#if DREL_151_MICROPHONE' SuperApp/Sources/AppDelegate.swift || fail "Drel 1.5.1 microphone allowlist gate missing"
rg -q 'nativeActionAllowlist\?\.insert\("audioLevel"\)' SuperApp/Sources/AppDelegate.swift || fail "Drel 1.5.1 microphone action missing"
rg -q '^  Drel152Release: release$' project.yml || fail "microphone release configuration missing"
rg -q '^  Drel152Store:$' project.yml || fail "microphone release scheme missing"
rg -q '^  Drel153Release: release$' project.yml || fail "capability query release configuration missing"
rg -q '^  Drel153Store:$' project.yml || fail "capability query release scheme missing"
rg -A 7 '^        Drel153Release:$' project.yml | rg -q 'DREL_152_MICROPHONE' || fail "1.5.3 microphone policy flag missing"
rg -A 7 '^        Drel153Release:$' project.yml | rg -q 'MARKETING_VERSION: "1.5.3"' || fail "capability query version mismatch"
rg -A 7 '^        Drel153Release:$' project.yml | rg -q 'CURRENT_PROJECT_VERSION: "142"' || fail "capability query build mismatch"
rg -A 7 '^        Drel152Release:$' project.yml | rg -q 'DREL_152_MICROPHONE' || fail "microphone policy flag missing"
rg -A 7 '^        Drel152Release:$' project.yml | rg -q 'MARKETING_VERSION: "1.5.2"' || fail "microphone version mismatch"
rg -A 7 '^        Drel152Release:$' project.yml | rg -q 'CURRENT_PROJECT_VERSION: "138"' || fail "microphone build mismatch"
rg -q '#if DREL_151_MICROPHONE \|\| DREL_152_MICROPHONE' SuperApp/Sources/AppDelegate.swift || fail "microphone allowlist gate missing"
rg -q 'nativeActionAllowlist\?\.insert\("audioLevel"\)' SuperApp/Sources/AppDelegate.swift || fail "microphone action missing"
rg -q '#if DREL_158_MEDIA_PICK' SuperApp/Sources/AppDelegate.swift || fail "media pick allowlist gate missing"
rg -q 'nativeActionAllowlist\?\.formUnion\(\["pickImage", "pickVideo"\]\)' SuperApp/Sources/AppDelegate.swift || fail "media pick actions missing"
rg -q 'drel\.action\.pickImage\.allowlisted' SuperApp/Sources/AppDelegate.swift || fail "image pick probe missing"
rg -q 'drel\.action\.pickVideo\.allowlisted' SuperApp/Sources/AppDelegate.swift || fail "video pick probe missing"
rg -A 2 '^        Drel15Release:$' project.yml | rg -q 'DREL_158_MEDIA_PICK' || fail "media pick policy flag missing"
CAPTURE_HOST="SuperApp/Sources/Views/ScreenshotAnnotation/ScreenshotAnnotationPresenter.swift"
rg -q -F '#if DREL_159_SCREEN_CAPTURE' SuperApp/Sources/AppDelegate.swift || fail "screenshot capture allowlist gate missing"
rg -q -F 'nativeActionAllowlist?.insert("captureScreenshot")' SuperApp/Sources/AppDelegate.swift || fail "screenshot capture action missing"
rg -q -F 'WebCaptureHandler.annotatedEditor = ' "$CAPTURE_HOST" || fail "screenshot annotation editor hook missing"
# The managed-actions branch ASSIGNS the allowlist list; any insert that runs
# before that assignment is overwritten at runtime (1.5.9 build 174 shipped
# exactly that: the string was in the binary and every gate was green, yet the
# action answered 403 "not enabled by the host policy"). Order is the contract.
ASSIGN_LINE=$(grep -n -F 'WebBridgeHostCapabilityPolicy.nativeActionAllowlist = [' SuperApp/Sources/AppDelegate.swift | head -1 | cut -d: -f1)
INSERT_LINE=$(grep -n -F 'nativeActionAllowlist?.insert("captureScreenshot")' SuperApp/Sources/AppDelegate.swift | head -1 | cut -d: -f1)
[[ -n "$ASSIGN_LINE" && -n "$INSERT_LINE" && "$INSERT_LINE" -gt "$ASSIGN_LINE" ]] \
    || fail "captureScreenshot must be allowlisted AFTER the list assignment (assign at $ASSIGN_LINE, insert at $INSERT_LINE)"
BLUETOOTH_ACTION="SuperApp/Sources/Configuration/DrelBluetoothAction.swift"
rg -q -F 'DrelBluetoothAction.allowlistIfEnabled()' SuperApp/Sources/AppDelegate.swift || fail "bluetooth action is never allowlisted"
rg -q -F 'nativeActionAllowlist?.insert("bluetooth")' "$BLUETOOTH_ACTION" || fail "bluetooth allowlist insert missing"
rg -q -F 'drel.action.bluetooth.allowlisted' "$BLUETOOTH_ACTION" || fail "bluetooth probe missing"
# The flag is off in Debug, so no unit test ever compiles this body: the 183
# Store build failed on a missing framework import while every Debug gate was
# green. A file that names the host policy has to import it.
rg -q '^import WebBridgeKit$' "$BLUETOOTH_ACTION" || fail "bluetooth action does not import WebBridgeKit: the flag-on Store build cannot compile"
# Same ordering contract as captureScreenshot: the insert must run after the assignment.
BLUETOOTH_LINE=$(grep -n -F 'DrelBluetoothAction.allowlistIfEnabled()' SuperApp/Sources/AppDelegate.swift | head -1 | cut -d: -f1)
[[ -n "$ASSIGN_LINE" && -n "$BLUETOOTH_LINE" && "$BLUETOOTH_LINE" -gt "$ASSIGN_LINE" ]] \
    || fail "bluetooth must be allowlisted AFTER the list assignment (assign at $ASSIGN_LINE, call at $BLUETOOTH_LINE)"
rg -A 2 '^        Drel15Release:$' project.yml | rg -q 'DREL_183_BLUETOOTH' || fail "bluetooth policy flag missing"
rg -q -F 'DrelCaptureEditorPresenter.installAsCaptureEditor()' SuperApp/Sources/AppDelegate.swift || fail "screenshot editor is never installed"
rg -A 2 '^        Drel15Release:$' project.yml | rg -q 'DREL_159_SCREEN_CAPTURE' || fail "screenshot capture policy flag missing"
rg -q 'allowedActions.contains\(action\)' "$FRAMEWORK/Sources/Core/WebJavaScriptBridge.swift" || fail "SDK does not enforce the host action allowlist"
rg -q 'testHostActionAllowlistRejectsUnlistedNativeActionBeforeHandler' "$FRAMEWORK/Tests/CoreTests/WebJavaScriptBridgeTests.swift" || fail "host allowlist regression test missing"
rg -q 'testDeclaredShareRunsAfterGestureWithoutReusableConsentGrant' "$FRAMEWORK/Tests/CoreTests/WebJavaScriptBridgeTests.swift" || fail "no-persistent-grant regression test missing"
rg -q 'testDeclaredFullscreenRunsAfterGestureWithoutPrivacyConsentOrReusableGrant' "$FRAMEWORK/Tests/CoreTests/WebJavaScriptBridgeTests.swift" || fail "fullscreen authorization regression missing"
rg -q 'testV2ShareUsesSystemSheetWithoutExtraPermissionPrompt' SuperAppUITests/PWAPermissionTests.swift || fail "system share-sheet UI test missing"
rg -q 'testV2FullscreenUsesGestureWithoutPermissionPromptAndKeepsNativeExit' SuperAppUITests/PWAPermissionTests.swift || fail "fullscreen UI regression test missing"
rg -q '^#if !DREL_CONTAINER_ONLY && !DREL_V2_MANAGED_ACTIONS_ONLY' SuperApp/Sources/Managers/TestDataSeeder.swift || fail "development fixture seeder is not excluded from Drel 1.5"

echo "PASS: Drel $EXPECTED_VERSION ($EXPECTED_BUILD) keeps signed actions; 1.5.1 (135), 1.5.2 (138), and 1.5.3 (142) preserve their gated action surfaces; 1.4.1 remains 1.4.1 (89); the 1.5.8 train enables native media picking."
