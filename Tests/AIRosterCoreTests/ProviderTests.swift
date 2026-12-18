import Foundation
import Testing
@testable import AIRosterCore

final class StubHTTP: HTTPClient, @unchecked Sendable {
    private let handler: @Sendable (URLRequest) -> (Int, String)
    private let lock = NSLock()
    private var _requests: [URLRequest] = []

    var requests: [URLRequest] { lock.withLock { _requests } }

    init(_ handler: @escaping @Sendable (URLRequest) -> (Int, String)) {
        self.handler = handler
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { _requests.append(request) }
        let (status, body) = handler(request)
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil
        )!
        return (Data(body.utf8), response)
    }
}

private let claudeUsageJSON = """
{"five_hour":{"utilization":24.5,"resets_at":"2026-12-17T18:00:00+00:00"},
 "seven_day":{"utilization":62.4,"resets_at":"2026-12-20T00:00:00+00:00"},
 "seven_day_opus":null}
"""

private let chatGPTUsageJSON = """
{"email":"alex@example.com","plan_type":"prolite",
 "rate_limit":{"allowed":false,"limit_reached":true,
   "primary_window":{"used_percent":100,"limit_window_seconds":604800,"reset_after_seconds":356510,"reset_at":1797898366},
   "secondary_window":{"used_percent":12.5,"limit_window_seconds":18000,"reset_after_seconds":50,"reset_at":1797890000}}}
"""

private let lrModelsJSON = """
{"data":{"group_by":"model","groups":[
  {"key":"m1","requests":5,"total_tokens":100},
  {"key":"m2","requests":9,"total_tokens":300}]}}
"""

private let lrKeysJSON = """
{"data":{"group_by":"key","groups":[
  {"key":"k1","name":"laptop","requests":2,"total_tokens":10},
  {"key":"k2","name":"mini","requests":3,"total_tokens":20}]}}
"""

// MARK: - Claude

@Test func claudeFetchParsesWindows() async throws {
    let http = StubHTTP { _ in (200, claudeUsageJSON) }
    let cred = Credential(
        accessToken: "at-live", refreshToken: "rt-live",
        expiresAt: Date(timeIntervalSince1970: 1_900_000_000)
    )
    let result = try await ClaudeProvider().fetchUsage(
        account: Account(provider: .claude, label: "Claude"),
        credential: cred, http: http, now: Date(timeIntervalSince1970: 1_800_000_000)
    )
    let req = try #require(http.requests.first)
    #expect(req.url?.absoluteString == "https://api.anthropic.com/api/oauth/usage")
    #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer at-live")
    #expect(req.value(forHTTPHeaderField: "anthropic-beta") == "oauth-2025-04-20")
    #expect(result.reading.windows.map(\.name) == ["5-hour", "7-day"])
    #expect(result.credential == nil)
}

@Test func claudeExpiredTokenRefreshesAndRotates() async throws {
    let http = StubHTTP { req in
        if req.url?.absoluteString == "https://console.anthropic.com/v1/oauth/token" {
            return (200, #"{"access_token":"at-new","refresh_token":"rt-new","expires_in":28800}"#)
        }
        return (200, claudeUsageJSON)
    }
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let cred = Credential(
        accessToken: "at-old", refreshToken: "rt-old",
        expiresAt: now.addingTimeInterval(-60)
    )
    let result = try await ClaudeProvider().fetchUsage(
        account: Account(provider: .claude, label: "C"),
        credential: cred, http: http, now: now
    )
    #expect(http.requests.count == 2)
    let refreshReq = http.requests[0]
    #expect(refreshReq.httpMethod == "POST")
    #expect(refreshReq.url?.absoluteString == "https://console.anthropic.com/v1/oauth/token")
    let body = try #require(refreshReq.httpBody)
    let obj = try #require(try JSONSerialization.jsonObject(with: body) as? [String: String])
    #expect(obj["grant_type"] == "refresh_token")
    #expect(obj["refresh_token"] == "rt-old")
    #expect(obj["client_id"] == "9d1c250a-e61b-44d9-88ed-5944d1962f5e")
    let usageReq = http.requests[1]
    #expect(usageReq.value(forHTTPHeaderField: "Authorization") == "Bearer at-new")
    #expect(result.credential?.accessToken == "at-new")
    #expect(result.credential?.refreshToken == "rt-new")
    #expect(result.credential?.expiresAt == now.addingTimeInterval(28800))
}

@Test func claudeRefreshRejectedNeedsAuth() async {
    let http = StubHTTP { _ in (400, #"{"error":"invalid_grant"}"#) }
    let cred = Credential(
        accessToken: "at-old", refreshToken: "rt-old",
        expiresAt: Date(timeIntervalSince1970: 0)
    )
    await #expect(throws: ProviderError.needsAuth) {
        _ = try await ClaudeProvider().fetchUsage(
            account: Account(provider: .claude, label: "C"),
            credential: cred, http: http, now: Date()
        )
    }
}

@Test func claudeUsage401NeedsAuth() async {
    let http = StubHTTP { _ in (401, "{}") }
    let cred = Credential(
        accessToken: "at-live", expiresAt: Date(timeIntervalSince1970: 1_900_000_000)
    )
    await #expect(throws: ProviderError.needsAuth) {
        _ = try await ClaudeProvider().fetchUsage(
            account: Account(provider: .claude, label: "C"),
            credential: cred, http: http, now: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }
}

@Test func claude429RateLimited() async {
    let http = StubHTTP { _ in (429, "{}") }
    let cred = Credential(
        accessToken: "at-live", expiresAt: Date(timeIntervalSince1970: 1_900_000_000)
    )
    await #expect(throws: ProviderError.rateLimited) {
        _ = try await ClaudeProvider().fetchUsage(
            account: Account(provider: .claude, label: "C"),
            credential: cred, http: http, now: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }
}

@Test func chatGPT429RateLimited() async {
    let http = StubHTTP { _ in (429, "{}") }
    await #expect(throws: ProviderError.rateLimited) {
        _ = try await ChatGPTProvider().fetchUsage(
            account: Account(provider: .chatgpt, label: "G"),
            credential: Credential(accessToken: "at"), http: http, now: Date()
        )
    }
}

@Test func lunaRoute429RateLimited() async {
    let http = StubHTTP { _ in (429, "{}") }
    await #expect(throws: ProviderError.rateLimited) {
        _ = try await LunaRouteProvider().fetchUsage(
            account: Account(provider: .lunaroute, label: "LR"),
            credential: Credential(accessToken: "lr_test"), http: http, now: Date()
        )
    }
}

