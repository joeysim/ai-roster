import AppKit
import SwiftUI
import AIRosterCore

/// The SwiftUI `Settings` scene + `SettingsLink` never surfaced a window in
/// this accessory (menu-bar-only) app, so the settings window is managed
/// directly: created once, activated and brought to front on demand.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show(service: UsageService) {
        // Close the menu bar popover first so the settings window is alone on screen.
        if let key = NSApp.keyWindow, key !== window {
            key.close()
        }
        if window == nil {
            let hosting = NSHostingView(
                rootView: SettingsView().environment(service).environment(UpdateController.shared)
            )
            let effect = NSVisualEffectView()
            effect.material = .underWindowBackground
            effect.blendingMode = .behindWindow
            effect.state = .active
            hosting.translatesAutoresizingMaskIntoConstraints = false
            effect.addSubview(hosting)
            NSLayoutConstraint.activate([
                hosting.topAnchor.constraint(equalTo: effect.topAnchor),
                hosting.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
                hosting.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
            ])
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 580, height: 540),
                styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.title = "AI Roster Settings"
            window.isOpaque = false
            window.backgroundColor = .clear
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.contentView = effect
            window.isReleasedWhenClosed = false
            window.center()
            window.delegate = self
            self.window = window
        }
        if let window, !window.isVisible {
            AppActivation.shared.windowShown()
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        AppActivation.shared.windowHidden()
    }
}
