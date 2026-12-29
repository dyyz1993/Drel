# Drel 跨仓库架构审查与重构顺序

建议保留 [ADR-0006](../adr/0006-split-drel-product-repository.md) 确立的产品与 SDK 边界。优先修复用户可见的行为和验证缺口，再移动源码。每个 PR 只承担一种可回滚的改动。下文“验收”是目标，已跑过的结果单列。

审查基线为 Drel `bc1bc1c`、[WebBridgeKit-Framework](https://github.com/dyyz1993/WebBridgeKit-Framework/tree/d0ba635) `d0ba635`、[drel-release-gate](https://github.com/dyyz1993/drel-release-gate/tree/d149a0e) `d149a0e`。Drel 的 [SDK 版本文件](../../framework-revision.txt) 和本次 SDK 基线一致。

## 现在谁负责什么

| 边界 | 调用关系 | 保持稳定的接口 |
|---|---|---|
| Drel iOS | 宿主注入网关与存储配置，调用 SDK。通知扩展单独编译共享协议源文件 | App Group、Keychain、Bundle ID、通知重放时间、深链与已安装应用数据 |
| WebBridgeKit-Framework | SDK 负责消息、Bridge、缓存和可复用运行时。AppTemplate 消费公开接口 | 对外 Swift 类型、JS API、资源和线协议。SDK 不依赖 Drel 产品界面 |
| 官方 API 与自托管 | 官方由 `infra/cloudflare/drel-api-proxy` 承载。自托管走 `Server/native`。两者独立运行 | 共享请求样例和兼容性断言，各自保留签名、存储及部署配置。不要恢复 Swift relay |
| 发布审批 | App 负责呈现。官方 Worker 记录原生审批。独立的 release-gate 处理项目、票据和 GitHub 审批 | [审批协议](../api/approval-v1.md) 的字段语义和冲突响应。两套状态存储有不同生命周期 |
| 网站与样例 | `docs/site`、`test_resources`、`functions` 经工具生成或支持站点 | URL、离线包摘要、MIME、既有示例和 SDK Lab 能力声明 |

## 第一批实测对比

下表来自同一基线上的独立 PR。未合并的变更不计入主分支。Linux 本地验证不含真实 APNs、GitHub 审批、生产部署或 iOS 模拟器。

| PR | 重构前 | 候选变更验证 |
|---|---|---|
| [Drel #145](https://github.com/dyyz1993/Drel/pull/145) 审批 ID | `release:42` 推送、查询、响应为 200 / 404 / 404 | 200 / 200 / 200，重复响应 409。含 MCP 互操作的 API 测试 121/121 |
| [Release Gate #24](https://github.com/dyyz1993/drel-release-gate/pull/24) 项目索引 | 仓库改名后旧路径返回新项目，旧名再分配失败 | 旧路径 404，可重新分配。相同内存事务测试 4/10 → 10/10，全套 54/54 |
| [Drel #146](https://github.com/dyyz1993/Drel/pull/146) Go 构建 | 只编译 main.go，两种发布入口都漏掉 mcp.go | 由同一个包构建 amd64、arm64、arm。amd64 两份二进制一致，Go 测试 33/33 |
| [Framework #39](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/39) SDK 工具 | 两个脚本和模板共 3 处选择已不存在的 SuperApp scheme | 引用清零。命令替身验证 SDK、模板与测试 scheme。真实 Xcode 结果待验证 |

## 第二批 PR 与合并顺序

以下记录候选分支验证，便于逐个审阅。子 PR 以直接依赖的分支为目标，以免重复展示上游差异。上游合并后检查子 PR 的目标和提交范围，必要时改回 main 并重新运行 CI。

| 范围 | 评审顺序 | 修复前 → 候选结果 |
|---|---|---|
| 强制解包规则 | [Drel #148](https://github.com/dyyz1993/Drel/pull/148) 与 [SDK #40](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/40) 可分别合并 | 两处显式解包的测试样例识别 0 → 2，5 类负例无误报 |
| UI 测试覆盖 | [#149](https://github.com/dyyz1993/Drel/pull/149) → [#151](https://github.com/dyyz1993/Drel/pull/151) | 扫描 0 → 47 个文件。计入带行尾注释的调用后共 349 → 307 处，逐文件超额 35 → 0，无配额增加 |
| 推送地址检查 | [#150](https://github.com/dyyz1993/Drel/pull/150) 先于目录拆分 | Store 检查在第 25 项中断 → 39 项全过 |
| 写入失败与存储模块 | [#152](https://github.com/dyyz1993/Drel/pull/152) 和 #146 → [#155](https://github.com/dyyz1993/Drel/pull/155) | 故障场景 0/6 → 6/6，拆分前后 35 项 Go 测试及竞态检查均通过 |
| 收件箱分组与目录 | [#153](https://github.com/dyyz1993/Drel/pull/153) → [#156](https://github.com/dyyz1993/Drel/pull/156) | 重排后删除目标从错误的 B 变为原组 A 的快照。5 项模型测试通过。4 个文件的内容在移动前后一致 |
| 跨通道身份 | [SDK #41](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/41) → [Drel #154](https://github.com/dyyz1993/Drel/pull/154) | 同 ID 撤回由选中三个来源变为只选目标。SDK 消息子集 88 项与宿主身份测试 4 项通过。若 SDK 使用 squash 合入，先更新宿主 pin |

Swift 结果限于 Linux 的可移植 XCTest 子集和静态检查。仍需 macOS 验证完整 Xcode 工程、UI 截图、真机通知中心。下文保留审查基线与后续验收目标，便于核对已提交的修复。

## 第三批 PR 与合并顺序

这一批有 20 个独立 PR。优先评审下面两组生命周期修复。箭头表示依赖顺序，子 PR 只显示相对父分支的新增改动。合并父分支后将子 PR 更新到 main，复验差异并重跑检查。

| 范围 | 评审顺序 | 重构前与候选结果 |
|---|---|---|
| 启动数据保护 | [SDK #41](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/41) → [Drel #154](https://github.com/dyyz1993/Drel/pull/154) → [Drel #157](https://github.com/dyyz1993/Drel/pull/157) → [Drel #164](https://github.com/dyyz1993/Drel/pull/164) | 进入拆分时 AppDelegate 有 1,269 行，拆分后 305 行。旧清理标记缺失或为 false 时可能批量删收藏及历史。移除全量重置后，两种 Store 编译条件下的数据保护测试 8/24 → 24/24。没有真实用户丢失记录的证据 |
| 页面授权生命周期 | [SDK #42](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/42) → [SDK #47](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/47) → [SDK #53](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/53) | Bridge 主文件 1,351 → 495 行，保留 41 个处理器映射。去掉 3 处解包后独立处理迟到回调。跨来源用例中旧页和新页合计执行 2 → 1 次，旧页收到拒绝。隔离测试 7/14 → Debug 和 Release 各 14/14 |
| 检查与契约 | [Drel #158](https://github.com/dyyz1993/Drel/pull/158)、[SDK #46](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/46) | 截图检查改查宿主实际安装的编辑器，临时移除挂钩时检查失败。网关 URL 测试区分同源查询与跨域请求，13/14 → 15/15，运行时策略不变 |
| 依赖注入 | [SDK #43](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/43)、[SDK #44](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/44) | 单次重置恢复 2 → 7 个依赖。清单缓存的两条写入路径共用注入实例，直接访问全局存储 6 → 0 处，写入测试 1/4 → 4/4 |
| 资源 | [SDK #45](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/45) | SwiftPM 实际列出的资源从 0 变为脚本、隐私清单和图标目录共 3 项。脚本缺失时不注册通道，Bundle 测试 5/5 |
| 工具入口 | [Drel #146](https://github.com/dyyz1993/Drel/pull/146) → [Drel #159](https://github.com/dyyz1993/Drel/pull/159) | 6 个自托管脚本移入 tools/selfhosted，旧路径保留转发。旧测试 5/5，新旧命令各 7/7，构建产物按字节一致 |

### 显式强制解包

使用第二批的 SwiftLint 配置逐个导出分支计数。下表按互不重复的代码范围列出清理数量。合并候选树中 Drel 的应用和通知扩展从 91 降至 0，SDK 和模板从 40 降至 0。统计不涵盖强制类型转换、隐式解包声明或测试代码。

| 范围 | 分支与本次清理数量 |
|---|---|
| Drel | [Drel #160](https://github.com/dyyz1993/Drel/pull/160) 示例分区 52，[Drel #161](https://github.com/dyyz1993/Drel/pull/161) OAuth 6，[Drel #162](https://github.com/dyyz1993/Drel/pull/162) 调试夹具与 Lab 23，[Drel #163](https://github.com/dyyz1993/Drel/pull/163) 界面、启动与推送 10 |
| SDK | [SDK #47](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/47) Bridge 3，[SDK #48](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/48) 缓存淘汰 4，[SDK #49](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/49) 资源响应 9，[SDK #50](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/50) 模板 7，[SDK #51](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/51) 界面 7，[SDK #52](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/52) 匹配、目录与配置 10 |

负容量缓存原来可触发崩溃，修复后四种淘汰策略在 0 和 -1 容量下均通过。缓存、匹配、网关和 Blob 响应隔离测试共 79/79。所有 Swift 结果来自 Linux。iOS 框架和系统服务在隔离测试中使用替身，完整应用、真机权限弹窗、真实数据库升级以及三种分发方式的资源加载仍需在 macOS 验证。SDK 的 PR 合并后，宿主再单独更新依赖版本。

## 审查基线与验收条件，按风险排序

### 1. 先消除误删除、误覆盖和假成功

| 建议独立的 PR | 证据与影响 | 回归用例与验收 |
|---|---|---|
| 收件箱批量删除 | [控制器](https://github.com/dyyz1993/Drel/blob/bc1bc1cbe977d12752e412ce7a9f2c2566f664d5/SuperApp/Sources/Controllers/Tab/InboxViewController.swift) 的 confirmDeleteGroup 捕获 section，[视图模型](https://github.com/dyyz1993/Drel/blob/bc1bc1cbe977d12752e412ce7a9f2c2566f664d5/SuperApp/Sources/ViewModels/InboxViewModel.swift) 的 deleteGroup 在用户确认时才按位置找消息。弹窗期间有重排风险 | 打开 A 组弹窗，插入 B 组消息使顺序翻转。只处理确认前的 A 组稳定 ID，B 组删除数为 0。切换通道时取消过期操作 |
| 跨通道消息身份 | SDK `MessageChannel.swift:226` 的 updateIdentity 由 replacementID、requestID 或 id 决定；`MessageEngine.swift:244` 全表匹配，Drel `AppDelegate.swift:925` 撤回通知也按 ID 处理。两个来源复用 ID 时存在串扰风险 | 先让两通道同 ID 的消息分别到达，再更新、撤回、重放。按稳定来源与消息标识匹配，另一条及其已读状态不变。给旧记录定义兼容读取规则，先发布 SDK 再更新宿主 pin |
| Go 存储失败 | [main.go](../../Server/native/main.go) 的 gatewayStore.remove 删除内存项后忽略 persistLocked 错误，htmlAppDetail 仍可返回 204。注册和注销也先改内存再保存 | 注入保存失败，要求 5xx、读回内容和重启状态一致。先持久化候选快照，成功后发布内存状态。分别测试删除、注册、注销 |
| 审批理由一致性 | 协议使用 values.reason。Gate `src/index.ts:100` 兼容 reason，`src/multitenant.ts:304` 仅读 comment，后续可能回退到默认文案 | 共用输入适配器。对 reason 单独出现、comment 单独出现、二者并存、空值跑两套路由，断言发给 GitHub 替身的 comment 一致且保持兼容优先级 |

以上为源码审查发现。对可能发生的时序问题，第一笔提交先用可复现测试确认，再提交实现。

### 2. 让检查覆盖真实源码

- **目录名与 target 名分开。** [project.yml](../../project.yml) 的 target 为 DrelUITests，源码在 SuperAppUITests。[架构检查](../../tools/architecture-lint.sh) 第 82、96 行按 target 找目录并吞掉错误，两个规则各扫描 0 个文件。实际有 47 个 Swift 文件。按原过滤方式统计 339 行含 `sleep(`，把旧基线路径换成真实目录后，4 个基线外文件共 27 行（2、1、13、11）。先把这 27 行逐组改为可观察的条件等待，验证没有新增超时。随后让缺目录、空目录和新增等待都失败，保留 Xcode 的 target 参数与原上限。
- **检查检查器本身。** 两仓库的 architecture-lint.sh 在匹配强制解包后又排除所有含 `!` 的行。用 `value!`、`!=`、注释及字符串样例验证，优先复用 SwiftLint 语法规则。当前 Drel 36 条、SDK 74 条警告只代表已有规则输出，不能据此推断没有风险。
- **补 CI 覆盖。** Go 的测试在 Drel 的 ci-fork.yml 里只对 fork 或手动触发。给同仓库的服务代码与打包脚本变更新增 Linux 作业，运行 Go 包测试与构建回归。Framework 的 ci.yml 只监听 push 和手动运行，ci-fork.yml 对同仓 PR 跳过。增加受信任分支的 PR 检查，把 ThemeTests 的 9 个源文件对应的 scheme 纳入矩阵，缺模拟器或执行 0 项时明确标记。保留 fork 与自托管执行器隔离。
- **可重复构建。** API 的 package.json 在 check、deploy 各自解析 wrangler@latest。锁定同一开发依赖，在干净目录用锁文件安装并比对两个入口的版本。Gate 的锁文件有 199 个镜像地址，当前云环境访问镜像返回 403。可先用 npm ci --replace-registry-host=always --registry=https://registry.npmjs.org，保留完整性校验。镜像策略单独评审。

### 3. 把跨仓库依赖收敛到明确的入口

1. **同一 SDK 位置。** [Podfile](../../Podfile) 读 WBK_FRAMEWORK_PATH，通知扩展在 project.yml 中固定相邻目录，[协议检查](../../tools/verify-push-wire-contract.sh) 读 WBK_FRAMEWORK_DIR。统一解析优先级并兼容旧变量，生成项目、安装 Pods 与校验都打印相同的实际路径和提交。覆盖默认目录、自定义目录、版本不符三个场景。CI 只清理自己创建的临时路径，不删除共享的相邻仓库。
2. **消息模块归属。** SDK 的 Package.swift 将 Sources/Message 分给 WBKMessage，PushCipher 却依赖上层目标内的 WBKPushWireContract.swift。XcodeGen 同时把消息源码编入主库和 Message。14 个消息测试文件导入主库，不能证明独立产品可用。先做只 import WBKMessage 的消费样例，再确定共享类型的唯一所属模块，给主库保留兼容入口。Drel 扩展直接编译共享文件，迁移前必须同时验证扩展。
3. **资源定位。** SDK 的 WebBrowserViewModel.swift:274 只查 WebBridgeKitResources.bundle，找不到 JS 仍注册消息通道。建立统一资源查找入口。在 CocoaPods、SwiftPM、XcodeGen 的最小宿主里分别断言脚本确实注入、图标可读、缺资源有诊断。
4. **依赖生命周期。** ServiceLocator.reset() 恢复两项服务，另外五项覆盖只在 clearServices() 中清除。PersistentManifestLoader 有六处直接读写 ManifestStore.shared。先证明注入测试存储后全局内容不变、单次 reset 能恢复全部依赖，再把缓存命中和下载后的保存逻辑合并。

## 目录怎么改

先在现有工程内部调整，保留 SuperApp、SuperAppUITests、Server/native 等外部入口。下面是目标路径，每行可以独立评审。改名与业务逻辑调整分开提交。

| 当前范围 | 目标目录与拆分理由 | 移动前必须处理 |
|---|---|---|
| SuperApp/Sources 下的 Controllers、Views、ViewModels | 首个试点 `Features/Inbox/{Views,ViewModels,Actions}`，将删除、筛选、展示放在一起。第二个试点 `Features/SDKLab`。共享控件仍在原处 | 收件箱重排测试、深链、无障碍标识、浅色和深色截图。迁移用 git mv，保留类名 |
| 1,273 行 AppDelegate.swift | `Bootstrap/` 管理生产装配，`Notifications/` 管理入站和重放，`DebugFixtures/` 只编译进 Debug。委托保留生命周期转发 | tools 中 8 个文件直接引用该路径。先改发布身份检查，让历史 tag 仍能读取旧路径，验证 Release 白名单和 Debug 隔离 |
| SDK Sources 中 1,351 行 WebJavaScriptBridge.swift | 在现有 Bridge 所属模块内逐次提取权限判断、处理器创建、命令历史。保留外部入口 | 固定允许、拒绝、宿主释放、重复回调四组用例，断言回调次数和返回形状 |
| Server/native/main.go 1,532 行 | 先在同一 Go package 内拆为 gateway_store.go、registration_store.go、apns.go、routes.go。main.go 只做装配 | 先合并按包构建。更新仍 grep main.go 的协议检查，保留黑盒行为断言。需要复用时再引入 internal 子包 |
| 官方 API 的 official-push.js 1,325 行 | 将状态机和路由移到 `src/approvals/`，推送与 APNs 适配器放入 `src/push/` | 保留 Worker 入口的 Durable Object 类导出、绑定名称、迁移标签与存储键。前后用同一注册表快照重放 |
| Gate 的 src/multitenant.ts 420 行 | 按 `projects/`、`tickets/`、`decisions/` 分离项目查找、票据生命周期与审批适配。两个公开协议继续共用部署客户端 | 比较 v1 与兼容路由的输入、返回码和审计事件。保持现有外部 URL |
| Drel 的 tools 根目录 106 个跟踪文件 | 按 `tools/{ci,release,site,selfhosted,contracts}` 分类。先迁自托管构建，旧命令暂作转发入口 | 检查相对路径、执行权限、工作目录、CI、文档和对外脚本。让新旧入口对同一输入产出一致，下一轮再移除无人引用的包装脚本 |

基线统计按 Swift 文件实际行数计算。Drel 的 SuperApp/Sources 有 279 个 Swift 文件，SDK 的 Sources 有 292 个，各有 27 个超过 500 行。文件长度用于发现审查对象，拆分收益以职责、可单独测试的行为和依赖方向衡量。

## 合并和回滚

- 每个 PR 附基线 SHA、同一输入、改动前结果、改动后结果、执行环境及未执行项。UI 改动提供同机型同数据前后截图，服务改动给出响应码、关键字段及副作用。没有测量性能时不声称提速。
- 跨仓更新先合并兼容的提供方，再由 Drel 单独更新 framework-revision.txt。旧客户端验证通过后才能删除兼容路径。出问题先回退消费方版本，不清空持久化数据。
- 目录 PR 前后对比目标成员、资源清单和测试发现数。新入口验证通过前保留旧入口。合并前将新路径同步到 AGENTS.md，删去已迁出本仓库的操作步骤。
