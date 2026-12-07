# Screenshot annotation editor polish — verification

User feedback on build 185 (iPhone 13): a floating ball; a more vivid
background; clearer undo / mosaic icons; the text tool as text; frame and
mosaic glyphs that do not look odd.

## What changed

- Floating unit = gradient ball (current tool, draggable) + one row of tools
  (马赛克 · 画笔 · 框选 · 文字 · 笔触); a tap on the ball folds the row away and
  back in place.
- Back / undo / redo / clear / send in a fixed top bar; undo and redo are the
  bold U-turn arrows; 发送 is the brand gradient.
- Vivid surface: brand-tinted with a glowing hairline in dark mode, white in
  light; ball and 发送 use the full-strength brand gradient in both appearances.
- 框选 = dashed rectangle; 马赛克 = a drawn 4×4 pixel grid; 文字 = the word.
- Text marks are plain glyphs with a 1.2 pt halo (no backing box).
- The text editor lifts above the keyboard (FR-20261207-01).

## Verified (simulator)

- `Drel iPhone CI`-independent simulator `Drel Annot Polish` (iPhone 15 / iOS 18.3).
- `DrelTests/ScreenshotAnnotationTests` 23/23, run with the simulator in
  **dark and in light** — the text test asserts plain glyphs from the
  flattened export: red glyph pixels > 20, untouched black screenshot pixels
  between glyphs > 100, halo pixels > 4, and the screenshot untouched 4 pt
  left of the anchor. The two pixel tests pin the light appearance
  (`UITraitCollection.current`): the error red is lighter in dark mode and a
  dark simulator had turned their thresholds red.
- `DrelUITests/ScreenshotAnnotationEditorTests` 8/8, two new:
  `testBallFoldsTheToolRowAwayAndBack` (the ball keeps its minX; the row
  disappears and returns) and `testTextToolIsLabelledWithTheWord`.
- Host load 14–113 during the runs.

## Screenshots (`~/.agents/projects/Drel/evidence/2026-12-07-annotation-polish/`)

- `sim-light-initial.png`, `sim-dark-initial.png` — the editor as opened.
- `sim-light-annotated.png`, `sim-dark-annotated.png` — frame, brush stroke
  and a two-line text mark.
- `sim-light-folded.png` — the ball alone.

## Second round (user feedback on build 185)

- **找不同 captured the half sheet, not the screen.** The example page called
  `captureScreenshot` without `scope: "screen"`; the default snapshots the
  calling page. The lab card passed `scope`. The page passes it now
  (`docs/site/lab/examples/spot-the-bug/v1/index.html`; `verify-drel-site.py` all checks
  passed). The API default stays `page` for 1.5.9 compatibility.
- **Could not zoom back to 100 %.** `layoutImage()` used `max` (aspect-fill):
  a picture not shaped like the screen filled the canvas cropped and zoomed in,
  and zoom 1 was that crop. Now `min` (aspect-fit): the whole picture at zoom 1,
  centred in the shorter dimension. `testZoomOneShowsTheWholePictureAndCentresIt`
  (bad sample `max` → 3 red); `testAScreenShapedCaptureFillsTheCanvasAtZoomOneWithNoInset`
  keeps the normal case unchanged.
- **The bottom-right corner "bounced back".** The zoomed margin was a flat
  20 pt, under the floating unit and the home indicator. `drawingMargins` is set
  from the controller (top bar + 20, home indicator + unit + 20, 32 per side)
  and applied once zoomed in; `testZoomedInTheBottomRightCornerParksInsideTheMargins`
  asserts the corner parks 20 / 80 pt inside in a 200×200 canvas at 2×.
- Unit 26/26 in light and in dark, UI 8/8, design lint 0 errors.
  Site build + `verify-drel-site.py` passed.

## Found while doing it

- **The export still had the box.** Text marks are drawn twice: on the
  canvas while editing and again by `ScreenshotAnnotationRenderer` when the
  picture is flattened. The first edit removed the backing box from the
  canvas only. In light mode the unit test passed anyway — the pale box
  counted as "halo" pixels — and only a dark-appearance run showed the
  (35, 16, 16) rectangle. Both paths now call one function
  (`ScreenshotAnnotationMarkText.draw`), and the pixel tests run in both
  appearances.

- The ball's glyph rendered blank: a template image on a `.custom` button over
  a gradient sublayer. Pre-coloured originals on a separate gradient view.
- 发送 was invisible: its gradient was sized in the bar's `layoutSubviews`,
  before the stack had sized the button, so the white title sat on the white
  bar. The button sizes its own gradient now.
- `textformat` (SF) localises to 格式 in Chinese; the ball carries 文 instead.

## Not verified

- On a device (needs a build).
