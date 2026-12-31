import CGtk
import Foundation

// The Mac's names for its keys (Carbon's), which are what settings keep: so that what the shared code says about keys goes for both.

let kVK_ANSI_A = 0, kVK_ANSI_S = 1, kVK_ANSI_D = 2, kVK_ANSI_F = 3, kVK_ANSI_H = 4, kVK_ANSI_G = 5, kVK_ANSI_Z = 6, kVK_ANSI_X = 7, kVK_ANSI_C = 8
let kVK_ANSI_V = 9, kVK_ISO_Section = 10, kVK_ANSI_B = 11, kVK_ANSI_Q = 12, kVK_ANSI_W = 13, kVK_ANSI_E = 14, kVK_ANSI_R = 15, kVK_ANSI_Y = 16
let kVK_ANSI_T = 17, kVK_ANSI_1 = 18, kVK_ANSI_2 = 19, kVK_ANSI_3 = 20, kVK_ANSI_4 = 21, kVK_ANSI_6 = 22, kVK_ANSI_5 = 23, kVK_ANSI_Equal = 24
let kVK_ANSI_9 = 25, kVK_ANSI_7 = 26, kVK_ANSI_Minus = 27, kVK_ANSI_8 = 28, kVK_ANSI_0 = 29, kVK_ANSI_RightBracket = 30, kVK_ANSI_O = 31
let kVK_ANSI_U = 32, kVK_ANSI_LeftBracket = 33, kVK_ANSI_I = 34, kVK_ANSI_P = 35, kVK_Return = 36, kVK_ANSI_L = 37, kVK_ANSI_J = 38
let kVK_ANSI_Quote = 39, kVK_ANSI_K = 40, kVK_ANSI_Semicolon = 41, kVK_ANSI_Backslash = 42, kVK_ANSI_Comma = 43, kVK_ANSI_Slash = 44, kVK_ANSI_N = 45
let kVK_ANSI_M = 46, kVK_ANSI_Period = 47, kVK_Tab = 48, kVK_Space = 49, kVK_ANSI_Grave = 50, kVK_Delete = 51, kVK_Escape = 53, kVK_RightCommand = 54
let kVK_Command = 55, kVK_Shift = 56, kVK_CapsLock = 57, kVK_Option = 58, kVK_Control = 59, kVK_RightShift = 60, kVK_RightOption = 61
let kVK_RightControl = 62, kVK_F17 = 64, kVK_ANSI_KeypadDecimal = 65, kVK_ANSI_KeypadMultiply = 67, kVK_ANSI_KeypadPlus = 69
let kVK_ANSI_KeypadClear = 71, kVK_ANSI_KeypadDivide = 75, kVK_ANSI_KeypadEnter = 76, kVK_ANSI_KeypadMinus = 78, kVK_F18 = 79, kVK_F19 = 80
let kVK_ANSI_KeypadEquals = 81, kVK_ANSI_Keypad0 = 82, kVK_ANSI_Keypad1 = 83, kVK_ANSI_Keypad2 = 84, kVK_ANSI_Keypad3 = 85, kVK_ANSI_Keypad4 = 86
let kVK_ANSI_Keypad5 = 87, kVK_ANSI_Keypad6 = 88, kVK_ANSI_Keypad7 = 89, kVK_F20 = 90, kVK_ANSI_Keypad8 = 91, kVK_ANSI_Keypad9 = 92, kVK_F5 = 96
let kVK_F6 = 97, kVK_F7 = 98, kVK_F3 = 99, kVK_F8 = 100, kVK_F9 = 101, kVK_F11 = 103, kVK_F13 = 105, kVK_F16 = 106, kVK_F14 = 107, kVK_F10 = 109
let kVK_F12 = 111, kVK_F15 = 113, kVK_Help = 114, kVK_Home = 115, kVK_PageUp = 116, kVK_ForwardDelete = 117, kVK_F4 = 118, kVK_End = 119, kVK_F2 = 120
let kVK_PageDown = 121, kVK_F1 = 122, kVK_LeftArrow = 123, kVK_RightArrow = 124, kVK_DownArrow = 125, kVK_UpArrow = 126

/// A PC's keys as a Mac's, by where they are.
enum PCKeys {
    /// From GDK's code: evdev's and 8, with X11 and with Wayland.
    static func macCode(_ hardware: UInt32) -> UInt16? { hardware >= 8 ? evdev[UInt16(truncatingIfNeeded: hardware - 8)] : nil }
    static let hardware: [UInt16: UInt32] = Dictionary(evdev.map { ($0.value, UInt32($0.key) + 8) }, uniquingKeysWith: min)

