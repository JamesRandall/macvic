import CGtk
import Foundation

/// Printing on the computer's printer, by the desktop's own dialog
/// (GtkPrintOperation): each page drawn by whoever has it, in points from its
/// top left.
@MainActor
enum Printing {
    struct Paper { let id: String, name: String, size: CGSize }
    /// The printer and its settings, as last chosen.
    private static var settings: OpaquePointer?
    /// Until they're done: they go on after they've been asked for.
    private static var running: [UUID: GObjectRef] = [:]

    /// Prints it; or, with a file to go to, saves it as a PDF the same way with nothing asked (for the self-test).
    static func print(_ name: String, pages: Int, on paper: Paper, to file: URL? = nil, _ draw: @escaping @MainActor (Int, OpaquePointer) -> Void) {
        guard pages > 0, let o = gtk_print_operation_new() else { return }
        gtk_print_operation_set_job_name(o, name)
        gtk_print_operation_set_n_pages(o, Int32(pages))
        gtk_print_operation_set_unit(o, GTK_UNIT_POINTS)
        gtk_print_operation_set_use_full_page(o, 1)
        gtk_print_operation_set_embed_page_setup(o, 1)
        gtk_print_operation_set_allow_async(o, 1)
        if let settings { gtk_print_operation_set_print_settings(o, settings) }

        // The paper it's laid out for, edge to edge: it has margins of its own.
        let w = Double(paper.size.width), h = Double(paper.size.height)
        let p = paper.id.hasPrefix("custom") ? gtk_paper_size_new_custom(paper.id, paper.name, w, h, GTK_UNIT_POINTS) : gtk_paper_size_new(paper.id)
        let setup = gtk_page_setup_new()!
        gtk_page_setup_set_paper_size(setup, p)
        for set in [gtk_page_setup_set_top_margin, gtk_page_setup_set_bottom_margin, gtk_page_setup_set_left_margin, gtk_page_setup_set_right_margin] { set(setup, 0, GTK_UNIT_POINTS) }
        gtk_paper_size_free(p)
        gtk_print_operation_set_default_page_setup(o, setup)
        g_object_unref(gpointer(setup))

        let id = UUID(), object = GObjectRef(gpointer(o))
        running[id] = object
        var told = false
        func tell(_ e: UnsafeMutablePointer<GError>?) {
            guard !told else { return }
            told = true
            Ask.tell("It couldn’t be printed", e.map { String(cString: $0.pointee.message) } ?? "The printer reported a problem.")
        }
        func done() {
            // (Not while it's signalling.)
            MainLoop.after(0) { running.removeValue(forKey: id)?.unref() }
        }
        object.onDrawPage { context, page in
            guard let cairo = gtk_print_context_get_cairo_context(context) else { return }
            let width = gtk_print_context_get_width(context), height = gtk_print_context_get_height(context), by = min(width / w, height / h)
            cairo_save(cairo)
            cairo_translate(cairo, (width - w * by) / 2, (height - h * by) / 2)
            cairo_scale(cairo, by, by)
            draw(page, cairo)
            cairo_restore(cairo)
        }
        object.onDone { r in
            if r == GTK_PRINT_OPERATION_RESULT_APPLY, let chosen = gtk_print_operation_get_print_settings(o) {
                g_object_ref(gpointer(chosen))
                if let settings { g_object_unref(gpointer(settings)) }
                settings = chosen
            } else if r == GTK_PRINT_OPERATION_RESULT_ERROR {
                var e: UnsafeMutablePointer<GError>?
                gtk_print_operation_get_error(o, &e)
                tell(e)
                if let e { g_error_free(e) }
            }
            done()
        }
        if let file { gtk_print_operation_set_export_filename(o, file.path) }
        var error: UnsafeMutablePointer<GError>?
        let r = gtk_print_operation_run(o, file == nil ? GTK_PRINT_OPERATION_ACTION_PRINT_DIALOG : GTK_PRINT_OPERATION_ACTION_EXPORT, Application.shared.activeWindow.map { UnsafeMutableRawPointer($0).assumingMemoryBound(to: GtkWindow.self) }, &error)
        if let error { tell(error); g_error_free(error) }
        // (Done already, or never started.)
        if r != GTK_PRINT_OPERATION_RESULT_IN_PROGRESS { done() }
    }
}

private extension GObjectRef {
    func onDrawPage(_ body: @escaping @MainActor (OpaquePointer, Int) -> Void) {
        typealias Handler = @MainActor (OpaquePointer, Int) -> Void
        linux_signal_connect(pointer, "draw-page", unsafeBitCast({ (_: gpointer?, context: gpointer?, page: gint, data: gpointer?) in
            nonisolated(unsafe) let context = context, data = data
            MainActor.assumeIsolated { if let context { Boxed<Handler>.from(data)(OpaquePointer(context), Int(page)) } }
        } as @convention(c) (gpointer?, gpointer?, gint, gpointer?) -> Void, to: GCallback.self), Boxed<Handler>(body).retained, { data, _ in AnyBox.release(data) }, 0)
    }
    func onDone(_ body: @escaping @MainActor (GtkPrintOperationResult) -> Void) {
        typealias Handler = @MainActor (GtkPrintOperationResult) -> Void
        linux_signal_connect(pointer, "done", unsafeBitCast({ (_: gpointer?, r: guint, data: gpointer?) in
            nonisolated(unsafe) let data = data
            MainActor.assumeIsolated { Boxed<Handler>.from(data)(GtkPrintOperationResult(rawValue: r)) }
        } as @convention(c) (gpointer?, guint, gpointer?) -> Void, to: GCallback.self), Boxed<Handler>(body).retained, { data, _ in AnyBox.release(data) }, 0)
    }
}
