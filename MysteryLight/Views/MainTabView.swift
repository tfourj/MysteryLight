import SwiftUI

/// Home, Account, Settings and Console as tabs, used when the tab bar setting is on.
struct MainTabView: View {
    private enum Page: Hashable {
        case vpn, account, settings, console
    }

    @State private var page = Page.vpn

    var body: some View {
        TabView(selection: $page) {
            Tab("VPN", systemImage: "shield.lefthalf.filled", value: Page.vpn) {
                HomeView(openAccount: { page = .account })
            }
            Tab("Account", systemImage: "person.crop.circle", value: Page.account) {
                WalletView(showsIdentity: true)
            }
            Tab("Settings", systemImage: "gearshape", value: Page.settings) {
                SettingsView()
            }
            Tab("Console", systemImage: "terminal", value: Page.console) {
                NavigationStack {
                    ConsoleView()
                }
            }
        }
        .environment(\.inTab, true)
    }
}
