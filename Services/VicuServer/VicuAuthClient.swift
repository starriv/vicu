import Foundation

struct VicuTokenPairDTO: Decodable, Sendable {
    let accessToken: String
    let accessExpiresAt: String?
    let refreshToken: String
    let refreshExpiresAt: String?

    enum CodingKeys: String, CodingKey {
        case accessToken
        case accessExpiresAt
        case refreshToken
        case refreshExpiresAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accessToken = try container.decodeIfPresent(String.self, forKey: .accessToken) ?? ""
        accessExpiresAt = try container.decodeIfPresent(String.self, forKey: .accessExpiresAt)
        refreshToken = try container.decodeIfPresent(String.self, forKey: .refreshToken) ?? ""
        refreshExpiresAt = try container.decodeIfPresent(String.self, forKey: .refreshExpiresAt)
    }

    func resolvedAccessExpiresAt(fallbackNow: Date = Date()) -> Date {
        VicuProtoJSON.parseTimestamp(accessExpiresAt) ?? fallbackNow.addingTimeInterval(9 * 60)
    }

    func resolvedRefreshExpiresAt(fallbackNow: Date = Date()) -> Date {
        VicuProtoJSON.parseTimestamp(refreshExpiresAt) ?? fallbackNow.addingTimeInterval(30 * 24 * 3600)
    }
}

struct VicuIdentityDTO: Decodable, Sendable {
    let id: String
    let provider: String
    let subject: String
    let env: String
    let label: String
    let createdAt: String?
    let lastLoginAt: String?
    let oauthConnected: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case provider
        case subject
        case env
        case label
        case createdAt
        case lastLoginAt
        case oauthConnected
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        provider = try container.decodeIfPresent(String.self, forKey: .provider) ?? "alpaca"
        subject = try container.decodeIfPresent(String.self, forKey: .subject) ?? ""
        env = try container.decodeIfPresent(String.self, forKey: .env) ?? ""
        label = try container.decodeIfPresent(String.self, forKey: .label) ?? ""
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt)
        lastLoginAt = try container.decodeIfPresent(String.self, forKey: .lastLoginAt)
        oauthConnected = try container.decodeIfPresent(Bool.self, forKey: .oauthConnected) ?? false
    }

    func toLinkedIdentity(fallbackDate: Date = Date()) -> VicuLinkedIdentity {
        let parsedCreated = VicuProtoJSON.parseTimestamp(createdAt) ?? fallbackDate
        let parsedLastLogin = VicuProtoJSON.parseTimestamp(lastLoginAt) ?? parsedCreated
        return VicuLinkedIdentity(
            id: id,
            provider: provider,
            subject: subject,
            env: env,
            label: label,
            createdAt: parsedCreated,
            lastLoginAt: parsedLastLogin,
            oauthConnected: oauthConnected
        )
    }
}

struct VicuUserDTO: Decodable, Sendable {
    let id: String
    let displayName: String
    let status: String
    let identities: [VicuIdentityDTO]

    enum CodingKeys: String, CodingKey {
        case id
        case displayName
        case status
        case identities
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        displayName = try container.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? "active"
        identities = try container.decodeIfPresent([VicuIdentityDTO].self, forKey: .identities) ?? []
    }

    func toLinkedIdentities() -> [VicuLinkedIdentity] {
        identities.map { $0.toLinkedIdentity() }
    }
}

struct AlpacaOAuthStartChallenge: Sendable, Equatable {
    let authorizeURL: URL
    let state: String
}

/// An account a user can connect over OAuth: a broker and, where the broker has more than one, the environment.
enum BrokerOAuthTarget: Sendable, Equatable, Hashable {
    case alpaca(TradeEnvironment)
    case longbridge

    var provider: BrokerProvider {
        switch self {
        case .alpaca:
            .alpaca
        case .longbridge:
            .longbridge
        }
    }

    /// Longbridge OAuth only reaches real accounts.
    var environment: TradeEnvironment {
        switch self {
        case .alpaca(let environment):
            environment
        case .longbridge:
            .live
        }
    }

