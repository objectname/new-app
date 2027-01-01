import Foundation
import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

enum RepeatMode: String, Codable, CaseIterable {
    case off
    case repeatOne
    case repeatPlaylist

    var title: String {
        switch self {
        case .off: return "Off"
        case .repeatOne: return "Repeat 1"
        case .repeatPlaylist: return "Loop"
        }
    }

    var icon: String {
        switch self {
        case .off: return "repeat"
        case .repeatOne: return "repeat.1"
        case .repeatPlaylist: return "repeat"
        }
    }
}

struct MediaItem: Codable, Identifiable {
    let id: UUID
    var title: String
    var relativePath: String
    var playlistID: UUID
    var addedAt: Date
    var fileSize: Int64
    var modificationDate: Date?
    var duration: TimeInterval?
    var isFavorite: Bool = false
    var bookmarks: [MediaBookmark] = []
}

struct MediaBookmark: Codable, Identifiable {
    let id: UUID
    var time: TimeInterval
    var label: String
    var createdAt: Date
}

struct Playlist: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var createdAt: Date
}

@MainActor
final class MediaLibraryStore: ObservableObject {
    @Published private(set) var playlists: [Playlist] = []
    @Published private(set) var items: [MediaItem] = []

    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private var root: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Library", isDirectory: true)
    }

    private var playlistsURL: URL {
        root.appendingPathComponent("playlists.json")
    }

    private var itemsURL: URL {
        root.appendingPathComponent("items.json")
    }

    init() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        load()

        if playlists.isEmpty {
            playlists = [Playlist(id: UUID(), name: "Downloads", createdAt: Date())]
            save()
        }

        scan()
    }

    func playlist(id: UUID) -> Playlist? {
        playlists.first { $0.id == id }
    }

    func items(in playlistID: UUID) -> [MediaItem] {
        items.filter { $0.playlistID == playlistID }
    }

    func item(id: UUID) -> MediaItem? {
        items.first { $0.id == id }
    }

    func absoluteURL(for item: MediaItem) -> URL {
        root.appendingPathComponent(item.relativePath)
    }

    /// The actual folder used by the Downloads playlist.
    /// DownloadService must use this instead of creating a separate
    /// Documents/Downloads folder.
    func downloadsFolder() -> URL {
        let downloads = playlists.first { $0.name == "Downloads" }
            ?? Playlist(id: UUID(), name: "Downloads", createdAt: Date())

        if !playlists.contains(where: { $0.id == downloads.id }) {
            playlists.append(downloads)
            save()
        }

        let folderURL = folder(for: downloads)
        try? FileManager.default.createDirectory(
            at: folderURL,
            withIntermediateDirectories: true
        )

        return folderURL
    }

    func createPlaylist(named name: String) {
        playlists.append(Playlist(id: UUID(), name: name, createdAt: Date()))
        save()
    }

    func deletePlaylist(_ playlist: Playlist) {
        let folder = folder(for: playlist)

        if FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.removeItem(at: folder)
        }

        playlists.removeAll { $0.id == playlist.id }
        items.removeAll { $0.playlistID == playlist.id }
        save()
    }

    func clearPlaylist(_ playlist: Playlist) {
        let playlistFolder = folder(for: playlist)
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: playlistFolder,
            includingPropertiesForKeys: nil,
            options: []
        )) ?? []

        for file in contents where isSupportedMedia(file) {
            try? FileManager.default.removeItem(at: file)
        }

        items.removeAll { $0.playlistID == playlist.id }
        save()
    }

    func deleteItem(_ item: MediaItem) throws {
        let fileURL = absoluteURL(for: item)

        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }

        items.removeAll { $0.id == item.id }
        save()
    }

    func toggleFavorite(_ item: MediaItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].isFavorite.toggle()
        save()
    }

    func addBookmark(to item: MediaItem, time: TimeInterval, label: String) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }

        items[index].bookmarks.append(
            MediaBookmark(id: UUID(), time: time, label: label, createdAt: Date())
        )

        save()
    }

    func removeBookmark(_ bookmark: MediaBookmark, from item: MediaItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].bookmarks.removeAll { $0.id == bookmark.id }
        save()
    }

    func importFile(at source: URL, into playlist: Playlist) async throws {
        let accessing = source.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                source.stopAccessingSecurityScopedResource()
            }
        }

        let playlistFolder = folder(for: playlist)
        try FileManager.default.createDirectory(at: playlistFolder, withIntermediateDirectories: true)

        let destination = uniqueDestination(
            named: source.lastPathComponent,
            in: playlistFolder
        )

        try FileManager.default.copyItem(at: source, to: destination)

        let attributes = try FileManager.default.attributesOfItem(atPath: destination.path)
        let asset = AVURLAsset(url: destination)
        let duration = try? await asset.load(.duration).seconds

        let item = MediaItem(
            id: UUID(),
            title: source.deletingPathExtension().lastPathComponent,
            relativePath: relativePath(of: destination),
            playlistID: playlist.id,
            addedAt: Date(),
            fileSize: (attributes[.size] as? NSNumber)?.int64Value ?? 0,
            modificationDate: attributes[.modificationDate] as? Date,
            duration: duration?.isFinite == true ? duration : nil
        )

        items.append(item)
        save()
    }

    func registerDownloadedFile(
        at fileURL: URL,
        title: String,
        playlist: Playlist
    ) throws -> URL {
        let playlistFolder = folder(for: playlist)
        try FileManager.default.createDirectory(at: playlistFolder, withIntermediateDirectories: true)

        let destination: URL

        if fileURL.deletingLastPathComponent() == playlistFolder {
            destination = fileURL
        } else {
            destination = uniqueDestination(
                named: "\(title).\(fileURL.pathExtension)",
                in: playlistFolder
            )

            try FileManager.default.moveItem(at: fileURL, to: destination)
        }

        let attributes = try FileManager.default.attributesOfItem(atPath: destination.path)

        let item = MediaItem(
            id: UUID(),
            title: title,
            relativePath: relativePath(of: destination),
            playlistID: playlist.id,
            addedAt: Date(),
            fileSize: (attributes[.size] as? NSNumber)?.int64Value ?? 0,
            modificationDate: attributes[.modificationDate] as? Date
        )

        items.append(item)
        save()

        return destination
    }

    func scan() {
        var changed = false
        var foundItems: [MediaItem] = []
        var foundPlaylists = playlists

        let existingByPath = Dictionary(
            uniqueKeysWithValues: items.map { ($0.relativePath, $0) }
        )

        for playlist in playlists {
            let playlistFolder = folder(for: playlist)
            let contents = (try? FileManager.default.contentsOfDirectory(
                at: playlistFolder,
                includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            )) ?? []

            for file in contents where isSupportedMedia(file) {
                let relative = relativePath(of: file)

                if let existing = existingByPath[relative] {
                    foundItems.append(existing)
                } else {
                    changed = true

                    let values = try? file.resourceValues(
                        forKeys: [.fileSizeKey, .contentModificationDateKey]
                    )

                    foundItems.append(
                        MediaItem(
                            id: UUID(),
                            title: file.deletingPathExtension().lastPathComponent,
                            relativePath: relative,
                            playlistID: playlist.id,
                            addedAt: Date(),
                            fileSize: Int64(values?.fileSize ?? 0),
                            modificationDate: values?.contentModificationDate
                        )
                    )
                }
            }
        }

        let removedItems = items.filter { item in
            !foundItems.contains { $0.id == item.id }
        }

        if !removedItems.isEmpty {
            changed = true
        }

        let removedPlaylists = playlists.filter { playlist in
            playlist.name != "Downloads" &&
            !FileManager.default.fileExists(atPath: folder(for: playlist).path)
        }

        if !removedPlaylists.isEmpty {
            changed = true
            foundPlaylists.removeAll { playlist in
                removedPlaylists.contains { $0.id == playlist.id }
            }
        }

        items = foundItems
        playlists = foundPlaylists

        if changed {
            save()
        }
    }

    private func folder(for playlist: Playlist) -> URL {
        root.appendingPathComponent(playlist.name, isDirectory: true)
    }

    private func relativePath(of url: URL) -> String {
        url.path.replacingOccurrences(of: root.path + "/", with: "")
    }

    private func isSupportedMedia(_ url: URL) -> Bool {
        [
            "mp4", "m4v", "mov", "m4a", "mp3", "aac", "wav",
            "webm", "mkv", "flac", "ogg", "opus"
        ]
        .contains(url.pathExtension.lowercased())
    }

    private func sanitizedFileName(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|")
        let cleaned = name
            .components(separatedBy: invalid)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return cleaned.isEmpty ? "media" : String(cleaned.prefix(120))
    }

    private func uniqueDestination(
        named fileName: String,
        in folder: URL
    ) -> URL {
        let base = sanitizedFileName(fileName)
        let ext = (fileName as NSString).pathExtension
        let nameWithoutExt = ext.isEmpty ? base : (base as NSString).deletingPathExtension

        var destination = folder.appendingPathComponent(fileName)
        var count = 1

        while FileManager.default.fileExists(atPath: destination.path) {
            let newName = ext.isEmpty
                ? "\(nameWithoutExt) (\(count))"
                : "\(nameWithoutExt) (\(count)).\(ext)"

            destination = folder.appendingPathComponent(newName)
            count += 1
        }

        return destination
    }

    private func load() {
        if let data = try? Data(contentsOf: playlistsURL),
           let decoded = try? decoder.decode([Playlist].self, from: data) {
            playlists = decoded
        }

        if let data = try? Data(contentsOf: itemsURL),
           let decoded = try? decoder.decode([MediaItem].self, from: data) {
            items = decoded
        }
    }

    private func save() {
        if let data = try? encoder.encode(playlists) {
            try? data.write(to: playlistsURL, options: .atomic)
        }

        if let data = try? encoder.encode(items) {
            try? data.write(to: itemsURL, options: .atomic)
        }
    }
}
