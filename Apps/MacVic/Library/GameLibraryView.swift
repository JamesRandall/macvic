import SwiftUI
import UniformTypeIdentifiers

/// A game's cover: its picture, or one drawn for it.
struct CoverView: View {
    let game: Game
    @State private var library = GameLibrary.shared
    var body: some View {
        if let i = library.cover(game) {
            Image(nsImage: i).resizable().aspectRatio(contentMode: .fill)
        } else if let c = game.classic {
            DrawnCover(classic: c)
        } else {
            DrawnCover(title: game.title, detail: game.kindName, hue: Double(abs(game.title.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) % 997 })) / 997)
        }
    }
}

/// A cover with no picture: the title on shapes in its own colour.
struct DrawnCover: View {
    let title: String, detail: String, hue: Double
    init(title: String, detail: String, hue: Double) { (self.title, self.detail, self.hue) = (title, detail, hue) }
    init(classic c: Classic) { self.init(title: c.title, detail: "\(c.publisher) · \(c.year)", hue: c.hue) }

    var body: some View {
        GeometryReader { g in
            let s = g.size.width
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: [Color(hue: hue, saturation: 0.7, brightness: 0.55), Color(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.85, brightness: 0.16)], startPoint: .topTrailing, endPoint: .bottomLeading)
                Canvas { c, size in
                    // A creature in big pixels, the same on both sides, and always the same for the same title.
                    var seed = title.utf8.reduce(UInt64(hue * 9973) &+ 17) { $0 &* 31 &+ UInt64($1) }
                    func next() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 40) / Double(1 << 24) }
                    let p = size.width / 16, rows = Int(size.height / p) + 1
                    for y in 0..<rows where y % 2 == 0 {
                        c.fill(Path(CGRect(x: 0, y: Double(y) * p, width: size.width, height: p)), with: .color(.white.opacity(0.025)))
                    }
                    for y in 0..<9 {
                        for x in 0..<5 where next() < 0.72 - Double(x) * 0.07 - abs(Double(y) - 4) * 0.05 {
                            let bright = next()
                            let k = Color(hue: (hue + (bright > 0.75 ? 0.12 : 0)).truncatingRemainder(dividingBy: 1), saturation: 0.3 + bright * 0.4, brightness: 1).opacity(0.3 + bright * 0.4)
                            for column in Set([8 + x, 7 - x]) {
                                c.fill(Path(CGRect(x: Double(column) * p, y: Double(y + 2) * p, width: p + 0.3, height: p + 0.3)), with: .color(k))
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: s * 0.02) {
                    Text(title).font(.system(size: s * 0.115, weight: .heavy, design: .rounded)).lineLimit(4).minimumScaleFactor(0.6)
                    if s > 100 { Text(detail).font(.system(size: s * 0.055, weight: .medium)).opacity(0.7).lineLimit(1) }
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.4), radius: 3)
                .padding(s * 0.08)
            }
        }
    }
}

struct GameLibraryView: View {
    enum Shelf: String, CaseIterable, Identifiable { case games = "My Games", included = "Included", classics = "Classics"; var id: Self { self } }
    @State private var library = GameLibrary.shared
    @State private var shelf = GameLibrary.shared.games.isEmpty ? Shelf.included : .games
    @State private var search = ""
    @State private var picked: Classic?
    @State private var renaming: Game?
    @State private var newName = ""
    @State private var over = false
    @State private var message: String?
    private let columns = [GridItem(.adaptive(minimum: 158, maximum: 210), spacing: 20, alignment: .top)]

    init(shelf: Shelf? = nil) { if let shelf { _shelf = State(initialValue: shelf) } }

    private func matches(_ s: String) -> Bool { search.isEmpty || s.localizedCaseInsensitiveContains(search) }

