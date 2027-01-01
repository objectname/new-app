import Foundation

struct SearchResult: Identifiable {
    let id: String
    let title: String
    let channel: String
    let duration: Int
    let views: Int
    let thumbnail: URL?
    var score: Double = 0

    var url: String { "https://www.youtube.com/watch?v=" + id }
}

enum YouTubeSearch {
    private static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    // MARK: Search page scraping
    static func search(_ query: String, limit: Int = 8) async throws -> [SearchResult] {
        var comps = URLComponents(string: "https://www.youtube.com/results")!
        comps.queryItems = [URLQueryItem(name: "search_query", value: query)]
        guard let base = comps.url,
              let url = URL(string: base.absoluteString + "&sp=EgIQAQ%3D%3D") else {
            throw ServiceError.failed("Could not build the search address.")
        }

        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue("SOCS=CAI; CONSENT=YES+1", forHTTPHeaderField: "Cookie")

        let (data, _) = try await URLSession.shared.data(for: request)
        guard let html = String(data: data, encoding: .utf8),
              let json = extractInitialData(html) else {
            throw ServiceError.failed("YouTube's search page changed or blocked the request. Paste a link instead.")
        }

        var found: [SearchResult] = []
        collect(json, into: &found)

        var seen = Set<String>()
        var unique = found.filter { seen.insert($0.id).inserted }
        for index in unique.indices {
            unique[index].score = score(unique[index], query: query)
        }
        unique.sort { $0.score > $1.score }
        return Array(unique.prefix(limit))
    }

    private static func extractInitialData(_ html: String) -> Any? {
        let markers = ["var ytInitialData = ", "window[\"ytInitialData\"] = "]
        for marker in markers {
            guard let start = html.range(of: marker) else { continue }
            guard let end = html.range(of: ";</script>", range: start.upperBound..<html.endIndex) else { continue }
            let text = String(html[start.upperBound..<end.lowerBound])
            if let data = text.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data) {
                return object
            }
        }
        return nil
    }

    private static func collect(_ node: Any, into found: inout [SearchResult]) {
        if let dict = node as? [String: Any] {
            if let video = dict["videoRenderer"] as? [String: Any], let result = parse(video) {
                found.append(result)
            }
            for value in dict.values {
                collect(value, into: &found)
            }
        } else if let array = node as? [Any] {
            for item in array {
                collect(item, into: &found)
            }
        }
    }

    private static func text(_ node: Any?) -> String? {
        guard let dict = node as? [String: Any] else { return nil }
        if let simple = dict["simpleText"] as? String { return simple }
        if let runs = dict["runs"] as? [[String: Any]] {
            return runs.compactMap { $0["text"] as? String }.joined()
        }
        return nil
    }

    private static func parse(_ video: [String: Any]) -> SearchResult? {
        guard let id = video["videoId"] as? String,
              let title = text(video["title"]),
              let lengthText = text(video["lengthText"]) else { return nil } // no length = live stream

        let parts = lengthText.split(separator: ":").compactMap { Int($0) }
        let duration = parts.reduce(0) { $0 * 60 + $1 }

        let viewDigits = (text(video["viewCountText"]) ?? "").filter { $0.isNumber }
        let views = Int(viewDigits) ?? 0

        var thumbnail: URL?
        if let thumb = video["thumbnail"] as? [String: Any],
           let list = thumb["thumbnails"] as? [[String: Any]],
           let last = list.last?["url"] as? String {
            thumbnail = URL(string: last)
        }

        return SearchResult(
            id: id,
            title: title,
            channel: text(video["ownerText"]) ?? "",
            duration: duration,
            views: views,
            thumbnail: thumbnail
        )
    }

    // MARK: Ranking (mirrors the Python server's scoring)
    private static let badWords = [
        "live", "cover", "reaction", "8d", "slowed", "sped up", "nightcore",
        "karaoke", "tutorial", "shorts", "teaser", "trailer", "review",
        "reverb", "bass boosted", "loop", "1 hour", "10 hours"
    ]

    private static func tokens(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }

    private static func score(_ result: SearchResult, query: String) -> Double {
        let queryLower = query.lowercased()
        let titleLower = result.title.lowercased()
        let channelLower = result.channel.lowercased()
        let queryTokens = tokens(query)
        var score = 0.0

        if !queryTokens.isEmpty {
            score += 10.0 * Double(queryTokens.intersection(tokens(result.title)).count) / Double(queryTokens.count)
            if !queryTokens.intersection(tokens(result.channel)).isEmpty { score += 3 }
        }
        if channelLower.hasSuffix("- topic") { score += 6 }
        if titleLower.contains("official audio") {
            score += 4
        } else if titleLower.contains("official") {
            score += 1.5
        }
        for word in badWords where titleLower.contains(word) && !queryLower.contains(word) {
            score -= 5
        }

        let longOK = ["mix", "hour", "full", "album", "podcast", "set"].contains { queryLower.contains($0) }
        if result.duration < 45 {
            score -= 20
        } else if result.duration >= 90 && result.duration <= 600 {
            score += 2
        } else if result.duration > 1200 && !longOK {
            score -= 6
        }

        score += min(log10(Double(result.views + 1)), 9) * 0.4
        return score
    }
}

// MARK: - Spotify track link -> "artist title" search text
enum SpotifyResolver {
    static func isSpotify(_ text: String) -> Bool {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = url.host?.lowercased() else { return false }
        return host.contains("spotify.com")
    }

    static func query(from link: String) async -> String? {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.path.contains("/track/") else { return nil }

        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")

        guard let result = try? await URLSession.shared.data(for: request),
              let html = String(data: result.0, encoding: .utf8),
              let open = html.range(of: "<title>"),
              let close = html.range(of: "</title>", range: open.upperBound..<html.endIndex) else {
            return nil
        }

        var title = decode(String(html[open.upperBound..<close.lowerBound]))
        if let bar = title.range(of: " | Spotify") {
            title = String(title[..<bar.lowerBound])
        }
        for separator in [" - song and lyrics by ", " - song by ", " - Song by "] {
            if let range = title.range(of: separator) {
                let name = String(title[..<range.lowerBound])
                let artist = String(title[range.upperBound...])
                return artist + " " + name
            }
        }
        return title.isEmpty ? nil : title
    }

    private static func decode(_ text: String) -> String {
        text.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }
}