    init(provider: BrokerProvider, environment: TradeEnvironment) {
        switch provider {
        case .alpaca:
            self = .alpaca(environment)
        case .longbridge:
            self = .longbridge
        }
    }
}

protocol VicuAuthServicing: Sendable {
    func startAlpacaOAuth(environment: TradeEnvironment) async throws -> AlpacaOAuthStartChallenge
    func loginWithAlpacaOAuth(code: String, state: String, deviceName: String) async throws -> VicuSession
    func startLinkAlpacaOAuth(environment: TradeEnvironment) async throws -> AlpacaOAuthStartChallenge
    func linkAlpacaOAuth(code: String, state: String) async throws -> VicuSession
    /// Starts sign-in with a broker served by the generic broker OAuth RPCs (every broker except Alpaca).
    func startBrokerOAuth(provider: BrokerProvider) async throws -> AlpacaOAuthStartChallenge
    func loginWithBrokerOAuth(provider: BrokerProvider, code: String, state: String, deviceName: String) async throws -> VicuSession
    func startLinkBrokerOAuth(provider: BrokerProvider) async throws -> AlpacaOAuthStartChallenge
    func linkBrokerOAuth(provider: BrokerProvider, code: String, state: String) async throws -> VicuSession
    func fetchCurrentUser() async throws -> VicuSession
    func unlinkIdentity(identityID: String) async throws -> VicuSession
    func deleteAccount() async throws
    func logout() async
}

/// Client for `vicu.auth.v1.AuthService`.
struct VicuAuthClient: VicuAuthServicing {
    private struct StartOAuthRequest: Encodable, Sendable {
        let env: String
    }

    private struct StartOAuthResponse: Decodable, Sendable {
        let authorizeUrl: String?
        let state: String?
    }

    private struct LoginWithAlpacaOAuthRequest: Encodable, Sendable {
        let code: String
        let state: String
        let deviceName: String
        let devicePublicKey: String
    }

    private struct LoginWithAlpacaOAuthResponse: Decodable, Sendable {
        let tokens: VicuTokenPairDTO?
        let user: VicuUserDTO?
        let created: Bool?
    }

    private struct LinkAlpacaOAuthRequest: Encodable, Sendable {
        let code: String
        let state: String
    }

    private struct StartBrokerOAuthRequest: Encodable, Sendable {
        let broker: String
    }

    private struct LoginWithBrokerOAuthRequest: Encodable, Sendable {
        let broker: String
        let code: String
        let state: String
        let deviceName: String
        let devicePublicKey: String
    }

    private struct LinkBrokerOAuthRequest: Encodable, Sendable {
        let broker: String
        let code: String
        let state: String
    }

    private struct UserEnvelopeResponse: Decodable, Sendable {
        let user: VicuUserDTO?
    }

    private struct UnlinkIdentityRequest: Encodable, Sendable {
        let identityId: String
    }

    private struct DeleteAccountRequest: Encodable, Sendable {
        let confirmation: String
    }

    private struct LogoutRequest: Encodable, Sendable {
        let refreshToken: String?
    }

    private struct EmptyRequest: Encodable, Sendable {}

    let connect: VicuConnectTransport
    let keyStore: any DeviceKeyStoring
    let sessionCoordinator: VicuSessionCoordinator

    init(
        connect: VicuConnectTransport,
        keyStore: any DeviceKeyStoring,
        sessionCoordinator: VicuSessionCoordinator
    ) {
        self.connect = connect
        self.keyStore = keyStore
        self.sessionCoordinator = sessionCoordinator
    }

    func startAlpacaOAuth(environment: TradeEnvironment) async throws -> AlpacaOAuthStartChallenge {
        let response: StartOAuthResponse = try await connect.post(
            path: APIPaths.VicuServer.Auth.startAlpacaOAuth,
            body: StartOAuthRequest(env: Self.protoAlpacaEnv(for: environment)),
            auth: .publicUnsigned
        )
        return try Self.makeChallenge(from: response)
    }

