import UIKit

// MARK: - Header drag

extension DrelHostPageViewController {
    /// Drives the panel between the sheet and full detents. Tests call this
    /// directly with synthesized gesture states.
    func dragHeader(state: UIGestureRecognizer.State, translationY: CGFloat, velocityY: CGFloat) {
        switch state {
        case .began:
            dragOrigin = panelTopConstant
        case .changed:
            guard let dragOrigin else { return }
            setPanelTop(dragOrigin + translationY)
        case .ended:
            guard let dragOrigin else { return }
            let startedExpanded = dragOrigin <= 1
            let progress = sheetTopInset > 0 ? 1 - panelTopConstant / sheetTopInset : 0
            let expand: Bool
            if startedExpanded {
                expand = progress > 0.8 && velocityY <= 700
            } else {
                expand = progress >= 0.2 || velocityY < -700
            }
            self.dragOrigin = nil
            settle(expanded: expand, releaseVelocityY: velocityY)
        case .cancelled, .failed:
            let startedExpanded = (dragOrigin ?? 0) <= 1
            dragOrigin = nil
            settle(expanded: startedExpanded, releaseVelocityY: 0)
        default:
            break
        }
    }

    // MARK: - Lifecycle

    /// Called by the presenter once the panel is on screen; a close before
    /// that waits for it, otherwise the dismissal is dropped.
    func didPresent() {
        presentationFinished = true
        if pendingDismissal { dismissPanel() }
    }
}
