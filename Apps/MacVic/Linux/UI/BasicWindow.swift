import VicKit
import CGtk
import Foundation

/// The BASIC program in the Vic: to watch as it runs, with breakpoints on
/// its lines and its variables beside it, or to change in a proper editor.
@MainActor
final class BasicWindow {
    struct Line: Equatable { var number: Int, text: String }
    struct Variable: Equatable { var name: String, value: String, kind: String, address: Int }
    private struct Seen: Sendable { var lines: [Line], variables: [Variable], current: Int, stops: [Int: Int] }
    private var m: Machine { .shared }
    private var seen = Seen(lines: [], variables: [], current: 0, stops: [:])
    private var editing = false
    private(set) static weak var shown: BasicWindow?

    private lazy var program = ProgramView(self)
    private let editor = TextView(editable: true, monospace: true).margins(10), names = Table(), title = WindowTitle("BASIC"), views = Stack()
    private let none = StatusPage(icon: "format-justify-left-symbolic", title: "No program", description: "Type one on the Vic, load one, or write one here with Edit.").compact()
    private let noNames = StatusPage(title: "No variables", description: "They appear as the program makes them.").compact()
    private lazy var show = ToggleGroup(["Watch", "Edit"]) { [unowned self] in edit($0 == 1) }
    private let next = Button(icon: "edit-redo-symbolic").tooltip("Run one statement of the program"), run = Button(icon: "media-playback-start-symbolic").tooltip("Type RUN")
    private let watching = Box(.horizontal, spacing: 6), changing = Box(.horizontal, spacing: 6)

    static func make() -> Window {
        let b = BasicWindow(), w = b.window()
        w.keep(b)
        shown = b
        return w
    }

    private func window() -> Window {
        views.add(Overlay(program.scroller) { none }, name: "watch").add(ScrolledWindow(editor).expand().style("view"), name: "edit")
        views.visible = "watch"
        names.column("Variable", width: 100, monospace: true) { [unowned self] in seen.variables[$0].name }
        names.column("Value", expand: true, monospace: true) { [unowned self] in seen.variables[$0].value }
        let right = Overlay(ScrolledWindow(names).expand()) { noNames }.size(width: 190)
        let split = Paned(.horizontal, start: views, end: right, position: 600).resizes(start: true, end: false).expand()

        let pause = Button(icon: "media-playback-pause-symbolic").action("app.pause")
        pause.track { [unowned self] in pause.iconName = m.paused ? "media-playback-start-symbolic" : "media-playback-pause-symbolic"; pause.tooltip(m.paused ? "Continue" : "Pause") }
        next.onClicked { [unowned self] in m.debugger.step("basic") }
        run.onClicked { [unowned self] in m.type("run\n"); Windows.open(.console) }
        for b in [pause, next, run] { watching.append(b) }
        changing.append(Button(icon: "go-bottom-symbolic") { [unowned self] in send(run: false) }.tooltip("Make this the Vic’s program"))
        changing.append(Button(icon: "media-playback-start-symbolic") { [unowned self] in send(run: true) }.tooltip("Put it in the Vic and run it (Ctrl+Alt+R)"))
        changing.isVisible = false
        let w = toolWindow("BASIC", 860, 600, header: HeaderBar(title: title).start(show).end(watching).end(changing), split)
        w.minimumSize(width: 700, height: 420)
        w.action("put-and-run") { [unowned self] in if editing { send(run: true) } }
        w.shortcuts([("win.put-and-run", ["<Control><Alt>r"])])
        w.track { [unowned self] in split.isEnabled = m.isOn; if !m.isOn { take(Seen(lines: [], variables: [], current: 0, stops: [:])) } }
        poll(split, { 300 }, { { s in Self.look(s) } }) { [unowned self] in take($0) }
        take(seen)
        return w
    }

    private nonisolated static func look(_ s: Vic) -> Seen {
        let l = s.object("listing")
        return Seen(lines: (l["lines"] as? [JSON] ?? []).map { Line(number: $0["number"] as? Int ?? 0, text: $0["text"] as? String ?? "") },
                    variables: s.list("variables").map { Variable(name: $0["name"] as? String ?? "", value: $0["value"].map { "\($0)" } ?? "", kind: $0["kind"] as? String ?? "", address: $0["address"] as? Int ?? 0) },
                    current: l["current"] as? Int ?? 0,
                    stops: Dictionary(s.list("breakpoints").filter { $0["kind"] as? String == "basic" }.map { ($0["address"] as? Int ?? 0, $0["id"] as? Int ?? 0) }, uniquingKeysWith: { a, _ in a }))
    }
    private func take(_ n: Seen) {
        let old = seen
        seen = n
        none.isVisible = n.lines.isEmpty
        noNames.isVisible = n.variables.isEmpty
        if n.variables != old.variables { names.reload(count: n.variables.count) }
        title.subtitle = m.isOn ? (n.current > 0 ? "Running line \(n.current)" : "\(n.lines.count) lines") : "The Vic’s off"
        next.isEnabled = n.current > 0
        run.isEnabled = !n.lines.isEmpty
        program.show(n.lines, current: n.current, stops: Set(n.stops.keys), follow: m.paused && n.current != old.current)
    }

