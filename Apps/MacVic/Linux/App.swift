import VicKit
import CGtk
import Foundation

/// MacVic on Linux: a GNOME app (GTK 4 and libadwaita), one at a time, so
/// files opened again go to the one that's running. (The Mac's is UI/MacVicApp.swift.)
@MainActor
enum App {
    nonisolated static let name = "MacVic", id = "com.accidentalfish.MacVic", command = "macvic"
    static let repository = "JamesRandall/macvic"
    /// What the shortcuts have in place of the Mac's Command key.
    /// (Not Ctrl, which is the Vic's CONTROL.)
    static let key = "<Alt>"
    static let about = "A Commodore VIC-20 emulator, free under the GPL.\n\nIt comes with a KERNAL written for it, characters from the MEGA65 project’s Open ROMs, and Microsoft’s own 6502 BASIC. There’s nothing of Commodore’s in it, nor any connection. Thanks to everyone who worked out how the machine really behaves, and wrote it down."
    static let keywords = "Commodore VIC-20 Vic Emulator"

    static func main() -> Int32 {
        MainLoop.install()
        let app = Application(id: AppSettings.isSelfTest ? id + ".SelfTest" : id)
        app.onStartup {
            app.followSystemAppearance()
            Styles.install()
            Commands.install()
            _ = InputCenter.shared
            AppAgent.shared.start()
            Updates.start()
        }
        app.onActivate {
            if let w = app.windows.first { gtk_window_present(w) } else { first() }
        }
        app.onOpen { urls in
            guard let u = urls.first(where: Machine.canOpen) else { if app.windows.isEmpty { first() }; return }
            Machine.shared.open(u)
        }
        app.onShutdown { Machine.shared.switchOff(); AppSettings.store.synchronize() }
        return app.run(CommandLine.arguments)
    }

    private static func first() {
        switch LaunchScreen.preference {
        case .welcome: Windows.open(.welcome)
        case .console: Windows.open(.console)
        case .library: Windows.open(.library)
        }
        if WhatsNew.shouldShowOnLaunch() { MainLoop.after(0.5) { Windows.open(.whatsNew) } }
        if AppSettings.isSelfTest, ProcessInfo.processInfo.environment["MACVIC_AGENT_SOCKET"] == nil { SelfTest.start() }
    }
}

/// The app's windows, opened from anywhere: one of each.
extension Windows {
    private static var there: [ID: Window] = [:]
    static func existing(_ id: ID) -> Window? { there[id] }

    static func open(_ id: ID) {
        if let w = there[id] { return w.present() }
        let w = make(id)
        there[id] = w
        Commands.shortcuts(w)
        w.onCloseRequest {
            // With the welcome screen as the opening screen, it's a place to come back to: closing the last other window brings it back.
            if id != .welcome, there.count == 1, LaunchScreen.preference == .welcome, !AppSettings.isSelfTest { open(.welcome) }
            return false
        }
        w.onDestroy { there[id] = nil }
        w.onActiveChanged { _ in
            // (Going from one of its windows to another isn't leaving it.)
            MainLoop.after(0.2) { Machine.shared.background(!there.values.contains { $0.isActive }) }
        }
        w.present()
    }
    static func dismiss(_ id: ID) { there[id]?.close() }

    private static func make(_ id: ID) -> Window {
        switch id {
        case .welcome: WelcomeWindow.make()
        case .console: ConsoleWindow.make()
        case .library: LibraryWindow.make()
        case .tape: TapeWindow.make()
        case .disc: DiscWindow.make()
        case .hardware: HardwareWindow.make()
        case .roms: ROMsWindow.make()
        case .printer: PrintCentreWindow.make()
        case .basic: BasicWindow.make()
        case .debugger: DebuggerWindow.make()
        case .graphics: GraphicsWindow.make()
        case .agentSetup: AgentWindows.setup()
        case .agentLog: AgentWindows.log()
        case .whatsNew: WhatsNewWindow.make()
        }
    }
}

/// Everything the menus and shortcuts do.
@MainActor
struct Command {
    let id: String, title: () -> String, keys: [String], on: () -> Bool, ticked: (() -> Bool)?, run: () -> Void
    init(_ id: String, _ title: @autoclosure @escaping () -> String, _ keys: String..., when on: @autoclosure @escaping () -> Bool = true, ticked: (() -> Bool)? = nil, _ run: @escaping () -> Void) {
        (self.id, self.title, self.keys, self.on, self.ticked, self.run) = (id, title, keys, on, ticked, run)
    }
    /// For a menu.
    var item: MenuEntry { MenuItem(title(), "app." + id, accel: keys.first) }
}

