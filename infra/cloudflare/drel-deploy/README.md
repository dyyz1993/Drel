# Drel 官网代部署

这是 drel.app 运营者的一次性配置。自托管用户只需授权一个有 Workers 部署权限的账户，等待网页显示配对码，在 Drel 扫码核对地址并确认。多账户授权会停止，不会自动挑选账户。未开启 OAuth 时仍可使用[手动部署](../drel-private/README.md)。

## 上线前

1. 在 Cloudflare [创建 OAuth 客户端](https://developers.cloudflare.com/fundamentals/oauth/create-an-oauth-client/)，使用 Authorization Code、响应类型 code、client_secret_basic 和精确回调地址 `https://drel.app/deploy/callback`。使用 PKCE S256。
2. 按 Cloudflare 当前的 scope 目录选取能列出授权账户、读取和注册账户 workers.dev 子域名、上传 Worker（含 SQLite Durable Object 迁移及 Secret）和启用脚本子域名的最小范围。务必在测试账户核对这几项 API 的实际授权，不请求离线刷新、DNS 或账单权限。
3. 在生产 Pages 的 Functions 环境设置 `DREL_CF_CLIENT_ID`、以单个空格分隔的实际 scope 标识符 `DREL_CF_SCOPES`，并将 `DREL_CF_CLIENT_SECRET` 设为加密 Secret。不要注入静态构建或前端。只有三项配置就绪且来源为 drel.app 时，官网才展示授权按钮。配置探测不验证权限。
4. 先在所属账户走通扫码、APNs 和撤销测试。对外开放前按 Cloudflare 要求提供图标、验证域名并确认公开客户端。公开操作不可逆。确保回调路由不注入分析脚本、不记录授权码和请求体。移除配置并重新部署可关闭入口，已部署的私有 Worker 不受影响。

## 边界和恢复

- Pages Function 通过同一浏览器的十分钟安全 Cookie 验证授权状态。在服务端短暂处理令牌，每次新建随机命名的 Worker。尚未开通 workers.dev 的账户会尝试注册随机子域名。不会覆盖指定名称的已有服务。重复授权会新建实例。
- 部署模板与官网来自同一版本。官网暂时处理管理员配对密钥并返回给当前浏览器，不持久化。浏览器检查部署标识，再直连新 Worker 换取一次性配对码。请在关闭页面前保存地址与配对密钥。配对成功后可把单设备发布凭据单独交给可信 MCP 客户端。
- 成功和失败都会尝试撤销已取得的令牌。遇到网络中断或撤销提示，请在 Cloudflare 检查授权并手动撤销。上传结果不明时先查看账户下新增的 Worker。若仅路由启用失败，保留密钥，启用对应 workers.dev 地址后点「重新检查网关」。配对码过期或被替换时点「重新生成配对码」。两种情况都会复核原网关的部署标识，均不会重跑 OAuth 或新建实例。关闭页面后需直接访问 Worker 并输入保存的密钥。丢失密钥时在该 Worker 更新 PAIRING_SECRET。删除不再需要的实例前先备份应用。
- 配对后点「发布示例并发送通知」可体验[离线清单](../drel-private/README.md)。OAuth 模板只对 drel.app 放行健康检查、配对、配对进度及固定示例的跨域调用。授权依据仍是本机的独立发布令牌。通用 MCP 接口未放开跨域权限。

## 本地验证

在仓库根目录使用 Node 22.19 或更高版本运行以下命令。测试模拟 Cloudflare 控制面，用本地 workerd 启动实际上传的模块。不会连接用户账户。

```sh
npm ci --prefix infra/cloudflare/drel-private
node tools/build-drel-deploy.mjs
node --test infra/cloudflare/drel-deploy/provision.test.mjs
infra/cloudflare/drel-private/node_modules/.bin/wrangler pages functions build --outdir=build/functions-check
```

正常的网站构建会自动生成 `build/drel-deploy/snapshot.json`，该文件在静态目录外。请从仓库根目录执行 Pages 部署，以便打包 Functions。
