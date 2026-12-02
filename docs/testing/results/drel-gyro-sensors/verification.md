# Drel sensors 受管动作验证（陀螺仪游戏实验线）

日期：2026-10-30

## 变更

`sensors` 成为容器第 8 个受管动作（`HTMLAppControlledAction.sensors`）：
原始 CoreMotion 数据无系统隐私语义，归入展示类（`isGrantBasedAction ==
false`）——签名清单声明即可用，无授权面板、无系统弹窗。原生
`WebSensorsHandler`（加速度计/陀螺仪订阅 + `receiveEvent` 事件流）已存在，
本变更只放开白名单与能力映射。

## 验证

```text
Drel 模拟器构建:        green（策略三处穷举 switch 全通过编译）
激活门禁（gyro.offline）: 2 passed（新清单形状含 capabilities_v2
                          sensors 声明，手机端签名往返无损）
线上注册:              全局 + 私有（deviceKey 绑定）v3 均签名成功
策略单测:              testSensorsIsAControlledActionMappedToMotion
                       （WebBridgeKit-Framework/Tests/ModelsTests）
```

## 配套实验资产

- 陀螺仪躲避游戏双版本（`test_resources/gyro/`），托管 `gyro.drel.app`
  （Workers assets；workers.dev 域名在国内不可达，改用自定义域）；
- Web 版（DeviceOrientation）已在真机证明事件可达（用户实测有舵感，
  校准缺陷已修：方差门控 + 死区 + 解包裹，v3）；
- Bridge 版改为订阅协议（status → startAccelerometer(33ms) →
  receiveEvent），manifest 声明 `gyro-tilt-steer`（appSession）。

## 待真机（随下个 TestFlight 构建）

- 当前线上构建仍拒绝 `sensors`（白名单旧），HUD 显示
  「Bridge 拒绝 sensors → 触屏模式」为预期；
- 新构建上预期：开游戏 → 自动订阅 → HUD「Bridge 加速度计 ✓ 已校准」，
  无任何弹窗。

## 后续迭代（同实验线，2026-10-30）

- 首个真机数据点：DeviceOrientation 事件在 Drel 的 WKWebView 内可达
  （用户实测有单侧舵感），但校准基线缺陷导致单向锁死 → v3 修复
  （方差门控 + 死区 + 解包裹）。
- v5：Web 版改用 `accelerationIncludingGravity.x`（gamma 轴只在平持姿势
  对应左右倾斜，竖持无效——用户实测坐实）；Bridge 版订阅调用并进
  「开始游戏」手势（受管动作要求触碰后 1.5 秒内发起且手势一次性消耗）。
- 首页卡片新增离线能力双态云徽章：灰「云+下载箭头」= 支持离线未安装；
  绿实心云 = 已安装（`isOfflineCapable` / `isOfflineInstalled`）。
  Web 版应用已按用户决策下架（DeviceOrientation 路线弃用），Bridge 版
  v5 保留（离线包 v5）。

## v7 调试页、Simulator 与返回路径（2026-10-31）

### 根因

- 游戏循环和触摸兜底本身可用；Device/Simulator 的失败点是 Drel 1.5
  的 `DREL_V2_MANAGED_ACTIONS_ONLY` 白名单漏了 `sensors`，调用在进入
  `WebSensorsHandler` 前就被宿主拒绝。
- v7 调试页放在 HUD 内，但初始开始遮罩层级高于 HUD，按钮看得见却点不到。
  v7 已把 HUD 提到遮罩之上，调试入口在开始页即可操作。
- “浏览全部应用”是由隐藏了导航栏的 App Center 推入的子页面。关闭网页后
  虽然回到应用列表，但列表没有明确的返回入口。现在列表会在
  `viewWillAppear` 恢复导航栏，并提供 `pwaCatalog.back`「返回我的应用」。

### v7 调试能力

- 显示页面 URL、BarkBridge、`callNative` / `receiveEvent`、Bridge 版本、
  app ID、离线模式和事件计数。
