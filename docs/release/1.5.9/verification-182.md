# Drel 1.5.9 verification record (build 182)

Build 182 = build 181 with a debug button on every lab interface, each shaped
by what the interface does, and two fixes found while trying them. WebBridgeKit
1.5.7.

## A button on every interface — Scope `App`

- Before: 15 of 23 interfaces had a button; the other 8 only said how they
  are triggered.
- After: `SDKLabPresentation` — video (`pickVideo` plays the picked video and
  shows dimensions / duration / size), audio (`audioLevel`: a hold-to-record
  button with a live waveform, plus a click toggle), sensor (`sensors` starts
  on entry and draws three live curves, stops on page hide), capture
  (thumbnail + format / size), image (preview + dimensions), location
  (coordinates + accuracy + copy), clipboard (读取 / 写入), http (status line +
  response body + request with the key masked), host (pick a registered app,
  open it in Drel), action (调用 + the parameter form).
- The 8 that had no button: `push`, `bark-push`, `approval-status`,
  `approval-response` call `api.drel.app` with the device's own push key —
  injected by the host only into those four pages, shown masked, never
  logged; `route`, `app-link`, `offline` open a registered app through
  `drel://app`; `open-web-preview` opens the example panel and prints the SDK
  call sequence.
- Guard `testCatalogueEntriesAreWellFormed`: every interface has a `demo`;
  the presentation table equals the catalogue; the push key is injected only
  into the four server interfaces; offline only offers apps with a package
  digest. It went red on a real mistake while this was built
  (`open-web-preview` left without a demo → `every interface must have a
  demo button`, exit 65).
- `docs/sdk-lab-coverage.md` rewritten: 23/23 buttons; the remaining gap is
  example apps (only `sensors` has pages).

## Fix — `drel://app` was cancelled — Scope `App`

- `SDKLabBridgeHost`'s navigation policy only allowed lab URLs, so the
  custom scheme was cancelled and 在 Drel 里打开 did nothing.
- `LabSite.navigationPolicy(for:)` is a pure function: a lab URL → allow; a
  `drel://app` link → cancel the web navigation and hand it to
  `UIApplication.open`, which routes it back through
  `AppDelegate.application(_:open:)` → `DrelExternalAppLink.parse` → the
  trusted-app opener (unregistered apps still get cannot-open). Other custom
  schemes (`drel://open`, `drels://`, `tel:`, `javascript:`, …) are cancelled.
- `SDKLabBridgeHostTests` 5/5 (3 new; 14 samples); known-bad (the link
  allowed through the web view) → 2 failures, exit 65.

## Fix — the lab's CORS preflight — Scope `Worker`

- `OPTIONS /push` from `https://drel.app` answered 404 with no CORS header, so
  the browser stopped 发送测试推送 before it was sent.
- `OPTIONS` + an exact lab origin + a lab path → 204 with an echoed
  allow-origin (no `*`), methods, headers, max-age and `Vary: Origin`; real
  responses on those routes carry the same headers. Other origins get no
  CORS header. The `fetch` body moved into `route()` unchanged.
- `test/lab-cors.test.js` 13/13, Worker suite 104/104. Known-bad:
  `Allow-Origin: *` → 4 failures; no preflight → 3 failures.
- **Not deployed**: needs a `wrangler login` (the OAuth token expired) and a
  production deploy is the user's call. Until it is, 发送测试推送 in the lab
  is stopped by the browser.

## Verification

- Unit: `SDKLabVerdictTests` 10 + `SDKLabHostContextTests` 7 +
  `SDKLabLogTests` 12 + `SDKLabBridgeHostTests` 5 = 34/34.
- UI (`SDKLabNavigationTests`, simulator): 5/5 — the example page inside
  the panel reaches the bridge, grant-based actions run with no panel,
  captureScreenshot goes straight to the editor, the 80% panel drags and
  closes.
- architecture-lint / design-lint / action-policy / `verify-drel-site.py` /
  `node --check` clean. Machine load 8–104 (the user asked for the load
  guard to be bypassed; timings are not a baseline).
- **Not verified**: the `drel://` jump and the push request on a device or
  in the simulator end to end — the second needs the Worker deploy, the
  first needs a registered app on the device. The lab page itself
  (`docs/site/lab/v1/index.html`, PAGE_VERSION 2.0.0) is not deployed either;
  until it is, the app shows the old page and the new shapes do not appear.
