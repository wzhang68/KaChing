import Foundation
import Observation

/// 一个本地 JSON 文件，存一种记录。
private final class RecordFile<T: SyncRecord> {
    private(set) var records: [T] = []
    let url: URL?

    init(_ url: URL?) { self.url = url }

    /// 文件损坏时挪走留底并返回备份名，绝不用空数据覆盖它。
    func load() -> String? {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            records = try Records.decode(Data(contentsOf: url))
            return nil
        } catch {
            let name = "\(url.deletingPathExtension().lastPathComponent)-损坏-\(Int(Date().timeIntervalSince1970)).json"
            try? FileManager.default.moveItem(at: url, to: url.deletingLastPathComponent().appending(path: name))
            return name
        }
    }

    /// 返回内容是否有变化。
    func merge(_ new: [T]) throws -> Bool {
        let merged = Records.merge([records, new])
        guard merged != records else { return false }
        records = merged
        if let url {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Records.encode(merged).write(to: url, options: .atomic)
        }
        return true
    }
}

@MainActor @Observable
final class TradeStore {
    enum SyncState: Equatable {
        case off, syncing, done(Date), failed(String)
    }

    /// 看哪个账户。
    enum Scope: Hashable {
        case all
        /// 空值是还没分账户的记录。
        case account(String?)

        fileprivate var stored: String {
            switch self {
            case .all: "all"
            case .account(nil): "none"
            case .account(let name?): "a:" + name
            }
        }

        fileprivate init(stored: String?) {
            switch stored {
            case "none": self = .account(nil)
            case let s? where s.hasPrefix("a:"): self = .account(String(s.dropFirst(2)))
            default: self = .all
            }
        }

        func contains(_ account: String?) -> Bool { self == .all || self == .account(account) }
    }

    /// 所有已了结的盈亏（手动记的 + 流水平仓算出来的），新的在前。只含当前所看的账户。
    private(set) var trades: [Trade] = []
    /// 买卖流水，新的在前。只含当前所看的账户。
    private(set) var executions: [Execution] = []
    private(set) var positions: [Position] = []
    /// 不分账户的全部记录。
    private(set) var allTrades: [Trade] = []
    private(set) var allExecutions: [Execution] = []
    private(set) var allPositions: [Position] = []
    /// 账户名，按名字排。只有一个账户的人不用建。
    private(set) var accounts: [String] = []
    /// 每个账户有几笔记录；空值是没分账户的。
    private(set) var accountCounts: [String?: Int] = [:]
    var scope = Scope.all {
        didSet {
            guard scope != oldValue else { return }
            defaults.set(scope.stored, forKey: Self.scopeKey)
            applyScope()
        }
    }
    /// 上次记账用的账户，下次默认还用它。
    var lastAccount: String? { didSet { if lastAccount != oldValue { defaults.set(lastAccount, forKey: Self.lastAccountKey) } } }
    /// 每笔平仓的开仓日期和成本。
    private(set) var openings: [UUID: [Position.Lot]] = [:]
    /// 每笔平仓持有了几天、是不是做空。
    private(set) var holdings: [UUID: Holding] = [:]
    /// 可能需要查拆股的股票。
    private(set) var splitCandidates: [String] = []
    /// 所有流水的 ID，含已删除和忽略的；界面靠它知道哪些提示已经处理过。
    private var knownExecutions: Set<UUID> = []
    /// 用过的标签，常用的在前。
    private(set) var tags: [String] = []
    private(set) var syncState: SyncState = .off
    private(set) var syncFolderName: String?
    var errorMessage: String?

    @ObservationIgnored private let tradeFile: RecordFile<Trade>
    @ObservationIgnored private let executionFile: RecordFile<Execution>
    @ObservationIgnored private var executionIndex: [UUID: Execution] = [:]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var syncAgain = false
    @ObservationIgnored private var scheduled: Task<Void, Never>?

    private static let bookmarkKey = "syncFolderBookmark"
    private static let deviceKey = "deviceID"
    private static let scopeKey = "accountScope"
    private static let lastAccountKey = "lastAccount"
    /// 还没有记录的账户只存在这里。
    private static let accountNamesKey = "accountNames"

    /// 忘掉这台设备上的账户设置（记录里的账户不动）。测试用。
    static func forgetAccountSettings(_ defaults: UserDefaults = .standard) {
        for key in [scopeKey, lastAccountKey, accountNamesKey] { defaults.removeObject(forKey: key) }
    }

