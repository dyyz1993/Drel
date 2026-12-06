# Drel 1.5.9 verification record (build 184)

Build 184 = build 183 with the screenshot feedback flow pointed at what the
user is actually looking at: `captureScreenshot` gains a `scope: "screen"`
mode that renders the host app's whole interface instead of snapshotting the
calling web view only, and the annotation editor is rebuilt around
annotating a zoomed-in corner of that picture. WebBridgeKit 1.5.10
(`d4c9110`, framework #34).

**No device was used for this build** — the phone was disconnected — so
every Verified level in the changelog is `simulator`. The numbers in the
change sections are what the PRs that made each change ran and reported;
what the release train ran itself is under [Verification](#verification).

## `scope: "screen"` — Scope `App, Bridge`

- `captureScreenshot` gains `scope: "screen" | "page"` (framework #34,
  `d4c9110`, WebBridgeKit 1.5.10). The default stays `page`, which is the
  1.5.9 behaviour byte for byte, so existing callers are unchanged.
- `screen` renders every visible window of the active scene into one
  picture at the screen's native scale — the app's full interface, not just
  the calling web view. The system status bar is drawn by the OS and is not
  part of any app window, so it is not in the picture; capturing it would
  need a system broadcast extension, which this build does not ship.
- ReplayKit was evaluated and rejected: this SDK has no one-frame API for
  it, and in-app recording only covers the app's own content anyway. The
  window render is silent and needs no prompts.
- Invalid `scope` values are named like every other invalid parameter.
- The SDK Lab's 截图标注 card opts into `screen`; the SDK default stays
  `page` (Drel #110, merged `9894b68`).
- Verified upstream (framework PR #34): `WebCaptureDeliveryTests` 14 tests /
  0 failures — including five new screen-scope cases (device frame used,
  the calling web view is never snapshotted, failure answers
  `SOURCE_UNAVAILABLE`) — and `WebCaptureParameterTests` 13 tests / 0
  failures (default `page`, case-insensitive values, invalid values named),
  on a private iOS 27.2 simulator.

## Annotation editor rebuilt — Scope `App`

- The toolbar is a floating pill (Drel #110): a drag from anywhere on it
  moves it, a still tap activates the touched control, and it clamps to the
  canvas so it never leaves the screen. Two rows: 马赛克 / 画笔 / 框选 /
  文字 / 笔触 on top, 返回 / 撤销 / 重做 / 清空 / 发送 below.
- The canvas fills the whole screen at minimum zoom ("缩回最小就是整个屏幕")
  and pinch-zooms to 8×; zoomed in, a 20 pt inset on every side lets a
  region be parked 20 pt clear of the screen edges while annotating it.
- Brush tool with three width presets (细 3 pt / 中 5 pt / 粗 9 pt) cycled
  by the 笔触 button, which draws a dot at the current width.
- Redo joins undo; appending a new mark clears the redo stack.
- Text marks are edited in place where the user tapped: Enter inserts a
  line break, 完成 commits the whole multi-line text, 取消 discards it.
- Rectangle default line width 3 → 2.5 pt (user: "默认不要太粗").
- Verified (Drel #110): `DrelTests/ScreenshotAnnotationTests` 22 tests /
  0 failures (brush render pixels, redo stack, multi-line text) and
  `DrelUITests/ScreenshotAnnotationEditorTests` 6 tests / 0 failures
  (toolbar controls, rect / mosaic drag + undo, text commit through the
  in-place editor, send without marks), on a private iOS 27.2 simulator.

## SDK Lab page 2.3.2 — Scope `Website`

- The 截图标注 card's hint describes the screen capture and the new tools;
  the page version moves to 2.3.2.
- Deployed to production as `273b4635` (from main `f35a4f4`'s site build);
  the live page is byte-identical to the repository copy.

## Verification

What the release train itself ran (the numbers above are what the PRs
reported on their own simulators):

- `bash tools/verify-project-generated.sh` — PASS (357 `.swift` files
  accounted for, Pods manifest in sync).
- `python3 tools/verify-release-identity.py --marketing 1.5.9 --build 184`
  — see the result recorded below after the run.
- `python3 tools/verify-release-notes.py` — see the result recorded below
  after the run.
- Release-purity and signing gates run by
  `tools/publish-drel-testflight.sh` around the archive — recorded below.

## Known limitations

- The system status bar is not in a `scope: "screen"` picture (OS-drawn,
  not an app window). Capturing it needs a system broadcast extension.
- No device was used: the whole-screen capture on hardware, the pinch
  gestures, brush widths and drag thresholds of the new editor are
  simulator-verified only.
