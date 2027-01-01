import Charts
import SwiftUI

struct OverviewView: View {
    enum Breakdown: String, CaseIterable {
        case symbol = "按股票", tag = "按标签"
        var title: String { tr(key: rawValue) }
    }

    @Environment(TradeStore.self) private var store
    @Environment(QuoteStore.self) private var quotes
    @Environment(MarketHistory.self) private var history
    @Environment(Preferences.self) private var preferences
    @Environment(Router.self) private var router
    @AppStorage("period") private var period: Period = .month
    @AppStorage("comparesIndex") private var compares = false
    @State private var breakdown = Breakdown.symbol
    @State private var picked: Date?
    @State private var showsSettings = false

    var body: some View {
        let today = Day.today
        let raw = period.filter(store.trades, today: today)
        let (trades, missing) = history.convert(raw, to: preferences.main)
        let stats = Stats(trades)
        let pair = history.compare(raw, store.openings, main: preferences.main)
        let comparing = compares && !pair.mine.isEmpty
        let start = period.start(today: today) ?? trades.map(\.day).min()
        let curve = Analysis.curve(comparing ? pair.mine : trades, from: start, today: today)
        let index = comparing ? Analysis.curve(pair.index, from: start, today: today) : []

        Page {
            Picker(tr("时间段"), selection: $period) {
                ForEach(Period.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            VStack(alignment: .leading, spacing: 18) {
                headline(comparing ? Stats(pair.mine) : stats, curve, index, missing: missing, canCompare: !pair.mine.isEmpty)
                if curve.isEmpty { empty } else { CurveChart(points: curve, other: index, picked: $picked) }
            }
            .card(padding: 20)

            if !store.positions.isEmpty { floating }

            if stats.count > 0 {
                HStack(spacing: 10) {
                    tile(tr("胜率"), stats.winRate.map { Format.percent($0) })
                    tile(tr("平均盈利"), stats.averageWin.map { preferences.money($0) })
                    tile(tr("平均亏损"), stats.averageLoss.map { preferences.money($0) })
                }
            }
            if !trades.isEmpty { groups(trades) }
        }
        .navigationTitle(tr("收益"))
        .onChange(of: period) { picked = nil }
        #if os(iOS)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(tr("设置"), systemImage: "gearshape") { showsSettings = true }
            }
        }
        .sheet(isPresented: $showsSettings) {
            NavigationStack {
                SettingsView().toolbar { Button(tr("完成")) { showsSettings = false } }
            }
        }
        #endif
    }

    /// 平时显示总收益；在曲线上选中某天时显示那天的数字。
    private func headline(_ stats: Stats, _ curve: [CurvePoint], _ index: [CurvePoint], missing: Int, canCompare: Bool) -> some View {
        let comparing = !index.isEmpty
        let point = picked.flatMap { date in curve.dropFirst().first { $0.day == Day(date) } }
        let value = point?.total ?? stats.total
        let other = point.flatMap { p in index.first { $0.day == p.day } }?.total ?? index.last?.total ?? 0
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(point.map { tr("截至\(Format.day($0.day))") } ?? (comparing ? tr("\(period.title)可对比的收益") : tr("\(period.title)已实现收益")))
                    .font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                if canCompare {
                    Button(tr("对比标普 500")) { compares.toggle() }
                        .buttonStyle(PillStyle(filled: comparing, compact: true))
                        .accessibilityAddTraits(comparing ? .isSelected : [])
                }
            }
            Text(preferences.money(value))
                .font(.system(size: 44, weight: .semibold, design: .rounded))
                .foregroundStyle(preferences.text(value))
                .lineLimit(1).minimumScaleFactor(0.5)
            if comparing {
                HStack(spacing: 14) {
                    key(preferences.mark(curve.last?.total ?? 0), tr("我 \(preferences.money(value))"))
                    key(.secondary, tr("标普 500 \(preferences.money(other))"))
                }
                Text(tr("同样的钱、同样的时间买标普 500。只算有买卖流水的 \(stats.count) 笔，不含分红。"))
                    .font(.caption).foregroundStyle(.secondary).padding(.top, 2)
            } else {
                Text(point.map { tr("当天 \(preferences.money($0.daily))") } ?? summary(stats, empty: curve.isEmpty))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if missing > 0 {
                Text(tr("有 \(missing) 笔外币交易还没拿到汇率，没有算进去")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
    }

    private func summary(_ stats: Stats, empty: Bool) -> String {
        if empty { return tr("还没有记录") }
        let trades = tr("\(stats.count) 笔交易")
        return stats.dividends == 0 ? trades : trades + tr(" · 分红 \(preferences.money(stats.dividends))")
    }

    private func key(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 6) {
            Capsule().fill(color).frame(width: 14, height: 3)
            Text(text).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private var floating: some View {
        let p = Portfolio(store.positions, quotes.quotes, history, main: preferences.main)
        let waiting = store.suggestions(splits: history.splits).count
        return Button { router.tab = .holdings } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("持仓浮动盈亏")).fontWeight(.medium)
                    Text(tr("\(store.positions.count) 只") + (p.today.map { tr(" · 当日 \(preferences.money($0))") } ?? "")
                         + (waiting > 0 ? tr(" · \(waiting) 项待确认") : ""))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(p.unpriced == store.positions.count ? "—" : preferences.money(p.profit))
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .foregroundStyle(preferences.text(p.profit))
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .monospacedDigit().contentShape(.rect)
        }
        .buttonStyle(.plain)
        .card()
    }

    private var empty: some View {
        Text(store.trades.isEmpty ? tr("点「+」记下第一笔，收益曲线会出现在这里。") : tr("这段时间没有交易。"))
            .font(.subheadline).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 140)
            .background(Color.page, in: .rect(cornerRadius: 12))
    }

