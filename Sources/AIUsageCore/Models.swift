import Foundation

public enum Provider: String, Codable, CaseIterable, Sendable {
    case claude, chatgpt, lunaroute
}

public struct Account: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var provider: Provider
    public var label: String
    public var accountKey: String?

    public init(id: UUID = UUID(), provider: Provider, label: String, accountKey: String? = nil) {
        self.id = id
        self.provider = provider
        self.label = label
        self.accountKey = accountKey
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

    public init(
        windows: [UsageWindow] = [],
        statGroups: [StatGroup] = [],
        totalRequests: Int? = nil,
        totalTokens: Int? = nil
    ) {
        self.windows = windows
        self.statGroups = statGroups
        self.totalRequests = totalRequests
        self.totalTokens = totalTokens
    }
}

public struct Credential: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date?
    public var accountID: String?

    public init(
        accessToken: String,
        refreshToken: String? = nil,
        expiresAt: Date? = nil,
        accountID: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.accountID = accountID
    }
}

public enum ProviderError: Error, Equatable {
    case badCredential(String)
    case needsAuth
    case http(Int)
    case decoding(String)
}

extension ProviderError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .badCredential(let reason): "Couldn't read credential: \(reason)"
        case .needsAuth: "Re-auth needed — token expired or rejected"
        case .http(let code): "Server returned HTTP \(code)"
        case .decoding: "Unexpected response from server"
        }
    }
}
