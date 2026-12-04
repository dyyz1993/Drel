# Drel 1.5.8 What's New

Status: release notes for 1.5.8 (build 172), prepared 2026-12-04.

1.5.8 adds the SDK Lab, opens native photo and video picking to trusted web
apps, ships the web preview SDK, and fixes the lifted input bar and two
authorization problems.

## zh-Hans

```text
Drel 1.5.8 更新

• 新增「SDK 体验室」：首页和"我的应用"都能进入，可以逐个体验 SDK 的每项能力，查看调用方式、类型定义和入参 / 出参日志，一键复制带版本号的 Skill 与文档地址，遇到问题可以直接反馈
• 已授权的网页应用新增支持从相册选图、拍照和选择视频：图片、视频先在本机压缩再交给页面；相册由系统选择器完成，拍照需要你在系统弹窗里允许相机
• 支持该能力的网页应用（目前是新版 VOT）可以把文件预览用原生半屏或全屏打开：点一下即开，拖动标题栏可放大，关闭后回到原来的浏览位置
• https://drel.app/launch/… 链接可以直接拉起 Drel（冷启动和运行中都支持）
• 修复：网页已经自己避让底部安全区时，输入框仍被多抬一截的问题
• 修复：打开应用时偶发卡死，以及同一次授权失效重复弹窗的问题；打开已注册应用的链接时不再丢失路径
```

## en-US

```text
Drel 1.5.8

• New "SDK Lab" on the home screen and under My Apps: try every SDK capability, see how each call is made with its typed parameters, read redacted request and response logs, copy versioned skill and documentation links, and send feedback directly
• Authorized web apps can now pick photos from the library, take a photo with the camera and choose a video: images and videos are compressed on the device before the page receives them. The library uses the system picker, and the camera asks for permission in the system prompt
• Web apps that support it (the new VOT today) can open a file preview in a native half-screen sheet or in full screen: one tap to open, drag the title bar to expand, and closing returns to where you were
• https://drel.app/launch/… links now open Drel directly, both on cold start and while it is running
• Fixed: an in-page input bar was lifted too far above the bottom edge when the page already kept its own safe-area padding
• Fixed: the app could hang while opening an app, one expired authorization could prompt more than once, and links to registered apps lost their path
```
