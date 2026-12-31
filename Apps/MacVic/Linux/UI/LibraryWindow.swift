import VicKit
import CGtk
import Foundation

@MainActor
enum LibraryWindow {
    private static var library: GameLibrary { .shared }
    private static let shelves = ["My Games", "Included", "Classics"]

    static func make(shelf first: Int? = nil) -> Window {
        var search = "", shelf = first ?? (library.games.isEmpty ? 1 : 0)
        let body = Box(.vertical, spacing: 20).margin(24), scroller = ScrolledWindow(body).expand()
        let toasts = ToastOverlay(scroller)
        func matches(_ s: String) -> Bool { search.isEmpty || s.localizedCaseInsensitiveContains(search) }
        func fill() {
            body.set {
                switch shelf {
                case 0: games(matches, searching: !search.isEmpty, choose)
                case 1: included(matches)
                default: classics(matches, choose)
                }
            }
        }
        weak var tabs: ToggleGroup?
        func add(_ u: [URL]) {
            Task { @MainActor in
                let n = await library.add(u)
                if n > 0 { shelf = 0; tabs?.selected = 0; fill() }
                toasts.show(n == 0 ? "No new games there" : n == 1 ? "Added a game" : "Added \(n) games")
            }
        }
        func choose() {
            // (GTK asks for files or for a folder, and not for either.)
            Platform.chooseSeveral(Machine.mediaTypes, "Choose discs, tapes, cartridges or programs", add)
        }
        let group = ToggleGroup(shelves, selected: shelf) { shelf = $0; fill() }
        tabs = group
        let bar = HeaderBar(title: group)
        let menu = Menu(entries: [MenuItem("Add Games…", "win.add"), MenuItem("Add a Folder of Them…", "win.add-folder")])
        let plus = MenuButton(icon: "list-add-symbolic", menu: menu).tooltip("Add discs, tapes and cartridges, or folders of them"), busy = Spinner()
        busy.track { busy.isVisible = library.adding }
        let find = SearchEntry(placeholder: "Search") { search = $0; fill() }
        bar.start(plus).start(busy).end(find)
        let w = toolWindow("Game Library", 980, 700, header: bar, toasts)
        w.minimumSize(width: 620, height: 440)
        w.action("add") { choose() }
        w.action("add-folder") { FileDialogs.chooseFolder(title: "Choose a folder of discs, tapes and cartridges") { if let u = $0 { add([u]) } } }
        body.track { _ = (library.games, library.recent); MainLoop.after(0) { fill() } }
        fill()
        scroller.onDropFiles { u, _, _ in add(u); return true }
        return w
    }

    // MARK: Shelves

    private static func wall(_ tiles: [Widget]) -> Widget {
        let f = FlowBox(spacing: 20, minColumns: 2, maxColumns: 12)
        gtk_flow_box_set_homogeneous(cast(f.widget), 1)
        f.set(tiles)
        return f.align(vertical: GTK_ALIGN_START)
    }
    private static func tile(_ title: String, _ detail: String, _ cover: Cover, _ play: @escaping () -> Void) -> Button {
        Button(child: Box(.vertical, spacing: 6) {
            cover
            Label(title, style: "heading").xalign(0).wrap().lines(2).ellipsize().maxWidthChars(18)
            Label(detail, style: "caption", "dim-label").xalign(0).ellipsize().maxWidthChars(18)
        }, play).style("flat", "tile").accessibleLabel(title).align(horizontal: GTK_ALIGN_START, vertical: GTK_ALIGN_START)
    }
    private static func heading(_ s: String, _ about: String) -> Widget {
        Box(.vertical, spacing: 6) { Label(s, style: "title-1").xalign(0); Label(about, style: "dim-label").xalign(0).wrap() }
    }

