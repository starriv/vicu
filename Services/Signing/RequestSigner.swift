import CryptoKit
import Foundation
import os
import Security

/// Wire-format constants for `VICU-SIG-V1` (`vicu-server/docs/request-signing.md`).
enum VicuSignatureSpec {
    static let scheme = "VICU-SIG-V1"

    enum Header {
        static let timestamp = "Vicu-Timestamp"
        static let nonce = "Vicu-Nonce"
        static let signature = "Vicu-Signature"
    }

    /// Server accepts timestamps within ±5 minutes.
    static let allowedClockSkewSeconds: TimeInterval = 5 * 60

    /// Nonce generated from 18 cryptographically secure random bytes -> 24 Base64URL chars.
    static let nonceByteLength = 18
    static let minNonceLength = 16
    static let maxNonceLength = 64

    /// SHA-256 of empty body in Base64URL without padding.
    static let emptyBodyDigest = "47DEQpj8HBSa-_TImW-5JCeuQeRkm5NMpJWZG3hSuFU"
}

/// Thread-safe in-memory clock offset store (`VICU-SIG-V1` section 6.3).
///
/// When the server responds with `CLOCK_SKEW` and `metadata["server_time"]`,
/// call `correctClock(serverUnixSeconds:)` so subsequent signatures apply the
/// offset without asking the user to adjust system time.
final class VicuSigningClock: @unchecked Sendable {
    private let offsetLock = OSAllocatedUnfairLock<TimeInterval>(initialState: 0)
    private let nowProvider: @Sendable () -> Date

    init(nowProvider: @escaping @Sendable () -> Date = { Date() }) {
        self.nowProvider = nowProvider
    }

    /// Current offset in seconds (`serverTime - localTime`).
    var offsetSeconds: TimeInterval {
        offsetLock.withLock { $0 }
    }

    /// Updates the stored offset from a server Unix timestamp (in seconds).
    func correctClock(serverUnixSeconds: Int64) {
        guard serverUnixSeconds > 0 else { return }
        let localSeconds = nowProvider().timeIntervalSince1970
        let offset = TimeInterval(serverUnixSeconds) - localSeconds
        offsetLock.withLock { $0 = offset }
    }

    /// Resets the clock offset back to zero.
    func reset() {
        offsetLock.withLock { $0 = 0 }
    }

    /// Returns the clock-adjusted current `Date`.
    func serverNow() -> Date {
        let local = nowProvider()
        let offset = offsetLock.withLock { $0 }
        return local.addingTimeInterval(offset)
    }

    /// Returns the clock-adjusted Unix timestamp in whole seconds (floored, matching `vicu-server`).
    func signingTimestampSeconds() -> Int64 {
        Int64(floor(serverNow().timeIntervalSince1970))
    }
}

/// Inputs to `VICU-SIG-V1` canonical request construction.
struct VicuCanonicalRequestInput: Equatable, Sendable {
    /// HTTP method (normalized to uppercase when building the canonical string).
    let method: String
    /// Exact request target (`path` plus `?query` when present), byte-for-byte as sent.
    let target: String
    /// Raw wire request body bytes (empty `Data()` when absent).
    let body: Data
    /// Bearer access token without the `"Bearer "` prefix, or `nil` / empty if absent.
    let accessToken: String?

    init(
        method: String,
        target: String,
        body: Data = Data(),
        accessToken: String? = nil
    ) {
        self.method = method
        self.target = target
        self.body = body
        self.accessToken = accessToken
    }
}

/// Computed `VICU-SIG-V1` HTTP signature headers.
struct VicuSignatureHeaders: Equatable, Sendable {
    let timestamp: String
    let nonce: String
    let signature: String

    var asDictionary: [String: String] {
        [
            VicuSignatureSpec.Header.timestamp: timestamp,
            VicuSignatureSpec.Header.nonce: nonce,
            VicuSignatureSpec.Header.signature: signature
        ]
    }

