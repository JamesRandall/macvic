#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import Foundation
import VicKit

#if canImport(Glibc)
private let streamSocket = Int32(SOCK_STREAM.rawValue)
#else
private let streamSocket = SOCK_STREAM
#endif

/// The local socket the app serves agent tools on, so `macvic-mcp --attach`
/// can drive the machine you are watching. One JSON object per line each
/// way: {"tool": name, "arguments": {...}} (or {"list": true}) in, a result
/// out. The socket lives in the user's Application Support folder and is
/// only accessible to the user.
public enum AgentSocket {
    public static var defaultPath: String {
        if let p = ProcessInfo.processInfo.environment["MACVIC_AGENT_SOCKET"], !p.isEmpty { return p }
        #if os(Linux)
        // Sockets go in the user's runtime folder, which is private and cleared at logout, when there is one.
        if let r = ProcessInfo.processInfo.environment["XDG_RUNTIME_DIR"], r.hasPrefix("/") {
            try? FileManager.default.createDirectory(atPath: r + "/MacVic", withIntermediateDirectories: true)
            return r + "/MacVic/agent.sock"
        }
        #endif
        try? FileManager.default.createDirectory(atPath: AgentPaths.supportDirectory, withIntermediateDirectories: true)
        return (AgentPaths.supportDirectory as NSString).appendingPathComponent("agent.sock")
    }

    static func address(_ path: String) -> sockaddr_un {
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &a.sun_path) { buf in
            let bytes = Array(path.utf8.prefix(buf.count - 1))
            buf.copyBytes(from: bytes)
            buf[bytes.count] = 0
        }
        return a
    }

    static func connect(_ path: String) -> Int32? {
        let fd = socket(AF_UNIX, streamSocket, 0)
        guard fd >= 0 else { return nil }
        var a = address(path)
        #if canImport(Darwin)
        let r = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        #else
        let r = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Glibc.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        #endif
        if r != 0 { close(fd); return nil }
        return fd
    }

    final class LineReader {
        let fd: Int32
        var buffer = Data()
        init(fd: Int32) { self.fd = fd }
        func readLine() -> String? {
            while true {
                if let nl = buffer.firstIndex(of: 0x0A) {
                    let line = buffer[buffer.startIndex..<nl]
                    buffer.removeSubrange(buffer.startIndex...nl)
                    return String(decoding: line, as: UTF8.self)
                }
                var chunk = [UInt8](repeating: 0, count: 65536)
                #if canImport(Darwin)
                let n = Darwin.read(fd, &chunk, chunk.count)
                #else
                let n = Glibc.read(fd, &chunk, chunk.count)
                #endif
                guard n > 0 else { return nil }
                buffer.append(contentsOf: chunk[0..<n])
            }
        }
    }

    static func writeLine(_ fd: Int32, _ obj: Any) -> Bool {
        guard var d = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else { return false }
        d.append(0x0A)
        return d.withUnsafeBytes { buf in
            var off = 0
            while off < buf.count {
                #if canImport(Darwin)
                let n = Darwin.write(fd, buf.baseAddress! + off, buf.count - off)
                #else
                let n = Glibc.write(fd, buf.baseAddress! + off, buf.count - off)
                #endif
                if n <= 0 { return false }
                off += n
            }
            return true
        }
    }
}

/// Serves tools on the agent socket (in the app), a thread per client.
public final class AgentSocketServer: @unchecked Sendable {
    let tools: ToolProvider
    /// What debug adapters drive, for clients that ask to be one: {"dap": true}, and from then on DAP.
    let machine: AgentMachine?
    let path: String
    /// Called with true when a debugger attaches and false when it goes.
    public var onDebugger: ((Bool) -> Void)?
    private var listener: Int32 = -1
    /// Called with true when an agent connects and false when it goes.
    public var onConnection: ((Bool) -> Void)?

    public enum StartError: Error { case inUse }

    public init(tools: ToolProvider, machine: AgentMachine? = nil, path: String = AgentSocket.defaultPath) {
        self.tools = tools
        self.machine = machine
        self.path = path
    }

