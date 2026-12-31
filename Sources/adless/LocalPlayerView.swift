import SwiftUI
import AVFoundation
import AVKit

@MainActor
final class LocalPlayerViewModel: ObservableObject {
    @Published var player = AVPlayer()
    @Published var currentItem: MediaItem?
    @Published var queue: [MediaItem] = []
    @Published var currentIndex = 0
    @Published var repeatMode: RepeatMode = .off
    @Published var textDisplayEnabled = true
    @Published var playbackError: String?
    @Published var isReady = false
    @Published var embeddedLyrics: String?
    @Published var lyricLines: [LRCLine] = []
    @Published var activeLyricIndex: Int?
    @Published var currentTime: TimeInterval = 0
    @Published var duration: TimeInterval = 0

    @Published var subtitleOptions: [AVMediaSelectionOption] = []
    @Published var selectedSubtitle: AVMediaSelectionOption?

    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?

    func play(
        _ items: [MediaItem],
        startingAt index: Int,
        library: MediaLibraryStore
    ) {
        guard items.indices.contains(index) else { return }

        queue = items
        currentIndex = index
        currentItem = items[index]
        isReady = false
        playbackError = nil
        subtitleOptions = []
        selectedSubtitle = nil
        embeddedLyrics = nil
        lyricLines = []
        activeLyricIndex = nil

        let url = library.absoluteURL(for: items[index])
        let asset = AVURLAsset(url: url)
        let playerItem = AVPlayerItem(asset: asset)

        player.replaceCurrentItem(with: playerItem)

        observeStatus(for: playerItem)
        observePlayback()
        observeEnd(library: library)

        Task {
            await prepare(item: playerItem, url: url)
        }

        player.play()
    }

    private func prepare(item: AVPlayerItem, url: URL) async {
        do {
            let asset = item.asset

            let mediaDuration = try await asset.load(.duration)

            guard mediaDuration.seconds.isFinite, mediaDuration.seconds > 0 else {
                throw PlayerError.unplayable
            }

            let tracks = try await asset.loadTracks(withMediaType: .video)
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)

            if tracks.isEmpty && audioTracks.isEmpty {
                throw PlayerError.unplayable
            }

            if let group = try? await asset.loadMediaSelectionGroup(for: .legible) {
                subtitleOptions = group.options
            }

            let metadata = try await asset.load(.metadata)

            if let lyricsMetadata = metadata.first(
                where: { $0.identifier == .iTunesMetadataLyrics }
            ) {
                embeddedLyrics = try? await lyricsMetadata.load(.stringValue)
            }

            let sidecar = findSidecar(for: url)

            lyricLines = sidecar?.pathExtension.lowercased() == "lrc"
                ? LRCParser.parse(url: sidecar!)
                : []

            if textDisplayEnabled {
                await selectFirstAvailableSubtitle()
            }

            duration = mediaDuration.seconds
            isReady = true
        } catch {
            playbackError = friendlyError(error)
            player.pause()
        }
    }

    private func observeStatus(for item: AVPlayerItem) {
        statusObservation?.invalidate()
        statusObservation = nil

        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self else { return }

                switch item.status {
                case .failed:
                    self.playbackError = item.error?.localizedDescription
                        ?? "This file could not be played."
                    self.isReady = false

                case .readyToPlay:
                    if self.playbackError == nil {
                        self.isReady = true
                    }

                case .unknown:
                    break

                @unknown default:
                    break
                }
            }
        }
    }

    func selectSubtitle(_ option: AVMediaSelectionOption?) async {
        selectedSubtitle = option

        guard let item = player.currentItem else { return }

        let group = try? await item.asset.loadMediaSelectionGroup(for: .legible)

        if let group {
            item.select(option, in: group)
        }
    }

    func selectFirstAvailableSubtitle() async {
        guard textDisplayEnabled, !subtitleOptions.isEmpty else {
            await selectSubtitle(nil)
            return
        }

        await selectSubtitle(subtitleOptions.first)
    }

    func applyTextDisplay() async {
        guard textDisplayEnabled else {
            await selectSubtitle(nil)
            embeddedLyrics = nil
            lyricLines = []
            activeLyricIndex = nil
            return
        }

        if selectedSubtitle == nil {
            await selectFirstAvailableSubtitle()
        }
    }

    private func findSidecar(for mediaURL: URL) -> URL? {
        let lyricsFolder = mediaURL.deletingLastPathComponent()
            .appendingPathComponent(".lyrics", isDirectory: true)

        let base = mediaURL.deletingPathExtension().lastPathComponent

        for ext in ["lrc", "txt", "srt", "vtt"] {
            let candidate = lyricsFolder.appendingPathComponent("\(base).\(ext)")

            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }

        return nil
    }

    private func observePlayback() {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }

                self.currentTime = time.seconds
                self.duration = self.player.currentItem?.duration.seconds ?? 0
                self.updateActiveLyric()
            }
        }
    }

    private func updateActiveLyric() {
        guard !lyricLines.isEmpty else { return }
        activeLyricIndex = lyricLines.lastIndex { $0.time <= currentTime }
    }

    private func observeEnd(library: MediaLibraryStore) {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }

                switch self.repeatMode {
                case .repeatOne:
                    self.player.seek(to: .zero)
                    self.player.play()

                case .repeatPlaylist:
                    self.playNext(library: library, wrap: true)

                case .off:
                    if self.currentIndex < self.queue.count - 1 {
                        self.playNext(library: library, wrap: false)
                    }
                }
            }
        }
    }

    func playNext(library: MediaLibraryStore, wrap: Bool) {
        var next = currentIndex + 1

        if next >= queue.count {
            guard wrap else { return }
            next = 0
        }

        play(queue, startingAt: next, library: library)
    }

    func playPrevious(library: MediaLibraryStore) {
        play(queue, startingAt: max(currentIndex - 1, 0), library: library)
    }

    func togglePlayPause() {
        if player.timeControlStatus == .playing {
            player.pause()
        } else {
            player.play()
        }
    }

    private func friendlyError(_ error: Error) -> String {
        if let playerError = error as? PlayerError {
            return playerError.localizedDescription
        }

        return error.localizedDescription
    }
}

