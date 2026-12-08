import CryptoKit
import Foundation

extension AppModel {
    func bootstrap() async {
        isCredentialBootstrapComplete = false
        let generation = nextCredentialOperationGeneration()
        await loadAccountState(for: environment, generation: generation, completesBootstrap: true)
    }

    func isEnvironmentConfigured(_ targetEnvironment: TradeEnvironment) -> Bool {
        if let session = vicuSession, !session.connectedBrokerIdentities(for: targetEnvironment).isEmpty {
            return true
        }
        return false
    }

    func environmentConnectionDisplaySummary(for targetEnvironment: TradeEnvironment, locale: Locale) -> String? {
        let connectedOAuth = vicuSession?.connectedBrokerIdentities(for: targetEnvironment) ?? []

        if let preferred = preferredConnectedIdentity(in: connectedOAuth, for: targetEnvironment) {
            return "\(L10n.VicuOAuth.modeManaged(locale: locale)) · \(preferred.localizedDisplayLabel(locale: locale))"
        }

        return nil
    }

    func updateEnvironment(_ newEnvironment: TradeEnvironment) async {
        let generation = nextCredentialOperationGeneration()
        let previousCredentials = credentials
        environment = newEnvironment
        await resetActiveSessionState(clearingStockStreamFor: previousCredentials)
        await loadAccountState(for: newEnvironment, generation: generation)
    }

    func resetActiveSessionState(clearingStockStreamFor oldCredentials: AlpacaCredentials?) async {
        portfolioHistoryTask?.cancel()
        portfolioHistoryTask = nil
        if let oldCredentials {
            services.stockStream.reset(credentials: oldCredentials)
        }
        services.vicuMarketStream.reset()
        stopAllTopicSubscriptions()
        stopAccountEventListeners()
        await liveActivities.stop()
        realtimeCoordinator.clearDeduplicationState()
        pendingOrdersListRequest = nil
        pendingOrderDetailRequest = nil
        pendingCancellationOrderID = nil
        connectionDiagnostics = nil
        verifiedCredentialFingerprint = nil
        clearCredentialMessage()
        portfolio.clear()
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
        switch activeContext.route {
        case .direct:
            await clearCredentials()
        case .vicuManaged:
            await verifyManagedAccountContext(activeContext, generation: generation)
        }
    }

    func clearCredentials() async {
        let generation = nextCredentialOperationGeneration()
        let credentialsToClear = credentials
        do {
            try services.credentialStore.delete(environment: environment)
            await resetActiveSessionState(clearingStockStreamFor: credentialsToClear)
            setDirectCredentials(nil)
            if activeAccountContext != nil {
                await loadAccountState(for: environment, generation: generation)
            } else {
                credentialsStatus = .missing
            }
        } catch {
            guard isCurrentCredentialOperation(generation, environment: environment) else {
                return
            }
            setCredentialMessage(credentialErrorMessage(for: error))
        }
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

        // Local Alpaca API key routing is retired from app entry points; activate server-managed
        // OAuth accounts exclusively so stale Keychain keys never hijack Live connections.
        setDirectCredentials(nil)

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
            verifiedCredentialFingerprint = nil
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

    func setDirectCredentials(_ newCredentials: AlpacaCredentials?) {
        if credentials != newCredentials {
            stopAccountEventListeners()
            realtimeCoordinator.clearDeduplicationState()
            resetMarketSearchCaches()
        }

        isInternalCredentialSync = true
        credentials = newCredentials
        isInternalCredentialSync = false
        recomputeActiveAccountContext()
    }

    func nextCredentialOperationGeneration() -> Int {
        credentialOperationGeneration += 1
        return credentialOperationGeneration
    }

    func isCurrentCredentialOperation(_ generation: Int, environment: TradeEnvironment) -> Bool {
        credentialOperationGeneration == generation && self.environment == environment
    }

    func isCurrentCredentialContext(_ credentials: AlpacaCredentials) -> Bool {
        self.credentials == credentials && environment == credentials.environment
    }

    func isCurrentAccountContext(_ context: ActiveAccountContext) -> Bool {
        guard let current = activeAccountContext else {
            return false
        }
        return current.environment == context.environment && current.route == context.route
    }

    func verifyManagedAccountContext(_ context: ActiveAccountContext, generation: Int) async {
        guard isCurrentCredentialOperation(generation, environment: context.environment) else {
            return
        }
        credentialsStatus = .testing(context.environment)
        connectionDiagnostics = nil
        verifiedCredentialFingerprint = nil
        clearCredentialMessage()

        let startedAt = Date()
        let endpoint = APIPaths.VicuServer.resolvedBaseURL
            .appendingPathComponent(APIPaths.VicuServer.Trading.getAccount)
            .absoluteString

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
                succeeded: true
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
            recordConnectionDiagnostics(
                environment: context.environment,
                endpoint: endpoint,
                startedAt: startedAt,
                statusCode: apiStatusCode(from: error),
                succeeded: false
            )
            let message = credentialErrorMessage(for: error)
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

    private func recordConnectionDiagnostics(
        environment: TradeEnvironment,
        endpoint: String,
        startedAt: Date,
        statusCode: Int?,
        succeeded: Bool
    ) {
        let completedAt = Date()
        let latency = max(0, Int((completedAt.timeIntervalSince(startedAt) * 1_000).rounded()))
        connectionDiagnostics = ConnectionDiagnostics(
            environment: environment,
            endpoint: endpoint,
            latencyMilliseconds: latency,
            httpStatusCode: statusCode,
            checkedAt: completedAt,
            succeeded: succeeded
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
