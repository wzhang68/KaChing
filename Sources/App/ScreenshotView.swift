import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// 选一张券商截图 → 本机识别 → 核对 → 保存。
struct ScreenshotButton: View {
    struct Opened: Identifiable { let id = UUID(); let found: [ScreenshotParser.Found] }

    let onSaved: () -> Void
    @State private var item: PhotosPickerItem?
    @State private var opened: Opened?
    @State private var problem: String?
    @State private var working = false
    @State private var picksFile = false

    var body: some View {
        control
            .disabled(working)
            .overlay { if working { ProgressView().controlSize(.small) } }
            .sheet(item: $opened) { ScreenshotView(found: $0.found, onSaved: onSaved) }
            .alert(tr("没认出来"), isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button(tr("好")) {}
            } message: { Text(problem ?? "") }
    }

    #if os(iOS)
    private var control: some View {
        PhotosPicker(selection: $item, matching: .images) { label }
            .onChange(of: item) {
                guard let item else { return }
                self.item = nil
                Task { await read { try await item.loadTransferable(type: Data.self) } }
            }
    }
    #else
    private var control: some View {
        Menu {
            Button(tr("粘贴剪贴板里的截图")) {
                let board = NSPasteboard.general
                let data = board.data(forType: .png) ?? board.data(forType: .tiff)
                Task { await read { data } }
            }
            Button(tr("选择图片…")) { picksFile = true }
        } label: { label }
        .menuStyle(.borderlessButton).fixedSize()
        .fileImporter(isPresented: $picksFile, allowedContentTypes: [.image]) { result in
            guard let url = try? result.get() else { return }
            Task { await read { try Data(contentsOf: url) } }
        }
    }
    #endif

    private var label: some View {
        Label(tr("截图识别"), systemImage: "text.viewfinder").font(.subheadline.weight(.medium)).opacity(working ? 0 : 1)
    }

    private func read(_ load: () async throws -> Data?) async {
        working = true
        defer { working = false }
        guard let data = try? await load() else { problem = tr("没有拿到图片。"); return }
        let found = await Task.detached { (try? ScreenshotParser.read(data)) ?? [] }.value
        if found.isEmpty {
            problem = tr("没有在图里找到买入或卖出的成交。请截成交详情或成交列表，画面里要有买卖方向、数量和价格。")
        } else { opened = Opened(found: found) }
    }
}

struct ScreenshotView: View {
    private struct Row: Identifiable {
        let id = UUID()
        var included = true
        var kind: Execution.Kind
        var symbol: String
        var quantity: String
        var price: String
        var date: Date

        var execution: Execution? {
            let (name, multiplier) = Instrument.normalize(symbol)
            guard !name.isEmpty, let q = parseDecimal(quantity), q > 0, let p = parseDecimal(price), p >= 0 else { return nil }
            return Execution(symbol: name, kind: kind, price: p, quantity: q, multiplier: multiplier, day: Day(date))
        }
    }

    @Environment(TradeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [Row]
    @State private var checked = false
    @State private var account: String?
    private let onSaved: () -> Void

    init(found: [ScreenshotParser.Found], onSaved: @escaping () -> Void) {
        func text(_ value: Decimal?) -> String {
            value.map { $0.formatted(.number.grouping(.never).precision(.fractionLength(0...10))) } ?? ""
        }
        _rows = State(initialValue: found.map {
            Row(kind: $0.kind, symbol: $0.symbol, quantity: text($0.quantity), price: text($0.price), date: min($0.day ?? .today, .today).date)
        })
        self.onSaved = onSaved
    }

    var body: some View {
        let chosen = rows.filter(\.included)
        NavigationStack {
            Form {
                Section { Text(tr("请对照截图核对，可能会漏掉或看错。")).font(.subheadline).foregroundStyle(.secondary) }
                if !store.accounts.isEmpty { Section { AccountRow(account: $account) } }
                ForEach($rows) { $row in
                    Section {
                        HStack {
                            Picker(tr("方向"), selection: $row.kind) {
                                Text(tr("买入")).tag(Execution.Kind.buy)
                                Text(tr("卖出")).tag(Execution.Kind.sell)
                            }
                            .pickerStyle(.segmented).labelsHidden().frame(width: 120)
                            TextField(tr("股票代码"), text: $row.symbol).labelsHidden()
                                .fontWeight(.semibold).multilineTextAlignment(.trailing).autocorrectionDisabled()
                            Toggle(tr("记这一笔"), isOn: $row.included).labelsHidden()
                        }
                        if row.included {
                            field(tr("数量"), $row.quantity)
                            field(tr("价格"), $row.price)
                            DatePicker(tr("日期"), selection: $row.date, in: ...Date(), displayedComponents: .date)
                        }
                    } footer: {
                        if isKnown(row) { Text(tr("这一笔已经记过了")) }
                        else if row.included && row.execution == nil { Text(tr("有没认出来的地方，请补全")) }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(tr("核对识别结果"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("保存 \(chosen.count) 笔")) { save(chosen.compactMap(\.execution)) }
                        .disabled(chosen.isEmpty || chosen.contains { $0.execution == nil })
                }
            }
        }
        .onAppear {
            guard !checked else { return }
            checked = true
            account = store.defaultAccount
            // 已经在账上的默认不勾。
            for i in rows.indices where isKnown(rows[i]) { rows[i].included = false }
        }
        #if os(macOS)
        .frame(width: 460, height: 520)
        #endif
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        LabeledContent(title) {
            TextField(title, text: text).labelsHidden().multilineTextAlignment(.trailing)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
        }
    }

    private func isKnown(_ row: Row) -> Bool {
        guard let e = row.execution else { return false }
        return store.allExecutions.contains {
            $0.account == account && $0.day == e.day && $0.symbol == e.symbol && $0.kind == e.kind && $0.quantity == e.quantity && $0.price == e.price
        }
    }

    private func save(_ list: [Execution]) {
        // 成交列表通常最新的在最上面，翻过来才是发生的先后。
        let ordered = (list.first?.day ?? .today) >= (list.last?.day ?? .today) ? list.reversed() : list
        let base = Date()
        store.save(ordered.enumerated().map { i, e in
            var e = e
            e.account = account
            e.createdAt = base.addingTimeInterval(Double(i) * 0.001)
            return e
        })
        if !store.accounts.isEmpty { store.lastAccount = account }
        dismiss()
        onSaved()
    }
}
