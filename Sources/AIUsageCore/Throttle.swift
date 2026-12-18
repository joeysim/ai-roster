import Foundation

/// Persisted per-account throttle state so restarts don't reset the
/// min-interval gate or a rate-limit backoff.
public struct ThrottleState: Codable, Equatable, Sendable {
    public var lastAttempt: [String: Date]
    public var backoffUntil: [String: Date]

    public init(lastAttempt: [String: Date] = [:], backoffUntil: [String: Date] = [:]) {
        self.lastAttempt = lastAttempt
        self.backoffUntil = backoffUntil
    }
}

public protocol ThrottleStore: Sendable {
    func load() -> ThrottleState
    func save(_ state: ThrottleState)
}

public struct NoopThrottleStore: ThrottleStore {
    public init() {}
    public func load() -> ThrottleState { ThrottleState() }
    public func save(_ state: ThrottleState) {}
}

public struct FileThrottleStore: ThrottleStore {
    private let url: URL

    public init(url: URL) {
        self.url = url
    }

    public init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AIUsage", isDirectory: true)
        self.url = dir.appendingPathComponent("throttle.json")
    }

    public func load() -> ThrottleState {
        guard let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(ThrottleState.self, from: data)
        else { return ThrottleState() }
        return state
    }

    public func save(_ state: ThrottleState) {
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
