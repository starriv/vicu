import Foundation
import OSLog

/// Domain errors returned by `vicu-server` ConnectRPC services.
enum VicuServerError: LocalizedError, Equatable, Sendable {
    case unauthenticatedSession
    case connectError(statusCode: Int, code: String?, message: String, reason: String?, metadata: [String: String])

    var statusCode: Int? {
        switch self {
        case .unauthenticatedSession:
            401
        case .connectError(let statusCode, _, _, _, _):
            statusCode
        }
    }

    var tradingReason: VicuTradingErrorReason? {
        guard case .connectError(_, _, _, let reason?, _) = self else {
            return nil
        }
        return VicuTradingErrorReason(rawValue: reason)
    }

    var isUnimplemented: Bool {
        guard case .connectError(let statusCode, let code, _, _, _) = self else {
            return false
        }
        return code == "unimplemented" || statusCode == 404 || statusCode == 501
    }

    var errorDescription: String? {
        switch self {
        case .unauthenticatedSession:
            L10n.API.credentialsRejected(locale: AppLocale.current)
        case .connectError(_, _, let message, _, _):
            message
        }
    }
}

/// Coordinates single-flight token refresh (`Refresh` RPC) and synchronized lifecycle cleanup
/// of `VicuSessionStore` + `DeviceKeyStoring`.
actor VicuSessionCoordinator {
    private struct RefreshPayload: Encodable {
        let refreshToken: String
    }

    private struct RefreshResponseDTO: Decodable {
        let tokens: VicuTokenPairDTO?
    }

    private let sessionStore: any VicuSessionStoring
    nonisolated let signer: VicuRequestSigner
    private let transport: any APITransport
    private let baseURL: URL
    private var inFlightRefreshTask: Task<VicuSession, Error>?
    private var sessionInvalidationHandler: (@Sendable () -> Void)?
    private var oauthReconnectHandler: (@Sendable (TradeEnvironment, String?) -> Void)?

    init(
        sessionStore: any VicuSessionStoring,
        signer: VicuRequestSigner,
        transport: any APITransport = URLSession(configuration: .vicuAPI),
        baseURL: URL = APIPaths.VicuServer.resolvedBaseURL
    ) {
        self.sessionStore = sessionStore
        self.signer = signer
        self.transport = transport
        self.baseURL = baseURL
    }

    func setSessionInvalidationHandler(_ handler: (@Sendable () -> Void)?) {
        self.sessionInvalidationHandler = handler
    }

    func setOAuthReconnectHandler(_ handler: (@Sendable (TradeEnvironment, String?) -> Void)?) {
        self.oauthReconnectHandler = handler
    }

    func currentSession() -> VicuSession? {
        try? sessionStore.load()
    }

    func saveSession(_ session: VicuSession) throws {
        try sessionStore.save(session)
    }

    func updateSessionUser(_ user: VicuUserDTO) throws -> VicuSession? {
        guard var current = try sessionStore.load() else {
            return nil
        }
        current.userID = user.id
        current.displayName = user.displayName
        current.identities = user.toLinkedIdentities()
        try sessionStore.save(current)
        return current
    }

    func markIdentityOAuthDisconnected(environment: TradeEnvironment, identityID: String?) -> VicuSession? {
        guard var current = try? sessionStore.load() else {
            return nil
        }
        var changed = false
        for index in current.identities.indices {
            let item = current.identities[index]
            guard item.isAlpaca, item.tradeEnvironment == environment else { continue }
            if let identityID, !identityID.isEmpty, item.id != identityID {
                continue
            }
            if current.identities[index].oauthConnected {
                current.identities[index].oauthConnected = false
                changed = true
            }
        }
        if changed {
            try? sessionStore.save(current)
        }
        oauthReconnectHandler?(environment, identityID)
        return current
    }

    /// Synchronously clears both `VicuSession` and `DeviceSigningKey` (`VICU-SIG-V1` §3.3).
    func clearSessionAndDeviceKey(notifyInvalidation: Bool = false) {
        inFlightRefreshTask?.cancel()
        inFlightRefreshTask = nil
        try? sessionStore.clear()
        try? signer.keyStore.clear()
        if notifyInvalidation {
            sessionInvalidationHandler?()
        }
    }

    /// Returns a valid `accessToken`, coalescing concurrent near-expiry refreshes into a single `Refresh` RPC.
    func validAccessToken(forceRefresh: Bool = false) async throws -> String {
        guard let session = try sessionStore.load() else {
            throw VicuServerError.unauthenticatedSession
        }

        let remaining = session.accessExpiresAt.timeIntervalSince(signer.clock.serverNow())
        if !forceRefresh, remaining >= 60 {
            return session.accessToken
        }

        let refreshed = try await refreshSessionSingleFlight()
        return refreshed.accessToken
    }

    func refreshSessionSingleFlight() async throws -> VicuSession {
        if let existingTask = inFlightRefreshTask {
            return try await existingTask.value
        }

        let task = Task<VicuSession, Error> {
            try await self.performRefresh()
        }
        inFlightRefreshTask = task
        defer {
            if inFlightRefreshTask == task {
                inFlightRefreshTask = nil
            }
        }
        return try await task.value
    }

    private func performRefresh() async throws -> VicuSession {
        guard let current = try sessionStore.load(), !current.refreshToken.isEmpty else {
            clearSessionAndDeviceKey(notifyInvalidation: true)
            throw VicuServerError.unauthenticatedSession
        }

        let body = try JSONEncoder().encode(RefreshPayload(refreshToken: current.refreshToken))
        let coordinator = VicuSigningErrorCoordinator(signer: signer)

        for attempt in 0..<2 {
            var request = URLRequest(
                url: baseURL.appendingPathComponent(APIPaths.VicuServer.Auth.refresh),
                cachePolicy: .reloadIgnoringLocalCacheData,
                timeoutInterval: 30
            )
            request.httpMethod = HTTPMethod.post.rawValue
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
            request.setValue(AppLocale.acceptLanguageHeader(), forHTTPHeaderField: "Accept-Language")

            let signedRequest: URLRequest
            do {
                signedRequest = try signer.sign(request)
            } catch {
                if VicuConnectTransport.isPermanentSigningKeyLoss(error) {
                    clearSessionAndDeviceKey(notifyInvalidation: true)
                    throw VicuServerError.unauthenticatedSession
                }
                throw error
            }

            let (data, response) = try await transport.data(for: signedRequest)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw APIClientError.invalidResponse
            }

            if (200..<300).contains(httpResponse.statusCode) {
                let decoded = try JSONDecoder().decode(RefreshResponseDTO.self, from: data)
                guard let tokens = decoded.tokens,
                      !tokens.accessToken.isEmpty
                else {
                    throw APIClientError.invalidResponse
                }

                // Re-load latest identities in case they were updated concurrently.
                var updated = (try? sessionStore.load()) ?? current
                updated.accessToken = tokens.accessToken
                updated.accessExpiresAt = tokens.resolvedAccessExpiresAt(fallbackNow: signer.clock.serverNow())
                if !tokens.refreshToken.isEmpty {
                    updated.refreshToken = tokens.refreshToken
                }
                updated.refreshExpiresAt = tokens.resolvedRefreshExpiresAt(fallbackNow: signer.clock.serverNow())
                try sessionStore.save(updated)
                return updated
            }

            let recovery = coordinator.handleErrorResponse(statusCode: httpResponse.statusCode, body: data)
            switch recovery {
            case .retryWithFreshSignature where attempt == 0:
                continue
            case .reauthenticate:
                clearSessionAndDeviceKey(notifyInvalidation: true)
                throw VicuServerError.unauthenticatedSession
            case .retryWithFreshSignature, .retryLater:
                // A repeated CLOCK_SKEW / NONCE_REPLAYED or a temporarily unavailable signature
                // check is not a rejected session: keep the session so the next call can retry.
                throw VicuConnectTransport.makeConnectError(statusCode: httpResponse.statusCode, data: data)
            default:
                if httpResponse.statusCode == 401 {
                    clearSessionAndDeviceKey(notifyInvalidation: true)
                    throw VicuServerError.unauthenticatedSession
                }
                throw VicuConnectTransport.makeConnectError(statusCode: httpResponse.statusCode, data: data)
            }
        }

        throw VicuServerError.unauthenticatedSession
    }
}

