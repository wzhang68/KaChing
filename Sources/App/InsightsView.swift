import Charts
import SwiftUI

/// 统计：胜率、股票和期权分别怎么样、哪只赚得多亏得多。
struct InsightsView: View {
    @Environment(TradeStore.self) private var store
    @Environment(MarketHistory.self) private var history
    @Environment(Preferences.self) private var preferences
    @Environment(Router.self) private var router
    @State var span: Span
    @State private var asset = Asset.all
    @State private var picked: Date?
    /// 排行默认各看 5 只。
    @State private var showsAll = false

    var body: some View {
        let today = Day.today
        let ranged = span.filter(store.trades, today: today)
        let mixed = Asset.option.filter(store.trades).count > 0 && Asset.stock.filter(store.trades).count > 0
        let (trades, missing) = history.convert(asset.filter(ranged), to: preferences.main)
        let data = Insights(trades, holdings: store.holdings)
        let expired = asset == .stock ? 0 : store.suggestions(splits: [:]).count

        Page {
            spans(Span.choices(store.trades, today: today))
            if mixed {
                Picker(tr("类型"), selection: $asset) { ForEach(Asset.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden()
            }
            if expired > 0 { pending(expired) }
            if trades.isEmpty {
                Text(tr("这段时间没有交易。")).font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 140).card()
            } else {
                if data.stats.count > 0 { winning(data) }
                if asset == .all, data.assets.count > 1 { section(tr("股票和期权"), data.assets) }
                if asset == .option {
                    section(tr("看涨和看跌"), data.options)
                    if data.sides.count > 1 { section(tr("买方和卖方"), data.sides) }
                }
                ranking(data)
                if data.months.count > 1 { monthly(data.months) }
                if data.best != nil || data.worst != nil { extremes(data) }
                if !data.holding.isEmpty { section(tr("持有时间"), data.holding, note: unknown(data)) }
            }
            if missing > 0 {
                Text(tr("有 \(missing) 笔外币交易还没拿到汇率，没有算进去")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
        .navigationTitle(tr("统计"))
        .onChange(of: span) { picked = nil }
        .onChange(of: asset) { picked = nil }
    }

    private func spans(_ choices: [Span]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(choices, id: \.self) { choice in
                    Button(choice.title) { span = choice }
                        .buttonStyle(PillStyle(filled: span == choice, compact: true))
                        .accessibilityAddTraits(span == choice ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    /// 到期作废的期权没确认就不在账上，胜率会偏高。
    private func pending(_ count: Int) -> some View {
        Button { router.tab = .holdings } label: {
            HStack {
                Text(tr("有 \(count) 笔期权已到期，确认后才会算进来")).font(.subheadline)
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .card(padding: 14)
    }

    // MARK: 胜率

    private func winning(_ data: Insights) -> some View {
        let s = data.stats
        return VStack(alignment: .leading, spacing: 4) {
            Text(tr("胜率")).font(.subheadline).foregroundStyle(.secondary)
            Text(s.winRate.map { Format.percent($0) } ?? "—")
                .font(.system(size: 44, weight: .semibold, design: .rounded))
            if s.wins + s.losses > 0 {
                GeometryReader { g in
                    let gap: CGFloat = s.wins > 0 && s.losses > 0 ? 2 : 0
                    HStack(spacing: gap) {
                        if s.wins > 0 {
                            Rectangle().fill(preferences.mark(1)).frame(width: (g.size.width - gap) * CGFloat(s.wins) / CGFloat(s.wins + s.losses))
                        }
                        if s.losses > 0 { Rectangle().fill(preferences.mark(-1)) }
                    }
                }
                .frame(height: 8).clipShape(.rect(cornerRadius: 4)).padding(.vertical, 6)
                .accessibilityHidden(true)
                HStack {
                    Text(tr("赚 \(s.wins) 笔")).foregroundStyle(preferences.text(1))
                    Spacer()
                    Text(tr("亏 \(s.losses) 笔")).foregroundStyle(preferences.text(-1))
                }
                .font(.subheadline.weight(.medium))
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 14) {
                GridRow {
                    figure(tr("总收益"), preferences.money(s.total))
                    figure(tr("平均盈利"), s.averageWin.map { preferences.money($0) })
                    figure(tr("平均亏损"), s.averageLoss.map { preferences.money($0) })
                }
                GridRow {
                    figure(tr("盈亏比"), data.payoff.map { Format.number(Decimal($0), digits: 2) })
                    figure(tr("最长连胜"), tr("\(data.winStreak) 笔"))
                    figure(tr("最长连亏"), tr("\(data.loseStreak) 笔"))
                }
            }
            .padding(.top, 14)
            VStack(alignment: .leading, spacing: 4) {
                if let payoff = data.payoff {
                    Text(tr("盈亏比：平均赚一笔是平均亏一笔的 \(Format.number(Decimal(payoff), digits: 2)) 倍"))
                }
                if data.drawdown > 0 { Text(tr("累计收益从最高点最多回落过 \(preferences.plain(data.drawdown))")) }
                if s.dividends != 0 { Text(tr("总收益里有分红 \(preferences.money(s.dividends))，不算进胜率")) }
            }
            .font(.caption).foregroundStyle(.secondary).padding(.top, 10)
        }
        .card(padding: 20)
    }

    private func figure(_ title: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value ?? "—").font(.system(.body, design: .rounded).weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: 排行和分组

    @ViewBuilder private func ranking(_ data: Insights) -> some View {
        let more = max(data.winners.count, data.losers.count) > 5
        if !data.winners.isEmpty { ranks(tr("赚得最多"), data.winners) }
        if !data.losers.isEmpty { ranks(tr("亏得最多"), data.losers) }
        if more {
            Button(showsAll ? tr("只看前 5 只") : tr("显示全部股票")) { showsAll.toggle() }
                .buttonStyle(PillStyle(filled: false, compact: true))
        }
    }

    private func ranks(_ title: String, _ list: [SymbolSummary]) -> some View {
        table(title) {
            ForEach(showsAll ? list : Array(list.prefix(5))) { item in
                if item.id != list.first?.id { Divider() }
                SummaryRow(title: item.symbol, logo: item.symbol, stats: item.stats)
            }
        }
    }

    private func section(_ title: String, _ groups: [Insights.Group], note: String? = nil) -> some View {
        table(title) {
            ForEach(groups) { item in
                if item.id != groups.first?.id { Divider() }
                SummaryRow(title: item.name, stats: item.stats)
            }
            if let note { Text(note).font(.caption).foregroundStyle(.secondary).padding(.top, 6) }
        }
    }

    private func unknown(_ data: Insights) -> String? {
        let rest = data.stats.count - data.holding.reduce(0) { $0 + $1.stats.count }
        return rest > 0 ? tr("另有 \(rest) 笔是直接填的盈亏，不知道持有了多久") : nil
    }

    private func extremes(_ data: Insights) -> some View {
        table(tr("单笔之最")) {
            if let best = data.best { extreme(tr("最赚的一笔"), best) }
            if data.best != nil, data.worst != nil { Divider() }
            if let worst = data.worst { extreme(tr("最亏的一笔"), worst) }
        }
    }

    private func extreme(_ title: String, _ trade: Trade) -> some View {
        // 这里的金额可能折算过，编辑要用原来那笔。
        Button { if let t = store.trades.first(where: { $0.id == trade.id }) { router.edit(t, in: store) } } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.medium)
                    Text(trade.symbol + " · " + Format.day(trade.day)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(preferences.money(trade.profit)).font(.system(.body, design: .rounded).weight(.medium))
                    .foregroundStyle(preferences.text(trade.profit))
            }
            .padding(.vertical, 10).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func table<Content: View>(_ title: String, @ViewBuilder _ rows: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.headline).padding(.bottom, 6)
            rows()
        }
        .card()
    }

    // MARK: 每月

    private func monthly(_ months: [CurvePoint]) -> some View {
        let point = picked.flatMap { date in months.first { $0.day == Day(date).startOfMonth } }
        let good = months.filter { $0.daily > 0 }.count, bad = months.filter { $0.daily < 0 }.count
        return VStack(alignment: .leading, spacing: 4) {
            Text(tr("每月收益")).font(.headline)
            Text(point.map { Format.month($0.day) + " " + preferences.money($0.daily) } ?? tr("\(good) 个月赚，\(bad) 个月亏"))
                .font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 10)
            Chart(months) { p in
                BarMark(x: .value(tr("日期"), p.day.date, unit: .month), y: .value(tr("每月收益"), NSDecimalNumber(decimal: p.daily).doubleValue),
                        width: .ratio(0.7))
                    .foregroundStyle(preferences.mark(p.daily))
                    .cornerRadius(3)
                    .opacity(point == nil || point == p ? 1 : 0.35)
                    .accessibilityLabel(Format.month(p.day)).accessibilityValue(preferences.money(p.daily))
                RuleMark(y: .value("0", 0)).foregroundStyle(Color.secondary.opacity(0.4)).lineStyle(StrokeStyle(lineWidth: 1))
            }
            .moneyAxis(preferences)
            .chartXAxis {
                AxisMarks(values: .stride(by: .month, count: max(1, (months.count + 5) / 6))) { value in
                    AxisValueLabel(centered: months.count <= 6) {
                        if let date = value.as(Date.self) {
                            Text(months.count > 12 || months.first?.day.year != months.last?.day.year ? Format.shortMonth(Day(date)) : Format.monthOnly(Day(date)))
                        }
                    }
                }
            }
            .pickingDate($picked)
            .frame(height: 170)
        }
        .card()
    }
}

/// 一行汇总：名字、笔数和胜率、金额。
struct SummaryRow: View {
    @Environment(Preferences.self) private var preferences
    let title: String
    var logo: String?
    let stats: Stats

    var body: some View {
        HStack(spacing: 12) {
            if let logo { LogoView(symbol: logo) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(tr("\(stats.count) 笔") + (stats.winRate.map { tr(" · 胜率 \(Format.percent($0))") } ?? "")
                     + (stats.dividends == 0 ? "" : tr(" · 分红 \(preferences.money(stats.dividends))")))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(preferences.money(stats.total))
                .font(.system(.body, design: .rounded).weight(.medium))
                .foregroundStyle(preferences.text(stats.total))
        }
        .monospacedDigit()
        .padding(.vertical, 10)
    }
}

extension View {
    /// 右侧的金额刻度；隐藏金额时不显示数字。
    func moneyAxis(_ preferences: Preferences) -> some View {
        chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Color.field)
                AxisValueLabel {
                    if let n = value.as(Double.self), !preferences.hidden {
                        Text((n < 0 ? "−" : "") + Format.compact(Decimal(abs(n))).replacingOccurrences(of: "+", with: ""))
                    }
                }
            }
        }
    }

    /// 在图上选一个日期：Mac 用鼠标悬停，iPhone 用手指。
    @ViewBuilder func pickingDate(_ picked: Binding<Date?>) -> some View {
        #if os(macOS)
        chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(.rect)
                    .onContinuousHover { phase in
                        guard case .active(let location) = phase, let plot = proxy.plotFrame else { picked.wrappedValue = nil; return }
                        picked.wrappedValue = proxy.value(atX: location.x - geometry[plot].minX)
                    }
            }
        }
        #else
        chartXSelection(value: picked)
        #endif
    }
}
