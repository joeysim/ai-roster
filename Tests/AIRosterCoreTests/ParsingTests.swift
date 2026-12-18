import Foundation
import Testing
@testable import AIRosterCore

private func base64URL(_ s: String) -> String {
    Data(s.utf8).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

private func jwt(email: String) -> String {
    let header = base64URL(#"{"alg":"none"}"#)
    let payload = base64URL(#"{"email":"\#(email)"}"#)
    return "\(header).\(payload).sig"
}

private func expectBadCredential(_ body: () throws -> Credential) {
    do {
        _ = try body()
        Issue.record("expected badCredential error, got a credential")
    } catch let error as ProviderError {
        guard case .badCredential = error else {
            Issue.record("expected badCredential, got \(error)")
            return
        }
    } catch {
        Issue.record("expected ProviderError, got \(error)")
    }
}

// MARK: - CredentialParser

@Test func claudePastedCredentialWrapper() throws {
    let json = """
    {"claudeAiOauth":{"accessToken":"at-1","refreshToken":"rt-1","expiresAt":1797207278483,"accountUuid":"uuid-1"}}
    """
    let c = try CredentialParser.parse(pasted: json, provider: .claude)
    #expect(c == Credential(
        accessToken: "at-1",
        refreshToken: "rt-1",
        expiresAt: Date(timeIntervalSince1970: 1797207278.483),
        accountID: "uuid-1"
    ))
}

@Test func claudePastedInnerCredential() throws {
    let json = #"{"accessToken":"at-2","refreshToken":"rt-2","expiresAt":1000,"accountUuid":"uuid-2"}"#
    let c = try CredentialParser.parse(pasted: json, provider: .claude)
    #expect(c.accessToken == "at-2")
    #expect(c.refreshToken == "rt-2")
    #expect(c.expiresAt == Date(timeIntervalSince1970: 1))
    #expect(c.accountID == "uuid-2")
}

@Test func claudeTruncatedJSONRejected() {
    expectBadCredential { try CredentialParser.parse(pasted: #"{"claudeAiOauth":{"accessToken":"at"#, provider: .claude) }
}

@Test func claudeMissingAccessTokenRejected() {
    expectBadCredential { try CredentialParser.parse(pasted: #"{"claudeAiOauth":{"refreshToken":"rt"}}"#, provider: .claude) }
}

@Test func chatGPTCodexAuthParsed() throws {
    let idToken = jwt(email: "alex@example.com")
    let json = """
    {"auth_mode":"chatgpt","OPENAI_API_KEY":null,"tokens":{"id_token":"\(idToken)","access_token":"at-3","refresh_token":"rt-3","account_id":"acct-3"},"last_refresh":"2026-12-15T10:00:00Z"}
    """
    let c = try CredentialParser.parse(pasted: json, provider: .chatgpt)
    #expect(c.accessToken == "at-3")
    #expect(c.refreshToken == "rt-3")
    #expect(c.accountID == "acct-3")
    #expect(c.expiresAt == nil)
    #expect(UsageParsing.chatGPTEmail(Data(json.utf8)) == "alex@example.com")
}

@Test func chatGPTInvalidOrMissingTokensRejected() {
    expectBadCredential { try CredentialParser.parse(pasted: "not json", provider: .chatgpt) }
    expectBadCredential { try CredentialParser.parse(pasted: #"{"tokens":{}}"#, provider: .chatgpt) }
}

@Test func lunaRouteKeyParsed() throws {
    let c = try CredentialParser.parse(pasted: "  lr_test123\n", provider: .lunaroute)
    #expect(c == Credential(accessToken: "lr_test123", refreshToken: nil, expiresAt: nil, accountID: nil))
}

@Test func lunaRouteNonKeyRejected() {
    expectBadCredential { try CredentialParser.parse(pasted: "sk-ant-123", provider: .lunaroute) }
}

@Test func jwtEmailReturnsNilOnGarbage() {
    #expect(CredentialParser.jwtEmail("not-a-jwt") == nil)
    #expect(CredentialParser.jwtEmail("a.!!!.c") == nil)
}

// MARK: - UsageParsing

@Test func claudeWindowsParsed() throws {
    let json = """
    {"five_hour":{"utilization":24.5,"resets_at":"2026-12-17T18:00:00.500+00:00"},
     "seven_day":{"utilization":62.4,"resets_at":"2026-12-20T00:00:00+00:00"},
     "seven_day_opus":null,
     "seven_day_sonnet":{"utilization":110,"resets_at":null}}
    """
    let reading = try UsageParsing.parseClaude(Data(json.utf8))
    #expect(reading.windows.count == 3)
    #expect(reading.windows[0] == UsageWindow(
        name: "5-hour", usedPercent: 24.5,
        resetsAt: Date(timeIntervalSince1970: 1797530400.5)
    ))
    #expect(reading.windows[1] == UsageWindow(
        name: "7-day", usedPercent: 62.4,
        resetsAt: Date(timeIntervalSince1970: 1797724800)
    ))
    #expect(reading.windows[2].name == "7-day Sonnet")
    #expect(reading.windows[2].usedPercent == 100)
    #expect(reading.windows[2].resetsAt == nil)
}

@Test func claudeGarbageThrowsDecoding() {
    #expect(throws: ProviderError.self) {
        _ = try UsageParsing.parseClaude(Data("not json".utf8))
    }
}

@Test func chatGPTWindowsParsed() throws {
    let json = """
    {"email":"alex@example.com","plan_type":"prolite",
     "rate_limit":{"allowed":false,"limit_reached":true,
       "primary_window":{"used_percent":100,"limit_window_seconds":604800,"reset_after_seconds":356510,"reset_at":1797898366},
       "secondary_window":{"used_percent":12.5,"limit_window_seconds":18000,"reset_after_seconds":50,"reset_at":1797890000}}}
    """
    let reading = try UsageParsing.parseChatGPT(Data(json.utf8))
    #expect(reading.windows == [
        UsageWindow(name: "7-day", usedPercent: 100, resetsAt: Date(timeIntervalSince1970: 1797898366)),
        UsageWindow(name: "5-hour", usedPercent: 12.5, resetsAt: Date(timeIntervalSince1970: 1797890000)),
    ])
    #expect(UsageParsing.chatGPTEmail(Data(json.utf8)) == "alex@example.com")
}

