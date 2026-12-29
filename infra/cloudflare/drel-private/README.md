# Drel 私有推送网关

[![Deploy to Cloudflare](https://deploy.workers.cloudflare.com/button)](https://deploy.workers.cloudflare.com/?url=https://github.com/dyyz1993/Drel/tree/main/infra/cloudflare/drel-private)

面向使用正式版 Drel 的个人或小团队。使用自己的 Cloudflare Workers Free 账户、一个 SQLite Durable Object 和本地二维码脚本，无需 VPS、D1、自有域名或 Apple 开发者账号。官方负责最后一段加密 APNs 转发。免费额度由同一账户的应用共享，超限可能导致请求失败。

## 部署与配对

1. 点击部署按钮，在 Cloudflare 确认创建独立 Worker 和 Durable Object。使用密码管理器生成并保存一串随机密钥，填入 **PAIRING_SECRET**。推荐运行 `openssl rand -hex 32`。若导入界面未询问，在 Worker 设置的 Variables and Secrets 中添加同名 **Secret**，保存并部署。仅支持 32–128 位英文字母、数字、下划线和连字符。未配置时网关拒绝配对。
2. 用浏览器打开新 Worker 的 HTTPS 根地址，输入配对密钥。二维码由浏览器本地生成。10 分钟内用 Drel 扫描、点击「在 Drel 中打开」或粘贴配对链接导入。保持页面打开，iPhone 确认配对后展开并保存事件令牌。链接和二维码仅供配对，切勿转发截图。每次生成将作废上一个未使用的链接。
3. 在 iPhone 上打开设置 → 推送通道 → 添加或管理自定义通道 → 扫描配置码。核对主机和接口并确认后，网关用独立随机别名在官方加密服务自动配对并注册该设备。官方只收到别名、设备令牌和 X25519 公钥。无需人工登记网关域名。每台设备各自生成一次配对码。重新配对会更换事件令牌。更换服务器、令牌失效或 App 提示重新连接时，请重新生成配对码。仅粘贴裸域名不会获得配对权限。
4. 在 Drel 中切换到该自托管通道并复制推送地址。移除设备前请在 App 内撤销配对，网关将同时向官方注销该别名。删除 Worker 本身不会触发注销。

该模板注册的是**加密推送通道**。它不申请官方明文推送的域名白名单权限，不提供 HTML 应用清单托管。官方加密服务不可用时，注册或发送会明确失败，不会回退到明文通道。官方服务健康检查为 `https://api.drel.app/managed-push/health`，私有 `/health` 只报告本地配置状态。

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
- 官方与 Apple 可见加密信封、消息标识、时序及大小等元数据。请勿将敏感信息写入 messageID。网关不保存消息历史。默认关闭 Workers Observability，仍须保护账户权限和客户端日志。

## 独立验证

本目录可单独复制。使用 Node.js 22.19+ 或 24，运行 `npm ci`、`npm test`、`npm run check`。完整超时验证使用 `FULL_WAIT=1 npm test`。测试在本机 workerd 中使用模拟上游，不联系 Apple。开发时用未提交的 .dev.vars 设置独立测试密钥，再运行 `npm run dev`。开发服务器的真实配对和推送仍会联系官方服务，测试请使用自动化测试套件。
