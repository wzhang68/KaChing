import Foundation

/// 读取券商导出的 CSV。列名自动识别，认错了可以手动改对应关系。
struct BrokerImport {
    enum Column: String, CaseIterable, Identifiable {
        case date = "日期", symbol = "股票", side = "买卖方向", quantity = "数量", price = "价格", fee = "手续费", amount = "金额"
        var id: Self { self }
        var title: String { tr(key: rawValue) }
        var required: Bool { [.date, .symbol, .quantity, .price].contains(self) }

        /// 各家券商的叫法，靠前的优先。
        var names: [String] {
            switch self {
            case .date: ["trade date", "tradedate", "run date", "activity date", "date/time", "datetime", "filled time", "trade time",
                         "transaction date", "executed at", "成交日期", "交易日期", "成交时间", "交易时间", "发生日期", "日期", "date"]
            case .symbol: ["symbol", "ticker", "instrument", "证券代码", "股票代码", "股票代号", "代码", "stock", "code", "股票"]
            case .side: ["buy/sell", "side", "action", "trans code", "transaction type", "买卖方向", "买卖标志", "交易方向", "方向", "买卖",
                         "操作", "业务名称", "交易类型", "交易类别", "委托方向", "direction", "b/s", "type"]
            case .quantity: ["filled qty", "filled quantity", "filled", "成交数量", "成交股数", "成交量", "quantity", "qty", "shares", "数量", "股数"]
            case .price: ["avg price", "average price", "fill price", "t. price", "tradeprice", "成交均价", "成交价格", "成交价", "price", "价格"]
            case .fee: ["fees & comm", "comm/fee", "ibcommission", "commission", "fees", "fee", "手续费", "佣金", "费用", "合计费用", "总费用"]
            case .amount: ["net amount", "netcash", "proceeds", "发生金额", "成交金额", "清算金额", "amount", "金额"]
            }
        }
    }

    enum Skip: String, CaseIterable {
        case other = "转账、利息等非买卖记录"
        case cancelled = "未成交或已撤销的订单"
        case split = "拆股（导入后会提示你确认）"
        case expired = "期权到期或行权（导入后会提示你确认）"
        case unreadable = "数字或日期读不懂"
        var title: String { tr(key: rawValue) }
    }

    struct Result {
        var executions: [Execution] = []
        var dividends: [Trade] = []
        var skipped: [Skip: Int] = [:]
        /// 读不懂的行，最多留 5 条给用户看。
        var examples: [String] = []
    }

    let fileName: String
    let header: [String]
    private let rows: [[String]]
    var mapping: [Column: Int]

    var missing: [Column] { Column.allCases.filter { $0.required && mapping[$0] == nil } }

    // MARK: 打开文件

    init?(data: Data, fileName: String) {
        guard let text = Self.decode(data) else { return nil }
        var table = Self.parseCSV(text).filter { $0.contains { !$0.isEmpty } }
        // 盈透的活动报表把很多表拼在一起，只取「Trades」部分。
        let trades = table.filter { $0.count > 5 && $0[0] == "Trades" }
        if let head = trades.first(where: { $0[1] == "Header" }) {
            let kind = head.firstIndex(of: "DataDiscriminator"), asset = head.firstIndex(of: "Asset Category")
            table = [head] + trades.filter { row in
                row[1] == "Data" && row.count == head.count
                    && (kind.map { ["Order", "Trade"].contains(row[$0]) } ?? true)
                    && (asset.map { row[$0].contains("Stock") || row[$0].contains("Option") } ?? true)
            }
        }
        guard let best = table.indices.prefix(80).max(by: { Self.score(table[$0]) < Self.score(table[$1]) }) else { return nil }
        // 一个认识的列都没有时，把第一行当表头，让用户手动选。
        let start = Self.score(table[best]) >= 2 ? best : 0
        self.fileName = fileName
        header = table[start]
        rows = Array(table[(start + 1)...])
        mapping = Self.guess(header)
        guard header.count >= 3, !rows.isEmpty else { return nil }
    }

