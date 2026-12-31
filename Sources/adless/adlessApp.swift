import SwiftUI

@main
struct adlessApp: App {
    @StateObject private var settings = SettingsStore()
    @StateObject private var history = HistoryStore()
    @StateObject private var searches = SearchStore()
    @StateObject private var coordinator = WebViewCoordinator()
    @StateObject private var downloadService = DownloadService()
    @StateObject private var library = MediaLibraryStore()
    @StateObject private var appTab = AppTabStore()
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(settings)
                .environmentObject(history)
                .environmentObject(searches)
                .environmentObject(coordinator)
                .environmentObject(downloadService)
.environmentObject(library)
.environmentObject(appTab)
.task {
                    downloadService.library = library
                }
        }
    }
}

