import SwiftUI

struct AlpacaView: View {
    var body: some View {
        AlpacaCredentialConfigurationView()
    }
}

struct AlpacaCredentialOnboardingView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    @ScaledMetric(relativeTo: .title2) private var brandTitleSize: CGFloat = 22
    @ScaledMetric(relativeTo: .largeTitle) private var headlineSize: CGFloat = 40
    @State private var isConnectSheetPresented = false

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
                        Text(L10n.Alpaca.onboardingTitle)
                            .font(.system(size: brandTitleSize, weight: .bold))
                            .tracking(-0.4)
                            .foregroundStyle(.primary)

                        Text(L10n.Alpaca.onboardingHeadline)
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
                                message: L10n.Alpaca.onboardingExpiredBanner(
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
                        isConnectSheetPresented = true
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
                    .accessibilityIdentifier("onboarding.connectBrokerageButton")
                    .padding(.top, 28)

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
        .sheet(isPresented: $isConnectSheetPresented) {
            BrokerConnectSheet()
        }
    }
}

/// The brand V drawn oversized behind the onboarding copy and cropped by the trailing edge.
/// Coordinates are in a 390pt-wide design space measured from the top of the screen (status bar
/// included); `unit` scales that space to the device. The red bar drops, then the green bar
/// rises, once on appear.
private struct OnboardingHeroMark: View {
    /// Lowest painted point of the mark in design space (bar end plus half the stroke).
    static let visualBottom: CGFloat = 489

    private static let designWidth: CGFloat = 390
    private static let topLeft = CGPoint(x: 86, y: 120)
    private static let bottom = CGPoint(x: 250, y: 420)
    private static let topRight = CGPoint(x: 414, y: 120)
    private static let lineWidth: CGFloat = 137.5

    /// Full size on regular phones; shrinks on short screens so the copy and button still fit.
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

    /// The rising bar. On iOS 26 it is Liquid Glass tinted emerald, so the red bar refracts
    /// through the overlap the way the layered app icon does; earlier systems get the gradient.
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

/// A round-capped bar from `start` toward `end` as a filled outline, so it can be the shape of a
/// glass effect; `progress` grows it from the start point.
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

/// A broker's own mark, from the files the broker publishes, unaltered.
///
/// Alpaca's guidelines set a minimum height of 30 and allow the symbol alone in charcoal on a
/// light background and in cloud on a dark one (yellow only on Alpaca's own charcoal), so the
/// asset switches between those two and is never tinted. Longbridge publishes a square icon for
/// "avatar-style placements" in a light and a dark variant.
struct BrokerMark: View {
    static let size: CGFloat = 32

    let provider: BrokerProvider

    var body: some View {
        Group {
            switch provider {
            case .alpaca:
                Image("BrokerAlpaca")
                    .resizable()
                    .scaledToFit()
            case .longbridge:
                Image("BrokerLongbridge")
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .frame(width: Self.size, height: Self.size)
        .accessibilityHidden(true)
    }
}

/// Connects a brokerage account from the onboarding screen in two steps inside one sheet:
/// choose the broker, then review what Vicu is allowed to do and authorize with that broker.
/// A broker added later is a new row in the first step.
private struct BrokerConnectSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    /// `nil` while the user is still choosing a broker.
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
            maxHeight: 640,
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
    }

    // MARK: - Step 1: broker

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

    // MARK: - Step 2: authorize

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

