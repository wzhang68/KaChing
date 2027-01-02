import SwiftUI

/// 全部持仓按现价汇总，折算成主货币。没有行情或汇率的不计入。
@MainActor struct Portfolio {
    var value: Decimal = 0
    var cost: Decimal = 0
    var profit: Decimal = 0
    var today: Decimal?
    var unpriced = 0
    /// 同样的钱在同样的日子买标普 500 的浮动盈亏；有做空时没法比。
    var index: Decimal?

    init(_ positions: [Position], _ quotes: [String: Quote], _ history: MarketHistory, main: Currency) {
        var other: Decimal? = 0
        for p in positions {
            guard let q = quotes[p.symbol], let rate = history.rate(p.money(main), to: main) else { unpriced += 1; continue }
            value += p.value(at: q.price) * rate
            cost += p.cost * rate
            profit += p.profit(at: q.price) * rate
            if let day = p.dayProfit(q) { today = (today ?? 0) + day * rate }
            for lot in p.lots {
                guard lot.quantity > 0, let sum = other, let gain = history.indexProfit(cost: lot.cost, from: lot.day, to: nil) else { other = nil; break }
                other = sum + gain * rate
            }
        }
        index = cost > 0 ? other : nil
    }

    var rate: Double? { cost > 0 ? NSDecimalNumber(decimal: profit / cost).doubleValue : nil }
}

struct HoldingsView: View {
    @Environment(TradeStore.self) private var store
    @Environment(QuoteStore.self) private var quotes
    @Environment(MarketHistory.self) private var history
    @Environment(Preferences.self) private var preferences
    @Environment(Router.self) private var router

    var body: some View {
        let portfolio = Portfolio(store.positions, quotes.quotes, history, main: preferences.main)
        let suggestions = store.suggestions(splits: history.splits)
        Page {
            if !suggestions.isEmpty { SuggestionCard(items: suggestions) }
            if store.positions.isEmpty {
                empty
            } else {
                summary(portfolio)
                list
            }
        }
        .refreshable { await refresh() }
        .navigationTitle(tr("持仓"))
        .navigationDestination(for: Position.Key.self) { PositionView(symbol: $0.symbol, account: $0.account) }
        .toolbar {
            if !store.positions.isEmpty {
                ToolbarItem(placement: .automatic) {
                    Button(tr("刷新行情"), systemImage: "arrow.clockwise") { Task { await refresh() } }
                        .disabled(quotes.isLoading || !preferences.fetchesQuotes)
                }
            }
        }
    }

