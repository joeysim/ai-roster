import AppKit
import SwiftUI
import AIRosterCore

func providerSymbol(_ provider: Provider) -> String {
    switch provider {
    case .claude: "asterisk"
    case .chatgpt: "hexagon"
    case .lunaroute: "moon.stars"
    }
}

func providerName(_ provider: Provider) -> String {
    switch provider {
    case .claude: "Claude"
    case .chatgpt: "ChatGPT"
    case .lunaroute: "LunaRoute"
    }
}

func providerAssetURL(_ provider: Provider) -> URL? {
    let name = switch provider {
    case .claude: "claude"
    case .chatgpt: "chatgpt"
    case .lunaroute: "lunaroute"
    }
    return Bundle.main.url(forResource: name, withExtension: "png")
        ?? Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "Assets")
}

@MainActor private var providerNSImageCache: [Provider: NSImage] = [:]

/// Decoded favicon, loaded from disk once and cached.
@MainActor
func providerNSImage(_ provider: Provider) -> NSImage? {
    if let cached = providerNSImageCache[provider] { return cached }
    guard let url = providerAssetURL(provider),
          let image = NSImage(contentsOf: url) else { return nil }
    providerNSImageCache[provider] = image
    return image
}

@MainActor
func providerImage(_ provider: Provider) -> Image? {
    guard let nsImage = providerNSImage(provider) else { return nil }
    return Image(nsImage: nsImage)
}

/// Provider favicon, template-rendered so it stays visible in light and dark.
struct ProviderIcon: View {
    let provider: Provider
    var size: CGFloat = 14

    var body: some View {
        if let image = providerImage(provider) {
            image
                .renderingMode(.template)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        } else {
            Image(systemName: providerSymbol(provider))
                .font(.system(size: size * 0.8))
                .frame(width: size, height: size)
        }
    }
}

func usageColor(_ percent: Double) -> Color {
    if percent > 90 { return .red }
    if percent > 70 { return .yellow }
    return .green
}

func lanesColor(inUse: Int, limit: Int, saturated: Bool?) -> Color {
    if saturated == true || (limit > 0 && inUse >= limit) { return .red }
    if limit > 0, Double(inUse) / Double(limit) >= 0.7 { return .yellow }
    return .green
}

func capacityLanesText(_ capacity: LunaRouteCapacity?) -> String? {
    if let inUse = capacity?.now?.inUse, let limit = capacity?.now?.limit {
        return "\(inUse) / \(limit)"
    }
    if let priority = capacity?.priorityLanes {
        return "\(priority) priority"
    }
    return nil
}

func shortNumber(_ value: Double) -> String {
    if value == value.rounded() { return "\(Int(value))" }
    return String(format: "%.2g", value)
}

func capacityHistoryText(_ capacity: LunaRouteCapacity) -> String? {
    var parts: [String] = []
    if let plan = capacity.plan { parts.append("\(plan.capitalized) plan") }
    if let peak = capacity.peak7d { parts.append("peak \(peak)") }
    if let p95 = capacity.p957d { parts.append("p95 \(shortNumber(p95))") }
    if let avg = capacity.avg7d { parts.append("avg \(shortNumber(avg))") }
    if let queued = capacity.queuedPct7d, queued > 0 { parts.append("queued \(shortNumber(queued))%") }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
}


/// Vector, template-rendered "roster rows" glyph: three accounts (dots) with
/// usage bars of decreasing length. Used as the app's brand mark in the UI.
struct RosterGlyph: View {
    var size: CGFloat = 16

    var body: some View {
        Canvas { context, canvasSize in
            let u = canvasSize.width / 16
            let rows: [(y: CGFloat, barWidth: CGFloat)] = [(3.4, 8.5), (8.0, 6.5), (12.6, 4.5)]
            for row in rows {
                let dot = CGRect(
                    x: (2.7 - 1.7) * u, y: (row.y - 1.7) * u,
                    width: 3.4 * u, height: 3.4 * u
                )
                context.fill(Path(ellipseIn: dot), with: .foreground)
                let bar = CGRect(
                    x: 6 * u, y: (row.y - 1.0) * u,
                    width: row.barWidth * u, height: 2 * u
                )
                context.fill(Path(roundedRect: bar, cornerRadius: u), with: .foreground)
            }
        }
        .frame(width: size, height: size)
    }
}
