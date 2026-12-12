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
| 2 | `audioLevel` | 设备与传感器 | `mic` | FW `WebAudioLevelHandlerTests`（13） | 有（按住录音 + 波形） | 有：音量条 |
| 3 | `bluetooth` | 设备与传感器 | `wifi` | FW `WebBluetoothHandlerTests`（11）、Drel `SDKLabBluetoothTests`（6）、`SDKLabBluetoothGateTests`（4，经真实 Bridge 的门禁） | 有（`bluetooth` 形态：一次点击 getState → startScan，按信号强度列出设备；Store 1.5.9 build 183 起开放，要真机才能扫描） | 无 |
| 4 | `getLocation` | 设备与传感器 | `map-pin` | FW `WebLocationHandlerTests`（9）、`WebGeolocationHandlerTests`（6） | 有（读取位置 + 复制坐标） | 有：我在哪 |
| 5 | `vibrate` | 界面与交互 | `vibrate` | FW `WebVibrationHandlerTests`（6）、`WebVibrateHandlerTests`（6）、`PayloadVibrateHapticTests`（12） | 有 | 有：触感节拍器（节拍垫 + 跟拍） |
| 6 | `haptic` | 界面与交互 | `hand` | FW `WebHapticHandlerTests`（12）、`PayloadVibrateHapticTests`（12） | 有 | 有：触感节拍器（节拍垫 + 跟拍） |
| 7 | `share` | 界面与交互 | `share-2` | FW `WebShareHandlerTests`（8） | 有 | 无 |
| 8 | `fullscreen` | 界面与交互 | `square-pen` | FW `WebLayoutHandlerTests`（13）、`LayoutHandlerTests`（5）、`WebBrowserParamsTests`（42） | 有（隐藏 / 恢复体验室的导航栏和状态栏，「退出全屏」一键恢复） | 有：沉浸阅读 |
| 9 | `clipboard` | 界面与交互 | `clipboard` | FW `WebClipboardHandlerTests`（10）、`NavigationModalClipboardTests`（21） | 有（读取 / 写入） | 有：剪贴板中转 |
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
| 21 | `captureScreenshot` | 图片与网页 | `scan-line` | FW `WebCaptureParameterTests`（16）、`WebCaptureDeliveryTests`（23，含 notes 三 blob 与四种模式）、`WebCaptureNotesComposerTests`（7）、`WebPhotoPickerPrivacyGuardTests`（1，相邻护栏） | 有（截图并标注，列出 notes / 合成图 / 原图有无） | 有：找不同（列出编号说明与合成图） |
| 22 | `pickImage` | 图片与网页 | `image` | FW `WebMediaPickTests`（17） | 有（选择图片） | 有：图片压缩对比 |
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
| 示例应用页（`docs/site/lab/examples/<id>/v1/index.html`）顶部的「使用前须知」 | 只抄与该示例有关的条目，每行带 `data-source="<接口>:<序号>"`；`tools/test-drel-lab-examples.mjs` 逐行对照 `preconditions.json` |

门禁：

- `DrelTests/SDKLabPreconditionsTests`（本机 `xcodebuild test`）：每个接口都有结论；框架会向 iOS 请求权限的接口
  必须声明对应的 `systemPermission`，也不能声明框架不会弹的权限；文案长度；提示框正文对比度 ≥ 4.5:1；
  镜像文件与 Swift 表一致。
- `python3 tools/build-drel-lab-preconditions.py --check --framework ../WebBridgeKit-Framework`（CI）：同一组检查的
  可移植版本，权限对照直接从固定的框架源码推导，并确认生成物没有过期。`DrelTests` 不在 CI 里跑，所以这条才是 CI 的卡点。
- `node --test tools/test-drel-lab-page.mjs`（CI，体验室页面的回归）：在假 DOM 里跑页面的真实脚本，其中「使用前须知」几条确认提示框画在
  演示卡顶部、用的是发布出来的 `preconditions.json`、宿主说 `native` 时不重复画、没有前置条件时不画。
