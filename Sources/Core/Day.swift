import Foundation

/// 一个日历日。存成 "2026-12-24" 而不是时间点，换时区时日期不会漂移。
struct Day: Hashable, Comparable, Codable, Sendable {
    let year: Int
    let month: Int
    let day: Int

    /// 全 App 统一使用的日历：公历，周一为一周的第一天。
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        c.locale = Locale(identifier: "zh_CN")
        c.firstWeekday = 2
        return c
    }

    static var today: Day { Day(Date()) }

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    init(_ date: Date) {
        let c = Self.calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year!, month: c.month!, day: c.day!)
    }

    /// 某个时区里的日期。
    init(_ date: Date, in zone: TimeZone) {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        let parts = c.dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year!, month: parts.month!, day: parts.day!)
    }

    /// 美股当地的今天。
    static var newYork: Day { Day(Date(), in: TimeZone(identifier: "America/New_York")!) }

    init?(string: String) {
        let parts = string.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        self.init(year: parts[0], month: parts[1], day: parts[2])
    }

    /// 取中午，避开夏令时切换在零点造成的边界问题。
    var date: Date {
        Self.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    var string: String { String(format: "%04d-%02d-%02d", year, month, day) }

    func adding(_ value: Int, _ unit: Calendar.Component = .day) -> Day {
        Day(Self.calendar.date(byAdding: unit, value: value, to: date)!)
    }

    func days(to other: Day) -> Int {
        Self.calendar.dateComponents([.day], from: Self.calendar.startOfDay(for: date), to: Self.calendar.startOfDay(for: other.date)).day!
    }

    var startOfMonth: Day { Day(year: year, month: month, day: 1) }

    static func < (a: Day, b: Day) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.singleValueContainer()
        let raw = try box.decode(String.self)
        guard let value = Day(string: raw) else {
            throw DecodingError.dataCorruptedError(in: box, debugDescription: "Bad day: \(raw)")
        }
        self = value
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        try box.encode(string)
    }
}
