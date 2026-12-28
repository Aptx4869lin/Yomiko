import AppKit
import SwiftUI
import XCTest
@testable import Yomiko

final class MockServer: URLProtocol {
    static var replies: [(Int, Data)] = []
    static var requests: [URLRequest] = []
    static var bodies: [String] = []
    static var error: URLError?

    static func session() -> URLSession {
        (replies, requests, bodies, error) = ([], [], [], nil)
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [MockServer.self]
        return URLSession(configuration: c)
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        if let s = request.httpBodyStream {
            s.open()
            var d = Data(), buffer = [UInt8](repeating: 0, count: 4096)
            while case let n = s.read(&buffer, maxLength: 4096), n > 0 { d.append(contentsOf: buffer[..<n]) }
            Self.bodies.append(String(decoding: d, as: UTF8.self))
        }
        if let e = Self.error { client?.urlProtocol(self, didFailWithError: e); return }
        let (code, data) = Self.replies.removeFirst()
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class CloudTextTests: XCTestCase {
    func testKeepsMixedChineseTogether() {
        XCTAssertEqual(CloudText.pieces("我在 Mac 上用 Kokoro。OK. 很好！"), [.init(text: "我在 Mac 上用 Kokoro。OK. 很好！", language: .chinese)])
    }
    func testSwitchesLanguage() {
        let p = CloudText.pieces("你好。This is a fairly long English sentence in the middle. これはテストです。")
        XCTAssertEqual(p.map(\.language), [.chinese, .english, .japanese])
        XCTAssertEqual(CloudText.pieces("你好。This is a fairly long English sentence in the middle.").map(\.language), [.chinese, .english])
    }
    func testLanguageOfEachSentence() throws {
        struct Case: Decodable { var text: String; var languages: String }
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../language_cases.json")
        let code: [Language: Character] = [.chinese: "z", .english: "a", .japanese: "j"]
        for c in try JSONDecoder().decode([Case].self, from: Data(contentsOf: file)) {
            let merged = c.languages.reduce(into: "") { if $0.last != $1 { $0.append($1) } }
            let found = CloudText.pieces(c.text).reduce(into: "") { if $0.last != code[$1.language]! { $0.append(code[$1.language]!) } }
            XCTAssertEqual(found, merged, c.text)
        }
    }
    func testLimitsAndCompleteness() {
        let text = String(repeating: "这是一个用来测试分段的句子，长度适中。", count: 200)
        let p = CloudText.pieces(text)
        XCTAssertEqual(p.map(\.text).joined(), text)
        XCTAssertLessThanOrEqual(p[0].text.count, 120)
        XCTAssertLessThanOrEqual(p.map(\.text.count).max()!, 500)
        XCTAssertEqual(CloudText.pieces(String(repeating: "字", count: 1300)).map(\.text.count).reduce(0, +), 1300)
    }
    func testNothingToRead() { XCTAssertEqual(CloudText.pieces(" \n https://example.com/a 。。"), []) }
}

private func plain(_ text: String) -> CloudText.Chunk { .init(pieces: [.init(text: text, language: .chinese)]) }

final class AzureTests: XCTestCase {
    override func setUp() { InterfaceLanguage.current = .zh }

    func testBillableCharacters() {
        XCTAssertEqual(AzureSpeech.billableCharacters(plain("你好, a"), speed: 1), 7)
        XCTAssertEqual(AzureSpeech.billableCharacters(plain("これは漢字"), speed: 1), 7)
        XCTAssertEqual(AzureSpeech.billableCharacters(plain("a"), speed: 1.25), 1 + "<prosody rate='1.25'></prosody>".count)
    }
    func testRequest() async throws {
        let api = AzureSpeech(key: "k", region: "japaneast", session: MockServer.session())
        MockServer.replies = [(200, Data("mp3".utf8))]
        let audio = try await api.synthesize(plain("a < b & 'c'\u{1}"), voice: "zh-CN-XiaoxiaoNeural", speed: 1.5)
        XCTAssertEqual(audio, Data("mp3".utf8))
        let r = MockServer.requests[0]
        XCTAssertEqual(r.url?.absoluteString, "https://japaneast.tts.speech.microsoft.com/cognitiveservices/v1")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Ocp-Apim-Subscription-Key"), "k")
        XCTAssertNoThrow(try XMLDocument(xmlString: MockServer.bodies[0]))
        XCTAssertTrue(MockServer.bodies[0].contains("<prosody rate='1.5'>a &lt; b &amp; &apos;c&apos;</prosody>"))
    }
    func testOneVoiceForMixedText() throws {
        let c = CloudText.chunks("冬日午后的慢时光 / 冬の午後 / A Slow Winter Afternoon", oneVoice: true)
        XCTAssertEqual(c.count, 1)
        let xml = AzureSpeech.ssml(c[0], voice: "zh-CN-XiaoxiaoMultilingualNeural", speed: 1.25)
        XCTAssertNoThrow(try XMLDocument(xmlString: xml))
        XCTAssertTrue(xml.contains("<lang xml:lang='zh-CN'><prosody rate='1.25'>冬日午后的慢时光</prosody></lang>"
            + "<lang xml:lang='ja-JP'><prosody rate='1.25'>冬の午後</prosody></lang>"
            + "<lang xml:lang='en-US'><prosody rate='1.25'>A Slow Winter Afternoon</prosody></lang>"), xml)
        // Billed: everything inside <voice>, with each of the 11 Chinese characters and kanji counted twice.
        let inside = xml.components(separatedBy: "Neural'>")[1].replacingOccurrences(of: "</voice></speak>", with: "")
        XCTAssertEqual(AzureSpeech.billableCharacters(c[0], speed: 1.25), inside.count + 11)

        // One language needs no tags, and long text is still divided.
        XCTAssertEqual(CloudText.chunks("你好，这是中文。", oneVoice: true), [plain("你好，这是中文。")])
        let long = CloudText.chunks(String(repeating: "这是中文。これは日本語です。", count: 100), oneVoice: true)
        XCTAssertLessThanOrEqual(long[0].pieces.map(\.text.count).reduce(0, +), 120)
        XCTAssertLessThanOrEqual(long.map { $0.pieces.map(\.text.count).reduce(0, +) }.max()!, 500)
        XCTAssertEqual(long.flatMap(\.pieces).map(\.text).joined(), String(repeating: "这是中文。これは日本語です。", count: 100))
    }
    func testMultilingualVoiceNames() {
        let v = CloudVoice(name: "zh-CN-XiaoxiaoMultilingualNeural", label: "晓晓 多语言 XiaoxiaoMultilingual", locale: "zh-CN", gender: "Female")
        XCTAssertTrue(v.isMultilingual)
        XCTAssertEqual(v.withoutMultilingual.title, "晓晓 Xiaoxiao（女）")
        XCTAssertEqual(CloudVoice(name: "en-US-AvaMultilingualNeural", label: "Ava Multilingual AvaMultilingual", locale: "en-US").withoutMultilingual.label, "Ava")
        XCTAssertFalse(CloudVoice(name: "en-US-NovaTurboMultilingualNeural", label: "Nova", locale: "en-US").isMultilingual)
    }
    func testErrorsAreExplained() async {
        func message(_ replies: [(Int, Data)], _ e: URLError? = nil, region: String = "eastus") async -> String {
            let api = AzureSpeech(key: "k", region: region, session: MockServer.session(), retryDelays: [0, 0])
            MockServer.replies = replies
            MockServer.error = e
            do { _ = try await api.synthesize(plain("a"), voice: "en-US-JennyNeural", speed: 1); return "" } catch { return error.localizedDescription }
        }
        let bad = await message([(401, Data())]), offline = await message([], URLError(.notConnectedToInternet))
        let busy = await message([(429, Data()), (429, Data()), (429, Data())]), recovered = await message([(429, Data()), (200, Data([1]))])
        let host = await message([], region: "evil.example/")
        XCTAssertEqual(bad, "密钥不对，或者区域选错了")
        XCTAssertEqual(offline, "连不上 Azure，请检查网络")
        XCTAssertEqual(busy, "请求太频繁，或者本月免费额度已用完")
        XCTAssertEqual(recovered, "")
        XCTAssertEqual(host, "区域不对，请重新选择")
        XCTAssertTrue(MockServer.requests.isEmpty)
    }
    func testVoicesLeaveOutHDAndOtherLocales() async throws {
        let api = AzureSpeech(key: "k", region: "eastus", session: MockServer.session())
        MockServer.replies = [(200, Data("""
            [{"ShortName":"zh-CN-XiaoxiaoNeural","Locale":"zh-CN","VoiceType":"Neural","LocalName":"晓晓","Gender":"Female"},
             {"ShortName":"en-US-Ava:DragonHDLatestNeural","Locale":"en-US","VoiceType":"NeuralHD","LocalName":"Ava","Gender":"Female"},
             {"ShortName":"fr-FR-DeniseNeural","Locale":"fr-FR","VoiceType":"Neural","LocalName":"Denise","Gender":"Female"}]
            """.utf8))]
        let v = try await api.voices()
        XCTAssertEqual(v, [CloudVoice(name: "zh-CN-XiaoxiaoNeural", label: "晓晓 Xiaoxiao", locale: "zh-CN", gender: "Female")])
        XCTAssertEqual(v[0].title, "晓晓 Xiaoxiao（女）")
    }
}

final class UsageTests: XCTestCase {
    func testCountsPersistsAndResetsMonthly() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var now = ISO8601DateFormatter().date(from: "2026-12-31T23:00:00Z")!
        let u = Usage(url: url, now: { now })
        u.add(470_000, to: "azure")
        XCTAssertFalse(u.wouldExceed(5_000, service: "azure", limit: 500_000))
        XCTAssertTrue(u.wouldExceed(5_001, service: "azure", limit: 500_000))
        u["azure"].allowOver = true
        XCTAssertFalse(u.wouldExceed(99_999, service: "azure", limit: 500_000))
        XCTAssertEqual(Usage(url: url, now: { now })["azure"].used, 470_000)
        now += 7200
        XCTAssertEqual(u["azure"], .init(month: "2027-01", used: 0))
    }
    func testShortNumbers() {
        defer { InterfaceLanguage.current = .zh }
        InterfaceLanguage.current = .en
        XCTAssertEqual([0, 999, 1_000, 6_049, 82_500, 500_000, 999_999, 1_500_000, 2_000_000_000].map(Usage.short),
                       ["0", "999", "1K", "6K", "82.5K", "500K", "1M", "1.5M", "2B"])
        InterfaceLanguage.current = .ja
        XCTAssertEqual(Usage.short(82_000), "82K")
        InterfaceLanguage.current = .zh
        XCTAssertEqual([0, 9_999, 82_000, 500_000].map(Usage.short), ["0", "10K", "82K", "500K"])
    }
    @MainActor
    func testRejectedRequestsAreNotCounted() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let u = Usage(url: url)
        _ = try? await AppDelegate.metered(4, u, .azure) { throw CloudError(message: "x") }
        XCTAssertEqual(u["azure"].used, 0)
        _ = try? await AppDelegate.metered(4, u, .azure) { throw CancellationError() }
        XCTAssertEqual(u["azure"].used, 4)
    }
}

