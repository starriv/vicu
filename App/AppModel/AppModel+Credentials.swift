import CryptoKit
import Foundation

extension AppModel {
    func bootstrap() async {
        isCredentialBootstrapComplete = false
        let generation = nextCredentialOperationGeneration()
        await loadAccountState(for: environment, generation: generation, completesBootstrap: true)
    }

    func updateEnvironment(_ newEnvironment: TradeEnvironment) async {
        let generation = nextCredentialOperationGeneration()
        environment = newEnvironment
        await resetActiveSessionState()
        await loadAccountState(for: newEnvironment, generation: generation)
    }

    func resetActiveSessionState() async {
        portfolioHistoryTask?.cancel()
        portfolioHistoryTask = nil
        services.vicuMarketStream.reset()
        stopAllTopicSubscriptions()
        await liveActivities.stop()
        pendingOrdersListRequest = nil
        pendingOrderDetailRequest = nil
        pendingCancellationOrderID = nil
        connectionDiagnostics = nil
        clearCredentialMessage()
        portfolio.clear()
        accountStore.reset()
        resetMarketOverviewCache()
        resetFavoriteMarketSymbols()
        resetMarketSearchCaches()
    }

    func testSavedConnection() async {
        guard let activeContext = activeAccountContext else {
            credentialsStatus = .missing
            return
        }

        let generation = nextCredentialOperationGeneration()
        await verifyManagedAccountContext(activeContext, generation: generation)
    }

    func loadAccountState(
        for environment: TradeEnvironment,
        generation: Int,
        completesBootstrap: Bool = false
    ) async {
        vicuSession = try? services.vicuSessionStore.load()
        guard isCurrentCredentialOperation(generation, environment: environment) else {
            completeCredentialBootstrapIfNeeded(completesBootstrap)
            return
        }

        recomputeActiveAccountContext()

        if let activeContext = activeAccountContext {
            await hydrateCachedMarketsFromDisk()
            completeCredentialBootstrapIfNeeded(completesBootstrap)
            guard isCurrentCredentialOperation(generation, environment: environment) else {
                return
            }
            await verifyManagedAccountContext(activeContext, generation: generation)
        } else {
            connectionDiagnostics = nil
            resetMarketOverviewCache()
            credentialsStatus = .missing
            portfolio.clear()
            resetFavoriteMarketSymbols()
            if isGuestSession {
                clearCredentialMessage()
                if completesBootstrap {
                    selectedTab = .markets
                }
                completeCredentialBootstrapIfNeeded(completesBootstrap)
                prewarmMarketsIfNeeded()
                return
            }
            if expiredOAuthIdentity != nil {
                setCredentialMessage(
                    L10n.VicuOAuth.reconnectRequiredError(
                        environment: environment.titleText(locale: appLanguage.locale),
                        locale: appLanguage.locale
                    )
                )
            } else {
                clearCredentialMessage()
            }
            completeCredentialBootstrapIfNeeded(completesBootstrap)
        }
    }

    func setCredentialMessage(_ message: String) {
        credentialMessage = message
        lastError = message
    }

    func clearCredentialMessage() {
        credentialMessage = nil
        lastError = nil
    }

    func credentialErrorMessage(for error: Error) -> String {
        APIErrorDisplayMessage.message(for: error, locale: appLanguage.locale)
    }

    private func completeCredentialBootstrapIfNeeded(_ shouldComplete: Bool) {
        guard shouldComplete else {
            return
        }

        isCredentialBootstrapComplete = true
    }

    func nextCredentialOperationGeneration() -> Int {
        credentialOperationGeneration += 1
        return credentialOperationGeneration
    }

    func isCurrentCredentialOperation(_ generation: Int, environment: TradeEnvironment) -> Bool {
        credentialOperationGeneration == generation && self.environment == environment
    }

    func isCurrentAccountContext(_ context: ActiveAccountContext) -> Bool {
        guard let current = activeAccountContext else {
            return false
        }
        return current.environment == context.environment && current.identityID == context.identityID
    }

    func verifyManagedAccountContext(_ context: ActiveAccountContext, generation: Int) async {
        guard isCurrentCredentialOperation(generation, environment: context.environment) else {
            return
        }
        credentialsStatus = .testing(context.environment)
        clearCredentialMessage()

        let startedAt = Date()
        let endpoint = Self.connectionCheckEndpoint

        do {
            async let refreshUserTask: Void = refreshVicuUserSessionSilently()
            let account = try await services.portfolio.fetchAccount(context: context)
            _ = await refreshUserTask

            guard isCurrentCredentialOperation(generation, environment: context.environment) else {
                return
            }
            recordConnectionDiagnostics(
                environment: context.environment,
                endpoint: endpoint,
                startedAt: startedAt,
                statusCode: 200,
                succeeded: true,
                failureMessage: nil
            )
            portfolio.applyAccount(account)
            credentialsStatus = .connected(context.environment)
            clearCredentialMessage()
            prewarmMarketsIfNeeded()
            await refresh()
        } catch where error.isRequestCancellation {
            guard isCurrentCredentialOperation(generation, environment: context.environment) else {
                return
            }
            credentialsStatus = .untested(context.environment)
        } catch {
            guard isCurrentCredentialOperation(generation, environment: context.environment) else {
                return
            }
            let message = credentialErrorMessage(for: error)
            recordConnectionDiagnostics(
                environment: context.environment,
                endpoint: endpoint,
                startedAt: startedAt,
                statusCode: apiStatusCode(from: error),
                succeeded: false,
                failureMessage: message
            )
            if error.isAuthenticationFailure {
                vicuSession = try? services.vicuSessionStore.load()
                recomputeActiveAccountContext()
                credentialsStatus = .failed(context.environment, message: message)
            } else {
                credentialsStatus = .untested(context.environment)
            }
            setCredentialMessage(message)
        }
    }

    static var connectionCheckEndpoint: String {
        APIPaths.VicuServer.resolvedBaseURL
            .appendingPathComponent(APIPaths.VicuServer.Trading.getAccount)
            .absoluteString
    }

    private func recordConnectionDiagnostics(
        environment: TradeEnvironment,
        endpoint: String,
        startedAt: Date,
        statusCode: Int?,
        succeeded: Bool,
        failureMessage: String?
    ) {
        let completedAt = Date()
        let latency = max(0, Int((completedAt.timeIntervalSince(startedAt) * 1_000).rounded()))
        connectionDiagnostics = ConnectionDiagnostics(
            environment: environment,
            endpoint: endpoint,
            latencyMilliseconds: latency,
            httpStatusCode: statusCode,
            checkedAt: completedAt,
            succeeded: succeeded,
            failureMessage: failureMessage
        )
    }

    private func apiStatusCode(from error: Error) -> Int? {
        if let apiError = error as? APIClientError {
            return apiError.statusCode
        }
        if let serverError = error as? VicuServerError {
            return serverError.statusCode
        }
        return nil
    }
}
