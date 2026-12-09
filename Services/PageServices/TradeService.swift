import Foundation

protocol TradeServicing: Sendable {
    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount
    func fetchOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaPosition?
    func submitOrder(
        _ draft: OrderDraft,
        clientOrderID: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaOrder
}

struct TradeService: TradeServicing {
    private let broker: any BrokerGateway

    init(broker: any BrokerGateway) {
        self.broker = broker
    }

    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount {
        try await broker.fetchAccount(context: context)
    }

    func fetchOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaPosition? {
        try await broker.fetchOpenPosition(symbolOrAssetID: symbolOrAssetID, context: context)
    }

    func submitOrder(
        _ draft: OrderDraft,
        clientOrderID: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaOrder {
        try await broker.submitOrder(draft, clientOrderID: clientOrderID, context: context)
    }
}
