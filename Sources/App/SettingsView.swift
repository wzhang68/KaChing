import SwiftUI
import UniformTypeIdentifiers

struct CSVFile: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText]
    var text = ""
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {}
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

struct SettingsView: View {
    @Environment(TradeStore.self) private var store
    @Environment(Preferences.self) private var preferences
    @State private var picksFolder = false
    @State private var exports = false
    @State private var exportName = ""
    @State private var undoing: String?
    @State private var problem: String?
    @State private var asksAccount = false
    @State private var accountName = ""
    /// 正在改名的账户；为空是新建。
    @State private var renaming: String?
    /// 准备把没分账户的记录归入它。
    @State private var filing: String?

    var body: some View {
        @Bindable var preferences = preferences
        Form {
            Section {
                Picker(tr("语言"), selection: Binding(get: { Localizer.shared.choice }, set: { Localizer.shared.choose($0) })) {
                    Text(tr("跟随系统")).tag(AppLanguage?.none)
                    ForEach(AppLanguage.allCases) { Text($0.nativeName).tag(AppLanguage?.some($0)) }
                }
                Picker(tr("主货币"), selection: $preferences.main) {
                    ForEach(Currency.allCases) { Text("\($0.name) \($0.sign)").tag($0) }
                }
                Picker(tr("盈亏颜色"), selection: $preferences.redIsGain) {
                    Text(tr("绿赚红亏")).tag(false)
                    Text(tr("红赚绿亏")).tag(true)
                }
            } header: { Text(tr("显示")) } footer: {
                Text(tr("其他币种的盈亏会按了结当天的汇率折算成主货币，再合计。"))
                    .font(.footnote).foregroundStyle(Color.ink.opacity(0.6))
            }
            accountSection
            Section {
                if let name = store.syncFolderName {
                    LabeledContent(tr("文件夹"), value: name)
                    LabeledContent(tr("状态"), value: status)
                    Button(tr("立即同步")) { store.sync() }.disabled(store.syncState == .syncing)
                    Button(tr("停止同步"), role: .destructive) { store.stopSync() }
                } else {
                    Button(tr("选择同步文件夹…")) { picksFolder = true }
                }
            } header: {
                Text(tr("手机和 Mac 同步"))
            } footer: {
                Text(tr("在 iCloud 云盘里建一个文件夹，两台设备都选它，记录就会自动合并。"))
                    .font(.footnote).foregroundStyle(Color.ink.opacity(0.6))
            }
            .fileImporter(isPresented: $picksFolder, allowedContentTypes: [.folder]) {
                do { try store.setSyncFolder($0.get()) }
                catch { problem = tr("无法使用这个文件夹：\(error.localizedDescription)") }
            }
            Section {
                ImportButton(title: tr("导入券商 CSV…"))
                ForEach(store.batches, id: \.name) { batch in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(batch.name).lineLimit(1).truncationMode(.middle)
                            Text(tr("\(batch.count) 笔")).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(tr("撤销")) { undoing = batch.name }.buttonStyle(.borderless).foregroundStyle(Color.coralText)
                    }
                }
            } header: { Text(tr("从券商导入")) } footer: {
                Text(tr("在券商网站导出交易记录（CSV），再到这里选择。重复导入同一段时间不会重复记账。"))
                    .font(.footnote).foregroundStyle(Color.ink.opacity(0.6))
            }
            .confirmationDialog(tr("撤销这次导入？"), isPresented: Binding(get: { undoing != nil }, set: { if !$0 { undoing = nil } }),
                                presenting: undoing) { name in
                Button(tr("删除这次导入的流水"), role: .destructive) {
                    if let batch = store.batches.first(where: { $0.name == name }) { store.delete(batch) }
                }
            } message: { Text($0) }
            Section {
                Toggle(tr("联网更新行情和图标"), isOn: $preferences.fetchesQuotes)
            } footer: {
                Text(tr("行情来自雅虎财经，可能有延迟；搜索股票用腾讯财经和雅虎财经，图标来自 Financial Modeling Prep。只会发送股票代码和你输入的搜索词，不发送数量和金额。关闭后也不能联网搜索。"))
                    .font(.footnote).foregroundStyle(Color.ink.opacity(0.6))
            }
            Section(tr("数据")) {
                LabeledContent(tr("已了结"), value: tr("\(store.allTrades.count) 笔"))
                LabeledContent(tr("买卖流水"), value: tr("\(store.allExecutions.count) 笔"))
                Button(tr("导出盈亏记录…")) { exportName = tr("盈亏记录"); exports = true }.disabled(store.allTrades.isEmpty)
                Button(tr("导出买卖流水…")) { exportName = tr("买卖流水"); exports = true }.disabled(store.allExecutions.isEmpty)
            }
            .fileExporter(isPresented: $exports, document: CSVFile(text: exportText),
                          contentType: .commaSeparatedText, defaultFilename: "\(exportName) \(Day.today.string)") {
                if case .failure(let error) = $0 { problem = tr("导出失败：\(error.localizedDescription)") }
            }
        }
        .formStyle(.grouped)
        .alert(tr("出了点问题"), isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button(tr("好")) {}
        } message: { Text(problem ?? "") }
        .navigationTitle(tr("设置"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var exportText: String {
        !exports ? "" : exportName == tr("买卖流水") ? Records.csv(store.allExecutions, main: preferences.main) : Records.csv(store.allTrades, main: preferences.main)
    }

    /// 账户：新建、改名，把以前没分账户的记录归进去。
    private var accountSection: some View {
        Section {
            ForEach(store.accounts, id: \.self) { name in
                let count = store.accountCounts[name] ?? 0
                accountRow(name, count) {
                    if count == 0 {
                        Button(tr("删除")) { store.removeAccount(name) }.foregroundStyle(Color.coralText)
                    }
                    Button(tr("改名")) {
                        renaming = name
                        accountName = name
                        asksAccount = true
                    }
                }
            }
            if let loose = store.accountCounts[nil], !store.accounts.isEmpty {
                accountRow(tr("未分账户"), loose) {
                    Menu(tr("归入")) {
                        ForEach(store.accounts, id: \.self) { name in Button(name) { filing = name } }
                    }
                    .fixedSize()
                }
            }
            Button(tr("添加账户…")) {
                renaming = nil
                accountName = ""
                asksAccount = true
            }
        } header: { Text(tr("账户")) } footer: {
            Text(tr("有几个券商账户就建几个：每个账户各自计算持仓和成本，在各页顶部可以切换只看其中一个。只有一个账户不用建。"))
                .font(.footnote).foregroundStyle(Color.ink.opacity(0.6))
        }
        .accountNameAlert(renaming == nil ? tr("新账户") : tr("账户改名"), isPresented: $asksAccount, text: $accountName) { name in
            guard let old = renaming else { store.addAccount(name); return }
            if name == old { return }
            if store.accounts.contains(name) { problem = tr("已经有叫「\(name)」的账户了。") } else { store.moveAccount(old, to: name) }
        }
        .confirmationDialog(tr("归入「\(filing ?? "")」？"), isPresented: Binding(get: { filing != nil }, set: { if !$0 { filing = nil } }),
                            titleVisibility: .visible, presenting: filing) { name in
            Button(tr("归入「\(name)」")) { store.moveAccount(nil, to: name) }
        } message: { _ in Text(tr("没分账户的记录会和这个账户已有的记录合在一起，之后不能再分开。")) }
    }

    private func accountRow(_ name: String, _ count: Int, @ViewBuilder buttons: () -> some View) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(1)
                Text(tr("\(count) 笔")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            buttons()
        }
        .buttonStyle(.borderless)
    }

    private var status: String {
        switch store.syncState {
        case .off: tr("未开始")
        case .syncing: tr("同步中…")
        case .done(let date): tr("已同步 \(Format.time(date))")
        case .failed(let reason): tr("未完成：\(reason)")
        }
    }
}
