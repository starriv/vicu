import SwiftUI

struct AlpacaView: View {
    var body: some View {
        BasicLayout(L10n.Alpaca.title, titleDisplayMode: .inline, style: .form) {
            AlpacaCredentialConfigurationView(mode: .settings)
        }
        .scrollDismissesKeyboard(.interactively)
        .tint(.primary)
    }
}

struct AlpacaCredentialOnboardingView: View {
    var body: some View {
        AlpacaCredentialConfigurationView(mode: .onboarding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .tint(.primary)
    }
}

private struct OnboardingHeader: View {
    let environment: TradeEnvironment

    var body: some View {
        VStack(alignment: .center, spacing: 18) {
            AppAccountAvatar(size: 74, iconSize: 60)
                .modifier(OnboardingAvatarRingModifier())

            VStack(alignment: .center, spacing: 8) {
                Text(L10n.Alpaca.onboardingTitle)
                    .font(AppTypography.pageTitle)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Text(environment == .paper ? L10n.Alpaca.onboardingPaperDescription : L10n.Alpaca.onboardingDescription)
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
                    .lineSpacing(AppTypography.secondaryLineSpacing)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

private struct OnboardingAvatarRingModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .overlay {
                Circle()
                    .strokeBorder(Color(.separator).opacity(0.22), lineWidth: 0.75)
            }
    }
}

private enum AlpacaCredentialConfigurationMode {
    case settings
    case onboarding
}

private struct AlpacaCredentialConfigurationView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale
    @State private var keyID = ""
    @State private var secretKey = ""
    @State private var isSecretVisible = false
    @State private var isCurrentCredentialInputVerified = false
    @State private var isRemoveCredentialsConfirmationPresented = false
    @State private var isConnecting = false
    @State private var pendingSwitchEnvironment: TradeEnvironment?
    @State private var pendingConnectEnvironment: TradeEnvironment?
    /// Masked key IDs per environment, read from Keychain off the render path.
    @State private var storedMaskedKeyIDs: [TradeEnvironment: String] = [:]
    @FocusState private var focusedField: CredentialField?

    let mode: AlpacaCredentialConfigurationMode

    private var hasCredentialInput: Bool {
        !keyID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !secretKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canTestConnection: Bool {
        hasCredentialInput && !app.credentialsStatus.isTesting
    }

    private var canSaveCredentials: Bool {
        hasCredentialInput &&
        isCurrentCredentialInputVerified &&
        !app.credentialsStatus.isTesting
    }

    private var canConnectCredentials: Bool {
        hasCredentialInput &&
        !app.credentialsStatus.isTesting &&
        !isConnecting
    }

    private var isConnectInProgress: Bool {
        app.credentialsStatus.isTesting || isConnecting
    }

    var body: some View {
        if mode == .onboarding {
            loginContent()
        } else {
            settingsContent()
        }
    }

    @ViewBuilder
    private func settingsContent() -> some View {
        Section {
            ForEach(TradeEnvironment.allCases) { target in
                AccountEnvironmentRow(
                    environment: target,
                    isActive: app.environment == target,
                    isTesting: app.environment == target && app.credentialsStatus.isTesting,
                    maskedKeyID: storedMaskedKeyIDs[target],
                    locale: locale
                ) {
                    selectEnvironmentRow(target)
                }
                .disabled(app.credentialsStatus.isTesting || isConnecting)
            }
        } header: {
            Text(L10n.Alpaca.accountsSection)
        } footer: {
            Text(L10n.Alpaca.accountsFooter)
        }
        .task {
            refreshStoredMaskedKeyIDs()
        }
        .onChange(of: app.maskedCredentialKeyID) { _, _ in
            refreshStoredMaskedKeyIDs()
        }
        .onChange(of: app.environment) { _, _ in
            refreshStoredMaskedKeyIDs()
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
                toastCenter.show(connectedToastMessage(environment: target))
            }
        }

        Section {
            ConnectionStatusRow(
                status: app.credentialsStatus
            )
        } header: {
            Text(L10n.Alpaca.connection)
        }

        if let diagnostics = app.connectionDiagnostics {
            Section {
                ConnectionDiagnosticsView(diagnostics: diagnostics)
            } header: {
                Text(L10n.Alpaca.networkDiagnostics)
            }
        }

        if app.hasCredentials {
            savedCredentialsSection
        } else {
            credentialInputSection
        }
    }

    private func refreshStoredMaskedKeyIDs() {
        var ids: [TradeEnvironment: String] = [:]
        for target in TradeEnvironment.allCases {
            ids[target] = app.storedMaskedKeyID(for: target)
        }
        if ids != storedMaskedKeyIDs {
            storedMaskedKeyIDs = ids
        }
    }

    private func selectEnvironmentRow(_ target: TradeEnvironment) {
        guard target != app.environment else {
            return
        }

        if storedMaskedKeyIDs[target] != nil {
            pendingSwitchEnvironment = target
        } else {
            pendingConnectEnvironment = target
        }
    }

    private func loginContent() -> some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 26) {
                        OnboardingHeader(environment: app.environment)
                            .padding(.top, 40)

                        VStack(alignment: .leading, spacing: 14) {
                            loginTextField(
                                title: L10n.Alpaca.apiKeyID,
                                systemImage: AppIcon.Settings.apiKey,
                                text: $keyID,
                                field: .keyID
                            )

                            Divider()
                                .padding(.leading, 40)

                            loginSecretField()
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 16)
                        .background(
                            AppTheme.ColorToken.groupedSurface,
                            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(Color(.separator).opacity(0.12), lineWidth: 1)
                        }

                        VStack(spacing: 12) {
                            Button {
                                connectCredentials()
                            } label: {
                                HStack(spacing: 10) {
                                    if isConnectInProgress {
                                        RotatingConnectionIndicator()
                                    }

                                    Text(connectButtonTitle)
                                        .font(.headline.weight(.semibold))
                                }
                                .foregroundStyle(connectButtonForeground)
                                .padding(.horizontal, 22)
                                .frame(maxWidth: .infinity)
                                .frame(height: 52)
                                .background(connectButtonBackground, in: Capsule())
                                .contentShape(Capsule())
                            }
                            .buttonStyle(AppSheetPressButtonStyle())
                            .disabled(!canConnectCredentials)
                            .animation(.snappy, value: isConnectInProgress)
                            .animation(.snappy, value: hasCredentialInput)
                            .accessibilityHint(L10n.Alpaca.saveToKeychainHint)

                            HStack(spacing: 5) {
                                Image(systemName: "lock.shield")
                                    .font(.caption2)
                                Text(L10n.Alpaca.onboardingKeychainNote)
                                    .font(AppTypography.caption)
                            }
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity)
                        }
                    }

