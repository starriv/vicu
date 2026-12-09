import Charts
import SwiftUI

enum HomeHoldingsGrouping: String, CaseIterable, Identifiable {
    case holding
    case category

    var id: String { rawValue }
}

/// Everything held on one underlying: its shares and the option strategies written on it.
struct HomeUnderlyingHolding: Equatable {
    let symbol: String
    let positions: [Holding]
    /// The share position, when there is one.
    let stock: Holding?
    let strategies: [OptionStrategyGroup]

    /// The one multi-leg strategy that makes up the whole holding, when that is all there is.
    var soleStrategy: OptionStrategyGroup? {
        guard stock == nil,
              strategies.count == 1,
              let strategy = strategies.first,
              !strategy.kind.isSingleLeg else {
            return nil
        }
        let coveredSymbols = Set(strategy.legs.map(\.input.symbol))
        let allPositionsCovered = positions.allSatisfy { position in
            coveredSymbols.contains(OCCOptionSymbol(position.symbol)?.symbol ?? position.symbol.uppercased())
        }
        return allPositionsCovered ? strategy : nil
    }
}

struct HomeHoldingsSegment: Identifiable, Equatable {
    enum Kind: Equatable {
        /// A holding that is a single share position.
        case position(Holding)
        /// A holding that includes options, netted across its legs.
        case underlying(HomeUnderlyingHolding)
        case category(PortfolioAllocationCategory)
        case others(count: Int)
        case cash
    }

    let id: String
    let kind: Kind
    /// Absolute net market value, or the cash balance.
    let value: Double
    /// Share of the ring, `0...1`.
    let weight: Double
    let unrealizedPL: Double?
    /// Share of the ring's sweep. Equals `weight` unless small segments were lifted to the visible minimum;
    /// only the drawing and hit-testing use it, every label shows `weight`.
    var displayWeight: Double = 0
}

enum HomeHoldingsSegments {
    /// Position segments shown individually before the remainder is merged into one "others" segment.
    static let maximumPositionSegments = 7
    /// Smallest sweep a segment is drawn with (9°), so that it stays visible and tappable past the gaps.
    static let minimumDisplayWeight = 0.025

    /// Sweep shares with every segment lifted to at least `minimum`. The lift is taken from the segments
    /// above the minimum in proportion to their size, so their order and relative sizes are unchanged.
    static func displayWeights(for weights: [Double], minimum: Double = minimumDisplayWeight) -> [Double] {
        let clamped = weights.map { $0.isFinite && $0 > 0 ? $0 : 0 }
        let total = clamped.reduce(0, +)
        guard total > 0 else { return clamped }

        let shares = clamped.map { $0 / total }
        let floor = min(max(minimum, 0), 1 / Double(shares.count))
        var lifted = Set<Int>()

        while lifted.count < shares.count {
            let freeSum = shares.indices.reduce(0) { lifted.contains($1) ? $0 : $0 + shares[$1] }
            guard freeSum > 0 else { break }
            let scale = (1 - Double(lifted.count) * floor) / freeSum
            let below = shares.indices.filter { !lifted.contains($0) && shares[$0] * scale < floor - 1e-12 }
            if below.isEmpty {
                return shares.indices.map { lifted.contains($0) ? floor : shares[$0] * scale }
            }
            lifted.formUnion(below)
        }
        return shares.map { _ in 1 / Double(shares.count) }
    }

    private static func applyingDisplayWeights(_ segments: [HomeHoldingsSegment]) -> [HomeHoldingsSegment] {
        let display = displayWeights(for: segments.map(\.weight))
        return zip(segments, display).map { segment, displayWeight in
            var segment = segment
            segment.displayWeight = displayWeight
            return segment
        }
    }

    /// The symbol a position is held on: the underlying of an option, the ticker of anything else.
    static func underlyingSymbol(for position: Holding) -> String {
        OCCOptionSymbol.underlyingSymbol(for: position.symbol, isOption: position.assetCategory == .option)
    }

    /// Market value with the sign of the position: a short position is a liability.
    private static func signedMarketValue(of position: Holding) -> Decimal? {
        guard let marketValue = NumberParser.decimal(from: position.marketValue) else {
            return nil
        }
        switch position.side?.lowercased() {
        case "short":
            return -abs(marketValue)
        case "long":
            return abs(marketValue)
        default:
            let qty = NumberParser.decimal(from: position.quantity) ?? 0
            return qty < 0 ? -abs(marketValue) : abs(marketValue)
        }
    }

