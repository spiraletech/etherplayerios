import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers

// Keep the entire source image visible; compensate non-square edges
// with a subdued, blurred extension of the same photograph.
enum ArtworkFitter {
    static let side = 1024
    private static let blurContext = CIContext(options: [.useSoftwareRenderer: false])

    static func rect(width: CGFloat, height: CGFloat, side: CGFloat, fill: Bool = false) -> CGRect {
        guard width.isFinite, height.isFinite, side.isFinite, width > 0, height > 0, side > 0 else { return .zero }
        let scale = fill ? max(side / width, side / height) : min(side / width, side / height)
        let w = width * scale, h = height * scale
        return CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h)
    }

    static func normalize(data: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try normalize(source: source)
    }

    static func normalize(url: URL) throws -> Data {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try normalize(source: source)
    }

    private static func normalize(source: CGImageSource) throws -> Data {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: space,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let s = CGFloat(side)
        let square = CGRect(x: 0, y: 0, width: s, height: s)
        canvas.setFillColor(red: 0.02, green: 0.02, blue: 0.02, alpha: 1)
        canvas.fill(square)
        canvas.interpolationQuality = .high
        if image.width != image.height {
            let bg = rect(width: CGFloat(image.width), height: CGFloat(image.height), side: s, fill: true)
            // Render the backdrop at the square resolution, then blur it.
            canvas.draw(image, in: bg)
            if let backing = canvas.makeImage() {
                let input = CIImage(cgImage: backing)
                let blurred = input.clampedToExtent()
                    .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 32.0])
                    .cropped(to: input.extent)
                if let soft = blurContext.createCGImage(blurred, from: input.extent) {
                    canvas.draw(soft, in: square)
                }
            }
            canvas.setFillColor(red: 0, green: 0, blue: 0, alpha: 0.32)
            canvas.fill(square)
        }
        canvas.draw(image, in: rect(width: CGFloat(image.width), height: CGFloat(image.height), side: s))
        guard let result = canvas.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, result, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return bytes as Data
    }
}
