//
//  PushExampleSheetViewController.swift
//  SuperApp
//
//  Created on 2026-12-14.
//  Copyright © 2026年 WebBridgeKit. All rights reserved.
//

import SnapKit
import UIKit
import WebBridgeKit

/// The postures the usage sheet demonstrates for one push address. The
/// address already carries the device key, so none of them asks the sender
/// to learn the /push route or the device_key field name.
enum PushExamplePosture: Int, CaseIterable {
    case get = 0
    case post
    case json
    case mcp

    var title: String {
        switch self {
        case .get: return "GET"
        case .post: return "POST"
        case .json: return "JSON"
        case .mcp: return "MCP"
        }
    }
}

/// Builds the sample command, the matching test request and the outcome line
/// for each posture. Pure functions, so the encoding rules are unit-tested
/// without a view or a network.
enum PushExampleCommand {

    /// A copied command must survive being pasted into a shell as-is: curl
    /// rejects a bare space in a URL and newer builds reject unencoded
    /// punctuation, so every path and form segment is percent-encoded.
    private static let unreserved: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()

    static func encoded(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }

    /// `https://host/<key>` becomes `https://host/mcp/<key>`; nil when the
    /// address is not that shape.
    static func mcpURL(for pushURL: String) -> String? {
        let base = pushURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let schemeEnd = base.range(of: "://")?.upperBound else { return nil }
        let hostAndKey = base[schemeEnd...]
        guard let slash = hostAndKey.lastIndex(of: "/") else { return nil }
        let key = String(hostAndKey[hostAndKey.index(after: slash)...])
        guard !key.isEmpty else { return nil }
        return String(base[...slash]) + "mcp/" + key
    }

    static func command(_ example: PushExamplePosture, pushURL: String) -> String {
        switch example {
        case .get:
            // An ASCII sample keeps the encoded URL readable; the encoding
            // itself is what matters and is exercised by the test send.
            return "curl '\(pushURL)/Build%20ready/Open%20Drel?group=Drel'"
        case .post:
            return "curl -X POST '\(pushURL)' \\\n  -d '\(formSample)'"
        case .json:
            return "curl -X POST '\(pushURL)' \\\n  -H 'Content-Type: application/json; charset=utf-8' \\\n  -d '\(jsonBody)'"
        case .mcp:
            guard let mcpURL = mcpURL(for: pushURL) else { return "" }
            return "claude mcp add drel --transport http '\(mcpURL)'\n\n"
                + "// Claude Code 以外的客户端（Cherry Studio、VS Code、Cursor…）\n"
                + "{\"mcpServers\": {\"drel\": {\"type\": \"http\", \"url\": \"\(mcpURL)\"}}}"
        }
    }

    /// The request the visible sample describes, so the test send proves
    /// exactly the posture the user is about to copy.
    static func request(_ example: PushExamplePosture, pushURL: String) -> URLRequest? {
        var request: URLRequest
        switch example {
        case .get:
            guard let url = URL(string: "\(pushURL)/\(encoded("Build ready"))/\(encoded("Open Drel"))?group=Drel") else { return nil }
            request = URLRequest(url: url)
        case .post:
            guard let url = URL(string: pushURL) else { return nil }
            request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = formBody.data(using: .utf8)

        case .json:
            guard let url = URL(string: pushURL) else { return nil }
            request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = jsonBody.data(using: .utf8)
        case .mcp:
            guard let url = mcpURL(for: pushURL).flatMap({ URL(string: $0) }) else { return nil }
            request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
            request.httpBody = mcpCall.data(using: .utf8)
        }
        request.timeoutInterval = 15
        return request
    }

