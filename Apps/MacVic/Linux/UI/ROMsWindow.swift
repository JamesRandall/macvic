import VicKit
import CGtk
import Foundation

/// The user's own ROMs: somewhere to drop them, what was found in the last lot, and which are used.
@MainActor
enum ROMsWindow {
    private static var s: AppSettings { .shared }
    private static var m: Machine { .shared }

    static func make() -> Window {
        let w = toolWindow("ROMs", 640, 700, page())
        w.minimumSize(width: 560, height: 520)
        return w
    }

    /// (It's a page of Preferences too.)
    static func page() -> Widget {
        let results = Box(.vertical, spacing: 8).style("card", "found"), zone = Box(.horizontal, spacing: 16), heading = Label("", style: "heading").xalign(0)
        var adding = false { didSet { heading.text = adding ? "Looking for ROMs…" : "Drop your own Vic’s ROMs here" } }
        adding = false
        results.isVisible = false
        func add(_ urls: [URL]) {
            adding = true
            Task { @MainActor in
                show(await ROMs.shared.add(urls), in: results)
                adding = false
            }
        }
        zone.append(Icon("application-x-firmware-symbolic", size: 40))
        zone.append(Box(.vertical, spacing: 4) {
            heading
            Label("BASIC, KERNAL, characters, or a 1541’s: as files, a folder of them, or a ZIP. \(App.name) knows them by what’s in them, whatever they’re called.", style: "caption", "dim-label").xalign(0).wrap()
        }.expand(horizontal: true).align(vertical: GTK_ALIGN_CENTER))
        // (GTK asks for files or for a folder, and not for either.)
        let files = Button("Files…") { Platform.chooseSeveral([], "Choose Vic or 1541 ROMs, or ZIPs of them", add) }, folder = Button("A Folder…") { FileDialogs.chooseFolder(title: "Choose a folder of ROMs") { if let u = $0 { add([u]) } } }
        zone.append(Box(.vertical, spacing: 6) { files; folder }.align(vertical: GTK_ALIGN_CENTER))
        zone.style("drop-zone").accessibleLabel("Drop Vic ROMs here")
        zone.onDropFiles { u, _, _ in add(u); return true }

        let choices = Box(.vertical, spacing: 18)
        choices.track { _ = (s.romsNumber, s.roms); MainLoop.after(0) { choices.set { ROMs.Kind.allCases.map(group); lonely() } } }
        let restart = Box(.horizontal, spacing: 12) {
            Icon("view-refresh-symbolic", size: 24)
            Box(.vertical, spacing: 2) { Label("The Vic’s still running its old ROMs", style: "heading").xalign(0); Label("Restarting is as switching off and on. Discs stay in their drives.", style: "dim-label").xalign(0).wrap() }.expand(horizontal: true)
            Button("Restart") { m.hardwareChanged() }.style("suggested-action").align(vertical: GTK_ALIGN_CENTER)
        }.margin(horizontal: 20, vertical: 12)
        let bar = Box(.vertical) { Separator(); restart }
        bar.track { _ = (s.romsNumber, s.roms); bar.isVisible = m.wantsNewROMs }
        let all = Box(.vertical, spacing: 14) {
            zone
            results
            choices
            Box(.horizontal, spacing: 12) {
                Label("ROMs you add are copied into \(App.name)’s own folder. They’re Commodore’s copyright, so \(App.name) can’t supply them.", style: "caption", "dim-label").xalign(0).wrap().expand(horizontal: true)
                Button("Show in Files") { Platform.open(ROMs.shared.folder) }.style("flat").align(vertical: GTK_ALIGN_CENTER)
            }
        }.margin(20)
        return Box(.vertical) { ScrolledWindow(all, horizontal: GTK_POLICY_NEVER).expand(); bar }
    }

