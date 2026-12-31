import CGtk
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The release notes, newest first, with those since the last version the user ran marked New.
@MainActor
enum WhatsNewWindow {
    static func make() -> Window {
        let notes = Box(.vertical, spacing: 22) {
            Box(.horizontal, spacing: 14) {
                Icon(App.id, size: 56)
                Box(.vertical, spacing: 2) { Label("What’s New in \(App.name)", style: "title-2").xalign(0); Label("Version \(WhatsNew.currentVersion)", style: "dim-label").xalign(0) }.align(vertical: GTK_ALIGN_CENTER)
            }
            if WhatsNew.releases.isEmpty { Label("There are no release notes in this build.", style: "dim-label").xalign(0) }
            for r in WhatsNew.releases {
                Box(.vertical, spacing: 8) {
                    Box(.horizontal, spacing: 8) {
                        Label(r.version, style: "heading")
                        if let d = r.date { Label(d, style: "dim-label") }
                        if WhatsNew.isNew(r, since: WhatsNew.previousVersion) { Label("New", style: "new") }
                    }
                    for i in r.intro { Label(markup: markup(i)).xalign(0).wrap() }
                    for i in r.items { Box(.horizontal, spacing: 8) { Label("•", style: "dim-label").align(vertical: GTK_ALIGN_START); Label(markup: markup(i)).xalign(0).wrap().expand(horizontal: true) } }
                }
            }
        }.margin(horizontal: 24, vertical: 18)
        return toolWindow("What’s New", 560, 600, ScrolledWindow(notes, horizontal: GTK_POLICY_NEVER))
    }
    /// The bits of Markdown the notes use, as Pango's.
    static func markup(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        for (a, b) in [(#"\[([^\]]+)\]\(([^)\s]+)\)"#, #"<a href="$2">$1</a>"#), (#"\*\*([^*]+)\*\*"#, "<b>$1</b>"), (#"`([^`]+)`"#, "<tt>$1</tt>"), (#"\*([^*]+)\*"#, "<i>$1</i>")] {
            t = t.replacingOccurrences(of: a, with: b, options: .regularExpression)
        }
        return t
    }
}

@MainActor
enum AboutWindow {
    static func show() {
        let d = adw_about_dialog_new()!
        let a: OpaquePointer = cast(d)
        adw_about_dialog_set_application_name(a, App.name)
        adw_about_dialog_set_application_icon(a, App.id)
        adw_about_dialog_set_version(a, WhatsNew.currentVersion)
        adw_about_dialog_set_developer_name(a, "James Randall")
        adw_about_dialog_set_website(a, "https://github.com/\(App.repository)")
        adw_about_dialog_set_issue_url(a, "https://github.com/\(App.repository)/issues")
        adw_about_dialog_set_license_type(a, GTK_LICENSE_GPL_3_0)
        adw_about_dialog_set_comments(a, App.about)
        adw_about_dialog_add_link(a, "jamesdrandall.com", "https://jamesdrandall.com")
        adw_dialog_present(cast(d), Ask.parent?.widget)
    }
}

/// Every shortcut there is, from what the menus have.
@MainActor
enum ShortcutsWindow {
    static func show() {
        let page = PreferencesPage {
            PreferencesGroup {
                for c in Commands.all { if let k = c.keys.first {
                    let l = Label(markup: "<tt>\(words(k))</tt>").style("dim-label")
                    ActionRow(c.title()).suffix(l)
                } }
                ActionRow("Close the Window").suffix(Label(markup: "<tt>\(words(App.key + "w"))</tt>").style("dim-label"))
            }
            PreferencesGroup(title: "In the Debugger") {
                for (id, keys) in DebuggerWindow.keys { if let c = Commands.all.first(where: { "app." + $0.id == id }), let k = keys.first { ActionRow(c.title()).suffix(Label(markup: "<tt>\(words(k))</tt>").style("dim-label")) } }
            }
        }
        Dialog(title: "Keyboard Shortcuts", content: ToolbarView(content: page).top(HeaderBar()), width: 460, height: 620).present(over: Ask.parent)
    }
    static func words(_ accel: String) -> String {
        var key: guint = 0, mods = GdkModifierType(rawValue: 0)
        guard gtk_accelerator_parse(accel, &key, &mods) != 0, let l = gtk_accelerator_get_label(key, mods) else { return accel }
        defer { g_free(l) }
        return String(cString: l)
    }
}

/// Whether there's a newer release on GitHub, and where. (The Mac's updates itself; here the system's packages do, or whoever installed it.)
/// It only looks when it's asked to.
@MainActor
enum Updates {
    private struct Release: Decodable { var tag_name: String, html_url: String }
    static func check() {
        let parent = Ask.parent
        Task { @MainActor in
            var q = URLRequest(url: URL(string: "https://api.github.com/repos/\(App.repository)/releases/latest")!)
            q.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            q.timeoutInterval = 15
            guard let (d, r) = try? await URLSession.shared.data(for: q), (r as? HTTPURLResponse)?.statusCode == 200, let latest = try? JSONDecoder().decode(Release.self, from: d) else {
                return Ask.tell("Couldn’t check for updates", "\(App.name) couldn’t find out from GitHub. Check your connection, and try again.")
            }
            let v = latest.tag_name.hasPrefix("v") ? String(latest.tag_name.dropFirst()) : latest.tag_name, mine = WhatsNew.currentVersion
            guard WhatsNew.isNewer(v, than: mine), let page = URL(string: latest.html_url), page.scheme == "https" else { return Ask.tell("\(App.name) is up to date", "\(mine) is the newest release.") }
            AlertDialog("\(App.name) \(v) is available", body: "You have \(mine). Its page has what’s new, and the downloads.")
                .response("later", "_Later").response("go", "_Release Page", .suggested).defaults(default: "go", close: "later")
                .choose(over: parent) { if $0 == "go" { Platform.open(page) } }
        }
    }
}
