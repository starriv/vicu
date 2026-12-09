import Foundation

/// Recommended recovery action after inspecting a `vicu-server` signing/auth error response.
enum VicuSigningRecoveryAction: Equatable, Sendable {
    /// Clock offset was updated (for `CLOCK_SKEW`) or nonce collided (`NONCE_REPLAYED`);
    /// caller should re-sign with fresh headers and retry once.
    case retryWithFreshSignature(VicuAuthErrorInfo)

    /// Session ended or device binding is missing; local device key has been cleared
    /// and caller must prompt the user to sign in again.
    case reauthenticate(VicuAuthErrorInfo)

    /// Server temporarily cannot verify nonces (`SIGNATURE_CHECK_UNAVAILABLE`);
    /// caller may re-sign and retry after backoff.
    case retryLater(VicuAuthErrorInfo)

    /// Client bug or unexpected auth error (`SIGNATURE_MISSING`, `SIGNATURE_INVALID`).
    case fail(VicuAuthErrorInfo)

    /// Response did not carry a recognized `vicu.trading` signing error.
    case none
}

/// Applies `VICU-SIG-V1` section 6.2 & 6.3 side effects (clock offset correction and
/// device key cleanup) and returns the recommended recovery action.
struct VicuSigningErrorCoordinator: Sendable {
    let signer: VicuRequestSigner

    init(signer: VicuRequestSigner) {
        self.signer = signer
    }

    func handleErrorResponse(statusCode: Int, body: Data) -> VicuSigningRecoveryAction {
        guard statusCode == 401 || statusCode == 503,
              let info = VicuAuthErrorParser.parseHTTPResponseBody(body)
        else {
            return .none
        }
        return handle(info)
    }

    func handle(_ info: VicuAuthErrorInfo) -> VicuSigningRecoveryAction {
        switch info.reason {
        case .clockSkew:
            if let serverTime = info.serverTime {
                signer.clock.correctClock(serverUnixSeconds: serverTime)
            }
            return .retryWithFreshSignature(info)

        case .nonceReplayed:
            return .retryWithFreshSignature(info)

        case .deviceBindingRequired, .sessionEnded:
            try? signer.keyStore.clear()
            return .reauthenticate(info)

        case .signatureCheckUnavailable:
            return .retryLater(info)

        case .signatureMissing, .signatureInvalid:
            return .fail(info)
        }
    }
}
