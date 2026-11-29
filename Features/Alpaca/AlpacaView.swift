import SwiftUI

struct AlpacaView: View {
    var body: some View {
        BasicLayout(L10n.Alpaca.title, titleDisplayMode: .inline, style: .form) {
            AlpacaCredentialConfigurationView()
        }
        .scrollDismissesKeyboard(.interactively)
        .tint(.primary)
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
                                .foregroundStyle(AppTheme.ColorToken.actionPrimaryForeground)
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
                                .foregroundStyle(.primary)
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

    private var environmentBinding: Binding<TradeEnvironment> {
        Binding(
            get: { app.environment },
            set: { newEnv in
                guard newEnv != app.environment, !app.isOAuthAuthorizing else { return }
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

                Button {
                    isAuthorizationDisclosurePresented = true
                } label: {
                    HStack(spacing: 10) {
                        if app.isOAuthAuthorizing {
                            ProgressView()
                                .controlSize(.small)
                                .tint(AppTheme.ColorToken.actionPrimaryForeground)
                        }

                        Text(app.isOAuthAuthorizing ? L10n.VicuOAuth.authorizingAction : L10n.Alpaca.oauthContinue)
                            .font(.headline.weight(.semibold))
                    }
                    .foregroundStyle(AppTheme.ColorToken.actionPrimaryForeground)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(AppTheme.ColorToken.actionPrimary, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(AppSheetPressButtonStyle())
                .disabled(app.isOAuthAuthorizing)
            }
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
        Task {
            switch await app.signInWithAlpacaOAuth(environment: app.environment) {
            case .success(let environment):
                oauthSuccessTrigger += 1
                toastCenter.show(
                    L10n.Credentials.connected(to: environment.titleText(locale: locale), locale: locale)
                )
            case .failure(let message):
                toastCenter.showErrorMessage(message)
            case .cancelled:
                break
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
                        HStack(spacing: 10) {
                            if isBusy {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(AppTheme.ColorToken.actionPrimaryForeground)
                            }

                            Text(isBusy ? L10n.Alpaca.testingConnection : L10n.Alpaca.connectSubmit)
                                .font(.headline.weight(.semibold))
                        }
                        .foregroundStyle(
                            canConnect || isBusy
                                ? AppTheme.ColorToken.actionPrimaryForeground
                                : Color(.tertiaryLabel)
                        )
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
                    L10n.Credentials.connected(to: environment.titleText(locale: locale), locale: locale)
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

    @State private var keyID = ""
    @State private var secretKey = ""
    @State private var isCurrentCredentialInputVerified = false
    @State private var isRemoveCredentialsConfirmationPresented = false
    @State private var pendingSwitchEnvironment: TradeEnvironment?
    @State private var pendingConnectEnvironment: TradeEnvironment?
    @State private var isAuthorizationDisclosurePresented = false
    @State private var environmentSummaries: [TradeEnvironment: String] = [:]
    @FocusState private var focusedField: CredentialField?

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
        app.credentialsStatus.isTesting || app.isOAuthAuthorizing
    }

    var body: some View {
        settingsContent()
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
        .task {
            refreshEnvironmentSummaries()
        }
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
        .alert(
            pendingSwitchEnvironment.map {
                L10n.Alpaca.switchConfirmTitle($0.titleText(locale: locale), locale: locale)
            } ?? "",
            isPresented: Binding(
                get: { pendingSwitchEnvironment != nil },
                set: { isPresented in
                    if !isPresented {
                        pendingSwitchEnvironment = nil
                    }
                }
            ),
            presenting: pendingSwitchEnvironment
        ) { target in
            Button(L10n.Alpaca.switchConfirmAction(locale: locale)) {
                pendingSwitchEnvironment = nil
                handleEnvironmentChange(target)
            }
            Button(L10n.Common.cancel, role: .cancel) {
                pendingSwitchEnvironment = nil
            }
        } message: { target in
            Text(L10n.Alpaca.switchConfirmMessage(target.titleText(locale: locale), locale: locale))
        }
        .sheet(item: $pendingConnectEnvironment) { target in
            AlpacaConnectEnvironmentSheet(targetEnvironment: target) {
                refreshEnvironmentSummaries()
                toastCenter.show(connectedToastMessage(environment: target))
            }
        }

        Section {
            ConnectionStatusRow(status: app.credentialsStatus)

            if app.vicuSession != nil {
                NavigationLink {
                    VicuOAuthSettingsView()
                } label: {
                    oauthSettingsEntryRow
                }
                .accessibilityIdentifier("alpaca.vicuOAuth")
            } else {
                Button {
                    if app.hasDirectCredentials {
                        app.presentOAuthUpgradeSheet(reason: .upgradeFromDirect)
                    } else {
                        isAuthorizationDisclosurePresented = true
                    }
                } label: {
                    HStack(spacing: 8) {
                        oauthSettingsEntryRow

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

        if let diagnostics = app.connectionDiagnostics {
            Section {
                ConnectionDiagnosticsView(diagnostics: diagnostics)
            } header: {
                Text(L10n.Alpaca.networkDiagnostics)
            }
        }

        if app.hasDirectCredentials {
            savedCredentialsSection
        } else if app.activeAccountContext?.isVicuManaged == true {
            managedConnectionActionsSection
        } else {
            credentialInputSection
        }
    }

    private var oauthSettingsEntryRow: some View {
        let status: (text: String, color: Color, dot: Color?) = if app.isCurrentAccountOAuthAuthorized {
            (
                L10n.VicuOAuth.statusAuthorized(locale: locale),
                AppTheme.ColorToken.positive,
                AppTheme.ColorToken.positive
            )
        } else if app.expiredOAuthIdentity != nil {
            (
                L10n.VicuOAuth.statusExpired(locale: locale),
                AppTheme.ColorToken.warning,
                AppTheme.ColorToken.warning
            )
        } else if app.mismatchedOAuthIdentity != nil {
            (
                L10n.VicuOAuth.statusAccountMismatch(locale: locale),
                AppTheme.ColorToken.warning,
                AppTheme.ColorToken.warning
            )
        } else {
            (
                L10n.VicuOAuth.statusUnauthorized(locale: locale),
                .secondary,
                nil
            )
        }

        return AppSettingsRow(
            title: L10n.VicuOAuth.settingsRowTitle,
            detail: status.text,
            detailColor: status.color,
            detailDotColor: status.dot,
            systemImage: AppIcon.Alpaca.oauth,
            badgeColor: AppTheme.ColorToken.brand
        )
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
            pendingSwitchEnvironment = target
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
        L10n.Credentials.connected(to: environment.titleText(locale: locale), locale: locale)
    }

    // MARK: - Settings Credential Sections

    private var managedConnectionActionsSection: some View {
        Section {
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
        }
    }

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

private struct OnboardingBenefitRow: View {
    let systemImage: String
    let title: LocalizedStringKey

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(AppTheme.ColorToken.brandText)
                .frame(width: 20)

            Text(title)
                .font(AppTypography.detail)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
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
            minHeight: 400,
            maxHeight: 620,
            fallbackHeight: 460,
            allowsLargeDetent: true
        ) {
            VStack(spacing: 16) {
                Picker(L10n.VicuOAuth.connectSheetModePickerLabel, selection: $method) {
                    Text(L10n.VicuOAuth.connectSheetModeOAuth).tag(ConnectSheetMethod.oauth)
                    Text(L10n.VicuOAuth.connectSheetModeAPIKey).tag(ConnectSheetMethod.apiKey)
                }
                .pickerStyle(.segmented)
                .disabled(isSheetBusy)
                .padding(.top, 4)

                Text(targetEnvironment == .paper ? L10n.Alpaca.onboardingPaperDescription : L10n.Alpaca.onboardingDescription)
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                if method == .oauth {
                    VStack(alignment: .leading, spacing: 10) {
                        OnboardingBenefitRow(
                            systemImage: "key.slash",
                            title: L10n.VicuOAuth.benefitNoSecrets
                        )
                        OnboardingBenefitRow(
                            systemImage: AppIcon.Intelligence.copilot,
                            title: L10n.VicuOAuth.benefitCloudFeatures
                        )
                        OnboardingBenefitRow(
                            systemImage: "lock.shield",
                            title: L10n.VicuOAuth.benefitHardwareSigned
                        )
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        AppTheme.ColorToken.groupedSurface,
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                    )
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
                    AppSheetActionButton(
                        title: targetEnvironment == .paper ? L10n.VicuOAuth.authorizePaperAction : L10n.VicuOAuth.authorizeLiveAction,
                        submittingTitle: L10n.string("vicu_oauth.onboarding.authorizing", locale: locale),
                        tint: AppTheme.ColorToken.actionPrimary,
                        isEnabled: !isSheetBusy,
                        isSubmitting: app.isOAuthAuthorizing
                    ) {
                        focusedField = nil
                        isAuthorizationDisclosurePresented = true
                    }
                    .padding(.top, 4)

                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.shield")
                            .font(.caption2)
                        Text(L10n.VicuOAuth.hardwareKeyNote)
                            .font(AppTypography.caption)
                    }
                    .foregroundStyle(.tertiary)
                    .padding(.bottom, 4)
                } else {
                    AppSheetActionButton(
                        title: targetEnvironment == .paper ? L10n.Alpaca.connectPaperAction : L10n.Alpaca.connectAction,
                        submittingTitle: L10n.string("alpaca.testing_connection", locale: locale),
                        tint: AppTheme.ColorToken.actionPrimary,
                        isEnabled: canConnectAPIKey,
                        isSubmitting: isSubmitting
                    ) {
                        await submitAPIKey()
                    }
                    .padding(.top, 4)

                    HStack(spacing: 5) {
                        Image(systemName: "lock.shield")
                            .font(.caption2)
                        Text(L10n.Alpaca.onboardingKeychainNote)
                            .font(AppTypography.caption)
                    }
                    .foregroundStyle(.tertiary)
                    .padding(.bottom, 4)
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
        let result = await app.signInWithAlpacaOAuth(environment: targetEnvironment)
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

#Preview {
    NavigationStack {
        AlpacaView()
            .environment(AppModel())
            .environment(AppToastCenter())
    }
}
