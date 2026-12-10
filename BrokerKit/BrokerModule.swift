import SwiftUI

protocol BrokerModule: Sendable {
    var provider: BrokerProvider { get }
    var features: Set<BrokerFeature> { get }
    var brand: BrokerBrand { get }
    var environments: [TradeEnvironment] { get }

    func features(for environment: TradeEnvironment) -> Set<BrokerFeature>

    func displayName(locale: Locale) -> String
    func disclosureGrant(locale: Locale) -> String
    func disclosureDisclaimer(locale: Locale) -> String

    @MainActor
    func makeSession(for context: ActiveAccountContext, core: BrokerCoreServices) -> any BrokerSession
}

extension BrokerModule {
    var environments: [TradeEnvironment] { provider.environments }
    func features(for environment: TradeEnvironment) -> Set<BrokerFeature> { features }
    func displayName(locale: Locale) -> String { L10n.Broker.name(provider, locale: locale) }
    func disclosureGrant(locale: Locale) -> String { L10n.Broker.disclosureGrant(provider, locale: locale) }
    func disclosureDisclaimer(locale: Locale) -> String { L10n.Broker.disclosureDisclaimer(provider, locale: locale) }
}

@MainActor
protocol BrokerSession: AnyObject {
    func content(for slot: BrokerSlot, isEnabled: (BrokerFeature) -> Bool) -> AnyView?
    func loadIfNeeded(_ slot: BrokerSlot) async
    func refresh(_ slot: BrokerSlot) async throws
    func orderLimits(symbol: String, side: OrderSide, price: Decimal) async throws -> BrokerOrderLimits
    func cancel()
}

struct BrokerOrderLimits: Sendable, Equatable {
    var maxCashBuyQuantity: Decimal?
    var maxMarginBuyQuantity: Decimal?
    var maxShortQuantity: Decimal?
}

extension BrokerSession {
    func content(for slot: BrokerSlot, isEnabled: (BrokerFeature) -> Bool) -> AnyView? { nil }
    func loadIfNeeded(_ slot: BrokerSlot) async {}
    func refresh(_ slot: BrokerSlot) async throws {}
    func orderLimits(symbol: String, side: OrderSide, price: Decimal) async throws -> BrokerOrderLimits {
        throw BrokerError.unsupportedCapability(L10n.VicuOAuth.featureUnsupportedInManaged(locale: AppLocale.current))
    }
    func cancel() {}
}
