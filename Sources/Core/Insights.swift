import Foundation

/// 统计页看哪一类交易。
enum Asset: String, CaseIterable, Identifiable {
    case all = "全部", stock = "股票", option = "期权"
    var id: Self { self }
    var title: String { tr(key: rawValue) }

    func filter(_ trades: [Trade]) -> [Trade] {
        self == .all ? trades : trades.filter { Instrument.option($0.symbol) != nil ? self == .option : self == .stock }
    }
}

/// 统计页的时间范围：和收益页一样的几种，再加上以前的每一年。
enum Span: Hashable {
    case period(Period), year(Int)

    var title: String {
        switch self {
        case .period(let p): p.title
        case .year(let y): String(y)
        }
    }

    func filter(_ trades: [Trade], today: Day) -> [Trade] {
        switch self {
        case .period(let p): p.filter(trades, today: today)
        case .year(let y): trades.filter { $0.day.year == y }
        }
    }

    static func choices(_ trades: [Trade], today: Day) -> [Span] {
        let years = Set(trades.map(\.day.year)).filter { $0 < today.year }.sorted(by: >)
        // 复盘多半看整年，年份放前面，窄屏上也看得到。
        return [.period(.all), .period(.year)] + years.map(Span.year) + [.period(.month), .period(.week)]
    }
}

/// 一笔平仓持有了多久、是不是做空。只有从买卖流水算出来的才有。
struct Holding: Equatable {
    var days: Int
    var short: Bool
}

/// 统计页的全部数字。金额要先折算成同一种货币。
struct Insights {
    struct Group: Identifiable {
        let name: String
        let stats: Stats
        var id: String { name }
    }

    let stats: Stats
    /// 平均盈利是平均亏损的几倍。
    private(set) var payoff: Double?
    private(set) var best: Trade?
    private(set) var worst: Trade?
    /// 按正股汇总，期权算在它的正股名下。赚的从多到少，亏的从多到少。
    let winners: [SymbolSummary]
    let losers: [SymbolSummary]
    /// 从第一笔到最后一笔，每个月都有，没交易的月份是 0。
    let months: [CurvePoint]
    private(set) var winStreak = 0
    private(set) var loseStreak = 0
    /// 累计收益从最高点最多回落了多少，正数。
    private(set) var drawdown: Decimal = 0
    let assets: [Group]
    let options: [Group]
    let sides: [Group]
    let holding: [Group]

    init(_ trades: [Trade], holdings: [UUID: Holding]) {
        stats = Stats(trades)
        if let win = stats.averageWin, let loss = stats.averageLoss { payoff = NSDecimalNumber(decimal: win / -loss).doubleValue }

        let deals = trades.filter { !$0.isDividend }.sorted { ($0.day, $0.createdAt) < ($1.day, $1.createdAt) }
        best = deals.filter { $0.profit > 0 }.max { $0.profit < $1.profit }
        worst = deals.filter { $0.profit < 0 }.min { $0.profit < $1.profit }

        let symbols = Dictionary(grouping: trades) { Instrument.option($0.symbol)?.root ?? $0.symbol }
            .map { SymbolSummary(symbol: $0.key, stats: Stats($0.value)) }
            .sorted { ($0.stats.total, $1.symbol) > ($1.stats.total, $0.symbol) }
        winners = symbols.filter { $0.stats.total > 0 }
        losers = symbols.filter { $0.stats.total < 0 }.reversed()

        // 不赚不亏的不打断连胜连亏。
        var wins = 0, losses = 0
        for t in deals where t.profit != 0 {
            (wins, losses) = t.profit > 0 ? (wins + 1, 0) : (0, losses + 1)
            winStreak = max(winStreak, wins)
            loseStreak = max(loseStreak, losses)
        }

        let daily = Analysis.daily(trades)
        var total: Decimal = 0, peak: Decimal = 0
        for day in daily.keys.sorted() {
            total += daily[day]!
            peak = max(peak, total)
            drawdown = max(drawdown, peak - total)
        }

        let monthly = trades.reduce(into: [Day: Decimal]()) { $0[$1.day.startOfMonth, default: 0] += $1.profit }
        var points: [CurvePoint] = [], sum: Decimal = 0
        if var month = monthly.keys.min(), let last = monthly.keys.max() {
            while month <= last {
                sum += monthly[month] ?? 0
                points.append(CurvePoint(day: month, daily: monthly[month] ?? 0, total: sum))
                month = month.adding(1, .month)
            }
        }
        months = points

        func group(_ rules: [(String, (Trade) -> Bool)]) -> [Group] {
            rules.map { rule in Group(name: rule.0, stats: Stats(deals.filter(rule.1))) }.filter { $0.stats.count > 0 }
        }
        func option(_ t: Trade) -> Instrument.Option? { Instrument.option(t.symbol) }
        assets = group([(tr("股票"), { option($0) == nil }), (tr("期权"), { option($0) != nil })])
        options = group([
            (tr("看涨（Call）"), { option($0)?.call == true }), (tr("看跌（Put）"), { option($0)?.call == false })])
        sides = group([
            (tr("买方"), { option($0) != nil && holdings[$0.id]?.short == false }),
            (tr("卖方"), { option($0) != nil && holdings[$0.id]?.short == true }),
        ])
        func held(_ range: ClosedRange<Int>) -> (Trade) -> Bool { { holdings[$0.id].map { range.contains($0.days) } ?? false } }
        holding = group([(tr("当天"), held(0...0)), (tr("1–7 天"), held(1...7)), (tr("8–30 天"), held(8...30)), (tr("30 天以上"), held(31...Int.max))])
    }
}
