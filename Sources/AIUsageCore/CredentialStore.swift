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

/// All credentials live in ONE Keychain item (a dictionary of account id ->
/// credential). Keychain access prompts are per item, so a single item means
/// at most one "Always Allow" prompt after a rebuild (ad-hoc builds change
/// their code signature every time) instead of one per account. Legacy
/// per-account items are read once and migrated into the vault.
public struct KeychainCredentialStore: CredentialStore {
    static let service = "com.joeysimhon.aiusage"
    static let vaultAccount = "vault"

    public init() {}

    public func load(_ id: UUID) throws -> Credential? {
        if let vault = try loadVault() {
            return vault[id.uuidString]
        }
        guard let legacy = try loadItem(account: id.uuidString) else { return nil }
        guard let credential = try? JSONDecoder().decode(Credential.self, from: legacy) else {
            return nil
        }
        var vault: [String: Credential] = [:]
        vault[id.uuidString] = credential
        try saveVault(vault)
        try? deleteItem(account: id.uuidString)
        return credential
    }

    public func save(_ credential: Credential, _ id: UUID) throws {
        var vault = try loadVault() ?? [:]
        vault[id.uuidString] = credential
        try saveVault(vault)
        try? deleteItem(account: id.uuidString)
    }

    public func delete(_ id: UUID) throws {
        var vault = try loadVault() ?? [:]
        vault.removeValue(forKey: id.uuidString)
        try saveVault(vault)
        try? deleteItem(account: id.uuidString)
    }

    // MARK: - Vault

    private func loadVault() throws -> [String: Credential]? {
        guard let data = try loadItem(account: Self.vaultAccount) else { return nil }
        return try? JSONDecoder().decode([String: Credential].self, from: data)
    }

    private func saveVault(_ vault: [String: Credential]) throws {
        let data = try JSONEncoder().encode(vault)
        try saveItem(data: data, account: Self.vaultAccount)
    }

    // MARK: - Keychain primitives

    private func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
        ]
    }

    private func loadItem(account: String) throws -> Data? {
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

    private func saveItem(data: Data, account: String) throws {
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

    private func deleteItem(account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }
}
