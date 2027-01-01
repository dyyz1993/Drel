# Drel 1.5.11 App Review Notes

Build 189 retains the permissions and 14 Store actions of 1.5.10. The new
feature opens longer messages on a user-configured self-hosted channel.
The default hosted channel works without pairing. There is no new account,
entitlement or standing permission for viewing a message.

## Reviewer walkthrough

1. Open Settings → 推送通道 → 添加或管理自定义通道. Pair a compatible
   self-hosted service with its one-time QR code or paste the configuration.
   If camera access is denied, paste remains available.
2. From the paired service, send a notification with Markdown, HTML or a
   ZIP package using the [self-hosted API](../../api/drel-selfhosted-push.md).
   Existing Go relay users must pair again to obtain a reader token.
3. Open the message in the inbox. The app fetches the sealed content from
   the configured origin, decrypts it on the device and checks its digest.
   A ZIP opens in a separate viewer without a native bridge. This does not
   install an application or change the native permissions of a web app.
4. Disconnect and reopen a previously downloaded message. A message that
   has never been downloaded offers retry when the device reconnects.

The self-hosted gateway receives plaintext when it seals a message. New
private Cloudflare deployments send notifications directly to Apple using
an hourly provider token from the official service. Existing deployments
can still forward sealed messages through the managed relay. Drel's hosted
channel does not store these long messages. No production credentials or
recipient addresses are included in this document.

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
