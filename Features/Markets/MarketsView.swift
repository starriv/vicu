import SwiftUI

struct MarketsView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @State private var isLoading = false
    @State private var hasLoadError = false
    @State private var themeShelfSort: ThemeShelfSort = .gainers
    @State private var searchText = ""
    @State private var isSearchPresented = false
    @State private var searchStore = MarketSearchStore()
    @State private var selectedSymbolDestination: MarketAssetDestination?
    @State private var selectedThemeDestination: ThemeNavigationDestination?
    @State private var isThemesDirectoryPresented = false
    @State private var copilotLaunch: MarketCopilotLaunchRequest?
    @State private var isPulseDetailPresented = false
    @State private var isTemperatureDetailPresented = false

    private var overview: MarketOverview? {
        app.cachedMarketOverview
    }

    private var normalizedSearchQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isShowingSearchResults: Bool {
        !normalizedSearchQuery.isEmpty
    }

    private var isSearchOverlayVisible: Bool {
        app.hasCredentials && (isSearchPresented || isShowingSearchResults)
    }

    private var marketContextID: String {
        "\(app.pageCacheScopeID ?? "none")-\(app.environment.rawValue)-\(app.hasCredentials)-\(app.canLoadInvestmentThemes)"
    }

    private var portfolioExposures: [PortfolioThemeExposure] {
        app.services.marketIntelligence.computePortfolioExposures(
            positions: app.portfolio.positions,
            themes: app.investmentThemes,
            detailsBySlug: app.themeDetailsBySlug
        )
    }

    private var heldCountByThemeSlug: [String: Int] {
        Dictionary(
            portfolioExposures.map { ($0.theme.slug, $0.matchedSymbols.count) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private var pulseSnapshot: MarketPulseSnapshot {
        let base = app.services.marketIntelligence.buildPulse(
            overview: overview,
            themes: app.investmentThemes,
            exposures: portfolioExposures,
            locale: app.preferredLocale
        )
        guard let cloud = app.cloudMarketPulse else {
            return base
        }
        let localizedSummary = cloud.localizedSummary(locale: app.preferredLocale)
        guard !localizedSummary.isEmpty else {
            return base
        }

        let themesBySlug = Dictionary(app.investmentThemes.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        let cloudLeader: MarketPulseMover? = themesBySlug[cloud.leadingSlug].flatMap { theme in
            guard let quote = theme.quote else { return nil }
            return MarketPulseMover(
                slug: theme.slug,
                title: theme.localizedName(locale: app.preferredLocale),
                changeFraction: quote.changeFraction,
                isPositive: quote.isPositive
            )
        } ?? base.leadingTheme
        let cloudLaggard: MarketPulseMover? = themesBySlug[cloud.laggingSlug].flatMap { theme in
            guard let quote = theme.quote else { return nil }
            return MarketPulseMover(
                slug: theme.slug,
                title: theme.localizedName(locale: app.preferredLocale),
                changeFraction: quote.changeFraction,
                isPositive: quote.isPositive
            )
        } ?? base.laggingTheme

        let prompts = cloud.localizedSuggestedPrompts(locale: app.preferredLocale)
        return MarketPulseSnapshot(
            generatedAt: cloud.generatedAt ?? base.generatedAt,
            engineMode: .cloudAI,
            breadthSummary: base.breadthSummary,
            summaryText: localizedSummary,
            leadingTheme: cloudLeader,
            laggingTheme: cloudLaggard,
            suggestedPrompts: prompts.isEmpty ? base.suggestedPrompts : prompts
        )
    }

    private var matchingSearchThemes: [InvestmentTheme] {
        let query = normalizedSearchQuery.lowercased()
        guard !query.isEmpty, !app.investmentThemes.isEmpty else {
            return []
        }
        let intel = LocalMarketIntelligenceService()
        return app.investmentThemes.filter { theme in
            if theme.nameZh.lowercased().contains(query)
                || theme.name.lowercased().contains(query)
                || theme.descriptionZh.lowercased().contains(query)
                || theme.description.lowercased().contains(query)
                || theme.slug.lowercased().contains(query) {
                return true
            }
            let symbols = intel.resolvedMemberSymbols(for: theme, detailsBySlug: app.themeDetailsBySlug)
            return symbols.contains { $0.lowercased() == query }
        }
    }

    var body: some View {
        BasicLayout(L10n.Markets.title, style: .scroll(spacing: 16)) {
            if !app.hasCredentials {
                AppEmptyStateView(
                    title: L10n.PortfolioEmpty.connectAlpaca,
                    message: L10n.PortfolioEmpty.connectDescription,
                    systemImage: AppIcon.More.alpaca,
                    style: .page
                )
            } else {
                marketDiscoveryContent
            }
        }
        .accessibilityHidden(isSearchOverlayVisible)
        .overlay {
            if isSearchOverlayVisible {
                MarketSearchOverlayView(
                    normalizedQuery: normalizedSearchQuery,
                    isShowingResults: isShowingSearchResults,
                    searchStore: searchStore,
                    matchingThemes: matchingSearchThemes,
                    favoriteSymbols: favoriteSymbolSet,
                    ownedSymbols: ownedSymbolSet,
                    onSelectScope: { searchStore.updateScope($0, app: app) },
                    onOpenTheme: { theme in
                        isSearchPresented = false
                        selectedThemeDestination = ThemeNavigationDestination(theme: theme)
                    },
                    onOpenAsset: { symbol, recordRecent in
                        openAssetDetail(symbol, recordRecent: recordRecent)
                    },
                    onRemoveRecent: { searchStore.removeRecentSymbol($0, app: app) },
                    onClearRecents: { searchStore.clearRecentSymbols(app: app) },
                    onChangePopularSort: { searchStore.updatePopularSort($0, app: app) },
                    onExpandPopular: {
                        withAnimation(.snappy(duration: 0.2)) {
                            searchStore.showsAllPopular = true
                        }
                    },
                    onToggleFavorite: toggleFavorite(_:)
                )
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .searchable(
            text: $searchText,
            isPresented: $isSearchPresented,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: Text(searchStore.defaultSearchSymbol)
        )
        .keyboardType(.asciiCapable)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .submitLabel(.search)
        .onSubmit(of: .search) {
            handleSearchSubmit()
        }
        .navigationDestination(item: $selectedSymbolDestination) { destination in
            AssetDetailView(symbol: destination.symbol)
        }
        .navigationDestination(item: $selectedThemeDestination) { destination in
            ThemeDetailView(theme: destination.theme)
        }
        .navigationDestination(isPresented: $isThemesDirectoryPresented) {
            ThemesDirectoryView()
        }
        .navigationDestination(isPresented: $isPulseDetailPresented) {
            MarketPulseDetailView(
                onAskCopilot: {
                    copilotLaunch = MarketCopilotLaunchRequest(initialPrompt: nil)
                }
            )
        }
        .navigationDestination(isPresented: $isTemperatureDetailPresented) {
            MarketTemperatureDetailView()
        }
        .sheet(item: $copilotLaunch) { launch in
            MarketAICopilotSheet(
                overview: overview,
                themes: app.investmentThemes,
                focusedTheme: nil,
                exposures: portfolioExposures,
                pulse: pulseSnapshot,
                initialPrompt: launch.initialPrompt,
                onSelectDestination: { destination in
                    copilotLaunch = nil
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(220))
                        handleCopilotDestination(destination)
                    }
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    copilotLaunch = MarketCopilotLaunchRequest(initialPrompt: nil)
                } label: {
                    Image(systemName: AppIcon.Intelligence.copilot)
                }
                .accessibilityLabel(L10n.Markets.copilotTitle)
            }

            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }

            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    NavigationLink {
                        WatchlistsView()
                    } label: {
                        Label(L10n.Watchlists.title, systemImage: AppIcon.Market.watchlists)
                    }

                    Button {
                        Task {
                            await refreshAll(forceRefresh: true)
                        }
                    } label: {
                        Label(L10n.Common.refresh, systemImage: "arrow.clockwise")
                    }
                } label: {
                    Image(systemName: AppIcon.Market.more)
                }
                .accessibilityLabel(L10n.Watchlists.actionsTitle)
            }
        }
        .task(id: marketContextID) {
            searchStore.syncRecentSymbols(app: app)

            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else {
                return
            }

            async let marketsLoad: Void = loadInitialOrRevalidate()
            async let searchLoad: Void = searchStore.handleContextAppearance(contextID: marketContextID, app: app)
            _ = await (marketsLoad, searchLoad)
            if !normalizedSearchQuery.isEmpty {
                searchStore.updateQuery(normalizedSearchQuery, app: app, immediate: true)
            }
        }
        .task(id: app.cachedMarketOverviewAt) {
            await refreshMarketDataAtNextBoundary()
        }
        .task(id: themesPollingID) {
            await pollInvestmentThemesWhileVisible()
        }
        .onDisappear {
            searchStore.onDisappear()
        }
        .refreshable {
            await refreshAll(forceRefresh: true)
        }
        .onChange(of: normalizedSearchQuery) { _, newValue in
            searchStore.updateQuery(newValue, app: app, immediate: false)
        }
        .onChange(of: isSearchPresented) { _, presented in
            if presented {
                searchStore.syncRecentSymbols(app: app)
            }
        }
        .onChange(of: app.favoriteMarketSymbolsError) { _, message in
            showErrorMessage(message)
        }
        .onChange(of: searchStore.lastCatalogErrorMessage) { _, _ in
            if let message = searchStore.consumeCatalogErrorMessage() {
                toastCenter.showErrorMessage(message)
            }
        }
    }

    @ViewBuilder
    private var marketDiscoveryContent: some View {
        if let overview {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                MarketStatusCard(
                    overview: overview,
                    referenceDate: context.date,
                    cachedAt: app.cachedMarketOverviewAt,
                    cacheIsStale: app.isMarketOverviewFromStaleCache
                )
            }

            if let temperature = app.cloudMarketTemperature {
                MarketTemperatureCard(temperature: temperature) {
                    isTemperatureDetailPresented = true
                }
            }

            AIMarketPulseCard(
                pulse: pulseSnapshot,
                cloud: app.cloudMarketPulse,
                updatedAt: app.investmentThemesUpdatedAt ?? app.cachedMarketOverviewAt,
                onSelectTheme: { slug in
                    openTheme(slug: slug)
                },
                onAskCopilot: {
                    copilotLaunch = MarketCopilotLaunchRequest(initialPrompt: nil)
                },
                onOpenDetail: {
                    isPulseDetailPresented = true
                },
                themeName: { slug in
                    app.investmentThemes.first(where: { $0.slug == slug })?.localizedName(locale: app.preferredLocale) ?? slug
                }
            )

            InvestmentThemesSection(
                themes: app.investmentThemes,
                heldCountBySlug: heldCountByThemeSlug,
                canLoadThemes: app.canLoadInvestmentThemes,
                isLoading: app.isLoadingInvestmentThemes,
                hasLoadedThemes: app.hasLoadedInvestmentThemes,
                errorMessage: app.investmentThemesError,
                sort: $themeShelfSort,
                onSelectTheme: { theme in
                    selectedThemeDestination = ThemeNavigationDestination(theme: theme)
                },
                onOpenDirectory: {
                    isThemesDirectoryPresented = true
                },
                onRetry: {
                    Task {
                        await loadInvestmentThemes(forceRefresh: true)
                    }
                },
                onConnectVicu: {
                    app.presentOAuthUpgradeSheet(reason: .aiTrading)
                }
            )

            PortfolioThemeLensCard(
                exposures: portfolioExposures,
                onSelectTheme: { theme in
                    selectedThemeDestination = ThemeNavigationDestination(theme: theme)
                }
            )
        } else if isLoading || !hasLoadError {
            MarketOverviewSkeleton()
        } else {
            ContentUnavailableView {
                Label(L10n.Markets.dataUnavailable, systemImage: AppIcon.Market.overviewEmpty)
            } description: {
                Text(L10n.Markets.pullToRefresh)
            } actions: {
                Button(L10n.Markets.retry) {
                    Task { await refreshAll(forceRefresh: true) }
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, minHeight: 260)
        }
    }

    private var favoriteSymbolSet: Set<String> {
        Set(app.favoriteMarketSymbols.map { $0.uppercased() })
    }

    private var ownedSymbolSet: Set<String> {
        Set(app.portfolio.positions.map { $0.symbol.uppercased() })
    }

    private func openTheme(slug: String) {
        if let theme = app.investmentThemes.first(where: { $0.slug == slug }) {
            selectedThemeDestination = ThemeNavigationDestination(theme: theme)
        } else {
            selectedThemeDestination = ThemeNavigationDestination(
                theme: InvestmentTheme(id: slug, slug: slug, name: slug)
            )
        }
    }

    private func handleCopilotDestination(_ destination: MarketCopilotActionDestination) {
        switch destination {
        case .theme(let slug):
            openTheme(slug: slug)
        case .asset(let symbol):
            openAssetDetail(symbol, recordRecent: false)
        }
    }

    private func handleSearchSubmit() {
        let trimmed = normalizedSearchQuery
        guard !trimmed.isEmpty else { return }

        let upper = trimmed.uppercased()
        if let exact = searchStore.results.first(where: { $0.symbol == upper }) {
            openAssetDetail(exact.symbol, recordRecent: true)
            return
        }
        searchStore.updateQuery(trimmed, app: app, immediate: true)
    }

    private func openAssetDetail(_ symbol: String, recordRecent: Bool) {
        let normalizedSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalizedSymbol.isEmpty else { return }

        if recordRecent {
            searchStore.recordRecentSelection(normalizedSymbol, app: app)
        }
        isSearchPresented = false
        selectedSymbolDestination = MarketAssetDestination(symbol: normalizedSymbol)
    }

    private func toggleFavorite(_ symbol: String) {
        Task {
            await app.toggleFavoriteMarketSymbol(symbol)
        }
    }

    private func loadInitialOrRevalidate() async {
        guard app.hasCredentials else {
            return
        }

        if app.cachedMarketOverview == nil || !app.hasLoadedFavoriteMarketSymbols {
            await app.hydrateCachedMarketsFromDisk()
        }
        if app.investmentThemes.isEmpty {
            await app.hydrateCachedThemesFromDisk()
        }

        await refreshAll(forceRefresh: false)
    }

    private func refreshAll(forceRefresh: Bool) async {
        async let overviewTask: Void = loadMarketData(forceRefresh: forceRefresh)
        async let themesTask: Void = loadInvestmentThemes(forceRefresh: forceRefresh)
        async let pulseTask: Void = app.fetchCloudMarketPulse(forceRefresh: forceRefresh)
        async let temperatureTask: Void = app.fetchCloudMarketTemperature(forceRefresh: forceRefresh)
        async let favoritesTask: Void = app.refreshFavoriteMarketSymbols(forceReload: forceRefresh)
        async let searchRefreshTask: Void = refreshSearchIfNeeded(forceRefresh: forceRefresh)
        _ = await (overviewTask, themesTask, pulseTask, temperatureTask, favoritesTask, searchRefreshTask)
    }

    private func loadInvestmentThemes(forceRefresh: Bool) async {
        guard app.canLoadInvestmentThemes else {
            return
        }
        do {
            _ = try await app.fetchInvestmentThemes(forceRefresh: forceRefresh)
        } catch where error.isRequestCancellation {
            return
        } catch {
            // Surface errors inside `InvestmentThemesSection` when cache is empty; avoid noisy duplicate toasts.
        }
    }

    private func refreshSearchIfNeeded(forceRefresh: Bool) async {
        guard forceRefresh else { return }
        await searchStore.refresh(app: app)
    }

    private func loadMarketData(forceRefresh: Bool) async {
        guard app.hasCredentials else {
            return
        }

        if app.cachedMarketOverview == nil {
            isLoading = true
        }
        hasLoadError = false
        defer { isLoading = false }

        do {
            _ = try await app.fetchMarketOverview(forceRefresh: forceRefresh)
        } catch where error.isRequestCancellation {
            return
        } catch {
            if app.cachedMarketOverview == nil {
                hasLoadError = true
            }
            toastCenter.showError(error, locale: app.appLanguage.locale)
        }
    }

    private var themesPollingID: String {
        guard app.hasCredentials, app.canLoadInvestmentThemes else {
            return "disabled"
        }
        return marketContextID
    }

    private func pollInvestmentThemesWhileVisible() async {
        guard app.hasCredentials, app.canLoadInvestmentThemes else {
            return
        }
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(20))
            } catch {
                return
            }
            guard !Task.isCancelled else {
                return
            }
            // The server rewrites the pulse every ten minutes in session. This
            // asks on every pass and the app model spaces the requests out, so
            // a pulse on screen is never more than a couple of minutes behind.
            async let themesTask: Void = loadInvestmentThemes(forceRefresh: true)
            async let pulseTask: Void = app.fetchCloudMarketPulse()
            async let temperatureTask: Void = app.fetchCloudMarketTemperature()
            _ = await (themesTask, pulseTask, temperatureTask)
        }
    }

    private func refreshMarketDataAtNextBoundary() async {
        guard let overview else {
            return
        }

        let snapshot = MarketSessionSnapshot.current(for: overview)
        guard let nextBoundary = snapshot.nextBoundary else {
            return
        }

        let delay = nextBoundary.timeIntervalSinceNow + 2
        guard delay > 0 else {
            await loadMarketData(forceRefresh: true)
            return
        }

        do {
            let cappedDelay = min(delay, 24 * 60 * 60)
            try await Task.sleep(nanoseconds: UInt64(cappedDelay * 1_000_000_000))
        } catch {
            return
        }

        guard !Task.isCancelled else {
            return
        }

        await loadMarketData(forceRefresh: true)
    }
}

