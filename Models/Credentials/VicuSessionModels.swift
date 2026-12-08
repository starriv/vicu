import CryptoKit
import Foundation

enum BrokerProvider: String, Codable, Sendable, Equatable, CaseIterable, Identifiable {
    case alpaca
    case longbridge

    var id: String { rawValue }

    /// Environments an account of this broker can be in. Longbridge OAuth only reaches real accounts.
    var environments: [TradeEnvironment] {
        switch self {
        case .alpaca:
            [.live, .paper]
        case .longbridge:
            [.live]
        }
    }
}

/// Execution route for the active `TradeEnvironment` (`Paper` / `Live`).
enum BrokerExecutionRoute: Sendable, Equatable {
    /// Client connects directly to Alpaca REST / WebSocket using local Keychain API Key & Secret.
    case direct(AlpacaCredentials)
    /// Client connects through `vicu-server` using server-held OAuth credentials (`VICU-SIG-V1` signed).
    case vicuManaged(provider: BrokerProvider, identityID: String, alpacaAccountID: String)
}

/// Summary of a brokerage identity linked to the signed-in `vicu-server` user.
struct VicuLinkedIdentity: Codable, Sendable, Equatable, Identifiable {
    let id: String            // vicu Identity UUID (passed to AccountTarget.identityId)
    let provider: String      // "alpaca"
    let subject: String       // Alpaca Account UUID (matched against local AlpacaAccount.id in hybrid mode)
    let env: String           // "paper" | "live"
    let label: String         // e.g. "Alpaca paper ••1234"
    let createdAt: Date
    let lastLoginAt: Date
    /// Whether `vicu-server` holds an active (unrevoked) OAuth access token for this identity.
    var oauthConnected: Bool

