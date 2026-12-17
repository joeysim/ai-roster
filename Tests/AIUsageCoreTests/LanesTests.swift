import Foundation
import Testing
@testable import AIUsageCore

private let lanesSnapshotJSON = """
{"plan":{"id":"p1","name":"Pro","interactiveLanes":4,"backgroundLanes":2},
 "period":{"start":"2026-12-01T00:00:00Z","end":"2027-01-01T00:00:00Z"},
 "totals":{"requests":120,"queuedMs":2500,"requestMs":9000,"rejected":3,"rejectQueuedMs":100},
 "status":"elevated",
 "suggestedAction":{"kind":"add_lanes","url":"https://app.lunaroute.com","message":"Add lanes"}}
"""

private func mcpEnvelope(text: String) -> String {
    let payload: [String: Any] = [
        "jsonrpc": "2.0", "id": 2,
        "result": ["content": [["type": "text", "text": text]]],
    ]
    return String(decoding: try! JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
}

private let lrModelsJSON = """
{"data":{"group_by":"model","groups":[{"key":"m1","requests":5,"total_tokens":100},{"key":"m2","requests":9,"total_tokens":300}]}}
"""

private let lrKeysJSON = """
{"data":{"group_by":"key","groups":[{"key":"k1","name":"laptop","requests":2,"total_tokens":10},{"key":"k2","name":"mini","requests":3,"total_tokens":20}]}}
"""

private func lunaRouteAccount() -> Account {
    Account(provider: .lunaroute, label: "LR")
}

// MARK: - parseLunaRouteLanes

@Test func parseLunaRouteLanesParsesSnapshot() throws {
    let lanes = try #require(UsageParsing.parseLunaRouteLanes(Data(lanesSnapshotJSON.utf8)))
    #expect(lanes.planName == "Pro")
    #expect(lanes.interactiveLanes == 4)
    #expect(lanes.backgroundLanes == 2)
    #expect(lanes.requests == 120)
    #expect(lanes.rejected == 3)
    #expect(lanes.queuedMs == 2500)
    #expect(lanes.status == "elevated")
    #expect(lanes.actionMessage == "Add lanes")
}

@Test func parseLunaRouteLanesTolerantOfNulls() throws {
    let json = #"{"plan":{"name":"Solo","interactiveLanes":null,"backgroundLanes":null},"totals":{},"status":"ok"}"#
    let lanes = try #require(UsageParsing.parseLunaRouteLanes(Data(json.utf8)))
    #expect(lanes.interactiveLanes == nil)
    #expect(lanes.backgroundLanes == nil)
    #expect(lanes.requests == 0)
    #expect(lanes.rejected == 0)
    #expect(lanes.status == "ok")
}

@Test func parseLunaRouteLanesGarbageReturnsNil() {
    #expect(UsageParsing.parseLunaRouteLanes(Data("not json".utf8)) == nil)
    #expect(UsageParsing.parseLunaRouteLanes(Data(#"{"plan":{}}"#.utf8)) == nil)
}

// MARK: - Provider MCP lanes

@Test func lunaRouteFetchesLanesViaMCP() async throws {
    let http = StubHTTP { req in
        let url = req.url?.absoluteString ?? ""
        if url.hasSuffix("group_by=model") { return (200, lrModelsJSON) }
        if url.hasSuffix("group_by=key") { return (200, lrKeysJSON) }
        if url == "https://mcp.lunaroute.com/mcp" {
            let body = req.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
            if body.contains("initialize") { return (200, #"{"jsonrpc":"2.0","id":1,"result":{}}"#) }
            if body.contains("get_usage") { return (200, mcpEnvelope(text: lanesSnapshotJSON)) }
            return (200, #"{"jsonrpc":"2.0","id":2,"error":{"code":-32602,"message":"bad"}}"#)
        }
        return (404, "{}")
    }
    let result = try await LunaRouteProvider().fetchUsage(
        account: lunaRouteAccount(), credential: Credential(accessToken: "lr_test"),
        http: http, now: Date()
    )
    #expect(http.requests.count == 4)
    #expect(result.reading.totalTokens == 30)
    let lanes = try #require(result.reading.lanes)
    #expect(lanes.planName == "Pro")
    #expect(lanes.interactiveLanes == 4)
    #expect(lanes.status == "elevated")
    let callRequest = try #require(http.requests.first { req in
        req.url?.absoluteString == "https://mcp.lunaroute.com/mcp"
            && String(decoding: req.httpBody ?? Data(), as: UTF8.self).contains("get_usage")
    })
    #expect(callRequest.value(forHTTPHeaderField: "Authorization") == "Bearer lr_test")
}

@Test func lunaRouteFallsBackWhenMCPUnknownTool() async throws {
    let http = StubHTTP { req in
        let url = req.url?.absoluteString ?? ""
        if url.hasSuffix("group_by=model") { return (200, lrModelsJSON) }
        if url.hasSuffix("group_by=key") { return (200, lrKeysJSON) }
        if url == "https://mcp.lunaroute.com/mcp" {
            let body = req.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
            if body.contains("initialize") { return (200, #"{"jsonrpc":"2.0","id":1,"result":{}}"#) }
            return (200, #"{"jsonrpc":"2.0","id":2,"error":{"code":-32602,"message":"Unknown tool: get_usage"}}"#)
        }
        return (404, "{}")
    }
    let result = try await LunaRouteProvider().fetchUsage(
        account: lunaRouteAccount(), credential: Credential(accessToken: "lr_test"),
        http: http, now: Date()
    )
    #expect(result.reading.lanes == nil)
    #expect(result.reading.totalTokens == 30)
}

@Test func lunaRouteFallsBackWhenMCPUnreachable() async throws {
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
    #expect(result.reading.lanes == nil)
    #expect(result.reading.totalTokens == 30)
}

@Test func lunaRouteParsesSSEEnvelope() async throws {
    let sse = "event: message\ndata: \(mcpEnvelope(text: lanesSnapshotJSON))\n\n"
    let http = StubHTTP { req in
        let url = req.url?.absoluteString ?? ""
        if url.hasSuffix("group_by=model") { return (200, lrModelsJSON) }
        if url.hasSuffix("group_by=key") { return (200, lrKeysJSON) }
        if url == "https://mcp.lunaroute.com/mcp" {
            let body = req.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
            if body.contains("initialize") { return (200, #"{"jsonrpc":"2.0","id":1,"result":{}}"#) }
            return (200, sse)
        }
        return (404, "{}")
    }
    let result = try await LunaRouteProvider().fetchUsage(
        account: lunaRouteAccount(), credential: Credential(accessToken: "lr_test"),
        http: http, now: Date()
    )
    #expect(result.reading.lanes?.planName == "Pro")
}