    /// One segment per underlying. Option legs are netted, long against short, so that a spread
    /// weighs what it is worth rather than the sum of its legs.
    static func byHolding(
        positions: [Holding],
        cashBalance: Double,
        precomputedStrategiesByUnderlying: [String: [OptionStrategyGroup]]? = nil
    ) -> [HomeHoldingsSegment] {
        struct ParsedItem {
            let kind: HomeHoldingsSegment.Kind
            let id: String
            let symbol: String
            let value: Decimal
            let unrealizedPL: Decimal?
        }

        let byUnderlying = Dictionary(grouping: positions, by: underlyingSymbol(for:))

        let parsed = byUnderlying
            .compactMap { symbol, members -> ParsedItem? in
                // Option legs are netted only when every one of them is priced: an unpriced leg
                // would inflate or invert the net value of a spread. The shares are still worth
                // what they are worth, so a holding keeps its place on the ring through them.
                let isFullyPriced = members.allSatisfy { signedMarketValue(of: $0) != nil }
                let counted = isFullyPriced
                    ? members
                    : members.filter { $0.assetCategory != .option && signedMarketValue(of: $0) != nil }
                guard !counted.isEmpty else {
                    return nil
                }
                let values = counted.compactMap(signedMarketValue(of:))

                // A total that leaves out some legs would misstate the holding.
                let profitLosses = members.compactMap { NumberParser.decimal(from: $0.unrealizedPL) }
                let completePL = isFullyPriced && profitLosses.count == members.count
                    ? profitLosses.reduce(Decimal.zero, +)
                    : nil
                let hasNonZeroValue = values.contains(where: { $0 != 0 })
                let hasNonZeroPL = (completePL ?? 0) != 0
                guard hasNonZeroValue || hasNonZeroPL else {
                    return nil
                }

                let options = members.filter { $0.assetCategory == .option }
                let usStocks = members.filter {
                    ($0.assetCategory == .stock || $0.assetCategory == .etf) && $0.isUSMarketTradable
                }

                let kind: HomeHoldingsSegment.Kind
                let id: String
                if options.isEmpty, members.count == 1, let position = members.first {
                    kind = .position(position)
                    id = "position-\(position.id)"
                } else {
                    let strategies = precomputedStrategiesByUnderlying?[symbol]
                        ?? OptionPositionListItem.strategies(for: options, stocks: usStocks)
                    kind = .underlying(
                        HomeUnderlyingHolding(
                            symbol: symbol,
                            positions: members.sorted { $0.symbol < $1.symbol },
                            stock: members.first { $0.assetCategory != .option },
                            strategies: strategies
                        )
                    )
                    id = "underlying-\(symbol)"
                }

                return ParsedItem(
                    kind: kind,
                    id: id,
                    symbol: symbol,
                    value: abs(values.reduce(Decimal.zero, +)),
                    unrealizedPL: completePL
                )
            }
            .sorted {
                if $0.value != $1.value {
                    return $0.value > $1.value
                }
                return $0.symbol < $1.symbol
            }

        let cash: Decimal = (cashBalance.isFinite && cashBalance > 0)
            ? (Decimal(string: String(cashBalance)) ?? Decimal(cashBalance))
            : 0
        let total = parsed.reduce(Decimal.zero) { $0 + $1.value } + cash
        guard total > 0 else { return [] }

        let individualCount = parsed.count > maximumPositionSegments ? maximumPositionSegments - 1 : parsed.count
        var segments = parsed.prefix(individualCount).map { item in
            let weight = NSDecimalNumber(decimal: item.value / total).doubleValue
            return HomeHoldingsSegment(
                id: item.id,
                kind: item.kind,
                value: NSDecimalNumber(decimal: item.value).doubleValue,
                weight: weight,
                unrealizedPL: item.unrealizedPL.map { NSDecimalNumber(decimal: $0).doubleValue }
            )
        }

        let remainder = parsed.dropFirst(individualCount)
        if !remainder.isEmpty {
            let value = remainder.reduce(Decimal.zero) { $0 + $1.value }
            let remainderPLs = remainder.compactMap(\.unrealizedPL)
            let unrealizedPL: Double? = remainderPLs.isEmpty
                ? nil
                : NSDecimalNumber(decimal: remainderPLs.reduce(Decimal.zero, +)).doubleValue
            segments.append(
                HomeHoldingsSegment(
                    id: "others",
                    kind: .others(count: remainder.count),
                    value: NSDecimalNumber(decimal: value).doubleValue,
                    weight: NSDecimalNumber(decimal: value / total).doubleValue,
                    unrealizedPL: unrealizedPL
                )
            )
        }

        if cash > 0 {
            segments.append(
                HomeHoldingsSegment(
                    id: "cash",
                    kind: .cash,
                    value: NSDecimalNumber(decimal: cash).doubleValue,
                    weight: NSDecimalNumber(decimal: cash / total).doubleValue,
                    unrealizedPL: nil
                )
            )
        }
        return applyingDisplayWeights(segments)
    }

