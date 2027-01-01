import Foundation
import ImageIO
import Vision

/// 图上的一段文字。坐标归一化，原点在左上角。
struct TextBox: Hashable {
    var text: String
    var x: Double, y: Double, width: Double, height: Double
    var midX: Double { x + width / 2 }
    var midY: Double { y + height / 2 }
}

/// 在本机识别券商截图里的成交，图片不上传。
enum ScreenshotParser {
    /// 认出来的一笔；认不准的字段留空，由用户补。
    struct Found: Hashable {
        var kind: Execution.Kind
        var symbol = ""
        var quantity: Decimal?
        var price: Decimal?
        var day: Day?
        var complete: Bool { !symbol.isEmpty && quantity != nil && price != nil }
    }

    static func read(_ data: Data) throws -> [Found] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw CocoaError(.fileReadCorruptFile) }
        return try read(image)
    }

    static func read(_ image: CGImage) throws -> [Found] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        return parse((request.results ?? []).compactMap { r in
            guard let text = r.topCandidates(1).first?.string else { return nil }
            let b = r.boundingBox
            return TextBox(text: text, x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
        })
    }

    // MARK: 理解版面

    static func parse(_ boxes: [TextBox], today: Day = .today) -> [Found] {
        let rows = rows(boxes.map {
            var b = $0
            b.text = (b.text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? b.text).trimmingCharacters(in: .whitespaces)
            return b
        }.filter { !$0.text.isEmpty })
        guard !rows.isEmpty else { return [] }

        // 每个「买入 / 卖出」对应一笔；同一行两个都有的是筛选栏或底部按钮。
        let anchors = rows.indices.compactMap { i -> (Int, Execution.Kind)? in
            let sides = Set(rows[i].compactMap { side($0.text) })
            return sides.count == 1 && !rows[i].contains { bothSides($0.text) } ? (i, sides.first!) : nil
        }
        if anchors.count > 1 {
            let blocks = split(rows, anchors.map(\.0))
            let header = Array(rows[..<blocks[0].lowerBound])
            var lastDay: Day? = header.reversed().lazy.compactMap { dateOnly($0, today) }.first
            var found: [Found] = []
            for (range, anchor) in zip(blocks, anchors) {
                var block = Array(rows[range])
                // 块尾单独一行的日期，是下一组的标题。
                var next: Day?
                if range.upperBound - 1 > anchor.0, let day = dateOnly(block.last!, today) { next = day; block.removeLast() }
                if range.lowerBound < anchor.0, let day = dateOnly(block[0], today) { lastDay = day; block.removeFirst() }
                if !cancelled(block), var item = read(block, header, anchor.1, today) {
                    if item.day == nil { item.day = lastDay }
                    if !item.symbol.isEmpty || item.quantity != nil { found.append(item) }
                }
                if let next { lastDay = next }
            }
            if found.filter(\.complete).count > 1 { return found.filter { !$0.symbol.isEmpty && ($0.quantity != nil || $0.price != nil) } }
        }
        // 详情页：整张图是一笔。
        guard let anchor = anchors.first, !cancelled(rows), let item = read(rows, [], anchor.1, today),
              item.quantity != nil || item.price != nil else { return [] }
        return [item]
    }

    private static func rows(_ boxes: [TextBox]) -> [[TextBox]] {
        var rows: [[TextBox]] = []
        for box in boxes.sorted(by: { $0.midY < $1.midY }) {
            if let last = rows.last?.last, abs(last.midY - box.midY) < 0.5 * min(last.height, box.height) {
                rows[rows.count - 1].append(box)
            } else { rows.append([box]) }
        }
        return rows.map { $0.sorted { $0.x < $1.x } }
    }

    /// 相邻两笔之间，在行距最大的地方切开。
    private static func split(_ rows: [[TextBox]], _ anchors: [Int]) -> [Range<Int>] {
        func gap(_ i: Int) -> Double { // 第 i 行与上一行之间的空隙
            rows[i].map(\.y).min()! - rows[i - 1].map { $0.y + $0.height }.max()!
        }
        var cuts: [Int] = []
        for (a, b) in zip(anchors, anchors.dropFirst()) { cuts.append(((a + 1)...b).max { gap($0) < gap($1) }!) }
        // 首尾两块没有邻居，按中间各块的形状推。
        let above = zip(cuts, anchors.dropFirst()).map { $1 - $0 }.max() ?? 0
        let below = zip(cuts, anchors).map { $0 - $1 }.max() ?? 1
        let first = max(0, anchors[0] - above), last = min(rows.count, anchors.last! + below)
        let bounds = [first] + cuts + [last]
        return zip(bounds, bounds.dropFirst()).map { $0..<$1 }
    }

    private static func read(_ rows: [[TextBox]], _ header: [[TextBox]], _ kind: Execution.Kind, _ today: Day) -> Found? {
        var item = Found(kind: kind)
        let tokens = rows.flatMap { $0 }
        let (symbol, used) = symbol(tokens)
        item.symbol = symbol
        item.day = tokens.lazy.filter { hasClock($0.text) }.compactMap { date($0.text, today) }.first
            ?? tokens.lazy.compactMap { date($0.text, today) }.first

        // "10 shares at $190.50"、"100 @ 190.50"
        for row in rows {
            let line = row.map(\.text).joined(separator: " ")
            if let g = line.groups(#"(?i)(?<![\d:.-])(\d[\d,]*\.?\d*)\s*(?:股|shares?|contracts?|张)?(?:\s+of\s+\S+)?\s*(?:@|\bat\b|[x×]|以)\s*(?:US)?\$?\s*(\d[\d,]*\.?\d*)(?![\d,.]*:)"#),
               let q = BrokerImport.number(g[0]), let p = BrokerImport.number(g[1]), q > 0 {
                item.quantity = q
                item.price = p
                return item
            }
        }
        let numbers = tokens.filter { $0 != used && date($0.text, today) == nil && !hasClock($0.text) && !$0.text.contains("%") }
        item.quantity = labelled(quantityLabels, rows, header, used)
        item.price = labelled(priceLabels, rows, header, used)
        if item.quantity == nil || item.price == nil {
            let values = numbers.compactMap { box in number(box.text).map { (text: box.text, value: abs($0)) } }.filter { $0.value > 0 }
            // 三个数里两个相乘等于第三个，就能确定谁是数量和价格。
            search: for q in values where q.value == q.value.rounded(0) || item.quantity == q.value {
                for p in values where p.value != q.value || values.filter({ $0.value == q.value }).count > 1 {
                    let product = q.value * p.value
                    guard item.quantity == nil || item.quantity == q.value, item.price == nil || item.price == p.value,
                          q.value > 1, !q.text.contains("$"), !(p.value == p.value.rounded(0) && !p.text.contains(".") && q.text.contains(".")),
                          values.contains(where: { $0.value > p.value && abs($0.value - product) < product / 200 }) else { continue }
                    item.quantity = q.value
                    item.price = p.value
                    break search
                }
            }
            let decimals = values.filter { $0.text.contains(".") || $0.text.contains("$") }
            let whole = values.filter { !$0.text.contains(".") && !$0.text.contains("$") }
            if item.quantity == nil { item.quantity = whole.first { $0.value != item.price }?.value }
            if item.price == nil { item.price = decimals.first { $0.value != item.quantity }?.value }
        }
        return item
    }

    // MARK: 认字段

    private static let quantityLabels = ["成交数量", "已成交数量", "成交量", "已成交", "filled quantity", "filled qty", "filled", "数量", "股数",
                                         "quantity", "qty", "shares", "成交/委托", "委托数量"]
    private static let priceLabels = ["成交均价", "成交价格", "成交价", "均价", "average price", "avg. price", "avg price", "avg fill price",
                                      "filled price", "fill price", "价格", "price", "委托价格", "委托价"]

    private static func labelled(_ names: [String], _ rows: [[TextBox]], _ header: [[TextBox]], _ used: TextBox?) -> Decimal? {
        func value(_ box: TextBox) -> Decimal? { box == used ? nil : number(box.text).flatMap { $0 > 0 ? $0 : nil } }
        func overlaps(_ a: TextBox, _ b: TextBox) -> Bool { min(a.x + a.width, b.x + b.width) > max(a.x, b.x) }
        for name in names {
            for (i, row) in rows.enumerated() {
                for (j, box) in row.enumerated() where box.text.lowercased().hasPrefix(name) {
                    let rest = String(box.text.dropFirst(name.count)).trimmingCharacters(in: CharacterSet(charactersIn: ":： "))
                    if let v = number(rest), v > 0 { return v }
                    guard rest.isEmpty || rest.hasPrefix("(") || rest.hasPrefix("/") else { continue }
                    if j + 1 < row.count, let v = value(row[j + 1]) { return v }
                    // 标签在上、数字在下。
                    if i + 1 < rows.count, let v = rows[i + 1].filter({ overlaps($0, box) }).compactMap(value).first { return v }
                }
            }
            // 列表页的表头在所有行的最上面。
            for box in header.flatMap({ $0 }) where box.text.lowercased().hasPrefix(name) {
                if let v = rows.flatMap({ $0 }).filter({ overlaps($0, box) && !hasClock($0.text) }).compactMap(value).first { return v }
            }
        }
        return nil
    }

    private static func number(_ text: String) -> Decimal? {
        var s = text.replacingOccurrences(of: #"(?i)\s*(股|shares?|张|contracts?|美元|港元|港币|元)$"#, with: "", options: .regularExpression)
        // "100/100" 是已成交 / 委托
        if let g = s.groups(#"^(\d[\d,]*)\s*/\s*\d[\d,]*$"#) { s = g[0] }
        return BrokerImport.number(s)
    }

    private static func side(_ text: String) -> Execution.Kind? {
        let s = text.lowercased()
        if bothSides(s) { return nil }
        if s.range(of: #"买入|买进|^买$|\b(buy|bought)\b|^b$"#, options: .regularExpression) != nil { return .buy }
        // 挨着的 l 常被认成一个，或者认成 1、i、|。
        if s.range(of: #"卖出|沽出|^卖$|(?<![a-z])(se[l1i|!]{1,3}|so[l1i|!]d)(?![a-z])|^s$"#, options: .regularExpression) != nil { return .sell }
        return nil
    }

    private static func bothSides(_ text: String) -> Bool {
        let s = text.lowercased()
        return (s.contains("买") && s.contains("卖")) || (s.contains("buy") && s.contains("sell"))
    }

    private static func cancelled(_ rows: [[TextBox]]) -> Bool {
        rows.contains { $0.contains { $0.text.range(of: #"(?i)已撤|废单|待成交|未成交|cancell?ed|rejected|pending"#, options: .regularExpression) != nil } }
    }

    private static let notSymbols: Set<String> = [
        "USD", "HKD", "CNY", "RMB", "US", "HK", "SH", "SZ", "BUY", "SELL", "ETF", "DAY", "GTC", "EST", "EDT", "ET", "AM", "PM", "IOC", "LMT",
        "MKT", "ID", "NYSE", "ARCA", "AMEX", "INC", "CORP", "LTD", "ADR", "LLC", "CO", "PLC", "AVG", "QTY", "TOTAL", "STOCK", "OPEN", "CLOSE",
        "LIMIT", "ORDER", "VIP", "IRA", "ROTH", "OK", "FEE", "FEES", "TAX", "SEC", "TAF", "ALL", "NEW", "LV", "PRICE", "DATE", "TIME", "TYPE",
        "SIDE", "CALL", "PUT", "GMT", "UTC", "SOLD", "PRO", "A", "B", "S", "P", "L", "X", "N",
    ]

    private static func symbol(_ boxes: [TextBox]) -> (String, TextBox?) {
        for box in boxes where Instrument.option(box.text.uppercased()) != nil { return (Instrument.normalize(box.text).symbol, box) }
        for pattern in [#"\b([A-Z]{1,5}(?:\.[A-Z])?\.US)\b"#, #"\b(US\.[A-Z]{1,5})\b"#, #"\((?:[A-Za-z]+:\s*)?([A-Z]{1,5}(?:\.[A-Z])?)\)"#,
                        #"(?<![\d.,])(\d{4,5}\.HK)\b"#, #"(?<![\d.,])(0\d{4})(?![\d.,:])"#, #"(?<![\d.,])([03689]\d{5})(?:\.(?:SH|SZ))?(?![\d.,:])"#] {
            for box in boxes {
                if let g = box.text.groups(pattern), !notSymbols.contains(g[0]) { return (Instrument.normalize(g[0]).symbol, box) }
            }
        }
        for minimum in [2, 1] {
            for box in boxes {
                var text = box.text[...]
                while let r = text.range(of: "(?<![A-Za-z0-9$.])[A-Z]{\(minimum),5}(?:\\.[A-Z])?(?![A-Za-z0-9])", options: .regularExpression) {
                    let word = String(text[r])
                    if !notSymbols.contains(word) { return (word, box) }
                    text = text[r.upperBound...]
                }
            }
        }
        return ("", nil)
    }

    // MARK: 日期

    private static func hasClock(_ text: String) -> Bool { text.range(of: #"\d{1,2}:\d{2}"#, options: .regularExpression) != nil }

    /// 整行只有一个日期、没有时刻。
    private static func dateOnly(_ row: [TextBox], _ today: Day) -> Day? {
        row.count == 1 && !hasClock(row[0].text) ? date(row[0].text, today) : nil
    }

    private static func date(_ text: String, _ today: Day) -> Day? {
        let s = text.replacingOccurrences(of: #"^[^\d]*(时间|日期|date|time|at)[:： ]*"#, with: "", options: [.regularExpression, .caseInsensitive])
        if let (day, _) = BrokerImport.date(s, dayFirst: false) { return day }
        if s.range(of: "^(今天|今日|today)", options: [.regularExpression, .caseInsensitive]) != nil { return today }
        if s.range(of: "^(昨天|昨日|yesterday)", options: [.regularExpression, .caseInsensitive]) != nil { return today.adding(-1) }
        // 没写年份：取最近的、不在未来的那一年。
        var month: Int?, day: Int?
        if let g = s.groups(#"^(\d{1,2})[-/月](\d{1,2})(?:日|\s|,|$)"#) { (month, day) = (Int(g[0]), Int(g[1])) }
        if let g = s.groups(#"^([A-Za-z]{3})[a-z]*\.? (\d{1,2})(?:\D|$)"#) {
            month = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"].firstIndex(of: g[0].lowercased()).map { $0 + 1 }
            day = Int(g[1])
        }
        guard let month, let day, (1...12).contains(month), (1...31).contains(day) else { return nil }
        for year in [today.year, today.year - 1] {
            let d = Day(year: year, month: month, day: day)
            if Day(d.date) == d, d <= today.adding(1) { return d }
        }
        return nil
    }
}
