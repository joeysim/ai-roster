import Foundation

public struct ProviderResult: Equatable, Sendable {
    public var reading: ProviderReading
    public var credential: Credential?

    public init(reading: ProviderReading, credential: Credential? = nil) {
        self.reading = reading
        self.credential = credential
    }
}

public protocol UsageProvider: Sendable {
    var provider: Provider { get }
    func fetchUsage(
        account: Account, credential: Credential, http: any HTTPClient, now: Date
    ) async throws -> ProviderResult
}

private func makeRequest(_ url: URL, method: String = "GET", token: String? = nil, json: [String: String]? = nil) -> URLRequest {
    var request = URLRequest(url: url)
    request.httpMethod = method
    if let token {
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    }
    if let json {
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: json)
    }
    return request
}

private func checkStatus(_ response: HTTPURLResponse) throws {
    if response.statusCode == 401 { throw ProviderError.needsAuth }
    if response.statusCode == 429 { throw ProviderError.rateLimited }
    guard (200..<300).contains(response.statusCode) else {
        throw ProviderError.http(response.statusCode)
    }
}

private func decodeRefresh<T: Decodable>(_ type: T.Type, _ data: Data, _ label: String) throws -> T {
    do { return try JSONDecoder().decode(type, from: data) }
    catch { throw ProviderError.decoding(label) }
}

// MARK: - Claude

public struct ClaudeProvider: UsageProvider {
    public let provider: Provider = .claude
    static let tokenURL = URL(string: "https://console.anthropic.com/v1/oauth/token")!
    static let usageURL = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    static let clientID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"

    public init() {}

    public func fetchUsage(
        account: Account, credential: Credential, http: any HTTPClient, now: Date
    ) async throws -> ProviderResult {
        var cred = credential
        var rotated: Credential?
        if let expiresAt = cred.expiresAt, expiresAt <= now, let refresh = cred.refreshToken {
            cred = try await Self.refresh(cred, refreshToken: refresh, http: http, now: now)
            rotated = cred
        }
        var request = makeRequest(Self.usageURL, token: cred.accessToken)
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("claude-cli/2.0 (external, cli)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await http.send(request)
        try checkStatus(response)
        return ProviderResult(reading: try UsageParsing.parseClaude(data), credential: rotated)
    }

    static func refresh(
        _ credential: Credential, refreshToken: String, http: any HTTPClient, now: Date
    ) async throws -> Credential {
        struct RefreshResponse: Decodable {
            var access_token: String
            var refresh_token: String?
            var expires_in: Double?
        }
        let request = makeRequest(Self.tokenURL, method: "POST", json: [
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
            "client_id": clientID,
        ])
        let (data, response) = try await http.send(request)
        if response.statusCode == 400 || response.statusCode == 401 { throw ProviderError.needsAuth }
        if response.statusCode == 429 { throw ProviderError.rateLimited }
        guard (200..<300).contains(response.statusCode) else { throw ProviderError.http(response.statusCode) }
        let decoded = try decodeRefresh(RefreshResponse.self, data, "claude refresh")
        return Credential(
            accessToken: decoded.access_token,
            refreshToken: decoded.refresh_token ?? refreshToken,
            expiresAt: decoded.expires_in.map { now.addingTimeInterval($0) },
            accountID: credential.accountID
        )
    }
}

// MARK: - ChatGPT

public struct ChatGPTProvider: UsageProvider {
    public let provider: Provider = .chatgpt
    static let usageURL = URL(string: "https://chatgpt.com/backend-api/wham/usage")!
    static let tokenURL = URL(string: "https://auth.openai.com/oauth/token")!
    static let clientID = "app_EMoamEEZ73f0CkXaXp7hrann"

    public init() {}

    public func fetchUsage(
        account: Account, credential: Credential, http: any HTTPClient, now: Date
    ) async throws -> ProviderResult {
        func usageRequest(_ token: String) -> URLRequest {
            var request = makeRequest(Self.usageURL, token: token)
            request.setValue(credential.accountID ?? account.accountKey ?? "", forHTTPHeaderField: "ChatGPT-Account-Id")
            request.setValue("codex-cli", forHTTPHeaderField: "User-Agent")
            return request
        }
        var (data, response) = try await http.send(usageRequest(credential.accessToken))
        var rotated: Credential?
        if response.statusCode == 401 {
            guard let refresh = credential.refreshToken else { throw ProviderError.needsAuth }
            struct RefreshResponse: Decodable {
                var access_token: String
                var refresh_token: String?
            }
            let request = makeRequest(Self.tokenURL, method: "POST", json: [
                "client_id": Self.clientID,
                "grant_type": "refresh_token",
                "refresh_token": refresh,
            ])
            let (refreshData, refreshResponse) = try await http.send(request)
            if refreshResponse.statusCode == 400 || refreshResponse.statusCode == 401 { throw ProviderError.needsAuth }
            if refreshResponse.statusCode == 429 { throw ProviderError.rateLimited }
            guard (200..<300).contains(refreshResponse.statusCode) else {
                throw ProviderError.http(refreshResponse.statusCode)
            }
            let decoded = try decodeRefresh(RefreshResponse.self, refreshData, "chatgpt refresh")
            let fresh = Credential(
                accessToken: decoded.access_token,
                refreshToken: decoded.refresh_token ?? refresh,
                accountID: credential.accountID
            )
            rotated = fresh
            (data, response) = try await http.send(usageRequest(fresh.accessToken))
        }
        try checkStatus(response)
        return ProviderResult(reading: try UsageParsing.parseChatGPT(data), credential: rotated)
    }
}

// MARK: - LunaRoute

public struct LunaRouteProvider: UsageProvider {
    public let provider: Provider = .lunaroute
    static let modelURL = URL(string: "https://api.lunaroute.com/v1/usage?group_by=model")!
    static let keyURL = URL(string: "https://api.lunaroute.com/v1/usage?group_by=key")!
    static let capacityURL = URL(string: "https://api.lunaroute.com/v1/capacity")!

    public init() {}

    public func fetchUsage(
        account: Account, credential: Credential, http: any HTTPClient, now: Date
    ) async throws -> ProviderResult {
        let modelData = try await Self.get(Self.modelURL, token: credential.accessToken, http: http)
        let keyData = try await Self.get(Self.keyURL, token: credential.accessToken, http: http)
        var reading = try UsageParsing.parseLunaRoute(modelData: modelData, keyData: keyData)
        reading.capacity = await Self.fetchCapacity(token: credential.accessToken, http: http)
        return ProviderResult(reading: reading, credential: nil)
    }

    static func get(_ url: URL, token: String, http: any HTTPClient) async throws -> Data {
        let (data, response) = try await http.send(makeRequest(url, token: token))
        try checkStatus(response)
        return data
    }

    /// Best-effort lane capacity from `GET /v1/capacity` (the endpoint the
    /// luna-doctor tool documents: `LUNAROUTE-API-KEY` header, slow tail, so a
    /// long timeout and fail-open nil). Capacity is additive: token stats and
    /// auth errors keep their behavior when it fails.
    static func fetchCapacity(token: String, http: any HTTPClient) async -> LunaRouteCapacity? {
        var request = URLRequest(url: capacityURL)
        request.timeoutInterval = 90
        request.setValue(token, forHTTPHeaderField: "LUNAROUTE-API-KEY")
        guard let (data, response) = try? await http.send(request),
              (200..<300).contains(response.statusCode) else { return nil }
        return UsageParsing.parseLunaRouteCapacity(data)
    }
}
