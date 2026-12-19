# Drel 1.5.9 App Review Notes

Status: updated 2026-12-19 for build 187 (TestFlight).

## What changed

1.5.9 adds one user-initiated media action and one hardware action to the
surface a trusted web app can use, and finishes the SDK Lab:

- Inbox timestamps (build 187) — pushes that arrive while the app is closed
  are recorded by the notification extension and imported when the app opens;
  they now keep the time each one arrived instead of taking the time of the
  import. No new capability, permission, entitlement or screen is involved.
- `captureScreenshot` — takes a snapshot (by default of the page's own
  content, rendered by WebKit in the web process; no native chrome, keyboard
  or other apps), optionally opens a host annotation editor, encodes the
  result on device and returns a short-lived local URL to the page. From
  build 184 the web app may ask for `scope: "screen"`, which captures the
  Drel app's own interface — every window of the app, still nothing outside
  the app; the iOS status bar is drawn by the OS and is not included. The
  same in-app `fileExport` grant covers both scopes, the call still must
  follow a user gesture, and Drel still uploads nothing. The web app must hold the
  user's in-app grant for the `fileExport` capability — the same branded,
  revocable consent panel that already covers exporting a file to a page —
  and the call must follow a user gesture in the page; a page cannot
  screenshot itself silently. No iOS system permission is involved (nothing
  outside the page is captured). Drel does not upload the image anywhere:
  the page receives a local file and uses its own upload channel. The
  picture is the page at its own point size times the screen scale
  (WebBridgeKit 1.5.9; before, the scale was applied twice and a 3× device
  got nine times the pixels — about 19 million for a 393×600 pt panel).
- Parameters: `edit` (default `true`), `format` (`webp` default, `jpeg`,
  `png`), `quality` (1.0 = lossless for webp), `maxDimension` (0 = original),
  `notes` (`both` default, `image`, `separate`, `none`).
- Annotation editor (redesigned in build 186) — pinch to zoom (1×–8×; at
  1× the whole picture is visible edge-to-edge; zoomed in, each side has
  room to park the corner being annotated clear of the top bar and dock),
  colour-coded 24 pt numbered markers (①–⑩) with an in-place note bar and
  hold-to-pick switcher, rectangle marks, freehand brush with three widths,
  brush mosaic, multi-line text, undo, redo, cancel, and a green "完成"
  confirm button. "完成" works with or without marks. It is host UI shipped
  in the app, not a web view. The 找不同 example page asks for
  `scope: "screen"` and `notes: "both"`, so its button captures the app's
  whole interface and receives both the structured notes and the composed
  notes image. The mosaic (build 175) downsamples the painted region and
  scales it back up, so what was under it is not recoverable from the
  exported file; it reads no data and sends nothing.
- WebP encoding uses libwebp (BSD-3-Clause, Google), linked statically
  (+347 KB arm64 Release). It is listed in Third-Party Licenses. iOS cannot
  write WebP with ImageIO, which is why the library is needed.
- The SDK Lab (added in 1.5.8) lists the new action so the flow can be tried
  inside the app.
- `bluetooth` (build 183) — reads the Bluetooth adapter's state and scans
  for nearby Bluetooth low-energy devices. Three sub-actions: `getState`,
  `startScan`, `stopScan`; the page receives `onBluetoothStateChange` and
  `onBluetoothDeviceFound` (`name`, `rssi`, `id`). It scans and reports
  only: it never connects to, pairs with, or reads a peripheral, and a scan
  stops when the capability is revoked or the lab card is left. The first
  use raises the iOS Bluetooth permission alert
  (`NSBluetoothAlwaysUsageDescription`: 允许你授权的 PWA 扫描附近的蓝牙低功耗设备);
  a denial is changed in Settings → Privacy & Security → Bluetooth. Before
  build 183 Drel's action allowlist did not carry the action and a call
  answered `Action is not enabled by the host policy`.
- The SDK Lab (build 183): every one of its 23 interfaces states its
  preconditions in a yellow「使用前须知」notice (a real device, an iOS
  permission, a tap in the page, a registered app), with the same words on
  the lab page and in the docs; seven interfaces that had no example app
  get one (触感节拍器, 找不同, 剪贴板中转, 图片压缩对比, 我在哪, 音量条,
  沉浸阅读), each a single offline page opened in a panel that covers 80%
  of the screen, can be pushed up to full screen and dragged down to close;
  and the panel can now show a picture the page received and answers the
  page's fullscreen switch (the header and the status bar go away, with
  one host control to bring them back). The lab's own 截图标注 and 选择图片
  cards show the picture too.