@Test func providerHTTPErrorSurfacesStatus() async {
    let http = StubHTTP { _ in (500, "{}") }
    let cred = Credential(
        accessToken: "at-live", expiresAt: Date(timeIntervalSince1970: 1_900_000_000)
    )
    await #expect(throws: ProviderError.http(500)) {
        _ = try await ClaudeProvider().fetchUsage(
            account: Account(provider: .claude, label: "C"),
            credential: cred, http: http, now: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }
}

// MARK: - ChatGPT

@Test func chatGPTFetchParsesWindowsAndSendsHeaders() async throws {
    let http = StubHTTP { _ in (200, chatGPTUsageJSON) }
    let account = Account(provider: .chatgpt, label: "G", accountKey: "acct-key")
    let cred = Credential(accessToken: "at-gpt", accountID: "acct-cred")
    let result = try await ChatGPTProvider().fetchUsage(
        account: account, credential: cred, http: http, now: Date()
    )
    let req = try #require(http.requests.first)
    #expect(req.url?.absoluteString == "https://chatgpt.com/backend-api/wham/usage")
    #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer at-gpt")
    #expect(req.value(forHTTPHeaderField: "ChatGPT-Account-Id") == "acct-cred")
    #expect(result.reading.windows.map(\.name) == ["7-day", "5-hour"])
    #expect(result.credential == nil)
}

@Test func chatGPT401WithoutRefreshNeedsAuth() async {
    let http = StubHTTP { _ in (401, "{}") }
    await #expect(throws: ProviderError.needsAuth) {
        _ = try await ChatGPTProvider().fetchUsage(
            account: Account(provider: .chatgpt, label: "G"),
            credential: Credential(accessToken: "at"), http: http, now: Date()
        )
    }
}

@Test func chatGPT401RefreshesAndRetries() async throws {
    let http = StubHTTP { req in
        if req.url?.absoluteString == "https://auth.openai.com/oauth/token" {
            return (200, #"{"access_token":"at-gpt-new","refresh_token":"rt-gpt-new"}"#)
        }
        if req.value(forHTTPHeaderField: "Authorization") == "Bearer at-gpt-new" {
            return (200, chatGPTUsageJSON)
        }
        return (401, "{}")
    }
    let cred = Credential(accessToken: "at-gpt-old", refreshToken: "rt-gpt-old", accountID: "acct-1")
    let result = try await ChatGPTProvider().fetchUsage(
        account: Account(provider: .chatgpt, label: "G"),
        credential: cred, http: http, now: Date()
    )
    #expect(http.requests.count == 3)
    let refreshReq = http.requests[1]
    #expect(refreshReq.url?.absoluteString == "https://auth.openai.com/oauth/token")
    let refreshBody = try #require(refreshReq.httpBody)
    let bodyObj = try #require(try JSONSerialization.jsonObject(with: refreshBody) as? [String: String])
    #expect(bodyObj["grant_type"] == "refresh_token")
    #expect(bodyObj["refresh_token"] == "rt-gpt-old")
    #expect(bodyObj["client_id"] == "app_EMoamEEZ73f0CkXaXp7hrann")
    #expect(result.credential?.accessToken == "at-gpt-new")
    #expect(result.credential?.refreshToken == "rt-gpt-new")
    #expect(result.reading.windows.map(\.name) == ["7-day", "5-hour"])
}

// MARK: - LunaRoute

@Test func lunaRouteFetchesBothGroupings() async throws {
    let http = StubHTTP { req in
        let url = req.url?.absoluteString ?? ""
        if url.hasSuffix("group_by=model") { return (200, lrModelsJSON) }
        if url.hasSuffix("group_by=key") { return (200, lrKeysJSON) }
        return (404, "{}")
    }
    let result = try await LunaRouteProvider().fetchUsage(
        account: Account(provider: .lunaroute, label: "LR"),
        credential: Credential(accessToken: "lr_test"), http: http, now: Date()
    )
    let usageRequests = http.requests.filter { $0.url?.absoluteString.contains("/v1/usage") ?? false }
    #expect(usageRequests.count == 2)
    #expect(usageRequests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer lr_test" })
    #expect(usageRequests.compactMap { $0.url?.absoluteString }.sorted() == [
        "https://api.lunaroute.com/v1/usage?group_by=key",
        "https://api.lunaroute.com/v1/usage?group_by=model",
    ])
    #expect(result.reading.totalTokens == 30)
    #expect(result.reading.statGroups.first?.name == "m2")
    #expect(result.credential == nil)
}
