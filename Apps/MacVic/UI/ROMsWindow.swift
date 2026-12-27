import VicKit
import SwiftUI

// The ROMs window: a drop zone that finds a Vic's ROMs in whatever lands on it, what it found, and which are used.
// (After MacAmiga's.)

/// Adding ROMs, and what came of it.
@MainActor @Observable
final class ROMAdder {
    static let shared = ROMAdder()
    private(set) var report: ROMs.Report?
    private(set) var adding = false
    private(set) var times = 0

    @discardableResult
    func add(_ urls: [URL]) async -> ROMs.Report {
        adding = true
        let r = await ROMs.shared.add(urls)
        (adding, report) = (false, r)
        times += 1
        return r
    }
    func choose() async {
        let p = NSOpenPanel()
        (p.canChooseDirectories, p.canChooseFiles, p.allowsMultipleSelection, p.prompt) = (true, true, true, "Add")
        p.message = "Choose Vic or 1541 ROMs, folders of them, or ZIPs"
        if p.runModal() == .OK { await add(p.urls) }
    }
    func clear() { report = nil }
}

/// Drop ROM files, folders or ZIPs here (or choose them).
struct ROMDropZone: View {
    @State private var adder = ROMAdder.shared
    @State private var targeted = false
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: adder.adding ? "magnifyingglass" : "memorychip").font(.system(size: 34, weight: .thin)).frame(width: 44)
                .foregroundStyle(targeted ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .symbolEffect(.bounce, value: adder.times)
            VStack(alignment: .leading, spacing: 4) {
                Text(adder.adding ? "Looking for ROMs…" : targeted ? "Drop to add" : "Drop your own Vic’s ROMs here").font(.headline)
                Text("BASIC, KERNAL, characters, or a 1541’s: as files, a folder of them, or a ZIP. MacVic knows them by what’s in them, whatever they’re called.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Choose…") { Task { await adder.choose() } }.controlSize(.large)
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(targeted ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(Color.primary.opacity(0.04))))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(style: StrokeStyle(lineWidth: targeted ? 2.5 : 1.5, dash: [9, 7])).foregroundStyle(targeted ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary.opacity(0.55))))
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.15), value: targeted)
        .dropDestination(for: URL.self) { u, _ in Task { await adder.add(u) }; return true } isTargeted: { targeted = $0 }
        .accessibilityElement(children: .contain).accessibilityLabel("Drop Vic ROMs here")
    }
}

