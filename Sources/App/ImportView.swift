import SwiftUI
import UniformTypeIdentifiers

/// 选文件 → 预览 → 导入。
struct ImportButton: View {
    struct Opened: Identifiable { let id = UUID(); let file: BrokerImport }

    let title: String
    @State private var picks = false
    @State private var opened: Opened?
    @State private var problem: String?

    var body: some View {
        Button(title) { picks = true }
            .fileImporter(isPresented: $picks, allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText]) { result in
                do {
                    let url = try result.get()
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    if let file = BrokerImport(data: try Data(contentsOf: url), fileName: url.lastPathComponent) {
                        opened = Opened(file: file)
                    } else {
                        problem = tr("没有在这个文件里找到表格。请从券商导出 CSV 格式的交易记录；Excel 文件可以先另存为 CSV。")
                    }
                } catch { problem = error.localizedDescription }
            }
            .sheet(item: $opened) { ImportView(file: $0.file) }
            .alert(tr("打不开这个文件"), isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button(tr("好")) {}
            } message: { Text(problem ?? "") }
    }
}

struct ImportView: View {
    @Environment(TradeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var file: BrokerImport
    @State private var showsColumns = false
    @State private var restores: Bool?
    /// 手动选过的账户；没选过时用默认的。
    @State private var picked: String??

    var body: some View {
        let result = file.parse()
        let account = picked ?? store.defaultAccount
        // 文件里自己写了账户的行，按文件里的来。
        let plan = store.plan(result.executions.map { $0.imported(into: $0.account ?? account) },
                              dividends: result.dividends.map { $0.imported(into: $0.account ?? account) })
        let named = Set(result.executions.compactMap(\.account) + result.dividends.compactMap(\.account)).sorted()
        // 整个文件都删过，说明是撤销后重来，默认恢复。
        let restoring = restores ?? (plan.fresh.isEmpty && plan.freshDividends.isEmpty && plan.duplicates == 0)
        let chosen = plan.fresh + (restoring ? plan.removed : [])
        let dividends = plan.freshDividends + (restoring ? plan.removedDividends : [])
        let days = chosen.map(\.day) + dividends.map(\.day), total = chosen.count + dividends.count
        let removed = plan.removed.count + plan.removedDividends.count

        NavigationStack {
            Form {
                Section {
                    AccountRow(account: Binding(get: { account }, set: { picked = .some($0) }))
                } footer: {
                    Text(named.isEmpty ? tr("有不止一个券商账户时，每个账户的文件导入到各自的账户里，持仓和成本才不会混在一起。")
                         : tr("文件里写明了账户（\(named.prefix(4).joined(separator: tr("、")))）的行，按文件里的账户导入。"))
                }
                Section {
                    LabeledContent(tr("买入"), value: tr("\(chosen.filter { $0.kind == .buy }.count) 笔"))
                    LabeledContent(tr("卖出"), value: tr("\(chosen.filter { $0.kind == .sell }.count) 笔"))
                    if !dividends.isEmpty { LabeledContent(tr("分红"), value: tr("\(dividends.count) 笔")) }
                    if let from = days.min(), let to = days.max() {
                        LabeledContent(tr("时间"), value: from == to ? from.string : tr("\(from.string) 至 \(to.string)"))
                    }
                    if plan.duplicates > 0 { LabeledContent(tr("已经有了，不再重复导入"), value: tr("\(plan.duplicates) 笔")) }
                    if removed > 0 {
                        Toggle(tr("恢复以前删掉的 \(removed) 笔"), isOn: Binding(get: { restoring }, set: { restores = $0 }))
                    }
                } header: { Text(tr("将要导入")) } footer: {
                    if !file.missing.isEmpty {
                        Text(tr("请在下面指定：\(file.missing.map(\.title).joined(separator: tr("、")))分别是哪一列。"))
                    }
                }

                if !plan.oversold.isEmpty {
                    warning(tr("卖出多于买入"), symbols(plan.oversold) + tr("会显示成做空。如果不是做空，通常是文件里缺了更早的买入，建议导出更长的时间范围；如果是中间拆过股，导入后会提示你确认。"))
                }
                if !plan.overlaps.isEmpty {
                    warning(tr("可能和手动记录重复"), tr("你手动记过 \(plan.overlaps.count) 笔同一天同一只股票的盈亏（\(overlaps(plan.overlaps))）。导入后请到「记录」里删掉手动的那笔，不然会算两遍。"))
                }

                if !chosen.isEmpty {
                    Section(tr("预览")) {
                        ForEach(chosen.suffix(5).reversed()) { e in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(e.kind == .buy ? tr("买入 \(e.symbol)") : tr("卖出 \(e.symbol)"))
                                    Text(e.day.string).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("\(Format.number(e.quantity, digits: 4)) × \(Format.number(e.price, digits: 4))")
                            }
                            .monospacedDigit()
                        }
                    }
                }

                if !result.skipped.isEmpty {
                    Section(tr("没有导入的行")) {
                        ForEach(BrokerImport.Skip.allCases, id: \.self) { reason in
                            if let n = result.skipped[reason] { LabeledContent(reason.title, value: tr("\(n) 行")) }
                        }
                        ForEach(result.examples, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    }
                }

                Section {
                    DisclosureGroup(tr("列的对应关系"), isExpanded: Binding(
                        get: { showsColumns || !file.missing.isEmpty }, set: { showsColumns = $0 })) {
                        ForEach(BrokerImport.Column.allCases) { column in
                            Picker(column.title, selection: Binding(
                                get: { file.mapping[column] ?? -1 },
                                set: { file.mapping[column] = $0 < 0 ? nil : $0 })) {
                                Text(column == .side ? tr("按数量正负判断") : column.required ? tr("请选择") : tr("没有")).tag(-1)
                                ForEach(file.header.indices, id: \.self) { i in
                                    Text(file.header[i].isEmpty ? tr("第 \(i + 1) 列") : file.header[i]).tag(i)
                                }
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(file.fileName)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(total == 0 ? tr("导入") : tr("导入 \(total) 笔")) {
                        // 批次名带上时间，同名文件多次导入也能分别撤销。
                        let batch = "\(file.fileName) · \(Day.today.string) \(Self.clock())"
                        store.save(chosen.map { var e = $0; e.batch = batch; return e },
                                   dividends: dividends.map { var t = $0; t.batch = batch; return t })
                        if !store.accounts.isEmpty, account != nil || named.isEmpty { store.lastAccount = account }
                        dismiss()
                    }
                    .disabled(total == 0)
                }
            }
        }
        #if os(macOS)
        .frame(width: 520, height: 600)
        #endif
    }

    private static func clock() -> String {
        let c = Day.calendar.dateComponents([.hour, .minute], from: Date())
        return String(format: "%02d:%02d", c.hour!, c.minute!)
    }

    private func symbols(_ list: [String]) -> String {
        let names = list.prefix(6).joined(separator: tr("、"))
        return list.count > 6 ? tr("\(names) 等 \(list.count) 只") : names + " "
    }

    private func overlaps(_ list: [Trade]) -> String {
        list.prefix(4).map { "\($0.day.month)/\($0.day.day) \($0.symbol)" }.joined(separator: tr("、"))
    }

    private func warning(_ title: String, _ text: String) -> some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).fontWeight(.medium)
                    Text(text).font(.subheadline).foregroundStyle(.secondary)
                }
            } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
        }
    }
}
