import SwiftUI

final class SearchStore: ObservableObject {
    @Published var recents: [String] {
        didSet { save() }
    }

    private let key = "searchRecents"
    private let limit = 20

    init() {
        recents = UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    func add(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        recents.removeAll { $0 == trimmed }
        recents.insert(trimmed, at: 0)
        if recents.count > limit {
            recents = Array(recents.prefix(limit))
        }
    }

    func remove(_ text: String) {
        recents.removeAll { $0 == text }
    }

    func clear() {
        recents = []
    }

    private func save() {
        UserDefaults.standard.set(recents, forKey: key)
    }
}
