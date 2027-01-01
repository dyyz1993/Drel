import UIKit
import WebBridgeKit

/// Full-screen editor shown after a screenshot: the user numbers the spots
/// that need a word (①②③, each with a note typed beside the top bar), paints
/// mosaic, draws, frames or types on the picture, zooms with two fingers,
/// and sends the result or cancels. The image handed in is already
/// downsampled by the caller.
///
/// "Send" works with or without marks, so sending the untouched screenshot is
/// one tap. The picture is flattened once at its own pixel size and handed to
/// `onFinish` together with the typed notes and the untouched original;
/// nothing else is retained while the editor is open.
final class ScreenshotAnnotationViewController: UIViewController {
    typealias Tool = ScreenshotAnnotationCanvasView.Tool

    /// Called exactly once: the marked picture, its notes and the original
    /// on send, or nil on cancel.
    let onFinish: (WebCaptureAnnotation?) -> Void

    private let canvas: ScreenshotAnnotationCanvasView
    private let topBar = ScreenshotAnnotationTopBar()
    private let dock = ScreenshotAnnotationDock()
    private let noteField = ScreenshotAnnotationNoteField()
    /// One line of guidance above the dock ("点截图贴编号", "最多 10 个编号").
    private let toastGlass = ScreenshotAnnotationGlassView(cornerRadius: 999)
    private let toastLabel = UILabel()
    private var toastTimer: Timer?
    /// The zoom factor while the user pinches ("150%").
    private let zoomPill = UILabel()
    private var zoomTimer: Timer?
    /// In-place multi-line editor for the text tool: Enter inserts a line
    /// break, 完成 commits the whole text at the tapped spot.
    private var textEditorBox: UIView?
    private var textEditorView: UITextView?
    /// Lifts the text editor above the keyboard (FR-20261207-01): tapped in
    /// the lower half of the screen, the box and its 完成 button sat under
    /// the keyboard and the mark could not be committed. The same
    /// notification lifts the dock, so tools and send stay reachable while
    /// a note is being typed.
    private var keyboardObserver: NSObjectProtocol?
    private var hasLaidOutDock = false
    private var laidOutSize: CGSize = .zero
    private var laidOutLift: CGFloat?

