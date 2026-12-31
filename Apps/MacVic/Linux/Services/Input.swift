import VicKit
import CGtk
import CSDL3
import Foundation
import Observation

/// The keyboard and the computer's game controllers (through SDL), as the
/// Vic's keyboard and whatever's in the port beside it.
@MainActor @Observable
final class InputCenter {
    static let shared = InputCenter()
    struct Modifiers: OptionSet {
        let rawValue: Int
        static let shift = Modifiers(rawValue: 1), control = Modifiers(rawValue: 2), rightShift = Modifiers(rawValue: 4), commodore = Modifiers(rawValue: 8), capsLock = Modifiers(rawValue: 16)
    }
    private struct Held { var code: UInt8; /// What SHIFT has to be, if it's not up to the user.
        var shift: Bool? }
    @ObservationIgnored private var held: [UInt16: Held] = [:]
    @ObservationIgnored private var order: [UInt16] = []
    @ObservationIgnored private var modifiers: Modifiers = []
    /// Where the paddles are turned to, and the mouse's buttons.
    @ObservationIgnored private var paddles = (x: UInt8(128), y: UInt8(128))
    @ObservationIgnored private var buttons: Set<Int> = []
    @ObservationIgnored private weak var host: EmulatorHost?
    @ObservationIgnored private var pads: [(id: SDL_JoystickID, pad: OpaquePointer)] = []
    /// What the controllers call themselves.
    private(set) var names: [String] = []
    /// What's down, for the tests.
    @ObservationIgnored private(set) var pressed = Keys()

    @ObservationIgnored private let shift = Keys.code("shift")!
    @ObservationIgnored private let control = Keys.code("control")!
    @ObservationIgnored private let commodore = Keys.code("commodore")!

    private init() {
        guard SDL.controllers else { return }
        // SDL's events, looked for often enough for a controller.
        g_timeout_add(8, { _ in MainActor.assumeIsolated { InputCenter.shared.look() }; return 1 }, nil)
    }

    private func look() {
        var e = SDL_Event(), changed = false
        while SDL_PollEvent(&e) {
            switch SDL_EventType(rawValue: e.type) {
            case SDL_EVENT_GAMEPAD_ADDED:
                if let p = SDL_OpenGamepad(e.gdevice.which) { pads.append((e.gdevice.which, p)) }
                refresh()
            case SDL_EVENT_GAMEPAD_REMOVED:
                if let i = pads.firstIndex(where: { $0.id == e.gdevice.which }) { SDL_CloseGamepad(pads.remove(at: i).pad) }
                refresh()
            case SDL_EVENT_GAMEPAD_AXIS_MOTION, SDL_EVENT_GAMEPAD_BUTTON_DOWN, SDL_EVENT_GAMEPAD_BUTTON_UP: changed = true
            default: break
            }
        }
        if changed { update() }
    }
    private func refresh() {
        names = pads.map { SDL_GetGamepadName($0.pad).map { String(cString: $0) } ?? "Controller" }
        update()
    }

    func attach(_ h: EmulatorHost?) { host = h; update() }

    // MARK: The keyboard

    /// What a key would press.
    private func translate(_ code: UInt16, _ characters: String?, _ plain: String?, _ m: Modifiers) -> Held? {
        let s = AppSettings.shared
        if s.keyboardJoystick, let j = JoystickKey.allCases.first(where: { s.joystickKeys[$0.rawValue] == code }) { return joystick(j.rawValue).map { Held(code: $0) } }
        // (SHIFT's left alone for those that don't need it: SHIFT and DEL is INST.)
        let place = { (k: Press) in Held(code: k.code, shift: k.shift ? true : nil) }
        if let k = MacKey.same[code] { return place(k) }
        if s.keyboardMode == .positions { return MacKey.positions[code].map(place) }
        // With CTRL or the Commodore key it's the key that matters, not what it types.
        if !m.isDisjoint(with: [.control, .commodore]) { return plain?.lowercased().first.flatMap(Keys.stroke).map { Held(code: $0.code) } }
        // (Capitals are SHIFTed, which on a Vic can be pictures: Caps Lock oughtn't to be.)
        let typed = m.contains(.capsLock) && !m.contains(.shift) ? characters?.lowercased() : characters
        guard let c = typed?.first ?? plain?.first, let k = Keys.stroke(c) else { return MacKey.positions[code].map(place) }
        return Held(code: k.code, shift: k.shift)
    }
    /// A way, or fire.
    private func joystick(_ way: String) -> UInt8? { Keys.code("joy \(way)") }

