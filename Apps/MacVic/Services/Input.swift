import AppKit
import Carbon.HIToolbox
import VicKit
import GameController

/// How the Mac's keys become the Vic's.
enum KeyboardMode: String, CaseIterable, Identifiable {
    /// What's typed is what the Mac's keys say, whichever keys the Vic needed for it.
    case characters
    /// Each key's the one in the same place on a Vic.
    case positions
    var id: Self { self }
    var name: String { self == .characters ? "What the Mac’s keys say" : "Where they are on a Vic" }
}

/// The joystick on the keyboard.
enum JoystickKey: String, CaseIterable, Identifiable {
    case up, down, left, right, fire
    var id: Self { self }
    var name: String { rawValue.capitalized }
    static let standard: [String: UInt16] = [
        "up": UInt16(kVK_UpArrow), "down": UInt16(kVK_DownArrow), "left": UInt16(kVK_LeftArrow), "right": UInt16(kVK_RightArrow), "fire": UInt16(kVK_Space),
    ]
}

/// What the Mac's mouse is, plugged in where the joystick goes.
enum MouseMode: String, CaseIterable, Identifiable {
    case none, paddles
    var id: Self { self }
    var name: String {
        switch self {
        case .none: "Nothing"
        case .paddles: "A pair of paddles"
        }
    }
}

/// What a game controller's stick and D-pad do.
enum PadDirections: String, CaseIterable, Identifiable {
    case joystick, cursors
    var id: Self { self }
    var name: String { self == .joystick ? "The joystick" : "The cursor keys" }
}

enum PadButton: String, CaseIterable, Identifiable {
    case a, b, x, y, leftShoulder, rightShoulder, leftTrigger, rightTrigger, menu, options
    var id: Self { self }
    var name: String {
        switch self {
        case .a: "A, or Cross"
        case .b: "B, or Circle"
        case .x: "X, or Square"
        case .y: "Y, or Triangle"
        case .leftShoulder: "Left shoulder"
        case .rightShoulder: "Right shoulder"
        case .leftTrigger: "Left trigger"
        case .rightTrigger: "Right trigger"
        case .menu: "Menu"
        case .options: "Options"
        }
    }
    /// (“Fire” and the directions are the joystick's.)
    static let standard = ["a": "fire", "b": "up", "x": "space", "y": "return", "rightTrigger": "fire", "leftShoulder": "f1", "rightShoulder": "f3", "menu": "space", "options": "run/stop"]
    func isPressed(_ g: GCExtendedGamepad) -> Bool {
        switch self {
        case .a: g.buttonA.isPressed
        case .b: g.buttonB.isPressed
        case .x: g.buttonX.isPressed
        case .y: g.buttonY.isPressed
        case .leftShoulder: g.leftShoulder.isPressed
        case .rightShoulder: g.rightShoulder.isPressed
        case .leftTrigger: g.leftTrigger.isPressed
        case .rightTrigger: g.rightTrigger.isPressed
        case .menu: g.buttonMenu.isPressed
        case .options: g.buttonOptions?.isPressed == true
        }
    }
}

/// A key of the Vic's, and whether SHIFT goes with it.
struct Press: Equatable {
    var code: UInt8, shift = false
    /// By its name, with a + before those that need SHIFT.
    init?(_ name: String) {
        guard let c = Keys.code(name.hasPrefix("+") && name.count > 1 ? String(name.dropFirst()) : name) else { return nil }
        (code, shift) = (c, name.hasPrefix("+") && name.count > 1)
    }
}

