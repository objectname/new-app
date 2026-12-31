import SwiftUI

struct HistoryView: View {
    @EnvironmentObject var history: HistoryStore
    @EnvironmentObject var coordinator: WebViewCoordinator
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var appTab: AppTabStore

    @State private var confirmClearCookies = false
    @State private var banner: String?

    var body: some View {
        NavigationStack {
            List {
                if history.entries.isEmpty {
                    Text("Nothing watched yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(history.entries) { entry in
                    Button {
                        appTab.selectedTab = 0
                        coordinator.navigate(to: entry.url, adMode: settings.adMode)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.title)
                                .lineLimit(1)
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Text(entry.url.absoluteString)
                                .lineLimit(1)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            history.remove(entry)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
            .navigationTitle("History")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button {
                            CookieStore.copyRawCookies { count in
                                showBanner(count > 0
                                           ? "Copied \(count) cookies to clipboard"
                                           : "No cookies stored yet")
                            }
                        } label: {
                            Label("Copy raw cookies", systemImage: "doc.on.doc")
                        }

                        Button(role: .destructive) {
                            confirmClearCookies = true
                        } label: {
                            Label("Clear cookies", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if !history.entries.isEmpty {
                        Button("Clear All", role: .destructive) {
                            history.clear()
                        }
                    }
                }
            }
            .confirmationDialog("Clear all cookies?",
                                isPresented: $confirmClearCookies,
                                titleVisibility: .visible) {
                Button("Clear cookies", role: .destructive) {
                    CookieStore.clearCookies {
                        coordinator.webView.reload()
                        showBanner("Cookies cleared - all sign-ins removed")
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Every website sign-in will be logged out. Your watch and search history is kept.")
            }
            .overlay(alignment: .bottom) {
                if let text = banner {
                    Text(text)
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 12)
                        .transition(.opacity)
                }
            }
            .animation(.default, value: banner)
        }
    }

    private func showBanner(_ text: String) {
        banner = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            if self.banner == text { self.banner = nil }
        }
    }
    }
