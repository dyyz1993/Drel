import Foundation

/// Native media picking entries (`pickImage`, `pickVideo`), spliced into the
/// catalogue between `addToHomeScreen` and the web preview. They live in
/// their own file so `SDKLabCatalog.swift` stays within its
/// architecture-lint line baseline.
extension SDKLabCatalog {
    /// Native media picking reaches its handler only in builds that opt in
    /// with `DREL_158_MEDIA_PICK` (1.5.8 and later); other builds answer first.
    private static let mediaPickSupport: SDKLabSupport = {
        #if DREL_158_MEDIA_PICK
        return .available
        #else
        return .unavailable(reason: "构建未开放")
        #endif
    }()

    /// `captureScreenshot` ships in builds that opt in with
    /// `DREL_159_SCREEN_CAPTURE` (1.5.9 and later).
    private static let captureSupport: SDKLabSupport = {
        #if DREL_159_SCREEN_CAPTURE
        return .available
        #else
        return .unavailable(reason: "构建未开放")
        #endif
    }()

    static let mediaInterfaces: [SDKLabInterface] = [
        interface(.init(id: "captureScreenshot", kind: .javascript, category: .media, name: "截图标注", symbol: "captureScreenshot",
                        summary: "截取当前手机屏幕，标注后交回页面；默认 WebP 无损；编号旁写的说明随图一起交回。",
                        version: "Capture v1", hostSupport: "Drel 1.5.9 起",
                        support: captureSupport, parameters: [
                            parameter("scope", .enumeration(["screen", "page"]), default: "screen", description: "screen = 整个手机屏幕（默认）；page = 仅当前网页"),
                            parameter("edit", .boolean, default: "true", description: "截图后进入标注界面"),
                            parameter("format", .enumeration(["webp", "jpeg", "png"]), default: "webp", description: "输出格式"),
                            parameter("quality", .number, default: "1", description: "0–1；webp/png 为 1 时无损"),
                            parameter("maxDimension", .integerEnumeration([0, 1280, 1920, 2560]), default: "0", description: "最长边像素，0 = 原始尺寸"),
                            parameter("notes", .enumeration(["both", "image", "separate", "none"]), default: "both", description: "编号说明怎么交回：both = 合成图 + 文本；image = 只要合成图；separate = 只要文本；none = 都不要（1.5.9 build 186 起，更早的版本忽略）")
                        ], returns: "字段在顶层（没有 success / data 包裹）：临时 URL（wbk-blob://）、尺寸、大小、格式与是否无损；notes = 写了字的编号说明，merged = 说明排在图下的合成图，original = 无标注原图（后三者 1.5.9 build 186 起）；取消时 status: cancelled",
                        usage: call("captureScreenshot", "{ scope: 'screen', edit: true, format: 'webp', quality: 1, notes: 'both' }"),
                        demo: "capture",
                        outputParameters: [
                            .init(name: "url", type: "string", required: true, defaultValue: nil, description: "图片的临时 URL", options: nil),
                            .init(name: "mime", type: "string", required: true, defaultValue: nil, description: "MIME 类型", options: nil),
                            .init(name: "size", type: "integer", required: true, defaultValue: nil, description: "字节数", options: nil),
                            .init(name: "width", type: "integer", required: true, defaultValue: nil, description: "像素宽", options: nil),
                            .init(name: "height", type: "integer", required: true, defaultValue: nil, description: "像素高", options: nil),
                            .init(name: "lossless", type: "boolean", required: true, defaultValue: nil, description: "是否无损", options: nil),
                            .init(name: "notes", type: "array", required: false, defaultValue: nil, description: "[{index, text, x, y}]：写了字的编号说明，x/y 是圆心相对位置 0–1；没写的不在里面", options: nil),
                            .init(name: "merged", type: "object", required: false, defaultValue: nil, description: "说明排在截图下方的合成图（同 url 的字段）；没有说明或 notes 不是 both/image 时为 null", options: nil),
                            .init(name: "original", type: "object", required: false, defaultValue: nil, description: "无标注的原图（同 url 的字段）；edit 为 false 或 notes 为 none 时为 null", options: nil)
                        ])),
        interface(.init(id: "pickImage", kind: .javascript, category: .media, name: "选择图片 / 拍照", symbol: "pickImage",
                        summary: "从相册选图或拍照，在本机压缩。",
                        version: "Media Pick v1", hostSupport: "Drel 1.5.8 起",
                        support: mediaPickSupport, parameters: [
                            parameter("source", .enumeration(["library", "camera"]), default: "library", description: "来源"),
                            parameter("maxCount", .integer, default: "1", description: "相册 1–9"),
                            parameter("maxDimension", .integerEnumeration([0, 1280, 1920, 2560]), default: "1920", description: "最长边像素"),
                            parameter("format", .enumeration(["jpeg", "png", "heic", "webp"]), default: "jpeg", description: "输出格式")
                        ], returns: "data.files[]：临时 URL、尺寸、大小和过期时间",
                        usage: call("pickImage", "{ source: 'library', maxCount: 1, maxDimension: 1920, format: 'jpeg' }"),
        demo: "pickImage",
                        outputParameters: [
                            .init(name: "files", type: "array", required: true, defaultValue: nil, description: "图片文件列表", options: nil),
                            .init(name: "taskId", type: "string", required: true, defaultValue: nil, description: "本次任务标识", options: nil)
                        ])),
        interface(.init(id: "pickVideo", kind: .javascript, category: .media, name: "选择视频", symbol: "pickVideo",
                        summary: "从相册选 1 条视频，在本机导出压缩为 MP4。",
                        version: "Media Pick v1", hostSupport: "Drel 1.5.8 起",
                        support: mediaPickSupport, parameters: [
                            parameter("preset", .enumeration(["highest", "p1080", "p720"]), default: "p1080", description: "导出预设"),
                            parameter("maxFPS", .integer, description: "帧率上限"),
                            parameter("trimDuration", .integer, description: "保留时长（秒）"),
                            parameter("format", .enumeration(["mp4"]), default: "mp4", description: "输出格式")
                        ], returns: "data.files[]：临时 URL、时长、宽高、帧率和过期时间",
                        usage: call("pickVideo", "{ preset: 'p1080', maxFPS: 30 }"),
        demo: "pickVideo",
                        outputParameters: [
                            .init(name: "files", type: "array", required: true, defaultValue: nil, description: "视频文件列表", options: nil),
                            .init(name: "taskId", type: "string", required: true, defaultValue: nil, description: "本次任务标识", options: nil)
                        ]))
    ]
}
