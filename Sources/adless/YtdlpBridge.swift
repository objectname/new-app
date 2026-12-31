import Foundation
import YTDLP

/// Thin wrapper around the embedded yt-dlp (ytdlp-apple). All calls BLOCK: run them off the main thread.
enum YtdlpBridge {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// web_embedded is the client yt-dlp users report working when android_vr fails.
    static let extractorArgs = ["--extractor-args", "youtube:player_client=default,web_embedded"]

    /// No ffmpeg on iOS, so use formats that need no merging.
    static let muxedVideo = "best[ext=mp4]"
    static let audioOnly  = "bestaudio[ext=m4a]/bestaudio"

    static func info(url: String) throws -> [String: Any] {
        let out = try YTDLP.shared.run(["-J", "--no-playlist"] + extractorArgs + [url])
        guard out.code == 0 else { throw Failure(message: out.errorMessage ?? "yt-dlp failed") }
        guard let obj = try JSONSerialization.jsonObject(with: Data(out.stdout.utf8)) as? [String: Any] else {
            throw Failure(message: "Unexpected yt-dlp JSON")
        }
        return obj
    }

    static func download(url: String, directory: String, format: String,
                         id: String, onLine: @escaping (String) -> Void) throws {
        let args = ["--newline", "--no-playlist", "-f", format,
                    "-o", directory + "/%(title)s.%(ext)s"] + extractorArgs + [url]
        let out = try YTDLP.shared.run(args, id: id) { line, _ in onLine(line) }
        guard out.code == 0 else {
            throw Failure(message: out.code == 130 ? "Cancelled" : (out.errorMessage ?? "yt-dlp failed"))
        }
    }

    static func cancel(id: String) { YTDLP.shared.cancel(id: id) }
}