@MainActor
final class CloudSpeakerTests: XCTestCase {
    func testPlaysInOrderAndReportsEnd() async {
        var played: [String] = []
        let s = CloudSpeaker(play: { played.append(fileText($0)) })
        let done = expectation(description: "done")
        s.onFinish = { XCTAssertNil($0); done.fulfill() }
        let text = String(repeating: "一二三四五六七八九。", count: 150)
        s.start(text, CloudText.chunks(text, oneVoice: false)) { .file(Data($0.pieces[0].text.utf8)) }
        await fulfillment(of: [done], timeout: 5)
        XCTAssertEqual(played.joined(), text)
        XCTAssertGreaterThan(played.count, 2)
        XCTAssertFalse(s.isSpeaking)
    }
    func testOtherTextReplacesAndStopEnds() async throws {
        var played: [String] = [], finished = 0
        let s = CloudSpeaker(play: { played.append(fileText($0)); try await Task.sleep(nanoseconds: 300_000_000) })
        s.onFinish = { _ in finished += 1 }
        s.start("第一段", CloudText.chunks("第一段", oneVoice: false)) { .file(Data($0.pieces[0].text.utf8)) }
        try await Task.sleep(nanoseconds: 50_000_000)
        s.start("第二段", CloudText.chunks("第二段", oneVoice: false)) { .file(Data($0.pieces[0].text.utf8)) }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(finished, 0)
        s.stop()
        XCTAssertEqual(finished, 1)
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(played, ["第一段", "第二段"])
        XCTAssertEqual(finished, 1)
    }
    func testFailureIsReported() async {
        let s = CloudSpeaker(play: { _ in })
        let done = expectation(description: "done")
        s.onFinish = { XCTAssertEqual($0 as? CloudError, CloudError(message: "x")); done.fulfill() }
        s.start("你好", CloudText.chunks("你好", oneVoice: false)) { _ in throw CloudError(message: "x") }
        await fulfillment(of: [done], timeout: 5)
    }
    func testRealPlayerStopsWithoutHanging() async throws {
        // 5 s of silence as WAV
        var wav = Data("RIFF".utf8)
        func le32(_ n: UInt32) { withUnsafeBytes(of: n.littleEndian) { wav.append(contentsOf: $0) } }
        func le16(_ n: UInt16) { withUnsafeBytes(of: n.littleEndian) { wav.append(contentsOf: $0) } }
        le32(36 + 80000); wav.append(Data("WAVEfmt ".utf8)); le32(16); le16(1); le16(1); le32(8000); le32(16000); le16(2); le16(16)
        wav.append(Data("data".utf8)); le32(80000); wav.append(Data(count: 80000))
        let p = AudioPlayer()
        let t = Task { try? await p.play(wav) }
        try await Task.sleep(nanoseconds: 200_000_000)
        let stopped = Date()  // opening the audio device can take seconds, so time only the stop
        p.stop()
        _ = await t.value
        XCTAssertLessThan(Date().timeIntervalSince(stopped), 1)
    }
    func testRenderForReview() throws {
        guard let out = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("set RENDER_DIR to render") }
        for (i, f) in [0.0, 0.08, 0.5, 0.85, 0.97].enumerated() {
            let img = NSImage.ring(f, size: 64)
            let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/ring\(i).png"))
        }
        let nop: (CloudService, String, String) async throws -> Void = { _, _, _ in }
        defer { InterfaceLanguage.current = .zh }
        for language in InterfaceLanguage.allCases {
            InterfaceLanguage.current = language
            let rows = [(41_000, tr("平时", "Normal", "通常")), (410_000, tr("超过 80%", "Over 80%", "80% 超")), (480_000, tr("超过 95%", "Over 95%", "95% 超"))]
            let picture = VStack(alignment: .leading, spacing: 12) {
                ForEach(rows, id: \.0) { used, label in
                    HStack(spacing: 8) {
                        Image(nsImage: .ring(Double(used) / 500_000))
                        Text(tr("本月用量", "This Month:", "今月の使用量"))
                        Text(String(format: "%.1f%%", Double(used) / 5_000))
                        Spacer()
                        Text(label).foregroundColor(.gray)
                    }
                }
            }
            .font(.system(size: 14)).foregroundColor(.black).padding(18).frame(width: 380)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(white: 0.82)))
            .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: picture)
            renderer.scale = 2
            try NSBitmapImageRep(data: renderer.nsImage!.tiffRepresentation!)!.representation(using: .png, properties: [:])!
                .write(to: URL(fileURLWithPath: "\(out)/usage-\(language).png"))
            for service in CloudService.allCases { for (i, status) in [CloudSettingsModel.Status.none, .ok(tr("连接成功", "It works", "接続できました")), .failed(tr("密钥不对，或者区域选错了", "The key or the region is wrong", "キーまたはリージョンが正しくありません"))].enumerated() {
                let m = CloudSettingsModel(service: service, region: "japaneast", localInstalled: i > 0, saved: { _ in .init(hasKey: i > 0) }, test: nop, save: { _, _, _, _ in }, remove: { _ in })
                m.status = status
                if i == 2 { m.paid = true; m.limit = "2M" }
                let w = RetinaWindow(contentViewController: NSHostingController(rootView: CloudSettingsView(model: m)))
                w.appearance = NSAppearance(named: .aqua)
                w.setContentSize(w.contentView!.fittingSize)
                w.layoutIfNeeded()
                let v = w.contentView!, rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                v.cacheDisplay(in: v.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/window-\(service)-\(language)\(i).png"))
            } }
        }
    }
}

