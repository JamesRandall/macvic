#if os(macOS)
import Carbon.HIToolbox
#endif
import VicKit
import Foundation

// (The keys' own names, kVK_ and so on, are Carbon's. Linux/Services/KeyCodes.swift has the same ones.)

/// How the Mac's keys become the Vic's.
enum KeyboardMode: String, CaseIterable, Identifiable {
    /// What's typed is what the Mac's keys say, whichever keys the Vic needed for it.
    case characters
    /// Each key's the one in the same place on a Vic.
    case positions
    var id: Self { self }
    var name: String { self == .characters ? "What the \(Platform.computer)’s keys say" : "Where they are on a Vic" }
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
}
