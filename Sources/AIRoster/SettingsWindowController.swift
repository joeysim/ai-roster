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
            let hosting = NSHostingView(rootView: SettingsView().environment(service))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 540, height: 440),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.title = "AI Roster Settings"
            window.contentView = hosting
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
