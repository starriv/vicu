import Foundation

struct BrokerMarketSchedule: Sendable {
    let clock: AlpacaMarketClock
    let calendar: [AlpacaCalendarDay]
    let overnightCalendar: [AlpacaCalendarDay]
}

/// Capabilities exposed by the active `BrokerGateway` route.
struct BrokerCapabilities: Sendable, Equatable {
    let supportsAccountActivities: Bool
    let supportsPortfolioHistory: Bool
    let supportsRemoteWatchlists: Bool
    let supportsMarketNews: Bool
    let supportsBracketOrders: Bool

    static let directAlpaca = BrokerCapabilities(
        supportsAccountActivities: true,
        supportsPortfolioHistory: true,
        supportsRemoteWatchlists: true,
        supportsMarketNews: true,
        supportsBracketOrders: true
    )

    static let vicuManaged = BrokerCapabilities(
        supportsAccountActivities: false,
        supportsPortfolioHistory: true,
        supportsRemoteWatchlists: true,
        supportsMarketNews: false,
        supportsBracketOrders: false
    )

    /// A Longbridge account: the server keeps no watchlists or equity curve history for it yet.
    static let vicuManagedLongbridge = BrokerCapabilities(
        supportsAccountActivities: false,
        supportsPortfolioHistory: false,
        supportsRemoteWatchlists: false,
        supportsMarketNews: false,
        supportsBracketOrders: false
    )
}

