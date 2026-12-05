import Foundation
import Security

/// Secrets (an upload service's API key or token) live in the Keychain, never in settings files or projects.
/// Nothing here runs until a secret is actually read or written, so it costs nothing at launch.
public enum Keychain {
    private static let service = "app.capturedeck.editor"

    public static func read(_ account: String) -> String? {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account,
                                      kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    public static func write(_ value: String, account: String) -> Bool {
        delete(account)
        let attributes: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account,
                                           kSecValueData: Data(value.utf8)]
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    public static func delete(_ account: String) {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
        SecItemDelete(query as CFDictionary)
    }
}
