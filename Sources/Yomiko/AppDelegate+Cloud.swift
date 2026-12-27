import AppKit
import SwiftUI

/// Everything about the cloud voice: switching, reading, quota and its menu items.
extension AppDelegate {
    var usesCloud: Bool { settings.raw["source"] as? String == "azure" }
    /// A limit other than the free one also means a paid resource, for settings edited by hand.
    var azurePaid: Bool { settings.raw["azurePaid"] as? Bool ?? (azureOwnLimit.map { $0 != AzureSpeech.freeCharacters } ?? false) }
    private var azureOwnLimit: Int? { (settings.raw["azureMonthlyLimit"] as? NSNumber)?.intValue }
    /// Characters per month; 0 means no limit.
    var azureLimit: Int { azurePaid ? max(0, azureOwnLimit ?? 0) : AzureSpeech.freeCharacters }

    /// `limit` is nil for the free tier.
    func setAzurePlan(limit: Int?) {
        let before = azureLimit
        settings.set("azurePaid", limit != nil)
        if let limit { settings.set("azureMonthlyLimit", limit) }
        if azureLimit != before { usage["azure"].allowOver = false }  // ask again at the new limit
    }

    var azureRegion: String { settings.raw["azureRegion"] as? String ?? "japaneast" }
    var speed: Double { (settings.raw["speed"] as? NSNumber)?.doubleValue ?? 1 }

