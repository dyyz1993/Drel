# Drel 1.5.9 verification record (build 186)

Build 186 = main `9f9f059` = build 185 with:

- WebBridgeKit `d4c9110` (1.5.10) → `26096d4` (1.5.11): `getCapabilities`
  reports `bluetooth` (Drel #118, framework #35).
- The annotation editor redesigned from user feedback on build 185
  (Drel #120): a floating ball, a vivid surface, clearer undo / mosaic
  glyphs, the text tool as text, plain text marks, the 找不同 example
  capturing the whole screen, zoom 1 showing the whole picture, and margins
  that clear the top bar and the floating unit.
- The text editor lifts above the keyboard (FR-20261207-01).
- The SDK lab page 2.3.4 (website, shipped separately): 「复制坐标」 says
  so, and the two approval entries can create a real approval (Drel #117).

## Before the archive

- `bash tools/verify-project-generated.sh` — PASS.
- `python3 tools/verify-release-identity.py --marketing 1.5.9 --build 186`
  and `python3 tools/verify-release-notes.py` — see below.

## Capability snapshot (Drel #118 / framework #35)

- Found on an iPhone 13 / iOS 18.7.3, build 185: the Bluetooth card scanned
  25 devices while 能力查询 (`getCapabilities`) listed 15 actions without
  `bluetooth` — the action was in neither `HTMLAppControlledAction` nor
  `mediaActions`.
- `CoreTests/WebJavaScriptBridgeHostOwnedPageTests` 14/14 on an isolated
  iOS 18.3 simulator; the bad sample (bluetooth removed from the list) fails
  with 4 assertions. Record:
  `docs/testing/results/sdk-lab-capabilities-bluetooth/verification.md`.

## Annotation editor (Drel #120)

- Simulator (private iPhone 15 / iOS 18.3): `DrelTests/ScreenshotAnnotationTests`
  26/26 in light and in dark, `DrelUITests/ScreenshotAnnotationEditorTests`
  8/8, `tools/ci-lint.sh` 18/18. Record:
  `docs/testing/results/annotation-polish/verification.md`. Screenshots:
  `~/.agents/projects/Drel/evidence/2026-12-07-annotation-polish/`.
- CI on the PR: all 9 checks green (smoke 25m39s, UI fidelity 11m13s).
- **Not verified before this build**: everything here on a device — the
  ball, the margins, the whole-screen capture from 找不同, zoom 1.

## Archive, export, upload

(filled in after the archive)
