import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject var library: MediaLibraryStore
    @Environment(\.scenePhase) private var scenePhase

    @State private var showImporter = false
    @State private var importTarget: Playlist?
    @State private var playerItems: [MediaItem] = []
    @State private var playerStartIndex = 0
    @State private var showPlayer = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(library.playlists) { playlist in
                    NavigationLink(value: playlist) {
                        Label(playlist.name, systemImage: "folder.fill")
                            .badge(library.items(in: playlist.id).count)
                    }
                }
                .onDelete { offsets in
                    for index in offsets {
                        library.deletePlaylist(library.playlists[index])
                    }
                }
            }
            .navigationTitle("Library")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            importTarget = library.playlists.first
                            showImporter = true
                        } label: {
                            Label("Import local file", systemImage: "plus")
                        }

                        Button {
                            library.createPlaylist(
                                named: "Playlist \(library.playlists.count + 1)"
                            )
                        } label: {
                            Label("New playlist", systemImage: "folder.badge.plus")
                        }

                        Button {
                            library.scan()
                        } label: {
                            Label("Rescan library", systemImage: "arrow.clockwise")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .navigationDestination(for: Playlist.self) { playlist in
                PlaylistDetailView(
                    playlist: playlist,
                    onPlay: { items, index in
                        playerItems = items
                        playerStartIndex = index
                        showPlayer = true
                    }
                )
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.audiovisualContent, .movie, .audio],
                allowsMultipleSelection: false
            ) { result in
                guard case .success(let urls) = result,
                      let url = urls.first,
                      let target = importTarget
                else { return }

                Task {
                    try? await library.importFile(at: url, into: target)
                }
            }
            .fullScreenCover(isPresented: $showPlayer) {
                LocalPlayerView(
                    items: playerItems,
                    startIndex: playerStartIndex
                )
            }
            .onAppear {
                library.scan()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    library.scan()
                }
            }
        }
    }
}

struct PlaylistDetailView: View {
    @EnvironmentObject var library: MediaLibraryStore

    let playlist: Playlist
    let onPlay: ([MediaItem], Int) -> Void

    @State private var showImporter = false
    @State private var showClearConfirmation = false
    @State private var deleteError: String?

    private var isDownloadsPlaylist: Bool {
        playlist.name == "Downloads"
    }

    var body: some View {
        List {
            ForEach(library.items(in: playlist.id)) { item in
                Button {
                    let items = library.items(in: playlist.id)
                    let index = items.firstIndex { $0.id == item.id } ?? 0
                    onPlay(items, index)
                } label: {
                    VStack(alignment: .leading) {
                        Text(item.title)
                            .font(.headline)
                            .foregroundStyle(.primary)

                        if let duration = item.duration {
                            Text(
                                String(
                                    format: "%d:%02d",
                                    Int(duration) / 60,
                                    Int(duration) % 60
                                )
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
                .swipeActions {
                    Button(role: .destructive) {
                        do {
                            try library.deleteItem(item)
                        } catch {
                            deleteError = error.localizedDescription
                        }
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
        }
        .navigationTitle(playlist.name)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if isDownloadsPlaylist {
                        Button(role: .destructive) {
                            showClearConfirmation = true
                        } label: {
                            Label("Clear Downloads", systemImage: "trash")
                        }
                    }

                    Button {
                        showImporter = true
                    } label: {
                        Label("Import local file", systemImage: "plus")
                    }

                    Button {
                        library.scan()
                    } label: {
                        Label("Rescan playlist", systemImage: "arrow.clockwise")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .confirmationDialog(
            "Clear all downloads?",
            isPresented: $showClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear Downloads", role: .destructive) {
                library.clearPlaylist(playlist)
            }

            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently removes every downloaded file in this playlist.")
        }
        .alert(
            "Could not delete file",
            isPresented: Binding(
                get: { deleteError != nil },
                set: { if !$0 { deleteError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(deleteError ?? "Unknown error")
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.audiovisualContent, .movie, .audio],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result,
                  let url = urls.first
            else { return }

            Task {
                try? await library.importFile(at: url, into: playlist)
            }
        }
    }
}
