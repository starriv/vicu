import RxSwift
import SwiftUI

struct ThemeDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    let initialTheme: InvestmentTheme

    @State private var detail: InvestmentThemeDetail?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var memberSort: ThemeMemberSort = .editorial
    @State private var isCopilotPresented = false
    @State private var copilotInitialPrompt: String?
    @State private var selectedSymbolDestination: String?
    @State private var realtimeDisposeBag = DisposeBag()
    /// True while the server's news-grounded brief has not arrived yet.
    @State private var isAwaitingCloudBrief = true

    init(theme: InvestmentTheme) {
        self.initialTheme = theme
    }

    private var activeTheme: InvestmentTheme {
        detail?.theme ?? app.investmentThemes.first(where: { $0.slug == initialTheme.slug }) ?? initialTheme
    }

    private var activeQuote: ThemeQuoteSummary? {
        detail?.recomputedQuoteSummary() ?? activeTheme.quote
    }

    private var heldSymbolsSet: Set<String> {
        Set(app.portfolio.positions.map { $0.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() })
    }

    private var matchedPortfolioExposure: PortfolioThemeExposure? {
        let exposures = app.services.marketIntelligence.computePortfolioExposures(
            positions: app.portfolio.positions,
            themes: [activeTheme],
            detailsBySlug: detail.map { [$0.theme.slug: $0] } ?? app.themeDetailsBySlug
        )
        return exposures.first
    }

    private var sortedMembers: [ThemeMember] {
        guard let members = detail?.members else { return [] }
        switch memberSort {
        case .editorial:
            return members
        case .gainers:
            return members.sorted {
                ($0.quote?.changePercent ?? -.infinity) > ($1.quote?.changePercent ?? -.infinity)
            }
        case .losers:
            return members.sorted {
                ($0.quote?.changePercent ?? .infinity) < ($1.quote?.changePercent ?? .infinity)
            }
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                heroSummaryCard

                if let detail {
                    aiThemeBriefCard(detail: detail)
                    membersSection(members: sortedMembers)
                } else if isLoading {
                    membersSkeletonCard
                } else if let errorMessage {
                    ContentUnavailableView {
                        Label(L10n.Markets.themesLoadFailed, systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button(L10n.Markets.retry) {
                            Task { await loadDetail(forceRefresh: true) }
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, minHeight: 220)
                }
            }
            .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
            .padding(.top, 12)
            .padding(.bottom, AppTheme.Spacing.pageBottom)
        }
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .navigationTitle(activeTheme.localizedName(locale: locale))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    copilotInitialPrompt = nil
                    isCopilotPresented = true
                } label: {
                    Image(systemName: AppIcon.Intelligence.copilot)
                }
                .accessibilityLabel(L10n.Markets.copilotTitle)
            }
        }
        .navigationDestination(item: $selectedSymbolDestination) { symbol in
            AssetDetailView(symbol: symbol)
        }
        .sheet(isPresented: $isCopilotPresented) {
            let exposures = app.services.marketIntelligence.computePortfolioExposures(
                positions: app.portfolio.positions,
                themes: app.investmentThemes,
                detailsBySlug: app.themeDetailsBySlug
            )
            let pulse = app.services.marketIntelligence.buildPulse(
                overview: app.cachedMarketOverview,
                themes: app.investmentThemes,
                exposures: exposures,
                locale: locale
            )
            MarketAICopilotSheet(
                overview: app.cachedMarketOverview,
                themes: app.investmentThemes,
                focusedTheme: detail,
                exposures: exposures,
                pulse: pulse,
                initialPrompt: copilotInitialPrompt,
                onSelectDestination: { destination in
                    isCopilotPresented = false
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(220))
                        if case .asset(let symbol) = destination {
                            selectedSymbolDestination = symbol
                        }
                    }
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .task(id: initialTheme.slug) {
            if detail == nil {
                detail = await app.hydrateCachedThemeDetailFromDisk(slug: initialTheme.slug)
            }
            async let briefLoop: Void = runThemeBriefRefreshLoop(slug: initialTheme.slug)
            await loadDetail(forceRefresh: false)
            bindRealtimeIfPossible()
            await briefLoop
        }
        .onDisappear {
            realtimeDisposeBag = DisposeBag()
        }
        .refreshable {
            async let briefLoad: CloudThemeBrief? = app.fetchCloudThemeBrief(slug: initialTheme.slug, forceRefresh: true)
            await loadDetail(forceRefresh: true)
            _ = await briefLoad
        }
    }

    private var heroSummaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(sessionMetaLine)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)

                    Text(activeQuote.map { AppFormatter.signedPercent($0.changeFraction) } ?? AppFormatter.placeholder)
                        .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(heroChangeTint)
                        .contentTransition(.numericText())
                        .animation(.easeOut(duration: 0.16), value: activeQuote?.changePercent)
                }

                Spacer(minLength: 8)

                if let quote = activeQuote {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(L10n.format("markets.themes_breadth_format", locale: locale, quote.advancers, quote.decliners))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.primary)

                        Text("\(quote.quotedCount)/\(max(quote.memberCount, activeTheme.memberCount))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            ThemeBreadthBar(quote: activeQuote, height: 5)

            let description = activeTheme.localizedDescription(locale: locale)
            if !description.isEmpty {
                Text(description)
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let exposure = matchedPortfolioExposure {
                HStack(spacing: 8) {
                    Text(L10n.Markets.themeHeldPrefix)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(exposure.matchedSymbols.prefix(4).joined(separator: " · "))
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Text(AppFormatter.percent(exposure.portfolioWeightFraction))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(AppTheme.ColorToken.brandText)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    Color(.tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }
        }
        .padding(16)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }

    /// Keeps the brief current while the screen is open. The server writes
    /// briefs on a schedule and reports when the next one is due, so this
    /// polls quickly only while a brief is known to be on its way (none yet,
    /// a new session, or a slot that has just passed) and otherwise sleeps
    /// until shortly after the next scheduled write.
    private func runThemeBriefRefreshLoop(slug: String) async {
        var pendingAttempts = 0
        var awaitedSlotAt: Date?
        while !Task.isCancelled {
            let brief = await app.fetchCloudThemeBrief(slug: slug, forceRefresh: true)
            let quote = detail?.recomputedQuoteSummary() ?? activeTheme.quote
            let pending = ThemeBriefRefreshPolicy.isPending(
                brief: brief,
                quoteSessionDateISO: quote?.sessionDateISO,
                awaitedSlotAt: awaitedSlotAt
            )
            let limit = ThemeBriefRefreshPolicy.pendingAttemptLimit(brief: brief)
            if brief != nil || pendingAttempts + 1 >= limit {
                isAwaitingCloudBrief = false
            }
            if pending, pendingAttempts < limit {
                pendingAttempts += 1
                try? await Task.sleep(for: .seconds(ThemeBriefRefreshPolicy.pendingInterval))
                continue
            }
            // Either the brief is current, or the expected one did not arrive
            // (a failed or skipped generation): keep what is held until the next slot.
            pendingAttempts = 0
            awaitedSlotAt = nil
            let nextUpdateAt = brief?.nextUpdateAt
            try? await Task.sleep(for: .seconds(ThemeBriefRefreshPolicy.idleDelay(brief: brief, now: Date())))
            if let nextUpdateAt, Date() >= nextUpdateAt {
                awaitedSlotAt = nextUpdateAt
            }
        }
    }

    /// The server brief when one exists, even from an earlier session: its
    /// slot and time are shown, and the server rewrites it on the first request
    /// of a new session. The price-only local line is only a stand-in until
    /// the first server brief arrives.
    private func resolvedBrief(detail: InvestmentThemeDetail) -> (brief: ThemeBriefSnapshot, isCloud: Bool) {
        if let cloud = app.cloudThemeBriefsBySlug[detail.theme.slug] {
            return (cloud.toBriefSnapshot(locale: locale), true)
        }
        return (app.services.marketIntelligence.buildThemeBrief(detail: detail, locale: locale), false)
    }

    private func briefSlotLabel(_ slot: ThemeBriefSlot) -> LocalizedStringKey {
        switch slot {
        case .preMarket: L10n.Markets.themeBriefSlotPreMarket
        case .intraday: L10n.Markets.themeBriefSlotIntraday
        case .postMarket: L10n.Markets.themeBriefSlotPostMarket
        }
    }

    private func briefAnalysisLabel(for brief: ThemeBriefSnapshot) -> LocalizedStringKey {
        switch brief.mode {
        case .move:
            (brief.changePercent ?? 0) < 0 ? L10n.Markets.themeBriefWhyDown : L10n.Markets.themeBriefWhyUp
        case .summary:
            L10n.Markets.themeBriefSummary
        }
    }

    private func aiThemeBriefCard(detail: InvestmentThemeDetail) -> some View {
        let resolved = resolvedBrief(detail: detail)
        let brief = resolved.brief

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label {
                    Text(L10n.Markets.themeBriefTitle)
                        .font(.caption.weight(.semibold))
                } icon: {
                    Image(systemName: AppIcon.Intelligence.copilot)
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(AppTheme.ColorToken.brandText)

                Spacer(minLength: 8)

                Button {
                    let name = detail.theme.localizedName(locale: locale)
                    copilotInitialPrompt = L10n.format("markets.intel.prompt_compare_members", locale: locale, "\(name)")
                    isCopilotPresented = true
                } label: {
                    HStack(spacing: 3) {
                        Text(L10n.Markets.themeCompareMembers)
                            .font(.caption.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(AppTheme.ColorToken.brandText)
                }
                .buttonStyle(.plain)
            }

            Text(brief.headline)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            if let analysis = brief.analysis {
                VStack(alignment: .leading, spacing: 6) {
                    briefRow(label: briefAnalysisLabel(for: brief), text: analysis)
                    if let watch = brief.watch {
                        briefRow(label: L10n.Markets.themeBriefWatch, text: watch)
                    }
                }
            } else if !resolved.isCloud && isAwaitingCloudBrief {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(L10n.Markets.themeBriefPending)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if resolved.isCloud, !brief.sources.isEmpty || brief.generatedAt != nil {
                briefSourcesFooter(brief: brief)
            }
        }
        .padding(16)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
        .animation(.easeOut(duration: 0.15), value: brief)
    }

    private func briefSourcesFooter(brief: ThemeBriefSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(brief.sources.prefix(2)), id: \.self) { source in
                let line = Text(source.headline)
                    .font(.caption2)
                    .lineLimit(1)
                if let url = source.url {
                    Link(destination: url) {
                        HStack(spacing: 4) {
                            Image(systemName: "newspaper")
                                .font(.caption2)
                                .accessibilityHidden(true)
                            line
                        }
                        .foregroundStyle(.secondary)
                        .frame(minHeight: 24, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                } else {
                    line.foregroundStyle(.secondary)
                }
            }
            if let generatedAt = brief.generatedAt {
                HStack(spacing: 6) {
                    if let slot = brief.slot {
                        Text(briefSlotLabel(slot))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    Text(L10n.format("markets.theme.brief_updated_format", locale: locale, generatedAt.formatted(.relative(presentation: .named))))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func briefRow(label: LocalizedStringKey, text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func membersSection(members: [ThemeMember]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(L10n.format("markets.theme_members_header_format", locale: locale, members.count))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                Picker(L10n.Markets.themesSortLabel, selection: $memberSort) {
                    Text(L10n.Markets.themesSortFeatured).tag(ThemeMemberSort.editorial)
                    Text(L10n.Markets.themesSortGainers).tag(ThemeMemberSort.gainers)
                    Text(L10n.Markets.themesSortLosers).tag(ThemeMemberSort.losers)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 180)
                .sensoryFeedback(.selection, trigger: memberSort)
            }

            VStack(spacing: 0) {
                ForEach(Array(members.enumerated()), id: \.element.id) { index, member in
                    ThemeMemberRow(
                        member: member,
                        isHeld: heldSymbolsSet.contains(member.symbol)
                    )

                    if index < members.count - 1 {
                        Divider()
                            .padding(.leading, 64)
                            .opacity(0.6)
                    }
                }
            }
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
            )

            Text(L10n.Markets.themeAlpacaVerifiedFootnote)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 4)
        }
    }

    private var membersSkeletonCard: some View {
        VStack(spacing: 0) {
            ForEach(0..<5, id: \.self) { index in
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(.secondarySystemFill))
                        .frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 6) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color(.secondarySystemFill))
                            .frame(width: 64, height: 14)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color(.tertiarySystemFill))
                            .frame(width: 140, height: 11)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 6) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color(.secondarySystemFill))
                            .frame(width: 60, height: 14)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color(.tertiarySystemFill))
                            .frame(width: 44, height: 11)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                if index < 4 {
                    Divider()
                        .padding(.leading, 64)
                        .opacity(0.6)
                }
            }
        }
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
        .redacted(reason: .placeholder)
        .allowsHitTesting(false)
    }

    private var sessionMetaLine: String {
        let equalWeight = L10n.format("markets.theme_equal_weight_label", locale: locale)
        if let dateISO = activeQuote?.sessionDateISO, !dateISO.isEmpty {
            return "\(equalWeight) · \(dateISO)"
        }
        return equalWeight
    }

    private var heroChangeTint: Color {
        guard let quote = activeQuote else { return .secondary }
        return quote.isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }

    private func loadDetail(forceRefresh: Bool) async {
        if detail == nil {
            isLoading = true
        }
        errorMessage = nil
        defer { isLoading = false }

        do {
            detail = try await app.fetchInvestmentThemeDetail(slug: initialTheme.slug, forceRefresh: forceRefresh)
        } catch where error.isRequestCancellation {
            return
        } catch {
            if detail == nil {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func bindRealtimeIfPossible() {
        guard app.hasCredentials, let members = detail?.members, !members.isEmpty else {
            return
        }

        let symbols = members.map(\.symbol)
        let feed: AlpacaMarketDataFeed = if let overview = app.cachedMarketOverview,
                                            MarketSessionSnapshot.current(for: overview).session == .overnight {
            .overnight
        } else {
            .iex
        }

        do {
            let stream = try app.streamAssetMarketData(
                symbols: symbols,
                feed: feed,
                channels: [.trades]
            )
            let bag = DisposeBag()
            stream
                .buffer(timeSpan: .milliseconds(1_000), count: 256, scheduler: MainScheduler.instance)
                .observe(on: MainScheduler.instance)
                .subscribe(
                    onNext: { [self] events in
                        applyRealtimeEvents(events)
                    },
                    onError: { _ in }
                )
                .disposed(by: bag)
            realtimeDisposeBag = bag
        } catch {
            realtimeDisposeBag = DisposeBag()
        }
    }

    private func applyRealtimeEvents(_ events: [AssetRealtimeEvent]) {
        guard let currentDetail = detail, !events.isEmpty else { return }

        var latestPriceBySymbol: [String: Double] = [:]
        for event in events {
            switch event {
            case .trade(let trade):
                if let price = trade.price, price.isFinite, price > 0 {
                    latestPriceBySymbol[trade.symbol.uppercased()] = price
                }
            case .quote:
                // Bid/ask is not a traded price: IEX quotes are often wide, stale or one-sided,
                // and a midpoint would distort every member's change against previous close.
                continue
            case .minuteBar(let bar), .updatedBar(let bar), .dailyBar(let bar):
                if let close = bar.close, close.isFinite, close > 0 {
                    latestPriceBySymbol[bar.symbol.uppercased()] = close
                }
            case .connection, .status:
                continue
            }
        }

        guard !latestPriceBySymbol.isEmpty else { return }

        let now = Date()
        var didChange = false
        let updatedMembers = currentDetail.members.map { member -> ThemeMember in
            guard let newPrice = latestPriceBySymbol[member.symbol] else {
                return member
            }
            if member.quote?.price == newPrice {
                return member
            }
            didChange = true
            return member.updating(price: newPrice, asOf: now)
        }

        if didChange {
            let nextDetail = InvestmentThemeDetail(theme: currentDetail.theme, members: updatedMembers)
            detail = nextDetail
            if let recomputed = nextDetail.recomputedQuoteSummary() {
                app.updateLiveThemeQuote(slug: currentDetail.theme.slug, quote: recomputed)
            }
        }
    }
}

private enum ThemeMemberSort: String, CaseIterable, Identifiable {
    case editorial
    case gainers
    case losers

    var id: String { rawValue }
}

private struct ThemeMemberRow: View {
    let member: ThemeMember
    let isHeld: Bool

    var body: some View {
        NavigationLink {
            AssetDetailView(symbol: member.symbol)
        } label: {
            HStack(spacing: 12) {
                SymbolLogoView(
                    symbol: member.symbol,
                    size: 38,
                    assetClass: "us_equity",
                    assetName: member.name,
                    usesGlass: false
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: member.symbol)
                            .font(AppTypography.rowTitle.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if isHeld {
                            Text(L10n.Markets.themeHeldBadge)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(AppTheme.ColorToken.brandText)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(AppTheme.ColorToken.brand.opacity(0.12), in: Capsule())
                        }
                    }

                    Text(member.name)
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if let note = member.trimmedNote {
                        Text(note)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 4) {
                    Text(AppFormatter.money(member.quote?.price))
                        .font(AppTypography.rowValue)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(member.quote.map { AppFormatter.signedPercent($0.changeFraction) } ?? AppFormatter.placeholder)
                        .font(AppTypography.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(changeTint)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private var changeTint: Color {
        guard let quote = member.quote else { return .secondary }
        return quote.isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }
}
