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
        .task { await service.refreshIfStale() }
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
                                HStack(spacing: 5) {
                                    ProviderIcon(provider: provider, size: 13)
                                    Text(providerName(provider))
                                }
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
    @State private var renaming = false
    @State private var confirmRemove = false
    @State private var draftLabel = ""

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            ProviderIcon(provider: account.provider, size: 18)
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
            Menu {
                Button("Rename…") {
                    draftLabel = account.label
                    renaming = true
                }
                Divider()
                Button("Remove Account…", role: .destructive) { confirmRemove = true }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Rename or remove \(account.label)")
        }
        .padding(.vertical, 4)
        .alert("Rename Account", isPresented: $renaming) {
            TextField("Label", text: $draftLabel)
            Button("Save") { service.renameAccount(account.id, label: draftLabel) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Choose a name for this account.")
        }
        .alert("Remove \(account.label)?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) { service.removeAccount(account.id) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its saved credential will be deleted.")
        }
    }

    private var entry: AccountReading? { service.readings[account.id] }

    private var summaryText: String? {
        guard let reading = entry?.reading else { return nil }
        if let window = reading.windows.max(by: { $0.usedPercent < $1.usedPercent }) {
            return "\(window.name) \(Format.percent(window.usedPercent))"
        }
        if let lanes = capacityLanesText(reading.capacity) {
            return "Lanes \(lanes)"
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
        if let pool = entry?.reading?.capacity?.now, let inUse = pool.inUse, let limit = pool.limit {
            return lanesColor(inUse: inUse, limit: limit, saturated: pool.saturated)
        }
        return .primary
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
