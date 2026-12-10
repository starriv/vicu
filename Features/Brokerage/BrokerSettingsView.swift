import SwiftUI

struct BrokerSettingsView: View {
    var body: some View {
        BrokerAccountSettingsView()
    }
}

struct BrokerOnboardingView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    @ScaledMetric(relativeTo: .title2) private var brandTitleSize: CGFloat = 22
    @ScaledMetric(relativeTo: .largeTitle) private var headlineSize: CGFloat = 40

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

    var body: some View {
        GeometryReader { proxy in
            let fullHeight = proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
            let unit = OnboardingHeroMark.unit(width: proxy.size.width, fullHeight: fullHeight)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: max(44, OnboardingHeroMark.visualBottom * unit - proxy.safeAreaInsets.top + 28))

                    VStack(alignment: .leading, spacing: 12) {
                        Text(L10n.BrokerSettings.onboardingTitle)
                            .font(.system(size: brandTitleSize, weight: .bold))
                            .tracking(-0.4)
                            .foregroundStyle(.primary)

                        Text(L10n.BrokerSettings.onboardingHeadline)
                            .font(.system(size: headlineSize, weight: .bold))
                            .tracking(-0.8)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)

                    if let expired = app.expiredOAuthIdentity {
                        VStack(alignment: .leading, spacing: 10) {
                            AppSheetWarningBanner(
                                message: L10n.BrokerSettings.onboardingExpiredBanner(
                                    expired.localizedDisplayLabel(locale: locale),
                                    locale: locale
                                ),
                                tint: AppTheme.ColorToken.warning
                            )

                            Button {
                                app.presentOAuthReconnectSheet(
                                    provider: expired.brokerProvider,
                                    targetEnvironment: expired.tradeEnvironment
                                )
                            } label: {
                                Text(L10n.VicuOAuth.reconnectAction)
                                    .font(AppTypography.rowTitle.weight(.semibold))
                                    .foregroundStyle(AppTheme.ColorToken.brandText)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(AppTheme.ColorToken.groupedSurface, in: Capsule())
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(AppSheetPressButtonStyle())
                            .accessibilityIdentifier("onboarding.reconnectButton")
                        }
                        .padding(.top, 20)
                    } else if let message = app.credentialMessage, !message.isEmpty {
                        AppSheetWarningBanner(
                            message: message,
                            tint: AppTheme.ColorToken.warning
                        )
                        .padding(.top, 20)
                    }

                    Button {
                        app.presentBrokerConnectSheet()
                    } label: {
                        Text(L10n.Broker.connectBrokerage)
                            .font(.headline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                            .foregroundStyle(AppTheme.ColorToken.actionPrimaryForeground)
                            .padding(.horizontal, 16)
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background(AppTheme.ColorToken.actionPrimary, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(AppSheetPressButtonStyle())
                    .disabled(app.isStartingGuestSession || app.isOAuthAuthorizing)
                    .accessibilityIdentifier("onboarding.connectBrokerageButton")
                    .padding(.top, 28)

                    Button {
                        Task { await app.startGuestSession() }
                    } label: {
                        ZStack {
                            Text(L10n.Guest.browseMarkets)
                                .font(.headline.weight(.semibold))
                                .lineLimit(2)
                                .minimumScaleFactor(0.82)
                                .multilineTextAlignment(.center)
                                .opacity(app.isStartingGuestSession ? 0 : 1)

                            if app.isStartingGuestSession {
                                ProgressView()
                                    .controlSize(.regular)
                            }
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Color(.secondarySystemFill), in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(AppSheetPressButtonStyle())
                    .disabled(app.isStartingGuestSession || app.isOAuthAuthorizing)
                    .accessibilityLabel(L10n.Guest.browseMarkets)
                    .accessibilityIdentifier("onboarding.browseMarketsButton")
                    .padding(.top, 12)

                    Text(onboardingLegalConsentText)
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                        .tint(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 8)
                        .padding(.top, 16)
                        .padding(.bottom, 12)
                        .accessibilityIdentifier("onboarding.legalConsent")
                }
                .frame(maxWidth: 420)
                .frame(maxWidth: .infinity, minHeight: max(0, proxy.size.height))
                .padding(.horizontal, 24)
                .background(alignment: .topLeading) {
                    OnboardingHeroMark(unit: unit)
                        .offset(y: -proxy.safeAreaInsets.top)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .tint(.primary)
        .inAppWebSheet()
    }
}

private struct OnboardingHeroMark: View {
    static let visualBottom: CGFloat = 489

    private static let designWidth: CGFloat = 390
    private static let topLeft = CGPoint(x: 86, y: 120)
    private static let bottom = CGPoint(x: 250, y: 420)
    private static let topRight = CGPoint(x: 414, y: 120)
    private static let lineWidth: CGFloat = 137.5

    static func unit(width: CGFloat, fullHeight: CGFloat) -> CGFloat {
        max(0.6, min(width / designWidth, (fullHeight - 330) / 500))
    }

    let unit: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dipProgress: CGFloat = 0
    @State private var rallyProgress: CGFloat = 0

    var body: some View {
        let size = CGSize(width: Self.designWidth * unit, height: Self.visualBottom * unit)
        let style = StrokeStyle(lineWidth: Self.lineWidth * unit, lineCap: .round)

        ZStack {
            bar(from: Self.topLeft, to: Self.bottom)
                .trim(from: 0, to: dipProgress)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color(red: 1.0, green: 0.271, blue: 0.227),
                            Color(red: 0.882, green: 0.114, blue: 0.282)
                        ],
                        startPoint: unitPoint(Self.topLeft),
                        endPoint: unitPoint(Self.bottom)
                    ),
                    style: style
                )

            rallyBar
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard dipProgress == 0 else { return }
            if reduceMotion {
                dipProgress = 1
                rallyProgress = 1
            } else {
                withAnimation(.timingCurve(0.4, 0, 0.2, 1, duration: 0.55).delay(0.1)) {
                    dipProgress = 1
                }
                withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.7).delay(0.6)) {
                    rallyProgress = 1
                }
            }
        }
    }

    private func bar(from start: CGPoint, to end: CGPoint) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: start.x * unit, y: start.y * unit))
        path.addLine(to: CGPoint(x: end.x * unit, y: end.y * unit))
        return path
    }

    @ViewBuilder
    private var rallyBar: some View {
        let shape = OnboardingMarkBar(
            start: scaled(Self.bottom),
            end: scaled(Self.topRight),
            lineWidth: Self.lineWidth * unit,
            progress: rallyProgress
        )
        if #available(iOS 26.0, *) {
            Color.clear
                .glassEffect(
                    .regular.tint(Color(red: 0.063, green: 0.725, blue: 0.506).opacity(0.78)),
                    in: shape
                )
        } else {
            shape.fill(
                LinearGradient(
                    colors: [
                        Color(red: 0.020, green: 0.588, blue: 0.412).opacity(0.92),
                        Color(red: 0.063, green: 0.725, blue: 0.506).opacity(0.90),
                        Color(red: 0.204, green: 0.827, blue: 0.600).opacity(0.92)
                    ],
                    startPoint: unitPoint(Self.bottom),
                    endPoint: unitPoint(Self.topRight)
                )
            )
        }
    }

    private func scaled(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * unit, y: point.y * unit)
    }

    private func unitPoint(_ point: CGPoint) -> UnitPoint {
        UnitPoint(x: point.x / Self.designWidth, y: point.y / Self.visualBottom)
    }
}

