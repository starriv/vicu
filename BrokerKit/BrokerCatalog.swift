import Foundation

struct BrokerCatalog: Sendable {
    private let modules: [BrokerProvider: any BrokerModule]
    private let flags: any FeatureFlags

    init(modules: [any BrokerModule], flags: any FeatureFlags) {
        self.modules = Dictionary(modules.map { ($0.provider, $0) }, uniquingKeysWith: { first, _ in first })
        self.flags = flags
    }

    func module(for provider: BrokerProvider) -> (any BrokerModule)? {
        modules[provider]
    }

    func isEnabled(_ feature: BrokerFeature, for provider: BrokerProvider) -> Bool {
        guard let module = modules[provider] else { return false }
        return module.features.contains(feature) && flags.isOn(feature)
    }

    func isEnabled(_ feature: BrokerFeature, for provider: BrokerProvider, environment: TradeEnvironment) -> Bool {
        guard let module = modules[provider] else { return false }
        return module.features(for: environment).contains(feature) && flags.isOn(feature)
    }
}