/// Unary Connect-JSON RPC client enforcing interceptor ordering:
/// 1. Default & Connect headers (`Content-Type: application/json`, `Connect-Protocol-Version: 1`)
/// 2. `Authorization: Bearer <accessToken>` (via `VicuSessionCoordinator` single-flight refresh)
/// 3. `VICU-SIG-V1` signature LAST (`VicuRequestSigner`)
struct VicuConnectTransport: Sendable {
    private static let logger = Logger(subsystem: "com.starriv.vicu", category: "VicuConnect")

    let baseURL: URL
    let transport: any APITransport
    let signer: VicuRequestSigner
    let sessionCoordinator: VicuSessionCoordinator

    init(
        baseURL: URL = APIPaths.VicuServer.resolvedBaseURL,
        transport: any APITransport = URLSession(configuration: .vicuAPI),
        signer: VicuRequestSigner,
        sessionCoordinator: VicuSessionCoordinator
    ) {
        self.baseURL = baseURL
        self.transport = transport
        self.signer = signer
        self.sessionCoordinator = sessionCoordinator
    }

    enum AuthMode: Sendable {
        /// Public pre-login RPC (e.g. `StartAlpacaOAuth`, `LoginWithAlpacaOAuth`).
        case publicUnsigned
        /// Public RPC that attaches Bearer + signature if available, or passes through unsigned (`Logout`).
        case optionalSession
        /// Protected `AUDIENCE_APP` RPC requiring Bearer token + `VICU-SIG-V1` signature.
        case requiredAppSession
    }

