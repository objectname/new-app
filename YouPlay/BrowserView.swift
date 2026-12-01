import SwiftUI
import WebKit

struct BrowserView: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var history: HistoryStore

    @State private var urlText = ""
    @State private var isLoading = false
    @State private var blockedMessage: String?

    private var webView: WKWebView { coordinator.webView }

    @StateObject private var coordinator = WebViewCoordinator()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Paste a video link or search term", text: $urlText)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.go)
                    .onSubmit { go() }

                Button(action: go) {
                    Image(systemName: "arrow.right.circle.fill")
                        .font(.title2)
                }
                .disabled(urlText.isEmpty)

                Button(action: { webView.goBack() }) {
                    Image(systemName: "chevron.left")
                }
                .disabled(!webView.canGoBack)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)

            if isLoading { ProgressView().progressViewStyle(.linear) }

            WebViewRepresentable(coordinator: coordinator,
                                 onBlocked: { message in blockedMessage = message })
                .ignoresSafeArea(edges: .bottom)

            Button(action: enterPiP) {
                Label("Picture-in-Picture", systemImage: "rectangle.on.rectangle")
                    .frame(maxWidth: .infinity)
            }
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
                AdBlocker.install(in: webView)
            }
            if webView.url == nil {
                loadHome()
            }
        }
    }

    private func go() {
        let raw = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }

        if let url = URL(string: raw), url.scheme != nil, ShortsFilter.isShortReel(url) {
            if settings.shortsBlocked {
                blockedMessage = "Shorts and reels are blocked — full-length videos only."
                urlText = ""
                return
            }
        }

        var target: URL?
        if let url = URL(string: raw), url.scheme != nil {
            target = url
        } else {
            var comps = URLComponents(string: "https://www.youtube.com/results")
            comps?.queryItems = [URLQueryItem(name: "search_query", value: raw)]
            target = comps?.url
        }

        guard let target = target else { return }
        let cleaned = settings.adBlockEnabled ? (AdBlocker.cleanVideoURL(target) ?? target) : target
        webView.load(URLRequest(url: cleaned))
        urlText = ""
    }

    private func loadHome() {
        if let url = URL(string: "https://www.youtube.com") {
            webView.load(URLRequest(url: url))
        }
    }

    private func enterPiP() {
        webView.evaluateJavaScript("document.querySelector('video')?.requestPictureInPicture?.()")
    }
}

final class WebViewCoordinator: NSObject, WKNavigationDelegate, ObservableObject {
    let webView: WKWebView = {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionBeforePlayback = []
        config.websiteDataStore = .nonPersistent()
        return WKWebView(frame: .zero, configuration: config)
    }()

    var onBlocked: ((String) -> Void)?

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {

        guard let url = navigationAction.request.url else {
            decisionHandler(.allow); return
        }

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
