import VicKit
import SwiftUI

typealias JSON = [String: Any]

/// The Datasette, with a counter and what's on the tape.
struct TapeWindow: View {
    struct File: Identifiable, Equatable { var id: Int, name: String, kind: String, load: Int, length: Int, seconds: Double }
    struct Block: Identifiable, Equatable { var id: Int, name: String, seconds: Double, bytes: Int }
    @State private var machine = Machine.shared
    @State private var settings = AppSettings.shared
    @State private var deck: JSON = [:]
    @State private var files: [File] = []
    @State private var blocks: [Block] = []
    @State private var showing = "Files"

    private func time(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
    private var at: Double { deck["seconds"] as? Double ?? 0 }
    private var length: Double { deck["length"] as? Double ?? 0 }
    private var playing: Bool { deck["playing"] as? Bool ?? false }
    private var recording: Bool { deck["recording"] as? Bool ?? false }
    private var motor: Bool { deck["motor"] as? Bool ?? false }
    private var isIn: Bool { deck["tape"] as? Bool ?? false }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                Cassette(title: machine.tape?.title ?? (recording ? "Recording" : isIn ? "A tape" : ""), wound: length > 0 ? at / length : 0, turning: motor && (playing || recording) && !machine.paused, isIn: isIn || recording)
                    .frame(height: 170)
                if length > 0 {
                    HStack(spacing: 10) {
                        Text(time(at)).monospacedDigit().foregroundStyle(.secondary)
                        Slider(value: Binding(get: { min(at, length) }, set: { deck["seconds"] = $0; machine.deck("seek", ["seconds": $0]) }), in: 0...max(1, length)) { Text("Position") }.labelsHidden()
                        Text(time(length)).monospacedDigit().foregroundStyle(.secondary)
                    }.font(.callout)
                } else if recording {
                    Text("Recorded \(time(deck["recorded"] as? Double ?? 0))").foregroundStyle(.secondary).monospacedDigit()
                }
                HStack(spacing: 8) {
                    key("RECORD", "circle.fill", on: recording, colour: .red) { machine.deck("record") }.help("A blank tape, ready to SAVE to")
                    key("PLAY", "play.fill", on: playing && !recording) { machine.deck("play") }.disabled(!isIn).help("Play, when the Vic runs the motor")
                    key("REW", "backward.fill") { machine.deck("rewind") }.disabled(!isIn).help("Back to the start")
                    key("STOP", "stop.fill") { if recording { machine.saveRecording() } else { machine.deck("stop") } }.help(recording ? "Stop, and keep the tape in a file" : "Stop")
                    key("EJECT", "eject.fill") { if isIn { machine.deck("eject") } else { machine.insertTape() } }.help(isIn ? "Take the tape out" : "Put a tape in")
                }
            }
            .padding(18)
            .background(LinearGradient(colors: [Cream.key, Cream.dark], startPoint: .top, endPoint: .bottom))
            .environment(\.colorScheme, .dark)
            Divider()
            Picker("Show", selection: $showing) { Text("Files").tag("Files"); Text("Blocks").tag("Blocks") }.pickerStyle(.segmented).labelsHidden().padding(8)
            if showing == "Files" {
                Table(files) {
                    TableColumn("Name") { f in Text(f.name.isEmpty ? "(no name)" : f.name) }.width(min: 110)
                    TableColumn("Kind") { f in Text(f.kind).foregroundStyle(.secondary) }.width(min: 60, ideal: 90)
                    TableColumn("Loads at") { f in Text(String(format: "$%04X", f.load)).monospaced().foregroundStyle(.secondary) }.width(62)
                    TableColumn("Length") { f in Text("\(f.length)").monospacedDigit().foregroundStyle(.secondary) }.width(56)
                    TableColumn("At") { f in Button(time(f.seconds)) { machine.deck("seek", ["seconds": f.seconds]) }.buttonStyle(.link).monospacedDigit().help("Wind the tape to here") }.width(48)
                }
                .overlay { if files.isEmpty { ContentUnavailableView(isIn ? "No ordinary files" : "No tape", systemImage: "recordingtape", description: Text(isIn ? "This tape’s blocks are in a form of its own, as games with fast loaders have." : "Put in a TAP or T64 file, or press RECORD for a blank one.")) } }
            } else {
                Table(blocks) {
                    TableColumn("Block") { b in Text(b.name) }
                    TableColumn("Bytes") { b in Text(b.bytes > 0 ? "\(b.bytes)" : "").monospacedDigit().foregroundStyle(.secondary) }.width(60)
                    TableColumn("At") { b in Button(time(b.seconds)) { machine.deck("seek", ["seconds": b.seconds]) }.buttonStyle(.link).monospacedDigit() }.width(48)
                }
            }
            Divider()
            HStack {
                Toggle("Load at full speed", isOn: $settings.fastLoading).onChange(of: settings.fastLoading) { machine.optionsChanged() }.help("Tapes load in seconds, not minutes")
                Spacer()
                Toggle("Hear it", isOn: $settings.tapeSound).onChange(of: settings.tapeSound) { machine.optionsChanged() }
            }.padding(10)
        }
        .frame(minWidth: 440, minHeight: 520)
        .navigationTitle("Datasette")
        .navigationSubtitle(machine.tape?.title ?? (isIn ? "" : "Empty"))
        .disabled(!machine.isOn)
        .dropDestination(for: URL.self) { u, _ in
            guard let u = u.first(where: { (Machine.tapeTypes + ["zip"]).contains($0.pathExtension.lowercased()) }) else { return false }
            machine.insert(u)
            return true
        }
        .task(id: "\(machine.mediaNumber) \(machine.isOn)") { await contents() }
        .task { while !Task.isCancelled { await look(); try? await Task.sleep(for: .milliseconds(200)) } }
    }

    private func key(_ name: String, _ symbol: String, on: Bool = false, colour: Color = .green, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) { Image(systemName: symbol).font(.title3); Text(name).font(.system(size: 9, weight: .bold)) }
                .frame(maxWidth: .infinity).frame(height: 46)
                .foregroundStyle(on ? colour : .white.opacity(0.85))
                .background(on ? Color.black.opacity(0.5) : Cream.key.mix(with: .black, by: 0.3), in: RoundedRectangle(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(on ? colour.opacity(0.6) : .white.opacity(0.12)) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name.capitalized)
    }

    private func look() async {
        guard let h = machine.host else { deck = [:]; return }
        if let d = try? await h.answer({ s in Box((s.object("status")["tape"] as? JSON) ?? [:]) }) { deck = d.value }
    }
    private func contents() async {
        await look()
        guard let h = machine.host, let c = try? await h.answer({ s in Box(s.object("tape")["contents"] as? JSON ?? [:]) }).value else { (files, blocks) = ([], []); return }
        files = (c["files"] as? [JSON] ?? []).enumerated().map { i, f in
            File(id: i, name: f["name"] as? String ?? "", kind: f["kind"] as? String ?? "", load: f["load"] as? Int ?? 0, length: f["length"] as? Int ?? 0, seconds: f["seconds"] as? Double ?? 0)
        }
        blocks = (c["blocks"] as? [JSON] ?? []).enumerated().map { i, b in Block(id: i, name: b["name"] as? String ?? "", seconds: b["seconds"] as? Double ?? 0, bytes: b["bytes"] as? Int ?? 0) }
    }
}

