import Foundation
import Observation

/// 界面语言。中文原文就是键，译文在 Localizable.xcstrings。
enum AppLanguage: String, CaseIterable, Identifiable {
    case simplified = "zh-Hans", traditional = "zh-Hant", english = "en"
    var id: Self { self }

    /// 语言自己的叫法，不随界面语言变化。
    var nativeName: String {
        switch self {
        case .simplified: "简体中文"
        case .traditional: "繁體中文"
        case .english: "English"
        }
    }

    var locale: Locale {
        Locale(identifier: self == .simplified ? "zh_CN" : self == .traditional ? "zh_Hant_HK" : "en_US")
    }

    /// 按系统的语言顺序取第一个支持的；都不支持就用英文。
    static func match(_ preferred: [String]) -> AppLanguage {
        for code in preferred.map({ $0.replacingOccurrences(of: "_", with: "-") }) {
            if code.hasPrefix("en") { return .english }
            guard code.hasPrefix("zh") else { continue }
            let parts = code.split(separator: "-")
            if parts.contains("Hans") { return .simplified }
            return parts.contains { ["Hant", "TW", "HK", "MO"].contains($0) } ? .traditional : .simplified
        }
        return .english
    }
}

/// 当前语言。界面里凡是调用过 tr 的地方，切换后会自动刷新，不用重启。
@Observable
final class Localizer: @unchecked Sendable {
    static let shared = Localizer()
    /// 和系统设置里「此 App 的语言」是同一个开关。
    private static let key = "AppleLanguages"

    /// 用户指定的语言；为空时跟随系统。
    private(set) var choice: AppLanguage?
    private(set) var language: AppLanguage
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let bundles: [AppLanguage: Bundle]

    init(defaults: UserDefaults = .standard, domain: String? = Bundle.main.bundleIdentifier) {
        self.defaults = defaults
        let base = Bundle(for: Localizer.self)
        bundles = Dictionary(uniqueKeysWithValues: AppLanguage.allCases.compactMap { language in
            base.path(forResource: language.rawValue, ofType: "lproj").flatMap(Bundle.init(path:)).map { (language, $0) }
        })
        // 只看本 App 自己存的，不算系统全局的语言列表。
        let own = domain.flatMap { defaults.persistentDomain(forName: $0)?[Self.key] as? [String] }
        choice = own.map(AppLanguage.match)
        language = AppLanguage.match(defaults.stringArray(forKey: Self.key) ?? Locale.preferredLanguages)
    }

    func choose(_ new: AppLanguage?) {
        if let new { defaults.set([new.rawValue], forKey: Self.key) } else { defaults.removeObject(forKey: Self.key) }
        choice = new
        language = new ?? AppLanguage.match(defaults.stringArray(forKey: Self.key) ?? Locale.preferredLanguages)
    }

    func text(_ key: String.LocalizationValue) -> String {
        let language = language
        return String(localized: key, bundle: bundles[language] ?? .main, locale: language.locale)
    }
}

/// 翻译界面文字。
func tr(_ key: String.LocalizationValue) -> String { Localizer.shared.text(key) }

/// 键不是字面量时用（枚举的 rawValue）。
func tr(key: String) -> String { Localizer.shared.text(String.LocalizationValue(key)) }
