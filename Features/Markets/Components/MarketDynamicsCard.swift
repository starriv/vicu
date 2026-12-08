import SwiftUI

/// Market dynamics on the Markets tab: the one-sentence read of the market
/// and the temperature under it. Deliberately spare; the takeaways, indices,
/// flows and the temperature's dimensions are on the screen it opens. Without
/// a server pulse or a temperature (signed out, or nothing written yet) it
/// falls back to the local summary with the leading and lagging theme.
struct MarketDynamicsCard: View {
    let pulse: MarketPulseSnapshot
    /// The server pulse behind `pulse`, when there is one.
    let cloud: CloudMarketPulse?
    let temperature: CloudMarketTemperature?
    let updatedAt: Date?
    let onSelectTheme: (String) -> Void
    let onAskCopilot: () -> Void
    let onOpenDetail: () -> Void

    @Environment(\.locale) private var locale

    /// The server pulse when it carries the structured read.
    private var detailedPulse: CloudMarketPulse? {
        cloud.flatMap { $0.hasDetail ? $0 : nil }
    }

    /// Shown only when there is no temperature to carry the card: at most
    /// three points, one per tag.
    private var points: [MarketPulsePoint] {
        var seen: Set<MarketPulsePoint.Tag> = []
        return Array(
            (detailedPulse?.points ?? [])
                .filter { $0.text(locale: locale) != nil && seen.insert($0.tag).inserted }
                .prefix(3)
        )
    }

    var body: some View {
        if detailedPulse != nil || temperature != nil {
            Button(action: onOpenDetail) {
                dynamicsCard
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text(L10n.Markets.dynamicsOpenHint))
        } else {
            summaryCard
        }
    }

    private var dynamicsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            let meta = MarketDynamicsMeta.resolve(pulse: cloud, temperature: temperature)

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    titleLabel
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    ThemeBriefMetaLine(slot: meta.slot, generatedAt: meta.generatedAt)
                        .lineLimit(1)
                    // The whole card opens the full screen; a chevron in the
                    // header says so without spending a row on it.
                    headerChevron
                }

                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        titleLabel
                        ThemeBriefMetaLine(slot: meta.slot, generatedAt: meta.generatedAt)
                    }
                    Spacer(minLength: 8)
                    headerChevron
                }
            }

            let summary = cloud?.localizedSummary(locale: locale) ?? ""
            if !summary.isEmpty {
                Text(summary)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let temperature {
                MarketTemperatureReadout(temperature: temperature)
            } else if !points.isEmpty {
                MarketPulsePointList(points: points, lineLimit: 2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
        .contentShape(RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous))
    }

    private var headerChevron: some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    private var titleLabel: some View {
        Label {
            Text(L10n.Markets.dynamicsTitle)
                .font(.caption.weight(.semibold))
        } icon: {
            Image(systemName: AppIcon.Intelligence.copilot)
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(AppTheme.ColorToken.brandText)
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                titleLabel

                Spacer(minLength: 8)

                Text(metaLabel)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Text(pulse.summaryText)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)

            if pulse.leadingTheme != nil || pulse.laggingTheme != nil {
                Divider()
                    .opacity(0.6)

                HStack(spacing: 0) {
                    if let leader = pulse.leadingTheme {
                        moverColumn(
                            label: L10n.Markets.pulseLeader,
                            mover: leader,
                            alignment: .leading
                        )
                        .padding(.trailing, 12)
                    }

                    if pulse.leadingTheme != nil && pulse.laggingTheme != nil {
                        Divider()
                            .frame(height: 32)
                            .opacity(0.6)
                    }

                    if let laggard = pulse.laggingTheme {
                        moverColumn(
                            label: L10n.Markets.pulseLaggard,
                            mover: laggard,
                            alignment: .leading
                        )
                        .padding(.leading, pulse.leadingTheme != nil ? 12 : 0)
                    }
                }
            }

            Divider()
                .opacity(0.6)

            Button(action: onAskCopilot) {
                HStack(spacing: 6) {
                    Text(L10n.Markets.pulseAskCopilot)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 8)

                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }

    private var metaLabel: String {
        guard let updatedAt else {
            return pulse.breadthSummary
        }
        let timeText = updatedAt.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
        return "\(pulse.breadthSummary) · \(timeText)"
    }

    private func moverColumn(
        label: LocalizedStringKey,
        mover: MarketPulseMover,
        alignment: HorizontalAlignment
    ) -> some View {
        Button {
            onSelectTheme(mover.slug)
        } label: {
            VStack(alignment: alignment, spacing: 3) {
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(mover.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Text(AppFormatter.signedPercent(mover.changeFraction))
                        .font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundStyle(mover.isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

/// Paired session slot and generation timestamp resolved from a single source
/// so `slot` and `generatedAt` never mix across pulse and temperature.
struct MarketDynamicsMeta {
    let slot: ThemeBriefSlot?
    let generatedAt: Date?

    static func resolve(
        pulse: CloudMarketPulse?,
        temperature: CloudMarketTemperature?
    ) -> MarketDynamicsMeta {
        if let pulse, pulse.generatedAt != nil {
            return MarketDynamicsMeta(slot: pulse.slot, generatedAt: pulse.generatedAt)
        }
        if let temperature, temperature.generatedAt != nil {
            return MarketDynamicsMeta(slot: temperature.slot, generatedAt: temperature.generatedAt)
        }
        return MarketDynamicsMeta(
            slot: pulse?.slot ?? temperature?.slot,
            generatedAt: nil
        )
    }
}

/// The pulse's takeaways, each led by a short tag saying what it is about.
/// The tags share one column so the sentences line up.
struct MarketPulsePointList: View {
    @Environment(\.locale) private var locale

    let points: [MarketPulsePoint]
    /// Lines each point may take; nil shows every point in full.
    var lineLimit: Int? = nil

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
            ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                if let text = point.text(locale: locale) {
                    GridRow {
                        Text(tagTitle(point.tag))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .gridColumnAlignment(.leading)

                        Text(text)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .lineSpacing(3)
                            .lineLimit(lineLimit)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func tagTitle(_ tag: MarketPulsePoint.Tag) -> LocalizedStringKey {
        switch tag {
        case .index: L10n.Markets.pulseTagIndex
        case .flow: L10n.Markets.pulseTagFlow
        case .themes: L10n.Markets.pulseTagThemes
        case .news: L10n.Markets.pulseTagNews
        case .event: L10n.Markets.pulseTagEvent
        }
    }
}
