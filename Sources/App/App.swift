import SwiftUI

@main
struct EarningTrackerApp: App {
    @State private var store = Self.makeStore()
    @State private var quotes = Self.makeQuotes()
    @State private var history = Self.makeHistory()
    @State private var preferences = Preferences()
    @State private var router = Router()
    @State private var logos = Self.makeLogos()

    var body: some Scene {
        #if os(macOS)
        Window(tr("收益本"), id: "main") { root.frame(minWidth: 720, minHeight: 560) }
            .defaultSize(width: 960, height: 760)
            .commands {
                CommandGroup(replacing: .newItem) {
                    Button(tr("记一笔")) { router.add() }.keyboardShortcut("n")
                }
                CommandGroup(after: .sidebar) {
                    Button(preferences.hidden ? tr("显示金额") : tr("隐藏金额")) { preferences.hidden.toggle() }
                        .keyboardShortcut("h", modifiers: [.command, .shift])
                }
            }
        Settings {
            SettingsView()
                .frame(width: 460, height: 560)
                .environment(store).environment(quotes).environment(history).environment(preferences).environment(logos)
                .environment(\.locale, Format.locale)
        }
        #else
        WindowGroup { root }
        #endif
    }

    private var root: some View {
        RootView()
            .environment(store).environment(quotes).environment(history).environment(preferences).environment(logos).environment(router)
            .environment(\.locale, Format.locale)
            .environment(\.symbolSearch, Self.search)
            .tint(.ink)
    }

    private static func makeStore() -> TradeStore {
        #if DEBUG
        if CommandLine.arguments.contains("-demo") { return Demo.store() }
        #endif
        #if DEBUG
        // UI 测试用单独的文件，不碰真实记录。
        if CommandLine.arguments.contains("-uitest") {
            let folder = URL.temporaryDirectory.appending(path: "uitest")
            if CommandLine.arguments.contains("-reset") {
                try? FileManager.default.removeItem(at: folder)
                TradeStore.forgetAccountSettings()
            }
            return TradeStore(folder: folder)
        }
        #endif
        return TradeStore(folder: TradeStore.defaultFolder)
    }

    private static func makeLogos() -> LogoStore {
        #if DEBUG
        if CommandLine.arguments.contains("-uitest") { return LogoStore(folder: nil) { _ in .none } }
        #endif
        return LogoStore(folder: URL.cachesDirectory.appending(path: "EarningTracker/logos"))
    }

    private static var search: @Sendable (String) async -> [Listing] {
        #if DEBUG
        if CommandLine.arguments.contains("-uitest") { return Demo.search }
        #endif
        return SymbolSearch.search
    }

    private static func makeHistory() -> MarketHistory {
        #if DEBUG
        if CommandLine.arguments.contains("-demo") || CommandLine.arguments.contains("-uitest") {
            return MarketHistory(file: nil, source: Demo.History())
        }
        #endif
        return MarketHistory(file: TradeStore.defaultFolder.appending(path: "history.json"))
    }

    private static func makeQuotes() -> QuoteStore {
        #if DEBUG
        if CommandLine.arguments.contains("-demo") { return QuoteStore(file: nil, fetch: Demo.quote) }
        if CommandLine.arguments.contains("-uitest") { return QuoteStore(file: nil) { _ in nil } }
        #endif
        return QuoteStore(file: TradeStore.defaultFolder.appending(path: "quotes.json"))
    }
}

enum Tab: String, CaseIterable, Identifiable {
    case overview = "收益", holdings = "持仓", calendar = "日历", records = "记录"
    var id: Self { self }
    var title: String { tr(key: rawValue) }
    var icon: String {
        switch self {
        case .overview: "chart.line.uptrend.xyaxis"
        case .holdings: "briefcase"
        case .calendar: "calendar"
        case .records: "list.bullet"
        }
    }
}

/// 当前页面，以及正在打开的记账表单。
@MainActor @Observable
final class Router {
    struct Draft: Identifiable {
        let id = UUID()
        var trade: Trade?
        var execution: Execution?
        var mode: EntryMode?
        var symbol = ""
        var day = Day.today
        /// 从某份持仓里点进来的，账户跟着它。
        var position: Position.Key?
    }

    struct Split: Identifiable {
        let id = UUID()
        var symbol: String
        var account: String?
        var editing: Execution?
    }

    var tab: Tab = .overview
    var draft: Draft?
    var split: Split?

    func add(on day: Day = .today, mode: EntryMode? = nil, symbol: String = "", position: Position.Key? = nil) {
        if draft == nil { draft = Draft(mode: mode, symbol: position?.symbol ?? symbol, day: min(day, .today), position: position) }
    }

    /// 流水算出来的盈亏，编辑的是背后那笔流水。
    func edit(_ trade: Trade, in store: TradeStore) {
        if let execution = store.execution(trade.id) { edit(execution) } else { draft = Draft(trade: trade, day: trade.day) }
    }

    func edit(_ execution: Execution) {
        if execution.kind == .split { split = Split(symbol: execution.symbol, account: execution.account, editing: execution) }
        else { draft = Draft(execution: execution, day: execution.day) }
    }

    init() {
        #if DEBUG
        let args = CommandLine.arguments
        if args.contains("-holdings") { tab = .holdings }
        if args.contains("-calendar") { tab = .calendar }
        if args.contains("-records") { tab = .records }
        if args.contains("-form") { add() }
        #endif
    }
}

