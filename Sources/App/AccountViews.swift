import SwiftUI

extension TradeStore.Scope {
    var title: String {
        switch self {
        case .all: tr("全部账户")
        case .account(nil): tr("未分账户")
        case .account(let name?): name
        }
    }
}

/// 顶栏上切换看哪个账户。没建过账户时不出现。
struct ScopeMenu: View {
    @Environment(TradeStore.self) private var store

    var body: some View {
        @Bindable var store = store
        if !store.accounts.isEmpty {
            Menu {
                Picker(tr("账户"), selection: $store.scope) {
                    Text(tr("全部账户")).tag(TradeStore.Scope.all)
                    ForEach(store.accounts, id: \.self) { Text($0).tag(TradeStore.Scope.account($0)) }
                    if store.accountCounts[nil] != nil { Text(tr("未分账户")).tag(TradeStore.Scope.account(nil)) }
                }
                .pickerStyle(.inline).labelsHidden()
            } label: {
                #if os(macOS)
                Text(store.scope.title) // 系统自己会画下拉箭头
                #else
                HStack(spacing: 3) {
                    Text(store.scope.title).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                }
                #endif
            }
            .fixedSize()
            .accessibilityIdentifier("accountScope")
        }
    }
}

/// 导入时选账户的一行，可以顺手新建。
struct AccountRow: View {
    @Environment(TradeStore.self) private var store
    @Binding var account: String?
    @State private var asksName = false
    @State private var name = ""

    var body: some View {
        LabeledContent(tr("账户")) {
            Menu(account ?? tr("不分账户")) {
                Picker(tr("账户"), selection: $account) {
                    Text(tr("不分账户")).tag(String?.none)
                    ForEach(store.accounts, id: \.self) { Text($0).tag(String?.some($0)) }
                }
                .pickerStyle(.inline).labelsHidden()
                Button(tr("新账户…")) { asksName = true }
            }
            .fixedSize()
        }
        .accountNameAlert(tr("新账户"), isPresented: $asksName, text: $name) {
            store.addAccount($0)
            account = $0
        }
    }
}

extension View {
    /// 问一个账户名，去掉首尾空格后交给 action。
    func accountNameAlert(_ title: String, isPresented: Binding<Bool>, text: Binding<String>,
                          action: @escaping (String) -> Void) -> some View {
        alert(title, isPresented: isPresented) {
            TextField(tr("比如 主账户"), text: text)
            Button(tr("取消"), role: .cancel) { text.wrappedValue = "" }
            Button(tr("好")) {
                let name = text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
                text.wrappedValue = ""
                if !name.isEmpty { action(name) }
            }
        }
    }
}
