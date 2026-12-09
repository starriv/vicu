import Foundation

/// Our own switch for each feature, on top of what the broker supports (rollouts, remote kill switches).
protocol FeatureFlags: Sendable {
    func isOn(_ feature: BrokerFeature) -> Bool
}

/// Flags decided on the device: everything is on unless listed as off.
struct LocalFeatureFlags: FeatureFlags {
    var off: Set<BrokerFeature> = []

    static let allOn = LocalFeatureFlags()

    func isOn(_ feature: BrokerFeature) -> Bool {
        !off.contains(feature)
    }
}