private func fileText(_ sound: CloudAudio) -> String {
    if case .file(let d) = sound { return String(decoding: d, as: UTF8.self) } else { return "samples" }
}

final class SpeechifyTests: XCTestCase {
    override func setUp() { InterfaceLanguage.current = .zh }

    private func collect(_ sound: CloudAudio) async throws -> [Data] {
        guard case .samples(let stream) = sound else { throw CloudError(message: "not samples") }
        var out: [Data] = []
        for try await d in stream { out.append(d) }
        return out
    }
    func testRequestAndSamples() async throws {
        let api = SpeechifySpeech(key: "k", session: MockServer.session())
        MockServer.replies = [(200, Data(repeating: 7, count: 10_001))]
        let pieces = try await collect(api.synthesize(plain("a < b & 你好\u{1}"), voice: "tinglan", speed: 1.25))
        XCTAssertEqual(pieces.map(\.count), [4800, 4800, 400])  // whole samples only
        let r = MockServer.requests[0]
        XCTAssertEqual(r.url?.absoluteString, "https://api.speechify.ai/v1/audio/stream")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer k")
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: Data(MockServer.bodies[0].utf8)), [
            "input": "<speak><prosody rate=\"+25%\">a &lt; b &amp; 你好</prosody></speak>",
            "voice_id": "tinglan", "model": "simba-3.5", "output_format": "pcm_24000"])
        XCTAssertEqual(SpeechifySpeech.ssml(plain("你好"), speed: 1), "<speak>你好</speak>")
        XCTAssertTrue(SpeechifySpeech.ssml(plain("你好"), speed: 0.9).contains("rate=\"-10%\""))
        XCTAssertEqual(SpeechifySpeech.billableCharacters(plain("你好, a")), 5)
    }
    func testErrorsAreExplained() async {
        func message(_ codes: [Int], _ e: URLError? = nil) async -> String {
            let api = SpeechifySpeech(key: "k", session: MockServer.session(), retryDelays: [0, 0])
            MockServer.replies = codes.map { ($0, Data([1, 2])) }
            MockServer.error = e
            do { _ = try await collect(api.synthesize(plain("a"), voice: "v", speed: 1)); return "" } catch { return error.localizedDescription }
        }
        let bad = await message([401]), empty = await message([402]), offline = await message([], URLError(.notConnectedToInternet))
        let busy = await message([429, 429, 429]), recovered = await message([429, 200])
        XCTAssertEqual(bad, "Speechify 密钥不对，或者没有权限")
        XCTAssertEqual(empty, "Speechify 的额度已用完")
        XCTAssertEqual(offline, "连不上 Speechify，请检查网络")
        XCTAssertEqual(busy, "请求太频繁，请稍后再试")
        XCTAssertEqual(recovered, "")
    }
    func testVoicesAreRecommendedOnesAndOwn() async throws {
        let api = SpeechifySpeech(key: "k", session: MockServer.session())
        func entry(_ id: String, _ type: String, _ rank: String) -> String {
            #"{"id":"\#(id)","display_name":"\#(id.uppercased())","gender":"female","locale":"zh-CN","type":"\#(type)","staff_pick_rank":\#(rank)}"#
        }
        let first = #"{"voices":[\#(entry("b", "shared", "2")),\#(entry("x", "shared", "null"))],"next_cursor":"n","has_more":true}"#
        let second = #"{"voices":[\#(entry("a", "shared", "1")),\#(entry("me", "personal", "null"))],"next_cursor":null,"has_more":false}"#
        let none = #"{"voices":[],"next_cursor":null,"has_more":false}"#
        MockServer.replies = [first, second, none, none].map { (200, Data($0.utf8)) }
        let v = try await api.voices()
        XCTAssertEqual(v.map(\.name), ["a", "b", "me"])
        XCTAssertEqual(v[0].title, "A（女）")
        XCTAssertTrue(MockServer.requests[1].url!.query!.contains("cursor=n"))
    }
    @MainActor
    func testSamplesPlayAndStop() async throws {
        func silence(_ seconds: Int, open: Bool) -> AsyncThrowingStream<Data, Error> {
            AsyncThrowingStream { c in
                for _ in 0..<(seconds * 10) { c.yield(Data(count: SpeechifySpeech.pieceSize)) }
                if !open { c.finish() }
            }
        }
        let p = AudioPlayer()
        try await p.play(.samples(silence(1, open: false)))  // returns once everything has been played
        for open in [false, true] {  // while playing, and while still receiving
            let t = Task { try await p.play(.samples(silence(5, open: open))) }
            try await Task.sleep(nanoseconds: 200_000_000)
            let stopped = Date()
            t.cancel()
            p.stop()
            _ = await t.result
            XCTAssertLessThan(Date().timeIntervalSince(stopped), 1)
        }
        let nothing = AsyncThrowingStream<Data, Error> { $0.finish() }
        do { try await p.play(.samples(nothing)); XCTFail("no sound is an error") } catch { XCTAssertTrue(error is CloudError) }
    }
}

