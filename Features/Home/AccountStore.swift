import Foundation
import Observation

@MainActor
@Observable
final class AccountStore {
    private(set) var account: BrokerageAccount?
    private(set) var loadFailed = false
    @ObservationIgnored private var identityID: String?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var activeLoadCount = 0
    @ObservationIgnored private var lastAppliedRequestStart: Date?

    func reset() {
        account = nil
        loadFailed = false
        identityID = nil
        lastAppliedRequestStart = nil
        generation += 1
    }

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

    @discardableResult
    func load(context: ActiveAccountContext, service: any BrokerageServicing) async -> Error? {
        if identityID != context.identityID {
            account = nil
            identityID = context.identityID
            lastAppliedRequestStart = nil
        }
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