enum PlayerError: LocalizedError {
    case unplayable

    var errorDescription: String? {
        switch self {
        case .unplayable:
            return "This file is damaged, unsupported, or has no playable media."
        }
    }
}

struct LRCLine: Identifiable {
    let id = UUID()
    let time: TimeInterval
    let text: String
}

enum LRCParser {
    static func parse(url: URL) -> [LRCLine] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            return []
        }

        var lines: [LRCLine] = []
        let pattern = #"\[(\d+):(\d+(?:\.\d+)?)\](.*)"#
        let regex = try? NSRegularExpression(pattern: pattern)

        for raw in text.components(separatedBy: .newlines) {
            guard let regex,
                  let match = regex.firstMatch(
                    in: raw,
                    range: NSRange(raw.startIndex..., in: raw)
                  ),
                  let minutesRange = Range(match.range(at: 1), in: raw),
                  let secondsRange = Range(match.range(at: 2), in: raw),
                  let textRange = Range(match.range(at: 3), in: raw),
                  let minutes = Double(raw[minutesRange]),
                  let seconds = Double(raw[secondsRange])
            else { continue }

            lines.append(
                LRCLine(
                    time: minutes * 60 + seconds,
                    text: String(raw[textRange]).trimmingCharacters(in: .whitespaces)
                )
            )
        }

        return lines.sorted { $0.time < $1.time }
    }
}

struct LocalPlayerView: View {
    @EnvironmentObject var library: MediaLibraryStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel = LocalPlayerViewModel()

