import Foundation

public struct ImportedAccount: Equatable, Sendable {
    public var account: Account
    public var credential: Credential

    public init(account: Account, credential: Credential) {
        self.account = account
        self.credential = credential
    }
}

public enum LocalImport {
    public static func importAll(
        claudeBlob: String?, chatGPTBlob: String?, lunaRouteKey: String?
    ) -> [ImportedAccount] {
        var items: [ImportedAccount] = []
        if let claudeBlob, let credential = try? CredentialParser.parse(pasted: claudeBlob, provider: .claude) {
            items.append(ImportedAccount(
                account: Account(provider: .claude, label: "Claude", accountKey: credential.accountID),
                credential: credential
            ))
        }
        if let chatGPTBlob, let credential = try? CredentialParser.parse(pasted: chatGPTBlob, provider: .chatgpt) {
            let email = UsageParsing.chatGPTEmail(Data(chatGPTBlob.utf8))
            items.append(ImportedAccount(
                account: Account(provider: .chatgpt, label: email ?? "ChatGPT", accountKey: credential.accountID),
                credential: credential
            ))
        }
        if let lunaRouteKey, let credential = try? CredentialParser.parse(pasted: lunaRouteKey, provider: .lunaroute) {
            items.append(ImportedAccount(
                account: Account(provider: .lunaroute, label: "LunaRoute"),
                credential: credential
            ))
        }
        return items
    }
}