private extension MarketsView {
    func showErrorMessage(_ message: String?) {
        guard let message else {
            return
        }

        toastCenter.showErrorMessage(message)
    }
}

private struct MarketCopilotLaunchRequest: Identifiable {
    let id = UUID()
    let initialPrompt: String?
}

private struct ThemeNavigationDestination: Identifiable, Hashable {
    let theme: InvestmentTheme
    var id: String { theme.slug }
}

private struct MarketSearchOverlayView: View {
    let normalizedQuery: String
    let isShowingResults: Bool
    let searchStore: MarketSearchStore
    let matchingThemes: [InvestmentTheme]
    let favoriteSymbols: Set<String>
    let ownedSymbols: Set<String>
    let onSelectScope: (MarketSearchScope) -> Void
    let onOpenTheme: (InvestmentTheme) -> Void
    let onOpenAsset: (String, Bool) -> Void
    let onRemoveRecent: (String) -> Void
    let onClearRecents: () -> Void
    let onChangePopularSort: (MarketMostActiveSort) -> Void
    let onExpandPopular: () -> Void
    let onToggleFavorite: (String) -> Void

    @Environment(\.locale) private var locale

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if isShowingResults {
                    if !matchingThemes.isEmpty {
                        matchingThemesCard
                    }

                    MarketSearchResultsView(
                        query: normalizedQuery,
                        store: searchStore,
                        favoriteSymbols: favoriteSymbols,
                        onSelectScope: onSelectScope,
                        onOpenAsset: { onOpenAsset($0, true) },
                        onToggleFavorite: onToggleFavorite
                    )
                } else {
                    MarketSearchLandingView(
                        store: searchStore,
                        favoriteSymbols: favoriteSymbols,
                        ownedSymbols: ownedSymbols,
                        onSelectRecent: { onOpenAsset($0, true) },
                        onRemoveRecent: onRemoveRecent,
                        onClearRecents: onClearRecents,
                        onChangePopularSort: onChangePopularSort,
                        onExpandPopular: onExpandPopular,
                        onSelectPopular: { onOpenAsset($0, false) },
                        onToggleFavorite: onToggleFavorite
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
            .padding(.top, AppTheme.Spacing.pageTop)
            .padding(.bottom, AppTheme.Spacing.pageBottom)
        }
        .scrollDismissesKeyboard(.interactively)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
    }

