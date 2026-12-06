# Drel 1.5.9 verification record (build 179)

Build 179 = build 178 with the second TCC trigger removed and 从首页移除
actually removing. Everything else is as recorded in
`verification-174.md` … `verification-178.md`.

## Fix 1 — the consent panel itself asked PhotoKit — Scope `Bridge`

- On 178 the pickers still killed the app after 允许一次 (crash log
  `Retired/Drel-2026-12-06-022929.ips`, same TCC termination). The crash
  log's `com.apple.photos.accessCallbacks` thread sits in
  `-[PLPrivacy _checkAuthStatusForPhotosAccessScope:preflightStatus:promptIfUnknown:resultHandler:]`:
  an authorization *request* was in flight.
- The request came from the host's system-permission adapter: after the
  user allows the consent panel, the host asks the adapter for the
  capability (`photoLibrary`), and `HTMLAppSystemPermissionAdapter` mapped
  it to `PHPhotoLibrary.requestAuthorization(for: .readWrite)`. The Store
  build has no `NSPhotoLibraryUsageDescription` on purpose, so TCC killed
  the app. `PHPickerConfiguration(photoLibrary:)` (fixed in 1.5.2) was a
  second, independent trigger on the same path.
- Fix: WebBridgeKit-Framework #27 (`7d6ef11`, merged `cfe3e6b`, podspec
  1.5.3): `.photoLibrary` never reaches PhotoKit — status and request both
  answer `.granted`, like `.clipboard` / `.share`. Media picking only uses
  the system picker, which runs out of process and needs no permission; the
  legacy `photo` action requests PhotoKit itself and only works in builds
  that carry the usage string. `framework-revision.txt` pins `cfe3e6b`.
- Guard: `HTMLAppSystemPermissionAdapterTests` (status `.granted`, request
  `.granted`, and a source guard: the adapter file must not contain
  `import Photos`, `PHPhotoLibrary.requestAuthorization` or
  `PHPhotoLibrary.shared()`).
- **These tests have not been executed**: the machine's swap stayed at
  15.5/16 GB and the load guard refused every `xcodebuild` after the fix
  was written. They are pending, together with the known-bad run.

## Fix 2 — 从首页移除 did nothing — Scope `App`

- On 178 the action closed the app sheet and the tile stayed. The action
  handler runs while the sheet is animating out, so `present(alert)` was
  dropped by UIKit.
- Fix (PR #77, `409424e`): the confirmation is presented from the
  dismissal transition's completion
  (`presentedViewController?.transitionCoordinator`), or directly when no
  transition is running. The same PR moves the home-screen code into
  `PWAAppCenterViewController+HomeScreen.swift` so the controller is back
  under its architecture-lint line baseline (1116 / 1119; PR #75 had left
  it at 1147 and Release Purity red).
- `architecture-lint.sh`: 0 errors. Compiled only by
  `swiftc -parse` (syntax) when these notes were written; the build and the
  device pass are pending.

## Verification

- verify-release-identity --marketing 1.5.9 --build 179 and
  verify-release-notes: run before the archive.
- Device pass on 179 (iPhone 13, iOS 18.7.3, installed from TestFlight over
  178, driven over USB by the PUA channel, 2026-12-06 09:19–09:26):
  - `pickImage` ✓ 调用 → (no consent panel this time: an earlier 允许 always
    was remembered) → the system photo picker opened as an 80% sheet, the
    app stayed. 取消 → `{"cancelled":true,"files":[],"taskId":…}`,
    `success:true`.
  - `pickVideo` ✓ consent panel (允许使用照片？) → 允许一次 → the system
    video picker opened, the app stayed. The TCC kill is gone on both.
  - Home ✓ the SDK 体验室 card sits under the apps grid as a gradient card
    with the flask badge (light mode screenshot at
    `~/.local/share/iphone-use/artifacts/20261206T011949256660Z-16e61cba.jpg`).
  - 从首页移除 ✓ 管理 → Drel Action Demo → 从首页移除 → the confirmation
    alert appeared (it was dropped on 178) → 移除 → the tile left the grid
    and the grid re-flowed at once. The tile was then added back from the
    app center, so the home grid is as the user left it (the Safe-area
    probe tile 177 had added was already gone before this pass).
  - Still not exercised on hardware: `captureScreenshot` on 179 (unchanged
    since 177, where it passed), the mosaic drag, and `runtime` / `share` /
    `addToHomeScreen` on 179 (unchanged since 178, where they passed).
- `HTMLAppSystemPermissionAdapterTests` (framework #27) have still not been
  executed on this machine; the framework's CI fix (PR #26) is what will run
  them. The device pass above is the evidence for the kill itself.
