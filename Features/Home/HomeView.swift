import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var accountPolling = HomeAccountPolling()
    @State private var isVisible = false
    @State private var intelligenceSnapshot: PortfolioIntelligenceSnapshot?
    @State private var assistantLaunch: AssistantLaunch?
    @State private var activeNavigation: HomeNavigationRoute?

    var body: some View {
        if app.isGuestSession {
            guestBody
        } else {
            connectedBody
        }
    }

    private var guestBody: some View {
        BasicLayout(L10n.HomeAI.cockpitTitle, style: .list) {
            BrokerLockedPreview(
                title: L10n.Guest.portfolioTitle,
                message: L10n.Guest.portfolioMessage
            ) {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.section) {
                    HomeHeroSkeleton()
                    HomeOverviewMetricsSkeleton()
                    HomeOrderRowsSkeleton(rowCount: 3, isNeutral: true)
                }
            }
        }
    }

    @ViewBuilder
    private var connectedBody: some View {
        let loadingState = HomeInitialLoadingState(
            portfolio: app.portfolio,
            credentialsStatus: app.credentialsStatus
        )
        let snapshot = intelligenceSnapshot ?? LocalPortfolioIntelligenceService().analyzeSync(
            portfolio: app.portfolio,
            environment: app.environment,
            locale: app.appLanguage.locale
        )

        BasicLayout(L10n.HomeAI.cockpitTitle, style: .scroll(spacing: AppTheme.Spacing.section)) {
            HomeHeroView(showsInitialSkeleton: loadingState.history)

            HomeOverviewMetricsCard(
                allocation: snapshot.allocation,
                totalUnrealizedPL: snapshot.attribution.totalUnrealizedPL,
                hasPositions: !app.portfolio.positions.isEmpty,
                showsInitialSkeleton: loadingState.account
            )

            HomeHoldingsRingCard(
                allocation: snapshot.allocation,
                showsInitialSkeleton: loadingState.positions || loadingState.account
            )

            HomeAnalysisCard(
                snapshot: snapshot,
                showsInitialSkeleton: loadingState.account || loadingState.positions
            ) {
                activeNavigation = .analysis
            }

            RecentOrdersSummaryView(showsInitialSkeleton: loadingState.orders)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    assistantLaunch = AssistantLaunch(scope: .portfolio)
                } label: {
                    Image(systemName: AppIcon.Intelligence.copilot)
                }
                .accessibilityLabel(L10n.Assistant.title)
            }

            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)

                ToolbarItem(placement: .topBarTrailing) {
                    HomeAccountButton()
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    HomeAccountButton()
                }
            }
        }
        .animation(.snappy(duration: 0.18), value: loadingState)
        .refreshable {
            await app.refresh()
        }
        .task(id: intelligenceSignature) {
            await recomputeIntelligence()
        }
        .onAppear {
            isVisible = true
            if scenePhase != .background {
                accountPolling.start(app: app)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                if isVisible {
                    accountPolling.start(app: app)
                }
            case .background:
                accountPolling.stop()
            case .inactive:
                break
            @unknown default:
                break
            }
        }
        .onDisappear {
            isVisible = false
            accountPolling.stop()
        }
        .navigationDestination(item: $activeNavigation) { route in
            switch route {
            case .asset(let symbol):
                AssetDetailView(symbol: symbol)
            case .analysis:
                PortfolioAnalysisView(snapshot: snapshot)
            }
        }
        .sheet(item: $assistantLaunch) { launch in
            VicuAssistantSheet(launch: launch) { destination in
                assistantLaunch = nil
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(220))
                    switch destination {
                    case .asset(let symbol):
                        activeNavigation = .asset(symbol: symbol)
                    case .theme:
                        break
                    }
                }
            }
        }
    }

    private var intelligenceSignature: Int {
        let portfolio = app.portfolio
        var hasher = Hasher()
        hasher.combine(portfolio.account)
        hasher.combine(portfolio.positions)
        for order in portfolio.orders {
            hasher.combine(order.id)
            hasher.combine(order.status)
            hasher.combine(order.symbol)
        }
        hasher.combine(portfolio.historyRange)
        hasher.combine(portfolio.historyUpdatedAtByRange[portfolio.historyRange])
        hasher.combine(app.environment)
        hasher.combine(app.appLanguage)
        return hasher.finalize()
    }

    private func recomputeIntelligence() async {
        let next = await app.analyzePortfolioIntelligence()
        guard !Task.isCancelled else { return }
        intelligenceSnapshot = next
    }
}

struct BrokerLockedPreview<Placeholder: View>: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let title: LocalizedStringKey
    let message: LocalizedStringKey
    @ViewBuilder let placeholder: Placeholder

    var body: some View {
        ZStack {
            placeholder
                .redacted(reason: .placeholder)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                .padding(.top, AppTheme.Spacing.pageTop)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .blur(radius: reduceTransparency ? 0 : 8)
                .opacity(reduceTransparency ? 0.14 : 1)
                .clipped()
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            AppTheme.ColorToken.pageBackground
                .opacity(reduceTransparency ? 0.94 : 0.56)
                .contentShape(Rectangle())
                .onTapGesture {
                    app.requireBrokerAccount()
                }
                .accessibilityHidden(true)

            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 12) {
                        Image(systemName: "lock")
                            .font(.title2.weight(.medium))
                            .foregroundStyle(.primary)
                            .frame(width: 64, height: 64)
                            .background(Color(.tertiarySystemFill), in: Circle())
                            .accessibilityHidden(true)

                        Text(title)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.center)
                            .accessibilityAddTraits(.isHeader)

                        Text(message)
                            .font(AppTypography.detail)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)

                        Button {
                            app.requireBrokerAccount()
                        } label: {
                            Text(L10n.Broker.connectBrokerage)
                                .font(.headline.weight(.semibold))
                                .lineLimit(2)
                                .minimumScaleFactor(0.82)
                                .multilineTextAlignment(.center)
                                .foregroundStyle(AppTheme.ColorToken.actionPrimaryForeground)
                                .padding(.horizontal, 28)
                                .padding(.vertical, 12)
                                .frame(minHeight: 50)
                                .background(AppTheme.ColorToken.actionPrimary, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(AppSheetPressButtonStyle())
                        .padding(.top, 8)
                        .accessibilityIdentifier("guest.connectBrokerageButton")
                    }
                    .frame(maxWidth: 320)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 24)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private enum HomeNavigationRoute: Hashable {
    case asset(symbol: String)
    case analysis
}

private struct HomeInitialLoadingState: Equatable {
    let account: Bool
    let positions: Bool
    let orders: Bool
    let history: Bool

    init(portfolio: PortfolioState, credentialsStatus: CredentialsStatus) {
        let isInitialPortfolioRefresh = credentialsStatus.isTesting || portfolio.isRefreshing
        account = !portfolio.hasLoadedAccount && isInitialPortfolioRefresh
        positions = !portfolio.hasLoadedPositions && isInitialPortfolioRefresh
        orders = !portfolio.hasLoadedOrders && isInitialPortfolioRefresh
        history = !portfolio.hasLoadedHistory && (isInitialPortfolioRefresh || portfolio.isLoadingHistory)
    }
}

private struct HomeAccountButton: View {
    var body: some View {
        NavigationLink {
            AccountView()
        } label: {
            if #available(iOS 26.0, *) {
                AppAccountAvatar(size: 44, iconSize: 44)
            } else {
                AppAccountAvatar(size: 36, iconSize: 34)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.AccountDetail.title)
    }
}

#Preview {
    NavigationStack {
        HomeView()
            .environment(AppModel())
            .environment(AppToastCenter())
    }
}
