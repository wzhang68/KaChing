import CryptoKit
import Foundation

/// 需要跨设备同步的记录。
protocol SyncRecord: Codable, Identifiable, Hashable, Sendable where ID == UUID {
    var id: UUID { get set }
    /// 哪个账户的；没分账户时为空。
    var account: String? { get set }
    var updatedAt: Date { get set }
    var deleted: Bool { get }
}

extension SyncRecord {
    /// 导入到某个账户。编号跟着账户走：两个账户里一模一样的成交是两笔，不是重复。
    func imported(into account: String?) -> Self {
        guard let account else { return self }
        var copy = self
        copy.account = account
        copy.id = Execution.stableID("\(id.uuidString)|\(account)")
        return copy
    }
}

/// 一笔买卖流水。持仓和已实现盈亏都由流水推算，不单独存。
struct Execution: SyncRecord {
    enum Kind: String, Codable, Sendable { case buy, sell, split }

    var id = UUID()
    var symbol: String
    var kind: Kind
    /// 拆股时不使用。
    var price: Decimal
    /// 总是正数；拆股时是「1 股变成几股」。
    var quantity: Decimal
    var fee: Decimal = 0
    /// 期权一张对应 100 股。
    var multiplier: Decimal = 1
    /// 币种代码；为空时按股票代码推断。
    var currency: String?
    /// 交易理由，可不填。
    var tag: String?
    var day: Day
    var note = ""
    /// 从哪次导入来的，方便整批撤销。
    var batch: String?
    var account: String?
    /// 同一天内按它排先后。
    var createdAt = Date()
    var updatedAt = Date()
    var deleted = false

    static func inOrder(_ a: Execution, _ b: Execution) -> Bool {
        (a.day, a.createdAt, a.id.uuidString) < (b.day, b.createdAt, b.id.uuidString)
    }

    /// 由内容算出固定的 ID：同一行不管导入几次、在哪台设备导入，都是同一笔。
    static func stableID(_ key: String) -> UUID {
        let b = Array(SHA256.hash(data: Data(key.utf8)))
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                           b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}

/// 统一股票和期权的写法。
enum Instrument {
    struct Option: Hashable {
        var root: String, year: Int, month: Int, day: Int, call: Bool, strike: Decimal

        private var date: String { String(format: "%02d%02d%02d", year % 100, month, day) }
        /// "AAPL 270115 C250"
        var name: String { "\(root) \(date) \(call ? "C" : "P")\(strike)" }
        /// OCC 标准代码 "AAPL270115C00250000"
        var occ: String {
            let scaled = NSDecimalNumber(decimal: strike * 1000).intValue
            return root.replacingOccurrences(of: ".", with: "") + date + (call ? "C" : "P") + String(format: "%08d", scaled)
        }
    }

    static func normalize(_ text: String) -> (symbol: String, multiplier: Decimal) {
        var s = (text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text)
            .uppercased().trimmingCharacters(in: CharacterSet(charactersIn: "='\"").union(.whitespaces))
        if let option = option(s) { return (option.name, 100) }
        // "US.AAPL"、"AAPL.US" → AAPL；"HK.00700" → 00700.HK
        for market in ["US", "HK", "SH", "SZ"] where s.hasPrefix(market + ".") && s.count > 3 {
            s = String(s.dropFirst(3)) + "." + market
        }
        if s.hasSuffix(".US") { s = String(s.dropLast(3)) }
        return (s, 1)
    }

    static func option(_ s: String) -> Option? {
        func make(_ root: String, _ y: String, _ m: Int?, _ d: String, _ type: String, _ strike: String) -> Option? {
            guard let y = Int(y), let m, (1...12).contains(m), let d = Int(d), (1...31).contains(d),
                  var k = Decimal(string: strike.replacingOccurrences(of: ",", with: "")) else { return nil }
            // OCC 写法的行权价放大了 1000 倍。
            if !strike.contains("."), strike.count >= 5 { k /= 1000 }
            return Option(root: root, year: y % 100 + 2000, month: m, day: d, call: type.hasPrefix("C"), strike: k)
        }
        if let g = s.groups(#"^-?([A-Z.]{1,6})\s*(\d\d)(\d\d)(\d\d)\s*([CP])(\d+(?:\.\d+)?)$"#) {
            return make(g[0], g[1], Int(g[2]), g[3], g[4], g[5])
        }
        if let g = s.groups(#"^([A-Z.]{1,6})\s+(\d{1,2})/(\d{1,2})/(\d{2,4})\s+\$?([\d,]+\.\d+)\s+([CP])"#) {
            return make(g[0], g[3], Int(g[1]), g[2], g[5], g[4])
        }
        if let g = s.groups(#"^([A-Z.]{1,6})\s+(\d{1,2})/(\d{1,2})/(\d{2,4})\s+(CALL|PUT)\s+\$?([\d,]+\.\d+)"#) {
            return make(g[0], g[3], Int(g[1]), g[2], g[4], g[5])
        }
        if let g = s.groups(#"^([A-Z.]{1,6})\s+(\d{1,2})([A-Z]{3})(\d\d)\s+(\d+(?:\.\d+)?)\s+([CP])$"#) {
            let months = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
            return make(g[0], g[3], months.firstIndex(of: g[2]).map { $0 + 1 }, g[1], g[5], g[4] + (g[4].contains(".") ? "" : ".0"))
        }
        return nil
    }

    /// 雅虎财经用的代码。
    static func quoteSymbol(_ symbol: String) -> String? {
        if let option = option(symbol) { return option.occ }
        if let g = symbol.groups(#"^(\d{6})(?:\.(SH|SS|SZ))?$"#) {
            let shanghai = g[1].isEmpty ? "569".contains(g[0].first!) : g[1] != "SZ"
            return g[0] + (shanghai ? ".SS" : ".SZ")
        }
        if let g = symbol.groups(#"^(\d{1,5})(?:\.HK)?$"#), let n = Int(g[0]) { return String(format: "%04d.HK", n) }
        guard symbol.range(of: #"^[A-Z0-9.^=-]{1,15}$"#, options: .regularExpression) != nil else { return nil }
        // BRK.B 在雅虎写作 BRK-B
        if let g = symbol.groups(#"^([A-Z]+)\.([A-Z])$"#) { return g[0] + "-" + g[1] }
        return symbol
    }
}

extension String {
    /// 正则整体匹配后的各个分组；没匹配到的可选分组为空串。
    func groups(_ pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: self, range: NSRange(startIndex..., in: self)) else { return nil }
        return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: self).map { String(self[$0]) } ?? "" }
    }
}
