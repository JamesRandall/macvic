import VicKit
import CGStreamer
import Foundation

/// Records the picture and sound to a movie with GStreamer, at the Vic's
/// own time, so it plays at the right speed whatever the computer was doing.
final class VideoRecorder: @unchecked Sendable {
    let url: URL
    private let size: (width: Int, height: Int), hz: Double
    private let lock = NSLock()
    private var pipeline: UnsafeMutablePointer<GstElement>?
    private var bus: UnsafeMutablePointer<GstBus>?
    private var video: UnsafeMutablePointer<GstAppSrc>?, audio: UnsafeMutablePointer<GstAppSrc>?
    private var start: UInt64?
    private var written: UInt64 = 0
    private var failure: String?
    private let encoder: String, sound: String

    /// At a television's shape, which goes by the first picture.
    init(url: URL, like p: Picture, hz: Double) throws {
        (self.url, self.hz) = (url, hz)
        size = (Int(816 * p.aspect / 2) * 2, 816)
        gst_init(nil, nil)
        let have = { (all: [(String, String)]) in
            all.first { name, _ in
                guard let f = gst_element_factory_find(name) else { return false }
                gst_object_unref(UnsafeMutableRawPointer(f))
                return true
            }
        }
        guard let v = have([("x264enc", "bitrate=8000 speed-preset=veryfast"), ("openh264enc", "bitrate=8000000"), ("vah264enc", "bitrate=8000")]) else {
            throw VicError("There’s nothing here to make H.264 with. GStreamer’s “ugly” plugins have it.")
        }
        guard let a = have([("avenc_aac", "bitrate=192000"), ("voaacenc", "bitrate=192000"), ("fdkaacenc", "bitrate=192000")]) else {
            throw VicError("There’s nothing here to make AAC sound with. GStreamer’s “libav” plugins have it.")
        }
        (encoder, sound) = (v.0 + " " + v.1, a.0 + " " + a.1)
        // (Now, so that a folder that can't be written to is known about now.)
        try? FileManager.default.removeItem(at: url)
        try Data().write(to: url)
    }

    private func begin() {
        let rate = Int(AudioOutput.rate)
        let description = """
            appsrc name=video format=time block=true max-buffers=60 caps=video/x-raw,format=RGBx,width=\(size.width),height=\(size.height),framerate=0/1,max-framerate=120/1 \
              ! queue ! videoconvert ! \(encoder) ! h264parse ! queue ! mux. \
            appsrc name=audio format=time block=true max-bytes=\(rate * 8) caps=audio/x-raw,format=S16LE,rate=\(rate),channels=2,layout=interleaved \
              ! queue ! audioconvert ! audioresample ! audio/x-raw,rate=48000 ! \(sound) ! queue ! mux. \
            mp4mux name=mux ! filesink name=file
            """
        var error: UnsafeMutablePointer<GError>?
        pipeline = gst_parse_launch(description, &error)
        if let error { failure = String(cString: error.pointee.message); g_error_free(error) }
        guard let pipeline, failure == nil, let sink = gst_bin_get_by_name(UnsafeMutableRawPointer(pipeline).assumingMemoryBound(to: GstBin.self), "file") else { return }
        linux_gst_set_string(sink, "location", url.path)
        gst_object_unref(sink)
        (video, audio, bus) = (linux_gst_app_src(pipeline, "video"), linux_gst_app_src(pipeline, "audio"), gst_element_get_bus(pipeline))
        if gst_element_set_state(pipeline, GST_STATE_PLAYING) == GST_STATE_CHANGE_FAILURE { failure = problem() ?? "GStreamer wouldn’t start." }
    }

    private func problem() -> String? {
        guard let bus, let m = gst_bus_pop_filtered(bus, GST_MESSAGE_ERROR) else { return nil }
        defer { gst_message_unref(m) }
        guard let t = linux_gst_error_text(m) else { return nil }
        defer { g_free(t) }
        return String(cString: t)
    }

    func add(_ p: Picture, at now: UInt64) {
        lock.lock(); defer { lock.unlock() }
        if start == nil { start = now; begin() }
        if failure == nil { failure = problem() }
        guard now >= start!, failure == nil, let video else { return }
        guard let px = p.image?.stretched(width: size.width, height: size.height)?.pixels else { return }
        let at = GstClockTime(Double(now - start!) / hz * 1e9)
        let b = px.withUnsafeBytes { linux_gst_buffer($0.baseAddress, gsize($0.count), at, GstClockTime.max) }
        _ = gst_app_src_push_buffer(video, b)
    }

    func add(sound s: UnsafeBufferPointer<Int16>) {
        lock.lock(); defer { lock.unlock() }
        guard start != nil, failure == nil, let audio, s.count >= 2 else { return }
        let rate = AudioOutput.rate, n = UInt64(s.count / 2)
        let b = linux_gst_buffer(s.baseAddress, gsize(s.count * 2), GstClockTime(Double(written) / rate * 1e9), GstClockTime(Double(n) / rate * 1e9))
        written += n
        _ = gst_app_src_push_buffer(audio, b)
    }

    func finish() async throws {
        // (It waits for the file: somewhere other than here.)
        let r: String? = await withCheckedContinuation { c in DispatchQueue.global().async { c.resume(returning: self.end()) } }
        if let r { throw VicError(r) }
    }
    private func end() -> String? {
        lock.lock(); defer { lock.unlock() }
        guard let pipeline else {
            try? FileManager.default.removeItem(at: url)
            return failure ?? "Nothing was recorded: the Vic was paused."
        }
        if failure == nil, let video, let audio {
            gst_app_src_end_of_stream(video)
            gst_app_src_end_of_stream(audio)
            if let m = gst_bus_timed_pop_filtered(bus, 30_000_000_000, GstMessageType(rawValue: GST_MESSAGE_EOS.rawValue | GST_MESSAGE_ERROR.rawValue)) {
                if let t = linux_gst_error_text(m) { failure = String(cString: t); g_free(t) }
                gst_message_unref(m)
            } else { failure = "The movie wouldn’t finish." }
        }
        gst_element_set_state(pipeline, GST_STATE_NULL)
        if let video { linux_gst_unref_app_src(video) }
        if let audio { linux_gst_unref_app_src(audio) }
        if let bus { gst_object_unref(bus) }
        gst_object_unref(pipeline)
        (self.pipeline, video, audio, bus) = (nil, nil, nil, nil)
        return failure
    }
}
