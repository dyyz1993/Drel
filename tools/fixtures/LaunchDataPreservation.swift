import Foundation

// Built only by tools/test-launch-data-preservation.sh. The app's actual
// extensions run with no access to the caller's preferences or Realm files.
@MainActor
@main
final class AppDelegate {
    // Drain submitted operations deterministically, without sleeping or
    // assuming that two independent unstructured tasks run in FIFO order.
    private static var pending: [@MainActor () async -> Void] = []
    static func Task(_ action: @escaping @MainActor () async -> Void) {
        pending.append(action)
    }

    static func main() async {
        let legacyFlag = "AppDelegate_DidCleanupAllData_v2"
        let hostFlag = "AppDelegate_DidCleanupDeadSeedHost_v1"
        let userURLs = ["https://example.org/me", "https://assets.example.invalid.example.org/notes"]
        let deadURL = "https://assets.example.invalid/old"
        var failures = 0
        var checks = 0
        for marker: Bool? in [nil, false, true] {
            for migratedHost in [false, true] {
                for testing in [false, true] {
                    checks += 1
                    let store = LaunchStore()
                    LaunchStore.shared = store
                    store.flags[legacyFlag] = marker
                    store.flags[hostFlag] = migratedHost
                    store.urls = userURLs + [deadURL]

                    cleanupDeadSeedFavorites()
                    prepareLaunchData(isUITesting: testing)
                    while !pending.isEmpty { await pending.removeFirst()() }

                    let expected = migratedHost ? userURLs + [deadURL] : userURLs
                    if store.urls != expected || store.historyClears != 0 {
                        failures += 1
                        print("FAIL marker=\(String(describing: marker)) migratedHost=\(migratedHost) UI=\(testing) favorites=\(store.urls.count)/\(expected.count) historyClears=\(store.historyClears)")
                    }
                }
            }
        }
        print("\(checks - failures) passed, \(failures) failed")
        if failures > 0 { exit(1) }
    }
}

@MainActor
final class LaunchStore {
    static var shared = LaunchStore()
    static var standard: LaunchStore { shared }
    var flags: [String: Bool] = [:]
    var urls: [String] = []
    var historyClears = 0

    func bool(forKey key: String) -> Bool { flags[key] ?? false }
    func set(_ value: Bool, forKey key: String) { flags[key] = value }

    struct Favorite { let url: String }
    func getAllFavorites() async throws -> [Favorite] { urls.map(Favorite.init) }
    func deleteFavorite(url: URL) async throws { urls.removeAll { $0 == url.absoluteString } }
    func clearAllHistory() async throws { historyClears += 1 }
    func purgeSeededFixtures() -> [String] { [] }
    func info(_ message: String) {}
}

typealias UserDefaults = LaunchStore
typealias URLFavoriteManager = LaunchStore
typealias WebPageHistoryManager = LaunchStore
typealias ManifestStore = LaunchStore
typealias WebBridgeLogger = LaunchStore
