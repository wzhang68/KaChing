import SwiftUI

struct TradeRow: View {
    @Environment(TradeStore.self) private var store
    @Environment(Preferences.self) private var preferences
    let trade: Trade

    var body: some View {
        HStack(spacing: 12) {
            LogoView(symbol: trade.symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(trade.symbol).fontWeight(.medium)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(preferences.money(trade.profit, trade.money(preferences.main)))
                    .font(.system(.body, design: .rounded).weight(.medium))
                    .foregroundStyle(preferences.text(trade.profit))
                if let rate = trade.fill?.rate {
                    Text(Format.percent(rate, signed: true)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .monospacedDigit()
        .contentShape(.rect)
    }

    private var subtitle: String {
        // 看全部账户时，标出是哪个账户的。
        var parts: [String] = store.scope == .all ? [trade.account].compactMap { $0 } : []
        if trade.isDividend { parts.append(trade.profit < 0 ? tr("分红扣税") : tr("分红")) }
        if let f = trade.fill {
            parts.append(preferences.units(f.quantity) + " · \(Format.number(f.buy, digits: 4)) → \(Format.number(f.sell, digits: 4))")
        }
        if let tag = trade.tag { parts.append("#" + tag) }
        if !trade.note.isEmpty { parts.append(trade.note) }
        return parts.joined(separator: " · ")
    }
}

struct RecordsView: View {
    enum Kind: String, CaseIterable {
        case closed = "已了结", flow = "买卖流水"
        var title: String { tr(key: rawValue) }
    }

    @Environment(TradeStore.self) private var store
    @Environment(Preferences.self) private var preferences
    @Environment(Router.self) private var router
    @Environment(MarketHistory.self) private var history
    @State private var search = ""
    @State private var kind = Kind.closed

    var body: some View {
        let key = search.trimmingCharacters(in: .whitespaces)
        let trades = kind == .flow ? [] : store.trades.filter { matches(key, $0.symbol, $0.note, $0.tag) }
        let flow = kind == .closed ? [] : store.executions.filter { matches(key, $0.symbol, $0.note, $0.tag) }

        List {
            Picker(tr("类型"), selection: $kind) { ForEach(Kind.allCases, id: \.self) { Text($0.title).tag($0) } }
                .pickerStyle(.segmented).labelsHidden()
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
            ForEach(group(trades, by: \.day), id: \.0) { day, items in
                section(day, items.count > 1 ? preferences.money(Stats(history.convert(items, to: preferences.main).trades).total) : nil) {
                    ForEach(items) { trade in
                        entry { router.edit(trade, in: store) } delete: { store.delete(trade) } label: { TradeRow(trade: trade) }
                    }
                }
            }
            ForEach(group(flow, by: \.day), id: \.0) { day, items in
                section(day, nil) {
                    ForEach(items) { e in
                        entry { router.edit(e) } delete: { store.delete([e]) } label: { ExecutionRow(execution: e) }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.page)
        .overlay {
            if trades.isEmpty && flow.isEmpty {
                if key.isEmpty {
                    ContentUnavailableView(tr("还没有记录"), systemImage: "square.and.pencil", description: Text(tr("点「+」记下第一笔")))
                } else {
                    ContentUnavailableView.search(text: key)
                }
            }
        }
        .searchable(text: $search, prompt: tr("搜索股票、标签或备注"))
        .navigationTitle(tr("记录"))
    }

    private func matches(_ key: String, _ symbol: String, _ note: String, _ tag: String?) -> Bool {
        key.isEmpty || symbol.localizedCaseInsensitiveContains(key) || note.localizedCaseInsensitiveContains(key)
            || tag?.localizedCaseInsensitiveContains(key) == true
    }

    private func group<T>(_ items: [T], by day: (T) -> Day) -> [(Day, [T])] {
        Dictionary(grouping: items, by: day).sorted { $0.key > $1.key }.map { ($0.key, $0.value) }
    }

    private func section(_ day: Day, _ total: String?, @ViewBuilder rows: () -> some View) -> some View {
        Section {
            rows()
        } header: {
            HStack {
                Text(Format.day(day))
                Spacer()
                if let total { Text(total).monospacedDigit() }
            }
        }
    }

    private func entry(edit: @escaping () -> Void, delete: @escaping () -> Void,
                       @ViewBuilder label: () -> some View) -> some View {
        Button(action: edit) { label().padding(.vertical, 3) }
            .buttonStyle(.plain)
            .listRowBackground(Color.card)
            .swipeActions(allowsFullSwipe: false) { Button(tr("删除"), role: .destructive, action: delete).tint(.red) }
            .contextMenu {
                Button(tr("编辑"), systemImage: "pencil", action: edit)
                Button(tr("删除"), systemImage: "trash", role: .destructive, action: delete)
            }
    }
}
