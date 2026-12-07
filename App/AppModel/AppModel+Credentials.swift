import CryptoKit
import Foundation

extension AppModel {
    func bootstrap() async {
        isCredentialBootstrapComplete = false
        let generation = nextCredentialOperationGeneration()
        await loadAccountState(for: environment, generation: generation, completesBootstrap: true)
    }

    @discardableResult
    func testConnection(keyID: String, secretKey: String) async -> Bool {
        guard let candidate = makeCredentials(keyID: keyID, secretKey: secretKey) else {
            setCredentialMessage(L10n.Credentials.apiKeyRequired(locale: appLanguage.locale))
            credentialsStatus = .missing
            return false
        }

        let generation = nextCredentialOperationGeneration()
        credentialsStatus = .testing(candidate.environment)
        connectionDiagnostics = nil
        verifiedCredentialFingerprint = nil
        clearCredentialMessage()

        do {
            try await testAlpacaConnection(credentials: candidate, generation: generation)
            guard isCurrentCredentialOperation(generation, environment: candidate.environment) else {
                return false
            }
            verifiedCredentialFingerprint = credentialVerificationFingerprint(candidate)
            credentialsStatus = .verified(candidate.environment)
            return true
        } catch where error.isRequestCancellation {
            guard isCurrentCredentialOperation(generation, environment: candidate.environment) else {
                return false
            }
            credentialsStatus = .untested(candidate.environment)
            return false
        } catch {
            guard isCurrentCredentialOperation(generation, environment: candidate.environment) else {
                return false
            }
            let message = credentialErrorMessage(for: error)
            credentialsStatus = .failed(candidate.environment, message: message)
            setCredentialMessage(message)
            return false
        }
    }

    @discardableResult
    func connectAndSaveCredentials(keyID: String, secretKey: String) async -> CredentialConnectResult {
        guard let newCredentials = makeCredentials(keyID: keyID, secretKey: secretKey) else {
            let message = L10n.Credentials.apiKeyRequired(locale: appLanguage.locale)
            setCredentialMessage(message)
            credentialsStatus = .missing
            return .failure(message)
        }

        let generation = nextCredentialOperationGeneration()
        credentialsStatus = .testing(newCredentials.environment)
        connectionDiagnostics = nil
        verifiedCredentialFingerprint = nil
        clearCredentialMessage()

        do {
            try await testAlpacaConnection(credentials: newCredentials, generation: generation)
            guard isCurrentCredentialOperation(generation, environment: newCredentials.environment) else {
                return .cancelled
            }

            guard persistVerifiedCredentials(newCredentials, generation: generation) else {
                return .failure(credentialMessage ?? L10n.Credentials.testRequired(locale: appLanguage.locale))
            }

            return .success(newCredentials.environment)
        } catch where error.isRequestCancellation {
            guard isCurrentCredentialOperation(generation, environment: newCredentials.environment) else {
                return .cancelled
            }
            credentialsStatus = .untested(newCredentials.environment)
            return .cancelled
        } catch {
            guard isCurrentCredentialOperation(generation, environment: newCredentials.environment) else {
                return .cancelled
            }
            let message = credentialErrorMessage(for: error)
            credentialsStatus = .failed(newCredentials.environment, message: message)
            setCredentialMessage(message)
            return .failure(message)
        }
    }

    @discardableResult
    func saveCredentials(keyID: String, secretKey: String) async -> Bool {
        guard let newCredentials = makeCredentials(keyID: keyID, secretKey: secretKey) else {
            setCredentialMessage(L10n.Credentials.apiKeyRequired(locale: appLanguage.locale))
            credentialsStatus = .missing
            return false
        }

        guard verifiedCredentialFingerprint == credentialVerificationFingerprint(newCredentials) else {
            setCredentialMessage(L10n.Credentials.testRequired(locale: appLanguage.locale))
            credentialsStatus = .untested(newCredentials.environment)
            return false
        }

        let generation = nextCredentialOperationGeneration()
        return persistVerifiedCredentials(newCredentials, generation: generation)
    }

    private func persistVerifiedCredentials(_ newCredentials: AlpacaCredentials, generation: Int) -> Bool {
        guard isCurrentCredentialOperation(generation, environment: newCredentials.environment) else {
            return false
        }

        let previousCredentials = credentials
        do {
            try services.credentialStore.save(newCredentials)
            if let previousCredentials {
                services.stockStream.reset(credentials: previousCredentials)
            }
            services.vicuMarketStream.reset()
            verifiedDirectAccountIDs[newCredentials.environment] = nil
            setDirectCredentials(newCredentials)
            restartActiveTopicSubscriptionsIfNeeded()
            isCredentialBootstrapComplete = true
            selectedTab = .home
            resetMarketOverviewCache()
            resetFavoriteMarketSymbols()
            verifiedCredentialFingerprint = nil
            credentialsStatus = .connected(newCredentials.environment)
            startAccountEventListeners(credentials: newCredentials)
            clearPortfolioSnapshot()
            portfolio.prepareForRefresh()
            clearCredentialMessage()
            Task { @MainActor [weak self] in
                await self?.refresh()
                self?.prewarmMarketsIfNeeded()
            }
            return true
        } catch {
            guard isCurrentCredentialOperation(generation, environment: newCredentials.environment) else {
                return false
            }
            let message = credentialErrorMessage(for: error)
            credentialsStatus = .failed(newCredentials.environment, message: message)
            setCredentialMessage(message)
            return false
        }
    }