    static func byCategory(allocation: PortfolioAllocationBreakdown) -> [HomeHoldingsSegment] {
        let visible = allocation.segments.filter { $0.weight.isFinite && $0.weight > 0 && $0.value.isFinite }
        let total = visible.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return [] }

        return applyingDisplayWeights(visible.map { segment in
            HomeHoldingsSegment(
                id: "category-\(segment.category.id)",
                kind: segment.category == .cash ? .cash : .category(segment.category),
                value: segment.value,
                weight: segment.weight / total,
                unrealizedPL: segment.category == .cash ? nil : segment.unrealizedPL
            )
        })
    }

    /// The segment under a point on the ring. `fraction` runs clockwise from 12 o'clock, `0..<1`.
    static func index(atFraction fraction: Double, in segments: [HomeHoldingsSegment]) -> Int? {
        guard !segments.isEmpty, fraction >= 0, fraction < 1 else { return nil }
        var cumulative = 0.0
        for (index, segment) in segments.enumerated() {
            cumulative += segment.displayWeight
            if fraction < cumulative {
                return index
            }
        }
        return segments.count - 1
    }

    /// Clockwise fraction of a tap around the ring centre, or `nil` outside the ring band.
    static func fraction(at location: CGPoint, in size: CGSize) -> Double? {
        let radius = min(size.width, size.height) / 2
        let dx = location.x - size.width / 2
        let dy = location.y - size.height / 2
        let distance = (dx * dx + dy * dy).squareRoot()
        guard radius > 0, distance >= radius * 0.5, distance <= radius * 1.05 else { return nil }

        var angle = atan2(dx, -dy)
        if angle < 0 { angle += 2 * .pi }
        return min(angle / (2 * .pi), 0.999_999)
    }
}

extension PortfolioAllocationCategory {
    var chartColor: Color {
        switch self {
        case .stock: AppTheme.ColorToken.brandAlt
        case .etf: Color(.systemIndigo).opacity(0.75)
        case .option: Color(.systemTeal).opacity(0.8)
        case .crypto: Color(.systemPurple).opacity(0.78)
        case .cash: Color(.systemGray3)
        }
    }
}

