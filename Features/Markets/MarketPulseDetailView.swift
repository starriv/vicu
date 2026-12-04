import SwiftUI

/// The full market pulse: the read, the indices and flows it was written
/// against, the leading and lagging themes with their reasons, the news that
/// matters and what comes next. Pushed from the pulse card on the Markets tab;
/// reads the pulse from the app model so a rewrite shows up in place.
struct MarketPulseDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    let onAskCopilot: () -> Void

    private var pulse: CloudMarketPulse? { app.cloudMarketPulse }

    private var themesBySlug: [String: InvestmentTheme] {
        Dictionary(app.investmentThemes.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        ScrollView {
            if let pulse {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.section) {
                    header(pulse)

                    if let points = pulse.points, !points.isEmpty {
                        section(L10n.Markets.pulseSectionPoints) {
                            MarketPulsePointList(points: points)
                                .padding(16)
                        }
                    }

                    if let indices = pulse.indices, !indices.isEmpty {
                        section(L10n.Markets.pulseSectionIndices) {
                            rows(indices) { index in
                                MarketPulseIndexRow(index: index)
                            }
                        }
                    }

                    themeNotes(L10n.Markets.pulseSectionLeaders, pulse.leaders)
                    themeNotes(L10n.Markets.pulseSectionLaggards, pulse.laggards)
                    themeFlows(L10n.Markets.pulseSectionInflows, pulse.inflows)
                    themeFlows(L10n.Markets.pulseSectionOutflows, pulse.outflows)

                    if let news = pulse.news, !news.isEmpty {
                        section(L10n.Markets.pulseSectionNews) {
                            rows(news) { item in
                                MarketPulseNewsRow(item: item)
                            }
                        }
                    }

                    let watch = pulse.localizedWatch(locale: locale)
                    if !watch.isEmpty {
                        section(L10n.Markets.pulseSectionWatch) {
                            rows(watch) { item in
                                Text(item)
                                    .font(.callout)
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)
                            }
                        }
                    }

                    askCopilotRow

                    Text(L10n.Markets.themeBriefDisclaimer)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                .padding(.top, AppTheme.Spacing.pageTop)
                .padding(.bottom, AppTheme.Spacing.pageBottom)
            } else {
                ContentUnavailableView(
                    L10n.Markets.pulseUnavailable,
                    systemImage: AppIcon.Intelligence.copilot
                )
                .frame(maxWidth: .infinity, minHeight: 280)
            }
        }
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .navigationTitle(L10n.Markets.pulseTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .refreshable {
            await app.fetchCloudMarketPulse(forceRefresh: true)
        }
        .task {
            // The Markets tab stops polling while this screen covers it, so
            // keep the pulse current from here.
            while !Task.isCancelled {
                await app.fetchCloudMarketPulse()
                let delay = AppModel.nextMarketIntelPollDelay(since: app.cloudMarketPulseUpdatedAt)
                do {
                    try await Task.sleep(for: .seconds(delay))
                } catch {
                    return
                }
            }
        }
    }

    private func header(_ pulse: CloudMarketPulse) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(pulse.localizedSummary(locale: locale))
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            ThemeBriefMetaLine(slot: pulse.slot, generatedAt: pulse.generatedAt)

            if pulse.totalThemes > 0 {
                Text(L10n.format("markets.pulse.breadth_format", locale: locale, pulse.risingThemes, pulse.totalThemes))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Themes

    private func themeName(_ slug: String) -> String {
        themesBySlug[slug]?.localizedName(locale: locale) ?? slug
    }

    private func theme(_ slug: String) -> InvestmentTheme {
        themesBySlug[slug] ?? InvestmentTheme(id: slug, slug: slug, name: slug)
    }

    @ViewBuilder
    private func themeNotes(_ title: LocalizedStringKey, _ notes: [MarketPulseThemeNote]?) -> some View {
        if let notes, !notes.isEmpty {
            section(title) {
                rows(notes) { note in
                    NavigationLink {
                        ThemeDetailView(theme: theme(note.slug))
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(themeName(note.slug))
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)

                                Spacer(minLength: 8)

                                // The live change when the theme is loaded;
                                // what the pulse was written against otherwise.
                                let change = themesBySlug[note.slug]?.quote?.changeFraction ?? note.changePercent / 100
                                Text(AppFormatter.signedPercent(change))
                                    .font(.callout.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(tint(change))

                                disclosureChevron
                            }

                            if let reason = note.reason(locale: locale) {
                                Text(reason)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    @ViewBuilder
    private func themeFlows(_ title: LocalizedStringKey, _ flows: [MarketPulseThemeFlow]?) -> some View {
        if let flows, !flows.isEmpty {
            section(title) {
                rows(flows) { flow in
                    NavigationLink {
                        ThemeDetailView(theme: theme(flow.slug))
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(themeName(flow.slug))
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            Spacer(minLength: 8)

                            Text(AppFormatter.signedCompactMoney(flow.netInflow))
                                .font(.callout.weight(.medium).monospacedDigit())
                                .foregroundStyle(.primary)

                            disclosureChevron
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var disclosureChevron: some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    private func tint(_ change: Double) -> Color {
        if change > 0 { return AppTheme.ColorToken.positive }
        if change < 0 { return AppTheme.ColorToken.negative }
        return .secondary
    }

    private var askCopilotRow: some View {
        Button(action: onAskCopilot) {
            HStack(spacing: 8) {
                Image(systemName: AppIcon.Intelligence.copilot)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.ColorToken.brandText)
                    .accessibilityHidden(true)

                Text(L10n.Markets.pulseAskCopilot)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                disclosureChevron
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Sections

    private func section(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.group) {
            AppSectionHeader(title)
                .accessibilityAddTraits(.isHeader)

            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    AppTheme.ColorToken.groupedSurface,
                    in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
                )
        }
    }

    private func rows<Item>(_ items: [Item], @ViewBuilder row: @escaping (Item) -> some View) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                row(item)
                if index < items.count - 1 {
                    Divider()
                        .padding(.leading, 16)
                        .opacity(0.6)
                }
            }
        }
    }
}

/// One broad index: its change, where it stands against its 20-day average
/// and the session's net capital flow.
private struct MarketPulseIndexRow: View {
    let index: MarketPulseIndex

    private var title: String {
        switch index.symbol {
        case "SPY": "S&P 500"
        case "QQQ": "Nasdaq 100"
        case "DIA": "Dow Jones"
        case "IWM": "Russell 2000"
        default: index.symbol
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)

                Text(index.symbol)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.tertiary)

                Spacer(minLength: 8)

                if let change = index.changePercent {
                    Text(AppFormatter.signedPercent(change / 100))
                        .font(.callout.weight(.semibold).monospacedDigit())
                        .foregroundStyle(change > 0 ? AppTheme.ColorToken.positive : (change < 0 ? AppTheme.ColorToken.negative : Color.secondary))
                }
            }

            HStack(spacing: 16) {
                if let vsMA20 = index.vsMA20Percent {
                    figure(L10n.Markets.pulseIndexVsMA20, AppFormatter.signedPercent(vsMA20 / 100))
                }
                if let netInflow = index.netInflow {
                    figure(L10n.Markets.insightFigureNetInflow, AppFormatter.signedCompactMoney(netInflow))
                }
                if let large = index.largeNetInflow {
                    figure(L10n.Markets.insightFigureLargeNetInflow, AppFormatter.signedCompactMoney(large))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func figure(_ title: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Text(value)
                .font(.footnote.weight(.medium).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

/// One market-moving article with why it matters. Opens the article when it
/// has a link.
private struct MarketPulseNewsRow: View {
    @Environment(\.locale) private var locale

    let item: MarketPulseNews

    var body: some View {
        if let url = item.source.url {
            Link(destination: url) {
                content(showsLinkGlyph: true)
            }
            .buttonStyle(.plain)
        } else {
            content(showsLinkGlyph: false)
        }
    }

    private func content(showsLinkGlyph: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                if let why = item.why(locale: locale) {
                    Text(why)
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(item.source.headline)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if showsLinkGlyph {
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
