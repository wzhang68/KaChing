import Foundation
import Observation

struct Quote: Codable, Hashable, Sendable {
    var price: Decimal
    var previousClose: Decimal?
    var time: Date
    /// 行情所属的交易日（交易所当地日期）。
    var day: Day?
    var currency: String?
    var manual = false
}

/// 现价。自动行情来自雅虎财经的公开接口，只发送股票代码。
@MainActor @Observable
final class QuoteStore {
    private(set) var quotes: [String: Quote] = [:]
    private(set) var isLoading = false
    /// 最近一次刷新没取到的股票。
    private(set) var missing: Set<String> = []
    private(set) var updatedAt: Date?

    @ObservationIgnored private let file: URL?
    @ObservationIgnored private let fetch: @Sendable (String) async -> Quote?

    init(file: URL?, fetch: @escaping @Sendable (String) async -> Quote? = Yahoo.quote) {
        self.file = file
        self.fetch = fetch
        if let file, let data = try? Data(contentsOf: file) {
            quotes = (try? JSONDecoder().decode([String: Quote].self, from: data)) ?? [:]
        }
    }

    func refresh(_ symbols: [String], force: Bool = false) async {
        if isLoading { return }
        if !force, let updatedAt, updatedAt.timeIntervalSinceNow > -50, symbols.allSatisfy({ quotes[$0] != nil || missing.contains($0) }) { return }
        let wanted = symbols.filter { quotes[$0]?.manual != true }
        guard !wanted.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }

        let fetch = fetch
        var found: [String: Quote] = [:]
        await withTaskGroup(of: (String, Quote?).self) { group in
            // 同时最多 6 个请求。
            var rest = wanted[...]
            for _ in 0..<6 { if let s = rest.popFirst() { group.addTask { (s, await fetch(s)) } } }
            for await (symbol, quote) in group {
                if let quote { found[symbol] = quote }
                if let s = rest.popFirst() { group.addTask { (s, await fetch(s)) } }
            }
        }
        if Task.isCancelled { return }
        for (symbol, quote) in found where quotes[symbol]?.manual != true { quotes[symbol] = quote }
        missing = Set(wanted).subtracting(found.keys)
        if !found.isEmpty { updatedAt = Date() }
        save()
    }

    func setManual(_ price: Decimal, for symbol: String) {
        quotes[symbol] = Quote(price: price, time: Date(), manual: true)
        missing.remove(symbol)
        save()
    }

    func clearManual(_ symbol: String) {
        quotes[symbol] = nil
        save()
    }

    private func save() {
        guard let file else { return }
        // 只是缓存，写失败不影响使用。
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(quotes).write(to: file, options: .atomic)
    }
}

enum Yahoo {
    @Sendable static func quote(_ symbol: String) async -> Quote? {
        guard let code = Instrument.quoteSymbol(symbol) else { return nil }
        return await chart(code, "interval=1d&range=1d").flatMap(parse)
    }

    static func chart(_ code: String, _ query: String) async -> Data? {
        guard let path = code.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: ".-"))),
              let url = URL(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(path)?\(query)") else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    static func parse(_ data: Data) -> Quote? {
        struct Reply: Decodable {
            struct Chart: Decodable { let result: [Item]? }
            struct Item: Decodable { let meta: Meta }
            struct Meta: Decodable {
                let regularMarketPrice: Decimal?
                let chartPreviousClose: Decimal?
                let regularMarketTime: Double?
                let currency: String?
                let exchangeTimezoneName: String?
            }
            let chart: Chart
        }
        guard let meta = try? JSONDecoder().decode(Reply.self, from: data).chart.result?.first?.meta,
              let price = meta.regularMarketPrice else { return nil }
        let time = Date(timeIntervalSince1970: meta.regularMarketTime ?? 0)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = meta.exchangeTimezoneName.flatMap(TimeZone.init(identifier:)) ?? .current
        let c = calendar.dateComponents([.year, .month, .day], from: time)
        return Quote(price: price.rounded(4), previousClose: meta.chartPreviousClose?.rounded(4), time: time,
                     day: meta.regularMarketTime == nil ? nil : Day(year: c.year!, month: c.month!, day: c.day!),
                     currency: meta.currency)
    }
}
