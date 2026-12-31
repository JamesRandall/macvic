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
/// It looks when it's asked to, and quietly once a day unless Settings says not to.
@MainActor
enum Updates {
    struct Release: Decodable { var tag_name: String, html_url: String }
    private static let store = AppSettings.store, day = 86_400.0
    /// GitHub's; or, in a self-test, only what the test has in place of it.
    private static var address: URL? {
        AppSettings.isSelfTest ? ProcessInfo.processInfo.environment["SELFTEST_RELEASES"].flatMap { URL(string: $0) } : URL(string: "https://api.github.com/repos/\(App.repository)/releases/latest")
    }

    static var looksDaily: Bool {
        get { store.object(forKey: "updatesDaily") as? Bool ?? true }
        set { store.set(newValue, forKey: "updatesDaily") }
    }
    private static var looked: Double { store.object(forKey: "updatesLooked") as? Double ?? 0 }
    /// (A clock that's been put back doesn't put it off.)
    static func isDue(_ now: Double) -> Bool { looksDaily && !(looked...looked + day).contains(now) }

    /// From when the app opens: a look a moment later, if there hasn't been one for a day, and then for as long as it's open.
    static func start() {
        let show = Action("release-page") {
            if let u = page(store.string(forKey: "updatesPage") ?? "") { Platform.open(u) }
        }
        g_action_map_add_action(OpaquePointer(Application.shared.app), show.gAction)
        guard address != nil else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(AppSettings.isSelfTest ? 1 : 10))
            while true {
                let now = Date().timeIntervalSince1970
                // (Not getting through isn't worth mentioning: it tries again in an hour.)
                if isDue(now), let latest = await latest() {
                    store.set(now, forKey: "updatesLooked")
                    if isNews(latest, now) { tell(latest) }
                }
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    /// Whether to say so: once for each release, and again a week later.
    static func isNews(_ r: Release, _ now: Double) -> Bool {
        let v = version(r)
        guard WhatsNew.isNewer(v, than: WhatsNew.currentVersion), page(r.html_url) != nil else { return false }
        let told = store.object(forKey: "updatesTold") as? Double ?? 0
        if store.string(forKey: "updatesVersion") == v, (told...told + 7 * day).contains(now) { return false }
        store.set(v, forKey: "updatesVersion")
        store.set(now, forKey: "updatesTold")
        store.set(r.html_url, forKey: "updatesPage")
        return true
    }

    /// A notification, which doesn't get in the way of a game.
    private static func tell(_ r: Release) {
        let n = g_notification_new("\(App.name) \(version(r)) is available")!
        g_notification_set_body(n, "You have \(WhatsNew.currentVersion). Its page has what’s new, and the downloads.")
        g_notification_set_default_action(n, "app.release-page")
        g_notification_add_button(n, "Release Page", "app.release-page")
        let app = UnsafeMutableRawPointer(Application.shared.app).assumingMemoryBound(to: GApplication.self)
        g_application_send_notification(app, "update", n)
        g_object_unref(gpointer(n))
    }

    private static func version(_ r: Release) -> String { r.tag_name.hasPrefix("v") ? String(r.tag_name.dropFirst()) : r.tag_name }
    private static func page(_ s: String) -> URL? { URL(string: s).flatMap { $0.scheme == "https" ? $0 : nil } }

    private static func latest() async -> Release? {
        guard let address else { return nil }
        var q = URLRequest(url: address)
        q.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        q.cachePolicy = .reloadIgnoringLocalCacheData
        q.timeoutInterval = 15
        guard let (d, r) = try? await URLSession.shared.data(for: q), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(Release.self, from: d)
    }

    static func check() {
        let parent = Ask.parent
        Task { @MainActor in
            guard let latest = await latest() else {
                return Ask.tell("Couldn’t check for updates", "\(App.name) couldn’t find out from GitHub. Check your connection, and try again.")
            }
            let v = version(latest), mine = WhatsNew.currentVersion
            guard WhatsNew.isNewer(v, than: mine), let page = page(latest.html_url) else { return Ask.tell("\(App.name) is up to date", "\(mine) is the newest release.") }
            AlertDialog("\(App.name) \(v) is available", body: "You have \(mine). Its page has what’s new, and the downloads.")
                .response("later", "_Later").response("go", "_Release Page", .suggested).defaults(default: "go", close: "later")
                .choose(over: parent) { if $0 == "go" { Platform.open(page) } }
        }
    }

    /// For Settings.
    static func row() -> Widget {
        SwitchRow("Look for updates once a day", subtitle: "Asks GitHub whether there’s a newer release, and says so if there is. Nothing’s downloaded or installed.", isOn: looksDaily) { looksDaily = $0 }
    }

    /// What the self-test makes of it, without asking anybody.
    static func test(_ check: (String, Bool) -> Void) {
        let keys = ["updatesDaily", "updatesLooked", "updatesVersion", "updatesTold", "updatesPage"], were = keys.map { store.object(forKey: $0) }
        defer { for (k, v) in zip(keys, were) { if let v { store.set(v, forKey: k) } else { store.removeObject(forKey: k) } } }
        keys.forEach { store.removeObject(forKey: $0) }
        let t = 1_800_000_000.0, good = "https://github.com/\(App.repository)/releases"
        let first = isDue(t)
        store.set(t, forKey: "updatesLooked")
        check("looks for updates once a day", first && !isDue(t + 3600) && isDue(t + day + 1) && isDue(t - 5))
        looksDaily = false
        check("or not at all", !isDue(t + day + 1))
        let next = Release(tag_name: "v99.0", html_url: good), later = Release(tag_name: "99.1", html_url: good)
        let once = isNews(next, t), again = isNews(next, t + day), week = isNews(next, t + 8 * day), another = isNews(later, t + 9 * day)
        check("says so once for each", once && !again && week && another)
        check("but not of this one, or a page that's not safe", !isNews(Release(tag_name: "v" + WhatsNew.currentVersion, html_url: good), t) && !isNews(Release(tag_name: "v99.2", html_url: "http://example.com"), t))
    }
}
