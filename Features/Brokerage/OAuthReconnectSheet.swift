import SwiftUI

struct OAuthReconnectSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale

    let prompt: OAuthReconnectPrompt

    @State private var errorMessage: String?
    @State private var successTrigger = 0
    @State private var showDashboardRetryHint = false

    var body: some View {
        BrokerAuthorizationDisclosureSheet(
            provider: prompt.provider,
            prompt: prompt,
            isSubmitting: app.isOAuthAuthorizing,
            errorMessage: errorMessage,
            retryHint: (showDashboardRetryHint && app.services.brokers.isEnabled(.oauthDashboardRetryHint, for: prompt.provider)) ? L10n.VicuOAuth.dashboardRetryHint : nil,
            dismissesOnAction: false,
            onDeny: {
                app.dismissOAuthReconnectSheet()
            },
            onAllow: {
                Task {
                    await authorize()
                }
            }
        )
        .sensoryFeedback(.success, trigger: successTrigger)
    }

    private func authorize() async {
        errorMessage = nil
        showDashboardRetryHint = false
        let result = await app.reconnectOAuth(prompt)
        switch result {
        case .success:
            successTrigger += 1
            toastCenter.show(L10n.VicuOAuth.authorizedSuccessToast(locale: locale))
        case .failure(let message):
            errorMessage = message
        case .cancelled:
            withAnimation(.easeOut(duration: 0.15)) {
                showDashboardRetryHint = true
            }
        }
    }
}

/// The disclosure shown before authorizing with any broker over OAuth (it also meets Alpaca OAuth DDQ v.3).
/// Used for both first sign-in and reconnecting an expired grant.
struct BrokerAuthorizationDisclosureSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    let provider: BrokerProvider
    let prompt: OAuthReconnectPrompt?
    let isSubmitting: Bool
    let errorMessage: String?
    let retryHint: LocalizedStringKey?
    let dismissesOnAction: Bool
    let onDeny: () -> Void
    let onAllow: () -> Void

    init(
        provider: BrokerProvider = .alpaca,
        prompt: OAuthReconnectPrompt? = nil,
        isSubmitting: Bool = false,
        errorMessage: String? = nil,
        retryHint: LocalizedStringKey? = nil,
        dismissesOnAction: Bool = true,
        onDeny: @escaping () -> Void,
        onAllow: @escaping () -> Void
    ) {
        self.provider = provider
        self.prompt = prompt
        self.isSubmitting = isSubmitting
        self.errorMessage = errorMessage
        self.retryHint = retryHint
        self.dismissesOnAction = dismissesOnAction
        self.onDeny = onDeny
        self.onAllow = onAllow
    }

    private var disclosureDisclaimerText: AttributedString {
        let raw = L10n.Broker.disclosureDisclaimer(provider, locale: locale)
        guard var attributed = try? AttributedString(markdown: raw) else {
            return AttributedString(raw)
        }
        for run in attributed.runs where run.link != nil {
            attributed[run.range].underlineStyle = .single
        }
        return attributed
    }

    private var targetAccountSummary: String? {
        guard let prompt else { return nil }
        let envTitle = prompt.environment.titleText(locale: locale)
        if let accountLabel = prompt.currentAccountLabel, !accountLabel.isEmpty {
            return "\(envTitle) · \(accountLabel)"
        }
        return envTitle
    }

    var body: some View {
        AppActionSheetContainer(
            title: L10n.VicuOAuth.disclosureTitle(locale: locale),
            isSubmitting: isSubmitting,
            minHeight: prompt == nil ? 330 : 380,
            maxHeight: 620,
            fallbackHeight: prompt == nil ? 370 : 440,
            allowsLargeDetent: true
        ) {
            VStack(alignment: .leading, spacing: 16) {
                Text(L10n.Broker.disclosureGrant(provider, locale: locale))
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
                    .lineSpacing(AppTypography.secondaryLineSpacing)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 0) {
                    if let targetAccountSummary {
                        HStack(alignment: .center, spacing: 12) {
                            Text(L10n.BrokerSettings.environment)
                                .font(AppTypography.detail)
                                .foregroundStyle(.secondary)

                            Spacer(minLength: 8)

                            Text(targetAccountSummary)
                                .font(AppTypography.detail.weight(.medium).monospacedDigit())
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .padding(.vertical, 13)
                        .accessibilityElement(children: .combine)

                        AppSheetDivider()
                    }

                    DisclosureScopeRow(
                        systemImage: "doc.text",
                        text: L10n.VicuOAuth.disclosureScopeRead
                    )

                    AppSheetDivider()

                    DisclosureScopeRow(
                        systemImage: "arrow.left.arrow.right",
                        text: L10n.VicuOAuth.disclosureScopeTrade
                    )
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    AppTheme.ColorToken.groupedSurface,
                    in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
                )

                if let errorMessage {
                    AppSheetWarningBanner(
                        message: errorMessage,
                        tint: AppTheme.ColorToken.negative
                    )
                }

                if let retryHint, errorMessage == nil {
                    Text(retryHint)
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                        .lineSpacing(AppTypography.secondaryLineSpacing)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 2)
                }

                Text(disclosureDisclaimerText)
                    .font(AppTypography.caption)
                    .foregroundStyle(.tertiary)
                    .tint(.secondary)
                    .lineSpacing(AppTypography.secondaryLineSpacing)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)

                HStack(spacing: 12) {
                    Button {
                        if dismissesOnAction {
                            dismiss()
                        }
                        onDeny()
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
                    .disabled(isSubmitting)
                    .accessibilityIdentifier("oauth.disclosure.deny")

                    Button {
                        if dismissesOnAction {
                            dismiss()
                        }
                        onAllow()
                    } label: {
                        ZStack {
                            Text(L10n.VicuOAuth.disclosureAllow)
                                .font(.headline.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                                .opacity(isSubmitting ? 0 : 1)

                            if isSubmitting {
                                ProgressView()
                                    .controlSize(.regular)
                                    .tint(AppTheme.ColorToken.actionPrimaryForeground)
                                    .frame(maxWidth: .infinity, alignment: .center)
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
                    .disabled(isSubmitting)
                    .accessibilityLabel(
                        isSubmitting
                            ? L10n.string("vicu_oauth.onboarding.authorizing", locale: locale)
                            : L10n.string("vicu_oauth.disclosure.allow", locale: locale)
                    )
                    .accessibilityIdentifier("oauth.disclosure.allow")
                }
                .padding(.top, 4)
                .padding(.bottom, 6)
            }
        }
        .accessibilityIdentifier("oauth.disclosure.sheet")
    }
}

struct DisclosureScopeRow: View {
    let systemImage: String
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)

            Text(text)
                .font(AppTypography.detail)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 13)
        .accessibilityElement(children: .combine)
    }
}
