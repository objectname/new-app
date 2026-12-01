import SwiftUI

@main
struct YouPlayApp: App {
    @StateObject private var settings = SettingsStore()
    @StateObject private var history = HistoryStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(settings)
                .environmentObject(history)
        }
    }
}
