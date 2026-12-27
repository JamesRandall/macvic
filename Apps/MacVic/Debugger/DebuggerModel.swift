import AppKit
import VicKit
import SwiftUI

/// What the debugger's windows show. Everything's asked for on the
/// emulation thread, and arrives here.
@MainActor @Observable
final class DebuggerModel {
    struct Line: Identifiable, Equatable {
        var address: UInt32, hex: String, text: String, current: Bool
        var symbol: String?, file: String?, line: Int?, target: UInt32?, note: String?, rom: String?
        var breakpoint: Int?, breakpointEnabled = true
        var cycles = 0
        var id: UInt32 { address }
        init(_ d: JSON) {
            address = u32(d["address"]); hex = d["hex"] as? String ?? ""; text = d["text"] as? String ?? ""; current = d["current"] as? Bool ?? false
            symbol = d["symbol"] as? String; file = d["file"] as? String; line = d["line"] as? Int; note = d["note"] as? String; rom = d["rom"] as? String
            target = d["target"].map(u32); breakpoint = d["breakpoint"] as? Int; breakpointEnabled = d["breakpointEnabled"] as? Bool ?? true
            cycles = d["cycles"] as? Int ?? 0
        }
    }
    struct Register: Identifiable, Equatable { var name: String, value: UInt32, changed = false; var id: String { name } }
    struct Frame: Identifiable { var id: Int, pc: UInt32, name: String, called: String, file: String?, line: Int? }
    struct Breakpoint: Identifiable, Equatable {
        var id: Int, kind: String, place: String, condition: String, log: String, ignore: Int, hits: Int, enabled: Bool, address: UInt32, length: Int
        init(_ d: JSON) {
            id = d["id"] as? Int ?? 0; kind = d["kind"] as? String ?? ""; place = d["place"] as? String ?? ""; condition = d["condition"] as? String ?? ""
            log = d["log"] as? String ?? ""; ignore = d["ignore"] as? Int ?? 0; hits = d["hits"] as? Int ?? 0; enabled = d["enabled"] as? Bool ?? true
            address = u32(d["address"]); length = d["length"] as? Int ?? 1
        }
    }
    struct LogLine: Identifiable { var id: Int, seconds: Double, text: String }
    struct Traced: Identifiable { var id: Int, address: UInt32, text: String, registers: String, place: String }
    struct Hot: Identifiable { var address: UInt32, name: String, cycles: Int, percent: Double; var id: UInt32 { address } }

    // The code in view
    var top: UInt32 = 0 { didSet { if top != oldValue { refreshCode() } } }
    var rows = 30 { didSet { if rows != oldValue { refreshCode() } } }
    private(set) var lines: [Line] = []
    private(set) var pc: UInt32 = 0
    private(set) var hottest = 1
    // Registers
    private(set) var main: [Register] = []
    private(set) var flags = ""
    private(set) var isJammed = false
    private(set) var stack: [Frame] = []
    private(set) var breakpoints: [Breakpoint] = []
    @ObservationIgnored private(set) var hardware: JSON = [:]
    private(set) var hardwareNumber = 0
    // Memory
    var memoryTop: UInt32 = 0x1000 { didSet { if memoryTop != oldValue { refreshMemory() } } }
    var memoryRows = 16 { didSet { if memoryRows != oldValue { refreshMemory() } } }
    private(set) var memory: [UInt8] = []
    private(set) var memoryChanged: Set<Int> = []
    @ObservationIgnored private var memoryAt: UInt32 = 0
    // Logs
    private(set) var log: [LogLine] = []
    @ObservationIgnored private var logLast = 0
    private(set) var tracing = false
    private(set) var profiling = false
    private(set) var trace: [Traced] = []
    private(set) var profile: [Hot] = []
    private(set) var symbolCount = 0
    private(set) var basicLine = 0
    var error: String?
    /// How many windows are looking.
    var watchers = 0 { didSet { if watchers > 0 { poll() } else { timer?.invalidate(); timer = nil } } }
    @ObservationIgnored var wantsTrace = false
    @ObservationIgnored var wantsProfile = false
    @ObservationIgnored var wantsHardware = false
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var waiting = false
    @ObservationIgnored private var sources: [String: [String]] = [:]

    private var machine: Machine { .shared }

