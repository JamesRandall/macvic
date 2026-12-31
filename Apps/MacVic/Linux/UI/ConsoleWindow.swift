import VicKit
import CGtk
import Foundation

/// The Vic's window: the television, and what's along the top.
@MainActor
enum ConsoleWindow {
    private(set) static weak var area: GLArea?
    private static var m: Machine { .shared }

    static func make() -> Window {
        let w = Window(title: App.name, width: 960, height: 780), screen = screen()
        area = screen
        let badge = Button { m.stopReason == nil ? m.resume() : Windows.open(.debugger) }.style("badge", "flat").align(horizontal: GTK_ALIGN_START, vertical: GTK_ALIGN_START).margin(14)
        let hurry = Label("", style: "badge", "numeric").align(horizontal: GTK_ALIGN_START, vertical: GTK_ALIGN_START).margin(14).canTarget(false)
        let notice = Label("", style: "badge").align(horizontal: GTK_ALIGN_CENTER, vertical: GTK_ALIGN_END).margin(bottom: 24).canTarget(false)
        let over = Overlay(screen) { badge; hurry; notice }
        over.style("screen")
        over.track {
            badge.isVisible = m.isOn && (m.paused || m.stopReason != nil)
            badge.label = m.stopReason ?? "Paused"
            hurry.isVisible = m.isOn && m.hurrying && !badge.isVisible
            hurry.text = m.lights.contains(.typing) ? "Typing" : "Loading, \(Int(max(1, m.speed)))× speed"
            notice.isVisible = m.notice != nil
            if let n = m.notice { notice.text = n }
        }
        over.onDropFiles { u, _, _ in
            guard let f = u.first(where: Machine.canOpen) else { return false }
            m.open(f)
            return true
        }

        let title = WindowTitle(App.name), view = ToolbarView(content: over).top(toolbar(title))
        w.content = view
        w.minimumSize(width: 480, height: 400)
        w.track { w.title = m.title; title.title = m.title; title.subtitle = subtitle }
        w.object.onChange("fullscreened") { view.revealsTopBars = !w.isFullscreen }
        // (Said once, and then forgotten.)
        w.track { if let e = m.error { MainLoop.after(0) { m.error = nil; Ask.tell(App.name, e) } } }
        w.track { if m.showingTimeline { MainLoop.after(0) { RewindDialog.show(over: w) } } }
        w.track { _ = m.isOn; MainLoop.after(0) { if m.isOn { screen.grabFocus() } } }
        w.onDestroy { m.switchOff(); m.renderer = nil }
        m.switchOn()
        return w
    }

    private static var subtitle: String {
        let h = AppSettings.shared
        var s = [m.isNTSC ? "NTSC" : "PAL", MemoryChoice.describe(m.memory)]
        if let c = m.cartridge { s.append(c.title == m.title ? "Cartridge" : "\(c.title) cartridge") }
        if h.keyboardJoystick { s.append("Joystick on the keyboard") }
        if m.fullSpeed { s.append(String(format: "%.1f× speed", m.speed)) }
        return s.joined(separator: " · ")
    }

    // MARK: Along the top

