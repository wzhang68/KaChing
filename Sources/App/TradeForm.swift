import SwiftUI

/// 买入、卖出是流水，会影响持仓；其余记的是已经到手的盈亏。
enum EntryMode: String, CaseIterable {
    case profit = "填盈亏", prices = "按价算", buy = "买入", sell = "卖出", dividend = "分红"
    var title: String { tr(key: rawValue) }
    var isFlow: Bool { self == .buy || self == .sell }
}

/// 记一笔：最少只需要「股票 + 盈亏」。
struct TradeForm: View {
    enum Field { case symbol, amount, buy, sell, price, quantity, fee, note }

    @Environment(TradeStore.self) private var store
    @Environment(Preferences.self) private var preferences
    @Environment(\.dismiss) private var dismiss
    @Environment(\.symbolSearch) private var search
    @AppStorage("entryMode") private var lastMode: EntryMode = .profit

    let editing: Trade?
    let editingFlow: Execution?
    /// 从持仓页点买入 / 卖出进来的，不改变下次默认方式。
    let fixedMode: Bool
    @State private var symbol: String
    @State private var mode: EntryMode
    @State private var price: String
    @State private var isLoss: Bool
    @State private var amount: String
    @State private var buy: String
    @State private var sell: String
    @State private var quantity: String
    @State private var fee: String
    @State private var date: Date
    @State private var note: String
    @State private var savedCount = 0
    @State private var confirmsDelete = false
    /// 手动选的币种；为空时按代码推断。
    @State private var chosenCurrency: Currency?
    @State private var tag: String?
    @State private var account: String?
    /// 编辑旧记录、或从某份持仓点进来时，账户已经定了。
    private let fixedAccount: Bool
    @State private var asksTag = false
    @State private var newTag = ""
    @State private var found: [Listing] = []
    /// 从列表里选中的代码，选完就收起列表。
    @State private var picked: String?
    @FocusState private var focus: Field?

    init(draft: Router.Draft) {
        let t = draft.trade, e = draft.execution
        func text(_ value: Decimal?) -> String {
            value.map { $0.formatted(.number.grouping(.never).precision(.fractionLength(0...10))) } ?? ""
        }
        func fee(_ value: Decimal?) -> String { value == 0 ? "" : text(value) }
        editing = t
        editingFlow = e
        fixedMode = draft.mode != nil
        let last = UserDefaults.standard.string(forKey: "entryMode").flatMap(EntryMode.init) ?? .profit
        _mode = State(initialValue: draft.mode ?? e.map { $0.kind == .buy ? .buy : .sell }
                      ?? t.map { $0.isDividend ? .dividend : $0.fill == nil ? .profit : .prices } ?? last)
        _symbol = State(initialValue: t?.symbol ?? e?.symbol ?? draft.symbol)
        _isLoss = State(initialValue: (t?.profit ?? 0) < 0)
        _amount = State(initialValue: text(t.map { abs($0.profit) }))
        _buy = State(initialValue: text(t?.fill?.buy))
        _sell = State(initialValue: text(t?.fill?.sell))
        _price = State(initialValue: text(e?.price))
        _quantity = State(initialValue: text(t?.fill?.quantity ?? e?.quantity))
        _fee = State(initialValue: fee(t?.fill?.fee ?? e?.fee))
        _date = State(initialValue: draft.day.date)
        _note = State(initialValue: t?.note ?? e?.note ?? "")
        _chosenCurrency = State(initialValue: (t?.currency ?? e?.currency).flatMap(Currency.init))
        _tag = State(initialValue: t?.tag ?? e?.tag)
        _account = State(initialValue: t?.account ?? e?.account ?? draft.position?.account)
        fixedAccount = t != nil || e != nil || draft.position != nil
    }

    private var isNew: Bool { editing == nil && editingFlow == nil }

    /// 编辑时只能在同类之间切换。
    private var modes: [EntryMode] {
        isNew ? EntryMode.allCases : EntryMode.allCases.filter { $0.isFlow == (editingFlow != nil) }
    }

