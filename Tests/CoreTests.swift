import Foundation
import Testing

private func trade(_ symbol: String, _ profit: Decimal, _ day: String) -> Trade {
    Trade(symbol: symbol, profit: profit, day: Day(string: day)!)
}

private func tempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// 只存在内存里的设置：测试不往电脑上写设置文件。
final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private var values: [String: Any] = [:]
    init() { super.init(suiteName: nil)! }
    override func object(forKey key: String) -> Any? { values[key] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values[key] = nil }
}

struct CoreTests {
    let en = Locale(identifier: "en_US")

    @Test func parsesNumbers() {
        #expect(parseDecimal("1,234.56", locale: en) == Decimal(string: "1234.56"))
        #expect(parseDecimal("-80", locale: en) == -80)
        #expect(parseDecimal("１２．５", locale: en) == Decimal(string: "12.5"))
        #expect(parseDecimal("1,5", locale: Locale(identifier: "de_DE")) == Decimal(string: "1.5"))
        for bad in ["", "-", "12abc", "1.2.3", "."] { #expect(parseDecimal(bad, locale: en) == nil) }
    }

    @Test func fillProfit() {
        let f = Fill(buy: 180, sell: Decimal(string: "195.5")!, quantity: 100, fee: 2)
        #expect(f.profit == 1548)
        #expect(abs(f.rate! - 0.086) < 1e-9)
    }

    @Test func jsonKeepsExactDecimals() throws {
        var t = trade("AAPL", Decimal(string: "123456789.07")!, "2026-02-03")
        t.fill = Fill(buy: Decimal(string: "0.1")!, sell: Decimal(string: "0.3")!, quantity: 3, fee: 0)
        let back: [Trade] = try Records.decode(Records.encode([t]))
        #expect(back == [t])
    }

    @Test func periods() {
        let today = Day(string: "2026-12-24")! // 周四
        #expect(Period.week.start(today: today) == Day(string: "2026-12-21"))
        let list = [trade("A", 1, "2026-12-21"), trade("A", 1, "2026-12-20"),
                    trade("A", 1, "2026-11-30"), trade("A", 1, "2025-12-31")]
        #expect(Period.allCases.map { $0.filter(list, today: today).count } == [1, 2, 3, 4])
    }

    @Test func stats() {
        let s = Stats([trade("A", 300, "2026-01-01"), trade("A", 100, "2026-01-01"),
                       trade("B", -50, "2026-01-02"), trade("B", 0, "2026-01-02")])
        #expect(s.total == 350 && s.count == 4)
        #expect(s.winRate == 2.0 / 3.0)
        #expect(s.averageWin == 200 && s.averageLoss == -50)
        #expect(Stats([]).winRate == nil)
    }

    @Test func curveFillsQuietDays() {
        let points = Analysis.curve([trade("A", 100, "2026-01-02"), trade("A", -30, "2026-01-04")],
                                    from: Day(string: "2026-01-01"), today: Day(string: "2026-01-05")!)
        #expect(points.map(\.total) == [0, 0, 100, 100, 70, 70])
    }

    @Test func monthWeeksStartOnMonday() {
        let weeks = Analysis.weeks(Day(string: "2026-12-24")!) // 12/1 是周二
        #expect(weeks.count == 5 && weeks.allSatisfy { $0.count == 7 })
        #expect(weeks[0][0] == nil && weeks[0][1]?.day == 1 && weeks[4][3]?.day == 31 && weeks[4][4] == nil)
        #expect(Analysis.weeks(Day(string: "2027-02-01")!).count == 4) // 正好四周
    }

    @Test func csvEscapes() {
        var t = trade("AAPL", -5, "2026-01-02")
        t.note = "追高, \"冲动\""
        #expect(Records.csv([t]).contains("2026-01-02,AAPL,-5,,,,,USD,,\"追高, \"\"冲动\"\"\""))
    }

    @Test func mergeKeepsLatest() {
        let old = trade("A", 1, "2026-01-01")
        var new = old
        new.profit = 2
        new.updatedAt = old.updatedAt.addingTimeInterval(1)
        #expect(Records.merge([[old], [new]]) == [new])
        #expect(Records.merge([[new], [old]]) == [new])
    }

    @Test func twoDevicesExchange() throws {
        let folder = try tempDir()
        let a = trade("A", 1, "2026-01-01"), b = trade("B", 2, "2026-01-02")
        _ = try SyncFolder.exchange([a], kind: "trades", folder: folder, deviceID: "phone")
        let mac = try SyncFolder.exchange([b], kind: "trades", folder: folder, deviceID: "mac")
        #expect(Set(mac.records.map(\.symbol)) == ["A", "B"])

        // Mac 上删掉 A，手机不能把它带回来。
        var gone = a
        gone.deleted = true
        gone.updatedAt = a.updatedAt.addingTimeInterval(1)
        _ = try SyncFolder.exchange(Records.merge([mac.records, [gone]]), kind: "trades", folder: folder, deviceID: "mac")
        let phone = try SyncFolder.exchange([a], kind: "trades", folder: folder, deviceID: "phone")
        #expect(phone.records.filter { !$0.deleted }.map(\.symbol) == ["B"])

        try Data("oops".utf8).write(to: folder.appending(path: "trades-x.json"))
        let r = try SyncFolder.exchange(phone.records, kind: "trades", folder: folder, deviceID: "phone")
        #expect(r.unreadable == ["trades-x.json"] && r.records == phone.records)
    }

    @MainActor @Test func storePersistsAndSyncs() async throws {
        let dir = try tempDir(), folder = try tempDir()
        let settings = ["phone": MemoryDefaults(), "mac": MemoryDefaults()]
        func make(_ name: String) -> TradeStore { TradeStore(folder: dir.appending(path: name), defaults: settings[name]!) }
        func settle(_ s: TradeStore) async throws {
            for _ in 0..<100 where s.syncState == .syncing { try await Task.sleep(for: .milliseconds(20)) }
        }
        let phone = make("phone"), mac = make("mac")
        let a = trade("AAPL", 10, "2026-01-01")
        phone.save(a)
        try phone.setSyncFolder(folder); try await settle(phone)
        try mac.setSyncFolder(folder); try await settle(mac)
        #expect(mac.trades.map(\.symbol) == ["AAPL"])
        mac.delete(a); mac.sync(); try await settle(mac)
        phone.sync(); try await settle(phone)
        #expect(phone.trades.isEmpty)
        #expect(make("phone").trades.isEmpty)
        #expect(make("mac").syncFolderName == folder.lastPathComponent)
    }

    @MainActor @Test func corruptFileIsKept() throws {
        let dir = try tempDir()
        let file = dir.appending(path: "trades.json")
        try Data("broken".utf8).write(to: file)
        let store = TradeStore(folder: dir, defaults: MemoryDefaults())
        #expect(store.errorMessage != nil)
        store.save(trade("A", 1, "2026-01-01"))
        let backups = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.contains("损坏") }
        #expect(backups.count == 1)
    }
}
