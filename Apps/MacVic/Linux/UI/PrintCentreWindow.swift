import VicKit
import CGtk
import Foundation

/// Everything the Vic has printed, on paper.
@MainActor
enum PrintCentreWindow {
    private static var centre: PrintCentre { .shared }

    static func make() -> Window {
        var zoom = 1.0, sheets: [DrawingArea] = [], drawn = ""
        let title = WindowTitle("Print Centre"), paper = Box(.vertical, spacing: 18).margin(24).align(horizontal: GTK_ALIGN_CENTER)
        let scroller = ScrolledWindow(paper).expand().style("desk")
        let none = StatusPage(icon: "printer-symbolic", title: "Nothing Printed", description: "In BASIC, OPEN 4,4 and then PRINT#4 prints a line, and CMD 4 before LIST the program.")
        func lay() {
            let size = centre.settings.paper.size, n = centre.pages.pageCount
            // (A page only draws when it's in sight.)
            while sheets.count > n { paper.remove(sheets.removeLast()) }
            while sheets.count < n {
                let i = sheets.count, d = DrawingArea { c, w, h in page(i, c, w, h) }
                d.style("sheet")
                sheets.append(d)
                paper.append(d)
            }
            for (i, d) in sheets.enumerated() {
                d.contentSize(width: Int32((Double(size.width) * zoom).rounded()), height: Int32((Double(size.height) * zoom).rounded()))
                d.accessibleLabel("Page \(i + 1): \(centre.pages.text(page: i))")
                d.queueDraw()
            }
        }
        let styles = PrintSettings.Style.allCases, papers = PrintSettings.Paper.allCases
        let style = ToggleGroup(styles.map(\.displayName), selected: styles.firstIndex(of: centre.settings.style) ?? 0) { centre.settings.style = styles[$0] }.tooltip("Clean type, or dots as a dot-matrix printer makes them")
        let which = DropDown(papers.map(\.displayName), selected: papers.firstIndex(of: centre.settings.paper) ?? 0) { centre.settings.paper = papers[$0] }.tooltip("The paper it’s printed on")
        let size = Scale(value: 1, range: 0.5...2, step: 0.05) { zoom = $0; lay() }.drawValue(false).size(width: 110).tooltip("Zoom").accessibleLabel("Zoom")
        let bar = HeaderBar(title: title).start(style).start(which)
        let export = Button(icon: "document-save-as-symbolic") { centre.exportPDF() }.tooltip("Save it as a PDF").accessibleLabel("Export PDF")
        let print = Button(icon: "printer-symbolic") { centre.printOnPaper() }.tooltip("Print it on the computer’s printer").accessibleLabel("Print")
        let clear = Button(icon: "user-trash-symbolic") { centre.clear() }.tooltip("Throw the paper away").accessibleLabel("Clear")
        bar.end(clear).end(print).end(export).end(size)
        let both = Overlay(scroller) { none }
        let w = toolWindow("Print Centre", 860, 720, header: bar, both)
        w.minimumSize(width: 760, height: 480)
        w.track {
            let empty = centre.bytes.isEmpty, n = centre.pages.pageCount
            none.isVisible = empty
            scroller.isVisible = !empty
            for b in [export, print, clear] { b.isEnabled = !empty }
            title.subtitle = empty ? "" : "\(n) page\(n == 1 ? "" : "s")"
            let now = "\(centre.bytes.count) \(centre.settings)"
            if now != drawn { drawn = now; lay() }
        }
        return w
    }

    /// One page, drawn by the same code as the PDF.
    private static func page(_ i: Int, _ c: Cairo, _ w: Double, _ h: Double) {
        guard i < centre.pages.pageCount else { return }
        let size = centre.pages.settings.paper.size
        c.save()
        c.scale(w / Double(size.width), h / Double(size.height))
        // Ink on paper: no fringes of colour, and type where the page puts it.
        let o = cairo_font_options_create()
        cairo_font_options_set_antialias(o, CAIRO_ANTIALIAS_GRAY)
        cairo_font_options_set_hint_metrics(o, CAIRO_HINT_METRICS_OFF)
        cairo_set_font_options(c.context, o)
        cairo_font_options_destroy(o)
        centre.pages.draw(page: i, in: c.context, font: centre.font)
        c.restore()
    }
}

extension PrintCentre {
    /// On the computer's printer; or, for the self-test, the same way to a file.
    func printOnPaper(to file: URL? = nil) {
        let (p, font) = (pages, font), s = p.settings.paper
        let id = switch s { case .a4: "iso_a4"; case .letter: "na_letter"; case .fanfold: "custom_fanfold" }
        Printing.print("Printed by \(App.name)", pages: p.pageCount, on: .init(id: id, name: s.displayName, size: s.size), to: file) { p.draw(page: $0, in: $1, font: font) }
    }
}
