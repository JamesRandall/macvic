import VicKit
import CSDL3
import Foundation

/// A ring buffer between the emulation thread and SDL (and so PipeWire, or PulseAudio).
final class AudioOutput: @unchecked Sendable {
    static let rate = 44_100.0
    private var stream: OpaquePointer?
    private let lock = NSLock()
    private var ring = [Int16](repeating: 0, count: 32768)
    private var readAt = 0, writeAt = 0, held = 0
    /// Quiet until there's enough to be going on with.
    private var primed = false
    private var level: Float = 0.8
    private(set) var started = false

    func start() {
        guard SDL.sound else { return }
        var spec = SDL_AudioSpec(format: SDL_AUDIO_F32, channels: 2, freq: Int32(Self.rate.rounded()))
        // (The first is SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK.)
        stream = SDL_OpenAudioDeviceStream(0xFFFF_FFFF, &spec, { me, stream, wanted, _ in
            guard let me, wanted > 0 else { return }
            Unmanaged<AudioOutput>.fromOpaque(me).takeUnretainedValue().fill(stream, Int(wanted) / 8)
        }, Unmanaged.passUnretained(self).toOpaque())
        started = stream != nil && SDL_ResumeAudioStreamDevice(stream)
        if !started { NSLog("\(App.name): no sound: \(String(cString: SDL_GetError()))") }
    }
    /// (Nothing's asked for once this has returned.)
    func stop() {
        if let stream { SDL_DestroyAudioStream(stream) }
        (stream, started) = (nil, false)
    }

    private func fill(_ to: OpaquePointer?, _ count: Int) {
        withUnsafeTemporaryAllocation(of: Float.self, capacity: count * 2) { b in
            lock.lock()
            for i in 0..<count {
                if primed, held >= 2 {
                    b[i * 2] = Float(ring[readAt]) / 32768 * level
                    b[i * 2 + 1] = Float(ring[readAt + 1]) / 32768 * level
                    readAt = (readAt + 2) & (ring.count - 1)
                    held -= 2
                } else {
                    primed = false
                    b[i * 2] = 0; b[i * 2 + 1] = 0
                }
            }
            lock.unlock()
            SDL_PutAudioStreamData(to, b.baseAddress, Int32(count * 8))
        }
    }

    func setVolume(_ v: Float) { lock.lock(); level = v; lock.unlock() }

    /// Seconds of sound waiting.
    var waiting: Double { lock.lock(); defer { lock.unlock() }; return Double(held / 2) / Self.rate }

    func push(_ s: UnsafeBufferPointer<Int16>) {
        lock.lock(); defer { lock.unlock() }
        for v in s {
            ring[writeAt] = v
            writeAt = (writeAt + 1) & (ring.count - 1)
        }
        held += s.count
        // Too far behind (running fast): only the latest.
        let most = Int(Self.rate * 0.15) * 2
        if held > most { readAt = (writeAt - most + ring.count * 2) & (ring.count - 1); held = most }
        if held > Int(Self.rate * 0.045) * 2 { primed = true }
    }
}

/// SDL, for sound and game controllers. (Its windows aren't wanted: GTK has those.)
enum SDL {
    static let sound: Bool = { ready && SDL_InitSubSystem(SDL_INIT_AUDIO) }()
    static let controllers: Bool = { ready && SDL_InitSubSystem(SDL_INIT_GAMEPAD) }()

    private static let ready: Bool = {
        SDL_SetHint(SDL_HINT_NO_SIGNAL_HANDLERS, "1")
        SDL_SetHint(SDL_HINT_APP_NAME, App.name)
        SDL_SetHint(SDL_HINT_AUDIO_DEVICE_STREAM_NAME, App.name)
        SDL_SetHint(SDL_HINT_AUDIO_DEVICE_STREAM_ROLE, "Game")
        // (A small one: the ring holds the rest.)
        SDL_SetHint(SDL_HINT_AUDIO_DEVICE_SAMPLE_FRAMES, "512")
        SDL_SetHint(SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS, "1")
        return true
    }()
}
