import SwiftUI

/// 股票图标；没有图标时显示首字母或市场。
struct LogoView: View {
    @Environment(LogoStore.self) private var logos
    @Environment(Preferences.self) private var preferences
    let symbol: String
    var size: CGFloat = 34
    /// 正在输入的代码，等手停下来再取图标。
    var typing = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        ZStack {
            if let logo = logos.logo(symbol) {
                logo.plate == .dark ? Color(hex: 0x1A1A1A) : .white
                Image(decorative: logo.image, scale: 1).resizable().interpolation(.high).scaledToFit()
                    .padding(logo.plate == .none ? 0 : size * 0.15)
            } else {
                Color.field
                Text(letter).font(.system(size: size * 0.42, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color.ink.opacity(0.08)) }
        .accessibilityHidden(true)
        .task(id: [symbol, "\(preferences.fetchesQuotes)"]) {
            if typing { try? await Task.sleep(for: .milliseconds(400)) }
            if !Task.isCancelled { await logos.load(symbol, online: preferences.fetchesQuotes) }
        }
    }

    private var letter: String {
        let code = LogoStore.key(symbol) ?? symbol
        if code.hasSuffix(".HK") { return tr("港") }
        if code.hasSuffix(".SS") { return tr("沪") }
        if code.hasSuffix(".SZ") { return tr("深") }
        return String(symbol.prefix(1))
    }
}

/// 搜索函数放在环境里，测试时可以换成假的。
private struct SymbolSearchKey: EnvironmentKey {
    static let defaultValue: @Sendable (String) async -> [Listing] = SymbolSearch.search
}

extension EnvironmentValues {
    var symbolSearch: @Sendable (String) async -> [Listing] {
        get { self[SymbolSearchKey.self] }
        set { self[SymbolSearchKey.self] = newValue }
    }
}
