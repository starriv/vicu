import Charts
import SwiftUI
import UIKit

struct PositionsSharePayload: Identifiable {
    let id = UUID()
    let positions: [Holding]
    let account: AlpacaAccount?

    /// What the poster lists: share positions as they are, option positions grouped into the
    /// strategies they form, largest unrealized profit or loss first.
    let holdings: [PositionsShareHolding]

    init(positions: [Holding], account: AlpacaAccount?) {
        self.positions = positions
        self.account = account
        self.holdings = Self.holdings(for: positions)
    }

    private static func holdings(for positions: [Holding]) -> [PositionsShareHolding] {
        let options = positions.filter { $0.assetCategory == .option }
        var result = positions
            .filter { $0.assetCategory != .option }
            .map(PositionsShareHolding.init(position:))

        // Deliberately no `stocks:`: shares stay in their own row, so a covered call or a collar
        // lists its shares and its options apart rather than counting the shares twice.
        for item in OptionPositionListItem.items(for: options) {
            switch item {
            case .position(let position):
                result.append(PositionsShareHolding(position: position))
            case .strategy(let group, let positionsBySymbol):
                let currencyCode = group.legs.first
                    .flatMap { positionsBySymbol[$0.input.symbol]?.currencyCode } ?? "USD"
                result.append(PositionsShareHolding(group: group, currencyCode: currencyCode))
            }
        }

        // Biggest movers first, gains and losses alike, so a strategy whose net value is small
        // still makes the list when its result is large.
        return result.sorted { lhs, rhs in
            let lhsResult = abs(lhs.unrealizedPL ?? 0)
            let rhsResult = abs(rhs.unrealizedPL ?? 0)
            if lhsResult != rhsResult {
                return lhsResult > rhsResult
            }
            let lhsValue = abs(lhs.marketValue ?? 0)
            let rhsValue = abs(rhs.marketValue ?? 0)
            if lhsValue != rhsValue {
                return lhsValue > rhsValue
            }
            return lhs.id < rhs.id
        }
    }

    var currencyCode: String {
        account?.currency ?? "USD"
    }

    /// The holdings the totals and the allocation can add up: those in the account's currency.
    private var countedPositions: [Holding] {
        positions.inCurrency(currencyCode)
    }

    var totalUnrealizedPL: Decimal? {
        Self.sum(countedPositions.map(\.unrealizedPL))
    }

    var totalUnrealizedPLPercent: Double? {
        guard let totalUnrealizedPL,
              let totalCostBasis = Self.sumAbsolute(countedPositions.map(\.costBasis)),
              totalCostBasis != 0 else {
            return nil
        }

        return NSDecimalNumber(decimal: totalUnrealizedPL / totalCostBasis).doubleValue
    }

    /// The holdings that are valued in the account's currency.
    var countedHoldings: [PositionsShareHolding] {
        holdings.filter { $0.currencyCode.caseInsensitiveCompare(currencyCode) == .orderedSame }
    }

    func visibleRows(limit: Int) -> [PositionsShareHolding] {
        Array(holdings.prefix(limit))
    }

    func allocationSlices(limit: Int, locale: Locale) -> [PositionsShareAllocationSlice] {
        let counted = countedHoldings
        let valued = counted.compactMap { holding -> PositionsShareAllocationEntry? in
            guard let marketValue = holding.marketValue, marketValue != 0 else {
                return nil
            }
            return PositionsShareAllocationEntry(
                id: holding.id,
                title: holding.title(locale: locale),
                value: abs(marketValue)
            )
        }
        .sorted { lhs, rhs in
            if lhs.value != rhs.value {
                return lhs.value > rhs.value
            }
            if lhs.title != rhs.title {
                return lhs.title < rhs.title
            }
            return lhs.id < rhs.id
        }

        // Without market values every holding weighs the same.
        let entries = valued.isEmpty
            ? counted.map { PositionsShareAllocationEntry(id: $0.id, title: $0.title(locale: locale), value: 1) }
            : valued
        return allocationSlices(from: entries, limit: limit, locale: locale)
    }

