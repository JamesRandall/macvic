import VicKit
import SwiftUI

/// The Vic's window: the television, and the toolbar.
struct ConsoleWindow: View {
    @State private var machine = Machine.shared

    var body: some View {
        ZStack {
            Color.black
            // (A new one each time it's switched on. SwiftUI keeps a closed window for the next time, but
            // closing it stops a Metal view's clock for good: the last picture would stay there.)
            ScreenView(machine: machine)
                .id(machine.timesOn)
                .opacity(machine.isOn ? 1 : 0)
                .accessibilityLabel("The Vic’s screen")
            if machine.stopReason != nil || machine.paused { pausedBadge } else if machine.hurrying { hurryBadge }
            if let n = machine.notice {
                Text(n)
                    .font(.headline)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .glassEffect()
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 24)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: machine.notice)
        .frame(minWidth: 480, minHeight: 340)
        .navigationTitle(machine.title)
        .navigationSubtitle(subtitle)
        .toolbar(id: "console") { ConsoleToolbar(machine: machine) }
        .sheet(isPresented: $machine.showingTimeline) { RewindSheet(machine: machine) }
        .alert("MacVic", isPresented: Binding(get: { machine.error != nil }, set: { if !$0 { machine.error = nil } })) { Button("OK") {} } message: { Text(machine.error ?? "") }
        .onAppear { machine.switchOn() }
        .onDisappear { machine.switchOff() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in machine.background(true) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in machine.background(false) }
    }

    private var subtitle: String {
        let h = AppSettings.shared
        var s = [machine.isNTSC ? "NTSC" : "PAL", MemoryChoice.describe(machine.memory)]
        if let c = machine.cartridge { s.append(c.title == machine.title ? "Cartridge" : "\(c.title) cartridge") }
        if h.keyboardJoystick { s.append("Joystick on the keyboard") }
        if machine.fullSpeed { s.append("\(machine.speed.formatted(.number.precision(.fractionLength(1))))× speed") }
        return s.joined(separator: " · ")
    }

    private var pausedBadge: some View {
        Button { machine.stopReason == nil ? machine.resume() : Windows.open(.debugger) } label: {
            Label(machine.stopReason ?? "Paused", systemImage: machine.stopReason == nil ? "pause.fill" : "ladybug.fill")
                .font(.callout.weight(.semibold)).lineLimit(1)
                .padding(.horizontal, 14).padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive())
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
    }

    private var hurryBadge: some View {
        let typing = machine.lights.contains(.typing)
        return Label(typing ? "Typing" : "Loading, \(Int(max(1, machine.speed)))× speed", systemImage: typing ? "keyboard" : machine.lights.contains(.tape) ? "recordingtape" : "opticaldiscdrive")
            .font(.callout.weight(.semibold)).monospacedDigit()
            .padding(.horizontal, 14).padding(.vertical, 8)
            .glassEffect()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(14)
            .allowsHitTesting(false)
    }
}

struct ConsoleToolbar: CustomizableToolbarContent {
    let machine: Machine

