import SwiftUI
import UIKit
import WebKit
import AVFoundation

// MARK: - Search targets (Instagram and Reddit always listed first in suggestions)
enum SearchTarget: CaseIterable, Identifiable {
    case instagram, reddit, youtube

    var id: Self { self }

    var title: String {
        switch self {
        case .instagram: return "Instagram"
        case .reddit: return "Reddit"
        case .youtube: return "YouTube"
        }
    }

    var icon: String {
        switch self {
        case .instagram: return "camera"
        case .reddit: return "bubble.left.and.bubble.right"
        case .youtube: return "play.rectangle.fill"
        }
    }

    var homeURL: URL {
        switch self {
        case .instagram: return URL(string: "https://www.instagram.com")!
        case .reddit: return URL(string: "https://www.reddit.com")!
        case .youtube: return URL(string: "https://www.youtube.com")!
        }
    }

    func searchURL(_ query: String) -> URL? {
        var comps: URLComponents?
        switch self {
        case .instagram:
            comps = URLComponents(string: "https://www.instagram.com/explore/search/keyword/")
            comps?.queryItems = [URLQueryItem(name: "q", value: query)]
        case .reddit:
            comps = URLComponents(string: "https://www.reddit.com/search/")
            comps?.queryItems = [URLQueryItem(name: "q", value: query)]
        case .youtube:
            comps = URLComponents(string: "https://www.youtube.com/results")
            comps?.queryItems = [URLQueryItem(name: "search_query", value: query)]
        }
        return comps?.url
    }
}

// MARK: - Welcome screen
struct WelcomeView: View {
    @State private var bounce = false

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "arrow.up")
                .font(.system(size: 40, weight: .bold))
                .offset(y: bounce ? -8 : 4)
            Text("Type to get started")
                .font(.title3.weight(.semibold))
            Spacer()
        }
        .foregroundStyle(.secondary)
        .padding(.top, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
                bounce = true
            }
        }
    }
}

// MARK: - Speed sheet
struct SpeedSheet: View {
    @ObservedObject var coordinator: WebViewCoordinator

    var body: some View {
        VStack(spacing: 16) {
            Text(coordinator.speedLabel)
                .font(.title.bold())

            Slider(
                value: Binding(
                    get: { coordinator.speed },
                    set: { coordinator.setSpeed($0) }
                ),
                in: 0.25...16,
                step: 0.25
            )

            HStack(spacing: 8) {
                ForEach([1, 2, 4, 8, 16], id: \.self) { rate in
                    Button("\(rate)\u{00d7}") {
                        coordinator.setSpeed(Double(rate))
                    }
                    .buttonStyle(.bordered)
                }
            }

            Text("Applies to the playing video and stays on for the next ones. Browsers cap playback at 16\u{00d7}.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .presentationDetents([.height(260)])
    }
}

// MARK: - Browser screen
struct BrowserView: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var history: HistoryStore
    @EnvironmentObject var searches: SearchStore
    @EnvironmentObject var coordinator: WebViewCoordinator
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var googleSession = GoogleSignInSession.shared

    // While not editing, `query` mirrors the current page (host only).
    // While editing, it holds the full link or whatever the user types.
    @State private var query = ""
    @State private var showSpeed = false
    @State private var downloaderMode: DownloaderMode?
    @FocusState private var focused: Bool

    private let chipFont = Font.system(size: 12.75, weight: .semibold)

    private var mobileIcon: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            topButtons

            if coordinator.isLoading {
                ProgressView().progressViewStyle(.linear)
            }

            ZStack {
                WebViewRepresentable(coordinator: coordinator)
                if coordinator.showWelcome {
                    WelcomeView()
                }
                if focused {
                    suggestionPanel
                }
            }
            .ignoresSafeArea(edges: .bottom)
            .sheet(isPresented: $googleSession.isActive) {
                GoogleSignInSheet(session: googleSession)
            }
        }
        .overlay(alignment: .bottom) { banner }
        .animation(.default, value: coordinator.banner)
        .sheet(isPresented: $showSpeed) {
            SpeedSheet(coordinator: coordinator)
        }
        .sheet(item: $downloaderMode) { mode in
            DownloaderView(mode: mode)
        }
        .onAppear {
            coordinator.onVisited = { url, title in
                history.add(url: url, title: title)
            }
            startIfNeeded()
        }
        .onChange(of: coordinator.currentURL) { _, _ in
            if !focused { query = displayString }
        }
        .onChange(of: focused) { _, isFocused in
            query = isFocused ? fullURLString : displayString
        }
        .onChange(of: settings.adMode) { _, _ in
            coordinator.configure(adMode: settings.adMode, pip: settings.pipEnabled) {
                coordinator.webView.reload()
            }
        }
        .onChange(of: settings.pipEnabled) { _, _ in
            coordinator.configure(adMode: settings.adMode, pip: settings.pipEnabled) {}
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .inactive, settings.pipEnabled {
                coordinator.enterPiP()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            if let field = note.object as? UITextField {
                DispatchQueue.main.async { field.selectAll(nil) }
            }
        }
    }

