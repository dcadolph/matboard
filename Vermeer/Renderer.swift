import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import Vision

/// Renderer turns a photo into the finished image a widget shows: cropped or fitted, filtered,
/// and matted, at the widget's pixel size.
enum Renderer {
    /// Context is the Core Image context shared by every render.
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// Render returns the finished image. Focus is in unit coordinates with a top-left origin.
    static func render(_ source: CGImage, target: CGSize, look: Look, focus: CGRect?) -> UIImage {
        let photo = applyFilter(look.filter, to: source) ?? source
        let photoSize = CGSize(width: photo.width, height: photo.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let inset = look.mat.hasBorder ? CropMath.matInset(for: target) : 0
        let canvas = CGRect(origin: .zero, size: target)
        let inner = canvas.insetBy(dx: inset, dy: inset)

        if look.mat == .blurred {
            let backdrop = blurred(photo) ?? photo
            return UIGraphicsImageRenderer(size: target, format: format).image { _ in
                let cover = CropMath.fillSize(photoSize, covering: target)
                UIImage(cgImage: backdrop).draw(in: CropMath.centered(cover, in: canvas))
                let fitted = CropMath.fitSize(photoSize, in: inner.size)
                UIImage(cgImage: photo).draw(in: CropMath.centered(fitted, in: inner))
            }
        }

        switch look.fill {
        case .fill:
            let aspect = inner.width / max(inner.height, 1)
            let crop = CropMath.cropRect(imageSize: photoSize, aspect: aspect, focus: focus)
            let cropped = photo.cropping(to: crop.integral) ?? photo
            return UIGraphicsImageRenderer(size: target, format: format).image { drawing in
                matColor(look.mat).setFill()
                drawing.fill(canvas)
                UIImage(cgImage: cropped).draw(in: inner)
            }
        case .fit:
            if look.mat == .bare {
                let fitted = CropMath.fitSize(photoSize, in: target)
                return UIGraphicsImageRenderer(size: fitted, format: format).image { _ in
                    UIImage(cgImage: photo).draw(in: CGRect(origin: .zero, size: fitted))
                }
            }
            return UIGraphicsImageRenderer(size: target, format: format).image { drawing in
                matColor(look.mat).setFill()
                drawing.fill(canvas)
                let fitted = CropMath.fitSize(photoSize, in: inner.size)
                UIImage(cgImage: photo).draw(in: CropMath.centered(fitted, in: inner))
            }
        }
    }

    /// MatColor returns the fill color of a solid mat.
    private static func matColor(_ mat: Mat) -> UIColor {
        mat == .black ? UIColor(white: 0.06, alpha: 1) : UIColor(white: 0.97, alpha: 1)
    }

    /// ApplyFilter returns the filtered photo, or nil for the original or on failure.
    static func applyFilter(_ filter: PhotoFilter, to image: CGImage) -> CGImage? {
        let input = CIImage(cgImage: image)
        let output: CIImage?
        switch filter {
        case .original:
            return nil
        case .mono:
            let effect = CIFilter.photoEffectMono()
            effect.inputImage = input
            output = effect.outputImage
        case .fade:
            let effect = CIFilter.photoEffectFade()
            effect.inputImage = input
            output = effect.outputImage
        case .warm, .cool:
            let effect = CIFilter.temperatureAndTint()
            effect.inputImage = input
            effect.neutral = CIVector(x: 6500, y: 0)
            effect.targetNeutral = CIVector(x: filter == .warm ? 5200 : 7800, y: 0)
            output = effect.outputImage
        }
        guard let output else { return nil }
        return context.createCGImage(output, from: input.extent)
    }

    /// Blurred returns a soft, slightly darkened copy of the photo for the blurred mat.
    private static func blurred(_ image: CGImage) -> CGImage? {
        let input = CIImage(cgImage: image)
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = input.clampedToExtent()
        blur.radius = Float(max(input.extent.width, input.extent.height) / 12)
        let dim = CIFilter.colorControls()
        dim.inputImage = blur.outputImage
        dim.brightness = -0.04
        dim.saturation = 1.1
        guard let output = dim.outputImage?.cropped(to: input.extent) else { return nil }
        return context.createCGImage(output, from: input.extent)
    }

    /// FocusRect finds faces, or failing that the most eye-catching region, in unit coordinates
    /// with a top-left origin. It returns nil when Vision finds nothing.
    static func focusRect(in image: CGImage) -> CGRect? {
        let faces = VNDetectFaceRectanglesRequest()
        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        do {
            try handler.perform([faces, saliency])
        } catch {
            return nil
        }
        var boxes = (faces.results ?? []).map(\.boundingBox)
        if boxes.isEmpty {
            boxes = (saliency.results?.first?.salientObjects ?? []).map(\.boundingBox)
        }
        guard let first = boxes.first else { return nil }
        let union = boxes.dropFirst().reduce(first) { $0.union($1) }
        return CGRect(x: union.minX, y: 1 - union.maxY, width: union.width, height: union.height)
    }
}