    /// The line shown after a test send. A 200 is not enough: the Bark
    /// surface answers a content-less request with a 200 discovery document
    /// and delivers nothing, so success is only read from a JSON body that
    /// says a push was accepted (or, for MCP, that the tool call succeeded).
    static func outcome(_ example: PushExamplePosture, status: Int, data: Data?) -> (text: String, success: Bool) {
        let object = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let unpairedHint = "发送失败：该地址尚未在服务端注册，请先返回 Drel 首页启用通知或重新复制地址（no paired recipient）"
        switch example {
        case .mcp:
            if let result = object?["result"] as? [String: Any] {
                let failed = (result["isError"] as? Bool) ?? true
                let text = (result["content"] as? [[String: Any]])?.first?["text"] as? String
                if failed {
                    if let text, text.lowercased().contains("no paired recipient") {
                        return (unpairedHint, false)
                    }
                    return (text.map { "发送失败：\($0)" } ?? "发送失败", false)
                }
                return ("已通过 MCP 发送，请查看手机通知", true)
            }
            if let message = (object?["error"] as? [String: Any])?["message"] as? String {
                if message.lowercased().contains("no paired recipient") {
                    return ("发送失败：该地址尚未在服务端注册，请先返回 Drel 首页启用通知或重新复制地址（\(message)）", false)
                }
                return ("发送失败：\(message)", false)
            }
            if status == 404 || status == 405 {
                return ("该通道的服务端还不支持 MCP，自建服务端需升级到 2026.12.14 及以后", false)
            }
            return ("发送失败（HTTP \(status)）", false)
        case .get, .post, .json:
            guard status == 200, (object?["code"] as? Int) == 200 else {
                let rawError = object?["error"] as? String
                if status == 404, let rawError, rawError.lowercased().contains("no paired recipient") {
                    return (unpairedHint, false)
                }
                let reason = rawError.map { "：\($0)" } ?? ""
                return ("发送失败（HTTP \(status)）\(reason)", false)
            }
            return ("已发送，请查看手机通知", true)
        }
    }

    /// The sample shows the readable form; curl posts those bytes as-is. The
    /// test request sends the same fields percent-encoded.
    private static let formSample = "body=推送内容&group=Drel&copy=复制"
    private static let formBody = "body=\(encoded("推送内容"))&group=Drel&copy=\(encoded("复制"))"

    private static let jsonBody =
        "{\n  \"title\": \"构建完成\",\n  \"body\": \"打开 Drel 查看详情\",\n  \"group\": \"Drel\"\n}"

    /// One `notify` tool call, the same JSON-RPC body a real MCP client posts.
    private static let mcpCall =
        "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\","
        + "\"params\":{\"name\":\"notify\",\"arguments\":{"
        + "\"title\":\"MCP test\",\"body\":\"Sent from the Drel usage sheet\",\"group\":\"Drel\"}}}"
}

/// Usage sheet for one push address, opened from the management menu and the
/// channel page (no longer on copy, 2027-01-02): the address with a copy of
/// its own, the sample command for each posture, a copy button, and a real
/// test send so the address is proven before it is pasted anywhere.
final class PushExampleSheetViewController: UIViewController {

    private let pushURL: String
    private let channelName: String

    private let titleLabel = UILabel()
    private let channelLabel = UILabel()
    private let addressLabel = UILabel()
    private let copyAddressButton = UIButton(type: .system)
    private let segment: UISegmentedControl
    private let codeView = UITextView()
    private let copyButton = UIButton(type: .system)
    private let sendButton = UIButton(type: .system)
    private let resultLabel = UILabel()

    private var sendTask: URLSessionDataTask?

    #if DEBUG
    /// Set before presentation by the debug launch entry.
    var initialPosture = PushExamplePosture.post
    var autoSendOnAppear = false

