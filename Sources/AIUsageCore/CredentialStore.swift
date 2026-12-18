import Foundation
import Security

public protocol CredentialStore: Sendable {
    func load(_ id: UUID) throws -> Credential?
    func save(_ credential: Credential, _ id: UUID) throws
    func delete(_ id: UUID) throws
}

public struct KeychainError: Error, Equatable {
    public let status: OSStatus
}

/// Raw keychain item storage (one generic-password item per account name).
protocol KeychainItemStore: Sendable {
    func load(account: String) throws -> Data?
    func save(data: Data, account: String) throws
    func delete(account: String) throws
}

struct SecurityKeychainItemStore: KeychainItemStore {
    static let service = "com.joeysimhon.aiusage"

    private func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
        ]
    }

    func load(account: String) throws -> Data? {
        var query = query(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            throw KeychainError(status: status)
        }
        return data
    }

    func save(data: Data, account: String) throws {
        let base = query(account)
        let update = [kSecValueData as String: data] as CFDictionary
        let status = SecItemUpdate(base as CFDictionary, update)
        if status == errSecItemNotFound {
            var add = base
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
        } else if status != errSecSuccess {
            throw KeychainError(status: status)
        }
    }

    func delete(account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }
}

/// All credentials live in ONE Keychain item (a dictionary of account id ->
/// credential). Keychain access prompts are per item, so a single item means
/// at most one "Always Allow" prompt after a rebuild (ad-hoc builds change
/// their code signature every time) instead of one per account. Legacy
/// per-account items are read and merged into the vault; a vault that exists
/// without an entry never hides a not-yet-migrated legacy item.
public struct KeychainCredentialStore: CredentialStore {
    static let vaultAccount = "vault"
    let items: any KeychainItemStore

    public init() {
        self.items = SecurityKeychainItemStore()
    }

    init(items: any KeychainItemStore) {
        self.items = items
    }

    public func load(_ id: UUID) throws -> Credential? {
        let vault = try vaultContents()
        if let credential = vault[id.uuidString] {
            return credential
        }
        guard let legacyData = try items.load(account: id.uuidString),
              let credential = try? JSONDecoder().decode(Credential.self, from: legacyData)
        else { return nil }
        var updated = vault
        updated[id.uuidString] = credential
        try saveVault(updated)
        try? items.delete(account: id.uuidString)
        return credential
    }

    public func save(_ credential: Credential, _ id: UUID) throws {
        var vault = try vaultContents()
        vault[id.uuidString] = credential
        try saveVault(vault)
        try? items.delete(account: id.uuidString)
    }

    public func delete(_ id: UUID) throws {
        var vault = try vaultContents()
        vault.removeValue(forKey: id.uuidString)
        try saveVault(vault)
        try? items.delete(account: id.uuidString)
    }

    private func vaultContents() throws -> [String: Credential] {
        guard let data = try items.load(account: Self.vaultAccount) else { return [:] }
        return (try? JSONDecoder().decode([String: Credential].self, from: data)) ?? [:]
    }

    private func saveVault(_ vault: [String: Credential]) throws {
        try items.save(data: try JSONEncoder().encode(vault), account: Self.vaultAccount)
    }
}