- `node --test tools/test-drel-lab-examples.mjs`（CI，示例应用页的回归）：示例页里的「使用前须知」必须逐字等于
  `preconditions.json` 里对应的条目，凡是能让调用失败或没有效果的条目（真机、系统权限、最低版本、模拟器要先设定位置、
  只在前台采集等）都必须列出，「需要用户点击」可列可不列，「网页应用需先声明…」那一条不列（体验室页面由 Drel 担保）。
- `SDKLabPreconditionsUITests`（CI 冒烟）：浅色 / 深色各截三张图——需要麦克风权限的 `audioLevel`、需要真机的 `sensors`、
  无前置条件的 `runtime`。
- 验证口径：`sensors` 在模拟器上返回「Gyroscope not available」、`bluetooth` 返回 `available: false`，由 CI 冒烟里的
  `SDKLabNavigationTests`（`testGrantBasedActionRunsOnTheLabPageWithoutAsking`、`testBluetoothReadsTheAdapterStateOnTheLabPage`）每次断言；其余「模拟器做不到」的行（振动、触感、拍照、蓝牙、APNs）是代码和平台事实，未逐项实跑。剪贴板读取是否弹 iOS「允许粘贴」
  未证实：`WebClipboardHandler` 在 UI 测试环境下直接返回空串（`isTestEnvironment`），要在真机上手动验证。

改表之后要跑：`python3 tools/build-drel-lab-preconditions.py && node tools/build-drel-skills-index.mjs`。
新增 `other` 类型的标题时，要在工具的 `OTHER_SUMMARY` 里补一句英文摘要（英文文档页用），否则生成会报错。
改表之后示例页里的提示行会过期：`node --test tools/test-drel-lab-examples.mjs` 会逐行报出是哪一行，
照着 `preconditions.json` 改回页面里对应的 `.warn-row` 即可。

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

### 示例应用：9 个接口有了，13 个还没有

第一批 7 个示例页（分支 `codex/sdk-lab-examples-batch1`）按「用户能立刻感知效果」补上了 8 个接口，加上原有的 `sensors`：

| 示例页 | 接口 | 做什么 |
|---|---|---|
| `haptic-metronome` 触感节拍器 | `vibrate` `haptic` | 跟着节拍点圆垫，一小节四种触感；七种 style 逐个试；一段长振动 |
| `spot-the-bug` 找不同 | `captureScreenshot` | 一张有 3 处错误的订单页，截图进标注界面圈出来，图片交回页面 |
| `clipboard-relay` 剪贴板中转 | `clipboard` | 写入一段文字，再读回来比对 |
| `image-compress` 图片压缩对比 | `pickImage` | 选图或拍照，显示尺寸、体积和相对原图的百分比 |
| `where-am-i` 我在哪 | `getLocation` | 坐标与精度，不接地图 SDK |
| `sound-meter` 音量条 | `audioLevel` | 按住采集，28 根柱子显示音量 |
| `immersive-reading` 沉浸阅读 | `fullscreen` | 一篇长文，按钮切换网页容器全屏 |

还没有示例应用的 13 个接口：`bluetooth`、`share`、`addToHomeScreen`、`runtime`、`getCapabilities`、
`push`、`bark-push`、`approval-status`、`approval-response`、`route`、`app-link`、`offline`、`pickVideo`。
其中 `addToHomeScreen` / `share` 需要一个已注册的应用身份，示例页本身可以作为那个应用
（体验室的示例都在 `drel.app/lab/examples/` 下，目前不被任何 manifest 认领）；服务端接口（`push`、审批）
需要本机推送密钥，适合复用体验室页已经注入的上下文。

#### 示例页的约定

- 一个示例一个目录 `docs/site/lab/examples/<id>/v1/index.html`，单文件、无外部依赖、离线可用、深色模式，
  `viewport-fit=cover`，底部安全区由页面自己预留；不使用 emoji，图标用内联 SVG。
- 页面顶部：一句说明、一行「示例应用 · 下滑可关闭，标题栏上推可全屏」、黄色的「使用前须知」。
  容器顶部预留 60px，避开全屏时左上角 44pt 的「显示标题栏」悬浮按钮（#105；此前它压在大标题的第一个字上）。