    init(image: UIImage, onFinish: @escaping (WebCaptureAnnotation?) -> Void) {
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
        view.backgroundColor = UIColor.black
        view.addSubview(canvas)
        view.addSubview(topBar)
        view.addSubview(dock)
        configureToast()
        configureZoomPill()
        view.addSubview(noteField)

        canvas.frame = view.bounds
        canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        topBar.translatesAutoresizingMaskIntoConstraints = false
        noteField.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            noteField.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: ScreenshotAnnotationNoteField.topGap),
            noteField.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: ScreenshotAnnotationNoteField.sideInset),
            noteField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -ScreenshotAnnotationNoteField.sideInset),
            noteField.heightAnchor.constraint(equalToConstant: ScreenshotAnnotationNoteField.height)
        ])

        canvas.onDocumentChanged = { [weak self] in self?.refreshHistory() }
        canvas.onTextRequested = { [weak self] point in self?.showTextEditor(at: point) }
        canvas.onMarkerPlaced = { [weak self] index in self?.editNote(index) }
        canvas.onMarkerSelected = { [weak self] index in self?.editNote(index) }
        canvas.onMarkerDeselected = { [weak self] in self?.noteField.hide() }
        canvas.onInvalidTap = { [weak self] in self?.toast(L10n.tr("annotation.hint.blackBand")) }
        canvas.onMarkerLimitReached = { [weak self] in
            self?.toast(L10n.tr("annotation.hint.markerLimit", ScreenshotAnnotationDocument.maximumMarkers))
        }
        canvas.onToolChanged = { [weak self] tool in
            self?.dock.dismissMenus()
            self?.dock.select(tool: tool)
        }
        canvas.onZoomChanged = { [weak self] scale in self?.showZoom(scale) }
        canvas.onDragBegan = { [weak self] in
            self?.revealAfterKeyboard = nil
            self?.noteField.hide()
        }

        topBar.onCancel = { [weak self] in self?.finish(nil) }
        topBar.onUndo = { [weak self] in self?.canvas.undo() }
        topBar.onRedo = { [weak self] in self?.canvas.redo() }
        dock.onToolChange = { [weak self] tool in
            self?.canvas.tool = tool
            if tool != .marker { self?.noteField.hide() }
        }
        dock.onBrushWidthChange = { [weak self] width in self?.canvas.brushWidth = width }
        dock.onSend = { [weak self] in self?.send() }
        dock.onHint = { [weak self] text in self?.toast(text) }
        dock.onMarkerPick = { [weak self] index in self?.jump(toMarker: index) }
        noteField.onTextChange = { [weak self] index, text in self?.canvas.setNote(text, for: index) }
        noteField.onDone = { [weak self] in
            self?.noteField.hide()
            self?.canvas.deselectMarker()
        }

        canvas.tool = .marker
        dock.select(tool: .marker)
        canvas.brushWidth = dock.brushWidth
        refreshHistory()
        keyboardObserver = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main
        ) { [weak self] note in self?.keyboardWillChange(note) }
    }

    deinit {
        if let keyboardObserver { NotificationCenter.default.removeObserver(keyboardObserver) }
    }

    /// The dock rides above the keyboard and comes back down with it; the
    /// picture's margins follow so a corner can still be dragged clear.
    private func keyboardWillChange(_ note: Notification) {
        let endFrame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? .zero
        let keyboardTop = view.convert(endFrame, from: nil).minY
        let duration = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.25
        let lift: CGFloat? = (keyboardTop > 0 && keyboardTop < view.bounds.height) ? view.bounds.height - keyboardTop : nil
        if lift != dock.bottomLift {
            dock.bottomLift = lift
            UIView.animate(withDuration: duration) {
                self.layoutChrome()
                // The dock rose and the clear part of the canvas shrank: a
                // number just picked is scrolled back into it.
                self.canvas.revealMarker(self.revealAfterKeyboard, animated: false)
            }
        }
        liftTextEditorAboveKeyboard(note)
        if revealAfterKeyboard != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.1) { [weak self] in self?.revealAfterKeyboard = nil }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutChrome()
    }

    /// The dock goes where its state says, the first time without animation
    /// and after every bounds change; the canvas gets room to drag any corner
    /// clear of the chrome and a black band to park it beside.
    private func layoutChrome() {
        if !hasLaidOutDock || laidOutSize != view.bounds.size || laidOutLift != dock.bottomLift {
            hasLaidOutDock = true
            laidOutSize = view.bounds.size
            laidOutLift = dock.bottomLift
            dock.layoutInContainer(animated: false)
        }
        // Clear of the top pills (not the hidden note field, which hides as
        // soon as the picture is dragged) and clear of the dock below.
        canvas.drawingMargins = UIEdgeInsets(
            top: topBar.frame.maxY + 10,
            left: 28,
            bottom: view.bounds.height - dockBottomLine() + 28,
            right: 28
        )
        let line = dockBottomLine() - 12
        toastGlass.frame.origin.y = line - toastGlass.frame.height
        zoomPill.frame.origin.y = line - zoomPill.frame.height
    }

    /// Where the dock's top edge sits when it is parked at the bottom.
    private func dockBottomLine() -> CGFloat {
        view.bounds.height - (dock.bottomLift.map { $0 + 8 } ?? max(22, view.safeAreaInsets.bottom + 8)) - 66
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIAccessibility.post(notification: .screenChanged, argument: canvas)
    }

    private func refreshHistory() {
        topBar.update(canUndo: canvas.canUndo, canRedo: canvas.canRedo)
        dock.setNextMarkerIndex(canvas.document.nextMarkerIndex)
        dock.placedMarkers = canvas.document.markers.compactMap(\.markerIndex).sorted()
    }

    // MARK: - Notes

    /// A number picked from the dock's column: as if it had been tapped on
    /// the picture, and the picture scrolls so the number can be seen.
    private func jump(toMarker index: Int) {
        canvas.selectMarker(index)
        revealAfterKeyboard = index
        canvas.revealMarker(index)
    }

    /// The number to keep in view while the keyboard rises: picking a number
    /// opens its note, and the dock rides up with the keyboard.
    private var revealAfterKeyboard: Int?

    /// Opens the note field on a marker with whatever was typed before; the
    /// field takes the keyboard at once.
    private func editNote(_ index: Int) {
        cancelTextEditor()
        noteField.show(index: index, text: canvas.document.note(for: index))
    }

    // MARK: - Toast and zoom pill

    private func configureToast() {
        toastLabel.font = ScreenshotAnnotationChromeFont.toast
        toastLabel.textColor = ThemeTokens.Color.textOnColor
        toastLabel.textAlignment = .center
        toastLabel.numberOfLines = 1
        toastLabel.lineBreakMode = .byTruncatingTail
        toastGlass.addSubview(toastLabel)
        toastGlass.isHidden = true
        toastGlass.accessibilityIdentifier = "annotation.toast"
        toastGlass.isAccessibilityElement = true
        toastGlass.accessibilityLabel = ""
        view.addSubview(toastGlass)
    }

    private func toast(_ text: String) {
        toastLabel.text = text
        toastGlass.accessibilityLabel = text
        let maxWidth = view.bounds.width - 28
        let textWidth = min((text as NSString).size(withAttributes: [.font: toastLabel.font ?? ScreenshotAnnotationChromeFont.toast]).width,
                            maxWidth - 30)
        let size = CGSize(width: textWidth + 30, height: 33)
        toastGlass.frame = CGRect(x: (view.bounds.width - size.width) / 2,
                                  y: dockBottomLine() - 12 - size.height, width: size.width, height: size.height)
        toastLabel.frame = CGRect(x: 15, y: 0, width: size.width - 30, height: size.height)
        toastGlass.isHidden = false
        toastTimer?.invalidate()
        #if DEBUG && !DREL_CONTAINER_ONLY
        // A slow accessibility snapshot can arrive after this transient view is hidden.
        // Only the two UI tests checking hint content opt in. Timed dismissal is tested separately.
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains(ScreenshotAnnotationDebugLaunch.argument),
           arguments.contains("--ui-testing"), arguments.contains("--annotation-test-keep-toast") {
            return
        }
        #endif
        toastTimer = Timer.scheduledTimer(withTimeInterval: 1.7, repeats: false) { [weak self] _ in
            self?.toastGlass.isHidden = true
        }
    }

    private func configureZoomPill() {
        zoomPill.font = ScreenshotAnnotationChromeFont.zoomPill
        zoomPill.textColor = ThemeTokens.Color.textOnColor
        zoomPill.textAlignment = .center
        zoomPill.backgroundColor = ThemeTokens.Color.annotationGlass
        zoomPill.layer.cornerRadius = 14
        zoomPill.layer.masksToBounds = true
        zoomPill.frame = CGRect(x: 0, y: 0, width: 64, height: 28)
        zoomPill.isHidden = true
        zoomPill.accessibilityIdentifier = "annotation.zoomPill"
        view.addSubview(zoomPill)
    }

    /// The zoom factor while pinching; gone shortly after the fingers lift.
    private func showZoom(_ scale: CGFloat) {
        guard scale > 1.001 else {
            zoomPill.isHidden = true
            return
        }
        zoomPill.text = "\(Int((scale * 100).rounded()))%"
        zoomPill.frame.origin.x = (view.bounds.width - zoomPill.frame.width) / 2
        zoomPill.frame.origin.y = dockBottomLine() - 12 - zoomPill.frame.height
        zoomPill.isHidden = false
        zoomTimer?.invalidate()
        zoomTimer = Timer.scheduledTimer(withTimeInterval: 0.9, repeats: false) { [weak self] _ in
            self?.zoomPill.isHidden = true
        }
    }

    // MARK: - Text tool editor

    /// A small editor pinned where the user tapped: Enter inserts a line
    /// break, 完成 hands the whole multi-line text back to the canvas.
    private func showTextEditor(at screenPoint: CGPoint) {
        removeTextEditor()
        noteField.hide()
        let box = UIView()
        box.backgroundColor = ThemeTokens.Color.cardBackground
        box.layer.cornerRadius = 10
        box.layer.shadowColor = UIColor.black.cgColor
        box.layer.shadowOpacity = 0.25
        box.layer.shadowRadius = 6
        box.accessibilityIdentifier = "annotation.textEditor"

        let textView = UITextView()
        textView.font = ThemeTokens.Typography.body
        textView.textColor = ThemeTokens.Color.annotationMark
        textView.backgroundColor = .clear
        textView.textContainerInset = UIEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        textView.autocorrectionType = .no
        textView.accessibilityIdentifier = "annotation.textField"

        let commit = UIButton(type: .system)
        commit.setTitle(L10n.tr("annotation.text.commit"), for: .normal)
        commit.titleLabel?.font = ThemeTokens.Typography.rowTitle
        commit.accessibilityIdentifier = "annotation.textCommit"
        let cancel = UIButton(type: .system)
        cancel.setTitle(L10n.tr("annotation.text.cancel"), for: .normal)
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
        textEditorView?.resignFirstResponder()
        textEditorBox?.removeFromSuperview()
        textEditorBox = nil
        textEditorView = nil
    }

    // MARK: - Send

    private func send() {
        noteField.hide()
        removeTextEditor()
        canvas.cancelText()
        guard let image = canvas.image else { return finish(nil) }
        let document = canvas.document
        let flattened = ScreenshotAnnotationRenderer.render(image: image, document: document)
        let notes = document.captureNotes(imageSize: image.size)
        finish(WebCaptureAnnotation(image: flattened, notes: notes, original: image))
    }

    private func finish(_ result: WebCaptureAnnotation?) {
        toastTimer?.invalidate()
        zoomTimer?.invalidate()
        // Dismiss first so the caller sees the editor gone when it runs.
        dismiss(animated: true) { [onFinish] in onFinish(result) }
    }
}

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
        // A card with a name, a few rows and a button: a frame, a stroke and
        // the mosaic each need something real to cross or cover, which a
        // plain page with a title could not show.
        let sample = UIGraphicsImageRenderer(size: size, format: format).image { context in
            ThemeTokens.Color.backgroundSecondary.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let text = ThemeTokens.Color.text
            let secondary = ThemeTokens.Color.textSecondary
            ("截图示例" as NSString).draw(at: CGPoint(x: 40, y: 80), withAttributes: [
                .font: ThemeTokens.Typography.display, .foregroundColor: text
            ])
            let card = CGRect(x: 32, y: 190, width: size.width - 64, height: 300)
            ThemeTokens.Color.cardBackground.setFill()
            UIBezierPath(roundedRect: card, cornerRadius: 18).fill()
            ThemeTokens.Color.primary.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: card.minX + 20, y: card.minY + 24, width: 56, height: 56))
            ("王小明" as NSString).draw(at: CGPoint(x: card.minX + 92, y: card.minY + 26), withAttributes: [
                .font: ThemeTokens.Typography.sectionTitle, .foregroundColor: text
            ])
            ("example@drel.app" as NSString).draw(at: CGPoint(x: card.minX + 92, y: card.minY + 58), withAttributes: [
                .font: ThemeTokens.Typography.metadata, .foregroundColor: secondary
            ])
            for (offset, row) in ["手机  138 0000 0000", "地址  杭州市西湖区某某路 1 号", "备注  周五前回复"].enumerated() {
                (row as NSString).draw(at: CGPoint(x: card.minX + 20, y: card.minY + 110 + CGFloat(offset) * 40), withAttributes: [
                    .font: ThemeTokens.Typography.body, .foregroundColor: text
                ])
            }
            let button = CGRect(x: card.minX + 20, y: card.maxY - 64, width: 140, height: 44)
            ThemeTokens.Color.primary.setFill()
            UIBezierPath(roundedRect: button, cornerRadius: 12).fill()
            ("发送" as NSString).draw(at: CGPoint(x: button.minX + 48, y: button.minY + 11), withAttributes: [
                .font: ThemeTokens.Typography.button, .foregroundColor: ThemeTokens.Color.textOnColor
            ])
        }
        let editor = ScreenshotAnnotationViewController(image: sample) { result in
            let name: String
            if let result {
                let marks = result.notes.count
                name = "sent \(Int(result.image.size.width))x\(Int(result.image.size.height)) · notes \(marks)"
            } else {
                name = "cancelled"
            }
            Task { @MainActor in showResult(name) }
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
        label.frame = CGRect(x: 40, y: 120, width: 300, height: 44)
        label.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin]
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.keyWindow?.addSubview(label)
    }
}
