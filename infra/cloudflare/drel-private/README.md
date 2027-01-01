# Drel 私有推送与离线应用网关

[![Deploy to Cloudflare](https://deploy.workers.cloudflare.com/button)](https://deploy.workers.cloudflare.com/?url=https://github.com/dyyz1993/Drel/tree/main/infra/cloudflare/drel-private)

适合个人或小团队。请使用支持私有应用网关配对的 Drel 版本。旧版可能仅绑定推送。使用自己的 Cloudflare Workers Free 账户、一个 SQLite Durable Object 和本地二维码脚本，无需 VPS、D1、自有域名或 Apple 开发者账号。通知由你的 Worker 加密后直达 Apple；Drel 官方服务只按小时发放 APNs 令牌，不接触消息、收件人或设备令牌（ADR-0007）。免费额度由同一账户的应用共享，超限可能导致请求失败。

## 部署与配对

1. 点击部署按钮，在 Cloudflare 确认创建独立 Worker 和 Durable Object。使用密码管理器生成并保存一串随机密钥，填入 **PAIRING_SECRET**。推荐运行 `openssl rand -hex 32`。若导入界面未询问，在 Worker 设置的 Variables and Secrets 中添加同名 **Secret**，保存并部署。仅支持 32–128 位英文字母、数字、下划线和连字符。未配置时网关拒绝配对。
2. 用浏览器打开新 Worker 的 HTTPS 根地址，输入配对密钥。页面上「数据怎么流」可展开一段点击动画（「发一条通知」「发布一个应用」各经过哪几站，Drel 只发令牌），脚本和样式由这个 Worker 自己提供（`/flow.js`、`/flow.css`，随 `public/` 一起上传）。二维码由浏览器本地生成。10 分钟内用 Drel 扫描、点击「在 Drel 中打开」或粘贴配对链接导入。保持页面打开，iPhone 确认配对后，展开并分别保存 MCP 配置和事件令牌。链接和二维码仅供配对，切勿转发截图。每次生成将作废上一个未使用的链接。
3. 在 iPhone 上打开设置 → 推送通道 → 添加或管理自定义通道 → 扫描配置码。核对主机和接口并确认后，网关在本机登记该设备：APNs 设备令牌和 X25519 公钥只保存在你自己的 Worker 里，不上传官方。无需人工登记网关域名。每台设备各自生成一次配对码。同一设备标识重新配对会保留应用，轮换发布、目录和事件令牌。更换服务器、令牌失效或 App 提示重新连接时，请重新生成配对码。仅粘贴裸域名不会获得配对权限。
4. 检查原生确认框是否同时列出推送和应用网关。App 会校验 HTTPS 地址、公钥、健康状态和新目录。确认后自动切换到新通道和应用网关。切换网关不会继承之前的应用权限。请在移除设备前备份源码。在 App 内成功撤销配对会删除该设备的云端应用和发布授权。删除 Worker 本身不会触发注销。

模板在自己的 Worker 中托管签名目录和资源，不申请官方明文推送的域名白名单权限。发送不经过官方服务：只有 APNs 令牌（每小时一个）来自 `https://api.drel.app/managed-push/apns-token`。令牌服务短暂不可用时网关沿用当前令牌直到到期前一分钟，拿不到令牌时发送会明确失败，不会回退到明文通道。令牌服务健康检查为 `https://api.drel.app/managed-push/health`，私有 `/health` 报告本地配置状态和投递方式（`relay`）。

## 投递方式

默认是**直达 Apple**：网关用设备公钥在本机封装消息，再用 Drel 官方服务按小时发放的 APNs 令牌直接请求 `api.push.apple.com`。消息、收件人和设备令牌都不经过官方服务；令牌只允许做仓库里已公开的社区密钥本来就能做的事。令牌每 50 分钟轮换一次，全舰队共用一个，网关在剩余 10 分钟时续取，Apple 不再认可当前令牌（403）时续取一次再重发。

设置变量 `DREL_MANAGED_RELAY=1` 可回到**官方加密转发**：网关把密文信封交给 `api.drel.app/managed-push`，由官方服务代发 Apple。这是本决定之前部署的网关的方式，保留不变。`/health` 的 `relay` 字段报告当前方式（`apns-direct` 或 `managed-encrypted`）。

## 先试一次离线安装

配对成功后可直接点「发布示例并发送通知」。此操作会在本机目录创建一个「出发清单」应用，首次占用 16 个名额中的一个。收到通知后在 iPhone 上点开，核对来源和名称再确认安装。断开网络，在应用中心打开示例，试着勾选清单并重置。勾选进度只在当前页面保留。

- 只有点击按钮才会发布。页面直连私有 Worker 的 `POST /self-hosted/sample`，使用本机发布令牌，正文必须为空。Worker 将内置的 `drel-trail` 版本 1 交给 `publish_offline_app`，不接受该路径传入的自定义代码。通用 MCP 接口仍在 `/mcp`。
- 若发布成功但通知未确认，点击「重发安装通知」会复用同一份签名包。相同标识已有其他内容或更高版本时，示例不会覆盖它。APNs 接受通知并不代表送达或安装完成。
- 二维码过期或被替换时，可在当前页面重新生成。手动部署需重新输入配对密钥。通过官网授权的部署会先复核原网关的部署标识，无需重新授权。

## 通过 MCP 发布离线应用

在配对成功页展开「连接 AI 助手」，将 **MCP 配置**复制到支持 Streamable HTTP 和自定义请求头的客户端。对于单独填写连接信息的客户端，使用私有 Worker 的 `/mcp` 地址，设置 `Authorization: Bearer <publishToken>`。不要把令牌写进聊天、URL、仓库或日志。每次配对只在当前浏览器页面提供一次发布配置。

可以让助手执行以下任务。

> 调用 list_apps 查看版本。用 publish_offline_app 发布一个名为“随手记”的离线 HTML 应用，slug 用 notes，入口为 index.html，所有文件使用相对路径。若已存在，先让我确认更新，再递增版本。

工具参数示例

```json
{
  "slug": "notes",
  "name": "随手记",
  "version": 1,
  "files": [
    {"path": "index.html", "content": "<!doctype html><meta charset=utf-8><body><button>点我</button><script src=notes.js></script>"},
    {"path": "notes.js", "content": "document.querySelector('button').onclick = e => e.target.textContent = '离线可用'"}
  ]
}
```

- 客户端使用 JSON-RPC 2.0。工具返回 `published`、`appId`、`version` 和 `notification`。`accepted` 仅表示 APNs 接受请求。若返回 `failed`，应用已保存，可用相同参数重发通知。相同版本不能更改内容，更新时使用同一 slug 和更大的正整数版本。
- 点开通知，确认名称、版本和域名，再点「安装并打开」。Drel 验证 Ed25519 签名、资源清单 SHA-256 及每个文件的大小与摘要，通过后切换本地版本。安装完成后从应用中心离线打开。外部 API、字体和 CDN 不会自动缓存。发布工具不授予任何原生权限，也不支持 iOS 二进制包。
- 每台设备最多 16 个应用，每个应用保留最新一版。每次请求 JSON 最多 2 MiB，解码后所有文件合计最多 1 MiB、最多 64 个文件。必须提供非空 `index.html`。文件路径使用英文、数字、短划线、下划线和点，子目录用 `/` 分隔。支持 HTML、CSS、JS、JSON、TXT、SVG、PNG、JPG、JPEG、WebP、GIF 和 WOFF2。文本默认 UTF-8，二进制文件请设置 `"encoding":"base64"`。
- 签名密钥由 Worker 首次使用时生成，保存在本机部署的 SQLite Durable Object。无需额外开通 R2。每次安装会请求目录、资源清单和各文件，消耗部署者的请求、CPU 和存储额度。大型或复杂包可能先触及 Cloudflare 套餐上限。
- 二维码只含服务器地址、一次性票据和公钥。设备使用票据向 `GET /api/v1/gateway` 交换独立的只读目录地址。匿名 `GET /api/v1/html-apps` 只返回空目录。发布令牌仅能列出该设备的私有应用和发布更新。事件令牌只读投递状态。
- **隐私边界**。源码在用户的 Worker 中明文存储。目录和资源使用随机访问链接，知晓链接的人可读取对应内容。请勿在应用中嵌入密钥，也不要公开目录、资源 URL 或访问日志。主动撤销成功后，云端链接失效，已下载到设备的内容需单独删除。若设备离线移除，本地无法保证服务器撤销成功。Apple 只接触密文信封；Drel 官方服务只发放每小时一个的 APNs 令牌，不接触消息。

## 推送、立即拉取和等待

在本地安全设置 GATEWAY（无结尾斜线的私有 HTTPS 地址）、DEVICE_KEY（App 推送地址最后一段）和 WAIT_TOKEN（配对页面单独显示的令牌）。事件令牌沿用配对响应中的 `waitToken`，无发送权限。

**立即拉取**会返回该配对最近一次 APNs 接收状态和毫秒时间戳，例如 `{"status":"accepted","acceptedAt":1790000000000}`。没有记录时返回 `{"status":"empty"}`。可将上次的 acceptedAt 作为 `?since=` 参数，只检查之后的投递。读取不会清除记录。每台设备仅保留最新时间，重新配对或撤销时清除。升级前的投递不回填。

```sh
curl -sS -X POST "$GATEWAY/api/v1/events/pull" \
  -H "Authorization: Bearer $WAIT_TOKEN"
```

私有部署不设官方每天 30 次的试用上限，仍受 Cloudflare 账户配额限制。请避免高频轮询。需要支持请发邮件至 [support@drel.app](mailto:support@drel.app)，请勿附上任何令牌或配对码。

**等待下一次投递**仅在私有部署开放。在一个终端先等待，在另一终端推送。

```sh
curl -sS --max-time 70 -X POST "$GATEWAY/api/v1/events/wait?timeout=60" \
  -H "Authorization: Bearer $WAIT_TOKEN"
```

```sh
curl -sS "$GATEWAY/push" -H 'Content-Type: application/json' \
  --data "{\"deviceKey\":\"$DEVICE_KEY\",\"title\":\"Drel\",\"body\":\"构建完成\"}"
```

- 等待支持 1–60 秒整数，默认 60。每台设备只允许一个未完成的等待，重复请求返回 409。令牌不正确返回 401，撤销时返回 410。仅返回等待期间该设备下一次成功转发的 `{"status":"accepted"}` 或 `{"status":"timeout"}`。APNs 接收不代表 iPhone 已显示、用户已读或身份验证成功。不会返回验证码、消息内容或历史事件。网关更新、断线可能中断等待，客户端需自行决定是否重新等待。
- 支持 JSON 的 `POST /push`、`POST /<deviceKey>` 和 `POST /push/<deviceKey>`。普通消息支持 title、body、url。兼容基础 `GET /<deviceKey>/<标题>/<正文>`，URL 会留在请求记录中，敏感内容请避免使用 GET。推送地址有发送权限，请妥善保管。
- 私有 Worker 会接触普通消息明文，使用设备公钥封装后再转发。若需对私有 Worker 也隐藏内容，请在发送端使用 [Drel 加密示例](https://github.com/dyyz1993/Drel/blob/main/Server/examples/drel-encrypt-and-push.mjs) 并通过独立可信渠道核对设备公钥。给该通道发信时在加密前的 payload 内包含 `drelSourceChannel`，值为 `drel.selfhosted.` 加小写网关 origin。已封装的 drelEnvelope 原样转发，最大 3200 个 base64url 字符。过长返回 413。
- Apple 可见加密信封、消息标识、时序及大小等元数据；Drel 官方服务看不到任何一条消息，它每小时只见网关来取一次令牌。请勿将敏感信息写入 messageID。网关不保存通知历史；只有下文的「长内容」会存下，存的是封给手机的密文。默认关闭 Workers Observability，仍须保护账户权限和客户端日志。

## 推送长内容：Markdown、网页或应用包

一条通知最多 4 KB。更长的内容随 `content` 一起推给你的 Worker：Worker 用手机公钥把它封起来存下，通知里只带一个引用，Drel 打开这条消息时再从你的 Worker 取。

```sh
curl -sS "$GATEWAY/push" -H 'Content-Type: application/json' \
  --data "{\"deviceKey\":\"$DEVICE_KEY\",\"title\":\"本周周报\",\"body\":\"点开查看\",\"content\":{\"kind\":\"markdown\",\"markdown\":\"# 周报\\n\\n正文……\"}}"
```

| `kind` | 字段 | 打开后 |
| --- | --- | --- |
| `markdown` | `markdown` | 详情页渲染 Markdown |
| `html` | `html` | 详情页渲染网页 |
| `package` | `package`（base64 的 zip，含 `index.html` 和相对路径资源），可选 `entry` | 解包后从包内加载 |

- 单条上限默认 8 MiB（`DREL_CONTENT_MAX_BYTES`）。这是 Cloudflare 的边界：Worker 一个 isolate 只有 128 MB 内存，要同时放下请求、解码和封装后的副本。取走前保留 30 天、取走后 7 天，网关里总量默认 200 MiB，超了最旧的先删（`DREL_CONTENT_*`，见 `.dev.vars.example`）。免费版整个账户只有 5 GB 存储，一个 Worker 1 GB。
- 自己在发送端封装通知的，先 `POST /self-hosted/content`（同样的 `deviceKey` 与 `content`）拿到 `contentRef`，放进自己封的 payload 再推送。引用只能给同一台设备用。
- 手机用配对时的读取令牌（就是读应用目录的那个）调 `GET /api/v1/content/{id}?reader=…` 取回信封，用打开通知的同一套算法解开，存到本地后断网也能重看。还没取到就断网的消息会提示需要联网。撤销配对会一起删掉这台设备的内容。
- 隐私边界：内容随请求明文到达 Worker（它要替你封装），落盘只有密文；读取要令牌；Apple 只看到引用。包内文件的检查（路径、数量、解压后大小、文件类型）由 Drel 完成。接口细节见[自托管推送 API](../../../docs/api/drel-selfhosted-push.md)。

## 独立验证

本目录可单独复制。使用 Node.js 22.19+ 或 24，运行 `npm ci`、`npm test`、`npm run check`。完整超时验证使用 `FULL_WAIT=1 npm test`。测试在本机 workerd 中使用模拟上游，不联系 Apple。开发时用未提交的 .dev.vars 设置独立测试密钥，再运行 `npm run dev`。开发服务器的真实配对和推送仍会联系官方服务，测试请使用自动化测试套件。
