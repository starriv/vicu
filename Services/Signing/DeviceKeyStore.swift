import CryptoKit
import Foundation
import OSLog
import Security

/// Abstraction over a P-256 signing private key backed by either Secure Enclave
/// (preferred on physical iOS devices) or a Keychain-stored CryptoKit key
/// (fallback on environments without Secure Enclave, such as iOS Simulator).
protocol DeviceSigningKey: Sendable {
    /// 65-byte uncompressed P-256 point (`0x04 || X || Y`) as required by `VICU-SIG-V1` section 3.4.
    var publicKeyX963: Data { get }

    /// RFC 7638 JWK thumbprint (Base64URL without padding) matching `vicu-server`'s `DeviceKey.ID`.
    var keyID: String { get }

    /// Signs `data` with ECDSA P-256 / SHA-256 and returns the 64-byte raw `r || s` representation.
    func sign(_ data: Data) throws -> Data
}

extension DeviceSigningKey {
    var keyID: String {
        Self.jwkThumbprint(forUncompressedPublicKey: publicKeyX963)
    }

    static func jwkThumbprint(forUncompressedPublicKey x963: Data) -> String {
        guard x963.count == 65, x963.first == 0x04 else {
            return ""
        }
        let x = Data(x963[1..<33]).vicuBase64URLEncodedString()
        let y = Data(x963[33..<65]).vicuBase64URLEncodedString()
        // Members in lexicographic order with no whitespace (RFC 7638 section 3.2).
        let canonicalJWK = #"{"crv":"P-256","kty":"EC","x":"\#(x)","y":"\#(y)"}"#
        let digest = SHA256.hash(data: Data(canonicalJWK.utf8))
        return Data(digest).vicuBase64URLEncodedString()
    }
}

/// A freshly generated device key pair that has not yet been committed to persistent storage.
///
/// Submit `publicKeyX963` in the login request (`device_public_key`), and call `commit()`
/// only after the server accepts the login so a failed sign-in never overwrites an active key.
struct PendingDeviceKey: Sendable {
    let key: any DeviceSigningKey
    private let commitHandler: @Sendable () throws -> Void

    init(
        key: any DeviceSigningKey,
        commit: @escaping @Sendable () throws -> Void
    ) {
        self.key = key
        self.commitHandler = commit
    }

    /// 65-byte uncompressed P-256 public key (`0x04 || X || Y`).
    var publicKeyX963: Data { key.publicKeyX963 }

    /// RFC 7638 JWK thumbprint of the public key.
    var keyID: String { key.keyID }

    /// Persists the newly generated key as the active session device key.
    func commit() throws {
        try commitHandler()
    }
}

/// Manages the lifecycle of the session-bound P-256 device key (`VICU-SIG-V1` section 3).
protocol DeviceKeyStoring: Sendable {
    /// Generates a brand-new P-256 key pair without overwriting any currently stored key.
    func generatePendingKey() throws -> PendingDeviceKey

    /// Returns the currently committed signing key, or `nil` when signed out.
    func loadSigningKey() throws -> (any DeviceSigningKey)?

    /// Immediately deletes the stored device key (on logout or session revocation).
    func clear() throws
}

enum DeviceKeyError: LocalizedError, Equatable, Sendable {
    case accessControlUnavailable(String?)
    case invalidStoredKey
    case keychainFailure(OSStatus)
    case missingSigningKey

    var errorDescription: String? {
        switch self {
        case .accessControlUnavailable(let message):
            message ?? "Unable to create Secure Enclave access control."
        case .invalidStoredKey:
            "Stored device signing key is corrupted or unreadable."
        case .keychainFailure(let status):
            "Keychain operation for device key failed with status \(status)."
        case .missingSigningKey:
            "No active device signing key is available."
        }
    }
}

// MARK: - Concrete Key Implementations

struct SecureEnclaveDeviceSigningKey: DeviceSigningKey {
    private let privateKey: SecureEnclave.P256.Signing.PrivateKey

    init(privateKey: SecureEnclave.P256.Signing.PrivateKey) {
        self.privateKey = privateKey
    }

    init(dataRepresentation: Data) throws {
        self.privateKey = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: dataRepresentation)
    }

    var dataRepresentation: Data {
        privateKey.dataRepresentation
    }

    var publicKeyX963: Data {
        privateKey.publicKey.x963Representation
    }

    func sign(_ data: Data) throws -> Data {
        try privateKey.signature(for: data).rawRepresentation
    }
}

struct SoftwareDeviceSigningKey: DeviceSigningKey {
    private let privateKey: P256.Signing.PrivateKey

    init(privateKey: P256.Signing.PrivateKey = P256.Signing.PrivateKey()) {
        self.privateKey = privateKey
    }

    init(rawRepresentation: Data) throws {
        self.privateKey = try P256.Signing.PrivateKey(rawRepresentation: rawRepresentation)
    }

    var rawRepresentation: Data {
        privateKey.rawRepresentation
    }

    var publicKeyX963: Data {
        privateKey.publicKey.x963Representation
    }

    func sign(_ data: Data) throws -> Data {
        try privateKey.signature(for: data).rawRepresentation
    }
}

// MARK: - Keychain / Secure Enclave Store

/// Production device key store following `VICU-SIG-V1` section 3.2:
/// - Prefers `SecureEnclave.P256.Signing.PrivateKey`, persisting its opaque hardware-bound
///   `dataRepresentation` in Keychain.
/// - Falls back to a Keychain-stored `P256.Signing.PrivateKey` only when Secure Enclave is
///   unavailable (such as iOS Simulator).
final class KeychainDeviceKeyStore: DeviceKeyStoring, @unchecked Sendable {
    private struct StoredEnvelope: Codable {
        enum Kind: String, Codable {
            case secureEnclave
            case softwareKeychain
        }