    /// folder 传 nil 时只存在内存里（演示数据用）。
    init(folder: URL?, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        tradeFile = RecordFile(folder?.appending(path: "trades.json"))
        executionFile = RecordFile(folder?.appending(path: "executions.json"))
        let broken = [tradeFile.load(), executionFile.load()].compactMap { $0 }
        if !broken.isEmpty { errorMessage = tr("本地记录读取失败，原文件已保留为 \(broken.joined(separator: tr("、")))。") }
        scope = Scope(stored: defaults.string(forKey: Self.scopeKey))
        lastAccount = defaults.string(forKey: Self.lastAccountKey)
        rebuild()
        if folder != nil, defaults.data(forKey: Self.bookmarkKey) != nil {
            syncFolderName = (try? resolveFolder())?.lastPathComponent ?? tr("同步文件夹")
        }
    }

    static var defaultFolder: URL { URL.applicationSupportDirectory.appending(path: "EarningTracker") }

    // MARK: 增删改

    func save(_ trade: Trade) { save([], dividends: [trade]) }

    func save(_ execution: Execution) { save([execution]) }

    func save(_ list: [Execution], dividends: [Trade] = []) {
        let now = Date()
        commit(trades: dividends.map { var t = $0; t.updatedAt = now; return t },
               executions: list.map { var e = $0; e.updatedAt = now; return e })
        scheduleSync()
    }

    /// 平仓盈亏是流水算出来的，删它就是删那笔流水。
    func delete(_ trade: Trade) {
        if let execution = executionIndex[trade.id] { delete([execution]); return }
        delete([], dividends: [trade])
    }

    func delete(_ list: [Execution], dividends: [Trade] = []) {
        save(list.map { Execution(id: $0.id, symbol: "", kind: $0.kind, price: 0, quantity: 0,
                                  day: $0.day, createdAt: $0.createdAt, deleted: true) },
             dividends: dividends.map { Trade(id: $0.id, symbol: "", profit: 0, day: $0.day, createdAt: $0.createdAt, deleted: true) })
    }

    func delete(_ batch: Batch) { delete(batch.items, dividends: batch.dividends) }

    // MARK: 账户

    /// 新记一笔时默认放进哪个账户：正在看的那个，否则上次用的。
    var defaultAccount: String? {
        if case .account(let name) = scope { return name }
        return lastAccount.flatMap { accounts.contains($0) ? $0 : nil }
    }

    func addAccount(_ name: String) {
        guard !name.isEmpty, !accounts.contains(name) else { return }
        defaults.set((defaults.stringArray(forKey: Self.accountNamesKey) ?? []) + [name], forKey: Self.accountNamesKey)
        rebuild()
    }

    /// 只能删还没有记录的账户。
    func removeAccount(_ name: String) {
        guard accountCounts[name] == nil else { return }
        defaults.set((defaults.stringArray(forKey: Self.accountNamesKey) ?? []).filter { $0 != name }, forKey: Self.accountNamesKey)
        rebuild()
    }

    /// 把一个账户（old 为空时是没分账户的记录）整个改到 new 名下；new 已经有记录时就是并进去。
    func moveAccount(_ old: String?, to new: String) {
        guard !new.isEmpty, old != new else { return }
        let names = (defaults.stringArray(forKey: Self.accountNamesKey) ?? []).filter { $0 != old && $0 != new }
        defaults.set(names + [new], forKey: Self.accountNamesKey)
        if scope == .account(old) { scope = .account(new) }
        if old != nil, lastAccount == old { lastAccount = new }
        let now = Date()
        func moved<T: SyncRecord>(_ list: [T]) -> [T] {
            list.filter { !$0.deleted && $0.account == old }.map { var r = $0; r.account = new; r.updatedAt = now; return r }
        }
        let trades = moved(tradeFile.records), executions = moved(executionFile.records)
        if trades.isEmpty && executions.isEmpty { rebuild() } else { commit(trades: trades, executions: executions) }
        scheduleSync()
    }

    // MARK: 查询

    func execution(_ id: UUID) -> Execution? { executionIndex[id] }

    func position(_ symbol: String, account: String?) -> Position? {
        allPositions.first { $0.symbol == symbol && $0.account == account }
    }

    /// 等用户确认的拆股和期权到期。
    func suggestions(splits: [String: [SplitEvent]], today: Day = .newYork) -> [Suggestion] {
        let known = knownExecutions
        return Suggestion.find(executions: executions, positions: positions, splits: splits, today: today) { known.contains($0) }
    }

    func accept(_ suggestion: Suggestion, exercised: Bool = false) {
        save(suggestion.executions(exercised: exercised, existing: allExecutions))
    }