enum MacKey {
    /// Keys that are the same in both modes. (A Vic has two cursor keys and four function keys, and SHIFT for the others.)
    private static let always: [Int: String] = [
        kVK_UpArrow: "+cursor down", kVK_DownArrow: "cursor down", kVK_LeftArrow: "+cursor right", kVK_RightArrow: "cursor right", kVK_Return: "return", kVK_ANSI_KeypadEnter: "return",
        kVK_Delete: "del", kVK_ForwardDelete: "+del", kVK_Home: "home", kVK_End: "+home", kVK_Escape: "run/stop", kVK_Tab: "control", kVK_Space: "space",
        kVK_PageUp: "restore", kVK_F12: "restore", kVK_F9: "£", kVK_F10: "up arrow",
        kVK_F1: "f1", kVK_F2: "+f1", kVK_F3: "f3", kVK_F4: "+f3", kVK_F5: "f5", kVK_F6: "+f5", kVK_F7: "f7", kVK_F8: "+f7",
    ]
    private static let placed: [Int: String] = [
        kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9", kVK_ANSI_0: "0",
        kVK_ANSI_Minus: "+", kVK_ANSI_Equal: "-", kVK_ANSI_Q: "q", kVK_ANSI_W: "w", kVK_ANSI_E: "e", kVK_ANSI_R: "r", kVK_ANSI_T: "t", kVK_ANSI_Y: "y", kVK_ANSI_U: "u",
        kVK_ANSI_I: "i", kVK_ANSI_O: "o", kVK_ANSI_P: "p", kVK_ANSI_LeftBracket: "@", kVK_ANSI_RightBracket: "*", kVK_ANSI_A: "a", kVK_ANSI_S: "s", kVK_ANSI_D: "d",
        kVK_ANSI_F: "f", kVK_ANSI_G: "g", kVK_ANSI_H: "h", kVK_ANSI_J: "j", kVK_ANSI_K: "k", kVK_ANSI_L: "l", kVK_ANSI_Semicolon: ":", kVK_ANSI_Quote: ";",
        kVK_ANSI_Backslash: "=", kVK_ANSI_Z: "z", kVK_ANSI_X: "x", kVK_ANSI_C: "c", kVK_ANSI_V: "v", kVK_ANSI_B: "b", kVK_ANSI_N: "n", kVK_ANSI_M: "m",
        kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/", kVK_ANSI_Grave: "left arrow", kVK_ISO_Section: "left arrow",
    ]
    static let same = coded(always), positions = coded(always.merging(placed) { a, _ in a })
    private static func coded(_ m: [Int: String]) -> [UInt16: Press] {
        Dictionary(uniqueKeysWithValues: m.compactMap { k, n in Press(n).map { (UInt16(k), $0) } })
    }

    static func name(_ code: UInt16) -> String {
        let named: [Int: String] = [
            kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_Return: "Return", kVK_Space: "Space", kVK_Tab: "Tab",
            kVK_Delete: "Delete", kVK_Escape: "Esc", kVK_Shift: "Shift", kVK_RightShift: "Right Shift", kVK_Control: "Control", kVK_Option: "Option",
            kVK_RightOption: "Right Option", kVK_ANSI_KeypadEnter: "Enter", kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "Page Up", kVK_PageDown: "Page Down",
        ]
        if let n = named[Int(code)] { return n }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let p = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "Key \(code)" }
        let data = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data
        var dead: UInt32 = 0, n = 0, chars = [UniChar](repeating: 0, count: 4)
        data.withUnsafeBytes {
            _ = UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress!, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                               OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &n, &chars)
        }
        let s = String(utf16CodeUnits: chars, count: n).uppercased()
        return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Key \(code)" : s
    }
}

/// The keyboard and the Mac's game controllers, as the Vic's keyboard and
/// whatever's in the port beside it.
@MainActor
final class InputCenter {
    static let shared = InputCenter()
    private struct Held { var code: UInt8; /// What SHIFT has to be, if it's not up to the user.
        var shift: Bool? }
    private var held: [UInt16: Held] = [:]
    private var order: [UInt16] = []
    private var modifiers: NSEvent.ModifierFlags = []
    /// Where the paddles are turned to, and the mouse's buttons.
    private var paddles = (x: UInt8(128), y: UInt8(128)), buttons: Set<Int> = []
    private weak var host: EmulatorHost?
    private(set) var controllers: [GCController] = []
    /// What's down, for the tests.
    private(set) var pressed = Keys()

    private let shift = Keys.code("shift")!, control = Keys.code("control")!, commodore = Keys.code("commodore")!

