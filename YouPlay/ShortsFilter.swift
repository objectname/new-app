import Foundation

enum ShortsFilter {
    static func isShortReel(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        let path = url.path.lowercased()

        if host.contains("youtube.com") || host.contains("youtu.be") {
            return path.hasPrefix("/shorts")
        }
        if host.contains("instagram.com") || host.contains("facebook.com") {
            return path.contains("/reel") || path.contains("/shorts")
        }
        if host.contains("tiktok.com") {
            return path.contains("/video/")
        }
        return false
    }

    static func filter(_ items: [VideoItem], minimumDuration: TimeInterval = 60) -> [VideoItem] {
        items.filter { item in
            guard !isShortReel(item.url) else { return false }
            if let d = item.duration { return d >= minimumDuration }
            return true
        }
    }
}

struct VideoItem: Identifiable, Codable {
    let id: UUID
    let title: String
    let url: URL
    let duration: TimeInterval?

    init(title: String, url: URL, duration: TimeInterval? = nil) {
        self.id = UUID()
        self.title = title
        self.url = url
        self.duration = duration
    }
}