    var body: some View {
        ScrollView {
            switch shelf {
            case .games: games
            case .included: included
            case .classics: classics
            }
        }
        .frame(minWidth: 620, minHeight: 440)
        .background(LinearGradient(colors: [Cream.ivory.opacity(0.1), .clear], startPoint: .top, endPoint: .center))
        .overlay { if over { RoundedRectangle(cornerRadius: 12).strokeBorder(.tint, lineWidth: 4).padding(6) } }
        .overlay(alignment: .bottom) { if let message { Text(message).padding(.horizontal, 16).padding(.vertical, 9).glassEffect().padding(20) } }
        .navigationTitle("Game Library")
        .searchable(text: $search, prompt: "Search")
        .toolbar {
            ToolbarItem(placement: .principal) { Picker("Shelf", selection: $shelf) { ForEach(Shelf.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented) }
            ToolbarItem { if library.adding { ProgressView().controlSize(.small) } }
            ToolbarItem { Button { choose() } label: { Label("Add Games…", systemImage: "plus") }.help("Add discs, tapes and cartridges, or folders of them") }
        }
        .dropDestination(for: URL.self) { urls, _ in add(urls); return true } isTargeted: { over = $0 }
        .sheet(item: $picked) { c in ClassicSheet(classic: c) { choose() } }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Title", text: $newName)
            Button("Rename") { if let g = renaming, !newName.isEmpty { library.rename(g, newName) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: My Games

    private var games: some View {
        VStack(alignment: .leading, spacing: 22) {
            if library.games.isEmpty {
                ContentUnavailableView {
                    Label("No games yet", systemImage: "opticaldisc")
                } description: {
                    Text("Drag your discs, tapes and cartridges here, or a folder of them: D64, D71, D81, G64, TAP, T64, CRT, A0, PRG, or ZIPs of them. They stay where they are.")
                } actions: { Button("Add Games…") { choose() }.buttonStyle(.borderedProminent) }
                    .padding(.top, 80).frame(maxWidth: .infinity)
            }
            let recent = library.recent.prefix(5)
            if !recent.isEmpty, search.isEmpty, library.games.count > 5 {
                Text("Played Lately").font(.title2.bold())
                LazyVGrid(columns: columns, alignment: .leading, spacing: 24) { ForEach(recent) { tile($0) } }
                Text("Everything").font(.title2.bold())
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 24) { ForEach(library.games.filter { matches($0.title + " " + $0.kindName) }) { tile($0) } }
        }
        .padding(24)
    }

    private func tile(_ g: Game) -> some View {
        return GameTile(title: g.title, detail: g.exists ? g.kindName : "Its file has moved", badge: nil, dim: !g.exists) {
            CoverView(game: g)
        } action: { if g.exists { Machine.shared.open(g.url) } }
        .contextMenu {
            Button("Play") { Machine.shared.open(g.url) }.disabled(!g.exists)
            Divider()
            Button("Rename…") { newName = g.title; renaming = g }
            Button("Choose Cover…") { chooseCover(g) }
            if library.cover(g) != nil { Button("Remove Cover") { library.setCover(g, nil) } }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([g.url]) }
            Divider()
            Button("Remove from Library", role: .destructive) { library.remove(g) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let i = urls.lazy.compactMap({ NSImage(contentsOf: $0) }).first else { add(urls); return true }
            library.setCover(g, i)
            return true
        }
    }

    // MARK: Classics

    private var classics: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("VIC-20 Classics").font(.largeTitle.bold())
                Text("Twenty-five to look out in the loft. Each lights up when your own copy of it is in the library.").foregroundStyle(.secondary)
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 24) {
                ForEach(Classic.all.filter { matches("\($0.title) \($0.publisher) \($0.genre)") }) { c in
                    let mine = library.owned(c)
                    GameTile(title: "\(c.rank). \(c.title)", detail: "\(c.publisher) · \(String(c.year))", badge: mine == nil ? nil : "checkmark", dim: mine == nil) {
                        if let mine { CoverView(game: mine) } else { DrawnCover(classic: c) }
                    } action: { picked = c }
                }
            }
        }
        .padding(24)
    }

    // MARK: Included

    private var included: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Included").font(.largeTitle.bold())
                Text("Written for MacVic, to play with and to take apart.").foregroundStyle(.secondary)
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 24) {
                ForEach(Included.all.filter { matches($0.title + $0.detail) }) { p in
                    GameTile(title: p.title, detail: p.detail, badge: nil, dim: p.url == nil) {
                        DrawnCover(title: p.title, detail: p.detail, hue: p.hue)
                    } action: { if let u = p.url { Machine.shared.open(u) } }
                    .help(p.about)
                    .contextMenu {
                        Button("Run") { if let u = p.url { Machine.shared.open(u) } }
                        if p.file.hasSuffix(".asm") { Button("Run in the Debugger") { if let u = p.url { Machine.shared.debug(u) } } }
                        Button("Save a Copy…") { save(p) }
                    }
                }
            }
        }
        .padding(24)
    }
    private func save(_ p: Included) {
        let s = NSSavePanel()
        s.nameFieldStringValue = p.file
        if let from = p.url, s.runModal() == .OK, let u = s.url { try? FileManager.default.removeItem(at: u); try? FileManager.default.copyItem(at: from, to: u) }
    }

    // MARK: Adding

    private func add(_ urls: [URL]) {
        Task {
            let n = await library.add(urls)
            if n > 0 { shelf = .games }
            message = n == 0 ? "No new games there" : n == 1 ? "Added a game" : "Added \(n) games"
            try? await Task.sleep(for: .seconds(2))
            message = nil
        }
    }
    private func choose() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.allowsMultipleSelection = true
        p.allowedContentTypes = (Machine.mediaTypes.compactMap { UTType(filenameExtension: $0) }) + [.folder]
        p.message = "Choose discs, tapes, cartridges or programs, or folders of them"
        if p.runModal() == .OK { add(p.urls) }
    }
    private func chooseCover(_ g: Game) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        if p.runModal() == .OK, let u = p.url, let i = NSImage(contentsOf: u) { library.setCover(g, i) }
    }
}

