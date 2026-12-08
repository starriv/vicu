import Foundation
import UIKit

extension AppModel {
    func recomputeActiveAccountContext() {
        let previousRoute = activeAccountContext?.route
        let rawPreferred = services.configurationStore.value(
            for: AppConfigurationKeys.Auth.preferredIdentityID(for: environment)
        ).trimmingCharacters(in: .whitespacesAndNewlines)

        let resolution = AccountContextResolver.resolve(
            environment: environment,
            directCredentials: credentials,
            localAlpacaAccountID: nil,
            session: vicuSession,
            preferredIdentityID: rawPreferred.isEmpty ? nil : rawPreferred,
            allowsImplicitIdentityFallback: true,
            marketDataSourcePreference: marketDataSourcePreference
        )

        activeAccountContext = resolution.context
        expiredOAuthIdentity = resolution.expiredServerIdentity
        hasCredentials = resolution.context != nil

        let newScope = resolution.context?.cacheScopeID
        if pageCacheScopeID != newScope {
            pageCacheScopeID = newScope
        }

        if previousRoute != resolution.context?.route {
            watchlistsStore.reset()
            if previousRoute != nil {
                resetMarketSearchCaches()
                resetMarketOverviewCache()
                resetFavoriteMarketSymbols()
            }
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
        guard let activeID = activeAccountContext?.serverOAuthIdentityID else {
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
        services.configurationStore.removeValue(
            for: AppConfigurationKeys.Auth.requiresExplicitIdentitySelection(for: targetEnvironment)
        )
    }

    // MARK: - Primary OAuth Sign-In & Link Flows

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

    @discardableResult
    func signInWithAlpacaOAuth(environment targetEnvironment: TradeEnvironment) async -> CredentialConnectResult {
        await signInWithBrokerOAuth(.alpaca(targetEnvironment))
    }

    /// Signs in with a broker over OAuth and makes the authorized account the active one.
    func signInWithBrokerOAuth(_ target: BrokerOAuthTarget) async -> CredentialConnectResult {
        let targetEnvironment = target.environment
        guard !isOAuthAuthorizing else { return .cancelled }
        isOAuthAuthorizing = true
        defer { isOAuthAuthorizing = false }

        clearCredentialMessage()

        do {
            let previousIDs = Set(
                vicuSession?.brokerIdentities(of: target.provider, for: targetEnvironment).map(\.id) ?? []
            )
            let updatedSession = try await executeOAuthHandshake(target: target, intent: .link)

            let connectedInEnv = updatedSession.brokerIdentities(of: target.provider, for: targetEnvironment)
                .filter(\.oauthConnected)
            if let newlyLinked = connectedInEnv.first(where: { !previousIDs.contains($0.id) }) ?? connectedInEnv.first {
                setPreferredIdentity(newlyLinked.id, for: targetEnvironment)
            }

            let generation = nextCredentialOperationGeneration()
            let previousCredentials = credentials
            vicuSession = updatedSession

            if environment != targetEnvironment || credentials == nil {
                await resetActiveSessionState(clearingStockStreamFor: previousCredentials)
                environment = targetEnvironment
                isCredentialBootstrapComplete = true
                selectedTab = .home
                portfolio.prepareForRefresh()
                // Verify whichever route now applies (stored direct key or managed identity)
                // instead of reporting `.connected` before anything was checked.
                Task { @MainActor [weak self] in
                    await self?.loadAccountState(for: targetEnvironment, generation: generation)
                }
            } else {
                recomputeActiveAccountContext()
                isCredentialBootstrapComplete = true
                selectedTab = .home
                Task { @MainActor [weak self] in
                    guard let self, self.isCurrentCredentialOperation(generation, environment: targetEnvironment) else {
                        return
                    }
                    await self.refresh()
                }
            }

            return .success(targetEnvironment)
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

    /// Links an Alpaca OAuth identity from Settings without changing the active environment or tab.
    /// Only when the linked environment is the current one and it had no usable account does the app load it.
    @discardableResult
    func linkAlpacaOAuthIdentity(environment targetEnvironment: TradeEnvironment) async -> CredentialConnectResult {
        await linkBrokerOAuthIdentity(.alpaca(targetEnvironment))
    }

    /// Links a brokerage account from Settings without changing the active environment or tab.
    @discardableResult
    func linkBrokerOAuthIdentity(_ target: BrokerOAuthTarget) async -> CredentialConnectResult {
        let targetEnvironment = target.environment
        guard !isOAuthAuthorizing else { return .cancelled }
        isOAuthAuthorizing = true
        defer { isOAuthAuthorizing = false }

        do {
            let previousIDs = Set(
                vicuSession?.brokerIdentities(of: target.provider, for: targetEnvironment).map(\.id) ?? []
            )
            let updatedSession = try await executeOAuthHandshake(target: target, intent: .link)
            vicuSession = updatedSession

            let connectedInEnv = updatedSession.brokerIdentities(of: target.provider, for: targetEnvironment)
                .filter(\.oauthConnected)
            let hadActiveContext = activeAccountContext != nil
            // Keep the current managed account selected; only pick the new identity when none is active.
            if targetEnvironment != environment || !hadActiveContext,
               let newlyLinked = connectedInEnv.first(where: { !previousIDs.contains($0.id) }) ?? connectedInEnv.first {
                setPreferredIdentity(newlyLinked.id, for: targetEnvironment)
            }

            if targetEnvironment == environment {
                if hadActiveContext {
                    recomputeActiveAccountContext()
                } else {
                    let generation = nextCredentialOperationGeneration()
                    await loadAccountState(for: environment, generation: generation)
                }
            }
            return .success(targetEnvironment)
        } catch OAuthFlowCancellationError.userCancelled {
            return .cancelled
        } catch where error.isRequestCancellation {
            return .cancelled
        } catch {
            return .failure(credentialErrorMessage(for: error))
        }
    }

    /// Re-authorizes an expired brokerage OAuth connection from `VicuOAuthUpgradeSheet`.
    @discardableResult
    func authorizeOAuthForUpgradePrompt(_ prompt: OAuthUpgradePromptRequest) async -> CredentialConnectResult {
        guard !isOAuthAuthorizing else { return .cancelled }
        isOAuthAuthorizing = true
        defer { isOAuthAuthorizing = false }

        do {
            let previousIDs = Set(vicuSession?.brokerIdentities(of: prompt.provider, for: prompt.environment).map(\.id) ?? [])
            let target = BrokerOAuthTarget(provider: prompt.provider, environment: prompt.environment)
            let updatedSession = try await executeOAuthHandshake(target: target, intent: .signIn)
            vicuSession = updatedSession

            let connectedInEnv = updatedSession.brokerIdentities(of: prompt.provider, for: prompt.environment)
                .filter(\.oauthConnected)
            if let latest = connectedInEnv.first(where: { !previousIDs.contains($0.id) }) ?? connectedInEnv.first {
                setPreferredIdentity(latest.id, for: prompt.environment)
            }

            recomputeActiveAccountContext()
            if prompt.environment == environment, activeAccountContext != nil {
                credentialsStatus = .connected(prompt.environment)
                clearCredentialMessage()
                Task { @MainActor [weak self] in
                    await self?.refresh()
                }
            }

            dismissOAuthUpgradeSheet(authorized: true)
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

    func presentOAuthUpgradeSheet(
        reason: OAuthUpgradeReason,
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

        if let replacedID = oauthUpgradePrompt?.id,
           let continuation = oauthUpgradeContinuations.removeValue(forKey: replacedID) {
            continuation.resume(returning: false)
        }

        oauthUpgradePrompt = OAuthUpgradePromptRequest(
            provider: resolvedProvider,
            environment: resolvedEnv,
            reason: reason,
            currentAccountLabel: currentLabel
        )
    }

    func dismissOAuthUpgradeSheet(authorized: Bool = false) {
        let dismissedID = oauthUpgradePrompt?.id
        oauthUpgradePrompt = nil
        if let dismissedID, let continuation = oauthUpgradeContinuations.removeValue(forKey: dismissedID) {
            continuation.resume(returning: authorized)
        }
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
            await resetActiveSessionState(clearingStockStreamFor: credentials)
            recomputeActiveAccountContext()
            if let context = activeAccountContext, context.isVicuManaged {
                await verifyManagedAccountContext(context, generation: generation)
            } else {
                await refresh()
            }
        }
    }

    func unlinkOAuthIdentity(_ identity: VicuLinkedIdentity) async throws {
        let updated = try await services.vicuAuth.unlinkIdentity(identityID: identity.id)
        vicuSession = updated

        if let identityEnv = identity.tradeEnvironment {
            let preferredKey = AppConfigurationKeys.Auth.preferredIdentityID(for: identityEnv)
            if services.configurationStore.value(for: preferredKey) == identity.id {
                services.configurationStore.removeValue(for: preferredKey)
            }
        }

        let wasActiveManagedIdentity: Bool = if case .vicuManaged(_, let activeID, _) = activeAccountContext?.route {
            activeID == identity.id
        } else {
            false
        }

        recomputeActiveAccountContext()

        if wasActiveManagedIdentity {
            let generation = nextCredentialOperationGeneration()
            await resetActiveSessionState(clearingStockStreamFor: nil)
            await loadAccountState(for: environment, generation: generation)
        }
    }

    func logoutVicuSession() async {
        let wasUsingManaged = activeAccountContext?.isVicuManaged == true
        await services.vicuAuth.logout()
        vicuSession = nil
        services.vicuMarketStream.reset()
        resetInvestmentThemesState()
        recomputeActiveAccountContext()

        if wasUsingManaged {
            let generation = nextCredentialOperationGeneration()
            await resetActiveSessionState(clearingStockStreamFor: nil)
            await loadAccountState(for: environment, generation: generation)
        }
    }

    func deleteVicuAccount() async throws {
        let wasUsingManaged = activeAccountContext?.isVicuManaged == true
        try await services.vicuAuth.deleteAccount()
        vicuSession = nil
        services.vicuMarketStream.reset()
        resetInvestmentThemesState()
        for env in TradeEnvironment.allCases {
            services.configurationStore.removeValue(for: AppConfigurationKeys.Auth.preferredIdentityID(for: env))
        }
        recomputeActiveAccountContext()

        if wasUsingManaged {
            let generation = nextCredentialOperationGeneration()
            await resetActiveSessionState(clearingStockStreamFor: nil)
            await loadAccountState(for: environment, generation: generation)
        }
    }

    // MARK: - Server Callback Handlers

    func handleServerSessionInvalidated() async {
        let wasManaged = activeAccountContext?.isVicuManaged == true
        vicuSession = nil
        services.vicuMarketStream.reset()
        resetInvestmentThemesState()
        recomputeActiveAccountContext()
        if wasManaged {
            await resetActiveSessionState(clearingStockStreamFor: nil)
            if activeAccountContext == nil {
                credentialsStatus = .missing
                setCredentialMessage(L10n.API.credentialsRejected(locale: appLanguage.locale))
            }
        }
    }

    func handleServerOAuthReconnectRequired(environment targetEnvironment: TradeEnvironment, identityID: String?) {
        let matchedProvider = identityID.flatMap { id in
            vicuSession?.identities.first(where: { $0.id == id })?.brokerProvider
        } ?? activeAccountContext?.brokerProvider
        vicuSession = try? services.vicuSessionStore.load()
        recomputeActiveAccountContext()
        guard targetEnvironment == environment else { return }
        if oauthUpgradePrompt == nil {
            presentOAuthUpgradeSheet(
                reason: .reconnectExpired,
                provider: matchedProvider ?? .alpaca,
                targetEnvironment: targetEnvironment
            )
        }
    }

    // MARK: - Private Handshake Helper

    private enum OAuthFlowCancellationError: Error {
        case userCancelled
    }

    private enum OAuthHandshakeIntent {
        case signIn
        case link
    }

    private func executeOAuthHandshake(
        target: BrokerOAuthTarget,
        intent: OAuthHandshakeIntent = .signIn
    ) async throws -> VicuSession {
        guard let existingSession = vicuSession else {
            if intent == .link {
                throw VicuServerError.unauthenticatedSession
            }
            return try await loginWithOAuth(target: target)
        }

        // A 401 *before* the browser opens means the session is already gone. After the user has
        // approved, a 401 is reported as an error instead of a second consent screen.
        let linkChallenge: AlpacaOAuthStartChallenge?
        do {
            linkChallenge = try await startLinkOAuth(target: target)
        } catch VicuServerError.unauthenticatedSession {
            vicuSession = nil
            services.vicuMarketStream.reset()
            resetInvestmentThemesState()
            recomputeActiveAccountContext()
            linkChallenge = nil
        }
        if let linkChallenge {
            return try await authorizeAndLinkOAuth(target: target, challenge: linkChallenge)
        }

        // Signing in fresh with an account this user never linked would create a second Vicu
        // user and split their accounts. Sign back in with an account the lost session already
        // held (which returns the same user), then link the new one to it. For `.link` flows,
        // refuse to fall through to a standalone sign-in that could create an unrelated account.
        let knownTargets = existingSession.identities.compactMap { identity -> BrokerOAuthTarget? in
            guard let provider = identity.brokerProvider, let environment = identity.tradeEnvironment else {
                return nil
            }
            return BrokerOAuthTarget(provider: provider, environment: environment)
        }
        if !knownTargets.contains(target), let restoreTarget = knownTargets.first {
            let restoredSession = try await loginWithOAuth(target: restoreTarget)
            vicuSession = restoredSession
            recomputeActiveAccountContext()
            let linkChallenge = try await startLinkOAuth(target: target)
            return try await authorizeAndLinkOAuth(target: target, challenge: linkChallenge)
        }
        if intent == .link && !knownTargets.contains(target) {
            throw VicuServerError.unauthenticatedSession
        }

        return try await loginWithOAuth(target: target)
    }

    private func startOAuth(target: BrokerOAuthTarget) async throws -> AlpacaOAuthStartChallenge {
        switch target {
        case .alpaca(let environment):
            try await services.vicuAuth.startAlpacaOAuth(environment: environment)
        case .longbridge:
            try await services.vicuAuth.startBrokerOAuth(provider: target.provider)
        }
    }

    private func startLinkOAuth(target: BrokerOAuthTarget) async throws -> AlpacaOAuthStartChallenge {
        switch target {
        case .alpaca(let environment):
            try await services.vicuAuth.startLinkAlpacaOAuth(environment: environment)
        case .longbridge:
            try await services.vicuAuth.startLinkBrokerOAuth(provider: target.provider)
        }
    }

    private func authorizeAndLinkOAuth(
        target: BrokerOAuthTarget,
        challenge: AlpacaOAuthStartChallenge
    ) async throws -> VicuSession {
        let result = try await services.oauthCoordinator.authenticate(
            authorizeURL: challenge.authorizeURL,
            expectedState: challenge.state
        )
        switch result {
        case .cancelled:
            throw OAuthFlowCancellationError.userCancelled
        case .authorized(let code, let state):
            do {
                switch target {
                case .alpaca:
                    return try await services.vicuAuth.linkAlpacaOAuth(code: code, state: state)
                case .longbridge:
                    return try await services.vicuAuth.linkBrokerOAuth(
                        provider: target.provider,
                        code: code,
                        state: state
                    )
                }
            } catch VicuServerError.unauthenticatedSession {
                vicuSession = nil
                services.vicuMarketStream.reset()
                resetInvestmentThemesState()
                recomputeActiveAccountContext()
                throw VicuServerError.unauthenticatedSession
            }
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