    func apply(to request: inout URLRequest) {
        request.setValue(timestamp, forHTTPHeaderField: VicuSignatureSpec.Header.timestamp)
        request.setValue(nonce, forHTTPHeaderField: VicuSignatureSpec.Header.nonce)
        request.setValue(signature, forHTTPHeaderField: VicuSignatureSpec.Header.signature)
    }
}

enum VicuRequestSigningError: LocalizedError, Equatable, Sendable {
    case invalidURL
    case missingSigningKey
    case nonceGenerationFailed(OSStatus)
    case unsupportedBodyStream

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            "Cannot sign request without a valid URL."
        case .missingSigningKey:
            "Cannot sign request because no device signing key is available."
        case .nonceGenerationFailed(let status):
            "Failed to generate cryptographically secure nonce (status \(status))."
        case .unsupportedBodyStream:
            "Request signing does not support httpBodyStream; materialize httpBody before signing."
        }
    }
}

/// Builds canonical strings and computes `VICU-SIG-V1` signatures for HTTP and WebSocket requests.
struct VicuRequestSigner: Sendable {
    let keyStore: any DeviceKeyStoring
    let clock: VicuSigningClock
    private let nonceGenerator: @Sendable () throws -> String

    init(
        keyStore: any DeviceKeyStoring = KeychainDeviceKeyStore(),
        clock: VicuSigningClock = VicuSigningClock(),
        nonceGenerator: (@Sendable () throws -> String)? = nil
    ) {
        self.keyStore = keyStore
        self.clock = clock
        self.nonceGenerator = nonceGenerator ?? { try Self.generateNonce() }
    }

    // MARK: - Canonical String

    /// Constructs the 7-line `VICU-SIG-V1` canonical string separated by `\n` (no trailing newline).
    static func canonicalRequest(
        for input: VicuCanonicalRequestInput,
        timestamp: String,
        nonce: String
    ) -> String {
        let bodyDigest = sha256Base64URL(input.body)
        let tokenDigest: String
        if let token = input.accessToken, !token.isEmpty {
            tokenDigest = sha256Base64URL(Data(token.utf8))
        } else {
            tokenDigest = ""
        }

        return [
            VicuSignatureSpec.scheme,
            input.method.uppercased(),
            input.target,
            timestamp,
            nonce,
            bodyDigest,
            tokenDigest
        ].joined(separator: "\n")
    }

    /// Computes SHA-256 of the canonical string and returns Base64URL without padding (for vector verification).
    static func canonicalRequestDigest(
        for input: VicuCanonicalRequestInput,
        timestamp: String,
        nonce: String
    ) -> String {
        let message = canonicalRequest(for: input, timestamp: timestamp, nonce: nonce)
        return sha256Base64URL(Data(message.utf8))
    }

    // MARK: - Signing

    /// Produces the three `Vicu-*` signature headers using the currently stored device key.
    func signatureHeaders(for input: VicuCanonicalRequestInput) throws -> VicuSignatureHeaders {
        guard let key = try keyStore.loadSigningKey() else {
            throw VicuRequestSigningError.missingSigningKey
        }
        return try signatureHeaders(for: input, using: key)
    }

    /// Produces the three `Vicu-*` signature headers using an explicit `DeviceSigningKey`.
    func signatureHeaders(
        for input: VicuCanonicalRequestInput,
        using key: any DeviceSigningKey
    ) throws -> VicuSignatureHeaders {
        let timestamp = String(clock.signingTimestampSeconds())
        let nonce = try nonceGenerator()
        let canonical = Self.canonicalRequest(for: input, timestamp: timestamp, nonce: nonce)
        let rawSignature = try key.sign(Data(canonical.utf8))
        return VicuSignatureHeaders(
            timestamp: timestamp,
            nonce: nonce,
            signature: rawSignature.vicuBase64URLEncodedString()
        )
    }

    /// Signs a `URLRequest` (unary HTTP, server-streaming RPC, or WebSocket upgrade request).
    ///
    /// Always generates a fresh nonce and timestamp so retries produce a distinct signature.
    func sign(_ request: URLRequest) throws -> URLRequest {
        guard let key = try keyStore.loadSigningKey() else {
            throw VicuRequestSigningError.missingSigningKey
        }
        return try sign(request, using: key)
    }