    // MARK: Current link helpers
    private var fullURLString: String {
        coordinator.currentURL?.absoluteString ?? ""
    }

    private var displayString: String {
        guard let url = coordinator.currentURL, let host = url.host else { return "" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private var isSecure: Bool {
        coordinator.currentURL?.scheme == "https"
    }

    // MARK: Search bar
    private var searchBar: some View {
        HStack(spacing: 10) {
            if !focused {
                Button {
                    coordinator.webView.goBack()
                } label: {
                    Image(systemName: "chevron.left").font(.headline)
                }
                .disabled(!coordinator.canGoBack)

                Button {
                    coordinator.toggleDesktopMode()
                } label: {
                    Image(systemName: coordinator.desktopMode ? "desktopcomputer" : mobileIcon)
                        .font(.headline)
                }
            }

            HStack(spacing: 8) {
                Image(systemName: (!focused && isSecure) ? "lock.fill" : "magnifyingglass")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                TextField("Search or paste a link", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.webSearch)
                    .submitLabel(.search)
                    .focused($focused)
                    .onSubmit { submit(query) }

                if focused {
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Button {
                        if coordinator.isLoading {
                            coordinator.webView.stopLoading()
                        } else {
                            coordinator.webView.reload()
                        }
                    } label: {
                        Image(systemName: coordinator.isLoading ? "xmark" : "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(.secondarySystemBackground), in: Capsule())

            if focused {
                Button("Cancel") {
                    focused = false
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .animation(.easeOut(duration: 0.15), value: focused)
    }

    // MARK: Top buttons (ytdlp, Spotify, speed)
    private var topButtons: some View {
        HStack(spacing: 8) {
            chip("ytdlp", icon: "arrow.down.circle") { downloaderMode = .ytdlp }
            chip("Spotify", icon: "music.note") {
                focused = false
                if let url = URL(string: "https://open.spotify.com") {
                    coordinator.navigate(to: url, adMode: settings.adMode)
                }
            }
            Spacer()
            chip(coordinator.speedLabel, icon: "speedometer") { showSpeed = true }
        }
        .padding(.horizontal)
        .padding(.bottom, 6)
    }

    private func chip(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(chipFont)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color(.tertiarySystemBackground), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: Suggestions (Instagram and Reddit pinned on top)
    private var trimmedQuery: String {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return text == fullURLString ? "" : text
    }

    private var matchingRecents: [String] {
        let q = trimmedQuery.lowercased()
        if q.isEmpty { return searches.recents }
        return searches.recents.filter { $0.lowercased().contains(q) && $0.lowercased() != q }
    }

    private var suggestionPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(SearchTarget.allCases) { target in
                    Button {
                        if trimmedQuery.isEmpty {
                            open(target)
                        } else {
                            submit(trimmedQuery, target: target)
                        }
                    } label: {
                        row(target.icon,
                            trimmedQuery.isEmpty
                                ? "Open \(target.title)"
                                : "Search \u{201c}\(trimmedQuery)\u{201d} on \(target.title)")
                    }
                    .buttonStyle(.plain)
                }

                if !trimmedQuery.isEmpty, linkURL(from: trimmedQuery) != nil {
                    Button {
                        submit(trimmedQuery)
                    } label: {
                        row("arrow.up.right.square", "Go to \(trimmedQuery)")
                    }
                    .buttonStyle(.plain)
                }

                if !matchingRecents.isEmpty {
                    HStack {
                        Text("Recent")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Clear") { searches.clear() }
                            .font(.footnote)
                    }
                    .padding(.horizontal)
                    .padding(.top, 16)
                    .padding(.bottom, 6)

                    ForEach(matchingRecents, id: \.self) { item in
                        HStack {
                            Button {
                                submit(item)
                            } label: {
                                row("clock.arrow.circlepath", item)
                            }
                            .buttonStyle(.plain)
                            Button {
                                searches.remove(item)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.trailing)
                        }
                    }
                }
            }
        }
        .background(Color(.systemBackground))
    }

    private func row(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .frame(width: 24)
                .foregroundStyle(.tint)
            Text(text)
                .lineLimit(1)
                .foregroundStyle(.primary)
            Spacer()
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var banner: some View {
        if let text = coordinator.banner {
            Text(text)
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.bottom, 12)
                .transition(.opacity)
        }
    }

    // MARK: Actions
    private func startIfNeeded() {
        guard !coordinator.started else { return }
        coordinator.started = true
        coordinator.configure(adMode: settings.adMode, pip: settings.pipEnabled) {}
    }

    private func open(_ target: SearchTarget) {
        focused = false
        coordinator.navigate(to: target.homeURL, adMode: settings.adMode)
    }

    private func submit(_ raw: String, target: SearchTarget? = nil) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        focused = false

        var destination: URL?
        if let target {
            searches.add(text)
            destination = target.searchURL(text)
        } else if let link = linkURL(from: text) {
            searches.add(text)
            destination = link
        } else {
            searches.add(text)
            destination = SearchTarget.youtube.searchURL(text)
        }
        if let destination {
            coordinator.navigate(to: destination, adMode: settings.adMode)
        }
    }

    private func linkURL(from text: String) -> URL? {
        if text.contains(" ") { return nil }
        if let url = URL(string: text), let scheme = url.scheme,
           scheme == "http" || scheme == "https" {
            return url
        }
        if text.contains("."), let url = URL(string: "https://" + text), url.host != nil {
            return url
        }
        return nil
    }
}

// MARK: - WebView plumbing
final class WebViewCoordinator: NSObject, WKNavigationDelegate, ObservableObject {
    let webView: WKWebView
    var started = false
    @Published var isLoading = false
    @Published var canGoBack = false
    @Published var banner: String?
    @Published var currentURL: URL?
    @Published var tab = 0
    @Published var speed: Double = 1.0
    @Published var showWelcome = true
    @Published var desktopMode: Bool =
        UserDefaults.standard.object(forKey: "desktopMode") as? Bool
        ?? (UIDevice.current.userInterfaceIdiom == .pad)
    var onVisited: ((URL, String) -> Void)?

    private var urlObservation: NSKeyValueObservation?
    private var volumeObservation: NSKeyValueObservation?
    private var lastVolume: Float = 0

    var speedLabel: String {
        String(format: "%g\u{00d7}", speed)
    }

    override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.mediaTypesRequiringUserActionForPlayback = []
        // 1.9.2: persistent store - cookies (and therefore sign-ins)
        // survive app relaunches. Cleared via History > Clear cookies.
        config.websiteDataStore = CookieStore.shared

        // Adds the Safari tokens that sites like Spotify look for ("unsupported browser" otherwise).
        let osMajor = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        config.applicationNameForUserAgent = "Version/\(osMajor).0 Safari/605.1.15"

        // iPad serves the desktop site, whose fullscreen button uses the element Fullscreen API.
        if UIDevice.current.userInterfaceIdiom == .pad {
            config.preferences.isElementFullscreenEnabled = true
        }

        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self

        // Tracks the address (including in-page SPA changes) and blocks Shorts/Playables.
        urlObservation = webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
            guard let url = wv.url else { return }
            DispatchQueue.main.async {
                self?.currentURL = url
                self?.checkBlocked(url)
            }
        }
        startVolumeWatch()
        CookieStore.restoreInto(webView.configuration.websiteDataStore)
    }

    // MARK: Desktop / mobile site
    func toggleDesktopMode() {
        desktopMode.toggle()
        UserDefaults.standard.set(desktopMode, forKey: "desktopMode")
        showBanner(desktopMode ? "Desktop site" : "Mobile site")
        if !showWelcome {
            webView.reload()
        }
    }

    // MARK: Volume button -> unmute
    private func startVolumeWatch() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
        lastVolume = session.outputVolume
        volumeObservation = session.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let newValue = change.newValue else { return }
            DispatchQueue.main.async {
                guard let self else { return }
                if newValue > self.lastVolume,
                   UserDefaults.standard.bool(forKey: "unmuteOnVolumeUp") {
                    self.unmuteVideos()
                }
                self.lastVolume = newValue
            }
        }
    }

    private func unmuteVideos() {
        webView.evaluateJavaScript(
            "document.querySelectorAll('video').forEach(function(v){ v.muted = false; if (v.volume === 0) { v.volume = 1; } });",
            completionHandler: nil
        )
    }

    // MARK: Speed
    func setSpeed(_ value: Double) {
        let rate = min(max(value, 0.25), 16)
        speed = rate
        let js = "window.__ypRate = \(rate); document.querySelectorAll('video').forEach(function(x){ x.playbackRate = \(rate); });"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    /// Installs page scripts and ad rules for the chosen mode, then calls `completion`.
    func configure(adMode: AdMode, pip: Bool, completion: @escaping () -> Void) {
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        controller.addUserScript(PageFilters.script(speedUpAds: adMode == .speedUp, pipEnabled: pip, speed: speed))
        controller.removeAllContentRuleLists()

        let flag = pip ? "false" : "true"
        webView.evaluateJavaScript(
            "document.querySelectorAll('video').forEach(function(v){ v.disablePictureInPicture = " + flag + "; });",
            completionHandler: nil
        )

        if adMode == .block {
            AdBlocker.install(in: webView, completion: completion)
        } else {
            completion()
        }
    }

    func loadHome() {
        if let url = URL(string: "https://www.youtube.com") {
            showWelcome = false
            webView.load(URLRequest(url: url))
        }
    }

    /// Loads a link, applying the Shorts/Playables blocks and (in Block mode) the ad-free embed rewrite.
    func navigate(to url: URL, adMode: AdMode) {
        if ShortsFilter.isShortReel(url) {
            showBanner("Shorts and reels are blocked")
            return
        }
        if ShortsFilter.isPlayable(url) {
            showBanner("Playables are blocked")
            return
        }
        let final = adMode == .block ? (AdBlocker.cleanVideoURL(url) ?? url) : url
        showWelcome = false
        webView.load(URLRequest(url: final))
    }

    /// Pops the currently playing video into Picture-in-Picture (best effort).
    func enterPiP() {
        let js = "var v=document.querySelector('video'); if (v && !v.paused && !v.disablePictureInPicture) { if (v.webkitSetPresentationMode) { v.webkitSetPresentationMode('picture-in-picture'); } else if (v.requestPictureInPicture) { v.requestPictureInPicture(); } }"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func showBanner(_ text: String) {
        banner = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            if self?.banner == text { self?.banner = nil }
        }
    }

    private func checkBlocked(_ url: URL) {
        if ShortsFilter.isShortReel(url) {
            showBanner("Shorts and reels are blocked")
            loadHome()
        } else if ShortsFilter.isPlayable(url) {
            showBanner("Playables are blocked")
            loadHome()
        }
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 preferences: WKWebpagePreferences,
                 decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        preferences.preferredContentMode = desktopMode ? .desktop : .mobile

        guard let url = navigationAction.request.url else {
            decisionHandler(.allow, preferences)
            return
        }

        // Google blocks OAuth inside embedded web views. Route the sign-in
        // through the popup browser so it can actually complete.
        if navigationAction.targetFrame?.isMainFrame ?? true,
           let host = url.host?.lowercased(), host.contains("accounts.google.com") {
            decisionHandler(.cancel, preferences)
            GoogleSignInSession.shared.present(
                googleURL: url,
                originURL: webView.url,
                mainWebView: webView
            )
            return
        }

        if ShortsFilter.isShortReel(url) {
            decisionHandler(.cancel, preferences)
            showBanner("Shorts and reels are blocked")
            return
        }
        if ShortsFilter.isPlayable(url) {
            decisionHandler(.cancel, preferences)
            showBanner("Playables are blocked")
            return
        }
        decisionHandler(.allow, preferences)
    }

    // Sites open sign-in popups with window.open; WKWebView ignores them
    // unless this delegate method handles the request.
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            if let host = url.host?.lowercased(), host.contains("accounts.google.com") {
                GoogleSignInSession.shared.present(
                    googleURL: url,
                    originURL: webView.url,
                    mainWebView: webView
                )
            } else {
                webView.load(navigationAction.request)
            }
        }
        return nil
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        canGoBack = webView.canGoBack
        CookieStore.backupFrom(webView)
        if let url = webView.url, let title = webView.title, !title.isEmpty {
            onVisited?(url, title)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
    }
}

struct WebViewRepresentable: UIViewRepresentable {
    let coordinator: WebViewCoordinator

    func makeUIView(context: Context) -> WKWebView {
        coordinator.webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
