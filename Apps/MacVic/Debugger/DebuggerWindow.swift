import VicKit
import SwiftUI

struct DebuggerWindow: View {
    @State private var machine = Machine.shared
    @State private var tab = Lower.memory
    enum Lower: String, CaseIterable, Identifiable { case memory = "Memory", log = "Log", trace = "Trace", profile = "Profile"; var id: Self { self } }
    private var d: DebuggerModel { machine.debugger }

    var body: some View {
        HSplitView {
            VSplitView {
                DisassemblyView(d: d).frame(minHeight: 200, maxHeight: .infinity)
                VStack(spacing: 0) {
                    Picker("Show", selection: $tab) { ForEach(Lower.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().padding(8)
                    switch tab {
                    case .memory: MemoryView(d: d)
                    case .log: LogView(d: d)
                    case .trace: TraceView(d: d)
                    case .profile: ProfileView(d: d)
                    }
                }
                .frame(minHeight: 160, idealHeight: 260, maxHeight: .infinity)
            }
            .frame(minWidth: 520, maxWidth: .infinity)
            SidePanel(d: d).frame(minWidth: 300, idealWidth: 330, maxWidth: 460)
        }
        .frame(minWidth: 860, minHeight: 560)
        .navigationTitle("Debugger")
        .navigationSubtitle(machine.isOn ? machine.stopReason ?? (machine.paused ? "Paused" : "Running") : "The Vic’s off")
        .toolbar { toolbar }
        .alert("Debugger", isPresented: Binding(get: { d.error != nil }, set: { if !$0 { d.error = nil } })) { Button("OK") {} } message: { Text(d.error ?? "") }
        .onAppear { d.watchers += 1; d.refresh(follow: true) }
        .onDisappear { d.watchers -= 1 }
        .onChange(of: machine.isOn) { d.refresh(follow: true) }
        .disabled(!machine.isOn)
    }

    private static func f(_ n: Int) -> KeyEquivalent { KeyEquivalent(Character(UnicodeScalar(NSF1FunctionKey + n - 1)!)) }
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button { d.shiftF5() } label: { Label("Reverse", systemImage: "backward.end.fill") }.keyboardShortcut(Self.f(5), modifiers: .shift).help("Run backwards to the last breakpoint (⇧F5)")
            Button { d.f7(back: true) } label: { Label("Step Back", systemImage: "arrow.uturn.backward") }.keyboardShortcut(Self.f(7), modifiers: .shift).help("Back one instruction (⇧F7)")
        }
        ToolbarItem {
            Button { machine.togglePause() } label: { Label(machine.paused ? "Continue" : "Pause", systemImage: machine.paused ? "play.fill" : "pause.fill") }
                .help(machine.paused ? "Continue" : "Pause")
        }
        ToolbarItemGroup {
            Button { d.step("over") } label: { Label("Step Over", systemImage: "arrow.turn.up.right") }.keyboardShortcut(Self.f(6), modifiers: []).help("Step over calls (F6)")
            Button { d.f7(back: false) } label: { Label("Step Into", systemImage: "arrow.down.to.line") }.keyboardShortcut(Self.f(7), modifiers: []).help("One instruction (F7)")
            Button { d.step("out") } label: { Label("Step Out", systemImage: "arrow.up.to.line") }.keyboardShortcut(Self.f(8), modifiers: []).help("Run until this routine returns (F8)")
            Button { d.step("frame") } label: { Label("Next Frame", systemImage: "forward.frame") }.keyboardShortcut(Self.f(9), modifiers: []).help("Run to the next frame (F9)")
            Menu {
                Button("Next Source Line") { d.step("line_over") }
                Button("Into Source Line") { d.step("line") }
                Divider()
                Button("Next Scanline") { d.step("scanline") }
                Button("Next Interrupt") { d.step("interrupt") }
                Divider()
                Button("Next BASIC Statement") { d.step("basic") }.disabled(d.basicLine == 0)
            } label: { Label("More Steps", systemImage: "ellipsis") }.help("Other ways to step")
        }
        ToolbarItem { Button { d.show(d.pc) } label: { Label("Show PC", systemImage: "scope") }.help("Show where it is") }
        ToolbarItem {
            Menu {
                Button("Load Symbols…") { d.loadSymbols() }
                Button("Forget Symbols") { d.run("clear_symbols") }.disabled(d.symbolCount == 0)
                Text(d.symbolCount == 0 ? "None loaded" : "\(d.symbolCount) loaded")
            } label: { Label("Symbols", systemImage: "tag") }
        }
        ToolbarItem { Button { Windows.open(.graphics) } label: { Label("Graphics", systemImage: "square.grid.3x3.square") }.help("Look at memory as pictures") }
    }
}

