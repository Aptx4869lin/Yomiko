import AppKit
import SwiftUI

@MainActor
final class CloudSettingsModel: ObservableObject {
    enum Status: Equatable { case none, working(String), ok(String), failed(String) }
    @Published var key = ""
    @Published var region: String
    @Published var status = Status.none
    @Published var hasSavedKey: Bool
    @Published var paid: Bool
    /// The monthly limit of a paid resource, as typed; empty for none.
    @Published var limit: String
    let localInstalled: Bool
    let test: (String, String) async throws -> Void
    let save: (String, String, Int?) async throws -> Void
    let remove: () -> Void

    init(region: String, hasSavedKey: Bool, paid: Bool = false, limit: Int = 0, localInstalled: Bool = true, test: @escaping (String, String) async throws -> Void,
         save: @escaping (String, String, Int?) async throws -> Void, remove: @escaping () -> Void) {
        self.region = region
        self.hasSavedKey = hasSavedKey
        self.paid = paid
        self.limit = Self.text(limit)
        self.localInstalled = localInstalled
        self.test = test
        self.save = save
        self.remove = remove
    }

    var canSubmit: Bool {
        if case .working = status { return false }
        return hasSavedKey || !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
        let plan = paid ? n : nil, save = save
        run(tr("正在检查…", "Checking…", "確認中…"), tr("已保存，正在使用 Azure", "Saved. Now using Azure.", "保存しました。Azure を使用中です")) { try await save($0, $1, plan) }
    }

    func run(_ doing: String, _ done: String, _ action: @escaping (String, String) async throws -> Void) {
        status = .working(doing)
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines), r = region
        Task {
            do { try await action(k, r); status = .ok(done) } catch { status = .failed(error.localizedDescription) }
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
                    Text(tr("微软 Azure", "Microsoft Azure", "Microsoft Azure"))
                }
                GridRow {
                    Text(tr("区域", "Region", "リージョン"))
                    Picker(tr("区域", "Region", "リージョン"), selection: $model.region) {
                        ForEach(AzureSpeech.regions, id: \.id) { Text($0.label).tag($0.id) }
                        if !AzureSpeech.regions.contains(where: { $0.id == model.region }) { Text(model.region).tag(model.region) }
                    }.labelsHidden()
                }
                GridRow {
                    Text(tr("密钥", "Key", "キー"))
                    HStack {
                        SecureField(model.hasSavedKey ? tr("已保存，不改就留空", "Saved. Leave empty to keep it.", "保存済み（変更しない場合は空欄）") : tr("粘贴密钥 1", "Paste KEY 1", "キー 1 を貼り付け"), text: $model.key)
                            .textFieldStyle(.roundedBorder)
                        Button(tr("粘贴", "Paste", "貼り付け")) { model.paste() }
                    }
                }
                GridRow {
                    Text(tr("类型", "Plan", "プラン"))
                    Picker(tr("类型", "Plan", "プラン"), selection: $model.paid) {
                        Text(tr("免费 F0（每月 500K 字符）", "Free F0 (500K a month)", "無料 F0（毎月 500K 文字）")).tag(false)
                        Text(tr("付费 S0", "Paid S0", "有料 S0")).tag(true)
                    }.pickerStyle(.radioGroup).horizontalRadioGroupLayout().labelsHidden()
                }
                if model.paid {
                    GridRow {
                        Text(tr("每月上限", "Monthly limit", "月の上限"))
                        VStack(alignment: .leading, spacing: 5) {
                            TextField(tr("例如 2M，留空表示不限制", "For example 2M. Empty for no limit.", "例：2M（空欄なら上限なし）"), text: $model.limit)
                                .textFieldStyle(.roundedBorder)
                            Text(tr("快到上限时提醒你，但不能阻止 Azure 扣费。", "Yomiko warns you near the limit, but cannot stop Azure from charging you.", "上限に近づくとお知らせしますが、Azure の課金は止められません。"))
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            DisclosureGroup(tr("没有密钥？怎么获取", "No key yet? How to get one", "キーをお持ちでない場合"), isExpanded: $showSteps) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(tr("1. 登录 Azure 门户，新建“语音服务”（Speech）", "1. Sign in to the Azure portal and create a Speech resource", "1. Azure ポータルにサインインし、「音声サービス」（Speech）を作成"))
                    Text(tr("2. 定价层选“免费 F0”，记住选的区域", "2. Choose the Free F0 pricing tier and remember the region", "2. 価格レベルは「Free F0」を選び、リージョンを控える"))
                    Text(tr("3. 打开它的“密钥和终结点”，复制密钥 1", "3. Open its Keys and Endpoint page and copy KEY 1", "3. 「キーとエンドポイント」を開き、キー 1 をコピー"))
                    Link(tr("打开 Azure 门户 ↗", "Open the Azure portal ↗", "Azure ポータルを開く ↗"), destination: URL(string: "https://portal.azure.com/#create/Microsoft.CognitiveServicesSpeechServices")!)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            }
            Text(tr("使用云端语音时，选中的文字会发送给微软。密钥只存在这台电脑的钥匙串里。", "With the cloud voice, the selected text is sent to Microsoft. The key is kept only in this Mac's keychain.", "クラウド音声では、選択したテキストが Microsoft に送信されます。キーはこの Mac のキーチェーンにのみ保存されます。"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !model.localInstalled && !model.hasSavedKey {
                Text(tr("想免费离线朗读？在 Yomiko 的项目文件夹里运行 make setup，安装本地语音（约 3 GB）。", "Prefer a free offline voice? Run make setup in the Yomiko project folder to install one (about 3 GB).", "無料のオフライン音声を使う場合は、Yomiko のプロジェクトフォルダで make setup を実行してください（約 3 GB）。"))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                statusView
                Spacer()
                if model.hasSavedKey {
                    Button(tr("删除密钥", "Delete Key", "キーを削除")) { model.remove(); model.key = ""; model.hasSavedKey = false; model.status = .none }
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
