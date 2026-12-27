import AppKit
import VicAgent
import VicKit
import SwiftUI
import UniformTypeIdentifiers

/// The Vic in the window: what the menus, toolbar, library and agents all
/// work.
@MainActor @Observable
final class Machine {
    static let shared = Machine()

    /// Something put in it: a tape, a disc or a cartridge.
    struct Media: Equatable {
        var url: URL
        /// Where changes to it go, if that's not where it came from.
        var file: URL
        @MainActor var title: String { GameLibrary.shared.title(for: url) }
    }

    @ObservationIgnored private(set) var host: EmulatorHost?
    /// How many times it's been switched on.
    private(set) var timesOn = 0
    private(set) var isOn = false
    /// What was last started.
    private(set) var program: URL?
    private(set) var tape: Media?
    private(set) var discs: [Media?] = [nil, nil]
    private(set) var cartridge: Media?
    /// Whether the cartridge has a button to press.
    private(set) var hasButton = false
    /// The ROMs it was switched on with, by their files.
    private(set) var fittedROMs: [String] = []
    private(set) var isNTSC = false
    /// The memory that's plugged in, by the core's name for it.
    private(set) var memory = "unexpanded"
    private(set) var paused = false
    private(set) var fullSpeed = false
    /// Why the debugger stopped it, while it's stopped.
    private(set) var stopReason: String?
    private(set) var stopNumber = 0
    private(set) var recording: URL?
    @ObservationIgnored private var recorder: VideoRecorder?
    var error: String?
    /// A passing message over the picture.
    private(set) var notice: String?
    var showingTimeline = false
    private(set) var lights: Lights = []
    private(set) var hurrying = false
    private(set) var speed = 0.0
    /// Goes up when a tape or disc is changed, by anyone.
    private(set) var mediaNumber = 0
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var pausedByBackground = false
    @ObservationIgnored let debugger = DebuggerModel()

    nonisolated static let tapeTypes = ["tap", "t64"], discTypes = ["d64", "d71", "d81", "g64"], cartridgeTypes = ["crt", "a0", "20", "40", "60", "70", "b0", "rom", "bin"], programTypes = ["prg", "p00", "bas", "asm", "a65", "s"]
    nonisolated static let stateType = "macvicstate"
    nonisolated static let mediaTypes = discTypes + tapeTypes + cartridgeTypes + programTypes + ["zip"]
    nonisolated static func canOpen(_ u: URL) -> Bool { (mediaTypes + [stateType]).contains(u.pathExtension.lowercased()) }

    var title: String { program.map { GameLibrary.shared.title(for: $0) } ?? "MacVic" }

    // MARK: On and off

