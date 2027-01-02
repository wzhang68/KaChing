#if DEBUG
import SwiftUI

/// 演示数据，只在内存里。用 `-demo` 启动参数打开。
enum Demo {
    private static func text(_ chinese: String, _ english: String) -> String {
        Localizer.shared.language == .english ? english : chinese
    }

    @MainActor static func store() -> TradeStore {
        // 演示不碰真实的账户设置。
        let store = TradeStore(folder: nil, defaults: UserDefaults(suiteName: "app.earningtracker.EarningTracker.demo") ?? .standard)
        let samples: [(Int, String, Decimal, String)] = [
            (0, "NVDA", 860, text("突破前高，分批止盈", "Broke out, took partial profits")), (1, "TSLA", -315.5, text("止损", "Stopped out")), (1, "AAPL", 242, ""),
            (3, "NVDA", 1204, ""), (6, "AMD", -480, text("追高了", "Chased it")), (7, "META", 655, ""),
            (8, "TSLA", 930, ""), (10, "AAPL", -128, ""), (13, "AMD", 390, ""), (15, "NVDA", -720, ""),
            (16, "META", 510, ""), (20, "TSLA", 1480, ""), (22, "AAPL", 96, ""), (35, "AMD", 2_600, ""),
            (41, "NVDA", -2210, ""), (70, "META", 1890, ""), (120, "TSLA", -940, ""), (200, "AAPL", 2300, ""),
        ]
        for (ago, symbol, profit, note) in samples {
            store.save(Trade(symbol: symbol, profit: profit, day: Day.today.adding(-ago), note: note))
        }
        let fill = Fill(buy: 180, sell: 195.5, quantity: 100, fee: 2)
        store.save(Trade(symbol: "GOOG", profit: fill.profit, day: Day.today.adding(-2), fill: fill))
        for (ago, symbol, kind, quantity, price) in [
            (90, "NVDA", Execution.Kind.buy, Decimal(100), Decimal(168)), (30, "NVDA", .sell, 40, 189), (45, "AAPL", .buy, 50, 268),
            (12, "TSLA", .buy, 20, 462), (5, "AAPL 270115 C350", .buy, 2, Decimal(string: "8.4")!), (0, "AAPL", .buy, 10, 341),
        ] {
            store.save(Execution(symbol: symbol, kind: kind, price: price, quantity: quantity,
                                 multiplier: Instrument.normalize(symbol).multiplier, day: Day.today.adding(-ago)))
        }
        var trades = store.trades
        for i in trades.indices where i % 2 == 0 && trades[i].fill == nil {
            trades[i].tag = [tr("突破"), tr("财报"), tr("冲动")][i / 2 % 3]
            store.save(trades[i])
        }
        store.save(Trade(symbol: "00700", profit: 7800, day: Day.today.adding(-4), tag: tr("趋势")))
        for (i, (ago, held, symbol, cost, price)) in [
            (9, 0, "SPY 270115 C690", "3.2", "5.1"), (18, 3, "TSLA 270115 P430", "9.5", "4.1"), (27, 1, "NVDA 270115 C190", "4.4", "7.9"),
            (52, 12, "TSLA 270115 C480", "8", "3.6"), (95, 0, "SPY 270115 P660", "4.1", "4.9"), (130, 35, "AAPL 270115 C300", "6", "13.5"),
        ].enumerated() {
            for (kind, day, price) in [(Execution.Kind.buy, ago + held, cost), (.sell, ago, price)] {
                store.save(Execution(symbol: symbol, kind: kind, price: Decimal(string: price)!, quantity: Decimal(i % 2 + 1),
                                     multiplier: 100, day: Day.today.adding(-day)))
            }
        }
        let past = Day.today.adding(-3)
        let option = Instrument.Option(root: "AMD", year: past.year, month: past.month, day: past.day, call: true, strike: 160)
        store.save(Execution(symbol: option.name, kind: .buy, price: 2, quantity: 1, multiplier: 100, day: past.adding(-20)))
        return store
    }

    /// 编出来的走势：标普每天涨一点，1 美元兑 7.8 港币，TSLA 5 天前 1 拆 3。
    struct History: HistorySource {
        func series(_ symbol: String, from: Day) async -> PriceSeries? {
            let days = (0..<800).map { Day.today.adding($0 - 799) }
            return PriceSeries(days: days, values: days.indices.map {
                symbol == "HKD=X" ? 7.8 : symbol == "CNY=X" ? 7 : 5000 + Decimal($0) * 3 + Decimal($0 % 9) * 12
            })
        }

        func splits(_ symbol: String) async -> [SplitEvent]? {
            symbol == "TSLA" ? [SplitEvent(day: Day.today.adding(-5), ratio: 3)] : []
        }
    }

    /// `-ocr` 启动参数：画一张成交列表，走真正的识别流程。
    @MainActor static var sampleScreenshot: ScreenshotButton.Opened? {
        guard CommandLine.arguments.contains("-ocr") else { return nil }
        func line(_ a: String, _ b: String, _ size: CGFloat) -> some View {
            HStack { Text(a); Spacer(); Text(b) }.font(.system(size: size))
        }
        let page = VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: "成交记录").font(.system(size: 20)).padding(.bottom, 20)
            line("NVDA", "$9,525.00", 18)
            line("Buy 50 @ 190.50", "12/22/2026", 14).padding(.bottom, 26)
            line("NVDA", "$4,020.00", 18)
            line("Sell 20 @ 201.00", "12/23/2026", 14).padding(.bottom, 26)
        }
        .foregroundStyle(.black).padding(24).frame(width: 390).background(.white)
        let renderer = ImageRenderer(content: page)
        renderer.scale = 3
        return renderer.cgImage.flatMap { try? ScreenshotParser.read($0) }.map(ScreenshotButton.Opened.init)
    }

    @Sendable static func quote(_ symbol: String) async -> Quote? {
        let prices: [String: (Decimal, Decimal)] = ["NVDA": (191, 188), "AAPL": (345, 342), "TSLA": (441, 449),
                                                  "AAPL 270115 C350": (9.6, 9.1)]
        guard let (price, previous) = prices[symbol] else { return nil }
        return Quote(price: price, previousClose: previous, time: Date(), day: .today, currency: "USD")
    }

    @Sendable static func search(_ text: String) async -> [Listing] {
        [Listing(symbol: "NVDA", name: "英伟达", market: "美股"), Listing(symbol: "600519", name: "贵州茅台", market: "沪市"),
         Listing(symbol: "00700", name: "腾讯控股", market: "港股")]
            .filter { $0.symbol.hasPrefix(text.uppercased()) || $0.name.contains(text) }
    }

    /// `-import` 启动参数：直接打开一个示例文件的导入预览。
    static var sampleImport: ImportButton.Opened? {
        guard CommandLine.arguments.contains("-import") else { return nil }
        let csv = """
        "Date","Action","Symbol","Description","Quantity","Price","Fees & Comm","Amount"
        "12/22/2026","Sell","MSFT","MICROSOFT","30","$512.00","$0.02","$15,359.98"
        "12/18/2026","Qualified Dividend","MSFT","MICROSOFT","","","","$25.00"
        "12/10/2026","Sell","NFLX","NETFLIX","5","$95.00","","$475.00"
        "12/01/2026","Buy","MSFT","MICROSOFT","50","$498.00","","-$24,900.00"
        """
        return BrokerImport(data: Data(csv.utf8), fileName: "schwab.csv").map(ImportButton.Opened.init)
    }
}
#endif