private struct GameTile<Cover: View>: View {
    let title: String, detail: String, badge: String?, dim: Bool
    @ViewBuilder var cover: Cover
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Color.clear.aspectRatio(0.8, contentMode: .fit)
                    .overlay { cover.saturation(dim ? 0.35 : 1).opacity(dim ? 0.6 : 1) }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(alignment: .topTrailing) {
                        if let badge { Image(systemName: badge).font(.caption.bold()).padding(7).background(.tint, in: Circle()).foregroundStyle(.white).padding(8) }
                    }
                    .shadow(color: .black.opacity(hovering ? 0.45 : 0.25), radius: hovering ? 12 : 5, y: hovering ? 6 : 3)
                    .scaleEffect(hovering ? 1.03 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.callout.weight(.semibold)).lineLimit(2)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.snappy(duration: 0.18), value: hovering)
    }
}

private struct ClassicSheet: View {
    let classic: Classic
    let add: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let mine = GameLibrary.shared.owned(classic)
        HStack(alignment: .top, spacing: 24) {
            Group { if let mine { CoverView(game: mine) } else { DrawnCover(classic: classic) } }
                .frame(width: 220, height: 275).clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 10) {
                Text("No. \(classic.rank)").font(.headline).foregroundStyle(.secondary)
                Text(classic.title).font(.title.bold()).fixedSize(horizontal: false, vertical: true)
                Text("\(classic.publisher) · \(String(classic.year)) · \(classic.genre)").foregroundStyle(.secondary)
                Text(classic.blurb).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if mine == nil {
                    Text("Got the disc, tape or cartridge? Add your own copy of it, as a file, and it’ll play from here.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Spacer()
                    Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                    if let mine {
                        Button("Play") { dismiss(); Machine.shared.open(mine.url) }.keyboardShortcut(.defaultAction)
                    } else {
                        Button("Add My Copy…") { dismiss(); add() }.keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 640)
    }
}
