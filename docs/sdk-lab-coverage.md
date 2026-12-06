# SDK 体验室 · 覆盖清单

体验室 23 个接口各自的「图标 / 单元测试 / 设备体验按钮 / 示例应用」现状，
以及缺口。数据来自源码检索（2026-12-06，Drel main `dd65462`，WebBridgeKit-Framework `cfe3e6b`），
不是估计值；「无」表示在下面的检索范围内没有找到针对该动作的测试。

## 图标

图标是 Lucide id，必须是框架图标目录里真实存在的资源
（`WebBridgeKit-Framework/Sources/Theme/icons.xcassets`，1.5.5 起共 **78 个**，
不是 AGENTS.md 里写的 1703 个——Lucide 全集有 1703 个，仓库只收录了其中一部分）。
`SDKLabLogTests.testEveryEntryAndCategoryHasARealIcon` 对 23 个接口和 6 个分类逐个断言
`UIImage(lucideId:)` 非 nil，并断言图标表的键集合恰好等于接口 id 集合。

图标目录原有 73 个资源，其中 4 个是近义替代；WebBridgeKit 1.5.5（`tools/add-lucide-icons.py`，来源
`lucide-static@1.88.0`）补上了最贴切的 5 个（`map-pin` `vibrate` `hand` `zap` `external-link`），共 78 个，
体验室已换用：`getLocation`→`map-pin`、`vibrate`→`vibrate`、`haptic`→`hand`、`app-link`→`external-link`。

`route` 用 `arrow-right`、`app-link` 用 `link`，两者语义相近但可区分。

## 分类图标

| 分类 | Lucide id |
|---|---|
| 设备与传感器 | `compass` |
| 界面与交互 | `square-pen` |
| 图片与网页 | `image` |
| 运行环境 | `info` |
| 推送与审批 | `bell` |
| 应用路由与离线 | `link` |

## 逐接口覆盖

列说明：

- **单元测试**：针对该动作的专属测试文件。`FW` = WebBridgeKit-Framework 的 `Tests/`，
  `Drel` = 本仓库 `DrelTests/`，`Worker` = `infra/cloudflare/drel-api-proxy/test/`。
  只写真正断言该动作行为的文件；提到该动作名字但测的是别的东西的文件不算。
- **设备体验**：体验室详情页的调试按钮，括号里是形态（`SDKLabPresentation`）。
- **示例应用**：`SDKLabExampleApps.apps(for:)` 有没有以它为主的示例页。


23 个接口**全部**有调试按钮（PR #90 之前有 8 个没有）。UI 测试 `SDKLabNavigationTests`
覆盖其中五条端到端路径：示例面板调到 Bridge、免授权调用、截图进标注编辑器、80% 面板拖拽、
蓝牙读到适配器状态。`SDKLabExperienceTests` 逐项走完 23 个接口（见下面的「体验护栏」）。

