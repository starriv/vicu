import Foundation

extension VicuConnectTransport {
    func postBrokerRPC<Request: Encodable & Sendable, Response: Decodable & Sendable>(
        path: String,
        body: Request,
        environment: TradeEnvironment,
        identityID: String?,
        sessionCoordinator: VicuSessionCoordinator,
        retryPolicy: RetryPolicy = .never
    ) async throws -> Response {
        do {
            return try await post(path: path, body: body, auth: .requiredAppSession, retryPolicy: retryPolicy)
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
        context: ActiveAccountContext,
        retryOnStaleConnection: Bool
    ) async throws -> Response {
        try await connect.postBrokerRPC(
            path: path,
            body: body,
            environment: context.environment,
            identityID: context.identityID,
            sessionCoordinator: sessionCoordinator,
            retryPolicy: retryOnStaleConnection ? .onStaleConnection : .never
        )
    }
}