    private func refresh() async {
        guard preferences.fetchesQuotes else { return }
        await quotes.refresh(Set(store.positions.map(\.symbol)).sorted(), force: true)
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: "tray").font(.largeTitle).foregroundStyle(.secondary)
            Text(tr("还没有持仓")).font(.headline)
            Text(tr("记一笔买入，或者从券商导入交易记录。"))
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button(tr("记买入")) { router.add(mode: .buy) }.buttonStyle(PillStyle(filled: true))
                ImportButton(title: tr("从券商导入")).buttonStyle(PillStyle(filled: false))
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 36)
        .card()
    }

    private func summary(_ p: Portfolio) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tr("浮动盈亏")).font(.subheadline).foregroundStyle(.secondary)
            Text(p.unpriced == store.positions.count ? "—" : preferences.money(p.profit))
                .font(.system(size: 44, weight: .semibold, design: .rounded))
                .foregroundStyle(preferences.text(p.profit)).lineLimit(1).minimumScaleFactor(0.5)
            HStack(spacing: 24) {
                figure(tr("收益率"), p.rate.map { Format.percent($0, signed: true) })
                figure(tr("当日"), p.today.map { preferences.money($0) })
                figure(tr("市值"), preferences.plain(p.value))
            }
            .padding(.top, 10)
            if let index = p.index {
                Text(tr("同样的钱买标普 500：\(preferences.money(index))")).font(.subheadline).padding(.top, 10)
            }
            Text(status(p)).font(.caption).foregroundStyle(.secondary).padding(.top, 10)
        }
        .monospacedDigit()
        .card(padding: 20)
    }

    private func figure(_ title: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value ?? "—").font(.system(.body, design: .rounded).weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.6)
        }
    }

    private func status(_ p: Portfolio) -> String {
        var parts: [String] = []
        if !preferences.fetchesQuotes { parts.append(tr("自动行情已关闭")) }
        else if quotes.isLoading { parts.append(tr("正在更新行情…")) }
        else if let time = quotes.updatedAt { parts.append(tr("行情更新于 \(Format.time(time))")) }
        else if !quotes.missing.isEmpty { parts.append(tr("行情更新失败，显示的是上次的价格")) }
        if p.unpriced > 0 { parts.append(tr("\(p.unpriced) 只没有行情或汇率，未计入")) }
        return parts.isEmpty ? tr("等待行情") : parts.joined(separator: " · ")
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(store.positions) { p in
                if p.id != store.positions.first?.id { Divider() }
                NavigationLink(value: p.key) { row(p).padding(.vertical, 11) }.buttonStyle(.plain)
            }
        }
        .card(padding: 16)
    }

    private func position(_ p: Position) -> String {
        let size = preferences.units(abs(p.quantity), p.multiplier), cost = Format.number(p.averagePrice, digits: 3)
        // 看全部账户时，标出是哪个账户的。
        let account = store.scope == .all ? p.account.map { $0 + " · " } ?? "" : ""
        return account + (p.isShort ? tr("做空 \(size) · 成本 \(cost)") : tr("\(size) · 成本 \(cost)"))
    }

    private func row(_ p: Position) -> some View {
        let price = quotes.quotes[p.symbol]?.price
        let currency = p.money(preferences.main)
        return HStack(spacing: 12) {
            LogoView(symbol: p.symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(p.symbol).fontWeight(.medium).lineLimit(1)
                Text(position(p))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(price.map { preferences.money(p.profit(at: $0), currency) } ?? "—")
                    .font(.system(.body, design: .rounded).weight(.medium))
                    .foregroundStyle(preferences.text(price.map(p.profit) ?? 0))
                Text(price.map { "\(Format.number($0, digits: 3))" + (p.rate(at: $0).map { " · " + Format.percent($0, signed: true) } ?? "") } ?? tr("没有行情"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .monospacedDigit().contentShape(.rect)
    }
}

struct PillStyle: ButtonStyle {
    let filled: Bool
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.semibold))
            .foregroundStyle(filled ? Color.onInk : .ink)
            .padding(.horizontal, compact ? 14 : 18).frame(minHeight: compact ? 32 : 42)
            .background(filled ? Color.ink : .field, in: .capsule)
            .contentShape(.capsule)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// 单只股票：持仓、盈亏和所有流水。
struct PositionView: View {
    @Environment(TradeStore.self) private var store
    @Environment(QuoteStore.self) private var quotes
    @Environment(MarketHistory.self) private var history
    @Environment(Preferences.self) private var preferences
    @Environment(Router.self) private var router
    let symbol: String
    let account: String?
    @State private var asksPrice = false
    @State private var priceText = ""

    private var key: Position.Key { Position.Key(account: account, symbol: symbol) }

    var body: some View {
        let executions = store.allExecutions.filter { $0.symbol == symbol && $0.account == account }
        let quote = quotes.quotes[symbol]
        Page {
            VStack(alignment: .leading, spacing: 16) {
                if let p = store.position(symbol, account: account) { figures(p, quote) } else {
                    Text(tr("已清仓")).font(.title2.weight(.semibold))
                }
                HStack(spacing: 10) {
                    Button { router.add(mode: .buy, position: key) } label: { Text(tr("买入")).frame(maxWidth: .infinity) }
                        .buttonStyle(PillStyle(filled: true))
                    Button { router.add(mode: .sell, position: key) } label: { Text(tr("卖出")).frame(maxWidth: .infinity) }
                        .buttonStyle(PillStyle(filled: false))
                }
            }
            .card(padding: 20)

            VStack(alignment: .leading, spacing: 0) {
                Text(tr("买卖流水")).font(.headline).padding(.bottom, 4)
                ForEach(executions) { e in
                    if e.id != executions.first?.id { Divider() }
                    Button { router.edit(e) } label: { ExecutionRow(execution: e, showsSymbol: false).padding(.vertical, 10) }
                        .buttonStyle(.plain)
                        .contextMenu { Button(tr("删除"), systemImage: "trash", role: .destructive) { store.delete([e]) } }
                }
            }
            .card()
        }
        .navigationTitle(symbol)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu(tr("更多"), systemImage: "ellipsis.circle") {
                    Button(tr("记录分红…")) { router.add(mode: .dividend, position: key) }
                    Button(tr("记录拆股…")) { router.split = Router.Split(symbol: symbol, account: account) }
                    Button(tr("手动填现价…")) {
                        priceText = ""
                        asksPrice = true
                    }
                    if quote?.manual == true { Button(tr("恢复自动行情")) { quotes.clearManual(symbol) } }
                }
            }
        }
        .alert(tr("手动填现价"), isPresented: $asksPrice) {
            TextField(tr("价格"), text: $priceText)
            Button(tr("取消"), role: .cancel) {}
            Button(tr("保存")) {
                if let price = parseDecimal(priceText), price >= 0 { quotes.setManual(price, for: symbol) }
            }
        } message: { Text(tr("填写后不再自动更新这只股票，直到你恢复自动行情。")) }
    }

    private func figures(_ p: Position, _ quote: Quote?) -> some View {
        let currency = p.money(preferences.main)
        let stats = Stats(store.allTrades.filter { $0.symbol == symbol && $0.account == account }), realized = stats.total - stats.dividends
        let items: [(String, String)] = [
            (quote?.manual == true ? tr("现价（手动）") : tr("现价"), quote.map { Format.number($0.price, digits: 3) } ?? "—"),
            (tr("平均成本"), Format.number(p.averagePrice, digits: 3)),
            (p.isShort ? tr("做空数量") : tr("数量"), preferences.units(abs(p.quantity), p.multiplier)),
            (tr("市值"), quote.map { preferences.plain(p.value(at: $0.price), currency) } ?? "—"),
            (tr("当日"), quote.flatMap(p.dayProfit).map { preferences.money($0, currency) } ?? "—"),
            (tr("已实现盈亏"), preferences.money(realized, currency)),
        ]
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(tr("浮动盈亏") + (account.map { " · " + $0 } ?? "")).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                LogoView(symbol: symbol, size: 40)
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(quote.map { preferences.money(p.profit(at: $0.price), currency) } ?? "—")
                    .font(.system(size: 38, weight: .semibold, design: .rounded))
                    .foregroundStyle(preferences.text(quote.map { p.profit(at: $0.price) } ?? 0))
                    .lineLimit(1).minimumScaleFactor(0.5)
                if let rate = quote.flatMap({ p.rate(at: $0.price) }) {
                    Text(Format.percent(rate, signed: true)).foregroundStyle(.secondary)
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                ForEach([0, 3], id: \.self) { row in
                    GridRow {
                        ForEach(items[row..<row + 3], id: \.0) { title, value in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title).font(.caption).foregroundStyle(.secondary)
                                Text(value).font(.system(.subheadline, design: .rounded).weight(.semibold))
                                    .lineLimit(1).minimumScaleFactor(0.6)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            .padding(.top, 10)
            if stats.dividends != 0 {
                Text(tr("累计分红 \(preferences.money(stats.dividends, currency))")).font(.subheadline).padding(.top, 10)
            }
        }
        .monospacedDigit()
    }
}

struct ExecutionRow: View {
    @Environment(TradeStore.self) private var store
    @Environment(Preferences.self) private var preferences
    let execution: Execution
    var showsSymbol = true

    var body: some View {
        let e = execution
        let profit = store.allTrades.first { $0.id == e.id }?.profit
        let detail = [showsSymbol && store.scope == .all ? e.account : nil, e.tag.map { "#" + $0 }, e.note.isEmpty ? nil : e.note]
            .compactMap { $0 }.joined(separator: " · ")
        HStack(spacing: 12) {
            if showsSymbol { LogoView(symbol: e.symbol) } else { kind }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(showsSymbol ? e.symbol : Format.day(e.day)).fontWeight(.medium).lineLimit(1)
                    if showsSymbol { kind }
                }
                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(e.kind == .split ? tr("1 拆 \(Format.number(e.quantity, digits: 4))")
                     : "\(preferences.quantity(e.quantity)) × \(Format.number(e.price, digits: 4))")
                    .font(.system(.body, design: .rounded))
                if let profit {
                    Text(preferences.money(profit, e.money(preferences.main))).font(.caption.weight(.medium)).foregroundStyle(preferences.text(profit))
                }
            }
        }
        .monospacedDigit().contentShape(.rect)
    }

    private var kind: some View {
        let size: CGFloat = showsSymbol ? 20 : 26
        return Text(execution.kind == .buy ? tr("买") : execution.kind == .sell ? tr("卖") : tr("拆"))
            .font((showsSymbol ? Font.caption2 : .caption).weight(.semibold)).frame(width: size, height: size)
            .background(Color.field, in: .circle)
    }
}

