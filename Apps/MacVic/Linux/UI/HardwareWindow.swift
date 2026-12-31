import VicKit
import CGtk
import Foundation

/// What the memory's called, in words.
enum MemoryChoice {
    /// The core's names for them, and "automatic" for what each program needs.
    static let all = ["automatic", "unexpanded", "3K", "8K", "16K", "24K", "35K"]
    static func title(_ m: String) -> String {
        switch m {
        case "automatic": "Whatever each program needs"
        case "unexpanded": "None: the 5K it came with"
        case "35K": "35K, everything there’s room for"
        case "blocks": "These blocks"
        default: "\(m) more"
        }
    }
    /// For a subtitle, from what the core says is in.
    static func describe(_ m: String) -> String { m == "unexpanded" ? "Unexpanded" : m.hasPrefix("blocks") ? "RAM in \(m)" : "5K + \(m)" }
    static let blocks: [(number: Int, name: String)] = [(0, "3K at $0400"), (1, "8K at $2000"), (2, "8K at $4000"), (3, "8K at $6000"), (5, "8K at $A000, where cartridges go")]
}

/// Which Vic it is, and what's plugged into it.
@MainActor
enum HardwareWindow {
    private static var s: AppSettings { .shared }
    private static var m: Machine { .shared }

    static func make() -> Window { toolWindow("Hardware", 600, 780, page()) }

    /// (It's a page of Preferences too.)
    static func page() -> Widget {
        let changed = { m.hardwareChanged() }
        let roms = ActionRow("ROMs").suffix(Button("Choose…") { Windows.open(.roms) }.align(vertical: GTK_ALIGN_CENTER))
        roms.track { _ = (s.romsNumber, s.roms); roms.subtitle = "BASIC and KERNAL: \(ROMs.shared.summary(.system))" }
        let real = SettingsWindow.toggle("Emulate the whole 1541", " ", \.trueDrive, changed)
        real.track {
            _ = (s.romsNumber, s.roms)
            let has = !ROMs.shared.fitted(.drive).isEmpty
            real.isEnabled = has
            real.subtitle = has ? "The drive’s own processor runs its own ROM, so fast loaders and protection work." : "It needs a 1541’s ROM of your own. Without one, \(App.name) answers for the drives: ordinary loading and saving work, but discs with their own fast loaders may not."
        }
        let plug = Button("Plug In…") { if m.cartridge == nil { m.insertCartridge() } else { m.ejectCartridge() } }.align(vertical: GTK_ALIGN_CENTER), cartridge = ActionRow("Cartridge").suffix(plug)
        cartridge.track { plug.label = m.cartridge == nil ? "Plug In…" : "Pull Out"; cartridge.subtitle = m.cartridge?.title ?? "None" }
        let memory = PreferencesGroup(title: "Memory") {
            SettingsWindow.pick("More memory", "BASIC and the screen move when there’s 8K or more, so a program for one Vic can fail on another. \(App.name) works out what most of them want.", (MemoryChoice.all + ["blocks"]).map { ($0, MemoryChoice.title($0)) }, \.memory, changed)
            for b in MemoryChoice.blocks { block(b.number, b.name) }
        }
        memory.track { adw_preferences_group_set_description(cast(memory.widget), m.isOn ? "In now: \(MemoryChoice.describe(m.memory))." : nil) }
        return PreferencesPage {
            PreferencesGroup(title: "Inside") {
                SettingsWindow.pick("Television", "Europe’s Vics were PAL, and America’s and Japan’s NTSC. Many programs are off the middle of the screen on the other.", [(false, "PAL, 50 frames a second"), (true, "NTSC, 60 frames a second")], \.ntsc, changed)
                roms
            }
            memory
            PreferencesGroup(title: "Plugged In", description: "Any change to the hardware switches the Vic off and on again.") {
                SettingsWindow.toggle("Disc drive 8", nil, \.drive8, changed)
                SettingsWindow.toggle("Disc drive 9", nil, \.drive9, changed)
                real
                SettingsWindow.toggle("Printer", "Device 4, whose paper comes out in the Print Centre: OPEN 4,4 and PRINT#4.", \.printer, changed)
                cartridge
                SettingsWindow.mouse("Paddles go where the joystick does, and turn as you move across the picture and down it.")
            }
        }
    }

    private static func block(_ n: Int, _ name: String) -> Widget {
        let r = SwitchRow("Block \(n): \(name)", isOn: s.blocks.contains(n)) { on in
            guard s.blocks.contains(n) != on else { return }
            s.blocks = (s.blocks.filter { $0 != n } + (on ? [n] : [])).sorted()
            m.hardwareChanged()
        }
        r.track { r.isVisible = s.memory == "blocks"; r.isOn = s.blocks.contains(n) }
        return r
    }
}
