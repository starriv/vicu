import SwiftUI
import UIKit

/// What an option share poster is drawn from: the strategy as it stood when the person tapped
/// share, and the underlying's price at that moment when it was known.
struct OptionStrategySharePayload: Identifiable {
    let id = UUID()
    let group: OptionStrategyGroup
    let underlyingPrice: Double?
}

/// The share sheet for an option position, single contract or strategy. It reuses the poster
/// sheet every other share uses; only the poster differs.
struct OptionStrategyShareSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale
    let payload: OptionStrategySharePayload

    var body: some View {
        SharePosterSheet(
            title: L10n.AssetPositionShare.title,
            previewAccessibility: L10n.AssetPositionShare.previewAccessibility,
            sharePreviewTitle: L10n.AssetPositionShare.sharePreviewTitle(
                symbol: OptionStrategyDisplay.title(payload.group, locale: locale),
                locale: locale
            ),
            aspectRatio: 4.0 / 5.0,
            contentMaxWidth: 356,
            topPadding: 8,
            renderTriggerID: "\(payload.id)-\(locale.identifier)-\(colorScheme)",
            render: {
                Self.makeRenderedImage(payload: payload, locale: locale, colorScheme: colorScheme)
            }
        )
    }

    @MainActor
    static func makeRenderedImage(
        payload: OptionStrategySharePayload,
        locale: Locale,
        colorScheme: ColorScheme
    ) -> AssetRenderedShareImage? {
        let content = OptionStrategyShareCard(payload: payload, locale: locale)
            .frame(width: OptionShareLayout.cardWidth, height: OptionShareLayout.cardHeight)
            .environment(\.colorScheme, colorScheme)
            .environment(\.locale, locale)

        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(width: OptionShareLayout.cardWidth, height: OptionShareLayout.cardHeight)
        renderer.scale = 2.0
        return renderer.uiImage.flatMap(AssetRenderedShareImage.init(image:))
    }
}

private enum OptionShareLayout {
    static let cardWidth: CGFloat = 540
    static let cardHeight: CGFloat = 675
    static let cardPadding: CGFloat = 40
    static let panelWidth: CGFloat = cardWidth - cardPadding * 2
    static let panelInset: CGFloat = 20
    static let plotWidth: CGFloat = panelWidth - panelInset * 2
}

// MARK: - Card

