import SwiftUI

struct HistoryEntry: Identifiable, Codable {
    let id: UUID
    var title: String
    var url: URL
    var date: Date
}

final class HistoryStore: ObservableObject {
    @Published var entries: [HistoryEntry] = [] {
        didSet { save() }
    }

    private let key = "watchHistory"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
            entries = saved
        }
    }

    func add(url: URL, title: String) {
        entries.removeAll { $0.url == url }
        entries.insert(HistoryEntry(id: UUID(), title: title, url: url, date: Date()), at: 0)
        if entries.count > 100 { entries = Array(entries.prefix(100)) }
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
