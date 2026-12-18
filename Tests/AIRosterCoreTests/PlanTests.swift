import Foundation
import Testing
@testable import AIRosterCore

private let cookieUsageJSON = """
{"five_hour":null,"seven_day":{"utilization":10.0,"resets_at":"2026-12-24T12:00:00+00:00"}}
"""

private let bootstrapJSON = """
{"account":{"memberships":[
  {"organization":{"uuid":"org-1","plan_display_name":"Ultra","rate_limit_tier":"default_claude_max_20x"}}
]}}
"""

private let chatGPTJSON = """
{"email":"alex@example.com","plan_type":"prolite",
 "rate_limit":{"primary_window":{"used_percent":40,"limit_window_seconds":604800,"reset_at":1797898366},"secondary_window":null}}
"""

@Test func planNameMapping() {
    #expect(Format.planName("prolite") == "Pro Lite")
    #expect(Format.planName("teams") == "Teams")
    #expect(Format.planName("max") == "Max")
    #expect(Format.planName("ultra") == "Ultra")
    #expect(Format.planName("api_individual") == "Api Individual")
}

@Test func claudeOAuthCredentialCapturesPlan() throws {
    let max = #"{"claudeAiOauth":{"accessToken":"at","refreshToken":"rt","subscriptionType":"max","rateLimitTier":"default_claude_max_20x"}}"#
    #expect(try CredentialParser.parse(pasted: max, provider: .claude).plan == "Max 20x")
    let pro = #"{"claudeAiOauth":{"accessToken":"at","subscriptionType":"pro"}}"#
    #expect(try CredentialParser.parse(pasted: pro, provider: .claude).plan == "Pro")
    let none = #"{"claudeAiOauth":{"accessToken":"at"}}"#
    #expect(try CredentialParser.parse(pasted: none, provider: .claude).plan == nil)
}

@Test func chatGPTPlanParsed() {
    #expect(UsageParsing.chatGPTPlan(Data(#"{"plan_type":"prolite"}"#.utf8)) == "Pro Lite")
    #expect(UsageParsing.chatGPTPlan(Data("{}".utf8)) == nil)
}

@Test func claudeCookieProviderResolvesPlanFromBootstrapOnce() async throws {
    let http = StubHTTP { req in
        let url = req.url?.absoluteString ?? ""
        if url == "https://claude.ai/api/bootstrap" { return (200, bootstrapJSON) }
        if url == "https://claude.ai/api/organizations/org-1/usage" { return (200, cookieUsageJSON) }
        return (404, "{}")
    }
    let provider = ClaudeProvider()
    let first = try await provider.fetchUsage(
        account: Account(provider: .claude, label: "Claude"),
        credential: Credential(sessionKey: "k", orgID: "org-1"), http: http, now: Date()
    )
    #expect(first.plan == "Ultra")
    #expect(first.credential?.plan == "Ultra")
    #expect(http.requests.filter { $0.url?.absoluteString.contains("bootstrap") ?? false }.count == 1)

    let rotated = try #require(first.credential)
    let second = try await provider.fetchUsage(
        account: Account(provider: .claude, label: "Claude"),
        credential: rotated, http: http, now: Date()
    )
    #expect(second.plan == "Ultra")
    #expect(second.credential == nil)
    // bootstrap not called again
    #expect(http.requests.filter { $0.url?.absoluteString.contains("bootstrap") ?? false }.count == 1)
}

@Test func chatGPTProviderReturnsPlan() async throws {
    let http = StubHTTP { _ in (200, chatGPTJSON) }
    let result = try await ChatGPTProvider().fetchUsage(
        account: Account(provider: .chatgpt, label: "G"),
        credential: Credential(accessToken: "at"), http: http, now: Date()
    )
    #expect(result.plan == "Pro Lite")
}

@Test func lunaRouteProviderReturnsPlan() async throws {
    let models = #"{"data":{"group_by":"model","groups":[]}}"#
    let keys = #"{"data":{"group_by":"key","groups":[]}}"#
    let capacity = #"{"success":true,"data":{"config":{"plan":"teams","priority_lanes":10,"background_lanes":30},"now":{"in_use":0,"limit":10,"saturated":false}}}"#
    let http = StubHTTP { req in
        let url = req.url?.absoluteString ?? ""
        if url.contains("group_by=model") { return (200, models) }
        if url.contains("group_by=key") { return (200, keys) }
        if url.contains("capacity") { return (200, capacity) }
        return (404, "{}")
    }
    let result = try await LunaRouteProvider().fetchUsage(
        account: Account(provider: .lunaroute, label: "LR"),
        credential: Credential(accessToken: "lr_x"), http: http, now: Date()
    )
    #expect(result.plan == "Teams")
}