@MainActor
enum Commands {
    private static var m: Machine { .shared }
    private static var s: AppSettings { .shared }
    private static func cmd(_ k: String) -> String { App.key + k }

    static let all: [Command] = [
        Command("open", "Open…", cmd("o")) { m.openFile() },
        Command("library", "Game Library", cmd("l")) { Windows.open(.library) },
        Command("clear-recent", "Clear Recent", when: !s.recent.isEmpty) { s.recent = [] },
        Command("insert-tape", "Put In a Tape…", cmd("t"), when: m.isOn) { m.insertTape() },
        Command("insert-a", "Put a Disc in Drive 8…", when: m.isOn) { m.insertDisc(0) },
        Command("insert-b", "Put a Disc in Drive 9…", when: m.isOn && s.drive9) { m.insertDisc(1) },
        Command("new-disc", "New Disc…", cmd("<Shift>n"), when: m.isOn) { m.newDisc(0) },
        Command("new-disc-b", "New Disc…", when: m.isOn) { m.newDisc(1) },
        Command("eject-tape", "Eject Tape", when: m.isOn && m.tape != nil) { m.deck("eject") },
        Command("eject-a", "Eject Drive 8", when: m.isOn && m.discs[0] != nil) { m.ejectDisc(0) },
        Command("eject-b", "Eject Drive 9", when: m.isOn && m.discs[1] != nil) { m.ejectDisc(1) },
        Command("insert-cartridge", "Plug In a Cartridge…") { m.insertCartridge() },
        Command("eject-cartridge", "Pull Out the Cartridge", when: m.isOn && m.cartridge != nil) { m.ejectCartridge() },
        Command("quick-save", "Quick Save", cmd("s"), when: m.isOn) { m.quickSave() },
        Command("quick-load", "Quick Load", cmd("<Control>s"), when: m.isOn) { m.quickLoad() },
        Command("save-state", "Save State As…", when: m.isOn) { m.saveStateAs() },
        Command("load-state", "Load State…") { m.loadStateFrom() },
        Command("screenshot", "Save Screenshot", cmd("<Shift>s"), when: m.isOn) { m.screenshot() },
        Command("copy-screenshot", "Copy Screenshot", cmd("<Shift>c"), when: m.isOn) { m.copyScreenshot() },
        Command("record", m.recording == nil ? "Record Movie" : "Stop Recording", cmd("<Shift>r"), when: m.isOn) { m.toggleRecording() },
        Command("copy-text", "Copy the Screen’s Text", cmd("c"), when: m.isOn) { m.copyText() },
        Command("paste", "Paste, by Typing It", cmd("v"), when: m.isOn) { m.paste() },
        Command("stop-typing", "Stop Typing", when: m.isOn) { m.stopTyping() },
        Command("green", "Green Screen", ticked: { s.greenScreen }) { s.greenScreen.toggle(); m.optionsChanged() },
        Command("size-1", "Actual Size", cmd("1"), when: m.isOn) { ConsoleWindow.size(1) },
        Command("size-2", "Double Size", cmd("2"), when: m.isOn) { ConsoleWindow.size(2) },
        Command("size-3", "Triple Size", cmd("3"), when: m.isOn) { ConsoleWindow.size(3) },
        Command("full-screen", "Full Screen", "F11") { ConsoleWindow.toggleFullScreen() },
        Command("pause", m.paused ? "Resume" : "Pause", cmd("p"), when: m.isOn) { m.togglePause() },
        Command("speed", "Full Speed", cmd("<Shift>f"), when: m.isOn, ticked: { m.fullSpeed }) { m.toggleSpeed() },
        Command("back-1", "Back 1 Second", when: m.isOn && s.rewindEnabled) { m.rewind(1) },
        Command("back-5", "Back 5 Seconds", cmd("bracketleft"), when: m.isOn && s.rewindEnabled) { m.rewind(5) },
        Command("back-30", "Back 30 Seconds", when: m.isOn && s.rewindEnabled) { m.rewind(30) },
        Command("timeline", "Rewind…", cmd("<Control>bracketleft"), when: m.isOn && s.rewindEnabled) { Windows.open(.console); m.showingTimeline = true },
        Command("reset", "Reset", cmd("r"), when: m.isOn) { m.reset() },
        Command("power", "Power Cycle", cmd("<Control>r"), when: m.isOn) { m.powerCycle() },
        Command("freeze", "Press the Cartridge’s Button", cmd("<Shift>z"), when: m.hasButton) { m.freeze() },
        Command("tape", "Datasette", cmd("<Control>t")) { Windows.open(.tape) },
        Command("discs", "Discs", cmd("<Control>d")) { Windows.open(.disc) },
        Command("printer", "Print Centre", cmd("<Control>p")) { Windows.open(.printer) },
        Command("hardware", "Hardware", cmd("<Shift>h")) { Windows.open(.hardware) },
        Command("roms", "ROMs") { Windows.open(.roms) },
        Command("joystick", "Joystick on the Keyboard", cmd("j"), ticked: { s.keyboardJoystick }) { s.keyboardJoystick.toggle(); InputCenter.shared.releaseKeys() },
        Command("fast-loading", "Load at Full Speed", ticked: { s.fastLoading }) { s.fastLoading.toggle(); m.optionsChanged() },
        Command("mute", "Mute", cmd("<Control>m"), ticked: { s.muted }) { s.muted.toggle(); m.applyVolume() },
        Command("debugger", "Debugger", cmd("d"), when: m.isOn) { Windows.open(.debugger) },
        Command("basic", "BASIC", cmd("b"), when: m.isOn) { Windows.open(.basic) },
        Command("graphics", "Graphics", cmd("<Shift>d"), when: m.isOn) { Windows.open(.graphics) },
        // (Their keys only work in the Debugger's window: it has them itself. Here they'd be taken from the Vic, which has function keys of its own.)
        Command("step-over", "Step Over", when: m.isOn) { m.debugger.step("over") },
        Command("step-into", "Step Into", when: m.isOn) { m.debugger.step("into") },
        Command("step-out", "Step Out", when: m.isOn) { m.debugger.step("out") },
        Command("step-frame", "Next Frame", when: m.isOn) { m.debugger.step("frame") },
        Command("step-line-over", "Next Source Line", when: m.isOn) { m.debugger.step("line_over") },
        Command("step-line", "Into Source Line", when: m.isOn) { m.debugger.step("line") },
        Command("step-scanline", "Next Scanline", when: m.isOn) { m.debugger.step("scanline") },
        Command("step-interrupt", "Next Interrupt", when: m.isOn) { m.debugger.step("interrupt") },
        Command("step-basic", "Next BASIC Statement", when: m.isOn && m.debugger.basicLine > 0) { m.debugger.step("basic") },
        Command("step-back", "Step Back", when: m.isOn) { m.debugger.goBack("back") },
        Command("run-back", "Run Backwards to Breakpoint", when: m.isOn) { m.debugger.goBack("reverse_continue") },
        Command("load-symbols", "Load Symbols…", when: m.isOn) { m.debugger.loadSymbols() },
        Command("forget-symbols", "Forget Symbols", when: m.isOn && m.debugger.symbolCount > 0) { m.debugger.run("clear_symbols") },
        Command("connect-agent", "Connect an AI Agent…") { Windows.open(.agentSetup) },
        Command("agent-log", "Activity Log") { Windows.open(.agentLog) },
        Command("welcome", "Welcome to \(App.name)") { Windows.open(.welcome) },
        Command("preferences", "Preferences", cmd("comma")) { SettingsWindow.show() },
        Command("shortcuts", "Keyboard Shortcuts", cmd("question")) { ShortcutsWindow.show() },
        Command("whats-new", "What’s New") { Windows.open(.whatsNew) },
        Command("check-updates", "Check for Updates…") { Updates.check() },
        Command("about", "About \(App.name)") { AboutWindow.show() },
        Command("quit", "Quit", cmd("q")) { Application.shared.quit() },
    ]
    private static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    static func item(_ id: String) -> MenuEntry { byID[id]!.item }
    static func items(_ ids: String...) -> [MenuEntry] { ids.map(item) }
    static func isOn(_ id: String) -> Bool { byID[id]!.on() }

