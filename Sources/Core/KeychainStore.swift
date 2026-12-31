import Foundation
import Security

public enum SecretKey: String, CaseIterable, Sendable {
    case googleClientID = "google_client_id"
    case googleClientSecret = "google_client_secret"
    case googleAccessToken = "google_access_token"
    case googleRefreshToken = "google_refresh_token"
    case googleTokenExpiry = "google_token_expiry"
    case icsFeedURL = "ics_feed_url"
}

public protocol SecretStoring: Sendable {
    func get(_ key: SecretKey) -> String?
    func set(_ value: String, for key: SecretKey) throws
    func delete(_ key: SecretKey)
    func deleteAll()
}

public enum KeychainError: Error, LocalizedError, Sendable {
    case unexpectedStatus(OSStatus)
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return "Keychain error (\(status)): \(message)"
            }
            return "Keychain error (\(status))"
        case .encodingFailed:
            return "Unable to encode secret value as UTF-8."
        }
    }
}

public final class KeychainStore: SecretStoring {
    public let service: String

    public init(service: String = "com.hidbug.app") {
        self.service = service
    }

    public func get(_ key: SecretKey) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public func set(_ value: String, for key: SecretKey) throws {
        guard let data = value.data(using: .utf8) else {
            throw KeychainError.encodingFailed
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue
        ]

        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus != errSecItemNotFound {
            // Try clean delete & re-add if ACL or attribute mismatch occurred
            SecItemDelete(query as CFDictionary)
        }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainError.unexpectedStatus(addStatus)
        }
    }

    public func delete(_ key: SecretKey) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue
        ]
        SecItemDelete(query as CFDictionary)
    }

    public func deleteAll() {
        for key in SecretKey.allCases {
            delete(key)
        }
    }
}

/// Thread-safe in-memory secret store intended for unit tests.
public final class InMemorySecretStore: SecretStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [SecretKey: String] = [:]

    public init() {}

    public func get(_ key: SecretKey) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage[key]
    }

    public func set(_ value: String, for key: SecretKey) throws {
        lock.lock()
        defer { lock.unlock() }
        storage[key] = value
    }

    public func delete(_ key: SecretKey) {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: key)
    }

    public func deleteAll() {
        lock.lock()
        defer { lock.unlock() }
        storage.removeAll()
    }
}