    private static func toolbar(_ title: WindowTitle) -> HeaderBar {
        let bar = HeaderBar(title: title)
        func button(_ icon: String, _ help: String, _ id: String) -> Button { Button(icon: icon).action("app." + id).tooltip(help) }
        func split(_ icon: String, _ help: String, _ id: String, _ entries: @escaping () -> [MenuEntry]) -> SplitButton {
            let b = SplitButton(icon: icon, menu: Menu(entries: [])) { Commands.all.first { $0.id == id }?.run() }
            Commands.live(b, entries) { b.setMenu($0) }
            return b.tooltip(help)
        }
        let pause = button("media-playback-pause-symbolic", "Pause", "pause"), record = button("media-record-symbolic", "Record a movie", "record")
        pause.track { pause.iconName = m.paused ? "media-playback-start-symbolic" : "media-playback-pause-symbolic"; pause.tooltip(m.paused ? "Resume" : "Pause") }
        record.track { record.iconName = m.recording == nil ? "media-record-symbolic" : "media-playback-stop-symbolic"; record.setStyle("error", m.recording != nil); record.tooltip(m.recording == nil ? "Record a movie" : "Stop recording") }
        let speed = ToggleButton(icon: "media-seek-forward-symbolic").action("app.speed").tooltip("Run as fast as possible")
        let joystick = ToggleButton(icon: "input-gaming-symbolic").action("app.joystick").tooltip("Make the arrow keys and the space bar the joystick")
        let state = split("document-save-symbolic", "Save where you are", "quick-save") { Commands.states }
        let rewind = split("media-seek-backward-symbolic", "Go back 5 seconds", "back-5") { [MenuSection { Commands.items("back-1", "back-5", "back-30") }, MenuSection { Commands.item("timeline") }] }
        rewind.track { rewind.isEnabled = Commands.isOn("back-5") }
        state.track { state.isEnabled = m.isOn }
        for b in [button("view-grid-symbolic", "The Game Library", "library"), split("document-open-symbolic", "Open a disc, tape, cartridge or program", "open") { Commands.media },
                  button("view-refresh-symbolic", "Start again", "reset"), rewind, pause, speed, joystick] as [Widget] { bar.start(b) }
        let menu = MenuButton(icon: "open-menu-symbolic").primary().tooltip("Menu")
        Commands.live(menu, { Commands.main }) { menu.menu = $0 }
        bar.end(menu)
        bar.end(Box(.horizontal, spacing: 2) {
            agentLight()
            light("TAPE", "The Datasette", .tape) { m.lights.contains(.tape) ? m.lights.contains(.recording) ? red : green : nil }
            drive("DRIVE 8", 0, .drive8)
            drive("DRIVE 9", 1, .drive9)
        }.margin(horizontal: 8))
        for b in [state, record, button("camera-photo-symbolic", "Save a screenshot", "screenshot")] as [Widget] { bar.end(b) }
        return bar
    }
    private static let red = Paint(1, 0.27, 0.23), green = Paint(0.2, 0.82, 0.35), orange = Paint(1, 0.6, 0.1)
    /// What colour it's lit, if it is.
    private static func bulb(_ name: String, _ lit: @escaping () -> Paint?) -> Box {
        weak var me: DrawingArea?
        let d = DrawingArea(width: 11, height: 11) { c, w, h in
            if let p = lit() { c.paint(p, 0.3); c.circle(Double(w) / 2, Double(h) / 2, radius: 5.5); c.fill(); c.paint(p) } else if let me { c.foreground(of: me, alpha: 0.25) }
            c.circle(Double(w) / 2, Double(h) / 2, radius: 3.5)
            c.fill()
        }
        me = d
        d.align(horizontal: GTK_ALIGN_CENTER)
        let b = Box(.vertical, spacing: 1) { d; Label(name, style: "light-label") }.align(vertical: GTK_ALIGN_CENTER)
        b.track { b.accessibleLabel("\(name) light \(lit() == nil ? "off" : "on")"); d.queueDraw() }
        return b
    }
    /// One that opens the window for what it's about.
    private static func light(_ name: String, _ help: String, _ window: Windows.ID, _ lit: @escaping () -> Paint?) -> Widget {
        Button(child: bulb(name, lit)) { Windows.open(window) }.style("flat", "light").tooltip(help)
    }
    private static func drive(_ name: String, _ n: Int, _ on: Lights) -> Widget {
        let b = light(name, "The disc in drive \(8 + n)", .disc) { m.lights.contains(on) ? m.lights.contains(.writing) ? orange : red : nil }
        b.track { b.isVisible = n == 0 ? AppSettings.shared.drive8 : AppSettings.shared.drive9 }
        return b
    }
    /// An agent's attached; and it's lit while it's doing something.
    private static func agentLight() -> Widget {
        let log = AgentLog.shared, b = Button(child: bulb("MCP") { AgentLog.shared.callsRunning > 0 ? green : nil }) { Windows.open(.agentLog) }.style("flat", "light")
        b.track {
            b.isVisible = log.connections > 0
            b.tooltip(log.connections == 1 ? "An AI agent is attached: click for the activity log" : "\(log.connections) AI agents are attached: click for the activity log")
        }
        return b
    }

    /// The window at so many times its lines.
    static func size(_ n: Int) {
        guard let w = Windows.existing(.console), let area, !w.isFullscreen else { return }
        let p = m.host?.published.picture ?? Picture(), h = p.rows.count * n
        w.setDefaultSize(width: Int32(max(480, (Double(h) * p.aspect).rounded())), height: Int32(h) + w.height - area.height)
    }
    static func toggleFullScreen() { if let w = Windows.existing(.console) { w.isFullscreen.toggle() } }

    // MARK: The mouse

    private static var mode: MouseMode { m.isOn ? AppSettings.shared.mouse : .none }

    /// The paddles turn with it, across the picture and down it.
    private static func moved(_ x: Double, _ y: Double) {
        if mode == .paddles, let area, area.width > 1 { InputCenter.shared.point(x: x / Double(area.width), y: y / Double(area.height)) }
    }
    private static func mouse(_ a: GLArea) {
        let motion = MotionController()
        motion.onMotion { x, y in moved(x, y) }
        a.add(motion)
        // One for each button, as they can be down together.
        for (n, b) in [(1, 0), (3, 1)] as [(UInt32, Int)] {
            let click = ClickGesture(button: n)
            click.onPressed { [weak click] _, _, _ in
                a.grabFocus()
                guard mode != .none else { return }
                // (Control and a click is the right button, for those without one.)
                InputCenter.shared.mouse((click?.modifiers.rawValue ?? 0) & GDK_CONTROL_MASK.rawValue != 0 ? 1 : b, down: true)
            }
            click.onReleased { _, _, _ in for b in n == 1 ? [0, 1] : [1] { InputCenter.shared.mouse(b, down: false) } }
            a.add(click)
        }
    }

    // MARK: The screen

