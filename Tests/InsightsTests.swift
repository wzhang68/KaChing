import Foundation
import Testing

struct InsightsTests {
    private func day(_ s: String) -> Day { Day(string: s)! }
    private func trade(_ symbol: String, _ profit: Decimal, _ d: String, dividend: Bool? = nil) -> Trade {
        Trade(symbol: symbol, profit: profit, day: day(d), dividend: dividend)
    }

    private var trades: [Trade] {
        [trade("NVDA", 100, "2026-01-05"), trade("NVDA 260116 C150", -300, "2026-01-16"), trade("KO", 50, "2026-01-20"),
         trade("TSLA 260320 P200", 80, "2026-03-02"), trade("TSLA", -20, "2026-03-03"), trade("TSLA", -10, "2026-03-04"),
         trade("KO", 7, "2026-03-05", dividend: true), trade("AMD", 0, "2025-12-31")]
    }

    @Test func answersTheBasics() {
        let r = Insights(trades, holdings: [:])
        #expect(r.stats.total == -93 && r.stats.count == 7 && r.stats.winRate == 0.5)
        #expect(r.best?.profit == 100 && r.worst?.symbol == "NVDA 260116 C150")
        // (100 + 50 + 80) / 3 ÷ (300 + 20 + 10) / 3
        #expect(abs(r.payoff! - 230.0 / 330) < 1e-9)
        #expect(r.winStreak == 2 && r.loseStreak == 2)
        #expect(r.drawdown == 300)
    }

    /// 期权算在正股名下；分红算进那只股票的收益。
    @Test func ranksByUnderlying() {
        let r = Insights(trades, holdings: [:])
        #expect(r.winners.map(\.symbol) == ["KO", "TSLA"] && r.winners.map(\.stats.total) == [57, 50])
        #expect(r.losers.map(\.symbol) == ["NVDA"] && r.losers[0].stats.total == -200)
    }

    @Test func splitsStocksAndOptions() {
        #expect(Asset.option.filter(trades).count == 2 && Asset.stock.filter(trades).count == 6 && Asset.all.filter(trades).count == 8)
        let r = Insights(trades, holdings: [:])
        #expect(r.assets.map(\.stats.count) == [5, 2] && r.assets.map(\.stats.winRate) == [0.5, 0.5])
        #expect(r.options.map(\.stats.total) == [-300, 80])
    }

    @Test func fillsEmptyMonths() {
        let r = Insights(trades, holdings: [:])
        #expect(r.months.map(\.day.string) == ["2025-12-01", "2026-01-01", "2026-02-01", "2026-03-01"])
        #expect(r.months.map(\.daily) == [0, -150, 0, 57] && r.months.last?.total == r.stats.total)
    }

    @Test func offersPastYears() {
        let today = day("2027-01-01")
        #expect(Span.choices(trades, today: today).prefix(4) == [.period(.all), .period(.year), .year(2026), .year(2025)])
        #expect(Span.choices([], today: today).count == 4)
        #expect(Span.year(2026).filter(trades, today: today).count == 7)
        #expect(Span.period(.year).filter(trades, today: today).isEmpty)
    }

    /// 持有天数从最早的开仓算；卖出开仓的是卖方。
    @Test func knowsHoldingTimeAndSide() {
        func e(_ symbol: String, _ kind: Execution.Kind, _ q: Decimal, _ p: Decimal, _ d: String) -> Execution {
            Execution(symbol: symbol, kind: kind, price: p, quantity: q, multiplier: symbol.contains(" ") ? 100 : 1, day: day(d))
        }
        let ledger = Ledger([
            e("KO", .buy, 10, 60, "2026-03-01"), e("KO", .buy, 10, 61, "2026-03-05"), e("KO", .sell, 15, 70, "2026-03-08"),
            e("KO", .sell, 5, 50, "2026-06-01"), e("SPY 260320 P500", .sell, 1, 3, "2026-03-10"), e("SPY 260320 P500", .buy, 1, 1, "2026-03-10"),
        ])
        let r = Insights(ledger.closed + [trade("AMD", 5, "2026-03-01")], holdings: ledger.holdings)
        #expect(ledger.closed.map { ledger.holdings[$0.id]! } == [Holding(days: 7, short: false), Holding(days: 0, short: true), Holding(days: 88, short: false)])
        #expect(r.holding.count == 3 && r.holding.map(\.stats.total) == [200, 145, -55])
        #expect(r.options.map(\.stats.total) == [200] && r.sides.map(\.stats.total) == [200])
    }

    @Test func emptyIsFine() {
        let r = Insights([], holdings: [:])
        #expect(r.stats.count == 0 && r.months.isEmpty && r.best == nil && r.payoff == nil && r.holding.isEmpty)
        let onlyWins = Insights([trade("KO", 5, "2026-03-01")], holdings: [:])
        #expect(onlyWins.payoff == nil && onlyWins.losers.isEmpty && onlyWins.drawdown == 0 && onlyWins.months.count == 1)
    }
}
