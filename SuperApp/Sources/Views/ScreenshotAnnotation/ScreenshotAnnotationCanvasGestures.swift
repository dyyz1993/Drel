import UIKit

/// Touch handling of the annotation canvas. Three recognizers share the
/// surface:
///
/// - the scroll view's pan: two fingers while a drawing tool is active, one
///   finger with the number or text tool, and never on a marker;
/// - `drawingPan`: one finger draws with a drawing tool, or drags a marker
///   with the number tool;
/// - `tap`: places a marker or a text mark, and — with *any* tool — picks a
///   marker the finger lands on, so the user goes back to editing its note
///   from wherever they are.
///
/// A touch that begins on a marker never draws.
extension ScreenshotAnnotationCanvasView: UIGestureRecognizerDelegate {

    /// The marker under a canvas point, if any: within 22 pt of its centre.
    func markerIndex(at point: CGPoint) -> Int? {
        var best: (index: Int, distance: CGFloat)?
        for marker in document.markers {
            guard let index = marker.markerIndex, let centre = marker.markerCentre else { continue }
            let distance = hypot(toScreen(centre).x - point.x, toScreen(centre).y - point.y)
            if distance <= ScreenshotAnnotationMarkers.hitRadius, distance < (best?.distance ?? .greatestFiniteMagnitude) {
                best = (index, distance)
            }
        }
        return best?.index
    }

    /// Picks a marker for its note, switching to the number tool first if
    /// another tool was active.
    func selectMarker(_ index: Int) {
        guard document.markerCentre(of: index) != nil else { return }
        if tool != .marker {
            tool = .marker
            onToolChanged?(.marker)
        }
        selectedMarkerIndex = index
        marksOverlay.setNeedsDisplay()
        onMarkerSelected?(index)
    }

    /// Numbers the next marker and puts it down at an image point; it becomes
    /// the selected one.
    @discardableResult
    func placeMarker(atImage point: CGPoint) -> Int? {
        guard document.canPlaceMarker else {
            onMarkerLimitReached?()
            return nil
        }
        guard let index = document.placeMarker(at: point) else { return nil }
        selectedMarkerIndex = index
        changed()
        onMarkerPlaced?(index)
        return index
    }

    /// Stores the note typed for a marker as it is typed.
    func setNote(_ text: String, for index: Int) {
        document.setNote(text, for: index)
    }

    /// Takes the gold ring off the selected marker (the note field closed).
    func deselectMarker() {
        selectedMarkerIndex = nil
        marksOverlay.setNeedsDisplay()
    }

    /// Scrolls so a marker sits in the part of the canvas the chrome leaves
    /// clear. Nothing else changes: the zoom stays, and a marker that can
    /// already be reached — a finger's width in from the chrome — is left
    /// where it is.
    func revealMarker(_ index: Int?, animated: Bool = true) {
        guard let index, let centre = document.markerCentre(of: index) else { return }
        // Where the marker sits in the scroll view's own coordinates.
        let point = CGPoint(x: centre.x * screenScale, y: centre.y * screenScale)
        // `clearInView` is the unobstructed region in canvas coordinates; shift
        // it by `contentOffset` to check if the marker is already inside it.
        var clearInView = bounds.inset(by: drawingMargins)
        if clearInView.width <= 0 { clearInView = CGRect(x: 0, y: clearInView.minY, width: bounds.width, height: clearInView.height) }
        if clearInView.height <= 0 { clearInView = CGRect(x: clearInView.minX, y: 0, width: clearInView.width, height: bounds.height) }
        let clearInContent = clearInView.offsetBy(dx: scrollView.contentOffset.x, dy: scrollView.contentOffset.y)
        if clearInContent.insetBy(dx: ScreenshotAnnotationMarkers.hitRadius, dy: ScreenshotAnnotationMarkers.hitRadius).contains(point) { return }
        // Centred in the clear part (`point - target == clearInView.mid`), as
        // far towards it as the scroll range allows.
        let inset = scrollView.adjustedContentInset
        let lowestX = -inset.left
        let highestX = max(lowestX, scrollView.contentSize.width - bounds.width + inset.right)
        let lowestY = -inset.top
        let highestY = max(lowestY, scrollView.contentSize.height - bounds.height + inset.bottom)
        let target = CGPoint(x: min(max(point.x - clearInView.midX, lowestX), highestX),
                             y: min(max(point.y - clearInView.midY, lowestY), highestY))
        scrollView.setContentOffset(target, animated: animated)
    }

