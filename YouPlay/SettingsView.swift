import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var settings: SettingsStore

    var body: some View {
        NavigationStack {
            Form {
                Section("Filtering") {
                    Toggle("Block ads & trackers", isOn: $settings.adBlockEnabled)
                    Toggle("Block Shorts & Reels", isOn: $settings.shortsBlocked)
                }
                Section("About") {
                    LabeledContent("Version", value: "1.0")
                    LabeledContent("Ad blocking", value: "Content Rule List + nocookie embeds")
                }
            }
            .navigationTitle("Settings")
        }
    }
}
