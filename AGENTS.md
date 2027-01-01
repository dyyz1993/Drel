# WebBridgeKit Project

> **生产入口提醒（2026-11-08 起）**：官方 `api.drel.app` 由
> `infra/cloudflare/drel-api-proxy/` 的 Cloudflare Worker 全量承载。
> Swift relay / `Server/Sources/WebBridgeServer` 已于 2026-11-28 删除，不是官方
> 生产入口，也不是官方 API 的修改入口。不要恢复或部署 Swift relay；自托管统一
> 使用 `Server/native/` 的 Go 实现。历史退役记录见
> `docs/legacy/swift-relay-decommission.md`。

## Deliverable Boundaries

This repository ships three distinct deliverables. Keep their responsibilities
separate in source, documentation, and verification:

- `Sources/` is the reusable WebBridgeKit SDK. It owns generic runtime models,
  protocols, services, security, routing, cache, message, and Bridge behavior.
- `AppTemplate/` is a safe minimal starter for developers building another host
  app. It may demonstrate stable public SDK APIs, but it must not copy SuperApp
  product screens, contain credentials, auto-start local servers, or expose a
  showcase-heavy primary navigation.
- `SuperApp/` is the complete WebBridgeKit product App. It owns end-user
  journeys, product copy, navigation, Inbox, App Center, settings, and the
  official-hosted/self-hosted experience.
- `infra/cloudflare/drel-api-proxy/` owns the official hosted API.
  `Server/native/` is the supported self-hosted Go relay, `Server/node/` is a
  legacy local admin surface. The former Swift implementation was removed on
  2026-11-28. `docs/api/` owns the portable contracts, and
  AppTemplate is not the self-hosted client.

Before adding a reusable feature, prove the contract in `Sources/` or the
official Worker, then complete the product journey in `SuperApp/`. Update AppTemplate only after
the public API is stable and only with the minimum integration example. Run
`bash tools/verify-deliverable-boundaries.sh` after boundary-related changes,
`bash tools/run-template-gate.sh` for AppTemplate, and keep the SuperApp release
gate independent.

## Open Gateway Configuration

WebBridgeKit is an open-source HTML app runtime. Users must be able to add or
switch a compatible gateway without rebuilding the app. The host app must offer
both QR-code import and paste-based import for gateway configuration.

- The portable onboarding payload is a JSON document or `webbridgekit://gateway`
  URL containing the gateway base URL, health endpoint, manifest endpoint,
  display name, and production Ed25519 public-key identifier plus public key.
  Never put APNs device tokens, API secrets, or private keys in a QR payload.
- Validate every imported endpoint before saving it. Production gateways require
  exact HTTPS origins; local HTTP endpoints are development-only and must never
  be silently accepted in a release build.
- Fetch and validate the health endpoint and every returned HTML app manifest,
  then show a native confirmation screen. Persist and activate the gateway only
  after the user confirms the successful validation report.
- Store gateway settings separately from per-HTML-app manifests and permission
  grants. Changing a gateway must not carry over trust or capability grants to a
  different app identity.
- Show the imported host and endpoints for explicit user confirmation. Users can
  edit, switch, or remove a configured gateway at any time.
- Verify the configured gateway locally first. Deploy to the configured legacy backend only after the
  server exposes the generic gateway contract and local/simulator regression is
  green.

## Bark Reference Implementation

A local checkout of the open-source Bark app lives at
`/Users/developer/Project/temporary/Bark/Bark/`. WebBridgeKit's
Bark-compatible push surface is modeled on it — when push behavior, sound
handling, or example-UX questions come up, consult this source first instead
of guessing.

Key references:

- `Controller/HomeViewModel.swift` — `previews: [PreviewModel]` defines the
  API example cards (title / description / `queryParameter` / preview image /
  `moreInfo` link) that our capability catalog mirrors.
- `Controller/SoundsViewModel.swift` + `SoundFileStorage` — ringtone
  library: default sounds come from `Bundle.main` caf files; user imports
  land in Library/Sounds (Bark uses its app-group container because it
  keeps a real notification extension; we copy into the main container).
- `Sounds/` — 32 alert tones at the app bundle root (AAC-in-CAF in the
  repo; Apple's originals are Int16 PCM and can be re-extracted from the
  local simulator runtime volume
  `/Library/Developer/CoreSimulator/Volumes/iOS_*/…/RuntimeRoot/System/Library/Audio/UISounds{,/New}`).
  Push sound names are sent extensionless (`sound=alarm`).
- `notificationContentExtension/` — a real content-extension target that
  renders rich banners; ours is still dead code
  (`NotificationServiceExtension/` is not in any target).
- `Bark/Intents/` — Siri shortcut intents for sending pushes.
- `kBarkSoundPrefix` ("bark.sounds.30s", `Common/SharedDefines.swift`) —
  Bark synthesizes 30-second looped versions of each sound so `call=1`
  keeps ringing like a phone call.

## APNs Push Delivery Rules (legacy WebBridgeServer)

Learned the hard way on 2026-08-15: the server answered `{"code":200,"Push sent"}` for weeks
while Apple silently rejected every request. Rules that must not regress:

- **APNs only speaks HTTP/2.** The AsyncHTTPClient version pinned on the legacy backend has no HTTP/2
  support, so `APNsService` sends via `URLSession` (libcurl-backed, negotiates h2 via ALPN).
  Do not "simplify" this back to `HTTPClient` — HTTP/1.1 requests get `403` with no visible
  route error.
- **Provider JWT (ES256) must be cached and reused.** Sign once, cache ~50 minutes (Apple
  honors ≤1h), re-sign only on expiry. Signing per push triggers `429
  TooManyProviderTokenUpdates`; the penalty survives 10 minutes of cooldown and needs
  ~25 minutes of total silence (no pushes, no direct curl) to clear. Debugging curls that
  mint fresh tokens count against the same key.
- **`Push sent (200)` only means the route accepted the request.** Real delivery failures
  print `APNs error: <code>` / `APNs send error:` to stdout, which is block-buffered under
  supervisord — check `/var/log/supervisor/<service>.log` and expect flush delay.
- **Isolating faults:** sign the JWT locally (python + cryptography, ES256 raw r||s) and
  `curl --http2 https://api.sandbox.push.apple.com/3/device/<token>` with the real device
  token. A fake token should return `400 BadDeviceToken` (auth OK); `403` means the
  credentials/JWT are wrong; no response line in the server log means the request never
  left correctly.
- **Device registrations persist** to `Server/data/device-registrations.json` (created on
  first register). Restarting the server is safe; losing the file means every phone must
  re-activate push. 2026-08-19: legacy backend now runs `APNS_ENVIRONMENT=production`
  (supervisord.conf) because the daily-driver phone installed the TestFlight build, whose
  tokens are production-only — sandbox tokens sent to the production endpoint (and vice
  versa) fail with `400 BadDeviceToken`. All 11 stale sandbox tokens were pruned from the
  registrations file (backup `device-registrations.json.bak-sandbox-cleanup`); note two
  supervisord.conf backups (`.wbk-*-backup-*`) still carry the old sandbox value and would
  regress the endpoint if restored. If a dev-signed build is ever reinstalled on a test
  phone, its sandbox token will 400 against production — flip the env or add a per-token
  strategy before mixing fleets again.