    func azureVoice(_ l: Language) -> String {
        (settings.raw["azureVoices"] as? [String: String])?[l.rawValue] ?? AzureSpeech.defaultVoices[l]!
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
        if source == "azure" {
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
        if case .needsVoice = state {} else if s == (usesCloud ? "azure" : "local") { return }
        if s == "azure" && !Keychain.exists("azure") { return openCloudSettings() }
        use(source: s)
    }

    private func explainLocalVoice() {
        let a = NSAlert()
        a.messageText = tr("本地语音还没安装", "The local voice is not installed", "ローカル音声はまだインストールされていません")
        a.informativeText = tr("在终端里进入 Yomiko 的项目文件夹，运行 make setup，约占 3 GB 磁盘空间。装好后再选一次「本地 Kokoro」。",
                               "In Terminal, go to the Yomiko project folder and run make setup. It takes about 3 GB of disk space. Then choose Local Kokoro again.",
                               "ターミナルで Yomiko のプロジェクトフォルダに移動し、make setup を実行してください（約 3 GB）。完了後、もう一度「ローカル Kokoro」を選んでください。")
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    // MARK: - Reading

    func speakWithCloud(_ text: String) {
        if cloud.isReading(text) { return cloud.stop() }
        settings = Settings()
        guard let key = azureKey ?? Keychain.read("azure") else {
            fail(tr("还没有填写 Azure 密钥", "No Azure key yet", "Azure のキーが設定されていません"))
            return openCloudSettings()
        }
        azureKey = key
        let speed = self.speed, single = azureSingleVoice
        let chunks = CloudText.chunks(text, oneVoice: single != nil)
        let cost = chunks.reduce(0) { $0 + AzureSpeech.billableCharacters($1, speed: speed) }
        if text.count > 5000,
           !confirm(tr("这段文字有 \(text.count) 个字", "This text has \(text.count) characters", "このテキストは \(text.count) 文字あります"), tr("会用掉约 \(Usage.short(cost)) 字符的 Azure 额度。确定要朗读吗？", "Reading it uses about \(Usage.short(cost)) characters of your Azure quota. Read it?", "Azure の利用枠を約 \(Usage.short(cost)) 文字使います。読み上げますか？"), tr("朗读", "Read", "読み上げる")) { return }
        if usage.wouldExceed(cost, service: "azure", limit: azureLimit) {
            let used = usage["azure"].used
            let numbers = tr("已用 \(Usage.short(used))，这次约需 \(Usage.short(cost))，上限 \(Usage.short(azureLimit))。",
                             "\(Usage.short(used)) used, about \(Usage.short(cost)) needed now, limit \(Usage.short(azureLimit)). ",
                             "使用済み \(Usage.short(used))、今回は約 \(Usage.short(cost))、上限 \(Usage.short(azureLimit))。")
            let effect = azurePaid
                ? tr("这是你自己设的上限，继续使用会产生费用。", "This is the limit you set. Going on costs money.", "これはご自身で設定した上限です。続けると料金が発生します。")
                : tr("免费额度用完后可能无法朗读。", "Azure may stop reading once the free quota is used up.", "無料枠を使い切ると、読み上げできなくなる場合があります。")
            guard confirm(tr("本月 Azure 用量快到上限了", "This month's Azure usage is close to the limit", "今月の Azure 使用量が上限に近づいています"),
                          numbers + effect, tr("本月继续使用", "Continue This Month", "今月は続ける")) else { return }
            usage["azure"].allowOver = true
        }
        let api = AzureSpeech(key: key, region: azureRegion)
        let voices = Dictionary(uniqueKeysWithValues: Language.allCases.map { ($0, azureVoice($0)) })
        cloud.toggle(text, chunks) { [usage] chunk in
            try await Self.metered(AzureSpeech.billableCharacters(chunk, speed: speed), usage) {
                try await api.synthesize(chunk, voice: single ?? voices[chunk.pieces[0].language]!, speed: speed)
            }
        }
    }

    /// Counts characters when they are sent and takes them back if Azure rejects the request.
    /// A cancelled request may already have been billed, so it stays counted.
    @MainActor
    static func metered(_ n: Int, _ usage: Usage, _ call: () async throws -> Data) async throws -> Data {
        usage.add(n, to: "azure")
        do { return try await call() } catch let e as CloudError {
            usage.add(-n, to: "azure")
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

    @objc func openCloudSettings() {
        if let w = cloudWindow, w.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            return w.makeKeyAndOrderFront(nil)
        }
        func resolve(_ typed: String) throws -> String {
            if !typed.isEmpty { return typed }
            guard let saved = Keychain.read("azure") else { throw CloudError(message: tr("请先粘贴密钥", "Paste the key first", "先にキーを貼り付けてください")) }
            return saved
        }
        let model = CloudSettingsModel(region: azureRegion, hasSavedKey: Keychain.exists("azure"), paid: azurePaid, limit: azurePaid ? azureLimit : 0,
                                       localInstalled: Paths.isBackendInstalled, test: { [weak self] typed, region in
            guard let self else { return }
            let api = AzureSpeech(key: try resolve(typed), region: region)
            let sample = tr("你好，这是 Azure 的声音。", "Hello, this is a voice from Azure.", "こんにちは。Azure の音声です。")
            let language: Language = [.zh: .chinese, .en: .english, .ja: .japanese][InterfaceLanguage.current]!
            let chunk = CloudText.Chunk(pieces: [.init(text: sample, language: language)])
            let audio = try await Self.metered(AzureSpeech.billableCharacters(chunk, speed: 1), self.usage) {
                try await api.synthesize(chunk, voice: self.azureSingleVoice ?? self.azureVoice(language), speed: 1)
            }
            try await self.preview.play(audio)
        }, save: { [weak self] typed, region, limit in
            guard let self else { return }
            let key = try resolve(typed)
            let voices = try await AzureSpeech(key: key, region: region).voices()
            guard typed.isEmpty || Keychain.save(key, "azure") else { throw CloudError(message: tr("无法写入钥匙串", "Cannot save to the keychain", "キーチェーンに保存できません")) }
            self.azureKey = key
            try? JSONEncoder().encode(voices).write(to: Paths.azureVoices, options: .atomic)
            self.settings = Settings()
            self.settings.set("azureRegion", region)
            self.setAzurePlan(limit: limit)
            self.use(source: "azure")
        }, remove: { [weak self] in
            Keychain.delete("azure")
            self?.azureKey = nil
            if self?.usesCloud == true { self?.use(source: "local") }
        })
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
        let local = tr("本地 Kokoro", "Local Kokoro", "ローカル Kokoro"), azure = tr("微软 Azure", "Microsoft Azure", "Microsoft Azure")
        let sub = NSMenu()
        for (title, id) in [(local, "local"), (azure, "azure")] {
            let i = NSMenuItem(title: title, action: #selector(pickSource(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = id
            i.state = chosen && (id == "azure") == usesCloud ? .on : .off
            sub.addItem(i)
        }
        sub.addItem(.separator())
        let setUp = NSMenuItem(title: tr("设置云端语音…", "Set Up Cloud Voice…", "クラウド音声を設定…"), action: #selector(openCloudSettings), keyEquivalent: "")
        setUp.target = self
        sub.addItem(setUp)
        let now = usesCloud ? azure : chosen ? local : tr("未设置", "Not Set Up", "未設定")
        let item = NSMenuItem(title: tr("语音来源：\(now)", "Voice Source: \(now)", "音声の種類：\(now)"), action: nil, keyEquivalent: "")
        item.submenu = sub
        return item
    }

    func addUsage(to menu: NSMenu) {
        guard usesCloud else { return }
        let used = usage["azure"].used, fraction = azureLimit > 0 ? Double(used) / Double(azureLimit) : 0
        // Without a limit (0) there is no percentage, so the count itself is shown.
        let limited = azureLimit > 0
        let amount = limited ? String(format: "%.1f%%", fraction * 100) : Usage.short(used)
        let count = limited ? "\(Usage.short(used)) / \(Usage.short(azureLimit))" : Usage.short(used)
        let item = NSMenuItem(title: tr("本月用量　\(amount)", "This Month: \(amount)", "今月の使用量　\(amount)"), action: nil, keyEquivalent: "")
        item.image = .ring(fraction)
        let sub = NSMenu()
        sub.autoenablesItems = false
        for note in [tr("已用 \(count) 字符", "\(count) characters used", "\(count) 文字を使用"), tr("每个汉字按 2 个字符计算", "Each Chinese character or kanji counts as 2", "漢字は 1 字を 2 文字として計算")] {
            let n = NSMenuItem(title: note, action: nil, keyEquivalent: "")
            n.isEnabled = false
            sub.addItem(n)
        }
        sub.addItem(.separator())
        for (title, action) in [(tr("校准用量…", "Correct the Count…", "使用量を補正…"), #selector(calibrateUsage)), (tr("查看官方用量 ↗", "See Official Usage ↗", "公式の使用量を見る ↗"), #selector(openAzurePortal))] {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self
            sub.addItem(i)
        }
        item.submenu = sub
        menu.addItem(item)
        menu.addItem(.separator())
    }

    @objc func openAzurePortal() { NSWorkspace.shared.open(URL(string: "https://portal.azure.com")!) }

    @objc func calibrateUsage() {
        let field = NSTextField(string: "\(usage["azure"].used)")
        field.frame = NSRect(x: 0, y: 0, width: 200, height: 24)
        let a = NSAlert()
        a.messageText = tr("校准本月用量", "Correct this month's usage", "今月の使用量を補正")
        a.informativeText = tr("填入 Azure 后台显示的本月字符数。", "Enter this month's character count shown in the Azure portal.", "Azure ポータルに表示された今月の文字数を入力してください。")
        a.accessoryView = field
        a.addButton(withTitle: tr("保存", "Save", "保存"))
        a.addButton(withTitle: tr("取消", "Cancel", "キャンセル"))
        a.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let digits = field.stringValue.filter { !$0.isWhitespace && $0 != "," }
        guard let n = Int(digits), n >= 0 else { return NSSound.beep() }
        usage["azure"].used = n
    }

    func azureVoices(_ l: Language) -> [CloudVoice] {
        let all = (try? JSONDecoder().decode([CloudVoice].self, from: Data(contentsOf: Paths.azureVoices))) ?? []
        let found = all.filter { $0.locale == AzureSpeech.locales[l] }
        let d = AzureSpeech.defaultVoices[l]!
        return found.isEmpty ? [CloudVoice(name: d, label: d, locale: AzureSpeech.locales[l]!)] : found
    }

    func multilingualVoices() -> [CloudVoice] {
        let own = InterfaceLanguage.current == .zh ? "zh-CN" : "en-US"
        let all = Language.allCases.flatMap(azureVoices).filter(\.isMultilingual)
        let found = all.isEmpty ? [("zh-CN", "Xiaoxiao"), ("en-US", "Ava")].map {
            CloudVoice(name: "\($0.0)-\($0.1)MultilingualNeural", label: $0.1, locale: $0.0)
        } : all
        return (found.filter { $0.locale == own } + found.filter { $0.locale != own }).map(\.withoutMultilingual)
    }

    @objc func pickSingleVoice(_ i: NSMenuItem) {
        if let v = i.representedObject as? String { settings.set("azureSingleVoice", v) }
    }

    @objc func pickAzureVoice(_ i: NSMenuItem) {
        guard let v = i.representedObject as? [String] else { return }
        var voices = settings.raw["azureVoices"] as? [String: String] ?? [:]
        voices[v[0]] = v[1]
        settings.set("azureVoices", voices)
    }
}
