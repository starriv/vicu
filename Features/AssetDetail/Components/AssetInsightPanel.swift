import SwiftUI

/// The server's AI read on the stock: a headline and up to three short
/// sections. The whole card opens the full insight with its figures and
/// sources. While the first insight for a symbol is being written the card
/// shows a redacted copy of itself, so the section keeps its place.
struct AssetInsightPanel: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    let symbol: String
    let isAwaiting: Bool
    let openDetail: () -> Void

    private var snapshot: StockInsightSnapshot? {
        app.stockInsight(for: symbol)?.snapshot(locale: locale)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    titleLabel
                    Spacer(minLength: 8)
                    if let snapshot {
                        ThemeBriefMetaLine(slot: snapshot.slot, generatedAt: snapshot.generatedAt)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    titleLabel
                    if let snapshot {
                        ThemeBriefMetaLine(slot: snapshot.slot, generatedAt: snapshot.generatedAt)
                    }
                }
            }

            if let snapshot {
                Button(action: openDetail) {
                    AssetInsightCard(snapshot: snapshot, showsDisclosure: true, isPlaceholder: false)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint(Text(L10n.Markets.insightOpenHint))
            } else if isAwaiting {
                AssetInsightCard(snapshot: .placeholder, showsDisclosure: true, isPlaceholder: true)
                    .redacted(reason: .placeholder)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(L10n.Markets.insightPending))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var titleLabel: some View {
        Text(L10n.Markets.insightTitle)
            .font(.title3.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
    }
}

private struct AssetInsightCard: View {
    let snapshot: StockInsightSnapshot
    let showsDisclosure: Bool
    let isPlaceholder: Bool

    private var sections: [(title: LocalizedStringKey, text: String)] {
        [
            (L10n.Markets.insightSectionDrivers, snapshot.drivers),
            (L10n.Markets.insightSectionValuation, snapshot.valuation),
            (L10n.Markets.insightSectionLevels, snapshot.levels)
        ].compactMap { title, text in
            text.map { (title, $0) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(snapshot.headline)
                .font(.headline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                VStack(alignment: .leading, spacing: 3) {
                    Text(section.title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                    Text(section.text)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .lineSpacing(AppTypography.secondaryLineSpacing)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if showsDisclosure {
                Divider()
                    .opacity(0.6)

                HStack(spacing: 6) {
                    Text(L10n.Markets.insightOpenDetails)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(isPlaceholder ? Color.secondary : AppTheme.ColorToken.brandText)

                    Spacer(minLength: 8)

                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 28)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private extension StockInsightSnapshot {
    /// Stand-in text of about the usual length, shown redacted while the first
    /// insight for a symbol is being written.
    static let placeholder = StockInsightSnapshot(
        symbol: "",
        headline: "AI stock insight summary headline",
        drivers: "Recent trading session drivers and relative price action summary.",
        valuation: "Market valuation multiples and recent net capital flow summary.",
        levels: "Key moving averages and recent trading range levels.",
        metrics: StockInsightMetrics(),
        sources: [],
        slot: nil,
        generatedAt: nil
    )
}
