# Drel 1.5.8 verification record (build 172)

Date: 2026-12-04. Scope: everything that distinguishes 1.5.8 from 1.5.7
(tag `v1.5.7+171` = `97743b6`). This file records what was checked, on what,
and what is still open for the TestFlight build itself. Numbers are quoted
from the runs named under each heading; they were not re-measured for this
file.

## 1. Native media picking — Scope `Bridge`

Verified: `simulator`.

- WebBridgeKit 1.4.6 (tag `1.4.6` = `5ace4c5`; dyyz1993/WebBridgeKit-Framework
  PRs #19 and #20): media handler tests 17 / 17 (parameter validation,
  cancel, capability mapping, file-level blob staging) and
  `build-for-testing` for `pickVideo`.
- Drel host gate: `tools/verify-drel-v2-action-policy.sh` asserts
  `DREL_158_MEDIA_PICK` on `Drel15Release` and the
  `formUnion(["pickImage", "pickVideo"])` line.
- Archive gate: `tools/verify-drel-v2-store-archive.sh` requires both
  `drel.action.pickImage.allowlisted` and `drel.action.pickVideo.allowlisted`
  in binaries versioned 1.5.8 or later.

Open: camera and library picking on a physical iPhone. No device run of the
media handlers has been recorded inside Drel yet; the framework tests and the
two gates above are the whole evidence so far.

## 2. Web preview SDK — Scope `Bridge`

Verified: `physical-device`, on an isolated QA package.

- Device: iPhone 13, iOS 18.7.3. Build: `com.webbridgekit.previewqa`,
  archived from `9b72cee` with WebBridgeKit 1.4.6. The App Store-signed
  1.5.7 (171) on the same phone was not touched.
- Same VOT chat card in three presentations: native sheet and fullscreen at
  60 fps and about 35 MiB, the page's own iframe at 30 fps and about 207 MiB.
- Closing returns to the originating session: 12 / 12 runs with scroll
  offset 0, source card still expanded.
- Dragging the title bar switches between sheet and fullscreen in the same
  WebView.
- The SDK's simulated-host tests (`tools/test-drel-web-preview.mjs`,
  Chromium) cover the return-to-position and iframe-fallback paths. They were
  last run by the VOT session and are not part of CI.
- Source: the QA session's status log on the build machine; no artifact is
  committed.

## 3. Immersive bottom safe area — Scope `App`

Verified: `physical-device`, same device and QA build as section 2.

- After the fix the injected probe reported `tagged=[]` (no element lifted)
  and the composer occupied 758-810 pt, that is 34 pt above the screen bottom
  instead of 68 pt.
- WebBridgeKit 1.4.6: the related `WebBrowserParamsTests` cases pass (4 / 4).

## 4. SDK Lab — Scope `App`

