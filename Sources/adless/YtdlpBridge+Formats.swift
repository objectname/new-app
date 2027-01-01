import Foundation
import YTDLP

extension YtdlpBridge {
    struct Fmt {
        let id: String
        let url: URL
        let ext: String
        let height: Int?
        let abr: Double?
        let vcodec: String
        let acodec: String
        let language: String?
        let note: String
        let isDefaultAudio: Bool
        let headers: [String: String]
        var mimeType: String { (vcodec == "none" ? "audio/" : "video/") + ext }
        var hasVideo: Bool { vcodec != "none" }
        var hasAudio: Bool { acodec != "none" }
    }

    static func watchURL(_ id: String) -> String { "https://www.youtube.com/watch?v=\(id)" }

    static func formats(id: String) async throws -> [Fmt] {
        let obj = try await Task.detached { try info(url: watchURL(id)) }.value
        let raw = obj["formats"] as? [[String: Any]] ?? []
        return raw.compactMap { f in
            guard let us = f["url"] as? String, !us.contains(".m3u8"), let url = URL(string: us) else { return nil }
            let proto = f["protocol"] as? String ?? "https"
            guard proto.hasPrefix("http") else { return nil }
            let hdrs = (f["http_headers"] as? [String: Any])?.compactMapValues { $0 as? String } ?? [:]
            return Fmt(
                id: f["format_id"] as? String ?? "",
                url: url,
                ext: f["ext"] as? String ?? "mp4",
                height: f["height"] as? Int,
                abr: (f["abr"] as? Double) ?? (f["abr"] as? Int).map(Double.init),
                vcodec: f["vcodec"] as? String ?? "none",
                acodec: f["acodec"] as? String ?? "none",
                language: f["language"] as? String,
                note: (f["format_note"] as? String ?? "").lowercased(),
                isDefaultAudio: (f["audio_is_default"] as? Bool) ?? false,
                headers: hdrs)
        }
    }

    static func pickAudio(_ formats: [Fmt], kbps: Int?, locale: String?, m4aOnly: Bool = false) -> Fmt? {
        var c = formats.filter { $0.hasAudio && !$0.hasVideo }
        if m4aOnly { c = c.filter { $0.ext == "m4a" } }
        guard !c.isEmpty else { return nil }
        func score(_ f: Fmt) -> Double {
            var s = 0.0
            if f.note.contains("original") { s += 1000 }
            if let l = locale?.lowercased(), !l.isEmpty, let fl = f.language?.lowercased(),
               fl == l || fl.hasPrefix(l) || l.hasPrefix(fl) { s += 500 }
            if f.isDefaultAudio { s += 100 }
            if f.ext == "m4a" { s += 10 }
            if let k = kbps, let a = f.abr { s -= abs(a - Double(k)) / 10 } else { s += (f.abr ?? 0) / 100 }
            return s
        }
        return c.max { score($0) < score($1) }
    }

    static func pickVideo(_ formats: [Fmt], height: Int?, preferAV1: Bool) -> Fmt? {
        let c = formats.filter { $0.hasVideo && !$0.hasAudio && $0.ext == "mp4" }
        guard !c.isEmpty else { return nil }
        let target = height ?? Int.max
        let within = c.filter { ($0.height ?? 0) <= target }
        let pool = within.isEmpty ? c : within
        let best = pool.compactMap(\.height).max() ?? 0
        let top = pool.filter { ($0.height ?? 0) == best }
        let av1 = top.first { $0.vcodec.hasPrefix("av01") }
        let avc = top.first { $0.vcodec.hasPrefix("avc1") }
        return (preferAV1 ? (av1 ?? avc) : (avc ?? av1)) ?? top.first
    }

    static func captions(id: String, language: String, into dir: URL) async throws -> URL {
        let args = ["--skip-download", "--no-playlist", "--write-subs", "--write-auto-subs",
                    "--sub-langs", language, "--sub-format", "vtt/srt/best",
                    "-o", dir.path + "/%(id)s.%(ext)s"] + extractorArgs + [watchURL(id)]
        let out = try await Task.detached { try YTDLP.shared.run(args) }.value
        guard out.code == 0 else { throw Failure(message: out.errorMessage ?? "yt-dlp caption fetch failed") }
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        guard let f = files.first(where: { $0.lastPathComponent.hasPrefix(id) && ["vtt", "srt"].contains($0.pathExtension) })
        else { throw Failure(message: "No captions available for this video.") }
        return f
    }
}
