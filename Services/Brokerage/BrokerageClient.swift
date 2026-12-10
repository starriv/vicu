import Foundation

protocol BrokerageServicing: Sendable {
    func getPortfolio(context: ActiveAccountContext) async throws -> BrokeragePortfolio
    func getInstrument(symbol: String) async throws -> AlpacaAsset
    func getTradingCalendar(startDate: String?, endDate: String?) async throws -> BrokerMarketSchedule
}

extension BrokerageServicing {
    func getInstrument(symbol: String) async throws -> AlpacaAsset {
        throw APIClientError.emptyResponse
    }

    func getTradingCalendar(startDate: String?, endDate: String?) async throws -> BrokerMarketSchedule {
        throw APIClientError.emptyResponse
    }
}

private struct GetTradingCalendarRequestDTO: Encodable, Sendable {
    let startDate: String?
    let endDate: String?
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
            sessionCoordinator: sessionCoordinator,
            retryPolicy: .onStaleConnection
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
            auth: .requiredAppSession,
            retryPolicy: .onStaleConnection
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

    func getTradingCalendar(startDate: String?, endDate: String?) async throws -> BrokerMarketSchedule {
        let response: GetMarketScheduleResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Brokerage.getTradingCalendar,
            body: GetTradingCalendarRequestDTO(
                startDate: VicuProtoJSON.nonEmptyString(startDate),
                endDate: VicuProtoJSON.nonEmptyString(endDate)
            ),
            auth: .requiredAppSession,
            retryPolicy: .onStaleConnection
        )
        guard let clock = response.clock else {
            throw APIClientError.invalidResponse
        }
        return BrokerMarketSchedule(
            clock: clock.toAlpacaMarketClock(),
            calendar: response.calendar.map { $0.toAlpacaCalendarDay() },
            overnightCalendar: response.overnightCalendar.map { $0.toAlpacaCalendarDay() }
        )
    }
}
