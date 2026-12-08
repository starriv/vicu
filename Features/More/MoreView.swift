import SwiftUI

struct MoreView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    private var notificationsEnabledSummary: String {
        let prefs = app.notificationPreferences
        let hasActiveChannel = prefs.isEnabled && (
            prefs.tradeOrderSubmittedNotificationsEnabled ||
            prefs.tradeOrderStatusNotificationsEnabled ||
            prefs.accountActivityNotificationsEnabled
        )
        return hasActiveChannel
            ? L10n.More.notificationsOn(locale: locale)
            : L10n.More.notificationsOff(locale: locale)
    }

    var body: some View {
        List {
            Section {
                NavigationLink {
                    AccountView()
                } label: {
                    MoreAccountProfileRow(
                        accountNumber: app.portfolio.account?.accountNumber,
                        brokerName: app.activeBrokerDisplayName(locale: locale),
                        fallbackLabel: app.activeBrokerAccountLabel(locale: locale)
                    )
                }
                .accessibilityHint(L10n.More.accountHint)
            }

            Section {
                NavigationLink {
                    AlpacaView()
                } label: {
                    AppSettingsRow(
                        title: app.activeBrokerDisplayName(locale: locale).map { LocalizedStringKey($0) } ?? L10n.Broker.brokerLabel,
                        detail: app.activeBrokerAccountLabel(locale: locale)
                            ?? (app.activeAccountContext != nil ? L10n.VicuOAuth.modeManaged(locale: locale) : nil),
                        systemImage: AppIcon.More.alpaca,
                        badgeColor: .teal
                    )
                }
            } header: {
                Text(L10n.More.brokerageSection)
            }

            Section {
                NavigationLink {
                    NotificationSettingsView()
                } label: {
                    AppSettingsRow(
                        title: L10n.More.notificationsRowTitle,
                        detail: notificationsEnabledSummary,
                        systemImage: AppIcon.More.notifications,
                        badgeColor: .red
                    )
                }

                NavigationLink {
                    SettingsView()
                } label: {
                    AppSettingsRow(
                        title: L10n.More.settingsRowTitle,
                        detail: app.appearanceMode.titleText(locale: locale),
                        systemImage: AppIcon.More.settings,
                        badgeColor: .gray
                    )
                }
            } header: {
                Text(L10n.More.preferencesSection)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(L10n.More.title)
        .navigationBarTitleDisplayMode(.large)
    }
}

private struct MoreAccountProfileRow: View {
    let accountNumber: String?
    let brokerName: String?
    let fallbackLabel: String?

    private var cleanAccountNumber: String? {
        guard let accountNumber else { return nil }
        let trimmed = accountNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var body: some View {
        HStack(spacing: 14) {
            AppAccountAvatar(size: 54, iconSize: 52)
                .modifier(MoreAvatarGlassRingModifier())

            VStack(alignment: .leading, spacing: 3) {
                if let primaryTitle = cleanAccountNumber ?? fallbackLabel {
                    Text(primaryTitle)
                        .font(.headline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                } else {
                    Text(L10n.More.accountDefaultTitle)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                if let brokerName {
                    Text(brokerName)
                        .font(AppTypography.detail)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct MoreAvatarGlassRingModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .overlay {
                Circle()
                    .strokeBorder(Color(.separator).opacity(0.22), lineWidth: 0.75)
            }
    }
}

#Preview {
    NavigationStack {
        MoreView()
            .environment(AppModel())
            .environment(AppToastCenter())
    }
}