Verified: `simulator` (dyyz1993/Drel#52, CI run 47287488180).

- SDK Lab tests 19 / 19, including the real-bridge `getCapabilities`
  end-to-end test.
- Contract-completeness and example-app preview tests 8 / 8.
- `tools/verify-drel-v2-action-policy.sh` passed.
- Feedback request (`2a6adbd`): the client used to put the device key in the
  JSON body while the Worker reads only `Authorization: Bearer`; a live probe
  on 2026-12-04 answered the body form with `401 Missing device key`. The
  client now sends the Bearer header and no `device_key` in the body.
  `SDKLabFeedbackRequestTests` (4 cases) covers the request, the 64 KB trim
  and the failure copy; all 4 passed in the full local `DrelTests` run.

Open: a feedback round trip with a paired device, and a walkthrough of the
Lab screens on a device.

## 5. Feedback endpoint and Skill index — Scope `Server`

Verified: `server-test`.

- Worker tests 91 / 91 (`npm test`); `wrangler deploy --dry-run` clean.
- Deployed 2026-12-04: run 47348265867 (`production-api` approved).
  `GET https://api.drel.app/health` reports `2026.12.04-sdk-feedback`.
  `POST /api/v1/sdk-feedback` without credentials answers
  `401 {"error":"Missing device key"}`; with an unknown key
  `401 {"error":"Invalid device key"}`.
- D1 `drel-sdk-feedback` created and migration `0001_sdk_feedback.sql`
  applied (`sdk_feedback` table and its indexes present).
- Website: `python3 tools/verify-drel-site.py` passed (543 links, 3
  universal-link rules, 8 header rules). Live
  `https://drel.app/.well-known/apple-app-site-association` is 200
  `application/json`; `https://drel.app/skills?v=latest` is 200 JSON.

## 6. Authorization — Scope `App`

- Main-actor gateway sync (dyyz1993/Drel#57, CI run 47295203799):
  `DrelOAuthLaunchIntegrationTests.testPrepareLaunchReturnsImmediatelyWhenAuthorizationIsMissing`
  passed in 0.012 s; `simulator`.
- Single-flight consent (`ed8ae9d`): `physical-device` with fault injection
  (one `invalid_grant` leads to one prompt and one new grant; later renewals
  are silent) and `DrelOAuthBrokerTests` in the simulator. Multi-window and
  device-lifecycle races, and cross-scope races, remain unverified.

## 7. Trusted links and Universal Links — Scope `App`

- Trusted-link resolver and fallback route: `DrelAppOpenFallbackTests` plus
  `DrelTrustedAppLinkOpenerTests`, 17 tests / 0 failures on an iPhone 15
  (iOS 18.3) simulator; the red run (source without the fix) failed 2 tests
  with 4 assertions. `simulator`. CI runs 47297243698 and 47331617217 are
  green.
- Universal Links (dyyz1993/Drel#58, CI run 47297470054): `manual`. The site
  verifier validates the association file, app ID, launch paths and MIME
  rule, and the file is live. The four `DrelUniversalLinkTests` cases were
  executed in the full local `DrelTests` run below and passed; CI runs
  `DrelUITests` only.
- Open: opening a `https://drel.app/launch…` link on a device. It depends on
  the Associated Domains capability of the App ID (enabled 2026-12-04) and on
  Apple's CDN fetching the association file.

## 4b. SDK Lab device demo in the Store configuration — Scope `Bridge` (build 173)

Walked on a simulator with the `Drel15Release` configuration (the Store
compilation conditions), which is how the build-172 breakage was found:

- Build 172: selecting an interface presented the placeholder sheet
  ("示例应用会在这里以半屏打开。") over the detail; two navigation bars stacked;
  `sdk-lab.html` was removed by the "Strip Test Resources" step, so the
  "设备体验" card was empty; and the page had no origin, so every protected
  call answered "无法识别页面来源".
- Build 173: the lab page is `https://drel.app/lab/v1/` and the two examples
  are `/lab/examples/{gyro-charge,motion-compass}/v1/`. The host allows only
  those addresses, shows a loading state with retry while the page loads, and
  sets `WebJavaScriptBridge.isHostOwnedDocument` (WebBridgeKit 1.4.7) so the
  declaration gate is satisfied for that page.
- `SDKLabNavigationTests` (2 cases, simulator): opening an interface shows
  its detail under one navigation bar with no sheet; tapping "调用 短振动" on
  the online page returns "Drel 已返回" and shows no consent alert; tapping the
  `sensors` call shows the consent panel and declining it does not run the
  call. `SDKLabLogTests` 12 / 12 including the lab URL policy.
- Known-bad sample: with the placeholder sheet restored the UI case fails.
- Website: `tools/verify-drel-site.py` now parses every lab page's inline
  script (a page shipped with an uncommented line on 2026-12-05 and never
  reported `ready`); the broken page fails the gate, the fixed page passes.
- Not verified on a physical device: the consent panel for `local.*` grants
  and the two example apps reading a real gyroscope.

## Release gates

All three run on a clean tree, at the commit that adds this file.

- `python3 tools/verify-release-identity.py --marketing 1.5.8 --build 172`:
  exit 0. The Store allowlist is derived from `Drel15Release`: 12 actions,
  including `audioLevel`, `pickImage` and `pickVideo`.
- `python3 tools/verify-release-notes.py`: exit 0 (12 release directories).
- `python3 tools/verify-repo-hygiene.py`: exit 0.
- Negative control: `python3 tools/verify-release-identity.py --marketing
  1.5.8 --build 172 --config Release` exits 1. The `Release` configuration
  does not set `DREL_158_MEDIA_PICK`, so `pickImage` / `pickVideo` are not in
  its allowlist and the photo-library and camera bullets are rejected as
  claims that build does not offer.
- Review-notes controls: removing every `pickVideo` row exits 1 with
  `[review] app-review-notes.md does not describe pickVideo`; keeping the
  `pickImage` row but dropping its permission / grant / revoke wording exits
  1 with `[review] … mentions pickImage without explaining how the user
  controls it`.
- The gate without this change rejects the same 1.5.8 notes with
  `camera scanning` and `photo library`, and cannot see `pickImage` /
  `pickVideo` in the review notes at all.
- Earlier versions re-checked against their release tags: 1.5.1 (135),
  1.5.2 (138), 1.5.3 (142), 1.5.4 (159), 1.5.5 (160), 1.5.6 (162) and
  1.5.7 (165, 171) all pass. The previous gate failed 1.5.1 and 1.5.2
  because it judged them against today's `AppDelegate.swift`.

## Known issues

- Nothing in 1.5.8 has been exercised on the shipped archive yet.
- CI runs `DrelUITests` only. The full `DrelTests` bundle was run once
  locally on the merged tree `87e62e7` (`xcodebuild test`, scheme `Drel`,
  "Drel iPhone CI" simulator): 149 cases, 1 skipped, 0 failures. That is not
  a CI gate, so a later unit regression would go unnoticed.
- The default framework path (`../WebBridgeKit-Framework`) had been left on
  an older branch whose podspec is byte-identical to 1.4.6 but which lacks
  the media pick handlers. A build from that checkout would have shipped
  without `pickImage` / `pickVideo` while reporting 1.4.6. `framework-revision.txt`
  pins `5ace4c5`, the checkout now sits on `main`, and the archive gate
  requires both allowlist markers, so this cannot pass silently.
- The Skill index URL returns JSON to every client; the decided "HTML page
  unless `Accept: application/json`" variant needs a landing page that does
  not exist yet.
- Privacy answers: a feedback report carries the app / SDK version, the iOS
  version, the device model, the sanitized log and a SHA-256 of the paired
  device key, and is sent only when the user taps send. Whether the App Store
  privacy answers need to mention it has not been decided.

## TestFlight acceptance steps (1.5.8, build 172)

1. Install build 172 from TestFlight.
2. Home screen, "SDK 体验室": run `vibrate` and `getCapabilities`. Request and
   response show as separate entries, and each copies on its own.
3. Open VOT: the composer sits about 34 pt above the screen bottom. Tap a
   file card: a native half-sheet opens. Drag the title bar to expand, close
   it, and check the same chat position and the expanded card.
4. Open `https://drel.app/launch/…` in Safari: Drel opens once Apple's CDN
   has the association file; until then Safari stays on the page.
5. In a trusted app that declares the capability, call `pickImage` from the
   library (no prompt) and from the camera (one iOS camera prompt).
6. Revoke the Drel login for an app: exactly one consent prompt appears.
