#if canImport(CoreGraphics)
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension CGImage {
    /// From the core's RGBA pixels.
    public static func pixels(_ px: [UInt32], width: Int, height: Int, alpha: Bool = false) -> CGImage? {
        guard px.count >= width * height, width > 0, height > 0,
              let provider = CGDataProvider(data: px.withUnsafeBytes { Data($0) } as CFData) else { return nil }
        let a: CGImageAlphaInfo = alpha ? .last : .noneSkipLast
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: a.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    public var png: Data? {
        let d = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(d, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, self, nil)
        return CGImageDestinationFinalize(dest) ? d as Data : nil
    }
}

extension Picture {
    /// The part of it that's seen, a pixel for each pixel.
    public var image: CGImage? {
        CGImage.pixels(Array(pixels[(rows.lowerBound * Self.width)..<(rows.upperBound * Self.width)]), width: Self.width, height: rows.count)
    }

    /// Three times the size, at a television's shape.
    public var television: CGImage? {
        let (h, w) = (rows.count * 3, Int((Double(rows.count) * 3 * aspect).rounded()))
        guard let image, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                           bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        // (Whole pixels first, so that they stay crisp.)
        guard let big = CGContext(data: nil, width: Self.width * 6, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        big.interpolationQuality = .none
        big.draw(image, in: CGRect(x: 0, y: 0, width: Self.width * 6, height: h))
        c.interpolationQuality = .high
        if let b = big.makeImage() { c.draw(b, in: CGRect(x: 0, y: 0, width: w, height: h)) }
        return c.makeImage()
    }
}
#endif
