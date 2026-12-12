# Drel 1.5.9 verification record (build 186)

Build 186 = build 185 with:

- WebBridgeKit `d4c9110` (1.5.10) → `ef8e9da` (1.5.13): `getCapabilities`
  reports `bluetooth` (framework #35), `captureScreenshot` typed notes
  (`notes` / `merged` / `original`, framework #36), and 10-colour marker
  palette with compact 22 pt badges and 10 pt `rowSpacing` in
  `WebCaptureNotesComposer` (framework #37).
- Annotation editor v2 (Drel #123): colour-coded 24 pt numbered markers
  (①–⑩, distinct colour per number) with an in-place top note field and
  hold-to-pick column; bottom glass dock with fold/left-park grip, brush,
  frame, brush mosaic (with glyph picker), text, and a solid green「完成」
  confirm button; zoomed-only black bands (28 pt left/right, 134 pt top below
  the top pills; 0 pt locked at 100 % with `contentInsetAdjustmentBehavior = .never`);
  `scrollViewDidScroll` redraw + layoutSubviews zoom guard fixing mark drift
  across zoom and pan; Retina `@3x` backing scale preserved in
  `ScreenshotAnnotationRenderer.render` so `merged` footer typography renders
  at true 1:1 proportion.
- The text editor lifts above the keyboard (FR-20261207-01).
- SDK Lab updates (`docs/site/lab/v1/` and `spot-the-bug`): `captureScreenshot`
  notes parameter, colour-matched note badges, and `merged` / `original`
  previews.

## Before the archive

- `bash tools/verify-project-generated.sh` — PASS (365 Swift files, Pods in sync).
- `bash tools/architecture-lint.sh` — PASS (0 errors).
- `bash tools/ci-lint.sh` — 18 passed, 0 failed.
- `python3 tools/verify-docs-links.py` — PASS.
- `python3 tools/verify-release-notes.py` — PASS.
- `python3 tools/verify-repo-hygiene.py` — PASS.
- `python3 tools/verify-release-identity.py --marketing 1.5.9 --build 186` — PASS.
- `bash tools/build-drel-site.sh && python3 tools/verify-drel-site.py --dir build/drel-site-staging` — PASS.
- `node --test tools/test-drel-lab-examples.mjs` — 66/66 PASS.

## Capability snapshot (Drel #118 / framework #35)

- Found on an iPhone 13 / iOS 18.7.3, build 185: the Bluetooth card scanned
  25 devices while 能力查询 (`getCapabilities`) listed 15 actions without
  `bluetooth` — the action was in neither `HTMLAppControlledAction` nor
  `mediaActions`.
- `CoreTests/WebJavaScriptBridgeHostOwnedPageTests` 14/14 on an isolated
  iOS 18.3 simulator; the bad sample (bluetooth removed from the list) fails
  with 4 assertions. Record:
  `docs/testing/results/sdk-lab-capabilities-bluetooth/verification.md`.

## Annotation editor v2 (Drel #123 / framework #36, #37)

- Simulator (iPhone 17 Pro Max / iOS 27.2, 2026-12-12):
  - `DrelTests/ScreenshotAnnotationTests` 28/28 + `DrelTests/ScreenshotAnnotationNotesTests`
    32/32 (**60/60 PASS**, 0 failures, 0.41 s) — including pixel verification of
    scroll/zoom non-drift, 10 distinct marker colours, 12 pt white gap between
    composed badges, and `@3x` Retina scale preservation.
  - `DrelUITests/ScreenshotAnnotationEditorTests` **21/21 PASS** (0 failures, 299.6 s).
  - `DrelUITests/SDKLabNavigationTests/testCaptureScreenshotRunsThroughConsentAndTheAnnotationEditor`
    **PASS** (28.7 s, end-to-end through SDK Lab → editor → green 完成 → `Drel 已返回`).
  - `scripts/scan-crash-logs.sh --json` — `total: 0`.
  - Visual evidence: `~/.agents/projects/Drel/evidence/2026-12-12-annotation-band/native/`
    (9 shots), `2026-12-12-annotation-flow/native/` (7 shots),
    `2026-12-12-annotation-palette/native/` (4 shots incl. `@3x` composed 6-note image).
- **Device-only items to confirm on TestFlight**: two-finger pan feel with
  drawing tools (`minimumNumberOfTouches == 2`, code + unit-test verified) and
  Taptic haptics while sliding the hold-to-pick number column.

## Archive, export, upload

(filled in after the archive)
