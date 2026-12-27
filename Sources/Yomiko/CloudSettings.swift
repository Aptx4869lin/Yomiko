import AppKit
import SwiftUI

@MainActor
final class CloudSettingsModel: ObservableObject {
    enum Status: Equatable { case none, working(String), ok(String), failed(String) }
    /// What is stored for one service.
    struct Saved { var hasKey = false, paid = false, limit = 0 }
    @Published private(set) var service: CloudService
    @Published var key = ""
    @Published var region: String
    @Published var status = Status.none
    @Published var hasSavedKey = false
    @Published var paid = false
    /// The monthly limit of a paid plan, as typed; empty for none.
    @Published var limit = ""
    let localInstalled: Bool
    let saved: (CloudService) -> Saved
    let test: (CloudService, String, String) async throws -> Void
    let save: (CloudService, String, String, Int?) async throws -> Void
    let remove: (CloudService) -> Void

    init(service: CloudService, region: String, localInstalled: Bool = true, saved: @escaping (CloudService) -> Saved,
         test: @escaping (CloudService, String, String) async throws -> Void,
         save: @escaping (CloudService, String, String, Int?) async throws -> Void, remove: @escaping (CloudService) -> Void) {
        self.service = service
        self.region = region
        self.localInstalled = localInstalled
        self.saved = saved
        self.test = test
        self.save = save
        self.remove = remove
        load()
    }

    private func load() {
        let s = saved(service)
        (key, status, hasSavedKey, paid, limit) = ("", .none, s.hasKey, s.paid, Self.text(s.limit))
    }

    /// Clears the typed key, so that it cannot be sent to the wrong service.
    func select(_ new: CloudService) {
        guard new != service, !isWorking else { return }
        service = new
        load()
    }

    func deleteKey() {
        remove(service)
        load()
    }

    var isWorking: Bool { if case .working = status { return true } else { return false } }