    func edit(_ on: Bool) {
        if on { editor.text = seen.lines.map { "\($0.number) \($0.text)" }.joined(separator: "\n") }
        editing = on
        if show.selected != (on ? 1 : 0) { show.selected = on ? 1 : 0 }
        views.visible = on ? "edit" : "watch"
        (changing.isVisible, watching.isVisible) = (on, !on)
    }
    fileprivate func toggle(_ n: Int) {
        let id = seen.stops[n]
        Task { @MainActor in
            guard let s = try? await m.host?.answer({ s -> Seen in
                if let id { _ = try? s.command("delete_breakpoint", ["id": id]) } else { _ = try? s.command("add_breakpoint", ["kind": "basic", "line": n]) }
                return Self.look(s)
            }) else { return }
            take(s)
            m.debugger.changed()
        }
    }
    private func send(run: Bool) {
        guard let h = m.host else { return }
        let t = editor.text
        do {
            _ = try h.ask { try $0.command("set_listing", ["text": t, "run": run, "restart": true]) }
            m.resume()
            if run { Windows.open(.console) }
        } catch { Ask.tell("BASIC", error.localizedDescription) }
    }
}

/// The lines, with room to click beside them.
@MainActor
private final class ProgramView {
    let area: DrawingArea, scroller: ScrolledWindow
    private var lines: [BasicWindow.Line] = [], current = 0, stops: Set<Int> = [], selected: Int?
    private static let font = "Monospace 9.5", row = 20.0
    private unowned let owner: BasicWindow
    init(_ o: BasicWindow) {
        owner = o
        area = DrawingArea { _, _, _ in }
        area.expand()
        scroller = ScrolledWindow(area).expand().style("view")
        area.setDraw { [unowned self] c, w, h in draw(c, w, h) }
        area.onClick { [unowned self] _, x, y in
            guard let l = line(y) else { return }
            if x < 26 { owner.toggle(l.number) } else { selected = l.number; area.queueDraw() }
        }
        area.onContextClick { [unowned self] x, y in
            guard let l = line(y) else { return }
            contextMenu(area, x, y, [(stops.contains(l.number) ? "Don’t Stop at Line \(l.number)" : "Stop at Line \(l.number)", { self.owner.toggle(l.number) }), ("", nil), ("Copy", { Clipboard.setText("\(l.number) \(l.text)") }),
                                     ("Copy the Program", { Clipboard.setText(self.lines.map { "\($0.number) \($0.text)" }.joined(separator: "\n")) })])
        }
    }
    private func line(_ y: Double) -> BasicWindow.Line? { let i = Int((y - 6) / Self.row); return lines.indices.contains(i) ? lines[i] : nil }
    func show(_ l: [BasicWindow.Line], current c: Int, stops s: Set<Int>, follow: Bool) {
        guard l != lines || c != current || s != stops else { return }
        if l != lines { area.contentSize(width: Int32(90 + 8 * (l.map(\.text.count).max() ?? 0)), height: Int32(12 + Self.row * Double(l.count))); area.accessibleLabel("The program: " + l.map { "\($0.number) \($0.text)" }.joined(separator: "\n")) }
        (lines, current, stops) = (l, c, s)
        area.queueDraw()
        if follow, c > 0, let i = l.firstIndex(where: { $0.number == c }) {
            let a = gtk_scrolled_window_get_vadjustment(cast(scroller.widget)), page = gtk_adjustment_get_page_size(a), y = Double(i) * Self.row
            if y < gtk_adjustment_get_value(a) || y + Self.row * 2 > gtk_adjustment_get_value(a) + page { gtk_adjustment_set_value(a, max(0, y - page / 2)) }
        }
    }
    private func draw(_ c: Cairo, _ w: Double, _ h: Double) {
        for (i, l) in lines.enumerated() {
            let y = 6 + Double(i) * Self.row
            if l.number == current { c.accent(alpha: 0.18) } else { c.foreground(of: area, alpha: selected == l.number ? 0.08 : 0) }
            c.rectangle(0, y, w, Self.row); c.fill()
            let stop = stops.contains(l.number)
            if stop { c.paint(Ink.red); c.circle(14, y + Self.row / 2, radius: 6.5); c.fill() }
            if l.number == current {
                if stop { c.color(1, 1, 1) } else { c.accent() }
                c.move(11, y + Self.row / 2 - 4); c.line(18, y + Self.row / 2); c.line(11, y + Self.row / 2 + 4); c.fill()
            }
            let n = "\(l.number)"
            c.foreground(of: area, alpha: 0.6)
            c.text(n, x: 70 - c.measure(n, font: Self.font).width, y: y + 2, font: Self.font)
            c.foreground(of: area)
            c.text(l.text, x: 80, y: y + 2, font: Self.font)
        }
    }
}