| # | 接口 | 分类 | 图标 | 单元测试 | 设备体验 | 示例应用 |
|---|---|---|---|---|---|---|
| 1 | `sensors` | 设备与传感器 | `compass` | FW `WebSensorsHandlerTests`（10） | 有（点「开始」启动，三轴曲线） | 有：陀螺充能、旋转指针 |
| 2 | `audioLevel` | 设备与传感器 | `mic` | FW `WebAudioLevelHandlerTests`（13） | 有（按住录音 + 波形） | 无 |
| 3 | `bluetooth` | 设备与传感器 | `wifi` | FW `WebBluetoothHandlerTests`（11）、Drel `SDKLabBluetoothTests`（6）、`SDKLabBluetoothGateTests`（4，经真实 Bridge 的门禁） | 有（`bluetooth` 形态：一次点击 getState → startScan，按信号强度列出设备；Store 1.5.9 build 183 起开放，要真机才能扫描） | 无 |
| 4 | `getLocation` | 设备与传感器 | `map-pin` | FW `WebLocationHandlerTests`（9）、`WebGeolocationHandlerTests`（6） | 有（读取位置 + 复制坐标） | 无 |
| 5 | `vibrate` | 界面与交互 | `vibrate` | FW `WebVibrationHandlerTests`（6）、`WebVibrateHandlerTests`（6）、`PayloadVibrateHapticTests`（12） | 有 | 无 |
| 6 | `haptic` | 界面与交互 | `hand` | FW `WebHapticHandlerTests`（12）、`PayloadVibrateHapticTests`（12） | 有 | 无 |
| 7 | `share` | 界面与交互 | `share-2` | FW `WebShareHandlerTests`（8） | 有 | 无 |
| 8 | `fullscreen` | 界面与交互 | `square-pen` | FW `WebLayoutHandlerTests`（13）、`LayoutHandlerTests`（5）、`WebBrowserParamsTests`（42） | 有（隐藏 / 恢复体验室的导航栏和状态栏，「退出全屏」一键恢复） | 无 |
| 9 | `clipboard` | 界面与交互 | `clipboard` | FW `WebClipboardHandlerTests`（10）、`NavigationModalClipboardTests`（21） | 有（读取 / 写入） | 无 |
| 10 | `addToHomeScreen` | 界面与交互 | `layout-grid` | Drel `DrelHomeScreenScopeTests`（归属判定，12）、`SDKLabHostStepTests`（体验室的宿主添加流程，4）；**Bridge 动作本身无** | 有（宿主卡片：选一个已注册应用，以它的身份走宿主添加流程） | 无 |
| 11 | `open-web-preview` | 图片与网页 | `app-window` | Drel `DrelWebPreviewPolicyTests`（5）、`DrelWebPreviewHeaderDragTests`（4） | 有（半屏打开示例页 + SDK 调用序列） | 有（经示例面板） |
| 12 | `runtime` | 运行环境 | `info` | Drel `SDKLabLogTests.testHostInstallsTheRuntimeContract`（仅体验室安装）、`tools/test-drel-lab-page.mjs`（页面读取，不调桥） | 有（读取） | 无 |
| 13 | `getCapabilities` | 运行环境 | `list-checks` | FW `WebJavaScriptBridgeTests`（37，其中 5 处断言 getCapabilities）、`SkillRegistryTests`（19） | 有 | 无 |
| 14 | `push` | 推送与审批 | `send` | Worker `official-push.test.js`（29）、`gateway-push-policy.test.js`（25）；FW `PushCipherContractTests`（9） | 有（发送测试推送，用本机推送密钥） | 无 |
| 15 | `bark-push` | 推送与审批 | `bell` | 无专属；`gateway-push-policy.test.js` 覆盖 Bark 兼容路径 | 有（用 Bark 地址发送） | 无 |
| 16 | `approval-status` | 推送与审批 | `clock` | Worker `approval-loop.test.js`（2） | 有（查询审批状态） | 无 |
| 17 | `approval-response` | 推送与审批 | `circle-check` | Worker `approval-loop.test.js`（2） | 有（提交审批响应） | 无 |
| 18 | `route` | 应用路由与离线 | `arrow-right` | FW `HTMLAppRuntimeModelsTests`（3 条 route 用例）、Worker `html-app-route.test.js`（2）；Drel `DrelAppOpenFallbackTests`、`HTMLAppLaunchSlotTests` | 有（在 Drel 里打开） | 无 |
| 19 | `app-link` | 应用路由与离线 | `external-link` | FW `DrelExternalAppLinkTests`；Drel `DrelTrustedAppLinkOpenerTests`（7）、`DrelUniversalLinkTests` | 有（在 Drel 里打开） | 无 |
| 20 | `offline` | 应用路由与离线 | `archive` | FW `HTMLAppOfflinePackageInstallerTests`（19）、`HTMLAppOfflineStaleFallbackTests`（18）、`WebPageOfflineCacheManagerTests`（12）；Drel `HTMLAppOfflineEndToEndTests` | 有（离线打开所选应用） | 无 |
| 21 | `captureScreenshot` | 图片与网页 | `scan-line` | FW `WebCaptureTests`（18）、`WebPhotoPickerPrivacyGuardTests`（1，相邻护栏） | 有（截图并标注） | 无 |
| 22 | `pickImage` | 图片与网页 | `image` | FW `WebMediaPickTests`（17） | 有（选择图片） | 无 |
| 23 | `pickVideo` | 图片与网页 | `camera` | FW `WebVideoPickTests`（5 条**本地是红的**，见下） | 有（选择视频） | 无 |

## 前置条件

