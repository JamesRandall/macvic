import AppKit
import VicKit
import SwiftUI

/// With MACVIC_SELFTEST set to a folder, the app goes through its own
/// windows, saves a picture of each there, writes results.txt, and quits.
/// Its settings and files are its own.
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

    private static func shoot(_ id: Windows.ID, _ name: String? = nil) {
        guard let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix(id.rawValue) == true && $0.isVisible }), let v = w.contentView?.superview ?? w.contentView,
              let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return check("window \(id.rawValue)", false) }
        v.cacheDisplay(in: v.bounds, to: r)
        // Metal's picture isn't in that, so it's drawn again where it goes.
        if id == .console, let tv = television(in: v), let i = tv.renderer?.image(width: Int(tv.bounds.width * 2), height: Int(tv.bounds.height * 2)) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
            var f = tv.convert(tv.safeAreaRect, to: v)
            if v.isFlipped { f.origin.y = v.bounds.height - f.maxY }
            NSGraphicsContext.current?.cgContext.draw(i, in: f)
            NSGraphicsContext.restoreGraphicsState()
        }
        try? r.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name ?? id.rawValue).png"))
        check("window \(name ?? id.rawValue)", true, "\(Int(w.frame.width))x\(Int(w.frame.height))")
    }
    private static func television(in v: NSView) -> ScreenMTKView? {
        v as? ScreenMTKView ?? v.subviews.lazy.compactMap { television(in: $0) }.first
    }

    /// A view that's not in a window of the app's own just now.
    private static func shoot(_ view: some View, _ name: String, _ width: Double, _ height: Double) async {
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: view.frame(width: width, height: height).background(Color(nsColor: .windowBackgroundColor)))
        w.orderFront(nil)
        await wait(0.6)
        if let v = w.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: r)
            try? r.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
        }
        w.close()
    }

    /// A key, by way of the menus and the window, as from the keyboard.
    private static func send(_ code: Int, _ character: Int, shift: Bool = false, to id: Windows.ID, down: Bool = true, queued: Bool = false) {
        guard let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix(id.rawValue) == true && $0.isVisible }) else { return check("there's a window for the key", false, id.rawValue) }
        if !w.isKeyWindow { w.makeKeyAndOrderFront(nil) }
        let c = String(UnicodeScalar(UInt32(character))!)
        if let e = NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero, modifierFlags: shift ? [.function, .shift] : .function, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: UInt16(code)) { if queued { NSApp.postEvent(e, atStart: false) } else { NSApp.sendEvent(e) } }
    }
    private static let functionKeys = [122, 120, 99, 118, 96, 97, 98, 100]
    /// All that aren't the Mac's own belong to the Vic.
    private static func functionKeysWork() async {
        NSApp.activate()
        Windows.open(.console)
        await wait(0.5)
        var lost: [String] = []
        for (i, code) in functionKeys.enumerated() {
            send(code, NSF1FunctionKey + i, to: .console)
            // (The Vic has four, and SHIFT makes the other four.)
            let four = Keys.code("f\(i / 2 * 2 + 1)")!
            if InputCenter.shared.pressed != Keys(i % 2 == 0 ? [four] : [four, Keys.code("shift")!]) { lost.append("F\(i + 1)") }
            send(code, NSF1FunctionKey + i, to: .console, down: false)
        }
        check("F1 to F8 are the Vic's", lost.isEmpty && Machine.shared.stopReason == nil, "lost \(lost)")
        // (macOS adds Start Dictation, for the microphone key, and Emoji & Symbols, for the globe.)
        func plain(_ m: NSMenu) -> [String] { m.items.filter { ![Selector(("startDictation:")), #selector(NSApplication.orderFrontCharacterPalette(_:))].contains($0.action) }.flatMap { i in (i.submenu.map(plain) ?? []) + (i.keyEquivalent.isEmpty || !i.keyEquivalentModifierMask.isDisjoint(with: [.command, .function]) ? [] : [i.title]) } }
        let taken = NSApp.mainMenu.map(plain) ?? []
        check("no menu takes a key without Command", taken.isEmpty, "\(taken)")
    }

    /// The screen that's in the window now.
    private static var television: Renderer? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(Windows.ID.console.rawValue) == true && $0.isVisible }?.contentView.flatMap { television(in: $0) }?.renderer
    }
    private static func shown() -> Data? { television?.image(width: 330, height: 250)?.dataProvider?.data as Data? }
    /// (A picture can be asked for even when the window's stopped drawing them.)
    private static func isDrawing() async -> (ok: Bool, detail: String) {
        guard let r = television else { return (false, "no screen") }
        let n = r.draws
        await wait(1)
        return (r === television && r.draws - n > 20, "\(r.draws - n) a second")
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
            NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(Windows.ID.console.rawValue) == true && $0.isVisible }?.performClose(nil)
            check("closing the window switches off", await until(3) { !m.isOn })
            await wait(0.5)
        }
        let states = (try? FileManager.default.subpathsOfDirectory(atPath: AppSettings.folder("States").path)) ?? []
        check("nothing's saved unasked", !states.contains { $0.contains("Resume") }, "\(states)")
    }

    static func start() {
        Task {
            await run()
            check("finished", true)
            NSApp.terminate(nil)
        }
    }

    private static func run() async {
        await wait(3)
        let m = Machine.shared
        check("opens", NSApp.windows.contains { $0.isVisible })
        shoot(.welcome)

        // BASIC, typed as a person would.
        Windows.open(.console)
        check("switched on", await until(3) { m.isOn })
        guard let h = m.host else { return }
        check("gets to BASIC", await until(8) { screen().contains("READY.") })
        check("at the right speed", await until(3) { abs(h.published.speed - 1) < 0.05 }, "\(h.published.speed)")
        let keys = InputCenter.shared
        check("it’s unexpanded, and says so", screen().contains("3583 BYTES FREE") && m.memory == "unexpanded", m.memory)
        for c in "?\"hi*\"" { keys.keyDown(200, characters: String(c), plain: String(c)); await wait(0.07); keys.keyUp(200); await wait(0.07) }
        keys.keyDown(36, characters: "\r", plain: "\r"); await wait(0.07); keys.keyUp(36)
        check("the keyboard types", await until(2) { screen().components(separatedBy: "\n").contains { $0.trimmingCharacters(in: .whitespaces) == "HI*" } }, screen().suffix(60).description)
        AppSettings.shared.keyboardJoystick = true
        keys.keyDown(126, characters: nil, plain: nil)
        check("the keyboard's joystick", keys.pressed == Keys([Keys.code("joy up")!]))
        keys.releaseKeys()
        AppSettings.shared.keyboardJoystick = false

        m.type("10 fori=1to26:poke646,iand7:print\"macvic \";:next\n20 open4,4:print#4,\"printed by a vic\":close4\n30 a$=\"done\":n=42:printa$\nrun\n")
        check("types and runs a program", await until(12) { screen().components(separatedBy: "\n").contains { $0.hasSuffix(" DONE") } }, screen().suffix(80).description)
        check("prints", await until(2) { PrintCentre.shared.pages.text(page: 0).contains("PRINTED BY A VIC") }, PrintCentre.shared.pages.text(page: 0))
        for w in [Windows.ID.basic, .printer] { Windows.open(w); await wait(1.2); shoot(w) }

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
        Windows.open(.tape); await wait(1); shoot(.tape)

        // And a disc.
        let disc = folder.appendingPathComponent("My Disc.d64")
        _ = try? Vic.command("new_disc", ["path": disc.path])
        m.insert(disc)
        m.type("save\"ondisc\",8\n")
        _ = await until(8) { h.published.lights.contains(.writing) }
        await wait(3)
        let l = (try? Vic.command("look", ["path": disc.path])) as? JSON
        check("a disc's saved to its file", (l?["files"] as? [JSON])?.contains { ($0["name"] as? String)?.hasPrefix("ONDISC") == true } == true, "\(l?["files"] ?? "") \(m.error ?? "")")
        Windows.open(.disc); await wait(1); shoot(.disc)

        // A program from the shelf.
        guard let demo = Included.all[0].url else { return check("included programs", false) }
        for p in Included.all { check("included: \(p.title)", p.url.flatMap { try? Vic.command("look", ["path": $0.path]) } != nil) }
        m.open(demo)
        await wait(4)
        check("the demo's a picture", Set(h.published.picture.pixels).count > 8, "\(Set(h.published.picture.pixels).count) colours")
        shoot(.console)
        // More memory, asked for and then only as it’s needed.
        AppSettings.shared.memory = "8K"; m.hardwareChanged()
        check("plugs in 8K", await until(8) { screen().contains("11775 BYTES FREE") && m.memory == "8K" }, screen())
        AppSettings.shared.memory = "automatic"; m.hardwareChanged()
        if let u = Included.all.first(where: { $0.file == "Ripples.asm" })?.url { m.open(u); await wait(3); shoot(.console, "ripples"); check("a program has the memory it needs", m.memory == "24K", m.memory) }
        if let u = Included.all.first(where: { $0.file == "Lamplighter.asm" })?.url {
            m.open(u); await wait(3)
            check("and another none", m.memory == "unexpanded", m.memory)
            // (Fire, then a walk, by way of the keyboard's joystick.)
            AppSettings.shared.keyboardJoystick = true
            keys.keyDown(49, characters: " ", plain: " "); await wait(0.3); keys.keyUp(49)
            keys.keyDown(123, characters: nil, plain: nil); await wait(1.5); keys.releaseKeys()
            shoot(.console, "lamplighter")
            AppSettings.shared.keyboardJoystick = false
        }
        m.open(demo); await wait(4)
        AppSettings.shared.greenScreen = true; m.optionsChanged(); await wait(0.3); shoot(.console, "green")
        AppSettings.shared.greenScreen = false; m.optionsChanged()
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
        let (jumped, clock) = (h.published.now, CACurrentMediaTime())
        await wait(1.5)
        let pace = Double(h.published.now &- jumped) / h.published.hz / (CACurrentMediaTime() - clock)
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
        // By their keys, which only differ by Shift, queued as the keyboard's are. (Not with the screen locked, when the app can't come to the front.)
        NSApp.activate()
        await wait(0.3)
        send(98, NSF7FunctionKey, to: .debugger, queued: true)
        check("F7 steps into", await until(2) { m.paused && d.pc == next }, "\(hex4(d.pc)) and \(hex4(next)), \(NSApp.isActive ? "in front" : "not in front")")
        await wait(0.3)
        send(98, NSF7FunctionKey, shift: true, to: .debugger, queued: true)
        check("and ⇧F7 back", await until(2) { m.paused && d.pc == pc }, "\(hex4(d.pc)) and \(hex4(pc))")
        await wait(0.3)
        d.run("add_breakpoint", ["kind": "write", "address": "VIC_COLOURS"])
        m.resume()
        check("stops at a breakpoint", await until(3) { m.paused && d.breakpoints.first?.hits ?? 0 > 0 }, m.stopReason ?? "")
        await wait(0.3)
        shoot(.debugger)
        await shoot(ChipsView(d: d), "debugger-hardware", 340, 1500)
        check("the debugger shows the chips", ((d.hardware["sound"] as? JSON)?["voices"] as? [Any])?.count == 4 && (d.hardware["via"] as? [Any])?.count == 2)
        d.run("delete_breakpoint", ["all": true])
        await wait(0.3)
        check("no debugger errors", d.error == nil, d.error ?? "")
        m.resume()
        for w in [Windows.ID.graphics, .library, .hardware, .roms, .agentSetup, .agentLog, .whatsNew] {
            Windows.open(w)
            await wait(1.2)
            shoot(w)
        }
        await shoot(GameLibraryView(shelf: .included), "library-included", 980, 700)
        await shoot(GameLibraryView(shelf: .classics), "library-classics", 980, 700)
        await shoot(GeneralSettings(), "settings-general", 560, 560)
        await shoot(PictureSettings(), "settings-picture", 560, 560)
        await shoot(KeyboardSettings(), "settings-keyboard", 560, 560)
        await shoot(ControllerSettings(), "settings-controllers", 560, 560)
        m.open(tape)
        _ = await until(10) { screen().contains("DONE") }
        m.toggleSpeed(); await wait(0.5); m.toggleSpeed()
        m.switchOff()
        check("switches off", !m.isOn)
        await reopens(demo)
    }
}
