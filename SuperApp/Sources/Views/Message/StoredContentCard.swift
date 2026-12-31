import UIKit
import SnapKit
import WebBridgeKit

/// Where the text of a stored-content message goes (ADR-0008): a line that
/// says what is being fetched from the gateway, or why it could not be.
final class StoredContentCard: UIView {

    enum State: Equatable {
        case loading(kind: DrelStoredContent.Kind)
        case failed(kind: DrelStoredContent.Kind, message: String)
        case ready(kind: DrelStoredContent.Kind, message: String)
    }

    private let iconView: UIImageView = {
        let view = UIImageView()
        view.contentMode = .scaleAspectFit
        view.tintColor = ThemeTokens.Color.primary
        return view
    }()
    private let titleLabel: UILabel = {
        let label = UILabel()
        label.font = ThemeTokens.Typography.rowTitle
        label.textColor = ThemeTokens.Color.text
        label.numberOfLines = 0
        return label
    }()
    private let statusLabel: UILabel = {
        let label = UILabel()
        label.font = ThemeTokens.Typography.metadata
        label.textColor = ThemeTokens.Color.textSecondary
        label.numberOfLines = 0
        label.accessibilityIdentifier = "message.detail.storedContent.status"
        return label
    }()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let textStack: UIStackView = {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = ThemeTokens.Spacing.xs
        return stack
    }()

    private(set) var state: State?

    init() {
        super.init(frame: .zero)
        backgroundColor = ThemeTokens.Color.cardBackground
        layer.cornerRadius = ThemeTokens.CornerRadius.md
        accessibilityIdentifier = "message.detail.storedContent"

        let row = UIStackView(arrangedSubviews: [iconView, textStack, spinner])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = ThemeTokens.Spacing.md
        row.isUserInteractionEnabled = false
        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(statusLabel)
        addSubview(row)
        row.snp.makeConstraints { make in
            make.edges.equalToSuperview().inset(ThemeTokens.Spacing.lg)
        }
        iconView.snp.makeConstraints { make in
            make.width.height.equalTo(28)
        }
        spinner.snp.makeConstraints { make in
            make.width.height.equalTo(20)
        }
        isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func set(_ state: State) {
        self.state = state
        switch state {
        case .loading(let kind):
            iconView.image = Self.icon(for: kind).templateImage(pointSize: 20)
            titleLabel.text = Self.title(for: kind)
            statusLabel.text = L10n.tr("message.stored.loading")
            statusLabel.textColor = ThemeTokens.Color.textSecondary
            spinner.startAnimating()
        case .failed(let kind, let message):
            iconView.image = Self.icon(for: kind).templateImage(pointSize: 20)
            titleLabel.text = Self.title(for: kind)
            statusLabel.text = message
            statusLabel.textColor = ThemeTokens.Color.error
            spinner.stopAnimating()
        case .ready(let kind, let message):
            iconView.image = Self.icon(for: kind).templateImage(pointSize: 20)
            titleLabel.text = Self.title(for: kind)
            statusLabel.text = message
            statusLabel.textColor = ThemeTokens.Color.textSecondary
            spinner.stopAnimating()
        }
        isHidden = false
        accessibilityLabel = [titleLabel.text, statusLabel.text].compactMap { $0 }.joined(separator: ", ")
    }

    static func title(for kind: DrelStoredContent.Kind) -> String {
        switch kind {
        case .markdown: return L10n.tr("message.stored.kind.markdown")
        case .html: return L10n.tr("message.stored.kind.html")
        case .package: return L10n.tr("message.stored.kind.package")
        }
    }

    private static func icon(for kind: DrelStoredContent.Kind) -> LucideIcon {
        switch kind {
        case .markdown: return .docText
        case .html: return .globe
        case .package: return .appFill
        }
    }
}
