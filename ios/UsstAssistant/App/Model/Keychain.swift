import Foundation
import Security

struct KeychainFailure: Error { let status: OSStatus }

/// 只存本机、不进备份、不随 iCloud 同步。
enum Keychain {
    private static let service = "top.nyqking.usst"

    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
    }

    static func read(_ key: String) throws -> Data? {
        var query = query(key), result: CFTypeRef?
        query[kSecReturnData as String] = true
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainFailure(status: status) }
        return data
    }

    static func write(_ key: String, _ data: Data) throws {
        let values: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query(key) as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(query(key).merging(values) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw KeychainFailure(status: status) }
    }

    static func delete(_ key: String) throws {
        let status = SecItemDelete(query(key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainFailure(status: status) }
    }

    /// 钥匙串在卸载后还在。重装后第一次启动要清掉上一次留下的登录。
    static func wipeAfterReinstall() {
        guard !UserDefaults.standard.bool(forKey: "installed") else { return }
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
        UserDefaults.standard.set(true, forKey: "installed")
    }
}

/// 住理登录和未结清用水的凭据。读不出来就抛错，绝不当成“没有订单”。
final class KeychainVault: WalletVault {
    func readSession() -> WhxinnaSession? {
        guard let data = try? Keychain.read("zhuli.session") else { return nil }
        return try? JSONDecoder().decode(WhxinnaSession.self, from: data)
    }
    func writeSession(_ session: WhxinnaSession) throws { try Keychain.write("zhuli.session", try JSONEncoder().encode(session)) }
    func clearSession() { try? Keychain.delete("zhuli.session") }

    func readRecharge(_ owner: String) throws -> RechargeOrder? {
        try Keychain.read("recharge.\(owner)").map { try JSONDecoder().decode(RechargeOrder.self, from: $0) }
    }
    func writeRecharge(_ owner: String, _ order: RechargeOrder?) throws {
        if let order { try Keychain.write("recharge.\(owner)", try JSONEncoder().encode(order)) } else { try Keychain.delete("recharge.\(owner)") }
    }

    func readWater(_ owner: String) throws -> String? {
        do {
            guard let data = try Keychain.read("water.\(owner)") else { return nil }
            guard let text = String(data: data, encoding: .utf8) else { throw WaterStorageFailure(detail: "DATA") }
            return text
        } catch let error as KeychainFailure { throw WaterStorageFailure(detail: "KEYCHAIN\(error.status)") }
    }

    func replaceWater(_ owner: String, expected: String?, next: String?) throws {
        guard try readWater(owner) == expected else { throw WaterStorageFailure(detail: "CHANGED") }
        do {
            if let next { try Keychain.write("water.\(owner)", Data(next.utf8)) } else { try Keychain.delete("water.\(owner)") }
        } catch let error as KeychainFailure { throw WaterStorageFailure(detail: "KEYCHAIN\(error.status)") }
        guard try readWater(owner) == next else { throw WaterStorageFailure(detail: "UNSAVED") }
    }
}
