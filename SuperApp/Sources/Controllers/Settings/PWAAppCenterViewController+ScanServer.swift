import UIKit

// The channel menu's way to a new server. Kept out of the view controller
// file, which sits at its architecture-lint line baseline.
extension PWAAppCenterViewController {
    /// "扫码添加服务器" in the channel menu: pair with a Drel server by its
    /// configuration code. The pairing flow selects the new channel itself,
    /// and the store's change notification brings the card here up to date.
    func scanForServer() {
        SelfHostedPushPairing.scan(from: self, officialPushURL: officialPushURL)
    }
}
