import Foundation

/// 按价格记录时的明细。
struct Fill: Codable, Hashable, Sendable {
    var buy: Decimal
    var sell: Decimal
    var quantity: Decimal
    var fee: Decimal

    var profit: Decimal { (sell - buy) * quantity - fee }

    /// 相对买入成本的收益率。
    var rate: Double? {
        let cost = buy * quantity
        guard cost > 0 else { return nil }
        return NSDecimalNumber(decimal: profit / cost).doubleValue
    }
}

/// 一笔已了结的交易，或者一笔分红。
struct Trade: SyncRecord {
    var id = UUID()
    var symbol: String
    var profit: Decimal
    var day: Day
    var note = ""
    /// 只有「按买卖价」记录时才有。
    var fill: Fill?
    /// 币种代码；为空时按股票代码推断。
    var currency: String?
    /// 交易理由，可不填。
    var tag: String?
    /// 分红：计入总收益，但不算交易笔数和胜率。预扣的股息税记成负数。
    var dividend: Bool?
    /// 从哪次导入来的，方便整批撤销。
    var batch: String?
    var account: String?
    var createdAt = Date()
    var updatedAt = Date()
    /// 删除只打标记，这样其他设备同步时才知道它被删了。
    var deleted = false

    var isDividend: Bool { dividend == true }
}

enum Records {
    /// 合并多份记录：同一笔以最后修改的为准。结果与合并顺序无关。
    static func merge<T: SyncRecord>(_ lists: [[T]]) -> [T] {
        var result: [UUID: T] = [:]
        for record in lists.joined() {
            if let old = result[record.id], !wins(record, over: old) { continue }
            result[record.id] = record
        }
        return result.values.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    private static func wins<T: SyncRecord>(_ a: T, over b: T) -> Bool {
        if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
        if a.deleted != b.deleted { return a.deleted }
        // 旧版本不认识账户，转存时会把它丢掉；留下带账户的那份。
        return a.account != nil && b.account == nil
    }

    static func encode<T: SyncRecord>(_ records: [T]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(records)
    }

    static func decode<T: SyncRecord>(_ data: Data) throws -> [T] {
        try JSONDecoder().decode([T].self, from: data)
    }

    private static func quote(_ s: String) -> String {
        s.contains(where: { ",\"\n\r".contains($0) })
            ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }

    /// 买卖流水；这个格式可以再导入回来。
    static func csv(_ executions: [Execution], main: Currency = .usd) -> String {
        let kinds: [Execution.Kind: String] = [.buy: tr("买入"), .sell: tr("卖出"), .split: tr("拆股")]
        let lines = [tr("日期,股票,买卖方向,数量,价格,手续费,币种,标签,备注,账户")] + executions.map { e in
            [e.day.string, quote(e.symbol), kinds[e.kind]!, "\(e.quantity)", "\(e.price)", "\(e.fee)", e.money(main).rawValue, quote(e.tag ?? ""), quote(e.note), quote(e.account ?? "")]
                .joined(separator: ",")
        }
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }

    static func csv(_ trades: [Trade], main: Currency = .usd) -> String {
        var lines = [tr("日期,股票,盈亏,买入价,卖出价,数量,手续费,币种,标签,备注,类型,账户")]
        for t in trades {
            let f = t.fill
            let numbers = [f?.buy, f?.sell, f?.quantity, f?.fee].map { $0.map { "\($0)" } ?? "" }
            lines.append(([t.day.string, quote(t.symbol), "\(t.profit)"] + numbers + [t.money(main).rawValue, quote(t.tag ?? ""), quote(t.note), t.isDividend ? tr("分红") : tr("交易"), quote(t.account ?? "")])
                .joined(separator: ","))
        }
        // 带 BOM，Excel 打开中文不乱码。
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }
}

/// 解析用户输入的数字；不是完整数字就返回 nil。
func parseDecimal(_ text: String, locale: Locale = .current) -> Decimal? {
    var s = text.trimmingCharacters(in: .whitespaces)
        .applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
    if locale.decimalSeparator == "," {
        s = s.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
    } else {
        s = s.replacingOccurrences(of: ",", with: "")
    }
    guard s.range(of: #"^[+-]?(\d+\.?\d*|\.\d+)$"#, options: .regularExpression) != nil else { return nil }
    return Decimal(string: s, locale: Locale(identifier: "en_US_POSIX"))
}
