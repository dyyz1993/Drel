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
reported on their own simulators). Machine context: it rebooted this
morning and another session ran heavy builds, so the 1-minute load swung
between 42 and 710 — the archive ran inside that window with the load
guard bypassed on the user's explicit instruction ("那你发车啊，你也可以
全自动地去调试，全自动去操作"). Slow, not wrong: every gate passed and
the build is deterministic.

- Alive check (LRN-20261206-007): Debug build of `a76ced0` on a private
  iPhone 15 / iOS 27.2 simulator — launch PID alive at 20 s **and** 40 s,
  home screen renders with the SDK Lab card; the `--show-annotation-editor`
  debug entry renders the new floating toolbar (mosaic / brush / rect /
  text / width dot, then back / undo / redo / clear / send). Simulator
  deleted afterwards.
- `bash tools/verify-project-generated.sh` — PASS (Pods manifest in sync,
  pin `d4c9110` = WebBridgeKit 1.5.10 in `Podfile.lock`).
- `python3 tools/verify-release-identity.py --marketing 1.5.9 --build 184`
  — **all checks passed** (on the committed release tree; on the uncommitted
  worktree it correctly failed with "4 uncommitted changes" first).
- `python3 tools/verify-release-notes.py` — **all checks passed** (13
  release directories).
- Archive + export: `WBK_MARKETING_VERSION=1.5.9 WBK_ARCHIVE_SIGNING=project
  WBK_SKIP_UPLOAD=1 bash tools/publish-drel-testflight.sh 184` — exit 0 in
  ~3 minutes at load 700; no `errSecInternalComponent`. Archive:
  `/tmp/drel-1-5-0-build-184-12-07-0518.xcarchive`; export:
  `/tmp/drel-184-export-12-07-0518/Drel.ipa` (25,386,387 bytes, SHA-256
  `b51a62731d658ecb…`). The script's own gates: [OK] 分发签名与生产推送权限符合
  (distribution signature + production push entitlement), and the Bluetooth
  allowlist probe marker (`drel.action.bluetooth.allowlisted`) is present in
  the main binary.
- Signature: Apple Distribution: xu yingzhou (B45VZCNYU3), TeamIdentifier
  `B45VZCNYU3`; version 1.5.9, build 184, `com.webbridgekit.superapp`.
- Upload: `asc builds upload --app 6802806992 --ipa … --test-notes …
  --locale en-US --wait` — exit 0 in ~2 minutes. **Build
  `f2b86a37-40c0-4864-a6ee-99f1d5de0beb`, processingState `VALID`,
  internalBuildState `IN_BETA_TESTING`**, What to Test (en-US) set.
- Tag: `v1.5.9+184` (annotated) on `a76ced0`, pushed.

## Known limitations

- The system status bar is not in a `scope: "screen"` picture (OS-drawn,
  not an app window). Capturing it needs a system broadcast extension.
- No device was used: the whole-screen capture on hardware, the pinch
  gestures, brush widths and drag thresholds of the new editor are
  simulator-verified only.
