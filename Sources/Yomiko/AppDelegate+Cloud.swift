import AppKit
import SwiftUI

/// Everything about the cloud voice: switching, reading, quota and its menu items.
extension AppDelegate {
    /// The cloud service in use, or nil for the local voice.
    var service: CloudService? { (settings.raw["source"] as? String).flatMap(CloudService.init) }
    var usesCloud: Bool { service != nil }

    /// A limit other than the free one also means a paid plan, for settings edited by hand.
    func isPaid(_ s: CloudService) -> Bool {
        settings.raw["\(s.rawValue)Paid"] as? Bool ?? (ownLimit(s).map { $0 != s.freeCharacters } ?? false)
    }
    private func ownLimit(_ s: CloudService) -> Int? { (settings.raw["\(s.rawValue)MonthlyLimit"] as? NSNumber)?.intValue }
    /// Characters per month; 0 means no limit.
    func limit(_ s: CloudService) -> Int { isPaid(s) ? max(0, ownLimit(s) ?? 0) : s.freeCharacters }

    /// `newLimit` is nil for the free plan.
    func setPlan(limit newLimit: Int?, for s: CloudService) {
        let before = limit(s)
        settings.set("\(s.rawValue)Paid", newLimit != nil)
        if let newLimit { settings.set("\(s.rawValue)MonthlyLimit", newLimit) }
        if limit(s) != before { usage[s.rawValue].allowOver = false }  // ask again at the new limit
    }

    var azureRegion: String { settings.raw["azureRegion"] as? String ?? "japaneast" }
    var speed: Double { (settings.raw["speed"] as? NSNumber)?.doubleValue ?? 1 }

    func cloudVoice(_ l: Language, _ s: CloudService) -> String {
        (settings.raw["\(s.rawValue)Voices"] as? [String: String])?[l.rawValue] ?? s.defaultVoices[l]!
    }