    func post<Request: Encodable & Sendable, Response: Decodable & Sendable>(
        path: String,
        body: Request,
        auth: AuthMode
    ) async throws -> Response {
        let encoder = JSONEncoder()
        let bodyData = try encoder.encode(body)
        return try await postRaw(path: path, bodyData: bodyData, auth: auth)
    }

    func postRaw<Response: Decodable & Sendable>(
        path: String,
        bodyData: Data,
        auth: AuthMode
    ) async throws -> Response {
        let errorCoordinator = VicuSigningErrorCoordinator(signer: signer)
        var didAttemptTokenRefreshAfter401 = false
        var didAttemptSignatureRecovery = false

        while true {
            var urlRequest = URLRequest(
                url: baseURL.appendingPathComponent(path),
                cachePolicy: .reloadIgnoringLocalCacheData,
                timeoutInterval: 30
            )
            urlRequest.httpMethod = HTTPMethod.post.rawValue
            urlRequest.httpBody = bodyData

            // Step 1: Default + Connect headers
            urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
            urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
            urlRequest.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
            urlRequest.setValue(AppLocale.acceptLanguageHeader(), forHTTPHeaderField: "Accept-Language")

            // Step 2: Bearer token injection + Step 3: VICU-SIG-V1 signing LAST
            switch auth {
            case .publicUnsigned:
                break

            case .optionalSession:
                if let session = await sessionCoordinator.currentSession(),
                   session.accessExpiresAt > signer.clock.serverNow(),
                   let key = try? signer.keyStore.loadSigningKey() {
                    urlRequest.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
                    urlRequest = try signer.sign(urlRequest, using: key)
                }

            case .requiredAppSession:
                let token = try await sessionCoordinator.validAccessToken(forceRefresh: false)
                urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                do {
                    urlRequest = try signer.sign(urlRequest)
                } catch {
                    if Self.isPermanentSigningKeyLoss(error) {
                        await sessionCoordinator.clearSessionAndDeviceKey(notifyInvalidation: true)
                        throw VicuServerError.unauthenticatedSession
                    }
                    throw error
                }
            }

            let (data, response): (Data, URLResponse)
            do {
                (data, response) = try await transport.data(for: urlRequest)
            } catch is CancellationError {
                throw APIClientError.cancelled
            } catch let urlError as URLError where urlError.code == .cancelled {
                throw APIClientError.cancelled
            } catch let urlError as URLError {
                throw APIClientError.transport(urlError)
            }

            guard let httpResponse = response as? HTTPURLResponse else {
                throw APIClientError.invalidResponse
            }

            if (200..<300).contains(httpResponse.statusCode) {
                if let empty = EmptyAPIResponse() as? Response {
                    return empty
                }
                let payloadData = data.isEmpty ? Data("{}".utf8) : data
                do {
                    return try JSONDecoder().decode(Response.self, from: payloadData)
                } catch {
                    Self.logger.error("Connect decode failed path=\(path, privacy: .public) error=\(error.localizedDescription, privacy: .public)")
                    throw APIClientError.decodingFailed(
                        type: String(describing: Response.self),
                        message: error.localizedDescription
                    )
                }
            }

            // Inspect signing/auth recovery actions on 401 / 503
            let recovery = errorCoordinator.handleErrorResponse(statusCode: httpResponse.statusCode, body: data)
            switch recovery {
            case .retryWithFreshSignature where !didAttemptSignatureRecovery:
                didAttemptSignatureRecovery = true
                continue

            case .reauthenticate:
                await sessionCoordinator.clearSessionAndDeviceKey(notifyInvalidation: true)
                throw VicuServerError.unauthenticatedSession

            default:
                break
            }

            // If an authenticated RPC hit 401 without a fatal reason, try refreshing accessToken once.
            if auth == .requiredAppSession,
               httpResponse.statusCode == 401,
               !didAttemptTokenRefreshAfter401 {
                didAttemptTokenRefreshAfter401 = true
                // `performRefresh` already clears the session for genuine auth rejections and throws
                // `unauthenticatedSession`; transient failures (offline, 5xx, Keychain locked) are
                // re-thrown as-is so the user is not signed out by a flaky network.
                _ = try await sessionCoordinator.refreshSessionSingleFlight()
                continue
            }

            throw Self.makeConnectError(statusCode: httpResponse.statusCode, data: data)
        }
    }

