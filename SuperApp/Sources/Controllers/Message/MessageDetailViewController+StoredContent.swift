import UIKit
import WebBridgeKit

extension MessageDetailViewController {

    /// The reference a stored-content message carries (ADR-0008); nil for
    /// every other message.
    var storedContentReference: DrelStoredContent.Reference? {
        DrelStoredContent.reference(in: message.payload)
    }

    /// Fetches what the message references — or takes it from the cache —
    /// and shows it: markdown and HTML in the message's web view, a package
    /// behind a button that opens it from its directory. A message that
    /// cannot be fetched yet says why and offers to try again.
    func loadStoredContent() {
        guard let reference = storedContentReference else { return }
        storedContentActionButton?.removeFromSuperview()
        storedContentActionButton = nil
        storedContentCard.set(.loading(kind: reference.kind))
        storedContentTask?.cancel()
        storedContentTask = Task { @MainActor [weak self] in
            let result = await DrelStoredContentLoader.load(reference)
            guard let self, !Task.isCancelled, self.storedContentReference == reference else { return }
            switch result {
            case .success(.markdown(let text)):
                self.storedContentCard.isHidden = true
                self.webView.isHidden = false
                self.webView.loadHTMLString(
                    MarkdownRenderer.renderHTML(title: self.message.payload.title, markdown: text), baseURL: nil)
                self.webView.navigationDelegate = self
                self.webView.uiDelegate = self
            case .success(.html(let html)):
                self.storedContentCard.isHidden = true
                self.webView.isHidden = false
                self.webView.loadHTMLString(html, baseURL: nil)
                self.webView.navigationDelegate = self
                self.webView.uiDelegate = self
            case .success(.package(let directory, let entry)):
                self.storedContentCard.set(.ready(kind: .package, message: L10n.tr("message.stored.ready.package")))
                self.addAction(
                    title: L10n.tr("message.stored.open_package"), icon: .appFill, placement: .contextual, style: .accent,
                    accessibilityIdentifier: "message.detail.storedContent.open"
                ) { [weak self] in
                    self?.openStoredPackage(directory: directory, entry: entry)
                }
            case .failure(let failure):
                self.storedContentCard.set(.failed(kind: reference.kind, message: Self.message(for: failure)))
                if failure != .gone && failure != .unauthorized {
                    self.addStoredContentAction(
                        title: L10n.tr("message.stored.retry"), icon: .refresh, style: .standard,
                        identifier: "message.detail.storedContent.retry")
                }
            }
        }
    }

    func openStoredPackage(directory: URL, entry: String) {
        let page = StoredContentPageViewController(
            title: message.payload.title, directory: directory, entry: entry)
        let navigation = UINavigationController(rootViewController: page)
        navigation.modalPresentationStyle = .fullScreen
        var presenter: UIViewController = self
        while let visible = presenter.presentedViewController { presenter = visible }
        presenter.present(navigation, animated: true)
    }

    private func addStoredContentAction(title: String, icon: LucideIcon, style: ActionStyle, identifier: String) {
        addAction(title: title, icon: icon, placement: .contextual, style: style, accessibilityIdentifier: identifier) { [weak self] in
            self?.loadStoredContent()
        }
        storedContentActionButton = contextualActionStackView.arrangedSubviews.last as? UIButton
    }

    static func message(for failure: DrelStoredContentLoader.Failure) -> String {
        switch failure {
        case .noGateway: return L10n.tr("message.stored.no_gateway")
        case .offline: return L10n.tr("message.stored.offline")
        case .gone: return L10n.tr("message.stored.gone")
        case .unauthorized: return L10n.tr("message.stored.unauthorized")
        case .invalidContent: return L10n.tr("message.stored.invalid")
        case .packageRejected: return L10n.tr("message.stored.package_rejected")
        case .tooLarge: return L10n.tr("message.stored.too_large")
        }
    }
}
