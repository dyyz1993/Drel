# Drel 1.5.9 verification record (build 183)

Build 183 = build 182 with the SDK Lab finished as the place where every
interface can be tried: `bluetooth` is open, every interface states its
preconditions, seven interfaces that had no example app have one, and a UI
test walks all 23 — and with what a post-deploy pass on the simulator found
wrong with that (#104, #105). WebBridgeKit 1.5.9 (`5170e09`): 1.5.8's
`haptic` / `vibrate` fix and 1.5.9's `captureScreenshot` fix.

**No device was used for this build** — the phone was disconnected — so
every Verified level in the changelog is `simulator`. The numbers in the
change sections are what the PR that made each change ran and reported
(local, on its own simulator). What the release train ran itself is under
[Verification](#verification).

## Bluetooth is open — Scope `App`

- `bluetooth` answered「宿主未开放」in the lab. The framework's handler was
  complete; Drel's action allowlist never carried it and the lab page had
  no Bluetooth demo (Drel #96 `6477d16`).
- `Drel15Release` opts in with `DREL_183_BLUETOOTH`. The managed-actions
  branch calls `DrelBluetoothAction.allowlistIfEnabled()` right after the
  list assignment (`SuperApp/Sources/AppDelegate.swift`), and the helper's
  body — behind the flag — inserts `bluetooth`. The same body prints
  `drel.action.bluetooth.allowlisted` when the app is launched with
  `--wbk-bluetooth-allowlist-probe`; from build 183 the Store archive gate
  asserts that marker (`tools/verify-drel-v2-store-archive.sh`).
- What the action does: `getState` answers the adapter's state, `startScan`
  and `stopScan` drive a scan; the page receives `onBluetoothStateChange`
  and `onBluetoothDeviceFound` (`name`, `rssi`, `id`). It scans and
  reports. It never connects to, pairs with, or reads a peripheral, and
  the scan stops when the capability is revoked
  (`htmlAppCapabilityDidRevoke`).
- iOS permission: creating the Bluetooth manager raises the system prompt
  on first use. `NSBluetoothAlwaysUsageDescription` is「允许你授权的 PWA
  扫描附近的蓝牙低功耗设备」(`SuperApp/Sources/Info.plist`; Store builds have
  carried the key since 1.5.4), and `tools/privacy-surface-check.sh` ties
  `CBCentralManager` to it.
- Lab page: one tap on 扫描附近设备 reads the adapter state and scans, the
  devices are listed by signal strength, and leaving the card stops the
  scan. `getCapabilities` does not report `bluetooth`; the catalogue's
  `hostSupport` ("Drel 1.5.9 (183) 起") and its live verdict are what the
  lab shows.
- Found on the way: `DrelBluetoothAction.swift` had no
  `import WebBridgeKit`. The flag is off in Debug, so nothing compiled
  that body until the first `Drel15Release` build failed on it. The
  action-policy gate now checks the import and the probe.
- Evidence (simulator iOS 18.3, PR #96): `DrelTests` SDKLab classes 39
  tests, 0 failures; `testBluetoothReadsTheAdapterStateOnTheLabPage`
  passed on the Debug app (12.9 s) and against the `Drel15Release` app
  (14.6 s), which read `1.5.6 (162)` with the probe string in the binary;
  `xcodebuild build` (`Drel15Release`) exit 0, the probe printed with the
  launch argument. Measured there: the first `getState` answers
  `{"available":false,"state":"unknown"}` and the state event that follows
  carries `2` (`unsupported`) — the Simulator has no Bluetooth hardware.
- A third-party web app reaches the action through the framework's
  capability flow — its signed manifest declares `bluetooth`, the user
  grants it in the consent panel (`HTMLAppPermissionPromptPresenter`, which
  the bridge installs regardless of Drel's configuration), then iOS asks
  for Bluetooth. That path was read in code, not exercised.
- **Not verified**: a real scan (discovery, RSSI, the iOS prompt), the
  third-party consent flow above, and the archive-gate assertion against a
  signed 183 archive — it was checked with known-bad and known-good samples
  only.

## Every interface states its preconditions — Scope `App`

- One table is the source: `SDKLabCatalog+Preconditions.swift`, a row per
  catalogue entry (23; `runtime` and `getCapabilities` are explicitly
  empty). Each row cites the handler or gate that makes it true (Drel #97
  `2ba1a86`).
- App: a yellow「使用前须知」notice above the device card
  (`SDKLabPreconditionCallout`) — Lucide `triangle-alert`, the warning
  tokens, VoiceOver reads the heading and then one row per precondition.
- Lab page 2.2.0: the host passes the rows in `prepare()`'s context and
  the page draws the same notice unless the host says it draws it
  natively (the detail page does, so it is not shown twice).
- Docs: generated yellow blocks — full notes in the Chinese developer
  guide, English summary tables in the Bridge reference and on the skill
  landing page, a GitHub warning block in `SKILL.md`; `skills.json` gets a
  top-level `interfaces` array. Skill 1.2.0 → 1.3.0 (1.2.0 stays served
  `immutable`).
- Contrast: light mode keeps the text and the icon in the `text` token
  (`warning` on `warningSoft` is 2.9:1 there; the accent bar stays
  `warning`), dark mode is about 8:1; both asserted at ≥ 4.5:1.
- Gate: `SDKLabPreconditionsTests` 10 tests — every interface has a
  verdict; declared permissions equal what the framework asks iOS for, in
  both directions; copy length; AA contrast; the JSON mirror equals the
  Swift table; the lab page and the guide carry the rows — with known-bad
  samples inside the suite. `build-drel-lab-preconditions.py --check`
  derives the same checks from the pinned framework source in CI.
  `SDKLabPreconditionsUITests` captures light and dark for `audioLevel`
  (system permission), `sensors` (real device) and `runtime` (no notice).
- `bluetooth`'s row names 1.5.9 (183), a real device and the iOS Bluetooth
  prompt.

## Every interface can be experienced, and a guard keeps it so — Scope `App`

- A spot check on an iPhone 13 running build 182 found lab buttons that
  did nothing, errored or stayed on 等待调用. Drel #98 `e964eb4` fixes the
  lab-side blockers and adds `SDKLabExperienceTests`. That spot check is
  an observation of build 182, not a device pass of 183.
- The guard takes the interface list from the running app's directory —
  never a copy in the test; an interface without an expectation, or an
  expectation without an interface, fails. One launch per interface:
  directory → detail → primary control → answer. An answer outside the
  table fails the entry: `error`, `cancelled`, `not enabled`, `未开放`,
  `rejected`, `denied`, `unauthorized`, no answer within 20 s, or an app
  link Drel refuses. Every entry prints a `SDK-LAB-ROW` line and the run
  ends with `SDK-LAB-EXPERIENCE-TABLE`; `TEST_RUNNER_SDK_LAB_ONLY=…` reruns
  a subset.
- Fixes it forced:
  - numbers leave as numbers: `maxDimension` was sent as the string `"0"`
    (a parameter with an option list was treated as a string enum); an
    option list made of numbers is `.integerEnumeration` now;
  - shortest numbers in 入参 / 出参 and in what the copy buttons copy
    (`SDKLabJSONNumberFormat`): iOS 18 printed `0.1` as
    `0.10000000000000001`;
  - `addToHomeScreen` gets a host card that goes through the app's own
    two-step path; the host's confirmation UI is not bypassed;
  - `fullscreen` has a visible effect in the lab: the navigation bar and
    the status bar go away, an always-visible 退出全屏 button stays, and
    everything is restored when the page is left, the app resigns active
    or a panel is presented;
  - `refreshCapabilities` waits for the online page's `ready`, so
    版本与支持 shows the host's live answer instead of the catalogue's;
  - lab page 2.3.0: `runtime` is read from `window.DrelRuntime` instead of
    being sent as a bridge action (it answered `Command not allowed:
    runtime`); the sensor button reads 开始 until the stream runs and
    resets after a refusal; the offline entry no longer passes the start
    URL as `route`.
- From #96: the page's `el()` ignored `children` passed inside the
  attribute object, so the location and clipboard cards rendered without a
  button and the sensor legend was empty.
- Drel #101 `e5bbaeb` (test-only, merged after this record was first
  drafted): a drag that starts inside the page's own web view is that
  page's gesture, so the detail's scroll view never moved and
  `approval-status` failed on the production page with「主按钮没能滚进可点
  区域」. Each drag now starts on a stretch of the screen no web view
  covers, a control counts as in reach when its centre is clear of the
  navigation bar and the home indicator, and a page scrolled as far as it
  goes is not dragged again. With that, the eight interfaces re-verified on
  the production page (2.3.0) pass: `runtime`, `offline`, `push`,
  `bark-push`, `approval-status`, `approval-response`, `addToHomeScreen`,
  `fullscreen` — 8/8 (load 18 at start).
- The「intermittent」`offline` refusal #98 reported was not intermittent
  (#101, from a diagnostic probe that is not committed): the 2.2.0 page
  handed Drel `drel://app?…&route=<start URL>`, a route the app does not
  declare, and the resolver refused it every time
  (`HTMLAppLaunchRuntime.swift`, `DrelExternalAppLinkOpener.swift`). The
  2.3.0 link (`drel://app?app_id=dev.gyro.offline`) opened 13 of 13 — the
  repo page twice, the production page ten times in a row with waits of
  0–30 s, plus the eight-interface run. The run that looked intermittent
  had made no request to the local page server: it ran on the production
  page, still 2.2.0 at the time. Nothing to change in the host.
  `docs/sdk-lab-coverage.md` now says to check the server log for a request
  from the simulator on every launch.
- CI: `smoke-tests` runs the guard, gives the simulator a location fix, and
  its timeout grows from 30 to 60 minutes (the suite is 23 launches: 19
  minutes on the author's machine). XCTAutomationSupport logs every
  accessibility attribute it fetches (518k lines in 14 minutes for one
  session) and libtrace quarantines a process that logs that much, so the
  job turns that subsystem off for the CI simulator before the tests and
  resets it in an `always()` step (`xcrun simctl spawn <udid> log config`,
  no sudo).
- Evidence (simulator `Drel Lab Ex`, iPhone 15 / iOS 18.3, own device,
  Debug, one run per line — PR #98):

  | Run | Page | Result |
  |---|---|---|
  | e2e2 | repo 2.3.0 | 23 interfaces: 18 pass. The 4 server interfaces `Load failed` (the Worker allows the `drel.app` origin only — an artifact of the local origin); `offline` failed on a tap that missed the button. 1138 s. `SDKLabNavigationTests` 6/6. Unit tests 75/75. |
  | e2e4 | production 2.2.0 | `push` / `bark-push` → HTTP 404 `no paired recipient`; `approval-status` / `approval-response` → HTTP 401 `Invalid device key` (as the table expects) |
  | fin2-ui | production 2.2.0 | `sensors`, `getLocation`, `addToHomeScreen` (`result: added`), `fullscreen` (bar hidden, restored): 4/4 in 99 s; navigation 6/6 |
  | e2e7, e2e8 | repo 2.3.0 | `offline`, `route`, `app-link`: app opened in the immersive container, 3/3 (twice) |
  | fin5-ui | production 2.2.0 | `route`, `app-link` opened, 2/2 (the committed tree) |

- Bad samples, each red (16 tests, 21 failures, `xcodebuild` exit 65):
  `maxDimension` back to a string enumeration → 3 of 5
  `SDKLabParameterContractTests`; the number formatter returning its input →
  5 of 7 `SDKLabJSONNumberFormatTests`; capability refresh without waiting
  for `ready`, and unordered candidates → `SDKLabHostStepTests` red.
- **Not verified**: no complete 23/23 run of the guard is on record — the
  interfaces were shown working in the separate runs above (18 of 23 on the
  repo page in one run; eight interfaces on the production page after #101),
  and CI's first run was cancelled before the smoke job started (see
  Verification). Offline start with the network off needs a device. Why
  the page-URL override was not in effect for that one 21:05 run was not
  located. No real device.

## Lab page 2.3.1 — the route belongs to the selected app — Scope `Website`

- On the `route` / `app-link` cards the route came from the parameters
  first (`p.params.route || app.route`), and the parameters name the
  default app. Choosing another app in the card's select sent that app a
  route it does not declare, and Drel's manifest check refused the link
  every time: `HTML app launch route is invalid or expired` (Drel #102
  `205089e`).
- Lab page only: the route the selected app declares itself always wins;
  the parameters' route is used only for the app they name, and only when
  that app declares none; a selected app with no route leaves the button
  disabled and the card says「该应用没有声明路由」; the button state is
  refreshed whenever the selected app changes, not only when the card is
  drawn. The `offline` entry is unchanged (no route) and host validation
  (`HTMLAppLaunchRuntime.swift`) is not touched.
- Evidence (PR #102): `node --test tools/test-drel-lab-page.mjs` 30 tests,
  30 pass; known-bad — the parameters' route put back first → exit 1, 27
  pass and 3 fail. Site build and `verify-drel-site.py` pass.
- **Not verified**: not run in the app or on a simulator — the page script
  exercises `shapes.host` in a DOM stand-in only.

## Seven example apps — Scope `App`

- Seven interfaces that had no example app get one (Drel #100 `fc5a288`),
  each a single offline page under `docs/site/lab/examples/<id>/v1/`:
  `haptic-metronome` 触感节拍器, `spot-the-bug` 找不同, `clipboard-relay`
  剪贴板中转, `image-compress` 图片压缩对比, `where-am-i` 我在哪,
  `sound-meter` 音量条, `immersive-reading` 沉浸阅读. Registered in
  `SDKLabExampleApps.all`, opened in the 80% draggable panel. The site now
  serves nine example pages (two existed before).
- Every page carries the same shell: a one-line description, the「示例应用
  · 下滑可关闭，标题栏上推可全屏」hint, a yellow「使用前须知」whose rows are
  copied verbatim from `preconditions.json`, and a live `#status` that
  explains a refusal, a cancel or a missing bridge instead of leaving a
  disabled button.
- Two host changes the examples needed, invisible before because no
  example exercised them: the panel's web view registers
  `WebBlobURLSchemeHandler` for `wbk-blob` (the panel builds its own
  configuration, so a picture from `pickImage` / `captureScreenshot` could
  not be shown), and the panel answers its own page's
  `webBridgeKitFullscreenChanged` (header away, one edge control to bring
  it back, the detent remembered). The status bar was meant to go with the
  header; it did not — see the #105 section below.
- Gate: `node --test tools/test-drel-lab-examples.mjs` (new, CI
  `repo-conventions`) 62 tests — registry ↔ disk ↔ catalogue in both
  directions, each page's baseline and its notice line by line against
  `preconditions.json`, then the behaviour of each page in a fake DOM driven
  by the framework's own bridge script. Bad samples: deleting a page,
  adding an unregistered one, dropping one from the registry → exit 1 with
  9 / 3 / 8 failures. `DrelTests/SDKLabExampleAppsTests` 7/7 and
  `DrelTests/DrelHostPageFullscreenTests` 10/10; on the rebased tree the
  four suites together 40/40.
- What a post-deploy pass looked at afterwards (iOS 18.3 simulator, Debug
  build of `fc5a288`, site `9e021f05`), and found: the panel's picture from
  `wbk-blob` works — 图片压缩对比 → 从相册选一张 shows the picture and
  「原图 2.7 MB → 压缩后 1.2 MB，体积是原来的 43%」— but the lab's own web view
  showed a grey box, 找不同 never showed its picture, the fullscreen panel
  kept the status bar, and the sheet would not close on a drag. Those are
  the #104 and #105 sections below. Screenshots are under
  `Drel-examples-1/build/reports/post-deploy/` on the machine that ran the
  check (not in the repository).
- **Not verified**: a per-page light and dark review of all nine example
  pages is not on record (the pass captured light and dark for the cases it
  reports); the haptic styles feeling different needs a device;
  `SDKLabNavigationTests` was not re-run after #100's rebase.

## The lab's own web view shows `wbk-blob` pictures; 找不同 reads the real answer — Scope `App`

- Drel #104 `8d5489a`. Found on an iOS 18.3 simulator in the post-deploy
  check of #100.
- `SDKLabBridgeHost` builds its own `WKWebViewConfiguration` and never
  registered the `wbk-blob` scheme handler, so the `captureScreenshot` and
  `pickImage` cards drew a grey box where the picture belonged, while the
  dimensions and byte counts in the answer were right. It registers
  `WebBlobURLSchemeHandler` now — the same handler type the example panel
  has had since #100, no second implementation.
- `WebCaptureHandler` answers a capture with the picture's fields at the
  top level (`url`, `width`, `height`, `size`, `format`, `lossless`,
  `expiresAt`): no `success`, no `data` wrapper. Only a refusal is
  `{ success: false, … }` and a cancel `{ status: "cancelled" }`. The
  找不同 page read `result.data.url`, so every capture ended on the red
  「宿主没有返回图片。」. It reads both shapes now (`result.data || result`),
  and the catalogue's `returns` text for `captureScreenshot` says the
  fields are at the top level (it said `data:…`).
- The page's test harness (`tools/test-drel-lab-examples.mjs`) had fed the
  capture page a wrapped reply, which is how it stayed green over the bug.
  It feeds the handler's real shape now, keeps the wrapped shape as a
  second case, and an answer without a picture as a third.
- In the same page, the「标注：开」toggle wrapped onto two lines in the
  sticky bar; it keeps its natural width.
- What the deployed build answered, and what was seen (light appearance):

  | Card | Answer | Preview on the deployed build |
  |---|---|---|
  | 截图标注 → 截图并标注 → 发送 | `{"url":"wbk-blob://…","width":2961,"height":1800,"format":"webp","size":136300,"lossless":true,…}` at the top level, status `Drel 已返回` | grey box |
  | 选择图片 / 拍照 → 选择图片 → pick a photo | `{"files":[{"url":"wbk-blob://…","width":1920,"height":1440,"size":1217021,"bytesOriginal":2808983,…}]}` | grey box |
  | Example panel → 找不同 → 截图并标注 → 发送 | same top-level answer | red「宿主没有返回图片。」 |
  | Example panel → 图片压缩对比 → 从相册选一张 | `data.files[…]` | picture shown, `原图 2.7 MB → 压缩后 1.2 MB，体积是原来的 43%` — the panel's handler from #100 works |

  (The `2961×1800` in the first row is the 3× card at nine times its
  pixels — see WebBridgeKit 1.5.9 below.)
- Gate: `DrelTests/SDKLabBridgeHostBlobTests` loads a staged picture into
  the lab's real web view under the lab's own navigation policy (the test
  page carries the lab page's address as its base URL), with a second image
  on an unknown token as the control. iOS 18.3 simulator: passes with the
  registration. Known-bad — the same test with the registration line
  removed: exit 65, `XCTAssertGreaterThan failed: ("0") is not greater than
  ("0") - the staged picture decoded with a real width`; source restored.
  `node --test tools/test-drel-lab-examples.mjs` 64/64 with the fixed page;
  the page as it was on `main` against the real reply shape → exit 1 (two
  capture cases red).
- `tools/ci-lint.sh` on the PR's branch: 17 passed / 1 failed,
  `No crash logs in simulator` — crash logs written by another run inside
  the shared CI simulator, not this branch.
- **Not verified**: 183 is the first build that carries the fix, so the lab
  previews and 找不同's returned picture have not been looked at in a
  released build; no device.

## The example panel: status bar and drag-to-close — Scope `App`

- Drel #105 `20d2cb9`. Three fixes for the example panel
  (`DrelHostPageViewController`), found in the same post-deploy pass.
  Simulator iPhone 15 / iOS 18.3, Debug, site `eec2901a` (unchanged by the
  PR).

### A fullscreen page now really takes the status bar away

- `prefersStatusBarHidden` reads `presentation`. `applyRuntimeFullscreen`
  asked UIKit about the status bar **before** `settle` gave `presentation`
  its new value, so UIKit was told "shown" for the old (sheet)
  presentation and nothing asked again after the panel settled. The panel
  is `.overFullScreen` with `modalPresentationCapturesStatusBarAppearance`,
  so that answer stuck. The order came in with #100's fullscreen switch.
- **Before** (main `8d5489a`, light and dark): the page is fullscreen, the
  header is gone, the status bar is still there
  (`dark-test08_immersiveReading]-fullscreen.png` — 01:03, signal, battery).
- **After**: `settle` asks about the status bar once `presentation` changed,
  so it covers entering fullscreen, the page leaving fullscreen, and the
  user dragging a fullscreen panel back to the sheet. On `didBecomeActive`
  the panel asks again (UIKit does not always re-evaluate on its own after
  the foreground switch). Closing the panel dismisses it, and the
  presenting controller owns the status bar again. On the fixed build:
  header gone, **no status bar** (`after-fix-183/…-fullscreen.png`).
- **Not done on purpose**: after a drag brings the panel back to the
  sheet, the page still believes it is fullscreen — the `fullscreen`
  contract has no host → page event. Tracked separately.

### A sheet can be dragged away to close

- The pages say「下滑可关闭」, but the header drag only moved the panel
  between the 80% line and full screen; at the 80% line `setPanelTop`
  clamped it, so nothing closed. It had been that way since the panel
  (build 180 dragged between two detents and closed by button);
  #100's pages are what promised the drag.
- **Before** (main `8d5489a`, dark run, two attempts): `a drag down from
  the sheet's header (after fullscreen) closed the panel: false` / `a drag
  down from a fresh sheet's header closed the panel: false` — the finger
  went from the header to the bottom of the screen and the panel still sat
  at 80%.
- **After**: on the sheet, a drag that goes on ≥ 120 pt past the 80% line
  (or is let go moving down at ≥ 1400 pt/s once it reached that line)
  closes the panel through `finish()` — the same path as the button:
  loading stops, streams stop, the bridge is recycled, the dismissal is the
  one the presenter sees. A short drag springs back to the 80% line. A
  fling let go **above** the line only means "back to the sheet". A
  full-screen panel dragged down only comes back to the sheet; it is never
  closed by a drag. The class comment said "closed by the button or an
  escape gesture"; it now matches. On the fixed build: a fresh sheet dragged
  down from its header to the bottom of the screen → the panel is gone and
  the interface page is back, `closed the panel: true`.

### The example pages keep the top 56 pt clear

- In fullscreen the host's round「显示标题栏」control (44 pt, 8 pt from the
  safe area's top-left corner) sat on the first character of the page title.
  All nine example pages now pad the top by 60 px. In `immersive-reading`
  the fixed status line moved above the floating button and is opaque now
  (it was see-through, with 13 pt left beside the button).
  `tools/test-drel-lab-examples.mjs` checks both.

### Evidence

- Unit tests — `DrelTests/DrelHostPagePanelTests` +
  `DrelTests/DrelHostPageFullscreenTests`: **27 passed, 0 failed**, exit 0
  (6 new). Bad samples, each a temporary edit restored byte for byte:

  | Mutation | Turns red | Exit |
  |---|---|---|
  | status bar asked before `settle` again | `testTheStatusBarIsAskedAboutOnlyOnceThePresentationChanged` | 65 |
  | close branch removed | `testDraggingASheetOnDownPastItsTopEdgeClosesItLikeTheButton` | 65 |
  | `dismissDragDistance = 0` | `testAShortDragDownFromTheSheetLeavesItOpenOnTheSheet` | 65 |
  | "sheet only" guard removed | `testDraggingDownFromAFullscreenPanelOnlyRestoresTheSheet` | 65 |

- The panel on the fixed build (the acceptance UI test, temporary and not
  committed; light, iPhone 15 simulator, WebBridgeKit 1.5.8 — the pin on
  `main` at the time — site unchanged):

  | Step | Pre-fix (main `8d5489a`) | Fixed build |
  |---|---|---|
  | the page asks for fullscreen | header gone, **status bar still on** | header gone, **no status bar** |
  | a fresh sheet dragged down from its header to the bottom of the screen | panel still at 80% — `closed the panel: false` | panel gone, the interface page is back — `closed the panel: true` |

  Screenshots under `/Users/xuyingzhou/Project/study-ios/Drel-examples-1/build/reports/post-deploy/`:
  `dark-*` for the pre-fix run, `after-fix-183/` for the fixed build.
- **One step of that UI run is not evidence either way**: a fast synthetic
  fling on the header of a fullscreen panel (header brought back first)
  did not move the panel on the fixed build, while the same gesture did on
  the pre-fix build. It looks like the synthetic gesture's sampling while
  the simulator was shared with a CI run; the PR said it was being re-run
  with a slow drag and the result would be added as a comment.
- Pages: `node --test tools/test-drel-lab-examples.mjs` 64/64;
  `node --test tools/test-drel-lab-page.mjs` 30/30; site build and
  `verify-drel-site.py` pass. The new page checks fail against the old
  pages (9 × "does not keep the top 56px", plus "shares the floating
  button's row / see-through").
- Gates: `verify-project-generated.sh`, `verify-drel-v2-action-policy.sh`,
  architecture-lint, design-lint, `git diff --check` pass; swiftlint adds
  nothing on the changed files.
- **Not verified**: real device — the drag thresholds (120 pt / 1400 pt/s)
  were not tuned on a finger. The 60 px top padding is checked by CSS and
  by the page script; it has not been looked at in the rendered pages in
  the 80% panel (the site deploy `e95efeb8` that carries it came after).

## WebBridgeKit 1.5.8 — `haptic` and `vibrate` read their arguments — Scope `Bridge`

- Through the bridge both handlers read `style` / `duration` from the
  top-level body, while `callNative` delivers them under `params`: every
  call ran a medium impact and a single default pulse, whatever the page
  asked for (framework #32 `53d52c6`, Release 1.5.8). Found while pinning
  the example pages to framework `9c9572f`.
- 1.5.8 reads both shapes, reads `duration` as whole milliseconds from an
  `NSNumber` or `Int`, caps it at 10 000 ms, and reports the duration that
  ran. `HandlerMetaRegistry` declares haptic's `style` (with `selection`)
  and vibrate's `duration` in milliseconds.
- Drel #99 `e0e38de`: `framework-revision.txt` `9c9572f` → `53d52c6`
  (`Podfile.lock` follows), the lab's bluetooth icon is `bluetooth` (it
  borrowed `wifi`), the vibrate output row states the cap, and the bundled
  test page sends haptic `style` instead of the `type` the handler never
  read. Build 183 then moves the pin on to 1.5.9 (`5170e09`), which
  contains 1.5.8 — see the next section.
- Guard: `SDKLabHapticVibrateGateTests` (4 cases) drives the real
  `WebJavaScriptBridge` with the lab page's address —
  `params: { style: 'heavy' }` must answer `data.style == "heavy"`,
  `params: { duration: 3000 }` must answer `3000`.
- Evidence (simulator `Drel FW158`, iPhone 16 Pro / iOS 27.2, Debug): on
  the rebased tree 13 SDKLab classes, 82 tests, 0 failures. Known-bad
  (framework back at 1.5.7): exit 65, `Executed 23 tests, with 3 failures`
  — the two bridge cases answer `medium` and `1000`, and the glyph is
  missing. Framework side: 114 tests across the four affected groups pass;
  reverting the fix turns 34 of them red.
- **Not verified**: the feel and the real pulse timing (the Simulator has
  no Taptic Engine; the tests read the receipt).

## WebBridgeKit 1.5.9 — `captureScreenshot` returns the picture at native pixels — Scope `Bridge`

- Framework #33 `5170e09`, [Release 1.5.9](https://github.com/dyyz1993/WebBridgeKit-Framework/releases/tag/1.5.9).
  `captureScreenshot` returned nine times the area on a 3× screen.
  `WKSnapshotConfiguration.snapshotWidth` is in points and WebKit renders
  the snapshot at the view's backing scale, but `snapshotPixelSize` handed
  it the view's bounds already multiplied by `UIScreen.main.scale` — the
  scale was applied twice.
- Measured on an iPhone 15 simulator (3×):

  | WebView | Returned before | Now |
  |---|---|---|
  | 80% panel, 393×600 pt | 3537×5400 — 19 MP, 566 KB lossless WebP, about 8.8 s to reach the page | 1179×1800 |
  | SDK Lab card, 329×200 pt | 2961×1800 | 987×600 |

  A 19 MP `UIImage` is held twice during annotation and encoding.
- Fix, `Sources/Handlers/Media/WebCaptureHandler.swift`:
  `snapshotPointSize(viewSize:scale:maxDimension:)` (was `snapshotPixelSize`)
  gives WebKit the view's **own points**; the native snapshot is
  `bounds × scale` pixels. `maxDimension` is still a pixel cap: when the
  native size exceeds it the points shrink, computed in whole pixels first
  and divided back by the scale, so the longest side that comes back never
  exceeds the cap (393×852 pt at 3× capped at 1920 → 295×640 pt →
  885×1920 px); a cap the native size already fits changes nothing.
  Unchanged: the capture rect (`webView.bounds`), the `afterScreenUpdates`
  flag, and the receipt's `width` / `height`, still read off the encoded
  image. The function is renamed because the old name promised pixels while
  the value must be points; nothing in Drel or AppTemplate called it
  (`rg` over Drel: no caller). `docs/api/capture-screenshot-v1.md` (内存
  section) now states the unit and the cap.
- Drel takes the pin: `framework-revision.txt` `53d52c6` → `5170e09`;
  `Podfile.lock` 1.5.8 → 1.5.9. No Drel source changes.
- Tests, `Tests/HandlerTests/WebCaptureTests.swift` — `WebCaptureTests`
  goes from 18 to 24 cases. New: the view's own points at 3× (393×600 pt and
  329×200 pt come back as 1179×1800 and 987×600); a view smaller than the
  cap is left alone; the cap in whole pixels; the longest side never
  exceeds the cap (5 views × 2 scales × 3 caps); through the handler's
  snapshot seam a 329×200 pt view is asked for 329×200; the cap arrives
  already converted; and **WebKit itself** — a real `WKWebView` asked for
  120×60 pt returns an image of 360×180 px, not 1080×540 (skips when the
  view is not Retina or WebKit cannot snapshot in this host).
- Evidence (Xcode 27.2, private simulator `WBK Capture`, iPhone 15 / iOS
  27.2, on the PR's head `30c8ff6`): good run `Executed 24 tests, with 0
  failures (0 unexpected)` — xcresult 24 total, 24 passed, **skipped 0**, so
  the WebKit case ran. Known-bad — the scale applied before the size
  reaches WebKit again: exit 65, `Executed 24 tests, with 86 failures
  (0 unexpected)` — 18 passed, 6 failed, the six new size cases. Handler
  restored and compared byte for byte.
- **Not verified**: no device and no end-to-end timing — "about 8.8 s → ?"
  on a phone is not measured. Only `WebCaptureTests` was run, not the rest
  of `HandlerTests-Part1`. The WebKit case reads the view's
  `traitCollection.displayScale` where production sizes from
  `UIScreen.main.scale`; they agree for a view on the device's main screen.
- **Built afterwards**: Drel was not compiled against 1.5.9 while this
  section was written (machine load); the only symbol 1.5.9 renamed has no
  caller in Drel. The archive did prove it — see [Shipped](#shipped).

## Internal

- Stale-project gate (Drel #94 `4fc6140`). `Drel.xcodeproj/` and `Pods/`
  are generated and ignored, so nothing noticed when they drifted; build
  182 archived the old project. `tools/verify-project-generated.sh` now
  fails before a build or an archive when the project is missing, has no
  CocoaPods manifest-lock phase, has `Pods/Manifest.lock` ≠ `Podfile.lock`,
  or when a Sources phase and `project.yml` disagree in either direction.
  `tools/test-verify-project-generated.sh` proves 26 cases. Wired into
  `tools/publish-drel-testflight.sh`, `tools/run-release-gate.sh` and CI.
- CI lint reads the CI simulator's crash logs, not any booted one's (Drel
  #95 `2330802`): `tools/ci-lint.sh` resolves `Drel iPhone CI` by name and
  falls back to `booted` only when it is not registered.
- CI simulator jobs shut down only `Drel iPhone CI`
  (`tools/ci-simulator.sh udid` / `shutdown`; #98), replacing six
  `simctl shutdown all` calls; the smoke job's timeout is 60 minutes.
- Release-identity gate sees `bluetooth` (Drel #103 `b836a79`, merged as
  `6d96811`). The gate
  parsed the allowlist from `nativeActionAllowlist?.insert` / `formUnion`
  lines only, so it did not see the action the bluetooth helper adds, and
  `CLAIM_ACTIONS` had no bluetooth entry: the What's New could not state
  Bluetooth without a false `[claims]` failure, and the gate never asked
  the review notes to describe it — main's notes did not, and the gate was
  green. Now the helper file is read with the same `#if` walk, and its
  action counts only when the shipped configuration compiles it, the
  compiled AppDelegate branch calls `allowlistIfEnabled()`, and the call
  comes after the allowlist assignment. A flag that is on while the call
  is missing or too early is reported as `[allowlist]`; `CLAIM_ACTIONS`
  maps bluetooth, so the public copy may describe it once the build offers
  it. Bad samples on the real tree are under Verification.

## Website

- Live on drel.app. As the release train reported it: deployment
  `9e021f05` (from `fc5a288`) brought lab page 2.3.0, `preconditions.json`
  and the example pages; deployment `95405395` (from `db714af`) brought
  lab page 2.3.1; deployment `eec2901a` (from `8d5489a`) the 找不同 page's
  fix and the「标注：开」toggle; deployment `e95efeb8` (from `20d2cb9`) the
  nine example pages' 60 px top clearance and `immersive-reading`'s status
  line. Checked from this machine with `curl` — about 22:30 CST:
  `/lab/v1/` 200 with `PAGE_VERSION = '2.3.0'`, `/lab/v1/preconditions.json`
  200 with 23 interfaces, all seven new example pages 200 under
  `/lab/examples/<id>/v1/`; 23:02 CST: `/lab/v1/` 200 with
  `PAGE_VERSION = '2.3.1'`, `preconditions.json` and two of the example
  pages 200 again; 2026-12-07 02:09 CST: `/lab/v1/` 200 with
  `PAGE_VERSION = '2.3.1'`, `preconditions.json` and the `spot-the-bug`,
  `immersive-reading` and `where-am-i` pages 200, `immersive-reading`
  carrying the 60 px top padding. The deployment ids were not re-read
  here.
- The 182 CORS preflight fix is live as well: `OPTIONS /push` from
  `https://drel.app` answers 204 with `access-control-allow-origin:
  https://drel.app` (route-level check at about 22:40 CST). Which Worker
  commit is deployed was not read here.

## Verification

### Pass 2 — 2026-12-07, `20d2cb9` with the WebBridgeKit 1.5.9 pin

In the same worktree, on a new branch from `20d2cb9` (main after #104 and
#105), 02:07–02:20 CST. Static checks only again: load 16–85 (12 cores),
about 20 GB of swap in use.

- `framework-revision.txt` `53d52c6…` → `5170e096cedf2cd686d074b7a4b4cb66b433a53b`.
  The sibling framework checkout is at that commit (branch `main`, clean;
  tag `1.5.9` points at it).
- `xcodegen generate` exit 0; `pod install` exit 0 — `Installing
  WebBridgeKit 1.5.9 (was 1.5.8)`, 15 pods. `Podfile.lock`: `WebBridgeKit
  (1.5.9)`, `WebBridgeKit/Capture (1.5.9)`, spec checksum `f60538d3…` →
  `02ba0c42…`.
- `bash tools/verify-project-generated.sh` PASS — 357 `.swift` files in the
  Sources phases of 4 targets, Pods manifest in sync (one more than pass 1:
  #104's `SDKLabBridgeHostBlobTests`).
- `node --test tools/test-drel-lab-page.mjs` 30 tests, 30 pass;
  `node --test tools/test-drel-lab-examples.mjs` 64 tests, 64 pass.
- `DREL_SKIP_DIAGRAMS=1 bash tools/build-drel-site.sh` exit 0 and
  `python3 tools/verify-drel-site.py --dir build/drel-site-staging` —
  `Summary: all checks passed.` (10 SDK Lab pages, 68 lab preconditions).
  `build-drel-lab-preconditions.py --check`: 23 interfaces, 21 with
  preconditions, 0 stale; `build-drel-skills-index.mjs --check`: current.
- `python3 tools/verify-release-notes.py` — `Summary: all checks passed.`
  (13 release directories).
- `python3 tools/verify-release-identity.py --marketing 1.5.9 --build 183` —
  `Summary: all checks passed.` on the committed tree; the allowlist it
  prints is the same 14 actions as in pass 1, with no `[claims]`,
  `[review]` or `[allowlist]` failure.
- `verify-docs-links.py`, `verify-repo-hygiene.py`,
  `verify-drel-developer-docs.py`, `verify-deliverable-boundaries.sh`
  (7 passed), `verify-drel-v2-action-policy.sh`,
  `test-verify-release-identity.py` (12 cases) and `git diff --check` —
  all pass.
- **Not built in this pass**: Drel was not compiled against 1.5.9 here. The
  archive, later the same night, is the first build on the pin — see
  [Shipped](#shipped).

### Pass 1 — 2026-12-06, `fc5a288` → `397e8ef` → `db714af`

What the release train ran itself, in the release worktree
(`Drel-183-release`), 22:26–23:05 CST: first on `fc5a288`, then again
after each rebase. Static checks only: no build and no simulator, because
the machine was at load 13–60 and briefly above 500 (12 cores) with
19.7–23.5 GB of swap in use.

- `xcodegen generate` exit 0, `pod install` exit 0 (framework checkout
  `53d52c6`, 15 pods), `bash tools/verify-project-generated.sh` PASS — 356
  `.swift` files in the Sources phases of 4 targets, Pods manifest in sync.
- `python3 tools/verify-release-notes.py` — `Summary: all checks passed.`
- `python3 tools/verify-release-identity.py --marketing 1.5.9 --build 183` —
  the allowlist it prints is `addToHomeScreen, audioLevel, bluetooth,
  captureScreenshot, clipboard, fullscreen, getCapabilities, getLocation,
  haptic, pickImage, pickVideo, sensors, share, vibrate`, with no
  `[claims]` or `[review]` failure; `Summary: all checks passed.` on the
  committed tree. Before this PR's gate fix the same command on `fc5a288`
  was green too — with `bluetooth` missing from the allowlist it printed
  and absent from the review notes.
- `verify-docs-links.py` (202 files, 322 links), `verify-repo-hygiene.py`,
  `verify-drel-developer-docs.py`, `verify-deliverable-boundaries.sh`
  (7 passed), `verify-drel-v2-action-policy.sh` and `git diff --check` —
  all pass.
- `DREL_SKIP_DIAGRAMS=1 bash tools/build-drel-site.sh` (10 lab pages) and
  `python3 tools/verify-drel-site.py --dir build/drel-site-staging` (10 SDK
  Lab pages, 68 lab preconditions) — `Summary: all checks passed.` The
  staging output was removed afterwards.
- On `db714af`: `node --test tools/test-drel-lab-page.mjs` 30 tests, 30
  pass; `node --test tools/test-drel-lab-examples.mjs` 62 tests, 62 pass;
  `build-drel-lab-preconditions.py --check` (23 interfaces, 21 with
  preconditions; 0 stale); `build-drel-skills-index.mjs --check` (current).
- Release-identity gate, bad samples on the real tree. Each source was
  restored and compared byte for byte; SHA-256 before and after:
  `AppDelegate.swift` `856e9f7e…7206`, `DrelBluetoothAction.swift`
  `3469ae97…9416`.

  | Mutation | `verify-release-identity.py --marketing 1.5.9 --build 183` |
  |---|---|
  | The `DrelBluetoothAction.allowlistIfEnabled()` line commented out in `AppDelegate.swift` | exit 1. `[allowlist] bluetooth compiles into DrelBluetoothAction for this configuration, but the AppDelegate branch that ships never calls allowlistIfEnabled(), so the Store build does not offer bluetooth.` Plus two `[claims]` failures — the What's New bullets that mention 蓝牙. The allowlist it prints has no `bluetooth`. |
  | That call moved above the allowlist assignment | exit 1. `[allowlist] … allowlistIfEnabled() is called at AppDelegate.swift:98, before the allowlist assignment at line 99, so the insert is overwritten and the Store build does not offer bluetooth.` Plus the two `[claims]` failures. |
  | `insert("bluetooth")` removed from `DrelBluetoothAction.swift` | exit 1 on the two `[claims]` failures (the flag is no longer visible to this gate). Independently, `tools/verify-drel-v2-action-policy.sh` exit 1: `FAIL: bluetooth allowlist insert missing`. |

- `python3 tools/test-verify-release-identity.py` (new; not wired into CI):
  12 cases on Swift snippets — PASS, exit 0. Known-bad: the gate with its
  ordering check disabled → 1 case red, exit 1; the gate counting the
  helper without looking at the call site → 2 cases red, exit 1. The gate
  was restored and compared byte for byte.
- Tag mode is unchanged for a build that predates the helper:
  `--marketing 1.5.9 --build 182` judges `v1.5.9+182`'s own `project.yml`
  and `AppDelegate.swift` and does not require `bluetooth`.
- **CI has no complete run for this content.** Run 47660305020 for
  `fc5a288`: `📋 Repository Conventions` success; every other job,
  including `Drel Smoke Tests` (which runs `SDKLabExperienceTests`), was
  cancelled at 22:54 CST by the merge of #101. The run for `397e8ef`
  (47663624575) was cancelled at 23:00 CST by the merge of #102 before any
  job started; the runs for `db714af` (47664249703), `6d96811`
  (47664845210) and `8d5489a` (47670997377) are `completed/cancelled` as
  well. The `main` runs for `e964eb4`
  (#98) and `e0e38de` (#99) and the PR checks of #98 / #99 / #100 were
  cancelled or left pending likewise. At 02:09 CST on 2026-12-07 the run
  for `20d2cb9` (47679815775) had `Build`, `SwiftLint`, `📋 Repository
  Conventions` and `🔒 Release Purity` green, and `Drel Smoke Tests`,
  `Drel UI Fidelity Tests` and `🎨 Design System Lint` still queued.
- The archive, signing, the Store archive gate (including its bluetooth
  marker assertion against a real 183 archive), the TestFlight upload and
  the launch check ran afterwards — [Shipped](#shipped). The device pass is
  still open.

## Shipped

Archive, verification and upload of build 183, 2026-12-07 02:16–02:51 CST,
in the release worktree (`Drel-183-release`, detached at `10bfea8` — main
after #106, the commit the annotated tag `v1.5.9+183` points at).

**Machine.** 12 cores. Swap stayed at 19.9–20.1 GB of 21.5 GB and disk at
37–41 GB free throughout; the 1-minute load was 8–50 around the builds —
and 170–190 for a few minutes after the simulator booted, which was the
system's own daemons (`PerfPowerServices`, `colorsync…`, `diskimagesiod`),
not the release train's. The load guard (`high-load-heavy-work`) was
bypassed for the Debug build, the simulator and the archive on the release
coordinator's instruction (`IRON_RULES_BYPASS=1`), with stop thresholds
agreed at swap > 26 GB or disk < 25 GB; neither was reached. Under this
load the build times below are not a baseline.

**Launch survival** (LRN-20261206-007) on a private headless simulator
`Drel 183 Launch` (iPhone 15 / iOS 18.3), created for this and deleted
afterwards:

- Debug simulator build of `10bfea8` — `xcodebuild build -workspace
  Drel.xcworkspace -scheme Drel -configuration Debug -sdk iphonesimulator
  -destination 'generic/platform=iOS Simulator' -derivedDataPath
  /tmp/wbk-dd-183 ARCHS=arm64 CODE_SIGNING_ALLOWED=NO` — 58 s, exit 0. Its
  debug dylib carries `WebCaptureHandler.snapshotPointSize(…)` and no
  `snapshotPixelSize`: Drel compiles and links on WebBridgeKit 1.5.9.
- Plain launch, no arguments: PID 19791, judged by PID — **alive after
  20 s**.
- Home card `pwaHome.sdkLab` → directory → search `audioLevel` → the row
  「麦克风音量、audioLevel、可用」: the detail page (its request / response
  copy buttons, the 使用前须知 notice, the 音量条 example buttons) — the
  same PID **alive after 20 s more**; 3 min 04 s continuous at the end,
  RSS 376 MB. Driven with `idb` inside that simulator; its keyboard is the
  Chinese Pinyin IME, so the typed search had to be committed with the
  keyboard's 确认 key.
- Screenshots `01-after-launch-20s.png`, `02-lab-directory.png`,
  `03-audioLevel-detail.png`, `04-detail-after-20s.png` under
  `/tmp/drel-183-bad/evidence/` on the build machine (not in the
  repository).

**Archive and export.** `WBK_MARKETING_VERSION=1.5.9
WBK_ARCHIVE_SIGNING=project WBK_SKIP_UPLOAD=1 bash
tools/publish-drel-testflight.sh 183` — exit 0, 02:42:19 → 02:45:14.

- Pre-flight gates in the publisher pass: release identity, release notes,
  repository hygiene, framework pin `5170e096…` (the pod's checkout is at
  that commit), generated project (357 `.swift` files).
- Archive `/tmp/drel-1-5-0-build-183-12-07-0242.xcarchive` — 130 MB,
  `** ARCHIVE SUCCEEDED **`, 0 errors, 51 warnings of the usual kinds
  (deprecated `UIButton` properties, main-actor isolation, unused
  variables, `libtool` "no symbols"). The publisher's archive contract
  check passes.
- Export `/tmp/drel-183-export-12-07-0242/Drel.ipa` —
  `** EXPORT SUCCEEDED **`, no `errSecInternalComponent`. The publisher's
  distribution contract check passes.

**Signing.** `~/.agents/tools/verify-signing.sh` ran before and after the
build through a `SIGNING_PROFILES` override (the central table has no Drel
entry; the override holds public identifiers only): the identity
`A3C0DCDF6570C81A052C8A4BD0A7795382E0055E`, "Apple Distribution: xu
yingzhou (B45VZCNYU3)", is present both times (exit 0). After the export:
`PASS drel-ios` and `PASS drel-nse` — `codesign --verify --deep --strict`,
identifier, team and leaf-certificate match, the embedded certificate's
SHA-1, and the designated requirement.

**Artifact** (the unzipped export, checked with the static-verification
recipe of the signing account notes):

- `Drel.app` — `com.webbridgekit.superapp`, **1.5.9 (183)**, min iOS 15.0,
  arm64 (main binary 22,977,616 bytes, no debug dylib), Team `B45VZCNYU3`,
  Authority "Apple Distribution: xu yingzhou (B45VZCNYU3)". Embedded
  profile `WebBridgeKit App Store` (uuid `93acc546…`, expires 2027-08-20,
  `get-task-allow` false, `aps-environment` production, no
  `ProvisionedDevices`); its one developer certificate is `A3C0DCDF…`.
  Signed entitlements: app group `group.com.webbridgekit.superapp`,
  `applinks:drel.app`, communication and time-sensitive notifications,
  `beta-reports-active`.
- `PlugIns/NotificationServiceExtension.appex` —
  `com.webbridgekit.superapp.nse`, 1.5.9 (183), profile
  `WebBridgeKit NSE App Store` (uuid `909eb7ec…`, expires 2027-08-20), the
  same certificate; entitlements: the app group, `get-task-allow` false.
- Markers in the shipped binary: `drel.action.bluetooth.allowlisted` (the
  build ≥ 183 assertion), `drel.action.audioLevel.allowlisted`,
  `drel.action.pickImage.allowlisted`, `captureScreenshot`, `/lab/v1/`.
- `Drel.app.dSYM` contains `snapshotPointSize` and not `snapshotPixelSize`:
  the shipped build is on WebBridgeKit 1.5.9.
- `tools/verify-drel-v2-store-archive.sh`, run again by hand on the archive
  and on the exported app (distribution mode, expected build 183): `PASS:
  signed Drel 1.5.9 (183) distribution app identity, privacy strings, and
  fixture boundary verified.` — exit 0 both times, the privacy-surface
  check included.
- IPA `/tmp/drel-183-export-12-07-0242/Drel.ipa` — 25,360,075 bytes,
  SHA-256 `834060e302139806a2399ca923f4df59e005f60fd9257a83b2f2e9028a2987d4`.

**TestFlight.** `asc builds upload --app 6802806992 --ipa … --test-notes …
--locale en-US --wait` — exit 0, 02:47:45 → 02:49:58.

- Build id `db0430e2-c873-4ce2-9ec3-f1a69e0797dd`: version 183 of 1.5.9
  (iOS), read back from the API after the upload — `processingState`
  **VALID**, uploaded 2026-12-07 02:48:42 CST, expires 2027-03-06,
  `internalBuildState` `IN_BETA_TESTING`, `externalBuildState`
  `READY_FOR_BETA_SUBMISSION`, min OS 15.0.
- The en-US What to Test note on the build (the zh-Hans one is empty):

  > Drel 1.5.9 (183) — what to test. No device check was done before this
  > upload, so these are the first device checks.
  > • SDK 体验室 → 蓝牙: tap 扫描附近设备 and allow the iOS Bluetooth
  > prompt. The card shows the adapter state and, with Bluetooth on, the
  > nearby devices by signal strength. It only scans: no connection, no
  > pairing. Leave the card and come back — the scan has stopped.
  > • SDK 体验室 → 截图标注 and 选择图片: the picture preview shows in the
  > card (it was a blank grey box).
  > • SDK 体验室 → any entry: the yellow 使用前须知 notice says what has
  > to be true first. In an entry that has an example app, tap 半屏体验:
  > the panel opens at 80%, drag it down from its header to close it, push
  > it up for full screen (the status bar goes away with the header).
  > • Example 找不同: take the screenshot, circle the mistakes, send — the
  > picture comes back into the page.
  > • captureScreenshot from a web app: the picture now comes back at the
  > screen's native pixel size (1179×1800 for a 393×600 pt panel on a 3×
  > device; it used to be 3537×5400). Check that it reaches the page
  > quickly and that memory stays reasonable.
  > • haptic / vibrate called with style / duration run as requested
  > (before: always a medium impact and one default pulse).

**Tag.** `v1.5.9+183`, annotated, on `10bfea8`, pushed 02:51 CST. The
release-identity gate judged against the tag passes.

**CI at shipping time.** The `main` run for `20d2cb9` (47679815775) has
`Build`, `SwiftLint`, `📋 Repository Conventions` and `🔒 Release Purity`
green; its `Drel Smoke Tests`, `Drel UI Fidelity Tests` and `🎨 Design System
Lint` were cancelled. The `10bfea8` run (47684119967) was cancelled to free
the machine for the archive. **There is still no complete
`SDKLabExperienceTests` run on record.**

**Pushing the tag started the repository's `Build IPA` workflow**
(`build-ipa.yml`, run 47687775868, on this machine's runner). It unlocked
the runner's keychain and archived and exported 183 a second time — a
second archive and IPA under `/tmp`, six minutes after the first — and
would have uploaded it again; the release coordinator cancelled it in the
upload step. App Store Connect holds exactly one build 183, the one
recorded above. The shipped IPA is `/tmp/drel-183-export-12-07-0242/`;
the second set (`/tmp/drel-1-5-0-build-183-12-07-0251.xcarchive`,
`/tmp/drel-183-export-12-07-0251/`, 25,360,750 bytes) was never uploaded
and is not the shipped build.

**Still not verified.** Everything that needs a device: the build has had
no device check. The list is the What to Test note above.
