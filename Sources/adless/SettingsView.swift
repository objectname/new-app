import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var searches: SearchStore
    @EnvironmentObject var history: HistoryStore

    @AppStorage("preferAV1") private var preferAV1 = true
    @AppStorage("defaultSubtitleLanguage") private var defaultSubtitleLanguage = "auto"
    @AppStorage("defaultAudioLanguage") private var defaultAudioLanguage = "auto"
    @State private var confirmClearSearches = false
    @State private var confirmClearHistory = false

    private let defaultLanguages = [
        "en", "en-US", "en-GB", "fr", "fr-CA", "es", "es-419", "de", "it",
        "pt", "pt-BR", "ru", "ja", "ko", "zh-Hans", "zh-Hant", "ar", "hi",
        "nl", "pl", "tr", "sv", "da", "no", "fi"
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Mode", selection: $settings.adMode) {
                        ForEach(AdMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Ads")
                } footer: {
                    Text(settings.adMode == .block
                         ? "Block: stops ad and tracker requests and plays YouTube through the ad-free embed player."
                         : "Speed up 16\u{00d7}: ads still load, but they are muted, played at 16\u{00d7} speed, and skipped as soon as a skip button appears.")
                }

                Section {
                    Toggle("Picture-in-Picture", isOn: $settings.pipEnabled)
                    Toggle("Unmute when volume goes up", isOn: $settings.unmuteOnVolumeUp)
                } header: {
                    Text("Playback")
                } footer: {
                    Text("Picture-in-Picture: a playing video pops out when you leave the app. Unmute: pressing the volume-up button unmutes the video. It can't detect the button while the phone volume is already at maximum.")
                }

                Section {
                    Toggle("Prefer AV1 video", isOn: $preferAV1)
                        .disabled(!DeviceInfo.supportsAV1)

                    Picker("Default CC language", selection: $defaultSubtitleLanguage) {
                        Text("Automatic").tag("auto")
                        Text("Off").tag("none")

                        ForEach(defaultLanguages, id: \.self) { code in
                            Text(code).tag(code)
                        }
                    }

                    Picker("Default audio language", selection: $defaultAudioLanguage) {
                        Text("Automatic").tag("auto")

                        ForEach(defaultLanguages, id: \.self) { code in
                            Text(code).tag(code)
                        }
                    }
                } header: {
                    Text("Downloads")
                } footer: {
                    Text(DeviceInfo.supportsAV1
                         ? "This phone decodes AV1 in hardware, so downloads can use AV1 (smaller files, and resolutions above 1080p)."
                         : "AV1 is unavailable on this phone, so downloads use H.264 (up to 1080p). Default languages apply when a video's selectable tracks are available.")
                }

                Section("Privacy") {
                    Button(role: .destructive) {
                        confirmClearSearches = true
                    } label: {
                        Label("Clear search history (\(searches.recents.count))",
                              systemImage: "magnifyingglass")
                    }
                    Button(role: .destructive) {
                        confirmClearHistory = true
                    } label: {
                        Label("Clear watch history (\(history.entries.count))",
                              systemImage: "clock.arrow.circlepath")
                    }
                }

                Section("About") {
                    LabeledContent("Version", value: "1.9.2")
                    LabeledContent("Device", value: DeviceInfo.marketingName)
                    LabeledContent("Shorts, Reels, Playables", value: "Always blocked")
                }
            }
            .navigationTitle("Settings")
            .confirmationDialog("Clear search history?",
                                isPresented: $confirmClearSearches,
                                titleVisibility: .visible) {
                Button("Clear search history", role: .destructive) { searches.clear() }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Clear watch history?",
                                isPresented: $confirmClearHistory,
                                titleVisibility: .visible) {
                Button("Clear watch history", role: .destructive) { history.clear() }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}
