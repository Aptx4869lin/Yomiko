import AppKit
import XCTest
@testable import Yomiko

@MainActor
final class CacheTests: XCTestCase {
    private func key(_ text: String, voice: String = "v", speed: Double = 1, _ service: CloudService = .azure) -> AudioCache.Key {
        .init(service: service, voice: voice, speed: speed, chunk: .init(pieces: [.init(text: text, language: .chinese)]))
    }
    private func file(_ size: Int) -> CloudAudio { .file(Data(count: size)) }
    private func collect(_ sound: CloudAudio) async throws -> Data {
        switch sound {
        case .file(let d): return d
        case .samples(let stream):
            var out = Data()
            for try await d in stream { out.append(d) }
            return out
        }
    }

    func testSecondReadingSendsNothing() async throws {
        let cache = AudioCache()
        var fetched = 0
        for _ in 0..<2 {
            let data = try await collect(cache.audio(key("一")) { fetched += 1; return .file(Data([1, 2])) })
            XCTAssertEqual(data, Data([1, 2]))
        }
        XCTAssertEqual(fetched, 1)
        for other in [key("二"), key("一", voice: "w"), key("一", speed: 1.1), key("一", .speechify)] { XCTAssertFalse(cache.contains(other)) }
    }

    func testOnlyCompleteStreamsAreKept() async throws {
        let cache = AudioCache(), sent = Data((0..<100_000).map { UInt8($0 % 251) })
        func stream(_ error: Error?) -> CloudAudio {
            .samples(AsyncThrowingStream { out in
                out.yield(sent)
                out.finish(throwing: error)
            })
        }
        _ = try? await collect(cache.audio(key("坏")) { stream(CloudError(message: "x")) })
        XCTAssertFalse(cache.contains(key("坏")))

        // Reading stops while the sound is still arriving.
        let endless = AsyncThrowingStream<Data, Error> { $0.yield(sent) }
        let sound = try await cache.audio(key("停")) { .samples(endless) }
        let reader = Task { try await self.collect(sound) }
        try await Task.sleep(nanoseconds: 50_000_000)
        reader.cancel()
        _ = try? await reader.value
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertFalse(cache.contains(key("停")))

        let first = try await collect(cache.audio(key("好")) { stream(nil) })
        let second = try await collect(cache.audio(key("好")) { XCTFail("already saved"); return stream(nil) })
        XCTAssertEqual(first, sent)
        XCTAssertEqual(second, sent)
    }

    func testDropsTheSoundUsedLongestAgo() async throws {
        let cache = AudioCache(limit: 100)
        for t in ["一", "二", "一", "三"] { _ = try await cache.audio(key(t)) { file(40) } }
        XCTAssertEqual(["一", "二", "三"].map { cache.contains(key($0)) }, [true, false, true])
        XCTAssertEqual(cache.size, 80)
        _ = try await cache.audio(key("大")) { file(101) }
        XCTAssertFalse(cache.contains(key("大")))
        XCTAssertEqual(cache.size, 80)
    }

    func testReleasedAfterIdleTime() async throws {
        let cache = AudioCache(idle: 0.3)
        _ = try await cache.audio(key("一")) { file(40) }
        try await Task.sleep(nanoseconds: 200_000_000)
        _ = try await cache.audio(key("一")) { file(40) }  // using it starts the time again
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(cache.contains(key("一")))
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertFalse(cache.contains(key("一")))
        XCTAssertEqual(cache.size, 0)
    }

    func testCachedSoundsCostNothing() async throws {
        let cache = AudioCache()
        XCTAssertEqual(cache.cost(of: [key("你好"), key("一")]), 6)
        _ = try await cache.audio(key("你好")) { file(1) }
        XCTAssertEqual(cache.cost(of: [key("你好"), key("一")]), 2)
    }

    func testStartReadsTheSameTextAgain() async throws {
        var played = 0, finished = 0
        let s = CloudSpeaker(play: { _ in played += 1; try await Task.sleep(nanoseconds: 200_000_000) })
        s.onFinish = { _ in finished += 1 }
        for _ in 0..<2 {
            s.start("一", CloudText.chunks("一", oneVoice: false)) { _ in .file(Data()) }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(played, 2)
        XCTAssertEqual(finished, 0)
        s.stop()
    }

    func testWhatCountsAsSelecting() {
        let a = NSPoint(x: 10, y: 10), near = NSPoint(x: 12, y: 11), far = NSPoint(x: 60, y: 10)
        func may(_ b: NSPoint, _ clicks: Int = 1, shift: Bool = false) -> Bool {
            SelectionWatcher.maySelect(from: a, to: b, clicks: clicks, shift: shift)
        }
        XCTAssertFalse(may(near))
        XCTAssertTrue(may(far))
        XCTAssertTrue(may(near, 2))
        XCTAssertTrue(may(near, 3))
        XCTAssertTrue(may(near, shift: true))
        XCTAssertTrue(AppDelegate.readsUnasked("你好"))
        XCTAssertFalse(AppDelegate.readsUnasked(" \n—"))
        XCTAssertFalse(AppDelegate.readsUnasked(String(repeating: "字", count: 5001)))
    }
}
