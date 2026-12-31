#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import VicKit

public protocol ToolProvider: AnyObject {
    var toolList: [[String: Any]] { get }
    func call(_ name: String, _ arguments: [String: Any]) -> [String: Any]
}

public func textResult(_ s: String) -> [String: Any] { ["content": [["type": "text", "text": s]]] }
public func errorResult(_ s: String) -> [String: Any] { ["content": [["type": "text", "text": s]], "isError": true] }
func imageResult(_ png: Data, _ text: String) -> [String: Any] {
    ["content": [["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"], ["type": "text", "text": text]]]
}

public let agentInstructions = """
MacVic is a Commodore VIC-20 (6502, VIC-I, two VIAs, 5K and up to 35K more, BASIC V2) with a full debugger. Type at it with type_text, hold keys with press_keys, \
load discs, tapes, cartridges, BASIC and 6502 source with open, let it run with run, and look at it with read_screen (the text) or screenshot. \
Write whole programs with set_listing (BASIC) or open on an .asm file (machine code, with source-level debugging). \
Everything is exact and repeatable: keep and restore take instant snapshots, and rewind, step_back and reverse_continue go back in time. \
Addresses can be numbers, hex strings ("$1010", "0x1010"), symbols, or expressions ("[$FB] + y"); the KERNAL's calls are named already (CHROUT is $FFD2). \
The screen is 22 by 23. Without more memory, or with 3K, it's at $1E00 and its colours at $9600, and BASIC programs start at $1001 (or $0401); with 8K or more they're at $1000, $9400 and $1201. status and machine say which. Machine code that comes with .basic and .run starts wherever its .org says, and open plugs in the memory that suits it. \
Its BASIC and KERNAL are free ones, not Commodore's, unless its owner has fitted their own: documented calls, vectors and variables are where they always were. \
There's one joystick (joy up, joy fire). A stopped Vic stays stopped until continue, step or run.
"""

/// The tools agents get. Most are the core's own commands, described.
public final class VicTools: ToolProvider {
    typealias Args = [String: Any]
    struct Tool {
        let name: String
        let about: String
        var properties: [String: [String: Any]] = [:]
        var required: [String] = []
        let run: (VicTools, Args) throws -> [String: Any]
    }

    let machine: AgentMachine

    public init(machine: AgentMachine) { self.machine = machine }

    public var toolList: [[String: Any]] {
        Self.tools.map { ["name": $0.name, "description": $0.about,
                          "inputSchema": ["type": "object", "properties": $0.properties, "required": $0.required] as [String: Any]] }
    }

    public func call(_ name: String, _ arguments: [String: Any]) -> [String: Any] {
        guard let t = Self.tools.first(where: { $0.name == name }) else { return errorResult("There's no tool called \(name).") }
        if let missing = t.required.first(where: { arguments[$0] == nil || arguments[$0] is NSNull }) { return errorResult("\(name) needs “\(missing)”.") }
        do { return try t.run(self, arguments) } catch { return errorResult(error.localizedDescription) }
    }

    // MARK: Helpers

    static func text(_ d: String) -> [String: Any] { ["type": "string", "description": d] }
    static func number(_ d: String) -> [String: Any] { ["type": "number", "description": d] }
    static func flag(_ d: String) -> [String: Any] { ["type": "boolean", "description": d] }
    static func address(_ d: String) -> [String: Any] { ["type": ["string", "integer"], "description": d + " A number, hex, a symbol or an expression."] }
    static func choice(_ d: String, _ c: [String]) -> [String: Any] { ["type": "string", "enum": c, "description": d] }
    static let keyNames: [String: Any] = ["type": "array", "items": ["type": "string", "enum": Keys.named.map(\.name)], "description": "Keys to hold, together"]

    static func hex(_ v: Any?) -> String { String(format: "$%04X", UInt32(truncatingIfNeeded: (v as? NSNumber)?.int64Value ?? 0)) }
    static func byte(_ v: Any?) -> String { String(format: "$%02X", UInt32(truncatingIfNeeded: (v as? NSNumber)?.int64Value ?? 0)) }

