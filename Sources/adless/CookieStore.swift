import SwiftUI
import WebKit
import UIKit

/// Cookie helpers for the app's persistent website data store.
enum CookieStore {
    /// The store shared by the main browser and the Google sign-in popup.
    static var shared: WKWebsiteDataStore { .default() }

    /// Fetches every cookie the app currently holds.
    static func getAllCookies(_ completion: @escaping ([HTTPCookie]) -> Void) {
        shared.httpCookieStore.getAllCookies { cookies in
            DispatchQueue.main.async {
                completion(cookies)
            }
        }
    }

    /// Cookies as a raw "name=value; name=value" string, sorted by domain
    /// then name so the output is stable and easy to read.
    static func rawCookieString(_ cookies: [HTTPCookie]) -> String {
        let sorted = cookies.sorted {
            ($0.domain, $0.name) < ($1.domain, $1.name)
        }
        return sorted
            .map { "\($0.name)=\($0.value)" }
            .joined(separator: "; ")
    }

    /// Copies the raw cookie string to the clipboard.
    static func copyRawCookies(_ completion: @escaping (Int) -> Void) {
        getAllCookies { cookies in
            let text = rawCookieString(cookies)
            UIPasteboard.general.string = text
            completion(cookies.count)
        }
    }

    /// Deletes every cookie (and session storage) the app holds.
    static func clearCookies(_ completion: @escaping () -> Void) {
        let types: Set<String> = [
            WKWebsiteDataTypeCookies,
            WKWebsiteDataTypeSessionStorage
        ]
        shared.removeData(ofTypes: types,
                          modifiedSince: .distantPast) {
            DispatchQueue.main.async(execute: completion)
        }
    }

    /// Launch-time safety net: pushes any cookies saved in
    /// HTTPCookieStorage back into the WebView's cookie store so
    /// sign-ins survive relaunches even if WebKit's own persistence
    /// hiccups. Call before the first page load.
    static func restoreInto(_ store: WKWebsiteDataStore) {
        guard let saved = HTTPCookieStorage.shared.cookies, !saved.isEmpty else { return }
        for cookie in saved {
            store.httpCookieStore.setCookie(cookie)
        }
    }

    /// Saves the WebView's current cookies into HTTPCookieStorage after
    /// each page load, so they can be restored on the next launch.
    private static var lastBackup = Date.distantPast

    static func backupFrom(_ webView: WKWebView) {
        guard Date().timeIntervalSince(lastBackup) > 30 else { return }
        lastBackup = Date()
        let httpStore = HTTPCookieStorage.shared
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
            for cookie in cookies {
                httpStore.setCookie(cookie)
            }
        }
    }
}
