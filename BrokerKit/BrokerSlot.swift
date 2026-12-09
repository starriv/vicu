import Foundation

/// A place on a shared screen where the active broker's module may add its own content.
enum BrokerSlot: Hashable, Sendable {
    /// Below the core sections of the account page.
    case accountDetail
}
