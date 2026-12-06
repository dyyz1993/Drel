# Drel 1.5.9 verification record (build 185)

Build 185 = build 184 with one fix: the annotation marks are visible while
editing. Everything else (screen-scope capture, the rebuilt editor,
WebBridgeKit 1.5.10) is unchanged from build 184.

## Marks visible while editing — Scope `App`

- **Found on a device** (iPhone 13 / iOS 18.7.3, build 184 through
  TestFlight, 2026-12-07 05:40–05:46 CST): 截图并标注 captured the full
  screen correctly (`1170×2532`, 94 KB lossless WebP — the `scope: "screen"`
  capture and the 1.5.9 pixel fix both hold on hardware), the text editor
  committed a two-line mark (undo lit up, redo went grey), the sent picture
  carried the text — and **nothing was visible on the canvas while
  editing**. The marks were drawn in the canvas view's own `draw(_:)`,
  which renders beneath its subviews; the scroll view's image view is an
  opaque screenshot. The same applied to frames and brush strokes. The
  device pass also confirmed undo / redo and the floating toolbar on
  hardware.
- Fix (Drel #114 `88978a7`): the marks draw on a transparent,
  touch-through `MarksOverlay` above the scroll view; every redraw targets
  the overlay; gestures are untouched.
- Verified: `DrelTests/ScreenshotAnnotationTests` 23 tests / 0 failures,
  including the new `testMarksAreVisibleAboveTheScreenshotWhileEditing`,
  which renders the real canvas hierarchy and reads the pixel on a
  rectangle's edge. Bad sample: overlay moved back under the scroll view →
  that test red, exit 65; restored byte-identical.
  `DrelUITests/ScreenshotAnnotationEditorTests` 6 tests / 0 failures
  (gestures pass through the overlay). Private iPhone 15 / iOS 27.2
  simulator; host load 36–365 at the time.

## Verification

- `bash tools/verify-project-generated.sh` — PASS.
- `python3 tools/verify-release-identity.py --marketing 1.5.9 --build 185`
  and `python3 tools/verify-release-notes.py` — all checks passed (on the
  committed release tree).
- Archive, upload and the device re-check are recorded below once run.

## Known limitations

- The device re-check of the fix itself (marks visible on hardware) is
  pending the build landing in TestFlight.
