# getCapabilities reports bluetooth (WebBridgeKit 1.5.11) — verification

## Finding (device)

- iPhone 13 / iOS 18.7.3, Drel 1.5.9 (185) through TestFlight, 2026-12-07.
- SDK 体验室 → 蓝牙 → 扫描附近设备: 25 devices by RSSI.
- SDK 体验室 → 能力查询 → `getCapabilities`: 15 actions, **no `bluetooth`**
  (`addToHomeScreen audioLevel camera captureScreenshot clipboard file
  fullscreen getLocation haptic photo pickImage pickVideo sensors share
  vibrate`).
- Screenshots: `~/.agents/projects/Drel/evidence/2026-12-07-sdk-lab-device-pass/08-00_getCapabilities.jpg`
  and `../2026-12-07-1.5.9-185/20261206T223156501247Z-2038b8b0.jpg` (the scan).

## Root cause (code)

`WebJavaScriptBridge.capabilitySnapshot()` enumerates `HTMLAppControlledAction.allCases`
plus `HTMLAppBridgeCapabilityPolicy.mediaActions`. `bluetooth` is capability-backed
(`capability(for:)` → `.bluetooth`) and has a handler, but is in neither list, so
pages cannot discover it. Fixed in dyyz1993/WebBridgeKit-Framework#35 (`26096d4`):
`mediaActions` gains `bluetooth`; a test pins the discoverable set (16).

## Verification (simulator)

- Worktree of the framework at `3928a29` (= #35 head), `xcodegen generate && pod install`.
- `xcodebuild test -workspace WebBridgeKit.xcworkspace -scheme CoreTests
  -destination 'platform=iOS Simulator,id=D31CF2C6-8075-4C0A-8E2B-9C0DE384CEA5'
  -only-testing:CoreTests/WebJavaScriptBridgeHostOwnedPageTests` on a private
  `WBK Capabilities Diag` (iPhone 15 / iOS 18.3) simulator: **14 tests, 0 failures**,
  `** TEST SUCCEEDED **`, exit 0.
- Bad sample (bluetooth removed from `mediaActions`): exit 65, 4 assertion failures —
  `testHostOwnedPageReportsGrantBasedActionsAsGranted` ×3 (declared / appPermission /
  capability nil) and `testHostOwnedPageReportsEveryDiscoverableAction` (set mismatch);
  restored byte-identical and green again.
- Host load 30–36 during the runs (1-minute average).

## Not verified

- On a device: needs a Drel build that pins `26096d4` (this change moves the pin).
