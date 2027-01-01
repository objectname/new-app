import SwiftUI

struct ContentView: View {
    @EnvironmentObject var appTab: AppTabStore

    var body: some View {
        TabView(selection: $appTab.selectedTab) {
            BrowserView()
                .tabItem { Label("Browse", systemImage: "play.rectangle.fill") }
                .tag(0)

            LibraryView()
                .tabItem { Label("Library", systemImage: "square.stack.3d.up.fill") }
                .tag(1)

            HistoryView()
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
                .tag(2)

            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(3)
        }
        .preferredColorScheme(.dark)
    }
}
