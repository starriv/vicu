import Foundation

protocol BrokerRPCPosting: Sendable {
    func post<Request: Encodable & Sendable, Response: Decodable & Sendable>(
        path: String,
        body: Request,
        context: ActiveAccountContext,
        retryOnStaleConnection: Bool
    ) async throws -> Response
}

extension BrokerRPCPosting {
    func post<Request: Encodable & Sendable, Response: Decodable & Sendable>(
        path: String,
        body: Request,
        context: ActiveAccountContext
    ) async throws -> Response {
        try await post(
            path: path,
            body: body,
            context: context,
            retryOnStaleConnection: false
        )
    }
}

struct BrokerCoreServices: Sendable {
    let rpc: any BrokerRPCPosting
    let trading: any VicuTradingServicing
}