    private var matchingThemesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.Markets.themesTitle)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                let displayed = Array(matchingThemes.prefix(3))
                ForEach(Array(displayed.enumerated()), id: \.element.id) { index, theme in
                    Button {
                        onOpenTheme(theme)
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(theme.localizedName(locale: locale))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)

                                Text(theme.localizedDescription(locale: locale))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            if let quote = theme.quote {
                                Text(AppFormatter.signedPercent(quote.changeFraction))
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(quote.isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative)
                            }

                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if index < displayed.count - 1 {
                        Divider()
                            .padding(.leading, 14)
                    }
                }
            }
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
        }
    }
}

private struct MarketAssetDestination: Identifiable, Hashable {
    let symbol: String
    var id: String { symbol }
}

struct MarketStatusCard: View {
    let overview: MarketOverview
    @Environment(\.locale) private var locale
    var referenceDate = Date()
    var cachedAt: Date?
    var cacheIsStale = false
    var usesSkeletonStyle = false

    var body: some View {
        let intervals = MarketSessionSchedule.intervals(
            from: overview.calendar,
            overnightDays: overview.overnightCalendar
        )
        let snapshot = MarketSessionSnapshot.current(
            for: overview,
            intervals: intervals,
            now: referenceDate
        )
        let session = snapshot.session
        let timeline = Self.makeSessionTimeline(intervals: intervals, referenceDate: referenceDate)
        let nextTimeLabel: LocalizedStringKey = session == .closed ? L10n.Markets.nextOpen : L10n.Markets.nextClose
        let nextTime = MarketDateFormatter.shortDateTime(snapshot.nextBoundary) ?? AppFormatter.placeholder
        let sessionAccent = usesSkeletonStyle ? Color(.tertiarySystemFill) : session.tint

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Circle()
                    .fill(sessionAccent)
                    .frame(width: 9, height: 9)

                Text(session.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if session != .unknown {
                    NextMarketBoundaryBadge(label: nextTimeLabel, time: nextTime)
                }
            }

            MarketSessionTimelineView(
                timeline: timeline,
                selectedDate: nil,
                usesSkeletonStyle: usesSkeletonStyle
            )
            .frame(height: 22)

            if let cachedAt, cacheIsStale || referenceDate.timeIntervalSince(cachedAt) >= PageCachePolicy.marketOverview.freshTimeToLive {
                Text(L10n.format("markets.cached_as_of_format", locale: locale,
                                 cachedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale))))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            MarketIndexProxyPanel(overview: overview, session: session)
        }
        .padding(16)
        .background {
            RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
                .fill(AppTheme.ColorToken.groupedSurface)
        }
    }

    private static func makeSessionTimeline(
        intervals: [MarketSessionInterval],
        referenceDate: Date
    ) -> MarketSessionTimeline? {
        let targetInterval = MarketSessionSchedule.activeInterval(at: referenceDate, in: intervals)
            ?? intervals.first { $0.end > referenceDate }

        guard let targetInterval else {
            return nil
        }

        return MarketSessionTimeline(
            progress: MarketSessionSchedule.progress(for: targetInterval, in: intervals, at: referenceDate)
        )
    }
}

