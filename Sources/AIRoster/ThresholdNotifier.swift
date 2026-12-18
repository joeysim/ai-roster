import Foundation
import UserNotifications
import AIRosterCore

/// Threshold notifications ("Claude · Personal is at 92% …"). Posts at most
/// once per account per level (yellow 70 / red 90) until the reading drops
/// back below the threshold. Driven by UsageService.onCycleComplete.
enum ThresholdNotifier {
    private static let levelsKey = "notifiedLevels"
    private static let enabledKey = "notifyThresholds"

    static func requestPermissionIfNeeded(completion: (@Sendable (Bool) -> Void)? = nil) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            DispatchQueue.main.async { completion?(granted) }
        }
    }

    @MainActor
    static func evaluate(_ service: UsageService) {
        guard UserDefaults.standard.bool(forKey: enabledKey) else { return }
        var levels = (UserDefaults.standard.dictionary(forKey: levelsKey) as? [String: Int]) ?? [:]
        for account in service.accounts {
            guard let entry = service.readings[account.id], entry.state == .ok else { continue }
            let percent = entry.reading?.severityPercent
            let level: Int
            if let percent, percent > 90 { level = 2 }
            else if let percent, percent > 70 { level = 1 }
            else { level = 0 }
            let key = account.id.uuidString
            let previous = levels[key] ?? 0
            if level > previous {
                levels[key] = level
                post(account: account, reading: entry.reading, percent: percent ?? 0, level: level)
            } else if level < previous {
                levels[key] = level
            }
        }
        UserDefaults.standard.set(levels, forKey: levelsKey)
    }

    @MainActor
    private static func post(account: Account, reading: ProviderReading?, percent: Double, level: Int) {
        let content = UNMutableNotificationContent()
        let providerName = account.provider.rawValue.capitalized
        content.title = "\(providerName) · \(account.label) is at \(Format.percent(percent))"
        var detail = level >= 2 ? "Nearly out" : "Getting close"
        if let window = reading?.windows.max(by: { $0.usedPercent < $1.usedPercent }),
           let resetsAt = window.resetsAt {
            detail += " — \(window.name) resets \(Format.resetLabel(until: resetsAt, now: Date()).replacingOccurrences(of: "resets ", with: ""))"
        }
        content.body = detail
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "threshold-\(account.id.uuidString)-\(level)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}
