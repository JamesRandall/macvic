import VicKit
import SwiftUI

/// Memory as the VIC-I would draw it: find the characters and pictures in a game.
struct GraphicsView: View {
    enum Kind: String, CaseIterable, Identifiable {
        case screen = "The screen", characters = "Characters"
        var id: Self { self }
    }
    /// How big each piece is, with any gap after it, and the bytes from one to the next.
    private var cell: (width: Int, height: Int, gap: Int, bytes: Int) { kind == .screen ? (8, tall ? 16 : 8, 0, 1) : (8, tall ? 16 : 8, 1, tall ? 16 : 8) }
    @State private var machine = Machine.shared
    @State private var kind = Kind.screen
    @State private var address: UInt32 = 0x1E00
    @State private var field = "$1E00"
    /// Where the screen's characters come from, and its colours.
    @State private var set: UInt32 = 0x8000
    @State private var colours: UInt32 = 0x9600
    @State private var multicolour = false
    @State private var tall = false
    @State private var across = 22
    @State private var down = 23
    @State private var zoom = 1.5
    @State private var image: CGImage?
    @State private var over: String?

    var body: some View {
        let c = cell, w = across * (c.width + c.gap), h = down * (c.height + c.gap)
        HSplitView {
            ScrollView([.horizontal, .vertical]) {
                if let image {
                    Image(decorative: image, scale: 1).resizable().interpolation(.none)
                        .frame(width: Double(w) * zoom * 1.6, height: Double(h) * zoom)
                        .onContinuousHover { p in
                            guard case .active(let at) = p, at.x >= 0, at.y >= 0 else { return over = nil }
                            let x = Int(at.x / zoom / 1.6), y = Int(at.y / zoom), n = y / (c.height + c.gap) * across + x / (c.width + c.gap)
                            over = x < w && y < h ? "$\(hex4(address &+ UInt32(n * c.bytes)))" : nil
                        }
                        .onTapGesture { if let over { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(over, forType: .string) } }
                        .padding(16)
                        .accessibilityLabel("Memory from \(field) as a picture")
                }
            }
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: 0.12))
            Form {
                Section {
                    Picker("Show", selection: Binding(get: { kind }, set: { choose($0) })) { ForEach(Kind.allCases) { Text($0.rawValue).tag($0) } }
                    Button("What the VIC-I’s Showing") { choose(nil) }
                }
                Section {
                    TextField("Address", text: $field).onSubmit { go() }
                    HStack { Text("By a page"); Spacer(); Button("◀︎") { move(-across * down * cell.bytes) }; Button("▶︎") { move(across * down * cell.bytes) } }
                    HStack { Text("By one"); Spacer(); Button("−") { move(-cell.bytes) }; Button("+") { move(cell.bytes) } }
                }
                Section {
                    Toggle("Tall characters", isOn: $tall)
                    if kind == .characters { Toggle("Multicolour", isOn: $multicolour) }
                    Stepper("Across: \(across)", value: $across, in: 1...64)
                    Stepper("Down: \(down)", value: $down, in: 1...64)
                }
                Section { Slider(value: $zoom, in: 1...8) { Text("Zoom") }; LabeledContent("Under the pointer", value: over ?? "—") }
            }
            .formStyle(.grouped).frame(minWidth: 270, idealWidth: 290, maxWidth: 330)
        }
        .frame(minWidth: 740, minHeight: 460)
        .navigationTitle("Graphics")
        .toolbar { Button { copy() } label: { Label("Copy", systemImage: "doc.on.doc") }.help("Copy the picture") }
        .disabled(!machine.isOn)
        .task { choose(nil); while !Task.isCancelled { await draw(); try? await Task.sleep(for: .milliseconds(100)) } }
    }

    private func move(_ n: Int) { put(UInt32(clamping: max(0, Int(address) + n))) }
    private func put(_ a: UInt32) { address = a; field = "$" + hex4(a) }
    private func go() { let e = field; machine.host?.send { s in
        let v = u32(s.object("evaluate", ["expression": e])["value"])
        Task { @MainActor in address = v }
    } }
    /// Goes to where the VIC-I finds such things now. With nothing said, the screen.
    private func choose(_ wanted: Kind?) {
        machine.host?.send { s in
            let v = s.object("hardware")["vic"] as? JSON ?? [:]
            let (screen, characters, ink) = (u32(v["screen"]), u32(v["characters"]), u32(v["colourMemory"]))
            let (columns, rows, height) = (v["columns"] as? Int ?? 22, v["rows"] as? Int ?? 23, v["height"] as? Int ?? 8)
            Task { @MainActor in
                let k = wanted ?? .screen
                (kind, set, colours, tall) = (k, characters, ink, height == 16)
                (across, down) = k == .screen ? (max(1, columns), min(64, max(1, rows))) : (16, 16)
                put(k == .screen ? screen : characters)
            }
        }
    }

    private func draw() async {
        let (k, at, a, d, multi, set, colours, cell) = (kind, address, across, down, multicolour, self.set, self.colours, self.cell)
        let r = try? await machine.host?.answer { s -> CGImage? in
            let v = s.object("hardware")["vic"] as? JSON ?? [:], n = a * d
            let inks = Ink.all.map { 0xFF00_0000 | ($0.rgb & 0xFF) << 16 | $0.rgb & 0xFF00 | $0.rgb >> 16 & 0xFF }
            guard inks.count == 16 else { return nil }
            func ink(_ x: Any?) -> UInt32 { inks[(x as? JSON)?["number"] as? Int ?? 0] }
            let (back, border, extra, reversed) = (ink(v["background"]), ink(v["border"]), ink(v["auxiliary"]), v["reversed"] as? Bool ?? false)
            let data = s.peek(at, n * cell.bytes), glyphs = k == .screen ? s.peek(set, 256 * cell.height) : [], over = k == .screen ? s.peek(colours, n) : []
            let light = back == inks[1] ? inks[0] : inks[1]
            let (w, h) = (a * (cell.width + cell.gap), d * (cell.height + cell.gap))
            var px = [UInt32](repeating: 0xFF20_2020, count: w * h)
            for c in 0..<n {
                // (Only those whose colour says so are multicoloured.)
                let nibble = k == .screen ? Int(over[c] & 15) : 0, fat = k == .screen ? nibble & 8 != 0 : multi
                let own = k == .screen ? inks[nibble & 7] : light
                let four = [back, border, own, extra], two = reversed && k == .screen ? [own, back] : [back, own]
                for y in 0..<cell.height {
                    let v = k == .screen ? glyphs[Int(data[c]) * cell.height + y] : data[c * cell.bytes + y]
                    let to = (c / a * (cell.height + cell.gap) + y) * w + c % a * (cell.width + cell.gap)
                    for x in 0..<8 { px[to + x] = fat ? four[Int(v >> (6 - (x & 6)) & 3)] : two[Int(v >> (7 - x) & 1)] }
                }
            }
            return CGImage.pixels(px, width: w, height: h)
        }
        if let i = r ?? nil { image = i }
    }
    private func copy() {
        guard let image else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: image, size: .zero)])
    }
}