struct HomeHoldingsRingCard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let allocation: PortfolioAllocationBreakdown
    var showsInitialSkeleton = false

    @State private var grouping: HomeHoldingsGrouping = .holding
    @State private var selectedID: String?
    @State private var tapSelectionTick = 0

    private static let ringSide: CGFloat = 200

    var body: some View {
        if showsInitialSkeleton {
            HomeHoldingsRingSkeleton()
        } else {
            let positions = app.portfolio.positions
            let segments = segments(for: positions)
            let colors = colors(for: segments)
            let selectedIndex = segments.firstIndex { $0.id == selectedID } ?? 0

            VStack(alignment: .leading, spacing: AppTheme.Spacing.group) {
                // Counted the way the list below shows them: one per underlying.
                header(positionCount: Set(positions.map(HomeHoldingsSegments.underlyingSymbol(for:))).count)

                if positions.isEmpty {
                    AppEmptyStateView(
                        title: L10n.Positions.emptyTitle,
                        message: L10n.Positions.emptyDescription,
                        systemImage: AppIcon.Position.empty,
                        minHeight: 160
                    )
                } else if segments.isEmpty {
                    zeroValuePositionsList(positions)
                } else {
                    Picker(L10n.HomeAI.holdingsGrouping, selection: $grouping) {
                        Text(L10n.HomeAI.holdingsByHolding).tag(HomeHoldingsGrouping.holding)
                        Text(L10n.HomeAI.holdingsByCategory).tag(HomeHoldingsGrouping.category)
                    }
                    .pickerStyle(.segmented)
                    .sensoryFeedback(.selection, trigger: grouping)

                    VStack(spacing: 12) {
                        ring(segments: segments, colors: colors, selectedIndex: selectedIndex)
                            .padding(.top, 20)
                            .padding(.bottom, 4)

                        rows(segments: segments, colors: colors)
                    }
                    .background(
                        AppTheme.ColorToken.groupedSurface,
                        in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
                    )
                }
            }
            .onChange(of: grouping) { _, _ in
                selectedID = nil
            }
        }
    }

    // MARK: - Header

    private func header(positionCount: Int) -> some View {
        NavigationLink {
            PositionsView()
        } label: {
            AppSectionHeader(L10n.Positions.sectionTitle) {
                HStack(spacing: 6) {
                    if positionCount > 0 {
                        Text("\(positionCount)")
                            .font(AppTypography.detail.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.Positions.viewAllAccessibility(count: positionCount, locale: locale))
    }

    // MARK: - Ring

    private func ring(segments: [HomeHoldingsSegment], colors: [Color], selectedIndex: Int) -> some View {
        let selected = segments[selectedIndex]
        let segmentIDs = segments.map(\.id)

        return Chart(Array(zip(segments.indices, segments)), id: \.1.id) { index, segment in
            SectorMark(
                angle: .value("Weight", segment.displayWeight),
                innerRadius: .ratio(index == selectedIndex ? 0.72 : 0.78),
                outerRadius: .ratio(index == selectedIndex ? 1.0 : 0.94),
                angularInset: segments.count > 1 ? 1.5 : 0
            )
            .cornerRadius(5)
            .foregroundStyle(colors[index])
        }
        .id(segmentIDs)
        .chartLegend(.hidden)
        .frame(width: Self.ringSide, height: Self.ringSide)
        .overlay {
            ringCenter(for: selected)
                .frame(width: Self.ringSide * 0.62, height: Self.ringSide * 0.62)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .contentShape(Rectangle())
        .gesture(
            SpatialTapGesture().onEnded { tap in
                let size = CGSize(width: Self.ringSide, height: Self.ringSide)
                guard let fraction = HomeHoldingsSegments.fraction(at: tap.location, in: size),
                      let index = HomeHoldingsSegments.index(atFraction: fraction, in: segments) else {
                    return
                }
                let tappedID = segments[index].id
                guard tappedID != segments[selectedIndex].id else { return }
                selectedID = tappedID
                tapSelectionTick += 1
            }
        )
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: selectedIndex)
        .sensoryFeedback(.selection, trigger: tapSelectionTick)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }

    private func ringCenter(for segment: HomeHoldingsSegment) -> some View {
        VStack(spacing: 2) {
            Text(title(for: segment))
                .font(AppTypography.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Text(AppFormatter.percent(segment.weight, fractionLength: 1))
                .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Text(AppFormatter.compactMoney(segment.value, currencyCode: allocation.currencyCode))
                .font(AppTypography.detail.monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)

            Text(segment.unrealizedPL.map { AppFormatter.signedCompactMoney($0, currencyCode: allocation.currencyCode) } ?? " ")
                .font(AppTypography.detail.monospacedDigit())
                .foregroundStyle(profitLossColor(segment.unrealizedPL))
                .lineLimit(1)
        }
        .minimumScaleFactor(0.8)
    }

    // MARK: - Rows

    private func rows(segments: [HomeHoldingsSegment], colors: [Color]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(zip(segments.indices, segments)), id: \.1.id) { index, segment in
                NavigationLink {
                    destination(for: segment)
                } label: {
                    row(segment, color: colors[index])
                }
                .buttonStyle(.plain)
                .accessibilityLabel(rowAccessibilityLabel(for: segment))

                if index != segments.count - 1 {
                    Divider().padding(.leading, dividerInset(for: segment))
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private func zeroValuePositionsList(_ positions: [Holding]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(positions.enumerated()), id: \.element.id) { index, position in
                let segment = HomeHoldingsSegment(
                    id: "position-\(position.id)",
                    kind: .position(position),
                    value: 0,
                    weight: 0,
                    unrealizedPL: NumberParser.double(from: position.unrealizedPL)
                )
                NavigationLink {
                    PositionDetailView(position: position)
                } label: {
                    row(segment, color: Color(.systemGray3))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(rowAccessibilityLabel(for: segment))

                if index != positions.count - 1 {
                    Divider().padding(.leading, 64)
                }
            }
        }
        .padding(.horizontal, 16)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }

    private func row(_ segment: HomeHoldingsSegment, color: Color) -> some View {
        HStack(spacing: 12) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)

            if case .position(let position) = segment.kind {
                SymbolLogoView(
                    symbol: position.symbol,
                    size: 32,
                    assetClass: position.assetClass,
                    assetCategory: position.assetCategory,
                    exchange: position.exchange
                )
            } else if case .underlying(let holding) = segment.kind {
                SymbolLogoView(
                    symbol: holding.symbol,
                    size: 32,
                    assetClass: holding.stock?.assetClass,
                    assetCategory: holding.stock?.assetCategory ?? .stock,
                    exchange: holding.stock?.exchange
                )
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(title(for: segment))
                    .font(AppTypography.rowTitle.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if let subtitle = subtitle(for: segment) {
                    Text(subtitle)
                        .font(AppTypography.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 12)

            VStack(alignment: .trailing, spacing: 3) {
                Text(AppFormatter.percent(segment.weight, fractionLength: 1))
                    .font(AppTypography.rowValue)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if let unrealizedPL = segment.unrealizedPL {
                    Text(AppFormatter.signedCompactMoney(unrealizedPL, currencyCode: currencyCode(for: segment)))
                        .font(AppTypography.caption.monospacedDigit())
                        .foregroundStyle(profitLossColor(unrealizedPL))
                        .lineLimit(1)
                }
            }

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 56)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func currencyCode(for segment: HomeHoldingsSegment) -> String {
        if case .position(let position) = segment.kind {
            return position.currencyCode
        }
        return allocation.currencyCode
    }

    private func rowAccessibilityLabel(for segment: HomeHoldingsSegment) -> String {
        var parts = [title(for: segment)]
        let segmentCurrency = currencyCode(for: segment)
        if let subtitleText = subtitle(for: segment) {
            if case .position = segment.kind {
                parts.append("\(L10n.string("positions.quantity_prefix", locale: locale)) \(subtitleText)")
            } else {
                parts.append(subtitleText)
            }
        }
        parts.append(AppFormatter.compactMoney(segment.value, currencyCode: segmentCurrency))
        parts.append(AppFormatter.percent(segment.weight, fractionLength: 1))
        if let unrealizedPL = segment.unrealizedPL {
            let prefix = L10n.string("positions.profit_loss_prefix", locale: locale)
            let money = AppFormatter.signedCompactMoney(unrealizedPL, currencyCode: segmentCurrency)
            parts.append("\(prefix) \(money)")
        }
        return parts.joined(separator: ", ")
    }

    private func dividerInset(for segment: HomeHoldingsSegment) -> CGFloat {
        switch segment.kind {
        case .position, .underlying: return 64
        case .category, .others, .cash: return 20
        }
    }

    @ViewBuilder
    private func destination(for segment: HomeHoldingsSegment) -> some View {
        switch segment.kind {
        case .position(let position):
            PositionDetailView(position: position)
        case .underlying(let holding):
            if holding.positions.count == 1, let position = holding.positions.first {
                PositionDetailView(position: position)
            } else if let strategy = holding.soleStrategy {
                OptionStrategyDetailView(group: strategy)
            } else {
                PositionsView(underlying: holding.symbol)
            }
        case .category(let category):
            PositionsView(initialCategory: category.positionCategory)
        case .others:
            PositionsView()
        case .cash:
            AccountView()
        }
    }

    // MARK: - Content

    private func segments(for positions: [Holding]) -> [HomeHoldingsSegment] {
        switch grouping {
        case .holding:
            // The ring's values share the allocation's currency; other holdings would need a conversion.
            HomeHoldingsSegments.byHolding(
                positions: positions.inCurrency(allocation.currencyCode),
                cashBalance: allocation.cashBalance,
                precomputedStrategiesByUnderlying: app.portfolio.optionStrategiesByUnderlying
            )
        case .category:
            HomeHoldingsSegments.byCategory(allocation: allocation)
        }
    }

    private func colors(for segments: [HomeHoldingsSegment]) -> [Color] {
        let store = SymbolBrandColorStore.shared
        let tones: [SymbolBrandTone?] = segments.map { segment in
            let symbol: String
            switch segment.kind {
            case .position(let position): symbol = Self.brandSymbol(for: position)
            case .underlying(let holding): symbol = OCCOptionSymbol.baseUnderlying(from: holding.symbol)
            case .category, .others, .cash: return nil
            }
            return store.tone(for: symbol) ?? SymbolBrandPalette.fallbackTone(for: symbol)
        }
        let steps = SymbolBrandPalette.lightnessSteps(for: tones)

        return segments.indices.map { index in
            if let tone = tones[index] {
                return SymbolBrandPalette.color(for: tone, colorScheme: colorScheme, lightnessStep: steps[index])
            }
            switch segments[index].kind {
            case .category(let category):
                return category.chartColor
            case .others:
                return Color(.systemGray2)
            case .cash, .position, .underlying:
                return PortfolioAllocationCategory.cash.chartColor
            }
        }
    }

    /// Options take the colour of their underlying. OCC symbols end with a 15-character contract suffix.
    static func brandSymbol(for position: Holding) -> String {
        let cleaned = position.symbol
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: " ", with: "")
        guard position.assetCategory == .option, cleaned.count > 15 else {
            return cleaned
        }

        let suffix = cleaned.suffix(15)
        let date = suffix.prefix(6)
        let type = suffix.dropFirst(6).prefix(1)
        let strike = suffix.suffix(8)
        guard date.allSatisfy(\.isNumber),
              (type == "C" || type == "P"),
              strike.allSatisfy(\.isNumber) else {
            return cleaned
        }

        let root = cleaned.dropLast(15)
        let stripped = root.reversed().drop(while: \.isNumber).reversed()
        return stripped.isEmpty ? String(root) : String(stripped)
    }

    private func title(for segment: HomeHoldingsSegment) -> String {
        switch segment.kind {
        case .position(let position):
            return position.symbol
        case .underlying(let holding):
            return holding.symbol
        case .category(let category):
            return category.positionCategory?.title(locale: locale) ?? L10n.string("account.cash", locale: locale)
        case .others(let count):
            return L10n.HomeAI.holdingsOthers(count: count, locale: locale)
        case .cash:
            return L10n.string("account.cash", locale: locale)
        }
    }

    private func subtitle(for segment: HomeHoldingsSegment) -> String? {
        switch segment.kind {
        case .position(let position):
            return quantityText(for: position)
        case .underlying(let holding):
            return Self.subtitle(for: holding, locale: locale)
        case .category, .others, .cash:
            return nil
        }
    }

    private func quantityText(for position: Holding) -> String {
        Self.quantityText(for: position, locale: locale)
    }

    private static func quantityText(for position: Holding, locale: Locale) -> String {
        PositionDisplay.quantityText(
            position.quantity,
            assetClass: position.assetClass,
            symbol: position.symbol,
            locale: locale
        )
    }

    /// "400 shares · 2 option strategies", or the one strategy by name when that is all there is.
    static func subtitle(for holding: HomeUnderlyingHolding, locale: Locale) -> String {
        var parts: [String] = []
        if let stock = holding.stock {
            parts.append(quantityText(for: stock, locale: locale))
        }

        if holding.strategies.count == 1, let strategy = holding.strategies.first {
            parts.append(L10n.OptionStrategy.kind(strategy.kind, locale: locale))
            if holding.stock == nil {
                if strategy.kind.isSingleLeg, let position = holding.positions.first {
                    parts.append(quantityText(for: position, locale: locale))
                } else {
                    parts.append(L10n.OptionStrategy.units(strategy.units, locale: locale))
                }
            }
        } else if holding.strategies.count > 1 {
            parts.append(L10n.HomeAI.holdingsStrategies(count: holding.strategies.count, locale: locale))
        }
        return parts.joined(separator: " · ")
    }

    private func profitLossColor(_ value: Double?) -> Color {
        guard let value else { return .secondary }
        return value >= 0 ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }

    private var locale: Locale {
        app.appLanguage.locale
    }
}