private struct NextMarketBoundaryBadge: View {
    let label: LocalizedStringKey
    let time: String

    var body: some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(time)
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
    }
}

enum MarketSession {
    case regular
    case preMarket
    case afterHours
    case overnight
    case closed
    case unknown

    static func session(forPhase phase: String?) -> MarketSession? {
        switch normalizedPhase(phase) {
        case "open":
            .regular
        case "pre_market", "premarket":
            .preMarket
        case "post_market", "postmarket", "after_hours":
            .afterHours
        case "overnight":
            .overnight
        case "closed", "close":
            .closed
        default:
            nil
        }
    }

    static func session(for kind: MarketSessionKind) -> MarketSession {
        switch kind {
        case .overnight:
            .overnight
        case .preMarket:
            .preMarket
        case .regular:
            .regular
        case .afterHours:
            .afterHours
        }
    }

    private static func normalizedPhase(_ phase: String?) -> String {
        phase?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_") ?? ""
    }

    var title: LocalizedStringKey {
        switch self {
        case .regular:
            L10n.Markets.open
        case .preMarket:
            L10n.Markets.preMarket
        case .afterHours:
            L10n.Markets.afterHours
        case .overnight:
            L10n.Markets.overnight
        case .unknown:
            "markets.session_unavailable"
        case .closed:
            L10n.Markets.closed
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .regular:
            L10n.Markets.regularSession
        case .preMarket, .afterHours, .overnight:
            L10n.Markets.extendedSession
        case .unknown:
            "markets.schedule_unavailable"
        case .closed:
            L10n.Markets.marketClosed
        }
    }