    static func install() {
        let map = OpaquePointer(Application.shared.app), object = Application.shared.object
        for c in all {
            let a = c.ticked.map { t in Action(toggle: c.id, isOn: t()) { _ in c.run() } } ?? Action(c.id) { c.run() }
            g_action_map_add_action(map, a.gAction)
            object.track { a.isEnabled = c.on(); if let t = c.ticked { a.isOn = t() } }
        }
        func choice(_ name: String, _ value: @escaping () -> String, _ set: @escaping (String) -> Void) {
            let a = Action(choice: name, value: value()) { if $0 != value() { set($0) } }
            g_action_map_add_action(map, a.gAction)
            object.track { a.value = value() }
        }
        choice("display", { s.displayStyle.rawValue }) { s.displayStyle = DisplayStyle(rawValue: $0) ?? .crt }
        choice("mouse", { s.mouse.rawValue }) { s.mouse = MouseMode(rawValue: $0) ?? .none; InputCenter.shared.releaseKeys() }
        choice("memory", { s.memory }) { s.memory = $0; m.hardwareChanged() }
        for (name, run) in [("open-path", { m.open(URL(fileURLWithPath: $0)) }), ("insert-side", { m.insert(URL(fileURLWithPath: $0)) }), ("insert-side-b", { m.insert(URL(fileURLWithPath: $0), drive: 1) }),
                            ("save-slot", { m.quickSave(Int($0) ?? 1) }), ("load-slot", { m.quickLoad(Int($0) ?? 1) })] as [(String, @MainActor (String) -> Void)] {
            let a = Action(about: name, run)
            g_action_map_add_action(map, a.gAction)
            if name != "open-path" { object.track { a.isEnabled = m.isOn } }
        }
    }