/// Scroll wheels, where a view only draws what's in sight.
struct ScrollCatcher: NSViewRepresentable {
    let rowHeight: CGFloat
    let action: (Int) -> Void
    final class Catcher: NSView {
        var action: ((Int) -> Void)?
        var rowHeight: CGFloat = 18
        private var monitor: Any?
        private var left: CGFloat = 0
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
                guard let self, e.window === window, bounds.contains(convert(e.locationInWindow, from: nil)) else { return e }
                left -= e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / rowHeight : e.scrollingDeltaY * 3
                let n = Int(left.rounded(.towardZero))
                if n != 0 { left -= CGFloat(n); action?(n) }
                return nil
            }
        }
    }
    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ v: Catcher, context: Context) { v.action = action; v.rowHeight = rowHeight }
}

/// "Go to": an address, symbol or expression.
private struct GoField: View {
    let d: DebuggerModel, prompt: String, go: (UInt32) -> Void
    @State private var text = ""
    var body: some View {
        TextField("Go to", text: $text, prompt: Text(prompt)).textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced)).labelsHidden()
            .onSubmit { if !text.isEmpty { d.go(text, then: go) } }
    }
}

// MARK: - Disassembly

private struct DisassemblyView: View {
    let d: DebuggerModel
    @State private var selected: UInt32?
    @State private var patching: DebuggerModel.Line?
    @State private var patch = ""
    @FocusState private var focused: Bool
    private let row = 19.0

