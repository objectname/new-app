import WebKit

enum AdBlocker {
    static func install(in webView: WKWebView) {
        let rules = """
        [
          { "trigger": { "url-filter": ".*doubleclick\\\\.net.*" }, "action": { "type": "block" } },
          { "trigger": { "url-filter": ".*googlesyndication\\\\.com.*" }, "action": { "type": "block" } },
          { "trigger": { "url-filter": ".*googleadservices\\\\.com.*" }, "action": { "type": "block" } },
          { "trigger": { "url-filter": ".*google-analytics\\\\.com.*" }, "action": { "type": "block" } },
          { "trigger": { "url-filter": ".*googletagmanager\\\\.com.*" }, "action": { "type": "block" } },
          { "trigger": { "url-filter": ".*facebook\\\\.net.*" }, "action": { "type": "block" } },
          { "trigger": { "url-filter": ".*adservice\\\\..*" }, "action": { "type": "block" } },
          { "trigger": { "url-filter": ".*adnxs\\\\.com.*" }, "action": { "type": "block" } },
          { "trigger": { "url-filter": ".*taboola\\\\.com.*" }, "action": { "type": "block" } },
          { "trigger": { "url-filter": ".*outbrain\\\\.com.*" }, "action": { "type": "block" } },
          { "trigger": { "url-filter": ".*criteo\\\\.com.*" }, "action": { "type": "block" } },
          { "trigger": { "url-filter": ".*scorecardresearch\\\\.com.*" }, "action": { "type": "block" } }
        ]
        """
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "YouPlayAdBlock",
            encodedContentRuleList: rules
        ) { list, error in
            if let list = list {
                webView.configuration.userContentController.add(list)
            }
        }
    }

    static func cleanVideoURL(_ url: URL) -> URL? {
        let host = url.host?.lowercased() ?? ""

        if host.contains("youtube.com") || host.contains("youtu.be") {
            if let videoID = extractYouTubeID(from: url) {
                var components = URLComponents(string: "https://www.youtube-nocookie.com/embed/\\(videoID)")
                components?.queryItems = [
                    URLQueryItem(name: "autoplay", value: "1"),
                    URLQueryItem(name: "rel", value: "0"),
                    URLQueryItem(name: "playsinline", value: "1")
                ]
                return components?.url
            }
        }
        return url
    }

    private static func extractYouTubeID(from url: URL) -> String? {
        let host = url.host?.lowercased() ?? ""
        if host.contains("youtu.be") {
            return url.pathComponents.count > 1 ? url.pathComponents[1] : nil
        }
        if let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
           let id = items.first(where: { $0.name == "v" })?.value {
            return id
        }
        if url.path.contains("/embed/") {
            return url.path.components(separatedBy: "/embed/").last
        }
        return nil
    }
}