- **Named push sounds require `UIBackgroundModes: remote-notification`** (set via
  `INFOPLIST_KEY_UIBackgroundModes` in project.yml, mirroring Bark). Without it,
  background/killed-app delivery silently falls back to the default alert tone for EVERY
  named sound — no error anywhere, Apple returns 200, and the files are fine
  (verified byte-identical to Bark's). Learned 2026-08-16 after exhausting file formats
  (PCM/AAC/IMA4, mono/stereo), payload minimization, and direct-to-Apple curls; a
  minimal payload still failed until the background mode landed, then everything worked.
  (Later refined 2026-08-17: the background mode was necessary but not sufficient —
  the final root cause of the remaining fallbacks was the missing `.caf` extension
  in the sound name; see the tracing table below.)
  Foreground delivery dodges this via `PushAlertSoundPlayer` (AVAudioPlayer), which is
  why foreground tests can pass while system-path sounds are broken.
- Sound files: ship Bark's original `Sounds/*.caf` byte-identical; do NOT transcode —
  hand-transcoded variants (mono IMA4, PCM) failed on device even though `afinfo`
  showed valid formats.
- **Inbox recording semantics (iOS):** a push is stored when it arrives while the app
  is foreground (`willPresent`), when the user taps the banner (`didReceive`), or when
  the app next becomes active after the Notification Service Extension recorded a
  background delivery in the App Group (`pending_messages/`, imported by
  `PendingMessageImporter`). Every path stamps the message with its delivery time —
  `UNNotification.date` on the live paths, the record's `wbkDeliveredAtMs` on replay —
  so a pile-up sorts by when each push arrived, not by the import (2026-12-19; gate:
  `tools/verify-inbox-replay-simulator.sh`). Design UI tests accordingly: return the
  app to the foreground before the push is expected to land. The simulator does not
  launch the Notification Service Extension for `simctl push` (verified 2026-12-19:
  three `mutable-content` pushes, zero extension log lines), so the extension's own
  record is only observable on a physical device.
- **China-region iPhones gate every fresh install** behind a「允许使用无线数据」dialog that
  silently kills all app traffic. Real-device UI tests must auto-tap
  「无线局域网与蜂窝网络」(see `RealDevicePushSmokeTests` alert handling); the test runner
  process has its own copy of the same dialog.

### Push Sound Tracing (三层日志追踪规范)

When a push arrives but plays the wrong/default tone, do NOT guess — trace all three
layers and diff against expectation. The notification sound on background/killed-app
delivery is chosen by **SpringBoard** (the app executes zero code), so only system logs
reveal the decision.

**Layer 1 — server send log** (proves what Apple received):

```bash
ssh <ssh-host> "grep -a '\[APNs\] sending' /var/log/supervisor/<service>-error.log | tail -5"
# → "[APNs] sending token=…d06e69 title=X sound=alarm level=nil"
```

**Layer 2 — device arrival & presentation verdict** (USB connection required):

```bash
nohup timeout 60 idevicesyslog > /tmp/syslog.txt 2>/dev/null &
# ...send a push, wait ~10s, then:
grep -a "sirens" /tmp/syslog.txt | grep -a webbridgekit
```

**Layer 3 — the exact file the speaker played**:

```bash
grep -a "soundFileURL" /tmp/syslog.txt | grep -aoE "file://[^;]*caf" | sort -u
```

**Signature lines and what they mean:**

| Log line | Meaning |
|---|---|
| `lights and sirens YES … DID play` | System presented with sound |
| `lights and sirens NO` (rapid pushes) | **Coalescing suppression** — stacked notifications are silenced; clear Notification Center before testing |
| `soundFileURL = file://…/<name>.caf` (container path) | Named sound resolved and played — the goal |
| `soundFileURL = …/ToneLibrary/…Rebound.caf` + `toneIdentifier = "texttone:Rebound"` | Named sound IGNORED; system default text tone played |
| `Falling back to default due missing setting in Preferences` + `correspondingToneIdentifier:((null))` | ToneLibrary could not map the payload sound to a tone and no per-app preference exists → default. On iOS 18.7.3 dev-signed/sandbox builds this fires deterministically for every named sound (2026-08-17 verdict, all formats/payloads/installs exhausted); production-signed apps (App Store Bark) are the control — if they play named tones, TestFlight distribution is the fix. **RESOLVED 2026-08-19: confirmed on a TestFlight (production-signed) build, phone locked, direct-to-Apple curl — SpringBoard played the named alarm tone correctly. Two rules are final: (1) production/TestFlight signing fixes the dev-signature ToneLibrary fallback; (2) the payload sound name must carry the `.caf` extension (`sound=alarm.caf`) — an extensionless `sound=alarm` on the same build and channel still falls back to the default tone. Foreground tests are invalid for this question because `PushAlertSoundPlayer` plays the file in-process.** |

Also useful: `grep -a "Play sound for notification"` shows the full tone/vibration
decision; `topic:()` empty hints the notification was not attributed to the app topic
in ToneLibrary's lookup. `NSLog` from the app does NOT reach `idevicesyslog` reliably —
do not rely on app-side print diagnostics for device-side questions.

## Device Selection Policy (Simulator First)

UI-related development and verification must default to the iOS Simulator:

- **Simulator first, always.** Any work that can be verified in the simulator —
  builds, UI tests, screenshots, visual regression, interactive acceptance,
  cache/manifest/JSBridge flows against local services — must be completed and
  signed off on the simulator before anything else is requested.
- **Real device is the last step, not a shortcut.** Only ask for a physical
  iPhone after every functional item that the simulator can cover has passed
  there, and only for what the simulator genuinely cannot prove (APNs/Bark
  end-to-end delivery, lock-screen/background notification behavior,
  China-region network permission dialogs, phone-specific LAN reachability).
  Never jump to a real device for work the simulator already covers.
- **Sole exception: host resources.** If the Mac lacks free memory or disk
  space to run the simulator reliably (see the 2026-08-10 disk-exhaustion
  crash), free resources first — remove only rebuildable `/tmp/wbk-*`
  DerivedData artifacts — then resume the simulator-first flow instead of
  migrating the work to a real device.

- 真机 PUA 出现 `Timed out while enabling automation mode` 且 8100 拒绝连接时，先检查手机解锁与「设置 → 开发者 → 启用 UI 自动化」，不要反复启动 Runner。
- **XCUITest 里的 App 收不到 `simctl push` 的前台投递**（2026-12-31 再次实证，`verify-drel-activation-simulator.sh` 的注释早已写过）：`xcodebuild test` 每次重装 App，重装后 `simctl push` 只进通知中心、不触发 `willPresent`，UI 测试等 120 秒一条也到不了。要验「通知 → 收件箱 → 详情」，用 DEBUG-only 的启动参数种子钩子（`--seed-stored-content-inbox=<json>`，走 `willPresent` 同一个 `makeMessagePayload`，见 `tools/verify-drel-stored-content-simulator.sh`），别把 `simctl push` 和 `xcodebuild test` 串在一起；测试进程和宿主脚本之间用模拟器剪贴板传标记（测试写 `UIPasteboard`，脚本轮询 `simctl pbpaste`）。两个配套坑：剪贴板在 App 重装后仍在，脚本开跑前必须先清空（`printf '' | xcrun simctl pbcopy <udid>`），否则上一轮留下的标记会在第一轮轮询就把中继停掉；收件箱固定从「未读」分段开始（`inbox.displayMode`，不持久化），消息全读完后未读列表为空，找已读消息前要先点「最近」。

### Automation First, Device Assist Last（自动化自测优先，真机协助兜底）

排查与修复必须按此顺序收敛，不得跳级请求用户真机：

1. **能自动化的全部自动化**：本地/模拟器构建、单元与 UI 测试、`cd Server/native && go test ./...`、
   各 verify 脚本、模拟器安装+启动+`scan-crash-logs.sh`、以及可直连 legacy backend 的服务端
   行为验证（curl 假设备 key + 服务端日志第一层证据）。这些都绿了才进入下一步。
2. **明确列出「只有用户能做」的环节**并说明原因（如 TestFlight 上传需要 App Store Connect
   凭据；APNs 锁屏/后台投递、来电式响铃、China 网络弹窗只能真机验证）。
3. **请求用户真机协助时，必须同时给出**：
   - **操作流程**：逐步的、可照做的步骤（打开哪个页面、点哪张卡、手机处于什么状态）；
   - **预期现象**：每一步应该看到/听到什么（含判定标准，如「应持续响约 30 秒而非一声短响」）；
   - **不达标时的取证方式**：如三层日志追踪规范的具体命令，让用户或下一轮排查有证据可查。
4. 真机结果要回填到 `docs/verification/module-availability-verification.md` 或 AGENTS.md
   对应章节，注明命令、通过/失败数与报告路径。

## Services

Three local services must be running for simulator development and local regression testing:

| Service | Port | URL | Description |
|---------|------|-----|-------------|
| Backend (Go) | 8080 | http://localhost:8080 | Server/native Go relay and gateway: /health /push /api/v1/gateway /api/v1/html-apps |
| Test HTTP | 8081 | http://localhost:8081 | Static file server for cache testing (project root + test_resources/) |
| Prototype | 8083 | http://localhost:8083 | HTML prototype (index.html, v2-current-implementation.html) |

### Environment Selection Rule

Do **not** use one URL for every workflow. Pick the endpoint by device and evidence type:

- **Simulator/local regression**: start `scripts/services.sh` and use `localhost` (`:8080`, `:8081`, `:8083`).
- **Physical iPhone / Bark / public backend verification**: use `https://gateway.example.invalid:8443`.
- **Physical iPhone cache and JSBridge fixture pages**: use `https://assets.example.invalid:8443/test_resources/`.
- **HTML prototype comparison**: use local `http://localhost:8083` unless a specific public prototype deployment is being verified.

Quick rule:

- If the app is installed on the user's physical iPhone, prefer the public legacy URLs because the phone cannot reliably reach agent-local `localhost`.
- If the app is running in Simulator, CI, or local Xcode regression, keep using `scripts/services.sh` and the three local ports because tests depend on deterministic local fixtures and logs.
- If the task says "Bark", "real push", "public server", "phone", or "legacy backend", run the legacy verification scripts instead of only checking local services.

### Public legacy Backend

Do **not** replace the local services above with the public URL. They serve different verification scopes.

### Server Version First（排查第一步）

legacy backend 是手工 rsync 的源码部署（`<remote-root>` 无 git remote），「服务器没更新」曾多次
造成假差异排查（2026-08-20：撤回/清角标卡 400、passive 带铃声，都是手机测到旧服务端代码）。
规则：

- 服务端在 `/health` 暴露 `version` 字段，来源 `Server/native/main.go`
  的 `serverVersion`。**每次向自托管 Go 服务端部署行为变更后必须 bump 该常量**并记一行变更摘要。
- **排查任何「前端/手机行为与服务端代码不一致」的问题时，第一步先核对版本**：
  `curl -k https://gateway.example.invalid:8443/health | grep version`
  版本不对 = 服务端没部署新代码，先部署再复测，不要直接怀疑客户端。
- `tools/verify-legacy-backend.sh` 会断言 `/health` 的 `version` 非空；本地 `curl http://localhost:8080/health`
  同样适用。推送渲染目录页（`test_resources/push-render-catalog.html`）页脚会实时显示服务端版本。
- 客户端修复（NSE、App 侧）与服务端修复是两条发布线：服务端部署 ≠ 手机更新。排查时分别核对
  `/health` 版本（服务端线）和 TestFlight 构建时间（客户端线）。

| Environment | URL | Use For | Do Not Use For |
|-------------|-----|---------|----------------|
| Local backend | http://localhost:8080 | Simulator tests, local route debugging, cache/manifest/command regression | Proving public deployment or phone reachability |
| Local test HTTP | http://localhost:8081 | Static fixtures for cache tests and offline/cache HTML validation | Production/Bark route checks |
| Local prototype | http://localhost:8083 | HTML design prototype comparison | Backend/API validation |
| Managed production backend | https://api.drel.app | Real-phone/server config, public `/health`, `/push`, and Worker contract checks | Local fixture tests, prototype viewing, APNs delivery proof by itself |
| Public legacy static fixtures | https://assets.example.invalid:8443/test_resources/ | Real-phone cache/offline/JSBridge demo pages and externally reachable WebView fixtures | Backend, Bark, push, command, or admin route checks |
| Public legacy Node admin console | https://gateway.example.invalid:8443 | Real-phone/browser admin console checks; public `<admin-path>`, `/ws/status`, `/messages`, `/packages` verification | Local source-only admin checks |
| Public tx HTML app gateway | https://legacy-gateway.example.invalid:5801 | Production-style HTTPS gateway import, signed HTML app manifests, and physical-phone gateway reachability | APNs delivery, legacy Bark routes, or static fixture hosting |
| Local Node admin console | http://127.0.0.1:{dynamic-port} | Source-level admin console checks for `<admin-path>`, `/ws/status`, `/messages`, `/packages` | Proving the Node admin console is deployed on public legacy |

Use the public URL when validating the deployed backend or configuring the app on a physical iPhone:

```bash
bash tools/verify-legacy-backend.sh
WBK_LEGACY_BACKEND_URL=https://gateway.example.invalid:8443 bash tools/verify-legacy-backend.sh
bash tools/verify-node-admin-local.sh
curl -k https://gateway.example.invalid:8443/health
curl -k https://assets.example.invalid:8443/test_resources/bridge-hub.html
```

The public backend check is route-level evidence only. It does not prove APNs registration, real Bark delivery, lock-screen/background notification behavior, phone LAN behavior, or process supervision. Deployment host supervision is verified separately on the host running `drel-selfhosted.service`.

`tools/verify-node-admin-local.sh` starts `Server/node/server.js` on a temporary local port and verifies the Node admin console routes locally. Public deployment is separately proven by `tools/verify-legacy-backend.sh`, which checks the `<admin-path>`; deployment host supervision is checked with systemd on that host.

### Management

```bash
bash scripts/services.sh start     # Start all 3 services
bash scripts/services.sh stop      # Stop all services
bash scripts/services.sh restart   # Restart all services
bash scripts/services.sh status    # Show running status
bash scripts/services.sh verify    # Health-check with curl
bash scripts/services.sh logs      # Show recent logs
```

Run `bash scripts/services.sh` without args for full usage.

`services.sh start/restart` uses per-user `launchctl` jobs under `.services/*.plist`, so the services keep running across separate agent shell commands. Use `bash scripts/services.sh stop` when the local verification session is finished.

**IMPORTANT**: Always run `bash scripts/services.sh start` before testing the app in simulator. The local backend is required for simulator push-route, command, manifest, cache, and prototype workflows. Use `tools/verify-legacy-backend.sh` separately for public deployment evidence.

## Build & Run

```bash
xcodebuild build -workspace Drel.xcworkspace -scheme Drel -sdk iphonesimulator -arch arm64 -derivedDataPath /tmp/wbk-dd
```

Install to booted simulator:
```bash
APP=$(find /tmp/wbk-dd -name "Drel.app" -maxdepth 5 | head -1)
xcrun simctl install booted "$APP"
xcrun simctl launch booted com.webbridgekit.superapp
```

## XcodeBuildMCP

- If using XcodeBuildMCP, use the installed XcodeBuildMCP skill before calling XcodeBuildMCP tools.

## Project Generation

- `Drel.xcodeproj/` and `Pods/` are generated and ignored. Treat `project.yml` as the source of truth. Nothing in git notices when they drift: build 182 archived the old project because Swift files added after the last `xcodegen generate` were never referenced by it.
- After changing `project.yml`, run `xcodegen generate && pod install` before any build, device install, or verification gate. Skipping `pod install` after regeneration can make CocoaPods modules such as SnapKit, RxCocoa, RealmSwift, or ZIPFoundation fail to resolve.
- After a merge, rebase, branch switch, or checkout, re-run `xcodegen generate && pod install` whenever `project.yml`, `Podfile` / `Podfile.lock`, or `framework-revision.txt` changed, or whenever source files were added, removed, or renamed. Never carry a generated project across those changes.
- Before building or archiving, run `bash tools/verify-project-generated.sh` (the TestFlight script, the release gate, and CI enforce it). It fails with a `run:` hint when `Drel.xcodeproj/project.pbxproj` is missing, no target carries the CocoaPods `Check Pods Manifest.lock` phase, `Pods/Manifest.lock` differs from `Podfile.lock`, a Sources build phase references a `.swift` that no longer exists on disk, a `.swift` that `project.yml` compiles is referenced by no Sources build phase, or a Sources build phase still compiles a `.swift` that `project.yml` no longer lists. `bash tools/test-verify-project-generated.sh` proves each of those failures turns the gate red.

### Shadow-Source Traps (learned 2026-08-19, cost: a full day)

XcodeGen compiles exactly what `project.yml` target `sources:` globs match.
Files that match NO target are simply ignored — zero warnings, zero errors.
That silence enabled a day-long ghost hunt:

- The **NotificationServiceExtension target compiles the ROOT
  `NotificationServiceExtension/` directory** — not
  `SuperApp/NotificationServiceExtension/`. An earlier session edited the
  SuperApp/ path (a plausible-looking guess), creating a shadow copy that
  never compiled while every build stayed green. The shipped NSE silently
  ran stale code: its keychain-based crypto read failed forever
  ("密钥未在本机配置"), and its bundled call=1 ringtone synthesis was the
  real SpringBoard respring culprit. Root cause found only by forensics,
  not by reading source.

Rules that must not regress:

1. **NSE source of truth is ROOT `NotificationServiceExtension/`.** Never
   create or edit `SuperApp/NotificationServiceExtension/` (deleted
   2026-08-19; do not resurrect it). The same trap previously bit the
   entitlements files (root vs SuperApp copies must stay identical).
2. **"Edited the code but behavior is unchanged" → suspect target
   membership FIRST, before process caches or restarts:**
   `grep '<File>.swift in Sources' WebBridgeKit.xcodeproj/project.pbxproj`
   (0 matches = your edit compiled into nothing).
3. **Verify shipped binaries, not source:** App Store/TestFlight IPAs are
   FairPlay-encrypted (useless for `strings`); use the unencrypted archive
   products instead:
   `strings -a /tmp/wbk-archive/.../PlugIns/*.appex/* | grep <marker>`
   Every NSE change should ship with an ASCII marker string worth grepping.
   A Debug build keeps the extension's code in
   `NotificationServiceExtension.debug.dylib` next to a stub executable —
   grep that file; the stub carries no strings.
   **Marker 必须≥16 字节**（2026-08-20 教训）：Swift 小字符串优化会把 ≤15 字节的
   字面量编码成立即数、不落数据段，`strings` 永远看不到（`wbk.sounds.30s` 14 字节
   在二进制里存在却 0 命中）。此时改查 dSYM 符号：
   `strings -a <dSYM>/.../DWARF/<name> | grep <funcName>`——函数名在 DWARF 里
   保留，`applyLongRingtone`/`loopToDuration` 等符号在场即证明代码进包。
4. The NSE must stay **self-contained** (no `import WebBridgeKit`) —
   importing the framework drags its CocoaPods graph into the extension
   target. Crypto lives inline in `PushCrypto.swift`, mirroring the
   `PushCipher` contract locked by `PushCipherContractTests`.
5. Multi-tier fallbacks (server history, app-group plist) can MASK a dead
   tier for days. When a tier's code is touched, verify THAT tier's
   artifact directly (rule 3), not just the user-visible outcome.

## Project Structure

- `Server/native/` - Go self-hosted relay and gateway
- `Sources/` - WebBridgeKit framework core
- `SuperApp/` - iOS app target
- `SuperApp/Sources/Features/Inbox/` - inbox list and cells in `Views/`, presentation state in `ViewModels/`, group deletion in `Actions/`
- `docs/prototype/` - HTML design prototypes
- `scripts/` - Utility scripts (services.sh, test_server.py)
- `docs/design-tokens.json` - Single source of truth for design tokens

## DEBUG-Only Features (Debug 功能不进 Release 包)

Debug 工具（调试中心、调试面板、Bridge 实验室、Web 缓存调试、Push 调试、协议跳转、
导出诊断、Manifest 缓存用例）必须**编译期裁剪**，不能只隐藏入口。2026-08-20 实证发现
`.debugCenter`/`.deepLinks` 路由与 AppDelegate `runalltests` 未门控，Debug 代码真实
进入了 Release 二进制（不只是元数据残留），已修复并建立以下规则：

1. **文件级 `#if DEBUG`**：DEBUG-only 的视图/VM/控制器整个文件包 `#if DEBUG ... #endif`。
   目前覆盖：`Views/DebugCenter/`、`Views/BridgeLab/`、`Views/WebCache/`、`Views/TokenPush/`、
   `Views/DeepLinks/`、`Views/DiagnosticsView.swift`、`Controllers/Debug/`（6 个）、
   `ManifestCacheDemo.swift`。
2. **路由 case + handler 门控**：`TabBarController` 的 debug case 用 `#if DEBUG` +
   `#else showAppShellInfo(...)` 回退文案（Release 被路由到时给提示而不是静默）；
   `handleXxxAction` 私有 handler 同样包裹（含 `PWAAppCenterViewController.handleTokenPushAction`）。
3. **入口门控**：设置「开发者」分组等入口行 `#if DEBUG`（`SettingsViewModel.swift`）。
4. **验证门**：`bash tools/verify-release-no-debug.sh`（不传参自动构建 Release 并扫描），
   对二进制 `strings` 断言 18 个 marker（类型名 + 页面标题）0 命中；已挂进
   `tools/run-release-gate.sh`（Archive 后扫描真机架构包）。**新增 DEBUG-only 页面时必须
   往脚本 `MARKERS` 数组追加特征串**，否则门形同虚设。
5. **Release 保留的例外**（面向用户而非开发者）：`cacheDashboard`（存储管理）。
   `exportDiagnostics`（DiagnosticsView，已脱敏设计）当前是 DEBUG-only，将来面向用户
   排障时可移出门控——那是产品决策，移动时同步删掉它的 MARKER。

## i18n

- `SuperApp/Resources/zh-Hans.lproj/Localizable.strings` - Chinese (primary)
- `SuperApp/Resources/en.lproj/Localizable.strings` - English
- `Sources/Utils/L10n.swift` - Localization helper with multi-bundle fallback

## Browser Automation CAPTCHA Rule

- When web automation encounters a CAPTCHA slider, image challenge, SMS/login
  verification, or risk-control gate, stop immediately. Do not drag the slider
  or bypass the challenge. Preserve the page state, capture evidence, and ask
  the user to complete it manually; resume only after the user says it is done.

## CI

- **CI runs on GitHub-hosted runners** (the repository is public). `ci.yml` and the two lint workflows use the `xcode-27` arm64 image (Xcode 27.2, iOS 27.x simulators — the toolchain the project is developed against; `macos-26` only carries Xcode 26.x), and the Worker deploy workflow uses `ubuntu-latest`. Nothing in these workflows may depend on a machine the maintainers own: a job that needs a tool installs it, and the framework is fetched at the revision pinned in `framework-revision.txt`.
- `build-ipa.yml` runs on the hosted `xcode-27` image as well (since 2026-12-15): it imports the Apple Distribution certificate from the `BUILD_CERTIFICATE_BASE64` secret into an ephemeral keychain and fetches the active App Store profiles through the App Store Connect API at run time. `workflow_dispatch` has a `signed-dry-run` mode that archives, exports and checks contracts without uploading. The self-hosted `drel-ios` runner is only a fallback (`self-hosted-smoke.yml`).
- `.github/workflows/ci.yml` - 7 jobs (SwiftLint, Build, Smoke Tests, UI Fidelity, Design System Lint, Repository Conventions, Release Purity). Since 2027-01-01 only `📋 Repository Conventions` (Linux) is a required check; the macOS jobs still run and report but no longer block a merge — the merge evidence that replaces them is described under "Git 分支保护（main）" below. Smoke Tests is a matrix: `Drel Smoke Tests` (four suites) and `Drel SDK Lab Experience` (the live lab page and the gateway catalog), both blocking since 2026-12-15.
- A failed attempt in the simulator jobs is retried by running **only what has not passed** (since 2026-12-19): every test case that passed is skipped from the next attempt on, and a test with no pass on record — failed, or never reached because the runner died — runs again. `tools/ci-test-retry.py` reads the passes and merges the per-attempt reports; `python3 tools/test-ci-test-retry.py` pins that nothing is skipped without a recorded pass (it runs in Repository Conventions). Before this, each attempt repeated the whole leg: one flaky test cost a second full run, and two of them ran the job into its timeout. A bundle the watchdog stopped xcodebuild before it was finished has no `Info.plist`: the tool refuses it at once, without asking xcresulttool — which gets 120 s (`XCRESULTTOOL_SECONDS`) on a finished one, because on 2026-12-20 it sat on an unfinished bundle for 18 to 50 minutes before saying so, in every smoke leg the time the next attempt never got — and since 2026-12-25 answers from the attempt's raw xcodebuild log instead (`--log "$RAW"`): xcodebuild prints `Test Case '-[Target.Suite test]' passed (N seconds).` once a case is over and has passed. A failed case, one the log shows started and never finished, a line cut short when the command was stopped, and one of another target are not passes; and as the UI tests' output can reach the log late, the log can name fewer cases than passed, never one that did not. Until then only the bundle was asked: on 2026-12-25 both attempts of run 51721885548 hung, answered nothing, and the third began the suite again and ran out of the step's time. The watchdog keeps the log of a run it stops, so xcpretty's report of that attempt is empty; `--report "$JUNIT"` has the tool write the cases the log names into it, in xcpretty's shape, when the reporter put none there. Do not instead hand the whole log to xcpretty: on 2026-12-25 that made it re-read a build's output for ten minutes on a starved runner and put hundreds of build lines in the job log.
- A test run that gets stuck is stopped early (since 2026-12-20). On the hosted image of 2026-12-16 (`xcode-27-arm64` `20261216.0451.1`) some first attempts never connect to the simulator's device service: xcodebuild logs `unable to connect to "com.apple.instruments.deviceservice.lockdown"` and then sits for about fifty minutes with no test run — which is why every simulator job timed out that day, whatever the commit (an old green run re-run on that image timed out too). And a test that relaunches the app can hang in `Setting up automation session`: on 2026-12-20 the SDK lab leg's first test sat there for 78 minutes after the `audioLevel` interface (a session setup takes 1–3 s on a healthy machine, 98 s on that image). `UIFidelityTests` launches the app in every one of its 19 cases, so each attempt takes nineteen relaunches: over its job logs of 2026-12-19 to 12-25, of ten attempts that reached their tests three hung — at the 9th, 11th and 17th launch — and seven got through all nineteen; no relaunch hung in 108 on 12-19 and 12-20, three did in 52 on 12-25 (counted from the logs, small samples). `tools/ci-xcodebuild-watchdog.sh` wraps each `xcodebuild test` and stops it (exit 124) when it prints nothing for fifteen minutes, or when no test suite has started and that connect error has been in the log for three minutes; a run that keeps printing is left alone, and "no test suite started" on its own only counts after an hour. The margin is that wide because a twenty-minute start budget stopped a run on 2026-12-20 whose tests were two minutes under way: a slow build had taken seventeen, and on that image what the UI tests print reaches the log file minutes late (inferred from the log's own timestamps). The retry takes over on a simulator that is already up. Healthy runs start their tests within 13 minutes of launch and never wait more than two or three minutes on one step. `bash tools/test-ci-xcodebuild-watchdog.sh` pins this (it runs in Repository Conventions). Before blaming a commit for a CI that went red, compare the `Image:` / `Version:` lines at the top of the job logs, and re-run an old green run on today's image with `gh run rerun <run-id>`.
- Read a red run from its jobs, not from a grep of the log (since 2026-12-25). `gh run view <id> --log-failed` echoes each failed step's script inside a `##[group]Run …` block before its `shell:` line, so an `::error::` string there is source text — an error message the script would print — and not something that happened; the ones that happened are the `##[error]` lines after `shell:`, and the job's own `##[error]` line for a step that timed out. Issue #142 read the two `::error::` strings of the UI fidelity steps (the framework-pin check and the simulator pick) as the failure of run 51721885548; both steps had passed, and the job had failed because two attempts hung and the test step ran out of its time. Start from `gh run view <id> --json jobs`: a job with an empty runner name and no log never ran, whatever its script says — on 2026-12-25 three jobs of that run queued for 42 to 71 minutes and were cancelled with the annotation `The job was not acquired by Runner of type hosted even after multiple attempts`, which is a re-run's job, not a fix's.
- Every other simulator call the CI jobs make has a time limit too (since 2026-12-20). `tools/ci-simulator.sh` boots and prepares the simulator in front of each attempt of the smoke legs (`boot`, `prepare`), puts its logging back (`restore-logging`) and shuts it down (`shutdown`); each `simctl` call in them is stopped after `DREL_CI_SIMCTL_SECONDS` (default 300), and `within <seconds> -- command` runs anything else under the same limit — wall-clock time, not loop turns: on a starved runner one `sleep 1` took five seconds, and a 300-second shutdown ran for 27 minutes on 2026-12-20. On 2026-12-20 the lab leg spent about eighty minutes in the boot calls that ran in front of the watchdog — `simctl bootstatus` did not return on that image — and ended at the two-hour limit with one interrupted build and no test. An attempt whose simulator does not come up is a failed attempt: the loop says so and the next one starts. The helper also accepts xcodebuild's `id=` prefix, which simctl rejects: until 2026-12-20 every "Cleanup Simulators" step, and the shutdown the UI fidelity loop made between attempts, did nothing. `bash tools/test-ci-simulator.sh` pins this (it runs in Repository Conventions).
- The smoke legs build before anything boots the simulator, in a step of their own (since 2026-12-26). Until then the preparation step booted the simulator and the build ran inside the first `xcodebuild test`. On main run 51848605275 the two legs were placed eight times, on eight runners, and not one ran a test. Six placements kept their job logs, and all six show the same thing: xcodebuild went silent within ten minutes of the build, the watchdog stopped it, and from there `simctl shutdown` and `simctl boot` did not finish in 300 s and every later step ran into its limit. The other two — the lab leg's second and third — lost their logs to `The hosted runner lost communication with the server` while the test step ran, which holds the build: consistent with the six, not proof. UI Fidelity's build, which runs before xcodebuild boots anything, got through on runners of the same runs. That the running simulator takes the memory the build needs is the inference — nothing of a runner's inside is visible. Now `Build for testing (no simulator up)` runs `xcodebuild build-for-testing` under the watchdog — a build the watchdog stops is built once more, one that fails on its own ends the step — its log is uploaded at once, and every attempt then calls `prepare` and runs `test-without-building`. The build is a step because a step's conclusion and duration are still there when the job's log is lost: on 2026-12-26 two runs with the build inside the test step ended in `The hosted runner lost communication with the server` and left nothing to say whether it had got through. **A test step's duration, or its being in progress, says nothing about what ran inside it** — it holds three attempts and the simulator calls, and the watchdog stops single xcodebuild commands, not the step: read the `attempt N/3` lines and the watchdog's, or make what you want to observe a step. Measured on the hosted image on 2026-12-26 (step conclusions: the pull request's run 51940467893, and a probe, run 51943902755, whose two jobs differed in nothing but booting the simulator first): with no simulator up the build got through in all four placements — 3:48, 5:05, 5:36 and 6:23, each log 18,918 lines ending in `** TEST BUILD SUCCEEDED **` — and with the simulator booted first it failed in both placements: one went silent 3:28 in and the watchdog stopped it at 18:28, the other failed at 46:17. Both runners then could not finish a one-second step, and on the second the checkout's post step took 19 minutes and the job's completion 25. That settles the build and leaves the tests. With the build out of the way the legs' three placements spent 61 to 100 minutes in the test step and none finished: two lost their runner, and the third (job 160600397313) printed its `attempt 1/3` line and nothing more for the step's 100 minutes — xcodebuild's raw log holds its invocation and, at the end, `** BUILD INTERRUPTED **`, no test and no connect error, and the watchdog did not stop it; nothing on that path prints a time, so whether `prepare` or xcodebuild held the minutes is not on record. Cut loose, that runner took seven minutes to upload 210 KB and then ran its last steps in seconds, the longest 18 (inferred: the starting test session, not the machine as such, starves it — the VM has 7 GiB of memory). The UI fidelity job, which passes on the same image, differs there: it never boots the simulator itself — `xcodebuild test` does — and it does not shut the simulator down between attempts.
- The simulator jobs end by their steps' limits, not by the job's own (since 2026-12-21). A job cancelled by its own time limit leaves no job log, and on 2026-12-20 a smoke leg ran its two hours out in one step — 26 minutes uploading 64 KB of results on a runner that had stood still — before its report was published. Now every step from the test step on has a limit, and the limits, with twelve minutes for the setup and thirty for the runner's own teardown, stay under the job's limit for each leg of the matrix: the smoke legs give up testing at 100 minutes in a job of 280 — 240 until 2026-12-26, when the build became a step of its own in front of the tests — UI Fidelity at 75 — what its whole job had before — in a job of 200. The teardown is counted because the workflow's steps are not the job's last: on 2026-12-20 both smoke legs finished their last step at 177 minutes and the job's limit of 200 cut the runner's completion — the checkout action's post step alone had taken 7 to 20 minutes on a starved runner — so no job log was left; the lab leg's raw logs survived only because its artifact is the first step after the test. The limits were sized against the hosted runs of 2026-12-12 to 12-20: the steps before the test took at most seven minutes in a run, the steps after it at most 39 seconds (2:22 for the lab leg's app-link log), and a healthy smoke leg's test step 84:51 on 2026-12-15, when a retry still repeated the whole leg — nine seconds under the 85 it was given that morning. A step that reaches its limit fails the job, so a limit stays at several times the step's healthy duration. `python3 tools/verify-ci-time-budget.py` refuses a later step without a limit, a step before the tests that has no limit and is not one of the setup's (the smoke legs' build and its upload have limits, which are counted, since 2026-12-26), and a budget that overruns; `python3 tools/test-ci-time-budget.py` pins what it refuses (both run in Repository Conventions). UI Fidelity uploads its whole results folder on pull requests too: on 2026-12-20 its test step was cut at 59 minutes and nothing said what it had been doing.
- Check: `gh run list --limit 5`
- How much CI a release must pass before drel.app is published follows its size (the user's rule, 2026-12-20): a patch release — the third part of the version moves, or it is a new build of the same version — needs the five jobs that do not run the simulator suites, and the change itself is covered by the Scope / Verified / Evidence record every changelog entry carries; a release that moves the major or minor part needs all seven. `tools/release-scope.py` reads the version and the one it follows from `CHANGELOG.md`, `tools/require-ci-green.sh` enforces it in `Deploy Drel Website` (a `scope` dispatch input — `auto`, `patch`, `full` — can override), and `python3 tools/test-release-scope.py` plus `bash tools/test-require-ci-green.sh` pin both (they run in Repository Conventions).
- `Deploy Drel Website` publishes with the repository secret `CLOUDFLARE_API_TOKEN`, which needs both `Workers Scripts: Edit` (it is also the token `deploy-drel-api-proxy.yml` deploys the Worker with) and `Cloudflare Pages: Edit`. The token was created on 2026-11-26 with only the first, so the first site deploy that got past the gate failed at `wrangler pages deploy` with `Authentication error [code: 10000]`; the permission was added on 2026-12-20 and run 50583695755 was the first green deploy. The website has no release-notes page — `docs/release/<version>/` stays in the repository — so an app-only change publishes nothing that a visitor can see.

## Design System

- `docs/design-tokens.json` — Single source of truth for design tokens (95 tokens, 9 categories)
- `Sources/Theme/ThemeTokens.swift` — iOS token constants (**use `ThemeTokens.Color.*` for ALL colors**)
- `docs/prototype/design-tokens.css` — Auto-generated CSS variables
- `tools/sync-tokens.sh` — Bidirectional sync (JSON → Swift + CSS)

### Color Usage Rules (MANDATORY)

1. **Always use `ThemeTokens.Color.*`** — it auto-adapts to Light/Dark mode
2. **Never hardcode** `UIColor(red:)`, `.systemBlue`, `.label`, etc.
3. **Never use** `ThemeTokens.Colors.Light/Dark` (static, no dark mode) or `WKColor.*` (deprecated)
4. For shadows/borders only: `UIColor.black.cgColor` is acceptable
5. See `.opencode/rules/ios-design-best-practices.mdc` for full spec

## Icons

- Real Lucide icon library: `Sources/Theme/icons.xcassets` (1703 PDF icons)
- `Sources/Theme/LucideIcon.swift` — 50+ case enum mapping to Lucide IDs
- `Sources/Theme/Lucide.swift` — UIImage extension for loading Lucide icons

### WebBridgeKit Brand Icon Rules

- The official WebBridgeKit brand mark is the full white-background bridge logo
  in `SuperApp/Resources/branding/webbridgekit-mark.svg`: two rounded Web/native
  surfaces, white inner panels, the original interface dots/tiles, and a bold
  blue-violet bridge connector.
- The official app-icon artwork is
  `SuperApp/Resources/branding/webbridgekit-app-icon.svg`; all iPhone/iPad
  PNG sizes live in `SuperApp/Sources/Assets.xcassets/AppIcon.appiconset` and
  must preserve the same full logo artwork.
- `SuperApp/Resources/branding/webbridgekit-approved-source.png` is the approved
  white-background visual reference for raster exports. If the brand artwork is
  revised, update this reference and regenerate the brand image set/AppIcon
  sizes together.
- Native product identity surfaces use the `WebBridgeKitBrand` image asset from
  `SuperApp/Sources/Assets.xcassets/WebBridgeKitBrand.imageset`. Keep this
  centralized instead of loading the old generic `appFill` icon for About,
  Settings, notification previews, or brand fallbacks.
- Product identity surfaces include the AppIcon, About header, Settings header,
  notification app identity, Node admin header, and prototype About/Settings
  hero cards. These must use the full bridge logo and its blue-violet palette
  (`#4F6AF6` to `#8B5CF6`), including the white inner panels and interface
  details. The approved white background is part of the primary identity asset.
- Functional icons must remain semantic Lucide icons: navigation, search,
  settings, cache types, permissions, push actions, and debug tools must not be
  replaced with the brand mark.
- `SuperApp/Resources/images/logo.svg` is a cache/static test fixture and now
  uses the same full bridge logo. Keep its path and loading contract stable; use
  the dedicated branding SVGs as the canonical product sources.
- When changing the brand mark, update both SVG sources, regenerate the
  AppIcon/brand image exports, update the product surfaces above, and verify
  the image-set JSON plus all PNG dimensions before claiming completion.

## Testing

- **Coverage**: ~87% (168 test files / 193 source files)
- **UITesting**: `--ui-testing --show-component-catalog` launch arguments
- **Component Catalog**: Settings → 框架展示 OR launch arg `--show-component-catalog`
- **Visual Regression**: `tools/diff-screenshots.sh` (PIL-based, HTML report)

## Essential Verification Scripts

Use these scripts as the repeatable evidence source before declaring a module "available". Most scripts write reports/logs under `build/reports/`; treat those as verification artifacts, not source files to commit unless the user explicitly asks.

### Basic Gates

| Script | Purpose | Pass Signal | When To Run |
|--------|---------|-------------|-------------|
| `bash scripts/services.sh start` | Starts backend `:8080`, test HTTP `:8081`, prototype `:8083` | All 3 services running | Before simulator app tests, cache tests, manifest tests, push/command route checks |
| `bash scripts/services.sh verify` | Curl health check for the 3 local services | Backend `/health` 200/204, test HTTP 200, prototype 200 | After starting services or when a network/cache/push feature looks broken |
| `bash scripts/scan-crash-logs.sh --json` | Scans app crash logs, diagnostic reports, simulator logs, OOM/jetsam signals | JSON contains `"total": 0` | After launch, UI tests, real-device/simulator smoke, or when user asks about crashes |
| `swiftlint --quiet` | SwiftLint quality gate | No output, exit 0 | Before every commit |
| `bash tools/ci-lint.sh` | Design-system lint wrapper: colors, icons, fonts, `.opencode`, crash logs, token JSON, touch targets, deliverable boundaries | `17 passed, 0 failed`; warnings may remain documented debt | Before UI/design commits and release gates |
| `bash tools/privacy-surface-check.sh <App.app>` | Derives required purpose strings from the shipped binary's Objective-C classes (`CBCentralManager`, `CNContactStore`, `AVCaptureDevice`, …) instead of a hand-kept list | `PASS: every enforced privacy API…`; missing keys fail | Automatically inside both Store archive gates; run directly when adding an SDK capability |

### Repository Convention Gates (文档与发布规范，2026-10-22 起)

这些门禁把"该做什么"变成可执行检查，同时挂在 CI 的 `📋 Repository Conventions`
job 与 `tools/run-release-gate.sh` 上。改了文档、CHANGELOG、官网或发布材料时必须全绿。

| Script | Purpose | Pass Signal | When To Run |
|--------|---------|-------------|-------------|
| `python3 tools/verify-docs-links.py` | 仓库内 Markdown 内部链接可达性 | `Summary: all checks passed.` | 任何改文档/改名/移动文件之后 |
| `python3 tools/verify-release-notes.py` | CHANGELOG 与 `docs/release/<version>/` 双向一致；每条变更须有 Scope/Verified/Evidence；Security/Bridge 条目证据文件必须存在 | `Summary: all checks passed.` | 改 CHANGELOG、改发布材料、改 `project.yml` 版本号之后 |
| `python3 tools/verify-release-identity.py --marketing <ver>` | 版本身份可追溯：store 配置版本号唯一、待发版本有 CHANGELOG 段与发布材料、对外文案不宣称未开放能力、工作树已提交。`bluetooth` 由 `DrelBluetoothAction.allowlistIfEnabled()` 加入，只在出货配置编译了该 flag、且 AppDelegate 的出货分支在白名单赋值之后调用了它时才计入；`python3 tools/test-verify-release-identity.py` 证明这些判定（改门禁后跑） | `Summary: all checks passed.` | 发版前（`publish-drel-testflight.sh` 会自动调用） |
| `python3 tools/verify-repo-hygiene.py` | 单文件 ≤20MB、无凭证形态（APNs `.p8`、admin key）、必需文件齐全 | `Summary: all checks passed.` | 每次提交前；CI 跑 `--check-history` |
| `python3 tools/verify-drel-site.py --dir build/drel-site-staging` | 官网链接可达、每个 demo 目录四件套齐全、离线包 SHA-256 与实际字节一致、`_headers` MIME 规则覆盖 | `Summary: all checks passed.` | 改官网、改 demo、改构建脚本之后 |
| `python3 tools/serve-drel-site.py --port 8788` | 本地预览官网，**复现 Cloudflare Pages 的 `_headers` 规则**（manifest MIME、不可变缓存） | 页面 200 且 manifest 为 `application/manifest+json` | 本地验收官网；**不要**用 `python3 -m http.server` 预览，它不解析 `_headers`，会导致离线包装不上 |
| `node tools/verify-site-flow.mjs <页面 URL> [宽度]` | 「数据怎么流」动画的故事胶囊：依次选每个故事、回到第一个、切一次语言后，带 `aria-selected` 的标签和涂了色的高亮都必须是被选的那个（2026-12-31 线上出现过「舞台换了、高亮停在第一个」） | `Summary: N passed, 0 failed` | 改 `docs/site/assets/flow.js`、`/self-hosted/` 之后。默认走极云浏览器（`tools/cloud-browser.mjs`；本机预览要监听 `0.0.0.0` 并用局域网 IP），CI 的 Repository Conventions 用 `BROWSER=local` 在 runner 的 Chrome 里对构建出的官网跑；**本机不起 Chrome** |

**规范细则见 [docs/CONTRIBUTING_GUIDE.md](docs/CONTRIBUTING_GUIDE.md)**：规范 → 检查脚本 → 强制点 的完整对照表，
以及发版流程（版本号 → CHANGELOG → 提交 → 门禁 → TestFlight → tag）。

**Git 分支保护（main）**：必需状态检查自 2027-01-01 起**只剩 `📋 Repository Conventions`**（Linux，几分钟到二十几分钟），仍要求分支跟上 main。2026-12-21 起必需的曾是 `SwiftLint`、`Build`、`📋 Repository Conventions`、`🔒 Release Purity`、`🎨 Design System Lint` 五项，其中四项要 macOS 托管机；实测（日志实锤）：2026-12-31 夜 `Build` 在 `macos-26` 池排队 95 分钟拿不到运行器（注解 "The job was not acquired by Runner of type hosted even after multiple attempts"），2027-01-01 06:35（北京时间）发探针（run 53049368540）给 `macos-26`、`macos-26-intel`、`macos-15`、`macos-15-intel`、`xcode-27` 各投一个作业，28 分钟内没有一个拿到机器，同一时段七个 PR 只能以管理员方式合并。用户 2027-01-01 定的规矩：**不再让合并等 GitHub 的 macOS 队列**。取代四个 macOS 检查的合并依据是**同一提交在 Mac 上的验证结果**：跑仓库自带的 `tools/ci/verify-macos.sh`（Debug / Release / Drel15Release 三个构建 + `tools/test-launch-data-preservation.sh` + DrelTests + DrelSmokeTests，用脚本自建的临时模拟器），结果摘要（`build/verification/results.md`）贴进 PR。跑在哪：① 舰队借来的 Apple 芯片 Mac（Xcode 27.2，实测一轮 20 分钟；经舰队会话借机，只用 `~/drel-borrow/`，按 PID 停自己的进程，用完清场并回执）；② 托管 Intel 镜像（`gh workflow run ci-fork.yml --ref main -f revision=<40 位 SHA> -f image=macos-26-intel`，一轮 1.5–3 小时，偶发运行器失联和模拟器丢失，重跑即可）。纯文档、脚本、CI 配置的改动可以豁免，但要在 PR 里写明为什么不影响编译输入；只改测试的改动不豁免。四个 macOS 作业照跑、照报，只是不再拦合并；改前的分支保护设置由维护者留存，可按原样还原。SDK 仓库同样处理：必需只剩 `links`（Linux），合并依据同上（SDK 的驱动脚本也叫 `tools/ci/verify-macos.sh`，20 组测试）。跑模拟器的两个 job（`Drel Smoke Tests`、`Drel UI Fidelity Tests`）**自 2026-12-31 起在 PR 上默认不跑**（给 PR 加 `ui-tests` 标签才跑；合进 main 后照跑）——它们和必需检查用同一个 macOS runner 组，一跑就是几小时，2026-12-31 三个 PR 的模拟器作业把几分钟就能跑完的必需检查压在队列里 75 分钟以上，而排队中被取消的作业没法单独重跑（`gh run rerun --job` 只对已启动过的作业有效，逐作业取消没有接口），只能取消整个 run 再重来；要报告就加标签。它们本来就不拦合并——托管机镜像 2026-12-16 更新后它们反复超时、掉线，与代码无关；与改动无关的检查不该卡住合并，和发版按版本大小区分是同一条规矩。发版门禁 `tools/require-ci-green.sh` 的名单没变：小版本要这五个，大版本七个都要——它读的是提交上的检查运行结果，macOS 检查排不到机器时它会挡住官网部署，发版前要另外处理。

### Module Regression Gates

| Script / Command | Purpose | Pass Signal | Notes |
|------------------|---------|-------------|-------|
| `bash tools/run-cache-regression.sh` | Cache module regression: services, `CacheTests`, cache handler tests, cache dashboard UI tests | `Summary: ... failed` must be 0 | Requires a booted simulator for the UI portion |
| `bash tools/run-jsbridge-regression.sh` | JSBridge regression: core bridge tests, `BridgeTests`, handler tests, functional UI tests | `Summary: ... failed` must be 0 | Requires a booted simulator for the UI portion |
| `xcodebuild test ... -only-testing:SuperAppUITests/ModuleAvailabilityTests` | Current information architecture/module availability UI gate | 14 tests, 0 failures | Verifies `Web`, `Push`, `Bridge`, real WebView JSBridge Promise execution, `Settings`, Debug Center concrete child entries, Debug Center diagnostics/network/manifest child-tool content/actions, Deep Links, About/Legal, appearance preferences, remember-last-app, iOS Settings handoff |
| `bash tools/verify-module-availability-report.sh` | Guards `docs/verification/module-availability-verification.md` coverage: required sections, core modules, all `SettingsAction` entries, real WebView JSBridge evidence, Debug Center concrete-screen/content/action evidence, legacy fixture evidence, legacy command token semantics, and known unavailable markers | `100 passed, 0 failed` | Run after changing Settings navigation, module IA, availability docs, public fixture checks, legacy command checks, or known unavailable status |
| `cd Server/native && go test ./...` | Go self-hosted relay and gateway route semantics | `go test` exits 0 | Does not prove public deployment or APNs delivery |
| `bash tools/verify-inbox-replay-simulator.sh` | Replayed-push receive time: installs the simulator Debug build, writes three extension-format records into the App Group while the app is terminated (delivered 60, 59 and 58 minutes earlier), relaunches the app so the real cold-launch import runs, then reads the persisted inbox and asserts each message kept its arrival time and order and the records were consumed | `5 passed, 0 failed` | Needs a simulator (UDID argument, else the booted one) and a Debug build at `/tmp/drel-dd` (`APP_PATH` overrides); goes red on a build that stamps the import time. The simulator never launches the Notification Service Extension for `simctl push`, so the extension's own write is only provable on a physical device |

### UI And Visual Gates

| Script | Purpose | Pass Signal | Notes |
|--------|---------|-------------|-------|
| `bash tools/verify-inbox-accordion-animation.sh` | Animation gate for the inbox group accordion: builds, records the simulator screen while `InboxGroupAnimationTests` runs, then verifies each collapse/expand anchor produced a continuous multi-frame animation (no snap, no freeze) via frame-burst analysis | `Summary: N passed, 0 failed`, exit 0 | Requires a booted simulator (`WBK_ANIM_SIM`, default iPhone 17 Pro Max) and ffmpeg; `--analyze-only` re-verifies an existing recording; deep-scroll positions are verified manually — synthetic XCUITest interaction at scrolled positions races iOS 26 snapshot resolution |
| `bash tools/run-ui-v4-regression.sh` | Aggregated UI v4 gate: services, SwiftLint, design lint, static visual checks, crash scan, screenshots, visual regression | `Summary: ... failed` must be 0 | Requires a booted simulator for screenshot/visual gates |
| `bash tools/visual-checks.sh` | Static UI contract checks: UILabel wrapping, search placeholder, row/card/pill heights, empty-state action, hardcoded component colors | `FAIL=0` | Warnings are acceptable only if documented |
| `bash tools/capture-screenshots.sh --build` | Builds/installs app, captures light/dark screenshots into `build/screenshots/ui-redesign/` | Screenshots written successfully | Requires a booted simulator; reviewed baselines live in the maintainer's private records |
| `bash tools/run-visual-regression.sh` | Compares screenshot directories with threshold, writes HTML/JSON diff report | Exit 0, no screenshots over threshold | Use `--threshold N`, `--output-dir PATH`, `--screenshots-dir PATH` as needed |
| `bash tools/diff-screenshots.sh` | Low-level PIL screenshot diff engine | Exit 0 within threshold | Normally called by `run-visual-regression.sh` |

### External, Release, And Device Gates

| Script | Purpose | Pass Signal | Notes |
|--------|---------|-------------|-------|
| `bash tools/verify-legacy-backend.sh` | Verifies public backend routes, response JSON semantics, Bark-compatible GET/POST, encoded Bark query paths, command token URL-safe payload semantics, `/health` server version exposure, and public Node admin routes | `28 passed, 0 failed, 0 unavailable` | Route-level and command-token semantic evidence only; fake device token does not prove APNs delivery |
| `WBK_GATEWAY_URL=https://legacy-gateway.example.invalid:5801 bash tools/verify-open-gateway.sh` | Verifies the portable gateway document, signed HTML app manifest shape, per-app lookup, health route, and anonymous mutation rejection | `5 passed, 0 failed` | Public HTTPS gateway evidence; this still does not prove APNs delivery |
| `bash tools/verify-legacy-fixtures.sh` | Verifies public legacy static fixture pages for physical-phone WebView/cache/JSBridge checks, including `bridge-hub.html`, `bridge-promise-smoke.html`, `cache-showcase.html`, `WebBridge.js`, manifest, CSS/JS/image resources | `18 passed, 0 failed` | Static reachability/content-marker evidence only; does not prove native Bridge execution, APNs delivery, or offline cache behavior on a physical iPhone |
| `bash tools/verify-node-admin-local.sh` | Starts local `Server/node/server.js` and verifies Node admin, admin API, WebSocket status, messages, and packages routes | `11 passed, 0 failed` | Source/local evidence only; public deployment is covered by `tools/verify-legacy-backend.sh` |
| `node tools/verify-stored-content-live.mjs <私密 json>` | 长内容（ADR-0008）线上往返，脚本替手机：配对 → `POST /self-hosted/content` → 带 `reader` 取回 → 用设备私钥解开、比对 `bytes`/`sha256` → 别的设备 404、伪造或缺失 `reader` 401、未知 id 404 → 用 Apple 必拒的设备令牌推一条，必须如实报错而不是「已发送」。私有 Cloudflare 网关与自托管 Go 中继都适用 | `Summary: 13 passed, 0 failed` | 改网关 / 中继的长内容路由之后、一键部署出网关之后。私密文件 `{origin, secret}` 放 `~/.agents/projects/Drel/private/`（0600），绝不打印；访问 `*.workers.dev` 要 `NODE_USE_ENV_PROXY=1 HTTPS_PROXY=…` 且 Node ≥ 22.21（本机用 nvm 的 24，默认的 22.14 不认这个变量）。只证明服务端，不证明真机 |
| `bash tools/run-real-device-smoke.sh` | Auto-discovers paired/available iPhone, builds for device, installs, launches `com.webbridgekit.superapp` | Production pass signal: `4 passed, 0 failed`; current Personal Team evidence: `1 passed, 2 failed` | Proves physical build/install/launch only, not APNs/Bark delivery; current failure is expected until a Push-capable Apple Developer Program team/profile is used |
| `bash tools/verify-real-device-push-readiness.sh` | Verifies real-device push prerequisites: iPhone availability, backend/supervision, app install/launch, APNs entitlement, provisioning profile Push capability, token forwarding, default Bark server | Production pass signal: `0 failed`; current Personal Team evidence: `6 passed, 3 failed, 4 manual` | Current project is expected to fail under Personal Development Teams because Push Notifications requires an Apple Developer Program team/App ID/profile with `aps-environment`; manual notification receipt items must still be observed after automatic gates pass |
| `bash tools/run-release-gate.sh` | Release readiness: services, SwiftLint, design lint, Debug build, crash scan, Release archive, no test HTML in app bundle | `Summary: ... failed` must be 0 | Use before release/archive handoff |
| `bash tools/validate-cache-html.sh` | Validates cache-related HTML resources | Exit 0 | Use after changing test resources or cached HTML fixtures |

### Availability Evidence Rules

- Do not mark APNs registration, Bark end-to-end delivery, lock-screen/background notification behavior, or phone-specific LAN reachability as fully available from simulator-only evidence.
- iOS Settings handoff can be simulator-verified by proving `UIApplication.openSettingsURLString` opens `com.apple.Preferences`; require a physical confirmation only when release criteria explicitly demand a real-device Settings handoff check.
- `tools/verify-legacy-backend.sh` proves public route behavior, Node admin public routes, and command token URL-safe payload semantics. It does not prove APNs delivery to a real iPhone.
- `tools/verify-legacy-fixtures.sh` proves public static fixture reachability and content markers for `assets.example.invalid:8443/test_resources`. It does not prove native Bridge execution, offline cache completion, APNs delivery, or phone-specific network behavior by itself.
- `tools/verify-node-admin-local.sh` proves local/source Node admin route availability only. Use `tools/verify-legacy-backend.sh` before marking public Node admin deployment available; check systemd supervision on the deployment host.
- `tools/run-real-device-smoke.sh` proves the app can build, install, and launch on a paired iPhone. It does not prove notification permission, APNs token registration, or notification receipt.
- `tools/verify-real-device-push-readiness.sh` proves automatic APNs/Bark prerequisites and separates real iPhone notification observation into MANUAL rows. Do not mark APNs/Bark end-to-end available while this script has FAIL rows.
- `SuperApp/SuperApp.entitlements` is required for APNs production readiness. Do not remove `aps-environment` merely to make a Personal Development Team build pass; if `xcodebuild` reports that the team/profile does not support Push Notifications, mark APNs/Bark as unavailable and switch to a paid Apple Developer Program team/App ID/provisioning profile with Push Notifications enabled.
- As of 2026-06-03, command-line no-push smoke attempts with `CODE_SIGN_ENTITLEMENTS=` and temporary bundle id `com.webbridgekit.superapp.nopush` still fail because Xcode requires the Push Notifications capability for the SuperApp target. Do not claim real-device SuperApp install/launch until `run-real-device-smoke.sh` produces and launches `SuperApp.app`.
- When updating `docs/verification/module-availability-verification.md`, cite the exact command, pass/fail count, and report/log path.
- After updating `docs/verification/module-availability-verification.md`, run `bash tools/verify-module-availability-report.sh`. It intentionally fails if any `SettingsAction` exists in source without a corresponding `settings.cell.*` row in the report.

## Prototypes

| File | Purpose |
|------|---------|
| `docs/prototype/index.html` | V1 design prototype (English, 618 lines) |
| `docs/prototype/v2-current-implementation.html` | V2 current implementation (Chinese, 926 lines) |

## Key Dependencies

- **CocoaPods**: 10 pods (Alamofire, etc.)
- **Go** (Server/native): standard library HTTP server
- **XcodeGen**: `project.yml` generates pbxproj

## Development Workflow

1. Start services: `bash scripts/services.sh start`
2. Build: `xcodebuild build -workspace Drel.xcworkspace -scheme Drel -sdk iphonesimulator -arch arm64 -derivedDataPath /tmp/wbk-dd`
3. Install to simulator: `xcrun simctl install booted "$APP" && xcrun simctl launch booted com.webbridgekit.superapp`
4. Compare with prototype: open http://localhost:8083/index.html in browser
5. Run tests: `xcodebuild test ...`

## Crash Log Scanning (定期扫描)

App 内置 `CrashLogManager` 自动捕获崩溃（NSSetUncaughtExceptionHandler + signal handlers），持久化到 `Documents/crash_logs/*.json`。

### 扫描命令

```bash
# 快速扫描（推荐，定期执行）
bash scripts/scan-crash-logs.sh

# JSON 输出（用于自动化）
bash scripts/scan-crash-logs.sh --json

# 扫描 + 清理
bash scripts/scan-crash-logs.sh --fix
```

### 扫描范围

| 来源 | 路径 | 内容 |
|------|------|------|
| App 崩溃日志 | Simulator Documents/crash_logs/*.json | CrashLogManager 捕获的异常/signal 崩溃 |
| 系统诊断报告 | ~/Library/Logs/DiagnosticReports/SuperApp*.ips | macOS 系统级崩溃报告 |
| 系统日志 | simctl log show (最近 1h) | os_log error 级别 + crash/terminated/OOM 关键词 |
| 内存事件 | simctl log show (最近 1h) | memory/OOM/jetsam 事件 |

### 当用户说"扫一下日志"或"看下崩溃"时

1. 确保 booted simulator 存在且 app 已安装
2. 运行 `bash scripts/scan-crash-logs.sh`
3. 如有崩溃，分析崩溃类型/原因/调用栈，定位到对应源码
4. 将分析结果和修复建议写入 AGENTS.md 的 `## Crash Analysis` 章节下方
5. 提供修复方案

## Crash Analysis

<!-- 崩溃分析记录（最新在前） -->
<!-- 格式: | 日期 | 类型 | 原因 | 修复 | -->
<!-- 示例: | 2026-05-14 | SIGABRT | Realm schema migration | PR #123 | -->

| 日期 | 类型 | 原因 | 定位 | 修复 |
|------|------|------|------|------|
| 2026-08-17 | SIGSEGV ×2 | 21 个 ModuleAvailabilityTests 单进程全量重跑再次触发 XCUITest 高日志量隔离（栈顶 `XCTAutomationSupport runtime_issue_os_log_fault_callback`，与 2026-06-02/03、2026-08-10 记录同型），同轮 7 例失败为连锁；小批隔离重跑后仅剩分支既有失败（Home×3/通知卡/PWA 中心/TokenPush，均与设置无关） | `SuperAppUITests/ModuleAvailabilityTests.swift` 全量运行；crash_1786977990/1786978343（已清理，容器重装导致双份） | 分小批隔离重跑；`assertSettingsRowsNavigate` 导航等待 3s→8s（Cache Dashboard 首次推入时 AX 快照就绪慢，基线同样失败）后该测试转绿 |
| 2026-08-10 | UITableView termination | 消息分组收起时先变更数据源，随后按变更后的零行数删除，导致 UITableView 的批量更新与数据源不一致并退出 | SuperApp/Sources/Features/Inbox/Views/InboxViewController.swift:viewForHeaderInSection | 切换前保存消息总数，使用 `performBatchUpdates` 对同一批行插入/删除，并原地刷新分组头状态；分组展开/收起 UI 回归必须通过 |
| 2026-08-10 | SIGTRAP | Markdown 消息详情的 `WKWebView` 加载完成后，SnapKit 尝试更新一个只以 `greaterThanOrEqualTo` 创建的高度约束，触发 `updateConstraints` 断言 | SuperApp/Sources/Controllers/Message/MessageDetailViewController.swift:didFinish | 保留初始等值高度约束并通过保存的 `Constraint` 更新实际内容高度；消息详情、未读和应用筛选 UI 回归必须通过，随后重新扫描崩溃日志 |
| 2026-08-10 | SIGSEGV | 历史 ModuleAvailabilityTests 全量运行触发 XCUITest 高日志量隔离；崩溃发生在 `XCTAutomationSupport` 可访问性快照查询，不在通知渲染路径 | `Documents/crash_logs/crash_1786347228.json`; `runtime_issue_os_log_fault_callback` | 本轮仅保留目标化通知回归（2/2 通过），避免全量快照扫描；已按 `scan-crash-logs.sh --fix` 清理历史记录并复扫 |
| 2026-08-10 | SIGTRAP / disk exhaustion | Simulator disk had only 116 MB available; Realm initialization in the page-cache stats path threw through `try!` while Cache Dashboard data loaded | `PageCacheRuleManager.getRealm`; `CacheStatsAggregator.syncAggregate`; `CacheDashboardViewModelObservable.loadData` | Removed only rebuildable `/tmp/wbk-*` DerivedData artifacts, restored 8.5 GB free space, then rebuilt before resuming PWA notification regression |
| 2026-06-03 | SIGSEGV / scanner cleanup bug | Debug Center coverage expansion briefly reintroduced heavy XCUITest snapshot/navigation queries, and `scan-crash-logs.sh --fix` could not clean app crash JSON details because scan functions ran in command-substitution subshells and lost the `CRASHES` array | SuperAppUITests/ModuleAvailabilityTests.swift:421-453; scripts/scan-crash-logs.sh | Reduced broad navigation/scroll snapshot queries, added stable Debug Center child-screen identifiers, changed scanner functions to preserve `CRASHES`/`WARNINGS` state via `SCAN_COUNT`; focused Settings row and full ModuleAvailabilityTests 14/14 passed, crash scan returned `total: 0` |
| 2026-06-02 | SIGSEGV | `ModuleAvailabilityTests` 旧版单个超长 Settings row 用例产生大量 XCUITest snapshot/log 查询，`XCTAutomationSupport` 触发 high logging volume quarantine，CrashLogManager 记录为 SIGSEGV | SuperAppUITests/ModuleAvailabilityTests.swift:testSettingsOperationalRowsAreReachable; crash stack top: `XCTAutomationSupport runtime_issue_os_log_fault_callback` | 拆分为 `testSettingsCoreRowsAreReachable` 与 `testSettingsDebugAndSupportRowsAreReachable`，About 保留独立 deep-drill；完整 ModuleAvailabilityTests 11/11 通过，crash scan 回到 `total: 0` |
| 2026-05-20 | SIGTRAP | Notification Debug section header 未加入 card 视图层级就使用 SnapKit `equalToSuperview()`，触发 assertionFailure | SuperApp/Sources/Controllers/Debug/NotificationDebugViewController.swift:219 | 在约束 header 前补 `card.addSubview(header)` |

## Command History Access

### How to Access Command History

The Debug Panel provides access to command execution history with timestamps, status, and results.

**Access Path:**
1. Open Debug Panel: Settings → 测试面板 (or directly in development builds)
2. Navigate to **Logs tab** (tab index 2, labeled "日志" with 📄 icon)
3. View command traces with the following information:
   - **Timestamp**: When the command was executed
   - **Level**: Info/debug/error
   - **Category**: `.handler` for command executions
   - **Action**: Handler name (e.g., `push_notification`, `get_manifest`)
   - **Message**: Detailed log message
   - **Context**: Parameters (if any)
   - **Duration**: Execution time in milliseconds

**Features in Logs Tab:**
- **Filter All**: Shows all logs (default)
- **Filter Errors**: Shows only error-level logs
- **Copy All**: Copies all logs to clipboard
- **Export JSON**: Exports logs as JSON for external analysis

**Log Entry Format:**
Each command trace includes:
```
[TIMESTAMP] [LEVEL] [CATEGORY] action=ACTION_NAME message=MESSAGE context=PARAMS duration=XXXms
```

Example output:
```
2026-05-19 10:30:45.123 INFO [handler] action=push_notification message="Sent push to device" context={"token":"****","data":"..."} duration=125ms
2026-05-19 10:30:45.456 INFO [handler] action=get_manifest message="Manifest fetched successfully" duration=89ms
```

**Note**: Command history is stored in memory via `StructuredLogger.shared.memoryBuffer` with a maximum capacity of 1000 entries.

(暂无记录)

| 日期 | 类型 | 原因 | 定位 | 修复 |
|------|------|------|------|------|
| 2026-05-20 | SIGABRT | SnapKit 约束冲突：固定高度 90pt vs 内容高度超 90pt | ComponentCatalog/LayoutSections.swift:152-166 | 移除固定高度约束，改用 auto-layout 自适应 d9a7a38 |
| 2026-05-19 | SIGABRT | Podfile 重复链接 shared_pods 导致 ObjC runtime 重复类定义 | Podfile:107, WebBridgeKit+SuperApp targets | SuperApp `inherit! :search_paths` 从 WebBridgeKit 继承 pods |

## UI Testing

### Running UI Tests

```bash
# Build and run UI tests
xcodebuild test \
  -workspace Drel.xcworkspace \
  -scheme Drel \
  -sdk iphonesimulator \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' \
  -derivedDataPath /tmp/wbk-dd \
  -only-testing:SuperAppUITests

# Run with component catalog visible
xcrun simctl launch booted com.webbridgekit.superapp --show-component-catalog
```

### Launch Arguments

| Argument | Purpose |
|----------|---------|
| `--ui-testing` | Seeds test data, skips onboarding |
| `--show-component-catalog` | Shows WBK component showcase |

## Release Checklist

### Pre-Release

- [ ] `bash scripts/services.sh start` — all 3 services running
- [ ] `xcodebuild build` — zero build errors
- [ ] Business warnings = 0 (toolchain warnings acceptable)
- [ ] `bash scripts/scan-crash-logs.sh` — zero crashes
- [ ] `xcodebuild test` — all tests pass
- [ ] UI smoke test on simulator (Home/Inbox/Discover/Settings)
- [ ] Dark mode visual check
- [ ] iPhone SE layout check

### Post-Release

- [ ] Update AGENTS.md Recent Commits
- [ ] Tag release: `git tag v{version}`
- [ ] Verify CI green: `gh run list --limit 5`

## Quality Policies

### Warning Policy

- **Business code warnings = 0**: All Swift source warnings in `Sources/` and `SuperApp/` must be zero
- **Toolchain warnings acceptable**: Warnings from CocoaPods, SPM dependencies, or Xcode itself are acceptable
- **Enforcement**: CI `lint` job checks for business warnings

### Crash Policy

- **Crash count must be 0**: No crashes allowed in any build
- **Enforcement**: `bash scripts/scan-crash-logs.sh` must return `total: 0`
- **If crash found**: Fix immediately before any other work, log in `## Crash Analysis`

## Recent Commits

| Commit | Description |
|--------|-------------|
| `e75dccb` | test(device): harden real-device smoke gate |
| `ab062a2` | test(ui): verify about legal deep link path |
| `4b2382e` | test(server): add legacy backend verification gate |
| `3608f0e` | feat(ui): add screenshot capture tests, visual check scripts, CI design lint |
| `ef2874e` | feat(ui): v3 UI redesign — token system, 11 WBK components, 4 page redesigns (#2) |
| `3d79ccf` | fix(ui): inbox search bar shadow + home bookmark tap opens URL instead of camera |
| `5150fba` | fix(quality): production readiness — remove 559 prints, fix 85 force unwraps, extract hardcoded colors to ThemeTokens, add DEBUG guards |
| `12ebddc` | fix(ui): align all pages to design prototype — home token card, quick actions, app cards, inbox source pills/FAB, discover badges, settings icon tints |
| `864ad2c` | feat(offline): offline fallback, atomic updates, version status model |
| `3a9f9c1` | fix(core): HTML parser URL resolution, deferred WebView loading, crash scan improvements, cache validation tooling |
| `49a0e69` | perf(ci): share build artifacts, 4-group matrix, parallel lint+build, 30min timeout |
| `634cb49` | feat(security): CORS whitelist, third-party licenses page, 39 security tests |
| `d9a7a38` | fix(tests): skip MessageEngine in UI test mode to avoid async race condition |
| `4f53c00` | fix(build): UI build quality pass — warnings 25→4, UI audit, packaging (#1) |
| `d826dc1` | feat(productization): bookmarks, history, manifest preview, diagnostics, UI polish |
| `5218431` | feat(quality): accessibility audit, UI tests, CI hardening, release docs, screenshots |

- 跨仓库读文件或运行脚本前，先核对命令工作目录与目标文件所属仓库。

- 验证 Cloudflare 正式站静态资源时，HTTP 客户端显式设置 User-Agent；默认 Python urllib 请求可能被 403 拦截。

- 跨 Drel 与 WebBridgeKit 工作区修改时，先核对当前工作目录和目标文件所属仓库，避免相对路径写错位置。
