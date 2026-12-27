import AVFoundation

/// Reads text chunk by chunk, fetching the next one while the current one plays.
@MainActor
final class CloudSpeaker {
    typealias Fetch = (CloudText.Chunk) async throws -> CloudAudio
    var onStart: () -> Void = {}
    var onFinish: (Error?) -> Void = { _ in }
    var play: (CloudAudio) async throws -> Void
    private let player = AudioPlayer()
    private var task: Task<Void, Never>?
    private var current: String?

    init(play: ((CloudAudio) async throws -> Void)? = nil) {
        let player = self.player
        self.play = play ?? { try await player.play($0) }
    }

    var isSpeaking: Bool { current != nil }

    /// Reading the same text again stops it, like the local voice.
    func toggle(_ text: String, _ chunks: [CloudText.Chunk], fetch: @escaping Fetch) {
        if current == text { return stop() }
        cancel()
        guard !chunks.isEmpty else { return onFinish(nil) }
        current = text
        onStart()
        task = Task { [weak self] in
            var failure: Error?
            do { try await self?.run(chunks, fetch) } catch { failure = error }
            guard let self, !Task.isCancelled else { return }
            self.current = nil
            self.onFinish(failure)
        }
    }

    func isReading(_ text: String) -> Bool { current == text }

    func stop() {
        guard current != nil else { return }
        cancel()
        onFinish(nil)
    }

    private func cancel() {
        task?.cancel()
        task = nil
        current = nil
        player.stop()
    }

    private func run(_ chunks: [CloudText.Chunk], _ fetch: @escaping Fetch) async throws {
        var next = Task { try await fetch(chunks[0]) }
        for i in chunks.indices {
            let pending = next
            let audio = try await withTaskCancellationHandler { try await pending.value } onCancel: { pending.cancel() }
            try Task.checkCancellation()
            if i + 1 < chunks.count { next = Task { try await fetch(chunks[i + 1]) } }
            do { try await play(audio); try Task.checkCancellation() } catch { next.cancel(); throw error }
        }
    }
}

@MainActor
final class AudioPlayer: NSObject, AVAudioPlayerDelegate {
    private var audio: AVAudioPlayer?
    private var done: CheckedContinuation<Void, Never>?
    private let samples = SamplePlayer()

    func play(_ sound: CloudAudio) async throws {
        switch sound {
        case .file(let data): try await play(data)
        case .samples(let stream): try await samples.play(stream)
        }
    }

    func play(_ data: Data) async throws {
        let a = try AVAudioPlayer(data: data)
        a.delegate = self
        audio = a
        guard a.play() else { throw CloudError(message: tr("无法播放声音", "Cannot play the sound", "音声を再生できません")) }
        await withCheckedContinuation { done = $0 }
    }

    func stop() {
        audio?.stop()
        samples.stop()
        finish()
    }

    private func finish() {
        audio = nil
        done?.resume()
        done = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in if self.audio === player { self.finish() } }
    }
}