    @discardableResult
    func keyDown(_ code: UInt16, characters: String?, plain: String?, modifiers m: Modifiers = []) -> Bool {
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
    /// The app's own shortcuts are left Alt's, and never reach the Vic.
    private func isShortcut(_ s: GdkModifierType) -> Bool {
        s.rawValue & GDK_SUPER_MASK.rawValue != 0 || s.rawValue & GDK_ALT_MASK.rawValue != 0 && !modifiers.contains(.commodore) && held[UInt16(kVK_RightOption)] == nil
    }
    /// A key as GTK has it. Says whether it was the Vic's.
    func press(value: UInt32, hardware: UInt32, state: GdkModifierType) -> Bool {
        guard let code = PCKeys.macCode(hardware) else { return false }
        if state.rawValue & GDK_LOCK_MASK.rawValue != 0 { modifiers.insert(.capsLock) } else { modifiers.remove(.capsLock) }
        switch Int(code) {
        case kVK_Shift: set(.shift, true); return true
        case kVK_RightShift: set(.rightShift, true); return true
        case kVK_Control: set(.control, true); return true
        case kVK_CapsLock: update(); return true
        case kVK_RightControl:
            if !keyDown(code, characters: nil, plain: nil) { set(.commodore, true) }
            return true
        case kVK_RightOption:
            // The joystick's, or the Commodore key; unless it's AltGr, for another symbol on a key.
            if keyDown(code, characters: nil, plain: nil) { return true }
            guard value == UInt32(GDK_KEY_Alt_R) else { return false }
            set(.commodore, true)
            return true
        case kVK_Option, kVK_Command, kVK_RightCommand: return false
        default: break
        }
        if isShortcut(state) { return false }
        // (Should one have come up where it wasn't heard.)
        if state.rawValue & GDK_SHIFT_MASK.rawValue == 0 { modifiers.subtract([.shift, .rightShift]) } else if modifiers.isDisjoint(with: [.shift, .rightShift]) { modifiers.insert(.shift) }
        if state.rawValue & GDK_CONTROL_MASK.rawValue == 0 { modifiers.remove(.control) }
        var m = modifiers
        if m.contains(.rightShift) { m.insert(.shift) }
        return keyDown(code, characters: Self.character(value), plain: PCKeys.plain(hardware), modifiers: m)
    }
    func release(hardware: UInt32) {
        guard let code = PCKeys.macCode(hardware) else { return }
        switch Int(code) {
        case kVK_Shift: set(.shift, false)
        case kVK_RightShift: set(.rightShift, false)
        case kVK_Control: set(.control, false)
        case kVK_RightControl, kVK_RightOption: set(.commodore, false); keyUp(code)
        default: keyUp(code)
        }
    }
    static func character(_ value: UInt32) -> String? {
        UnicodeScalar(gdk_keyval_to_unicode(value)).flatMap { $0.value >= 32 ? String(Character($0)) : nil }
    }
    private func set(_ m: Modifiers, _ on: Bool) {
        if on { modifiers.insert(m) } else { modifiers.remove(m) }
        update()
    }
    func releaseKeys() { held.removeAll(); order.removeAll(); modifiers = []; buttons = []; update() }

    // MARK: All of it

    func update() {
        var k = Keys()
        for h in held.values { k.press(h.code) }
        let s = AppSettings.shared, positions = s.keyboardMode == .positions
        // The last key typed has the say about SHIFT.
        let forced = order.reversed().lazy.compactMap { self.held[$0]?.shift }.first
        if forced ?? !modifiers.isDisjoint(with: [.shift, .rightShift]) {
            // (Its two SHIFTs are different keys, and some games mind.)
            k.press(forced == nil && positions && modifiers.contains(.rightShift) && !modifiers.contains(.shift) ? Keys.code("right shift")! : shift)
        }
        if positions, modifiers.contains(.capsLock) { k.press(shift) }
        if modifiers.contains(.control) { k.press(control) }
        if modifiers.contains(.commodore) { k.press(commodore) }
        // (It has room for one joystick, so everybody's is that one.)
        for c in pads { read(c.pad, &k) }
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

    private func axis(_ p: OpaquePointer, _ a: SDL_GamepadAxis) -> Double { Double(SDL_GetGamepadAxis(p, a)) / 32767 }
    private func read(_ p: OpaquePointer, _ k: inout Keys) {
        let s = AppSettings.shared, x = axis(p, SDL_GAMEPAD_AXIS_LEFTX), y = axis(p, SDL_GAMEPAD_AXIS_LEFTY)
        let on = [SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_DPAD_UP) || y < -0.5, SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_DPAD_DOWN) || y > 0.5,
                  SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_DPAD_LEFT) || x < -0.5, SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_DPAD_RIGHT) || x > 0.5]
        let ways = ["up", "down", "left", "right"]
        func press(_ n: String) {
            if (ways + ["fire"]).contains(n) { if let c = joystick(n) { k.press(c) } } else if let p = Press(n) { k.press(p.code); if p.shift { k.press(shift) } }
        }
        let cursors = s.padDirections == .cursors
        for (o, w) in zip(on, cursors ? ["+cursor down", "cursor down", "+cursor right", "cursor right"] : ways) where o { press(w) }
        for b in PadButton.allCases where b.isPressed(p) { if let n = s.padButtons[b.rawValue] { press(n) } }
    }
}

extension PadButton {
    /// By where they are, and not what they're called.
    func isPressed(_ p: OpaquePointer) -> Bool {
        switch self {
        case .a: SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_SOUTH)
        case .b: SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_EAST)
        case .x: SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_WEST)
        case .y: SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_NORTH)
        case .leftShoulder: SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_LEFT_SHOULDER)
        case .rightShoulder: SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER)
        case .leftTrigger: SDL_GetGamepadAxis(p, SDL_GAMEPAD_AXIS_LEFT_TRIGGER) > 8000
        case .rightTrigger: SDL_GetGamepadAxis(p, SDL_GAMEPAD_AXIS_RIGHT_TRIGGER) > 8000
        case .menu: SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_START)
        case .options: SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_BACK)
        }
    }
}

extension PCKeys {
    /// What a key types by itself.
    @MainActor static func plain(_ hardware: UInt32) -> String? {
        var v: guint = 0
        guard gdk_display_translate_key(gdk_display_get_default(), hardware, GdkModifierType(rawValue: 0), 0, &v, nil, nil, nil) != 0 else { return nil }
        return InputCenter.character(v)
    }
}
