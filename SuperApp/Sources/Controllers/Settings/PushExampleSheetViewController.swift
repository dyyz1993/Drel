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

/// Bark-style usage sheet shown when the user copies a push address. The
/// copied URL already carries the device key, so every example treats the
/// address as the whole capability: GET path segments, a form POST, or a
/// JSON POST, each with a real send-test button — senders never need to
/// learn the /push route or the device_key field name.
final class PushExampleSheetViewController: UIViewController {

    private enum Example: Int, CaseIterable {
        case get = 0
        case post = 1
        case json = 2
    }

    private let pushURL: String
    private let channelName: String

    private let titleLabel = UILabel()
    private let channelLabel = UILabel()
    private let segment = UISegmentedControl(items: ["GET", "POST", "JSON"])
    private let codeView = UITextView()
    private let copyButton = UIButton(type: .system)
    private let sendButton = UIButton(type: .system)
    private let resultLabel = UILabel()

    private var sendTask: URLSessionDataTask?

    init(pushURL: String, channelName: String) {
        self.pushURL = pushURL
        self.channelName = channelName
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ThemeTokens.Color.background
        setupLayout()
        segment.selectedSegmentIndex = Example.post.rawValue
        segment.addTarget(self, action: #selector(exampleChanged), for: .valueChanged)
        copyButton.addTarget(self, action: #selector(copyTapped), for: .touchUpInside)
        sendButton.addTarget(self, action: #selector(sendTapped), for: .touchUpInside)
        renderExample()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        sendTask?.cancel()
    }

    /// Presents the sheet at the half-screen detent, matching the app's
    /// sheet convention (management surfaces stay within half-screen).
    static func present(from presenting: UIViewController, channel: DrelPushChannel) {
        let sheet = PushExampleSheetViewController(pushURL: channel.pushURL, channelName: channel.name)
        sheet.modalPresentationStyle = .pageSheet
        if let detents = sheet.sheetPresentationController {
            detents.detents = [.medium()]
            detents.prefersGrabberVisible = true
        }
        presenting.present(sheet, animated: true)
    }

    // MARK: - Layout

    private func setupLayout() {
        titleLabel.text = "使用示例"
        titleLabel.font = ThemeTokens.Typography.sectionTitle
        titleLabel.textColor = ThemeTokens.Color.text

        channelLabel.text = "当前通道：\(channelName)"
        channelLabel.font = ThemeTokens.Typography.caption
        channelLabel.textColor = ThemeTokens.Color.textSecondary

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

        configureActionButton(copyButton, title: "复制", icon: .copy, filled: false)
        configureActionButton(sendButton, title: "发送测试", icon: .send, filled: true)
        copyButton.accessibilityIdentifier = "pushExample.copy"
        sendButton.accessibilityIdentifier = "pushExample.send"

        resultLabel.numberOfLines = 0
        resultLabel.font = ThemeTokens.Typography.caption
        resultLabel.isHidden = true

        let buttonRow = UIStackView(arrangedSubviews: [copyButton, sendButton])
        buttonRow.axis = .horizontal
        buttonRow.spacing = 12
        buttonRow.distribution = .fillEqually

        view.addSubview(titleLabel)
        view.addSubview(channelLabel)
        view.addSubview(segment)
        view.addSubview(codeView)
        view.addSubview(buttonRow)
        view.addSubview(resultLabel)

        titleLabel.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide).offset(18)
            make.leading.equalToSuperview().offset(20)
            make.trailing.equalToSuperview().offset(-20)
        }
        channelLabel.snp.makeConstraints { make in
            make.top.equalTo(titleLabel.snp.bottom).offset(4)
            make.leading.trailing.equalTo(titleLabel)
        }
        segment.snp.makeConstraints { make in
            make.top.equalTo(channelLabel.snp.bottom).offset(14)
            make.leading.trailing.equalTo(titleLabel)
            make.height.equalTo(34)
        }
        codeView.snp.makeConstraints { make in
            make.top.equalTo(segment.snp.bottom).offset(14)
            make.leading.trailing.equalTo(titleLabel)
            make.height.equalTo(170)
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

    // MARK: - Examples

    private var currentCommand: String {
        switch Example(rawValue: segment.selectedSegmentIndex) ?? .post {
        case .get:
            return "curl '\(pushURL)/构建完成/打开 Drel 查看详情?group=Drel'"
        case .post:
            return """
            curl -X POST '\(pushURL)' \
              -d 'body=推送内容&group=Drel&copy=复制'
            """
        case .json:
            return """
            curl -X POST '\(pushURL)' \
              -H 'Content-Type: application/json; charset=utf-8' \
              -d '{
                "title": "构建完成",
                "body": "打开 Drel 查看详情",
                "group": "Drel"
              }'
            """
        }
    }

    private func renderExample() {
        codeView.text = currentCommand
        resultLabel.isHidden = true
    }

    // MARK: - Actions

    @objc private func exampleChanged() {
        renderExample()
    }

    @objc private func copyTapped() {
        UIPasteboard.general.string = currentCommand
        HUDService.shared.showSuccess(withStatus: "已复制命令")
    }

    @objc private func sendTapped() {
        guard let request = buildSendRequest() else {
            showResult("地址无效，无法发送", success: false)
            return
        }
        sendButton.isEnabled = false
        resultLabel.isHidden = true
        let task = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                self?.sendButton.isEnabled = true
                self?.handleSendResponse(response: response, error: error)
            }
        }
        sendTask = task
        task.resume()
    }

    /// Builds the same request the visible sample describes, so the test
    /// send proves exactly the posture the user is about to copy.
    private func buildSendRequest() -> URLRequest? {
        guard var components = URLComponents(string: pushURL) else { return nil }
        let encoded = { (value: String) -> String in
            value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
        }
        let body: String
        switch Example(rawValue: segment.selectedSegmentIndex) ?? .post {
        case .get:
            components.percentEncodedPath = components.percentEncodedPath
                + "/" + encoded("构建完成") + "/" + encoded("打开 Drel 查看详情")
            components.queryItems = [URLQueryItem(name: "group", value: "Drel")]
            body = ""
        case .post:
            body = "body=\(encoded("推送内容"))&group=Drel&copy=\(encoded("复制"))"
        case .json:
            body = """
            {"title":"构建完成","body":"打开 Drel 查看详情","group":"Drel"}
            """
        }
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        switch Example(rawValue: segment.selectedSegmentIndex) ?? .post {
        case .get:
            request.httpMethod = "GET"
        case .post:
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = body.data(using: .utf8)
        case .json:
            request.httpMethod = "POST"
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = body.data(using: .utf8)
        }
        return request
    }

    private func handleSendResponse(response: URLResponse?, error: Error?) {
        if let error {
            showResult("发送失败：\(error.localizedDescription)", success: false)
            return
        }
        guard let http = response as? HTTPURLResponse else {
            showResult("发送失败：无响应", success: false)
            return
        }
        if http.statusCode == 200 {
            showResult("已发送，请查看手机通知", success: true)
        } else {
            showResult("发送失败（HTTP \(http.statusCode)）", success: false)
        }
    }

    private func showResult(_ message: String, success: Bool) {
        resultLabel.text = message
        resultLabel.textColor = success ? ThemeTokens.Color.success : ThemeTokens.Color.error
        resultLabel.isHidden = false
    }
}