    /// They're each window's own, heard as a key comes back up from what has the keyboard: so that a text field keeps its own.
    static func shortcuts(_ w: Window) {
        w.shortcuts(all.filter { !$0.keys.isEmpty }.map { ("app." + $0.id, $0.keys) } + [("window.close", [App.key + "w", "<Control>w"])])
    }

    // MARK: Menus

    static var recent: [MenuEntry] { s.recent.prefix(10).map { MenuItem(GameLibrary.tidy((($0 as NSString).lastPathComponent as NSString).deletingPathExtension), "app.open-path", target: $0) } }
    static var states: [MenuEntry] {
        [MenuSection { for i in 1..<5 { MenuItem("Save to Slot \(i)", "app.save-slot", target: "\(i)") } },
         MenuSection { for i in 1..<5 { MenuItem("Load Slot \(i)", "app.load-slot", target: "\(i)") } },
         MenuSection { items("save-state", "load-state") }]
    }
    /// The other sides of what's in, to turn it over.
    private static func sides(_ media: Machine.Media?, _ action: String) -> [MenuEntry] {
        m.otherSides(media).map { MenuItem(($0 == media?.url ? "✓ " : "") + $0.deletingPathExtension().lastPathComponent, action, target: $0.path) }
    }
    static var media: [MenuEntry] {
        [MenuSection { item("open") },
         MenuSection { item("insert-tape"); sides(m.tape, "app.insert-side"); item("eject-tape") },
         MenuSection {
             Submenu("Drive 8") { item("insert-a"); item("new-disc"); sides(m.discs[0], "app.insert-side"); item("eject-a") }
             Submenu("Drive 9") { item("insert-b"); item("new-disc-b"); sides(m.discs[1], "app.insert-side-b"); item("eject-b") }
         },
         MenuSection { items("insert-cartridge", "eject-cartridge") },
         MenuSection("Recent") { recent }]
    }
    /// How much memory's plugged in.
    static var memory: [MenuEntry] { (MemoryChoice.all + (s.memory == "blocks" ? ["blocks"] : [])).map { MenuItem(MemoryChoice.title($0), "app.memory", target: $0) } }
    static var display: [MenuEntry] {
        [MenuSection { for d in DisplayStyle.allCases { MenuItem(d.name, "app.display", target: d.rawValue) } },
         MenuSection { item("green") },
         MenuSection { items("size-1", "size-2", "size-3", "full-screen") }]
    }
    /// The one behind the button with three lines.
    static var main: [MenuEntry] {
        [MenuSection {
             Submenu("Discs and Tapes") { media; MenuSection { items("library", "clear-recent") } }
             Submenu("States and Pictures") { MenuSection { items("quick-save", "quick-load") }; Submenu("Slots") { states }; MenuSection { items("screenshot", "copy-screenshot", "record") } }
             Submenu("Text") { items("copy-text", "paste", "stop-typing") }
             Submenu("View") { display }
             Submenu("Machine") {
                 MenuSection { items("pause", "speed", "mute") }
                 MenuSection { items("back-5", "timeline") }
                 MenuSection { items("reset", "power", "freeze") }
                 MenuSection { items("tape", "discs", "printer", "hardware", "roms") }
                 MenuSection { item("joystick"); Submenu("Mouse") { for d in MouseMode.allCases { MenuItem(d.name, "app.mouse", target: d.rawValue) } }; Submenu("Memory") { MenuSection { memory }; MenuSection { MenuItem("Blocks…", "app.hardware") } }; item("fast-loading") }
             }
             Submenu("Debug") {
                 MenuSection { items("debugger", "basic", "graphics") }
                 MenuSection { items("step-over", "step-into", "step-out", "step-frame") }
                 MenuSection { items("step-back", "run-back") }
                 MenuSection { items("load-symbols", "forget-symbols") }
             }
             Submenu("AI Agents") { items("connect-agent", "agent-log") }
         },
         MenuSection { items("welcome", "preferences", "shortcuts") },
         MenuSection { items("whats-new", "check-updates", "about", "quit") }]
    }
    /// A menu that keeps up with what it says.
    static func live(_ w: Widget, _ entries: @escaping () -> [MenuEntry], _ put: @escaping (Menu) -> Void) {
        var old = ""
        w.track {
            let new = entries(), now = String(describing: new)
            if now != old { old = now; put(Menu(entries: new)) }
        }
    }
}

