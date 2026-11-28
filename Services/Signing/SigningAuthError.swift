import Foundation

/// Authentication and request-signing error reasons returned by `vicu-server`
/// in `google.rpc.ErrorInfo` (`domain = "vicu.trading"`) and WebSocket JSON error bodies
/// (`docs/request-signing.md` section 6.2).
enum VicuAuthErrorReason: String, CaseIterable, Equatable, Sendable {
    case signatureMissing = "SIGNATURE_MISSING"
    case signatureInvalid = "SIGNATURE_INVALID"
    case clockSkew = "CLOCK_SKEW"
    case nonceReplayed = "NONCE_REPLAYED"
    case deviceBindingRequired = "DEVICE_BINDING_REQUIRED"
    case sessionEnded = "SESSION_ENDED"
    case signatureCheckUnavailable = "SIGNATURE_CHECK_UNAVAILABLE"
}

/// Parsed `vicu.trading` authentication error detail.
struct VicuAuthErrorInfo: Equatable, Sendable {
    static let errorDomain = "vicu.trading"
    static let errorInfoType = "google.rpc.ErrorInfo"
    static let serverTimeMetadataKey = "server_time"

    let reason: VicuAuthErrorReason
    let metadata: [String: String]

    /// Server Unix timestamp in seconds when `reason == .clockSkew`.
    var serverTime: Int64? {
        guard let raw = metadata[Self.serverTimeMetadataKey] else { return nil }
        return Int64(raw)
    }

    /// `true` when the client must delete the local device key and prompt re-authentication.
    var requiresReauthentication: Bool {
        switch reason {
        case .deviceBindingRequired, .sessionEnded:
            true
        case .signatureMissing, .signatureInvalid, .clockSkew, .nonceReplayed, .signatureCheckUnavailable:
            false
        }
    }

    /// `true` when re-signing with a fresh timestamp/nonce can recover the request.
    var canRetryWithFreshSignature: Bool {
        switch reason {
        case .clockSkew, .nonceReplayed:
            true
        case .signatureMissing, .signatureInvalid, .deviceBindingRequired, .sessionEnded, .signatureCheckUnavailable:
            false
        }
    }
}

/// Parses `google.rpc.ErrorInfo` details from ConnectRPC JSON error responses,
/// raw protobuf `ErrorInfo` bytes, or WebSocket upgrade JSON error payloads.
enum VicuAuthErrorParser {
    private struct ConnectErrorResponse: Decodable {
        struct Detail: Decodable {
            struct DebugInfo: Decodable {
                let reason: String?
                let domain: String?
                let metadata: [String: String]?
            }

            let type: String
            let value: String?
            let debug: DebugInfo?
        }

        let details: [Detail]?
    }

    private struct WebSocketErrorResponse: Decodable {
        let reason: String?
        let metadata: [String: String]?
    }

    /// Parses either a ConnectRPC JSON error response or a WebSocket upgrade JSON error body.
    static func parseHTTPResponseBody(_ data: Data) -> VicuAuthErrorInfo? {
        guard !data.isEmpty else { return nil }

        if let connect = try? JSONDecoder().decode(ConnectErrorResponse.self, from: data),
           let details = connect.details {
            for detail in details where detail.type == VicuAuthErrorInfo.errorInfoType
                || detail.type == "type.googleapis.com/\(VicuAuthErrorInfo.errorInfoType)" {
                if let value = detail.value,
                   let bytes = decodeBase64Flexible(value),
                   let parsed = decodeProtobufErrorInfo(bytes) {
                    return parsed
                }
                if let debug = detail.debug,
                   debug.domain == VicuAuthErrorInfo.errorDomain,
                   let rawReason = debug.reason,
                   let reason = VicuAuthErrorReason(rawValue: rawReason) {
                    return VicuAuthErrorInfo(reason: reason, metadata: debug.metadata ?? [:])
                }
            }
        }

        if let ws = try? JSONDecoder().decode(WebSocketErrorResponse.self, from: data),
           let rawReason = ws.reason,
           let reason = VicuAuthErrorReason(rawValue: rawReason) {
            return VicuAuthErrorInfo(reason: reason, metadata: ws.metadata ?? [:])
        }

        return nil
    }

