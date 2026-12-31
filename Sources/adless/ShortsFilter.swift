import Foundation

enum ShortsFilter {
    /// True if the URL points to short-form content (Shorts, Reels, TikTok).
    static func isShortReel(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        let path = url.path.lowercased()
        if host.contains("youtube.com") || host.contains("youtu.be") {
            return path.hasPrefix("/shorts")
        }
        if host.contains("instagram.com") || host.contains("facebook.com") {
            return path.contains("/reel") || path.contains("/reels") || path.contains("/shorts")
        }
        if host.contains("tiktok.com") {
            return path.contains("/video/") || path.contains("/v/")
        }
        return false
    }

    /// True if the URL points to a YouTube Playable.
    static func isPlayable(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        let path = url.path.lowercased()
        return host.contains("youtube.com") && path.hasPrefix("/playables")
    }
}
