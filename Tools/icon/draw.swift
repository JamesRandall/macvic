// Draws the app icon's layers:  swiftc Tools/icon/draw.swift -o build/draw-icon && build/draw-icon
// With a folder, it makes a whole icon there as an .iconset too, for when actool can’t.
// (Apps/MacVic/Resources/AppIcon.icon/icon.json puts them together.)
import AppKit

let out = URL(fileURLWithPath: "Apps/MacVic/Resources/AppIcon.icon/Assets")
let size = 1024.0
var layers: [String: CGImage] = [:]
func layer(_ name: String, _ draw: (CGContext) -> Void) {
    let c = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(c)
    layers[name] = c.makeImage()!
    try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
}
func colour(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
func box(_ c: CGContext, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double, _ k: CGColor) {
    c.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil))
    c.setFillColor(k); c.fillPath()
}
func gradient(_ c: CGContext, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double, _ top: CGColor, _ bottom: CGColor) {
    c.saveGState()
    c.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)); c.clip()
    c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [top, bottom] as CFArray, locations: nil)!, start: CGPoint(x: 0, y: y + h), end: CGPoint(x: 0, y: y), options: [])
    c.restoreGState()
}

// A television, showing a white screen in a cyan border, made of pixels.
layer("screen") { c in
    gradient(c, 152, 372, 720, 540, 70, colour(0.42, 0.28, 0.19), colour(0.2, 0.12, 0.08))
    box(c, 196, 416, 632, 452, 44, colour(0.41, 0.84, 0.88))
    box(c, 252, 466, 520, 352, 0, colour(1, 1, 1))
    let ink = colour(0.18, 0.23, 0.73), p = 27.0
    // “20”, in our own characters, whose pixels are wide, and the cursor.
    let two = ["011110", "110011", "000011", "001110", "011000", "110000", "111111"], nought = ["011110", "110011", "110111", "111011", "110011", "110011", "011110"]
    for (n, g) in [two, nought].enumerated() {
        for (y, row) in g.enumerated() { for (x, b) in row.enumerated() where b == "1" { box(c, 284 + (Double(n) * 7 + Double(x)) * p, 742 - Double(y) * p * 1.05, p + 0.5, p * 1.05 + 0.5, 0, ink) } }
    }
    box(c, 668, 742 - 6 * p * 1.05, p * 3, p * 4 * 1.05, 0, ink)
}

// The keyboard: a wedge of cream with stripes, brown keys, and four orange ones for the functions.
layer("keys") { c in
    gradient(c, 84, 118, 856, 330, 48, colour(0.98, 0.96, 0.9), colour(0.82, 0.77, 0.66))
    for (i, k) in [colour(0.78, 0.2, 0.18), colour(0.89, 0.5, 0.16), colour(0.93, 0.78, 0.25), colour(0.32, 0.62, 0.3), colour(0.2, 0.45, 0.75)].enumerated() { box(c, 122, 426 - Double(i) * 7, 330, 7, 0, k) }
    box(c, 846, 410, 44, 12, 5, colour(0.95, 0.16, 0.12))
    box(c, 122, 146, 780, 238, 14, colour(0.27, 0.18, 0.13))
    let brown = (0.31, 0.2, 0.14), orange = (0.89, 0.5, 0.16)
    func key(_ x: Double, _ y: Double, _ w: Double, _ k: (Double, Double, Double) = (0.31, 0.2, 0.14)) {
        box(c, x, y - 6, w, 62, 9, colour(k.0 * 0.45, k.1 * 0.45, k.2 * 0.45))
        gradient(c, x, y, w, 58, 9, colour(min(1, k.0 * 1.3 + 0.05), min(1, k.1 * 1.3 + 0.05), min(1, k.2 * 1.3 + 0.05)), colour(k.0, k.1, k.2))
    }
    for i in 0..<8 { key(140 + Double(i) * 74, 314, 64, brown) }
    key(140, 240, 90); for i in 0..<6 { key(240 + Double(i) * 74, 240, 64) }; key(684, 240, 44)
    key(140, 166, 64); key(214, 166, 440); key(664, 166, 64)
    for y in [314.0, 240, 166] { key(760, y, 124, orange) }
}

if CommandLine.arguments.count > 1 {
    let set = URL(fileURLWithPath: CommandLine.arguments[1])
    try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
    for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
        let n = points * scale
        let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.interpolationQuality = .high
        c.scaleBy(x: Double(n) / size, y: Double(n) / size)
        // Apple's shape: 824 across, in the middle of 1024.
        let shape = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -10 * Double(n) / size), blur: 24 * Double(n) / size, color: colour(0, 0, 0, 0.35))
        c.addPath(shape); c.setFillColor(colour(0.9, 0.5, 0.2)); c.fillPath()
        c.restoreGState()
        c.saveGState()
        c.addPath(shape); c.clip()
        gradient(c, 100, 100, 824, 824, 0, colour(0.97, 0.72, 0.36), colour(0.8, 0.33, 0.16))
        c.setShadow(offset: CGSize(width: 0, height: -8 * Double(n) / size), blur: 20 * Double(n) / size, color: colour(0, 0, 0, 0.5))
        for l in ["screen", "keys"] { c.draw(layers[l]!, in: CGRect(x: 100, y: 100, width: 824, height: 824)) }
        c.restoreGState()
        try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
            .write(to: set.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
    }
}
