import Foundation
import AVFoundation
import YouTubeKit

enum DownloadKind: String, CaseIterable, Identifiable {
    case audio
    case video

    var id: String { rawValue }
    var title: String { self == .audio ? "Audio (M4A)" : "Video (MP4)" }
}

enum ServiceError: LocalizedError {
    case badLink
    case noStream
    case noTracks
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .badLink:
            return "That doesn't look like a YouTube link."
        case .noStream:
            return "NO_STREAM_MARKER: the noStream branch was reached."
        case .noTracks:
            return "NO_TRACKS_DIAGNOSTIC: YouTubeKit returned 0 formats."
        case .failed(let message):
            return message
        }
    }
}

struct SubtitleChoice: Identifiable, Hashable {
    let id: String
    let languageCode: String
    let languageName: String
    let isTranslated: Bool
}

struct AudioChoice: Identifiable, Hashable {
    let id: String
    let displayName: String
    let isDefault: Bool
    let isAutoDubbed: Bool
    let highestKbps: Int
}

struct MediaOptions {
    let id: String
    let title: String
    let heights: [Int]
    let audioKbps: [Int]
    let subtitleLanguages: [SubtitleChoice]
    let audioLanguages: [AudioChoice]
}

@MainActor
final class DownloadService: ObservableObject {
    weak var library: MediaLibraryStore?

    @Published var isBusy = false
    @Published var status = ""
    @Published var errorText: String?
    @Published var savedFile: URL?
    @Published var progress: Double = 0
    @Published var results: [SearchResult] = []
    @Published var options: MediaOptions?

    @Published var requestedSubtitleLanguage: String?
    @Published var requestedAudioTrackLanguage: String?

    private var loadedResponse: VideoInfosWithDownloadFormatsResponse?

    func resolve(_ input: String) async {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        errorText = nil
        savedFile = nil
        progress = 0
        options = nil
        isBusy = true
        defer { isBusy = false }

        do {
            if let id = Self.videoID(from: text) {
                try await prepare(id: id)
            } else if SpotifyResolver.isSpotify(text) {
                results = []
                status = "Reading Spotify page..."

                guard let query = await SpotifyResolver.query(from: text) else {
                    throw ServiceError.failed(
                        "Only Spotify track links work, not playlists or albums."
                    )
                }

                status = "Searching: " + query
                results = try await YouTubeSearch.search(query)
                status = results.isEmpty ? "No results" : ""
            } else {
                results = []
                status = "Searching..."
                results = try await YouTubeSearch.search(text)
                status = results.isEmpty ? "No results" : ""
            }
        } catch {
            errorText = error.localizedDescription
            status = ""
        }
    }

