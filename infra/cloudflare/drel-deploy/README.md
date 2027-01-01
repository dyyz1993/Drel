# Drel 官网代部署

这是 drel.app 运营者的一次性配置。自托管用户只需授权一个有 Workers 部署权限的账户，等待网页显示配对码，在 Drel 扫码核对地址并确认。多账户授权会停止，不会自动挑选账户。未开启 OAuth 时仍可使用[手动部署](../drel-private/README.md)。

## 上线前

1. 在 Cloudflare [创建 OAuth 客户端](https://developers.cloudflare.com/fundamentals/oauth/create-an-oauth-client/)，使用 Authorization Code、响应类型 code、client_secret_basic 和精确回调地址 `https://drel.app/deploy/callback`。使用 PKCE S256。创建与编辑向导没有 PKCE 选项，流程照常在授权请求里带 `code_challenge`，实测 Cloudflare 接受。Logo 可在 Advanced options 里填 `https://drel.app/assets/drel-message-avatar.png`，Cloudflare 会把图片转存到自家 CDN，同意页按转存地址显示。
2. scope 选 **Workers Scripts Write**（标识符 `workers-scripts.write`）。创建向导的勾选界面里没有这一档（界面只给 Admin / Edit / 两档只读），要登记它得用控制台自己的接口：`PATCH /api/v4/accounts/<账户 ID>/oauth_clients/<客户端 ID>`，请求体 `{"scopes":["workers-scripts.write"]}`，之后以 `GET` 同一地址读回的 `scopes` 为准（界面会把它错显示成 Edit）。**`workers-scripts.edit`（Workers Editor）不能上传脚本。** 2026-12-30 线上第一次真实部署：它的令牌能列出授权账户、读取账户的 workers.dev 子域名（均 200），`PUT …/workers/scripts/<name>` 被 403「No access to the specified resource.」拒绝；换成 `workers-scripts.write` 后同一流程上传与启用子域名均 200。客户端没登记的 scope 直接申请会被授权服务器以 `invalid_scope` 拒绝。经过见[验证记录](../../../docs/testing/results/private-cloudflare-push.md)。不勾离线刷新、DNS 或账单。授权 URL 的 `scope` 必须是客户端登记清单的子集。
3. 在生产 Pages 的 Functions 环境设置 `DREL_CF_CLIENT_ID`、`DREL_CF_CLIENT_SECRET`（加密 Secret）和 `DREL_CF_SCOPES`，最后一项填实际标识符，例如 `workers-scripts.write`，多个用单个空格分隔。不要注入静态构建或前端。只有三项配置就绪且来源为 drel.app 时，官网才展示授权按钮。配置探测不验证权限。变量在下一次生产部署时生效，保存不会触发部署。
4. 先在所属账户走通扫码、APNs 和撤销测试。对外开放前按 Cloudflare 要求提供图标、验证域名并确认公开客户端。公开操作不可逆。确保回调路由不注入分析脚本、不记录授权码和请求体。移除配置并重新部署可关闭入口，已部署的私有 Worker 不受影响。

## 边界和恢复

- Pages Function 通过同一浏览器的十分钟安全 Cookie 验证授权状态。在服务端短暂处理令牌，每次新建随机命名的 Worker。尚未开通 workers.dev 的账户会尝试注册随机子域名。不会覆盖指定名称的已有服务。重复授权会新建实例。
- 部署模板与官网来自同一版本。官网暂时处理管理员配对密钥并返回给当前浏览器，不持久化。浏览器检查部署标识，再直连新 Worker 换取一次性配对码。请在关闭页面前保存地址与配对密钥。配对成功后可把单设备发布凭据单独交给可信 MCP 客户端。
- 成功和失败都会尝试撤销已取得的令牌。遇到网络中断或撤销提示，请在 Cloudflare 检查授权并手动撤销。上传结果不明时先查看账户下新增的 Worker。若仅路由启用失败，保留密钥，启用对应 workers.dev 地址后点「重新检查网关」。配对码过期或被替换时点「重新生成配对码」。两种情况都会复核原网关的部署标识，均不会重跑 OAuth 或新建实例。关闭页面后需直接访问 Worker 并输入保存的密钥。丢失密钥时在该 Worker 更新 PAIRING_SECRET。删除不再需要的实例前先备份应用。
- 部署失败时页面按原因提示：`permissions` 是授权缺少权限，`accounts` 是授权了多个账户，`upload`、`enable`、`subdomain` 是对应那一步没有成功。其余故障（连接中断、超时、无法解析的响应）在 Functions 日志里有一行 `drel deploy stopped at <阶段>: <错误类型>`，响应里同时带 `stage`；日志和响应都不含错误原文和任何凭据。
- 这条路由运行在 workerd 里，不在 Node 里。workerd 只在开了 `fetch_redirect_error` 兼容标志时才接受 `fetch` 的 `redirect: "error"`，否则请求发出前就抛 TypeError；2026-12-30 线上第二次失败正是如此（换令牌第一步即中断，页面显示「无法确认部署结果」）。代码统一用 `redirect: "manual"`：3xx 在 `response.ok` 下同样算失败，令牌不会被转发到跳转目标，因此不依赖该标志。改动这段逻辑后要跑下面的本地验证，其中有一条用生产兼容日期、不带任何标志，在 workerd 里跑完整条路由。
- 部署出的网关默认直连 Apple：消息在你的 Worker 里加密后直接发给 APNs，Drel 官方服务只按小时发放 APNs 令牌（`GET /managed-push/apns-token`，全舰队共用一个），不接触消息、收件人或设备令牌（ADR-0007）。要回到经官方转发的模式，给 Worker 加变量 `DREL_MANAGED_RELAY=1`。
- 授权完成后的配对页有一块可展开的点击动画「数据怎么流」（「发一条通知」「发布一个应用」各走一遍：一行四站，令牌 tag 从 Drel 贴到消息上带到 Apple；Drel 挂在 Worker 下方，标「只发令牌」）：回调页（drel.app 上）用站点资源 `/assets/flow.js` 与 `/assets/flow.css`，Worker 自己的配对页用 Worker 内嵌的 `/flow.js` 与 `/flow.css`（和二维码库一样作为模块随部署上传，`tools/build-drel-deploy.mjs` 把 `docs/site/assets/flow.js`、`flow.css` 打进快照）。这两个文件是组件的唯一源文件，官网 `/self-hosted/` 用的也是它们；改了要重新跑 `node tools/build-drel-deploy.mjs`，两处才会一起更新。
- 配对后点「发布示例并发送通知」可体验[离线清单](../drel-private/README.md)。OAuth 模板只对 drel.app 放行健康检查、配对、配对进度及固定示例的跨域调用。授权依据仍是本机的独立发布令牌。通用 MCP 接口未放开跨域权限。

## 本地验证

在仓库根目录使用 Node 22.19 或更高版本运行以下命令。测试模拟 Cloudflare 控制面：用本地 workerd 启动实际上传的模块，并在生产兼容设置下的 workerd 里跑 `/deploy` 路由本身。不会连接用户账户。CI 的 Repository Conventions 也跑同一组测试。

```sh
npm ci --prefix infra/cloudflare/drel-private
node tools/build-drel-deploy.mjs
node --test infra/cloudflare/drel-deploy/provision.test.mjs
infra/cloudflare/drel-private/node_modules/.bin/wrangler pages functions build --outdir=build/functions-check
```

正常的网站构建会自动生成 `build/drel-deploy/snapshot.json`，该文件在静态目录外。请从仓库根目录执行 Pages 部署，以便打包 Functions。
