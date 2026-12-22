import Foundation
import Security

/// API kalitlar faqat shu telefonning Keychain'ida saqlanadi.
enum KeychainStore {
    enum Key: String {
        case gemini = "kozoynak.gemini"
        case claude = "kozoynak.claude"
    }

    private static func base(_ key: Key) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: key.rawValue,
            kSecAttrAccount as String: "apiKey",
        ]
    }

    static func load(_ key: Key) -> String {
        var query = base(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    @discardableResult
    static func save(_ value: String, for key: Key) -> Bool {
        SecItemDelete(base(key) as CFDictionary)
        guard !value.isEmpty else { return true }
        var query = base(key)
        query[kSecValueData as String] = Data(value.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }
}
