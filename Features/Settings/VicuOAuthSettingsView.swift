import SwiftUI

struct VicuOAuthSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale

    @State private var pendingUnlinkIdentity: VicuLinkedIdentity?
    @State private var isLogoutConfirmPresented = false
    @State private var isDeleteAccountConfirmPresented = false
    @State private var isLinkEnvironmentDialogPresented = false
    @State private var pendingDisclosureEnvironment: TradeEnvironment?
    @State private var identitySwitchFeedbackTrigger = 0
    @State private var oauthSuccessFeedbackTrigger = 0

    private var routeModeText: String {
        guard let context = app.activeAccountContext else {
            return L10n.Alpaca.accountStatusNotConfigured(locale: locale)
        }
        switch context.modeKind {
        case .directOnly:
            return L10n.VicuOAuth.modeDirectOnly(locale: locale)
        case .hybrid:
            return L10n.VicuOAuth.modeHybrid(locale: locale)
        case .vicuManaged:
            return L10n.VicuOAuth.modeManaged(locale: locale)
        }
    }

    private var oauthStatusPresentation: (text: String, tint: Color, dot: Color) {
        if app.isCurrentAccountOAuthAuthorized {
            return (
                L10n.VicuOAuth.statusAuthorized(locale: locale),
                AppTheme.ColorToken.positive,
                AppTheme.ColorToken.positive
            )
        }
        if app.mismatchedOAuthIdentity != nil {
            return (
                L10n.VicuOAuth.statusAccountMismatch(locale: locale),
                AppTheme.ColorToken.warning,
                AppTheme.ColorToken.warning
            )
        }
        if app.expiredOAuthIdentity != nil {
            return (
                L10n.VicuOAuth.statusExpired(locale: locale),
                AppTheme.ColorToken.warning,
                AppTheme.ColorToken.warning
            )
        }
        return (
            L10n.VicuOAuth.statusUnauthorized(locale: locale),
            .secondary,
            Color(.tertiaryLabel)
        )
    }

    private var allAlpacaIdentities: [VicuLinkedIdentity] {
        guard let session = app.vicuSession else { return [] }
        return session.identities
            .filter(\.isAlpaca)
            .sorted { lhs, rhs in
                if lhs.env != rhs.env {
                    return lhs.env == TradeEnvironment.live.rawValue
                }
                return lhs.lastLoginAt > rhs.lastLoginAt
            }
    }

    private func isIdentitySelected(_ identity: VicuLinkedIdentity) -> Bool {
        if let activeID = app.activeAccountContext?.serverOAuthIdentityID {
            return activeID == identity.id
        }
        guard let env = identity.tradeEnvironment else { return false }
        let preferred = app.preferredConnectedIdentity(
            in: app.vicuSession?.connectedAlpacaIdentities(for: env) ?? [],
            for: env
        )
        return preferred?.id == identity.id
    }

    var body: some View {
        List {
            statusSection
            linkedIdentitiesSection

            if app.vicuSession != nil {
                cloudSessionSection
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(L10n.VicuOAuth.settingsNavTitle)
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: identitySwitchFeedbackTrigger)
        .sensoryFeedback(.success, trigger: oauthSuccessFeedbackTrigger)
        .refreshable {
            await performRefreshStatus()
        }
        .task {
            if app.vicuSession != nil {
                await app.refreshVicuUserSessionSilently()
            }
        }
        .confirmationDialog(
            L10n.VicuOAuth.linkAnotherAccountAction,
            isPresented: $isLinkEnvironmentDialogPresented,
            titleVisibility: .visible
        ) {
            ForEach(TradeEnvironment.allCases) { targetEnv in
                Button(targetEnv.titleText(locale: locale)) {
                    pendingDisclosureEnvironment = targetEnv
                }
            }
            Button(L10n.Common.cancel, role: .cancel) {}
        }
        .sheet(item: $pendingDisclosureEnvironment) { targetEnv in
            AlpacaAuthorizationDisclosureSheet(
                onDeny: {},
                onAllow: {
                    Task {
                        await linkAccount(environment: targetEnv)
                    }
                }
            )
        }
        .alert(
            L10n.VicuOAuth.unlinkConfirmTitle,
            isPresented: Binding(
                get: { pendingUnlinkIdentity != nil },
                set: { if !$0 { pendingUnlinkIdentity = nil } }
            ),
            presenting: pendingUnlinkIdentity
        ) { identity in
            Button(L10n.VicuOAuth.unlinkIdentityAction, role: .destructive) {
                pendingUnlinkIdentity = nil
                Task {
                    await performUnlink(identity)
                }
            }
            Button(L10n.Common.cancel, role: .cancel) {
                pendingUnlinkIdentity = nil
            }
        } message: { _ in
            Text(L10n.VicuOAuth.unlinkConfirmMessage)
        }
        .alert(
            L10n.VicuOAuth.logoutConfirmTitle,
            isPresented: $isLogoutConfirmPresented
        ) {
            Button(L10n.VicuOAuth.logoutAction, role: .destructive) {
                Task {
                    await app.logoutVicuSession()
                }
            }
            Button(L10n.Common.cancel, role: .cancel) {}
        } message: {
            Text(L10n.VicuOAuth.logoutConfirmMessage)
        }
        .alert(
            L10n.VicuOAuth.deleteCloudAccountConfirmTitle,
            isPresented: $isDeleteAccountConfirmPresented
        ) {
            Button(L10n.VicuOAuth.deleteCloudAccountConfirmButton, role: .destructive) {
                Task {
                    await performDeleteAccount()
                }
            }
            Button(L10n.Common.cancel, role: .cancel) {}
        } message: {
            Text(L10n.VicuOAuth.deleteCloudAccountConfirmMessage)
        }
    }

    private var statusSection: some View {
        let status = oauthStatusPresentation

        return Section {
            AppSettingsRow(
                title: L10n.VicuOAuth.oauthGrantLabel,
                detail: status.text,
                detailColor: status.tint,
                detailDotColor: status.dot,
                systemImage: AppIcon.Alpaca.oauth,
                badgeColor: AppTheme.ColorToken.brand
            )

            AppSettingsRow(
                title: L10n.VicuOAuth.executionRouteLabel,
                detail: routeModeText,
                systemImage: app.activeAccountContext?.isVicuManaged == true ? AppIcon.Alpaca.cloud : AppIcon.Alpaca.credential,
                badgeColor: .indigo
            )

            if !app.isCurrentAccountOAuthAuthorized {
                Button {
                    let reason: OAuthUpgradeReason = if app.expiredOAuthIdentity != nil {
                        .reconnectExpired
                    } else if app.mismatchedOAuthIdentity != nil {
                        .accountMismatch
                    } else {
                        .upgradeFromDirect
                    }
                    if app.hasDirectCredentials || app.expiredOAuthIdentity != nil || app.mismatchedOAuthIdentity != nil {
                        app.presentOAuthUpgradeSheet(reason: reason)
                    } else {
                        Task {
                            await linkAccount(environment: app.environment)
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        if app.isOAuthAuthorizing {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: AppIcon.Alpaca.upgrade)
                                .foregroundStyle(AppTheme.ColorToken.brandText)
                        }

                        Text(
                            app.expiredOAuthIdentity != nil
                                ? L10n.VicuOAuth.reconnectAction
                                : L10n.VicuOAuth.authorizeUpgradeAction
                        )
                        .font(AppTypography.rowTitle.weight(.medium))
                        .foregroundStyle(AppTheme.ColorToken.brandText)
                    }
                    .frame(minHeight: 36)
                }
                .disabled(app.isOAuthAuthorizing)
            }
        } header: {
            Text(L10n.VicuOAuth.currentRouteSection)
        } footer: {
            if !app.isCurrentAccountOAuthAuthorized {
                Text(L10n.VicuOAuth.authorizeUpgradeFooter)
            }
        }
    }

    private var linkedIdentitiesSection: some View {
        let identities = allAlpacaIdentities
        let canUnlink = (app.vicuSession?.identities.count ?? 0) > 1

        return Section {
            ForEach(identities) { identity in
                VicuLinkedIdentityRow(
                    identity: identity,
                    isSelected: isIdentitySelected(identity),
                    locale: locale,
                    canUnlink: canUnlink,
                    onSelect: {
                        guard identity.oauthConnected, let env = identity.tradeEnvironment else {
                            if let env = identity.tradeEnvironment {
                                app.presentOAuthUpgradeSheet(reason: .reconnectExpired, targetEnvironment: env)
                            }
                            return
                        }
                        identitySwitchFeedbackTrigger += 1
                        Task {
                            await app.selectPreferredOAuthIdentity(identity.id, for: env)
                        }
                    },
                    onUnlink: {
                        pendingUnlinkIdentity = identity
                    }
                )
            }

            Button {
                isLinkEnvironmentDialogPresented = true
            } label: {
                Label(L10n.VicuOAuth.linkAnotherAccountAction, systemImage: "plus.circle.fill")
                    .foregroundStyle(AppTheme.ColorToken.brandText)
            }
            .disabled(app.isOAuthAuthorizing)
        } header: {
            Text(L10n.VicuOAuth.linkedIdentitiesSection)
        } footer: {
            Text(L10n.VicuOAuth.linkedIdentitiesFooter)
        }
    }

    private var cloudSessionSection: some View {
        Section {
            Button(role: .destructive) {
                isLogoutConfirmPresented = true
            } label: {
                Label(L10n.VicuOAuth.logoutAction, systemImage: "rectangle.portrait.and.arrow.right")
            }
            .disabled(app.isOAuthAuthorizing)

            Button(role: .destructive) {
                isDeleteAccountConfirmPresented = true
            } label: {
                Label(L10n.VicuOAuth.deleteCloudAccountAction, systemImage: "trash")
            }
            .disabled(app.isOAuthAuthorizing)
        } header: {
            Text(L10n.VicuOAuth.sessionSection)
        }
    }

    private func linkAccount(environment targetEnv: TradeEnvironment) async {
        let result = await app.linkAlpacaOAuthIdentity(environment: targetEnv)
        switch result {
        case .success:
            oauthSuccessFeedbackTrigger += 1
            toastCenter.show(L10n.VicuOAuth.authorizedSuccessToast(locale: locale))
        case .failure(let message):
            toastCenter.showErrorMessage(message)
        case .cancelled:
            break
        }
    }

    private func performRefreshStatus() async {
        guard app.vicuSession != nil else { return }
        do {
            try await app.refreshVicuUserSession()
        } catch where error.isRequestCancellation {
            return
        } catch {
            toastCenter.showError(error, locale: locale)
        }
    }

    private func performUnlink(_ identity: VicuLinkedIdentity) async {
        do {
            try await app.unlinkOAuthIdentity(identity)
        } catch where error.isRequestCancellation {
            return
        } catch {
            toastCenter.showError(error, locale: locale)
        }
    }

    private func performDeleteAccount() async {
        do {
            try await app.deleteVicuAccount()
        } catch where error.isRequestCancellation {
            return
        } catch {
            toastCenter.showError(error, locale: locale)
        }
    }
}

