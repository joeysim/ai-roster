import SwiftUI
import AIUsageCore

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

func usageColor(_ percent: Double) -> Color {
    if percent > 90 { return .red }
    if percent > 70 { return .yellow }
    return .green
}

func statusColor(_ status: String) -> Color {
    switch status.lowercased() {
    case "ok": .green
    case "elevated": .yellow
    case "saturated": .red
    default: .secondary
    }
}