    var body: some View {
        VStack(spacing: 0) {
            HStack { GoField(d: d, prompt: "Go to an address, symbol or expression: $1010, CHROUT, [$FB]+y") { d.look(at: $0); selected = $0 } }.padding(8)
            Divider()
            GeometryReader { g in
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(d.lines) { l in
                        if let f = l.file, let n = l.line {
                            HStack(spacing: 6) {
                                Text("\((f as NSString).lastPathComponent):\(n)").foregroundStyle(.tertiary)
                                Text(d.source(f, n) ?? "").foregroundStyle(.green)
                            }
                            .font(.system(size: 11, design: .monospaced)).lineLimit(1).padding(.leading, 34).frame(height: row)
                        }
                        if let s = l.symbol { Text(s + ":").font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundStyle(.purple).padding(.leading, 34).frame(height: row).lineLimit(1) }
                        line(l)
                    }
                }
                .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                .clipped()
                .background(ScrollCatcher(rowHeight: row) { d.scroll($0) })
                .onChange(of: g.size.height, initial: true) { d.rows = max(4, Int(g.size.height / row)) }
            }
            .focusable().focusEffectDisabled().focused($focused)
            .onAppear { focused = true }
            .onMoveCommand { m in
                if m == .up || m == .down {
                    guard let i = d.lines.firstIndex(where: { $0.address == selected ?? d.pc }) else { selected = d.lines.first?.address; return }
                    let to = i + (m == .up ? -1 : 1)
                    if d.lines.indices.contains(to), to < d.rows - 2 { selected = d.lines[to].address } else { d.scroll(m == .up ? -1 : 1) }
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .alert("Change the instruction at \(hex4(patching?.address ?? 0))", isPresented: Binding(get: { patching != nil }, set: { if !$0 { patching = nil } })) {
            TextField("Assembly", text: $patch)
            Button("Change") { if let p = patching { d.patch(p.address, patch) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("It’s changed in memory only. Separate several with semicolons.") }
    }

    private func line(_ l: DebuggerModel.Line) -> some View {
        HStack(spacing: 10) {
            Button { d.toggleBreakpoint(l) } label: {
                ZStack {
                    // How much time was spent here, when profiling.
                    Rectangle().fill(l.cycles > 0 ? Color.orange.opacity(0.12 + 0.55 * log(Double(l.cycles + 1)) / log(Double(d.hottest + 2))) : Color.primary.opacity(0.04))
                    if l.breakpoint != nil { Circle().fill(l.breakpointEnabled ? Color.red : Color.red.opacity(0.35)).padding(4) }
                    if l.current { Image(systemName: "arrowtriangle.right.fill").font(.system(size: 10)).foregroundStyle(l.breakpoint == nil ? Color.accentColor : .white) }
                }
                .frame(width: 24, height: row).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(l.breakpoint == nil ? "Add breakpoint" : "Remove breakpoint")
            Text(hex4(l.address)).foregroundStyle(.secondary)
            Text(l.hex).foregroundStyle(.tertiary).frame(width: 66, alignment: .leading)
            if let rom = l.rom { Text(rom).font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary).padding(.horizontal, 3).background(.quaternary, in: RoundedRectangle(cornerRadius: 3)) }
            Text(l.text).fontWeight(l.current ? .bold : .regular).foregroundStyle(colour(l.text))
            if let n = l.note { Text("; \(n)").foregroundStyle(.teal) }
            if l.current, d.isJammed { Text("; jammed: only a reset gets it going").foregroundStyle(.orange) }
            Spacer(minLength: 0)
        }
        .font(.system(size: 12, design: .monospaced)).lineLimit(1)
        .frame(height: row)
        .background(l.current ? Color.accentColor.opacity(0.2) : selected == l.address ? Color.primary.opacity(0.1) : .clear)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { patch = l.text; patching = l }
        .simultaneousGesture(TapGesture().onEnded { selected = l.address; focused = true })
        .contextMenu {
            Button("Run to Here") { d.step("to", ["address": l.address]) }
            Button(l.breakpoint == nil ? "Add Breakpoint" : "Remove Breakpoint") { d.toggleBreakpoint(l) }
            Button("Continue from Here") { d.setRegister("pc", "\(l.address)") }
            Divider()
            if let t = l.target { Button("Go to \(hex4(t))") { d.look(at: t); selected = t } }
            Button("Show in Memory") { d.memoryTop = l.address & ~15 }
            Button("Change Instruction…") { patch = l.text; patching = l }
            Button("Replace with nop") { d.patch(l.address, "nop") }
            Divider()
            Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString("\(hex4(l.address))  \(l.hex)  \(l.text)", forType: .string) }
        }
    }

    private func colour(_ s: String) -> Color {
        if s.hasPrefix("nop") { return .secondary }
        if ["jmp", "jsr", "rts", "rti", "bcc", "bcs", "beq", "bne", "bmi", "bpl", "bvc", "bvs"].contains(where: s.hasPrefix) { return .blue }
        if s.hasPrefix("brk") || s.hasPrefix("jam") { return .red }
        return .primary
    }
}

// MARK: - Memory

private struct MemoryView: View {
    let d: DebuggerModel
    @State private var selected: Int?
    @State private var typed = ""
    @FocusState private var focused: Bool
    private let row = 18.0, cell = 22.0

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                GoField(d: d, prompt: "Go to an address or expression") { d.memoryTop = $0 & ~15; selected = Int($0 & 15) }
                Menu("Jump") {
                    ForEach([("BASIC program", UInt32(0x1000)), ("Zero page", 0), ("Stack", 0x100), ("Screen", 0x1E00), ("3K expansion", 0x400), ("8K expansion", 0x2000), ("Characters in ROM", 0x8000), ("VIC-I", 0x9000), ("VIAs", 0x9110), ("Colours", 0x9400), ("Cartridge", 0xA000), ("BASIC ROM", 0xC000), ("KERNAL ROM", 0xE000), ("Drive 8’s memory", 0x30000)], id: \.1) { n, a in Button(n) { d.memoryTop = a } }
                }.fixedSize()
                if let i = selected {
                    Button("Watch") { d.run("add_breakpoint", ["kind": "write", "address": d.memoryTop &+ UInt32(i), "length": 1]) }.help("Stop when this byte’s written")
                }
            }
            .padding(.horizontal, 8).padding(.bottom, 8)
            GeometryReader { g in
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(0..<d.memory.count / 16, id: \.self) { r in
                        HStack(spacing: 0) {
                            Text(hex4(d.memoryTop &+ UInt32(r * 16))).foregroundStyle(.secondary).frame(width: 56, alignment: .leading)
                            ForEach(0..<16, id: \.self) { c in
                                let i = r * 16 + c, b = d.memory[i]
                                Text(selected == i && !typed.isEmpty ? typed + "_" : String(format: "%02X", b))
                                    .foregroundStyle(d.memoryChanged.contains(i) ? Color.red : b == 0 ? Color.secondary.opacity(0.6) : .primary)
                                    .frame(width: cell, height: row)
                                    .background(selected == i ? Color.accentColor.opacity(0.35) : .clear)
                                    .contentShape(Rectangle())
                                    .onTapGesture { selected = i; typed = ""; focused = true }
                                    .padding(.trailing, c % 4 == 3 ? 6 : 0)
                            }
                            Text(String(d.memory[(r * 16)..<(r * 16 + 16)].map { (32..<127).contains($0) ? Character(UnicodeScalar($0)) : "·" })).foregroundStyle(.secondary).padding(.leading, 6)
                        }
                        .frame(height: row)
                    }
                }
                .font(.system(size: 12, design: .monospaced))
                .padding(.leading, 10)
                .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                .clipped()
                .background(ScrollCatcher(rowHeight: row) { d.memoryTop = d.memoryTop &+ UInt32(bitPattern: Int32($0 * 16)); selected = nil })
                .onChange(of: g.size.height, initial: true) { d.memoryRows = max(1, Int(g.size.height / row)) }
            }
            .focusable().focusEffectDisabled().focused($focused)
            .onKeyPress(characters: .init(charactersIn: "0123456789abcdefABCDEF")) { k in
                guard let i = selected else { return .ignored }
                typed += k.characters.uppercased()
                if typed.count == 2, let v = UInt8(typed, radix: 16) {
                    d.write(d.memoryTop &+ UInt32(i), v)
                    typed = ""
                    if i + 1 < d.memory.count { selected = i + 1 }
                }
                return .handled
            }
            .onMoveCommand { m in
                guard let i = selected else { return }
                typed = ""
                let to = i + (m == .left ? -1 : m == .right ? 1 : m == .up ? -16 : 16)
                if d.memory.indices.contains(to) { selected = to } else { d.memoryTop = d.memoryTop &+ UInt32(bitPattern: to < 0 ? -16 : 16) }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

// MARK: - Logs, trace and profile

private struct LogView: View {
    let d: DebuggerModel
    var body: some View {
        List(d.log) { l in
            HStack(alignment: .firstTextBaseline) {
                Text(l.seconds.formatted(.number.precision(.fractionLength(4)))).foregroundStyle(.secondary).frame(width: 90, alignment: .trailing)
                Text(l.text).textSelection(.enabled)
            }.font(.system(size: 12, design: .monospaced))
        }
        .defaultScrollAnchor(.bottom)
        .overlay { if d.log.isEmpty { ContentUnavailableView("Nothing logged", systemImage: "text.alignleft", description: Text("Give a breakpoint a message, and it’s written here instead of stopping.")) } }
        .overlay(alignment: .bottomTrailing) { if !d.log.isEmpty { Button("Clear") { d.clearLogs() }.padding(10) } }
    }
}

private struct TraceView: View {
    let d: DebuggerModel
    var body: some View {
        VStack(spacing: 0) {
            Toggle("Record every instruction", isOn: Binding(get: { d.tracing }, set: { d.run("trace", ["on": $0]) })).padding(.bottom, 6)
            List(d.trace) { t in
                HStack {
                    Text(hex4(t.address)).foregroundStyle(.secondary)
                    Text(t.text).frame(width: 150, alignment: .leading)
                    Text(t.registers).foregroundStyle(.teal)
                    Text(t.place).foregroundStyle(.secondary)
                }.font(.system(size: 12, design: .monospaced)).lineLimit(1)
                    .onTapGesture(count: 2) { d.show(t.address) }
            }.defaultScrollAnchor(.bottom)
        }
        .onAppear { d.wantsTrace = true; d.refresh() }
        .onDisappear { d.wantsTrace = false }
    }
}

private struct ProfileView: View {
    let d: DebuggerModel
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Toggle("Count where the time goes", isOn: Binding(get: { d.profiling }, set: { d.run("profile", ["on": $0]) }))
                Button("Start Again") { d.run("profile", ["clear": true]) }
            }.padding(.bottom, 6)
            List(d.profile) { p in
                HStack {
                    Text("\(p.percent.formatted(.number.precision(.fractionLength(1))))%").monospacedDigit().frame(width: 54, alignment: .trailing)
                    GeometryReader { g in RoundedRectangle(cornerRadius: 2).fill(.orange.gradient).frame(width: max(1, g.size.width * p.percent / 100)) }.frame(width: 150, height: 9)
                    Text(p.name).font(.system(size: 12, design: .monospaced)).lineLimit(1)
                }.onTapGesture(count: 2) { d.show(p.address) }
            }
        }
        .onAppear { d.wantsProfile = true; d.refresh() }
        .onDisappear { d.wantsProfile = false }
    }
}

