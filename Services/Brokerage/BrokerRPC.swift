import Foundation

extension VicuConnectTransport {
    /// Posts an RPC that acts on a brokerage account and maps the server's broker errors.
    /// An expired or missing grant marks the identity disconnected, which brings up the reconnect flow.
    func postBrokerRPC<Request: Encodable & Sendable, Response: Decodable & Sendable>(
        path: String,
        body: Request,
        environment: TradeEnvironment,
        identityID: String?,
        sessionCoordinator: VicuSessionCoordinator
    ) async throws -> Response {
        do {
            return try await post(path: path, body: body, auth: .requiredAppSession)
        } catch let serverError as VicuServerError {
            if let reason = serverError.tradingReason {
                switch reason {
                case .brokerOAuthRequired, .brokerOAuthExpired:
                    _ = await sessionCoordinator.markIdentityOAuthDisconnected(
                        environment: environment,
                        identityID: identityID
                    )
                    throw BrokerError.oauthReconnectRequired(
                        environment: environment,
                        identityID: identityID,
                        reason: reason
                    )
                case .brokerRejected:
                    // Normal broker business rejection (buying power, PDT, market closed):
                    // NEVER mutate OAuth connection state.
                    throw BrokerError.brokerRejected(message: serverError.localizedDescription)
                case .brokerOutcomeUnknown:
                    throw BrokerError.outcomeUnknown
                }
            }
            if case .connectError(let statusCode, _, let message, _, _) = serverError, statusCode == 400 {
                throw BrokerError.brokerRejected(message: message)
            }
            throw serverError
        }
    }
}

struct VicuBrokerRPC: BrokerRPCPosting {
    let connect: VicuConnectTransport
    let sessionCoordinator: VicuSessionCoordinator

    func post<Request: Encodable & Sendable, Response: Decodable & Sendable>(
        path: String,
        body: Request,
        context: ActiveAccountContext
    ) async throws -> Response {
        try await connect.postBrokerRPC(
            path: path,
            body: body,
            environment: context.environment,
            identityID: context.identityID,
            sessionCoordinator: sessionCoordinator
        )
    }
}
