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

/// Summary of a brokerage identity linked to the signed-in `vicu-server` user.
struct VicuLinkedIdentity: Codable, Sendable, Equatable, Identifiable {
    let id: String            // vicu Identity UUID (passed to AccountTarget.identityId)
    let provider: String      // "alpaca" | "longbridge"
    let subject: String       // the broker's own account id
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

/// The brokerage account the app is currently showing and trading on. Every account is reached
/// through `vicu-server`, which holds the broker's OAuth grant.
struct ActiveAccountContext: Sendable, Equatable {
    let environment: TradeEnvironment
    let brokerProvider: BrokerProvider
    /// `vicu-server` identity id, passed as `AccountTarget.identityId`.
    let identityID: String
    /// The broker's own id for the account.
    let brokerAccountID: String
    /// Masked identifier for display (e.g. `"••9876"`).
    let displayLabel: String

    /// Deterministic cache and local-watchlist isolation scope.
    var cacheScopeID: String {
        let rawValue = "\(environment.rawValue):\(brokerProvider.rawValue):oauth:\(accountKey)"
        let digest = SHA256.hash(data: Data(rawValue.utf8))
        let fingerprint = digest.map { String(format: "%02x", $0) }.joined()
        return "\(environment.rawValue).\(fingerprint)"
    }

    /// Stable key for per-account `AppConfigurationStore` entries (recent searches, local watchlists).
    var configurationAccountKey: String {
        "\(environment.rawValue).\(brokerProvider.rawValue).\(accountKey)"
    }

    private var accountKey: String {
        brokerAccountID.isEmpty ? identityID : brokerAccountID
    }
}

/// Resolution output from `AccountContextResolver`.
struct AccountContextResolution: Sendable, Equatable {
    let context: ActiveAccountContext?
    /// An identity of this environment whose OAuth grant was revoked or expired, when no
    /// connected identity could become the active account.
    let expiredIdentity: VicuLinkedIdentity?
}

/// Picks the active account among the signed-in user's brokerage identities.
enum AccountContextResolver {
    static func resolve(
        environment: TradeEnvironment,
        session: VicuSession?,
        preferredIdentityID: String?
    ) -> AccountContextResolution {
        let identities = session?.brokerIdentities(for: environment) ?? []
        let connected = identities.filter(\.oauthConnected)

        // The preferred identity wins; otherwise the most recently used one.
        let preferred = preferredIdentityID.flatMap { preferredID in
            connected.first(where: { $0.id == preferredID })
        }
        if let selected = preferred ?? connected.first, let provider = selected.brokerProvider {
            return AccountContextResolution(
                context: ActiveAccountContext(
                    environment: environment,
                    brokerProvider: provider,
                    identityID: selected.id,
                    brokerAccountID: selected.subject,
                    displayLabel: selected.shortAccountSuffix
                ),
                expiredIdentity: nil
            )
        }

        return AccountContextResolution(
            context: nil,
            expiredIdentity: identities.first { !$0.oauthConnected }
        )
    }
}

/// A request to sign in again with a broker whose OAuth grant expired or was revoked.
struct OAuthReconnectPrompt: Identifiable, Equatable, Sendable {
    let id: UUID
    let provider: BrokerProvider
    let environment: TradeEnvironment
    let currentAccountLabel: String?

    init(
        id: UUID = UUID(),
        provider: BrokerProvider = .alpaca,
        environment: TradeEnvironment,
        currentAccountLabel: String? = nil
    ) {
        self.id = id
        self.provider = provider
        self.environment = environment
        self.currentAccountLabel = currentAccountLabel
    }
}
