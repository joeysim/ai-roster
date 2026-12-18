import SwiftUI
import UniformTypeIdentifiers
import AIRosterCore

struct DropIndicator: Equatable {
    var targetID: UUID
    var above: Bool
}

private struct RowHeightKey: PreferenceKey {
    static var defaultValue: [UUID: CGFloat] { [:] }
    static func reduce(value: inout [UUID: CGFloat], nextValue: () -> [UUID: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

enum SettingsTab: String, CaseIterable, Hashable {
    case accounts, general, notifications

    var title: String {
        switch self {
        case .accounts: "Accounts"
        case .general: "General"
        case .notifications: "Notifications"
        }
    }
}

struct SettingsView: View {
    /// The window uses `.fullSizeContentView` (glass behind the titlebar), so
    /// the toolbar keeps room for the traffic lights. The offscreen screen
    /// dump renders the view without a titlebar and turns this off.
    var reservesTitlebarSpace = true
    @Environment(UsageService.self) private var service
    @State private var tab: SettingsTab = .accounts
    @State private var showingAdd = false
    @State private var renameTarget: Account?
    @State private var renameDraft = ""
    @State private var removeTarget: Account?
    @State private var dragging: Account?
    @State private var dropIndicator: DropIndicator?
    @State private var rowHeights: [UUID: CGFloat] = [:]

    var body: some View {
        Group {
            if showingAdd {
                ScrollView {
                    AddAccountView(onDone: { showingAdd = false })
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    toolbar
                    switch tab {
                    case .accounts:
                        accountsPane
                    case .general:
                        GeneralPane()
                    case .notifications:
                        NotificationsPane()
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(minWidth: 560, minHeight: 500)
        .background(SettingsGlassTint())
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

    private var toolbar: some View {
        HStack(spacing: 8) {
            RosterGlyph(size: 16)
            Text("Settings").font(.system(size: 14, weight: .semibold))
            Spacer()
            GlassSegmentedControl(
                options: SettingsTab.allCases.map { .init(title: $0.title, value: $0) },
                selection: $tab,
                fontSize: 11.5
            )
        }
        .padding(.leading, reservesTitlebarSpace ? 78 : 14)
        .padding(.trailing, 14)
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    // MARK: Accounts

    private var accountsPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            if service.accounts.isEmpty {
                Text("No accounts yet. Add one to start tracking usage.")
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Provider.allCases, id: \.self) { provider in
                            let owned = service.accounts.filter { $0.provider == provider }
                            if !owned.isEmpty {
                                sectionHeader(provider)
                                ForEach(Array(owned.enumerated()), id: \.element.id) { index, account in
                                    if index > 0 {
                                        Rectangle()
                                            .fill(LinearGradient(
                                                colors: [.white.opacity(0.16), .white.opacity(0.03)],
                                                startPoint: .leading, endPoint: .trailing
                                            ))
                                            .frame(height: 1)
                                            .padding(.leading, 46)
                                            .padding(.trailing, 8)
                                    }
                                    row(for: account)
                                }
                            }
                        }
                        Spacer(minLength: 8)
                    }
                    .padding(.horizontal, 8)
                    .onPreferenceChange(RowHeightKey.self) { heights in
                        // Only publish when a height actually changed — writing state on
                        // every layout pass caused a hover re-render feedback loop.
                        var changed = false
                        for (id, height) in heights where rowHeights[id] != height {
                            changed = true
                            break
                        }
                        if changed {
                            rowHeights.merge(heights) { _, new in new }
                        }
                    }
                }
            }
            HStack {
                Button("＋ Add account") { showingAdd = true }
                    .buttonStyle(GlassPillButtonStyle(prominent: true))
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }

    private func sectionHeader(_ provider: Provider) -> some View {
        HStack(spacing: 5) {
            ProviderIcon(provider: provider, size: 13)
            Text(providerName(provider))
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.top, 14)
        .padding(.bottom, 4)
    }

    private func row(for account: Account) -> some View {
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
        .background(GeometryReader { proxy in
            Color.clear.preference(key: RowHeightKey.self, value: [account.id: proxy.size.height])
        })
        .overlay(alignment: .top) {
            if let indicator = dropIndicator, indicator.targetID == account.id, indicator.above {
                insertionLine
            }
        }
        .overlay(alignment: .bottom) {
            if let indicator = dropIndicator, indicator.targetID == account.id, !indicator.above {
                insertionLine
            }
        }
        .animation(.easeOut(duration: 0.1), value: dropIndicator)
        .contentShape(Rectangle())
        .onDrag {
            dragging = account
            return NSItemProvider(object: account.id.uuidString as NSString)
        }
        .onDrop(of: [UTType.plainText], delegate: AccountDropDelegate(
            targetID: account.id,
            rowHeight: rowHeights[account.id] ?? 46,
            indicator: $dropIndicator,
            dragging: $dragging,
            onMove: { draggedID, targetID, above in
                service.moveAccount(draggedID, relativeTo: targetID, above: above)
            }
        ))
    }

    private var insertionLine: some View {
        Capsule()
            .fill(Color.accentColor)
            .frame(height: 2.5)
            .padding(.horizontal, 10)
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
}

// MARK: - Drop delegate

private struct AccountDropDelegate: DropDelegate {
    let targetID: UUID
    let rowHeight: CGFloat
    @Binding var indicator: DropIndicator?
    @Binding var dragging: Account?
    let onMove: (UUID, UUID, Bool) -> Void

    func dropEntered(info: DropInfo) { update(info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        update(info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if indicator?.targetID == targetID { indicator = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        let dragged = dragging
        indicator = nil
        dragging = nil
        guard let dragged, dragged.id != targetID else { return false }
        onMove(dragged.id, targetID, info.location.y < rowHeight / 2)
        return true
    }

    private func update(_ info: DropInfo) {
        guard let dragged = dragging, dragged.id != targetID else { return }
        indicator = DropIndicator(targetID: targetID, above: info.location.y < rowHeight / 2)
    }
}

// MARK: - Account row

private struct AccountSettingsRow: View {
    @Environment(UsageService.self) private var service
    let account: Account
    let onRename: () -> Void
    let onRemove: () -> Void
    @State private var hovering = false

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
                HStack(spacing: 6) {
                    Text(account.label).fontWeight(.medium)
                    if let plan = account.plan {
                        Text(plan)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.primary.opacity(0.09)))
                    }
                }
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
        .padding(.vertical, 7)
        .padding(.horizontal, 8)
        .glassHoverRow(hovering)
        .onHover { hovering = $0 }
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

// MARK: - Setting row helper

private struct SettingRow<Control: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var control: () -> Control
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12.5))
                Text(subtitle).font(.system(size: 10.5)).foregroundStyle(.tertiary)
            }
            Spacer()
            control()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .glassHoverRow(hovering)
        .onHover { hovering = $0 }
    }
}

// MARK: - General pane

private struct GeneralPane: View {
    @Environment(UpdateController.self) private var updates
    @AppStorage("autoUpdate") private var autoUpdate = false
    @AppStorage("refreshMinutes") private var refreshMinutes = 5
    @AppStorage("barShowClaude") private var showClaude = true
    @AppStorage("barShowChatGPT") private var showChatGPT = true
    @AppStorage("barShowLunaRoute") private var showLunaRoute = true
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var launchError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SettingRow(
                title: "Launch at login",
                subtitle: "Start AI Roster when you log in (SMAppService)"
            ) {
                Toggle("", isOn: Binding(
                    get: { launchAtLogin },
                    set: { setLaunchAtLogin($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            if let launchError {
                Text(launchError)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 12)
            }
            SettingRow(
                title: "Show in menu bar",
                subtitle: "Which providers contribute a reading"
            ) {
                HStack(spacing: 10) {
                    Toggle("Claude", isOn: $showClaude)
                    Toggle("ChatGPT", isOn: $showChatGPT)
                    Toggle("LunaRoute", isOn: $showLunaRoute)
                }
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))
            }
            SettingRow(
                title: "Refresh automatically",
                subtitle: "Timer cadence; manual refresh is always available"
            ) {
                Picker("", selection: $refreshMinutes) {
                    Text("Every 5 minutes").tag(5)
                    Text("Every 10 minutes").tag(10)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
            }
            SettingRow(
                title: "Updates",
                subtitle: updates.statusText
            ) {
                HStack(spacing: 8) {
                    if let release = updates.availableRelease {
                        Button("Install \(release.tagName)") {
                            Task { await updates.installAvailableUpdate() }
                        }
                        .buttonStyle(GlassPillButtonStyle(prominent: true))
                    }
                    Button("Check now") {
                        Task { await updates.checkForUpdates() }
                    }
                    .buttonStyle(GlassPillButtonStyle())
                }
                .disabled(updates.isBusy)
            }
            SettingRow(
                title: "Update automatically",
                subtitle: "Check on launch and install newer releases"
            ) {
                Toggle("", isOn: $autoUpdate)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.setEnabled(enabled)
            launchAtLogin = LaunchAtLogin.isEnabled
            launchError = nil
        } catch {
            launchError = error.localizedDescription
            launchAtLogin = LaunchAtLogin.isEnabled
        }
    }
}

// MARK: - Notifications pane

private struct NotificationsPane: View {
    @AppStorage("notifyThresholds") private var notifyThresholds = false
    @State private var permissionDenied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SettingRow(
                title: "Notify when an account crosses a threshold",
                subtitle: "System notification at 70% (yellow) and 90% (red)"
            ) {
                Toggle("", isOn: $notifyThresholds)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            if permissionDenied {
                Text("Notifications are turned off for AI Roster in System Settings → Notifications.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
            }
            SettingRow(
                title: "Thresholds",
                subtitle: "Same colors as the usage bars"
            ) {
                Text("70% · 90%")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .onChange(of: notifyThresholds) { _, enabled in
            guard enabled else { return }
            ThresholdNotifier.requestPermissionIfNeeded { granted in
                Task { @MainActor in
                    if granted {
                        permissionDenied = false
                    } else {
                        permissionDenied = true
                        notifyThresholds = false
                    }
                }
            }
        }
    }
}