        let kind: Kind
        let representation: Data
    }

    private static let logger = Logger(subsystem: "com.starriv.vicu", category: "DeviceKeyStore")

    private let service: String
    private let account: String
    private let preferSecureEnclave: Bool

    init(
        service: String = "com.starriv.vicu.signing",
        account: String = "device-signing-key-v1",
        preferSecureEnclave: Bool = true
    ) {
        self.service = service
        self.account = account
        self.preferSecureEnclave = preferSecureEnclave
    }

    func generatePendingKey() throws -> PendingDeviceKey {
        if preferSecureEnclave, SecureEnclave.isAvailable {
            let accessControl = try makeSecureEnclaveAccessControl()
            let privateKey = try SecureEnclave.P256.Signing.PrivateKey(
                compactRepresentable: false,
                accessControl: accessControl
            )
            let signingKey = SecureEnclaveDeviceSigningKey(privateKey: privateKey)
            let envelope = StoredEnvelope(
                kind: .secureEnclave,
                representation: signingKey.dataRepresentation
            )
            return PendingDeviceKey(key: signingKey) { [self] in
                try self.saveEnvelope(envelope)
            }
        }

        let signingKey = SoftwareDeviceSigningKey()
        let envelope = StoredEnvelope(
            kind: .softwareKeychain,
            representation: signingKey.rawRepresentation
        )
        return PendingDeviceKey(key: signingKey) { [self] in
            try self.saveEnvelope(envelope)
        }
    }

    func loadSigningKey() throws -> (any DeviceSigningKey)? {
        guard let data = try loadRawData() else {
            return nil
        }

        let envelope: StoredEnvelope
        do {
            envelope = try JSONDecoder().decode(StoredEnvelope.self, from: data)
        } catch {
            throw DeviceKeyError.invalidStoredKey
        }

        switch envelope.kind {
        case .secureEnclave:
            do {
                return try SecureEnclaveDeviceSigningKey(dataRepresentation: envelope.representation)
            } catch {
                Self.logger.error("Failed to reconstruct Secure Enclave signing key: \(error.localizedDescription, privacy: .public)")
                throw DeviceKeyError.invalidStoredKey
            }
        case .softwareKeychain:
            do {
                return try SoftwareDeviceSigningKey(rawRepresentation: envelope.representation)
            } catch {
                Self.logger.error("Failed to reconstruct Keychain signing key: \(error.localizedDescription, privacy: .public)")
                throw DeviceKeyError.invalidStoredKey
            }
        }
    }

    func clear() throws {
        let query = baseQuery()
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DeviceKeyError.keychainFailure(status)
        }
    }

    private func saveEnvelope(_ envelope: StoredEnvelope) throws {
        let data = try JSONEncoder().encode(envelope)
        let query = baseQuery()
        var updateAttributes = protectionAttributes()
        updateAttributes[kSecValueData as String] = data

        let updateStatus = SecItemUpdate(query as CFDictionary, updateAttributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        guard updateStatus == errSecItemNotFound else {
            throw DeviceKeyError.keychainFailure(updateStatus)
        }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery.merge(protectionAttributes()) { _, new in new }

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        if addStatus == errSecDuplicateItem {
            let retryStatus = SecItemUpdate(query as CFDictionary, updateAttributes as CFDictionary)
            guard retryStatus == errSecSuccess else {
                throw DeviceKeyError.keychainFailure(retryStatus)
            }
            return
        }

        guard addStatus == errSecSuccess else {
            throw DeviceKeyError.keychainFailure(addStatus)
        }
    }

    private func loadRawData() throws -> Data? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw DeviceKeyError.keychainFailure(status)
        }
        guard let data = result as? Data else {
            throw DeviceKeyError.invalidStoredKey
        }
        return data
    }

    private func makeSecureEnclaveAccessControl() throws -> SecAccessControl {
        var error: Unmanaged<CFError>?
        guard let accessControl = SecAccessControlCreateWithFlags(
            nil,
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            .privateKeyUsage,
            &error
        ) else {
            throw DeviceKeyError.accessControlUnavailable(error?.takeRetainedValue().localizedDescription)
        }
        return accessControl
    }

    private func baseQuery() -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        return query
    }

    private func protectionAttributes() -> [String: Any] {
        #if targetEnvironment(simulator)
        return [:]
        #else
        return [
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        #endif
    }

    private var accessGroup: String? {
        #if targetEnvironment(simulator)
        return nil
        #else
        guard let bundleIdentifier = Bundle.main.bundleIdentifier else {
            return nil
        }
        if let prefix = Bundle.main.object(forInfoDictionaryKey: "VicuAppIdentifierPrefix") as? String {
            let normalized = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
            if !normalized.isEmpty {
                return "\(normalized)\(bundleIdentifier)"
            }
        }
        return nil
        #endif
    }
}

// MARK: - In-Memory Store (Tests & Previews)

final class InMemoryDeviceKeyStore: DeviceKeyStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storedKey: (any DeviceSigningKey)?

    init(initialKey: (any DeviceSigningKey)? = nil) {
        self.storedKey = initialKey
    }

    func generatePendingKey() throws -> PendingDeviceKey {
        let key = SoftwareDeviceSigningKey()
        return PendingDeviceKey(key: key) { [self] in
            self.lock.withLock {
                self.storedKey = key
            }
        }
    }

    func loadSigningKey() throws -> (any DeviceSigningKey)? {
        lock.withLock { storedKey }
    }

    func clear() throws {
        lock.withLock {
            storedKey = nil
        }
    }
}
