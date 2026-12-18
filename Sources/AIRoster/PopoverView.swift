import AppKit
import SwiftUI
import AIRosterCore

struct PopoverView: View {
    @Environment(UsageService.self) private var service
    @AppStorage("sortMode") private var sortModeRaw = "worst"

    var body: some View {
        content
            .frame(width: 340)
            .task { await service.refreshAll() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if service.accounts.isEmpty {
                emptyState
            } else {
                accountsList
            }
            footer
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    RosterGlyph(size: 13)
                    Text("AI Roster").font(.system(size: 13, weight: .semibold))
                }
                Text(updatedText).font(.system(size: 10.5)).foregroundStyle(.tertiary)
            }
            Spacer()
            Picker("Order", selection: $sortModeRaw) {
                Text("Worst").tag("worst")
                Text("Grouped").tag("grouped")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 116)
            IconButton(systemName: "arrow.clockwise", help: "Refresh") {
                Task { await service.refreshAll(force: true) }
            }
            IconButton(systemName: "gearshape", help: "Settings") {
                SettingsWindowController.shared.show(service: service)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    @ViewBuilder private var accountsList: some View {
        if service.accounts.count > 8 {
            ScrollView { listBody }
                .frame(maxHeight: 460)
        } else {
            listBody
        }
    }

    @ViewBuilder private var listBody: some View {
        if sortModeRaw == "grouped" {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Provider.allCases, id: \.self) { provider in
                    let owned = service.accounts.filter { $0.provider == provider }
                    if !owned.isEmpty {
                        providerHeader(provider)
                        ForEach(Array(owned.enumerated()), id: \.element.id) { index, account in
                            if index > 0 { rowDivider }
                            DenseAccountRow(account: account, showProvider: false)
                        }
                    }
                }
            }
        } else {
            let sorted = service.sortedWorstFirst()
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(sorted.enumerated()), id: \.element.id) { index, account in
                    if index > 0 { rowDivider }
                    DenseAccountRow(account: account, showProvider: true)
                }
            }
        }
    }

    private var rowDivider: some View {
        Divider().padding(.leading, 39)
    }

    private func providerHeader(_ provider: Provider) -> some View {
        HStack(spacing: 5) {
            ProviderIcon(provider: provider, size: 11)
            Text(providerName(provider).uppercased())
                .font(.system(size: 10, weight: .semibold))
                .kerning(0.6)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 3)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            RosterGlyph(size: 32)
                .foregroundStyle(.secondary)
                .padding(.bottom, 2)
            Text("No accounts yet").font(.system(size: 13, weight: .semibold))
            Text("Paste a Claude, ChatGPT or LunaRoute credential to start tracking usage.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Add account") {
                SettingsWindowController.shared.show(service: service)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 22)
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(.quaternary.opacity(0.4))
        .overlay(alignment: .top) { Divider() }
    }

    private var updatedText: String {
        guard let latest = service.readings.values.compactMap(\.fetchedAt).max() else {
            return "Loading…"
        }
        return "Updated \(latest.formatted(date: .omitted, time: .shortened))"
    }
}

private struct IconButton: View {
    let systemName: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct DenseAccountRow: View {
    @Environment(UsageService.self) private var service
    let account: Account
    let showProvider: Bool

    var body: some View {
        let entry = service.readings[account.id]
        let presentation = RowPresentation(
            account: account,
            reading: entry?.reading,
            state: entry?.state ?? .idle
        )
        HStack(alignment: .top, spacing: 9) {
            if showProvider {
                ProviderIcon(provider: account.provider, size: 14)
                    .padding(.top, 2)
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(account.label)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    if showProvider {
                        Text(providerName(account.provider))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    if let plan = account.plan {
                        Text(plan)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.tertiary)
                            .fixedSize()
                    }
                    Spacer()
                    Text(presentation.value)
                        .font(.system(size: 14, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(presentation.color)
                }
                UsageBar(fraction: presentation.fraction, tint: presentation.color)
                Text(presentation.meta)
                    .font(.system(size: 10))
                    .foregroundStyle(presentation.metaColor)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .opacity(entry?.state == .stale ? 0.65 : 1)
    }
}

private struct RowPresentation {
    var value: String
    var fraction: Double
    var color: Color
    var meta: String
    var metaColor: Color

    init(account: Account, reading: ProviderReading?, state: ReadingState) {
        value = "—"
        fraction = 0
        color = .secondary
        meta = "Not fetched"
        metaColor = .secondary

        switch state {
        case .needsAuth:
            color = .red
            meta = "Re-auth needed — remove and re-add in Settings"
            metaColor = .red
            return
        case .error(let message):
            color = .red
            meta = message
            metaColor = .red
            return
        case .idle, .ok, .stale:
            break
        }

        guard let reading else { return }

        if let worst = reading.windows.max(by: { $0.usedPercent < $1.usedPercent }) {
            value = Format.percent(worst.usedPercent)
            fraction = min(max(worst.usedPercent / 100, 0), 1)
            color = usageColor(worst.usedPercent)
            var text = worst.name
            if let resetsAt = worst.resetsAt {
                text += " · " + Format.resetLabel(until: resetsAt, now: Date())
            }
            meta = text
        } else if let capacity = reading.capacity, let pool = capacity.now,
                  let inUse = pool.inUse, let limit = pool.limit {
            value = "\(inUse) / \(limit)"
            fraction = limit > 0 ? Double(inUse) / Double(limit) : 0
            color = lanesColor(inUse: inUse, limit: limit, saturated: pool.saturated)
            var parts = ["lanes"]
            if let background = capacity.backgroundNow, let bgInUse = background.inUse,
               let bgLimit = background.limit, bgLimit > 0 {
                parts.append("overflow \(bgInUse)/\(bgLimit)")
            }
            if let peak = capacity.peak7d { parts.append("peak \(peak)") }
            if let tokens = reading.totalTokens { parts.append("\(Format.counter(tokens)) tokens") }
            meta = parts.joined(separator: " · ")
        } else if let tokens = reading.totalTokens {
            value = Format.counter(tokens)
            meta = "7-day tokens"
        }

        if state == .stale {
            meta += " · stale"
            metaColor = .yellow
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
        .frame(height: 5)
    }
}
