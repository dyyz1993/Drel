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
- Device pass on 179: pending. Acceptance: `pickImage` and `pickVideo`
  show the system picker after 允许一次 and the app stays; 从首页移除
  takes the Safe-area probe tile off the home grid (the tile 177 added by
  mistake).
