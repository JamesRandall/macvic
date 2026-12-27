import AVFoundation

/// A ring buffer between the emulation thread and Core Audio.
final class AudioOutput: @unchecked Sendable {
    static let rate = 44_100.0
    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var ring = [Int16](repeating: 0, count: 32768)
    private var readAt = 0, writeAt = 0, held = 0
    /// Quiet until there's enough to be going on with.
    private var primed = false
    private var level: Float = 0.8
    private(set) var started = false

    func start() {
        let format = AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 2)!
        let node = AVAudioSourceNode(format: format) { [weak self] silent, _, count, list -> OSStatus in
            guard let self else { return noErr }
            let b = UnsafeMutableAudioBufferListPointer(list)
            let l = b[0].mData!.assumingMemoryBound(to: Float.self), r = b[1].mData!.assumingMemoryBound(to: Float.self)
            lock.lock(); defer { lock.unlock() }
            for i in 0..<Int(count) {
                if primed, held >= 2 {
                    l[i] = Float(ring[readAt]) / 32768 * level
                    r[i] = Float(ring[readAt + 1]) / 32768 * level
                    readAt = (readAt + 2) & (ring.count - 1)
                    held -= 2
                } else {
                    primed = false
                    l[i] = 0; r[i] = 0
                }
            }
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        // Headphones coming or going stops the engine.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in try? self?.engine.start() }
        started = (try? engine.start()) != nil
    }
    func stop() { engine.stop() }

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