    private func allocationSlices(
        from entries: [PositionsShareAllocationEntry],
        limit: Int,
        locale: Locale
    ) -> [PositionsShareAllocationSlice] {
        guard !entries.isEmpty else {
            return []
        }

        let total = entries.reduce(Decimal.zero) { $0 + $1.value }
        let maximumSliceCount = max(limit, 1)
        let visibleEntryCount = entries.count > maximumSliceCount
            ? maximumSliceCount - 1
            : entries.count
        let visibleEntries = Array(entries.prefix(visibleEntryCount))
        let hiddenValue = entries.dropFirst(visibleEntryCount).reduce(Decimal.zero) { $0 + $1.value }

        let visibleSlices = visibleEntries.enumerated().map { index, entry in
            PositionsShareAllocationSlice(
                id: entry.id,
                title: entry.title,
                value: NSDecimalNumber(decimal: entry.value).doubleValue,
                percentText: Self.percentText(entry.value, total: total),
                color: Self.palette[index % Self.palette.count]
            )
        }

        guard hiddenValue > 0 else {
            return visibleSlices
        }

        return visibleSlices + [
            PositionsShareAllocationSlice(
                id: "others",
                title: L10n.PositionsShare.other(locale: locale),
                value: NSDecimalNumber(decimal: hiddenValue).doubleValue,
                percentText: Self.percentText(hiddenValue, total: total),
                color: Self.palette[visibleSlices.count % Self.palette.count]
            )
        ]
    }

    private static func sum(_ values: [String?]) -> Decimal? {
        guard !values.isEmpty else {
            return nil
        }

        var total: Decimal = 0
        for raw in values {
            guard let decimal = NumberParser.decimal(from: raw) else {
                return nil
            }
            total += decimal
        }
        return total
    }

    private static func sumAbsolute(_ values: [String?]) -> Decimal? {
        guard !values.isEmpty else {
            return nil
        }

        var total: Decimal = 0
        for raw in values {
            guard let decimal = NumberParser.decimal(from: raw) else {
                return nil
            }
            total += abs(decimal)
        }
        return total
    }

    private static func percentText(_ value: Decimal, total: Decimal) -> String {
        guard total > 0 else {
            return AppFormatter.placeholder
        }

        return AppFormatter.percent(NSDecimalNumber(decimal: value / total).doubleValue, fractionLength: 0)
    }

    private static let palette: [Color] = [
        Color(red: 0.290, green: 0.435, blue: 0.647),
        Color(red: 0.239, green: 0.569, blue: 0.549),
        Color(red: 0.831, green: 0.635, blue: 0.298),
        Color(red: 0.486, green: 0.435, blue: 0.624),
        Color(red: 0.557, green: 0.588, blue: 0.643),
        Color(red: 0.784, green: 0.478, blue: 0.420)
    ]
}

struct PositionsShareHeaderButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 17, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .offset(y: -1)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(PositionsShareCircleButtonModifier())
        .accessibilityLabel(L10n.Positions.share)
    }
}

struct PositionsShareSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale
    let payload: PositionsSharePayload

    var body: some View {
        SharePosterSheet(
            title: L10n.PositionsShare.title,
            previewAccessibility: L10n.PositionsShare.previewAccessibility,
            sharePreviewTitle: L10n.PositionsShare.sharePreviewTitle(count: payload.holdings.count, locale: locale),
            aspectRatio: 3.0 / 4.0,
            renderTriggerID: "\(payload.id)-\(locale.identifier)-\(colorScheme)",
            render: {
                Self.makeRenderedImage(payload: payload, locale: locale, colorScheme: colorScheme)
            }
        )
    }

    @MainActor
    static func makeRenderedImage(
        payload: PositionsSharePayload,
        locale: Locale,
        colorScheme: ColorScheme
    ) -> AssetRenderedShareImage? {
        let content = PositionsShareCard(payload: payload, locale: locale)
            .frame(width: 600, height: 800)
            .environment(\.colorScheme, colorScheme)
            .environment(\.locale, locale)

        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(width: 600, height: 800)
        renderer.scale = 2.0
        return renderer.uiImage.flatMap(AssetRenderedShareImage.init(image:))
    }
}

