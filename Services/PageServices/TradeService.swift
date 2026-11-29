import Foundation

protocol TradeServicing: Sendable {
    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount
    func fetchAsset(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaAsset
    func fetchOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaPosition?
    func fetchCurrentStockSnapshot(
        symbol: String,
        feed: AlpacaMarketDataFeed,
        context: ActiveAccountContext
    ) async throws -> AlpacaResolvedStockSnapshot
    func submitOrder(
        _ draft: OrderDraft,
        clientOrderID: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaOrder
}

struct TradeService: TradeServicing {
    private let broker: any BrokerGateway
    private let markets: any MarketsServicing

    init(broker: any BrokerGateway, markets: any MarketsServicing) {
        self.broker = broker
        self.markets = markets
    }

    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount {
        try await broker.fetchAccount(context: context)
    }

    func fetchAsset(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaAsset {
        try await markets.fetchAsset(symbolOrAssetID: symbolOrAssetID, context: context)
    }

    func fetchOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaPosition? {
        try await broker.fetchOpenPosition(symbolOrAssetID: symbolOrAssetID, context: context)
    }

    func fetchCurrentStockSnapshot(
        symbol: String,
        feed: AlpacaMarketDataFeed,
        context: ActiveAccountContext
    ) async throws -> AlpacaResolvedStockSnapshot {
        try await markets.fetchCurrentStockSnapshot(symbol: symbol, feed: feed, context: context)
    }

    func submitOrder(
        _ draft: OrderDraft,
        clientOrderID: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaOrder {
        try await broker.submitOrder(draft, clientOrderID: clientOrderID, context: context)
    }
}
