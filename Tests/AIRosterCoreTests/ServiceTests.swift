import Foundation
import Testing
@testable import AIRosterCore

private func base64URL(_ s: String) -> String {
    Data(s.utf8).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

private func testJWT(email: String) -> String {
    "\(base64URL(#"{"alg":"none"}"#)).\(base64URL(#"{"email":"\#(email)"}"#)).sig"
}

final class InMemoryCredentialStore: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [UUID: Credential] = [:]
    private var saveCalls = 0
    var failOnSaveCall: Int?

    var all: [UUID: Credential] { lock.withLock { storage } }

    func load(_ id: UUID) throws -> Credential? { lock.withLock { storage[id] } }
    func save(_ credential: Credential, _ id: UUID) throws {
        try lock.withLock {
            saveCalls += 1
            if saveCalls == failOnSaveCall { throw StoreFailure() }
            storage[id] = credential
        }
    }
    func delete(_ id: UUID) throws { lock.withLock { _ = storage.removeValue(forKey: id) } }
}

struct StoreFailure: Error {}

final class MockProvider: UsageProvider, @unchecked Sendable {
    let provider: Provider
    private let lock = NSLock()
    private var _outcome: Result<ProviderResult, ProviderError>
    private var _calls: [(Account, Credential)] = []
    var delay: Duration?

    init(provider: Provider, outcome: Result<ProviderResult, ProviderError> = .success(ProviderResult(reading: ProviderReading(windows: [UsageWindow(name: "5-hour", usedPercent: 10)])))) {
        self.provider = provider
        self._outcome = outcome
    }

    var outcome: Result<ProviderResult, ProviderError> {
        get { lock.withLock { _outcome } }
        set { lock.withLock { _outcome = newValue } }
    }

    var calls: [(Account, Credential)] { lock.withLock { _calls } }

    func fetchUsage(
        account: Account, credential: Credential, http: any HTTPClient, now: Date
    ) async throws -> ProviderResult {
        lock.withLock { _calls.append((account, credential)) }
        if let delay { try? await Task.sleep(for: delay) }
        return try outcome.get()
    }
}

final class MutableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.withLock { current } }
    func advance(by seconds: TimeInterval) { lock.withLock { current = current.addingTimeInterval(seconds) } }
}

final class InMemoryThrottleStore: ThrottleStore, @unchecked Sendable {
    private let lock = NSLock()
    private var state = ThrottleState()
    func load() -> ThrottleState { lock.withLock { state } }
    func save(_ state: ThrottleState) { lock.withLock { self.state = state } }
}

@MainActor
struct ServiceTests {
    let clock = MutableClock()
    let dir: URL
    let store: AccountStore
    let credentials: InMemoryCredentialStore
    let http: StubHTTP
    let claude: MockProvider
    let chatgpt: MockProvider
    let lunaroute: MockProvider
    let service: UsageService

