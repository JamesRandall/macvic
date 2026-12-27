import VicKit
import SwiftUI

/// The first thing MacVic shows (unless Settings says otherwise): its
/// three parts, the Vic, the Game Library and the debugger, and things
/// worth trying. (After MacVic’s sisters’.)
struct WelcomeScreen: View {
    static let title = "Welcome to MacVic"
    @AppStorage(LaunchScreen.key, store: AppSettings.store) private var launch = LaunchScreen.preference
    @State private var library = GameLibrary.shared
    @State private var unseen = WhatsNew.unseen

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            hero
            HStack(alignment: .top, spacing: 18) { consoleCard; gamesCard; debugCard }
                .fixedSize(horizontal: false, vertical: true)
            explore
            footer
        }
        .padding(.horizontal, 36).padding(.top, 30).padding(.bottom, 22)
        .frame(width: 1060)
        .background(HomeBackground())
        .preferredColorScheme(.dark)
        .dropDestination(for: URL.self) { urls, _ in
            guard let u = urls.first(where: Machine.canOpen) else { return false }
            go { Machine.shared.open(u) }
            return true
        }
    }

    private func go(_ action: () -> Void) {
        action()
        Windows.dismiss?(id: Windows.ID.welcome.rawValue)
    }

    // MARK: Hero

    private var hero: some View {
        HStack(alignment: .center, spacing: 32) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Welcome to").font(.title2.weight(.medium)).foregroundStyle(.secondary)
                Text("MacVic")
                    .font(.system(size: 64, weight: .heavy, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [.white, Color(white: 0.78)], startPoint: .top, endPoint: .bottom))
                Text("The friendly computer, on your Mac: the VIC-20, the first to sell a million. Plug in a cartridge, write some BASIC, or take the whole machine apart while it runs.")
                    .font(.title3).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 470, alignment: .leading)
                KeyStripe().padding(.top, 4)
            }
            Spacer(minLength: 0)
            LiveScreen().frame(width: 380, height: 290)
        }
    }

    // MARK: The three parts

    private var consoleCard: some View {
        WelcomeCard(colour: Cream.ivory, symbol: "keyboard", title: "The Vic",
                    blurb: "5K, sixteen colours and four voices, timed to the cycle, with cartridges, tapes and discs, and as much more memory as there’s room for. Rewind when it goes wrong.") {
            CaseArt()
        } actions: {
            if let g = library.recent.first {
                Button { go { Machine.shared.open(g.url) } } label: {
                    Label("Play \(g.title)", systemImage: "play.fill").lineLimit(1).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).controlSize(.large)
                .help("The last thing you played, from the start")
            }
            Button { let m = Machine.shared; m.openFile(); if m.isOn { go {} } } label: { Label("Open a Cartridge or Tape…", systemImage: "recordingtape").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered).controlSize(.large)
                .help("CRT, A0, TAP, T64, D64, D71, D81 or G64, or a program: PRG, BAS or ASM")
            Button { go { Windows.open(.console) } } label: { Label("Switch On", systemImage: "power").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).tint(Cream.shade).controlSize(.large)
                .help("Straight to BASIC")
        }
    }

    private var gamesCard: some View {
        WelcomeCard(colour: Cream.cyan, symbol: "books.vertical", title: "Game Library",
                    blurb: "Drag in your cartridges, tapes and discs, or a whole folder of them, and they’re sorted, named and ready. With new programs to try, and a Top 25 to look out in the loft.") {
            CoverFan()
        } actions: {
            Button { go { Windows.open(.library) } } label: { Label("Browse Games", systemImage: "gamecontroller").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).tint(Cream.ink).controlSize(.large)
        }
    }

    private var debugCard: some View {
        WelcomeCard(colour: Cream.orange, symbol: "ladybug", title: "The Debugger",
                    blurb: "Step forwards, or backwards, through 6502 or BASIC. Watch memory, find the pictures in it, silence a voice, patch code as it runs, and see what’s eating the frame.") {
            CodeArt()
        } actions: {
            Button { go { Windows.open(.console); Windows.open(.basic) } } label: { Label("Edit BASIC", systemImage: "text.alignleft").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered).controlSize(.large)
            Button { go { Windows.open(.console); Windows.open(.debugger) } } label: { Label("Open the Debugger", systemImage: "hammer").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).tint(.orange).controlSize(.large)
        }
    }

    // MARK: Explore

    private var explore: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Things to Try").font(.headline).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                ExploreTile(symbol: "brain", colour: .purple, title: "Let an AI drive", detail: "Connect an agent with MCP") { Windows.open(.agentSetup) }
                ExploreTile(symbol: "sparkles.tv", colour: .orange, title: "Skyline", detail: "All in 3½K") { if let u = Included.all[0].url { go { Machine.shared.open(u) } } }
                ExploreTile(symbol: "memorychip", colour: Cream.ivory, title: "Your own Vic’s ROMs", detail: "Free ones are built in") { Windows.open(.roms) }
                ExploreTile(symbol: "gift", colour: Cream.cyan, title: "What’s new in \(WhatsNew.version)", detail: "Everything in this version", badge: unseen ? "New" : nil) {
                    unseen = false
                    Windows.open(.whatsNew)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text("When MacVic opens, show").foregroundStyle(.secondary)
            Picker("When MacVic opens, show", selection: $launch) { ForEach(LaunchScreen.allCases) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
            Spacer()
            Text("Window ▸ Welcome to MacVic brings this back.").font(.callout).foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Pieces

private struct WelcomeCard<Art: View, Actions: View>: View {
    let colour: Color
    let symbol: String
    var fallback: String?
    let title: String
    let blurb: String
    @ViewBuilder var art: Art
    @ViewBuilder var actions: Actions
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            art.frame(height: 132).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 12))
            HStack(spacing: 8) {
                Image(systemName: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) == nil ? fallback ?? "square" : symbol).foregroundStyle(colour)
                Text(title).font(.title2.weight(.bold))
            }
            Text(blurb).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            VStack(spacing: 8) { actions }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { RoundedRectangle(cornerRadius: 18).fill(.white.opacity(hovering ? 0.085 : 0.055)) }
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(LinearGradient(colors: [colour.opacity(hovering ? 0.9 : 0.45), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
        }
        .shadow(color: colour.opacity(hovering ? 0.35 : 0), radius: 22)
        .scaleEffect(hovering ? 1.012 : 1)
        .animation(.snappy(duration: 0.2), value: hovering)
        .onHover { hovering = $0 }
    }
}

