import AudioToolbox
import Foundation

/// Plays 24 kHz 16-bit mono samples while they arrive.
@MainActor
final class SamplePlayer {
    private static let bytesPerSecond = 48_000
    /// Enough to ride out small delays on the network.
    private static let headStart = bytesPerSecond / 5
    private var queue: AudioQueueRef?
    private var run = 0  // tells a late callback that its queue is gone
    private var waiting = 0
    private var drained: CheckedContinuation<Void, Never>?

    func play(_ samples: AsyncThrowingStream<Data, Error>) async throws {
        stop()
        let mine = run
        defer { if run == mine { stop() } }
        var received = 0, started = false
        for try await data in samples {
            try Task.checkCancellation()
            guard run == mine else { return }
            try enqueue(data)
            received += data.count
            if !started, received >= Self.headStart { try start(); started = true }
        }
        try Task.checkCancellation()  // a cancelled stream just ends
        guard run == mine else { return }
        guard received > 0 else { throw Self.failure }
        // A buffer counts as played slightly before it is heard, so end with silence.
        try enqueue(Data(count: Self.bytesPerSecond / 5))
        if !started { try start() }
        if waiting > 0 { await withCheckedContinuation { drained = $0 } }
    }

    func stop() {
        run += 1
        waiting = 0
        if let queue { AudioQueueDispose(queue, true) }  // frees its buffers too
        queue = nil
        drained?.resume()
        drained = nil
    }

    private static var failure: CloudError { CloudError(message: tr("无法播放声音", "Cannot play the sound", "音声を再生できません")) }

    private func start() throws {
        guard let queue, AudioQueueStart(queue, nil) == noErr else { throw Self.failure }
    }

    private func enqueue(_ data: Data) throws {
        if queue == nil {
            var format = AudioStreamBasicDescription(
                mSampleRate: 24_000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
            let mine = run
            let status = AudioQueueNewOutputWithDispatchQueue(&queue, &format, 0, DispatchQueue(label: "Yomiko.samples")) { [weak self] _, _ in
                Task { @MainActor in self?.played(mine) }
            }
            guard status == noErr else { throw Self.failure }
        }
        var buffer: AudioQueueBufferRef?
        guard let queue, AudioQueueAllocateBuffer(queue, UInt32(data.count), &buffer) == noErr, let buffer else { throw Self.failure }
        data.withUnsafeBytes { buffer.pointee.mAudioData.copyMemory(from: $0.baseAddress!, byteCount: data.count) }
        buffer.pointee.mAudioDataByteSize = UInt32(data.count)
        guard AudioQueueEnqueueBuffer(queue, buffer, 0, nil) == noErr else { throw Self.failure }
        waiting += 1
    }

    private func played(_ from: Int) {
        guard from == run else { return }
        waiting -= 1
        guard waiting == 0 else { return }
        drained?.resume()
        drained = nil
    }
}