@Test func chatGPTNullWindowsYieldNoWindows() throws {
    let reading = try UsageParsing.parseChatGPT(Data(#"{"rate_limit":{"primary_window":null,"secondary_window":null}}"#.utf8))
    #expect(reading.windows.isEmpty)
}

@Test func chatGPTMissingRateLimitYieldsNoWindows() throws {
    let reading = try UsageParsing.parseChatGPT(Data(#"{"email":"a@b.com"}"#.utf8))
    #expect(reading.windows.isEmpty)
}

@Test func lunaRouteGroupsParsed() throws {
    let models = """
    {"data":{"from":"2026-12-10T21:00:00Z","group_by":"model","groups":[
      {"key":"m1","requests":5,"total_tokens":100},
      {"key":null,"requests":1,"total_tokens":50},
      {"key":"m2","requests":9,"total_tokens":300}]}}
    """
    let keys = """
    {"data":{"group_by":"key","groups":[
      {"key":"k1","name":"laptop","requests":2,"total_tokens":10},
      {"key":"k2","name":"mini","requests":3,"total_tokens":20}]}}
    """
    let reading = try UsageParsing.parseLunaRoute(modelData: Data(models.utf8), keyData: Data(keys.utf8))
    #expect(reading.statGroups == [
        StatGroup(name: "m2", requests: 9, totalTokens: 300),
        StatGroup(name: "m1", requests: 5, totalTokens: 100),
        StatGroup(name: "unknown", requests: 1, totalTokens: 50),
    ])
    #expect(reading.totalRequests == 5)
    #expect(reading.totalTokens == 30)
}

@Test func lunaRouteEmptyGroupsYieldZeros() throws {
    let empty = #"{"data":{"group_by":"model","groups":[]}}"#
    let reading = try UsageParsing.parseLunaRoute(modelData: Data(empty.utf8), keyData: Data(empty.utf8))
    #expect(reading.statGroups.isEmpty)
    #expect(reading.totalRequests == 0)
    #expect(reading.totalTokens == 0)
}
