import SwiftUI

struct VicuOAuthUpgradeSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale

    let prompt: OAuthUpgradePromptRequest

    @State private var errorMessage: String?
    @State private var successTrigger = 0
    @State private var isAuthorizationDisclosurePresented = false

    private var infoItems: [AppSheetInfoItem] {
        var items: [AppSheetInfoItem] = [
            AppSheetInfoItem(
                title: L10n.Alpaca.environment,
                value: prompt.environment.titleText(locale: locale),
                tint: prompt.environment == .paper ? AppTheme.ColorToken.brandText : .primary
            )
        ]

        if let accountLabel = prompt.currentAccountLabel, !accountLabel.isEmpty {
            items.append(
                AppSheetInfoItem(
                    title: L10n.AccountDetail.accountNumber,
                    value: accountLabel,
                    tint: .primary,
                    isMonospaced: true
                )
            )
        }

        return items
    }

    private var headerIconName: String {
        prompt.reason == .accountMismatch ? "exclamationmark.triangle.fill" : "checkmark.shield.fill"
    }

    private var headerIconTint: Color {
        prompt.reason == .accountMismatch ? AppTheme.ColorToken.warning : AppTheme.ColorToken.brandText
    }

    private var headerIconBackground: Color {
        (prompt.reason == .accountMismatch ? AppTheme.ColorToken.warning : AppTheme.ColorToken.brand).opacity(0.12)
    }

    var body: some View {
        AppActionSheetContainer(
            title: L10n.VicuOAuth.sheetTitle(for: prompt.reason, locale: locale),
            isSubmitting: app.isOAuthAuthorizing,
            minHeight: 430,
            maxHeight: 680,
            fallbackHeight: 500,
            allowsLargeDetent: true
        ) {
            VStack(spacing: 16) {
                VStack(spacing: 12) {
                    Image(systemName: headerIconName)
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(headerIconTint)
                        .frame(width: 56, height: 56)
                        .background(headerIconBackground, in: Circle())
                        .accessibilityHidden(true)

                    Text(L10n.VicuOAuth.sheetSubtitle(for: prompt.reason, locale: locale))
                        .font(AppTypography.detail)
                        .foregroundStyle(.secondary)
                        .lineSpacing(AppTypography.secondaryLineSpacing)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 2)

                VStack(alignment: .leading, spacing: 12) {
                    VStack(spacing: 10) {
                        ForEach(Array(infoItems.enumerated()), id: \.offset) { index, item in
                            if index > 0 {
                                AppSheetDivider()
                            }
                            HStack(spacing: 12) {
                                item.title
                                    .font(AppTypography.detail)
                                    .foregroundStyle(.secondary)

                                Spacer(minLength: 8)

                                Text(item.value)
                                    .font(item.isMonospaced ? AppTypography.rowTitle.monospaced() : AppTypography.rowTitle)
                                    .foregroundStyle(item.tint)
                                    .lineLimit(1)
                            }
                        }
                    }

                    AppSheetDivider()

                    VStack(alignment: .leading, spacing: 12) {
                        if app.hasDirectCredentials {
                            VicuOAuthReassuranceRow(
                                systemImage: AppIcon.Alpaca.credential,
                                title: L10n.VicuOAuth.sheetPreserveDirectTitle,
                                detail: L10n.VicuOAuth.sheetPreserveDirectDetail
                            )
                        }

                        VicuOAuthReassuranceRow(
                            systemImage: AppIcon.Alpaca.shield,
                            title: L10n.VicuOAuth.sheetRevokeAnytimeTitle,
                            detail: L10n.VicuOAuth.sheetRevokeAnytimeDetail
                        )
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    AppTheme.ColorToken.groupedSurface,
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )

                if prompt.reason == .accountMismatch {
                    AppSheetWarningBanner(
                        message: L10n.VicuOAuth.sheetMismatchWarning(
                            expected: prompt.currentAccountLabel ?? prompt.expectedAlpacaAccountID ?? AppFormatter.placeholder,
                            actual: prompt.mismatchedIdentityLabel ?? AppFormatter.placeholder,
                            locale: locale
                        ),
                        systemImage: "exclamationmark.triangle.fill",
                        tint: AppTheme.ColorToken.warning
                    )
                } else if let accountLabel = prompt.currentAccountLabel,
                          !accountLabel.isEmpty,
                          prompt.expectedAlpacaAccountID != nil {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.top, 2)

                        Text(L10n.VicuOAuth.sheetAccountMatchHint(accountLabel: accountLabel, locale: locale))
                            .font(AppTypography.caption)
                            .foregroundStyle(.secondary)
                            .lineSpacing(AppTypography.secondaryLineSpacing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                }

                if let errorMessage {
                    AppSheetWarningBanner(
                        message: errorMessage,
                        tint: AppTheme.ColorToken.negative
                    )
                }

                HStack(spacing: 12) {
                    Button {
                        app.dismissOAuthUpgradeSheet(authorized: false)
                    } label: {
                        Text(L10n.VicuOAuth.sheetLaterAction(locale: locale))
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(Color(.secondarySystemFill), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(AppSheetPressButtonStyle())
                    .disabled(app.isOAuthAuthorizing)

                    Button {
                        isAuthorizationDisclosurePresented = true
                    } label: {
                        HStack(spacing: 8) {
                            if app.isOAuthAuthorizing {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(AppTheme.ColorToken.brandForeground)
                            }
                            Text(
                                app.isOAuthAuthorizing
                                    ? L10n.string("vicu_oauth.onboarding.authorizing", locale: locale)
                                    : L10n.VicuOAuth.sheetPrimaryCTA(for: prompt.reason, locale: locale)
                            )
                            .font(.headline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        }
                        .foregroundStyle(AppTheme.ColorToken.brandForeground)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(AppTheme.ColorToken.brand, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(AppSheetPressButtonStyle())
                    .disabled(app.isOAuthAuthorizing)
                }
                .padding(.top, 2)
                .padding(.bottom, 8)
            }
        }
        .sensoryFeedback(.success, trigger: successTrigger)
        .sheet(isPresented: $isAuthorizationDisclosurePresented) {
            AlpacaAuthorizationDisclosureSheet(
                onDeny: {},
                onAllow: {
                    Task {
                        await authorize()
                    }
                }
            )
        }
    }

    private func authorize() async {
        errorMessage = nil
        let result = await app.authorizeOAuthForUpgradePrompt(prompt)
        switch result {
        case .success:
            successTrigger += 1
            toastCenter.show(L10n.VicuOAuth.authorizedSuccessToast(locale: locale))
        case .failure(let message):
            if prompt.reason != .accountMismatch, app.oauthUpgradePrompt?.reason == .accountMismatch {
                // Mismatch banner already explains the issue clearly; avoid duplicate red banner.
                errorMessage = nil
            } else {
                errorMessage = message
            }
        case .cancelled:
            break
        }
    }
}

private struct VicuOAuthReassuranceRow: View {
    let systemImage: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.ColorToken.brandText)
                .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(.primary)

                Text(detail)
                    .font(AppTypography.caption)
                    .foregroundStyle(.secondary)
                    .lineSpacing(AppTypography.secondaryLineSpacing)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Mandatory pre-connection Alpaca OAuth authorization disclosure (Alpaca OAuth DDQ v.3).
/// Must be acknowledged by the user before initiating any Alpaca OAuth flow.
struct AlpacaAuthorizationDisclosureSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    let onDeny: () -> Void
    let onAllow: () -> Void

    var body: some View {
        AppActionSheetContainer(
            title: L10n.VicuOAuth.disclosureTitle(locale: locale),
            isSubmitting: false,
            minHeight: 400,
            maxHeight: 600,
            fallbackHeight: 440,
            allowsLargeDetent: true
        ) {
            VStack(spacing: 18) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(AppTheme.ColorToken.brandText)
                    .frame(width: 56, height: 56)
                    .background(
                        AppTheme.ColorToken.brand.opacity(0.12),
                        in: Circle()
                    )
                    .padding(.top, 2)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 14) {
                    Text(L10n.VicuOAuth.disclosureGrant)
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(.primary)
                        .lineSpacing(AppTypography.secondaryLineSpacing)
                        .fixedSize(horizontal: false, vertical: true)

                    AppSheetDivider()

                    VStack(alignment: .leading, spacing: 10) {
                        DisclosureScopeRow(
                            systemImage: "chart.pie.fill",
                            text: L10n.VicuOAuth.disclosureScopeRead
                        )
                        DisclosureScopeRow(
                            systemImage: "arrow.left.arrow.right.circle.fill",
                            text: L10n.VicuOAuth.disclosureScopeTrade
                        )
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    AppTheme.ColorToken.groupedSurface,
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)

                    Text(L10n.VicuOAuth.disclosureDisclaimer)
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                        .tint(AppTheme.ColorToken.brandText)
                        .lineSpacing(AppTypography.secondaryLineSpacing)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)

                HStack(spacing: 12) {
                    Button {
                        dismiss()
                        onDeny()
                    } label: {
                        Text(L10n.VicuOAuth.disclosureDeny)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(AppTheme.ColorToken.negative)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(AppTheme.ColorToken.negative.opacity(0.12), in: Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(AppTheme.ColorToken.negative.opacity(0.22), lineWidth: 1)
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(AppSheetPressButtonStyle())
                    .accessibilityIdentifier("oauth.disclosure.deny")

                    Button {
                        dismiss()
                        onAllow()
                    } label: {
                        Text(L10n.VicuOAuth.disclosureAllow)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(AppTheme.ColorToken.brandForeground)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(AppTheme.ColorToken.brand, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(AppSheetPressButtonStyle())
                    .accessibilityIdentifier("oauth.disclosure.allow")
                }
                .padding(.top, 2)
                .padding(.bottom, 8)
            }
        }
        .accessibilityIdentifier("oauth.disclosure.sheet")
    }
}

private struct DisclosureScopeRow: View {
    let systemImage: String
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: systemImage)
                .font(.subheadline)
                .foregroundStyle(AppTheme.ColorToken.brandText)
                .frame(width: 20)

            Text(text)
                .font(AppTypography.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
