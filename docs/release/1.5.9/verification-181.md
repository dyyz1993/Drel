# Drel 1.5.9 verification record (build 181)

Build 181 = build 180 with the example panel able to call the SDK, and the
intended icons. No host-policy change.

## The example panel could not call the bridge — Scope `App`

- On 180 the gyro example opened in the 80% panel and 开始充能 answered
  「这个页面要在 Drel 里打开才能读取陀螺仪」 while running inside Drel.
- Cause: `window.BarkBridge` is not injected by the bridge object. The
  pooled `WKWebViewConfiguration` carries it as a document-start script
  (`WebBridgePool.setupWarmConfiguration`); the lab's own page works only
  because it defines the object inline; the example pages define nothing.
  The panel built its own configuration and added neither.
- Fix: WebBridgeKit-Framework #28 (`9dfbdf3`, merged `e7d39d0`, podspec
  1.5.4) exposes `WebBridgePool.bridgeUserScript` — the same `WKUserScript`
  the pooled configuration gets, through one factory so the two cannot
  drift — and the panel's configuration adds it
  (Drel #87 `6fb5134`). `framework-revision.txt` → `8ed38d2` (1.5.5, see
  below).
- Guard: `DrelHostPagePanelTests.testPageWebViewCarriesTheBridgeDocumentStartScript`
  — exactly one `BarkBridge` document-start, main-frame-only script, next
  to the runtime contract script.

## The intended icons — Scope `App`

- The framework shipped 73 Lucide assets, so four lab icons were the nearest
  available. WebBridgeKit-Framework #29 (`4c3c586`, merged `8ed38d2`, podspec
  1.5.5) adds `map-pin`, `vibrate`, `hand`, `zap`, `external-link` from
  `lucide-static@1.88.0` through `tools/add-lucide-icons.py` (the generation
  chain was reverse-engineered: the PDF content stream it produces for
  `pin.svg` / `house.svg` is byte-identical to the assets already in the
  repo). The lab now uses `getLocation`→map-pin, `vibrate`→vibrate,
  `haptic`→hand, `app-link`→external-link (Drel #87 `43ab593`).

## Verification

- Unit tests, each class run alone on the simulator (three attempts at
  running them together had the test host killed by `testmanagerd` while
  another `xcodebuild` — the iPhone WDA runner, a CI job, a sibling task's
  run — held the test channel; one class at a time they pass):
  `DrelHostPagePanelTests` 11/11, `SDKLabVerdictTests` 10/10 (icon guard
  included), `SDKLabLogTests` 12/12; `DrelWebPreviewPolicyTests` 5/5 as the
  control. Machine load 34–94 while they ran (user-requested bypass of the
  load guard; timings are not a baseline).
- Framework: `LucideCatalogTests` 3/3 (known-bad: `map-pin` removed → 2
  failures, exit 65). `WebBridgePoolTests.testBridgeUserScriptDefinesCallNativeAtDocumentStart`
  written, not executed on this machine (the framework's unit-test CI jobs
  are still being repaired in #26).
- Device pass on 181: pending — 开始充能 must start the gyroscope stream
  from inside the panel.
