import SwiftUI
import UIKit

struct AssetPositionSharePayload: Identifiable {
    let id = UUID()
    let symbol: String
    let displayName: String
    let exchange: String
    let position: Holding
}

enum AssetPositionShareScope: String, CaseIterable, Identifiable {
    case intraday
    case position

    var id: String { rawValue }

    func title(locale: Locale) -> String {
        switch self {
        case .intraday:
            L10n.AssetPositionShare.intradayPL(locale: locale)
        case .position:
            L10n.AssetPositionShare.positionPL(locale: locale)
        }
    }

    func performance(for position: Holding) -> AssetPositionSharePerformance {
        switch self {
        case .intraday:
            AssetPositionSharePerformance.intraday(position: position)
        case .position:
            AssetPositionSharePerformance.unrealized(position: position)
        }
    }

    static func defaultScope(for position: Holding) -> AssetPositionShareScope {
        let intraday = AssetPositionSharePerformance.intraday(position: position)
        let hasIntradayMovement = abs(intraday.amount ?? 0) > 0.0001 || abs(intraday.percent ?? 0) > 0.000001
        if hasIntradayMovement {
            return .intraday
        }

        let positionPerformance = AssetPositionSharePerformance.unrealized(position: position)
        let hasPositionValue = positionPerformance.amount != nil || positionPerformance.percent != nil
        return hasPositionValue ? .position : .intraday
    }
}

struct AssetPositionShareSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale
    let payload: AssetPositionSharePayload
    @State private var selectedScope: AssetPositionShareScope

    private static let contentMaxWidth: CGFloat = 356

    init(payload: AssetPositionSharePayload) {
        self.payload = payload
        _selectedScope = State(initialValue: AssetPositionShareScope.defaultScope(for: payload.position))
    }

    var body: some View {
        SharePosterSheet(
            title: L10n.AssetPositionShare.title,
            previewAccessibility: L10n.AssetPositionShare.previewAccessibility,
            sharePreviewTitle: L10n.AssetPositionShare.sharePreviewTitle(symbol: payload.symbol, locale: locale),
            aspectRatio: 4.0 / 5.0,
            contentMaxWidth: Self.contentMaxWidth,
            topPadding: 8,
            renderTriggerID: "\(payload.id)-\(selectedScope.rawValue)-\(locale.identifier)-\(colorScheme)",
            render: {
                Self.makeRenderedImage(
                    payload: payload,
                    scope: selectedScope,
                    locale: locale,
                    colorScheme: colorScheme
                )
            },
            header: { isSavingImage in
                scopePicker
                    .disabled(isSavingImage)
            }
        )
    }

    private var scopePicker: some View {
        Picker("", selection: $selectedScope) {
            ForEach(AssetPositionShareScope.allCases) { scope in
                Text(scope.title(locale: locale))
                    .tag(scope)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .frame(maxWidth: Self.contentMaxWidth)
    }

    @MainActor
    static func makeRenderedImage(
        payload: AssetPositionSharePayload,
        scope: AssetPositionShareScope,
        locale: Locale,
        colorScheme: ColorScheme
    ) -> AssetRenderedShareImage? {
        let content = AssetPositionShareCard(payload: payload, scope: scope, locale: locale)
            .frame(width: 540, height: 675)
            .environment(\.colorScheme, colorScheme)
            .environment(\.locale, locale)

        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(width: 540, height: 675)
        renderer.scale = 2.0
        return renderer.uiImage.flatMap(AssetRenderedShareImage.init(image:))
    }
}

private struct AssetPositionShareCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let payload: AssetPositionSharePayload
    let scope: AssetPositionShareScope
    let locale: Locale

    private var performance: AssetPositionSharePerformance {
        scope.performance(for: payload.position)
    }

    private var isPositive: Bool {
        performance.isPositive
    }

    private var tint: Color {
        isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }

    private var style: ShareCardStyle {
        ShareCardStyle(colorScheme: colorScheme)
    }

    var body: some View {
        ZStack {
            ShareCardBackground(
                accentTint: tint,
                style: style
            )

            VStack(alignment: .leading, spacing: 0) {
                header

                Spacer(minLength: 26)

                performanceBlock

                Spacer(minLength: 28)

                priceStrip

                ShareCardFooter(
                    timestampText: Date.now.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)),
                    style: style
                )
                .padding(.top, 26)
            }
            .padding(40)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Text(payload.symbol)
                    .font(.system(size: 46, weight: .black, design: .rounded))
                    .monospaced()
                    .foregroundStyle(style.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.62)

                if payload.exchange != AppFormatter.placeholder {
                    Text(payload.exchange)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(style.badgeText)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(style.badgeBackground, in: Capsule())
                        .lineLimit(1)
                }

                Spacer(minLength: 12)
            }

            Text(payload.displayName)
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .foregroundStyle(style.secondaryText)
                .lineLimit(2)
                .minimumScaleFactor(0.76)
        }
    }

    private var performanceBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(scope.title(locale: locale))
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(style.metricTitleText)
                .lineLimit(1)

            Text(AppFormatter.signedMoney(performance.amount, currencyCode: payload.position.currencyCode))
                .font(.system(size: 84, weight: .black, design: .rounded))
                .monospacedDigit()
                .tracking(-1.5)
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.45)
                .padding(.top, 6)

            HStack(spacing: 7) {
                Image(systemName: isPositive ? "arrow.up.right" : "arrow.down.right")
                    .font(.system(size: 15, weight: .bold))

                Text(AppFormatter.signedPercent(performance.percent, fractionLength: 2))
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
            .foregroundStyle(style.secondaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.68)
            .padding(.horizontal, 15)
            .frame(height: 40)
            .background(style.pillBackground, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(style.metricBorder, lineWidth: 1)
            }
            .padding(.top, 14)
        }
    }

    private var priceStrip: some View {
        HStack(spacing: 0) {
            AssetPositionSharePriceColumn(
                title: L10n.AssetPositionShare.entryPrice(locale: locale),
                value: AppFormatter.price(
                    payload.position.averageEntryPrice,
                    category: payload.position.assetCategory,
                    currencyCode: payload.position.currencyCode
                ),
                style: style
            )

            Rectangle()
                .fill(style.divider)
                .frame(width: 1)
                .padding(.vertical, 14)

            AssetPositionSharePriceColumn(
                title: L10n.AssetPositionShare.latestPrice(locale: locale),
                value: AppFormatter.price(
                    payload.position.currentPrice,
                    category: payload.position.assetCategory,
                    currencyCode: payload.position.currencyCode
                ),
                style: style
            )
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(style.metricBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(style.metricBorder, lineWidth: 1)
        }
    }
}