- 末尾有一个 `role="status"` 的 `#status`：宿主拒绝、没有桥（页面在普通浏览器里打开）、用户取消，都写在这里，
  按钮立刻恢复可用，不会卡住。
- **一次点击只发一次受保护调用。** 桥的手势门一次触摸只放行一次（`WBKUserGestureRecognizer.consumeRecentUserGesture`
  消费后清空，1.5 秒内有效），所以节拍器不能靠定时器触发触感、剪贴板的「写入」和「读取」是两个按钮。
  定时器只负责画面，原生调用全部来自点击。
- 参数用原生类型：数字是数字、布尔是布尔（`vibrate({ duration: 4000 })`、`fullscreen({ enabled: true })`）。
- **回执形状以 handler 为准。** `captureScreenshot` 成功时字段在顶层（`url` / `width` / `height` / `size` / `format` /
  `lossless` / `expiresAt`，没有 `success`，也没有 `data`），取消是 `{ status: cancelled }`；`pickImage` 则包在 `data.files` 里。
  #100 部署后实测：「找不同」按 `result.data.url` 读，每次截图都显示「宿主没有返回图片。」——假宿主当时喂错了形状。
  页面现在两种形状都读，假宿主按真形状喂，并在修复 PR（#104）里改掉。
- **示例页以宿主的回执为准。** 页面按文档发参数，并读回宿主实际执行的值（`data.style` / `data.duration`）；
  回执和请求不一致时，状态行用黄色写「请求 heavy（重）；以下为 Drel 实际执行的参数：style = medium（中）」，
  不把没发生的效果显示成发生了。写这批页面时钉住的框架（`9c9572f`，1.5.7 及更早）经桥调用 `haptic` / `vibrate`
  就属于这种情况：`style` 和 `duration` 被忽略，回执恒为 `medium` / `1000`（2026-12-06 iOS 18.3 模拟器实测）。
  **已由 WebBridgeKit 1.5.8 修复（框架 #32，Drel #99）**，回执与请求一致，这行说明不再出现；
  1.5.8 把 `duration` 封顶在 10000 毫秒，超出时回执仍是不同的值，所以这段逻辑保留。

#### 示例页的门禁

| 门禁 | 在哪跑 | 管什么 |
|---|---|---|
| `tools/test-drel-lab-examples.mjs` | CI（`repo-conventions`），`node --test`，不起浏览器 | 注册表 ↔ 磁盘 ↔ 接口目录三方互查；`build-drel-lab-site.sh` 的清单；本文件的「示例应用」列；每页的基线（离线、深色、安全区、顶部 56px 留白、单个内联脚本、标题与注册名一致）和「使用前须知」逐行对照；7 个页面共 64 条行为用例（假 DOM + 框架真实的 `bridgeScriptSource`） |
| `DrelTests/SDKLabExampleAppsTests` | 本机 `xcodebuild test` | 同一组三方互查（注册的页面必须存在、磁盘上的页面必须注册、接口必须真实存在），外加对坏样本的断言 |

坏样本（2026-12-06 实跑）：删掉 `where-am-i/v1/index.html`、在磁盘上放一个没注册的 `orphan-demo`、
从注册表里去掉 `sound-meter`，三种情况 `node --test` 都退出 1，并指名道姓报出是哪一项；恢复后退出 0。

#### 宿主侧为示例页补的两处

- 示例面板自己建 `WKWebViewConfiguration`，原来没有注册 `wbk-blob` 的 scheme handler，
  `pickImage` / `captureScreenshot` 交回的临时地址在面板里显示不出来。`DrelHostPageViewController.makeWebView`
  现在注册 `WebBlobURLSchemeHandler`；`DrelHostPageFullscreenTests.testThePageWebViewShowsABlobImageAndReportsAMissingOne`
  在模拟器里真的加载一张暂存图片。体验室页面自己的 WebView（`SDKLabBridgeHost`）是另一份配置，#100 部署后
  实测同样缺这个注册：`captureScreenshot` / `pickImage` 的卡片里尺寸、格式都对，图片是一块空白
  （2026-12-06 模拟器截图）。`SDKLabBridgeHost` 现在注册同一个 handler；
  `SDKLabBridgeHostBlobTests` 在体验室真实的 WebView 和导航策略下加载一张暂存图片——去掉那一行注册，
  这条用例变红（`the staged picture decoded with a real width: 0`），实测过。
