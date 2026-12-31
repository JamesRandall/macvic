import VicKit
import CGtk
import Foundation

/// The Datasette, with a counter and what's on the tape.
@MainActor
final class TapeWindow {
    private struct File: Sendable { var name: String, kind: String, load: Int, length: Int, seconds: Double }
    private struct Block: Sendable { var name: String, seconds: Double, bytes: Int }
    private struct Deck: Sendable { var isIn = false, playing = false, recording = false, motor = false, seconds = 0.0, length = 0.0, recorded = 0.0 }
    private var m: Machine { .shared }
    private var deck = Deck()
    private var files: [File] = [], blocks: [Block] = []

    private let cassette = Cassette(), at = Label("0:00", style: "numeric", "dim-label"), of = Label("0:00", style: "numeric", "dim-label"), recorded = Label("", style: "numeric", "dim-label"), title = WindowTitle("Datasette")
    private lazy var where_ = Scale(value: 0, range: 0...1, step: 1) { [unowned self] v in if !moving { m.deck("seek", ["seconds": v]) } }.drawValue(false).expand(horizontal: true).accessibleLabel("Position")
    private var moving = false
    private lazy var counter = Box(.horizontal, spacing: 10) { at; where_; of }
    private lazy var rec = key("RECORD", "media-record-symbolic", "A blank tape, ready to SAVE to") { [unowned self] in m.deck("record") }
    private lazy var play = key("PLAY", "media-playback-start-symbolic", "Play, when the Vic runs the motor") { [unowned self] in m.deck("play") }
    private lazy var rew = key("REW", "media-seek-backward-symbolic", "Back to the start") { [unowned self] in m.deck("rewind") }
    private lazy var stop = key("STOP", "media-playback-stop-symbolic", "Stop") { [unowned self] in if deck.recording { m.saveRecording() } else { m.deck("stop") } }
    private lazy var eject = key("EJECT", "media-eject-symbolic", "Put a tape in") { [unowned self] in if deck.isIn { m.deck("eject") } else { m.insertTape() } }
    private let fileTable = Table(), blockTable = Table(), none = StatusPage(title: "No tape").compact()

    static func make() -> Window {
        let t = TapeWindow(), w = t.window()
        w.keep(t)
        return w
    }
    private static func time(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }

    private func key(_ name: String, _ icon: String, _ help: String, _ run: @escaping @MainActor () -> Void) -> Button {
        Button(child: Box(.vertical, spacing: 3) { Icon(icon); Label(name, style: "key-label").xalign(0.5) }.align(vertical: GTK_ALIGN_CENTER), run).style("deck-key").size(height: 46).expand(horizontal: true).tooltip(help).accessibleLabel(name.capitalized)
    }

