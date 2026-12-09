import Foundation
import UIKit

extension AppModel {
    func recomputeActiveAccountContext() {
        let previousContext = activeAccountContext
        let rawPreferred = services.configurationStore.value(
            for: AppConfigurationKeys.Auth.preferredIdentityID(for: environment)
        ).trimmingCharacters(in: .whitespacesAndNewlines)

        let resolution = AccountContextResolver.resolve(
            environment: environment,
            session: vicuSession,
            preferredIdentityID: rawPreferred.isEmpty ? nil : rawPreferred
        )

        activeAccountContext = resolution.context
        expiredOAuthIdentity = resolution.expiredIdentity
        hasCredentials = resolution.context != nil

        let newScope = resolution.context?.cacheScopeID
        if pageCacheScopeID != newScope {
            pageCacheScopeID = newScope
        }

        if previousContext?.identityID != resolution.context?.identityID
            || previousContext?.environment != resolution.context?.environment {
            portfolioHistoryTask?.cancel()
            portfolioHistoryTask = nil
            portfolio.clear()
            watchlistsStore.reset()
            if previousContext != nil {
                resetMarketSearchCaches()
                resetMarketOverviewCache()
                resetFavoriteMarketSymbols()
            }
        }

        if let context = resolution.context {
            let capabilities = services.broker.capabilities(for: context)
            portfolio.isDailyHistory = !capabilities.supportsIntradayHistory
            let supportedRange = capabilities.supportedHistoryRange(portfolio.historyRange)
            if supportedRange != portfolio.historyRange {
                portfolio.selectHistoryRange(supportedRange)
            }
        } else {
            portfolio.isDailyHistory = false
        }

        let currentSessionUserID = vicuSession?.userID
        if currentSessionUserID != lastTopicFollowSessionUserID {
            lastTopicFollowSessionUserID = currentSessionUserID
            if currentSessionUserID != nil, !topicFollows.isEmpty {
                restartActiveTopicSubscriptionsIfNeeded()
            }
        }
    }

    /// Active linked identity matching the currently active server-managed route.
    var activeLinkedIdentity: VicuLinkedIdentity? {
        guard let activeID = activeAccountContext?.identityID else {
            return nil
        }
        return vicuSession?.identities.first(where: { $0.id == activeID })
    }

    /// Localized broker display name for the active connection (e.g. `"长桥"` / `"Longbridge"` or `"Alpaca"`).
    func activeBrokerDisplayName(locale: Locale) -> String? {
        guard let context = activeAccountContext else {
            return nil
        }
        return L10n.Broker.name(context.brokerProvider, locale: locale)
    }

    /// Localized broker-specific username / account label for the active connection.
    func activeBrokerAccountLabel(locale: Locale) -> String? {
        if let activeLinkedIdentity {
            return activeLinkedIdentity.localizedDisplayLabel(locale: locale)
        }
        if let accountNumber = portfolio.account?.accountNumber?.trimmingCharacters(in: .whitespacesAndNewlines),
           !accountNumber.isEmpty {
            return accountNumber
        }
        return nil
    }

