import SwiftUI

struct HistoryEntry: Identifiable, Codable {
    let id: UUID
    var title: String
    var url: URL
    var date: Date
}

final class HistoryStore: ObservableObject {
    @Published var entries: [HistoryEntry] {
        didSet { save() }
    }

    private let key = "watchHistory"
    private let limit = 100

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
            entries = saved
        } else {
            entries = []
        }
    }

    func add(url: URL, title: String) {
        entries.removeAll { $0.url == url }
        entries.insert(HistoryEntry(id: UUID(), title: title, url: url, date: Date()), at: 0)
        if entries.count > limit {
            entries = Array(entries.prefix(limit))
        }
    }

    func remove(_ entry: HistoryEntry) {
        entries.removeAll { $0.id == entry.id }
    }

    func clear() {
        entries = []
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