    var body: some CustomizableToolbarContent {
        ToolbarItem(id: "library", placement: .navigation) {
            Button { Windows.open(.library) } label: { Label("Library", systemImage: "books.vertical") }.help("The Game Library")
        }
        ToolbarItem(id: "open") {
            Menu { MediaItems(machine: machine) } label: { Label("Open", systemImage: "opticaldisc") } primaryAction: { machine.openFile() }
                .help("Open a disc, tape, cartridge or program; hold for more")
        }
        ToolbarItem(id: "reset") {
            Button { machine.reset() } label: { Label("Reset", systemImage: "arrow.counterclockwise") }.help("Start again")
        }
        ToolbarItem(id: "power", showsByDefault: false) {
            Button { machine.powerCycle() } label: { Label("Power Cycle", systemImage: "power") }.help("Switch off and on again")
        }
        ToolbarItem(id: "rewind") {
            Menu {
                ForEach([1.0, 5, 30], id: \.self) { s in Button("Back \(Int(s)) Second\(s == 1 ? "" : "s")") { machine.rewind(s) } }
                Divider()
                Button("Timeline…") { machine.showingTimeline = true }
            } label: { Label("Rewind", systemImage: "backward.fill") } primaryAction: { machine.rewind(5) }
                .disabled(!AppSettings.shared.rewindEnabled)
                .help("Go back 5 seconds; hold for more")
        }
        ToolbarItem(id: "pause") {
            Button { machine.togglePause() } label: { Label(machine.paused ? "Resume" : "Pause", systemImage: machine.paused ? "play.fill" : "pause.fill") }
                .help(machine.paused ? "Resume" : "Pause")
        }
        ToolbarItem(id: "speed") {
            Toggle(isOn: Binding(get: { machine.fullSpeed }, set: { _ in machine.toggleSpeed() })) { Label("Full Speed", systemImage: "hare") }.help("Run as fast as possible")
        }
        ToolbarItem(id: "joystick") {
            Toggle(isOn: Binding(get: { AppSettings.shared.keyboardJoystick }, set: { AppSettings.shared.keyboardJoystick = $0; InputCenter.shared.releaseKeys() })) { Label("Joystick", systemImage: "gamecontroller") }
                .help("Make the arrow keys and the space bar the joystick")
        }
        ToolbarItem(id: "memory", showsByDefault: false) {
            Menu { MemoryItems() } label: { Label("Memory", systemImage: "memorychip") }.help("How much memory’s plugged in")
        }
        ToolbarItem(id: "freeze", showsByDefault: false) {
            Button { machine.freeze() } label: { Label("Cartridge Button", systemImage: "button.programmable") }.disabled(!machine.hasButton).help("Press the cartridge’s button")
        }
        ToolbarItem(id: "mute", showsByDefault: false) {
            Toggle(isOn: Binding(get: { AppSettings.shared.muted }, set: { AppSettings.shared.muted = $0; machine.applyVolume() })) {
                Label("Mute", systemImage: AppSettings.shared.muted ? "speaker.slash" : "speaker.wave.2")
            }.help("Mute the sound")
        }
        ToolbarItem(id: "screenshot") {
            Button { machine.screenshot() } label: { Label("Screenshot", systemImage: "camera") }.help("Save a screenshot")
        }
        ToolbarItem(id: "record", showsByDefault: false) {
            Button { machine.toggleRecording() } label: {
                Label(machine.recording == nil ? "Record" : "Stop Recording", systemImage: machine.recording == nil ? "record.circle" : "stop.circle.fill")
                    .foregroundStyle(machine.recording == nil ? Color.primary : Color.red)
            }.help(machine.recording == nil ? "Record a movie" : "Stop recording")
        }
        ToolbarItem(id: "state") {
            Menu { StateItems(machine: machine) } label: { Label("Save State", systemImage: "square.and.arrow.down.on.square") } primaryAction: { machine.quickSave() }
                .help("Save where you are; hold for more")
        }
        ToolbarItem(id: "display", showsByDefault: false) {
            Menu { DisplayItems() } label: { Label("Display", systemImage: "tv") }.help("Display style")
        }
        ToolbarItem(id: "basic", showsByDefault: false) {
            Button { Windows.open(.basic) } label: { Label("BASIC", systemImage: "text.alignleft") }.help("The BASIC program, to read and change")
        }
        ToolbarItem(id: "debugger", showsByDefault: false) {
            Button { Windows.open(.debugger) } label: { Label("Debugger", systemImage: "ladybug") }.help("Open the debugger")
        }
        ToolbarItem(id: "lights", placement: .primaryAction) {
            HStack(spacing: 10) {
                AgentLight()
                Button { Windows.open(.tape) } label: { Light(label: "TAPE", on: machine.lights.contains(.tape), colour: machine.lights.contains(.recording) ? .red : .green) }.help("The tape deck")
                if AppSettings.shared.drive8 {
                    Button { Windows.open(.disc) } label: { Light(label: "DRIVE 8", on: machine.lights.contains(.drive8), colour: machine.lights.contains(.writing) ? .orange : .red) }.help("The disc in drive 8")
                }
                if AppSettings.shared.drive9 {
                    Button { Windows.open(.disc) } label: { Light(label: "DRIVE 9", on: machine.lights.contains(.drive9), colour: machine.lights.contains(.writing) ? .orange : .red) }.help("The disc in drive 9")
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 8)
        }
    }
}

struct Light: View {
    let label: String, on: Bool, colour: Color
    var body: some View {
        VStack(spacing: 2) {
            Circle().fill(on ? colour : Color.secondary.opacity(0.25)).shadow(color: on ? colour.opacity(0.8) : .clear, radius: 3).frame(width: 7, height: 7)
            Text(label).font(.system(size: 8, weight: .medium)).foregroundStyle(.secondary)
        }
        .accessibilityElement()
        .accessibilityLabel("\(label) light \(on ? "on" : "off")")
    }
}

struct MediaItems: View {
    let machine: Machine
    var body: some View {
        Button("Open…") { machine.openFile() }
        Divider()
        Button("Put In a Tape…") { machine.insertTape() }.disabled(!machine.isOn)
        ForEach(machine.otherSides(machine.tape), id: \.self) { u in
            Toggle(u.deletingPathExtension().lastPathComponent, isOn: Binding(get: { u == machine.tape?.url }, set: { _ in machine.insert(u) }))
        }
        Button("Eject Tape") { machine.deck("eject") }.disabled(machine.tape == nil)
        Divider()
        ForEach(0..<2) { d in
            Menu("Drive \(8 + d)") {
                Button("Put In a Disc…") { machine.insertDisc(d) }
                Button("New Disc…") { machine.newDisc(d) }
                ForEach(machine.otherSides(machine.discs[d]), id: \.self) { u in
                    Toggle(u.deletingPathExtension().lastPathComponent, isOn: Binding(get: { u == machine.discs[d]?.url }, set: { _ in machine.insert(u, drive: d) }))
                }
                Button("Eject") { machine.ejectDisc(d) }.disabled(machine.discs[d] == nil)
            }.disabled(!machine.isOn)
        }
        Divider()
        Button("Plug In a Cartridge…") { machine.insertCartridge() }
        Button("Pull Out the Cartridge") { machine.ejectCartridge() }.disabled(machine.cartridge == nil)
        Divider()
        RecentItems(machine: machine)
    }
}

struct RecentItems: View {
    let machine: Machine
    var body: some View {
        ForEach(AppSettings.shared.recent.prefix(10), id: \.self) { p in
            Button(GameLibrary.tidy(((p as NSString).lastPathComponent as NSString).deletingPathExtension)) { machine.open(URL(fileURLWithPath: p)) }
        }
    }
}

/// How much memory's plugged in, for menus.
struct MemoryItems: View {
    @State private var settings = AppSettings.shared
    var body: some View {
        Picker("Memory", selection: Binding(get: { settings.memory }, set: { settings.memory = $0; Machine.shared.hardwareChanged() })) {
            ForEach(MemoryChoice.all, id: \.self) { Text(MemoryChoice.title($0)).tag($0) }
            if settings.memory == "blocks" { Text(MemoryChoice.title("blocks")).tag("blocks") }
        }.pickerStyle(.inline)
        Button("Blocks…") { Windows.open(.hardware) }
    }
}

struct StateItems: View {
    let machine: Machine
    var body: some View {
        ForEach(1..<5) { i in Button("Save to Slot \(i)") { machine.quickSave(i) } }
        Divider()
        ForEach(1..<5) { i in
            let there = FileManager.default.fileExists(atPath: machine.quickURL(i).path)
            Button("Load Slot \(i)") { machine.quickLoad(i) }.disabled(!there)
        }
        Divider()
        Button("Save State As…") { machine.saveStateAs() }
        Button("Load State…") { machine.loadStateFrom() }
    }
}

struct DisplayItems: View {
    @State private var settings = AppSettings.shared
    var body: some View {
        Picker("Display", selection: $settings.displayStyle) { ForEach(DisplayStyle.allCases) { Text($0.name).tag($0) } }.pickerStyle(.inline)
        Toggle("Green Screen", isOn: Binding(get: { settings.greenScreen }, set: { settings.greenScreen = $0; Machine.shared.optionsChanged() }))
    }
}

/// The last minute, as pictures to go back to.
struct RewindSheet: View {
    let machine: Machine
    @Environment(\.dismiss) private var dismiss
    @State private var shots: [(at: UInt64, image: CGImage)] = []
    @State private var now: UInt64 = 0
    @State private var chosen = 0.0
    @State private var wasPaused = false
    private var shape: Double { machine.host?.published.picture.aspect ?? 1.31 }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rewind").font(.title2.bold())
            if shots.isEmpty {
                ContentUnavailableView("Nothing to go back to yet", systemImage: "backward.fill", description: Text("Play for a moment first."))
            } else {
                let i = min(Int(chosen), shots.count - 1)
                Image(decorative: shots[i].image, scale: 1).resizable().interpolation(.medium).aspectRatio(shape, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                HStack(spacing: 2) {
                    ForEach(Array(stride(from: 0, to: shots.count, by: max(1, shots.count / 12))), id: \.self) { n in
                        Image(decorative: shots[n].image, scale: 1).resizable().aspectRatio(shape, contentMode: .fit)
                            .overlay { if abs(n - i) < max(1, shots.count / 12) / 2 + 1 { Rectangle().strokeBorder(.tint, lineWidth: 2) } }
                            .onTapGesture { chosen = Double(n) }
                    }
                }
                Slider(value: $chosen, in: 0...Double(max(1, shots.count - 1)), step: 1) { Text("When") }.labelsHidden()
                Text("\((Double(now - shots[i].at) / (machine.host?.published.hz ?? 1_108_405)).formatted(.number.precision(.fractionLength(1)))) seconds ago").foregroundStyle(.secondary).monospacedDigit()
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { if !wasPaused { machine.resume() }; dismiss() }.keyboardShortcut(.cancelAction)
                Button("Go Back Here") {
                    let at = shots[min(Int(chosen), shots.count - 1)].at
                    machine.host?.send { _ = try? $0.command("go_to", ["at": at]) }
                    machine.resume()
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(shots.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 620)
        .task {
            wasPaused = machine.paused
            machine.pause()
            let size = Vic.thumbnailSize
            guard let r = try? await machine.host?.answer({ s -> (UInt64, [(UInt64, [UInt32])]) in
                let n = (s.object("timeline")["snapshots"] as? [Any])?.count ?? 0
                return (s.now, (0..<n).map { let t = s.thumbnail($0); return (t.at, t.pixels) })
            }) else { return }
            now = r.0
            shots = r.1.compactMap { s in CGImage.pixels(s.1, width: size.width, height: size.height).map { (s.0, $0) } }
            chosen = Double(max(0, shots.count - 1))
        }
    }
}