    func storedMaskedKeyID(for targetEnvironment: TradeEnvironment) -> String? {
        if let credentials, credentials.environment == targetEnvironment {
            return credentials.maskedKeyID
        }
        return (try? services.credentialStore.load(environment: targetEnvironment))?.maskedKeyID
    }

    func isEnvironmentConfigured(_ targetEnvironment: TradeEnvironment) -> Bool {
        if storedMaskedKeyID(for: targetEnvironment) != nil {
            return true
        }
        if let session = vicuSession, !session.connectedAlpacaIdentities(for: targetEnvironment).isEmpty {
            return true
        }
        return false
    }

    func environmentConnectionDisplaySummary(for targetEnvironment: TradeEnvironment, locale: Locale) -> String? {
        let maskedDirect = storedMaskedKeyID(for: targetEnvironment)
        let connectedOAuth = vicuSession?.connectedAlpacaIdentities(for: targetEnvironment) ?? []

        if let maskedDirect {
            if targetEnvironment == environment, isCurrentAccountOAuthAuthorized {
                return "\(L10n.VicuOAuth.modeHybrid(locale: locale)) · \(maskedDirect)"
            }
            if !connectedOAuth.isEmpty {
                return "\(L10n.VicuOAuth.modeDirectOnly(locale: locale)) · \(maskedDirect)"
            }
            return "\(L10n.VicuOAuth.modeDirectOnly(locale: locale)) · \(maskedDirect)"
        }

        if let preferred = preferredConnectedIdentity(in: connectedOAuth, for: targetEnvironment) {
            return "\(L10n.VicuOAuth.modeManaged(locale: locale)) · \(preferred.shortAccountSuffix)"
        }

        return nil
    }

