import Foundation

/// The core every brokerage account supports, served by `vicu.app.v1.BrokerageService`.
protocol BrokerageServicing: Sendable {
    func getPortfolio(context: ActiveAccountContext) async throws -> BrokeragePortfolio
    func getInstrument(symbol: String) async throws -> AlpacaAsset
}

extension BrokerageServicing {
    func getInstrument(symbol: String) async throws -> AlpacaAsset {
        throw APIClientError.emptyResponse
    }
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

    func getInstrument(symbol: String) async throws -> AlpacaAsset {
        let normalized = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty else {
            throw APIClientError.invalidResponse
        }
        let response: GetInstrumentResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Brokerage.getInstrument,
            body: GetInstrumentRequestDTO(symbol: normalized),
            auth: .requiredAppSession
        )
        guard let instrument = response.instrument else {
            throw APIClientError.emptyResponse
        }
        let asset = instrument.toAlpacaAsset()
        guard !asset.symbol.isEmpty else {
            throw APIClientError.emptyResponse
        }
        return asset
    }
}