    /// Decodes a raw `google.rpc.ErrorInfo` protobuf message:
    /// - field 1 (length-delimited): `reason` (string)
    /// - field 2 (length-delimited): `domain` (string)
    /// - field 3 (length-delimited): `metadata` (`map<string, string>` entries with key=1, value=2)
    static func decodeProtobufErrorInfo(_ data: Data) -> VicuAuthErrorInfo? {
        var reader = ProtobufWireReader(data: data)
        var rawReason = ""
        var domain = ""
        var metadata: [String: String] = [:]

        while !reader.isAtEnd {
            guard let (fieldNumber, wireType) = reader.readTag() else {
                return nil
            }
            switch (fieldNumber, wireType) {
            case (1, 2):
                guard let value = reader.readString() else { return nil }
                rawReason = value
            case (2, 2):
                guard let value = reader.readString() else { return nil }
                domain = value
            case (3, 2):
                guard let entryData = reader.readBytes() else { return nil }
                var entryReader = ProtobufWireReader(data: entryData)
                var key = ""
                var value = ""
                while !entryReader.isAtEnd {
                    guard let (entryField, entryWire) = entryReader.readTag() else {
                        return nil
                    }
                    switch (entryField, entryWire) {
                    case (1, 2):
                        guard let k = entryReader.readString() else { return nil }
                        key = k
                    case (2, 2):
                        guard let v = entryReader.readString() else { return nil }
                        value = v
                    default:
                        guard entryReader.skip(wireType: entryWire) else { return nil }
                    }
                }
                metadata[key] = value
            default:
                guard reader.skip(wireType: wireType) else { return nil }
            }
        }

        guard domain == VicuAuthErrorInfo.errorDomain,
              let reason = VicuAuthErrorReason(rawValue: rawReason)
        else {
            return nil
        }

        return VicuAuthErrorInfo(reason: reason, metadata: metadata)
    }

    private static func decodeBase64Flexible(_ string: String) -> Data? {
        if let standard = Data(base64Encoded: string) {
            return standard
        }
        var padded = string
        let remainder = padded.count % 4
        if remainder == 2 {
            padded.append("==")
        } else if remainder == 3 {
            padded.append("=")
        }
        if let standardPadded = Data(base64Encoded: padded) {
            return standardPadded
        }
        return Data(vicuBase64URLEncoded: string)
    }
}

// MARK: - Minimal Protobuf Wire Reader

private struct ProtobufWireReader {
    private let bytes: [UInt8]
    private var offset: Int = 0

    init(data: Data) {
        self.bytes = Array(data)
    }

    var isAtEnd: Bool {
        offset >= bytes.count
    }

    mutating func readTag() -> (fieldNumber: UInt64, wireType: UInt64)? {
        guard let tag = readVarint() else { return nil }
        let wireType = tag & 0x07
        let fieldNumber = tag >> 3
        guard fieldNumber > 0 else { return nil }
        return (fieldNumber, wireType)
    }

    mutating func readVarint() -> UInt64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while offset < bytes.count, shift < 64 {
            let byte = bytes[offset]
            offset += 1
            result |= UInt64(byte & 0x7F) << shift
            if (byte & 0x80) == 0 {
                return result
            }
            shift += 7
        }
        return nil
    }

    mutating func readBytes() -> Data? {
        guard let lengthValue = readVarint(),
              let length = Int(exactly: lengthValue),
              length >= 0,
              offset + length <= bytes.count
        else {
            return nil
        }
        let slice = Data(bytes[offset..<(offset + length)])
        offset += length
        return slice
    }

    mutating func readString() -> String? {
        guard let data = readBytes() else { return nil }
        return String(data: data, encoding: .utf8)
    }

    mutating func skip(wireType: UInt64) -> Bool {
        switch wireType {
        case 0: // Varint
            return readVarint() != nil
        case 1: // 64-bit
            guard offset + 8 <= bytes.count else { return false }
            offset += 8
            return true
        case 2: // Length-delimited
            return readBytes() != nil
        case 5: // 32-bit
            guard offset + 4 <= bytes.count else { return false }
            offset += 4
            return true
        default:
            return false
        }
    }
}
