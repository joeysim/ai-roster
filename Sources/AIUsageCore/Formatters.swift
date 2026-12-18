import Foundation

public enum Format {
    /// Human label for a subscription/plan identifier from any provider
    /// ("prolite" -> "Pro Lite", "teams" -> "Teams", "api_individual" -> "Api Individual").
    public static func planName(_ raw: String) -> String {
        switch raw.lowercased() {
        case "prolite": return "Pro Lite"
        case "plus": return "Plus"
        case "pro": return "Pro"
        case "free": return "Free"
        case "team", "teams": return "Teams"
        case "enterprise": return "Enterprise"
        case "edu": return "Edu"
        case "max": return "Max"
        default: return raw.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    public static func percent(_ value: Double) -> String {
        let clamped = min(100, max(0, value))
        return "\(Int(clamped.rounded()))%"
    }

    public static func counter(_ n: Int) -> String {
        let magnitude = abs(Double(n))
        let (divisor, suffix): (Double, String)
        if magnitude >= 1_000_000_000 { (divisor, suffix) = (1_000_000_000, "B") }
        else if magnitude >= 1_000_000 { (divisor, suffix) = (1_000_000, "M") }
        else if magnitude >= 1_000 { (divisor, suffix) = (1_000, "k") }
        else { return "\(n)" }
        var text = String(format: "%.1f", Double(n) / divisor)
        if text.hasSuffix(".0") { text.removeLast(2) }
        return text + suffix
    }

    public static func windowName(seconds: Int) -> String {
        if seconds == 86_400 { return "daily" }
        if seconds > 0, seconds % 86_400 == 0 { return "\(seconds / 86_400)-day" }
        if seconds > 0, seconds % 3_600 == 0 { return "\(seconds / 3_600)-hour" }
        return "\(max(1, seconds / 3_600))-hour"
    }

    public static func resetLabel(until date: Date, now: Date) -> String {
        let seconds = date.timeIntervalSince(now)
        guard seconds > 0 else { return "resetting" }
        let totalMinutes = Int(ceil(seconds / 60))
        if totalMinutes < 60 { return "resets in \(totalMinutes)m" }
        if totalMinutes < 1_440 {
            let h = totalMinutes / 60
            let m = totalMinutes % 60
            return m == 0 ? "resets in \(h)h" : "resets in \(h)h \(m)m"
        }
        let d = totalMinutes / 1_440
        let h = (totalMinutes % 1_440) / 60
        return h == 0 ? "resets in \(d)d" : "resets in \(d)d \(h)h"
    }
}
