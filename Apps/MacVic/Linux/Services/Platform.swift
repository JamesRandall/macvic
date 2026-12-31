import VicKit
import CGtk
import Foundation

/// What the shared code asks of the system it's on: here, GTK. (The Mac's is in Services/Platform.swift.)
@MainActor
enum Platform {
    /// What the user has in front of them.
    nonisolated static let computer = "computer"

    /// For `choose`: any sort of picture.
    static let pictures = ["*pictures*"]

    /// Asks for a file, and does something with it if there is one: later, as GTK's panels don't wait.
    static func choose(_ extensions: [String], _ message: String? = nil, _ then: @escaping @MainActor (URL) -> Void) {
        FileDialogs.open(kind(extensions), multiple: false, title: message) { if let u = $0.first { then(u) } }
    }
    static func chooseSeveral(_ extensions: [String], _ message: String? = nil, _ then: @escaping @MainActor ([URL]) -> Void) {
        FileDialogs.open(kind(extensions), multiple: true, title: message) { if !$0.isEmpty { then($0) } }
    }
    private static func kind(_ e: [String]) -> FileKind {
        e == pictures ? FileKind(name: "Pictures", pictures: true) : FileKind(name: "What \(App.name) opens", extensions: e)
    }
    static func save(as name: String, types: [String]? = nil, _ message: String? = nil, _ then: @escaping @MainActor (URL) -> Void) {
        FileDialogs.save(types.map { FileKind(name: "What \(App.name) makes", extensions: $0) } ?? FileKind(), suggestedName: name.replacingOccurrences(of: "/", with: "-"), title: message) { if let u = $0 { then(u) } }
    }
    static func noteRecent(_ u: URL) { if !AppSettings.isSelfTest { Launcher.noteRecent(u) } }
    static func copy(_ i: CGImage) { if let d = i.png { Clipboard.setPNG(d) } }

    static func readText(_ then: @escaping @MainActor (String) -> Void) { Clipboard.readText(then) }
    static func copy(_ s: String) { Clipboard.setText(s) }

    /// Filling so much, in grey: a byte a dot.
    static func grey(_ u: URL, width w: Int, height h: Int) -> [UInt8]? {
        guard let i = image(at: u), i.width > 0, i.height > 0 else { return nil }
        // (0xAARRGGBB.) Each dot's the average of those it covers.
        let px = i.pixels(), by = max(Double(w) / Double(i.width), Double(h) / Double(i.height))
        let left = (Double(i.width) - Double(w) / by) / 2, top = (Double(i.height) - Double(h) / by) / 2
        func span(_ n: Int, _ from: Double, _ size: Int) -> ClosedRange<Int> {
            let a = min(size - 1, max(0, Int(from + Double(n) / by))), b = min(size - 1, max(0, Int((from + Double(n + 1) / by).rounded(.up)) - 1))
            return a...max(a, b)
        }
        let across = (0..<w).map { span($0, left, i.width) }
        return (0..<h).flatMap { y in
            let down = span(y, top, i.height)
            return across.map { x in
                var sum = 0.0
                for r in down { for c in x { let p = px[r * i.width + c]; sum += 0.299 * Double(p >> 16 & 255) + 0.587 * Double(p >> 8 & 255) + 0.114 * Double(p & 255) } }
                return UInt8(min(255, sum / Double(down.count * x.count)))
            }
        }
    }

    static func image(at u: URL) -> PlatformImage? { (try? Data(contentsOf: u)).flatMap { PlatformImage(encoded: $0) } }
    static func png(_ i: PlatformImage) -> Data? { i.png }

    /// Whether it's one that comes with the app, where nothing should be written.
    static func isOurs(_ u: URL) -> Bool { u.path.hasPrefix((Files.installed ?? Files.root?.appendingPathComponent("resources") ?? Files.executable).path) }

    /// Whether Shift's down, if it's this key that's being pressed. (Here every shortcut has an action of its own, so nobody needs to know.)
    static func shifted(_ key: Int) -> Bool? { nil }

    static func open(_ u: URL) { Launcher.open(u) }
    /// Shows a file in the file manager.
    static func reveal(_ u: URL) { Launcher.reveal(u) }
    static func trash(_ u: URL) throws {
        let file = u.gFile
        defer { g_object_unref(gpointer(file)) }
        var error: UnsafeMutablePointer<GError>?
        guard g_file_trash(file, nil, &error) != 0 else {
            defer { if let error { g_error_free(error) } }
            throw VicError(error.map { String(cString: $0.pointee.message) } ?? "It couldn’t be moved to the Trash.")
        }
    }
}

/// A picture: a GDK texture. (The Mac's is an NSImage.)
final class PlatformImage: @unchecked Sendable {
    let texture: OpaquePointer
    let width: Int, height: Int

    /// Takes ownership of it.
    init(texture: OpaquePointer) {
        self.texture = texture
        width = Int(gdk_texture_get_width(texture))
        height = Int(gdk_texture_get_height(texture))
    }
    convenience init(_ i: CGImage) {
        let bytes = i.pixels.withUnsafeBytes { g_bytes_new($0.baseAddress, gsize($0.count)) }
        defer { g_bytes_unref(bytes) }
        self.init(texture: gdk_memory_texture_new(Int32(i.width), Int32(i.height), GDK_MEMORY_R8G8B8A8, bytes, gsize(i.width * 4)))
    }
    convenience init?(encoded data: Data) {
        let bytes = data.withUnsafeBytes { g_bytes_new($0.baseAddress, gsize($0.count)) }
        defer { g_bytes_unref(bytes) }
        var error: UnsafeMutablePointer<GError>?
        guard let texture = gdk_texture_new_from_bytes(bytes, &error) else {
            if let error { g_error_free(error) }
            return nil
        }
        self.init(texture: texture)
    }
    deinit {
        g_object_unref(gpointer(texture))
        if let surface { cairo_surface_destroy(surface) }
    }

    /// 0xAARRGGBB, premultiplied, as Cairo has them.
    func pixels() -> [UInt32] {
        var px = [UInt32](repeating: 0, count: width * height)
        px.withUnsafeMutableBytes { gdk_texture_download(texture, $0.baseAddress?.assumingMemoryBound(to: guchar.self), gsize(width * 4)) }
        return px
    }
    var png: Data? {
        guard let bytes = gdk_texture_save_to_png_bytes(texture) else { return nil }
        defer { g_bytes_unref(bytes) }
        var n: gsize = 0
        return g_bytes_get_data(bytes, &n).map { Data(bytes: $0, count: Int(n)) }
    }

    private var surface: OpaquePointer?
    /// For drawing with.
    @MainActor var cairoSurface: OpaquePointer? {
        if let surface { return surface }
        guard let s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, Int32(width), Int32(height)) else { return nil }
        cairo_surface_flush(s)
        gdk_texture_download(texture, cairo_image_surface_get_data(s), gsize(cairo_image_surface_get_stride(s)))
        cairo_surface_mark_dirty(s)
        surface = s
        return s
    }
}