每个接口调用前要满足的条件（系统权限、真机、联网、已注册的应用、需要用户点击、最低 Drel 版本）只写在一处：
`SuperApp/Sources/Views/SDKLab/SDKLabCatalog+Preconditions.swift` 的 `SDKLabPreconditions.table`，
23 个接口各有一行，没有前置条件的显式写 `[]`。每一条都对着框架的 handler 或门禁写，依据写在行旁的注释里。

同一份声明出现在四个地方，文案逐字相同：

| 位置 | 怎么来 |
|---|---|
| App 接口详情页「设备体验卡」上方的黄色「使用前须知」 | `SDKLabPreconditionCallout.swift` 直接读表；VoiceOver 先读标题再逐行读 |
| 体验室网页（`docs/site/lab/v1/index.html`） | 宿主经 `prepare()` 的 context 注入 `preconditions`；详情页自己画了提示，所以同时传 `preconditionsSurface: "native"`，页面不重复画 |
| 中文开发指南、Bridge 参考、Skill 页、`SKILL.md` | `python3 tools/build-drel-lab-preconditions.py` 从表生成，写在 `lab-preconditions:start/end` 标记之间 |
| `skills.json` 的 `interfaces`（以及单个接口的 Skill 的 `preconditions`） | `node tools/build-drel-skills-index.mjs` 从 `docs/site/lab/v1/preconditions.json` 合并 |

门禁：

- `DrelTests/SDKLabPreconditionsTests`（本机 `xcodebuild test`）：每个接口都有结论；框架会向 iOS 请求权限的接口
  必须声明对应的 `systemPermission`，也不能声明框架不会弹的权限；文案长度；提示框正文对比度 ≥ 4.5:1；
  镜像文件与 Swift 表一致。
- `python3 tools/build-drel-lab-preconditions.py --check --framework ../WebBridgeKit-Framework`（CI）：同一组检查的
  可移植版本，权限对照直接从固定的框架源码推导，并确认生成物没有过期。`DrelTests` 不在 CI 里跑，所以这条才是 CI 的卡点。
- `node --test tools/test-drel-lab-page.mjs`（CI，体验室页面的回归）：在假 DOM 里跑页面的真实脚本，其中「使用前须知」几条确认提示框画在
  演示卡顶部、用的是发布出来的 `preconditions.json`、宿主说 `native` 时不重复画、没有前置条件时不画。
- `SDKLabPreconditionsUITests`（CI 冒烟）：浅色 / 深色各截三张图——需要麦克风权限的 `audioLevel`、需要真机的 `sensors`、
  无前置条件的 `runtime`。
- 验证口径：`sensors` 在模拟器上返回「Gyroscope not available」、`bluetooth` 返回 `available: false`，由 CI 冒烟里的
  `SDKLabNavigationTests`（`testGrantBasedActionRunsOnTheLabPageWithoutAsking`、`testBluetoothReadsTheAdapterStateOnTheLabPage`）每次断言；其余「模拟器做不到」的行（振动、触感、拍照、蓝牙、APNs）是代码和平台事实，未逐项实跑。剪贴板读取是否弹 iOS「允许粘贴」
  未证实：`WebClipboardHandler` 在 UI 测试环境下直接返回空串（`isTestEnvironment`），要在真机上手动验证。

改表之后要跑：`python3 tools/build-drel-lab-preconditions.py && node tools/build-drel-skills-index.mjs`。
新增 `other` 类型的标题时，要在工具的 `OTHER_SUMMARY` 里补一句英文摘要（英文文档页用），否则生成会报错。

## 体验护栏

`SuperAppUITests/SDKLabExperienceTests.swift` 把「每一项点下去都能体验」做成可执行断言，
接在 CI 的 `smoke-tests` job 里（与 `SDKLabNavigationTests` 同一轮）。

- **名单来自运行中的目录**：测试滚动读取 `sdkLab.directory` 每一行的
  `sdkLab.interface.<id>`，不在测试里抄名单。目录里有、期望表里没有 → 红；
  期望表里有、目录里没有 → 红。