struct AssetPositionSharePerformance {
    let amount: Double?
    let percent: Double?

    var isPositive: Bool {
        (amount ?? percent ?? 0) >= 0
    }

    static func intraday(position: Holding) -> AssetPositionSharePerformance {
        let amount = NumberParser.double(from: position.unrealizedIntradayPL)
            ?? calculatedIntradayAmount(position: position).map { NSDecimalNumber(decimal: $0).doubleValue }
        let percent = NumberParser.double(from: position.unrealizedIntradayPLPC)
            ?? calculatedIntradayPercent(position: position).map { NSDecimalNumber(decimal: $0).doubleValue }

        return AssetPositionSharePerformance(amount: amount, percent: percent)
    }

    static func unrealized(position: Holding) -> AssetPositionSharePerformance {
        let amount = NumberParser.double(from: position.unrealizedPL)
            ?? calculatedUnrealizedAmount(position: position).map { NSDecimalNumber(decimal: $0).doubleValue }
        let percent = NumberParser.double(from: position.unrealizedPLPC)
            ?? calculatedUnrealizedPercent(position: position).map { NSDecimalNumber(decimal: $0).doubleValue }

        return AssetPositionSharePerformance(amount: amount, percent: percent)
    }

    private static func calculatedUnrealizedAmount(position: Holding) -> Decimal? {
        let marketValue = NumberParser.decimal(from: position.marketValue)
        let costBasis = NumberParser.decimal(from: position.costBasis)
        guard let marketValue, let costBasis else {
            return nil
        }
        return marketValue - costBasis
    }

    private static func calculatedUnrealizedPercent(position: Holding) -> Decimal? {
        guard let costBasis = NumberParser.decimal(from: position.costBasis),
              costBasis != 0,
              let amount = calculatedUnrealizedAmount(position: position) else {
            return nil
        }
        return amount / abs(costBasis)
    }

    private static func calculatedIntradayAmount(position: Holding) -> Decimal? {
        guard position.assetCategory != .option,
              let currentPrice = NumberParser.decimal(from: position.currentPrice),
              let lastDayPrice = NumberParser.decimal(from: position.lastDayPrice),
              let rawQuantity = NumberParser.decimal(from: position.quantity) else {
            return nil
        }

        let quantity = AppPrecision.truncateQuantity(abs(rawQuantity), category: position.assetCategory)
        let direction = positionDirection(position)
        return (currentPrice - lastDayPrice) * quantity * direction
    }

    private static func calculatedIntradayPercent(position: Holding) -> Decimal? {
        if let changeToday = NumberParser.decimal(from: position.changeToday) {
            return changeToday * positionDirection(position)
        }

        guard position.assetCategory != .option,
              let currentPrice = NumberParser.decimal(from: position.currentPrice),
              let lastDayPrice = NumberParser.decimal(from: position.lastDayPrice),
              lastDayPrice != 0 else {
            return nil
        }

        let direction = positionDirection(position)
        return ((currentPrice - lastDayPrice) / lastDayPrice) * direction
    }

    private static func positionDirection(_ position: Holding) -> Decimal {
        if position.side?.lowercased() == "short" {
            return -1
        }

        if let quantity = NumberParser.decimal(from: position.quantity), quantity < 0 {
            return -1
        }

        return 1
    }
}

private struct AssetPositionSharePriceColumn: View {
    let title: String
    let value: String
    let style: ShareCardStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(style.metricTitleText)
                .lineLimit(1)
                .minimumScaleFactor(0.78)

            Text(value)
                .font(.system(size: 26, weight: .black, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(style.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.64)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 18)
        .padding(.horizontal, 20)
    }
}
