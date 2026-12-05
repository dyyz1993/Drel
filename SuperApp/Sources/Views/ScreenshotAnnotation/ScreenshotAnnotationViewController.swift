import UIKit
import WebBridgeKit

/// Full-screen editor shown after a screenshot: the user can mark the image
/// (frames, notes), zoom with two fingers, and either send the result or
/// cancel. The image handed in is already downsampled by the caller.
///
/// "Send" works with or without marks, so sending the untouched screenshot is
/// one tap. The result is flattened once at the image's own pixel size and
/// handed to `onFinish`; nothing but the input image is retained while the
/// editor is open.
final class ScreenshotAnnotationViewController: UIViewController {
    typealias Tool = ScreenshotAnnotationCanvasView.Tool

    /// Called exactly once, with the flattened image on send or nil on cancel.
    let onFinish: (UIImage?) -> Void

    private let canvas: ScreenshotAnnotationCanvasView
    private let toolbar = ScreenshotAnnotationToolbar()

    init(image: UIImage, onFinish: @escaping (UIImage?) -> Void) {
        canvas = ScreenshotAnnotationCanvasView(image: image)
        self.onFinish = onFinish
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ThemeTokens.Color.background
        canvas.translatesAutoresizingMaskIntoConstraints = false
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(canvas)
        view.addSubview(toolbar)
        // The scroll view owns its own content inset; the only extra inset
        // here is the toolbar's height, so the safe area is applied once.
        NSLayoutConstraint.activate([
            canvas.topAnchor.constraint(equalTo: view.topAnchor),
            canvas.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: toolbar.topAnchor),
            toolbar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            toolbar.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        // The bar keeps its own height; the canvas takes everything above it.
        toolbar.setContentHuggingPriority(.required, for: .vertical)
        toolbar.setContentCompressionResistancePriority(.required, for: .vertical)
        canvas.onDocumentChanged = { [weak self] in self?.refreshToolbar() }
        canvas.onTextRequested = { [weak self] _ in self?.askForText() }
        toolbar.onCancel = { [weak self] in self?.finish(nil) }
        toolbar.onUndo = { [weak self] in self?.canvas.undo() }
        toolbar.onClear = { [weak self] in self?.confirmClear() }
        toolbar.onSend = { [weak self] in self?.send() }
        toolbar.onToolChange = { [weak self] tool in self?.canvas.tool = tool }
        canvas.tool = .rect
        toolbar.select(tool: .rect)
        refreshToolbar()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIAccessibility.post(notification: .screenChanged, argument: canvas)
    }

    private func refreshToolbar() {
        toolbar.update(canUndo: canvas.canUndo, canClear: canvas.canUndo)
    }

    private func askForText() {
        let alert = UIAlertController(title: "添加文字", message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "输入标注内容"
            field.autocorrectionType = .no
            field.accessibilityIdentifier = "annotation.textField"
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { [weak self] _ in self?.canvas.cancelText() })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { [weak self] _ in
            self?.canvas.commitText(alert.textFields?.first?.text ?? "")
        })
        present(alert, animated: true)
    }

    private func confirmClear() {
        let alert = UIAlertController(title: "清空所有标注？", message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: "清空", style: .destructive) { [weak self] _ in self?.canvas.removeAll() })
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.popoverPresentationController?.sourceView = toolbar
        present(alert, animated: true)
    }

    private func send() {
        guard let image = canvas.image else { return finish(nil) }
        let flattened = ScreenshotAnnotationRenderer.render(image: image, document: canvas.document)
        finish(flattened)
    }

    private func finish(_ image: UIImage?) {
        // Dismiss first so the caller sees the editor gone when it runs.
        dismiss(animated: true) { [onFinish] in onFinish(image) }
    }
}

#if !DREL_CONTAINER_ONLY
/// Development-only entry so the editor can be exercised and UI-tested
/// before the capture action is wired up. Store builds define
/// DREL_CONTAINER_ONLY, so this never reaches them; the release gate also
/// greps for the launch argument and the type name.
enum ScreenshotAnnotationDebugLaunch {
    static let argument = "--show-annotation-editor"

    static func presentIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains(argument) else { return }
        // The scene's window is not attached yet during didFinishLaunching;
        // present once the app is active, like the other UI-test entry points.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { present() }
    }

    private static func present() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let root = (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.keyWindow?.rootViewController else { return }
        let size = UIScreen.main.bounds.size
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let sample = UIGraphicsImageRenderer(size: size, format: format).image { context in
            ThemeTokens.Color.backgroundSecondary.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            ("截图示例" as NSString).draw(at: CGPoint(x: 40, y: 80), withAttributes: [
                .font: ThemeTokens.Typography.display, .foregroundColor: ThemeTokens.Color.text
            ])
        }
        let editor = ScreenshotAnnotationViewController(image: sample) { image in
            let name = image == nil ? "cancelled" : "sent \(Int(image!.size.width))x\(Int(image!.size.height))"
            showResult(name)
        }
        // Only an identifier: making the container itself an accessibility
        // element would hide every button inside it from UI automation.
        editor.view.accessibilityIdentifier = "annotation.editor"
        root.present(editor, animated: false)
    }

    /// The result cannot be read across processes from a notification, so it
    /// is shown on screen where UI automation can read it back.
    @MainActor
    private static func showResult(_ result: String) {
        let label = UILabel()
        label.text = result
        label.accessibilityIdentifier = "annotation.debugResult"
        label.accessibilityLabel = result
        label.font = ThemeTokens.Typography.rowTitle
        label.textColor = ThemeTokens.Color.text
        label.backgroundColor = ThemeTokens.Color.cardBackground
        label.textAlignment = .center
        label.frame = CGRect(x: 40, y: 120, width: 260, height: 44)
        label.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin]
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.keyWindow?.addSubview(label)
    }
}
#endif
