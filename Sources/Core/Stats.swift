import Foundation

enum Period: String, CaseIterable, Identifiable {
    case week = "本周", month = "本月", year = "今年", all = "全部"
    var id: Self { self }
    var title: String { tr(key: rawValue) }

    /// 时间段的第一天；「全部」没有起点。
    func start(today: Day) -> Day? {
        let c = Day.calendar
        switch self {
        case .week: return Day(c.dateInterval(of: .weekOfYear, for: today.date)!.start)
        case .month: return today.startOfMonth
        case .year: return Day(year: today.year, month: 1, day: 1)
        case .all: return nil
        }
    }

    func filter(_ trades: [Trade], today: Day) -> [Trade] {
        guard let start = start(today: today) else { return trades }
        return trades.filter { $0.day >= start && $0.day <= today }
    }
}

struct Stats {
    /// 交易盈亏加分红。
    var total: Decimal = 0
    /// 其中的分红。
    var dividends: Decimal = 0
    /// 以下只算交易，不含分红。
    var count = 0
    var wins = 0
    var losses = 0
    var averageWin: Decimal?
    var averageLoss: Decimal?

    /// 不赚不亏的交易不计入胜率。
    var winRate: Double? {
        wins + losses == 0 ? nil : Double(wins) / Double(wins + losses)
    }

    init(_ trades: [Trade]) {
        var won: Decimal = 0, lost: Decimal = 0
        for t in trades {
            if t.isDividend { dividends += t.profit; continue }
            count += 1
            if t.profit > 0 { won += t.profit; wins += 1 }
            if t.profit < 0 { lost += t.profit; losses += 1 }
        }
        total = won + lost + dividends
        if wins > 0 { averageWin = won / Decimal(wins) }
        if losses > 0 { averageLoss = lost / Decimal(losses) }
    }
}

struct CurvePoint: Identifiable, Equatable {
    let day: Day
    let daily: Decimal
    let total: Decimal
    var id: Day { day }
    var value: Double { NSDecimalNumber(decimal: total).doubleValue }
}

struct SymbolSummary: Identifiable {
    let symbol: String
    let stats: Stats
    var id: String { symbol }
}

enum Analysis {
    static func daily(_ trades: [Trade]) -> [Day: Decimal] {
        trades.reduce(into: [:]) { $0[$1.day, default: 0] += $1.profit }
    }

    /// 累计收益曲线：从 0 起步，每个日历日一个点，没交易的日子走平。
    static func curve(_ trades: [Trade], from start: Day?, today: Day) -> [CurvePoint] {
        let daily = daily(trades)
        guard let first = daily.keys.min(), let last = daily.keys.max() else { return [] }
        let begin = min(start ?? first, first).adding(-1)
        let end = max(today, last)
        var points = [CurvePoint(day: begin, daily: 0, total: 0)]
        var total: Decimal = 0
        var day = begin.adding(1)
        while day <= end {
            let value = daily[day] ?? 0
            total += value
            points.append(CurvePoint(day: day, daily: value, total: total))
            day = day.adding(1)
        }
        return points
    }

    static func bySymbol(_ trades: [Trade]) -> [SymbolSummary] {
        Dictionary(grouping: trades, by: \.symbol)
            .map { SymbolSummary(symbol: $0.key, stats: Stats($0.value)) }
            .sorted { ($0.stats.total, $1.symbol) > ($1.stats.total, $0.symbol) }
    }

    static func byTag(_ trades: [Trade]) -> [SymbolSummary] {
        Dictionary(grouping: trades.filter { !$0.isDividend }, by: { $0.tag ?? tr("未标记") })
            .map { SymbolSummary(symbol: $0.key, stats: Stats($0.value)) }
            .sorted { ($0.stats.total, $1.symbol) > ($1.stats.total, $0.symbol) }
    }

    /// 月历：每行一周（周一开头），不属于本月的格子为 nil。
    static func weeks(_ month: Day) -> [[Day?]] {
        let c = Day.calendar
        let first = month.startOfMonth
        let count = c.range(of: .day, in: .month, for: first.date)!.count
        let lead = (c.component(.weekday, from: first.date) - c.firstWeekday + 7) % 7
        return stride(from: -lead, to: count, by: 7).map { start in
            (start..<start + 7).map {
                (0..<count).contains($0) ? Day(year: first.year, month: first.month, day: $0 + 1) : nil
            }
        }
    }
}
