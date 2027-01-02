import SwiftUI

/// 拆股、期权到期：发现后让用户点一下。
struct SuggestionCard: View {
    @Environment(TradeStore.self) private var store
    @Environment(Preferences.self) private var preferences
    let items: [Suggestion]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(tr("待确认")).font(.headline).padding(.bottom, 4)
            ForEach(items) { item in
                if item.id != items.first?.id { Divider() }
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title(item)).fontWeight(.medium)
                        // 看全部账户时，标出是哪个账户的。
                        Text((store.scope == .all ? item.account.map { $0 + " · " } ?? "" : "") + detail(item))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        switch item.kind {
                        case .split:
                            Button(tr("确认")) { store.accept(item) }.buttonStyle(PillStyle(filled: true, compact: true))
                        case .expiry:
                            Button(tr("作废")) { store.accept(item) }.buttonStyle(PillStyle(filled: true, compact: true))
                            Button(item.quantity > 0 ? tr("已行权") : tr("被指派")) { store.accept(item, exercised: true) }
                                .buttonStyle(PillStyle(filled: false, compact: true))
                        }
                        Button(tr("忽略")) { store.ignore(item) }.buttonStyle(PillStyle(filled: false, compact: true))
                    }
                }
                .padding(.vertical, 10)
            }
        }
        .monospacedDigit()
        .card()
    }

    private func title(_ s: Suggestion) -> String {
        switch s.kind {
        case .split(let ratio):
            ratio >= 1 ? tr("\(s.symbol) 拆股：1 股变 \(Format.number(ratio, digits: 4)) 股")
                : tr("\(s.symbol) 合股：\(Format.number(1 / ratio, digits: 4)) 股变 1 股")
        case .expiry: tr("\(s.symbol) 已到期")
        }
    }

    private func detail(_ s: Suggestion) -> String {
        switch s.kind {
        case .split(let ratio):
            tr("\(s.day.string) · 你的 \(preferences.quantity(abs(s.quantity))) 股变成 \(preferences.quantity(abs(s.quantity) * ratio)) 股，总成本不变")
        case .expiry(let option):
            "\(s.day.string) · " + (s.quantity > 0 ? tr("持有 \(preferences.units(abs(s.quantity), 100))") : tr("卖出 \(preferences.units(abs(s.quantity), 100))")) + " · "
                + (option.call == (s.quantity > 0) ? tr("行权会按 \(Format.number(option.strike)) 买入正股") : tr("行权会按 \(Format.number(option.strike)) 卖出正股"))
        }
    }
}