- 可查询加速度计/陀螺仪状态、启动/停止加速度计、清空日志。
- 可注入“左倾 / 回中 / 右倾”虚拟倾斜；真实设备无传感器事件时仍能验证
  游戏循环、输入平滑和渲染，但虚拟倾斜不作为真机传感器证据。

### 线上资产

```text
entry:                  https://gyro.drel.app/bridge-gyro.v7.html
entry SHA-256:          aff9567ff3b9064d139419f7ab22f43dfc763a248c37b2a7eed4d5a8c6fe6929
entry size:             18329 bytes
resource manifest SHA:  39b54def06c2cc7330251805385b3a43fd48483fe01d67840b1b28dc063060f3
web manifest SHA:       97e646258f965555523e526a5ef0a20c248e717ebc13effe128bdf2db229b1c5
signed parent cache:    7
signed action:          sensors / gyro-tilt-steer / appSession
signing key:            gw-2026-09-15
```

### Simulator 结果

```text
device:                 Nearo iPhone 13 QA (iOS 18.3.1 Simulator)
UI tests:               3 passed, 0 failed
  GyroDebugTests:       1/1
  PWAAppCatalogTests:   2/2
Drel15Release build:    BUILD SUCCEEDED
CI/design lint:         0 errors, all checks passed
v2 action policy:       PASS
```

实测：

- `传感器调试`可打开；`查询传感器`返回成功，页面显示
  `accelerometer:false`、`gyroscope:false`，没有出现
  `Action is not enabled by host policy`；
- `启动加速度计`调用到达原生层，事件计数仍为 0；模拟器没有可用的真实
  倾斜事件流，不能替代真机校准/体感验收；
- `模拟右倾`后开始游戏，得分从 0 推进到 23，证明游戏循环正常；
- 从“浏览全部应用”打开 Web App 后，专用 `×` 回到应用列表；
  `pwaCatalog.back` 再回到“我的应用”。

### 截图

（截图 `gyro-v7-simulator-debug-panel.png` 保留在内部记录）

（截图 `gyro-v7-simulator-synthetic-game.png` 保留在内部记录）

（截图 `catalog-returned-to-my-apps.png` 保留在内部记录）

## Build 130 真机与 v8 热修（2026-10-31）

Build 130 已通过 tag `v1.5.0+130` 上传 TestFlight：GitHub Actions
`41181799571`，`processingState=VALID`，
`internalBuildState=IN_BETA_TESTING`。iPhone 13（iOS 18.7.3）安装后设置页
显示 `Drel v1.5.0 (Build 130)`。

130 的 v6 页面先完成原生传感器证明：校准成功、31Hz、游戏结束显示
`传感器：bridge`。随后发现 v7 调试封装把 `startAccelerometer` 转发时漏了
`action` 字段，导致返回状态成功但未启动流。v8 只热修线上夹具：

```text
entry:                  https://gyro.drel.app/bridge-gyro.v8.html
entry SHA-256:          3d9f1769fcd5de493dc7d39a4d5f0213a289c25882de906b5db9840284f84a1b
entry size:             18346 bytes
resource manifest SHA:  621d1381a753b4dd1e8520be5f24f4ee9ad6e86ccf746cb50b355bd835014215
signed cache version:   8
deviceKey shadow:       refreshed to v8
```

v8 真机复测：开始后 18Hz，校准后 30Hz，游戏结束显示 `传感器：bridge`。
从“浏览全部应用”打开后，`×` 回到应用列表，`返回我的应用`回到我的应用。

（截图 `iphone-130-settings-build.jpg` 保留在内部记录）

（截图 `iphone-130-gyro-v8-bridge.jpg` 保留在内部记录）

## v12：采样率可切换 + 校准按时间门控（2026-12-02）

### 31Hz 从哪来（代码实锤）

