import Observation
import SwiftUI

@MainActor
@Observable
final class BrokerRuntime {
    let catalog: BrokerCatalog
    @ObservationIgnored private let core: BrokerCoreServices
    private(set) var context: ActiveAccountContext?
    private(set) var session: (any BrokerSession)?
    private(set) var precision: BrokerPrecision = .alpacaDefault

    init(catalog: BrokerCatalog, core: BrokerCoreServices) {
        self.catalog = catalog
        self.core = core
    }

    func isEnabled(_ feature: BrokerFeature) -> Bool {
        guard let context else { return false }
        return catalog.isEnabled(feature, for: context.brokerProvider, environment: context.environment)
    }

    func activate(_ newContext: ActiveAccountContext?, precision: BrokerPrecision? = nil) {
        if let precision {
            self.precision = precision
        } else {
            self.precision = AppPrecision.precision(for: newContext?.brokerProvider)
        }
        guard newContext != context else { return }
        session?.cancel()
        context = newContext
        session = newContext.flatMap { context in
            catalog.module(for: context.brokerProvider)?.makeSession(for: context, core: core)
        }
    }

    func setPrecision(_ next: BrokerPrecision) {
        if precision != next {
            precision = next
        }
    }

    func loadIfNeeded(_ slot: BrokerSlot) async {
        await session?.loadIfNeeded(slot)
    }
}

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
