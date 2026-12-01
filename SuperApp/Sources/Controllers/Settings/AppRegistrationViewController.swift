import AVFoundation
import RxSwift
import UIKit
import WebBridgeKit

final class AppRegistrationViewController: UIViewController {
    private let onAppActivated: (String) -> Void

    /// Multi-line on purpose: pasted links and QR payloads can be long, and a
    /// single-line field hides the tail of the address the user is about to open.
    private lazy var addressField: UITextView = {
        let view = UITextView()
        view.font = .preferredFont(forTextStyle: .body)
        view.backgroundColor = ThemeTokens.Color.cardBackground
        view.layer.cornerRadius = ThemeTokens.CornerRadius.md
        view.layer.borderWidth = 1
        view.layer.borderColor = ThemeTokens.Color.separator.cgColor
        view.textContainerInset = UIEdgeInsets(top: 12, left: 10, bottom: 12, right: 10)
        view.autocapitalizationType = .none
        view.autocorrectionType = .no
        view.spellCheckingType = .no
        view.keyboardType = .URL
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.isScrollEnabled = true
        view.delegate = self
        view.accessibilityIdentifier = "appRegistration.addressField"
        view.accessibilityLabel = L10n.tr("app.registration.placeholder")
        return view
    }()

    /// Hint shown inside the empty text view (UITextView has no placeholder).
    private lazy var placeholderLabel: UILabel = {
        let label = UILabel()
        label.text = L10n.tr("app.registration.placeholder")
        label.font = .preferredFont(forTextStyle: .body)
        label.textColor = ThemeTokens.Color.textTertiary
        label.adjustsFontForContentSizeCategory = true
        return label
    }()

    private let disposeBag = DisposeBag()

    private lazy var scanButton: UIButton = {
        var configuration = UIButton.Configuration.tinted()
        configuration.title = L10n.tr("app.registration.scan")
        configuration.image = LucideIcon.scan.templateImage(pointSize: ThemeTokens.Icons.Sizes.md, weight: .semibold)
        configuration.imagePadding = ThemeTokens.Spacing.sm
        configuration.cornerStyle = .medium
        configuration.baseForegroundColor = ThemeTokens.Color.primary
        let button = UIButton(configuration: configuration)
        button.addTarget(self, action: #selector(scanTapped), for: .touchUpInside)
        button.accessibilityIdentifier = "appRegistration.scan"
        return button
    }()

    private lazy var addButton: UIButton = {
        var configuration = UIButton.Configuration.filled()
        configuration.title = L10n.tr("app.registration.add")
        configuration.cornerStyle = .medium
        configuration.baseBackgroundColor = ThemeTokens.Color.primary
        configuration.baseForegroundColor = ThemeTokens.Color.onPrimary
        let button = UIButton(configuration: configuration)
        button.addTarget(self, action: #selector(addTapped), for: .touchUpInside)
        button.accessibilityIdentifier = "appRegistration.add"
        return button
    }()

    init(onAppActivated: @escaping (String) -> Void) {
        self.onAppActivated = onAppActivated
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("AppRegistrationViewController is created programmatically")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.tr("app.registration.title")
        view.backgroundColor = ThemeTokens.Color.background
        installForm()
    }

    private func installForm() {
        addressField.addSubview(placeholderLabel)
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            placeholderLabel.topAnchor.constraint(equalTo: addressField.topAnchor, constant: 12),
            placeholderLabel.leadingAnchor.constraint(equalTo: addressField.leadingAnchor, constant: 15),
            placeholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: addressField.trailingAnchor, constant: -15)
        ])

        let actionRow = UIStackView(arrangedSubviews: [scanButton, addButton])
        actionRow.axis = .horizontal
        actionRow.spacing = ThemeTokens.Spacing.md
        actionRow.distribution = .fillEqually

