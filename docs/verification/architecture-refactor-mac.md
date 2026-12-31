# Drel 架构重构交接 · 本地 Mac 验证

**先跑 SDK #86 和 Drel #187，再分别复验 #89 和 #189。** 两个集成分支均名为 `integration/architecture-refactor`，合计保留 87 个来源 PR。另有 5 份修复草稿和 1 份独立发布服务 PR。截至交接快照，尚未合入主线，未部署。GitHub 已提交任务保留，云端已停止轮询。

## 1. 从 GitHub 拉取和运行

交接分支基于 [Drel #187](https://github.com/dyyz1993/Drel/pull/187)。在 Mac 上打开终端，使用新目录，避免切换已有开发分支。

```bash
git clone --single-branch --branch codex/mac-refactor-handoff \
  https://github.com/dyyz1993/Drel.git Drel-mac-review
cd Drel-mac-review
bash tools/verify-refactor-mac.sh prepare
```

[验证脚本](../../tools/verify-refactor-mac.sh) 的 `prepare` 模式仅检出源码并核对 SDK，使用 Git 和 Bash 即可。每次调用都会在主目录下新建 `Drel-check.XXXXXX`，不修改当前仓库。结果目录里的 `SDK` 用于独立验证，`WebBridgeKit-Framework` 是 Drel 所需的干净副本。

脚本使用固定提交，当前分支的工作区改动不会被带进测试。默认复用本仓库已有的 Drel 提交，其他源码按需从 GitHub HTTPS 拉取。若已在本机保存两份仓库，可设置 `export DREL_CLONES="$HOME/Projects"`，该目录下应有 `Drel` 与 `WebBridgeKit-Framework` 子目录。缺少指定提交时回退到可用的本地副本或远端。第三方 Pods 仍需网络或本地缓存。

### 准备工具和模拟器

对照托管验证建议使用 Xcode 26、iOS 模拟器运行时和至少一台可用的 iPhone 模拟器，另需 Python 3、CocoaPods、XcodeGen。托管验证使用 XcodeGen 2.49.1。检查当前工具链和设备列表。

```bash
xcodebuild -version
xcrun --sdk iphonesimulator --show-sdk-version
xcrun simctl list devices available
python3 --version
pod --version
xcodegen version
```

若 Xcode 路径指向 Command Line Tools，在 Xcode 设置的 Locations 中选择完整 Xcode，在 Components 中补齐 iOS 模拟器运行时。项目脚本会创建和清理临时模拟器。若缺少 CocoaPods 或 XcodeGen 且已使用 Homebrew，可执行 `brew install cocoapods xcodegen` 并记录实际版本。

### 执行验证

在仓库根目录执行。跑 Drel 模拟器测试前，先准备 Go 1.26 与 Python 3，确认 8080、8081、8083 端口可用。如果已有本项目服务在运行，直接执行 `verify` 核对即可。仅验证 SDK 时无需启动服务。

```bash
bash scripts/services.sh start && bash scripts/services.sh verify
```

服务通过后，执行以下命令。可省略前面的 `prepare`，`all` 会自行检出并校验。即使 SDK 测试失败，脚本也会继续运行 Drel 测试，并在任一工程失败时返回非零退出码。

```bash
bash tools/verify-refactor-mac.sh all
```

## 2. 版本和对照结果

| 评审入口 | 固定提交 | 首次 GitHub 托管 macOS 26 Intel 验证 |
| --- | --- | --- |
| [SDK #86](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/86) · 47 个来源 | `a0e3201a6999311d7bc9b5db0d9e24c900e0fe89` | [构建 4/4，20 组测试](https://github.com/dyyz1993/WebBridgeKit-Framework/actions/runs/52632431690/attempts/1) · 4208 通过，1 失败，3 跳过 |
| [Drel #187](https://github.com/dyyz1993/Drel/pull/187) · 40 个来源 | `449e2c69b89136198f93db36e67f4f2508921e99` | [构建 3/3，单元及冒烟](https://github.com/dyyz1993/Drel/actions/runs/52632497358/attempts/1) · 350 通过，1 失败，1 跳过，含冒烟 11/11 |
| [发布服务 #24](https://github.com/dyyz1993/drel-release-gate/pull/24) | 独立评审 | Verify 通过，本地 54/54。未纳入 Mac 脚本和源码快照 |

Drel 的 `framework-revision.txt` 锁定上表 SDK。重构后，AppDelegate 从 1273 行降至 305 行，WebJavaScriptBridge 从 1351 行降至 498 行。同一扫描范围内，应用和 SDK 的显式强制解包分别从 91、40 降为 0。SDK 主线的 27 个失败测试中，集成首轮 26 个同名用例通过，另 1 个拆分后两项均通过。主线 ThemeTests 编译失败，集成首轮通过 307/307。

**交接快照时间为 2026-12-30 03:17 UTC，未持续跟踪。** [SDK 必需检查](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/86/checks) 通过 5/7，CoreA 排队，SwiftLint 未获托管机而被取消。[Drel 必需检查](https://github.com/dyyz1993/Drel/pull/187/checks) 通过 4/5，Release Purity 排队。这些是停止轮询前的记录。独立运行与分支保护分开统计，本地验证不会自动更新 GitHub 检查。

### 2026-12-31 复核

本机在隔离目录运行 `bash tools/verify-refactor-mac.sh prepare`，三份检出均干净，两个 SDK 副本都符合 Drel 的版本锁定。另将脚本中的七个 SHA 逐一与对应 PR 的当前提交比对，全部一致。`prepare` 自身只检出两份基线对应的三个目录。

以下结果来自 GitHub 托管 Mac 已完成的 `verify-revision` 作业（x86_64，Xcode 26.6，iOS SDK 26.5）。按各作业日志的测试组分别求和，SDK 每次 20 组，Drel 每次 2 组。保留上面的首次结果，重跑单列。

| 固定版本及日志 | 尝试 | 通过 | 失败 | 跳过 | 重点用例组 |
| --- | ---: | ---: | ---: | ---: | --- |
| [SDK #86](https://github.com/dyyz1993/WebBridgeKit-Framework/actions/runs/52632431690/job/162945300121) | 2 | 4208 | 1 | 3 | CoreTests 281 通过，原布局用例仍失败 |
| [SDK #89](https://github.com/dyyz1993/WebBridgeKit-Framework/actions/runs/52660008124/job/162965682016) | 1 | 4208 | 0 | 3 | CoreTests 282 通过 |
| [SDK #87](https://github.com/dyyz1993/WebBridgeKit-Framework/actions/runs/52653244271/job/162943377948) | 1 | 4211 | 0 | 3 | WebSocketTests 143 通过 |
| [SDK #88](https://github.com/dyyz1993/WebBridgeKit-Framework/actions/runs/52653569350/job/162944471779) | 1 | 4212 | 0 | 3 | WebSocketTests 143 通过 |
| [SDK #90](https://github.com/dyyz1993/WebBridgeKit-Framework/actions/runs/52660699292/job/162968035414) | 1 | 4213 | 0 | 3 | WebSocketTests 145 通过 |
| [Drel #187](https://github.com/dyyz1993/Drel/actions/runs/52632497358/job/162965040843) | 2 | 351 | 0 | 1 | 单元 340 通过，冒烟 11 通过 |
| [Drel #189](https://github.com/dyyz1993/Drel/actions/runs/52660145901/job/162966148436) | 1 | 351 | 0 | 1 | 单元 340 通过，冒烟 11 通过 |

#86 与 #89 的 UtilsTests 分别为 257 和 256 项，具体差异未验。#187 原提交重跑也能通过，单次绿灯不足以证明 #189 消除了时序波动。跨分支组合、当前主线和本机完整 `all` 均未由上表覆盖。

将 #187 与 Drel `main` 的 `cb5dedb` 试合时，`Server/native/main.go` 和 `SuperApp/Sources/AppDelegate.swift` 有冲突。迁移注册存储时保留 `Reader` 和 `recipientByReader`，迁移启动逻辑时保留 `DrelStoredContent.followMessages()` 和 `seedStoredContentInboxIfRequested()`。合并后需针对新提交另跑长内容和渠道隔离回归。

### 2027-01-01 现状：两条集成分支都已跟进，验证在重跑

- SDK 集成分支 `4c795d7f884ff49293b4d235aac1c56a43abf413` = `a0e3201` + #87 + #88 + #90 + #89，合并后的文件树与事先的试算一致（实测，树 `15144b24a`）。
- Drel 集成分支 `5f1274d7424ebef01ffc72d9ce5905dcd530822f` = `449e2c6` + main `708ffeb` + 一处修正；`framework-revision.txt` 指向上面的 SDK 提交。两处冲突（`Server/native/main.go`、`SuperApp/Sources/AppDelegate.swift`）的解法见 PR #187 的评论。
- 本节上面表格里的七个 SHA 是 12 月 30 日的历史快照，`verify-refactor-mac.sh` 仍钉着它们；新头用 `tools/ci/verify-macos.sh`，或 `gh workflow run ci-fork.yml --ref integration/architecture-refactor -f revision=<SHA> -f image=macos-26-intel` 验证。
- 首轮结果：Drel `5a236307` 的 [run 53009426549](https://github.com/dyyz1993/Drel/actions/runs/53009426549) 在 `tools/test-launch-data-preservation.sh` 失败——`seedStoredContentInboxIfRequested()` 被放到了 `#if !DREL_CONTAINER_ONLY` 块外（日志实锤），`5f1274d7` 挪回块内，本机该脚本修前退出 1、修后两种策略各 12 通过 / 0 失败；SDK `4c795d7` 的 run 53008063098 是运行器失联（注解原文 "The hosted runner lost communication with the server"），已重跑。
- 叠在 Drel 集成分支上的新草稿：#188（Bridge 文档，头 `a0ad2c5`）、#208（长内容下载边读边限额）；SDK 侧：#91（localPeer，基于 main）、#92（WebSocket 握手完成后才报已连接）。
- 新头的托管验证在写这段时都还在排队，结果以各 PR 的评论为准。

### 2027-01-01 结果：两条集成分支都已合入各自的 main

| PR | 合并提交 | 合并前的验证 | 备注 |
| --- | --- | --- | --- |
| [SDK #86](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/86) | `ec253a4` | [run 53008063098](https://github.com/dyyz1993/WebBridgeKit-Framework/actions/runs/53008063098) 第 2 次尝试：20 组，4214 通过 / 0 失败 / 3 跳过；本机 SwiftLint 22 → 19 条警告、0 错误，Design Lint 两个脚本 rc=0 | PR 上的 SwiftLint、Design Lint 排不到运行器，CoreB / Handlers / Modules 由全量验证覆盖 |
| [Drel #187](https://github.com/dyyz1993/Drel/pull/187) | `4592dd7` | [run 53018516789](https://github.com/dyyz1993/Drel/actions/runs/53018516789)：单元 357 通过 / 0 失败 / 1 跳过，冒烟 11 通过 / 0 失败；合进最新 main 后的 `fcaca2a` 相对被验证提交只多 `ci.yml` 8 行，Repository Conventions 在其上通过 | 以管理员方式合并，依据见 PR 评论 |

两次合并都保留了合并提交，回滚各回退一个提交。#87–#90、#145–#184 这些来源 PR 已随集成分支进入 main；目标分支不是 main 的那些已手动关闭、分支保留。

写这段时还在跑的：#189（`bd49a5b`）、#208 的托管验证；SDK #92 的红灯与绿灯；SDK #91 在新 main 上的全量验证（[run 53037784871](https://github.com/dyyz1993/WebBridgeKit-Framework/actions/runs/53037784871)，首轮基于旧 main 的 run 53009591255 与旧 main 基线逐用例相同，只有它自己的端到端用例和一个无关的截图用例是新的失败）。

## 3. 复验后续 5 份修复

`all` 仅跑集成基线。以下命令每次验证一份草稿的完整工程，**不会自动把 5 份改动合到一起**。时间有限时先跑前两行，分别对应集成首轮的两个失败。若只需跑某个基线，使用 `bash tools/verify-refactor-mac.sh 86` 或 `bash tools/verify-refactor-mac.sh 187`。

| 终端命令 | 评审与提交 | 核对重点 |
| --- | --- | --- |
| `bash tools/verify-refactor-mac.sh 89` | [SDK #89](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/89) · `81d85ff8` | CoreTests 的 `testImmersiveScriptLeavesASelfPaddedShellAlone`。冷启动前两次无响应时共用原 30 秒时限，保留布局断言 |
| `bash tools/verify-refactor-mac.sh 189` | [Drel #189](https://github.com/dyyz1993/Drel/pull/189) · `ce2cce14` | `SDKLabBridgeHostBlobTests`。原用例读到 pending，现分别验证真实图片宽度大于 0 和未知 token 返回 error |
| `bash tools/verify-refactor-mac.sh 87` | [SDK #87](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/87) · `2822077a` | 手动断开后不再自动重连。Linux 环回对照 3/3 次出现 → 0/3 次 |
| `bash tools/verify-refactor-mac.sh 88` | [SDK #88](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/88) · `2ebdc3c2` | 基于 #87，核对 connecting、disconnected 回调及顺序。延迟 1.25 秒时 0/2 → 2/2 通过 |
| `bash tools/verify-refactor-mac.sh 90` | [SDK #90](https://github.com/dyyz1993/WebBridgeKit-Framework/pull/90) · `85cf81b9` | 基于 #87，握手连续失败、最多重试一次时，连接启动至少 3 次 → 恰好 2 次并停止 |

SDK 四项临时合并无冲突，Linux 隔离 WebSocket 测试 145/145 通过。布局和图片修复的本地替身或脚本各验证 6 个场景。以上结果仍需 Apple 平台实测确认。

## 4. 看结果和定位问题

用终端打印的本次结果目录查找文件。测试脚本退出码 0 表示该次调用成功，非零时逐个查看报告。只跑单个 PR 时，目录中只有相应工程。

| 相对路径 | 内容 |
| --- | --- |
| `revisions.txt` | 实测 SHA。运行 all 时会列出两份相同 SDK，分别用于 SDK 构建和 Drel 依赖 |
| `SDK/build/verification/results.md`、`Drel/build/verification/results.md` | 构建和各测试组摘要 |
| 同目录的 `*.xcresult`、`*.json`、`*.log` | 用 Xcode 打开 xcresult 查看具体用例、崩溃和断言。日志定位第一处错误 |
| `SDK.verify.log`、`Drel.verify.log` | 工作区生成、依赖安装、模拟器启动和验证过程 |

- **拉取失败**。先确认 Git 能通过 HTTPS 访问 [Drel](https://github.com/dyyz1993/Drel) 和 [WebBridgeKit-Framework](https://github.com/dyyz1993/WebBridgeKit-Framework)。如果固定提交已无法从远端下载，可通过 `DREL_CLONES` 指向已有相应提交的本地仓库。
- **Pods 下载失败**。若 `prepare` 已通过，先看顶层日志中失败的具体 URL 和状态码。用 `pod env` 记录版本，检查该源的访问权限、代理和证书。保留 Podfile.lock，避免更新依赖导致对照失真。
- **模拟器不可用**。运行 `xcrun simctl list devices available` 确认有可用 iPhone。模拟器受限项包括 SDK 的两项套接字和一项剪贴板测试、Drel 的 Secure Enclave 测试。真机推送、触感和语音外放还需单独验收。
- **服务联调**。本地模式不会自动启动后端。推送路由、命令、清单、缓存和原型流程依赖第一节的本地服务。结束时确认这些端口仍由本次启动的服务占用，再回到同一目录运行 `bash scripts/services.sh stop`。该命令会按端口停止进程。

## 5. 回填与合入

1. 每份 PR 单独记录受测 SHA、Mac 架构、Xcode 版本、iOS 运行时、构建结果、通过/失败/跳过数量、首条错误和修复前后差异。保留首轮失败与重跑记录。共享日志前移除令牌和个人路径。
2. 先评审 SDK #87，再评审分别基于它的 #88 和 #90。#89 可独立处理。若采纳 SDK 修复，更新 #86 后取得新 SHA，同步更新 Drel 的 `framework-revision.txt`，再与 #189 联调。脚本固定旧版本，新提交应在新工作区运行仓库内的 `bash tools/ci/verify-macos.sh`。
3. 必需检查和评审完成后，建议先合 SDK，再合 Drel，使用保留提交历史的合并方式。Drel 涉及 API Worker，合入前核对生产部署审批和回退方案。若整体回退，先回退 Drel，再回退 SDK。发布服务 #24 单独决策。
