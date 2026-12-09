import Foundation

/// The registered broker modules and our feature flags. Safe to use off the main actor.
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

    /// Whether `provider`'s module supports `feature` and our flag for it is on.
    func isEnabled(_ feature: BrokerFeature, for provider: BrokerProvider) -> Bool {
        guard let module = modules[provider] else { return false }
        return module.features.contains(feature) && flags.isOn(feature)
    }
}
