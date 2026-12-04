import SwiftUI

/// The full server brief for one theme: headline, analysis, supporting
/// points, what to watch and the news it relied on. Pushed from the summary
/// card on the theme screen; reads the brief from the app model so a rewrite
/// that lands while the screen is open shows up in place.
struct ThemeBriefDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    let slug: String
    let themeName: String

    private var brief: ThemeBriefSnapshot? {
        app.cloudThemeBriefsBySlug[slug]?.toBriefSnapshot(locale: locale)
    }

    var body: some View {
        ScrollView {
            if let brief {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.section) {
                    header(brief)

                    if let analysis = brief.analysis {
                        section(analysisTitle(for: brief)) {
                            Text(analysis)
                                .font(.body)
                                .foregroundStyle(.primary)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(16)
                        }
                    }

                    if !brief.points.isEmpty {
                        section(L10n.Markets.themeBriefSectionPoints) {
                            rows(brief.points) { point in
                                Text(point)
                                    .font(.callout)
                                    .foregroundStyle(.primary)
                                    .lineSpacing(AppTypography.secondaryLineSpacing)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)
                            }
                        }
                    }

                    if let watch = brief.watch {
                        section(L10n.Markets.themeBriefSectionWatch) {
                            Text(watch)
                                .font(.callout)
                                .foregroundStyle(.primary)
                                .lineSpacing(AppTypography.secondaryLineSpacing)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(16)
                        }
                    }

                    if !brief.sources.isEmpty {
                        section(L10n.Markets.themeBriefSectionSources) {
                            rows(brief.sources) { source in
                                ThemeBriefSourceRow(source: source)
                            }
                        }
                    }

                    footer(brief)
                }
                .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                .padding(.top, AppTheme.Spacing.pageTop)
                .padding(.bottom, AppTheme.Spacing.pageBottom)
            } else {
                ContentUnavailableView(
                    L10n.Markets.themeBriefUnavailable,
                    systemImage: AppIcon.Intelligence.copilot
                )
                .frame(maxWidth: .infinity, minHeight: 280)
            }
        }
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .navigationTitle(L10n.Markets.themeBriefTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .refreshable {
            await app.fetchCloudThemeBrief(slug: slug, forceRefresh: true)
        }
    }

    private func header(_ brief: ThemeBriefSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(themeName)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)

            Text(brief.headline)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            ThemeBriefMetaLine(brief: brief)

            if let changePercent = brief.changePercent {
                HStack(spacing: 6) {
                    Text(L10n.Markets.themeBriefChangeWhenWritten)
                        .foregroundStyle(.secondary)
                    Text(AppFormatter.signedPercent(changePercent / 100))
                        .fontWeight(.semibold)
                        .foregroundStyle(changeTint(changePercent))
                }
                .font(.footnote.monospacedDigit())
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func changeTint(_ changePercent: Double) -> Color {
        if changePercent > 0 { return AppTheme.ColorToken.positive }
        if changePercent < 0 { return AppTheme.ColorToken.negative }
        return .secondary
    }

    private func footer(_ brief: ThemeBriefSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let next = brief.nextUpdateAt, next > Date() {
                Text(L10n.format(
                    "markets.theme.brief_next_update_format",
                    locale: locale,
                    next.formatted(.dateTime.hour().minute().locale(locale))
                ))
                .monospacedDigit()
            }
            Text(L10n.Markets.themeBriefDisclaimer)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func analysisTitle(for brief: ThemeBriefSnapshot) -> LocalizedStringKey {
        switch brief.mode {
        case .move:
            (brief.changePercent ?? 0) < 0 ? L10n.Markets.themeBriefSectionWhyDown : L10n.Markets.themeBriefSectionWhyUp
        case .summary:
            L10n.Markets.themeBriefSectionSummary
        }
    }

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

/// "Intraday  Updated 3 minutes ago": which part of the trading day a brief
/// was written for and how old it is.
struct ThemeBriefMetaLine: View {
    @Environment(\.locale) private var locale

    let slot: ThemeBriefSlot?
    let generatedAt: Date?

    init(brief: ThemeBriefSnapshot) {
        self.init(slot: brief.slot, generatedAt: brief.generatedAt)
    }

    init(slot: ThemeBriefSlot?, generatedAt: Date?) {
        self.slot = slot
        self.generatedAt = generatedAt
    }

    var body: some View {
        if let generatedAt {
            HStack(spacing: 6) {
                if let slot {
                    Text(slotLabel(slot))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Text(L10n.format(
                    "markets.theme.brief_updated_format",
                    locale: locale,
                    generatedAt.formatted(.relative(presentation: .named).locale(locale))
                ))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func slotLabel(_ slot: ThemeBriefSlot) -> LocalizedStringKey {
        switch slot {
        case .preMarket: L10n.Markets.themeBriefSlotPreMarket
        case .intraday: L10n.Markets.themeBriefSlotIntraday
        case .postMarket: L10n.Markets.themeBriefSlotPostMarket
        }
    }
}

/// One news article a brief relied on. Opens the article when it has a link.
struct ThemeBriefSourceRow: View {
    @Environment(\.locale) private var locale
    let source: ThemeBriefSource

    private var metaText: String {
        var parts: [String] = []
        let publisher = source.source.trimmingCharacters(in: .whitespacesAndNewlines)
        if !publisher.isEmpty {
            parts.append(publisher.prefix(1).uppercased() + publisher.dropFirst())
        }
        if let publishedAt = source.publishedAt {
            parts.append(publishedAt.formatted(.relative(presentation: .named).locale(locale)))
        }
        if !source.symbols.isEmpty {
            parts.append(source.symbols.prefix(3).joined(separator: " "))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        if let url = source.url {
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
                Text(source.headline)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)

                if !metaText.isEmpty {
                    Text(metaText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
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