/// Draws at 2x whatever the current screen is, so that the pictures in docs/ stay sharp.
private final class RetinaWindow: NSWindow {
    override var backingScaleFactor: CGFloat { 2 }
}

@MainActor
final class PlanTests: XCTestCase {
    func testLimitIsRead() {
        XCTAssertEqual(["", " ", "0", "2M", "1.5m", "500 K", "2,000,000", "２００万", "1B"].map(Usage.parse),
                       [0, 0, 0, 2_000_000, 1_500_000, 500_000, 2_000_000, 2_000_000, 1_000_000_000])
        for bad in ["abc", "-1", "2MM", "K", "1e9", "1.2.3", "99999B"] { XCTAssertNil(Usage.parse(bad), bad) }
        XCTAssertEqual([0, 2_000_000, 1_234_567].map(CloudSettingsModel.text), ["", "2M", "1234567"])
    }
    func testPlanIsSaved() async throws {
        var saved: [Int?] = []
        let m = CloudSettingsModel(service: .azure, region: "japaneast", saved: { _ in .init(hasKey: true) }, test: { _, _, _ in }, save: { saved.append($3) }, remove: { _ in })
        func wait() async throws { while case .working = m.status { try await Task.sleep(nanoseconds: 5_000_000) } }
        m.limit = "abc"; m.saveAndUse(); try await wait()          // ignored while the plan is free
        m.paid = true; m.saveAndUse(); try await wait()            // refused
        if case .failed = m.status {} else { XCTFail("a wrong limit must be refused") }
        m.limit = "2M"; m.saveAndUse(); try await wait()
        m.limit = ""; m.saveAndUse(); try await wait()
        XCTAssertEqual(saved, [nil, 2_000_000, 0])
    }
}

