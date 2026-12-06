import SwiftUI
import WebBridgeKit

/// What the「添加到应用页」card runs: the two host steps the Bridge handler
/// runs for an app page — the host's own context provider, then its
/// presenter (Drel's activation ledger). Pure: everything is injected.
enum SDKLabAddToHomeScreenDemo {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }

        init(_ message: String) {
            self.message = message
        }
    }

    struct Dependencies {
        var context: (URL, String) -> HTMLAppHomeScreenTarget?
        var present: HTMLAppHomeScreenPresenter

        @MainActor
        static var live: Dependencies {
            Dependencies(
                context: { WebBridgeHostCapabilityPolicy.homeScreenContextProvider?($0, $1) },
                present: { target in
                    guard let presenter = WebBridgeHostCapabilityPolicy.homeScreenPresenter else {
                        throw Failure("宿主未提供添加到主页实现")
                    }
                    return try await presenter(target)
                }
            )
        }
    }

    /// Registered apps the card offers, the ones not on the grid yet first,
    /// so a first tap really adds something.
    static func ordered(_ apps: [SDKLabHostContext.App], isOnGrid: (String) -> Bool) -> [SDKLabHostContext.App] {
        apps.filter { !isOnGrid($0.id) } + apps.filter { isOnGrid($0.id) }
    }

    /// The payload the Bridge handler answers with for the same app page.
    static func payload(
        reason: String, app: SDKLabHostContext.App, using dependencies: Dependencies
    ) async throws -> [String: Any] {
        guard !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Failure("Invalid parameters: reason is required")
        }
        guard let url = URL(string: app.startURL),
              let origin = HTMLAppOrigin.canonicalOrigin(forDocumentURL: url),
              let target = dependencies.context(url, origin) else {
            throw Failure("当前应用未注册，不能添加到主页")
        }
        let result = try await dependencies.present(target)
        return [
            "action": "addToHomeScreen",
            "appId": target.manifest.appID,
            "name": target.manifest.name,
            "version": target.manifest.effectiveOfflineCache.version,
            "result": result == .alreadyPresent ? "alreadyPresent" : "added"
        ]
    }
}

/// The「添加到应用页」device card.
///
/// `addToHomeScreen` adds the *current app*, and the lab page is the host's
/// own page rather than an app page: the Bridge answers「当前应用未注册，不能
/// 添加到主页」for it on every device. The card picks a registered app and
/// runs the same host steps for it, so the result in 出参 is what an app page
/// gets and the app really appears on the Drel 应用页.
struct SDKLabAddToHomeScreenCard: View {
    @ObservedObject var viewModel: SDKLabViewModel
    @State private var selectedAppID = ""

    private var candidates: [SDKLabHostContext.App] { viewModel.addToHomeScreenCandidates }

    var body: some View {
        VStack(alignment: .leading, spacing: ThemeTokens.Spacing.md) {
            // The「使用前须知」notice above says that this is the lab's demo
            // path; the card only picks the app and runs the host's own flow.
            Picker("应用", selection: $selectedAppID) {
                ForEach(candidates, id: \.id) { app in
                    Text(app.name).tag(app.id)
                }
            }
            .pickerStyle(.menu)
            .disabled(candidates.isEmpty)
            Button(action: add) {
                HStack(spacing: ThemeTokens.Spacing.xs) {
                    Image(uiImage: LucideIcon.plus.templateImage() ?? UIImage())
                    Text("添加到应用页")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(viewModel.deviceBusy || candidates.isEmpty)
            .accessibilityIdentifier("sdkLab.call")
            if candidates.isEmpty {
                Text("没有已注册的应用：先在首页添加一个应用，再回来试。")
                    .font(Font.app(ThemeTokens.Typography.metadata))
                    .foregroundColor(Color.appTextSecondary)
            }
        }
        .onAppear { selectFirstCandidate() }
        .onChange(of: candidates.map(\.id)) { _ in selectFirstCandidate() }
    }

    private func selectFirstCandidate() {
        if !candidates.contains(where: { $0.id == selectedAppID }) {
            selectedAppID = candidates.first?.id ?? ""
        }
    }

    private func add() {
        guard let app = candidates.first(where: { $0.id == selectedAppID }) else { return }
        let reason = viewModel.textParameter("reason") ?? ""
        // The 入参 is exactly what an app page sends for this call.
        let request = viewModel.parametersJSON
        viewModel.recordHostCall(action: "addToHomeScreen", request: request) {
            try await SDKLabAddToHomeScreenDemo.payload(reason: reason, app: app, using: .live)
        }
    }
}
