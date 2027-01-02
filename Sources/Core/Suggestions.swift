import Foundation

/// App 发现、等用户点一下确认的事。
struct Suggestion: Identifiable, Hashable {
    enum Kind: Hashable {
        case split(ratio: Decimal)
        case expiry(Instrument.Option)
    }

    /// 由内容算出，两台设备上确认的是同一件事。
    let id: UUID
    let kind: Kind
    let symbol: String
    let day: Day
    /// 当时的持仓，负数为做空。
    let quantity: Decimal
    let currency: String?
    var account: String?

    /// 需要查拆股的股票：只看隔夜持有过的。
    static func splitCandidates(_ executions: [Execution]) -> [String] {
        Dictionary(grouping: executions, by: \.symbol).filter { symbol, list in
            guard Instrument.option(symbol) == nil, Instrument.quoteSymbol(symbol) != nil else { return false }
            return Set(list.map(\.day)).count > 1 || !Ledger(list).positions.isEmpty
        }.keys.sorted()
    }

    /// known：已经确认、忽略或删掉过的不再提示。
    static func find(executions: [Execution], positions: [Position], splits: [String: [SplitEvent]],
                     today: Day, known: (UUID) -> Bool) -> [Suggestion] {
        var result: [Suggestion] = []
        // 有账户的，编号里带上账户：每个账户各确认各的。
        func mark(_ account: String?) -> String { account.map { "|" + $0 } ?? "" }
        for (key, list) in Dictionary(grouping: executions, by: { Position.Key(account: $0.account, symbol: $0.symbol) }) {
            let symbol = key.symbol
            for event in splits[symbol] ?? [] where event.day <= today {
                let id = Execution.stableID("split|\(symbol)|\(event.day.string)" + mark(key.account))
                // 自己已经记过这次拆股。
                let recorded = list.contains { $0.kind == .split && $0.day > event.day.adding(-6) && $0.day < event.day.adding(6) }
                guard !recorded, !known(id),
                      let held = Ledger(list.filter { $0.day < event.day }).positions.first else { continue }
                result.append(Suggestion(id: id, kind: .split(ratio: event.ratio), symbol: symbol, day: event.day,
                                         quantity: held.quantity, currency: held.currency, account: key.account))
            }
        }
        for p in positions {
            guard let option = Instrument.option(p.symbol) else { continue }
            let day = Day(year: option.year, month: option.month, day: option.day)
            let id = Execution.stableID("expiry|\(p.symbol)|\(p.quantity)" + mark(p.account))
            guard day < today, !known(id) else { continue }
            result.append(Suggestion(id: id, kind: .expiry(option), symbol: p.symbol, day: day, quantity: p.quantity,
                                     currency: p.currency, account: p.account))
        }
        return result.sorted { ($0.day, $0.symbol, $0.account ?? "") < ($1.day, $1.symbol, $1.account ?? "") }
    }

    /// 确认后要记的流水。exercised 只对期权有意义。
    func executions(exercised: Bool = false, existing: [Execution] = []) -> [Execution] {
        switch kind {
        case .split(let ratio):
            // 拆股在开盘前生效，排在当天最前。
            return [Execution(id: id, symbol: symbol, kind: .split, price: 0, quantity: ratio, currency: currency,
                              day: day, account: account, createdAt: .distantPast)]
        case .expiry(let option):
            let size = abs(quantity)
            var result = [Execution(id: id, symbol: symbol, kind: quantity > 0 ? .sell : .buy, price: 0, quantity: size, multiplier: 100,
                                    currency: currency, day: day, note: exercised ? (quantity > 0 ? tr("行权") : tr("被指派")) : tr("到期作废"),
                                    account: account)]
            if exercised {
                // 买购、卖沽拿到股票；买沽、卖购交出股票。
                let buys = option.call == (quantity > 0)
                let stock = Execution(id: Execution.stableID("exercise|\(id)"), symbol: option.root, kind: buys ? .buy : .sell,
                                      price: option.strike, quantity: size * 100, day: day, note: symbol + " " + (quantity > 0 ? tr("行权") : tr("被指派")),
                                      account: account)
                // 券商文件里可能已经带了这笔股票交割。
                let recorded = existing.contains {
                    $0.symbol == stock.symbol && $0.account == account && $0.kind == stock.kind && $0.price == stock.price && $0.quantity == stock.quantity
                        && $0.day >= day && $0.day <= day.adding(4)
                }
                if !recorded { result.append(stock) }
            }
            return result
        }
    }
}
