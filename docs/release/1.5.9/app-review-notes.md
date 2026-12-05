# Drel 1.5.9 App Review Notes

Status: prepared 2026-12-05 for build 175 (TestFlight).

## What changed

1.5.9 adds one user-initiated media action to the surface a trusted web app
can use:

- `captureScreenshot` — takes a snapshot of the page's own content (rendered
  by WebKit in the web process; no native chrome, keyboard or other apps),
  optionally opens a host annotation editor, encodes the result on device and
  returns a short-lived local URL to the page. The web app must hold the
  user's in-app grant for the `fileExport` capability — the same branded,
  revocable consent panel that already covers exporting a file to a page —
  and the call must follow a user gesture in the page; a page cannot
  screenshot itself silently. No iOS system permission is involved (nothing
  outside the page is captured). Drel does not upload the image anywhere:
  the page receives a local file and uses its own upload channel.
- Parameters: `edit` (default `true`), `format` (`webp` default, `jpeg`,
  `png`), `quality` (1.0 = lossless for webp), `maxDimension` (0 = original).
- Annotation editor — pinch to zoom (1×–5×), rectangle marks, mosaic,
  text, undo, clear, cancel. "Send" works with or without marks. It is host
  UI shipped in the app, not a web view. The mosaic (build 175) downsamples
  the dragged region and scales it back up, so what was under it is not
  recoverable from the exported file; it reads no data and sends nothing.
- WebP encoding uses libwebp (BSD-3-Clause, Google), linked statically
  (+347 KB arm64 Release). It is listed in Third-Party Licenses. iOS cannot
  write WebP with ImageIO, which is why the library is needed.
- The SDK Lab (added in 1.5.8) lists the new action so the flow can be tried
  inside the app.

## Capability surface

The Store build exposes 13 native actions (the 12 of 1.5.8 plus
`captureScreenshot`):

- `haptic`, `vibrate`, `share`, `fullscreen`, `addToHomeScreen` — transient,
  in-session, no standing grant
- `clipboard`, `getLocation` — require explicit persistent, user-revocable grant
- `sensors` — transient accelerometer/gyroscope stream, no standing grant
- `getCapabilities` — read-only query for actions declared and granted to the
  current trusted app
- `audioLevel` — live microphone sound level, requires system microphone
  permission + explicit grant
- `pickImage` — system photo picker or camera, requires the `photoLibrary` /
  `camera` capability grant (persistent, user-revocable) and, for the camera
  source, the system camera permission
- `pickVideo` — system video picker, requires the `photoLibrary` capability
  grant (persistent, user-revocable)
- `captureScreenshot` — screenshot of the page itself, requires the
  `fileExport` capability grant (persistent, user-revocable)

Rows for the capabilities this release touches:

| Capability | How it is triggered | What the user controls |
|---|---|---|
| Screenshot (`fileExport`) | A trusted web app calls `captureScreenshot` after the user taps in the page | In-app grant per app (revocable in Drel); the consent panel precedes every capture until the user chooses "always"; the user can cancel in the editor, and nothing leaves the device through Drel |
| Photo library | (unchanged from 1.5.8) `pickImage` (library) or `pickVideo`; the system picker opens out of process | In-app grant per app (revocable in Drel); the user selects each item |
| Camera | (unchanged from 1.5.8) `pickImage` with the camera source | In-app grant plus the iOS camera permission (revocable in Settings) |

## Reviewer walkthrough

1. Install build 174 from TestFlight and open the home screen card
   "SDK 体验室".
2. Search for `capture`, open "截图标注" and tap "调用 截图标注".
3. The consent panel appears. Allow once. The editor opens on the screenshot
   of the lab page itself.
4. Pinch to zoom, draw a rectangle with "框选", drag a region with
   "马赛克" (it pixelates as you drag), add text with "文字", undo. Tap
   "发送". The page shows a result with `format: webp` and `lossless: true`.
5. Tap the call again and "取消" in the editor: the page receives
   `status: cancelled` and no file is kept.
6. Revoke the app's grant in Drel's permission management and confirm the
   same call is refused.
