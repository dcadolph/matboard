import CoreGraphics
import Foundation

/// FocusArea is what a crop should show, in unit coordinates with a top-left origin.
struct FocusArea: Equatable {
    /// Subject covers everything worth showing: faces, people, pets, and other eye-catching parts.
    var subject: CGRect
    /// Keep covers what must never be cut, such as faces, when the whole subject cannot fit.
    var keep: CGRect?
}

/// CropMath places crops and fits for prepared photos. Rects use pixels with the origin at the
/// top left, the same space as CGImage cropping.
enum CropMath {
    /// CropRect returns the largest rect of the given aspect inside the image, centered on the
    /// focus subject when there is one, moved so the keep area stays whole when it fits, and kept
    /// inside the image.
    static func cropRect(imageSize: CGSize, aspect: CGFloat, focus: FocusArea?) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, aspect > 0 else {
            return CGRect(origin: .zero, size: imageSize)
        }
        var width = imageSize.width
        var height = width / aspect
        if height > imageSize.height {
            height = imageSize.height
            width = height * aspect
        }
        let center = focus.map {
            CGPoint(x: $0.subject.midX * imageSize.width, y: $0.subject.midY * imageSize.height)
        } ?? CGPoint(x: imageSize.width / 2, y: imageSize.height / 2)
        var x = center.x - width / 2
        var y = center.y - height / 2
        if let keep = focus?.keep {
            let box = CGRect(
                x: keep.minX * imageSize.width, y: keep.minY * imageSize.height,
                width: keep.width * imageSize.width, height: keep.height * imageSize.height
            )
            if box.width <= width { x = min(max(x, box.maxX - width), box.minX) }
            if box.height <= height { y = min(max(y, box.maxY - height), box.minY) }
        }
        x = min(max(x, 0), imageSize.width - width)
        y = min(max(y, 0), imageSize.height - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// FitSize returns size scaled to fit inside box with its aspect kept.
    static func fitSize(_ size: CGSize, in box: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return .zero }
        let scale = min(box.width / size.width, box.height / size.height)
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }

    /// FillSize returns size scaled to cover box with its aspect kept.
    static func fillSize(_ size: CGSize, covering box: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return .zero }
        let scale = max(box.width / size.width, box.height / size.height)
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }

    /// Centered returns a rect of size centered in a rect of the box size at the origin.
    static func centered(_ size: CGSize, in box: CGRect) -> CGRect {
        CGRect(
            x: box.midX - size.width / 2, y: box.midY - size.height / 2,
            width: size.width, height: size.height
        )
    }

    /// MatInset returns the margin a bordered mat leaves for a canvas of the given size.
    static func matInset(for size: CGSize) -> CGFloat {
        (min(size.width, size.height) * 0.06).rounded()
    }
}

/// WidgetMetrics estimates widget sizes so photos are prepared once at the right pixel size.
enum WidgetMetrics {
    /// Headroom makes prepared photos slightly larger than the widget so no device upscales.
    static let headroom: CGFloat = 1.1

    /// PointSize returns the widget size in points for a screen of the given size.
    static func pointSize(for family: Family, screen: CGSize, isPad: Bool) -> CGSize {
        if isPad {
            switch family {
            case .small: return CGSize(width: 176, height: 176)
            case .medium: return CGSize(width: 378, height: 176)
            case .large: return CGSize(width: 378, height: 378)
            case .extraLarge: return CGSize(width: 794, height: 378)
            }
        }
        let width = min(screen.width, screen.height)
        let small = (width * 0.405).rounded()
        let wide = (width * 0.865).rounded()
        switch family {
        case .small: return CGSize(width: small, height: small)
        case .medium: return CGSize(width: wide, height: small)
        case .large, .extraLarge: return CGSize(width: wide, height: (width * 0.905).rounded())
        }
    }

    /// PixelSize returns the size, in pixels, to prepare photos at.
    static func pixelSize(for family: Family, screen: CGSize, scale: CGFloat, isPad: Bool) -> CGSize {
        let points = pointSize(for: family, screen: screen, isPad: isPad)
        let factor = scale * headroom
        return CGSize(width: (points.width * factor).rounded(), height: (points.height * factor).rounded())
    }
}
