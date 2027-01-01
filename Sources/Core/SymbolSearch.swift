import Foundation

/// 搜索到的一只股票。
struct Listing: Identifiable, Hashable, Sendable {
    /// 本 App 里的写法："NVDA"、"00700"、"600519"
    var symbol: String
    var name: String
    var market: String
    var id: String { symbol }
}

/// 按代码、中文名、拼音或英文名找股票。先查腾讯财经，查不到再用雅虎（英文名更全）。
enum SymbolSearch {
    @Sendable static func search(_ text: String) async -> [Listing] {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, text.count <= 40, Instrument.option(text.uppercased()) == nil else { return [] }
        let found = await get("https://smartbox.gtimg.cn/s3/", ["q": text.lowercased(), "t": "all"]).map(parseTencent) ?? []
        if !found.isEmpty || Task.isCancelled { return rank(found, text) }
        guard text.count > 1, text.allSatisfy(\.isASCII) else { return [] }
        return rank(await get("https://query1.finance.yahoo.com/v1/finance/search",
                              ["q": text, "quotesCount": "10", "newsCount": "0"]).map(parseYahoo) ?? [], text)
    }

    /// 代码完全一致的排最前，其余保持原来的顺序。
    static func rank(_ list: [Listing], _ text: String) -> [Listing] {
        let key = Instrument.quoteSymbol(Instrument.normalize(text).symbol)
        var seen = Set<String>()
        let list = list.filter { seen.insert($0.symbol).inserted }
        let exact = list.filter { key != nil && Instrument.quoteSymbol($0.symbol) == key }
        return Array((exact + list.filter { !exact.contains($0) }).prefix(6))
    }

    /// 返回内容形如 v_hint="us~nvda.oq~\u82f1\u4f1f\u8fbe~ywd~GP^hk~00700~…~GP"
    static func parseTencent(_ data: Data) -> [Listing] {
        guard let raw = String(data: data, encoding: .utf8), let start = raw.firstIndex(of: "\""),
              let end = raw.lastIndex(of: "\""), start < end,
              let text = try? JSONDecoder().decode(String.self, from: Data(raw[start...end].utf8)) else { return [] }
        return text.components(separatedBy: "^").compactMap { item in
            let f = item.components(separatedBy: "~")
            // 只要股票和场内基金，不要指数、窝轮和场外基金。
            guard f.count >= 5, ["GP", "ETF", "LOF", "QDII", "FJ"].contains(where: f[4].hasPrefix) else { return nil }
            switch f[0] {
            case "us":
                // 最后一段是交易所：brk.b.n → BRK.B
                let code = f[1].split(separator: ".").dropLast().joined(separator: ".").uppercased()
                return code.isEmpty ? nil : Listing(symbol: code, name: tidy(f[2]), market: tr("美股"))
            case "hk": return Listing(symbol: f[1], name: tidy(f[2]), market: tr("港股"))
            case "sh", "sz": return mainland(f[1], f[0].uppercased(), tidy(f[2]))
            default: return nil
            }
        }
    }

    static func parseYahoo(_ data: Data) -> [Listing] {
        struct Reply: Decodable {
            struct Item: Decodable { let symbol: String?, shortname: String?, longname: String?, quoteType: String? }
            let quotes: [Item]?
        }
        return ((try? JSONDecoder().decode(Reply.self, from: data))?.quotes ?? []).compactMap { q in
            guard let code = q.symbol, q.quoteType == "EQUITY" || q.quoteType == "ETF" else { return nil }
            let name = q.longname ?? q.shortname ?? ""
            if let g = code.groups(#"^(\d{4,5})\.HK$"#), let n = Int(g[0]) {
                return Listing(symbol: String(format: "%05d", n), name: name, market: tr("港股"))
            }
            if let g = code.groups(#"^(\d{6})\.(SS|SZ)$"#) { return mainland(g[0], g[1] == "SS" ? "SH" : "SZ", name) }
            // 带其他后缀的是别国市场，币种不支持。
            guard let g = code.groups(#"^([A-Z]+)(?:-([A-Z]))?$"#) else { return nil }
            return Listing(symbol: g[1].isEmpty ? g[0] : g[0] + "." + g[1], name: name, market: tr("美股"))
        }
    }

    /// 六位代码默认能推断出交易所；推断不对时带上后缀。
    private static func mainland(_ code: String, _ exchange: String, _ name: String) -> Listing {
        let full = code + "." + exchange
        return Listing(symbol: Instrument.quoteSymbol(code) == Instrument.quoteSymbol(full) ? code : full,
                       name: name, market: exchange == "SH" ? tr("沪市") : tr("深市"))
    }

    /// 接口里的英文全是小写，还和 etf 连在一起。
    private static func tidy(_ name: String) -> String {
        guard !name.allSatisfy(\.isASCII) else { return name == name.lowercased() ? name.capitalized.replacingOccurrences(of: "Etf", with: "ETF") : name }
        return name.replacingOccurrences(of: "etf(?=[a-z])", with: "ETF ", options: .regularExpression)
            .replacingOccurrences(of: "etf", with: "ETF")
    }

    private static func get(_ base: String, _ query: [String: String]) async -> Data? {
        var parts = URLComponents(string: base)!
        parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        // "+" 默认不转义，会被当成空格。
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: parts.url!, timeoutInterval: 8)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}
