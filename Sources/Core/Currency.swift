import Foundation

enum Currency: String, CaseIterable, Identifiable, Sendable {
    case usd = "USD", cny = "CNY", hkd = "HKD"
    var id: Self { self }

    var sign: String { self == .usd ? "$" : self == .cny ? "¥" : "HK$" }
    var name: String { self == .usd ? tr("美元") : self == .cny ? tr("人民币") : tr("港币") }
    /// 1 美元兑多少，雅虎的代码；美元自己不用查。
    var rateSymbol: String? { self == .usd ? nil : rawValue + "=X" }

    /// 从股票代码看币种；中文名之类看不出来的返回 nil。
    static func infer(_ symbol: String) -> Currency? {
        if Instrument.option(symbol) != nil { return .usd }
        if symbol.groups(#"^(\d{6})(\.(SH|SS|SZ))?$"#) != nil { return .cny }
        if symbol.groups(#"^(\d{1,5})(\.HK)?$"#) != nil { return .hkd }
        return symbol.groups(#"^([A-Z][A-Z0-9]*([.-][A-Z]+)?)$"#) != nil ? .usd : nil
    }

    /// 券商文件里的写法。
    static func parse(_ text: String) -> Currency? {
        switch text.uppercased().trimmingCharacters(in: .whitespaces) {
        case "USD", "US$", "美元": .usd
        case "HKD", "HK$", "港币", "港元": .hkd
        case "CNY", "RMB", "CNH", "人民币", "人民币元": .cny
        default: nil
        }
    }

    /// 只在和代码推断不一致时才需要存下来。
    static func stored(_ currency: Currency, for symbol: String) -> String? {
        infer(symbol) == currency ? nil : currency.rawValue
    }
}

/// 有币种的记录。currency 为空时按代码推断，推断不出来就当作主货币。
protocol Priced {
    var symbol: String { get }
    var currency: String? { get }
}

extension Priced {
    func money(_ main: Currency) -> Currency {
        currency.flatMap(Currency.init) ?? Currency.infer(symbol) ?? main
    }
}

extension Trade: Priced {}
extension Execution: Priced {}
extension Position: Priced {}