    /// Switches it on, if it isn't.
    @discardableResult
    func switchOn() -> EmulatorHost? {
        if let host { return host }
        do {
            let s = AppSettings.shared
            let vic = try AppSettings.makeVic()
            try vic.command("set_machine", s.machine)
            try vic.command("options", s.options)
            let h = EmulatorHost(vic)
            h.onStop = { r, agent in Task { @MainActor in Machine.shared.stopped(r, byAgent: agent) } }
            h.onDiscSaved = { u, e in Task { @MainActor in if let e { Machine.shared.error = "“\(u.lastPathComponent)” couldn’t be saved: \(e.localizedDescription)" } else { Machine.shared.mediaNumber += 1 } } }
            h.onPrinted = { b in Task { @MainActor in PrintCentre.shared.print(b) } }
            h.setFastLoading(s.fastLoading)
            fittedROMs = ROMs.shared.fitted.map(\.id)
            host = h
            isOn = true
            timesOn += 1
            paused = false
            stopReason = nil
            applyVolume()
            InputCenter.shared.attach(h)
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in MainActor.assumeIsolated { Machine.shared.tick() } }
            AppAgent.shared.start()
            return h
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    /// The window's closed. (What it was doing is lost, as on a Vic: states are only saved when asked.)
    func switchOff() {
        guard let h = host else { return }
        if recording != nil { toggleRecording() }
        h.shutDown()
        timer?.invalidate()
        host = nil
        InputCenter.shared.attach(nil)
        (isOn, program, tape, discs, cartridge, hasButton, stopReason, notice, lights) = (false, nil, nil, [nil, nil], nil, false, nil, nil, [])
    }

    func optionsChanged() {
        let o = AppSettings.shared.options
        host?.send { _ = try? $0.command("options", o) }
        host?.setFastLoading(AppSettings.shared.fastLoading)
        InputCenter.shared.update()
    }
    /// Different hardware: it starts again.
    func hardwareChanged() {
        guard let h = host else { return }
        let m = AppSettings.shared.machine
        self.do { _ = try h.ask { try $0.command("set_machine", m) } }
        fittedROMs = ROMs.shared.fitted.map(\.id)
        program = nil
        resume()
        debugger.changed()
    }
    /// The ROMs that would be in it if it were switched on now aren't the ones that are.
    var wantsNewROMs: Bool { isOn && fittedROMs != ROMs.shared.fitted.map(\.id) }
    func applyVolume() {
        let s = AppSettings.shared
        host?.audio.setVolume(s.muted ? 0 : Float(s.volume))
    }

    private func tick() {
        guard let p = host?.published else { return }
        let l = paused ? [] : p.lights.subtracting([.loading, .discMotor])
        if lights != l { lights = l }
        if hurrying != (p.hurrying && !paused) { hurrying = p.hurrying && !paused }
        if isNTSC != p.picture.isNTSC { isNTSC = p.picture.isNTSC }
        if memory != p.memory { memory = p.memory }
        let v = paused ? 0 : (p.speed * 20).rounded() / 20
        if speed != v { speed = v }
    }

    private func `do`(_ body: () throws -> Void) {
        do { try body() } catch { self.error = error.localizedDescription }
    }

    func say(_ s: String) {
        notice = s
        Task { try? await Task.sleep(for: .seconds(1.8)); if notice == s { notice = nil } }
    }

    // MARK: Tapes, discs, cartridges and programs

    /// Opens a file, as a double-click or a drop does.
    func open(_ u: URL) {
        Windows.open(.console)
        self.do {
            if u.pathExtension.lowercased() == Self.stateType { try loadState(u); return }
            _ = try start(u)
        }
    }

    /// Assembles it, and stops at its first instruction.
    func debug(_ u: URL) {
        Windows.open(.console)
        self.do { _ = try start(u, more: ["stopAtStart": true]) }
        Windows.open(.debugger)
    }

    /// Discs (and cartridges that programs save to) that can't be written where they are have a copy that can.
    private func workingFile(_ u: URL) -> URL {
        let e = u.pathExtension.lowercased()
        // (What's written to a cartridge is saved as a CRT, so only one of those is written over.)
        let kept = (e == "crt" || Self.discTypes.contains(e)) && FileManager.default.isWritableFile(atPath: u.path) && !u.path.hasPrefix(Bundle.main.bundlePath)
        guard !kept, let r = try? Vic.command("look", ["path": u.path]) as? [String: Any] else { return u }
        // (What's in a ZIP says what the copy is.)
        switch r["kind"] as? String {
        case "disc": return AppSettings.folder("Discs").appendingPathComponent(u.deletingPathExtension().lastPathComponent + "." + (r["format"] as? String ?? "D64").lowercased())
        case "cartridge": return AppSettings.folder("Cartridges").appendingPathComponent(u.deletingPathExtension().lastPathComponent + ".crt")
        default: return u
        }
    }

    /// Puts a file in and (unless told not to) starts it. Says what it was.
    @discardableResult
    func start(_ u: URL, run: Bool = true, drive: Int = 0, more: [String: Any] = [:]) throws -> Any {
        let e = u.pathExtension.lowercased()
        guard e != Self.stateType else { try loadState(u); return ["kind": "state", "name": u.lastPathComponent] }
        guard let h = switchOn() else { throw VicError(error ?? "The Vic couldn’t start.") }
        let file = workingFile(u)
        let from = file != u && FileManager.default.fileExists(atPath: file.path) ? file : u
        let locked = from == u && !FileManager.default.isReadableFile(atPath: u.path)
        if locked { throw VicError("“\(u.lastPathComponent)” can’t be read.") }
        let hardware = run ? AppSettings.shared.machine : nil
        let a = more.merging(["path": from.path, "start": run, "drive": drive]) { x, _ in x }
        // (An editor has its breakpoints to set first, so it's paused before it can run at all.)
        let held = more["paused"] as? Bool ?? false
        let r = try h.ask { s -> [String: Any] in
            // (A state can have changed everything. This does nothing if it hasn't.)
            if let hardware { try s.command("set_machine", hardware) }
            let r = try s.command("open", a) as? [String: Any] ?? [:]
            if held { h.isPaused = true }
            switch r["kind"] as? String {
            case "disc": h.setFile(drive, file)
            case "cartridge": h.setFile(2, file)
            default: break
            }
            return r
        }
        if run, r["kind"] as? String != "cartridge" { (cartridge, hasButton) = (nil, false) }
        switch r["kind"] as? String {
        case "tape": tape = Media(url: u, file: u)
        case "cartridge": (cartridge, hasButton) = (Media(url: u, file: file), r["button"] as? Bool ?? false)
        case "disc":
            discs[drive] = Media(url: u, file: file)
            // The first time a disc's used, it's kept as it was, in case what's written to it is regretted.
            if file == u {
                let b = AppSettings.folder("Original Discs").appendingPathComponent(u.lastPathComponent)
                if !FileManager.default.fileExists(atPath: b.path) { try? FileManager.default.copyItem(at: u, to: b) }
            }
            if drive == 0 { AppSettings.shared.drive8 = true } else { AppSettings.shared.drive9 = true }
        default: break
        }
        if run {
            program = u
            GameLibrary.shared.played(u, kind: r["kind"] as? String ?? "")
            if held { sync() } else { resume() }
        }
        AppSettings.shared.remember(u)
        NSDocumentController.shared.noteNewRecentDocumentURL(u)
        mediaNumber += 1
        debugger.changed()
        return r
    }

    /// Puts something in without starting it, for the next side or the save disc.
    func insert(_ u: URL, drive: Int = 0) {
        Windows.open(.console)
        self.do { _ = try start(u, run: false, drive: drive); say("Put in \(GameLibrary.shared.title(for: u))") }
    }

    private func choose(_ types: [String], _ message: String) -> URL? {
        let p = NSOpenPanel()
        p.allowedContentTypes = types.compactMap { UTType(filenameExtension: $0) }
        p.message = message
        return p.runModal() == .OK ? p.url : nil
    }
    func openFile() { if let u = choose(Self.mediaTypes + [Self.stateType], "Choose a disc, tape, cartridge or program") { open(u) } }
    func insertTape() { if let u = choose(Self.tapeTypes + ["zip"], "Choose the tape to put in") { insert(u) } }
    func insertDisc(_ drive: Int) { if let u = choose(Self.discTypes + ["zip"], "Choose the disc for drive \(8 + drive)") { insert(u, drive: drive) } }

    /// The other sides of a game that has several, beside this one.
    func otherSides(_ m: Media?) -> [URL] {
        guard let u = m?.url else { return [] }
        let name = { (u: URL) in u.deletingPathExtension().lastPathComponent.replacingOccurrences(of: #"(side|tape|part|disc|disk) ?([a-d]|\d)\b"#, with: "#", options: [.regularExpression, .caseInsensitive]) }
        guard name(u).contains("#") else { return [] }
        let l = (try? FileManager.default.contentsOfDirectory(at: u.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? []
        return l.filter { $0.pathExtension.lowercased() == u.pathExtension.lowercased() && name($0) == name(u) }.sorted { $0.path < $1.path }
    }

    /// Works the tape deck: play, stop, rewind, seek…
    func deck(_ what: String, _ a: [String: Any] = [:]) {
        guard let h = switchOn() else { return }
        self.do {
            _ = try h.ask { try $0.command("tape", a.merging(["do": what]) { x, _ in x }) }
            if what == "eject" || what == "record" { tape = nil }
            mediaNumber += 1
        }
    }
    /// What's been recorded becomes a tape in a file.
    func saveRecording() {
        let p = NSSavePanel()
        p.allowedContentTypes = [UTType(filenameExtension: "tap")].compactMap(\.self)
        p.nameFieldStringValue = "My Tape.tap"
        guard p.runModal() == .OK, let u = p.url else { return }
        deck("finish", ["path": u.path])
        if error == nil { tape = Media(url: u, file: u) }
    }

    func ejectDisc(_ drive: Int) {
        guard let h = host else { return }
        self.do {
            _ = try h.ask { s in _ = try s.command("disc", ["drive": drive, "do": "eject"]); h.setFile(drive, nil) }
            discs[drive] = nil
            mediaNumber += 1
        }
    }
    /// A new, formatted disc, in a file. What sort goes by its name.
    func newDisc(_ drive: Int) {
        let p = NSSavePanel()
        p.allowedContentTypes = Self.discTypes.compactMap { UTType(filenameExtension: $0) }
        p.nameFieldStringValue = "My Disc.d64"
        p.message = "Where the new disc’s kept. A .d64 is what most people had; .d71 and .d81 hold more."
        guard p.runModal() == .OK, let u = p.url else { return }
        self.do {
            try Vic.command("new_disc", ["path": u.path, "format": u.pathExtension, "name": u.deletingPathExtension().lastPathComponent])
            _ = try start(u, run: false, drive: drive)
            say("A new disc’s in drive \(8 + drive)")
        }
    }

    func insertCartridge() { if let u = choose(Self.cartridgeTypes + ["zip"], "Choose the cartridge to plug in") { open(u) } }
    /// (Pulling one out resets the Vic, as putting one in does.)
    func ejectCartridge() {
        guard let h = host else { return }
        self.do {
            _ = try h.ask { s in _ = try s.command("cartridge", ["do": "eject"]); h.setFile(2, nil) }
            (cartridge, hasButton, program) = (nil, false, nil)
            mediaNumber += 1
            resume()
        }
    }
    /// The button that some cartridges have, which resets the Vic.
    func freeze() { guard let h = host else { return }; self.do { _ = try h.ask { try $0.command("freeze") } }; resume() }

    func reset() { host?.send { _ = try? $0.command("reset") }; program = nil; resume(); say("Reset") }
    func powerCycle() { host?.send { _ = try? $0.command("power_cycle") }; program = nil; resume(); say("Off and on again") }

    // MARK: Text

    /// Types what's on the clipboard.
    func paste() {
        guard let s = NSPasteboard.general.string(forType: .string), !s.isEmpty else { return }
        type(s)
    }
    func type(_ s: String) { host?.send { _ = try? $0.command("type", ["text": s]) } }
    func stopTyping() { host?.send { _ = try? $0.command("stop_typing") } }
    /// Copies the words on the screen.
    func copyText() {
        guard let h = host, let t = try? h.ask({ $0.object("screen_text")["text"] as? String ?? "" }) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(t, forType: .string)
        say("Copied the text")
    }

    // MARK: Running

    func togglePause() { if paused { resume() } else { pause() } }
    func pause() { host?.isPaused = true; paused = true; debugger.changed() }
    func resume() {
        paused = false
        stopReason = nil
        host?.isPaused = false
        debugger.changed()
    }
    func toggleSpeed() { fullSpeed.toggle(); host?.isUnlimited = fullSpeed }
    /// Debuggers attached from outside, which show where it stopped themselves.
    @ObservationIgnored var debuggers = 0
    private func stopped(_ r: [String: Any], byAgent: Bool) {
        paused = true
        stopReason = r["text"] as? String ?? "Stopped"
        stopNumber += 1
        debugger.changed(follow: true)
        if r["kind"] as? String == "breakpoint", !byAgent, debuggers == 0 { Windows.open(.debugger) }
    }
    /// It was stopped or set going by someone else (an agent).
    func sync() {
        paused = host?.isPaused ?? false
        if !paused { stopReason = nil }
        mediaNumber += 1
        debugger.changed(follow: paused)
    }

    func background(_ away: Bool) {
        guard AppSettings.shared.pauseInBackground, isOn else { return }
        if away, !paused { pausedByBackground = true; pause() } else if !away, pausedByBackground { pausedByBackground = false; resume() }
    }

    func rewind(_ seconds: Double) {
        guard let h = host else { return }
        self.do { _ = try h.ask { try $0.command("rewind", ["seconds": seconds]) }; say("Back \(Int(seconds)) second\(seconds == 1 ? "" : "s")"); debugger.changed(follow: true) }
    }

    // MARK: States

    private static func key(_ u: URL?) -> String { u?.deletingPathExtension().lastPathComponent ?? "BASIC" }
    private func stateFolder(_ key: String) -> URL { AppSettings.folder("States/\(key)") }
    private func saveState(_ u: URL) throws {
        guard let h = host else { return }
        let state = try h.ask { $0.saveState() }
        let info: [String: Any] = ["program": program?.path ?? "", "tape": tape?.url.path ?? "", "discs": discs.map { $0?.url.path ?? "" }, "cartridge": cartridge?.url.path ?? "", "title": title, "date": Date().timeIntervalSince1970,
                                   "picture": h.published.picture.television?.png?.base64EncodedString() ?? "", "state": state.count]
        // A line of JSON about it, then the state.
        var d = try JSONSerialization.data(withJSONObject: info)
        d.append(0x0A)
        d.append(try (state as NSData).compressed(using: .lz4) as Data)
        try d.write(to: u, options: .atomic)
    }

    private func loadState(_ u: URL) throws {
        var d = try Data(contentsOf: u)
        guard d.first == UInt8(ascii: "{"), let nl = d.firstIndex(of: 0x0A) else { throw VicError("That isn’t a MacVic state.") }
        let info = try JSONSerialization.jsonObject(with: d[..<nl]) as? [String: Any] ?? [:]
        d = try (Data(d[(nl + 1)...]) as NSData).decompressed(using: .lz4) as Data
        guard let h = switchOn() else { return }
        // What was in it, if that isn't in now.
        let put = { [self] (p: String?, now: URL?, drive: Int) throws in
            guard let p, !p.isEmpty, p != now?.path else { return }
            guard FileManager.default.fileExists(atPath: p) else { throw VicError("This state needs “\((p as NSString).lastPathComponent)”, which isn’t where it was.") }
            _ = try start(URL(fileURLWithPath: p), run: false, drive: drive)
        }
        if let c = info["cartridge"] as? String, !c.isEmpty { try put(c, cartridge?.url, 0) } else if cartridge != nil { ejectCartridge() }
        try put(info["tape"] as? String, tape?.url, 0)
        for (i, p) in (info["discs"] as? [String] ?? []).prefix(2).enumerated() { try put(p, discs[i]?.url, i) }
        let state = d
        try h.ask { try $0.loadState(state) }
        if let p = info["program"] as? String { program = p.isEmpty ? nil : URL(fileURLWithPath: p) }
        mediaNumber += 1
        debugger.changed(follow: true)
    }

    func quickURL(_ slot: Int) -> URL { stateFolder(Self.key(program)).appendingPathComponent("Quick \(slot).\(Self.stateType)") }
    func quickSave(_ slot: Int = 1) { self.do { try saveState(quickURL(slot)); say("Saved\(slot > 1 ? " in slot \(slot)" : "")") } }
    func quickLoad(_ slot: Int = 1) {
        guard FileManager.default.fileExists(atPath: quickURL(slot).path) else { return say("Nothing’s been saved\(slot > 1 ? " in slot \(slot)" : "") yet") }
        self.do { try loadState(quickURL(slot)); say("Loaded") }
    }
    func saveStateAs() {
        guard host != nil else { return }
        let p = NSSavePanel()
        p.allowedContentTypes = [UTType(filenameExtension: Self.stateType)].compactMap(\.self)
        p.nameFieldStringValue = "\(title).\(Self.stateType)"
        guard p.runModal() == .OK, let u = p.url else { return }
        self.do { try saveState(u) }
    }
    func loadStateFrom() { if let u = choose([Self.stateType], "Choose a state") { open(u) } }

    // MARK: Pictures and movies

    private func newFile(_ kind: String, _ ext: String) -> URL {
        let f = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted)).replacingOccurrences(of: "T", with: " at ")
        let folder = AppSettings.isSelfTest ? AppSettings.folder : URL.picturesDirectory.appendingPathComponent("MacVic")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("\(title.replacingOccurrences(of: "/", with: "-")) \(kind) \(f).\(ext)")
    }
    func screenshot() {
        guard let png = host?.published.picture.television?.png else { return }
        let u = newFile("Screenshot", "png")
        self.do { try png.write(to: u); say("Saved to Pictures ▸ MacVic") }
    }
    func copyScreenshot() {
        guard let i = host?.published.picture.television else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: i, size: .zero)])
        say("Copied")
    }
    func toggleRecording() {
        if let r = recorder {
            host?.setRecorder(nil)
            (recorder, recording) = (nil, nil)
            Task { do { try await r.finish(); say("Saved to Pictures ▸ MacVic") } catch { self.error = error.localizedDescription } }
        } else {
            self.do {
                guard let p = host?.published else { return }
                let r = try VideoRecorder(url: newFile("Movie", "mp4"), like: p.picture, hz: p.hz)
                (recorder, recording) = (r, r.url)
                host?.setRecorder(r)
            }
        }
    }
}

/// The app's windows, opened from anywhere.
@MainActor
enum Windows {
    enum ID: String, CaseIterable {
        case welcome, console, library, tape, disc, hardware, roms, printer, basic, debugger, graphics, agentSetup = "mcp-setup", agentLog = "mcp-log", whatsNew = "whats-new"
    }
    static var action: OpenWindowAction?
    static var dismiss: DismissWindowAction?
    static func adopt(_ open: OpenWindowAction, _ dismiss: DismissWindowAction) {
        let first = action == nil
        (action, self.dismiss) = (open, dismiss)
        if first { Task { AppDelegate.ready() } }
    }
    static func open(_ id: ID) {
        action?(id: id.rawValue)
        NSApp.activate()
    }
}
