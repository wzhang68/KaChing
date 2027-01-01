import SwiftUI
import Observation

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255,
                  green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    /// 随浅色 / 深色模式切换。
    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) {
            NSColor(Color(hex: $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light))
        })
        #else
        Color(uiColor: UIColor { UIColor(Color(hex: $0.userInterfaceStyle == .dark ? dark : light)) })
        #endif
    }

    static let page = adaptive(0xF5F5F3, 0x0F0F10)
    static let card = adaptive(0xFFFFFF, 0x1C1C1E)
    static let ink = adaptive(0x1A1A1A, 0xF2F2F0)
    static let onInk = adaptive(0xFFFFFF, 0x1A1A1A)
    static let field = adaptive(0xEFEFEC, 0x2A2A2D)
    // 图形用色已做过色弱可辨性检查；浅色下的文字用更深一档保证清晰。
    static let teal = adaptive(0x0E9F8A, 0x14A88A)
    static let tealText = adaptive(0x0A7D6C, 0x2BC4A4)
    static let coral = adaptive(0xD9363E, 0xEB5757)
    static let coralText = adaptive(0xC92F37, 0xF47373)
}

/// 用户偏好：货币符号、涨跌颜色。
@MainActor @Observable
final class Preferences {
    /// 主货币：所有合计都折算成它。
    var main: Currency { didSet { UserDefaults.standard.set(main.sign, forKey: "currency") } }
    /// 隐藏所有金额和数量。
    var hidden: Bool { didSet { UserDefaults.standard.set(hidden, forKey: "hidesAmounts") } }
    /// 行情、搜索和图标会把股票代码发给外部网站，可以关掉。
    var fetchesQuotes: Bool { didSet { UserDefaults.standard.set(!fetchesQuotes, forKey: "quotesOff") } }
    var redIsGain: Bool { didSet { UserDefaults.standard.set(redIsGain, forKey: "redIsGain") } }

    init() {
        let sign = UserDefaults.standard.string(forKey: "currency")
        main = Currency.allCases.first { $0.sign == sign } ?? .usd
        hidden = UserDefaults.standard.bool(forKey: "hidesAmounts")
        fetchesQuotes = !UserDefaults.standard.bool(forKey: "quotesOff")
        redIsGain = UserDefaults.standard.bool(forKey: "redIsGain")
    }

    func mark(_ value: Decimal) -> Color {
        value == 0 ? .secondary : (value > 0) == redIsGain ? .coral : .teal
    }

    func text(_ value: Decimal) -> Color {
        value == 0 ? .secondary : (value > 0) == redIsGain ? .coralText : .tealText
    }

    /// 不带正号的金额，市值、成本用。
    func plain(_ value: Decimal, _ currency: Currency? = nil, reveal: Bool = false) -> String {
        hidden && !reveal ? Self.mask : (value < 0 ? "−" : "") + (currency ?? main).sign + Format.amount(abs(value))
    }

    /// "+$1,234.50"
    func money(_ value: Decimal, _ currency: Currency? = nil, reveal: Bool = false) -> String {
        hidden && !reveal ? Self.mask : Format.sign(value) + (currency ?? main).sign + Format.amount(abs(value))
    }

    func compact(_ value: Decimal) -> String { hidden ? "••" : Format.compact(value) }
    func quantity(_ value: Decimal) -> String { hidden ? "••" : Format.number(value, digits: 4) }

    /// 带单位的数量：股票按股，期权按张。
    func units(_ value: Decimal, _ multiplier: Decimal = 1) -> String {
        let n = quantity(value)
        if value == 1, !hidden { return multiplier == 1 ? tr("1 股") : tr("1 张") }
        return multiplier == 1 ? tr("\(n) 股") : tr("\(n) 张")
    }

    private static let mask = "••••"
}

enum Format {
    static var locale: Locale { Localizer.shared.language.locale }
    private static var chinese: Bool { Localizer.shared.language != .english }

    static func sign(_ value: Decimal) -> String { value > 0 ? "+" : value < 0 ? "−" : "" }

    static func number(_ value: Decimal, digits: Int = 2) -> String {
        value.formatted(.number.precision(.fractionLength(0...digits)).locale(locale))
    }

    /// 金额：整数不带小数，否则固定两位。
    static func amount(_ value: Decimal) -> String {
        let value = value.rounded(2)
        return value.formatted(.number.precision(.fractionLength(value.rounded(0) == value ? 0 : 2)).locale(locale))
    }

    /// 日历格子、坐标轴用的短数字："+320"、"−1.2万"、"−12K"
    static func compact(_ value: Decimal) -> String {
        let size = abs(value)
        if chinese {
            let traditional = Localizer.shared.language == .traditional
            if size >= 100_000_000 { return sign(value) + number(size / 100_000_000, digits: 1) + (traditional ? "億" : "亿") }
            if size >= 10_000 { return sign(value) + number(size / 10_000, digits: 1) + (traditional ? "萬" : "万") }
        } else {
            if size >= 1_000_000 { return sign(value) + number(size / 1_000_000, digits: 1) + "M" }
            if size >= 10_000 { return sign(value) + number(size / 1000, digits: 1) + "K" }
        }
        return sign(value) + number(size, digits: size < 10 ? 1 : 0)
    }

    static func percent(_ value: Double, signed: Bool = false) -> String {
        let text = abs(value).formatted(.percent.precision(.fractionLength(0...1)).locale(locale))
        return (signed ? (value > 0 ? "+" : value < 0 ? "−" : "") : "") + text
    }

    static func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale))
    }

    private static var style: Date.FormatStyle { Date.FormatStyle(locale: locale, calendar: Day.calendar) }

    static func month(_ day: Day) -> String {
        chinese ? "\(day.year)年\(day.month)月" : day.date.formatted(style.month(.wide).year())
    }

    /// 坐标轴上的月份。
    static func shortMonth(_ day: Day) -> String {
        chinese ? "\(day.year % 100)年\(day.month)月" : day.date.formatted(style.month(.abbreviated)) + " ’\(day.year % 100)"
    }

    /// 同一年里的坐标轴，只写月份。
    static func monthOnly(_ day: Day) -> String {
        chinese ? "\(day.month)月" : day.date.formatted(style.month(.abbreviated))
    }

    static func day(_ day: Day) -> String {
        let today = Day.today
        if day == today { return tr("今天") }
        if day == today.adding(-1) { return tr("昨天") }
        let sameYear = day.year == today.year
        guard chinese else {
            let format = style.weekday(.abbreviated).month(.abbreviated).day()
            return day.date.formatted(sameYear ? format : format.year())
        }
        let week = ["日", "一", "二", "三", "四", "五", "六"][Day.calendar.component(.weekday, from: day.date) - 1]
        let prefix = Localizer.shared.language == .simplified ? "周" : "週"
        return (sameYear ? "" : "\(day.year)年") + "\(day.month)月\(day.day)日 " + prefix + week
    }

    /// 周一开头的星期表头。
    static var weekdays: [String] { chinese ? ["一", "二", "三", "四", "五", "六", "日"] : ["M", "T", "W", "T", "F", "S", "S"] }
}

extension View {
    func card(padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.card, in: .rect(cornerRadius: 18, style: .continuous))
    }
}

/// 页面骨架：统一背景、边距和最大宽度。
struct Page<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView {
            VStack(spacing: 14) { content }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
        }
        .background(Color.page)
    }
}
