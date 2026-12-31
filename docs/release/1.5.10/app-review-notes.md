# Drel 1.5.10 App Review Notes

Status: updated 2026-12-30 for build 188 (TestFlight).

## What changed

1.5.10 adds two user-initiated flows that connect Drel to a push service and
app gateway the user deploys themselves. Neither is reachable from a web
page: both start from a Settings screen the user opens on purpose. The
capability surface a third-party web app can use is unchanged from 1.5.9.

- Pairing a self-hosted push channel — 设置 → 推送通道 → 添加或管理自定义通道
  offers 「扫描配置码」 and 「粘贴服务器地址或配置码」. The scan raises the
  iOS camera prompt (`NSCameraUsageDescription`: 用于扫描你部署的 Drel 自托管
  推送配置码，以及在网页应用中拍照上传图片。) and reads one QR code; a denial
  falls back to the paste alert, which accepts the same configuration as
  text. The app validates the code and that the push and catalog endpoints
  it names share one origin, then asks the user to confirm; nothing is saved
  before that confirmation. A code is single-use and valid for ten minutes.
  The camera has been declared since 1.5.8 for `pickImage`'s camera source,
  which needs the user's persistent, revocable in-app grant and the iOS
  camera permission (the library source uses the system picker); its purpose
  string now names the scan as well.
- Notifications from the self-hosted channel — the app registers itself with
  the user's gateway (an alias through the existing managed-push
  registration) and receives end-to-end encrypted envelopes through Drel's
  official relay, as the hosted channel does. The user's server never holds
  an Apple push key. No new entitlement, background mode or permission is
  involved; the push registration path is the one already reviewed.
- Offline app installation (build 188) — the user's own private gateway can
  publish a signed HTML app bundle through its MCP endpoint
  (`publish_offline_app`, with `list_apps`); the publishing token is
  device-scoped and the user copies it to an MCP client they trust. After
  publishing, the phone receives a push; the user opens it and confirms, and
  Drel verifies the signature, every file digest and the size limits (at most
  64 files and 1 MiB decoded per bundle, 16 apps per device) before it
  installs the app for offline use, where it opens like any other HTML app.
  The package is stored on the user's own Cloudflare Worker and downloaded
  from it; Drel uploads nothing on this path. Revoking the pairing removes
  the app's server copy from the device. The official hosted service does
  not offer this publishing tool; it exists only on a gateway the user
  deployed.
- Delivery receipts — a self-hosted gateway can read whether APNs accepted a
  notification, immediately or after waiting up to 60 seconds. The
  equivalent trial on the official relay is compiled behind
  `DREL_EVENT_PULL_ENABLED` and is off; a receipt means accepted, not read
  or installed.
- The website (not the binary) gains a self-hosted page with a Cloudflare
  one-click deploy entry and the pairing page; it is listed here because the
  app's scan screen is the second half of that flow.

The changes of 1.5.9, all still in this build, are recorded in
`docs/release/1.5.9/app-review-notes.md`.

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

1. Install build 188 from TestFlight and open Settings → 推送通道. The
   hosted channel is already active; nothing has to be configured to receive
   notifications from the hosted service.
2. Tap 添加或管理自定义通道 → 扫描配置码. iOS asks whether Drel may use the
   camera (the purpose string above). Allow it and the scan screen opens;
   deny it and the paste alert 「粘贴服务器地址或配置码」 appears instead.
3. Pairing needs a Drel push service the user deployed themselves — a
   Cloudflare Worker from drel.app/self-hosted, or the Go relay on their own
   server. Without one there is nothing to pair; every other part of the app
   works without pairing.
4. The 1.5.9 capabilities can be reviewed as before: open the home screen
   card "SDK 体验室" and follow the steps recorded for 1.5.9 (screenshot
   annotation, the Bluetooth scan and the example apps).
