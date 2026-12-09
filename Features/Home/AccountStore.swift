import Foundation
import Observation

/// The active account's core funds from `BrokerageService.GetPortfolio`.
/// Kept on `AppModel` so the account page shows the last result on its first frame.
@MainActor
@Observable
final class AccountStore {
    private(set) var account: BrokerageAccount?
    /// The first load failed and there is nothing to show.
    private(set) var loadFailed = false
    @ObservationIgnored private var identityID: String?
    /// Bumped by every load or reset, so a slower, older response never replaces a newer one.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var activeLoadCount = 0
    @ObservationIgnored private var lastAppliedRequestStart: Date?

    func reset() {
        account = nil
        loadFailed = false
        identityID = nil
        // `activeLoadCount` stays: loads still running decrement it when they end.
        lastAppliedRequestStart = nil
        generation += 1
    }

    /// Takes the account from a `GetPortfolio` another screen (Home) already made, so the account
    /// page opens on it without a request of its own.
    func apply(_ account: BrokerageAccount, identityID: String, requestedAt: Date? = nil) {
        if self.identityID == identityID, activeLoadCount > 0 {
            return
        }
        if self.identityID == identityID,
           let requestedAt,
           let lastAppliedRequestStart,
           requestedAt < lastAppliedRequestStart {
            return
        }
        self.identityID = identityID
        self.account = account
        loadFailed = false
        if let requestedAt {
            self.lastAppliedRequestStart = max(self.lastAppliedRequestStart ?? requestedAt, requestedAt)
        }
        generation += 1
    }

    /// Loads the account's funds. Returns the error when a refresh fails while earlier data is still
    /// on screen, so the page can report it without replacing that data.
    @discardableResult
    func load(context: ActiveAccountContext, service: any BrokerageServicing) async -> Error? {
        if identityID != context.identityID {
            account = nil
            identityID = context.identityID
            lastAppliedRequestStart = nil
        }
        // A retry after a failed first load goes back to the placeholder while it runs.
        loadFailed = false
        let startedAt = Date()
        activeLoadCount += 1
        defer { activeLoadCount -= 1 }
        generation += 1
        let requestGeneration = generation

        do {
            let portfolio = try await service.getPortfolio(context: context)
            guard requestGeneration == generation else { return nil }
            account = portfolio.account
            lastAppliedRequestStart = max(lastAppliedRequestStart ?? startedAt, startedAt)
            return nil
        } catch where error.isRequestCancellation {
            // The page went away mid-load: it loads again when it reappears, so show no error.
            // A request cancelled underneath us, with nothing on screen, would otherwise leave the
            // placeholder up with no way to retry.
            if !Task.isCancelled, requestGeneration == generation, account == nil {
                loadFailed = true
            }
            return nil
        } catch {
            guard requestGeneration == generation else { return nil }
            if account == nil {
                loadFailed = true
                return nil
            }
            return error
        }
    }
}