                if provider.environments.count > 1 {
                    AppSheetDivider()
                        .padding(.horizontal, 18)

                    pickerRow(title: L10n.Alpaca.accountType) {
                        Picker(L10n.Alpaca.accountType, selection: environmentBinding) {
                            ForEach(provider.environments) { env in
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

            if let errorMessage {
                AppSheetWarningBanner(message: errorMessage, tint: AppTheme.ColorToken.negative)
            } else if showsRetryHint, provider == .alpaca {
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
                .disabled(app.isOAuthAuthorizing)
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
            let targetEnv = provider.environments.contains(activeEnvironment) ? activeEnvironment : .live
            let target = BrokerOAuthTarget(provider: provider, environment: targetEnv)
            switch await app.signInWithBrokerOAuth(target) {
            case .success(let environment):
                successTrigger += 1
                toastCenter.show(app.connectedAccountToastMessage(for: environment, provider: provider, locale: locale))
                dismiss()
            case .failure(let message):
                // The reason stays next to the button the user would press again.
                errorMessage = message
            case .cancelled:
                showsRetryHint = true
            }
        }
    }
}

private struct AlpacaCredentialConfigurationView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale

    private enum ActiveAlert: Identifiable {
        case switchEnvironment(TradeEnvironment, identityID: String)
        case logout
        case deleteAccount

        var id: String {
            switch self {
            case .switchEnvironment(let env, let identityID):
                return "switch-\(env.rawValue)-\(identityID)"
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

    @State private var activeAlert: ActiveAlert?
    @State private var activeSessionAction: SessionAction?
    @State private var identitySwitchFeedbackTrigger = 0

    private var oauthStatusPresentation: (text: String, tint: Color, dot: Color?) {
        if app.isCurrentAccountOAuthAuthorized {
            return (
                L10n.VicuOAuth.statusAuthorized(locale: locale),
                AppTheme.ColorToken.positive,
                AppTheme.ColorToken.positive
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

    private var brokerIdentities: [VicuLinkedIdentity] {
        guard let session = app.vicuSession else { return [] }
        return session.identities
            .filter { $0.brokerProvider != nil }
            .sorted { lhs, rhs in
                if lhs.env != rhs.env {
                    return lhs.env == TradeEnvironment.live.rawValue
                }
                return lhs.lastLoginAt > rhs.lastLoginAt
            }
    }

    private func isIdentitySelected(_ identity: VicuLinkedIdentity) -> Bool {
        guard let env = identity.tradeEnvironment, env == app.environment else {
            return false
        }
        if let activeID = app.activeAccountContext?.identityID {
            return activeID == identity.id
        }
        let preferred = app.preferredConnectedIdentity(
            in: app.vicuSession?.connectedBrokerIdentities(for: env) ?? [],
            for: env
        )
        return preferred?.id == identity.id
    }

    private var isAnyAuthBusy: Bool {
        app.credentialsStatus.isTesting || app.isOAuthAuthorizing || activeSessionAction != nil
    }

    private func alertTitle(for alert: ActiveAlert) -> LocalizedStringKey {
        switch alert {
        case .switchEnvironment(let target, _):
            return LocalizedStringKey(L10n.Alpaca.switchConfirmTitle(target.titleText(locale: locale), locale: locale))
        case .logout:
            return L10n.VicuOAuth.logoutConfirmTitle
        case .deleteAccount:
            return L10n.VicuOAuth.deleteCloudAccountConfirmTitle
        }
    }

    var body: some View {
        let navigationTitle = app.activeBrokerDisplayName(locale: locale).map { LocalizedStringKey($0) }
            ?? L10n.Broker.brokerLabel

        BasicLayout(navigationTitle, titleDisplayMode: .inline, style: .form) {
            settingsContent()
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
        .sensoryFeedback(.selection, trigger: identitySwitchFeedbackTrigger)
        .alert(
            activeAlert.map(alertTitle(for:)) ?? "",
            isPresented: Binding(
                get: { activeAlert != nil },
                set: { if !$0 { activeAlert = nil } }
            ),
            presenting: activeAlert
        ) { alert in
            switch alert {
            case .switchEnvironment(let target, let identityID):
                Button(L10n.Alpaca.switchConfirmAction(locale: locale)) {
                    activeAlert = nil
                    app.setPreferredIdentity(identityID, for: target)
                    Task {
                        await app.updateEnvironment(target)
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
            case .switchEnvironment(let target, _):
                Text(L10n.Alpaca.switchConfirmMessage(target.titleText(locale: locale), locale: locale))
            case .logout:
                Text(L10n.VicuOAuth.logoutConfirmMessage)
            case .deleteAccount:
                Text(L10n.VicuOAuth.deleteCloudAccountConfirmMessage)
            }
        }
    }

    @ViewBuilder
    private func settingsContent() -> some View {
        if !brokerIdentities.isEmpty {
            accountsSection
        }
        connectionSection

        if let diagnostics = app.connectionDiagnostics {
            Section {
                ConnectionDiagnosticsView(diagnostics: diagnostics)
            } header: {
                Text(L10n.Alpaca.networkDiagnostics)
            }
        }

        sessionSection
    }

    private var accountsSection: some View {
        Section {
            ForEach(brokerIdentities) { identity in
                BrokerAccountRow(
                    identity: identity,
                    isSelected: isIdentitySelected(identity),
                    locale: locale
                ) {
                    select(identity)
                }
                .disabled(isAnyAuthBusy)
            }
        } header: {
            Text(L10n.Alpaca.accountsSection)
        }
    }

    private var connectionSection: some View {
        let status = oauthStatusPresentation

        return Section {
            ConnectionStatusRow(status: app.credentialsStatus)

            AppSettingsRow(
                title: L10n.VicuOAuth.oauthGrantLabel,
                detail: status.text,
                detailColor: status.tint,
                detailDotColor: status.dot,
                systemImage: AppIcon.Alpaca.oauth,
                badgeColor: AppTheme.ColorToken.brand
            )
            .accessibilityIdentifier("alpaca.vicuOAuth")

            if let expired = app.expiredOAuthIdentity, !app.isCurrentAccountOAuthAuthorized {
                Button {
                    reconnect(expired)
                } label: {
                    HStack(spacing: 10) {
                        if app.isOAuthAuthorizing {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: AppIcon.Alpaca.reconnect)
                                .foregroundStyle(AppTheme.ColorToken.brandText)
                                .accessibilityHidden(true)
                        }

                        Text(L10n.VicuOAuth.reconnectAction)
                            .font(AppTypography.rowTitle.weight(.medium))
                            .foregroundStyle(AppTheme.ColorToken.brandText)
                    }
                    .frame(minHeight: 44)
                }
                .disabled(isAnyAuthBusy)
            }

            if app.activeAccountContext != nil {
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
        } header: {
            Text(L10n.Alpaca.connection)
        }
    }

    private var sessionSection: some View {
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

    // MARK: - Actions

    private func select(_ identity: VicuLinkedIdentity) {
        guard identity.oauthConnected, let env = identity.tradeEnvironment else {
            reconnect(identity)
            return
        }
        guard !isIdentitySelected(identity) else { return }
        identitySwitchFeedbackTrigger += 1
        if env != app.environment {
            activeAlert = .switchEnvironment(env, identityID: identity.id)
            return
        }
        Task {
            await app.selectPreferredOAuthIdentity(identity.id, for: env)
        }
    }

    /// An expired grant is renewed by signing in again with its broker.
    private func reconnect(_ identity: VicuLinkedIdentity) {
        app.presentOAuthReconnectSheet(
            provider: identity.brokerProvider ?? app.activeAccountContext?.brokerProvider ?? .alpaca,
            targetEnvironment: identity.tradeEnvironment
        )
    }

    private func testSavedConnection() {
        Task {
            await app.testSavedConnection()
            if let message = app.credentialMessage {
                toastCenter.showErrorMessage(message)
            }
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

private struct ConnectionStatusRow: View {
    @Environment(\.locale) private var locale

    let status: CredentialsStatus

    private var systemImage: String {
        switch status {
        case .connected:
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
        case .connected:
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
                    .accessibilityHidden(true)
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
                .font(AppTypography.rowMeta.monospacedDigit())
        }

        ConnectionDiagnosticRow(L10n.Alpaca.httpStatus) {
            Text(AppFormatter.httpStatus(diagnostics.httpStatusCode))
                .font(AppTypography.rowMeta.monospacedDigit())
        }

        ConnectionDiagnosticRow(L10n.Alpaca.checkedAt) {
            Text(AppFormatter.time(diagnostics.checkedAt))
                .font(AppTypography.rowMeta.monospacedDigit())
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

private struct BrokerAccountRow: View {
    let identity: VicuLinkedIdentity
    let isSelected: Bool
    let locale: Locale
    let onSelect: () -> Void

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
                    Text(identity.localizedDisplayLabel(locale: locale))
                        .font(AppTypography.rowTitle.monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)

                    HStack(spacing: 6) {
                        Text(envTitle)
                            .font(AppTypography.caption)
                            .foregroundStyle(.secondary)

                        Text(verbatim: "·")
                            .font(AppTypography.caption)
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)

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
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

#Preview {
    NavigationStack {
        AlpacaView()
            .environment(AppModel())
            .environment(AppToastCenter())
    }
}
