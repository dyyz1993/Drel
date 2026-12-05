import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// Real pixelation of a region of the screenshot: the pixels under the mark
/// are downsampled and upscaled again, so what was there cannot be recovered
/// from the exported file. Both the canvas preview and the export go through
/// this one function so the user sees exactly what gets flattened.
enum ScreenshotAnnotationMosaic {
    /// Side of one pixelation block, in image points. Derived from the
    /// image's longest side so a block stays legible-but-opaque at any
    /// resolution, and never smaller than 6 pt so text under it is gone.
    static func blockSide(forImageSize imageSize: CGSize) -> CGFloat {
        let longest = max(imageSize.width, imageSize.height)
        guard longest > 0 else { return 8 }
        return max(6, (longest / 40).rounded())
    }

    /// The image-point rect the mosaic tile must be drawn into: the mark's
    /// rect grown to the pixel boundary it covers, so tile and pixels line up
    /// exactly and no half-pixel seam shows.
    static func coveredRect(for rect: CGRect, image: UIImage) -> CGRect {
        guard let cgImage = image.cgImage else { return rect }
        let pixelRatio = CGFloat(cgImage.width) / max(image.size.width, 1)
        guard pixelRatio > 0 else { return rect }
        let standardized = rect.standardized
        return CGRect(x: (standardized.minX * pixelRatio).rounded(.down) / pixelRatio,
                      y: (standardized.minY * pixelRatio).rounded(.down) / pixelRatio,
                      width: ((standardized.maxX * pixelRatio).rounded(.up) - (standardized.minX * pixelRatio).rounded(.down)) / pixelRatio,
                      height: ((standardized.maxY * pixelRatio).rounded(.up) - (standardized.minY * pixelRatio).rounded(.down)) / pixelRatio)
            .intersection(CGRect(origin: .zero, size: image.size))
    }

    /// Pixelates `imageRect` (image points) of `image` and returns the result
    /// in image coordinates. `nil` when the rect is empty or outside the image.
    static func render(image: UIImage, imageRect: CGRect) -> CGImage? {
        guard let cgImage = image.cgImage else { return nil }
        let rect = imageRect.standardized.intersection(CGRect(origin: .zero, size: image.size))
        guard rect.width >= 1, rect.height >= 1 else { return nil }
        // Image points -> pixels (the bitmap carries `image.scale` px per point).
        let pixelRatio = CGFloat(cgImage.width) / max(image.size.width, 1)
        // A mark's edge rarely lands on a pixel boundary. Cover every pixel
        // the rect touches (floor min, ceil max) so no hairline of the
        // original survives along the edge.
        let pixelRect = CGRect(x: (rect.minX * pixelRatio).rounded(.down),
                               y: (rect.minY * pixelRatio).rounded(.down),
                               width: max(1, (rect.maxX * pixelRatio).rounded(.up) - (rect.minX * pixelRatio).rounded(.down)),
                               height: max(1, (rect.maxY * pixelRatio).rounded(.up) - (rect.minY * pixelRatio).rounded(.down)))
        let block = max(1, blockSide(forImageSize: image.size) * pixelRatio)
        // Crop with one block of margin on every side so the blur at the
        // mark's edges averages real neighbouring pixels rather than the
        // clamped edge pixel; the margin is cropped away again at the end.
        let margin = block
        let grown = pixelRect.insetBy(dx: -margin, dy: -margin).intersection(CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        guard let cropped = cgImage.cropping(to: grown) else { return nil }
        // Pixelation alone is not a redaction: `CIPixellate` keeps each
        // block's *centre* pixel, so a 6 px block over 2 px text still shows
        // the text as crisp black-and-white blocks. Average the block first
        // (a box blur of one block side) and only then enlarge it, so what
        // survives is one flat tone per block and nothing of the original.
        let ci = CIImage(cgImage: cropped)
        let blur = CIFilter.boxBlur()
        blur.inputImage = ci.clampedToExtent()
        blur.radius = Float(block)
        guard let softened = blur.outputImage else { return cropped }
        let pixellate = CIFilter.pixellate()
        pixellate.inputImage = softened.cropped(to: ci.extent)
        pixellate.scale = Float(block)
        // Blocks line up with the mark's own origin, not the margin, so the
        // pattern does not shift with where on the screen the user dragged.
        let originX = pixelRect.minX - grown.minX, originY = pixelRect.minY - grown.minY
        pixellate.center = CGPoint(x: originX.truncatingRemainder(dividingBy: block) + block / 2,
                                   y: originY.truncatingRemainder(dividingBy: block) + block / 2)
        guard let output = pixellate.outputImage else { return cropped }
        let inner = CGRect(x: originX, y: originY, width: pixelRect.width, height: pixelRect.height)
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let result = context.createCGImage(output, from: inner) else { return cropped }
        return result
    }
}