enum Styles {
    @MainActor static func install() {
        let css = """
        .screen { background: black; }
        .badge { background: alpha(black, 0.72); color: white; border-radius: 99px; padding: 8px 14px; font-weight: 600; }
        .count { background: alpha(currentColor, 0.12); border-radius: 99px; padding: 0 7px; }
        .new { background: @accent_bg_color; color: @accent_fg_color; border-radius: 99px; padding: 2px 8px; font-weight: 700; font-size: 80%; }
        .light-label { font-size: 6.5pt; font-weight: 600; opacity: 0.6; }
        .changed { color: @error_color; }
        .off { text-decoration: line-through; color: @error_color; }
        .mono { font-family: monospace; font-size: 95%; }
        .desk { background: alpha(currentColor, 0.12); }
        .sheet { background: white; box-shadow: 0 2px 6px alpha(black, 0.3); }
        .dark-view { background: #1f1f1f; }
        .flag { min-width: 0; min-height: 0; padding: 3px 7px; font-family: monospace; font-weight: 700; font-size: 85%; }
        .flag:checked { background: @accent_bg_color; color: @accent_fg_color; }
        button.light { padding: 0 6px; min-height: 0; }
        .drop-zone { padding: 20px; border-radius: 18px; border: 2px dashed alpha(currentColor, 0.4); background: alpha(currentColor, 0.04); }
        .drop-zone:drop(active) { border-color: @accent_bg_color; background: alpha(@accent_bg_color, 0.16); box-shadow: none; }
        .found { padding: 14px; }
        .deck { background: linear-gradient(\(Look.key.css(1)), \(Look.dark.css(1))); color: white; padding: 18px; }
        .key-label { font-size: 6.5pt; font-weight: 700; }
        button.deck-key { background: \(Paint(0.22, 0.14, 0.1).css(1)); color: alpha(white, 0.85); border: 1px solid alpha(white, 0.12); border-radius: 6px; padding: 2px; }
        button.deck-key:hover { background: #5f5f5f; }
        button.deck-key.playing { background: #1a1a1a; color: #34d15a; border-color: alpha(#34d15a, 0.6); }
        button.deck-key.recording { background: #1a1a1a; color: #ff453a; border-color: alpha(#ff453a, 0.6); }
        .over { outline: 4px solid @accent_color; outline-offset: -8px; border-radius: 12px; }
        window.home { color: white; background-color: \(Look.night.css(1)); background-image: radial-gradient(circle at 5% 0%, \(Look.ivory.css(0.2)), transparent 48%), radial-gradient(circle at 100% 15%, \(Look.cyan.css(0.22)), transparent 52%), radial-gradient(circle at 50% 110%, \(Look.orange.css(0.14)), transparent 56%); }
        window.home headerbar { background: transparent; color: white; }
        .hero { font-size: 48pt; font-weight: 800; }
        .home-card { background: alpha(white, 0.055); border-radius: 18px; padding: 16px; border: 1.5px solid alpha(white, 0.08); }
        .home-card:hover { background: alpha(white, 0.085); }
        .home-card.first { border-color: \(Look.ivory.css(0.5)); } .home-card.second { border-color: \(Look.cyan.css(0.5)); } .home-card.third { border-color: \(Look.orange.css(0.5)); }
        button.first { background: \(Look.shade.css(1)); color: white; } button.second { background: \(Look.ink.css(1)); color: white; } button.third { background: \(Paint(0.75, 0.38, 0.08).css(1)); color: white; }
        button.explore { background: alpha(white, 0.05); border-radius: 12px; padding: 12px; } button.explore:hover { background: alpha(white, 0.1); }
        button.tile { padding: 6px; border-radius: 14px; }
        """
        let provider = gtk_css_provider_new()!
        gtk_css_provider_load_from_string(provider, css)
        gtk_style_context_add_provider_for_display(gdk_display_get_default(), OpaquePointer(provider), guint(GTK_STYLE_PROVIDER_PRIORITY_APPLICATION))
        if let u = Files.shared("icons", source: "Resources/Linux/icons") { gtk_icon_theme_add_search_path(gtk_icon_theme_get_for_display(gdk_display_get_default()), u.path) }
    }
}