        let stack = UIStackView(arrangedSubviews: [addressField, actionRow])
        stack.axis = .vertical
        stack.spacing = ThemeTokens.Spacing.lg
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: ThemeTokens.Spacing.xl),
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            addressField.heightAnchor.constraint(greaterThanOrEqualToConstant: 96),
            addButton.heightAnchor.constraint(equalToConstant: ThemeTokens.ComponentContract.Button.height),
            scanButton.heightAnchor.constraint(equalToConstant: ThemeTokens.ComponentContract.Button.height)
        ])
    }

    private var currentInput: String {
        addressField.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @objc private func addTapped() {
        let input = currentInput
        if let url = validatedURL(from: input) {
            DrelAppOpenFallback.presentBrowserFallback(
                .openInBrowser(url, appName: url.host ?? url.absoluteString),
                from: self
            )
            return
        }

        guard let appID = validatedAppID(from: input) else {
            showInvalidInput()
            return
        }

        DrelPushAppCatalogCoordinator.shared.activateIfTrusted(appID: appID, route: "/") { [weak self] accepted in
            guard let self else { return }
            if accepted {
                self.onAppActivated(appID)
                return
            }

            self.showWebFallback(for: appID)
        }
    }

    // MARK: - Scanning

    @objc private func scanTapped() {
        view.endEditing(true)
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .denied, .restricted:
            showCameraFallback()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted { self?.presentScanner() } else { self?.showCameraFallback() }
                }
            }
        default:
            presentScanner()
        }
    }

    private func presentScanner() {
        let scanner = QRScannerViewController(configuration: .init(
            showScanRegionOverlay: true,
            showCloseButton: true,
            tipText: L10n.tr("app.registration.scan.tip"),
            autoDismiss: true
        ))
        scanner.scannerDidSuccess.subscribe(onNext: { [weak self] payload in
            guard let self else { return }
            self.navigationController?.popViewController(animated: true)
            self.applyScanned(payload)
        }).disposed(by: disposeBag)
        navigationController?.pushViewController(scanner, animated: true)
    }

    /// A scanned payload is treated exactly like typed input: it fills the
    /// field (so the user sees what will be opened) and triggers the same
    /// validation and open path. Nothing is opened without going through it.
    private func applyScanned(_ payload: String) {
        addressField.text = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        textViewDidChange(addressField)
        addTapped()
    }

    private func showCameraFallback() {
        let alert = UIAlertController(
            title: L10n.tr("app.registration.camera.denied.title"),
            message: L10n.tr("app.registration.camera.denied.message"),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: L10n.tr("app.registration.paste"), style: .default) { [weak self] _ in
            self?.pasteIntoField()
        })
        alert.addAction(UIAlertAction(title: L10n.tr("common.cancel"), style: .cancel))
        present(alert, animated: true)
    }

    private func pasteIntoField() {
        guard let pasted = UIPasteboard.general.string?
            .trimmingCharacters(in: .whitespacesAndNewlines), !pasted.isEmpty else { return }
        addressField.text = pasted
        textViewDidChange(addressField)
    }

    private func validatedURL(from input: String) -> URL? {
        guard input.count <= 2_048 else { return nil }
        return DrelAppOpenFallback.trustedUserProvidedURLForRegistration(from: input)
    }

    private func validatedAppID(from input: String) -> String? {
        guard input.count <= 253 else { return nil }
        let pattern = "^app\\.[A-Za-z0-9-]+(?:\\.[A-Za-z0-9-]+)+$"
        guard input.range(of: pattern, options: .regularExpression) != nil else { return nil }
        let appID = input.lowercased()
        // The same boundary the push fallback applies: reserved Drel IDs and
        // private/loopback hosts never become a launch target.
        guard DrelAppOpenFallback.deriveStartURL(fromAppID: appID) != nil else { return nil }
        return appID
    }

    private func showWebFallback(for appID: String) {
        let host = appID.hasPrefix("app.") ? String(appID.dropFirst("app.".count)) : appID
        guard let url = URL(string: "https://\(host)/") else {
            showInvalidInput()
            return
        }

        let alert = UIAlertController(
            title: L10n.tr("common.notice"),
            message: L10n.tr("app.registration.app_not_found"),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: L10n.tr("common.open"), style: .default) { _ in
            WebBrowserManager.shared.openBrowser(
                url: url,
                params: DrelMessageOpenPolicy.browserParams(for: url, mode: .normal, payload: [:]),
                from: self
            )
        })
        alert.addAction(UIAlertAction(title: L10n.tr("common.cancel"), style: .cancel))
        present(alert, animated: true)
    }

    private func showInvalidInput() {
        let alert = UIAlertController(
            title: L10n.tr("common.notice"),
            message: L10n.tr("app.registration.invalid_input"),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: L10n.tr("common.ok"), style: .default))
        present(alert, animated: true)
    }
}

extension AppRegistrationViewController: UITextViewDelegate {
    func textViewDidChange(_ textView: UITextView) {
        placeholderLabel.isHidden = !textView.text.isEmpty
    }
}
