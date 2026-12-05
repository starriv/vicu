import CryptoKit
import Foundation
import XCTest
@testable import vicu

final class RequestSigningTests: XCTestCase {
    // MARK: - Official VICU-SIG-V1 Test Vector (vicu-server/docs/request-signing.md §5.5)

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

    // MARK: - Cryptographic Verification & Key Format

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

    // MARK: - Device Key Lifecycle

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

    // MARK: - Request Target, Bearer Extraction & Edge Cases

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

    // MARK: - Clock Skew & Nonce Uniqueness

    func testClockSkewCorrectionAdjustsSigningTimestamp() {
        let localTime: TimeInterval = 1_700_000_000
        let clock = VicuSigningClock(nowProvider: { Date(timeIntervalSince1970: localTime) })

        XCTAssertEqual(clock.signingTimestampSeconds(), 1_700_000_000)

        clock.correctClock(serverUnixSeconds: 1_700_000_600)
        XCTAssertEqual(clock.signingTimestampSeconds(), 1_700_000_600)

        // Non-positive timestamps are ignored.
        clock.correctClock(serverUnixSeconds: 0)
        XCTAssertEqual(clock.signingTimestampSeconds(), 1_700_000_600)

        clock.reset()
        XCTAssertEqual(clock.signingTimestampSeconds(), 1_700_000_000)
    }

    // MARK: - Interceptor

    func testInterceptorPassthroughAndStrictModes() async throws {
        let store = InMemoryDeviceKeyStore()
        let signer = VicuRequestSigner(keyStore: store)
        let req = URLRequest(url: URL(string: "https://api.vicu.trading/vicu.auth.v1.AuthService/LoginWithAlpacaKey")!)

        let optionalInterceptor = VicuRequestSigningInterceptor(signer: signer, requireSigningKey: false)
        let unsigned = try await optionalInterceptor.adapt(req)
        XCTAssertNil(unsigned.value(forHTTPHeaderField: VicuSignatureSpec.Header.signature))

        let strictInterceptor = VicuRequestSigningInterceptor(signer: signer, requireSigningKey: true)
        do {
            _ = try await strictInterceptor.adapt(req)
            XCTFail("Expected missingSigningKey error")
        } catch let error as VicuRequestSigningError {
            XCTAssertEqual(error, .missingSigningKey)
        }

        let pending = try store.generatePendingKey()
        try pending.commit()

        let firstSigned = try await optionalInterceptor.adapt(req)
        let secondSigned = try await optionalInterceptor.adapt(req)

        let firstNonce = try XCTUnwrap(firstSigned.value(forHTTPHeaderField: VicuSignatureSpec.Header.nonce))
        let secondNonce = try XCTUnwrap(secondSigned.value(forHTTPHeaderField: VicuSignatureSpec.Header.nonce))
        XCTAssertNotEqual(firstNonce, secondNonce)
    }

    func testOptionalInterceptorClearsCorruptKeyAndPassesThrough() async throws {
        let store = CorruptDeviceKeyStore()
        let signer = VicuRequestSigner(keyStore: store)
        let req = URLRequest(url: URL(string: "https://api.vicu.trading/vicu.auth.v1.AuthService/LoginWithAlpacaKey")!)

        let unsigned = try await VicuRequestSigningInterceptor(signer: signer, requireSigningKey: false).adapt(req)
        XCTAssertNil(unsigned.value(forHTTPHeaderField: VicuSignatureSpec.Header.signature))
        XCTAssertTrue(store.didClear)
    }

    // MARK: - ErrorInfo Protobuf / Connect JSON / WebSocket Error Parsing & Coordinator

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

    func testCoordinatorClearsKeyOnSessionEndedWebSocketError() throws {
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
        XCTAssertNil(try store.loadSigningKey())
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

    // MARK: - Protobuf Test Encoder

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

/// Simulates a Keychain envelope that can no longer be reconstructed (e.g. lost Secure Enclave key).
private final class CorruptDeviceKeyStore: DeviceKeyStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var cleared = false

    var didClear: Bool { lock.withLock { cleared } }

    func generatePendingKey() throws -> PendingDeviceKey {
        let key = SoftwareDeviceSigningKey()
        return PendingDeviceKey(key: key) {}
    }

    func loadSigningKey() throws -> (any DeviceSigningKey)? {
        if lock.withLock({ cleared }) {
            return nil
        }
        throw DeviceKeyError.invalidStoredKey
    }

    func clear() throws {
        lock.withLock { cleared = true }
    }
}
