import Foundation
import UIKit

extension AppModel {
    func recomputeActiveAccountContext() {
        let previousContext = activeAccountContext
        let previousMarketContext = marketContext
        let resolution = AccountContextResolver.resolve(
            environment: environment,
            session: vicuSession
        )

        activeAccountContext = resolution.context
        syncActiveBrokerPrecision()
        brokerRuntime.activate(resolution.context, precision: activeBrokerPrecision)
        expiredOAuthIdentity = resolution.expiredIdentity
        hasCredentials = resolution.context != nil

        let currentMarketContext = marketContext
        let newScope = currentMarketContext?.cacheScopeID
        if pageCacheScopeID != newScope {
            pageCacheScopeID = newScope
        }

        if previousContext?.identityID != resolution.context?.identityID
            || previousContext?.environment != resolution.context?.environment
            || previousMarketContext?.cacheScopeID != currentMarketContext?.cacheScopeID {
            portfolioHistoryTask?.cancel()
            portfolioHistoryTask = nil
            portfolio.clear()
            watchlistsStore.reset()
            accountStore.reset()
            if previousMarketContext != nil, previousMarketContext?.cacheScopeID != currentMarketContext?.cacheScopeID {
                resetMarketSearchCaches()
                resetMarketOverviewCache()
                resetFavoriteMarketSymbols()
            }
        }

        if let context = resolution.context {
            let intraday = services.brokers.isEnabled(.intradayPortfolioHistory, for: context.brokerProvider)
            portfolio.isDailyHistory = !intraday
            let supportedRange = portfolio.historyRange.supported(intraday: intraday)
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

    var activeLinkedIdentity: VicuLinkedIdentity? {
        guard let activeID = activeAccountContext?.identityID else {
            return nil
        }
        return vicuSession?.identities.first(where: { $0.id == activeID })
    }

    func activeBrokerDisplayName(locale: Locale) -> String? {
        guard let context = activeAccountContext else {
            return nil
        }
        return L10n.Broker.name(context.brokerProvider, locale: locale)
    }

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
            if let identity = candidates.first {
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

    func signInWithBrokerOAuth(_ target: BrokerOAuthTarget) async -> CredentialConnectResult {
        guard !isOAuthAuthorizing else { return .cancelled }
        isOAuthAuthorizing = true
        defer { isOAuthAuthorizing = false }

        clearCredentialMessage()

        do {
            let previousSession = vicuSession
            let updatedSession = try await loginWithOAuth(target: target)
            let authorizedEnvironment = updatedSession.authorizedEnvironment(for: target)
            await applyAuthenticatedSession(updatedSession, environment: authorizedEnvironment, previousSession: previousSession)
            if target.provider == .longbridge {
                recordLongbridgePaperPromptIfNeeded(authorizedEnvironment: authorizedEnvironment)
            } else {
                dismissPaperAccountConnectedPrompt()
            }
            return .success(authorizedEnvironment)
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

    @discardableResult
    func reconnectOAuth(_ prompt: OAuthReconnectPrompt) async -> CredentialConnectResult {
        guard !isOAuthAuthorizing else { return .cancelled }
        isOAuthAuthorizing = true
        defer { isOAuthAuthorizing = false }

        do {
            let previousSession = vicuSession
            let target = BrokerOAuthTarget(provider: prompt.provider, environment: prompt.environment)
            let updatedSession = try await loginWithOAuth(target: target)
            let authorizedEnvironment = updatedSession.authorizedEnvironment(for: target)
            await applyAuthenticatedSession(updatedSession, environment: authorizedEnvironment, previousSession: previousSession)
            dismissOAuthReconnectSheet()
            if prompt.provider == .longbridge && prompt.environment == .live {
                recordLongbridgePaperPromptIfNeeded(authorizedEnvironment: authorizedEnvironment)
            } else if prompt.provider == .longbridge && authorizedEnvironment == .live {
                dismissPaperAccountConnectedPrompt()
            }
            return .success(authorizedEnvironment)
        } catch OAuthFlowCancellationError.userCancelled {
            return .cancelled
        } catch where error.isRequestCancellation {
            return .cancelled
        } catch {
            let message = credentialErrorMessage(for: error)
            return .failure(message)
        }
    }

    func presentOAuthReconnectSheet(
        provider: BrokerProvider? = nil,
        targetEnvironment: TradeEnvironment? = nil
    ) {
        let resolvedEnv = targetEnvironment ?? environment
        guard let resolvedProvider = provider
            ?? (resolvedEnv == environment ? (expiredOAuthIdentity?.brokerProvider ?? activeAccountContext?.brokerProvider) : nil)
            ?? vicuSession?.brokerIdentities(for: resolvedEnv).first?.brokerProvider else {
            return
        }

        let currentProvider = activeAccountContext?.brokerProvider ?? expiredOAuthIdentity?.brokerProvider
        let currentLabel: String? = if resolvedEnv == environment,
                                         resolvedProvider == currentProvider {
            portfolio.account?.accountNumber
                ?? activeAccountContext?.displayLabel
                ?? expiredOAuthIdentity?.accountIDLabel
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

    func refreshVicuUserSession() async throws {
        let updated = try await services.vicuAuth.fetchCurrentUser()
        await applyRefreshedSession(updated)
    }

    func refreshVicuUserSessionSilently() async {
        guard vicuSession != nil, !isOAuthAuthorizing else { return }
        if let updated = try? await services.vicuAuth.fetchCurrentUser() {
            await applyRefreshedSession(updated)
        }
    }

    func applyRefreshedSession(_ updated: VicuSession) async {
        guard vicuSession == nil || vicuSession?.userID == updated.userID else { return }
        vicuSession = updated
        let adopted = updated.environmentHoldingBrokerAccount(preferring: environment)
        if adopted != environment {
            dismissOAuthReconnectSheet()
            await updateEnvironment(adopted)
        } else {
            recomputeActiveAccountContext()
        }
    }

    func logoutVicuSession() async {
        lastGuestRenewalAttemptAt = nil
        await services.vicuAuth.logout()
        await clearLocalSessionState(credentialMessage: nil)
    }

    func deleteVicuAccount() async throws {
        lastGuestRenewalAttemptAt = nil
        try await services.vicuAuth.deleteAccount()
        await clearLocalSessionState(credentialMessage: nil)
    }

    func handleServerSessionInvalidated() async {
        if isGuestSession {
            await renewGuestSessionSilently()
            return
        }
        let hadSession = vicuSession != nil || activeAccountContext != nil
        await clearLocalSessionState(
            credentialMessage: hadSession ? L10n.API.sessionExpired(locale: appLanguage.locale) : nil
        )
    }

    private func renewGuestSessionSilently() async {
        guard !isRenewingGuestSession, !isOAuthAuthorizing, isGuestSession else {
            return
        }
        let now = Date()
        if let lastAttempt = lastGuestRenewalAttemptAt,
           now.timeIntervalSince(lastAttempt) < 10.0 {
            await services.sessionCoordinator.clearSessionAndDeviceKey(notifyInvalidation: false)
            await clearLocalSessionState(
                credentialMessage: L10n.API.sessionExpired(locale: appLanguage.locale)
            )
            return
        }

        isRenewingGuestSession = true
        lastGuestRenewalAttemptAt = now
        defer { isRenewingGuestSession = false }

        await services.sessionCoordinator.clearSessionAndDeviceKey(notifyInvalidation: false)

        do {
            let renewed = try await services.vicuAuth.startGuestSession(deviceName: UIDevice.current.name)
            guard isGuestSession, !isOAuthAuthorizing else {
                return
            }
            services.vicuMarketStream.reset()
            vicuSession = renewed
            recomputeActiveAccountContext()
        } catch where error.isRequestCancellation {
            return
        } catch {
            if isGuestSession, !isOAuthAuthorizing {
                await services.sessionCoordinator.clearSessionAndDeviceKey(notifyInvalidation: false)
                await clearLocalSessionState(
                    credentialMessage: L10n.API.sessionExpired(locale: appLanguage.locale)
                )
            }
        }
    }

    private func applyAuthenticatedSession(
        _ updatedSession: VicuSession,
        environment targetEnvironment: TradeEnvironment,
        previousSession: VicuSession?
    ) async {
        let generation = nextCredentialOperationGeneration()
        await resetActiveSessionState()
        resetInvestmentThemesState()
        environment = targetEnvironment
        vicuSession = updatedSession
        recomputeActiveAccountContext()
        Task { @MainActor [weak self] in
            await self?.refreshBrokerPrecisions()
        }
        isCredentialBootstrapComplete = true
        brokerConnectPrompt = nil
        lastServerBrokerPromptDismissedAt = nil
        lastGuestRenewalAttemptAt = nil
        if previousSession?.userID != updatedSession.userID, previousSession?.isGuest != true {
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
        brokerConnectPrompt = nil
        dismissPaperAccountConnectedPrompt()
        lastServerBrokerPromptDismissedAt = nil
        _ = nextCredentialOperationGeneration()
        vicuSession = nil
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
        if isGuestSession {
            guard !isOAuthAuthorizing, oauthReconnectPrompt == nil, brokerConnectPrompt == nil else {
                return
            }
            let now = Date()
            if let lastDismissed = lastServerBrokerPromptDismissedAt,
               now.timeIntervalSince(lastDismissed) < 2.0 {
                return
            }
            brokerConnectPrompt = BrokerConnectPrompt()
            return
        }
        let trimmedIdentityID = identityID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let matchedInMemory = trimmedIdentityID.flatMap { id in
            vicuSession?.identities.first(where: { $0.id == id })
        }
        reloadPersistedSessionPreservingInMemory()
        recomputeActiveAccountContext()

        let matchedStored = trimmedIdentityID.flatMap { id in
            vicuSession?.identities.first(where: { $0.id == id })
        }
        if let trimmedIdentityID, !trimmedIdentityID.isEmpty,
           matchedStored == nil && matchedInMemory == nil {
            return
        }
        guard targetEnvironment == environment else { return }
        guard let resolvedProvider = (matchedStored ?? matchedInMemory)?.brokerProvider
            ?? expiredOAuthIdentity?.brokerProvider
            ?? activeAccountContext?.brokerProvider else {
            return
        }
        if oauthReconnectPrompt == nil {
            presentOAuthReconnectSheet(
                provider: resolvedProvider,
                targetEnvironment: targetEnvironment
            )
        }
    }

    var isGuestSession: Bool {
        activeAccountContext == nil && vicuSession?.isGuest == true
    }

    var guestMarketContext: ActiveAccountContext? {
        guard isGuestSession, let userID = vicuSession?.userID else {
            return nil
        }
        return ActiveAccountContext.guestMarket(userID: userID)
    }

    var marketContext: ActiveAccountContext? {
        activeAccountContext ?? guestMarketContext
    }

    var canBrowseMarkets: Bool {
        marketContext != nil
    }

    func isCurrentMarketContext(_ context: ActiveAccountContext) -> Bool {
        guard let current = marketContext else {
            return false
        }
        return current.environment == context.environment
            && current.identityID == context.identityID
            && current.isGuest == context.isGuest
    }

    func presentBrokerConnectSheet() {
        guard !isOAuthAuthorizing, brokerConnectPrompt == nil else {
            return
        }
        brokerConnectPrompt = BrokerConnectPrompt()
    }

    private func recordLongbridgePaperPromptIfNeeded(authorizedEnvironment: TradeEnvironment) {
        if authorizedEnvironment == .paper {
            let label = connectedAccountDisplayID(for: .paper, provider: .longbridge)
            if let existing = paperAccountConnectedPrompt {
                paperAccountConnectedPrompt = PaperAccountConnectedPrompt(
                    id: existing.id,
                    provider: .longbridge,
                    accountLabel: label
                )
                pendingPaperAccountPrompt = nil
            } else {
                pendingPaperAccountPrompt = PaperAccountConnectedPrompt(
                    provider: .longbridge,
                    accountLabel: label
                )
            }
        } else {
            pendingPaperAccountPrompt = nil
            paperAccountConnectedPrompt = nil
        }
    }

    func flushPendingPaperAccountPrompt() {
        guard let pending = pendingPaperAccountPrompt,
              oauthReconnectPrompt == nil,
              brokerConnectPrompt == nil,
              paperAccountConnectedPrompt == nil
        else {
            return
        }
        pendingPaperAccountPrompt = nil
        paperAccountConnectedPrompt = pending
    }

    func dismissPaperAccountConnectedPrompt() {
        pendingPaperAccountPrompt = nil
        paperAccountConnectedPrompt = nil
    }

    func dismissBrokerConnectSheet() {
        brokerConnectPrompt = nil
        lastServerBrokerPromptDismissedAt = Date()
    }

    @discardableResult
    func requireBrokerAccount() -> Bool {
        guard activeAccountContext == nil else {
            return true
        }
        if let expired = expiredOAuthIdentity {
            if oauthReconnectPrompt == nil {
                presentOAuthReconnectSheet(provider: expired.brokerProvider, targetEnvironment: expired.tradeEnvironment)
            }
        } else if brokerConnectPrompt == nil {
            brokerConnectPrompt = BrokerConnectPrompt()
        }
        return false
    }

    @discardableResult
    func startGuestSession() async -> Bool {
        guard !isStartingGuestSession else { return false }
        isStartingGuestSession = true
        defer { isStartingGuestSession = false }
        lastGuestRenewalAttemptAt = nil
        clearCredentialMessage()

        do {
            let session = try await services.vicuAuth.startGuestSession(deviceName: UIDevice.current.name)
            _ = nextCredentialOperationGeneration()
            await resetActiveSessionState()
            resetInvestmentThemesState()
            vicuSession = session
            recomputeActiveAccountContext()
            credentialsStatus = .missing
            selectedTab = .markets
            isCredentialBootstrapComplete = true
            prewarmMarketsIfNeeded()
            return true
        } catch where error.isRequestCancellation {
            return false
        } catch {
            setCredentialMessage(credentialErrorMessage(for: error))
            return false
        }
    }

    private enum OAuthFlowCancellationError: Error {
        case userCancelled
    }

    private var resolvedOAuthConsentTheme: OAuthConsentTheme {
        switch appearanceMode {
        case .dark:
            return .dark
        case .light:
            return .light
        case .system:
            let style = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }?
                .traitCollection.userInterfaceStyle
                ?? UITraitCollection.current.userInterfaceStyle
            return style == .dark ? .dark : .light
        }
    }

    private func startOAuth(target: BrokerOAuthTarget) async throws -> AlpacaOAuthStartChallenge {
        switch target {
        case .alpaca(let environment):
            try await services.vicuAuth.startAlpacaOAuth(environment: environment)
        case .longbridge:
            try await services.vicuAuth.startBrokerOAuth(
                provider: target.provider,
                theme: resolvedOAuthConsentTheme
            )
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
