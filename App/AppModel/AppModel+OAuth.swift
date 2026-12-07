import Foundation
import UIKit

extension AppModel {
    func recomputeActiveAccountContext() {
        let previousRoute = activeAccountContext?.route
        let rawPreferred = services.configurationStore.value(
            for: AppConfigurationKeys.Auth.preferredIdentityID(for: environment)
        ).trimmingCharacters(in: .whitespacesAndNewlines)

        // Anti-cross-account: only trust an Alpaca account id verified for the *current* direct key
        // (`recordVerifiedDirectAccountID`). Never fall back to `portfolio.account`, which can still hold
        // the previous account right after the user switches API keys.
        let localAccountID = credentials?.environment == environment
            ? verifiedDirectAccountIDs[environment]
            : nil

        let resolution = AccountContextResolver.resolve(
            environment: environment,
            directCredentials: credentials,
            localAlpacaAccountID: localAccountID,
            session: vicuSession,
            preferredIdentityID: rawPreferred.isEmpty ? nil : rawPreferred,
            allowsImplicitIdentityFallback: !services.configurationStore.value(
                for: AppConfigurationKeys.Auth.requiresExplicitIdentitySelection(for: environment)
            ),
            marketDataSourcePreference: marketDataSourcePreference
        )

        activeAccountContext = resolution.context
        mismatchedOAuthIdentity = resolution.mismatchedServerIdentity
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

    func recordVerifiedDirectAccountID(_ accountID: String, for targetEnvironment: TradeEnvironment) {
        let trimmed = accountID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if verifiedDirectAccountIDs[targetEnvironment] != trimmed {
            verifiedDirectAccountIDs[targetEnvironment] = trimmed
            if targetEnvironment == environment {
                recomputeActiveAccountContext()
            }
        } else if targetEnvironment == environment,
                  activeAccountContext?.serverOAuthIdentityID == nil,
                  vicuSession != nil {
            recomputeActiveAccountContext()
        }
    }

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

    /// Records an explicit identity choice and lifts the post-key-removal fallback lock for that environment.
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

    func connectedAccountDisplayID(for targetEnvironment: TradeEnvironment) -> String? {
        if targetEnvironment == environment,
           let accountNumber = portfolio.account?.accountNumber?.trimmingCharacters(in: .whitespacesAndNewlines),
           !accountNumber.isEmpty {
            return accountNumber
        }

        if let identities = vicuSession?.connectedAlpacaIdentities(for: targetEnvironment),
           let identity = preferredConnectedIdentity(in: identities, for: targetEnvironment) {
            return identity.accountIDLabel
        }

        if let storedCredentials = try? services.credentialStore.load(environment: targetEnvironment) {
            return storedCredentials.maskedKeyID
        }

        if targetEnvironment == environment, let credentials {
            return credentials.maskedKeyID
        }

        return nil
    }

    func connectedAccountToastMessage(for targetEnvironment: TradeEnvironment, locale: Locale) -> String {
        let targetLabel = connectedAccountDisplayID(for: targetEnvironment)
            ?? targetEnvironment.titleText(locale: locale)
        return L10n.Credentials.connected(to: targetLabel, locale: locale)
    }

    @discardableResult
    func signInWithAlpacaOAuth(environment targetEnvironment: TradeEnvironment) async -> CredentialConnectResult {
        guard !isOAuthAuthorizing else { return .cancelled }
        isOAuthAuthorizing = true
        defer { isOAuthAuthorizing = false }

        clearCredentialMessage()

        do {
            let previousIDs = Set(vicuSession?.alpacaIdentities(for: targetEnvironment).map(\.id) ?? [])
            let updatedSession = try await executeAlpacaOAuthHandshake(environment: targetEnvironment)

            let connectedInEnv = updatedSession.connectedAlpacaIdentities(for: targetEnvironment)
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
        guard !isOAuthAuthorizing else { return .cancelled }
        isOAuthAuthorizing = true
        defer { isOAuthAuthorizing = false }

        do {
            let previousIDs = Set(vicuSession?.alpacaIdentities(for: targetEnvironment).map(\.id) ?? [])
            let updatedSession = try await executeAlpacaOAuthHandshake(environment: targetEnvironment)
            vicuSession = updatedSession

            let connectedInEnv = updatedSession.connectedAlpacaIdentities(for: targetEnvironment)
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

    /// Executes OAuth authorization from `VicuOAuthUpgradeSheet` (direct-to-hybrid upgrade, Pie/AI gating, or expired reconnect)
    /// and strictly enforces anti-cross-account `subject == expectedAlpacaAccountID` matching.
    @discardableResult
    func authorizeOAuthForUpgradePrompt(_ prompt: OAuthUpgradePromptRequest) async -> CredentialConnectResult {
        guard !isOAuthAuthorizing else { return .cancelled }
        isOAuthAuthorizing = true
        defer { isOAuthAuthorizing = false }

        do {
            let previousIDs = Set(vicuSession?.alpacaIdentities(for: prompt.environment).map(\.id) ?? [])
            let updatedSession = try await executeAlpacaOAuthHandshake(environment: prompt.environment)
            vicuSession = updatedSession

            let connectedInEnv = updatedSession.connectedAlpacaIdentities(for: prompt.environment)
            if let expectedID = prompt.expectedAlpacaAccountID?.trimmingCharacters(in: .whitespacesAndNewlines),
               !expectedID.isEmpty {
                guard let matched = connectedInEnv.first(where: {
                    $0.subject.caseInsensitiveCompare(expectedID) == .orderedSame
                }) else {
                    let newlyAuthorized = connectedInEnv.first(where: { !previousIDs.contains($0.id) }) ?? connectedInEnv.first
                    recomputeActiveAccountContext()
                    let mismatchPrompt = OAuthUpgradePromptRequest(
                        id: prompt.id,
                        environment: prompt.environment,
                        reason: .accountMismatch,
                        expectedAlpacaAccountID: expectedID,
                        currentAccountLabel: prompt.currentAccountLabel,
                        mismatchedIdentityLabel: newlyAuthorized?.shortAccountSuffix
                    )
                    oauthUpgradePrompt = mismatchPrompt
                    return .failure(L10n.VicuOAuth.accountMismatchError(locale: appLanguage.locale))
                }

                setPreferredIdentity(matched.id, for: prompt.environment)
            } else if let latest = connectedInEnv.first(where: { !previousIDs.contains($0.id) }) ?? connectedInEnv.first {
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

    // MARK: - On-Demand Server Feature Guard (`ensureServerOAuthAuthorized`)

    func presentOAuthUpgradeSheet(reason: OAuthUpgradeReason, targetEnvironment: TradeEnvironment? = nil) {
        let resolvedEnv = targetEnvironment ?? environment
        let expectedID: String? = verifiedDirectAccountIDs[resolvedEnv]

        let currentLabel: String? = if resolvedEnv == environment {
            portfolio.account?.accountNumber ?? credentials?.maskedKeyID ?? activeAccountContext?.displayLabel
        } else {
            storedMaskedKeyID(for: resolvedEnv)
        }

        let effectiveReason: OAuthUpgradeReason = if reason == .upgradeFromDirect, mismatchedOAuthIdentity != nil {
            .accountMismatch
        } else if expiredOAuthIdentity != nil, reason != .accountMismatch {
            .reconnectExpired
        } else {
            reason
        }

        // A new prompt replaces any sheet still on screen: resume its awaiter as "not authorized"
        // so `ensureServerOAuthAuthorized` callers never hang on an orphaned continuation.
        if let replacedID = oauthUpgradePrompt?.id,
           let continuation = oauthUpgradeContinuations.removeValue(forKey: replacedID) {
            continuation.resume(returning: false)
        }

        oauthUpgradePrompt = OAuthUpgradePromptRequest(
            environment: resolvedEnv,
            reason: effectiveReason,
            expectedAlpacaAccountID: expectedID,
            currentAccountLabel: currentLabel,
            mismatchedIdentityLabel: mismatchedOAuthIdentity?.shortAccountSuffix
        )
    }

    func dismissOAuthUpgradeSheet(authorized: Bool = false) {
        let dismissedID = oauthUpgradePrompt?.id
        oauthUpgradePrompt = nil
        if let dismissedID, let continuation = oauthUpgradeContinuations.removeValue(forKey: dismissedID) {
            continuation.resume(returning: authorized)
        }
    }

    /// Ensures the active account has a verified server-side OAuth grant before invoking server-managed features
    /// (Pie rebalance, Cloud AI trading). Presents `VicuOAuthUpgradeSheet` if unauthorized and awaits user completion.
    func ensureServerOAuthAuthorized(reason: OAuthUpgradeReason) async -> Bool {
        if isCurrentAccountOAuthAuthorized {
            return true
        }
        presentOAuthUpgradeSheet(reason: reason)
        guard let promptID = oauthUpgradePrompt?.id else {
            return false
        }
        return await withCheckedContinuation { continuation in
            oauthUpgradeContinuations[promptID] = continuation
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

    /// Transitions a Hybrid user (`direct` + verified server OAuth) into Pure OAuth Managed mode
    /// by deleting the local Keychain API Key & Secret while retaining `VicuSession`.
    func switchHybridToPureOAuthManaged() async {
        guard hasDirectCredentials, isCurrentAccountOAuthAuthorized else { return }
        await clearCredentials()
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
        vicuSession = try? services.vicuSessionStore.load()
        recomputeActiveAccountContext()
        guard targetEnvironment == environment else { return }
        if oauthUpgradePrompt == nil {
            presentOAuthUpgradeSheet(reason: .reconnectExpired, targetEnvironment: targetEnvironment)
        }
    }

    // MARK: - Private Handshake Helper

    private enum OAuthFlowCancellationError: Error {
        case userCancelled
    }

    private func executeAlpacaOAuthHandshake(environment targetEnvironment: TradeEnvironment) async throws -> VicuSession {
        if let existingSession = vicuSession {
            // A 401 *before* the browser opens means the session is already gone. After the user has
            // approved, a 401 is reported as an error instead of a second consent screen.
            let linkChallenge: AlpacaOAuthStartChallenge?
            do {
                linkChallenge = try await services.vicuAuth.startLinkAlpacaOAuth(environment: targetEnvironment)
            } catch VicuServerError.unauthenticatedSession {
                vicuSession = nil
                services.vicuMarketStream.reset()
                resetInvestmentThemesState()
                recomputeActiveAccountContext()
                linkChallenge = nil
            }
            if let linkChallenge {
                return try await authorizeAndLinkAlpacaOAuth(challenge: linkChallenge)
            }

            // Signing in fresh with an environment this user never linked would create a second
            // Vicu user and split Paper and Live. Sign back in with an environment the lost session
            // already held (which returns the same user), then link the new one to it.
            let alpacaEnvironments = existingSession.identities
                .filter(\.isAlpaca)
                .compactMap(\.tradeEnvironment)
            if !alpacaEnvironments.contains(targetEnvironment),
               let restoreEnvironment = alpacaEnvironments.first {
                let restoredSession = try await loginWithAlpacaOAuth(environment: restoreEnvironment)
                vicuSession = restoredSession
                recomputeActiveAccountContext()
                let linkChallenge = try await services.vicuAuth.startLinkAlpacaOAuth(environment: targetEnvironment)
                return try await authorizeAndLinkAlpacaOAuth(challenge: linkChallenge)
            }
        }

        return try await loginWithAlpacaOAuth(environment: targetEnvironment)
    }

    private func authorizeAndLinkAlpacaOAuth(challenge: AlpacaOAuthStartChallenge) async throws -> VicuSession {
        let result = try await services.oauthCoordinator.authenticate(
            authorizeURL: challenge.authorizeURL,
            expectedState: challenge.state
        )
        switch result {
        case .cancelled:
            throw OAuthFlowCancellationError.userCancelled
        case .authorized(let code, let state):
            do {
                return try await services.vicuAuth.linkAlpacaOAuth(code: code, state: state)
            } catch VicuServerError.unauthenticatedSession {
                vicuSession = nil
                services.vicuMarketStream.reset()
                resetInvestmentThemesState()
                recomputeActiveAccountContext()
                throw VicuServerError.unauthenticatedSession
            }
        }
    }

    private func loginWithAlpacaOAuth(environment: TradeEnvironment) async throws -> VicuSession {
        let loginChallenge = try await services.vicuAuth.startAlpacaOAuth(environment: environment)
        let result = try await services.oauthCoordinator.authenticate(
            authorizeURL: loginChallenge.authorizeURL,
            expectedState: loginChallenge.state
        )
        switch result {
        case .cancelled:
            throw OAuthFlowCancellationError.userCancelled
        case .authorized(let code, let state):
            return try await services.vicuAuth.loginWithAlpacaOAuth(
                code: code,
                state: state,
                deviceName: UIDevice.current.name
            )
        }
    }
}