    /// JSON, with addresses as people write them.
    static func pretty(_ v: Any) -> [String: Any] {
        let keys: Set = ["address", "pc", "function", "target", "load", "entry", "screen", "bank", "characters", "colourMemory", "from", "to"]
        func tidy(_ v: Any, _ key: String?) -> Any {
            if let d = v as? [String: Any] { return Dictionary(uniqueKeysWithValues: d.map { ($0.key, tidy($0.value, $0.key)) }) }
            if let a = v as? [Any] { return a.map { tidy($0, key == "addresses" ? "address" : nil) } }
            if let key, keys.contains(key), let n = v as? NSNumber { return hex(n) }
            return v
        }
        let t = tidy(v, nil)
        guard JSONSerialization.isValidJSONObject(t), let d = try? JSONSerialization.data(withJSONObject: t, options: [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted]) else {
            return textResult(t is NSNull ? "Done." : "\(t)")
        }
        return textResult(String(decoding: d, as: UTF8.self))
    }

    func command(_ name: String, _ a: Args = [:]) throws -> Any { try machine.use { try $0.command(name, a) } }

    /// Where it is now, in a line or two.
    func place(_ why: [String: Any]?) throws -> [String: Any] {
        let s = try machine.use { s -> String in
            let st = s.object("status")
            let d = s.list("disassemble", ["count": 1]).first ?? [:]
            let place = (st["place"] as? String).map { " (\($0))" } ?? ""
            return "\(Self.hex(st["pc"]))\(place): \(d["text"] as? String ?? "")\nframe \(st["frame"] ?? 0), \(String(format: "%.3f", st["seconds"] as? Double ?? 0)) s"
        }
        let head = (why?["text"] as? String).map { $0 + "\n" } ?? ""
        return textResult(head + s)
    }

    func run(_ seconds: Double, keys: [String]? = nil) throws -> [String: Any]? {
        let input = try keys.map { l in Keys(try l.map { n in
            guard let k = Keys.code(n) else { throw VicError("“\(n)” isn’t a key. They’re: \(Keys.named.map(\.name).joined(separator: ", ")).") }
            return k
        }) }
        return try machine.advance(seconds: min(max(seconds, 0), 600), input: input)
    }

    /// Sets a step going, and waits for it.
    func step(_ a: Args) throws -> [String: Any] {
        _ = try command("step", a)
        let why = try machine.advance(seconds: a["timeout"] as? Double ?? 10, input: nil)
        if why == nil {
            _ = try command("cancel_step")
            return try place(["text": "It hasn’t got there yet, and has been left where it is."])
        }
        return try place(why)
    }

    static func passes(_ name: String, _ about: String, _ properties: [String: [String: Any]] = [:], required: [String] = [], command: String? = nil) -> Tool {
        Tool(name: name, about: about, properties: properties, required: required) { t, a in pretty(try t.command(command ?? name, a)) }
    }

    // MARK: The tools

