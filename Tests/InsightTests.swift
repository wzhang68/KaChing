import AppKit
import Foundation
import Observation
import Testing

private func day(_ s: String) -> Day { Day(string: s)! }

private struct FakeSource: HistorySource {
    var data: [String: PriceSeries] = [:]
    var events: [String: [SplitEvent]] = [:]
    func series(_ symbol: String, from: Day) async -> PriceSeries? { data[symbol] }
    func splits(_ symbol: String) async -> [SplitEvent]? { events[symbol] ?? [] }
}

@MainActor struct InsightTests {
    private func series(_ list: [(String, Decimal)]) -> PriceSeries { PriceSeries(days: list.map { day($0.0) }, values: list.map(\.1)) }

    @Test func currencies() {
        #expect(["AAPL", "BRK.B", "00700", "00700.HK", "600519", "AAPL 270115 C250", "贵州茅台"].map(Currency.infer)
                == [.usd, .usd, .hkd, .hkd, .cny, .usd, nil])
        #expect(Trade(symbol: "贵州茅台", profit: 1, day: .today).money(.cny) == .cny)
        #expect(Trade(symbol: "AAPL", profit: 1, day: .today, currency: "CNY").money(.usd) == .cny)
    }

    @Test func convertsAtTheDaysRate() async {
        let h = MarketHistory(file: nil, source: FakeSource(data: [
            "HKD=X": series([("2026-01-02", 8), ("2026-02-02", 7.5)]), "CNY=X": series([("2026-01-02", 7), ("2026-02-02", 6)])]))
        let trades = [Trade(symbol: "00700", profit: 800, day: day("2026-01-03")), Trade(symbol: "AAPL", profit: 5, day: day("2026-01-03"))]
        #expect(h.convert(trades, to: .usd).missing == 1 && h.convert(trades, to: .usd).trades.count == 1)
        await h.refresh(series: MarketHistory.rates(for: [.hkd, .usd], main: .usd), from: day("2026-01-02"), splits: [])
        #expect(h.convert(trades, to: .usd).trades.map(\.profit) == [100, 5])
        #expect(h.rate(.hkd, to: .cny) == nil)
        await h.refresh(series: MarketHistory.rates(for: [.hkd], main: .cny), from: day("2026-01-02"), splits: [])
        #expect(h.rate(.hkd, to: .cny) == d("0.8") && h.rate(.usd, to: .cny, on: day("2026-01-05")) == 7)
        #expect(MarketHistory.rates(for: [.usd], main: .usd).isEmpty)
    }

    @Test func suggestsSplitOnce() {
        let store = TradeStore(folder: nil)
        store.save([Execution(symbol: "NVDA", kind: .buy, price: 1200, quantity: 10, day: day("2024-01-05")),
                    Execution(symbol: "NVDA", kind: .sell, price: 130, quantity: 40, day: day("2024-07-01")),
                    Execution(symbol: "TSLA", kind: .buy, price: 300, quantity: 5, day: day("2024-01-05"))])
        #expect(store.splitCandidates == ["NVDA", "TSLA"])
        let events = ["NVDA": [SplitEvent(day: day("2021-07-20"), ratio: 4), SplitEvent(day: day("2024-06-10"), ratio: 10)],
                      "TSLA": [SplitEvent(day: day("2025-01-01"), ratio: 3)]]
        #expect(store.position("NVDA", account: nil)?.isShort == true)
        let list = store.suggestions(splits: events, today: day("2026-01-01"))
        #expect(list.map(\.symbol) == ["NVDA", "TSLA"] && list[0].quantity == 10)
        store.accept(list[0])
        #expect(store.position("NVDA", account: nil)?.quantity == 60)
        store.ignore(list[1])
        #expect(store.suggestions(splits: events, today: day("2026-01-01")).isEmpty && store.position("TSLA", account: nil)?.quantity == 5)
    }

    /// 忽略不改变持仓和流水，但界面也要马上刷新。
    @Test func ignoringNotifiesViews() {
        let store = TradeStore(folder: nil)
        store.save([Execution(symbol: "TSLA", kind: .buy, price: 300, quantity: 5, day: day("2024-01-05"))])
        let events = ["TSLA": [SplitEvent(day: day("2025-01-01"), ratio: 3)]]
        final class Flag: @unchecked Sendable { var fired = false }
        let flag = Flag()
        let list = withObservationTracking { store.suggestions(splits: events, today: day("2026-01-01")) } onChange: { flag.fired = true }
        #expect(list.count == 1)
        store.ignore(list[0])
        #expect(flag.fired)
    }

    @Test func suggestsOptionExpiry() {
        let store = TradeStore(folder: nil)
        func option(_ name: String, _ kind: Execution.Kind) -> Execution {
            Execution(symbol: name, kind: kind, price: 3, quantity: 2, multiplier: 100, day: day("2026-01-02"))
        }
        store.save([option("AAPL 260116 C250", .buy), option("MSFT 260116 P400", .sell), option("NVDA 260320 C200", .buy)])
        #expect(store.suggestions(splits: [:], today: day("2026-01-16")).isEmpty) // 当天还没收盘
        let list = store.suggestions(splits: [:], today: day("2026-01-17"))
        #expect(list.map(\.symbol) == ["AAPL 260116 C250", "MSFT 260116 P400"])
        store.accept(list[0])
        #expect(store.trades.map(\.profit) == [-600])
        store.accept(list[1], exercised: true) // 卖沽被指派：按 400 买入 200 股
        #expect(store.position("MSFT", account: nil)?.quantity == 200 && store.position("MSFT", account: nil)?.averagePrice == 400)
        #expect(store.trades.reduce(0) { $0 + $1.profit } == 0)
        #expect(store.suggestions(splits: [:], today: day("2026-01-17")).isEmpty)
    }

    @Test func comparesWithIndex() async {
        let store = TradeStore(folder: nil)
        let sell = Execution(symbol: "A", kind: .sell, price: 15, quantity: 150, day: day("2026-03-02"))
        store.save([Execution(symbol: "A", kind: .buy, price: 10, quantity: 100, tag: "突破", day: day("2026-01-02")),
                    Execution(symbol: "A", kind: .buy, price: 10, quantity: 100, day: day("2026-02-01")), sell])
        store.save(Trade(symbol: "B", profit: 999, day: day("2026-03-02"))) // 手动记的不参与
        #expect(store.trades.first { $0.id == sell.id }?.tag == "突破" && store.tags == ["突破"])
        #expect(Analysis.byTag(store.trades).map(\.symbol) == ["未标记", "突破"])
        let h = MarketHistory(file: nil, source: FakeSource(data: [
            "^GSPC": series([("2026-01-02", 100), ("2026-01-30", 110), ("2026-03-02", 121)])]))
        await h.refresh(series: ["^GSPC"], from: day("2026-01-02"), splits: [])
        let r = h.compare(store.trades, store.openings, main: .usd)
        #expect(r.mine.map(\.profit) == [750] && r.index.map(\.profit) == [260]) // 1000*21% + 500*10%
        #expect(h.indexProfit(cost: 100, from: day("2025-01-01"), to: nil) == nil)
    }

    @Test func parsesHistoryJSON() {
        let json = #"{"chart":{"result":[{"meta":{"exchangeTimezoneName":"America/New_York"},"timestamp":[1626701400,1626787800,1626874200],"events":{"splits":{"1":{"date":1626787800,"numerator":4,"denominator":1}}},"indicators":{"quote":[{"close":[10.5,null,11]}]}}]}}"#
        let s = Yahoo.parseSeries(Data(json.utf8))
        #expect(s?.days == [day("2021-07-19"), day("2021-07-21")] && s?.value(on: day("2021-07-20")) == d("10.5"))
        #expect(Yahoo.parseSplits(Data(json.utf8)) == [SplitEvent(day: day("2021-07-20"), ratio: 4)])
    }

    @Test func readsVersionTwoFiles() throws {
        let old = #"[{"createdAt":0,"day":"2026-12-01","deleted":false,"fee":0,"id":"5B0C0F0E-0000-4000-8000-000000000001","kind":"buy","multiplier":1,"note":"","price":10,"quantity":5,"symbol":"AAPL","updatedAt":0}]"#
        let list: [Execution] = try Records.decode(Data(old.utf8))
        #expect(list[0].tag == nil && list[0].currency == nil && list[0].quantity == 5)
    }
}

