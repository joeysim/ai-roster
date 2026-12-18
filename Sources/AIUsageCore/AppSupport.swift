import Foundation

/// Default on-disk location for non-secret app state (accounts.json,
/// throttle.json). Fresh installs get `~/Library/Application Support/AI Roster`;
/// older installs that still have `AIUsage` are moved over once.
public enum AppSupport {
    public static func directory(base: URL? = nil) -> URL {
        let base = base ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let current = base.appendingPathComponent("AI Roster", isDirectory: true)
        let legacy = base.appendingPathComponent("AIUsage", isDirectory: true)
        let fm = FileManager.default
        if !fm.fileExists(atPath: current.path), fm.fileExists(atPath: legacy.path) {
            do {
                try fm.moveItem(at: legacy, to: current)
            } catch {
                return legacy
            }
        }
        return current
    }
}