private struct ExploreTile: View {
    let symbol: String, colour: Color, title: String, detail: String
    var badge: String?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.title2).foregroundStyle(colour).frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let badge { Text(badge).font(.caption.weight(.bold)).padding(.horizontal, 7).padding(.vertical, 3).background(colour, in: Capsule()) }
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(.white.opacity(hovering ? 0.09 : 0.05), in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(colour.opacity(hovering ? 0.7 : 0), lineWidth: 1.5) }
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.snappy(duration: 0.15), value: hovering)
    }
}

private struct HomeBackground: View {
    var body: some View {
        ZStack {
            Color(red: 0.11, green: 0.08, blue: 0.06)
            RadialGradient(colors: [Cream.ivory.opacity(0.2), .clear], center: UnitPoint(x: 0.05, y: 0), startRadius: 0, endRadius: 520)
            RadialGradient(colors: [Cream.cyan.opacity(0.22), .clear], center: UnitPoint(x: 1, y: 0.15), startRadius: 0, endRadius: 560)
            RadialGradient(colors: [Cream.orange.opacity(0.14), .clear], center: UnitPoint(x: 0.5, y: 1.1), startRadius: 0, endRadius: 600)
        }
        .ignoresSafeArea()
    }
}

/// The case's stripes, and some of its keys: brown, and orange for the functions.
struct KeyStripe: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Stripes().frame(width: 330, height: 15).clipShape(Capsule())
            HStack(spacing: 5) {
                key("CTRL", 44); key("V", 26); key("I", 26); key("C", 26); key("RUN\nSTOP", 34); key("RETURN", 58)
                key("f1", 36, Cream.orange); key("f3", 36, Cream.orange)
            }
        }.accessibilityHidden(true)
    }
    private func key(_ t: String, _ w: Double, _ c: Color = Cream.key) -> some View {
        Text(t).font(.system(size: t.contains("\n") ? 6.5 : 9, weight: .bold)).foregroundStyle(.white.opacity(0.92)).multilineTextAlignment(.center)
            .frame(width: w, height: 26)
            .background(c.gradient, in: RoundedRectangle(cornerRadius: 4))
            .overlay(alignment: .top) { RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.18)) }
    }
}

