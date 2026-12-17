import Foundation

public enum CredentialParser {
    public static func parse(pasted: String, provider: Provider) throws -> Credential {
        let text = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        switch provider {
        case .claude: return try parseClaude(text)
        case .chatgpt: return try parseChatGPT(text)
        case .lunaroute: return try parseLunaRoute(text)
        }
    }

    public static func jwtEmail(_ jwt: String) -> String? {
        let parts = jwt.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var b64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let email = obj["email"] as? String
        else { return nil }
        return email
    }

    private static func parseClaude(_ text: String) throws -> Credential {
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw ProviderError.badCredential("expected Claude credential JSON") }
        let obj = (root["claudeAiOauth"] as? [String: Any]) ?? root
        guard let access = obj["accessToken"] as? String, !access.isEmpty else {
            throw ProviderError.badCredential("missing accessToken")
        }
        let expiresAt = (obj["expiresAt"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
        return Credential(
            accessToken: access,
            refreshToken: obj["refreshToken"] as? String,
            expiresAt: expiresAt,
            accountID: obj["accountUuid"] as? String
        )
    }

    private static func parseChatGPT(_ text: String) throws -> Credential {
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = root["tokens"] as? [String: Any],
              let access = tokens["access_token"] as? String, !access.isEmpty
        else { throw ProviderError.badCredential("expected Codex auth.json with tokens.access_token") }
        return Credential(
            accessToken: access,
            refreshToken: tokens["refresh_token"] as? String,
            expiresAt: nil,
            accountID: tokens["account_id"] as? String
        )
    }

    private static func parseLunaRoute(_ text: String) throws -> Credential {
        guard text.hasPrefix("lr_"), text.count > 3 else {
            throw ProviderError.badCredential("expected an lr_ key")
        }
        return Credential(accessToken: text)
    }
}

public enum UsageParsing {
    public static func parseClaude(_ data: Data) throws -> ProviderReading {
        struct Window: Decodable {
            var utilization: Double?
            var resets_at: String?
        }
        struct Response: Decodable {
            var five_hour: Window?
            var seven_day: Window?
            var seven_day_opus: Window?
            var seven_day_sonnet: Window?
        }
        let response: Response
        do { response = try JSONDecoder().decode(Response.self, from: data) }
        catch { throw ProviderError.decoding("claude usage") }

        let entries: [(String, Window?)] = [
            ("5-hour", response.five_hour),
            ("7-day", response.seven_day),
            ("7-day Opus", response.seven_day_opus),
            ("7-day Sonnet", response.seven_day_sonnet),
        ]
        let windows = entries.compactMap { name, window -> UsageWindow? in
            guard let window else { return nil }
            return UsageWindow(
                name: name,
                usedPercent: min(100, max(0, window.utilization ?? 0)),
                resetsAt: parseISO8601(window.resets_at)
            )
        }
        return ProviderReading(windows: windows)
    }

    public static func parseChatGPT(_ data: Data) throws -> ProviderReading {
        struct Window: Decodable {
            var used_percent: Double?
            var limit_window_seconds: Int?
            var reset_at: Int?
        }
        struct RateLimit: Decodable {
            var primary_window: Window?
            var secondary_window: Window?
        }
        struct Response: Decodable {
            var rate_limit: RateLimit?
        }
        let response: Response
        do { response = try JSONDecoder().decode(Response.self, from: data) }
        catch { throw ProviderError.decoding("chatgpt usage") }

        let entries: [(Window?)] = [response.rate_limit?.primary_window, response.rate_limit?.secondary_window]
        let windows = entries.compactMap { window -> UsageWindow? in
            guard let window else { return nil }
            return UsageWindow(
                name: Format.windowName(seconds: window.limit_window_seconds ?? 0),
                usedPercent: min(100, max(0, window.used_percent ?? 0)),
                resetsAt: window.reset_at.map { Date(timeIntervalSince1970: TimeInterval($0)) }
             )
        }
        return ProviderReading(windows: windows)
    }

    public static func chatGPTEmail(_ data: Data) -> String? {
        struct Tokens: Decodable { var id_token: String? }
        struct Response: Decodable { var email: String?; var tokens: Tokens? }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        if let email = response.email { return email }
        return response.tokens?.id_token.flatMap(CredentialParser.jwtEmail)
    }

    public static func parseLunaRoute(modelData: Data, keyData: Data) throws -> ProviderReading {
        struct Group: Decodable {
            var key: String?
            var requests: Int?
            var total_tokens: Int?
        }
        struct Payload: Decodable { var groups: [Group] }
        struct Response: Decodable { var data: Payload }

        let models: Response
        let keys: Response
        do {
            models = try JSONDecoder().decode(Response.self, from: modelData)
            keys = try JSONDecoder().decode(Response.self, from: keyData)
        } catch { throw ProviderError.decoding("lunaroute usage") }

        let statGroups = models.data.groups
            .map { StatGroup(name: $0.key ?? "unknown", requests: $0.requests ?? 0, totalTokens: $0.total_tokens ?? 0) }
            .sorted { $0.totalTokens > $1.totalTokens }
        let totalRequests = keys.data.groups.reduce(0) { $0 + ($1.requests ?? 0) }
        let totalTokens = keys.data.groups.reduce(0) { $0 + ($1.total_tokens ?? 0) }
        return ProviderReading(
            windows: [],
            statGroups: statGroups,
            totalRequests: totalRequests,
            totalTokens: totalTokens
        )
    }

    public static func parseLunaRouteLanes(_ data: Data) -> LunaRouteLanes? {
        struct Plan: Decodable {
            var name: String
            var interactiveLanes: Int?
            var backgroundLanes: Int?
        }
        struct Totals: Decodable {
            var requests: Double?
            var rejected: Double?
            var queuedMs: Double?
        }
        struct Action: Decodable { var message: String? }
        struct Snapshot: Decodable {
            var plan: Plan
            var totals: Totals?
            var status: String?
            var suggestedAction: Action?
        }
        guard let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { return nil }
        return LunaRouteLanes(
            planName: snapshot.plan.name,
            interactiveLanes: snapshot.plan.interactiveLanes,
            backgroundLanes: snapshot.plan.backgroundLanes,
            requests: Int(snapshot.totals?.requests ?? 0),
            rejected: Int(snapshot.totals?.rejected ?? 0),
            queuedMs: snapshot.totals?.queuedMs ?? 0,
            status: snapshot.status ?? "unknown",
            actionMessage: snapshot.suggestedAction?.message
        )
    }

    private static func parseISO8601(_ string: String?) -> Date? {
        guard let string else { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: string) { return date }
        return ISO8601DateFormatter().date(from: string)
    }
}
