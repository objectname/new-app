import SwiftUI
import WebKit

struct BrowserView: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var history: HistoryStore
    @State private var urlText = ""
    @State private var isLoading = false
    @State private var blockedMessage: String?
    @StateObject private var coordinator = WebViewCoordinator()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Paste a video link or search term", text: $urlText)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.go)
                    .onSubmit(go)
                Button(action: go) {
                    Image(systemName: "arrow.right.circle.fill")
                        .font(.title2)
                }
                .disabled(urlText.isEmpty)
                Button(action: { coordinator.webView.goBack() }) {
                    Image(systemName: "chevron.left")
                }
                .disabled(!coordinator.webView.canGoBack)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)

            if isLoading {
                ProgressView().progressViewStyle(.linear)
            }

            WebViewRepresentable(coordinator: coordinator, onBlocked: { message in
                blockedMessage = message
            })
            .ignoresSafeArea(edges: .bottom)

            // PiP button works for direct video files
            Button(action: enterPiP) {
                Label("Picture-in-Picture", systemImage: "rectangle.on.rectangle")
            }
            .frame(maxWidth: .infinity)
            .buttonStyle(.borderedProminent)
            .padding(.bottom, 4)
        }
        .navigationTitle("YouPlay")
        .alert("Blocked", isPresented: .init(
            get: { blockedMessage != nil },
            set: { if !$0 { blockedMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(blockedMessage ?? "")
        }
        .onAppear {
            if settings.adBlockEnabled {
                AdBlocker.install(in: coordinator.webView)
            }
            if coordinator.webView.url == nil { loadHome() }
        }
    }

    private func go() {
        let raw = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }

        // Shorts/reels gate
        if let url = URL(string: raw), ShortsFilter.isShortReel(url),
           settings.shortsBlocked {
            blockedMessage = "Shorts and reels are blocked — full-length videos only."
            urlText = ""
            return
        }

        var target: URL?
        if var url = URL(string: raw) {
            if url.scheme == nil {
                // Bare domains like "example.com" should be treated as websites
                if raw.contains("."), let forced = URL(string: "https://" + raw) {
                    url = forced
                }
            }
            target = url.scheme != nil ? url : nil
        }
        if target == nil {
            // Treat input as a search query
            var comps = URLComponents(string: "https://www.youtube.com/results")!
            comps.queryItems = [URLQueryItem(name: "search_query", value: raw)]
            target = comps.url
        }
        guard let target = target else { return }

        let cleaned = settings.adBlockEnabled
            ? (AdBlocker.cleanVideoURL(target) ?? target)
            : target
        coordinator.webView.load(URLRequest(url: cleaned))
        urlText = ""
    }

    private func loadHome() {
        if let url = URL(string: "https://www.youtube.com") {
            coordinator.webView.load(URLRequest(url: url))
        }
    }

    private func enterPiP() {
        coordinator.webView.evaluateJavaScript(
            "document.querySelector('video')?.requestPictureInPicture?.()",
            completionHandler: nil
        )
    }
}

// MARK: - WebView plumbing
final class WebViewCoordinator: NSObject, WKNavigationDelegate, ObservableObject {
    let webView: WKWebView
    var onBlocked: ((String) -> Void)?

    override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .nonPersistent() // no cookies persist, fewer tracking ads
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        // Block Shorts at navigation time (covers in-page link taps too)
        if ShortsFilter.isShortReel(url) {
            decisionHandler(.cancel)
            onBlocked?("Shorts and reels are blocked — full-length videos only.")
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let url = webView.url, let title = webView.title, !title.isEmpty {
            NotificationCenter.default.post(
                name: .init("YouPlayVisited"),
                object: HistoryEntry(id: UUID(), title: title, url: url, date: Date())
            )
        }
    }
}

struct WebViewRepresentable: UIViewRepresentable {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var history: HistoryStore
    let coordinator: WebViewCoordinator
    let onBlocked: (String) -> Void

    func makeUIView(context: Context) -> WKWebView {
        coordinator.onBlocked = onBlocked
        coordinator.webView.navigationDelegate = coordinator
        // Record visited pages into history
        NotificationCenter.default.addObserver(
            forName: .init("YouPlayVisited"), object: nil, queue: .main
        ) { note in
            if let entry = note.object as? HistoryEntry {
                history.add(url: entry.url, title: entry.title)
            }
        }
        return coordinator.webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