private struct VicuLinkedIdentityRow: View {
    let identity: VicuLinkedIdentity
    let isSelected: Bool
    let locale: Locale
    let canUnlink: Bool
    let onSelect: () -> Void
    let onUnlink: () -> Void

    private var envTitle: String {
        identity.tradeEnvironment?.titleText(locale: locale) ?? identity.env.uppercased()
    }

    private var statusText: String {
        identity.oauthConnected
            ? L10n.VicuOAuth.statusAuthorized(locale: locale)
            : L10n.VicuOAuth.statusExpired(locale: locale)
    }

    private var statusColor: Color {
        identity.oauthConnected ? AppTheme.ColorToken.positive : AppTheme.ColorToken.warning
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 12) {
                AppSettingsCompactBadge(
                    systemImage: identity.tradeEnvironment == .paper ? "flask.fill" : "building.columns.fill",
                    color: .secondary
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(identity.shortAccountSuffix)
                        .font(AppTypography.rowTitle.monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(envTitle)
                            .font(AppTypography.caption)
                            .foregroundStyle(.secondary)

                        Text("·")
                            .font(AppTypography.caption)
                            .foregroundStyle(.tertiary)

                        AppSettingsStatusDot(color: statusColor, size: 6)

                        Text(statusText)
                            .font(AppTypography.caption)
                            .foregroundStyle(statusColor)
                    }
                }

                Spacer(minLength: 8)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if canUnlink {
                Button(role: .destructive, action: onUnlink) {
                    Label(L10n.VicuOAuth.unlinkIdentityAction, systemImage: "trash")
                }
            }
        }
        .contextMenu {
            if canUnlink {
                Button(role: .destructive, action: onUnlink) {
                    Label(L10n.VicuOAuth.unlinkIdentityAction, systemImage: "trash")
                }
            }
        }
    }
}

#Preview {
    NavigationStack {
        VicuOAuthSettingsView()
            .environment(AppModel())
            .environment(AppToastCenter())
    }
}
