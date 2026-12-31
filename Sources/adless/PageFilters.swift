import WebKit

enum PageFilters {
    /// Builds the injected user script for the current settings.
    static func script(speedUpAds: Bool, pipEnabled: Bool, speed: Double) -> WKUserScript {
        let js = build(speedUpAds: speedUpAds, pipEnabled: pipEnabled, speed: speed)
        return WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }

    private static func build(speedUpAds: Bool, pipEnabled: Bool, speed: Double) -> String {
        let pipFlag = pipEnabled ? "true" : "false"

        let base = """
        (function() {
            window.__ypRate = \(speed);
            window.__ypPip = \(pipFlag);

            function applyRate() {
                document.querySelectorAll('video').forEach(function(v) {
                    if (!v.__ypAd) { v.playbackRate = window.__ypRate; }
                    v.disablePictureInPicture = !window.__ypPip;
                });
            }
            setInterval(applyRate, 5000);

            // Shorts / Playables: hide tiles and feeds
            var css = [
                'ytd-rich-shelf-renderer[is-shorts], ytm-rich-shelf-renderer[is-shorts],',
                'ytd-reel-shelf-renderer, ytm-reel-shelf-renderer,',
                'ytd-video-renderer a[href*="/shorts/"],',
                'ytd-rich-item-renderer a[href*="/shorts/"],',
                'ytm-video-with-context-renderer a[href*="/shorts/"],',
                'ytd-mini-guide-entry-renderer[aria-label="Shorts"],',
                'ytd-playable-renderer, ytm-playable-renderer { display: none !important; }'
            ].join('');
            var style = document.createElement('style');
            style.textContent = css;
            document.addEventListener('DOMContentLoaded', function() {
                document.head.appendChild(style);
            });

            // Shorts / Playables: redirect in-page navigations back home
            function isBlockedPath(p) {
                return /\\/shorts\\//.test(p) || /\\/playables\\//.test(p) || /^\\/shorts$/.test(p);
            }
            if (isBlockedPath(location.pathname)) { location.replace('/'); }

            var push = history.pushState;
            history.pushState = function() {
                push.apply(this, arguments);
                if (isBlockedPath(location.pathname)) { location.replace('/'); }
            };
            window.addEventListener('yt-navigate-finish', function() {
                if (isBlockedPath(location.pathname)) { location.replace('/'); }
            });
        """

        let adSpeedUp = """
        (function() {
            function tick() {
                var player = document.querySelector('.html5-video-player');
                if (!player) return;
                var adShowing = player.classList.contains('ad-showing');
                document.querySelectorAll('video').forEach(function(v) {
                    if (adShowing) {
                        v.__ypAd = true;
                        v.muted = true;
                        v.playbackRate = 16;
                    } else if (v.__ypAd) {
                        v.__ypAd = false;
                        v.muted = false;
                        v.playbackRate = window.__ypRate;
                    }
                });
                if (adShowing) {
                    var skip = document.querySelector('.ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-skip-ad-button');
                    if (skip) { skip.click(); }
                }
            }
            setInterval(tick, 1000);
        })();
        """

        return base + (speedUpAds ? adSpeedUp : "") + "})();"
    }
}
