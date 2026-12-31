import VicKit
import Foundation
import Observation

/// What Settings remembers.
@MainActor @Observable
final class AppSettings {
    static let shared = AppSettings()
    /// Self-tests keep their settings (and files) apart from the user's.
    nonisolated static let selfTestFolder: URL? = ProcessInfo.processInfo.environment["MACVIC_SELFTEST"].map { URL(fileURLWithPath: $0) }
    nonisolated static var isSelfTest: Bool { selfTestFolder != nil }
    nonisolated(unsafe) static let store: UserDefaults = {
        #if os(Linux)
        guard isSelfTest else { return KeptDefaults(suiteName: nil)! }
        #else
        guard isSelfTest else { return .standard }
        #endif
        let d = UserDefaults(suiteName: "com.accidentalfish.macvic.selftest")!
        d.removePersistentDomain(forName: "com.accidentalfish.macvic.selftest")
        return d
    }()
    /// Application Support/MacVic.
    nonisolated static let folder: URL = {
        let base = selfTestFolder?.appendingPathComponent("Support")
            ?? URL.applicationSupportDirectory.appendingPathComponent("MacVic")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()
    nonisolated static func folder(_ name: String) -> URL {
        let u = folder.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private static func get<T>(_ key: String, _ or: T) -> T { store.object(forKey: key) as? T ?? or }
    private static func set(_ key: String, _ v: Any?) { store.set(v, forKey: key) }

    // Picture and sound
    var displayStyle = DisplayStyle(rawValue: get("displayStyle", "")) ?? .crt { didSet { Self.set("displayStyle", displayStyle.rawValue) } }
    /// The picture in shades of green, as on a monitor of the time.
    var greenScreen = get("greenScreen", false) { didSet { Self.set("greenScreen", greenScreen) } }
    var volume = get("volume", 0.7) { didSet { Self.set("volume", volume) } }
    var muted = get("muted", false) { didSet { Self.set("muted", muted) } }
    var tapeSound = get("tapeSound", true) { didSet { Self.set("tapeSound", tapeSound) } }

    // Running
    /// Tapes and discs load as fast as the Mac can manage.
    var fastLoading = get("fastLoading", true) { didSet { Self.set("fastLoading", fastLoading) } }
    var rewindEnabled = get("rewind", true) { didSet { Self.set("rewind", rewindEnabled) } }
    var pauseInBackground = get("pauseInBackground", false) { didSet { Self.set("pauseInBackground", pauseInBackground) } }
    var servesAgents = get("servesAgents", true) { didSet { Self.set("servesAgents", servesAgents) } }
    var recent: [String] = get("recent", []) { didSet { Self.set("recent", recent) } }

    // The hardware
    var ntsc = get("ntsc", false) { didSet { Self.set("ntsc", ntsc) } }
    /// Memory that's plugged in: the core's name for so much, "automatic" for what each program needs, or "blocks" for those chosen.
    var memory = get("memory", "automatic") { didSet { Self.set("memory", memory) } }
    var blocks: [Int] = get("blocks", []) { didSet { Self.set("blocks", blocks) } }
    var drive8 = get("drive8", true) { didSet { Self.set("drive8", drive8) } }
    var drive9 = get("drive9", false) { didSet { Self.set("drive9", drive9) } }
    /// The whole of a 1541, when there's a ROM for one.
    var trueDrive = get("trueDrive", true) { didSet { Self.set("trueDrive", trueDrive) } }
    var printer = get("printer", true) { didSet { Self.set("printer", printer) } }
    /// For each sort of ROM: a file in the ROMs folder, `ROMs.own` for MacVic's, or nothing for the best there is.
    var roms: [String: String] = get("roms", [:]) { didSet { Self.set("roms", roms) } }
    /// Goes up when ROMs are added or removed.
    var romsNumber = 0

    // The keyboard and joystick
    var keyboardMode = KeyboardMode(rawValue: get("keyboardMode", "")) ?? .characters { didSet { Self.set("keyboardMode", keyboardMode.rawValue) } }
    /// The keyboard's joystick keys are the joystick.
    var keyboardJoystick = get("keyboardJoystick", false) { didSet { Self.set("keyboardJoystick", keyboardJoystick) } }
    /// What the Mac's mouse is.
    var mouse = MouseMode(rawValue: get("mouse", "")) ?? .none { didSet { Self.set("mouse", mouse.rawValue) } }
    var joystickKeys: [String: UInt16] = (get("joystickKeys", [String: Int]()) as [String: Int]).mapValues { UInt16($0) }.merging(JoystickKey.standard) { a, _ in a } {
        didSet { Self.set("joystickKeys", joystickKeys.mapValues { Int($0) }) }
    }
    var padDirections = PadDirections(rawValue: get("padDirections", "")) ?? .joystick { didSet { Self.set("padDirections", padDirections.rawValue) } }
    /// What a game controller's buttons press, by the Vic's names for its keys.
    var padButtons: [String: String] = get("padButtons", PadButton.standard) { didSet { Self.set("padButtons", padButtons) } }

    func remember(_ u: URL) {
        recent = Array(([u.path] + recent.filter { $0 != u.path }).prefix(12))
    }

    // MARK: ROMs

    /// In the app, or the source tree's when run with `swift run`.
    nonisolated static func resource(_ name: String) -> URL? {
        #if os(Linux)
        Files.shared(name, source: "resources/" + name)
        #else
        if let u = Bundle.main.resourceURL?.appendingPathComponent(name), FileManager.default.fileExists(atPath: u.path) { return u }
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../resources/\(name)").standardized
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
        #endif
    }
    nonisolated static func makeVic() throws -> Vic {
        guard let f = resource("roms/vic.rom").flatMap({ try? Data(contentsOf: $0) }) else { throw VicError("The Vic’s ROMs are missing from the app: please reinstall MacVic.") }
        return try Vic(roms: f)
    }

    /// As the core's set_machine takes it.
    var machine: [String: Any] {
        ["standard": ntsc ? "NTSC" : "PAL", "memory": memory == "blocks" ? blocks.sorted() : memory as Any, "drives": [drive8, drive9], "trueDrive": trueDrive, "printer": printer, "roms": ROMs.shared.fitted.map(\.url.path)]
    }
    var options: [String: Any] {
        ["tapeSound": tapeSound, "greenScreen": greenScreen, "rewind": rewindEnabled]
    }
}

enum DisplayStyle: String, CaseIterable, Identifiable {
    case sharp, smooth, crt
    var id: Self { self }
    var name: String {
        switch self {
        case .sharp: "Sharp Pixels"
        case .smooth: "Smooth"
        case .crt: "CRT"
        }
    }
}
