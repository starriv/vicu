import SwiftUI

/// The account page: core sections every broker shares, then the active broker's own sections.
struct AccountView: View {
    @Environment(AppModel.self) private var app
    @Environment(BrokerRuntime.self) private var brokerRuntime
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale

    private var store: AccountStore { app.accountStore }

    var body: some View {
        ZStack {
            if let account = store.account {
                accountList(account)
            } else if store.loadFailed {
                ContentUnavailableView {
                    Label(L10n.AccountDetail.loadFailedTitle, systemImage: "exclamationmark.triangle")
                } actions: {
                    Button(L10n.Common.retry) {
                        Task {
                            async let core: Void = reload()
                            async let slot: Void = brokerRuntime.loadIfNeeded(.accountDetail)
                            _ = await (core, slot)
                        }
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
            } else if app.activeAccountContext == nil {
                ContentUnavailableView(
                    LocalizedStringKey("credentials.not_connected"),
                    systemImage: AppIcon.Account.profile,
                    description: Text(L10n.Credentials.notConnectedDescription(locale: locale))
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
            } else {
                accountList(.placeholder(provider: app.activeAccountContext?.brokerProvider), includesBrokerSlot: false)
                    .redacted(reason: .placeholder)
                    .allowsHitTesting(false)
            }
        }
        .navigationTitle(L10n.AccountDetail.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: app.activeAccountContext?.identityID) {
            async let core: Void = reload()
            async let slot: Void = brokerRuntime.loadIfNeeded(.accountDetail)
            _ = await (core, slot)
        }
    }

    private func accountList(_ account: BrokerageAccount, includesBrokerSlot: Bool = true) -> some View {
        List {
            Section {
                AccountHeader(account: account)
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            AccountSummarySection(account: account)

            if app.isBrokerFeatureEnabled(.accountActivities) {
                Section {
                    NavigationLink {
                        AccountActivityView()
                    } label: {
                        AppSettingsRow(
                            title: L10n.AccountActivity.title,
                            systemImage: AppIcon.Account.activity,
                            badgeColor: .blue
                        )
                    }
                    .accessibilityHint(L10n.AccountActivity.entryHint)
                }
            }

            Section(L10n.AccountDetail.funds) {
                BrokerValueRow(
                    L10n.Account.cash, value: money(account.cash, account),
                    systemImage: AccountRowIcon.cash
                )
                BrokerValueRow(
                    L10n.Account.buyingPower, value: money(account.buyingPower, account),
                    systemImage: AccountRowIcon.buyingPower
                )
                BrokerValueRow(
                    L10n.Account.longMarketValue, value: money(account.longMarketValue, account),
                    systemImage: AccountRowIcon.longMarketValue
                )
                BrokerValueRow(
                    L10n.Account.shortMarketValue, value: money(account.shortMarketValue, account),
                    systemImage: AccountRowIcon.shortMarketValue
                )
            }

            if account.hasMargin {
                Section(L10n.AccountDetail.margin) {
                    BrokerValueRow(
                        L10n.AccountDetail.initialMargin, value: money(account.initialMargin, account),
                        systemImage: AccountRowIcon.initialMargin
                    )
                    BrokerValueRow(
                        L10n.AccountDetail.maintenanceMargin, value: money(account.maintenanceMargin, account),
                        systemImage: AccountRowIcon.maintenanceMargin
                    )
                }
            }

            if includesBrokerSlot {
                BrokerSlotView(.accountDetail)
            }
        }
        .listStyle(.insetGrouped)
        .refreshable {
            let core = Task { await loadCore() }
            var slotError: Error?
            do {
                try await brokerRuntime.session?.refresh(.accountDetail)
            } catch where error.isRequestCancellation {
            } catch {
                slotError = error
            }
            // One toast for the whole pull, the core's error first.
            if let error = await core.value ?? slotError {
                toastCenter.showError(error, locale: locale)
            }
        }
    }

    private func money(_ value: Decimal?, _ account: BrokerageAccount) -> String {
        AppFormatter.money(value, currencyCode: account.currency)
    }

    private func reload() async {
        if let error = await loadCore() {
            toastCenter.showError(error, locale: locale)
        }
    }

    private func loadCore() async -> Error? {
        guard let context = app.activeAccountContext else { return nil }
        return await store.load(context: context, service: app.services.brokerage)
    }
}

private struct AccountHeader: View {
    @Environment(\.locale) private var locale
    let account: BrokerageAccount

    private var subtitle: String? {
        guard let provider = account.provider else { return nil }
        let brokerName = L10n.Broker.name(provider, locale: locale)
        guard provider.environments.count > 1, let environment = account.environment else { return brokerName }
        return "\(brokerName) · \(environment.titleText(locale: locale))"
    }

    var body: some View {
        VStack(spacing: 6) {
            if let provider = account.provider {
                BrokerMark(provider: provider, size: 52)
                    .padding(.bottom, 6)
                    .accessibilityHidden(true)
            }

            if account.accountNumber.isEmpty {
                Text(verbatim: AppFormatter.placeholder)
                    .font(.title3.weight(.semibold))
            } else {
                AppCopyableIdentifier(
                    value: account.accountNumber,
                    displayValue: account.accountNumber,
                    accessibilityLabel: L10n.AccountDetail.accountNumber,
                    font: .title3.weight(.semibold).monospacedDigit(),
                    foregroundColor: .primary,
                    minHeight: 44
                )
            }

            if let subtitle {
                Text(subtitle)
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }
}

/// Net assets with the day's and the unrealized P&L under it.
private struct AccountSummarySection: View {
    @Environment(\.locale) private var locale
    let account: BrokerageAccount

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.AccountDetail.netAssetsTitle(currency: account.currency, locale: locale))
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
                Text(AppFormatter.money(account.netAssets, currencyCode: account.currency))
                    .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.vertical, 6)
            .accessibilityElement(children: .combine)

            BrokerValueRow(
                L10n.AccountDetail.dayProfitLoss,
                value: AccountMoney.signed(account.dayProfitLoss, currency: account.currency),
                tint: AccountMoney.tint(account.dayProfitLoss),
                systemImage: AccountRowIcon.dayProfitLoss
            )
            BrokerValueRow(
                L10n.AccountDetail.unrealizedProfitLoss,
                value: AccountMoney.signed(account.unrealizedProfitLoss, currency: account.currency),
                tint: AccountMoney.tint(account.unrealizedProfitLoss),
                systemImage: AccountRowIcon.unrealizedProfitLoss
            )

            if !account.canTrade {
                Label(L10n.AccountDetail.cannotTrade, systemImage: "exclamationmark.triangle.fill")
                    .font(AppTypography.rowMeta)
                    .foregroundStyle(AppTheme.ColorToken.warning)
            }
        }
    }
}

/// Badge symbols for the core account rows.
private enum AccountRowIcon {
    static let cash = "dollarsign.circle"
    static let buyingPower = "creditcard"
    static let longMarketValue = "arrow.up.right.circle"
    static let shortMarketValue = "arrow.down.right.circle"
    static let initialMargin = "building.columns"
    static let maintenanceMargin = "gauge.with.dots.needle.33percent"
    static let dayProfitLoss = "calendar"
    static let unrealizedProfitLoss = "chart.line.uptrend.xyaxis"
}

enum AccountMoney {
    /// "+$312.40", "−$1,205.88", "$0.00", or the placeholder when unknown.
    static func signed(_ value: Decimal?, currency: String) -> String {
        guard let value else { return AppFormatter.placeholder }
        let magnitude = AppFormatter.money(abs(value), currencyCode: currency)
        if value > 0 { return "+\(magnitude)" }
        if value < 0 { return "\u{2212}\(magnitude)" }
        return magnitude
    }

    static func tint(_ value: Decimal?) -> Color {
        guard let value, value != 0 else { return .secondary }
        return value > 0 ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }
}

private extension BrokerageAccount {
    /// Shape-only stand-in drawn redacted while the first load runs; never shown as data.
    static func placeholder(provider: BrokerProvider?) -> BrokerageAccount {
        BrokerageAccount(
        identityID: "",
        provider: provider,
        environment: nil,
        accountNumber: "XXXXXXXXXXXX",
        currency: "USD",
        netAssets: 100_000,
        cash: 10_000,
        buyingPower: 10_000,
        longMarketValue: 10_000,
        shortMarketValue: 0,
        dayProfitLoss: 0,
        unrealizedProfitLoss: 0,
        initialMargin: 0,
        maintenanceMargin: 0,
        canTrade: true
        )
    }
}

#Preview {
    let app = AppModel()
    NavigationStack {
        AccountView()
            .environment(app)
            .environment(app.brokerRuntime)
            .environment(AppToastCenter())
    }
}
