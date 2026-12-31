# YouPlay v1.9.2

Ad-blocking video browser for iPhone/iPad (YouTube, Instagram, Reddit, Spotify),
with an on-device downloader, Shorts/Reels/Playables blocking, speed control,
Picture-in-Picture, a Google sign-in popup fallback, and persistent cookies.

## What's new in 1.9.2

- **Sign-ins now survive relaunch.** The browser previously used a
  non-persistent cookie store, so every cookie (and with it every sign-in)
  was wiped when the app restarted. It now uses the default persistent
  `WKWebsiteDataStore`; cookies are stored on-device (iOS encrypts them at
  rest) and all sign-ins, browsing data, watch history, and search history
  survive reboots.
- **Cookie tools in the History tab** (the `...` menu, top-left):
  - **Copy raw cookies** - copies every stored cookie to the clipboard as a
    raw `name=value; name=value` string (sorted by domain, then name).
  - **Clear cookies** - asks for confirmation, then deletes all cookies and
    session storage (signing you out everywhere). Watch history and search
    history are kept, and the browser reloads afterwards.
- New file: `CookieStore.swift` (shared data store + cookie helpers).
- Carries forward everything from 1.9.1: Google sign-in popup fallback,
  no time count in History, and all v1.7 features.

## File layout (SwiftPM / xtool)

```
Package.swift
xtool.yml
adless-Info.plist
Sources/adless/
    adlessApp.swift            App entry point
    ContentView.swift          Root tab view (Browse / History / Settings)
    BrowserView.swift          Browser screen + WebView coordinator (persistent store)
    CookieStore.swift          NEW: shared data store, copy/clear cookie helpers
    GoogleSignInSession.swift  Popup-browser fallback for Google sign-in
    AdBlocker.swift            Content-rule ad blocker + nocookie embed rewrite
    PageFilters.swift          Injected page script (Shorts/Playables, ad speed-up, PiP)
    ShortsFilter.swift         Shorts / Reels / Playables URL detection
    HistoryStore.swift         Watch history persistence
    HistoryView.swift          History list UI + cookie menu (1.9.2)
    SearchStore.swift          Search history persistence
    SettingsStore.swift        Settings (AdMode, PiP, unmute)
    SettingsView.swift         Settings UI (shows Version 1.9.2)
    DownloadService.swift      On-device YouTube/Spotify downloader
    DownloaderView.swift       Downloader UI
    DeviceInfo.swift           Device / AV1 capability detection
    YouTubeSearch.swift        YouTube search scraping + Spotify track resolver
```

## Build and install (xtool / XWinCode on Windows)

1. Unzip into your project folder (for example
   `C:\Users\User\Downloads\adless-youplay-files`) and choose **Replace**
   so every file is updated. The Swift files go under `Sources/adless`.
2. In Ubuntu/WSL, attach the iPhone (PowerShell admin):
   `usbipd attach --wsl --busid 2-2`
3. Build and run:
   ```
   cd /mnt/c/Users/User/Downloads/adless-youplay-files
   xtool dev run -c debug -u <DEVICE-ID> --usb
   ```

## Build via GitHub Actions

Push the folder contents to your repo; the existing `build-ipa.yml` workflow
produces `youplay-unsigned-ipa` (device) and `youplay-simulator-app`
(Appetize.io) artifacts.

## Notes

- Cookies are stored by iOS in the app's persistent website data store, which
  is encrypted at rest by the system - no extra encryption is needed or
  possible for WKWebView cookies.
- The raw cookie string contains live session tokens. Anyone who has it can
  use your accounts, so only paste it somewhere you trust.
- Google sign-in still uses the popup browser with a Safari user agent; the
  popup shares the same persistent store, so those sign-ins persist too.
