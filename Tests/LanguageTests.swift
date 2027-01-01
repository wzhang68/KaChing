import Foundation
import Testing

@MainActor struct LanguageTests {
    private func localizer(_ language: AppLanguage?, domain: String = UUID().uuidString) -> Localizer {
        let l = Localizer(defaults: UserDefaults(suiteName: domain)!, domain: domain)
        l.choose(language)
        return l
    }

    @Test func matchesSystemLanguage() {
        #expect(AppLanguage.match(["en-US", "zh-Hans-US"]) == .english)
        #expect(AppLanguage.match(["ja-JP", "zh-Hans-CN"]) == .simplified)
        #expect(["zh-Hant-HK", "zh-TW", "zh_HK", "zh-Hant"].allSatisfy { AppLanguage.match([$0]) == .traditional })
        #expect(AppLanguage.match(["zh-Hans-HK"]) == .simplified && AppLanguage.match(["zh"]) == .simplified)
        #expect(AppLanguage.match(["fr-FR"]) == .english && AppLanguage.match([]) == .english)
    }

    @Test func translates() {
        let n = 2, one = 1
        let en = localizer(.english), hant = localizer(.traditional), hans = localizer(.simplified)
        #expect([en, hant, hans].map { $0.text("设置") } == ["Settings", "設定", "设置"])
        #expect(en.text("\(n) 笔交易") == "2 trades" && en.text("\(one) 笔交易") == "1 trade")
        #expect(hans.text("\(one) 笔交易") == "1 笔交易" && hant.text("\("AAPL") 已到期") == "AAPL 已到期")
        #expect(en.text("\("TSLA") 拆股：1 股变 \("3") 股") == "TSLA split: 1 share becomes 3")
    }

    @Test func remembersChoice() {
        let domain = UUID().uuidString
        defer { UserDefaults().removePersistentDomain(forName: domain) }
        _ = localizer(.traditional, domain: domain)
        let again = Localizer(defaults: UserDefaults(suiteName: domain)!, domain: domain)
        #expect(again.choice == .traditional)
        again.choose(nil)
        #expect(again.choice == nil)
        #expect(Localizer(defaults: UserDefaults(suiteName: domain)!, domain: domain).choice == nil)
    }

    /// 导出的表头和买卖方向跟着语言走，不管哪种语言都要能导回来。
    @Test(arguments: AppLanguage.allCases) func exportsImportBack(_ language: AppLanguage) throws {
        let l = localizer(language)
        let csv = [l.text("日期,股票,买卖方向,数量,价格,手续费,币种,标签,备注"),
                   "2026-12-01,NVDA,\(l.text("买入")),5,100,1,USD,T,", "2026-12-02,NVDA,\(l.text("卖出")),2,120,0,USD,,"].joined(separator: "\r\n")
        let r = try #require(BrokerImport(data: Data(csv.utf8), fileName: "x.csv")).parse()
        #expect(Set(r.executions.map(\.kind)) == [.buy, .sell])
        #expect(r.executions.contains { $0.tag == "T" && $0.fee == 1 && $0.price == 100 })
    }

    /// 枚举的名字是按 rawValue 查的，编译器发现不了漏译。
    @Test func enumTitlesAreTranslated() {
        let en = localizer(.english)
        let keys = Period.allCases.map(\.rawValue) + BrokerImport.Column.allCases.map(\.rawValue) + BrokerImport.Skip.allCases.map(\.rawValue)
        let missing = keys.filter { !en.text(String.LocalizationValue($0)).allSatisfy(\.isASCII) }
        #expect(missing.isEmpty)
    }
}
