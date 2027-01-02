import Foundation

/// 一只股票当前的持仓。数量为负表示做空。
struct Position: Identifiable, Hashable {
    struct Lot: Hashable {
        var day: Day
        var quantity: Decimal
        /// 开仓总金额（做多时含手续费，做空时已扣手续费），恒为正。
        var cost: Decimal
        var tag: String?
    }

    /// 同一只股票在不同账户里是两份持仓，各算各的成本。
    struct Key: Hashable {
        var account: String?
        var symbol: String
    }

    let symbol: String
    let multiplier: Decimal
    var currency: String?
    var account: String?
    var lots: [Lot] = []

    var key: Key { Key(account: account, symbol: symbol) }
    var id: Key { key }
    var quantity: Decimal { lots.reduce(0) { $0 + $1.quantity } }
    var cost: Decimal { lots.reduce(0) { $0 + $1.cost } }
    var isShort: Bool { quantity < 0 }
    var averagePrice: Decimal { quantity == 0 ? 0 : cost / (abs(quantity) * multiplier) }

    func value(at price: Decimal) -> Decimal { quantity * price * multiplier }

    /// 浮动盈亏。
    func profit(at price: Decimal) -> Decimal {
        isShort ? cost + value(at: price) : value(at: price) - cost
    }

    func rate(at price: Decimal) -> Double? {
        cost > 0 ? NSDecimalNumber(decimal: profit(at: price) / cost).doubleValue : nil
    }

    /// 行情当天的盈亏：当天才开的仓从开仓价算起，其余从昨收算起。
    func dayProfit(_ quote: Quote) -> Decimal? {
        guard let previous = quote.previousClose, let market = quote.day else { return nil }
        return lots.reduce(0) { sum, lot in
            let now = lot.quantity * quote.price * multiplier
            let base = lot.day >= market
                ? (lot.quantity < 0 ? -lot.cost : lot.cost) : lot.quantity * previous * multiplier
            return sum + now - base
        }
    }
}

/// 把流水按时间过一遍，先进先出，得到持仓和已实现盈亏。
struct Ledger {
    private(set) var positions: [Position] = []
    /// 每笔平仓对应一条，ID 与流水相同。
    private(set) var closed: [Trade] = []
    /// 每笔平仓对应的开仓日期和成本，用来和大盘对比。只有做多的。
    private(set) var openings: [UUID: [Position.Lot]] = [:]
    /// 每笔平仓从最早那次开仓起持有了几天。
    private(set) var holdings: [UUID: Holding] = [:]

    init(_ executions: [Execution]) {
        var book: [Position.Key: Position] = [:]
        for e in executions.sorted(by: Execution.inOrder) where !e.deleted && e.quantity > 0 {
            let key = Position.Key(account: e.account, symbol: e.symbol)
            var position = book[key] ?? Position(symbol: e.symbol, multiplier: e.multiplier, currency: e.currency, account: e.account)
            if e.kind == .split {
                for i in position.lots.indices { position.lots[i].quantity *= e.quantity }
            } else if let (trade, lots) = Self.apply(e, to: &position) {
                closed.append(trade)
                if e.kind == .sell { openings[trade.id] = lots }
                if let first = lots.first {
                    holdings[trade.id] = Holding(days: first.day.days(to: e.day), short: e.kind == .buy)
                }
            }
            book[key] = position.lots.isEmpty ? nil : position
        }
        positions = book.values.sorted { ($0.symbol, $0.account ?? "") < ($1.symbol, $1.account ?? "") }
    }

    private static func apply(_ e: Execution, to position: inout Position) -> (Trade, [Position.Lot])? {
        let direction: Decimal = e.kind == .buy ? 1 : -1
        var left = e.quantity
        var closedQuantity: Decimal = 0, openCost: Decimal = 0
        var used: [Position.Lot] = []
        let closingLong = (position.lots.first?.quantity ?? 0) > 0

        while left > 0, let lot = position.lots.first, lot.quantity * direction < 0 {
            let size = abs(lot.quantity)
            // 拆股、碎股会留下极小的零头，当作平完。
            if size - left < Decimal(string: "0.0000001")! {
                let amount = min(size, left)
                closedQuantity += amount
                openCost += lot.cost
                left -= amount
                used.append(lot)
                position.lots.removeFirst()
            } else {
                let part = lot.cost * left / size
                closedQuantity += left
                openCost += part
                used.append(.init(day: lot.day, quantity: -left * direction, cost: part, tag: lot.tag))
                position.lots[0].cost -= part
                position.lots[0].quantity += left * direction
                left = 0
            }
        }

        let closingFee = e.fee * closedQuantity / e.quantity
        if left > Decimal(string: "0.0000001")! {
            let fee = e.fee - closingFee
            position.lots.append(.init(day: e.day, quantity: left * direction,
                                       cost: left * e.price * e.multiplier + fee * direction, tag: e.tag))
        }
        guard closedQuantity > 0 else { return nil }

        let proceeds = closedQuantity * e.price * e.multiplier
        let profit = (closingLong ? proceeds - openCost : openCost - proceeds) - closingFee
        let units = closedQuantity * e.multiplier
        let open = (openCost / units).rounded(4)
        let fill = Fill(buy: closingLong ? open : e.price, sell: closingLong ? e.price : open,
                        quantity: units, fee: closingFee.rounded(4))
        // 卖出时没写理由，就用当初买入的理由。
        let trade = Trade(id: e.id, symbol: e.symbol, profit: profit.rounded(4), day: e.day, note: e.note, fill: fill,
                          currency: e.currency ?? position.currency, tag: e.tag ?? used.first?.tag,
                          account: e.account, createdAt: e.createdAt, updatedAt: e.updatedAt)
        return (trade, used)
    }
}

extension Decimal {
    func rounded(_ digits: Int) -> Decimal {
        var source = self, result = Decimal()
        NSDecimalRound(&result, &source, digits, .plain)
        return result
    }
}
