import VicKit
import SwiftUI

/// The BASIC program in the Vic: to watch as it runs, with breakpoints on
/// its lines and its variables beside it, or to change in a proper editor.
struct BasicWindow: View {
    struct Line: Identifiable, Equatable { var number: Int, text: String; var id: Int { number } }
    struct Variable: Identifiable, Equatable { var name: String, value: String, kind: String, address: Int; var id: Int { address } }
    @State private var machine = Machine.shared
    @State private var lines: [Line] = []
    @State private var variables: [Variable] = []
    @State private var stops: [Int: Int] = [:]
    @State private var current = 0
    @State private var editing = false
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        HSplitView {
            Group { if editing { editor } else { program } }.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            Table(variables) {
                TableColumn("Variable") { v in Text(v.name).monospaced() }.width(min: 60, ideal: 90)
                TableColumn("Value") { v in Text(v.value).monospaced().lineLimit(1).help("\(v.kind), at \(String(format: "$%04X", v.address))") }.width(min: 80, ideal: 130)
            }
            .overlay { if variables.isEmpty { ContentUnavailableView("No variables", systemImage: "x.squareroot", description: Text("They appear as the program makes them.")) } }
            .frame(minWidth: 180, idealWidth: 240, maxWidth: 380)
        }
        .frame(minWidth: 700, minHeight: 420)
        .navigationTitle("BASIC")
        .navigationSubtitle(machine.isOn ? (current > 0 ? "Running line \(current)" : "\(lines.count) lines") : "The Vic’s off")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Show", selection: Binding(get: { editing }, set: { if $0 { text = lines.map { "\($0.number) \($0.text)" }.joined(separator: "\n") }; editing = $0 })) { Text("Watch").tag(false); Text("Edit").tag(true) }.pickerStyle(.segmented)
            }
            ToolbarItemGroup {
                if editing {
                    Button { send(run: false) } label: { Label("Put in the Vic", systemImage: "arrow.down.to.line") }.help("Make this the Vic’s program")
                    Button { send(run: true) } label: { Label("Run", systemImage: "play.fill") }.keyboardShortcut("r", modifiers: [.command, .control]).help("Put it in the Vic and run it")
                } else {
                    Button { machine.togglePause() } label: { Label(machine.paused ? "Continue" : "Pause", systemImage: machine.paused ? "play.fill" : "pause.fill") }.help(machine.paused ? "Continue" : "Pause")
                    Button { machine.debugger.step("basic") } label: { Label("Next Statement", systemImage: "arrow.turn.up.right") }.disabled(current == 0).help("Run one statement of the program")
                    Button { machine.type("run\n"); Windows.open(.console) } label: { Label("Run", systemImage: "play") }.disabled(lines.isEmpty).help("Type RUN")
                }
            }
        }
        .disabled(!machine.isOn)
        .alert("BASIC", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("OK") {} } message: { Text(error ?? "") }
        .task { while !Task.isCancelled { await look(); try? await Task.sleep(for: .milliseconds(300)) } }
    }

    private var program: some View {
        ScrollViewReader { r in
            List(lines) { l in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Button { toggle(l.number) } label: {
                        ZStack {
                            if stops[l.number] != nil { Circle().fill(.red) }
                            if current == l.number { Image(systemName: "arrowtriangle.right.fill").font(.system(size: 9)).foregroundStyle(stops[l.number] == nil ? Color.accentColor : .white) }
                        }.frame(width: 14, height: 14).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(stops[l.number] == nil ? "Stop at line \(l.number)" : "Don’t stop at line \(l.number)")
                    Text("\(l.number)").foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                    Text(l.text).textSelection(.enabled)
                }
                .font(.system(size: 12, design: .monospaced))
                .listRowBackground(current == l.number ? Color.accentColor.opacity(0.18) : .clear)
                .listRowSeparator(.hidden)
            }
            .onChange(of: current) { if machine.paused, current > 0 { r.scrollTo(current, anchor: .center) } }
        }
        .overlay { if lines.isEmpty { ContentUnavailableView("No program", systemImage: "text.alignleft", description: Text("Type one on the Vic, load one, or write one here with Edit.")) } }
    }

    private var editor: some View {
        TextEditor(text: $text).font(.system(size: 13, design: .monospaced)).autocorrectionDisabled().scrollContentBackground(.hidden).background(Color(nsColor: .textBackgroundColor))
    }

    private func toggle(_ n: Int) {
        if let id = stops[n] { machine.host?.send { _ = try? $0.command("delete_breakpoint", ["id": id]) } } else { machine.host?.send { _ = try? $0.command("add_breakpoint", ["kind": "basic", "line": n]) } }
        Task { await look() }
        machine.debugger.changed()
    }
    private func send(run: Bool) {
        guard let h = machine.host else { return }
        let t = text
        do {
            _ = try h.ask { try $0.command("set_listing", ["text": t, "run": run, "restart": true]) }
            machine.resume()
            if run { Windows.open(.console) }
        } catch { self.error = error.localizedDescription }
    }
    private func look() async {
        guard let h = machine.host, let d = try? await h.answer({ s in Box((s.object("listing"), s.list("variables"), s.list("breakpoints"))) }).value else { (lines, variables, current) = ([], [], 0); return }
        let l = (d.0["lines"] as? [JSON] ?? []).map { Line(number: $0["number"] as? Int ?? 0, text: $0["text"] as? String ?? "") }
        if l != lines { lines = l }
        let v = d.1.map { Variable(name: $0["name"] as? String ?? "", value: $0["value"].map { "\($0)" } ?? "", kind: $0["kind"] as? String ?? "", address: $0["address"] as? Int ?? 0) }
        if v != variables { variables = v }
        let c = d.0["current"] as? Int ?? 0
        if c != current { current = c }
        stops = Dictionary(d.2.filter { $0["kind"] as? String == "basic" }.map { ($0["address"] as? Int ?? 0, $0["id"] as? Int ?? 0) }, uniquingKeysWith: { a, _ in a })
    }
}