    private init() {
        for n in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { _ in MainActor.assumeIsolated { InputCenter.shared.refresh() } }
        }
        refresh()
    }

    func attach(_ h: EmulatorHost?) { host = h; update() }

    private func refresh() {
        controllers = GCController.controllers().filter { $0.extendedGamepad != nil }
        for c in controllers {
            c.extendedGamepad?.valueChangedHandler = { _, _ in MainActor.assumeIsolated { InputCenter.shared.update() } }
        }
        update()
    }

    /// What a key would press.
    private func translate(_ code: UInt16, _ characters: String?, _ plain: String?, _ m: NSEvent.ModifierFlags) -> Held? {
        let s = AppSettings.shared
        if s.keyboardJoystick, let j = JoystickKey.allCases.first(where: { s.joystickKeys[$0.rawValue] == code }) { return joystick(j.rawValue).map { Held(code: $0) } }
        // (SHIFT's left alone for those that don't need it: SHIFT and DEL is INST.)
        let place = { (k: Press) in Held(code: k.code, shift: k.shift ? true : nil) }
        if let k = MacKey.same[code] { return place(k) }
        if s.keyboardMode == .positions { return MacKey.positions[code].map(place) }
        // With CONTROL or the Commodore key it's the key that matters, not what it types.
        if !m.isDisjoint(with: [.control, .option]) { return plain?.lowercased().first.flatMap(Keys.stroke).map { Held(code: $0.code) } }
        // (Capitals are SHIFTed, which on a Vic can be pictures: CAPS LOCK oughtn't to be.)
        let typed = m.contains(.capsLock) && !m.contains(.shift) ? characters?.lowercased() : characters
        guard let c = typed?.first ?? plain?.first, let k = Keys.stroke(c) else { return MacKey.positions[code].map(place) }
        return Held(code: k.code, shift: k.shift)
    }
    /// A way, or fire.
    private func joystick(_ way: String) -> UInt8? { Keys.code("joy \(way)") }

    @discardableResult
    func keyDown(_ code: UInt16, characters: String?, plain: String?, modifiers m: NSEvent.ModifierFlags = []) -> Bool {
        if held[code] != nil { return true }
        guard let h = translate(code, characters, plain, m) else { return false }
        held[code] = h
        order.append(code)
        update()
        return true
    }
    func keyUp(_ code: UInt16) {
        held[code] = nil
        order.removeAll { $0 == code }
        update()
    }
    func flags(_ code: UInt16, _ m: NSEvent.ModifierFlags) { modifiers = m; update() }
    func releaseKeys() { held.removeAll(); order.removeAll(); modifiers = []; buttons = []; update() }

    func update() {
        var k = Keys()
        for h in held.values { k.press(h.code) }
        let s = AppSettings.shared, positions = s.keyboardMode == .positions
        // The last key typed has the say about SHIFT.
        let forced = order.reversed().lazy.compactMap { self.held[$0]?.shift }.first
        if forced ?? modifiers.contains(.shift) {
            // (Its two SHIFTs are different keys, and some games mind. The bit's which of the Mac's it was.)
            k.press(forced == nil && positions && modifiers.rawValue & 6 == 4 ? Keys.code("right shift")! : shift)
        }
        if positions, modifiers.contains(.capsLock) { k.press(shift) }
        if modifiers.contains(.control) { k.press(control) }
        if modifiers.contains(.option), !(s.keyboardJoystick && s.joystickKeys.values.contains(where: { [kVK_Option, kVK_RightOption].contains(Int($0)) })) { k.press(commodore) }
        // (It has room for one joystick, so everybody's is that one.)
        for c in controllers { if let g = c.extendedGamepad { read(g, &k) } }
        switch s.mouse {
        case .none: break
        case .paddles:
            k.setPaddles(x: paddles.x, y: paddles.y)
            if buttons.contains(0) { k.press(Keys.code("joy left")!) }
            if buttons.contains(1) { k.press(Keys.code("joy right")!) }
        }
        pressed = k
        host?.setInput(k)
    }

    // MARK: The mouse

    func mouse(_ button: Int, down: Bool) { if down { buttons.insert(button) } else { buttons.remove(button) }; update() }
    /// The paddles are wherever the pointer is, each 0 to 1. (They count down as they're turned clockwise.)
    func point(x: Double, y: Double) { paddles = (UInt8(255 * (1 - min(1, max(0, x)))), UInt8(255 * (1 - min(1, max(0, y))))); update() }

    // MARK: Controllers

    private func read(_ g: GCExtendedGamepad, _ k: inout Keys) {
        let s = AppSettings.shared, stick = g.leftThumbstick
        let on = [g.dpad.up.isPressed || stick.yAxis.value > 0.5, g.dpad.down.isPressed || stick.yAxis.value < -0.5,
                  g.dpad.left.isPressed || stick.xAxis.value < -0.5, g.dpad.right.isPressed || stick.xAxis.value > 0.5]
        let ways = ["up", "down", "left", "right"]
        func press(_ n: String) {
            if (ways + ["fire"]).contains(n) { if let c = joystick(n) { k.press(c) } } else if let p = Press(n) { k.press(p.code); if p.shift { k.press(shift) } }
        }
        let cursors = s.padDirections == .cursors
        for (o, w) in zip(on, cursors ? ["+cursor down", "cursor down", "+cursor right", "cursor right"] : ways) where o { press(w) }
        for b in PadButton.allCases where b.isPressed(g) { if let n = s.padButtons[b.rawValue] { press(n) } }
    }
}
