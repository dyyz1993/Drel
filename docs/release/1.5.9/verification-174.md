# Drel 1.5.9 verification record (build 174)

Evidence is simulator-only unless stated. Machine load is noted because this
Mac is also the user's remote desktop and the CI runner.

## 1. Screenshot capture — Scope `Bridge`

- Framework: WebBridgeKit 1.5.0 (`captureScreenshot`, WebP encoder, tests)
  and 1.5.1 (host-level annotation hook). Main CI for both tags: Build,
  SwiftLint and all five unit-test groups green.
- `WebCaptureTests` (HandlerTests): 18 cases — parameter validation,
  lossless WebP round-trips pixel-exact, lossy is smaller, cancel path,
  `edit: false`, edited image is what gets encoded, the static editor serves
  handlers without an override. Red before the gate change (4 failing), green
  after; a zero-initialised `WebPConfig` makes the lossless case fail.
- Compression measurements (real UI screenshots, 1179×2556):
  PNG 306 KB → WebP lossless 71 KB (23 %, max delta 0). Recorded in
  `~/.agents/projects/Drel/evidence/2026-12-05-capture-compression/`.

## 2. Annotation editor — Scope `App`

- `ScreenshotAnnotationTests` 10 / 10 (fit transform, mark round-trip,
  export at image size, no-marks export returns the input instance).
- `ScreenshotAnnotationEditorTests` 5 / 5 in CI (PR #65): toolbar present,
  undo disabled until a mark, drag adds a mark and undo removes it, send
  returns an image and dismisses, cancel returns nil.
- Known-bad: before the toolbar-constraint fix every UI case failed with
  "the editor must be presented".

## 3. Wiring — Scope `Bridge` (PR #66)

- `Drel15Release` simulator binary contains the `captureScreenshot`
  allowlist entry, libwebp encoder symbols (`WebPEncode`), the capture
  handler and the editor.
- `SDKLabNavigationTests.testCaptureScreenshotRunsThroughConsentAndTheAnnotationEditor`
  (CI Smoke): tap → consent panel → allow once → snapshot → editor opens
  with its tools → send → the page receives `format: webp`, `lossless: true`
  and the image dimensions.
- `testGrantBasedActionStillAsksBeforeRunningOnTheLabPage` (unchanged):
  `sensors` still shows the consent panel and declining does not run it —
  the new host-owned-page vouching did not widen anything.
- The same class caught and fixed two SDK Lab defects: the armed call was
  lost when it raced the page load (button stuck on "准备中…"), and the
  form's initial values were all strings (`INVALID_PARAMS`).
- `SDKLabVerdictTests` + `SDKLabLogTests` + `SDKLabSiteTests`: 24 / 24.
- `architecture-lint.sh` 0 errors (AppDelegate at its 1288 baseline);
  `verify-drel-v2-action-policy.sh` PASS; `verify-drel-v2-store-archive.sh`
  asserts the action and the encoder from build 174.

## Not verified

- Physical device: the consent panel for the lab's `local.*` grants, the
  editor's gestures on real hardware, and the WebP encoder's speed on a
  phone (all measurement above is on this Mac's ImageIO / libwebp).
- The `Build IPA` / `Runner Smoke` tag workflows for 1.5.9.

## Release gates

- `verify-release-identity.py --marketing 1.5.9 --build 174`,
  `verify-release-notes.py`, `verify-repo-hygiene.py`: pass on a clean tree.
- PR #66 CI: 9 / 9 green (one job rerun after a transient `git fetch` of the
  framework failed with `curl 18`).
