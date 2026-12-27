import VicKit
import SwiftUI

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
struct HardwareView: View {
    @State private var s = AppSettings.shared
    @State private var machine = Machine.shared

    var body: some View {
        let _ = s.romsNumber
        let real = !ROMs.shared.fitted(.drive).isEmpty
        Form {
            Section {
                Picker(selection: change($s.ntsc)) { Text("PAL, 50 frames a second").tag(false); Text("NTSC, 60 frames a second").tag(true) } label: { Text("Television"); Text("Europe’s Vics were PAL, and America’s and Japan’s NTSC. Many programs are off the middle of the screen on the other.") }
                LabeledContent { Button("Choose…") { Windows.open(.roms) } } label: { Text("ROMs"); Text("BASIC and KERNAL: \(ROMs.shared.summary(.system))") }
            } header: { Text("Inside") }
            Section {
                Picker(selection: change($s.memory)) { ForEach(MemoryChoice.all + ["blocks"], id: \.self) { Text(MemoryChoice.title($0)).tag($0) } } label: { Text("More memory"); Text("BASIC and the screen move when there’s 8K or more, so a program for one Vic can fail on another. MacVic works out what most of them want.") }
                if s.memory == "blocks" {
                    ForEach(MemoryChoice.blocks, id: \.number) { b in
                        Toggle("Block \(b.number): \(b.name)", isOn: Binding(get: { s.blocks.contains(b.number) }, set: { on in s.blocks = (s.blocks.filter { $0 != b.number } + (on ? [b.number] : [])).sorted(); machine.hardwareChanged() }))
                    }
                }
            } header: { Text("Memory") } footer: { if machine.isOn { Text("In now: \(MemoryChoice.describe(machine.memory)).").foregroundStyle(.secondary) } }
            Section {
                Toggle(isOn: change($s.drive8)) { Text("Disc drive 8") }
                Toggle(isOn: change($s.drive9)) { Text("Disc drive 9") }
                Toggle(isOn: change($s.trueDrive)) { Text("Emulate the whole 1541"); Text(real ? "The drive’s own processor runs its own ROM, so fast loaders and protection work." : "It needs a 1541’s ROM of your own. Without one, MacVic answers for the drives: ordinary loading and saving work, but discs with their own fast loaders may not.") }.disabled(!real)
                Toggle(isOn: change($s.printer)) { Text("Printer"); Text("Device 4, whose paper comes out in the Print Centre: OPEN 4,4 and PRINT#4.") }
                LabeledContent {
                    if machine.cartridge == nil { Button("Plug In…") { machine.insertCartridge() } } else { Button("Pull Out") { machine.ejectCartridge() } }
                } label: { Text("Cartridge"); Text(machine.cartridge?.title ?? "None") }
                Picker(selection: Binding(get: { s.mouse }, set: { s.mouse = $0; InputCenter.shared.releaseKeys() })) { ForEach(MouseMode.allCases) { Text($0.name).tag($0) } } label: { Text("The Mac’s mouse is"); Text("Paddles go where the joystick does, and turn as you move across the picture and down it.") }
            } header: { Text("Plugged In") } footer: { Text("Any change to the hardware switches the Vic off and on again.").foregroundStyle(.secondary) }
        }
        .formStyle(.grouped).frame(width: 540).fixedSize(horizontal: false, vertical: true)
    }

    private func change<T>(_ b: Binding<T>) -> Binding<T> { Binding(get: { b.wrappedValue }, set: { b.wrappedValue = $0; Machine.shared.hardwareChanged() }) }
}
