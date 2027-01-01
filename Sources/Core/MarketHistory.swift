import Foundation
import Observation

struct SplitEvent: Codable, Hashable, Sendable {
    var day: Day
    /// 1 股变成几股。
    var ratio: Decimal
}

struct PriceSeries: Codable, Sendable {
    var days: [Day]
    var values: [Decimal]

    /// 当天或之前最近一个交易日的收盘。
    func value(on day: Day) -> Decimal? {
        var low = 0, high = days.count
        while low < high {
            let mid = (low + high) / 2
            if days[mid] <= day { low = mid + 1 } else { high = mid }
        }
        return low > 0 ? values[low - 1] : nil
    }
}

/// 汇率和标普 500 的历史走势、拆股记录。都来自雅虎财经，本地缓存。
@MainActor @Observable
final class MarketHistory {
    static let index = "^GSPC"

    private struct Cache: Codable {
        var series: [String: PriceSeries] = [:]
        var from: [String: Day] = [:]
        var fetched: [String: Date] = [:]
        var splits: [String: [SplitEvent]] = [:]
        var splitsChecked: [String: Day] = [:]
    }

    private var cache = Cache()
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private let source: any HistorySource
    @ObservationIgnored private var attempts: [String: Date] = [:]
    @ObservationIgnored private var busy = false

    init(file: URL?, source: any HistorySource = Yahoo.History()) {
        self.file = file
        self.source = source
        if let file, let data = try? Data(contentsOf: file) {
            cache = (try? JSONDecoder().decode(Cache.self, from: data)) ?? Cache()
        }
    }

    var splits: [String: [SplitEvent]] { cache.splits }

    func series(_ symbol: String) -> PriceSeries? { cache.series[symbol] }

    /// 补齐缺的数据：走势每小时更新一次，拆股每天查一次。失败的隔一小时再试。
    func refresh(series wanted: [String], from start: Day, splits symbols: [String]) async {
        if busy { return }
        busy = true
        defer { busy = false }
        let now = Date(), today = Day.today
        // 多取两周，保证起点当天放假时也有前一个收盘。
        let start = start.adding(-14)
        func rested(_ key: String) -> Bool { attempts[key].map { now.timeIntervalSince($0) > 3600 } ?? true }

        let series = wanted.filter { s in
            let stale = cache.fetched[s].map { now.timeIntervalSince($0) > 3600 } ?? true
            let short = cache.from[s].map { $0 > start } ?? true
            return (stale || short) && (rested(s) || (short && cache.series[s] != nil))
        }
        let checks = symbols.filter { cache.splitsChecked[$0] != today && rested("split " + $0) }
        guard !series.isEmpty || !checks.isEmpty else { return }

        let source = source
        for symbol in series {
            attempts[symbol] = now
            guard let result = await source.series(symbol, from: start), !result.days.isEmpty else { continue }
            cache.series[symbol] = result
            cache.from[symbol] = start
            cache.fetched[symbol] = now
        }
        for symbol in checks { attempts["split " + symbol] = now }
        await withTaskGroup(of: (String, [SplitEvent]?).self) { group in
            var rest = checks[...]
            for _ in 0..<6 { if let s = rest.popFirst() { group.addTask { (s, await source.splits(s)) } } }
            for await (symbol, events) in group {
                if let events {
                    cache.splits[symbol] = events
                    cache.splitsChecked[symbol] = today
                }
                if let s = rest.popFirst() { group.addTask { (s, await source.splits(s)) } }
            }
        }
        guard let file else { return }
        // 只是缓存，写失败不影响使用。
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(cache).write(to: file, options: .atomic)
    }

    // MARK: 换汇

    /// 1 单位 from 等于多少 to。day 为空表示最新汇率。
    func rate(_ from: Currency, to: Currency, on day: Day? = nil) -> Decimal? {
        if from == to { return 1 }
        func perDollar(_ c: Currency) -> Decimal? {
            guard let symbol = c.rateSymbol else { return 1 }
            guard let s = cache.series[symbol] else { return nil }
            return day.flatMap(s.value) ?? (day == nil ? s.values.last : s.values.first)
        }
        guard let a = perDollar(from), let b = perDollar(to), a > 0 else { return nil }
        return b / a
    }

    /// 把盈亏折算成主货币，按了结当天的汇率。查不到汇率的剔除并计数，不能直接相加。
    func convert(_ trades: [Trade], to main: Currency) -> (trades: [Trade], missing: Int) {
        guard trades.contains(where: { $0.money(main) != main }) else { return (trades, 0) }
        var missing = 0
        let result = trades.compactMap { t -> Trade? in
            let currency = t.money(main)
            if currency == main { return t }
            guard let rate = rate(currency, to: main, on: t.day) else { missing += 1; return nil }
            var t = t
            t.profit = (t.profit * rate).rounded(4)
            t.currency = main.rawValue
            return t
        }
        return (result, missing)
    }

