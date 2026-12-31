#if canImport(CoreGraphics)
import CoreGraphics
import CoreText
#endif
import Foundation

/// How a job's put on paper.
public struct PrintSettings: Codable, Sendable, Hashable {
    public enum Paper: String, Codable, Sendable, CaseIterable {
        case a4, letter, fanfold

        public var displayName: String {
            switch self {
            case .a4: "A4"
            case .letter: "US Letter"
            case .fanfold: "Fanfold (11 × 9.5 in)"
            }
        }

        /// Points.
        public var size: CGSize {
            switch self {
            case .a4: CGSize(width: 595.28, height: 841.89)
            case .letter: CGSize(width: 612, height: 792)
            case .fanfold: CGSize(width: 684, height: 792)
            }
        }
    }

    public enum Style: String, Codable, Sendable, CaseIterable {
        /// Crisp type.
        case clean
        /// Dots, as a dot-matrix printer makes them (in the Vic’s own
        /// characters: not a reproduction of any printer's font).
        case dotMatrix

        public var displayName: String {
            switch self {
            case .clean: "Clean"
            case .dotMatrix: "Dot Matrix"
            }
        }
    }

    public var paper = Paper.a4
    public var style = Style.dotMatrix

    public init() {}
}

/// A job laid out on pages: 10 characters an inch, 6 lines an inch, 66 lines a page (11 inches, on any paper), as a
/// printer would. It's given UTF-8, as the core makes it of what the Vic sent.
public struct Printout: Sendable {
    public struct Character: Sendable, Equatable { public var code: UInt32 }

    /// Each page's lines; each line's characters by column (nil: nothing printed there).
    public private(set) var pages: [[[Character?]]] = []
    public let settings: PrintSettings

    public static let linesPerPage = 66
    /// Characters and lines an inch.
    static let pitch = 10.0, lineSpacing = 6.0

    public init(_ bytes: [UInt8], settings: PrintSettings = PrintSettings()) {
        self.settings = settings
        var page: [[Character?]] = [], line: [Character?] = []
        func newLine() {
            page.append(line)
            line = []
            if page.count >= Self.linesPerPage { pages.append(page); page = [] }
        }
        for c in String(decoding: bytes, as: UTF8.self).unicodeScalars {
            switch c.value {
            case 10: newLine()
            case 0..<32: break
            default:
                // (Too long a line goes on to the next, as on the printer.)
                if line.count >= 80 { newLine() }
                line.append(Character(code: c.value))
            }
        }
        if !line.isEmpty { page.append(line) }
        if !page.isEmpty || pages.isEmpty { pages.append(page) }
    }

    public var pageCount: Int { pages.count }

    /// The page's text, for search and checks.
    public func text(page: Int) -> String {
        pages[page].map { line in
            String(line.map { $0.map { Swift.Character(UnicodeScalar($0.code) ?? " ") } ?? " " }).replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        }.joined(separator: "\n")
    }

    // MARK: Drawing (Core Graphics; on Linux, Cairo: see Printout+Cairo.swift)

    #if canImport(CoreGraphics)

    /// Draws page `index` into `context`, whose origin is the page's
    /// bottom-left and whose size is the paper's (in points). `font` is the
    /// 8×8 character set, by the characters' Unicode, for dot matrix.
    public func draw(page index: Int, in context: CGContext, font: [UInt32: [UInt8]]) {
        let size = settings.paper.size
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        let charWidth = 72 / Self.pitch
        let lineHeight = 72 / Self.lineSpacing
        // Centre 8 inches of text across the paper; a third of an inch down.
        let left = max(18, (size.width - 80 * charWidth) / 2)
        let top = size.height - 24
        let ink = CGColor(red: 0.12, green: 0.12, blue: 0.16, alpha: 1)
        context.setFillColor(ink)
        context.setStrokeColor(ink)
        let ctFont = CTFontCreateWithName("Courier" as CFString, charWidth / 0.6, nil)
        for (row, line) in pages[index].enumerated() {
            let baseline = top - Double(row + 1) * lineHeight + lineHeight * 0.25
            // The line as text: what's seen in the clean style, and under the
            // dots (invisibly) in the dot-matrix one, so a PDF can be
            // searched and copied from either way.
            let fitting = Int((size.width - 8 - left) / charWidth)
            drawText(Array(line.prefix(fitting)), font: ctFont, at: CGPoint(x: left, y: baseline),
                     visible: settings.style == .clean, ink: ink, in: context)
            for (column, item) in line.enumerated() {
                guard let item else { continue }
                let x = left + Double(column) * charWidth
                guard x < size.width - 8 else { break }
                switch settings.style {
                case .clean:
                    break
                case .dotMatrix:
                    drawDots(item.code, font: font, origin: CGPoint(x: x, y: baseline), width: charWidth,
                             height: lineHeight * 0.75, in: context)
                }
            }
        }
        if settings.paper == .fanfold {
            // The tractor holes down each side.
            context.setFillColor(CGColor(gray: 0.85, alpha: 1))
            var y = 9.0
            while y < size.height {
                for x in [9.0, size.width - 9] {
                    context.fillEllipse(in: CGRect(x: x - 3, y: y - 3, width: 6, height: 6))
                }
                y += 36
            }
        }
    }

    private func drawText(_ line: [Character?], font: CTFont, at point: CGPoint, visible: Bool,
                          ink: CGColor, in context: CGContext) {
        guard line.contains(where: { $0 != nil && $0?.code != 0x20 }) else { return }
        let text = NSMutableAttributedString()
        for item in line {
            let code = item?.code ?? 0x20
            let scalar = UnicodeScalar(code) ?? " "
            text.append(NSAttributedString(string: String(scalar), attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink,
            ]))
        }
        let ctLine = CTLineCreateWithAttributedString(text)
        context.saveGState()
        context.setTextDrawingMode(visible ? .fill : .invisible)
        context.textPosition = point
        CTLineDraw(ctLine, context)
        context.restoreGState()
    }

    private func drawDots(_ code: UInt32, font: [UInt32: [UInt8]], origin: CGPoint, width: Double, height: Double,
                          in context: CGContext) {
        guard let shape = font[code] else { return }
        let dotX = width / 8, dotY = height / 8
        let radius = min(dotX, dotY) * 0.5
        for row in 0..<8 {
            let bits = shape[row]
            guard bits != 0 else { continue }
            for bit in 0..<8 where bits & (0x80 >> bit) != 0 {
                let cx = origin.x + (Double(bit) + 0.5) * dotX
                let cy = origin.y + (Double(7 - row) + 0.5) * dotY - dotY
                context.fillEllipse(in: CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2))
            }
        }
    }

    /// The whole printout as a PDF.
    public func pdf(font: [UInt32: [UInt8]], title: String) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: settings.paper.size)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box,
                                      [kCGPDFContextTitle: title, kCGPDFContextCreator: "MacVic"] as CFDictionary) else {
            return Data()
        }
        for index in pages.indices {
            context.beginPDFPage(nil)
            draw(page: index, in: context, font: font)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    /// A page as an image, `scale` pixels per point.
    public func image(page index: Int, scale: Double, font: [UInt32: [UInt8]]) -> CGImage? {
        let size = settings.paper.size
        let width = Int(size.width * scale), height = Int(size.height * scale)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        draw(page: index, in: context, font: font)
        return context.makeImage()
    }
    #endif
}
