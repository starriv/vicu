import SwiftUI

/// One broker's own code: the features it supports and the content it adds to shared screens.
/// Only the composition root (`App/BrokerModules.swift`) lists the modules.
protocol BrokerModule: Sendable {
    var provider: BrokerProvider { get }
    /// Every feature this broker supports: core variances plus its own.
    var features: Set<BrokerFeature> { get }
    var brand: BrokerBrand { get }
    var environments: [TradeEnvironment] { get }

    func displayName(locale: Locale) -> String
    func disclosureGrant(locale: Locale) -> String
    func disclosureDisclaimer(locale: Locale) -> String

    /// State for one signed-in account. It is dropped and rebuilt whenever the active account changes.
    @MainActor
    func makeSession(for context: ActiveAccountContext, core: BrokerCoreServices) -> any BrokerSession
}

extension BrokerModule {
    var environments: [TradeEnvironment] { provider.environments }
    func displayName(locale: Locale) -> String { L10n.Broker.name(provider, locale: locale) }
    func disclosureGrant(locale: Locale) -> String { L10n.Broker.disclosureGrant(provider, locale: locale) }
    func disclosureDisclaimer(locale: Locale) -> String { L10n.Broker.disclosureDisclaimer(provider, locale: locale) }
}

/// A broker module's state and content for one account.
@MainActor
protocol BrokerSession: AnyObject {
    /// What this broker puts in `slot`; `nil` leaves the slot empty.
    func content(for slot: BrokerSlot, isEnabled: (BrokerFeature) -> Bool) -> AnyView?
    /// Loads initial data for `slot` if it has not been loaded or failed yet.
    func loadIfNeeded(_ slot: BrokerSlot) async
    /// Called when the shared screen around `slot` is pulled to refresh. Throws when the refresh
    /// failed while earlier content is still on screen, so the screen can report it.
    func refresh(_ slot: BrokerSlot) async throws
    /// The broker's estimate of the largest whole-share order for `symbol` at `price`.
    /// Only called when the module declares `.orderLimits`.
    func orderLimits(symbol: String, side: OrderSide, price: Decimal) async throws -> BrokerOrderLimits
    /// Cancels any in-flight requests owned by this session before it is discarded.
    func cancel()
}

/// Whole-share order limits a broker estimated for one symbol, side and price. `nil` means the broker
/// gave no figure, and the trade screen falls back to buying power.
struct BrokerOrderLimits: Sendable, Equatable {
    /// Buy: shares payable from cash alone.
    var maxCashBuyQuantity: Decimal?
    /// Buy: shares payable when borrowing, cash included.
    var maxMarginBuyQuantity: Decimal?
    /// Sell: shares one order can sell short when none are held.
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
