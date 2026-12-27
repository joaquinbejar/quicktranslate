import Foundation
import Security

/// Errors that can occur during Keychain operations.
enum KeychainError: Error, LocalizedError {
    /// Failed to save the API key to the Keychain.
    case saveFailed(OSStatus)
    /// Failed to retrieve the API key from the Keychain.
    case retrieveFailed(OSStatus)
    /// Failed to delete the API key from the Keychain.
    case deleteFailed(OSStatus)
    /// The key was written, but this build of the app is not allowed to read it.
    case notReadable
    /// The Keychain returned data in an unexpected format.
    case unexpectedData

    var errorDescription: String? {
        switch self {
        case .saveFailed(let status):
            return "Keychain save failed with status \(status)"
        case .retrieveFailed(let status):
            return "Keychain retrieve failed with status \(status)"
        case .deleteFailed(let status):
            return "Keychain delete failed with status \(status)"
        case .notReadable:
            return "Another version of QuickTranslate owns this key. Delete it in Keychain Access and save it again."
        case .unexpectedData:
            return "Keychain returned unexpected data"
        }
    }
}

/// Secure storage for a provider's API key using macOS Keychain Services.
final class KeychainVault: Sendable {
    /// The Keychain service identifier used for storing the API key.
    let serviceIdentifier: String

    /// Creates a new KeychainVault.
    ///
    /// - Parameter serviceIdentifier: The Keychain service identifier. Defaults to
    ///   `"com.quicktranslate.api-key"`.
    init(serviceIdentifier: String = "com.quicktranslate.api-key") {
        self.serviceIdentifier = serviceIdentifier
    }

    /// Saves an API key to the Keychain.
    ///
    /// If a key already exists for this service, it is updated.
    ///
    /// - Parameter apiKey: The API key string to store.
    /// - Throws: `KeychainError.saveFailed` if the operation fails.
    func save(apiKey: String) throws {
        guard let data = apiKey.data(using: .utf8) else {
            throw KeychainError.unexpectedData
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceIdentifier,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked,
        ]

        // Update in place, so a failure never loses the key already stored.
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(attributes) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw KeychainError.saveFailed(status)
        }

        // Updating an item created by a differently signed build can succeed without
        // giving this one access to it, so confirm the key can be used.
        guard (try? retrieve()) == apiKey else {
            throw KeychainError.notReadable
        }
    }

    /// Retrieves the stored API key from the Keychain.
    ///
    /// - Returns: The API key string, or `nil` if no key is stored.
    /// - Throws: `KeychainError.retrieveFailed` or `KeychainError.unexpectedData`.
    func retrieve() throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceIdentifier,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        if status == errSecItemNotFound {
            return nil
        }

        guard status == errSecSuccess else {
            throw KeychainError.retrieveFailed(status)
        }

        guard let data = result as? Data, let string = String(data: data, encoding: .utf8) else {
            throw KeychainError.unexpectedData
        }

        return string
    }

    /// Copies a key stored under an older service identifier, if this vault has none.
    ///
    /// - Parameter legacyIdentifier: The service identifier used by earlier versions.
    func adoptKey(from legacyIdentifier: String) throws {
        guard try retrieve() == nil,
              let key = try KeychainVault(serviceIdentifier: legacyIdentifier).retrieve()
        else { return }
        try save(apiKey: key)
    }

    /// Deletes the stored API key from the Keychain.
    ///
    /// - Throws: `KeychainError.deleteFailed` if the operation fails.
    func delete() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceIdentifier,
        ]

        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.deleteFailed(status)
        }
    }
}
