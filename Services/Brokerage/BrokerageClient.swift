import Foundation

/// The core every brokerage account supports, served by `vicu.app.v1.BrokerageService`.
protocol BrokerageServicing: Sendable {
    func getPortfolio(context: ActiveAccountContext) async throws -> BrokeragePortfolio
}

struct VicuBrokerageClient: BrokerageServicing {
    let connect: VicuConnectTransport
    let sessionCoordinator: VicuSessionCoordinator

    func getPortfolio(context: ActiveAccountContext) async throws -> BrokeragePortfolio {
        let response: GetPortfolioResponseDTO = try await connect.postBrokerRPC(
            path: APIPaths.VicuServer.Brokerage.getPortfolio,
            body: GetPortfolioRequestDTO(identityId: context.identityID),
            environment: context.environment,
            identityID: context.identityID,
            sessionCoordinator: sessionCoordinator
        )
        guard let account = response.account else {
            throw APIClientError.invalidResponse
        }
        return BrokeragePortfolio(
            account: account.toModel(),
            holdings: (response.holdings ?? []).compactMap { $0.toModel() }
        )
    }
}
