import Observation
import SwiftUI

/// The active account's broker module and its session.
@MainActor
@Observable
final class BrokerRuntime {
    let catalog: BrokerCatalog
    @ObservationIgnored private let core: BrokerCoreServices
    private(set) var context: ActiveAccountContext?
    private(set) var session: (any BrokerSession)?

    init(catalog: BrokerCatalog, core: BrokerCoreServices) {
        self.catalog = catalog
        self.core = core
    }

    /// Whether the active account's broker supports `feature` and our flag for it is on.
    func isEnabled(_ feature: BrokerFeature) -> Bool {
        guard let context else { return false }
        return catalog.isEnabled(feature, for: context.brokerProvider)
    }

    /// Called when the active account changes; `nil` means signed out.
    /// A new account always gets a new session, so no state carries over between accounts.
    func activate(_ newContext: ActiveAccountContext?) {
        guard newContext != context else { return }
        session?.cancel()
        context = newContext
        session = newContext.flatMap { context in
            catalog.module(for: context.brokerProvider)?.makeSession(for: context, core: core)
        }
    }

    func loadIfNeeded(_ slot: BrokerSlot) async {
        await session?.loadIfNeeded(slot)
    }
}

/// Shows the active broker's content for `slot`, or nothing.
struct BrokerSlotView: View {
    @Environment(BrokerRuntime.self) private var runtime
    private let slot: BrokerSlot

    init(_ slot: BrokerSlot) {
        self.slot = slot
    }

    var body: some View {
        runtime.session?.content(for: slot, isEnabled: runtime.isEnabled)
    }
}
