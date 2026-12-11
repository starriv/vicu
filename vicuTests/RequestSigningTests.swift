import CryptoKit
import Foundation
import RxSwift
import XCTest
@testable import vicu

final class RequestSigningTests: XCTestCase {
    func testCanonicalRequestMatchesOfficialSpecTestVector() {
        let input = VicuCanonicalRequestInput(
            method: "POST",
            target: "/vicu.app.v1.MarketService/GetQuotes",
            body: Data(#"{"symbols":["AAPL.US"]}"#.utf8),
            accessToken: "eyJhbGciOiJFZERTQSIsImtpZCI6ImV4YW1wbGUifQ.eyJzdWIiOiJleGFtcGxlIn0.c2lnbmF0dXJl"
        )

        let canonical = VicuRequestSigner.canonicalRequest(
            for: input,
            timestamp: "1764403200",
            nonce: "x3Jt1q9kVbN0aZr8wPyE4LmQ"
        )

        let expectedCanonical = [
            "VICU-SIG-V1",
            "POST",
            "/vicu.app.v1.MarketService/GetQuotes",
            "1764403200",
            "x3Jt1q9kVbN0aZr8wPyE4LmQ",
            "iiRXsgN9EJxGSa__brCmIpXjr8Joeq9FXuNUXo5K6To",
            "rueNagCAomyNbsMxMpLbfVV40e5FDQYw4dO2cgOwxlU"
        ].joined(separator: "\n")

        XCTAssertEqual(canonical, expectedCanonical)

        let digest = VicuRequestSigner.canonicalRequestDigest(
            for: input,
            timestamp: "1764403200",
            nonce: "x3Jt1q9kVbN0aZr8wPyE4LmQ"
        )
        XCTAssertEqual(digest, "uculMpwxbCFe3DdZWP9Nrgg6PQPYJZ-ci_WbBj9bzOk")
    }

    func testCanonicalRequestWithEmptyBodyAndNoAccessToken() {
        let input = VicuCanonicalRequestInput(
            method: "get",
            target: "/ws/v1/market/quotes?symbols=AAPL.US",
            body: Data(),
            accessToken: nil
        )

        let canonical = VicuRequestSigner.canonicalRequest(
            for: input,
            timestamp: "1764403200",
            nonce: "x3Jt1q9kVbN0aZr8wPyE4LmQ"
        )

        let lines = canonical.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        XCTAssertEqual(lines.count, 7)
        XCTAssertEqual(lines[0], "VICU-SIG-V1")
        XCTAssertEqual(lines[1], "GET")
        XCTAssertEqual(lines[2], "/ws/v1/market/quotes?symbols=AAPL.US")
        XCTAssertEqual(lines[3], "1764403200")
        XCTAssertEqual(lines[4], "x3Jt1q9kVbN0aZr8wPyE4LmQ")
        XCTAssertEqual(lines[5], VicuSignatureSpec.emptyBodyDigest)
        XCTAssertEqual(lines[5], "47DEQpj8HBSa-_TImW-5JCeuQeRkm5NMpJWZG3hSuFU")
        XCTAssertEqual(lines[6], "")
    }

    func testSignedURLRequestVerifiesWithX963PublicKey() throws {
        let keyStore = InMemoryDeviceKeyStore()
        let pending = try keyStore.generatePendingKey()
        XCTAssertEqual(pending.publicKeyX963.count, 65)
        XCTAssertEqual(pending.publicKeyX963.first, 0x04)
        XCTAssertFalse(pending.keyID.isEmpty)
        try pending.commit()

        let fixedDate = Date(timeIntervalSince1970: 1_764_403_200)
        let clock = VicuSigningClock(nowProvider: { fixedDate })
        let signer = VicuRequestSigner(keyStore: keyStore, clock: clock)

        var request = URLRequest(url: URL(string: "https://api.vicu.trading/vicu.app.v1.MarketService/GetQuotes?feed=sip")!)
        request.httpMethod = "POST"
        request.httpBody = Data(#"{"symbols":["AAPL.US"]}"#.utf8)
        request.setValue("Bearer test-access-token", forHTTPHeaderField: "Authorization")

        let signed = try signer.sign(request)
        let timestamp = try XCTUnwrap(signed.value(forHTTPHeaderField: VicuSignatureSpec.Header.timestamp))
        let nonce = try XCTUnwrap(signed.value(forHTTPHeaderField: VicuSignatureSpec.Header.nonce))
        let signatureB64 = try XCTUnwrap(signed.value(forHTTPHeaderField: VicuSignatureSpec.Header.signature))

        XCTAssertEqual(timestamp, "1764403200")
        XCTAssertTrue(VicuRequestSigner.isValidNonce(nonce))
        XCTAssertEqual(nonce.count, 24)

        let rawSignature = try XCTUnwrap(Data(vicuBase64URLEncoded: signatureB64))
        XCTAssertEqual(rawSignature.count, 64)

        let publicKey = try P256.Signing.PublicKey(x963Representation: pending.publicKeyX963)
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: rawSignature)

        let canonical = VicuRequestSigner.canonicalRequest(
            for: VicuCanonicalRequestInput(
                method: "POST",
                target: "/vicu.app.v1.MarketService/GetQuotes?feed=sip",
                body: request.httpBody ?? Data(),
                accessToken: "test-access-token"
            ),
            timestamp: timestamp,
            nonce: nonce
        )

        XCTAssertTrue(publicKey.isValidSignature(signature, for: Data(canonical.utf8)))

        let tamperedCanonical = VicuRequestSigner.canonicalRequest(
            for: VicuCanonicalRequestInput(
                method: "POST",
                target: "/vicu.app.v1.MarketService/GetQuotes?feed=sip",
                body: Data(#"{"symbols":["TSLA.US"]}"#.utf8),
                accessToken: "test-access-token"
            ),
            timestamp: timestamp,
            nonce: nonce
        )
        XCTAssertNotEqual(tamperedCanonical, canonical)
        XCTAssertFalse(publicKey.isValidSignature(signature, for: Data(tamperedCanonical.utf8)))
    }

    func testJWKThumbprintMatchesRFC7638() throws {
        let key = SoftwareDeviceSigningKey()
        let x963 = key.publicKeyX963
        let x = Data(x963[1..<33]).vicuBase64URLEncodedString()
        let y = Data(x963[33..<65]).vicuBase64URLEncodedString()
        let expectedJSON = #"{"crv":"P-256","kty":"EC","x":"\#(x)","y":"\#(y)"}"#
        let expectedID = Data(SHA256.hash(data: Data(expectedJSON.utf8))).vicuBase64URLEncodedString()

        XCTAssertEqual(key.keyID, expectedID)
    }

    func testPendingKeyDoesNotOverwriteExistingKeyUntilCommitted() throws {
        let store = InMemoryDeviceKeyStore()
        let first = try store.generatePendingKey()
        XCTAssertNil(try store.loadSigningKey())

        try first.commit()
        XCTAssertEqual(try store.loadSigningKey()?.keyID, first.keyID)

        let second = try store.generatePendingKey()
        XCTAssertNotEqual(second.keyID, first.keyID)
        XCTAssertEqual(try store.loadSigningKey()?.keyID, first.keyID)

        try second.commit()
        XCTAssertEqual(try store.loadSigningKey()?.keyID, second.keyID)

        try store.clear()
        XCTAssertNil(try store.loadSigningKey())
    }

    func testKeychainDeviceKeyStoreRoundTrip() throws {
        let uniqueAccount = "test-device-key-\(UUID().uuidString)"
        let store = KeychainDeviceKeyStore(
            service: "com.starriv.vicu.signing.tests",
            account: uniqueAccount,
            preferSecureEnclave: false
        )
        defer { try? store.clear() }

        XCTAssertNil(try store.loadSigningKey())

        let pending = try store.generatePendingKey()
        XCTAssertNil(try store.loadSigningKey())
        try pending.commit()

        let loaded = try XCTUnwrap(try store.loadSigningKey())
        XCTAssertEqual(loaded.publicKeyX963, pending.publicKeyX963)
        XCTAssertEqual(loaded.keyID, pending.keyID)

        let payload = Data("hello-vicu".utf8)
        let rawSig = try loaded.sign(payload)
        XCTAssertEqual(rawSig.count, 64)
        let publicKey = try P256.Signing.PublicKey(x963Representation: loaded.publicKeyX963)
        let sig = try P256.Signing.ECDSASignature(rawRepresentation: rawSig)
        XCTAssertTrue(publicKey.isValidSignature(sig, for: payload))

        try store.clear()
        XCTAssertNil(try store.loadSigningKey())
    }

    func testRequestTargetExtraction() {
        XCTAssertEqual(
            VicuRequestSigner.requestTarget(from: URL(string: "https://api.vicu.trading")!),
            "/"
        )
        XCTAssertEqual(
            VicuRequestSigner.requestTarget(from: URL(string: "https://api.vicu.trading/vicu.auth.v1.AuthService/Refresh")!),
            "/vicu.auth.v1.AuthService/Refresh"
        )
        XCTAssertEqual(
            VicuRequestSigner.requestTarget(from: URL(string: "wss://api.vicu.trading/ws/v1/market/quotes?symbols=AAPL.US&feed=iex")!),
            "/ws/v1/market/quotes?symbols=AAPL.US&feed=iex"
        )
    }

    func testExtractBearerToken() {
        var req = URLRequest(url: URL(string: "https://api.vicu.trading/test")!)
        XCTAssertNil(VicuRequestSigner.extractBearerToken(from: req))

        req.setValue("Basic abc", forHTTPHeaderField: "Authorization")
        XCTAssertNil(VicuRequestSigner.extractBearerToken(from: req))

        req.setValue("Bearer ", forHTTPHeaderField: "Authorization")
        XCTAssertNil(VicuRequestSigner.extractBearerToken(from: req))

        req.setValue("Bearer my.jwt.token", forHTTPHeaderField: "Authorization")
        XCTAssertEqual(VicuRequestSigner.extractBearerToken(from: req), "my.jwt.token")
    }

    func testRejectsUnsupportedBodyStream() throws {
        let store = InMemoryDeviceKeyStore(initialKey: SoftwareDeviceSigningKey())
        let signer = VicuRequestSigner(keyStore: store)

        var req = URLRequest(url: URL(string: "https://api.vicu.trading/upload")!)
        req.httpMethod = "POST"
        req.httpBodyStream = InputStream(data: Data("stream".utf8))

        XCTAssertThrowsError(try signer.sign(req)) { error in
            XCTAssertEqual(error as? VicuRequestSigningError, .unsupportedBodyStream)
        }
    }

    func testClockSkewCorrectionAdjustsSigningTimestamp() {
        let localTime: TimeInterval = 1_700_000_000
        let clock = VicuSigningClock(nowProvider: { Date(timeIntervalSince1970: localTime) })

        XCTAssertEqual(clock.signingTimestampSeconds(), 1_700_000_000)

        clock.correctClock(serverUnixSeconds: 1_700_000_600)
        XCTAssertEqual(clock.signingTimestampSeconds(), 1_700_000_600)

        clock.correctClock(serverUnixSeconds: 0)
        XCTAssertEqual(clock.signingTimestampSeconds(), 1_700_000_600)

        clock.reset()
        XCTAssertEqual(clock.signingTimestampSeconds(), 1_700_000_000)
    }

    func testDecodeProtobufErrorInfoWithMetadata() {
        let protobuf = encodeErrorInfo(
            reason: "CLOCK_SKEW",
            domain: "vicu.trading",
            metadata: ["server_time": "1764403200"]
        )

        let parsed = VicuAuthErrorParser.decodeProtobufErrorInfo(protobuf)
        XCTAssertEqual(
            parsed,
            VicuAuthErrorInfo(reason: .clockSkew, metadata: ["server_time": "1764403200"])
        )
        XCTAssertEqual(parsed?.serverTime, 1_764_403_200)
        XCTAssertTrue(parsed?.canRetryWithFreshSignature == true)
        XCTAssertFalse(parsed?.requiresReauthentication == true)
    }

    func testDecodeProtobufErrorInfoIgnoresForeignDomain() {
        let protobuf = encodeErrorInfo(
            reason: "CLOCK_SKEW",
            domain: "other.example.com",
            metadata: ["server_time": "1764403200"]
        )
        XCTAssertNil(VicuAuthErrorParser.decodeProtobufErrorInfo(protobuf))
    }

    func testParseConnectErrorJSONAndCoordinateClockSkew() throws {
        let localNow: TimeInterval = 1_764_400_000
        let clock = VicuSigningClock(nowProvider: { Date(timeIntervalSince1970: localNow) })
        let store = InMemoryDeviceKeyStore(initialKey: SoftwareDeviceSigningKey())
        let signer = VicuRequestSigner(keyStore: store, clock: clock)
        let coordinator = VicuSigningErrorCoordinator(signer: signer)

        let protobuf = encodeErrorInfo(
            reason: "CLOCK_SKEW",
            domain: "vicu.trading",
            metadata: ["server_time": "1764403200"]
        )
        let connectJSON = """
        {
          "code": "unauthenticated",
          "message": "request signature timestamp is out of range",
          "details": [
            {
              "type": "google.rpc.ErrorInfo",
              "value": "\(protobuf.base64EncodedString())"
            }
          ]
        }
        """

        let action = coordinator.handleErrorResponse(statusCode: 401, body: Data(connectJSON.utf8))
        XCTAssertEqual(
            action,
            .retryWithFreshSignature(
                VicuAuthErrorInfo(reason: .clockSkew, metadata: ["server_time": "1764403200"])
            )
        )
        XCTAssertEqual(clock.signingTimestampSeconds(), 1_764_403_200)
        XCTAssertNotNil(try store.loadSigningKey())
    }

    func testCoordinatorReturnsReauthenticateWithoutPrematurelyWipingKey() throws {
        let store = InMemoryDeviceKeyStore(initialKey: SoftwareDeviceSigningKey())
        let signer = VicuRequestSigner(keyStore: store)
        let coordinator = VicuSigningErrorCoordinator(signer: signer)

        let wsJSON = """
        {
          "error": "session ended, sign in again",
          "reason": "SESSION_ENDED"
        }
        """

        let action = coordinator.handleErrorResponse(statusCode: 401, body: Data(wsJSON.utf8))
        XCTAssertEqual(
            action,
            .reauthenticate(VicuAuthErrorInfo(reason: .sessionEnded, metadata: [:]))
        )
        XCTAssertNotNil(try store.loadSigningKey())
    }

    func testCoordinatorHandlesUnavailableAndNonceReplayed() {
        let store = InMemoryDeviceKeyStore(initialKey: SoftwareDeviceSigningKey())
        let signer = VicuRequestSigner(keyStore: store)
        let coordinator = VicuSigningErrorCoordinator(signer: signer)

        let replayJSON = #"{"reason":"NONCE_REPLAYED"}"#
        XCTAssertEqual(
            coordinator.handleErrorResponse(statusCode: 401, body: Data(replayJSON.utf8)),
            .retryWithFreshSignature(VicuAuthErrorInfo(reason: .nonceReplayed, metadata: [:]))
        )

        let unavailableJSON = #"{"reason":"SIGNATURE_CHECK_UNAVAILABLE"}"#
        XCTAssertEqual(
            coordinator.handleErrorResponse(statusCode: 503, body: Data(unavailableJSON.utf8)),
            .retryLater(VicuAuthErrorInfo(reason: .signatureCheckUnavailable, metadata: [:]))
        )
    }

    private func encodeErrorInfo(reason: String, domain: String, metadata: [String: String]) -> Data {
        var out = Data()
        appendLengthDelimited(field: 1, data: Data(reason.utf8), to: &out)
        appendLengthDelimited(field: 2, data: Data(domain.utf8), to: &out)
        for (key, value) in metadata {
            var entry = Data()
            appendLengthDelimited(field: 1, data: Data(key.utf8), to: &entry)
            appendLengthDelimited(field: 2, data: Data(value.utf8), to: &entry)
            appendLengthDelimited(field: 3, data: entry, to: &out)
        }
        return out
    }

    private func appendLengthDelimited(field: UInt64, data: Data, to output: inout Data) {
        appendVarint((field << 3) | 2, to: &output)
        appendVarint(UInt64(data.count), to: &output)
        output.append(data)
    }

    private func appendVarint(_ value: UInt64, to output: inout Data) {
        var remaining = value
        while remaining >= 0x80 {
            output.append(UInt8((remaining & 0x7F) | 0x80))
            remaining >>= 7
        }
        output.append(UInt8(remaining))
    }
}



final class StaleConnectionRetryTests: XCTestCase {
    private actor ScriptedTransport: APITransport {
        enum Outcome: Sendable {
            case success(statusCode: Int, body: Data)
            case failure(Error)
        }

        private var outcomes: [Outcome]
        private let defaultOutcome: Outcome
        private var gateFirstRequest: Bool
        private var firstStartedContinuation: CheckedContinuation<Void, Never>?
        private var firstGateContinuation: CheckedContinuation<Void, Never>?
        private var firstDidStart = false
        private(set) var requests: [URLRequest] = []

        init(
            outcomes: [Outcome],
            defaultOutcome: Outcome = .success(statusCode: 200, body: Data(#"{"hits":[]}"#.utf8)),
            gateFirstRequest: Bool = false
        ) {
            self.outcomes = outcomes
            self.defaultOutcome = defaultOutcome
            self.gateFirstRequest = gateFirstRequest
        }

        func waitForFirstRequest() async {
            if firstDidStart { return }
            await withCheckedContinuation { continuation in
                firstStartedContinuation = continuation
            }
        }

        func releaseFirstRequest() {
            firstGateContinuation?.resume()
            firstGateContinuation = nil
        }

        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            requests.append(request)
            if gateFirstRequest && requests.count == 1 {
                firstDidStart = true
                firstStartedContinuation?.resume()
                firstStartedContinuation = nil
                await withCheckedContinuation { continuation in
                    firstGateContinuation = continuation
                }
            }
            let outcome = outcomes.isEmpty ? defaultOutcome : outcomes.removeFirst()
            switch outcome {
            case .failure(let error):
                throw error
            case .success(let statusCode, let body):
                let response = HTTPURLResponse(
                    url: request.url ?? URL(string: "https://api.vicu.trading")!,
                    statusCode: statusCode,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!
                return (body, response)
            }
        }
    }

    private func makeSession(now: Date, accessToken: String = "valid-token", refreshToken: String = "valid-refresh") -> VicuSession {
        VicuSession(
            accessToken: accessToken,
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: refreshToken,
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "u-1",
            displayName: "User",
            identities: []
        )
    }

    private func makeStack(
        transport: ScriptedTransport,
        now: Date = Date(timeIntervalSince1970: 1_700_000_000),
        session: VicuSession? = nil
    ) throws -> (
        connect: VicuConnectTransport,
        coordinator: VicuSessionCoordinator,
        sessionStore: InMemoryVicuSessionStore
    ) {
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let signer = VicuRequestSigner(keyStore: keyStore, clock: VicuSigningClock(nowProvider: { now }))
        let sessionStore = InMemoryVicuSessionStore(
            initialSession: session ?? makeSession(now: now)
        )
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            staleConnectionRetryDelays: []
        )
        let connect = VicuConnectTransport(
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator,
            staleConnectionRetryDelays: []
        )
        return (connect, coordinator, sessionStore)
    }

    func testReadRequestIsResignedAndRetriedAfterStaleConnection() async throws {
        let transport = ScriptedTransport(outcomes: [
            .failure(URLError(.networkConnectionLost)),
            .success(statusCode: 200, body: Data(#"{"hits":[]}"#.utf8))
        ])
        let (connect, _, _) = try makeStack(transport: transport)

        let _: SearchCompaniesResponseDTO = try await connect.postRaw(
            path: "vicu.app.v1.CompanyService/SearchCompanies",
            bodyData: Data("{}".utf8),
            auth: .requiredAppSession,
            retryPolicy: .onStaleConnection
        )

        let requests = await transport.requests
        XCTAssertEqual(requests.count, 2)
        let nonces = requests.compactMap { $0.value(forHTTPHeaderField: VicuSignatureSpec.Header.nonce) }
        let signatures = requests.compactMap { $0.value(forHTTPHeaderField: VicuSignatureSpec.Header.signature) }
        XCTAssertEqual(nonces.count, 2)
        XCTAssertEqual(signatures.count, 2)
        XCTAssertNotEqual(nonces[0], nonces[1])
        XCTAssertNotEqual(signatures[0], signatures[1])
    }

    func testReadRequestGivesUpAfterRetryBudget() async throws {
        let transport = ScriptedTransport(
            outcomes: Array(repeating: .failure(URLError(.networkConnectionLost)), count: 10)
        )
        let (connect, _, _) = try makeStack(transport: transport)

        do {
            let _: SearchCompaniesResponseDTO = try await connect.postRaw(
                path: "vicu.app.v1.CompanyService/SearchCompanies",
                bodyData: Data("{}".utf8),
                auth: .requiredAppSession,
                retryPolicy: .onStaleConnection
            )
            XCTFail("expected transport error")
        } catch let error as APIClientError {
            XCTAssertEqual(error, .transport(URLError(.networkConnectionLost)))
        }

        let count = await transport.requests.count
        XCTAssertEqual(count, 1 + VicuConnectTransport.maxStaleConnectionRetries)
    }

    func testDefaultRetryPolicyNeverRetries() async throws {
        let transport = ScriptedTransport(outcomes: [
            .failure(URLError(.networkConnectionLost))
        ])
        let (connect, _, _) = try makeStack(transport: transport)

        do {
            let _: EmptyAPIResponse = try await connect.postRaw(
                path: "vicu.app.v1.TradingService/GetAccount",
                bodyData: Data("{}".utf8),
                auth: .requiredAppSession
            )
            XCTFail("expected transport error")
        } catch let error as APIClientError {
            XCTAssertEqual(error, .transport(URLError(.networkConnectionLost)))
        }

        let count = await transport.requests.count
        XCTAssertEqual(count, 1)
    }

    func testNonStaleTransportErrorsAreNotRetried() async throws {
        for code in [URLError.Code.timedOut, .cannotConnectToHost] {
            let transport = ScriptedTransport(outcomes: [
                .failure(URLError(code)),
                .success(statusCode: 200, body: Data(#"{"hits":[]}"#.utf8))
            ])
            let (connect, _, _) = try makeStack(transport: transport)

            do {
                let _: SearchCompaniesResponseDTO = try await connect.postRaw(
                    path: "vicu.app.v1.CompanyService/SearchCompanies",
                    bodyData: Data("{}".utf8),
                    auth: .requiredAppSession,
                    retryPolicy: .onStaleConnection
                )
                XCTFail("expected transport error for \(code)")
            } catch let error as APIClientError {
                XCTAssertEqual(error, .transport(URLError(code)))
            }

            let count = await transport.requests.count
            XCTAssertEqual(count, 1)
        }
    }

    func testCancellationIsNotRetried() async throws {
        for error in [CancellationError() as Error, URLError(.cancelled) as Error] {
            let transport = ScriptedTransport(outcomes: [
                .failure(error),
                .success(statusCode: 200, body: Data(#"{"hits":[]}"#.utf8))
            ])
            let (connect, _, _) = try makeStack(transport: transport)

            do {
                let _: SearchCompaniesResponseDTO = try await connect.postRaw(
                    path: "vicu.app.v1.CompanyService/SearchCompanies",
                    bodyData: Data("{}".utf8),
                    auth: .requiredAppSession,
                    retryPolicy: .onStaleConnection
                )
                XCTFail("expected cancellation error")
            } catch let apiError as APIClientError {
                XCTAssertEqual(apiError, .cancelled)
            }

            let count = await transport.requests.count
            XCTAssertEqual(count, 1)
        }
    }

    func testStaleConnectionAndSignatureRecoveryDoNotInterfere() async throws {
        let clockSkewBody = Data(#"""
        {"code":"unauthenticated","message":"clock skew","details":[{"type":"google.rpc.ErrorInfo","debug":{"reason":"CLOCK_SKEW","domain":"vicu.trading","metadata":{"server_time":"1700000060"}}}]}
        """#.utf8)
        let transport = ScriptedTransport(outcomes: [
            .failure(URLError(.networkConnectionLost)),
            .success(statusCode: 401, body: clockSkewBody),
            .success(statusCode: 200, body: Data(#"{"hits":[]}"#.utf8))
        ])
        let (connect, _, _) = try makeStack(transport: transport)

        let _: SearchCompaniesResponseDTO = try await connect.postRaw(
            path: "vicu.app.v1.CompanyService/SearchCompanies",
            bodyData: Data("{}".utf8),
            auth: .requiredAppSession,
            retryPolicy: .onStaleConnection
        )

        let requests = await transport.requests
        XCTAssertEqual(requests.count, 3)
        let nonces = requests.compactMap { $0.value(forHTTPHeaderField: VicuSignatureSpec.Header.nonce) }
        XCTAssertEqual(Set(nonces).count, 3)
        XCTAssertEqual(
            requests[2].value(forHTTPHeaderField: VicuSignatureSpec.Header.timestamp),
            "1700000060"
        )
    }

    func testRefreshRetriesAfterStaleConnectionWithFreshNonce() async throws {
        let refreshBody = Data(#"""
        {"tokens":{"accessToken":"at-new","refreshToken":"rt-new"}}
        """#.utf8)
        let transport = ScriptedTransport(outcomes: [
            .failure(URLError(.networkConnectionLost)),
            .success(statusCode: 200, body: refreshBody)
        ])
        let (_, coordinator, sessionStore) = try makeStack(transport: transport)

        let refreshed = try await coordinator.refreshSessionSingleFlight()
        XCTAssertEqual(refreshed.accessToken, "at-new")
        XCTAssertEqual(refreshed.refreshToken, "rt-new")
        XCTAssertEqual(try sessionStore.load()?.refreshToken, "rt-new")

        let requests = await transport.requests
        XCTAssertEqual(requests.count, 2)
        let nonces = requests.compactMap { $0.value(forHTTPHeaderField: VicuSignatureSpec.Header.nonce) }
        XCTAssertEqual(nonces.count, 2)
        XCTAssertNotEqual(nonces[0], nonces[1])

        let exhaustedTransport = ScriptedTransport(
            outcomes: Array(repeating: .failure(URLError(.networkConnectionLost)), count: 10)
        )
        let (_, exhaustedCoordinator, exhaustedStore) = try makeStack(transport: exhaustedTransport)

        do {
            _ = try await exhaustedCoordinator.refreshSessionSingleFlight()
            XCTFail("expected transport error")
        } catch let error as APIClientError {
            XCTAssertEqual(error, .transport(URLError(.networkConnectionLost)))
        }

        let exhaustedCount = await exhaustedTransport.requests.count
        XCTAssertEqual(exhaustedCount, 1 + VicuConnectTransport.maxStaleConnectionRetries)
        XCTAssertEqual(try exhaustedStore.load()?.refreshToken, "valid-refresh")
    }

    func testRefreshDoesNotRetryAfterSessionGenerationChanges() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let transport = ScriptedTransport(
            outcomes: [
                .failure(URLError(.networkConnectionLost)),
                .success(statusCode: 200, body: Data(#"{"tokens":{"accessToken":"at-stale","refreshToken":"rt-stale"}}"#.utf8))
            ],
            gateFirstRequest: true
        )
        let (_, coordinator, sessionStore) = try makeStack(transport: transport, now: now)
        let newSession = VicuSession(
            accessToken: "at-user-b",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt-user-b",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "u-2",
            displayName: "User B",
            identities: []
        )

        let refreshTask = Task {
            try await coordinator.refreshSessionSingleFlight()
        }
        await transport.waitForFirstRequest()
        try await coordinator.saveSession(newSession)
        await transport.releaseFirstRequest()

        do {
            _ = try await refreshTask.value
            XCTFail("expected cancelled error")
        } catch let error as APIClientError {
            XCTAssertEqual(error, .cancelled)
        }

        let count = await transport.requests.count
        XCTAssertEqual(count, 1)
        XCTAssertEqual(try sessionStore.load()?.userID, "u-2")
        XCTAssertEqual(try sessionStore.load()?.refreshToken, "rt-user-b")
    }

    func testTradingClientRetriesReadsButNeverWrites() async throws {
        let readTransport = ScriptedTransport(outcomes: [
            .failure(URLError(.networkConnectionLost)),
            .success(statusCode: 200, body: Data(#"{"account":{"id":"acct-1"}}"#.utf8))
        ])
        let (readConnect, readCoordinator, _) = try makeStack(transport: readTransport)
        let readClient = VicuTradingClient(connect: readConnect, sessionCoordinator: readCoordinator)
        let target = VicuAccountTargetDTO(environment: .live, identityID: "id-1")

        let account = try await readClient.getAccount(target: target)
        XCTAssertEqual(account.id, "acct-1")
        let readCount = await readTransport.requests.count
        XCTAssertEqual(readCount, 2)

        let writeTransport = ScriptedTransport(outcomes: [
            .failure(URLError(.networkConnectionLost)),
            .success(statusCode: 200, body: Data("{}".utf8))
        ])
        let (writeConnect, writeCoordinator, _) = try makeStack(transport: writeTransport)
        let writeClient = VicuTradingClient(connect: writeConnect, sessionCoordinator: writeCoordinator)

        do {
            try await writeClient.cancelOrder(target: target, orderID: "ord-1")
            XCTFail("expected transport error")
        } catch let error as APIClientError {
            XCTAssertEqual(error, .transport(URLError(.networkConnectionLost)))
        }
        let writeCount = await writeTransport.requests.count
        XCTAssertEqual(writeCount, 1)
    }

    func testRefreshRetriesOnTimeoutAndRecoversChainedSignatureErrors() async throws {
        let nonceReplayedBody = Data(#"""
        {"code":"unauthenticated","message":"replayed","details":[{"type":"google.rpc.ErrorInfo","debug":{"reason":"NONCE_REPLAYED","domain":"vicu.trading"}}]}
        """#.utf8)
        let clockSkewBody = Data(#"""
        {"code":"unauthenticated","message":"clock skew","details":[{"type":"google.rpc.ErrorInfo","debug":{"reason":"CLOCK_SKEW","domain":"vicu.trading","metadata":{"server_time":"1700000120"}}}]}
        """#.utf8)
        let refreshOKBody = Data(#"""
        {"tokens":{"accessToken":"at-recovered","refreshToken":"rt-recovered"}}
        """#.utf8)

        let transport = ScriptedTransport(outcomes: [
            .failure(URLError(.timedOut)),
            .success(statusCode: 401, body: nonceReplayedBody),
            .success(statusCode: 401, body: clockSkewBody),
            .success(statusCode: 200, body: refreshOKBody)
        ])
        let (_, coordinator, sessionStore) = try makeStack(transport: transport)

        let refreshed = try await coordinator.refreshSessionSingleFlight()
        XCTAssertEqual(refreshed.accessToken, "at-recovered")
        XCTAssertEqual(refreshed.refreshToken, "rt-recovered")
        XCTAssertEqual(try sessionStore.load()?.refreshToken, "rt-recovered")

        let requests = await transport.requests
        XCTAssertEqual(requests.count, 4)
        let nonces = requests.compactMap { $0.value(forHTTPHeaderField: VicuSignatureSpec.Header.nonce) }
        XCTAssertEqual(Set(nonces).count, 4)
        XCTAssertEqual(requests[3].value(forHTTPHeaderField: VicuSignatureSpec.Header.timestamp), "1700000120")
    }

    func testRefreshPreservesSessionOnNonTerminal401AndClearsOnlyOnConfirmedSessionDeath() async throws {
        let sigInvalidBody = Data(#"""
        {"code":"unauthenticated","message":"invalid signature","details":[{"type":"google.rpc.ErrorInfo","debug":{"reason":"SIGNATURE_INVALID","domain":"vicu.trading"}}]}
        """#.utf8)
        let proxyHTML401 = Data("<html><body>401 Unauthorized</body></html>".utf8)

        let nonTerminalTransport = ScriptedTransport(outcomes: [
            .success(statusCode: 401, body: sigInvalidBody),
            .success(statusCode: 401, body: proxyHTML401)
        ])
        let (_, coordinator, sessionStore) = try makeStack(transport: nonTerminalTransport)

        do {
            _ = try await coordinator.refreshSessionSingleFlight()
            XCTFail("expected connect error for SIGNATURE_INVALID")
        } catch let error as VicuServerError {
            if case .unauthenticatedSession = error {
                XCTFail("SIGNATURE_INVALID must not destroy local session")
            }
        }
        XCTAssertEqual(try sessionStore.load()?.refreshToken, "valid-refresh")
        XCTAssertNotNil(try coordinator.signer.keyStore.loadSigningKey())

        do {
            _ = try await coordinator.refreshSessionSingleFlight()
            XCTFail("expected connect error for proxy HTML 401")
        } catch let error as VicuServerError {
            if case .unauthenticatedSession = error {
                XCTFail("Proxy HTML 401 must not destroy local session")
            }
        }
        XCTAssertEqual(try sessionStore.load()?.refreshToken, "valid-refresh")
        XCTAssertNotNil(try coordinator.signer.keyStore.loadSigningKey())

        XCTAssertFalse(VicuConnectTransport.isPermanentSigningKeyLoss(DeviceKeyError.secureEnclaveUnavailable("busy")))
        XCTAssertFalse(VicuConnectTransport.isPermanentSigningKeyLoss(DeviceKeyError.keychainFailure(-25308)))
        XCTAssertTrue(VicuConnectTransport.isPermanentSigningKeyLoss(DeviceKeyError.missingSigningKey))

        let invalidRefreshBody = Data(#"{"code":"unauthenticated","message":"invalid refresh token"}"#.utf8)
        let deadTransport = ScriptedTransport(outcomes: [
            .success(statusCode: 401, body: invalidRefreshBody)
        ])
        let (_, deadCoordinator, deadStore) = try makeStack(transport: deadTransport)
        do {
            _ = try await deadCoordinator.refreshSessionSingleFlight()
            XCTFail("expected unauthenticatedSession")
        } catch let error as VicuServerError {
            XCTAssertEqual(error, .unauthenticatedSession)
        }
        XCTAssertNil(try deadStore.load())
        XCTAssertNil(try deadCoordinator.signer.keyStore.loadSigningKey())
    }

    func testStaleGenerationSessionEndedDoesNotWipeNewlySavedDeviceKeyAndUnaryRecoversChainedSignatureErrors() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let sessionEndedBody = Data(#"""
        {"code":"unauthenticated","message":"session ended","details":[{"type":"google.rpc.ErrorInfo","debug":{"reason":"SESSION_ENDED","domain":"vicu.trading"}}]}
        """#.utf8)
        let gatedTransport = ScriptedTransport(
            outcomes: [
                .success(statusCode: 401, body: sessionEndedBody)
            ],
            gateFirstRequest: true
        )
        let (connect, coordinator, sessionStore) = try makeStack(transport: gatedTransport, now: now)
        let client = VicuTradingClient(connect: connect, sessionCoordinator: coordinator)
        let target = VicuAccountTargetDTO(environment: .live, identityID: "id-1")

        let inFlightRead = Task {
            try await client.getAccount(target: target)
        }
        await gatedTransport.waitForFirstRequest()

        let pendingNewKey = try coordinator.signer.keyStore.generatePendingKey()
        try pendingNewKey.commit()
        let newKeyID = pendingNewKey.keyID
        let newSession = VicuSession(
            accessToken: "at-gen-2",
            accessExpiresAt: now.addingTimeInterval(3600),
            refreshToken: "rt-gen-2",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "u-2",
            displayName: "User Gen 2",
            identities: []
        )
        try await coordinator.saveSession(newSession)
        await gatedTransport.releaseFirstRequest()

        do {
            _ = try await inFlightRead.value
            XCTFail("expected unauthenticatedSession from stale request")
        } catch let error as VicuServerError {
            XCTAssertEqual(error, .unauthenticatedSession)
        }

        XCTAssertEqual(try sessionStore.load()?.refreshToken, "rt-gen-2")
        XCTAssertEqual(try coordinator.signer.keyStore.loadSigningKey()?.keyID, newKeyID)

        let nonceReplayedBody = Data(#"""
        {"code":"unauthenticated","message":"replayed","details":[{"type":"google.rpc.ErrorInfo","debug":{"reason":"NONCE_REPLAYED","domain":"vicu.trading"}}]}
        """#.utf8)
        let clockSkewBody = Data(#"""
        {"code":"unauthenticated","message":"clock skew","details":[{"type":"google.rpc.ErrorInfo","debug":{"reason":"CLOCK_SKEW","domain":"vicu.trading","metadata":{"server_time":"1700000180"}}}]}
        """#.utf8)
        let chainedUnaryTransport = ScriptedTransport(outcomes: [
            .success(statusCode: 401, body: nonceReplayedBody),
            .success(statusCode: 401, body: clockSkewBody),
            .success(statusCode: 200, body: Data(#"{"account":{"id":"acct-ok"}}"#.utf8))
        ])
        let (chainedConnect, chainedCoordinator, _) = try makeStack(transport: chainedUnaryTransport, now: now)
        let chainedClient = VicuTradingClient(connect: chainedConnect, sessionCoordinator: chainedCoordinator)
        let recoveredAccount = try await chainedClient.getAccount(target: target)
        XCTAssertEqual(recoveredAccount.id, "acct-ok")
    }

    func testPublicRequestSessionEndedDoesNotWipeExistingSessionOrDeviceKey() async throws {
        let sessionEndedBody = Data(#"""
        {"code":"unauthenticated","message":"session ended","details":[{"type":"google.rpc.ErrorInfo","debug":{"reason":"SESSION_ENDED","domain":"vicu.trading"}}]}
        """#.utf8)
        let transport = ScriptedTransport(outcomes: [
            .success(statusCode: 401, body: sessionEndedBody)
        ])
        let (connect, coordinator, sessionStore) = try makeStack(transport: transport)

        do {
            let _: SearchCompaniesResponseDTO = try await connect.postRaw(
                path: "vicu.app.v1.AuthService/SignIn",
                bodyData: Data("{}".utf8),
                auth: .publicUnsigned
            )
            XCTFail("expected connect error")
        } catch let error as VicuServerError {
            XCTAssertNotEqual(error, .unauthenticatedSession)
            XCTAssertEqual(error.statusCode, 401)
        }

        XCTAssertEqual(try sessionStore.load()?.refreshToken, "valid-refresh")
        XCTAssertNotNil(try coordinator.signer.keyStore.loadSigningKey())
        let requestCount = await transport.requests.count
        XCTAssertEqual(requestCount, 1)
    }

    func testOptionalSessionStaleGenerationSessionEndedKeepsNewSession() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let sessionEndedBody = Data(#"""
        {"code":"unauthenticated","message":"session ended","details":[{"type":"google.rpc.ErrorInfo","debug":{"reason":"SESSION_ENDED","domain":"vicu.trading"}}]}
        """#.utf8)
        let gatedTransport = ScriptedTransport(
            outcomes: [
                .success(statusCode: 401, body: sessionEndedBody)
            ],
            gateFirstRequest: true
        )
        let (connect, coordinator, sessionStore) = try makeStack(transport: gatedTransport, now: now)

        let inFlight = Task {
            let _: SearchCompaniesResponseDTO = try await connect.postRaw(
                path: "vicu.app.v1.ThemeService/ListThemes",
                bodyData: Data("{}".utf8),
                auth: .optionalSession
            )
        }
        await gatedTransport.waitForFirstRequest()

        let replacement = VicuSession(
            accessToken: "at-gen-2",
            accessExpiresAt: now.addingTimeInterval(3600),
            refreshToken: "rt-gen-2",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "u-2",
            displayName: "User Gen 2",
            identities: []
        )
        try await coordinator.saveSession(replacement)
        await gatedTransport.releaseFirstRequest()

        do {
            try await inFlight.value
            XCTFail("expected unauthenticatedSession from stale request")
        } catch let error as VicuServerError {
            XCTAssertEqual(error, .unauthenticatedSession)
        }

        XCTAssertEqual(try sessionStore.load()?.refreshToken, "rt-gen-2")
        XCTAssertNotNil(try coordinator.signer.keyStore.loadSigningKey())
    }

    func testSecureEnclaveFailureTrackerNeedsRepeatedFailuresAcrossMinimumSpan() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let tracker = SecureEnclaveFailureTracker(threshold: 3, minimumSpan: 10)

        XCTAssertFalse(tracker.recordFailure(at: start))
        XCTAssertFalse(tracker.recordFailure(at: start.addingTimeInterval(0.01)))
        XCTAssertFalse(tracker.recordFailure(at: start.addingTimeInterval(0.02)))
        XCTAssertFalse(tracker.recordFailure(at: start.addingTimeInterval(9.9)))
        XCTAssertTrue(tracker.recordFailure(at: start.addingTimeInterval(10)))

        tracker.reset()
        XCTAssertFalse(tracker.recordFailure(at: start.addingTimeInterval(11)))
        XCTAssertFalse(tracker.recordFailure(at: start.addingTimeInterval(30)))
        XCTAssertTrue(tracker.recordFailure(at: start.addingTimeInterval(31)))
    }

    func testPersistentSecureEnclaveFailureEndsSessionOnlyInForegroundAfterThreshold() async throws {
        func makeFailingStack(
            isForeground: Bool
        ) throws -> (VicuConnectTransport, InMemoryVicuSessionStore, FlakySecureEnclaveKeyStore, ScriptedTransport) {
            let now = Date(timeIntervalSince1970: 1_700_000_000)
            let keyStore = FlakySecureEnclaveKeyStore()
            try keyStore.generatePendingKey().commit()
            let signer = VicuRequestSigner(keyStore: keyStore, clock: VicuSigningClock(nowProvider: { now }))
            let sessionStore = InMemoryVicuSessionStore(initialSession: makeSession(now: now))
            let transport = ScriptedTransport(outcomes: [])
            let coordinator = VicuSessionCoordinator(
                sessionStore: sessionStore,
                signer: signer,
                transport: transport,
                staleConnectionRetryDelays: [],
                signingKeyFailures: SecureEnclaveFailureTracker(threshold: 3, minimumSpan: 0),
                isForegroundActive: { isForeground }
            )
            let connect = VicuConnectTransport(
                transport: transport,
                signer: signer,
                sessionCoordinator: coordinator,
                staleConnectionRetryDelays: []
            )
            return (connect, sessionStore, keyStore, transport)
        }

        func attempt(_ connect: VicuConnectTransport) async -> Error? {
            do {
                let _: SearchCompaniesResponseDTO = try await connect.postRaw(
                    path: "vicu.app.v1.CompanyService/SearchCompanies",
                    bodyData: Data("{}".utf8),
                    auth: .requiredAppSession
                )
                return nil
            } catch {
                return error
            }
        }

        let (backgroundConnect, backgroundStore, backgroundKeys, _) = try makeFailingStack(isForeground: false)
        backgroundKeys.setUnavailable(true)
        for _ in 0..<5 {
            let error = await attempt(backgroundConnect)
            XCTAssertEqual(error as? DeviceKeyError, .secureEnclaveUnavailable("busy"))
        }
        XCTAssertEqual(try backgroundStore.load()?.refreshToken, "valid-refresh")

        let (connect, sessionStore, keyStore, transport) = try makeFailingStack(isForeground: true)
        keyStore.setUnavailable(true)
        for _ in 0..<2 {
            let error = await attempt(connect)
            XCTAssertEqual(error as? DeviceKeyError, .secureEnclaveUnavailable("busy"))
        }
        XCTAssertEqual(try sessionStore.load()?.refreshToken, "valid-refresh")

        keyStore.setUnavailable(false)
        let recovered = await attempt(connect)
        XCTAssertNil(recovered)
        let sentAfterRecovery = await transport.requests.count
        XCTAssertEqual(sentAfterRecovery, 1)

        keyStore.setUnavailable(true)
        for _ in 0..<2 {
            let error = await attempt(connect)
            XCTAssertEqual(error as? DeviceKeyError, .secureEnclaveUnavailable("busy"))
        }
        XCTAssertEqual(try sessionStore.load()?.refreshToken, "valid-refresh")

        let terminal = await attempt(connect)
        XCTAssertEqual(terminal as? VicuServerError, .unauthenticatedSession)
        XCTAssertNil(try sessionStore.load())
        XCTAssertFalse(keyStore.hasStoredKey)
    }

    func testMarketStreamStaysSuspendedAcrossResetAndReconnectsOnResume() async throws {
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let signer = VicuRequestSigner(keyStore: keyStore)
        let transport = ScriptedTransport(outcomes: [])
        let coordinator = VicuSessionCoordinator(
            sessionStore: InMemoryVicuSessionStore(initialSession: nil),
            signer: signer,
            transport: transport,
            staleConnectionRetryDelays: []
        )
        let connect = VicuConnectTransport(
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator,
            staleConnectionRetryDelays: []
        )
        let client = VicuMarketStreamClient(connect: connect)
        let recorder = ConnectionStatusRecorder()

        client.setSuspended(true)
        client.reset()
        let subscription = client.stream(symbol: "AAPL").subscribe(onNext: { event in
            if case .connection(let status) = event {
                recorder.append(status)
            }
        })
        defer { subscription.dispose() }

        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(recorder.statuses, [.connecting])

        client.setSuspended(false)
        let expectedReconnect = AssetRealtimeConnectionStatus.reconnecting(
            VicuServerError.unauthenticatedSession.localizedDescription
        )
        let deadline = Date().addingTimeInterval(5)
        while !recorder.statuses.contains(expectedReconnect), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(recorder.statuses, [.connecting, .connecting, expectedReconnect])

        client.setSuspended(true)
        client.setSuspended(true)
        XCTAssertEqual(recorder.statuses.last, .disconnected)
        let requestCount = await transport.requests.count
        XCTAssertEqual(requestCount, 0)
    }

    func testSaveSessionResetsSecureEnclaveFailureTrackerAndWebSocketUpgradeEscalates() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let keyStore = FlakySecureEnclaveKeyStore()
        try keyStore.generatePendingKey().commit()
        let signer = VicuRequestSigner(keyStore: keyStore, clock: VicuSigningClock(nowProvider: { now }))
        let sessionStore = InMemoryVicuSessionStore(initialSession: makeSession(now: now))
        let transport = ScriptedTransport(outcomes: [])
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            staleConnectionRetryDelays: [],
            signingKeyFailures: SecureEnclaveFailureTracker(threshold: 3, minimumSpan: 0),
            isForegroundActive: { true }
        )
        let connect = VicuConnectTransport(
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator,
            staleConnectionRetryDelays: []
        )

        keyStore.setUnavailable(true)
        for _ in 0..<2 {
            do {
                _ = try await connect.signedWebSocketUpgradeRequest()
                XCTFail("expected secureEnclaveUnavailable")
            } catch let error as DeviceKeyError {
                XCTAssertEqual(error, .secureEnclaveUnavailable("busy"))
            }
        }
        XCTAssertNotNil(try sessionStore.load())

        try await coordinator.saveSession(makeSession(now: now))
        do {
            _ = try await connect.signedWebSocketUpgradeRequest()
            XCTFail("expected secureEnclaveUnavailable after reset")
        } catch let error as DeviceKeyError {
            XCTAssertEqual(error, .secureEnclaveUnavailable("busy"))
        }
        XCTAssertNotNil(try sessionStore.load())

        do {
            _ = try await connect.signedWebSocketUpgradeRequest()
            XCTFail("expected second secureEnclaveUnavailable")
        } catch let error as DeviceKeyError {
            XCTAssertEqual(error, .secureEnclaveUnavailable("busy"))
        }
        do {
            _ = try await connect.signedWebSocketUpgradeRequest()
            XCTFail("expected unauthenticatedSession on third foreground failure")
        } catch let error as VicuServerError {
            XCTAssertEqual(error, .unauthenticatedSession)
        }
        XCTAssertNil(try sessionStore.load())
        XCTAssertFalse(keyStore.hasStoredKey)
    }

    func testOptionalSessionFallsBackToUnsignedWhenSigningFailsAndIgnoresReauthenticateWithoutAuth() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let sessionEndedBody = Data(#"""
        {"code":"unauthenticated","message":"session ended","details":[{"type":"google.rpc.ErrorInfo","debug":{"reason":"SESSION_ENDED","domain":"vicu.trading"}}]}
        """#.utf8)
        let keyStore = FlakySecureEnclaveKeyStore()
        try keyStore.generatePendingKey().commit()
        keyStore.setUnavailable(true)
        let signer = VicuRequestSigner(keyStore: keyStore, clock: VicuSigningClock(nowProvider: { now }))
        let sessionStore = InMemoryVicuSessionStore(initialSession: makeSession(now: now))
        let transport = ScriptedTransport(outcomes: [
            .success(statusCode: 401, body: sessionEndedBody)
        ])
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            staleConnectionRetryDelays: []
        )
        let connect = VicuConnectTransport(
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator,
            staleConnectionRetryDelays: []
        )

        do {
            let _: SearchCompaniesResponseDTO = try await connect.postRaw(
                path: "vicu.app.v1.ThemeService/ListThemes",
                bodyData: Data("{}".utf8),
                auth: .optionalSession
            )
            XCTFail("expected connect error")
        } catch let error as VicuServerError {
            XCTAssertNotEqual(error, .unauthenticatedSession)
            XCTAssertEqual(error.statusCode, 401)
        }

        let requests = await transport.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertNil(requests.first?.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(try sessionStore.load()?.refreshToken, "valid-refresh")
        XCTAssertTrue(keyStore.hasStoredKey)
    }

    func testRefreshRetries409AbortedRotation() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let conflictBody = Data(#"{"code":"aborted","message":"rotation in progress"}"#.utf8)
        let refreshOKBody = Data(#"""
        {"tokens":{"accessToken":"at-after-409","refreshToken":"rt-after-409"}}
        """#.utf8)

        let transport = ScriptedTransport(outcomes: [
            .success(statusCode: 409, body: conflictBody),
            .success(statusCode: 200, body: refreshOKBody)
        ])
        let (_, coordinator, sessionStore) = try makeStack(transport: transport, now: now)

        let refreshed = try await coordinator.refreshSessionSingleFlight()
        XCTAssertEqual(refreshed.accessToken, "at-after-409")
        XCTAssertEqual(refreshed.refreshToken, "rt-after-409")
        XCTAssertEqual(try sessionStore.load()?.refreshToken, "rt-after-409")
        let requestCount = await transport.requests.count
        XCTAssertEqual(requestCount, 2)
    }

    func testRefreshContinuesWithNewTokenWhen401MeetsExpiredExternallyRotatedSession() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let invalidRefreshBody = Data(#"{"code":"unauthenticated","message":"invalid refresh token"}"#.utf8)
        let refreshOKBody = Data(#"""
        {"tokens":{"accessToken":"at-final","refreshToken":"rt-final"}}
        """#.utf8)

        let gatedTransport = ScriptedTransport(
            outcomes: [
                .success(statusCode: 401, body: invalidRefreshBody),
                .success(statusCode: 200, body: refreshOKBody)
            ],
            gateFirstRequest: true
        )
        let (_, coordinator, sessionStore) = try makeStack(transport: gatedTransport, now: now)

        let refreshTask = Task {
            try await coordinator.refreshSessionSingleFlight()
        }
        await gatedTransport.waitForFirstRequest()

        let externallyRotatedExpired = VicuSession(
            accessToken: "at-ext-expired",
            accessExpiresAt: now.addingTimeInterval(-30),
            refreshToken: "rt-external-2",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "u-1",
            displayName: "User",
            identities: []
        )
        try sessionStore.save(externallyRotatedExpired)
        await gatedTransport.releaseFirstRequest()

        let refreshed = try await refreshTask.value
        XCTAssertEqual(refreshed.accessToken, "at-final")
        XCTAssertEqual(refreshed.refreshToken, "rt-final")
        let requests = await gatedTransport.requests
        XCTAssertEqual(requests.count, 2)
        let lastBody = try XCTUnwrap(requests.last?.httpBody)
        let lastJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: lastBody) as? [String: String])
        XCTAssertEqual(lastJSON["refreshToken"], "rt-external-2")
    }
}

private final class ConnectionStatusRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [AssetRealtimeConnectionStatus] = []

    var statuses: [AssetRealtimeConnectionStatus] {
        lock.withLock { storage }
    }

    func append(_ status: AssetRealtimeConnectionStatus) {
        lock.withLock { storage.append(status) }
    }
}

private final class FlakySecureEnclaveKeyStore: DeviceKeyStoring, @unchecked Sendable {
    private let inner = InMemoryDeviceKeyStore()
    private let lock = NSLock()
    private var isUnavailable = false

    var hasStoredKey: Bool {
        (try? inner.loadSigningKey()) != nil
    }

    func setUnavailable(_ unavailable: Bool) {
        lock.withLock { isUnavailable = unavailable }
    }

    func generatePendingKey() throws -> PendingDeviceKey {
        try inner.generatePendingKey()
    }

    func loadSigningKey() throws -> (any DeviceSigningKey)? {
        if lock.withLock({ isUnavailable }) {
            throw DeviceKeyError.secureEnclaveUnavailable("busy")
        }
        return try inner.loadSigningKey()
    }

    func clear() throws {
        try inner.clear()
    }
}
