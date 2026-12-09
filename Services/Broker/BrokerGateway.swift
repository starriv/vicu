import Foundation

struct BrokerMarketSchedule: Sendable {
    let clock: AlpacaMarketClock
    let calendar: [AlpacaCalendarDay]
    let overnightCalendar: [AlpacaCalendarDay]
}

/// What the active account's broker supports through `vicu-server`.
struct BrokerCapabilities: Sendable, Equatable {
    let supportsAccountActivities: Bool
    let supportsPortfolioHistory: Bool
    /// Whether the broker serves an intraday (1D) equity curve; daily-only brokers start at 1W.
    let supportsIntradayHistory: Bool
    let supportsRemoteWatchlists: Bool
    let supportsMarketNews: Bool
    let supportsOptionCharts: Bool
    let supportsBracketOrders: Bool

    static let alpaca = BrokerCapabilities(
        supportsAccountActivities: false,
        supportsPortfolioHistory: true,
        supportsIntradayHistory: true,
        supportsRemoteWatchlists: true,
        supportsMarketNews: false,
        supportsOptionCharts: false,
        supportsBracketOrders: false
    )

    /// A Longbridge account: the server keeps a daily equity curve (no intraday points) and no watchlists.
    static let longbridge = BrokerCapabilities(
        supportsAccountActivities: false,
        supportsPortfolioHistory: true,
        supportsIntradayHistory: false,
        supportsRemoteWatchlists: false,
        supportsMarketNews: false,
        supportsOptionCharts: false,
        supportsBracketOrders: false
    )

    /// The chart ranges this broker can serve, in picker order.
    var portfolioHistoryRanges: [PortfolioHistoryRange] {
        supportsIntradayHistory
            ? PortfolioHistoryRange.allCases
            : PortfolioHistoryRange.allCases.filter { $0 != .oneDay }
    }

    /// `range` if this broker serves it, else its closest supported range.
    func supportedHistoryRange(_ range: PortfolioHistoryRange) -> PortfolioHistoryRange {
        if portfolioHistoryRanges.contains(range) {
            return range
        }
        return portfolioHistoryRanges.first ?? range
    }
}

/// Brokerage operations on the active account, served by `vicu-server`.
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

// MARK: - Vicu Server Gateway

struct VicuTradingBrokerAdapter: BrokerGateway {
    private let trading: any VicuTradingServicing

    init(trading: any VicuTradingServicing) {
        self.trading = trading
    }

    func capabilities(for context: ActiveAccountContext) -> BrokerCapabilities {
        context.brokerProvider == .longbridge ? .longbridge : .alpaca
    }

    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount {
        try await trading.getAccount(target: makeTarget(from: context))
    }

    func fetchAsset(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaAsset {
        try await trading.getAsset(target: makeTarget(from: context), symbolOrAssetID: symbolOrAssetID)
    }

    func fetchMarketSchedule(
        startDate: String?,
        endDate: String?,
        context: ActiveAccountContext
    ) async throws -> BrokerMarketSchedule {
        try await trading.getMarketSchedule(
            target: makeTarget(from: context),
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
            target: makeTarget(from: context),
            range: range,
            accountCreatedAt: accountCreatedAt
        )
    }

    func fetchPositions(context: ActiveAccountContext) async throws -> [AlpacaPosition] {
        try await trading.listPositions(target: makeTarget(from: context))
    }

    func fetchOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaPosition? {
        let query = symbolOrAssetID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        let positions = try await trading.listPositions(target: makeTarget(from: context))
        return positions.first { position in
            position.symbol.caseInsensitiveCompare(query) == .orderedSame
                || position.assetID?.caseInsensitiveCompare(query) == .orderedSame
        }
    }

    func closeOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaOrder {
        try await trading.closePosition(
            target: makeTarget(from: context),
            symbolOrAssetID: symbolOrAssetID
        )
    }

    func fetchRecentOrders(context: ActiveAccountContext) async throws -> [AlpacaOrder] {
        try await trading.listOrders(
            target: makeTarget(from: context),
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
            target: makeTarget(from: context),
            status: "closed",
            limit: limit,
            symbols: [normalized],
            after: after,
            nested: false
        )
    }

    func fetchOrder(id: String, nested: Bool, context: ActiveAccountContext) async throws -> AlpacaOrder {
        try await trading.getOrder(
            target: makeTarget(from: context),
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
            target: makeTarget(from: context),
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
            target: makeTarget(from: context),
            orderID: id,
            request: request
        )
    }

    func cancelOrder(id: String, context: ActiveAccountContext) async throws {
        try await trading.cancelOrder(target: makeTarget(from: context), orderID: id)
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

    private func makeTarget(from context: ActiveAccountContext) -> VicuAccountTargetDTO {
        VicuAccountTargetDTO(
            provider: context.brokerProvider,
            environment: context.environment,
            identityID: context.identityID
        )
    }
}