@MainActor
final class MenuTests: XCTestCase {
    func testMenuFollowsTheSource() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        setenv("YOMIKO_HOME", home.path, 1)
        // Stop here rather than touch the settings of an installed copy.
        guard Paths.home.path == home.path else { return XCTFail("Paths.home was read before the test set it") }

        _ = NSApplication.shared  // creates NSApp, which the menu code uses
        let app = AppDelegate(), menu = NSMenu()
        func titles() -> [String] { app.menuNeedsUpdate(menu); return menu.items.map(\.title) }
        app.state = .idle
        app.settings.set("language", "zh")
        app.hotKeyOK = true
        func deep(_ m: NSMenu) -> [NSMenuItem] { m.items.flatMap { [$0] + ($0.submenu.map(deep) ?? []) } }
        func has(_ title: String) -> Bool { _ = titles(); return deep(menu).contains { $0.title == title } }
        XCTAssertFalse(titles().contains { $0.hasPrefix("本月用量") })

        // Nothing is installed in this empty folder: offer the set-up window instead of showing an error.
        app.startSelectedSource()
        defer { app.cloudWindow?.close() }
        guard case .needsVoice = app.state else { return XCTFail("no voice is not an error") }
        XCTAssertEqual(app.cloudWindow?.isVisible, true)
        XCTAssertEqual(titles().filter { !$0.isEmpty && !$0.contains("辅助功能") },
                       ["还没有可用的语音", "设置云端语音…", "语音来源：未设置", "语速：1.0×", "选中就读", "设置 (Settings)", "退出"])
        app.use(source: "azure")  // what saving a key does
        XCTAssertEqual(titles().first, "就绪：选中文字后按 ⌥R")
        app.settings.set("source", "local")

