import Foundation

public final class AccountStore {
    private let fileURL: URL
    public private(set) var accounts: [Account]

    public init(fileURL: URL) {
        self.fileURL = fileURL
        let data = try? Data(contentsOf: fileURL)
        self.accounts = data.flatMap { try? JSONDecoder().decode([Account].self, from: $0) } ?? []
    }

    public convenience init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AIUsage", isDirectory: true)
        self.init(fileURL: dir.appendingPathComponent("accounts.json"))
    }

    public func save(_ accounts: [Account]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try JSONEncoder().encode(accounts).write(to: fileURL, options: .atomic)
        self.accounts = accounts
    }
}