    private func window() -> Window {
        let top = Box(.vertical, spacing: 14) {
            cassette.area
            counter
            recorded
            Box(.horizontal, spacing: 8) { rec; play; rew; stop; eject }.homogeneous()
        }.style("deck")
        fileTable.column("Name", expand: true) { [unowned self] in files[$0].name.isEmpty ? "(no name)" : files[$0].name }
        fileTable.column("Kind", width: 90) { [unowned self] in files[$0].kind }
        fileTable.column("Loads at", width: 80, monospace: true) { [unowned self] in String(format: "$%04X", files[$0].load) }
        fileTable.column("Length", width: 70, alignRight: true) { [unowned self] in "\(files[$0].length)" }
        fileTable.column("At", width: 60, alignRight: true) { [unowned self] in Self.time(files[$0].seconds) }
        fileTable.onActivate { [unowned self] in m.deck("seek", ["seconds": files[$0].seconds]) }.tooltip("Double-click one to wind the tape to it")
        blockTable.column("Block", expand: true) { [unowned self] in blocks[$0].name }
        blockTable.column("Bytes", width: 70, alignRight: true) { [unowned self] in blocks[$0].bytes > 0 ? "\(blocks[$0].bytes)" : "" }
        blockTable.column("At", width: 60, alignRight: true) { [unowned self] in Self.time(blocks[$0].seconds) }
        blockTable.onActivate { [unowned self] in m.deck("seek", ["seconds": blocks[$0].seconds]) }.tooltip("Double-click one to wind the tape to it")
        let tabs = Tabs([("Files", Overlay(ScrolledWindow(fileTable).expand()) { none }), ("Blocks", ScrolledWindow(blockTable).expand())])
        let s = AppSettings.shared
        let fast = CheckButton("Load at full speed", isOn: s.fastLoading) { [unowned self] in if s.fastLoading != $0 { s.fastLoading = $0; m.optionsChanged() } }.tooltip("Tapes load in seconds, not minutes")
        let hear = CheckButton("Hear it", isOn: s.tapeSound) { [unowned self] in if s.tapeSound != $0 { s.tapeSound = $0; m.optionsChanged() } }
        let all = Box(.vertical) {
            top
            tabs.group.align(horizontal: GTK_ALIGN_CENTER).margin(8)
            tabs.stack
            Separator()
            Box(.horizontal) { fast.expand(horizontal: true); hear }.margin(10)
        }
        all.track { fast.isOn = s.fastLoading; hear.isOn = s.tapeSound }
        let w = toolWindow("Datasette", 480, 700, header: HeaderBar(title: title), all)
        w.minimumSize(width: 440, height: 560)
        w.track { [unowned self] in all.isEnabled = m.isOn; _ = (m.tape, m.paused); show() }
        w.track { [unowned self] in _ = (m.mediaNumber, m.isOn); contents() }
        poll(all, { 200 }, { { s in Self.look(s) } }) { [unowned self] in deck = $0; show() }
        all.onDropFiles { [unowned self] u, _, _ in
            guard let u = u.first(where: { (Machine.tapeTypes + ["zip"]).contains($0.pathExtension.lowercased()) }) else { return false }
            m.insert(u)
            return true
        }
        return w
    }

    private nonisolated static func look(_ s: Vic) -> Deck {
        let d = s.object("status")["tape"] as? JSON ?? [:]
        let yes = { (k: String) in d[k] as? Bool ?? false }, number = { (k: String) in d[k] as? Double ?? 0 }
        return Deck(isIn: yes("tape"), playing: yes("playing"), recording: yes("recording"), motor: yes("motor"), seconds: number("seconds"), length: number("length"), recorded: number("recorded"))
    }
    private func show() {
        let d = m.isOn ? deck : Deck()
        cassette.title = m.tape?.title ?? (d.recording ? "Recording" : d.isIn ? "A tape" : "")
        cassette.wound = d.length > 0 ? min(1, d.seconds / d.length) : 0
        cassette.turning = d.motor && (d.playing || d.recording) && !m.paused
        cassette.isIn = d.isIn || d.recording
        counter.isVisible = d.length > 0
        recorded.isVisible = d.length <= 0 && d.recording
        recorded.text = "Recorded \(Self.time(d.recorded))"
        (at.text, of.text) = (Self.time(d.seconds), Self.time(d.length))
        moving = true
        gtk_range_set_range(cast(where_.widget), 0, max(1, d.length))
        where_.value = min(d.seconds, d.length)
        moving = false
        for b in [play, rew] { b.isEnabled = d.isIn }
        rec.setStyle("recording", d.recording)
        play.setStyle("playing", d.playing && !d.recording)
        stop.tooltip(d.recording ? "Stop, and keep the tape in a file" : "Stop")
        eject.tooltip(d.isIn ? "Take the tape out" : "Put a tape in")
        title.subtitle = m.tape?.title ?? (d.isIn ? "" : "Empty")
        none.isVisible = files.isEmpty
        none.title = d.isIn ? "No ordinary files" : "No tape"
        none.detail = d.isIn ? "This tape’s blocks are in a form of its own, as games with fast loaders have." : "Put in a TAP or T64 file, or press RECORD for a blank one."
    }
    private func contents() {
        Task { @MainActor in
            let c = try? await m.host?.answer { s -> ([File], [Block], Deck) in
                let c = s.object("tape")["contents"] as? JSON ?? [:]
                return ((c["files"] as? [JSON] ?? []).map { f in File(name: f["name"] as? String ?? "", kind: f["kind"] as? String ?? "", load: f["load"] as? Int ?? 0, length: f["length"] as? Int ?? 0, seconds: f["seconds"] as? Double ?? 0) },
                        (c["blocks"] as? [JSON] ?? []).map { b in Block(name: b["name"] as? String ?? "", seconds: b["seconds"] as? Double ?? 0, bytes: b["bytes"] as? Int ?? 0) }, Self.look(s))
            }
            (files, blocks, deck) = c ?? ([], [], Deck())
            fileTable.reload(count: files.count)
            blockTable.reload(count: blocks.count)
            show()
        }
    }
}