- **逐项独立**：每个接口一次独立启动——从目录进详情页 → 触发主操作 → 等到
  `sdkLab.response` 不再是「等待调用」（单项 20 秒）→ 记下应答后终止 App，下一个接口
  从新启动的目录进入，互不残留状态。按住录音用 `press(forDuration:)`，另用页面的
  「点击开始 / 点击停止」证明 `Monitoring started` / `Monitoring stopped`；传感器流允许
  应答先于点击到达；分享面板、系统选图 / 选视频面板、截图标注编辑器、网页预览的宿主
  面板、`drel://app` 打开的沉浸式容器都走到「出现」为止，再关掉。
- **控件先滚进屏幕再点**：「使用前须知」会把设备卡片往下推，落在 Home 指示条区域的
  按钮点不动（`isHittable` 仍为真），测试按坐标把控件滚进安全区后才点击。拖动要从
  页面 WebView 以外的一段屏幕起手：落在 WebView 里的拖动是那个页面自己的手势，详情页
  的滚动视图不动。
- **先关掉自动化的噪声日志**：XCTAutomationSupport 每取一个无障碍属性都写一条 Default
  级日志，一次界面查询就是整棵界面树的快照（实测一次会话 14 分钟 518,271 行）；日志量
  太大时 libtrace 限流该进程（统一日志里出现 `QUARANTINED DUE TO HIGH LOGGING VOLUME`），
  关掉之前同一套用例跑不完 23 项，关掉之后跑完。CI 的 smoke job 在准备步骤执行
  `xcrun simctl spawn <udid> log config --mode level:off --subsystem com.apple.dt.xctest`
  （不需要 sudo，只作用于这一台模拟器），收尾步骤用 `log config --reset --subsystem …`
  恢复默认。这个设置在模拟器关机再开机后仍然生效（实测），所以本地跑完也要执行第二步；
  恢复要用 `--reset`（回到 `INFO PERSIST_DEFAULT`），`--mode level:default` 不是原状。
- **定向重跑**：`TEST_RUNNER_SDK_LAB_ONLY=push,bark-push xcodebuild test …` 只跑列出的
  接口（名单仍按目录校验）。
- **判定**：出参不含 `error` / `cancelled` / `not enabled` / `未开放` /
  `rejected` / `denied` / `unauthorized`，并且 `success == true`（`runtime` 是页面
  全局、`captureScreenshot` 的字段在顶层，按字段判）或带表里写明的字段。表以外的结果
  一律失败。
- **模拟器预期表**（写在测试的 `expectations` 里，每条都有实测出参作依据）：
  - `sensors`：模拟器没有陀螺仪，宿主如实拒绝 `{"error":"Gyroscope not available"}`。
  - `bluetooth`：CoreBluetooth 在模拟器不可用，`getState` 返回 `success:true`、
    `available:false`（`state` 为 `unknown` 或 `unsupported`）；不断言 `startScan`。
  - `vibrate` / `haptic`：调用成功，模拟器没有体感。
  - `push` / `bark-push`：模拟器拿不到 APNs 令牌，服务端回 HTTP 404
    `no paired recipient`；`approval-status` / `approval-response` 回 HTTP 401
    `Invalid device key`。请求、鉴权头和跨域都走到了服务端，已配对的真机是成功体。
  - `route` / `app-link` / `offline`：`drel://app` 交给 Drel，应用在沉浸式容器里打开
    （页面本身拿不到应答）。Drel 用「无法打开…」拒绝算失败，原因写进结果行。
    `offline` 的链接不带 route，由应用自己声明的起始路由打开。链接里带了应用没有声明
    的 route（旧页面把 startURL 当 route 传）时，宿主回
    `HTML app launch route is invalid or expired`，这是校验应有的结果。
- **证据**：每个接口附出参原文与截图，每完成一项就在测试日志里打印一行
  `SDK-LAB-ROW`（被中断也能看到已完成的项），结束时打印 `SDK-LAB-EXPERIENCE-TABLE`。
- **先确认跑的是哪一份页面**：体验室页面由站点提供，测试不校验页面版本。要验证仓库里
  的页面改动，就把它放到本机静态服务器上，把体验室页面地址临时指过去，并且盯着服务器
  日志：每次启动加载详情页都应该有一条来自模拟器的请求。哪一次运行里没有这条请求，
  那一次跑的就不是仓库页面：体验室的 WebView 用非持久数据存储、每次都重新取页面
  （`SDKLabBridgeHost`：`.nonPersistent()` + `reloadIgnoringLocalCacheData`），服务器不在线时
  卡片显示「体验页面加载失败」（实测），不会拿缓存顶替，所以没有请求就只剩一种可能——
  加载的是线上页。2026-12-06 有一次运行就是这样：线上还是把 startURL 当 route 的 2.2.0，
  `offline` 被拒，我一度把它当成了间歇故障。

