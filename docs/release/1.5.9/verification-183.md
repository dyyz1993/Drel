# Drel 1.5.9 verification record (build 183)

Build 183 = build 182 with the SDK Lab finished as the place where every
interface can be tried: `bluetooth` is open, every interface states its
preconditions, seven interfaces that had no example app have one, and a UI
test walks all 23. WebBridgeKit 1.5.8 (`53d52c6`).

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
  `webBridgeKitFullscreenChanged` (header and status bar away, one edge
  control to bring them back, the detent remembered).
- Gate: `node --test tools/test-drel-lab-examples.mjs` (new, CI
  `repo-conventions`) 62 tests — registry ↔ disk ↔ catalogue in both
  directions, each page's baseline and its notice line by line against
  `preconditions.json`, then the behaviour of each page in a fake DOM driven
  by the framework's own bridge script. Bad samples: deleting a page,
  adding an unregistered one, dropping one from the registry → exit 1 with
  9 / 3 / 8 failures. `DrelTests/SDKLabExampleAppsTests` 7/7 and
  `DrelTests/DrelHostPageFullscreenTests` 10/10; on the rebased tree the
  four suites together 40/40.
- **Not verified**: the layout and dark mode of the seven pages, the
  panel's fullscreen switch, a real picture drawn from `wbk-blob`, and the
  haptic styles feeling different — none of that was looked at on a
  simulator or a device; `SDKLabNavigationTests` was not re-run after the
  rebase.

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
  read.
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
- Release-identity gate sees `bluetooth` (this record's PR). The gate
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
  lab page 2.3.1. Checked from this machine with `curl` — about 22:30 CST:
  `/lab/v1/` 200 with `PAGE_VERSION = '2.3.0'`, `/lab/v1/preconditions.json`
  200 with 23 interfaces, all seven new example pages 200 under
  `/lab/examples/<id>/v1/`; 23:02 CST: `/lab/v1/` 200 with
  `PAGE_VERSION = '2.3.1'`, `preconditions.json` and two of the example
  pages 200 again. The deployment ids were not re-read here.
- The 182 CORS preflight fix is live as well: `OPTIONS /push` from
  `https://drel.app` answers 204 with `access-control-allow-origin:
  https://drel.app` (route-level check at about 22:40 CST). Which Worker
  commit is deployed was not read here.

## Verification

What the release train ran itself, in the release worktree
(`Drel-183-release`), 2026-12-06 22:26–23:05 CST: first on `fc5a288`, then
again after each rebase — onto `397e8ef` (main after #101) and onto
`db714af` (main after #102). Static checks only: no build and no simulator,
because the machine was at load 13–60 and briefly above 500 (12 cores) with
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
  job started. The `main` runs for `e964eb4` (#98) and `e0e38de` (#99) and
  the PR checks of #98 / #99 / #100 were cancelled or left pending the
  same way. At 23:03 CST the run for `db714af` (47664249703) was queued,
  none of its jobs started.
- **Not verified in this train yet**: everything that needs a build or a
  device — the archive, signing, the Store archive gate (including its new
  bluetooth marker assertion against a real 183 archive), the TestFlight
  upload and the launch check. They are recorded here when they run.
