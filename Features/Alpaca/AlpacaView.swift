import SwiftUI

struct AlpacaView: View {
    var body: some View {
        AlpacaCredentialConfigurationView()
    }
}

struct AlpacaCredentialOnboardingView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    private var onboardingLegalConsentText: AttributedString {
        let raw = L10n.string("alpaca.onboarding_legal_consent", locale: locale)
        guard var attributed = try? AttributedString(markdown: raw) else {
            return AttributedString(raw)
        }
        for run in attributed.runs where run.link != nil {
            attributed[run.range].underlineStyle = .single
        }
        return attributed
    }

    private var environmentBinding: Binding<TradeEnvironment> {
        Binding(
            get: { app.environment },
            set: { newEnv in
                guard newEnv != app.environment, !app.isOAuthAuthorizing, !app.credentialsStatus.isTesting else {
                    return
                }
                Task {
                    await app.updateEnvironment(newEnv)
                }
            }
        )
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 44)

                    VStack(spacing: 18) {
                        OnboardingBrandIcon()

                        VStack(spacing: 8) {
                            Text(L10n.Alpaca.onboardingTitle)
                                .font(.system(size: 36, weight: .bold))
                                .tracking(-0.6)
                                .foregroundStyle(.primary)

                            Text(L10n.Alpaca.onboardingSubtitle)
                                .font(.body)
                                .foregroundStyle(.secondary)
                                .lineSpacing(3)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)

                    Spacer(minLength: 56)

                    VStack(spacing: 12) {
                        NavigationLink {
                            AlpacaOAuthLoginView()
                        } label: {
                            Text(L10n.Alpaca.loginWithAlpaca)
                                .font(.headline.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                                .foregroundStyle(AppTheme.ColorToken.actionPrimaryForeground)
                                .padding(.horizontal, 16)
                                .frame(maxWidth: .infinity)
                                .frame(height: 54)
                                .background(AppTheme.ColorToken.actionPrimary, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(AppSheetPressButtonStyle())
                        .accessibilityIdentifier("onboarding.oauthAuthorizeButton")

                        NavigationLink {
                            AlpacaDirectConnectView()
                        } label: {
                            Text(L10n.Alpaca.directConnect)
                                .font(.headline.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 16)
                                .frame(maxWidth: .infinity)
                                .frame(height: 54)
                                .background(Color(.secondarySystemFill), in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(AppSheetPressButtonStyle())
                        .accessibilityIdentifier("onboarding.directToggle")
                    }

                    VStack(spacing: 14) {
                        Picker(L10n.Alpaca.environment, selection: environmentBinding) {
                            ForEach([TradeEnvironment.live, TradeEnvironment.paper]) { env in
                                Text(env.title).tag(env)
                            }
                        }
                        .pickerStyle(.segmented)
                        .controlSize(.small)
                        .frame(maxWidth: 196)
                        .accessibilityIdentifier("onboarding.environmentPicker")

                        Text(onboardingLegalConsentText)
                            .font(AppTypography.caption)
                            .foregroundStyle(.tertiary)
                            .tint(.secondary)
                            .multilineTextAlignment(.center)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 8)
                            .accessibilityIdentifier("onboarding.legalConsent")
                    }
                    .padding(.top, 22)
                    .padding(.bottom, 12)
                }
                .frame(maxWidth: 420)
                .frame(maxWidth: .infinity, minHeight: max(0, proxy.size.height))
                .padding(.horizontal, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .tint(.primary)
        .sensoryFeedback(.selection, trigger: app.environment)
        .inAppWebSheet()
    }
}

private struct OnboardingBrandIcon: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [Color(red: 0.14, green: 0.15, blue: 0.18), Color(red: 0.08, green: 0.09, blue: 0.11)]
                            : [Color(red: 0.98, green: 0.985, blue: 0.995), Color(red: 0.93, green: 0.945, blue: 0.97)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            VicuBrandMark()
                .frame(width: 50, height: 50)
        }
        .frame(width: 80, height: 80)
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.06),
                    lineWidth: 0.5
                )
        }
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.06),
            radius: 16,
            y: 6
        )
        .accessibilityHidden(true)
    }
}

