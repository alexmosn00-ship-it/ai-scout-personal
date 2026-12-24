import SwiftUI

/// SPEC §10: the four primary screens in a tab bar.
/// Tab titles are user-facing → Russian (see Localizable.strings).
struct RootTabView: View {
    var body: some View {
        TabView {
            DashboardView()
                .tabItem { Label(L10n.t("tab.dashboard"), systemImage: "square.grid.2x2") }
            LiveScanningView()
                .tabItem { Label(L10n.t("tab.scanning"), systemImage: "camera.viewfinder") }
            DiscoveriesView()
                .tabItem { Label(L10n.t("tab.discoveries"), systemImage: "sparkles.rectangle.stack") }
            SettingsView()
                .tabItem { Label(L10n.t("tab.settings"), systemImage: "gearshape") }
        }
    }
}