/// What the last lot had in it: ROMs, and anything that wasn't one, with the reason.
struct ROMResults: View {
    @State private var adder = ROMAdder.shared
    var body: some View {
        if let r = adder.report {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(r.summary).font(.subheadline.weight(.semibold))
                    Spacer()
                    Button { withAnimation { adder.clear() } } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless).foregroundStyle(.secondary).help("Dismiss")
                }
                ForEach(r.found) { f in line(f.name, (f.had ? "Already in your ROMs" : "Added") + " · from \(f.origin)") { ROMTrust(known: f.known) } }
                ForEach(r.rejected) { x in line(x.name, x.why) { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) } }
            }
            .padding(14).background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
    private func line(_ a: String, _ b: String, @ViewBuilder _ icon: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            icon()
            VStack(alignment: .leading, spacing: 1) {
                Text(a).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text(b).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A dump that's known to be good, or one that only looks right.
struct ROMTrust: View {
    let known: Bool
    var body: some View {
        Image(systemName: known ? "checkmark.seal.fill" : "questionmark.circle.fill").foregroundStyle(known ? Color.green : .blue)
            .help(known ? "A known good dump" : "It’s laid out as one, but it isn’t a dump MacVic knows")
    }
}

struct ROMsWindow: View {
    @State private var machine = Machine.shared
    @State private var settings = AppSettings.shared
    @State private var adder = ROMAdder.shared
    @State private var error: String?

    var body: some View {
        let _ = settings.romsNumber
        let roms = ROMs.shared
        VStack(alignment: .leading, spacing: 14) {
            ROMDropZone()
            ROMResults()
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(ROMs.Kind.allCases) { k in
                        Text(k.title).font(.headline).padding(.top, 6)
                        card(k, "", "Automatic", "The best there is: \(roms.summary(k))") { Image(systemName: "wand.and.stars").foregroundStyle(.tint) }
                        card(k, ROMs.own, k == .drive ? "None" : "MacVic’s own", own(k)) { Image(systemName: "gift").foregroundStyle(.secondary) }
                        ForEach(roms.choices(k)) { r in
                            card(k, r.id, r.name, r.id + (k == .system && r.kind == "kernal" && !roms.all.contains { $0.kind == "basic" } ? " · without a BASIC to go with it, so MacVic’s own is used" : ""), r) { ROMTrust(known: r.known) }
                        }
                    }
                    if roms.systems.isEmpty, let b = roms.all.first(where: { $0.kind == "basic" }) {
                        Label("“\(b.id)” is a BASIC, but there’s no KERNAL to go with it yet.", systemImage: "puzzlepiece").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            HStack(alignment: .firstTextBaseline) {
                Text("ROMs you add are copied into MacVic’s own folder. They’re Commodore’s copyright, so MacVic can’t supply them.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Show in Finder") { NSWorkspace.shared.open(roms.folder) }.buttonStyle(.link)
            }
        }
        .padding(20)
        .frame(minWidth: 560, minHeight: 520)
        .safeAreaInset(edge: .bottom, spacing: 0) { restartBar }
        .animation(.snappy(duration: 0.25), value: adder.times)
        .alert("That didn’t work", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {} message: { Text(error ?? "") }
    }
    private func own(_ k: ROMs.Kind) -> String {
        switch k {
        case .system: "Free: Microsoft’s 6502 BASIC, and a KERNAL written afresh for MacVic. The documented calls, vectors and variables are where they should be. Programs that jump into the middle of Commodore’s code won’t work, and there’s no RS-232."
        case .characters: "Free, from the MEGA65’s Open ROMs: the letters are a slightly different shape."
        case .drive: "MacVic answers for the drive. Discs with their own fast loaders need a real one’s ROM."
        }
    }

    /// The Vic goes on with the ROMs it was switched on with until it's told otherwise.
    @ViewBuilder private var restartBar: some View {
        if machine.wantsNewROMs {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.arrow.circlepath").font(.title2).foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("The Vic’s still running its old ROMs").font(.headline)
                    Text("Restarting is as switching off and on. Discs stay in their drives.").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Restart") { machine.hardwareChanged() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .background(.bar).overlay(alignment: .top) { Divider() }
        }
    }

    private func card(_ k: ROMs.Kind, _ id: String, _ title: String, _ detail: String, _ r: ROMs.ROM? = nil, @ViewBuilder _ icon: () -> some View) -> some View {
        let selected = (settings.roms[k.rawValue] ?? "") == id
        return Button { settings.roms[k.rawValue] = id } label: {
            HStack(spacing: 12) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle").font(.title3).foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) { Text(title).font(.body.weight(.medium)); icon().font(.caption) }
                    Text(detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if let r { Button { remove(r, k) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("Remove (MacVic’s copy goes to the Trash)") }
            }
            .padding(.horizontal, 14).padding(.vertical, 8).contentShape(Rectangle())
            .background(selected ? AnyShapeStyle(.tint.opacity(0.14)) : AnyShapeStyle(Color.primary.opacity(0.04)), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? AnyShapeStyle(.tint.opacity(0.7)) : AnyShapeStyle(Color.clear), lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }
    private func remove(_ r: ROMs.ROM, _ k: ROMs.Kind) {
        do { try ROMs.shared.remove(r) } catch { self.error = error.localizedDescription }
        if settings.roms[k.rawValue] == r.id { settings.roms[k.rawValue] = "" }
    }
}
