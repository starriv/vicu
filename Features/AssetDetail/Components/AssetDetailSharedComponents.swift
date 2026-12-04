import SwiftUI

struct AssetPriceChangeLine: View {
    let change: Double?
    let percent: Double?
    let label: String?
    let isPositive: Bool

    private var tint: Color {
        isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: isPositive ? "arrow.up.right" : "arrow.down.right")
                .font(.system(size: 12, weight: .bold))

            Text(AppFormatter.signedMoney(change))
            Text("(\(AppFormatter.signedPercent(percent)))")
            if let label {
                Text(label)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color(.secondaryLabel))
            }
        }
        .font(.callout.weight(.semibold))
        .monospacedDigit()
        .foregroundStyle(tint)
        .lineLimit(1)
        .minimumScaleFactor(0.76)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AssetDetailSection<Content: View>: View {
    let title: Text
    let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = Text(title)
        self.content = content()
    }

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = Text(title)
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            title
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum AssetDetailGrid {
    static let twoColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]
}

struct AssetMetricTile: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(AppTypography.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Text(value)
                .font(AppTypography.rowValue.monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(AppTheme.ColorToken.groupedSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
