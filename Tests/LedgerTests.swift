import Foundation
import Testing

func d(_ s: String) -> Decimal { Decimal(string: s)! }

private func ex(_ kind: Execution.Kind, _ q: Decimal, _ p: Decimal, _ day: String, fee: Decimal = 0,
                symbol: String = "A", multiplier: Decimal = 1, at: Double = 0) -> Execution {
    Execution(symbol: symbol, kind: kind, price: p, quantity: q, fee: fee, multiplier: multiplier,
              day: Day(string: day)!, createdAt: Date(timeIntervalSince1970: at))
}

struct LedgerTests {
    @Test func firstInFirstOut() {
        let l = Ledger([ex(.sell, 120, 15, "2026-01-03", fee: 3), ex(.buy, 100, 10, "2026-01-01", fee: 1), ex(.buy, 100, 12, "2026-01-02")])
        // 卖 120：100 股成本 1001，20 股成本 240；1800 - 1241 - 3
        #expect(l.closed.map(\.profit) == [556])
        #expect(l.positions.count == 1 && l.positions[0].quantity == 80 && l.positions[0].cost == 960)
        #expect(l.positions[0].averagePrice == 12)
        #expect(l.positions[0].profit(at: 13) == 80)
    }

    @Test func fullyClosedDisappears() {
        let l = Ledger([ex(.buy, 3, d("33.33"), "2026-01-01"), ex(.sell, 1, 40, "2026-01-02"), ex(.sell, 2, 40, "2026-01-03")])
        #expect(l.positions.isEmpty)
        #expect(l.closed.reduce(0) { $0 + $1.profit } == d("20.01"))
    }

    @Test func shortAndReversal() {
        var l = Ledger([ex(.sell, 100, 20, "2026-01-01", fee: 2)])
        #expect(l.positions[0].isShort && l.positions[0].profit(at: 15) == 498)
        l = Ledger([ex(.sell, 100, 20, "2026-01-01", fee: 2), ex(.buy, 150, 15, "2026-01-02", fee: 3)])
        #expect(l.closed[0].profit == 496) // 1998 - 1500 - 2
        #expect(l.positions[0].quantity == 50 && l.positions[0].cost == 751)
    }

    @Test func splitKeepsCost() {
        let l = Ledger([ex(.buy, 10, 1200, "2024-01-01"), ex(.split, 10, 0, "2024-06-10"), ex(.sell, 40, 130, "2024-07-01")])
        #expect(l.closed[0].profit == 400)
        #expect(l.positions[0].quantity == 60 && l.positions[0].averagePrice == 120)
    }

    @Test func optionMultiplier() {
        let l = Ledger([ex(.buy, 2, 3, "2026-01-01", multiplier: 100), ex(.sell, 1, d("4.5"), "2026-01-02", fee: 1, multiplier: 100)])
        #expect(l.closed[0].profit == 149)
        #expect(l.positions[0].profit(at: 5) == 200)
    }

    @Test func dayProfitUsesOpenPriceForNewLots() {
        let p = Ledger([ex(.buy, 10, 50, "2026-01-01"), ex(.buy, 10, 104, "2026-01-05")]).positions[0]
        let q = Quote(price: 105, previousClose: 100, time: Date(), day: Day(string: "2026-01-05"))
        #expect(p.dayProfit(q) == 60) // 10*(105-100) + 10*(105-104)
    }

