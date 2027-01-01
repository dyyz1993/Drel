# 更新 Bridge API 和离线示例

## 扩展已有接口

以给 `haptic` 增加一种触感为例。在已锁定的 WebBridgeKit 实现支持这个值后，更新
[SDK 体验室目录](../../SuperApp/Sources/Views/SDKLab/SDKLabCatalog.swift)
里的参数选项、输出和示例。已有字段的选项、类型、必填状态和体验室示例值直接取自 Swift。
新增字段或改名时，在 [bridge.json](bridge.json) 对应的 `parameters`、`output`
或 `events` 下补一条英文说明。体验室的初始值不代表原生处理器在省略参数时采用的默认值。

## 接入新接口

1. 先在框架和宿主完成真实能力、开关和权限检查。更新 `framework-revision.txt` 及同级框架检出版本后再核对契约。文档生成器不会注册原生动作。
2. 在 `SDKLabCatalog.interfaces()` 增加 `.javascript` 条目，写明参数、返回字段、事件、宿主版本和可复制的调用示例。在 `SDKLabCatalog+Preconditions.swift` 增加同名调用条件，允许显式空数组。有真实示例页时也在 `SDKLabExampleApps` 中登记。
3. 在 [bridge.json](bridge.json) 的 `interfaces` 下添加同名条目，填写英文文案、各字段说明和 `access`。可参考 `share` 或 `sensors`。出现新类别或新示例时补充对应的英文名称。
4. 在仓库根目录运行下方命令，检查并提交生成的差异。更新已发布且带长期缓存的 Skill 下载包时，按仓库惯例更新版本号和下载链接。

| access | 对应的调用方式 |
| --- | --- |
| `appSession`、`always` | 父清单 `capabilities_v2` 的动作。授权范围与框架 `controlledAction`、`isGrantBasedAction` 核对。 |
| `capability` | 宿主按构建和特定能力开放的动作，例如媒体选择。 |
| `query` | 宿主白名单内的只读查询。 |
| `runtime` | 网页上可读取的运行环境字段。 |
| `module` | 独立 JavaScript 模块，受自己的来源和授权限制。 |

## 同步与检查

在有 Swift 编译器、Python 3 和 Node 22 或更新版本的环境中执行。将同级框架路径替换为当前锁定版本的实际路径。

```sh
python3 tools/build-drel-lab-preconditions.py --framework ../WebBridgeKit-Framework
node tools/build-drel-skills-index.mjs
```

`Export.swift` 编译 App 使用的 Foundation 目录代码。网页直接读取生成的
[双语目录](../../docs/site/docs/bridge/catalog.json)。中文索引、英文动作表、Skill 动作表和前提表也会同步更新。
深链接使用稳定 ID，例如 `/docs/bridge/?lang=zh#share`。改展示名无需改链接。原始 HTML、生成的 JSON 和预览页面无需逐项手改。

```sh
python3 tools/build-drel-lab-preconditions.py --check --framework ../WebBridgeKit-Framework
node tools/build-drel-skills-index.mjs --check
python3 tools/test-drel-reference.py
DREL_SKIP_DIAGRAMS=1 bash tools/build-drel-site.sh
python3 tools/verify-drel-site.py --dir build/drel-site-staging
python3 tools/serve-drel-site.py --port 8890
```

没有 `swiftc` 时，检查器只能在 Swift 输入摘要未变时复用已提交的导出数据。
改动 Swift 后必须重新编译。CI 在已有的 SDK Lab 检查和网站验证中执行校验。
修改图表时另跑 `bash tools/build-drel-diagrams.sh --check`。

## 离线应用

打开 [离线指南](../../docs/guides/offline-html-app-guide.md) 了解签名和更新流程。
[共用打包器](../drel_offline_packages.py) 把 `test_resources` 下的三个样例打包到完整的 Pages 快照。
原有脚本仍分别输出第一个、前两个和全部示例。新快照生成成功后才替换 `build/` 下指定的暂存目录。
`docs/offline/examples.json` 在暂存目录中生成，包含各样例的版本、资源大小和清单摘要。

在 `/docs/offline/#local` 选择一个解压目录。根目录须有 `package.json`，资源可与它同级或在
`v1/`、`files/` 中。若有 `manifest.webmanifest` 或 `gateway-manifest.json`，页面也会检查已提供的摘要绑定。
浏览器只在本机读取文件，不会运行应用或代替 Drel 验签。发布新版本时使用新资源路径，
重新生成摘要并让网关签名。上线前用真机验证下载、断网启动和更新失败后保留原版本。