    /// Returns the preferred connected identity for `targetEnvironment`, falling back to the first connected one.
    func preferredConnectedIdentity(
        in identities: [VicuLinkedIdentity],
        for targetEnvironment: TradeEnvironment
    ) -> VicuLinkedIdentity? {
        let preferredID = services.configurationStore.value(
            for: AppConfigurationKeys.Auth.preferredIdentityID(for: targetEnvironment)
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        if !preferredID.isEmpty,
           let matched = identities.first(where: { $0.id == preferredID }) {
            return matched
        }
        return identities.first
    }

    func setPreferredIdentity(_ identityID: String, for targetEnvironment: TradeEnvironment) {
        services.configurationStore.setValue(
            identityID,
            for: AppConfigurationKeys.Auth.preferredIdentityID(for: targetEnvironment)
        )
    }

    // MARK: - OAuth Sign-In

    func connectedAccountDisplayID(
        for targetEnvironment: TradeEnvironment,
        provider: BrokerProvider? = nil
    ) -> String? {
        if targetEnvironment == environment,
           provider == nil || provider == activeAccountContext?.brokerProvider,
           let accountNumber = portfolio.account?.accountNumber?.trimmingCharacters(in: .whitespacesAndNewlines),
           !accountNumber.isEmpty {
            return accountNumber
        }

        if let identities = vicuSession?.connectedBrokerIdentities(for: targetEnvironment) {
            let candidates = provider.map { expected in
                identities.filter { $0.brokerProvider == expected }
            } ?? identities
            if let identity = preferredConnectedIdentity(in: candidates, for: targetEnvironment) {
                return identity.localizedDisplayLabel(locale: appLanguage.locale)
            }
        }

        return nil
    }

    func connectedAccountToastMessage(
        for targetEnvironment: TradeEnvironment,
        provider: BrokerProvider? = nil,
        locale: Locale
    ) -> String {
        let fallbackLabel = provider.map { L10n.Broker.name($0, locale: locale) }
            ?? targetEnvironment.titleText(locale: locale)
        let targetLabel = connectedAccountDisplayID(for: targetEnvironment, provider: provider)
            ?? fallbackLabel
        return L10n.Credentials.connected(to: targetLabel, locale: locale)
    }

    /// Signs in with a broker over OAuth and makes the authorized account the active one.
    func signInWithBrokerOAuth(_ target: BrokerOAuthTarget) async -> CredentialConnectResult {
        guard !isOAuthAuthorizing else { return .cancelled }
        isOAuthAuthorizing = true
        defer { isOAuthAuthorizing = false }

        clearCredentialMessage()

        do {
            let previousSession = vicuSession
            let updatedSession = try await loginWithOAuth(target: target)
            await applyAuthenticatedSession(updatedSession, target: target, previousSession: previousSession)
            return .success(target.environment)
        } catch OAuthFlowCancellationError.userCancelled {
            return .cancelled
        } catch where error.isRequestCancellation {
            return .cancelled
        } catch {
            let message = credentialErrorMessage(for: error)
            setCredentialMessage(message)
            return .failure(message)
        }
    }

    /// Re-authorizes an expired brokerage OAuth connection from `OAuthReconnectSheet`.
    @discardableResult
    func reconnectOAuth(_ prompt: OAuthReconnectPrompt) async -> CredentialConnectResult {
        guard !isOAuthAuthorizing else { return .cancelled }
        isOAuthAuthorizing = true
        defer { isOAuthAuthorizing = false }

        do {
            let previousSession = vicuSession
            let target = BrokerOAuthTarget(provider: prompt.provider, environment: prompt.environment)
            let updatedSession = try await loginWithOAuth(target: target)
            await applyAuthenticatedSession(updatedSession, target: target, previousSession: previousSession)
            dismissOAuthReconnectSheet()
            return .success(prompt.environment)
        } catch OAuthFlowCancellationError.userCancelled {
            return .cancelled
        } catch where error.isRequestCancellation {
            return .cancelled
        } catch {
            let message = credentialErrorMessage(for: error)
            return .failure(message)
        }
    }

    // MARK: - Reconnect Prompt Presentation

    func presentOAuthReconnectSheet(
        provider: BrokerProvider? = nil,
        targetEnvironment: TradeEnvironment? = nil
    ) {
        let resolvedEnv = targetEnvironment ?? environment
        let resolvedProvider = provider
            ?? (resolvedEnv == environment ? (expiredOAuthIdentity?.brokerProvider ?? activeAccountContext?.brokerProvider) : nil)
            ?? .alpaca

        let currentLabel: String? = if resolvedEnv == environment,
                                         resolvedProvider == (activeAccountContext?.brokerProvider ?? .alpaca) {
            portfolio.account?.accountNumber ?? activeAccountContext?.displayLabel
        } else {
            nil
        }

        oauthReconnectPrompt = OAuthReconnectPrompt(
            provider: resolvedProvider,
            environment: resolvedEnv,
            currentAccountLabel: currentLabel
        )
    }

    func dismissOAuthReconnectSheet() {
        oauthReconnectPrompt = nil
    }

    // MARK: - Settings & Session Lifecycle Management

    func refreshVicuUserSession() async throws {
        let updated = try await services.vicuAuth.fetchCurrentUser()
        vicuSession = updated
        recomputeActiveAccountContext()
    }

    func refreshVicuUserSessionSilently() async {
        guard vicuSession != nil else { return }
        if let updated = try? await services.vicuAuth.fetchCurrentUser() {
            vicuSession = updated
            recomputeActiveAccountContext()
        }
    }

    func selectPreferredOAuthIdentity(_ identityID: String, for targetEnvironment: TradeEnvironment) async {
        let trimmed = identityID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let currentPreferred = services.configurationStore.value(
            for: AppConfigurationKeys.Auth.preferredIdentityID(for: targetEnvironment)
        )
        guard currentPreferred != trimmed else { return }

        setPreferredIdentity(trimmed, for: targetEnvironment)

        if targetEnvironment == environment {
            let generation = nextCredentialOperationGeneration()
            await resetActiveSessionState()
            recomputeActiveAccountContext()
            if let context = activeAccountContext {
                await verifyManagedAccountContext(context, generation: generation)
            }
        }
    }

    func logoutVicuSession() async {
        await services.vicuAuth.logout()
        await clearLocalSessionState(credentialMessage: nil)
    }

    func deleteVicuAccount() async throws {
        try await services.vicuAuth.deleteAccount()
        await clearLocalSessionState(credentialMessage: nil)
    }

    // MARK: - Server Callback Handlers

    func handleServerSessionInvalidated() async {
        let hadSession = vicuSession != nil || activeAccountContext != nil
        await clearLocalSessionState(
            credentialMessage: hadSession ? L10n.API.sessionExpired(locale: appLanguage.locale) : nil
        )
    }

    private func applyAuthenticatedSession(
        _ updatedSession: VicuSession,
        target: BrokerOAuthTarget,
        previousSession: VicuSession?
    ) async {
        let targetEnvironment = target.environment
        let previousIDs = Set(
            previousSession?.brokerIdentities(of: target.provider, for: targetEnvironment).map(\.id) ?? []
        )

        if previousSession?.userID != updatedSession.userID {
            for env in TradeEnvironment.allCases {
                services.configurationStore.removeValue(for: AppConfigurationKeys.Auth.preferredIdentityID(for: env))
            }
        }

        let connectedInEnv = updatedSession
            .brokerIdentities(of: target.provider, for: targetEnvironment)
            .filter(\.oauthConnected)
        if let selectedIdentity = connectedInEnv.first(where: { !previousIDs.contains($0.id) }) ?? connectedInEnv.first {
            setPreferredIdentity(selectedIdentity.id, for: targetEnvironment)
        }

        let generation = nextCredentialOperationGeneration()
        await resetActiveSessionState()
        resetInvestmentThemesState()
        environment = targetEnvironment
        vicuSession = updatedSession
        recomputeActiveAccountContext()
        isCredentialBootstrapComplete = true
        // Reconnecting the same user keeps them where they were; a new user starts at Home.
        if previousSession?.userID != updatedSession.userID {
            selectedTab = .home
        }

        guard let activeContext = activeAccountContext else {
            credentialsStatus = .missing
            return
        }

        credentialsStatus = .testing(targetEnvironment)
        portfolio.prepareForRefresh()
        Task { @MainActor [weak self] in
            guard let self,
                  self.isCurrentCredentialOperation(generation, environment: targetEnvironment)
            else {
                return
            }
            await self.hydrateCachedMarketsFromDisk()
            guard self.isCurrentCredentialOperation(generation, environment: targetEnvironment) else {
                return
            }
            await self.verifyManagedAccountContext(activeContext, generation: generation)
        }
    }

    private func clearLocalSessionState(credentialMessage message: String?) async {
        dismissOAuthReconnectSheet()
        _ = nextCredentialOperationGeneration()
        vicuSession = nil
        for env in TradeEnvironment.allCases {
            services.configurationStore.removeValue(for: AppConfigurationKeys.Auth.preferredIdentityID(for: env))
        }
        services.vicuMarketStream.reset()
        resetInvestmentThemesState()
        recomputeActiveAccountContext()
        await resetActiveSessionState()
        credentialsStatus = .missing
        if let message {
            setCredentialMessage(message)
        }
    }

    func handleServerOAuthReconnectRequired(environment targetEnvironment: TradeEnvironment, identityID: String?) {
        let matchedProvider = identityID.flatMap { id in
            vicuSession?.identities.first(where: { $0.id == id })?.brokerProvider
        } ?? activeAccountContext?.brokerProvider
        vicuSession = try? services.vicuSessionStore.load()
        recomputeActiveAccountContext()
        guard targetEnvironment == environment else { return }
        if oauthReconnectPrompt == nil {
            presentOAuthReconnectSheet(
                provider: matchedProvider ?? .alpaca,
                targetEnvironment: targetEnvironment
            )
        }
    }

    // MARK: - Private Sign-In Helper

    private enum OAuthFlowCancellationError: Error {
        case userCancelled
    }

    private func startOAuth(target: BrokerOAuthTarget) async throws -> AlpacaOAuthStartChallenge {
        switch target {
        case .alpaca(let environment):
            try await services.vicuAuth.startAlpacaOAuth(environment: environment)
        case .longbridge:
            try await services.vicuAuth.startBrokerOAuth(provider: target.provider)
        }
    }

    private func loginWithOAuth(target: BrokerOAuthTarget) async throws -> VicuSession {
        let loginChallenge = try await startOAuth(target: target)
        let result = try await services.oauthCoordinator.authenticate(
            authorizeURL: loginChallenge.authorizeURL,
            expectedState: loginChallenge.state
        )
        switch result {
        case .cancelled:
            throw OAuthFlowCancellationError.userCancelled
        case .authorized(let code, let state):
            switch target {
            case .alpaca:
                return try await services.vicuAuth.loginWithAlpacaOAuth(
                    code: code,
                    state: state,
                    deviceName: UIDevice.current.name
                )
            case .longbridge:
                return try await services.vicuAuth.loginWithBrokerOAuth(
                    provider: target.provider,
                    code: code,
                    state: state,
                    deviceName: UIDevice.current.name
                )
            }
        }
    }
}
