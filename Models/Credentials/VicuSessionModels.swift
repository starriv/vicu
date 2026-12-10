import CryptoKit
import Foundation

enum BrokerProvider: String, Codable, Sendable, Equatable, CaseIterable, Identifiable {
    case alpaca
    case longbridge

    var id: String { rawValue }

    var environments: [TradeEnvironment] {
        [.live, .paper]
    }

    var authorizableEnvironments: [TradeEnvironment] {
        switch self {
        case .alpaca:
            [.live, .paper]
        case .longbridge:
            [.live]
        }
    }
}

struct VicuLinkedIdentity: Codable, Sendable, Equatable, Identifiable {
    let id: String
    let provider: String
    let subject: String
    let env: String
    let label: String
    let createdAt: Date
    let lastLoginAt: Date
    var oauthConnected: Bool

    var tradeEnvironment: TradeEnvironment? {
        TradeEnvironment(rawValue: env.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    var brokerProvider: BrokerProvider? {
        BrokerProvider(rawValue: provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    var isGuest: Bool {
        provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == Self.guestProvider
    }

    static let guestProvider = "guest"

    var shortAccountSuffix: String {
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedLabel.isEmpty {
            return trimmedLabel
        }
        let suffix = subject.suffix(4)
        return "••••\(suffix)"
    }

    func localizedDisplayLabel(locale: Locale) -> String {
        guard let broker = brokerProvider else {
            return shortAccountSuffix
        }
        let brokerName = L10n.Broker.name(broker, locale: locale)
        let idPart = accountIDLabel
        if broker.environments.count > 1, let env = tradeEnvironment {
            return "\(brokerName) \(env.titleText(locale: locale)) \(idPart)"
        }
        return "\(brokerName) \(idPart)"
    }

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

struct VicuSession: Codable, Sendable, Equatable {
    var accessToken: String
    var accessExpiresAt: Date
    var refreshToken: String
    var refreshExpiresAt: Date
    var userID: String
    var displayName: String
    var identities: [VicuLinkedIdentity]

    var isGuest: Bool {
        identities.contains(where: \.isGuest) && !identities.contains { $0.brokerProvider != nil }
    }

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

    func connectedBrokerIdentities(for environment: TradeEnvironment) -> [VicuLinkedIdentity] {
        brokerIdentities(for: environment).filter(\.oauthConnected)
    }

    func brokerIdentities(of provider: BrokerProvider, for environment: TradeEnvironment) -> [VicuLinkedIdentity] {
        brokerIdentities(for: environment).filter { $0.brokerProvider == provider }
    }

    func environmentHoldingBrokerAccount(preferring environment: TradeEnvironment) -> TradeEnvironment {
        guard brokerIdentities(for: environment).isEmpty else { return environment }
        return latestBrokerIdentity(where: { _ in true })?.tradeEnvironment ?? environment
    }

    func authorizedEnvironment(for target: BrokerOAuthTarget) -> TradeEnvironment {
        switch target {
        case .alpaca(let environment):
            environment
        case .longbridge:
            (latestBrokerIdentity(where: { $0.brokerProvider == .longbridge && $0.oauthConnected })
                ?? latestBrokerIdentity(where: { $0.brokerProvider == .longbridge }))?.tradeEnvironment
                ?? target.environment
        }
    }

    private func latestBrokerIdentity(where matches: (VicuLinkedIdentity) -> Bool) -> VicuLinkedIdentity? {
        identities
            .filter { $0.brokerProvider != nil && $0.tradeEnvironment != nil && matches($0) }
            .max { lhs, rhs in
                if lhs.lastLoginAt != rhs.lastLoginAt {
                    return lhs.lastLoginAt < rhs.lastLoginAt
                }
                return lhs.createdAt < rhs.createdAt
            }
    }
}

struct ActiveAccountContext: Sendable, Equatable {
    let environment: TradeEnvironment
    let brokerProvider: BrokerProvider
    let identityID: String
    let brokerAccountID: String
    let displayLabel: String
    var isGuest = false

    static func guestMarket(userID: String) -> ActiveAccountContext {
        ActiveAccountContext(
            environment: .live,
            brokerProvider: .alpaca,
            identityID: "guest.\(userID)",
            brokerAccountID: "",
            displayLabel: "",
            isGuest: true
        )
    }

    var cacheScopeID: String {
        let rawValue = isGuest
            ? "guest:\(identityID)"
            : "\(environment.rawValue):\(brokerProvider.rawValue):oauth:\(accountKey)"
        let digest = SHA256.hash(data: Data(rawValue.utf8))
        let fingerprint = digest.map { String(format: "%02x", $0) }.joined()
        return isGuest ? "guest.\(fingerprint)" : "\(environment.rawValue).\(fingerprint)"
    }

    var configurationAccountKey: String {
        "\(environment.rawValue).\(brokerProvider.rawValue).\(accountKey)"
    }

    private var accountKey: String {
        brokerAccountID.isEmpty ? identityID : brokerAccountID
    }
}

struct AccountContextResolution: Sendable, Equatable {
    let context: ActiveAccountContext?
    let expiredIdentity: VicuLinkedIdentity?
}

enum AccountContextResolver {
    static func resolve(
        environment: TradeEnvironment,
        session: VicuSession?
    ) -> AccountContextResolution {
        let identities = session?.brokerIdentities(for: environment) ?? []
        guard let latest = identities.first, let provider = latest.brokerProvider else {
            return AccountContextResolution(context: nil, expiredIdentity: nil)
        }

        if latest.oauthConnected {
            return AccountContextResolution(
                context: ActiveAccountContext(
                    environment: environment,
                    brokerProvider: provider,
                    identityID: latest.id,
                    brokerAccountID: latest.subject,
                    displayLabel: latest.accountIDLabel
                ),
                expiredIdentity: nil
            )
        }

        return AccountContextResolution(
            context: nil,
            expiredIdentity: latest
        )
    }
}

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

struct BrokerConnectPrompt: Identifiable, Equatable, Sendable {
    let id: UUID

    init(id: UUID = UUID()) {
        self.id = id
    }
}

struct PaperAccountConnectedPrompt: Identifiable, Equatable, Sendable {
    let id: UUID
    let provider: BrokerProvider
    let accountLabel: String?

    init(
        id: UUID = UUID(),
        provider: BrokerProvider,
        accountLabel: String? = nil
    ) {
        self.id = id
        self.provider = provider
        self.accountLabel = accountLabel
    }
}