    /// What the last lot had in it: ROMs, and anything that wasn't one, with the reason.
    private static func show(_ r: ROMs.Report, in b: Box) {
        func line(_ icon: Widget, _ a: String, _ more: String) -> Widget {
            Box(.horizontal, spacing: 8) { icon; Box(.vertical, spacing: 1) { Label(a).xalign(0).ellipsize(); Label(more, style: "caption", "dim-label").xalign(0).wrap() }.expand(horizontal: true) }
        }
        b.set {
            Box(.horizontal) { Label(r.summary, style: "heading").xalign(0).expand(horizontal: true); Button(icon: "window-close-symbolic") { b.isVisible = false }.style("flat", "circular").tooltip("Dismiss") }
            r.found.map { line(trust($0.known), $0.name, ($0.had ? "Already in your ROMs" : "Added") + " · from \($0.origin)") }
            r.rejected.map { line(Icon("dialog-warning-symbolic").style("warning"), $0.name, $0.why) }
        }
        b.isVisible = true
    }
    /// A dump that's known to be good, or one that only looks right.
    private static func trust(_ known: Bool) -> Widget {
        Icon(known ? "object-select-symbolic" : "dialog-question-symbolic").style(known ? "success" : "accent").tooltip(known ? "A known good dump" : "It’s laid out as one, but it isn’t a dump \(App.name) knows")
    }

    /// The choices for one sort.
    private static func group(_ k: ROMs.Kind) -> Widget {
        let roms = ROMs.shared, chosen = s.roms[k.rawValue] ?? "", all = roms.choices(k)
        var first: CheckButton?
        func row(_ id: String, _ title: String, _ detail: String, _ r: ROMs.ROM? = nil) -> Widget {
            let tick = CheckButton("", isOn: chosen == id) { if $0, s.roms[k.rawValue] ?? "" != id { s.roms[k.rawValue] = id } }.align(vertical: GTK_ALIGN_CENTER)
            if let first { tick.group(with: first) } else { first = tick }
            let w = ActionRow(title, subtitle: detail).prefix(tick).activates(tick)
            if let r {
                w.suffix(trust(r.known).align(vertical: GTK_ALIGN_CENTER))
                w.suffix(Button(icon: "user-trash-symbolic") {
                    do { try roms.remove(r) } catch { Ask.tell("ROMs", error.localizedDescription) }
                    if s.roms[k.rawValue] == r.id { s.roms[k.rawValue] = "" }
                }.style("flat").align(vertical: GTK_ALIGN_CENTER).tooltip("Remove (\(App.name)’s copy goes to the Trash)"))
            }
            return w
        }
        let alone = !roms.all.contains { $0.kind == "basic" }
        return PreferencesGroup(title: k.title) {
            [row("", "Automatic", "The best there is: \(roms.summary(k))"), row(ROMs.own, k == .drive ? "None" : "\(App.name)’s own", own(k))]
                + all.map { r in row(r.id, r.name, r.id + (k == .system && r.kind == "kernal" && alone ? " · without a BASIC to go with it, so \(App.name)’s own is used" : ""), r) }
        }
    }
    private static func lonely() -> Widget? {
        guard ROMs.shared.systems.isEmpty, let b = ROMs.shared.all.first(where: { $0.kind == "basic" }) else { return nil }
        return Label("“\(b.id)” is a BASIC, but there’s no KERNAL to go with it yet.", style: "caption", "dim-label").xalign(0).wrap()
    }
    private static func own(_ k: ROMs.Kind) -> String {
        switch k {
        case .system: "Free: Microsoft’s 6502 BASIC, and a KERNAL written afresh for \(App.name). The documented calls, vectors and variables are where they should be. Programs that jump into the middle of Commodore’s code won’t work, and there’s no RS-232."
        case .characters: "Free, from the MEGA65’s Open ROMs: the letters are a slightly different shape."
        case .drive: "\(App.name) answers for the drive. Discs with their own fast loaders need a real one’s ROM."
        }
    }
}
