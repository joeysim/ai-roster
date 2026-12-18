import Foundation
import Testing
@testable import AIUsageCore

final class InMemoryKeychainItems: KeychainItemStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Data] = [:]

    func set(_ data: Data, account: String) { lock.withLock { storage[account] = data } }
    func data(account: String) -> Data? { lock.withLock { storage[account] } }

    func load(account: String) throws -> Data? { lock.withLock { storage[account] } }
    func save(data: Data, account: String) throws { lock.withLock { storage[account] = data } }
    func delete(account: String) throws { lock.withLock { _ = storage.removeValue(forKey: account) } }
}

private func encodedVault(_ dict: [String: Credential]) -> Data {
    try! JSONEncoder().encode(dict)
}

private func encodedCredential(_ credential: Credential) -> Data {
    try! JSONEncoder().encode(credential)
}

@Test func legacyItemsMigrateIntoExistingVault() throws {
    let items = InMemoryKeychainItems()
    let idA = UUID()
    let idB = UUID()
    let a = Credential(accessToken: "at-a")
    let b = Credential(accessToken: "at-b")
    // Vault already exists from a previous partial migration; B is still legacy.
    items.set(encodedVault([idA.uuidString: a]), account: KeychainCredentialStore.vaultAccount)
    items.set(encodedCredential(b), account: idB.uuidString)
    let store = KeychainCredentialStore(items: items)

    #expect(try store.load(idB) == b)
    let vault = try JSONDecoder().decode([String: Credential].self, from: #require(items.data(account: KeychainCredentialStore.vaultAccount)))
    #expect(vault[idA.uuidString] == a)
    #expect(vault[idB.uuidString] == b)
    #expect(items.data(account: idB.uuidString) == nil)
}

@Test func legacyItemsMigrateWhenVaultMissing() throws {
    let items = InMemoryKeychainItems()
    let idA = UUID()
    let idB = UUID()
    let a = Credential(accessToken: "at-a")
    let b = Credential(accessToken: "at-b")
    items.set(encodedCredential(a), account: idA.uuidString)
    items.set(encodedCredential(b), account: idB.uuidString)
    let store = KeychainCredentialStore(items: items)

    #expect(try store.load(idA) == a)
    #expect(try store.load(idB) == b)
    #expect(try store.load(idA) == a)
    #expect(items.data(account: idA.uuidString) == nil)
    #expect(items.data(account: idB.uuidString) == nil)
}

@Test func saveAndDeleteUseSingleVaultItem() throws {
    let items = InMemoryKeychainItems()
    let id = UUID()
    let store = KeychainCredentialStore(items: items)

    try store.save(Credential(accessToken: "at-1"), id)
    #expect(try store.load(id)?.accessToken == "at-1")
    try store.save(Credential(accessToken: "at-2"), id)
    #expect(try store.load(id)?.accessToken == "at-2")
    try store.delete(id)
    #expect(try store.load(id) == nil)
    #expect(items.data(account: id.uuidString) == nil)
}

@Test func corruptedVaultStillFallsBackToLegacy() throws {
    let items = InMemoryKeychainItems()
    let id = UUID()
    let credential = Credential(accessToken: "at-legacy")
    items.set(Data("not json".utf8), account: KeychainCredentialStore.vaultAccount)
    items.set(encodedCredential(credential), account: id.uuidString)
    let store = KeychainCredentialStore(items: items)

    #expect(try store.load(id) == credential)
}
