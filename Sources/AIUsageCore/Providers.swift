import Foundation

public struct ProviderResult: Equatable, Sendable {
    public var reading: ProviderReading
    public var credential: Credential?
    public var plan: String?

    public init(reading: ProviderReading, credential: Credential? = nil, plan: String? = nil) {
        self.reading = reading
        self.credential = credential
        self.plan = plan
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
    if response.statusCode == 401 || response.statusCode == 403 { throw ProviderError.needsAuth }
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
    static let bootstrapURL = URL(string: "https://claude.ai/api/bootstrap")!
    static let clientID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"
    static let webUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"

    public init() {}

    public func fetchUsage(
        account: Account, credential: Credential, http: any HTTPClient, now: Date
    ) async throws -> ProviderResult {
        if let sessionKey = credential.sessionKey, !sessionKey.isEmpty {
            return try await fetchCookieUsage(credential: credential, sessionKey: sessionKey, http: http)
        }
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
        return ProviderResult(
            reading: try UsageParsing.parseClaude(data),
            credential: rotated,
            plan: cred.plan
        )
    }

    /// claude.ai web-session path (`sessionKey` cookie): the same data as the
    /// OAuth usage endpoint but on a separate rate-limit bucket. Resolves the
    /// org id via `/api/bootstrap` once and returns it as the rotated
    /// credential so it is persisted.
    private func fetchCookieUsage(
        credential: Credential, sessionKey: String, http: any HTTPClient
    ) async throws -> ProviderResult {
        func webRequest(_ url: URL, orgID: String? = nil) -> URLRequest {
            var request = URLRequest(url: url)
            request.setValue("*/*", forHTTPHeaderField: "Accept")
            request.setValue("https://claude.ai", forHTTPHeaderField: "Origin")
            request.setValue("https://claude.ai", forHTTPHeaderField: "Referer")
            request.setValue(Self.webUserAgent, forHTTPHeaderField: "User-Agent")
            let cookie = orgID.map { "sessionKey=\(sessionKey); lastActiveOrg=\($0)" } ?? "sessionKey=\(sessionKey)"
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
            return request
        }

        var orgID = credential.orgID
        var plan = credential.plan
        if orgID == nil || orgID?.isEmpty == true || plan == nil {
            let (data, response) = try await http.send(webRequest(Self.bootstrapURL))
            try checkStatus(response)
            let info = UsageParsing.claudeBootstrapInfo(data, preferredOrgID: orgID)
            if orgID == nil || orgID?.isEmpty == true {
                guard let resolved = info.orgID else {
                    throw ProviderError.decoding("claude org id")
                }
                orgID = resolved
            }
            if plan == nil {
                plan = info.plan
            }
        }
        // orgID is interpolated into the request path: accept only the
        // characters a real org id uses (letters, digits, hyphen).
        guard let orgID, !orgID.isEmpty,
              orgID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
        else { throw ProviderError.decoding("claude org id") }

        let url = URL(string: "https://claude.ai/api/organizations/\(orgID)/usage")!
        let (data, response) = try await http.send(webRequest(url, orgID: orgID))
        try checkStatus(response)
        let reading = try UsageParsing.parseClaude(data)
        let rotated: Credential? = (credential.orgID == orgID && credential.plan == plan) ? nil : Credential(
            accessToken: credential.accessToken,
            refreshToken: credential.refreshToken,
            expiresAt: credential.expiresAt,
            accountID: credential.accountID,
            sessionKey: sessionKey,
            orgID: orgID,
            plan: plan
        )
        return ProviderResult(reading: reading, credential: rotated, plan: plan)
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
        return ProviderResult(
            reading: try UsageParsing.parseChatGPT(data),
            credential: rotated,
            plan: UsageParsing.chatGPTPlan(data)
        )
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
        let plan = reading.capacity?.plan.map(Format.planName)
        return ProviderResult(reading: reading, credential: nil, plan: plan)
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
