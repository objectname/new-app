import SwiftUI

enum AdMode: String, CaseIterable, Identifiable {
    case block
    case speedUp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .block: return "Block"
        case .speedUp: return "Speed up 16×"
        }
    }
}

final class SettingsStore: ObservableObject {
    @Published var adMode: AdMode {
        didSet { UserDefaults.standard.set(adMode.rawValue, forKey: "adMode") }
    }
    @Published var pipEnabled: Bool {
        didSet { UserDefaults.standard.set(pipEnabled, forKey: "pipEnabled") }
    }
    @Published var unmuteOnVolumeUp: Bool {
        didSet { UserDefaults.standard.set(unmuteOnVolumeUp, forKey: "unmuteOnVolumeUp") }
    }

    init() {
        let raw = UserDefaults.standard.string(forKey: "adMode") ?? AdMode.block.rawValue
        adMode = AdMode(rawValue: raw) ?? .block
        pipEnabled = UserDefaults.standard.object(forKey: "pipEnabled") as? Bool ?? true
        unmuteOnVolumeUp = UserDefaults.standard.object(forKey: "unmuteOnVolumeUp") as? Bool ?? false
    }
}
