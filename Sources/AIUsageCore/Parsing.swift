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
        let plan = claudePlan(
            tier: obj["rateLimitTier"] as? String,
            subscription: obj["subscriptionType"] as? String
        )
        return Credential(
            accessToken: access,
            refreshToken: obj["refreshToken"] as? String,
            expiresAt: expiresAt,
            accountID: obj["accountUuid"] as? String,
            plan: plan
        )
    }

    private static func claudePlan(tier: String?, subscription: String?) -> String? {
        switch tier?.lowercased() {
        case "default_claude_max_20x": return "Max 20x"
        case "default_claude_max_5x": return "Max 5x"
        default: break
        }
        guard let subscription, !subscription.isEmpty else { return nil }
        return Format.planName(subscription)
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

    public static func chatGPTPlan(_ data: Data) -> String? {
        struct Response: Decodable { var plan_type: String? }
        guard let response = try? JSONDecoder().decode(Response.self, from: data),
              let plan = response.plan_type, !plan.isEmpty else { return nil }
        return Format.planName(plan)
    }

    /// Single-parse `/api/bootstrap` reader: resolves the org id
    /// (`account.lastActiveOrgId`, else `preferredOrgID`, else the first
    /// membership's `organization.uuid`) and the plan for that org
    /// (`plan_display_name`, else `plan_display_label`, else a mapped
    /// `rate_limit_tier`, else `analytics_subscription_plan`).
    public static func claudeBootstrapInfo(
        _ data: Data, preferredOrgID: String? = nil
    ) -> (orgID: String?, plan: String?) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let account = root["account"] as? [String: Any]
        else { return (nil, nil) }
        let organizations = (account["memberships"] as? [[String: Any]] ?? [])
            .compactMap { $0["organization"] as? [String: Any] }

        var orgID: String?
        if let direct = account["lastActiveOrgId"] as? String, !direct.isEmpty {
            orgID = direct
        } else if let preferredOrgID, !preferredOrgID.isEmpty {
            orgID = preferredOrgID
        } else {
            orgID = organizations.first?["uuid"] as? String
        }

        let wantedOrg = preferredOrgID ?? orgID
        let org = organizations.first { ($0["uuid"] as? String) == wantedOrg } ?? organizations.first
        var plan: String?
        if let org {
            if let name = org["plan_display_name"] as? String, !name.isEmpty {
                plan = name
            } else if let label = org["plan_display_label"] as? String, !label.isEmpty {
                plan = label
            } else if let tier = (org["rate_limit_tier"] as? String)?.lowercased() {
                switch tier {
                case "default_claude_max_20x": plan = "Max 20x"
                case "default_claude_max_5x": plan = "Max 5x"
                default: break
                }
            }
            if plan == nil, let analytics = org["analytics_subscription_plan"] as? String, !analytics.isEmpty {
                plan = Format.planName(analytics)
            }
        }
        return (orgID, plan)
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

    /// Parses `GET /v1/capacity` (envelope `{success, data}`). Every field is
    /// optional: null means unknown, never zero, and out-of-contract values
    /// are dropped rather than failing the whole payload.
    public static func parseLunaRouteCapacity(_ data: Data) -> LunaRouteCapacity? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let block = root["data"] as? [String: Any]
        else { return nil }

        func isBool(_ any: Any) -> Bool {
            CFGetTypeID(any as CFTypeRef) == CFBooleanGetTypeID()
        }
        func number(_ any: Any?) -> Double? {
            guard let any, !isBool(any), let n = any as? NSNumber else { return nil }
            return n.doubleValue
        }
        func integer(_ any: Any?) -> Int? {
            guard let value = number(any) else { return nil }
            return Int(value)
        }
        func boolean(_ any: Any?) -> Bool? { any as? Bool }
        func pool(_ any: Any?) -> LunaRoutePool? {
            guard let dict = any as? [String: Any] else { return nil }
            return LunaRoutePool(
                limit: integer(dict["limit"]),
                inUse: integer(dict["in_use"]),
                available: integer(dict["available"]),
                saturated: boolean(dict["saturated"])
            )
        }

        let now = block["now"] as? [String: Any]
        let config = block["config"] as? [String: Any]
        let history = block["history"] as? [String: Any]
        let rollup = history?["last_7d"] as? [String: Any]

        return LunaRouteCapacity(
            plan: config?["plan"] as? String,
            priorityLanes: integer(config?["priority_lanes"]),
            backgroundLanes: integer(config?["background_lanes"]),
            now: now.map { pool($0) } ?? nil,
            backgroundNow: (now?["background"]).flatMap(pool),
            peak7d: integer(rollup?["peak_lanes"]),
            avg7d: number(rollup?["avg_lanes"]),
            p957d: number(rollup?["p95_lanes"]),
            queuedPct7d: number(rollup?["queued_pct"])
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