    @Test func instruments() {
        for s in ["AAPL 01/15/2027 250.00 C", "-AAPL270115C250", "AAPL270115C00250000", "AAPL 1/15/2027 Call $250.00",
                  "AAPL 15JAN27 250 C", "AAPL 270115 C250"] {
            let n = Instrument.normalize(s)
            #expect(n.symbol == "AAPL 270115 C250" && n.multiplier == 100, "\(s)")
        }
        #expect(Instrument.quoteSymbol("AAPL 270115 C250") == "AAPL270115C00250000")
        #expect(Instrument.quoteSymbol("SPY 270115 P612.5") == "SPY270115P00612500")
        #expect(Instrument.normalize("us.nvda").symbol == "NVDA" && Instrument.normalize("AAPL.US").symbol == "AAPL")
        #expect(Instrument.normalize("HK.00700").symbol == "00700.HK")
        #expect(["00700", "00700.HK", "600519", "000001", "300750.SZ", "BRK.B", "AAPL", "贵州茅台"].map(Instrument.quoteSymbol)
                == ["0700.HK", "0700.HK", "600519.SS", "000001.SZ", "300750.SZ", "BRK-B", "AAPL", nil])
    }

    @Test func parsesYahoo() {
        let json = #"{"chart":{"result":[{"meta":{"currency":"USD","exchangeTimezoneName":"America/New_York","regularMarketTime":1798135201,"regularMarketPrice":345.67,"chartPreviousClose":342.42999}}],"error":null}}"#
        let q = Yahoo.parse(Data(json.utf8))
        #expect(q?.price == d("345.67") && q?.previousClose == d("342.43") && q?.day == Day(string: "2026-12-24"))
        #expect(Yahoo.parse(Data(#"{"chart":{"result":null}}"#.utf8)) == nil)
    }

    @MainActor @Test func quoteStoreKeepsManualPrices() async {
        let store = QuoteStore(file: nil) { $0 == "BAD" ? nil : Quote(price: 5, time: Date()) }
        store.setManual(9, for: "M")
        await store.refresh(["A", "M", "BAD"])
        #expect(store.quotes["A"]?.price == 5 && store.quotes["M"]?.price == 9 && store.missing == ["BAD"])
    }
}

struct ImportTests {
    private func parse(_ text: String) throws -> BrokerImport.Result {
        let file = try #require(BrokerImport(data: Data(text.utf8), fileName: "t.csv"))
        #expect(file.missing.isEmpty)
        return file.parse()
    }

    private func brief(_ r: BrokerImport.Result) -> [String] {
        r.executions.map { "\($0.day.string) \($0.kind.rawValue) \($0.symbol) \($0.quantity)@\($0.price)*\($0.multiplier) fee\($0.fee)" }
    }

    private func paid(_ r: BrokerImport.Result) -> [String] { r.dividends.map { "\($0.day.string) \($0.symbol) \($0.profit)" } }