    /// 忽略也留个标记，其他设备就不会再问。
    func ignore(_ suggestion: Suggestion) { delete(Array(suggestion.executions().prefix(1))) }

    /// 假如再记这一笔（或改成这样），会了结多少盈亏。
    func preview(_ execution: Execution) -> Trade? {
        let others = allExecutions.filter { $0.symbol == execution.symbol && $0.account == execution.account && $0.id != execution.id }
        return Ledger(others + [execution]).closed.first { $0.id == execution.id }
    }

    /// 最近用过的股票，去重。
    var recentSymbols: [String] {
        var seen = Set<String>()
        return (allTrades.map { ($0.symbol, $0.createdAt) } + allExecutions.map { ($0.symbol, $0.createdAt) })
            .sorted { $0.1 > $1.1 }.map(\.0).filter { seen.insert($0).inserted }
    }

    // MARK: 导入

    struct ImportPlan {
        var fresh: [Execution] = []
        var freshDividends: [Trade] = []
        /// 已经在账上的。
        var duplicates = 0
        /// 以前导入过、后来删掉的。
        var removed: [Execution] = []
        var removedDividends: [Trade] = []
        /// 导入后卖得比买得多的股票，通常是缺了更早的买入。
        var oversold: [String] = []
        /// 与手动记录的盈亏同一天同一只股票，可能重复。
        var overlaps: [Trade] = []
    }

    func plan(_ incoming: [Execution], dividends: [Trade] = []) -> ImportPlan {
        var plan = ImportPlan()
        let known = Dictionary(uniqueKeysWithValues: executionFile.records.map { ($0.id, $0.deleted) })
        // 手动记过、内容完全一样的流水也算重复；不同账户的不算。
        // 导入的价格可能按实际金额补足了小数，比较时只看到分。
        func content(_ e: Execution) -> String {
            var price = e.price, rounded = Decimal()
            NSDecimalRound(&rounded, &price, price < 1 ? 4 : 2, .plain)
            return "\(e.account ?? "")|\(e.day.string)|\(e.symbol)|\(e.kind)|\(e.quantity)|\(rounded)"
        }
        let ids = Set(incoming.map(\.id))
        var same = allExecutions.filter { !ids.contains($0.id) }.reduce(into: [String: Int]()) { $0[content($1), default: 0] += 1 }
        for e in incoming {
            switch known[e.id] {
            case nil:
                if let n = same[content(e)], n > 0 { same[content(e)] = n - 1; plan.duplicates += 1 } else { plan.fresh.append(e) }
            case true?: plan.removed.append(e)
            case false?: plan.duplicates += 1
            }
        }
        planDividends(dividends, &plan)
        let ledger = Ledger(allExecutions + plan.fresh)
        let touched = Set(plan.fresh.map { Position.Key(account: $0.account, symbol: $0.symbol) })
        plan.oversold = ledger.positions.filter { $0.isShort && touched.contains($0.key) }.map(\.symbol)
        let new = Set(plan.fresh.map(\.id))
        let closings = Set(ledger.closed.filter { new.contains($0.id) }.map { "\($0.day.string) \($0.symbol)" })
        plan.overlaps = allTrades.filter { !$0.isDividend && executionIndex[$0.id] == nil && closings.contains("\($0.day.string) \($0.symbol)") }
        return plan
    }

    private func planDividends(_ incoming: [Trade], _ plan: inout ImportPlan) {
        let known = Dictionary(uniqueKeysWithValues: tradeFile.records.map { ($0.id, $0.deleted) })
        func content(_ t: Trade) -> String { "\(t.account ?? "")|\(t.day.string)|\(t.symbol)|\(t.profit)" }
        let ids = Set(incoming.map(\.id))
        var same = allTrades.filter { $0.isDividend && !ids.contains($0.id) }.reduce(into: [String: Int]()) { $0[content($1), default: 0] += 1 }
        for t in incoming {
            switch known[t.id] {
            case nil:
                if let n = same[content(t)], n > 0 { same[content(t)] = n - 1; plan.duplicates += 1 } else { plan.freshDividends.append(t) }
            case true?: plan.removedDividends.append(t)
            case false?: plan.duplicates += 1
            }
        }
    }

    struct Batch {
        var name: String
        var items: [Execution] = []
        var dividends: [Trade] = []
        var count: Int { items.count + dividends.count }
        fileprivate var createdAt: Date { items.first?.createdAt ?? dividends.first?.createdAt ?? .distantPast }
    }