struct RootView: View {
    @Environment(TradeStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(QuoteStore.self) private var quotes
    @Environment(MarketHistory.self) private var history
    @Environment(Preferences.self) private var preferences
    @Environment(\.scenePhase) private var phase
    #if DEBUG
    @State private var sample = Demo.sampleImport
    @State private var picture = Demo.sampleScreenshot
    #endif

    var body: some View {
        @Bindable var router = router
        @Bindable var store = store
        content
            .sheet(item: $router.draft) { TradeForm(draft: $0) }
            .background { Color.clear.sheet(item: $router.split) { SplitForm(split: $0) } }
            #if DEBUG
            .background { Color.clear.sheet(item: $sample) { ImportView(file: $0.file) } }
            .background { Color.clear.sheet(item: $picture) { ScreenshotView(found: $0.found) {} } }
            #endif
            .alert(tr("出了点问题"), isPresented: Binding(
                get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } }
            )) { Button(tr("好")) {} } message: { Text(store.errorMessage ?? "") }
            // 打开期间每分钟看一次其他设备有没有新记录，顺便更新行情。
            .task(id: phase) {
                while phase == .active, !Task.isCancelled {
                    store.sync()
                    await refreshMarket()
                    try? await Task.sleep(for: .seconds(60))
                }
            }
            .onChange(of: need) { Task { await refreshMarket() } }
            .onChange(of: preferences.fetchesQuotes) { Task { await refreshMarket() } }
    }

    /// 当前的记录需要哪些行情数据。
    private struct Need: Equatable {
        var symbols: [String], series: [String], splits: [String], from: Day
    }

    private var need: Need {
        let main = preferences.main
        // 按全部账户算，切换账户时不用重新取。
        let currencies = Set(store.allTrades.map { $0.money(main) }).union(store.allPositions.map { $0.money(main) })
        let compares = !store.openings.isEmpty || store.allPositions.contains { !$0.isShort }
        let first = [store.allTrades.last?.day, store.allExecutions.last?.day].compactMap { $0 }.min() ?? .today
        return Need(symbols: Set(store.allPositions.map(\.symbol)).sorted(),
                    series: MarketHistory.rates(for: currencies, main: main) + (compares ? [MarketHistory.index] : []),
                    splits: store.splitCandidates, from: first)
    }

    private func refreshMarket() async {
        guard preferences.fetchesQuotes else { return }
        let need = need
        await quotes.refresh(need.symbols)
        await history.refresh(series: need.series, from: need.from, splits: need.splits)
    }

    private var eye: some View {
        Button(preferences.hidden ? tr("显示金额") : tr("隐藏金额"), systemImage: preferences.hidden ? "eye.slash" : "eye") {
            preferences.hidden.toggle()
        }
    }

    #if os(macOS)
    private var content: some View {
        @Bindable var router = router
        return NavigationSplitView {
            List(Tab.allCases, selection: Binding(get: { router.tab }, set: { if let t = $0 { router.tab = t } })) {
                Label($0.title, systemImage: $0.icon).tag($0)
            }
            .navigationSplitViewColumnWidth(min: 150, ideal: 170, max: 220)
        } detail: {
            NavigationStack {
                screen(router.tab).toolbar {
                    ToolbarItem(placement: .automatic) { ScopeMenu() }
                    ToolbarItem(placement: .automatic) { eye }
                }
            }
                .id(router.tab)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button(tr("记一笔"), systemImage: "plus") { router.add() }.help(tr("记一笔（⌘N）"))
                    }
                }
        }
    }
    #else
    private var content: some View {
        @Bindable var router = router
        return TabView(selection: $router.tab) {
            ForEach(Tab.allCases) { tab in
                NavigationStack {
                    screen(tab).safeAreaInset(edge: .bottom, spacing: 0) { BottomBar() }
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) { eye }
                            ToolbarItem(placement: .topBarLeading) { ScopeMenu() }
                        }
                }
                .toolbar(.hidden, for: .tabBar)
                .tag(tab)
            }
        }
    }
    #endif

    @ViewBuilder private func screen(_ tab: Tab) -> some View {
        switch tab {
        case .overview: OverviewView()
        case .holdings: HoldingsView()
        case .calendar: CalendarView()
        case .records: RecordsView()
        }
    }
}

#if os(iOS)
/// 底部栏：左边切换页面，右边拇指位置是「记一笔」。
private struct BottomBar: View {
    @Environment(Router.self) private var router

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 0) {
                ForEach(Tab.allCases) { tab in
                    let on = router.tab == tab
                    Button { router.tab = tab } label: {
                        VStack(spacing: 3) {
                            Image(systemName: tab.icon).font(.system(size: 17, weight: .medium)).frame(height: 20)
                            Text(tab.title).font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(on ? Color.ink : .secondary)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(on ? Color.field : .clear, in: .capsule)
                        .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(4)
            .background(Color.card, in: .capsule)
            .shadow(color: .black.opacity(0.08), radius: 10, y: 3)

            Button { router.add() } label: {
                Image(systemName: "plus")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color.onInk)
                    .frame(width: 58, height: 58)
                    .background(Color.ink, in: .circle)
                    .shadow(color: .black.opacity(0.15), radius: 10, y: 3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("记一笔"))
        }
        .frame(maxWidth: 460)
        .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 4)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(colors: [.page.opacity(0), .page], startPoint: .top, endPoint: .center)
                .ignoresSafeArea().allowsHitTesting(false)
        }
    }
}
#endif