    var icon: String {
        switch self {
        case .regular:
            AppIcon.Market.regular
        case .preMarket:
            AppIcon.Market.preMarket
        case .afterHours:
            AppIcon.Market.afterHours
        case .overnight:
            AppIcon.Market.overnight
        case .closed, .unknown:
            AppIcon.Market.closed
        }
    }

    var tint: Color {
        switch self {
        case .regular:
            AppTheme.ColorToken.brand
        case .preMarket:
            AppTheme.ColorToken.brand
        case .afterHours:
            Color.orange
        case .overnight:
            Color.indigo
        case .closed, .unknown:
            AppTheme.ColorToken.icon
        }
    }
}

struct MarketSessionSnapshot {
    let session: MarketSession
    let nextBoundary: Date?

    static func current(for overview: MarketOverview, now referenceDate: Date = Date()) -> MarketSessionSnapshot {
        let intervals = MarketSessionSchedule.intervals(
            from: overview.calendar,
            overnightDays: overview.overnightCalendar
        )
        return current(for: overview, intervals: intervals, now: referenceDate)
    }

    static func current(
        for overview: MarketOverview,
        intervals: [MarketSessionInterval],
        now referenceDate: Date = Date()
    ) -> MarketSessionSnapshot {
        let nextClockOpen = AlpacaDateParser.date(overview.clock.nextOpen).flatMap { $0 > referenceDate ? $0 : nil }

        if let activeInterval = MarketSessionSchedule.activeInterval(at: referenceDate, in: intervals) {
            return MarketSessionSnapshot(
                session: MarketSession.session(for: activeInterval.session),
                nextBoundary: activeInterval.end
            )
        }

        if intervals.isEmpty {
            let clock = overview.clock
            if let clockDate = AlpacaDateParser.date(clock.timestamp),
               let session = MarketSession.session(forPhase: clock.phase) {
                let age = referenceDate.timeIntervalSince(clockDate)
                let boundary = clockBoundary(for: session, clock: clock)
                if age >= 0, let boundary, boundary > referenceDate {
                    return MarketSessionSnapshot(session: session, nextBoundary: boundary)
                }
                if abs(age) < PageCachePolicy.marketOverview.freshTimeToLive, boundary == nil {
                    return MarketSessionSnapshot(session: session, nextBoundary: nil)
                }
            }
            return MarketSessionSnapshot(session: .unknown, nextBoundary: nextClockOpen)
        }

        let nextOpen = intervals
            .filter { $0.start > referenceDate }
            .min { $0.start < $1.start }?
            .start
            ?? nextClockOpen

        return MarketSessionSnapshot(session: nextOpen == nil ? .unknown : .closed, nextBoundary: nextOpen)
    }