/// 画出几种常见的券商界面，走真正的文字识别。
struct ScreenshotTests {
    typealias Item = (String, CGFloat, CGFloat, CGFloat) // 文字、x、y、字号

    private func image(_ items: [Item], height: CGFloat = 1400) -> Data {
        let size = NSSize(width: 800, height: height)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: Int(height), bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        for (text, x, y, font) in items {
            NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: font), .foregroundColor: NSColor.black])
                .draw(at: NSPoint(x: x, y: height - y - font * 1.3))
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    private func brief(_ items: [Item]) throws -> [String] {
        try ScreenshotParser.read(image(items)).map {
            "\($0.kind.rawValue) \($0.symbol) \($0.quantity.map { "\($0)" } ?? "?")@\($0.price.map { "\($0)" } ?? "?") \($0.day?.string ?? "-")"
        }
    }

    @Test func chineseDetailPage() throws {
        #expect(try brief([
            ("订单详情", 330, 40, 34), ("英伟达", 40, 130, 36), ("NVDA", 40, 185, 26),
            ("方向", 40, 280, 28), ("买入", 680, 280, 28), ("状态", 40, 340, 28), ("全部成交", 630, 340, 28),
            ("成交数量", 40, 400, 28), ("1,200", 680, 400, 28), ("成交均价", 40, 460, 28), ("190.50", 660, 460, 28),
            ("成交金额", 40, 520, 28), ("228,600.00", 600, 520, 28), ("成交时间", 40, 580, 28), ("2026/12/22 10:31:05", 470, 580, 28),
        ]) == ["buy NVDA 1200@190.5 2026-12-22"])
    }

    @Test func englishDetailPage() throws {
        #expect(try brief([
            ("Market Sell", 40, 100, 40), ("TSLA", 40, 170, 30), ("Status", 40, 280, 28), ("Filled", 680, 280, 28),
            ("Submitted", 40, 340, 28), ("Dec 21, 2026", 580, 340, 28),
            ("Filled Quantity", 40, 400, 28), ("10 shares at $441.25", 470, 400, 28), ("Total", 40, 460, 28), ("$4,412.50", 630, 460, 28),
        ]) == ["sell TSLA 10@441.25 2026-12-21"])
    }

    @Test func listWithHeader() throws {
        var items: [Item] = [("今日订单", 330, 30, 34), ("全部", 60, 110, 26), ("买入", 260, 110, 26), ("卖出", 460, 110, 26),
                             ("名称/代码", 40, 180, 22), ("成交价", 330, 180, 22), ("数量", 520, 180, 22), ("方向", 680, 180, 22)]
        for (i, r) in [("腾讯控股", "00700", "359.200", "300", "买入", "12-23 10:31:05"), ("苹果", "AAPL", "345.67", "25", "卖出", "12-22 22:40:11"),
                       ("贵州茅台", "600519", "1526.75", "100", "卖出", "12-21 14:02:33")].enumerated() {
            let y = 260 + CGFloat(i) * 150
            items += [(r.0, 40, y, 30), (r.2, 330, y, 28), (r.3, 520, y, 28), (r.4, 680, y, 28), (r.1, 40, y + 44, 22), (r.5, 330, y + 44, 22)]
        }
        let year = Day.today >= day("2026-12-23") ? 2026 : Day.today.year - 1
        #expect(try brief(items) == ["buy 00700 300@359.2 \(year)-12-23", "sell AAPL 25@345.67 \(year)-12-22", "sell 600519 100@1526.75 \(year)-12-21"])
    }

    @Test func listWithoutHeaderGroupedByDate() throws {
        #expect(try brief([
            ("History", 330, 30, 34), ("Dec 22, 2026", 40, 130, 24),
            ("NVDA", 40, 200, 32), ("$9,525.00", 620, 200, 30), ("Buy 50 @ 190.50", 40, 245, 24),
            ("AMD", 40, 340, 32), ("$1,512.00", 620, 340, 30), ("Sell 10 @ 151.20", 40, 385, 24),
            ("Dec 21, 2026", 40, 490, 24),
            ("META", 40, 560, 32), ("$6,550.00", 620, 560, 30), ("Sell 10 @ 655.00", 40, 605, 24),
        ]) == ["buy NVDA 50@190.5 2026-12-22", "sell AMD 10@151.2 2026-12-22", "sell META 10@655 2026-12-21"])
    }

    @Test func toleratesMisreadLetters() {
        let boxes = [("NVDA", 0.31), ("Buy 50 @ 190.50", 0.43), ("NVDA", 0.63), ("Sel| 20 @ 201.00", 0.74)]
            .map { TextBox(text: $0.0, x: 0.1, y: $0.1, width: 0.3, height: 0.06) }
        #expect(ScreenshotParser.parse(boxes).map(\.kind) == [.buy, .sell])
    }

    @Test func ignoresOtherPictures() throws {
        #expect(try brief([("今天天气不错", 100, 300, 40), ("25 度", 100, 400, 40)]).isEmpty)
    }
}