// MARK: - The side

private struct SidePanel: View {
    enum Tab: String, CaseIterable, Identifiable { case registers = "CPU", breakpoints = "Breaks", stack = "Stack", hardware = "Hardware"; var id: Self { self } }
    let d: DebuggerModel
    @State private var tab = Tab.registers
    var body: some View {
        VStack(spacing: 0) {
            Picker("Show", selection: $tab) { ForEach(Tab.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().padding(8)
            Divider()
            switch tab {
            case .registers: RegistersView(d: d)
            case .breakpoints: BreakpointsView(d: d)
            case .stack: StackView(d: d)
            case .hardware: ChipsView(d: d)
            }
        }
    }
}

private struct RegisterGrid: View {
    let d: DebuggerModel, title: String, registers: [DebuggerModel.Register]
    var editable = true
    @State private var editing: String?
    @State private var text = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 2) {
                ForEach(registers) { r in
                    HStack(spacing: 6) {
                        Text(r.name.uppercased()).foregroundStyle(.secondary).frame(width: 46, alignment: .leading).minimumScaleFactor(0.6)
                        Text(r.name == "pc" ? hex4(r.value) : String(format: "%02X", r.value)).foregroundStyle(r.changed ? Color.red : .primary)
                    }
                    .font(.system(size: 12, design: .monospaced)).lineLimit(1)
                    .help("\(r.value), or %\(String(repeating: "0", count: max(0, 8 - String(r.value, radix: 2).count)) + String(r.value, radix: 2))")
                    .onTapGesture(count: 2) { if editable { text = "$" + hex4(r.value); editing = r.name } }
                    .contextMenu {
                        Button("Show in Memory") { d.memoryTop = r.value & ~15 }
                        Button("Show in Disassembly") { d.look(at: r.value) }
                        if editable { Button("Change…") { text = "$" + hex4(r.value); editing = r.name } }
                    }
                }
            }
        }
        .alert("Change \(editing ?? "")", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("Value", text: $text)
            Button("Change") { if let e = editing { d.setRegister(e, text) } }
            Button("Cancel", role: .cancel) {}
        }
    }
}

