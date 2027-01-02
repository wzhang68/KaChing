# KaChing · 收益本

[English](README.md) | **简体中文**

简洁的股票盈亏记录 App，支持 iPhone 和 Mac。只记账，不会下单。

<p align="center">
  <img src="docs/images/zh/overview.png" width="19%" alt="iPhone 上的收益曲线">
  <img src="docs/images/zh/statistics.png" width="19%" alt="胜率、股票和期权分开统计">
  <img src="docs/images/zh/holdings.png" width="19%" alt="持仓和浮动盈亏">
  <img src="docs/images/zh/search.png" width="19%" alt="按名称搜索股票">
  <img src="docs/images/zh/calendar.png" width="19%" alt="每月盈亏日历">
</p>
<p align="center">
  <img src="docs/images/zh/mac.png" width="80%" alt="Mac 版">
</p>

<p align="center"><sub>iPhone：收益、持仓、股票搜索和日历；下图为 Mac 版。图中都是虚构的演示数据。</sub></p>

## 功能

- **快速记账**：填股票和盈亏就能记一笔；也可以填买卖价自动算，或者分别记买入和卖出。
- **持仓**：按先进先出，从买卖记录推算持仓、平均成本和浮动盈亏。
- **股票搜索**：用代码、中文名、拼音缩写或英文名查找美股、港股和 A 股，并显示公司图标。
- **分红**：可以手动记，也能从券商文件导入，扣掉预扣税。计入总收益，但不算交易笔数和胜率。
- **导入**：读取券商导出的 CSV，或识别成交截图。截图识别在本机完成。
- **多个账户**：每个券商账户各自计算持仓和成本，可以合在一起看，也可以只看其中一个。
- **复盘**：收益曲线、日历，以及按股票或标签汇总。
- **统计**：胜率、盈亏比、赚得和亏得最多的股票、每月收益、持有时间；可以选年份，股票和期权分开看。
- **对比标普 500**：看同样的钱在同样的日期买指数会赚多少。
- **多币种**：支持美元、港币和人民币，折算成你的主货币。
- **拆股和期权到期**：自动发现，由你确认。
- **多语言**：支持简体中文、繁体中文和英文。默认跟随系统，也可以在设置里切换。
- **隐藏金额**：点一下遮住所有金额。
- **同步**：通过你选择的 iCloud 云盘文件夹在 iPhone 和 Mac 之间同步，不需要注册账号。

CSV 导入目前只用仿照嘉信、富达、Robinhood、盈透、Webull 和 A 股券商格式的样例测试过，导入前请核对预览。

## 编译运行

需要 Xcode，以及 iOS 17 或 macOS 14 以上的系统。

1. 打开 `EarningTracker.xcodeproj`。
2. 选择 My Mac 或你的 iPhone，按 ⌘R。
3. 装到 iPhone 真机前，先在 Signing & Capabilities 里选自己的 Apple ID 作为 Team；如果提示 Bundle ID 被占用，改成自己的即可。

调试版加启动参数 `-demo` 可以看演示数据，不会写入你的记录。

工程由 `project.yml` 生成，增删文件后运行 `xcodegen generate`。

界面文字在源码里写中文，译文在 `Sources/Localizable.xcstrings`。运行 `python3 scripts/check_strings.py` 可以检查漏译。

## 你的数据

记录以 JSON 格式存在本机，Mac 上的位置是 `~/Library/Application Support/EarningTracker/`。开启同步后，也会存到你选择的 iCloud 云盘文件夹。

App 会联网获取行情等数据，但不会发送数量和金额：

| 服务 | 用途 | 发送的内容 |
|---|---|---|
| 雅虎财经 | 行情、汇率、拆股、标普 500、备用搜索 | 股票代码、搜索词 |
| 腾讯财经 | 搜索股票 | 搜索词 |
| Financial Modeling Prep | 公司图标 | 股票代码 |

这些都是免密钥的公开接口，数据可能有延迟，也可能失效。可以在设置里全部关闭，关闭后仍能手动记账。

## 代码结构

- `Sources/Core`：记录、持仓账本、行情、导入、统计、存储和同步
- `Sources/App`：界面
- `Tests`：核心逻辑测试
- `UITests`：iPhone 操作测试

## 免责声明

仅供个人记账使用，不构成投资或税务建议。重要数字请以券商结单为准。

## 许可证

[MIT](LICENSE)