    var tradeEnvironment: TradeEnvironment? {
        TradeEnvironment(rawValue: env.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    /// The broker this identity belongs to, or `nil` for a non-brokerage sign-in method.
    var brokerProvider: BrokerProvider? {
        BrokerProvider(rawValue: provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    var isAlpaca: Bool {
        brokerProvider == .alpaca
    }

    var shortAccountSuffix: String {
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedLabel.isEmpty {
            return trimmedLabel
        }
        let suffix = subject.suffix(4)
        return "••••\(suffix)"
    }

    /// Broker-localized display label (e.g., `"长桥 ••0001"` in Chinese / `"Longbridge ••0001"` in English,
    /// or `"Alpaca 实盘 ••9876"`).
    func localizedDisplayLabel(locale: Locale) -> String {
        guard let broker = brokerProvider else {
            return shortAccountSuffix
        }
        let brokerName = L10n.Broker.name(broker, locale: locale)
        let idPart = accountIDLabel
        if broker == .alpaca, let env = tradeEnvironment {
            return "\(brokerName) \(env.titleText(locale: locale)) \(idPart)"
        }
        return "\(brokerName) \(idPart)"
    }

    /// Account identifier without provider/environment prefix (e.g. `"Alpaca paper ••421T"` -> `"••421T"`).
    var accountIDLabel: String {
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedLabel.isEmpty {
            let stripped = trimmedLabel.replacingOccurrences(
                of: #"^(?:alpaca|longbridge)(?:\s+(?:paper|live))?\s+"#,
                with: "",
                options: [.regularExpression, .caseInsensitive]
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            if !stripped.isEmpty {
                return stripped
            }
            return trimmedLabel
        }
        let suffix = subject.suffix(4)
        return "••••\(suffix)"
    }
}

/// Persistent `vicu-server` session stored in Keychain (`com.starriv.vicu.session`).
struct VicuSession: Codable, Sendable, Equatable {
    var accessToken: String
    var accessExpiresAt: Date
    var refreshToken: String
    var refreshExpiresAt: Date
    var userID: String
    var displayName: String
    var identities: [VicuLinkedIdentity]

    func alpacaIdentities(for environment: TradeEnvironment) -> [VicuLinkedIdentity] {
        identities
            .filter { $0.isAlpaca && $0.tradeEnvironment == environment }
            .sorted { lhs, rhs in
                if lhs.lastLoginAt != rhs.lastLoginAt {
                    return lhs.lastLoginAt > rhs.lastLoginAt
                }
                return lhs.createdAt > rhs.createdAt
            }
    }

    func connectedAlpacaIdentities(for environment: TradeEnvironment) -> [VicuLinkedIdentity] {
        alpacaIdentities(for: environment).filter(\.oauthConnected)
    }

    /// Brokerage identities of every broker in `environment`, most recently used first.
    func brokerIdentities(for environment: TradeEnvironment) -> [VicuLinkedIdentity] {
        identities
            .filter { $0.brokerProvider != nil && $0.tradeEnvironment == environment }
            .sorted { lhs, rhs in
                if lhs.lastLoginAt != rhs.lastLoginAt {
                    return lhs.lastLoginAt > rhs.lastLoginAt
                }
                return lhs.createdAt > rhs.createdAt
            }
    }

    /// Brokerage identities in `environment` whose OAuth grant the server still holds.
    func connectedBrokerIdentities(for environment: TradeEnvironment) -> [VicuLinkedIdentity] {
        brokerIdentities(for: environment).filter(\.oauthConnected)
    }

    /// Brokerage identities of one broker in `environment`, most recently used first.
    func brokerIdentities(of provider: BrokerProvider, for environment: TradeEnvironment) -> [VicuLinkedIdentity] {
        brokerIdentities(for: environment).filter { $0.brokerProvider == provider }
    }
}

/// High-level connection mode for UI status presentation.
enum AccountConnectionModeKind: Sendable, Equatable {
    case directOnly
    case hybrid
    case vicuManaged
}

/// User preference for equity market data routing (Settings -> Market Data).
enum MarketDataSourcePreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case vicuServer
    case alpacaDirect

    static let storageKey = "source_preference"

    var id: String { rawValue }

    /// Resolves whether equity quotes, charts, and streams should route through `vicu-server`
    /// rather than direct Alpaca market data APIs.
    func resolvesToVicuServer(
        route: BrokerExecutionRoute,
        hasVicuSession: Bool
    ) -> Bool {
        switch route {
        case .vicuManaged:
            return true
        case .direct:
            switch self {
            case .auto, .vicuServer:
                return hasVicuSession
            case .alpacaDirect:
                return false
            }
        }
    }
}

/// Unified active account context replacing raw `AlpacaCredentials` across `PageServices` and `AppModel`.
struct ActiveAccountContext: Sendable, Equatable {
    let environment: TradeEnvironment
    let route: BrokerExecutionRoute
    /// Linked `vicu-server` Identity UUID when OAuth is authorized and verified for this exact account.
    let serverOAuthIdentityID: String?
    /// Masked identifier for display (e.g. `"••••1234"` or `"Alpaca live ••9876"`).
    let displayLabel: String
    /// When `true` in `.direct` mode, equity quotes, charts, and live streams route through `vicu-server`.
    let prefersVicuMarketData: Bool

    init(
        environment: TradeEnvironment,
        route: BrokerExecutionRoute,
        serverOAuthIdentityID: String?,
        displayLabel: String,
        prefersVicuMarketData: Bool = false
    ) {
        self.environment = environment
        self.route = route
        self.serverOAuthIdentityID = serverOAuthIdentityID
        self.displayLabel = displayLabel
        self.prefersVicuMarketData = prefersVicuMarketData
    }

    var isOAuthAuthorizedOnServer: Bool {
        serverOAuthIdentityID != nil
    }

    var isVicuManaged: Bool {
        if case .vicuManaged = route {
            return true
        }
        return false
    }

    /// The broker holding the active account. A local API key is always an Alpaca key.
    var brokerProvider: BrokerProvider {
        switch route {
        case .direct:
            .alpaca
        case .vicuManaged(let provider, _, _):
            provider
        }
    }

    var usesVicuMarketData: Bool {
        switch route {
        case .vicuManaged:
            true
        case .direct:
            prefersVicuMarketData
        }
    }

    var connectionModeKind: AccountConnectionModeKind {
        switch route {
        case .direct:
            isOAuthAuthorizedOnServer ? .hybrid : .directOnly
        case .vicuManaged:
            .vicuManaged
        }
    }

    var modeKind: AccountConnectionModeKind {
        connectionModeKind
    }

    var directCredentials: AlpacaCredentials? {
        if case .direct(let credentials) = route {
            return credentials
        }
        return nil
    }

    var cacheScopeKey: String {
        cacheScopeID
    }

    /// Deterministic cache & local-watchlist isolation scope.
    /// Preserves the exact legacy scope hash for `.direct` credentials so upgrades keep cached data,
    /// and isolates `.vicuManaged` accounts by `alpacaAccountID`.
    var cacheScopeID: String {
        let rawValue: String
        switch route {
        case .direct(let credentials):
            rawValue = "\(credentials.environment.rawValue):\(credentials.keyID)"
        case .vicuManaged(let provider, let identityID, let alpacaAccountID):
            let accountKey = alpacaAccountID.isEmpty ? identityID : alpacaAccountID
            rawValue = "\(environment.rawValue):\(provider.rawValue):oauth:\(accountKey)"
        }
        let digest = SHA256.hash(data: Data(rawValue.utf8))
        let fingerprint = digest.map { String(format: "%02x", $0) }.joined()
        return "\(environment.rawValue).\(fingerprint)"
    }

    /// Stable key for per-account `AppConfigurationStore` entries (recent searches, local watchlists).
    var configurationAccountKey: String {
        switch route {
        case .direct(let credentials):
            return "\(credentials.environment.rawValue).\(credentials.keyID)"
        case .vicuManaged(let provider, let identityID, let alpacaAccountID):
            let accountKey = alpacaAccountID.isEmpty ? identityID : alpacaAccountID
            return "\(environment.rawValue).\(provider.rawValue).\(accountKey)"
        }
    }
}

/// Full resolution output from `AccountContextResolver`, including hybrid mismatch diagnostics.
struct AccountContextResolution: Sendable, Equatable {
    let context: ActiveAccountContext?
    /// Non-nil in `.direct` mode when the user has an active server OAuth identity in the same environment,
    /// but its `subject` (Alpaca Account UUID) does NOT match the local direct `AlpacaAccount.id`.
    let mismatchedServerIdentity: VicuLinkedIdentity?
    /// Non-nil when a matching or preferred identity exists in `VicuSession` for this environment,
    /// but its `oauthConnected` flag is `false` (revoked or expired).
    let expiredServerIdentity: VicuLinkedIdentity?
}

/// Pure, deterministic route & anti-cross-account resolver.
enum AccountContextResolver {
    static func resolve(
        environment: TradeEnvironment,
        directCredentials: AlpacaCredentials?,
        localAlpacaAccountID: String?,
        session: VicuSession?,
        preferredIdentityID: String?,
        allowsImplicitIdentityFallback: Bool = true,
        marketDataSourcePreference: MarketDataSourcePreference = .auto
    ) -> AccountContextResolution {
        let normalizedLocalAccountID = localAlpacaAccountID?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let envIdentities = session?.alpacaIdentities(for: environment) ?? []
        let connectedIdentities = envIdentities.filter(\.oauthConnected)
        // A local API key is always an Alpaca key, so Rule 1 matches it against Alpaca identities
        // only. Without a key, an identity of any broker can be the active account.
        let brokerIdentities = session?.brokerIdentities(for: environment) ?? []
        let connectedBrokerIdentities = brokerIdentities.filter(\.oauthConnected)

        // Rule 1: Local API Key exists -> Direct or Hybrid mode.
        if let directCredentials, directCredentials.environment == environment {
            var matchedIdentity: VicuLinkedIdentity?
            var mismatchedIdentity: VicuLinkedIdentity?
            var expiredIdentity: VicuLinkedIdentity?

            if let localID = normalizedLocalAccountID, !localID.isEmpty {
                matchedIdentity = connectedIdentities.first {
                    $0.subject.caseInsensitiveCompare(localID) == .orderedSame
                }
                if matchedIdentity == nil {
                    expiredIdentity = envIdentities.first {
                        !$0.oauthConnected && $0.subject.caseInsensitiveCompare(localID) == .orderedSame
                    }
                    mismatchedIdentity = connectedIdentities.first {
                        $0.subject.caseInsensitiveCompare(localID) != .orderedSame
                    }
                }
            }

            let route = BrokerExecutionRoute.direct(directCredentials)
            let context = ActiveAccountContext(
                environment: environment,
                route: route,
                serverOAuthIdentityID: matchedIdentity?.id,
                displayLabel: directCredentials.maskedKeyID,
                prefersVicuMarketData: marketDataSourcePreference.resolvesToVicuServer(
                    route: route,
                    hasVicuSession: session != nil
                )
            )
            return AccountContextResolution(
                context: context,
                mismatchedServerIdentity: mismatchedIdentity,
                expiredServerIdentity: expiredIdentity
            )
        }

        // Rule 2: No local API Key, but `VicuSession` has an active OAuth identity in this environment -> Pure OAuth mode.
        // When implicit fallback is disabled, only an explicitly preferred identity may become active.
        let preferredConnected = preferredIdentityID.flatMap { preferredID in
            connectedBrokerIdentities.first(where: { $0.id == preferredID })
        }
        let fallbackIdentity = allowsImplicitIdentityFallback ? connectedBrokerIdentities.first : nil
        if let selectedIdentity = preferredConnected ?? fallbackIdentity,
           let provider = selectedIdentity.brokerProvider {

            let context = ActiveAccountContext(
                environment: environment,
                route: .vicuManaged(
                    provider: provider,
                    identityID: selectedIdentity.id,
                    alpacaAccountID: selectedIdentity.subject
                ),
                serverOAuthIdentityID: selectedIdentity.id,
                displayLabel: selectedIdentity.shortAccountSuffix
            )
            return AccountContextResolution(
                context: context,
                mismatchedServerIdentity: nil,
                expiredServerIdentity: nil
            )
        }

        // Rule 3: Neither direct credentials nor an active OAuth grant in this environment.
        let expired = brokerIdentities.first { !$0.oauthConnected }
        return AccountContextResolution(
            context: nil,
            mismatchedServerIdentity: nil,
            expiredServerIdentity: expired
        )
    }
}

/// Reason why the app is prompting the user to refresh OAuth authorization.
enum OAuthUpgradeReason: String, Sendable, Equatable, Identifiable {
    case reconnectExpired

    var id: String { rawValue }
}

/// Observable presentation payload for `VicuOAuthUpgradeSheet`.
struct OAuthUpgradePromptRequest: Identifiable, Equatable, Sendable {
    let id: UUID
    let provider: BrokerProvider
    let environment: TradeEnvironment
    let reason: OAuthUpgradeReason
    let currentAccountLabel: String?

    init(
        id: UUID = UUID(),
        provider: BrokerProvider = .alpaca,
        environment: TradeEnvironment,
        reason: OAuthUpgradeReason = .reconnectExpired,
        currentAccountLabel: String? = nil
    ) {
        self.id = id
        self.provider = provider
        self.environment = environment
        self.reason = reason
        self.currentAccountLabel = currentAccountLabel
    }
}
