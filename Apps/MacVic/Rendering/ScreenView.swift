import MetalKit
import SwiftUI
import UniformTypeIdentifiers

/// The monitor: the Metal view, taking the keyboard and dropped files.
struct ScreenView: NSViewRepresentable {
    let machine: Machine

    func makeNSView(context: Context) -> ScreenMTKView {
        let v = ScreenMTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        v.colorPixelFormat = .bgra8Unorm
        v.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        v.preferredFramesPerSecond = 120
        v.machine = machine
        if let d = v.device, let r = Renderer(device: d, format: v.colorPixelFormat) {
            v.renderer = r
            v.delegate = r
        }
        v.registerForDraggedTypes([.fileURL])
        return v
    }
    func updateNSView(_ v: ScreenMTKView, context: Context) {}
}

final class ScreenMTKView: MTKView {
    var renderer: Renderer?
    weak var machine: Machine?

    override var acceptsFirstResponder: Bool { true }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
        window?.acceptsMouseMovedEvents = true
        if let window { NotificationCenter.default.addObserver(self, selector: #selector(resigned), name: NSWindow.didResignKeyNotification, object: window) }
    }
    @objc private func resigned() { InputCenter.shared.releaseKeys() }
    override func resignFirstResponder() -> Bool { InputCenter.shared.releaseKeys(); return true }

    // MARK: The mouse

    private var mode: MouseMode { machine?.isOn == true ? AppSettings.shared.mouse : .none }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for a in trackingAreas { removeTrackingArea(a) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with e: NSEvent) { moved(e) }
    override func mouseDragged(with e: NSEvent) { moved(e) }
    override func rightMouseDragged(with e: NSEvent) { moved(e) }
    private func moved(_ e: NSEvent) {
        guard mode == .paddles, bounds.width > 1 else { return }
        let p = convert(e.locationInWindow, from: nil)
        InputCenter.shared.point(x: p.x / bounds.width, y: isFlipped ? p.y / bounds.height : 1 - p.y / bounds.height)
    }
    private func press(_ b: Int) {
        window?.makeFirstResponder(self)
        guard mode != .none else { return }
        InputCenter.shared.mouse(b, down: true)
    }
    // (Control and a click is the right button, for those without one.)
    override func mouseDown(with e: NSEvent) { press(e.modifierFlags.contains(.control) ? 1 : 0) }
    override func mouseUp(with e: NSEvent) { for b in 0..<2 { InputCenter.shared.mouse(b, down: false) } }
    override func rightMouseDown(with e: NSEvent) { press(1) }
    override func rightMouseUp(with e: NSEvent) { InputCenter.shared.mouse(1, down: false) }

    // MARK: The keyboard

    override func keyDown(with e: NSEvent) {
        if e.modifierFlags.contains(.command) { return super.keyDown(with: e) }
        if !InputCenter.shared.keyDown(e.keyCode, characters: e.characters, plain: e.charactersIgnoringModifiers, modifiers: e.modifierFlags), !e.isARepeat { super.keyDown(with: e) }
    }
    override func keyUp(with e: NSEvent) { InputCenter.shared.keyUp(e.keyCode) }
    override func flagsChanged(with e: NSEvent) { InputCenter.shared.flags(e.keyCode, e.modifierFlags) }
    // (Edit ▸ Copy and Paste.)
    @objc func copy(_ sender: Any?) { machine?.copyText() }
    @objc func paste(_ sender: Any?) { machine?.paste() }

    private func dropped(_ i: NSDraggingInfo) -> URL? {
        (i.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first
    }
    override func draggingEntered(_ i: NSDraggingInfo) -> NSDragOperation { dropped(i).map(Machine.canOpen) == true ? .copy : [] }
    override func performDragOperation(_ i: NSDraggingInfo) -> Bool {
        guard let u = dropped(i) else { return false }
        machine?.open(u)
        return true
    }
}