    private func tile(_ title: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value ?? "—")
                .font(.system(.body, design: .rounded).weight(.semibold))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }
        .card(padding: 14)
    }

    private func detail(_ stats: Stats) -> String {
        tr("\(stats.count) 笔") + (stats.winRate.map { tr(" · 胜率 \(Format.percent($0))") } ?? "")
            + (stats.dividends == 0 ? "" : tr(" · 分红 \(preferences.money(stats.dividends))"))
    }

    private func groups(_ trades: [Trade]) -> some View {
        // 没用过标签的人看不到这个切换。
        let tagged = trades.contains { $0.tag != nil }
        let byTag = tagged && breakdown == .tag
        let list = byTag ? Analysis.byTag(trades) : Analysis.bySymbol(trades)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                if tagged {
                    ForEach(Breakdown.allCases, id: \.self) { item in
                        Button(item.title) { breakdown = item }
                            .buttonStyle(.plain).font(.headline)
                            .foregroundStyle(breakdown == item ? Color.ink : .secondary)
                            .accessibilityAddTraits(breakdown == item ? .isSelected : [])
                    }
                } else { Text(tr("按股票")).font(.headline) }
            }
            .padding(.bottom, 6)
            ForEach(list) { item in
                if item.id != list.first?.id { Divider() }
                HStack(spacing: 12) {
                    if !byTag { LogoView(symbol: item.symbol) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.symbol).fontWeight(.medium)
                        Text(detail(item.stats))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(preferences.money(item.stats.total))
                        .font(.system(.body, design: .rounded).weight(.medium))
                        .foregroundStyle(preferences.text(item.stats.total))
                }
                .monospacedDigit()
                .padding(.vertical, 10)
            }
        }
        .card()
    }
}

struct CurveChart: View {
    @Environment(Preferences.self) private var preferences
    let points: [CurvePoint]
    /// 对比线；为空时不画。
    var other: [CurvePoint] = []
    @Binding var picked: Date?

    var body: some View {
        let color = preferences.mark(points.last?.total ?? 0)
        let marked = picked.flatMap { date in points.first { $0.day == Day(date) } }
        let dot = marked ?? points.last
        Chart {
            ForEach(points) { p in
                if other.isEmpty {
                    AreaMark(x: .value(tr("日期"), p.day.date), y: .value(tr("累计收益"), p.value))
                        .foregroundStyle(color.opacity(0.1))
                }
                LineMark(x: .value(tr("日期"), p.day.date), y: .value(tr("累计收益"), p.value), series: .value("line", "me"))
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            ForEach(other) { p in
                LineMark(x: .value(tr("日期"), p.day.date), y: .value(tr("累计收益"), p.value), series: .value("line", "index"))
                    .foregroundStyle(Color.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            if let marked {
                RuleMark(x: .value(tr("日期"), marked.day.date))
                    .foregroundStyle(Color.secondary.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1))
            }
            if let dot {
                PointMark(x: .value(tr("日期"), dot.day.date), y: .value(tr("累计收益"), dot.value))
                    .symbol {
                        Circle().fill(color).frame(width: 9, height: 9)
                            .padding(2).background(Color.card, in: .circle)
                    }
            }
        }
        .chartXScale(domain: points.first!.day.date...points.last!.day.date, range: .plotDimension(endPadding: 6))
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Color.field)
                AxisValueLabel {
                    if let n = value.as(Double.self), !preferences.hidden {
                        Text((n < 0 ? "−" : "") + Format.compact(Decimal(abs(n))).replacingOccurrences(of: "+", with: ""))
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisValueLabel(anchor: value.index == 0 ? .topLeading : .top) {
                    if let date = value.as(Date.self) { Text(label(Day(date))) }
                }
            }
        }
        #if os(macOS)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(.rect)
                    .onContinuousHover { phase in
                        guard case .active(let location) = phase, let plot = proxy.plotFrame else { picked = nil; return }
                        picked = proxy.value(atX: location.x - geometry[plot].minX)
                    }
            }
        }
        #else
        .chartXSelection(value: $picked)
        #endif
        .frame(height: 200)
        .accessibilityLabel(tr("累计收益曲线"))
    }

    private func label(_ day: Day) -> String {
        points.count > 100 ? Format.shortMonth(day) : "\(day.month)/\(day.day)"
    }
}
