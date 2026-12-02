# Drel ↔ VOT 联调状态与取证清单（2026-12-02）

日期：2026-12-02 · 基线：Drel `main` = `93989f9`（v1.5.7+170，WebBridgeKit pin `854b4d7`），VOT `master` = `e3dc8c1`（PR #4 已合并，离线包 0.4.10.6）

本文只记录「在哪里验证到什么程度」。真机结论来自 12-02 当天另一会话的账本
（`~/.agents/projects/Drel/LEARNINGS.md` LRN-20261202-001/002、`ERRORS.md` ERR-20261202-TF-SIGNIN），
本次会话没有重新跑真机；本机实测的部分在文末单独列出。

## 结论速览

| 项 | 状态 | 证据 | 还差什么 |
|---|---|---|---|
| 1. 真机快速登录（原生授权弹窗） | ✅ 真机通过 | LRN-20261202-001：打开 VOT → 原生授权 → 登录态工作台；杀掉重开不弹窗；VOT 打开时重启自动恢复登录态 | — |
| 1b. access token 过期自动续期 | ✅ 真机通过 | ERR-20261202-TF-SIGNIN：TF 168 覆盖安装后打开 VOT「直接续期 200、无授权弹窗」 | — |
| 1c. 服务端拒绝 refresh → 丢弃本地 grant → 重新授权 | 🟡 仅单测 | Drel `5451cb4`（`DrelOAuthBrokerTests` +42 行）；VOT `d9c361a`（PR #3，refresh 返回真正入库的一组 token） | 真机没有复现过 invalid_grant 自愈：需要服务端把 grant 置为失效后再打开 VOT，预期弹授权而不是死循环 |
| 2. `/oauth/pairing` 被当作无效/过期路由拒掉 | ✅ 已被新设计绕开 | 被拒的是签名推送路由信封（`HTMLAppLaunchRuntime.swift` `.invalidEnvelope`，"HTML app launch route is invalid or expired"）；Drel `92bd61c` 改为「未配对设备 → 原生授权弹窗」，不再依赖该信封 | 「迁移已有网页登录」（VOT `web/app.js` `claimDrelPairing`，`drel_param_pairing_request_id`）仍走带 pairingRequestId 的启动路由，真机未验 |
| 3. 离线真机点一下 VOT 回到 iPhone 主屏（12-01，一次） | 🔴 未定性 | 账本：未找到匹配的 Drel 崩溃报告；VOT 网页侧没有任何 `window.close()` / 退出类 `callNative`（代码实锤：`callNative` 只出现在 `authorization.fetch` / `authorization.request`），所以只能是 Drel **进程被结束** | 本次新增「会话退出哨兵」+ 下面的 Jetsam 取证清单；下次复现按清单取证即可定性 |
| 4. gyro Bridge v11 约 31 Hz | ✅ 已定性：网页主动请求的 30 Hz，不是瓶颈 | `bridge-gyro.v11.html:176/:281` 传 `interval: 0.033`；`WebSensorsHandler.swift:86` 原样透传；JS 侧无节流 | v12（30↔60 Hz 可切换）已准备好但未发布；真机 A/B 等用户点头 |

## 为什么「回主屏却没崩溃报告」最可能是 Jetsam

`CrashLogManager` 只在收到信号（SIGSEGV/SIGABRT…）或 NSException 时写崩溃文件。
Jetsam（内存回收）和 watchdog（主线程卡死 0x8badf00d）都是 SIGKILL 类结束，进程内没有任何处理机会，
所以本机 `Documents/crash_logs` 为空是正常的。iOS 自己会把这两类写进
「设置 → 隐私与安全性 → 分析与改进 → 分析数据」：

- `JetsamEvent-<pid>-<日期>-<时间>.ips`：开头是 `{"bug_type":"298", ...}`，里面按进程列 `name`、`rpages`、`reason`（`per-process-limit` 是单进程超限，`vm-pages-shortage` 是全机内存不够）。看 `Drel` / `com.webbridgekit.superapp` 有没有出现、`reason` 是什么。
- `Drel-<日期>-<时间>.ips`：系统级崩溃报告，watchdog 会写 `Termination Reason: ... WATCHDOG` 或 `Exception Type: EXC_CRASH (SIGKILL)`；有这个就是卡死，不是内存。
- 12-01 那次只查了「Drel 崩溃报告」一类，没有查 JetsamEvent，所以「没找到报告」不能推出「没崩溃」。

## 回主屏取证清单（下次真机复现时按顺序做）

1. 先在 Drel：设置 → 离线应用诊断 → 「会话异常退出」一节。有新记录 = 上个会话在前台时被结束（不是用户按 Home）；看「最近打开」是不是 VOT、「当时内存余量」是不是很小。
2. 同一页看「本机崩溃日志」条数。0 条 → 走第 3 步；≥1 条 → 用「复制当前诊断」把报告拷出来，里面带 callStack。
3. 手机 设置 → 隐私与安全性 → 分析与改进 → 分析数据，按时间找当天的 `JetsamEvent-*.ips` 和 `Drel-*.ips`，AirDrop 到 Mac 后 `grep -i -A3 drel`。
4. 复现步骤要带「点了哪里、页面处于什么状态（在线/离线包、是否有 gyro 游戏在跑）」；VOT 0.4.10.6 之前，收起的侧栏仍参与命中测试（VOT PR #4 / ERR-20261202-VOT-HIDDEN-NAV），点左边缘会误触隐藏菜单项，先排除这个。
5. 把 1–4 的结论回填到本文「结论速览」第 3 行。