    /// One-finger panning with the number or text tool: same as a drag, the
    /// keyboard has to go.
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        onDragBegan?()
    }

    // MARK: - Tap

    @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
        tap(atCanvas: recognizer.location(in: self))
    }


    /// A tap at a canvas point: a marker there wins; otherwise the tool in
    /// hand acts, and only on the picture itself.
    func tap(atCanvas point: CGPoint) {
        // A marker wins over the tool in hand, every time.
        if let hit = markerIndex(at: point) {
            selectMarker(hit)
            return
        }
        guard isOnPicture(point) else {
            if tool == .marker || tool == .text { onInvalidTap?() }
            return
        }
        let imagePoint = toImage(point)
        switch tool {
        case .marker:
            placeMarker(atImage: imagePoint)
        case .text:
            pendingTextPoint = imagePoint
            onTextRequested?(point)
        case .rect, .mosaic, .brush:
            break
        }
    }

    // MARK: - Pan

    @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
        let point = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            if tool == .marker, let hit = markerIndex(at: point), let centre = document.markerCentre(of: hit) {
                markerDrag = (hit, centre, .zero, false)
                return
            }
            guard tool.drags, isOnPicture(point) else { return }
            onDragBegan?()
            let imagePoint = toImage(point)
            if tool == .brush {
                draftingStroke = [imagePoint]
            } else if tool == .mosaic {
                draftingMosaic = [imagePoint]
            } else {
                drafting = CGRect(origin: imagePoint, size: .zero)
            }
        case .changed:
            if var drag = markerDrag {
                let translation = recognizer.translation(in: self)
                if !drag.moved {
                    guard hypot(translation.x, translation.y) > ScreenshotAnnotationMarkers.dragThreshold else { return }
                    drag.moved = true
                    onDragBegan?()
                }
                drag.offset = translation
                markerDrag = drag
                marksOverlay.setNeedsDisplay()
                return
            }
            if tool == .brush {
                guard draftingStroke != nil else { return }
                let imagePoint = toImage(point)
                if let last = draftingStroke?.last,
                   abs(last.x - imagePoint.x) < 0.5, abs(last.y - imagePoint.y) < 0.5 { return }
                draftingStroke?.append(imagePoint)
            } else if tool == .mosaic {
                guard var points = draftingMosaic else { return }
                let imagePoint = clampedToImage(toImage(point))
                points = ScreenshotAnnotationMosaic.densify(points + [imagePoint])
                draftingMosaic = points
            } else {
                guard let start = drafting?.origin else { return }
                drafting = CGRect(origin: start, size: .zero).union(CGRect(origin: toImage(point), size: .zero))
            }
            marksOverlay.setNeedsDisplay()
        case .ended, .cancelled:
            if let drag = markerDrag {
                if drag.moved {
                    let moved = CGPoint(x: drag.origin.x + drag.offset.x / max(screenScale, 0.0001),
                                        y: drag.origin.y + drag.offset.y / max(screenScale, 0.0001))
                    document.moveMarker(drag.index, to: clampedToImage(moved))
                    changed()
                }
                markerDrag = nil
                marksOverlay.setNeedsDisplay()
                return
            }
            // A stroke only counts when the finger lifts. One that was taken
            // over half-way — a two-finger pan that began while the first
            // finger was already drawing, or a system gesture — was not a
            // mark the user meant to make, and is dropped.
            if recognizer.state == .ended {
                if tool == .brush, let stroke = draftingStroke {
                    append(.brush(stroke, brushWidth))
                } else if tool == .mosaic, let painted = draftingMosaic {
                    append(.mosaicBrush(painted))
                } else if let rect = drafting?.standardized {
                    let screen = CGSize(width: rect.width * screenScale, height: rect.height * screenScale)
                    if screen.width >= 6, screen.height >= 6 {
                        append(.rect(rect))
                    }
                }
            }
            drafting = nil
            draftingStroke = nil
            draftingMosaic = nil
            marksOverlay.setNeedsDisplay()
        default:
            break
        }
    }

    /// Keeps a point on the picture: the painted band must not run off it.
    private func clampedToImage(_ point: CGPoint) -> CGPoint {
        guard let image else { return point }
        return CGPoint(x: min(max(point.x, 0), image.size.width), y: min(max(point.y, 0), image.size.height))
    }

    // MARK: - Recognizer arbitration

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let point = touch.location(in: self)
        let onMarker = markerIndex(at: point) != nil
        if gestureRecognizer === drawingPan {
            return (tool.drags && !onMarker) || (tool == .marker && onMarker)
        }
        if gestureRecognizer === tap {
            return tool == .text || tool == .marker || onMarker
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        otherGestureRecognizer is UIPinchGestureRecognizer
    }

    // MARK: - Text marks

    func commitText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let point = pendingTextPoint else { return }
        append(.text(trimmed, point))
        pendingTextPoint = nil
    }

    func cancelText() { pendingTextPoint = nil }
}
