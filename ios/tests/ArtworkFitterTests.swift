import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

@main
struct ArtworkFitterTests {
    static func main() throws {
        func check(_ result: Bool, _ message: String) {
            if !result { fatalError(message) }
            print("PASS: " + message)
        }
        let portrait = ArtworkFitter.rect(width: 500, height: 1000, side: 1024)
        check(portrait == CGRect(x: 256, y: 0, width: 512, height: 1024), "Portrait fully contained")
        let landscape = ArtworkFitter.rect(width: 2000, height: 1000, side: 1024)
        check(landscape == CGRect(x: 0, y: 256, width: 1024, height: 512), "Landscape fully contained")
        check(ArtworkFitter.rect(width: 500, height: 500, side: 1024) == CGRect(x: 0, y: 0, width: 1024, height: 1024), "Square fills without distortion")
        check(ArtworkFitter.rect(width: 500, height: 1000, side: 1024, fill: true) == CGRect(x: 0, y: -512, width: 1024, height: 2048), "Backdrop covers square")
        check(ArtworkFitter.rect(width: 0, height: 100, side: 1024) == .zero, "Invalid dimensions rejected")
        let c = CGContext(data: nil, width: 40, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(red: 1, green: 0.2, blue: 0.1, alpha: 1); c.fill(CGRect(x: 0,y: 0,width: 40,height: 80))
        let bytes = NSMutableData()
        let dest = CGImageDestinationCreateWithData(bytes as CFMutableData, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, c.makeImage()!, nil)
        guard CGImageDestinationFinalize(dest) else { fatalError("Fixture encode") }
        let normalized = try ArtworkFitter.normalize(data: bytes as Data)
        let src = CGImageSourceCreateWithData(normalized as CFData, nil)!
        let decoded = CGImageSourceCreateImageAtIndex(src, 0, nil)!
        check(decoded.width == 1024 && decoded.height == 1024, "Encoded artwork is 1024 square")
        check(CGImageSourceGetType(src) as String? == UTType.jpeg.identifier, "Compact JPEG output")
        do {
            _ = try ArtworkFitter.normalize(data: Data([1,2,3]))
            fatalError("Corrupt data accepted")
        } catch { check(true, "Corrupt data rejected") }
    }
}