    private static func clockBoundary(for session: MarketSession, clock: AlpacaMarketClock) -> Date? {
        if let phaseEnd = AlpacaDateParser.date(clock.phaseUntil) { return phaseEnd }
        switch session {
        case .regular: return AlpacaDateParser.date(clock.nextClose)
        case .closed: return AlpacaDateParser.date(clock.nextOpen)
        default: return nil
        }
    }
}

struct MarketSymbolRow: View, Equatable {
    let item: MarketSymbolItem

    var body: some View {
        NavigationLink {
            AssetDetailView(symbol: item.symbol)
        } label: {
            HStack(spacing: 14) {
                SymbolLogoView(
                    symbol: item.symbol,
                    size: 38,
                    assetClass: item.assetClass,
                    assetName: item.companyName,
                    usesGlass: false
                )

                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: item.symbol)
                        .font(AppTypography.rowTitle.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(item.companyName)
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 5) {
                    Text(AppFormatter.money(item.price))
                        .font(AppTypography.rowValue)
                        .lineLimit(1)
                    Text(AppFormatter.signedPercent(item.percentChange))
                        .font(AppTypography.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(percentTint)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(minHeight: 62)
        .padding(.vertical, 12)
    }

    private var percentTint: Color {
        guard item.percentChange != nil else {
            return .secondary
        }

        return item.isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }
}

struct MarketSymbolItem: Identifiable, Equatable {
    let symbol: String
    let companyName: String
    let assetClass: String?
    let price: Double?
    let percentChange: Double?
    let isPositive: Bool

    var id: String {
        symbol
    }

    init(symbol: String, companyName: String? = nil, assetClass: String? = nil, price: Double?, percentChange: Double?, isPositive: Bool) {
        self.symbol = symbol
        self.companyName = AppFormatter.displayText(companyName)
        self.assetClass = assetClass
        self.price = price
        self.percentChange = percentChange
        self.isPositive = isPositive
    }

    init(activeSymbol: MarketActiveSymbol, assetClass: String? = nil) {
        self.symbol = activeSymbol.symbol
        self.companyName = AppFormatter.displayText(activeSymbol.companyName)
        self.assetClass = assetClass
        self.price = activeSymbol.price
        self.percentChange = activeSymbol.percentChange
        self.isPositive = activeSymbol.isPositive
    }

    init(activeSymbol: MarketActiveSymbol, companyName fallbackCompanyName: String?, assetClass: String? = nil) {
        self.symbol = activeSymbol.symbol
        self.companyName = AppFormatter.displayText(activeSymbol.companyName ?? fallbackCompanyName)
        self.assetClass = assetClass
        self.price = activeSymbol.price
        self.percentChange = activeSymbol.percentChange
        self.isPositive = activeSymbol.isPositive
    }

    init(indexQuote: MarketIndexQuote, companyName fallbackCompanyName: String?, assetClass: String? = nil) {
        self.symbol = indexQuote.symbol
        self.companyName = fallbackCompanyName ?? indexQuote.title
        self.assetClass = assetClass
        self.price = indexQuote.price
        self.percentChange = indexQuote.percentChange
        self.isPositive = indexQuote.isPositive
    }
}

private enum MarketDateFormatter {
    static func date(_ text: String?) -> Date? {
        AlpacaDateParser.date(text)
    }

    static func shortDateTime(_ date: Date?) -> String? {
        guard let date else {
            return nil
        }

        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

#Preview {
    NavigationStack {
        MarketsView()
            .environment(AppModel())
            .environment(AppToastCenter())
    }
}
