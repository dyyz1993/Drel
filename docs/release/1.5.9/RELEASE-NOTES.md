# Drel 1.5.9 What's New

Status: release notes for 1.5.9 (build 187), updated 2026-12-19.

1.5.9 lets an authorized web app take a screenshot of itself and hand it back after the user marks it, so a chat can look at what is wrong in the UI.
The SDK Lab (SDK 体验室) gains a Bluetooth card, a preconditions notice on every interface and seven example apps.

## zh-Hans

```text
Drel 1.5.9 更新

• 截图标注全新升级（编号说明 + 玻璃工具条）：点截图直接贴 24pt 多色编号（①–⑩ 每号不同颜色），顶部自动弹出说明框输入对应文字；按住「编号」按钮上滑可快速跳回已有编号；底部玻璃工具条支持左边缘竖排停靠或折叠，右下角实心绿「完成」一键交回
• 编号说明支持「结构化文本 + 底部合成图」：网页可同时拿到带标注图、编号说明数组、说明排在截图下方的单张合成图（22pt 多色编号 + 清晰行距，保持真机 @3x 分辨率）以及无标注原图
• 放大黑边与防漂移：100% 时整图铺满屏幕不晃动；双指放大（最高 8 倍）后可拖出四周黑边，左上角 / 右上角轻松避开顶栏按钮进行框选与标注；修复了缩放与拖动时标注位移偏移的问题
• 马赛克升级为画笔涂抹打码（支持长按切换图标），框选、画笔（细/中/粗）、换行文字、撤销 / 重做一应俱全
• 修复：在「找不同」等示例应用里点「截图并标注」，现在截的是整个应用画面（之前只截了半屏面板里的那一块）
• 修复：在屏幕下半部点文字标注时，「完成」按钮被键盘挡住
• 修复：网页应用查询能力列表（getCapabilities）时现在包含蓝牙（之前蓝牙能用，但列表里没有）
• 修复：应用没打开期间收到的推送，打开后现在按各自的到达时间显示和排序（之前整批都显示成打开应用的那一刻，还排到了更新的消息上面）

• 已授权的网页应用可以截图反馈：点击页面上的按钮后弹出授权确认，截图进入标注界面，可双指放大、框选、打字、马赛克、撤销；可以直接发送，也可以标完再发
• 马赛克是真正的打码：拖选的区域会被像素化，原内容不可还原，适合遮住密钥、手机号等
• 图片在本机压缩为 WebP（默认无损），也可以选 JPEG 或 PNG；应用本身不上传任何内容，图片交回给网页由它自己发送
• 已授权的网页应用仍可从相册选图、拍照和选择视频（与 1.5.8 相同）：相册由系统选择器完成，拍照需要系统相机权限
• 「SDK 体验室」新增「截图标注」，可以在应用里直接试整条流程
• 「SDK 体验室」新增蓝牙卡片：点一下读取蓝牙状态并扫描附近的低功耗设备，按信号强度列出；只扫描，不连接、不配对，离开卡片即停止
• 首次使用蓝牙时系统会询问是否允许（用途：扫描附近的蓝牙低功耗设备）；拒绝后可在「设置 → 隐私与安全性 → 蓝牙」里重新允许
• 体验室的 23 个接口都补上「使用前须知」：黄色提示框写明每个接口的前置条件（需要真机、需要系统权限、需要点按页面、需要已注册的应用等）；应用详情页、体验页、文档和 Skill 页是同一份文案
• 体验室新增 7 个示例应用：触感节拍器、找不同、剪贴板中转、图片压缩对比、我在哪、音量条、沉浸阅读；在可拖动的面板里打开，上推可全屏，下滑可关闭
• 长按应用可选「从首页移除」：只对已加到首页的应用显示，需要确认；之后仍可从应用中心重新添加
• 修复：体验室里数字参数被当作文本发出、添加到主屏幕没有反应、全屏没有效果、定位与剪贴板卡片没有按钮、「版本与支持」停留在目录里的固定结论而没有反映宿主的实时回答；「打开应用」类卡片换一个应用后总是被拒（现在用所选应用自己声明的路由）
• 修复：体验室「截图标注」「选择图片」卡片的图片预览此前是一块空白灰框，现在能显示图片
• 修复：示例应用面板下滑即可关闭（之前下拉不关闭）；全屏时状态栏会一并收起；页面顶部不再被左上角的「显示标题栏」按钮压住
• 修复：「找不同」示例此前显示「宿主没有返回图片」，现在能显示截图
• 截图按屏幕原生像素返回：3 倍屏上此前是可视区 9 倍的像素（约 1900 万），现在不再多倍放大，图片小得多
• 修复：触感（haptic）与振动（vibrate）现在按页面传入的参数执行，之前每次都是中等力度和一次默认振动
• 修复：体验室偶尔停在「准备中…」需要重新进入的问题
```

