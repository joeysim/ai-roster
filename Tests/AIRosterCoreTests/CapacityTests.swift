import Foundation
import Testing
@testable import AIRosterCore

private let capacityJSON = """
{"data":{
  "admission":{"as_of":"2026-12-16","last_7d":[]},
  "capacity_for":"org",
  "config":{"background_lanes":30,"overflow_routing":"enabled","plan":"teams","priority_lanes":10},
  "history":{"as_of":"2026-12-16","last_7d":{"avg_lanes":0.2,"days_active":6,"days_covered":7,"lane_hours":30.263,"p95_lanes":9,"peak_lanes":7,"queued_pct":0.3}},
  "now":{"available":10,"background":{"available":30,"in_use":0,"limit":30,"saturated":false},"in_use":0,"ledger":"up","limit":10,"sampled_at":"2026-12-17T21:40:38.061188085Z","saturated":false}
},"generated_at":"2026-12-17T21:41:10.949650331Z","success":true}
"""

private let lrModelsJSON = """
{"data":{"group_by":"model","groups":[{"key":"m1","requests":5,"total_tokens":100},{"key":"m2","requests":9,"total_tokens":300}]}}
"""

private let lrKeysJSON = """
{"data":{"group_by":"key","groups":[{"key":"k1","name":"laptop","requests":2,"total_tokens":10},{"key":"k2","name":"mini","requests":3,"total_tokens":20}]}}
"""

private func lunaRouteAccount() -> Account {
    Account(provider: .lunaroute, label: "LR")
}

// MARK: - parseLunaRouteCapacity

@Test func parseCapacityLiveShape() throws {
    let cap = try #require(UsageParsing.parseLunaRouteCapacity(Data(capacityJSON.utf8)))
    #expect(cap.plan == "teams")
    #expect(cap.priorityLanes == 10)
    #expect(cap.backgroundLanes == 30)
    #expect(cap.now == LunaRoutePool(limit: 10, inUse: 0, available: 10, saturated: false))
    #expect(cap.backgroundNow == LunaRoutePool(limit: 30, inUse: 0, available: 30, saturated: false))
    #expect(cap.peak7d == 7)
    #expect(cap.avg7d == 0.2)
    #expect(cap.p957d == 9)
    #expect(cap.queuedPct7d == 0.3)
}

@Test func parseCapacityKeepsNullsAsUnknown() throws {
    let json = """
    {"success":true,"data":{
      "now":{"in_use":null,"limit":null,"saturated":null,"background":null},
      "config":{"priority_lanes":null,"background_lanes":0,"plan":null},
      "history":{"last_7d":null}}}
    """
    let cap = try #require(UsageParsing.parseLunaRouteCapacity(Data(json.utf8)))
    #expect(cap.now == LunaRoutePool(limit: nil, inUse: nil, available: nil, saturated: nil))
    #expect(cap.backgroundNow == nil)
    #expect(cap.priorityLanes == nil)
    #expect(cap.backgroundLanes == 0)
    #expect(cap.plan == nil)
    #expect(cap.peak7d == nil)
}

@Test func parseCapacityDegradedOrGarbage() {
    #expect(UsageParsing.parseLunaRouteCapacity(Data("not json".utf8)) == nil)
    #expect(UsageParsing.parseLunaRouteCapacity(Data(#"{"success":true,"data":null}"#.utf8)) == nil)
    let degraded = try? UsageParsing.parseLunaRouteCapacity(Data(#"{"success":true,"data":{"now":null,"config":null,"history":null}}"#.utf8))
    #expect(degraded?.now == nil)
    #expect(degraded?.priorityLanes == nil)
}

// MARK: - Provider capacity fetch

@Test func lunaRouteFetchesCapacityAndTokens() async throws {
    let http = StubHTTP { req in
        let url = req.url?.absoluteString ?? ""
        if url.hasSuffix("group_by=model") { return (200, lrModelsJSON) }
        if url.hasSuffix("group_by=key") { return (200, lrKeysJSON) }
        if url == "https://api.lunaroute.com/v1/capacity" { return (200, capacityJSON) }
        return (404, "{}")
    }
    let result = try await LunaRouteProvider().fetchUsage(
        account: lunaRouteAccount(), credential: Credential(accessToken: "lr_test"),
        http: http, now: Date()
    )
    #expect(result.reading.totalTokens == 30)
    let capacity = try #require(result.reading.capacity)
    #expect(capacity.now?.inUse == 0)
    #expect(capacity.now?.limit == 10)
    #expect(capacity.priorityLanes == 10)
    let capacityRequest = try #require(http.requests.first { $0.url?.absoluteString == "https://api.lunaroute.com/v1/capacity" })
    #expect(capacityRequest.value(forHTTPHeaderField: "LUNAROUTE-API-KEY") == "lr_test")
    #expect(http.requests.count == 3)
}

@Test func lunaRouteFallsBackWhenCapacityFails() async throws {
    let http = StubHTTP { req in
        let url = req.url?.absoluteString ?? ""
        if url.hasSuffix("group_by=model") { return (200, lrModelsJSON) }
        if url.hasSuffix("group_by=key") { return (200, lrKeysJSON) }
        return (500, "{}")
    }
    let result = try await LunaRouteProvider().fetchUsage(
        account: lunaRouteAccount(), credential: Credential(accessToken: "lr_test"),
        http: http, now: Date()
    )
    #expect(result.reading.capacity == nil)
    #expect(result.reading.totalTokens == 30)
}

@Test func lunaRouteFallsBackWhenCapacityGarbage() async throws {
    let http = StubHTTP { req in
        let url = req.url?.absoluteString ?? ""
        if url.hasSuffix("group_by=model") { return (200, lrModelsJSON) }
        if url.hasSuffix("group_by=key") { return (200, lrKeysJSON) }
        return (200, "not json")
    }
    let result = try await LunaRouteProvider().fetchUsage(
        account: lunaRouteAccount(), credential: Credential(accessToken: "lr_test"),
        http: http, now: Date()
    )
    #expect(result.reading.capacity == nil)
    #expect(result.reading.totalTokens == 30)
}

@Test func lunaRouteUsage401NeedsAuth() async {
    let http = StubHTTP { _ in (401, "{}") }
    await #expect(throws: ProviderError.needsAuth) {
        _ = try await LunaRouteProvider().fetchUsage(
            account: lunaRouteAccount(), credential: Credential(accessToken: "lr_test"),
            http: http, now: Date()
        )
    }
}