    private static func decode(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: gb)
        return text.map { $0.hasPrefix("\u{FEFF}") ? String($0.dropFirst()) : $0 }
    }

    static func parseCSV(_ text: String) -> [[String]] {
        let text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let sample = text.prefix(5000)
        let separator = [",", "\t", ";"].max { a, b in
            sample.filter { String($0) == a }.count < sample.filter { String($0) == b }.count
        }!.first!
        var rows: [[String]] = [], row: [String] = [], cell = "", quoted = false
        func endCell() { row.append(cell.trimmingCharacters(in: .whitespacesAndNewlines)); cell = "" }
        var i = text.startIndex
        while i < text.endIndex {
            let c = text[i]
            i = text.index(after: i)
            if quoted {
                if c != "\"" { cell.append(c) }
                else if i < text.endIndex, text[i] == "\"" { cell.append("\""); i = text.index(after: i) }
                else { quoted = false }
            } else if c == "\"", cell.allSatisfy(\.isWhitespace) || cell == "=" { quoted = true; cell = "" }
            else if c == separator { endCell() }
            else if c == "\n" { endCell(); rows.append(row); row = [] }
            else { cell.append(c) }
        }
        if !cell.isEmpty || !row.isEmpty { endCell(); rows.append(row) }
        return rows
    }

    /// 繁体先转成简体，后面只按简体判断。
    private static func simplified(_ text: String) -> String {
        text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text
    }

    private static func clean(_ name: String) -> String {
        simplified(name).lowercased().replacingOccurrences(of: #"\s*[(（].*?[)）]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static func guess(_ header: [String]) -> [Column: Int] {
        let names = header.map(clean)
        var result: [Column: Int] = [:]
        for column in Column.allCases {
            for name in column.names {
                if let i = names.firstIndex(of: name), !result.values.contains(i) { result[column] = i; break }
            }
        }
        return result
    }

    private static func score(_ row: [String]) -> Int { guess(row).count }

    // MARK: 逐行解析

    func parse() -> Result {
        var result = Result()
        guard missing.isEmpty else { return result }
        let names = header.map(Self.clean)
        let status = names.firstIndex { ["status", "order status", "状态", "订单状态", "成交状态"].contains($0) }
        let description = names.firstIndex { ["description", "名称", "contract"].contains($0) }
        let time = names.firstIndex { ["time", "成交时间", "交易时间"].contains($0) }
        let currency = names.firstIndex { ["currency", "currencyprimary", "币种", "货币"].contains($0) }
        let tag = names.firstIndex { ["标签", "tag"].contains($0) }
        // 一个文件里有几个账户时（比如本 App 导出的流水），各行按自己的账户记。
        let account = names.firstIndex { ["账户", "帐户", "帳戶", "account", "account name"].contains($0) }
        // 除了选中的那列，其他明确是费用的列也一起算上。
        let extraFees = names.indices.filter {
            ["commission", "fees", "fee", "佣金", "印花税", "过户费", "其他费用", "规费", "平台费", "交易费"].contains(names[$0])
        }
        let dayFirst = rows.contains { row in
            cell(row, .date).groups(#"^(\d{1,2})[/.-]\d{1,2}[/.-]\d{2,4}"#).flatMap { Int($0[0]) }.map { $0 > 12 } ?? false
        }

        var parsed: [(execution: Execution, key: String, clock: String)] = []
        var paid: [String: Int] = [:]
        for row in rows {
            func skip(_ reason: Skip) {
                result.skipped[reason, default: 0] += 1
                if reason == .unreadable, result.examples.count < 5 {
                    result.examples.append(row.filter { !$0.isEmpty }.joined(separator: " | "))
                }
            }
            if let status, status < row.count, Self.simplified(row[status]).lowercased()
                .range(of: "cancel|reject|fail|expired|pending|working|撤|废|失败|未成交", options: .regularExpression) != nil {
                skip(.cancelled); continue
            }
            let rawQuantity = Self.number(cell(row, .quantity))
            func optional(_ i: Int?) -> String? { i.flatMap { $0 < row.count && !row[$0].isEmpty ? row[$0] : nil } }
            let side: Execution.Kind
            if mapping[.side] != nil {
                switch Self.side(cell(row, .side)) {
                case .dividend:
                    // 没有股票或金额的不是某只股票的分红。
                    let (symbol, _) = Instrument.normalize(cell(row, .symbol))
                    guard !symbol.isEmpty, let amount = Self.number(cell(row, .amount)), amount != 0 else { skip(.other); continue }
                    guard let (day, clock) = Self.date(cell(row, .date), dayFirst: dayFirst) else { skip(.unreadable); continue }
                    let key = "dividend|\(day.string)|\(clock)|\(symbol)|\(amount)"
                    let n = paid[key, default: 0]
                    paid[key] = n + 1
                    result.dividends.append(Trade(
                        id: Execution.stableID("\(key)|\(n)"), symbol: symbol, profit: amount, day: day,
                        currency: optional(currency).flatMap(Currency.parse).flatMap { Currency.stored($0, for: symbol) },
                        dividend: true, batch: fileName, account: optional(account)))
                    continue
                case .trade(let kind): side = kind
                case .skip(let reason): skip(reason); continue
                }
                // 红利再投资既有到账行也有买入行，没有股数的是到账。
                if (rawQuantity ?? 0) == 0 { skip(cell(row, .quantity).isEmpty || rawQuantity == 0 ? .other : .unreadable); continue }
            } else {
                guard let q = rawQuantity, q != 0 else { skip(.other); continue }
                side = q > 0 ? .buy : .sell
            }
            var name = cell(row, .symbol)
            if let description, description < row.count, Instrument.option(row[description].uppercased()) != nil,
               Instrument.option(name.uppercased()) == nil { name = row[description] }
            var (symbol, multiplier) = Instrument.normalize(name)
            guard !symbol.isEmpty, let quantity = rawQuantity.map({ abs($0) }), quantity > 0,
                  let price = Self.number(cell(row, .price)), price >= 0,
                  let (day, dateClock) = Self.date(cell(row, .date), dayFirst: dayFirst) else { skip(.unreadable); continue }
            // 用金额反推一张合约对应多少股。
            if multiplier == 1, let amount = Self.number(cell(row, .amount)), price > 0 {
                let ratio = abs(amount) / (quantity * price)
                if ratio > 90, ratio < 110 { multiplier = 100 }
            }
            let feeColumns = Set(extraFees + (mapping[.fee].map { [$0] } ?? []))
            let fee = feeColumns.reduce(Decimal(0)) { $0 + abs($1 < row.count ? Self.number(row[$1]) ?? 0 : 0) }
            let clock = dateClock.isEmpty && time != nil && time! < row.count ? row[time!] : dateClock
            // 没有手续费列的券商（如 Robinhood），以实际收付的金额为准。
            let paid = feeColumns.isEmpty ? Self.number(cell(row, .amount)).flatMap {
                Self.settle(amount: abs($0), side: side, price: price, units: quantity * multiplier)
            } : nil
            let e = Execution(symbol: symbol, kind: side, price: paid?.price ?? price, quantity: quantity, fee: paid?.fee ?? fee, multiplier: multiplier,
                              currency: optional(currency).flatMap(Currency.parse).flatMap { Currency.stored($0, for: symbol) },
                              tag: optional(tag), day: day, batch: fileName, account: optional(account))
            // 编号用文件里的原始数字，换了算法也认得出以前导入过的。
            parsed.append((e, "\(day.string)|\(clock)|\(symbol)|\(side.rawValue)|\(quantity)|\(price)|\(fee)", clock))
        }

        // 多数券商把最新的排在最前面，翻过来才是发生的先后。
        if let first = parsed.first, let last = parsed.last,
           (first.execution.day, first.clock) > (last.execution.day, last.clock) { parsed.reverse() }
        let base = Date()
        var seen: [String: Int] = [:]
        for (i, item) in parsed.enumerated() {
            // 完全相同的两行是两笔成交，用序号区分。
            let n = seen[item.key, default: 0]
            seen[item.key] = n + 1
            var e = item.execution
            e.id = Execution.stableID("\(item.key)|\(n)")
            e.createdAt = base.addingTimeInterval(Double(i) * 0.001)
            result.executions.append(e)
        }
        return result
    }

    /// 金额和「价格 × 数量」对不上时：差得比四舍五入多的是手续费，否则是价格被四舍五入了。
    /// 差太多说明两列说的不是一回事，不处理。
    private static func settle(amount: Decimal, side: Execution.Kind, price: Decimal, units: Decimal) -> (price: Decimal, fee: Decimal)? {
        let gross = price * units
        let extra = side == .buy ? amount - gross : gross - amount
        let rounding = units * Decimal(sign: .plus, exponent: min(price.exponent, -2), significand: 1) / 2
        guard extra != 0, amount > 0, abs(extra) <= rounding + 1 + gross / 50 else { return nil }
        if extra > rounding { return (price, extra) }
        // 数量越大，单价要留的小数越多，乘回去才不差一分。
        let whole = max(0, NSDecimalNumber(decimal: units).doubleValue.rounded(.up))
        var exact = amount / units, result = Decimal()
        NSDecimalRound(&result, &exact, String(Int(min(whole, 1e15))).count + 4, .plain)
        return (result, 0)
    }

    private func cell(_ row: [String], _ column: Column) -> String {
        guard let i = mapping[column], i < row.count else { return "" }
        return row[i]
    }

    private enum Side { case trade(Execution.Kind), dividend, skip(Skip) }

    private static func side(_ text: String) -> Side {
        let s = simplified(text).lowercased()
        func has(_ pattern: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }
        if has("cancel|撤") { return .skip(.cancelled) }
        if has("split|拆股|^spl$|^spr$") { return .skip(.split) }
        if has("expir|assign|exercis|^oexp$|^oasgn$|^oexcs$|到期|行权") { return .skip(.expired) }
        if has("^reinvest(ment| shares)|再投资买入") { return .trade(.buy) }
        // 现金分红、代付分红，以及从里面扣掉的税和存托费（金额是负数）。
        if has(#"dividend|\b(cash|qual|non-qualified) div\b|^[cm]div$|nra tax|foreign tax|^dtax$|^dfee$|^adr .*fee|股息|红利|派息|分红"#) { return .dividend }
        if has(#"\b(buy|bought|bot|bto|btc|b)\b|买"#) { return .trade(.buy) }
        if has(#"\b(sell|sold|sld|sto|stc|s|ss)\b|卖|沽出"#) { return .trade(.sell) }
        return .skip(.other)
    }

    static func number(_ text: String) -> Decimal? {
        var s = (text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text)
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: #"[\s$¥,@=股]|HK\$|USD|HKD|CNY"#, with: "", options: .regularExpression)
        if s.hasPrefix("("), s.hasSuffix(")") { s = "-" + s.dropFirst().dropLast() }
        return parseDecimal(s, locale: Locale(identifier: "en_US_POSIX"))
    }

    /// 返回日期和时刻（时刻只用来排序和区分）。
    static func date(_ text: String, dayFirst: Bool) -> (Day, String)? {
        var s = text.trimmingCharacters(in: .whitespaces)
        // 嘉信："12/24/2026 as of 12/23/2026"，后者才是成交日。
        if let r = s.range(of: "as of ", options: .caseInsensitive) { s = String(s[r.upperBound...]) }
        let clock = s.groups(#"(\d{1,2}:\d{2}(?::\d{2})?(?:\s*[AaPp][Mm])?)"#)?[0] ?? s.groups(#"^\d{8}[;, ](\d{6})"#)?[0] ?? ""
        func make(_ y: String, _ m: String, _ d: String) -> (Day, String)? {
            guard var year = Int(y), let month = Int(m), let day = Int(d), (1...12).contains(month), day >= 1 else { return nil }
            if year < 100 { year += 2000 }
            let value = Day(year: year, month: month, day: day)
            // 排除 2 月 30 日这类不存在的日期。
            return (1970...2100).contains(year) && day <= 31 && Day(value.date) == value ? (value, sortable(clock)) : nil
        }
        if let g = s.groups(#"^(\d{4})[-/.年](\d{1,2})[-/.月](\d{1,2})"#) { return make(g[0], g[1], g[2]) }
        if let g = s.groups(#"^(\d{4})(\d{2})(\d{2})(?:\D|$)"#) { return make(g[0], g[1], g[2]) }
        if let g = s.groups(#"^(\d{1,2})[/.-](\d{1,2})[/.-](\d{4}|\d{2})(?:\D|$)"#) {
            return dayFirst ? make(g[2], g[1], g[0]) : make(g[2], g[0], g[1])
        }
        let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        func month(_ name: String) -> String { months.firstIndex(of: name.lowercased()).map { "\($0 + 1)" } ?? "" }
        if let g = s.groups(#"^([A-Za-z]{3})[a-z]*\.? (\d{1,2}),? (\d{4})"#) { return make(g[2], month(g[0]), g[1]) }
        if let g = s.groups(#"^(\d{1,2})[- ]([A-Za-z]{3})[a-z]*[- ,]+(\d{4}|\d{2})"#) { return make(g[2], month(g[1]), g[0]) }
        return nil
    }

    /// "1:05 PM" → "13:05"，这样字符串能直接比先后。
    private static func sortable(_ clock: String) -> String {
        guard let g = clock.groups(#"^(\d{1,2}):(.*?)\s*([AaPp][Mm])?$"#), var hour = Int(g[0]) else { return clock }
        if g[2].lowercased() == "pm", hour < 12 { hour += 12 }
        if g[2].lowercased() == "am", hour == 12 { hour = 0 }
        return String(format: "%02d:", hour) + g[1]
    }
}
