import Foundation
import Observation

public enum ReadingState: Equatable, Sendable {
    case idle, ok, stale, needsAuth, error(String)
}

public struct AccountReading: Equatable, Sendable {
    public var reading: ProviderReading?
    public var fetchedAt: Date?
    public var state: ReadingState

    public init(reading: ProviderReading? = nil, fetchedAt: Date? = nil, state: ReadingState = .idle) {
        self.reading = reading
        self.fetchedAt = fetchedAt
        self.state = state
    }
}

@MainActor
@Observable
public final class UsageService {
    public private(set) var accounts: [Account]
    public private(set) var readings: [UUID: AccountReading]
    public private(set) var isRefreshing = false
    /// Called on the main actor after every refresh cycle (used by the app
    /// for threshold notifications).
    public var onCycleComplete: (@MainActor () -> Void)?

    private let store: AccountStore
    private let credentials: any CredentialStore
    private let http: any HTTPClient
    private let providers: [Provider: any UsageProvider]
    private let throttle: any ThrottleStore
    private let now: @Sendable () -> Date
    private var refreshTask: Task<Void, Never>?
    private var lastAttempt: [String: Date]
    private var backoffUntil: [String: Date]
    private var lastPersistedThrottle: ThrottleState
    private static let minGap: TimeInterval = 240
    private static let rateLimitBackoff: TimeInterval = 600
    private static let maxBackoff: TimeInterval = 3600

    public init(
        store: AccountStore,
        credentials: any CredentialStore,
        http: any HTTPClient,
        providers: [any UsageProvider],
        throttle: any ThrottleStore = NoopThrottleStore(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.credentials = credentials
        self.http = http
        self.providers = Dictionary(uniqueKeysWithValues: providers.map { ($0.provider, $0) })
        self.throttle = throttle
        self.now = now
        let persisted = throttle.load()
        self.lastAttempt = persisted.lastAttempt
        self.backoffUntil = persisted.backoffUntil
        self.lastPersistedThrottle = persisted
        self.accounts = store.accounts
        self.readings = Dictionary(
            uniqueKeysWithValues: store.accounts.map { ($0.id, AccountReading()) }
        )
    }

    /// Refresh all accounts. Automatic callers (launch, timer, popover open)
    /// use the persisted min-gap (4 min) and 429 backoff; `force` (manual
    /// Refresh) bypasses the min-gap but never the backoff.
    public func refreshAll(force: Bool = false) async {
        await runRefresh(Array(accounts), force: force)
    }

    private func runRefresh(_ target: [Account], force: Bool) async {
        if let refreshTask {
            await refreshTask.value
            return
        }
        let task = Task { @MainActor in
            isRefreshing = true
            for account in target {
                await refresh(account, force: force)
            }
            isRefreshing = false
            refreshTask = nil
            // One throttle write per refresh cycle instead of one per account/outcome.
            persistThrottle()
            onCycleComplete?()
        }
        refreshTask = task
        await task.value
    }

    private func persistThrottle() {
        let state = ThrottleState(lastAttempt: lastAttempt, backoffUntil: backoffUntil)
        guard state != lastPersistedThrottle else { return }
        lastPersistedThrottle = state
        throttle.save(state)
    }

    public func addAccount(provider: Provider, pasted: String, label: String?) async throws {
        let provider = try Self.requireProvider(provider, in: providers)
        let credential = try CredentialParser.parse(pasted: pasted, provider: provider.provider)
        let trimmedLabel = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let account = Account(
            provider: provider.provider,
            label: trimmedLabel.isEmpty ? defaultLabel(for: provider.provider, pasted: pasted) : trimmedLabel,
            accountKey: credential.accountID
        )
        let result = try await provider.fetchUsage(
            account: account, credential: credential, http: http, now: now()
        )
        try credentials.save(result.credential ?? credential, account.id)
        var updated = accounts
        updated.append(account)
        try store.save(updated)
        accounts = updated
        readings[account.id] = AccountReading(reading: result.reading, fetchedAt: now(), state: .ok)
    }

    /// Adds (or refreshes) a Claude account backed by a claude.ai browser
    /// session cookie captured by the in-app login. Validates with one live
    /// usage call before saving; an existing account for the same org is
    /// updated in place.
    public func connectClaude(sessionKey: String, orgID: String?, label: String?) async throws {
        let trimmedKey = sessionKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw ProviderError.badCredential("missing sessionKey")
        }
        let provider = try Self.requireProvider(.claude, in: providers)
        let credential = Credential(sessionKey: trimmedKey, orgID: orgID)
        let probe = Account(provider: .claude, label: "Claude", accountKey: orgID)
        let result = try await provider.fetchUsage(
            account: probe, credential: credential, http: http, now: now()
        )
        let finalCredential = result.credential ?? credential
        let resolvedOrg = finalCredential.orgID ?? orgID

        if let index = accounts.firstIndex(where: {
            $0.provider == .claude && resolvedOrg != nil && $0.accountKey == resolvedOrg
        }) {
            let id = accounts[index].id
            try credentials.save(finalCredential, id)
            if let plan = result.plan, accounts[index].plan != plan {
                var updated = accounts
                updated[index].plan = plan
                accounts = updated
                try? store.save(updated)
            }
            readings[id] = AccountReading(reading: result.reading, fetchedAt: now(), state: .ok)
            return
        }

        let trimmedLabel = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let account = Account(
            provider: .claude,
            label: trimmedLabel.isEmpty ? "Claude" : trimmedLabel,
            accountKey: resolvedOrg,
            plan: result.plan
        )
        try credentials.save(finalCredential, account.id)
        var updated = accounts
        updated.append(account)
        try store.save(updated)
        accounts = updated
        readings[account.id] = AccountReading(reading: result.reading, fetchedAt: now(), state: .ok)
    }