/// A colour, for CSS and for Cairo.
struct Paint {
    let r: Double, g: Double, b: Double
    init(_ r: Double, _ g: Double, _ b: Double) { (self.r, self.g, self.b) = (r, g, b) }
    init(_ rgb: Int) { self.init(Double(rgb >> 16 & 255) / 255, Double(rgb >> 8 & 255) / 255, Double(rgb & 255) / 255) }
    init(hue: Double, saturation s: Double, brightness v: Double) {
        let f = { (n: Double) -> Double in let k = (n + hue * 6).truncatingRemainder(dividingBy: 6); return v - v * s * max(0, min(k, 4 - k, 1)) }
        self.init(f(5), f(3), f(1))
    }
    func css(_ a: Double) -> String { "rgba(\(Int(r * 255)), \(Int(g * 255)), \(Int(b * 255)), \(a))" }
}

/// MacVic's own colours: the Vic's case, its keys and its stripes, and its screen.
enum Look {
    static let ivory = Paint(0.93, 0.9, 0.82), shade = Paint(0.6, 0.53, 0.43), dark = Paint(0.23, 0.17, 0.13), key = Paint(0.31, 0.2, 0.14), orange = Paint(0.89, 0.5, 0.16), cyan = Paint(0.41, 0.84, 0.88), ink = Paint(0.18, 0.23, 0.73)
    static let night = Paint(0.11, 0.08, 0.06)
    static let stripes = [Paint(0.78, 0.2, 0.18), orange, Paint(0.93, 0.78, 0.25), Paint(0.32, 0.62, 0.3), Paint(0.2, 0.45, 0.75)]
}

/// What comes with the app: installed in its share folder, or in the source tree.
enum Files {
    static let root: URL? = {
        // (Apps/MacVic/Linux/App.swift.)
        let u = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { u, _ in u.deletingLastPathComponent() }
        return FileManager.default.fileExists(atPath: u.appendingPathComponent("Package.swift").path) ? u : nil
    }()
    static let executable = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath()
    /// Beside the executable, as scripts/install-linux.sh has it.
    static let installed: URL? = {
        let u = executable.deletingLastPathComponent().appendingPathComponent("share")
        return FileManager.default.fileExists(atPath: u.appendingPathComponent("version").path) ? u : nil
    }()
    static func shared(_ name: String, source: String) -> URL? {
        [installed?.appendingPathComponent(name), installed == nil ? root?.appendingPathComponent(source) : nil].compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
    static var version: String? {
        installed.flatMap { try? String(contentsOf: $0.appendingPathComponent("version"), encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
