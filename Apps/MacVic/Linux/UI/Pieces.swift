import VicKit
import CGtk
import Foundation

// What the windows are made of, besides GTK's own.

/// A window with a header bar over something.
@MainActor
func toolWindow(_ title: String, _ width: Int32, _ height: Int32, header: HeaderBar? = nil, _ content: Widget) -> Window {
    let w = Window(title: title, width: width, height: height)
    w.content = ToolbarView(content: content).top(header ?? HeaderBar())
    return w
}

@MainActor private final class Running { var task: Task<Void, Never>? }

/// Asks for something again and again on the emulation thread, while there's somebody to see it.
@MainActor
func poll<T: Sendable>(_ w: Widget, _ milliseconds: @escaping @MainActor () -> Int, _ ask: @escaping @MainActor () -> (@Sendable (Vic) throws -> T), _ take: @escaping @MainActor (T) -> Void) {
    let r = Running()
    w.onMap {
        r.task?.cancel()
        r.task = Task { @MainActor in
            while !Task.isCancelled {
                let (host, body) = (Machine.shared.host, ask())
                // (Not about the last Vic.)
                if let v = try? await host?.answer(body), !Task.isCancelled, host === Machine.shared.host { take(v) }
                // (The window may have gone while it was answered, and what it asks with it.)
                if Task.isCancelled { return }
                try? await Task.sleep(for: .milliseconds(milliseconds()))
            }
        }
    }
    w.onUnmap { r.task?.cancel() }
}

/// Names and what they are, in groups: made again only if there are different ones, so that it can be asked for ten times a second.
struct Facts {
    let title: String, rows: [(String, String)]
    init(_ title: String, _ rows: [(String, String)?]) { (self.title, self.rows) = (title, rows.compactMap { $0 }) }
}

@MainActor
final class FactsView {
    let box = Box(.vertical, spacing: 16)
    private var names: [String] = [], values: [Label] = []
    func show(_ groups: [Facts?]) {
        let g = groups.compactMap { $0 }, new = g.flatMap { [$0.title] + $0.rows.map(\.0) + ["/"] }
        if new != names {
            names = new
            values = []
            box.removeAll()
            for f in g {
                let b = Box(.vertical, spacing: 5)
                if !f.title.isEmpty { b.append(Label(f.title, style: "heading").xalign(0)) }
                for (n, _) in f.rows {
                    let v = Label("", style: "numeric").xalign(1).wrap().selectable().focusable(false).expand(horizontal: true)
                    values.append(v)
                    b.append(Box(.horizontal, spacing: 12) { Label(n, style: "dim-label").xalign(0).align(vertical: GTK_ALIGN_START); v })
                }
                box.append(b)
            }
        }
        for (l, v) in zip(values, g.flatMap { $0.rows.map(\.1) }) where l.text != v { l.text = v }
    }
}

/// A small table of words, made again whenever they're different.
@MainActor
final class WordTable {
    let grid = Grid(rowSpacing: 5, columnSpacing: 24)
    private var shown: [[String]] = []
    let headed: Bool
    init(headed: Bool = true) { self.headed = headed }
    func show(_ rows: [[String]]) {
        guard rows != shown else { return }
        shown = rows
        grid.removeAll()
        for (y, r) in rows.enumerated() { for (x, t) in r.enumerated() {
            let l = Label(t, style: "numeric").xalign(0)
            if headed, y == 0 { l.style("dim-label") }
            grid.attach(l, column: Int32(x), row: Int32(y))
        } }
    }
}

/// Shows one of several, by buttons in the header bar.
@MainActor
struct Tabs {
    let stack = Stack(), group: ToggleGroup
    init(_ pages: [(String, Widget)], selected: Int = 0, _ changed: @escaping @MainActor (Int) -> Void = { _ in }) {
        let s = stack
        for (n, w) in pages { s.add(w, name: n) }
        s.visible = pages[selected].0
        group = ToggleGroup(pages.map(\.0), selected: selected) { i in s.visible = pages[i].0; changed(i) }
        s.expand()
    }
}

