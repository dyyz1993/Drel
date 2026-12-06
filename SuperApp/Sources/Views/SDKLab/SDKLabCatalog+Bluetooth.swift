import Foundation

extension SDKLabCatalog {
    /// `bluetooth` reaches its handler in builds that opt in with
    /// `DREL_183_BLUETOOTH` (1.5.9 build 183 and later). It is neither a
    /// controlled action nor a media action, so `getCapabilities` does not
    /// report it: the directory has no live verdict to put in place of this
    /// one, and a wrong value here would never be corrected at runtime.
    static let bluetoothSupport: SDKLabSupport = {
        #if DREL_183_BLUETOOTH
        return .available
        #elseif DREL_V2_MANAGED_ACTIONS_ONLY
        // Managed actions without the flag: the host answers 403 first.
        return .unavailable(reason: "构建未开放")
        #else
        // No managed-action allowlist (Debug): every action reaches its handler.
        return .available
        #endif
    }()
}
