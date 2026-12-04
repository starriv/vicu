import SwiftUI

/// The market pulse on the Markets tab. With the server's structured pulse it
/// shows the one-sentence read and its tagged takeaways and opens the full
/// pulse; without one (signed out, or nothing written yet) it falls back to
/// the local summary with the leading and lagging theme.
struct AIMarketPulseCard: View {
    let pulse: MarketPulseSnapshot
    /// The server pulse behind `pulse`, when there is one.
    let cloud: CloudMarketPulse?
    let updatedAt: Date?
    let onSelectTheme: (String) -> Void
    let onAskCopilot: () -> Void
    let onOpenDetail: () -> Void

    @Environment(\.locale) private var locale

    private var points: [MarketPulsePoint] { cloud?.points ?? [] }

    var body: some View {
        if let cloud, cloud.hasDetail {
            Button(action: onOpenDetail) {
                detailedCard(cloud)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text(L10n.Markets.pulseOpenHint))
        } else {
            summaryCard
        }
    }

    private func detailedCard(_ cloud: CloudMarketPulse) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                titleLabel
                Spacer(minLength: 8)
                ThemeBriefMetaLine(slot: cloud.slot, generatedAt: cloud.generatedAt)
            }

            Text(pulse.summaryText)
                .font(.headline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            if !points.isEmpty {
                MarketPulsePointList(points: points)
            }

            Divider()
                .opacity(0.6)

            HStack(spacing: 6) {
                Text(L10n.Markets.pulseOpenDetail)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.ColorToken.brandText)

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 28)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
        .contentShape(RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous))
    }

    private var titleLabel: some View {
        Label {
            Text(L10n.Markets.pulseTitle)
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
                }
                .frame(minHeight: 28)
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
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

/// The pulse's takeaways, each led by a short tag saying what it is about.
/// The tags share one column so the sentences line up.
struct MarketPulsePointList: View {
    @Environment(\.locale) private var locale

    let points: [MarketPulsePoint]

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