    /// Builds a signed WebSocket `URLRequest` (`GET /ws/v1/market/quotes`) with a fresh Bearer token and `VICU-SIG-V1` headers.
    func signedWebSocketUpgradeRequest() async throws -> URLRequest {
        guard let wsURL = APIPaths.VicuServer.webSocketQuotesURL(from: baseURL) else {
            throw APIClientError.invalidURL
        }
        let token = try await sessionCoordinator.validAccessToken(forceRefresh: false)
        var request = URLRequest(url: wsURL)
        request.httpMethod = HTTPMethod.get.rawValue
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try signer.sign(request)
    }

    static func isPermanentSigningKeyLoss(_ error: Error) -> Bool {
        switch error {
        case VicuRequestSigningError.missingSigningKey,
             DeviceKeyError.missingSigningKey,
             DeviceKeyError.invalidStoredKey:
            return true
        default:
            return false
        }
    }

    static func makeConnectError(statusCode: Int, data: Data) -> VicuServerError {
        if let envelope = VicuAuthErrorParser.parseConnectErrorEnvelope(data) {
            let cleanMessage = APIErrorMessageSanitizer.displayMessage(envelope.message)
                ?? APIErrorMessageSanitizer.displayMessage(from: data)
            return .connectError(
                statusCode: statusCode,
                code: envelope.code,
                message: cleanMessage,
                reason: envelope.errorInfo?.reason,
                metadata: envelope.errorInfo?.metadata ?? [:]
            )
        }
        return .connectError(
            statusCode: statusCode,
            code: nil,
            message: APIErrorMessageSanitizer.displayMessage(from: data),
            reason: nil,
            metadata: [:]
        )
    }
}

// MARK: - Shared Connect-JSON Wire Helpers

enum VicuProtoJSON {
    static func parseTimestamp(_ text: String?) -> Date? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else {
            return nil
        }
        return AlpacaDateParser.date(trimmed)
    }

    static func formatTimestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    /// Validates and normalizes a base-10 decimal string strictly via `Decimal(string:locale:POSIX)`
    /// without ever touching `Double`.
    static func canonicalDecimalString(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else {
            return nil
        }
        guard Decimal(string: trimmed, locale: Locale(identifier: "en_US_POSIX")) != nil else {
            return nil
        }
        return trimmed
    }

    /// Strict validator for decimal strings the app *sends*: nil/blank means "not set", anything else must be
    /// a plain base-10 number (`-?digits[.digits]`) or the request is refused instead of dropping the field.
    static func requestDecimalString(_ raw: String?) throws -> String? {
        guard let trimmed = nonEmptyString(raw) else {
            return nil
        }
        guard trimmed.wholeMatch(of: /-?[0-9]+(\.[0-9]+)?/) != nil else {
            throw APIClientError.underlying(L10n.API.unexpected(locale: AppLocale.current))
        }
        return trimmed
    }

    static func nonEmptyString(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else {
            return nil
        }
        return trimmed
    }
}

extension KeyedDecodingContainer {
    func decodeProtoInt64IfPresent(forKey key: Key) -> Int64? {
        guard contains(key), (try? decodeNil(forKey: key)) == false else {
            return nil
        }
        if let intValue = try? decode(Int64.self, forKey: key) {
            return intValue
        }
        if let text = try? decode(String.self, forKey: key) {
            return Int64(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    func decodeProtoDoubleIfPresent(forKey key: Key) -> Double? {
        guard contains(key), (try? decodeNil(forKey: key)) == false else {
            return nil
        }
        if let value = try? decode(Double.self, forKey: key), value.isFinite {
            return value
        }
        if let text = try? decode(String.self, forKey: key),
           let value = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)),
           value.isFinite {
            return value
        }
        return nil
    }
}