    /// One multilingual voice for everything, or nil for a voice per language.
    var azureSingleVoice: String? {
        (settings.raw["azureSingleVoice"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    func setUpCloud() {
        cloud.onStart = { [weak self] in self?.state = .speaking }
        cloud.onFinish = { [weak self] error in
            guard let self, self.usesCloud else { return }
            if let error { self.fail(error.localizedDescription) } else { self.state = .idle }
        }
    }

    func use(source: String) {
        stop()
        settings = Settings()
        settings.set("source", source)
        if usesCloud {
            voice.shutdown()
            state = .idle
        } else {
            voice.shutdown()
            startVoice()
        }
    }

    @objc func pickSource(_ i: NSMenuItem) {
        guard let s = i.representedObject as? String else { return }
        if s == "local" && !Paths.isBackendInstalled { return explainLocalVoice() }
        if case .needsVoice = state {} else if s == (service?.rawValue ?? "local") { return }
        if let cloud = CloudService(rawValue: s), !Keychain.exists(s) { return showCloudSettings(for: cloud) }
        use(source: s)
    }

    private func explainLocalVoice() {
        let a = NSAlert()
        a.messageText = tr("本地语音还没安装", "The local voice is not installed", "ローカル音声はまだインストールされていません")
        a.informativeText = tr("本地语音需要另外安装，约占 3 GB 磁盘空间。请从 github.com/Aptx4869lin/Yomiko 下载源代码，在终端里进入它的文件夹，运行 make setup。装好后再选一次「本地 Kokoro」。",
                               "The local voice is installed separately and takes about 3 GB of disk space. Download the source code from github.com/Aptx4869lin/Yomiko, go to its folder in Terminal and run make setup. Then choose Local Kokoro again.",
                               "ローカル音声は別途インストールが必要です（約 3 GB）。github.com/Aptx4869lin/Yomiko からソースコードをダウンロードし、ターミナルでそのフォルダに移動して make setup を実行してください。完了後、もう一度「ローカル Kokoro」を選んでください。")
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    // MARK: - Reading

    /// Reads the key from the keychain once and then remembers it.
    private func savedKey(_ s: CloudService) -> String? {
        if cloudKeys[s] == nil { cloudKeys[s] = Keychain.read(s.rawValue) }
        return cloudKeys[s]
    }

    private func cloudVoice(for chunk: CloudText.Chunk, _ s: CloudService) -> String {
        (s == .azure ? azureSingleVoice : nil) ?? cloudVoice(chunk.pieces[0].language, s)
    }

    private func synthesizer(_ s: CloudService, key: String, region: String) -> (AudioCache.Key) async throws -> CloudAudio {
        { [usage] sound in
            let (chunk, voice, speed) = (sound.chunk, sound.voice, sound.speed)
            return try await Self.metered(s.billableCharacters(chunk, speed: speed), usage, s) {
                switch s {
                case .azure: return .file(try await AzureSpeech(key: key, region: region).synthesize(chunk, voice: voice, speed: speed))
                case .speechify: return try await SpeechifySpeech(key: key).synthesize(chunk, voice: voice, speed: speed)
                }
            }
        }
    }

    func speakWithCloud(_ text: String, _ service: CloudService, restart: Bool = false) {
        if !restart, cloud.isReading(text) { return cloud.stop() }
        settings = Settings()
        let name = service.name
        guard let key = savedKey(service) else {
            fail(tr("还没有填写 \(name) 密钥", "No \(name) key yet", "\(name) のキーが設定されていません"))
            return openCloudSettings()
        }
        let speed = self.speed, limit = limit(service)
        let chunks = CloudText.chunks(text, oneVoice: service == .azure && azureSingleVoice != nil)
        func sound(_ chunk: CloudText.Chunk) -> AudioCache.Key {
            .init(service: service, voice: cloudVoice(for: chunk, service), speed: speed, chunk: chunk)
        }
        let sounds = Dictionary(chunks.map { ($0, sound($0)) }) { first, _ in first }
        let cost = cache.cost(of: chunks.map { sounds[$0]! })
        if text.count > Self.longText, cost > 0,
           !confirm(tr("这段文字有 \(text.count) 个字", "This text has \(text.count) characters", "このテキストは \(text.count) 文字あります"), tr("会用掉约 \(Usage.short(cost)) 字符的 \(name) 额度。确定要朗读吗？", "Reading it uses about \(Usage.short(cost)) characters of your \(name) quota. Read it?", "\(name) の利用枠を約 \(Usage.short(cost)) 文字使います。読み上げますか？"), tr("朗读", "Read", "読み上げる")) { return }
        if cost > 0, usage.wouldExceed(cost, service: service.rawValue, limit: limit) {
            let used = usage[service.rawValue].used
            let numbers = tr("已用 \(Usage.short(used))，这次约需 \(Usage.short(cost))，上限 \(Usage.short(limit))。",
                             "\(Usage.short(used)) used, about \(Usage.short(cost)) needed now, limit \(Usage.short(limit)). ",
                             "使用済み \(Usage.short(used))、今回は約 \(Usage.short(cost))、上限 \(Usage.short(limit))。")
            let effect = isPaid(service)
                ? tr("这是你自己设的上限，继续使用会产生费用。", "This is the limit you set. Going on costs money.", "これはご自身で設定した上限です。続けると料金が発生します。")
                : tr("免费额度用完后可能无法朗读。", "\(name) may stop reading once the free quota is used up.", "無料枠を使い切ると、読み上げできなくなる場合があります。")
            guard confirm(tr("本月 \(name) 用量快到上限了", "This month's \(name) usage is close to the limit", "今月の \(name) 使用量が上限に近づいています"),
                          numbers + effect, tr("本月继续使用", "Continue This Month", "今月は続ける")) else { return }
            usage[service.rawValue].allowOver = true
        }
        let synthesize = synthesizer(service, key: key, region: azureRegion)
        cloud.start(text, chunks) { [cache] chunk in
            let sound = sounds[chunk]!
            return try await cache.audio(sound) { try await synthesize(sound) }
        }
    }

    /// Counts characters when they are sent and takes them back if the service rejects the request.
    /// A cancelled request may already have been billed, so it stays counted.
    @MainActor
    static func metered<T>(_ n: Int, _ usage: Usage, _ service: CloudService, _ call: () async throws -> T) async throws -> T {
        usage.add(n, to: service.rawValue)
        do { return try await call() } catch let e as CloudError {
            usage.add(-n, to: service.rawValue)
            throw e
        }
    }

    func fail(_ message: String) {
        state = .failed(message)
        NSSound(named: "Basso")?.play()
    }

    private func confirm(_ title: String, _ text: String, _ ok: String) -> Bool {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: ok)
        a.addButton(withTitle: tr("取消", "Cancel", "キャンセル"))
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertFirstButtonReturn
    }

    // MARK: - Settings window

    @objc func openCloudSettings() { showCloudSettings(for: service ?? .azure) }

    func showCloudSettings(for service: CloudService) {
        if let w = cloudWindow, w.isVisible {
            cloudModel?.select(service)
            NSApp.activate(ignoringOtherApps: true)
            return w.makeKeyAndOrderFront(nil)
        }
        func resolve(_ typed: String, _ s: CloudService) throws -> String {
            if !typed.isEmpty { return typed }
            guard let saved = Keychain.read(s.rawValue) else { throw CloudError(message: tr("请先粘贴密钥", "Paste the key first", "先にキーを貼り付けてください")) }
            return saved
        }
        let model = CloudSettingsModel(service: service, region: azureRegion, localInstalled: Paths.isBackendInstalled, saved: { [weak self] s in
            guard let self else { return .init() }
            return .init(hasKey: Keychain.exists(s.rawValue), paid: self.isPaid(s), limit: self.isPaid(s) ? self.limit(s) : 0)
        }, test: { [weak self] s, typed, region in
            guard let self else { return }
            let sample = tr("你好，这是 \(s.name) 的声音。", "Hello, this is a voice from \(s.name).", "こんにちは。\(s.name) の音声です。")
            let language: Language = [.zh: .chinese, .en: .english, .ja: .japanese][InterfaceLanguage.current]!
            let synthesize = self.synthesizer(s, key: try resolve(typed, s), region: region)
            // Not from the cache, because this also checks the key and region.
            let chunk = CloudText.Chunk(pieces: [.init(text: sample, language: language)])
            try await self.preview.play(try await synthesize(.init(service: s, voice: self.cloudVoice(for: chunk, s), speed: 1, chunk: chunk)))
        }, save: { [weak self] s, typed, region, limit in
            guard let self else { return }
            let key = try resolve(typed, s)
            let voices = s == .azure ? try await AzureSpeech(key: key, region: region).voices() : try await SpeechifySpeech(key: key).voices()
            guard typed.isEmpty || Keychain.save(key, s.rawValue) else { throw CloudError(message: tr("无法写入钥匙串", "Cannot save to the keychain", "キーチェーンに保存できません")) }
            self.cloudKeys[s] = key
            try? JSONEncoder().encode(voices).write(to: s.voicesFile, options: .atomic)
            self.settings = Settings()
            if s == .azure { self.settings.set("azureRegion", region) }
            self.setPlan(limit: limit, for: s)
            self.use(source: s.rawValue)
        }, remove: { [weak self] s in
            Keychain.delete(s.rawValue)
            self?.cloudKeys[s] = nil
            if self?.service == s { self?.use(source: "local") }
        })
        cloudModel = model
        let w = NSWindow(contentViewController: NSHostingController(rootView: CloudSettingsView(model: model)))
        w.title = tr("云端语音", "Cloud Voice", "クラウド音声")
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.center()
        cloudWindow = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    /// A menu bar app has no Edit menu, and without one ⌘V does not work in text fields.
    func installEditMenu() {
        let edit = NSMenu(title: tr("编辑", "Edit", "編集"))
        for (title, action, key) in [(tr("剪切", "Cut", "カット"), #selector(NSText.cut(_:)), "x"), (tr("拷贝", "Copy", "コピー"), #selector(NSText.copy(_:)), "c"),
                                     (tr("粘贴", "Paste", "ペースト"), #selector(NSText.paste(_:)), "v"), (tr("全选", "Select All", "すべてを選択"), #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        let main = NSMenu(), item = NSMenuItem()
        main.addItem(NSMenuItem())
        item.submenu = edit
        main.addItem(item)
        NSApp.mainMenu = main
    }

    // MARK: - Menu

    func sourceMenuItem() -> NSMenuItem {
        let chosen = usesCloud || Paths.isBackendInstalled
        let local = tr("本地 Kokoro", "Local Kokoro", "ローカル Kokoro")
        let sub = NSMenu()
        for (title, id) in [(local, "local")] + CloudService.allCases.map({ ($0.title, $0.rawValue) }) {
            let i = NSMenuItem(title: title, action: #selector(pickSource(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = id
            i.state = chosen && id == (service?.rawValue ?? "local") ? .on : .off
            sub.addItem(i)
        }
        sub.addItem(.separator())
        let setUp = NSMenuItem(title: tr("设置云端语音…", "Set Up Cloud Voice…", "クラウド音声を設定…"), action: #selector(openCloudSettings), keyEquivalent: "")
        setUp.target = self
        sub.addItem(setUp)
        let now = service?.title ?? (chosen ? local : tr("未设置", "Not Set Up", "未設定"))
        let item = NSMenuItem(title: tr("语音来源：\(now)", "Voice Source: \(now)", "音声の種類：\(now)"), action: nil, keyEquivalent: "")
        item.submenu = sub
        return item
    }

    func addUsage(to menu: NSMenu) {
        guard let service else { return }
        let used = usage[service.rawValue].used, limit = limit(service), fraction = limit > 0 ? Double(used) / Double(limit) : 0
        // Without a limit (0) there is no percentage, so the count itself is shown.
        let limited = limit > 0
        let amount = limited ? String(format: "%.1f%%", fraction * 100) : Usage.short(used)
        let count = limited ? "\(Usage.short(used)) / \(Usage.short(limit))" : Usage.short(used)
        let item = NSMenuItem(title: tr("本月用量　\(amount)", "This Month: \(amount)", "今月の使用量　\(amount)"), action: nil, keyEquivalent: "")
        item.image = .ring(fraction)
        let sub = NSMenu()
        sub.autoenablesItems = false
        let rule = service == .azure ? tr("每个汉字按 2 个字符计算", "Each Chinese character or kanji counts as 2", "漢字は 1 字を 2 文字として計算")
            : tr("每个汉字按 1 个字符计算", "Each Chinese character or kanji counts as 1", "漢字も 1 字を 1 文字として計算")
        for note in [tr("已用 \(count) 字符", "\(count) characters used", "\(count) 文字を使用"), rule] {
            let n = NSMenuItem(title: note, action: nil, keyEquivalent: "")
            n.isEnabled = false
            sub.addItem(n)
        }
        sub.addItem(.separator())
        for (title, action) in [(tr("校准用量…", "Correct the Count…", "使用量を補正…"), #selector(calibrateUsage)), (tr("查看官方用量 ↗", "See Official Usage ↗", "公式の使用量を見る ↗"), #selector(openUsagePage))] {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self
            sub.addItem(i)
        }
        item.submenu = sub
        menu.addItem(item)
        menu.addItem(.separator())
    }

    @objc func openUsagePage() { if let service { NSWorkspace.shared.open(service.usagePage) } }

    @objc func calibrateUsage() {
        guard let service else { return }
        let field = NSTextField(string: "\(usage[service.rawValue].used)")
        field.frame = NSRect(x: 0, y: 0, width: 200, height: 24)
        let a = NSAlert()
        a.messageText = tr("校准本月用量", "Correct this month's usage", "今月の使用量を補正")
        a.informativeText = tr("填入 \(service.name) 后台显示的本月字符数。", "Enter this month's character count shown on the \(service.name) website.", "\(service.name) の管理画面に表示された今月の文字数を入力してください。")
        a.accessoryView = field
        a.addButton(withTitle: tr("保存", "Save", "保存"))
        a.addButton(withTitle: tr("取消", "Cancel", "キャンセル"))
        a.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let digits = field.stringValue.filter { !$0.isWhitespace && $0 != "," }
        guard let n = Int(digits), n >= 0 else { return NSSound.beep() }
        usage[service.rawValue].used = n
    }

    func cloudVoices(_ l: Language, _ s: CloudService) -> [CloudVoice] {
        let all = (try? JSONDecoder().decode([CloudVoice].self, from: Data(contentsOf: s.voicesFile))) ?? []
        let found = all.filter { $0.locale == AzureSpeech.locales[l] }
        let d = s.defaultVoices[l]!
        return found.isEmpty ? [CloudVoice(name: d, label: d, locale: AzureSpeech.locales[l]!)] : found
    }

    func multilingualVoices() -> [CloudVoice] {
        let own = InterfaceLanguage.current == .zh ? "zh-CN" : "en-US"
        let all = Language.allCases.flatMap { cloudVoices($0, .azure) }.filter(\.isMultilingual)
        let found = all.isEmpty ? [("zh-CN", "Xiaoxiao"), ("en-US", "Ava")].map {
            CloudVoice(name: "\($0.0)-\($0.1)MultilingualNeural", label: $0.1, locale: $0.0)
        } : all
        return (found.filter { $0.locale == own } + found.filter { $0.locale != own }).map(\.withoutMultilingual)
    }

    @objc func pickSingleVoice(_ i: NSMenuItem) {
        if let v = i.representedObject as? String { settings.set("azureSingleVoice", v) }
    }

    /// The item holds the service, the language and the voice.
    @objc func pickCloudVoice(_ i: NSMenuItem) {
        guard let v = i.representedObject as? [String] else { return }
        var voices = settings.raw["\(v[0])Voices"] as? [String: String] ?? [:]
        voices[v[1]] = v[2]
        settings.set("\(v[0])Voices", voices)
    }
}