第一轮全量体检（2026-12-06）查出并修掉：`maxDimension` 以字符串发出、入参 / 出参把 0.1
打印成 17 位、`runtime` 被当成桥接动作（线上回 `Command not allowed: runtime`）、传感器
按钮在没启动时就写着「停止」、`addToHomeScreen` 在体验室页面必然被拒、`fullscreen`
调用成功但页面没有变化、`offline` 把 startURL 当 route 传给 `drel://app` 以致每次都被拒、
`SDKLabNavigationTests` 三条用例还在找「调用」开头的按钮。

## 缺口

### 没有专属单元测试的动作

- **`addToHomeScreen`**：框架的 `WebAddToHomeScreenHandler` 没有任何测试文件
  （`rg -l addToHomeScreen WebBridgeKit-Framework/Tests` 为空）。Drel 侧只有归属判定
  （`DrelHomeScreenScopeTests`）和目录护栏，动作本身的参数校验（`reason` 必填）、
  `placement: phoneHomeScreen` 分支、`alreadyPresent` / `added` 返回值都没有测试。
- **`runtime`**：只有「体验室装了运行时契约」一条，`DrelWebRuntimeContract` 自身的
  字段（`appVersion`、`buildNumber`、`bridgeVersion`、`isOfflinePackage`、`presentation`、
  `viewport`）没有断言。框架里 `runtimeBootstrapScript` 只在 `WebBrowserParamsTests` 里被提到。
- **`open-web-preview`**：Drel 侧策略和拖拽有测试（9 条），但 SDK 侧的
  `docs/sdk/drel-web-preview.v1.js`（能力协商、`open`/`close`/`ready` 回调语义）
  没有自动化测试；VOT 会话当时是用 Chromium 模拟宿主手测的。

### 没有调试按钮的接口

无（PR #90 起 23/23）。服务端接口用本机推送密钥真发、宿主协议用 `drel://app` 真跳、网页预览
打开示例面板并打印 SDK 调用序列。`drel://` 在体验室 WKWebView 里的跳转、`push` 的跨域
请求都已由 `SDKLabExperienceTests` 走通（见「体验护栏」）。

### 没有示例应用的 21 个（仍是最大缺口）

只有 `sensors` 有示例页（陀螺充能、旋转指针）。按「用户能立刻感知效果」排序，建议补：

1. `vibrate` / `haptic` — 一个「节拍器」页：不同 style 的触感连成节奏。
2. `captureScreenshot` — 一个「找不同」页：故意画错的 UI，让用户截图标注后交回。
3. `clipboard` — 一个「剪贴板中转」页：写入一段文字再读回来。
4. `pickImage` — 一个「图片压缩对比」页：选图后显示原图和压缩后的大小。
5. `getLocation` — 一个「我在哪」页：显示坐标和精度（不接地图 SDK）。
6. `audioLevel` — 一个「音量条」页：实时柱状图。
7. `fullscreen` — 一个「沉浸阅读」页：一段长文，按钮切换全屏。
8. `addToHomeScreen` / `share` — 需要一个已注册的应用身份，示例页本身可以作为
   那个应用（体验室的示例都在 `drel.app/lab/examples/` 下，目前不被任何 manifest 认领）。

### 存量红灯

- 框架 `WebVideoPickTests` 5 条在本地是红的：用例期望 `preset: "1080p"`，实现只认
  `p1080`；`isExportSupported` 这个测试桩处理器从不查询。框架 CI 的单测从 2026-12-04
  起因模拟器创建失败而空跑（报 success），所以没人发现。框架 PR #26 在修 CI 空跑。
- 框架对外 Schema（`HandlerMetaRegistry+Media.swift`）仍公布 `1080p` / `720p`，
  与解析器不一致；Drel 目录已在 #74 改成 `p1080` / `p720`，框架侧根因还在。
