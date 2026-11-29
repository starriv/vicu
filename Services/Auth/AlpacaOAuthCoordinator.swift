import AuthenticationServices
import Foundation
import UIKit

enum AlpacaOAuthWebResult: Sendable, Equatable {
    case authorized(code: String, state: String)
    case cancelled
}

enum AlpacaOAuthError: LocalizedError, Equatable, Sendable {
    case invalidCallbackURL
    case stateMismatch
    case missingAuthorizationCode
    case sessionStartFailed
    case providerError(String)

    var errorDescription: String? {
        errorDescription(locale: AppLocale.current)
    }

    func errorDescription(locale: Locale) -> String {
        switch self {
        case .invalidCallbackURL:
            L10n.VicuOAuth.invalidAuthorizeURL(locale: locale)
        case .missingAuthorizationCode:
            L10n.VicuOAuth.missingCodeError(locale: locale)
        case .stateMismatch:
            L10n.VicuOAuth.stateMismatchError(locale: locale)
        case .sessionStartFailed:
            L10n.VicuOAuth.sessionStartFailedError(locale: locale)
        case .providerError(let message):
            message
        }
    }
}

@MainActor
protocol AlpacaOAuthCoordinating: Sendable {
    func authenticate(authorizeURL: URL, expectedState: String) async throws -> AlpacaOAuthWebResult
}

@MainActor
final class NoopAlpacaOAuthCoordinator: AlpacaOAuthCoordinating {
    func authenticate(authorizeURL: URL, expectedState: String) async throws -> AlpacaOAuthWebResult {
        .cancelled
    }
}

/// Presents `ASWebAuthenticationSession` for Alpaca OAuth 2.0 authorization (`docs/broker-abstraction-and-oauth.md` §5.2).
@MainActor
final class AlpacaOAuthCoordinator: NSObject, AlpacaOAuthCoordinating, ASWebAuthenticationPresentationContextProviding {
    private var activeSession: ASWebAuthenticationSession?

    func authenticate(authorizeURL: URL, expectedState: String) async throws -> AlpacaOAuthWebResult {
        activeSession?.cancel()
        activeSession = nil

        let callbackScheme = Self.resolvedCallbackScheme(from: authorizeURL)

        return try await withCheckedThrowingContinuation { continuation in
            // Filled in right after creation so the completion can tell whether it still owns `activeSession`.
            weak var ownSession: ASWebAuthenticationSession?
            let session = ASWebAuthenticationSession(
                url: authorizeURL,
                callback: .customScheme(callbackScheme)
            ) { [weak self] callbackURL, error in
                Task { @MainActor in
                    // A cancelled older session completes after a newer one started:
                    // only clear the reference when it is still this session's.
                    if let self, let ownSession, self.activeSession === ownSession {
                        self.activeSession = nil
                    }

                    if let authError = error as? ASWebAuthenticationSessionError,
                       authError.code == .canceledLogin {
                        continuation.resume(returning: .cancelled)
                        return
                    }

                    if let error {
                        continuation.resume(throwing: error)
                        return
                    }

                    guard let callbackURL else {
                        continuation.resume(throwing: AlpacaOAuthError.invalidCallbackURL)
                        return
                    }

                    do {
                        let parsed = try Self.parseCallbackURL(callbackURL, expectedState: expectedState)
                        continuation.resume(returning: parsed)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }

            ownSession = session
            session.prefersEphemeralWebBrowserSession = false
            session.presentationContextProvider = self
            self.activeSession = session

            if !session.start() {
                self.activeSession = nil
                continuation.resume(throwing: AlpacaOAuthError.sessionStartFailed)
            }
        }
    }

    nonisolated static func resolvedCallbackScheme(from authorizeURL: URL) -> String {
        if let components = URLComponents(url: authorizeURL, resolvingAgainstBaseURL: false),
           let redirectURI = components.queryItems?.first(where: { $0.name == "redirect_uri" })?.value,
           let redirectComponents = URLComponents(string: redirectURI),
           let scheme = redirectComponents.scheme?.trimmingCharacters(in: .whitespacesAndNewlines),
           !scheme.isEmpty,
           scheme != "http",
           scheme != "https" {
            return scheme
        }
        return APIPaths.VicuServer.defaultCallbackScheme
    }

    nonisolated static func parseCallbackURL(_ callbackURL: URL, expectedState: String) throws -> AlpacaOAuthWebResult {
        guard let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false) else {
            throw AlpacaOAuthError.invalidCallbackURL
        }

        let queryItems = components.queryItems ?? []
        if let oauthError = queryItems.first(where: { $0.name == "error" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !oauthError.isEmpty {
            if oauthError == "access_denied" {
                return .cancelled
            }
            let description = queryItems.first(where: { $0.name == "error_description" })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw AlpacaOAuthError.providerError(description?.isEmpty == false ? description! : oauthError)
        }

        guard let returnedState = queryItems.first(where: { $0.name == "state" })?.value,
              returnedState == expectedState
        else {
            throw AlpacaOAuthError.stateMismatch
        }

        guard let code = queryItems.first(where: { $0.name == "code" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !code.isEmpty
        else {
            throw AlpacaOAuthError.missingAuthorizationCode
        }

        return .authorized(code: code, state: returnedState)
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let foregroundScenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive }

        for scene in foregroundScenes {
            if let keyWindow = scene.windows.first(where: \.isKeyWindow) {
                return keyWindow
            }
            if let firstWindow = scene.windows.first {
                return firstWindow
            }
        }

        if let anyScene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            return ASPresentationAnchor(windowScene: anyScene)
        }
        return ASPresentationAnchor()
    }
}