private struct OnboardingMarkBar: Shape {
    let start: CGPoint
    let end: CGPoint
    let lineWidth: CGFloat
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard progress > 0 else { return Path() }
        var line = Path()
        line.move(to: start)
        line.addLine(to: CGPoint(
            x: start.x + (end.x - start.x) * progress,
            y: start.y + (end.y - start.y) * progress
        ))
        return line.strokedPath(StrokeStyle(lineWidth: lineWidth, lineCap: .round))
    }
}

struct BrokerConnectSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    @State private var longbridgeNetworkNoticeConfirmed = false
    @State private var provider: BrokerProvider?
    @State private var selectedEnvironment: TradeEnvironment?
    @State private var errorMessage: String?
    @State private var showsRetryHint = false
    @State private var successTrigger = 0

    private var activeEnvironment: TradeEnvironment {
        selectedEnvironment ?? app.environment
    }

    private var environmentBinding: Binding<TradeEnvironment> {
        Binding(
            get: { activeEnvironment },
            set: { newEnv in
                guard newEnv != activeEnvironment, !app.isOAuthAuthorizing else { return }
                errorMessage = nil
                showsRetryHint = false
                selectedEnvironment = newEnv
            }
        )
    }

    private var providerBinding: Binding<BrokerProvider> {
        Binding(
            get: { provider ?? .alpaca },
            set: { newProvider in
                guard newProvider != provider else { return }
                errorMessage = nil
                showsRetryHint = false
                provider = newProvider
            }
        )
    }

    var body: some View {
        AppActionSheetContainer(
            title: provider == nil
                ? L10n.string("broker.choose_broker", locale: locale)
                : L10n.VicuOAuth.disclosureTitle(locale: locale),
            isSubmitting: app.isOAuthAuthorizing,
            minHeight: 220,
            maxHeight: 780,
            fallbackHeight: provider == nil ? 240 : 460,
            allowsLargeDetent: true
        ) {
            Group {
                if let provider {
                    authorizeStep(provider)
                        .transition(.opacity)
                } else {
                    chooseStep
                        .transition(.opacity)
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 16)
        }
        .sensoryFeedback(.selection, trigger: provider)
        .sensoryFeedback(.selection, trigger: activeEnvironment)
        .sensoryFeedback(.success, trigger: successTrigger)
        .onDisappear {
            guard app.pendingPaperAccountPrompt != nil,
                  app.brokerConnectPrompt == nil,
                  app.oauthReconnectPrompt == nil
            else {
                return
            }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                app.flushPendingPaperAccountPrompt()
            }
        }
    }

    private var chooseStep: some View {
        VStack(spacing: 0) {
            ForEach(Array(BrokerProvider.allCases.enumerated()), id: \.element) { index, broker in
                if index > 0 {
                    AppSheetDivider()
                        .padding(.leading, 18 + BrokerMark.size + 12)
                        .padding(.trailing, 18)
                }
                Button {
                    withAnimation(.easeOut(duration: 0.15)) {
                        provider = broker
                    }
                } label: {
                    HStack(spacing: 12) {
                        BrokerMark(provider: broker)

                        Text(L10n.Broker.name(broker, locale: locale))
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(.primary)

                        Spacer(minLength: 12)

                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 18)
                    .frame(minHeight: 60)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("onboarding.broker.\(broker.rawValue)")
            }
        }
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }

    private func authorizeStep(_ provider: BrokerProvider) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 0) {
                pickerRow(title: L10n.Broker.brokerLabel) {
                    Picker(L10n.Broker.brokerLabel, selection: providerBinding) {
                        ForEach(BrokerProvider.allCases) { broker in
                            Text(L10n.Broker.name(broker, locale: locale)).tag(broker)
                        }
                    }
                }

                if provider.authorizableEnvironments.count > 1 {
                    AppSheetDivider()
                        .padding(.horizontal, 18)

                    pickerRow(title: L10n.BrokerSettings.accountType) {
                        Picker(L10n.BrokerSettings.accountType, selection: environmentBinding) {
                            ForEach(provider.authorizableEnvironments) { env in
                                Text(env.title).tag(env)
                            }
                        }
                    }
                }
            }
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
            )

            Text(L10n.Broker.disclosureGrant(provider, locale: locale))
                .font(AppTypography.detail)
                .foregroundStyle(.secondary)
                .lineSpacing(AppTypography.secondaryLineSpacing)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)

            VStack(alignment: .leading, spacing: 0) {
                DisclosureScopeRow(systemImage: "doc.text", text: L10n.VicuOAuth.disclosureScopeRead)
                AppSheetDivider()
                DisclosureScopeRow(systemImage: "arrow.left.arrow.right", text: L10n.VicuOAuth.disclosureScopeTrade)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
            )

            if provider == .longbridge {
                LongbridgeNetworkNotice(isConfirmed: $longbridgeNetworkNoticeConfirmed, isDisabled: app.isOAuthAuthorizing)

                AppSheetWarningBanner(
                    message: L10n.Broker.longbridgeLiveAccountHint(locale: locale),
                    systemImage: "info.circle",
                    tint: .secondary
                )
            }

            if let errorMessage {
                AppSheetWarningBanner(message: errorMessage, tint: AppTheme.ColorToken.negative)
            } else if showsRetryHint, app.services.brokers.isEnabled(.oauthDashboardRetryHint, for: provider) {
                Text(L10n.VicuOAuth.dashboardRetryHint)
                    .font(AppTypography.caption)
                    .foregroundStyle(.secondary)
                    .lineSpacing(AppTypography.secondaryLineSpacing)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }

            Text(disclaimer(for: provider))
                .font(AppTypography.caption)
                .foregroundStyle(.tertiary)
                .tint(.secondary)
                .lineSpacing(AppTypography.secondaryLineSpacing)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)

            HStack(spacing: 12) {
                Button {
                    dismiss()
                } label: {
                    Text(L10n.VicuOAuth.disclosureDeny)
                        .font(.headline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 50)
                        .background(Color(.secondarySystemFill), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(AppSheetPressButtonStyle())
                .disabled(app.isOAuthAuthorizing)
                .accessibilityIdentifier("oauth.disclosure.deny")

                Button {
                    authorize(provider)
                } label: {
                    ZStack {
                        Text(L10n.VicuOAuth.disclosureAllow)
                            .font(.headline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                            .opacity(app.isOAuthAuthorizing ? 0 : 1)

                        if app.isOAuthAuthorizing {
                            ProgressView()
                                .controlSize(.regular)
                                .tint(AppTheme.ColorToken.actionPrimaryForeground)
                        }
                    }
                    .foregroundStyle(AppTheme.ColorToken.actionPrimaryForeground)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 50)
                    .background(AppTheme.ColorToken.actionPrimary, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(AppSheetPressButtonStyle())
                .disabled(app.isOAuthAuthorizing || (provider == .longbridge && !longbridgeNetworkNoticeConfirmed))
                .opacity(provider == .longbridge && !longbridgeNetworkNoticeConfirmed ? 0.4 : 1)
                .accessibilityLabel(
                    app.isOAuthAuthorizing ? Text(L10n.VicuOAuth.authorizingAction) : Text(L10n.VicuOAuth.disclosureAllow)
                )
                .accessibilityIdentifier("oauth.disclosure.allow")
            }
            .padding(.top, 4)
        }
    }

    private func pickerRow(title: LocalizedStringKey, @ViewBuilder picker: () -> some View) -> some View {
        HStack {
            Text(title)
                .font(AppTypography.rowTitle)
                .foregroundStyle(.primary)

            Spacer(minLength: 12)

            picker()
                .pickerStyle(.menu)
                .labelsHidden()
                .tint(.secondary)
                .disabled(app.isOAuthAuthorizing)
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 50)
    }

    private func disclaimer(for provider: BrokerProvider) -> AttributedString {
        let raw = L10n.Broker.disclosureDisclaimer(provider, locale: locale)
        guard var attributed = try? AttributedString(markdown: raw) else {
            return AttributedString(raw)
        }
        for run in attributed.runs where run.link != nil {
            attributed[run.range].underlineStyle = .single
        }
        return attributed
    }

    private func authorize(_ provider: BrokerProvider) {
        errorMessage = nil
        showsRetryHint = false
        Task {
            let targetEnv = provider.authorizableEnvironments.contains(activeEnvironment) ? activeEnvironment : .live
            let target = BrokerOAuthTarget(provider: provider, environment: targetEnv)
            switch await app.signInWithBrokerOAuth(target) {
            case .success(let environment):
                successTrigger += 1
                if !(provider == .longbridge && environment == .paper) {
                    toastCenter.show(app.connectedAccountToastMessage(for: environment, provider: provider, locale: locale))
                }
                dismiss()
            case .failure(let message):
                errorMessage = message
            case .cancelled:
                showsRetryHint = true
            }
        }
    }
}

private struct BrokerAccountSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale

    private enum ActiveAlert: String, Identifiable {
        case logout
        case deleteAccount

        var id: String { rawValue }
    }

    @State private var activeAlert: ActiveAlert?
    @State private var activeSessionAction: ActiveAlert?

    private var isAnyAuthBusy: Bool {
        app.credentialsStatus.isTesting || app.isOAuthAuthorizing || activeSessionAction != nil
    }

    var body: some View {
        let navigationTitle = app.activeBrokerDisplayName(locale: locale).map { LocalizedStringKey($0) }
            ?? L10n.Broker.brokerLabel

        BasicLayout(navigationTitle, titleDisplayMode: .inline, style: .form) {
            if let context = app.activeAccountContext {
                Section {
                    BrokerAccountHeader(
                        provider: context.brokerProvider,
                        environment: context.environment,
                        accountLabel: app.activeLinkedIdentity?.accountIDLabel ?? context.displayLabel,
                        locale: locale
                    )
                }

                accountSection(context)
            }

            logoutSection
            deleteAccountSection
        }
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
            await app.refreshVicuUserSessionSilently()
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
            case .logout:
                Button(L10n.VicuOAuth.logoutAction, role: .destructive) {
                    activeAlert = nil
                    Task { await performLogout() }
                }
            case .deleteAccount:
                Button(L10n.VicuOAuth.deleteCloudAccountConfirmButton, role: .destructive) {
                    activeAlert = nil
                    Task { await performDeleteAccount() }
                }
            }
            Button(L10n.Common.cancel, role: .cancel) {
                activeAlert = nil
            }
        } message: { alert in
            switch alert {
            case .logout:
                Text(L10n.VicuOAuth.logoutConfirmMessage)
            case .deleteAccount:
                Text(L10n.VicuOAuth.deleteCloudAccountConfirmMessage)
            }
        }
    }

    private func alertTitle(for alert: ActiveAlert) -> LocalizedStringKey {
        switch alert {
        case .logout:
            L10n.VicuOAuth.logoutConfirmTitle
        case .deleteAccount:
            L10n.VicuOAuth.deleteCloudAccountConfirmTitle
        }
    }

    private func accountSection(_ context: ActiveAccountContext) -> some View {
        Section {
            BrokerInfoRow(L10n.Broker.brokerLabel, systemImage: "building.columns") {
                Text(L10n.Broker.name(context.brokerProvider, locale: locale))
            }

            BrokerInfoRow(L10n.BrokerSettings.accountTypeRow, systemImage: "person.text.rectangle") {
                Text(context.environment.titleText(locale: locale))
            }

            if let authorizedAt = app.activeLinkedIdentity?.lastLoginAt {
                BrokerInfoRow(L10n.BrokerSettings.authorizedAt, systemImage: "checkmark.shield") {
                    Text(authorizedAt.formatted(.dateTime.year().month().day().locale(locale)))
                        .monospacedDigit()
                }
            }

            connectionRow

            if connectionNeedsRecheck {
                recheckButton
            }
        }
    }

    private var connectionRow: some View {
        NavigationLink {
            ConnectionDetailsView()
        } label: {
            BrokerInfoRow(L10n.BrokerSettings.connection, systemImage: "antenna.radiowaves.left.and.right") {
                ConnectionSummary(status: app.credentialsStatus, diagnostics: app.connectionDiagnostics)
            }
        }
        .accessibilityIdentifier("broker.connection")
    }

    private var connectionNeedsRecheck: Bool {
        if let diagnostics = app.connectionDiagnostics {
            return !diagnostics.succeeded
        }
        switch app.credentialsStatus {
        case .failed, .untested:
            return true
        case .missing, .testing, .connected:
            return false
        }
    }

    private var recheckButton: some View {
        Button {
            recheckConnection()
        } label: {
            Text(L10n.BrokerSettings.recheckConnection)
                .foregroundStyle(AppTheme.ColorToken.brandText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .disabled(isAnyAuthBusy)
    }

    private var logoutSection: some View {
        Section {
            Button {
                activeAlert = .logout
            } label: {
                HStack {
                    Text(L10n.VicuOAuth.logoutAction)
                        .foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    if activeSessionAction == .logout {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                .contentShape(Rectangle())
            }
            .disabled(isAnyAuthBusy)
        } footer: {
            Text(L10n.VicuOAuth.switchAccountFooter)
        }
    }

    private var deleteAccountSection: some View {
        Section {
            Button(role: .destructive) {
                activeAlert = .deleteAccount
            } label: {
                HStack {
                    Text(L10n.VicuOAuth.deleteCloudAccountAction)
                    Spacer(minLength: 8)
                    if activeSessionAction == .deleteAccount {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                .contentShape(Rectangle())
            }
            .disabled(isAnyAuthBusy)
        } footer: {
            Text(L10n.VicuOAuth.sessionFooter)
        }
    }

    private func recheckConnection() {
        Task {
            await app.testSavedConnection()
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
}

private struct BrokerAccountHeader: View {
    let provider: BrokerProvider
    let environment: TradeEnvironment
    let accountLabel: String
    let locale: Locale

    private var title: String {
        let brokerName = L10n.Broker.name(provider, locale: locale)
        guard provider.environments.count > 1 else { return brokerName }
        return "\(brokerName) \(environment.titleText(locale: locale))"
    }

    var body: some View {
        VStack(spacing: 6) {
            BrokerMark(provider: provider, size: 52)
                .padding(.bottom, 6)

            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)

            Text(L10n.BrokerSettings.accountIDFormat(accountLabel, locale: locale))
                .font(AppTypography.rowMeta.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

private struct ConnectionSummary: View {
    @Environment(\.locale) private var locale

    let status: CredentialsStatus
    let diagnostics: ConnectionDiagnostics?

    var body: some View {
        if let diagnostics {
            Group {
                if diagnostics.succeeded {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                            .font(.footnote.weight(.semibold))
                            .accessibilityHidden(true)
                        Text(verbatim: "\(L10n.BrokerSettings.connectionOKText(locale: locale)) · \(AppFormatter.latency(milliseconds: diagnostics.latencyMilliseconds))")
                            .monospacedDigit()
                    }
                    .foregroundStyle(.secondary)
                } else {
                    failedLabel
                }
            }
            .opacity(status.isTesting ? 0.4 : 1)
            .animation(.easeOut(duration: 0.15), value: status.isTesting)
        } else {
            switch status {
            case .testing:
                Text(L10n.BrokerSettings.connectionChecking)
                    .foregroundStyle(.secondary)
            case .failed:
                failedLabel
            case .missing, .untested, .connected:
                Text(L10n.BrokerSettings.connectionUnchecked)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var failedLabel: some View {
        HStack(spacing: 4) {
            Image(systemName: "xmark")
                .font(.footnote.weight(.semibold))
                .accessibilityHidden(true)
            Text(L10n.BrokerSettings.connectionFailed)
        }
        .foregroundStyle(AppTheme.ColorToken.negative)
    }
}

private struct ConnectionDetailsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let diagnostics = app.connectionDiagnostics
        let isTesting = app.credentialsStatus.isTesting

        BasicLayout(L10n.BrokerSettings.connectionDetails, titleDisplayMode: .inline, style: .form) {
            Section {
                BrokerInfoRow(L10n.BrokerSettings.result, systemImage: "checkmark.circle") {
                    resultText(diagnostics)
                        .opacity(isTesting ? 0.4 : 1)
                }
                BrokerInfoRow(L10n.BrokerSettings.latency, systemImage: "timer") {
                    Text(AppFormatter.latency(milliseconds: diagnostics?.latencyMilliseconds))
                        .monospacedDigit()
                        .opacity(isTesting ? 0.4 : 1)
                }
                BrokerInfoRow(L10n.BrokerSettings.httpStatus, systemImage: "number") {
                    Text(AppFormatter.httpStatus(diagnostics?.httpStatusCode))
                        .monospacedDigit()
                        .opacity(isTesting ? 0.4 : 1)
                }
                BrokerInfoRow(L10n.BrokerSettings.checkedAt, systemImage: "clock") {
                    Text(AppFormatter.time(diagnostics?.checkedAt))
                        .monospacedDigit()
                        .opacity(isTesting ? 0.4 : 1)
                }
            } footer: {
                if let message = diagnostics?.failureMessage, !message.isEmpty {
                    Text(message)
                }
            }
            .animation(.easeOut(duration: 0.15), value: isTesting)

            Section {
                Text(diagnostics?.endpoint ?? AppModel.connectionCheckEndpoint)
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            } header: {
                Text(L10n.BrokerSettings.endpoint)
            }

            Section {
                Button {
                    Task { await app.testSavedConnection() }
                } label: {
                    HStack {
                        Text(L10n.BrokerSettings.recheckConnection)
                            .foregroundStyle(AppTheme.ColorToken.brandText)
                        Spacer(minLength: 8)
                        ProgressView()
                            .controlSize(.small)
                            .opacity(isTesting ? 1 : 0)
                    }
                    .contentShape(Rectangle())
                }
                .disabled(isTesting || app.activeAccountContext == nil)
            }
        }
        .tint(.primary)
        .sensoryFeedback(.success, trigger: diagnostics?.checkedAt) { _, _ in
            diagnostics?.succeeded == true
        }
    }

    @ViewBuilder
    private func resultText(_ diagnostics: ConnectionDiagnostics?) -> some View {
        switch diagnostics?.succeeded {
        case true:
            Text(L10n.BrokerSettings.success)
        case false:
            Text(L10n.BrokerSettings.failed)
                .foregroundStyle(AppTheme.ColorToken.negative)
        case nil:
            Text(verbatim: AppFormatter.placeholder)
        }
    }
}

private struct BrokerInfoRow<Value: View>: View {
    let title: LocalizedStringKey
    let systemImage: String?
    private let value: Value

    init(_ title: LocalizedStringKey, systemImage: String? = nil, @ViewBuilder value: () -> Value) {
        self.title = title
        self.systemImage = systemImage
        self.value = value()
    }

    var body: some View {
        LabeledContent {
            value
                .font(AppTypography.rowTitle)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        } label: {
            if let systemImage {
                Label {
                    titleText
                } icon: {
                    Image(systemName: systemImage)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            } else {
                titleText
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var titleText: some View {
        Text(title)
            .font(AppTypography.rowTitle)
            .foregroundStyle(.primary)
    }
}

#Preview {
    let app = AppModel()
    NavigationStack {
        BrokerSettingsView()
            .environment(app)
            .environment(app.brokerRuntime)
            .environment(AppToastCenter())
    }
}
