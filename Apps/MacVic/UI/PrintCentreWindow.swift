import AppKit
import VicKit
import PDFKit
import SwiftUI

extension PrintCentre {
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