                    Spacer(minLength: 36)

                    HStack(spacing: 10) {
                        Link(
                            L10n.Settings.privacyPolicy,
                            destination: URL(string: "https://gist.github.com/starriv/a9184e0b2752f7a3c73204d5229fde1b")!
                        )
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .accessibilityIdentifier("onboarding.privacyPolicy")

                        Text("·")
                            .font(AppTypography.caption)
                            .foregroundStyle(.quaternary)
                            .accessibilityHidden(true)

                        Button {
                            let target: TradeEnvironment = app.environment == .live ? .paper : .live
                            withAnimation(.snappy(duration: 0.24)) {
                                handleEnvironmentChange(target)
                            }
                        } label: {
                            Text(app.environment == .live ? L10n.Alpaca.switchToPaper : L10n.Alpaca.switchToLive)
                                .font(AppTypography.caption)
                                .foregroundStyle(.secondary)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isConnectInProgress)
                        .accessibilityIdentifier("onboarding.switchEnvironment")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 12)
                }
                .frame(maxWidth: 430)
                .frame(maxWidth: .infinity, minHeight: max(0, proxy.size.height - 16))
                .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                .animation(.snappy(duration: 0.24), value: app.environment)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
            .scrollContentBackground(.hidden)
        }
    }

    private var connectButtonTitle: LocalizedStringKey {
        if isConnectInProgress {
            return L10n.Alpaca.testingConnection
        }

        return app.environment == .paper ? L10n.Alpaca.connectPaperAction : L10n.Alpaca.connectAction
    }

    private var connectButtonForeground: Color {
        if canConnectCredentials || isConnectInProgress {
            return AppTheme.ColorToken.actionPrimaryForeground
        }

        return Color(.tertiaryLabel)
    }

    private var connectButtonBackground: Color {
        if canConnectCredentials || isConnectInProgress {
            return AppTheme.ColorToken.actionPrimary
        }

        return Color(.tertiarySystemFill)
    }

    private func loginTextField(
        title: LocalizedStringKey,
        systemImage: String,
        text: Binding<String>,
        field: CredentialField
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(AppTheme.ColorToken.icon)
                .frame(width: 28)

            TextField(title, text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(.username)
                .focused($focusedField, equals: field)
                .submitLabel(.next)
                .onSubmit {
                    focusedField = .secretKey
                }
                .disabled(app.credentialsStatus.isTesting || isConnecting)
                .onChange(of: keyID) { _, _ in
                    invalidateCurrentCredentialInput()
                }
        }
        .frame(minHeight: 38)
    }

    private func loginSecretField() -> some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.fill")
                .font(.body.weight(.semibold))
                .foregroundStyle(AppTheme.ColorToken.icon)
                .frame(width: 28)

            Group {
                if isSecretVisible {
                    TextField(L10n.Alpaca.apiSecretKey, text: $secretKey)
                } else {
                    SecureField(L10n.Alpaca.apiSecretKey, text: $secretKey)
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .textContentType(.password)
            .focused($focusedField, equals: .secretKey)
            .submitLabel(.go)
            .onSubmit {
                connectCredentials()
            }
            .disabled(app.credentialsStatus.isTesting || isConnecting)
            .onChange(of: secretKey) { _, _ in
                invalidateCurrentCredentialInput()
            }

            if !secretKey.isEmpty {
                Button {
                    isSecretVisible.toggle()
                } label: {
                    Image(systemName: isSecretVisible ? "eye.slash" : "eye")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(app.credentialsStatus.isTesting || isConnecting)
                .accessibilityLabel(L10n.Alpaca.toggleSecretVisibility)
            }
        }
        .frame(minHeight: 38)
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

    private func connectCredentials() {
        guard canConnectCredentials else {
            return
        }

        focusedField = nil
        isConnecting = true
        Task {
            defer { isConnecting = false }

            switch await app.connectAndSaveCredentials(keyID: keyID, secretKey: secretKey) {
            case .success(let environment):
                keyID = ""
                secretKey = ""
                isSecretVisible = false
                isCurrentCredentialInputVerified = false
                toastCenter.show(connectedToastMessage(environment: environment))
            case .failure(let message):
                toastCenter.showErrorMessage(message)
            case .cancelled:
                break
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
        isSecretVisible = false
        isCurrentCredentialInputVerified = false
        isConnecting = false
        Task {
            await app.updateEnvironment(newValue)
        }
    }

    private func connectedToastMessage(environment: TradeEnvironment) -> String {
        L10n.Credentials.connected(to: environment.titleText(locale: locale), locale: locale)
    }

    private var savedCredentialsSection: some View {
        Section {
            SavedCredentialRow(
                environmentTitle: app.environment.titleText(locale: locale),
                maskedKeyID: app.maskedCredentialKeyID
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
            Text(mode == .onboarding ? L10n.Alpaca.onboardingSavedFooter : L10n.Alpaca.savedCredentialsFooter)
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
    let maskedKeyID: String?
    let locale: Locale
    let action: () -> Void

    private var systemImage: String {
        environment == .live ? "building.columns.fill" : "flask.fill"
    }

    private var badgeColor: Color {
        .secondary
    }

    private var subtitleText: String {
        if let maskedKeyID {
            let status = isActive
                ? L10n.Alpaca.accountStatusActive(locale: locale)
                : L10n.Alpaca.accountStatusSaved(locale: locale)
            return "\(status) · \(maskedKeyID)"
        }
        return L10n.Alpaca.accountStatusNotConfigured(locale: locale)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                AppSettingsCompactBadge(
                    systemImage: systemImage,
                    color: badgeColor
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
                } else if maskedKeyID == nil {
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

private struct AlpacaConnectEnvironmentSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    let targetEnvironment: TradeEnvironment
    let onConnected: () -> Void

    @State private var keyID = ""
    @State private var secretKey = ""
    @State private var isSecretVisible = false
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @FocusState private var focusedField: CredentialField?

    private var canConnect: Bool {
        !keyID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !secretKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !isSubmitting
    }

    var body: some View {
        AppActionSheetContainer(
            title: targetEnvironment == .paper ? L10n.Alpaca.connectPaperAction : L10n.Alpaca.connectAction,
            isSubmitting: isSubmitting,
            minHeight: 380,
            maxHeight: 540,
            fallbackHeight: 420,
            allowsLargeDetent: true
        ) {
            VStack(spacing: 16) {
                Text(targetEnvironment == .paper ? L10n.Alpaca.onboardingPaperDescription : L10n.Alpaca.onboardingDescription)
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)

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
                            .disabled(isSubmitting)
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
                            Task { await submit() }
                        }
                        .disabled(isSubmitting)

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
                .appSheetCard()

                if let errorMessage {
                    AppSheetWarningBanner(message: errorMessage, tint: AppTheme.ColorToken.negative)
                }

                AppSheetActionButton(
                    title: targetEnvironment == .paper ? L10n.Alpaca.connectPaperAction : L10n.Alpaca.connectAction,
                    submittingTitle: L10n.string("alpaca.testing_connection", locale: locale),
                    tint: AppTheme.ColorToken.actionPrimary,
                    isEnabled: canConnect,
                    isSubmitting: isSubmitting
                ) {
                    await submit()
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
        .onAppear {
            focusedField = .keyID
        }
    }

    private func submit() async {
        guard canConnect else { return }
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

private struct RotatingConnectionIndicator: View {
    @State private var isRotating = false

    var body: some View {
        Image(systemName: "arrow.triangle.2.circlepath")
            .font(.headline.weight(.semibold))
            .rotationEffect(.degrees(isRotating ? 360 : 0))
            .animation(.linear(duration: 0.85).repeatForever(autoreverses: false), value: isRotating)
            .onAppear {
                isRotating = true
            }
            .onDisappear {
                isRotating = false
            }
    }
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