        XCTAssertTrue(has("更改快捷键（⌥R）…"))
        app.settings.set("hotKey", HotKey(code: 1, mods: 2048, name: "⌥S").json)
        XCTAssertTrue(has("更改快捷键（⌥S）…"))

        app.settings.set("source", "azure")
        app.usage.add(82_000, to: "azure")
        XCTAssertTrue(titles().contains("本月用量　16.4%"))
        XCTAssertTrue(has("已用 82K / 500K 字符"))
        app.setPlan(limit: 2_000_000, for: .azure)
        XCTAssertTrue(titles().contains("本月用量　4.1%"))
        XCTAssertTrue(has("已用 82K / 2M 字符"))
        app.usage["azure"].allowOver = true
        app.setPlan(limit: 0, for: .azure)
        XCTAssertFalse(app.usage["azure"].allowOver)
        XCTAssertTrue(titles().contains("本月用量　82K"))
        XCTAssertTrue(has("已用 82K 字符"))
        app.setPlan(limit: nil, for: .azure)
        XCTAssertEqual(app.limit(.azure), 500_000)
        XCTAssertNotNil(menu.items.first { $0.title.hasPrefix("本月用量") }?.image)

        let main = titles().filter { !$0.isEmpty && !$0.contains("辅助功能") }  // shown only while the permission is missing
        XCTAssertEqual(main, ["就绪：选中文字后按 ⌥S", "本月用量　16.4%", "语音来源：微软 Azure", "音色：按语言", "语速：1.0×", "选中就读", "设置 (Settings)", "退出"])
        XCTAssertEqual(menu.items.first { $0.title == "设置 (Settings)" }?.submenu?.items.map(\.title),
                       ["更改快捷键（⌥S）…", "界面语言 (Language)"])
        XCTAssertEqual(menu.items.first { $0.title == "选中就读" }?.state, .off)
        app.settings.set("readOnSelect", true)
        XCTAssertEqual(titles().first, "就绪：选中文字就会朗读")
        XCTAssertEqual(menu.items.first { $0.title == "选中就读" }?.state, .on)
        XCTAssertEqual(menu.items.first { $0.title.hasPrefix("语音来源") }?.submenu?.items.map(\.title), ["本地 Kokoro", "微软 Azure", "Speechify", "", "设置云端语音…"])
        XCTAssertEqual(menu.items.first { $0.title.hasPrefix("音色") }?.submenu?.items.map(\.title), ["中文音色", "英语音色", "日语音色", "", "多语言音色"])
        XCTAssertTrue(has("提醒：日语效果不理想"))
        XCTAssertNil(app.azureSingleVoice)  // off unless chosen