    init() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = AccountStore(fileURL: dir.appendingPathComponent("accounts.json"))
        credentials = InMemoryCredentialStore()
        http = StubHTTP { _ in (200, "{}") }
        claude = MockProvider(provider: .claude)
        chatgpt = MockProvider(provider: .chatgpt)
        lunaroute = MockProvider(provider: .lunaroute, outcome: .success(ProviderResult(
            reading: ProviderReading(statGroups: [], totalRequests: 5, totalTokens: 21_113_588)
        )))
        service = UsageService(
            store: store, credentials: credentials, http: http,
            providers: [claude, chatgpt, lunaroute],
            now: { [clock] in clock.now }
        )
    }

    private func importOne(of provider: Provider, label: String, token: String = "at-secret") throws -> Account {
        let account = Account(provider: provider, label: label)
        try service.addImported([ImportedAccount(account: account, credential: Credential(accessToken: token))])
        return account
    }

    // MARK: AccountStore

    @Test func accountStoreRoundTrip() throws {
        let url = dir.appendingPathComponent("roundtrip.json")
        let fresh = AccountStore(fileURL: url)
        #expect(fresh.accounts.isEmpty)
        let account = Account(id: UUID(), provider: .claude, label: "Claude", accountKey: "uuid-1")
        try fresh.save([account])
        #expect(AccountStore(fileURL: url).accounts == [account])
    }

    // MARK: LocalImport

    @Test func localImportParsesAllThreeSources() {
        let claudeBlob = #"{"claudeAiOauth":{"accessToken":"at-1","refreshToken":"rt-1","expiresAt":1797207278483,"accountUuid":"uuid-1"}}"#
        let chatGPTBlob = """
        {"tokens":{"id_token":"\(testJWT(email: "alex@example.com"))","access_token":"at-2","refresh_token":"rt-2","account_id":"acct-2"}}
        """
        let items = LocalImport.importAll(claudeBlob: claudeBlob, chatGPTBlob: chatGPTBlob, lunaRouteKey: "lr_abc")
        #expect(items.count == 3)
        #expect(items[0].account.provider == .claude)
        #expect(items[0].account.label == "Claude")
        #expect(items[0].account.accountKey == "uuid-1")
        #expect(items[1].account.provider == .chatgpt)
        #expect(items[1].account.label == "alex@example.com")
        #expect(items[1].account.accountKey == "acct-2")
        #expect(items[2].account.provider == .lunaroute)
        #expect(items[2].account.label == "LunaRoute")
        #expect(items[2].credential.accessToken == "lr_abc")
    }

    @Test func localImportSkipsMissingAndBadBlobs() {
        #expect(LocalImport.importAll(claudeBlob: nil, chatGPTBlob: "garbage", lunaRouteKey: "  ").isEmpty)
    }

    // MARK: addAccount

    @Test func addAccountRejectsBadCredentialAndSavesNothing() async throws {
        await #expect(throws: ProviderError.self) {
            try await service.addAccount(provider: .claude, pasted: "not json", label: nil)
        }
        #expect(service.accounts.isEmpty)
        #expect(store.accounts.isEmpty)
        #expect(credentials.all.isEmpty)
    }

    @Test func addAccountValidatesPersistsAndSavesRotatedCredential() async throws {
        let blob = #"{"claudeAiOauth":{"accessToken":"at-old","refreshToken":"rt-old","accountUuid":"uuid-9"}}"#
        claude.outcome = .success(ProviderResult(
            reading: ProviderReading(windows: [UsageWindow(name: "5-hour", usedPercent: 33)]),
            credential: Credential(accessToken: "at-rotated", refreshToken: "rt-old", accountID: "uuid-9")
        ))
        try await service.addAccount(provider: .claude, pasted: blob, label: nil)
        let account = try #require(service.accounts.first)
        #expect(account.label == "Claude")
        #expect(account.accountKey == "uuid-9")
        #expect(claude.calls.count == 1)
        #expect(try credentials.load(account.id)?.accessToken == "at-rotated")
        #expect(store.accounts == service.accounts)
        #expect(service.readings[account.id]?.state == .ok)
        #expect(AccountStore(fileURL: dir.appendingPathComponent("accounts.json")).accounts == service.accounts)
    }

    // MARK: addImported

    @Test func addImportedSavesWithoutNetwork() throws {
        let account = try importOne(of: .claude, label: "Claude")
        #expect(claude.calls.isEmpty)
        #expect(store.accounts == [account])
        #expect(try credentials.load(account.id)?.accessToken == "at-secret")
        #expect(service.readings[account.id]?.state == .idle)
    }

    // MARK: refreshAll

    @Test func concurrentRefreshAllCallsShareOneFetch() async throws {
        _ = try importOne(of: .claude, label: "Claude")
        claude.delay = .milliseconds(100)
        async let first: Void = service.refreshAll()
        async let second: Void = service.refreshAll()
        _ = await (first, second)
        #expect(claude.calls.count == 1)
    }

    @Test func removingAccountDuringRefreshLeavesNoTrace() async throws {
        let account = try importOne(of: .claude, label: "Claude")
        claude.outcome = .success(ProviderResult(
            reading: ProviderReading(windows: [UsageWindow(name: "5-hour", usedPercent: 33)]),
            credential: Credential(accessToken: "at-rotated")
        ))
        claude.delay = .milliseconds(100)
        let task = Task { await service.refreshAll() }
        try await Task.sleep(for: .milliseconds(20))
        service.removeAccount(account.id)
        await task.value
        #expect(service.readings[account.id] == nil)
        #expect(try credentials.load(account.id) == nil)
    }

    @Test func addImportedRollsBackWhenCredentialSaveFails() throws {
        let first = ImportedAccount(account: Account(provider: .claude, label: "C1"), credential: Credential(accessToken: "at-1"))
        let second = ImportedAccount(account: Account(provider: .chatgpt, label: "G1"), credential: Credential(accessToken: "at-2"))
        credentials.failOnSaveCall = 2
        #expect(throws: StoreFailure.self) {
            try service.addImported([first, second])
        }
        #expect(service.accounts.isEmpty)
        #expect(store.accounts.isEmpty)
        #expect(credentials.all.isEmpty)
    }

    @Test func refreshAllMarksOk() async throws {
        let account = try importOne(of: .claude, label: "Claude")
        claude.outcome = .success(ProviderResult(
            reading: ProviderReading(windows: [UsageWindow(name: "5-hour", usedPercent: 33)])
        ))
        await service.refreshAll()
        #expect(service.readings[account.id]?.state == .ok)
        #expect(service.readings[account.id]?.reading?.windows.first?.usedPercent == 33)
        #expect(service.readings[account.id]?.fetchedAt == Date(timeIntervalSince1970: 1_800_000_000))
    }

    @Test func refreshKeepsLastReadingOnNeedsAuth() async throws {
        let account = try importOne(of: .claude, label: "Claude")
        claude.outcome = .success(ProviderResult(
            reading: ProviderReading(windows: [UsageWindow(name: "5-hour", usedPercent: 33)])
        ))
        await service.refreshAll()
        clock.advance(by: 300)
        claude.outcome = .failure(.needsAuth)
        await service.refreshAll()
        #expect(service.readings[account.id]?.state == .needsAuth)
        #expect(service.readings[account.id]?.reading?.windows.first?.usedPercent == 33)
    }

    @Test func refreshKeepsLastReadingAsStaleOnError() async throws {
        let account = try importOne(of: .claude, label: "Claude")
        claude.outcome = .success(ProviderResult(
            reading: ProviderReading(windows: [UsageWindow(name: "5-hour", usedPercent: 33)])
        ))
        await service.refreshAll()
        clock.advance(by: 300)
        claude.outcome = .failure(.http(500))
        await service.refreshAll()
        #expect(service.readings[account.id]?.state == .stale)
        #expect(service.readings[account.id]?.reading?.windows.first?.usedPercent == 33)
    }

    @Test func refreshErrorStateDoesNotLeakToken() async throws {
        let account = try importOne(of: .claude, label: "Claude", token: "at-super-secret")
        claude.outcome = .failure(.http(500))
        await service.refreshAll()
        guard case .error(let message) = service.readings[account.id]?.state else {
            Issue.record("expected error state, got \(String(describing: service.readings[account.id]?.state))")
            return
        }
        #expect(!message.contains("at-super-secret"))
    }

    @Test func rateLimitedBacksOffAndKeepsReading() async throws {
        let account = try importOne(of: .claude, label: "Claude")
        claude.outcome = .success(ProviderResult(
            reading: ProviderReading(windows: [UsageWindow(name: "5-hour", usedPercent: 33)])
        ))
        await service.refreshAll()
        clock.advance(by: 300)
        claude.outcome = .failure(.rateLimited)
        await service.refreshAll()
        #expect(service.readings[account.id]?.state == .stale)
        #expect(service.readings[account.id]?.reading?.windows.first?.usedPercent == 33)
        #expect(claude.calls.count == 2)
        await service.refreshAll()
        #expect(claude.calls.count == 2)
        clock.advance(by: 601)
        claude.outcome = .success(ProviderResult(
            reading: ProviderReading(windows: [UsageWindow(name: "5-hour", usedPercent: 40)])
        ))
        await service.refreshAll()
        #expect(claude.calls.count == 3)
        #expect(service.readings[account.id]?.state == .ok)
        #expect(service.readings[account.id]?.reading?.windows.first?.usedPercent == 40)
    }

    @Test func rateLimitedWithNoReadingIsError() async throws {
        let account = try importOne(of: .claude, label: "Claude")
        claude.outcome = .failure(.rateLimited)
        await service.refreshAll()
        #expect(service.readings[account.id]?.state == .error("Rate limited — try again shortly"))
    }

    @Test func refreshAllSkipsWithinMinGap() async throws {
        _ = try importOne(of: .claude, label: "Claude")
        await service.refreshAll()
        #expect(claude.calls.count == 1)
        await service.refreshAll()
        #expect(claude.calls.count == 1)
        clock.advance(by: 241)
        await service.refreshAll()
        #expect(claude.calls.count == 2)
    }

    @Test func forcedRefreshBypassesMinGap() async throws {
        _ = try importOne(of: .claude, label: "Claude")
        await service.refreshAll()
        #expect(claude.calls.count == 1)
        await service.refreshAll(force: true)
        #expect(claude.calls.count == 2)
    }

    @Test func throttleStatePersistsAcrossServiceInstances() async throws {
        _ = try importOne(of: .claude, label: "Claude")
        let throttle = InMemoryThrottleStore()
        let serviceA = UsageService(
            store: store, credentials: credentials, http: http,
            providers: [claude, chatgpt, lunaroute], throttle: throttle, now: { [clock] in clock.now }
        )
        try serviceA.addImported([])
        await serviceA.refreshAll()
        #expect(claude.calls.count == 1)
        let claudeAccounts = serviceA.accounts
        let serviceB = UsageService(
            store: store, credentials: credentials, http: http,
            providers: [claude, chatgpt, lunaroute], throttle: throttle, now: { [clock] in clock.now }
        )
        _ = claudeAccounts
        await serviceB.refreshAll()
        #expect(claude.calls.count == 1)
        clock.advance(by: 241)
        await serviceB.refreshAll()
        #expect(claude.calls.count == 2)
    }

    @Test func rateLimitBackoffPersistsAcrossServiceInstances() async throws {
        _ = try importOne(of: .claude, label: "Claude")
        let throttle = InMemoryThrottleStore()
        let serviceA = UsageService(
            store: store, credentials: credentials, http: http,
            providers: [claude, chatgpt, lunaroute], throttle: throttle, now: { [clock] in clock.now }
        )
        claude.outcome = .failure(.rateLimited)
        await serviceA.refreshAll()
        #expect(claude.calls.count == 1)
        clock.advance(by: 300)
        let serviceB = UsageService(
            store: store, credentials: credentials, http: http,
            providers: [claude, chatgpt, lunaroute], throttle: throttle, now: { [clock] in clock.now }
        )
        await serviceB.refreshAll(force: true)
        #expect(claude.calls.count == 1)
    }

    @Test func refreshUpdatesAccountPlan() async throws {
        _ = try importOne(of: .claude, label: "C")
        claude.outcome = .success(ProviderResult(
            reading: ProviderReading(windows: [UsageWindow(name: "7-day", usedPercent: 10)]),
            plan: "Ultra"
        ))
        await service.refreshAll()
        #expect(service.accounts.first?.plan == "Ultra")
        #expect(AccountStore(fileURL: dir.appendingPathComponent("accounts.json")).accounts.first?.plan == "Ultra")
    }

    @Test func connectClaudeSavesCookieAccount() async throws {
        claude.outcome = .success(ProviderResult(
            reading: ProviderReading(windows: [UsageWindow(name: "7-day", usedPercent: 62)]),
            credential: Credential(sessionKey: "sk-ant-sid01-abc", orgID: "org-9"),
            plan: "Ultra"
        ))
        try await service.connectClaude(sessionKey: "sk-ant-sid01-abc", orgID: nil, label: "Main")
        let account = try #require(service.accounts.first)
        #expect(account.provider == .claude)
        #expect(account.label == "Main")
        #expect(account.accountKey == "org-9")
        #expect(account.plan == "Ultra")
        let stored = try #require(try credentials.load(account.id))
        #expect(stored.sessionKey == "sk-ant-sid01-abc")
        #expect(stored.orgID == "org-9")
        #expect(claude.calls.first?.1.sessionKey == "sk-ant-sid01-abc")
        #expect(service.readings[account.id]?.state == .ok)
    }

    @Test func connectClaudeUpdatesExistingAccountForSameOrg() async throws {
        claude.outcome = .success(ProviderResult(
            reading: ProviderReading(windows: [UsageWindow(name: "7-day", usedPercent: 62)]),
            credential: Credential(sessionKey: "sk-ant-sid01-new", orgID: "org-1")
        ))
        try await service.connectClaude(sessionKey: "sk-ant-sid01-new", orgID: "org-1", label: nil)
        #expect(service.accounts.count == 1)
        let account = try #require(service.accounts.first)
        try await service.connectClaude(sessionKey: "sk-ant-sid01-newer", orgID: "org-1", label: "Ignored")
        #expect(service.accounts.count == 1)
        #expect(service.accounts.first?.label == account.label)
        #expect(try credentials.load(account.id)?.sessionKey == "sk-ant-sid01-new")
    }

    @Test func moveAccountSwapsWithinGroupAndPersists() throws {
        let a = try importOne(of: .claude, label: "A")
        let b = try importOne(of: .claude, label: "B")
        let c = try importOne(of: .chatgpt, label: "C")
        let d = try importOne(of: .claude, label: "D")
        service.moveAccount(b.id, direction: .up)
        #expect(service.accounts.filter { $0.provider == .claude }.map(\.label) == ["B", "A", "D"])
        #expect(service.accounts.filter { $0.provider == .chatgpt }.map(\.label) == ["C"])
        service.moveAccount(a.id, direction: .down)
        #expect(service.accounts.filter { $0.provider == .claude }.map(\.label) == ["B", "D", "A"])
        #expect(AccountStore(fileURL: dir.appendingPathComponent("accounts.json")).accounts.map(\.label) == ["B", "D", "C", "A"])
        // boundaries are no-ops
        service.moveAccount(b.id, direction: .up)
        service.moveAccount(a.id, direction: .down)
        #expect(service.accounts.filter { $0.provider == .claude }.map(\.label) == ["B", "D", "A"])
        _ = c; _ = d
    }

    @Test func moveAccountsFromOffsetsReordersGroup() throws {
        _ = try importOne(of: .claude, label: "A")
        _ = try importOne(of: .claude, label: "B")
        _ = try importOne(of: .chatgpt, label: "C")
        _ = try importOne(of: .claude, label: "D")
        // drag D (index 2) to the front of the Claude group
        service.moveAccounts(of: .claude, fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(service.accounts.filter { $0.provider == .claude }.map(\.label) == ["D", "A", "B"])
        #expect(service.accounts.filter { $0.provider == .chatgpt }.map(\.label) == ["C"])
    }

    @Test func moveAccountRelativeMovesWithinGroup() throws {
        _ = try importOne(of: .claude, label: "A")
        let b = try importOne(of: .claude, label: "B")
        let c = try importOne(of: .claude, label: "C")
        service.moveAccount(c.id, relativeTo: b.id, above: true)
        #expect(service.accounts.filter { $0.provider == .claude }.map(\.label) == ["A", "C", "B"])
        let aID = try #require(service.accounts.first { $0.label == "A" }?.id)
        service.moveAccount(aID, relativeTo: b.id, above: false)
        #expect(service.accounts.filter { $0.provider == .claude }.map(\.label) == ["C", "B", "A"])
        // no-op across providers
        let g = try importOne(of: .chatgpt, label: "G")
        service.moveAccount(aID, relativeTo: g.id, above: true)
        #expect(service.accounts.filter { $0.provider == .claude }.map(\.label) == ["C", "B", "A"])
        // no-op on itself
        service.moveAccount(b.id, relativeTo: b.id, above: true)
        #expect(service.accounts.filter { $0.provider == .claude }.map(\.label) == ["C", "B", "A"])
    }

    @Test func isRefreshingTogglesAndCycleCallbackFires() async throws {
        _ = try importOne(of: .claude, label: "C")
        claude.delay = .milliseconds(120)
        final class Counter: @unchecked Sendable { var value = 0 }
        let fired = Counter()
        service.onCycleComplete = { fired.value += 1 }
        #expect(service.isRefreshing == false)
        let task = Task { await service.refreshAll() }
        try await Task.sleep(for: .milliseconds(40))
        #expect(service.isRefreshing == true)
        await task.value
        #expect(service.isRefreshing == false)
        #expect(fired.value == 1)
    }

    // MARK: removeAccount

    @Test func removeAccountDeletesCredentialAndPersists() throws {
        let account = try importOne(of: .claude, label: "Claude")
        service.removeAccount(account.id)
        #expect(service.accounts.isEmpty)
        #expect(store.accounts.isEmpty)
        #expect(try credentials.load(account.id) == nil)
        #expect(service.readings[account.id] == nil)
    }

    // MARK: barTitle

    @Test func barTitleShowsWorstPercentPerProvider() async throws {
        _ = try importOne(of: .claude, label: "C1")
        _ = try importOne(of: .claude, label: "C2")
        _ = try importOne(of: .chatgpt, label: "G1")
        _ = try importOne(of: .lunaroute, label: "LR")
        claude.outcome = .success(ProviderResult(
            reading: ProviderReading(windows: [
                UsageWindow(name: "5-hour", usedPercent: 62.4),
                UsageWindow(name: "7-day", usedPercent: 24.5),
            ])
        ))
        chatgpt.outcome = .success(ProviderResult(
            reading: ProviderReading(windows: [UsageWindow(name: "7-day", usedPercent: 40)])
        ))
        await service.refreshAll()
        #expect(service.barTitle() == "C 62% · G 40% · LR 21.1M")
    }

    @Test func barTitleEmptyAndUnreadAccounts() throws {
        #expect(service.barTitle() == "AI Roster")
        _ = try importOne(of: .claude, label: "C")
        #expect(service.barTitle() == "C —")
    }

    @Test func barSegmentsSumMultipleLunaRouteAccounts() async throws {
        #expect(service.barSegments().isEmpty)
        lunaroute.outcome = .success(ProviderResult(
            reading: ProviderReading(statGroups: [], totalRequests: 5, totalTokens: 21_113_588)
        ))
        _ = try importOne(of: .lunaroute, label: "LR1")
        _ = try importOne(of: .lunaroute, label: "LR2")
        await service.refreshAll()
        #expect(service.barSegments() == [BarSegment(provider: .lunaroute, value: "42.2M")])
    }

    @Test func barSegmentsShowUsedLanesWhenCapacityKnown() async throws {
        lunaroute.outcome = .success(ProviderResult(
            reading: ProviderReading(
                statGroups: [], totalRequests: 5, totalTokens: 21_113_588,
                capacity: LunaRouteCapacity(priorityLanes: 10, now: LunaRoutePool(limit: 10, inUse: 3))
            )
        ))
        _ = try importOne(of: .lunaroute, label: "LR")
        await service.refreshAll()
        #expect(service.barSegments() == [BarSegment(provider: .lunaroute, value: "3/10")])
    }

    @Test func barSegmentsFallBackToTokensWhenCapacityNull() async throws {
        lunaroute.outcome = .success(ProviderResult(
            reading: ProviderReading(
                statGroups: [], totalRequests: 5, totalTokens: 21_113_588,
                capacity: LunaRouteCapacity(now: LunaRoutePool(limit: nil, inUse: nil))
            )
        ))
        _ = try importOne(of: .lunaroute, label: "LR")
        await service.refreshAll()
        #expect(service.barSegments() == [BarSegment(provider: .lunaroute, value: "21.1M")])
    }

    @Test func sortedWorstFirstOrdersBySeverity() async throws {
        let claudeAccount = try importOne(of: .claude, label: "C")
        let chatGPTAccount = try importOne(of: .chatgpt, label: "G")
        let lrAccount = try importOne(of: .lunaroute, label: "LR")
        claude.outcome = .success(ProviderResult(
            reading: ProviderReading(windows: [UsageWindow(name: "7-day", usedPercent: 62)])
        ))
        chatgpt.outcome = .success(ProviderResult(
            reading: ProviderReading(windows: [UsageWindow(name: "7-day", usedPercent: 40)])
        ))
        lunaroute.outcome = .success(ProviderResult(
            reading: ProviderReading(capacity: LunaRouteCapacity(now: LunaRoutePool(limit: 10, inUse: 9)))
        ))
        await service.refreshAll()
        #expect(service.sortedWorstFirst().map(\.id) == [lrAccount.id, claudeAccount.id, chatGPTAccount.id])
    }

    @Test func sortedWorstFirstPutsUnreadLast() throws {
        let unread = try importOne(of: .claude, label: "Unread")
        let other = try importOne(of: .claude, label: "Other")
        #expect(service.sortedWorstFirst().map(\.id) == [other.id, unread.id])
    }

    @Test func renameAccountPersistsAndTrims() throws {
        let account = try importOne(of: .claude, label: "Claude")
        service.renameAccount(account.id, label: "  Work  ")
        #expect(service.accounts.first?.label == "Work")
        #expect(AccountStore(fileURL: dir.appendingPathComponent("accounts.json")).accounts.first?.label == "Work")
        service.renameAccount(account.id, label: "   ")
        #expect(service.accounts.first?.label == "Work")
    }

    @Test func barSegmentsShapePerProvider() async throws {
        _ = try importOne(of: .claude, label: "C1")
        _ = try importOne(of: .chatgpt, label: "G1")
        _ = try importOne(of: .lunaroute, label: "LR")
        claude.outcome = .success(ProviderResult(
            reading: ProviderReading(windows: [UsageWindow(name: "5-hour", usedPercent: 62.4)])
        ))
        chatgpt.outcome = .success(ProviderResult(
            reading: ProviderReading(windows: [UsageWindow(name: "7-day", usedPercent: 40)])
        ))
        await service.refreshAll()
        #expect(service.barSegments() == [
            BarSegment(provider: .claude, value: "62%"),
            BarSegment(provider: .chatgpt, value: "40%"),
            BarSegment(provider: .lunaroute, value: "21.1M"),
        ])
    }
}
