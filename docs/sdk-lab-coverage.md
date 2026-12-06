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
- **设备体验**：体验室详情页有没有「调用」按钮（`demo`）。
- **示例应用**：`SDKLabExampleApps.apps(for:)` 有没有以它为主的示例页。

| # | 接口 | 分类 | 图标 | 单元测试 | 设备体验 | 示例应用 |
|---|---|---|---|---|---|---|
| 1 | `sensors` | 设备与传感器 | `compass` | FW `WebSensorsHandlerTests`（10）| 有（陀螺仪）| 有：陀螺充能、旋转指针 |
| 2 | `audioLevel` | 设备与传感器 | `mic` | FW `WebAudioLevelHandlerTests`（13）| 有 | 无 |
| 3 | `bluetooth` | 设备与传感器 | `wifi` | FW `WebBluetoothHandlerTests`（11）| 有（Store 未开放）| 无 |
| 4 | `getLocation` | 设备与传感器 | `map-pin` | FW `WebLocationHandlerTests`（9）、`WebGeolocationHandlerTests`（6） | 有 | 无 |
| 5 | `vibrate` | 界面与交互 | `vibrate` | FW `WebVibrationHandlerTests`（6）、`WebVibrateHandlerTests`（6）、`PayloadVibrateHapticTests`（12） | 有 | 无 |
| 6 | `haptic` | 界面与交互 | `hand` | FW `WebHapticHandlerTests`（12）、`PayloadVibrateHapticTests`（12） | 有 | 无 |
| 7 | `share` | 界面与交互 | `share-2` | FW `WebShareHandlerTests`（8）| 有 | 无 |
| 8 | `fullscreen` | 界面与交互 | `square-pen` | FW `WebLayoutHandlerTests`（13）、`LayoutHandlerTests`（5）、`WebBrowserParamsTests`（42） | 有 | 无 |
| 9 | `clipboard` | 界面与交互 | `clipboard` | FW `WebClipboardHandlerTests`（10）、`NavigationModalClipboardTests`（21） | 有 | 无 |
| 10 | `addToHomeScreen` | 界面与交互 | `layout-grid` | Drel `DrelHomeScreenScopeTests`（归属判定，12）；**动作本身无** | 有 | 无 |
| 11 | `open-web-preview` | 图片与网页 | `app-window` | Drel `DrelWebPreviewPolicyTests`（5）、`DrelWebPreviewHeaderDragTests`（4）| **无**（多步流程）| 无 |
| 12 | `runtime` | 运行环境 | `info` | Drel `SDKLabLogTests.testHostInstallsTheRuntimeContract`（仅体验室安装）| 有（读取）| 无 |
| 13 | `getCapabilities` | 运行环境 | `list-checks` | FW `WebJavaScriptBridgeTests`（37，其中 5 处断言 getCapabilities）、`SkillRegistryTests`（19）| 有 | 无 |
| 14 | `push` | 推送与审批 | `send` | Worker `official-push.test.js`（29）、`gateway-push-policy.test.js`（25）；FW `PushCipherContractTests`（9）| **无**（服务端接口）| 无 |
| 15 | `bark-push` | 推送与审批 | `bell` | 无专属；`gateway-push-policy.test.js` 覆盖 Bark 兼容路径 | **无**（服务端接口）| 无 |
| 16 | `approval-status` | 推送与审批 | `clock` | Worker `approval-loop.test.js`（2）| **无**（服务端接口）| 无 |
| 17 | `approval-response` | 推送与审批 | `circle-check` | Worker `approval-loop.test.js`（2）| **无**（服务端接口）| 无 |
| 18 | `route` | 应用路由与离线 | `arrow-right` | FW `HTMLAppRuntimeModelsTests`（3 条 route 用例）、Worker `html-app-route.test.js`（2）；Drel `DrelAppOpenFallbackTests`、`HTMLAppLaunchSlotTests` | **无**（宿主协议）| 无 |
| 19 | `app-link` | 应用路由与离线 | `external-link` | FW `DrelExternalAppLinkTests`；Drel `DrelTrustedAppLinkOpenerTests`（7）、`DrelUniversalLinkTests` | **无**（外部链接）| 无 |
| 20 | `offline` | 应用路由与离线 | `archive` | FW `HTMLAppOfflinePackageInstallerTests`（19）、`HTMLAppOfflineStaleFallbackTests`（18）、`WebPageOfflineCacheManagerTests`（12）；Drel `HTMLAppOfflineEndToEndTests` | **无**（宿主协议）| 无 |
| 21 | `captureScreenshot` | 图片与网页 | `scan-line` | FW `WebCaptureTests`（18）、`WebPhotoPickerPrivacyGuardTests`（1，相邻护栏）| 有 | 无 |
| 22 | `pickImage` | 图片与网页 | `image` | FW `WebMediaPickTests`（17）| 有 | 无 |
| 23 | `pickVideo` | 图片与网页 | `camera` | FW `WebVideoPickTests`（5 条**本地是红的**，见下）| 有 | 无 |

UI 测试（`SuperAppUITests`）里跟体验室直接相关的只有 `SDKLabNavigationTests`（3 条：
vibrate 调用、sensors 的授权面板、captureScreenshot 走完授权和标注编辑器）和
`GyroDebugTests`（合成倾斜驱动陀螺游戏）。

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

### 没有设备体验按钮的 8 个（已在一页写明触发方式，非遗漏）

`push`、`bark-push`、`approval-status`、`approval-response`（服务端接口）、
`route`、`offline`、`app-link`（宿主协议 / 外部链接）、`open-web-preview`（多步流程）。
这 8 个由 `SDKLabVerdictTests.testCatalogueEntriesAreWellFormed` 钉死名单。

其中 `push` 其实**可以**做按钮：体验室用页面的 `fetch` 调 `https://api.drel.app/push`
是服务端调用，不需要设备能力，只缺一个测试用的 device key。`app-link` 也可以用
`window.location = 'drel://…'` 试。这两个是下一步补按钮的候选。

### 没有示例应用的 21 个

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