    public func start() throws {
        // Writing to an agent that's gone is an error, and not the end of us.
        signal(SIGPIPE, SIG_IGN)
        // A stale socket from a crashed run is replaced; a live one is not.
        if let fd = AgentSocket.connect(path) {
            close(fd)
            throw StartError.inUse
        }
        unlink(path)
        let fd = socket(AF_UNIX, streamSocket, 0)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        var a = AgentSocket.address(path)
        let r = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard r == 0, listen(fd, 4) == 0 else { close(fd); throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        chmod(path, 0o600)
        listener = fd
        let t = Thread { [weak self] in self?.acceptLoop() }
        t.name = "MacVic agent socket"
        t.start()
    }

    private func acceptLoop() {
        while true {
            let client = accept(listener, nil, nil)
            guard client >= 0 else { return }
            let t = Thread { [weak self] in self?.serve(client) }
            t.name = "MacVic agent"
            t.start()
        }
    }

    private func serve(_ client: Int32) {
        onConnection?(true)
        defer { close(client); onConnection?(false) }
        let reader = AgentSocket.LineReader(fd: client)
        while let line = reader.readLine() {
            let reply: Any
            if let d = line.data(using: .utf8), let msg = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                if msg["dap"] as? Bool == true, let machine {
                    onDebugger?(true)
                    let h = FileHandle(fileDescriptor: client, closeOnDealloc: false)
                    DAPServer(machine: machine, input: h, output: h).run()
                    onDebugger?(false)
                    return
                }
                if msg["list"] as? Bool == true {
                    reply = ["tools": tools.toolList]
                } else if let tool = msg["tool"] as? String {
                    reply = tools.call(tool, msg["arguments"] as? [String: Any] ?? [:])
                } else {
                    reply = errorResult("bad request")
                }
            } else {
                reply = errorResult("bad request")
            }
            if !AgentSocket.writeLine(client, reply) { break }
        }
    }
}

/// `macvic-mcp --dap --attach`: passes everything between an editor and the app.
public enum DAPRelay {
    /// Opens the app if it isn’t running. Returns when either end goes.
    public static func run(path: String = AgentSocket.defaultPath) throws {
        var fd = AgentSocket.connect(path)
        let app = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        if fd == nil, app.pathExtension == "app" {
            let open = Process()
            open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            open.arguments = [app.path]
            try open.run()
            for _ in 0..<100 where fd == nil { usleep(100_000); fd = AgentSocket.connect(path) }
        }
        #if os(Linux)
        // (Installed, it's beside this.)
        let beside = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath().deletingLastPathComponent().appendingPathComponent("MacVic")
        if fd == nil, FileManager.default.isExecutableFile(atPath: beside.path) {
            let open = Process()
            open.executableURL = beside
            // (Not on this one's output, which is the editor's.)
            (open.standardInput, open.standardOutput, open.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice, FileHandle.nullDevice)
            try open.run()
            for _ in 0..<100 where fd == nil { usleep(100_000); fd = AgentSocket.connect(path) }
        }
        #endif
        guard let fd else { throw VicError("MacVic isn’t running. Open it, or debug without “attach” for a Vic without a window.") }
        guard AgentSocket.writeLine(fd, ["dap": true]) else { throw VicError("MacVic didn’t answer.") }
        let t = Thread {
            pump(from: 0, to: fd)
            shutdown(fd, Int32(SHUT_WR))
        }
        t.start()
        pump(from: fd, to: 1)
    }
    private static func pump(from: Int32, to: Int32) {
        var b = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(from, &b, b.count)
            guard n > 0 else { return }
            var off = 0
            while off < n {
                let w = b.withUnsafeBytes { write(to, $0.baseAddress! + off, n - off) }
                guard w > 0 else { return }
                off += w
            }
        }
    }
}

/// `macvic-mcp --attach`: forwards tool calls to the running app. Path
/// arguments are made absolute here, since the app has a different
/// working directory.
public final class AppConnection: ToolProvider {
    let path: String
    private var fd: Int32?
    private var reader: AgentSocket.LineReader?
    static let pathKeys: Set<String> = ["path", "from", "to"]
    static func absolute(_ p: String) -> String {
        let e = (p as NSString).expandingTildeInPath
        return e.hasPrefix("/") || e.isEmpty ? e : (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent(e)
    }

    public init(path: String = AgentSocket.defaultPath) { self.path = path }

    private func request(_ msg: [String: Any]) -> [String: Any]? {
        for _ in 0..<2 {
            if fd == nil, let c = AgentSocket.connect(path) { fd = c; reader = AgentSocket.LineReader(fd: c) }
            guard let fd, let reader else { return nil }
            if AgentSocket.writeLine(fd, msg), let line = reader.readLine(), let d = line.data(using: .utf8),
               let reply = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                return reply
            }
            close(fd); self.fd = nil; self.reader = nil // reconnect once (app restarted)
        }
        return nil
    }

    public var toolList: [[String: Any]] {
        (request(["list": true])?["tools"] as? [[String: Any]]) ?? []
    }

    public func call(_ name: String, _ arguments: [String: Any]) -> [String: Any] {
        var args = arguments
        for k in Self.pathKeys { if let p = args[k] as? String { args[k] = Self.absolute(p) } }
        return request(["tool": name, "arguments": args])
            ?? errorResult("MacVic isn't running (no agent socket at \(path)). Open the app, or run macvic-mcp without --attach for a Vic without a window.")
    }
}