/// A cassette, turning.
@MainActor
final class Cassette {
    let area = DrawingArea(width: 380, height: 170) { _, _, _ in }
    var title = "" { didSet { if title != oldValue { changed() } } }
    var wound = 0.0 { didSet { if wound != oldValue { area.queueDraw() } } }
    var turning = false { didSet { if turning != oldValue { area.queueDraw() } } }
    var isIn = false { didSet { if isIn != oldValue { changed() } } }
    var angle = 0.0
    private var last: Int64 = 0

    init() {
        area.align(horizontal: GTK_ALIGN_CENTER)
        area.setDraw { [unowned self] c, w, h in draw(c, w, h) }
        area.onTick { [weak self] t in
            guard let self else { return false }
            // (Thirty times a second is plenty.)
            if turning, t - last > 30_000 { angle += Double(min(100_000, t - last)) / 1e6 * 140 * .pi / 180; last = t; area.queueDraw() }
            return true
        }
        changed()
    }
    private func changed() { area.accessibleLabel(isIn ? "A cassette: \(title)" : "No cassette"); area.queueDraw() }

    func draw(_ c: Cairo, _ w: Double, _ h: Double) {
        let cream = Paint(0.97, 0.95, 0.88)
        c.color(0.07, 0.07, 0.07); c.roundedRectangle(0, 0, w, h, radius: 10); c.fill()
        guard isIn else {
            c.color(1, 1, 1, 0.35)
            let s = c.measure("Empty", font: "Sans 15")
            c.text("Empty", x: (w - s.width) / 2, y: (h - s.height) / 2, font: "Sans 15")
            return
        }
        c.roundedRectangle(8, 8, w - 16, h - 16, radius: 10)
        c.shade((0, 8), (0, h - 8), [(Paint(0.3, 0.3, 0.3), 1), (Paint(0.2, 0.2, 0.2), 1)])
        let (x, y, across, down) = (26.0, 20.0, w - 52, h - 40)
        c.save()
        c.roundedRectangle(x, y, across, down, radius: 6); c.clip()
        c.paint(cream); c.rectangle(x, y, across, down); c.fill()
        c.color(0, 0, 0)
        var words = title
        while words.count > 1, c.measure(words, font: "Sans Bold 11").width > across - 24 { words = String(words.dropLast(words.hasSuffix("…") ? 2 : 1)) + "…" }
        c.text(words, x: x + 12, y: y + 6, font: "Sans Bold 11")
        for (i, p) in Look.stripes.enumerated() { c.paint(p); c.rectangle(x, y + 30 + Double(i) * 1.6, across, 1.7); c.fill() }
        let top = y + 37, room = down - 37
        c.color(0.1, 0.1, 0.1); c.roundedRectangle(x + 56, top + 8, across - 112, room - 16, radius: 6); c.fill()
        for (side, full) in [(-1.0, 1 - wound), (1, wound)] { reel(c, w / 2 + side * 72, top + room / 2, full) }
        c.restore()
    }
    private func reel(_ c: Cairo, _ x: Double, _ y: Double, _ full: Double) {
        c.color(0.32, 0.2, 0.14); c.circle(x, y, radius: 17 + 15 * full); c.fill()
        c.color(0.92, 0.92, 0.92); c.circle(x, y, radius: 15); c.fill()
        c.color(0.2, 0.2, 0.2)
        for i in 0..<6 {
            c.save()
            c.translate(x, y)
            cairo_rotate(c.context, Double(i) * .pi / 3 + angle)
            c.rectangle(-1.5, -13.5, 3, 7); c.fill()
            c.restore()
        }
    }
}
