import AppKit
import AIRosterCore

@MainActor
@Observable
final class UpdateController {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(ReleaseInfo)
        case installing(String)
        case failed(String)
    }

    private(set) var state: State = .idle
    let currentVersion: String
    private let checker: UpdateChecker

    static let shared = UpdateController()

    init(
        checker: UpdateChecker = UpdateChecker(http: URLSessionClient()),
        currentVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    ) {
        self.checker = checker
        self.currentVersion = currentVersion
    }

    var availableRelease: ReleaseInfo? {
        if case .available(let release) = state { return release }
        return nil
    }

    var isBusy: Bool {
        switch state {
        case .checking, .installing: true
        default: false
        }
    }

    var statusText: String {
        switch state {
        case .idle: "Version \(currentVersion)"
        case .checking: "Checking…"
        case .upToDate: "Version \(currentVersion) — up to date"
        case .available(let release): "Version \(release.version) is available"
        case .installing(let tag): "Installing \(tag)…"
        case .failed(let message): message
        }
    }

    func checkForUpdates() async {
        guard !isBusy else { return }
        state = .checking
        do {
            if let release = try await checker.updateAvailable(currentVersion: currentVersion) {
                if UserDefaults.standard.bool(forKey: "autoUpdate") {
                    await install(release)
                } else {
                    state = .available(release)
                }
            } else {
                state = .upToDate
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Quiet launch check. Installs automatically when "Update automatically"
    /// is on; otherwise just leaves the update available for the pill/button.
    func checkOnLaunch() async {
        do {
            guard let release = try await checker.updateAvailable(currentVersion: currentVersion) else {
                if currentVersion != "0.0.0" { state = .upToDate }
                return
            }
            if UserDefaults.standard.bool(forKey: "autoUpdate") {
                await install(release)
            } else {
                state = .available(release)
            }
        } catch {
            // Stay quiet on launch; a manual check surfaces the error.
        }
    }

    func installAvailableUpdate() async {
        guard let release = availableRelease else { return }
        await install(release)
    }

    private func install(_ release: ReleaseInfo) async {
        guard !isBusy else { return }
        state = .installing(release.tagName)
        do {
            try await Self.performInstall(release: release, currentVersion: currentVersion)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}

enum UpdateInstallError: LocalizedError {
    case notAppBundle
    case download(Int)
    case unzip(String)
    case missingApp
    case wrongBundle
    case notNewer(String)
    case install(String)

    var errorDescription: String? {
        switch self {
        case .notAppBundle: "Not running from an app bundle — download the release manually."
        case .download(let code): "Update download failed (HTTP \(code))"
        case .unzip(let message): "Couldn't unpack the update: \(message)"
        case .missingApp: "The update zip didn't contain AI Roster.app"
        case .wrongBundle: "The update is for a different app"
        case .notNewer(let version): "The update (\(version)) isn't newer than this build"
        case .install(let message): "Couldn't replace the app: \(message)"
        }
    }
}

extension UpdateController {
    /// Download the release zip, validate it, swap it into place and relaunch.
    nonisolated static func performInstall(release: ReleaseInfo, currentVersion: String) async throws {
        let bundleURL = await MainActor.run { Bundle.main.bundleURL }
        guard bundleURL.pathExtension == "app" else { throw UpdateInstallError.notAppBundle }
        let bundleID = await MainActor.run { Bundle.main.bundleIdentifier ?? "com.joeysimhon.ai-roster" }
        try await Task.detached {
            try installBlocking(
                release: release, currentVersion: currentVersion,
                bundleURL: bundleURL, bundleID: bundleID
            )
        }.value
    }

    nonisolated private static func installBlocking(
        release: ReleaseInfo, currentVersion: String,
        bundleURL: URL, bundleID: String
    ) throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory
            .appendingPathComponent("AIRosterUpdate-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: work) }

        // 1. Download.
        let zipURL = work.appendingPathComponent("update.zip")
        try download(release.zipURL, to: zipURL)

        // 2. Unpack (ditto preserves the bundle's metadata).
        let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
        try fm.createDirectory(at: unpacked, withIntermediateDirectories: true)
        try run("/usr/bin/ditto", ["-x", "-k", zipURL.path, unpacked.path], error: UpdateInstallError.unzip)

        // 3. Validate the staged app: same bundle id, strictly newer version.
        let apps = (try? fm.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil))?
            .filter { $0.pathExtension == "app" } ?? []
        guard let staged = apps.first(where: { $0.lastPathComponent == "AI Roster.app" }) ?? apps.first else {
            throw UpdateInstallError.missingApp
        }
        guard let stagedInfo = NSDictionary(contentsOf: staged.appendingPathComponent("Contents/Info.plist")),
              (stagedInfo["CFBundleIdentifier"] as? String) == bundleID else {
            throw UpdateInstallError.wrongBundle
        }
        let stagedVersion = (stagedInfo["CFBundleShortVersionString"] as? String) ?? ""
        guard let stagedSemver = SemanticVersion(string: stagedVersion),
              let currentSemver = SemanticVersion(string: currentVersion),
              stagedSemver > currentSemver else {
            throw UpdateInstallError.notNewer(stagedVersion)
        }

        // 4. Swap and relaunch.
        let backup = bundleURL.deletingLastPathComponent()
            .appendingPathComponent(bundleURL.lastPathComponent + ".old")
        try? fm.removeItem(at: backup)
        do {
            try fm.moveItem(at: bundleURL, to: backup)
            do {
                try fm.moveItem(at: staged, to: bundleURL)
            } catch {
                try? fm.moveItem(at: backup, to: bundleURL)
                throw error
            }
        } catch {
            throw UpdateInstallError.install(error.localizedDescription)
        }

        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        relaunch.arguments = ["-n", bundleURL.path]
        try? relaunch.run()
        try? fm.removeItem(at: backup)
        DispatchQueue.main.async { exit(0) }
    }

    nonisolated private static func download(_ url: URL, to destination: URL) throws {
        final class Box: @unchecked Sendable {
            var error: Error?
            var status = 0
        }
        let semaphore = DispatchSemaphore(value: 0)
        let box = Box()
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
        let task = URLSession.shared.downloadTask(with: request) { temp, response, error in
            defer { semaphore.signal() }
            if let error {
                box.error = error
                return
            }
            box.status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard box.status == 200, let temp else { return }
            do {
                try FileManager.default.moveItem(at: temp, to: destination)
            } catch {
                box.error = error
            }
        }
        task.resume()
        semaphore.wait()
        if let error = box.error { throw error }
        guard box.status == 200 else { throw UpdateInstallError.download(box.status) }
    }

    nonisolated private static func run(
        _ path: String, _ arguments: [String],
        error: (String) -> UpdateInstallError
    ) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let output = String(
                decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            throw error(output.isEmpty ? "exit \(process.terminationStatus)" : output)
        }
    }
}