- 网页两处 `startAccelerometer` 都传 `interval: 0.033`（v11 第 176、281 行）→ 30Hz 请求值；
  真机 HUD 显示 31Hz = 30Hz + 计时抖动，不是链路瓶颈。
- 原生 `WebSensorsHandler.swift:45/86` 把 JS 的 `interval` 原样写给
  `CMMotionManager.accelerometerUpdateInterval`（未传则默认 0.1s = 10Hz），每个样本在主线程
  经 `evaluateJavaScript("BarkBridge.receiveEvent(...)")` 直送（149–153 行），JS 侧不节流、不合并。
- 游戏循环 60fps（`requestAnimationFrame`）只读最新 `tilt`，输入延迟上限 = 1 个采样间隔。
- 30Hz 是有意的：v8 起真机基线「校准后 30Hz」（上文 Build 130 一节）。

### v12 改了什么（`test_resources/gyro/host/public/bridge-gyro.v12.html`，默认行为不变）

1. **采样率开关**：调试面板新增「采样 30Hz」按钮，切换 30↔60Hz，偏好存
   `localStorage["gyro-bridge-rate"]`，下一次「开始游戏」生效。切换本身不发 bridge 调用——
   「允许一次」授权下每次 `sensors` 调用都会再弹面板（`HTMLAppRuntime.swift:729–743`），
   所以网页里**不能**在结束页发 `stopAccelerometer`。
2. **校准按时间门控**：≥1 s 且 ≥30 样本才评估（原为 30 样本即评估）。30Hz 下等价；
   60Hz 下校准不会被缩短到 0.5 s。
3. **调试 DOM 限频**：面板收起时事件流不再每个样本重写 `#debugFacts`（原先 30 次/秒），
   面板打开时限 10Hz。减少纯 JS/DOM 开销，对「面板开着玩」的延迟有帮助。

node 桩验证 16/16：默认 30Hz、切换持久化、`callNative("sensors",{action:"startAccelerometer",interval})`
在 60Hz 下收到 `0.01667`、30/60Hz 校准门控、面板收起 0 次重写。

### 真机量 Hz / A/B 步骤

1. 安装 v12 后打开游戏，HUD 右侧 `Hz` 芯片即 JS 侧每秒收到的事件数（已含主线程排队损耗，
   是端到端有效频率）。静置读 3 个数取中位：预期 30Hz 档 ≈ 30±2。
2. 点「传感器调试」→「采样 30Hz」变「采样 60Hz」→「收起调试」→「再来一局」：
   `CALL startAccelerometer {"interval":0.0167}` 出现在调试日志，Hz 芯片预期 ≈ 60±4。
   若仍 ≈30，说明该机型 CoreMotion 把 interval 夹到了下限（SDK 头文件注明有上下限），
   60Hz 档在此机型无效，保持 30Hz 默认即可。
3. 每档各玩 3 局对比手感（快速左右倾的跟随感）；差异说不出来就保持 30Hz 默认。
4. 想改默认：改 `sampleInterval()` 里的 `0.033` 一处常量，重算 sha/size，出新包版本。

### 未做 / 后续建议

- **结束页停流**（真省电点）：流在「撞上了！」页仍以 30Hz 跑，但网页停流会触发授权面板。
  干净修法在框架：把 `stopAccelerometer`/`stopGyroscope` 判为免授权（停流不暴露数据），
  属 `HTMLAppBridgeCapabilityPolicy` 策略变更，需框架发版 + Drel 钉版，本轮未动。
- **>60Hz**：若要 100Hz+，应改为原生侧按帧合批（一次 `evaluateJavaScript` 带多个样本），
  而不是继续加每样本一次 IPC；本轮无需求，未改原生。
- **发布**：v12 的 `package.json`（sha `50ccb07c…`，22010 B）与 `bridge-gyro.webmanifest`
  已在仓库更新；`gyro.drel.app` 部署与官方网关登记（全局 + deviceKey 私有条目，
  见 ERR-20261117-001）未做，由主任务决定。
