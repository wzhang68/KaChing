import SwiftUI

struct CalendarView: View {
    @Environment(TradeStore.self) private var store
    @Environment(Preferences.self) private var preferences
    @Environment(Router.self) private var router
    @Environment(MarketHistory.self) private var history
    @State private var month = Day.today.startOfMonth
    @State private var selected: Day? = .today

    var body: some View {
        let trades = store.trades.filter { $0.day.startOfMonth == month }
        let converted = history.convert(trades, to: preferences.main).trades
        let daily = Analysis.daily(converted)
        let weeks = Analysis.weeks(month)
        let peak = daily.values.map { abs($0) }.max() ?? 0

        Page {
            VStack(spacing: 14) {
                header(Stats(converted).total)
                Grid(horizontalSpacing: 5, verticalSpacing: 5) {
                    GridRow {
                        ForEach(0..<7, id: \.self) {
                            Text(Format.weekdays[$0]).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                        }
                    }
                    ForEach(weeks.indices, id: \.self) { row in
                        GridRow {
                            ForEach(0..<7, id: \.self) { column in
                                if let day = weeks[row][column] {
                                    cell(day, daily[day], peak)
                                } else {
                                    Color.clear.frame(height: 48)
                                }
                            }
                        }
                    }
                }
            }
            .card()

            if let selected, selected.startOfMonth == month { detail(selected, trades.filter { $0.day == selected }) }
        }
        .navigationTitle(tr("日历"))
    }

    private func header(_ total: Decimal) -> some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Format.month(month)).font(.headline)
                Text(preferences.money(total))
                    .font(.system(.title2, design: .rounded).weight(.semibold))
                    .foregroundStyle(preferences.text(total)).monospacedDigit()
            }
            Spacer()
            arrow(tr("上个月"), "chevron.left", -1)
            arrow(tr("下个月"), "chevron.right", 1).disabled(month >= Day.today.startOfMonth)
        }
    }

    private func arrow(_ title: String, _ icon: String, _ step: Int) -> some View {
        Button {
            month = month.adding(step, .month)
            selected = month == Day.today.startOfMonth ? .today : nil
        } label: {
            Label(title, systemImage: icon).labelStyle(.iconOnly).font(.body.weight(.semibold))
                .frame(width: 40, height: 40).contentShape(.rect)
        }
        .buttonStyle(.borderless)
    }

    private func cell(_ day: Day, _ value: Decimal?, _ peak: Decimal) -> some View {
        // 颜色深浅表示当天盈亏大小。
        let strength = value.map { v in
            peak == 0 ? 0 : 0.12 + 0.33 * NSDecimalNumber(decimal: abs(v) / peak).doubleValue
        } ?? 0
        let future = day > .today
        return Button { selected = day } label: {
            VStack(spacing: 2) {
                Text("\(day.day)")
                    .font(.system(.subheadline, design: .rounded).weight(day == .today ? .bold : .regular))
                    .foregroundStyle(future ? .tertiary : .primary)
                Text(value.map { preferences.compact($0) } ?? " ")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.7)
            }
            .monospacedDigit()
            .frame(maxWidth: .infinity).frame(height: 48)
            .background((value.map(preferences.mark) ?? .clear).opacity(strength), in: .rect(cornerRadius: 10))
            .overlay {
                if day == selected { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.ink, lineWidth: 1.5) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(future)
        .accessibilityLabel(Format.day(day) + " " + (value.map { preferences.money($0) } ?? tr("无交易")))
    }

    private func detail(_ day: Day, _ trades: [Trade]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(Format.day(day)).font(.headline)
                Spacer()
                Button(tr("补记"), systemImage: "plus") { router.add(on: day) }
                    .buttonStyle(.borderless).font(.subheadline.weight(.medium))
            }
            if trades.isEmpty {
                Text(tr("这天没有交易")).font(.subheadline).foregroundStyle(.secondary).padding(.top, 8)
            }
            ForEach(trades) { trade in
                if trade.id != trades.first?.id { Divider() }
                Button { router.edit(trade, in: store) } label: { TradeRow(trade: trade).padding(.vertical, 10) }
                    .buttonStyle(.plain)
                    .contextMenu { Button(tr("删除"), systemImage: "trash", role: .destructive) { store.delete(trade) } }
            }
        }
        .card()
    }
}