private struct AlpacaOAuthLoginView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale

    @State private var oauthSuccessTrigger = 0
    @State private var isAuthorizationDisclosurePresented = false
    @State private var showDashboardRetryHint = false

    private var environmentBinding: Binding<TradeEnvironment> {
        Binding(
            get: { app.environment },
            set: { newEnv in
                guard newEnv != app.environment, !app.isOAuthAuthorizing else { return }
                showDashboardRetryHint = false
                Task {
                    await app.updateEnvironment(newEnv)
                }
            }
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 0) {
                    HStack {
                        Text(L10n.Alpaca.accountType)
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(.primary)

                        Spacer(minLength: 12)

                        Picker(L10n.Alpaca.accountType, selection: environmentBinding) {
                            ForEach([TradeEnvironment.live, TradeEnvironment.paper]) { env in
                                Text(env.title).tag(env)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .tint(.secondary)
                        .disabled(app.isOAuthAuthorizing)
                    }
                    .padding(.horizontal, 18)
                    .frame(minHeight: 50)

                    AppSheetDivider()
                        .padding(.horizontal, 18)

                    HStack {
                        Text(L10n.Alpaca.connectionMethod)
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(.primary)

                        Spacer(minLength: 12)

                        Text("Alpaca OAuth")
                            .font(AppTypography.rowMeta)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 18)
                    .frame(minHeight: 50)

                    AppSheetDivider()
                        .padding(.horizontal, 18)

                    HStack {
                        Text(L10n.Alpaca.endpoint)
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(.primary)

                        Spacer(minLength: 12)

                        Text(app.environment.baseURL.host() ?? "")
                            .font(.footnote.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 18)
                    .frame(minHeight: 50)
                }
                .background(
                    AppTheme.ColorToken.groupedSurface,
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )

                if showDashboardRetryHint {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "info.circle")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)

                        Text(L10n.VicuOAuth.dashboardRetryHint)
                            .font(AppTypography.detail)
                            .foregroundStyle(.secondary)
                            .lineSpacing(AppTypography.secondaryLineSpacing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        AppTheme.ColorToken.groupedSurface,
                        in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
                    )
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("oauth.login.dashboardRetryHint")
                }

                Button {
                    isAuthorizationDisclosurePresented = true
                } label: {
                    ZStack {
                        Text(L10n.Alpaca.oauthContinue)
                            .font(.headline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                            .opacity(app.isOAuthAuthorizing ? 0 : 1)

                        if app.isOAuthAuthorizing {
                            ProgressView()
                                .controlSize(.regular)
                                .tint(AppTheme.ColorToken.actionPrimaryForeground)
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                    }
                    .foregroundStyle(AppTheme.ColorToken.actionPrimaryForeground)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(AppTheme.ColorToken.actionPrimary, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(AppSheetPressButtonStyle())
                .disabled(app.isOAuthAuthorizing)
                .accessibilityLabel(app.isOAuthAuthorizing ? L10n.VicuOAuth.authorizingAction : L10n.Alpaca.oauthContinue)

                if !showDashboardRetryHint {
                    Text(L10n.VicuOAuth.dashboardRedirectHint)
                        .font(AppTypography.caption)
                        .foregroundStyle(.tertiary)
                        .lineSpacing(AppTypography.secondaryLineSpacing)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 8)
                }
            }
            .animation(.easeOut(duration: 0.15), value: showDashboardRetryHint)
            .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
            .padding(.top, 20)
            .padding(.bottom, 32)
        }
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .navigationTitle(L10n.Alpaca.loginWithAlpaca)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .sensoryFeedback(.selection, trigger: app.environment)
        .sensoryFeedback(.success, trigger: oauthSuccessTrigger)
        .sheet(isPresented: $isAuthorizationDisclosurePresented) {
            AlpacaAuthorizationDisclosureSheet(
                onDeny: {},
                onAllow: {
                    authorize()
                }
            )
        }
    }

    private func authorize() {
        showDashboardRetryHint = false
        Task {
            switch await app.signInWithAlpacaOAuth(environment: app.environment) {
            case .success(let environment):
                oauthSuccessTrigger += 1
                toastCenter.show(
                    app.connectedAccountToastMessage(for: environment, locale: locale)
                )
            case .failure(let message):
                toastCenter.showErrorMessage(message)
            case .cancelled:
                withAnimation(.easeOut(duration: 0.15)) {
                    showDashboardRetryHint = true
                }
            }
        }
    }
}

private struct AlpacaDirectConnectView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale

    @State private var keyID = ""
    @State private var secretKey = ""
    @State private var isSecretVisible = false
    @State private var isConnecting = false
    @State private var connectSuccessTrigger = 0
    @FocusState private var focusedField: CredentialField?

    private var isBusy: Bool {
        isConnecting || app.credentialsStatus.isTesting || app.isOAuthAuthorizing
    }

    private var canConnect: Bool {
        !keyID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !secretKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !isBusy
    }

    private var environmentBinding: Binding<TradeEnvironment> {
        Binding(
            get: { app.environment },
            set: { newEnv in
                guard newEnv != app.environment, !isBusy else { return }
                focusedField = nil
                keyID = ""
                secretKey = ""
                isSecretVisible = false
                Task {
                    await app.updateEnvironment(newEnv)
                }
            }
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 0) {
                    HStack {
                        Text(L10n.Alpaca.accountType)
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(.primary)

                        Spacer(minLength: 12)

                        Picker(L10n.Alpaca.accountType, selection: environmentBinding) {
                            ForEach([TradeEnvironment.live, TradeEnvironment.paper]) { env in
                                Text(env.title).tag(env)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .tint(.secondary)
                        .disabled(isBusy)
                    }
                    .padding(.horizontal, 18)
                    .frame(minHeight: 50)

                    AppSheetDivider()
                        .padding(.horizontal, 18)

                    HStack {
                        Text(L10n.Alpaca.endpoint)
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(.primary)

                        Spacer(minLength: 12)

                        Text(app.environment.baseURL.host() ?? "")
                            .font(.footnote.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 18)
                    .frame(minHeight: 50)
                }
                .background(
                    AppTheme.ColorToken.groupedSurface,
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )

                VStack(spacing: 0) {
                    TextField(L10n.Alpaca.apiKeyID, text: $keyID)
                        .font(AppTypography.rowTitle)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.username)
                        .focused($focusedField, equals: .keyID)
                        .submitLabel(.next)
                        .onSubmit {
                            focusedField = .secretKey
                        }
                        .disabled(isBusy)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 52)

                    AppSheetDivider()
                        .padding(.horizontal, 18)

                    HStack(spacing: 10) {
                        Group {
                            if isSecretVisible {
                                TextField(L10n.Alpaca.apiSecretKey, text: $secretKey)
                            } else {
                                SecureField(L10n.Alpaca.apiSecretKey, text: $secretKey)
                            }
                        }
                        .font(AppTypography.rowTitle)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.password)
                        .focused($focusedField, equals: .secretKey)
                        .submitLabel(.go)
                        .onSubmit {
                            connect()
                        }
                        .disabled(isBusy)

                        if !secretKey.isEmpty {
                            Button {
                                isSecretVisible.toggle()
                            } label: {
                                Image(systemName: isSecretVisible ? "eye.slash" : "eye")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(isBusy)
                            .accessibilityLabel(L10n.Alpaca.toggleSecretVisibility)
                        }
                    }
                    .padding(.leading, 18)
                    .padding(.trailing, secretKey.isEmpty ? 18 : 6)
                    .frame(minHeight: 52)
                }
                .background(
                    AppTheme.ColorToken.groupedSurface,
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )
                .overlay {
                    if focusedField != nil {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(AppTheme.ColorToken.brand, lineWidth: 1.5)
                    }
                }

                VStack(spacing: 12) {
                    Button {
                        connect()
                    } label: {
                        ZStack {
                            Text(L10n.Alpaca.connectSubmit)
                                .font(.headline.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                                .opacity(isBusy ? 0 : 1)

                            if isBusy {
                                ProgressView()
                                    .controlSize(.regular)
                                    .tint(AppTheme.ColorToken.actionPrimaryForeground)
                                    .frame(maxWidth: .infinity, alignment: .center)
                            }
                        }
                        .foregroundStyle(
                            canConnect || isBusy
                                ? AppTheme.ColorToken.actionPrimaryForeground
                                : Color(.tertiaryLabel)
                        )
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(
                            canConnect || isBusy
                                ? AppTheme.ColorToken.actionPrimary
                                : Color(.tertiarySystemFill),
                            in: Capsule()
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(AppSheetPressButtonStyle())
                    .disabled(!canConnect)

                    Text(L10n.Alpaca.onboardingKeychainNote)
                        .font(AppTypography.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
            .padding(.top, 20)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .navigationTitle(L10n.Alpaca.directConnect)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .sensoryFeedback(.selection, trigger: app.environment)
        .sensoryFeedback(.success, trigger: connectSuccessTrigger)
        .task {
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled, keyID.isEmpty {
                focusedField = .keyID
            }
        }
    }

    private func connect() {
        guard canConnect else { return }

        focusedField = nil
        isConnecting = true
        Task {
            defer { isConnecting = false }

            switch await app.connectAndSaveCredentials(keyID: keyID, secretKey: secretKey) {
            case .success(let environment):
                connectSuccessTrigger += 1
                keyID = ""
                secretKey = ""
                isSecretVisible = false
                toastCenter.show(
                    app.connectedAccountToastMessage(for: environment, locale: locale)
                )
            case .failure(let message):
                toastCenter.showErrorMessage(message)
            case .cancelled:
                break
            }
        }
    }
}

private struct AlpacaCredentialConfigurationView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale

    private enum ActiveAlert: Identifiable {
        case switchEnvironment(TradeEnvironment)
        case unlinkIdentity(VicuLinkedIdentity)
        case logout
        case deleteAccount

        var id: String {
            switch self {
            case .switchEnvironment(let env):
                return "switch-\(env.rawValue)"
            case .unlinkIdentity(let identity):
                return "unlink-\(identity.id)"
            case .logout:
                return "logout"
            case .deleteAccount:
                return "delete-account"
            }
        }
    }

    private enum SessionAction {
        case logout
        case deleteAccount
    }

    @State private var keyID = ""
    @State private var secretKey = ""
    @State private var isCurrentCredentialInputVerified = false
    @State private var isRemoveCredentialsConfirmationPresented = false
    @State private var pendingConnectEnvironment: TradeEnvironment?
    @State private var isAuthorizationDisclosurePresented = false
    @State private var pendingLinkDisclosureEnvironment: TradeEnvironment?
    @State private var activeAlert: ActiveAlert?
    @State private var activeSessionAction: SessionAction?
    @State private var identitySwitchFeedbackTrigger = 0
    @State private var oauthSuccessFeedbackTrigger = 0
    @State private var environmentSummaries: [TradeEnvironment: String] = [:]
    @FocusState private var focusedField: CredentialField?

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

    private var oauthStatusPresentation: (text: String, tint: Color, dot: Color?) {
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
            app.vicuSession != nil ? Color(.tertiaryLabel) : nil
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

    private var hasCredentialInput: Bool {
        !keyID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !secretKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canTestConnection: Bool {
        hasCredentialInput && !app.credentialsStatus.isTesting && !app.isOAuthAuthorizing
    }

    private var canSaveCredentials: Bool {
        hasCredentialInput &&
        isCurrentCredentialInputVerified &&
        !app.credentialsStatus.isTesting &&
        !app.isOAuthAuthorizing
    }

    private var isAnyAuthBusy: Bool {
        app.credentialsStatus.isTesting || app.isOAuthAuthorizing || activeSessionAction != nil
    }

    private func alertTitle(for alert: ActiveAlert) -> LocalizedStringKey {
        switch alert {
        case .switchEnvironment(let target):
            return LocalizedStringKey(L10n.Alpaca.switchConfirmTitle(target.titleText(locale: locale), locale: locale))
        case .unlinkIdentity:
            return L10n.VicuOAuth.unlinkConfirmTitle
        case .logout:
            return L10n.VicuOAuth.logoutConfirmTitle
        case .deleteAccount:
            return L10n.VicuOAuth.deleteCloudAccountConfirmTitle
        }
    }

    var body: some View {
        BasicLayout(L10n.Alpaca.title, titleDisplayMode: .inline, style: .form) {
            settingsContent()
        }
        .scrollDismissesKeyboard(.interactively)
        .tint(.primary)
        .refreshable {
            guard app.vicuSession != nil else { return }
            do {
                try await app.refreshVicuUserSession()
            } catch where error.isRequestCancellation {
                return
            } catch {
                toastCenter.showError(error, locale: locale)
            }
        }
        .task {
            refreshEnvironmentSummaries()
            if app.vicuSession != nil {
                await app.refreshVicuUserSessionSilently()
            }
        }
        .sensoryFeedback(.selection, trigger: identitySwitchFeedbackTrigger)
        .sensoryFeedback(.success, trigger: oauthSuccessFeedbackTrigger)
        .onChange(of: app.maskedCredentialKeyID) { _, _ in
            refreshEnvironmentSummaries()
        }
        .onChange(of: app.vicuSession) { _, _ in
            refreshEnvironmentSummaries()
        }
        .onChange(of: app.activeAccountContext) { _, _ in
            refreshEnvironmentSummaries()
        }
        .onChange(of: app.environment) { _, _ in
            refreshEnvironmentSummaries()
        }
        .sheet(isPresented: $isAuthorizationDisclosurePresented) {
            AlpacaAuthorizationDisclosureSheet(
                onDeny: {},
                onAllow: {
                    connectViaAlpacaOAuth()
                }
            )
        }
        .sheet(item: $pendingLinkDisclosureEnvironment) { target in
            AlpacaAuthorizationDisclosureSheet(
                onDeny: {},
                onAllow: {
                    Task {
                        await linkAccount(environment: target)
                    }
                }
            )
        }
        .sheet(item: $pendingConnectEnvironment) { target in
            AlpacaConnectEnvironmentSheet(targetEnvironment: target) {
                refreshEnvironmentSummaries()
                toastCenter.show(connectedToastMessage(environment: target))
            }
        }
        .alert(
            activeAlert.map(alertTitle(for:)) ?? "",
            isPresented: Binding(
                get: { activeAlert != nil },
                set: { if !$0 { activeAlert = nil } }
            ),
            presenting: activeAlert
        ) { alert in
            switch alert {
            case .switchEnvironment(let target):
                Button(L10n.Alpaca.switchConfirmAction(locale: locale)) {
                    activeAlert = nil
                    handleEnvironmentChange(target)
                }
                Button(L10n.Common.cancel, role: .cancel) {
                    activeAlert = nil
                }
            case .unlinkIdentity(let identity):
                Button(L10n.VicuOAuth.unlinkIdentityAction, role: .destructive) {
                    activeAlert = nil
                    Task {
                        await performUnlink(identity)
                    }
                }
                Button(L10n.Common.cancel, role: .cancel) {
                    activeAlert = nil
                }
            case .logout:
                Button(L10n.VicuOAuth.logoutAction, role: .destructive) {
                    activeAlert = nil
                    Task {
                        await performLogout()
                    }
                }
                Button(L10n.Common.cancel, role: .cancel) {
                    activeAlert = nil
                }
            case .deleteAccount:
                Button(L10n.VicuOAuth.deleteCloudAccountConfirmButton, role: .destructive) {
                    activeAlert = nil
                    Task {
                        await performDeleteAccount()
                    }
                }
                Button(L10n.Common.cancel, role: .cancel) {
                    activeAlert = nil
                }
            }
        } message: { alert in
            switch alert {
            case .switchEnvironment(let target):
                Text(L10n.Alpaca.switchConfirmMessage(target.titleText(locale: locale), locale: locale))
            case .unlinkIdentity:
                Text(L10n.VicuOAuth.unlinkConfirmMessage)
            case .logout:
                Text(L10n.VicuOAuth.logoutConfirmMessage)
            case .deleteAccount:
                Text(L10n.VicuOAuth.deleteCloudAccountConfirmMessage)
            }
        }
    }

    // MARK: - Settings Mode

    @ViewBuilder
    private func settingsContent() -> some View {
        Section {
            ForEach(TradeEnvironment.allCases) { target in
                AccountEnvironmentRow(
                    environment: target,
                    isActive: app.environment == target,
                    isTesting: app.environment == target && app.credentialsStatus.isTesting,
                    connectionSummary: environmentSummaries[target],
                    locale: locale
                ) {
                    selectEnvironmentRow(target)
                }
                .disabled(isAnyAuthBusy)
            }
        } header: {
            Text(L10n.Alpaca.accountsSection)
        } footer: {
            Text(L10n.Alpaca.accountsFooter)
        }

        connectionSection

        if let diagnostics = app.connectionDiagnostics {
            Section {
                ConnectionDiagnosticsView(diagnostics: diagnostics)
            } header: {
                Text(L10n.Alpaca.networkDiagnostics)
            }
        }

        if app.vicuSession != nil {
            linkedIdentitiesSection
        }

        if app.hasDirectCredentials {
            savedCredentialsSection
        } else if app.activeAccountContext?.isVicuManaged != true {
            credentialInputSection
        }

        if app.vicuSession != nil {
            vicuAccountSection
        }
    }

    private var connectionSection: some View {
        let status = oauthStatusPresentation

        return Section {
            ConnectionStatusRow(status: app.credentialsStatus)

            if app.vicuSession != nil {
                AppSettingsRow(
                    title: L10n.VicuOAuth.oauthGrantLabel,
                    detail: status.text,
                    detailColor: status.tint,
                    detailDotColor: status.dot,
                    systemImage: AppIcon.Alpaca.oauth,
                    badgeColor: AppTheme.ColorToken.brand
                )
                .accessibilityIdentifier("alpaca.vicuOAuth")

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
                            pendingLinkDisclosureEnvironment = app.environment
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
                    .disabled(isAnyAuthBusy)
                }

                if !app.hasDirectCredentials && app.activeAccountContext?.isVicuManaged == true {
                    Button {
                        testSavedConnection()
                    } label: {
                        if app.credentialsStatus.isTesting {
                            HStack {
                                ProgressView()
                                    .controlSize(.small)
                                Text(L10n.Alpaca.testingConnection)
                            }
                        } else {
                            Label(L10n.Alpaca.testSavedConnection, systemImage: AppIcon.Alpaca.testConnection)
                        }
                    }
                    .disabled(isAnyAuthBusy)
                    .accessibilityHint(L10n.Alpaca.testConnectionHint)
                }
            } else {
                Button {
                    if app.hasDirectCredentials {
                        app.presentOAuthUpgradeSheet(reason: .upgradeFromDirect)
                    } else {
                        isAuthorizationDisclosurePresented = true
                    }
                } label: {
                    HStack(spacing: 8) {
                        AppSettingsRow(
                            title: L10n.VicuOAuth.settingsRowTitle,
                            detail: status.text,
                            detailColor: status.tint,
                            detailDotColor: status.dot,
                            systemImage: AppIcon.Alpaca.oauth,
                            badgeColor: AppTheme.ColorToken.brand
                        )

                        if app.isOAuthAuthorizing {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isAnyAuthBusy)
                .accessibilityIdentifier("alpaca.vicuOAuth")
            }
        } header: {
            Text(L10n.Alpaca.connection)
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
                        activeAlert = .unlinkIdentity(identity)
                    }
                )
            }
        } header: {
            Text(L10n.VicuOAuth.linkedIdentitiesSection)
        } footer: {
            if identities.count > 1 {
                Text(L10n.VicuOAuth.linkedIdentitiesFooter)
            }
        }
    }

    private var vicuAccountSection: some View {
        Section {
            Button {
                activeAlert = .logout
            } label: {
                HStack {
                    Label(L10n.VicuOAuth.logoutAction, systemImage: "rectangle.portrait.and.arrow.right")
                        .foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    if activeSessionAction == .logout {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            }
            .disabled(isAnyAuthBusy)

            Button(role: .destructive) {
                activeAlert = .deleteAccount
            } label: {
                HStack {
                    Label(L10n.VicuOAuth.deleteCloudAccountAction, systemImage: "trash")
                    Spacer(minLength: 8)
                    if activeSessionAction == .deleteAccount {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            }
            .disabled(isAnyAuthBusy)
        } header: {
            Text(L10n.VicuOAuth.sessionSection)
        } footer: {
            Text(L10n.VicuOAuth.sessionFooter)
        }
    }

    private func refreshEnvironmentSummaries() {
        var summaries: [TradeEnvironment: String] = [:]
        for target in TradeEnvironment.allCases {
            summaries[target] = app.environmentConnectionDisplaySummary(for: target, locale: locale)
        }
        if summaries != environmentSummaries {
            environmentSummaries = summaries
        }
    }

    private func selectEnvironmentRow(_ target: TradeEnvironment) {
        guard target != app.environment else {
            return
        }

        if app.isEnvironmentConfigured(target) {
            activeAlert = .switchEnvironment(target)
        } else {
            pendingConnectEnvironment = target
        }
    }

    // MARK: - Actions

    private func connectViaAlpacaOAuth() {
        focusedField = nil
        Task {
            switch await app.signInWithAlpacaOAuth(environment: app.environment) {
            case .success(let environment):
                toastCenter.show(connectedToastMessage(environment: environment))
            case .failure(let message):
                toastCenter.showErrorMessage(message)
            case .cancelled:
                break
            }
        }
    }

    private func saveCredentials() {
        guard canSaveCredentials else {
            return
        }

        focusedField = nil
        Task {
            let didSave = await app.saveCredentials(keyID: keyID, secretKey: secretKey)
            if didSave {
                keyID = ""
                secretKey = ""
                isCurrentCredentialInputVerified = false
                toastCenter.show(connectedToastMessage(environment: app.environment))
            } else if let message = app.credentialMessage {
                toastCenter.showErrorMessage(message)
            }
        }
    }

    private func testConnection() {
        guard canTestConnection else {
            return
        }

        focusedField = nil
        Task {
            isCurrentCredentialInputVerified = await app.testConnection(
                keyID: keyID,
                secretKey: secretKey
            )
            if !isCurrentCredentialInputVerified, let message = app.credentialMessage {
                toastCenter.showErrorMessage(message)
            }
        }
    }

    private func testSavedConnection() {
        Task {
            await app.testSavedConnection()
            if let message = app.credentialMessage {
                toastCenter.showErrorMessage(message)
            }
        }
    }

    private func removeCredentials() {
        Task {
            await app.clearCredentials()
            keyID = ""
            secretKey = ""
            isCurrentCredentialInputVerified = false
            if let message = app.credentialMessage {
                toastCenter.showErrorMessage(message)
            }
        }
    }

    private func invalidateCurrentCredentialInput() {
        isCurrentCredentialInputVerified = false
        app.invalidateCredentialInput()
    }

    private func handleEnvironmentChange(_ newValue: TradeEnvironment) {
        focusedField = nil
        keyID = ""
        secretKey = ""
        isCurrentCredentialInputVerified = false
        Task {
            await app.updateEnvironment(newValue)
        }
    }

    private func connectedToastMessage(environment: TradeEnvironment) -> String {
        app.connectedAccountToastMessage(for: environment, locale: locale)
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

    private func performUnlink(_ identity: VicuLinkedIdentity) async {
        do {
            try await app.unlinkOAuthIdentity(identity)
        } catch where error.isRequestCancellation {
            return
        } catch {
            toastCenter.showError(error, locale: locale)
        }
    }

    private func performLogout() async {
        activeSessionAction = .logout
        defer { activeSessionAction = nil }
        await app.logoutVicuSession()
    }

    private func performDeleteAccount() async {
        activeSessionAction = .deleteAccount
        defer { activeSessionAction = nil }
        do {
            try await app.deleteVicuAccount()
        } catch where error.isRequestCancellation {
            return
        } catch {
            toastCenter.showError(error, locale: locale)
        }
    }

    // MARK: - Settings Credential Sections

    private var savedCredentialsSection: some View {
        Section {
            SavedCredentialRow(
                environmentTitle: app.environment.titleText(locale: locale),
                maskedKeyID: app.directMaskedCredentialKeyID
            )

            Button {
                testSavedConnection()
            } label: {
                if app.credentialsStatus.isTesting {
                    HStack {
                        ProgressView()
                            .controlSize(.small)
                        Text(L10n.Alpaca.testingConnection)
                    }
                } else {
                    Label(L10n.Alpaca.testSavedConnection, systemImage: AppIcon.Alpaca.testConnection)
                }
            }
            .disabled(app.credentialsStatus.isTesting)
            .accessibilityHint(L10n.Alpaca.testConnectionHint)

            Button(role: .destructive) {
                isRemoveCredentialsConfirmationPresented = true
            } label: {
                Label(L10n.Alpaca.removeCredentials, systemImage: AppIcon.Alpaca.removeCredentials)
            }
            .disabled(app.credentialsStatus.isTesting)
            .accessibilityHint(L10n.Alpaca.removeCredentialsHint)
            .alert(
                L10n.Alpaca.removeCredentialsConfirmTitle,
                isPresented: $isRemoveCredentialsConfirmationPresented
            ) {
                Button(L10n.Alpaca.removeCredentials, role: .destructive) {
                    removeCredentials()
                }
                Button(L10n.Common.cancel, role: .cancel) {}
            } message: {
                Text(L10n.Alpaca.removeCredentialsConfirmMessage)
            }
        } header: {
            Text(L10n.Alpaca.savedCredentials)
        } footer: {
            Text(L10n.Alpaca.savedCredentialsFooter)
        }
    }

    private var credentialInputSection: some View {
        Section {
            TextField(L10n.Alpaca.apiKeyID, text: $keyID)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(.username)
                .focused($focusedField, equals: .keyID)
                .submitLabel(.next)
                .onSubmit {
                    focusedField = .secretKey
                }
                .disabled(app.credentialsStatus.isTesting)
                .onChange(of: keyID) { _, _ in
                    invalidateCurrentCredentialInput()
                }

            SecureField(L10n.Alpaca.apiSecretKey, text: $secretKey)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(.password)
                .focused($focusedField, equals: .secretKey)
                .submitLabel(.done)
                .onSubmit {
                    testConnection()
                }
                .disabled(app.credentialsStatus.isTesting)
                .onChange(of: secretKey) { _, _ in
                    invalidateCurrentCredentialInput()
                }

            Button {
                testConnection()
            } label: {
                if app.credentialsStatus.isTesting {
                    HStack {
                        ProgressView()
                            .controlSize(.small)
                        Text(L10n.Alpaca.testingConnection)
                    }
                } else {
                    Label(L10n.Alpaca.testConnection, systemImage: AppIcon.Alpaca.testConnection)
                }
            }
            .disabled(!canTestConnection)
            .accessibilityHint(L10n.Alpaca.testConnectionHint)

            Button {
                saveCredentials()
            } label: {
                Label(L10n.Alpaca.saveToKeychain, systemImage: AppIcon.Alpaca.credential)
            }
            .disabled(!canSaveCredentials)
            .accessibilityHint(L10n.Alpaca.saveToKeychainHint)
        } header: {
            Text(L10n.Alpaca.apiKey)
        } footer: {
            Text(isCurrentCredentialInputVerified ? L10n.Alpaca.apiKeyVerifiedFooter : L10n.Alpaca.apiKeyFooter)
        }
    }
}

private struct AccountEnvironmentRow: View {
    let environment: TradeEnvironment
    let isActive: Bool
    let isTesting: Bool
    let connectionSummary: String?
    let locale: Locale
    let action: () -> Void

    private var systemImage: String {
        environment == .live ? "building.columns.fill" : "flask.fill"
    }

    private var subtitleText: String {
        if let connectionSummary {
            let status = isActive
                ? L10n.Alpaca.accountStatusActive(locale: locale)
                : L10n.Alpaca.accountStatusSaved(locale: locale)
            return "\(status) · \(connectionSummary)"
        }
        return L10n.Alpaca.accountStatusNotConfigured(locale: locale)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                AppSettingsCompactBadge(
                    systemImage: systemImage,
                    color: .secondary
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(environment.title)
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(.primary)

                    Text(subtitleText)
                        .font(AppTypography.detail.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 10)

                if isTesting {
                    ProgressView()
                        .controlSize(.small)
                } else if isActive {
                    Image(systemName: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                } else if connectionSummary == nil {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
    }
}

private enum ConnectSheetMethod: String, CaseIterable, Identifiable {
    case oauth
    case apiKey

    var id: String { rawValue }
}

private struct AlpacaConnectEnvironmentSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    let targetEnvironment: TradeEnvironment
    let onConnected: () -> Void

    @State private var method: ConnectSheetMethod = .oauth
    @State private var keyID = ""
    @State private var secretKey = ""
    @State private var isSecretVisible = false
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var isAuthorizationDisclosurePresented = false
    @State private var showDashboardRetryHint = false
    @FocusState private var focusedField: CredentialField?

    private var canConnectAPIKey: Bool {
        !keyID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !secretKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !isSubmitting &&
        !app.isOAuthAuthorizing
    }

    private var isSheetBusy: Bool {
        isSubmitting || app.isOAuthAuthorizing
    }

    var body: some View {
        AppActionSheetContainer(
            title: targetEnvironment == .paper ? L10n.Alpaca.connectPaperAction : L10n.Alpaca.connectAction,
            isSubmitting: isSheetBusy,
            minHeight: 350,
            maxHeight: 540,
            fallbackHeight: 400,
            allowsLargeDetent: true
        ) {
            VStack(spacing: 16) {
                Picker(L10n.VicuOAuth.connectSheetModePickerLabel, selection: $method) {
                    Text(L10n.VicuOAuth.connectSheetModeOAuth).tag(ConnectSheetMethod.oauth)
                    Text(L10n.VicuOAuth.connectSheetModeAPIKey).tag(ConnectSheetMethod.apiKey)
                }
                .pickerStyle(.segmented)
                .disabled(isSheetBusy)

                if method == .oauth {
                    AppSheetInfoCard(items: [
                        AppSheetInfoItem(
                            title: L10n.Alpaca.environment,
                            value: targetEnvironment.titleText(locale: locale),
                            tint: targetEnvironment == .live ? AppTheme.ColorToken.brandText : .secondary,
                            showsStatusDot: true
                        ),
                        AppSheetInfoItem(
                            title: L10n.VicuOAuth.connectSheetAuthMethodLabel,
                            value: "Alpaca OAuth 2.0"
                        ),
                        AppSheetInfoItem(
                            title: L10n.VicuOAuth.connectSheetSecurityLabel,
                            value: L10n.VicuOAuth.connectSheetSecurityValue(locale: locale)
                        )
                    ])
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            Image(systemName: AppIcon.Settings.apiKey)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 24)

                            TextField(L10n.Alpaca.apiKeyID, text: $keyID)
                                .font(AppTypography.rowTitle)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .textContentType(.username)
                                .focused($focusedField, equals: .keyID)
                                .submitLabel(.next)
                                .onSubmit { focusedField = .secretKey }
                                .disabled(isSheetBusy)
                        }

                        AppSheetDivider()

                        HStack(spacing: 12) {
                            Image(systemName: AppIcon.Alpaca.credential)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 24)

                            Group {
                                if isSecretVisible {
                                    TextField(L10n.Alpaca.apiSecretKey, text: $secretKey)
                                } else {
                                    SecureField(L10n.Alpaca.apiSecretKey, text: $secretKey)
                                }
                            }
                            .font(AppTypography.rowTitle)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textContentType(.password)
                            .focused($focusedField, equals: .secretKey)
                            .submitLabel(.go)
                            .onSubmit {
                                Task { await submitAPIKey() }
                            }
                            .disabled(isSheetBusy)

                            Button {
                                isSecretVisible.toggle()
                            } label: {
                                Image(systemName: isSecretVisible ? "eye.slash" : "eye")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(L10n.Alpaca.toggleSecretVisibility)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .background(
                        AppTheme.ColorToken.groupedSurface,
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                    )
                    .overlay {
                        if focusedField != nil {
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(AppTheme.ColorToken.brand, lineWidth: 1.5)
                        }
                    }
                }

                if let errorMessage {
                    AppSheetWarningBanner(message: errorMessage, tint: AppTheme.ColorToken.negative)
                }

                if method == .oauth {
                    if showDashboardRetryHint && errorMessage == nil {
                        Text(L10n.VicuOAuth.dashboardRetryHint)
                            .font(AppTypography.caption)
                            .foregroundStyle(.secondary)
                            .lineSpacing(AppTypography.secondaryLineSpacing)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 2)
                    }

                    AppSheetActionButton(
                        title: L10n.VicuOAuth.connectSheetContinueOAuthAction,
                        submittingTitle: L10n.string("vicu_oauth.onboarding.authorizing", locale: locale),
                        tint: AppTheme.ColorToken.actionPrimary,
                        isEnabled: !isSheetBusy,
                        isSubmitting: app.isOAuthAuthorizing
                    ) {
                        focusedField = nil
                        isAuthorizationDisclosurePresented = true
                    }
                    .padding(.top, 2)
                } else {
                    AppSheetActionButton(
                        title: L10n.VicuOAuth.connectSheetVerifyConnectAction,
                        submittingTitle: L10n.string("alpaca.testing_connection", locale: locale),
                        tint: AppTheme.ColorToken.actionPrimary,
                        isEnabled: canConnectAPIKey,
                        isSubmitting: isSubmitting
                    ) {
                        await submitAPIKey()
                    }
                    .padding(.top, 2)

                    Text(L10n.Alpaca.onboardingKeychainNote)
                        .font(AppTypography.caption)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
            }
            .animation(.easeInOut(duration: 0.16), value: method)
            .animation(.easeOut(duration: 0.15), value: showDashboardRetryHint)
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(L10n.Trade.optionDone(locale: locale)) {
                    focusedField = nil
                }
            }
        }
        .sensoryFeedback(.selection, trigger: method)
        .sheet(isPresented: $isAuthorizationDisclosurePresented) {
            AlpacaAuthorizationDisclosureSheet(
                onDeny: {},
                onAllow: {
                    Task {
                        await submitOAuth()
                    }
                }
            )
        }
        .onChange(of: method) { _, nextMethod in
            errorMessage = nil
            showDashboardRetryHint = false
            if nextMethod == .apiKey {
                focusedField = .keyID
            } else {
                focusedField = nil
            }
        }
    }

    private func submitOAuth() async {
        guard !isSheetBusy else { return }
        focusedField = nil
        errorMessage = nil
        showDashboardRetryHint = false
        let result = await app.signInWithAlpacaOAuth(environment: targetEnvironment)
        switch result {
        case .success:
            onConnected()
            dismiss()
        case .failure(let message):
            errorMessage = message
        case .cancelled:
            withAnimation(.easeOut(duration: 0.15)) {
                showDashboardRetryHint = true
            }
        }
    }

    private func submitAPIKey() async {
        guard canConnectAPIKey else { return }
        focusedField = nil
        errorMessage = nil
        isSubmitting = true
        let result = await app.connectAndSwitchEnvironment(
            targetEnvironment,
            keyID: keyID,
            secretKey: secretKey
        )
        isSubmitting = false

        switch result {
        case .success:
            onConnected()
            dismiss()
        case .failure(let message):
            errorMessage = message
        case .cancelled:
            break
        }
    }
}

private enum CredentialField: Hashable {
    case keyID
    case secretKey
}

private struct SavedCredentialRow: View {
    let environmentTitle: String
    let maskedKeyID: String?

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.Alpaca.savedInKeychain)
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(.primary)

                HStack(spacing: 6) {
                    Text(environmentTitle)
                    if let maskedKeyID {
                        Text(maskedKeyID)
                            .monospaced()
                    }
                }
                .font(AppTypography.detail)
                .foregroundStyle(.secondary)

                Text(L10n.Alpaca.secretSavedDescription)
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: AppIcon.Alpaca.credential)
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppTheme.ColorToken.icon)
                .frame(width: 30)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

private struct ConnectionStatusRow: View {
    @Environment(\.locale) private var locale

    let status: CredentialsStatus

    private var systemImage: String {
        switch status {
        case .connected, .verified:
            AppIcon.Alpaca.connected
        case .failed:
            AppIcon.Alpaca.failed
        case .untested:
            AppIcon.Alpaca.credentialMissing
        case .testing:
            AppIcon.Alpaca.testing
        case .missing:
            AppIcon.Alpaca.missing
        }
    }

    private var tint: Color {
        switch status {
        case .connected, .verified:
            AppTheme.ColorToken.positive
        case .failed:
            AppTheme.ColorToken.negative
        case .testing:
            Color.secondary
        case .missing, .untested:
            AppTheme.ColorToken.warning
        }
    }

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(status.title(locale: locale))
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(tint)
                Text(status.detail(locale: locale))
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            if status.isTesting {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 30)
            } else {
                Image(systemName: systemImage)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

private struct ConnectionDiagnosticsView: View {
    let diagnostics: ConnectionDiagnostics

    private var resultTint: Color {
        diagnostics.succeeded ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }

    var body: some View {
        ConnectionDiagnosticRow(L10n.Alpaca.endpoint) {
            Text(diagnostics.endpoint)
                .font(.footnote.monospaced())
                .lineLimit(2)
                .minimumScaleFactor(0.86)
        }

        ConnectionDiagnosticRow(L10n.Alpaca.result) {
            Text(diagnostics.succeeded ? L10n.Alpaca.success : L10n.Alpaca.failed)
                .font(AppTypography.rowMeta)
                .foregroundStyle(resultTint)
        }

        ConnectionDiagnosticRow(L10n.Alpaca.latency) {
            Text(AppFormatter.latency(milliseconds: diagnostics.latencyMilliseconds))
                .font(AppTypography.rowMeta)
        }

        ConnectionDiagnosticRow(L10n.Alpaca.httpStatus) {
            Text(AppFormatter.httpStatus(diagnostics.httpStatusCode))
                .font(AppTypography.rowMeta)
        }

        ConnectionDiagnosticRow(L10n.Alpaca.checkedAt) {
            Text(AppFormatter.time(diagnostics.checkedAt))
                .font(AppTypography.rowMeta)
        }
    }
}

private struct ConnectionDiagnosticRow<Value: View>: View {
    let title: LocalizedStringKey
    private let value: Value

    init(_ title: LocalizedStringKey, @ViewBuilder value: () -> Value) {
        self.title = title
        self.value = value()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .font(AppTypography.rowMeta)
                .foregroundStyle(.secondary)

            Spacer(minLength: 12)

            value
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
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

                        Text(verbatim: "·")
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
        AlpacaView()
            .environment(AppModel())
            .environment(AppToastCenter())
    }
}
