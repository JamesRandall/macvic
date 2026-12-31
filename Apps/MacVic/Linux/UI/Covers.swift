import VicKit
import CGtk
import Foundation

/// A game's cover: its picture, or one drawn for it.
@MainActor
final class Cover: Widget {
    enum What {
        case drawn(title: String, detail: String, hue: Double), picture(PlatformImage)
        @MainActor static func of(_ g: Game) -> What {
            if let i = GameLibrary.shared.cover(g) { return .picture(i) }
            if let c = g.classic { return of(c) }
            return .drawn(title: g.title, detail: g.kindName, hue: Double(abs(g.title.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) % 997 })) / 997)
        }
        static func of(_ c: Classic) -> What { .drawn(title: c.title, detail: "\(c.publisher) · \(c.year)", hue: c.hue) }
    }

    /// So wide, and a quarter as tall again: a cassette's inlay.
    init(_ what: What, size: Int32, badge: String? = nil, dim: Bool = false) {
        let d = DrawingArea(width: size, height: size * 5 / 4) { c, w, h in
            c.roundedRectangle(0, 0, w, h, radius: 9)
            c.clip()
            Self.draw(c, what, w, h)
            if dim { c.color(0.5, 0.5, 0.5, 0.45); c.rectangle(0, 0, w, h); c.fill() }
            if let badge {
                c.accent()
                c.circle(w - 20, 20, radius: 12)
                c.fill()
                c.color(1, 1, 1)
                let m = c.measure(badge, font: "Sans Bold 12px")
                c.text(badge, x: w - 20 - m.width / 2, y: 20 - m.height / 2, font: "Sans Bold 12px")
            }
        }
        super.init(d.widget)
        align(horizontal: GTK_ALIGN_CENTER, vertical: GTK_ALIGN_START)
    }

    static func draw(_ c: Cairo, _ what: What, _ w: Double, _ h: Double) {
        switch what {
        case .picture(let i):
            // (Filling it.)
            let by = max(w / Double(i.width), h / Double(i.height)), pw = Double(i.width) * by, ph = Double(i.height) * by
            c.image(i, x: (w - pw) / 2, y: (h - ph) / 2, width: pw, height: ph)
        case .drawn(let title, let detail, let hue):
            c.rectangle(0, 0, w, h)
            c.shade((w, 0), (0, h), [(Paint(hue: hue, saturation: 0.7, brightness: 0.55), 1), (Paint(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.85, brightness: 0.16), 1)])
            // A creature in big pixels, the same on both sides, and always the same for the same title.
            var seed = title.utf8.reduce(UInt64(hue * 9973) &+ 17) { $0 &* 31 &+ UInt64($1) }
            func next() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 40) / Double(1 << 24) }
            let p = w / 16
            c.color(1, 1, 1, 0.025)
            for y in stride(from: 0.0, to: h, by: p * 2) { c.rectangle(0, y, w, p); c.fill() }
            for y in 0..<9 {
                for x in 0..<5 where next() < 0.72 - Double(x) * 0.07 - abs(Double(y) - 4) * 0.05 {
                    let bright = next()
                    c.paint(Paint(hue: (hue + (bright > 0.75 ? 0.12 : 0)).truncatingRemainder(dividingBy: 1), saturation: 0.3 + bright * 0.4, brightness: 1), 0.3 + bright * 0.4)
                    for column in [8 + x, 7 - x] { c.rectangle(Double(column) * p, Double(y + 2) * p, p + 0.3, p + 0.3); c.fill() }
                }
            }
            let edge = w * 0.08, small = w > 100 ? c.measure(detail, font: "Sans \(Int(w * 0.055))px").height + 2 : 0
            // As big as leaves it room.
            var px = Int(w * 0.115), lines = [title]
            while true {
                lines = wrap(c, title, "Sans Heavy \(px)px", w - edge * 2)
                if px <= Int(w * 0.07) || lines.count <= 4 && lines.allSatisfy({ c.measure($0, font: "Sans Heavy \(px)px").width <= w - edge * 2 }) { break }
                px -= 1
            }
            let each = c.measure("Ag", font: "Sans Heavy \(px)px").height
            var y = h - edge - small - each * Double(lines.count)
            for l in lines {
                c.color(0, 0, 0, 0.4); c.text(l, x: edge + 1, y: y + 1, font: "Sans Heavy \(px)px", width: w - edge * 2)
                c.color(1, 1, 1); c.text(l, x: edge, y: y, font: "Sans Heavy \(px)px", width: w - edge * 2)
                y += each
            }
            if small > 0 { c.color(1, 1, 1, 0.7); c.text(detail, x: edge, y: h - edge - small + 2, font: "Sans \(Int(w * 0.055))px", width: w - edge * 2) }
        }
    }
    private static func wrap(_ c: Cairo, _ s: String, _ font: String, _ w: Double) -> [String] {
        var lines: [String] = [], line = ""
        for word in s.split(separator: " ") {
            let longer = line.isEmpty ? String(word) : line + " " + word
            if !line.isEmpty, c.measure(longer, font: font).width > w { lines.append(line); line = String(word) } else { line = longer }
        }
        return lines + [line]
    }
}
