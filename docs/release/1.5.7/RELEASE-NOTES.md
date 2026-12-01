# Drel 1.5.7 What's New

Status: release notes for 1.5.7 (build 165), prepared 2026-12-01.

1.5.7 makes the "add app by address" screen accept plain HTTP and LAN
addresses so apps served from the user's own network open directly.

## zh-Hans

```text
Drel 1.5.7 更新

• "输入应用地址"（手输、粘贴或拍摄二维码填入）现在支持 http 与局域网地址（例如 http://192.168.1.10:8080 或 http://nas.local:5000），家里服务器上的应用可以直接打开
• 首次访问局域网时 iOS 会弹本地网络权限询问，允许后即可使用
• 推送打开应用的安全边界不变：远端推送仍然只能打开公网 HTTPS 地址
```

## en-US

```text
Drel 1.5.7

• "Add app by address" and scanning now accept plain HTTP and LAN addresses (for example http://192.168.1.10:8080 or http://nas.local:5000), so apps on your own network open directly
• The first visit to the local network triggers the iOS local-network permission prompt; allow it once and you are set
• The security boundary for pushes is unchanged: remote pushes can still only open public HTTPS addresses
```