- `fullscreen` 动作只发 `webBridgeKitFullscreenChanged` 通知，原来只有框架自己的浏览器控制器响应，
  在示例面板里调用会成功返回却什么都不变。`DrelHostPageViewController+Fullscreen.swift` 让面板响应自己页面的通知：
  进入时收起标题栏和状态栏、整屏留给页面，左上角留一个「显示标题栏」的箭头；退出时恢复到进入前的档位。
  面板只监听自己那个 web view 的通知；体验室页面自己的 WebView 由 #98 的 `SDKLabFullscreenSupport`
  （`SDKLabBridgeHost.onFullscreen`）响应，两处互不相干。
  #100 部署后实测出两个问题，#105 修掉：进入全屏时状态栏没有收起（UIKit 在 `presentation` 更新**之前**被询问，
  读到的还是半屏），现在改为档位落定之后再问；示例页写着「下滑可关闭」，面板却只能在两个档位之间切换，
  现在半屏档位把标题栏继续下拉超过 120pt（或到达 80% 线后以 ≥ 1400pt/s 松手）就关闭，走与关闭按钮相同的路径，
  全屏档位下拉只回到 80%。

### 全屏（`fullscreen`）的三个缺口

- **事件只有页面 → 宿主一个方向。** 框架的 `WebFullscreenHandler` 只发 `webBridgeKitFullscreenChanged` 通知并回
  `{ fullscreen }`，宿主不会告诉页面全屏变了。实测（2026-12-07，iOS 18.3 模拟器）：沉浸阅读进入全屏后把面板拖回半屏，
  页面仍显示「退出全屏」和「已进入全屏」。处理中：WebBridgeKit 1.5.10 新增 `onFullscreenChange`
  （`{ enabled, source: 'page' | 'host' }`，走既有的 `receiveEvent` → `bark_onFullscreenChange`），
  Drel 的示例面板在被手势 / 「恢复半屏」带回半屏时发 `{ enabled: false, source: 'host' }`，
  `immersive-reading` 据此把按钮文案同步回「全屏阅读」。
- **VOT 网页预览面板不响应 `fullscreen`，而且预览里的网页调不了它。** `DrelWebPreviewViewController` 的 WebView
  是隔离配置：没有桥脚本、没有任何 message handler（见 `docs/sdk/drel-web-preview.v1.md`）。半屏 / 全屏由发起预览的
  父页面在 `open({ presentation })` 时选择。**待决（需产品决定）**：要不要给被预览的网页开一个只含 `fullscreen`
  的最小入口（例如 `window.DrelWebPreview`，不注入 `BarkBridge`、不碰会话与 cookie）——这会改变用户亲自定的
  「预览页不获得宿主特权」边界，拍板之前不做。
- **全屏档位从标题栏下拉，在模拟器上到不了手势（需真机）。** 实测（2026-12-07）：面板在全屏档位时，从标题栏
  （屏幕顶部约 60–110pt）下拉——快甩、慢拖、两个起点——面板都不动；把面板直接上推到全屏再下拉也一样。
  已排除：状态栏显示 / 隐藏、标题栏置顶于网页视图之上、#105 的改动（修复前同样复现）。半屏档位下拉正常。
  单测 `testDraggingDownFromFullscreenRestoresTheSheet` 是绿的，因为单测直接注入手势状态、不经过真实触摸。
  真机上是否可靠没有验证。

### 存量红灯

- 框架 `WebVideoPickTests` 5 条在本地是红的：用例期望 `preset: "1080p"`，实现只认
  `p1080`；`isExportSupported` 这个测试桩处理器从不查询。框架 CI 的单测从 2026-12-04
  起因模拟器创建失败而空跑（报 success），所以没人发现。框架 PR #26 在修 CI 空跑。
- 框架对外 Schema（`HandlerMetaRegistry+Media.swift`）仍公布 `1080p` / `720p`，
  与解析器不一致；Drel 目录已在 #74 改成 `p1080` / `p720`，框架侧根因还在。
