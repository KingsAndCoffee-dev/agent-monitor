import Foundation
import Security

/// Saved sign-in passwords, as Keychain internet passwords. Every query carries
/// the app's own security domain, so no item belonging to another app or browser
/// can be matched, read, changed, or deleted. No UI and no WebKit here.
enum KeychainLogin {
    /// Shown as the item name in Keychain Access.
    static let service = "Agent Monitor"

    private static func query(_ server: String, _ account: String? = nil) -> [CFString: Any] {
        var q: [CFString: Any] = [
            kSecClass: kSecClassInternetPassword,
            kSecAttrServer: server,
            kSecAttrSecurityDomain: service,
            kSecAttrProtocol: kSecAttrProtocolHTTPS,
        ]
        if let account { q[kSecAttrAccount] = account }
        return q
    }

    /// Adds the item, or replaces the password of an existing one.
    static func save(server: String, account: String, password: String) -> OSStatus {
        guard !server.isEmpty, !account.isEmpty, !password.isEmpty else { return errSecParam }
        let data = Data(password.utf8)
        let status = SecItemUpdate(query(server, account) as CFDictionary, [kSecValueData: data] as CFDictionary)
        guard status == errSecItemNotFound else { return status }
        var item = query(server, account)
        item[kSecValueData] = data
        item[kSecAttrLabel] = "\(service) (\(server))"
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlocked
        return SecItemAdd(item as CFDictionary, nil)
    }

    /// Saved account names for a server. Reads no passwords.
    static func accounts(server: String) -> [String] {
        guard !server.isEmpty else { return [] }
        var q = query(server)
        q[kSecMatchLimit] = kSecMatchLimitAll
        q[kSecReturnAttributes] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]] else { return [] }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }.sorted()
    }

    static func load(server: String, account: String) -> String? {
        guard !server.isEmpty, !account.isEmpty else { return nil }
        var q = query(server, account)
        q[kSecMatchLimit] = kSecMatchLimitOne
        q[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func delete(server: String, account: String) -> OSStatus {
        // An empty value must never widen the delete to other items.
        guard !server.isEmpty, !account.isEmpty else { return errSecParam }
        return SecItemDelete(query(server, account) as CFDictionary)
    }
}
