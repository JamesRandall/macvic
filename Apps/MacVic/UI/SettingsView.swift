import VicKit
import GameController
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Picture & Sound", systemImage: "tv") { PictureSettings() }
            Tab("Keyboard", systemImage: "keyboard") { KeyboardSettings() }
            Tab("Controllers", systemImage: "gamecontroller") { ControllerSettings() }
            Tab("Hardware", systemImage: "memorychip") { HardwareView() }
            Tab("ROMs", systemImage: "cpu") { ROMsWindow() }
        }
        .frame(width: 580)
    }
}

struct GeneralSettings: View {
    @State private var s = AppSettings.shared
    @AppStorage(LaunchScreen.key, store: AppSettings.store) private var launch = LaunchScreen.preference
    var body: some View {
        Form {
            Picker("When MacVic opens, show", selection: $launch) { ForEach(LaunchScreen.allCases) { Text($0.title).tag($0) } }
            Section("Loading") {
                Toggle(isOn: $s.fastLoading) { Text("Load at full speed"); Text("Tapes and discs, in seconds. Turn it off to wait as long as everybody used to.") }.onChange(of: s.fastLoading) { Machine.shared.optionsChanged() }
            }
            Section("Running") {
                Toggle(isOn: $s.rewindEnabled) { Text("Rewind"); Text("Keeps the last minute, to go back to and for the debugger’s backwards steps.") }.onChange(of: s.rewindEnabled) { Machine.shared.optionsChanged() }
                Toggle("Pause when MacVic’s in the background", isOn: $s.pauseInBackground)
            }
            Section("AI Agents") {
                Toggle(isOn: $s.servesAgents) { Text("Let agents attach"); Text("Programs on this Mac, run by you, can work the Vic with MCP. Changes when MacVic next opens.") }
            }
            Section {
                LabeledContent { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([AppSettings.folder("Original Discs")]) } } label: { Text("Original discs"); Text("What’s saved to a disc goes into its file. A copy’s kept here of how each was at first.") }
            }
        }.formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
    }
}

struct PictureSettings: View {
    @State private var s = AppSettings.shared
    var body: some View {
        Form {
            Section("Picture") {
                Picker("Style", selection: $s.displayStyle) { ForEach(DisplayStyle.allCases) { Text($0.name).tag($0) } }.pickerStyle(.segmented)
                Toggle(isOn: $s.greenScreen) { Text("Green screen"); Text("As on a monochrome monitor of the time.") }.onChange(of: s.greenScreen) { Machine.shared.optionsChanged() }
            }
            Section("Sound") {
                Slider(value: $s.volume, in: 0...1) { Text("Volume") } minimumValueLabel: { Image(systemName: "speaker") } maximumValueLabel: { Image(systemName: "speaker.wave.3") }
                    .onChange(of: s.volume) { Machine.shared.applyVolume() }
                Toggle("Mute", isOn: $s.muted).onChange(of: s.muted) { Machine.shared.applyVolume() }
                Toggle("Hear tapes load", isOn: $s.tapeSound).onChange(of: s.tapeSound) { Machine.shared.optionsChanged() }
            }
        }.formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
    }
}

struct KeyboardSettings: View {
    @State private var s = AppSettings.shared
    @State private var waiting: JoystickKey?
    @State private var monitor: Any?
    var body: some View {
        Form {
            Section {
                Picker(selection: $s.keyboardMode) { ForEach(KeyboardMode.allCases) { Text($0.name).tag($0) } } label: { Text("Keys go by"); Text(s.keyboardMode == .characters ? "Type as you always do: every symbol comes out as it’s marked on your Mac." : "Best for games with keys side by side. Some symbols are elsewhere: \" is SHIFT and 2, and + is where the Mac has −.") }
                    .onChange(of: s.keyboardMode) { InputCenter.shared.releaseKeys() }
            } footer: { Text("RUN/STOP is Esc, RESTORE is Page Up (or F12), the Commodore key is Option, and CTRL is Control or Tab. CLR/HOME is Home, INST is Forward Delete, £ is F9 and ↑ is F10.").foregroundStyle(.secondary) }
            Section {
                Toggle(isOn: $s.keyboardJoystick) { Text("These keys are the joystick"); Text("The joystick button in the toolbar does this too.") }.onChange(of: s.keyboardJoystick) { InputCenter.shared.releaseKeys() }
                ForEach(JoystickKey.allCases) { k in
                    LabeledContent(k.name) { Button(waiting == k ? "Press a key…" : MacKey.name(s.joystickKeys[k.rawValue] ?? 0)) { wait(k) }.frame(minWidth: 90).foregroundStyle(waiting == k ? Color.accentColor : .primary) }
                }
                Picker("The Mac’s mouse is", selection: $s.mouse) { ForEach(MouseMode.allCases) { Text($0.name).tag($0) } }.onChange(of: s.mouse) { InputCenter.shared.releaseKeys() }
            } header: { HStack { Text("Joystick on the Keyboard"); Spacer(); Button("Restore Defaults") { s.joystickKeys = JoystickKey.standard } } }
        }
        .formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
        .onDisappear { stop() }
    }
    private func wait(_ k: JoystickKey) {
        stop()
        waiting = k
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { e in
            if e.type == .flagsChanged { return e }
            if e.keyCode != 53 { s.joystickKeys[k.rawValue] = e.keyCode }
            stop()
            return nil
        }
    }
    private func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil; waiting = nil }
}

struct ControllerSettings: View {
    @State private var s = AppSettings.shared
    @State private var connected: [String] = []
    var body: some View {
        Form {
            Section {
                LabeledContent("Connected", value: connected.isEmpty ? "None" : connected.joined(separator: ", "))
                Picker("The stick and D-pad are", selection: $s.padDirections) { ForEach(PadDirections.allCases) { Text($0.name).tag($0) } }
            } footer: { Text("Any controller that works with your Mac works here. The Vic has room for one joystick, so if there are several they’re all that one: most games for two take turns.").foregroundStyle(.secondary) }
            Section {
                ForEach(PadButton.allCases) { b in
                    Picker(b.name, selection: Binding(get: { s.padButtons[b.rawValue] ?? "" }, set: { s.padButtons[b.rawValue] = $0 })) {
                        Text("Nothing").tag("")
                        ForEach(["fire", "up", "down", "left", "right"], id: \.self) { Text("Joystick: \($0)").tag($0) }
                        ForEach(Keys.named.filter { !$0.name.hasPrefix("joy") }, id: \.name) { k in Text(Self.label(k.name)).tag(k.name) }
                    }
                }
            } header: { HStack { Text("Buttons"); Spacer(); Button("Restore Defaults") { s.padButtons = PadButton.standard; s.padDirections = .joystick } } }
        }
        .formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
        .onAppear { list() }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in list() }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in list() }
    }
    static func label(_ n: String) -> String {
        n == "commodore" ? "Commodore key" : n == "shift" ? "Left SHIFT" : n.uppercased()
    }
    private func list() { connected = GCController.controllers().map { $0.vendorName ?? "Controller" } }
}
