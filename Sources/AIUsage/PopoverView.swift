import AppKit
import SwiftUI
import AIUsageCore

struct PopoverView: View {
    @Environment(UsageService.self) private var service
    @State private var showingAdd = false

    var body: some View {
        Group {
            if showingAdd {
                AddAccountView(onDone: { showingAdd = false })
            } else {
                content
            }
        }
        .frame(width: 340)
        .task { await service.refreshAll() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if service.accounts.isEmpty {
                        Text("No accounts yet. Add one to start tracking usage.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                    }
                    ForEach(Provider.allCases, id: \.self) { provider in
                        let owned = service.accounts.filter { $0.provider == provider }
                        if !owned.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 5) {
                                    ProviderIcon(provider: provider, size: 13)
                                    Text(providerName(provider))
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                ForEach(owned) { account in
                                    AccountRowView(account: account)
                                }
                            }
                        }
                    }
                }
                .padding(12)
            }
            Divider()
            HStack {
                Button("Refresh") { Task { await service.refreshAll() } }
                Spacer()
                SettingsLink {
                    Image(systemName: "gear")
                }
                .buttonStyle(.borderless)
                .help("Settings")
                .accessibilityLabel("Settings")
                Button("Add account") { showingAdd = true }
                Button("Quit") { NSApp.terminate(nil) }
            }
            .padding(10)
        }
    }
}

private struct AccountRowView: View {
    @Environment(UsageService.self) private var service
    let account: Account

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(account.label)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Spacer()
                Button(role: .destructive) {
                    service.removeAccount(account.id)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Remove account")
            }
            if let reading = service.readings[account.id]?.reading {
                if !reading.windows.isEmpty {
                    ForEach(Array(reading.windows.enumerated()), id: \.offset) { _, window in
                        WindowRow(window: window)
                    }
                } else if reading.totalTokens != nil || reading.capacity != nil {
                    if let capacity = reading.capacity {
                        CapacityView(capacity: capacity)
                    }
                    if let tokens = reading.totalTokens, let requests = reading.totalRequests {
                        Text("7-day: \(Format.counter(tokens)) tokens · \(Format.counter(requests)) requests")
                            .font(.caption)
                    }
                    if !reading.statGroups.isEmpty {
                        StatBars(groups: reading.statGroups)
                    }
                }
            }
            stateBadge
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder private var stateBadge: some View {
        switch service.readings[account.id]?.state {
        case .needsAuth:
            Text("Re-auth needed — remove and re-add the account")
                .font(.caption2)
                .foregroundStyle(.red)
        case .stale:
            if let fetchedAt = service.readings[account.id]?.fetchedAt {
                Text("updated \(fetchedAt.formatted(date: .omitted, time: .shortened))")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        case .error(let message):
            Text(message).font(.caption2).foregroundStyle(.red)
        default:
            EmptyView()
        }
    }
}

private struct UsageBar: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule()
                    .fill(tint)
                    .frame(width: max(4, geo.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: 6)
    }
}

private struct WindowRow: View {
    let window: UsageWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(window.name).font(.caption)
                Spacer()
                Text(Format.percent(window.usedPercent))
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(usageColor(window.usedPercent))
            }
            UsageBar(fraction: window.usedPercent / 100, tint: usageColor(window.usedPercent))
            if let resetsAt = window.resetsAt {
                Text(Format.resetLabel(until: resetsAt, now: Date()))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct CapacityView: View {
    let capacity: LunaRouteCapacity

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let pool = capacity.now, let inUse = pool.inUse, let limit = pool.limit {
                let tint = lanesColor(inUse: inUse, limit: limit, saturated: pool.saturated)
                HStack {
                    Text("Lanes used").font(.caption)
                    Spacer()
                    Text("\(inUse) / \(limit)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(tint)
                }
                UsageBar(fraction: limit > 0 ? Double(inUse) / Double(limit) : 0, tint: tint)
            } else if let summary = capacityLanesText(capacity) {
                Text("Lanes: \(summary)").font(.caption)
            }
            if let background = capacity.backgroundNow, let inUse = background.inUse,
               let limit = background.limit, limit > 0 {
                Text("Overflow lanes: \(inUse) / \(limit)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if let stats = capacityHistoryText(capacity) {
                Text(stats).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

private struct StatBars: View {
    let groups: [StatGroup]

    var body: some View {
        let total = groups.reduce(0) { $0 + $1.totalTokens }
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(groups.prefix(3).enumerated()), id: \.offset) { _, group in
                let share = total > 0 ? Double(group.totalTokens) / Double(total) * 100 : 0
                HStack {
                    Text(group.name)
                        .font(.caption2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Text(share > 0 && share < 1 ? "<1%" : Format.percent(share))
                        .font(.caption2.monospacedDigit())
                }
            }
        }
    }
}
