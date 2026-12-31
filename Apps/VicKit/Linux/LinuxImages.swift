#if os(Linux)
import CZlib
import Foundation

/// A picture. Linux has no Core Graphics, so this is as much of its CGImage as
/// MacVic needs, by the same name: code for both says the same thing.
public final class CGImage: @unchecked Sendable {
    public let width: Int, height: Int
    /// RGBA, a byte each, a row after another; not premultiplied.
    public let pixels: [UInt32]
    public let hasAlpha: Bool

    public init?(width: Int, height: Int, pixels: [UInt32], hasAlpha: Bool = false) {
        guard width > 0, height > 0, pixels.count >= width * height else { return nil }
        (self.width, self.height, self.hasAlpha) = (width, height, hasAlpha)
        let n = width * height
        self.pixels = hasAlpha ? Array(pixels.prefix(n)) : pixels.prefix(n).map { $0 | 0xFF00_0000 }
    }

    /// From the core's RGBA pixels.
    public static func pixels(_ px: [UInt32], width: Int, height: Int, alpha: Bool = false) -> CGImage? {
        CGImage(width: width, height: height, pixels: px, hasAlpha: alpha)
    }

    /// So many times the size, in whole pixels.
    public static func enlarged(_ image: CGImage, by n: Int) -> CGImage? { image.scaled(width: image.width * n, height: image.height * n) }

    /// Any size, each dot the nearest.
    public func scaled(width w: Int, height h: Int) -> CGImage? {
        guard w > 0, h > 0 else { return nil }
        if w == width, h == height { return self }
        let xs = (0..<w).map { $0 * width / w }
        var out = [UInt32](repeating: 0, count: w * h)
        out.withUnsafeMutableBufferPointer { o in
            pixels.withUnsafeBufferPointer { p in
                var last = -1
                for y in 0..<h {
                    let from = y * height / h
                    if from == last {
                        for x in 0..<w { o[y * w + x] = o[(y - 1) * w + x] }
                    } else {
                        for x in 0..<w { o[y * w + x] = p[from * width + xs[x]] }
                    }
                    last = from
                }
            }
        }
        return CGImage(width: w, height: h, pixels: out, hasAlpha: hasAlpha)
    }

    public func cropping(to r: CGRect) -> CGImage? {
        let x0 = max(0, Int(r.minX)), y0 = max(0, Int(r.minY)), x1 = min(width, Int(r.maxX)), y1 = min(height, Int(r.maxY))
        guard x1 > x0, y1 > y0 else { return nil }
        var out: [UInt32] = []
        out.reserveCapacity((x1 - x0) * (y1 - y0))
        for y in y0..<y1 { out += pixels[(y * width + x0)..<(y * width + x1)] }
        return CGImage(width: x1 - x0, height: y1 - y0, pixels: out, hasAlpha: hasAlpha)
    }

    /// As a PNG file: 8 bits a channel, sRGB, each row against the one above.
    public var png: Data? {
        let channels = hasAlpha ? 4 : 3, stride = width * channels
        var raw = [UInt8](repeating: 0, count: (stride + 1) * height), above = [UInt8](repeating: 0, count: stride), row = above
        for y in 0..<height {
            for x in 0..<width {
                let p = pixels[y * width + x], o = x * channels
                row[o] = UInt8(truncatingIfNeeded: p)
                row[o + 1] = UInt8(truncatingIfNeeded: p >> 8)
                row[o + 2] = UInt8(truncatingIfNeeded: p >> 16)
                if hasAlpha { row[o + 3] = UInt8(truncatingIfNeeded: p >> 24) }
            }
            let start = y * (stride + 1)
            raw[start] = 2
            for i in 0..<stride { raw[start + 1 + i] = row[i] &- above[i] }
            swap(&row, &above)
        }
        var length = compressBound(uLong(raw.count))
        var packed = [UInt8](repeating: 0, count: Int(length))
        guard compress2(&packed, &length, raw, uLong(raw.count), 6) == Z_OK else { return nil }

        func big(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(truncatingIfNeeded: v >> 16), UInt8(truncatingIfNeeded: v >> 8), UInt8(truncatingIfNeeded: v)] }
        var d = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        func chunk(_ type: String, _ body: [UInt8]) {
            let typed = Array(type.utf8) + body
            d.append(contentsOf: big(UInt32(body.count)) + typed + big(UInt32(truncatingIfNeeded: crc32(0, typed, uInt(typed.count)))))
        }
        chunk("IHDR", big(UInt32(width)) + big(UInt32(height)) + [8, hasAlpha ? 6 : 2, 0, 0, 0])
        chunk("sRGB", [0])
        chunk("IDAT", Array(packed[0..<Int(length)]))
        chunk("IEND", [])
        return d
    }
}

extension Picture {
    /// The part of it that's seen, a pixel for each pixel.
    public var image: CGImage? {
        CGImage.pixels(Array(pixels[(rows.lowerBound * Self.width)..<(rows.upperBound * Self.width)]), width: Self.width, height: rows.count)
    }

    /// Three times the size, at a television's shape.
    public var television: CGImage? { image?.stretched(width: Int((Double(rows.count) * 3 * aspect).rounded()), height: rows.count * 3) }
}

extension CGImage {
    /// Any size, with only the edges of its pixels blended, across: so that they stay crisp and all look as wide.
    public func stretched(width w: Int, height h: Int) -> CGImage? {
        guard w > 0, h > 0 else { return nil }
        let by = Double(width) / Double(w)
        // For each place, the pixel it begins in, the next, and how much of the next there is, in 256ths.
        let places = (0..<w).map { x -> (Int, Int, UInt32) in
            let a = Double(x) * by, b = a + by, n = min(width - 1, Int(a)), edge = Double(n + 1)
            return (n, min(width - 1, n + 1), UInt32(max(0, min(1, (b - edge) / by)) * 256))
        }
        var out = [UInt32](repeating: 0, count: w * h), last = -1
        for y in 0..<h {
            let from = y * height / h
            if from == last { for x in 0..<w { out[y * w + x] = out[(y - 1) * w + x] } } else {
                for (x, (a, b, part)) in places.enumerated() {
                    let p = pixels[from * width + a], q = pixels[from * width + b]
                    var v: UInt32 = 0
                    for shift in [0, 8, 16, 24] as [UInt32] { v |= (((p >> shift & 255) * (256 - part) + (q >> shift & 255) * part) >> 8) << shift }
                    out[y * w + x] = v
                }
            }
            last = from
        }
        return CGImage(width: w, height: h, pixels: out)
    }
}
#endif