/// The case, with the keyboard, and its cartridge in the back: our own drawing of a cream wedge.
private struct CaseArt: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Cream.cyan.opacity(0.75), Cream.ink.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Canvas { g, size in
                let w = 272.0, h = 88.0, x = (size.width - w) / 2, y = 32.0
                g.fill(Path(ellipseIn: CGRect(x: x - 6, y: y + h - 8, width: w + 12, height: 20)), with: .color(.black.opacity(0.35)))
                g.fill(Path(roundedRect: CGRect(x: x + 168, y: y - 18, width: 74, height: 26), cornerRadius: 4), with: .linearGradient(Gradient(colors: [Cream.key, Cream.dark]), startPoint: CGPoint(x: 0, y: y - 18), endPoint: CGPoint(x: 0, y: y + 8)))
                g.fill(Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: 9), with: .linearGradient(Gradient(colors: [Color(red: 0.97, green: 0.95, blue: 0.89), Color(red: 0.8, green: 0.75, blue: 0.65)]), startPoint: CGPoint(x: x, y: y), endPoint: CGPoint(x: x, y: y + h)))
                for (i, c) in Cream.stripes.enumerated() { g.fill(Path(CGRect(x: x + 16, y: y + 9 + Double(i) * 2.4, width: 86, height: 2.4)), with: .color(c)) }
                g.fill(Path(CGRect(x: x + w - 26, y: y + 14, width: 9, height: 3)), with: .color(.red))
                g.fill(Path(roundedRect: CGRect(x: x + 14, y: y + 26, width: w - 28, height: 54), cornerRadius: 3), with: .color(Cream.dark.opacity(0.75)))
                for row in 0..<4 {
                    for k in 0..<16 { g.fill(Path(roundedRect: CGRect(x: x + 18 + Double(k) * 12.6 + Double(row) * 1.5, y: y + 29 + Double(row) * 10, width: 11.2, height: 8.8), cornerRadius: 1.5), with: .color(Cream.key)) }
                    g.fill(Path(roundedRect: CGRect(x: x + w - 38, y: y + 29 + Double(row) * 10, width: 19, height: 8.8), cornerRadius: 1.5), with: .color(Cream.orange))
                }
                g.fill(Path(roundedRect: CGRect(x: x + 60, y: y + 69, width: 110, height: 8), cornerRadius: 1.5), with: .color(Cream.key))
            }
        }.accessibilityHidden(true)
    }
}