## en-US

```text
Drel 1.5.9

• Redesigned screenshot annotation editor (numbered notes + glass dock): tap to place compact 24 pt colour-coded numbers (①–⑩, distinct colour per number) with an instant note field below the top bar; hold the number button and slide up to jump back to any placed number; the bottom glass dock folds or parks vertically on the left, with a solid green Done button on the right
• Structured notes and composed image output: web apps can receive the marked picture, the typed notes array, a Retina-scale single composed image with spaced colour-matched notes underneath, and the clean original
• Zoomed corner bands without mark drift: at 100% the screenshot fills the screen cleanly; zoomed in (up to 8x) black bands let top-left and top-right corners sit clear of the top bar for framing and marking, with marks staying glued to the picture across zoom and pan
• Brush mosaic redaction (with long-press glyph choices), freehand brush (3 widths), frames, multi-line text, and undo/redo
• Fixed: 截图并标注 in the 找不同 example now captures the whole app screen (it captured only the half-sheet panel's page)
• Fixed: tapping a text mark in the lower half of the screen hid 完成 under the keyboard
• Fixed: getCapabilities now lists Bluetooth (the feature worked, but the list did not show it)
• Fixed: pushes that arrive while the app is closed now show and sort by the time each one arrived; the whole batch used to take the moment the app was opened and sit above newer messages

• Authorized web apps can now capture a screenshot for feedback: tap a button in the page, confirm the permission, annotate (pinch to zoom, rectangles, mosaic, text, undo), and send with or without marking
• The mosaic is a real redaction: the dragged region is pixelated and the original content cannot be recovered, for keys, phone numbers and the like
• Images are compressed on device to WebP (lossless by default), or JPEG / PNG; Drel uploads nothing — the page gets the image and sends it through its own channel
• Authorized web apps can still pick photos from the library, take a photo with the camera and choose a video (as in 1.5.8): the library uses the system picker, the camera asks for the iOS camera permission
• The SDK Lab gains a 截图标注 entry so the whole flow can be tried in the app
• The SDK Lab gains a Bluetooth card: one tap reads the Bluetooth state and scans for nearby Bluetooth low-energy devices, listed by signal strength. It only scans — it never connects to or pairs with a device — and the scan stops when the card is left
• The first use of Bluetooth asks for the iOS Bluetooth permission (purpose: scan nearby Bluetooth low-energy devices); a denial can be changed in Settings → Privacy & Security → Bluetooth
• Every one of the SDK Lab's 23 interfaces states its preconditions in a yellow notice (a real device, an iOS permission, a tap in the page, a registered app, and so on); the app's detail page, the lab page, the docs and the skill page carry the same words
• Seven example apps join the SDK Lab: 触感节拍器, 找不同, 剪贴板中转, 图片压缩对比, 我在哪, 音量条 and 沉浸阅读. They open in a draggable panel that goes full screen when pushed up and closes when dragged down
• Long-press an app to remove it from the home grid (only for apps on the grid, with a confirmation); it can be added back from the app center
• Fixed: in the SDK Lab, numeric parameters were sent as text, add-to-home-screen did nothing, fullscreen had no visible effect, the location and clipboard cards had no button, and "version and support" kept the catalogue's verdict instead of the host's live answer. In the lab's open-an-app cards, opening after choosing another app was refused every time (the selected app's own declared route is used now)
• Fixed: the SDK Lab's 截图标注 and 选择图片 cards showed a blank grey box where the picture belongs; they show the picture now
• Fixed: an example app's panel can be dragged down to close (it stayed open before); the status bar goes away with the header in fullscreen; the top of the page is no longer covered by the「显示标题栏」button
• Fixed: the 找不同 example said "宿主没有返回图片" instead of showing the screenshot; it shows it now
• A screenshot comes back at the screen's native pixel size: on a 3× screen it used to carry nine times the pixels of the visible area (about 19 million); the picture is far smaller now
• Fixed: haptic and vibrate now run with the parameters the page asks for; every call used to be a medium impact and a single default pulse
• Fixed: the SDK Lab could stay on "准备中…" until it was reopened
```