    @WidgetList private static func games(_ matches: (String) -> Bool, searching: Bool, _ choose: @escaping () -> Void) -> [Widget] {
        if library.games.isEmpty {
            StatusPage(icon: "media-floppy-symbolic", title: "No games yet", description: "Drag your discs, tapes and cartridges here, or a folder of them: D64, D71, D81, G64, TAP, T64, CRT, A0, PRG, or ZIPs of them. They stay where they are.",
                       child: Button("Add Games…", choose).style("pill", "suggested-action").align(horizontal: GTK_ALIGN_CENTER)).expand()
        }
        let recent = Array(library.recent.prefix(5))
        if !recent.isEmpty, !searching, library.games.count > 5 {
            Label("Played Lately", style: "title-2").xalign(0)
            wall(recent.map(game))
            Label("Everything", style: "title-2").xalign(0)
        }
        wall(library.games.filter { matches($0.title + " " + $0.kindName) }.map(game))
    }
    private static func game(_ g: Game) -> Widget {
        let b = tile(g.title, g.exists ? g.kindName : "Its file has moved", Cover(.of(g), size: 168, dim: !g.exists)) { if g.exists { Machine.shared.open(g.url) } }
        b.onContextClick { x, y in
            var l: [(String, (@MainActor () -> Void)?)] = []
            if g.exists { l.append(("Play", { Machine.shared.open(g.url) })) }
            l += [("", nil), ("Rename…", { Ask.words("Rename", nil, g.title, "_Rename") { if !$0.isEmpty { library.rename(g, $0) } } }),
                  ("Choose Cover…", { Platform.choose(Platform.pictures) { u in if let i = Platform.image(at: u) { library.setCover(g, i) } } })]
            if library.cover(g) != nil { l.append(("Remove Cover", { library.setCover(g, nil) })) }
            l += [("Show in Files", { Platform.reveal(g.url) }), ("", nil), ("Remove from Library", { library.remove(g) })]
            contextMenu(b, x, y, l)
        }
        b.onDropFiles { u, _, _ in
            guard let i = u.lazy.compactMap({ Platform.image(at: $0) }).first else { return false }
            library.setCover(g, i)
            return true
        }
        return b
    }

    @WidgetList private static func included(_ matches: (String) -> Bool) -> [Widget] {
        heading("Included", "Written for \(App.name), to play with and to take apart.")
        wall(Included.all.filter { matches($0.title + $0.detail) }.map { p in
            let play = { if let u = p.url { Machine.shared.open(u) } }
            let b = tile(p.title, p.detail, Cover(.drawn(title: p.title, detail: p.detail, hue: p.hue), size: 168), play).tooltip(p.about)
            b.onContextClick { x, y in
                contextMenu(b, x, y, [("Run", play)] + (p.file.hasSuffix(".asm") ? [("Run in the Debugger", { if let u = p.url { Machine.shared.debug(u) } })] : []) + [("Save a Copy…", { save(p) })])
            }
            return b
        })
    }

    private static func save(_ p: Included) {
        Platform.save(as: p.file) { to in
            guard let from = p.url else { return }
            do { try Data(contentsOf: from).write(to: to) } catch { Ask.tell("Game Library", error.localizedDescription) }
        }
    }

    @WidgetList private static func classics(_ matches: (String) -> Bool, _ choose: @escaping () -> Void) -> [Widget] {
        heading(Self.classicsTitle, "Twenty-five to look out in the loft. Each lights up when your own copy of it is in the library.")
        wall(Classic.all.filter { matches("\($0.title) \($0.publisher) \($0.genre)") }.map { c in
            let mine = library.owned(c)
            return tile("\(c.rank). \(c.title)", "\(c.publisher) · \(c.year)", Cover(mine.map { .of($0) } ?? .of(c), size: 168, badge: mine == nil ? nil : "✓", dim: mine == nil)) { show(c, choose) }
        })
    }
    static let classicsTitle = "VIC-20 Classics"

    private static func show(_ c: Classic, _ choose: @escaping () -> Void) {
        let mine = library.owned(c)
        let go = Button(mine == nil ? "Add My Copy…" : "Play").style("pill", "suggested-action").align(horizontal: GTK_ALIGN_START)
        let content = Box(.horizontal, spacing: 24) {
            Cover(mine.map { .of($0) } ?? .of(c), size: 220)
            Box(.vertical, spacing: 10) {
                Label("No. \(c.rank)", style: "heading", "dim-label").xalign(0)
                Label(c.title, style: "title-1").xalign(0).wrap()
                Label("\(c.publisher) · \(c.year) · \(c.genre)", style: "dim-label").xalign(0).wrap()
                Label(c.blurb).xalign(0).wrap()
                if mine == nil { Label("Got the disc, tape or cartridge? Add your own copy of it, as a file, and it’ll play from here.", style: "dim-label").xalign(0).wrap() }
                go
            }.expand(horizontal: true)
        }.margin(24)
        let d = Dialog(title: c.title, content: ToolbarView(content: content).top(HeaderBar(title: Label(""))), width: 640)
        go.onClicked { d.close(); if let mine { Machine.shared.open(mine.url) } else { choose() } }
        d.defaultWidget(go)
        d.present(over: Windows.existing(.library))
    }
}
