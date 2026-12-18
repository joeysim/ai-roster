import Foundation
import Testing
@testable import AIRosterCore

private let claudeCookieUsageJSON = """
{"five_hour":{"utilization":37.0,"resets_at":"2026-12-17T23:00:00+00:00"},
 "seven_day":{"utilization":62.4,"resets_at":"2026-12-21T00:00:00+00:00"}}
"""

private let claudeBootstrapJSON = #"{"account":{"lastActiveOrgId":"org-9"}}"#

@Test func cookieCredentialRoundTripsAndDecodesLegacy() throws {
    let cookie = Credential(sessionKey: "sk-ant-sid01-abc", orgID: "org-1")
    let data = try JSONEncoder().encode(cookie)
    let decoded = try JSONDecoder().decode(Credential.self, from: data)
    #expect(decoded.sessionKey == "sk-ant-sid01-abc")
    #expect(decoded.orgID == "org-1")

    let legacy = #"{"accessToken":"at-old","refreshToken":"rt-old","accountID":"uuid-1"}"#
    let legacyCred = try JSONDecoder().decode(Credential.self, from: Data(legacy.utf8))
    #expect(legacyCred.accessToken == "at-old")
    #expect(legacyCred.sessionKey == nil)
    #expect(legacyCred.orgID == nil)
}

@Test func claudeCookieFetchUsesClaudeAIEndpoint() async throws {
    let http = StubHTTP { req in
        if req.url?.absoluteString == "https://claude.ai/api/organizations/org-1/usage" {
            return (200, claudeCookieUsageJSON)
        }
        return (404, "{}")
    }
    let cred = Credential(sessionKey: "sk-ant-sid01-abc", orgID: "org-1", plan: "Ultra")
    let result = try await ClaudeProvider().fetchUsage(
        account: Account(provider: .claude, label: "Claude"),
        credential: cred, http: http, now: Date()
    )
    #expect(result.plan == "Ultra")
    #expect(result.reading.windows.map(\.name) == ["5-hour", "7-day"])
    #expect(result.reading.windows.first?.usedPercent == 37.0)
    let req = try #require(http.requests.first)
    let cookie = try #require(req.value(forHTTPHeaderField: "Cookie"))
    #expect(cookie.contains("sessionKey=sk-ant-sid01-abc"))
    #expect(req.value(forHTTPHeaderField: "Referer") == "https://claude.ai")
    #expect(http.requests.count == 1)
    #expect(result.credential == nil)
}

@Test func claudeCookieFetchResolvesOrgIDFromBootstrap() async throws {
    let http = StubHTTP { req in
        let url = req.url?.absoluteString ?? ""
        if url == "https://claude.ai/api/bootstrap" { return (200, claudeBootstrapJSON) }
        if url == "https://claude.ai/api/organizations/org-9/usage" { return (200, claudeCookieUsageJSON) }
        return (404, "{}")
    }
    let cred = Credential(sessionKey: "sk-ant-sid01-abc")
    let result = try await ClaudeProvider().fetchUsage(
        account: Account(provider: .claude, label: "Claude"),
        credential: cred, http: http, now: Date()
    )
    #expect(http.requests.map(\.url?.absoluteString) == [
        "https://claude.ai/api/bootstrap",
        "https://claude.ai/api/organizations/org-9/usage",
    ])
    #expect(result.credential?.orgID == "org-9")
    #expect(result.credential?.sessionKey == "sk-ant-sid01-abc")
    #expect(result.reading.windows.count == 2)
}

@Test func claudeCookieFetchResolvesOrgFromMemberships() async throws {
    let bootstrap = #"{"account":{"memberships":[{"organization":{"uuid":"org-7"}}]}}"#
    let http = StubHTTP { req in
        let url = req.url?.absoluteString ?? ""
        if url == "https://claude.ai/api/bootstrap" { return (200, bootstrap) }
        if url == "https://claude.ai/api/organizations/org-7/usage" { return (200, claudeCookieUsageJSON) }
        return (404, "{}")
    }
    let result = try await ClaudeProvider().fetchUsage(
        account: Account(provider: .claude, label: "Claude"),
        credential: Credential(sessionKey: "sk-ant-sid01-abc"), http: http, now: Date()
    )
    #expect(result.credential?.orgID == "org-7")
    #expect(result.reading.windows.count == 2)
}

@Test func claudeCookie403NeedsAuth() async {
    let http = StubHTTP { _ in (403, #"{"error":"invalid session"}"#) }
    let cred = Credential(sessionKey: "sk-ant-sid01-expired", orgID: "org-1")
    await #expect(throws: ProviderError.needsAuth) {
        _ = try await ClaudeProvider().fetchUsage(
            account: Account(provider: .claude, label: "Claude"),
            credential: cred, http: http, now: Date()
        )
    }
}

@Test func claudeCookie429RateLimited() async {
    let http = StubHTTP { _ in (429, "{}") }
    let cred = Credential(sessionKey: "sk-ant-sid01-abc", orgID: "org-1")
    await #expect(throws: ProviderError.rateLimited) {
        _ = try await ClaudeProvider().fetchUsage(
            account: Account(provider: .claude, label: "Claude"),
            credential: cred, http: http, now: Date()
        )
    }
}

@Test func claudeCookieRejectsUnsafeOrgID() async {
    let http = StubHTTP { _ in (200, claudeCookieUsageJSON) }
    let cred = Credential(sessionKey: "sk-ant-sid01-abc", orgID: "org/../../other?x=1", plan: "Ultra")
    await #expect(throws: ProviderError.decoding("claude org id")) {
        _ = try await ClaudeProvider().fetchUsage(
            account: Account(provider: .claude, label: "Claude"),
            credential: cred, http: http, now: Date()
        )
    }
}