    static let tools: [Tool] = [
        passes("status", "What the Vic's doing: where the program is, time, screen mode, tape, discs, hardware, and which line of BASIC is running."),
        Tool(name: "open", about: "Load and start a file: a disc (d64, d71, d81, g64), tape (tap, t64), cartridge (crt, or images named for their addresses, such as .a0), program (prg, p00), BASIC (bas, as text or tokens), or 6502 source (asm, assembled with its symbols), or a zip of one. A tape or disc is loaded as a person would, which takes a while: run on, then read_screen.",
             properties: ["path": text("The file"), "start": flag("Restart the Vic and start it (the default); false only puts a tape or disc in"), "drive": number("For a disc: 8 or 9"), "memory": text("How much memory to have plugged in for it: unexpanded, 3K, 8K, 16K, 24K or 35K. Without this it’s worked out"), "address": address("For a plain cartridge image: where it goes, such as $A000."),
                          "command": text("For a disc: what to type to start it, such as LOAD\"GAME\",8,1"), "stopAtStart": flag("For source: stop at its first instruction")], required: ["path"]) { t, a in
            pretty(try t.machine.open(a["path"] as? String ?? "", a))
        },
        Tool(name: "power_cycle", about: "Switch the Vic off and on again. It takes a couple of seconds to get to BASIC’s READY.") { t, _ in
            _ = try t.command("power_cycle"); return textResult("Switched off and on again.")
        },
        passes("reset", "Reset the Vic. (RUN/STOP and RESTORE, with press_keys, is gentler: it stops a program and keeps it.)"),
        Tool(name: "run", about: "Let the Vic run for some emulated seconds. Says so if a breakpoint stops it first.",
             properties: ["seconds": number("How long (1)")]) { t, a in
            try t.place(try t.run(a["seconds"] as? Double ?? 1))
        },
        Tool(name: "type_text", about: "Type at the keyboard, then run on until it's all been typed and for a moment after, and give the screen's text. End a line with \\n for RETURN. Small letters are the Vic’s unshifted ones, which it shows as capitals.",
             properties: ["text": text("What to type"), "after": number("Emulated seconds to run on afterwards (0.5)")], required: ["text"]) { t, a in
            _ = try t.command("type", ["text": a["text"] as? String ?? ""])
            for _ in 0..<600 {
                if let why = try t.run(0.1) { return try t.place(why) }
                if try t.machine.use({ !$0.lights.contains(.typing) }) { break }
            }
            if let why = try t.run(a["after"] as? Double ?? 0.5) { return try t.place(why) }
            return textResult(try t.machine.use { $0.screenText.trimmingCharacters(in: .newlines) })
        },
        Tool(name: "press_keys", about: "Hold keys (or the joystick: joy up, joy fire…) for a time, let go, then run on for a moment. For games.",
             properties: ["keys": keyNames, "seconds": number("How long to hold them (0.1)"), "after": number("How long to run on afterwards (0.1)")], required: ["keys"]) { t, a in
            let why = try t.run(a["seconds"] as? Double ?? 0.1, keys: a["keys"] as? [String] ?? [])
            return try t.place(try why ?? t.run(a["after"] as? Double ?? 0.1))
        },
        Tool(name: "play", about: "A sequence of keys in one go, for menus and games.",
             properties: ["steps": ["type": "array", "items": ["type": "object", "properties": ["keys": keyNames, "seconds": number("How long (0.1)")]] as [String: Any],
                                    "description": "In order; no keys is a wait"]], required: ["steps"]) { t, a in
            for s in a["steps"] as? [[String: Any]] ?? [] {
                if let why = try t.run(s["seconds"] as? Double ?? 0.1, keys: s["keys"] as? [String] ?? []) { return try t.place(why) }
            }
            return try t.place(try t.run(0.1))
        },
        Tool(name: "read_screen", about: "The text on the screen, in the Vic's own characters. (Graphics are ▒.)") { t, _ in textResult(try t.machine.use { $0.screenText.trimmingCharacters(in: .newlines) }) },
        Tool(name: "screenshot", about: "The picture on the television now.") { t, _ in
            let p = try t.machine.use { $0.picture() }
            guard let png = p.television?.png else { return errorResult("There’s no picture.") }
            return imageResult(png, "Frame \(p.number)")
        },
        Tool(name: "basic_listing", about: "The BASIC program in memory, as text, and the line it's running.") { t, _ in
            let r = try t.command("listing") as? [String: Any] ?? [:], now = r["current"] as? Int ?? 0
            let l = (r["lines"] as? [[String: Any]] ?? []).map { "\($0["number"] as? Int == now && now > 0 ? "→" : "")\($0["number"] ?? "") \($0["text"] ?? "")" }
            return textResult(l.isEmpty ? "There’s no program." : l.joined(separator: "\n"))
        },
        passes("set_listing", "Make some text the Vic's BASIC program, all at once, and run it if asked.", ["text": text("Numbered lines of BASIC V2. Abbreviate nothing; {clr}, {down}, {rvs on}, {red} and so on in strings are the control characters"), "run": flag("Restart the Vic and RUN it"), "restart": flag("Restart the Vic, but don't RUN it")], required: ["text"]),
        passes("basic_variables", "The BASIC program's variables and arrays.", command: "variables"),
        passes("tape", "Work the Datasette, or see what's on the tape. SAVE to a blank one with record, then finish.", ["do": choice("What to do", ["play", "stop", "rewind", "seek", "eject", "record", "finish"]), "seconds": number("Where to seek to"), "path": text("For finish: a TAP file to keep it in")]),
        passes("disc", "What's on a disc, or do something with it: copy files out or in, or start a blank one.",
               ["drive": number("8 or 9"), "do": choice("What to do", ["eject", "blank", "protect", "save", "add", "extract", "delete"]), "file": text("The file's name on the disc"), "path": text("For save: a file of the disc's own sort, such as a D64"), "name": text("For blank: the disc's name"), "format": choice("For blank: what sort", ["d64", "d71", "d81", "g64"]),
                "from": text("For add: the file on the Mac"), "to": text("For extract: where on the Mac; without it, the contents are given"), "text": flag("For extract: BASIC, or a sequential file, as text"), "kind": choice("For add: what sort of file (a .bas text file becomes a program)", ["prg", "seq", "usr"])]),
        passes("cartridge", "The cartridge that's in, or pull it out, or save it (those with flash memory can be written to).", ["do": choice("What to do", ["eject", "save"]), "path": text("For save: a CRT file")]),
        passes("freeze", "Press the button on a cartridge that has one, such as a Mega-Cart or a Final Expansion."),
        passes("printer_output", "What the Vic has printed (OPEN 4,4 then PRINT#4).", ["since": number("Only after this many characters")], command: "printer"),
        passes("machine", "What's plugged in."),
        passes("set_machine", "Change the hardware, which restarts the Vic.", ["standard": choice("Its television", ["PAL", "NTSC"]), "memory": ["description": "What’s plugged in: “automatic” (what each program needs), “unexpanded”, “3K”, “8K”, “16K”, “24K” or “35K”, or a list of blocks from 0, 1, 2, 3 and 5"], "drives": ["type": "array", "items": ["type": "boolean"], "description": "Whether drives 8 and 9 are plugged in"], "trueDrive": flag("Emulate the whole 1541, which needs its ROM"), "printer": flag("A printer"),
                                                                             "roms": ["type": "array", "items": ["type": "string"], "description": "The user's own ROM files to use (BASIC, KERNAL, characters, 1541), instead of the free ones. Empty for the free ones again"]]),
        passes("keep", "Take an instant snapshot of the whole Vic, under a name.", ["name": text("What to call it")]),
        Tool(name: "restore", about: "Go back to a kept snapshot, exactly.", properties: ["name": text("Which")]) { t, a in
            _ = try t.command("restore", a); return try t.place(["text": "Restored."])
        },
        passes("snapshots", "The snapshots that have been kept."),
        Tool(name: "save_state", about: "Save the Vic to a file.", properties: ["path": text("Where")], required: ["path"]) { t, a in
            try t.machine.use { $0.saveState() }.write(to: URL(fileURLWithPath: a["path"] as? String ?? ""))
            return textResult("Saved.")
        },
        Tool(name: "load_state", about: "Load a saved Vic from a file.", properties: ["path": text("Which")], required: ["path"]) { t, a in
            let d = try Data(contentsOf: URL(fileURLWithPath: a["path"] as? String ?? ""))
            try t.machine.use { try $0.loadState(d) }
            return try t.place(["text": "Loaded."])
        },
        passes("options", "How the Vic behaves.", ["tapeSound": flag("Hear the tape"), "greenScreen": flag("A green monitor"), "mutedChannels": number("A mask of the voices to silence: bass 1, alto 2, soprano 4 and noise 8")]),
        Tool(name: "pause", about: "Hold the Vic still (in the app).") { t, _ in try t.machine.setRunning(false); return try t.place(["text": "Paused."]) },
        Tool(name: "continue", about: "Carry on after a breakpoint. In the app it then runs by itself; without a window, for up to `seconds`.",
             properties: ["seconds": number("How long to wait for the next breakpoint (5)")]) { t, a in
            let why = try t.machine.advance(seconds: a["seconds"] as? Double ?? 5, input: nil)
            if why == nil { try? t.machine.setRunning(true) }
            return try t.place(why ?? ["text": "Still running: nothing stopped it."])
        },
        Tool(name: "step", about: "Step the CPU: into (one instruction, or `count`), over calls, out of the subroutine, by source line, to the next frame, line of the picture or interrupt, or by a statement of BASIC.",
             properties: ["kind": choice("What to step", ["into", "over", "out", "line", "line_over", "frame", "scanline", "interrupt", "basic"]),
                          "count": number("How many (1)"), "line": number("The scanline to stop at")]) { t, a in try t.step(a) },
        Tool(name: "run_to", about: "Run until the program reaches an address.",
             properties: ["address": address("Where to stop."), "timeout": number("Emulated seconds to wait (10)")], required: ["address"]) { t, a in
            var a = a; a["kind"] = "to"; return try t.step(a)
        },
        Tool(name: "step_back", about: "Undo instructions: the Vic goes back in time.", properties: ["count": number("How many (1)")]) { t, a in
            _ = try t.command("back", a); return try t.place(nil)
        },
        Tool(name: "reverse_continue", about: "Run backwards to the last time a breakpoint or watchpoint would have stopped it: who wrote this value?") { t, _ in
            let r = try t.command("reverse_continue") as? [String: Any]
            return try t.place(r?["reason"] as? [String: Any])
        },
        Tool(name: "rewind", about: "Go back some seconds (up to about a minute).", properties: ["seconds": number("How far (1)")]) { t, a in
            _ = try t.command("rewind", a); return try t.place(nil)
        },
        Tool(name: "registers", about: "The 6502's registers.") { t, _ in
            let r = try t.command("registers") as? [String: Any] ?? [:]
            return textResult("pc=\(hex(r["pc"])) " + ["a", "x", "y", "sp"].map { "\($0)=\(byte(r[$0]))" }.joined(separator: " ") + "\nflags=\(r["flags"] ?? "")\((r["jammed"] as? Bool ?? false) ? " jammed" : "")")
        },
        passes("set_register", "Change a register.", ["name": text("Such as a, x, sp or pc"), "value": address("Its new value.")], required: ["name", "value"]),
        Tool(name: "read_memory", about: "Memory, as hex and text.", properties: ["address": address("Where."), "length": number("How many bytes (128)")], required: ["address"]) { t, a in
            var a = a; a["length"] = min((a["length"] as? NSNumber)?.intValue ?? 128, 16384)
            let r = try t.command("peek", a) as? [String: Any] ?? [:]
            let at = UInt32(truncatingIfNeeded: (r["address"] as? NSNumber)?.int64Value ?? 0)
            let b = Array((r["hex"] as? String ?? "").utf8)
            let bytes = stride(from: 0, to: b.count, by: 2).compactMap { UInt8(String(decoding: b[$0..<$0 + 2], as: UTF8.self), radix: 16) }
            return textResult(stride(from: 0, to: bytes.count, by: 16).map { i in
                let row = bytes[i..<min(i + 16, bytes.count)]
                let h = row.map { String(format: "%02X", $0) }.joined(separator: " ").padding(toLength: 47, withPad: " ", startingAt: 0)
                return String(format: "%04X  ", at &+ UInt32(i)) + h + "  " + String(row.map { (32..<127).contains($0) ? Character(UnicodeScalar($0)) : "." })
            }.joined(separator: "\n"))
        },
        passes("write_memory", "Change memory: hex bytes, text, or a value of 1 or 2 bytes.",
               ["address": address("Where."), "hex": text("Bytes, such as \"0A 00\""), "text": text("Text, in PETSCII: small letters are the Vic's capitals"), "value": address("A number."), "size": number("Its size: 1 or 2 bytes")],
               required: ["address"], command: "poke"),
        passes("search_memory", "Find bytes, text or a value in RAM. Give an earlier search's addresses as `within` to narrow it down as the value changes.",
               ["hex": text("Bytes"), "text": text("Text"), "value": address("A number."), "size": number("1 or 2 bytes"),
                "within": ["type": "array", "items": ["type": "integer"], "description": "Addresses to look at again"], "max": number("How many to list (100)")], command: "search"),
        Tool(name: "disassemble", about: "The code at an address (or where the program is).",
             properties: ["address": address("Where (PC)."), "count": number("Instructions (24)"), "before": number("Instructions before it to show too")]) { t, a in
            var a = a; if a["count"] == nil { a["count"] = 24 }
            let l = try t.command("disassemble", a) as? [[String: Any]] ?? []
            return textResult(l.map { d in
                let head = (d["symbol"] as? String).map { "\($0):\n" } ?? ""
                let mark = d["current"] as? Bool == true ? "→" : d["breakpoint"] != nil ? "●" : " "
                let note = (d["note"] as? String).map { "   ; \($0)" } ?? ""
                return "\(head)\(mark) \(hex(d["address"]).dropFirst())  \((d["hex"] as? String ?? "").padding(toLength: 8, withPad: " ", startingAt: 0))  \(d["text"] ?? "")\(note)"
            }.joined(separator: "\n"))
        },
        passes("assemble", "Assemble 6502 code at an address, and with write put it in memory. (For whole programs, use open with an .asm file.)",
               ["address": address("Where it goes."), "source": text("One instruction, label or directive to a line"), "write": flag("Put it in memory")], required: ["address", "source"]),
        passes("add_breakpoint", "Stop when code runs (execute), memory is read or written (read, write, access), there's an interrupt, the program crashes, the beam gets to a line of the picture (scanline), or BASIC gets to a line.",
               ["kind": choice("What sort (execute)", ["execute", "read", "write", "access", "interrupt", "crash", "scanline", "basic"]),
                "address": address("Where."), "length": number("Bytes to watch (1)"), "source": choice("For interrupt: which", ["any", "irq", "nmi"]),
                "file": text("Or a source file…"), "line": number("…and line; or for basic and scanline, the line's number"),
                "condition": text("Only when this is true, such as a == 5 && [$FB + x] > 100"), "log": text("Don't stop: log this, with {expressions}"),
                "ignore": number("Let it pass this many times first")]),
        passes("breakpoints", "The breakpoints, and how often each has been met."),
        passes("update_breakpoint", "Change a breakpoint.", ["id": number("Which"), "enabled": flag("On or off"), "condition": text("A condition"), "log": text("Text to log"), "ignore": number("Times to ignore")], required: ["id"]),
        passes("delete_breakpoint", "Delete a breakpoint, or all of them.", ["id": number("Which"), "all": flag("All of them")]),
        passes("call_stack", "Who called whom to get here."),
        passes("evaluate", "Work out an expression: registers, symbols, [a byte], w[a word], and C's operators.", ["expression": text("Such as w[$FB] + y")], required: ["expression"]),
        passes("hardware", "The hardware's state: the VIC-I and its voices, both VIAs, the memory map, cartridge, tape and discs."),
        passes("trace", "Record every instruction. Turn it on, run, then read the last of them with the values they made.", ["on": flag("Start or stop"), "count": number("How many to list (100)")]),
        passes("profile", "Find where the time goes, by function. Turn it on, run, then read it.", ["on": flag("Start or stop"), "clear": flag("Start again from nothing"), "max": number("How many functions (40)")]),
        passes("debug_log", "What log points have written.", ["since": number("Only lines after this number")], command: "log"),
        passes("load_symbols", "Names for addresses, from VICE, ACME, 64tass, ca65 or KickAssembler, or lines of \"name = address\".",
               ["path": text("The file"), "replace": flag("Forget the others")], required: ["path"]),
        passes("find_symbols", "Look symbols up by name.", ["text": text("Part of the name"), "max": number("How many (100)")]),
        passes("add_symbol", "Name an address.", ["name": text("Its name"), "address": address("Where.")], required: ["name", "address"]),
    ]
}
