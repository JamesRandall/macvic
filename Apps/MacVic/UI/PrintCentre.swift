import AppKit
import VicKit
import PDFKit
import SwiftUI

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
        let p = NSSavePanel()
        p.allowedContentTypes = [.pdf]
        p.nameFieldStringValue = "Printout.pdf"
        if p.runModal() == .OK, let u = p.url { do { try pdf.write(to: u) } catch { Machine.shared.error = error.localizedDescription } }
    }
    func printOnMac() {
        guard let document = PDFDocument(data: pdf) else { return }
        let info = NSPrintInfo.shared
        info.paperSize = settings.paper.size
        (info.topMargin, info.bottomMargin, info.leftMargin, info.rightMargin) = (0, 0, 0, 0)
        document.printOperation(for: info, scalingMode: .pageScaleToFit, autoRotate: false)?.run()
    }
}

struct PrintCentreWindow: View {
    @State private var centre = PrintCentre.shared
    @State private var zoom = 1.0

    var body: some View {
        Group {
            if centre.bytes.isEmpty {
                ContentUnavailableView("Nothing Printed", systemImage: "printer", description: Text("In BASIC, OPEN 4,4 and then PRINT#4 prints a line, and CMD 4 before LIST the program."))
            } else {
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(spacing: 18) {
                        ForEach(0..<centre.pages.pageCount, id: \.self) { i in
                            PageView(printout: centre.pages, index: i, font: centre.font)
                                .frame(width: centre.settings.paper.size.width * zoom, height: centre.settings.paper.size.height * zoom)
                                .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                        }
                    }.padding(24)
                }
                .background(Color(nsColor: .underPageBackgroundColor))
            }
        }
        .frame(minWidth: 660, minHeight: 480)
        .navigationTitle("Print Centre")
        .navigationSubtitle(centre.bytes.isEmpty ? "" : "\(centre.pages.pageCount) page\(centre.pages.pageCount == 1 ? "" : "s")")
        .toolbar {
            ToolbarItemGroup {
                Picker("Style", selection: $centre.settings.style) { ForEach(PrintSettings.Style.allCases, id: \.self) { Text($0.displayName).tag($0) } }.pickerStyle(.segmented).help("Clean type, or dots as a dot-matrix printer makes them")
                Picker("Paper", selection: $centre.settings.paper) { ForEach(PrintSettings.Paper.allCases, id: \.self) { Text($0.displayName).tag($0) } }.help("The paper it’s printed on")
                Slider(value: $zoom, in: 0.5...2) { Text("Zoom") }.frame(width: 110).help("Zoom")
            }
            ToolbarItemGroup {
                Button { centre.exportPDF() } label: { Label("Export PDF", systemImage: "square.and.arrow.up") }.help("Save it as a PDF")
                Button { centre.printOnMac() } label: { Label("Print", systemImage: "printer") }.help("Print it on the Mac’s printer")
                Button { centre.clear() } label: { Label("Clear", systemImage: "trash") }.help("Throw the paper away")
            }
        }
    }
}

/// One page, drawn by the same code as the PDF.
private struct PageView: View {
    let printout: Printout, index: Int, font: [UInt32: [UInt8]]
    var body: some View {
        Canvas { context, size in
            context.withCGContext { cg in
                let paper = printout.settings.paper.size
                cg.scaleBy(x: size.width / paper.width, y: size.height / paper.height)
                // SwiftUI's canvas is top-down; the page is drawn bottom-up.
                cg.translateBy(x: 0, y: paper.height)
                cg.scaleBy(x: 1, y: -1)
                if index < printout.pageCount { printout.draw(page: index, in: cg, font: font) }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Page \(index + 1)")
        .accessibilityValue(index < printout.pageCount ? printout.text(page: index) : "")
    }
}
