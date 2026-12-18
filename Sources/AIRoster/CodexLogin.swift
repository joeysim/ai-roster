import Foundation

enum CodexLoginError: LocalizedError {
    case cliNotFound
    case timedOut
    case failed(String)
    case noAuthFile

    var errorDescription: String? {
        switch self {
        case .cliNotFound:
            "codex CLI not found — install Codex, or paste ~/.codex/auth.json instead"
        case .timedOut:
            "Sign-in timed out — try again"
        case .failed(let message):
            "Codex login failed: \(message)"
        case .noAuthFile:
            "Codex login finished but wrote no auth.json"
        }
    }
}

/// Browser connect for ChatGPT: runs `codex login` against an isolated
/// temporary CODEX_HOME (so an existing local Codex login isn't touched),
/// waits for the user to finish in the browser, and returns the auth.json it
/// wrote. The temp profile is deleted afterwards.
enum CodexLogin {
    static func signIn(timeout: TimeInterval = 300) async throws -> String {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        guard let codexPath = findCodex(home: home) else {
            throw CodexLoginError.cliNotFound
        }
        let codexHome = fileManager.temporaryDirectory
            .appendingPathComponent("airoster-codex-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(
            at: codexHome, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        defer { try? fileManager.removeItem(at: codexHome) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: codexPath)
        process.arguments = ["login"]
        var env = ProcessInfo.processInfo.environment
        env["CODEX_HOME"] = codexHome.path
        env["PATH"] = [
            "\(home.path)/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            env["PATH"] ?? "",
        ].joined(separator: ":")
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        try process.run()
        let finished = await waitForExit(process, timeout: timeout)
        let outputData = pipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(decoding: outputData, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard finished else {
            throw CodexLoginError.timedOut
        }
        guard process.terminationStatus == 0 else {
            let firstLine = output.split(separator: "\n").last.map(String.init) ?? "exit \(process.terminationStatus)"
            throw CodexLoginError.failed(firstLine)
        }
        let authURL = codexHome.appendingPathComponent("auth.json")
        guard let auth = try? String(contentsOf: authURL, encoding: .utf8) else {
            throw CodexLoginError.noAuthFile
        }
        return auth
    }

    private static func findCodex(home: URL) -> String? {
        let candidates = [
            "\(home.path)/.local/bin/codex",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func waitForExit(_ process: Process, timeout: TimeInterval) async -> Bool {
        if !process.isRunning { return true }
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                await withCheckedContinuation { continuation in
                    let once = ResumeOnce(continuation)
                    process.terminationHandler = { _ in once.resume() }
                    if !process.isRunning { once.resume() }
                }
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeout))
                return false
            }
            let finished = await group.next() ?? false
            group.cancelAll()
            if !finished, process.isRunning {
                process.terminate()
            }
            return finished
        }
    }
}

private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private let continuation: CheckedContinuation<Bool, Never>

    init(_ continuation: CheckedContinuation<Bool, Never>) {
        self.continuation = continuation
    }

    func resume() {
        let shouldResume = lock.withLock { () -> Bool in
            if done { return false }
            done = true
            return true
        }
        if shouldResume {
            continuation.resume(returning: true)
        }
    }
}