    /// 需要哪些汇率。
    static func rates(for currencies: Set<Currency>, main: Currency) -> [String] {
        guard currencies.contains(where: { $0 != main }) else { return [] }
        return currencies.union([main]).compactMap(\.rateSymbol).sorted()
    }

    // MARK: 对比大盘

    /// 同一笔钱在同一段时间买标普 500 的盈亏。
    func indexProfit(cost: Decimal, from: Day, to: Day?) -> Decimal? {
        guard let s = cache.series[Self.index], let a = s.value(on: from), a > 0,
              let b = to.map(s.value) ?? s.values.last else { return nil }
        return cost * (b / a - 1)
    }

    /// 可对比的已了结交易，和对应的「买标普 500」结果。两边一一对应，做空和手动记的盈亏不参与。
    func compare(_ trades: [Trade], _ openings: [UUID: [Position.Lot]], main: Currency) -> (mine: [Trade], index: [Trade]) {
        var mine: [Trade] = [], index: [Trade] = []
        for t in trades {
            guard let lots = openings[t.id] else { continue }
            let parts = lots.compactMap { indexProfit(cost: $0.cost, from: $0.day, to: t.day) }
            guard parts.count == lots.count else { continue }
            var other = t
            other.profit = parts.reduce(0, +).rounded(4)
            mine.append(t)
            index.append(other)
        }
        let a = convert(mine, to: main), b = convert(index, to: main)
        return (a.trades, b.trades)
    }
}

protocol HistorySource: Sendable {
    func series(_ symbol: String, from: Day) async -> PriceSeries?
    func splits(_ symbol: String) async -> [SplitEvent]?
}

extension Yahoo {
    struct History: HistorySource {
        func series(_ symbol: String, from: Day) async -> PriceSeries? {
            await Yahoo.chart(symbol, "period1=\(Int(from.date.timeIntervalSince1970))&period2=\(Int(Date().timeIntervalSince1970))&interval=1d")
                .flatMap(Yahoo.parseSeries)
        }

        func splits(_ symbol: String) async -> [SplitEvent]? {
            guard Instrument.option(symbol) == nil, let code = Instrument.quoteSymbol(symbol) else { return [] }
            return await Yahoo.chart(code, "period1=946684800&period2=\(Int(Date().timeIntervalSince1970))&interval=3mo&events=split")
                .flatMap(Yahoo.parseSplits)
        }
    }

    private struct Reply: Decodable {
        struct Chart: Decodable { let result: [Item]? }
        struct Item: Decodable {
            struct Meta: Decodable { let exchangeTimezoneName: String? }
            struct Indicators: Decodable { struct Q: Decodable { let close: [Decimal?]? }; let quote: [Q] }
            struct Events: Decodable { let splits: [String: Split]? }
            struct Split: Decodable { let date: Double, numerator: Decimal, denominator: Decimal }
            let meta: Meta
            let timestamp: [Double]?
            let indicators: Indicators?
            let events: Events?
        }
        let chart: Chart
    }

    private static func item(_ data: Data) -> (Reply.Item, (Double) -> Day)? {
        guard let item = try? JSONDecoder().decode(Reply.self, from: data).chart.result?.first else { return nil }
        let zone = item.meta.exchangeTimezoneName.flatMap(TimeZone.init(identifier:)) ?? .gmt
        return (item, { Day(Date(timeIntervalSince1970: $0), in: zone) })
    }

    static func parseSeries(_ data: Data) -> PriceSeries? {
        guard let (item, day) = item(data), let times = item.timestamp, let closes = item.indicators?.quote.first?.close else { return nil }
        var result = PriceSeries(days: [], values: [])
        for (time, close) in zip(times, closes) {
            guard let close, close > 0 else { continue }
            let d = day(time)
            // 盘中最后一个点可能和当天日线重复，以后来的为准。
            if d == result.days.last { result.values[result.values.count - 1] = close.rounded(6); continue }
            result.days.append(d)
            result.values.append(close.rounded(6))
        }
        return result
    }

    static func parseSplits(_ data: Data) -> [SplitEvent]? {
        guard let (item, day) = item(data) else { return nil }
        return (item.events?.splits ?? [:]).values.compactMap {
            $0.denominator > 0 && $0.numerator > 0 ? SplitEvent(day: day($0.date), ratio: $0.numerator / $0.denominator) : nil
        }.sorted { $0.day < $1.day }
    }
}
