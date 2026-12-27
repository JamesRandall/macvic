import AVFoundation
import VicKit

/// Records the picture and sound to a movie, at the Vic’s own time, so
/// it plays at the right speed whatever the Mac was doing.
final class VideoRecorder: @unchecked Sendable {
    let url: URL
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput, audio: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let format: CMAudioFormatDescription
    private var start: UInt64?
    private var written: Int64 = 0
    private var pending: [Int16] = []
    private let lock = NSLock()
    private let size: (width: Int, height: Int), hz: Double

    /// At a television's shape, which goes by the first picture.
    init(url: URL, like p: Picture, hz: Double) throws {
        self.url = url
        self.hz = hz
        size = (Int(816 * p.aspect / 2) * 2, 816)
        try? FileManager.default.removeItem(at: url)
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let (w, h) = size
        video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000],
        ])
        audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000])
        video.expectsMediaDataInRealTime = true
        audio.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
        ])
        var d = AudioStreamBasicDescription(mSampleRate: 44_100, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                                            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
        var f: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &d, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &f)
        format = f!
        writer.add(video)
        writer.add(audio)
        guard writer.startWriting() else { throw writer.error ?? VicError("The movie couldn’t be started.") }
        writer.startSession(atSourceTime: .zero)
    }

    func add(_ p: Picture, at now: UInt64) {
        lock.lock(); defer { lock.unlock() }
        if start == nil { start = now; pending.removeAll() }
        guard now >= start!, video.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool, let image = p.image else { return }
        var b: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b)
        guard let b else { return }
        CVPixelBufferLockBaseAddress(b, [])
        let (w, h) = size
        if let c = CGContext(data: CVPixelBufferGetBaseAddress(b), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b),
                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            c.interpolationQuality = .none
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        CVPixelBufferUnlockBaseAddress(b, [])
        adaptor.append(b, withPresentationTime: CMTime(value: CMTimeValue(now - start!), timescale: CMTimeScale(hz)))
    }

    func add(sound: UnsafeBufferPointer<Int16>) {
        lock.lock(); defer { lock.unlock() }
        guard start != nil else { return }
        pending += sound
        if pending.count >= 4096 { flush() }
    }

    private func flush() {
        guard !pending.isEmpty, audio.isReadyForMoreMediaData else { return }
        let bytes = pending.count * 2, frames = pending.count / 2
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
                                           dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard let block else { return }
        _ = pending.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) }
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: frames,
                                                             presentationTimeStamp: CMTime(value: written, timescale: 44_100), packetDescriptions: nil, sampleBufferOut: &sample)
        if let sample, audio.append(sample) { written += Int64(frames) }
        pending.removeAll(keepingCapacity: true)
    }

    func finish() async throws {
        lock.withLock {
            for _ in 0..<50 where !pending.isEmpty { flush(); if !pending.isEmpty { usleep(5000) } }
            video.markAsFinished()
            audio.markAsFinished()
        }
        guard start != nil else { writer.cancelWriting(); throw VicError("Nothing was recorded: the Vic was paused.") }
        await writer.finishWriting()
        if let e = writer.error { throw e }
    }
}
