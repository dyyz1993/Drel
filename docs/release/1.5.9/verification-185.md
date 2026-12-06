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
- Archive + export: `publish-drel-testflight.sh 185` — exit 0 in ~4.5 min
  (host load 30–99); `/tmp/drel-185-export-12-07-0558/Drel.ipa`, 25,387,141
  bytes, SHA-256 `0ed5c3575f1674a8…`; Apple Distribution (B45VZCNYU3);
  Bluetooth allowlist marker present. Upload: build
  `578be842-4585-4029-a728-24a8c2d2e98d`, processingState **VALID**.
  Tag `v1.5.9+185` on `4d55e23`.

## Device pass (iPhone 13 / iOS 18.7.3, build 185 via TestFlight, 06:22–06:36)

- **Marks visible while editing** — the fix holds on hardware: a brush
  stroke drew a red line across the code block and a two-line text mark
  (`BUG here` / `line 2`) rendered in place with its backing, both live on
  the canvas; undo / redo toggled; the floating toolbar dragged up ~73 pt
  (send button 758 → 685); the sent picture (1170×2532, 94 KB lossless)
  carried both marks.
- **Screen capture**: 1170×2532 every time — `scope: "screen"` and the
  1.5.9 pixel fix both hold on hardware.
- **Bluetooth**: the system prompt appeared with the declared purpose
  (允许你授权的 PWA 扫描附近的蓝牙低能耗设备); after 允许 the state read
  已开启 and a scan listed **25 devices** by signal strength (MacBook Pro
  −46 dBm first). Wrinkle: the first `getState` answers while the prompt is
  up, so the page says 还没读到蓝牙状态，请再点一次 and the scan needs a
  second tap — follow-up, not a blocker.
- **Microphone**: 点击开始 → status-bar mic indicator, live level, receipt
  `Monitoring started` (permission had been granted on this phone before).
- **Clipboard**: 写入 → 读取 returned the written text (来自 SDK 体验室)
  with no 允许粘贴 prompt — the path the simulator cannot exercise.
- Not exercised on the device: pinch zoom (no two-finger primitive in the
  automation channel), haptic / vibrate feel, offline launch.

## Known limitations

- Bluetooth first-use needs a second tap after granting permission (above).
