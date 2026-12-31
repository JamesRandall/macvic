import VicKit
import CGtk
import Foundation

/// With MACVIC_SELFTEST set to a folder, the app goes through its own
/// windows with the programs that come with it, saves a picture of each
/// there, writes results.txt, and quits. Its settings and files are its own.
@MainActor
enum SelfTest {
    private static var lines: [String] = []
    private static var folder: URL { AppSettings.selfTestFolder! }

    private static func check(_ what: String, _ ok: Bool, _ detail: String = "") {
        lines.append("\(ok ? "pass" : "FAIL")  \(what)\(detail.isEmpty ? "" : "  (\(detail))")")
        try? lines.joined(separator: "\n").write(to: folder.appendingPathComponent("results.txt"), atomically: true, encoding: .utf8)
    }
    private static func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    private static func until(_ s: Double, _ f: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(s)
        while Date() < end { if f() { return true }; await wait(0.05) }
        return f()
    }
    private static func screen() -> String { (try? Machine.shared.host?.ask { $0.screenText }) ?? "" }

    private static func shoot(_ id: Windows.ID, as name: String? = nil) async {
        guard let w = Windows.existing(id) else { return check("window \(id.rawValue)", false) }
        await shoot(w, as: name ?? id.rawValue)
    }
    private static func shoot(_ w: Widget, as name: String) async {
        let u = folder.appendingPathComponent("\(name).png")
        await Capture.writeAfterPaint(w, to: u.path)
        let size = (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0
        check("window \(name)", size > 2000, "\(w.width)x\(w.height), \(size) bytes")
    }

    static func start() {
        // (Its windows may well be behind somebody's.)
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Testing")
        Task {
            await run()
            await discsAreSafe()
            Updates.test { check($0, $1) }
            ProcessInfo.processInfo.endActivity(activity)
            check("finished", true)
            Application.shared.quit()
        }
    }

    /// A key in a window, as from the keyboard: the window's own shortcut for it, whatever that does.
    private static func press(_ key: String, in id: Windows.ID) {
        guard let w = Windows.existing(id) else { return check("there's a window for the key", false, id.rawValue) }
        let all = gtk_widget_observe_controllers(w.widget)!, want = String(gBorrowed: gtk_shortcut_trigger_to_string(gtk_shortcut_trigger_parse_string(key)))
        defer { g_object_unref(gpointer(all)) }
        for i in 0..<g_list_model_get_n_items(all) {
            guard let c = g_list_model_get_item(all, i) else { continue }
            defer { g_object_unref(c) }
            guard g_type_check_instance_is_a(c.assumingMemoryBound(to: GTypeInstance.self), gtk_shortcut_controller_get_type()) != 0 else { continue }
            let list = OpaquePointer(c)
            for j in 0..<g_list_model_get_n_items(list) {
                guard let s = g_list_model_get_item(list, j) else { continue }
                defer { g_object_unref(s) }
                guard let t = gtk_shortcut_get_trigger(OpaquePointer(s)), String(gBorrowed: gtk_shortcut_trigger_to_string(t)) == want else { continue }
                check("\(key) does something", gtk_shortcut_action_activate(gtk_shortcut_get_action(OpaquePointer(s)), GtkShortcutActionFlags(rawValue: 1), w.widget, nil) != 0)
                return
            }
        }
        check("\(key) is a shortcut", false)
    }

    /// All but F11 belong to the Vic.
    private static func functionKeysWork() async {
        Windows.open(.console)
        await wait(0.5)
        var lost: [String] = []
        for i in 0..<8 {
            // (By way of what the window's screen does with one.)
            let hardware = 67 + UInt32(i)
            _ = InputCenter.shared.press(value: UInt32(GDK_KEY_F1) + UInt32(i), hardware: hardware, state: GdkModifierType(rawValue: 0))
            // (The Vic has four, and SHIFT makes the other four.)
            let four = Keys.code("f\(i / 2 * 2 + 1)")!
            if InputCenter.shared.pressed != Keys(i % 2 == 0 ? [four] : [four, Keys.code("shift")!]) { lost.append("F\(i + 1)") }
            InputCenter.shared.release(hardware: hardware)
        }
        check("F1 to F8 are the Vic's", lost.isEmpty && Machine.shared.stopReason == nil, "lost \(lost)")
        let taken = Commands.all.filter { $0.keys.contains { $0 != "F11" && !$0.contains("<Alt>") } }.map(\.id)
        check("no menu takes a key without Alt", taken.isEmpty, "\(taken)")
    }

    /// What's in the window now.
    private static func shown() -> [UInt32]? { Machine.shared.renderer?.image(width: 330, height: 250)?.pixels }
    /// (A picture can be asked for even when the window's stopped drawing them.)
    private static func isDrawing() async -> (ok: Bool, detail: String) {
        guard let r = Machine.shared.renderer else { return (false, "no screen") }
        let n = r.draws
        await wait(1)
        return (r === Machine.shared.renderer && r.draws - n > 20, "\(r.draws - n) a second")
    }
    /// Closing the window and starting something else: it's the new machine that's to be seen.
    private static func reopens(_ u: URL) async {
        let m = Machine.shared
        for turn in 1...3 {
            m.open(u)
            await wait(4)
            let a = shown()
            m.type("X"); await wait(0.5)
            m.reset(); await wait(0.6)
            let d = await isDrawing()
            check("the window's drawn, opening \(turn)", d.ok, d.detail)
            check("with what's running, opening \(turn)", a != nil && shown() != a)
            Windows.dismiss(.console)
            check("closing the window switches off", await until(3) { !m.isOn })
            await wait(0.5)
        }
        let states = (try? FileManager.default.subpathsOfDirectory(atPath: AppSettings.folder("States").path)) ?? []
        check("nothing's saved unasked", !states.contains { $0.contains("Resume") }, "\(states)")
    }

    /// An agent that ejects a disc, or puts a blank in, mustn't have what it writes next go over somebody's file.
    private static func discsAreSafe() async {
        let m = Machine.shared, mine = folder.appendingPathComponent("Precious.d64"), note = folder.appendingPathComponent("Note.txt")
        guard let h = m.switchOn() else { return check("switches on for the disc test", false, m.error ?? "") }
        try? Data("Dear diary".utf8).write(to: note)
        func agent(_ a: [String: Any], _ name: String = "disc") { do { let r = try h.command(name, a); m.forget(r.gone) } catch { check("an agent's \(a["do"] ?? name)", false, "\(error)") } }
        do {
            agent(["do": "blank"]); agent(["do": "add", "from": note.path]); agent(["do": "save", "path": mine.path]); agent(["do": "eject"])
            for way in ["blank", "eject", "restore"] {
                if way == "restore" { agent(["do": "blank"]); agent([:], "keep") }
                _ = try m.start(mine, run: false)
                let was = try Data(contentsOf: mine)
                if way == "restore" { agent([:], "restore") } else { agent(["do": way]) }
                if way == "eject" { agent(["do": "blank"]) }
                agent(["do": "add", "from": note.path]); agent(["do": "add", "from": folder.appendingPathComponent("Note.txt").path, "name": "SECOND"])
                m.resume(); await wait(2.5)
                check("a disc's safe after an agent's \(way)", try Data(contentsOf: mine) == was && m.discs[0] == nil)
            }
            // And one that isn't taken out still has what's written to it.
            _ = try m.start(mine, run: false)
            let was = try Data(contentsOf: mine), other = folder.appendingPathComponent("Other.txt")
            try Data(String(repeating: "More ", count: 200).utf8).write(to: other)
            agent(["do": "add", "from": other.path]); m.resume(); await wait(2.5)
            check("and what's written to it is kept", try Data(contentsOf: mine) != was)
            m.ejectDisc(0)
        } catch { check("the disc test", false, "\(error)") }
        m.error = nil
    }

    private static func run() async {
        await wait(1.5)
        let m = Machine.shared
        check("opens", Windows.existing(.welcome)?.isVisible == true)
        await shoot(.welcome)

        // BASIC, typed as a person would.
        Windows.open(.console)
        check("switched on", await until(3) { m.isOn })
        guard let h = m.host else { return }
        check("gets to BASIC", await until(8) { screen().contains("READY.") })
        check("at the right speed", await until(3) { abs(h.published.speed - 1) < 0.05 }, "\(h.published.speed)")
        check("it’s unexpanded, and says so", screen().contains("3583 BYTES FREE") && m.memory == "unexpanded", m.memory)
        let keys = InputCenter.shared
        for c in "?\"hi*\"" { _ = keys.keyDown(200, characters: String(c), plain: String(c)); await wait(0.07); keys.keyUp(200); await wait(0.07) }
        _ = keys.keyDown(36, characters: "\r", plain: "\r"); await wait(0.07); keys.keyUp(36)
        check("the keyboard types", await until(2) { screen().components(separatedBy: "\n").contains { $0.trimmingCharacters(in: .whitespaces) == "HI*" } }, screen().suffix(60).description)
        AppSettings.shared.keyboardJoystick = true
        _ = keys.keyDown(126, characters: nil, plain: nil)
        check("the keyboard's joystick", keys.pressed == Keys([Keys.code("joy up")!]))
        keys.releaseKeys()
        AppSettings.shared.keyboardJoystick = false

        m.type("10 fori=1to26:poke646,iand7:print\"macvic \";:next\n20 open4,4:print#4,\"printed by a vic\":close4\n30 a$=\"done\":n=42:printa$\nrun\n")
        check("types and runs a program", await until(12) { screen().components(separatedBy: "\n").contains { $0.hasSuffix(" DONE") } }, screen().suffix(80).description)
        check("prints", await until(2) { PrintCentre.shared.pages.text(page: 0).contains("PRINTED BY A VIC") }, PrintCentre.shared.pages.text(page: 0))
        for w in [Windows.ID.basic, .printer] { Windows.open(w); await wait(1.2); await shoot(w) }

        await functionKeysWork()

        // A tape of its own.
        m.deck("record")
        m.type("save\"mine\"\n")
        _ = await until(5) { screen().contains("SAVING") }
        m.toggleSpeed()
        check("saves to tape", await until(20) { screen().components(separatedBy: "SAVING").last?.contains("READY.") == true && (try? h.ask { ($0.object("status")["tape"] as? JSON)?["recorded"] as? Double ?? 0 }) ?? 0 > 5 && !m.lights.contains(.recording) })
        m.toggleSpeed()
        let tape = folder.appendingPathComponent("My Tape.tap")
        m.deck("finish", ["path": tape.path])
        check("no error with the tape", m.error == nil, m.error ?? "")
        m.open(tape)
        check("loads a tape", await until(20) { screen().contains("DONE") }, "\(h.published.now / 1_000_000) s of the Vic’s time; \(screen().suffix(60))")
        check("the library has it", GameLibrary.shared.games.contains { $0.path == tape.path && $0.kind == "tape" })
        Windows.open(.tape); await wait(1); await shoot(.tape)

        // And a disc.
        let disc = folder.appendingPathComponent("My Disc.d64")
        _ = try? Vic.command("new_disc", ["path": disc.path])
        m.insert(disc)
        m.type("save\"ondisc\",8\n")
        _ = await until(8) { h.published.lights.contains(.writing) }
        await wait(3)
        let l = (try? Vic.command("look", ["path": disc.path])) as? JSON
        check("a disc's saved to its file", (l?["files"] as? [JSON])?.contains { ($0["name"] as? String)?.hasPrefix("ONDISC") == true } == true, "\(l?["files"] ?? "") \(m.error ?? "")")
        Windows.open(.disc); await wait(1); await shoot(.disc)

        // A program from the shelf.
        guard let demo = Included.all[0].url else { return check("included programs", false) }
        for p in Included.all { check("included: \(p.title)", p.url.flatMap { try? Vic.command("look", ["path": $0.path]) } != nil) }
        m.open(demo)
        await wait(4)
        check("the demo's a picture", Set(h.published.picture.pixels).count > 8, "\(Set(h.published.picture.pixels).count) colours")
        await shoot(.console)
        AppSettings.shared.greenScreen = true; m.optionsChanged(); await wait(0.3); await shoot(.console, as: "green")
        AppSettings.shared.greenScreen = false; m.optionsChanged()
        // More memory, asked for and then only as it’s needed.
        AppSettings.shared.memory = "8K"; m.hardwareChanged()
        check("plugs in 8K", await until(8) { screen().contains("11775 BYTES FREE") && m.memory == "8K" }, screen())
        AppSettings.shared.memory = "automatic"; m.hardwareChanged()
        if let u = Included.all.first(where: { $0.file == "Ripples.asm" })?.url { m.open(u); await wait(3); await shoot(.console, as: "ripples"); check("a program has the memory it needs", m.memory == "24K", m.memory) }
        if let u = Included.all.first(where: { $0.file == "Lamplighter.asm" })?.url {
            m.open(u); await wait(3)
            check("and another none", m.memory == "unexpanded", m.memory)
            // (Fire, then a walk, by way of the keyboard’s joystick.)
            AppSettings.shared.keyboardJoystick = true
            _ = keys.keyDown(49, characters: " ", plain: " "); await wait(0.3); keys.keyUp(49)
            _ = keys.keyDown(123, characters: nil, plain: nil); await wait(1.5); keys.releaseKeys()
            await shoot(.console, as: "lamplighter")
            AppSettings.shared.keyboardJoystick = false
        }
        m.open(demo); await wait(4)
        m.toggleSpeed(); await wait(1.5)
        check("full speed is faster", h.published.speed > 5, "\(h.published.speed)")
        m.toggleSpeed()

        m.pause()
        await wait(0.1)
        let at = h.published.now
        await wait(0.3)
        check("pauses", h.published.now == at)
        m.quickSave()
        check("saves a state", FileManager.default.fileExists(atPath: m.quickURL(1).path), m.error ?? "")
        m.resume(); await wait(1); m.pause()
        m.quickLoad()
        await wait(0.2)
        check("loads a state", h.published.now == at, "\(h.published.now) and \(at)")
        // One from much later in time, which must carry on straight away and at the right speed.
        m.toggleSpeed(); m.resume(); await wait(2); m.toggleSpeed(); m.pause(); await wait(0.1)
        m.quickSave(2)
        let later = h.published.now
        m.quickLoad(); await wait(0.2)
        check("goes back to the first", h.published.now == at && later > at + UInt64(5 * h.published.hz), "\(Double(later &- at) / h.published.hz) seconds between them")
        m.resume(); await wait(1)
        m.quickLoad(2); m.resume(); await wait(0.5)
        let (jumped, clock) = (h.published.now, ProcessInfo.processInfo.systemUptime)
        await wait(1.5)
        let pace = Double(h.published.now &- jumped) / h.published.hz / (ProcessInfo.processInfo.systemUptime - clock)
        check("runs at the right speed after a state from later", jumped >= later && abs(pace - 1) < 0.1 && abs(h.published.speed - 1) < 0.1, "\(pace) and \(h.published.speed)")

        m.resume(); await wait(2)
        let before = h.published.now
        m.rewind(1)
        await wait(0.05)
        check("rewinds", h.published.now < before)

        m.toggleRecording()
        await wait(1.5)
        let movie = m.recording
        m.toggleRecording()
        await wait(1.5)
        let size = movie.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int } ?? 0
        check("records a movie", size > 10_000, "\(size) bytes")
        m.screenshot()
        check("no error so far", m.error == nil, m.error ?? "")

        m.debug(demo)
        let d = m.debugger
        check("stops at the start of a program", await until(4) { m.paused && d.lines.contains { $0.current } }, m.stopReason ?? "")
        await wait(0.5)
        check("the debugger has code and source", d.lines.count > 10 && d.lines.contains { $0.file != nil }, "\(d.lines.count) lines")
        let pc = d.pc
        Windows.open(.debugger)
        await wait(0.7)
        d.step("into")
        check("steps", await until(2) { m.paused && d.pc != pc }, hex4(d.pc))
        let next = d.pc
        await wait(0.3)
        d.goBack("back")
        check("steps back", await until(2) { d.pc == pc }, "\(hex4(d.pc)) and \(hex4(pc))")
        await wait(0.3)
        // By their keys, which only differ by Shift.
        press("F7", in: .debugger)
        check("F7 steps into", await until(2) { m.paused && d.pc == next }, "\(hex4(d.pc)) and \(hex4(next))")
        await wait(0.3)
        press("<Shift>F7", in: .debugger)
        check("and ⇧F7 back", await until(2) { m.paused && d.pc == pc }, "\(hex4(d.pc)) and \(hex4(pc))")
        await wait(0.3)
        d.run("add_breakpoint", ["kind": "write", "address": "VIC_COLOURS"])
        m.resume()
        check("stops at a breakpoint", await until(3) { m.paused && d.breakpoints.first?.hits ?? 0 > 0 }, m.stopReason ?? "")
        await wait(0.3)
        await shoot(.debugger)
        for (name, group, n) in [("lower", DebuggerWindow.below, 4), ("side", DebuggerWindow.beside, 4)] {
            for i in 1..<n { group?.selected = i; await wait(0.6); await shoot(.debugger, as: "debugger-\(name)-\(i)") }
            group?.selected = 0
        }
        check("the debugger shows the chips", ((d.hardware["sound"] as? JSON)?["voices"] as? [Any])?.count == 4 && (d.hardware["via"] as? [Any])?.count == 2)
        d.run("delete_breakpoint", ["all": true])
        await wait(0.3)
        check("no debugger errors", d.error == nil, d.error ?? "")
        m.resume()
        for w in [Windows.ID.graphics, .library, .hardware, .roms, .agentSetup, .agentLog, .whatsNew] {
            Windows.open(w)
            await wait(1.2)
            await shoot(w)
        }
        for (i, name) in [(1, "library-included"), (2, "library-classics")] {
            let w = LibraryWindow.make(shelf: i)
            w.present(); await wait(0.8); await shoot(w, as: name); w.close()
        }
        Windows.open(.console)
        await wait(0.5)
        SettingsWindow.show()
        for page in SettingsWindow.names {
            SettingsWindow.pages?.visible = page
            await wait(0.8)
            if let d = SettingsWindow.open { await shoot(d, as: "settings-\(page)") } else { check("window settings", false) }
        }
        SettingsWindow.open?.close()
        m.showingTimeline = true
        await wait(1)
        check("the timeline holds it still", m.paused)
        await shoot(.console, as: "timeline")
        m.showingTimeline = false
        m.resume()
        // What's printed goes to a file, as the print dialog would have it.
        let paper = folder.appendingPathComponent("Print.pdf")
        try? PrintCentre.shared.pdf.write(to: paper)
        check("prints to a PDF", (try? Data(contentsOf: paper))?.prefix(5) == Data("%PDF-".utf8))
        for w in [Windows.ID.debugger, .graphics, .tape, .disc, .basic, .printer, .library, .hardware, .roms] { Windows.dismiss(w) }
        m.open(tape)
        _ = await until(10) { screen().contains("DONE") }
        m.toggleSpeed(); await wait(0.5); m.toggleSpeed()
        m.switchOff()
        check("switches off", !m.isOn)
        await reopens(demo)
    }
}
