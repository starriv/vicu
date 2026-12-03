import SwiftUI

struct AIMarketPulseCard: View {
    let pulse: MarketPulseSnapshot
    let updatedAt: Date?
    let onSelectTheme: (String) -> Void
    let onAskCopilot: () -> Void

    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Label {
                    Text(L10n.Markets.pulseTitle)
                        .font(.caption.weight(.semibold))
                } icon: {
                    Image(systemName: AppIcon.Intelligence.copilot)
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(AppTheme.ColorToken.brandText)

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
