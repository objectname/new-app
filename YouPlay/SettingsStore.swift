import SwiftUI

final class SettingsStore: ObservableObject {
    @Published var shortsBlocked: Bool {
        didSet { UserDefaults.standard.set(shortsBlocked, forKey: "shortsBlocked") }
    }
    @Published var adBlockEnabled: Bool {
        didSet { UserDefaults.standard.set(adBlockEnabled, forKey: "adBlockEnabled") }
    }

    init() {
        shortsBlocked = UserDefaults.standard.object(forKey: "shortsBlocked") as? Bool ?? true
        adBlockEnabled = UserDefaults.standard.object(forKey: "adBlockEnabled") as? Bool ?? true
    }
}
