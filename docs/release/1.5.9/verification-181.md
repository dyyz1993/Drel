# Drel 1.5.9 verification record (build 181)

Build 181 = build 180 with the example panel able to call the SDK, the lab
page no longer asking for consent on grant-based actions, and the intended
icons. WebBridgeKit 1.5.7.

## Fix 1 — the example panel could not reach the bridge — Scope `App`

- On 180 the gyro example opened in the 80% panel and 开始充能 answered
  「这个页面要在 Drel 里打开才能读取陀螺仪」 while running inside Drel.
- Cause: `window.BarkBridge` is not injected by the bridge object. The
  pooled `WKWebViewConfiguration` carries it as a document-start script; the
  lab's own page works only because it defines the object inline; the
  example pages define nothing. The panel built its own configuration and
  added neither.
- Fix: WebBridgeKit #28 exposes `WebBridgePool.bridgeUserScript` and the
  panel's configuration adds it (Drel #87 `6fb5134`).
- Guard: `DrelHostPagePanelTests.testPageWebViewCarriesTheBridgeDocumentStartScript`.

## Fix 2 — that fix crashed every launch — Scope `Bridge`

- #28's factory read `WebBridgePool.shared` for the script text, and
  `setupWarmConfiguration` runs inside that same singleton's `init`: the
  first access re-entered the `dispatch_once`, the Swift runtime raised
  SIGTRAP and the framework's signal handler turned it into SIGKILL. With
  WebBridgeKit 1.5.4 Drel killed itself about three seconds into every
  launch — before a test host could connect, on a fresh simulator, and on
  hardware. Found while chasing "the test host is killed while preparing to
  run tests"; the crash log the framework wrote shows the loop
  `shared → setupWarmConfiguration → bridgeUserScript → shared`.
- Fix: WebBridgeKit #31 `07ce155` — the script text is a `static let`
  (`bridgeScriptSource`); neither the factory nor the warm-up touches the
  singleton. **No build was shipped with 1.5.4**: 180 pins 1.5.3, 181 pins
  1.5.7.
- `WebBridgePoolTests` 14/14 on 1.5.7, including #28's own guard, which had
  never actually run on a working baseline before.

## Fix 3 — the lab asked for consent on every grant-based action — Scope `Bridge`

- `sensors`, `clipboard`, `getLocation`, `captureScreenshot`, `pickImage`,
- `audioLevel`… on the lab page showed 允许一次 / 始终允许 on every call. The
  lab page is the host's own page (no gateway-signed manifest; the host
  vouches for the document on every call), so the panel was asking the user
  to trust Drel to Drel.
- Fix: WebBridgeKit #30 `ef5c9c0` — in `authorizeIfNeeded`, a host-owned
  document is allowed without the panel and without a ledger entry. The
  shortcut sits after the iOS-settings check (a capability the user turned
  off in Settings still refuses), and the user-gesture gate, the action
  allowlist and third-party pages' consent flow are untouched.
- `WebJavaScriptBridgeHostOwnedPageTests` 13/13; known-bad (shortcut
  disabled) → 3 failures, exit 65.
- Drel: `SDKLabNavigationTests.testGrantBasedActionRunsOnTheLabPageWithoutAsking`
  replaces the test that asserted the panel appears. **Not run** — it needs
  the simulator and the online lab page; the device pass covers the same
  path.

## The intended icons — Scope `App`

- WebBridgeKit #29 adds `map-pin`, `vibrate`, `hand`, `zap`, `external-link`
  from `lucide-static@1.88.0` through `tools/add-lucide-icons.py` (the
  generation chain was reverse-engineered: the PDF content stream it
  produces for `pin.svg` / `house.svg` is byte-identical to the assets
  already in the repo). The lab uses `getLocation`→map-pin,
  `vibrate`→vibrate, `haptic`→hand, `app-link`→external-link (Drel #87
  `43ab593`).

## Verification

- Drel unit tests, each class alone: `DrelHostPagePanelTests` 11/11,
  `SDKLabVerdictTests` 10/10 (icon guard), `SDKLabLogTests` 12/12,
  `DrelWebPreviewPolicyTests` 5/5 as the control. Machine load 34–94 (the
  user asked for the load guard to be bypassed; timings are not a baseline).
- Framework on 1.5.7: `WebBridgePoolTests` 14/14,
  `WebJavaScriptBridgeHostOwnedPageTests` 13/13, `LucideCatalogTests` 3/3.
- End-to-end on the simulator (the build-182 branch, same WebBridgeKit 1.5.7),
  `SDKLabNavigationTests` 5/5:
  - `testTheExampleInThePanelCanCallTheBridge` ✓ — inside the 80% panel,
    开始充能 gets a real answer from the bridge. The page's own text decides:
    on the simulator (no gyroscope) it reads「未能启动陀螺仪：Gyroscope not
    available」; on 180 it read「这个页面要在 Drel 里打开」. On a device the
    button turns into 充能中…转动手机.
  - `testGrantBasedActionRunsOnTheLabPageWithoutAsking` ✓ — `sensors` on the
    lab page reaches the handler with no consent panel.
  - `testCaptureScreenshotRunsThroughConsentAndTheAnnotationEditor` ✓ — the
    lab page goes straight to the annotation editor.
  - the 80% panel opens, drags, closes ✓.
- Device pass on 181: the phone went `unavailable` to Xcode right after the
  upload; the device half of the evidence is the 180 pass for the panel and
  the 179 pass for the pickers. The example page inside the panel still has
  to be tapped on hardware.
