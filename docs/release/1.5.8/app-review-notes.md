# Drel 1.5.8 App Review Notes

Status: prepared 2026-12-04 for build 172 (TestFlight).

## What changed

1.5.8 adds two user-initiated media actions to the native surface a trusted
web app can use, and adds an in-app developer console:

- `pickImage` — the iOS photo picker (PHPicker, which runs out of process
  and needs no photo-library permission) for 1-9 images, or the camera for
  one photo when the page asks for the camera source. The web app must
  declare the `photoLibrary` or `camera` capability in its signed manifest
  and hold the user's in-app grant, which is persistent and can be revoked in
  Drel's permission management at any time. The camera source also requires
  the iOS camera permission (`NSCameraUsageDescription`), which the user can
  revoke in iOS Settings. Images are downscaled and compressed on the device
  and handed to the page as a short-lived local URL; Drel itself does not
  upload any media.
- `pickVideo` — the iOS video picker (PHPicker) for one video, exported on
  the device to MP4 / H.264 (1080p or 720p, optional frame-rate cap and
  trim). Same `photoLibrary` capability and grant model as `pickImage`;
  there is no photo-library prompt because the system picker runs out of
  process. Drel itself does not upload the video.
- SDK Lab ("SDK 体验室") — an in-app console for developers, opened from a
  card on the home screen and from My Apps. It lists the SDK interfaces with
  their typed parameters, runs real calls from schema-generated forms in a
  Drel-owned WKWebView through the same allowlist, gesture and permission
  gates a real page hits, shows redacted request and response logs (each
  payload is cut to 16 KB by default, 4-64 KB adjustable, and sensitive keys
  become `[redacted]`), and sends a feedback report only when the user taps
  send: `POST /api/v1/sdk-feedback` with the paired official device key as a
  Bearer credential. The server stores a SHA-256 of that key, never the key
  itself, redacts again, cuts every payload to 16 KB, and accepts at most 5
  reports per device per hour.
- Web preview SDK (`docs/sdk/drel-web-preview.v1.js`) — after one user tap,
  a trusted web app can request a native half-screen sheet or a full-screen
  WKWebView for a short-lived preview URL. The preview uses its own ephemeral
  website data store and receives no Drel bridge, so it inherits none of the
  host app's native permissions, session or OAuth state. The pilot is bound
  to the gateway-verified VOT app identity and its per-asset preview host.
- Universal Links — the app declares the Associated Domains entitlement for
  `drel.app` (`/launch` and `/launch/*`) and converts
  `https://drel.app/launch…` to the existing `drel://app` / `drel://open`
  contract. Trust decisions, route allowlists and the OAuth boundary are
  unchanged.
- Authorization — gateway authorization sync no longer waits on the main
  actor, and concurrent renewals share one consent prompt per context, scope
  and pairing.
- The camera purpose string is
  "用于扫描你部署的 Drel 自托管推送配置码，以及在网页应用中拍照上传图片。",
  which covers the existing configuration-code scanning and the new in-app
  photo upload. No new permission type was added: the photo and video pickers
  prompt nothing, and the camera prompt already existed.

## Capability surface

The Store build exposes 12 native actions (the 10 of 1.5.7 plus `pickImage`
and `pickVideo`):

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

The two new rows, one per capability:

| Capability | How it is triggered | What the user controls |
|---|---|---|
| Camera | A trusted web app calls `pickImage` with the camera source after the user taps in the page | In-app grant per app (revocable in Drel) plus the iOS camera permission (revocable in Settings); the user takes the photo |
| Photo library | A trusted web app calls `pickImage` (library) or `pickVideo`; the system picker opens out of process | In-app grant per app (revocable in Drel); the user selects each item, and only the selected items reach the page |

## Reviewer walkthrough

1. Install build 172 from TestFlight and open VOT (or another trusted app
   that declares the capability).
2. Trigger `pickImage` from the page: the system photo picker opens. Choose
   one image and see the compressed copy returned to the page. No
   photo-library prompt appears.
3. Trigger the camera source: iOS shows the camera prompt. Allow it, take a
   photo and see it returned. Deny it once and verify the page receives a
   permission error instead of an image.
4. Revoke the app's grant in Drel's permission management and verify the same
   calls are refused.
5. On the home screen, open "SDK 体验室", run `vibrate` or `getCapabilities`
   and inspect the request / response entries. "反馈" needs a paired official
   device key; without one it says so and sends nothing.
