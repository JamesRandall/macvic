import VicKit
import CGtk
import Foundation

/// Memory as the VIC-I would draw it: find the characters and pictures in a game.
@MainActor
final class GraphicsWindow {
    enum Kind: String, CaseIterable { case screen = "The screen", characters = "Characters" }
    /// How big each piece is, with any gap after it, and the bytes from one to the next.
    private var cell: (width: Int, height: Int, gap: Int, bytes: Int) { kind == .screen ? (8, tall ? 16 : 8, 0, 1) : (8, tall ? 16 : 8, 1, tall ? 16 : 8) }
    private var m: Machine { .shared }
    private var kind = Kind.screen, address: UInt32 = 0x1E00
    /// Where the screen's characters come from, and its colours.
    private var set: UInt32 = 0x8000, colours: UInt32 = 0x9600
    private var multicolour = false, tall = false, across = 22, down = 23
    private var image: CGImage?
    private var over: String? { didSet { if over != oldValue { under.text = over ?? "—" } } }
    private var settling = false

    private let picture = DotView(), under = Label("—", style: "numeric")
    private lazy var field = EntryRow("Address", text: "$1E00")
    private lazy var kindRow = ComboRow("Show", items: Kind.allCases.map(\.rawValue), selected: 0) { [unowned self] in if !settling { choose(Kind.allCases[$0]) } }
    private lazy var colourRow = SwitchRow("Multicolour") { [unowned self] in if !settling { multicolour = $0 } }
    private lazy var tallRow = SwitchRow("Tall characters") { [unowned self] in if !settling { tall = $0 } }
    private lazy var acrossRow = SpinRow("Across", value: 22, range: 1...64) { [unowned self] in if !settling { across = Int($0) } }
    private lazy var downRow = SpinRow("Down", value: 23, range: 1...64) { [unowned self] in if !settling { down = Int($0) } }

    static func make() -> Window {
        let g = GraphicsWindow(), w = g.window()
        w.keep(g)
        return w
    }

    private func window() -> Window {
        picture.shape = 1.6
        picture.zoom = 1.5
        picture.area.accessibleLabel("Memory as a picture").align(horizontal: GTK_ALIGN_START, vertical: GTK_ALIGN_START).margin(16)
        let spot = { [unowned self] (x: Double, y: Double) -> String? in
            let c = cell
            return picture.dot(x, y).flatMap { d in
                let (i, j) = (d.x / (c.width + c.gap), d.y / (c.height + c.gap))
                return i < across && j < down ? "$" + hex4(address &+ UInt32((j * across + i) * c.bytes)) : nil
            }
        }
        let motion = MotionController()
        motion.onMotion { [unowned self] x, y in over = spot(x, y) }
        motion.onLeave { [unowned self] in over = nil }
        picture.area.add(motion)
        picture.area.onClick { _, x, y in if let a = spot(x, y) { Clipboard.setText(a) } }

        adw_entry_row_set_show_apply_button(cast(field.widget), 1)
        field.object.on("apply") { [unowned self] in go() }
        field.object.on("entry-activated") { [unowned self] in go() }
        let zoom = Scale(value: 1.5, range: 1...8, step: 0.25) { [unowned self] in picture.zoom = $0 }.drawValue(false).expand(horizontal: true).accessibleLabel("Zoom")
        let settings = PreferencesPage {
            PreferencesGroup {
                kindRow
                ActionRow("").suffix(Button("What the VIC-I’s Showing") { [unowned self] in choose(nil) }.align(vertical: GTK_ALIGN_CENTER))
            }
            PreferencesGroup {
                field
                ActionRow("By a page").suffix(Box(.horizontal, spacing: 6) {
                    Button(icon: "go-previous-symbolic") { [unowned self] in move(-across * down * cell.bytes) }.tooltip("Back a page")
                    Button(icon: "go-next-symbolic") { [unowned self] in move(across * down * cell.bytes) }.tooltip("On a page")
                }.align(vertical: GTK_ALIGN_CENTER))
                ActionRow("By one").suffix(Box(.horizontal, spacing: 6) {
                    Button(icon: "list-remove-symbolic") { [unowned self] in move(-cell.bytes) }.tooltip("Back one")
                    Button(icon: "list-add-symbolic") { [unowned self] in move(cell.bytes) }.tooltip("On one")
                }.align(vertical: GTK_ALIGN_CENTER))
            }
            PreferencesGroup { tallRow; colourRow; acrossRow; downRow }
            PreferencesGroup { ActionRow("Zoom").suffix(zoom.size(width: 170)); ActionRow("Under the pointer").suffix(under) }
        }.size(width: 350)
        let split = Paned(.horizontal, start: ScrolledWindow(picture.area).expand().style("dark-view"), end: settings, position: 680).resizes(start: true, end: false).expand()
        let copy = Button(icon: "edit-copy-symbolic") { [unowned self] in if let image { Platform.copy(image) } }.tooltip("Copy the picture")
        let w = toolWindow("Graphics", 1030, 740, header: HeaderBar(title: WindowTitle("Graphics")).end(copy), split)
        w.minimumSize(width: 780, height: 460)
        w.track { [unowned self] in split.isEnabled = m.isOn }
        poll(split, { 100 }, { [unowned self] in asked() }) { [unowned self] i in if let i { image = i; picture.show(i) } }
        w.track { [unowned self] in _ = m.timesOn; MainLoop.after(0) { [weak self] in self?.choose(nil) } }
        return w
    }

    private func move(_ n: Int) { put(UInt32(clamping: max(0, Int(address) + n))) }
    private func put(_ a: UInt32) { address = a; field.text = "$" + hex4(a) }
    private func go() {
        let e = field.text
        Task { if let v = try? await m.host?.answer({ u32($0.object("evaluate", ["expression": e])["value"]) }) { address = v } }
    }
    private struct Shown: Sendable { var screen: UInt32, characters: UInt32, colours: UInt32, columns: Int, rows: Int, tall: Bool }
    /// Goes to where the VIC-I finds such things now. With nothing said, the screen.
    private func choose(_ wanted: Kind?) {
        Task { @MainActor in
            guard let v = try? await m.host?.answer({ s -> Shown in
                let v = s.object("hardware")["vic"] as? JSON ?? [:]
                return Shown(screen: u32(v["screen"]), characters: u32(v["characters"]), colours: u32(v["colourMemory"]), columns: v["columns"] as? Int ?? 22, rows: v["rows"] as? Int ?? 23, tall: v["height"] as? Int ?? 8 == 16)
            }) else { return }
            let k = wanted ?? .screen
            settling = true
            (kind, set, colours, tall) = (k, v.characters, v.colours, v.tall)
            (across, down) = k == .screen ? (min(64, max(1, v.columns)), min(64, max(1, v.rows))) : (16, 16)
            put(k == .screen ? v.screen : v.characters)
            (kindRow.selected, tallRow.isOn, acrossRow.value, downRow.value) = (Kind.allCases.firstIndex(of: k)!, tall, Double(across), Double(down))
            colourRow.isVisible = k == .characters
            settling = false
        }
    }

    /// What it shows now, for the emulation thread to draw.
    private func asked() -> @Sendable (Vic) throws -> CGImage? {
        let (k, at, a, d, multi, set, colours, cell) = (kind, address, across, down, multicolour, self.set, self.colours, self.cell)
        return { s in
            let v = s.object("hardware")["vic"] as? JSON ?? [:], n = a * d
            let inks = VicKit.Ink.all.map { 0xFF00_0000 | ($0.rgb & 0xFF) << 16 | $0.rgb & 0xFF00 | $0.rgb >> 16 & 0xFF }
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
    }
}
