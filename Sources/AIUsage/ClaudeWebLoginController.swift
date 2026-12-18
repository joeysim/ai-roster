import AppKit
import WebKit

/// In-app claude.ai login: opens a WKWebView window, lets the user sign in,
/// and hands the captured `sessionKey` cookie back. Cookies persist in the
/// app's default WKWebsiteDataStore, so a later reconnect rarely needs a
/// fresh login.
///
/// The window is created once, hidden with `orderOut` (never closed or
/// deallocated from a callback) and reused: closing a visible NSWindow from
/// inside a WebKit callback crashed in `_NSWindowTransformAnimation dealloc`.
@MainActor
final class ClaudeWebLoginController: NSObject, NSWindowDelegate, WKNavigationDelegate {
    static let shared = ClaudeWebLoginController()
    private var window: NSWindow?
    private var webView: WKWebView?
    private var onConnected: ((String, String?) -> Void)?

    func connect(onConnected: @escaping (String, String?) -> Void) {
        self.onConnected = onConnected
        let window = ensureWindow()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        webView?.load(URLRequest(url: URL(string: "https://claude.ai/login")!))
    }

    private func ensureWindow() -> NSWindow {
        if let window, webView != nil {
            return window
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let webView = WKWebView(
            frame: NSRect(x: 0, y: 0, width: 420, height: 620),
            configuration: configuration
        )
        webView.navigationDelegate = self
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 620),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = "Connect Claude — sign in to claude.ai"
        window.contentView = webView
        window.center()
        window.delegate = self
        self.window = window
        self.webView = webView
        return window
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        checkForSessionCookie()
    }

    func windowWillClose(_ notification: Notification) {
        onConnected = nil
    }

    private func checkForSessionCookie() {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { [weak self] cookies in
            let session = cookies.first { cookie in
                cookie.name == "sessionKey" && cookie.domain.contains("claude.ai") && !cookie.value.isEmpty
            }
            guard let session else { return }
            let org = cookies.first { cookie in
                cookie.name == "lastActiveOrg" && cookie.domain.contains("claude.ai") && !cookie.value.isEmpty
            }?.value
            DispatchQueue.main.async {
                guard let self, self.onConnected != nil else { return }
                let callback = self.onConnected
                self.onConnected = nil
                self.window?.orderOut(nil)
                callback?(session.value, org)
            }
        }
    }
}
