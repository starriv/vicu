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
            L10n.API.sessionExpired(locale: AppLocale.current)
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
    private var sessionGeneration: UInt64 = 0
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

    func currentGeneration() -> UInt64 {
        sessionGeneration
    }

    func currentSession() -> VicuSession? {
        try? sessionStore.load()
    }

    func saveSession(_ session: VicuSession) throws {
        sessionGeneration &+= 1
        inFlightRefreshTask?.cancel()
        inFlightRefreshTask = nil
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
        var matchedAny = false
        var changed = false
        for index in current.identities.indices {
            let item = current.identities[index]
            guard item.brokerProvider != nil, item.tradeEnvironment == environment else { continue }
            if let identityID, !identityID.isEmpty, item.id != identityID {
                continue
            }
            matchedAny = true
            if current.identities[index].oauthConnected {
                current.identities[index].oauthConnected = false
                changed = true
            }
        }
        if let identityID, !identityID.isEmpty, !matchedAny {
            return current
        }
        if changed {
            try? sessionStore.save(current)
        }
        oauthReconnectHandler?(environment, identityID)
        return current
    }

    /// Synchronously clears both `VicuSession` and `DeviceSigningKey` (`VICU-SIG-V1` §3.3).
    func clearSessionAndDeviceKey(expectedGeneration: UInt64? = nil, notifyInvalidation: Bool = false) {
        if let expectedGeneration, expectedGeneration != sessionGeneration {
            return
        }
        sessionGeneration &+= 1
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

        let expectedGeneration = sessionGeneration
        let task = Task<VicuSession, Error> {
            try await self.performRefresh(expectedGeneration: expectedGeneration)
        }
        inFlightRefreshTask = task
        defer {
            if inFlightRefreshTask == task {
                inFlightRefreshTask = nil
            }
        }
        return try await task.value
    }

    private func performRefresh(expectedGeneration: UInt64) async throws -> VicuSession {
        guard let current = try sessionStore.load(), !current.refreshToken.isEmpty else {
            guard sessionGeneration == expectedGeneration else {
                throw APIClientError.cancelled
            }
            clearSessionAndDeviceKey(expectedGeneration: expectedGeneration, notifyInvalidation: true)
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
                    guard sessionGeneration == expectedGeneration else {
                        throw APIClientError.cancelled
                    }
                    clearSessionAndDeviceKey(expectedGeneration: expectedGeneration, notifyInvalidation: true)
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

                guard sessionGeneration == expectedGeneration,
                      let latest = try? sessionStore.load(),
                      latest.refreshToken == current.refreshToken
                else {
                    throw APIClientError.cancelled
                }

                // Re-load latest identities in case they were updated concurrently.
                var updated = latest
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
                guard sessionGeneration == expectedGeneration else {
                    throw APIClientError.cancelled
                }
                clearSessionAndDeviceKey(expectedGeneration: expectedGeneration, notifyInvalidation: true)
                throw VicuServerError.unauthenticatedSession
            case .retryWithFreshSignature, .retryLater:
                // A repeated CLOCK_SKEW / NONCE_REPLAYED or a temporarily unavailable signature
                // check is not a rejected session: keep the session so the next call can retry.
                throw VicuConnectTransport.makeConnectError(statusCode: httpResponse.statusCode, data: data)
            default:
                if httpResponse.statusCode == 401 {
                    guard sessionGeneration == expectedGeneration else {
                        throw APIClientError.cancelled
                    }
                    clearSessionAndDeviceKey(expectedGeneration: expectedGeneration, notifyInvalidation: true)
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
            let requestGeneration: UInt64? = auth == .requiredAppSession
                ? await sessionCoordinator.currentGeneration()
                : nil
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
                        await sessionCoordinator.clearSessionAndDeviceKey(
                            expectedGeneration: requestGeneration,
                            notifyInvalidation: true
                        )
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
                await sessionCoordinator.clearSessionAndDeviceKey(
                    expectedGeneration: requestGeneration,
                    notifyInvalidation: true
                )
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

    /// Calls a Connect server-streaming RPC (`application/connect+json`) and yields each message's JSON
    /// payload in order. The stream finishes after the server's end-of-stream frame and throws when that
    /// frame carries an error or the connection drops first.
    ///
    /// A streaming RPC answers `200` even when it fails, with the error in the end-of-stream frame, so
    /// signing and token recovery is decided from that frame. A request is retried only while nothing has
    /// been yielded, which keeps a consumer from seeing the start of an answer twice.
    func serverStream<Request: Encodable & Sendable>(
        path: String,
        body: Request,
        session: URLSession = VicuConnectTransport.streamSession
    ) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let envelope = ConnectStreamCodec.envelope(try JSONEncoder().encode(body))
                    try await runServerStream(path: path, envelope: envelope, session: session) { payload in
                        continuation.yield(payload)
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: APIClientError.cancelled)
                } catch let urlError as URLError where urlError.code == .cancelled {
                    continuation.finish(throwing: APIClientError.cancelled)
                } catch let urlError as URLError {
                    continuation.finish(throwing: APIClientError.transport(urlError))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Streams stay open while an answer is written; the request timeout only bounds silence, which the
    /// server breaks with keepalive frames.
    static let streamSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 45
        configuration.timeoutIntervalForResource = 180
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    private func runServerStream(
        path: String,
        envelope: Data,
        session: URLSession,
        onMessage: (Data) -> Void
    ) async throws {
        let errorCoordinator = VicuSigningErrorCoordinator(signer: signer)
        var didAttemptTokenRefresh = false
        var didAttemptSignatureRecovery = false

        while true {
            let requestGeneration = await sessionCoordinator.currentGeneration()
            var urlRequest = URLRequest(
                url: baseURL.appendingPathComponent(path),
                cachePolicy: .reloadIgnoringLocalCacheData,
                timeoutInterval: 45
            )
            urlRequest.httpMethod = HTTPMethod.post.rawValue
            urlRequest.httpBody = envelope
            urlRequest.setValue("application/connect+json", forHTTPHeaderField: "Content-Type")
            urlRequest.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
            urlRequest.setValue(AppLocale.acceptLanguageHeader(), forHTTPHeaderField: "Accept-Language")

            let token = try await sessionCoordinator.validAccessToken(forceRefresh: false)
            urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            do {
                urlRequest = try signer.sign(urlRequest)
            } catch {
                if Self.isPermanentSigningKeyLoss(error) {
                    await sessionCoordinator.clearSessionAndDeviceKey(
                        expectedGeneration: requestGeneration,
                        notifyInvalidation: true
                    )
                    throw VicuServerError.unauthenticatedSession
                }
                throw error
            }

            let (bytes, response) = try await session.bytes(for: urlRequest)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw APIClientError.invalidResponse
            }

            var failure: (statusCode: Int, body: Data)?
            var yieldedMessage = false
            var sawEndOfStream = false

            if (200..<300).contains(httpResponse.statusCode) {
                var decoder = ConnectStreamCodec.Decoder()
                frames: for try await byte in bytes {
                    guard let frame = try decoder.push(byte) else { continue }
                    if frame.isEndOfStream {
                        sawEndOfStream = true
                        if let errorBody = ConnectStreamCodec.endOfStreamError(frame.payload) {
                            failure = (ConnectStreamCodec.httpStatus(forErrorBody: errorBody), errorBody)
                        }
                        break frames
                    }
                    yieldedMessage = true
                    onMessage(frame.payload)
                }
                if failure == nil {
                    guard sawEndOfStream else {
                        throw APIClientError.transport(URLError(.networkConnectionLost))
                    }
                    return
                }
            } else {
                // A proxy or the server's pre-handler checks answered with a plain error body.
                var body = Data()
                for try await byte in bytes {
                    body.append(byte)
                    if body.count > 64 * 1024 { break }
                }
                failure = (httpResponse.statusCode, body)
            }

            guard let failure else { return }
            if !yieldedMessage {
                switch errorCoordinator.handleErrorResponse(statusCode: failure.statusCode, body: failure.body) {
                case .retryWithFreshSignature where !didAttemptSignatureRecovery:
                    didAttemptSignatureRecovery = true
                    continue
                case .reauthenticate:
                    await sessionCoordinator.clearSessionAndDeviceKey(
                        expectedGeneration: requestGeneration,
                        notifyInvalidation: true
                    )
                    throw VicuServerError.unauthenticatedSession
                default:
                    break
                }
                if failure.statusCode == 401, !didAttemptTokenRefresh {
                    didAttemptTokenRefresh = true
                    _ = try await sessionCoordinator.refreshSessionSingleFlight()
                    continue
                }
            }
            throw Self.makeConnectError(statusCode: failure.statusCode, data: failure.body)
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

// MARK: - Connect Streaming Wire Format

/// The enveloped message framing of Connect streaming RPCs: each frame is one flags byte, a four-byte
/// big-endian payload length, and the payload.
enum ConnectStreamCodec {
    private static let endOfStreamFlag: UInt8 = 0b0000_0010
    private static let compressedFlag: UInt8 = 0b0000_0001
    /// An answer's frames are a few kilobytes; anything near this size is a corrupt length prefix.
    private static let maxFrameLength = 4 * 1024 * 1024

    struct Frame: Equatable, Sendable {
        let flags: UInt8
        let payload: Data

        var isEndOfStream: Bool { flags & ConnectStreamCodec.endOfStreamFlag != 0 }
    }

    enum CodecError: Error, Equatable {
        case frameTooLarge
        case compressedFrame
    }

    /// Wraps one request message for a streaming RPC.
    static func envelope(_ payload: Data) -> Data {
        var data = Data(capacity: payload.count + 5)
        data.append(0)
        let length = UInt32(payload.count)
        data.append(UInt8(truncatingIfNeeded: length >> 24))
        data.append(UInt8(truncatingIfNeeded: length >> 16))
        data.append(UInt8(truncatingIfNeeded: length >> 8))
        data.append(UInt8(truncatingIfNeeded: length))
        data.append(payload)
        return data
    }

    /// Reassembles frames from a byte stream that may split them anywhere.
    struct Decoder {
        private var header: [UInt8] = []
        private var payload = Data()
        private var expectedLength = 0

        /// Takes the next byte and returns a frame when that byte completes one.
        mutating func push(_ byte: UInt8) throws -> Frame? {
            if header.count < 5 {
                header.append(byte)
                guard header.count == 5 else { return nil }
                if header[0] & ConnectStreamCodec.compressedFlag != 0 {
                    throw CodecError.compressedFrame
                }
                expectedLength = Int(header[1]) << 24 | Int(header[2]) << 16 | Int(header[3]) << 8 | Int(header[4])
                guard expectedLength <= ConnectStreamCodec.maxFrameLength else {
                    throw CodecError.frameTooLarge
                }
                payload.removeAll(keepingCapacity: true)
                payload.reserveCapacity(expectedLength)
                return expectedLength == 0 ? finishFrame() : nil
            }
            payload.append(byte)
            return payload.count == expectedLength ? finishFrame() : nil
        }

        private mutating func finishFrame() -> Frame {
            let frame = Frame(flags: header[0], payload: payload)
            header.removeAll(keepingCapacity: true)
            payload = Data()
            expectedLength = 0
            return frame
        }
    }

    /// Returns the error of an end-of-stream frame as a unary-style Connect error body
    /// (`{"code":…,"message":…,"details":[…]}`), or `nil` when the stream ended cleanly.
    static func endOfStreamError(_ payload: Data) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let error = object["error"] as? [String: Any],
              !error.isEmpty
        else {
            return nil
        }
        return try? JSONSerialization.data(withJSONObject: error)
    }

    /// The HTTP status a unary call would have carried for the same Connect error code.
    static func httpStatus(forErrorBody body: Data) -> Int {
        let code = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["code"] as? String
        switch code {
        case "unauthenticated": return 401
        case "permission_denied": return 403
        case "not_found": return 404
        case "resource_exhausted": return 429
        case "invalid_argument", "failed_precondition", "out_of_range": return 400
        case "unimplemented": return 501
        case "unavailable": return 503
        case "deadline_exceeded": return 504
        default: return 500
        }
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
