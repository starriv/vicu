import Foundation

protocol FeatureFlags: Sendable {
    func isOn(_ feature: BrokerFeature) -> Bool
}

struct LocalFeatureFlags: FeatureFlags {
    var off: Set<BrokerFeature> = []

    static let allOn = LocalFeatureFlags()

    func isOn(_ feature: BrokerFeature) -> Bool {
        !off.contains(feature)
    }
}
