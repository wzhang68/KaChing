import Foundation
import Testing

@MainActor struct DividendTests {
    private func day(_ s: String) -> Day { Day(string: s)! }
    private func d(_ s: String) -> Decimal { Decimal(string: s)! }

    private let csv = """
    Date,Action,Symbol,Quantity,Price,Fees,Amount
    12/01/2026,Buy,KO,10,60,0,-600
    12/10/2026,Cash Dividend,KO,,,,5.10
    12/10/2026,Cash Dividend,KO,,,,5.10
    12/10/2026,NRA Tax Adj,KO,,,,-1.53
    12/11/2026,Qual Div Reinvest,KO,,,,4
    12/11/2026,Reinvest Shares,KO,0.05,80,,-4
    12/12/2026,Bank Interest,,,,,0.33

    """

    private func parse(_ text: String) throws -> BrokerImport.Result {
        try #require(BrokerImport(data: Data(text.utf8), fileName: "t.csv")).parse()
    }

    @Test func countsTowardTotalOnly() {
        let trades = [Trade(symbol: "KO", profit: 100, day: .today, tag: "趋势"), Trade(symbol: "KO", profit: -40, day: .today),
                      Trade(symbol: "KO", profit: 8, day: .today, dividend: true), Trade(symbol: "KO", profit: -2, day: .today, dividend: true)]
        let s = Stats(trades)
        #expect(s.total == 66 && s.dividends == 6 && s.count == 2 && s.winRate == 0.5)
        #expect(s.averageWin == 100 && s.averageLoss == -40)
        #expect(Analysis.daily(trades)[.today] == 66)
        #expect(Analysis.byTag(trades).reduce(0) { $0 + $1.stats.count } == 2 && Analysis.byTag(trades).allSatisfy { $0.stats.dividends == 0 })
    }

    @Test func importsOnceAndUndoes() throws {
        let r = try parse(csv)
        #expect(r.dividends.map(\.profit).sorted() == [d("-1.53"), 4, d("5.1"), d("5.1")])
        #expect(r.executions.count == 2 && r.skipped == [.other: 1])
        let store = TradeStore(folder: nil)
        var plan = store.plan(r.executions, dividends: r.dividends)
        #expect(plan.freshDividends.count == 4 && plan.duplicates == 0)
        store.save(plan.fresh, dividends: plan.freshDividends)
        #expect(Stats(store.trades).total == d("12.67") && store.batches.map(\.count) == [6])

        plan = store.plan(try parse(csv).executions, dividends: try parse(csv).dividends)
        #expect(plan.fresh.isEmpty && plan.freshDividends.isEmpty && plan.duplicates == 6)

        store.delete(store.batches[0])
        #expect(store.trades.isEmpty && store.executions.isEmpty && store.batches.isEmpty)
        plan = store.plan(r.executions, dividends: r.dividends)
        #expect(plan.removed.count == 2 && plan.removedDividends.count == 4 && plan.freshDividends.isEmpty)
    }

    /// 手动记过的同一笔分红，导入时不重复；同一天的手动分红也不会被当成重复的盈亏。
    @Test func matchesManualDividend() throws {
        let store = TradeStore(folder: nil)
        store.save(Trade(symbol: "KO", profit: 4, day: day("2026-12-11"), dividend: true))
        let r = try parse(csv + "12/11/2026,Sell,KO,1,70,0,70\n")
        let plan = store.plan(r.executions, dividends: r.dividends)
        #expect(plan.duplicates == 1 && plan.freshDividends.count == 3 && plan.overlaps.isEmpty)
    }

    @Test func recognizesBrokerWording() throws {
        let yes = ["CDIV", "MDIV", "DTAX", "DFEE", "Qualified Dividend", "Non-Qualified Div", "Foreign Tax Paid", "ADR Mgmt Fee", "股息入账", "股息红利税补缴", "派息", "紅利入賬"]
        let no = ["INT", "ACH", "Journal", "银证转账", "DIVISION TRANSFER"]
        func parsed(_ action: String) throws -> Int { try parse("Date,Action,Symbol,Quantity,Price,Amount\n12/10/2026,\(action),KO,,,1\n").dividends.count }
        #expect(try yes.filter { try parsed($0) != 1 } == [])
        #expect(try no.filter { try parsed($0) != 0 } == [])
    }

    /// 以前的文件没有这些字段；旧版 App 也要能读新文件。
    @Test func staysCompatible() throws {
        let old = #"[{"id":"00000000-0000-0000-0000-000000000001","symbol":"KO","profit":5,"day":"2026-12-10","note":"","createdAt":0,"updatedAt":0,"deleted":false}]"#
        let trades: [Trade] = try Records.decode(Data(old.utf8))
        #expect(trades.count == 1 && !trades[0].isDividend)
        let plain = String(decoding: try Records.encode(trades), as: UTF8.self)
        #expect(!plain.contains("dividend") && !plain.contains("batch"))
        let again: [Trade] = try Records.decode(Records.encode([Trade(symbol: "KO", profit: 5, day: .today, dividend: true, batch: "a")]))
        #expect(again[0].isDividend && again[0].batch == "a")
    }
}
