import Foundation

protocol BrokerRPCPosting: Sendable {
    func post<Request: Encodable & Sendable, Response: Decodable & Sendable>(
        path: String,
        body: Request,
        context: ActiveAccountContext
    ) async throws -> Response
}

struct BrokerCoreServices: Sendable {
    let rpc: any BrokerRPCPosting
    let trading: any VicuTradingServicing
}