    @discardableResult
    func connectAndSwitchEnvironment(
        _ targetEnvironment: TradeEnvironment,
        keyID: String,
        secretKey: String
    ) async -> CredentialConnectResult {
        let trimmedKeyID = keyID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSecret = secretKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKeyID.isEmpty, !trimmedSecret.isEmpty else {
            return .failure(L10n.Credentials.apiKeyRequired(locale: appLanguage.locale))
        }

        let newCredentials = AlpacaCredentials(
            keyID: trimmedKeyID,
            secretKey: trimmedSecret,
            environment: targetEnvironment
        )

        do {
            try await services.credentialConnection.testConnection(credentials: newCredentials)
        } catch where error.isRequestCancellation {
            return .cancelled
        } catch {
            return .failure(credentialErrorMessage(for: error))
        }

        let generation = nextCredentialOperationGeneration()
        let previousCredentials = credentials
        do {
            try services.credentialStore.save(newCredentials)
            await resetActiveSessionState(clearingStockStreamFor: previousCredentials)
            environment = targetEnvironment
            verifiedDirectAccountIDs[targetEnvironment] = nil
            setDirectCredentials(newCredentials)
            isCredentialBootstrapComplete = true
            selectedTab = .home
            credentialsStatus = .connected(targetEnvironment)
            startAccountEventListeners(credentials: newCredentials)
            portfolio.prepareForRefresh()
            clearCredentialMessage()
            Task { @MainActor [weak self] in
                guard let self, self.isCurrentCredentialOperation(generation, environment: targetEnvironment) else {
                    return
                }
                await self.refresh()
                self.prewarmMarketsIfNeeded()
            }
            return .success(targetEnvironment)
        } catch {
            return .failure(credentialErrorMessage(for: error))
        }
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

    func invalidateCredentialInput() {
        connectionDiagnostics = nil
        verifiedCredentialFingerprint = nil
        credentialMessage = nil
        if !hasCredentials {
            credentialsStatus = .missing
        } else if !credentialsStatus.isConnected {
            credentialsStatus = .untested(environment)
        }
    }

    func testSavedConnection() async {
        guard let activeContext = activeAccountContext else {
            credentialsStatus = .missing
            return
        }

        let generation = nextCredentialOperationGeneration()
        switch activeContext.route {
        case .direct(let credentials):
            await verifyStoredCredentials(credentials, generation: generation)
        case .vicuManaged:
            await verifyManagedAccountContext(activeContext, generation: generation)
        }
    }

    func clearCredentials() async {
        let generation = nextCredentialOperationGeneration()
        let credentialsToClear = credentials
        // Only the OAuth identity verified for this exact key's account may take over in managed mode.
        let matchedIdentityID = activeAccountContext?.directCredentials != nil
            ? activeAccountContext?.serverOAuthIdentityID
            : nil
        do {
            try services.credentialStore.delete(environment: environment)
            if let matchedIdentityID {
                setPreferredIdentity(matchedIdentityID, for: environment)
            } else if credentialsToClear != nil {
                services.configurationStore.removeValue(
                    for: AppConfigurationKeys.Auth.preferredIdentityID(for: environment)
                )
                services.configurationStore.setValue(
                    true,
                    for: AppConfigurationKeys.Auth.requiresExplicitIdentitySelection(for: environment)
                )
            }
            verifiedDirectAccountIDs[environment] = nil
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
        do {
            vicuSession = try? services.vicuSessionStore.load()
            let storedDirect = try services.credentialStore.load(environment: environment)
            guard isCurrentCredentialOperation(generation, environment: environment) else {
                completeCredentialBootstrapIfNeeded(completesBootstrap)
                return
            }

            setDirectCredentials(storedDirect)

            if let activeContext = activeAccountContext {
                await hydrateCachedMarketsFromDisk()
                completeCredentialBootstrapIfNeeded(completesBootstrap)
                guard isCurrentCredentialOperation(generation, environment: environment) else {
                    return
                }
                switch activeContext.route {
                case .direct(let stored):
                    if vicuSession != nil {
                        Task { @MainActor [weak self] in
                            await self?.refreshVicuUserSessionSilently()
                        }
                    }
                    await verifyStoredCredentials(stored, generation: generation)
                case .vicuManaged:
                    await verifyManagedAccountContext(activeContext, generation: generation)
                }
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
        } catch {
            guard isCurrentCredentialOperation(generation, environment: environment) else {
                completeCredentialBootstrapIfNeeded(completesBootstrap)
                return
            }
            setDirectCredentials(nil)
            connectionDiagnostics = nil
            resetMarketOverviewCache()
            credentialsStatus = .missing
            verifiedCredentialFingerprint = nil
            setCredentialMessage(credentialErrorMessage(for: error))
            portfolio.clear()
            resetFavoriteMarketSymbols()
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
            // A different key may belong to a different Alpaca account: drop the verified id so the
            // hybrid OAuth match waits for this key's own account fetch.
            if let previousEnvironment = credentials?.environment {
                verifiedDirectAccountIDs[previousEnvironment] = nil
            }
            if let newEnvironment = newCredentials?.environment {
                verifiedDirectAccountIDs[newEnvironment] = nil
            }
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

    private func makeCredentials(keyID: String, secretKey: String) -> AlpacaCredentials? {
        let trimmedKeyID = keyID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSecret = secretKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKeyID.isEmpty, !trimmedSecret.isEmpty else {
            return nil
        }

        return AlpacaCredentials(
            keyID: trimmedKeyID,
            secretKey: trimmedSecret,
            environment: environment
        )
    }

    private func credentialVerificationFingerprint(_ credentials: AlpacaCredentials) -> String {
        let rawValue = [
            credentials.environment.rawValue,
            credentials.keyID,
            credentials.secretKey
        ].joined(separator: "\u{1f}")
        let digest = SHA256.hash(data: Data(rawValue.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func verifyStoredCredentials(_ stored: AlpacaCredentials, generation: Int) async {
        guard isCurrentCredentialOperation(generation, environment: stored.environment) else {
            return
        }
        credentialsStatus = .testing(stored.environment)
        connectionDiagnostics = nil
        verifiedCredentialFingerprint = nil
        clearCredentialMessage()

        do {
            try await testAlpacaConnection(credentials: stored, generation: generation)
            guard isCurrentCredentialOperation(generation, environment: stored.environment) else {
                return
            }
            credentialsStatus = .connected(stored.environment)
            clearCredentialMessage()
            startAccountEventListeners(credentials: stored)
            prewarmMarketsIfNeeded()
            await refresh()
        } catch where error.isRequestCancellation {
            guard isCurrentCredentialOperation(generation, environment: stored.environment) else {
                return
            }
            credentialsStatus = .untested(stored.environment)
        } catch {
            guard isCurrentCredentialOperation(generation, environment: stored.environment) else {
                return
            }
            let message = credentialErrorMessage(for: error)
            if error.isAuthenticationFailure {
                credentialsStatus = .failed(stored.environment, message: message)
            } else {
                credentialsStatus = .untested(stored.environment)
            }
            setCredentialMessage(message)
        }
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

    private func testAlpacaConnection(credentials: AlpacaCredentials, generation: Int) async throws {
        let startedAt = Date()

        do {
            try await services.credentialConnection.testConnection(credentials: credentials)
            if isCurrentCredentialOperation(generation, environment: credentials.environment) {
                recordConnectionDiagnostics(
                    environment: credentials.environment,
                    endpoint: credentials.environment.accountEndpoint,
                    startedAt: startedAt,
                    statusCode: 200,
                    succeeded: true
                )
            }
        } catch {
            if isCurrentCredentialOperation(generation, environment: credentials.environment) {
                recordConnectionDiagnostics(
                    environment: credentials.environment,
                    endpoint: credentials.environment.accountEndpoint,
                    startedAt: startedAt,
                    statusCode: apiStatusCode(from: error),
                    succeeded: false
                )
            }
            throw error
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