    public func addImported(_ items: [ImportedAccount]) throws {
        guard !items.isEmpty else { return }
        let updated = accounts + items.map(\.account)
        try store.save(updated)
        var savedIDs: [UUID] = []
        do {
            for item in items {
                try credentials.save(item.credential, item.account.id)
                savedIDs.append(item.account.id)
            }
        } catch {
            for id in savedIDs { try? credentials.delete(id) }
            try? store.save(accounts)
            throw error
        }
        accounts = updated
        for item in items {
            readings[item.account.id] = AccountReading()
        }
    }

    public func removeAccount(_ id: UUID) {
        try? credentials.delete(id)
        let remaining = accounts.filter { $0.id != id }
        accounts = remaining
        readings.removeValue(forKey: id)
        lastAttempt.removeValue(forKey: id.uuidString)
        backoffUntil.removeValue(forKey: id.uuidString)
        persistThrottle()
        try? store.save(remaining)
    }

    /// Reorder accounts inside one provider group; the group's slots in the
    /// flat account list are rewritten so other providers keep their places.
    public func moveAccounts(of provider: Provider, fromOffsets: IndexSet, toOffset destination: Int) {
        var group = accounts.filter { $0.provider == provider }
        guard !group.isEmpty else { return }
        let movingIndices = fromOffsets.sorted()
        guard movingIndices.allSatisfy({ group.indices.contains($0) }) else { return }
        let moving = movingIndices.map { group[$0] }
        var rest = group.enumerated().filter { !movingIndices.contains($0.offset) }.map(\.element)
        // onMove's destination is an index in the pre-removal list.
        let insertion = destination - movingIndices.filter { $0 < destination }.count
        rest.insert(contentsOf: moving, at: min(max(insertion, 0), rest.count))
        group = rest
        writeBack(group: group, of: provider)
    }

    public func moveAccount(_ id: UUID, direction: MoveDirection) {
        guard let account = accounts.first(where: { $0.id == id }) else { return }
        var group = accounts.filter { $0.provider == account.provider }
        guard let index = group.firstIndex(where: { $0.id == id }) else { return }
        let target = direction == .up ? index - 1 : index + 1
        guard group.indices.contains(target) else { return }
        group.swapAt(index, target)
        writeBack(group: group, of: account.provider)
    }

    /// Move `id` before (`above`) or after the target row in the same
    /// provider group — the drag-and-drop drop semantic.
    public func moveAccount(_ id: UUID, relativeTo targetID: UUID, above: Bool) {
        guard id != targetID,
              let dragged = accounts.first(where: { $0.id == id }),
              let target = accounts.first(where: { $0.id == targetID }),
              dragged.provider == target.provider
        else { return }
        let group = accounts.filter { $0.provider == dragged.provider }
        guard let from = group.firstIndex(where: { $0.id == id }),
              let targetIndex = group.firstIndex(where: { $0.id == targetID })
        else { return }
        moveAccounts(
            of: dragged.provider,
            fromOffsets: IndexSet(integer: from),
            toOffset: above ? targetIndex : targetIndex + 1
        )
    }

    private func writeBack(group: [Account], of provider: Provider) {
        var updated = accounts
        var groupIndex = 0
        for index in updated.indices where updated[index].provider == provider {
            updated[index] = group[groupIndex]
            groupIndex += 1
        }
        accounts = updated
        try? store.save(updated)
    }

    public func renameAccount(_ id: UUID, label: String) {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        var updated = accounts
        updated[index].label = trimmed
        accounts = updated
        try? store.save(updated)
    }

    /// Accounts ordered most-pressing first (worst window %, else lane %),
    /// unread accounts last, ties broken by label.
    public func sortedWorstFirst() -> [Account] {
        accounts.sorted { lhs, rhs in
            let left = readings[lhs.id]?.reading?.severityPercent ?? -1
            let right = readings[rhs.id]?.reading?.severityPercent ?? -1
            if left != right { return left > right }
            return lhs.label.localizedCaseInsensitiveCompare(rhs.label) == .orderedAscending
        }
    }

