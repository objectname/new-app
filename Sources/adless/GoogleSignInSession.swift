import SwiftUI
import WebKit

/// Popup-browser fallback for "Sign in with Google".
///
/// Google blocks OAuth inside embedded web views (WKWebView), so the
/// account chooser loops or shows a blank page. This presents a sheet
/// with its own WKWebView that:
///   - shares the main browser's cookie store (same process pool and
///     website data store), so the sign-in carries back to the app, and
///   - uses a Safari user agent, which Google's OAuth endpoint accepts.
///
/// When Google finishes and redirects back to the site the user was on
/// (for example reddit.com), the sheet closes itself and the main
/// browser reloads, now signed in.
final class GoogleSignInSession: NSObject, ObservableObject, WKNavigationDelegate {
    static let shared = GoogleSignInSession()

    @Published var isActive = false
    @Published private(set) var popupWebView: WKWebView?

    private weak var mainWebView: WKWebView?
    private var originHost: String?

    /// Present the popup for a Google sign-in URL.
    func present(googleURL: URL, originURL: URL?, mainWebView: WKWebView) {
        self.mainWebView = mainWebView
        originHost = originURL?.host

        let config = WKWebViewConfiguration()
        config.websiteDataStore = mainWebView.configuration.websiteDataStore
        config.allowsInlineMediaPlayback = true

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) "
            + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
        wv.navigationDelegate = self
        popupWebView = wv
        wv.load(URLRequest(url: googleURL))
        isActive = true
    }

    func cancel() {
        isActive = false
        popupWebView = nil
    }

    private func finish() {
        isActive = false
        popupWebView = nil
        mainWebView?.reload()
    }

    // MARK: WKNavigationDelegate (popup web view)

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let host = navigationAction.request.url?.host?.lowercased() else {
            decisionHandler(.allow)
            return
        }
        // Google redirects back to the origin site after auth: close and reload.
        if let origin = originHost,
           host.contains(origin),
           !host.contains("accounts.google.com") {
            decisionHandler(.cancel)
            finish()
            return
        }
        decisionHandler(.allow)
    }
}

// MARK: - Popup sheet UI

struct GoogleSignInSheet: View {
    @ObservedObject var session: GoogleSignInSession

    var body: some View {
        NavigationStack {
            Group {
                if let wv = session.popupWebView {
                    GoogleWebViewContainer(wv: wv)
                        .ignoresSafeArea(edges: .bottom)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Sign in with Google")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { session.cancel() }
                }
            }
        }
    }
}

struct GoogleWebViewContainer: UIViewRepresentable {
    let wv: WKWebView

    func makeUIView(context: Context) -> WKWebView { wv }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
