import AppKit

/// The app is a menu-bar-only accessory (`LSUIElement`, `.accessory`), so it
/// never shows in Cmd-Tab. While any real window (Settings, Claude login) is
/// visible it becomes a `.regular` app (Cmd-Tab + Dock work); when the last
/// window closes it reverts to `.accessory` and disappears from the switcher.
@MainActor
final class AppActivation {
    static let shared = AppActivation()
    private var visibleWindows = 0

    func windowShown() {
        visibleWindows += 1
        if visibleWindows == 1 {
            NSApp.setActivationPolicy(.regular)
        }
    }

    func windowHidden() {
        visibleWindows = max(0, visibleWindows - 1)
        if visibleWindows == 0 {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}
