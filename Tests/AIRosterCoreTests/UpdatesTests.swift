import Foundation
import Testing
@testable import AIRosterCore

private let releaseJSON = """
{"tag_name":"v0.3.0","html_url":"https://github.com/joeysim/ai-roster/releases/tag/v0.3.0","body":"Notes",
 "assets":[
   {"name":"checksums.txt","browser_download_url":"https://github.com/joeysim/ai-roster/releases/download/v0.3.0/checksums.txt"},
   {"name":"AI.Roster-0.3.0.zip","browser_download_url":"https://github.com/joeysim/ai-roster/releases/download/v0.3.0/AI.Roster-0.3.0.zip"}
 ]}
"""

@Test func semanticVersionParsesAndCompares() {
    #expect(SemanticVersion(string: "v0.2.1") == SemanticVersion(major: 0, minor: 2, patch: 1))
    #expect(SemanticVersion(string: "1.2") == SemanticVersion(major: 1, minor: 2, patch: 0))
    #expect(SemanticVersion(string: "0.3.0-beta.1") == SemanticVersion(major: 0, minor: 3, patch: 0))
    #expect(SemanticVersion(string: "nope") == nil)
    #expect(SemanticVersion(string: "1.x.2") == nil)
    #expect(SemanticVersion(string: "0.10.0")! > SemanticVersion(string: "0.9.9")!)
    #expect(SemanticVersion(string: "1.9.0")! > SemanticVersion(string: "0.99.99")!)
    #expect(!(SemanticVersion(string: "0.2.1")! > SemanticVersion(string: "0.2.1")!))
}

@Test func latestReleasePicksZipAsset() async throws {
    let http = StubHTTP { req in
        #expect(req.url?.absoluteString.hasPrefix("https://api.github.com/repos/joeysim/ai-roster/releases/latest?nonce=") == true)
        #expect(req.cachePolicy == .reloadIgnoringLocalCacheData)
        return (200, releaseJSON)
    }
    let release = try await UpdateChecker(http: http).latestRelease()
    #expect(release.version == SemanticVersion(major: 0, minor: 3, patch: 0))
    #expect(release.tagName == "v0.3.0")
    #expect(release.zipURL.absoluteString == "https://github.com/joeysim/ai-roster/releases/download/v0.3.0/AI.Roster-0.3.0.zip")
    #expect(release.notes == "Notes")
    #expect(http.requests.first?.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
}

@Test func updateAvailableComparesCurrentVersion() async throws {
    let http = StubHTTP { _ in (200, releaseJSON) }
    let checker = UpdateChecker(http: http)
    #expect(try await checker.updateAvailable(currentVersion: "0.2.1")?.tagName == "v0.3.0")
    #expect(try await checker.updateAvailable(currentVersion: "0.3.0") == nil)
    #expect(try await checker.updateAvailable(currentVersion: "0.4.0") == nil)
    #expect(try await checker.updateAvailable(currentVersion: "0.0.0")?.tagName == "v0.3.0")
}

@Test func updateErrorsSurface() async {
    let notFound = StubHTTP { _ in (404, "{}") }
    await #expect(throws: UpdateError.badResponse(404)) {
        _ = try await UpdateChecker(http: notFound).latestRelease()
    }
    let noZip = StubHTTP { _ in (200, #"{"tag_name":"v1.0.0","assets":[]}"#) }
    await #expect(throws: UpdateError.noZipAsset) {
        _ = try await UpdateChecker(http: noZip).latestRelease()
    }
    let bad = StubHTTP { _ in (200, #"{"assets":[]}"#) }
    await #expect(throws: UpdateError.invalidRelease) {
        _ = try await UpdateChecker(http: bad).latestRelease()
    }
}
