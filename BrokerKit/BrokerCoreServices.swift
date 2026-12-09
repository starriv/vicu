import Foundation

/// Posts an RPC on behalf of the active account, with the server's broker errors mapped
/// (an expired grant brings up the reconnect flow).
protocol BrokerRPCPosting: Sendable {
    func post<Request: Encodable & Sendable, Response: Decodable & Sendable>(
        path: String,
        body: Request,
        context: ActiveAccountContext
    ) async throws -> Response
}

/// What the core lends to broker modules.
struct BrokerCoreServices: Sendable {
    /// Broker-specific services on `vicu-server` (for example `LongbridgeService`).
    let rpc: any BrokerRPCPosting
    /// `TradingService`, Alpaca-shaped; only the Alpaca module should still need it.
    let trading: any VicuTradingServicing
}