    /// Debug launch entry, so a simulator reaches the sheet without UI
    /// automation: `--show-push-example-sheet[=get|post|json|mcp]`, plus
    /// `--push-example-autosend` to fire the test send once. Compiled out of
    /// release builds; its markers are listed in verify-release-no-debug.sh.
    static var debugLaunchRequest: (posture: PushExamplePosture, autoSend: Bool)? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let argument = arguments.first(where: { $0.hasPrefix("--show-push-example-sheet") }) else { return nil }
        let name = argument.split(separator: "=", maxSplits: 1).last ?? ""
        let posture = PushExamplePosture.allCases.first { $0.title.lowercased() == name.lowercased() } ?? .post
        return (posture, arguments.contains("--push-example-autosend"))
    }

    static func presentDebugLaunch(from presenting: UIViewController, channel: DrelPushChannel) {
        guard let request = debugLaunchRequest else { return }
        let sheet = PushExampleSheetViewController(pushURL: channel.pushURL, channelName: channel.name)
        sheet.initialPosture = request.posture
        sheet.autoSendOnAppear = request.autoSend
        sheet.presentHalfScreen(from: presenting, animated: false)
    }
    #endif

    init(pushURL: String, channelName: String) {
        self.pushURL = pushURL
        self.channelName = channelName
        self.segment = UISegmentedControl(items: PushExamplePosture.allCases.map(\.title))
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ThemeTokens.Color.background
        setupLayout()
        #if DEBUG
        segment.selectedSegmentIndex = initialPosture.rawValue
        #else
        segment.selectedSegmentIndex = PushExamplePosture.post.rawValue
        #endif
        segment.addTarget(self, action: #selector(exampleChanged), for: .valueChanged)
        copyAddressButton.addTarget(self, action: #selector(copyAddressTapped), for: .touchUpInside)
        copyButton.addTarget(self, action: #selector(copyTapped), for: .touchUpInside)
        sendButton.addTarget(self, action: #selector(sendTapped), for: .touchUpInside)
        renderExample()
        #if DEBUG
        if autoSendOnAppear {
            // Long enough for the sheet to settle, so a screenshot catches the result line.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.sendTapped() }
        }
        #endif
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        sendTask?.cancel()
    }

    /// Presents the sheet at the half-screen detent, matching the app's
    /// sheet convention (management surfaces stay within half-screen).
    static func present(from presenting: UIViewController, channel: DrelPushChannel) {
        PushExampleSheetViewController(pushURL: channel.pushURL, channelName: channel.name)
            .presentHalfScreen(from: presenting, animated: true)
    }

    private func presentHalfScreen(from presenting: UIViewController, animated: Bool) {
        modalPresentationStyle = .pageSheet
        if let presentation = sheetPresentationController {
            presentation.detents = [.medium(), .large()]
            presentation.prefersGrabberVisible = true
            presentation.prefersEdgeAttachedInCompactHeight = true
        }
        presenting.present(self, animated: animated)
    }

    // MARK: - Layout

    private var example: PushExamplePosture {
        PushExamplePosture(rawValue: segment.selectedSegmentIndex) ?? .post
    }

    private func setupLayout() {
        titleLabel.text = "使用示例"
        titleLabel.font = ThemeTokens.Typography.sectionTitle
        titleLabel.textColor = ThemeTokens.Color.text

        channelLabel.text = "当前通道：\(channelName)"
        channelLabel.font = ThemeTokens.Typography.caption
        channelLabel.textColor = ThemeTokens.Color.textSecondary

        // The address is spelled out here with a copy of its own: a user who
        // looks for "where do I copy the address" finds it, not only commands.
        addressLabel.text = pushURL
        addressLabel.font = ThemeTokens.Typography.monospaceMeta
        addressLabel.textColor = ThemeTokens.Color.textSecondary
        addressLabel.lineBreakMode = .byTruncatingMiddle
        addressLabel.accessibilityIdentifier = "pushExample.address"

        segment.selectedSegmentTintColor = ThemeTokens.Color.cardBackground
        segment.setTitleTextAttributes([.foregroundColor: ThemeTokens.Color.textSecondary], for: .normal)
        segment.setTitleTextAttributes([.foregroundColor: ThemeTokens.Color.text], for: .selected)
        segment.accessibilityIdentifier = "pushExample.segment"

        codeView.isEditable = false
        codeView.isSelectable = true
        codeView.font = ThemeTokens.Typography.monospaceBody
        codeView.textColor = ThemeTokens.Color.text
        codeView.backgroundColor = ThemeTokens.Color.backgroundSecondary
        codeView.layer.cornerRadius = ThemeTokens.CornerRadius.lg
        codeView.textContainerInset = UIEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        codeView.accessibilityIdentifier = "pushExample.code"

        configureActionButton(copyAddressButton, title: "复制地址", icon: .copy, filled: false)
        configureActionButton(copyButton, title: "复制命令", icon: .copy, filled: false)
        configureActionButton(sendButton, title: "发送测试", icon: .send, filled: true)
        copyAddressButton.accessibilityIdentifier = "pushExample.copyAddress"
        copyButton.accessibilityIdentifier = "pushExample.copy"
        sendButton.accessibilityIdentifier = "pushExample.send"

        resultLabel.numberOfLines = 0
        resultLabel.font = ThemeTokens.Typography.caption
        resultLabel.isHidden = true
        resultLabel.accessibilityIdentifier = "pushExample.result"

        let titleRow = UIStackView(arrangedSubviews: [titleLabel, UIView(), copyAddressButton])
        titleRow.axis = .horizontal
        titleRow.alignment = .center
        copyAddressButton.heightAnchor.constraint(equalToConstant: 36).isActive = true

        let buttonRow = UIStackView(arrangedSubviews: [copyButton, sendButton])
        buttonRow.axis = .horizontal
        buttonRow.spacing = 12
        buttonRow.distribution = .fillEqually

        view.addSubview(titleRow)
        view.addSubview(channelLabel)
        view.addSubview(addressLabel)
        view.addSubview(segment)
        view.addSubview(codeView)
        view.addSubview(buttonRow)
        view.addSubview(resultLabel)

        titleRow.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide).offset(18)
            make.leading.equalToSuperview().offset(20)
            make.trailing.equalToSuperview().offset(-20)
        }
        channelLabel.snp.makeConstraints { make in
            make.top.equalTo(titleRow.snp.bottom).offset(6)
            make.leading.trailing.equalTo(titleRow)
        }
        addressLabel.snp.makeConstraints { make in
            make.top.equalTo(channelLabel.snp.bottom).offset(2)
            make.leading.trailing.equalTo(titleRow)
        }
        segment.snp.makeConstraints { make in
            make.top.equalTo(addressLabel.snp.bottom).offset(14)
            make.leading.trailing.equalTo(titleRow)
            make.height.equalTo(34)
        }
        codeView.snp.makeConstraints { make in
            make.top.equalTo(segment.snp.bottom).offset(14)
            make.leading.trailing.equalTo(titleRow)
            make.height.equalTo(152)
        }
        buttonRow.snp.makeConstraints { make in
            make.top.equalTo(codeView.snp.bottom).offset(16)
            make.leading.trailing.equalTo(titleLabel)
        }
        resultLabel.snp.makeConstraints { make in
            make.top.equalTo(buttonRow.snp.bottom).offset(12)
            make.leading.trailing.equalTo(titleLabel)
            make.bottom.lessThanOrEqualTo(view.safeAreaLayoutGuide).offset(-12)
        }
    }

    private func configureActionButton(_ button: UIButton, title: String, icon: LucideIcon, filled: Bool) {
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.image = icon.templateImage(pointSize: ThemeTokens.Icons.Sizes.sm)
        configuration.imagePadding = 6
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 13)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { transformer in
            var updated = transformer
            updated.font = ThemeTokens.Typography.button
            return updated
        }
        configuration.background.cornerRadius = ThemeTokens.CornerRadius.md
        if filled {
            configuration.background.backgroundColor = ThemeTokens.Color.primarySoft
            configuration.baseForegroundColor = ThemeTokens.Color.primary
        } else {
            configuration.background.backgroundColor = ThemeTokens.Color.backgroundSecondary
            configuration.baseForegroundColor = ThemeTokens.Color.text
        }
        button.configuration = configuration
        button.clipsToBounds = true
    }

    // MARK: - Actions

    @objc private func exampleChanged() {
        renderExample()
    }

    @objc private func copyAddressTapped() {
        UIPasteboard.general.string = pushURL
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        HUDService.shared.showSuccess(withStatus: "推送地址已复制")
    }

    @objc private func copyTapped() {
        UIPasteboard.general.string = PushExampleCommand.command(example, pushURL: pushURL)
        HUDService.shared.showSuccess(withStatus: "已复制命令")
    }

    @objc private func sendTapped() {
        guard let request = PushExampleCommand.request(example, pushURL: pushURL) else {
            showResult("地址无效，无法发送", success: false)
            return
        }
        sendButton.isEnabled = false
        resultLabel.isHidden = true
        let example = self.example
        let task = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.sendButton.isEnabled = true
                if let error {
                    self.showResult("发送失败：\(error.localizedDescription)", success: false)
                    return
                }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                let outcome = PushExampleCommand.outcome(example, status: status, data: data)
                self.showResult(outcome.text, success: outcome.success)
            }
        }
        sendTask = task
        task.resume()
    }

    private func renderExample() {
        codeView.text = PushExampleCommand.command(example, pushURL: pushURL)
        resultLabel.isHidden = true
    }

    private func showResult(_ message: String, success: Bool) {
        resultLabel.text = message
        resultLabel.textColor = success ? ThemeTokens.Color.success : ThemeTokens.Color.error
        resultLabel.isHidden = false
    }
}
