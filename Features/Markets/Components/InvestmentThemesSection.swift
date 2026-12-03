import SwiftUI

struct ThemeBreadthBar: View {
    let quote: ThemeQuoteSummary?
    var height: CGFloat = 3.5

    var body: some View {
        GeometryReader { geometry in
            let totalWidth = geometry.size.width
            if let quote, quote.totalBreadthCount > 0 {
                let gap: CGFloat = 1.5
                let segments = [
                    (ratio: quote.advancerRatio, color: AppTheme.ColorToken.positive),
                    (ratio: quote.unchangedRatio, color: Color(.tertiaryLabel)),
                    (ratio: quote.declinerRatio, color: AppTheme.ColorToken.negative)
                ].filter { $0.ratio > 0 }
                let usableWidth = max(totalWidth - gap * CGFloat(max(segments.count - 1, 0)), 0)

                HStack(spacing: gap) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                        RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                            .fill(segment.color)
                            .frame(width: max(usableWidth * segment.ratio, 2))
                    }
                }
            } else {
                Capsule()
                    .fill(Color(.tertiarySystemFill))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct InvestmentThemesSection: View {
    let themes: [InvestmentTheme]
    let heldCountBySlug: [String: Int]
    let canLoadThemes: Bool
    let isLoading: Bool
    let hasLoadedThemes: Bool
    let errorMessage: String?
    @Binding var sort: ThemeShelfSort
    let onSelectTheme: (InvestmentTheme) -> Void
    let onOpenDirectory: () -> Void
    let onRetry: () -> Void
    let onConnectVicu: () -> Void

    @Environment(\.locale) private var locale

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if !canLoadThemes {
                oauthConnectCard
            } else if themes.isEmpty && (isLoading || (!hasLoadedThemes && errorMessage == nil)) {
                skeletonGrid
            } else if themes.isEmpty, let errorMessage {
                errorCard(message: errorMessage)
            } else if themes.isEmpty {
                emptyCard
            } else {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(displayedThemes) { theme in
                        InvestmentThemeCard(
                            theme: theme,
                            heldCount: heldCountBySlug[theme.slug] ?? 0,
                            locale: locale,
                            onTap: { onSelectTheme(theme) }
                        )
                    }
                }
            }
        }
    }

    private var displayedThemes: [InvestmentTheme] {
        let sorted: [InvestmentTheme]
        switch sort {
        case .gainers:
            sorted = themes.sorted {
                ($0.quote?.changePercent ?? -.infinity) > ($1.quote?.changePercent ?? -.infinity)
            }
        case .losers:
            sorted = themes.sorted {
                ($0.quote?.changePercent ?? .infinity) < ($1.quote?.changePercent ?? .infinity)
            }
        case .featured:
            sorted = themes
        }
        return Array(sorted.prefix(6))
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(L10n.Markets.themesTitle)
                .font(.headline)
                .foregroundStyle(.primary)

            if canLoadThemes && !themes.isEmpty {
                HStack(spacing: 2) {
                    ForEach(ThemeShelfSort.allCases) { option in
                        let isSelected = sort == option
                        Button {
                            withAnimation(.easeOut(duration: 0.15)) {
                                sort = option
                            }
                        } label: {
                            Text(sortTitle(for: option))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(isSelected ? Color(.systemBackground) : .secondary)
                                .padding(.horizontal, 9)
                                .frame(height: 24)
                                .background(
                                    isSelected ? Color.primary : Color.clear,
                                    in: Capsule()
                                )
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(2)
                .background(Color(.tertiarySystemFill), in: Capsule())
                .sensoryFeedback(.selection, trigger: sort)
            }

            Spacer(minLength: 4)

            if canLoadThemes && !themes.isEmpty {
                Button(action: onOpenDirectory) {
                    HStack(spacing: 3) {
                        Text(L10n.format("markets.themes_all_format", locale: locale, themes.count))
                            .font(.subheadline.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(AppTheme.ColorToken.brandText)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func sortTitle(for option: ThemeShelfSort) -> LocalizedStringKey {
        switch option {
        case .gainers:
            L10n.Markets.themesSortGainers
        case .losers:
            L10n.Markets.themesSortLosers
        case .featured:
            L10n.Markets.themesSortFeatured
        }
    }

    private var oauthConnectCard: some View {
        HStack(spacing: 12) {
            Image(systemName: AppIcon.Alpaca.oauth)
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppTheme.ColorToken.brandText)
                .frame(width: 32)

            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.Markets.themesConnectTitle)
                    .font(AppTypography.detail.weight(.semibold))
                    .foregroundStyle(.primary)

                Text(L10n.Markets.themesConnectSubtitle)
                    .font(AppTypography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button(action: onConnectVicu) {
                Text(L10n.VicuOAuth.copilotUpgradeBannerAction)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(.systemBackground))
                    .padding(.horizontal, 12)
                    .frame(minHeight: 32)
                    .background(Color.primary, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }

    private var skeletonGrid: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(0..<4, id: \.self) { idx in
                InvestmentThemeCard(
                    theme: InvestmentTheme(
                        id: "placeholder-\(idx)",
                        slug: "placeholder-\(idx)",
                        name: "AI Infrastructure",
                        nameZh: "投资主题占位",
                        memberCount: 7,
                        quote: ThemeQuoteSummary(
                            changePercent: 1.25,
                            advancers: 5,
                            decliners: 2,
                            unchanged: 0,
                            quotedCount: 7,
                            memberCount: 7,
                            sessionDateISO: nil,
                            priceAsOf: nil,
                            updatedAt: nil
                        )
                    ),
                    heldCount: 0,
                    locale: locale,
                    isPlaceholder: true,
                    onTap: {}
                )
                .redacted(reason: .placeholder)
                .allowsHitTesting(false)
            }
        }
    }

    private var emptyCard: some View {
        VStack(spacing: 10) {
            Image(systemName: AppIcon.Market.overviewEmpty)
                .font(.title3)
                .foregroundStyle(.secondary)

            Text(L10n.Markets.themesEmpty)
                .font(AppTypography.detail.weight(.medium))
                .foregroundStyle(.secondary)

            Button(L10n.Markets.retry, action: onRetry)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }

    private func errorCard(message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.title3)
                .foregroundStyle(.secondary)

            Text(L10n.Markets.themesLoadFailed)
                .font(AppTypography.detail.weight(.semibold))
                .foregroundStyle(.primary)

            Text(message)
                .font(AppTypography.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)

            Button(L10n.Markets.retry, action: onRetry)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }
}

struct InvestmentThemeCard: View {
    let theme: InvestmentTheme
    let heldCount: Int
    let locale: Locale
    var isPlaceholder: Bool = false
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 6) {
                    Text(theme.localizedName(locale: locale))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.88)

                    Spacer(minLength: 4)

                    if heldCount > 0 {
                        Text(L10n.format("markets.themes_held_badge_format", locale: locale, heldCount))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(.tertiarySystemFill), in: Capsule())
                    }
                }

                Text(changeText)
                    .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(changeTint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.16), value: theme.quote?.changePercent)

                VStack(alignment: .leading, spacing: 4) {
                    ThemeBreadthBar(quote: isPlaceholder ? nil : theme.quote, height: 3.5)

                    HStack(spacing: 4) {
                        Text(breadthLabel)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        Text(countLabel)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private var changeText: String {
        guard let quote = theme.quote else {
            return AppFormatter.placeholder
        }
        return AppFormatter.signedPercent(quote.changeFraction)
    }

    private var changeTint: Color {
        if isPlaceholder {
            return .secondary
        }
        guard let quote = theme.quote else {
            return .secondary
        }
        return quote.isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }

    private var breadthLabel: String {
        guard let quote = theme.quote, quote.totalBreadthCount > 0 else {
            return AppFormatter.placeholder
        }
        return L10n.format("markets.themes_breadth_format", locale: locale, quote.advancers, quote.decliners)
    }

    private var countLabel: String {
        if let quote = theme.quote, quote.isPartialQuote {
            return "\(quote.quotedCount)/\(quote.memberCount)"
        }
        return L10n.format("markets.themes_member_count_format", locale: locale, theme.memberCount)
    }
}
