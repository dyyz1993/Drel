# Drel 1.5.9 verification record (build 180)

Build 180 = build 179 with the lab's example apps in a draggable panel and
an icon on every interface. No bridge or host-policy change.

## Draggable panel for the lab's examples — Scope `App`

- Before: 示例应用 opened in the legacy browser at 50% height, which read
  as a popup (user report).
- After: `DrelHostPageViewController` — an 80% sheet whose title bar drags
  between the sheet and the full-screen detents, keeping the same
  `WKWebView` (page state and scroll position survive); 全屏 button only in
  the sheet; close; `accessibilityPerformEscape`. Entries: 半屏体验 (default)
  and 全屏体验.
- Navigation: main frame, GET/HEAD, and only `/lab/examples/` on drel.app;
  new windows and media capture are cancelled.
- The page gets the real bridge under the lab's rules (host-owned document:
  gesture gate, action allowlist, consent panels). On close the gyroscope /
  accelerometer / audioLevel streams are stopped explicitly before the bridge
  is recycled: the bridge's session-end hook only stops audio when no app is
  set, so a stream the example forgot to stop would keep sampling.
- The VOT preview (`DrelWebPreviewViewController`) is untouched.

## Icons on every interface — Scope `App`

- `SDKLabInterface.icon` / `SDKLabCategory.icon`; the directory row and the
  detail title show a rounded badge. Four icons are the nearest available
  because the framework ships 73 Lucide assets (not 1703 as AGENTS.md says):
  `getLocation`→pin, `vibrate`→gauge, `haptic`→volume-2, `app-link`→link.
- `docs/sdk-lab-coverage.md`: per-interface icon / unit tests / device
  button / example app. Gaps it records: no dedicated tests for
  `addToHomeScreen` and `runtime`; only `sensors` has example pages (21 do
  not); `push` and `app-link` could get buttons.

## Verification

- `DrelHostPagePanelTests` 10/10; known-bad (policy returns `.allow`) fails
  with exit 65, all 8 rejection assertions. `DrelWebPreviewHeaderDragTests`
  4/4 and `DrelWebPreviewPolicyTests` 5/5 unchanged. Lab tests 23/23.
- Icon guard `testEveryEntryAndCategoryHasARealIcon`: 31 tests, 0 failures;
  known-bad (`getLocation`→`map-pin`) 1 failure, exit 65.
- action-policy PASS, architecture-lint 0 errors, design-lint 0 errors.
- Not run: the new UI test `testExampleOpensInTheDraggablePanel…` (needs the
  simulator and the online example page); no screenshot before build 180.
- Device pass on 180 (iPhone 13, iOS 18.7.3, 2026-12-06 10:15–10:19):
  - Icons ✓ every interface row shows its own Lucide badge.
  - The 80% panel ✓ 示例应用 → 半屏体验 opens the gyro example in a sheet
    covering 80% of the height with 全屏 and ✕ on the title bar
    (`~/.local/share/iphone-use/artifacts/20261206T021906387473Z-ecbe19d3.jpg`).
  - ✗ The example page could not reach the bridge: 开始充能 answered
    「这个页面要在 Drel 里打开才能读取陀螺仪」. The panel's web view had no
    `window.BarkBridge`. Fixed in 181 (`verification-181.md`).