## 会话退出哨兵（本次新增）

`SuperApp/Sources/Services/DrelSessionExitSentinel.swift`：

- `applicationDidBecomeActive` 写一个「前台标记」（含开始时间、版本号），`applicationDidEnterBackground` / `applicationWillTerminate` 清掉。
- 冷启动 `didFinishLaunching` 时如果标记还在，说明上个进程在前台时被结束且没进过后台 → 记一条「前台异常退出」（前台时长、最近打开的 HTML 应用、当时进程剩余可用内存 `os_proc_available_memory`），保留最近 10 条。
- 每次打开 HTML 应用（`OfflineAppDiagnosticsCoordinator.recordLaunchSuccess`）更新「最近打开的应用」。
- 已知误报：前台时手机重启/关机也会留标记（极少）；后台被系统回收不会留标记（已进过后台），这是正确的分类。
- UI 测试用 `simctl terminate` 杀前台进程，也会产生记录，属预期。

## gyro Bridge 频率

结论（代码实锤）：**31 Hz = 网页主动请求的 30 Hz + 计时抖动**，消息通道不是限制因素。

- 网页传 `interval: 0.033`：`test_resources/gyro/host/public/bridge-gyro.v11.html:176`（调试按钮）、`:281`（开始游戏）。
- 原生原样透传：`WebBridgeKit/Sources/Handlers/Device/WebSensorsHandler.swift:45`（`params["interval"] ?? 0.1`，默认 10 Hz）、`:86` `accelerometerUpdateInterval = interval`；每个样本一次主线程 `evaluateJavaScript("BarkBridge.receiveEvent(...)")`。
- JS 侧没有节流/合并，HUD 的 Hz 就是每秒收到的事件数（v11 `:226-245`）；游戏循环 60 fps 只读最新 `tilt`。
- 30 Hz 是有意选的基线：`docs/testing/results/drel-gyro-sensors/verification.md`（10-30 订阅协议 `startAccelerometer(33ms)`；Build 130「v8 真机复测：校准后 30Hz」）。没有省电方面的理由。
- 30→60 Hz 的收益只有约 8 ms 平均输入延迟（半个采样间隔），代价是 CoreMotion 唤醒和 IPC 翻倍；没有真机数据前不改默认值。

已准备好、未发布：分支 `codex/gyro-refresh-rate-toggle`（worktree `Drel-gyro-hz`，提交 `243584b`）

- v12 包 `bridge-gyro.v12.html`：调试面板新增「采样 30Hz」按钮，30↔60 切换（`localStorage["gyro-bridge-rate"]`，下一局生效，切换本身不发 bridge 调用）；校准改为 ≥1 s 且 ≥30 样本；面板收起时不再每个样本重写 DOM（v11 是 30 Hz 重写）。
- `package.json` 已更新 version 12 / entrypoint / sha256 / size（`50ccb07c…`，22010 字节，已复核一致）；`bridge-gyro.webmanifest` start_url → v12。UI 测试用到的按钮文案/ID 未动。
- 验证：`node --check` 通过；node DOM 桩跑 v12 脚本 16/16。未起模拟器，**未部署 gyro.drel.app、未登记网关**。

真机 A/B 步骤（发布 v12 后）

1. 装v12 → 开始游戏 → HUD Hz 应 ≈30±2。
2. 调试面板点「采样 30Hz」变成 60Hz → 再来一局 → 日志应出现 `interval:0.0167`、HUD Hz ≈60±4；若仍 ≈30，说明该机型 CoreMotion 把 interval 夹了上限，60 Hz 档无效。
3. 各玩 3 局比手感；说不出差别就保持 30 Hz 默认（改默认只动 `sampleInterval()` 一处常量出新包）。

顺手发现、未改：`gameOver()`（v11 `:398-407`）只停游戏循环、不停加速度计流，结束页仍 30 Hz 跑 IPC——这才是真省电点。网页不能自己发 `stopAccelerometer`：「允许一次」不入账（`HTMLAppRuntime.swift:349-350`），会在结束页再弹一次授权（`:729-743` 只有「始终允许」免弹窗）。干净修法在框架：把 `stop*` 子动作判为免授权 → 需框架发版 + Drel 钉版。

## 本机验证记录（2026-12-02）

- VOT：`node --test tests/drel-oauth.test.mjs tests/drel-transport.test.mjs tests/drel-web-contract.test.mjs tests/drel-offline-cors.test.mjs` → 24/24 通过（`e3dc8c1`）。
- Drel：GitHub CI 对 `main` = `93989f9` 的 CI（25m50s）、Build IPA（18m29s）、Self-hosted Runner Smoke 全部 success。
- 哨兵单测：`xcodebuild test -only-testing:DrelTests/DrelSessionExitSentinelTests`（iPhone 16 Pro / iOS 18.3 模拟器）→ 7/7 通过。
- 哨兵产物级：同一 Debug 包装进模拟器，前台 `simctl terminate` 两次后读 App 容器 `Library/Preferences/com.webbridgekit.superapp.plist`：`drel.sessionExit.history` 有 2 条记录（foregroundSeconds 8 / 9），新进程的 `drel.sessionExit.activeMark` 在。`lastOpenedAppID` 为空是因为没打开过 HTML 应用；`availableMemoryMB` 为空是因为模拟器里 `os_proc_available_memory()` 返回 0，真机才有值。
- 没做：真机复验 1c（invalid_grant 自愈）、回主屏复现、gyro 真机 A/B——都需要手机，见「还差什么」。