/// 记录拆股。
struct SplitForm: View {
    @Environment(TradeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let split: Router.Split
    @State private var ratio: String
    @State private var date: Date

    init(split: Router.Split) {
        self.split = split
        _ratio = State(initialValue: split.editing.map { "\($0.quantity)" } ?? "")
        _date = State(initialValue: (split.editing?.day ?? .today).date)
    }

    var body: some View {
        let value = parseDecimal(ratio).flatMap { $0 > 0 ? $0 : nil }
        NavigationStack {
            Form {
                Section {
                    LabeledContent(tr("1 股变成")) {
                        TextField(tr("比如 10"), text: $ratio).multilineTextAlignment(.trailing).labelsHidden()
                    }
                    DatePicker(tr("生效日期"), selection: $date, displayedComponents: .date)
                } footer: {
                    Text(tr("这天之前的持仓数量会乘以这个数，总成本不变。合股填小数，比如 10 合 1 填 0.1。"))
                }
                if let editing = split.editing {
                    Button(tr("删除这条拆股"), role: .destructive) { store.delete([editing]); dismiss() }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(tr("\(split.symbol) 拆股"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("保存")) {
                        guard let value else { return }
                        var e = split.editing ?? Execution(symbol: split.symbol, kind: .split, price: 0, quantity: 1, day: .today,
                                                           account: split.account, createdAt: .distantPast) // 拆股在开盘前生效，排在当天最前
                        e.quantity = value
                        e.day = Day(date)
                        store.save(e)
                        dismiss()
                    }
                    .disabled(value == nil)
                }
            }
        }
        #if os(macOS)
        .frame(width: 400, height: 280)
        #else
        .presentationDetents([.medium])
        #endif
    }
}