    /// Signs a `URLRequest` if a device signing key is currently stored; returns it unchanged when signed out
    /// (e.g., pre-login requests such as `LoginWithAlpacaKey` / `LoginWithAlpacaOAuth`).
    func signIfKeyAvailable(_ request: URLRequest) throws -> URLRequest {
        guard let key = try keyStore.loadSigningKey() else {
            return request
        }
        return try sign(request, using: key)
    }

    /// Signs a `URLRequest` using an explicit `DeviceSigningKey`.
    func sign(_ request: URLRequest, using key: any DeviceSigningKey) throws -> URLRequest {
        if request.httpBodyStream != nil && request.httpBody == nil {
            throw VicuRequestSigningError.unsupportedBodyStream
        }
        guard let url = request.url, let target = Self.requestTarget(from: url) else {
            throw VicuRequestSigningError.invalidURL
        }

        let input = VicuCanonicalRequestInput(
            method: request.httpMethod ?? "GET",
            target: target,
            body: request.httpBody ?? Data(),
            accessToken: Self.extractBearerToken(from: request)
        )
        let headers = try signatureHeaders(for: input, using: key)
        var signed = request
        headers.apply(to: &signed)
        return signed
    }

    // MARK: - Helpers

    /// Extracts the exact request target (`path` + optional `?query`) matching Go's `r.URL.RequestURI()`.
    static func requestTarget(from url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            return nil
        }
        let path = components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath
        if let query = components.percentEncodedQuery, !query.isEmpty {
            return "\(path)?\(query)"
        }
        return path
    }

    /// Extracts the bearer token from `Authorization: Bearer <token>` matching `vicu-server`'s `bearer()`.
    static func extractBearerToken(from request: URLRequest) -> String? {
        guard let authorization = request.value(forHTTPHeaderField: "Authorization"),
              authorization.hasPrefix("Bearer ")
        else {
            return nil
        }
        let token = String(authorization.dropFirst("Bearer ".count))
        return token.isEmpty ? nil : token
    }

    /// Generates an 18-byte cryptographically secure random nonce encoded as 24-character Base64URL.
    static func generateNonce() throws -> String {
        var bytes = [UInt8](repeating: 0, count: VicuSignatureSpec.nonceByteLength)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            throw VicuRequestSigningError.nonceGenerationFailed(status)
        }
        return Data(bytes).vicuBase64URLEncodedString()
    }

    /// Validates that a nonce conforms to `VICU-SIG-V1` section 5.2 (16–64 chars in `[A-Za-z0-9_-]`).
    static func isValidNonce(_ nonce: String) -> Bool {
        let scalars = nonce.unicodeScalars
        guard (VicuSignatureSpec.minNonceLength...VicuSignatureSpec.maxNonceLength).contains(scalars.count) else {
            return false
        }
        return scalars.allSatisfy { scalar in
            (scalar >= "A" && scalar <= "Z")
                || (scalar >= "a" && scalar <= "z")
                || (scalar >= "0" && scalar <= "9")
                || scalar == "-"
                || scalar == "_"
        }
    }

    static func sha256Base64URL(_ data: Data) -> String {
        Data(SHA256.hash(data: data)).vicuBase64URLEncodedString()
    }
}

// MARK: - Base64URL (RFC 4648 Section 5, unpadded)

extension Data {
    /// RFC 4648 section 5 URL-safe Base64 encoding without `=` padding.
    func vicuBase64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Decodes an unpadded (or padded) RFC 4648 section 5 URL-safe Base64 string.
    init?(vicuBase64URLEncoded string: String) {
        var base64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder == 2 {
            base64.append("==")
        } else if remainder == 3 {
            base64.append("=")
        } else if remainder == 1 {
            return nil
        }
        self.init(base64Encoded: base64)
    }
}