/// Some covers, fanned out: the user's own, or the Classics'.
private struct CoverFan: View {
    @State private var library = GameLibrary.shared
    var body: some View {
        ZStack {
            LinearGradient(colors: [Cream.ink.opacity(0.9), Cream.cyan.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing)
            let mine = library.games.filter { library.cover($0) != nil }.prefix(5)
            ForEach(0..<5) { i in
                let place = Double(i) - 2
                Group {
                    if mine.count >= 5 { CoverView(game: mine[i]) } else { DrawnCover(classic: Classic.all[[5, 3, 1, 0, 7][i]]) }
                }
                .frame(width: 80, height: 100)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .shadow(color: .black.opacity(0.5), radius: 6, y: 3)
                .rotationEffect(.degrees(place * 9), anchor: .bottom)
                .offset(x: place * 42, y: abs(place) * 7 + 6)
                .zIndex(-abs(place))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Code scrolling past a breakpoint.
private struct CodeArt: View {
    static let code = ["ldx #0", "wait lda $9004", "cmp bars,x", "bne wait", "lda tint,x", "sta $900F", "sta $900E", "jsr music", "inx", "cpx #16", "bne wait", "rts"]
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.8)) { c in
            let n = Int(c.date.timeIntervalSinceReferenceDate / 0.8)
            ZStack(alignment: .leading) {
                LinearGradient(colors: [Color.orange.opacity(0.36), Color.brown.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(0..<7) { row in
                        let i = (n + row) % Self.code.count
                        HStack(spacing: 8) {
                            Circle().fill(i == 5 ? Color.red : .clear).frame(width: 8, height: 8)
                            Text(String(format: "%04X", 0x1010 + i * 3)).foregroundStyle(.white.opacity(0.35))
                            Text(Self.code[i]).foregroundStyle(row == 3 ? Color.white : .white.opacity(0.85))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .background(row == 3 ? Cream.ink : .clear)
                    }
                }
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
            }
        }
        .accessibilityHidden(true)
    }
}

/// A Vic, really running: the demo that comes with MacVic, on a television.
struct LiveScreen: View {
    @State private var host: EmulatorHost?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 50)) { _ in
            if let i = host?.published.picture.image {
                Image(decorative: i, scale: 1).resizable().interpolation(.medium)
            } else { Color.black }
        }
        .overlay {
            Canvas { g, size in
                var y = 0.0
                while y < size.height { g.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.7)), with: .color(.black.opacity(0.28))); y += 2 }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.12), lineWidth: 1) }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 19).fill(LinearGradient(colors: [Cream.ivory, Cream.shade], startPoint: .top, endPoint: .bottom)).shadow(color: .black.opacity(0.6), radius: 18, y: 8))
        .shadow(color: Cream.cyan.opacity(0.3), radius: 30)
        .accessibilityElement()
        .accessibilityLabel("A Vic running a demo with colour bars, a city and a scrolling message")
        .onAppear {
            guard host == nil, let u = Included.all[0].url, let c = try? AppSettings.makeVic() else { return }
            _ = try? c.command("options", ["rewind": false])
            _ = try? c.command("open", ["path": u.path])
            host = EmulatorHost(c, sound: false)
        }
        .onDisappear { host?.shutDown(); host = nil }
    }
}

/// What MacVic shows when it opens.
enum LaunchScreen: String, CaseIterable, Identifiable {
    case welcome, console, library
    var id: String { rawValue }
    static let key = "launchScreen"
    var title: String {
        switch self {
        case .welcome: "The Welcome Screen"
        case .console: "The Vic"
        case .library: "The Game Library"
        }
    }
    static var preference: LaunchScreen { AppSettings.store.string(forKey: key).flatMap(LaunchScreen.init) ?? .welcome }
    nonisolated static let atLaunch: LaunchScreen = AppSettings.store.string(forKey: key).flatMap(LaunchScreen.init) ?? .welcome
}

/// With the welcome screen as the opening screen, MacVic's a place to
/// come back to: closing the last other window brings it back, and closing
/// that quits.
@MainActor
enum WelcomeReturn {
    static func start() {
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let title = (note.object as? NSWindow)?.title
            MainActor.assumeIsolated {
                guard LaunchScreen.preference == .welcome, !AppSettings.isSelfTest else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    guard !NSApp.windows.contains(where: { $0.isVisible && !($0 is NSPanel) && $0.styleMask.contains(.titled) }) else { return }
                    if title == WelcomeScreen.title { NSApp.terminate(nil) } else { Windows.open(.welcome) }
                }
            }
        }
    }
}
