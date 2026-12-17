import SwiftUI
import AIUsageCore

struct SettingsView: View {
    @Environment(UsageService.self) private var service
    @State private var showingAdd = false

    var body: some View {
        Group {
            if showingAdd {
                ScrollView {
                    AddAccountView(onDone: { showingAdd = false })
                }
            } else {
                accountsList
            }
        }
        .frame(minWidth: 480, minHeight: 340)
        .task { await service.refreshAll() }
    }

    private var accountsList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Accounts").font(.headline)
                Spacer()
                Button {
                    showingAdd = true
                } label: {
                    Label("Add account", systemImage: "plus")
                }
            }
            .padding(16)
            if service.accounts.isEmpty {
                Text("No accounts yet. Add one to start tracking usage.")
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                Spacer()
            } else {
                List {
                    ForEach(Provider.allCases, id: \.self) { provider in
                        let owned = service.accounts.filter { $0.provider == provider }
                        if !owned.isEmpty {
                            Section {
                                ForEach(owned) { account in
                                    AccountSettingsRow(account: account)
                                }
                            } header: {
                                Label(providerName(provider), systemImage: providerSymbol(provider))
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct AccountSettingsRow: View {
    @Environment(UsageService.self) private var service
    let account: Account

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: providerSymbol(account.provider))
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(account.label).fontWeight(.medium)
                if let key = account.accountKey, !key.isEmpty {
                    Text(key)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if let summary = summaryText {
                    Text(summary)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(summaryColor)
                }
                statusView
            }
            Button(role: .destructive) {
                service.removeAccount(account.id)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Remove account")
        }
        .padding(.vertical, 4)
    }

    private var entry: AccountReading? { service.readings[account.id] }

    private var summaryText: String? {
        guard let reading = entry?.reading else { return nil }
        if let window = reading.windows.max(by: { $0.usedPercent < $1.usedPercent }) {
            return "\(window.name) \(Format.percent(window.usedPercent))"
        }
        if let lanes = reading.lanes, let lanesText = lanesSummary(lanes) {
            return lanesText
        }
        if let tokens = reading.totalTokens {
            return "\(Format.counter(tokens)) tokens"
        }
        return nil
    }

    private var summaryColor: Color {
        if let worst = entry?.reading?.windows.map(\.usedPercent).max() {
            return usageColor(worst)
        }
        if let status = entry?.reading?.lanes?.status {
            return statusColor(status)
        }
        return .primary
    }

    private func lanesSummary(_ lanes: LunaRouteLanes) -> String? {
        var parts: [String] = []
        if let interactive = lanes.interactiveLanes { parts.append("\(interactive) interactive") }
        if let background = lanes.backgroundLanes { parts.append("\(background) background") }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " · ") + " lanes"
    }

    @ViewBuilder private var statusView: some View {
        switch entry?.state ?? .idle {
        case .ok:
            if let at = entry?.fetchedAt {
                Text("Updated \(at.formatted(date: .omitted, time: .shortened))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        case .idle:
            Text("Not fetched").font(.caption2).foregroundStyle(.secondary)
        case .stale:
            Text("Stale").font(.caption2).foregroundStyle(.yellow)
        case .needsAuth:
            Text("Re-auth needed").font(.caption2).foregroundStyle(.red)
        case .error(let message):
            Text(message).font(.caption2).foregroundStyle(.red).lineLimit(1)
        }
    }
}
