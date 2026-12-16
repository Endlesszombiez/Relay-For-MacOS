import Foundation
import Security

@MainActor protocol PairingStore {
    func load() throws -> Data?
    func save(_ data: Data) throws
    func remove() throws
}

struct KeychainPairing: PairingStore {
    var purpose = "galaxy"
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "local.relay") + ".\(purpose).v1",
         kSecAttrAccount as String: purpose == "galaxy" ? "Remembered Galaxy" : "Relay conversation rules",
         kSecAttrSynchronizable as String: false]
    }

    func load() throws -> Data? {
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let result = SecItemCopyMatching(request as CFDictionary, &item)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let data = item as? Data else { throw BridgeError.rejected }
        return data
    }

    func save(_ data: Data) throws {
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let result = SecItemAdd(item as CFDictionary, nil)
        if result == errSecDuplicateItem && purpose == "rules" {
            guard SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecSuccess
            else { throw BridgeError.rejected }
        } else if result != errSecSuccess { throw BridgeError.rejected }
    }

    func remove() throws {
        let result = SecItemDelete(query as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw BridgeError.rejected }
    }
}
