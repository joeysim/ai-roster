import Foundation
import Testing
@testable import AIRosterCore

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


@Test func appSupportMigratesLegacyDirectory() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("aisupport-\(UUID().uuidString)")
    let legacy = base.appendingPathComponent("AIUsage")
    try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }
    try Data("{}".utf8).write(to: legacy.appendingPathComponent("accounts.json"))

    let dir = AppSupport.directory(base: base)

    #expect(dir.lastPathComponent == "AI Roster")
    #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("accounts.json").path))
    #expect(!FileManager.default.fileExists(atPath: legacy.path))
}

@Test func appSupportKeepsExistingCurrentDirectory() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("aisupport-\(UUID().uuidString)")
    let current = base.appendingPathComponent("AI Roster")
    let legacy = base.appendingPathComponent("AIUsage")
    try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }
    try Data("new".utf8).write(to: current.appendingPathComponent("marker"))
    try Data("old".utf8).write(to: legacy.appendingPathComponent("marker"))

    let dir = AppSupport.directory(base: base)

    #expect(dir.lastPathComponent == "AI Roster")
    #expect(try String(contentsOf: current.appendingPathComponent("marker"), encoding: .utf8) == "new")
    #expect(FileManager.default.fileExists(atPath: legacy.path))
}


@Test func legacyKeychainServiceVaultMigrates() throws {
    let newItems = InMemoryKeychainItems()
    let legacyItems = InMemoryKeychainItems()
    let id = UUID()
    let credential = Credential(sessionKey: "sk-ant-sid01-old", orgID: "org-1")
    legacyItems.set(encodedVault([id.uuidString: credential]), account: KeychainCredentialStore.vaultAccount)
    let store = KeychainCredentialStore(items: newItems, legacy: legacyItems)

    #expect(try store.load(id) == credential)
    let migrated = try JSONDecoder().decode([String: Credential].self, from: #require(newItems.data(account: KeychainCredentialStore.vaultAccount)))
    #expect(migrated[id.uuidString] == credential)
    #expect(legacyItems.data(account: KeychainCredentialStore.vaultAccount) == nil)
}

@Test func legacyKeychainServicePerAccountItemMigrates() throws {
    let newItems = InMemoryKeychainItems()
    let legacyItems = InMemoryKeychainItems()
    let id = UUID()
    let credential = Credential(accessToken: "at-old")
    legacyItems.set(encodedCredential(credential), account: id.uuidString)
    let store = KeychainCredentialStore(items: newItems, legacy: legacyItems)

    #expect(try store.load(id) == credential)
    #expect(legacyItems.data(account: id.uuidString) == nil)
    let migrated = try JSONDecoder().decode([String: Credential].self, from: #require(newItems.data(account: KeychainCredentialStore.vaultAccount)))
    #expect(migrated[id.uuidString] == credential)
}
