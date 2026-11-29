import Foundation

protocol PortfolioServicing: Sendable {
    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount
    func fetchPositions(context: ActiveAccountContext) async throws -> [AlpacaPosition]
    func fetchOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaPosition?
    func closeOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaOrder
    func fetchPortfolioHistory(
        range: PortfolioHistoryRange,
        accountCreatedAt: String?,
        context: ActiveAccountContext
    ) async throws -> [PortfolioHistoryPoint]
}

struct PortfolioService: PortfolioServicing {
    private let broker: any BrokerGateway

    init(broker: any BrokerGateway) {
        self.broker = broker
    }

    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount {
        try await broker.fetchAccount(context: context)
    }

    func fetchPositions(context: ActiveAccountContext) async throws -> [AlpacaPosition] {
        try await broker.fetchPositions(context: context)
    }

    func fetchOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaPosition? {
        try await broker.fetchOpenPosition(symbolOrAssetID: symbolOrAssetID, context: context)
    }

    func closeOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaOrder {
        try await broker.closeOpenPosition(symbolOrAssetID: symbolOrAssetID, context: context)
    }

    func fetchPortfolioHistory(
        range: PortfolioHistoryRange,
        accountCreatedAt: String?,
        context: ActiveAccountContext
    ) async throws -> [PortfolioHistoryPoint] {
        try await broker.fetchPortfolioHistory(
            range: range,
            accountCreatedAt: accountCreatedAt,
            context: context
        )
    }
}