    @Test func schwab() throws {
        let r = try parse("""
        "Transactions  for account Individual ...123 as of 12/24/2026"
        "Date","Action","Symbol","Description","Quantity","Price","Fees & Comm","Amount"
        "12/23/2026","Sell","NVDA","NVIDIA CORP","50","$190.10","$0.03","$9,504.97"
        "12/22/2026 as of 12/21/2026","Buy","NVDA","NVIDIA CORP","1,000","$180.50","","-$180,500.00"
        "12/20/2026","Buy to Open","AAPL 01/15/2027 250.00 C","CALL APPLE INC","2","$3.10","$1.32","-$621.32"
        "12/18/2026","Qualified Dividend","AAPL","APPLE INC","","","","$25.00"
        "12/15/2026","Reinvest Shares","VTI","VANGUARD","0.512","$300.00","","-$153.60"
        "12/10/2026","Stock Split","XYZ","XYZ","100","","",""
        "12/09/2026","Expired","AAPL 12/05/2026 200.00 P","PUT","1","","",""
        "Transactions Total","","","","","","","$1.00"
        """)
        #expect(brief(r) == ["2026-12-15 buy VTI 0.512@300*1 fee0", "2026-12-20 buy AAPL 270115 C250 2@3.1*100 fee1.32",
                             "2026-12-21 buy NVDA 1000@180.5*1 fee0", "2026-12-23 sell NVDA 50@190.1*1 fee0.03"])
        #expect(r.skipped == [.other: 1, .split: 1, .expired: 1])
        #expect(paid(r) == ["2026-12-18 AAPL 25"])
    }

    @Test func fidelity() throws {
        let r = try parse("""


        Run Date,Action,Symbol,Description,Type,Quantity,Price ($),Commission ($),Fees ($),Accrued Interest ($),Amount ($),Settlement Date
        12/23/2026,"YOU SOLD APPLE INC (AAPL) (Cash)",AAPL,"APPLE INC",Cash,-10,250.5,,0.02,,2504.98,12/24/2026
        12/22/2026,"YOU BOUGHT OPENING TRANSACTION CALL (AAPL)", -AAPL270115C250,"CALL (AAPL)",Margin,1,3,0.65,0.02,,-300.67,12/23/2026
        12/21/2026,"DIVIDEND RECEIVED APPLE INC (AAPL) (Cash)",AAPL,"APPLE INC",Cash,0,,,,,12.5,
        """)
        #expect(brief(r) == ["2026-12-22 buy AAPL 270115 C250 1@3*100 fee0.67", "2026-12-23 sell AAPL 10@250.5*1 fee0.02"])
        #expect(r.skipped.isEmpty && paid(r) == ["2026-12-21 AAPL 12.5"])
    }

    @Test func robinhood() throws {
        let r = try parse("""
        "Activity Date","Process Date","Settle Date","Instrument","Description","Trans Code","Quantity","Price","Amount"
        "12/23/2026","12/23/2026","12/24/2026","TSLA","Tesla
        CUSIP: 00000X000","Sell","5","$450.00","$2,250.00"
        "12/22/2026","12/22/2026","12/23/2026","TSLA","TSLA 1/15/2027 Call $500.00","BTO","1","$12.00","($1,200.04)"
        "12/21/2026","12/21/2026","12/21/2026","","ACH Deposit","ACH","","","$500.00"
        "12/20/2026","12/20/2026","12/21/2026","TSLA","TSLA 12/18/2026 Put $300.00","OEXP","1S","",""
        "12/19/2026","12/19/2026","12/19/2026","TSM","Cash Div: R/D 2026-12-11 P/D 2026-12-19 - 10 shares at 0.82","CDIV","","","$8.20"
        "12/19/2026","12/19/2026","12/19/2026","TSM","Foreign Tax","DTAX","","","($1.72)"
        "12/18/2026","12/18/2026","12/18/2026","","Interest Payment","INT","","","$3.10"
        """)
        #expect(brief(r) == ["2026-12-22 buy TSLA 270115 C500 1@12.0004*100 fee0", "2026-12-23 sell TSLA 5@450*1 fee0"])
        #expect(r.skipped == [.other: 2, .expired: 1])
        #expect(paid(r) == ["2026-12-19 TSM 8.2", "2026-12-19 TSM -1.72"])
    }

    /// Robinhood 没有手续费列，价格还会四舍五入：盈亏要和实际收付的金额一致。
    @MainActor @Test func usesAmountWhenThereIsNoFeeColumn() throws {
        let head = "Activity Date,Instrument,Description,Trans Code,Quantity,Price,Amount\n"
        let r = try parse(head + """
        12/23/2026,ABC,ABC,Sell,333.333,$10.13,"$3,375.21"
        12/22/2026,ABC,ABC,Buy,333.333,$10.12,"($3,374.99)"
        12/21/2026,XYZ,XYZ,Sell,2,$50.00,$99.50
        12/20/2026,XYZ,XYZ,Buy,2,$40.00,($80.00)
        12/19/2026,ODD,ODD,Buy,2,$40.00,($560.00)
        12/18/2026,TINY,TINY,Sell,"7,654,321.123",$0.00001,$98.76
        12/17/2026,TINY,TINY,Buy,"7,654,321.123",$0.00001,($87.65)
        """)
        let ledger = Ledger(r.executions)
        func profit(_ s: String) -> Double { NSDecimalNumber(decimal: ledger.closed.filter { $0.symbol == s }.reduce(0) { $0 + $1.profit }).doubleValue }
        #expect(abs(profit("ABC") - 0.22) < 0.0001 && profit("XYZ") == 19.5)
        #expect(abs(profit("TINY") - 11.11) < 0.001)
        #expect(r.executions.first { $0.symbol == "XYZ" && $0.kind == .sell }?.fee == d("0.5"))
        #expect(r.executions.first { $0.symbol == "ODD" }?.price == 40)
        // 手动按整分价格记过的，仍然认得出是同一笔。
        let store = TradeStore(folder: nil)
        store.save([Execution(symbol: "ABC", kind: .buy, price: d("10.12"), quantity: d("333.333"), day: Day(string: "2026-12-22")!)])
        #expect(store.plan(r.executions).duplicates == 1)
    }

    @Test func interactiveBrokers() throws {
        let r = try parse("""
        Statement,Header,Field Name,Field Value
        Statement,Data,Title,Activity Statement
        Trades,Header,DataDiscriminator,Asset Category,Currency,Symbol,Date/Time,Quantity,T. Price,C. Price,Proceeds,Comm/Fee,Basis,Realized P/L,MTM P/L,Code
        Trades,Data,Order,Stocks,USD,MSFT,"2026-12-01, 10:31:05",100,400.5,401,-40050,-1,40051,0,50,O
        Trades,Data,Order,Stocks,USD,MSFT,"2026-12-02, 09:45:00",-40,410,411,16400,-1.02,-16020.4,378.58,-40,C
        Trades,SubTotal,,Stocks,USD,MSFT,,60,,,-23650,-2.02,24030.6,378.58,10,
        Trades,Data,Order,Equity and Index Options,USD,AAPL 15JAN27 250 C,"2026-12-03, 11:00:00",-1,3.2,3.1,320,-0.7,-319.3,0,10,O
        Trades,Data,Order,Forex,USD,EUR.USD,"2026-12-03, 11:00:00",1000,1.1,,-1100,-2,,,0,
        """)
        #expect(brief(r) == ["2026-12-01 buy MSFT 100@400.5*1 fee1", "2026-12-02 sell MSFT 40@410*1 fee1.02",
                             "2026-12-03 sell AAPL 270115 C250 1@3.2*100 fee0.7"])
    }

    @Test func webull() throws {
        let r = try parse("""
        Name,Symbol,Side,Status,Filled,Total Qty,Price,Avg Price,Time-in-Force,Placed Time,Filled Time
        AMD Inc,AMD,Sell,Filled,10,10,@150.00,151.20,DAY,12/23/2026 13:01:02 EST,12/23/2026 13:01:05 EST
        AMD Inc,AMD,Buy,Filled,10,10,@140.00,139.90,DAY,12/23/2026 09:31:02 EST,12/23/2026 09:31:05 EST
        AMD Inc,AMD,Buy,Cancelled,0,10,@100.00,,DAY,12/22/2026 09:31:02 EST,
        """)
        #expect(brief(r) == ["2026-12-23 buy AMD 10@139.9*1 fee0", "2026-12-23 sell AMD 10@151.2*1 fee0"])
        #expect(r.skipped == [.cancelled: 1])
    }

    @Test func chineseBrokerInGBK() throws {
        let text = "成交日期\t证券代码\t证券名称\t买卖标志\t成交数量\t成交价格\t成交金额\t佣金\t印花税\t过户费\n"
            + "20261222\t=\"600519\"\t贵州茅台\t证券买入\t100\t1500.00\t150000.00\t45.00\t0.00\t1.50\n"
            + "20261223\t=\"600519\"\t贵州茅台\t证券卖出\t100\t1526.75\t152675.00\t45.80\t76.34\t1.53\n"
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let data = try #require(text.data(using: gb))
        let file = try #require(BrokerImport(data: data, fileName: "a.csv"))
        #expect(brief(file.parse()) == ["2026-12-22 buy 600519 100@1500*1 fee46.5", "2026-12-23 sell 600519 100@1526.75*1 fee123.67"])
    }

    @Test func manualMappingAndSignedQuantity() throws {
        var file = try #require(BrokerImport(data: Data("when,what,many,cost each\n25/12/2025,AAPL,-5,10\n03/12/2025,AAPL,5,8\nx,AAPL,5,8\n".utf8), fileName: "t"))
        #expect(!file.missing.isEmpty)
        file.mapping = [.date: 0, .symbol: 1, .quantity: 2, .price: 3]
        let r = file.parse()
        #expect(brief(r) == ["2025-12-03 buy AAPL 5@8*1 fee0", "2025-12-25 sell AAPL 5@10*1 fee0"])
        #expect(r.skipped == [.unreadable: 1] && r.examples == ["x | AAPL | 5 | 8"])
    }

    @Test func dates() {
        func day(_ s: String) -> String? { BrokerImport.date(s, dayFirst: false)?.0.string }
        #expect(["20261224;103105", "2026-12-24T14:31:00Z", "Dec 24, 2026", "24-Dec-26", "12/24/26", "2026年12月24日"].map(day)
                == Array(repeating: "2026-12-24", count: 6))
        #expect(day("2/30/2026") == nil && day("Total") == nil)
    }

    @Test func rejectsJunk() {
        #expect(BrokerImport(data: Data("hello".utf8), fileName: "x") == nil)
        #expect(BrokerImport(data: Data(), fileName: "x") == nil)
    }

    @MainActor @Test func reimportUndoAndWarnings() throws {
        let store = TradeStore(folder: nil)
        let csv = "Date,Action,Symbol,Quantity,Price\n12/02/2026,Buy,A,10,5\n12/02/2026,Buy,A,10,5\n12/03/2026,Sell,A,20,6\n12/03/2026,Sell,B,1,6\n"
        store.save(Trade(symbol: "A", profit: 20, day: Day(string: "2026-12-03")!))
        let first = try parse(csv).executions
        var plan = store.plan(first)
        #expect(plan.fresh.count == 4 && plan.oversold == ["B"] && plan.overlaps.count == 1)
        store.save(plan.fresh)
        #expect(store.trades.map(\.profit) == [20, 20] && store.positions.map(\.symbol) == ["B"])

        // 下个月导出的文件包含旧记录，只新增没有的。
        plan = store.plan(try parse(csv + "12/04/2026,Buy,B,1,5\n").executions)
        #expect(plan.fresh.count == 1 && plan.duplicates == 4)

        #expect(store.batches.map(\.items.count) == [4])
        store.delete(store.batches[0].items)
        #expect(store.executions.isEmpty && store.trades.count == 1)
        plan = store.plan(first)
        #expect(plan.fresh.isEmpty && plan.removed.count == 4)
        store.save(plan.removed)
        #expect(store.executions.count == 4)
    }

    @MainActor @Test func exportedCSVImportsBack() throws {
        let store = TradeStore(folder: nil)
        store.save([Execution(symbol: "AAPL 270115 C250", kind: .buy, price: 3, quantity: 2, fee: 1, multiplier: 100, tag: "财报", day: Day(string: "2026-12-01")!),
                    Execution(symbol: "NVDA", kind: .sell, price: d("190.5"), quantity: 5, day: Day(string: "2026-12-02")!)])
        let r = try parse(Records.csv(store.executions))
        #expect(brief(r) == ["2026-12-01 buy AAPL 270115 C250 2@3*100 fee1", "2026-12-02 sell NVDA 5@190.5*1 fee0"])
        #expect(r.executions[0].tag == "财报" && r.executions.allSatisfy { $0.currency == nil })
        // 内容相同的就是同一笔，哪怕原来是手动记的。
        let plan = store.plan(r.executions)
        #expect(plan.fresh.isEmpty && plan.duplicates == 2)
    }
}
