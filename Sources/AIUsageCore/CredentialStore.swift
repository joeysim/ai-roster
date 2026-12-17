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

public struct KeychainCredentialStore: CredentialStore {
    static let service = "com.joeysimhon.aiusage"

    public init() {}

    public func load(_ id: UUID) throws -> Credential? {
        var query = baseQuery(id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            throw KeychainError(status: status)
        }
        return try JSONDecoder().decode(Credential.self, from: data)
    }

    public func save(_ credential: Credential, _ id: UUID) throws {
        let data = try JSONEncoder().encode(credential)
        let query = baseQuery(id)
        let update = [kSecValueData as String: data] as CFDictionary
        let status = SecItemUpdate(query as CFDictionary, update)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
        } else if status != errSecSuccess {
            throw KeychainError(status: status)
        }
    }

    public func delete(_ id: UUID) throws {
        let status = SecItemDelete(baseQuery(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }

    private func baseQuery(_ id: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: id.uuidString,
        ]
    }
}