    func loginWithAlpacaOAuth(code: String, state: String, deviceName: String) async throws -> VicuSession {
        // Every sign-in MUST generate a brand-new P-256 device key and commit it only after server acceptance.
        let pendingKey = try keyStore.generatePendingKey()
        let request = LoginWithAlpacaOAuthRequest(
            code: code,
            state: state,
            deviceName: deviceName,
            devicePublicKey: pendingKey.publicKeyX963.base64EncodedString()
        )

        let response: LoginWithAlpacaOAuthResponse = try await connect.post(
            path: APIPaths.VicuServer.Auth.loginWithAlpacaOAuth,
            body: request,
            auth: .publicUnsigned
        )

        guard let tokens = response.tokens,
              !tokens.accessToken.isEmpty,
              let user = response.user
        else {
            throw APIClientError.invalidResponse
        }

        try pendingKey.commit()
        let now = connect.signer.clock.serverNow()
        let session = VicuSession(
            accessToken: tokens.accessToken,
            accessExpiresAt: tokens.resolvedAccessExpiresAt(fallbackNow: now),
            refreshToken: tokens.refreshToken,
            refreshExpiresAt: tokens.resolvedRefreshExpiresAt(fallbackNow: now),
            userID: user.id,
            displayName: user.displayName,
            identities: user.toLinkedIdentities()
        )
        try await sessionCoordinator.saveSession(session)
        return session
    }

    func startBrokerOAuth(provider: BrokerProvider) async throws -> AlpacaOAuthStartChallenge {
        let response: StartOAuthResponse = try await connect.post(
            path: APIPaths.VicuServer.Auth.startBrokerOAuth,
            body: StartBrokerOAuthRequest(broker: try Self.protoBrokerKind(for: provider)),
            auth: .publicUnsigned
        )
        return try Self.makeChallenge(from: response)
    }

    func loginWithBrokerOAuth(
        provider: BrokerProvider,
        code: String,
        state: String,
        deviceName: String
    ) async throws -> VicuSession {
        let broker = try Self.protoBrokerKind(for: provider)
        // Every sign-in MUST generate a brand-new P-256 device key and commit it only after server acceptance.
        let pendingKey = try keyStore.generatePendingKey()
        let response: LoginWithAlpacaOAuthResponse = try await connect.post(
            path: APIPaths.VicuServer.Auth.loginWithBrokerOAuth,
            body: LoginWithBrokerOAuthRequest(
                broker: broker,
                code: code,
                state: state,
                deviceName: deviceName,
                devicePublicKey: pendingKey.publicKeyX963.base64EncodedString()
            ),
            auth: .publicUnsigned
        )

        guard let tokens = response.tokens,
              !tokens.accessToken.isEmpty,
              let user = response.user
        else {
            throw APIClientError.invalidResponse
        }

        try pendingKey.commit()
        let now = connect.signer.clock.serverNow()
        let session = VicuSession(
            accessToken: tokens.accessToken,
            accessExpiresAt: tokens.resolvedAccessExpiresAt(fallbackNow: now),
            refreshToken: tokens.refreshToken,
            refreshExpiresAt: tokens.resolvedRefreshExpiresAt(fallbackNow: now),
            userID: user.id,
            displayName: user.displayName,
            identities: user.toLinkedIdentities()
        )
        try await sessionCoordinator.saveSession(session)
        return session
    }

    func startLinkBrokerOAuth(provider: BrokerProvider) async throws -> AlpacaOAuthStartChallenge {
        let response: StartOAuthResponse = try await connect.post(
            path: APIPaths.VicuServer.Auth.startLinkBrokerOAuth,
            body: StartBrokerOAuthRequest(broker: try Self.protoBrokerKind(for: provider)),
            auth: .requiredAppSession
        )
        return try Self.makeChallenge(from: response)
    }

    func linkBrokerOAuth(provider: BrokerProvider, code: String, state: String) async throws -> VicuSession {
        let response: UserEnvelopeResponse = try await connect.post(
            path: APIPaths.VicuServer.Auth.linkBrokerOAuth,
            body: LinkBrokerOAuthRequest(broker: try Self.protoBrokerKind(for: provider), code: code, state: state),
            auth: .requiredAppSession
        )
        guard let user = response.user,
              let updated = try await sessionCoordinator.updateSessionUser(user)
        else {
            throw APIClientError.invalidResponse
        }
        return updated
    }

