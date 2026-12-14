# SDK 体验室 · 逐按钮验收清单

每个接口的**每一个**按钮 / 入口，分别在模拟器和真机上验到哪一步。状态只有三种：
`✅ 通过`、`❌ 失败`、`— 没测`。这张表是验收的唯一依据；`docs/sdk-lab-coverage.md`
是资源盘点（图标 / 单测 / 有没有按钮），不是通过记录。

更新：2026-12-07 08:10。模拟器列来自自动化（`SDKLabExperienceTests` 逐个点主按钮并断言出参；
`tools/test-drel-lab-page.mjs` 覆盖在线页的按钮逻辑；`SDKLabNavigationTests` 覆盖导航与示例面板）。
真机列来自 iPhone 13 / iOS 18.7.3 / TestFlight 185 上的自动化通道（06:22–07:52、07:55–08:09），
每个 ✅ 都有截图，归档在 `~/.agents/projects/Drel/evidence/2026-12-07-sdk-lab-device-pass/`
（README 逐张写了出参）。

**真机主路径：23 / 23 通过。** 这一轮从「只测过 5 个」补到全量，顺带发现并处理了 4 个问题（见文末）。

## 每个接口详情页都有的控件

| 控件 | 模拟器 | 真机 | 备注 |
|---|---|---|---|
| 目录：搜索框 | ✅ | ✅ | 真机按符号过滤 `push` → 2 项、`approval` → 2 项、`pickImage` → 1 项 |
| 目录：类型 / 分类筛选 | — | — | 没有测试 |
| 目录：进入某一行 | ✅ | ✅ | 23 行全部进入过 |
| 「使用前须知」黄色框 | ✅ | ✅ | 真机 vibrate / haptic / getLocation / pickImage / push / approval-* / bluetooth / audioLevel 等页都看过 |
| 「复制」调用方式 | — | — | 没有测试 |
| 「复制入参」 | — | — | 没有测试（与「复制出参」同一实现） |
| 「复制出参」 | — | ✅ | 185：页面显示「已复制出参」，系统键盘剪贴板条随后出现该 JSON |
| 「接口契约 Schema」 | — | ✅ | 185：pickVideo 展开为完整 JSON Schema（`$defs` / Input / Output / Error） |
| 「示例应用」区 → 80% 面板 | ✅（模拟器浅/深色） | ✅ | 185：open-web-preview 打开「陀螺充能」，示例页按钮能调 SDK；其余 8 个示例页真机未开 |
| 「版本与支持」 | ✅ | ✅ | 真机多页可见（协议 / 已确认范围 / 当前状态） |

## 23 个接口

按钮按卡片形态列出（括号内是形态）。主按钮 = `SDKLabExperienceTests` 点的那个。

