import Foundation

public enum Provider: String, Codable, CaseIterable, Sendable {
    case claude, chatgpt, lunaroute
}

public struct Account: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var provider: Provider
    public var label: String
    public var accountKey: String?
    /// Account type / plan, filled automatically from provider responses
    /// (e.g. "Ultra", "Pro Lite", "Teams").
    public var plan: String?

    public init(
        id: UUID = UUID(),
        provider: Provider,
        label: String,
        accountKey: String? = nil,
        plan: String? = nil
    ) {
        self.id = id
        self.provider = provider
        self.label = label
        self.accountKey = accountKey
        self.plan = plan
    }
}

public struct UsageWindow: Equatable, Sendable {
    public var name: String
    public var usedPercent: Double
    public var resetsAt: Date?

    public init(name: String, usedPercent: Double, resetsAt: Date? = nil) {
        self.name = name
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
    }
}

public struct StatGroup: Equatable, Sendable {
    public var name: String
    public var requests: Int
    public var totalTokens: Int

    public init(name: String, requests: Int, totalTokens: Int) {
        self.name = name
        self.requests = requests
        self.totalTokens = totalTokens
    }
}

public struct ProviderReading: Equatable, Sendable {
    public var windows: [UsageWindow]
    public var statGroups: [StatGroup]
    public var totalRequests: Int?
    public var totalTokens: Int?
    public var capacity: LunaRouteCapacity?

    public init(
        windows: [UsageWindow] = [],
        statGroups: [StatGroup] = [],
        totalRequests: Int? = nil,
        totalTokens: Int? = nil,
        capacity: LunaRouteCapacity? = nil
    ) {
        self.windows = windows
        self.statGroups = statGroups
        self.totalRequests = totalRequests
        self.totalTokens = totalTokens
        self.capacity = capacity
    }
}

public struct LunaRoutePool: Equatable, Sendable {
    public var limit: Int?
    public var inUse: Int?
    public var available: Int?
    public var saturated: Bool?

    public init(limit: Int? = nil, inUse: Int? = nil, available: Int? = nil, saturated: Bool? = nil) {
        self.limit = limit
        self.inUse = inUse
        self.available = available
        self.saturated = saturated
    }
}

public struct LunaRouteCapacity: Equatable, Sendable {
    public var plan: String?
    public var priorityLanes: Int?
    public var backgroundLanes: Int?
    public var now: LunaRoutePool?
    public var backgroundNow: LunaRoutePool?
    public var peak7d: Int?
    public var avg7d: Double?
    public var p957d: Double?
    public var queuedPct7d: Double?

    public init(
        plan: String? = nil,
        priorityLanes: Int? = nil,
        backgroundLanes: Int? = nil,
        now: LunaRoutePool? = nil,
        backgroundNow: LunaRoutePool? = nil,
        peak7d: Int? = nil,
        avg7d: Double? = nil,
        p957d: Double? = nil,
        queuedPct7d: Double? = nil
    ) {
        self.plan = plan
        self.priorityLanes = priorityLanes
        self.backgroundLanes = backgroundLanes
        self.now = now
        self.backgroundNow = backgroundNow
        self.peak7d = peak7d
        self.avg7d = avg7d
        self.p957d = p957d
        self.queuedPct7d = queuedPct7d
    }
}

public struct BarSegment: Equatable, Sendable {
    public var provider: Provider
    public var value: String

    public init(provider: Provider, value: String) {
        self.provider = provider
        self.value = value
    }
}

public enum MoveDirection: Sendable {
    case up, down
}

extension ProviderReading {
    public var worstWindowPercent: Double? { windows.map(\.usedPercent).max() }

    public var lanePercent: Double? {
        guard let pool = capacity?.now, let inUse = pool.inUse,
              let limit = pool.limit, limit > 0 else { return nil }
        return Double(inUse) / Double(limit) * 100
    }

    /// Severity used for worst-first ordering: worst window %, else lanes %.
    public var severityPercent: Double? { worstWindowPercent ?? lanePercent }
}

public struct Credential: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date?
    public var accountID: String?
    /// claude.ai web session cookie (`sessionKey`), an alternative to OAuth
    /// for the cookie-based usage endpoint.
    public var sessionKey: String?
    public var orgID: String?
    /// Cached plan name for credentials whose usage response carries no plan
    /// (claude.ai resolves it once via /api/bootstrap).
    public var plan: String?

    public init(
        accessToken: String = "",
        refreshToken: String? = nil,
        expiresAt: Date? = nil,
        accountID: String? = nil,
        sessionKey: String? = nil,
        orgID: String? = nil,
        plan: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.accountID = accountID
        self.sessionKey = sessionKey
        self.orgID = orgID
        self.plan = plan
    }
}

public enum ProviderError: Error, Equatable {
    case badCredential(String)
    case needsAuth
    case rateLimited
    case http(Int)
    case decoding(String)
}

extension ProviderError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .badCredential(let reason): "Couldn't read credential: \(reason)"
        case .needsAuth: "Re-auth needed — token expired or rejected"
        case .rateLimited: "Rate limited — try again shortly"
        case .http(let code): "Server returned HTTP \(code)"
        case .decoding: "Unexpected response from server"
        }
    }
}