    public func barSegments() -> [BarSegment] {
        var segments: [BarSegment] = []
        for provider in Provider.allCases {
            let owned = accounts.filter { $0.provider == provider }
            guard !owned.isEmpty else { continue }
            let value: String
            switch provider {
            case .claude, .chatgpt:
                value = worstPercent(of: owned)
            case .lunaroute:
                let capacities = owned.compactMap { readings[$0.id]?.reading?.capacity }
                let pools = capacities.compactMap(\.now)
                if capacities.count == owned.count, !capacities.isEmpty,
                   pools.count == capacities.count,
                   pools.allSatisfy({ $0.inUse != nil && $0.limit != nil }) {
                    let used = pools.reduce(0) { $0 + ($1.inUse ?? 0) }
                    let limit = pools.reduce(0) { $0 + ($1.limit ?? 0) }
                    value = "\(used)/\(limit)"
                } else {
                    let tokens = owned.compactMap { readings[$0.id]?.reading?.totalTokens }
                    value = tokens.isEmpty ? "—" : Format.counter(tokens.reduce(0, +))
                }
            }
            segments.append(BarSegment(provider: provider, value: value))
        }
        return segments
    }

    public func barTitle() -> String {
        let segments = barSegments()
        guard !segments.isEmpty else { return "AI Roster" }
        return segments.map { segment in
            let letter = switch segment.provider {
            case .claude: "C"
            case .chatgpt: "G"
            case .lunaroute: "LR"
            }
            return "\(letter) \(segment.value)"
        }
        .joined(separator: " · ")
    }

    private func refresh(_ account: Account, force: Bool) async {
        let current = now()
        let key = account.id.uuidString
        if let until = backoffUntil[key], until > current {
            return
        }
        if !force, let last = lastAttempt[key], current.timeIntervalSince(last) < Self.minGap {
            return
        }
        lastAttempt[key] = current
        let provider = providers[account.provider]
        do {
            guard let provider else { throw ProviderError.decoding("provider") }
            guard let credential = try credentials.load(account.id) else {
                throw ProviderError.needsAuth
            }
            let result = try await provider.fetchUsage(
                account: account, credential: credential, http: http, now: now()
            )
            guard accounts.contains(where: { $0.id == account.id }) else { return }
            backoffUntil[key] = nil
            if let rotated = result.credential {
                try credentials.save(rotated, account.id)
            }
            if let plan = result.plan, let index = accounts.firstIndex(where: { $0.id == account.id }),
               accounts[index].plan != plan {
                var updated = accounts
                updated[index].plan = plan
                accounts = updated
                try? store.save(updated)
            }
            readings[account.id] = AccountReading(reading: result.reading, fetchedAt: now(), state: .ok)
        } catch let error as ProviderError where error == .needsAuth {
            guard accounts.contains(where: { $0.id == account.id }) else { return }
            readings[account.id] = AccountReading(
                reading: readings[account.id]?.reading,
                fetchedAt: readings[account.id]?.fetchedAt,
                state: .needsAuth
            )
        } catch {
            guard accounts.contains(where: { $0.id == account.id }) else { return }
            if let providerError = error as? ProviderError, providerError == .rateLimited {
                // Escalate on repeated 429s: 10 -> 20 -> 40 -> 60 min cap.
                let previous = backoffUntil[key].map { max(0, $0.timeIntervalSince(current)) } ?? 0
                let next = min(Self.maxBackoff, max(Self.rateLimitBackoff, previous * 2))
                backoffUntil[key] = current.addingTimeInterval(next)
            }
            let previous = readings[account.id]
            let missing = previous?.reading == nil
            readings[account.id] = AccountReading(
                reading: previous?.reading,
                fetchedAt: previous?.fetchedAt,
                state: missing ? .error(error.localizedDescription) : .stale
            )
        }
    }

    private func worstPercent(of owned: [Account]) -> String {
        let values = owned.compactMap { account in
            readings[account.id]?.reading?.windows.map(\.usedPercent).max()
        }
        guard let worst = values.max() else { return "—" }
        return Format.percent(worst)
    }

    private func defaultLabel(for provider: Provider, pasted: String) -> String {
        switch provider {
        case .claude: "Claude"
        case .chatgpt: UsageParsing.chatGPTEmail(Data(pasted.utf8)) ?? "ChatGPT"
        case .lunaroute: "LunaRoute"
        }
    }

    private static func requireProvider(
        _ provider: Provider, in providers: [Provider: any UsageProvider]
    ) throws -> any UsageProvider {
        guard let found = providers[provider] else { throw ProviderError.decoding("provider") }
        return found
    }
}
