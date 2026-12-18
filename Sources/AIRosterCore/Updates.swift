import Foundation

/// Semantic version (major.minor.patch). Accepts "v0.2.1" or "0.2.1";
/// a pre-release suffix ("-beta.1") is ignored for ordering.
public struct SemanticVersion: Equatable, Comparable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public init?(string: String) {
        var text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        let core = text.split(separator: "-", maxSplits: 1).first.map(String.init) ?? text
        let parts = core.split(separator: ".").map { Int($0) }
        guard parts.count == 2 || parts.count == 3, parts.allSatisfy({ $0 != nil }) else { return nil }
        self.major = parts[0]!
        self.minor = parts[1]!
        self.patch = parts.count == 3 ? parts[2]! : 0
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

public struct ReleaseInfo: Equatable, Sendable {
    public var version: SemanticVersion
    public var tagName: String
    public var zipURL: URL
    public var htmlURL: URL?
    public var notes: String?

    public init(
        version: SemanticVersion, tagName: String, zipURL: URL,
        htmlURL: URL? = nil, notes: String? = nil
    ) {
        self.version = version
        self.tagName = tagName
        self.zipURL = zipURL
        self.htmlURL = htmlURL
        self.notes = notes
    }
}

public enum UpdateError: Error, Equatable, LocalizedError {
    case badResponse(Int)
    case invalidRelease
    case noZipAsset

    public var errorDescription: String? {
        switch self {
        case .badResponse(let code): "Update check failed (HTTP \(code))"
        case .invalidRelease: "Couldn't read the latest release info"
        case .noZipAsset: "The latest release has no zip download"
        }
    }
}

/// Reads the latest GitHub release for the app repository.
public struct UpdateChecker: Sendable {
    public let http: any HTTPClient
    public let repository: String

    public init(http: any HTTPClient, repository: String = "joeysim/ai-roster") {
        self.http = http
        self.repository = repository
    }

    public func latestRelease() async throws -> ReleaseInfo {
        // GitHub answers with `cache-control: public, max-age=60, s-maxage=60`.
        // Skip the local cache AND add a nonce so the shared edge cache can't
        // hide a release published moments ago.
        let nonce = Int(Date().timeIntervalSince1970)
        let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest?nonce=\(nonce)")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("AI Roster", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await http.send(request)
        guard response.statusCode == 200 else { throw UpdateError.badResponse(response.statusCode) }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = root["tag_name"] as? String,
              let version = SemanticVersion(string: tag)
        else { throw UpdateError.invalidRelease }
        let assets = root["assets"] as? [[String: Any]] ?? []
        guard let zipAsset = assets.first(where: { (($0["name"] as? String) ?? "").hasSuffix(".zip") }),
              let urlString = zipAsset["browser_download_url"] as? String,
              let zipURL = URL(string: urlString)
        else { throw UpdateError.noZipAsset }
        return ReleaseInfo(
            version: version,
            tagName: tag,
            zipURL: zipURL,
            htmlURL: (root["html_url"] as? String).flatMap(URL.init(string:)),
            notes: root["body"] as? String
        )
    }

    public func updateAvailable(currentVersion: String) async throws -> ReleaseInfo? {
        guard let current = SemanticVersion(string: currentVersion) else { return nil }
        let release = try await latestRelease()
        return release.version > current ? release : nil
    }
}