        XCTAssertTrue(has("音色：按语言"))
        let one = deep(menu).first { $0.representedObject as? String == "zh-CN-XiaoxiaoMultilingualNeural" }!
        app.pickSingleVoice(one)
        XCTAssertTrue(has("音色：Xiaoxiao"))
        XCTAssertEqual(deep(menu).first { $0.title == "中文音色" }?.isEnabled, false)
        one.representedObject = ""
        app.pickSingleVoice(one)
        XCTAssertNil(app.azureSingleVoice)
        XCTAssertTrue(has("音色：按语言"))

        let voice = NSMenuItem()
        voice.representedObject = ["azure", "chinese", "zh-CN-YunxiNeural"]
        app.pickCloudVoice(voice)
        XCTAssertEqual(Settings().raw["azureVoices"] as? [String: String], ["chinese": "zh-CN-YunxiNeural"])
        XCTAssertEqual(app.cloudVoice(.chinese, .azure), "zh-CN-YunxiNeural")
        XCTAssertEqual(app.cloudVoice(.english, .azure), "en-US-JennyNeural")

        func allTitles(_ m: NSMenu) -> [String] { m.items.flatMap { [$0.title] + ($0.submenu.map(allTitles) ?? []) } }
        for (code, quit) in [("en", "Quit"), ("ja", "終了")] {
            let choice = NSMenuItem()
            choice.representedObject = code
            app.pickLanguage(choice)
            XCTAssertEqual(titles().last, quit)
            for source in ["azure", "speechify", "local"] {
                app.settings.set("source", source)
                for state in [AppDelegate.State.loading, .idle, .speaking, .needsVoice, .failed("x")] {
                    app.state = state
                    _ = titles()
                    let all = allTitles(menu).filter { $0 != "中文" && $0 != "日本語" }
                    if code == "en" { XCTAssertEqual(all.filter { $0.unicodeScalars.contains { $0.properties.isIdeographic || CloudText.isKana($0) } }, []) }
                }
            }
        }
        InterfaceLanguage.current = .zh

