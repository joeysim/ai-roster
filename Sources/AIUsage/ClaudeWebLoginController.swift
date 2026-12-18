import AppKit
import WebKit

/// In-app claude.ai login: opens a WKWebView window, lets the user sign in,
/// confirms *which* account is signed in (email from /api/bootstrap) and
/// hands the captured `sessionKey` + org + email back when the user clicks
/// "Use this account". "Use a different account" clears claude.ai cookies so
/// another account can sign in. The window is created once, hidden with
/// `orderOut` (never closed/deallocated from a callback) and reused.
@MainActor
final class ClaudeWebLoginController: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {
    static let shared = ClaudeWebLoginController()
    nonisolated static let safariUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Safari/605.1.15"
    private var window: NSWindow?
    private var webView: WKWebView?
    private var statusLabel: NSTextField?
    private var useButton: NSButton?
    private var onConnected: ((String, String?, String?) -> Void)?
    private var detected: (sessionKey: String, orgID: String?, email: String?)?
    private var checkID = 0
    private var countedVisible = false
    private var popups: [(window: NSWindow, webView: WKWebView)] = []

    private func makeWebView(configuration: WKWebViewConfiguration, frame: NSRect = .zero) -> WKWebView {
        let webView = WKWebView(frame: frame, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        // Google refuses sign-in from embedded webviews unless the UA looks
        // like desktop Safari.
        webView.customUserAgent = Self.safariUserAgent
        webView.translatesAutoresizingMaskIntoConstraints = false
        return webView
    }

    /// Google sign-in opens a popup; without this WKWebView silently drops it.
    /// The popup gets its own window sharing the default data store (cookies).
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let popupWebView = makeWebView(configuration: configuration, frame: NSRect(x: 0, y: 0, width: 480, height: 680))
        popupWebView.translatesAutoresizingMaskIntoConstraints = true
        popupWebView.autoresizingMask = [.width, .height]
        let popupWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 680),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        popupWindow.isReleasedWhenClosed = false
        popupWindow.title = "Sign in"
        popupWindow.contentView = popupWebView
        popupWindow.center()
        popups.append((popupWindow, popupWebView))
        popupWindow.makeKeyAndOrderFront(nil)
        return popupWebView
    }

    func webViewDidClose(_ webView: WKWebView) {
        guard let index = popups.firstIndex(where: { $0.webView === webView }) else { return }
        let popup = popups.remove(at: index)
        popup.window.orderOut(nil)
        // Release after the hide transition — never deallocate mid-animation.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            popup.window.close()
        }
    }

    func connect(onConnected: @escaping (String, String?, String?) -> Void) {
        self.onConnected = onConnected
        detected = nil
        updateStatus(signedInAs: nil)
        let window = ensureWindow()
        if !countedVisible {
            countedVisible = true
            AppActivation.shared.windowShown()
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        webView?.load(URLRequest(url: URL(string: "https://claude.ai/login")!))
    }

    /// Hide (never close/deallocate mid-callback) and give up our Cmd-Tab slot.
    private func hideWindow() {
        window?.orderOut(nil)
        if countedVisible {
            countedVisible = false
            AppActivation.shared.windowHidden()
        }
    }

    private func ensureWindow() -> NSWindow {
        if let window, webView != nil {
            return window
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let webView = makeWebView(configuration: configuration)

        let label = NSTextField(labelWithString: "Sign in to claude.ai")
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.lineBreakMode = .byTruncatingTail
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let use = NSButton(title: "Use this account", target: self, action: #selector(useClicked))
        use.bezelStyle = .rounded
        use.isEnabled = false
        let switchAccount = NSButton(
            title: "Use a different account",
            target: self,
            action: #selector(switchClicked)
        )
        switchAccount.bezelStyle = .rounded

        let bar = NSStackView(views: [label, use, switchAccount])
        bar.orientation = .horizontal
        bar.spacing = 8
        bar.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        bar.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(bar)
        container.addSubview(webView)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: container.topAnchor),
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.topAnchor.constraint(equalTo: bar.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 660),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = "Connect Claude"
        window.contentView = container
        window.center()
        window.delegate = self
        self.window = window
        self.webView = webView
        self.statusLabel = label
        self.useButton = use
        return window
    }

    @objc private func useClicked() {
        guard let detected, let callback = onConnected else { return }
        onConnected = nil
        self.detected = nil
        hideWindow()
        callback(detected.sessionKey, detected.orgID, detected.email)
    }

    @objc private func switchClicked() {
        checkID += 1
        let store = WKWebsiteDataStore.default().httpCookieStore
        store.getAllCookies { [weak self] cookies in
            let claudeCookies = cookies.filter { Self.isClaudeDomain($0.domain) }
            let group = DispatchGroup()
            for cookie in claudeCookies {
                group.enter()
                store.delete(cookie) { group.leave() }
            }
            group.notify(queue: .main) {
                guard let self else { return }
                self.detected = nil
                self.updateStatus(signedInAs: nil)
                self.webView?.load(URLRequest(url: URL(string: "https://claude.ai/login")!))
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        checkForSessionCookie()
    }

    func windowWillClose(_ notification: Notification) {
        onConnected = nil
        detected = nil
        if countedVisible {
            countedVisible = false
            AppActivation.shared.windowHidden()
        }
    }

    /// True for claude.ai and its subdomains only ("evilclaude.ai" is not).
    nonisolated static func isClaudeDomain(_ domain: String) -> Bool {
        let d = domain.lowercased()
        return d == "claude.ai" || d.hasSuffix(".claude.ai")
    }

    private func checkForSessionCookie() {
        checkID += 1
        let id = checkID
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { [weak self] cookies in
            let session = cookies.first {
                $0.name == "sessionKey" && Self.isClaudeDomain($0.domain) && !$0.value.isEmpty
            }
            let org = cookies.first {
                $0.name == "lastActiveOrg" && Self.isClaudeDomain($0.domain) && !$0.value.isEmpty
            }?.value
            DispatchQueue.main.async {
                guard let self, id == self.checkID else { return }
                guard let session else {
                    self.detected = nil
                    self.updateStatus(signedInAs: nil)
                    return
                }
                self.resolveIdentity(sessionKey: session.value, orgID: org, id: id)
            }
        }
    }

    private func resolveIdentity(sessionKey: String, orgID: String?, id: Int) {
        Task { @MainActor in
            // Request + 610 KB JSON parse run off the main actor.
            let email = await Self.fetchAccountEmail(sessionKey: sessionKey)
            guard id == self.checkID else { return }
            self.detected = (sessionKey, orgID, email)
            self.updateStatus(signedInAs: email)
        }
    }

    private nonisolated static func fetchAccountEmail(sessionKey: String) async -> String? {
        var request = URLRequest(url: URL(string: "https://claude.ai/api/bootstrap")!)
        request.setValue("sessionKey=\(sessionKey)", forHTTPHeaderField: "Cookie")
        request.setValue("https://claude.ai", forHTTPHeaderField: "Origin")
        request.setValue("https://claude.ai", forHTTPHeaderField: "Referer")
        request.setValue(Self.safariUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let account = root["account"] as? [String: Any]
        else { return nil }
        return account["email_address"] as? String
    }

    private func updateStatus(signedInAs email: String?) {
        if let email {
            statusLabel?.stringValue = "Signed in as \(email)"
            useButton?.isEnabled = true
        } else if detected != nil {
            statusLabel?.stringValue = "Session detected"
            useButton?.isEnabled = true
        } else {
            statusLabel?.stringValue = "Sign in to claude.ai"
            useButton?.isEnabled = false
        }
    }
}