private struct PositionsShareCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let payload: PositionsSharePayload
    let locale: Locale

    private let allocationLimit = 4
    private let rowLimit = 5

    private var style: ShareCardStyle {
        ShareCardStyle(colorScheme: colorScheme)
    }

    private var rows: [PositionsShareHolding] {
        payload.visibleRows(limit: rowLimit)
    }

    private var hiddenCount: Int {
        max(payload.holdings.count - rows.count, 0)
    }

    private var totalUnrealizedTint: Color {
        PositionDisplay.tint(for: payload.totalUnrealizedPL)
    }

    private var isUnrealizedPositive: Bool {
        if let pl = payload.totalUnrealizedPL {
            return pl >= 0
        }
        return (payload.totalUnrealizedPLPercent ?? 0) >= 0
    }

    private var totalUnrealizedPercentText: String? {
        payload.totalUnrealizedPLPercent.map { AppFormatter.signedPercent($0) }
    }

    private var allocationSlices: [PositionsShareAllocationSlice] {
        payload.allocationSlices(limit: allocationLimit, locale: locale)
    }

    var body: some View {
        ZStack {
            ShareCardBackground(
                accentTint: totalUnrealizedTint,
                style: style
            )

            VStack(alignment: .leading, spacing: 0) {
                header

                performanceHero
                    .padding(.top, 16)

                allocationCard
                    .padding(.top, 14)

                holdingsHeader
                    .padding(.top, 16)

                holdingsTableCard
                    .padding(.top, 10)

                Spacer(minLength: 10)

                ShareCardFooter(
                    timestampText: Date.now.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)),
                    style: style
                )
            }
            .padding(36)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(L10n.PositionsShare.portfolioSnapshot(locale: locale))
                .font(.system(size: 32, weight: .black, design: .rounded))
                .foregroundStyle(style.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.72)

            Spacer(minLength: 8)

            Text(L10n.PositionsShare.sharePreviewTitle(count: payload.holdings.count, locale: locale))
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(style.badgeText)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(style.badgeBackground, in: Capsule())
                .lineLimit(1)
        }
    }

    private var performanceHero: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.PositionsShare.unrealizedPL(locale: locale))
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(style.metricTitleText)
                .lineLimit(1)

            HStack(alignment: .center, spacing: 12) {
                Text(AppFormatter.signedCompactMoney(payload.totalUnrealizedPL, currencyCode: payload.currencyCode))
                    .font(.system(size: 46, weight: .black, design: .rounded))
                    .monospacedDigit()
                    .tracking(-1.0)
                    .foregroundStyle(totalUnrealizedTint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)

                if let totalUnrealizedPercentText {
                    HStack(spacing: 5) {
                        Image(systemName: isUnrealizedPositive ? "arrow.up.right" : "arrow.down.right")
                            .font(.system(size: 12, weight: .bold))

                        Text(totalUnrealizedPercentText)
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .monospacedDigit()
                    }
                    .foregroundStyle(style.secondaryText)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(style.pillBackground, in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(style.metricBorder, lineWidth: 1)
                    }
                }

                Spacer(minLength: 0)
            }
        }
    }

    private var allocationCard: some View {
        HStack(alignment: .center, spacing: 20) {
            PositionsSharePieChart(
                slices: allocationSlices,
                positionCount: payload.countedHoldings.count,
                style: style,
                locale: locale
            )
            .frame(width: 136, height: 136)

            PositionsShareLegend(
                slices: allocationSlices,
                locale: locale,
                style: style
            )
        }
        .padding(.vertical, 13)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(style.metricBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(style.metricBorder, lineWidth: 1)
        }
    }

    private var holdingsHeader: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(L10n.PositionsShare.holdings(locale: locale))
                .font(.system(size: 17, weight: .black, design: .rounded))
                .foregroundStyle(style.primaryText)

            Spacer()

            if hiddenCount > 0 {
                Text(L10n.PositionsShare.morePositions(count: hiddenCount, locale: locale))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(style.tertiaryText)
            }
        }
    }

    private var holdingsTableCard: some View {
        VStack(spacing: 0) {
            PositionsShareTableHeader(style: style, locale: locale)

            Rectangle()
                .fill(style.divider)
                .frame(height: 1)

            ForEach(rows) { holding in
                PositionsShareTableRow(
                    holding: holding,
                    locale: locale,
                    style: style
                )

                if holding.id != rows.last?.id {
                    Rectangle()
                        .fill(style.divider)
                        .frame(height: 1)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 6)
        .background(style.metricBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(style.metricBorder, lineWidth: 1)
        }
    }
}

private struct PositionsSharePieChart: View {
    let slices: [PositionsShareAllocationSlice]
    let positionCount: Int
    let style: ShareCardStyle
    let locale: Locale

    var body: some View {
        ZStack {
            Chart(slices) { slice in
                SectorMark(
                    angle: .value(L10n.PositionsShare.allocation(locale: locale), slice.value),
                    innerRadius: .ratio(0.65),
                    angularInset: 1.5
                )
                .cornerRadius(4)
                .foregroundStyle(slice.color)
            }
            .chartLegend(.hidden)

            VStack(spacing: 1) {
                Text("\(positionCount)")
                    .font(.system(size: 26, weight: .black, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(style.primaryText)

                Text(L10n.PositionsShare.positionCount(count: positionCount, locale: locale))
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(style.tertiaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .frame(width: 72)
        }
    }
}

private struct PositionsShareLegend: View {
    let slices: [PositionsShareAllocationSlice]
    let locale: Locale
    let style: ShareCardStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(L10n.PositionsShare.allocation(locale: locale))
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(style.metricTitleText)
                .lineLimit(1)

            ForEach(slices) { slice in
                HStack(spacing: 8) {
                    Circle()
                        .fill(slice.color)
                        .frame(width: 8, height: 8)

                    Text(slice.title)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(style.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.70)

                    Spacer(minLength: 8)

                    Text(slice.percentText)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(style.secondaryText)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PositionsShareTableHeader: View {
    let style: ShareCardStyle
    let locale: Locale

    var body: some View {
        HStack(spacing: 8) {
            Text(L10n.PositionsShare.assetCode(locale: locale))
                .frame(width: PositionsShareTableRow.assetWidth, alignment: .leading)

            Text(L10n.PositionsShare.entryPrice(locale: locale))
                .frame(width: PositionsShareTableRow.priceWidth, alignment: .trailing)

            Text(L10n.PositionsShare.latestPrice(locale: locale))
                .frame(width: PositionsShareTableRow.priceWidth, alignment: .trailing)

            Text(L10n.PositionsShare.unrealizedPL(locale: locale))
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .bold, design: .rounded))
        .foregroundStyle(style.metricTitleText)
        .lineLimit(1)
        .minimumScaleFactor(0.68)
        .padding(.bottom, 8)
    }
}

private struct PositionsShareTableRow: View {
    static let assetWidth: CGFloat = 168
    static let priceWidth: CGFloat = 88

    let holding: PositionsShareHolding
    let locale: Locale
    let style: ShareCardStyle

    var body: some View {
        HStack(spacing: 8) {
            assetCell
                .frame(width: Self.assetWidth, alignment: .leading)

            Text(holding.entryPriceText)
                .frame(width: Self.priceWidth, alignment: .trailing)

            Text(holding.latestPriceText)
                .frame(width: Self.priceWidth, alignment: .trailing)

            Text(AppFormatter.signedCompactMoney(holding.unrealizedPL, currencyCode: holding.currencyCode))
                .foregroundStyle(PositionDisplay.tint(for: holding.unrealizedPL))
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.system(size: 15, weight: .bold, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(style.secondaryText)
        .lineLimit(1)
        .minimumScaleFactor(0.60)
        .padding(.vertical, 6.5)
    }

    @ViewBuilder
    private var assetCell: some View {
        if let subtitle = holding.subtitle(locale: locale) {
            VStack(alignment: .leading, spacing: 2) {
                Text(holding.title(locale: locale))
                    .font(.system(size: 15, weight: .black, design: .rounded))
                    .foregroundStyle(style.primaryText)
                    .minimumScaleFactor(0.62)

                Text(subtitle)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(style.tertiaryText)
                    .minimumScaleFactor(0.8)
            }
            .lineLimit(1)
        } else {
            Text(holding.title(locale: locale))
                .font(.system(size: 16, weight: .black, design: .rounded))
                .monospaced()
                .foregroundStyle(style.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.64)
        }
    }
}

/// One line of the poster: a share position, a lone option contract, or an option strategy.
struct PositionsShareHolding: Identifiable {
    fileprivate enum Kind {
        case position(Holding)
        case option(Holding, OptionStrategyLegInput)
        case strategy(OptionStrategyGroup)
    }

    let id: String
    let currencyCode: String
    let marketValue: Decimal?
    let unrealizedPL: Decimal?
    fileprivate let kind: Kind

    init(position: Holding) {
        id = "position|\(position.id)"
        currencyCode = position.currencyCode
        marketValue = NumberParser.decimal(from: position.marketValue)
        unrealizedPL = NumberParser.decimal(from: position.unrealizedPL)
        if position.assetCategory == .option, let input = OptionStrategyLegInput(position: position) {
            kind = .option(position, input)
        } else {
            kind = .position(position)
        }
    }

    init(group: OptionStrategyGroup, currencyCode: String) {
        id = "strategy|\(group.id)"
        self.currencyCode = currencyCode
        marketValue = group.marketValue
        unrealizedPL = group.unrealizedProfitLoss
        kind = .strategy(group)
    }

    /// "BOXX", "MSFT Call 470", "AAPL Iron condor".
    func title(locale: Locale) -> String {
        switch kind {
        case .position(let position):
            PositionDisplay.normalizedSymbol(position.symbol)
        case .option(_, let input):
            Self.contractTitle(input)
        case .strategy(let group):
            if group.kind.isSingleLeg, let leg = group.legs.first {
                Self.contractTitle(leg.input)
            } else {
                "\(OCCOptionSymbol.baseUnderlying(from: group.underlying)) \(L10n.OptionStrategy.kind(group.kind, locale: locale))"
            }
        }
    }

    /// "12/11 · +10 contracts" for a contract, "12/9 · 10×" for a strategy; none for shares.
    func subtitle(locale: Locale) -> String? {
        switch kind {
        case .position:
            nil
        case .option(_, let input):
            Self.contractSubtitle(expiration: input.expiration, quantity: input.quantity, locale: locale)
        case .strategy(let group):
            if group.kind.isSingleLeg, let leg = group.legs.first {
                Self.contractSubtitle(expiration: leg.input.expiration, quantity: leg.quantity, locale: locale)
            } else {
                Self.strategySubtitle(group, locale: locale)
            }
        }
    }

    var entryPriceText: String {
        switch kind {
        case .position(let position), .option(let position, _):
            AppFormatter.money(position.averageEntryPrice, currencyCode: position.currencyCode)
        case .strategy(let group):
            if group.kind.isSingleLeg, let leg = group.legs.first {
                AppFormatter.money(leg.input.averageCost, currencyCode: currencyCode)
            } else {
                AppFormatter.money(Self.perShare(group.netCost, group: group), currencyCode: currencyCode)
            }
        }
    }

    var latestPriceText: String {
        switch kind {
        case .position(let position), .option(let position, _):
            AppFormatter.money(position.currentPrice, currencyCode: position.currencyCode)
        case .strategy(let group):
            if group.kind.isSingleLeg, let leg = group.legs.first {
                AppFormatter.money(leg.input.price, currencyCode: currencyCode)
            } else {
                AppFormatter.money(Self.perShare(group.marketValue, group: group), currencyCode: currencyCode)
            }
        }
    }

    /// A strategy's price the way a combination order quotes it: per share of one unit,
    /// negative for a credit.
    private static func perShare(_ total: Decimal?, group: OptionStrategyGroup) -> Decimal? {
        guard let total, group.units > 0, let multiplier = group.legs.first?.input.multiplier, multiplier > 0 else {
            return nil
        }
        return total / (Decimal(group.units) * multiplier)
    }

    private static func contractTitle(_ input: OptionStrategyLegInput) -> String {
        let right = input.right == .call ? "Call" : "Put"
        let strike = NSDecimalNumber(decimal: input.strike).stringValue
        return "\(OCCOptionSymbol.baseUnderlying(from: input.underlying)) \(right) \(strike)"
    }

    private static func contractSubtitle(expiration: Int, quantity: Decimal, locale: Locale) -> String {
        let magnitude = abs(quantity)
        let count = NSDecimalNumber(decimal: magnitude).stringValue
        let signed = quantity < 0 ? "-\(count)" : "+\(count)"
        let unit = magnitude == 1
            ? L10n.PositionDetail.quantityUnitContract(locale: locale)
            : L10n.PositionDetail.quantityUnitContracts(locale: locale)
        return "\(OptionStrategyDisplay.shortExpiration(expiration)) · \(signed) \(unit)"
    }

    private static func strategySubtitle(_ group: OptionStrategyGroup, locale: Locale) -> String {
        let expirations = group.expirations
        let dates: String = if let first = expirations.first, let last = expirations.last, first != last {
            "\(OptionStrategyDisplay.shortExpiration(first)) – \(OptionStrategyDisplay.shortExpiration(last))"
        } else {
            expirations.first.map(OptionStrategyDisplay.shortExpiration) ?? AppFormatter.placeholder
        }
        return "\(dates) · \(L10n.OptionStrategy.units(group.units, locale: locale))"
    }
}

private struct PositionsShareAllocationEntry {
    let id: String
    let title: String
    let value: Decimal
}

struct PositionsShareAllocationSlice: Identifiable {
    let id: String
    let title: String
    let value: Double
    let percentText: String
    let color: Color
}

private struct PositionsShareCircleButtonModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.tint(Color.white.opacity(0.10)).interactive(), in: .circle)
        } else {
            content
                .background(.ultraThinMaterial, in: Circle())
                .overlay {
                    Circle()
                        .strokeBorder(Color(.separator).opacity(0.16))
                }
        }
    }
}
