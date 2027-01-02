# KaChing

**English** | [简体中文](README.zh-CN.md)

A minimal stock P&L journal for iPhone and Mac. It tracks trades, never places them.

<p align="center">
  <img src="docs/images/en/overview.png" width="19%" alt="P&L curve on iPhone">
  <img src="docs/images/en/statistics.png" width="19%" alt="Win rate, stocks vs. options">
  <img src="docs/images/en/holdings.png" width="19%" alt="Holdings with unrealized P&L">
  <img src="docs/images/en/search.png" width="19%" alt="Searching for a stock by name">
  <img src="docs/images/en/calendar.png" width="19%" alt="Monthly P&L calendar">
</p>
<p align="center">
  <img src="docs/images/en/mac.png" width="80%" alt="KaChing on Mac">
</p>

<p align="center"><sub>iPhone: P&L, holdings, symbol search and calendar. Below: Mac. All figures are made-up sample data.</sub></p>

## Features

- **Quick entry**: a ticker and an amount are enough. You can also enter buy and sell prices, or log each buy and sell separately.
- **Holdings**: positions, average cost and unrealized P&L, worked out from your trades (first in, first out).
- **Symbol search**: find US, Hong Kong and mainland China stocks by ticker, English name, Chinese name or pinyin initials, with company logos.
- **Dividends**: recorded by hand or imported, net of withheld tax. They count toward total P&L but not toward trade count or win rate.
- **Import**: read broker CSV exports, or recognize trades in a screenshot. Screenshot recognition runs on your device.
- **Multiple accounts**: keep each brokerage account's holdings and cost separate, and view all of them together or one at a time.
- **Review**: P&L curve, calendar, and breakdowns by stock or tag.
- **Statistics**: win rate, payoff ratio, biggest winners and losers, monthly P&L and holding time, for any year and for stocks and options separately.
- **S&P 500 comparison**: see what the same money would have made in the index on the same dates.
- **Multiple currencies**: USD, HKD and CNY, converted to your main currency.
- **Splits and option expiry**: the app spots them and asks you to confirm.
- **Languages**: English, Simplified Chinese and Traditional Chinese. Follows the system by default, or switch in Settings.
- **Privacy mode**: hide every amount with one tap.
- **Sync**: between iPhone and Mac through an iCloud Drive folder you choose. No account needed.

CSV import has been tested only with sample files modeled on Schwab, Fidelity, Robinhood, IBKR, Webull and mainland China broker formats, so check the preview before importing.

## Build and run

Requires Xcode, and iOS 17 or macOS 14 or later.

1. Open `EarningTracker.xcodeproj`.
2. Choose My Mac or your iPhone, then press ⌘R.
3. For a physical iPhone, first select your Apple ID as the Team under Signing & Capabilities. If the bundle ID is taken, change it to your own.

Add the launch argument `-demo` to a debug build to explore with sample data. Nothing is written to your records.

The Xcode project is generated from `project.yml`. Run `xcodegen generate` after adding or removing files.

Interface text is written in Chinese in the source and translated in `Sources/Localizable.xcstrings`. Run `python3 scripts/check_strings.py` to find missing translations.

## Your data

Records are stored as JSON on your device. On a Mac they are in `~/Library/Application Support/EarningTracker/`. If you turn on sync, they are also stored in the iCloud Drive folder you choose.

The app goes online for market data, and never sends quantities or amounts:

| Service | Used for | What is sent |
|---|---|---|
| Yahoo Finance | Quotes, exchange rates, splits, S&P 500, fallback search | Tickers, search text |
| Tencent Finance | Symbol search | Search text |
| Financial Modeling Prep | Company logos | Tickers |

These are public endpoints used without an API key. They may be delayed or stop working. You can turn all of them off in Settings and still enter trades by hand.

## Code layout

- `Sources/Core`: records, position ledger, market data, import, statistics, storage and sync
- `Sources/App`: user interface
- `Tests`: core logic tests
- `UITests`: iPhone interaction tests

## Disclaimer

For personal record keeping only. Not investment or tax advice. Check important figures against your broker's statements.

## License

[MIT](LICENSE)
