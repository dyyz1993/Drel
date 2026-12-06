import UIKit

// MARK: - Header drag

extension DrelHostPageViewController {
    /// How far past the sheet's own top edge the header must be dragged
    /// before letting go closes the panel, and the downward release speed
    /// that closes it with a shorter drag.
    static let dismissDragDistance: CGFloat = 120
    static let dismissDragVelocity: CGFloat = 1400

    /// Drives the panel between the sheet and full detents. Tests call this
    /// directly with synthesized gesture states.
    ///
    /// A panel on the sheet waits there while the finger goes on down; past
    /// `dismissDragDistance` (or released fast enough) it is closed the same
    /// way the button closes it. A full-screen panel dragged down only comes
    /// back to the sheet, so reading fullscreen is never closed by a drag.
    func dragHeader(state: UIGestureRecognizer.State, translationY: CGFloat, velocityY: CGFloat) {
        switch state {
        case .began:
            dragOrigin = panelTopConstant
        case .changed:
            guard let dragOrigin else { return }
            setPanelTop(dragOrigin + translationY)
        case .ended:
            guard let dragOrigin else { return }
            self.dragOrigin = nil
            if dragOrigin > 1, pullsPastTheSheet(translationY: translationY, from: dragOrigin, velocityY: velocityY) {
                closePanel()
                return
            }
            let startedExpanded = dragOrigin <= 1
            let progress = sheetTopInset > 0 ? 1 - panelTopConstant / sheetTopInset : 0
            let expand: Bool
            if startedExpanded {
                expand = progress > 0.8 && velocityY <= 700
            } else {
                expand = progress >= 0.2 || velocityY < -700
            }
            settle(expanded: expand, releaseVelocityY: velocityY)
        case .cancelled, .failed:
            let startedExpanded = (dragOrigin ?? 0) <= 1
            dragOrigin = nil
            settle(expanded: startedExpanded, releaseVelocityY: 0)
        default:
            break
        }
    }

    /// The finger has gone `dismissDragDistance` past where the panel rests
    /// on the sheet, or is let go moving down at `dismissDragVelocity` once
    /// it has reached that line: a fling that ends above it only means "back
    /// to the sheet".
    private func pullsPastTheSheet(translationY: CGFloat, from origin: CGFloat, velocityY: CGFloat) -> Bool {
        let pastTheSheet = translationY - (sheetTopInset - origin)
        return pastTheSheet >= Self.dismissDragDistance
            || (pastTheSheet >= 0 && velocityY >= Self.dismissDragVelocity)
    }

    // MARK: - Lifecycle

    /// Called by the presenter once the panel is on screen; a close before
    /// that waits for it, otherwise the dismissal is dropped.
    func didPresent() {
        presentationFinished = true
        if pendingDismissal { dismissPanel() }
    }
}