/// JSON, handed from the emulation thread.
struct Box<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }

/// A cassette, turning.
struct Cassette: View {
    let title: String, wound: Double, turning: Bool, isIn: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !turning)) { c in
            let t = turning ? c.date.timeIntervalSinceReferenceDate : 0
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.07))
                if isIn {
                    RoundedRectangle(cornerRadius: 10).fill(LinearGradient(colors: [Color(white: 0.3), Color(white: 0.2)], startPoint: .top, endPoint: .bottom)).padding(8)
                    VStack(spacing: 0) {
                        Text(title).font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(.black).lineLimit(1).padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, alignment: .leading).frame(height: 32).background(Color(red: 0.97, green: 0.95, blue: 0.88))
                        Stripes().frame(height: 8)
                        ZStack {
                            Color(red: 0.97, green: 0.95, blue: 0.88)
                            RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.1)).padding(.horizontal, 56).padding(.vertical, 8)
                            HStack(spacing: 78) { reel(t, 1 - wound); reel(t, wound) }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6)).padding(.horizontal, 26).padding(.vertical, 20)
                } else {
                    Text("Empty").font(.title3).foregroundStyle(.white.opacity(0.35))
                }
            }
        }
        .frame(maxWidth: 380)
        .accessibilityElement()
        .accessibilityLabel(isIn ? "A cassette: \(title)" : "No cassette")
    }

    private func reel(_ t: Double, _ full: Double) -> some View {
        ZStack {
            Circle().fill(Color(red: 0.32, green: 0.2, blue: 0.14)).frame(width: 34 + 30 * full, height: 34 + 30 * full)
            Circle().fill(Color(white: 0.92)).frame(width: 30, height: 30)
            ForEach(0..<6) { i in Rectangle().fill(Color(white: 0.2)).frame(width: 3, height: 7).offset(y: -10).rotationEffect(.degrees(Double(i) * 60 + t * 140)) }
        }.frame(width: 66, height: 66)
    }
}