    func startLinkAlpacaOAuth(environment: TradeEnvironment) async throws -> AlpacaOAuthStartChallenge {
        let response: StartOAuthResponse = try await connect.post(
            path: APIPaths.VicuServer.Auth.startLinkAlpacaOAuth,
            body: StartOAuthRequest(env: Self.protoAlpacaEnv(for: environment)),
            auth: .requiredAppSession
        )
        return try Self.makeChallenge(from: response)
    }

    func linkAlpacaOAuth(code: String, state: String) async throws -> VicuSession {
        let response: UserEnvelopeResponse = try await connect.post(
            path: APIPaths.VicuServer.Auth.linkAlpacaOAuth,
            body: LinkAlpacaOAuthRequest(code: code, state: state),
            auth: .requiredAppSession
        )
        guard let user = response.user,
              let updated = try await sessionCoordinator.updateSessionUser(user)
        else {
            throw APIClientError.invalidResponse
        }
        return updated
    }

    func fetchCurrentUser() async throws -> VicuSession {
        let response: UserEnvelopeResponse = try await connect.post(
            path: APIPaths.VicuServer.Auth.getMe,
            body: EmptyRequest(),
            auth: .requiredAppSession
        )
        guard let user = response.user,
              let updated = try await sessionCoordinator.updateSessionUser(user)
        else {
            throw APIClientError.invalidResponse
        }
        return updated
    }

    func unlinkIdentity(identityID: String) async throws -> VicuSession {
        let response: UserEnvelopeResponse = try await connect.post(
            path: APIPaths.VicuServer.Auth.unlinkIdentity,
            body: UnlinkIdentityRequest(identityId: identityID),
            auth: .requiredAppSession
        )
        guard let user = response.user,
              let updated = try await sessionCoordinator.updateSessionUser(user)
        else {
            throw APIClientError.invalidResponse
        }
        return updated
    }

    func deleteAccount() async throws {
        let _: EmptyAPIResponse = try await connect.post(
            path: APIPaths.VicuServer.Auth.deleteAccount,
            body: DeleteAccountRequest(confirmation: "DELETE"),
            auth: .requiredAppSession
        )
        await sessionCoordinator.clearSessionAndDeviceKey(notifyInvalidation: false)
    }

    func logout() async {
        let refreshToken = await sessionCoordinator.currentSession()?.refreshToken
        let _: EmptyAPIResponse? = try? await connect.post(
            path: APIPaths.VicuServer.Auth.logout,
            body: LogoutRequest(refreshToken: VicuProtoJSON.nonEmptyString(refreshToken)),
            auth: .optionalSession
        )
        await sessionCoordinator.clearSessionAndDeviceKey(notifyInvalidation: false)
    }

    private static func protoAlpacaEnv(for environment: TradeEnvironment) -> String {
        switch environment {
        case .paper:
            "ALPACA_ENV_PAPER"
        case .live:
            "ALPACA_ENV_LIVE"
        }
    }

    /// The generic broker OAuth RPCs serve every broker except Alpaca, which keeps its own RPCs.
    private static func protoBrokerKind(for provider: BrokerProvider) throws -> String {
        switch provider {
        case .longbridge:
            return "BROKER_KIND_LONGBRIDGE"
        case .alpaca:
            throw APIClientError.invalidResponse
        }
    }

    private static func makeChallenge(from response: StartOAuthResponse) throws -> AlpacaOAuthStartChallenge {
        guard let urlText = VicuProtoJSON.nonEmptyString(response.authorizeUrl),
              let url = URL(string: urlText),
              let state = VicuProtoJSON.nonEmptyString(response.state)
        else {
            throw APIClientError.invalidResponse
        }
        return AlpacaOAuthStartChallenge(authorizeURL: url, state: state)
    }
}
