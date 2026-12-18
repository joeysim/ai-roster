import AppKit
import SwiftUI
import AIRosterCore

struct PopoverView: View {
    @Environment(UsageService.self) private var service
    @Environment(UpdateController.self) private var updates
    @AppStorage("sortMode") private var sortModeRaw = "worst"
    @State private var hoveredRow: UUID?
    @State private var showRefreshTip = false

    var body: some View {
        content
            .frame(width: 340)
            .background(GlassPanelBackground())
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
            HStack(spacing: 5) {
                RosterGlyph(size: 13)
                Text("AI Roster").font(.system(size: 13, weight: .semibold))
            }
            Spacer()
            GlassSegmentedControl(
                options: [
                    .init(title: "Worst", value: "worst"),
                    .init(title: "Grouped", value: "grouped"),
                ],
                selection: $sortModeRaw
            )
            GlassIconButton(
                systemName: "arrow.clockwise",
                help: "Refresh now",
                spinning: service.isRefreshing,
                onHover: { inside in
                    withAnimation(.easeOut(duration: 0.16)) { showRefreshTip = inside }
                }
            ) {
                Task { await service.refreshAll(force: true) }
            }
            GlassIconButton(systemName: "gearshape", help: "Settings") {
                SettingsWindowController.shared.show(service: service)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .overlay(alignment: .topTrailing) {
            if showRefreshTip {
                Text("Refresh now · auto every \(refreshMinutes) min")
                    .font(.system(size: 10.5))
                    .glassBubble(cornerRadius: 11)
                    .offset(x: -8, y: 40)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topTrailing)))
            }
        }
        .zIndex(1)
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
                            if index > 0 {
                                rowDivider(hidden: isHoverNear(owned[index - 1].id, account.id))
                            }
                            DenseAccountRow(account: account, showProvider: false, hoveredRow: $hoveredRow)
                        }
                    }
                }
            }
        } else {
            let sorted = service.sortedWorstFirst()
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(sorted.enumerated()), id: \.element.id) { index, account in
                    if index > 0 {
                        rowDivider(hidden: isHoverNear(sorted[index - 1].id, account.id))
                    }
                    DenseAccountRow(account: account, showProvider: true, hoveredRow: $hoveredRow)
                }
            }
        }
    }

    private func isHoverNear(_ a: UUID, _ b: UUID) -> Bool {
        hoveredRow == a || hoveredRow == b
    }

    private func rowDivider(hidden: Bool) -> some View {
        Rectangle()
            .fill(LinearGradient(
                colors: [.white.opacity(0.16), .white.opacity(0.03)],
                startPoint: .leading, endPoint: .trailing
            ))
            .frame(height: 1)
            .padding(.leading, 42)
            .padding(.trailing, 12)
            .opacity(hidden ? 0 : 1)
            .animation(.easeOut(duration: 0.12), value: hidden)
    }

    private func providerHeader(_ provider: Provider) -> some View {
        HStack(spacing: 5) {
            ProviderIcon(provider: provider, size: 11)
            Text(providerName(provider).uppercased())
                .font(.system(size: 10, weight: .semibold))
                .kerning(0.6)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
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
            .buttonStyle(GlassPillButtonStyle(prominent: true))
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 22)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(updatedText).font(.system(size: 10.5)).foregroundStyle(.tertiary)
            Spacer()
            if let release = updates.availableRelease {
                Button("Install \(release.tagName)") {
                    Task { await updates.installAvailableUpdate() }
                }
                .buttonStyle(GlassPillButtonStyle(prominent: true))
            }
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(GlassPillButtonStyle())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(LinearGradient(
            colors: [.white.opacity(0.09), .white.opacity(0.02)],
            startPoint: .top, endPoint: .bottom
        ))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(LinearGradient(
                    colors: [.white.opacity(0.16), .white.opacity(0.04)],
                    startPoint: .leading, endPoint: .trailing
                ))
                .frame(height: 1)
        }
    }

    private var updatedText: String {
        guard let latest = service.readings.values.compactMap(\.fetchedAt).max() else {
            return "Loading…"
        }
        return "Updated \(latest.formatted(date: .omitted, time: .shortened))"
    }

    private var refreshMinutes: Int {
        let minutes = UserDefaults.standard.integer(forKey: "refreshMinutes")
        return minutes > 0 ? minutes : 5
    }
}

private struct DenseAccountRow: View {
    @Environment(UsageService.self) private var service
    let account: Account
    let showProvider: Bool
    @Binding var hoveredRow: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                        .foregroundStyle(presentation.tint.base)
                        .contentTransition(.numericText())
                        .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: presentation.value)
                }
                UsageBar(
                    fraction: presentation.fraction,
                    tint: presentation.tint,
                    accessibilityText: "\(presentation.value) used"
                )
                Text(presentation.meta)
                    .font(.system(size: 10))
                    .foregroundStyle(presentation.metaColor)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassHoverRow(hoveredRow == account.id)
        .padding(.horizontal, 4)
        .opacity(entry?.state == .stale ? 0.65 : 1)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside {
                hoveredRow = account.id
            } else if hoveredRow == account.id {
                hoveredRow = nil
            }
        }
    }
}

private struct RowPresentation {
    var value: String
    var fraction: Double
    var tint: UsageTint
    var meta: String
    var metaColor: Color

    init(account: Account, reading: ProviderReading?, state: ReadingState) {
        value = "—"
        fraction = 0
        tint = .secondary
        meta = "Not fetched"
        metaColor = .secondary

        switch state {
        case .needsAuth:
            tint = .red
            meta = "Re-auth needed — remove and re-add in Settings"
            metaColor = .red
            return
        case .error(let message):
            tint = .red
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
            tint = usageTint(worst.usedPercent)
            var text = worst.name
            if let resetsAt = worst.resetsAt {
                text += " · " + Format.resetLabel(until: resetsAt, now: Date())
            }
            meta = text
        } else if let capacity = reading.capacity, let pool = capacity.now,
                  let inUse = pool.inUse, let limit = pool.limit {
            value = "\(inUse) / \(limit)"
            fraction = limit > 0 ? Double(inUse) / Double(limit) : 0
            tint = lanesTint(inUse: inUse, limit: limit, saturated: pool.saturated)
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
