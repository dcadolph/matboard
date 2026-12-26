import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// ImageFile encodes prepared photos for the pool: HEIC, or JPEG where HEIC cannot be written.
enum ImageFile {
    /// HEICQuality is the compression quality for HEIC files.
    static let heicQuality = 0.75
    /// JPEGQuality is the compression quality for the JPEG fallback.
    static let jpegQuality = 0.8

    /// Encoded is an encoded image and the file extension it needs.
    struct Encoded {
        /// Data is the file's contents.
        var data: Data
        /// FileExtension is "heic" or "jpg".
        var fileExtension: String
        /// Finished is false when the look's filter could not be applied, so the photo is to be drawn again.
        var finished = true
    }

    /// Encode returns the image as HEIC, falling back to JPEG, or nil when neither works.
    static func encode(_ image: CGImage, heicQuality: Double = heicQuality) -> Encoded? {
        if let data = encode(image, type: .heic, quality: heicQuality) {
            return Encoded(data: data, fileExtension: "heic")
        }
        if let data = encode(image, type: .jpeg, quality: jpegQuality) {
            return Encoded(data: data, fileExtension: "jpg")
        }
        return nil
    }

    /// Encode writes image in one format, or returns nil when the format cannot be written.
    static func encode(_ image: CGImage, type: UTType, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            return nil
        }
        let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(destination, image, options)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// Redraw returns the image drawn at size into pixels of its own, in its own colors where they can
    /// be drawn.
    static func redraw(_ image: CGImage, size: CGSize) -> CGImage? {
        var space = CGColorSpace(name: CGColorSpace.sRGB)
        if let own = image.colorSpace, own.model == .rgb, own.supportsOutput { space = own }
        let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
        guard let space, let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: alpha.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: size))
        return context.makeImage()
    }
}