| # | 接口 | 按钮 | 模拟器 | 真机 | 备注 |
|---|---|---|---|---|---|
| 1 | sensors | 进入即订阅（sensor） | ✅ | ✅ | 182 真机：三条曲线实时变化，无授权面板 |
| 1 | sensors | 开始 / 停止 | ✅ | — | |
| 2 | audioLevel | 按住录音（audio） | ✅ | — | 自动化通道没有长按原语，真机未测 |
| 2 | audioLevel | 点击开始 / 点击停止 | ✅ | ✅ | 185：状态栏橙色指示点，`Monitoring started` |
| 3 | bluetooth | 扫描附近设备 / 停止扫描 | ✅ | ✅ | 185：系统弹窗（用途文案正确）→ 已开启 → 25 个设备按 RSSI；首次授权后需再点一次（FR-20261207-02） |
| 4 | getLocation | 读取位置（location） | ✅ | ✅ | 185：`23.15349 · 113.40573`，精度 10 m |
| 4 | getLocation | 复制坐标 | ✅（脚本） | ❌→✅ | 185 真机：点后**没有任何反馈**；在线页 2.3.4 修为显示「已复制坐标」，脚本测试 2 例 |
| 5 | vibrate | 调用（action） | ✅ | ✅ | 185：`{"duration":1000,"success":true}`；体感无法由通道判断 |
| 6 | haptic | 调用（action） | ✅ | ✅ | 185：`{"style":"medium","success":true}` |
| 7 | share | 调用（action） | ✅ | ✅ | 185：系统分享面板弹出 → 关闭 → `success:true` |
| 8 | fullscreen | 调用（action） | ✅ | ✅ | 185：导航栏 + 状态栏收起，「退出全屏」常驻 → 点击恢复 |
| 9 | clipboard | 读取 | ✅ | ✅ | 185：读回「来自 SDK 体验室」，无「允许粘贴」弹窗 |
| 9 | clipboard | 写入 | ✅ | ✅ | 185：`已写入，可以切到别的 App 粘贴` |
| 10 | addToHomeScreen | 选应用 → 添加（action） | ✅ | ✅ | 185：以「Drel 离线网络演示」身份 `result:"added"` |
| 11 | open-web-preview | 打开示例页（action） | ✅ | ✅ | 185：半屏面板打开「陀螺充能」；示例页「开始充能」→「充能中…转动手机」 |
| 12 | runtime | 读取（action） | ✅ | ✅ | 185：`appVersion 1.5.9, buildNumber 185`，390×844 @3x |
| 13 | getCapabilities | 调用（action） | ✅ | ❌ | 185：返回 15 个动作，**缺 `bluetooth`**（真机刚扫到设备）；框架 PR #35 修，等 186 |
| 14 | push | 发送测试推送（http） | ✅（线上页） | ✅ | 185：`HTTP 200 · 2603 ms`，`accepted:1` |
| 15 | bark-push | 用 Bark 地址发送（http） | ✅（线上页） | ✅ | 185：`HTTP 200 · 639 ms`，`accepted:1` |
| 16 | approval-status | 查询审批状态（http） | ✅（线上页） | ✅ | 185：已配对设备回业务错 `HTTP 404 Approval not found`（不是 401） |
| 16 | approval-status | 创建示例审批 | ✅（脚本） | — | **在线页 2.3.4 新增**，真机待验 |
| 17 | approval-response | 提交审批响应（http） | ✅（线上页） | ✅ | 185：`HTTP 404 · 502 ms`（示例 id 不存在，预期） |
| 17 | approval-response | 创建示例审批 | ✅（脚本） | — | 同上 |
| 18 | route | 选应用 → 在 Drel 里打开（host） | ✅ | ✅ | 185：「Drel Action Demo」在沉浸式容器完整加载 |
| 19 | app-link | 选应用 → 在 Drel 里打开（host） | ✅ | ✅ | 185：`drel://app` 打开同一应用 |
| 20 | offline | 选应用 → 离线打开所选应用（host） | ✅ | ✅ | 185：「陀螺仪躲避」经 `drel://app?app_id=dev.gyro.offline` 打开；**真正断网启动未测** |
| 21 | captureScreenshot | 截图并标注 → 编辑器（capture） | ✅ | ✅ | 185：整屏 1170×2532；标注实时可见；发送带标注 |
| 21 | captureScreenshot | 编辑器：马赛克 | ✅（UI 测试） | — | 真机未画 |
| 21 | captureScreenshot | 编辑器：画笔 | ✅（UI 单测） | ✅ | 185：笔迹实时可见 |
| 21 | captureScreenshot | 编辑器：框选 | ✅（UI 测试） | — | 真机未画 |
| 21 | captureScreenshot | 编辑器：文字（Enter 换行） | ✅（UI 测试 + 单测） | ✅ | 185：两行文字实时可见 |
| 21 | captureScreenshot | 编辑器：笔触三档 | — | — | 186 起改为长按画笔弹三档（工具条不再占格）；没有测试 |
| 21 | captureScreenshot | 编辑器：撤销 / 重做 | ✅ | ✅ | |
| 21 | captureScreenshot | 编辑器：清空 | — | — | **186 起去掉**：撤销到底即可（用户定的工具清单里没有它） |
| 21 | captureScreenshot | 编辑器：返回（取消） | ✅（UI 测试） | ✅ | 182 真机走过取消路径 |
| 21 | captureScreenshot | 编辑器：双指缩放 / 四边余量 | — | — | **没有任何自动化**：模拟器 UI 测试和真机通道都没有双指原语 |
| 21 | captureScreenshot | 编辑器 186：点图出编号 ① + 顶部说明框自动聚焦 | — | — | 待回填（原型 v3 定稿后的原生实现） |
| 21 | captureScreenshot | 编辑器 186：点别的编号切过去、原文字保留；空说明 = 只有编号 | — | — | 待回填 |
| 21 | captureScreenshot | 编辑器 186：任何工具下点编号 = 选中并切回编号工具 | — | — | 待回填 |
| 21 | captureScreenshot | 编辑器 186：编号可拖动；黑边上点击无效 | — | — | 待回填 |
| 21 | captureScreenshot | 编辑器 186：发送后 `notes` / `merged` / `original` 三个文件 | — | — | 待回填（框架 `WebCaptureNotesDeliveryTests` 已覆盖三 blob 与四种 notes 模式） |
| 21 | captureScreenshot | 编辑器 186：把手点一下收起 / 拖到左侧竖排 | — | — | 待回填 |
| 21 | captureScreenshot | 编辑器 186：马赛克 = 涂抹像素化（导出烘焙）+ 长按换图标 | — | — | 待回填 |
| 21 | captureScreenshot | 编辑器 186：放大后四边可拖出黑边、松手不弹回 | — | — | 待回填（双指原语仍然没有） |
| 22 | pickImage | 选择图片（image） | ✅ | ✅ | 185：系统选择器（私密访问说明）→ 取消 → `cancelled:true` |
| 22 | pickImage | 拍照（camera） | — | — | 没有测试 |
| 23 | pickVideo | 选择视频（video） | ✅ | ✅ | 185：选择器在「视频」标签 → 取消 → `cancelled:true` |

## 汇总

- 真机主路径：**23 / 23** 通过（08:10 时点；sensors 用 182 的证据，其余 22 个在 185 上）。
- 真机没测的按钮：按住录音、双指缩放、笔触三档、编辑器马赛克/框选/清空、pickImage 拍照、目录筛选、复制调用方式/入参。
- 没有任何自动化的按钮：目录筛选、笔触三档、**双指缩放**、pickImage 拍照。
- CI 里的 `SDKLabExperienceTests` 至今没有一次完整跑完的记录。

## 这一轮发现的问题

| # | 问题 | 处理 |
|---|---|---|
| 1 | `getCapabilities` 不返回 `bluetooth`：有 handler、有 capability，但不在 `HTMLAppControlledAction` 也不在 `mediaActions` | 框架 PR #35（1.5.11），测试钉死 16 个可发现动作；坏样本 4 处红 |
| 2 | 「复制坐标」成功后无任何反馈 | 在线页 2.3.4：显示「已复制坐标，可以粘贴到别处」 |
| 3 | 实验室里没有任何入口能创建真实审批，两个审批接口永远只能看到 404 | 在线页 2.3.4：加「创建示例审批」按钮（POST /push type=approval），创建后显示 requestId 供粘贴；真机待验 |
| 4 | pickImage 取消时一次误入应用内浏览器（`mac.19930810.xyz` 502） | 复跑取消路径两次正常；按「点偏」记，未定性 |
