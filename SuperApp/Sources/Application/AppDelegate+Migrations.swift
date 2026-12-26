import Foundation
import WebBridgeKit

extension AppDelegate {
    /// 一次性清理：legacy 测试种子收藏指向已下线的 legacy static fixture site
    /// （9-15 容器重建后恒 502），用户设备残留的这批条目永远打不开。
    /// 按 host 精确匹配删除，其余收藏一概不动（用户手动收藏的不受影响）。
    static func cleanupDeadSeedFavorites() {
        let key = "AppDelegate_DidCleanupDeadSeedHost_v1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }

        Task { @MainActor in
            let favoriteManager = URLFavoriteManager.shared
            let allFavorites = (try? await favoriteManager.getAllFavorites()) ?? []
            var removed = 0
            for fav in allFavorites {
                guard let url = URL(string: fav.url),
                      url.host?.lowercased() == "assets.example.invalid" else { continue }
                try? await favoriteManager.deleteFavorite(url: url)
                removed += 1
            }
            WebBridgeLogger.shared.info("Dead seed favorites cleanup: removed \(removed) entries")
            UserDefaults.standard.set(true, forKey: key)
        }
    }

    /// 清掉开发期播种的 Manifest 缓存条目。
    ///
    /// Manifest 缓存是 `Library/Caches/ManifestCache/` 下的普通 plist，不是
    /// Realm：App 升级时它不会被迁移或清空。曾经装过开发版（Debug 构建会
    /// 播种八个假应用）的用户，升级到商店版后仍会在缓存里看到"俄罗斯方块"
    /// "优购商城"这些条目，而且它们的资源 URL 早已 404，点进去是空白页。
    ///
    /// 只清一次：标记写进 UserDefaults，后续启动不再重复扫描。
    static func cleanupSeededManifestCache() {
        let key = "AppDelegate_DidPurgeSeededManifestCache_v1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }

        // Synchronous on purpose: the manifest cache is a few kilobytes, and a
        // background hop can be cut short when the app is backgrounded right
        // after launch, which would leave the seeded entries on disk.
        let removed = ManifestStore.shared.purgeSeededFixtures()
        WebBridgeLogger.shared.info(
            "Seeded manifest cleanup finished: removed \(removed.count) entries"
        )
        UserDefaults.standard.set(true, forKey: key)
    }

    static func cleanupInvalidHistoryURLs() {
        let key = "AppDelegate_DidCleanupAllData_v2"
        guard !UserDefaults.standard.bool(forKey: key) else { return }

        Task { @MainActor in
            let favoriteManager = URLFavoriteManager.shared
            let allFavorites = (try? await favoriteManager.getAllFavorites()) ?? []
            for fav in allFavorites {
                if let url = URL(string: fav.url) {
                    try? await favoriteManager.deleteFavorite(url: url)
                }
            }

            let historyManager = WebPageHistoryManager.shared
            try? await historyManager.clearAllHistory()

            // 预置推荐只在测试环境（Debug）出现；发布构建新装用户的收藏夹
            // 必须从空开始，不得自动塞入任何预置条目。
            #if DEBUG
            let recommended = PresetURLCatalog.recommendedItems
            var seeded = 0
            for item in recommended {
                guard let url = URL(string: item.url) else { continue }
                if (try? await favoriteManager.findFavorite(url: url)) == nil {
                    _ = try? await favoriteManager.addFavorite(url: url, title: item.title)
                    seeded += 1
                }
            }
            WebBridgeLogger.shared.info("Data reset: cleared \(allFavorites.count) favs, seeded \(seeded) recommended")
            #endif

            UserDefaults.standard.set(true, forKey: key)
        }
    }
}