    var canSubmit: Bool {
        !isWorking && (hasSavedKey || !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    func paste() {
        if let s = NSPasteboard.general.string(forType: .string) { key = s.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// "2M" if that is exact, otherwise all digits, so that saving again does not change the number.
    static func text(_ limit: Int) -> String {
        guard limit > 0 else { return "" }
        return Usage.parse(Usage.short(limit)) == limit ? Usage.short(limit) : "\(limit)"
    }

    func saveAndUse() {
        guard let n = Usage.parse(limit) ?? (paid ? nil : 0) else {
            return status = .failed(tr("上限请填数字，例如 2M", "Enter the limit as a number, such as 2M", "上限は 2M のように数字で入力してください"))
        }
        let plan = paid ? n : nil, save = save, name = service.name
        run(tr("正在检查…", "Checking…", "確認中…"), tr("已保存，正在使用 \(name)", "Saved. Now using \(name).", "保存しました。\(name) を使用中です")) { try await save($0, $1, $2, plan) }
    }

    func run(_ doing: String, _ done: String, _ action: @escaping (CloudService, String, String) async throws -> Void) {
        status = .working(doing)
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines), r = region, s = service
        Task {
            do { try await action(s, k, r); hasSavedKey = saved(s).hasKey; status = .ok(done) } catch { status = .failed(error.localizedDescription) }
        }
    }
}

struct CloudSettingsView: View {
    @ObservedObject var model: CloudSettingsModel
    @State private var showSteps = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Text(tr("服务", "Service", "サービス")).gridColumnAlignment(.trailing)
                    Picker(tr("服务", "Service", "サービス"), selection: Binding(get: { model.service }, set: { model.select($0) })) {
                        ForEach(CloudService.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().fixedSize().disabled(model.isWorking)
                }
                if model.service == .azure {
                    GridRow {
                        Text(tr("区域", "Region", "リージョン"))
                        Picker(tr("区域", "Region", "リージョン"), selection: $model.region) {
                            ForEach(AzureSpeech.regions, id: \.id) { Text($0.label).tag($0.id) }
                            if !AzureSpeech.regions.contains(where: { $0.id == model.region }) { Text(model.region).tag(model.region) }
                        }.labelsHidden()
                    }
                }
                GridRow {
                    Text(tr("密钥", "Key", "キー"))
                    HStack {
                        SecureField(model.hasSavedKey ? tr("已保存，不改就留空", "Saved. Leave empty to keep it.", "保存済み（変更しない場合は空欄）") : model.service == .azure ? tr("粘贴密钥 1", "Paste KEY 1", "キー 1 を貼り付け") : tr("粘贴 API 密钥", "Paste the API key", "API キーを貼り付け"), text: $model.key)
                            .textFieldStyle(.roundedBorder)
                        Button(tr("粘贴", "Paste", "貼り付け")) { model.paste() }
                    }
                }
                GridRow {
                    Text(tr("类型", "Plan", "プラン"))
                    Picker(tr("类型", "Plan", "プラン"), selection: $model.paid) {
                        let free = Usage.short(model.service.freeCharacters), azure = model.service == .azure
                        Text(tr("免费\(azure ? " F0" : "")（每月 \(free) 字符）", "Free\(azure ? " F0" : "") (\(free) a month)", "無料\(azure ? " F0" : "")（毎月 \(free) 文字）")).tag(false)
                        Text(tr("付费\(azure ? " S0" : "")", "Paid\(azure ? " S0" : "")", "有料\(azure ? " S0" : "")")).tag(true)
                    }.pickerStyle(.radioGroup).horizontalRadioGroupLayout().labelsHidden()
                }
                if model.paid {
                    GridRow {
                        Text(tr("每月上限", "Monthly limit", "月の上限"))
                        VStack(alignment: .leading, spacing: 5) {
                            TextField(tr("例如 2M，留空表示不限制", "For example 2M. Empty for no limit.", "例：2M（空欄なら上限なし）"), text: $model.limit)
                                .textFieldStyle(.roundedBorder)
                            Text(tr("快到上限时提醒你，但不能阻止 \(model.service.name) 扣费。", "Yomiko warns you near the limit, but cannot stop \(model.service.name) from charging you.", "上限に近づくとお知らせしますが、\(model.service.name) の課金は止められません。"))
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            DisclosureGroup(tr("没有密钥？怎么获取", "No key yet? How to get one", "キーをお持ちでない場合"), isExpanded: $showSteps) {
                VStack(alignment: .leading, spacing: 5) {
                    if model.service == .azure {
                        Text(tr("1. 登录 Azure 门户，新建“语音服务”（Speech）", "1. Sign in to the Azure portal and create a Speech resource", "1. Azure ポータルにサインインし、「音声サービス」（Speech）を作成"))
                        Text(tr("2. 定价层选“免费 F0”，记住选的区域", "2. Choose the Free F0 pricing tier and remember the region", "2. 価格レベルは「Free F0」を選び、リージョンを控える"))
                        Text(tr("3. 打开它的“密钥和终结点”，复制密钥 1", "3. Open its Keys and Endpoint page and copy KEY 1", "3. 「キーとエンドポイント」を開き、キー 1 をコピー"))
                        Link(tr("打开 Azure 门户 ↗", "Open the Azure portal ↗", "Azure ポータルを開く ↗"), destination: URL(string: "https://portal.azure.com/#create/Microsoft.CognitiveServicesSpeechServices")!)
                    } else {
                        Text(tr("1. 注册或登录 Speechify 开发者平台", "1. Sign up for or sign in to the Speechify developer platform", "1. Speechify の開発者プラットフォームに登録またはサインイン"))
                        Text(tr("2. 新建一个 API 密钥，复制后粘贴到上面", "2. Create an API key, copy it and paste it above", "2. API キーを作成してコピーし、上に貼り付け"))
                        Link(tr("打开 API 密钥页面 ↗", "Open the API keys page ↗", "API キーのページを開く ↗"), destination: URL(string: "https://platform.speechify.ai/api-keys")!)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            }
            Text(tr("使用云端语音时，选中的文字会发送给\(model.service == .azure ? "" : " ")\(model.service.company)。密钥只存在这台电脑的钥匙串里。", "With the cloud voice, the selected text is sent to \(model.service.company). The key is kept only in this Mac's keychain.", "クラウド音声では、選択したテキストが \(model.service.company) に送信されます。キーはこの Mac のキーチェーンにのみ保存されます。"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !model.localInstalled && !model.hasSavedKey {
                Text(tr("想免费离线朗读？在 Yomiko 的项目文件夹里运行 make setup，安装本地语音（约 3 GB）。", "Prefer a free offline voice? Run make setup in the Yomiko project folder to install one (about 3 GB).", "無料のオフライン音声を使う場合は、Yomiko のプロジェクトフォルダで make setup を実行してください（約 3 GB）。"))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                statusView
                Spacer()
                if model.hasSavedKey {
                    Button(tr("删除密钥", "Delete Key", "キーを削除")) { model.deleteKey() }
                }
                Button(tr("试听", "Test", "試聴")) { model.run(tr("正在试听…", "Testing…", "試聴中…"), tr("连接成功", "It works", "接続できました"), model.test) }.disabled(!model.canSubmit)
                Button(tr("保存并使用", "Save and Use", "保存して使用")) { model.saveAndUse() }
                    .keyboardShortcut(.defaultAction).disabled(!model.canSubmit)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    @ViewBuilder private var statusView: some View {
        switch model.status {
        case .none: EmptyView()
        case .working(let s): HStack(spacing: 6) { ProgressView().controlSize(.small); Text(s) }
        case .ok(let s): Label(s, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let s):
            Label(s, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        }
    }
}
