import XCTest

/// 在 iPhone 模拟器上走一遍真实操作。各个类互不依赖，可以并行跑。
class AppTestCase: XCTestCase {
    func launch(_ extra: String...) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uitest", "-AppleLanguages", "(zh-Hans)", "-entryMode", "填盈亏", "-period", "全部", "-currency", "$", "-hidesAmounts", "NO", "-comparesIndex", "NO"] + extra
        app.launch()
        return app
    }

    func type(_ text: String, into field: XCUIElement, _ app: XCUIApplication) {
        XCTAssert(field.waitForExistence(timeout: 5))
        field.tap()
        if app.buttons["Continue"].exists { app.buttons["Continue"].tap() } // 系统首次键盘引导
        field.typeText(text)
    }

    func capture(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}

final class QuickEntryTests: AppTestCase {
    /// 直接填盈亏，连记两笔，重启后还在。
    func testQuickEntryPersists() {
        var app = launch("-reset", "-form")
        XCTAssertFalse(app.buttons["保存"].isEnabled)
        type("nvda", into: app.textFields["代码或名称，如 AAPL"], app)
        type("320.5", into: app.textFields["0"], app)
        capture("quick-form", app)
        app.buttons["保存，再记一笔"].tap()
        XCTAssert(app.staticTexts["已保存 1 笔"].waitForExistence(timeout: 3))
        app.buttons["NVDA"].tap() // 最近用过的股票
        app.buttons["亏"].tap()
        type("100", into: app.textFields["0"], app)
        app.buttons["保存"].tap()
        XCTAssert(app.staticTexts["+$220.50"].firstMatch.waitForExistence(timeout: 5))
        app.terminate()
        app = launch()
        XCTAssert(app.staticTexts["+$220.50"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["设置"].tap()
        XCTAssert(app.buttons["选择同步文件夹…"].waitForExistence(timeout: 5))
        capture("settings", app)
    }
}

final class PriceEntryTests: AppTestCase {
    /// 按买卖价算 (12 - 10) * 100 - 1 = 199，再编辑、删除。
    func testPriceEntryEditDelete() {
        let app = launch("-reset", "-records", "-form")
        type("AMD", into: app.textFields["代码或名称，如 AAPL"], app)
        app.buttons["按价算"].tap()
        type("10", into: app.textFields["买入价"], app)
        type("12", into: app.textFields["卖出价"], app)
        type("100", into: app.textFields["数量"], app)
        type("1", into: app.textFields["手续费（可不填）"], app)
        XCTAssert(app.staticTexts["+$199"].exists)
        capture("price-form", app)
        app.buttons["保存"].tap()

        let row = app.buttons.containing(.staticText, identifier: "AMD").firstMatch
        XCTAssert(row.waitForExistence(timeout: 5))
        row.tap()
        app.buttons["填盈亏"].tap()
        type(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + "50", into: app.textFields["0"], app)
        app.buttons["亏"].tap()
        app.buttons["保存"].tap()
        XCTAssert(app.staticTexts["−$50"].waitForExistence(timeout: 5))
        row.tap()
        app.buttons["删除"].firstMatch.tap()
        let inSheet = app.sheets.buttons["删除"]
        let confirm = inSheet.exists ? inSheet : app.buttons.matching(identifier: "删除").element(boundBy: 1)
        XCTAssert(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        XCTAssert(app.staticTexts["还没有记录"].waitForExistence(timeout: 5))
    }
}

final class HoldingsTests: AppTestCase {
    /// 买 100 股，卖 40 股，持仓剩 60；手动填现价后有浮动盈亏。
    func testBuySellAndFloatingProfit() {
        let app = launch("-reset", "-holdings")
        app.buttons["记买入"].tap()
        type("nvda", into: app.textFields["代码或名称，如 AAPL"], app)
        type("10", into: app.textFields["价格"], app)
        type("100", into: app.textFields["数量"], app)
        app.buttons["保存"].tap()
        let row = app.buttons.containing(.staticText, identifier: "NVDA").firstMatch
        XCTAssert(row.waitForExistence(timeout: 5))
        row.tap()
        app.buttons["卖出"].firstMatch.tap()
        type("12", into: app.textFields["价格"], app)
        type("40", into: app.textFields["数量"], app)
        XCTAssert(app.staticTexts["+$80"].waitForExistence(timeout: 3))
        capture("sell-form", app)
        app.buttons["保存"].tap()
        XCTAssert(app.staticTexts["60 股"].waitForExistence(timeout: 5))
        app.buttons["更多"].tap()
        app.buttons["手动填现价…"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssert(field.waitForExistence(timeout: 3))
        field.typeText("15")
        app.alerts.buttons["保存"].tap()
        XCTAssert(app.staticTexts["+$300"].waitForExistence(timeout: 5))
        capture("position", app)
    }

    /// 导入示例文件，持仓和已了结记录都要对。
    func testImport() {
        let app = launch("-reset", "-holdings", "-import")
        let confirm = app.buttons["导入 4 笔"]
        XCTAssert(confirm.waitForExistence(timeout: 5))
        capture("import", app)
        confirm.tap()
        XCTAssert(app.staticTexts["20 股 · 成本 498"].waitForExistence(timeout: 5))
        app.buttons["记录"].tap()
        XCTAssert(app.staticTexts["+$419.98"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["收益"].tap()
        app.buttons["设置"].tap()
        XCTAssert(app.buttons["撤销"].waitForExistence(timeout: 5))
        capture("settings", app)
    }
}

final class InsightTests: AppTestCase {
    /// 演示数据里有一笔到期期权和一次拆股，处理完就不再提示；再看隐藏金额和对比大盘。
    func testSuggestionsHideAndCompare() {
        let app = launch("-demo", "-holdings")
        XCTAssert(app.staticTexts["待确认"].waitForExistence(timeout: 8))
        capture("suggestions", app)
        app.buttons["作废"].tap()
        XCTAssert(app.buttons["确认"].waitForExistence(timeout: 3))
        app.buttons["确认"].tap()
        XCTAssert(app.staticTexts["待确认"].waitForNonExistence(timeout: 3))
        XCTAssert(app.staticTexts["60 股 · 成本 154"].exists) // TSLA 20 股 462 → 60 股 154
        app.buttons["收益"].tap()
        XCTAssert(app.buttons["对比标普 500"].waitForExistence(timeout: 5))
        app.buttons["隐藏金额"].firstMatch.tap()
        XCTAssert(app.staticTexts["••••"].firstMatch.waitForExistence(timeout: 3))
        capture("hidden", app)
    }
}

final class ScreenshotEntryTests: AppTestCase {
    /// 识别一张画出来的成交列表，核对后保存，再给它加标签。
    func testScreenshotAndTag() {
        let app = launch("-reset", "-ocr", "-records")
        let save = app.buttons["保存 2 笔"]
        XCTAssert(save.waitForExistence(timeout: 20))
        capture("screenshot", app)
        save.tap()
        XCTAssert(app.staticTexts["+$210"].firstMatch.waitForExistence(timeout: 5)) // (201 - 190.5) * 20
        app.buttons.containing(.staticText, identifier: "NVDA").firstMatch.tap()
        XCTAssert(app.buttons["突破"].waitForExistence(timeout: 5))
        app.buttons["突破"].tap()
        capture("tag-form", app)
        app.buttons["保存"].tap()
        app.buttons["收益"].tap()
        XCTAssert(app.buttons["按标签"].waitForExistence(timeout: 5))
        app.swipeUp() // 不然会被底部栏挡住
        app.buttons["按标签"].tap()
        XCTAssert(app.staticTexts["突破"].waitForExistence(timeout: 3))
    }
}

final class SymbolSearchTests: AppTestCase {
    /// 输入中文名，从候选里选中，代码和币种都对；再用代码搜索。
    func testSearchAndPick() {
        let app = launch("-reset", "-form")
        let field = app.textFields["代码或名称，如 AAPL"]
        type("茅台", into: field, app)
        let row = app.buttons.containing(.staticText, identifier: "贵州茅台").firstMatch
        XCTAssert(row.waitForExistence(timeout: 5))
        capture("search", app)
        row.tap()
        XCTAssertEqual(field.value as? String, "600519")
        XCTAssert(row.waitForNonExistence(timeout: 3))
        app.typeText("88") // 光标已经跳到金额
        XCTAssertEqual(app.textFields["0"].value as? String, "88")
        capture("picked", app)
        app.buttons["保存，再记一笔"].tap()
        XCTAssert(app.staticTexts["已保存 1 笔"].waitForExistence(timeout: 3))
        type("nv", into: field, app)
        XCTAssert(app.staticTexts["英伟达"].waitForExistence(timeout: 5))
        app.staticTexts["英伟达"].tap()
        XCTAssertEqual(field.value as? String, "NVDA")
    }
}

final class LanguageTests: AppTestCase {
    /// 在设置里切换语言，界面马上变，不用重启。
    func testSwitchLanguage() {
        let app = launch("-demo")
        app.buttons["设置"].tap()
        let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '语言'")).firstMatch
        XCTAssert(picker.waitForExistence(timeout: 5))
        picker.tap()
        app.buttons["English"].tap()
        XCTAssert(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        XCTAssert(app.staticTexts["US dollar $"].exists || app.buttons["Main currency, US dollar $"].exists)
        capture("settings-en", app)
        app.buttons["Done"].tap()
        XCTAssert(app.staticTexts["All · Realized P&L"].waitForExistence(timeout: 5))
        XCTAssert(app.buttons["Holdings"].exists)
        app.buttons["Settings"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Language'")).firstMatch.tap()
        app.buttons["繁體中文"].tap()
        XCTAssert(app.navigationBars["設定"].waitForExistence(timeout: 5))
        capture("settings-hant", app)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH '語言'")).firstMatch.tap()
        app.buttons["跟隨系統"].tap()
        XCTAssert(app.navigationBars["设置"].waitForExistence(timeout: 5))
    }
}

final class DividendTests: AppTestCase {
    /// 从持仓页记一笔分红：计入总收益，但不算交易笔数。
    func testRecordDividend() {
        let app = launch("-demo", "-holdings")
        let row = app.buttons.containing(.staticText, identifier: "NVDA").firstMatch
        XCTAssert(row.waitForExistence(timeout: 8))
        app.swipeUp()
        row.tap()
        app.buttons["更多"].tap()
        app.buttons["记录分红…"].tap()
        XCTAssert(app.buttons["到账"].waitForExistence(timeout: 5))
        type("12.5", into: app.textFields["0"], app)
        capture("dividend-form", app)
        app.buttons["保存"].tap()
        XCTAssert(app.staticTexts["累计分红 +$12.50"].waitForExistence(timeout: 5))
        capture("dividend-position", app)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["收益"].tap()
        XCTAssert(app.staticTexts["27 笔交易 · 分红 +$12.50"].waitForExistence(timeout: 5))
        app.buttons["记录"].tap()
        XCTAssert(app.staticTexts["分红"].waitForExistence(timeout: 5))
        capture("dividend-records", app)
    }
}

final class StatisticsTests: AppTestCase {
    /// 从收益页点进统计，切到期权，再点开最亏的一笔。
    func testStatistics() {
        let app = launch("-demo")
        let card = app.buttons["statistics"]
        XCTAssert(card.waitForExistence(timeout: 8))
        card.tap()
        XCTAssert(app.navigationBars["统计"].waitForExistence(timeout: 5))
        XCTAssert(app.staticTexts["股票和期权"].exists)
        app.buttons[String(Calendar.current.component(.year, from: Date()) - 1)].tap()
        app.buttons["全部"].firstMatch.tap()
        capture("statistics-all", app)
        app.swipeUp()
        capture("statistics-more", app)
        app.swipeUp(velocity: .fast)
        capture("statistics-end", app)
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        app.segmentedControls.buttons["期权"].tap()
        XCTAssert(app.staticTexts["赚 4 笔"].waitForExistence(timeout: 5))
        XCTAssert(app.staticTexts["亏 2 笔"].exists && app.staticTexts["66.7%"].exists)
        capture("statistics-options", app)
        app.swipeUp()
        app.swipeUp()
        app.buttons.containing(.staticText, identifier: "最亏的一笔").firstMatch.tap()
        XCTAssert(app.buttons["保存"].waitForExistence(timeout: 5))
    }
}

final class AccountTests: AppTestCase {
    /// 建两个账户，同一只股票各买一次：卖出只和同一账户的买入配对，顶部可以切换只看一个账户。
    func testTwoAccounts() {
        let app = launch("-reset")
        XCTAssert(app.buttons["设置"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["accountScope"].exists) // 没建账户时不出现
        app.buttons["设置"].tap()
        for name in ["Main", "IRA"] {
            let add = app.buttons["添加账户…"]
            XCTAssert(add.waitForExistence(timeout: 5))
            add.tap()
            let field = app.alerts.textFields.firstMatch
            XCTAssert(field.waitForExistence(timeout: 3))
            field.typeText(name)
            app.alerts.buttons["好"].tap()
            XCTAssert(app.staticTexts[name].waitForExistence(timeout: 3))
        }
        capture("accounts-settings", app)
        app.buttons["完成"].tap()
        XCTAssert(app.buttons["accountScope"].waitForExistence(timeout: 5))

        app.buttons["持仓"].tap()
        app.buttons["记买入"].tap()
        for (price, account) in [("100", "Main"), ("200", "IRA")] {
            type("aapl", into: app.textFields["代码或名称，如 AAPL"], app)
            type(price, into: app.textFields["价格"], app)
            type("10", into: app.textFields["数量"], app)
            app.buttons[account].tap()
            app.buttons["保存，再记一笔"].tap()
        }
        // 账户默认沿用上一笔的（IRA）：卖的是 200 买的那批，亏 500。
        app.buttons["卖出"].tap()
        type("aapl", into: app.textFields["代码或名称，如 AAPL"], app)
        type("150", into: app.textFields["价格"], app)
        type("10", into: app.textFields["数量"], app)
        XCTAssert(app.staticTexts["−$500"].waitForExistence(timeout: 3))
        capture("accounts-form", app)
        app.buttons["保存"].tap()
        XCTAssert(app.staticTexts["Main · 10 股 · 成本 100"].waitForExistence(timeout: 5))
        capture("accounts-holdings", app)

        app.buttons["accountScope"].tap()
        app.buttons["IRA"].tap()
        XCTAssert(app.staticTexts["还没有持仓"].waitForExistence(timeout: 5))
        app.buttons["记录"].tap()
        XCTAssert(app.staticTexts["−$500"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["accountScope"].tap()
        app.buttons["Main"].tap()
        XCTAssert(app.staticTexts["还没有记录"].waitForExistence(timeout: 5))
        capture("accounts-scope", app)

        // 从持仓点进去卖：账户跟着这份持仓走。
        app.buttons["持仓"].tap()
        let row = app.buttons.containing(.staticText, identifier: "AAPL").firstMatch
        XCTAssert(row.waitForExistence(timeout: 5))
        row.tap()
        app.buttons["卖出"].firstMatch.tap()
        type("110", into: app.textFields["价格"], app)
        type("10", into: app.textFields["数量"], app)
        XCTAssert(app.staticTexts["+$100"].waitForExistence(timeout: 3))
        app.buttons["保存"].tap()
        XCTAssert(app.staticTexts["已清仓"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["收益"].tap()
        app.buttons["accountScope"].tap()
        app.buttons["全部账户"].tap()
        XCTAssert(app.staticTexts["−$400"].firstMatch.waitForExistence(timeout: 5))
        capture("accounts-overview", app)
    }
}