    /// 选好股票后光标去哪。
    private var firstField: Field { mode == .profit || mode == .dividend ? .amount : mode == .prices ? .buy : .price }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    symbolSection
                    Picker(tr("记录方式"), selection: $mode) {
                        ForEach(modes, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    switch mode {
                    case .profit, .dividend: amountSection
                    case .prices: priceSection
                    case .buy, .sell: flowSection
                    }
                    dateSection
                    if !store.accounts.isEmpty { accountSection }
                    tagSection
                    TextField(tr("备注（可不填）"), text: $note)
                        .focused($focus, equals: .note).submitLabel(.done)
                        .onSubmit { save() }
                        .fieldBox()
                }
                .padding(.horizontal, 20).padding(.vertical, 14)
            }
            .scrollDismissesKeyboard(.interactively)
            footer
        }
        .textFieldStyle(.plain)
        .background(Color.card)
        .onAppear {
            if !fixedAccount { account = store.defaultAccount }
            if isNew { focus = symbol.isEmpty ? .symbol : firstField }
        }
        .onChange(of: mode) { if isNew && !fixedMode && mode != .dividend { lastMode = mode } }
        .sensoryFeedback(.success, trigger: savedCount)
        .confirmationDialog(tr("删除这笔记录？"), isPresented: $confirmsDelete) {
            Button(tr("删除"), role: .destructive) {
                if let editing { store.delete(editing) }
                if let editingFlow { store.delete([editingFlow]) }
                dismiss()
            }
        }
        .alert(tr("新标签"), isPresented: $asksTag) {
            TextField(tr("比如 突破"), text: $newTag)
            Button(tr("取消"), role: .cancel) {}
            Button(tr("添加")) {
                let name = newTag.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { tag = name }
                newTag = ""
            }
        }
        #if os(macOS)
        .frame(width: 420, height: 590)
        #else
        .presentationDragIndicator(.visible)
        #endif
    }

    // MARK: 各部分

    private var header: some View {
        HStack {
            Button(tr("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
            Spacer()
            if !isNew {
                Button(tr("删除"), role: .destructive) { confirmsDelete = true }.foregroundStyle(Color.coralText)
            } else if savedCount > 0 {
                Text(tr("已保存 \(savedCount) 笔")).font(.subheadline).foregroundStyle(.secondary)
            } else {
                ScreenshotButton { dismiss() }
            }
        }
        .overlay { Text(isNew ? tr("记一笔") : tr("编辑")).font(.headline) }
        .buttonStyle(.borderless)
        .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 4)
    }

    private var symbolSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if !cleanSymbol.isEmpty { LogoView(symbol: cleanSymbol, size: 30, typing: true) }
                TextField(tr("代码或名称，如 AAPL"), text: $symbol)
                    .font(.title2.weight(.semibold))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.characters)
                    #endif
                    .focused($focus, equals: .symbol).submitLabel(.next)
                    .onSubmit { focus = firstField }
                Menu(currency.sign) {
                    Picker(tr("币种"), selection: Binding(get: { currency }, set: { chosenCurrency = $0 })) {
                        ForEach(Currency.allCases) { Text("\($0.name) \($0.sign)").tag($0) }
                    }
                    .pickerStyle(.inline)
                }
                .menuStyle(.button).buttonStyle(.borderless).fixedSize()
                .foregroundStyle(.secondary).accessibilityLabel(tr("币种"))
            }
            .fieldBox()
            if !matches.isEmpty {
                matchList
            } else if cleanSymbol.isEmpty, !suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(suggestions, id: \.self) { name in
                            chip(name, selected: false) { pick(name) }
                        }
                    }
                }
            }
        }
        .task(id: symbol) { await lookUp() }
    }

    /// 打字时的候选：用过的在前，接着是联网搜到的。
    private var matches: [Listing] {
        guard focus == .symbol, !cleanSymbol.isEmpty, symbol != picked else { return [] }
        let used = suggestions.prefix(3).map { name in
            let same = found.first { Instrument.quoteSymbol($0.symbol) == Instrument.quoteSymbol(name) }
            return Listing(symbol: name, name: same?.name ?? "", market: same?.market ?? tr("用过"))
        }
        let keys = Set(used.map { Instrument.quoteSymbol($0.symbol) })
        return Array((used + found.filter { !keys.contains(Instrument.quoteSymbol($0.symbol)) }).prefix(6))
    }

    private var matchList: some View {
        VStack(spacing: 0) {
            ForEach(matches) { item in
                if item.id != matches.first?.id { Divider().padding(.leading, 42) }
                Button { pick(item.symbol) } label: {
                    HStack(spacing: 12) {
                        LogoView(symbol: item.symbol, size: 30)
                        Text(item.symbol).fontWeight(.semibold).fixedSize()
                        Text(item.name).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(item.market).font(.caption).foregroundStyle(.secondary).fixedSize()
                    }
                    .padding(.vertical, 8).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 4)
    }

    private func pick(_ name: String) {
        // 同一只股票以前用的是 00700.HK 就继续用，免得分成两只。
        let key = Instrument.quoteSymbol(name)
        symbol = store.recentSymbols.first { key != nil && Instrument.quoteSymbol($0) == key } ?? name
        picked = symbol
        found = []
        focus = firstField
    }

    private func lookUp() async {
        let text = symbol
        guard preferences.fetchesQuotes, focus == .symbol, !cleanSymbol.isEmpty, text != picked else { found = []; return }
        try? await Task.sleep(for: .milliseconds(250)) // 等手停下来再查
        if Task.isCancelled { return }
        let list = await search(text)
        if !Task.isCancelled { found = list }
    }

    private var amountSection: some View {
        HStack(spacing: 12) {
            HStack(spacing: 0) {
                signButton(mode == .dividend ? tr("到账") : tr("赚"), loss: false)
                signButton(mode == .dividend ? tr("扣税") : tr("亏"), loss: true)
            }
            .padding(3).background(Color.page, in: .capsule)
            Text(currency.sign).font(.title2).foregroundStyle(.secondary)
            TextField("0", text: $amount)
                .font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(preferences.text(isLoss ? -1 : 1))
                .numberKeyboard()
                .focused($focus, equals: .amount)
                .onSubmit { save() }
                // 键盘上直接打 -150 也行。
                .onChange(of: amount) { _, new in
                    guard let first = new.first, "+-−－".contains(first) else { return }
                    isLoss = first != "+"
                    amount = String(new.dropFirst())
                }
        }
        .fieldBox()
    }

    private func signButton(_ title: String, loss: Bool) -> some View {
        let on = isLoss == loss
        return Button { isLoss = loss } label: {
            Text(title).font(.subheadline.weight(.semibold))
                .foregroundStyle(on ? Color.white : .secondary)
                .padding(.horizontal, 6).frame(minWidth: 38, minHeight: 32)
                .background(on ? preferences.mark(loss ? -1 : 1) : .clear, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var priceSection: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                priceField(tr("买入价"), $buy, .buy, next: .sell)
                priceField(tr("卖出价"), $sell, .sell, next: .quantity)
            }
            HStack(spacing: 10) {
                priceField(tr("数量"), $quantity, .quantity, next: .fee)
                priceField(tr("手续费（可不填）"), $fee, .fee, next: nil)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(tr("盈亏")).foregroundStyle(.secondary)
                Spacer()
                if let rate = fill?.rate {
                    Text(Format.percent(rate, signed: true)).font(.subheadline).foregroundStyle(.secondary)
                }
                Text(fill.map { preferences.money($0.profit, currency, reveal: true) } ?? "—")
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .foregroundStyle(preferences.text(fill?.profit ?? 0))
                    .lineLimit(1).minimumScaleFactor(0.5)
            }
            .monospacedDigit().padding(.horizontal, 4).padding(.top, 4)
        }
    }

    private var flowSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                priceField(tr("价格"), $price, .price, next: .quantity)
                priceField(tr("数量"), $quantity, .quantity, next: .fee)
            }
            priceField(tr("手续费（可不填）"), $fee, .fee, next: nil)
            HStack(alignment: .firstTextBaseline) {
                if let held, (held.quantity > 0) == (mode == .sell) {
                    Text(tr("持有 \(preferences.quantity(held.quantity)) · 成本 \(Format.number(held.averagePrice, digits: 3))"))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if mode == .sell || held.isShort {
                        chip(tr("全部"), selected: false) { quantity = "\(abs(held.quantity))" }
                    }
                } else if mode == .sell, !cleanSymbol.isEmpty {
                    Text(tr("没有这只股票的持仓，会记成做空")).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if let flow {
                    if let closed = store.preview(flow) {
                        Text(preferences.money(closed.profit, currency, reveal: true))
                            .font(.system(size: 24, weight: .semibold, design: .rounded))
                            .foregroundStyle(preferences.text(closed.profit))
                    } else {
                        Text(tr("共 \(preferences.plain(flow.price * flow.quantity * flow.multiplier + (mode == .buy ? flow.fee : -flow.fee), currency, reveal: true))"))
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                    }
                }
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            .monospacedDigit().padding(.horizontal, 4)
        }
    }

    private func priceField(_ title: String, _ text: Binding<String>, _ field: Field, next: Field?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextField("0", text: text)
                .font(.system(.title3, design: .rounded).weight(.medium)).monospacedDigit()
                .numberKeyboard()
                .focused($focus, equals: field)
                .onSubmit { if let next { focus = next } else { save() } }
                .accessibilityLabel(title)
        }
        .fieldBox()
    }

    private var dateSection: some View {
        let day = Day(date)
        return HStack(spacing: 8) {
            chip(tr("今天"), selected: day == .today) { date = Day.today.date }
            chip(tr("昨天"), selected: day == Day.today.adding(-1)) { date = Day.today.adding(-1).date }
            Spacer()
            DatePicker(tr("日期"), selection: $date, in: ...Day.today.adding(1).date.addingTimeInterval(-43_201),
                       displayedComponents: .date)
                .labelsHidden()
        }
    }

    private var accountSection: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Text(tr("账户")).font(.subheadline).foregroundStyle(.secondary)
                ForEach(store.accounts, id: \.self) { name in
                    chip(name, selected: account == name) { account = account == name ? nil : name }
                }
            }
        }
    }

    /// 用过的在前，再补上几个常见的。
    private var tagSection: some View {
        let common = [tr("突破"), tr("趋势"), tr("抄底"), tr("财报"), tr("消息"), tr("冲动")]
        let names = store.tags + common.filter { !store.tags.contains($0) }
        let shown = (tag.map { names.contains($0) ? [] : [$0] } ?? []) + names
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(shown, id: \.self) { name in
                    chip(name, selected: tag == name) { tag = tag == name ? nil : name }
                }
                chip(tr("＋ 标签"), selected: false) { asksTag = true }
            }
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.medium))
                .foregroundStyle(selected ? Color.onInk : .ink)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(selected ? Color.ink : .field, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if isNew {
                Button { save(another: true) } label: { bigLabel(tr("保存，再记一笔"), .ink, .field) }
                    .keyboardShortcut(.return, modifiers: [.command, .shift])
            }
            Button { save() } label: { bigLabel(tr("保存"), .onInk, .ink) }
                .keyboardShortcut(.return, modifiers: .command)
        }
        .buttonStyle(.plain)
        .disabled(!ready)
        .padding(.horizontal, 20).padding(.vertical, 10)
    }

    private func bigLabel(_ title: String, _ text: Color, _ fill: Color) -> some View {
        Text(title).fontWeight(.semibold).foregroundStyle(ready ? text : .secondary)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(ready ? fill : .field, in: .rect(cornerRadius: 14, style: .continuous))
            .contentShape(.rect)
    }

    // MARK: 逻辑

    private var currency: Currency {
        chosenCurrency ?? Currency.infer(Instrument.normalize(symbol).symbol) ?? preferences.main
    }

    private var cleanSymbol: String { symbol.trimmingCharacters(in: .whitespaces).uppercased() }

    /// 这只股票现在的持仓（编辑时不算正在改的这笔）。
    private var held: Position? {
        let symbol = Instrument.normalize(symbol).symbol
        guard let editingFlow else { return store.position(symbol, account: account) }
        return Ledger(store.allExecutions.filter { $0.symbol == symbol && $0.account == account && $0.id != editingFlow.id }).positions.first
    }

    private var ready: Bool { mode.isFlow ? flow != nil : result != nil }

    /// 填完整的买卖流水。
    private var flow: Execution? {
        let (name, multiplier) = Instrument.normalize(symbol)
        guard !name.isEmpty, let p = parseDecimal(price), p >= 0, let q = parseDecimal(quantity), q > 0 else { return nil }
        guard let f = fee.isEmpty ? 0 : parseDecimal(fee), f >= 0 else { return nil }
        var e = editingFlow ?? Execution(symbol: name, kind: .buy, price: p, quantity: q, multiplier: multiplier, day: .today)
        if e.symbol != name { e.symbol = name; e.multiplier = multiplier }
        e.kind = mode == .buy ? .buy : .sell
        e.price = p
        e.quantity = q
        e.fee = f
        e.currency = Currency.stored(currency, for: name)
        e.tag = tag
        e.account = account
        e.day = Day(date)
        e.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return e
    }

    private var suggestions: [String] {
        let key = cleanSymbol
        // 卖出和分红时把持仓排在前面。
        let held = mode == .sell || mode == .dividend ? store.positions.map(\.symbol) : []
        return Array((held + store.recentSymbols.filter { !held.contains($0) }).filter { key.isEmpty || $0.hasPrefix(key) }.prefix(8))
    }

    private var fill: Fill? {
        guard let b = parseDecimal(buy), let s = parseDecimal(sell), let q = parseDecimal(quantity),
              b >= 0, s >= 0, q > 0 else { return nil }
        let f = fee.isEmpty ? 0 : parseDecimal(fee)
        guard let f, f >= 0 else { return nil }
        return Fill(buy: b, sell: s, quantity: q, fee: f)
    }

    /// 填完整了才有值。
    private var result: Trade? {
        guard !cleanSymbol.isEmpty else { return nil }
        var trade = editing ?? Trade(symbol: "", profit: 0, day: .today)
        if mode == .prices {
            guard let fill else { return nil }
            trade.fill = fill
            trade.profit = fill.profit
        } else {
            guard let value = parseDecimal(amount) else { return nil }
            trade.fill = nil
            trade.profit = isLoss ? -value : value
        }
        trade.dividend = mode == .dividend ? true : nil
        trade.symbol = cleanSymbol
        trade.currency = Currency.stored(currency, for: cleanSymbol)
        trade.tag = tag
        trade.account = account
        trade.day = Day(date)
        trade.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return trade
    }

    private func save(another: Bool = false) {
        guard ready else { return }
        if mode.isFlow { flow.map(store.save) } else { result.map(store.save) }
        if isNew, !store.accounts.isEmpty { store.lastAccount = account }
        savedCount += 1
        guard another else { dismiss(); return }
        // 连续记账时保留日期，其余清空。
        symbol = ""; amount = ""; buy = ""; sell = ""; price = ""; quantity = ""; fee = ""; note = ""
        isLoss = false; tag = nil; chosenCurrency = nil; picked = nil
        focus = .symbol
    }
}

private extension View {
    func fieldBox() -> some View {
        padding(.horizontal, 14).padding(.vertical, 11)
            .background(Color.field, in: .rect(cornerRadius: 12, style: .continuous))
    }

    func numberKeyboard() -> some View {
        #if os(iOS)
        keyboardType(.decimalPad)
        #else
        self
        #endif
    }
}
