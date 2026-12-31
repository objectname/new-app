import WebKit

enum AdBlocker {
    private static let blockedDomains = [
        "doubleclick.net",
        "googlesyndication.com",
        "googleadservices.com",
        "google-analytics.com",
        "googletagmanager.com",
        "facebook.net",
        "adnxs.com",
        "taboola.com",
        "outbrain.com",
        "criteo.com",
        "scorecardresearch.com",
        "adservice.google.com"
    ]

    /// Compiles and installs the content-block rules.
    static func install(
        in webView: WKWebView,
        completion: @escaping () -> Void
    ) {
        var rules: [[String: Any]] = []

        for domain in blockedDomains {
            rules.append([
                "trigger": ["url-filter": domain],
                "action": ["type": "block"]
            ])
        }

        guard let data = try? JSONSerialization.data(withJSONObject: rules),
              let json = String(data: data, encoding: .utf8)
        else {
            DispatchQueue.main.async(execute: completion)
            return
        }

        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "YouPlayAdBlock",
            encodedContentRuleList: json
        ) { list, error in
            if let list {
                webView.configuration.userContentController.add(list)
            }

            DispatchQueue.main.async(execute: completion)
        }
    }

    /// Loads YouTube normally.
    /// The former youtube-nocookie embed rewrite caused loading/configuration
    /// failures on device, so it is disabled.
    static func cleanVideoURL(_ url: URL) -> URL? {
        return url
    }
}