/// Unified brokerage execution gateway abstracting local Alpaca API Key direct access
/// and `vicu-server` OAuth-managed access.
protocol BrokerGateway: Sendable {
    func capabilities(for context: ActiveAccountContext) -> BrokerCapabilities

    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount
    func fetchAsset(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaAsset
    func fetchMarketSchedule(
        startDate: String?,
        endDate: String?,
        context: ActiveAccountContext
    ) async throws -> BrokerMarketSchedule
    func fetchPortfolioHistory(
        range: PortfolioHistoryRange,
        accountCreatedAt: String?,
        context: ActiveAccountContext
    ) async throws -> [PortfolioHistoryPoint]

    func fetchPositions(context: ActiveAccountContext) async throws -> [AlpacaPosition]
    func fetchOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaPosition?
    func closeOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaOrder

    func fetchRecentOrders(context: ActiveAccountContext) async throws -> [AlpacaOrder]
    func fetchSymbolOrders(
        symbol: String,
        after: Date?,
        limit: Int,
        context: ActiveAccountContext
    ) async throws -> [AlpacaOrder]
    func fetchOrder(id: String, nested: Bool, context: ActiveAccountContext) async throws -> AlpacaOrder
    func submitOrder(
        _ draft: OrderDraft,
        clientOrderID: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaOrder
    func replaceOrder(
        id: String,
        request: AlpacaReplaceOrderRequest,
        context: ActiveAccountContext
    ) async throws -> AlpacaOrder
    func cancelOrder(id: String, context: ActiveAccountContext) async throws

    func fetchAccountActivities(
        pageSize: Int,
        pageToken: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaAccountActivitiesPage
}

// MARK: - Direct Alpaca Adapter

struct DirectAlpacaBrokerAdapter: BrokerGateway {
    private let alpaca: any AlpacaServicing

    init(alpaca: any AlpacaServicing) {
        self.alpaca = alpaca
    }

    func capabilities(for context: ActiveAccountContext) -> BrokerCapabilities {
        .directAlpaca
    }

    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount {
        try await alpaca.fetchAccount(credentials: try requireCredentials(from: context))
    }

    func fetchAsset(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaAsset {
        try await alpaca.fetchAsset(symbolOrAssetID: symbolOrAssetID, credentials: try requireCredentials(from: context))
    }

    func fetchMarketSchedule(
        startDate: String?,
        endDate: String?,
        context: ActiveAccountContext
    ) async throws -> BrokerMarketSchedule {
        try await alpaca.fetchMarketSchedule(
            startDate: startDate,
            endDate: endDate,
            credentials: try requireCredentials(from: context)
        )
    }

    func fetchPortfolioHistory(
        range: PortfolioHistoryRange,
        accountCreatedAt: String?,
        context: ActiveAccountContext
    ) async throws -> [PortfolioHistoryPoint] {
        try await alpaca.fetchPortfolioHistory(
            range: range,
            accountCreatedAt: accountCreatedAt,
            credentials: try requireCredentials(from: context)
        )
    }

    func fetchPositions(context: ActiveAccountContext) async throws -> [AlpacaPosition] {
        try await alpaca.fetchPositions(credentials: try requireCredentials(from: context))
    }

    func fetchOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaPosition? {
        try await alpaca.fetchOpenPosition(
            symbolOrAssetID: symbolOrAssetID,
            credentials: try requireCredentials(from: context)
        )
    }

    func closeOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaOrder {
        try await alpaca.closeOpenPosition(
            symbolOrAssetID: symbolOrAssetID,
            credentials: try requireCredentials(from: context)
        )
    }

    func fetchRecentOrders(context: ActiveAccountContext) async throws -> [AlpacaOrder] {
        try await alpaca.fetchRecentOrders(credentials: try requireCredentials(from: context))
    }

    func fetchSymbolOrders(
        symbol: String,
        after: Date?,
        limit: Int,
        context: ActiveAccountContext
    ) async throws -> [AlpacaOrder] {
        try await alpaca.fetchSymbolOrders(
            symbol: symbol,
            after: after,
            limit: limit,
            credentials: try requireCredentials(from: context)
        )
    }

    func fetchOrder(id: String, nested: Bool, context: ActiveAccountContext) async throws -> AlpacaOrder {
        try await alpaca.fetchOrder(
            id: id,
            nested: nested,
            credentials: try requireCredentials(from: context)
        )
    }

    func submitOrder(
        _ draft: OrderDraft,
        clientOrderID: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaOrder {
        try await alpaca.submitOrder(
            draft,
            clientOrderID: clientOrderID,
            credentials: try requireCredentials(from: context)
        )
    }

    func replaceOrder(
        id: String,
        request: AlpacaReplaceOrderRequest,
        context: ActiveAccountContext
    ) async throws -> AlpacaOrder {
        try await alpaca.replaceOrder(
            id: id,
            request: request,
            credentials: try requireCredentials(from: context)
        )
    }

    func cancelOrder(id: String, context: ActiveAccountContext) async throws {
        try await alpaca.cancelOrder(id: id, credentials: try requireCredentials(from: context))
    }

    func fetchAccountActivities(
        pageSize: Int,
        pageToken: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaAccountActivitiesPage {
        try await alpaca.fetchAccountActivities(
            pageSize: pageSize,
            pageToken: pageToken,
            credentials: try requireCredentials(from: context)
        )
    }

    private func requireCredentials(from context: ActiveAccountContext) throws -> AlpacaCredentials {
        guard case .direct(let credentials) = context.route else {
            throw APIClientError.underlying(L10n.Credentials.apiKeyRequired(locale: AppLocale.current))
        }
        return credentials
    }
}

// MARK: - Vicu Managed Broker Adapter

struct VicuTradingBrokerAdapter: BrokerGateway {
    private let trading: any VicuTradingServicing

    init(trading: any VicuTradingServicing) {
        self.trading = trading
    }

    func capabilities(for context: ActiveAccountContext) -> BrokerCapabilities {
        context.brokerProvider == .longbridge ? .vicuManagedLongbridge : .vicuManaged
    }

    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount {
        try await trading.getAccount(target: try makeTarget(from: context))
    }

    func fetchAsset(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaAsset {
        try await trading.getAsset(target: try makeTarget(from: context), symbolOrAssetID: symbolOrAssetID)
    }

    func fetchMarketSchedule(
        startDate: String?,
        endDate: String?,
        context: ActiveAccountContext
    ) async throws -> BrokerMarketSchedule {
        try await trading.getMarketSchedule(
            target: try makeTarget(from: context),
            startDate: startDate,
            endDate: endDate
        )
    }

    func fetchPortfolioHistory(
        range: PortfolioHistoryRange,
        accountCreatedAt: String?,
        context: ActiveAccountContext
    ) async throws -> [PortfolioHistoryPoint] {
        try await trading.getPortfolioHistory(
            target: try makeTarget(from: context),
            range: range,
            accountCreatedAt: accountCreatedAt
        )
    }

    func fetchPositions(context: ActiveAccountContext) async throws -> [AlpacaPosition] {
        try await trading.listPositions(target: try makeTarget(from: context))
    }

    func fetchOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaPosition? {
        let query = symbolOrAssetID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        let positions = try await trading.listPositions(target: try makeTarget(from: context))
        return positions.first { position in
            position.symbol.caseInsensitiveCompare(query) == .orderedSame
                || position.assetID?.caseInsensitiveCompare(query) == .orderedSame
        }
    }

    func closeOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaOrder {
        try await trading.closePosition(
            target: try makeTarget(from: context),
            symbolOrAssetID: symbolOrAssetID
        )
    }

    func fetchRecentOrders(context: ActiveAccountContext) async throws -> [AlpacaOrder] {
        try await trading.listOrders(
            target: try makeTarget(from: context),
            status: "all",
            limit: 500,
            symbols: nil,
            after: nil,
            nested: true
        )
    }

    func fetchSymbolOrders(
        symbol: String,
        after: Date?,
        limit: Int,
        context: ActiveAccountContext
    ) async throws -> [AlpacaOrder] {
        let normalized = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty else { return [] }
        return try await trading.listOrders(
            target: try makeTarget(from: context),
            status: "closed",
            limit: limit,
            symbols: [normalized],
            after: after,
            nested: false
        )
    }

    func fetchOrder(id: String, nested: Bool, context: ActiveAccountContext) async throws -> AlpacaOrder {
        try await trading.getOrder(
            target: try makeTarget(from: context),
            orderID: id,
            nested: nested
        )
    }

    func submitOrder(
        _ draft: OrderDraft,
        clientOrderID: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaOrder {
        try await trading.placeOrder(
            target: try makeTarget(from: context),
            draft: draft,
            clientOrderID: clientOrderID
        )
    }

    func replaceOrder(
        id: String,
        request: AlpacaReplaceOrderRequest,
        context: ActiveAccountContext
    ) async throws -> AlpacaOrder {
        try await trading.replaceOrder(
            target: try makeTarget(from: context),
            orderID: id,
            request: request
        )
    }

    func cancelOrder(id: String, context: ActiveAccountContext) async throws {
        try await trading.cancelOrder(target: try makeTarget(from: context), orderID: id)
    }

    func fetchAccountActivities(
        pageSize: Int,
        pageToken: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaAccountActivitiesPage {
        // Not exposed by `vicu.app.v1.TradingService` yet; fail loudly instead of rendering an empty history.
        throw BrokerError.unsupportedCapability(
            L10n.VicuOAuth.featureUnsupportedInManaged(locale: AppLocale.current)
        )
    }

    private func makeTarget(from context: ActiveAccountContext) throws -> VicuAccountTargetDTO {
        switch context.route {
        case .vicuManaged(let provider, let identityID, _):
            return VicuAccountTargetDTO(
                provider: provider,
                environment: context.environment,
                identityID: identityID
            )
        case .direct:
            if let identityID = context.serverOAuthIdentityID {
                return VicuAccountTargetDTO(
                    provider: .alpaca,
                    environment: context.environment,
                    identityID: identityID
                )
            }
            throw BrokerError.oauthReconnectRequired(
                environment: context.environment,
                identityID: nil,
                reason: .brokerOAuthRequired
            )
        }
    }
}

// MARK: - Routing Gateway

struct RoutingBrokerGateway: BrokerGateway {
    private let direct: any BrokerGateway
    private let managed: any BrokerGateway

    init(
        direct: any BrokerGateway,
        managed: any BrokerGateway
    ) {
        self.direct = direct
        self.managed = managed
    }

    init(alpaca: any AlpacaServicing, vicuTrading: any VicuTradingServicing) {
        self.direct = DirectAlpacaBrokerAdapter(alpaca: alpaca)
        self.managed = VicuTradingBrokerAdapter(trading: vicuTrading)
    }

    func capabilities(for context: ActiveAccountContext) -> BrokerCapabilities {
        adapter(for: context).capabilities(for: context)
    }

    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount {
        try await adapter(for: context).fetchAccount(context: context)
    }

    func fetchAsset(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaAsset {
        try await adapter(for: context).fetchAsset(symbolOrAssetID: symbolOrAssetID, context: context)
    }

    func fetchMarketSchedule(
        startDate: String?,
        endDate: String?,
        context: ActiveAccountContext
    ) async throws -> BrokerMarketSchedule {
        try await adapter(for: context).fetchMarketSchedule(
            startDate: startDate,
            endDate: endDate,
            context: context
        )
    }

    func fetchPortfolioHistory(
        range: PortfolioHistoryRange,
        accountCreatedAt: String?,
        context: ActiveAccountContext
    ) async throws -> [PortfolioHistoryPoint] {
        try await adapter(for: context).fetchPortfolioHistory(
            range: range,
            accountCreatedAt: accountCreatedAt,
            context: context
        )
    }

    func fetchPositions(context: ActiveAccountContext) async throws -> [AlpacaPosition] {
        try await adapter(for: context).fetchPositions(context: context)
    }

    func fetchOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaPosition? {
        try await adapter(for: context).fetchOpenPosition(symbolOrAssetID: symbolOrAssetID, context: context)
    }

    func closeOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaOrder {
        try await adapter(for: context).closeOpenPosition(symbolOrAssetID: symbolOrAssetID, context: context)
    }

    func fetchRecentOrders(context: ActiveAccountContext) async throws -> [AlpacaOrder] {
        try await adapter(for: context).fetchRecentOrders(context: context)
    }

    func fetchSymbolOrders(
        symbol: String,
        after: Date?,
        limit: Int,
        context: ActiveAccountContext
    ) async throws -> [AlpacaOrder] {
        try await adapter(for: context).fetchSymbolOrders(
            symbol: symbol,
            after: after,
            limit: limit,
            context: context
        )
    }

    func fetchOrder(id: String, nested: Bool, context: ActiveAccountContext) async throws -> AlpacaOrder {
        try await adapter(for: context).fetchOrder(id: id, nested: nested, context: context)
    }

    func submitOrder(
        _ draft: OrderDraft,
        clientOrderID: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaOrder {
        try await adapter(for: context).submitOrder(draft, clientOrderID: clientOrderID, context: context)
    }

    func replaceOrder(
        id: String,
        request: AlpacaReplaceOrderRequest,
        context: ActiveAccountContext
    ) async throws -> AlpacaOrder {
        try await adapter(for: context).replaceOrder(id: id, request: request, context: context)
    }

    func cancelOrder(id: String, context: ActiveAccountContext) async throws {
        try await adapter(for: context).cancelOrder(id: id, context: context)
    }

    func fetchAccountActivities(
        pageSize: Int,
        pageToken: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaAccountActivitiesPage {
        try await adapter(for: context).fetchAccountActivities(
            pageSize: pageSize,
            pageToken: pageToken,
            context: context
        )
    }

    private func adapter(for context: ActiveAccountContext) -> any BrokerGateway {
        switch context.route {
        case .direct:
            direct
        case .vicuManaged:
            managed
        }
    }
}
