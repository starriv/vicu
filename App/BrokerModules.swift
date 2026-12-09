import Foundation

extension BrokerCatalog {
    /// The only place in the app that lists the brokers.
    static let app = BrokerCatalog(
        modules: [AlpacaModule(), LongbridgeModule()],
        flags: LocalFeatureFlags.allOn
    )
}
