import Foundation

#if canImport(Security)
    import Security
#endif

/// Durable storage for the signed-in user's credentials.
public protocol CredentialStore: Sendable {
    func load() throws(AuthError) -> Credentials?
    func save(_ credentials: Credentials) throws(AuthError)
    func delete() throws(AuthError)
}

#if canImport(Security)
    /// Stores credentials as one generic-password item, readable only on this
    /// device after first unlock and excluded from backups and iCloud Keychain.
    public struct KeychainCredentialStore: CredentialStore {
        private let service: String
        private let account: String

        public init(service: String, account: String = "origin-credentials") {
            self.service = service
            self.account = account
        }

        private var query: [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
            ]
        }

        public func load() throws(AuthError) -> Credentials? {
            var lookup = query
            lookup[kSecReturnData as String] = true
            lookup[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            let status = SecItemCopyMatching(lookup as CFDictionary, &item)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, let data = item as? Data else { throw Self.failure(status) }
            do {
                return try JSONDecoder().decode(Credentials.self, from: data)
            } catch {
                throw .credentialStorage("stored credentials are unreadable")
            }
        }

        public func save(_ credentials: Credentials) throws(AuthError) {
            let data: Data
            do {
                data = try JSONEncoder().encode(credentials)
            } catch {
                throw .credentialStorage("credentials could not be encoded")
            }
            let attributes: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            if updateStatus == errSecSuccess { return }
            guard updateStatus == errSecItemNotFound else { throw Self.failure(updateStatus) }
            let addStatus = SecItemAdd(query.merging(attributes) { $1 } as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw Self.failure(addStatus) }
        }

        public func delete() throws(AuthError) {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw Self.failure(status) }
        }

        private static func failure(_ status: OSStatus) -> AuthError {
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
            return .credentialStorage(message)
        }
    }
#endif
