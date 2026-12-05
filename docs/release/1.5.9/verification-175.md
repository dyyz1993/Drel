# Drel 1.5.9 verification record (build 175)

Build 175 = build 174 plus the mosaic tool in the annotation editor
(PR #69). Everything else is as recorded in `verification-174.md`.

## Mosaic — Scope `App`

- How it works: the dragged region is downsampled into one pixel per block
  with high-quality interpolation (which averages every source pixel in the
  block) and scaled back up with nearest-neighbour into hard blocks; the
  block grid is aligned to the mark's origin and the tile covers every pixel
  the mark touches.
- Why not `CIPixellate` alone: it keeps each block's centre pixel, so a 6 px
  block over 2 px text stays crisp black and white (measured on macOS: 2
  distinct colours after `CIPixellate`). An earlier blur + pixellate draft was
  also dropped because its output extents are offset by the grid centre and
  the crop came back misaligned (all-black tile over a half-white image).
- `ScreenshotAnnotationTests` 17 / 17 on the simulator, including:
  - `testMosaicFoldsABlackAndWhiteBoundaryIntoGrey` — two flat areas under
    the mark; the block over the edge averages, pure source black and white
    never sit next to each other, flat areas far from the edge keep their
    tone, outside the mark the source is byte-identical.
  - `testMosaicErasesTheDetailUnderItAndLeavesTheRestUntouched` — 2 pt
    checkerboard; no pure black or white pixel inside, ≤ 8 block tones,
    detail intact outside.
  - `testMosaicOutputCannotBeUnpixelatedToTheOriginal` — > 90 % of the
    region's pixels differ from the source.
  - `testMosaicCoversEveryPixelTheMarkTouchesEvenOffThePixelGrid` — a mark at
    x 10.4 … 49.7 covers pixels 10 … 49 completely.
- **Known-bad**: with the downscale switched to nearest-neighbour (no
  averaging) 4 of these fail together — the block over the edge is pure black
  again, pure black and white sit next to each other, only 49.9 % of the
  region differs from the source. 17 tests, 5 failures. Restored, green.
- Editor UI: `ScreenshotAnnotationEditorTests` 6 / 6 in CI (PR #69 Smoke) —
  the new case selects the mosaic tool, drags, undoes, drags again and sends.
- A first version of the stacked tool buttons used negative title/image edge
  insets under a 44 pt bar; the caption spilled below the bar and on the CI
  simulator every editor UI case failed with "the editor must be presented".
  The buttons now use `UIButton.Configuration` (`.plain`, image on top) and
  the bar is as tall as its content (≥ 58 pt). PR #69 CI: 9 / 9.

## Not verified

- The mosaic on a physical device (all evidence is simulator); its visual
  size on a real screenshot at 3× (block = longest side / 40 pt ≈ 64 pt).
