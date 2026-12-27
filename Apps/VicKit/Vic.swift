import CVic
import Foundation

public struct VicError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct Picture: Sendable {
    public static let width = Int(VIC_WIDTH), height = Int(VIC_HEIGHT)
    /// RGBA, a byte each.
    public var pixels = [UInt32](repeating: 0xFF00_0000, count: width * height)
    public var number: UInt64 = 0
    public var isNTSC = false
    /// The lines there are of it: NTSC has fewer.
    public var rows: Range<Int> { 0..<(isNTSC ? 233 : Self.height) }
    /// Its shape on a television. A pixel's a good deal wider than it's tall.
    public var aspect: Double { Double(Self.width) * (isNTSC ? 1.5 : 1.66) / Double(rows.count) }
    public init() {}
}

/// What's held down: the keyboard's eight lines of eight, the joystick and RESTORE (a bit set is a key down), then the paddles.
public struct Keys: Sendable, Equatable {
    public var rows = [UInt8](repeating: 0, count: 12) + [255, 255, 255, 255]
    public init() {}
    public init(_ codes: some Sequence<UInt8>) { for c in codes { press(c) } }
    /// A key's code is its line times 16, and its bit.
    public mutating func press(_ code: UInt8) { rows[Int(code >> 4)] |= 1 << (code & 7) }
    public func union(_ o: Keys) -> Keys { var k = self; for i in 0..<12 { k.rows[i] |= o.rows[i] }; for i in 12..<16 { k.rows[i] = min(k.rows[i], o.rows[i]) }; return k }
    /// What the VIC-I reads of a pair of paddles.
    public mutating func setPaddles(x: UInt8, y: UInt8) { rows[12] = x; rows[13] = y }

    /// Every key's name and code, as the core has them.
    public static let named: [(name: String, code: UInt8)] = ((try? Vic.command("keys")) as? [[String: Any]] ?? []).map { ($0["name"] as? String ?? "", UInt8($0["code"] as? Int ?? 0)) }
    private static let byName = Dictionary(named.map { ($0.name.lowercased(), $0.code) }, uniquingKeysWith: { a, _ in a })
    public static func code(_ name: String) -> UInt8? { byName[name.lowercased()] }

    public struct Stroke: Sendable { public let code: UInt8, shift: Bool }
    private static let characters: [Character: Stroke] = {
        let all = (32..<127).map { Character(UnicodeScalar($0)) } + ["£"]
        let l = (try? Vic.command("character", ["text": String(all)])) as? [Any] ?? []
        var d: [Character: Stroke] = [:]
        for (c, s) in zip(all, l) {
            guard let s = s as? [String: Any], let code = s["code"] as? Int else { continue }
            d[c] = Stroke(code: UInt8(code), shift: s["shift"] is Int)
        }
        return d
    }()
    /// The keys that type a character.
    public static func stroke(_ c: Character) -> Stroke? { characters[c] }
}

public struct Lights: OptionSet, Sendable, Hashable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let tape = Lights(rawValue: 1), recording = Lights(rawValue: 2), drive8 = Lights(rawValue: 4), drive9 = Lights(rawValue: 8)
    public static let writing = Lights(rawValue: 16), typing = Lights(rawValue: 32), discMotor = Lights(rawValue: 64), loading = Lights(rawValue: 128)
}

/// A VIC-20: the Rust core's session. Not thread-safe: use it from one thread at a time.
public final class Vic: @unchecked Sendable {
    public enum Stop: Int32 { case ran, frame, debugger }
    public static let thumbnailSize = (width: Int(VIC_THUMB_WIDTH), height: Int(VIC_THUMB_HEIGHT))

    private let s: OpaquePointer

    /// BASIC, the KERNAL and the characters: 20K.
    public init(roms: Data) throws {
        var error: UnsafeMutablePointer<CChar>?
        let made = roms.withUnsafeBytes { vic_new($0.bindMemory(to: UInt8.self).baseAddress, $0.count, &error) }
        guard let made else { throw VicError(Self.take(error) ?? "The Vic couldn’t start.") }
        s = made
    }

    deinit { vic_free(s) }

    private static func take(_ p: UnsafeMutablePointer<CChar>?) -> String? {
        guard let p else { return nil }
        defer { vic_string_free(p) }
        return String(cString: p)
    }

