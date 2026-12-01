import SwiftUI

struct HistoryView: View {
    @EnvironmentObject var history: HistoryStore

    var body: some View {
        NavigationStack {
            List {
                if history.entries.isEmpty {
                    Text("Nothing watched yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(history.entries) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.title)
                            .lineLimit(1)
                            .font(.headline)
                        Text(entry.url.absoluteString)
                            .lineLimit(1)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(entry.date, style: .relative)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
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
                Button("Clear All", role: .destructive) { history.clear() }
            }
        }
    }
}
