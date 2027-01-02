import AVFoundation
import RxSwift
import UIKit
import WebBridgeKit

/// Pairs this device with a Drel server from its configuration code: the QR
/// of a deployment page, or the same code pasted. One flow for the
/// self-hosted settings page and for the home screen's channel menu, so both
/// ask the same confirmation before a private gateway is trusted, and both
/// end on the server that was just paired.
enum SelfHostedPushPairing {
    private static let disposeBag = DisposeBag()

    /// Camera first. Without a camera (the simulator) or with the permission
    /// refused, the paste alert stands in, as the settings page always did.
    static func scan(
        from presenter: UIViewController,
        officialPushURL: String = "",
        onPaired: (() -> Void)? = nil
    ) {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        guard AVCaptureDevice.default(for: .video) != nil, status != .denied, status != .restricted else {
            paste(from: presenter, officialPushURL: officialPushURL, onPaired: onPaired)
            return
        }
        if status == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    if granted {
                        presentScanner(from: presenter, officialPushURL: officialPushURL, onPaired: onPaired)
                    } else {
                        paste(from: presenter, officialPushURL: officialPushURL, onPaired: onPaired)
                    }
                }
            }
        } else {
            presentScanner(from: presenter, officialPushURL: officialPushURL, onPaired: onPaired)
        }
    }

    private static func presentScanner(
        from presenter: UIViewController,
        officialPushURL: String,
        onPaired: (() -> Void)?
    ) {
        let scanner = QRScannerViewController(
            configuration: .init(
                showScanRegionOverlay: true, showCloseButton: true,
                tipText: "扫描 Drel 推送服务配置码", autoDismiss: true
            )
        )
        scanner.scannerDidSuccess.subscribe(onNext: { payload in
            presenter.navigationController?.popViewController(animated: true)
            activate(payload, from: presenter, officialPushURL: officialPushURL, onPaired: onPaired)
        }).disposed(by: disposeBag)
        presenter.navigationController?.pushViewController(scanner, animated: true)
    }

    static func paste(
        from presenter: UIViewController,
        officialPushURL: String = "",
        onPaired: (() -> Void)? = nil
    ) {
        let alert = UIAlertController(
            title: "连接推送服务",
            message: "粘贴自托管 HTTPS 地址，或粘贴部署页面生成的 drel:// 配置码。",
            preferredStyle: .alert
        )
        alert.addTextField {
            $0.text = UIPasteboard.general.string
            $0.autocapitalizationType = .none
            $0.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "连接", style: .default) { [weak alert] _ in
            activate(
                alert?.textFields?.first?.text ?? "",
                from: presenter, officialPushURL: officialPushURL, onPaired: onPaired
            )
        })
        presenter.present(alert, animated: true)
    }

    /// Imports a deployment QR payload or a pasted HTTPS server address,
    /// obtains a one-time pairing ticket when needed, and registers this
    /// installation's X25519 public key. The private key never leaves the
    /// device.
    static func activate(
        _ payload: String,
        from presenter: UIViewController,
        officialPushURL: String = "",
        onPaired: (() -> Void)? = nil
    ) {
        let pairing = PrivateAppPairing()
        PushNotificationManager.shared.activateSelfHostedPush(
            importPayload: payload,
            confirmPrivateAPI: { descriptor, connect in
                pairing.prepare(payload: payload, descriptor: descriptor) { result in
                    DispatchQueue.main.async {
                        switch result {
                        case .failure:
                            showError("应用网关未通过验证。请检查域名、签名公钥和配对码有效期。", from: presenter)
                        case .success(let summary):
                            confirmPairing(descriptor, summary: summary, from: presenter) { connect() }
                        }
                    }
                }
            },
            completion: { result in
                DispatchQueue.main.async {
                    switch result {
                    case .ready(let registered):
                        onPaired?()
                        finishPairing(
                            registered, pairing: pairing,
                            officialPushURL: officialPushURL, from: presenter
                        )
                    case .denied:
                        showError("请在系统设置中允许通知后再连接自托管服务器。", from: presenter)
                    case .failed(let message):
                        showError(message, from: presenter)
                    }
                }
            }
        )
    }

    /// Selects the channel of the server just paired, so the home card shows
    /// its address without a second trip through the channel list. Nil when
    /// the configuration is not a channel the home lists (managed encrypted
    /// push).
    @discardableResult
    static func switchToPairedServer(
        _ configuration: SelfHostedPushConfiguration,
        officialPushURL: String
    ) -> String? {
        let store = DrelPushChannelStore.shared
        let channels = store.channels(officialPushURL: officialPushURL)
        guard let channel = channels.first(where: { $0.kind == .selfHosted }) else { return nil }
        // Always announced, even when the stored selection already names this
        // channel: the card may be showing another one. A relay that was
        // removed leaves its selection behind while the card falls back to the
        // official channel, and pairing it again changed nothing on the card
        // until something else refreshed it (2027-01-02).
        store.select(channel)
        return channel.name
    }

    private static func finishPairing(
        _ registered: SelfHostedPushConfiguration,
        pairing: PrivateAppPairing,
        officialPushURL: String,
        from presenter: UIViewController
    ) {
        var note = ""
        if registered.appGatewayID != nil {
            do {
                // Takes the app catalog over as well, and selects the channel.
                try pairing.activate(for: registered)
                note = "，私有推送和应用网关已启用"
            } catch {
                showError("推送已连接，应用网关未保存。请重新生成配对码再试。", from: presenter)
            }
        } else if registered.requiresPairingToken != true {
            // 一码双绑：推送配对成功即视为「绑定了这个服务」。同一台
            // 服务器的网关描述符（/api/v1/gateway）顺带入库，用户不必
            // 再到网关管理里重复导入一次。只入库不切换活动网关——
            // 避免首页应用目录突然从官方切到自建的空清单。
            importGatewayDescriptor(for: registered.serverURL)
        }
        if let name = switchToPairedServer(registered, officialPushURL: officialPushURL) {
            HUDService.shared.showSuccess(withStatus: "已切换到「\(name)」\(note)")
        }
    }

    private static func confirmPairing(
        _ descriptor: SelfHostedPushDescriptor,
        summary: String,
        from presenter: UIViewController,
        connect: @escaping () -> Void
    ) {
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
        presentWhenSettled(alert, from: presenter)
    }

    /// Presents once the scanner's pop has finished: UIKit drops a present
    /// made while a transition is still running.
    private static func presentWhenSettled(_ viewController: UIViewController, from presenter: UIViewController) {
        if let transition = presenter.transitionCoordinator {
            transition.animate(alongsideTransition: nil) { _ in
                presenter.present(viewController, animated: true)
            }
        } else {
            presenter.present(viewController, animated: true)
        }
    }

    /// 拉取 `{server}/api/v1/gateway` 描述符并存入网关注册表（不激活）。
    /// 失败不影响推送绑定结果——网关可稍后在应用中心手动导入。
    private static func importGatewayDescriptor(for serverURL: String) {
        guard let base = URL(string: serverURL) else { return }
        let descriptorURL = base.appendingPathComponent("api/v1/gateway")
        var request = URLRequest(url: descriptorURL)
        request.timeoutInterval = 10
        URLSession.shared.dataTask(with: request) { data, response, _ in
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

    private static func showError(_ message: String, from presenter: UIViewController) {
        let alert = UIAlertController(title: "未能连接", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        presentWhenSettled(alert, from: presenter)
    }
}
