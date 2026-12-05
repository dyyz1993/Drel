# Drel 1.5.9 verification record (build 178)

Build 178 = build 177 with the SDK Lab buttons fixed after a device pass and
the media pickers no longer killed by iOS. Everything else is as recorded in
`verification-174.md` … `verification-177.md`.

## Device pass on 177 — the starting point

iPhone 13, iOS 18.7.3, Drel 1.5.9 (177) installed from TestFlight over 176,
driven over USB by the PUA automation channel. Every one of the 9 buttons
177 added was tapped once with the form's default values.

| Entry | 177 on the device |
|---|---|
| `getCapabilities` | ✓ consent-free, full capability table (14 actions, `schemaVersion: "1"`) |
| `clipboard` | ✓ consent panel → 允许一次 → `success: true` |
| `getLocation` | ✓ consent panel → coordinates + accuracy |
| `fullscreen` | ✓ `{enabled:true}` → `{fullscreen:true}` |
| `runtime` | ✗ returned `{}` |
| `share` | ✗ `Invalid parameters: text and url are required` |
| `addToHomeScreen` | ✗ `Invalid parameters: reason is required`; with a reason it added the wrong app (below) |
| `pickImage` | ✗ the app disappeared after 允许一次 (3/3) |
| `pickVideo` | ✗ the app disappeared after 允许一次 |

`captureScreenshot` (existing button) was also re-run on 177: consent panel →
annotation editor with 框选 / 马赛克 / 文字 / 撤销 / 清空 / 发送 → send →
`{"format":"webp","width":2934,"height":396,"lossless":true,"size":73506}`,
i.e. the 403 of 174/175 is gone on hardware.

Four of nine new buttons worked. Unit tests (30/30) and PR CI (9/9) had been
green on 177.

## Fix 1 — the media pickers killed the app — Scope `Bridge`

- Console (`devicectl … launch --console`): `App terminated due to signal 9`.
- Crash log `Retired/Drel-2026-12-05-233410.ips`: `EXC_CRASH SIGKILL`,
  termination namespace `TCC` — "attempted to access privacy-sensitive data
  without a usage description … NSPhotoLibraryUsageDescription", stack
  `__TCC_CRASHING_DUE_TO_PRIVACY_VIOLATION__`.
- Cause: the Store build deliberately ships without
  `NSPhotoLibraryUsageDescription` (the `strip-bridge-privacy-prompts` phase
  deletes it and the archive gate requires its absence), while the framework
  created the picker with `PHPickerConfiguration(photoLibrary: .shared())`;
  `.shared()` is what makes iOS check PhotoKit authorization.
- Fix: WebBridgeKit-Framework #25 (`3587c2f`, merged `579007e`, podspec
  1.5.2): `PHPickerConfiguration()` in `WebMediaPickerHandler`,
  `WebVideoPickerHandler` and `WebPhotoHandler`. `framework-revision.txt`
  pins `579007e`.
- Guard: `WebPhotoPickerPrivacyGuardTests` scans `Sources/**/*.swift` for
  `PHPickerConfiguration(photoLibrary:` / `photoLibrary: .shared()`; with the
  video picker line restored it fails (both hits, exit 65).
- The simulator cannot reproduce the kill (the bad code passes every unit
  test); the device pass below is the evidence.

## Fix 2 — buttons that failed on their default tap — Scope `App`

- `runtime` → `{}`: the lab's own WKWebView never installed the runtime
  contract, so the page had no `window.DrelRuntime`. `SDKLabBridgeHost` now
  calls `DrelWebRuntimeContract.install(on:)` before creating the view.
- `share`: the handler requires `text` and `url` together (locked by the
  framework's tests); the catalogue listed them as optional, the usage
  snippet passed text only, and `image` was a parameter the host does not
  have. Both are required with defaults, `iconURL` replaces `image`.
- `addToHomeScreen`: `reason` is required and had no default.
- `pickVideo`: the catalogue offered `1080p` / `720p`; the host only accepts
  `highest` / `p1080` / `p720` (`WebVideoTranscodeOptions.Preset`).
- Boolean parameters (`fullscreen.enabled`, `captureScreenshot.edit`) were
  text fields showing `0`; they are true/false pickers now.
- Guard (`SDKLabLogTests`): every required parameter of an entry with a
  button has a default or an option list (known-bad: dropping the `reason`
  default → exit 65); share's required set is pinned to `{text, url}`;
  pickVideo's presets are pinned to the framework enum;
  `testHostInstallsTheRuntimeContract` asserts the bootstrap script and the
  Drel user agent.

## Fix 3 — `addToHomeScreen` added the wrong app — Scope `App`

- On 177 the lab page (`https://drel.app/lab/v1/`) answered
  `{appId: "app.safearea.test", name: "Safe-area probe", result: "added"}`
  and put that unrelated app first on the home grid, with no confirmation.
- Cause: `homeScreenContextProvider` relied on `HTMLAppManifest.allows
  (documentURL:)`, which compares origins only; the lab shares `drel.app`
  with the test app.
- Fix (PR #75): `DrelHomeScreenScope` owns a document only under the
  manifest's start directory or a declared route (deepest directory wins);
  a host-owned document (the lab page) belongs to no app even when a root
  start URL would claim the whole origin. 12 unit tests; restoring the
  origin-only rule fails 6 of 11.
- The build had no way to remove a tile at all, so the long-press sheet
  gains 从首页移除 (destructive, confirmation) →
  `HTMLAppPushActivationStore.deactivate`.

## Verification

- Drel PR #74: SDKLabVerdictTests + SDKLabBridgeHostTests + SDKLabLogTests
  23 tests, 0 failures; SDKLabLogTests re-run 12/12 after the preset fix.
- Drel PR #75: DrelHomeScreenScopeTests 12/12; known-bad 6/11 fail.
- `verify-drel-v2-action-policy.sh`, `architecture-lint.sh`, swiftlint on the
  changed files: clean.
- Device pass on 178 (iPhone 13, iOS 18.7.3, installed from TestFlight over
  177, driven over USB):
  - `runtime` ✓ `{"appVersion":"1.5.9","buildNumber":"178","bridgeVersion":"1.0",…}`
  - `share` ✓ default tap opens the iOS share sheet (its title shows the
    sibling app "Safe-area probe": the framework resolves the preview title
    by origin — cosmetic, lab only); response `success:true`.
  - `addToHomeScreen` ✓ `{"error":"当前应用未注册，不能添加到主页"}`; the
    home grid did not change.
  - `fullscreen` ✓ `enabled` is a false/true picker; `{fullscreen:true}`.
  - `pickImage` ✗ still killed (SIGKILL) after 允许一次. Crash log
    `Retired/Drel-2026-12-06-022929.ips` (build 178): same TCC termination;
    thread on `com.apple.photos.accessCallbacks` in
    `-[PLPrivacy _checkAuthStatusForPhotosAccessScope:…promptIfUnknown:]`.
    The second trigger is the host's permission adapter, not the picker —
    see `verification-179.md`.
  - 从首页移除 ✗ closed the app sheet and nothing else happened: the
    confirmation was presented during the sheet's dismissal and UIKit
    dropped it — see `verification-179.md`.