    /// evdev's codes, and the Mac's.
    static let evdev: [UInt16: UInt16] = [
        // Number row. The key left of 1 is the Mac ANSI grave key's place.
        41: 0x32, 2: 0x12, 3: 0x13, 4: 0x14, 5: 0x15, 6: 0x17, 7: 0x16, 8: 0x1A, 9: 0x1C, 10: 0x19, 11: 0x1D,
        12: 0x1B, 13: 0x18, 14: 0x33,
        // Top letter row.
        15: 0x30, 16: 0x0C, 17: 0x0D, 18: 0x0E, 19: 0x0F, 20: 0x11, 21: 0x10, 22: 0x20, 23: 0x22, 24: 0x1F, 25: 0x23,
        26: 0x21, 27: 0x1E, 28: 0x24,
        // Home row (43 is above Return on ANSI, left of it on ISO: the
        // Mac's backslash both ways).
        58: 0x39, 30: 0x00, 31: 0x01, 32: 0x02, 33: 0x03, 34: 0x05, 35: 0x04, 36: 0x26, 37: 0x28, 38: 0x25,
        39: 0x29, 40: 0x27, 43: 0x2A,
        // Bottom row; 86 is ISO's extra key by left Shift (the Mac's ISO
        // section key).
        42: 0x38, 86: 0x0A, 44: 0x06, 45: 0x07, 46: 0x08, 47: 0x09, 48: 0x0B, 49: 0x2D, 50: 0x2E, 51: 0x2B,
        52: 0x2F, 53: 0x2C, 54: 0x3C,
        // Space and modifiers: Alt is Option, and Super is Command.
        57: 0x31, 29: 0x3B, 97: 0x3E, 56: 0x3A, 100: 0x3D, 125: 0x37, 126: 0x36,
        // Escape and function keys.
        1: 0x35, 59: 0x7A, 60: 0x78, 61: 0x63, 62: 0x76, 63: 0x60, 64: 0x61, 65: 0x62, 66: 0x64, 67: 0x65,
        68: 0x6D, 87: 0x67, 88: 0x6F, 183: 0x69, 184: 0x6B, 185: 0x71, 186: 0x6A, 187: 0x40, 188: 0x4F,
        189: 0x50, 190: 0x5A,
        // Print Screen, Scroll Lock and Pause, as a Mac extended keyboard
        // has them: F13, F14, F15.
        99: 0x69, 70: 0x6B, 119: 0x71,
        // Editing keys: Insert is the Mac's Help.
        110: 0x72, 102: 0x73, 104: 0x74, 111: 0x75, 107: 0x77, 109: 0x79,
        // Arrows.
        105: 0x7B, 106: 0x7C, 108: 0x7D, 103: 0x7E,
        // Keypad: Num Lock is the Mac's Clear.
        69: 0x47, 98: 0x4B, 55: 0x43, 74: 0x4E, 71: 0x59, 72: 0x5B, 73: 0x5C, 78: 0x45, 75: 0x56, 76: 0x57,
        77: 0x58, 79: 0x53, 80: 0x54, 81: 0x55, 96: 0x4C, 82: 0x52, 83: 0x41, 117: 0x51,
    ]
}

extension MacKey {
    @MainActor static func name(_ code: UInt16) -> String {
        let named: [Int: String] = [
            kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_Return: "Enter", kVK_Space: "Space", kVK_Tab: "Tab",
            kVK_Delete: "Backspace", kVK_Escape: "Esc", kVK_Shift: "Shift", kVK_RightShift: "Right Shift", kVK_Control: "Ctrl", kVK_RightControl: "Right Ctrl", kVK_Option: "Alt",
            kVK_RightOption: "AltGr", kVK_ANSI_KeypadEnter: "Keypad Enter", kVK_Command: "Super", kVK_RightCommand: "Right Super", kVK_CapsLock: "Caps Lock",
            kVK_ForwardDelete: "Delete", kVK_Help: "Insert",
        ]
        if let n = named[Int(code)] { return n }
        guard let k = PCKeys.hardware[code] else { return "Key \(code)" }
        var v: guint = 0
        guard gdk_display_translate_key(gdk_display_get_default(), k, GdkModifierType(rawValue: 0), 0, &v, nil, nil, nil) != 0 else { return "Key \(code)" }
        if let u = UnicodeScalar(gdk_keyval_to_unicode(v)), u.value > 32 { return String(Character(u)).uppercased() }
        return gdk_keyval_name(v).map { String(cString: $0).replacingOccurrences(of: "_", with: " ") } ?? "Key \(code)"
    }
}