    private func poll() {
        refresh()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in MainActor.assumeIsolated {
            let m = Machine.shared
            if m.isOn, !m.paused { m.debugger.refresh() }
        } }
    }

    /// The machine moved, or was changed. `follow` brings the disassembly to where it is.
    func changed(follow: Bool = false) {
        guard watchers > 0 else { return }
        refresh(follow: follow || machine.paused)
    }

    // MARK: Asking

    private func fetch(_ body: @escaping (Vic) throws -> Any, _ then: @escaping (Any) -> Void) {
        guard let h = machine.host else { return }
        h.send { s in
            let r = Result { try body(s) }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                switch r {
                case .success(let v): then(v)
                case .failure(let e): self.error = e.localizedDescription
                }
            } }
        }
    }

    func refresh(follow: Bool = false) {
        guard watchers > 0, !waiting || follow, machine.isOn else { return }
        waiting = true
        let (hw, tr, pr) = (wantsHardware, wantsTrace, wantsProfile), l = logLast
        fetch({ s in
            let status = s.object("status")
            var d: JSON = ["registers": s.object("registers"), "stack": s.list("call_stack"), "breakpoints": s.list("breakpoints"),
                           "log": s.object("log", ["since": l]), "symbols": status["symbols"] ?? 0, "basicLine": status["basicLine"] ?? 0]
            if hw { d["hardware"] = s.object("hardware") }
            if tr { d["trace"] = s.object("trace", ["count": 400]) }
            if pr { d["profile"] = s.object("profile", ["max": 60]) }
            return d
        }) { [self] v in
            waiting = false
            take(v as? JSON ?? [:], follow: follow)
        }
        if !follow { refreshCode() }
        refreshMemory()
    }

    private func take(_ d: JSON, follow: Bool) {
        let r = d["registers"] as? JSON ?? [:]
        let regs = { (names: [String], old: [Register]) -> [Register] in
            let was = Dictionary(old.map { ($0.name, $0.value) }, uniquingKeysWith: { a, _ in a })
            return names.map { n in let v = u32(r[n]); return Register(name: n, value: v, changed: was[n].map { $0 != v } ?? false) }
        }
        main = regs(["a", "x", "y", "sp", "pc", "p"], main)
        flags = r["flags"] as? String ?? ""
        isJammed = r["jammed"] as? Bool ?? false
        pc = u32(r["pc"])
        stack = (d["stack"] as? [JSON] ?? []).enumerated().map { i, f in
            Frame(id: i, pc: u32(f["pc"]), name: f["name"] as? String ?? hex4(u32(f["pc"])), called: f["called"] as? String ?? "", file: f["file"] as? String, line: f["line"] as? Int)
        }
        let b = (d["breakpoints"] as? [JSON] ?? []).map(Breakpoint.init)
        if b != breakpoints { breakpoints = b }
        symbolCount = d["symbols"] as? Int ?? 0
        basicLine = d["basicLine"] as? Int ?? 0
        if let h = d["hardware"] as? JSON { hardware = h; hardwareNumber += 1 }
        if let l = d["log"] as? JSON, let new = l["lines"] as? [JSON], !new.isEmpty {
            log += new.map { LogLine(id: $0["number"] as? Int ?? 0, seconds: $0["seconds"] as? Double ?? 0, text: $0["text"] as? String ?? "") }
            log.removeFirst(max(0, log.count - 5000))
            logLast = l["last"] as? Int ?? logLast
        }
        if let t = d["trace"] as? JSON {
            tracing = t["on"] as? Bool ?? false
            trace = (t["lines"] as? [JSON] ?? []).enumerated().map { i, l in
                Traced(id: i, address: u32(l["address"]), text: l["text"] as? String ?? "", registers: l["registers"] as? String ?? "", place: l["place"] as? String ?? "")
            }
        }
        if let p = d["profile"] as? JSON {
            profiling = p["on"] as? Bool ?? false
            profile = (p["functions"] as? [JSON] ?? []).map { Hot(address: u32($0["address"]), name: $0["name"] as? String ?? "", cycles: $0["cycles"] as? Int ?? 0, percent: $0["percent"] as? Double ?? 0) }
        }
        if follow { show(pc) }
    }

    private func refreshCode() {
        guard watchers > 0 else { return }
        let (at, n) = (top, rows)
        fetch({ $0.list("disassemble", ["address": at, "count": n]) }) { [self] v in
            guard at == top else { return }
            lines = (v as? [JSON] ?? []).map(Line.init)
            hottest = max(1, lines.map(\.cycles).max() ?? 1)
        }
    }

    private func refreshMemory() {
        guard watchers > 0 else { return }
        let (at, n) = (memoryTop, memoryRows * 16)
        fetch({ $0.peek(at, n) }) { [self] v in
            guard at == memoryTop, let b = v as? [UInt8] else { return }
            memoryChanged = memoryAt == at && memory.count == b.count ? Set(b.indices.filter { b[$0] != memory[$0] }) : []
            memoryAt = at
            memory = b
        }
    }

    // MARK: Doing

    /// A command, then a look at what it changed.
    func run(_ name: String, _ a: JSON = [:], then: ((Any) -> Void)? = nil) {
        fetch({ try $0.command(name, a) }) { [self] v in then?(v); refresh(); refreshCode() }
    }

    func step(_ kind: String, _ a: JSON = [:]) {
        guard machine.host != nil else { return }
        run("step", a.merging(["kind": kind]) { x, _ in x }) { _ in Machine.shared.resume() }
    }
    func goBack(_ command: String) {
        machine.pause()
        run(command) { [self] _ in refresh(follow: true) }
    }
    /// F7 and ⇧F7 can each set off the other's button, and F5 ⇧F5's, so for a key it's whether Shift's down that counts. A click's what was clicked.
    private static func shifted(_ key: Int) -> Bool? {
        guard let e = NSApp.currentEvent, e.type == .keyDown, Int(e.keyCode) == key else { return nil }
        return e.modifierFlags.contains(.shift)
    }
    func f7(back: Bool) { if Self.shifted(98) ?? back { goBack("back") } else { step("into") } }
    func shiftF5() { if Self.shifted(96) ?? true { goBack("reverse_continue") } }

    /// Puts an address at the top, or so many instructions down.
    func look(at a: UInt32, below n: Int = 0) {
        guard n > 0 else { top = a & 0xFFFF; return }
        fetch({ $0.list("disassemble", ["address": a, "before": n, "count": 1]) }) { [self] v in top = u32((v as? [JSON])?.first?["address"]) }
    }
    /// Brings an address into view, if it isn't.
    func show(_ a: UInt32) {
        if let i = lines.firstIndex(where: { $0.address == a }), i < rows - 4 { refreshCode() } else { look(at: a, below: rows / 3) }
    }
    /// By instructions, which are of any length.
    func scroll(_ n: Int) {
        if n > 0, lines.count > n { top = lines[n].address } else if n < 0 { look(at: top, below: -n) }
    }
    func go(_ expression: String, then: @escaping (UInt32) -> Void) {
        fetch({ try $0.command("evaluate", ["expression": expression]) }) { v in then(u32((v as? JSON)?["value"])) }
    }

    func toggleBreakpoint(_ l: Line) {
        if let id = l.breakpoint { run("delete_breakpoint", ["id": id]) } else { run("add_breakpoint", ["address": l.address]) }
    }
    func patch(_ address: UInt32, _ source: String) { run("assemble", ["address": address, "source": source, "write": true]) }
    func write(_ address: UInt32, _ byte: UInt8) { run("poke", ["address": address, "value": Int(byte), "size": 1]) }
    func setRegister(_ name: String, _ value: String) { run("set_register", ["name": name, "value": value]) }
    func clearLogs() { log = []; run("clear_log") }

    func loadSymbols() {
        let p = NSOpenPanel()
        p.message = "Choose symbols, from VICE, ACME, 64tass, ca65 or KickAssembler"
        guard p.runModal() == .OK, let u = p.url else { return }
        run("load_symbols", ["path": u.path]) { v in
            let d = v as? JSON ?? [:]
            Machine.shared.say("Loaded \(d["symbols"] as? Int ?? 0) symbols")
        }
    }

    /// A line of the user's own source, if it's where the program says.
    func source(_ file: String, _ line: Int) -> String? {
        if sources[file] == nil { sources[file] = (try? String(contentsOfFile: file, encoding: .utf8))?.components(separatedBy: "\n") ?? [] }
        let l = sources[file]!
        return l.indices.contains(line - 1) ? l[line - 1].trimmingCharacters(in: .whitespaces) : nil
    }
}

func u32(_ v: Any?) -> UInt32 { (v as? NSNumber).map { UInt32(truncatingIfNeeded: $0.int64Value) } ?? 0 }
/// Four digits, or as many as it takes.
func hex4(_ v: UInt32) -> String { String(format: "%04X", v) }
