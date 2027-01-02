import Foundation
import Testing

/// 多个券商账户：各算各的持仓和成本。
@MainActor struct AccountTests {
    private func day(_ s: String) -> Day { Day(string: s)! }

    private func flow(_ symbol: String, _ kind: Execution.Kind, _ quantity: Decimal, _ price: Decimal, _ date: String,
                      _ account: String?) -> Execution {
        Execution(symbol: symbol, kind: kind, price: price, quantity: quantity, multiplier: Instrument.normalize(symbol).multiplier,
                  day: day(date), account: account)
    }

    /// 每个测试用自己的设置，互不影响，也不碰真实设置。
    private func store(_ folder: URL? = nil, _ settings: UserDefaults = MemoryDefaults()) -> TradeStore {
        TradeStore(folder: folder, defaults: settings)
    }

    private let csv = """
    Date,Action,Symbol,Quantity,Price,Fees,Amount
    12/01/2026,Buy,KO,10,60,0,-600
    12/05/2026,Sell,KO,4,65,0,260
    12/10/2026,Cash Dividend,KO,,,,5.10

    """

    private func parse(_ text: String) throws -> BrokerImport.Result {
        try #require(BrokerImport(data: Data(text.utf8), fileName: "t.csv")).parse()
    }

    @Test func sameStockIsKeptApart() {
        let list = [flow("AAPL", .buy, 10, 100, "2026-01-02", "A"), flow("AAPL", .buy, 10, 200, "2026-01-03", "B"),
                    flow("AAPL", .sell, 10, 150, "2026-01-05", "B")]
        let ledger = Ledger(list)
        // 卖的是 B 账户 200 买的那批，亏 500；混在一起先进先出会算成赚 500。
        #expect(ledger.closed.map(\.profit) == [-500] && ledger.closed[0].account == "B")
        #expect(ledger.positions.map(\.account) == ["A"] && ledger.positions[0].averagePrice == 100)
        #expect(Ledger(list.map { var e = $0; e.account = nil; return e }).closed.map(\.profit) == [500])
        // 没分账户的和分了账户的也不混。
        let mixed = Ledger([flow("KO", .buy, 1, 10, "2026-01-02", nil), flow("KO", .sell, 1, 12, "2026-01-03", "A")])
        #expect(mixed.closed.isEmpty && Set(mixed.positions.map(\.quantity)) == [1, -1])
        #expect(Set(mixed.positions.map(\.id)).count == 2)
    }

    @Test func sameFileGoesIntoTwoAccounts() throws {
        let r = try parse(csv), s = store()
        func plan(_ account: String?) -> TradeStore.ImportPlan {
            s.plan(r.executions.map { $0.imported(into: account) }, dividends: r.dividends.map { $0.imported(into: account) })
        }
        func save(_ p: TradeStore.ImportPlan) { s.save(p.fresh, dividends: p.freshDividends) }
        save(plan("A"))
        #expect(s.allExecutions.count == 2 && s.allTrades.count == 2)
        // 同一份文件再导进同一个账户：全是重复。
        #expect(plan("A").duplicates == 3 && plan("A").fresh.isEmpty && plan("A").freshDividends.isEmpty)
        // 导进另一个账户：两边一模一样的成交是两笔。
        #expect(plan("B").fresh.count == 2 && plan("B").freshDividends.count == 1 && plan("B").duplicates == 0)
        save(plan("B"))
        #expect(s.allExecutions.count == 4 && Set(s.allExecutions.map(\.id)).count == 4)
        #expect(s.allPositions.map(\.quantity) == [6, 6] && s.allTrades.filter { !$0.isDividend }.map(\.profit) == [20, 20])
        #expect(s.accounts == ["A", "B"] && s.accountCounts == ["A": 3, "B": 3])
        // 没选账户时编号和以前一样，老用户重复导入仍然认得出。
        #expect(r.executions.map { $0.imported(into: nil).id } == r.executions.map(\.id))
    }

