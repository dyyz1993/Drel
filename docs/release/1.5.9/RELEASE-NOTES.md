# Drel 1.5.9 What's New

Status: release notes for 1.5.9 (build 175), prepared 2026-12-05.

1.5.9 lets an authorized web app take a screenshot of itself and hand it back after the user marks it, so a chat can look at what is wrong in the UI.

## zh-Hans

```text
Drel 1.5.9 更新

• 已授权的网页应用可以截图反馈：点击页面上的按钮后弹出授权确认，截图进入标注界面，可双指放大、框选、打字、马赛克、撤销；可以直接发送，也可以标完再发
• 马赛克是真正的打码：拖选的区域会被像素化，原内容不可还原，适合遮住密钥、手机号等
• 图片在本机压缩为 WebP（默认无损），也可以选 JPEG 或 PNG；应用本身不上传任何内容，图片交回给网页由它自己发送
• 已授权的网页应用仍可从相册选图、拍照和选择视频（与 1.5.8 相同）：相册由系统选择器完成，拍照需要系统相机权限
• 「SDK 体验室」新增「截图标注」，可以在应用里直接试整条流程
• 修复：体验室偶尔停在「准备中…」需要重新进入的问题
```

## en-US

```text
Drel 1.5.9

• Authorized web apps can now capture a screenshot for feedback: tap a button in the page, confirm the permission, annotate (pinch to zoom, rectangles, mosaic, text, undo), and send with or without marking
• The mosaic is a real redaction: the dragged region is pixelated and the original content cannot be recovered, for keys, phone numbers and the like
• Images are compressed on device to WebP (lossless by default), or JPEG / PNG; Drel uploads nothing — the page gets the image and sends it through its own channel
• Authorized web apps can still pick photos from the library, take a photo with the camera and choose a video (as in 1.5.8): the library uses the system picker, the camera asks for the iOS camera permission
• The SDK Lab gains a 截图标注 entry so the whole flow can be tried in the app
• Fixed: the SDK Lab could stay on "准备中…" until it was reopened
```