    private func prepare(id: String) async throws {
        status = "Reading available tracks..."

        let model = YouTubeModel()
        let response = try await VideoInfosWithDownloadFormatsResponse.sendThrowingRequest(
            youtubeModel: model,
            data: [.query: id]
        )

        loadedResponse = response

        let videoFormats = response.downloadFormats.compactMap {
            $0 as? VideoDownloadFormat
        }

        let audioFormats = response.downloadFormats.compactMap {
            $0 as? AudioOnlyFormat
        }

        let heights = Array(
            Set(videoFormats.compactMap { $0.height })
        ).sorted()

        let audioKbps = Array(
            Set(
                audioFormats.compactMap {
                    $0.averageBitrate.map { $0 / 1000 }
                }
            )
        ).sorted()

        var audioByLocale: [String: AudioOnlyFormat] = [:]

        for format in audioFormats {
            let locale = format.formatLocaleInfos?.localeId ?? "original"
            let existing = audioByLocale[locale]

            if existing == nil || (format.averageBitrate ?? 0) > (existing?.averageBitrate ?? 0) {
                audioByLocale[locale] = format
            }
        }

        var audioChoices: [AudioChoice] = []

        for (locale, format) in audioByLocale {
            let isOriginal = format.formatLocaleInfos == nil
            let name = isOriginal
                ? "Original audio"
                : (format.formatLocaleInfos?.displayName ?? locale)

            audioChoices.append(
                AudioChoice(
                    id: locale,
                    displayName: name,
                    isDefault: format.formatLocaleInfos?.isDefaultAudioFormat ?? isOriginal,
                    isAutoDubbed: format.formatLocaleInfos?.isAutoDubbed ?? false,
                    highestKbps: (format.averageBitrate ?? 0) / 1000
                )
            )
        }

        audioChoices.sort {
            if $0.isDefault != $1.isDefault {
                return $0.isDefault
            }

            return $0.displayName < $1.displayName
        }

        var subtitleChoices: [SubtitleChoice] = []
        var seenSubtitleIDs: Set<String> = []

        print("YOUTUBEKIT_CAPTION_COUNT: \(response.videoInfos.captions.count)")
        print("YOUTUBEKIT_VIDEO_TITLE: \(response.videoInfos.title ?? "nil")")
        print("YOUTUBEKIT_FORMAT_COUNT: \(response.downloadFormats.count)")

        for caption in response.videoInfos.captions {
            print(
                "YOUTUBEKIT_CAPTION: code=\(caption.languageCode) "
                + "name=\(caption.languageName) "
                + "translated=\(caption.isTranslated) "
                + "url=\(caption.url.absoluteString.prefix(120))"
            )
            let id = caption.languageCode + (caption.isTranslated ? "-translated" : "")

            guard seenSubtitleIDs.insert(id).inserted else {
                continue
            }

            subtitleChoices.append(
                SubtitleChoice(
                    id: id,
                    languageCode: caption.languageCode,
                    languageName: caption.languageName,
                    isTranslated: caption.isTranslated
                )
            )
        }

        guard !videoFormats.isEmpty || !audioFormats.isEmpty else {
            throw ServiceError.failed(
                "YouTubeKit returned 0 formats. "
                + "Captions: \(response.videoInfos.captions.count). "
                + "Title: \(response.videoInfos.title ?? "none"). "
                + "Video ID: \(response.videoInfos.videoId ?? "none")."
            )
        }

        let title: String

        if let responseTitle = response.videoInfos.title {
            title = responseTitle
        } else {
            title = await fetchTitle(id)
        }

        options = MediaOptions(
            id: id,
            title: title,
            heights: heights,
            audioKbps: audioKbps,
            subtitleLanguages: subtitleChoices,
            audioLanguages: audioChoices
        )

        let videoWithURL = videoFormats.filter { $0.url != nil }.count
        let audioWithURL = audioFormats.filter { $0.url != nil }.count

        var diagnostic =
            "URL DIAG total=\(response.downloadFormats.count) "
            + "video=\(videoFormats.count)/\(videoWithURL) "
            + "audio=\(audioFormats.count)/\(audioWithURL)"

        for (index, format) in response.downloadFormats.prefix(12).enumerated() {
            diagnostic += " | F\(index):"
            diagnostic += format.mimeType?.lowercased().contains("mp4") == true ? "MP4" : "WEBM"
            diagnostic += format.url == nil ? ":NIL" : ":URL"
        }

        diagnostic += " | HLS:" + (response.videoInfos.streamingURL == nil ? "NIL" : "YES")
        diagnostic += " | EXP:" + (response.videoInfos.videoURLsExpireAt == nil ? "NIL" : "YES")

        status = diagnostic
    }

