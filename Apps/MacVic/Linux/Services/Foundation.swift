import VicKit
import Foundation

// The few things the shared code uses that Linux's Foundation hasn't got, by the same names.

/// Seconds, from some time or other.
func CACurrentMediaTime() -> Double {
    var t = timespec()
    clock_gettime(CLOCK_MONOTONIC, &t)
    return Double(t.tv_sec) + Double(t.tv_nsec) / 1e9
}

/// Foundation's own needs its run loop, and GLib's is what's running here: this one's on the main queue, which GLib's serves.
final class Timer: @unchecked Sendable {
    private let source = DispatchSource.makeTimerSource(queue: .main)
    static func scheduledTimer(withTimeInterval t: TimeInterval, repeats: Bool, block: @escaping @Sendable (Timer) -> Void) -> Timer {
        let r = Timer()
        r.source.schedule(deadline: .now() + t, repeating: repeats ? .milliseconds(Int(t * 1000)) : .never, leeway: .milliseconds(Int(t * 50)))
        r.source.setEventHandler { [weak r] in
            guard let r else { return }
            block(r)
            if !repeats { r.invalidate() }
        }
        r.source.resume()
        return r
    }
    func invalidate() { source.cancel() }
    deinit { source.cancel() }
}

extension NSData {
    enum CompressionAlgorithm { case lz4 }
    /// As the Mac's: so a state from one opens on the other.
    func compressed(using: CompressionAlgorithm) throws -> NSData { LZ4.compress(Data(referencing: self)) as NSData }
    func decompressed(using: CompressionAlgorithm) throws -> NSData {
        guard let d = LZ4.decompress(Data(referencing: self)) else { throw VicError("The file’s damaged.") }
        return d as NSData
    }
}

extension ProcessInfo {
    struct ActivityOptions { static let userInitiated = ActivityOptions(), userInitiatedAllowingIdleSystemSleep = ActivityOptions() }
    /// (Linux doesn't slow down what's out of sight.)
    func beginActivity(options: ActivityOptions, reason: String) -> Int { 0 }
    func endActivity(_ a: Int) {}
}

/// The user's folders, wherever they've put them (xdg-user-dirs).
extension URL {
    /// ($XDG_DATA_HOME, which is ~/.local/share.)
    static var applicationSupportDirectory: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    static var picturesDirectory: URL { FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0] }
    static var moviesDirectory: URL { FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0] }
}

/// Settings are written as they change. (Swift's own UserDefaults, on Linux, keeps them only in memory until it's told to synchronize, and doesn't say when they change.)
final class KeptDefaults: UserDefaults, @unchecked Sendable {
    @MainActor private static var waiting = false

    override func set(_ value: Any?, forKey key: String) {
        super.set(value, forKey: key)
        Task { @MainActor in
            guard !Self.waiting else { return }
            Self.waiting = true
            MainLoop.after(1) { Self.waiting = false; AppSettings.store.synchronize() }
        }
    }
}
