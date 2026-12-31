import VicKit
import CGtk
import Foundation

/// What the chips are doing, at the debugger's side.
@MainActor
enum ChipsView {
    private static var d: DebuggerModel { Machine.shared.debugger }

    static func make() -> Widget {
        let inks = DrawingArea(width: 270, height: 22) { _, _, _ in }, vic = FactsView(), noise = FactsView(), rest = FactsView(), last = FactsView()
        let names = ["Background", "Border", "Auxiliary"]
        var pens: [JSON] = []
        inks.setDraw { c, w, _ in
            let across = (w + 3) / Double(max(1, pens.count))
            for (n, k) in pens.enumerated() {
                let x = Double(n) * across
                c.paint(Paint(Int(u32(k["rgb"]))))
                c.roundedRectangle(x, 0, across - 3, 22, radius: 3)
                c.fill()
                outlined(c, names[min(n, 2)], x + (across - 3) / 2, 11)
            }
        }
        inks.accessibleLabel("The VIC-I’s colours")
        let motion = MotionController()
        motion.onMotion { x, _ in
            let n = Int(x / ((Double(inks.width) + 3) / Double(max(1, pens.count))))
            if pens.indices.contains(n) { inks.tooltip("\(names[min(n, 2)]): \(pens[n]["name"] as? String ?? "")") }
        }
        inks.add(motion)

        // The memory map, to scale, and what's what in it.
        var map: [JSON] = []
        let memory = DrawingArea(width: 270, height: 20) { c, w, h in
            for k in map {
                let from = Double(u32(k["from"])) / 65536 * w, to = Double(u32(k["to"]) + 1) / 65536 * w
                let p = tint(k["what"] as? String ?? "")
                c.paint(p.0, p.1); c.rectangle(from, 0, to - from, h); c.fill()
                c.color(0, 0, 0, 0.25); c.rectangle(from, 0, to - from, h); c.stroke(width: 0.5)
            }
        }.accessibleLabel("The memory map")
        let over = MotionController()
        over.onMotion { x, _ in
            let at = UInt32(max(0, min(65535, x / Double(max(1, memory.width)) * 65536)))
            if let k = map.first(where: { u32($0["from"]) <= at && at <= u32($0["to"]) }) { memory.tooltip("$\(hex4(u32(k["from"]))) to $\(hex4(u32(k["to"]))): \(k["what"] ?? "")") }
        }
        memory.add(over)
        let places = Box(.vertical, spacing: 2)
        var said = ""

        let title = Label("VIC-I", style: "heading").xalign(0)
        let box = Box(.vertical, spacing: 16) {
            Box(.vertical, spacing: 5) { title; inks; vic.box }
            Box(.vertical, spacing: 5) { Label("Its Sound", style: "heading").xalign(0); Label("Click a voice to silence it.", style: "caption", "dim-label").xalign(0); voices(); noise.box }
            rest.box
            Box(.vertical, spacing: 5) { Label("Memory Map", style: "heading").xalign(0); memory; places }
            last.box
        }
        box.track {
            _ = d.hardwareNumber
            let h = d.hardware, v = part(h, "vic"), p = part(h, "sound"), t = part(h, "tape")
            title.text = "VIC-I (\(v["model"] ?? ""))"
            pens = ["background", "border", "auxiliary"].map { part(v, $0) }
            map = h["memory"] as? [JSON] ?? []
            inks.queueDraw()
            memory.queueDraw()
            vic.show([Facts("", [
                ("Mode", "\(v["mode"] ?? "")\(yes(v["reversed"]) ? ", reversed" : "")"),
                ("Beam", "line \(v["line"] ?? 0) of \(v["lines"] ?? 0), cycle \(v["cycle"] ?? 0) of \(v["cyclesPerLine"] ?? 0)"),
                ("Screen", "$\(hex4(u32(v["screen"]))), \(v["columns"] ?? 22) × \(v["rows"] ?? 23)"),
                ("Colours", "$\(hex4(u32(v["colourMemory"])))"),
                ("Characters", "$\(hex4(u32(v["characters"])))\(yes(v["charactersInROM"]) ? ", in ROM" : "")"),
                ("Placed", "\(v["left"] ?? 0) across, \(v["top"] ?? 0) down"),
                ("Paddles", (v["paddles"] as? [Int] ?? []).map(String.init).joined(separator: " and ")),
                ("Light pen", (v["lightPen"] as? [Int] ?? []).map(String.init).joined(separator: ", "))])])
            noise.show([Facts("", [("Volume", "\(p["volume"] ?? 0)")])])
            rest.show((h["via"] as? [JSON] ?? []).enumerated().map { n, c in
                let list = { (k: String) in (c[k] as? [String] ?? []).joined(separator: ", ") }
                return Facts("VIA \(n + 1) (\(c["interrupts"] ?? ""))", ["timer1", "timer2"].map { k in
                    let x = part(c, k)
                    return (k == "timer1" ? "Timer 1" : "Timer 2", "\(x["value"] ?? 0) of \(x["latch"] ?? 0)\(yes(x["once"]) ? ", once" : yes(x["pulses"]) ? ", counting pulses" : "")")
                } + [("Ports", "A \(hex2(c["portA"]))  B \(hex2(c["portB"]))"), ("Directions", "A \(hex2(c["directionA"]))  B \(hex2(c["directionB"]))"), ("Interrupts wanted", list("wanted")), ("Flagged", list("flagged"))])
            })
            let now = map.map { "\($0["from"] ?? "") \($0["what"] ?? "")" }.joined(separator: "/")
            if now != said {
                said = now
                places.set {
                    map.map { k in
                        let p = tint(k["what"] as? String ?? "")
                        return Box(.horizontal, spacing: 6) {
                            DrawingArea(width: 9, height: 9) { c, w, h in c.paint(p.0, p.1); c.roundedRectangle(0, 0, w, h, radius: 2); c.fill() }.align(vertical: GTK_ALIGN_CENTER)
                            Label("$" + hex4(u32(k["from"])), style: "caption", "mono")
                            Label(k["what"] as? String ?? "", style: "caption", "dim-label").xalign(0).ellipsize()
                        }
                    }
                }
            }
            let drives = (h["drives"] as? [JSON] ?? []).filter { yes($0["on"]) }.map { v in
                ("Drive \(v["number"] ?? 8)", [v["disc"] as? String ?? "empty", (v["track"] as? Double).map { "track \($0.formatted())" }, v["status"] as? String].compactMap(\.self).joined(separator: ", "))
            }
            let cartridge = (h["cartridge"] as? JSON).map { ("Cartridge", "\($0["type"] ?? ""), \($0["size"] ?? 0)K\(($0["banks"] as? Int ?? 1) > 1 ? ", bank \($0["bank"] ?? 0) of \($0["banks"] ?? 0)" : "")") }
            let tape = yes(t["tape"]) ? "\(yes(t["motor"]) ? "motor on" : "motor off"), \(Int(t["seconds"] as? Double ?? 0)) of \(Int(t["length"] as? Double ?? 0)) s" : "none"
            last.show([cartridge.map { Facts("", [$0]) }, Facts("Tape and Discs", [("Tape", tape)] + drives)])
        }
        box.onMap { d.wantsHardware = true; d.refresh() }
        box.onUnmap { d.wantsHardware = false }
        return ScrolledWindow(box.margin(14), horizontal: GTK_POLICY_NEVER)
    }