private struct RegistersView: View {
    let d: DebuggerModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                RegisterGrid(d: d, title: "Registers", registers: d.main)
                HStack(spacing: 4) {
                    Text("Flags").foregroundStyle(.secondary)
                    Spacer()
                    ForEach(Array("NV-BDIZC".enumerated()), id: \.offset) { i, f in
                        let on = d.flags.count == 8 && Array(d.flags)[i] != "·"
                        Button { if let v = d.main.first(where: { $0.name == "p" })?.value { d.setRegister("p", "\(v ^ (0x80 >> UInt32(i)))") } } label: {
                            Text(String(f)).font(.system(size: 11, weight: .bold, design: .monospaced)).frame(width: 20, height: 20)
                                .background(on ? Color.accentColor : Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4)).foregroundStyle(on ? .white : .secondary)
                        }.buttonStyle(.plain).help(["Negative", "Overflow", "Always set", "Break", "Decimal", "No interrupts", "Zero", "Carry"][i])
                    }
                }
                if d.basicLine > 0 { LabeledContent("BASIC line", value: "\(d.basicLine)") }
            }.padding(12)
        }
    }
}

private struct StackView: View {
    let d: DebuggerModel
    var body: some View {
        List(d.stack) { f in
            VStack(alignment: .leading, spacing: 2) {
                Text(f.name).font(.system(size: 12, weight: f.id == 0 ? .bold : .regular, design: .monospaced))
                Text([hex4(f.pc), f.called.isEmpty ? "" : "in \(f.called)", f.file.map { "\(($0 as NSString).lastPathComponent):\(f.line ?? 0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: "  ")).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            .onTapGesture { d.show(f.pc) }
        }
    }
}

private struct BreakpointsView: View {
    let d: DebuggerModel
    @State private var editing: DebuggerModel.Breakpoint?
    @State private var adding = false
    var body: some View {
        VStack(spacing: 0) {
            List(d.breakpoints) { b in
                HStack(alignment: .top) {
                    Toggle("On", isOn: Binding(get: { b.enabled }, set: { d.run("update_breakpoint", ["id": b.id, "enabled": $0]) })).labelsHidden()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(b.place).font(.system(size: 12, weight: .medium, design: .monospaced)).lineLimit(2)
                        Text(details(b)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Text("\(b.hits)").font(.caption.monospacedDigit()).padding(.horizontal, 6).background(.quaternary, in: Capsule()).help("Times it’s been met")
                }
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { editing = b }
                .contextMenu {
                    Button("Edit…") { editing = b }
                    if b.kind == "execute" { Button("Show") { d.show(b.address) } }
                    Button("Delete", role: .destructive) { d.run("delete_breakpoint", ["id": b.id]) }
                }
            }
            .overlay { if d.breakpoints.isEmpty { ContentUnavailableView("No breakpoints", systemImage: "circle.fill", description: Text("Click beside an instruction, or add one for memory, an interrupt, a line of the picture or a line of BASIC.")) } }
            Divider()
            HStack {
                Button("Add…") { adding = true }
                Spacer()
                Button("Delete All") { d.run("delete_breakpoint", ["all": true]) }.disabled(d.breakpoints.isEmpty)
            }.padding(8)
        }
        .sheet(isPresented: $adding) { BreakpointSheet(d: d) }
        .sheet(item: $editing) { BreakpointSheet(d: d, editing: $0) }
    }
    private func details(_ b: DebuggerModel.Breakpoint) -> String {
        var s = [["execute": "When run", "read": "When read", "write": "When written", "access": "When used", "interrupt": "Interrupt", "crash": "Crash", "scanline": "The beam", "basic": "BASIC"][b.kind] ?? b.kind]
        if !b.condition.isEmpty { s.append("if \(b.condition)") }
        if !b.log.isEmpty { s.append("logs “\(b.log)”") }
        if b.ignore > 0 { s.append("skips \(b.ignore)") }
        return s.joined(separator: " · ")
    }
}

private struct BreakpointSheet: View {
    let d: DebuggerModel
    var editing: DebuggerModel.Breakpoint?
    @Environment(\.dismiss) private var dismiss
    @State private var kind = "execute"
    @State private var address = ""
    @State private var length = "1"
    @State private var condition = ""
    @State private var log = ""
    @State private var ignore = 0
    @State private var source = "any"

    var body: some View {
        VStack(alignment: .leading) {
            Form {
                if editing == nil {
                    Picker("Stop when", selection: $kind) {
                        Text("An instruction runs").tag("execute")
                        Text("Memory’s written").tag("write")
                        Text("Memory’s read").tag("read")
                        Text("Memory’s read or written").tag("access")
                        Text("There’s an interrupt").tag("interrupt")
                        Text("The beam gets to a line").tag("scanline")
                        Text("It crashes (a JAM or a BRK)").tag("crash")
                        Text("BASIC gets to a line").tag("basic")
                    }
                    if kind == "basic" || kind == "scanline" { TextField("Line", text: $address, prompt: Text("100")) } else if ["execute", "read", "write", "access"].contains(kind) { TextField("Address", text: $address, prompt: Text("An address, symbol or expression")) }
                    if ["read", "write", "access"].contains(kind) { TextField("Bytes", text: $length) }
                    if kind == "interrupt" { Picker("From", selection: $source) { Text("Either").tag("any"); Text("IRQ: VIA 2").tag("irq"); Text("NMI: VIA 1 or RESTORE").tag("nmi") } }
                }
                TextField("Only if", text: $condition, prompt: Text("a == 3 && [$900F] > 8"))
                TextField("Log instead of stopping", text: $log, prompt: Text("score is {[score]}"))
                Stepper("Skip the first \(ignore)", value: $ignore, in: 0...100_000)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(editing == nil ? "Add" : "Change") { done() }.keyboardShortcut(.defaultAction)
                    .disabled(editing == nil && !["interrupt", "crash"].contains(kind) && address.isEmpty)
            }
        }
        .formStyle(.grouped).frame(width: 440).padding(.bottom, 14).padding(.trailing, 14)
        .onAppear { if let e = editing { (condition, log, ignore) = (e.condition, e.log, e.ignore) } }
    }
    private func done() {
        var a: JSON = ["condition": condition, "log": log, "ignore": ignore]
        if let e = editing { a["id"] = e.id; d.run("update_breakpoint", a) } else {
            a["kind"] = kind
            if !address.isEmpty { a["address"] = address }
            if ["read", "write", "access"].contains(kind) { a["length"] = Int(length) ?? 1 }
            if kind == "interrupt" { a["source"] = source }
            d.run("add_breakpoint", a)
        }
        dismiss()
    }
}

struct ChipsView: View {
    let d: DebuggerModel

    var body: some View {
        let _ = d.hardwareNumber
        let h = d.hardware, v = h["vic"] as? JSON ?? [:], p = h["sound"] as? JSON ?? [:]
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                group("VIC-I (\(v["model"] ?? ""))") {
                    let inks = ["background", "border", "auxiliary"].map { v[$0] as? JSON ?? [:] }
                    HStack(spacing: 3) {
                        ForEach(Array(inks.enumerated()), id: \.offset) { n, k in
                            let name = ["Background", "Border", "Auxiliary"][min(n, 2)]
                            swatch(k).frame(height: 22).overlay { Text(name).font(.system(size: 9, weight: .bold)).foregroundStyle(.white).shadow(color: .black, radius: 1).shadow(color: .black, radius: 1) }
                                .help("\(name): \(k["name"] as? String ?? "")")
                        }
                    }
                    row("Mode", "\(v["mode"] ?? "")\(v["reversed"] as? Bool == true ? ", reversed" : "")")
                    row("Beam", "line \(v["line"] ?? 0) of \(v["lines"] ?? 0), cycle \(v["cycle"] ?? 0) of \(v["cyclesPerLine"] ?? 0)")
                    row("Screen", "$\(hex4(u32(v["screen"]))), \(v["columns"] ?? 22) × \(v["rows"] ?? 23)")
                    row("Colours", "$\(hex4(u32(v["colourMemory"])))")
                    row("Characters", v["charactersInROM"] as? Bool == true ? "$\(hex4(u32(v["characters"]))), in ROM" : "$\(hex4(u32(v["characters"])))")
                    row("Placed", "\(v["left"] ?? 0) across, \(v["top"] ?? 0) down")
                    row("Paddles", (v["paddles"] as? [Int] ?? []).map(String.init).joined(separator: " and "))
                    row("Light pen", (v["lightPen"] as? [Int] ?? []).map(String.init).joined(separator: ", "))
                }
                group("Its Sound") {
                    let ch = p["voices"] as? [JSON] ?? [], muted = h["mutedChannels"] as? Int ?? 0
                    Text("Click a voice to silence it.").font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        ForEach(Array(ch.enumerated()), id: \.offset) { n, v in
                            let on = v["on"] as? Bool == true, level = on ? Double(p["volume"] as? Int ?? 0) / 15 : 0, off = muted >> n & 1 != 0
                            Button { d.run("options", ["mutedChannels": muted ^ 1 << n]) } label: {
                                VStack(spacing: 3) {
                                    ZStack(alignment: .bottom) {
                                        RoundedRectangle(cornerRadius: 4).fill(.quaternary)
                                        RoundedRectangle(cornerRadius: 4).fill(off ? Color.gray : .green).frame(height: 40 * min(1, level))
                                    }.frame(height: 40)
                                    Text(v["name"] as? String ?? "").font(.caption.bold()).strikethrough(off).foregroundStyle(off ? .red : .primary)
                                    Text(on ? "\(Int(v["hertz"] as? Double ?? 0)) Hz" : "off").font(.system(size: 9)).foregroundStyle(.secondary)
                                    Text("$\(hex2(v["value"]))").font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary).help("What’s in its register")
                                }.frame(maxWidth: .infinity)
                            }.buttonStyle(.plain)
                        }
                    }
                    row("Volume", "\(p["volume"] ?? 0)")
                }
                ForEach(Array((h["via"] as? [JSON] ?? []).enumerated()), id: \.offset) { n, c in
                    group("VIA \(n + 1) (\(c["interrupts"] ?? ""))") {
                        ForEach(["timer1", "timer2"], id: \.self) { t in
                            let x = c[t] as? JSON ?? [:]
                            row(t == "timer1" ? "Timer 1" : "Timer 2", "\(x["value"] ?? 0) of \(x["latch"] ?? 0)\(x["once"] as? Bool == true ? ", once" : x["pulses"] as? Bool == true ? ", counting pulses" : "")")
                        }
                        row("Ports", "A \(hex2(c["portA"]))  B \(hex2(c["portB"]))")
                        row("Directions", "A \(hex2(c["directionA"]))  B \(hex2(c["directionB"]))")
                        row("Interrupts wanted", list(c["wanted"]))
                        row("Flagged", list(c["flagged"]))
                    }
                }
                group("Memory Map") {
                    let m = h["memory"] as? [JSON] ?? []
                    GeometryReader { g in
                        HStack(spacing: 0) {
                            ForEach(Array(m.enumerated()), id: \.offset) { _, k in
                                let what = k["what"] as? String ?? "", from = u32(k["from"]), to = u32(k["to"])
                                Rectangle().fill(tint(what)).frame(width: g.size.width * Double(to - from + 1) / 65536).border(.black.opacity(0.25), width: 0.5).help("$\(hex4(from)) to $\(hex4(to)): \(what)")
                            }
                        }
                    }.frame(height: 20)
                    ForEach(Array(m.enumerated()), id: \.offset) { _, k in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 2).fill(tint(k["what"] as? String ?? "")).frame(width: 9, height: 9)
                            Text("$\(hex4(u32(k["from"])))").monospaced()
                            Text(k["what"] as? String ?? "").foregroundStyle(.secondary).lineLimit(1)
                        }.font(.caption)
                    }
                    if let c = h["cartridge"] as? JSON { row("Cartridge", "\(c["type"] ?? ""), \(c["size"] ?? 0)K\((c["banks"] as? Int ?? 1) > 1 ? ", bank \(c["bank"] ?? 0) of \(c["banks"] ?? 0)" : "")") }
                }
                group("Tape and Discs") {
                    let t = h["tape"] as? JSON ?? [:]
                    row("Tape", t["tape"] as? Bool == true ? "\(t["motor"] as? Bool == true ? "motor on" : "motor off"), \(Int(t["seconds"] as? Double ?? 0)) of \(Int(t["length"] as? Double ?? 0)) s" : "none")
                    ForEach(Array((h["drives"] as? [JSON] ?? []).enumerated()), id: \.offset) { _, v in
                        if v["on"] as? Bool == true {
                            row("Drive \(v["number"] ?? 8)", [v["disc"] as? String ?? "empty", (v["track"] as? Double).map { "track \($0.formatted())" }, v["status"] as? String].compactMap(\.self).joined(separator: ", "))
                        }
                    }
                }
            }.padding(12)
        }
        .onAppear { d.wantsHardware = true; d.refresh() }
        .onDisappear { d.wantsHardware = false }
    }
    private func swatch(_ k: JSON) -> some View {
        let rgb = u32(k["rgb"])
        return RoundedRectangle(cornerRadius: 3).fill(Color(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255))
    }
    private func list(_ v: Any?) -> String { let l = v as? [String] ?? []; return l.isEmpty ? "none" : l.joined(separator: ", ") }
    private func tint(_ what: String) -> Color {
        switch what {
        case "RAM": .green.opacity(0.6)
        case "3K expansion": .mint.opacity(0.7)
        case let w where w.hasPrefix("8K"): .mint.opacity(0.7)
        case "BASIC": .blue.opacity(0.6)
        case "KERNAL": .purple.opacity(0.6)
        case "Characters", "Colour": .teal.opacity(0.7)
        case "VIC-I and VIAs": .orange.opacity(0.7)
        case "Cartridge": .red.opacity(0.6)
        default: .gray.opacity(0.25)
        }
    }
    private func hex2(_ v: Any?) -> String { String(format: "%02X", u32(v)) }
    private func row(_ k: String, _ v: String) -> some View { HStack { Text(k).foregroundStyle(.secondary); Spacer(); Text(v).monospacedDigit().lineLimit(1) }.font(.callout) }
    private func group<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View { VStack(alignment: .leading, spacing: 5) { Text(t).font(.headline); c() } }
}
