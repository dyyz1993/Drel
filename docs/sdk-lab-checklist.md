# SDK 体验室 · 逐按钮验收清单

每个接口的**每一个**按钮 / 入口，分别在模拟器和真机上验到哪一步。状态只有三种：
`✅ 通过`、`❌ 失败`、`— 没测`。这张表是验收的唯一依据；`docs/sdk-lab-coverage.md`
是资源盘点（图标 / 单测 / 有没有按钮），不是通过记录。

更新：2026-12-07。模拟器列来自自动化（`SDKLabExperienceTests` 逐个点主按钮并断言出参；
页面行为脚本覆盖次级按钮的逻辑；`SDKLabNavigationTests` 覆盖导航与示例面板）。
真机列来自 iPhone 13 / iOS 18.7.3 上的自动化通道（TestFlight 185），只写实测到的。

## 每个接口详情页都有的控件

| 控件 | 模拟器 | 真机 | 备注 |
|---|---|---|---|
| 目录：搜索框 | ✅ | — | `SDKLabExperienceTests` 用搜索进入 |
| 目录：类型 / 分类筛选 | — | — | 没有测试 |
| 目录：进入某一行 | ✅ | ✅ | |
| 「使用前须知」黄色框 | ✅ | ✅ | 浅/深色截图；真机上 audioLevel / bluetooth / sensors 三页看过 |
| 「复制」调用方式 | — | — | 没有测试 |
| 「复制入参」/「复制出参」 | — | — | 没有测试 |
| 「接口契约 Schema」页 | — | — | 没有测试 |
| 「示例应用」区 → 80% 面板 | ✅（模拟器浅/深色） | — | 9 个示例页，真机一个都没开过 |
| 「版本与支持」 | — | — | 没有测试 |

## 23 个接口

按钮按卡片形态列出（括号内是形态）。主按钮 = `SDKLabExperienceTests` 点的那个。

| # | 接口 | 按钮 | 模拟器 | 真机 | 备注 |
|---|---|---|---|---|---|
| 1 | sensors | 进入即订阅（sensor） | ✅ | ✅ | 182 真机：三条曲线实时变化，无授权面板 |
| 1 | sensors | 开始 / 停止 | ✅ | — | |
| 2 | audioLevel | 按住录音（audio） | ✅ | — | 自动化通道没有长按原语，真机未测 |
| 2 | audioLevel | 点击开始 / 点击停止 | ✅ | ✅ | 185：状态栏橙色指示点，`Monitoring started` |
| 3 | bluetooth | 扫描附近设备 / 停止扫描 | ✅ | ✅ | 185：系统弹窗 → 已开启 → 25 个设备按 RSSI；首次授权后需再点一次（FR-20261207-02） |
| 4 | getLocation | 读取位置（location） | ✅ | — | |
| 4 | getLocation | 复制坐标 | ✅（脚本） | — | |
| 5 | vibrate | 调用（action） | ✅ | — | 模拟器无体感 |
| 6 | haptic | 调用（action） | ✅ | — | 模拟器无触感；WebBridgeKit 1.5.8 起 `style` 生效 |
| 7 | share | 调用（action） | ✅ | — | 模拟器：系统分享面板出现并关闭 |
| 8 | fullscreen | 调用（action） | ✅ | — | 模拟器：导航栏隐藏 / 「退出全屏」恢复 |
| 9 | clipboard | 读取 | ✅ | ✅ | 185：读回「来自 SDK 体验室」，无「允许粘贴」弹窗 |
| 9 | clipboard | 写入 | ✅ | ✅ | 185：`已写入，可以切到别的 App 粘贴` |
| 10 | addToHomeScreen | 选应用 → 添加（action） | ✅ | — | 模拟器：以 VOT 身份走宿主两步，`result: added` |
| 11 | open-web-preview | 打开示例页（action） | ✅ | — | 模拟器：宿主半屏面板打开并可关闭 |
| 12 | runtime | 读取（action） | ✅ | — | |
| 13 | getCapabilities | 调用（action） | ✅ | — | |
| 14 | push | 发送测试推送（http） | ✅（线上页） | — | 未配对模拟器回 404 `no paired recipient`；真机已配对应回成功体，**未测** |
| 15 | bark-push | 用 Bark 地址发送（http） | ✅（线上页） | — | 同上 |
| 16 | approval-status | 查询审批状态（http） | ✅（线上页） | — | 未配对回 401；真机未测 |
| 17 | approval-response | 提交审批响应（http） | ✅（线上页） | — | 同上 |
| 18 | route | 选应用 → 在 Drel 里打开（host） | ✅ | — | 模拟器：应用在沉浸式容器打开 |
| 19 | app-link | 选应用 → 在 Drel 里打开（host） | ✅ | — | 同上 |
| 20 | offline | 选应用 → 离线打开所选应用（host） | ✅ | — | 模拟器只能验打开；**断网离线启动只能真机**，未测 |
| 21 | captureScreenshot | 截图并标注 → 编辑器（capture） | ✅ | ✅ | 185：整屏 1170×2532；标注实时可见；撤销/重做；工具条拖动；发送带标注 |
| 21 | captureScreenshot | 编辑器：马赛克 | ✅（UI 测试） | — | 真机未画 |
| 21 | captureScreenshot | 编辑器：画笔 | ✅（UI 单测） | ✅ | 185：笔迹实时可见 |
| 21 | captureScreenshot | 编辑器：框选 | ✅（UI 测试） | — | 真机未画 |
| 21 | captureScreenshot | 编辑器：文字（Enter 换行） | ✅（UI 测试 + 单测） | ✅ | 185：两行文字实时可见 |
| 21 | captureScreenshot | 编辑器：笔触三档 | — | — | 没有测试 |
| 21 | captureScreenshot | 编辑器：撤销 / 重做 | ✅ | ✅ | |
| 21 | captureScreenshot | 编辑器：清空 | ✅（UI 测试） | — | |
| 21 | captureScreenshot | 编辑器：返回（取消） | ✅（UI 测试） | — | 182 真机走过取消路径 |
| 21 | captureScreenshot | 编辑器：双指缩放 / 四边余量 | — | — | **没有任何自动化**：模拟器 UI 测试和真机通道都没有双指原语 |
| 22 | pickImage | 选择图片（image） | ✅ | — | 模拟器：系统选择面板出现，取消后 `cancelled` |
| 23 | pickVideo | 选择视频（video） | ✅ | — | 同上 |

## 汇总

- 真机通过：**5 / 23** 个接口的主路径（sensors、audioLevel、bluetooth、clipboard、captureScreenshot）。
- 真机没测：**18 / 23**。
- 没有任何自动化的按钮：目录筛选、复制类三处、Schema 页、笔触三档、**双指缩放**、示例应用（真机）。
- CI 里的 `SDKLabExperienceTests` 至今没有一次完整跑完的记录（main `e51b503` 那次全绿是 184 之前的树）。
