# Drel 1.5.10 What's New

Status: release notes for 1.5.10 (build 188), updated 2026-12-30.

1.5.10 lets a user run their own push service and app gateway and connect it to Drel with one scanned code,
and lets that gateway hand offline HTML apps to the phone through a push.
The official hosted channel stays the default and needs no setup.

## zh-Hans

```text
Drel 1.5.10 更新

• 自托管推送：可以部署自己的 Drel 推送服务（在自己的 Cloudflare 账号，或自己的服务器），然后在「设置 → 推送通道 → 添加或管理自定义通道」扫描配置码完成配对；一次扫码同时连上同源的推送服务和签名应用目录
• 扫描配置码需要相机权限（用途：扫描你部署的 Drel 自托管推送配置码，以及在网页应用中拍照上传图片）；不允许相机时，可以改为粘贴服务器地址或配置码，完成同样的配对
• 通知内容加密后经 Drel 官方中继转发到 iPhone，自建服务不需要持有 Apple 推送证书或密钥；配置码 10 分钟内有效、只能使用一次
• 离线应用安装：自己的私有网关通过 MCP 工具（list_apps、publish_offline_app）发布带签名的 HTML 应用包后，手机会收到一条推送；点开并确认后，Drel 校验签名、文件摘要和大小再安装，之后断网也能打开；每台设备最多保留 16 个应用，每个包最多 64 个文件、解码后 1 MiB
• 发布令牌需要单独复制到你信任的 MCP 客户端；应用包存放在你自己的 Cloudflare Worker 里，知道下载链接的人可以读取内容；撤销后本机会移除对应的应用
• 配网页面可以直接「发布示例并发送通知」，不需要先配置 AI 客户端
• 自建网关可以读取即时投递回执，或最多等待 60 秒；回执只表示 Apple 已接收通知，不代表已读或已安装；官方中继的即时回执默认关闭
• 官网的自托管页面（drel.app/self-hosted）新增 Cloudflare 一键部署入口和配对页；部署按钮指向本仓库的 Cloudflare 模板
• 已授权的网页应用仍可从相册选图、拍照和选择视频（与 1.5.9 相同）：相册由系统选择器完成，拍照需要系统相机权限
```

## en-US

```text
Drel 1.5.10

• Self-hosted push: deploy your own Drel push service (in your own Cloudflare account, or on your own server) and pair it under Settings → Push channels → Add or manage custom channels by scanning its configuration code; one scan connects both the push service and the signed app catalog served from the same origin
• Scanning the code needs the camera permission (purpose: scan the Drel self-hosted push configuration code you deployed, and take photos in web apps); if the camera is not allowed, paste the server address or configuration code instead — it pairs the same way
• Notification content is encrypted and forwarded to the iPhone through Drel's official relay, so the self-hosted service never holds an Apple push certificate or key; a configuration code is valid for 10 minutes and can be used once
• Offline app installation: after your private gateway publishes a signed HTML app bundle through its MCP tools (list_apps, publish_offline_app), the phone receives a push; open it and confirm, and Drel verifies the signature, file digests and sizes before installing — the app then opens offline; at most 16 apps are kept per device, 64 files and 1 MiB decoded per bundle
• The publishing token is copied separately into an MCP client you trust; bundles are stored in your own Cloudflare Worker, and anyone with the download link can read them; revoking removes the app from the device
• The pairing page can publish the sample checklist and send its notification without an AI client
• A self-hosted gateway can read a delivery receipt immediately or wait up to 60 seconds; a receipt only means Apple accepted the notification, not that it was read or installed; immediate receipts on the official relay are off by default
• The self-hosted page on drel.app gains a Cloudflare one-click deploy entry and a pairing page; the deploy button points at this repository's Cloudflare template
• Authorized web apps can still pick photos from the library, take a photo with the camera and choose a video (as in 1.5.9): the library uses the system picker, the camera asks for the iOS camera permission
```
