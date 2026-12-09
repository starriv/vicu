import SwiftUI

struct ThemesDirectoryView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @State private var searchText = ""
    @State private var sort: ThemeDirectorySort = .hot
    @State private var selectedTheme: InvestmentTheme?

    private var portfolioExposures: [String: PortfolioThemeExposure] {
        let list = app.services.marketIntelligence.computePortfolioExposures(
            positions: app.portfolio.positions,
            themes: app.investmentThemes,
            detailsBySlug: app.themeDetailsBySlug,
            currencyCode: app.portfolio.account?.currency ?? "USD"
        )
        return Dictionary(list.map { ($0.theme.slug, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var filteredThemes: [InvestmentTheme] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let intel = LocalMarketIntelligenceService()

        let matched = app.investmentThemes.filter { theme in
            guard !query.isEmpty else { return true }
            if theme.nameZh.lowercased().contains(query)
                || theme.name.lowercased().contains(query)
                || theme.descriptionZh.lowercased().contains(query)
                || theme.description.lowercased().contains(query)
                || theme.slug.lowercased().contains(query) {
                return true
            }
            let symbols = intel.resolvedMemberSymbols(for: theme, detailsBySlug: app.themeDetailsBySlug)
            return symbols.contains { $0.lowercased().contains(query) }
        }

        switch sort {
        case .hot:
            return matched
        case .gainers:
            return matched.sorted {
                ($0.quote?.changePercent ?? -.infinity) > ($1.quote?.changePercent ?? -.infinity)
            }
        case .losers:
            return matched.sorted {
                ($0.quote?.changePercent ?? .infinity) < ($1.quote?.changePercent ?? .infinity)
            }
        case .breadth:
            return matched.sorted {
                ($0.quote?.advancerRatio ?? -1) > ($1.quote?.advancerRatio ?? -1)
            }
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                Picker(L10n.Markets.themesSortLabel, selection: $sort) {
                    Text(L10n.Markets.themesSortHot).tag(ThemeDirectorySort.hot)
                    Text(L10n.Markets.themesSortGainers).tag(ThemeDirectorySort.gainers)
                    Text(L10n.Markets.themesSortLosers).tag(ThemeDirectorySort.losers)
                    Text(L10n.Markets.themesSortBreadth).tag(ThemeDirectorySort.breadth)
                }
                .pickerStyle(.segmented)
                .sensoryFeedback(.selection, trigger: sort)

                if filteredThemes.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                        .frame(maxWidth: .infinity, minHeight: 240)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(filteredThemes.enumerated()), id: \.element.id) { index, theme in
                            ThemeDirectoryRow(
                                theme: theme,
                                heldCount: portfolioExposures[theme.slug]?.matchedSymbols.count ?? 0,
                                locale: locale,
                                onTap: { selectedTheme = theme }
                            )

                            if index < filteredThemes.count - 1 {
                                Divider()
                                    .padding(.leading, 16)
                                    .opacity(0.6)
                            }
                        }
                    }
                    .background(
                        AppTheme.ColorToken.groupedSurface,
                        in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
                    )
                }
            }
            .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
            .padding(.top, 12)
            .padding(.bottom, AppTheme.Spacing.pageBottom)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .navigationTitle(L10n.Markets.themesTitle)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: Text(L10n.Markets.themesSearchPrompt)
        )
        .navigationDestination(item: $selectedTheme) { theme in
            ThemeDetailView(theme: theme)
        }
        .refreshable {
            _ = try? await app.fetchInvestmentThemes(forceRefresh: true)
        }
        .task(id: app.canBrowseMarkets) {
            guard app.canBrowseMarkets else { return }
            await app.followThemeQuotes()
        }
    }
}

private struct ThemeDirectoryRow: View {
    let theme: InvestmentTheme
    let heldCount: Int
    let locale: Locale
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(theme.localizedName(locale: locale))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            Text(L10n.format("markets.themes_member_count_format", locale: locale, theme.memberCount))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)

                            if heldCount > 0 {
                                Text(L10n.format("markets.themes_held_badge_format", locale: locale, heldCount))
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(AppTheme.ColorToken.brandText)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(AppTheme.ColorToken.brand.opacity(0.12), in: Capsule())
                            }
                        }

                        let description = theme.localizedDescription(locale: locale)
                        if !description.isEmpty {
                            Text(description)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .trailing, spacing: 3) {
                        if let quote = theme.quote {
                            Text(AppFormatter.signedPercent(quote.changeFraction))
                                .font(.subheadline.weight(.bold).monospacedDigit())
                                .foregroundStyle(quote.isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative)
                            Text(L10n.format("markets.themes_breadth_format", locale: locale, quote.advancers, quote.decliners))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        } else {
                            Text(AppFormatter.placeholder)
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                ThemeBreadthBar(quote: theme.quote, height: 3)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}