    let items: [MediaItem]
    let startIndex: Int

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let error = viewModel.playbackError {
                    errorView(error)
                } else if let item = viewModel.currentItem {
                    playerContent(for: item)
                } else {
                    ContentUnavailableView(
                        "No media selected",
                        systemImage: "play.slash",
                        description: Text("Choose a file from a playlist.")
                    )
                }
            }
            .padding()
            .navigationTitle("Now Playing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        viewModel.player.pause()
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.headline)
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        viewModel.player.pause()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.headline)
                    }
                }
            }
        }
        .background(Color.black)
        .onAppear {
            viewModel.play(items, startingAt: startIndex, library: library)
        }
        .onDisappear {
            viewModel.player.pause()
        }
    }

    @ViewBuilder
    private func playerContent(for item: MediaItem) -> some View {
        VStack(spacing: 16) {
            VideoPlayer(player: viewModel.player)
                .frame(maxHeight: 340)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay {
                    if !viewModel.isReady {
                        ProgressView()
                            .padding()
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                    }
                }

            VStack(spacing: 6) {
                Text(item.title)
                    .font(.headline)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)

                Text(timeLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            subtitlePicker

            if viewModel.textDisplayEnabled {
                textPanel
            }

            controls
        }
    }

    private func errorView(_ error: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(.yellow)

            Text("Cannot play this file")
                .font(.headline)

            Text(viewModel.playbackError ?? "Unknown playback error.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button {
                if viewModel.currentIndex + 1 < viewModel.queue.count {
                    viewModel.playNext(library: library, wrap: false)
                } else {
                    dismiss()
                }
            } label: {
                Label(
                    viewModel.currentIndex + 1 < viewModel.queue.count
                    ? "Play next"
                    : "Close",
                    systemImage: viewModel.currentIndex + 1 < viewModel.queue.count
                    ? "forward.end.fill"
                    : "xmark"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }

    private var timeLabel: String {
        "\(formatTime(viewModel.currentTime)) / \(formatTime(viewModel.duration))"
    }

    private func formatTime(_ time: TimeInterval) -> String {
        guard time.isFinite, time >= 0 else { return "0:00" }

        let minutes = Int(time) / 60
        let seconds = Int(time) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    private var subtitlePicker: some View {
        HStack {
            Toggle("CC / Lyrics", isOn: $viewModel.textDisplayEnabled)
                .onChange(of: viewModel.textDisplayEnabled) { _, _ in
                    Task {
                        await viewModel.applyTextDisplay()
                    }
                }

            Spacer()

            Menu {
                Button("No subtitles") {
                    Task {
                        await viewModel.selectSubtitle(nil)
                    }
                }

                ForEach(viewModel.subtitleOptions, id: \.self) { option in
                    Button(option.displayName) {
                        Task {
                            await viewModel.selectSubtitle(option)
                        }
                    }
                }
            } label: {
                Label("Subtitles", systemImage: "captions.bubble.fill")
            }
            .disabled(viewModel.subtitleOptions.isEmpty)
        }
        .font(.subheadline.weight(.semibold))
    }

    @ViewBuilder
    private var textPanel: some View {
        if !viewModel.lyricLines.isEmpty {
            lyricsView
        } else if let lyrics = viewModel.embeddedLyrics {
            ScrollView {
                Text(lyrics)
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .frame(maxHeight: 180)
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }

    private var lyricsView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(
                        Array(viewModel.lyricLines.enumerated()),
                        id: \.element.id
                    ) { index, line in
                        Text(line.text)
                            .font(
                                viewModel.activeLyricIndex == index
                                ? .headline
                                : .body
                            )
                            .foregroundStyle(
                                viewModel.activeLyricIndex == index
                                ? Color.primary
                                : Color.secondary
                            )
                            .multilineTextAlignment(.center)
                            .id(index)
                    }
                }
                .padding()
            }
            .frame(maxHeight: 220)
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .onChange(of: viewModel.activeLyricIndex) { _, newValue in
                if let newValue {
                    proxy.scrollTo(newValue, anchor: .center)
                }
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 16) {
            Slider(
                value: Binding(
                    get: { viewModel.currentTime },
                    set: { value in
                        viewModel.player.seek(
                            to: CMTime(seconds: value, preferredTimescale: 600)
                        )
                    }
                ),
                in: 0...max(viewModel.duration, 0.1)
            )

            HStack(spacing: 28) {
                Button {
                    viewModel.playPrevious(library: library)
                } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.title2)
                }

                Button {
                    viewModel.togglePlayPause()
                } label: {
                    Image(
                        systemName: viewModel.player.timeControlStatus == .playing
                        ? "pause.circle.fill"
                        : "play.circle.fill"
                    )
                    .font(.system(size: 48))
                }

                Button {
                    viewModel.playNext(library: library, wrap: false)
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.title2)
                }
            }

            HStack {
                Button {
                    switch viewModel.repeatMode {
                    case .off:
                        viewModel.repeatMode = .repeatOne
                    case .repeatOne:
                        viewModel.repeatMode = .repeatPlaylist
                    case .repeatPlaylist:
                        viewModel.repeatMode = .off
                    }
                } label: {
                    Label(
                        viewModel.repeatMode.title,
                        systemImage: viewModel.repeatMode.icon
                    )
                    .foregroundStyle(
                        viewModel.repeatMode == .off
                        ? Color.secondary
                        : Color.accentColor
                    )
                }

                Spacer()

                Button {
                    guard let item = viewModel.currentItem else { return }

                    library.addBookmark(
                        to: item,
                        time: viewModel.currentTime,
                        label: "Bookmark"
                    )
                } label: {
                    Label("Bookmark", systemImage: "bookmark.fill")
                }
            }
            .font(.subheadline.weight(.semibold))
        }
    }
}