/// A picture, dot by dot, as big as there's room for or so many times its size.
@MainActor
final class DotView {
    let area: DrawingArea
    private(set) var image: PlatformImage?
    var zoom: Double? { didSet { resize() } }
    /// How its dots' width compares with their height.
    var shape = 1.0 { didSet { area.queueDraw() } }
    /// Drawn over it: with the size of a dot, and where its corner is.
    var over: (@MainActor (Cairo, Double, Double) -> Void)?
    init() {
        weak var me: DotView?
        area = DrawingArea { c, w, h in me?.draw(c, Double(w), Double(h)) }
        me = self
        area.keep(self)
    }
    func show(_ i: CGImage?) {
        let old = (image?.width, image?.height)
        image = i.map { PlatformImage($0) }
        if old != (image?.width, image?.height) { resize() }
        area.queueDraw()
    }
    private func resize() {
        guard let zoom, let image else { return }
        area.contentSize(width: Int32(Double(image.width) * zoom * shape), height: Int32(Double(image.height) * zoom))
        area.queueDraw()
    }
    /// Where it is, and how big a dot is.
    func place(_ w: Double, _ h: Double) -> (x: Double, y: Double, across: Double, down: Double) {
        guard let image else { return (0, 0, 1, 1) }
        let down = zoom ?? min(w / (Double(image.width) * shape), h / Double(image.height)), across = down * shape
        return ((w - Double(image.width) * across) / 2, (h - Double(image.height) * down) / 2, across, down)
    }
    /// The dot at a point in it.
    func dot(_ x: Double, _ y: Double) -> (x: Int, y: Int)? {
        guard let image else { return nil }
        let p = place(Double(area.width), Double(area.height)), d = (Int(((x - p.x) / p.across).rounded(.down)), Int(((y - p.y) / p.down).rounded(.down)))
        return (0..<image.width).contains(d.0) && (0..<image.height).contains(d.1) ? d : nil
    }
    private func draw(_ c: Cairo, _ w: Double, _ h: Double) {
        guard let image else { return }
        let p = place(w, h)
        c.image(image, x: p.x, y: p.y, width: Double(image.width) * p.across, height: Double(image.height) * p.down, smooth: false)
        if let over { c.save(); c.translate(p.x, p.y); over(c, p.across, p.down); c.restore() }
    }
}

/// A menu where it's asked for. (A name and nothing to do is a line across.)
@MainActor
func contextMenu(_ on: Widget, _ x: Double, _ y: Double, _ items: [(String, (@MainActor () -> Void)?)]) {
    let list = Box(.vertical), menu = Popover(list)
    for (name, run) in items {
        if let run {
            let b = Button(child: Label(name).xalign(0)) { menu.dismiss(); run() }
            list.append(b.style("flat"))
        } else { list.append(Separator().margin(vertical: 4)) }
    }
    gtk_widget_set_parent(menu.widget, on.widget)
    menu.object.on("closed") { MainLoop.after(0) { if gtk_widget_get_parent(menu.widget) != nil { gtk_widget_unparent(menu.widget) } } }
    menu.show(on: on, at: x, y: y)
}

@MainActor
enum Ask {
    static var parent: Widget? { Application.shared.activeWindow.map { Widget($0) } }
    static func tell(_ title: String, _ words: String) {
        AlertDialog(title, body: words).response("ok", "_OK").defaults(default: "ok", close: "ok").present(over: parent)
    }
    static func confirm(_ title: String, _ words: String, _ action: String, _ run: @escaping @MainActor () -> Void) {
        AlertDialog(title, body: words).response("cancel", "_Cancel").response("do", action, .destructive).defaults(default: "cancel", close: "cancel")
            .choose(over: parent) { if $0 == "do" { run() } }
    }
    static func words(_ title: String, _ about: String? = nil, _ text: String, _ action: String, _ run: @escaping @MainActor (String) -> Void) {
        let e = Entry(text: text)
        gtk_entry_set_activates_default(cast(e.widget), 1)
        AlertDialog(title, body: about).extra(e).response("cancel", "_Cancel").response("do", action, .suggested).defaults(default: "do", close: "cancel")
            .choose(over: parent) { if $0 == "do" { run(e.text) } }
        e.grabFocus()
        e.selectAll()
    }
}

extension Cairo {
    /// Fills what's been drawn, from one colour to another.
    func shade(_ a: (Double, Double), _ b: (Double, Double), _ colours: [(Paint, Double)]) {
        let p = cairo_pattern_create_linear(a.0, a.1, b.0, b.1)
        for (i, c) in colours.enumerated() { cairo_pattern_add_color_stop_rgba(p, Double(i) / Double(max(1, colours.count - 1)), c.0.r, c.0.g, c.0.b, c.1) }
        cairo_set_source(context, p)
        cairo_fill(context)
        cairo_pattern_destroy(p)
    }
    func paint(_ p: Paint, _ a: Double = 1) { color(p.r, p.g, p.b, a) }
}

extension Widget {
    /// On a card of its own.
    @MainActor func carded() -> Widget { Box(.vertical) { self }.style("card").margin(bottom: 10) }
}
