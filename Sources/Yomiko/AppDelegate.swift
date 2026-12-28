import AppKit
import ApplicationServices
import Carbon.HIToolbox

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    /// `needsVoice`: neither the local voice nor a cloud voice has been set up yet.
    enum State { case loading, idle, speaking, needsVoice, failed(String) }
    var state = State.loading { didSet { refreshIcon() } }
    var settings = Settings()
    let voice = SpeechService()
    var item: NSStatusItem!
    var hotKeyRef: EventHotKeyRef?
    var hotKeyOK = false
    var busy = false
    let cloud = CloudSpeaker()
    let preview = AudioPlayer()
    /// Longer texts are read only on request.
    static let longText = 5000
    let cache = AudioCache()
    let watcher = SelectionWatcher()
    let usage = Usage(url: Paths.usage)
    var cloudKeys: [CloudService: String] = [:]  // cached after the first keychain read
    var cloudWindow: NSWindow?
    var cloudModel: CloudSettingsModel?

    func applicationDidFinishLaunching(_ n: Notification) {
        let me = NSRunningApplication.current
        if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier!)
            .contains(where: { $0 != me }) { NSApp.terminate(nil); return }

        InterfaceLanguage.current = settings.interfaceLanguage
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        refreshIcon()

        installHotKeyHandler()
        hotKeyOK = register(settings.hotKey)

        voice.onMessage = { [weak self] m in
            guard self?.usesCloud == false else { return }
            if let e = m["error"] as? String {
                self?.state = .failed(e == "worker_exited" ? tr("语音进程意外退出，再按一次快捷键会重新加载", "The voice process quit. Press the shortcut again to reload it.", "音声プロセスが終了しました。ショートカットをもう一度押すと再読み込みします") : e)
                NSSound(named: "Basso")?.play()
                return
            }
            switch m["state"] as? String {
            case "speaking": self?.state = .speaking
            case "ready", "idle": self?.state = .idle
            default: break
            }
        }
        voice.onExit = { [weak self] in
            guard let self, !self.usesCloud else { return }
            if case .failed = self.state { return }
            self.state = .failed(tr("语音进程意外退出", "The voice process quit unexpectedly", "音声プロセスが予期せず終了しました"))
        }
        setUpCloud()
        installEditMenu()
        watcher.onSelect = { [weak self] in self?.readNewSelection() }
        watcher.isOn = readsOnSelect
        startSelectedSource()
        if !AXIsProcessTrusted() { askPermission() }
    }

    func applicationWillTerminate(_ n: Notification) { voice.shutdown() }

    /// Without any voice, the first thing to see is the window for setting one up, not an error.
    func startSelectedSource() {
        if usesCloud { state = .idle } else { startVoice() }
        if case .needsVoice = state { openCloudSettings() }
    }

    @objc func startVoice() {
        guard Paths.isBackendInstalled else {
            state = .needsVoice
            return
        }
        state = .loading
        do { try voice.start() } catch { state = .failed(tr("无法启动 Kokoro：\(error.localizedDescription)", "Cannot start Kokoro: \(error.localizedDescription)", "Kokoro を起動できません：\(error.localizedDescription)")) }
    }

    func refreshIcon() {
        let (symbol, tip): (String, String)
        switch state {
        case .loading: (symbol, tip) = ("hourglass", tr("正在加载模型…", "Loading the model…", "モデルを読み込み中…"))
        case .idle: (symbol, tip) = ("waveform", tr("就绪", "Ready", "準備完了"))
        case .needsVoice: (symbol, tip) = ("waveform", tr("请先设置语音", "Set up a voice first", "先に音声を設定してください"))
        case .speaking: (symbol, tip) = ("speaker.wave.3.fill", tr("正在朗读", "Reading", "読み上げ中"))
        case .failed: (symbol, tip) = ("exclamationmark.triangle", tr("出错了", "Something went wrong", "エラーが発生しました"))
        }
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "Yomiko: " + tip)
        img?.isTemplate = true
        item?.button?.image = img
        item?.button?.toolTip = "Yomiko: " + tip
    }

    // MARK: - Reading

    @objc func readSelection() {
        guard !busy else { return }
        // New text is read without the shortcut then, so the shortcut only has to stop.
        if readsOnSelect, case .speaking = state { return stop() }
        guard AXIsProcessTrusted() else { askPermission(); return }
        if let s = Selection.viaAccessibility() { speak(s); return }
        busy = true
        Selection.viaCopy { [weak self] s in
            guard let self else { return }
            self.busy = false
            if let s, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.speak(s)
            } else if case .speaking = self.state {
                self.stop()
            } else {
                NSSound.beep()
            }
        }
    }

    /// Reading the same text again stops it, unless `restart` is set.
    func speak(_ text: String, restart: Bool = false) {
        if let service { return speakWithCloud(text, service, restart: restart) }
        if case .needsVoice = state {
            startVoice()  // it may have been installed in the meantime
            if case .needsVoice = state { return openCloudSettings() }
        }
        voice.send(["text": text, "restart": restart])
    }

    @objc func stop() {
        if usesCloud { cloud.stop() } else { voice.send(["stop": true]) }
    }

    var readsOnSelect: Bool { settings.raw["readOnSelect"] as? Bool ?? false }

    @objc func toggleReadOnSelect() {
        settings.set("readOnSelect", !readsOnSelect)
        watcher.isOn = readsOnSelect
        if readsOnSelect, !AXIsProcessTrusted() { askPermission() }
    }

    /// Reads what the mouse just selected. Stays silent when that is nothing, because the mouse is used for much else.
    private func readNewSelection() {
        guard AXIsProcessTrusted(), NSApp.modalWindow == nil, !busy else { return }
        if let s = Selection.viaAccessibility() { return speakNew(s) }
        guard Selection.canCopyQuietly else { return }
        busy = true
        Selection.viaCopy { [weak self] s in
            self?.busy = false
            if let s { self?.speakNew(s) }
        }
    }

    private func speakNew(_ text: String) {
        if Self.readsUnasked(text) { speak(text, restart: true) }
    }

    static func readsUnasked(_ text: String) -> Bool {
        text.count <= longText && text.contains { $0.isLetter || $0.isNumber }
    }

    @objc func askPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    // MARK: - Hot key

    func installHotKeyHandler() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, ctx in
            Unmanaged<AppDelegate>.fromOpaque(ctx!).takeUnretainedValue().readSelection()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    func register(_ k: HotKey) -> Bool {
        if let r = hotKeyRef { UnregisterEventHotKey(r); hotKeyRef = nil }
        return RegisterEventHotKey(k.code, k.mods, EventHotKeyID(signature: 0x4B4F4B4F, id: 1),
                                   GetApplicationEventTarget(), 0, &hotKeyRef) == noErr
    }

    @objc func changeHotKey() {
        if let r = hotKeyRef { UnregisterEventHotKey(r); hotKeyRef = nil }
        var picked: HotKey?
        let label = NSTextField(labelWithString: settings.hotKey.name)
        label.font = .systemFont(ofSize: 26, weight: .medium)
        label.alignment = .center
        label.frame = NSRect(x: 0, y: 0, width: 230, height: 36)
        let alert = NSAlert()
        alert.messageText = tr("按下新的快捷键", "Press the new shortcut", "新しいショートカットを押してください")
        alert.informativeText = tr("需要包含 ⌘、⌥ 或 ⌃，例如 ⌥R。", "It must include ⌘, ⌥ or ⌃, for example ⌥R.", "⌘、⌥、⌃ のいずれかを含めてください（例：⌥R）。")
        alert.accessoryView = label
        alert.addButton(withTitle: tr("保存", "Save", "保存"))
        alert.addButton(withTitle: tr("取消", "Cancel", "キャンセル"))
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            let f = e.modifierFlags
            guard !f.isDisjoint(with: [.command, .option, .control]) else { return e }
            var mods = 0, name = ""
            if f.contains(.control) { mods |= controlKey; name += "⌃" }
            if f.contains(.option) { mods |= optionKey; name += "⌥" }
            if f.contains(.shift) { mods |= shiftKey; name += "⇧" }
            if f.contains(.command) { mods |= cmdKey; name += "⌘" }
            let ch = e.characters(byApplyingModifiers: [])?.uppercased() ?? ""
            guard let c = ch.unicodeScalars.first, c.value > 32, c.value < 0xF700, c.value != 127 else { return nil }
            picked = HotKey(code: UInt32(e.keyCode), mods: UInt32(mods), name: name + ch)
            label.stringValue = name + ch
            return nil
        }
        NSApp.activate(ignoringOtherApps: true)
        let save = alert.runModal() == .alertFirstButtonReturn
        if let monitor { NSEvent.removeMonitor(monitor) }
        if save, let k = picked {
            if register(k) { hotKeyOK = true; settings.set("hotKey", k.json); return }
            let a = NSAlert()
            a.messageText = tr("\(k.name) 已被占用", "\(k.name) is already in use", "\(k.name) はすでに使われています")
            a.informativeText = tr("继续使用 \(settings.hotKey.name)。", "The shortcut is still \(settings.hotKey.name).", "引き続き \(settings.hotKey.name) を使用します。")
            a.runModal()
        }
        hotKeyOK = register(settings.hotKey)
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        settings = Settings()
        InterfaceLanguage.current = settings.interfaceLanguage
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, to m: NSMenu, on: Bool = false, value: Any? = nil) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self
            i.isEnabled = action != nil
            i.state = on ? .on : .off
            i.representedObject = value
            m.addItem(i)
        }
        let key = settings.hotKey.name
        switch state {
        case .loading: add(tr("正在加载模型…", "Loading the model…", "モデルを読み込み中…"), nil, to: menu)
        case .idle where readsOnSelect: add(tr("就绪：选中文字就会朗读", "Ready: select text to hear it", "準備完了：テキストを選択すると読み上げます"), nil, to: menu)
        case .idle: add(hotKeyOK ? tr("就绪：选中文字后按 \(key)", "Ready: select text and press \(key)", "準備完了：テキストを選択して \(key)") : tr("快捷键 \(key) 被占用，请更改", "\(key) is used by another app. Change it.", "\(key) は他のアプリが使用中です。変更してください"), nil, to: menu)
        case .speaking: add(tr("停止朗读", "Stop Reading", "読み上げを停止"), #selector(stop), to: menu)
        case .needsVoice:
            add(tr("还没有可用的语音", "No voice has been set up yet", "使える音声がまだありません"), nil, to: menu)
            add(tr("设置云端语音…", "Set Up Cloud Voice…", "クラウド音声を設定…"), #selector(openCloudSettings), to: menu)
        case .failed(let e):
            add(tr("出错：", "Error: ", "エラー：") + String(e.prefix(60)), nil, to: menu)
            if usesCloud {
                add(tr("设置云端语音…", "Set Up Cloud Voice…", "クラウド音声を設定…"), #selector(openCloudSettings), to: menu)
            } else {
                add(tr("重新启动语音", "Restart Voice", "音声を再起動"), #selector(restartVoice), to: menu)
            }
        }
        if !AXIsProcessTrusted() { add(tr("需要“辅助功能”权限，点此授权…", "Accessibility permission needed. Click to allow…", "「アクセシビリティ」の許可が必要です…"), #selector(askPermission), to: menu) }
        menu.addItem(.separator())

        addUsage(to: menu)
        menu.addItem(sourceMenuItem())

        func submenu(_ title: String, in m: NSMenu, enabled: Bool = true, _ fill: (NSMenu) -> Void) {
            let sub = NSMenu(); sub.autoenablesItems = false
            fill(sub)
            let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            i.submenu = sub
            i.isEnabled = enabled
            m.addItem(i)
        }
        let languageNames: [(Language, String)] = [
            (.chinese, tr("中文音色", "Chinese Voice", "中国語の声")), (.english, tr("英语音色", "English Voice", "英語の声")),
            (.japanese, tr("日语音色", "Japanese Voice", "日本語の声")),
        ]
        func addCloudVoices(_ service: CloudService, to sub: NSMenu, enabled: Bool = true) {
            for (language, title) in languageNames {
                submenu(title, in: sub, enabled: enabled) { list in
                    for v in cloudVoices(language, service) {
                        add(v.title, #selector(pickCloudVoice(_:)), to: list, on: v.name == cloudVoice(language, service),
                            value: [service.rawValue, language.rawValue, v.name])
                    }
                }
            }
        }
        if service == .speechify {
            submenu(tr("音色", "Voice", "声"), in: menu) { addCloudVoices(.speechify, to: $0) }
        } else if service == .azure {
            let single = azureSingleVoice, multilingual = multilingualVoices()
            let now = single.map { s in multilingual.first { $0.name == s }?.label ?? s } ?? tr("按语言", "By Language", "言語別")
            submenu(tr("音色：\(now)", "Voice: \(now)", "声：\(now)"), in: menu) { sub in
                addCloudVoices(.azure, to: sub, enabled: single == nil)
                sub.addItem(.separator())
                submenu(tr("多语言音色", "Multilingual Voice", "多言語の声"), in: sub) { list in
                    add(tr("关闭", "Off", "オフ"), #selector(pickSingleVoice(_:)),
                        to: list, on: single == nil, value: "")
                    list.addItem(.separator())
                    add(tr("提醒：日语效果不理想", "Note: Japanese does not sound good", "注意：日本語の読み上げは不自然です"), nil, to: list)
                    var locale = ""
                    for v in multilingual {
                        if v.locale != locale { list.addItem(.separator()); locale = v.locale }
                        add(v.title, #selector(pickSingleVoice(_:)), to: list, on: v.name == single, value: v.name)
                    }
                }
            }
        } else if Paths.isBackendInstalled {
            let voices = availableVoices()
            let keys: [Language: (String, String, String)] = [
                .chinese: ("chineseVoice", "z", "zf_xiaoni"), .english: ("englishVoice", "a", "af_heart"),
                .japanese: ("japaneseVoice", "j", "jf_alpha"),
            ]
            submenu(tr("音色", "Voice", "声"), in: menu) { sub in
                for (language, title) in languageNames {
                    let (setting, prefix, fallback) = keys[language]!
                    let now = settings.raw[setting] as? String ?? fallback
                    submenu(title, in: sub) { list in
                        for v in voices where v.hasPrefix(prefix) {
                            add(v, #selector(pick(_:)), to: list, on: v == now, value: [setting, v])
                        }
                    }
                }
            }
        }
        submenu(tr("语速：\(speed)×", "Speed: \(speed)×", "速度：\(speed)×"), in: menu) { sub in
            for s in [0.75, 0.9, 1.0, 1.1, 1.25, 1.5] {
                add("\(s)×", #selector(pick(_:)), to: sub, on: abs(s - speed) < 0.001, value: ["speed", s] as [Any])
            }
        }
        add(tr("选中就读", "Read on Selection", "選択したら読み上げ"), #selector(toggleReadOnSelect), to: menu, on: readsOnSelect)
        menu.addItem(.separator())

        // "Settings" and "Language" stay in every version, so that they can be found from any of them.
        submenu(tr("设置 (Settings)", "Settings", "設定 (Settings)"), in: menu) { sub in
            add(tr("更改快捷键（\(key)）…", "Change Shortcut (\(key))…", "ショートカットを変更（\(key)）…"), #selector(changeHotKey), to: sub)
            submenu(tr("界面语言 (Language)", "Language", "表示言語 (Language)"), in: sub) { list in
                let chosen = settings.raw["language"] as? String ?? "auto"
                add(tr("跟随系统", "Same as System", "システムに合わせる"), #selector(pickLanguage(_:)), to: list, on: chosen == "auto", value: "auto")
                for l in InterfaceLanguage.allCases {
                    add(l.name, #selector(pickLanguage(_:)), to: list, on: chosen == l.rawValue, value: l.rawValue)
                }
            }
        }
        add(tr("退出", "Quit", "終了"), #selector(quit), to: menu)
    }

    func availableVoices() -> [String] {
        let snaps = Paths.modelSnapshots
        let fm = FileManager.default
        var out = Set<String>()
        for s in (try? fm.contentsOfDirectory(atPath: snaps.path)) ?? [] {
            for f in (try? fm.contentsOfDirectory(atPath: snaps.appendingPathComponent(s + "/voices").path)) ?? []
            where f.hasSuffix(".pt") { out.insert(String(f.dropLast(3))) }
        }
        return out.sorted()
    }

    @objc func pick(_ i: NSMenuItem) {
        if let v = i.representedObject as? [Any], let k = v[0] as? String { settings.set(k, v[1]) }
    }

    @objc func pickLanguage(_ i: NSMenuItem) {
        guard let l = i.representedObject as? String else { return }
        settings.set("language", l)
        InterfaceLanguage.current = settings.interfaceLanguage
        cloudWindow?.close()  // it is rebuilt in the new language
        installEditMenu()
        refreshIcon()
    }

    @objc func restartVoice() {
        voice.shutdown()
        startVoice()
    }

    @objc func quit() { NSApp.terminate(nil) }
}
