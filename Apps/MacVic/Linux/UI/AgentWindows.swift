import CGtk
import Foundation

/// Connecting an AI agent to this copy of the app, and what agents have done.
@MainActor
enum AgentWindows {
    private static var record: AgentLog { .shared }
    static var server: URL { Files.executable.deletingLastPathComponent().appendingPathComponent(App.command + "-mcp") }
    static var shellPath: String { "'" + server.path.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    static var tomlPath: String { "\"" + server.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }

    static func setup() -> Window {
        let status = ActionRow("Status")
        status.track { status.subtitle = state }
        let page = PreferencesPage {
            PreferencesGroup(description: "Connect an AI agent to this \(App.name), while it’s running, and it works the Vic in the window as you watch: typing, playing, loading tapes and discs, writing BASIC and machine code, taking screenshots and debugging.\n\nAdd \(App.name) to your agent once with the command below. From then on, whenever \(App.name) is open, the agent attaches to it.") { status }
            PreferencesGroup(title: "Claude Code", description: "Run this in a terminal, then start Claude Code in the same folder. Add --scope user after add to have it in every project.") { command("claude mcp add \(App.command) -- \(shellPath) --attach") }
            PreferencesGroup(title: "Codex", description: "Run this in a terminal, then start Codex. Or add the second to ~/.codex/config.toml yourself.") {
                command("codex mcp add \(App.command) -- \(shellPath) --attach")
                command("[mcp_servers.\(App.command)]\ncommand = \(tomlPath)\nargs = [\"--attach\"]")
            }
            PreferencesGroup(description: "The commands use this copy of \(App.name), where it is now: if you move it, add it again. AI Agents ▸ Activity Log shows everything agents do here. (Without --attach, the server runs a hidden Vic of its own instead.)"
                + (FileManager.default.isExecutableFile(atPath: server.path) ? "" : "\n\nThe server isn’t at \(server.path)."))
        }
        return toolWindow("Connect an AI Agent", 640, 660, page)
    }
    private static var state: String {
        switch record.serverState {
        case .serving:
            switch record.connections {
            case 0: "Ready to attach, no agent connected"
            case 1: "An agent is connected"
            case let n: "\(n) agents are connected"
            }
        case .notStarted: "Not started"
        case .inUse: "Another copy of \(App.name) is serving agents"
        case .failed(let why): "Not available: \(why)"
        }
    }
    private static func command(_ text: String) -> Widget {
        let copy = Button(icon: "edit-copy-symbolic").style("flat").align(vertical: GTK_ALIGN_CENTER).tooltip("Copy")
        copy.onClicked {
            Clipboard.setText(text)
            copy.iconName = "object-select-symbolic"
            MainLoop.after(1.5) { copy.iconName = "edit-copy-symbolic" }
        }
        return Box(.horizontal, spacing: 8) { Label(text, style: "mono").xalign(0).wrap().selectable().expand(horizontal: true); copy }.margin(horizontal: 14, vertical: 12).carded()
    }

    static func log() -> Window {
        var shown: [AgentLog.Entry] = [], selected: UUID?
        let table = Table(), detail = Bin()
        func call(_ i: Int) -> (tool: String, arguments: String, result: String, images: [Data], isError: Bool, took: Duration)? {
            guard shown.indices.contains(i), case .call(let t, let a, let r, let p, let e, let d) = shown[i].kind else { return nil }
            return (t, a, r, p, e, d)
        }
        table.column("Time", width: 110) { shown[$0].time.formatted(.dateTime.hour().minute().second()) }
        table.column("Tool", width: 170) { i in
            switch shown[i].kind {
            case .call(let t, _, _, _, let e, _): t + (e ? " (failed)" : "")
            case .connected: "Agent connected"
            case .disconnected: "Agent disconnected"
            }
        }
        table.column("Arguments", expand: true, monospace: true) { call($0)?.arguments ?? "" }
        table.column("Result", expand: true) { i in
            guard let c = call(i) else { return "" }
            let first = c.result.split(separator: "\n").first.map(String.init) ?? "", pics = c.images.isEmpty ? "" : c.images.count == 1 ? "image" : "\(c.images.count) images"
            return first.isEmpty ? pics.capitalized : first + (pics.isEmpty ? "" : " + " + pics)
        }
        table.column("Took", width: 80, alignRight: true) { call($0).map { took($0.took) } ?? "" }
        func show(_ i: Int?) {
            guard let i, let c = call(i) else { detail.child = StatusPage(title: "", description: "Select a call to see it in full.").compact(); return }
            detail.child = ScrolledWindow(Box(.vertical, spacing: 8) {
                Label("\(c.tool) — \(took(c.took))\(c.isError ? " — failed" : "")", style: "heading").xalign(0)
                Label(c.arguments, style: "mono").xalign(0).wrap().selectable()
                Separator()
                Label(c.result, style: "mono").xalign(0).wrap().selectable()
                for d in c.images { if let p = PlatformImage(encoded: d) { ImageView(p).fit(GTK_CONTENT_FIT_SCALE_DOWN).align(horizontal: GTK_ALIGN_START).size(height: Int32(min(480, p.height))) } }
            }.margin(14))
        }
        table.onSelectionChanged { rows in
            guard let i = rows.first, shown.indices.contains(i), shown[i].id != selected else { return }
            selected = shown[i].id
            show(i)
        }
        show(nil)
        let empty = StatusPage(icon: "view-list-symbolic", title: "Nothing yet", description: "Tool calls from agents connected with \(App.command)-mcp --attach appear here.")
        let clear = Button(icon: "user-trash-symbolic") { record.clear(); selected = nil; show(nil) }.tooltip("Clear")
        let split = Paned(.vertical, start: Overlay(ScrolledWindow(table).expand()) { empty }, end: detail, position: 300)
        split.track {
            shown = record.entries.reversed()
            table.reload(count: shown.count)
            if let i = shown.firstIndex(where: { $0.id == selected }) { table.select([i]) }
            empty.isVisible = shown.isEmpty
            clear.isEnabled = !shown.isEmpty
        }
        return toolWindow("Activity Log", 860, 560, header: HeaderBar().start(clear), split.expand())
    }
    private static func took(_ d: Duration) -> String {
        let s = Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
        return s < 1 ? "\(Int(s * 1000)) ms" : String(format: "%.2f s", s)
    }
}
