import Foundation

/// Keeps cloud audio in memory, so that reading the same text again sends no request and uses no quota.
/// The sound used longest ago goes first when space runs out, and everything goes after a while without use.
@MainActor
final class AudioCache {
    /// Everything that changes how a request sounds.
    struct Key: Hashable { var service: CloudService; var voice: String; var speed: Double; var chunk: CloudText.Chunk }
    private enum Sound {
        case file(Data), samples(Data)
        var data: Data { switch self { case .file(let d), .samples(let d): return d } }
    }

    private let limit: Int
    private let idle: TimeInterval
    private var sounds: [Key: Sound] = [:]
    private var order: [Key] = []  // the one used longest ago comes first
    private var release: Task<Void, Never>?
    private(set) var size = 0

    init(limit: Int = 50_000_000, idle: TimeInterval = 600) {
        self.limit = limit
        self.idle = idle
    }

    func contains(_ key: Key) -> Bool { sounds[key] != nil }

    /// Characters that will be billed. Saved sounds are free.
    func cost(of keys: [Key]) -> Int {
        keys.reduce(0) { $0 + (contains($1) ? 0 : $1.service.billableCharacters($1.chunk, speed: $1.speed)) }
    }

    /// The saved sound, or else the one from `fetch`, which is saved once all of it has arrived.
    func audio(_ key: Key, fetch: () async throws -> CloudAudio) async throws -> CloudAudio {
        if let sound = sounds[key] {
            touch(key)
            switch sound {
            case .file(let data): return .file(data)
            case .samples(let data): return .samples(Self.stream(data))
            }
        }
        switch try await fetch() {
        case .file(let data):
            save(.file(data), key)
            return .file(data)
        case .samples(let stream):
            return .samples(AsyncThrowingStream { out in
                let task = Task {
                    var all = Data()
                    do {
                        for try await data in stream {
                            all.append(data)
                            out.yield(data)
                        }
                        // A cancelled stream just ends, so what arrived may be incomplete.
                        if !Task.isCancelled { self.save(.samples(all), key) }
                        out.finish()
                    } catch { out.finish(throwing: error) }
                }
                out.onTermination = { _ in task.cancel() }
            })
        }
    }

    func clear() {
        release?.cancel()
        release = nil
        sounds = [:]
        order = []
        size = 0
    }

    private func save(_ sound: Sound, _ key: Key) {
        let count = sound.data.count
        guard count > 0, count <= limit else { return }
        size += count - (sounds[key]?.data.count ?? 0)
        sounds[key] = sound
        touch(key)
        while size > limit { size -= sounds.removeValue(forKey: order.removeFirst())!.data.count }
    }

    private func touch(_ key: Key) {
        order.removeAll { $0 == key }
        order.append(key)
        release?.cancel()
        release = Task { [weak self, idle] in
            try? await Task.sleep(nanoseconds: UInt64(idle * 1e9))
            if !Task.isCancelled { self?.clear() }
        }
    }

    /// One second of samples at a time.
    private static func stream(_ data: Data) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { out in
            for start in stride(from: 0, to: data.count, by: 48_000) {
                out.yield(data.subdata(in: start..<min(start + 48_000, data.count)))
            }
            out.finish()
        }
    }
}
