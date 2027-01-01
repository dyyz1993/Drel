import UIKit
import WebBridgeKit
import SnapKit

#if !DREL_CONTAINER_ONLY

class CoreShowcaseViewController: UIViewController {

    private var tableView: UITableView!
    private var features: [(String, String)] = []

    private enum Section: Int, CaseIterable {
        case overview, features, actions
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "核心"
        view.backgroundColor = ThemeTokens.Color.background
        setupUI()
        loadFeatures()
    }

    private func setupUI() {
        tableView = UITableView(frame: .zero, style: .insetGrouped)
        tableView.delegate = self
        tableView.dataSource = self
        tableView.register(FeatureCell.self, forCellReuseIdentifier: "FeatureCell")
        tableView.register(ActionCell.self, forCellReuseIdentifier: "ActionCell")
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        tableView.snp.makeConstraints { make in
            make.edges.equalTo(view.safeAreaLayoutGuide)
        }
    }

    private func loadFeatures() {
        features = [
            ("WebView Manager", "WebView lifecycle and configuration"),
            ("Permission Manager", "Runtime permission handling"),
            ("URL Handler", "Custom URL scheme routing"),
            ("Network Monitor", "Network status monitoring"),
            ("App Lifecycle", "App state management"),
            ("Deep Linking", "Universal link handling")
        ]
    }
}

extension CoreShowcaseViewController: UITableViewDataSource, UITableViewDelegate {

    func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard let kind = Section(rawValue: section) else { return 0 }
        switch kind {
        case .overview: return 1
        case .features: return features.count
        case .actions: return 2
        }
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard let kind = Section(rawValue: section) else { return nil }
        switch kind {
        case .overview: return "Overview"
        case .features: return "Core Features"
        case .actions: return "Actions"
        }
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let kind = Section(rawValue: indexPath.section) else { return UITableViewCell() }
        switch kind {
        case .overview:
            let cell = tableView.dequeueReusableCell(withIdentifier: "FeatureCell", for: indexPath) as! FeatureCell
            cell.configure(title: "Core Module", description: "Core application features including WebView, permissions, and deep linking.")
            return cell

        case .features:
            let cell = tableView.dequeueReusableCell(withIdentifier: "FeatureCell", for: indexPath) as! FeatureCell
            let (title, description) = features[indexPath.row]
            cell.configure(title: title, description: description)
            return cell

        case .actions:
            let cell = tableView.dequeueReusableCell(withIdentifier: "ActionCell", for: indexPath) as! ActionCell
            let actions: [(String, ThemeButtonStyle, () -> Void)] = [
                ("Check Permissions", .primary, { [weak self] in self?.checkPermissions() }),
                ("Test WebView", .secondary, { [weak self] in self?.testWebView() })
            ]
            let (title, style, action) = actions[indexPath.row]
            cell.configure(title: title, style: style) { action() }
            return cell
        }
    }
}

private class FeatureCell: UITableViewCell {
    private let titleLabel: UILabel = {
        let label = UILabel()
        label.font = ThemeTokens.Typography.headline
        label.textColor = ThemeTokens.Color.text
        return label
    }()
    private let descLabel: UILabel = {
        let label = UILabel()
        label.font = ThemeTokens.Typography.body
        label.textColor = ThemeTokens.Color.textSecondary
        label.numberOfLines = 0
        return label
    }()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        contentView.addSubview(titleLabel)
        contentView.addSubview(descLabel)
        titleLabel.snp.makeConstraints { make in
            make.top.left.equalToSuperview().offset(16)
            make.right.equalToSuperview().offset(-16)
        }
        descLabel.snp.makeConstraints { make in
            make.top.equalTo(titleLabel.snp.bottom).offset(4)
            make.left.equalToSuperview().offset(16)
            make.right.bottom.equalToSuperview().offset(-16)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, description: String) {
        titleLabel.text = title
        descLabel.text = description
    }
}

private class ActionCell: UITableViewCell {
    private let button = ThemeButton()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        contentView.addSubview(button)
        button.snp.makeConstraints { make in
            make.edges.equalToSuperview().inset(8)
            make.height.equalTo(40)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, style: ThemeButtonStyle, action: @escaping () -> Void) {
        button.configure(title: title, style: style)
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    }
}

extension CoreShowcaseViewController {
    private func checkPermissions() {
        let alert = UIAlertController(title: "Permissions", message: "Checking app permissions...", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    private func testWebView() {
        let alert = UIAlertController(title: "WebView", message: "Testing WebView functionality...", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}
#endif
