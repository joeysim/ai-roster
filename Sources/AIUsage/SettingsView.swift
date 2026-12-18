import SwiftUI
import AIUsageCore

struct SettingsView: View {
    @Environment(UsageService.self) private var service
    @State private var showingAdd = false
    @State private var renameTarget: Account?
    @State private var renameDraft = ""
    @State private var removeTarget: Account?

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
        .alert("Rename Account", isPresented: renamePresented) {
            TextField("Label", text: $renameDraft)
            Button("Save") {
                if let target = renameTarget {
                    service.renameAccount(target.id, label: renameDraft)
                }
                renameTarget = nil
            }
            Button("Cancel", role: .cancel) { renameTarget = nil }
        } message: {
            Text("Choose a name for this account.")
        }
        .alert(removeTitle, isPresented: removePresented) {
            Button("Remove", role: .destructive) {
                if let target = removeTarget {
                    service.removeAccount(target.id)
                }
                removeTarget = nil
            }
            Button("Cancel", role: .cancel) { removeTarget = nil }
        } message: {
            Text("Its saved credential will be deleted.")
        }
    }

    private var renamePresented: Binding<Bool> {
        Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )
    }

    private var removePresented: Binding<Bool> {
        Binding(
            get: { removeTarget != nil },
            set: { if !$0 { removeTarget = nil } }
        )
    }

    private var removeTitle: String {
        removeTarget.map { "Remove \($0.label)?" } ?? "Remove account?"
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
                                    AccountSettingsRow(
                                        account: account,
                                        onRename: {
                                            renameDraft = account.label
                                            // defer past the menu's dismissal before presenting the alert
                                            DispatchQueue.main.async { renameTarget = account }
                                        },
                                        onRemove: {
                                            DispatchQueue.main.async { removeTarget = account }
                                        }
                                    )
                                }
                                .onMove { offsets, destination in
                                    service.moveAccounts(
                                        of: provider, fromOffsets: offsets, toOffset: destination
                                    )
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
    let onRename: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.tertiary)
                .frame(width: 12)
                .help("Drag to reorder")
                .accessibilityHidden(true)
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
                Button("Move Up") { service.moveAccount(account.id, direction: .up) }
                    .disabled(!canMove(.up))
                Button("Move Down") { service.moveAccount(account.id, direction: .down) }
                    .disabled(!canMove(.down))
                Divider()
                Button("Rename…") { onRename() }
                Divider()
                Button("Remove Account…", role: .destructive) { onRemove() }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Reorder, rename or remove \(account.label)")
        }
        .padding(.vertical, 4)
    }

    private func canMove(_ direction: MoveDirection) -> Bool {
        let group = service.accounts.filter { $0.provider == account.provider }
        guard let index = group.firstIndex(where: { $0.id == account.id }) else { return false }
        return direction == .up ? index > 0 : index < group.count - 1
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
