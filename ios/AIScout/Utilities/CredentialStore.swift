import Foundation
import Security

/// API credentials the user types in Settings (SPEC §9: keys are never in
/// source code or Git). Stored in the iOS Keychain, this device only.
enum CredentialKey: String, CaseIterable {
    case openAIKey = "openai.apiKey"
    case ebayClientID = "ebay.clientID"
    case ebayClientSecret = "ebay.clientSecret"
    case brickLinkConsumerKey = "bricklink.consumerKey"
    case brickLinkConsumerSecret = "bricklink.consumerSecret"
    case brickLinkToken = "bricklink.token"
    case brickLinkTokenSecret = "bricklink.tokenSecret"
}

/// Abstraction so services can be tested with an in-memory store.
protocol CredentialProviding: AnyObject {
    func value(for key: CredentialKey) -> String?
}

/// Keychain-backed credential store (`kSecClassGenericPassword`,
/// `AfterFirstUnlockThisDeviceOnly` so background scanning can read it and
/// it never syncs to iCloud or other devices).
final class CredentialStore: CredentialProviding {
    private let service = "com.personal.aiscout.credentials"

    func value(for key: CredentialKey) -> String? {
        var query = baseQuery(key)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let text = String(data: data, encoding: .utf8),
              !text.isEmpty else { return nil }
        return text
    }

    /// Saves (or deletes, for an empty value) one credential.
    func set(_ value: String, for key: CredentialKey) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        SecItemDelete(baseQuery(key) as CFDictionary)
        guard !trimmed.isEmpty else { return }
        var item = baseQuery(key)
        item[kSecValueData] = Data(trimmed.utf8)
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    func has(_ key: CredentialKey) -> Bool { value(for: key) != nil }

    private func baseQuery(_ key: CredentialKey) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword,
         kSecAttrService: service,
         kSecAttrAccount: key.rawValue]
    }
}

/// In-memory store for tests and previews.
final class InMemoryCredentials: CredentialProviding {
    var values: [CredentialKey: String]

    init(_ values: [CredentialKey: String] = [:]) {
        self.values = values
    }

    func value(for key: CredentialKey) -> String? { values[key] }
}