    func download(
        kind: DownloadKind,
        height: Int?,
        kbps: Int?,
        subtitleLanguage: String? = nil,
        audioTrackLanguage: String? = nil
    ) async {
        guard let options else { return }

        requestedSubtitleLanguage = subtitleLanguage
        requestedAudioTrackLanguage = audioTrackLanguage

        errorText = nil
        savedFile = nil
        progress = 0
        isBusy = true
        defer { isBusy = false }

        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: work) }

        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            guard let response = loadedResponse else { throw ServiceError.noTracks }

            let videoFormats = response.downloadFormats.compactMap { $0 as? VideoDownloadFormat }
            let audioFormats = response.downloadFormats.compactMap { $0 as? AudioOnlyFormat }

            let selectedAudio = selectAudio(
                from: audioFormats,
                requestedLocale: audioTrackLanguage,
                requestedKbps: kbps
            )

            switch kind {
            case .audio:
                var audioURL = selectedAudio?.url
                var headers: [String: String] = [:]
                var ext = selectedAudio?.mimeType?.lowercased().contains("webm") == true ? "webm" : "m4a"

                if audioURL == nil {
                    status = "Resolving audio with yt-dlp..."
                    let formats = try await YtdlpBridge.formats(id: options.id)
                    guard let pick = YtdlpBridge.pickAudio(formats, kbps: kbps, locale: audioTrackLanguage) else {
                        throw ServiceError.failed("yt-dlp found no usable audio stream.")
                    }
                    audioURL = pick.url
                    headers = pick.headers
                    ext = pick.ext
                }
                guard let url = audioURL else { throw ServiceError.noStream }

                let file = work.appendingPathComponent("audio.\(ext)")
                try await fetch(url, to: file, label: "Audio", headers: headers)
                savedFile = try finalize(file, title: options.title, ext: ext)

            case .video:
                let targetHeight = height ?? options.heights.last
                let preferAV1 = DeviceInfo.supportsAV1
                    && (UserDefaults.standard.object(forKey: "preferAV1") as? Bool ?? true)

                let sameHeight = videoFormats.filter { $0.height == targetHeight }
                let av1 = sameHeight.filter { $0.codec?.hasPrefix("av01") == true }
                let other = sameHeight.filter { $0.codec?.hasPrefix("av01") != true }
                let attempts = preferAV1 ? av1 + other : other + av1
                let audioIsM4A = selectedAudio?.mimeType?.lowercased().contains("mp4") == true

                var videoURL: URL?
                var audioURL: URL?
                var videoHeaders: [String: String] = [:]
                var audioHeaders: [String: String] = [:]

                if let v = attempts.first(where: { $0.url != nil })?.url,
                   audioIsM4A, let a = selectedAudio?.url {
                    videoURL = v
                    audioURL = a
                } else {
                    status = "Resolving video with yt-dlp..."
                    let formats = try await YtdlpBridge.formats(id: options.id)
                    guard let vp = YtdlpBridge.pickVideo(formats, height: targetHeight, preferAV1: preferAV1),
                          let ap = YtdlpBridge.pickAudio(formats, kbps: kbps, locale: audioTrackLanguage, m4aOnly: true)
                    else {
                        throw ServiceError.failed("yt-dlp found no MP4 video plus M4A audio for \(targetHeight ?? 0)p.")
                    }
                    videoURL = vp.url
                    videoHeaders = vp.headers
                    audioURL = ap.url
                    audioHeaders = ap.headers
                }

                guard let videoURL, let audioURL else { throw ServiceError.noStream }

                let videoFile = work.appendingPathComponent("video.mp4")
                let audioFile = work.appendingPathComponent("audio.m4a")
                let mergedFile = work.appendingPathComponent("merged.mp4")

                try await fetch(videoURL, to: videoFile, label: "Video", headers: videoHeaders)
                try await fetch(audioURL, to: audioFile, label: "Audio", headers: audioHeaders)

                status = "Merging..."
                try await merge(video: videoFile, audio: audioFile, to: mergedFile)

                let heightLabel = targetHeight.map { " [\($0)p]" } ?? ""
                savedFile = try finalize(mergedFile, title: options.title + heightLabel, ext: "mp4")

                if let subtitleID = subtitleLanguage, subtitleID != "none" {
                    try await saveSelectedSubtitle(subtitleID: subtitleID, videoDestination: savedFile)
                }
            }

            status = "Saved: " + (savedFile?.lastPathComponent ?? "")
        } catch {
            errorText = error.localizedDescription
            status = ""
        }
    }

    /// Runs only when the user taps the CC & lyrics button.
    func fetchCaptionsWithYtdlp(language: String?) async {
        guard let options else { return }
        errorText = nil
        isBusy = true
        defer { isBusy = false }
        status = "Fetching captions with yt-dlp..."

        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: work) }

        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

            var code = (language ?? "auto").replacingOccurrences(of: "-translated", with: "")
            if code == "auto" { code = "en.*" }

            let file = try await YtdlpBridge.captions(id: options.id, language: code, into: work)

            let folder = (library?.downloadsFolder() ?? Self.downloadsDirectory())
                .appendingPathComponent(".lyrics", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

            let cleaned = options.title
                .components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|"))
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let base = cleaned.isEmpty ? "captions" : String(cleaned.prefix(120))
            let destination = folder.appendingPathComponent(base + "." + file.pathExtension.lowercased())

            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: file, to: destination)
            status = "Saved captions: " + destination.lastPathComponent
        } catch {
            errorText = error.localizedDescription
            status = ""
        }
    }

    private func selectAudio(
        from formats: [AudioOnlyFormat],
        requestedLocale: String?,
        requestedKbps: Int?
    ) -> AudioOnlyFormat? {
        guard !formats.isEmpty else {
            return nil
        }

        var candidates = formats

        if let locale = requestedLocale, locale != "auto" {
            let matching = formats.filter {
                ($0.formatLocaleInfos?.localeId ?? "original") == locale
            }

            if !matching.isEmpty {
                candidates = matching
            }
        }

        if let wanted = requestedKbps {
            let matching = candidates.filter {
                ($0.averageBitrate ?? 0) / 1000 == wanted
            }

            if !matching.isEmpty {
                candidates = matching
            }
        }

        return candidates.max {
            ($0.averageBitrate ?? 0) < ($1.averageBitrate ?? 0)
        }
    }

    private func saveSelectedSubtitle(
        subtitleID: String,
        videoDestination: URL?
    ) async throws {
        guard let response = loadedResponse,
              let videoDestination
        else {
            return
        }

        guard let caption = response.videoInfos.captions.first(where: {
            $0.languageCode + ($0.isTranslated ? "-translated" : "") == subtitleID
        }) else {
            return
        }

        let model = YouTubeModel()
        let captions = try await VideoCaptionsResponse.sendThrowingRequest(
            youtubeModel: model,
            data: [.customURL: caption.url.absoluteString]
        )

        let subtitleText = captions.getFormattedString(withFormat: .srt)
        let mediaFolder = videoDestination.deletingLastPathComponent()
        let lyricsFolder = mediaFolder.appendingPathComponent(
            ".lyrics",
            isDirectory: true
        )

        try FileManager.default.createDirectory(
            at: lyricsFolder,
            withIntermediateDirectories: true
        )

        let base = videoDestination.deletingPathExtension().lastPathComponent
        let subtitleURL = lyricsFolder.appendingPathComponent("\(base).srt")

        try subtitleText.write(
            to: subtitleURL,
            atomically: true,
            encoding: .utf8
        )
    }

    private func fetch(
        _ url: URL,
        to file: URL,
        label: String,
        headers: [String: String] = [:]
    ) async throws {
        FileManager.default.createFile(atPath: file.path, contents: nil)

        let handle = try FileHandle(forWritingTo: file)
        defer {
            try? handle.close()
        }

        let chunk = 8_000_000
        var offset = 0
        var total = Int.max
        progress = 0

        while offset < total {
            var request = URLRequest(url: url)
            for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
            request.setValue(
                "bytes=\(offset)-\(offset + chunk - 1)",
                forHTTPHeaderField: "Range"
            )

            let (data, response) = try await URLSession.shared.data(for: request)

            guard let http = response as? HTTPURLResponse,
                  http.statusCode == 206 || http.statusCode == 200
            else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                throw ServiceError.failed(
                    "YouTube refused the download (HTTP \(code))."
                )
            }

            if http.statusCode == 200 {
                try handle.write(contentsOf: data)
                progress = 1
                break
            }

            if let range = http.value(forHTTPHeaderField: "Content-Range"),
               let slash = range.lastIndex(of: "/"),
               let size = Int(range[range.index(after: slash)...]) {
                total = size
            } else {
                total = offset + data.count
            }

            try handle.write(contentsOf: data)
            offset += data.count
            progress = Double(offset) / Double(max(total, 1))
            status = "\(label): \(Int((progress * 100).rounded()))%"

            if data.isEmpty {
                break
            }
        }
    }

    private func merge(
        video: URL,
        audio: URL,
        to destination: URL
    ) async throws {
        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: video)
        let audioAsset = AVURLAsset(url: audio)

        let videoTracks = try await videoAsset.loadTracks(withMediaType: .video)
        let audioTracks = try await audioAsset.loadTracks(withMediaType: .audio)

        guard let videoSource = videoTracks.first,
              let audioSource = audioTracks.first
        else {
            throw ServiceError.failed("Could not read the downloaded streams.")
        }

        let videoDuration = try await videoAsset.load(.duration)
        let audioDuration = try await audioAsset.load(.duration)

        let range = CMTimeRange(
            start: .zero,
            duration: CMTimeMinimum(videoDuration, audioDuration)
        )

        if let track = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) {
            try track.insertTimeRange(range, of: videoSource, at: .zero)
        }

        if let track = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) {
            try track.insertTimeRange(range, of: audioSource, at: .zero)
        }

        guard let export = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetPassthrough
        ) else {
            throw ServiceError.failed("Could not start the merge.")
        }

        export.outputURL = destination
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = true

        try? FileManager.default.removeItem(at: destination)

        await withCheckedContinuation { continuation in
            export.exportAsynchronously {
                continuation.resume()
            }
        }

        guard export.status == .completed else {
            throw ServiceError.failed(
                export.error?.localizedDescription ?? "Merging failed."
            )
        }

        let outputAsset = AVURLAsset(url: destination)
        let outputVideoTracks = try await outputAsset.loadTracks(withMediaType: .video)
        let outputDuration = try await outputAsset.load(.duration)

        guard !outputVideoTracks.isEmpty, outputDuration.seconds > 0 else {
            throw ServiceError.failed("The merged MP4 is not playable.")
        }
    }

    private func finalize(
        _ temporaryFile: URL,
        title: String,
        ext: String
    ) throws -> URL {
        let directory = library?.downloadsFolder() ?? Self.downloadsDirectory()

        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )

        let cleaned = title
            .components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|"))
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let base = cleaned.isEmpty ? "download" : String(cleaned.prefix(120))

        var destination = directory.appendingPathComponent("\(base).\(ext)")
        var count = 1

        while FileManager.default.fileExists(atPath: destination.path) {
            count += 1
            destination = directory.appendingPathComponent("\(base) (\(count)).\(ext)")
        }

        try FileManager.default.moveItem(at: temporaryFile, to: destination)

        if let library {
            let playlist = library.playlists.first { $0.name == "Downloads" }
                ?? Playlist(id: UUID(), name: "Downloads", createdAt: Date())

            destination = try library.registerDownloadedFile(
                at: destination,
                title: title,
                playlist: playlist
            )
        }

        return destination
    }

    private func fetchTitle(_ id: String) async -> String {
        var components = URLComponents(
            string: "https://www.youtube.com/oembed"
        )!

        components.queryItems = [
            URLQueryItem(
                name: "url",
                value: "https://www.youtube.com/watch?v=" + id
            ),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "hl", value: "en"),
            URLQueryItem(name: "gl", value: "US")
        ]

        guard let url = components.url else {
            return "YouTube-" + id
        }

        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(
            "en-US,en;q=0.9",
            forHTTPHeaderField: "Accept-Language"
        )

        if let result = try? await URLSession.shared.data(for: request),
           let object = try? JSONSerialization.jsonObject(with: result.0) as? [String: Any],
           let title = object["title"] as? String,
           !title.isEmpty {
            return title
        }

        return "YouTube-" + id
    }

    static func videoID(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.count == 11,
           !trimmed.contains("/"),
           !trimmed.contains("."),
           !trimmed.contains(" ") {
            return trimmed
        }

        guard let url = URL(string: trimmed),
              let host = url.host?.lowercased(),
              host.contains("youtube.com") ||
              host.contains("youtu.be") ||
              host.contains("youtube-nocookie.com")
        else {
            return nil
        }

        if host.contains("youtu.be") {
            return url.pathComponents.dropFirst().first
        }

        if let items = URLComponents(
            url: url,
            resolvingAgainstBaseURL: false
        )?.queryItems,
           let videoID = items.first(where: { $0.name == "v" })?.value {
            return videoID
        }

        let parts = url.pathComponents

        if let index = parts.firstIndex(where: { $0 == "embed" || $0 == "live" }),
           index + 1 < parts.count {
            return parts[index + 1]
        }

        return nil
    }

    static func downloadsDirectory() -> URL {
        FileManager.default.urls(
            for: .documentDirectory,
            in: .userDomainMask
        )[0]
        .appendingPathComponent("Downloads", isDirectory: true)
    }
}
