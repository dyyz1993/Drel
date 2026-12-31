import AVFoundation
import RxSwift
import UIKit
import WebBridgeKit

/// One explicit confirmation for a paired push channel and its optional signed catalog.
final class SelfHostedPushConfigurationViewController: UIViewController {
    private let statusLabel = UILabel()
    private let configureButton = UIButton(type: .system)
    private let scanButton = UIButton(type: .system)
    private let copyDeveloperConfigButton = UIButton(type: .system)
    private let resetAddressButton = UIButton(type: .system)
    private let removeButton = UIButton(type: .system)
    private let disposeBag = DisposeBag()

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "自定义推送"
        view.backgroundColor = ThemeTokens.Color.background
        setupUI()
        refresh()
    }

    private func setupUI() {
        let description = UILabel()
        description.text = "可选：接入你自己部署的 Drel 直连推送，或扫描 Drel 托管加密推送配置码。直连服务可读取其收到的正文；托管加密服务只接收发送端加密后的信封。官方 Drel 通道始终保留，不会被这里的配置替换。"
        description.numberOfLines = 0
        description.font = ThemeTokens.Typography.body
        description.textColor = ThemeTokens.Color.textSecondary

        statusLabel.numberOfLines = 0
        statusLabel.font = ThemeTokens.Typography.body
        statusLabel.textColor = ThemeTokens.Color.text

        configureButton.setTitle("粘贴服务器地址或配置码", for: .normal)
        scanButton.setTitle("扫描配置码", for: .normal)
        copyDeveloperConfigButton.setTitle("复制开发者发送配置", for: .normal)
        resetAddressButton.setTitle("重置推送地址", for: .normal)
        removeButton.setTitle("移除自托管服务器", for: .normal)
        removeButton.setTitleColor(ThemeTokens.Color.error, for: .normal)
        [configureButton, scanButton, copyDeveloperConfigButton, resetAddressButton, removeButton].forEach {
            $0.heightAnchor.constraint(equalToConstant: 46).isActive = true
            $0.backgroundColor = ThemeTokens.Color.cardBackground
            $0.layer.cornerRadius = ThemeTokens.CornerRadius.md
        }
        configureButton.addTarget(self, action: #selector(pasteTapped), for: .touchUpInside)
        scanButton.addTarget(self, action: #selector(scanTapped), for: .touchUpInside)
        copyDeveloperConfigButton.addTarget(self, action: #selector(copyDeveloperConfigTapped), for: .touchUpInside)
        resetAddressButton.addTarget(self, action: #selector(resetAddressTapped), for: .touchUpInside)
        removeButton.addTarget(self, action: #selector(removeTapped), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [description, statusLabel, configureButton, scanButton, copyDeveloperConfigButton, resetAddressButton, removeButton])
        stack.axis = .vertical; stack.spacing = 16
        view.addSubview(stack); stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20)
        ])
    }

    private func refresh() {
        if let config = SelfHostedPushConfiguration.load() {
            statusLabel.text = statusText(for: config)
            copyDeveloperConfigButton.isHidden = false
            resetAddressButton.isHidden = false
            removeButton.isHidden = false
        } else {
            statusLabel.text = "尚未配置。官方 Drel 推送仍可正常使用。"
            copyDeveloperConfigButton.isHidden = true
            resetAddressButton.isHidden = true
            removeButton.isHidden = true
        }
    }

    @objc private func pasteTapped() {
        let alert = UIAlertController(title: "连接推送服务", message: "粘贴自托管 HTTPS 地址，或粘贴部署页面生成的 drel:// 配置码。", preferredStyle: .alert)
        alert.addTextField { $0.text = UIPasteboard.general.string; $0.autocapitalizationType = .none; $0.autocorrectionType = .no }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "连接", style: .default) { [weak self, weak alert] _ in
            self?.activate(alert?.textFields?.first?.text ?? "")
        })
        present(alert, animated: true)
    }

    @objc private func scanTapped() {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        guard status != .denied && status != .restricted else { pasteTapped(); return }
        if status == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async { granted ? self?.presentScanner() : self?.pasteTapped() }
            }
        } else { presentScanner() }
    }

    private func presentScanner() {
        let scanner = QRScannerViewController(configuration: .init(showScanRegionOverlay: true, showCloseButton: true, tipText: "扫描 Drel 推送服务配置码", autoDismiss: true))
        scanner.scannerDidSuccess.subscribe(onNext: { [weak self] payload in
            self?.navigationController?.popViewController(animated: true)
            self?.activate(payload)
        }).disposed(by: disposeBag)
        navigationController?.pushViewController(scanner, animated: true)
    }

    @objc private func removeTapped() {
        guard let configuration = SelfHostedPushConfiguration.load() else { return }
        guard configuration.appGatewayID != nil else {
            removePairing(configuration)
            return
        }
        let alert = UIAlertController(
            title: "移除私有推送和应用网关？",
            message: "撤销成功后，服务器会删除此设备的应用目录和资源包，已有发布令牌失效。请先备份应用源码。此操作不会删除手机已下载的文件。",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "移除", style: .destructive) { [weak self] _ in
            self?.removePairing(configuration)
        })
        present(alert, animated: true)
    }

    private func removePairing(_ configuration: SelfHostedPushConfiguration) {
        guard SelfHostedPushConfiguration.load() == configuration else { return }
        removeButton.isEnabled = false
        PushNotificationManager.shared.revokeSelfHostedPush(configuration) { [weak self] result in
            // Local key removal is unconditional: a server that is offline
            // during unregister must still lose the ability to send content
            // this installation can decrypt.
            SelfHostedPushCrypto.discardIdentity()
            SelfHostedPushConfiguration.remove()
            DispatchQueue.main.async {
                do {
                    try PrivateAppPairing.removeGateway(for: configuration)
                } catch {
                    self?.showError("无法移除应用网关，请在应用中心手动移除。")
                }
                self?.removeButton.isEnabled = true
                self?.refresh()
                if case .failure = result {
                    self?.showError("已移除本机密钥和配置。原服务器暂时无法撤销，请在它恢复后清理该设备登记。")
                }
            }
        }
    }

    @objc private func resetAddressTapped() {
        guard let configuration = SelfHostedPushConfiguration.load() else { return }
        let serverURL = configuration.serverURL
        // Owner-protected Workers cannot issue new tickets from a bare URL.
        // Never revoke a working registration before the user can re-pair.
        if configuration.requiresPairingToken == true {
            showError("请先在私有服务页面生成新配置码，再移除当前通道并扫码导入新地址。")
            return
        }
        resetAddressButton.isEnabled = false
        PushNotificationManager.shared.revokeSelfHostedPush(configuration) { [weak self] _ in
            // A new identity and capability address are created after the old
            // registration is removed. If the network is down, local removal
            // still prevents this installation from decrypting old envelopes.
            SelfHostedPushCrypto.discardIdentity()
            SelfHostedPushConfiguration.remove()
            DispatchQueue.main.async {
                self?.resetAddressButton.isEnabled = true
                self?.activate(serverURL)
            }
        }
    }

    @objc private func copyDeveloperConfigTapped() {
        guard let configuration = SelfHostedPushConfiguration.load() else { return }
        let serverURL = configuration.serverURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let payload = developerConfiguration(for: configuration, serverURL: serverURL)
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted]),
              let text = String(data: data, encoding: .utf8) else { return }
        UIPasteboard.general.string = text
        let feedback = UINotificationFeedbackGenerator()
        feedback.notificationOccurred(.success)
        let alert = UIAlertController(
            title: "已复制开发者配置",
            message: "其中的 deviceKey 是本机的推送能力地址；泄露后可在此页重置。请只交给可信的发送端。",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "好", style: .default))
        present(alert, animated: true)
    }

    private func activate(_ payload: String) {
        let pairing = PrivateAppPairing()
        PushNotificationManager.shared.activateSelfHostedPush(
            importPayload: payload,
            confirmPrivateAPI: { [weak self] descriptor, connect in
                pairing.prepare(payload: payload, descriptor: descriptor) { result in
                    DispatchQueue.main.async {
                        switch result {
                        case .failure:
                            self?.showError("应用网关未通过验证。请检查域名、签名公钥和配对码有效期。")
                        case .success(let summary):
                            self?.confirmPairing(descriptor, summary: summary, connect: connect)
                        }
                    }
                }
            },
            completion: { [weak self] result in
                DispatchQueue.main.async {
                    switch result {
                    case .ready(let registered):
                        self?.refresh()
                        if registered.appGatewayID != nil {
                            do {
                                try pairing.activate(for: registered)
                                HUDService.shared.showSuccess(withStatus: "已启用私有推送和离线应用网关")
                            } catch {
                                self?.showError("推送已连接，应用网关未保存。请重新生成配对码再试。")
                            }
                            return
                        }
                        if registered.requiresPairingToken == true {
                            HUDService.shared.showSuccess(withStatus: "已配对，请在推送通道中选择新地址")
                            return
                        }
                        // 一码双绑：推送配对成功即视为「绑定了这个服务」。同一台
                        // 服务器的网关描述符（/api/v1/gateway）顺带入库，用户不必
                        // 再到网关管理里重复导入一次。只入库不切换活动网关——
                        // 避免首页应用目录突然从官方切到自建的空清单。
                        if let configuration = SelfHostedPushConfiguration.load() {
                            self?.importGatewayDescriptor(for: configuration.serverURL)
                        }
                    case .denied: self?.showError("请在系统设置中允许通知后再连接自托管服务器。")
                    case .failed(let message): self?.showError(message)
                    }
                }
            }
        )
    }

    private func confirmPairing(_ descriptor: SelfHostedPushDescriptor, summary: String, connect: @escaping () -> Void) {
        let paths = [descriptor.registrationPath, descriptor.pullPath, descriptor.waitPath]
            .compactMap { $0 }.joined(separator: "\n")
        let alert = UIAlertController(
            title: summary.isEmpty ? "确认导入私有推送 API" : "确认启用私有推送和应用网关",
            message: """
            已通过健康检查，请核对地址
            \(descriptor.publicBaseURL)
            \(paths)
            \(summary)
            配对会将设备令牌和加密公钥交给此服务。Drel 私有 Cloudflare 模板使用官方加密转发。
            """,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "确认配对", style: .default) { _ in connect() })
        present(alert, animated: true)
    }

    /// 拉取 `{server}/api/v1/gateway` 描述符并存入网关注册表（不激活）。
    /// 失败不影响推送绑定结果——网关可稍后在应用中心手动导入。
    private func importGatewayDescriptor(for serverURL: String) {
        guard let base = URL(string: serverURL) else { return }
        let descriptorURL = base.appendingPathComponent("api/v1/gateway")
        var request = URLRequest(url: descriptorURL)
        request.timeoutInterval = 10
        URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let data,
                  let configuration = try? JSONDecoder().decode(HTMLAppGatewayConfiguration.self, from: data) else {
                return
            }
            DispatchQueue.main.async {
                let registry = HTMLAppGatewayRegistry(officialGateway: DrelGatewayConfiguration.official)
                do {
                    try registry.save(configuration, activate: false)
                    HUDService.shared.showSuccess(withStatus: "服务已绑定：推送 + 网关")
                } catch {
                    WebBridgeLogger.shared.info("gateway auto-bind failed: \(error.localizedDescription)")
                }
            }
        }.resume()
    }

    private func showError(_ message: String) {
        let alert = UIAlertController(title: "未能连接", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default)); present(alert, animated: true)
    }
}
