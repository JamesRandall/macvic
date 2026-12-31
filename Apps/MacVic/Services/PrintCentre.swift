import VicKit
import Foundation
import Observation

/// Everything the Vic has printed, on paper.
@MainActor @Observable
final class PrintCentre {
    static let shared = PrintCentre()
    private(set) var bytes: [UInt8] = []
    private(set) var pages = Printout([])
    var settings = PrintSettings() { didSet { lay() } }
    @ObservationIgnored private var laying = false
    /// The Vic's own characters, by their Unicode.
    @ObservationIgnored let font: [UInt32: [UInt8]] = {
        guard let u = AppSettings.resource("roms/vic.rom"), let d = try? Data(contentsOf: u), let sets = try? Vic.command("characters") as? [String] else { return [:] }
        var f: [UInt32: [UInt8]] = [:]
        for (set, names) in sets.enumerated() {
            for (code, c) in names.unicodeScalars.enumerated() where f[c.value] == nil { let at = 0x4000 + set * 0x800 + code * 8; f[c.value] = Array(d[at..<(at + 8)]) }
        }
        return f
    }()

    func print(_ b: [UInt8]) {
        bytes += b
        bytes.removeFirst(max(0, bytes.count - 4_000_000))
        guard !laying else { return }
        laying = true
        Task { try? await Task.sleep(for: .milliseconds(120)); laying = false; lay() }
    }
    private func lay() { pages = Printout(bytes, settings: settings) }
    func clear() { bytes = []; lay() }

    var pdf: Data { pages.pdf(font: font, title: "Printed by MacVic") }
    func exportPDF() {
        Platform.save(as: "Printout.pdf") { [self] u in
            do { try pdf.write(to: u) } catch { Machine.shared.error = error.localizedDescription }
        }
    }
}