    private static func screen() -> GLArea {
        let a = GLArea(), r = Renderer()
        m.renderer = r
        a.focusable(true).expand()
        a.onRealize {
            a.makeCurrent()
            if let e = a.errorMessage { return NSLog("\(App.name): there’s no OpenGL: \(e)") }
            r.setUp()
        }
        a.onUnrealize { a.makeCurrent(); r.tearDown() }
        a.onRender { r.draw(width: Int(a.width * a.scale), height: Int(a.height * a.scale)); return true }
        a.onTick { _ in if r.isBehind { a.queueRender() }; return true }
        a.track {
            let s = AppSettings.shared
            _ = (s.displayStyle, s.greenScreen)
            a.queueRender()
        }

        let keys = KeyController()
        keys.onPressed { value, code, state in
            // (Esc is the Vic's, so it's F11 that leaves full screen.)
            InputCenter.shared.press(value: value, hardware: code, state: state)
        }
        keys.onReleased { _, code, _ in InputCenter.shared.release(hardware: code) }
        a.add(keys)
        let focus = FocusController()
        focus.onLeave { InputCenter.shared.releaseKeys() }
        a.add(focus)
        mouse(a)
        a.accessibleLabel("The Vic’s screen")
        return a
    }
}

/// The last minute, as pictures to go back to.
@MainActor
enum RewindDialog {
    static func show(over w: Window) {
        let m = Machine.shared, wasPaused = m.paused
        m.pause()
        Task { @MainActor in
            let size = Vic.thumbnailSize
            let r = try? await m.host?.answer({ s -> (UInt64, [(UInt64, [UInt32])]) in
                let n = (s.object("timeline")["snapshots"] as? [Any])?.count ?? 0
                return (s.now, (0..<n).map { let t = s.thumbnail($0); return (t.at, t.pixels) })
            })
            // (It may have been thought better of.)
            guard m.showingTimeline else { if !wasPaused { m.resume() }; return }
            let (now, all) = r ?? (0, [])
            let shots = all.compactMap { s in CGImage.pixels(s.1, width: size.width, height: size.height).map { (at: s.0, image: $0) } }
            present(over: w, shots, now, wasPaused)
        }
    }

    private static func present(over w: Window, _ shots: [(at: UInt64, image: CGImage)], _ now: UInt64, _ wasPaused: Bool) {
        let m = Machine.shared, big = DotView(), when = Label("", style: "dim-label", "numeric")
        var chosen = max(0, shots.count - 1), went = false
        let hz = m.host?.published.hz ?? 1_108_405
        let step = max(1, shots.count / 12), strip = Box(.horizontal, spacing: 2).homogeneous()
        var little: [(Int, DrawingArea)] = []
        let shape = (m.host?.published.picture.aspect ?? 1.31) * Double(Vic.thumbnailSize.height) / Double(Vic.thumbnailSize.width)
        big.shape = shape
        let slider = Scale(value: Double(chosen), range: 0...Double(max(1, shots.count - 1))) { pick(Int($0)) }.drawValue(false).accessibleLabel("When")
        func pick(_ n: Int) {
            guard shots.indices.contains(n) else { return }
            chosen = n
            big.show(shots[n].image)
            when.text = String(format: "%.1f seconds ago", Double(now - shots[n].at) / hz)
            little.forEach { $0.1.queueDraw() }
        }
        for n in stride(from: 0, to: shots.count, by: step) {
            let i = PlatformImage(shots[n].image)
            let d = DrawingArea(width: 40, height: 32) { c, w, h in
                // (With only a few, there's more room than they need.)
                let wide = min(Double(w), Double(h) * 40 / 32), tall = wide * 32 / 40, x = (Double(w) - wide) / 2, y = (Double(h) - tall) / 2
                c.image(i, x: x, y: y, width: wide, height: tall)
                if abs(n - chosen) < step / 2 + 1 { c.accent(); c.rectangle(x + 1, y + 1, wide - 2, tall - 2); c.stroke(width: 2) }
            }
            d.onClick { _, _, _ in slider.value = Double(n); pick(n) }
            little.append((n, d))
            strip.append(d)
        }
        big.area.size(width: 530, height: 400)
        pick(chosen)
        let go = Button("Go Back Here").style("suggested-action"), cancel = Button("Cancel")
        let content: Widget = shots.isEmpty ? StatusPage(icon: "media-seek-backward-symbolic", title: "Nothing to go back to yet", description: "Play for a moment first.")
            : Box(.vertical, spacing: 12) { big.area; strip; slider; when }.margin(horizontal: 18, vertical: 12)
        go.isEnabled = !shots.isEmpty
        let d = Dialog(title: "Rewind", content: ToolbarView(content: content).top(HeaderBar().showsWindowButtons(start: false, end: false).start(cancel).end(go)), width: 620)
        cancel.onClicked { d.close() }
        go.onClicked {
            went = true
            let at = shots[chosen].at
            m.host?.send { _ = try? $0.command("go_to", ["at": at]) }
            d.close()
        }
        d.onClosed {
            m.showingTimeline = false
            if went || !wasPaused { m.resume() }
        }
        d.defaultWidget(go)
        d.present(over: w)
        d.track { if !m.showingTimeline { d.close() } }
    }
}