    /// 每次导入的名字和笔数，新的在前。
    var batches: [Batch] {
        var all: [String: Batch] = [:]
        for e in allExecutions { if let name = e.batch { all[name, default: Batch(name: name)].items.append(e) } }
        for t in allTrades { if let name = t.batch { all[name, default: Batch(name: name)].dividends.append(t) } }
        return all.values.sorted { ($0.createdAt, $0.name) > ($1.createdAt, $1.name) }
    }

    // MARK: 本地存储

    private func commit(trades: [Trade] = [], executions: [Execution] = []) {
        do {
            let a = try tradeFile.merge(trades), b = try executionFile.merge(executions)
            if a || b { rebuild() }
        } catch {
            rebuild()
            errorMessage = tr("保存失败：\(error.localizedDescription)")
        }
    }

    private func rebuild() {
        allExecutions = executionFile.records.filter { !$0.deleted }.sorted { Execution.inOrder($1, $0) }
        executionIndex = Dictionary(uniqueKeysWithValues: allExecutions.map { ($0.id, $0) })
        knownExecutions = Set(executionFile.records.map(\.id))
        let ledger = Ledger(allExecutions)
        let manual = tradeFile.records.filter { !$0.deleted }
        allPositions = ledger.positions
        openings = ledger.openings
        holdings = ledger.holdings
        splitCandidates = Suggestion.splitCandidates(allExecutions)
        tags = Dictionary(grouping: manual.compactMap(\.tag) + allExecutions.compactMap(\.tag), by: { $0 })
            .sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.map(\.key)
        allTrades = (manual + ledger.closed).sorted { ($0.day, $0.createdAt) > ($1.day, $1.createdAt) }
        accountCounts = (manual.map(\.account) + allExecutions.map(\.account)).reduce(into: [:]) { $0[$1, default: 0] += 1 }
        accounts = Set(accountCounts.keys.compactMap { $0 }).union(defaults.stringArray(forKey: Self.accountNamesKey) ?? [])
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        // 正在看的账户没了（改名、清空）就回到全部。
        if case .account(let name) = scope, name.map({ !accounts.contains($0) }) ?? (accountCounts[nil] == nil) { scope = .all }
        applyScope()
    }

    private func applyScope() {
        let scope = scope
        trades = scope == .all ? allTrades : allTrades.filter { scope.contains($0.account) }
        executions = scope == .all ? allExecutions : allExecutions.filter { scope.contains($0.account) }
        positions = scope == .all ? allPositions : allPositions.filter { scope.contains($0.account) }
    }

    // MARK: 同步

    func setSyncFolder(_ url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        defaults.set(try url.bookmarkData(), forKey: Self.bookmarkKey)
        syncFolderName = url.lastPathComponent
        sync()
    }

    func stopSync() {
        defaults.removeObject(forKey: Self.bookmarkKey)
        syncFolderName = nil
        syncState = .off
    }

    func sync() {
        guard syncFolderName != nil else { return }
        if syncState == .syncing { syncAgain = true; return }
        syncState = .syncing
        let trades = tradeFile.records, executions = executionFile.records
        let device = deviceID
        Task {
            do {
                let folder = try resolveFolder()
                let (a, b) = try await Task.detached(priority: .utility) {
                    let scoped = folder.startAccessingSecurityScopedResource()
                    defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
                    return (try SyncFolder.exchange(trades, kind: "trades", folder: folder, deviceID: device),
                            try SyncFolder.exchange(executions, kind: "executions", folder: folder, deviceID: device))
                }.value
                guard syncFolderName != nil else { syncState = .off; return }
                // 合并进当前记录，同步期间的新改动不会丢。
                commit(trades: a.records, executions: b.records)
                let unreadable = a.unreadable.count + b.unreadable.count
                syncState = unreadable == 0 ? .done(Date()) : .failed(tr("有 \(unreadable) 个文件暂时读不出来"))
            } catch {
                syncState = syncFolderName == nil ? .off : .failed(error.localizedDescription)
            }
            if syncAgain { syncAgain = false; sync() }
        }
    }

    private func scheduleSync() {
        scheduled?.cancel()
        scheduled = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { sync() }
        }
    }

    private var deviceID: String {
        if let id = defaults.string(forKey: Self.deviceKey) { return id }
        let id = UUID().uuidString
        defaults.set(id, forKey: Self.deviceKey)
        return id
    }

    private func resolveFolder() throws -> URL {
        guard let data = defaults.data(forKey: Self.bookmarkKey) else { throw CocoaError(.fileNoSuchFile) }
        var stale = false
        let url = try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
        if stale {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let fresh = try? url.bookmarkData() { defaults.set(fresh, forKey: Self.bookmarkKey) }
        }
        return url
    }
}