    public func run(cycles: UInt64) -> Stop { Stop(rawValue: vic_run(s, cycles)) ?? .ran }
    public var now: UInt64 { vic_now(s) }
    /// Cycles a second, and in a frame: PAL's and NTSC's are different.
    public var hz: Double { Double(vic_hz(s)) }
    public var frameCycles: UInt64 { UInt64(vic_frame_cycles(s)) }

    public func picture() -> Picture {
        var p = Picture()
        p.isNTSC = hz < 1_050_000
        if let px = vic_frame(s, &p.number) { p.pixels = Array(UnsafeBufferPointer(start: px, count: Picture.width * Picture.height)) }
        return p
    }

    public func takeAudio(_ buffer: inout [Int16]) -> Int {
        buffer.withUnsafeMutableBufferPointer { vic_audio(s, $0.baseAddress!, $0.count) }
    }
    /// How loud each voice has been since last asked, 0 to 1.
    public func levels() -> [Float] {
        var l: [Float] = [0, 0, 0, 0]
        vic_levels(s, &l)
        return l
    }

    public func input(_ k: Keys) { vic_keys(s, k.rows) }
    public var lights: Lights { Lights(rawValue: vic_lights(s)) }
    /// Goes up when a disc's written to; 2 is the cartridge.
    public func discWrites(_ drive: Int) -> UInt64 { vic_disc_writes(s, UInt32(drive)) }
    public var printed: UInt64 { vic_printed(s) }
    public var screenText: String { Self.take(vic_screen_text(s)) ?? "" }

    // MARK: Commands

    private static func command(_ s: OpaquePointer?, _ name: String, _ arguments: [String: Any]) throws -> Any {
        let json = try JSONSerialization.data(withJSONObject: arguments)
        let reply = take(vic_command(s, name, String(decoding: json, as: UTF8.self))) ?? "{}"
        let r = try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any] ?? [:]
        if let e = r["error"] as? String { throw VicError(e) }
        return r["ok"] ?? NSNull()
    }

    @discardableResult
    public func command(_ name: String, _ arguments: [String: Any] = [:]) throws -> Any { try Self.command(s, name, arguments) }
    public func object(_ name: String, _ arguments: [String: Any] = [:]) -> [String: Any] {
        (try? command(name, arguments)) as? [String: Any] ?? [:]
    }
    public func list(_ name: String, _ arguments: [String: Any] = [:]) -> [[String: Any]] {
        (try? command(name, arguments)) as? [[String: Any]] ?? []
    }
    /// The few commands that don't need a machine: "look", "new_disc", "extract", "add", "rom", "keys", "character", "colours".
    @discardableResult
    public static func command(_ name: String, _ arguments: [String: Any] = [:]) throws -> Any { try command(nil, name, arguments) }

    /// 0 to FFFF is memory as the CPU sees it; from 10000 it's all the RAM, 20000 the colours, 21000 the characters, 22000 BASIC, 24000 the KERNAL, and 30000 drive 8's own.
    public func peek(_ address: UInt32, _ count: Int) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: count)
        vic_peek(s, address, &b, count)
        return b
    }
    @discardableResult
    public func poke(_ address: UInt32, _ bytes: [UInt8]) -> Bool { vic_poke(s, address, bytes, bytes.count) }

    // MARK: States

    public func saveState() -> Data {
        var n = 0
        guard let p = vic_save_state(s, &n) else { return Data() }
        defer { vic_bytes_free(p, n) }
        return Data(bytes: p, count: n)
    }
    public func loadState(_ d: Data) throws {
        let e = d.withUnsafeBytes { vic_load_state(s, $0.bindMemory(to: UInt8.self).baseAddress!, $0.count) }
        if let e = Self.take(e) { throw VicError(e) }
    }

    public func thumbnail(_ index: Int) -> (at: UInt64, pixels: [UInt32]) {
        var p = [UInt32](repeating: 0, count: Self.thumbnailSize.width * Self.thumbnailSize.height)
        return (vic_thumbnail(s, index, &p), p)
    }
}

/// The Vic's sixteen colours.
public struct Ink: Sendable, Identifiable {
    public let id: Int, name: String, rgb: UInt32
    public static let all: [Ink] = ((try? Vic.command("colours")) as? [[String: Any]] ?? []).map {
        Ink(id: $0["number"] as? Int ?? 0, name: $0["name"] as? String ?? "", rgb: UInt32($0["rgb"] as? Int ?? 0))
    }
}
