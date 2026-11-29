import Foundation
import os
import Security

protocol VicuSessionStoring: Sendable {
    func load() throws -> VicuSession?
    func save(_ session: VicuSession) throws
    func clear() throws
}

/// Keychain store for `VicuSession` isolated under `com.starriv.vicu.session`
/// (`docs/broker-abstraction-and-oauth.md` §3.2).
final class KeychainVicuSessionStore: VicuSessionStoring, @unchecked Sendable {
    private let service: String
    private let account: String

    init(
        service: String = "com.starriv.vicu.session",
        account: String = "vicu-app-session-v1"
    ) {
        self.service = service
        self.account = account
    }

    func load() throws -> VicuSession? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainError.unhandledStatus(status)
        }
        guard let data = result as? Data else {
            throw KeychainError.invalidData
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(VicuSession.self, from: data)
        } catch {
            throw KeychainError.invalidData
        }
    }

    func save(_ session: VicuSession) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(session)

        let query = baseQuery()
        var updateAttributes = protectionAttributes()
        updateAttributes[kSecValueData as String] = data

        let updateStatus = SecItemUpdate(query as CFDictionary, updateAttributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw KeychainError.unhandledStatus(updateStatus)
        }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery.merge(protectionAttributes()) { _, new in new }

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        if addStatus == errSecDuplicateItem {
            let retryStatus = SecItemUpdate(query as CFDictionary, updateAttributes as CFDictionary)
            guard retryStatus == errSecSuccess else {
                throw KeychainError.unhandledStatus(retryStatus)
            }
            return
        }
        guard addStatus == errSecSuccess else {
            throw KeychainError.unhandledStatus(addStatus)
        }
    }

    func clear() throws {
        let query = baseQuery()
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unhandledStatus(status)
        }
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

/// Thread-safe in-memory `VicuSessionStoring` for unit tests and SwiftUI previews.
final class InMemoryVicuSessionStore: VicuSessionStoring, @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock<VicuSession?>(initialState: nil)

    init(initialSession: VicuSession? = nil) {
        lock.withLock { $0 = initialSession }
    }

    func load() throws -> VicuSession? {
        lock.withLock { $0 }
    }

    func save(_ session: VicuSession) throws {
        lock.withLock { $0 = session }
    }

    func clear() throws {
        lock.withLock { $0 = nil }
    }
}
