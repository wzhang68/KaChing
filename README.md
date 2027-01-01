# KaChing · 收益本

A minimal stock P&L journal for iPhone & Mac. It tracks trades, never places them.

简洁的股票盈亏记录 App，支持 iPhone 和 Mac（SwiftUI，一套代码）。只记账，不会下单。

- `Sources/Core`：数据、持仓账本、行情、券商导入、统计、本地存储、文件夹同步
- `Sources/App`：界面
- `Tests`：核心逻辑测试；`UITests`：iPhone 操作流程测试

工程由 `project.yml` 生成，增删文件后运行 `xcodegen generate`。

## 运行

打开 `EarningTracker.xcodeproj`，选择 My Mac 或 iPhone，按 ⌘R。
装到真机前，在 Signing & Capabilities 里选自己的 Apple ID 作为 Team；如果提示 Bundle ID 被占用，改成自己的即可。

调试时加启动参数 `-demo` 可看演示数据（不会写入真实记录）。

## 数据

- Mac：`~/Library/Application Support/EarningTracker/`，`trades.json` 是手动记的盈亏，`executions.json` 是买卖流水，`quotes.json` 是行情缓存
- 持仓和平仓盈亏由流水按先进先出推算（`Ledger.swift`），不单独存
- 行情、汇率、拆股和标普 500 来自雅虎财经的非官方公开接口，只发送股票代码，可在设置里关闭；`history.json` 是汇率和指数缓存
- 搜索股票用腾讯财经（中文名、拼音、代码），查不到再用雅虎（`SymbolSearch.swift`）；图标来自 Financial Modeling Prep，下载后缓存在系统缓存目录（`LogoStore.swift`）。都是免密钥的公开地址，不保证长期可用，和行情共用一个开关
- 币种按股票代码推断（`Currency.swift`），已实现盈亏按了结当天的汇率折算，浮动盈亏按最新汇率
- 对比标普 500：把每笔平仓对应的买入金额，按同样的买卖日期套用指数涨跌，不含分红，做空和手动记的盈亏不参与
- 截图识别用系统自带的 Vision，在本机完成（`ScreenshotParser.swift`）
- 券商导入按列名识别（`BrokerImport.swift`），新券商的叫法加到 `Column.names` 即可
- 同步：在两台设备的设置里选同一个 iCloud 云盘文件夹。每台设备只写自己的 `trades-<设备>.json` 和 `executions-<设备>.json`，读取时合并，同一笔以最后修改的为准。

## 许可证

[MIT](LICENSE)
