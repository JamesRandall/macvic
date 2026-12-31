#if os(macOS)
import AppKit
import VicKit
import UniformTypeIdentifiers

typealias PlatformImage = NSImage

/// What the shared code asks of the system it's on: here, AppKit. (Linux's is in Linux/Services/Platform.swift.)
@MainActor
enum Platform {
    /// What the user has in front of them.
    nonisolated static let computer = "Mac"

    /// For `choose`: any sort of picture.
    static let pictures = ["*pictures*"]

    /// Asks for a file, and does something with it if there is one.
    static func choose(_ extensions: [String], _ message: String? = nil, _ then: @escaping @MainActor (URL) -> Void) {
        let p = NSOpenPanel()
        p.allowedContentTypes = extensions == pictures ? [.image] : extensions.compactMap { UTType(filenameExtension: $0) }
        if let message { p.message = message }
        if p.runModal() == .OK, let u = p.url { then(u) }
    }
    static func save(as name: String, types: [String]? = nil, _ message: String? = nil, _ then: @escaping @MainActor (URL) -> Void) {
        let p = NSSavePanel()
        p.allowedContentTypes = (types ?? [(name as NSString).pathExtension]).compactMap { UTType(filenameExtension: $0) }
        if let message { p.message = message }
        p.nameFieldStringValue = name
        if p.runModal() == .OK, let u = p.url { then(u) }
    }
    static func trash(_ u: URL) throws { try FileManager.default.trashItem(at: u, resultingItemURL: nil) }
    static func noteRecent(_ u: URL) { NSDocumentController.shared.noteNewRecentDocumentURL(u) }
    static func copy(_ i: CGImage) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: i, size: .zero)])
    }

    /// What's on the clipboard, if it's text.
    static func readText(_ then: @escaping @MainActor (String) -> Void) { if let s = NSPasteboard.general.string(forType: .string) { then(s) } }
    static func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    /// Filling so much, in grey: a byte a dot.
    static func grey(_ u: URL, width w: Int, height h: Int) -> [UInt8]? {
        guard let i = NSImage(contentsOf: u)?.cgImage(forProposedRect: nil, context: nil, hints: nil), i.width > 0, i.height > 0,
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        let by = max(Double(w) / Double(i.width), Double(h) / Double(i.height)), size = CGSize(width: Double(i.width) * by, height: Double(i.height) * by)
        c.interpolationQuality = .high
        c.draw(i, in: CGRect(x: (Double(w) - size.width) / 2, y: (Double(h) - size.height) / 2, width: size.width, height: size.height))
        return c.data.map { Array(UnsafeRawBufferPointer(start: $0, count: w * h)) }
    }

    static func image(at u: URL) -> PlatformImage? { NSImage(contentsOf: u) }
    static func png(_ i: PlatformImage) -> Data? { i.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) } }

    /// Whether it's in the app itself, where nothing can be written.
    static func isOurs(_ u: URL) -> Bool { u.path.hasPrefix(Bundle.main.bundlePath) }

    /// Whether Shift's down, if it's this key that's being pressed.
    static func shifted(_ key: Int) -> Bool? {
        guard let e = NSApp.currentEvent, e.type == .keyDown, Int(e.keyCode) == key else { return nil }
        return e.modifierFlags.contains(.shift)
    }
}
#endif