    @Test func oldRecordsMoveIntoAnAccount() throws {
        let r = try parse(csv), s = store()
        s.save(r.executions, dividends: r.dividends)
        s.save(Trade(symbol: "NVDA", profit: 50, day: day("2026-12-02")))
        #expect(s.accounts.isEmpty && s.accountCounts == [nil: 4])
        s.addAccount("主账户")
        s.addAccount("主账户")
        #expect(s.accounts == ["主账户"] && s.accountCounts["主账户"] == nil)
        let ids = Set(s.allExecutions.map(\.id))
        s.moveAccount(nil, to: "主账户")
        #expect(s.accountCounts == ["主账户": 4] && Set(s.allExecutions.map(\.id)) == ids)
        #expect(s.allTrades.allSatisfy { $0.account == "主账户" } && s.allPositions.map(\.account) == ["主账户"])
        // 归进去之后再导同一份文件到这个账户，仍然全是重复。
        let again = s.plan(r.executions.map { $0.imported(into: "主账户") }, dividends: r.dividends.map { $0.imported(into: "主账户") })
        #expect(again.duplicates == 3 && again.fresh.isEmpty && again.freshDividends.isEmpty)
        // 改名：记录跟着走，正在看的账户也跟着走。
        s.scope = .account("主账户")
        s.lastAccount = "主账户"
        s.moveAccount("主账户", to: "Robinhood")
        #expect(s.accounts == ["Robinhood"] && s.scope == .account("Robinhood") && s.lastAccount == "Robinhood")
        #expect(s.trades.count == 3 && s.executions.count == 2)
        // 没有记录的账户可以删，有记录的删不掉。
        s.addAccount("空的")
        s.removeAccount("Robinhood")
        s.removeAccount("空的")
        #expect(s.accounts == ["Robinhood"])
    }

    @Test func scopeShowsOneAccount() {
        let s = store()
        s.save([flow("AAPL", .buy, 10, 100, "2026-01-02", "A"), flow("AAPL", .sell, 5, 120, "2026-01-05", "A"),
                flow("AAPL", .buy, 3, 90, "2026-01-02", "B"), flow("TSLA", .buy, 1, 300, "2026-01-02", nil)])
        s.save(Trade(symbol: "KO", profit: 7, day: day("2026-01-06"), dividend: true, account: "B"))
        #expect(s.scope == .all && s.trades.count == 2 && s.positions.count == 3 && s.executions.count == 4)
        #expect(s.defaultAccount == nil)
        s.scope = .account("A")
        #expect(s.trades.map(\.profit) == [100] && s.positions.map(\.quantity) == [5] && s.executions.count == 2)
        #expect(s.defaultAccount == "A")
        s.scope = .account("B")
        #expect(s.trades.map(\.profit) == [7] && s.positions.map(\.quantity) == [3])
        s.scope = .account(nil)
        #expect(s.trades.isEmpty && s.positions.map(\.symbol) == ["TSLA"] && s.defaultAccount == nil)
        // 全部记录不受影响；按账户找持仓也不受影响。
        #expect(s.allTrades.count == 2 && s.position("AAPL", account: "A")?.quantity == 5 && s.position("AAPL", account: nil) == nil)
        // 试算卖出：只和同一账户的持仓配对。
        #expect(s.preview(flow("AAPL", .sell, 3, 100, "2026-01-07", "B"))?.profit == 30)
        #expect(s.preview(flow("AAPL", .sell, 3, 100, "2026-01-07", "A"))?.profit == 0)
        #expect(s.preview(flow("AAPL", .sell, 3, 100, "2026-01-07", nil)) == nil)
        // 没分账户的记录都归走以后，自动回到全部。
        s.moveAccount(nil, to: "A")
        #expect(s.scope == .account("A") && s.positions.count == 2)
        s.scope = .all
        s.lastAccount = "B"
        #expect(s.defaultAccount == "B")
        s.lastAccount = "不存在"
        #expect(s.defaultAccount == nil)
    }