private struct OptionStrategyShareCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let payload: OptionStrategySharePayload
    let locale: Locale

    private static let zeroThreshold = Decimal(string: "0.005")!

    private var group: OptionStrategyGroup { payload.group }
    private var style: ShareCardStyle { ShareCardStyle(colorScheme: colorScheme) }
    private var baseSymbol: String { OCCOptionSymbol.baseUnderlying(from: group.underlying) }

    private var isNegative: Bool {
        guard let pl = group.unrealizedProfitLoss else {
            return false
        }
        return pl <= -Self.zeroThreshold
    }

    private var tint: Color {
        guard group.unrealizedProfitLoss != nil else {
            return style.secondaryText
        }
        return isNegative ? AppTheme.ColorToken.negative : AppTheme.ColorToken.positive
    }

    var body: some View {
        let spec = OptionStrategyDisplay.payoffSpec(group, underlyingPrice: payload.underlyingPrice)

        ZStack {
            ShareCardBackground(
                accentTint: tint,
                style: style
            )

            VStack(alignment: .leading, spacing: 0) {
                header(showsContract: group.stock == nil || spec == nil)

                performanceBlock
                    .padding(.top, 20)

                panel(spec: spec)
                    .padding(.top, 20)

                Spacer(minLength: 10)

                ShareCardFooter(
                    timestampText: Date.now.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)),
                    style: style
                )
            }
            .padding(OptionShareLayout.cardPadding)
        }
    }

    private func header(showsContract: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Text(baseSymbol)
                    .font(.system(size: 46, weight: .black, design: .rounded))
                    .monospaced()
                    .foregroundStyle(style.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.62)
                    .layoutPriority(1)

                Text(L10n.OptionStrategy.kind(group.kind, locale: locale))
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(style.badgeText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(style.badgeBackground, in: Capsule())

                Spacer(minLength: 0)
            }

            Text(subtitle(showsContract: showsContract))
                .font(.system(size: 19, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(style.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    /// "Call 340 · Dec 19 · 10d · 10 contracts" for one contract, "Dec 9 · 0d · 10×" for a
    /// strategy, with the shared contract leading when every leg has the same one.
    private func subtitle(showsContract: Bool) -> String {
        var parts: [String] = []
        let contracts = Set(group.legs.map { "\($0.input.right.rawValue)|\($0.input.strike)" })
        if showsContract, contracts.count == 1, let leg = group.legs.first {
            parts.append(OptionStrategyDisplay.contractText(leg, showsExpiration: false))
        }
        parts.append(OptionStrategyDisplay.summaryText(group, locale: locale, compact: true))
        if group.kind.isSingleLeg, let leg = group.legs.first {
            let magnitude = abs(leg.quantity)
            let count = NSDecimalNumber(decimal: magnitude).stringValue
            let unit = magnitude == 1
                ? L10n.PositionDetail.quantityUnitContract(locale: locale)
                : L10n.PositionDetail.quantityUnitContracts(locale: locale)
            parts.append("\(count) \(unit)")
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var performanceBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.string("position_detail.unrealized_pl", locale: locale))
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(style.metricTitleText)
                .lineLimit(1)

            Text(OptionStrategyDisplay.signedMoney(group.unrealizedProfitLoss))
                .font(.system(size: 76, weight: .black, design: .rounded))
                .monospacedDigit()
                .tracking(-1.5)
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.45)
                .padding(.top, 4)

            if let ratio = group.unrealizedProfitLossRatio {
                let percentText = AppFormatter.signedPercent(OptionStrategyDisplay.double(ratio))
                let isNegativeRatio = ratio < 0 && percentText.hasPrefix("-")

                HStack(spacing: 7) {
                    Image(systemName: isNegativeRatio ? "arrow.down.right" : "arrow.up.right")
                        .font(.system(size: 15, weight: .bold))

                    Text(percentText)
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                .foregroundStyle(style.secondaryText)
                .lineLimit(1)
                .padding(.horizontal, 15)
                .frame(height: 38)
                .background(style.pillBackground, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(style.metricBorder, lineWidth: 1)
                }
                .padding(.top, 12)
            }
        }
    }

    @ViewBuilder
    private func panel(spec: OptionPayoffSpec?) -> some View {
        Group {
            if let spec {
                OptionSharePayoffPanel(
                    group: group,
                    spec: spec,
                    baseSymbol: baseSymbol,
                    locale: locale,
                    style: style
                )
            } else if !group.hasSingleExpiration {
                OptionShareTimelinePanel(
                    group: group,
                    baseSymbol: baseSymbol,
                    underlyingPrice: payload.underlyingPrice,
                    locale: locale,
                    style: style
                )
            } else {
                OptionShareMetricRow(columns: [
                    .init(
                        title: OptionStrategyDisplay.netPremiumTitle(group, locale: locale),
                        value: OptionStrategyDisplay.netPremiumText(group)
                    ),
                    .init(
                        title: L10n.string("position_detail.market_value", locale: locale),
                        value: AppFormatter.money(group.marketValue)
                    ),
                    .init(
                        title: L10n.OptionStrategy.unitsTitle(locale: locale),
                        value: "\(group.units)"
                    )
                ], style: style)
            }
        }
        .frame(width: OptionShareLayout.panelWidth)
        .background(style.metricBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(style.metricBorder, lineWidth: 1)
        }
    }
}

// MARK: - Payoff panel

private struct OptionSharePayoffPanel: View {
    let group: OptionStrategyGroup
    let spec: OptionPayoffSpec
    let baseSymbol: String
    let locale: Locale
    let style: ShareCardStyle

    var body: some View {
        let metrics = OptionPayoffEngine.computeMetrics(for: spec)

        VStack(spacing: 0) {
            OptionSharePayoffChart(
                spec: spec,
                metrics: metrics,
                marks: strikeMarks,
                spotLabel: spec.underlyingPrice.map { "\(baseSymbol) \(Self.priceText($0))" },
                style: style
            )
            .padding(.horizontal, OptionShareLayout.panelInset)
            .padding(.top, 18)
            .padding(.bottom, 14)

            Rectangle()
                .fill(style.divider)
                .frame(height: 1)

            OptionShareMetricRow(columns: columns(metrics: metrics), style: style)
        }
    }

    private func columns(metrics: OptionPayoffMetrics) -> [OptionShareMetricRow.Column] {
        let breakeven = OptionShareMetricRow.Column(
            title: L10n.Trade.optionPayoffBreakeven(locale: locale),
            value: metrics.breakevensDecimal.isEmpty
                ? AppFormatter.placeholder
                : metrics.breakevensDecimal.map(Self.priceText).joined(separator: " / ")
        )

        if group.kind.isSingleLeg, let leg = group.legs.first {
            return [
                .init(
                    title: L10n.string(leg.isLong ? "orders.detail.avg_buy_price" : "orders.detail.avg_sell_price", locale: locale),
                    value: OptionStrategyDisplay.optionPrice(leg.input.averageCost)
                ),
                .init(
                    title: L10n.AssetPositionShare.latestPrice(locale: locale),
                    value: OptionStrategyDisplay.optionPrice(leg.input.price)
                ),
                breakeven
            ]
        }

        return [
            .init(
                title: L10n.Trade.optionPayoffMaxProfit(locale: locale),
                value: OptionStrategyDisplay.boundText(metrics.maxProfitDecimal, locale: locale),
                tint: Self.boundTint(metrics.maxProfitDecimal, unlimitedIsProfit: true)
            ),
            breakeven,
            .init(
                title: L10n.Trade.optionPayoffMaxLoss(locale: locale),
                value: OptionStrategyDisplay.boundText(metrics.maxLossDecimal, locale: locale),
                tint: Self.boundTint(metrics.maxLossDecimal, unlimitedIsProfit: false)
            )
        ]
    }

    /// Each strike with the contracts written at it: "Buy Put", "Sell Put / Sell Call".
    private var strikeMarks: [OptionShareStrikeMark] {
        let byStrike = Dictionary(grouping: group.legs, by: \.input.strike)
        return byStrike.keys.sorted().map { strike in
            let legs = byStrike[strike] ?? []
            let detail = legs.map { leg -> String in
                let right = leg.input.right == .call ? "Call" : "Put"
                let ratio = group.units > 0
                    ? NSDecimalNumber(decimal: abs(leg.quantity) / Decimal(group.units)).intValue
                    : 1
                let ratioText = ratio > 1 ? " ×\(ratio)" : ""
                return "\(OptionStrategyDisplay.sideText(leg, locale: locale)) \(right)\(ratioText)"
            }
            .joined(separator: " / ")

            let tint: Color = if legs.allSatisfy(\.isLong) {
                AppTheme.ColorToken.positive
            } else if legs.allSatisfy({ !$0.isLong }) {
                AppTheme.ColorToken.negative
            } else {
                style.secondaryText
            }

            return OptionShareStrikeMark(
                strike: OptionStrategyDisplay.double(strike),
                strikeText: NSDecimalNumber(decimal: strike).stringValue,
                detail: detail,
                tint: tint
            )
        }
    }

    private static func boundTint(_ bound: OptionPayoffBoundDecimal, unlimitedIsProfit: Bool) -> Color? {
        switch bound {
        case .unlimited:
            unlimitedIsProfit ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
        case .finite(let value):
            if abs(value) < Decimal(string: "0.005")! {
                nil
            } else {
                value > 0 ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
            }
        }
    }

    static func priceText(_ value: Decimal) -> String {
        let fractionLength = abs(value) > 0 && abs(value) < 1 ? 4 : 2
        return value.formatted(.number.precision(.fractionLength(fractionLength)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
    }

    static func priceText(_ value: Double) -> String {
        let fractionLength = abs(value) > 0 && abs(value) < 1 ? 4 : 2
        return value.formatted(.number.precision(.fractionLength(fractionLength)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
    }
}

private struct OptionShareStrikeMark {
    let strike: Double
    let strikeText: String
    let detail: String
    let tint: Color
}

/// The expiration payoff drawn as a still picture: profit above zero, loss below, every strike
/// labelled with what is bought or sold there, and the underlying's price as a dot.
private struct OptionSharePayoffChart: View {
    let spec: OptionPayoffSpec
    let metrics: OptionPayoffMetrics
    let marks: [OptionShareStrikeMark]
    let spotLabel: String?
    let style: ShareCardStyle

    private static let plotHeight: CGFloat = 116
    private static let labelGap: CGFloat = 8
    private static let labelHeight: CGFloat = 36
    private static let width = OptionShareLayout.plotWidth

    private var priceSpan: Double { max(metrics.priceMax - metrics.priceMin, 0.01) }
    private var pnlSpan: Double { max(metrics.pnlMax - metrics.pnlMin, 0.01) }
    private var haloColor: Color { style.backgroundColors.first ?? .clear }

    var body: some View {
        let labels = strikeLabelLayout()

        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                draw(in: &context)
            }
            .frame(width: Self.width, height: Self.plotHeight)

            if let spotLabel, let spot = spec.underlyingPrice, spot >= metrics.priceMin, spot <= metrics.priceMax {
                spotLabelView(spotLabel, spot: spot)
            }

            if let labels {
                ForEach(Array(marks.enumerated()), id: \.offset) { index, mark in
                    strikeLabel(mark, alignment: labels[index])
                        .anchored(x: x(mark.strike), y: Self.plotHeight + Self.labelGap, alignment: labels[index])
                }
            } else {
                Text(compactLegend)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(style.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(width: Self.width, alignment: .center)
                    .offset(y: Self.plotHeight + Self.labelGap + 6)
            }
        }
        .frame(width: Self.width, height: Self.plotHeight + Self.labelGap + Self.labelHeight, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private func x(_ price: Double) -> CGFloat {
        CGFloat((price - metrics.priceMin) / priceSpan) * Self.width
    }

    private func y(_ pnl: Double) -> CGFloat {
        let inset: CGFloat = 4
        return inset + CGFloat((metrics.pnlMax - pnl) / pnlSpan) * (Self.plotHeight - inset * 2)
    }

    private func draw(in context: inout GraphicsContext) {
        let width = Self.width
        let height = Self.plotHeight
        let zeroY = min(max(y(0), 0), height)
        let positive = AppTheme.ColorToken.positive
        let negative = AppTheme.ColorToken.negative

        for mark in marks {
            var grid = Path()
            grid.move(to: CGPoint(x: x(mark.strike), y: 0))
            grid.addLine(to: CGPoint(x: x(mark.strike), y: height))
            context.stroke(grid, with: .color(style.chartGrid), lineWidth: 1)
        }

        let vertices = OptionPayoffEngine.exactVertices(spec: spec, metrics: metrics)
        let points = vertices.map { CGPoint(x: x($0.price), y: y($0.pnl)) }
        guard let first = points.first, let last = points.last else {
            return
        }

        var area = Path()
        area.move(to: CGPoint(x: first.x, y: zeroY))
        // `addLines` would start a new subpath; the area has to stay one closed shape.
        for point in points {
            area.addLine(to: point)
        }
        area.addLine(to: CGPoint(x: last.x, y: zeroY))
        area.closeSubpath()

        let profitRect = CGRect(x: 0, y: -8, width: width, height: zeroY + 8)
        let lossRect = CGRect(x: 0, y: zeroY, width: width, height: height - zeroY + 8)

        context.drawLayer { layer in
            layer.clip(to: Path(profitRect))
            layer.fill(area, with: .color(positive.opacity(style.chartFillOpacity)))
        }
        context.drawLayer { layer in
            layer.clip(to: Path(lossRect))
            layer.fill(area, with: .color(negative.opacity(style.chartFillOpacity)))
        }

        enum SegmentTone: Equatable {
            case positive
            case negative
            case neutral

            var color: Color {
                switch self {
                case .positive: AppTheme.ColorToken.positive
                case .negative: AppTheme.ColorToken.negative
                case .neutral: Color.primary
                }
            }
        }

        // Group consecutive segments of the same tone so kinks join cleanly and flat $0 lines
        // stay neutral rather than being clipped into a half-green/half-red stroke.
        let strokeStyle = StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
        var currentTone: SegmentTone?
        var currentPath = Path()

        func flushCurrentPath() {
            guard let tone = currentTone, !currentPath.isEmpty else {
                return
            }
            let color = tone == .neutral ? style.secondaryText.opacity(0.6) : tone.color
            context.stroke(currentPath, with: .color(color), style: strokeStyle)
            currentPath = Path()
        }

        for index in 0..<(points.count - 1) {
            let v0 = vertices[index].pnl
            let v1 = vertices[index + 1].pnl
            let tone: SegmentTone = if abs(v0) < 1e-6 && abs(v1) < 1e-6 {
                .neutral
            } else if (v0 + v1) >= 0 {
                .positive
            } else {
                .negative
            }

            if tone != currentTone {
                flushCurrentPath()
                currentTone = tone
                currentPath.move(to: points[index])
            }
            currentPath.addLine(to: points[index + 1])
        }
        flushCurrentPath()

        var zeroLine = Path()
        zeroLine.move(to: CGPoint(x: 0, y: zeroY))
        zeroLine.addLine(to: CGPoint(x: width, y: zeroY))
        context.stroke(zeroLine, with: .color(style.primaryText.opacity(0.2)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))

        if let spot = spec.underlyingPrice, spot >= metrics.priceMin, spot <= metrics.priceMax {
            let spotPoint = CGPoint(x: x(spot), y: y(OptionPayoffEngine.expirationPnL(spec: spec, at: spot)))
            var spotLine = Path()
            spotLine.move(to: CGPoint(x: spotPoint.x, y: 0))
            spotLine.addLine(to: CGPoint(x: spotPoint.x, y: height))
            context.stroke(spotLine, with: .color(style.primaryText.opacity(0.3)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))

            let dot = CGRect(x: spotPoint.x - 6, y: spotPoint.y - 6, width: 12, height: 12)
            context.fill(Path(ellipseIn: dot.insetBy(dx: -3, dy: -3)), with: .color(haloColor))
            context.fill(Path(ellipseIn: dot), with: .color(style.primaryText))
        }
    }

    /// Sits beside the dot, on whichever side of it has room.
    private func spotLabelView(_ text: String, spot: Double) -> some View {
        let dotY = y(OptionPayoffEngine.expirationPnL(spec: spec, at: spot))
        let labelHeight: CGFloat = 20
        let labelY = dotY < Self.plotHeight / 2 ? dotY + 12 : dotY - 12 - labelHeight
        let halfWidth = estimatedShareLabelWidth(text, digitWidth: 7.4, letterWidth: 7.6) / 2 + 7
        let centerX = min(max(x(spot), halfWidth), Self.width - halfWidth)

        return Text(text)
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(style.secondaryText)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .frame(height: labelHeight)
            .background(haloColor.opacity(0.92), in: Capsule())
            .anchored(x: centerX, y: labelY, alignment: .center)
    }

    private func strikeLabel(_ mark: OptionShareStrikeMark, alignment: HorizontalAlignment) -> some View {
        let inset: Edge.Set = alignment == .leading ? .leading : (alignment == .trailing ? .trailing : [])

        return VStack(alignment: alignment, spacing: 2) {
            Text(mark.strikeText)
                .font(.system(size: 15, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(style.primaryText)

            Text(mark.detail)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(mark.tint)
        }
        .lineLimit(1)
        .fixedSize()
        .padding(inset, 5)
    }

    /// Labels sit on alternating sides of their strike line, so neighbours lean apart. `nil`
    /// when they would still collide; the chart then lists the strikes in one line instead.
    private func strikeLabelLayout() -> [HorizontalAlignment]? {
        guard !marks.isEmpty else {
            return []
        }

        let alignments: [HorizontalAlignment] = marks.indices.map { index in
            if marks.count == 1 { return .center }
            if marks.count == 3, index == 1 { return .center }
            if index == 0 { return .trailing }
            if index == marks.count - 1 { return .leading }
            return index.isMultiple(of: 2) ? .trailing : .leading
        }

        var previousMaxX: CGFloat = -.infinity
        for (index, mark) in marks.enumerated() {
            let alignment = alignments[index]
            let padding: CGFloat = alignment == .center ? 0 : 5
            let width = max(
                estimatedShareLabelWidth(mark.strikeText, digitWidth: 9.4, letterWidth: 9.4),
                estimatedShareLabelWidth(mark.detail, digitWidth: 6.8, letterWidth: 7)
            ) + padding
            let anchor = x(mark.strike)
            let minX: CGFloat = switch alignment {
            case .trailing: anchor - width
            case .leading: anchor
            default: anchor - width / 2
            }
            let maxX = minX + width
            guard minX >= -OptionShareLayout.panelInset + 4,
                  maxX <= Self.width + OptionShareLayout.panelInset - 4,
                  minX >= previousMaxX + 6 else {
                return nil
            }
            previousMaxX = maxX
        }
        return alignments
    }

    private var compactLegend: String {
        marks.map { "\($0.detail) \($0.strikeText)" }.joined(separator: " · ")
    }
}

private func estimatedShareLabelWidth(_ text: String, digitWidth: CGFloat, letterWidth: CGFloat) -> CGFloat {
    text.reduce(CGFloat.zero) { total, character in
        if !character.isASCII {
            return total + letterWidth * 1.55
        }
        return total + (character.isNumber ? digitWidth : letterWidth)
    }
}

// MARK: - Timeline panel

/// For legs that expire on different dates, which have no single expiration payoff: when each
/// part expires and what is held there.
private struct OptionShareTimelinePanel: View {
    let group: OptionStrategyGroup
    let baseSymbol: String
    let underlyingPrice: Double?
    let locale: Locale
    let style: ShareCardStyle

    private static let height: CGFloat = 166
    private static let trackY: CGFloat = 58
    private static let trackInset: CGFloat = 10
    private static let width = OptionShareLayout.plotWidth

    var body: some View {
        VStack(spacing: 0) {
            timeline
                .padding(.horizontal, OptionShareLayout.panelInset)
                .padding(.top, 20)

            Rectangle()
                .fill(style.divider)
                .frame(height: 1)

            OptionShareMetricRow(columns: [
                .init(
                    title: OptionStrategyDisplay.netPremiumTitle(group, locale: locale),
                    value: OptionStrategyDisplay.netPremiumText(group)
                ),
                .init(
                    title: L10n.string("position_detail.market_value", locale: locale),
                    value: AppFormatter.money(group.marketValue)
                ),
                .init(
                    title: baseSymbol,
                    value: AppFormatter.money(underlyingPrice)
                )
            ], style: style)
        }
    }

    private var expirations: [Int] { group.expirations }

    /// Node positions in proportion to the days left, spread evenly when any label would crowd.
    private var nodeXs: [CGFloat] {
        let start = Self.trackInset
        let end = Self.width - Self.trackInset
        let days = expirations.map { CGFloat(OptionStrategyDisplay.daysToExpiration($0) ?? 0) }
        let maxDays = days.max() ?? 0
        let evenly = expirations.indices.map { start + (end - start) * CGFloat($0 + 1) / CGFloat(expirations.count) }
        guard maxDays > 0 else {
            return evenly
        }

        let proportional = days.map { start + (end - start) * $0 / maxDays }
        return fitsWithoutOverlap(proportional) ? proportional : evenly
    }

    private func fitsWithoutOverlap(_ xs: [CGFloat]) -> Bool {
        let minBoundsX = -OptionShareLayout.panelInset + 4
        let maxBoundsX = Self.width + OptionShareLayout.panelInset - 4

        let todayTitle = L10n.string("position_detail.today", locale: locale)
        let todayDate = Self.todayText()
        let todayWidth = max(
            estimatedShareLabelWidth(todayTitle, digitWidth: 7.4, letterWidth: 7.6),
            estimatedShareLabelWidth(todayDate, digitWidth: 9.4, letterWidth: 9.4)
        )

        var previousNodeX = Self.trackInset
        var previousDateMaxX = todayWidth
        var previousLegsMaxX: CGFloat = -.infinity

        for (index, expiration) in expirations.enumerated() {
            let x = xs[index]
            guard x - previousNodeX >= 24 else {
                return false
            }
            previousNodeX = x

            let align = alignment(forNodeAt: index, x: x)
            let anchor = anchorX(x, alignment: align)

            let days = OptionStrategyDisplay.daysToExpiration(expiration).map { L10n.OptionStrategy.days($0, locale: locale) }
                ?? AppFormatter.placeholder
            let date = OptionStrategyDisplay.shortExpiration(expiration)
            let dateWidth = max(
                estimatedShareLabelWidth(days, digitWidth: 7.4, letterWidth: 7.6),
                estimatedShareLabelWidth(date, digitWidth: 9.4, letterWidth: 9.4)
            )
            let dateSpan = horizontalSpan(anchor: anchor, width: dateWidth, alignment: align)
            guard dateSpan.minX >= minBoundsX,
                  dateSpan.maxX <= maxBoundsX,
                  dateSpan.minX >= previousDateMaxX + 10 else {
                return false
            }
            previousDateMaxX = dateSpan.maxX

            let legsWidth = legs(at: expiration).prefix(2).reduce(CGFloat.zero) { currentMax, leg in
                let line1 = "\(OptionStrategyDisplay.sideText(leg, locale: locale)) \(OptionStrategyDisplay.contractText(leg, showsExpiration: false))"
                let line2 = "\(OptionStrategyDisplay.signedQuantity(leg)) · \(L10n.OptionStrategy.averageCost(OptionStrategyDisplay.optionPrice(leg.input.averageCost), locale: locale))"
                let width = max(
                    estimatedShareLabelWidth(line1, digitWidth: 8.2, letterWidth: 8.4),
                    estimatedShareLabelWidth(line2, digitWidth: 7.4, letterWidth: 7.6)
                )
                return max(currentMax, width)
            }
            let legsSpan = horizontalSpan(anchor: anchor, width: legsWidth, alignment: align)
            guard legsSpan.minX >= minBoundsX,
                  legsSpan.maxX <= maxBoundsX,
                  legsSpan.minX >= previousLegsMaxX + 10 else {
                return false
            }
            previousLegsMaxX = legsSpan.maxX
        }
        return true
    }

    private func horizontalSpan(anchor: CGFloat, width: CGFloat, alignment: HorizontalAlignment) -> (minX: CGFloat, maxX: CGFloat) {
        let minX: CGFloat = switch alignment {
        case .trailing: anchor - width
        case .leading: anchor
        default: anchor - width / 2
        }
        return (minX, minX + width)
    }

    private var timeline: some View {
        let xs = nodeXs

        return ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                let y = Self.trackY
                let start = Self.trackInset
                let end = Self.width - Self.trackInset

                var track = Path()
                track.move(to: CGPoint(x: start, y: y))
                track.addLine(to: CGPoint(x: end, y: y))
                context.stroke(track, with: .color(style.primaryText.opacity(0.12)), style: StrokeStyle(lineWidth: 4, lineCap: .round))

                if let firstX = xs.first {
                    var elapsed = Path()
                    elapsed.move(to: CGPoint(x: start, y: y))
                    elapsed.addLine(to: CGPoint(x: firstX, y: y))
                    context.stroke(elapsed, with: .color(style.primaryText), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                }

                let halo = style.backgroundColors.first ?? .clear
                let today = CGRect(x: start - 6, y: y - 6, width: 12, height: 12)
                context.fill(Path(ellipseIn: today.insetBy(dx: -3, dy: -3)), with: .color(halo))
                context.fill(Path(ellipseIn: today), with: .color(style.primaryText))

                for (index, expiration) in expirations.enumerated() {
                    let node = CGRect(x: xs[index] - 8, y: y - 8, width: 16, height: 16)
                    context.fill(Path(ellipseIn: node), with: .color(halo))
                    context.stroke(Path(ellipseIn: node), with: .color(tint(for: legs(at: expiration))), lineWidth: 4)
                }
            }
            .frame(width: Self.width, height: Self.height)

            dateLabel(
                title: L10n.string("position_detail.today", locale: locale),
                date: Self.todayText(),
                alignment: .leading
            )
            .anchored(x: 0, y: 0, alignment: .leading)

            ForEach(Array(expirations.enumerated()), id: \.element) { index, expiration in
                let alignment = alignment(forNodeAt: index, x: xs[index])
                let days = OptionStrategyDisplay.daysToExpiration(expiration).map { L10n.OptionStrategy.days($0, locale: locale) }

                dateLabel(
                    title: days ?? AppFormatter.placeholder,
                    date: OptionStrategyDisplay.shortExpiration(expiration),
                    alignment: alignment
                )
                .anchored(x: anchorX(xs[index], alignment: alignment), y: 0, alignment: alignment)

                legsLabel(legs(at: expiration), alignment: alignment)
                    .anchored(x: anchorX(xs[index], alignment: alignment), y: Self.trackY + 22, alignment: alignment)
            }
        }
        .frame(width: Self.width, height: Self.height, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private func legs(at expiration: Int) -> [OptionStrategyLeg] {
        group.legs.filter { $0.input.expiration == expiration }
    }

    private func tint(for legs: [OptionStrategyLeg]) -> Color {
        if legs.allSatisfy(\.isLong) { return AppTheme.ColorToken.positive }
        if legs.allSatisfy({ !$0.isLong }) { return AppTheme.ColorToken.negative }
        return style.primaryText
    }

    private func alignment(forNodeAt index: Int, x: CGFloat) -> HorizontalAlignment {
        if index == expirations.count - 1, x > Self.width - 60 {
            return .trailing
        }
        return .center
    }

    private func anchorX(_ x: CGFloat, alignment: HorizontalAlignment) -> CGFloat {
        alignment == .trailing ? Self.width : x
    }

    private func dateLabel(title: String, date: String, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(title)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(style.metricTitleText)

            Text(date)
                .font(.system(size: 15, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(style.primaryText)
        }
        .lineLimit(1)
        .fixedSize()
    }

    private func legsLabel(_ legs: [OptionStrategyLeg], alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 6) {
            ForEach(legs.prefix(2), id: \.id) { leg in
                VStack(alignment: alignment, spacing: 3) {
                    Text("\(OptionStrategyDisplay.sideText(leg, locale: locale)) \(OptionStrategyDisplay.contractText(leg, showsExpiration: false))")
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(OptionStrategyDisplay.sideTint(leg))

                    Text("\(OptionStrategyDisplay.signedQuantity(leg)) · \(L10n.OptionStrategy.averageCost(OptionStrategyDisplay.optionPrice(leg.input.averageCost), locale: locale))")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(style.metricTitleText)
                }
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    private static func todayText(now: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        let parts = calendar.dateComponents([.month, .day], from: now)
        return "\(parts.month ?? 0)/\(parts.day ?? 0)"
    }
}

// MARK: - Metric row

/// Three figures under a panel's picture; the middle one is wider, for two breakevens.
private struct OptionShareMetricRow: View {
    struct Column {
        let title: String
        let value: String
        var tint: Color?
    }

    let columns: [Column]
    let style: ShareCardStyle

    var body: some View {
        let sideWidth = OptionShareLayout.panelWidth / 3.5
        let middleWidth = OptionShareLayout.panelWidth - sideWidth * 2

        HStack(spacing: 0) {
            ForEach(Array(columns.prefix(3).enumerated()), id: \.offset) { index, column in
                if index > 0 {
                    Rectangle()
                        .fill(style.divider)
                        .frame(width: 1)
                        .padding(.vertical, 12)
                }

                let alignment: HorizontalAlignment = index == 0 ? .leading : (index == 2 ? .trailing : .center)
                VStack(alignment: alignment, spacing: 5) {
                    Text(column.title)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(style.metricTitleText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)

                    Text(column.value)
                        .font(.system(size: 18, weight: .black, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(column.tint ?? style.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                }
                .padding(.leading, index == 0 ? OptionShareLayout.panelInset : 8)
                .padding(.trailing, index == 2 ? OptionShareLayout.panelInset : 8)
                .padding(.top, 13)
                .padding(.bottom, 15)
                .frame(
                    width: (index == 1 ? middleWidth : sideWidth) - (index > 0 ? 1 : 0),
                    alignment: Alignment(horizontal: alignment, vertical: .center)
                )
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Placement

private extension View {
    /// Places the view's top edge at `y` and its leading, centre or trailing edge at `x`, at its
    /// natural size, inside a top-leading `ZStack`.
    func anchored(x: CGFloat, y: CGFloat, alignment: HorizontalAlignment) -> some View {
        frame(width: 0, alignment: Alignment(horizontal: alignment, vertical: .top))
            .offset(x: x, y: y)
    }
}
