import Foundation
import Security

/// Sendable so a Keychain read can leave the main thread.
public protocol KeychainServicing: Sendable {
    func save(account: String, value: String) throws
    func retrieve(account: String) throws -> String?
    func delete(account: String) throws
}

public struct KeychainService: KeychainServicing {
    /// Where installed accounts live. Don't change it.
    public static let productionServiceName = "com.claudebar"

    /// Debug builds use a separate service. Sharing one item prompts on every
    /// switch between debug and release, because the ACL follows the signature.
    /// `override` is the Info.plist or env key. The installed app sets neither.
    static func resolveServiceName(isDebug: Bool, override: String?) -> String {
        if isDebug { return "\(productionServiceName).dev" }
        return override ?? productionServiceName
    }

    public static let defaultServiceName: String = {
        #if DEBUG
        let isDebug = true
        #else
        let isDebug = false
        #endif
        return resolveServiceName(
            isDebug: isDebug,
            override: ProcessInfo.processInfo.environment["CLAUDEBAR_KEYCHAIN_SERVICE"]
                ?? Bundle.main.object(forInfoDictionaryKey: "ClaudeBarKeychainService") as? String
        )
    }()

    public let serviceName: String

    public init(serviceName: String = KeychainService.defaultServiceName) {
        self.serviceName = serviceName
    }

    public func save(account: String, value: String) throws {
        guard let data = value.data(using: .utf8) else {
            throw KeychainError.encodingFailed
        }

        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account,
        ]

        // Update, or add. delete+add fails when the ACL blocks the delete.
        let updateStatus = SecItemUpdate(identity as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updateStatus == errSecSuccess { return }
        if updateStatus != errSecItemNotFound {
            throw KeychainError.saveFailed(updateStatus)
        }

        var addQuery = identity
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainError.saveFailed(addStatus)
        }
    }

    public func retrieve(account: String) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw KeychainError.retrieveFailed(status)
        }
        return String(data: data, encoding: .utf8)
    }

    public func delete(account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account,
        ]

        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.deleteFailed(status)
        }
    }
}

public enum KeychainError: Error {
    case encodingFailed
    case saveFailed(OSStatus)
    case retrieveFailed(OSStatus)
    case deleteFailed(OSStatus)
}