        // Speechify keeps its own voices, limit and count.
        app.settings.set("language", "zh")
        app.state = .idle
        app.use(source: "speechify")
        XCTAssertEqual(app.service, .speechify)
        app.usage.add(33_300, to: "speechify")
        XCTAssertTrue(titles().contains("本月用量　10.0%"))
        XCTAssertTrue(titles().contains("语音来源：Speechify"))
        XCTAssertTrue(has("每个汉字按 1 个字符计算"))
        XCTAssertEqual(menu.items.first { $0.title == "音色" }?.submenu?.items.map(\.title), ["中文音色", "英语音色", "日语音色"])
        voice.representedObject = ["speechify", "chinese", "xubai"]
        app.pickCloudVoice(voice)
        XCTAssertEqual(app.cloudVoice(.chinese, .speechify), "xubai")
        XCTAssertEqual(app.cloudVoice(.chinese, .azure), "zh-CN-YunxiNeural")
        app.setPlan(limit: 2_000_000, for: .speechify)
        XCTAssertEqual(app.limit(.azure), 500_000)
        XCTAssertEqual(app.usage["azure"].used, 82_000)
    }

    func testSwitchingServiceClearsTheTypedKey() {
        let m = CloudSettingsModel(service: .azure, region: "japaneast", saved: { .init(hasKey: $0 == .azure, paid: $0 == .azure, limit: 2_000_000) },
                                   test: { _, _, _ in }, save: { _, _, _, _ in }, remove: { _ in })
        m.key = "azure-key"
        m.select(.speechify)
        XCTAssertEqual(m.key, "")
        XCTAssertFalse(m.hasSavedKey || m.paid || m.canSubmit)
    }

    func testSystemLanguage() {
        XCTAssertEqual(InterfaceLanguage.match(["zh-Hans-JP"]), .zh)
        XCTAssertEqual(InterfaceLanguage.match(["ja-JP", "en-US"]), .ja)
        XCTAssertEqual(InterfaceLanguage.match(["fr-FR", "ja-JP"]), .ja)
        XCTAssertEqual(InterfaceLanguage.match(["fr-FR"]), .en)
    }

    func testKeychainRoundTrip() {
        let account = "test-" + UUID().uuidString
        defer { Keychain.delete(account) }
        XCTAssertFalse(Keychain.exists(account))
        XCTAssertTrue(Keychain.save("one", account))
        XCTAssertTrue(Keychain.save("two", account))
        XCTAssertEqual(Keychain.read(account), "two")
        Keychain.delete(account)
        XCTAssertNil(Keychain.read(account))
    }
}
