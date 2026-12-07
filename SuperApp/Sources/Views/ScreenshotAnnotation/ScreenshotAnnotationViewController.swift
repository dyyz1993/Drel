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
    private let topBar = ScreenshotAnnotationTopBar()
    private let toolbar = ScreenshotAnnotationToolbar()
    private let backdropGradient = CAGradientLayer()
    /// In-place multi-line editor for the text tool: Enter inserts a line
    /// break, 完成 commits the whole text at the tapped spot.
    private var textEditorBox: UIView?
    private var textEditorView: UITextView?
    /// Lifts the text editor above the keyboard (FR-20261207-01): tapped in
    /// the lower half of the screen, the box and its 完成 button sat under
    /// the keyboard and the mark could not be committed.
    private var keyboardObserver: NSObjectProtocol?
    private var hasPlacedToolbar = false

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
        // A brand-tinted backdrop: the screenshot is shown at the screen's
        // own aspect, so the backdrop shows only while zoomed out — and a
        // near-black one read as "nothing there".
        backdropGradient.colors = [ThemeTokens.Color.gradientStart.withAlphaComponent(0.45).cgColor,
                                    UIColor.black.cgColor]
        backdropGradient.locations = [0, 1]
        view.layer.insertSublayer(backdropGradient, at: 0)
        view.addSubview(canvas)
        view.addSubview(topBar)
        view.addSubview(toolbar)
        canvas.frame = view.bounds
        canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        topBar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        // The floating tool unit starts centered above the home indicator;
        // the user drags it anywhere from there.
        canvas.onDocumentChanged = { [weak self] in self?.refreshToolbar() }
        canvas.onTextRequested = { [weak self] screenPoint in self?.showTextEditor(at: screenPoint) }
        topBar.onCancel = { [weak self] in self?.finish(nil) }
        topBar.onUndo = { [weak self] in self?.canvas.undo() }
        topBar.onRedo = { [weak self] in self?.canvas.redo() }
        topBar.onClear = { [weak self] in self?.confirmClear() }
        topBar.onSend = { [weak self] in self?.send() }
        toolbar.onToolChange = { [weak self] tool in self?.canvas.tool = tool }
        toolbar.onBrushWidthChange = { [weak self] width in self?.canvas.brushWidth = width }
        canvas.tool = .rect
        toolbar.select(tool: .rect)
        refreshToolbar()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        backdropGradient.frame = view.bounds
        // Room to drag any corner clear of the top bar and of the floating
        // unit (parked above the home indicator), plus a finger's width.
        canvas.drawingMargins = UIEdgeInsets(
            top: topBar.frame.maxY + 20,
            left: 32,
            bottom: view.safeAreaInsets.bottom + 12 + ScreenshotAnnotationToolbar.ballSide + 12 + 20,
            right: 32
        )
        guard textEditorBox == nil else { return }
        layoutFloatingToolbar()
    }

    /// Parks the floating unit centered near the bottom edge on first show;
    /// afterwards the user's own drags place it (the toolbar clamps itself).
    private func layoutFloatingToolbar() {
        let size = toolbar.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        guard !hasPlacedToolbar else { return }
        hasPlacedToolbar = true
        toolbar.frame.size = size
        toolbar.center = CGPoint(x: view.bounds.midX,
                                 y: view.bounds.maxY - size.height / 2 - view.safeAreaInsets.bottom - 12)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIAccessibility.post(notification: .screenChanged, argument: canvas)
    }

    private func refreshToolbar() {
        topBar.update(canUndo: canvas.canUndo, canRedo: canvas.canRedo, canClear: canvas.canUndo)
    }

    /// A small editor pinned where the user tapped: Enter inserts a line
    /// break, 完成 hands the whole multi-line text back to the canvas.
    private func showTextEditor(at screenPoint: CGPoint) {
        removeTextEditor()
        let box = UIView()
        box.backgroundColor = ThemeTokens.Color.cardBackground
        box.layer.cornerRadius = 10
        box.layer.shadowColor = UIColor.black.cgColor
        box.layer.shadowOpacity = 0.25
        box.layer.shadowRadius = 6
        box.accessibilityIdentifier = "annotation.textEditor"

        let textView = UITextView()
        textView.font = ThemeTokens.Typography.body
        textView.textColor = ThemeTokens.Color.error
        textView.backgroundColor = .clear
        textView.textContainerInset = UIEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        textView.autocorrectionType = .no
        textView.accessibilityIdentifier = "annotation.textField"

        let commit = UIButton(type: .system)
        commit.setTitle("完成", for: .normal)
        commit.titleLabel?.font = ThemeTokens.Typography.rowTitle
        commit.accessibilityIdentifier = "annotation.textCommit"
        let cancel = UIButton(type: .system)
        cancel.setTitle("取消", for: .normal)
        cancel.titleLabel?.font = ThemeTokens.Typography.metadata
        cancel.accessibilityIdentifier = "annotation.textCancel"

        let buttons = UIStackView(arrangedSubviews: [cancel, commit])
        buttons.axis = .horizontal
        buttons.spacing = 16
        buttons.translatesAutoresizingMaskIntoConstraints = false
        textView.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(textView)
        box.addSubview(buttons)
        NSLayoutConstraint.activate([
            box.widthAnchor.constraint(equalToConstant: 220),
            textView.heightAnchor.constraint(equalToConstant: 66),
            textView.topAnchor.constraint(equalTo: box.topAnchor, constant: 4),
            textView.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 4),
            textView.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -4),
            buttons.topAnchor.constraint(equalTo: textView.bottomAnchor, constant: 2),
            buttons.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -6),
            buttons.centerXAnchor.constraint(equalTo: box.centerXAnchor)
        ])
        commit.addTarget(self, action: #selector(commitTextEditor), for: .touchUpInside)
        cancel.addTarget(self, action: #selector(cancelTextEditor), for: .touchUpInside)

        let size = CGSize(width: 220, height: 120)
        // Keep the editor clear of the top bar, which is fixed.
        let lowestTop = topBar.frame.maxY + 8
        let origin = CGPoint(x: min(max(screenPoint.x - size.width / 2, 8), view.bounds.width - size.width - 8),
                             y: min(max(screenPoint.y - 24, lowestTop), view.bounds.height - size.height - 8))
        box.frame = CGRect(origin: origin, size: size)
        view.addSubview(box)
        textEditorBox = box
        textEditorView = textView
        keyboardObserver = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main
        ) { [weak self] note in self?.liftTextEditorAboveKeyboard(note) }
        textView.becomeFirstResponder()
    }

    /// Moves the open text editor up so its bottom stays 8 pt above the
    /// keyboard, never higher than the top bar.
    private func liftTextEditorAboveKeyboard(_ note: Notification) {
        guard let box = textEditorBox else { return }
        let endFrame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? .zero
        let keyboardTop = view.convert(endFrame, from: nil).minY
        guard keyboardTop > 0, keyboardTop < view.bounds.height else { return }
        let limit = keyboardTop - 8
        guard box.frame.maxY > limit else { return }
        let y = max(limit - box.frame.height, topBar.frame.maxY + 8)
        let duration = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.25
        UIView.animate(withDuration: duration) { box.frame.origin.y = y }
    }

    @objc private func commitTextEditor() {
        let text = textEditorView?.text ?? ""
        removeTextEditor()
        canvas.commitText(text)
    }

    @objc private func cancelTextEditor() {
        removeTextEditor()
        canvas.cancelText()
    }

    private func removeTextEditor() {
        if let keyboardObserver { NotificationCenter.default.removeObserver(keyboardObserver) }
        keyboardObserver = nil
        textEditorView?.resignFirstResponder()
        textEditorBox?.removeFromSuperview()
        textEditorBox = nil
        textEditorView = nil
    }

    private func confirmClear() {
        let alert = UIAlertController(title: "清空所有标注？", message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: "清空", style: .destructive) { [weak self] _ in self?.canvas.removeAll() })
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.popoverPresentationController?.sourceView = topBar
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
