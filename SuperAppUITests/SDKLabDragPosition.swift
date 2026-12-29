import Foundation

enum SDKLabDragPosition {
    /// Try the preferred starting point first, then avoid web views and their eight-point margins.
    static func startY(in screen: CGRect, avoiding frames: [CGRect], tooLow: Bool) -> CGFloat {
        let shares: [CGFloat] = tooLow ? [0.8, 0.7, 0.6, 0.9] : [0.2, 0.3, 0.4, 0.12]
        for share in shares {
            let y = screen.minY + share * screen.height
            let covered = frames.contains { frame in
                let top = frame.minY - 8
                let bottom = frame.maxY + 8
                return top <= y && y <= bottom
            }
            if !covered { return y }
        }
        // If every candidate is covered, preserve the original drag distance and direction.
        return screen.minY + shares[0] * screen.height
    }
}