- WebBridgeKit 1.5.9 (build 183): `haptic` and `vibrate` read the
  arguments a page sends through the bridge (`style`, `duration` in
  milliseconds, at most 10000) — before, every call ran a medium impact and
  a single default pulse whatever the page asked for — and
  `captureScreenshot` returns the picture at the screen's native pixel
  density (above).

## Capability surface

The Store build exposes 14 native actions (the 13 of builds 174–182 plus
`bluetooth`):

- `haptic`, `vibrate`, `share`, `fullscreen`, `addToHomeScreen` — transient,
  in-session, no standing grant
- `clipboard`, `getLocation` — require explicit persistent, user-revocable grant
- `sensors` — transient accelerometer/gyroscope stream, no standing grant
- `audioLevel` — live microphone sound level, requires system microphone
  permission + explicit grant
- `pickImage` — system photo picker or camera, requires the `photoLibrary` /
  `camera` capability grant (persistent, user-revocable) and, for the camera
  source, the system camera permission
- `pickVideo` — system video picker, requires the `photoLibrary` capability
  grant (persistent, user-revocable)
- `captureScreenshot` — screenshot of the page itself, requires the
  `fileExport` capability grant (persistent, user-revocable)
- `bluetooth` — reads the adapter state and scans for nearby low-energy
  devices; never connects, pairs or reads a device. A third-party web app
  reaches it through the SDK's capability flow: its signed manifest must
  declare `bluetooth` and the user grants it in Drel's consent panel
  (persistent, user-revocable in Drel's permission management), then iOS
  asks for the Bluetooth permission. Drel's own lab page is host-owned and
  runs without the panel; the iOS permission still applies.
- `getCapabilities` — read-only query for the actions the host supports and
  the current trusted app holds. For each of the nine managed actions it
  reports `supported` (the host's allowlist), `declared` (the app's signed
  manifest, or the host vouching for its own page), `appPermission`
  (`notRequired`, `granted`, `notDetermined` or `unavailable`),
  `systemPermission` (for `getLocation` and `audioLevel`),
  `requiresUserGesture` and the grant `scope`; it also lists the media
  actions (`pickImage`, `pickVideo`, `captureScreenshot`) with their
  protocol details, and (from build 186, WebBridgeKit 1.5.11) `bluetooth`.
  It reads the permission ledger and the system status; it grants nothing
  and changes nothing.

Rows for the capabilities this release touches:

| Capability | How it is triggered | What the user controls |
|---|---|---|
| Bluetooth | The SDK Lab's 扫描附近设备 button (`bluetooth` `getState` / `startScan` / `stopScan`); for a web app, the `bluetooth` action once its manifest declares the capability | The iOS Bluetooth permission (revocable in Settings); for third-party pages an in-app grant per app (revocable in Drel); the scan runs only while it is asked for and stops when the lab card is left; no connection, pairing or data read |
| Screenshot (`fileExport`) | A trusted web app calls `captureScreenshot` after the user taps in the page | In-app grant per app (revocable in Drel); the consent panel precedes every capture until the user chooses "always"; the user can cancel in the editor, and nothing leaves the device through Drel |
| Photo library | (unchanged from 1.5.8) `pickImage` (library) or `pickVideo`; the system picker opens out of process | In-app grant per app (revocable in Drel); the user selects each item |
| Camera | (unchanged from 1.5.8) `pickImage` with the camera source | In-app grant plus the iOS camera permission (revocable in Settings) |

## Reviewer walkthrough

1. Install build 183 from TestFlight and open the home screen card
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
7. Open the lab's 蓝牙 entry and tap the card's 扫描附近设备 button. iOS asks
   whether Drel may use Bluetooth (the purpose string above). Allow it. The
   card shows the adapter state and, with Bluetooth turned on, the nearby
   devices with their signal strength. Leave the card and come back: the
   scan has stopped.
8. Open any other lab entry: the yellow「使用前须知」notice above the card
   says what has to be true before the interface can be tried.
9. In an entry that has an example app (for example 短振动 → 触感节拍器),
   tap 半屏体验 under 示例应用: the page opens in the draggable panel, can be
   pushed up to full screen (the header and the status bar go away;
   「显示标题栏」brings the header back) and closes when dragged down from
   its header. 全屏体验 opens the same page full screen.
