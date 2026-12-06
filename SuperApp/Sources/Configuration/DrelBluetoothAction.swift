import Foundation
import WebBridgeKit

/// `bluetooth` reaches its handler only in builds that opt in with
/// `DREL_183_BLUETOOTH` (1.5.9 build 183 and later); other builds keep
/// answering first, the same way the microphone and media-pick actions work.
enum DrelBluetoothAction {
    /// Adds `bluetooth` to the managed-action allowlist when this build ships it.
    /// The allowlist is assigned just before this runs, so this call has to
    /// stay after the assignment (`tools/verify-drel-v2-action-policy.sh`).
    static func allowlistIfEnabled() {
        #if DREL_183_BLUETOOTH
        WebBridgeHostCapabilityPolicy.nativeActionAllowlist?.insert("bluetooth")
        // Release-verification probe (grepped by the archive gate); inert without the launch argument.
        if ProcessInfo.processInfo.arguments.contains("--wbk-bluetooth-allowlist-probe") { NSLog("drel.action.bluetooth.allowlisted") }
        #endif
    }
}
