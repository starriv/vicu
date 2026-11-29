import Foundation

protocol HomeServicing: Sendable {
    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount
    func fetchAccountActivities(
        pageSize: Int,
        pageToken: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaAccountActivitiesPage
}

struct HomeService: HomeServicing {
    private let broker: any BrokerGateway

    init(broker: any BrokerGateway) {
        self.broker = broker
    }

    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount {
        try await broker.fetchAccount(context: context)
    }

    func fetchAccountActivities(
        pageSize: Int,
        pageToken: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaAccountActivitiesPage {
        try await broker.fetchAccountActivities(
            pageSize: pageSize,
            pageToken: pageToken,
            context: context
        )
    }
}