    @Test func settingsSurviveRestart() throws {
        let dir = URL.temporaryDirectory.appending(path: "account-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = MemoryDefaults()
        var s = store(dir, settings)
        s.addAccount("B")
        s.save([flow("AAPL", .buy, 10, 100, "2026-01-02", "A")])
        s.scope = .account("A")
        s.lastAccount = "B"
        s = store(dir, settings)
        #expect(s.accounts == ["A", "B"] && s.scope == .account("A") && s.lastAccount == "B")
        #expect(s.positions.map(\.account) == ["A"] && s.executions.first?.account == "A")
        // 看的账户不在了，就回到全部。
        s.delete(s.allExecutions)
        #expect(s.scope == .all && s.accounts == ["B"])
        TradeStore.forgetAccountSettings(settings)
        #expect(store(dir, settings).accounts.isEmpty)
    }

    @Test func expiredOptionsAreConfirmedPerAccount() {
        let s = store(), option = "AAPL 260116 C250"
        s.save([flow(option, .buy, 1, 3, "2026-01-02", "A"), flow(option, .buy, 2, 4, "2026-01-02", "B")])
        let found = s.suggestions(splits: [:], today: day("2026-02-01"))
        #expect(found.map(\.account) == ["A", "B"] && Set(found.map(\.id)).count == 2)
        s.accept(found[0])
        #expect(s.allTrades.map(\.profit) == [-300] && s.allTrades[0].account == "A")
        #expect(s.suggestions(splits: [:], today: day("2026-02-01")).map(\.account) == ["B"])
        // 行权拿到的股票也进同一个账户。
        s.accept(found[1], exercised: true)
        #expect(s.position("AAPL", account: "B")?.quantity == 200 && s.position("AAPL", account: "A") == nil)
        // 只看一个账户时，只提示这个账户的。
        s.save([flow("TSLA 260116 P300", .buy, 1, 5, "2026-01-02", "A")])
        s.scope = .account("B")
        #expect(s.suggestions(splits: [:], today: day("2026-02-01")).isEmpty)
        s.scope = .account("A")
        #expect(s.suggestions(splits: [:], today: day("2026-02-01")).count == 1)
    }

    @Test func splitsAreConfirmedPerAccount() {
        let list = [flow("NVDA", .buy, 10, 1000, "2026-01-02", "A"), flow("NVDA", .buy, 5, 1000, "2026-01-02", nil)]
        let event = SplitEvent(day: day("2026-01-10"), ratio: 10)
        let found = Suggestion.find(executions: list, positions: Ledger(list).positions, splits: ["NVDA": [event]],
                                    today: day("2026-02-01")) { _ in false }
        #expect(found.map(\.account) == [nil, "A"] && Set(found.map(\.id)).count == 2)
        // 没分账户的编号和加账户功能之前一样，以前确认或忽略过的不会再问。
        #expect(found[0].id == Execution.stableID("split|NVDA|2026-01-10"))
        let after = Ledger(list + found[1].executions())
        #expect(after.positions.first { $0.account == "A" }?.quantity == 100 && after.positions.first { $0.account == nil }?.quantity == 5)
    }

    @Test func olderVersionsDoNotEraseTheAccount() throws {
        let e = flow("AAPL", .buy, 1, 100, "2026-01-02", "A")
        // 旧版本读进来再写出去，账户字段就没了，其余一样。
        var stripped = e
        stripped.account = nil
        #expect(Records.merge([[e], [stripped]]) == [e] && Records.merge([[stripped], [e]]) == [e])
        // 真的改过（时间更新）的还是以新的为准。
        stripped.updatedAt = e.updatedAt.addingTimeInterval(1)
        #expect(Records.merge([[e], [stripped]]) == [stripped])
        // 旧文件里没有这个字段，照样读得出来。
        let old = try JSONSerialization.jsonObject(with: Records.encode([stripped])) as! [[String: Any]]
        #expect(old[0]["account"] == nil)
        let back: [Execution] = try Records.decode(JSONSerialization.data(withJSONObject: old))
        #expect(back.count == 1 && back[0].account == nil && back[0].symbol == "AAPL")
    }

    @Test func exportKeepsAccounts() throws {
        let s = store()
        s.save([flow("AAPL", .buy, 10, 100, "2026-01-02", "A"), flow("AAPL", .buy, 10, 200, "2026-01-03", "B"),
                flow("AAPL", .sell, 10, 150, "2026-01-05", "B"), flow("KO", .buy, 1, 60, "2026-01-05", nil)])
        let text = Records.csv(s.allExecutions)
        #expect(text.contains("2026-01-05,AAPL,卖出,10,150,0,USD,,,B"))
        #expect(Records.csv(s.allTrades).contains(",交易,B"))
        // 导出的流水再导回来，各行回到各自的账户，盈亏不变。
        let r = try parse(text)
        #expect(r.executions.map(\.account) == ["A", "B", "B", nil])
        let fresh = store()
        fresh.save(r.executions.map { $0.imported(into: $0.account ?? "C") })
        #expect(fresh.accounts == ["A", "B", "C"] && fresh.allTrades.map(\.profit) == [-500])
        #expect(s.plan(r.executions.map { $0.imported(into: $0.account) }).duplicates == 4)
    }
}