    /// White on whatever's behind it, in the middle of there.
    private static func outlined(_ c: Cairo, _ s: String, _ x: Double, _ y: Double) {
        let size = c.measure(s, font: "Sans Bold 7")
        for (dx, dy, shade) in [(1.0, 0.0, 0.0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1)] {
            c.color(shade, shade, shade, shade == 0 ? 0.6 : 1)
            c.text(s, x: x - size.width / 2 + dx, y: y - size.height / 2 + dy, font: "Sans Bold 7")
        }
    }

    private static func tint(_ what: String) -> (Paint, Double) {
        switch what {
        case "RAM": (Ink.green, 0.6)
        case "3K expansion": (Ink.teal, 0.45)
        case let w where w.hasPrefix("8K"): (Ink.teal, 0.45)
        case "BASIC": (Ink.blue, 0.6)
        case "KERNAL": (Ink.purple, 0.6)
        case "Characters", "Colour": (Ink.teal, 0.8)
        case "VIC-I and VIAs": (Ink.orange, 0.7)
        case "Cartridge": (Ink.red, 0.6)
        default: (Paint(0.5, 0.5, 0.5), 0.25)
        }
    }

    /// The four of them, each a button to silence it.
    private static func voices() -> Widget {
        let row = Box(.horizontal, spacing: 8).homogeneous()
        for n in 0..<4 {
            var level = 0.0, off = false
            let meter = DrawingArea(width: 48, height: 40) { _, _, _ in }
            meter.setDraw { [unowned meter] c, w, h in
                c.foreground(of: meter, alpha: 0.1)
                c.roundedRectangle(0, 0, w, h, radius: 4)
                c.fill()
                let high = h * min(1, level)
                guard high > 0.5 else { return }
                c.paint(off ? Paint(0.5, 0.5, 0.5) : Ink.green)
                c.roundedRectangle(0, h - high, w, high, radius: min(4, high / 2))
                c.fill()
            }
            let name = Label("", style: "caption-heading"), note = Label("", style: "caption", "dim-label")
            let shape = Label("", style: "caption", "dim-label", "mono").tooltip("What’s in its register")
            let b = Button(child: Box(.vertical, spacing: 3) { meter; name; note; shape }) { d.run("options", ["mutedChannels": (d.hardware["mutedChannels"] as? Int ?? 0) ^ 1 << n]) }.style("flat")
            b.track {
                _ = d.hardwareNumber
                let all = part(d.hardware, "sound")["voices"] as? [JSON] ?? [], v = all.indices.contains(n) ? all[n] : [:]
                let on = yes(v["on"])
                level = on ? Double(part(d.hardware, "sound")["volume"] as? Int ?? 0) / 15 : 0
                off = (d.hardware["mutedChannels"] as? Int ?? 0) >> n & 1 != 0
                name.text = v["name"] as? String ?? ""
                name.setStyle("off", off)
                note.text = on ? "\(Int(v["hertz"] as? Double ?? 0)) Hz" : "off"
                shape.text = "$" + hex2(v["value"])
                b.accessibleLabel("\(v["name"] as? String ?? "Voice"), \(off ? "silenced" : "heard")")
                meter.queueDraw()
            }
            row.append(b)
        }
        return row
    }

    private static func part(_ h: JSON, _ k: String) -> JSON { h[k] as? JSON ?? [:] }
    private static func yes(_ v: Any?) -> Bool { v as? Bool ?? false }
    private static func hex2(_ v: Any?) -> String { String(format: "%02X", u32(v)) }
}
